#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The theme arc: a crescent pane with theme cards along its curve (ArcLayout), the focused
/// card upright at the apex. Cards are placed by a GeometryEffect, so turning the arc only
/// animates transforms; no card content is rebuilt per frame.
@MainActor
struct ArcView: View {
    @ObservedObject var state: ArcState
    /// Snapshots: paint a stand-in desktop behind the pane (offscreen there's no blur).
    var backdrop = false

    /// Room in the pane above and below the apex card's centre.
    static let above: Double = 134
    static let below: Double = 128
    static let margin: Double = 24

    /// The pane's size and where the apex card's centre sits in it.
    static func geometry(_ l: ArcLayout) -> (size: CGSize, apex: CGPoint, outline: [(x: Double, y: Double)]) {
        let pts = l.crescent(above: above, below: below)
        let maxX = pts.map(\.x).max() ?? 0, maxY = pts.map(\.y).max() ?? 0
        let size = CGSize(width: (2 * maxX + 2 * margin).rounded(.up), height: (above + maxY + 2 * margin).rounded(.up))
        return (size, CGPoint(x: size.width / 2, y: above + margin), pts)
    }

    var body: some View {
        let l = state.layout
        let g = Self.geometry(l)
        let shape = CrescentShape(points: g.outline, apex: g.apex)
        let tinted = state.tint
        ZStack(alignment: .topLeading) {
            if backdrop { SnapshotDesktop() }
            shape.fill(Color.black.opacity(backdrop ? 0.45 : 0.16))
            if let t = tinted {
                shape.fill(Self.tintFill(t.palette))
                    .id(t.id)
                    .transition(.opacity)
            }
            shape.strokeBorderLike(Color.white.opacity(0.16))

            // The cards, clipped to the crescent so the outermost ones slip into its tips.
            ZStack(alignment: .topLeading) {
            ForEach(state.layout.visiblePositions(focus: state.focus, count: state.count), id: \.self) { k in
                if let i = l.index(at: k, count: state.count) {
                    let t = state.themes[i]
                    let slot = Double(k) - state.focus
                    ArcCard(theme: t, isCurrent: t.id == state.model.currentID,
                            isFavourite: state.model.config.favorites.contains(t.id),
                            isFocused: k == Int(state.focus.rounded()),
                            width: l.cardWidth, height: l.cardHeight)
                        .modifier(ArcPlace(slot: slot, layout: l))
                        .opacity(l.opacity(slot))
                        .zIndex(100 + l.placement(slot).z)  // above the pane (z is ≤ 0)
                        .position(g.apex)
                        .onTapGesture {
                            if k == Int(state.focus.rounded()) { state.onApply(t) } else { state.jump(to: i) }
                        }
                }
            }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .clipShape(shape)

            ArcModeBar(state: state, ink: ink)
                .position(x: g.apex.x, y: g.apex.y - l.cardHeight / 2 - 30)
            ArcHint(name: state.focused?.name ?? "", ink: ink)
                .position(x: g.apex.x, y: g.apex.y + l.cardHeight / 2 + 32)

            if state.showHelp {
                KeySheet(groups: KeyHelp.arc) {
                    withAnimation(.easeOut(duration: 0.15)) { state.showHelp = false }
                }
                .frame(width: g.size.width, height: g.size.height)
                .transition(.opacity)
            }
        }
        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
    }

    /// Labels on the pane: the tint theme's foreground once tinted, else light on the dark glass.
    private var ink: Color { state.tint.map { Color($0.palette.foreground) } ?? .white }

    /// The theme's colours across the crescent: its background with an accent glow at the apex.
    static func tintFill(_ p: Palette) -> some ShapeStyle {
        LinearGradient(stops: [
            .init(color: Color(p.background).opacity(0.86), location: 0),
            .init(color: Color(p.background).opacity(0.70), location: 0.32),
            .init(color: Color(p.accent).opacity(0.55), location: 0.5),
            .init(color: Color(p.background).opacity(0.70), location: 0.68),
            .init(color: Color(p.background).opacity(0.86), location: 1),
        ], startPoint: .leading, endPoint: .trailing)
    }
}

/// Places a card on the arc from its fractional slot: scaled, tilted along the curve and
/// moved, all in one transform that SwiftUI interpolates by the slot (so cards travel along
/// the circle, not in straight lines).
struct ArcPlace: GeometryEffect {
    var slot: Double
    let layout: ArcLayout
    var animatableData: Double {
        get { slot }
        set { slot = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let p = layout.placement(slot)
        let t = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
            .concatenating(CGAffineTransform(scaleX: p.scale, y: p.scale))
            .concatenating(CGAffineTransform(rotationAngle: p.angle))
            .concatenating(CGAffineTransform(translationX: size.width / 2 + p.x, y: size.height / 2 + p.y))
        return ProjectionTransform(t)
    }
}

/// The crescent outline (ArcLayout.crescent) as a shape, the apex card's centre at `apex`.
struct CrescentShape: Shape {
    let points: [(x: Double, y: Double)]
    let apex: CGPoint

    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard let first = points.first else { return p }
        p.move(to: CGPoint(x: apex.x + first.x, y: apex.y + first.y))
        for q in points.dropFirst() { p.addLine(to: CGPoint(x: apex.x + q.x, y: apex.y + q.y)) }
        p.closeSubpath()
        return p
    }

    func strokeBorderLike(_ c: Color) -> some View { stroke(c, lineWidth: 1) }

    /// The outline in AppKit coordinates (y up) for a view `height` tall: the blur's mask.
    func bezier(height: CGFloat) -> NSBezierPath {
        let b = NSBezierPath()
        for (i, q) in points.enumerated() {
            let pt = NSPoint(x: apex.x + q.x, y: height - (apex.y + q.y))
            if i == 0 { b.move(to: pt) } else { b.line(to: pt) }
        }
        b.close()
        return b
    }
}

/// One theme on the arc: its wallpaper (or scene picture) with the name and palette dots.
struct ArcCard: View {
    let theme: Theme
    let isCurrent: Bool
    let isFavourite: Bool
    let isFocused: Bool
    let width: Double
    let height: Double

    var body: some View {
        let p = theme.palette
        let label = 36.0
        VStack(spacing: 0) {
            ArcPicture(theme: theme)
                .frame(width: width, height: height - label)
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if isCurrent {
                        Label("Current", systemImage: "checkmark")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(Color(p.accent)))
                            .foregroundStyle(Color(p.background))
                            .padding(7)
                    }
                }
            HStack(spacing: 6) {
                if isFavourite {
                    Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Color(p.accent))
                }
                Text(theme.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(Color(p.foreground))
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    ForEach(Array(p.swatches.prefix(6).enumerated()), id: \.offset) { _, c in
                        Circle().fill(Color(c)).frame(width: 7, height: 7)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: label)
            .background(Color(p.background))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isFocused ? Color(p.accent) : Color.white.opacity(0.14), lineWidth: isFocused ? 2.5 : 1)
        )
        .shadow(color: .black.opacity(isFocused ? 0.45 : 0.28), radius: isFocused ? 16 : 8, y: isFocused ? 8 : 4)
        .frame(width: width, height: height)
        .contentShape(Rectangle())
    }
}

/// The card picture: the theme's wallpaper (cached thumbnail), else its scene picture.
struct ArcPicture: View {
    let theme: Theme
    @State private var image: NSImage?

    var body: some View {
        // Cached pictures are used straight away (no flash of the stand-in on the way round).
        let wallpaper = image ?? theme.preferredBackground.flatMap { Thumbnails.shared.cached($0) }
        ZStack {
            if let wallpaper {
                Image(nsImage: wallpaper).resizable().aspectRatio(contentMode: .fill)
            } else if theme.preferredBackground == nil {
                if let scene = SceneThumbs.shared.image(theme) {
                    Image(decorative: scene, scale: SceneThumbs.scale).resizable().aspectRatio(contentMode: .fill)
                } else {
                    SceneThumbnail(theme: theme, cornerRadius: 0)
                }
            } else {
                SceneStandIn(palette: theme.palette)
            }
        }
        .onAppear(perform: load)
        .onChange(of: theme.id) { _, _ in image = nil; load() }
    }

    private func load() {
        guard let url = theme.preferredBackground else { return }
        if let img = Thumbnails.shared.cached(url) { image = img; return }
        let id = theme.id
        Thumbnails.shared.load(url, maxPixel: 480) { img in
            if id == theme.id { image = img }
        }
    }
}

/// All / Favourites and where you are in the list, over the apex card.
struct ArcModeBar: View {
    @ObservedObject var state: ArcState
    let ink: Color

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(ArcState.Mode.allCases, id: \.self) { m in
                    Button {
                        if state.mode != m { state.toggleMode() }
                    } label: {
                        Text(m == .favourites ? "★ Favourites" : m.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(Capsule().fill(state.mode == m ? ink.opacity(0.2) : .clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Capsule().strokeBorder(ink.opacity(0.22), lineWidth: 1))
            if let i = state.focusedIndex {
                Text("\(i + 1) / \(state.count)").font(.system(size: 11).monospacedDigit()).opacity(0.7)
            }
        }
        .foregroundStyle(ink)
        .fixedSize()
    }
}

/// The focused theme's name and the keys, under the apex card.
struct ArcHint: View {
    let name: String
    let ink: Color

    var body: some View {
        VStack(spacing: 3) {
            Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Text("← → choose   ⏎ apply   P preview   ⇥ favourites   ? keys")
                .font(.system(size: 10.5)).opacity(0.65)
        }
        .foregroundStyle(ink)
        .shadow(color: .black.opacity(0.25), radius: 3)
        .fixedSize()
    }
}

/// A stand-in desktop for offscreen snapshots.
struct SnapshotDesktop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.35), Color(red: 0.45, green: 0.32, blue: 0.42),
                                Color(red: 0.85, green: 0.55, blue: 0.42)], startPoint: .top, endPoint: .bottom)
    }
}
#endif
