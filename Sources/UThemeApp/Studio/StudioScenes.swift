#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// What the Studio canvas shows (docs/STUDIO.md phase 2, "Everywhere previews"): the
/// close-up terminal + editor from phase 1 and the large preview's three pages, all
/// drawn by the shared scene tiles from the live draft.
enum StudioPage: String, CaseIterable, Identifiable {
    case all = "All", closeUp = "Close-up", desktop = "Desktop", terminal = "Terminal", editor = "Editor"
    case tests = "Tests"
    var id: String { rawValue }

    var scene: ScenePage? {
        switch self {
        case .desktop: return .desktop
        case .terminal: return .terminal
        case .editor: return .editor
        default: return nil
        }
    }

    var caption: String {
        switch self {
        case .all: return ""
        case .closeUp: return "Terminal (color0–15) and editor"
        case .desktop: return "Desktop: menu bar, folders in the macOS accent, editor, Zen, Obsidian"
        case .terminal: return "Terminal: Ghostty + tmux + btop, lazygit"
        case .editor: return "Editor: VS Code-style window chrome"
        case .tests: return "Test screens: ANSI table, git diff + ls + compiler, htop, Claude Code"
        }
    }
}

/// The phase 1 tiles side by side on a fixed 1320×600 stage, so they scale and pick like
/// the large preview's pages.
struct CloseUpScene: View {
    static let size = CGSize(width: 1320, height: 600)
    let palette: Palette
    let wallpaper: NSImage?
    let select: (String) -> Void
    let selected: String

    var body: some View {
        let p = palette
        VStack(spacing: 18) {
            HStack(alignment: .top, spacing: 20) {
                TerminalTile(palette: p, fontSize: 12.5)
                EditorTile(palette: p)
            }
            .frame(height: 500)
            HStack(spacing: 0) {
                ForEach(Self.strip, id: \.self) { k in
                    Rectangle().fill(Color(p.rgb(k)))
                        .overlay(alignment: .bottom) {
                            if selected == k { Rectangle().fill(Color(p.foreground)).frame(height: 3) }
                        }
                        .onTapGesture { select(k) }
                        .help(k)
                }
            }
            .frame(height: 34)
            .sceneWindow(cornerRadius: 8)
        }
        .padding(22)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { SceneBackdrop(palette: p, image: wallpaper) }
        .clipped()
    }

    static let strip = ["background", "lighter_background", "selection", "muted", "foreground", "accent",
                        "red", "orange", "yellow", "green", "cyan", "blue", "magenta"]
}

/// The theme's picture when it has one, else a gradient of its colours.
struct SceneBackdrop: View {
    let palette: Palette
    let image: NSImage?
    var body: some View {
        let p = palette
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .overlay(Color(p.background).opacity(0.25))
        } else {
            LinearGradient(colors: [Color(p.background), Color(p.accent).opacity(0.5), Color(p.rgb("magenta")).opacity(0.3)],
                           startPoint: .bottomLeading, endPoint: .topTrailing)
                .background(Color(p.rgb("darker_background")))
        }
    }
}

/// A fixed-size scene scaled to fit its width, where pointing at a colour says which key
/// paints it and a click selects that key ("what is this?"). The scene is rendered to a
/// bitmap (`ImageRenderer`) only when needed, and `ScenePick` maps pixels to keys, so the
/// tiles themselves know nothing about it: the picker's large preview draws them as is.
///
/// The selected key (with "Highlight" on) or a key hovered in the Roles list is shown by
/// veiling everything that isn't painted in its colour.
@MainActor
struct PickableScene<Content: View>: View {
    @ObservedObject var studio: StudioModel
    let size: CGSize
    /// Changes whenever the scene's drawing does (the draft's revision, the wallpaper…).
    let token: String
    /// Which keys come first at a point (terminals paint with `color0–15`).
    var context: (CGPoint) -> ScenePick.Context = { _ in .app }
    /// The part of the width (0…1) where pointing and clicking pick keys (the draft's half
    /// of a split compare).
    var pickRange: ClosedRange<CGFloat> = 0...1
    @ViewBuilder let content: () -> Content

    @State private var bitmap: SceneBitmap?
    @State private var bitmapToken = ""
    @State private var hover: CGPoint?
    @State private var hoverKeys: [String] = []
    @State private var hoverPair: ScenePair?
    @State private var veil: NSImage?
    @Environment(\.displayScale) private var displayScale

    private var shownKey: String? { studio.hoveredKey ?? (studio.highlightSelected ? studio.selectedKey : nil) }

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / size.width
            ZStack(alignment: .topLeading) {
                content()
                    .frame(width: size.width, height: size.height)
                if let veil, shownKey != nil {
                    Image(nsImage: veil).resizable().interpolation(.none)
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: size.width * s, height: size.height * s, alignment: .topLeading)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    hover = p
                    hoverKeys = keys(at: CGPoint(x: p.x / s, y: p.y / s))
                    hoverPair = pair(at: CGPoint(x: p.x / s, y: p.y / s))
                case .ended:
                    hover = nil
                    hoverKeys = []
                    hoverPair = nil
                }
            }
            .simultaneousGesture(SpatialTapGesture().onEnded { v in
                studio.pick(keys(at: CGPoint(x: v.location.x / s, y: v.location.y / s)))
                hoverKeys = keys(at: CGPoint(x: v.location.x / s, y: v.location.y / s))
            })
            .overlay(alignment: .topLeading) {
                if let hover, !hoverKeys.isEmpty {
                    HoverBadge(keys: hoverKeys, pair: hoverPair, selected: studio.selectedKey)
                        .fixedSize()
                        .offset(x: min(hover.x + 14, max(0, geo.size.width - 340)), y: hover.y + 16)
                        .allowsHitTesting(false)
                }
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .task(id: "\(token)|\(shownKey ?? "")") { await updateVeil() }
    }

    /// The keys painting the scene point `p`, best first.
    private func keys(at p: CGPoint) -> [String] {
        guard pickRange.contains(p.x / size.width), let b = ensureBitmap() else { return [] }
        let pick = ScenePick(scene: ScenePalette(palette: studio.pickPalette, accentOverride: studio.draft.meta.accent))
        let x = Int(p.x * CGFloat(b.width) / size.width), y = Int(p.y * CGFloat(b.height) / size.height)
        return pick.keys(at: x, y, in: b, context: context(p))
    }

    /// The fg/bg pair at the scene point `p`, for the hover badge.
    private func pair(at p: CGPoint) -> ScenePair? {
        guard pickRange.contains(p.x / size.width), let b = ensureBitmap() else { return nil }
        let pick = ScenePick(scene: ScenePalette(palette: studio.pickPalette, accentOverride: studio.draft.meta.accent))
        let k = CGFloat(b.width) / size.width
        return pick.pair(at: Int(p.x * k), Int(p.y * k), in: b, context: context(p), radius: Int(6 * k))
    }

    private func ensureBitmap() -> SceneBitmap? {
        if bitmapToken == token, let bitmap { return bitmap }
        bitmap = Self.render(content().frame(width: size.width, height: size.height), size: size, scale: displayScale)
        bitmapToken = token
        return bitmap
    }

    private func updateVeil() async {
        guard let key = shownKey else { veil = nil; return }
        // Let a slider drag settle before rendering the scene again.
        if bitmapToken != token {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
        }
        guard let b = ensureBitmap(), studio.color(key) != nil else { veil = nil; return }
        let cs = ScenePick(scene: ScenePalette(palette: studio.pickPalette, accentOverride: studio.draft.meta.accent)).colors(of: key)
        // The pixel pass takes a while in debug builds; keep it off the main thread.
        let rgba = await Task.detached(priority: .userInitiated) { b.veil(except: cs, alpha: 165).rgba }.value
        if Task.isCancelled { return }
        veil = Self.image(rgba: rgba, width: b.width, height: b.height)
    }

    /// The scene as 8-bit sRGB pixels, the same values the palette holds.
    /// At `scale` pixels per point: the display's backing scale, so the veil made from it is
    /// as sharp as the scene under it on a Retina screen.
    static func render<V: View>(_ view: V, size: CGSize, scale: CGFloat = 1) -> SceneBitmap? {
        let r = ImageRenderer(content: view)
        r.scale = max(1, scale)
        r.proposedSize = ProposedViewSize(size)
        guard let cg = r.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? SceneBitmap(width: w, height: h, rgba: px) : nil
    }

    static func image(rgba: [UInt8], width: Int, height: Int) -> NSImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                               space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }
}

/// "What is this?": the keys painting what's under the pointer.
struct KeyChip: View {
    let keys: [String]
    let selected: String

    var body: some View {
        HStack(spacing: 5) {
            Text(keys[0]).font(.system(size: 11, weight: .semibold, design: .monospaced))
            if keys.count > 1 {
                Text("also " + keys.dropFirst().prefix(3).joined(separator: ", ") + (keys.count > 4 ? "…" : ""))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            }
            Text(keys.contains(selected) && keys.count > 1 ? "click: next" : "click to select")
                .font(.system(size: 9.5)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
    }
}
#endif
