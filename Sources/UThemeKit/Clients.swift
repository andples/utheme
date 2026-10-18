import Foundation

// Apps that follow utheme themselves (the client protocol, docs/CLIENT-PROTOCOL.md).
// They read theme.json + palette.json from the resolved `current`, watch the data
// folder for `current` being swapped (with a 1 s poll as backup), and report back with
// a heartbeat file. utheme never writes to them; it only reads heartbeats.
// macOS only for now: elsewhere this reports no clients, so nothing changes there.

public enum ClientProtocol {
    public static let version = 1
}

/// One running app's heartbeat: `~/.local/state/utheme/clients/<app>-<pid>.json`.
public struct ClientStatus: Codable, Sendable, Equatable {
    public var proto: Int
    public var app: String
    public var version: String?
    public var pid: Int32
    /// The generation it last applied, or nil if it fell back to its own theme.
    public var generation: String?
    /// Why it isn't following (e.g. "palette.json unreadable"), when generation is nil.
    public var error: String?

    enum CodingKeys: String, CodingKey { case proto = "protocol", app, version, pid, generation, error }

    /// Showing the current theme.
    public func isCurrent(_ generation: String?) -> Bool { generation != nil && self.generation == generation }
}

public enum Clients {
    public static func dir(_ paths: Paths) -> URL { paths.stateDir.appendingPathComponent("clients", isDirectory: true) }

    /// Live clients, oldest first. Heartbeats of processes that have exited are removed
    /// (they're utheme's own state files). Unreadable ones are skipped, never deleted.
    public static func list(_ paths: Paths, system: SystemRunner,
                            isAlive: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) -> [ClientStatus] {
        guard system.isMac else { return [] }
        let fm = FileManager.default
        let d = dir(paths)
        var out: [ClientStatus] = []
        for name in ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).sorted() where name.hasSuffix(".json") {
            let url = d.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let c = try? JSONDecoder().decode(ClientStatus.self, from: data) else { continue }
            if c.pid <= 0 || !isAlive(c.pid) { try? fm.removeItem(at: url); continue }
            out.append(c)
        }
        return out
    }
}
