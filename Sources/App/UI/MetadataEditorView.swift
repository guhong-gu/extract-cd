import SwiftUI
import AppKit

struct MetadataEditorView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Icon("tag")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("编辑元数据")
                        .font(.system(size: 14, weight: .semibold))
                    Text("标签、CUE 与 FLAC 元数据会使用这里的值")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("完成") { model.showMetadataEditor = false }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 18)
            .frame(height: 54)

            Rectangle().fill(Theme.divider).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 8) {
                            if let cover = model.coverImage {
                                Image(nsImage: cover)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            } else {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Theme.chip)
                                    .frame(width: 96, height: 96)
                                    .overlay(Icon("photo").font(.system(size: 22)).foregroundColor(Theme.tertiaryText))
                            }
                            HStack(spacing: 6) {
                                Button("选择…") { model.chooseCover() }
                                if model.coverImage != nil {
                                    Button("移除") { model.coverImage = nil }
                                }
                            }
                            .font(.system(size: 10))
                        }
                        .frame(width: 100)

                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                field("专辑", $model.album)
                                field("专辑艺术家", $model.albumArtist)
                            }
                            HStack(spacing: 10) {
                                field("艺术家", $model.artist)
                                field("年份", $model.year)
                            }
                            HStack(spacing: 10) {
                                field("流派", $model.genre)
                                field("碟片编号", $model.discNumber)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        field("作曲家", $model.composer)
                        field("指挥", $model.conductor)
                    }
                    HStack(spacing: 10) {
                        field("演奏者", $model.performer)
                        field("唱片公司", $model.label)
                    }
                    HStack(spacing: 10) {
                        field("版权", $model.copyright)
                        field("ISRC", $model.isrc)
                    }
                    HStack(spacing: 10) {
                        field("UPC / EAN", $model.upc)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("MusicBrainz")
                                .font(.system(size: 9.5))
                                .foregroundColor(.secondary)
                            Button {
                                model.lookupMetadata()
                            } label: {
                                HStack(spacing: 5) {
                                    Icon("music.note")
                                    Text(model.isLookingUpMetadata ? "查询中…" : "查询并填入")
                                }
                                .font(.system(size: 11))
                            }
                            .disabled(model.disc == nil || model.isLookingUpMetadata)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("歌词")
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary)
                        TextEditor(text: $model.lyrics)
                            .font(.system(size: 11))
                            .frame(height: 86)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.chip))
                    }

                    if !model.metadataStatus.isEmpty {
                        Text(model.metadataStatus)
                            .font(.system(size: 9.5))
                            .foregroundColor(Theme.tertiaryText)
                    }
                }
                .padding(18)
            }

            Rectangle().fill(Theme.divider).frame(height: 1)
            HStack {
                Text("提示：FLAC / AIFF / WAV 可写标签；CUE 与日志会包含全部字段。")
                    .font(.system(size: 9))
                    .foregroundColor(Theme.tertiaryText)
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 34)
        }
        .frame(width: 560, height: 560)
        .background(Theme.windowTop)
    }

    private func field(_ title: String, _ binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundColor(.secondary)
            TextField("", text: binding)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.chip))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
