// The umbrella the CLI, the app and the tests import: the shared core plus the platform
// layers, and the engine initialiser that picks the platform at start-up.
// Layout: docs/LINUX.md.
@_exported import UThemeCore
@_exported import UThemeMac
@_exported import UThemeLinux

public enum Platforms {
    /// The platform for a runner: macOS when it reports a Mac (`SystemRunner.isMac`, true
    /// for the live system on macOS), else Linux. Tests with a fake runner get the
    /// platform their runner pretends to be, on either OS.
    public static func native(for system: SystemRunner) -> Platform {
        system.isMac ? MacPlatform() : LinuxPlatform()
    }
}

extension Engine {
    /// The engine for this machine: the live system (or a scratch one, from a scratch home)
    /// unless `system` is given, and the platform that goes with it.
    public convenience init(paths: Paths = Paths(), system: SystemRunner? = nil) {
        let system = system ?? Engine.defaultSystem(for: paths)
        self.init(paths: paths, system: system, platform: Platforms.native(for: system))
    }
}
