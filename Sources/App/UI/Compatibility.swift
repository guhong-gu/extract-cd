import SwiftUI
import AppKit
import Combine

// MARK: - 兼容层
//
// 目标：同一份代码可以运行在 macOS 10.15 Catalina 到最新的 macOS。
// 新系统上的 API（SF Symbols、Menu、LazyVStack、onChange 等）不能直接使用，
// 这里做最小的向下兼容封装，UI 层统一只调用这些封装。

/// macOS 11 才有 SF Symbols；Catalina 用文本字形兜底
struct Icon: View {
    let name: String

    init(_ name: String) {
        self.name = name
    }

    var body: some View {
        if #available(macOS 11.0, *) {
            Image(systemName: name)
        } else {
            Text(Self.glyph(for: name))
        }
    }

    static func glyph(for name: String) -> String {
        let map: [String: String] = [
            "arrow.clockwise": "↻",
            "arrow.down.to.line": "⤓",
            "arrow.down.circle.fill": "⤓",
            "checkmark": "✓",
            "checkmark.circle": "○",
            "checkmark.circle.fill": "✓",
            "chevron.down": "⌄",
            "chevron.right": "›",
            "chevron.up.chevron.down": "⌃⌄",
            "clock": "◷",
            "eject": "⏏︎",
            "ellipsis.circle": "⋯",
            "exclamationmark.octagon.fill": "⊘",
            "exclamationmark.triangle.fill": "⚠︎",
            "folder": "▤",
            "gearshape": "⚙︎",
            "info.circle.fill": "ⓘ",
            "internaldrive": "▣",
            "lightbulb": "☀︎",
            "music.note": "♪",
            "music.note.list": "♪",
            "opticaldisc": "◉",
            "opticaldiscdrive": "▤",
            "archivebox": "▥",
            "speaker.slash": "∅",
            "speedometer": "⏲︎",
            "sparkles": "✦",
            "stop.fill": "■",
            "terminal": "≡",
            "terminal.fill": "≡",
            "trash": "⌫",
            "xmark": "✕",
            "xmark.circle": "✕",
            "xmark.circle.fill": "✕",
            "play.fill": "▶",
            "arrow.up.right": "↗",
            "square.and.arrow.up": "↗"
        ]
        return map[name] ?? "•"
    }
}

extension View {
    /// `.help` 需要 macOS 11；旧系统上静默忽略
    @ViewBuilder
    func helpTip(_ text: String) -> some View {
        if #available(macOS 11.0, *) {
            self.help(text)
        } else {
            self
        }
    }

    /// 文本可选中需要 macOS 12；旧系统上保持普通文本
    @ViewBuilder
    func selectableText() -> some View {
        if #available(macOS 12.0, *) {
            self.textSelection(.enabled)
        } else {
            self
        }
    }

    /// `.onChange(of:perform:)` 需要 macOS 11；旧系统用 Combine 兜底
    @ViewBuilder
    func onChangeCompat<Value: Equatable>(of value: Value,
                                          perform action: @escaping (Value) -> Void) -> some View {
        if #available(macOS 11.0, *) {
            self.onChange(of: value) { newValue in action(newValue) }
        } else {
            self.onReceive(Just(value)) { newValue in action(newValue) }
        }
    }
}
