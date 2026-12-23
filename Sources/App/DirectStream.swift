import Foundation
import AVFoundation

/// 直读流式播放引擎：不依赖系统挂载，直接从光驱按 CD-DA 扇区读取 PCM，
/// 实时喂给 AVAudioEngine 播放。读取与播放解耦：播放以 1× 消费，
/// 读取线程在播放队列快满时等待，避免无缓冲堆积。
final class DirectStreamEngine {
    enum State { case idle, reading, paused, finished, failed }

    /// 测试注入：默认用真实光驱
    var deviceFactory: (Int) throws -> AudioReadDevice = { index in
        let device = CDHardware()
        try device.open(index: index)
        return device
    }

    private let queue = DispatchQueue(label: "com.guhong.cdripper.stream")
    private var reader: Thread?
    private var device: AudioReadDevice?
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                       sampleRate: 44_100, channels: 2, interleaved: true)!

    private var currentLBA = 0
    private var endLBA = 0
    private var totalFrames = 0
    private var completedFrames = 0
    private var scheduledFrames = 0
    private var running = false
    private var paused = false
    private var generation: UInt64 = 0
    private var finishNotified = false

    var volume: Float = 0.75 { didSet { engine.mainMixerNode.outputVolume = volume } }
    var onFinish: (() -> Void)?
    var onError: ((String) -> Void)?

    /// 播放进度（秒）
    var position: Double {
        queue.sync { Double(completedFrames) / 44_100.0 }
    }

    init() {
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()
    }

    /// 开始播放某条音轨（startLBA / frames 来自 TOC）
    func start(track: Track, driveIndex: Int) throws {
        stop()
        let device = try deviceFactory(driveIndex)
        self.device = device
        try? device.setSpeed(multiple: 1)

        queue.sync {
            currentLBA = track.startLBA
            endLBA = track.startLBA + track.frames
            totalFrames = track.frames * 588
            completedFrames = 0
            scheduledFrames = 0
            paused = false
            running = true
            generation &+= 1
            finishNotified = false
        }
        let myGeneration = queue.sync { generation }

        do { try engine.start() } catch {
            running = false
            throw error
        }
        playerNode.play()

        let thread = Thread { [weak self] in self?.readerLoop(generation: myGeneration) }
        thread.qualityOfService = .userInitiated
        thread.name = "CDStreamReader"
        reader = thread
        thread.start()
    }

    private func readerLoop(generation myGeneration: UInt64) {
        while true {
            var shouldRead = false
            var lba = 0
            var sectors = 0
            queue.sync {
                guard running, generation == myGeneration else { return }
                if paused { usleep(20_000); shouldRead = false; return }
                let queued = scheduledFrames - completedFrames
                // 队列最多缓存约 1.2 秒音频，够平滑、不吃内存
                if queued >= 53_000 { usleep(20_000); shouldRead = false; return }
                sectors = min(15, endLBA - currentLBA)
                if sectors <= 0 {
                    running = false
                    // 所有扇区已读完；等播完后通知
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                        guard let self else { return }
                        self.finishWhenDrained(generation: myGeneration)
                    }
                    return
                }
                lba = currentLBA
                shouldRead = true
            }
            guard shouldRead else {
                if !queue.sync(execute: { running && generation == myGeneration }) { break }
                continue
            }

            do {
                guard let chunk = try device?.readAudio(lba: lba, sectors: sectors) else { break }
                let pcm = RipRunner.pcmBytes(from: chunk)
                guard !pcm.isEmpty else { break }
                let frames = pcm.count / 4
                schedule(pcm: pcm, frames: frames)
                queue.sync { currentLBA += sectors }
            } catch {
                // 读错重试 3 次，仍失败则报错停止
                var ok = false
                for _ in 0..<3 {
                    usleep(80_000)
                    if let c = try? device?.readAudio(lba: lba, sectors: max(1, sectors / 4)) {
                        let pcm = RipRunner.pcmBytes(from: c)
                        if !pcm.isEmpty {
                            schedule(pcm: pcm, frames: pcm.count / 4)
                            queue.sync { currentLBA += max(1, sectors / 4) }
                            ok = true
                            break
                        }
                    }
                }
                if !ok {
                    queue.sync { running = false }
                    let message = "读取扇区 \(lba) 失败：\(error.localizedDescription)"
                    DispatchQueue.main.async { [weak self] in self?.onError?(message) }
                    break
                }
            }
        }
    }

    private func schedule(pcm: [UInt8], frames: Int) {
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { source in
            guard let src = source.baseAddress,
                  let dst = buffer.mutableAudioBufferList.pointee.mBuffers.mData else { return }
            memcpy(dst, src, frames * 4)
        }
        queue.sync { scheduledFrames += frames }
        playerNode.scheduleBuffer(buffer) { [weak self] in
            guard let self else { return }
            var shouldNotify = false
            self.queue.sync {
                self.completedFrames += frames
                if self.completedFrames >= self.totalFrames, self.totalFrames > 0 {
                    self.running = false
                    if !self.finishNotified {
                        self.finishNotified = true
                        shouldNotify = true
                    }
                }
            }
            if shouldNotify {
                DispatchQueue.main.async { [weak self] in self?.onFinish?() }
            }
        }
    }

    private func finishWhenDrained(generation myGeneration: UInt64) {
        queue.async { [weak self] in
            guard let self, self.generation == myGeneration else { return }
            if self.completedFrames >= self.totalFrames, self.totalFrames > 0, !self.finishNotified {
                self.finishNotified = true
                DispatchQueue.main.async { [weak self] in self?.onFinish?() }
            } else if !self.running {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.finishWhenDrained(generation: myGeneration)
                }
            }
        }
    }

    func pause() {
        queue.sync { paused = true }
        playerNode.pause()
    }

    func resume() {
        queue.sync { paused = false }
        if engine.isRunning { playerNode.play() }
    }

    func seek(toFraction fraction: Double, track: Track) {
        let clamped = max(0, min(1, fraction))
        let targetSectorOffset = Int(Double(track.frames) * clamped)
        queue.sync {
            currentLBA = track.startLBA + targetSectorOffset
            completedFrames = targetSectorOffset * 588
            scheduledFrames = completedFrames
        }
        playerNode.stop()
        if !paused { playerNode.play() }
    }

    var isPaused: Bool { queue.sync { paused } }

    func stop() {
        queue.sync { running = false }
        reader?.cancel()
        playerNode.stop()
        if engine.isRunning { engine.stop() }
        device = nil
        queue.sync {
            currentLBA = 0
            endLBA = 0
            totalFrames = 0
            completedFrames = 0
            scheduledFrames = 0
            paused = false
        }
    }
}
