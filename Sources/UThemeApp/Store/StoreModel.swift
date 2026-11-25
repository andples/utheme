#if os(macOS)
import AppKit
import Combine
import SwiftUI
import UThemeKit

/// The Store window's sidebar entries.
enum StoreSection: Hashable {
    case discover, all, dark, light, installed, importCode
    case collection(String)

    var title: String {
        switch self {
        case .discover: return "Discover"
        case .all: return "All Themes"
        case .dark: return "Dark"
        case .light: return "Light"
        case .installed: return "Installed"
        case .importCode: return "Import Code"
        case .collection(let c): return c
        }
    }

    var icon: String {
        switch self {
        case .discover: return "sparkles"
        case .all: return "square.grid.2x2"
        case .dark: return "moon"
        case .light: return "sun.max"
        case .installed: return "checkmark.circle"
        case .importCode: return "square.and.arrow.down"
        case .collection: return "books.vertical"
        }
    }

    /// What the grid lists for this section (Discover and Import have no grid).
    var scope: StoreScope? {
        switch self {
        case .all: return .all
        case .dark: return .dark
        case .light: return .light
        case .installed: return .installed
        case .collection(let c): return .collection(c)
        case .discover, .importCode: return nil
        }
    }
}

/// A row on the Discover page.
struct StoreShelf: Identifiable {
    var id: String
    var title: String
    var subtitle: String?
    var themes: [Theme]
    /// "See All" goes here.
    var seeAll: StoreSection?
}

/// The Store window's state, outside the views so its key monitor can drive it (like the
/// picker's `PickerState`): sections, search, sort, the selection, a theme's page and the
/// large preview.
@MainActor
final class StoreModel: ObservableObject {
    let app: AppModel

    @Published var section: StoreSection = .discover {
        didSet {
            guard section != oldValue else { return }
            detailID = nil
            selection = nil
            refresh()
        }
    }
    @Published var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    @Published var sort: StoreSort = StoreSort(rawValue: UserDefaults.standard.string(forKey: "storeSort") ?? "") ?? .name {
        didSet {
            UserDefaults.standard.set(sort.rawValue, forKey: "storeSort")
            refresh()
        }
    }
    @Published private(set) var index = StoreIndex(themes: [])
    /// What the grid shows (the section's themes, searched and sorted).
    @Published private(set) var results: [Theme] = []
    @Published private(set) var shelves: [StoreShelf] = []
    @Published private(set) var hero: Theme?
    /// The selected theme, and on Discover which row it's on (row 0 is the banner).
    @Published var selection: String?
    @Published var selectionRow = 0
    /// The theme page shown over the grid, and its preview page.
    @Published var detailID: String?
    @Published var detailPage: ScenePage = .desktop
    /// Where the theme page was opened from, for ← → (the grid's order, or a shelf).
    private var detailOrder: [String] = []
    struct LargePreview: Equatable {
        var themeID: String
        var page: ScenePage = .desktop
    }
    @Published var largePreview: LargePreview?
    /// The `?` sheet over the large preview.
    @Published var showPreviewHelp = false
    /// Mirrors the search field's focus (set by the view, and by / and ⌘F).
    @Published var searchFocused = false
    /// Import Code's field (kept while you look around the Store).
    @Published var importText = ""
    /// The grid's column count, reported by the view for ↑ ↓.
    var columns = 4

    /// Zoom (⌘+ ⌘− ⌘0, the header slider): the narrowest a grid card may be. Capped at the
    /// card pictures' own size so they stay sharp.
    static let cardWidths: ClosedRange<CGFloat> = 140...StoreCardView.maxWidth
    @Published var cardWidth: CGFloat = {
        let v = UserDefaults.standard.double(forKey: "store.cardWidth")
        return v > 0 ? min(max(CGFloat(v), StoreModel.cardWidths.lowerBound), StoreModel.cardWidths.upperBound) : StoreCardView.minWidth
    }() {
        didSet { UserDefaults.standard.set(Double(cardWidth), forKey: "store.cardWidth") }
    }

    func zoom(_ step: Int) {
        let r = Self.cardWidths
        cardWidth = step == 0 ? StoreCardView.minWidth : min(max(cardWidth + CGFloat(step) * 30, r.lowerBound), r.upperBound)
    }
    /// Seconds the last refresh took (search + sort), for the snapshot harness.
    private(set) var lastRefresh = 0.0

    /// Extra fake themes for testing a big catalog (`UTHEME_STORE_SYNTHETIC=500`).
    let synthetic: [Theme]
    private var cancellables = Set<AnyCancellable>()

    init(app: AppModel, synthetic count: Int? = nil) {
        self.app = app
        let n = count ?? Int(ProcessInfo.processInfo.environment["UTHEME_STORE_SYNTHETIC"] ?? "") ?? 0
        synthetic = n > 0 ? SyntheticCatalog.themes(count: n) : []
        app.$themes.receive(on: RunLoop.main).sink { [weak self] themes in self?.rebuild(themes) }.store(in: &cancellables)
        app.$installedIDs.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, self.section == .installed else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.refresh() } }
        }.store(in: &cancellables)
    }

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// The grid shows: a list section, or search results from Discover / Import.
    var showsGrid: Bool { section.scope != nil || isSearching }

    func theme(_ id: String?) -> Theme? { id.flatMap { index.theme($0) } }
    func isSynthetic(_ t: Theme) -> Bool { t.id.hasPrefix("synthetic-") && !synthetic.isEmpty }
    func isInstalled(_ t: Theme) -> Bool { app.isInstalled(t) }

    private func rebuild(_ themes: [Theme]) {
        index = StoreIndex(themes: themes + synthetic)
        // Pictures for every card, rendered in the background if they aren't on disk yet.
        SceneThumbs.shared.catalogChanged()
        SceneThumbs.shared.fill(themes + synthetic)
        if case .collection(let c) = section, !index.collections.contains(where: { $0.name == c }) { section = .discover }
        hero = index.hero()
        shelves = makeShelves()
        refresh()
    }

    /// The grid's themes for the section, search and sort (Discover's shelves only change
    /// with the catalog, in `rebuild`).
    func refresh() {
        let t0 = CFAbsoluteTimeGetCurrent()
        let scope = section.scope ?? .all
        let new = showsGrid ? index.query(query, scope: scope, sort: sort, installed: app.installedIDs) : []
        if new.map(\.id) != results.map(\.id) { results = new }
        lastRefresh = CFAbsoluteTimeGetCurrent() - t0
        if let s = selection, showsGrid, !results.contains(where: { $0.id == s }) { selection = nil }
    }

    private func makeShelves() -> [StoreShelf] {
        var out: [StoreShelf] = []
        let featured = index.featured(limit: 14).filter { $0.id != hero?.id }
        if !featured.isEmpty {
            out.append(StoreShelf(id: "featured", title: "Featured", subtitle: "Hand-picked to start with", themes: featured, seeAll: .all))
        }
        let recent = index.recentlyAdded(limit: 14)
        if recent.count >= 3 {
            out.append(StoreShelf(id: "new", title: "New", subtitle: "Recently added", themes: recent, seeAll: nil))
        }
        // The hand-made themes from their own projects (Dracula, Nightfox, Solarized…): most
        // of those collections hold one to three themes, too few for a shelf each.
        let big: Set<String> = [StoreIndex.defaultCollection, StoreIndex.userCollection, "Base16", "Base24"]
        let popular = index.query(sort: .name).filter { !big.contains(StoreIndex.collection(of: $0)) }
        if popular.count >= 3 {
            let projects = Set(popular.map { StoreIndex.collection(of: $0) }).count
            out.append(StoreShelf(id: "popular", title: "Well-Known Themes",
                                  subtitle: "\(popular.count) themes from \(projects) projects",
                                  themes: Array(popular.prefix(24)), seeAll: nil))
        }
        for c in index.collections where c.count >= 4 || (c.name == StoreIndex.userCollection && c.count > 0) {
            let themes = index.query(scope: .collection(c.name), sort: .name)
            out.append(StoreShelf(id: "c:" + c.name, title: c.name,
                                  subtitle: "\(c.count) theme\(c.count == 1 ? "" : "s")",
                                  themes: Array(themes.prefix(14)), seeAll: .collection(c.name)))
        }
        let light = index.query(scope: .light, sort: .name)
        if light.count >= 3 {
            out.append(StoreShelf(id: "light", title: "For Light Mode", subtitle: "\(light.count) light themes",
                                  themes: Array(light.prefix(14)), seeAll: .light))
        }
        return out
    }

    /// Discover's rows for the keyboard: the banner, then each shelf.
    private var discoverRows: [[String]] {
        [hero.map { [$0.id] } ?? []] + shelves.map { $0.themes.map(\.id) }
    }

    // MARK: - actions

    func openDetail(_ id: String, order: [String]? = nil) {
        guard theme(id) != nil else { return }
        detailOrder = order ?? (showsGrid ? results.map(\.id) : discoverRows.flatMap { $0 })
        selection = id
        detailPage = .desktop
        searchFocused = false
        withAnimation(.easeOut(duration: 0.18)) { detailID = id }
    }

    func closeDetail() {
        guard let id = detailID else { return }
        selection = id
        withAnimation(.easeOut(duration: 0.18)) { detailID = nil }
    }

    func stepDetail(_ delta: Int) {
        guard let id = detailID else { return }
        let order = detailOrder.isEmpty ? [id] : detailOrder
        let i = order.firstIndex(of: id) ?? 0
        let next = order[((i + delta) % order.count + order.count) % order.count]
        detailID = next
        selection = next
    }

    func setDetailPage(_ p: ScenePage) {
        guard detailPage != p else { return }
        withAnimation(.easeInOut(duration: 0.2)) { detailPage = p }
    }

    func openLargePreview(_ id: String? = nil) {
        guard let id = id ?? detailID ?? selection, theme(id) != nil else { return }
        if detailID == nil { detailOrder = showsGrid ? results.map(\.id) : (discoverRows.first { $0.contains(id) } ?? [id]) }
        searchFocused = false
        largePreview = LargePreview(themeID: id, page: detailID == id ? detailPage : .desktop)
    }

    func closeLargePreview() {
        guard let lp = largePreview else { return }
        showPreviewHelp = false
        selection = lp.themeID
        if detailID != nil { detailID = lp.themeID; detailPage = lp.page }
        largePreview = nil
    }

    /// s in the large preview: a random theme from the ones ← → walk through.
    func randomLargePreview() {
        guard var lp = largePreview, let id = Engine.randomPick(detailOrder, excluding: lp.themeID) else { return }
        lp.themeID = id
        largePreview = lp
    }

    func stepLargePreview(_ delta: Int) {
        guard var lp = largePreview else { return }
        let order = detailOrder.isEmpty ? [lp.themeID] : detailOrder
        let i = order.firstIndex(of: lp.themeID) ?? 0
        lp.themeID = order[((i + delta) % order.count + order.count) % order.count]
        largePreview = lp
    }

    func setLargePreviewPage(_ p: ScenePage) {
        guard largePreview != nil, largePreview?.page != p else { return }
        withAnimation(.easeInOut(duration: 0.22)) { largePreview?.page = p }
    }

    /// Return: install a theme that isn't yet; apply one that is.
    func primaryAction(_ t: Theme) {
        guard !isSynthetic(t) else { return app.flash("A test theme (UTHEME_STORE_SYNTHETIC); it can't be installed") }
        if isInstalled(t) { app.apply(t) } else { app.install(t.id) }
    }

    func tryTheme(_ t: Theme) {
        guard !isSynthetic(t) else { return app.flash("A test theme (UTHEME_STORE_SYNTHETIC); it can't be tried") }
        app.tryTheme(t)
    }

    // MARK: - keys

    /// Handles a key-down in the Store window; false lets it through (typing, buttons).
    func handle(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        let chars = e.charactersIgnoringModifiers ?? ""
        let code = e.keyCode
        let esc = code == 53, ret = code == 36 || code == 76, space = code == 49
        let up = code == 126, down = code == 125, left = code == 123, right = code == 124

        if mods == .command || mods == [.command, .shift] {
            switch chars {
            case "=", "+": zoom(1); return true
            case "-": zoom(-1); return true
            case "0": zoom(0); return true
            default: break
            }
        }
        if mods == .command {
            switch chars {
            case "f": searchFocused = true; return true
            case "c" where !searchFocused && section != .importCode:
                if let t = theme(largePreview?.themeID ?? detailID ?? selection) { app.copyShareCode(t); return true }
                return false
            default: return false
            }
        }

        if let lp = largePreview {
            // The `?` sheet: any key closes it (? and esc do nothing else).
            if showPreviewHelp {
                withAnimation(.easeOut(duration: 0.15)) { showPreviewHelp = false }
                if esc || chars == "?" { return true }
            }
            guard mods.isEmpty else { return true }
            if chars == "?" { withAnimation(.easeOut(duration: 0.15)) { showPreviewHelp = true }; return true }
            if chars == "s" { randomLargePreview(); return true }
            if esc || chars == "p" || chars == "P" || chars == "q" { closeLargePreview(); return true }
            if left || chars == "h" { stepLargePreview(-1); return true }
            if right || chars == "l" { stepLargePreview(1); return true }
            if up || chars == "k" { if let p = ScenePage(rawValue: lp.page.rawValue - 1) { setLargePreviewPage(p) }; return true }
            if down || chars == "j" { if let p = ScenePage(rawValue: lp.page.rawValue + 1) { setLargePreviewPage(p) }; return true }
            if ["1", "2", "3"].contains(chars) { setLargePreviewPage(ScenePage(rawValue: Int(chars)! - 1) ?? .desktop); return true }
            if ret || space, let t = theme(lp.themeID) {
                if isSynthetic(t) { primaryAction(t) } else { app.apply(t) }
                return true
            }
            if chars == "t", let t = theme(lp.themeID) { tryTheme(t); return true }
            return true
        }

        if searchFocused {
            if esc {
                if isSearching { query = "" } else { searchFocused = false }
                return true
            }
            if down || ret || code == 48 {
                searchFocused = false
                if showsGrid, selection == nil { selection = results.first?.id }
                return true
            }
            return false
        }

        // Import page: its field and buttons take the keys; esc goes back to Discover.
        if section == .importCode && !isSearching {
            if esc && mods.isEmpty && !(NSApp.keyWindow?.firstResponder is NSTextView) { section = .discover; return true }
            return false
        }

        guard mods.isEmpty || mods == .control else { return false }

        if let id = detailID {
            if esc || code == 51 || chars == "q" { closeDetail(); return true }
            if left || chars == "h" { stepDetail(-1); return true }
            if right || chars == "l" { stepDetail(1); return true }
            if up || chars == "k" { if let p = ScenePage(rawValue: detailPage.rawValue - 1) { setDetailPage(p) }; return true }
            if down || chars == "j" { if let p = ScenePage(rawValue: detailPage.rawValue + 1) { setDetailPage(p) }; return true }
            if ["1", "2", "3"].contains(chars) { setDetailPage(ScenePage(rawValue: Int(chars)! - 1) ?? .desktop); return true }
            if chars == "p" || chars == "P" { openLargePreview(id); return true }
            if let t = theme(id) {
                if ret || space { primaryAction(t); return true }
                if chars == "t" { tryTheme(t); return true }
                if chars == "e", !isSynthetic(t) { AppDelegate.shared?.showStudio(.theme(t)); return true }
            }
            if chars == "/" { searchFocused = true; return true }
            return false
        }

        if esc {
            if isSearching { query = "" }
            else if selection != nil { selection = nil }
            else { NSApp.keyWindow?.performClose(nil) }
            return true
        }
        switch chars {
        case "/": searchFocused = true; return true
        case "[": stepSection(-1); return true
        case "]": stepSection(1); return true
        default: break
        }
        if left || chars == "h" { move(dx: -1); return true }
        if right || chars == "l" { move(dx: 1); return true }
        if up || chars == "k" { move(dy: -1); return true }
        if down || chars == "j" { move(dy: 1); return true }
        guard let t = theme(selection) else {
            if ret || space { move(dx: 1); return true }
            return false
        }
        if chars == "p" || chars == "P" { openLargePreview(t.id); return true }
        if ret || space { primaryAction(t); return true }
        switch chars {
        case "o", "i": openDetail(t.id); return true
        case "t": tryTheme(t); return true
        case "e": if !isSynthetic(t) { AppDelegate.shared?.showStudio(.theme(t)) }; return true
        default: return false
        }
    }

    /// The sidebar's order, for [ and ].
    var sections: [StoreSection] {
        [.discover, .all, .dark, .light, .installed] + index.collections.map { .collection($0.name) } + [.importCode]
    }

    func stepSection(_ d: Int) {
        let all = sections
        let i = all.firstIndex(of: section) ?? 0
        section = all[(i + d + all.count) % all.count]
    }

    private func move(dx: Int = 0, dy: Int = 0) {
        if showsGrid {
            let ids = results.map(\.id)
            guard !ids.isEmpty else { return }
            guard let s = selection, let i = ids.firstIndex(of: s) else { selection = ids.first; return }
            let n = i + dx + dy * max(1, columns)
            selection = ids[min(max(0, n), ids.count - 1)]
            return
        }
        // Discover: ← → along a row, ↑ ↓ between rows (keeping roughly the same place).
        let rows = discoverRows
        guard !rows.isEmpty else { return }
        guard let s = selection, rows.indices.contains(selectionRow), let i = rows[selectionRow].firstIndex(of: s) else {
            selectionRow = rows.firstIndex { !$0.isEmpty } ?? 0
            selection = rows[selectionRow].first
            return
        }
        if dx != 0 {
            let row = rows[selectionRow]
            selection = row[min(max(0, i + dx), row.count - 1)]
        } else {
            var r = selectionRow + dy
            while rows.indices.contains(r) && rows[r].isEmpty { r += dy }
            guard rows.indices.contains(r) else { return }
            selectionRow = r
            selection = rows[r][min(i, rows[r].count - 1)]
        }
    }
}
#endif
