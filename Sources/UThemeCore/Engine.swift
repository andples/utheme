import Foundation
#if canImport(Glibc)
import Glibc
#endif

public struct HookState: Sendable, Hashable {
    public var file: String
    public var present: Bool
}

public struct FileEdit: Sendable, Hashable {
    public var file: String
    public var diff: String
}

/// Status of one integration, for the Settings window and `utheme adapters`.
public struct AdapterStatus: Sendable, Identifiable {
    public var id: String { info.id }
    public var info: AdapterInfo
    public var enabled: Bool
    public var detection: Detection
    public var lastResult: AdapterResult?
    /// Hook files and whether each still has its block.
    public var hooks: [HookState]
    public var installed: Bool { if case .installed = detection { return true }; return false }
}

/// What enabling an integration will change, shown before asking for consent.
public struct EnablePreview: Sendable {
    public var adapter: AdapterInfo
    /// The diff for each hook file.
    public var edits: [FileEdit]
    /// Hooks that can't be added safely, with the reason.
    public var conflicts: [String]
    /// Per-switch changes it will make (keys, defaults, links).
    public var changes: [String]
    public var manual: String?
}

public struct DoctorItem: Sendable {
    public enum Severity: String, Sendable { case ok, warning, error }
    public var adapter: String?
    public var severity: Severity
    public var message: String
    public var fixable: Bool
}

/// The engine: everything the CLI and app do goes through here.
public final class Engine: @unchecked Sendable {
    public let paths: Paths
    public let system: SystemRunner
    /// The operating system's side: its own integrations and system-wide changes.
    public let platform: Platform
    public private(set) var config: Config
    public private(set) var library: ThemeLibrary
    public private(set) var adapters: [Adapter]
    public private(set) var adapterProblems: [String] = []
    /// Why config.toml couldn't be read, while no readable version has been seen (else the
    /// last good one stays in use).
    private var configProblem: String?
    private var configLoaded = false
    private let queue = DispatchQueue(label: "utheme.engine")
    /// macOS-wide defaults this apply actually changed ("domain|key"), so the colour
    /// notification goes out only when something did.
    private var changedDefaults: Set<String> = []

    /// Called (on the applying thread) the moment a switch becomes visible: files are
    /// written and reloads are firing. The app updates its own UI here, so it changes
    /// together with the terminal instead of after the slow system-wide steps; the commit
    /// says which light/dark and accent macOS is about to get, so the app can paint its own
    /// windows in them now.
    public var onCommitted: (@Sendable (Commit) -> Void)?
    var now: () -> Date = Date.init
    /// `templateKeys()`: adapter id → template → palette keys. Cleared by `reload()`.
    var templateKeyCache: [String: [String: Set<String>]]?
    let cacheLock = NSLock()

    /// The engine for one platform. Front ends use `Engine(paths:system:)` from UThemeKit,
    /// which picks the platform (`Platforms.native`); this is the seam underneath.
    public init(paths: Paths, system: SystemRunner, platform: Platform) {
        self.paths = paths
        self.system = system
        self.platform = platform
        self.config = Config()
        self.library = ThemeLibrary(themes: [])
        self.adapters = []
        reload()
    }

    /// The runner used when none is passed in: the live system, or a `ScratchSystem` around
    /// it from a scratch home, which must not change the real desktop (TESTING.md §4).
    public static func defaultSystem(for paths: Paths) -> SystemRunner {
        let live = LiveSystem(home: paths.home)
        return paths.isRealHome ? live : ScratchSystem(inner: live, paths: paths)
    }

    /// Re-reads config, themes and adapters from disk.
    public func reload() {
        do {
            config = try Config.load(paths)
            configLoaded = true
            configProblem = nil
        } catch { configProblem = configLoaded ? nil : "\(error)" }
        library = ThemeLibrary.load(paths: paths, config: config)
        var list: [Adapter] = platform.builtinAdapters + BuiltinAdapters.all
        var problems: [String] = []
        var ids = Set(list.map(\.info.id))
        // User adapters override built-in manifests with the same id.
        let user = ManifestAdapter.loadAll(from: paths.userAdaptersDir)
        problems += user.problems
        var manifests: [ManifestAdapter] = user.adapters
        if let dir = Resources.adaptersDir {
            let builtin = ManifestAdapter.loadAll(from: dir)
            problems += builtin.problems
            let userIDs = Set(user.adapters.map(\.info.id))
            manifests += builtin.adapters.filter { !userIDs.contains($0.info.id) }
        }
        for m in manifests where !ids.contains(m.info.id) {
            list.append(m)
            ids.insert(m.info.id)
        }
        adapters = list.filter { $0.info.platforms.contains(platform.id) }
            .sorted { ($0.info.category.rawValue, $0.info.name.lowercased()) < ($1.info.category.rawValue, $1.info.name.lowercased()) }
        adapterProblems = problems
        cacheLock.lock()
        templateKeyCache = nil
        cacheLock.unlock()
    }

    public var planContext: PlanContext {
        PlanContext(paths: paths, config: config, system: system,
                    templates: TemplateStore(userDir: paths.userTemplatesDir, adaptersDir: Resources.adaptersDir))
    }

    public func adapter(_ id: String) -> Adapter? { adapters.first { $0.info.id == id } }

    public var state: State { State.load(paths) }

    public var currentTheme: Theme? { state.current.flatMap { library.theme($0) } }

    public func updateConfig(_ change: (inout Config) -> Void) throws {
        try withLock {
            var c = try Config.loadForSaving(paths)
            change(&c)
            try saveConfig(&c)
            config = c
        }
        library = ThemeLibrary.load(paths: paths, config: config)
    }

    public func statuses() -> [AdapterStatus] {
        let ctx = planContext
        let st = state
        return adapters.map { a in
            let hooks = a.hooks(ctx).map { h -> HookState in
                let text = (try? String(contentsOf: h.file, encoding: .utf8)) ?? ""
                return HookState(file: paths.tildify(h.file), present: MarkerBlock.contains(text, id: a.info.id))
            }
            return AdapterStatus(info: a.info, enabled: config.isEnabled(a.info.id), detection: a.detect(ctx),
                                 lastResult: st.results.first { $0.id == a.info.id }, hooks: hooks)
        }
    }

    // MARK: - locking

    /// One switch at a time across the app and CLI.
    func withLock<T>(timeout: Double = 20, _ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: paths.stateDir, withIntermediateDirectories: true)
        let fd = open(paths.lockFile.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { throw UThemeError.io("cannot open lock file") }
        defer { close(fd) }
        let deadline = Date().addingTimeInterval(timeout)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            if Date() > deadline { throw UThemeError.locked }
            usleep(50_000)
        }
        defer { flock(fd, LOCK_UN) }
        return try queue.sync { try body() }
    }

    // MARK: - apply

    /// Applies a theme to every enabled integration (or just `only`).
    ///
    /// Using a theme installs it (docs/STORE.md): `install` defaults to `recordHistory`, so
    /// a deliberate switch (`set`, a picker click, Auto mode) adds it to the picker, while a
    /// ten-second trial or an undo (`recordHistory: false`) doesn't. Pass it explicitly to
    /// override. A dry run never installs.
    @discardableResult
    public func apply(_ themeID: String, only: Set<String>? = nil, dryRun: Bool = false,
                      recordHistory: Bool = true, install: Bool? = nil) throws -> ApplyReport {
        guard let theme = library.theme(themeID) else { throw UThemeError.notFound("no theme named “\(themeID)”") }
        if dryRun { return try plan(theme, only: only) }
        return try withLock {
            try applyLocked(theme, only: only, recordHistory: recordHistory, install: install ?? recordHistory)
        }
    }

    func selectedAdapters(_ only: Set<String>?) -> [Adapter] {
        adapters.filter { a in
            if let only { return only.contains(a.info.id) && config.isEnabled(a.info.id) }
            return config.isEnabled(a.info.id)
        }
    }

    func commonFiles(_ theme: Theme, generation: String) -> [GeneratedFile] {
        var files: [GeneratedFile] = []
        if let colors = try? Data(contentsOf: theme.directory.appendingPathComponent("colors.toml")) {
            files.append(GeneratedFile(path: "colors.toml", contents: colors))
        }
        let meta: [String: Any] = ["id": theme.id, "name": theme.name, "mode": theme.palette.mode,
                                   "generation": generation, "directory": theme.directory.path,
                                   "protocol": ClientProtocol.version]
        if let d = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
            files.append(GeneratedFile(path: "theme.json", contents: d))
        }
        if let d = try? JSONSerialization.data(withJSONObject: theme.palette.values, options: [.prettyPrinted, .sortedKeys]) {
            files.append(GeneratedFile(path: "palette.json", contents: d))
        }
        files.append(GeneratedFile(path: "osc", text: OSC.sequences(theme.palette)))
        files.append(GeneratedFile(path: "generation", text: generation + "\n"))
        return files
    }

    /// - Parameter everyAdapter: plan every adapter for this platform, enabled or not,
    ///   installed or not (the Studio's "what would my apps get").
    /// - Parameter styles: adapter id → colour style to render with instead of the
    ///   configured one (the Studio's style toggle); config.toml isn't touched.
    func plan(_ theme: Theme, only: Set<String>?, everyAdapter: Bool = false,
              styles: [String: String] = [:]) throws -> ApplyReport {
        var ctx = planContext
        for (k, v) in styles { ctx.config.styles[k] = v }
        var previews: [PlanPreview] = []
        var results: [AdapterResult] = []
        let list = everyAdapter ? adapters.filter { only?.contains($0.info.id) ?? true } : selectedAdapters(only)
        for a in list {
            if !everyAdapter, case .absent = a.detect(ctx) {
                results.append(AdapterResult(id: a.info.id, name: a.info.name, status: .skipped, message: "not installed"))
                continue
            }
            do {
                let p = try a.plan(theme, ctx)
                let files = p.files.map { f -> (String, String) in
                    let old = (try? String(contentsOf: paths.current.appendingPathComponent(f.path), encoding: .utf8)) ?? ""
                    let new = String(decoding: f.contents, as: UTF8.self)
                    return (f.path, old == new ? "(unchanged)" : TextDiff.lines(old: old, new: new, context: 1))
                }
                var preview = PlanPreview(adapter: a.info.id, files: files, changes: p.changes.map(\.summary),
                                          reloads: p.reloads.map(\.summary), notes: p.notes)
                preview.rendered = p.files.map { ($0.path, String(decoding: $0.contents, as: UTF8.self)) }
                previews.append(preview)
                results.append(AdapterResult(id: a.info.id, name: a.info.name, status: .ok, notes: p.notes))
            } catch {
                results.append(AdapterResult(id: a.info.id, name: a.info.name, status: .failed, message: "\(error)"))
            }
        }
        return ApplyReport(theme: theme, generation: nil, dryRun: true, results: results, preview: previews)
    }

    /// - Parameter trial: set for a trial (`tryTheme` / `tryDraft`): recorded in state so it can
    ///   be reverted, even after a crash. Any other full apply clears a pending trial.
    func applyLocked(_ theme: Theme, only: Set<String>?, recordHistory: Bool, install: Bool,
                     trial: TrialRecord? = nil) throws -> ApplyReport {
        // With a config that never loaded, every integration would look turned off.
        if configProblem != nil {
            config = try Config.loadForSaving(paths)
            (configLoaded, configProblem) = (true, nil)
        }
        let fm = FileManager.default
        let ctx = planContext
        var st = State.load(paths)
        let previous = st.current

        // 1. Plan everything first. Nothing has been touched yet.
        var planned: [(Adapter, AdapterPlan)] = []
        var results: [String: AdapterResult] = [:]
        var order: [String] = []
        for a in selectedAdapters(only) {
            order.append(a.info.id)
            guard case .installed = a.detect(ctx) else {
                results[a.info.id] = AdapterResult(id: a.info.id, name: a.info.name, status: .skipped, message: "not installed")
                continue
            }
            do {
                planned.append((a, try a.plan(theme, ctx)))
            } catch {
                results[a.info.id] = AdapterResult(id: a.info.id, name: a.info.name, status: .failed, message: "planning failed: \(error)")
            }
        }

        // 2. Stage a new generation directory.
        let gen = Self.generationID(theme)
        let genDir = paths.generationsDir.appendingPathComponent(gen)
        try fm.createDirectory(at: genDir, withIntermediateDirectories: true)
        do {
            // A partial apply keeps the other integrations' files.
            if only != nil, fm.isDirectory(paths.current) {
                for item in (try? fm.contentsOfDirectory(atPath: paths.current.path)) ?? [] {
                    try? fm.copyItem(at: paths.current.appendingPathComponent(item), to: genDir.appendingPathComponent(item))
                }
            }
            for f in commonFiles(theme, generation: gen) + planned.flatMap({ $0.1.files }) {
                let url = genDir.appendingPathComponent(f.path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.entryExists(url) { try fm.removeItem(at: url) }
                try f.contents.write(to: url)
            }
        } catch {
            try? fm.removeItem(at: genDir)
            throw UThemeError.io("could not stage theme files: \(error)")
        }

        // 3. Commit: atomically point `current` at the new generation.
        try swapCurrent(to: genDir)

        // 4–5. Side effects, timed so everything visible changes together. Writing files
        // takes milliseconds, so those go first, back to back; then every reload (Ghostty's
        // signal, tmux, …) fires at once, at the same moment the app is told (onCommitted).
        // Changes that are slow by nature (AppleScript, defaults, the wallpaper, light/dark)
        // run after that, while the reloads are in flight. One failure never stops the others.
        let actx = ApplyContext(paths: paths, system: system, theme: theme)
        var quick: [(Adapter, AdapterPlan)] = []
        var slow: [(Adapter, AdapterPlan)] = []
        for (a, p) in planned {
            if p.changes.allSatisfy(\.isFileWrite) { quick.append((a, p)) } else { slow.append((a, p)) }
        }
        for (a, p) in quick { results[a.info.id] = runChanges(a, p, &st, actx) }

        let timeout = config.reloadTimeout
        // Each integration's reloads get their own runner, so from a scratch home its result
        // can name what was skipped.
        var reloadSystems: [String: SystemRunner] = [:]
        for (a, p) in planned where !p.reloads.isEmpty { reloadSystems[a.info.id] = system.scoped() }
        let fastReloads: [(String, [Reload])] = quick.map { ($0.0.info.id, $0.1.reloads) }
        let inFlight = ReloadBatch()
        let group = DispatchGroup()
        let systems = reloadSystems
        DispatchQueue.global(qos: .userInteractive).async(group: group) {
            inFlight.set(ConcurrentMap.run(fastReloads) { (id, rs) -> (String, [String]) in
                (id, rs.compactMap { self.reload($0, timeout: timeout, using: systems[id]) })
            })
        }
        let changing = Set(planned.filter { !$0.1.changes.isEmpty }.map { $0.0.info.id })
        onCommitted?(Commit(theme: theme, look: platform.expectedLook(for: theme, changing: changing)))

        for (a, p) in slow { results[a.info.id] = runChanges(a, p, &st, actx) }
        let slowReloads: [(String, [Reload])] = slow.map { ($0.0.info.id, $0.1.reloads) }
        let slowErrors = ConcurrentMap.run(slowReloads) { (id, rs) -> (String, [String]) in
            (id, rs.compactMap { self.reload($0, timeout: timeout, using: systems[id]) })
        }
        group.wait()
        for (id, errs) in inFlight.get() + slowErrors where !errs.isEmpty {
            guard var r = results[id] else { continue }
            if r.status == .ok { r.status = .warning }
            r.message = ([r.message].compactMap { $0 } + errs).joined(separator: "; ")
            results[id] = r
        }
        for (id, sys) in systems {
            if let skipped = sys.scratch?.skipped, !skipped.isEmpty { results[id]?.notes.append(Self.scratchNote(skipped)) }
        }

        // 6. Journal.
        let finalResults = order.compactMap { results[$0] }
        st.current = theme.id
        st.generation = gen
        st.appliedAt = now()
        if only == nil { st.results = finalResults } else {
            st.results = st.results.filter { r in !finalResults.contains { $0.id == r.id } } + finalResults
        }
        if recordHistory, st.history.last != theme.id {
            st.history.append(theme.id)
            if st.history.count > 50 { st.history.removeFirst(st.history.count - 50) }
        }
        var endedTrial = false
        if let trial {
            st.trial = trial
        } else if only == nil, st.trial != nil {
            st.trial = nil
            endedTrial = true
        }
        try st.save(paths)
        // The tried draft's folder is only needed while it's applied.
        if endedTrial || (trial != nil && trial?.draftID == nil) { removeTrialFolder() }
        recordInstall(theme, install: install, previous: previous)
        pruneGenerations(keep: gen)
        log("applied \(theme.id) [\(gen)]: " + finalResults.map { "\($0.id)=\($0.status.rawValue)" }.joined(separator: " "))
        return ApplyReport(theme: theme, generation: gen, dryRun: false, results: finalResults, preview: [])
    }

    func runChanges(_ a: Adapter, _ p: AdapterPlan, _ st: inout State, _ shared: ApplyContext) -> AdapterResult {
        let start = Date()
        changedDefaults = []
        var problems: [String] = []
        var actx = shared
        actx.system = shared.system.scoped()
        for change in p.changes {
            if let err = execute(change, adapter: a.info.id, state: &st, actx) { problems.append(err) }
        }
        var notes = p.notes
        if let skipped = actx.system.scratch?.skipped, !skipped.isEmpty { notes.append(Self.scratchNote(skipped)) }
        let status: ResultStatus = problems.isEmpty ? (a.info.tier == .manual ? .manual : .ok)
            : (problems.count == p.changes.count && !p.changes.isEmpty ? .failed : .warning)
        return AdapterResult(id: a.info.id, name: a.info.name, status: status,
                             message: problems.isEmpty ? nil : problems.joined(separator: "; "),
                             notes: notes, milliseconds: Int(Date().timeIntervalSince(start) * 1000))
    }

    /// Whether system-wide effects are faked because `paths.home` is a scratch home.
    public var isScratch: Bool { system.scratch != nil }

    /// The note on an integration's result listing what a scratch home didn't do for real.
    static func scratchNote(_ skipped: [String]) -> String {
        "scratch home, real Mac left alone: " + skipped.joined(separator: "; ")
    }

    static func generationID(_ theme: Theme) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let safe = theme.id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return "\(f.string(from: Date()))-\(UUID().uuidString.prefix(4).lowercased())-\(safe)"
    }

    func swapCurrent(to genDir: URL) throws {
        let fm = FileManager.default
        let link = paths.current
        // A real directory here (not ours to swap) is moved aside, never deleted.
        if fm.isDirectory(link) && !fm.isSymlink(link) {
            try fm.moveItem(at: link, to: link.deletingLastPathComponent().appendingPathComponent("current.old-\(Int(Date().timeIntervalSince1970))"))
        }
        let tmp = link.deletingLastPathComponent().appendingPathComponent(".current-\(UUID().uuidString.prefix(8))")
        let relative = "generations/" + genDir.lastPathComponent
        try fm.createSymbolicLink(atPath: tmp.path, withDestinationPath: relative)
        if rename(tmp.path, link.path) != 0 {
            let err = String(cString: strerror(errno))
            try? fm.removeItem(at: tmp)
            throw UThemeError.io("could not switch current: \(err)")
        }
    }

    func pruneGenerations(keep: String, max: Int = 20) {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: paths.generationsDir.path)) ?? []).sorted()
        guard names.count > max else { return }
        // Keep the current generation plus the newest others, max in total.
        let others = names.filter { $0 != keep }
        for n in others.dropLast(max - 1) {
            try? fm.removeItem(at: paths.generationsDir.appendingPathComponent(n))
        }
    }

    // MARK: - executing changes

    /// Returns an error message, or nil on success.
    func execute(_ change: Change, adapter id: String, state st: inout State, _ actx: ApplyContext) -> String? {
        let fm = FileManager.default
        switch change {
        case .link(let at, let target):
            let dest = paths.current.appendingPathComponent(target)
            if fm.isSymlink(at) {
                let existing = (try? fm.destinationOfSymbolicLink(atPath: at.path)) ?? ""
                if existing == dest.path { st.addCreated(id, at); return nil }
                guard st.owns(id, at) || existing.hasPrefix(paths.dataDir.path) else {
                    return "\(paths.tildify(at)) is a link utheme didn't make; left alone"
                }
                try? fm.removeItem(at: at)
            } else if fm.fileExists(atPath: at.path) {
                guard mayReplace(at, id, st), !fm.isDirectory(at), let data = try? Data(contentsOf: at) else {
                    return "\(paths.tildify(at)) already exists; left alone"
                }
                do { _ = try UserFiles.backupFile(at, data, into: backupsDir(id)) } catch {
                    return "could not back up \(paths.tildify(at)): \(error)"
                }
                try? fm.removeItem(at: at)
            }
            do {
                try makeParents(of: at, id, &st)
                try fm.createSymbolicLink(atPath: at.path, withDestinationPath: dest.path)
                st.addCreated(id, at)
                return nil
            } catch { return "could not link \(paths.tildify(at)): \(error)" }

        case .copy(let source, let to):
            guard let data = try? Data(contentsOf: paths.current.appendingPathComponent(source)) else {
                return "missing generated file \(source)"
            }
            return writeOwned(data, to: to, id, &st)

        case .write(let at, let contents):
            return writeOwned(Data(contents.utf8), to: at, id, &st)

        case .setKey(let file, let format, let key, let raw, let create):
            let real = resolvingSymlinks(file)
            let exists = fm.fileExists(atPath: real.path)
            if !exists && !create { return "\(paths.tildify(file)) not found" }
            let text: String
            do {
                text = exists ? try EditGuard.checkReadable(Data(contentsOf: real), file) : ""
            } catch { return "\(error)" }
            let old: String? = format == .jsonc ? JSONCEdit.get(text, key: key) : KeyLineEdit.get(text, key: key)
            // If the user changed the value since utheme last set it, that's their choice now:
            // record it as the value to restore later.
            refreshBaseline(&st, id, file: file.path, key: key, current: old)
            recordBaseline(&st, id, BaselineEntry(kind: .key, target: file.path, key: key, format: format,
                                                  existed: old != nil, value: old, type: nil))
            if old == raw { st.setOurs(id, file.path, key, raw); return nil }
            let ours = st.ours(id, file.path, key)
            do {
                // On disk before the edit: after a crash, the original must still be known.
                st.setOurs(id, file.path, key, raw)
                try st.save(paths)
                if !exists { try makeParents(of: real, id, &st) }
                try UserFiles.edit(file, kind: .key(key, format), create: create, backups: backupsDir(id)) { t in
                    format == .jsonc ? try JSONCEdit.set(t, key: key, rawValue: raw) : KeyLineEdit.set(t, key: key, rawValue: raw)
                }
                if !exists { st.addCreatedKeyFile(id, real) }
                return nil
            } catch {
                st.setOurs(id, file.path, key, ours)
                return "could not set \(key) in \(paths.tildify(file)): \(error)"
            }

        case .defaults(let domain, let key, let value):
            let system = actx.system
            let read = system.run(["defaults", "read", domain, key], timeout: 3)
            let current = read.ok ? read.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            if !st.baselineContains(id, .defaults, domain, key) {
                let type = system.run(["defaults", "read-type", domain, key], timeout: 3)
                let t = type.stdout.replacingOccurrences(of: "Type is ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                recordBaseline(&st, id, BaselineEntry(kind: .defaults, target: domain, key: key, format: nil,
                                                      existed: current != nil, value: current,
                                                      type: current != nil ? t : nil))
            }
            // Already set: writing it again would only make apps redraw.
            let wanted: String? = { if case .delete = value { return nil }; return value.readBack }()
            if current == wanted { st.setOurs(id, domain, key, value.readBack); return nil }
            let ours = st.ours(id, domain, key)
            st.setOurs(id, domain, key, value.readBack)
            do { try st.save(paths) } catch { return "could not record the original \(key): \(error)" }
            let argv: [String]
            if case .delete = value { argv = ["defaults", "delete", domain, key] }
            else { argv = ["defaults", "write", domain, key] + value.args }
            let r = system.run(argv, timeout: 5)
            if case .delete = value, r.status == 1 { return nil } // already absent
            if r.ok { changedDefaults.insert(domain + "|" + key) } else { st.setOurs(id, domain, key, ours) }
            return r.ok ? nil : "defaults failed: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"

        case .darkMode(let dark):
            return platform.setDarkMode(dark, actx.system)

        case .wallpaper(let url):
            return platform.setWallpaper(url, actx.system)

        case .colorNotification:
            if !changedDefaults.isEmpty { platform.postColorChange(accent: changedDefaults.contains("-g|AppleAccentColor"), actx.system) }
            return nil

        case .custom(_, let run):
            return run(actx)
        }
    }

    /// Files outside our folders may be replaced only if we made them, or if
    /// the path is plainly utheme's (e.g. …/themes/utheme.toml).
    func mayReplace(_ url: URL, _ id: String, _ st: State) -> Bool {
        // Within the home folder only: a home called /Users/utheme doesn't make every file ours.
        st.owns(id, url) || paths.tildify(url).lowercased().contains("utheme")
    }

    func writeOwned(_ data: Data, to url: URL, _ id: String, _ st: inout State) -> String? {
        let fm = FileManager.default
        if fm.entryExists(url) {
            let existing = try? Data(contentsOf: url)
            if existing == data { st.addCreated(id, url); st.fingerprints[url.path] = fingerprint(data); return nil }
            guard mayReplace(url, id, st) else { return "\(paths.tildify(url)) already exists; left alone" }
            // Ours, but changed since we wrote it (or from a lost state file): keep a copy first.
            if let existing, st.fingerprints[url.path] != fingerprint(existing) {
                _ = try? UserFiles.backupFile(url, existing, into: backupsDir(id))
            }
            if fm.isSymlink(url) { try? fm.removeItem(at: url) }
        }
        do {
            try makeParents(of: url, id, &st)
            try atomicWrite(data, to: url)
            st.addCreated(id, url)
            st.fingerprints[url.path] = fingerprint(data)
            return nil
        } catch { return "could not write \(paths.tildify(url)): \(error)" }
    }

    /// Creates missing parent directories, remembering the top-most new one.
    func makeParents(of url: URL, _ id: String, _ st: inout State) throws {
        let fm = FileManager.default
        var dir = url.deletingLastPathComponent()
        var missing: [URL] = []
        while !fm.fileExists(atPath: dir.path) && dir.path != "/" {
            missing.append(dir)
            dir = dir.deletingLastPathComponent()
        }
        guard let top = missing.last else { return }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        st.addCreatedDir(id, top)
    }

    /// If a key no longer holds the value utheme set, the user changed it: that becomes
    /// the value to restore on disable.
    func refreshBaseline(_ st: inout State, _ id: String, file: String, key: String, current: String?) {
        guard var list = st.baseline[id],
              let i = list.firstIndex(where: { $0.kind == .key && $0.target == file && $0.key == key }),
              let ours = list[i].ours, current != ours else { return }
        list[i].existed = current != nil
        list[i].value = current
        list[i].ours = nil
        st.baseline[id] = list
    }

    func recordBaseline(_ st: inout State, _ id: String, _ e: BaselineEntry) {
        var list = st.baseline[id] ?? []
        if list.contains(where: { $0.kind == e.kind && $0.target == e.target && $0.key == e.key }) { return }
        list.append(e)
        st.baseline[id] = list
    }

    func reload(_ r: Reload, timeout: Double, using system: SystemRunner? = nil) -> String? {
        let system = system ?? self.system
        switch r {
        case .signal(let process, let sig):
            // macOS pkill skips its own ancestors unless -a: run from a shell inside Ghostty
            // (`utheme next`, `utheme pick`), it never signalled Ghostty, yet reported success.
            // Linux pkill has no -a (and no such exclusion). The signal must be the first
            // argument: after -a, macOS pkill reads "-USR2" as "-U SR2" (a user name).
            let argv = system.isMac ? ["pkill", "-\(sig)", "-a", "-x", process] : ["pkill", "-\(sig)", "-x", process]
            let res = system.run(argv, timeout: timeout)
            return res.status <= 1 ? nil : "could not signal \(process)" // 1 = not running
        case .command(let argv, let ifRunning):
            if let p = ifRunning, !system.isRunning(p) { return nil }
            let res = system.run(argv, timeout: timeout)
            if res.timedOut { return "\(argv[0]) timed out" }
            return res.ok ? nil : "\(argv[0]) failed: \(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))"
        case .appleScript(let script, let ifRunning):
            guard system.isMac else { return nil }
            if let p = ifRunning, !system.isRunning(p) { return nil }
            let res = system.run(["osascript", "-e", script], timeout: timeout)
            return res.ok ? nil : "AppleScript failed: \(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))"
        }
    }

    // MARK: - store (docs/STORE.md)

    /// Every theme utheme knows, installed or not, sorted like the library. The Store shows these.
    public var catalog: [Theme] { library.themes }

    /// The installed set as theme ids: config's `installed`, or while that key is missing,
    /// `defaultInstalled`. May name themes that no longer exist. User themes are installed
    /// whether or not they're listed.
    public var installedIDs: [String] { config.installed ?? Self.defaultInstalled(config, current: state.current) }

    /// The installed set for a config without an `installed` key: the starter themes, plus
    /// the current theme, favourites, `dark_theme` and `light_theme`, so an upgrade loses no
    /// theme anyone uses.
    public static func defaultInstalled(_ c: Config, current: String?) -> [String] {
        var out: [String] = []
        for id in ThemeLibrary.starterThemes + [current, c.darkTheme, c.lightTheme].compactMap({ $0 }) + c.favorites
        where !out.contains(id) { out.append(id) }
        return out
    }

    /// Whether the picker shows `theme`: user themes always, built-ins once installed.
    public func isInstalled(_ theme: Theme) -> Bool {
        theme.origin == .user || installedIDs.contains(theme.id)
    }

    /// The themes the picker shows, sorted like the library.
    public var installedThemes: [Theme] {
        let ids = Set(installedIDs)
        return library.themes.filter { $0.origin == .user || ids.contains($0.id) }
    }

    /// Installs themes (ids or names, as `library.theme` resolves them) so the picker shows
    /// them. Unknown names fail before anything is written; already-installed and user
    /// themes are left as they are. Only config.toml is written. Returns the themes.
    @discardableResult
    public func addThemes(_ ids: [String]) throws -> [Theme] {
        let themes = try ids.map { id -> Theme in
            guard let t = library.theme(id) else { throw UThemeError.notFound("no theme named “\(id)”") }
            return t
        }
        try withLock {
            var c = try Config.loadForSaving(paths)
            var list = c.installed ?? Self.defaultInstalled(c, current: State.load(paths).current)
            for t in themes where t.origin != .user && !list.contains(t.id) { list.append(t.id) }
            c.installed = list
            try saveConfig(&c)
            config = c
        }
        return themes
    }

    /// Hides built-in themes from the picker again (nothing is deleted) and unfavourites
    /// them. Refuses, before writing anything, the current theme (switch first), the user's
    /// own themes (always installed; delete the folder instead) and unknown names. Only
    /// config.toml is written. Returns the themes.
    @discardableResult
    public func removeThemes(_ ids: [String]) throws -> [Theme] {
        let current = state.current
        let themes = try ids.map { id -> Theme in
            guard let t = library.theme(id) else { throw UThemeError.notFound("no theme named “\(id)”") }
            if let why = removeRefusal(t, current: current) { throw UThemeError.invalid(why) }
            return t
        }
        let gone = Set(themes.map(\.id))
        try withLock {
            var c = try Config.loadForSaving(paths)
            let list = c.installed ?? Self.defaultInstalled(c, current: State.load(paths).current)
            c.installed = list.filter { !gone.contains($0) }
            c.favorites.removeAll { gone.contains($0) }
            for id in gone { c.unfile(id) }
            try saveConfig(&c)
            config = c
        }
        return themes
    }

    /// Why `removeThemes` would refuse `theme` (one of your own themes, or the current
    /// theme), or nil if it can be removed. The Store shows it on a disabled Remove button.
    public func removeRefusal(_ theme: Theme) -> String? { removeRefusal(theme, current: state.current) }

    func removeRefusal(_ t: Theme, current: String?) -> String? {
        if t.origin == .user {
            return "\(t.name) is one of your own themes, so it's always installed; to remove it, delete \(paths.tildify(t.directory))"
        }
        if t.id == current { return "\(t.name) is the current theme; switch to another one first" }
        return nil
    }

    /// The theme `next` (`step` 1) or `prev` (-1) switches to: around the favourites if two
    /// or more are installed, else around every installed theme. Nil if there's none.
    public func cycleTarget(_ step: Int) -> Theme? {
        let ring = rotation
        guard !ring.isEmpty else { return nil }
        let idx = ring.firstIndex { $0.id == state.current } ?? (step > 0 ? -1 : 0)
        return ring[((idx + step) % ring.count + ring.count) % ring.count]
    }

    /// `utheme random` and the picker's random key: any installed theme but the current one.
    public func randomTarget() -> Theme? {
        let installed = installedThemes
        guard let id = Engine.randomPick(installed.map(\.id), excluding: state.current) else { return nil }
        return installed.first { $0.id == id }
    }

    /// A random id from `ids` that isn't `current` (duplicates count once); nil when there's
    /// nothing else to pick. Shared by the CLI, the picker and the large preview.
    public static func randomPick(_ ids: [String], excluding current: String?) -> String? {
        var g = SystemRandomNumberGenerator()
        return randomPick(ids, excluding: current, using: &g)
    }

    public static func randomPick(_ ids: [String], excluding current: String?,
                                  using g: inout some RandomNumberGenerator) -> String? {
        var seen = Set<String>()
        let others = ids.filter { $0 != current && seen.insert($0).inserted }
        return others.randomElement(using: &g)
    }

    /// The result of `importTheme`.
    public struct ImportedTheme: Sendable {
        /// The theme, as the library now has it (installed).
        public var theme: Theme
        /// A share code for a theme utheme already had: nothing new was written.
        public var existed: Bool
        /// Files left out of an imported folder for safety.
        public var dropped: [String]
        /// Where a theme of yours with the same id was moved, if the import replaced one.
        public var replaced: URL?
    }

    /// Imports a share code (`ut1-…`), file, folder or git URL like `utheme import`, reloads
    /// the library and returns the theme. A code for a theme utheme already has (one of
    /// yours, or a built-in such as Nord's own code) finds it instead of making a copy, and
    /// installs it if it's a built-in.
    @discardableResult
    public func importTheme(_ source: String, id: String? = nil) throws -> ImportedTheme {
        let r: Importer.Result
        if ShareCode.looksLikeCode(source), !FileManager.default.fileExists(atPath: paths.expand(source).path) {
            r = try Importer.importCode(source, paths: paths, existing: library.themes, id: id)
        } else {
            r = try Importer.importTheme(source, paths: paths, system: system, id: id)
        }
        library = ThemeLibrary.load(paths: paths, config: config)
        guard let t = library.themes.first(where: { $0.id == r.id }) else {
            throw UThemeError.io("imported \(r.name) as \(r.id), but it didn't load; see `utheme doctor`")
        }
        if !isInstalled(t) { try addThemes([t.id]) }
        return ImportedTheme(theme: t, existed: r.existed, dropped: r.dropped, replaced: r.replaced)
    }

    /// Saves config.toml; call with the lock held. The first save writes out the derived
    /// installed set, so it stays put when the current theme changes.
    func saveConfig(_ c: inout Config) throws {
        if c.installed == nil { c.installed = Self.defaultInstalled(c, current: State.load(paths).current) }
        try c.save(paths)
    }

    /// After a switch (lock held): install the theme if asked, and write out the derived set
    /// while the config still lacks it, from the theme that was current before. A config
    /// that can't be saved never fails the switch that already happened.
    func recordInstall(_ theme: Theme, install: Bool, previous: String?) {
        guard var c = try? Config.load(paths) else { return } // unreadable: never saved over
        var list = c.installed ?? Self.defaultInstalled(c, current: previous)
        let add = install && theme.origin != .user && !list.contains(theme.id)
        guard add || c.installed == nil else { return }
        if add { list.append(theme.id) }
        c.installed = list
        do {
            try c.save(paths)
            config = c
        } catch {
            log("could not record \(theme.id) as installed: \(error)")
        }
    }

    // MARK: - undo

    /// Re-applies the previous theme in the history.
    @discardableResult
    public func undo() throws -> ApplyReport {
        // All under the lock: another process's switch in between would be lost on save.
        try withLock {
            var st = State.load(paths)
            guard st.history.count >= 2 else { throw UThemeError.invalid("nothing to undo") }
            st.history.removeLast()
            let prev = st.history.last!
            try st.save(paths)
            guard let theme = library.theme(prev) else { throw UThemeError.notFound("no theme named “\(prev)”") }
            return try applyLocked(theme, only: nil, recordHistory: false, install: false)
        }
    }

    // MARK: - enable / disable

    public func previewEnable(_ id: String) throws -> EnablePreview {
        guard let a = adapter(id) else { throw UThemeError.notFound("no integration “\(id)”") }
        let ctx = planContext
        var edits: [FileEdit] = []
        var conflicts: [String] = []
        for h in a.hooks(ctx) {
            let text = (try? String(contentsOf: h.file, encoding: .utf8)) ?? ""
            if let c = conflict(h, text, id) { conflicts.append(c); continue }
            let new = MarkerBlock.install(text, id: id, body: h.body, comment: h.comment, commentEnd: h.commentEnd, position: h.position)
            if new != text { edits.append(FileEdit(file: paths.tildify(h.file), diff: TextDiff.lines(old: text, new: new))) }
        }
        var changes: [String] = []
        if let theme = currentTheme ?? library.themes.first, let p = try? a.plan(theme, ctx) {
            changes = p.changes.map(\.summary)
        }
        return EnablePreview(adapter: a.info, edits: edits, conflicts: conflicts, changes: changes, manual: a.info.manualSteps)
    }

    func conflict(_ h: Hook, _ text: String, _ id: String) -> String? {
        guard let re = h.conflict else { return nil }
        let lines: [String]
        if case .tomlTable(let name) = h.position {
            lines = MarkerBlock.tableLines(text, name, excluding: id)
        } else {
            let ls = MarkerBlock.lines(text)
            let r = MarkerBlock.range(in: ls, id: id)
            lines = ls.enumerated().filter { r?.contains($0.offset) != true }.map(\.element)
        }
        for l in lines where re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil {
            return "\(paths.tildify(h.file)) already has “\(l.trimmingCharacters(in: .whitespaces))”; add this yourself instead:\n"
                + h.body.joined(separator: "\n")
        }
        return nil
    }

    /// Adds the integration's hooks, turns it on, and applies the current theme to it.
    /// Returns hook conflicts that need manual setup (the integration is still enabled).
    @discardableResult
    public func enable(_ id: String, applyNow: Bool = true) throws -> [String] {
        guard let a = adapter(id) else { throw UThemeError.notFound("no integration “\(id)”") }
        let ctx = planContext
        var conflicts: [String] = []
        try withLock {
            var c = try Config.loadForSaving(paths)
            var st = State.load(paths)
            for h in a.hooks(ctx) {
                let fm = FileManager.default
                let existed = fm.fileExists(atPath: resolvingSymlinks(h.file).path)
                let text: String
                do {
                    text = existed ? try EditGuard.checkReadable(Data(contentsOf: resolvingSymlinks(h.file)), h.file) : ""
                } catch { conflicts.append("\(paths.tildify(h.file)): \(error)"); continue }
                if let c = conflict(h, text, id) { conflicts.append(c); continue }
                if !existed { try makeParents(of: h.file, id, &st) }
                do {
                    let changed = try UserFiles.edit(h.file, kind: .hookInstall(id: id), create: h.create, backups: backupsDir(id)) { t in
                        MarkerBlock.install(t, id: id, body: h.body, comment: h.comment, commentEnd: h.commentEnd, position: h.position)
                    }
                    if changed && !existed {
                        var made = st.createdHookFiles[id] ?? []
                        if !made.contains(h.file.path) { made.append(h.file.path) }
                        st.createdHookFiles[id] = made
                    }
                } catch {
                    conflicts.append("\(paths.tildify(h.file)): \(error)")
                    continue
                }
                var list = st.hooks[id] ?? []
                if !list.contains(h.file.path) { list.append(h.file.path) }
                st.hooks[id] = list
            }
            try st.save(paths)
            c.adapters[id] = true
            try saveConfig(&c)
            config = c
        }
        if applyNow, let cur = currentTheme {
            try apply(cur.id, only: [id], recordHistory: false)
        }
        return conflicts
    }

    /// Chooses the colour style of an integration that offers several (`AdapterInfo.styles`)
    /// and, if it's on, re-applies the current theme to it. Only config.toml is written.
    public func setStyle(_ id: String, _ style: String) throws {
        guard let a = adapter(id) else { throw UThemeError.notFound("no integration “\(id)”") }
        guard !a.info.styles.isEmpty else { throw UThemeError.invalid("\(a.info.name) has no colour styles") }
        guard a.info.styles.contains(where: { $0.id == style }) else {
            throw UThemeError.invalid("\(a.info.name) has no style “\(style)”; choose " + a.info.styles.map(\.id).joined(separator: " or "))
        }
        try withLock {
            var c = try Config.loadForSaving(paths)
            c.styles[id] = style
            try saveConfig(&c)
            config = c
        }
        if config.isEnabled(id), let cur = currentTheme {
            try apply(cur.id, only: [id], recordHistory: false)
        }
    }

    func backupsDir(_ id: String) -> URL { paths.stateDir.appendingPathComponent("backups/\(id)") }

    func backup(_ file: URL, _ id: String) throws {
        let dir = paths.stateDir.appendingPathComponent("backups/\(id)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let dest = dir.appendingPathComponent("\(stamp)-\(file.lastPathComponent)")
        if !FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.copyItem(at: resolvingSymlinks(file), to: dest)
        }
    }

    /// Removes the integration's hooks, files and key changes, restoring the originals.
    /// Returns notes about anything deliberately left in place (e.g. a setting you changed yourself).
    @discardableResult
    public func disable(_ id: String) throws -> [String] {
        let ctx = planContext
        return try withLock {
            var c = try Config.loadForSaving(paths)
            var st = State.load(paths)
            _ = system.scratch?.drain()
            var notes = try undoAdapter(id, &st, ctx)
            try st.save(paths)
            c.adapters[id] = false
            try saveConfig(&c)
            config = c
            reloadRestored([id], ctx)
            if let skipped = system.scratch?.drain(), !skipped.isEmpty { notes.append(Self.scratchNote(skipped)) }
            return notes
        }
    }

    /// After hooks come out, signal running apps so they re-read the restored config instead
    /// of showing utheme's colours until restarted. Only signals: a command reload (e.g.
    /// `tmux source-file` of utheme's file) would re-apply the theme it just removed.
    func reloadRestored(_ ids: [String], _ ctx: PlanContext) {
        guard let theme = currentTheme ?? library.themes.first else { return }
        for id in ids {
            guard let a = adapter(id), let p = try? a.plan(theme, ctx) else { continue }
            for r in p.reloads { if case .signal = r { _ = reload(r, timeout: config.reloadTimeout) } }
        }
    }

    @discardableResult
    func undoAdapter(_ id: String, _ st: inout State, _ ctx: PlanContext) throws -> [String] {
        let fm = FileManager.default
        var problems: [String] = []
        var hookFiles = Set(st.hooks[id] ?? [])
        var expected: [String: [String]] = [:]
        if let a = adapter(id) {
            for h in a.hooks(ctx) { hookFiles.insert(h.file.path); expected[h.file.path] = h.body }
        }
        for path in hookFiles {
            let url = URL(fileURLWithPath: path)
            guard let text = try? String(contentsOf: url, encoding: .utf8), MarkerBlock.contains(text, id: id) else { continue }
            let rest = MarkerBlock.remove(text, id: id, keeping: expected[path])
            if rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               st.createdHookFiles[id]?.contains(path) == true {
                // We made this file and nothing else was ever added: remove it (backed up first).
                _ = try? UserFiles.backupFile(resolvingSymlinks(url), Data(text.utf8), into: backupsDir(id))
                try? fm.removeItem(at: url)
            } else {
                do {
                    try UserFiles.edit(url, kind: .hookRemove(id: id), create: false, backups: backupsDir(id)) { t in
                        MarkerBlock.remove(t, id: id, keeping: expected[path])
                    }
                } catch { problems.append("\(paths.tildify(url)): \(error)") }
            }
        }
        st.hooks[id] = nil
        st.createdHookFiles[id] = nil

        // Originals that couldn't be put back now (a read-only file, say) stay recorded, so
        // turning it off again can finish the job.
        var unrestored: [BaselineEntry] = []
        for e in (st.baseline[id] ?? []).reversed() {
            switch e.kind {
            case .key:
                let url = URL(fileURLWithPath: e.target)
                guard fm.fileExists(atPath: url.path) else { continue }
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    problems.append("\(paths.tildify(url)) can't be read; \(e.key) wasn't put back")
                    unrestored.append(e)
                    continue
                }
                let format = e.format ?? .toml
                let current = format == .jsonc ? JSONCEdit.get(text, key: e.key) : KeyLineEdit.get(text, key: e.key)
                // Only put the original back if the value is still the one utheme set.
                // If you changed it yourself since, your choice stays.
                if let ours = e.ours, current != ours {
                    problems.append("kept your own \(e.key) in \(paths.tildify(url))")
                    continue
                }
                do {
                    try UserFiles.edit(url, kind: e.existed ? .key(e.key, format) : .keyRemove(e.key, format),
                                       create: false, backups: backupsDir(id)) { t in
                        if format == .jsonc {
                            return e.existed ? try JSONCEdit.set(t, key: e.key, rawValue: e.value ?? "null")
                                : try JSONCEdit.remove(t, key: e.key)
                        }
                        return e.existed ? KeyLineEdit.set(t, key: e.key, rawValue: e.value ?? "\"\"")
                            : KeyLineEdit.remove(t, key: e.key)
                    }
                } catch {
                    problems.append("\(paths.tildify(url)): \(error)")
                    unrestored.append(e)
                }
            case .defaults:
                if let ours = e.ours {
                    let now = system.run(["defaults", "read", e.target, e.key], timeout: 3)
                    let cur = now.ok ? now.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
                    // utheme's value can be "unset" (multicolour accent): no value reads as "".
                    if (cur ?? "") != ours { problems.append("kept your own \(e.key) setting"); continue }
                }
                if e.existed, let v = e.value {
                    let flag: String
                    switch e.type ?? "string" {
                    case "integer": flag = "-int"
                    case "float": flag = "-float"
                    case "boolean": flag = "-bool"
                    default: flag = "-string"
                    }
                    let val = flag == "-bool" ? (v == "1" ? "true" : "false") : v
                    _ = system.run(["defaults", "write", e.target, e.key, flag, val], timeout: 5)
                } else {
                    _ = system.run(["defaults", "delete", e.target, e.key], timeout: 5)
                }
                if e.target == "-g" { platform.postColorChange(accent: true, system) }
            }
        }
        st.baseline[id] = unrestored.isEmpty ? nil : unrestored.reversed()

        // Files and links utheme created: removed only while they're still exactly what
        // utheme wrote. Anything you changed is kept.
        for path in st.created[id] ?? [] {
            let url = URL(fileURLWithPath: path)
            guard fm.entryExists(url) else { continue }
            if fm.isSymlink(url) {
                let dest = (try? fm.destinationOfSymbolicLink(atPath: url.path)) ?? ""
                if dest.hasPrefix(paths.dataDir.path) { try? fm.removeItem(at: url) }
                else { problems.append("kept \(paths.tildify(url)) (it now points somewhere else)") }
            } else if let fp = st.fingerprints[path], let data = try? Data(contentsOf: url), fingerprint(data) == fp {
                try? fm.removeItem(at: url)
            } else {
                problems.append("kept \(paths.tildify(url)) (it was changed after utheme wrote it)")
            }
        }
        // Settings files utheme created just to hold its key: removed only if now empty.
        for path in st.createdKeyFiles[id] ?? [] {
            let url = URL(fileURLWithPath: path)
            guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { continue }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || t == "{}" || ((try? JSONCEdit.scan(Array(text.utf8)))?.members.isEmpty == true && !text.contains("//") && !text.contains("/*")) {
                _ = try? UserFiles.backupFile(url, data, into: backupsDir(id))
                try? fm.removeItem(at: url)
            }
        }
        for path in st.fingerprints.keys where (st.created[id] ?? []).contains(path) { st.fingerprints[path] = nil }
        st.created[id] = nil
        st.createdKeyFiles[id] = nil
        for path in (st.createdDirs[id] ?? []).sorted(by: { $0.count > $1.count }) {
            removeIfEmpty(URL(fileURLWithPath: path))
        }
        st.createdDirs[id] = nil
        problems += adapter(id)?.cleanup(ctx) ?? []
        st.results.removeAll { $0.id == id }
        if !problems.isEmpty { log("disable \(id): " + problems.joined(separator: "; ")) }
        return problems
    }

    /// Removes a directory tree only if it holds no files (empty subfolders are fine).
    func removeIfEmpty(_ dir: URL) {
        let fm = FileManager.default
        guard fm.isDirectory(dir), !fm.isSymlink(dir) else { return }
        for item in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
            let sub = dir.appendingPathComponent(item)
            if fm.isDirectory(sub) && !fm.isSymlink(sub) { removeIfEmpty(sub) } else { return }
        }
        if ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty { try? fm.removeItem(at: dir) }
    }

    /// Disables every integration and deletes utheme's generated files and state.
    /// The config and user themes in ~/.config/utheme stay unless `removeConfig`.
    public func uninstall(removeConfig: Bool = false) throws {
        let ctx = planContext
        var unfinished = false
        try withLock {
            var st = State.load(paths)
            let ids = Set(config.adapters.keys).union(st.hooks.keys).union(st.created.keys).union(st.baseline.keys)
            for id in ids.sorted() { try undoAdapter(id, &st, ctx) }
            reloadRestored(ids.sorted(), ctx)
            try st.save(paths)
            unfinished = !st.baseline.isEmpty
        }
        let fm = FileManager.default
        try? fm.removeItem(at: paths.dataDir)
        // The state dir holds the lock; clear its contents.
        for item in (try? fm.contentsOfDirectory(atPath: paths.stateDir.path)) ?? [] where item != "lock" && item != "backups" {
            // Originals that couldn't be put back are still in there.
            if unfinished && item == "state.json" { continue }
            try? fm.removeItem(at: paths.stateDir.appendingPathComponent(item))
        }
        if removeConfig {
            try? fm.removeItem(at: paths.configFile)
        } else if var c = try? Config.load(paths) {
            for k in c.adapters.keys { c.adapters[k] = false }
            try? saveConfig(&c)
            config = c
        }
    }

    // MARK: - doctor

    public func doctor() -> [DoctorItem] {
        var items: [DoctorItem] = []
        let fm = FileManager.default
        let st = state
        if Resources.root == nil {
            items.append(DoctorItem(adapter: nil, severity: .error, message: "built-in themes and adapters not found (set UTHEME_RESOURCES)", fixable: false))
        }
        do { _ = try Config.load(paths) } catch {
            items.append(DoctorItem(adapter: nil, severity: .error, message: "\(paths.tildify(paths.configFile)) can't be read, so settings can't be saved: \(error)", fixable: false))
        }
        if State.isDamaged(paths) {
            items.append(DoctorItem(adapter: nil, severity: .error, message: "\(paths.tildify(paths.stateFile)) is damaged, so utheme has forgotten the original values of the settings it changed; they're in the backups folder beside it", fixable: false))
        }
        for p in library.problems + adapterProblems {
            items.append(DoctorItem(adapter: nil, severity: .warning, message: p, fixable: false))
        }
        if let cur = st.current {
            if library.theme(cur) == nil {
                items.append(DoctorItem(adapter: nil, severity: .warning, message: "current theme “\(cur)” no longer exists", fixable: false))
            }
            if !fm.fileExists(atPath: paths.current.appendingPathComponent("generation").path) {
                items.append(DoctorItem(adapter: nil, severity: .error, message: "\(paths.tildify(paths.current)) is missing or broken", fixable: true))
            }
        } else {
            items.append(DoctorItem(adapter: nil, severity: .warning, message: "no theme applied yet", fixable: false))
        }
        for s in statuses() where s.enabled {
            if !s.installed {
                items.append(DoctorItem(adapter: s.id, severity: .warning, message: "\(s.info.name) is enabled but not installed", fixable: false))
                continue
            }
            for w in adapter(s.id)?.warnings(planContext) ?? [] {
                items.append(DoctorItem(adapter: s.id, severity: .warning, message: w, fixable: false))
            }
            for h in s.hooks where !h.present {
                items.append(DoctorItem(adapter: s.id, severity: .error, message: "hook missing from \(h.file)", fixable: true))
            }
            for path in st.created[s.id] ?? [] {
                let url = URL(fileURLWithPath: path)
                if fm.isSymlink(url) && !fm.fileExists(atPath: url.path) {
                    items.append(DoctorItem(adapter: s.id, severity: .error, message: "broken link \(paths.tildify(url))", fixable: true))
                } else if !fm.entryExists(url) {
                    items.append(DoctorItem(adapter: s.id, severity: .warning, message: "\(paths.tildify(url)) was removed", fixable: true))
                }
            }
            if let r = s.lastResult, r.status == .failed || r.status == .warning {
                items.append(DoctorItem(adapter: s.id, severity: r.status == .failed ? .error : .warning,
                                        message: "last switch: \(r.message ?? r.status.rawValue)", fixable: true))
            }
        }
        if items.isEmpty { items.append(DoctorItem(adapter: nil, severity: .ok, message: "everything looks good", fixable: false)) }
        return items
    }

    /// Re-adds missing hooks and re-applies the current theme.
    public func fix() throws -> ApplyReport? {
        for id in config.adapters.filter({ $0.value }).map(\.key).sorted() {
            if let a = adapter(id), case .installed = a.detect(planContext) { _ = try? enable(id, applyNow: false) }
        }
        guard let cur = currentTheme else { return nil }
        return try apply(cur.id, recordHistory: false)
    }

    // MARK: - auto mode

    /// The theme Auto mode wants for an appearance.
    public func autoTheme(dark: Bool) -> Theme? {
        if let id = dark ? config.darkTheme : config.lightTheme, let t = library.theme(id) { return t }
        guard let cur = currentTheme else { return nil }
        if cur.isLight != dark { return cur }
        return library.partner(of: cur)
    }

    // MARK: - log

    func log(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = "\(stamp) \(line)\n"
        let url = paths.logFile
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(Data(entry.utf8))
            try? h.close()
            if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 512_000,
               let text = try? String(contentsOf: url, encoding: .utf8) {
                try? atomicWrite(String(text.suffix(256_000)), to: url)
            }
        } else {
            try? atomicWrite(entry, to: url)
        }
    }
}

extension State {
    func baselineContains(_ id: String, _ kind: BaselineEntry.Kind, _ target: String, _ key: String) -> Bool {
        baseline[id]?.contains { $0.kind == kind && $0.target == target && $0.key == key } ?? false
    }
}

/// OSC 4/10/11/12/17/19 palette sequences (Omarchy's omarchy-theme-osc): any
/// terminal that understands them recolours instantly.
public enum OSC {
    public static func sequences(_ p: Palette) -> String {
        var s = ""
        func emit(_ code: Int, _ key: String) {
            guard let v = p[key], !v.isEmpty else { return }
            s += "\u{1b}]\(code);\(v)\u{7}"
        }
        emit(10, "foreground")
        emit(11, "background")
        emit(12, "cursor")
        emit(17, "selection_background")
        emit(19, "selection_foreground")
        for i in 0..<16 {
            if let v = p["color\(i)"], !v.isEmpty { s += "\u{1b}]4;\(i);\(v)\u{7}" }
        }
        return s
    }
}

/// The fast reloads' errors, handed back from the background batch.
final class ReloadBatch: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [(String, [String])] = []
    func set(_ v: [(String, [String])]) { lock.lock(); value = v; lock.unlock() }
    func get() -> [(String, [String])] { lock.lock(); defer { lock.unlock() }; return value }
}

enum ConcurrentMap {
    static func run<T, R>(_ items: [T], _ f: @escaping (T) -> R) -> [R] {
        guard !items.isEmpty else { return [] }
        let lock = NSLock()
        var out = [R?](repeating: nil, count: items.count)
        DispatchQueue.concurrentPerform(iterations: items.count) { i in
            let r = f(items[i])
            lock.lock(); out[i] = r; lock.unlock()
        }
        return out.compactMap { $0 }
    }
}
