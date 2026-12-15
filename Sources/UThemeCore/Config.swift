import Foundation

/// A folder of themes in the picker, made by dropping one theme on another
/// (like iPhone folders). A theme is in at most one folder.
public struct ThemeFolder: Sendable, Equatable, Identifiable {
    public var name: String
    public var themes: [String]
    public var id: String { name }
    public init(name: String, themes: [String]) {
        self.name = name
        self.themes = themes
    }
}

/// A named global hotkey the app registers (besides the picker's own `hotkey`), stored in
/// config.toml's `[hotkeys]` table under `rawValue`. An empty value turns it off; a missing
/// one means `defaultSpec`. To add one: a case here, then its action in AppDelegate.
public enum HotkeyAction: String, Sendable, CaseIterable, Identifiable {
    /// Cycle the current theme's wallpapers (`Engine.nextWallpaper`).
    case nextWallpaper = "next_wallpaper"
    /// Step to the next theme in the rotation (`Engine.cycleTarget`) with its chosen wallpaper.
    case nextThemeWallpaper = "next_theme_wallpaper"

    public var id: String { rawValue }

    /// ⌃⌘W / ⌃⌘N: ⌃⌘ chords are rare in apps (the picker is ⌃⌘T, next/previous theme
    /// ⌃⌘] / ⌃⌘[), but Finder uses ⌃⌘N (New Folder with Selection) and ⌃⌘T (Add to Sidebar).
    public var defaultSpec: String {
        switch self {
        case .nextWallpaper: return "ctrl+cmd+w"
        case .nextThemeWallpaper: return "ctrl+cmd+n"
        }
    }

    public var title: String {
        switch self {
        case .nextWallpaper: return "Next wallpaper"
        case .nextThemeWallpaper: return "Next theme + wallpaper"
        }
    }
}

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
    /// Follow the desktop picture: remake and apply the `wallpaper` theme when it changes
    /// (the app watches; WallpaperTheme). With `auto` on, light/dark follows macOS instead.
    public var followWallpaper = false
    public var darkTheme: String?
    public var lightTheme: String?
    public var favorites: [String] = []
    /// Global hotkey for the picker, e.g. "ctrl+cmd+t". Empty disables it.
    public var hotkey = Config.defaultHotkey
    public static let defaultHotkey = "ctrl+cmd+t"
    /// Named hotkeys (`HotkeyAction.rawValue` → spec). Missing means the default; "" is off.
    /// Read them with `hotkey(for:)`.
    public var hotkeys: [String: String] = [:]
    /// Theme id → the wallpaper chosen for it (`WallpaperEntry.id`, e.g. "linked/sea.jpg").
    /// Missing means the theme's preferred background (ThemeWallpapers.chosen).
    public var chosenWallpapers: [String: String] = [:]
    /// Global hotkey for the theme arc (the crescent switcher). Empty disables it.
    public var arcHotkey = Config.defaultArcHotkey
    public static let defaultArcHotkey = "ctrl+cmd+y"
    /// What the main hotkey opens: "grid" (the picker) or "arc".
    public var pickerStyle = "grid"
    /// Folders in the picker, in order. Themes in a folder show only inside it.
    public var folders: [ThemeFolder] = []
    /// Per-adapter reload timeout in seconds.
    public var reloadTimeout = 3.0
    /// Adapter id → colour style, for integrations that offer more than one
    /// (`AdapterInfo.styles`). Missing or unknown means the adapter's default.
    public var styles: [String: String] = [:]
    /// Theme ids installed from the store: the ones the picker shows, besides the user's
    /// own themes (docs/STORE.md). `nil` means the key is missing (a fresh install, or a
    /// config from before the store); `Engine.installedIDs` then derives the set, and the
    /// Engine writes it out the first time it saves the config.
    public var installed: [String]?

    public init() {}

    public static func load(_ paths: Paths) throws -> Config {
        let url = paths.configFile
        guard FileManager.default.fileExists(atPath: url.path) else { return Config() }
        return try parse(TOML.parse(contentsOf: url))
    }

    /// `load` for changing and saving the file again. Saving rewrites it whole, so one that
    /// can't be read is never replaced: that would drop every setting over one typo.
    static func loadForSaving(_ paths: Paths) throws -> Config {
        do { return try load(paths) } catch {
            throw UThemeError.invalid("\(paths.tildify(paths.configFile)) can't be read, so nothing was changed; fix it and try again (\(error))")
        }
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
        c.followWallpaper = t["follow_wallpaper"]?.bool ?? false
        c.darkTheme = t["dark_theme"]?.string
        c.lightTheme = t["light_theme"]?.string
        c.favorites = t["favorites"]?.stringArray ?? []
        c.installed = t["installed"]?.stringArray
        c.hotkey = t["hotkey"]?.string ?? defaultHotkey
        // The first default; nobody chose it, so move it to the new one.
        if c.hotkey == "ctrl+opt+cmd+t" { c.hotkey = defaultHotkey }
        if let h = t["hotkeys"]?.table {
            for (k, v) in h { if let s = v.string { c.hotkeys[k] = s } }
        }
        if let w = t["chosen_wallpapers"]?.table {
            for (k, v) in w { if let s = v.string { c.chosenWallpapers[k] = s } }
        }
        c.arcHotkey = t["arc_hotkey"]?.string ?? defaultArcHotkey
        c.pickerStyle = t["picker_style"]?.string == "arc" ? "arc" : "grid"
        var seen = Set<String>()
        for f in t["folder"]?.array ?? [] {
            guard let name = f["name"]?.string, !name.isEmpty, !c.folders.contains(where: { $0.name == name }) else { continue }
            let ids = (f["themes"]?.stringArray ?? []).filter { seen.insert($0).inserted }
            c.folders.append(ThemeFolder(name: name, themes: ids))
        }
        if let s = t["reload_timeout"]?.double, s.isFinite { c.reloadTimeout = min(60, max(0.1, s)) }
        if let st = t["styles"]?.table {
            for (k, v) in st { if let s = v.string { c.styles[k] = s } }
        }
        return c
    }

    public func serialized() -> String {
        func bare(_ k: String) -> String {
            let ok = !k.isEmpty && k.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "_" || $0 == "-") }
            return ok ? k : TOML.quote(k)
        }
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
        # Make a theme from the desktop picture and apply it whenever the picture changes
        follow_wallpaper = \(followWallpaper)

        """
        if let d = darkTheme { s += "dark_theme = \(TOML.quote(d))\n" }
        if let l = lightTheme { s += "light_theme = \(TOML.quote(l))\n" }
        s += "favorites = \(arr(favorites))\n"
        if let i = installed {
            s += "# Themes shown in the picker (besides your own). `utheme add` / `utheme remove` change it.\n"
            s += "installed = \(arr(i))\n"
        }
        s += "hotkey = \(TOML.quote(hotkey))\n"
        s += "arc_hotkey = \(TOML.quote(arcHotkey))\npicker_style = \(TOML.quote(pickerStyle))\n"
        s += "reload_timeout = \(reloadTimeout)\n"
        s += "\n# Integrations. Turn on with `utheme enable <id>` or in the app.\n[adapters]\n"
        for k in adapters.keys.sorted() { s += "\(bare(k)) = \(adapters[k]!)\n" }
        s += "\n# Global hotkeys for actions (\"\" turns one off). The picker's is `hotkey` above.\n[hotkeys]\n"
        for a in HotkeyAction.allCases { s += "\(a.rawValue) = \(TOML.quote(hotkey(for: a)))\n" }
        for k in hotkeys.keys.sorted() where HotkeyAction(rawValue: k) == nil {
            s += "\(TOML.quote(k)) = \(TOML.quote(hotkeys[k]!))\n"
        }
        if !chosenWallpapers.isEmpty {
            s += "\n# The wallpaper picked for each theme. `utheme wallpaper` lists and changes them.\n[chosen_wallpapers]\n"
            for k in chosenWallpapers.keys.sorted() { s += "\(TOML.quote(k)) = \(TOML.quote(chosenWallpapers[k]!))\n" }
        }
        if !styles.isEmpty {
            s += "\n# Colour style per integration, for those that offer a choice. `utheme style <id>` lists them.\n[styles]\n"
            for k in styles.keys.sorted() { s += "\(bare(k)) = \(TOML.quote(styles[k]!))\n" }
        }
        if !folders.isEmpty {
            s += "\n# Picker folders, in order. Drop one theme on another in the picker to make one.\n"
            for f in folders {
                s += "[[folder]]\nname = \(TOML.quote(f.name))\nthemes = \(arr(f.themes))\n"
            }
        }
        return s
    }

    public func save(_ paths: Paths) throws {
        try atomicWrite(serialized(), to: paths.configFile)
    }

    /// The folder holding theme `id`, if any.
    public func folder(of id: String) -> ThemeFolder? { folders.first { $0.themes.contains(id) } }

    /// Takes `id` out of whatever folder holds it; a folder left empty goes away.
    public mutating func unfile(_ id: String) {
        for i in folders.indices { folders[i].themes.removeAll { $0 == id } }
        folders.removeAll { $0.themes.isEmpty }
    }

    /// Puts `ids` in folder `name` (made if missing, at the end), out of any other folder.
    public mutating func file(_ ids: [String], into name: String) {
        for id in ids { unfile(id) }
        if let i = folders.firstIndex(where: { $0.name == name }) {
            folders[i].themes += ids.filter { !folders[i].themes.contains($0) }
        } else if !ids.isEmpty {
            folders.append(ThemeFolder(name: name, themes: ids))
        }
    }

    /// Renames a folder; a name already taken is refused (returns false).
    @discardableResult
    public mutating func renameFolder(_ old: String, to new: String) -> Bool {
        let n = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = folders.firstIndex(where: { $0.name == old }) else { return false }
        if n == old { return true }
        guard !folders.contains(where: { $0.name == n }) else { return false }
        folders[i].name = n
        return true
    }

    /// A folder name not yet used: `base`, else "base 2", "base 3"…
    public func freeFolderName(_ base: String) -> String {
        var n = base, k = 2
        while folders.contains(where: { $0.name == n }) { n = "\(base) \(k)"; k += 1 }
        return n
    }

    /// The spec for a named hotkey: the configured one ("" = off), else its default.
    public func hotkey(for action: HotkeyAction) -> String { hotkeys[action.rawValue] ?? action.defaultSpec }

    public func isEnabled(_ id: String) -> Bool { adapters[id] ?? false }

    /// The colour style `info`'s integration uses: the configured one if it offers it,
    /// else its default. Nil for integrations without styles.
    public func style(for info: AdapterInfo) -> String? {
        guard let first = info.styles.first else { return nil }
        if let s = styles[info.id], info.styles.contains(where: { $0.id == s }) { return s }
        return first.id
    }
}
