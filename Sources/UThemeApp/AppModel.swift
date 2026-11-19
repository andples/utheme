#if os(macOS)
import AppKit
import Combine
import SwiftUI
import UThemeKit

/// A theme on trial: applied with a countdown, reverted unless kept (⌥-click).
struct Trial: Equatable {
    var themeID: String
    var previousID: String?
    var secondsLeft: Int
}

/// The app's state. All engine work runs on one serial background queue, so
/// the UI never blocks and the engine is never used from two threads.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let engine: Engine
    private let worker = DispatchQueue(label: "app.utheme.worker", qos: .userInitiated)

    @Published private(set) var themes: [Theme] = []
    @Published private(set) var currentID: String?
    @Published private(set) var config = Config()
    @Published private(set) var statuses: [AdapterStatus] = []
    @Published private(set) var results: [AdapterResult] = []
    @Published private(set) var history: [String] = []
    @Published private(set) var applyingID: String?
    /// Built-in themes installed from the store (docs/STORE.md); user themes are always installed.
    @Published private(set) var installedIDs: Set<String> = []
    /// Why Remove is refused, by theme id (the current theme, the user's own themes).
    @Published private(set) var removeRefusals: [String: String] = [:]
    /// Set to switch an open Settings window to a tab (the picker's + card); cleared once used.
    @Published var settingsTabRequest: SettingsView.Tab?
    @Published var message: String?
    @Published var hovered: Theme?
    @Published var trial: Trial?

    private var pending: (id: String, history: Bool)?
    private var trialTimer: Timer?
    private var messageTimer: Timer?

    init() {
        engine = Engine()
        let (engine, worker) = (engine, worker)
        engine.scheduleSettle = { delay in Self.settle(engine, on: worker, after: delay) }
        // Show the new theme the moment it goes live, with the terminal, not after the
        // slow system-wide steps finish.
        engine.onCommitted = { [weak self] theme in
            let id = theme.id
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.currentID = id } }
        }
        reload()
    }

    /// Applies light/dark and accent once fast switching stops (Engine.systemWide).
    nonisolated static func settle(_ engine: Engine, on queue: DispatchQueue, after delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) {
            if let wait = try? engine.settle() { settle(engine, on: queue, after: wait) }
        }
    }

    var busy: Bool { applyingID != nil }
    var currentTheme: Theme? { themes.first { $0.id == currentID } }
    /// The themes the picker shows: user themes, and built-ins once installed.
    var installedThemes: [Theme] { themes.filter { isInstalled($0) } }
    var favorites: [Theme] { config.favorites.compactMap { id in themes.first { $0.id == id && isInstalled($0) } } }
    var canUndo: Bool { history.count >= 2 }
    var enabledStatuses: [AdapterStatus] { statuses.filter(\.enabled) }

    /// First run: nothing applied and nothing enabled.
    var needsOnboarding: Bool { currentID == nil && !config.adapters.values.contains(true) }

    func theme(_ id: String?) -> Theme? { id.flatMap { i in themes.first { $0.id == i } } }

    func isInstalled(_ t: Theme) -> Bool { t.origin == .user || installedIDs.contains(t.id) }

    // MARK: - plumbing

    private func work<T>(_ job: @escaping @Sendable (Engine) throws -> T,
                         done: @escaping @MainActor (Result<T, Error>) -> Void) {
        let e = engine
        worker.async {
            let r = Result { try job(e) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(r) } }
        }
    }

    /// The engine's store state, read on the worker.
    private struct StoreSnapshot: Sendable {
        var config: Config
        var installed: Set<String>
        var refusals: [String: String]
    }

    /// Call on the worker only.
    private nonisolated static func snapshot(_ e: Engine) -> StoreSnapshot {
        let current = e.state.current
        var refusals: [String: String] = [:]
        // Only the current theme and user themes can be refused, so ask about those alone.
        for t in e.library.themes where t.origin == .user || t.id == current {
            if let why = e.removeRefusal(t) { refusals[t.id] = why }
        }
        return StoreSnapshot(config: e.config, installed: Set(e.installedIDs), refusals: refusals)
    }

    private func use(_ s: StoreSnapshot) {
        if config != s.config { config = s.config }
        syncWallpaperFollowing()
        installedIDs = s.installed
        removeRefusals = s.refusals
    }

    /// Re-reads config, themes and integration status.
    func reload() {
        work({ e -> ([Theme], UThemeKit.State, [AdapterStatus], StoreSnapshot) in
            e.reload()
            return (e.library.themes, e.state, e.statuses(), Self.snapshot(e))
        }) { [weak self] r in
            guard let self, case .success(let (t, s, st, snap)) = r else { return }
            self.themes = t
            self.currentID = s.current
            self.results = s.results
            self.history = s.history
            self.statuses = st
            self.use(snap)
        }
    }

    /// After a switch: statuses, history, and the installed set (using a theme installs it).
    func refreshStatuses() {
        work({ e in (e.statuses(), e.state, Self.snapshot(e)) }) { [weak self] r in
            guard let self, case .success(let (st, s, snap)) = r else { return }
            self.statuses = st
            self.results = s.results
            self.history = s.history
            self.use(snap)
        }
    }

    func flash(_ text: String?) {
        message = text
        messageTimer?.invalidate()
        guard text != nil else { return }
        messageTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.message = nil }
        }
    }

    // MARK: - applying

    func apply(_ theme: Theme) {
        if config.auto {
            // Auto mode: a pick becomes the preference for its mode, and only
            // applies now if it matches the system appearance.
            let dark = Self.systemIsDark
            updateConfig { c in if theme.isLight { c.lightTheme = theme.id } else { c.darkTheme = theme.id } }
            if theme.isLight == dark {
                flash("Saved as your \(theme.isLight ? "light" : "dark") theme. It applies when macOS switches to \(theme.isLight ? "light" : "dark").")
                return
            }
        }
        cancelTrial()
        run(theme.id, history: true)
    }

    private func run(_ id: String, history: Bool) {
        if busy { pending = (id, history); return }  // newest request wins
        applyingID = id
        work({ e in try e.apply(id, recordHistory: history) }) { [weak self] r in self?.finish(r) }
    }

    private func finish(_ r: Result<ApplyReport, Error>) {
        applyingID = nil
        switch r {
        case .success(let report):
            currentID = report.theme.id
            results = report.results
            let failed = report.results.filter { $0.status == .failed }
            if !failed.isEmpty {
                flash("\(failed.map(\.name).joined(separator: ", ")) couldn't be themed. Details in Settings → Integrations.")
            } else if message?.contains("couldn't") == true {
                flash(nil)
            }
        case .failure(let error):
            flash("\(error)")
        }
        refreshStatuses()
        if let p = pending {
            pending = nil
            run(p.id, history: p.history)
        }
    }

    func undo() {
        guard !busy else { return }
        cancelTrial()
        applyingID = history.dropLast().last ?? "undo"
        work({ e in try e.undo() }) { [weak self] r in self?.finish(r) }
    }

    /// Next (1) or previous (-1) theme: around the installed favourites, else every installed theme.
    func next(_ step: Int) {
        work({ e in e.cycleTarget(step) }) { [weak self] r in
            guard let self, case .success(let t?) = r else { return }
            self.apply(t)
        }
    }

    // MARK: - trial (⌥-click)

    func tryTheme(_ theme: Theme) {
        let previous = trial?.previousID ?? currentID
        cancelTrial()
        run(theme.id, history: false)
        trial = Trial(themeID: theme.id, previousID: previous, secondsLeft: 10)
        trialTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, var t = self.trial else { return }
                t.secondsLeft -= 1
                if t.secondsLeft <= 0 { self.revertTrial() } else { self.trial = t }
            }
        }
    }

    func keepTrial() {
        guard let t = trial else { return }
        cancelTrial()
        // Record it in history now that it's a real choice.
        run(t.themeID, history: true)
    }

    func revertTrial() {
        guard let t = trial else { return }
        cancelTrial()
        if let prev = t.previousID { run(prev, history: false) }
    }

    private func cancelTrial() {
        trialTimer?.invalidate()
        trialTimer = nil
        trial = nil
    }

    // MARK: - auto mode

    /// Read from the global defaults so it works from any thread or initializer.
    nonisolated static var systemIsDark: Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    func appearanceChanged() {
        guard config.auto else { return }
        // Following the wallpaper too: same picture, remade in the new light/dark.
        if config.followWallpaper {
            if let url = WallpaperWatcher.currentURL() { wallpaperChanged(url, force: true) }
            return
        }
        let dark = Self.systemIsDark
        work({ e in e.autoTheme(dark: dark)?.id }) { [weak self] r in
            guard let self, case .success(let id?) = r, id != self.currentID else { return }
            self.run(id, history: true)
        }
    }

    // MARK: - wallpaper (WallpaperTheme)

    private lazy var wallpaperWatcher = WallpaperWatcher { [weak self] url in self?.wallpaperChanged(url) }

    /// Starts or stops watching the desktop picture to match `config.followWallpaper`.
    func syncWallpaperFollowing() {
        if config.followWallpaper {
            if !wallpaperWatcher.isRunning { wallpaperWatcher.start(fireNow: true) }
        } else {
            wallpaperWatcher.stop()
        }
    }

    /// The desktop picture changed: remake the wallpaper theme and switch to it. Pictures
    /// utheme set itself (a theme's background) are ignored, so picking a theme by hand isn't
    /// undone. Everything heavy runs on the worker on a 160-px thumbnail (a few ms).
    func wallpaperChanged(_ url: URL, force: Bool = false) {
        guard config.followWallpaper else { return }
        let mode: ThemeRecipe.Mode? = config.auto ? (Self.systemIsDark ? .dark : .light) : nil
        let current = currentID
        work({ e -> Bool? in
            if WallpaperTheme.isUthemeImage(url, paths: e.paths, library: e.library) { return nil }
            let pixels = Thumbnails.pixels(url)
            let changed = try e.makeWallpaperTheme(image: url, pixels: pixels, mode: mode, force: force)
            return changed || current != WallpaperTheme.themeID
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(true?):
                self.reload()
                self.run(WallpaperTheme.themeID, history: true)
            case .success: break
            case .failure(let e): self.flash("Couldn't make a theme from the wallpaper: \(e)")
            }
        }
    }

    /// The maker's "Use My Wallpaper" and the menu: make the theme from the current picture
    /// now and apply it, whether or not following is on.
    func themeFromWallpaperNow() {
        guard let url = WallpaperWatcher.currentURL() else { flash("Couldn't find the desktop picture"); return }
        let mode: ThemeRecipe.Mode? = config.auto ? (Self.systemIsDark ? .dark : .light) : nil
        work({ e in
            try e.makeWallpaperTheme(image: url, pixels: Thumbnails.pixels(url), mode: mode, force: true)
        }) { [weak self] r in
            guard let self else { return }
            if case .failure(let e) = r { self.flash("Couldn't make a theme from the wallpaper: \(e)"); return }
            self.reload()
            self.run(WallpaperTheme.themeID, history: true)
        }
    }

    // MARK: - config

    func updateConfig(_ change: @escaping @Sendable (inout Config) -> Void) {
        work({ e -> (Config, [Theme], StoreSnapshot) in
            try e.updateConfig(change)
            return (e.config, e.library.themes, Self.snapshot(e))
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (c, t, snap)):
                self.config = c
                self.themes = t
                self.use(snap)
                AppDelegate.shared?.configChanged()
                self.syncWallpaperFollowing()
            case .failure(let e): self.flash("Couldn't save settings: \(e)")
            }
        }
    }

    // MARK: - folders

    /// Drops theme `dragged` on `target`: onto a folder adds it there; onto a theme makes a
    /// new folder of the two, named after what they share (family, else light/dark).
    func drop(_ dragged: String, on target: PickerTarget) {
        switch target {
        case .folder(let name):
            updateConfig { $0.file([dragged], into: name) }
        case .theme(let id):
            guard id != dragged, let a = theme(dragged), let b = theme(id) else { return }
            let family = a.meta.family.flatMap { $0 == b.meta.family ? $0 : nil }
            let base = family ?? (a.isLight == b.isLight ? (a.isLight ? "Light" : "Dark") : "Folder")
            // A theme dropped on one inside a folder joins that folder.
            if let existing = config.folder(of: id) {
                updateConfig { $0.file([dragged], into: existing.name) }
                return
            }
            updateConfig { c in c.file([id, dragged], into: c.freeFolderName(base)) }
        }
    }

    func unfile(_ id: String) { updateConfig { $0.unfile(id) } }

    func renameFolder(_ old: String, to new: String) {
        let n = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard n != old, !n.isEmpty else { return }
        if config.folders.contains(where: { $0.name == n }) { flash("There's already a folder called “\(n)”"); return }
        updateConfig { $0.renameFolder(old, to: n) }
    }

    func deleteFolder(_ name: String) {
        updateConfig { c in c.folders.removeAll { $0.name == name } }
    }

    func toggleFavorite(_ t: Theme) {
        let id = t.id
        updateConfig { c in
            if c.favorites.contains(id) { c.favorites.removeAll { $0 == id } } else { c.favorites.append(id) }
        }
    }

    // MARK: - integrations

    func previewEnable(_ id: String, done: @escaping @MainActor (Result<EnablePreview, Error>) -> Void) {
        work({ e in try e.previewEnable(id) }, done: done)
    }

    func setEnabled(_ id: String, _ on: Bool, done: (@MainActor ([String]) -> Void)? = nil) {
        work({ e -> [String] in
            if on { return try e.enable(id) }
            return try e.disable(id)
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let notes):
                if on { done?(notes) } else {
                    // Things deliberately left alone, e.g. a setting you changed yourself.
                    if !notes.isEmpty { self.flash("Turned off. " + notes.joined(separator: "; ") + ".") }
                    done?([])
                }
            case .failure(let e): self.flash("\(e)")
            }
            self.reload()
        }
    }

    /// Chooses an integration's colour style and re-applies it if it's on.
    func setStyle(_ id: String, _ style: String) {
        work({ e in try e.setStyle(id, style) }) { [weak self] r in
            guard let self else { return }
            if case .failure(let e) = r { self.flash("\(e)") }
            self.reload()
        }
    }

    /// Enables several integrations, then applies a theme (onboarding).
    func enableAll(_ ids: [String], thenApply theme: Theme?, done: @escaping @MainActor ([String]) -> Void) {
        work({ e -> [String] in
            var conflicts: [String] = []
            for id in ids { conflicts += (try? e.enable(id, applyNow: false)) ?? ["\(id): could not be enabled"] }
            if let theme { try e.apply(theme.id) }
            return conflicts
        }) { [weak self] r in
            switch r {
            case .success(let c): done(c)
            case .failure(let e): self?.flash("\(e)"); done([])
            }
            self?.reload()
        }
    }

    func doctor(done: @escaping @MainActor ([DoctorItem]) -> Void) {
        work({ e in e.doctor() }) { r in if case .success(let items) = r { done(items) } }
    }

    func fix(done: @escaping @MainActor () -> Void) {
        work({ e in try e.fix() }) { [weak self] r in
            if case .failure(let e) = r { self?.flash("\(e)") }
            self?.reload()
            done()
        }
    }

    func uninstall(done: @escaping @MainActor () -> Void) {
        work({ e in try e.uninstall() }) { [weak self] r in
            if case .failure(let e) = r { self?.flash("\(e)") }
            self?.reload()
            done()
        }
    }

    // MARK: - store (docs/STORE.md)

    /// Shows a built-in theme in the picker. Instant; only config.toml is written.
    func install(_ id: String) {
        work({ e -> (Theme?, StoreSnapshot) in
            let t = try e.addThemes([id]).first
            return (t, Self.snapshot(e))
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (t, snap)):
                self.use(snap)
                if let t { self.flash("Installed \(t.name)") }
            case .failure(let e): self.flash("Couldn't install: \(e)")
            }
        }
    }

    /// Hides a built-in theme from the picker again (nothing is deleted) and unfavourites it.
    func remove(_ id: String) {
        work({ e -> (Theme?, StoreSnapshot) in
            let t = try e.removeThemes([id]).first
            return (t, Self.snapshot(e))
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (t, snap)):
                self.use(snap)
                if let t { self.flash("Removed \(t.name) from the picker") }
            case .failure(let e): self.flash("\(e)")
            }
        }
    }

    /// The theme's share code (`ut1-…`), from its resolved palette.
    func shareCode(for theme: Theme) -> String { ShareCode.encode(theme) }

    func copy(_ text: String, note: String = "Copied to the clipboard") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flash(note)
    }

    func copyShareCode(_ theme: Theme) {
        copy(shareCode(for: theme), note: "Copied the share code for \(theme.name)")
    }

    // MARK: - themes

    /// Imports a share code, file, folder or git URL (installing the theme), then reloads.
    func importTheme(_ source: String,
                     done: (@MainActor (Result<Engine.ImportedTheme, Error>) -> Void)? = nil) {
        let src = source.trimmingCharacters(in: .whitespacesAndNewlines)
        work({ e in try e.importTheme(src) }) { [weak self] r in
            switch r {
            case .success(let res):
                if res.existed {
                    self?.flash("You already have \(res.theme.name); it's in the picker")
                } else {
                    self?.flash("Imported \(res.theme.name)" + (res.dropped.isEmpty ? "" : " (left out for safety: \(res.dropped.joined(separator: ", ")))"))
                }
            case .failure(let e): self?.flash("Import failed: \(e)")
            }
            done?(r)
            self?.reload()
        }
    }

    /// Saves a maker recipe as one of the user's themes; `done` gets its share code.
    func saveRecipe(_ recipe: ThemeRecipe, background: URL? = nil, apply: Bool, done: (@MainActor (String) -> Void)? = nil) {
        work({ e -> String? in
            let id = try ThemeGenerator.save(recipe, paths: e.paths, background: background)
            e.reload()
            if apply { try e.apply(id) }
            return e.library.themes.first { $0.id == id }.map { ShareCode.encode($0) }
        }) { [weak self] r in
            switch r {
            case .success(let code):
                self?.flash("Saved “\(recipe.name)”")
                if let code { done?(code) }
            case .failure(let e): self?.flash("Couldn't save: \(e)")
            }
            self?.reload()
        }
    }

    var userThemesDir: URL { engine.paths.userThemesDir }
    var backupsDir: URL { engine.paths.stateDir.appendingPathComponent("backups") }
}
#endif
