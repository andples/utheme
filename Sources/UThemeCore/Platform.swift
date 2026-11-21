import Foundation

/// The seam between the shared engine and one operating system. The engine gets
/// everything system-wide through here: which integrations exist only on this platform,
/// and how to carry out the system-wide changes adapters plan (`Change.darkMode`,
/// `.wallpaper`, `.colorNotification`). Commands still run through the engine's
/// `SystemRunner`, which every method is handed, so tests and scratch homes stay safe.
///
/// Implementations: `MacPlatform` (UThemeMac) and `LinuxPlatform` (UThemeLinux).
/// `import UThemeKit` picks one at start-up (`Engine(paths:system:)`, `Platforms.native`).
/// See docs/LINUX.md.
public protocol Platform: Sendable {
    /// The name adapter manifests use in `platforms = [...]`: "macos" or "linux".
    var id: String { get }

    /// Swift adapters only this platform has. The engine adds the cross-platform ones
    /// (`BuiltinAdapters.all`) and the manifests, then keeps those whose
    /// `AdapterInfo.platforms` contains `id`.
    var builtinAdapters: [Adapter] { get }

    /// Whether the system is in dark mode now (`utheme auto` follows it).
    func isDarkMode(_ system: SystemRunner) -> Bool

    /// Switches the system between light and dark. Returns an error message, or nil.
    func setDarkMode(_ dark: Bool, _ system: SystemRunner) -> String?

    /// Sets the desktop picture. Returns an error message, or nil.
    func setWallpaper(_ url: URL, _ system: SystemRunner) -> String?

    /// Tells running apps that system colours changed (macOS: the accent notifications).
    /// `accent`: the accent itself changed, not only the highlight.
    func postColorChange(accent: Bool, _ system: SystemRunner)

    /// What the system will look like once a switch's slow system-wide steps land, given
    /// the ids of the integrations planned with at least one change. The app paints its own
    /// windows in it at the commit (`Engine.onCommitted`). Empty when nothing changes.
    func expectedLook(for theme: Theme, changing: Set<String>) -> SystemLook
}
