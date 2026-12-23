import AppKit
import SwiftUI

// MARK: - 启动参数

struct LaunchOptions {
    var demo = false
    var snapshotPath: String? = nil
    var probe = false
    var appearance: String? = nil
    var selfTestPath: String? = nil
    var selfTestVolume = false
    var selfTestSecure = false
    var selfTestPlayer = false
    var hardwareTest = false
    var tocTest = false
    var versionTest = false
    var mbTest = false
    var checkUpdate = false
    var installUpdate = false
    var installZipPath: String? = nil
    var currentVersionOverride: String? = nil
    var snapshotSettings = false
    var snapshotPlayerPath: String? = nil
    var checkUpdateJSON: String? = nil
    var format: OutputFormat = .flac
}

func parseArguments(_ arguments: [String]) -> LaunchOptions {
    var options = LaunchOptions()
    var index = 1
    while index < arguments.count {
        switch arguments[index] {
        case "--demo":
            options.demo = true
        case "--snapshot":
            if index + 1 < arguments.count {
                options.snapshotPath = arguments[index + 1]
                index += 1
            }
        case "--probe":
            options.probe = true
        case "--hwtest":
            options.hardwareTest = true
        case "--toc-test":
            options.tocTest = true
        case "--version-test":
            options.versionTest = true
        case "--mb-test":
            options.mbTest = true
        case "--check-update":
            options.checkUpdate = true
        case "--check-update-json":
            if index + 1 < arguments.count {
                options.checkUpdateJSON = arguments[index + 1]
                options.checkUpdate = true
                index += 1
            }
        case "--install-update":
            options.installUpdate = true
        case "--install-update-from":
            if index + 1 < arguments.count {
                options.installZipPath = arguments[index + 1]
                options.installUpdate = true
                index += 1
            }
        case "--current-version":
            if index + 1 < arguments.count {
                options.currentVersionOverride = arguments[index + 1]
                index += 1
            }
        case "--snapshot-settings":
            options.snapshotSettings = true
        case "--snapshot-player":
            if index + 1 < arguments.count { options.snapshotPlayerPath = arguments[index + 1] }
        case "--appearance":
            if index + 1 < arguments.count {
                options.appearance = arguments[index + 1]
                index += 1
            }
        case "--format":
            if index + 1 < arguments.count, let value = OutputFormat(rawValue: arguments[index + 1]) {
                options.format = value
                index += 1
            }
        case "--selftest":
            if index + 1 < arguments.count {
                options.selfTestPath = arguments[index + 1]
                options.selfTestVolume = false
                index += 1
            }
        case "--selftest-volume":
            if index + 1 < arguments.count {
                options.selfTestPath = arguments[index + 1]
                options.selfTestVolume = true
                index += 1
            }
        case "--selftest-secure":
            options.selfTestSecure = true
        case "--selftest-player":
            options.selfTestPlayer = true
        default:
            break
        }
        index += 1
    }
    return options
}

// MARK: - 命令行探测

enum Probe {
    static func run() {
        let snapshot = DiscScanner.scan()
        print("drives: \(snapshot.drives.count)")
        for drive in snapshot.drives {
            print("  [\(drive.index)] \(drive.displayName) bsd=\(drive.bsd.isEmpty ? "-" : drive.bsd) media=\(drive.hasMedia)")
        }
        print("mounts: \(snapshot.mounts.count)")
        for mount in snapshot.mounts {
            print("  \(mount.mountPath) device=\(mount.device) name=\(mount.volumeName)")
        }
        if let disc = snapshot.disc {
            print("disc: \(disc.name) tracks=\(disc.tracks.count) duration=\(disc.totalDurationText) source=\(disc.source)")
            for track in disc.tracks.prefix(5) {
                print("  \(track.number). \(track.title) [\(track.durationText)] audio=\(track.isAudio)")
            }
        } else {
            print("disc: none")
        }
    }
}

// MARK: - 版本比较自检

enum VersionSelfTest {
    static func run() -> Int32 {
        let cases: [(String, String, Bool)] = [
            ("1.2.0", "1.1.0", true),
            ("1.1.0", "1.2.0", false),
            ("1.10.0", "1.9.9", true),
            ("1.2", "1.2.0", false),
            ("1.2.1", "1.2.0", true),
            ("2.0.0", "1.99.99", true),
            ("v1.2.0", "1.1.9", true),
            ("1.2.0", "1.2.0", false)
        ]
        var failed = 0
        for (candidate, current, expected) in cases {
            let result = UpdateManager.isNewer(UpdateManager.normalize(candidate),
                                                than: UpdateManager.normalize(current))
            if result != expected {
                print("VERSION TEST FAILED: \(candidate) vs \(current) -> \(result)")
                failed += 1
            }
        }
        // 离线解包回归测试：覆盖 URLSession 临时文件（无 .dmg 后缀）与 DMG/zip
        var unpackFailed = 0
        let fm = FileManager.default
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cdripper-unpack-test-\(UUID().uuidString)")
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        func makeDummyApp(in dir: URL, name: String, version: String) -> URL {
            let app = dir.appendingPathComponent(name)
            try? fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleIdentifier": "test.dummy"]
            (plist as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
            return app
        }

        // 1) 用真实 DMG 改名为 .tmp 测试（完全还原线上失败现场）
        let dmgStage = tmp.appendingPathComponent("dmgstage")
        try? fm.createDirectory(at: dmgStage, withIntermediateDirectories: true)
        _ = makeDummyApp(in: dmgStage, name: "Extract CD.app", version: "9.9.9")
        let realDMG = tmp.appendingPathComponent("real.dmg")
        let createDMG = Shell.run("/usr/bin/hdiutil", ["create", "-quiet", "-volname", "TestDMG", "-srcfolder", dmgStage.path, "-format", "UDZO", realDMG.path], timeout: 60)
        if createDMG.succeeded {
            let tmpNamedDMG = tmp.appendingPathComponent("CFNetworkDownload_ABCD1234.tmp")
            try? fm.copyItem(at: realDMG, to: tmpNamedDMG)
            if let prepared = try? UpdateManager.prepareBundle(zip: tmpNamedDMG, assetName: "", version: "9.9.9", cleanupWork: true) {
                if (NSDictionary(contentsOf: prepared.app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String) == "9.9.9" {
                    print("DMG (.tmp 后缀) 解包通过")
                } else { unpackFailed += 1 }
            } else {
                print("UPDATE UNPACK TEST FAILED: DMG 改名为 .tmp 后解包失败")
                unpackFailed += 1
            }
        } else {
            print("UPDATE UNPACK TEST FAILED: 创建测试 DMG 失败")
            unpackFailed += 1
        }

        // 2) zip 改名为 .tmp 测试
        let zipStage = tmp.appendingPathComponent("zipstage")
        try? fm.createDirectory(at: zipStage, withIntermediateDirectories: true)
        _ = makeDummyApp(in: zipStage, name: "Extract CD.app", version: "8.8.8")
        let realZip = tmp.appendingPathComponent("real.zip")
        if Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", zipStage.appendingPathComponent("Extract CD.app").path, realZip.path], timeout: 60).succeeded {
            let tmpNamedZip = tmp.appendingPathComponent("zipfile.tmp")
            try? fm.copyItem(at: realZip, to: tmpNamedZip)
            if (try? UpdateManager.prepareBundle(zip: tmpNamedZip, assetName: "", version: "8.8.8", cleanupWork: true)) != nil {
                print("ZIP (.tmp 后缀) 解包通过")
            } else {
                print("UPDATE UNPACK TEST FAILED: zip .tmp 解包失败")
                unpackFailed += 1
            }
        }

        // 3) 版本号不匹配应报版本不一致而非解压错误
        if Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", zipStage.appendingPathComponent("Extract CD.app").path, tmp.appendingPathComponent("v.zip").path], timeout: 60).succeeded {
            do {
                _ = try UpdateManager.prepareBundle(zip: tmp.appendingPathComponent("v.zip"), assetName: "v.zip", version: "7.7.7", cleanupWork: true)
                print("UPDATE UNPACK TEST FAILED: 版本不一致未被拦截")
                unpackFailed += 1
            } catch {
                if error.localizedDescription.contains("不一致") {
                    print("版本不一致拦截通过")
                } else {
                    print("UPDATE UNPACK TEST FAILED: 错误类型不对 \(error.localizedDescription)")
                    unpackFailed += 1
                }
            }
        }

        print(unpackFailed == 0 ? "UPDATE UNPACK TEST OK" : "UPDATE UNPACK TEST FAILED (\(unpackFailed))")
        print(failed == 0 ? "VERSION TEST OK" : "VERSION TEST FAILED (\(failed))")
        return (failed == 0 && unpackFailed == 0) ? 0 : 1
    }
}

// MARK: - TOC 解析自检

enum TOCSelfTest {
    static func run() -> Int32 {
        /* 构造一段 CDTOC：2 条轨道（音频 + 数据）+ lead-out */
        var data = [UInt8](repeating: 0, count: 4 + 3 * 11)
        data[0] = 0
        data[1] = UInt8(data.count - 2)   // 大端长度（不含自身）
        data[2] = 1
        data[3] = 2

        func descriptor(_ offset: Int, point: UInt8, control: UInt8,
                        minute: UInt8, second: UInt8, frame: UInt8) {
            data[offset] = 0
            data[offset + 1] = 0x10 | control   // adr = 1, control = audio/data 标志
            data[offset + 2] = 1                // tno
            data[offset + 3] = point
            data[offset + 4] = minute
            data[offset + 5] = second
            data[offset + 6] = frame
            data[offset + 7] = 0
        }

        descriptor(4,  point: 1,    control: 0, minute: 0, second: 2,  frame: 0)
        descriptor(15, point: 2,    control: 4, minute: 0, second: 12, frame: 0)
        descriptor(26, point: 0xA2, control: 0, minute: 0, second: 22, frame: 0)

        var toc = cd_toc()
        let status = data.withUnsafeBufferPointer { buffer in
            cd_parse_toc(buffer.baseAddress, buffer.count, &toc)
        }
        guard status == CD_OK else {
            print("TOC TEST FAILED: status=\(status) \(String(cString: cd_last_error()))")
            return 1
        }

        let count = Int(cd_toc_count(&toc))
        var failures: [String] = []
        if count != 2 { failures.append("轨道数 = \(count)，期望 2") }
        if Int(cd_toc_leadout(&toc)) != 1500 { failures.append("lead-out = \(cd_toc_leadout(&toc))，期望 1500") }

        if count >= 1 {
            let start = Int(cd_toc_start(&toc, 0))
            let end = Int(cd_toc_end(&toc, 0))
            if start != 0 { failures.append("轨道 1 起点 = \(start)，期望 0") }
            if end != 749 { failures.append("轨道 1 终点 = \(end)，期望 749") }
            if cd_toc_is_audio(&toc, 0) != 1 { failures.append("轨道 1 应为音频轨") }
        }
        if count >= 2 {
            let start = Int(cd_toc_start(&toc, 1))
            let end = Int(cd_toc_end(&toc, 1))
            if start != 750 { failures.append("轨道 2 起点 = \(start)，期望 750") }
            if end != 1499 { failures.append("轨道 2 终点 = \(end)，期望 1499") }
            if cd_toc_is_audio(&toc, 1) != 0 { failures.append("轨道 2 应为数据轨") }
        }

        if failures.isEmpty {
            print("TOC TEST OK: 2 条轨道，lead-out 1500")
            return 0
        }
        for failure in failures { print("TOC TEST FAILED: \(failure)") }
        return 1
    }
}

// MARK: - Secure 读取自检（模拟设备）

final class SecureMockDevice: AudioReadDevice {
    var calls = 0
    var corruptFirst = false
    var alwaysCorrupt = false

    func readAudio(lba: Int, sectors: Int) throws -> AudioChunk {
        calls += 1
        var data = [UInt8](repeating: 0, count: sectors * Int(CD_SECTOR_RAW))
        for sector in 0..<sectors {
            for index in 0..<Int(CD_SECTOR_RAW) {
                data[sector * Int(CD_SECTOR_RAW) + index] =
                    UInt8((index * 17 + sector * 31 + lba * 13) & 0xFF)
            }
        }
        if alwaysCorrupt || (corruptFirst && calls == 1) {
            data[0] ^= 0x5A
            data[1176] ^= 0x33
        }
        return AudioChunk(data: data, sectorStride: Int(CD_SECTOR_RAW),
                          c2Enabled: false, badSectors: 0,
                          badMap: [UInt8](repeating: 0, count: sectors))
    }

    func setSpeed(multiple: Int) throws {}
}

enum SecureSelfTest {
    static func run(directory: String) -> Int32 {
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let track = Track(number: 1, title: "Secure Test", startLBA: 0, frames: 2, isAudio: true)
        let disc = Disc(name: "Secure Test", mountPath: nil, deviceBSD: nil,
                        tracks: [track], source: .demo)
        let plan = RipPlan(disc: disc, tracks: [track], album: "Secure Test", artist: "",
                           outputDirectory: output, format: .wav, speedMultiple: 0,
                           engine: .direct, drive: nil, driveName: "Mock",
                           mount: nil, makeCue: false, makeLog: false, isDemo: false,
                           fileNamePattern: "%n", readOffset: 0,
                           metadata: DiscMetadata(album: "Secure Test", artist: ""),
                           audio: AudioSettings(), qualityMode: .secure,
                           securePasses: 2, secureStrict: false,
                           outputLayout: .flat, existingPolicy: .uniquify,
                           writeTags: false, embedCover: false, coverData: nil)
        let runner = RipRunner(plan: plan, emit: { _ in })

        let clean = SecureMockDevice()
        guard let chunk = try? clean.readAudio(lba: 0, sectors: 2) else {
            print("SECURE TEST FAILED: mock read")
            return 1
        }
        let reference = Data(RipRunner.pcmBytes(from: chunk))

        var failures = 0
        var semaphore = DispatchSemaphore(value: 0)

        let stable = SecureMockDevice()
        Task {
            let result = await runner.secureVerify(reference: reference, hardware: stable,
                                                   source: track, track: track, index: 0, total: 1,
                                                   pass1FailedSectors: 0, throttleBytesPerSecond: 0)
            if !result.verified || result.unverifiedSectors != 0 {
                print("SECURE TEST FAILED: stable device -> \(result.verified) / \(result.unverifiedSectors)")
                failures += 1
            }
            semaphore.signal()
        }
        semaphore.wait()

        semaphore = DispatchSemaphore(value: 0)
        let flaky = SecureMockDevice()
        flaky.corruptFirst = true
        Task {
            let result = await runner.secureVerify(reference: reference, hardware: flaky,
                                                   source: track, track: track, index: 0, total: 1,
                                                   pass1FailedSectors: 0, throttleBytesPerSecond: 0)
            if !result.verified || result.retries == 0 {
                print("SECURE TEST FAILED: flaky device -> \(result.verified), retries \(result.retries)")
                failures += 1
            }
            semaphore.signal()
        }
        semaphore.wait()

        semaphore = DispatchSemaphore(value: 0)
        let broken = SecureMockDevice()
        broken.alwaysCorrupt = true
        Task {
            let result = await runner.secureVerify(reference: reference, hardware: broken,
                                                   source: track, track: track, index: 0, total: 1,
                                                   pass1FailedSectors: 0, throttleBytesPerSecond: 0)
            if result.verified || result.unverifiedSectors == 0 {
                print("SECURE TEST FAILED: broken device -> \(result.verified) / \(result.unverifiedSectors)")
                failures += 1
            }
            semaphore.signal()
        }
        semaphore.wait()

        print(failures == 0 ? "SECURE TEST OK" : "SECURE TEST FAILED (\(failures))")
        return failures == 0 ? 0 : 1
    }
}

// MARK: - 独立 CD 播放模块自检

enum PlayerSelfTest {
    static func makeDisc(directory: String, count: Int, title: String = "Player Test") -> Disc? {
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let names = ["Opening Lines", "Neon Harbour", "Slow Motion", "Paper Planes",
                     "Midnight Drive", "Velvet Room", "Ocean Floor", "Afterglow"]
        var tracks: [Track] = []
        for index in 0..<count {
            let number = index + 1
            let wav = root.appendingPathComponent(String(format: "player-%02d.wav", number))
            let aiff = root.appendingPathComponent(String(format: "player-%02d.aiff", number))
            do {
                try DemoData.writeTone(to: wav, seconds: 2, baseFrequency: 174 + Double(number) * 7)
                try Encoder.transcode(source: wav, to: aiff, format: .aiff, audio: AudioSettings())
                try? FileManager.default.removeItem(at: wav)
            } catch { return nil }
            var track = Track(number: number, title: names[index % names.count],
                              startLBA: 0, frames: 150, isAudio: true)
            track.sourceURL = aiff
            tracks.append(track)
        }
        return Disc(name: title, mountPath: root.path, deviceBSD: nil, tracks: tracks, source: .mounted)
    }

    /// 直读播放自检：模拟光驱按扇区生成正弦 PCM
    final class StreamMockDevice: AudioReadDevice {
        func readAudio(lba: Int, sectors: Int) throws -> AudioChunk {
            let bytes = sectors * Int(CD_SECTOR_RAW)
            var data = [UInt8](repeating: 0, count: bytes)
            for index in stride(from: 0, to: bytes, by: 2) {
                let sample = Int16(800 * sin(Double(lba * 588 + index / 4) / 60.0))
                var value = sample.littleEndian
                withUnsafeBytes(of: &value) { data.replaceSubrange(index..<index + 2, with: $0) }
            }
            return AudioChunk(data: data, sectorStride: Int(CD_SECTOR_RAW),
                              c2Enabled: false, badSectors: 0, badMap: [])
        }
        func setSpeed(multiple: Int) throws {}
    }

    static func run(directory: String) -> Int32 {
        guard let disc = makeDisc(directory: directory, count: 1) else {
            print("PLAYER TEST SETUP FAILED")
            return 2
        }
        let player = CDPlayer()
        player.load(disc: disc)
        guard player.canPlay else {
            print("PLAYER TEST FAILED: canPlay=false")
            return 1
        }
        player.play(index: 0)
        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        let playing = player.isPlaying
        let error = player.errorMessage
        player.stop()
        if !playing || error != nil {
            print("PLAYER TEST FAILED: playing=\(playing) error=\(error ?? "-")")
            return 1
        }

        // 直读流式播放：曲目没有挂载文件，走扇区流
        var streamDisc = disc
        streamDisc.tracks = streamDisc.tracks.map { track in
            var copy = track
            copy.sourceURL = nil
            copy.frames = 150  // 2 秒
            return copy
        }
        let streamPlayer = CDPlayer()
        streamPlayer.streamDeviceFactory = { _ in StreamMockDevice() }
        streamPlayer.volume = 0
        streamPlayer.load(disc: streamDisc, driveIndex: 0)
        guard streamPlayer.canPlay else {
            print("PLAYER TEST FAILED: stream canPlay=false")
            return 1
        }
        streamPlayer.play(index: 0)
        let streamDeadline = Date().addingTimeInterval(0.7)
        while Date() < streamDeadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        let streamOK = streamPlayer.isPlaying && streamPlayer.currentTime > 0.05
            && streamPlayer.errorMessage == nil
        streamPlayer.pause()
        let pausedOK = streamPlayer.isPaused
        streamPlayer.seek(to: 0.5)
        let seekOK = abs(streamPlayer.currentTime - 1.0) < 0.3
        streamPlayer.stop()
        if !streamOK || !pausedOK || !seekOK {
            print("PLAYER TEST FAILED: stream playing=\(streamOK) pause=\(pausedOK) seek=\(seekOK) err=\(streamPlayer.errorMessage ?? "-")")
            return 1
        }
        print("PLAYER TEST OK")
        return 0
    }
}

// MARK: - 自检（不需要真实光驱）

enum SelfTest {
    static func run(directory: String, volume: Bool, format: OutputFormat) -> Int32 {
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let disc = DemoData.disc()
        var testDisc = disc
        var mount: MountedAudioCD? = nil

        if volume {
            let sourceDirectory = output.appendingPathComponent("source", isDirectory: true)
            try? FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)

            var tracks: [Track] = []
            for track in disc.tracks {
                let base = String(format: "Track %02d", track.number)
                let wav = sourceDirectory.appendingPathComponent(base + ".wav")
                let aiff = sourceDirectory.appendingPathComponent(base + ".aiff")
                do {
                    try DemoData.writeTone(to: wav, seconds: min(3, max(2, track.duration)), baseFrequency: 174 + Double(track.number) * 7)
                    try Encoder.transcode(source: wav, to: aiff, format: .aiff, audio: AudioSettings())
                    try? FileManager.default.removeItem(at: wav)
                } catch {
                    print("SELFTEST SETUP FAILED: \(error.localizedDescription)")
                    return 2
                }
                var copy = track
                copy.sourceURL = aiff
                tracks.append(copy)
            }
            testDisc.tracks = tracks
            testDisc.mountPath = sourceDirectory.path
            testDisc.source = .mounted
            mount = MountedAudioCD(mountPath: sourceDirectory.path,
                                   device: "/dev/disk99",
                                   volumeName: "Selftest CD")
        }

        let plan = RipPlan(disc: testDisc,
                           tracks: testDisc.tracks,
                           album: "Self Test Album",
                           artist: "CD Ripper",
                           outputDirectory: output,
                           format: format,
                           speedMultiple: 4,
                           engine: volume ? .volume : .auto,
                           drive: nil,
                           driveName: "自检光驱",
                           mount: mount,
                           makeCue: true,
                           makeLog: true,
                           isDemo: !volume,
                           fileNamePattern: "%n - %t",
                           readOffset: 0,
                           metadata: DiscMetadata(album: "Self Test Album", artist: "CD Ripper"),
                           audio: AudioSettings(),
                           qualityMode: .burst,
                           securePasses: 2,
                           secureStrict: true,
                           outputLayout: .flat,
                           existingPolicy: .uniquify,
                           writeTags: true,
                           embedCover: false,
                           coverData: nil)

        let semaphore = DispatchSemaphore(value: 0)
        var exitCode: Int32 = 0

        Task {
            let emit: (RipUpdate) -> Void = { update in
                switch update {
                case .log(let level, let text):
                    print("[\(level)] \(text)")
                case .overall(let value):
                    if value >= 0.999 { print("overall: done") }
                default:
                    break
                }
            }
            let runner = RipRunner(plan: plan, emit: emit)
            do {
                let report = try await runner.run()
                print("SELFTEST OK tracks=\(report.tracks.count) engine=\(report.engineName) speed=\(report.speedLabel)")
                for artifact in report.tracks {
                    print("  \(artifact.url.lastPathComponent)  \(artifact.fileBytes) bytes  sha1=\(artifact.pcmSHA1.prefix(16))")
                }
                let contents = (try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? []
                print("OUTPUT: \(contents.sorted().joined(separator: ", "))")
            } catch {
                print("SELFTEST FAILED: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
                exitCode = 1
            }
            semaphore.signal()
        }

        while semaphore.wait(timeout: .now() + 0.1) == .timedOut {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        return exitCode
    }
}

// MARK: - 应用

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    let model = AppModel()
    let updates = UpdateManager()
    var window: NSWindow?
    var playerSnapshotWindow: NSWindow?

    init(options: LaunchOptions) {
        self.options = options
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()

        if options.demo {
            model.loadDemo()
        }

        let windowWidth: CGFloat = options.snapshotSettings ? 640 : 1180
        let windowHeight: CGFloat = options.snapshotSettings ? 540 : 764
        let root: AnyView
        if options.snapshotSettings {
            root = AnyView(SettingsView()
                .environmentObject(model)
                .environmentObject(updates))
        } else {
            root = AnyView(ContentView()
                .environmentObject(model)
                .environmentObject(updates)
                .environmentObject(model.player))
        }
        let hosting = NSHostingView(rootView: root)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered,
                              defer: false)
        window.title = "Extract CD"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 1080, height: 700)
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window

        if options.snapshotPath == nil && options.snapshotPlayerPath == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.updates.autoCheckIfNeeded()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                self.model.checkFirstLaunchInstallNotice()
            }
        }

        if let path = options.snapshotPath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.captureSnapshot(to: path)
                NSApp.terminate(nil)
            }
        }

        if let path = options.snapshotPlayerPath {
            let directory = NSTemporaryDirectory() + "/extractcd-player-snapshot"
            if let disc = PlayerSelfTest.makeDisc(directory: directory, count: 8, title: "The Demo Sessions") {
                model.disc = disc
                model.selectedTracks = Set(disc.tracks.map(\.number))
                model.album = disc.name
                model.artist = "CD Ripper Demo"
                model.player.load(disc: disc)
                model.player.play(index: 2)
                let hosting = NSHostingController(rootView: CDPlayerView()
                    .environmentObject(model)
                    .environmentObject(model.player))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                      backing: .buffered, defer: false)
                window.title = "CD 播放"
                window.contentViewController = hosting
                window.center()
                window.makeKeyAndOrderFront(nil)
                playerSnapshotWindow = window
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if let view = window.contentView { self.capture(view: view, to: path) }
                    if let main = self.window?.contentView { self.capture(view: main, to: path + ".main.png") }
                    NSApp.terminate(nil)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func capture(view: NSView, to path: String) {
        let target = view.superview ?? view
        target.layoutSubtreeIfNeeded()
        let bounds = target.bounds
        guard let rep = target.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        target.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
        print("snapshot: \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
    }

    private func captureSnapshot(to path: String) {
        guard let window, let contentView = window.contentView else { return }
        let target = contentView.superview ?? contentView
        target.layoutSubtreeIfNeeded()
        let bounds = target.bounds
        guard let rep = target.bitmapImageRepForCachingDisplay(in: bounds) else {
            print("snapshot: 无法创建位图")
            return
        }
        target.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            print("snapshot: 无法编码 PNG")
            return
        }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            print("snapshot: \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
        } catch {
            print("snapshot 失败：\(error.localizedDescription)")
        }
    }

    // MARK: 菜单

    private func installMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Extract CD")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let settings = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)

        let check = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates), keyEquivalent: "")
        check.target = self
        appMenu.addItem(check)

        appMenu.addItem(.separator())

        appMenu.addItem(withTitle: "关于 Extract CD",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Extract CD", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "隐藏其他",
                                    action: #selector(NSApplication.hideOtherApplications(_:)),
                                    keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "显示全部",
                        action: #selector(NSApplication.unhideAllApplications(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 Extract CD", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let chooseFolder = NSMenuItem(title: "选择输出文件夹…", action: #selector(chooseOutputFolder), keyEquivalent: "o")
        chooseFolder.target = self
        fileMenu.addItem(chooseFolder)

        let reveal = NSMenuItem(title: "打开输出文件夹", action: #selector(revealOutputFolder), keyEquivalent: "r")
        reveal.target = self
        fileMenu.addItem(reveal)

        fileMenu.addItem(.separator())

        let toggleLog = NSMenuItem(title: "显示抓取日志", action: #selector(toggleLog), keyEquivalent: "l")
        toggleLog.target = self
        fileMenu.addItem(toggleLog)

        let diagnostics = NSMenuItem(title: "硬件诊断", action: #selector(runDiagnostics), keyEquivalent: "t")
        diagnostics.target = self
        fileMenu.addItem(diagnostics)

        let demo = NSMenuItem(title: "打开演示光盘", action: #selector(loadDemo), keyEquivalent: "d")
        demo.target = self
        fileMenu.addItem(demo)

        let spotlight = NSMenuItem(title: "修复 Spotlight 索引", action: #selector(repairSpotlight), keyEquivalent: "")
        spotlight.target = self
        fileMenu.addItem(spotlight)

        fileMenu.addItem(.separator())
        let refresh = NSMenuItem(title: "刷新光盘", action: #selector(refreshDisc), keyEquivalent: "R")
        refresh.target = self
        fileMenu.addItem(refresh)

        let playItem = NSMenuItem()
        let playMenu = NSMenu(title: "播放")
        playItem.submenu = playMenu
        mainMenu.addItem(playItem)

        let openPlayer = NSMenuItem(title: "打开 CD 播放", action: #selector(showPlayerModule), keyEquivalent: "p")
        openPlayer.keyEquivalentModifierMask = [.command, .shift]
        openPlayer.target = self
        playMenu.addItem(openPlayer)
        playMenu.addItem(.separator())
        let playPause = NSMenuItem(title: "播放 / 暂停", action: #selector(togglePlayback), keyEquivalent: "p")
        playPause.target = self
        playMenu.addItem(playPause)
        let previous = NSMenuItem(title: "上一首", action: #selector(previousTrack), keyEquivalent: "\u{2190}")
        previous.keyEquivalentModifierMask = [.command]
        previous.target = self
        playMenu.addItem(previous)
        let next = NSMenuItem(title: "下一首", action: #selector(nextTrack), keyEquivalent: "\u{2192}")
        next.keyEquivalentModifierMask = [.command]
        next.target = self
        playMenu.addItem(next)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "帮助")
        helpItem.submenu = helpMenu
        mainMenu.addItem(helpItem)
        let installHelp = NSMenuItem(title: "安装与权限说明…", action: #selector(showInstallHelpMenu), keyEquivalent: "")
        installHelp.target = self
        helpMenu.addItem(installHelp)
        let brewHelp = NSMenuItem(title: "Homebrew 安装说明…", action: #selector(openBrewHelp), keyEquivalent: "")
        brewHelp.target = self
        helpMenu.addItem(brewHelp)
        helpMenu.addItem(.separator())
        let projectPage = NSMenuItem(title: "项目主页与更新…", action: #selector(openProjectPage), keyEquivalent: "")
        projectPage.target = self
        helpMenu.addItem(projectPage)
        NSApp.helpMenu = helpMenu

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func chooseOutputFolder() { model.chooseOutputDirectory() }
    @objc private func revealOutputFolder() { model.revealOutputFolder() }
    @objc private func toggleLog() { model.showLog.toggle() }
    @objc private func loadDemo() { model.loadDemo() }
    @objc private func refreshDisc() { model.refresh(force: true) }
    @objc private func runDiagnostics() { model.runHardwareDiagnostics() }

    @objc private func repairSpotlight() {
        let path = Bundle.main.bundlePath
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        for (tool, arguments) in [(lsregister, ["-f", path]), ("/usr/bin/mdimport", ["-i", path])] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            try? process.run()
            process.waitUntilExit()
        }
        let alert = NSAlert()
        alert.messageText = "已重建 Spotlight 索引"
        alert.informativeText = "当前 App 路径：\n\(path)\n\n如果仍搜不到，请确认它在「应用程序」文件夹中，稍等几秒再试。"
        alert.runModal()
    }
    @objc private func openSettings() { model.showSettings = true }
    @objc private func showPlayerModule() { model.showPlayerWindow() }
    @objc private func showInstallHelpMenu() { model.showInstallHelp() }
    @objc private func openBrewHelp() {
        if let url = URL(string: "https://github.com/guhong-gu/homebrew-tap") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func openProjectPage() {
        if let url = URL(string: "https://github.com/guhong-gu/extract-cd") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func togglePlayback() { model.player.togglePlayback() }
    @objc private func previousTrack() { model.player.previous() }
    @objc private func nextTrack() { model.player.next() }
    @objc private func checkForUpdates() { updates.check(manual: true) }
}

// MARK: - 入口

let launchOptions = parseArguments(CommandLine.arguments)

if launchOptions.probe {
    Probe.run()
    exit(0)
}

if launchOptions.tocTest {
    exit(TOCSelfTest.run())
}

if launchOptions.versionTest {
    exit(VersionSelfTest.run())
}

if launchOptions.installUpdate {
    var exitCode: Int32 = 0
    MainActor.assumeIsolated {
        let manager = UpdateManager(versionOverride: launchOptions.currentVersionOverride)
        manager.onReadyToRestart = { exit(0) }
        manager.check(manual: true)
        while manager.isChecking {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1))
        }
        if let zipPath = launchOptions.installZipPath,
           let version = launchOptions.currentVersionOverride {
            print("installing local package \(zipPath) as \(version) into \(Bundle.main.bundleURL.path)")
            manager.installLocalArchive(at: URL(fileURLWithPath: zipPath), version: version)
            let deadline = Date().addingTimeInterval(120)
            while manager.isInstalling && Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.2))
            }
            print("local install failed or timed out: \(manager.status)")
            exitCode = 1
            return
        }
        guard let info = manager.available else {
            print("no update: \(manager.status)")
            exitCode = 1
            return
        }
        print("installing \(info.version) into \(Bundle.main.bundleURL.path)")
        manager.install(info)
        let deadline = Date().addingTimeInterval(240)
        while manager.isInstalling && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.2))
        }
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.3))
        print("install failed or timed out: \(manager.status)")
        exitCode = 1
    }
    exit(exitCode)
}

if launchOptions.checkUpdate {
    var exitCode: Int32 = 0
    MainActor.assumeIsolated {
        let manager = UpdateManager(versionOverride: launchOptions.currentVersionOverride)
        if let jsonPath = launchOptions.checkUpdateJSON {
            manager.checkFromJSON(path: jsonPath, manual: true)
        } else {
            manager.check(manual: true)
        }
        let deadline = Date().addingTimeInterval(30)
        while manager.isChecking && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1))
        }
        print("status: \(manager.status)")
        if let info = manager.available {
            print("available: \(info.version) asset=\(info.assetName) url=\(info.downloadURL?.absoluteString ?? "-")")
        } else {
            print("available: none")
        }
        if manager.status.hasPrefix("检查更新失败") { exitCode = 1 }
    }
    exit(exitCode)
}

if launchOptions.mbTest {
    let offsets = [182, 14957, 33825, 47195, 63957, 77557, 93757, 111007, 128232, 145792, 161587]
    var tracks: [Track] = []
    for (index, offset) in offsets.enumerated() {
        tracks.append(Track(number: index + 1, title: "Track", startLBA: offset - 150,
                            frames: 1000, isAudio: true))
    }
    let disc = Disc(name: "MB Test", mountPath: nil, deviceBSD: nil, tracks: tracks,
                    source: .direct, leadoutLBA: 180000)
    let identifier = MusicBrainz.discID(for: disc) ?? "nil"
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
    let valid = identifier.count == 28 && identifier.unicodeScalars.allSatisfy { allowed.contains($0) }
    print("discid: \(identifier) (length \(identifier.count))")
    print(valid ? "MB TEST OK" : "MB TEST FAILED")
    exit(valid ? 0 : 1)
}

if launchOptions.hardwareTest {
    HardwareDiagnostics.run { line in print(line) }
    exit(0)
}

if launchOptions.selfTestPlayer {
    exit(PlayerSelfTest.run(directory: launchOptions.selfTestPath ?? NSTemporaryDirectory() + "/extractcd-player-test"))
}

if launchOptions.selfTestSecure {
    let path = launchOptions.selfTestPath ?? NSTemporaryDirectory() + "/extractcd-secure-test"
    exit(SecureSelfTest.run(directory: path))
}

if let path = launchOptions.selfTestPath {
    let code = SelfTest.run(directory: path, volume: launchOptions.selfTestVolume, format: launchOptions.format)
    exit(code)
}

/* 顶层代码运行在主线程，这里显式进入 MainActor 上下文 */
MainActor.assumeIsolated {
    let application = NSApplication.shared
    if let appearance = launchOptions.appearance {
        application.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
    }
    application.setActivationPolicy(.regular)
    let delegate = AppDelegate(options: launchOptions)
    application.delegate = delegate
    application.run()
}
