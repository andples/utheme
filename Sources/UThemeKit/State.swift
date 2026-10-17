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

    public init() {}

    static func load(_ paths: Paths) -> State {
        guard let data = try? Data(contentsOf: paths.stateFile) else { return State() }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return (try? d.decode(State.self, from: data)) ?? State()
    }

    func save(_ paths: Paths) throws {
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
}
