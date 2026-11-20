#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The middle of the Studio: the canvas of live previews or the Files view, with the
/// draft's warnings along the bottom.
@MainActor
struct StudioCentreView: View {
    @ObservedObject var studio: StudioModel

    var body: some View {
        VStack(spacing: 0) {
            switch studio.centre {
            case .previews: StudioCanvas(studio: studio)
            case .files: StudioFilesView(studio: studio)
            }
            StudioIssuesBar(studio: studio)
        }
    }
}

/// The canvas: the draft's resolved palette on the shared scene tiles (the close-up
/// terminal + editor, and the large preview's desktop, terminal and editor pages), live
/// as you edit. Everything is drawn from `ThemeDraft.palette` (`Palette.resolve`), so
/// derived keys look exactly as Omarchy would make them. Point at anything to see which
/// key paints it; click to select that key.
@MainActor
struct StudioCanvas: View {
    @ObservedObject var studio: StudioModel
    @AppStorage("studioCanvasPage") private var page = StudioPage.all
    @State private var language = PreviewLanguage.saved
    @State private var wallpaper: NSImage?

    var body: some View {
        let _ = studio.revision
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { geo in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(page == .all ? StudioPage.allCases.filter { $0 != .all } : [page]) { p in
                            VStack(alignment: .leading, spacing: 6) {
                                if page == .all {
                                    Text(p.caption).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                }
                                scene(p)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                            }
                        }
                    }
                    .padding(22)
                    .frame(minHeight: geo.size.height, alignment: .top)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            }
        }
        .onAppear(perform: loadWallpaper)
        .onChange(of: studio.draft.backgrounds) { _, _ in loadWallpaper() }
        .onChange(of: studio.draft.meta.wallpaper) { _, _ in loadWallpaper() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            CentrePicker(studio: studio)
            Picker("", selection: $page) {
                ForEach(StudioPage.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Which previews to show")
            Spacer()
            Menu {
                ForEach(PreviewLanguage.allCases) { l in
                    Button(l.rawValue) {
                        language = l
                        UserDefaults.standard.set(l.rawValue, forKey: PreviewLanguage.defaultsKey)
                    }
                }
            } label: { Text(language.rawValue) }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Code language in the editors (one shared approximation of syntax colours)")
            Toggle(isOn: $studio.highlightSelected) {
                Label("Highlight", systemImage: "scope")
            }
            .toggleStyle(.button)
            .help("Veil everything not painted in the selected colour (hovering a key in the list does it too)")
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 7)
    }

    @ViewBuilder private func scene(_ p: StudioPage) -> some View {
        let palette = studio.palette
        let token = "\(studio.revision)|\(p.rawValue)|\(language.rawValue)|\(wallpaper == nil ? 0 : 1)"
        if let page = p.scene {
            let scene = ScenePalette(palette: palette, accentOverride: studio.draft.meta.accent)
            PickableScene(studio: studio, size: SceneCanvas.size, token: token,
                          context: { _ in page == .terminal ? .terminal : .app }) {
                SceneCanvas(scene: scene, page: page, themeName: studio.draft.name, wallpaper: wallpaper, language: language)
            }
        } else {
            let w = CloseUpScene.size.width
            PickableScene(studio: studio, size: CloseUpScene.size, token: token,
                          context: { pt in pt.x < w / 2 ? .terminal : .app }) {
                CloseUpScene(palette: palette, wallpaper: wallpaper, select: studio.select, selected: studio.selectedKey)
                    .id(language)
            }
        }
    }

    /// `[macos] wallpaper` when it names one of the backgrounds, else the first.
    private func loadWallpaper() {
        let d = studio.draft
        let named = d.meta.wallpaper.map { ($0 as NSString).lastPathComponent }
        guard let url = d.backgrounds.first(where: { $0.lastPathComponent == named }) ?? d.backgrounds.first else {
            wallpaper = nil
            return
        }
        if let img = Thumbnails.shared.cached(url) { wallpaper = img; return }
        Thumbnails.shared.load(url, maxPixel: 1800) { img in wallpaper = img }
    }
}

/// Previews | Files.
struct CentrePicker: View {
    @ObservedObject var studio: StudioModel
    var body: some View {
        Picker("", selection: $studio.centre) {
            Label("Previews", systemImage: "rectangle.on.rectangle").tag(StudioModel.Centre.previews)
            Label("Files", systemImage: "doc.text").tag(StudioModel.Centre.files)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("The live previews, or the files each integration would write")
    }
}

/// The draft's warnings, with their one-click fixes.
@MainActor
struct StudioIssuesBar: View {
    @ObservedObject var studio: StudioModel

    var body: some View {
        let _ = studio.revision
        let issues = studio.issues
        if !issues.isEmpty {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("\(issues.count) warning\(issues.count == 1 ? "" : "s")").font(.caption.weight(.semibold))
                    ForEach(issues) { issue in
                        HStack(spacing: 4) {
                            Button(issue.keys.first ?? "") { studio.select(issue.keys.first ?? studio.selectedKey) }
                                .buttonStyle(.link)
                                .help(issue.message)
                            if let fix = issue.fix {
                                Button("Fix") { studio.apply(fix) }.controlSize(.mini).help(fix.summary)
                            }
                        }
                        .font(.caption)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
            }
            .background(.bar)
        }
    }
}
#endif
