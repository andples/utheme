import Foundation

/// Adapters that need code rather than a manifest (DESIGN tier 3) and work on every
/// platform. Platform-only ones come from the `Platform` (`MacPlatform.builtinAdapters`
/// in UThemeMac, `LinuxPlatform.builtinAdapters` in UThemeLinux).
public enum BuiltinAdapters {
    public static var all: [Adapter] {
        [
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
        ]
    }
}

extension Array {
    package subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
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
        // No list yet but other extensions are there: the editor builds the list from the
        // folders. One holding only utheme's entry would hide all the others.
        let fm = FileManager.default
        if !fm.fileExists(atPath: file.path),
           ((try? fm.contentsOfDirectory(atPath: base.path)) ?? []).contains(where: {
               !$0.hasPrefix(".") && $0 != extDir.lastPathComponent && fm.fileExists(atPath: base.appendingPathComponent("\($0)/package.json").path)
           }) { return nil }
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

    func cleanup(_ ctx: PlanContext) -> [String] {
        Self.unregister(base: ctx.paths.expand(extensions), backups: backupsDir(ctx))
        return []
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
