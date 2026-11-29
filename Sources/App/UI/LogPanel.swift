import SwiftUI

struct LogPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Icon("terminal")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Text("抓取日志")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Text("\(model.logs.count)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(Theme.tertiaryText)
                Spacer()
                IconButton(systemName: "trash", help: "清空日志") {
                    model.logs.removeAll()
                }
                IconButton(systemName: "xmark", help: "隐藏日志") {
                    model.showLog = false
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)

            Rectangle().fill(Theme.divider).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.logs) { entry in
                            HStack(alignment: .top, spacing: 7) {
                                Text(Fmt.clock(entry.time))
                                    .foregroundColor(Theme.tertiaryText)
                                Text(entry.text)
                                    .foregroundColor(color(for: entry.level))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.system(size: 10, design: .monospaced))
                            .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                }
                .onChange(of: model.logs.count) { _ in
                    guard let last = model.logs.last else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
                .selectableText()
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.cardSolid)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
    }

    private func color(for level: LogEntry.Level) -> Color {
        switch level {
        case .info:    return Color.secondary
        case .success: return Theme.mint
        case .warning: return Theme.warn
        case .error:   return Theme.danger
        }
    }
}
