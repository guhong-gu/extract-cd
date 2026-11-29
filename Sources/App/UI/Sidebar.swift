import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    driveSection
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
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("插入音乐 CD 后会自动识别；部分外置光驱需要几秒钟才能被系统挂载。")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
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
                Image(systemName: "lightbulb")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Theme.warn)
                Text("小贴士")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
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
            Image(systemName: icon)
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
                .frame(width: 11)
            Text(text)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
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
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("重新扫描光驱")
            ))

            if model.drives.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "opticaldiscdrive")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                        Text("未检测到光驱")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Text("内置光驱的 Mac 已停售，可连接 USB 光驱后再刷新。")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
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

    // MARK: 输出

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader("输出")

            HStack(spacing: 6) {
                Text("格式")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(OutputFormat.allCases) { format in
                        Button {
                            model.format = format
                        } label: {
                            if format == model.format {
                                Label(format.title, systemImage: "checkmark")
                            } else {
                                Text(format.title)
                            }
                        }
                    }
                } label: {
                    Text("\(model.format.title) ▾")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.isRipping)
            }

            Button {
                model.chooseOutputDirectory()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(model.outputPathDisplay)
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.chip.opacity(0.75))
                )
            }
            .buttonStyle(.plain)
            .help("选择输出文件夹")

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

            Menu {
                ForEach(EngineKind.allCases) { kind in
                    Button {
                        model.engine = kind
                    } label: {
                        if kind == model.engine {
                            Label(kind.title, systemImage: "checkmark")
                        } else {
                            Text(kind.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("\(model.engine.title) ▾")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .disabled(model.isRipping)

            Text(model.engine.detail)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 5) {
                Image(systemName: "speedometer")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.accent)
                Text(model.speedDescription)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 1)
        }
    }

    private func sectionHeader(_ title: String, trailing: AnyView? = nil) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(nil)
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
                    Image(systemName: drive.hasMedia ? "opticaldisc" : "opticaldiscdrive")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(selected ? Theme.accent : Color.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(drive.displayName)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    Text(drive.detail)
                        .font(.system(size: 9.5))
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 2)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.accent)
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
