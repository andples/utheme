import Foundation
import UThemeCore

/// macOS: light/dark through System Events, the accent and highlight through `defaults`,
/// the desktop picture, Terminal.app. Everything system-wide goes through the runner it's
/// handed (`ScratchSystem` from a scratch home, recorders in tests).
///
/// Builds on every platform (AppKit is behind `canImport`), so the engine tests drive the
/// macOS integrations through fake runners on Linux too.
public struct MacPlatform: Platform {
    public init() {}

    public var id: String { "macos" }

    public var builtinAdapters: [Adapter] {
        [AppearanceAdapter(), AccentAdapter(), WallpaperAdapter(), TerminalAppAdapter()]
    }

    public func isDarkMode(_ system: SystemRunner) -> Bool {
        MacSystem.isDarkMode(system)
    }

    public func setDarkMode(_ dark: Bool, _ system: SystemRunner) -> String? {
        MacSystem.setDarkMode(dark, system)
    }

    public func setWallpaper(_ url: URL, _ system: SystemRunner) -> String? {
        MacSystem.setWallpaper(url, system)
    }

    public func postColorChange(accent: Bool, _ system: SystemRunner) {
        MacSystem.postColorChange(accent: accent, system)
    }

    public func expectedLook(for theme: Theme, changing: Set<String>) -> SystemLook {
        SystemLook.expected(for: theme, changing: changing)
    }
}
