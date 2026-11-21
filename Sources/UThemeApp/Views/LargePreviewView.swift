#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The large live preview (docs/NEXT.md track C): a theme on a whole Mac desktop, filling
/// the screen. Three pages (desktop, terminal, editor; ↑ ↓), the picker's themes in order
/// (← →), Apply ⏎ or space, a random theme (s), ? for the keys, P or esc back to the picker. Keys live in
/// `PickerState.handlePreview`.
@MainActor
struct LargePreviewView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PickerState

    var body: some View {
        if let lp = state.largePreview, let t = model.theme(lp.themeID) {
            LargePreviewStage(theme: t, page: lp.page, language: state.previewLanguage,
                              isApplied: t.id == model.currentID,
                              isApplying: model.applyingID == t.id && t.id != model.currentID,
                              onPrevious: { state.stepPreviewTheme(-1) },
                              onNext: { state.stepPreviewTheme(1) },
                              onApply: { model.apply(t) },
                              onClose: { state.closeLargePreview() },
                              onPage: { state.setPreviewPage($0) },
                              help: state.showHelp ? KeyHelp.preview(store: false) : nil,
                              onCloseHelp: { withAnimation(.easeOut(duration: 0.15)) { state.showHelp = false } })
        }
    }
}

/// One theme's large preview: the scene page in the space's own shape (so it fills it, no
/// bars, at any screen size; SceneLayout), the floating pill (‹ theme ›,
/// Apply, esc) and the page dots. Shared by the picker and the Store.
@MainActor
struct LargePreviewStage: View {
    let theme: Theme
    let page: ScenePage
    var language: PreviewLanguage = .saved
    var isApplied = false
    var isApplying = false
    var onPrevious: () -> Void = {}
    var onNext: () -> Void = {}
    var onApply: () -> Void = {}
    var onClose: () -> Void = {}
    var onPage: (ScenePage) -> Void = { _ in }
    /// The `?` sheet's keys while it shows over the preview, else nil.
    var help: [KeyGroup]?
    var onCloseHelp: () -> Void = {}
    @State private var wallpaper: (id: String, image: NSImage)?

    var body: some View {
        let t = theme
        let scene = ScenePalette(theme: t)
        GeometryReader { geo in
            // The scene is laid out at the screen's own size and drawn at scale 1, so it's
            // as crisp as real windows; only a space smaller than any screen (a small Store
            // window) gets a bigger scene scaled down (SceneLayout.logicalSize).
            let size = SceneLayout.logicalSize(for: geo.size)
            ZStack {
                Color(scene.sunken)
                SceneFit(size: size) {
                    SceneCanvas(scene: scene, page: page, themeName: t.name,
                                wallpaper: wallpaper?.id == t.id ? wallpaper?.image : nil,
                                language: language, size: size)
                        .id(page)
                        .transition(.opacity)
                }
                // The controls are real-size UI over the scene, never scaled with it.
                VStack {
                    Spacer()
                    PreviewPill(scene: scene, themeName: t.name, page: page,
                                isApplied: isApplied, isApplying: isApplying,
                                onPrevious: onPrevious, onNext: onNext, onApply: onApply, onClose: onClose)
                        .padding(.bottom, page == .editor ? 40 : 22)
                }
                HStack {
                    Spacer()
                    PageDots(scene: scene, page: page, onSelect: onPage)
                        .padding(.trailing, 18)
                }
                if let help {
                    KeySheet(groups: help, large: true, onDismiss: onCloseHelp)
                        .transition(.opacity)
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.2), value: t.id)
        .onAppear { loadWallpaper(t) }
        .onChange(of: t.id) { _, _ in loadWallpaper(t) }
        .accessibilityLabel("Large preview of \(t.name), \(page.title) page")
    }

    /// The theme's own picture (the one utheme would set), loaded off the main thread.
    private func loadWallpaper(_ t: Theme) {
        guard let url = t.preferredBackground else { return }
        Thumbnails.shared.load(url, maxPixel: 2400) { img in
            if let img { wallpaper = (t.id, img) }
        }
    }
}
#endif
