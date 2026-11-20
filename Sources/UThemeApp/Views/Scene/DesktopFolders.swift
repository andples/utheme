#if os(macOS)
import SwiftUI
import UThemeKit

/// Desktop folders tinted with the macOS accent utheme would set (the nearest of the eight
/// presets, in this appearance), one selected the way Finder shows it: the icon on a grey
/// rounded highlight, a gap, then the name below on an accent pill. Every item is a fixed
/// cell (icon box, gap, a label area two lines tall), so a label can never ride up over its
/// icon, whatever the scene's size or scale; long names wrap to two lines, then truncate in
/// the middle like Finder.
struct DesktopFolders: View {
    let scene: ScenePalette
    var names = ["Projects", "Wallpapers", "Screenshots"]
    var selected = 1

    static let iconSize = CGSize(width: 64, height: 52)
    /// The highlight around the selected icon.
    static let iconInset: CGFloat = 4
    static let labelGap: CGFloat = 4
    static let labelFont: CGFloat = 12
    /// Two lines of 12-pt text plus the pill's padding.
    static let labelHeight: CGFloat = 34
    static let labelMaxWidth: CGFloat = 92
    static let itemSpacing: CGFloat = 12

    var body: some View {
        let chrome = MacChrome(light: scene.isLight)
        let accent = scene.macAccentColor
        let iconBox = CGSize(width: Self.iconSize.width + Self.iconInset * 2, height: Self.iconSize.height + Self.iconInset * 2)
        VStack(spacing: Self.itemSpacing) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                let isSelected = i == selected
                VStack(spacing: Self.labelGap) {
                    FolderIcon(tint: accent)
                        .frame(width: Self.iconSize.width, height: Self.iconSize.height)
                        .frame(width: iconBox.width, height: iconBox.height)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? Color.black.opacity(scene.isLight ? 0.1 : 0.28) : .clear))
                    Text(name)
                        .font(.system(size: Self.labelFont, weight: .medium))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(isSelected ? Color.white : chrome.label)
                        .shadow(color: isSelected ? .clear : chrome.labelShadow, radius: 2, y: 1)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? Color(accent) : .clear))
                        .frame(maxWidth: Self.labelMaxWidth)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: SceneLayout.folderColumnWidth, height: Self.labelHeight, alignment: .top)
                }
                .frame(width: SceneLayout.folderColumnWidth, height: iconBox.height + Self.labelGap + Self.labelHeight, alignment: .top)
            }
        }
        .frame(width: SceneLayout.folderColumnWidth, alignment: .top)
        .fixedSize()
    }
}

/// A macOS folder: a back with a tab, a lighter front, both from the accent. Drawn with
/// shapes, which always fill the frame they're laid out in (an earlier GeometryReader
/// version could draw taller than its frame in a live window and run over its label).
struct FolderIcon: View {
    let tint: RGB

    var body: some View {
        let white = RGB(255, 255, 255)
        ZStack {
            FolderShape(part: .back).fill(Color(tint.mixed(with: white, 0.1)))
            // The front's soft edge on the back, drawn as its own blurred shape: a .shadow on
            // the gradient-filled front draws that front too big and too low in a live window
            // (fine in ImageRenderer), which is what ran the folder over its label.
            FolderShape(part: .front).fill(Color.black.opacity(0.18)).blur(radius: 1).offset(y: -0.5)
            FolderShape(part: .front)
                .fill(LinearGradient(colors: [Color(tint.mixed(with: white, 0.45)), Color(tint.mixed(with: white, 0.28))],
                                     startPoint: .top, endPoint: .bottom))
            // The light rim along the front's top edge.
            FolderShape(part: .rim).stroke(Color.white.opacity(0.45), lineWidth: 0.8)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }
}

/// The folder's parts on a 20×16 grid, scaled to the rect they're given.
struct FolderShape: Shape {
    enum Part { case back, front, rim }
    let part: Part

    func path(in r: CGRect) -> Path {
        let sx = r.width / 20, sy = r.height / 16
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        var p = Path()
        switch part {
        case .back:
            p.move(to: pt(1, 3.5))
            p.addQuadCurve(to: pt(2.5, 2), control: pt(1, 2))
            p.addLine(to: pt(7.1, 2))
            p.addLine(to: pt(8.7, 3.6))
            p.addLine(to: pt(17.5, 3.6))
            p.addQuadCurve(to: pt(19, 5.1), control: pt(19, 3.6))
            p.addLine(to: pt(19, 13.5))
            p.addQuadCurve(to: pt(17.5, 15), control: pt(19, 15))
            p.addLine(to: pt(2.5, 15))
            p.addQuadCurve(to: pt(1, 13.5), control: pt(1, 15))
            p.closeSubpath()
        case .front:
            p.addRoundedRect(in: CGRect(origin: pt(1, 4.8), size: CGSize(width: 18 * sx, height: 10.2 * sy)),
                             cornerSize: CGSize(width: 1.5 * sx, height: 1.5 * sx), style: .continuous)
        case .rim:
            p.move(to: pt(1.8, 4.85))
            p.addLine(to: pt(18.2, 4.85))
        }
        return p
    }
}
#endif
