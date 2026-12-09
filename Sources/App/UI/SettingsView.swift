import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updates: UpdateManager

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.divider).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    updateSection
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    audioSection
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    qualitySection
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    ripSection
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    toolsSection
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    tipsSection
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    aboutSection
                }
                .padding(18)
            }
        }
        .frame(width: 500, height: 640)
        .background(Theme.windowTop)
    }

    private var header: some View {
        HStack(spacing: 10) {
            DiscLogo(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Extract CD")
                    .font(.system(size: 14, weight: .semibold))
                Text("版本 \(updates.currentVersion) · Apple Silicon 版")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            Spacer()
            IconButton(systemName: "xmark", help: "关闭") {
                model.showSettings = false
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 58)
    }

    private var updateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("更新")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("更新源：github.com/\(UpdateManager.repository)")
                    .font(.system(size: 9.5))
                    .foregroundColor(Theme.tertiaryText)
            }

            Toggle("自动检查更新", isOn: $updates.autoCheck)
                .toggleStyle(RedCheckboxStyle())
                .font(.system(size: 11.5))

            Text("每天最多检查一次；发现新版本只提示，由你决定是否安装。")
                .font(.system(size: 9.5))
                .foregroundColor(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(updates.isChecking ? "检查中…" : "检查更新") {
                    updates.check(manual: true)
                }
                .disabled(updates.isChecking)

                if let info = updates.available {
                    Button(updates.isInstalling ? "安装中…" : "下载并安装 \(info.version)") {
                        updates.install(info)
                    }
                    .disabled(updates.isInstalling)
                    Button("发布页") { updates.openReleasePage(info) }
                }
                Spacer()
            }
            .font(.system(size: 11))

            if updates.isInstalling {
                HStack(spacing: 8) {
                    RoundedProgressBar(value: updates.downloadProgress, height: 5)
                    Text("\(Int((updates.downloadProgress * 100).rounded()))%")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            HStack(spacing: 5) {
                Icon("info.circle.fill")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.tertiaryText)
                Text(statusText)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let info = updates.available, !info.notes.isEmpty {
                ScrollView {
                    Text(info.notes)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 86)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.chip.opacity(0.5))
                )
            }
        }
    }

    private var statusText: String {
        if updates.isInstalling { return updates.status }
        return updates.status.isEmpty ? "当前版本 \(updates.currentVersion)" : updates.status
    }

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("工具")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
            HStack(spacing: 8) {
                Button("打开输出文件夹") { model.revealOutputFolder() }
                Button("打开演示光盘") {
                    model.loadDemo()
                    model.showSettings = false
                }
                Button("硬件诊断") {
                    model.runHardwareDiagnostics()
                    model.showSettings = false
                }
                Button("关于") { NSApp.orderFrontStandardAboutPanel(nil) }
            }
            .font(.system(size: 11))
        }
    }

    private var ripSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("抓取")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)

            HStack(spacing: 8) {
                Text("文件名")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(width: 52, alignment: .leading)
                TextField("%n - %t", text: $model.fileNamePattern)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.chip))
                    .frame(width: 260)
            }
            Text("%n 曲号 · %N 序号 · %t 标题 · %a 艺术家 · %A 专辑")
                .font(.system(size: 9))
                .foregroundColor(Theme.tertiaryText)

            HStack(spacing: 8) {
                Text("读取偏移")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(width: 52, alignment: .leading)
                TextField("0", value: $model.readOffset, formatter: Self.integerFormatter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.chip))
                    .frame(width: 70)
                Text("采样；0 表示不校正（常见 +6 / +667 / +102）")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.tertiaryText)
            }
        }
    }

    private static let integerFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = -9999
        formatter.maximum = 9999
        return formatter
    }()

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("音频")

            settingRow("采样率") {
                Picker("", selection: $model.audio.sampleRate) {
                    ForEach(SampleRateOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }
            settingRow("位深") {
                Picker("", selection: $model.audio.bitDepth) {
                    ForEach(BitDepthOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
            }
            settingRow("声道") {
                Picker("", selection: $model.audio.channels) {
                    ForEach(ChannelOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }
            if model.format == .flac {
                settingRow("压缩等级") {
                    Picker("", selection: $model.audio.flacCompression) {
                        ForEach(FLACCompression.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }
            }
            if model.format == .aac {
                settingRow("AAC 码率") {
                    Picker("", selection: $model.audio.aacBitrate) {
                        ForEach([128, 192, 256, 320], id: \.self) { rate in
                            Text("\(rate) kbps").tag(rate)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }
            }

            toggleRow("峰值归一化", $model.audio.normalize)
            toggleRow("保留原始 WAV", $model.audio.keepRawWAV)
            toggleRow("抓轨时播放 CD（建议 1×）", $model.playWhileRipping)
            if model.playWhileRipping {
                settingRow("播放音量") {
                    Slider(value: $model.playbackVolume, in: 0...1)
                        .frame(width: 150)
                    Text("\(Int((model.playbackVolume * 100).rounded()))%")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
            toggleRow("写入标签（FLAC/AIFF/WAV）", $model.writeTags)
            toggleRow("嵌入专辑封面", $model.embedCover)
        }
    }

    private var qualitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("质量与目录")
            settingRow("质量模式") {
                Picker("", selection: $model.qualityMode) {
                    ForEach(RipQualityMode.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }
            if model.qualityMode == .secure {
                settingRow("校验读取遍数") {
                    Picker("", selection: $model.securePasses) {
                        ForEach([2, 3, 4], id: \.self) { count in
                            Text("\(count) 遍").tag(count)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 90)
                }
                toggleRow("严格模式（校验失败中止该轨）", $model.secureStrict)
                Text("第一遍作为基准，后续整轨复读；不一致的块会逐块、逐扇区重读。严格模式下无法取得一致读取的曲目不会写出。")
                    .font(.system(size: 9.5))
                    .foregroundColor(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            settingRow("目录结构") {
                Picker("", selection: $model.outputLayout) {
                    ForEach(OutputLayout.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }
            settingRow("同名文件") {
                Picker("", selection: $model.existingPolicy) {
                    ForEach(ExistingFilePolicy.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.secondary)
    }

    private func settingRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .frame(width: 64, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func toggleRow(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(title, isOn: binding)
            .toggleStyle(RedCheckboxStyle())
            .font(.system(size: 10.5))
    }

    private var tipsSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("提示")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
            tipLine("1× 最安静，适合边听边抓；16× 通常几分钟就能抓完一张 CD。")
            tipLine("直读模式会真正调整光驱转速，光驱拒绝时自动改为传输限速。")
            tipLine("无损格式适合归档，AAC 适合随身听；可同时生成 CUE 与抓轨日志。")
        }
    }

    private func tipLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Icon("info.circle.fill")
                .font(.system(size: 8))
                .foregroundColor(Theme.tertiaryText)
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 9.5))
                .foregroundColor(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var aboutSection: some View {
        HStack(spacing: 6) {
            Icon("archivebox")
                .font(.system(size: 9))
                .foregroundColor(Theme.tertiaryText)
            Text("基于 MIT 协议开源 · Intel 版为 AppKit 兼容版（macOS 10.11+）")
                .font(.system(size: 9.5))
                .foregroundColor(Theme.tertiaryText)
            Spacer()
            Button("GitHub") {
                if let url = URL(string: "https://github.com/\(UpdateManager.repository)") {
                    NSWorkspace.shared.open(url)
                }
            }
            .font(.system(size: 10))
        }
    }
}
