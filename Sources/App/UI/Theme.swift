import SwiftUI
import AppKit

// MARK: - 设计变量

enum Theme {
    static let accent  = Color(red: 0.35, green: 0.32, blue: 0.94)
    static let accent2 = Color(red: 0.58, green: 0.28, blue: 0.93)
    static let mint    = Color(red: 0.15, green: 0.69, blue: 0.58)
    static let warn    = Color(red: 0.95, green: 0.60, blue: 0.16)
    static let danger  = Color(red: 0.91, green: 0.29, blue: 0.33)

    static var windowTop: Color {
        dynamic(light: NSColor(calibratedRed: 0.973, green: 0.976, blue: 0.993, alpha: 1),
                dark:  NSColor(calibratedRed: 0.094, green: 0.098, blue: 0.118, alpha: 1))
    }

    static var windowBottom: Color {
        dynamic(light: NSColor(calibratedRed: 0.929, green: 0.937, blue: 0.965, alpha: 1),
                dark:  NSColor(calibratedRed: 0.067, green: 0.071, blue: 0.086, alpha: 1))
    }

    static var card: Color {
        dynamic(light: NSColor.white.withAlphaComponent(0.76),
                dark:  NSColor.white.withAlphaComponent(0.05))
    }

    static var cardSolid: Color {
        dynamic(light: NSColor.white.withAlphaComponent(0.92),
                dark:  NSColor(calibratedWhite: 0.135, alpha: 1))
    }

    static var sidebar: Color {
        dynamic(light: NSColor.white.withAlphaComponent(0.42),
                dark:  NSColor.white.withAlphaComponent(0.022))
    }

    static var chip: Color {
        dynamic(light: NSColor.black.withAlphaComponent(0.055),
                dark:  NSColor.white.withAlphaComponent(0.075))
    }

    static var stroke: Color {
        dynamic(light: NSColor.black.withAlphaComponent(0.075),
                dark:  NSColor.white.withAlphaComponent(0.09))
    }

    static var divider: Color {
        dynamic(light: NSColor.black.withAlphaComponent(0.06),
                dark:  NSColor.white.withAlphaComponent(0.07))
    }

    static var tertiaryText: Color {
        dynamic(light: NSColor.tertiaryLabelColor, dark: NSColor.tertiaryLabelColor)
    }

    static var background: LinearGradient {
        LinearGradient(colors: [windowTop, windowBottom], startPoint: .top, endPoint: .bottom)
    }

    /// macOS 12+ 使用真正的动态颜色；更老的系统在切换外观后由 AppModel 触发重绘
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        if #available(macOS 12.0, *) {
            return Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return isDark ? dark : light
            })
        }
        return fixed(isDark ? dark : light)
    }

    static var isDark: Bool {
        let appearance = NSApplication.shared.effectiveAppearance
        return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    static func fixed(_ color: NSColor) -> Color {
        guard let rgb = color.usingColorSpace(.sRGB) else { return .gray }
        return Color(.sRGB,
                     red: Double(rgb.redComponent),
                     green: Double(rgb.greenComponent),
                     blue: Double(rgb.blueComponent),
                     opacity: Double(rgb.alphaComponent))
    }
}

// MARK: - 卡片

private struct CardStyle: ViewModifier {
    var radius: CGFloat
    var solid: Bool

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(solid ? Theme.cardSolid : Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
    }
}

extension View {
    func cardStyle(radius: CGFloat = 12, solid: Bool = false) -> some View {
        modifier(CardStyle(radius: radius, solid: solid))
    }
}

// MARK: - 光盘图标

struct DiscLogo: View {
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Theme.accent, Theme.accent2],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .strokeBorder(Color.white.opacity(0.35), lineWidth: max(1, size * 0.045))
                .padding(size * 0.17)
            Circle()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: max(1, size * 0.03))
                .padding(size * 0.27)
            Circle()
                .fill(Color.white.opacity(0.92))
                .frame(width: size * 0.19, height: size * 0.19)
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.accent.opacity(0.35), radius: size * 0.22, x: 0, y: size * 0.08)
    }
}

// MARK: - 胶囊标签

struct Pill: View {
    let text: String
    var icon: String? = nil
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Icon(icon).font(.system(size: 9, weight: .bold))
            }
            Text(text).font(.system(size: 10.5, weight: .medium))
        }
        .foregroundColor(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous).fill(color.opacity(0.11))
        )
        .overlay(Capsule(style: .continuous).strokeBorder(color.opacity(0.16), lineWidth: 1))
    }
}

// MARK: - 圆形图标按钮

struct IconButton: View {
    let systemName: String
    var help: String = ""
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Icon(systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(hovering ? Color.primary : Color.secondary)
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hovering ? Theme.chip : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .helpTip(help)
    }
}

// MARK: - 进度条

struct RoundedProgressBar: View {
    var value: Double
    var height: CGFloat = 6
    var animated: Bool = true

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.chip)
                Capsule()
                    .fill(LinearGradient(colors: [Theme.accent, Theme.accent2],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, min(1, value)) * geometry.size.width)
            }
        }
        .frame(height: height)
        .animation(animated ? .easeOut(duration: 0.25) : nil)
    }
}
