import Foundation

/// Where a theme came from decides what it may ship (see `ImportFilter`).
public enum ThemeOrigin: String, Sendable, Codable {
    /// Bundled with utheme.
    case builtin
    /// In a folder the user owns: ~/.config/utheme/themes or a configured theme_dirs entry.
    case user
}

/// Metadata from a theme's optional `utheme.toml` (plus Omarchy's
/// `vscode.json` / `light.mode`, read as the same information).
public struct ThemeMeta: Sendable, Equatable {
    public var name: String?
    public var family: String?
    /// The id of the opposite-mode partner, for Auto mode.
    public var variantOf: String?
    public var author: String?
    public var license: String?
    public var source: String?
    /// Which library the theme comes from, for grouping in the Store ("Omarchy",
    /// "Catppuccin", "Base16", ...). Missing on a built-in means Omarchy.
    public var collection: String?
    /// When the theme joined its collection ("2026-11-20"), for the Store's "Recently Added".
    public var added: String?
    /// `[native]`: an app's own name for this theme. Flattened to dotted keys:
    /// `native.vscode.theme`, `native.neovim.colorscheme`, `native.bat`, ...
    public var native: [String: String] = [:]
    /// `[macos] appearance = "dark" | "light"`
    public var appearance: String?
    /// `[macos] accent = "auto" | "blue" | ... | "multicolor"`
    public var accent: String?
    /// `[macos] wallpaper = "backgrounds/x.jpg"`: preferred background.
    public var wallpaper: String?
    public var tags: [String] = []

    public init() {}
}

public struct Theme: Sendable, Identifiable, Equatable {
    /// The folder name. Stable; used in config and history.
    public let id: String
    public let directory: URL
    public let origin: ThemeOrigin
    public let palette: Palette
    public let meta: ThemeMeta
    /// Background images, sorted by file name.
    public let backgrounds: [URL]
    /// Every other file in the theme folder (per-app overrides like btop.theme).
    public let files: [String]

    public var name: String { meta.name ?? Theme.prettify(id) }
    public var isLight: Bool { palette.isLight }

    public static func prettify(_ id: String) -> String {
        id.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    /// Loads a theme folder. Requires colors.toml.
    public static func load(from dir: URL, origin: ThemeOrigin) throws -> Theme {
        let fm = FileManager.default
        let colorsURL = dir.appendingPathComponent("colors.toml")
        guard let text = try? String(contentsOf: colorsURL, encoding: .utf8) else {
            throw UThemeError.notFound("\(dir.lastPathComponent): no colors.toml")
        }
        let lightFile = fm.fileExists(atPath: dir.appendingPathComponent("light.mode").path)
        let palette = Palette.resolve(colorsToml: text, lightModeFile: lightFile)

        var meta = ThemeMeta()
        let metaURL = dir.appendingPathComponent("utheme.toml")
        if fm.fileExists(atPath: metaURL.path) {
            meta = try parseMeta(TOML.parse(contentsOf: metaURL))
        }
        // Omarchy's vscode.json is the same information as [native].vscode.
        let vscodeURL = dir.appendingPathComponent("vscode.json")
        if meta.native["vscode.theme"] == nil,
           let data = try? Data(contentsOf: vscodeURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let n = obj["name"] as? String, isSafeLabel(n) { meta.native["vscode.theme"] = n }
            if let e = obj["extension"] as? String, isSafeExtensionID(e) { meta.native["vscode.extension"] = e }
        }

        var backgrounds: [URL] = []
        let bgDir = dir.appendingPathComponent("backgrounds")
        if let items = try? fm.contentsOfDirectory(atPath: bgDir.path) {
            let exts: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tiff", "bmp", "gif"]
            backgrounds = items.filter { exts.contains(($0 as NSString).pathExtension.lowercased()) }
                .sorted()
                .map { bgDir.appendingPathComponent($0) }
        }
        let files = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { !$0.hasPrefix(".") && $0 != "backgrounds" }
            .sorted()

        return Theme(id: dir.lastPathComponent, directory: dir, origin: origin, palette: palette,
                     meta: meta, backgrounds: backgrounds, files: files)
    }

    static func parseMeta(_ t: TOMLValue) -> ThemeMeta {
        var m = ThemeMeta()
        // A theme can come from anyone. These land in generated files (some of them run: the
        // shell integration's, Neovim's) and in terminals, so no line breaks or escapes.
        func text(_ k: String) -> String? { t[k]?.string.map(oneLine) }
        m.name = text("name")
        m.family = text("family")
        m.variantOf = text("variant_of")
        m.author = text("author")
        m.license = text("license")
        m.source = text("source")
        m.collection = text("collection")
        m.added = text("added")
        m.tags = (t["tags"]?.stringArray ?? []).map(oneLine)
        if let native = t["native"]?.table {
            flatten(native, prefix: "native", into: &m.native)
            // Strip the "native." prefix: keys are stored relative.
            m.native = Dictionary(uniqueKeysWithValues: m.native.map { (String($0.key.dropFirst(7)), $0.value) })
                .filter { isSafeNative($0.key, $0.value) }
        }
        if let mac = t["macos"]?.table {
            m.appearance = mac["appearance"]?.string
            m.accent = mac["accent"]?.string
            m.wallpaper = mac["wallpaper"]?.string
        }
        return m
    }

    static func flatten(_ t: [String: TOMLValue], prefix: String, into out: inout [String: String]) {
        for (k, v) in t {
            let key = "\(prefix).\(k)"
            switch v {
            case .table(let sub): flatten(sub, prefix: key, into: &out)
            case .string(let s): out[key] = s
            case .bool(let b): out[key] = b ? "true" : "false"
            case .integer(let i): out[key] = String(i)
            case .float(let d): out[key] = String(d)
            case .array: break
            }
        }
    }

    /// A theme name that can go into settings.json / AppleScript safely.
    static func isSafeLabel(_ s: String) -> Bool {
        !s.isEmpty && s.count < 120 && !s.unicodeScalars.contains { isBreak($0) || $0 == "\"" || $0 == "\\" }
    }

    /// Control characters and Unicode line breaks.
    static func isBreak(_ u: Unicode.Scalar) -> Bool {
        u.value < 0x20 || (0x7f...0x9f).contains(u.value) || u.value == 0x2028 || u.value == 0x2029
    }

    /// `s` with every control character or line break turned into a space.
    static func oneLine(_ s: String) -> String {
        guard s.unicodeScalars.contains(where: isBreak) else { return s }
        return String(String.UnicodeScalarView(s.unicodeScalars.map { isBreak($0) ? " " : $0 }))
    }

    /// Whether a `[native]` entry may reach the templates: a plain label (BAT_THEME puts it
    /// in shell quotes), under a key that can't pass for a transformed one: a theme setting
    /// `colorscheme_json` itself would be pasted into Neovim's Lua unquoted.
    static func isSafeNative(_ key: String, _ value: String) -> Bool {
        isSafeLabel(value) && !value.contains(where: { "'`$".contains($0) })
            && !TemplateRenderer.suffixes.contains { key.hasSuffix($0.0) }
    }

    static func isSafeExtensionID(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" }
    }

    /// The background utheme will use: the one named in utheme.toml, else the first.
    public var preferredBackground: URL? {
        if let w = meta.wallpaper {
            let url = directory.appendingPathComponent(w)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return backgrounds.first
    }

    /// Values exposed to templates beyond the palette.
    public var templateContext: [String: String] {
        var ctx: [String: String] = [
            "theme.id": String(id.map { $0.unicodeScalars.contains { Theme.isBreak($0) || "'\"\\`$".unicodeScalars.contains($0) } ? "-" : $0 }),
            // In comments of every kind of file, CSS's included.
            "theme.name": Theme.oneLine(name).replacingOccurrences(of: "*/", with: "* /"),
            "theme.mode": palette.mode,
            "theme.is_light": palette.isLight ? "true" : "",
            "theme.is_dark": palette.isLight ? "" : "true",
        ]
        for (k, v) in meta.native { ctx["native.\(k)"] = v }
        return ctx
    }
}

/// All themes visible to utheme, merged from several folders. Earlier
/// folders win on id clashes: user themes, then extra theme_dirs, then built-ins.
public struct ThemeLibrary: Sendable, Catalog {
    /// The themes a new install starts with in the picker (docs/STORE.md): two light,
    /// six dark. Everything else is in the Store until installed.
    public static let starterThemes = ["tokyo-night", "catppuccin", "catppuccin-latte", "gruvbox",
                                       "nord", "everforest", "kanagawa", "rose-pine"]

    public private(set) var themes: [Theme] = []
    /// Folders that failed to load and why, for the UI and `doctor`.
    public private(set) var problems: [String] = []

    public init(themes: [Theme], problems: [String] = []) {
        self.themes = themes
        self.problems = problems
    }

    public static func load(paths: Paths, config: Config) -> ThemeLibrary {
        var sources: [(URL, ThemeOrigin)] = [(paths.userThemesDir, .user)]
        // Studio drafts are never library themes, even if a theme_dirs entry points at them.
        let studio = paths.studioDir.standardizedFileURL.path
        for d in config.themeDirs {
            let u = paths.expand(d)
            let p = u.standardizedFileURL.path
            if p == studio || p.hasPrefix(studio + "/") { continue }
            sources.append((u, .user))
        }
        if let builtin = Resources.themesDir { sources.append((builtin, .builtin)) }

        var seen = Set<String>()
        var themes: [Theme] = []
        var problems: [String] = []
        let fm = FileManager.default
        for (dir, origin) in sources {
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for name in names.sorted() where !name.hasPrefix(".") {
                let sub = dir.appendingPathComponent(name)
                guard fm.isDirectory(sub), !seen.contains(name) else { continue }
                guard fm.fileExists(atPath: sub.appendingPathComponent("colors.toml").path) else { continue }
                do {
                    themes.append(try Theme.load(from: sub, origin: origin))
                    seen.insert(name)
                } catch {
                    problems.append("\(paths.tildify(sub)): \(error)")
                }
            }
        }
        themes.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return ThemeLibrary(themes: themes, problems: problems)
    }

    public func theme(_ id: String) -> Theme? {
        if let t = themes.first(where: { $0.id == id }) { return t }
        let lower = id.lowercased()
        return themes.first { $0.name.lowercased() == lower || $0.id.lowercased() == lower }
    }

    /// Case-insensitive search on name, id, author, collection, family, mode and tags
    /// (`StoreIndex.searchText`): every word must appear.
    public func search(_ query: String) -> [Theme] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return themes }
        return themes.filter { StoreIndex.matches($0, query: q) }
    }

    /// The opposite-mode partner, for Auto mode: the explicit `variant_of`,
    /// else a theme in the same family with the other mode.
    public func partner(of theme: Theme) -> Theme? {
        if let v = theme.meta.variantOf, let t = self.theme(v) { return t }
        if let back = themes.first(where: { $0.meta.variantOf == theme.id }) { return back }
        if let fam = theme.meta.family {
            return themes.first { $0.meta.family == fam && $0.isLight != theme.isLight && $0.id != theme.id }
        }
        return nil
    }
}

/// Where the Store's themes come from. Today that's the library (built-ins plus the user's
/// folders); a remote community index can conform later without changing the store's
/// rules or UI (docs/STORE.md).
public protocol Catalog: Sendable {
    /// Every theme the catalog offers, in display order.
    var themes: [Theme] { get }
}

/// Locates bundled resources. Checked in order: `UTHEME_RESOURCES`, an .app's
/// Contents/Resources, the folder beside the executable (Homebrew install),
/// then SwiftPM's generated bundle (development builds).
public enum Resources {
    public static let root: URL? = {
        let fm = FileManager.default
        func valid(_ u: URL) -> Bool { fm.isDirectory(u.appendingPathComponent("themes")) }
        if let env = ProcessInfo.processInfo.environment["UTHEME_RESOURCES"] {
            let u = URL(fileURLWithPath: env)
            if valid(u) { return u }
        }
        let bundleName = "utheme_UThemeCore.bundle"
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent(bundleName))
            candidates.append(res.appendingPathComponent(bundleName).appendingPathComponent("Contents/Resources"))
        }
        let exe = URL(fileURLWithPath: CommandLine.arguments.first ?? "").resolvingSymlinksInPath().deletingLastPathComponent()
        candidates.append(exe.appendingPathComponent(bundleName))
        candidates.append(exe.appendingPathComponent(bundleName).appendingPathComponent("Contents/Resources"))
        candidates.append(exe.appendingPathComponent("../Resources/\(bundleName)").standardizedFileURL)
        candidates.append(exe.appendingPathComponent("../Resources/\(bundleName)/Contents/Resources").standardizedFileURL)
        candidates.append(exe.appendingPathComponent("../share/utheme").standardizedFileURL)
        for c in candidates where valid(c) { return c }
        // SwiftPM's accessor; on the Mac it also knows the build directory.
        let module = Bundle.module.resourceURL ?? Bundle.module.bundleURL
        if valid(module) { return module }
        let nested = module.appendingPathComponent("Contents/Resources")
        return valid(nested) ? nested : nil
    }()

    public static var themesDir: URL? { root?.appendingPathComponent("themes") }
    public static var adaptersDir: URL? { root?.appendingPathComponent("adapters") }
}
