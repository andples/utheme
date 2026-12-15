import Foundation

/// The system as seen from a scratch home (`UTHEME_HOME` pointing anywhere but the real
/// home). Files follow `Paths.home`, but the desktop picture, light/dark, the accent and
/// other macOS defaults, and running apps belong to the whole Mac, so a scratch run must not
/// touch them. This runner fakes them instead:
///
/// - `defaults read/read-type/write/delete` go to a fake store in the scratch state dir
///   (`scratch-system.json`). A key the fake store has never seen is read from the real
///   defaults (reading changes nothing), so baselines and restores behave as on the Mac.
/// - `osascript` is never run. Setting light/dark records `AppleInterfaceStyle` in the fake
///   store; the wallpaper scripts read and set fake desktops; any other script is skipped.
/// - Every other command (signals to running apps, `tmux source-file`, `sketchybar
///   --reload`, …) is skipped, except a few that only read (`pgrep`) or stay inside
///   their own target (`git clone` for imports).
/// - Effects that bypass the runner (the colour-change notification, Terminal.app's
///   profile in its preferences) check `scratch` and record themselves here instead.
///
/// Each skipped effect is noted, so the CLI and the app can say what didn't happen.
/// `Engine` uses this automatically when `Paths.isRealHome` is false and no runner was
/// passed in; tests that pass their own runner are unaffected.
public final class ScratchSystem: SystemRunner, @unchecked Sendable {
    let inner: SystemRunner
    let store: Store
    private let log = Log()

    /// Commands that are safe from a scratch home: they only read, or only write where
    /// they're told (an import clones into a temp dir).
    static let passThrough: Set<String> = ["git", "pgrep", "which", "sw_vers", "uname"]

    public init(inner: SystemRunner, paths: Paths) {
        self.inner = inner
        self.store = Store(file: paths.stateDir.appendingPathComponent("scratch-system.json"))
    }

    private init(inner: SystemRunner, store: Store) {
        self.inner = inner
        self.store = store
    }

    /// A runner sharing this one's fake defaults and desktops but with its own list of
    /// skipped effects, so each integration's result can name its own.
    public func child() -> ScratchSystem { ScratchSystem(inner: inner, store: store) }

    /// What was faked or skipped so far, in order, without repeats.
    public var skipped: [String] { log.items }

    /// Returns `skipped` and clears it.
    public func drain() -> [String] { log.drain() }

    /// Records an effect that was left out (for the ones that bypass `run`).
    public func note(_ what: String) { log.add(what) }

    // MARK: SystemRunner

    public var isMac: Bool { inner.isMac }
    public var scratch: ScratchSystem? { self }
    public func which(_ name: String) -> URL? { inner.which(name) }
    public func isRunning(_ process: String) -> Bool { inner.isRunning(process) }
    public func appInstalled(_ appName: String) -> URL? { inner.appInstalled(appName) }

    public func run(_ argv: [String], input: String?, timeout: Double) -> CommandResult {
        guard let first = argv.first else { return Self.result(127) }
        let name = (first as NSString).lastPathComponent
        switch name {
        case "defaults": return defaults(argv)
        case "osascript": return appleScript(argv)
        case "pkill", "killall":
            let target = argv.last ?? "?"
            let sig = argv.dropFirst().first { $0.hasPrefix("-") && $0 != "-a" && $0 != "-x" }.map { "SIG" + $0.dropFirst() }
            note("signal \(target)" + (sig.map { " (\($0))" } ?? ""))
            return Self.result(1) // "nothing matched": as if the app weren't running
        default:
            if Self.passThrough.contains(name) { return inner.run(argv, input: input, timeout: timeout) }
            note("run \(argv.joined(separator: " "))")
            return Self.result(0)
        }
    }

    static func result(_ status: Int32, _ stdout: String = "", _ stderr: String = "") -> CommandResult {
        CommandResult(status: status, stdout: stdout, stderr: stderr, timedOut: false)
    }

    // MARK: fake defaults

    func defaults(_ argv: [String]) -> CommandResult {
        guard argv.count >= 4 else {
            note(argv.joined(separator: " "))
            return Self.result(1, "", "not supported in a scratch home")
        }
        let (verb, domain, key) = (argv[1], argv[2], argv[3])
        let id = domain + "|" + key
        switch verb {
        case "read", "read-type":
            let entry: Store.Entry?
            if let e = store.defaults(id) { entry = e } else {
                // Never seen: the real value (reading changes nothing).
                let real = inner.run(["defaults", "read", domain, key], timeout: 3)
                guard real.ok else { return Self.result(1, "", "does not exist") }
                let t = inner.run(["defaults", "read-type", domain, key], timeout: 3)
                let type = t.stdout.replacingOccurrences(of: "Type is ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                entry = Store.Entry(value: real.stdout.trimmingCharacters(in: .whitespacesAndNewlines),
                                    type: type.isEmpty ? "string" : type)
            }
            guard let entry, let value = entry.value else { return Self.result(1, "", "does not exist") }
            return verb == "read" ? Self.result(0, value + "\n") : Self.result(0, "Type is \(entry.type ?? "string")\n")
        case "write":
            guard argv.count >= 5 else { return Self.result(1, "", "missing value") }
            var type = "string"
            var value = argv.last ?? ""
            if argv.count >= 6 {
                switch argv[4] {
                case "-int", "-integer": type = "integer"
                case "-float": type = "float"
                case "-bool", "-boolean":
                    type = "boolean"
                    value = ["true", "yes", "1"].contains(value.lowercased()) ? "1" : "0"
                default: type = "string"
                }
            }
            store.setDefaults(id, Store.Entry(value: value, type: type))
            note("defaults write \(domain) \(key) \(argv.dropFirst(4).joined(separator: " "))")
            return Self.result(0)
        case "delete":
            let existed = (store.defaults(id).map { $0.value != nil })
                ?? inner.run(["defaults", "read", domain, key], timeout: 3).ok
            store.setDefaults(id, Store.Entry(value: nil, type: nil))
            note("defaults delete \(domain) \(key)")
            return existed ? Self.result(0) : Self.result(1, "", "does not exist")
        default:
            note(argv.joined(separator: " "))
            return Self.result(1, "", "not supported in a scratch home")
        }
    }

    // MARK: fake System Events

    func appleScript(_ argv: [String]) -> CommandResult {
        let script = argv.count >= 3 ? argv[2] : ""
        if script.contains("set dark mode to") {
            let dark = script.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("true")
            store.setDefaults("-g|AppleInterfaceStyle", dark ? Store.Entry(value: "Dark", type: "string") : Store.Entry(value: nil, type: nil))
            note("set appearance to \(dark ? "dark" : "light")")
            return Self.result(0)
        }
        if script.contains("repeat with d in desktops") {
            return Self.result(0, store.desktops.map { $0 + "\n" }.joined())
        }
        if let r = script.range(of: #"set picture of desktop (\d+) to POSIX file "(.*)""#, options: .regularExpression) {
            let m = String(script[r])
            let parts = m.split(separator: "\"")
            if let n = Int(m.split(separator: " ")[4]), parts.count >= 2 { store.setDesktop(n - 1, String(parts[1])) }
            note("set the wallpaper")
            return Self.result(0)
        }
        if let r = script.range(of: #"tell every desktop to set picture to POSIX file "(.*)""#, options: .regularExpression) {
            let parts = script[r].split(separator: "\"")
            if parts.count >= 2 { store.setAllDesktops(String(parts[1])) }
            note("set the wallpaper")
            return Self.result(0)
        }
        note("run AppleScript")
        return Self.result(0)
    }

    // MARK: state

    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        var items: [String] { lock.lock(); defer { lock.unlock() }; return list }
        func add(_ s: String) { lock.lock(); if !list.contains(s) { list.append(s) }; lock.unlock() }
        func drain() -> [String] { lock.lock(); defer { list = []; lock.unlock() }; return list }
    }

    /// The fake defaults and desktops, kept in the scratch state dir so they last across runs
    /// (a later `disable` sees what an earlier `set` faked).
    final class Store: @unchecked Sendable {
        struct Entry: Codable, Equatable {
            /// nil: deleted (as opposed to a key the store hasn't seen).
            var value: String?
            var type: String?
        }

        struct Contents: Codable {
            var defaults: [String: Entry] = [:]
            /// One fake screen until something sets it; never the real desktop.
            var desktops: [String] = ["/scratch/desktop.png"]
        }

        let file: URL
        private let lock = NSLock()

        init(file: URL) { self.file = file }

        private func load() -> Contents {
            guard let d = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(Contents.self, from: d) else { return Contents() }
            return c
        }

        private func update(_ change: (inout Contents) -> Void) {
            lock.lock(); defer { lock.unlock() }
            var c = load()
            change(&c)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let d = try? enc.encode(c) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? atomicWrite(d, to: file)
            }
        }

        func defaults(_ id: String) -> Entry? { lock.lock(); defer { lock.unlock() }; return load().defaults[id] }
        func setDefaults(_ id: String, _ e: Entry) { update { $0.defaults[id] = e } }
        var desktops: [String] { lock.lock(); defer { lock.unlock() }; return load().desktops }
        func setDesktop(_ i: Int, _ path: String) { update { c in if c.desktops.indices.contains(i) { c.desktops[i] = path } } }
        func setAllDesktops(_ path: String) { update { $0.desktops = $0.desktops.map { _ in path } } }
    }
}

extension SystemRunner {
    /// A runner for one integration's work: a `ScratchSystem` child (own list of skipped
    /// effects) from a scratch home, else the runner itself.
    func scoped() -> SystemRunner { scratch?.child() ?? self }
}
