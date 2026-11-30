import SwiftUI
import AppKit

// MARK: - 设计变量

enum Theme {
    static let accent  = Color(red: 0.980, green: 0.176, blue: 0.282)
    static let accent2 = Color(red: 0.760, green: 0.075, blue: 0.180)
    static let mint    = Color(red: 0.18, green: 0.61, blue: 0.52)
    static let warn    = Color(red: 0.92, green: 0.55, blue: 0.13)
    static let danger  = Color(red: 0.86, green: 0.24, blue: 0.27)
    static let graphite = Color(red: 0.16, green: 0.18, blue: 0.21)
    static let silverLight = Color(red: 0.96, green: 0.965, blue: 0.972)
    static let silverDark = Color(red: 0.71, green: 0.725, blue: 0.752)

    static var windowTop: Color {
        dynamic(light: NSColor(calibratedRed: 0.972, green: 0.973, blue: 0.976, alpha: 1),
                dark:  NSColor(calibratedRed: 0.098, green: 0.102, blue: 0.110, alpha: 1))
    }

    static var windowBottom: Color {
        dynamic(light: NSColor(calibratedRed: 0.930, green: 0.933, blue: 0.940, alpha: 1),
                dark:  NSColor(calibratedRed: 0.066, green: 0.069, blue: 0.074, alpha: 1))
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

    static var rowHover: Color {
        dynamic(light: NSColor.black.withAlphaComponent(0.045),
                dark: NSColor.white.withAlphaComponent(0.055))
    }

    static var rowSelected: Color {
        accent.opacity(0.10)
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
                .fill(LinearGradient(colors: [Theme.silverLight, Theme.silverDark],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .strokeBorder(Color.black.opacity(0.10), lineWidth: max(0.6, size * 0.02))
            Circle()
                .strokeBorder(Color.black.opacity(0.06), lineWidth: max(0.5, size * 0.016))
                .padding(size * 0.20)
            Circle()
                .fill(Theme.graphite)
                .frame(width: size * 0.30, height: size * 0.30)
            Circle()
                .strokeBorder(Theme.accent.opacity(0.85), lineWidth: max(1, size * 0.05))
                .frame(width: size * 0.34, height: size * 0.34)
                .padding(size * 0.0)
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.18), radius: size * 0.14, x: 0, y: size * 0.05)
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
                    .fill(Theme.accent)
                    .frame(width: max(0, min(1, value)) * geometry.size.width)
            }
        }
        .frame(height: height)
        .animation(animated ? .easeOut(duration: 0.25) : nil)
    }
}


// MARK: - Apple Music 风格组件

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
    }
}

struct ArtworkView: View {
    var image: NSImage?
    var size: CGFloat
    var corner: CGFloat = 10

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Theme.graphite, Theme.accent2],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle()
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                    .frame(width: size * 0.62, height: size * 0.62)
                Circle()
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    .frame(width: size * 0.44, height: size * 0.44)
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: size * 0.16, height: size * 0.16)
                Icon("opticaldisc")
                    .font(.system(size: size * 0.20, weight: .light))
                    .foregroundColor(Color.white.opacity(0.55))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.28), radius: size * 0.06, x: 0, y: size * 0.03)
    }
}


struct RedCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(configuration.isOn ? Theme.accent : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(configuration.isOn ? Color.clear : Theme.stroke, lineWidth: 1)
                    )
                    .overlay(
                        Icon("checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.white)
                            .opacity(configuration.isOn ? 1 : 0)
                    )
                    .frame(width: 14, height: 14)
                configuration.label
            }
        }
        .buttonStyle(.plain)
    }
}
