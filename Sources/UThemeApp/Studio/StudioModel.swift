#if os(macOS)
import AppKit
import Combine
import SwiftUI
import UThemeKit

/// The Studio's state (docs/STUDIO.md, phase 1): one `ThemeDraft`, the selected key, and
/// an `UndoManager` over the draft's editable values. Every edit goes through `edit`, so
/// each one is undoable and autosaved to the draft's scratch folder.
///
/// Engine work (saving, autosave, "used by") runs on `AppModel`'s serial worker, so an
/// autosave can never land after the save that discarded the scratch folder.
@MainActor
final class StudioModel: ObservableObject {
    /// What undo restores: the values the Studio edits, not the draft's identity (so undo
    /// after a save doesn't turn a saved copy back into the built-in it came from).
    struct Snapshot: Equatable {
        var colors: [ThemeDraft.Entry]
        var locked: Set<String>
        var meta: ThemeMeta
        var lightModeFile: Bool

        init(_ d: ThemeDraft) {
            colors = d.colors
            locked = d.locked
            meta = d.meta
            lightModeFile = d.lightModeFile
        }

        func restore(into d: inout ThemeDraft) {
            let keep = Set(colors.map(\.key))
            for e in d.colors where !keep.contains(e.key) { d.set(e.key, nil) }
            for e in colors { d.set(e.key, e.value) }
            d.locked = locked
            d.meta = meta
            d.lightModeFile = lightModeFile
        }
    }

    let app: AppModel
    let undoManager = UndoManager()

    @Published private(set) var draft: ThemeDraft
    @Published var selectedKey: String = "background"
    /// Integrations that read the selected key (computed on the worker).
    @Published private(set) var usedBy: [KeyUse] = []
    /// After a save: the theme's share code.
    @Published private(set) var savedCode: String?
    @Published private(set) var saving = false
    /// Unsaved drafts from earlier sessions (not this one), newest first.
    @Published private(set) var autosaved: [ThemeDraft] = []
    /// The recipe the draft came from (the maker, `utheme new --studio`), for Regenerate.
    var recipe: ThemeRecipe?
    /// Bumped on every undo/redo/edit so SwiftUI refreshes the undo buttons.
    @Published private(set) var revision = 0

    /// The values as last saved (or as opened); `isDirty` compares against it. Nil for a
    /// draft that has never been saved (always dirty).
    private var baseline: Snapshot?
    /// A slider drag in progress: the values before it, registered as one undo step at the end.
    private var gestureStart: Snapshot?
    private var autosaveTimer: Timer?
    private var usedByTimer: Timer?

    init(app: AppModel, draft: ThemeDraft, recipe: ThemeRecipe? = nil, dirty: Bool = false) {
        self.app = app
        self.draft = draft
        self.recipe = recipe
        baseline = Self.baseline(for: draft, dirty: dirty)
        undoManager.levelsOfUndo = 200
        refreshUsedBy()
        loadAutosaved()
    }

    // MARK: - reading

    var palette: Palette { draft.palette }
    var issues: [ThemeCheck.Issue] { draft.issues }
    var isDirty: Bool { baseline.map { Snapshot(draft) != $0 } ?? true }
    var canRevert: Bool { baseline != nil && isDirty }

    /// What "saved" means for a draft: as opened, or, for a draft restored from an
    /// autosave (`dirty`), the theme folder it came from; nil when there's none.
    private static func baseline(for d: ThemeDraft, dirty: Bool) -> Snapshot? {
        guard dirty else { return Snapshot(d) }
        guard let src = d.sourceDirectory, var saved = try? ThemeDraft(directory: src, origin: d.origin ?? .user) else { return nil }
        saved.locked = d.locked
        return Snapshot(saved)
    }
    var savesInPlace: Bool { draft.savesInPlace(paths: app.engine.paths) }
    var isLight: Bool { draft.isLight }

    /// The resolved colour of `key`.
    func color(_ key: String) -> RGB? { palette.color(key) }

    /// A one-line note on where Save puts it.
    var saveNote: String {
        if savesInPlace { return "Saves over your theme (the old one is backed up)" }
        if draft.origin == .builtin { return "Built-in: saves as your own copy" }
        if draft.origin != nil, draft.themeID != nil { return "From another folder: saves as your own copy" }
        return "New theme"
    }

    var shareCode: String {
        ShareCode.encode(name: draft.name, isLight: draft.isLight, palette: palette)
    }

    // MARK: - editing (all undoable)

    /// Changes the draft as one undo step named `name`. During a slider drag
    /// (`beginGesture` … `endGesture`), changes apply live and register one step at the end.
    func edit(_ name: String, _ change: (inout ThemeDraft) -> Void) {
        var d = draft
        change(&d)
        guard d != draft else { return }
        let before = Snapshot(draft)
        draft = d
        if gestureStart == nil { registerUndo(back: before, name: name) }
        changed()
    }

    func beginGesture() {
        if gestureStart == nil { gestureStart = Snapshot(draft) }
    }

    func endGesture(_ name: String) {
        guard let start = gestureStart else { return }
        gestureStart = nil
        if start != Snapshot(draft) { registerUndo(back: start, name: name) }
        revision += 1
    }

    private func registerUndo(back to: Snapshot, name: String) {
        undoManager.registerUndo(withTarget: self) { m in
            MainActor.assumeIsolated {
                let now = Snapshot(m.draft)
                var d = m.draft
                to.restore(into: &d)
                m.draft = d
                m.registerUndo(back: now, name: name)  // the redo
                m.changed()
            }
        }
        undoManager.setActionName(name)
    }

    func undo() { if undoManager.canUndo { undoManager.undo() } }
    func redo() { if undoManager.canRedo { undoManager.redo() } }

    /// Sets a key's raw value (a hex colour); invalid input is ignored.
    func setColor(_ key: String, _ rgb: RGB, name: String? = nil) {
        edit(name ?? "Change \(key)") { $0.set(key, rgb.hex) }
    }

    /// Derived: no line in colors.toml (Omarchy fills it). Off writes today's resolved value.
    func setDerived(_ key: String, _ derived: Bool) {
        if derived {
            edit("Derive \(key)") { $0.set(key, nil) }
        } else if let v = palette.values[key], !v.isEmpty {
            edit("Set \(key)") { $0.set(key, v) }
        }
    }

    func toggleLock(_ key: String) {
        edit(draft.isLocked(key) ? "Unlock \(key)" : "Lock \(key)") { d in
            if d.locked.contains(key) { d.locked.remove(key) } else { d.locked.insert(key) }
        }
    }

    func apply(_ fix: ThemeCheck.Fix) {
        edit(fix.summary) { $0.apply(fix) }
    }

    /// Re-makes every unlocked colour from `recipe`; locked keys stay.
    func regenerate(_ recipe: ThemeRecipe) {
        self.recipe = recipe
        edit("Regenerate") { $0 = ThemeGenerator.regenerate($0, recipe: recipe) }
    }

    func setName(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        edit("Rename") { $0.meta.name = n.isEmpty ? nil : n }
    }

    func setMode(light: Bool) {
        edit(light ? "Light Mode" : "Dark Mode") { $0.set("mode", light ? "light" : "dark") }
    }

    /// Back to the values as last saved (undoable).
    func revertToSaved() {
        guard let b = baseline else { return }
        edit("Revert to Saved") { b.restore(into: &$0) }
    }

    private func changed() {
        revision += 1
        // The undo group closes at the end of this event; refresh the undo buttons after it.
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.revision += 1 } }
        savedCode = nil
        scheduleAutosave()
        scheduleUsedBy()
    }

    // MARK: - used by

    func select(_ key: String) {
        // `mode` (a mode-mismatch warning) is the toolbar switch; show the background.
        let key = StudioRoles.keys.contains(key) ? key : "background"
        guard key != selectedKey else { return }
        selectedKey = key
        refreshUsedBy()
    }

    private func scheduleUsedBy() {
        usedByTimer?.invalidate()
        usedByTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshUsedBy() }
        }
    }

    func refreshUsedBy() {
        let key = selectedKey, d = draft
        app.work({ e in e.usedBy(key, in: d) }) { [weak self] r in
            guard let self, self.selectedKey == key, case .success(let uses) = r else { return }
            self.usedBy = uses
        }
    }

    // MARK: - autosave (to ~/.local/state/utheme/studio/<draft-id>/ only)

    private func scheduleAutosave() {
        autosaveTimer?.invalidate()
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.autosaveNow() }
        }
    }

    /// Writes the draft to its scratch folder when it has unsaved changes, and removes
    /// the folder when it hasn't (an edit undone back to the saved values).
    func autosaveNow() {
        autosaveTimer?.invalidate()
        autosaveTimer = nil
        let d = draft, dirty = isDirty
        app.work({ e in
            if dirty { try d.writeScratch(paths: e.paths) } else { d.discardScratch(paths: e.paths) }
        }) { _ in }
    }

    /// For quitting: the same, synchronously (the worker may not get to run).
    func autosaveBeforeQuit() {
        guard isDirty else { return }
        _ = try? draft.writeScratch(paths: app.engine.paths)
    }

    /// Closing without saving: forget the draft.
    func discard() {
        autosaveTimer?.invalidate()
        autosaveTimer = nil
        let d = draft
        app.work({ e in d.discardScratch(paths: e.paths) }) { _ in }
    }

    func loadAutosaved() {
        let mine = draft.id
        app.work({ e in ThemeDraft.autosaved(paths: e.paths).filter { $0.id != mine } }) { [weak self] r in
            if case .success(let list) = r { self?.autosaved = list }
        }
    }

    /// Opens an autosaved draft in place of this one (this one is autosaved first).
    func restore(_ other: ThemeDraft) {
        autosaveNow()
        autosaved.removeAll { $0.id == other.id }
        replace(with: other, dirty: true)
    }

    func discardAutosaved(_ other: ThemeDraft) {
        autosaved.removeAll { $0.id == other.id }
        app.work({ e in other.discardScratch(paths: e.paths) }) { _ in }
    }

    /// Switches to another draft; undo history starts over.
    func replace(with d: ThemeDraft, recipe: ThemeRecipe? = nil, dirty: Bool) {
        undoManager.removeAllActions()
        draft = d
        self.recipe = recipe
        baseline = Self.baseline(for: d, dirty: dirty)
        savedCode = nil
        if !StudioRoles.keys.contains(selectedKey) { selectedKey = "background" }
        revision += 1
        refreshUsedBy()
        if dirty { scheduleAutosave() }
    }

    // MARK: - saving

    /// Saves into `~/.config/utheme/themes` (built-ins and other folders as a copy, user
    /// themes in place with a backup), then reloads the library. The draft then points at
    /// the saved theme, so the next save goes to the same place.
    func save(apply: Bool = false, done: (@MainActor (Bool) -> Void)? = nil) {
        guard !saving else { return }
        saving = true
        autosaveTimer?.invalidate()
        autosaveTimer = nil
        let d = draft
        app.work({ e -> (ThemeDraft, Theme?) in
            let saved = try d.save(paths: e.paths)
            e.reload()
            var next = try ThemeDraft(directory: saved.directory, origin: .user, id: d.id)
            next.locked = d.locked
            return (next, e.library.theme(saved.id))
        }) { [weak self] r in
            guard let self else { return }
            self.saving = false
            switch r {
            case .success(let (next, theme)):
                // Keep the undo history: snapshots hold values only, not where they save.
                // Edits made while saving stay on top (and stay unsaved).
                let pending = Snapshot(self.draft)
                var merged = next
                if pending != Snapshot(d) {
                    pending.restore(into: &merged)
                    self.scheduleAutosave()
                }
                self.draft = merged
                self.baseline = Snapshot(next)
                self.savedCode = theme.map { ShareCode.encode($0) }
                self.revision += 1
                self.app.reload()
                self.app.flash("Saved “\(next.name)”")
                if apply, let theme { self.app.apply(theme) }
                done?(true)
            case .failure(let error):
                self.app.flash("Couldn't save: \(error)")
                done?(false)
            }
        }
    }

    func copyShareCode() {
        app.copy(savedCode ?? shareCode, note: "Copied the share code for \(draft.name)")
    }
}
#endif
