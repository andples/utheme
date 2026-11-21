import Foundation

/// What macOS will look like once a switch's slow system-wide steps land: light or dark
/// (the `macos-appearance` integration) and the accent (`macos-accent`). Those steps take a
/// few hundred milliseconds (AppleScript, `defaults`), while the terminal reloads at once, so
/// the app paints its own windows in this look at the commit instead of waiting for macOS
/// (docs/NEXT.md: switches land everywhere together). nil fields: utheme won't change it.
/// The engine asks its `Platform` for it (`expectedLook`); UThemeMac fills it in.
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
}

/// A switch that just went live: the theme, and the look macOS is about to take on.
public struct Commit: Sendable {
    public var theme: Theme
    public var look: SystemLook
}
