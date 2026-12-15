import Foundation

/// Every location utheme reads or writes. Everything hangs off `home`, so a
/// test (or a cautious first run) can point the whole tool at a scratch
/// directory with `UTHEME_HOME=/tmp/x`.
public struct Paths: Sendable {
    public var home: URL

    public init(home: URL? = nil) {
        if let home {
            self.home = home
        } else if let env = ProcessInfo.processInfo.environment["UTHEME_HOME"], !env.isEmpty {
            self.home = URL(fileURLWithPath: env, isDirectory: true)
        } else {
            self.home = FileManager.default.homeDirectoryForCurrentUser
        }
    }

    /// False for a scratch home (`UTHEME_HOME`, tests): then nothing system-wide may change
    /// (wallpaper, light/dark, macOS defaults, running apps). See `ScratchSystem`.
    public var isRealHome: Bool {
        Self.canonical(home) == Self.canonical(FileManager.default.homeDirectoryForCurrentUser)
    }

    static func canonical(_ url: URL) -> String {
        var p = url.resolvingSymlinksInPath().standardizedFileURL.path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// `~/.config/utheme`: config.toml and user themes.
    public var configDir: URL { home.appendingPathComponent(".config/utheme", isDirectory: true) }
    public var configFile: URL { configDir.appendingPathComponent("config.toml") }
    public var userThemesDir: URL { configDir.appendingPathComponent("themes", isDirectory: true) }
    /// User templates beat built-in ones with the same file name (Omarchy's rule).
    public var userTemplatesDir: URL { configDir.appendingPathComponent("templates", isDirectory: true) }
    public var userAdaptersDir: URL { configDir.appendingPathComponent("adapters", isDirectory: true) }
    /// Pictures linked to themes (`ThemeWallpapers`): `wallpapers/<theme-id>/`, hard links
    /// or copies of the user's files, so any theme (built-ins too) can have more pictures.
    public var themeWallpapersDir: URL { configDir.appendingPathComponent("wallpapers", isDirectory: true) }

    /// `~/.local/share/utheme`: generated files. `current` is a symlink to one
    /// generation directory, swapped atomically on every switch.
    public var dataDir: URL { home.appendingPathComponent(".local/share/utheme", isDirectory: true) }
    public var current: URL { dataDir.appendingPathComponent("current", isDirectory: true) }
    public var generationsDir: URL { dataDir.appendingPathComponent("generations", isDirectory: true) }
    public var wallpapersDir: URL { dataDir.appendingPathComponent("wallpapers", isDirectory: true) }

    /// `~/.local/state/utheme`: journal, history, baseline, logs, lock.
    public var stateDir: URL { home.appendingPathComponent(".local/state/utheme", isDirectory: true) }
    public var stateFile: URL { stateDir.appendingPathComponent("state.json") }
    public var lockFile: URL { stateDir.appendingPathComponent("lock") }
    public var logFile: URL { stateDir.appendingPathComponent("utheme.log") }

    /// Expands `~/` against `home` (not the real home, so tests stay contained).
    public func expand(_ path: String) -> URL {
        if path == "~" { return home }
        if path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2)))
        }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return home.appendingPathComponent(path)
    }

    /// The inverse of `expand`, for display and for hook lines that should
    /// read naturally in a dotfile.
    public func tildify(_ url: URL) -> String {
        let p = url.path
        let h = home.path
        if p == h { return "~" }
        if p.hasPrefix(h + "/") { return "~" + p.dropFirst(h.count) }
        return p
    }
}

extension FileManager {
    func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    /// True for a symlink even if it dangles (`fileExists` follows links).
    func isSymlink(_ url: URL) -> Bool {
        (try? attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    func entryExists(_ url: URL) -> Bool {
        fileExists(atPath: url.path) || isSymlink(url)
    }
}

/// Writes atomically: to a temp file beside the target, then rename. If the
/// target is a symlink (dotfiles!), the write goes to the file it points at
/// and the link survives.
/// `sync` waits for the disk before the rename, so a power cut can't leave an empty file.
package func atomicWrite(_ data: Data, to url: URL, sync: Bool = false) throws {
    let fm = FileManager.default
    let target = resolvingSymlinks(url)
    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    let tmp = target.deletingLastPathComponent()
        .appendingPathComponent(".\(target.lastPathComponent).utheme-\(UUID().uuidString.prefix(8))")
    // A private file's contents are never readable by others, not even for a moment.
    let perms = (try? fm.attributesOfItem(atPath: target.path))?[.posixPermissions]
    do {
        try writeNew(data, to: tmp, mode: perms == nil ? 0o666 : 0o600, sync: sync)
        if let perms { try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: tmp.path) }
    } catch {
        try? fm.removeItem(at: tmp)
        throw error
    }
    if rename(tmp.path, target.path) != 0 {
        let err = String(cString: strerror(errno))
        try? fm.removeItem(at: tmp)
        throw UThemeError.io("could not write \(target.path): \(err)")
    }
}

package func atomicWrite(_ string: String, to url: URL, sync: Bool = false) throws {
    try atomicWrite(Data(string.utf8), to: url, sync: sync)
}

/// Writes a file that mustn't exist yet, created with `mode` (less the umask).
func writeNew(_ data: Data, to url: URL, mode: mode_t, sync: Bool = false) throws {
    let fd = open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, mode)
    guard fd >= 0 else { throw UThemeError.io("could not write \(url.path): \(String(cString: strerror(errno)))") }
    let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    try h.write(contentsOf: data)
    if sync { try h.synchronize() }
    try h.close()
}

/// Follows a chain of symlinks (relative or absolute) to the final path,
/// even when the final file doesn't exist yet.
func resolvingSymlinks(_ url: URL) -> URL {
    var current = url
    for _ in 0..<32 {
        guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path) else {
            return current
        }
        if dest.hasPrefix("/") {
            current = URL(fileURLWithPath: dest)
        } else {
            current = current.deletingLastPathComponent().appendingPathComponent(dest).standardizedFileURL
        }
    }
    return current
}

public enum UThemeError: Error, CustomStringConvertible, Equatable {
    case io(String)
    case parse(String)
    case notFound(String)
    case invalid(String)
    case locked
    case cancelled

    public var description: String {
        switch self {
        case .io(let s): return s
        case .parse(let s): return "parse error: \(s)"
        case .notFound(let s): return s
        case .invalid(let s): return s
        case .locked: return "another utheme switch is running"
        case .cancelled: return "cancelled"
        }
    }
}
