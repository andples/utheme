#if os(macOS)
import SwiftUI
import UThemeKit

/// What macOS itself draws in light or dark appearance (menu bar, HUDs, desktop labels).
/// utheme only switches the appearance, so these are the system's colours, not the theme's.
struct MacChrome {
    let light: Bool

    var menuBar: Color { light ? Color(white: 0.965, opacity: 0.55) : Color(red: 0.08, green: 0.08, blue: 0.09, opacity: 0.38) }
    var menuBarText: Color { light ? Color(white: 0.11) : Color(white: 0.97) }
    var hud: Color { light ? Color(white: 0.97, opacity: 0.86) : Color(red: 0.14, green: 0.14, blue: 0.15, opacity: 0.86) }
    var hudText: Color { light ? Color(white: 0.11) : Color(white: 0.96) }
    var hudEdge: Color { light ? .black.opacity(0.12) : .white.opacity(0.16) }
    var chip: Color { light ? .black.opacity(0.07) : .white.opacity(0.12) }
    var dotOff: Color { light ? .black.opacity(0.22) : .white.opacity(0.32) }
    var label: Color { light ? Color(white: 0.11) : .white }
    var labelShadow: Color { light ? .clear : .black.opacity(0.6) }
}

/// The three window buttons, in the system's colours with their hairline rims.
struct TrafficLights: View {
    var size: CGFloat = 12
    var spacing: CGFloat = 8

    private static let fills: [(Color, Color)] = [
        (Color(red: 1, green: 0.373, blue: 0.341), Color(red: 0.886, green: 0.275, blue: 0.247)),
        (Color(red: 0.996, green: 0.737, blue: 0.180), Color(red: 0.882, green: 0.631, blue: 0.086)),
        (Color(red: 0.157, green: 0.784, blue: 0.251), Color(red: 0.078, green: 0.682, blue: 0.180)),
    ]

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Self.fills[i].0)
                    .overlay(Circle().strokeBorder(Self.fills[i].1, lineWidth: 0.5))
                    .frame(width: size, height: size)
            }
        }
    }
}

extension View {
    /// A macOS window: continuous corners, a hairline edge and the system's soft, deep
    /// shadow (deeper for the window in front).
    func macWindow(light: Bool, front: Bool = false, radius: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return clipShape(shape)
            .overlay(shape.strokeBorder(light ? Color.white.opacity(0.5) : Color.white.opacity(0.14), lineWidth: 0.5))
            .overlay(RoundedRectangle(cornerRadius: radius + 0.5, style: .continuous)
                .stroke(Color.black.opacity(light ? 0.16 : 0.55), lineWidth: 0.5).padding(-0.5))
            .shadow(color: .black.opacity(light ? (front ? 0.30 : 0.20) : (front ? 0.62 : 0.45)),
                    radius: front ? 36 : 22, y: front ? 22 : 12)
            .shadow(color: .black.opacity(light ? 0.10 : 0.25), radius: 2, y: 1)
    }
}

/// A row of coloured text runs in one font (terminal lines, status bars).
struct Runs: View {
    struct Run {
        var text: String
        var fg: RGB
        var bg: RGB?
        var bold = false
    }

    let runs: [Run]
    var font: Font

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(runs.enumerated()), id: \.offset) { _, r in
                Text(r.text).foregroundColor(Color(r.fg)).fontWeight(r.bold ? .bold : .regular)
                    .background(r.bg.map { Color($0) } ?? .clear)
            }
        }
        .font(font)
        .lineLimit(1)
        .fixedSize()
    }
}

extension Runs.Run {
    init(_ text: String, _ fg: RGB, bg: RGB? = nil, bold: Bool = false) {
        self.init(text: text, fg: fg, bg: bg, bold: bold)
    }
}

extension Color {
    /// A theme colour at an opacity.
    init(_ c: RGB, _ opacity: Double) { self = Color(c).opacity(opacity) }
}
#endif
