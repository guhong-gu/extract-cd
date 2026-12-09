import Foundation
import AVFoundation
import Combine

/// 独立的 CD 播放模块。
/// 使用 macOS 挂载的 cddafs 音轨（AIFF）播放，与抓轨流程解耦；
/// 可以在不抓轨时播放，也可以一边抓轨一边播放（由系统/光驱自行调度读取）。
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
        didSet { player?.volume = Float(max(0, min(1, volume))) }
    }

    private var player: AVAudioPlayer?
    private var timer: Timer?

    var canPlay: Bool {
        tracks.contains { $0.sourceURL != nil }
    }

    var currentTrack: Track? {
        guard let index = currentIndex, tracks.indices.contains(index) else { return nil }
        return tracks[index]
    }

    func load(disc: Disc?) {
        stop()
        tracks = disc?.tracks.filter(\.isAudio) ?? []
        discTitle = disc?.name ?? ""
        currentIndex = nil
        currentTime = 0
        duration = 0
        errorMessage = nil
        if tracks.isEmpty {
            statusText = "没有可播放的音轨"
        } else if canPlay {
            statusText = "\(tracks.count) 首音轨 · 可直接播放"
        } else {
            statusText = "需要系统挂载音频 CD 才能播放（Finder 中应能看到音轨）"
        }
    }

    func play(index: Int) {
        guard tracks.indices.contains(index),
              let url = tracks[index].sourceURL,
              FileManager.default.fileExists(atPath: url.path) else {
            statusText = "该音轨没有可播放的挂载文件"
            return
        }
        stopCurrent()
        do {
            let audio = try AVAudioPlayer(contentsOf: url)
            audio.delegate = self
            audio.volume = Float(max(0, min(1, volume)))
            audio.prepareToPlay()
            guard audio.play() else {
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
            statusText = "正在播放 \(tracks[index].title)"
            startTimer()
        } catch {
            errorMessage = "播放失败：\(error.localizedDescription)"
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
        player?.pause()
        isPlaying = false
        isPaused = true
        statusText = "已暂停"
    }

    func resume() {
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
        isPlaying = false
        isPaused = false
        currentTime = 0
        statusText = tracks.isEmpty ? "没有可播放的音轨" : "已停止"
    }

    func next() {
        guard !tracks.isEmpty else { return }
        let start = currentIndex ?? -1
        for offset in 1...tracks.count {
            let index = (start + offset + tracks.count) % tracks.count
            if tracks[index].sourceURL != nil {
                play(index: index)
                return
            }
        }
    }

    func previous() {
        if currentTime > 3, let index = currentIndex {
            play(index: index)
            return
        }
        guard !tracks.isEmpty else { return }
        let start = currentIndex ?? 0
        for offset in 1...tracks.count {
            let index = (start - offset + tracks.count * 2) % tracks.count
            if tracks[index].sourceURL != nil {
                play(index: index)
                return
            }
        }
    }

    func seek(to fraction: Double) {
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
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let player = self.player else { return }
            self.currentTime = player.currentTime
            self.duration = player.duration
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard flag else { stop(); return }
        next()
    }
}
