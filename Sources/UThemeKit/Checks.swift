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
