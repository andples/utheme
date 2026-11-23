#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// `UThemeApp --window-snapshot <dir> arc`: the theme arc offscreen over a stand-in desktop,
/// at rest on the current theme, mid-turn, tinted, at the start of a short (unwrapped) list,
/// and with its ? sheet. Changes nothing.
@MainActor
enum ArcSnapshot {
    static func run(_ model: AppModel, _ out: URL) {
        let state = ArcState(model: model)
        state.reset()
        let g = ArcView.geometry(state.layout)
        let size = NSSize(width: g.size.width + 80, height: g.size.height + 80)
        func shot(_ name: String, _ prepare: () -> Void) {
            prepare()
            let view = ArcView(state: state, backdrop: true).padding(40).background(SnapshotDesktop())
                .environment(\.colorScheme, .dark)
            // A hidden window loads the pictures into the caches; ImageRenderer then draws the
            // cards with their transforms (a window's cacheDisplay ignores layer transforms).
            let w = WindowSnapshot.window(view, size: size, dark: true, borderless: true)
            WindowSnapshot.spin(1.0)
            WindowSnapshot.waitForPreviews(8)
            w.close()
            let r = ImageRenderer(content: view.frame(width: size.width, height: size.height))
            r.scale = 2
            let url = out.appendingPathComponent("arc-\(name).png")
            if let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: url)
                print("wrote \(url.path)")
            }
        }
        shot("rest") { state.tint = nil }
        shot("midturn") { state.focus += 0.45 }
        shot("tinted") { state.focus = state.focus.rounded() + 3; state.tint = state.focused }
        shot("favourites-start") {
            state.focus = 0
            state.tint = state.focused
        }
        shot("help") { state.showHelp = true }
    }
}
#endif
