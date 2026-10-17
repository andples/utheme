import Foundation

/// `~/.config/utheme/config.toml`. utheme owns this file and rewrites it whole.
public struct Config: Sendable, Equatable {
    /// Extra theme folders, e.g. "~/.config/omarchy/themes" or "~/dotfiles/themes".
    public var themeDirs: [String] = []
    /// Adapter id → enabled. Missing means disabled; nothing is touched until
    /// the user turns an integration on.
    public var adapters: [String: Bool] = [:]
    /// Set the desktop picture on switch.
    public var wallpaper = true
    /// When a theme ships no background, generate a gradient from its palette.
    public var generatedWallpaper = true
    /// Auto mode: follow macOS light/dark and swap between a theme and its partner.
    public var auto = false
    public var darkTheme: String?
    public var lightTheme: String?
    public var favorites: [String] = []
    /// Global hotkey for the picker, e.g. "ctrl+opt+cmd+t". Empty disables it.
    public var hotkey = "ctrl+opt+cmd+t"
    /// Per-adapter reload timeout in seconds.
    public var reloadTimeout = 3.0

    public init() {}

    public static func load(_ paths: Paths) throws -> Config {
        let url = paths.configFile
        guard FileManager.default.fileExists(atPath: url.path) else { return Config() }
        return try parse(TOML.parse(contentsOf: url))
    }

    static func parse(_ t: TOMLValue) -> Config {
        var c = Config()
        c.themeDirs = t["theme_dirs"]?.stringArray ?? []
        if let a = t["adapters"]?.table {
            for (k, v) in a { if let b = v.bool { c.adapters[k] = b } }
        }
        c.wallpaper = t["wallpaper"]?.bool ?? true
        c.generatedWallpaper = t["generated_wallpaper"]?.bool ?? true
        c.auto = t["auto"]?.bool ?? false
        c.darkTheme = t["dark_theme"]?.string
        c.lightTheme = t["light_theme"]?.string
        c.favorites = t["favorites"]?.stringArray ?? []
        c.hotkey = t["hotkey"]?.string ?? "ctrl+opt+cmd+t"
        c.reloadTimeout = t["reload_timeout"]?.double ?? 3.0
        return c
    }

    public func serialized() -> String {
        func arr(_ a: [String]) -> String { "[" + a.map(TOML.quote).joined(separator: ", ") + "]" }
        var s = """
        # utheme configuration. The menu bar app rewrites this file; edits are kept
        # as long as they're valid, but comments are not.

        # Extra folders of themes (Omarchy format), e.g. "~/.config/omarchy/themes"
        theme_dirs = \(arr(themeDirs))
        # Set the desktop picture when switching
        wallpaper = \(wallpaper)
        # Generate a gradient wallpaper for themes without backgrounds
        generated_wallpaper = \(generatedWallpaper)
        # Follow macOS light/dark (uses dark_theme / light_theme)
        auto = \(auto)

        """
        if let d = darkTheme { s += "dark_theme = \(TOML.quote(d))\n" }
        if let l = lightTheme { s += "light_theme = \(TOML.quote(l))\n" }
        s += "favorites = \(arr(favorites))\n"
        s += "hotkey = \(TOML.quote(hotkey))\n"
        s += "reload_timeout = \(reloadTimeout)\n"
        s += "\n# Integrations. Turn on with `utheme enable <id>` or in the app.\n[adapters]\n"
        for k in adapters.keys.sorted() { s += "\(k) = \(adapters[k]!)\n" }
        return s
    }

    public func save(_ paths: Paths) throws {
        try atomicWrite(serialized(), to: paths.configFile)
    }

    public func isEnabled(_ id: String) -> Bool { adapters[id] ?? false }
}
