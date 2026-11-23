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
        /// Simple mode's auto keys (AutoKeys).
        var autoKeys: Set<String>
        var meta: ThemeMeta
        var lightModeFile: Bool
        /// The pictures, in order (adding, removing and reordering are undoable).
        var backgrounds: [URL]

        init(_ d: ThemeDraft) {
            colors = d.colors
            locked = d.locked
            autoKeys = d.autoKeys
            meta = d.meta
            lightModeFile = d.lightModeFile
            backgrounds = d.backgrounds
        }

        func restore(into d: inout ThemeDraft) {
            let keep = Set(colors.map(\.key))
            for e in d.colors where !keep.contains(e.key) { d.set(e.key, nil) }
            for e in colors { d.set(e.key, e.value) }
            d.locked = locked
            d.autoKeys = autoKeys
            d.meta = meta
            d.lightModeFile = lightModeFile
            d.backgrounds = backgrounds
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

    // Phase 2: everywhere previews and the Files view.

    /// What the middle of the window shows.
    enum Centre: String, CaseIterable, Identifiable {
        case previews = "Previews", files = "Files", chart = "Chart"
        var id: String { rawValue }
    }
    @Published var centre: Centre = .previews {
        didSet { if centre == .files && oldValue != .files { refreshFiles() } }
    }
    /// A key the pointer is over in the Roles list: the canvas shows where it lands.
    @Published var hoveredKey: String?
    /// Keep the selected key highlighted on the canvas (everything else veiled).
    @Published var highlightSelected = false
    /// The canvas's colour vision simulation (StudioTricks.swift).
    @Published var vision: VisionMode = .normal
    /// Files view: every integration, not just enabled ones.
    @Published var filesEveryAdapter = false { didSet { if oldValue != filesEveryAdapter { refreshFiles() } } }
    /// Files view: the integration shown.
    @Published var filesAdapter: String?
    /// Files view: adapter id → colour style to preview (never written to config.toml).
    @Published private(set) var stylePreview: [String: String] = [:]
    /// Files view: what each integration would write for the draft (on the worker).
    @Published private(set) var files: [StudioIntegration] = []
    @Published private(set) var filesLoading = false
    @Published private(set) var filesError: String?
    private var filesTimer: Timer?
    private var filesRequest = 0

    // Phase 3: try, compare, history, pictures (StudioModel+Try.swift).

    /// The history strip: snapshots of the colours over time, autosaved with the draft.
    @Published var history = DraftHistory()
    @Published var showHistory = false
    /// A snapshot the pointer is over in the strip: the canvas shows it instead of the draft.
    @Published var previewItem: DraftHistory.Item?
    /// A/B compare: off, side by side, or a split with a draggable divider.
    @Published var compareMode: CompareMode = .off
    /// What the draft is compared with (B), loaded on the worker.
    @Published var compareSide: CompareSide?
    @Published var compareSource: CompareSource = .saved
    /// The draft shows on the right (B on the left) when swapped.
    @Published var compareSwapped = false
    /// Split view: where the divider is, 0…1 of the width.
    @Published var splitAt: CGFloat = 0.5
    /// Pictures: extracting a palette from one (on a background queue).
    @Published var extracting: URL?
    var trialTimer: Timer?
    /// Shuffle, harmonies, path recipes (StudioTricks.swift).
    let tricks = StudioTricks()
    /// Contrast targets (StudioContrast.swift): session settings, not theme data.
    @Published var contrastTargets = ContrastTargets()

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
        startHistory(dirty: dirty)
        refreshUsedBy()
        loadAutosaved()
        app.keepDraftTrial = { [weak self] in self?.keepTrial() }
        loadCompare()
        ThemeDraft.prunePictures(paths: app.engine.paths, keep: [draft.id])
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
    ///
    /// Simple mode (docs/STUDIO.md): `manual` are the keys the person targeted; any of them
    /// that were auto become manual. Then every auto key is recomputed from the core keys in
    /// the same step, so bulk tools (Adjust, Shuffle, Fit All, Regenerate) leave auto keys
    /// auto and they follow whatever the tool did to the core keys.
    func edit(_ name: String, manual: [String] = [], _ change: (inout ThemeDraft) -> Void) {
        var d = draft
        change(&d)
        d.makeManual(manual)
        d.recomputeAuto()
        guard d != draft else { return }
        let before = Snapshot(draft)
        draft = d
        if gestureStart == nil {
            registerUndo(back: before, name: name)
            recordHistory(name)
        }
        changed()
    }

    func beginGesture() {
        if gestureStart == nil { gestureStart = Snapshot(draft) }
    }

    func endGesture(_ name: String) {
        guard let start = gestureStart else { return }
        gestureStart = nil
        if start != Snapshot(draft) {
            registerUndo(back: start, name: name)
            recordHistory(name)
        }
        revision += 1
    }

    private func registerUndo(back to: Snapshot, name: String) {
        undoManager.registerUndo(withTarget: self) { m in
            MainActor.assumeIsolated {
                let now = Snapshot(m.draft)
                let undoing = m.undoManager.isUndoing
                var d = m.draft
                to.restore(into: &d)
                m.draft = d
                m.registerUndo(back: now, name: name)  // the redo
                m.recordHistory((undoing ? "Undo " : "Redo ") + name)
                m.changed()
            }
        }
        undoManager.setActionName(name)
    }

    func undo() { if undoManager.canUndo { undoManager.undo() } }
    func redo() { if undoManager.canRedo { undoManager.redo() } }

    /// Sets a key's raw value (a hex colour); invalid input is ignored. `color0–15` get a
    /// line only when they differ from what Omarchy derives (STUDIO.md, owner's answer Q2).
    func setColor(_ key: String, _ rgb: RGB, name: String? = nil) {
        edit(name ?? "Change \(key)", manual: [key]) { $0.setColor(key, rgb.hex) }
    }

    /// An overridden ANSI colour back to the value Omarchy derives (drops its line).
    func resetToDerived(_ key: String) {
        edit("Reset \(key)") { $0.resetToDerived(key) }
    }

    func resetAllANSI() {
        edit("Reset ANSI Overrides") { d in for k in d.overriddenANSI { d.resetToDerived(k) } }
    }

    /// Derived: no line in colors.toml (Omarchy fills it). Off writes today's resolved value.
    func setDerived(_ key: String, _ derived: Bool) {
        if derived {
            edit("Derive \(key)", manual: [key]) { $0.set(key, nil) }
        } else if let v = palette.values[key], !v.isEmpty {
            edit("Set \(key)", manual: [key]) { $0.set(key, v) }
        }
    }

    // MARK: - Simple mode (auto keys)

    func isAuto(_ key: String) -> Bool { draft.autoKeys.contains(key) }

    /// Back to the computed value (the reset for a key set by hand).
    func makeAuto(_ key: String) {
        edit("Make \(key) Auto") { $0.makeAuto([key]) }
    }

    /// Every non-core, unlocked key auto, as one undo step.
    func makeRestAuto() {
        edit("Make the Rest Auto") { d in d.makeAuto(AutoKeys.autoable.filter { !d.isLocked($0) }) }
    }

    func toggleLock(_ key: String) {
        edit(draft.isLocked(key) ? "Unlock \(key)" : "Lock \(key)") { d in
            if d.locked.contains(key) { d.locked.remove(key) } else { d.locked.insert(key) }
        }
    }

    func apply(_ fix: ThemeCheck.Fix) {
        edit(fix.summary, manual: Array(fix.values.keys)) { $0.apply(fix) }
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
        if isTrying { scheduleTrialRefresh() }
        // The undo group closes at the end of this event; refresh the undo buttons after it.
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.revision += 1 } }
        savedCode = nil
        scheduleAutosave()
        scheduleUsedBy()
        if centre == .files { scheduleFiles() }
    }

    // MARK: - Files view (what each integration would write; nothing is applied)

    /// Shows an integration's files ("Used by" links here).
    func showFiles(_ adapter: String) {
        filesAdapter = adapter
        if !files.contains(where: { $0.adapter == adapter }) && !(app.config.isEnabled(adapter)) {
            filesEveryAdapter = true
        }
        centre = .files
    }

    /// Previews an integration in another colour style; config.toml is never touched
    /// (`utheme style` is what changes the setting).
    func previewStyle(_ adapter: String, _ style: String?) {
        stylePreview[adapter] = style
        refreshFiles()
    }

    private func scheduleFiles() {
        filesTimer?.invalidate()
        filesTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFiles() }
        }
    }

    func refreshFiles() {
        filesTimer?.invalidate()
        filesRequest += 1
        let n = filesRequest, d = draft, every = filesEveryAdapter, styles = stylePreview
        filesLoading = true
        app.work({ e in try e.studioFiles(draft: d, everyAdapter: every, styles: styles) }) { [weak self] r in
            guard let self, n == self.filesRequest else { return }
            self.filesLoading = false
            switch r {
            case .success(let list):
                self.files = list
                self.filesError = nil
                if self.filesAdapter == nil || !list.contains(where: { $0.adapter == self.filesAdapter }) {
                    self.filesAdapter = list.first { !$0.files.isEmpty }?.adapter ?? list.first?.adapter
                }
            case .failure(let error):
                self.filesError = "\(error)"
            }
        }
    }

    // MARK: - used by

    func select(_ key: String) {
        // `mode` (a mode-mismatch warning) is the toolbar switch; show the background.
        let key = StudioRoles.keys.contains(key) ? key : "background"
        guard key != selectedKey else { return }
        selectedKey = key
        refreshUsedBy()
    }

    /// A click on the canvas: the keys that paint what was clicked, best first. Clicking
    /// the same thing again steps to the next key with that colour (`accent` → `blue` →
    /// `color4` when they're all the same).
    func pick(_ keys: [String]) {
        let listed = keys.filter(StudioRoles.keys.contains)
        guard !listed.isEmpty else { return }
        if listed == lastPick, let i = listed.firstIndex(of: selectedKey) {
            select(listed[(i + 1) % listed.count])
        } else {
            select(listed[0])
        }
        lastPick = listed
    }
    private var lastPick: [String]?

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
        let d = draft, dirty = isDirty, h = history
        app.work({ e in
            if dirty { try d.writeScratch(paths: e.paths, history: h) } else { d.discardScratch(paths: e.paths) }
        }) { _ in }
    }

    /// For quitting: the same, synchronously (the worker may not get to run).
    func autosaveBeforeQuit() {
        guard isDirty else { return }
        _ = try? draft.writeScratch(paths: app.engine.paths, history: history)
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
        if isTrying { app.revertTrial() }
        undoManager.removeAllActions()
        draft = d
        self.recipe = recipe
        baseline = Self.baseline(for: d, dirty: dirty)
        savedCode = nil
        if !StudioRoles.keys.contains(selectedKey) { selectedKey = "background" }
        revision += 1
        previewItem = nil
        startHistory(dirty: dirty)
        refreshUsedBy()
        if centre == .files { refreshFiles() }
        if dirty { scheduleAutosave() }
        compareSource = .saved
        loadCompare()
    }

    // MARK: - saving

    /// Saves into `~/.config/utheme/themes` (built-ins and other folders as a copy, user
    /// themes in place with a backup), then reloads the library. The draft then points at
    /// the saved theme, so the next save goes to the same place.
    /// - Parameter keepTrial: the draft is on trial (Try → Keep): apply the saved theme, which
    ///   ends the trial and records it in history.
    func save(apply: Bool = false, keepTrial: Bool = false, done: (@MainActor (Bool) -> Void)? = nil) {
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
                self.history.record(next, label: "Saved", saved: true)
                if self.compareSource == .saved { self.loadCompare() }
                self.savedCode = theme.map { ShareCode.encode($0) }
                self.revision += 1
                self.app.reload()
                self.app.flash("Saved “\(next.name)”")
                if keepTrial, let theme { self.app.keepDraft(theme) } else if apply, let theme { self.app.apply(theme) }
                done?(true)
            case .failure(let error):
                self.app.flash("Couldn't save: \(error)")
                if keepTrial { self.app.revertTrial() }
                done?(false)
            }
        }
    }

    func copyShareCode() {
        app.copy(savedCode ?? shareCode, note: "Copied the share code for \(draft.name)")
    }
}
#endif
