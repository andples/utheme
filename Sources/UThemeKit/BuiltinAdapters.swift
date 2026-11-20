import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Adapters that need code rather than a manifest (DESIGN tier 3).
public enum BuiltinAdapters {
    public static var all: [Adapter] {
        [
            AppearanceAdapter(),
            AccentAdapter(),
            WallpaperAdapter(),
            VSCodeAdapter(id: "vscode", name: "VS Code", app: "Visual Studio Code.app", cli: "code",
                          macSettings: "~/Library/Application Support/Code/User/settings.json",
                          linuxSettings: "~/.config/Code/User/settings.json", extensions: "~/.vscode/extensions"),
            VSCodeAdapter(id: "cursor", name: "Cursor", app: "Cursor.app", cli: "cursor",
                          macSettings: "~/Library/Application Support/Cursor/User/settings.json",
                          linuxSettings: "~/.config/Cursor/User/settings.json", extensions: "~/.cursor/extensions"),
            VSCodeAdapter(id: "vscodium", name: "VSCodium", app: "VSCodium.app", cli: "codium",
                          macSettings: "~/Library/Application Support/VSCodium/User/settings.json",
                          linuxSettings: "~/.config/VSCodium/User/settings.json", extensions: "~/.vscode-oss/extensions"),
            VSCodeAdapter(id: "windsurf", name: "Windsurf", app: "Windsurf.app", cli: "windsurf",
                          macSettings: "~/Library/Application Support/Windsurf/User/settings.json",
                          linuxSettings: "~/.config/Windsurf/User/settings.json", extensions: "~/.windsurf/extensions"),
            ObsidianAdapter(),
            ZenAdapter(),
            TerminalAppAdapter(),
        ]
    }
}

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
        let dark = (theme.meta.appearance ?? theme.palette.mode) != "light"
        p.changes.append(.custom(name: "set appearance to \(dark ? "dark" : "light")") { actx in
            // Remember the user's mode before the first change, so disable can put it back.
            let now = MacSystem.isDarkMode(actx.system)
            let file = Self.savedURL(actx.paths)
            if !FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? atomicWrite(now ? "dark" : "light", to: file)
            }
            // Setting the mode it already has still makes every app redraw; skip it.
            if now == dark { return nil }
            return MacSystem.setDarkMode(dark, actx.system)
        })
        return p
    }

    static func savedURL(_ paths: Paths) -> URL { paths.stateDir.appendingPathComponent("appearance-original") }

    /// Puts the user's light/dark back, unless they've switched it themselves since.
    func cleanup(_ ctx: PlanContext) {
        let file = Self.savedURL(ctx.paths)
        guard let original = try? String(contentsOf: file, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: file)
        let ours = State.load(ctx.paths).current.flatMap { ThemeLibrary.load(paths: ctx.paths, config: ctx.config).theme($0) }
            .map { ($0.meta.appearance ?? $0.palette.mode) != "light" }
        let now = MacSystem.isDarkMode(ctx.system)
        if let ours, now != ours { return } // changed by the user since: keep it
        if now != (original == "dark") { _ = MacSystem.setDarkMode(original == "dark", ctx.system) }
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
        let chosen: (name: String, value: Int?)
        if let want = theme.meta.accent?.lowercased(), want != "auto",
           let a = MacSystem.accents.first(where: { $0.name == want }) {
            chosen = (a.name, a.value)
        } else {
            chosen = MacSystem.nearestAccent(to: theme.palette.accent)
        }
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
        if let bg = theme.preferredBackground {
            p.changes.append(.custom(name: "set wallpaper to \(bg.lastPathComponent)") { actx in
                Self.set(bg, actx)
            })
        } else if ctx.config.generatedWallpaper {
            let dir = ctx.paths.wallpapersDir
            p.changes.append(.custom(name: "set wallpaper to a generated gradient") { actx in
                do {
                    return Self.set(try WallpaperGenerator.file(for: actx.theme, in: dir), actx)
                } catch {
                    return "could not write the wallpaper: \(error)"
                }
            })
        } else {
            p.notes.append("theme has no background; generated wallpapers are off")
        }
        return p
    }

    /// The pictures before utheme's first change (one per desktop), and the one it last set.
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
        return r.stdout.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    static func setDesktop(_ index: Int, to path: String, _ sys: SystemRunner) {
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        _ = sys.run(["osascript", "-e", "tell application \"System Events\" to set picture of desktop \(index + 1) to POSIX file \"\(escaped)\""],
                    timeout: 5)
    }

    /// Remembers the user's pictures before the first change, so disable can put them back.
    static func set(_ url: URL, _ actx: ApplyContext) -> String? {
        let file = savedURL(actx.paths)
        var saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        if saved == nil {
            guard let original = desktops(actx.system) else {
                return "left untouched for safety: couldn't read the current wallpaper to restore it later"
            }
            saved = Saved(original: original, ours: url.path)
        }
        if let err = MacSystem.setWallpaper(url, actx.system) { return err }
        saved?.ours = url.path
        if let data = try? JSONEncoder().encode(saved) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? atomicWrite(data, to: file)
        }
        return nil
    }

    /// Puts back the user's picture on every desktop still showing utheme's.
    func cleanup(_ ctx: PlanContext) {
        let file = Self.savedURL(ctx.paths)
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        if let now = Self.desktops(ctx.system) {
            for (i, current) in now.enumerated() where current == saved.ours {
                if let original = saved.original[safe: i] ?? saved.original.first { Self.setDesktop(i, to: original, ctx.system) }
            }
        }
        try? FileManager.default.removeItem(at: file)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - VS Code family

/// Same approach as Omarchy's omarchy-theme-set-vscode: a local extension
/// carrying the generated theme, registered in extensions.json, selected in
/// settings.json. A theme's official extension is used instead when installed.
struct VSCodeAdapter: Adapter {
    let info: AdapterInfo
    let app: String
    let cli: String
    let macSettings: String
    let linuxSettings: String
    let extensions: String

    static let extID = "utheme.utheme-theme"
    static let extVersion = "1.0.0"
    static let label = "utheme"

    init(id: String, name: String, app: String, cli: String, macSettings: String, linuxSettings: String, extensions: String) {
        info = AdapterInfo(id: id, name: name, category: .editor, tier: .native,
                           summary: "Selects the theme's official \(name) theme if installed, else a generated one (a local extension).",
                           platforms: ["macos", "linux"], manualSteps: nil, experimental: false)
        self.app = app; self.cli = cli
        self.macSettings = macSettings; self.linuxSettings = linuxSettings; self.extensions = extensions
    }

    func settingsURL(_ ctx: PlanContext) -> URL { ctx.paths.expand(ctx.system.isMac ? macSettings : linuxSettings) }

    func detect(_ ctx: PlanContext) -> Detection {
        if let a = ctx.system.appInstalled(app) { return .installed(a.path) }
        if let c = ctx.system.which(cli) { return .installed(c.path) }
        let s = settingsURL(ctx)
        return FileManager.default.fileExists(atPath: s.path) ? .installed(ctx.paths.tildify(s)) : .absent
    }

    /// Whether an extension (publisher.name) is installed in this editor.
    func hasExtension(_ id: String, _ ctx: PlanContext) -> Bool {
        let dir = ctx.paths.expand(extensions)
        let prefix = id.lowercased() + "-"
        let items = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return items.contains { $0.lowercased().hasPrefix(prefix) }
    }

    func colorSources(_ templates: TemplateStore) -> [String: String] {
        (try? templates.load("vscode-theme.json.tpl", adapter: "vscode")).map { ["vscode-theme.json.tpl": $0] } ?? [:]
    }

    func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan {
        var p = AdapterPlan()
        let r = renderer(for: theme, ctx)
        p.files.append(GeneratedFile(path: "vscode-theme.json",
                                     text: r.render(try ctx.templates.load("vscode-theme.json.tpl", adapter: "vscode"))))

        let extDir = ctx.paths.expand(extensions).appendingPathComponent("\(Self.extID)-\(Self.extVersion)")
        let uiTheme = theme.isLight ? "vs" : "vs-dark"
        let manifest = """
        {
            "name": "utheme-theme",
            "displayName": "utheme",
            "description": "The current utheme theme (generated; managed by utheme)",
            "publisher": "utheme",
            "version": "\(Self.extVersion)",
            "engines": { "vscode": "^1.70.0" },
            "categories": ["Themes"],
            "contributes": {
                "themes": [{
                    "label": "\(Self.label)",
                    "uiTheme": "\(uiTheme)",
                    "path": "./themes/utheme-color-theme.json"
                }]
            }
        }

        """
        p.changes.append(.write(at: extDir.appendingPathComponent("package.json"), contents: manifest))
        p.changes.append(.link(at: extDir.appendingPathComponent("themes/utheme-color-theme.json"), target: "vscode-theme.json"))
        let extBase = ctx.paths.expand(extensions)
        let backups = backupsDir(ctx)
        p.changes.append(.custom(name: "register the utheme extension in \(ctx.paths.tildify(extBase))/extensions.json") { _ in
            Self.register(extDir: extDir, base: extBase, backups: backups)
        })

        var name = Self.label
        if let native = theme.meta.native["vscode.theme"] {
            if let ext = theme.meta.native["vscode.extension"], !hasExtension(ext, ctx) {
                p.notes.append("install \(ext) for the official “\(native)” theme; using the generated one")
            } else {
                name = native
            }
        }
        p.changes.append(.setKey(file: settingsURL(ctx), format: .jsonc, key: "workbench.colorTheme",
                                 rawValue: jsonString(name), createFile: true))
        return p
    }

    func backupsDir(_ ctx: PlanContext) -> URL { ctx.paths.stateDir.appendingPathComponent("backups/\(info.id)") }

    /// VS Code 1.7x+ only loads extensions listed in extensions.json. That file is
    /// VS Code's own and lists every extension the user has, so it goes through the
    /// guard like any user file: only utheme's one entry is added, nothing re-serialised.
    static func register(extDir: URL, base: URL, backups: URL) -> String? {
        let file = base.appendingPathComponent("extensions.json")
        let entry: [String: Any] = [
            "identifier": ["id": extID],
            "version": extVersion,
            "location": ["$mid": 1, "fsPath": extDir.path, "external": "file://" + extDir.path,
                         "path": extDir.path, "scheme": "file"],
            "relativeLocation": extDir.lastPathComponent,
        ]
        do {
            let element = String(decoding: try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]), as: UTF8.self)
            try UserFiles.edit(file, kind: .arrayEntry(id: extID), create: true, backups: backups) { text in
                // Already registered at this path: leave the file exactly as it is.
                let b = Array(text.utf8)
                if let s = try? JSONArrayEdit.scan(b),
                   s.elements.contains(where: { JSONArrayEdit.id(b[$0]) == extID && Array(b[$0]) == Array(element.utf8) }) {
                    return text
                }
                return try JSONArrayEdit.add(text, element: element, id: extID)
            }
        } catch {
            return "could not update extensions.json: \(error)"
        }
        // A previous uninstall in VS Code marks the id obsolete; clear that one key.
        let obsolete = base.appendingPathComponent(".obsolete")
        let key = "\(extID)-\(extVersion)"
        if let t = try? String(contentsOf: obsolete, encoding: .utf8), JSONCEdit.get(t, key: key) != nil {
            _ = try? UserFiles.edit(obsolete, kind: .keyRemove(key, .jsonc), create: false, backups: backups) { t in
                try JSONCEdit.remove(t, key: key)
            }
        }
        return nil
    }

    func cleanup(_ ctx: PlanContext) {
        Self.unregister(base: ctx.paths.expand(extensions), backups: backupsDir(ctx))
    }

    static func unregister(base: URL, backups: URL) {
        let file = base.appendingPathComponent("extensions.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        _ = try? UserFiles.edit(file, kind: .arrayEntry(id: extID), create: false, backups: backups) { t in
            try JSONArrayEdit.remove(t, id: extID)
        }
    }
}

// MARK: - Obsidian

/// Like Omarchy's omarchy-theme-set-obsidian: a "utheme" theme in every known vault.
struct ObsidianAdapter: Adapter {
    let info = AdapterInfo(id: "obsidian", name: "Obsidian", category: .app, tier: .generated,
                           summary: "Adds a “utheme” theme to every vault and selects it.",
                           platforms: ["macos", "linux"], manualSteps: nil, experimental: false)

    func registry(_ ctx: PlanContext) -> URL {
        ctx.paths.expand(ctx.system.isMac ? "~/Library/Application Support/obsidian/obsidian.json" : "~/.config/obsidian/obsidian.json")
    }

    func vaults(_ ctx: PlanContext) -> [URL] {
        guard let data = try? Data(contentsOf: registry(ctx)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaults = obj["vaults"] as? [String: Any] else { return [] }
        return vaults.values.compactMap { ($0 as? [String: Any])?["path"] as? String }
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.isDirectory($0.appendingPathComponent(".obsidian")) }
            .sorted { $0.path < $1.path }
    }

    func detect(_ ctx: PlanContext) -> Detection {
        if let a = ctx.system.appInstalled("Obsidian.app") { return .installed(a.path) }
        return FileManager.default.fileExists(atPath: registry(ctx).path) ? .installed("Obsidian") : .absent
    }

    func colorSources(_ templates: TemplateStore) -> [String: String] {
        (try? templates.load("obsidian.css.tpl", adapter: "obsidian")).map { ["obsidian.css.tpl": $0] } ?? [:]
    }

    func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan {
        var p = AdapterPlan()
        let r = renderer(for: theme, ctx)
        p.files.append(GeneratedFile(path: "obsidian.css", text: r.render(try ctx.templates.load("obsidian.css.tpl", adapter: "obsidian"))))
        let manifest = """
        {
          "name": "utheme",
          "version": "1.0.0",
          "minAppVersion": "0.16.0",
          "description": "Follows the current utheme theme (managed by utheme)",
          "author": "utheme"
        }

        """
        let vs = vaults(ctx)
        if vs.isEmpty { p.notes.append("no vaults found in \(ctx.paths.tildify(registry(ctx)))") }
        for v in vs {
            let dir = v.appendingPathComponent(".obsidian/themes/utheme")
            p.changes.append(.write(at: dir.appendingPathComponent("manifest.json"), contents: manifest))
            p.changes.append(.copy(source: "obsidian.css", to: dir.appendingPathComponent("theme.css")))
            p.changes.append(.setKey(file: v.appendingPathComponent(".obsidian/appearance.json"), format: .jsonc,
                                     key: "cssTheme", rawValue: "\"utheme\"", createFile: true))
        }
        return p
    }
}

// MARK: - Zen Browser

/// Zen (Firefox-based) reads `chrome/userChrome.css` in each profile at startup,
/// once `toolkit.legacyUserProfileCustomizations.stylesheets` is on. utheme adds
/// one `@import` of its own file to userChrome.css and one pref line to user.js,
/// both as removable marked blocks. It only overrides Zen's root colour variables,
/// so Zen derives every other shade itself. It never restarts the browser.
struct ZenAdapter: Adapter {
    let info = AdapterInfo(id: "zen", name: "Zen Browser", category: .app, tier: .generated,
                           summary: "Browser colours for every Zen profile. Applies the next time Zen starts.",
                           platforms: ["macos", "linux"],
                           manualSteps: "Quit and reopen Zen to see a new theme (Zen only reads its styles at startup).",
                           experimental: false)

    func roots(_ ctx: PlanContext) -> [URL] {
        ctx.system.isMac
            ? [ctx.paths.expand("~/Library/Application Support/zen")]
            : [ctx.paths.expand("~/.zen"), ctx.paths.expand("~/.config/zen")]
    }

    /// Profile folders listed in profiles.ini (relative or absolute paths).
    func profiles(_ ctx: PlanContext) -> [URL] {
        var out: [URL] = []
        for root in roots(ctx) {
            guard let text = try? String(contentsOf: root.appendingPathComponent("profiles.ini"), encoding: .utf8) else { continue }
            var path: String?
            var relative = true
            func flush() {
                if let p = path {
                    let url = relative ? root.appendingPathComponent(p) : URL(fileURLWithPath: p)
                    if FileManager.default.isDirectory(url), !out.contains(url) { out.append(url) }
                }
                path = nil
                relative = true
            }
            for raw in splitLines(text) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("[") { flush(); continue }
                if line.hasPrefix("Path=") { path = String(line.dropFirst(5)) }
                if line.hasPrefix("IsRelative=") { relative = line.hasSuffix("1") }
            }
            flush()
        }
        return out.sorted { $0.path < $1.path }
    }

    func detect(_ ctx: PlanContext) -> Detection {
        for app in ["Zen.app", "Zen Browser.app"] {
            if let a = ctx.system.appInstalled(app) { return .installed(a.path) }
        }
        if ctx.system.which("zen") != nil || ctx.system.which("zen-browser") != nil { return .installed("zen") }
        return profiles(ctx).isEmpty ? .absent : .installed("Zen profiles")
    }

    func hooks(_ ctx: PlanContext) -> [Hook] {
        profiles(ctx).flatMap { profile -> [Hook] in
            [
                Hook(file: profile.appendingPathComponent("chrome/userChrome.css"),
                     body: ["@import url(\"utheme.css\");"], comment: "/*", commentEnd: "*/",
                     position: .start, create: true, conflict: nil),
                Hook(file: profile.appendingPathComponent("user.js"),
                     body: ["user_pref(\"toolkit.legacyUserProfileCustomizations.stylesheets\", true);"],
                     comment: "//", position: .end, create: true, conflict: nil),
            ]
        }
    }

    func colorSources(_ templates: TemplateStore) -> [String: String] {
        (try? templates.load("zen.css.tpl", adapter: "zen")).map { ["zen.css.tpl": $0] } ?? [:]
    }

    func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan {
        var p = AdapterPlan()
        let r = renderer(for: theme, ctx)
        p.files.append(GeneratedFile(path: "zen.css", text: r.render(try ctx.templates.load("zen.css.tpl", adapter: "zen"))))
        let ps = profiles(ctx)
        if ps.isEmpty { p.notes.append("no Zen profiles found") }
        for profile in ps {
            p.changes.append(.copy(source: "zen.css", to: profile.appendingPathComponent("chrome/utheme.css")))
        }
        p.notes.append("takes effect the next time Zen starts")
        return p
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

    func cleanup(_ ctx: PlanContext) {
        guard ctx.system.isMac else { return }
        if let s = ctx.system.scratch { s.note("remove the “utheme” Terminal.app profile"); return }
        Self.removeProfile(prefs: UserDefaults(suiteName: Self.domain),
                           backups: ctx.paths.stateDir.appendingPathComponent("backups/\(info.id)"))
    }
}
