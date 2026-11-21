import Foundation

/// Readability checks (DESIGN §3, "Validation"). Problems are warnings shown
/// next to the theme, never hard errors: plenty of loved themes bend the rules.
public enum ThemeCheck {
    public static func warnings(_ p: Palette) -> [String] {
        var out: [String] = []
        guard let bg = p.color("background"), let fg = p.color("foreground") else {
            return ["background or foreground is missing or not a #rrggbb colour"]
        }
        let c = fg.contrast(with: bg)
        if c < 4.5 { out.append(String(format: "foreground on background is hard to read (contrast %.1f, want 4.5)", c)) }
        var low: [String] = []
        for key in ["red", "green", "yellow", "blue", "magenta", "cyan"] {
            if let col = p.color(key), col.contrast(with: bg) < 2.2 { low.append(key) }
        }
        if !low.isEmpty { out.append("low contrast against the background: \(low.joined(separator: ", "))") }
        let lightBG = bg.luminance > 0.4
        if lightBG != p.isLight {
            out.append("mode says \(p.mode) but the background looks \(lightBG ? "light" : "dark")")
        }
        for k in p.values.keys.sorted() where p.values[k]!.isEmpty && !["theme_type"].contains(k) {
            out.append("\(k) resolved to nothing")
        }
        return out
    }

    /// A suggested change to raw colors.toml values that clears an issue.
    public struct Fix: Sendable, Equatable {
        /// For a button: "Lighten red to 2.4:1".
        public var summary: String
        /// Raw values to set (`ThemeDraft.apply(_:)`).
        public var values: [String: String]

        public init(summary: String, values: [String: String]) {
            self.summary = summary
            self.values = values
        }
    }

    /// One problem, tied to the colour keys it's about (the Studio shows it on those rows).
    public struct Issue: Sendable, Equatable, Identifiable {
        public enum Kind: String, Sendable {
            /// background or foreground isn't a usable colour.
            case missingBase
            /// A colour is hard to read on the background.
            case lowContrast
            /// `mode` disagrees with how light the background is.
            case modeMismatch
            /// A key resolved to nothing.
            case empty
        }

        public var kind: Kind
        public var keys: [String]
        public var message: String
        /// Moves only OKLCH lightness toward the target; nil when no such change helps.
        public var fix: Fix?

        public var id: String { kind.rawValue + ":" + keys.joined(separator: ",") }

        public init(kind: Kind, keys: [String], message: String, fix: Fix? = nil) {
            self.kind = kind
            self.keys = keys
            self.message = message
            self.fix = fix
        }
    }

    /// The contrast the checks ask for.
    public static let foregroundContrast = 4.5
    public static let ansiContrast = 2.2
    public static let ansiKeys = ["red", "green", "yellow", "blue", "magenta", "cyan"]

    /// The same checks as `warnings`, one issue per key, each with a fix where one exists.
    /// `warnings` (the string API the CLI and picker use) is unchanged.
    public static func issues(_ p: Palette) -> [Issue] {
        guard let bg = p.color("background"), let fg = p.color("foreground") else {
            let keys = ["background", "foreground"].filter { p.color($0) == nil }
            return [Issue(kind: .missingBase, keys: keys, message: "background or foreground is missing or not a #rrggbb colour")]
        }
        var out: [Issue] = []
        func lightnessFix(_ key: String, _ c: RGB, _ target: Double) -> Fix? {
            let fixed = ThemeGenerator.solve(c.oklch, against: bg, minContrast: target)
            guard fixed != c, fixed.contrast(with: bg) >= target else { return nil }
            let verb = fixed.luminance > c.luminance ? "Lighten" : "Darken"
            return Fix(summary: String(format: "\(verb) \(key) to %.1f:1", fixed.contrast(with: bg)), values: [key: fixed.hex])
        }
        let c = fg.contrast(with: bg)
        if c < foregroundContrast {
            out.append(Issue(kind: .lowContrast, keys: ["foreground"],
                             message: String(format: "foreground on background is hard to read (contrast %.1f, want 4.5)", c),
                             fix: lightnessFix("foreground", fg, foregroundContrast)))
        }
        for key in ansiKeys {
            guard let col = p.color(key) else { continue }
            let k = col.contrast(with: bg)
            if k < ansiContrast {
                out.append(Issue(kind: .lowContrast, keys: [key],
                                 message: String(format: "\(key) has low contrast against the background (%.1f, want 2.2)", k),
                                 fix: lightnessFix(key, col, ansiContrast)))
            }
        }
        let lightBG = bg.luminance > 0.4
        if lightBG != p.isLight {
            let want = lightBG ? "light" : "dark"
            out.append(Issue(kind: .modeMismatch, keys: ["mode", "background"],
                             message: "mode says \(p.mode) but the background looks \(want)",
                             fix: Fix(summary: "Set mode to \(want)", values: ["mode": want])))
        }
        for k in p.values.keys.sorted() where p.values[k]!.isEmpty && !["theme_type"].contains(k) {
            out.append(Issue(kind: .empty, keys: [k], message: "\(k) resolved to nothing"))
        }
        return out
    }
}

/// Theme text for apps that only accept pasted themes (DESIGN §5, "paste-in").
public enum Exporter {
    public static func export(_ t: Theme, format: String) -> String {
        let p = t.palette
        switch format.lowercased() {
        case "slack":
            // Slack › Preferences › Themes › Custom: navigation, selected, presence, notifications.
            return [p.rgb("dark_background").hex, p.accent.hex, p.rgb("green").hex, p.rgb("red").hex].joined(separator: ",")
        case "ghostty":
            var s = "background = \(p.background.hex)\nforeground = \(p.foreground.hex)\n"
            for (i, c) in p.ansi.enumerated() { s += "palette = \(i)=\(c.hex)\n" }
            s += "cursor-color = \(p.rgb("cursor").hex)\nselection-background = \(p.rgb("selection_background").hex)\n"
            return s
        case "base16":
            let keys = ["background", "lighter_background", "selection", "muted", "dark_foreground", "foreground",
                        "light_foreground", "bright_foreground", "red", "orange", "yellow", "green", "cyan", "blue",
                        "magenta", "brown"]
            var s = "system: \"base16\"\nname: \"\(t.name)\"\nvariant: \"\(p.mode)\"\npalette:\n"
            for (i, k) in keys.enumerated() { s += "  base0\(String(i, radix: 16).uppercased()): \"\(p.rgb(k).strip)\"\n" }
            return s
        default:
            return "unknown format \(format) (slack, ghostty, base16)"
        }
    }
}
