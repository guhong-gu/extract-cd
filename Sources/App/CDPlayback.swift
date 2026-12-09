import Foundation
import AVFoundation
import Combine

/// 抓轨期间把读到的 CD-DA PCM 直接送到系统音频输出。
/// 直读模式 feed 正在读取的 PCM；卷模式播放挂载的 AIFF。
final class CDPlaybackController: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var isPaused = false
    @Published private(set) var currentTrack: Int?
    @Published private(set) var lastError: String?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private let queue = DispatchQueue(label: "com.guhong.cdripper.playback")
    private var filePlayer: AVAudioPlayer?
    private var sessionActive = false
    private var userPaused = false
    private var scheduledTrack: Int?
    private var volume: Float = 0.7

    init() {
        format = AVAudioFormat(commonFormat: .pcmFormatInt16,
                               sampleRate: 44_100,
                               channels: 2,
                               interleaved: true)!
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()
    }

    func startSession(volume: Double) {
        self.volume = Float(max(0, min(1, volume)))
        queue.async {
            self.sessionActive = true
            self.userPaused = false
            self.engine.mainMixerNode.outputVolume = self.volume
            guard !self.engine.isRunning else { return }
            do {
                try self.engine.start()
            } catch {
                DispatchQueue.main.async { self.lastError = "音频输出启动失败：\(error.localizedDescription)" }
            }
        }
    }

    /// 直读模式：把当前块的小端 16bit/44.1k/立体声 PCM 送入播放队列。
    func enqueue(pcm: Data, trackNumber: Int) {
        guard !pcm.isEmpty else { return }
        queue.async {
            guard self.sessionActive else { return }
            if self.scheduledTrack != trackNumber {
                self.player.stop()
                self.scheduledTrack = trackNumber
                if !self.userPaused { self.player.play() }
                DispatchQueue.main.async { self.currentTrack = trackNumber }
            }
            let frames = pcm.count / 4
            guard frames > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: self.format,
                                                frameCapacity: AVAudioFrameCount(frames)) else { return }
            buffer.frameLength = AVAudioFrameCount(frames)
            pcm.withUnsafeBytes { source in
                guard let src = source.baseAddress,
                      let dst = buffer.mutableAudioBufferList.pointee.mBuffers.mData else { return }
                memcpy(dst, src, frames * 4)
            }
            self.player.scheduleBuffer(buffer)
            if !self.userPaused && !self.player.isPlaying { self.player.play() }
            DispatchQueue.main.async { self.isPlaying = true; self.isPaused = false }
        }
    }

    /// 卷读取模式：播放挂载的 AIFF 音轨。
    func playFile(url: URL, trackNumber: Int) {
        queue.async {
            guard self.sessionActive else { return }
            self.player.stop()
            self.filePlayer?.stop()
            do {
                let file = try AVAudioPlayer(contentsOf: url)
                file.volume = self.volume
                file.prepareToPlay()
                if !self.userPaused { file.play() }
                self.filePlayer = file
                self.scheduledTrack = trackNumber
                DispatchQueue.main.async {
                    self.currentTrack = trackNumber
                    self.isPlaying = true
                    self.isPaused = false
                }
            } catch {
                DispatchQueue.main.async { self.lastError = "播放失败：\(error.localizedDescription)" }
            }
        }
    }

    func togglePlayback() {
        if isPlaying { pause() } else { resume() }
    }

    func togglePause() {
        if isPaused { resume() } else { pause() }
    }

    func pause() {
        queue.async {
            self.userPaused = true
            if let file = self.filePlayer {
                file.pause()
            } else {
                self.player.pause()
            }
            DispatchQueue.main.async { self.isPaused = true; self.isPlaying = false }
        }
    }

    func resume() {
        queue.async {
            self.userPaused = false
            if let file = self.filePlayer {
                file.play()
            } else if self.sessionActive {
                self.player.play()
            }
            DispatchQueue.main.async { self.isPaused = false; self.isPlaying = true }
        }
    }

    func stop() {
        queue.async {
            self.sessionActive = false
            self.userPaused = false
            self.scheduledTrack = nil
            self.player.stop()
            self.filePlayer?.stop()
            self.filePlayer = nil
            if self.engine.isRunning { self.engine.stop() }
            DispatchQueue.main.async {
                self.isPlaying = false
                self.isPaused = false
                self.currentTrack = nil
            }
        }
    }

    func setVolume(_ value: Double) {
        volume = Float(max(0, min(1, value)))
        queue.async {
            self.filePlayer?.volume = self.volume
            self.engine.mainMixerNode.outputVolume = self.volume
        }
    }
}
