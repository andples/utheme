import Foundation

/// What macOS will look like once a switch's slow system-wide steps land: light or dark
/// (the `macos-appearance` integration) and the accent (`macos-accent`). Those steps take a
/// few hundred milliseconds (AppleScript, `defaults`), while the terminal reloads at once, so
/// the app paints its own windows in this look at the commit instead of waiting for macOS
/// (docs/NEXT.md: switches land everywhere together). nil fields: utheme won't change it.
public struct SystemLook: Sendable, Equatable {
    /// true: dark, false: light, nil: utheme leaves light/dark alone (off, or auto mode).
    public var dark: Bool?
    /// The accent macOS will get, nil when the accent integration is off.
    public var accent: ScenePalette.MacAccent?

    public init(dark: Bool? = nil, accent: ScenePalette.MacAccent? = nil) {
        self.dark = dark
        self.accent = accent
    }

    public var isEmpty: Bool { dark == nil && accent == nil }

    /// Whether a theme asks for dark mode (`[macos] appearance`, else its palette's mode).
    public static func isDark(_ theme: Theme) -> Bool {
        (theme.meta.appearance ?? theme.palette.mode) != "light"
    }

    /// The look a switch to `theme` leaves macOS in, given which system integrations take
    /// part in it (`changing`: ids of integrations planned with at least one change).
    public static func expected(for theme: Theme, changing: Set<String>) -> SystemLook {
        var look = SystemLook()
        if changing.contains("macos-appearance") { look.dark = isDark(theme) }
        if changing.contains("macos-accent") {
            let chosen = MacSystem.accent(for: theme.palette, override: theme.meta.accent)
            let v = MacSystem.accentColors(chosen.name)
            look.accent = .init(name: chosen.name, value: chosen.value, light: v.light, dark: v.dark)
        }
        return look
    }
}

/// A switch that just went live: the theme, and the look macOS is about to take on.
public struct Commit: Sendable {
    public var theme: Theme
    public var look: SystemLook
}
