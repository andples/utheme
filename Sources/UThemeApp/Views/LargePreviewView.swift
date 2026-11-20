#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The large live preview (docs/NEXT.md track C): a theme on a whole Mac desktop, filling
/// the screen. Three pages (desktop, terminal, editor; ↑ ↓), the picker's themes in order
/// (← →), Apply ⏎, esc back to the picker. Keys live in `PickerState.handlePreview`.
@MainActor
struct LargePreviewView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PickerState
    @State private var wallpaper: (id: String, image: NSImage)?

    var body: some View {
        if let lp = state.largePreview, let t = model.theme(lp.themeID) {
            let scene = ScenePalette(theme: t)
            ZStack {
                Color(scene.sunken).ignoresSafeArea()
                SceneFit {
                    ZStack {
                        SceneCanvas(scene: scene, page: lp.page, themeName: t.name,
                                    wallpaper: wallpaper?.id == t.id ? wallpaper?.image : nil,
                                    language: state.previewLanguage)
                            .id(lp.page)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.01)), removal: .opacity))
                        VStack {
                            Spacer()
                            PreviewPill(scene: scene, themeName: t.name, page: lp.page,
                                        isApplied: t.id == model.currentID,
                                        isApplying: model.applyingID == t.id && t.id != model.currentID,
                                        onPrevious: { state.stepPreviewTheme(-1) },
                                        onNext: { state.stepPreviewTheme(1) },
                                        onApply: { model.apply(t) },
                                        onClose: { state.closeLargePreview() })
                                .padding(.bottom, lp.page == .editor ? 40 : 22)
                        }
                        HStack {
                            Spacer()
                            PageDots(scene: scene, page: lp.page) { state.setPreviewPage($0) }
                                .padding(.trailing, 18)
                        }
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: t.id)
            .onAppear { loadWallpaper(t) }
            .onChange(of: t.id) { _, _ in loadWallpaper(t) }
            .accessibilityLabel("Large preview of \(t.name), \(lp.page.title) page")
        }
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
