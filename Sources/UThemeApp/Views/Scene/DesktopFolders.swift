#if os(macOS)
import SwiftUI
import UThemeKit

/// Desktop folders tinted with the macOS accent utheme would set (the nearest of the eight
/// presets, in this appearance), one selected the way Finder shows it.
struct DesktopFolders: View {
    let scene: ScenePalette
    var names = ["Projects", "Wallpapers", "Screenshots"]
    var selected = 1

    var body: some View {
        let chrome = MacChrome(light: scene.isLight)
        let accent = scene.macAccentColor
        VStack(spacing: 18) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                VStack(spacing: 4) {
                    FolderIcon(tint: accent)
                        .frame(width: 64, height: 52)
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(i == selected ? Color.black.opacity(scene.isLight ? 0.1 : 0.28) : .clear))
                    Text(name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(i == selected ? Color.white : chrome.label)
                        .shadow(color: i == selected ? .clear : chrome.labelShadow, radius: 2, y: 1)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(i == selected ? Color(accent) : .clear))
                }
            }
        }
        .frame(width: 100)
    }
}

/// A macOS folder: a back with a tab, a lighter front, both from the accent.
struct FolderIcon: View {
    let tint: RGB

    var body: some View {
        let white = RGB(255, 255, 255)
        GeometryReader { geo in
            let sx = geo.size.width / 20, sy = geo.size.height / 16
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: 1 * sx, y: 3.5 * sy))
                    p.addQuadCurve(to: CGPoint(x: 2.5 * sx, y: 2 * sy), control: CGPoint(x: 1 * sx, y: 2 * sy))
                    p.addLine(to: CGPoint(x: 7.1 * sx, y: 2 * sy))
                    p.addLine(to: CGPoint(x: 8.7 * sx, y: 3.6 * sy))
                    p.addLine(to: CGPoint(x: 17.5 * sx, y: 3.6 * sy))
                    p.addQuadCurve(to: CGPoint(x: 19 * sx, y: 5.1 * sy), control: CGPoint(x: 19 * sx, y: 3.6 * sy))
                    p.addLine(to: CGPoint(x: 19 * sx, y: 13.5 * sy))
                    p.addQuadCurve(to: CGPoint(x: 17.5 * sx, y: 15 * sy), control: CGPoint(x: 19 * sx, y: 15 * sy))
                    p.addLine(to: CGPoint(x: 2.5 * sx, y: 15 * sy))
                    p.addQuadCurve(to: CGPoint(x: 1 * sx, y: 13.5 * sy), control: CGPoint(x: 1 * sx, y: 15 * sy))
                    p.closeSubpath()
                }
                .fill(Color(tint.mixed(with: white, 0.1)))
                Path { p in
                    p.addRoundedRect(in: CGRect(x: 1 * sx, y: 4.8 * sy, width: 18 * sx, height: 10.2 * sy),
                                     cornerSize: CGSize(width: 1.5 * sx, height: 1.5 * sx), style: .continuous)
                }
                .fill(LinearGradient(colors: [Color(tint.mixed(with: white, 0.45)), Color(tint.mixed(with: white, 0.28))],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.18), radius: 1, y: -0.5)
                // The light rim along the front's top edge.
                Path { p in
                    p.move(to: CGPoint(x: 1.8 * sx, y: 4.85 * sy))
                    p.addLine(to: CGPoint(x: 18.2 * sx, y: 4.85 * sy))
                }
                .stroke(Color.white.opacity(0.45), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        }
    }
}
#endif
