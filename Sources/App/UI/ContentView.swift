import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                Rectangle().fill(Theme.divider).frame(height: 1)
                HStack(spacing: 0) {
                    SidebarView()
                        .frame(width: 286)
                    Rectangle().fill(Theme.divider).frame(width: 1)
                    mainArea
                }
            }
        }
        .frame(minWidth: 1080, minHeight: 700)
        .onChange(of: model.format) { _, _ in model.persist() }
        .onChange(of: model.speedMultiple) { _, _ in model.persist() }
        .onChange(of: model.engine) { _, _ in model.persist() }
        .onChange(of: model.makeCue) { _, _ in model.persist() }
        .onChange(of: model.makeLog) { _, _ in model.persist() }
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack(spacing: 10) {
            DiscLogo(size: 24)

            VStack(alignment: .leading, spacing: 0) {
                Text("CD 抓轨")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("v\(model.appVersion) · 双引擎 · 可调倍速")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 16)

            driveMenu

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

            Menu {
                Button("打开演示光盘") { model.loadDemo() }
                if model.isDemo {
                    Button("退出演示模式") { model.exitDemo() }
                }
                Divider()
                Button("打开输出文件夹") { model.revealOutputFolder() }
                Divider()
                Button("关于 CD 抓轨") {
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 26)
        }
        .padding(.leading, 78)
        .padding(.trailing, 14)
        .frame(height: 54)
    }

    private var driveMenu: some View {
        Menu {
            if model.drives.isEmpty {
                Button("未检测到光驱") {}.disabled(true)
            } else {
                ForEach(model.drives) { drive in
                    Button {
                        model.selectDrive(drive.index)
                    } label: {
                        Text("\(drive.displayName)  ·  \(drive.hasMedia ? "有光盘" : "无光盘")")
                    }
                }
            }
            Divider()
            Button("重新扫描") { model.refresh(force: true) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "opticaldiscdrive")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(driveLabel)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(model.drives.isEmpty ? Color.secondary : Color.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule(style: .continuous).fill(Theme.card))
            .overlay(Capsule(style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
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
            if let banner = model.banner {
                bannerView(banner)
            }

            if let disc = model.disc {
                DiscHeader(disc: disc)
                TrackPanel()
                if model.showLog {
                    LogPanel().frame(height: 164)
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

    private func bannerView(_ banner: Banner) -> some View {
        HStack(spacing: 8) {
            Image(systemName: iconName(for: banner.kind))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color(for: banner.kind))
            Text(banner.text)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                model.banner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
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
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                TextField("未命名专辑", text: $model.album)
                    .textFieldStyle(.plain)
                    .font(.system(size: 23, weight: .semibold, design: .rounded))
                    .disabled(model.isRipping)

                Spacer(minLength: 6)

                if model.isDemo {
                    Pill(text: "演示模式", icon: "sparkles", color: Theme.warn)
                    Button("连接真实光驱") { model.exitDemo() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
            }

            HStack(spacing: 9) {
                TextField("艺术家 / 乐队", text: $model.artist)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 260, alignment: .leading)
                    .disabled(model.isRipping)

                Divider().frame(height: 11)

                Pill(text: "音频 CD", icon: "opticaldisc", color: Theme.accent)
                Pill(text: "\(disc.tracks.count) 首", color: Color.secondary)
                Pill(text: disc.totalDurationText, icon: "clock", color: Color.secondary)
                Pill(text: sourceLabel, icon: "internaldrive", color: Theme.mint)
                Pill(text: model.engineBadge, icon: "speedometer", color: Theme.accent2)

                Spacer(minLength: 0)
            }
        }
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
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button {
                    model.refresh(force: true)
                } label: {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                }
                .controlSize(.large)

                Button {
                    model.loadDemo()
                } label: {
                    Label("打开演示光盘", systemImage: "sparkles")
                }
                .controlSize(.large)
            }

            Text("支持输出 AIFF / WAV / FLAC / ALAC / AAC · 全部由 macOS 原生编码器完成")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)

            Spacer(minLength: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 底部抓取栏

private struct RipFooter: View {
    @EnvironmentObject var model: AppModel

    private var canRip: Bool {
        model.disc != nil && !model.selectedTracks.isEmpty && !model.isRipping
    }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                Text("倍速")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, alignment: .leading)

                ForEach(SpeedPreset.all) { preset in
                    speedChip(preset)
                }

                Spacer(minLength: 8)

                Button {
                    if model.isRipping {
                        model.cancelRip()
                    } else {
                        model.startRip()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: model.isRipping ? "stop.fill" : "arrow.down.to.line")
                            .font(.system(size: 10, weight: .bold))
                        Text(model.isRipping ? "取消" : "开始抓取")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 15)
                    .frame(height: 29)
                    .background(
                        Capsule(style: .continuous)
                            .fill(LinearGradient(colors: model.isRipping
                                                 ? [Theme.danger, Theme.danger.opacity(0.85)]
                                                 : [Theme.accent, Theme.accent2],
                                                 startPoint: .leading, endPoint: .trailing))
                    )
                    .shadow(color: (model.isRipping ? Theme.danger : Theme.accent).opacity(0.28),
                            radius: 6, x: 0, y: 2)
                    .opacity(model.isRipping || canRip ? 1 : 0.4)
                }
                .buttonStyle(.plain)
                .disabled(!model.isRipping && !canRip)
            }

            RoundedProgressBar(value: model.overallProgress, height: 5)

            HStack(spacing: 8) {
                Text(statusLine)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if model.overallProgress > 0 {
                    Text("\(Int((model.overallProgress * 100).rounded()))%")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .cardStyle(radius: 14)
    }

    private func speedChip(_ preset: SpeedPreset) -> some View {
        let selected = model.speedMultiple == preset.multiple
        return Button {
            model.speedMultiple = preset.multiple
        } label: {
            Text(preset.label)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .frame(minWidth: 26)
                .padding(.horizontal, 7)
                .frame(height: 23)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(selected
                              ? LinearGradient(colors: [Theme.accent, Theme.accent2],
                                               startPoint: .top, endPoint: .bottom)
                              : LinearGradient(colors: [Theme.chip, Theme.chip],
                                               startPoint: .top, endPoint: .bottom))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(selected ? Color.clear : Theme.stroke, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(model.isRipping)
        .help(preset.multiple == 0 ? "不限制速度" : "约 \(preset.multiple * 176) KB/s")
    }

    private var statusLine: String {
        if model.isRipping {
            return model.statusText.isEmpty ? "正在抓取…" : model.statusText
        }
        if model.isDemo {
            return "演示模式 · 输出为模拟音频，用于体验倍速与抓取流程"
        }
        if model.disc == nil {
            return "等待光盘…"
        }
        let selected = model.selectedTracks.count
        let total = model.disc?.tracks.count ?? 0
        return "已选 \(selected)/\(total) 首 · \(model.speedDescription) · 输出 \(model.format.shortTitle)"
    }
}
