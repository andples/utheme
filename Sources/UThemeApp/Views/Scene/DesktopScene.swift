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

/// One page of the large preview, drawn at a fixed 1440×900 (scale it to fit): the
/// wallpaper, the menu bar and the page's themed windows. Fed only by a `ScenePalette`
/// (plus the theme's picture and the preview language), so the picker, the Studio and the
/// contact sheet draw the same thing.
struct SceneCanvas: View {
    static let size = CGSize(width: 1440, height: 900)

    let scene: ScenePalette
    let page: ScenePage
    var themeName = ""
    var wallpaper: NSImage?
    var language: PreviewLanguage = .saved

    var body: some View {
        ZStack(alignment: .topLeading) {
            SceneWallpaper(scene: scene, image: wallpaper)
            pageContent
            MenuBarStrip(light: scene.isLight, app: page.app.name, menus: page.app.menus)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, scene.isLight ? .light : .dark)
    }

    @ViewBuilder private var pageContent: some View {
        switch page {
        case .desktop:
            ZStack(alignment: .topLeading) {
                DesktopFolders(scene: scene).offset(x: 1440 - 12 - 100, y: 52)
                NotesTile(scene: scene).frame(width: 480, height: 500).offset(x: 40, y: 66)
                BrowserTile(scene: scene).frame(width: 390, height: 560).offset(x: 930, y: 86)
                EditorWindowTile(scene: scene, language: language).frame(width: 610, height: 580).offset(x: 330, y: 236)
            }
        case .terminal:
            ZStack(alignment: .topLeading) {
                TmuxTile(scene: scene, themeName: themeName).frame(width: 900, height: 650).offset(x: 64, y: 62)
                LazygitTile(scene: scene).frame(width: 600, height: 480).offset(x: 790, y: 300)
            }
        case .editor:
            FullEditorScene(scene: scene, language: language)
                .frame(width: Self.size.width, height: Self.size.height - 30)
                .offset(y: 30)
        }
    }
}

/// The desktop picture: the theme's own when it has one, else soft blooms of its colours
/// over its background.
struct SceneWallpaper: View {
    let scene: ScenePalette
    var image: NSImage?

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: SceneCanvas.size.width, height: SceneCanvas.size.height)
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
            .frame(width: SceneCanvas.size.width, height: SceneCanvas.size.height)
        }
    }

    private func bloom(_ c: RGB, _ opacity: Double, at center: UnitPoint, _ radius: CGFloat) -> some View {
        EllipticalGradient(colors: [Color(c, opacity), Color(c, opacity * 0.4), Color(c, 0)],
                           center: center, startRadiusFraction: 0, endRadiusFraction: radius)
    }
}

/// Scales a fixed-size scene to fit the space it's given, centred.
struct SceneFit<Content: View>: View {
    var size = SceneCanvas.size
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width / size.width, geo.size.height / size.height)
            content()
                .frame(width: size.width, height: size.height)
                .scaleEffect(s, anchor: .topLeading)
                .frame(width: size.width * s, height: size.height * s, alignment: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
#endif
