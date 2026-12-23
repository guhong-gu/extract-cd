import SwiftUI
import AppKit

struct CDPlayerView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: CDPlayer

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    ArtworkView(image: model.coverImage, size: 92, corner: 10)
                    SpinningVinyl(playing: player.isPlaying)
                        .frame(width: 30, height: 30)
                        .offset(x: 8, y: 8)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.album.isEmpty ? (player.discTitle.isEmpty ? "音频 CD" : player.discTitle) : model.album)
                        .font(.system(size: 19, weight: .semibold))
                        .lineLimit(2)
                    if !model.artist.isEmpty {
                        Text(model.artist)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Text(player.statusText)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                    if let error = player.errorMessage {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.accent)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(18)

            Rectangle().fill(Theme.divider).frame(height: 1)

            if player.tracks.isEmpty {
                VStack(spacing: 8) {
                    Icon("opticaldisc").font(.system(size: 26)).foregroundColor(Theme.tertiaryText)
                    Text("没有可播放的音轨").font(.system(size: 12)).foregroundColor(.secondary)
                    Text("插入音乐 CD，等待 Finder 挂载后即可播放。")
                        .font(.system(size: 10)).foregroundColor(Theme.tertiaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(player.tracks.enumerated()), id: \.element.id) { index, track in
                                trackRow(index: index, track: track).id(index)
                                if index < player.tracks.count - 1 {
                                    Rectangle().fill(Theme.divider).frame(height: 1)
                                        .padding(.leading, 38)
                                }
                            }
                        }
                    }
                    .onChange(of: player.currentIndex) { newValue in
                        if let newValue {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                proxy.scrollTo(newValue, anchor: .center)
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }

            Rectangle().fill(Theme.divider).frame(height: 1)
            controls
        }
        .frame(minWidth: 520, minHeight: 620)
        .background(Theme.background)
    }

    private func trackRow(index: Int, track: Track) -> some View {
        let isCurrent = player.currentIndex == index
        let playable = track.sourceURL != nil
        return Button {
            player.play(index: index)
        } label: {
            HStack(spacing: 9) {
                Text(String(format: "%02d", track.number))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(isCurrent ? Theme.accent : Theme.tertiaryText)
                    .frame(width: 24, alignment: .trailing)

                if isCurrent {
                    Icon(player.isPlaying ? "speaker.wave.2.fill" : "speaker.wave.2")
                        .font(.system(size: 9))
                        .foregroundColor(Theme.accent)
                        .frame(width: 14)
                } else {
                    Icon("play.fill")
                        .font(.system(size: 8))
                        .foregroundColor(playable ? Theme.tertiaryText : Theme.tertiaryText.opacity(0.35))
                        .frame(width: 14)
                }

                Text(track.title)
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                    .foregroundColor(playable ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 10)
                Text(track.durationText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.tertiaryText)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .contentShape(Rectangle())
            .background(isCurrent ? Theme.accent.opacity(0.07) : Color.clear)
        }
        .buttonStyle(.plain)
        .disabled(!playable)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(timeText(player.currentTime))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(Theme.tertiaryText)
                    .frame(width: 38, alignment: .trailing)
                Slider(value: Binding(
                    get: { player.duration > 0 ? player.currentTime / player.duration : 0 },
                    set: { player.seek(to: $0) }
                ), in: 0...1)
                .disabled(player.duration <= 0)
                .accentColor(Theme.accent)
                Text(timeText(player.duration))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(Theme.tertiaryText)
                    .frame(width: 38, alignment: .leading)
            }

            HStack(spacing: 16) {
                Button { player.previous() } label: {
                    Icon("backward.fill").font(.system(size: 12))
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
                .buttonStyle(.plain)
                .disabled(!player.canPlay)
                .helpTip("上一首（⌘←）")

                Button { player.togglePlayback() } label: {
                    Icon(player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .disabled(!player.canPlay)
                .keyboardShortcut(.space, modifiers: [])
                .helpTip(player.isPlaying ? "暂停（空格）" : "播放（空格）")

                Button { player.next() } label: {
                    Icon("forward.fill").font(.system(size: 12))
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
                .buttonStyle(.plain)
                .disabled(!player.canPlay)
                .helpTip("下一首（⌘→）")
            }

            HStack(spacing: 6) {
                Icon("speaker.fill").font(.system(size: 9)).foregroundColor(Theme.tertiaryText)
                Slider(value: $player.volume, in: 0...1).frame(width: 120).accentColor(Theme.accent)
                Icon("speaker.wave.3.fill").font(.system(size: 9)).foregroundColor(Theme.tertiaryText)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func timeText(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "0:00" }
        let total = Int(value.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// 播放时缓慢旋转的小黑胶徽章
private struct SpinningVinyl: View {
    let playing: Bool
    @State private var angle: Double = 0

    var body: some View {
        ZStack {
            Circle().fill(Theme.graphite)
            Circle().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.8)
            Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8).padding(5)
            Circle().fill(Theme.accent).frame(width: 9, height: 9)
            Circle().fill(Color.white).frame(width: 2.5, height: 2.5)
        }
        .rotationEffect(.degrees(angle))
        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
        .onAppear {
            guard playing else { return }
            withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) {
                angle = 360
            }
        }
        .onChange(of: playing) { value in
            if value {
                withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) {
                    angle += 360
                }
            } else {
                withAnimation(.easeOut(duration: 0.4)) { angle += 24 }
            }
        }
    }
}
