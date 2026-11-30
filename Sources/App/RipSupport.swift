import Foundation
import CryptoKit
import ImageIO
import CoreGraphics

// MARK: - PCM 工具

enum PCMTools {

    private static let crcTable: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) != 0 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1
        }
        return value
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        updateCRC(&crc, data)
        return crc ^ 0xFFFF_FFFF
    }

    private static func updateCRC(_ crc: inout UInt32, _ data: Data) {
        data.withUnsafeBytes { raw in
            for byte in raw.bindMemory(to: UInt8.self) {
                crc = (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xFF)]
            }
        }
    }

    static func crc32OfWAV(_ url: URL) -> UInt32 {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        _ = handle.readData(ofLength: 44)
        var crc: UInt32 = 0xFFFF_FFFF
        while true {
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            updateCRC(&crc, chunk)
        }
        return crc ^ 0xFFFF_FFFF
    }

    static func crc32OfAIFF(_ url: URL) -> UInt32 {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        let total = Encoder.fileSize(url)
        let header = handle.readData(ofLength: 12)
        guard header.count == 12, String(decoding: header.prefix(4), as: UTF8.self) == "FORM" else { return 0 }

        var offset: Int64 = 12
        while offset + 8 <= total {
            handle.seek(toFileOffset: UInt64(offset))
            let chunkHeader = handle.readData(ofLength: 8)
            guard chunkHeader.count == 8 else { break }
            let identifier = String(decoding: chunkHeader.prefix(4), as: UTF8.self)
            let size = Int64(chunkHeader.dropFirst(4).reduce(0) { $0 * 256 + Int64($1) })
            if identifier == "SSND", size > 8 {
                var remaining = size - 8
                handle.seek(toFileOffset: UInt64(offset + 16))
                var crc: UInt32 = 0xFFFF_FFFF
                while remaining > 0 {
                    let chunk = handle.readData(ofLength: Int(min(remaining, 1 << 20)))
                    guard !chunk.isEmpty else { break }
                    updateCRC(&crc, chunk)
                    remaining -= Int64(chunk.count)
                }
                return crc ^ 0xFFFF_FFFF
            }
            offset += 8 + size + (size % 2)
        }
        return 0
    }

    static func sha1(_ data: Data) -> String {
        Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 16bit 立体声 PCM 峰值归一化（目标 -0.3 dBFS）
    static func normalized(_ input: Data) -> Data {
        guard input.count >= 4 else { return input }
        var peak: Int = 0
        input.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for sample in samples {
                peak = max(peak, abs(Int(sample)))
            }
        }
        guard peak > 0 else { return input }
        let target = 0.97 * 32767.0
        let gain = target / Double(peak)
        guard gain > 1.0 || gain < 0.999 else { return input }
        guard gain <= 8.0 else { return input }

        var output = input
        output.withUnsafeMutableBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for index in samples.indices {
                let value = Double(samples[index]) * gain
                samples[index] = Int16(max(-32768, min(32767, value.rounded())))
            }
        }
        return output
    }
}

// MARK: - 输出路径

enum OutputPlanner {

    static func directory(base: URL, layout: OutputLayout, metadata: DiscMetadata) -> URL {
        func component(_ raw: String, fallback: String) -> String {
            let value = Encoder.safeFileName(raw)
            return value == "未命名" ? fallback : value
        }
        let artist = component(metadata.albumArtistOrArtist, fallback: "未知艺术家")
        let album = component(metadata.album, fallback: "未知专辑")
        switch layout {
        case .flat:        return base
        case .artist:      return base.appendingPathComponent(artist, isDirectory: true)
        case .album:       return base.appendingPathComponent(album, isDirectory: true)
        case .artistAlbum: return base.appendingPathComponent(artist, isDirectory: true)
                                       .appendingPathComponent(album, isDirectory: true)
        }
    }

    /// 返回 nil 表示按策略跳过
    static func resolve(_ desired: URL, policy: ExistingFilePolicy) -> URL? {
        guard FileManager.default.fileExists(atPath: desired.path) else { return desired }
        switch policy {
        case .skip:
            return nil
        case .overwrite:
            try? FileManager.default.removeItem(at: desired)
            return desired
        case .uniquify:
            return Encoder.uniqueURL(desired)
        }
    }
}

// MARK: - FLAC 标签 / 封面

enum FLACTagger {

    enum TagError: LocalizedError {
        case notFLAC
        case malformed

        var errorDescription: String? {
            switch self {
            case .notFLAC:   return "不是有效的 FLAC 文件"
            case .malformed: return "FLAC 元数据块损坏"
            }
        }
    }

    static func write(fields: [String: String], cover: Data?, to url: URL) throws {
        var data = try Data(contentsOf: url)
        guard data.count > 4, data.prefix(4) == Data("fLaC".utf8) else {
            throw TagError.notFLAC
        }

        var offset = 4
        var streamInfo: Data?
        var preserved: [(type: UInt8, payload: Data)] = []

        while offset + 4 <= data.count {
            let header = data[offset]
            let type = header & 0x7F
            let last = (header & 0x80) != 0
            let length = (Int(data[offset + 1]) << 16) | (Int(data[offset + 2]) << 8) | Int(data[offset + 3])
            guard offset + 4 + length <= data.count else { throw TagError.malformed }
            let payload = data.subdata(in: (offset + 4)..<(offset + 4 + length))

            if type == 0 {
                streamInfo = payload
            } else if type != 4 && type != 6 {
                preserved.append((type, payload))
            }

            offset += 4 + length
            if last { break }
        }

        guard let streamInfo else { throw TagError.malformed }
        let audio = data.subdata(in: offset..<data.count)

        var blocks: [(type: UInt8, payload: Data)] = [(0, streamInfo)]
        blocks.append(contentsOf: preserved)

        let vendor = "Extract CD 1.6.0"
        var comments = Data()
        appendLE32(&comments, UInt32(vendor.utf8.count))
        comments.append(contentsOf: Array(vendor.utf8))
        let pairs = fields.filter { !$0.value.isEmpty }
            .map { "\($0.key.uppercased())=\($0.value)" }
            .sorted()
        appendLE32(&comments, UInt32(pairs.count))
        for pair in pairs {
            let bytes = Array(pair.utf8)
            appendLE32(&comments, UInt32(bytes.count))
            comments.append(contentsOf: bytes)
        }
        blocks.append((4, comments))

        if let cover, !cover.isEmpty {
            var picture = Data()
            appendBE32(&picture, 3)                 // front cover
            let mime = cover.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
            appendBE32(&picture, UInt32(mime.utf8.count))
            picture.append(contentsOf: Array(mime.utf8))
            let description = "Cover"
            appendBE32(&picture, UInt32(description.utf8.count))
            picture.append(contentsOf: Array(description.utf8))
            let (width, height) = imageSize(cover)
            appendBE32(&picture, UInt32(width))
            appendBE32(&picture, UInt32(height))
            appendBE32(&picture, 24)
            appendBE32(&picture, 0)
            appendBE32(&picture, UInt32(cover.count))
            picture.append(cover)
            blocks.append((6, picture))
        }

        var output = Data("fLaC".utf8)
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            output.append((isLast ? 0x80 : 0x00) | block.type)
            output.append(UInt8((block.payload.count >> 16) & 0xFF))
            output.append(UInt8((block.payload.count >> 8) & 0xFF))
            output.append(UInt8(block.payload.count & 0xFF))
            output.append(block.payload)
        }
        output.append(audio)
        try output.write(to: url, options: .atomic)
    }

    private static func appendLE32(_ data: inout Data, _ value: UInt32) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    private static func appendBE32(_ data: inout Data, _ value: UInt32) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func imageSize(_ data: Data) -> (Int, Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        return (width, height)
    }
}
