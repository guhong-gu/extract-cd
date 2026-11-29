import Foundation

/// 演示光盘数据：既用于界面体验，也用于自检（--selftest）
enum DemoData {
    static let titles = ["Opening Lines", "Neon Harbour", "Slow Motion", "Paper Planes",
                         "Midnight Drive", "Velvet Room", "Ocean Floor", "Afterglow",
                         "Static Bloom", "Homecoming", "Last Train", "Outro"]

    static let durations: [Double] = [192, 231, 178, 245, 203, 256, 187, 224, 169, 238, 212, 141]

    static func tracks() -> [Track] {
        var result: [Track] = []
        var seed = 0
        for (index, title) in titles.enumerated() {
            seed = (seed * 17 + index * 31 + 7) % 97
            let duration = durations[index % durations.count]
            let frames = Int(duration * 75) + seed
            result.append(Track(number: index + 1,
                                title: title,
                                startLBA: index * 10_000,
                                frames: frames,
                                isAudio: true,
                                sourceURL: nil))
        }
        return result
    }

    /// 生成一段轻音乐和弦，用于自检与演示（16bit / 44.1kHz / 立体声 WAV）
    static func writeTone(to url: URL, seconds: Double, baseFrequency: Double = 220) throws {
        let rate = 44100.0
        let frames = Int(seconds * rate)
        var data = Data(capacity: 44 + frames * 4)
        data.append(Encoder.wavHeader(dataBytes: frames * 4))

        let blockFrames = 4096
        var written = 0
        while written < frames {
            let count = min(blockFrames, frames - written)
            var block = Data(capacity: count * 4)
            for offset in 0..<count {
                let time = Double(written + offset) / rate
                let envelope = min(1, time / 0.4) * min(1, max(0, (seconds - time) / 0.5))
                let value = envelope * (0.15 * sin(2 * .pi * baseFrequency * time)
                                        + 0.08 * sin(2 * .pi * baseFrequency * 1.5 * time)
                                        + 0.05 * sin(2 * .pi * baseFrequency * 2 * time))
                let sample = Int16(max(-1, min(1, value)) * 14_000)
                var little = sample.littleEndian
                withUnsafeBytes(of: &little) { block.append(contentsOf: $0) }
                withUnsafeBytes(of: &little) { block.append(contentsOf: $0) }
            }
            data.append(block)
            written += count
        }
        try data.write(to: url)
    }

    static func disc() -> Disc {
        Disc(name: "The Demo Sessions",
             mountPath: nil,
             deviceBSD: nil,
             tracks: tracks(),
             source: .demo)
    }
}
