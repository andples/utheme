#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The Store window (docs/STORE.md, "The Store window"): a sidebar of sections and
/// collections, Discover with a banner and shelves, grids with search and sort, a page per
/// theme, Import Code, and the large preview over everything.
@MainActor
struct StoreView: View {
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel
    @FocusState private var searchFocus: Bool

    var body: some View {
        let _ = ApplyTiming.rendered("store")
        HStack(spacing: 0) {
            StoreSidebar(store: store, app: app)
                .frame(width: 215)
            Divider()
            VStack(spacing: 0) {
                header
                if let trial = app.trial { trialBanner(trial) }
                if let m = app.message { messageBar(m) }
                Divider()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .overlay {
            if let lp = store.largePreview, let t = store.theme(lp.themeID) {
                LargePreviewStage(theme: t, page: lp.page,
                                  isApplied: t.id == app.currentID,
                                  isApplying: app.applyingID == t.id && t.id != app.currentID,
                                  onPrevious: { store.stepLargePreview(-1) },
                                  onNext: { store.stepLargePreview(1) },
                                  onApply: { store.isSynthetic(t) ? store.primaryAction(t) : app.apply(t) },
                                  onClose: { store.closeLargePreview() },
                                  onPage: { store.setLargePreviewPage($0) },
                                  help: store.showPreviewHelp ? KeyHelp.preview(store: true) : nil,
                                  onCloseHelp: { withAnimation(.easeOut(duration: 0.15)) { store.showPreviewHelp = false } })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: store.largePreview?.themeID == nil)
        .frame(minWidth: 860, minHeight: 560)
        .onChange(of: store.searchFocused) { _, f in if searchFocus != f { searchFocus = f } }
        .onChange(of: searchFocus) { _, f in if store.searchFocused != f { store.searchFocused = f } }
    }

    // MARK: header

    private var title: String {
        if store.isSearching && store.section.scope == nil { return "Search" }
        return store.section.title
    }

    private var header: some View {
        HStack(spacing: 12) {
            if store.detailID != nil {
                Button { store.closeDetail() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Back (esc)")
            }
            Text(title).font(.title2.bold()).lineLimit(1)
            Spacer(minLength: 12)
            if store.showsGrid && store.detailID == nil {
                Menu {
                    Picker("Sort By", selection: $store.sort) {
                        ForEach(StoreSort.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Sort: \(store.sort.title)", systemImage: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort order (with a search, best matches still come first)")
            }
            searchField
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search themes, authors, collections", text: $store.query)
                .textFieldStyle(.plain)
                .focused($searchFocus)
            if !store.query.isEmpty {
                Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            } else {
                Text("/").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
                    .padding(.horizontal, 5).background(RoundedRectangle(cornerRadius: 4).strokeBorder(.tertiary))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.7)))
    }

    private func trialBanner(_ t: Trial) -> some View {
        HStack {
            Image(systemName: "timer")
            Text("Trying \(t.name): reverting in \(t.secondsLeft) s").font(.callout)
            Spacer()
            Button("Revert") { app.revertTrial() }
            Button(t.isDraft ? "Keep and Save" : app.theme(t.themeID).map { app.isInstalled($0) } == true ? "Keep" : "Keep and Install") { app.keepTrial() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20).padding(.vertical, 7)
        .background(.yellow.opacity(0.15))
    }

    private func messageBar(_ m: String) -> some View {
        Text(m).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 5)
            .background(.quaternary.opacity(0.4))
    }

    // MARK: content

    @ViewBuilder private var content: some View {
        if let id = store.detailID, let t = store.theme(id) {
            StoreDetailView(store: store, app: app, theme: t)
                .id("detail")
        } else if store.showsGrid {
            StoreGrid(store: store, app: app)
        } else if store.section == .importCode {
            StoreImportView(app: app, store: store)
        } else {
            StoreDiscover(store: store, app: app)
        }
    }
}

// MARK: - sidebar

@MainActor
struct StoreSidebar: View {
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel

    var body: some View {
        List(selection: Binding<StoreSection?>(get: { store.section }, set: { if let s = $0 { store.section = s } })) {
            row(.discover, count: nil)
            Section("Browse") {
                row(.all, count: store.index.count)
                row(.dark, count: store.index.count(.dark))
                row(.light, count: store.index.count(.light))
                row(.installed, count: store.index.count(.installed, installed: app.installedIDs))
            }
            Section("Collections") {
                ForEach(store.index.collections) { c in row(.collection(c.name), count: c.count) }
            }
            Section("Share") {
                row(.importCode, count: nil)
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ s: StoreSection, count: Int?) -> some View {
        HStack {
            Label(s.title, systemImage: s.icon).lineLimit(1)
            Spacer(minLength: 4)
            if let count { Text("\(count)").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
        }
        .tag(s)
    }
}

// MARK: - grid

@MainActor
struct StoreGrid: View {
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel
    static let minCard: CGFloat = 220
    static let spacing: CGFloat = 18

    var body: some View {
        GeometryReader { geo in
            let cols = max(1, Int((geo.size.width - 40 + Self.spacing) / (Self.minCard + Self.spacing)))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(caption)
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).tracking(0.5)
                        if store.results.isEmpty {
                            empty
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: cols),
                                  spacing: 20) {
                            ForEach(store.results) { t in
                                StoreCard(theme: t, store: store, app: app, selected: store.selection == t.id)
                                    .id(t.id)
                            }
                        }
                    }
                    .padding(20)
                }
                .onChange(of: store.selection) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
            .onAppear { store.columns = cols }
            .onChange(of: cols) { _, c in store.columns = c }
        }
    }

    private var caption: String {
        let n = store.results.count
        let what = "\(n) theme\(n == 1 ? "" : "s")"
        if store.isSearching { return "\(what) matching “\(store.query.trimmingCharacters(in: .whitespaces))”".uppercased() }
        return what.uppercased()
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(.tertiary)
            Text(store.isSearching ? "No theme matches “\(store.query)”." : "Nothing here yet.").foregroundStyle(.secondary)
            if store.isSearching && store.section.scope != .all {
                Button("Search All Themes") { store.section = .all }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }
}

// MARK: - card

/// One theme: a picture of its desktop scene, name, collection / author, and Install,
/// Installed ✓ or (on hover) Remove. Click for its page; p for the large preview.
@MainActor
struct StoreCard: View {
    let theme: Theme
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel
    var selected = false
    /// On Discover a card knows its row, so a click selects the right copy.
    var row: Int?
    @State private var hovering = false

    var body: some View {
        let installed = app.isInstalled(theme)
        VStack(alignment: .leading, spacing: 8) {
            SceneThumbnail(theme: theme, renderWidth: 280)
                .overlay(alignment: .topLeading) {
                    if theme.id == app.currentID {
                        Text("IN USE").font(.system(size: 9, weight: .bold)).tracking(0.5)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Capsule().fill(.black.opacity(0.55))).foregroundStyle(.white)
                            .padding(7)
                    }
                }
                .shadow(color: .black.opacity(hovering ? 0.28 : 0.14), radius: hovering ? 9 : 4, y: hovering ? 4 : 2)
                .scaleEffect(hovering ? 1.015 : 1)
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(theme.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                StoreInstallButton(theme: theme, store: store, app: app, installed: installed, cardHovered: hovering)
            }
            .padding(.horizontal, 2)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.16) : hovering ? Color.primary.opacity(0.045) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.9) : .clear, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture {
            store.selection = theme.id
            if let row { store.selectionRow = row }
            store.openDetail(theme.id, order: row == nil ? nil : store.shelves[safe: row! - 1]?.themes.map(\.id))
        }
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .contextMenu { StoreThemeMenu(theme: theme, store: store, app: app) }
        .help(theme.name + (installed ? " (installed)" : "") + ": click for details, P for the large preview")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(theme.name), \(subtitle)\(installed ? ", installed" : "")")
    }

    private var subtitle: String {
        let c = StoreIndex.collection(of: theme)
        if let a = theme.meta.author, !a.isEmpty, a != c { return "\(c) · \(a)" }
        return "\(c) · \(theme.isLight ? "Light" : "Dark")"
    }
}

/// Install (a filled pill), Installed ✓, or Remove while the card is hovered.
@MainActor
struct StoreInstallButton: View {
    let theme: Theme
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel
    let installed: Bool
    var cardHovered = false
    var large = false

    var body: some View {
        let refusal = app.removeRefusals[theme.id]
        let synthetic = store.isSynthetic(theme)
        Group {
            if !installed {
                Button { store.primaryAction(theme) } label: {
                    Text("Install").font(.system(size: large ? 13 : 11, weight: .bold))
                        .padding(.horizontal, large ? 18 : 11).padding(.vertical, large ? 6 : 4)
                        .foregroundStyle(.white)
                        .background(Capsule().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .opacity(synthetic ? 0.5 : 1)
                .help(synthetic ? "A test theme; it can't be installed" : "Add \(theme.name) to the picker")
            } else if cardHovered && theme.origin != .user {
                Button { app.remove(theme.id) } label: {
                    Text("Remove").font(.system(size: large ? 13 : 11, weight: .semibold))
                        .padding(.horizontal, large ? 16 : 10).padding(.vertical, large ? 6 : 4)
                        .foregroundStyle(refusal == nil ? Color.red : Color.secondary)
                        .background(Capsule().fill(Color.red.opacity(refusal == nil ? 0.13 : 0.05)))
                }
                .buttonStyle(.plain)
                .disabled(refusal != nil)
                .help(refusal ?? "Hide \(theme.name) from the picker; nothing is deleted")
            } else {
                Label("Installed", systemImage: "checkmark")
                    .font(.system(size: large ? 13 : 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, large ? 14 : 8).padding(.vertical, large ? 6 : 4)
                    .background(Capsule().fill(.quaternary.opacity(0.6)))
                    .help(theme.origin == .user ? "One of your own themes: always in the picker" : (refusal ?? "In the picker"))
            }
        }
        .fixedSize()
    }
}

/// The context menu of a theme in the Store.
@MainActor
struct StoreThemeMenu: View {
    let theme: Theme
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel

    var body: some View {
        let installed = app.isInstalled(theme)
        Button("Show Details") { store.openDetail(theme.id) }
        Button("Large Preview") { store.openLargePreview(theme.id) }
        Divider()
        if store.isSynthetic(theme) {
            Text("Test theme (UTHEME_STORE_SYNTHETIC)")
        } else {
            if installed {
                Button("Apply") { app.apply(theme) }
            } else {
                Button("Install") { app.install(theme.id) }
            }
            Button("Try for 10 Seconds") { app.tryTheme(theme) }
            if installed {
                Button(app.config.favorites.contains(theme.id) ? "Remove from Favourites" : "Add to Favourites") { app.toggleFavorite(theme) }
                if theme.origin == .builtin {
                    Button("Remove from Picker") { app.remove(theme.id) }
                        .disabled(app.removeRefusals[theme.id] != nil)
                }
            }
            Divider()
            Button("Copy Share Code") { app.copyShareCode(theme) }
            Button("Open in Studio") { AppDelegate.shared?.showStudio(.theme(theme)) }
            if let url = StoreIndex.sourceURL(theme) {
                Button("Open Source Page") { NSWorkspace.shared.open(url) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([theme.directory]) }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Discover

@MainActor
struct StoreDiscover: View {
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    if let hero = store.hero {
                        StoreHero(theme: hero, store: store, app: app, selected: store.selection == hero.id && store.selectionRow == 0)
                            .id("row0")
                    }
                    ForEach(Array(store.shelves.enumerated()), id: \.element.id) { i, shelf in
                        StoreShelfView(shelf: shelf, row: i + 1, store: store, app: app)
                            .id("row\(i + 1)")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            .onChange(of: store.selectionRow) { _, r in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("row\(r)", anchor: r == 0 ? .top : .center) }
            }
        }
    }
}

/// The banner: one featured theme's desktop, large, with its name and actions.
@MainActor
struct StoreHero: View {
    let theme: Theme
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel
    var selected = false
    @State private var wallpaper: NSImage?

    var body: some View {
        let scene = ScenePalette(theme: theme)
        let installed = app.isInstalled(theme)
        GeometryReader { geo in
            let shotH = geo.size.height - 56
            let shotW = shotH * SceneCanvas.size.width / SceneCanvas.size.height
            let roomForShot = geo.size.width - shotW - 40 >= 360
            ZStack(alignment: .leading) {
                // Backdrop: the theme's desktop picture (or its colour blooms), softened.
                SceneFill(size: geo.size) { SceneWallpaper(scene: scene, image: wallpaper) }
                    .blur(radius: 18)
                    .overlay(Color(scene.background).opacity(0.35))
                LinearGradient(stops: [.init(color: Color(scene.background).opacity(0.95), location: 0),
                                       .init(color: Color(scene.background).opacity(0.7), location: 0.4),
                                       .init(color: Color(scene.background).opacity(0.1), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                if roomForShot {
                    // The whole desktop, as a screenshot on the right.
                    SceneCanvas(scene: scene, page: .desktop, themeName: theme.name, wallpaper: wallpaper)
                        .frame(width: SceneCanvas.size.width, height: SceneCanvas.size.height)
                        .scaleEffect(shotH / SceneCanvas.size.height, anchor: .topLeading)
                        .frame(width: shotW, height: shotH, alignment: .topLeading)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 28)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("THEME OF THE DAY").font(.system(size: 11, weight: .bold)).tracking(1.2)
                        .foregroundStyle(Color(scene.accent))
                    Text(theme.name).font(.system(size: 34, weight: .bold)).foregroundStyle(Color(scene.brightText))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(byline).font(.system(size: 13)).foregroundStyle(Color(scene.dimText)).lineLimit(2)
                    HStack(spacing: 4) {
                        ForEach(Array(theme.palette.ansi.prefix(8).enumerated()), id: \.offset) { _, c in
                            Circle().fill(Color(c)).frame(width: 11, height: 11)
                        }
                    }
                    .padding(.vertical, 4)
                    HStack(spacing: 10) {
                        if installed {
                            heroButton(theme.id == app.currentID ? "In Use" : "Apply", filled: true, scene) { app.apply(theme) }
                                .disabled(theme.id == app.currentID)
                        } else {
                            heroButton("Install", filled: true, scene) { store.primaryAction(theme) }
                        }
                        heroButton("Try", filled: false, scene) { store.tryTheme(theme) }
                        heroButton("Details", filled: false, scene) { store.openDetail(theme.id, order: [theme.id]) }
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 30)
                .frame(maxWidth: roomForShot ? geo.size.width - shotW - 60 : geo.size.width, alignment: .leading)
            }
        }
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected ? 2.5 : 0.5))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.openLargePreview(theme.id) }
        .contextMenu { StoreThemeMenu(theme: theme, store: store, app: app) }
        .onAppear(perform: load)
        .onChange(of: theme.id) { _, _ in wallpaper = nil; load() }
    }

    private var byline: String {
        var parts = [StoreIndex.collection(of: theme)]
        if let a = theme.meta.author { parts.append("by \(a)") }
        parts.append(theme.isLight ? "Light" : "Dark")
        return parts.joined(separator: " · ")
    }

    private func heroButton(_ title: String, filled: Bool, _ s: ScenePalette, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16).padding(.vertical, 7)
                .foregroundStyle(filled ? Color(s.onAccent) : Color(s.text))
                .background(Capsule().fill(filled ? Color(s.accent) : Color(s.raised).opacity(0.9)))
                .overlay(Capsule().strokeBorder(Color(s.line), lineWidth: filled ? 0 : 1))
        }
        .buttonStyle(.plain)
    }

    private func load() {
        guard let url = theme.preferredBackground else { return }
        Thumbnails.shared.load(url, maxPixel: 1600) { img in wallpaper = img }
    }
}

/// Scales a fixed-size scene to fill `size` (cropping), anchored at the right.
struct SceneFill<Content: View>: View {
    var size: CGSize
    @ViewBuilder let content: () -> Content

    var body: some View {
        let base = SceneCanvas.size
        let s = max(size.width / base.width, size.height / base.height)
        content()
            .frame(width: base.width, height: base.height)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: base.width * s, height: base.height * s, alignment: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .trailing)
            .clipped()
    }
}

@MainActor
struct StoreShelfView: View {
    let shelf: StoreShelf
    let row: Int
    @ObservedObject var store: StoreModel
    @ObservedObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(shelf.title).font(.title3.bold())
                if let s = shelf.subtitle { Text(s).font(.callout).foregroundStyle(.secondary) }
                Spacer()
                if let target = shelf.seeAll {
                    Button("See All") { store.section = target }
                        .buttonStyle(.link)
                }
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shelf.themes) { t in
                            StoreCard(theme: t, store: store, app: app,
                                      selected: store.selectionRow == row && store.selection == t.id, row: row)
                                .frame(width: 236)
                                .id(t.id)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
                .onChange(of: store.selection) { _, id in
                    guard store.selectionRow == row, let id else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
        }
    }
}
#endif
