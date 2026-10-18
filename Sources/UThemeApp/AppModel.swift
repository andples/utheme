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
    @Published var message: String?
    @Published var hovered: Theme?
    @Published var trial: Trial?

    private var pending: (id: String, history: Bool)?
    private var trialTimer: Timer?
    private var messageTimer: Timer?

    init() {
        engine = Engine()
        reload()
    }

    var busy: Bool { applyingID != nil }
    var currentTheme: Theme? { themes.first { $0.id == currentID } }
    var favorites: [Theme] { config.favorites.compactMap { id in themes.first { $0.id == id } } }
    var canUndo: Bool { history.count >= 2 }
    var enabledStatuses: [AdapterStatus] { statuses.filter(\.enabled) }

    /// First run: nothing applied and nothing enabled.
    var needsOnboarding: Bool { currentID == nil && !config.adapters.values.contains(true) }

    func theme(_ id: String?) -> Theme? { id.flatMap { i in themes.first { $0.id == i } } }

    // MARK: - plumbing

    private func work<T>(_ job: @escaping @Sendable (Engine) throws -> T,
                         done: @escaping @MainActor (Result<T, Error>) -> Void) {
        let e = engine
        worker.async {
            let r = Result { try job(e) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(r) } }
        }
    }

    /// Re-reads config, themes and integration status.
    func reload() {
        work({ e -> (Config, [Theme], UThemeKit.State, [AdapterStatus]) in
            e.reload()
            return (e.config, e.library.themes, e.state, e.statuses())
        }) { [weak self] r in
            guard let self, case .success(let (c, t, s, st)) = r else { return }
            self.config = c
            self.themes = t
            self.currentID = s.current
            self.results = s.results
            self.history = s.history
            self.statuses = st
        }
    }

    func refreshStatuses() {
        work({ e in (e.statuses(), e.state) }) { [weak self] r in
            guard let self, case .success(let (st, s)) = r else { return }
            self.statuses = st
            self.results = s.results
            self.history = s.history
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

    func next(_ step: Int) {
        let ring = favorites.count >= 2 ? favorites : themes
        guard !ring.isEmpty else { return }
        let idx = ring.firstIndex { $0.id == currentID } ?? -1
        apply(ring[((idx + step) % ring.count + ring.count) % ring.count])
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
        let dark = Self.systemIsDark
        work({ e in e.autoTheme(dark: dark)?.id }) { [weak self] r in
            guard let self, case .success(let id?) = r, id != self.currentID else { return }
            self.run(id, history: true)
        }
    }

    // MARK: - config

    func updateConfig(_ change: @escaping @Sendable (inout Config) -> Void) {
        work({ e -> (Config, [Theme]) in
            try e.updateConfig(change)
            return (e.config, e.library.themes)
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (c, t)):
                self.config = c
                self.themes = t
                AppDelegate.shared?.configChanged()
            case .failure(let e): self.flash("Couldn't save settings: \(e)")
            }
        }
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

    // MARK: - themes

    func importTheme(_ source: String) {
        work({ e in try Importer.importTheme(source, paths: e.paths, system: e.system) }) { [weak self] r in
            switch r {
            case .success(let res):
                self?.flash("Imported \(res.name)" + (res.dropped.isEmpty ? "" : " (left out for safety: \(res.dropped.joined(separator: ", ")))"))
            case .failure(let e): self?.flash("Import failed: \(e)")
            }
            self?.reload()
        }
    }

    func saveRecipe(_ recipe: ThemeRecipe, apply: Bool) {
        work({ e -> String in
            let id = try ThemeGenerator.save(recipe, paths: e.paths)
            e.reload()
            if apply { try e.apply(id) }
            return id
        }) { [weak self] r in
            switch r {
            case .success: self?.flash("Saved “\(recipe.name)”")
            case .failure(let e): self?.flash("Couldn't save: \(e)")
            }
            self?.reload()
        }
    }

    var userThemesDir: URL { engine.paths.userThemesDir }
    var backupsDir: URL { engine.paths.stateDir.appendingPathComponent("backups") }
}
#endif
