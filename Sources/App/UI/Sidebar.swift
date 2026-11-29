import SwiftUI
import AppKit

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    driveSection
                    metadataSection
                    outputSection
                    engineSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 16)
            }

            Spacer(minLength: 0)

            tipsCard
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            VStack(alignment: .leading, spacing: 6) {
                Divider().overlay(Theme.divider)
                if model.isDemo {
                    Text("演示模式不会访问真实光驱，抓取结果为模拟音频。")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("插入音乐 CD 后会自动识别；部分外置光驱需要几秒钟才能被系统挂载。")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Icon("lightbulb")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(Theme.warn)
                Text("小贴士")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            tipRow("1× 最安静，适合边听边抓", icon: "speaker.slash")
            tipRow("直读模式会真正调整光驱转速", icon: "speedometer")
            tipRow("无损格式更适合长期归档", icon: "archivebox")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.chip.opacity(0.45))
        )
    }

    private func tipRow(_ text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Icon(icon)
                .font(.system(size: 8.5))
                .foregroundColor(Theme.tertiaryText)
                .frame(width: 11)
            Text(text)
                .font(.system(size: 9.5))
                .foregroundColor(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 光驱

    private var driveSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("光驱", trailing: AnyView(
                Button {
                    model.refresh(force: true)
                } label: {
                    Icon("arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .helpTip("重新扫描光驱")
            ))

            if model.drives.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Icon("opticaldiscdrive")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.tertiaryText)
                        Text("未检测到光驱")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    Text("内置光驱的 Mac 已停售，可连接 USB 光驱后再刷新。")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.chip.opacity(0.6))
                )
            } else {
                ForEach(model.drives) { drive in
                    DriveCard(drive: drive,
                              selected: drive.index == model.selectedDriveIndex) {
                        model.selectDrive(drive.index)
                    }
                }
            }
        }
    }

    // MARK: 元数据

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("元数据")

            Button {
                model.lookupMetadata()
            } label: {
                HStack(spacing: 5) {
                    Icon("music.note.list")
                        .font(.system(size: 10, weight: .medium))
                    Text(model.isLookingUpMetadata ? "正在查询…" : "从 MusicBrainz 查询")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.chip.opacity(0.75))
                )
            }
            .buttonStyle(.plain)
            .disabled(model.disc == nil || model.isLookingUpMetadata)

            HStack(alignment: .top, spacing: 8) {
                if let cover = model.coverImage {
                    Image(nsImage: cover)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                Text(model.metadataStatus.isEmpty
                     ? "自动匹配专辑、艺术家、曲目名，并下载封面。"
                     : model.metadataStatus)
                    .font(.system(size: 9.5))
                    .foregroundColor(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: 输出

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader("输出")

            HStack(spacing: 6) {
                Text("格式")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                Spacer()
                Picker("", selection: $model.format) {
                    ForEach(OutputFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(model.isRipping)
            }

            Button {
                model.chooseOutputDirectory()
            } label: {
                HStack(spacing: 6) {
                    Icon("folder")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text(model.outputPathDisplay)
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 2)
                    Icon("chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundColor(Theme.tertiaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.chip.opacity(0.75))
                )
            }
            .buttonStyle(.plain)
            .helpTip("选择输出文件夹")

            VStack(alignment: .leading, spacing: 5) {
                Toggle("生成 CUE 索引", isOn: $model.makeCue)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .disabled(model.isRipping)
                Toggle("生成抓轨日志", isOn: $model.makeLog)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .disabled(model.isRipping)
            }
        }
    }

    // MARK: 引擎

    private var engineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("抓取引擎")

            Picker("", selection: $model.engine) {
                ForEach(EngineKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(model.isRipping)

            Text(model.engine.detail)
                .font(.system(size: 10))
                .foregroundColor(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 5) {
                Icon("speedometer")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.accent)
                Text(model.speedDescription)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 1)
        }
    }

    private func sectionHeader(_ title: String, trailing: AnyView? = nil) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(.secondary)
            Spacer()
            if let trailing { trailing }
        }
    }
}

// MARK: - 光驱卡片

private struct DriveCard: View {
    let drive: Drive
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? Theme.accent.opacity(0.16) : Theme.chip)
                        .frame(width: 30, height: 30)
                    Icon(drive.hasMedia ? "opticaldisc" : "opticaldiscdrive")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(selected ? Theme.accent : Color.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(drive.displayName)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .foregroundColor(.primary)
                    Text(drive.detail)
                        .font(.system(size: 9.5))
                        .lineLimit(1)
                        .foregroundColor(.secondary)
                }

                Spacer(minLength: 2)

                if selected {
                    Icon("checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.08)
                                   : (hovering ? Theme.chip.opacity(0.7) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Theme.accent.opacity(0.30) : Theme.stroke,
                                  lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
