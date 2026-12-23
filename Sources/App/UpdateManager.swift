import Foundation
import AppKit
import Combine

// MARK: - 更新信息

struct UpdateInfo: Equatable {
    let version: String
    let notes: String
    let assetName: String
    let downloadURL: URL?
    let pageURL: URL?
}

// MARK: - 更新管理

@MainActor
final class UpdateManager: ObservableObject {

    static let repository = "guhong-gu/extract-cd"

    @Published var isChecking = false
    @Published var isInstalling = false
    @Published var available: UpdateInfo?
    @Published var status: String = ""
    @Published var downloadProgress: Double = 0
    private var progressObservation: NSKeyValueObservation?
    @Published var lastError: String?

    @Published var autoCheck: Bool {
        didSet { UserDefaults.standard.set(autoCheck, forKey: "autoCheckUpdates") }
    }

    let currentVersion: String

    /// 安装完成后如何结束当前进程（测试时可替换）
    var onReadyToRestart: () -> Void = { NSApp.terminate(nil) }

    private let session: URLSession
    private var downloadTask: URLSessionDownloadTask?
    private var downloadAttempts = 0

    init(versionOverride: String? = nil) {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "autoCheckUpdates") == nil {
            autoCheck = true
        } else {
            autoCheck = defaults.bool(forKey: "autoCheckUpdates")
        }
        currentVersion = versionOverride
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    // MARK: 自动检查

    func autoCheckIfNeeded() {
        guard autoCheck else { return }
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: "lastUpdateCheck") as? Date,
           Date().timeIntervalSince(last) < 24 * 60 * 60 {
            return
        }
        check(manual: false)
    }

    // MARK: 检查

    func check(manual: Bool) {
        guard !isChecking else { return }
        isChecking = true
        lastError = nil
        status = "正在检查更新…"

        guard let url = URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest") else {
            finish(status: "更新地址无效", manual: manual)
            return
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ExtractCD/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                DispatchQueue.main.async {
                    let hint: String
                    switch http.statusCode {
                    case 403: hint = "检查更新失败：GitHub API 访问受限（403，可能是频率限制），请稍后再试"
                    case 404: hint = "检查更新失败：找不到发布信息（404）"
                    default:  hint = "检查更新失败：HTTP \(http.statusCode)"
                    }
                    self.finish(status: hint, manual: manual)
                }
                return
            }
            if let error {
                DispatchQueue.main.async {
                    self.finish(status: "检查更新失败：\(error.localizedDescription)", manual: manual)
                }
                return
            }
            guard let data else {
                DispatchQueue.main.async { self.finish(status: "检查更新失败：没有返回数据", manual: manual) }
                return
            }

            do {
                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                DispatchQueue.main.async {
                    self.handle(release: release, manual: manual)
                }
            } catch {
                DispatchQueue.main.async {
                    self.finish(status: "解析更新信息失败：\(error.localizedDescription)", manual: manual)
                }
            }
        }.resume()
    }

    private func handle(release: GitHubRelease, manual: Bool) {
        UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
        let latest = Self.normalize(release.tag_name)

        if !Self.isNewer(latest, than: currentVersion) {
            available = nil
            finish(status: "已是最新版本（\(currentVersion)）", manual: manual)
            return
        }

        let asset = Self.selectAsset(from: release.assets)

        let info = UpdateInfo(version: latest,
                              notes: release.body ?? "",
                              assetName: asset?.name ?? "",
                              downloadURL: asset.flatMap { URL(string: $0.browser_download_url) },
                              pageURL: URL(string: release.html_url))
        available = info
        isChecking = false
        lastError = nil
        status = "发现新版本 \(latest)"
        if manual, asset == nil {
            status = "发现新版本 \(latest)，但没有可用的安装包"
        }
    }

    private func finish(status text: String, manual: Bool) {
        isChecking = false
        if available == nil || !text.hasPrefix("发现新版本") {
            status = text
        }
        if !manual, !text.hasPrefix("发现新版本") {
            /* 自动检查静默失败，不打断用户 */
        }
    }

    /// 用本地保存的 GitHub 响应做一次解析（自测用）
    func checkFromJSON(path: String, manual: Bool) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            status = "无法读取 JSON 文件"
            return
        }
        do {
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            handle(release: release, manual: manual)
        } catch {
            status = "解析 JSON 失败：\(error.localizedDescription)"
        }
    }

    // MARK: 下载与安装

    func install(_ info: UpdateInfo) {
        guard !isInstalling else { return }
        guard let downloadURL = info.downloadURL else {
            status = "该版本没有可下载的安装包"
            openReleasePage(info)
            return
        }

        isInstalling = true
        downloadProgress = 0
        downloadAttempts = 0
        status = "正在下载 \(info.version)…"
        startDownload(info, url: downloadURL)
    }

    private func startDownload(_ info: UpdateInfo, url downloadURL: URL) {
        status = downloadAttempts > 0 ? "下载超时，正在重试 \(info.version)…" : "正在下载 \(info.version)…"

        var request = URLRequest(url: downloadURL)
        request.timeoutInterval = 120
        let task = session.downloadTask(with: request) { [weak self] temporaryURL, response, error in
            guard let self else { return }
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                DispatchQueue.main.async {
                    self.isInstalling = false
                    self.status = "下载失败：HTTP \(http.statusCode)"
                }
                return
            }
            guard let temporaryURL, error == nil else {
                DispatchQueue.main.async {
                    self.progressObservation?.invalidate()
                    self.progressObservation = nil
                    self.downloadProgress = 0
                    let ns = error as NSError?
                    if let ns, (ns.domain == NSURLErrorDomain &&
                                [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost].contains(ns.code)),
                       self.downloadAttempts < 1 {
                        self.downloadAttempts += 1
                        self.startDownload(info, url: downloadURL)
                        return
                    }
                    self.isInstalling = false
                    self.status = "下载失败：\(error?.localizedDescription ?? "未知错误")"
                }
                return
            }

            DispatchQueue.main.async {
                self.progressObservation?.invalidate()
                self.progressObservation = nil
            }
            // URLSession 会在回调返回后删除 temporaryURL，必须在返回前同步搬到我们自己的目录
            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("cdripper-download-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                let ext = (info.assetName as NSString).pathExtension
                let localName = ext.isEmpty ? "package.dmg" : "\(info.assetName)"
                let localArchive = work.appendingPathComponent(localName.isEmpty ? "package.dmg" : localName)
                try FileManager.default.moveItem(at: temporaryURL, to: localArchive)

                DispatchQueue.global(qos: .userInitiated).async {
                    defer { try? FileManager.default.removeItem(at: work) }
                    do {
                        let prepared = try Self.prepareBundle(zip: localArchive,
                                                               assetName: info.assetName,
                                                               version: info.version,
                                                               cleanupWork: true)
                        DispatchQueue.main.async {
                            self.installPrepared(prepared.app, payloadDirectory: prepared.workDir, info: info)
                        }
                    } catch {
                        DispatchQueue.main.async {
                            self.isInstalling = false
                            self.status = error.localizedDescription
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.isInstalling = false
                    self.status = "保存安装包失败：\(error.localizedDescription)"
                }
            }
        }
        progressObservation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in self?.downloadProgress = value }
        }
        downloadTask = task
        task.resume()
    }

    /// 用本地安装包（dmg/zip）走一遍与线上更新相同的安装流程（自测用）
    func installLocalArchive(at url: URL, version: String) {
        guard !isInstalling else { return }
        isInstalling = true
        status = "正在从本地安装包更新到 \(version)…"
        let info = UpdateInfo(version: version, notes: "", assetName: url.lastPathComponent,
                              downloadURL: url, pageURL: nil)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let prepared = try Self.prepareBundle(zip: url, assetName: url.lastPathComponent,
                                                      version: version, cleanupWork: true)
                DispatchQueue.main.async {
                    self.installPrepared(prepared.app, payloadDirectory: prepared.workDir, info: info)
                }
            } catch {
                DispatchQueue.main.async {
                    self.isInstalling = false
                    self.status = error.localizedDescription
                }
            }
        }
    }

    private func installPrepared(_ newApp: URL, payloadDirectory: URL, info: UpdateInfo) {
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app" else {
            isInstalling = false
            status = "当前不是从 App 包运行，无法自动安装"
            return
        }

        let parent = target.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            isInstalling = false
            status = "没有写入权限，请手动把下载的 App 拖进「应用程序」"
            NSWorkspace.shared.selectFile(newApp.path, inFileViewerRootedAtPath: newApp.deletingLastPathComponent().path)
            return
        }

        status = "正在安装 \(info.version)，应用会自动重启…"
        let script = """
        #!/bin/bash
        set -u
        TARGET="$1"
        NEW="$2"
        PID="$3"
        PAYLOAD_DIR="$4"
        STAGE="${TARGET}.new-update"
        BACKUP="${TARGET}.old-update"
        cleanup() {
            rm -rf "$STAGE" "$BACKUP"
            [ -d "$PAYLOAD_DIR" ] && rm -rf "$PAYLOAD_DIR"
            rm -f "$0"
        }
        trap cleanup EXIT

        sleep 0.8
        while kill -0 "$PID" 2>/dev/null; do sleep 0.3; done

        # 准备可写副本（兼容从只读 DMG 拷出的只读目录）
        chmod -R u+w "$NEW" 2>/dev/null || true
        rm -rf "$STAGE" "$BACKUP"
        if ! /usr/bin/ditto "$NEW" "$STAGE"; then
            /usr/bin/logger "Extract CD 更新失败：复制新包到暂存目录失败"
            exit 1
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$STAGE" 2>/dev/null || true

        # 先备份旧包，替换成功后再删除，失败则回滚
        if [ -d "$TARGET" ]; then
            chmod -R u+w "$TARGET" 2>/dev/null || true
            mv "$TARGET" "$BACKUP" || exit 1
        fi
        if mv "$STAGE" "$TARGET"; then
            rm -rf "$BACKUP"
        else
            [ -d "$BACKUP" ] && mv "$BACKUP" "$TARGET"
            exit 1
        fi

        if [ -z "${CDRIPPER_NO_RELAUNCH:-}" ]; then
            /usr/bin/open "$TARGET"
        fi
        """

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cdripper-install-\(UUID().uuidString).sh")
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        } catch {
            isInstalling = false
            status = "准备安装脚本失败：\(error.localizedDescription)"
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL.path, target.path, newApp.path, String(ProcessInfo.processInfo.processIdentifier), payloadDirectory.path]
        do {
            try process.run()
        } catch {
            isInstalling = false
            status = "启动安装脚本失败：\(error.localizedDescription)"
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.onReadyToRestart()
        }
    }

    /// 从安装包（DMG 或 ZIP，文件名扩展名可能缺失或叫 .tmp）提取 App。
    nonisolated static func prepareBundle(zip: URL, assetName: String, version: String, cleanupWork: Bool = true) throws -> (app: URL, workDir: URL) {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("cdripper-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            let zipLike = isZipFile(zip)
            if !zipLike {
                // 默认 DMG（发行包主体是 DMG）；挂载失败再尝试 ZIP 兜底
                if (try? mountAndCopy(dmg: zip, into: work)) != nil {
                    // mounted
                } else {
                    try extractZip(zip: zip, into: work)
                }
            } else {
                do {
                    try extractZip(zip: zip, into: work)
                } catch {
                    try mountAndCopy(dmg: zip, into: work)
                }
            }
        } catch {
            if cleanupWork { try? FileManager.default.removeItem(at: work) }
            throw error
        }

        guard let app = findApp(in: work) else {
            if cleanupWork { try? FileManager.default.removeItem(at: work) }
            throw UpdateError.message("安装包中找不到 App（Extract CD.app）")
        }

        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let dictionary = NSDictionary(contentsOf: plist),
              let bundleVersion = (dictionary["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            if cleanupWork { try? FileManager.default.removeItem(at: work) }
            throw UpdateError.message("安装包缺少版本信息")
        }
        guard bundleVersion == version else {
            if cleanupWork { try? FileManager.default.removeItem(at: work) }
            throw UpdateError.message("安装包版本（\(bundleVersion)）与发布版本（\(version)）不一致")
        }
        // 若当前工作目录直接包含 .app，把整个 work 目录作为 payloadDirectory 交给安装脚本在完成后清理
        return (app, work)
    }

    private nonisolated static func isZipFile(_ url: URL) -> Bool {
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let head = try? handle.read(upToCount: 4), head.count == 4 {
                return head[0] == 0x50 && head[1] == 0x4B && (head[2] == 3 || head[2] == 5 || head[2] == 7)
            }
        }
        return url.pathExtension.lowercased() == "zip"
    }

    private nonisolated static func extractZip(zip: URL, into work: URL) throws {
        let zipDir = work.appendingPathComponent("zip-extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: zipDir, withIntermediateDirectories: true)
        let result = Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, zipDir.path], timeout: 180)
        guard result.succeeded else {
            throw UpdateError.message("解压安装包失败：\(result.output)")
        }
    }

    private nonisolated static func mountAndCopy(dmg: URL, into work: URL) throws {
        let mountPoint = FileManager.default.temporaryDirectory
            .appendingPathComponent("cdripper-mnt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        defer {
            _ = Shell.run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-force"], timeout: 60)
            try? FileManager.default.removeItem(at: mountPoint)
        }

        let attach = Shell.run("/usr/bin/hdiutil",
                               ["attach", "-nobrowse", "-readonly", "-noverify", "-mountpoint", mountPoint.path, dmg.path],
                               timeout: 120)
        guard attach.succeeded else {
            throw UpdateError.message("挂载 DMG 失败：\(attach.output)")
        }

        guard let mountedApp = findApp(in: mountPoint) else {
            throw UpdateError.message("DMG 中找不到 Extract CD.app")
        }
        let copy = work.appendingPathComponent(mountedApp.lastPathComponent)
        let ditto = Shell.run("/usr/bin/ditto", [mountedApp.path, copy.path], timeout: 180)
        guard ditto.succeeded else {
            throw UpdateError.message("从 DMG 复制 App 失败：\(ditto.output)")
        }
        _ = Shell.run("/bin/chmod", ["-R", "u+w", copy.path], timeout: 60)
    }

    private nonisolated static func findApp(in directory: URL) -> URL? {
        let enumerator = FileManager.default.enumerator(at: directory,
                                                        includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles])
        while let item = enumerator?.nextObject() as? URL {
            if item.pathExtension == "app",
               FileManager.default.fileExists(atPath: item.appendingPathComponent("Contents/Info.plist").path) {
                return item
            }
        }
        return nil
    }

    func openReleasePage(_ info: UpdateInfo?) {
        let url = info?.pageURL ?? URL(string: "https://github.com/\(Self.repository)/releases/latest")
        if let url { NSWorkspace.shared.open(url) }
    }

    // MARK: 架构与资源选择

    nonisolated static var isAppleSilicon: Bool {
        if let forced = ProcessInfo.processInfo.environment["CDRIPPER_FORCE_ARCH"],
           !forced.isEmpty {
            return forced.lowercased().contains("arm")
        }
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0, translated == 1 {
            return false
        }
        var sysinfo = utsname()
        uname(&sysinfo)
        let machine = withUnsafeBytes(of: &sysinfo.machine) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return machine == "arm64"
    }

    nonisolated static var architectureToken: String {
        isAppleSilicon ? "arm64" : "x86_64"
    }

    /// 优先选择与当前架构匹配的 DMG，其次 zip，最后才退回其它资源
    private nonisolated static func selectAsset(from assets: [GitHubAsset]) -> GitHubAsset? {
        let token = architectureToken
        let pool = assets.filter { $0.name.lowercased().contains(token) }

        func first(where suffix: String, in list: [GitHubAsset]) -> GitHubAsset? {
            list.first { $0.name.lowercased().hasSuffix(suffix) }
        }
        return first(where: ".dmg", in: pool)
            ?? first(where: ".zip", in: pool)
    }

    // MARK: 版本工具

    nonisolated static func normalize(_ tag: String) -> String {
        var text = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        return text
    }

    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        let left = parts(candidate)
        let right = parts(current)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    private nonisolated static func parts(_ version: String) -> [Int] {
        version.split(separator: ".").map { component in
            Int(component.prefix { $0.isNumber }) ?? 0
        }
    }
}

enum UpdateError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

// MARK: - GitHub 响应

private struct GitHubRelease: Decodable {
    let tag_name: String
    let body: String?
    let html_url: String
    let assets: [GitHubAsset]
}

private struct GitHubAsset: Decodable {
    let name: String
    let browser_download_url: String
}
