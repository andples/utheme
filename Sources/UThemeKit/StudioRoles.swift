import Foundation

/// How the Studio lists colour keys (docs/STUDIO.md "Layout": the Roles list) and what
/// each key's contrast is measured against in the Inspector. Pure data over a `Palette`,
/// so it's the same on every platform and tested on Linux.
public enum StudioRoles {
    public struct Group: Sendable, Equatable, Identifiable {
        public var name: String
        public var keys: [String]
        public var id: String { name }
        public init(_ name: String, _ keys: [String]) { self.name = name; self.keys = keys }
    }

    /// Every editable colour key, grouped by role, in Omarchy's order. `cursor` isn't
    /// listed: Omarchy always sets it to `bright_foreground`. `mode` is a switch, not a row.
    public static let groups: [Group] = [
        Group("Base", ["background", "dark_background", "darker_background", "lighter_background",
                       "foreground", "dark_foreground", "light_foreground", "bright_foreground",
                       "muted", "selection", "selection_foreground"]),
        Group("Accent", ["accent"]),
        Group("ANSI", ["red", "yellow", "orange", "green", "cyan", "blue", "magenta", "brown"]),
        Group("Bright", ["bright_red", "bright_yellow", "bright_green", "bright_cyan", "bright_blue", "bright_magenta"]),
        Group("ANSI 16", (0..<16).map { "color\($0)" }),
    ]

    /// Every listed key, in list order.
    public static let keys: [String] = groups.flatMap(\.keys)

    /// One contrast readout: `key` against `against`, and the ratio the checks want (if any).
    public struct Contrast: Sendable, Equatable {
        public var against: String
        public var ratio: Double
        public var target: Double?
        public var passes: Bool { target.map { ratio >= $0 } ?? true }
    }

    static let backgrounds: Set<String> = ["background", "dark_background", "darker_background", "lighter_background", "color0"]

    /// What `key` usually sits on (or carries), for the Inspector's contrast readout:
    /// backgrounds against the foreground, `selection_foreground` against `selection`,
    /// everything else against the background. The target is the one `ThemeCheck` uses.
    public static func contrast(for key: String, in p: Palette) -> [Contrast] {
        func pair(_ a: String, _ b: String, _ target: Double?) -> Contrast? {
            guard let x = p.color(a), let y = p.color(b) else { return nil }
            return Contrast(against: b, ratio: x.contrast(with: y), target: target)
        }
        let fgTarget = ThemeCheck.foregroundContrast
        switch key {
        case "background":
            return [pair(key, "foreground", fgTarget)].compactMap { $0 }
        case _ where backgrounds.contains(key), "selection":
            return [pair(key, "foreground", nil)].compactMap { $0 }
        case "selection_foreground":
            return [pair(key, "selection", nil)].compactMap { $0 }
        case "foreground", "color7":
            return [pair(key, "background", fgTarget), pair(key, "selection", nil)].compactMap { $0 }
        case _ where ThemeCheck.ansiKeys.contains(key):
            return [pair(key, "background", ThemeCheck.ansiContrast)].compactMap { $0 }
        default:
            return [pair(key, "background", nil)].compactMap { $0 }
        }
    }

    /// The issues that concern `key` (shown in its Inspector and as a badge on its row).
    public static func issues(for key: String, in all: [ThemeCheck.Issue]) -> [ThemeCheck.Issue] {
        all.filter { $0.keys.contains(key) }
    }
}

/// "Open the Studio on …": what `utheme studio` / `utheme new --studio` ask the app for.
/// The CLI launches the app with these as arguments (`open -b … --args --studio <id>`),
/// or, when the app is already running (where `open` drops the arguments), posts
/// `notificationName` with `userInfo`. Both ends parse it here.
public enum StudioRequest: Sendable, Equatable {
    /// A blank draft (the maker's defaults).
    case blank
    /// A theme in the library, by id.
    case theme(String)
    /// An unsaved draft in the Studio scratch folder (`Paths.studioDraftDir`), by draft id.
    case draft(String)

    public static let notificationName = "com.andples.utheme.studio"
    static let flag = "--studio"
    static let draftFlag = "--studio-draft"

    /// App arguments for this request.
    public var arguments: [String] {
        switch self {
        case .blank: return [Self.flag]
        case .theme(let id): return [Self.flag, id]
        case .draft(let id): return [Self.draftFlag, id]
        }
    }

    /// Reads a request from the app's arguments; nil when there is none.
    public init?(arguments args: [String]) {
        if let i = args.firstIndex(of: Self.draftFlag), i + 1 < args.count {
            self = .draft(args[i + 1])
        } else if let i = args.firstIndex(of: Self.flag) {
            let next = i + 1 < args.count ? args[i + 1] : ""
            self = next.isEmpty || next.hasPrefix("-") ? .blank : .theme(next)
        } else {
            return nil
        }
    }

    /// For a distributed notification (strings only).
    public var userInfo: [String: String] {
        switch self {
        case .blank: return ["kind": "blank"]
        case .theme(let id): return ["kind": "theme", "id": id]
        case .draft(let id): return ["kind": "draft", "id": id]
        }
    }

    public init?(userInfo: [AnyHashable: Any]?) {
        guard let info = userInfo, let kind = info["kind"] as? String else { return nil }
        let id = info["id"] as? String ?? ""
        switch kind {
        case "blank": self = .blank
        case "theme" where !id.isEmpty: self = .theme(id)
        case "draft" where !id.isEmpty: self = .draft(id)
        default: return nil
        }
    }
}
