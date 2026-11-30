import Foundation

/// 为 AIFF / WAV 写入 ID3v2.3 标签（AIFF 用 `ID3 ` chunk，WAV 用 `id3 ` chunk）。
/// 只改元数据块，不动音频数据；写入前会移除旧的 ID3 chunk。
enum ID3Tagger {

    enum TagError: LocalizedError {
        case unsupported
        case malformed

        var errorDescription: String? {
            switch self {
            case .unsupported: return "不是 AIFF / WAV 文件"
            case .malformed:   return "音频文件结构损坏"
            }
        }
    }

    static func write(fields: [String: String], cover: Data?, to url: URL) throws {
        var data = try Data(contentsOf: url)
        guard data.count >= 12 else { throw TagError.malformed }

        let tag = buildTag(fields: fields, cover: cover)
        if data.prefix(4) == Data("RIFF".utf8), data[8..<12] == Data("WAVE".utf8) {
            try rewrite(&data, littleEndian: true, chunkID: "id3 ", tag: tag)
        } else if data.prefix(4) == Data("FORM".utf8),
                  data[8..<12] == Data("AIFF".utf8) || data[8..<12] == Data("AIFC".utf8) {
            try rewrite(&data, littleEndian: false, chunkID: "ID3 ", tag: tag)
        } else {
            throw TagError.unsupported
        }
        try data.write(to: url, options: .atomic)
    }

    // MARK: chunk 重写

    private static func rewrite(_ data: inout Data, littleEndian: Bool, chunkID: String, tag: Data) throws {
        var chunks: [(String, Data)] = []
        var offset = 12
        while offset + 8 <= data.count {
            let id = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
            let size = littleEndian ? readLE32(data, offset + 4) : readBE32(data, offset + 4)
            guard offset + 8 + size <= data.count else { throw TagError.malformed }
            let payload = data.subdata(in: (offset + 8)..<(offset + 8 + size))
            if id != "id3 " && id != "ID3 " {
                chunks.append((id, payload))
            }
            offset += 8 + size + (size % 2)
        }

        var output = Data()
        let magic = littleEndian ? "RIFF" : "FORM"
        output.append(contentsOf: Array(magic.utf8))
        output.append(contentsOf: [0, 0, 0, 0])
        output.append(contentsOf: data[8..<12])

        for (id, payload) in chunks {
            output.append(contentsOf: Array(id.utf8))
            appendSize(&output, payload.count, littleEndian: littleEndian)
            output.append(payload)
            if payload.count % 2 == 1 { output.append(0) }
        }

        if !tag.isEmpty {
            output.append(contentsOf: Array(chunkID.utf8))
            appendSize(&output, tag.count, littleEndian: littleEndian)
            output.append(tag)
            if tag.count % 2 == 1 { output.append(0) }
        }

        let total = output.count - 8
        if littleEndian {
            var value = UInt32(total).littleEndian
            output.replaceSubrange(4..<8, with: withUnsafeBytes(of: &value) { Data($0) })
        } else {
            var value = UInt32(total).bigEndian
            output.replaceSubrange(4..<8, with: withUnsafeBytes(of: &value) { Data($0) })
        }
        data = output
    }

    private static func appendSize(_ data: inout Data, _ size: Int, littleEndian: Bool) {
        var value = littleEndian ? UInt32(size).littleEndian : UInt32(size).bigEndian
        withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
    }

    private static func readLE32(_ data: Data, _ offset: Int) -> Int {
        Int(data[offset]) | (Int(data[offset + 1]) << 8) | (Int(data[offset + 2]) << 16) | (Int(data[offset + 3]) << 24)
    }

    private static func readBE32(_ data: Data, _ offset: Int) -> Int {
        (Int(data[offset]) << 24) | (Int(data[offset + 1]) << 16) | (Int(data[offset + 2]) << 8) | Int(data[offset + 3])
    }

    // MARK: ID3

    static func buildTag(fields: [String: String], cover: Data?) -> Data {
        var frames = Data()

        func text(_ id: String, _ value: String) {
            guard !value.isEmpty else { return }
            var body = Data([0x01, 0xFF, 0xFE])          // UTF-16 LE with BOM
            for unit in value.utf16 {
                var little = unit.littleEndian
                withUnsafeBytes(of: &little) { body.append(contentsOf: $0) }
            }
            frames.append(frame(id, body))
        }

        func userText(_ description: String, _ value: String) {
            guard !value.isEmpty else { return }
            var body = Data([0x01, 0xFF, 0xFE])
            let descriptionData = utf16LE(description)
            body.append(descriptionData)
            body.append(contentsOf: [0x00, 0x00])
            for unit in value.utf16 {
                var little = unit.littleEndian
                withUnsafeBytes(of: &little) { body.append(contentsOf: $0) }
            }
            frames.append(frame("TXXX", body))
        }

        text("TIT2", fields["TITLE"] ?? "")
        text("TPE1", fields["ARTIST"] ?? "")
        text("TALB", fields["ALBUM"] ?? "")
        text("TPE2", fields["ALBUMARTIST"] ?? "")
        if let track = fields["TRACKNUMBER"] {
            let total = fields["TRACKTOTAL"] ?? ""
            text("TRCK", total.isEmpty ? track : "\(track)/\(total)")
        }
        text("TPOS", fields["DISCNUMBER"] ?? "")
        text("TYER", fields["DATE"] ?? "")
        text("TCON", fields["GENRE"] ?? "")
        text("TCOM", fields["COMPOSER"] ?? "")
        text("TPE3", fields["CONDUCTOR"] ?? "")
        text("TPUB", fields["LABEL"] ?? "")
        text("TCOP", fields["COPYRIGHT"] ?? "")
        text("TSRC", fields["ISRC"] ?? "")
        userText("UPC", fields["BARCODE"] ?? "")
        userText("PERFORMER", fields["PERFORMER"] ?? "")

        let lyrics = fields["LYRICS"] ?? ""
        if !lyrics.isEmpty {
            var body = Data([0x01])
            body.append(contentsOf: Array("eng".utf8))
            body.append(utf16LE(""))
            body.append(contentsOf: [0x00, 0x00])
            for unit in lyrics.utf16 {
                var little = unit.littleEndian
                withUnsafeBytes(of: &little) { body.append(contentsOf: $0) }
            }
            frames.append(frame("USLT", body))
        }

        if let cover, !cover.isEmpty {
            var body = Data([0x00])
            let mime = cover.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
            body.append(contentsOf: Array(mime.utf8))
            body.append(0)
            body.append(3)
            body.append(0)
            body.append(cover)
            frames.append(frame("APIC", body))
        }

        guard !frames.isEmpty else { return Data() }

        var output = Data("ID3".utf8)
        output.append(contentsOf: [3, 0, 0])
        output.append(contentsOf: syncSafe(frames.count))
        output.append(frames)
        return output
    }

    private static func frame(_ id: String, _ body: Data) -> Data {
        var data = Data(id.utf8)
        var size = UInt32(body.count).bigEndian
        withUnsafeBytes(of: &size) { data.append(contentsOf: $0) }
        data.append(contentsOf: [0, 0])
        data.append(body)
        return data
    }

    private static func utf16LE(_ text: String) -> Data {
        var data = Data()
        for unit in text.utf16 {
            var little = unit.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        return data
    }

    private static func syncSafe(_ value: Int) -> Data {
        Data([
            UInt8((value >> 21) & 0x7F),
            UInt8((value >> 14) & 0x7F),
            UInt8((value >> 7) & 0x7F),
            UInt8(value & 0x7F)
        ])
    }
}
