import Foundation

/// What utheme remembers between runs (`~/.local/state/utheme/state.json`):
/// the current theme, history for undo, and everything needed to put the
/// user's files back exactly as they were (`disable`, `uninstall`).
public struct State: Codable, Sendable, Equatable {
    public var current: String?
    public var generation: String?
    public var appliedAt: Date?
    /// Applied theme ids, oldest first. The last is the current theme.
    public var history: [String] = []
    public var results: [AdapterResult] = []
    /// Per adapter: the original value of every key or default utheme changed, recorded before the first change.
    public var baseline: [String: [BaselineEntry]] = [:]
    /// Per adapter: files and links utheme created outside its own folders.
    public var created: [String: [String]] = [:]
    /// Per adapter: directories utheme created (removed on disable if empty).
    public var createdDirs: [String: [String]] = [:]
    /// Per adapter: files that carry a utheme hook block.
    public var hooks: [String: [String]] = [:]
    /// Hook files that didn't exist before utheme; deleted on disable if nothing else was added.
    public var createdHookFiles: [String: [String]] = [:]
    /// Settings files utheme created to hold one key; deleted on disable only if empty again.
    public var createdKeyFiles: [String: [String]] = [:]
    /// Path → fingerprint of what utheme last wrote there, so it only ever deletes its own unchanged files.
    public var fingerprints: [String: String] = [:]
    /// A trial in progress (a ten-second Try, or a Studio draft tried on the system): what
    /// to go back to. Set only by `Engine.tryTheme` / `tryDraft`; any other full apply clears
    /// it. Still set at launch means utheme quit mid-trial, and `revertTrial` puts it back.
    public var trial: TrialRecord?

    public init() {}

    enum CodingKeys: String, CodingKey {
        case current, generation, appliedAt, history, results, baseline, created, createdDirs, hooks, createdHookFiles
        case createdKeyFiles, fingerprints, trial
    }

    // Every field is optional on disk, so older and newer state files both load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        current = try c.decodeIfPresent(String.self, forKey: .current)
        generation = try c.decodeIfPresent(String.self, forKey: .generation)
        appliedAt = try c.decodeIfPresent(Date.self, forKey: .appliedAt)
        history = try c.decodeIfPresent([String].self, forKey: .history) ?? []
        results = try c.decodeIfPresent([AdapterResult].self, forKey: .results) ?? []
        baseline = try c.decodeIfPresent([String: [BaselineEntry]].self, forKey: .baseline) ?? [:]
        created = try c.decodeIfPresent([String: [String]].self, forKey: .created) ?? [:]
        createdDirs = try c.decodeIfPresent([String: [String]].self, forKey: .createdDirs) ?? [:]
        hooks = try c.decodeIfPresent([String: [String]].self, forKey: .hooks) ?? [:]
        createdHookFiles = try c.decodeIfPresent([String: [String]].self, forKey: .createdHookFiles) ?? [:]
        createdKeyFiles = try c.decodeIfPresent([String: [String]].self, forKey: .createdKeyFiles) ?? [:]
        fingerprints = try c.decodeIfPresent([String: String].self, forKey: .fingerprints) ?? [:]
        trial = try? c.decodeIfPresent(TrialRecord.self, forKey: .trial)
    }

    package static func load(_ paths: Paths) -> State {
        guard let data = try? Data(contentsOf: paths.stateFile) else { return State() }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return (try? d.decode(State.self, from: data)) ?? State()
    }

    /// The file is there but isn't a state file any more (a partial copy, a bad edit).
    static func isDamaged(_ paths: Paths) -> Bool {
        guard let data = try? Data(contentsOf: paths.stateFile) else { return false }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return (try? d.decode(State.self, from: data)) == nil
    }

    func save(_ paths: Paths) throws {
        // It holds the user's original values: a damaged one is set aside, not overwritten.
        if Self.isDamaged(paths) {
            let aside = paths.stateDir.appendingPathComponent("backups/state-damaged-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.createDirectory(at: aside.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: aside.path) { try FileManager.default.copyItem(at: paths.stateFile, to: aside) }
        }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        try atomicWrite(try e.encode(self), to: paths.stateFile)
    }

    mutating func addCreated(_ id: String, _ url: URL) {
        var list = created[id] ?? []
        if !list.contains(url.path) { list.append(url.path) }
        created[id] = list
    }

    mutating func addCreatedDir(_ id: String, _ url: URL) {
        var list = createdDirs[id] ?? []
        if !list.contains(url.path) { list.append(url.path) }
        createdDirs[id] = list
    }

    func owns(_ id: String, _ url: URL) -> Bool { created[id]?.contains(url.path) ?? false }

    mutating func addCreatedKeyFile(_ id: String, _ url: URL) {
        var list = createdKeyFiles[id] ?? []
        if !list.contains(url.path) { list.append(url.path) }
        createdKeyFiles[id] = list
    }

    /// Remembers the value utheme last set, so a later restore can tell whether you've changed it since.
    func ours(_ id: String, _ target: String, _ key: String) -> String? {
        baseline[id]?.first { $0.target == target && $0.key == key }?.ours
    }

    mutating func setOurs(_ id: String, _ target: String, _ key: String, _ value: String?) {
        guard var list = baseline[id], let i = list.firstIndex(where: { $0.target == target && $0.key == key }) else { return }
        list[i].ours = value
        baseline[id] = list
    }
}

/// A theme being tried (State.trial).
public struct TrialRecord: Codable, Sendable, Equatable {
    /// The id it was applied under (a Studio draft: the id it would be saved as).
    public var themeID: String
    public var name: String
    /// The theme to go back to.
    public var previous: String?
    /// Set when it's a Studio draft (applied from `Paths.studioTrialDir`, not the library).
    public var draftID: String?
    public var startedAt: Date

    public init(themeID: String, name: String, previous: String?, draftID: String? = nil, startedAt: Date = Date()) {
        self.themeID = themeID; self.name = name; self.previous = previous
        self.draftID = draftID; self.startedAt = startedAt
    }
}

public struct BaselineEntry: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case key, defaults }
    public var kind: Kind
    /// File path (key) or defaults domain.
    public var target: String
    public var key: String
    public var format: KeyFormat?
    public var existed: Bool
    /// Raw value text (JSON/TOML literal for keys; `defaults read` output for defaults).
    public var value: String?
    /// For defaults: integer / float / boolean / string.
    public var type: String?
    /// The value utheme last set. Restores happen only while the value is still this.
    public var ours: String?
}

public enum ResultStatus: String, Codable, Sendable {
    /// Applied (and reloaded where the app supports it).
    case ok
    /// Applied, but something needs the user's attention (see message).
    case warning
    /// Not applied.
    case failed
    /// Enabled but the app isn't installed.
    case skipped
    /// Prepared; finishing needs a manual step.
    case manual
}

public struct AdapterResult: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var status: ResultStatus
    public var message: String?
    public var notes: [String] = []
    public var milliseconds: Int = 0

    public init(id: String, name: String, status: ResultStatus, message: String? = nil, notes: [String] = [], milliseconds: Int = 0) {
        self.id = id; self.name = name; self.status = status; self.message = message
        self.notes = notes; self.milliseconds = milliseconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        status = (try? c.decode(ResultStatus.self, forKey: .status)) ?? .warning
        message = try c.decodeIfPresent(String.self, forKey: .message)
        notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
        milliseconds = try c.decodeIfPresent(Int.self, forKey: .milliseconds) ?? 0
    }
}

public struct ApplyReport: Sendable {
    public var theme: Theme
    public var generation: String?
    public var dryRun: Bool
    public var results: [AdapterResult]
    /// Dry run only: what would happen, per adapter.
    public var preview: [PlanPreview]

    public var failures: [AdapterResult] { results.filter { $0.status == .failed } }
}

public struct PlanPreview: Sendable {
    public var adapter: String
    /// (path in current/, diff against the file there now)
    public var files: [(String, String)]
    public var changes: [String]
    public var reloads: [String]
    public var notes: [String]
    /// (path in current/, the full rendered text): the Studio's read-only file view.
    public var rendered: [(String, String)] = []
}
