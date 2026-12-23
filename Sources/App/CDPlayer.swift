import Foundation
import AVFoundation
import Combine

/// 独立的 CD 播放模块。
/// 优先播放 macOS 挂载的 cddafs 音轨（AIFF）；光盘没有挂载时，
/// 直接从光驱按扇区流式读取 PCM 播放，与抓轨流程解耦。
final class CDPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var discTitle = ""
    @Published private(set) var currentIndex: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var isPaused = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var statusText = "未载入光盘"
    @Published private(set) var errorMessage: String?
    @Published var volume: Double = 0.75 {
        didSet {
            player?.volume = Float(max(0, min(1, volume)))
            stream.volume = Float(max(0, min(1, volume)))
            UserDefaults.standard.set(volume, forKey: "playerVolume")
        }
    }

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private let stream = DirectStreamEngine()
    private var driveIndex: Int?
    private var streaming = false

    /// 测试注入点：替换真实光驱
    var streamDeviceFactory: ((Int) throws -> AudioReadDevice)? {
        didSet { if let f = streamDeviceFactory { stream.deviceFactory = f } }
    }

    override init() {
        super.init()
        if UserDefaults.standard.object(forKey: Self.volumeKey) != nil {
            volume = max(0, min(1, UserDefaults.standard.double(forKey: Self.volumeKey)))
        }
    }

    var canPlay: Bool {
        tracks.contains { $0.sourceURL != nil } || (driveIndex != nil && !tracks.isEmpty)
    }

    var currentTrack: Track? {
        guard let index = currentIndex, tracks.indices.contains(index) else { return nil }
        return tracks[index]
    }

    private static let volumeKey = "playerVolume"

    /// 元数据/手动改名后同步玩家窗口里的曲目标题，不打断正在播放的音频。
    func syncTracks(from disc: Disc?) {
        let newTracks = disc?.tracks.filter(\.isAudio) ?? []
        guard newTracks.count == tracks.count,
              newTracks.map(\.number) == tracks.map(\.number) else {
            load(disc: disc, driveIndex: driveIndex)
            return
        }
        tracks = newTracks
        if let index = currentIndex, tracks.indices.contains(index) {
            statusText = isPlaying ? "正在播放 \(tracks[index].title)" : statusText
        }
    }

    func load(disc: Disc?, driveIndex: Int? = nil) {
        stop()
        self.driveIndex = driveIndex
        stream.onFinish = { [weak self] in self?.next() }
        stream.onError = { [weak self] message in
            self?.errorMessage = message
            self?.statusText = "直读播放失败"
        }
        tracks = disc?.tracks.filter(\.isAudio) ?? []
        discTitle = disc?.name ?? ""
        currentIndex = nil
        currentTime = 0
        duration = 0
        errorMessage = nil
        if tracks.isEmpty {
            statusText = "没有可播放的音轨"
        } else if tracks.contains(where: { $0.sourceURL != nil }) {
            statusText = "\(tracks.count) 首音轨 · 可直接播放"
        } else if driveIndex != nil {
            statusText = "\(tracks.count) 首音轨 · 直读播放"
        } else {
            statusText = "需要系统挂载音频 CD 或检测到光驱才能播放"
        }
    }

    func play(number: Int) {
        guard let index = tracks.firstIndex(where: { $0.number == number }) else { return }
        play(index: index)
    }

    func play(index: Int) {
        guard tracks.indices.contains(index) else { return }
        let track = tracks[index]
        if let url = track.sourceURL, FileManager.default.fileExists(atPath: url.path) {
            playFile(url: url, index: index, track: track)
        } else {
            playStream(track: track, index: index)
        }
    }

    private func playFile(url: URL, index: Int, track: Track) {
        stopCurrent()
        do {
            let audio = try AVAudioPlayer(contentsOf: url)
            audio.delegate = self
            audio.volume = Float(max(0, min(1, volume)))
            audio.prepareToPlay()
            guard audio.play() else {
                currentIndex = nil
                currentTime = 0
                duration = 0
                isPlaying = false
                isPaused = false
                statusText = "无法开始播放"
                return
            }
            player = audio
            currentIndex = index
            duration = audio.duration
            currentTime = 0
            isPlaying = true
            isPaused = false
            errorMessage = nil
            streaming = false
            statusText = "正在播放 \(track.title)"
            startTimer()
        } catch {
            currentIndex = nil
            currentTime = 0
            duration = 0
            isPlaying = false
            isPaused = false
            errorMessage = "播放失败：\(error.localizedDescription)"
            statusText = "播放失败"
        }
    }

    private func playStream(track: Track, index: Int) {
        guard let driveIndex else {
            statusText = "该音轨需要光驱直读，但没有检测到光驱"
            return
        }
        stopCurrent()
        do {
            stream.volume = Float(max(0, min(1, volume)))
            try stream.start(track: track, driveIndex: driveIndex)
            streaming = true
            currentIndex = index
            duration = Double(track.frames) / 75.0
            currentTime = 0
            isPlaying = true
            isPaused = false
            errorMessage = nil
            statusText = "正在播放 \(track.title)（直读）"
            startTimer()
        } catch {
            streaming = false
            errorMessage = "直读播放失败：\(error.localizedDescription)"
            statusText = "播放失败"
        }
    }

    func togglePlayback() {
        if isPlaying {
            pause()
        } else if player != nil {
            resume()
        } else if let index = tracks.firstIndex(where: { $0.sourceURL != nil }) {
            play(index: index)
        }
    }

    func pause() {
        if streaming {
            stream.pause()
        } else {
            player?.pause()
        }
        isPlaying = false
        isPaused = true
        statusText = "已暂停"
    }

    func resume() {
        if streaming {
            stream.resume()
            isPlaying = true
            isPaused = false
            statusText = "正在播放 \(currentTrack?.title ?? "")（直读）"
            return
        }
        guard let player else {
            if let index = currentIndex { play(index: index) }
            return
        }
        player.play()
        isPlaying = true
        isPaused = false
        statusText = "正在播放 \(currentTrack?.title ?? "")"
    }

    func stop() {
        stopCurrent()
        currentIndex = nil
        isPlaying = false
        isPaused = false
        currentTime = 0
        duration = 0
        statusText = tracks.isEmpty ? "没有可播放的音轨" : "已停止"
    }

    func next() {
        guard !tracks.isEmpty else { return }
        let start = currentIndex ?? -1
        guard start + 1 < tracks.count else { stop(); return }
        for index in (start + 1)..<tracks.count {
            if tracks[index].sourceURL != nil {
                play(index: index)
                return
            }
        }
        stop()
    }

    func previous() {
        if currentTime > 3, let index = currentIndex {
            play(index: index)
            return
        }
        guard !tracks.isEmpty else { return }
        let start = currentIndex ?? tracks.count
        guard start > 0 else { return }
        for index in stride(from: start - 1, through: 0, by: -1) {
            if tracks[index].sourceURL != nil {
                play(index: index)
                return
            }
        }
    }

    func seek(to fraction: Double) {
        if streaming, let track = currentTrack {
            stream.seek(toFraction: fraction, track: track)
            currentTime = max(0, min(1, fraction)) * duration
            return
        }
        guard let player, duration > 0 else { return }
        let target = max(0, min(1, fraction)) * duration
        player.currentTime = target
        currentTime = target
    }

    private func stopCurrent() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        stream.stop()
        streaming = false
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.streaming {
                self.currentTime = self.stream.position
            } else if let player = self.player {
                self.currentTime = player.currentTime
                self.duration = player.duration
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard flag else { stop(); return }
        next()
    }
}
