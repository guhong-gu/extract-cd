import Foundation

struct ScanSnapshot {
    var drives: [Drive]
    var mounts: [MountedAudioCD]
    var disc: Disc?

    var mountedDisc: MountedAudioCD? { mounts.first }
}

enum DiscScanner {

    // 缓存：避免轮询时反复读取光盘上的 AIFF 头
    private static var cacheKey: String = ""
    private static var cachedDisc: Disc?
    private static var cacheLock = NSLock()
    private static var tocAttemptedAt: [String: Date] = [:]

    static func scan() -> ScanSnapshot {
        let drives = CDHardware.drives()
        let mounts = MountScanner.audioCDs()

        var disc: Disc?
        if let mount = mounts.first {
            let key = cacheKey(for: mount)
            cacheLock.lock()
            let cached = (key == cacheKey) ? cachedDisc : nil
            cacheLock.unlock()

            if let cached {
                disc = cached
            } else if let built = buildDisc(from: mount) {
                cacheLock.lock()
                cacheKey = key
                cachedDisc = built
                cacheLock.unlock()
                disc = built
            }
        } else {
            cacheLock.lock()
            if cacheKey != "" { cacheKey = ""; cachedDisc = nil }
            cacheLock.unlock()
        }

        /* 有盘但没有挂载：尝试直接从 TOC 建立信息（失败时 8 秒内不重复尝试） */
        if disc == nil, let drive = drives.first(where: { $0.hasMedia }) {
            let key = drive.bsd.isEmpty ? "drive\(drive.index)" : drive.bsd
            let last = tocAttemptedAt[key]
            if last == nil || Date().timeIntervalSince(last!) > 8 {
                if let direct = directDisc(drive: drive) {
                    disc = direct
                    tocAttemptedAt.removeValue(forKey: key)
                } else {
                    tocAttemptedAt[key] = Date()
                }
            }
        }

        return ScanSnapshot(drives: drives, mounts: mounts, disc: disc)
    }

    /// 手动刷新时强制重建（CD-Text、时长等可能变化）
    static func invalidateCache() {
        cacheLock.lock()
        cacheKey = ""
        cachedDisc = nil
        tocAttemptedAt.removeAll()
        cacheLock.unlock()
        CDText.invalidate()
    }

    private static func cacheKey(for mount: MountedAudioCD) -> String {
        var key = mount.mountPath + "|" + mount.device
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: mount.mountPath),
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]) {
            let files = entries
                .filter { isAudioFile($0) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for file in files {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                key += "|\(file.lastPathComponent):\(size)"
            }
        }
        return key
    }

    private static func isAudioFile(_ url: URL) -> Bool {
        ["aiff", "aif", "aifc", "wav"].contains(url.pathExtension.lowercased())
    }

    static func buildDisc(from mount: MountedAudioCD) -> Disc? {
        let directory = URL(fileURLWithPath: mount.mountPath)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        let files = entries
            .filter(isAudioFile)
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !files.isEmpty else { return nil }

        let cdText = CDText.titles()
        var tracks: [Track] = []
        for (offset, url) in files.enumerated() {
            let number = offset + 1
            let duration = AudioFileInfo.duration(of: url)
            var title = cleanTitle(url.deletingPathExtension().lastPathComponent, number: number)
            if let text = cdText[number], !text.isEmpty { title = text }
            tracks.append(Track(number: number,
                                title: title,
                                startLBA: 0,
                                frames: Int((duration * 75).rounded()),
                                isAudio: true,
                                sourceURL: url))
        }

        let disc = Disc(name: mount.volumeName,
                        mountPath: mount.mountPath,
                        deviceBSD: mount.bsd,
                        tracks: tracks,
                        source: .mounted)
        return enrichWithTOC(disc)
    }

    static func directDisc(drive: Drive) -> Disc? {
        let hardware = CDHardware()
        do {
            try hardware.open(index: drive.index)
            defer { hardware.close() }
            let tocResult = try hardware.readTOCWithLeadout()
            let tracks = tocResult.tracks.filter(\.isAudio)
            guard !tracks.isEmpty else { return nil }
            let titles = CDText.titles()
            let named = tracks.map { track -> Track in
                var copy = track
                if let text = titles[track.number], !text.isEmpty { copy.title = text }
                return copy
            }
            return Disc(name: "音频 CD",
                        mountPath: nil,
                        deviceBSD: drive.bsd.isEmpty ? nil : drive.bsd,
                        tracks: named,
                        source: .direct,
                        leadoutLBA: tocResult.leadout)
        } catch {
            return nil
        }
    }

    /// 挂载模式下补充精确的 LBA / lead-out，供 MusicBrainz Disc ID 计算使用
    static func enrichWithTOC(_ disc: Disc) -> Disc {
        guard let bsd = disc.deviceBSD, !bsd.isEmpty else { return disc }
        guard let drive = CDHardware.drives().first(where: { $0.bsd == bsd }) else { return disc }
        let hardware = CDHardware()
        guard (try? hardware.open(index: drive.index)) != nil else { return disc }
        defer { hardware.close() }
        guard let result = try? hardware.readTOCWithLeadout() else { return disc }

        var updated = disc
        var matched = 0
        for index in updated.tracks.indices {
            if let found = result.tracks.first(where: { $0.number == updated.tracks[index].number }) {
                updated.tracks[index].startLBA = found.startLBA
                updated.tracks[index].frames = found.frames
                matched += 1
            }
        }
        guard matched == updated.tracks.count else { return disc }
        updated.leadoutLBA = result.leadout
        return updated
    }

    static func cleanTitle(_ raw: String, number: Int) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return String(format: "Track %02d", number) }

        // 形如 "Track 01"、"曲目 03"、"Audio 05" 的占位名
        if text.range(of: #"^(track|曲目|音轨|audio)\s*[-_ ]?\d{1,2}$"#,
                      options: [.regularExpression, .caseInsensitive]) != nil {
            return String(format: "Track %02d", number)
        }

        // 形如 "01 - Song" / "01 Song" / "01_Song"
        if let range = text.range(of: #"^\d{1,2}\s*[-_.]?\s*"#, options: .regularExpression),
           range.lowerBound == text.startIndex {
            let stripped = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !stripped.isEmpty { text = stripped }
        }

        if text.isEmpty || text.range(of: #"^\d+$"#, options: .regularExpression) != nil {
            return String(format: "Track %02d", number)
        }
        return text
    }
}

// MARK: - CD-Text

enum CDText {
    private static var cacheKey = ""
    private static var cache: [Int: String] = [:]

    static func invalidate() {
        cacheKey = ""
        cache = [:]
    }

    static func titles() -> [Int: String] {
        let mounts = MountScanner.audioCDs()
        let key = mounts.first?.mountPath ?? ""
        if key == cacheKey { return cache }

        let result = Shell.run("/usr/bin/drutil", ["-drive", "1", "cdtext"], timeout: 8)
        var titles: [Int: String] = [:]
        if result.succeeded {
            titles = parse(result.output)
        }
        cacheKey = key
        cache = titles
        return titles
    }

    static func parse(_ output: String) -> [Int: String] {
        var titles: [Int: String] = [:]
        let patterns = [
            #"^(?:track|曲目|音轨)\s*0*(\d{1,2})\s*[:\-–\.]\s*(.+)$"#,
            #"^0*(\d{1,2})\s*[:\-–\.]\s*(.+)$"#
        ]
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                    continue
                }
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                guard let match = regex.firstMatch(in: line, range: range),
                      match.numberOfRanges == 3,
                      let numberRange = Range(match.range(at: 1), in: line),
                      let textRange = Range(match.range(at: 2), in: line),
                      let number = Int(line[numberRange]) else { continue }
                let text = String(line[textRange]).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty, titles[number] == nil {
                    titles[number] = text
                }
                break
            }
        }
        return titles
    }
}
