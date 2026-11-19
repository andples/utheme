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
/// arrows and vim motions move, ⏎ applies or opens a folder, / searches, p hides the preview,
/// esc backs out a level and then closes.
@MainActor
final class PickerState: ObservableObject {
    enum Field: Hashable { case search, rename }

    static let storeCardID = "+get-themes"
    static let folderPrefix = "folder:"
    let columnCount = 3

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
        selection = model.currentID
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

    /// The ids the keyboard moves through, in grid order.
    var navigable: [String] {
        if let open = openFolder { return contents(of: open).map(\.id) }
        if isSearching { return searchResults.map(\.id) }
        return folders.map { Self.folderPrefix + $0.name } + looseThemes.map(\.id) + [Self.storeCardID]
    }

    var selectedTheme: Theme? { model.theme(selection) }

    // MARK: - actions

    func open(folder name: String) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { openFolder = name }
        selection = contents(of: name).first?.id
        model.hovered = nil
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
        if id == Self.storeCardID { AppDelegate.shared?.showSettings(tab: .store); return }
        if id.hasPrefix(Self.folderPrefix) { open(folder: String(id.dropFirst(Self.folderPrefix.count))); return }
        guard let t = model.theme(id) else { return }
        if focus == .search { focus = nil }
        selection = id
        if trial || NSEvent.modifierFlags.contains(.option) { model.tryTheme(t) } else { model.apply(t) }
    }

    private func move(_ delta: Int) {
        let list = navigable
        guard !list.isEmpty else { return }
        let idx = list.firstIndex { $0 == selection } ?? -1
        selection = list[max(0, min(list.count - 1, idx < 0 ? 0 : idx + delta))]
        model.hovered = nil
    }

    private func jump(toEnd: Bool) {
        selection = toEnd ? navigable.last : navigable.first
        model.hovered = nil
    }

    // MARK: - keys

    /// Handles a key-down while the picker is open; false lets it through (typing in a field).
    func handle(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        let chars = e.charactersIgnoringModifiers ?? ""
        let code = e.keyCode
        let esc = code == 53, ret = code == 36 || code == 76, delete = code == 51
        let up = code == 126, down = code == 125, left = code == 123, right = code == 124
        let cols = columnCount

        if mods == .command {
            switch chars {
            case "p": togglePreview(); return true
            case "f": focus = .search; return true
            default: return false  // ⌘Z, ⌘, and friends belong to their buttons
            }
        }

        // Typing in a text field: only the keys that leave it, or that move the grid.
        if let field = focus {
            if esc {
                if field == .search && !query.isEmpty { query = "" }
                else if field == .search { AppDelegate.shared?.closePopover() }
                focus = nil
                return true
            }
            if field == .rename { return false }
            if down || (mods == .control && chars == "n") { focus = nil; move(isSearching ? 1 : cols); return true }
            if up || (mods == .control && chars == "p") { move(isSearching ? -1 : -cols); return true }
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
            else { AppDelegate.shared?.closePopover() }
            return true
        }
        if delete { if openFolder != nil { closeFolder() } else if isSearching { query.removeLast() }; return true }
        if left || chars == "h" { move(-1); return true }
        if right || chars == "l" { move(1); return true }
        if down || chars == "j" { move(cols); return true }
        if up || chars == "k" { move(-cols); return true }
        if mods == .control && chars == "d" { move(cols * 3); return true }
        if mods == .control && chars == "u" { move(-cols * 3); return true }
        switch chars {
        case "g": jump(toEnd: false); return true
        case "G": jump(toEnd: true); return true
        case "/": focus = .search; return true
        case "p": togglePreview(); return true
        case "\t": cycleFilter(); return true
        case "t": activate(selection, trial: true); return true
        case "f": if let t = selectedTheme { model.toggleFavorite(t) }; return true
        case "o", " ": activate(selection); return true
        default: break
        }
        if ret { activate(selection); return true }
        return false
    }
}
#endif
