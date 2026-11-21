import Foundation

/// The Inspector's role map (docs/STUDIO.md "Studio tricks"): for a palette key, what it
/// drives in each app, in words ("blue → Zed functions, ls directories"). Read off the
/// bundled adapter templates by hand; `RoleMapTests` checks every key is a Studio key and
/// every app is a bundled adapter. "Used by" lists *which* integrations read a key; this
/// says *what for*.
public enum RoleMap {
    public struct Use: Sendable, Equatable, Hashable {
        /// Adapter id (a folder in Resources/adapters).
        public var app: String
        public var what: String
        public init(_ app: String, _ what: String) { self.app = app; self.what = what }
    }

    /// Display names for the adapter ids used below.
    public static let appNames: [String: String] = [
        "ghostty": "Ghostty", "kitty": "kitty", "alacritty": "Alacritty", "wezterm": "WezTerm", "warp": "Warp",
        "iterm2": "iTerm2", "zed": "Zed", "neovim": "Neovim", "vscode": "VS Code", "git": "git", "tmux": "tmux",
        "btop": "btop", "shell": "ls / eza", "obsidian": "Obsidian", "zen": "Zen", "sketchybar": "SketchyBar",
        "jankyborders": "JankyBorders", "claude-code": "Claude Code",
    ]

    /// Terminals that fill their ANSI slots from the named keys (ghostty.conf.tpl).
    static func slot(_ n: Int) -> [Use] { [Use("ghostty", "ANSI \(n)"), Use("kitty", "ANSI \(n)"), Use("alacritty", "ANSI \(n)")] }

    public static let table: [String: [Use]] = {
        var t: [String: [Use]] = [
            "background": [Use("zed", "editor, active tab"), Use("tmux", "text on the current window"),
                           Use("btop", "main background"), Use("obsidian", "page background"),
                           Use("zen", "browser background"), Use("ghostty", "background, ANSI 0")],
            "dark_background": [Use("zed", "panels, inactive tabs"), Use("tmux", "status bar"),
                                Use("zen", "toolbar, sidebar")],
            "lighter_background": [Use("zed", "borders, hovered rows, current line"), Use("tmux", "pane borders"),
                                   Use("zen", "selected tab, URL field")],
            "foreground": [Use("zed", "text, variables"), Use("git", "diff context"), Use("tmux", "status text"),
                           Use("btop", "main text"), Use("shell", "plain files"), Use("obsidian", "body text"),
                           Use("ghostty", "text, ANSI 7")],
            "dark_foreground": [Use("zed", "muted text, punctuation, doc comments")],
            "light_foreground": [Use("btop", "graph labels")],
            "bright_foreground": [Use("ghostty", "cursor, ANSI 15"), Use("zen", "selected tab text")],
            "muted": [Use("zed", "comments, line numbers"), Use("neovim", "comments, line numbers"),
                      Use("git", "status headers"), Use("tmux", "inactive windows"), Use("btop", "dividers"),
                      Use("jankyborders", "inactive window border"), Use("ghostty", "ANSI 8")],
            "selection": [Use("btop", "selected row, meter track")],
            "selection_foreground": [Use("ghostty", "selected text"), Use("tmux", "copy-mode text")],
            "accent": [Use("zed", "focus borders, current line number, headings"), Use("neovim", "titles, menu selection"),
                       Use("git", "current branch"), Use("tmux", "current window, active pane border"),
                       Use("btop", "highlights, process box"), Use("zen", "primary colour"),
                       Use("jankyborders", "active window border"), Use("claude-code", "Claude's colour, prompt border (nearest ANSI slot)")],
            "red": [Use("zed", "errors, deleted"), Use("git", "removed lines, untracked"), Use("btop", "hot end of meters"),
                    Use("obsidian", "H1"), Use("shell", "write permission")] + slot(1),
            "green": [Use("zed", "strings, added"), Use("neovim", "strings"), Use("git", "added lines, current branch"),
                      Use("btop", "memory box"), Use("shell", "executables"), Use("obsidian", "H2")] + slot(2),
            "yellow": [Use("zed", "types, modified"), Use("neovim", "types, search"), Use("git", "diff headers, changed"),
                       Use("shell", "pipes, read permission"), Use("obsidian", "H3")] + slot(3),
            "blue": [Use("zed", "functions, tags"), Use("neovim", "functions, directories"), Use("git", "diff function names"),
                     Use("shell", "directories"), Use("obsidian", "H4, links")] + slot(4),
            "magenta": [Use("zed", "keywords"), Use("neovim", "keywords"), Use("git", "hunk headers, remote branches"),
                        Use("btop", "CPU box"), Use("obsidian", "H5, H6")] + slot(5),
            "cyan": [Use("zed", "properties, operators"), Use("neovim", "operators"), Use("git", "HEAD"),
                     Use("shell", "symlinks")] + slot(6),
            "orange": [Use("zed", "numbers, constants, conflicts"), Use("neovim", "numbers, constants"), Use("git", "stash")],
            "bright_red": slot(9), "bright_green": slot(10), "bright_yellow": slot(11),
            "bright_blue": slot(12), "bright_magenta": slot(13), "bright_cyan": slot(14),
        ]
        // color0–15: the terminal palette for apps that read the slots themselves.
        let claude: [Int: String] = [1: "errors", 2: "success", 3: "warnings, auto-accept", 4: "permission prompts",
                                     5: "merged", 6: "suggestions, plan mode", 7: "text",
                                     8: "subtle text, your messages' background"]
        for n in 0..<16 {
            var uses = [Use("zed", "terminal ANSI \(n)"), Use("wezterm", "ANSI \(n)"), Use("iterm2", "ANSI \(n)"),
                        Use("warp", "ANSI \(n)"), Use("neovim", "terminal colour \(n)")]
            if let what = claude[n] { uses.append(Use("claude-code", what)) }
            t["color\(n)"] = uses
        }
        return t
    }()

    /// What `key` drives, grouped by app in table order.
    public static func uses(of key: String) -> [(app: String, what: [String])] {
        var out: [(app: String, what: [String])] = []
        for u in table[key] ?? [] {
            if let i = out.firstIndex(where: { $0.app == u.app }) { out[i].what.append(u.what) } else { out.append((u.app, [u.what])) }
        }
        return out
    }

    public static func name(_ app: String) -> String { appNames[app] ?? app }
}
