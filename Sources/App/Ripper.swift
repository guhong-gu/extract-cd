import Foundation
import CryptoKit

// MARK: - 计划

struct RipPlan {
    var disc: Disc
    var tracks: [Track]
    var album: String
    var artist: String
    var outputDirectory: URL
    var format: OutputFormat
    var speedMultiple: Int
    var engine: EngineKind
    var drive: Drive?
    var driveName: String
    var mount: MountedAudioCD?
    var makeCue: Bool
    var makeLog: Bool
    var isDemo: Bool
    var fileNamePattern: String
    var readOffset: Int
    var metadata: DiscMetadata
    var audio: AudioSettings
    var qualityMode: RipQualityMode
    var securePasses: Int
    var secureStrict: Bool
    var playWhileRipping: Bool
    var playbackVolume: Double
    var playback: CDPlaybackController?
    var outputLayout: OutputLayout
    var existingPolicy: ExistingFilePolicy
    var writeTags: Bool
    var embedCover: Bool
    var coverData: Data?
}

enum RipError: LocalizedError {
    case noDrive
    case noMount
    case readFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noDrive:            return "没有可用的光驱"
        case .noMount:            return "系统没有挂载该音频 CD，无法使用卷读取模式"
        case .readFailed(let detail): return detail
        case .cancelled:          return "抓取已取消"
        }
    }
}

// MARK: - 抓取器

final class RipRunner {
    private let plan: RipPlan
    private let emit: (RipUpdate) -> Void
    private let workDirectory: URL

    private var startedAt = Date()
    private var speedLabel = "最大"
    private var resolvedRetries = 0

    private var playbackEnabled: Bool {
        plan.playWhileRipping && plan.speedMultiple == 1 && plan.playback != nil
    }

    init(plan: RipPlan, emit: @escaping (RipUpdate) -> Void) {
        self.plan = plan
        self.emit = emit
        self.workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cdripper-\(UUID().uuidString)", isDirectory: true)
    }

    // MARK: 入口

    func run() async throws -> RipReport {
        startedAt = Date()
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: plan.outputDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: albumDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDirectory) }

        emit(.status("正在准备…"))
        if plan.playWhileRipping && plan.speedMultiple != 1 {
            emit(.log(.warning, "抓轨时播放只在 1× 下开启；当前倍速下不播放，避免播放队列无限增长"))
        }
        if playbackEnabled, let playback = plan.playback {
            playback.startSession(volume: plan.playbackVolume)
            emit(.log(.info, "抓轨时播放已开启"))
        }
        defer { if playbackEnabled { plan.playback?.stop() } }
        let artifacts: [TrackArtifact]

        if plan.isDemo {
            artifacts = try await runDemo()
        } else if resolvedEngine == .volume {
            artifacts = try await runVolume()
        } else {
            artifacts = try await runDirect()
        }

        let report = RipReport(metadata: plan.metadata,
                               driveName: plan.driveName,
                               engineName: engineName,
                               speedLabel: speedLabel,
                               format: plan.format,
                               settings: plan.audio,
                               qualityMode: plan.qualityMode,
                               securePasses: plan.securePasses,
                               secureStrict: plan.secureStrict,
                               startedAt: startedAt,
                               finishedAt: Date(),
                               tracks: artifacts)

        try writeSidecars(report)
        emit(.overall(1.0))
        emit(.status("完成"))
        return report
    }

    private var albumDirectory: URL {
        OutputPlanner.directory(base: plan.outputDirectory,
                                layout: plan.outputLayout,
                                metadata: plan.metadata)
    }

    private func destination(for track: Track) -> URL? {
        let directory = albumDirectory
        let name = Encoder.trackFileName(number: track.number, title: track.title, format: plan.format,
                                         pattern: plan.fileNamePattern,
                                         artist: plan.metadata.artist,
                                         album: plan.metadata.album)
        return OutputPlanner.resolve(directory.appendingPathComponent(name), policy: plan.existingPolicy)
    }

    private var resolvedEngine: EngineKind {
        switch plan.engine {
        case .volume: return .volume
        case .direct: return .direct
        case .auto:
            // Secure 必须走直读；卷读取只能复制 cddafs 音轨，无法做 EAC 式校验。
            if plan.qualityMode == .secure { return .direct }
            return plan.mount != nil ? .volume : .direct
        }
    }

    private var engineName: String {
        if plan.isDemo { return "演示模式（模拟音频）" }
        if resolvedEngine == .direct { return "直读光驱（/dev/rdiskN + MMC ioctl）" }
        return "系统卷读取（cddafs）"
    }

    private func overall(index: Int, fraction: Double, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(1, (Double(index) + fraction) / Double(total))
    }

    // MARK: 系统卷模式

    private func runVolume() async throws -> [TrackArtifact] {
        guard let mount = plan.mount,
              FileManager.default.fileExists(atPath: mount.mountPath) else {
            throw RipError.noMount
        }

        emit(.log(.info, "使用系统挂载的音轨目录：\(mount.mountPath)"))
        if plan.qualityMode == .secure {
            if plan.secureStrict {
                throw RipError.readFailed("严格安全模式需要直读光驱，卷读取无法校验")
            }
            emit(.log(.warning, "卷读取模式不支持 EAC 式安全校验；本次只做文件复制。需要安全模式请选择“直接访问光驱”。"))
        }
        if plan.readOffset != 0 {
            emit(.log(.warning, "卷读取模式无法应用读取偏移（需要直读光驱）"))
        }
        if plan.speedMultiple > 0 {
            emit(.log(.info, "卷读取模式下倍速以传输限速实现：\(plan.speedMultiple)× ≈ \(plan.speedMultiple * 176) KB/s"))
            speedLabel = "\(plan.speedMultiple)×（传输限速）"
        } else {
            speedLabel = "最大"
        }

        let throttle = plan.speedMultiple > 0 ? Double(plan.speedMultiple * 176_400) : 0
        var artifacts: [TrackArtifact] = []
        let total = plan.tracks.count

        for (index, track) in plan.tracks.enumerated() {
            try Task.checkCancellation()

            guard let source = track.sourceURL else {
                emit(.trackState(track.number, .failed("没有对应的音轨文件")))
                continue
            }
            guard FileManager.default.fileExists(atPath: source.path) else {
                emit(.trackState(track.number, .failed("音轨文件已被移除")))
                continue
            }

            emit(.trackState(track.number, .working))
            emit(.status("正在复制 \(track.title)（\(index + 1)/\(total)）"))
            if playbackEnabled, let playback = plan.playback {
                playback.playFile(url: source, trackNumber: track.number)
            }
            let temporary = workDirectory.appendingPathComponent(String(format: "track%02d.aiff", track.number))

            _ = try await copyThrottled(from: source, to: temporary, bytesPerSecond: throttle) { fraction in
                self.emit(.trackProgress(track.number, fraction * 0.8))
                self.emit(.overall(self.overall(index: index, fraction: fraction * 0.8, total: total)))
            }

            let sha = Encoder.sha1PCM(file: temporary)
            let sourceCRC = PCMTools.crc32OfAIFF(temporary)
            guard let finalURL = destination(for: track) else {
                emit(.trackState(track.number, .warning("已存在，跳过")))
                emit(.log(.info, "跳过已存在文件：\(track.title)"))
                emit(.overall(overall(index: index + 1, fraction: 0, total: total)))
                try? FileManager.default.removeItem(at: temporary)
                continue
            }

            emit(.status("正在编码 \(track.title)"))
            do {
                if plan.format == .aiff, plan.audio.sampleRate == .source,
                   plan.audio.bitDepth == .d16, plan.audio.channels == .source {
                    try FileManager.default.moveItem(at: temporary, to: finalURL)
                } else {
                    try Encoder.transcode(source: temporary, to: finalURL, format: plan.format, audio: plan.audio)
                    try? FileManager.default.removeItem(at: temporary)
                }
            } catch {
                emit(.trackState(track.number, .failed(error.localizedDescription)))
                emit(.log(.error, "\(track.title) 转码失败：\(error.localizedDescription)"))
                continue
            }

            let bytes = Encoder.fileSize(finalURL)
            artifacts.append(TrackArtifact(track: track, url: finalURL, pcmSHA1: sha,
                                           crc32: sourceCRC,
                                           fileBytes: bytes, c2Errors: 0, retries: 0, verified: nil))
            writeTags(for: track, url: finalURL)
            emit(.trackProgress(track.number, 1))
            emit(.trackState(track.number, .done(sha: sha)))
            emit(.overall(overall(index: index + 1, fraction: 0, total: total)))
            emit(.log(.success, "\(track.durationText)  \(finalURL.lastPathComponent)"))
        }

        return artifacts
    }

    // MARK: 直接访问模式

    private func runDirect() async throws -> [TrackArtifact] {
        guard let drive = plan.drive else { throw RipError.noDrive }

        let hardware = CDHardware()
        do {
            try hardware.open(index: drive.index)
        } catch {
            if plan.mount != nil, !MountScanner.audioCDs().isEmpty {
                emit(.log(.warning, "直读设备不可用（\(error.localizedDescription)），自动改用系统卷读取"))
                if plan.qualityMode == .secure {
                    if plan.secureStrict {
                        throw RipError.readFailed("严格安全模式需要直读光驱，卷读取无法校验")
                    }
                    emit(.log(.warning, "安全模式无法在卷读取下执行，本次将退化为普通复制。"))
                }
                return try await runVolume()
            }
            throw RipError.readFailed(error.localizedDescription)
        }
        defer { hardware.close() }

        let device = drive.bsd.isEmpty ? "raw device" : "/dev/r\(drive.bsd)"
        emit(.log(.success, "已连接光驱：\(drive.displayName)（\(device)）"))

        /* 优先设置真实转速；若光驱拒绝，则退回传输限速 */
        var throttleBytesPerSecond: Double = 0
        if plan.speedMultiple > 0 {
            do {
                try hardware.setSpeed(multiple: plan.speedMultiple)
                let actual = hardware.currentSpeed()
                speedLabel = "\(plan.speedMultiple)×（光驱转速）"
                let report = actual > 0 ? "，光驱报告 \(actual) KB/s" : ""
                emit(.log(.success, "光驱转速已设为 \(plan.speedMultiple)×（约 \(plan.speedMultiple * 176) KB/s）\(report)"))
            } catch {
                throttleBytesPerSecond = Double(plan.speedMultiple * 176_400)
                speedLabel = "\(plan.speedMultiple)×（传输限速）"
                emit(.log(.warning, "光驱不接受倍速命令，已改用传输限速：约 \(plan.speedMultiple * 176) KB/s"))
            }
        } else {
            _ = try? hardware.setSpeed(multiple: 0)
            speedLabel = "最大"
            emit(.log(.info, "使用光驱最大读取速度"))
        }

        if plan.readOffset != 0 {
            emit(.log(.info, "读取偏移校正：\(plan.readOffset) 采样（在曲目边界裁剪/补齐）"))
        }

        let toc: [Track]
        do {
            toc = try hardware.readTOC()
        } catch {
            if plan.mount != nil, !MountScanner.audioCDs().isEmpty {
                emit(.log(.warning, "读取 TOC 失败（\(error.localizedDescription)），自动改用系统卷读取"))
                if plan.qualityMode == .secure {
                    if plan.secureStrict {
                        throw RipError.readFailed("严格安全模式需要直读光驱，卷读取无法校验")
                    }
                    emit(.log(.warning, "安全模式无法在卷读取下执行，本次将退化为普通复制。"))
                }
                return try await runVolume()
            }
            throw RipError.readFailed("读取 TOC 失败：\(error.localizedDescription)")
        }
        let byNumber = Dictionary(uniqueKeysWithValues: toc.map { ($0.number, $0) })

        var artifacts: [TrackArtifact] = []
        let total = plan.tracks.count

        for (index, track) in plan.tracks.enumerated() {
            try Task.checkCancellation()

            guard let source = byNumber[track.number] else {
                emit(.trackState(track.number, .failed("TOC 中没有该音轨")))
                continue
            }
            guard source.frames > 0 else {
                emit(.trackState(track.number, .failed("音轨长度为 0")))
                continue
            }

            emit(.trackState(track.number, .working))
            emit(.status("正在读取 \(track.title)（\(index + 1)/\(total)）"))

            if throttleBytesPerSecond == 0, plan.speedMultiple > 0 {
                /* 重读时可能被降速，这里恢复用户选择的速度 */
                _ = try? hardware.setSpeed(multiple: plan.speedMultiple)
            }

            let wavURL = workDirectory.appendingPathComponent(String(format: "track%02d.wav", track.number))
            FileManager.default.createFile(atPath: wavURL.path, contents: nil)
            guard let handle = try? FileHandle(forWritingTo: wavURL) else {
                throw RipError.readFailed("无法写入临时文件")
            }

            var c2Errors = 0
            var retries = 0
            var failedSectors = 0
            var pcmData = Data()

            do {
                let dataBytes = source.frames * Int(CD_SECTOR_RAW)
                handle.write(Encoder.wavHeader(dataBytes: dataBytes))

                var position = 0
                var chunkSize = 32
                let readStartedAt = Date()
                while position < source.frames {
                    try Task.checkCancellation()
                    let count = min(chunkSize, source.frames - position)

                    do {
                        var chunkC2 = 0
                        var chunkRetries = 0
                        let chunk = try readChunk(hardware: hardware,
                                                  lba: source.startLBA + position,
                                                  sectors: count,
                                                  c2: &chunkC2,
                                                  retries: &chunkRetries)
                        c2Errors += chunkC2
                        retries += chunkRetries

                        let pcm = Self.pcmBytes(from: chunk)
                        pcmData.append(contentsOf: pcm)
                        if playbackEnabled, let playback = plan.playback {
                            playback.enqueue(pcm: Data(pcm), trackNumber: track.number)
                        }

                        position += count
                        chunkSize = min(32, chunkSize * 2)
                        let fraction = Double(position) / Double(source.frames)
                        let phase = plan.qualityMode == .secure ? 0.8 : 1.0
                        emit(.trackProgress(track.number, fraction * phase))
                        emit(.overall(overall(index: index, fraction: fraction * phase, total: total)))

                        if throttleBytesPerSecond > 0 {
                            let target = Double(position) * Double(CD_SECTOR_RAW) / throttleBytesPerSecond
                            let elapsed = Date().timeIntervalSince(readStartedAt)
                            if target > elapsed {
                                try await Task.sleep(nanoseconds: UInt64((target - elapsed) * 1_000_000_000))
                            }
                        }
                    } catch {
                        if count > 1 {
                            chunkSize = max(1, count / 2)
                            emit(.log(.warning, "\(track.title) LBA \(source.startLBA + position) 读取失败，缩小读取块重试"))
                            continue
                        }
                        failedSectors += 1
                        retries += 1
                        let silence = [UInt8](repeating: 0, count: Int(CD_SECTOR_RAW))
                        pcmData.append(contentsOf: silence)
                        position += 1
                        let fraction = Double(position) / Double(source.frames)
                        let phase = plan.qualityMode == .secure ? 0.8 : 1.0
                        emit(.trackProgress(track.number, fraction * phase))
                        emit(.overall(overall(index: index, fraction: fraction * phase, total: total)))
                        if failedSectors > 40 {
                            throw RipError.readFailed("\(track.title) 连续读取失败，已中止")
                        }
                    }
                }
            } catch {
                try? handle.close()
                try? FileManager.default.removeItem(at: wavURL)
                if error is CancellationError || Task.isCancelled {
                    throw error
                }
                emit(.trackState(track.number, .failed(error.localizedDescription)))
                emit(.log(.error, "\(track.title) 抓取失败：\(error.localizedDescription)"))
                continue
            }

            var secureResult: SecureVerification?
            if plan.qualityMode == .secure {
                emit(.status("安全模式校验 \(track.title)（\(max(2, plan.securePasses)) 遍读取）"))
                let result = await secureVerify(reference: pcmData, hardware: hardware, source: source,
                                                track: track, index: index, total: total,
                                                pass1FailedSectors: failedSectors,
                                                throttleBytesPerSecond: throttleBytesPerSecond)
                secureResult = result
                c2Errors += result.c2Errors
                retries += result.retries
                if Task.isCancelled {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: wavURL)
                    throw CancellationError()
                }
                if !result.verified && plan.secureStrict {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: wavURL)
                    let message = "安全模式校验失败：\(result.unverifiedSectors) 个扇区无法取得一致读取"
                    emit(.trackState(track.number, .failed(message)))
                    emit(.log(.error, "\(track.title)：\(message)，严格模式下不写出该轨"))
                    emit(.overall(overall(index: index + 1, fraction: 0, total: total)))
                    continue
                }
            }

            var adjusted = pcmData
            if plan.readOffset != 0 {
                adjusted = Self.applyingOffset(pcmData,
                                               samples: plan.readOffset,
                                               startLBA: source.startLBA,
                                               frames: source.frames,
                                               hardware: hardware)
            }
            if plan.audio.normalize {
                adjusted = PCMTools.normalized(adjusted)
                emit(.log(.info, "已进行峰值归一化"))
            }
            handle.write(adjusted)
            try? handle.close()

            let sha = PCMTools.sha1(adjusted)
            let crc = PCMTools.crc32(adjusted)
            guard let finalURL = destination(for: track) else {
                emit(.trackState(track.number, .warning("已存在，跳过")))
                emit(.log(.info, "跳过已存在文件：\(track.title)"))
                emit(.overall(overall(index: index + 1, fraction: 0, total: total)))
                try? FileManager.default.removeItem(at: wavURL)
                continue
            }

            emit(.status("正在编码 \(track.title)"))
            do {
                if plan.format == .wav, plan.audio.sampleRate == .source,
                   plan.audio.bitDepth == .d16, plan.audio.channels == .source {
                    try FileManager.default.moveItem(at: wavURL, to: finalURL)
                } else {
                    try Encoder.transcode(source: wavURL, to: finalURL, format: plan.format, audio: plan.audio)
                }
            } catch {
                emit(.trackState(track.number, .failed(error.localizedDescription)))
                emit(.log(.error, "\(track.title) 转码失败：\(error.localizedDescription)"))
                continue
            }

            let bytes = Encoder.fileSize(finalURL)
            let verified: Bool? = secureResult?.verified
            writeTags(for: track, url: finalURL)
            keepRawWAV(wavURL, for: track, finalURL: finalURL)
            if plan.format != .wav { try? FileManager.default.removeItem(at: wavURL) }

            let state: TrackRunState
            if verified == false {
                state = .warning("安全模式校验不一致")
            } else if c2Errors > 0 || failedSectors > 0 {
                state = .warning("读取错误 \(c2Errors) / 补静音 \(failedSectors)")
            } else {
                state = .done(sha: sha)
            }
            artifacts.append(TrackArtifact(track: track, url: finalURL, pcmSHA1: sha, crc32: crc,
                                           fileBytes: bytes, c2Errors: c2Errors + failedSectors,
                                           retries: retries, verified: verified))
            resolvedRetries += retries
            emit(.trackProgress(track.number, 1))
            emit(.trackState(track.number, state))
            emit(.overall(overall(index: index + 1, fraction: 0, total: total)))
            let secureNote = secureResult == nil ? "" : (verified == true ? " · 安全模式一致" : " · 安全模式不一致")
            emit(.log(c2Errors > 0 ? .warning : .success,
                      "\(track.durationText)  \(finalURL.lastPathComponent)  重读 \(retries) 次，错误 \(c2Errors)\(secureNote)"))
        }

        return artifacts
    }

    struct SecureVerification {
        var verified = false
        var unverifiedSectors = 0
        var mismatchedChunks = 0
        var retries = 0
        var c2Errors = 0
    }

    /// EAC 式安全模式：第一遍作为基准，后续整轨复读；
    /// 不一致的块逐块重读，仍不一致时再逐扇区重读，只有全部扇区一致才算通过。
    func secureVerify(reference: Data, hardware: AudioReadDevice, source: Track, track: Track,
                              index: Int, total: Int, pass1FailedSectors: Int,
                              throttleBytesPerSecond: Double) async -> SecureVerification {
        var result = SecureVerification()
        let expectedBytes = source.frames * Int(CD_SECTOR_RAW)
        guard reference.count == expectedBytes else {
            result.verified = false
            result.unverifiedSectors = max(1, source.frames)
            return result
        }

        let totalPasses = max(2, min(4, plan.securePasses))
        let verificationPasses = totalPasses - 1
        let referenceBytes = [UInt8](reference)
        let startedAt = Date()

        if pass1FailedSectors > 0 {
            result.unverifiedSectors += pass1FailedSectors
        }

        for pass in 0..<verificationPasses {
            try? await Task.sleep(nanoseconds: 50_000_000)
            var position = 0
            var chunkSize = 32
            while position < source.frames {
                if Task.isCancelled {
                    result.verified = false
                    return result
                }
                var count = min(chunkSize, source.frames - position)
                let byteStart = position * Int(CD_SECTOR_RAW)
                var matched = false
                var shrank = false

                for attempt in 0..<8 {
                    var chunkC2 = 0
                    var chunkRetries = 0
                    do {
                        let chunk = try readChunk(hardware: hardware,
                                                  lba: source.startLBA + position,
                                                  sectors: count,
                                                  c2: &chunkC2,
                                                  retries: &chunkRetries)
                        result.c2Errors += chunkC2
                        result.retries += chunkRetries
                        let pcm = Self.pcmBytes(from: chunk)
                        if pcm.count >= count * Int(CD_SECTOR_RAW),
                           pcm.prefix(count * Int(CD_SECTOR_RAW))
                               .elementsEqual(referenceBytes[byteStart..<(byteStart + count * Int(CD_SECTOR_RAW))]) {
                            matched = true
                            break
                        }
                    } catch {
                        // 缩小块重试
                    }
                    result.retries += 1
                    if attempt == 1 { _ = try? hardware.setSpeed(multiple: 4) }
                    usleep(30_000)
                }

                if !matched && count > 1 {
                    count = max(1, count / 2)
                    chunkSize = count
                    shrank = true
                }
                if shrank { continue }

                if !matched {
                    result.mismatchedChunks += 1
                    // 逐扇区确认；同一扇区重读多次仍不一致才计为未校验。
                    for offset in 0..<count {
                        var sectorOK = false
                        let sectorByte = byteStart + offset * Int(CD_SECTOR_RAW)
                        for _ in 0..<6 {
                            var c2 = 0
                            var retries = 0
                            do {
                                let single = try readChunk(hardware: hardware,
                                                           lba: source.startLBA + position + offset,
                                                           sectors: 1, c2: &c2, retries: &retries)
                                result.c2Errors += c2
                                result.retries += retries
                                let pcm = Self.pcmBytes(from: single)
                                if pcm.count >= Int(CD_SECTOR_RAW),
                                   pcm.prefix(Int(CD_SECTOR_RAW))
                                       .elementsEqual(referenceBytes[sectorByte..<(sectorByte + Int(CD_SECTOR_RAW))]) {
                                    sectorOK = true
                                    break
                                }
                            } catch {
                            }
                            result.retries += 1
                            usleep(15_000)
                        }
                        if !sectorOK { result.unverifiedSectors += 1 }
                    }
                }

                position += count
                chunkSize = min(32, chunkSize * 2)
                let fraction = Double(position) / Double(source.frames)
                let overallFraction = 0.8 + 0.2 * ((Double(pass) + fraction) / Double(verificationPasses))
                emit(.trackProgress(track.number, overallFraction))
                emit(.overall(overall(index: index, fraction: overallFraction, total: total)))

                if throttleBytesPerSecond > 0 {
                    let bytesRead = Double(pass * expectedBytes + position * Int(CD_SECTOR_RAW))
                    let target = bytesRead / throttleBytesPerSecond
                    let elapsed = Date().timeIntervalSince(startedAt)
                    if target > elapsed {
                        try? await Task.sleep(nanoseconds: UInt64((target - elapsed) * 1_000_000_000))
                    }
                }
            }
        }

        if plan.speedMultiple > 0 {
            _ = try? hardware.setSpeed(multiple: plan.speedMultiple)
        }
        result.verified = result.unverifiedSectors == 0
        if result.mismatchedChunks > 0 {
            emit(.log(.warning, "\(track.title)：安全模式有 \(result.mismatchedChunks) 个块不一致，已逐扇区重读"))
        }
        return result
    }

    /// 读取一个块；C2 报错时重读，必要时逐扇区读取
    private func readChunk(hardware: AudioReadDevice, lba: Int, sectors: Int,
                           c2: inout Int, retries: inout Int) throws -> AudioChunk {
        var attempt = 0
        while attempt < 4 {
            let chunk = try hardware.readAudio(lba: lba, sectors: sectors)
            if chunk.badSectors == 0 { return chunk }

            c2 += chunk.badSectors
            retries += 1
            attempt += 1
            if attempt == 2 {
                _ = try? hardware.setSpeed(multiple: 4)
            }
            usleep(30_000)
        }

        if sectors > 1 {
            var combined = [UInt8]()
            var stride = Int(CD_SECTOR_RAW)
            for offset in 0..<sectors {
                let single = try readChunk(hardware: hardware, lba: lba + offset,
                                           sectors: 1, c2: &c2, retries: &retries)
                stride = single.sectorStride
                combined.append(contentsOf: single.data.prefix(stride))
            }
            return AudioChunk(data: combined, sectorStride: stride,
                              c2Enabled: stride > Int(CD_SECTOR_RAW), badSectors: 0,
                              badMap: [UInt8](repeating: 0, count: sectors))
        }

        throw RipError.readFailed("LBA \(lba) 连续重读仍失败")
    }

    /// 读取偏移校正：正偏移丢弃开头 N 个采样并尽量从曲末之后补回，负偏移在开头补静音
    private static func applyingOffset(_ pcm: Data, samples: Int, startLBA: Int, frames: Int,
                                       hardware: CDHardware) -> Data {
        guard samples != 0, !pcm.isEmpty else { return pcm }
        let bytesPerSample = 4
        let shift = abs(samples) * bytesPerSample
        let targetCount = pcm.count

        if samples > 0 {
            let cut = min(shift, pcm.count)
            var result = pcm.dropFirst(cut)
            let needed = targetCount - result.count
            if needed > 0 {
                let sectorBytes = Int(CD_SECTOR_RAW)
                let sectors = max(1, (needed + sectorBytes - 1) / sectorBytes)
                if let chunk = try? hardware.readAudio(lba: startLBA + frames, sectors: sectors) {
                    let extra = Self.pcmBytes(from: chunk)
                    result.append(contentsOf: extra.prefix(min(needed, extra.count)))
                }
            }
            if result.count < targetCount {
                result.append(Data(count: targetCount - result.count))
            }
            return Data(result.prefix(targetCount))
        }

        let pad = min(shift, pcm.count)
        var result = Data(count: pad)
        result.append(contentsOf: pcm.prefix(targetCount - pad))
        return result
    }

    /// CD 音频是大端 16bit，WAV 需要小端
    static func pcmBytes(from chunk: AudioChunk) -> [UInt8] {
        let stride = chunk.sectorStride
        guard stride >= Int(CD_SECTOR_RAW), !chunk.data.isEmpty else { return [] }
        let sectors = chunk.data.count / stride
        guard sectors > 0 else { return [] }

        var output = [UInt8](repeating: 0, count: sectors * Int(CD_SECTOR_RAW))
        chunk.data.withUnsafeBytes { raw in
            output.withUnsafeMutableBytes { destination in
                guard let sourceBase = raw.baseAddress, let destinationBase = destination.baseAddress else { return }
                for sector in 0..<sectors {
                    let source = sourceBase.advanced(by: sector * stride)
                        .assumingMemoryBound(to: UInt16.self)
                    let target = destinationBase.advanced(by: sector * Int(CD_SECTOR_RAW))
                        .assumingMemoryBound(to: UInt16.self)
                    for index in 0..<1176 {
                        target[index] = source[index].byteSwapped
                    }
                }
            }
        }
        return output
    }

    // MARK: 演示模式

    private func runDemo() async throws -> [TrackArtifact] {
        emit(.log(.info, "演示模式：每首生成 12 秒模拟音频样片，不包含真实音乐"))
        speedLabel = "演示"
        var artifacts: [TrackArtifact] = []
        let total = plan.tracks.count

        for (index, track) in plan.tracks.enumerated() {
            try Task.checkCancellation()
            emit(.trackState(track.number, .working))
            emit(.status("正在生成演示音频 \(index + 1)/\(total)"))

            let wavURL = workDirectory.appendingPathComponent(String(format: "track%02d.wav", track.number))
            let seconds = max(4.0, min(track.duration, 12))
            let base = 174.0 + Double(track.number % 7) * 18.0
            var hasher = Insecure.SHA1()

            FileManager.default.createFile(atPath: wavURL.path, contents: nil)
            guard let handle = try? FileHandle(forWritingTo: wavURL) else {
                throw RipError.readFailed("无法写入演示音频")
            }
            let frames = Int(seconds * 44100)
            handle.write(Encoder.wavHeader(dataBytes: frames * 4))

            let blockFrames = 11025
            var written = 0
            while written < frames {
                try Task.checkCancellation()
                let count = min(blockFrames, frames - written)
                var data = Data(capacity: count * 4)
                for offset in 0..<count {
                    let time = Double(written + offset) / 44100
                    let envelope = min(1, time / 0.6) * min(1, (seconds - time) / 0.8)
                    let value = envelope * (
                        0.18 * sin(2 * .pi * base * time) +
                        0.12 * sin(2 * .pi * base * 1.26 * time) +
                        0.10 * sin(2 * .pi * base * 1.5 * time) +
                        0.06 * sin(2 * .pi * base * 2 * time))
                    let sample = Int16(max(-1, min(1, value)) * 16000)
                    var little = sample.littleEndian
                    withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
                    var right = little
                    withUnsafeBytes(of: &right) { data.append(contentsOf: $0) }
                }
                handle.write(data)
                hasher.update(data: data)
                if playbackEnabled, let playback = plan.playback {
                    playback.enqueue(pcm: data, trackNumber: track.number)
                }
                written += count
                let fraction = Double(written) / Double(frames)
                emit(.trackProgress(track.number, fraction * 0.8))
                emit(.overall(overall(index: index, fraction: fraction * 0.8, total: total)))
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            try? handle.close()

            let sha = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            let demoCRC = PCMTools.crc32OfWAV(wavURL)
            guard let finalURL = destination(for: track) else {
                emit(.trackState(track.number, .warning("已存在，跳过")))
                emit(.overall(overall(index: index + 1, fraction: 0, total: total)))
                try? FileManager.default.removeItem(at: wavURL)
                continue
            }
            if plan.format != .wav {
                try Encoder.transcode(source: wavURL, to: finalURL, format: plan.format, audio: plan.audio)
                try? FileManager.default.removeItem(at: wavURL)
            } else {
                try FileManager.default.moveItem(at: wavURL, to: finalURL)
            }

            let bytes = Encoder.fileSize(finalURL)
            artifacts.append(TrackArtifact(track: track, url: finalURL, pcmSHA1: sha,
                                           crc32: demoCRC,
                                           fileBytes: bytes, c2Errors: 0, retries: 0, verified: nil))
            writeTags(for: track, url: finalURL)
            emit(.trackProgress(track.number, 1))
            emit(.trackState(track.number, .done(sha: sha)))
            emit(.overall(overall(index: index + 1, fraction: 0, total: total)))
            emit(.log(.success, "\(finalURL.lastPathComponent)"))
        }
        return artifacts
    }

    // MARK: 工具

    private func copyThrottled(from source: URL, to destination: URL, bytesPerSecond: Double,
                               progress: (Double) -> Void) async throws -> Int64 {
        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: destination)
        }
        FileManager.default.createFile(atPath: destination.path, contents: nil)

        guard let input = try? FileHandle(forReadingFrom: source),
              let output = try? FileHandle(forWritingTo: destination) else {
            throw RipError.readFailed("无法打开 \(source.lastPathComponent)")
        }
        defer {
            try? input.close()
            try? output.close()
        }

        let total = Encoder.fileSize(source)
        var written: Int64 = 0
        let started = Date()

        while true {
            try Task.checkCancellation()
            let data = input.readData(ofLength: 128 * 1024)
            if data.isEmpty { break }
            output.write(data)
            written += Int64(data.count)
            if total > 0 { progress(min(1, Double(written) / Double(total))) }
            if bytesPerSecond > 0 {
                let target = Double(written) / bytesPerSecond
                let elapsed = Date().timeIntervalSince(started)
                if target > elapsed {
                    try await Task.sleep(nanoseconds: UInt64((target - elapsed) * 1_000_000_000))
                }
            }
        }
        progress(1)
        return written
    }

    private func writeTags(for track: Track, url: URL) {
        guard plan.writeTags else { return }
        guard plan.format == .flac || plan.format == .aiff || plan.format == .wav else {
            emit(.log(.info, "标签写入目前支持 FLAC / AIFF / WAV；\(plan.format.shortTitle) 已跳过标签"))
            return
        }
        var fields: [String: String] = [
            "TITLE": track.title,
            "TRACKNUMBER": String(track.number),
            "TRACKTOTAL": String(plan.tracks.count),
            "ALBUM": plan.metadata.album,
            "ARTIST": plan.metadata.artist,
            "ALBUMARTIST": plan.metadata.albumArtist,
            "DATE": plan.metadata.year,
            "GENRE": plan.metadata.genre,
            "COMPOSER": plan.metadata.composer,
            "CONDUCTOR": plan.metadata.conductor,
            "PERFORMER": plan.metadata.performer,
            "LABEL": plan.metadata.label,
            "COPYRIGHT": plan.metadata.copyright,
            "ISRC": plan.metadata.isrc,
            "BARCODE": plan.metadata.upc,
            "DISCNUMBER": plan.metadata.discNumber,
            "LYRICS": plan.metadata.lyrics
        ]
        fields = fields.filter { !$0.value.isEmpty }

        let cover = plan.embedCover ? plan.coverData : nil
        do {
            if plan.format == .flac {
                try FLACTagger.write(fields: fields, cover: cover, to: url)
            } else {
                try ID3Tagger.write(fields: fields, cover: cover, to: url)
            }
            emit(.log(.info, "已写入 \(plan.format.shortTitle) 标签" + (cover != nil ? "与封面" : "")))
        } catch {
            emit(.log(.warning, "写入 \(plan.format.shortTitle) 标签失败：\(error.localizedDescription)"))
        }
    }

    private func keepRawWAV(_ wavURL: URL, for track: Track, finalURL: URL) {
        guard plan.audio.keepRawWAV, plan.format != .wav else { return }
        guard FileManager.default.fileExists(atPath: wavURL.path) else { return }
        let base = finalURL.deletingPathExtension().lastPathComponent + " (PCM).wav"
        guard let target = OutputPlanner.resolve(albumDirectory.appendingPathComponent(base),
                                                 policy: plan.existingPolicy) else { return }
        do {
            try FileManager.default.copyItem(at: wavURL, to: target)
            emit(.log(.info, "保留原始 PCM：\(target.lastPathComponent)"))
        } catch {
            emit(.log(.warning, "保留原始 PCM 失败：\(error.localizedDescription)"))
        }
    }

    private func writeSidecars(_ report: RipReport) throws {
        let base = Encoder.safeFileName(plan.metadata.album.isEmpty ? "Extract CD" : plan.metadata.album)
        if plan.makeCue {
            let url = Encoder.uniqueURL(albumDirectory.appendingPathComponent(base + ".cue"))
            try Encoder.writeCue(report: report, to: url)
            emit(.log(.info, "已写入 \(url.lastPathComponent)"))
        }
        if plan.makeLog {
            let url = Encoder.uniqueURL(albumDirectory.appendingPathComponent(base + ".log"))
            try Encoder.writeLog(report: report, to: url)
            emit(.log(.info, "已写入 \(url.lastPathComponent)"))
        }
    }
}
