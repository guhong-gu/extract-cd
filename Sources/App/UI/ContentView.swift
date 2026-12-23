import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updates: UpdateManager
    @EnvironmentObject var player: CDPlayer

    var body: some View {
        ZStack {
            Theme.background.edgesIgnoringSafeArea(.all)
            VStack(spacing: 0) {
                topBar
                Rectangle().fill(Theme.divider).frame(height: 1)
                HStack(spacing: 0) {
                    SidebarView()
                        .frame(width: 260)
                    Rectangle().fill(Theme.divider).frame(width: 1)
                    mainArea
                }
            }
        }
        .frame(minWidth: 1080, minHeight: 700)
        .sheet(isPresented: $model.showSettings) {
            SettingsView()
                .environmentObject(model)
                .environmentObject(updates)
        }
        .sheet(isPresented: $model.showMetadataEditor) {
            MetadataEditorView()
                .environmentObject(model)
        }
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack(spacing: 10) {
            DiscLogo(size: 24)

            VStack(alignment: .leading, spacing: 0) {
                Text("Extract CD")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("v\(model.appVersion) · 双引擎 · 可调倍速")
                    .font(.system(size: 9.5))
                    .foregroundColor(Theme.tertiaryText)
            }

            Spacer(minLength: 16)

            driveMenu

            IconButton(systemName: "music.note", help: "打开 CD 播放模块") {
                model.showPlayerWindow()
            }
            IconButton(systemName: "arrow.clockwise", help: "重新扫描光驱与光盘") {
                model.refresh(force: true)
            }
            IconButton(systemName: "eject", help: "弹出光盘") {
                model.eject()
            }
            IconButton(systemName: model.showLog ? "terminal.fill" : "terminal",
                       help: model.showLog ? "隐藏日志" : "显示日志") {
                model.showLog.toggle()
            }

            IconButton(systemName: "gearshape", help: "设置与更新") {
                model.showSettings = true
            }
        }
        .padding(.leading, 78)
        .padding(.trailing, 14)
        .frame(height: 58)
        .background(VisualEffectBackground(material: .headerView))
        .overlay(
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Rectangle().fill(Theme.divider).frame(height: 1)
            }
        )
    }

    private var driveMenu: some View {
        Menu {
            if model.drives.isEmpty {
                Button("未检测到光驱") {}.disabled(true)
            } else {
                ForEach(model.drives) { drive in
                    Button("\(drive.displayName)  ·  \(drive.hasMedia ? "有光盘" : "无光盘")") {
                        model.selectDrive(drive.index)
                    }
                }
            }
            Divider()
            Button("重新扫描") { model.refresh(force: true) }
        } label: {
            HStack(spacing: 6) {
                Icon("opticaldiscdrive")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.secondary)
                Text(driveLabel)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .foregroundColor(model.drives.isEmpty ? Color.secondary : Color.primary)
                Icon("chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundColor(Theme.tertiaryText)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule(style: .continuous).fill(Theme.card))
            .overlay(Capsule(style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var driveLabel: String {
        if model.isDemo { return "演示光驱" }
        if model.drives.isEmpty { return "未检测到光驱" }
        let drive = model.drives.first(where: { $0.index == model.selectedDriveIndex }) ?? model.drives[0]
        let name = drive.displayName
        return name.count > 26 ? String(name.prefix(26)) + "…" : name
    }

    // MARK: - 主区域

    private var mainArea: some View {
        VStack(spacing: 14) {
            if let update = updates.available {
                updateBanner(update)
            }
            if let banner = model.banner {
                bannerView(banner)
            }

            if let disc = model.disc {
                DiscHeader(disc: disc)
                TrackPanel()
                if model.showLog {
                    LogPanel().frame(height: 164)
                }
                if player.currentTrack != nil {
                    NowPlayingBar()
                }
                RipFooter()
            } else {
                EmptyDiscView()
                if model.showLog {
                    LogPanel().frame(height: 164)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func updateBanner(_ info: UpdateInfo) -> some View {
        HStack(spacing: 8) {
            Icon("arrow.down.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.mint)
            VStack(alignment: .leading, spacing: 1) {
                Text("发现新版本 \(info.version)")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("当前 \(updates.currentVersion) · 可自动下载并重启安装")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 6)
            Button(updates.isInstalling ? "安装中…" : "下载并安装") {
                updates.install(info)
            }
            .disabled(updates.isInstalling)
            .font(.system(size: 11))
            Button("详情") {
                model.showSettings = true
            }
            .font(.system(size: 11))
            Button {
                updates.available = nil
            } label: {
                Icon("xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.mint.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.mint.opacity(0.25), lineWidth: 1)
        )
    }

    private func bannerView(_ banner: Banner) -> some View {
        HStack(spacing: 8) {
            Icon(iconName(for: banner.kind))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(color(for: banner.kind))
            Text(banner.text)
                .font(.system(size: 11))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                model.banner = nil
            } label: {
                Icon("xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(color(for: banner.kind).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(color(for: banner.kind).opacity(0.22), lineWidth: 1)
        )
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func iconName(for kind: Banner.Kind) -> String {
        switch kind {
        case .error:   return "exclamationmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .success: return "checkmark.circle.fill"
        case .info:    return "info.circle.fill"
        }
    }

    private func color(for kind: Banner.Kind) -> Color {
        switch kind {
        case .error:   return Theme.danger
        case .warning: return Theme.warn
        case .success: return Theme.mint
        case .info:    return Theme.accent
        }
    }
}

// MARK: - 光盘标题区

private struct DiscHeader: View {
    @EnvironmentObject var model: AppModel
    let disc: Disc

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            ArtworkView(image: model.coverImage, size: 148, corner: 10)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .center, spacing: 8) {
                    TextField("未命名专辑", text: $model.album)
                        .textFieldStyle(.plain)
                        .font(.system(size: 28, weight: .bold))
                        .disabled(model.isRipping)

                    Spacer(minLength: 4)

                    if model.isDemo {
                        Pill(text: "演示模式", icon: "opticaldisc", color: Theme.warn)
                        Button("连接真实光驱") { model.exitDemo() }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(Theme.accent)
                    }
                }

                TextField("艺术家 / 乐队", text: $model.artist)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: 420, alignment: .leading)
                    .disabled(model.isRipping)

                HStack(spacing: 7) {
                    Pill(text: "音频 CD", icon: "opticaldisc", color: Theme.accent)
                    Pill(text: "\(disc.tracks.count) 首", color: Color.secondary)
                    Pill(text: disc.totalDurationText, icon: "clock", color: Color.secondary)
                    if !model.year.isEmpty { Pill(text: model.year, color: Color.secondary) }
                    if !model.genre.isEmpty { Pill(text: model.genre, color: Color.secondary) }
                    Pill(text: sourceLabel, icon: "internaldrive", color: Theme.mint)
                }

                HStack(spacing: 10) {
                    Button {
                        model.lookupMetadata()
                    } label: {
                        HStack(spacing: 5) {
                            Icon("music.note.list").font(.system(size: 10, weight: .semibold))
                            Text(model.isLookingUpMetadata ? "查询中…" : "查询元数据")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.disc == nil || model.isLookingUpMetadata)

                    Button("编辑元数据…") { model.showMetadataEditor = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .disabled(model.isRipping)
                }
                .padding(.top, 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 2)
    }

    private var sourceLabel: String {
        switch disc.source {
        case .mounted: return "系统卷读取"
        case .direct:  return "直接访问"
        case .demo:    return "模拟音频"
        }
    }
}

// MARK: - 空状态

private struct EmptyDiscView: View {
    @EnvironmentObject var model: AppModel

    private var title: String {
        if model.isDemo { return "演示光盘已加载" }
        if model.discIsNonAudio { return "这张光盘没有音频轨" }
        return "未检测到音频光盘"
    }

    private var message: String {
        if model.isDemo { return "现在就可以试用倍速设置与抓取流程。" }
        if model.discIsNonAudio {
            return "光驱里检测到光盘，但它看起来是数据 CD（或混合模式里没有音轨）。换一张音乐 CD 再试。"
        }
        return "把音乐 CD 放入光驱后会自动识别；没有实体光盘时，也可以用演示光盘体验完整流程。"
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 10)

            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Theme.accent.opacity(0.18), Theme.accent.opacity(0.02)],
                                         center: .center, startRadius: 6, endRadius: 96))
                    .frame(width: 176, height: 176)
                DiscLogo(size: 86)
            }

            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 22) {
                stepHint(1, icon: "opticaldisc", title: "放入音乐 CD", note: "自动识别音轨")
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Theme.tertiaryText)
                stepHint(2, icon: "checklist", title: "勾选曲目", note: "可查询封面与曲名")
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Theme.tertiaryText)
                stepHint(3, icon: "arrow.down.to.line", title: "开始抓取", note: "Secure 多重校验")
            }
            .padding(.vertical, 4)

            HStack(spacing: 12) {
                Button {
                    model.refresh(force: true)
                } label: {
                    HStack(spacing: 5) { Icon("arrow.clockwise"); Text("重新扫描") }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                        .background(Capsule(style: .continuous).fill(Theme.chip))
                }
                .buttonStyle(.plain)

                Button {
                    model.loadDemo()
                } label: {
                    HStack(spacing: 5) { Icon("opticaldisc"); Text("体验演示光盘") }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                        .background(Capsule(style: .continuous).fill(Theme.accent))
                }
                .buttonStyle(.plain)
            }

            Text("支持输出 AIFF / WAV / FLAC / ALAC / AAC · 全部由 macOS 原生编码器完成")
                .font(.system(size: 10))
                .foregroundColor(Theme.tertiaryText)

            Spacer(minLength: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stepHint(_ number: Int, icon: String, title: String, note: String) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.12)).frame(width: 30, height: 30)
                Icon(icon).font(.system(size: 12, weight: .medium)).foregroundColor(Theme.accent)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 11, weight: .semibold))
                Text(note).font(.system(size: 9)).foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - 正在播放

private struct NowPlayingBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: CDPlayer
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Button {
                model.showPlayerWindow()
            } label: {
                HStack(spacing: 9) {
                    ArtworkView(image: model.coverImage, size: 34, corner: 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.currentTrack?.title ?? "CD 播放")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            RoundedProgressBar(value: player.duration > 0 ? player.currentTime / player.duration : 0, height: 2)
                                .frame(width: 76)
                            Text("\(time(player.currentTime)) / \(time(player.duration))")
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundColor(Theme.tertiaryText)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .helpTip("打开 CD 播放窗口")

            HStack(spacing: 8) {
                Button { player.previous() } label: {
                    Icon("backward.fill").font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .helpTip("上一首")

                Button { player.togglePlayback() } label: {
                    Icon(player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .helpTip(player.isPlaying ? "暂停" : "播放")

                Button { player.next() } label: {
                    Icon("forward.fill").font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .helpTip("下一首")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(hovering ? Theme.card : Theme.card.opacity(0.82))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
        .onHover { hovering = $0 }
    }

    private func time(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0:00" }
        let total = Int(value.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 底部抓取栏

private struct RipFooter: View {
    @EnvironmentObject var model: AppModel

    private var canRip: Bool {
        model.disc != nil && !model.selectedTracks.isEmpty && !model.isRipping
    }

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(image: model.coverImage, size: 42, corner: 6)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.album.isEmpty ? "未命名专辑" : model.album)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(statusLine)
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 230, alignment: .leading)

            VStack(spacing: 4) {
                RoundedProgressBar(value: model.overallProgress, height: 4)
                HStack(spacing: 6) {
                    Text(model.isRipping ? "抓取中" : "抓取进度")
                        .font(.system(size: 9))
                        .foregroundColor(Theme.tertiaryText)
                    Spacer()
                    if model.overallProgress > 0 {
                        Text("\(Int((model.overallProgress * 100).rounded()))%")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(Theme.tertiaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            Menu {
                ForEach(SpeedPreset.all) { preset in
                    Button {
                        model.speedMultiple = preset.multiple
                    } label: {
                        Text(preset.label + (model.speedMultiple == preset.multiple ? "  ✓" : ""))
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Icon("speedometer").font(.system(size: 9, weight: .semibold))
                    Text(SpeedPreset.label(for: model.speedMultiple))
                        .font(.system(size: 10.5, weight: .semibold))
                    Icon("chevron.down").font(.system(size: 7, weight: .bold))
                }
                .foregroundColor(.secondary)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Capsule(style: .continuous).fill(Theme.chip))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(model.isRipping)
            .helpTip("抓取倍速")

            Button {
                if model.isRipping {
                    model.cancelRip()
                } else {
                    model.startRip()
                }
            } label: {
                HStack(spacing: 5) {
                    Icon(model.isRipping ? "stop.fill" : "arrow.down.to.line")
                        .font(.system(size: 10, weight: .bold))
                    Text(model.isRipping ? "取消" : "开始抓取")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Capsule(style: .continuous).fill(model.isRipping ? Color.secondary : Theme.accent))
                .opacity(model.isRipping || canRip ? 1 : 0.4)
            }
            .buttonStyle(.plain)
            .disabled(!model.isRipping && !canRip)
            .keyboardShortcut(.return, modifiers: [.command])
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
        .background(VisualEffectBackground(material: .headerView))
        .overlay(
            VStack(spacing: 0) {
                Rectangle().fill(Theme.divider).frame(height: 1)
                Spacer(minLength: 0)
            }
        )
    }

    private var statusLine: String {
        if model.isRipping {
            return model.statusText.isEmpty ? "正在抓取…" : model.statusText
        }
        if model.isDemo {
            return "演示模式 · 模拟音频"
        }
        if model.disc == nil {
            return "等待光盘…"
        }
        let selected = model.selectedTracks.count
        let total = model.disc?.tracks.count ?? 0
        return "已选 \(selected)/\(total) 首 · \(model.format.shortTitle) · \(model.engine.detail)"
    }
}
