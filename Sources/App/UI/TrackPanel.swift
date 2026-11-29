import SwiftUI

struct TrackPanel: View {
    @EnvironmentObject var model: AppModel

    private var tracks: [Track] { model.disc?.tracks ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.divider)

            if tracks.isEmpty {
                VStack(spacing: 6) {
                    Text("光盘上没有可抓取的音轨")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("数据 CD 或混合模式光盘的音频轨会显示在这里。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(tracks) { track in
                            TrackRow(track: track,
                                     selected: model.selectedTracks.contains(track.number),
                                     progress: model.trackProgress[track.number] ?? 0,
                                     state: model.trackStates[track.number] ?? .idle,
                                     locked: model.isRipping,
                                     onToggle: { model.toggleTrack(track.number) },
                                     onTitle: { model.setTitle($0, for: track.number) })
                            if track.id != tracks.last?.id {
                                Divider().overlay(Theme.divider.opacity(0.7))
                            }
                        }
                    }
                }
            }
        }
        .cardStyle(radius: 12, solid: true)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Toggle("", isOn: Binding(
                get: { model.allAudioTracksSelected() },
                set: { model.setAllTracks(selected: $0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .frame(width: 26)

            Text("#")
                .frame(width: 30, alignment: .leading)
            Text("曲目")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("时长")
                .frame(width: 58, alignment: .trailing)
            Text("状态")
                .frame(width: 46, alignment: .center)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.trailing, 8)
        .frame(height: 30)
        .background(Theme.chip.opacity(0.32))
    }
}

// MARK: - 行

private struct TrackRow: View {
    let track: Track
    let selected: Bool
    let progress: Double
    let state: TrackRunState
    let locked: Bool

    let onToggle: () -> Void
    let onTitle: (String) -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Toggle("", isOn: Binding(get: { selected }, set: { _ in onToggle() }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .frame(width: 26)

            Text(String(format: "%02d", track.number))
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 30, alignment: .leading)

            TextField("曲目名称", text: Binding(get: { track.title }, set: onTitle))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .disabled(locked)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(track.durationText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)

            TrackStatusView(state: state, progress: progress)
                .frame(width: 46)
                .help(statusHelp)
        }
        .padding(.trailing, 8)
        .frame(height: 34)
        .background(background)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var background: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                if hovering && !locked {
                    Rectangle().fill(Theme.chip.opacity(0.28))
                }
                if progress > 0 {
                    Rectangle()
                        .fill(Theme.accent.opacity(0.11))
                        .frame(width: geometry.size.width * min(1, max(0, progress)))
                }
            }
        }
    }

    private var statusHelp: String {
        switch state {
        case .idle:              return "等待抓取"
        case .working:           return "正在抓取 \(Int(progress * 100))%"
        case .done(let sha):     return "已保存 · PCM SHA1 \(sha.prefix(12))…"
        case .warning(let note): return "已保存，但出现过读取问题：\(note)"
        case .failed(let note):  return "失败：\(note)"
        }
    }
}

// MARK: - 状态指示

struct TrackStatusView: View {
    let state: TrackRunState
    let progress: Double

    var body: some View {
        ZStack {
            switch state {
            case .idle:
                Circle()
                    .strokeBorder(Theme.stroke, lineWidth: 1)
                    .frame(width: 8, height: 8)
            case .working:
                Circle()
                    .stroke(Theme.chip, lineWidth: 2.5)
                    .frame(width: 13, height: 13)
                Circle()
                    .trim(from: 0, to: max(0.03, min(1, progress)))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 13, height: 13)
                    .animation(.easeOut(duration: 0.2), value: progress)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.mint)
            case .warning:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warn)
            case .failed:
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
            }
        }
        .frame(width: 16, height: 16)
    }
}
