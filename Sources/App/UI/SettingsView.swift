import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updates: UpdateManager

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.divider).frame(height: 1)

            VStack(alignment: .leading, spacing: 16) {
                updateSection
                Rectangle().fill(Theme.divider).frame(height: 1)
                toolsSection
                Spacer(minLength: 0)
                Text("基于 MIT 协议开源 · github.com/\(UpdateManager.repository)")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.tertiaryText)
            }
            .padding(18)
        }
        .frame(width: 500, height: 408)
        .background(Theme.windowTop)
    }

    private var header: some View {
        HStack(spacing: 10) {
            DiscLogo(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("CD 抓轨")
                    .font(.system(size: 14, weight: .semibold))
                Text("版本 \(updates.currentVersion) · 支持 macOS 10.15 及以上")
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
        VStack(alignment: .leading, spacing: 9) {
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
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Text("每天最多检查一次；发现新版本时只提示，由你决定是否下载安装。")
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

                    Button("发布页") {
                        updates.openReleasePage(info)
                    }
                }
                Spacer()
            }
            .font(.system(size: 11))

            if let info = updates.available, !info.notes.isEmpty {
                ScrollView {
                    Text(info.notes)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 96)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.chip.opacity(0.5))
                )
            }

            HStack(spacing: 5) {
                Icon("info.circle.fill")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.tertiaryText)
                Text(updates.status.isEmpty
                     ? "当前版本 \(updates.currentVersion)"
                     : updates.status)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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
                Button("关于") {
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
            }
            .font(.system(size: 11))
        }
    }
}
