import Foundation

// MARK: - 光驱

struct Drive: Identifiable, Equatable {
    let index: Int
    let vendor: String
    let product: String
    let revision: String
    let bsd: String
    let hasMedia: Bool

    var id: Int { index }

    var displayName: String {
        let parts = [vendor, product]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if parts.isEmpty { return "光驱 \(index + 1)" }
        return parts.joined(separator: " ")
    }

    var detail: String {
        var parts: [String] = []
        if !bsd.isEmpty { parts.append(bsd) }
        parts.append(hasMedia ? "已插入光盘" : "无光盘")
        return parts.joined(separator: " · ")
    }
}

// MARK: - 光盘与音轨

enum DiscSource: Equatable {
    case mounted      // 系统已把音频 CD 挂载成 AIFF 文件
    case direct       // 通过 TOC 直接读取
    case demo         // 演示模式
}

struct Track: Identifiable, Equatable {
    let number: Int
    var title: String
    var startLBA: Int = 0
    var frames: Int = 0
    var isAudio: Bool = true
    var sourceURL: URL? = nil

    var id: Int { number }

    var duration: Double {
        frames > 0 ? Double(frames) / 75.0 : 0
    }

    var durationText: String { Fmt.duration(duration) }
}

struct Disc: Equatable {
    var name: String
    var mountPath: String?
    var deviceBSD: String?
    var tracks: [Track]
    var source: DiscSource
    var leadoutLBA: Int = 0

    var audioTracks: [Track] { tracks.filter(\.isAudio) }
    var totalDuration: Double { tracks.reduce(0) { $0 + $1.duration } }
    var totalDurationText: String { Fmt.duration(totalDuration) }
    var totalFrames: Int { tracks.reduce(0) { $0 + $1.frames } }

    var signature: String {
        "\(mountPath ?? "-")|\(deviceBSD ?? "-")|\(tracks.count)|\(tracks.map(\.number).map(String.init).joined(separator: ","))|\(Int(totalDuration))"
    }
}

// MARK: - 输出格式

enum OutputFormat: String, CaseIterable, Identifiable {
    case flac, alac, aiff, wav, aac

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flac: return "FLAC 无损"
        case .alac: return "ALAC 无损"
        case .aiff: return "AIFF"
        case .wav:  return "WAV"
        case .aac:  return "AAC 256k"
        }
    }

    var shortTitle: String {
        switch self {
        case .flac: return "FLAC"
        case .alac: return "ALAC"
        case .aiff: return "AIFF"
        case .wav:  return "WAV"
        case .aac:  return "AAC"
        }
    }

    var ext: String {
        switch self {
        case .flac: return "flac"
        case .alac: return "m4a"
        case .aiff: return "aiff"
        case .wav:  return "wav"
        case .aac:  return "m4a"
        }
    }

    var isLossless: Bool { self != .aac }

    /// afconvert 参数
    var afconvertArguments: [String] {
        switch self {
        case .flac: return ["-f", "flac", "-d", "flac"]
        case .alac: return ["-f", "m4af", "-d", "alac"]
        case .aiff: return ["-f", "AIFF", "-d", "BEI16"]
        case .wav:  return ["-f", "WAVE", "-d", "LEI16"]
        case .aac:  return ["-f", "m4af", "-d", "aac", "-b", "256000"]
        }
    }
}

// MARK: - 抓取引擎

enum EngineKind: String, CaseIterable, Identifiable {
    case auto, volume, direct

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto:   return "自动选择"
        case .volume: return "系统卷读取"
        case .direct: return "直接访问光驱"
        }
    }

    var detail: String {
        switch self {
        case .auto:
            return "优先读取系统挂载的音轨卷；无挂载时改用光驱直读。"
        case .volume:
            return "读取 macOS 挂载的 AIFF 音轨，速度稳定；倍速以传输限速实现。"
        case .direct:
            return "直接读 /dev/rdiskN 并按 2352 字节取音轨，可通过 SET SPEED 真正调整光驱转速。"
        }
    }
}

// MARK: - 倍速

struct SpeedPreset: Identifiable, Hashable {
    let multiple: Int   // 0 表示最大

    var id: Int { multiple }
    var label: String { multiple == 0 ? "最大" : "\(multiple)×" }
    var kbps: Int { multiple == 0 ? 0 : multiple * 176 }

    static let all: [SpeedPreset] = [1, 2, 4, 8, 16, 24, 32, 48, 0].map(SpeedPreset.init)

    static func label(for multiple: Int) -> String {
        multiple == 0 ? "最大" : "\(multiple)×"
    }
}

// MARK: - 运行状态

enum TrackRunState: Equatable {
    case idle
    case working
    case done(sha: String)
    case warning(String)
    case failed(String)

    var isFinished: Bool {
        switch self {
        case .done, .warning, .failed: return true
        default: return false
        }
    }
}

struct LogEntry: Identifiable, Equatable {
    enum Level: Equatable { case info, success, warning, error }
    let id = UUID()
    let time = Date()
    let level: Level
    let text: String
}

enum RipUpdate {
    case log(LogEntry.Level, String)
    case trackProgress(Int, Double)
    case trackState(Int, TrackRunState)
    case overall(Double)
    case status(String)
}

// MARK: - 格式化工具

enum Fmt {
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--:--" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func longDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 分钟" }
        let total = Int(seconds.rounded())
        if total >= 3600 {
            return "\(total / 3600) 小时 \((total % 3600) / 60) 分钟"
        }
        return "\(total / 60) 分钟"
    }

    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: value)
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}
