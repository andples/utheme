#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// A theme's page in the Store: the large preview's three pages (↑ ↓ or the dots), what
/// it is and where it's from, its colours, its family, and every action.
@MainActor
struct StoreDetailView: View {
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel
    let theme: Theme
    @State private var wallpaper: (id: String, image: NSImage)?
    @State private var copied = false

    var body: some View {
        let scene = ScenePalette(theme: theme)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                stage(scene)
                titleRow
                HStack(alignment: .top, spacing: 28) {
                    info.frame(maxWidth: 380, alignment: .leading)
                    colours.frame(maxWidth: .infinity, alignment: .leading)
                }
                family
                moreFromCollection
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .onAppear { loadWallpaper() }
        .onChange(of: theme.id) { _, _ in loadWallpaper() }
    }

    // MARK: stage

    private func stage(_ scene: ScenePalette) -> some View {
        ZStack {
            Color(scene.sunken)
            SceneFit {
                SceneCanvas(scene: scene, page: store.detailPage, themeName: theme.name,
                            wallpaper: wallpaper?.id == theme.id ? wallpaper?.image : nil)
                    .id(store.detailPage)
                    .transition(.opacity)
            }
            HStack {
                Spacer()
                PageDots(scene: scene, page: store.detailPage) { store.setDetailPage($0) }
                    .scaleEffect(0.85)
                    .padding(.trailing, 10)
            }
            VStack {
                Spacer()
                HStack(spacing: 8) {
                    Text(store.detailPage.title).font(.system(size: 11, weight: .semibold))
                    Text("↑ ↓ pages · ← → themes · space: full size").font(.system(size: 11)).opacity(0.75)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(.black.opacity(0.5)))
                .padding(.bottom, 10)
            }
        }
        .aspectRatio(SceneCanvas.size.width / SceneCanvas.size.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
        .contentShape(Rectangle())
        .frame(maxWidth: 1000)
        .frame(maxWidth: .infinity)
        .onTapGesture(count: 2) { store.openLargePreview(theme.id) }
        .help("Double-click or press space for the full-size preview")
    }

    // MARK: title and actions

    private var titleRow: some View {
        let installed = app.isInstalled(theme)
        let synthetic = store.isSynthetic(theme)
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(theme.name).font(.system(size: 26, weight: .bold)).lineLimit(1)
                    if theme.id == app.currentID {
                        Text("IN USE").font(.system(size: 10, weight: .bold)).tracking(0.5)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                    }
                }
                Text(byline).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            StoreInstallButton(theme: theme, store: store, app: app, installed: installed, large: true)
            if installed && theme.origin == .builtin {
                Button("Remove") { app.remove(theme.id) }
                    .disabled(app.removeRefusals[theme.id] != nil)
                    .help(app.removeRefusals[theme.id] ?? "Hide it from the picker; nothing is deleted")
            }
            Button { store.tryTheme(theme) } label: { Label("Try", systemImage: "timer") }
                .help("Apply it for ten seconds, then go back (t)")
                .disabled(synthetic)
            if installed {
                Button { app.apply(theme) } label: { Label("Apply", systemImage: "paintbrush") }
                    .disabled(theme.id == app.currentID)
            }
            Menu {
                Button("Copy Share Code") { copyCode() }
                Button("Open in Studio") { AppDelegate.shared?.showStudio(.theme(theme)) }
                if let url = StoreIndex.sourceURL(theme) { Button("Open Source Page") { NSWorkspace.shared.open(url) } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([theme.directory]) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(synthetic)
        }
        .controlSize(.large)
    }

    private var byline: String {
        var parts = [StoreIndex.collection(of: theme)]
        if let a = theme.meta.author { parts.append("by \(a)") }
        parts.append(theme.isLight ? "Light" : "Dark")
        return parts.joined(separator: " · ")
    }

    // MARK: info

    private var info: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("About")
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                infoRow("Collection") {
                    Button(StoreIndex.collection(of: theme)) { store.section = .collection(StoreIndex.collection(of: theme)) }
                        .buttonStyle(.link)
                }
                infoRow("Author") { Text(theme.meta.author ?? "Unknown").foregroundStyle(theme.meta.author == nil ? .secondary : .primary) }
                infoRow("Licence") { Text(theme.meta.license ?? "Not stated").foregroundStyle(theme.meta.license == nil ? .secondary : .primary) }
                infoRow("Source") {
                    if let url = StoreIndex.sourceURL(theme) {
                        Link(destination: url) {
                            Label(url.host.map { $0 + url.path } ?? url.absoluteString, systemImage: "arrow.up.right.square")
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .help(url.absoluteString)
                    } else {
                        Text(theme.meta.source ?? (theme.origin == .builtin ? "Bundled with utheme" : "Your themes folder"))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                infoRow("Mode") { Text(theme.isLight ? "Light" : "Dark") }
                infoRow("macOS accent") {
                    let s = ScenePalette(theme: theme)
                    HStack(spacing: 5) {
                        Circle().fill(Color(s.macAccentColor)).frame(width: 9, height: 9)
                        Text(s.macAccent.displayName)
                    }
                }
                if !theme.backgrounds.isEmpty {
                    infoRow("Wallpapers") { Text("\(theme.backgrounds.count)") }
                }
                if !theme.meta.tags.isEmpty {
                    infoRow("Tags") { Text(theme.meta.tags.joined(separator: ", ")).lineLimit(2) }
                }
                infoRow("Share code") {
                    Button(copied ? "Copied ✓" : "Copy") { copyCode() }
                        .controlSize(.small)
                        .disabled(store.isSynthetic(theme))
                }
            }
            .font(.callout)
        }
    }

    private func infoRow<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            value()
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.headline)
    }

    private var colours: some View {
        let p = theme.palette
        let named: [(String, String)] = [("background", "Background"), ("foreground", "Foreground"), ("accent", "Accent"),
                                         ("cursor", "Cursor"), ("selection_background", "Selection")]
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Colours")
            HStack(spacing: 10) {
                ForEach(named, id: \.0) { key, label in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(p.rgb(key)))
                            .frame(width: 54, height: 38)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                        Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(p.rgb(key).hex).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                    }
                    .help("\(key) \(p.rgb(key).hex)")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<2) { row in
                    HStack(spacing: 4) {
                        ForEach(0..<8) { i in
                            let k = "color\(row * 8 + i)"
                            RoundedRectangle(cornerRadius: 4).fill(Color(p.rgb(k)))
                                .frame(width: 30, height: 20)
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.1)))
                                .help("\(k) \(p.rgb(k).hex)")
                        }
                    }
                }
                Text("Terminal colours 0–15").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: family and more

    @ViewBuilder private var family: some View {
        let fam = store.index.family(of: theme)
        if !fam.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle(fam.count == 1 && fam[0].isLight != theme.isLight
                             ? (theme.isLight ? "Dark Version" : "Light Version") : "Same Family")
                shelf(fam)
            }
        }
    }

    @ViewBuilder private var moreFromCollection: some View {
        let c = StoreIndex.collection(of: theme)
        let fam = Set(store.index.family(of: theme).map(\.id))
        let more = store.index.query(scope: .collection(c), sort: .name).filter { $0.id != theme.id && !fam.contains($0.id) }
        if !more.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    sectionTitle("More from \(c)")
                    Spacer()
                    Button("See All") { store.section = .collection(c) }.buttonStyle(.link)
                }
                shelf(Array(more.prefix(12)))
            }
        }
    }

    private func shelf(_ themes: [Theme]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(themes) { t in
                    StoreCard(theme: t, store: store, app: app)
                        .frame(width: 220)
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: helpers

    private func copyCode() {
        app.copyShareCode(theme)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
    }

    private func loadWallpaper() {
        guard let url = theme.preferredBackground else { return }
        let id = theme.id
        Thumbnails.shared.load(url, maxPixel: 2000) { img in
            if let img { wallpaper = (id, img) }
        }
    }
}

// MARK: - Import

/// Import Code: paste a share code and see the theme on the large preview's desktop before
/// anything is written; or import a file, folder or git URL (docs/STORE.md).
@MainActor
struct StoreImportView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var store: StoreModel
    @State private var importing = false
    @State private var importError: String?
    @State private var page: ScenePage = .desktop

    private var source: String { store.importText.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A pasted share code, decoded live for the preview; nil when the text isn't a code.
    private var decoded: Result<SharedTheme, Error>? {
        guard ShareCode.looksLikeCode(source) else { return nil }
        return Result { try ShareCode.decode(source) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Paste a share code (it starts with ut1-) to see the theme before you install it. A code holds colours only, so it's always safe to import. You can also import a base16/base24 .yaml, iTerm2 .itermcolors, Ghostty theme file, an Omarchy theme folder or a git URL.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    TextField("ut1-…, a file path, or https://github.com/…", text: $store.importText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit { runImport() }
                        .onChange(of: store.importText) { _, _ in importError = nil }
                    Button("Paste") {
                        if let s = NSPasteboard.general.string(forType: .string) { store.importText = s }
                    }
                    Button("Choose File…") { chooseFile() }
                    if decoded == nil {
                        Button("Import") { runImport() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(source.isEmpty || importing)
                    }
                    if importing { ProgressView().controlSize(.small) }
                }
                if let d = decoded {
                    switch d {
                    case .success(let shared): preview(shared)
                    case .failure(let e):
                        Label("Can't read this code: " + String(describing: e), systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if source.isEmpty {
                    placeholder
                }
                if let importError {
                    Label(importError, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .padding(24)
        }
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 40)).foregroundStyle(.tertiary)
            Text("The preview appears as you paste.").foregroundStyle(.secondary)
            Text("Get a code from a theme's ··· menu → Copy Share Code, or `utheme code <theme>`.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .background(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1.5, dash: [5])))
    }

    /// The decoded theme on the scene, before anything is written.
    private func preview(_ s: SharedTheme) -> some View {
        let scene = ScenePalette(palette: s.palette)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.name).font(.system(size: 22, weight: .bold))
                    Text("From a share code · \(s.isLight ? "Light" : "Dark")").foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $page) {
                    ForEach(ScenePage.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button { runImport() } label: {
                    Text("Install").font(.system(size: 13, weight: .bold))
                        .padding(.horizontal, 18).padding(.vertical, 6)
                        .foregroundStyle(.white)
                        .background(Capsule().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(importing)
            }
            ZStack {
                Color(scene.sunken)
                SceneFit { SceneCanvas(scene: scene, page: page, themeName: s.name) }
            }
            .aspectRatio(SceneCanvas.size.width / SceneCanvas.size.height, contentMode: .fit)
            .frame(maxWidth: 1000)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            HStack(spacing: 3) {
                ForEach(Array(s.palette.swatches.enumerated()), id: \.offset) { _, c in
                    Circle().fill(Color(c)).frame(width: 12, height: 12)
                }
                Spacer().frame(width: 8)
                ForEach(Array(s.palette.ansi.enumerated()), id: \.offset) { _, c in
                    RoundedRectangle(cornerRadius: 2).fill(Color(c)).frame(width: 12, height: 12)
                }
            }
        }
    }

    private func runImport() {
        let src = source
        guard !src.isEmpty, !importing else { return }
        if let d = decoded, case .failure = d { return }  // the inline error already says why
        importing = true
        importError = nil
        app.importTheme(src) { r in
            importing = false
            switch r {
            case .success: store.importText = ""
            case .failure(let e): importError = "Import failed: \(e)"
            }
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            store.importText = url.path
            runImport()
        }
    }
}
#endif
