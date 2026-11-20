#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The large preview's pages (↑ ↓ move between them).
enum ScenePage: Int, CaseIterable, Identifiable {
    case desktop, terminal, editor
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .desktop: return "Desktop"
        case .terminal: return "Terminal"
        case .editor: return "Editor"
        }
    }

    /// The front app the menu bar names, and its menus.
    var app: (name: String, menus: [String]) {
        switch self {
        case .desktop: return ("Code", ["File", "Edit", "Selection", "View", "Go", "Window", "Help"])
        case .terminal: return ("Ghostty", ["File", "Edit", "View", "Window", "Help"])
        case .editor: return ("Code", ["File", "Edit", "Selection", "View", "Go", "Run", "Terminal", "Window", "Help"])
        }
    }
}

/// One page of the large preview: the wallpaper, the menu bar and the page's themed
/// windows, drawn in points at `size` (scale it to fit). The large preview passes the
/// screen's own size (`SceneLayout.logicalSize`) and draws it unscaled; the Store's
/// cards, the Studio and the contact sheet use the 16:10 default. Window frames come from
/// `SceneLayout`. Fed only by a `ScenePalette` (plus the theme's picture and the preview
/// language), so every place draws the same thing.
struct SceneCanvas: View {
    /// The default (16:10) size.
    static let size = SceneLayout.reference

    let scene: ScenePalette
    let page: ScenePage
    var themeName = ""
    var wallpaper: NSImage?
    var language: PreviewLanguage = .saved
    var size: CGSize = SceneCanvas.size

    var body: some View {
        ZStack(alignment: .topLeading) {
            SceneWallpaper(scene: scene, image: wallpaper, size: size)
            pageContent(SceneLayout(size: size))
            MenuBarStrip(light: scene.isLight, app: page.app.name, menus: page.app.menus)
                .frame(width: size.width)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .environment(\.colorScheme, scene.isLight ? .light : .dark)
    }

    @ViewBuilder private func pageContent(_ l: SceneLayout) -> some View {
        switch page {
        case .desktop:
            ZStack(alignment: .topLeading) {
                DesktopFolders(scene: scene).offset(x: l.folders.x, y: l.folders.y)
                NotesTile(scene: scene).placed(l.notes)
                BrowserTile(scene: scene).placed(l.browser)
                if let r = l.desktopTerminal {
                    TerminalTile(palette: scene.palette, title: "zsh — ~/code/utheme", fontSize: 12.5)
                        .macWindow(light: scene.isLight).placed(r)
                }
                EditorWindowTile(scene: scene, language: language).placed(l.editor)
            }
        case .terminal:
            ZStack(alignment: .topLeading) {
                TmuxTile(scene: scene, themeName: themeName).placed(l.tmux)
                if let r = l.extraTerminal {
                    TerminalTile(palette: scene.palette, title: "zsh — ~/code/harbour", fontSize: 12.5)
                        .macWindow(light: scene.isLight).placed(r)
                }
                LazygitTile(scene: scene).placed(l.lazygit)
            }
        case .editor:
            FullEditorScene(scene: scene, language: language).placed(l.fullEditor)
        }
    }
}

private extension View {
    /// Sized and placed at `r` inside a top-leading ZStack.
    func placed(_ r: CGRect) -> some View {
        frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
    }
}

/// The desktop picture: the theme's own when it has one, else soft blooms of its colours
/// over its background.
struct SceneWallpaper: View {
    let scene: ScenePalette
    var image: NSImage?
    var size: CGSize = SceneCanvas.size

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipped()
        } else {
            let b = scene.wallpaperBlooms
            ZStack {
                Color(scene.background)
                bloom(b[0], 0.8, at: UnitPoint(x: 0.1, y: 0.15), 0.55)
                bloom(b[1], 0.73, at: UnitPoint(x: 0.9, y: 0.85), 0.6)
                bloom(b[2], 0.47, at: UnitPoint(x: 0.85, y: 0.05), 0.45)
                bloom(b[3], 0.4, at: UnitPoint(x: 0.25, y: 1.0), 0.45)
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func bloom(_ c: RGB, _ opacity: Double, at center: UnitPoint, _ radius: CGFloat) -> some View {
        EllipticalGradient(colors: [Color(c, opacity), Color(c, opacity * 0.4), Color(c, 0)],
                           center: center, startRadiusFraction: 0, endRadiusFraction: radius)
    }
}

/// Scales a fixed-size scene to fit the space it's given, centred. When the scene is the
/// space's own size (the large preview: `SceneLayout.logicalSize`) it's drawn as is, with
/// no scale at all, so it's as sharp as any window. Scaling up would blur it (SwiftUI
/// scales the drawn layers, not the text); scaling down is drawn at the screen's backing
/// scale, which is fine for the Store's and the Studio's smaller stages.
struct SceneFit<Content: View>: View {
    var size = SceneCanvas.size
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / size.width, geo.size.height / size.height)
            if abs(s - 1) < 0.0005 {
                content()
                    .frame(width: size.width, height: size.height)
                    .frame(width: geo.size.width, height: geo.size.height)
            } else {
                content()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(s, anchor: .topLeading)
                    .frame(width: size.width * s, height: size.height * s, alignment: .topLeading)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }
}
#endif
