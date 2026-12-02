import Foundation
import CryptoKit

struct TrackArtifact {
    let track: Track
    let url: URL
    let pcmSHA1: String
    let crc32: UInt32
    let fileBytes: Int64
    let c2Errors: Int
    let retries: Int
    let verified: Bool?
}

struct RipReport {
    let metadata: DiscMetadata
    let driveName: String
    let engineName: String
    let speedLabel: String
    let format: OutputFormat
    let settings: AudioSettings
    let qualityMode: RipQualityMode
    let securePasses: Int
    let secureStrict: Bool
    let startedAt: Date
    let finishedAt: Date
    let tracks: [TrackArtifact]

    var album: String { metadata.album }
    var artist: String { metadata.artist }
    var verifyFailures: Int { tracks.filter { $0.verified == false }.count }
    var verifiedCount: Int { tracks.filter { $0.verified != nil }.count }
    var readErrors: Int { tracks.reduce(0) { $0 + $1.c2Errors } }
    var totalRetries: Int { tracks.reduce(0) { $0 + $1.retries } }
}

enum EncoderError: LocalizedError {
    case conversionFailed(String)

    var errorDescription: String? {
        switch self {
        case .conversionFailed(let message): return "音频转码失败：\(message)"
        }
    }
}

enum Encoder {

    // MARK: WAV

    static func wavHeader(dataBytes: Int) -> Data {
        var data = Data()
        func appendU32(_ value: Int) {
            var little = UInt32(truncatingIfNeeded: value).littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        func appendU16(_ value: Int) {
            var little = UInt16(truncatingIfNeeded: value).littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }

        data.append(contentsOf: Array("RIFF".utf8))
        appendU32(dataBytes + 36)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendU32(16)
        appendU16(1)          // PCM
        appendU16(2)          // 立体声
        appendU32(44100)
        appendU32(176_400)
        appendU16(4)
        appendU16(16)
        data.append(contentsOf: Array("data".utf8))
        appendU32(dataBytes)
        return data
    }

    // MARK: 转码

    static func transcode(source: URL, to output: URL, format: OutputFormat, audio: AudioSettings) throws {
        if FileManager.default.fileExists(atPath: output.path) {
            try? FileManager.default.removeItem(at: output)
        }

        var input = source
        var temporary: URL?
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }

        /* FLAC/ALAC 的 24bit 由编码器按源位深决定，先转成 24bit WAV 再编码 */
        if audio.bitDepth == .d24, format == .flac || format == .alac {
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("extractcd-24bit-\(UUID().uuidString).wav")
            let prep = Shell.run("/usr/bin/afconvert",
                                 ["-f", "WAVE", "-d", "LEI24", source.path, temp.path], timeout: 900)
            if prep.succeeded {
                input = temp
                temporary = temp
            }
        }

        var arguments = ["-f", format.fileType,
                         "-d", format.dataFormat(bitDepth: audio.bitDepth, sampleRate: audio.sampleRate)]
        if audio.channels != .source {
            arguments += ["-c", String(audio.channels.rawValue)]
        }
        if format == .aac {
            arguments += ["-b", String(audio.aacBitrate * 1000)]
        }
        if format == .flac {
            arguments += ["-q", String(audio.flacCompression.rawValue)]
        }
        arguments += [input.path, output.path]

        let result = Shell.run("/usr/bin/afconvert", arguments, timeout: 900)
        guard result.succeeded, FileManager.default.fileExists(atPath: output.path) else {
            throw EncoderError.conversionFailed(result.output.isEmpty ? "afconvert 返回 \(result.status)" : result.output)
        }
    }

    // MARK: 校验

    static func sha1(file url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        var hasher = Insecure.SHA1()
        while true {
            let data = handle.readData(ofLength: 1 << 20)
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fileSize(_ url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// 从 AIFF 中提取 PCM（SSND 块）并计算 SHA1；解析失败时退回整文件校验
    static func sha1PCM(file url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }

        let total = fileSize(url)
        let header = handle.readData(ofLength: 12)
        guard header.count == 12,
              String(decoding: header.prefix(4), as: UTF8.self) == "FORM" else {
            return sha1(file: url)
        }

        var offset: Int64 = 12
        while offset + 8 <= total {
            handle.seek(toFileOffset: UInt64(offset))
            let chunkHeader = handle.readData(ofLength: 8)
            guard chunkHeader.count == 8 else { break }
            let identifier = String(decoding: chunkHeader.prefix(4), as: UTF8.self)
            let size = Int64(chunkHeader.dropFirst(4).reduce(0) { $0 * 256 + Int64($1) })

            if identifier == "SSND", size > 8 {
                var remaining = size - 8
                handle.seek(toFileOffset: UInt64(offset + 8 + 8))
                var hasher = Insecure.SHA1()
                while remaining > 0 {
                    let chunk = Int(min(remaining, 1 << 20))
                    let data = handle.readData(ofLength: chunk)
                    guard !data.isEmpty else { break }
                    hasher.update(data: data)
                    remaining -= Int64(data.count)
                }
                return hasher.finalize().map { String(format: "%02x", $0) }.joined()
            }
            offset += 8 + size + (size % 2)
        }
        return sha1(file: url)
    }

    // MARK: 文件名

    static func safeFileName(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\u{0}")
        text = text.components(separatedBy: illegal).joined(separator: "-")
        while text.contains("--") { text = text.replacingOccurrences(of: "--", with: "-") }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        if text.count > 90 { text = String(text.prefix(90)).trimmingCharacters(in: .whitespaces) }
        return text.isEmpty ? "未命名" : text
    }

    static func trackFileName(number: Int, title: String, format: OutputFormat,
                              pattern: String = "%n - %t", artist: String = "", album: String = "") -> String {
        var name = pattern.isEmpty ? "%n - %t" : pattern
        name = name.replacingOccurrences(of: "%%", with: "\u{0}")
        name = name.replacingOccurrences(of: "%n", with: String(format: "%02d", number))
        name = name.replacingOccurrences(of: "%N", with: String(number))
        name = name.replacingOccurrences(of: "%t", with: title)
        name = name.replacingOccurrences(of: "%a", with: artist)
        name = name.replacingOccurrences(of: "%A", with: album)
        name = name.replacingOccurrences(of: "\u{0}", with: "%")
        if name.trimmingCharacters(in: .whitespaces).isEmpty { name = title }
        return "\(safeFileName(name)).\(format.ext)"
    }

    static func uniqueURL(_ desired: URL) -> URL {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: desired.path) else { return desired }
        let directory = desired.deletingLastPathComponent()
        let base = desired.deletingPathExtension().lastPathComponent
        let ext = desired.pathExtension
        for index in 2...99 {
            let candidate = directory.appendingPathComponent("\(base) (\(index)).\(ext)")
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
        }
        return directory.appendingPathComponent("\(base)-\(Int(Date().timeIntervalSince1970)).\(ext)")
    }

    // MARK: CUE / 日志

    static func writeCue(report: RipReport, to url: URL) throws {
        var lines: [String] = []
        lines.append("REM 由 Extract CD生成 \(Fmt.clock(report.finishedAt))")
        lines.append("REM 引擎：\(report.engineName)")
        lines.append("REM 倍速：\(report.speedLabel)")
        lines.append("TITLE \"\(cueEscape(report.album))\"")
        lines.append("PERFORMER \"\(cueEscape(report.artist))\"")
        for artifact in report.tracks {
            lines.append("FILE \"\(cueEscape(artifact.url.lastPathComponent))\" WAVE")
            lines.append(String(format: "  TRACK %02d AUDIO", artifact.track.number))
            lines.append("    TITLE \"\(cueEscape(artifact.track.title))\"")
            if !report.artist.isEmpty {
                lines.append("    PERFORMER \"\(cueEscape(report.artist))\"")
            }
            lines.append("    INDEX 01 00:00:00")
        }
        try lines.joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
    }

    static func writeLog(report: RipReport, to url: URL) throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let totalSeconds = report.tracks.reduce(0.0) { $0 + $1.track.duration }
        let failures = report.tracks.filter { $0.c2Errors > 0 }.count

        var lines: [String] = []
        lines.append("Extract CD日志")
        lines.append("============================================================")
        lines.append("专辑        : \(report.album)")
        lines.append("艺术家      : \(report.artist.isEmpty ? "未知" : report.artist)")
        lines.append("专辑艺术家  : \(report.metadata.albumArtist.isEmpty ? "-" : report.metadata.albumArtist)")
        lines.append("年份        : \(report.metadata.year.isEmpty ? "-" : report.metadata.year)")
        lines.append("流派        : \(report.metadata.genre.isEmpty ? "-" : report.metadata.genre)")
        lines.append("厂牌        : \(report.metadata.label.isEmpty ? "-" : report.metadata.label)")
        lines.append("UPC/EAN     : \(report.metadata.upc.isEmpty ? "-" : report.metadata.upc)")
        lines.append("光驱        : \(report.driveName)")
        lines.append("引擎        : \(report.engineName)")
        lines.append("倍速        : \(report.speedLabel)")
        lines.append("质量模式    : \(report.qualityMode.title)")
        lines.append("输出格式    : \(report.format.title)")
        lines.append("采样率      : \(report.settings.sampleRate == .source ? "44.1 kHz" : "\(report.settings.sampleRate.rawValue) Hz")")
        lines.append("位深        : \(report.settings.bitDepth.title)")
        lines.append("声道        : \(report.settings.channels.title)")
        lines.append("开始时间    : \(formatter.string(from: report.startedAt))")
        lines.append("结束时间    : \(formatter.string(from: report.finishedAt))")
        lines.append("总时长      : \(Fmt.duration(totalSeconds))")
        lines.append("曲目数量    : \(report.tracks.count)")
        lines.append("")
        lines.append("曲目明细")
        lines.append("------------------------------------------------------------")
        for artifact in report.tracks {
            let sha = artifact.pcmSHA1.isEmpty ? "-" : artifact.pcmSHA1
            let verify = artifact.verified == nil ? "-" : (artifact.verified! ? "OK" : "不一致")
            lines.append(String(format: " %02d  %@  ·  %@", artifact.track.number,
                                artifact.track.durationText, artifact.url.lastPathComponent))
            lines.append(String(format: "      SHA1 %@  ·  CRC32 %08X  ·  校验 %@  ·  错误 %d  ·  重读 %d",
                                sha, artifact.crc32, verify, artifact.c2Errors, artifact.retries))
        }
        lines.append("")
        lines.append("质量报告")
        lines.append("------------------------------------------------------------")
        lines.append("读取错误合计: \(report.readErrors)")
        lines.append("重读次数合计: \(report.totalRetries)")
        if report.qualityMode == .secure {
            lines.append("安全读取    : 基准 1 遍 + 复读 \(max(0, report.securePasses - 1)) 遍\(report.secureStrict ? "（严格）" : "")")
            if report.verifiedCount == 0 {
                lines.append("安全校验    : 未执行（该读取模式不校验）")
            } else {
                lines.append(report.verifyFailures == 0 ? "安全校验    : 全部一致" : "安全校验    : \(report.verifyFailures) 首不一致")
            }
        } else {
            lines.append("安全校验    : 未启用（Burst 模式）")
        }
        lines.append("C2 错误     : 驱动未提供 C2 指针，已用逐块/逐扇区重读替代")
        lines.append("AccurateRip : 未启用（需要 AccurateRip 数据库协议）")
        lines.append("")
        lines.append(failures == 0
                     ? "结果        : 全部曲目读取过程中未报告错误"
                     : "结果        : \(failures) 首曲目读取时报告过错误，已做重读")
        let depth = report.settings.bitDepth.rawValue
        let rate = report.settings.sampleRate == .source ? 44100 : report.settings.sampleRate.rawValue
        lines.append("说明        : 抓取结果为 \(rate) Hz / \(depth) bit PCM；SHA1 与 CRC32 针对 PCM 数据。")
        lines.append("============================================================")
        try lines.joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private static func cueEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "'").trimmingCharacters(in: .whitespaces)
    }
}
