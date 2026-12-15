import Foundation
#if canImport(AppKit)
import AppKit
#endif
import UThemeCore

// MARK: - macOS appearance

struct AppearanceAdapter: Adapter {
    let info = AdapterInfo(id: "macos-appearance", name: "Light / Dark appearance", category: .system, tier: .hardcoded,
                           summary: "Switches macOS between light and dark to match the theme.",
                           platforms: ["macos"], manualSteps: nil, experimental: false)

    func detect(_ ctx: PlanContext) -> Detection { ctx.system.isMac ? .installed("macOS") : .absent }

    func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan {
        var p = AdapterPlan()
        // Auto mode follows macOS; it must not fight it.
        if ctx.config.auto { p.notes.append("Auto mode: following macOS instead of setting it"); return p }
        let dark = SystemLook.isDark(theme)
        p.changes.append(.custom(name: "set appearance to \(dark ? "dark" : "light")") { actx in
            // Remember the user's mode before the first change, so disable can put it back.
            let now = MacSystem.isDarkMode(actx.system)
            let file = Self.savedURL(actx.paths)
            if !FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? atomicWrite(now ? "dark" : "light", to: file)
            }
            // In the app it lands in the background (AppearanceSwitcher): System Events can
            // take seconds, and the next switch shouldn't wait for it.
            if AppearanceSwitcher.applies(to: actx.system) { return AppearanceSwitcher.shared.request(dark, actx.system) }
            // Setting the mode it already has still makes every app redraw; skip it.
            if now == dark { return nil }
            return MacSystem.setDarkMode(dark, actx.system)
        })
        return p
    }

    static func savedURL(_ paths: Paths) -> URL { paths.stateDir.appendingPathComponent("appearance-original") }

    /// Puts the user's light/dark back, unless they've switched it themselves since.
    func cleanup(_ ctx: PlanContext) -> [String] {
        let file = Self.savedURL(ctx.paths)
        guard let original = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        try? FileManager.default.removeItem(at: file)
        let ours = State.load(ctx.paths).current.flatMap { ThemeLibrary.load(paths: ctx.paths, config: ctx.config).theme($0) }
            .map { ($0.meta.appearance ?? $0.palette.mode) != "light" }
        let now = MacSystem.isDarkMode(ctx.system)
        if let ours, now != ours { return [] } // changed by the user since: keep it
        if now != (original == "dark") { _ = MacSystem.setDarkMode(original == "dark", ctx.system) }
        return []
    }
}

// MARK: - accent + highlight

struct AccentAdapter: Adapter {
    let info = AdapterInfo(id: "macos-accent", name: "Accent & highlight colour", category: .system, tier: .hardcoded,
                           summary: "Picks the closest of macOS's eight accent colours, and sets the text highlight to the theme's selection colour.",
                           platforms: ["macos"], manualSteps: nil, experimental: false)

    func detect(_ ctx: PlanContext) -> Detection { ctx.system.isMac ? .installed("macOS") : .absent }

    func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan {
        var p = AdapterPlan()
        let chosen = MacSystem.accent(for: theme.palette, override: theme.meta.accent)
        if let v = chosen.value {
            p.changes.append(.defaults(domain: "-g", key: "AppleAccentColor", value: .int(v)))
        } else {
            p.changes.append(.defaults(domain: "-g", key: "AppleAccentColor", value: .delete))
        }
        let sel = theme.palette.color("selection_background") ?? theme.palette.accent
        let (r, g, b) = sel.unit
        p.changes.append(.defaults(domain: "-g", key: "AppleHighlightColor",
                                   value: .string(String(format: "%.6f %.6f %.6f Other", r, g, b))))
        p.changes.append(.colorNotification)
        p.notes.append("accent: \(chosen.name)")
        return p
    }
}

// MARK: - wallpaper

struct WallpaperAdapter: Adapter {
    let info = AdapterInfo(id: "macos-wallpaper", name: "Wallpaper", category: .system, tier: .hardcoded,
                           summary: "Uses the theme's own background, or a gradient generated from its colours.",
                           platforms: ["macos"], manualSteps: nil, experimental: false)

    func detect(_ ctx: PlanContext) -> Detection { ctx.system.isMac ? .installed("macOS") : .absent }

    func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan {
        var p = AdapterPlan()
        // The theme's chosen wallpaper (ThemeWallpapers: own, linked or generated).
        // `wallpaper = false` (Settings → Use the theme's background) means never.
        let chosen = ctx.config.wallpaper ? ThemeWallpapers.chosen(for: theme, paths: ctx.paths, config: ctx.config) : nil
        // Said in the change itself, so the preview before enabling shows it too.
        let lossy = chosen != nil && Self.cantRestore(ctx.paths, ctx.system)
        let warning = lossy ? " (\(DesktopPicture.cantRestoreMessage))" : ""
        if lossy { p.notes.append(DesktopPicture.cantRestoreMessage) }
        if let bg = chosen?.url {
            p.changes.append(.custom(name: "set wallpaper to \(bg.lastPathComponent)\(warning)") { actx in
                Self.set(bg, actx)
            })
        } else if chosen?.kind == .generated {
            let dir = ctx.paths.wallpapersDir
            p.changes.append(.custom(name: "set wallpaper to a generated gradient\(warning)") { actx in
                do {
                    return Self.set(try WallpaperGenerator.file(for: actx.theme, in: dir), actx)
                } catch {
                    return "could not write the wallpaper: \(error)"
                }
            })
        } else if FileManager.default.fileExists(atPath: Self.savedURL(ctx.paths).path) {
            // None picked: the person's own wallpaper. utheme changed it earlier, so put theirs back.
            p.changes.append(.custom(name: "put your own wallpaper back") { actx in
                Self.restore(actx.paths, actx.system)
            })
        } else {
            p.notes.append("no wallpaper picked for this theme; the desktop picture is left alone")
        }
        return p
    }

    /// The pictures before utheme's first change (one per desktop; "" where macOS didn't say,
    /// `DesktopPicture`), and the one it last set.
    struct Saved: Codable { var original: [String]; var ours: String }

    static func savedURL(_ paths: Paths) -> URL { paths.stateDir.appendingPathComponent("wallpaper.json") }

    /// The picture of every desktop (the current Space on each screen), in System Events' order.
    static func desktops(_ sys: SystemRunner) -> [String]? {
        let r = sys.run(["osascript", "-e", """
            set out to ""
            tell application "System Events" to repeat with d in desktops
              set out to out & (picture of d) & linefeed
            end repeat
            return out
            """], timeout: 5)
        guard r.ok else { return nil }
        // One line per desktop, then blank ones; an empty line between keeps its place.
        var lines = r.stdout.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while lines.last == "" { lines.removeLast() }
        return lines
    }

    /// The pictures worth saving as the user's own: not utheme's (left on the desktop because
    /// there was nothing to put back), and "" where macOS doesn't name one.
    static func originals(_ now: [String], _ paths: Paths) -> [String] {
        let ours = [paths.dataDir, paths.configDir].map { $0.path + "/" }
        return now.map { p in ours.contains { p.hasPrefix($0) } ? "" : DesktopPicture.known(p) ?? "" }
    }

    static func saved(_ paths: Paths) -> Saved? {
        (try? Data(contentsOf: savedURL(paths))).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    /// Whether a desktop's own wallpaper is (or, before the first change, would be) one utheme
    /// can't put back.
    static func cantRestore(_ paths: Paths, _ sys: SystemRunner) -> Bool {
        let original = saved(paths)?.original ?? desktops(sys) ?? []
        return original.contains { DesktopPicture.known($0) == nil }
    }

    func warnings(_ ctx: PlanContext) -> [String] {
        guard let s = Self.saved(ctx.paths), s.original.contains(where: { DesktopPicture.known($0) == nil }) else { return [] }
        return ["the wallpaper you had before utheme was dynamic (or otherwise not a picture file), so turning this off can't put it back; choose it again in System Settings → Wallpaper"]
    }

    static func setDesktop(_ index: Int, to path: String, _ sys: SystemRunner) {
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        _ = sys.run(["osascript", "-e", "tell application \"System Events\" to set picture of desktop \(index + 1) to POSIX file \"\(escaped)\""],
                    timeout: 5)
    }

    /// Remembers the user's pictures before the first change, so disable can put them back.
    static func set(_ url: URL, _ actx: ApplyContext) -> String? {
        let file = savedURL(actx.paths)
        func write(_ s: Saved) -> Bool {
            guard let data = try? JSONEncoder().encode(s) else { return false }
            return (try? atomicWrite(data, to: file)) != nil
        }
        let before = saved(actx.paths)
        var record: Saved
        if let before { record = before } else {
            guard let now = desktops(actx.system) else {
                return "left untouched for safety: couldn't read the current wallpaper to restore it later"
            }
            record = Saved(original: originals(now, actx.paths), ours: url.path)
            // On disk before the change, so a crash in between can't lose them.
            guard write(record) else { return "left untouched for safety: couldn't save the current wallpaper to restore it later" }
        }
        if let err = MacSystem.setWallpaper(url, actx.system) {
            if before == nil { try? FileManager.default.removeItem(at: file) }
            return err
        }
        record.ours = url.path
        return write(record) ? nil : "couldn't record the wallpaper change"
    }

    /// Puts back the user's picture on every desktop still showing utheme's.
    func cleanup(_ ctx: PlanContext) -> [String] { [Self.restore(ctx.paths, ctx.system)].compactMap { $0 } }

    /// The user's own pictures back on every desktop still showing utheme's; a desktop they
    /// changed since keeps theirs. Forgets the saved pictures (the next change saves anew).
    /// Returns a message when a desktop's wallpaper wasn't a picture utheme could save: it
    /// keeps the one it has, never a stand-in.
    static func restore(_ paths: Paths, _ sys: SystemRunner) -> String? {
        guard let saved = saved(paths) else { return nil }
        // Can't see the desktops (System Events busy or not allowed): keep the record for next time.
        guard let now = desktops(sys) else { return "couldn't read the desktops, so your own wallpaper wasn't put back yet" }
        var lost = false
        for (i, current) in now.enumerated() where current == saved.ours {
            if let original = DesktopPicture.known(saved.original[safe: i] ?? saved.original.first) { setDesktop(i, to: original, sys) }
            else { lost = true }
        }
        try? FileManager.default.removeItem(at: savedURL(paths))
        return lost ? "couldn't put back the wallpaper you had before utheme: it was dynamic (or otherwise not a picture file); choose it again in System Settings → Wallpaper" : nil
    }
}

// MARK: - Terminal.app

/// Adds a "utheme" profile to Terminal.app and makes it the default. Open
/// windows are recoloured by the shell integration's OSC sequences, since
/// Terminal only loads profiles at launch.
struct TerminalAppAdapter: Adapter {
    let info = AdapterInfo(id: "terminal-app", name: "Terminal.app", category: .terminal, tier: .hardcoded,
                           summary: "A “utheme” profile set as the default. Open windows recolour through the Shell integration.",
                           platforms: ["macos"], manualSteps: nil, experimental: true)

    func detect(_ ctx: PlanContext) -> Detection {
        ctx.system.isMac ? (ctx.system.appInstalled("Utilities/Terminal.app") ?? ctx.system.appInstalled("Terminal.app"))
            .map { .installed($0.path) } ?? .installed("Terminal.app") : .absent
    }

    func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan {
        var p = AdapterPlan()
        let palette = theme.palette
        let backups = ctx.paths.stateDir.appendingPathComponent("backups/\(info.id)")
        p.changes.append(.custom(name: "write the “utheme” Terminal.app profile") { actx in
            // Terminal's preferences are the real ones whatever the home: not from a scratch home.
            if let s = actx.system.scratch { s.note("write the “utheme” Terminal.app profile"); return nil }
            return Self.writeProfile(palette, prefs: UserDefaults(suiteName: Self.domain), backups: backups)
        })
        p.changes.append(.defaults(domain: "com.apple.Terminal", key: "Default Window Settings", value: .string("utheme")))
        p.changes.append(.defaults(domain: "com.apple.Terminal", key: "Startup Window Settings", value: .string("utheme")))
        // No reload: a running Terminal doesn't see profile changes made from outside (checked
        // on macOS 27, re-selecting the profile by AppleScript leaves open windows as they
        // were). New windows use it; open ones recolour through the Shell integration.
        if !ctx.config.isEnabled("shell") { p.notes.append("enable the Shell integration to recolour open windows live") }
        return p
    }

    static let domain = "com.apple.Terminal"
    static let profilesKey = "Window Settings"

    /// Terminal keeps every profile in one dictionary, so writing ours means writing
    /// theirs too. Never on a guess: refuse if it isn't the shape we expect, back it up
    /// first, and check afterwards that every other profile is exactly as it was.
    static func writeProfile(_ palette: Palette, prefs: UserDefaults?, backups: URL) -> String? {
        #if canImport(AppKit)
        func archived(_ c: RGB) -> Data? {
            let (r, g, b) = c.unit
            let color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
            return try? NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: false)
        }
        guard let prefs else { return "cannot open Terminal preferences" }
        let raw = prefs.object(forKey: profilesKey)
        if raw != nil, !(raw is [String: Any]) {
            return "left untouched for safety: Terminal's profiles aren't in the expected format"
        }
        let before = (raw as? [String: Any]) ?? [:]
        var all = before
        // Start from the user's current default so their font and sizes carry over.
        let base = (prefs.string(forKey: "Default Window Settings")).flatMap { $0 == "utheme" ? nil : all[$0] as? [String: Any] }
        var profile = base ?? (all["utheme"] as? [String: Any]) ?? [:]
        profile["name"] = "utheme"
        profile["type"] = "Window Settings"
        profile["ProfileCurrentVersion"] = 2.07
        let names = ["Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White"]
        let ansi = palette.ansi
        for (i, n) in names.enumerated() {
            profile["ANSI\(n)Color"] = archived(ansi[i])
            profile["ANSIBright\(n)Color"] = archived(ansi[i + 8])
        }
        profile["BackgroundColor"] = archived(palette.background)
        profile["TextColor"] = archived(palette.foreground)
        profile["TextBoldColor"] = archived(palette.rgb("bright_foreground"))
        profile["CursorColor"] = archived(palette.rgb("cursor"))
        profile["SelectionColor"] = archived(palette.rgb("selection_background"))
        all["utheme"] = profile
        return replaceProfiles(prefs, before: before, after: all, backups: backups)
        #else
        return "Terminal.app is macOS-only"
        #endif
    }

    /// Removes the "utheme" profile, unless Terminal still uses it as the default.
    static func removeProfile(prefs: UserDefaults?, backups: URL) {
        guard let prefs, let before = prefs.object(forKey: profilesKey) as? [String: Any], before["utheme"] != nil,
              prefs.string(forKey: "Default Window Settings") != "utheme",
              prefs.string(forKey: "Startup Window Settings") != "utheme" else { return }
        var after = before
        after["utheme"] = nil
        _ = replaceProfiles(prefs, before: before, after: after, backups: backups)
    }

    /// Writes the profiles dictionary only after backing it up, then reads it back: if any
    /// profile other than utheme's isn't exactly as before, the original goes back.
    static func replaceProfiles(_ prefs: UserDefaults, before: [String: Any], after: [String: Any], backups: URL) -> String? {
        func others(_ d: [String: Any]) -> NSDictionary { NSDictionary(dictionary: d.filter { $0.key != "utheme" }) }
        if !before.isEmpty {
            guard let data = try? PropertyListSerialization.data(fromPropertyList: before, format: .binary, options: 0),
                  (try? UserFiles.backupFile(URL(fileURLWithPath: "/\(domain)/\(profilesKey).plist"), data, into: backups)) != nil else {
                return "left untouched for safety: could not back up Terminal's profiles"
            }
        }
        prefs.set(after, forKey: profilesKey)
        let readBack = prefs.dictionary(forKey: profilesKey) ?? [:]
        if others(readBack) != others(before) {
            prefs.set(before, forKey: profilesKey)
            return "Terminal's other profiles didn't read back unchanged; put them back"
        }
        return nil
    }

    func cleanup(_ ctx: PlanContext) -> [String] {
        guard ctx.system.isMac else { return [] }
        if let s = ctx.system.scratch { s.note("remove the “utheme” Terminal.app profile"); return [] }
        Self.removeProfile(prefs: UserDefaults(suiteName: Self.domain),
                           backups: ctx.paths.stateDir.appendingPathComponent("backups/\(info.id)"))
        return []
    }
}
