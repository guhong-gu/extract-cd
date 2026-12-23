import SwiftUI

struct TrackPanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: CDPlayer

    private var tracks: [Track] { model.disc?.tracks ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Rectangle().fill(Theme.divider))

            if tracks.isEmpty {
                VStack(spacing: 6) {
                    Text("光盘上没有可抓取的音轨")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Text("数据 CD 或混合模式光盘的音频轨会显示在这里。")
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.tertiaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: true) {
                    VStack(spacing: 0) {
                        ForEach(tracks) { track in
                            TrackRow(track: track,
                                     selected: model.selectedTracks.contains(track.number),
                                     progress: model.trackProgress[track.number] ?? 0,
                                     state: model.trackStates[track.number] ?? .idle,
                                     locked: model.isRipping,
                                     isPlaying: player.isPlaying && player.currentTrack?.number == track.number,
                                     onToggle: { model.toggleTrack(track.number) },
                                     onPlay: { model.playTrack(track.number) },
                                     onRipOnly: { model.ripOnlyTrack(track.number) },
                                     onSelectOnly: {
                                         model.selectedTracks = [track.number]
                                     },
                                     onTitle: { model.setTitle($0, for: track.number) })
                        }
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Toggle("", isOn: Binding(
                get: { model.allAudioTracksSelected() },
                set: { model.setAllTracks(selected: $0) }))
                .toggleStyle(RedCheckboxStyle())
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
        .font(.system(size: 10.5, weight: .medium))
        .foregroundColor(.secondary)
        .padding(.trailing, 8)
        .frame(height: 28)
    }
}

// MARK: - 行

private struct TrackRow: View {
    let track: Track
    let selected: Bool
    let progress: Double
    let state: TrackRunState
    let locked: Bool
    let isPlaying: Bool

    let onToggle: () -> Void
    let onPlay: () -> Void
    let onRipOnly: () -> Void
    let onSelectOnly: () -> Void
    let onTitle: (String) -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Toggle("", isOn: Binding(get: { selected }, set: { _ in onToggle() }))
                .toggleStyle(RedCheckboxStyle())
                .labelsHidden()
                .frame(width: 24)

            ZStack(alignment: .leading) {
                if isPlaying {
                    Icon("speaker.wave.2.fill")
                        .font(.system(size: 9))
                        .foregroundColor(Theme.accent)
                } else if hovering && track.sourceURL != nil && !locked {
                    Button(action: onPlay) {
                        Icon("play.fill")
                            .font(.system(size: 9))
                            .foregroundColor(Theme.accent)
                            .frame(width: 18, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .helpTip("播放这首曲目")
                } else {
                    Text(String(format: "%02d", track.number))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.tertiaryText)
                }
            }
            .frame(width: 30, alignment: .leading)

            TextField("曲目名称", text: Binding(get: { track.title }, set: onTitle))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundColor(selected ? Color.primary : Color.secondary)
                .disabled(locked)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(track.durationText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 58, alignment: .trailing)

            TrackStatusView(state: state, progress: progress)
                .frame(width: 46)
                .helpTip(statusHelp)
        }
        .padding(.trailing, 8)
        .frame(height: 36)
        .background(background)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("播放这首", action: onPlay)
                .disabled(track.sourceURL == nil)
            Divider()
            Button("只抓这一首", action: onRipOnly)
                .disabled(locked)
            Button("只选中这一首", action: onSelectOnly)
            Button(selected ? "取消勾选" : "勾选这首", action: onToggle)
                .disabled(locked)
        }
    }

    private var background: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Theme.rowHover : Color.clear)
            if progress > 0 {
                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.accent.opacity(0.10))
                        .frame(width: geometry.size.width * min(1, max(0, progress)))
                }
            }
        }
        .padding(.horizontal, 1)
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
                    .animation(.easeOut(duration: 0.2))
            case .done:
                Icon("checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.mint)
            case .warning:
                Icon("exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.warn)
            case .failed:
                Icon("xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.danger)
            }
        }
        .frame(width: 16, height: 16)
    }
}
