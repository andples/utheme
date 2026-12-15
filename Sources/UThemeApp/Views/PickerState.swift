#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// What a dragged theme can be dropped on.
enum PickerTarget: Equatable {
    case theme(String)
    case folder(String)
}

/// The picker's state, kept outside the view so the key monitor in AppDelegate can drive it:
/// arrows and vim motions move, ⏎ applies or opens a folder, / searches, p opens the large
/// preview, s applies a random theme, ? shows every key (KeyHelp), esc backs out a level and
/// then closes.
@MainActor
final class PickerState: ObservableObject {
    enum Field: Hashable { case search, rename }

    /// A closed folder being renamed in place on its card (r), by name.
    @Published var renamingCard: String?
    /// Set by esc while renaming: drop the typed name instead of saving it.
    @Published var renameCancelled = false

    static let storeCardID = "+get-themes"
    static let folderPrefix = "folder:"
    /// 4 columns beside the detail column, 6 when the preview is hidden (more themes).
    var columnCount: Int { showPreview ? 4 : 6 }

    let model: AppModel
    @Published var query = ""
    @Published var filter: ModeFilter = .all
    @Published var selection: String?
    /// The folder shown open, or nil for the main grid.
    @Published var openFolder: String?
    /// The text field with keyboard focus, mirrored from the view's FocusState.
    @Published var focus: Field?
    /// Theme being dragged, and what it hovers over (drives the merge highlight).
    @Published var dragging: String?
    @Published var dropTarget: PickerTarget?
    /// The code preview's language (L cycles it; Settings → General).
    @Published var previewLanguage: PreviewLanguage = .saved {
        didSet { UserDefaults.standard.set(previewLanguage.rawValue, forKey: PreviewLanguage.defaultsKey) }
    }
    /// The folder under the mouse, for the detail column (themes use model.hovered).
    @Published var hoveredFolder: String?

    /// The large live preview (p, or a click on the detail column's code): which theme
    /// and which page. Nil while the grid shows.
    struct LargePreview: Equatable {
        var themeID: String
        var page: ScenePage = .desktop
    }
    @Published var largePreview: LargePreview?

    /// Opens the large preview on page 1, for `id` or what the detail column shows.
    func openLargePreview(_ id: String? = nil) {
        var target = id
        if target == nil, case .theme(let t)? = subject { target = t.id }
        guard let target, model.theme(target) != nil else { return }
        if focus != nil { focus = nil }
        if showHelp { showHelp = false }
        selection = target
        clearHover()
        // Its own window (Dock, ⌘-Tab), not the floating picker panel.
        var order = navigable.filter { model.theme($0) != nil }
        // In a closed folder, or filtered out: walk every installed theme instead.
        if !order.contains(target) { order = model.installedThemes.map(\.id) }
        AppDelegate.shared?.showPreviewWindow(themeID: target, order: order, language: previewLanguage)
    }

    func closeLargePreview() {
        guard let lp = largePreview else { return }
        showHelp = false
        selection = lp.themeID   // back on the grid where the preview ended
        clearHover()
        largePreview = nil
        AppDelegate.shared?.setPickerExpanded(false)
    }

    /// The themes ← → walk through: the grid's order (open drawer included, search and the
    /// light/dark filter respected); every installed theme if the shown one isn't in it.
    var previewOrder: [String] {
        let shown = navigable.filter { model.theme($0) != nil }
        if let id = largePreview?.themeID, !shown.contains(id) { return model.installedThemes.map(\.id) }
        return shown.isEmpty ? model.installedThemes.map(\.id) : shown
    }

    func stepPreviewTheme(_ delta: Int) {
        guard var lp = largePreview else { return }
        let order = previewOrder
        guard !order.isEmpty else { return }
        let i = order.firstIndex(of: lp.themeID) ?? 0
        lp.themeID = order[((i + delta) % order.count + order.count) % order.count]
        largePreview = lp
        selection = lp.themeID
    }

    func setPreviewPage(_ page: ScenePage) {
        guard largePreview != nil, largePreview?.page != page else { return }
        withAnimation(.easeInOut(duration: 0.22)) { largePreview?.page = page }
    }

    func stepPreviewPage(_ delta: Int) {
        guard let lp = largePreview, let p = ScenePage(rawValue: lp.page.rawValue + delta) else { return }
        setPreviewPage(p)
    }

    /// Keys while the large preview shows: ← → themes, ↑ ↓ pages (1–3 jump), ⏎ or space
    /// apply, t tries, s a random theme, ? the keys, p or esc go back to the picker.
    private func handlePreview(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        let chars = e.charactersIgnoringModifiers ?? ""
        let code = e.keyCode
        if mods == .command {
            switch chars {
            case "w": AppDelegate.shared?.closePicker()
            case "q": NSApp.terminate(nil)
            case "z": model.undo()
            default: return false
            }
            return true
        }
        // The `?` sheet over the preview: any key closes it (? and esc do nothing else).
        if showHelp {
            withAnimation(.easeOut(duration: 0.15)) { showHelp = false }
            if code == 53 || chars == "?" { return true }
        }
        guard mods.isEmpty else { return true }
        switch code {
        case 53: closeLargePreview(); return true                  // esc
        case 123: stepPreviewTheme(-1); return true                // ←
        case 124: stepPreviewTheme(1); return true                 // →
        case 126: stepPreviewPage(-1); return true                 // ↑
        case 125: stepPreviewPage(1); return true                  // ↓
        case 36, 76, 49:                                            // ⏎, space
            if let t = model.theme(largePreview?.themeID) { model.apply(t) }
            return true
        default: break
        }
        switch chars {
        case "h": stepPreviewTheme(-1)
        case "l": stepPreviewTheme(1)
        case "k": stepPreviewPage(-1)
        case "j": stepPreviewPage(1)
        case "1", "2", "3": setPreviewPage(ScenePage(rawValue: Int(chars)! - 1) ?? .desktop)
        case "t": if let t = model.theme(largePreview?.themeID) { model.tryTheme(t) }
        case "L": previewLanguage = previewLanguage.next
        case "s": randomPreviewTheme()
        case "?": withAnimation(.easeOut(duration: 0.15)) { showHelp = true }
        case "p", "P", "q": closeLargePreview()
        default: break
        }
        return true
    }

    /// Keyboard movement wins over the mouse: forget what's hovered.
    func clearHover() {
        model.hovered = nil
        hoveredFolder = nil
    }

    /// What the detail column shows: what's hovered, else the selection, else the
    /// current theme. A folder shows itself, not the current theme.
    enum Subject: Equatable {
        case theme(Theme)
        case folder(ThemeFolder)
    }

    var subject: Subject? {
        if let t = model.hovered { return .theme(t) }
        if let name = hoveredFolder, let f = folders.first(where: { $0.name == name }) { return .folder(f) }
        if let sel = selection, sel.hasPrefix(Self.folderPrefix),
           let f = folders.first(where: { $0.name == String(sel.dropFirst(Self.folderPrefix.count)) }) { return .folder(f) }
        if let t = selectedTheme ?? model.currentTheme ?? model.themes.first { return .theme(t) }
        return nil
    }

    /// The `?` cheat sheet over the grid.
    @Published var showHelp = false
    @Published var showPreview: Bool {
        didSet { UserDefaults.standard.set(showPreview, forKey: "pickerShowPreview") }
    }

    init(model: AppModel) {
        self.model = model
        showPreview = UserDefaults.standard.object(forKey: "pickerShowPreview") as? Bool ?? true
    }

    /// Each time the picker opens: everything shown, the current theme selected.
    func reset() {
        query = ""
        filter = .all
        openFolder = nil
        focus = nil
        dragging = nil
        dropTarget = nil
        hoveredFolder = nil
        largePreview = nil
        selection = model.currentID
        if previewLanguage != .saved { previewLanguage = .saved }  // Settings may have changed it
    }

    // MARK: - what's shown

    private func matches(_ t: Theme) -> Bool {
        switch filter {
        case .all: return true
        case .dark: return !t.isLight
        case .light: return t.isLight
        }
    }

    /// Search hits across every installed theme, folders included.
    var searchResults: [Theme] { ThemeSearch.filter(model.installedThemes, query: query, mode: filter) }

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Installed themes not in any folder, filtered by light/dark.
    var looseThemes: [Theme] {
        let filed = Set(model.config.folders.flatMap(\.themes))
        return model.installedThemes.filter { !filed.contains($0.id) && matches($0) }
    }

    /// Folders always show; the light/dark filter applies to what's inside.
    var folders: [ThemeFolder] { model.config.folders }

    func contents(of folder: String) -> [Theme] {
        guard let f = folders.first(where: { $0.name == folder }) else { return [] }
        return f.themes.compactMap { id in model.theme(id) }.filter { model.isInstalled($0) && matches($0) }
    }

    /// Every folder member regardless of filter (for the folder icon's count).
    func allContents(of folder: String) -> [Theme] {
        guard let f = folders.first(where: { $0.name == folder }) else { return [] }
        return f.themes.compactMap { id in model.theme(id) }.filter { model.isInstalled($0) }
    }

    /// One line of the grid: a row of cards, or an open folder's drawer under the row
    /// holding the folder, with the folder's themes in rows of their own.
    enum Line: Identifiable {
        case items([String])
        case drawer(folder: String, column: Int, rows: [[String]])
        var id: String {
            switch self {
            case .items(let ids): return "row:" + (ids.first ?? "")
            case .drawer(let f, _, _): return "drawer:" + f
            }
        }
    }

    private func chunk(_ ids: [String]) -> [[String]] {
        stride(from: 0, to: ids.count, by: columnCount).map { Array(ids[$0..<min($0 + columnCount, ids.count)]) }
    }

    /// The grid, line by line. An open folder splits the grid after its row, so the rows
    /// below slide down to make room and its themes join the list.
    var lines: [Line] {
        if isSearching { return chunk(searchResults.map(\.id)).map(Line.items) }
        let top = folders.map { Self.folderPrefix + $0.name } + looseThemes.map(\.id) + [Self.storeCardID]
        var out: [Line] = []
        for row in chunk(top) {
            out.append(.items(row))
            if let open = openFolder, let col = row.firstIndex(of: Self.folderPrefix + open) {
                out.append(.drawer(folder: open, column: col, rows: chunk(contents(of: open).map(\.id))))
            }
        }
        return out
    }

    /// The keyboard's rows: drawer rows count as rows of the grid.
    var navRows: [[String]] {
        lines.flatMap { line -> [[String]] in
            switch line {
            case .items(let ids): return [ids]
            case .drawer(_, _, let rows): return rows
            }
        }
    }

    /// The ids the keyboard moves through, in grid order.
    var navigable: [String] { navRows.flatMap { $0 } }

    var selectedTheme: Theme? { model.theme(selection) }

    // MARK: - actions

    /// Opens a folder, or closes it if it's the open one (⏎, space or o on the folder).
    /// The cursor stays on the folder; j moves down into its themes.
    func open(folder name: String) {
        if openFolder == name { closeFolder(); return }
        if focus == .rename { focus = nil }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { openFolder = name }
        selection = Self.folderPrefix + name
        clearHover()
    }

    func closeFolder() {
        guard let name = openFolder else { return }
        if focus == .rename { focus = nil }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { openFolder = nil }
        selection = Self.folderPrefix + name
    }

    func togglePreview() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { showPreview.toggle() }
    }

    func cycleFilter() {
        let all = ModeFilter.allCases
        filter = all[((all.firstIndex(of: filter) ?? 0) + 1) % all.count]
        if let s = selection, !navigable.contains(s) { selection = navigable.first }
    }

    func activate(_ id: String?, trial: Bool = false) {
        guard let id else { return }
        if id == Self.storeCardID { AppDelegate.shared?.showStore(); return }
        if id.hasPrefix(Self.folderPrefix) { open(folder: String(id.dropFirst(Self.folderPrefix.count))); return }
        guard let t = model.theme(id) else { return }
        if focus == .search { focus = nil }
        selection = id
        if trial || NSEvent.modifierFlags.contains(.option) { model.tryTheme(t) } else { model.apply(t) }
    }

    /// Up or down a row, keeping the column (clamped to a shorter row).
    private func moveRow(_ delta: Int) {
        let rows = navRows
        guard !rows.isEmpty else { return }
        guard let r = rows.firstIndex(where: { $0.contains(selection ?? "") }),
              let c = rows[r].firstIndex(of: selection ?? "") else { selection = rows[0].first; return }
        let nr = max(0, min(rows.count - 1, r + delta))
        selection = rows[nr][min(c, rows[nr].count - 1)]
        clearHover()
    }

    private func move(_ delta: Int) {
        let list = navigable
        guard !list.isEmpty else { return }
        let idx = list.firstIndex { $0 == selection } ?? -1
        selection = list[max(0, min(list.count - 1, idx < 0 ? 0 : idx + delta))]
        clearHover()
    }

    private func jump(toEnd: Bool) {
        selection = toEnd ? navigable.last : navigable.first
        clearHover()
    }

    // MARK: - key actions

    private var selectedFolder: String? {
        guard let s = selection, s.hasPrefix(Self.folderPrefix) else { return nil }
        return String(s.dropFirst(Self.folderPrefix.count))
    }

    private func copyCode() {
        if let t = selectedTheme { model.copyShareCode(t) }
    }

    /// r: rename the folder under the cursor right on its card (it stays closed), or the
    /// open one in its drawer. ⏎ saves, esc cancels.
    private func renameFolder() {
        guard let name = selectedFolder ?? openFolder else { return }
        renameFolderNamed(name)
    }

    func renameFolderNamed(_ name: String) {
        renameCancelled = false
        renamingCard = openFolder == name ? nil : name
        focus = .rename
    }

    /// x: take the theme under the cursor out of its folder.
    private func removeFromFolder() {
        guard let t = selectedTheme, let f = model.config.folder(of: t.id) else { return }
        let last = f.themes.count <= 1
        model.unfile(t.id)
        if last, openFolder == f.name { withAnimation { openFolder = nil } }
    }

    /// X: dissolve the folder under the cursor (or the open one); its themes go back to the grid.
    private func ungroup() {
        guard let name = selectedFolder ?? openFolder else { return }
        ungroupFolder(name)
    }

    func ungroupFolder(_ name: String) {
        if hoveredFolder == name { hoveredFolder = nil }
        if openFolder == name { withAnimation { openFolder = nil } }
        model.deleteFolder(name)
        selection = nil
    }

    /// s, or the dice by the filter: apply a random theme from what the picker shows (the
    /// search and the light / dark filter respected, folders' themes included), never the
    /// current one. Applies like ⏎.
    func applyRandom() {
        guard let id = Engine.randomPick(searchResults.map(\.id), excluding: model.currentID),
              let t = model.theme(id) else { return model.flash("No other theme to pick") }
        if focus == .search { focus = nil }
        // A theme in a closed folder isn't on the grid: leave the cursor where it is.
        if navigable.contains(id) { selection = id; clearHover() }
        model.apply(t)
    }

    /// s in the large preview: show a random theme from the ones ← → walk through.
    func randomPreviewTheme() {
        guard var lp = largePreview, let id = Engine.randomPick(previewOrder, excluding: lp.themeID) else { return }
        lp.themeID = id
        largePreview = lp
        selection = id
    }

    // MARK: - keys

    /// Handles a key-down while the picker is open; false lets it through (typing in a field).
    func handle(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        let chars = e.charactersIgnoringModifiers ?? ""
        let code = e.keyCode
        let esc = code == 53, ret = code == 36 || code == 76, delete = code == 51
        let up = code == 126, down = code == 125, left = code == 123, right = code == 124

        if largePreview != nil { return handlePreview(e) }

        // The cheat sheet: any key closes it (and ? or esc do nothing else).
        if showHelp {
            withAnimation(.easeOut(duration: 0.15)) { showHelp = false }
            if esc || chars == "?" { return true }
        }

        if mods == .command {
            switch chars {
            case "p": togglePreview()
            case "f": focus = .search
            case "z": model.undo()
            case ",": AppDelegate.shared?.showSettings()
            case "n": AppDelegate.shared?.showMaker()
            case "e": if let t = selectedTheme { AppDelegate.shared?.showStudio(.theme(t)) }
            case "c": copyCode()
            case "i": AppDelegate.shared?.showStore()
            case "1", "2", "3", "4", "5":
                let tabs = SettingsView.Tab.allCases
                AppDelegate.shared?.showSettings(tab: tabs[min(tabs.count - 1, Int(chars)! - 1)])
            case "q": NSApp.terminate(nil)
            case "w": AppDelegate.shared?.closePicker()
            default: return false
            }
            return true
        }

        // Typing in a text field: only the keys that leave it, or that move the grid.
        if let field = focus {
            if esc {
                if field == .rename { renameCancelled = true }
                if field == .search && !query.isEmpty { query = "" }
                else if field == .search { AppDelegate.shared?.closePicker() }
                focus = nil
                return true
            }
            if field == .rename { return false }
            // ? in an empty search field opens the keys instead of typing; with a search
            // typed it's just a character of the search.
            if chars == "?" && query.isEmpty {
                focus = nil
                withAnimation(.easeOut(duration: 0.15)) { showHelp = true }
                return true
            }
            if down || (mods == .control && chars == "n") { focus = nil; moveRow(1); return true }
            if up || (mods == .control && chars == "p") { moveRow(-1); return true }
            if code == 48 { focus = nil; return true }  // tab: back to the grid
            if ret {
                // Done typing: leave the field with the results kept, so the mouse or
                // hjkl pick from them. A second ⏎ applies the selection.
                if !navigable.contains(selection ?? "") { selection = navigable.first }
                focus = nil
                return true
            }
            return false
        }

        if !mods.isEmpty && mods != .control { return false }
        if esc || chars == "q" {
            if openFolder != nil { closeFolder() }
            else if isSearching { query = "" }
            else { AppDelegate.shared?.closePicker() }
            return true
        }
        if delete { if openFolder != nil { closeFolder() } else if isSearching { query.removeLast() }; return true }
        if left || chars == "h" { move(-1); return true }
        if right || chars == "l" { move(1); return true }
        if down || chars == "j" { moveRow(1); return true }
        if up || chars == "k" { moveRow(-1); return true }
        if mods == .control && chars == "d" { moveRow(3); return true }
        if mods == .control && chars == "u" { moveRow(-3); return true }
        switch chars {
        case "g": jump(toEnd: false); return true
        case "G": jump(toEnd: true); return true
        case "/": focus = .search; return true
        case "p", "P":
            // p: the large preview of the selected theme (⌘P shows / hides the detail column).
            if mods.isEmpty { openLargePreview() }
            return true
        case "\t": cycleFilter(); return true
        case "t": activate(selection, trial: true); return true
        case "f": if let t = selectedTheme { model.toggleFavorite(t) }; return true
        case "o": activate(selection); return true
        case "L": previewLanguage = previewLanguage.next; return true
        case "?": withAnimation(.easeOut(duration: 0.15)) { showHelp = true }; return true
        case "u": model.undo(); return true
        case "]": model.next(1); return true
        case "[": model.next(-1); return true
        case ",": AppDelegate.shared?.showSettings(); return true
        case "n": AppDelegate.shared?.showMaker(); return true
        case "+", "=": AppDelegate.shared?.showStore(); return true
        case "c": copyCode(); return true
        case "w": model.themeFromWallpaperNow(); return true
        case "W":
            let on = !model.config.followWallpaper
            model.updateConfig { $0.followWallpaper = on }
            model.flash(on ? "Following your wallpaper" : "Stopped following your wallpaper")
            return true
        case "A":
            let on = !model.config.auto
            model.updateConfig { $0.auto = on }
            model.flash(on ? "Auto mode on: following macOS light / dark" : "Auto mode off")
            return true
        case "r": renameFolder(); return true
        case "s": applyRandom(); return true
        case "x": removeFromFolder(); return true
        case "X": ungroup(); return true
        default: break
        }
        // ⏎ and space: apply the selected theme; on a folder open or close it, on the
        // "Get themes" card open the Store.
        if ret || code == 49 { activate(selection); return true }
        return false
    }
}
#endif
