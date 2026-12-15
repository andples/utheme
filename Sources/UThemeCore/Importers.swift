import Foundation

/// Turns other theme formats into utheme (Omarchy-format) theme folders.
public enum Importer {
    public struct Result: Sendable {
        public var id: String
        public var name: String
        /// Files left out of an imported folder for safety.
        public var dropped: [String]
        /// A share code whose theme utheme already had: nothing was written, and `id`
        /// names that theme.
        public var existed: Bool = false
        /// Where the theme that had this id before went (`Paths.themeBackupsDir`).
        public var replaced: URL?
    }

    /// Moves the user theme `id` (if there is one) into the theme backups, as the Studio
    /// does: importing over a theme must not delete the user's edits or pictures.
    static func setAside(_ id: String, paths: Paths) throws -> URL? {
        let fm = FileManager.default
        let dir = paths.userThemesDir.appendingPathComponent(id)
        guard fm.entryExists(dir) else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let backups = paths.themeBackupsDir.appendingPathComponent(id)
        let backup = backups.appendingPathComponent("\(stamp)-\(UUID().uuidString.prefix(4))")
        try fm.createDirectory(at: backups, withIntermediateDirectories: true)
        try fm.moveItem(at: dir, to: backup)
        ThemeDraft.prune(backups, keep: 20)
        return backup
    }

    /// Imports a share code (`ut1-…`), file, folder, or git URL into the user themes folder.
    public static func importTheme(_ source: String, paths: Paths, system: SystemRunner, id: String? = nil) throws -> Result {
        let fm = FileManager.default
        if ShareCode.looksLikeCode(source), !fm.fileExists(atPath: paths.expand(source).path) {
            return try importCode(source, paths: paths, id: id)
        }
        if source.hasPrefix("https://") || source.hasPrefix("git@") || source.hasSuffix(".git") {
            let tmp = fm.temporaryDirectory.appendingPathComponent("utheme-import-\(UUID().uuidString.prefix(8))")
            defer { try? fm.removeItem(at: tmp) }
            let r = system.run(["git", "clone", "--depth", "1", "--quiet", "--", source, tmp.path], timeout: 120)
            guard r.ok else { throw UThemeError.io("git clone failed: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))") }
            return try importFolder(tmp, paths: paths, id: id ?? repoID(source))
        }
        let url = paths.expand(source)
        guard fm.fileExists(atPath: url.path) else { throw UThemeError.notFound("\(source) not found") }
        if fm.isDirectory(url) { return try importFolder(url, paths: paths, id: id ?? url.lastPathComponent) }

        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let ext = url.pathExtension.lowercased()
        let base = url.deletingPathExtension().lastPathComponent
        let parsed: (name: String, colors: [(String, String)])
        switch ext {
        case "itermcolors":
            parsed = (Theme.prettify(base), try iterm(Data(contentsOf: url)))
        case "yaml", "yml":
            parsed = try base16(text, fallbackName: Theme.prettify(base))
        case "toml" where base == "colors":
            parsed = (Theme.prettify(url.deletingLastPathComponent().lastPathComponent),
                      Palette.parseRaw(text).values)
        default:
            if text.contains("palette") && text.contains("=") {
                parsed = (Theme.prettify(base), try ghostty(text))
            } else {
                throw UThemeError.invalid("don't know how to import \(url.lastPathComponent) (supported: base16/base24 .yaml, .itermcolors, Ghostty theme files, Omarchy theme folders or git repos)")
            }
        }
        let themeID = GeneratorSlug.slug(id ?? parsed.name)
        let replaced = try setAside(themeID, paths: paths)
        try write(parsed.colors, name: parsed.name, source: url.path, id: themeID, paths: paths)
        return Result(id: themeID, name: parsed.name, dropped: [], replaced: replaced)
    }

    static func repoID(_ url: String) -> String {
        var name = url.split(separator: "/").last.map(String.init) ?? "imported"
        if name.hasSuffix(".git") { name = String(name.dropLast(4)) }
        if name.hasPrefix("omarchy-") { name = String(name.dropFirst(8)) }
        if name.hasSuffix("-theme") { name = String(name.dropLast(6)) }
        return GeneratorSlug.slug(name)
    }

    static func write(_ colors: [(String, String)], name: String, source: String, id: String, paths: Paths) throws {
        let dir = paths.userThemesDir.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var text = "# Imported by utheme from \(source)\n"
        for (k, v) in colors { text += "\(k) = \"\(v)\"\n" }
        try atomicWrite(text, to: dir.appendingPathComponent("colors.toml"))
        try atomicWrite("name = \(TOML.quote(name))\nsource = \(TOML.quote(source))\n", to: dir.appendingPathComponent("utheme.toml"))
    }

    // MARK: share codes

    /// Imports a share code as an Omarchy-format folder, `~/.config/utheme/themes/<slug>`:
    /// `colors.toml`, `utheme.toml` (name, `source = "share code"`) and, for a light
    /// theme, `light.mode`. The slug comes from `id` or the theme's name, with `-2`, `-3`…
    /// added if a theme folder or a built-in already has it. Nothing is ever overwritten,
    /// and nothing outside the user themes folder is written.
    ///
    /// If a theme with the same name, mode and colours already exists (in the user themes
    /// folder or in `existing`, e.g. the engine's library), nothing is written and the
    /// result names that theme with `existed = true`.
    public static func importCode(_ code: String, paths: Paths, existing: [Theme] = [], id: String? = nil) throws -> Result {
        let shared = try ShareCode.decode(code)
        let fm = FileManager.default
        let canonical = ShareCode.encode(name: shared.name, isLight: shared.isLight, palette: shared.palette)

        let dir = paths.userThemesDir
        let names = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        let userThemes = names.compactMap { try? Theme.load(from: dir.appendingPathComponent($0), origin: .user) }
        if let same = (userThemes + existing).first(where: { ShareCode.encode($0) == canonical }) {
            return Result(id: same.id, name: same.name, dropped: [], existed: true)
        }

        var taken = Set(names).union(existing.map(\.id))
        if let builtin = Resources.themesDir {
            taken.formUnion((try? fm.contentsOfDirectory(atPath: builtin.path)) ?? [])
        }
        let base = GeneratorSlug.slug(id ?? shared.name)
        var themeID = base
        var n = 2
        while taken.contains(themeID) || fm.entryExists(dir.appendingPathComponent(themeID)) {
            themeID = "\(base)-\(n)"
            n += 1
        }

        let staging = dir.appendingPathComponent(".import-\(themeID)-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        var colors = "# Imported by utheme from a share code\n"
        for (k, v) in shared.colorsTomlEntries { colors += "\(k) = \"\(v)\"\n" }
        try atomicWrite(colors, to: staging.appendingPathComponent("colors.toml"))
        try atomicWrite("name = \(TOML.quote(shared.name))\nsource = \"share code\"\n",
                        to: staging.appendingPathComponent("utheme.toml"))
        if shared.isLight { try atomicWrite("", to: staging.appendingPathComponent("light.mode")) }
        // Validate before it becomes visible.
        _ = try Theme.load(from: staging, origin: .user)
        try fm.moveItem(at: staging, to: dir.appendingPathComponent(themeID))
        return Result(id: themeID, name: shared.name, dropped: [])
    }

    // MARK: Omarchy folders (and git repos)

    /// Files an imported theme may ship. Anything that can run code (Lua,
    /// scripts, terminal configs naming a program, CSS with remote imports) is
    /// dropped, following Omarchy's own rule for git-installed themes.
    static func allowed(_ rel: String) -> Bool {
        let name = (rel as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension.lowercased()
        if rel.hasPrefix("backgrounds/") { return ["png", "jpg", "jpeg", "heic", "webp"].contains(ext) }
        if rel.contains("/") { return false }
        if ["colors.toml", "utheme.toml", "light.mode", "vscode.json", "btop.theme", "preview.png"].contains(name) { return true }
        return false
    }

    public static func importFolder(_ src: URL, paths: Paths, id: String) throws -> Result {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.appendingPathComponent("colors.toml").path) else {
            throw UThemeError.invalid("\(src.lastPathComponent) has no colors.toml, so it isn't an Omarchy-format theme")
        }
        let themeID = GeneratorSlug.slug(id)
        let dest = paths.userThemesDir.appendingPathComponent(themeID)
        let staging = paths.userThemesDir.appendingPathComponent(".import-\(themeID)")
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var dropped: [String] = []
        // The path enumerator yields paths relative to `src`. (The URL one returns resolved
        // paths on macOS, /private/var/… for /var/…, so prefix-stripping breaks there.)
        let e = fm.enumerator(atPath: src.path)
        while let rel = e?.nextObject() as? String {
            let item = src.appendingPathComponent(rel)
            if rel.hasPrefix(".git") { e?.skipDescendants(); continue }
            let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { dropped.append(rel); continue }
            guard values?.isRegularFile == true else { continue }
            if allowed(rel) {
                let to = staging.appendingPathComponent(rel)
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: item, to: to)
            } else {
                dropped.append(rel)
            }
        }
        // Validate before replacing anything.
        let theme = try Theme.load(from: staging, origin: .user)
        let replaced = try setAside(themeID, paths: paths)
        do { try fm.moveItem(at: staging, to: dest) } catch {
            if let replaced { try? fm.moveItem(at: replaced, to: dest) }
            throw error
        }
        return Result(id: themeID, name: theme.meta.name ?? Theme.prettify(themeID), dropped: dropped.sorted(), replaced: replaced)
    }

    // MARK: base16 / base24

    public static func base16(_ yaml: String, fallbackName: String) throws -> (name: String, colors: [(String, String)]) {
        var v: [String: String] = [:]
        var name: String?
        var variant: String?
        for line in splitLines(yaml) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let colon = t.firstIndex(of: ":") else { continue }
            let key = t[..<colon].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            var val = t[t.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if let hash = val.range(of: " #") { val = String(val[..<hash.lowerBound]) }
            val = val.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            switch key.lowercased() {
            case "scheme", "name": if name == nil, !val.isEmpty { name = val }
            case "variant": variant = val
            default:
                if key.lowercased().hasPrefix("base"), key.count == 6, let c = RGB(hex: val) { v[key.lowercased()] = c.hex }
            }
        }
        guard v["base00"] != nil, v["base05"] != nil, v["base08"] != nil else {
            throw UThemeError.invalid("not a base16 scheme (needs base00…base0F)")
        }
        var out: [(String, String)] = []
        if let variant, variant == "light" || variant == "dark" { out.append(("mode", variant)) }
        let map: [(String, String)] = [
            ("background", "base00"), ("lighter_background", "base01"), ("selection", "base02"), ("muted", "base03"),
            ("dark_foreground", "base04"), ("foreground", "base05"), ("light_foreground", "base06"),
            ("bright_foreground", "base07"), ("red", "base08"), ("orange", "base09"), ("yellow", "base0a"),
            ("green", "base0b"), ("cyan", "base0c"), ("blue", "base0d"), ("magenta", "base0e"), ("brown", "base0f"),
            ("accent", "base0d"),
            // base24
            ("dark_background", "base10"), ("darker_background", "base11"), ("bright_red", "base12"),
            ("bright_yellow", "base13"), ("bright_green", "base14"), ("bright_cyan", "base15"),
            ("bright_blue", "base16"), ("bright_magenta", "base17"),
        ]
        for (k, b) in map { if let c = v[b] { out.append((k, c)) } }
        return (name ?? fallbackName, out)
    }

    // MARK: iTerm2

    public static func iterm(_ data: Data) throws -> [(String, String)] {
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw UThemeError.invalid("not an .itermcolors file")
        }
        func color(_ key: String) -> String? {
            guard let d = plist[key] as? [String: Any] else { return nil }
            func comp(_ n: String) -> Double { (d["\(n) Component"] as? Double) ?? (d["\(n) Component"] as? NSNumber)?.doubleValue ?? 0 }
            return RGB(unit: comp("Red"), comp("Green"), comp("Blue")).hex
        }
        return ansiMap({ color("Ansi \($0) Color") }, background: color("Background Color"),
                       foreground: color("Foreground Color"), selection: color("Selection Color"),
                       cursor: color("Cursor Color"))
    }

    // MARK: Ghostty

    public static func ghostty(_ text: String) throws -> [(String, String)] {
        var pal: [Int: String] = [:]
        var kv: [String: String] = [:]
        for line in splitLines(text) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { continue }
            let key = t[..<eq].trimmingCharacters(in: .whitespaces)
            let val = t[t.index(after: eq)...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if key == "palette", let e2 = val.firstIndex(of: "=") {
                if let n = Int(val[..<e2].trimmingCharacters(in: .whitespaces)),
                   let c = RGB(hex: String(val[val.index(after: e2)...]).trimmingCharacters(in: .whitespaces)) { pal[n] = c.hex }
            } else if let c = RGB(hex: val) {
                kv[key] = c.hex
            }
        }
        guard pal.count >= 8 || kv["background"] != nil else { throw UThemeError.invalid("no colours found") }
        return ansiMap({ pal[$0] }, background: kv["background"], foreground: kv["foreground"],
                       selection: kv["selection-background"], cursor: kv["cursor-color"])
    }

    static func ansiMap(_ ansi: (Int) -> String?, background: String?, foreground: String?,
                        selection: String?, cursor: String?) -> [(String, String)] {
        var out: [(String, String)] = []
        if let b = background ?? ansi(0) { out.append(("background", b)) }
        if let f = foreground ?? ansi(7) { out.append(("foreground", f)) }
        let names = ["red", "green", "yellow", "blue", "magenta", "cyan"]
        for (i, n) in names.enumerated() {
            if let c = ansi(i + 1) { out.append((n, c)) }
            if let c = ansi(i + 9) { out.append(("bright_\(n)", c)) }
        }
        if let c = ansi(8) { out.append(("muted", c)) }
        if let c = ansi(15) ?? cursor { out.append(("bright_foreground", c)) }
        if let s = selection { out.append(("selection", s)) }
        if let b = ansi(4) { out.append(("accent", b)) }
        return out
    }
}

enum GeneratorSlug {
    static func slug(_ s: String) -> String { ThemeGenerator.slug(s) }
}
