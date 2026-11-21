import Foundation
import UThemeCore

/// Linux: the starting point for the Linux build (docs/LINUX.md).
///
/// Nothing system-wide is wired up yet. The manifest integrations that work on Linux
/// (terminals, editors, shell tools: `platforms` includes "linux") and the cross-platform
/// built-ins (VS Code family, Obsidian, Zen) already apply. Still to do here: light/dark
/// (e.g. gsettings `color-scheme`), the wallpaper (hyprpaper, swaybg, GNOME), and any
/// Linux-only adapters written in Swift (`builtinAdapters`).
public struct LinuxPlatform: Platform {
    public init() {}

    public var id: String { "linux" }

    /// Linux-only adapters written in Swift (when a manifest can't express it). Add them
    /// in this target, each with `platforms: ["linux"]` in its `AdapterInfo`.
    public var builtinAdapters: [Adapter] { [] }

    /// Not read yet (e.g. `gsettings get org.gnome.desktop.interface color-scheme`):
    /// always light, which is what `utheme auto` got on Linux before.
    public func isDarkMode(_ system: SystemRunner) -> Bool { false }

    /// No Linux adapter plans `.darkMode` yet, so this isn't reached.
    public func setDarkMode(_ dark: Bool, _ system: SystemRunner) -> String? {
        "changing light/dark isn't supported on Linux yet"
    }

    /// No Linux adapter plans `.wallpaper` yet, so this isn't reached.
    public func setWallpaper(_ url: URL, _ system: SystemRunner) -> String? {
        "setting the wallpaper isn't supported on Linux yet"
    }

    /// Nothing to notify: Linux apps watch their own config files.
    public func postColorChange(accent: Bool, _ system: SystemRunner) {}

    /// No system-wide look changes on Linux yet.
    public func expectedLook(for theme: Theme, changing: Set<String>) -> SystemLook { SystemLook() }
}
