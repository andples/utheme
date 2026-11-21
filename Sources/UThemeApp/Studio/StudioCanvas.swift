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
            case .chart: StudioChartView(studio: studio)
            }
            if studio.showHistory {
                Divider()
                StudioHistoryStrip(studio: studio)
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
    @State private var compareWallpaper: NSImage?
    @State private var showDifferences = false

    var body: some View {
        let _ = studio.revision
        VStack(spacing: 0) {
            // In scroll views, so a narrow window scrolls the bars instead of widening the column.
            ScrollView(.horizontal, showsIndicators: false) { header }
            if studio.compareMode != .off {
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    compareBar
                        .controlSize(.small)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                }
                .background(.bar)
            }
            VisionBanner(studio: studio)
            Divider()
            GeometryReader { geo in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(page == .all ? StudioPage.allCases.filter { $0 != .all } : [page]) { p in
                            VStack(alignment: .leading, spacing: 6) {
                                if page == .all {
                                    Text(p.caption).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                }
                                compared(p)
                            }
                        }
                    }
                    .padding(22)
                    .frame(minHeight: geo.size.height, alignment: .top)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            }
        }
        .onAppear { loadWallpaper(); loadCompareWallpaper() }
        .onChange(of: studio.draft.backgrounds) { _, _ in loadWallpaper() }
        .onChange(of: studio.draft.meta.wallpaper) { _, _ in loadWallpaper() }
        .onChange(of: studio.compareSide?.wallpaper) { _, _ in loadCompareWallpaper() }
    }

    // MARK: A/B compare

    /// A page as the compare mode wants it: the draft alone, the draft beside B, or one
    /// scene split down a draggable divider (the draft on one side, B on the other).
    @ViewBuilder private func compared(_ p: StudioPage) -> some View {
        let b = studio.compareMode == .off ? nil : studio.compareSide
        switch (studio.compareMode, b) {
        case (.sideBySide, let b?):
            HStack(alignment: .top, spacing: 14) {
                let a = VStack(alignment: .leading, spacing: 4) { sideLabel(nil); framed(scene(p)) }
                let bb = VStack(alignment: .leading, spacing: 4) { sideLabel(b); framed(staticScene(p, b)) }
                if studio.compareSwapped { bb; a } else { a; bb }
            }
        case (.split, let b?):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    if studio.compareSwapped { sideLabel(b); Spacer(); sideLabel(nil) } else { sideLabel(nil); Spacer(); sideLabel(b) }
                }
                framed(SplitScene(studio: studio, size: size(of: p), draft: scene(p, pickRange: pickRange),
                                  other: staticScene(p, b)))
            }
        default:
            framed(scene(p))
        }
    }

    /// Where clicks pick keys in the split view: the draft's side only.
    private var pickRange: ClosedRange<CGFloat> {
        studio.compareMode != .split ? 0...1 : studio.compareSwapped ? studio.splitAt...1 : 0...studio.splitAt
    }

    private func framed<V: View>(_ v: V) -> some View {
        v.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
    }

    private func sideLabel(_ b: CompareSide?) -> some View {
        HStack(spacing: 5) {
            Text(b == nil ? "A" : "B").font(.caption2.weight(.bold).monospaced())
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(b == nil ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.2)))
            Text(b?.name ?? studio.draft.name).font(.caption.weight(.medium)).lineLimit(1)
            Text(b?.caption ?? (studio.previewItem != nil ? "history preview" : studio.isDirty ? "draft, edited" : "draft"))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func size(of p: StudioPage) -> CGSize { p == .tests ? TestScreensScene.size : p.scene == nil ? CloseUpScene.size : SceneCanvas.size }

    /// B, drawn by the same tiles, scaled to fit; not pickable.
    @ViewBuilder private func staticScene(_ p: StudioPage, _ b: CompareSide) -> some View {
        let sz = size(of: p)
        ScaledScene(size: sz) {
            let bp = studio.vision.simulate(b.palette)
            if p == .tests {
                TestScreensScene(palette: bp)
            } else if let page = p.scene {
                SceneCanvas(scene: ScenePalette(palette: bp, accentOverride: b.accentOverride), page: page,
                            themeName: b.name, wallpaper: compareWallpaper, language: language)
            } else {
                CloseUpScene(palette: bp, wallpaper: compareWallpaper, select: { _ in }, selected: "")
                    .id(language)
            }
        }
    }

    private var compareBar: some View {
        HStack(spacing: 8) {
            Text("Compare").font(.caption.weight(.semibold))
            Picker("", selection: $studio.compareMode) {
                ForEach(CompareMode.allCases.filter { $0 != .off }) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Both side by side, or one split down a divider you can drag")
            if studio.compareMode != .off {
                CompareSourceMenu(studio: studio)
                Button { studio.swapCompare() } label: { Image(systemName: "arrow.left.arrow.right") }
                    .help("Swap sides (Space)")
                let diffs = studio.compareDifferences
                Button { showDifferences = true } label: {
                    Text(diffs.isEmpty ? "Same colours" : "\(diffs.count) differ")
                }
                .disabled(diffs.isEmpty)
                .help("The colours that differ between A and B")
                .popover(isPresented: $showDifferences, arrowEdge: .bottom) {
                    CompareDifferencesList(studio: studio, differences: diffs) { showDifferences = false }
                }
            }
            Button { studio.compareMode = .off } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Stop comparing")
        }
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
            Toggle(isOn: Binding(get: { studio.compareMode != .off },
                                 set: { studio.compareMode = $0 ? .sideBySide : .off })) {
                Label("Compare", systemImage: "rectangle.split.2x1")
            }
            .toggleStyle(.button)
            .help("Compare the draft (A) with another theme (B): side by side or split")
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
            VisionMenu(studio: studio)
            Toggle(isOn: $studio.highlightSelected) {
                Label("Highlight", systemImage: "scope")
            }
            .toggleStyle(.button)
            .help("Veil everything not painted in the selected colour (hovering a key in the list does it too)")
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 7)
    }

    @ViewBuilder private func scene(_ p: StudioPage, pickRange: ClosedRange<CGFloat> = 0...1) -> some View {
        // A snapshot being scrubbed in the history strip shows instead of the draft.
        let palette = studio.canvasPalette
        let token = "\(studio.revision)|\(p.rawValue)|\(language.rawValue)|\(wallpaper == nil ? 0 : 1)|\(studio.previewItem?.id ?? 0)|\(studio.vision.rawValue)"
        if p == .tests {
            PickableScene(studio: studio, size: TestScreensScene.size, token: token,
                          context: { _ in .terminal }, pickRange: pickRange) {
                TestScreensScene(palette: palette)
            }
        } else if let page = p.scene {
            let scene = ScenePalette(palette: palette, accentOverride: studio.draft.meta.accent)
            PickableScene(studio: studio, size: SceneCanvas.size, token: token,
                          context: { _ in page == .terminal ? .terminal : .app }, pickRange: pickRange) {
                SceneCanvas(scene: scene, page: page, themeName: studio.draft.name, wallpaper: wallpaper, language: language)
            }
        } else {
            let w = CloseUpScene.size.width
            PickableScene(studio: studio, size: CloseUpScene.size, token: token,
                          context: { pt in pt.x < w / 2 ? .terminal : .app }, pickRange: pickRange) {
                CloseUpScene(palette: palette, wallpaper: wallpaper, select: studio.select, selected: studio.selectedKey)
                    .id(language)
            }
        }
    }

    /// `[macos] wallpaper` when it names one of the backgrounds, else the first.
    private func loadWallpaper() {
        guard let url = studio.draft.preferredBackground else {
            wallpaper = nil
            return
        }
        if let img = Thumbnails.shared.cached(url) { wallpaper = img; return }
        Thumbnails.shared.load(url, maxPixel: 1800) { img in wallpaper = img }
    }

    private func loadCompareWallpaper() {
        guard let url = studio.compareSide?.wallpaper else { compareWallpaper = nil; return }
        if let img = Thumbnails.shared.cached(url) { compareWallpaper = img; return }
        Thumbnails.shared.load(url, maxPixel: 1800) { img in compareWallpaper = img }
    }
}

/// A fixed-size scene scaled to fit the width offered (B in the compare views).
struct ScaledScene<Content: View>: View {
    let size: CGSize
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / size.width
            content()
                .frame(width: size.width, height: size.height)
                .scaleEffect(s, anchor: .topLeading)
                .frame(width: size.width * s, height: size.height * s, alignment: .topLeading)
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .allowsHitTesting(false)
    }
}

/// One scene split down the middle: the draft on one side of a draggable divider, B on
/// the other (swapped with Space).
@MainActor
struct SplitScene<A: View, B: View>: View {
    @ObservedObject var studio: StudioModel
    let size: CGSize
    let draft: A
    let other: B

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, x = w * studio.splitAt
            ZStack(alignment: .topLeading) {
                draft
                other
                    .mask(alignment: .leading) {
                        HStack(spacing: 0) {
                            if studio.compareSwapped {
                                Rectangle().frame(width: x)
                                Spacer(minLength: 0)
                            } else {
                                Color.clear.frame(width: x)
                                Rectangle()
                            }
                        }
                    }
                    .allowsHitTesting(false)
                // The divider and its handle.
                Rectangle().fill(.white).frame(width: 2).shadow(color: .black.opacity(0.5), radius: 2)
                    .frame(maxHeight: .infinity)
                    .offset(x: x - 1)
                    .allowsHitTesting(false)
                Circle().fill(.white).frame(width: 26, height: 26)
                    .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.black))
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .offset(x: x - 13, y: geo.size.height / 2 - 13)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        studio.splitAt = max(0.02, min(0.98, v.location.x / max(1, w)))
                    })
                    .help("Drag to move the split")
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
    }
}

/// B: the theme as saved (default), the one applied now, or any theme in the library.
@MainActor
struct CompareSourceMenu: View {
    @ObservedObject var studio: StudioModel

    var body: some View {
        let app = studio.app
        Menu {
            Button(studio.draft.sourceDirectory == nil ? "Applied Theme" : "As Saved") { studio.compare(with: .saved) }
            if let cur = app.currentTheme {
                Button("Applied Now: \(cur.name)") { studio.compare(with: .theme(cur.id)) }
            }
            Divider()
            Section("Your Themes") {
                ForEach(app.installedThemes) { t in Button(t.name) { studio.compare(with: .theme(t.id)) } }
            }
            Menu("All Themes") {
                ForEach(app.themes.sorted { $0.name.lowercased() < $1.name.lowercased() }) { t in
                    Button(t.name) { studio.compare(with: .theme(t.id)) }
                }
            }
        } label: {
            Text("B: " + (studio.compareSide?.name ?? "…"))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("What to compare the draft with")
    }
}

/// The keys whose colours differ between A and B, most different first.
@MainActor
struct CompareDifferencesList: View {
    @ObservedObject var studio: StudioModel
    let differences: [ThemeCompare.Difference]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(differences.count) colour\(differences.count == 1 ? "" : "s") differ").font(.headline)
            Text("A is the draft, B is \(studio.compareSide?.name ?? "the other theme"). Click a row to select the key.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(differences) { d in
                        Button {
                            studio.select(d.key)
                            close()
                        } label: {
                            HStack(spacing: 8) {
                                Text(d.key).font(.system(size: 11, design: .monospaced)).frame(width: 140, alignment: .leading)
                                Swatch(color: d.a, size: 14)
                                Text(d.a?.hex ?? "—").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                Image(systemName: "arrow.left.arrow.right").font(.system(size: 8)).foregroundStyle(.tertiary)
                                Swatch(color: d.b, size: 14)
                                Text(d.b?.hex ?? "—").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "Δ %.0f", d.distance)).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 2)
                    }
                }
            }
            .frame(maxHeight: 320)
        }
        .padding(14)
        .frame(width: 430)
    }
}

/// Previews | Files.
struct CentrePicker: View {
    @ObservedObject var studio: StudioModel
    var body: some View {
        Picker("", selection: $studio.centre) {
            Label("Previews", systemImage: "rectangle.on.rectangle").tag(StudioModel.Centre.previews)
            Label("Files", systemImage: "doc.text").tag(StudioModel.Centre.files)
            Label("Chart", systemImage: "chart.xyaxis.line").tag(StudioModel.Centre.chart)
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
