import Foundation

/// One wallpaper a theme can use (docs/WALLPAPERS.md).
public struct WallpaperEntry: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        /// In the theme's own `backgrounds/` folder.
        case theme
        /// Linked by the user: `~/.config/utheme/wallpapers/<theme-id>/` (a picture, or a
        /// generated gradient variant saved there).
        case linked
        /// The automatic gradient from the palette, for a theme without its own pictures.
        case generated
    }

    /// Stable within a theme: "theme/<file>", "linked/<file>" or "generated". Stored in
    /// config's `[chosen_wallpapers]`.
    public var id: String
    public var kind: Kind
    /// The picture; nil for `.generated` (made on demand, `ThemeWallpapers.file`).
    public var url: URL?

    public var name: String {
        switch kind {
        case .generated: return "Generated"
        default:
            let file = url?.lastPathComponent ?? id
            // A saved gradient variant: "generated-diagonal-1a2b3c.png" → "Diagonal gradient".
            let parts = file.split(separator: "-")
            if parts.count == 3, parts[0] == "generated", let s = WallpaperGenerator.Style(rawValue: String(parts[1])) {
                return "\(s.title) gradient"
            }
            return file
        }
    }
}

/// A theme's wallpapers: its own backgrounds, the pictures linked to it, and (when it has
/// no pictures of its own and generated wallpapers are on) a gradient from its palette.
/// One is chosen per theme (`Config.chosenWallpapers`); the wallpaper integration sets that
/// one on every switch.
public enum ThemeWallpapers {
    /// The integration that sets the desktop picture.
    public static let adapterID = "macos-wallpaper"
    /// In `[chosen_wallpapers]`: none, for a theme that names a wallpaper of its own.
    static let noneID = "none"
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tiff", "bmp", "gif"]

    public static func linkedDir(_ themeID: String, paths: Paths) -> URL {
        paths.themeWallpapersDir.appendingPathComponent(themeID, isDirectory: true)
    }

    public static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    /// In order: own backgrounds (by file name), linked pictures (by file name), then the
    /// generated gradient when the theme has no backgrounds of its own.
    public static func list(for theme: Theme, paths: Paths, config: Config) -> [WallpaperEntry] {
        var out = theme.backgrounds.map { WallpaperEntry(id: "theme/\($0.lastPathComponent)", kind: .theme, url: $0) }
        let dir = linkedDir(theme.id, paths: paths)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for n in names.sorted() where !n.hasPrefix(".") && isImage(URL(fileURLWithPath: n)) {
            out.append(WallpaperEntry(id: "linked/\(n)", kind: .linked, url: dir.appendingPathComponent(n)))
        }
        if theme.backgrounds.isEmpty && config.generatedWallpaper {
            out.append(WallpaperEntry(id: "generated", kind: .generated, url: nil))
        }
        return out
    }

    /// The chosen entry: the one the person picked for this theme, else the one the theme's
    /// own utheme.toml names (`[macos] wallpaper`, which the Studio's ★ writes: someone
    /// chose it on purpose). Nil means none: switching to the theme leaves the desktop
    /// picture alone. Built-in and imported themes don't name one, so they default to none.
    public static func chosen(for theme: Theme, paths: Paths, config: Config) -> WallpaperEntry? {
        let all = list(for: theme, paths: paths, config: config)
        if let id = config.chosenWallpapers[theme.id] {
            if id == noneID { return nil }
            // A picked file that's gone (the Studio renames pictures for order): as if unpicked.
            if let e = all.first(where: { $0.id == id }) { return e }
        }
        if theme.meta.wallpaper != nil, let p = theme.preferredBackground { return all.first { $0.url == p } }
        return nil
    }

    /// Finds an entry by id ("linked/sea.jpg"), file name ("sea.jpg"), name, or 1-based index.
    public static func find(_ name: String, in list: [WallpaperEntry]) -> WallpaperEntry? {
        if let e = list.first(where: { $0.id == name }) { return e }
        if let e = list.first(where: { $0.url?.lastPathComponent == name }) { return e }
        if let e = list.first(where: { $0.name.lowercased() == name.lowercased() }) { return e }
        if let i = Int(name), i >= 1, i <= list.count { return list[i - 1] }
        return nil
    }

    /// The file to show for `entry`; a generated one is written to utheme's data folder first.
    public static func file(for entry: WallpaperEntry, theme: Theme, paths: Paths) throws -> URL {
        if let u = entry.url { return u }
        return try WallpaperGenerator.file(for: theme, in: paths.wallpapersDir)
    }
}

extension Engine {
    /// The wallpapers of `themeID` (default: the current theme).
    public func wallpapers(for themeID: String? = nil) throws -> (theme: Theme, list: [WallpaperEntry], chosen: WallpaperEntry?) {
        let t = try wallpaperTheme(themeID)
        return (t, ThemeWallpapers.list(for: t, paths: paths, config: config),
                ThemeWallpapers.chosen(for: t, paths: paths, config: config))
    }

    func wallpaperTheme(_ id: String?) throws -> Theme {
        guard let id = id ?? state.current else { throw UThemeError.notFound("no theme is applied; name one with --theme") }
        guard let t = library.theme(id) else { throw UThemeError.notFound("no theme named “\(id)”") }
        return t
    }

    /// Links a picture to a theme (default: the current one) and chooses it. The file is
    /// hard-linked into `~/.config/utheme/wallpapers/<theme-id>/` (copied across volumes);
    /// the original is never moved or changed. A picture already linked under that name with
    /// the same contents is reused. Re-applies the wallpaper if the theme is applied.
    @discardableResult
    public func linkWallpaper(_ file: URL, to themeID: String? = nil) throws -> WallpaperEntry {
        let t = try wallpaperTheme(themeID)
        let fm = FileManager.default
        guard ThemeWallpapers.isImage(file) else {
            throw UThemeError.invalid("\(file.lastPathComponent) isn't a picture utheme can use (png, jpg, heic, webp, tiff, bmp, gif)")
        }
        guard fm.fileExists(atPath: file.path), !fm.isDirectory(file) else { throw UThemeError.notFound("no file at \(file.path)") }
        let dir = ThemeWallpapers.linkedDir(t.id, paths: paths)
        let entry: WallpaperEntry = try withLock {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = file.pathExtension.lowercased()
            let base = file.deletingPathExtension().lastPathComponent
            var dest = dir.appendingPathComponent("\(base).\(ext)")
            var n = 2
            while fm.entryExists(dest) {
                if Self.sameSize(dest, file), fm.contentsEqual(atPath: dest.path, andPath: file.path) { break }
                dest = dir.appendingPathComponent("\(base) \(n).\(ext)")
                n += 1
            }
            if !fm.entryExists(dest) {
                // A hard link is instant and costs no space; copy across volumes.
                if (try? fm.linkItem(at: file, to: dest)) == nil { try fm.copyItem(at: file, to: dest) }
            }
            return WallpaperEntry(id: "linked/\(dest.lastPathComponent)", kind: .linked, url: dest)
        }
        try choose(entry, for: t)
        return entry
    }

    static func sameSize(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        let sa = (try? fm.attributesOfItem(atPath: a.path)[.size] as? NSNumber)?.intValue
        let sb = (try? fm.attributesOfItem(atPath: b.path)[.size] as? NSNumber)?.intValue
        return sa != nil && sa == sb
    }

    /// Saves a gradient variant from the theme's palette as a linked picture and chooses it.
    @discardableResult
    public func generateWallpaper(_ style: WallpaperGenerator.Style, for themeID: String? = nil) throws -> WallpaperEntry {
        let t = try wallpaperTheme(themeID)
        let dir = ThemeWallpapers.linkedDir(t.id, paths: paths)
        // The palette in the name: macOS caches pictures by path, and an edited theme gets a new file.
        var h: UInt64 = 0xcbf29ce484222325
        for b in t.palette.omarchyListing.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let dest = dir.appendingPathComponent("generated-\(style.rawValue)-\(String(h, radix: 16).prefix(6)).png")
        try withLock {
            if !FileManager.default.fileExists(atPath: dest.path) {
                try atomicWrite(WallpaperGenerator.png(for: t.palette, style: style), to: dest)
            }
        }
        let entry = WallpaperEntry(id: "linked/\(dest.lastPathComponent)", kind: .linked, url: dest)
        try choose(entry, for: t)
        return entry
    }

    /// Removes a linked picture (only utheme's own link or copy; the user's original stays).
    /// The theme's own backgrounds and the generated gradient can't be removed.
    public func unlinkWallpaper(_ name: String, from themeID: String? = nil) throws {
        let (t, list, chosen) = try wallpapers(for: themeID)
        guard let e = ThemeWallpapers.find(name, in: list) else {
            throw UThemeError.notFound("\(t.name) has no wallpaper “\(name)”")
        }
        guard e.kind == .linked, let url = e.url else {
            throw UThemeError.invalid("\(e.name) comes with \(t.name); only pictures you linked can be removed")
        }
        // Only ever inside utheme's own folder.
        let dir = ThemeWallpapers.linkedDir(t.id, paths: paths).standardizedFileURL.path + "/"
        guard url.standardizedFileURL.path.hasPrefix(dir) else { throw UThemeError.invalid("refusing to remove \(url.path)") }
        try withLock { try FileManager.default.removeItem(at: url) }
        try updateConfig { c in if c.chosenWallpapers[t.id] == e.id { c.chosenWallpapers[t.id] = nil } }
        if chosen?.id == e.id { try reapplyWallpaper(t) }
    }

    /// Chooses a wallpaper (by id, file name or 1-based index) for a theme; applied now if
    /// the theme is.
    @discardableResult
    public func setWallpaper(_ name: String, for themeID: String? = nil) throws -> WallpaperEntry? {
        if name.lowercased() == "none" { try clearWallpaper(for: themeID); return nil }
        let (t, list, _) = try wallpapers(for: themeID)
        guard let e = ThemeWallpapers.find(name, in: list) else {
            throw UThemeError.notFound("\(t.name) has no wallpaper “\(name)”; `utheme wallpaper list` shows them")
        }
        try choose(e, for: t)
        return e
    }

    /// The current theme's next (or, `step` -1, previous) wallpaper, wrapping around: chosen
    /// and applied (just the wallpaper). Nil when the theme has none.
    @discardableResult
    public func nextWallpaper(_ step: Int = 1) throws -> WallpaperEntry? {
        let (t, list, chosen) = try wallpapers()
        guard !list.isEmpty else { return nil }
        let i = chosen.flatMap { c in list.firstIndex { $0.id == c.id } } ?? (step > 0 ? -1 : 0)
        let e = list[((i + step) % list.count + list.count) % list.count]
        try choose(e, for: t)
        return e
    }

    /// Picking a wallpaper is the opt-in: it turns the wallpaper integration on if it was
    /// off. Other themes have none chosen, so they still leave the desktop alone.
    func choose(_ e: WallpaperEntry, for t: Theme) throws {
        try updateConfig { $0.chosenWallpapers[t.id] = e.id; $0.wallpaper = true }
        if !config.isEnabled(ThemeWallpapers.adapterID), adapter(ThemeWallpapers.adapterID) != nil {
            _ = try enable(ThemeWallpapers.adapterID, applyNow: false)
        }
        try reapplyWallpaper(t)
    }

    /// Back to none for `themeID`: your own picture comes back now if the theme is applied,
    /// and switching to it leaves the desktop as it is.
    public func clearWallpaper(for themeID: String? = nil) throws {
        let t = try wallpaperTheme(themeID)
        try updateConfig { $0.chosenWallpapers[t.id] = t.meta.wallpaper == nil ? nil : ThemeWallpapers.noneID }
        try reapplyWallpaper(t)
    }

    /// Sets the chosen wallpaper of `theme` if it's the applied one and the integration is on.
    func reapplyWallpaper(_ theme: Theme) throws {
        guard state.current == theme.id, config.isEnabled(ThemeWallpapers.adapterID),
              adapter(ThemeWallpapers.adapterID) != nil else { return }
        let report = try withLock {
            try applyLocked(theme, only: [ThemeWallpapers.adapterID], recordHistory: false, install: false)
        }
        // Someone just clicked a picture: say why the desktop didn't change.
        if let r = report.failures.first { throw UThemeError.io(r.message ?? "couldn't set the wallpaper") }
    }

    /// The themes "next theme" steps through, in picker order: the installed favourites if
    /// there are two or more, else every installed theme.
    public var rotation: [Theme] {
        let installed = installedThemes
        let ids = Set(installed.map(\.id))
        let favs = config.favorites.compactMap { library.theme($0) }.filter { ids.contains($0.id) }
        return favs.count >= 2 ? favs : installed
    }
}
