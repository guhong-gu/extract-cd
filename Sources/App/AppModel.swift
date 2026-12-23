import Foundation
import AppKit
import SwiftUI
import Combine

struct Banner: Identifiable, Equatable {
    enum Kind: Equatable { case error, warning, success, info }
    let id = UUID()
    let kind: Kind
    let text: String
}

@MainActor
final class AppModel: ObservableObject {

    // MARK: 数据
    @Published var drives: [Drive] = []
    @Published var disc: Disc?
    @Published var mount: MountedAudioCD?
    @Published var selectedDriveIndex: Int = 0

    // MARK: 元数据
    @Published var album: String = ""
    @Published var artist: String = ""
    @Published var albumArtist: String = ""
    @Published var year: String = ""
    @Published var genre: String = ""
    @Published var composer: String = ""
    @Published var conductor: String = ""
    @Published var performer: String = ""
    @Published var label: String = ""
    @Published var copyright: String = ""
    @Published var isrc: String = ""
    @Published var upc: String = ""
    @Published var discNumber: String = ""
    @Published var lyrics: String = ""

    // MARK: 设置
    @Published var selectedTracks: Set<Int> = []
    @Published var format: OutputFormat = .flac { didSet { persist() } }
    @Published var speedMultiple: Int = 8 { didSet { persist() } }
    @Published var engine: EngineKind = .auto { didSet { persist() } }
    @Published var makeCue: Bool = true { didSet { persist() } }
    @Published var makeLog: Bool = true { didSet { persist() } }
    @Published var outputDirectory: URL { didSet { persist() } }

    // MARK: 运行状态
    @Published var isRipping = false
    @Published var isScanning = false
    @Published var overallProgress: Double = 0
    @Published var trackProgress: [Int: Double] = [:]
    @Published var trackStates: [Int: TrackRunState] = [:]
    @Published var statusText: String = ""
    @Published var logs: [LogEntry] = []
    @Published var isDemo = false
    @Published var discIsNonAudio = false
    @Published var banner: Banner?
    @Published var metadataStatus: String = ""
    @Published var isLookingUpMetadata = false
    @Published var coverImage: NSImage?
    @Published var showMetadataEditor = false
    @Published var fileNamePattern: String = "%n - %t"
    @Published var readOffset: Int = 0
    @Published var audio = AudioSettings() { didSet { persist() } }
    @Published var qualityMode: RipQualityMode = .secure { didSet { persist() } }
    @Published var securePasses: Int = 2 { didSet { persist() } }
    @Published var secureStrict: Bool = false { didSet { persist() } }
    @Published var outputLayout: OutputLayout = .artistAlbum { didSet { persist() } }
    @Published var existingPolicy: ExistingFilePolicy = .uniquify { didSet { persist() } }
    @Published var writeTags: Bool = true { didSet { persist() } }
    @Published var embedCover: Bool = true { didSet { persist() } }
    @Published var showLog = false
    @Published var showSettings = false
    @Published var lastOutput: URL?
    @Published var appearanceTick: Int = 0

    let player = CDPlayer()
    /// 播放器直读时使用的光驱索引
    private var playerDriveIndex: Int? {
        drives.first(where: { $0.index == selectedDriveIndex })?.index ?? drives.first?.index
    }
    private var playerWindow: NSWindow?
    private var ripTask: Task<Void, Never>?
    private var pollTimer: Timer?
    private var appearanceObserver: NSObjectProtocol?
    private var lastDiscSignature: String = ""

    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.12.2"
    }

    init() {
        let defaults = UserDefaults.standard
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        outputDirectory = music.appendingPathComponent("Extract CD", isDirectory: true)

        if let saved = defaults.string(forKey: "outputDirectory") {
            outputDirectory = URL(fileURLWithPath: saved, isDirectory: true)
        }
        if let raw = defaults.string(forKey: "format"), let value = OutputFormat(rawValue: raw) {
            format = value
        }
        if defaults.object(forKey: "speed") != nil {
            speedMultiple = defaults.integer(forKey: "speed")
        }
        if let raw = defaults.string(forKey: "engine"), let value = EngineKind(rawValue: raw) {
            engine = value
        }
        if defaults.object(forKey: "makeCue") != nil {
            makeCue = defaults.bool(forKey: "makeCue")
        }
        if defaults.object(forKey: "makeLog") != nil {
            makeLog = defaults.bool(forKey: "makeLog")
        }
        if let pattern = defaults.string(forKey: "fileNamePattern"), !pattern.isEmpty {
            fileNamePattern = pattern
        }
        readOffset = defaults.integer(forKey: "readOffset")
        if defaults.object(forKey: "sampleRate") != nil,
           let value = SampleRateOption(rawValue: defaults.integer(forKey: "sampleRate")) {
            audio.sampleRate = value
        }
        if let value = BitDepthOption(rawValue: defaults.integer(forKey: "bitDepth")) { audio.bitDepth = value }
        if let value = ChannelOption(rawValue: defaults.integer(forKey: "channels")) { audio.channels = value }
        if defaults.object(forKey: "aacBitrate") != nil { audio.aacBitrate = defaults.integer(forKey: "aacBitrate") }
        if defaults.object(forKey: "flacCompression") != nil,
           let value = FLACCompression(rawValue: defaults.integer(forKey: "flacCompression")) {
            audio.flacCompression = value
        }
        audio.normalize = defaults.bool(forKey: "normalize")
        audio.keepRawWAV = defaults.bool(forKey: "keepRawWAV")
        if let raw = defaults.string(forKey: "qualityMode"), let value = RipQualityMode(rawValue: raw) { qualityMode = value }
        if defaults.object(forKey: "securePasses") != nil { securePasses = max(2, min(4, defaults.integer(forKey: "securePasses"))) }
        if defaults.object(forKey: "secureStrict") != nil { secureStrict = defaults.bool(forKey: "secureStrict") }
        if let raw = defaults.string(forKey: "outputLayout"), let value = OutputLayout(rawValue: raw) { outputLayout = value }
        if let raw = defaults.string(forKey: "existingPolicy"), let value = ExistingFilePolicy(rawValue: raw) { existingPolicy = value }
        if defaults.object(forKey: "writeTags") != nil { writeTags = defaults.bool(forKey: "writeTags") }
        if defaults.object(forKey: "embedCover") != nil { embedCover = defaults.bool(forKey: "embedCover") }

        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main) { [weak self] _ in
                Task { @MainActor in self?.appearanceTick &+= 1 }
            }

        startPolling()
        refresh(force: true)
    }

    deinit {
        pollTimer?.invalidate()
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
        }
    }

    // MARK: - 扫描

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard !self.isRipping, !self.isDemo, !self.isScanning else { return }
                self.refresh(force: false)
            }
        }
    }

    func refresh(force: Bool = false) {
        if isDemo && force {
            exitDemo()
            return
        }
        guard !isScanning, !isRipping, !isDemo else { return }
        isScanning = true
        Task.detached(priority: .userInitiated) {
            let snapshot = DiscScanner.scan()
            await MainActor.run {
                self.apply(snapshot: snapshot, force: force)
                self.isScanning = false
            }
        }
    }

    private func apply(snapshot: ScanSnapshot, force: Bool) {
        drives = snapshot.drives
        mount = snapshot.mounts.first

        /* 选中挂载光盘所在的光驱；否则保留当前选择 */
        if let bsd = snapshot.mounts.first?.bsd,
           let matched = drives.first(where: { $0.bsd == bsd }) {
            selectedDriveIndex = matched.index
        } else if !drives.contains(where: { $0.index == selectedDriveIndex }) {
            selectedDriveIndex = drives.first(where: { $0.hasMedia })?.index ?? drives.first?.index ?? 0
        }

        if let newDisc = snapshot.disc {
            let isNew = newDisc.signature != lastDiscSignature
            if isNew {
                lastDiscSignature = newDisc.signature
                disc = newDisc
                player.load(disc: newDisc, driveIndex: playerDriveIndex)
                discIsNonAudio = false
                album = newDisc.name == "音频 CD" ? "" : newDisc.name
                artist = ""
                albumArtist = ""
                year = ""
                genre = ""
                composer = ""
                conductor = ""
                performer = ""
                label = ""
                copyright = ""
                isrc = ""
                upc = ""
                discNumber = ""
                lyrics = ""
                coverImage = nil
                selectedTracks = Set(newDisc.tracks.filter(\.isAudio).map(\.number))
                trackStates = [:]
                trackProgress = [:]
                overallProgress = 0
                statusText = ""
                log(.info, "检测到音频光盘：\(newDisc.tracks.count) 首曲目，总时长 \(newDisc.totalDurationText)")
                if force, let mount = snapshot.mounts.first {
                    log(.info, "挂载点：\(mount.mountPath)（\(mount.device)）")
                }
            }
        } else {
            let hasMedia = drives.contains(where: { $0.hasMedia })
            guard disc != nil || discIsNonAudio != hasMedia else { return }

            disc = nil
            player.load(disc: nil)
            lastDiscSignature = ""
            album = ""
            artist = ""
            selectedTracks = []
            trackStates = [:]
            trackProgress = [:]
            overallProgress = 0
            discIsNonAudio = hasMedia

            if hasMedia {
                statusText = "检测到光盘，但没有音频轨"
                log(.warning, "检测到光盘，但没有可抓取的音频轨（可能是数据 CD）")
            } else {
                statusText = "等待光盘…"
                log(.info, "光盘已取出")
            }
        }
    }

    // MARK: - 光盘操作

    func selectDrive(_ index: Int) {
        selectedDriveIndex = index
        refresh(force: true)
    }

    func eject() {
        guard !isRipping else { return }
        let bsd = mount?.bsd ?? drives.first(where: { $0.index == selectedDriveIndex })?.bsd
        let path = mount?.mountPath
        log(.info, "正在弹出光盘…")
        Task.detached(priority: .userInitiated) {
            let ok = DiscMounter.eject(bsd: bsd, mountPath: path)
            await MainActor.run {
                self.log(ok ? .success : .warning, ok ? "已弹出光盘" : "弹出失败，请手动取出")
                if ok {
                    self.player.stop()
                    self.player.load(disc: nil)
                    self.disc = nil
                    self.lastDiscSignature = ""
                    self.selectedTracks = []
                }
                self.refresh(force: true)
            }
        }
    }

    func revealOutputFolder() {
        let url = lastOutput ?? outputDirectory
        NSWorkspace.shared.open(url)
    }

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        panel.message = "选择抓轨输出文件夹"
        panel.directoryURL = outputDirectory
        if panel.runModal() == .OK, let url = panel.url {
            outputDirectory = url
            persist()
        }
    }

    // MARK: - 曲目

    func allAudioTracksSelected() -> Bool {
        guard let disc else { return false }
        let audio = disc.tracks.filter(\.isAudio)
        return !audio.isEmpty && audio.allSatisfy { selectedTracks.contains($0.number) }
    }

    func setAllTracks(selected: Bool) {
        guard let disc else { return }
        if selected {
            selectedTracks = Set(disc.tracks.filter(\.isAudio).map(\.number))
        } else {
            selectedTracks = []
        }
    }

    func toggleTrack(_ number: Int) {
        if selectedTracks.contains(number) {
            selectedTracks.remove(number)
        } else {
            selectedTracks.insert(number)
        }
    }

    func ripOnlyTrack(_ number: Int) {
        guard !isRipping else { return }
        selectedTracks = [number]
        startRip()
    }

    func playTrack(_ number: Int) {
        player.play(number: number)
    }

    func setTitle(_ title: String, for number: Int) {
        guard var disc, let index = disc.tracks.firstIndex(where: { $0.number == number }) else { return }
        disc.tracks[index].title = title
        self.disc = disc
        player.syncTracks(from: disc)
    }

    var selectedTrackList: [Track] {
        guard let disc else { return [] }
        return disc.tracks.filter { $0.isAudio && selectedTracks.contains($0.number) }
    }

    // MARK: - 抓取

    func startRip() {
        guard !isRipping else { return }
        guard let disc else {
            banner = Banner(kind: .warning, text: "还没有检测到音频光盘")
            return
        }
        let tracks = selectedTrackList
        guard !tracks.isEmpty else {
            banner = Banner(kind: .warning, text: "请至少选择一首曲目")
            return
        }

        let drive = drives.first(where: { $0.index == selectedDriveIndex }) ?? drives.first
        if !isDemo, drive == nil {
            banner = Banner(kind: .warning, text: "没有可用的光驱")
            return
        }
        if !isDemo, engine == .volume, mount == nil {
            banner = Banner(kind: .warning, text: "当前没有挂载音频卷，请改用“直接访问光驱”或自动模式")
            return
        }

        trackStates = [:]
        trackProgress = [:]
        overallProgress = 0
        isRipping = true
        showLog = true
        banner = nil
        statusText = "准备抓取…"
        logs.removeAll()

        let plan = RipPlan(disc: disc,
                           tracks: tracks,
                           album: album.isEmpty ? disc.name : album,
                           artist: artist,
                           outputDirectory: outputDirectory,
                           format: format,
                           speedMultiple: speedMultiple,
                           engine: engine,
                           drive: isDemo ? nil : drive,
                           driveName: isDemo ? "演示光驱" : (drive?.displayName ?? "未知光驱"),
                           mount: isDemo ? nil : mount,
                           makeCue: makeCue,
                           makeLog: makeLog,
                           isDemo: isDemo,
                           fileNamePattern: fileNamePattern,
                           readOffset: readOffset,
                           metadata: discMetadata,
                           audio: audio,
                           qualityMode: qualityMode,
                           securePasses: securePasses,
                           secureStrict: secureStrict,
                           outputLayout: outputLayout,
                           existingPolicy: existingPolicy,
                           writeTags: writeTags,
                           embedCover: embedCover,
                           coverData: coverJPEGData())

        log(.info, "开始抓取 \(tracks.count) 首曲目 · \(format.title) · 倍速 \(SpeedPreset.label(for: speedMultiple))")
        log(.info, "输出目录：\(outputDirectory.path)")

        ripTask = Task.detached(priority: .userInitiated) { [self] in
            let emit: (RipUpdate) -> Void = { update in
                Task { @MainActor in self.apply(update) }
            }
            let runner = RipRunner(plan: plan, emit: emit)
            do {
                let report = try await runner.run()
                await MainActor.run { self.finish(report: report, directory: plan.outputDirectory) }
            } catch is CancellationError {
                await MainActor.run { self.finishCancelled() }
            } catch {
                await MainActor.run { self.finishFailed(error) }
            }
        }
    }

    func cancelRip() {
        guard isRipping else { return }
        log(.warning, "正在取消…")
        statusText = "正在取消…"
        ripTask?.cancel()
    }

    private func finish(report: RipReport, directory: URL) {
        isRipping = false
        overallProgress = 1
        statusText = "抓取完成"
        lastOutput = directory
        let total = report.tracks.reduce(Int64(0)) { $0 + $1.fileBytes }
        let folder = report.tracks.first?.url.deletingLastPathComponent() ?? directory
        lastOutput = folder
        var quality = ""
        if report.qualityMode == .secure && report.verifiedCount > 0 {
            quality = report.verifyFailures == 0 ? "，安全模式校验全部一致" : "，\(report.verifyFailures) 首校验不一致"
        }
        banner = Banner(kind: .success,
                        text: "已完成 \(report.tracks.count) 首曲目（\(Fmt.bytes(total))）\(quality)，保存在 \(folder.lastPathComponent)")
        log(.success, "全部完成：\(report.tracks.count) 首曲目，\(Fmt.bytes(total))\(quality)")
        log(.info, "质量报告已写入抓轨日志")
        RipNotifier.notify(title: "抓轨完成",
                           body: "\(album.isEmpty ? disc?.name ?? "音频 CD" : album) · \(report.tracks.count) 首已保存到 \(folder.lastPathComponent)\(quality)")
    }

    private func finishCancelled() {
        isRipping = false
        statusText = "已取消"
        overallProgress = 0
        banner = Banner(kind: .warning, text: "抓取已取消，未完成的临时文件已清理")
        log(.warning, "抓取已取消")
    }

    private func finishFailed(_ error: Error) {
        isRipping = false
        statusText = "抓取失败"
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        banner = Banner(kind: .error, text: message)
        log(.error, message)
        RipNotifier.notify(title: "抓轨失败", body: message, isError: true)
    }

    // MARK: - 更新处理

    func apply(_ update: RipUpdate) {
        switch update {
        case .log(let level, let text):
            log(level, text)
        case .trackProgress(let number, let progress):
            trackProgress[number] = max(0, min(1, progress))
        case .trackState(let number, let state):
            trackStates[number] = state
        case .overall(let progress):
            overallProgress = max(0, min(1, progress))
        case .status(let text):
            statusText = text
        }
    }

    func log(_ level: LogEntry.Level, _ text: String) {
        logs.append(LogEntry(level: level, text: text))
        if logs.count > 800 { logs.removeFirst(logs.count - 800) }
    }

    // MARK: - 元数据

    func lookupMetadata() {
        guard let disc else {
            metadataStatus = "没有可查询的光盘"
            return
        }
        guard !isLookingUpMetadata else { return }
        isLookingUpMetadata = true
        metadataStatus = "正在查询 MusicBrainz…"
        log(.info, "正在通过 MusicBrainz 查询光盘元数据…")

        Task {
            do {
                let match = try await MusicBrainz.lookup(disc: disc)
                album = match.album
                artist = match.artist
                albumArtist = match.artist
                if !match.year.isEmpty { year = match.year }
                if !match.genre.isEmpty { genre = match.genre }
                if !match.label.isEmpty { label = match.label }
                if !match.upc.isEmpty { upc = match.upc }
                if var updated = self.disc {
                    for index in updated.tracks.indices {
                        if let title = match.trackTitles[updated.tracks[index].number], !title.isEmpty {
                            updated.tracks[index].title = title
                        }
                    }
                    self.disc = updated
                    player.syncTracks(from: updated)
                }
                metadataStatus = "已匹配：\(match.album)"
                log(.success, "MusicBrainz 匹配成功：\(match.album) — \(match.artist)")

                if !match.releaseID.isEmpty,
                   let data = await MusicBrainz.fetchCover(releaseID: match.releaseID),
                   let image = NSImage(data: data) {
                    coverImage = image
                    try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
                    let coverURL = outputDirectory.appendingPathComponent("cover.jpg")
                    try? data.write(to: coverURL)
                    log(.info, "封面已保存：\(coverURL.lastPathComponent)")
                }
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                metadataStatus = message
                log(.warning, "元数据查询失败：\(message)")
            }
            isLookingUpMetadata = false
        }
    }

    func applyMetadata(_ metadata: DiscMetadata) {
        album = metadata.album
        artist = metadata.artist
        albumArtist = metadata.albumArtist
        year = metadata.year
        genre = metadata.genre
        composer = metadata.composer
        conductor = metadata.conductor
        performer = metadata.performer
        label = metadata.label
        copyright = metadata.copyright
        isrc = metadata.isrc
        upc = metadata.upc
        discNumber = metadata.discNumber
        lyrics = metadata.lyrics
    }

    func chooseCover() {
        let panel = NSOpenPanel()
        panel.allowedFileTypes = ["jpg", "jpeg", "png"]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url) {
            coverImage = image
        }
    }

    // MARK: - 诊断

    func runHardwareDiagnostics() {
        guard !isRipping else { return }
        showLog = true
        banner = Banner(kind: .info, text: "正在进行硬件诊断，结果见下方日志")
        log(.info, "开始硬件诊断…")
        Task.detached(priority: .userInitiated) { [self] in
            HardwareDiagnostics.run { line in
                Task { @MainActor in self.log(.info, line) }
            }
            await MainActor.run { self.log(.success, "硬件诊断结束") }
        }
    }

    // MARK: - 演示

    func loadDemo() {
        isDemo = true
        drives = [Drive(index: 0, vendor: "Apple", product: "SuperDrive（演示）",
                        revision: "1.0", bsd: "disk8", hasMedia: true)]
        mount = nil
        selectedDriveIndex = 0

        let demo = DemoData.disc()
        disc = demo
        player.load(disc: demo, driveIndex: nil)
        lastDiscSignature = demo.signature
        album = demo.name
        artist = "CD Ripper Demo"
        selectedTracks = Set(demo.tracks.map(\.number))
        trackStates = [:]
        trackProgress = [:]
        overallProgress = 0
        statusText = "演示模式：界面体验用"
        logs.removeAll()
        log(.info, "已加载演示光盘（\(demo.tracks.count) 首曲目），抓取结果为模拟音频")
    }

    func exitDemo() {
        isDemo = false
        disc = nil
        player.load(disc: nil)
        drives = []
        mount = nil
        album = ""
        artist = ""
        selectedTracks = []
        statusText = ""
        lastDiscSignature = ""
        refresh(force: true)
    }

    // MARK: - 设置持久化

    var discMetadata: DiscMetadata {
        DiscMetadata(album: album, artist: artist, albumArtist: albumArtist,
                     year: year, genre: genre, composer: composer, conductor: conductor,
                     performer: performer, label: label, copyright: copyright,
                     isrc: isrc, upc: upc, discNumber: discNumber, lyrics: lyrics)
    }

    func coverJPEGData() -> Data? {
        guard let image = coverImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
    }



    // MARK: - 安装与权限提醒

    func showInstallHelp() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "安装与权限说明"
        let path = Bundle.main.bundleURL.path
        let quarantined = getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
        alert.informativeText = """
        \(quarantined ? "当前状态：检测到下载隔离标记。若刚下载完打不开属正常，软件未购买 Apple 付费公证。" : "当前状态：未发现下载隔离标记，可直接双击打开。")

        1. 若系统提示「无法验证开发者」：去「系统设置 → 隐私与安全性 → 安全性」点「仍要打开」，或在终端运行下面这行命令（下方按钮可复制）：
        xattr -dr com.apple.quarantine "/Applications/Extract CD.app"

        2. 直读光驱或 Secure 抓轨若提示权限不足：点下方按钮打开「完全磁盘访问权限」，勾选「Extract CD」后重启软件。

        3. 通过 Homebrew 安装的用户：Cask 会自动完成去隔离，命令为：
        brew install --cask guhong-gu/tap/extract-cd
        """
        alert.addButton(withTitle: "知道了")
        alert.addButton(withTitle: "复制去隔离命令")
        alert.addButton(withTitle: "打开权限设置")
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            let board = NSPasteboard.general
            board.clearContents()
            board.setString("xattr -dr com.apple.quarantine \"/Applications/Extract CD.app\"", forType: .string)
            banner = Banner(kind: .info, text: "去隔离命令已复制，打开「终端」粘贴回车即可。")
            log(.success, "已复制去隔离命令到剪贴板")
        } else if response == .alertThirdButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func checkFirstLaunchInstallNotice() {
        let key = "installNoticeShownV1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        showInstallHelp()
    }

    // MARK: - CD 播放窗口

    func showPlayerWindow() {
        if let window = playerWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let root = CDPlayerView()
            .environmentObject(self)
            .environmentObject(player)
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.title = "CD 播放"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 560, height: 680))
        window.minSize = NSSize(width: 520, height: 600)
        window.center()
        window.isReleasedWhenClosed = false
        playerWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func persist() {
        let defaults = UserDefaults.standard
        defaults.set(outputDirectory.path, forKey: "outputDirectory")
        defaults.set(format.rawValue, forKey: "format")
        defaults.set(speedMultiple, forKey: "speed")
        defaults.set(engine.rawValue, forKey: "engine")
        defaults.set(makeCue, forKey: "makeCue")
        defaults.set(makeLog, forKey: "makeLog")
        defaults.set(fileNamePattern, forKey: "fileNamePattern")
        defaults.set(readOffset, forKey: "readOffset")
        defaults.set(audio.sampleRate.rawValue, forKey: "sampleRate")
        defaults.set(audio.bitDepth.rawValue, forKey: "bitDepth")
        defaults.set(audio.channels.rawValue, forKey: "channels")
        defaults.set(audio.aacBitrate, forKey: "aacBitrate")
        defaults.set(audio.flacCompression.rawValue, forKey: "flacCompression")
        defaults.set(audio.normalize, forKey: "normalize")
        defaults.set(audio.keepRawWAV, forKey: "keepRawWAV")
        defaults.set(qualityMode.rawValue, forKey: "qualityMode")
        defaults.set(securePasses, forKey: "securePasses")
        defaults.set(secureStrict, forKey: "secureStrict")
        defaults.set(outputLayout.rawValue, forKey: "outputLayout")
        defaults.set(existingPolicy.rawValue, forKey: "existingPolicy")
        defaults.set(writeTags, forKey: "writeTags")
        defaults.set(embedCover, forKey: "embedCover")
    }

    // MARK: - 派生

    var engineBadge: String {
        if isDemo { return "演示模式" }
        switch engine {
        case .auto:   return mount != nil ? "自动 · 卷读取" : "自动 · 直接访问"
        case .volume: return "系统卷读取"
        case .direct: return "直接访问光驱"
        }
    }

    var speedDescription: String {
        if isDemo { return "演示模式下不模拟真实倍速" }
        switch engine {
        case .volume:
            return speedMultiple == 0
                ? "不限制传输速度"
                : "以传输限速实现：约 \(speedMultiple * 176) KB/s"
        case .direct:
            return speedMultiple == 0
                ? "使用光驱最大转速"
                : "通过 DKIOCCDSETSPEED 设置光驱转速：约 \(speedMultiple * 176) KB/s"
        case .auto:
            return mount != nil
                ? "当前为卷读取，倍速以传输限速实现"
                : "当前为直接访问，倍速控制光驱转速"
        }
    }

    var outputPathDisplay: String {
        var path = outputDirectory.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            path = "~" + path.dropFirst(home.count)
        }
        return path
    }
}
