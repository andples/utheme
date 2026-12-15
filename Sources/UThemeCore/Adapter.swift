import Foundation

public enum AdapterCategory: String, Sendable, Codable, CaseIterable {
    case system, terminal, editor, shell, cli, desktop, app

    public var title: String {
        switch self {
        case .system: return "macOS"
        case .terminal: return "Terminals"
        case .editor: return "Editors"
        case .shell: return "Shell"
        case .cli: return "Command-line tools"
        case .desktop: return "Desktop"
        case .app: return "Apps"
        }
    }
}

/// How an integration reaches its app (DESIGN §1.3), shown as a badge.
public enum AdapterTier: String, Sendable, Codable {
    /// Selects the app's own built-in theme by name when the theme has one.
    case native
    /// Generates a theme file the app includes or loads.
    case generated
    /// App-specific code: AppleScript, `defaults`, private formats.
    case hardcoded
    /// Can't be automated; utheme prepares a file and tells you what to do.
    case manual
}

public struct AdapterInfo: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var category: AdapterCategory
    public var tier: AdapterTier
    public var summary: String
    /// Platforms it applies to ("macos", "linux").
    public var platforms: [String]
    /// Text shown when the adapter can only be finished by hand.
    public var manualSteps: String?
    /// Experimental adapters are listed separately and never pre-selected.
    public var experimental: Bool
    /// Colour styles the integration offers (`[[style]]` in its manifest), the default
    /// first. Empty for most. See DESIGN §12, "Scrollback keeps old colours".
    public var styles: [AdapterStyle] = []
    /// Optional adapters work fine but change something people may want to decide on
    /// themselves (e.g. git's colours): offered, never pre-selected, and skipped by
    /// `utheme setup -y`. `optional = true` in a manifest.
    public var optional: Bool = false

    public init(id: String, name: String, category: AdapterCategory, tier: AdapterTier, summary: String,
                platforms: [String], manualSteps: String?, experimental: Bool,
                styles: [AdapterStyle] = [], optional: Bool = false) {
        self.id = id
        self.name = name
        self.category = category
        self.tier = tier
        self.summary = summary
        self.platforms = platforms
        self.manualSteps = manualSteps
        self.experimental = experimental
        self.styles = styles
        self.optional = optional
    }
}

/// One way an integration can colour its app, e.g. `palette` (refer to the terminal's
/// 16 colours, so a switch recolours text already in the scrollback) or `exact`
/// (the theme's own RGB values). Chosen per integration in `[styles]` in config.toml.
public struct AdapterStyle: Sendable, Equatable {
    public var id: String
    public var summary: String

    public init(id: String, summary: String) {
        self.id = id
        self.summary = summary
    }
}

public enum Detection: Sendable, Equatable {
    case installed(String)
    case absent
}

/// A one-time edit made when an integration is enabled (and undone when it's disabled).
public struct Hook: Sendable, Equatable {
    public var file: URL
    public var body: [String]
    public var comment: String
    /// Closes a block comment ("*/") for formats without line comments, like CSS.
    public var commentEnd: String = ""
    public var position: HookPosition
    /// Create the file if it doesn't exist (e.g. a fresh ~/.zshrc).
    public var create: Bool
    /// Lines (in the table named by `.tomlTable`, else anywhere) that would clash with the hook.
    public var conflict: NSRegularExpression?

    public static func == (a: Hook, b: Hook) -> Bool {
        a.file == b.file && a.body == b.body && a.comment == b.comment && a.position == b.position && a.create == b.create
    }
}

public enum DefaultsValue: Sendable, Equatable, Codable {
    case string(String)
    case int(Int)
    case float(Double)
    case bool(Bool)
    case delete

    /// How `defaults read` prints this value back.
    var readBack: String {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .float(let d): return String(d)
        case .bool(let b): return b ? "1" : "0"
        case .delete: return ""
        }
    }

    var args: [String] {
        switch self {
        case .string(let s): return ["-string", s]
        case .int(let i): return ["-int", String(i)]
        case .float(let d): return ["-float", String(d)]
        case .bool(let b): return ["-bool", b ? "true" : "false"]
        case .delete: return []
        }
    }
}

public enum KeyFormat: String, Sendable, Codable {
    case jsonc, toml
}

/// One side effect of applying a theme. Planned without side effects, then
/// executed by the Applier after the generation is committed.
public enum Change: Sendable, Equatable {
    /// Maintain a symlink at `at` pointing to `current/<target>`.
    case link(at: URL, target: String)
    /// Copy `current/<source>` to `to` (for apps that won't follow symlinks).
    case copy(source: String, to: URL)
    /// Write literal contents to a path outside utheme's folders (e.g. an extension manifest).
    case write(at: URL, contents: String)
    /// Set one key in a user file.
    case setKey(file: URL, format: KeyFormat, key: String, rawValue: String, createFile: Bool)
    case defaults(domain: String, key: String, value: DefaultsValue)
    case darkMode(Bool)
    case wallpaper(URL)
    /// Post the accent-changed distributed notification.
    case colorNotification
    /// Custom work for hardcoded adapters; must be idempotent.
    case custom(name: String, run: @Sendable (ApplyContext) -> String?)

    /// Plain file work (links, copies, writes, one-key edits): milliseconds, done first so
    /// everything visible changes together. The rest (defaults, AppleScript, wallpaper,
    /// light/dark, custom work) is slow by nature and runs after the reloads fire.
    public var isFileWrite: Bool {
        switch self {
        case .link, .copy, .write, .setKey: return true
        default: return false
        }
    }

    public static func == (a: Change, b: Change) -> Bool {
        switch (a, b) {
        case let (.link(x, y), .link(p, q)): return x == p && y == q
        case let (.copy(x, y), .copy(p, q)): return x == p && y == q
        case let (.write(x, y), .write(p, q)): return x == p && y == q
        case let (.setKey(a1, a2, a3, a4, a5), .setKey(b1, b2, b3, b4, b5)):
            return a1 == b1 && a2 == b2 && a3 == b3 && a4 == b4 && a5 == b5
        case let (.defaults(a1, a2, a3), .defaults(b1, b2, b3)): return a1 == b1 && a2 == b2 && a3 == b3
        case let (.darkMode(x), .darkMode(y)): return x == y
        case let (.wallpaper(x), .wallpaper(y)): return x == y
        case (.colorNotification, .colorNotification): return true
        case let (.custom(x, _), .custom(y, _)): return x == y
        default: return false
        }
    }

    public var summary: String {
        switch self {
        case .link(let at, let t): return "link \(at.path) → current/\(t)"
        case .copy(let s, let to): return "copy current/\(s) → \(to.path)"
        case .write(let at, _): return "write \(at.path)"
        case .setKey(let f, _, let k, let v, _): return "set \(k) = \(v) in \(f.path)"
        case .defaults(let d, let k, let v):
            if case .delete = v { return "defaults delete \(d) \(k)" }
            return "defaults write \(d) \(k) \(v.args.joined(separator: " "))"
        case .darkMode(let d): return "set appearance to \(d ? "dark" : "light")"
        case .wallpaper(let u): return "set wallpaper to \(u.path)"
        case .colorNotification: return "notify apps of the colour change"
        case .custom(let n, _): return n
        }
    }
}

public enum Reload: Sendable, Equatable {
    case signal(process: String, signal: String)
    case command(argv: [String], ifRunning: String?)
    case appleScript(script: String, ifRunning: String?)

    public var summary: String {
        switch self {
        case .signal(let p, let s): return "send SIG\(s) to \(p)"
        case .command(let a, _): return "run \(a.joined(separator: " "))"
        case .appleScript: return "run AppleScript"
        }
    }
}

public struct GeneratedFile: Sendable, Equatable {
    /// Relative to the generation directory (`current/`).
    public var path: String
    public var contents: Data

    public init(path: String, contents: Data) {
        self.path = path
        self.contents = contents
    }

    public init(path: String, text: String) {
        self.init(path: path, contents: Data(text.utf8))
    }
}

public struct AdapterPlan: Sendable {
    public var files: [GeneratedFile] = []
    public var changes: [Change] = []
    public var reloads: [Reload] = []
    /// Shown in the result (e.g. "theme has no native VS Code theme; using generated").
    public var notes: [String] = []

    public init() {}
}

/// What adapters see while planning. Read-only.
public struct PlanContext: Sendable {
    public var paths: Paths
    public var config: Config
    public var system: SystemRunner
    public var templates: TemplateStore
    /// Where generated files will live once committed (always `current/`).
    public var current: URL { paths.current }
}

/// What custom changes see while applying.
public struct ApplyContext: Sendable {
    public var paths: Paths
    public var system: SystemRunner
    public var theme: Theme
}

public protocol Adapter: Sendable {
    var info: AdapterInfo { get }
    func detect(_ ctx: PlanContext) -> Detection
    /// One-time edits made when enabled.
    func hooks(_ ctx: PlanContext) -> [Hook]
    /// The work for one theme switch. Must not have side effects.
    func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan
    /// Extra undo work when disabled, beyond the hooks, files and keys the engine tracks.
    /// Returns anything it couldn't put back, for the user.
    func cleanup(_ ctx: PlanContext) -> [String]
    /// Things `utheme doctor` should say while the integration is on.
    func warnings(_ ctx: PlanContext) -> [String]
    /// The template text this adapter renders colours from, by template name, for the
    /// Studio's "used by" (`TemplateKeys`). Adapters that set colours in Swift return none.
    func colorSources(_ templates: TemplateStore) -> [String: String]
}

extension Adapter {
    public func hooks(_ ctx: PlanContext) -> [Hook] { [] }
    public func cleanup(_ ctx: PlanContext) -> [String] { [] }
    public func warnings(_ ctx: PlanContext) -> [String] { [] }
    public func colorSources(_ templates: TemplateStore) -> [String: String] { [:] }
}

/// Finds templates: user templates dir first (Omarchy's override rule), then the adapter's folder.
public struct TemplateStore: Sendable {
    public var userDir: URL
    public var adaptersDir: URL?

    /// - Parameter adapterDir: the adapter's own folder; defaults to the built-in one for `adapter`.
    public func load(_ name: String, adapter: String, adapterDir: URL? = nil) throws -> String {
        var candidates = [userDir.appendingPathComponent(name)]
        if let d = adapterDir { candidates.append(d.appendingPathComponent(name)) }
        if let a = adaptersDir {
            candidates.append(a.appendingPathComponent(adapter).appendingPathComponent(name))
            candidates.append(a.appendingPathComponent("_shared").appendingPathComponent(name))
        }
        for c in candidates {
            if let s = try? String(contentsOf: c, encoding: .utf8) { return s }
        }
        throw UThemeError.notFound("template \(name) not found for \(adapter)")
    }
}

/// Render helper shared by adapters.
func renderer(for theme: Theme, _ ctx: PlanContext) -> TemplateRenderer {
    var context = theme.templateContext
    context["paths.current"] = ctx.paths.current.path
    context["paths.home"] = ctx.paths.home.path
    context["paths.current_tilde"] = ctx.paths.tildify(ctx.paths.current)
    // Omarchy lets a colour hold spaces and dashes, which in FZF_DEFAULT_OPTS would add
    // options of the theme's choosing (--preview runs a command). One word is enough for
    // any colour the templates write; plain hex values are untouched.
    var values = theme.palette.values
    let known = TemplateKeys.resolvedKeys.union(["accent"])
    for (k, v) in values where v.contains(" ")
        && (known.contains(k) || TemplateRenderer.suffixes.contains { k.hasSuffix($0.0) && known.contains(String(k.dropLast($0.0.count))) }) {
        values[k] = v.split(separator: " ").first.map(String.init) ?? ""
    }
    return TemplateRenderer(palette: Palette(values: values, warnings: theme.palette.warnings), context: context)
}
