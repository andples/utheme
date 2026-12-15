import Foundation

/// A theme being edited in the Studio (docs/STUDIO.md): the *raw* `colors.toml` values,
/// which of them are locked, the `utheme.toml` metadata, backgrounds and the theme's
/// other files (per-app overrides like `ghostty.conf`, Omarchy's `vscode.json`, ...).
///
/// The Studio only ever edits raw values. A key with no line in `colors.toml` is
/// *derived*: `Palette.resolve` fills it the Omarchy way, so `palette` is always
/// byte-identical to what Omarchy would resolve from the written file.
public struct ThemeDraft: Sendable, Equatable, Identifiable {
    /// One `key = "value"` line of colors.toml.
    public struct Entry: Sendable, Equatable, Hashable, Codable {
        public var key: String
        public var value: String
        public init(_ key: String, _ value: String) { self.key = key; self.value = value }
    }

    /// Omarchy's colors.toml layout: these groups, in this order, a blank line between
    /// groups. Keys outside the groups go in their own group after `foreground…` (where
    /// Omarchy's themes keep `hyprland_*` / `active_border_color`), and explicit
    /// `color0–15` overrides go last, in number order.
    public static let keyGroups: [[String]] = [
        ["mode"],
        ["accent", "selection", "muted"],
        ["background", "dark_background", "darker_background", "lighter_background"],
        ["foreground", "dark_foreground", "light_foreground", "bright_foreground"],
        ["red", "yellow", "orange", "green", "cyan", "blue", "magenta", "brown"],
        ["bright_red", "bright_yellow", "bright_green", "bright_cyan", "bright_blue", "bright_magenta"],
    ]
    /// Where the group of other keys sits in `keyGroups` (before the ANSI group).
    static let extrasGroupIndex = 4

    /// Every key the Studio lists, in Omarchy order: the groups above, then `color0–15`.
    public static let standardKeys: [String] = keyGroups.flatMap { $0 } + (0..<16).map { "color\($0)" }

    /// The draft's own id: the name of its scratch folder (`Paths.studioDraftDir`).
    public var id: String
    /// The theme it was opened from, if any.
    public var themeID: String?
    /// Where that theme came from. Built-ins (and themes in extra `theme_dirs`) save as a
    /// copy; themes in `~/.config/utheme/themes` save in place.
    public var origin: ThemeOrigin?
    /// The folder it was loaded from.
    public var sourceDirectory: URL?

    /// Raw colors.toml values, always in Omarchy key order. Edit with `set` / subscript.
    public private(set) var colors: [Entry]
    /// Keys `ThemeGenerator.regenerate` leaves alone.
    public var locked: Set<String>
    /// Non-core keys the Studio computes from the core ones (`AutoKeys`, Simple mode).
    /// Kept in utheme.toml as `[studio] auto = [...]` so reopening keeps it.
    public var autoKeys: Set<String>
    public var meta: ThemeMeta
    /// Background images (copied, or hard-linked, into `backgrounds/` on write).
    public var backgrounds: [URL]
    /// Every other top-level file of the theme folder, by name: per-app overrides
    /// (`ghostty.conf`, `btop.theme`, `neovim.lua`), `vscode.json`, `light.mode`, `preview.png`.
    public var files: [String: Data]

    /// Comment lines at the top of colors.toml, kept on write.
    var header: [String]
    /// utheme.toml as loaded, so unchanged metadata is written back byte for byte and
    /// changes are narrow line edits (comments and unknown tables like `[maker]` survive).
    var metaSource: String?
    var originalMeta: ThemeMeta
    /// `autoKeys` as loaded (utheme.toml is only edited when it changes).
    var originalAuto: Set<String>
    /// Subfolders other than `backgrounds/`, carried over verbatim.
    var folders: [URL]

    // MARK: - making drafts

    public static func newID() -> String {
        "draft-" + UUID().uuidString.prefix(8).lowercased()
    }

    /// A draft from raw values (any order; written in Omarchy order).
    public init(id: String = ThemeDraft.newID(), colors: [(String, String)] = [], meta: ThemeMeta = ThemeMeta()) {
        self.id = id
        self.colors = []
        self.locked = []
        self.autoKeys = []
        self.originalAuto = []
        self.meta = meta
        self.backgrounds = []
        self.files = [:]
        self.header = []
        self.metaSource = nil
        self.originalMeta = ThemeMeta()
        self.folders = []
        for (k, v) in colors { set(k, v) }
    }

    /// A new draft from a maker recipe (what "Open in Studio" carries over).
    public init(recipe: ThemeRecipe, id: String = ThemeDraft.newID()) {
        self.init(id: id, colors: ThemeGenerator.colors(recipe))
        let source = ThemeGenerator.files(recipe, id: ThemeGenerator.slug(recipe.name)).meta
        metaSource = source
        originalMeta = (try? TOML.parse(source)).map(Theme.parseMeta) ?? ThemeMeta()
        meta = originalMeta
        // A new theme: every non-core key starts auto (Simple mode; the maker's utheme.toml
        // says so too).
        originalAuto = Self.parseAuto(source)
        autoKeys = Set(AutoKeys.autoable)
        recomputeAuto()
    }

    /// Opens a theme for editing. Nothing is written until `write(to:)` / `save(paths:)`.
    public init(theme: Theme, id: String = ThemeDraft.newID()) throws {
        try self.init(directory: theme.directory, origin: theme.origin, id: id)
        themeID = theme.id
    }

    /// Loads a theme folder (a library theme, an import, or a Studio scratch folder).
    public init(directory dir: URL, origin: ThemeOrigin = .user, id: String = ThemeDraft.newID()) throws {
        let fm = FileManager.default
        guard let text = try? String(contentsOf: dir.appendingPathComponent("colors.toml"), encoding: .utf8) else {
            throw UThemeError.notFound("\(dir.lastPathComponent): no colors.toml")
        }
        self.init(id: id)
        themeID = dir.lastPathComponent
        self.origin = origin
        sourceDirectory = dir
        for line in splitLines(text) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("#") || t.isEmpty else { break }
            if t.hasPrefix("#") { header.append(line) }
        }
        for (k, v) in Palette.parseRaw(text).values { set(k, v) }

        metaSource = try? String(contentsOf: dir.appendingPathComponent("utheme.toml"), encoding: .utf8)
        // As the library reads it (vscode.json counts as [native] vscode), so edits are
        // measured against what the picker shows.
        originalMeta = try Theme.load(from: dir, origin: origin).meta
        meta = originalMeta
        originalAuto = Self.parseAuto(metaSource)
        // A colour edited by hand in the file isn't what the core keys make it any more.
        let computed = originalAuto.isEmpty ? [:] : AutoKeys.compute(palette)
        autoKeys = originalAuto.filter { k in
            guard let own = self[k], let want = computed[k] else { return true }
            return RGB(hex: own) == RGB(hex: want)
        }

        let bgDir = dir.appendingPathComponent("backgrounds")
        if let items = try? fm.contentsOfDirectory(atPath: bgDir.path) {
            backgrounds = items.filter { Self.imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
                .sorted().map { bgDir.appendingPathComponent($0) }
        }
        for name in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
        where !name.hasPrefix(".") && !Self.ownFiles.contains(name) {
            let u = dir.appendingPathComponent(name)
            if fm.isDirectory(u) {
                if name != "backgrounds" { folders.append(u) }
            } else if let d = try? Data(contentsOf: u) {
                files[name] = d
            }
        }
    }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tiff", "bmp", "gif"]
    /// Files the draft writes itself from its fields.
    static let ownFiles: Set<String> = ["colors.toml", "utheme.toml"]

    // MARK: - raw values

    /// The raw value of `key`, or nil when it's derived (no line in colors.toml).
    public subscript(_ key: String) -> String? {
        get { colors.first { $0.key == key }?.value }
        set { set(key, newValue) }
    }

    /// Sets a raw value; nil removes the line, so the key is derived again.
    /// Returns false (and changes nothing) for a key or value Omarchy would skip.
    @discardableResult
    public mutating func set(_ key: String, _ value: String?) -> Bool {
        guard let value else {
            colors.removeAll { $0.key == key }
            return true
        }
        guard Self.isValidKey(key), Self.isValidValue(value) else { return false }
        if let i = colors.firstIndex(where: { $0.key == key }) {
            colors[i].value = value
        } else {
            colors.append(Entry(key, value))
            colors = Self.ordered(colors)
        }
        return true
    }

    public func isDerived(_ key: String) -> Bool { self[key] == nil }
    public func isLocked(_ key: String) -> Bool { locked.contains(key) }

    /// The raw values as a map, for `Palette.resolve(raw:)`.
    public var raw: [String: String] {
        var out: [String: String] = [:]
        for e in colors { out[e.key] = e.value }
        return out
    }

    /// The resolved palette: exactly what Omarchy would resolve from `colorsToml`.
    public var palette: Palette { Palette.resolve(raw: raw, lightModeFile: lightModeFile) }

    /// Readability issues, each tied to its key(s), with a fix where there is one.
    public var issues: [ThemeCheck.Issue] { ThemeCheck.issues(palette) }

    /// Applies a check's suggested fix.
    public mutating func apply(_ fix: ThemeCheck.Fix) {
        for k in fix.values.keys.sorted() { set(k, fix.values[k]) }
    }

    public var name: String { meta.name ?? themeID.map(Theme.prettify) ?? "Untitled" }
    public var isLight: Bool { palette.isLight }

    /// Omarchy's `light.mode` marker file.
    public var lightModeFile: Bool {
        get { files["light.mode"] != nil }
        set { files["light.mode"] = newValue ? (files["light.mode"] ?? Data()) : nil }
    }

    /// Resolved keys whose value comes from `key` (directly or through a chain), found by
    /// changing `key` and seeing what `Palette.resolve` changes. `red` → `color1`,
    /// `bright_red`, `color9`, ...; a key nothing derives from gives an empty set.
    public func dependents(of key: String) -> Set<String> {
        let base = palette.values
        var probe = raw
        let current = base[key] ?? ""
        probe[key] = current == "#010203" ? "#030201" : "#010203"
        let changed = Palette.resolve(raw: probe, lightModeFile: lightModeFile).values
        var out = Set<String>()
        for (k, v) in changed where k != key && base[k] != v { out.insert(k) }
        // A colour that drives the mode guess isn't a colour dependency.
        out.subtract(["mode", "theme_type"])
        return out
    }

    // MARK: - ANSI 16 overrides (owner's answer Q2: written only when changed)

    /// `color0` … `color15`. Omarchy derives them from the named colours; a line in
    /// colors.toml overrides that.
    public static let ansiKeys: [String] = (0..<16).map { "color\($0)" }

    /// What `key` resolves to with no line of its own in colors.toml (the Omarchy rule).
    public func derivedValue(of key: String) -> String? {
        var r = raw
        r[key] = nil
        let v = Palette.resolve(raw: r, lightModeFile: lightModeFile).values[key]
        return v?.isEmpty == false ? v : nil
    }

    /// An ANSI 16 colour with its own line in colors.toml (shown as "overridden").
    public func isOverridden(_ key: String) -> Bool {
        Self.ansiKeys.contains(key) && self[key] != nil
    }

    /// The ANSI 16 keys that are overridden, in number order.
    public var overriddenANSI: [String] { Self.ansiKeys.filter(isOverridden) }

    /// Sets a colour the way the Studio's editor does. Named keys get a line as usual.
    /// `color0–15` get a line only when the value differs from what Omarchy would derive;
    /// setting one back to its derived value removes the line, so colors.toml keeps the
    /// ANSI 16 only where the user really changed them.
    @discardableResult
    public mutating func setColor(_ key: String, _ value: String) -> Bool {
        if Self.ansiKeys.contains(key), let derived = derivedValue(of: key),
           let a = RGB(hex: derived), let b = RGB(hex: value), a == b {
            return set(key, nil)
        }
        return set(key, value)
    }

    /// Back to the derived value: removes the key's line (any key; for `color0–15` this
    /// is "reset to derived").
    public mutating func resetToDerived(_ key: String) { set(key, nil) }

    // MARK: - validation (Omarchy's parse rules: anything else would be skipped)

    static let keyChars = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
    static let valueChars = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#(),._+/% -")

    public static func isValidKey(_ k: String) -> Bool {
        !k.isEmpty && !k.hasPrefix("#") && k.allSatisfy { keyChars.contains($0) }
    }

    public static func isValidValue(_ v: String) -> Bool { v.allSatisfy { valueChars.contains($0) } }

    // MARK: - writing

    /// Sorts entries into Omarchy order (see `keyGroups`). Stable for unknown keys.
    static func ordered(_ entries: [Entry]) -> [Entry] {
        groups(entries).flatMap { $0 }
    }

    static func groups(_ entries: [Entry]) -> [[Entry]] {
        let byKey = Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { _, b in b })
        let known = Set(keyGroups.flatMap { $0 })
        let ansi = (0..<16).map { "color\($0)" }
        var out: [[Entry]] = keyGroups.map { g in g.compactMap { byKey[$0] } }
        let extras = entries.filter { !known.contains($0.key) && !ansi.contains($0.key) }
        out.insert(extras, at: extrasGroupIndex)
        out.append(ansi.compactMap { byKey[$0] })
        return out.filter { !$0.isEmpty }
    }

    /// colors.toml as it will be written: header comments, then the Omarchy groups.
    public var colorsToml: String {
        var blocks: [String] = []
        if !header.isEmpty { blocks.append(header.joined(separator: "\n")) }
        for g in Self.groups(colors) {
            blocks.append(g.map { "\($0.key) = \"\($0.value)\"" }.joined(separator: "\n"))
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// utheme.toml as it will be written (nil: none). Unchanged metadata is the loaded file
    /// byte for byte; changes edit only the lines of the fields that changed.
    public var uthemeToml: String? {
        let autoSame = autoKeys == originalAuto
        if meta == originalMeta, autoSame, let metaSource { return metaSource }
        if metaSource == nil && meta == ThemeMeta() && autoKeys.isEmpty { return nil }
        var t = MetaWriter.edit(metaSource ?? "", from: originalMeta, to: meta)
        if !autoSame {
            let keys = AutoKeys.autoable.filter(autoKeys.contains)
            t = MetaWriter.replaceTable(t, "studio", keys.isEmpty ? [] : ["auto = [" + keys.map(TOML.quote).joined(separator: ", ") + "]"])
        }
        return t
    }

    /// `[studio] auto` from utheme.toml text (autoable keys only).
    static func parseAuto(_ text: String?) -> Set<String> {
        guard let text, let t = try? TOML.parse(text), let list = t["studio"]?["auto"]?.stringArray else { return [] }
        return Set(list).intersection(AutoKeys.autoable)
    }

    /// Writes the draft as a theme folder at `dir`. The folder is built beside `dir` and
    /// swapped in, so a failed write leaves the old folder as it was. If `dir` exists, the
    /// old folder is moved to `backup` (or deleted when `backup` is nil).
    public func write(to dir: URL, backup: URL? = nil) throws {
        let fm = FileManager.default
        let parent = dir.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let tmp = parent.appendingPathComponent(".\(dir.lastPathComponent).studio-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        do {
            try Data(colorsToml.utf8).write(to: tmp.appendingPathComponent("colors.toml"))
            let names = backgroundFileNames
            var meta = self
            // `[macos] wallpaper` follows its picture when the picture is renamed for order.
            if let w = meta.meta.wallpaper, let i = backgrounds.firstIndex(where: { "backgrounds/" + $0.lastPathComponent == w }) {
                meta.meta.wallpaper = "backgrounds/" + names[i]
            }
            if let m = meta.uthemeToml { try Data(m.utf8).write(to: tmp.appendingPathComponent("utheme.toml")) }
            for (name, data) in files where !Self.ownFiles.contains(name) {
                guard Self.isSafeFileName(name) else { throw UThemeError.invalid("bad file name \(name)") }
                try data.write(to: tmp.appendingPathComponent(name))
            }
            if !backgrounds.isEmpty {
                let bg = tmp.appendingPathComponent("backgrounds")
                try fm.createDirectory(at: bg, withIntermediateDirectories: true)
                for (src, name) in zip(backgrounds, names) {
                    let dest = bg.appendingPathComponent(name)
                    if (try? fm.linkItem(at: src, to: dest)) == nil { try fm.copyItem(at: src, to: dest) }
                }
            }
            for f in folders where f.lastPathComponent != "backgrounds" {
                try fm.copyItem(at: f, to: tmp.appendingPathComponent(f.lastPathComponent))
            }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }

        if fm.entryExists(dir) {
            let aside = backup ?? parent.appendingPathComponent(".\(dir.lastPathComponent).old-\(UUID().uuidString.prefix(8))")
            try fm.createDirectory(at: aside.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: dir, to: aside)
            do { try fm.moveItem(at: tmp, to: dir) } catch {
                try? fm.moveItem(at: aside, to: dir)
                try? fm.removeItem(at: tmp)
                throw error
            }
            if backup == nil { try? fm.removeItem(at: aside) }
        } else {
            try fm.moveItem(at: tmp, to: dir)
        }
    }

    /// The file names `write` gives the backgrounds, in `backgrounds` order. Names stay as
    /// they are (a clash gets `-2`); when the list isn't in name order (the Studio reordered
    /// it), each gets a `01-` prefix, because the folder's order is name order: that's how
    /// it loads again and how Omarchy cycles through it.
    public var backgroundFileNames: [String] {
        var used = Set<String>()
        var names: [String] = []
        for src in backgrounds {
            var name = src.lastPathComponent
            var n = 2
            while used.contains(name) {
                name = "\((src.lastPathComponent as NSString).deletingPathExtension)-\(n).\(src.pathExtension)"
                n += 1
            }
            used.insert(name)
            names.append(name)
        }
        guard names != names.sorted() else { return names }
        let width = max(2, String(names.count).count)
        return names.enumerated().map { i, name in
            let number = String(i + 1)
            return String(repeating: "0", count: width - number.count) + number + "-" + Self.strippingOrderPrefix(name)
        }
    }

    /// `03-harbour.jpg` → `harbour.jpg` (a prefix `backgroundFileNames` added before).
    static func strippingOrderPrefix(_ name: String) -> String {
        let digits = name.prefix { $0.isNumber }
        guard digits.count >= 2, name.dropFirst(digits.count).first == "-", name.count > digits.count + 1 else { return name }
        return String(name.dropFirst(digits.count + 1))
    }

    static func isSafeFileName(_ s: String) -> Bool {
        !s.isEmpty && !s.contains("/") && s != "." && s != ".." && !s.hasPrefix(".")
    }
}

/// Narrow edits to utheme.toml: only the lines of fields that changed.
enum MetaWriter {
    static func edit(_ text: String, from old: ThemeMeta, to new: ThemeMeta) -> String {
        var t = text
        func str(_ key: String, _ a: String?, _ b: String?) {
            guard a != b else { return }
            if let b { t = KeyLineEdit.set(t, key: key, rawValue: TOML.quote(b)) } else { t = KeyLineEdit.remove(t, key: key) }
        }
        str("name", old.name, new.name)
        str("family", old.family, new.family)
        str("variant_of", old.variantOf, new.variantOf)
        str("author", old.author, new.author)
        str("license", old.license, new.license)
        str("source", old.source, new.source)
        str("collection", old.collection, new.collection)
        if old.tags != new.tags {
            t = new.tags.isEmpty ? KeyLineEdit.remove(t, key: "tags")
                : KeyLineEdit.set(t, key: "tags", rawValue: "[" + new.tags.map(TOML.quote).joined(separator: ", ") + "]")
        }
        if (old.appearance, old.accent, old.wallpaper) != (new.appearance, new.accent, new.wallpaper) {
            var lines: [String] = []
            if let v = new.appearance { lines.append("appearance = \(TOML.quote(v))") }
            if let v = new.accent { lines.append("accent = \(TOML.quote(v))") }
            if let v = new.wallpaper { lines.append("wallpaper = \(TOML.quote(v))") }
            t = replaceTable(t, "macos", lines)
        }
        if old.native != new.native {
            let lines = new.native.keys.sorted().map { k in
                k.split(separator: ".").map { bareKey(String($0)) }.joined(separator: ".") + " = " + TOML.quote(new.native[k]!)
            }
            t = replaceTable(t, "native", lines)
        }
        return t
    }

    static func bareKey(_ s: String) -> String {
        let ok = !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        return ok ? s : TOML.quote(s)
    }

    /// Replaces `[name]` (and its `[name.*]` sub-tables) with `lines`, appended at the end.
    static func replaceTable(_ text: String, _ name: String, _ lines: [String]) -> String {
        var ls = MarkerBlock.lines(text)
        func header(_ l: String) -> String? {
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("["), !t.hasPrefix("[["), let end = t.firstIndex(of: "]") else { return nil }
            return t[t.index(after: t.startIndex)..<end].trimmingCharacters(in: .whitespaces)
        }
        func blank(_ l: String) -> Bool { l.trimmingCharacters(in: .whitespaces).isEmpty }
        var at: Int?
        var i = 0
        while i < ls.count {
            if let h = header(ls[i]), h == name || h.hasPrefix(name + ".") {
                var j = i + 1
                while j < ls.count, header(ls[j]) == nil { j += 1 }
                // Leave the next table's leading comments (and the blank line before them).
                var end = j
                if j < ls.count {
                    while end > i + 1, ls[end - 1].trimmingCharacters(in: .whitespaces).hasPrefix("#") { end -= 1 }
                    while end > i + 1, blank(ls[end - 1]) { end -= 1 }
                }
                ls.removeSubrange(i..<end)
                if at == nil { at = i }
            } else {
                i += 1
            }
        }
        guard !lines.isEmpty else {
            while let last = ls.last, blank(last) { ls.removeLast() }
            return ls.isEmpty ? "" : ls.joined(separator: "\n") + "\n"
        }
        let table = ["[\(name)]"] + lines
        if let at {
            // Where the old table was, so a comment above it stays its heading.
            ls.insert(contentsOf: table, at: at)
        } else {
            while let last = ls.last, blank(last) { ls.removeLast() }
            if !ls.isEmpty { ls.append("") }
            ls += table
        }
        return ls.joined(separator: "\n") + "\n"
    }
}
