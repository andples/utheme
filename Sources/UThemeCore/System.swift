import Foundation

public struct CommandResult: Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
    public var ok: Bool { status == 0 && !timedOut }
}

/// Everything that touches the running system goes through here, so tests
/// can swap in a recorder and the CLI's `--dry-run` never executes anything.
public protocol SystemRunner: Sendable {
    func run(_ argv: [String], input: String?, timeout: Double) -> CommandResult
    func which(_ name: String) -> URL?
    func isRunning(_ process: String) -> Bool
    func appInstalled(_ appName: String) -> URL?
    var isMac: Bool { get }
    /// Set when running against a scratch home: system-wide effects are faked there and
    /// recorded instead (`ScratchSystem`). nil for the real system and test recorders.
    var scratch: ScratchSystem? { get }
}

extension SystemRunner {
    public var scratch: ScratchSystem? { nil }

    public func run(_ argv: [String], timeout: Double = 5) -> CommandResult {
        run(argv, input: nil, timeout: timeout)
    }
}

public final class LiveSystem: SystemRunner, @unchecked Sendable {
    let home: URL

    public init(home: URL) { self.home = home }

    public var isMac: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    /// GUI apps start with a bare PATH (/usr/bin:/bin:...), so Homebrew and
    /// user bin dirs are searched explicitly.
    var searchPath: [String] {
        var dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        dirs += ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/sbin",
                 home.appendingPathComponent(".local/bin").path, home.appendingPathComponent(".cargo/bin").path,
                 home.appendingPathComponent("bin").path, "/usr/bin", "/bin", "/usr/sbin", "/sbin",
                 "/Applications/Ghostty.app/Contents/MacOS", "/Applications/kitty.app/Contents/MacOS",
                 "/Applications/Alacritty.app/Contents/MacOS", "/Applications/WezTerm.app/Contents/MacOS",
                 "/Applications/Visual Studio Code.app/Contents/Resources/app/bin",
                 "/Applications/Cursor.app/Contents/Resources/app/bin"]
        var seen = Set<String>()
        return dirs.filter { seen.insert($0).inserted }
    }

    public func which(_ name: String) -> URL? {
        if name.hasPrefix("/") {
            return FileManager.default.isExecutableFile(atPath: name) ? URL(fileURLWithPath: name) : nil
        }
        for d in searchPath {
            let p = URL(fileURLWithPath: d).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: p.path) { return p }
        }
        return nil
    }

    public func appInstalled(_ appName: String) -> URL? {
        let roots = ["/Applications", home.appendingPathComponent("Applications").path,
                     "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
                     "/Applications/Setapp"]
        for r in roots {
            let u = URL(fileURLWithPath: r).appendingPathComponent(appName)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    public func isRunning(_ process: String) -> Bool {
        run(["pgrep", "-x", process], timeout: 2).ok
    }

    public func run(_ argv: [String], input: String?, timeout: Double) -> CommandResult {
        guard let first = argv.first, let exe = which(first) else {
            return CommandResult(status: 127, stdout: "", stderr: "\(argv.first ?? "?"): not found", timedOut: false)
        }
        let p = Process()
        p.executableURL = exe
        p.arguments = Array(argv.dropFirst())
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath.joined(separator: ":")
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let inPipe = Pipe()
        p.standardInput = input == nil ? FileHandle.nullDevice : inPipe

        // Drain pipes concurrently so a chatty child can't block on a full pipe.
        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box(), errBox = Box()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outBox.data = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errBox.data = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }

        // Signalled from the termination handler: `waitUntilExit` polls a run loop and
        // added ~60 ms to every command (four per accent change).
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch {
            return CommandResult(status: 126, stdout: "", stderr: "\(first): \(error)", timedOut: false)
        }
        if let input {
            inPipe.fileHandleForWriting.write(Data(input.utf8))
            try? inPipe.fileHandleForWriting.close()
        }
        var timedOut = false
        if done.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            p.terminate()
            _ = done.wait(timeout: .now() + 1)
        }
        _ = group.wait(timeout: .now() + 1)
        return CommandResult(status: timedOut ? -1 : p.terminationStatus,
                             stdout: String(decoding: outBox.data, as: UTF8.self),
                             stderr: String(decoding: errBox.data, as: UTF8.self),
                             timedOut: timedOut)
    }
}

/// The macOS accent maths: pure data, used by the accent integration (UThemeMac) and by
/// `ScenePalette` for previews, so it lives in the core and is tested everywhere. The
/// side-effecting parts of `MacSystem` (light/dark, wallpaper, notifications) are in
/// UThemeMac (`MacSystem+System.swift`).
public enum MacSystem {
    /// The eight system accents and the hue each one stands for (OKLCH degrees).
    public static let accents: [(name: String, value: Int?, hue: Double?)] = [
        ("multicolor", nil, nil), ("graphite", -1, nil), ("red", 0, 25), ("orange", 1, 55),
        ("yellow", 2, 95), ("green", 3, 145), ("blue", 4, 255), ("purple", 5, 305), ("pink", 6, 350),
    ]

    /// The accent the accent adapter sets for a theme: `[macos] accent` when it names one
    /// of the eight (not "auto"), else the nearest to the theme's accent colour.
    public static func accent(for palette: Palette, override: String?) -> (name: String, value: Int?) {
        if let want = override?.lowercased(), want != "auto", let a = accents.first(where: { $0.name == want }) {
            return (a.name, a.value)
        }
        return nearestAccent(to: palette.accent)
    }

    /// What each accent looks like in light and dark appearance (the system's control
    /// accent colours; multicolor shows blue).
    public static func accentColors(_ name: String) -> (light: RGB, dark: RGB) {
        switch name {
        case "graphite": return (RGB(0x8c, 0x8c, 0x8c), RGB(0x8c, 0x8c, 0x8c))
        case "red": return (RGB(0xff, 0x3b, 0x30), RGB(0xff, 0x45, 0x3a))
        case "orange": return (RGB(0xff, 0x95, 0x00), RGB(0xff, 0x9f, 0x0a))
        case "yellow": return (RGB(0xff, 0xcc, 0x00), RGB(0xff, 0xd6, 0x0a))
        case "green": return (RGB(0x28, 0xcd, 0x41), RGB(0x32, 0xd7, 0x4b))
        case "purple": return (RGB(0xaf, 0x52, 0xde), RGB(0xbf, 0x5a, 0xf2))
        case "pink": return (RGB(0xff, 0x2d, 0x55), RGB(0xff, 0x37, 0x5f))
        default: return (RGB(0x00, 0x7a, 0xff), RGB(0x0a, 0x84, 0xff))
        }
    }

    /// The closest system accent to a colour; graphite for greys.
    public static func nearestAccent(to c: RGB) -> (name: String, value: Int?) {
        let lch = c.oklch
        if lch.C < 0.04 { return ("graphite", -1) }
        var best = accents[6]
        var bestD = Double.infinity
        for a in accents {
            guard let h = a.hue else { continue }
            let d = hueDistance(h, lch.h)
            if d < bestD { bestD = d; best = a }
        }
        return (best.name, best.value)
    }
}
