import Foundation

// Studio phase 3 (docs/STUDIO.md "Try and compare"): the draft's pictures, a palette
// from a picture, comparing two palettes, and the history strip. Everything here only
// reads or writes inside utheme's own state folder.

extension Paths {
    /// `~/.local/state/utheme/studio/.pictures/<draft-id>/`: pictures added to a draft in the
    /// Studio, copied (or hard-linked) here the moment they're added, so the draft keeps them
    /// even if the original is moved or deleted before saving. Hidden: never a draft.
    public func studioPicturesDir(_ draftID: String) -> URL {
        studioDir.appendingPathComponent(".pictures", isDirectory: true).appendingPathComponent(draftID, isDirectory: true)
    }
}

// MARK: - pictures

extension ThemeDraft {
    /// Whether `url` looks like a picture a theme can use as a background.
    public static func isImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    /// Adds a picture to the end of `backgrounds`: hard-linked (or copied, across volumes)
    /// into `Paths.studioPicturesDir`, never moved, so the original is left as it was.
    /// Returns the draft's copy.
    @discardableResult
    public mutating func addBackground(_ source: URL, paths: Paths) throws -> URL {
        let fm = FileManager.default
        guard Self.isImage(source) else { throw UThemeError.invalid("\(source.lastPathComponent) isn't a picture utheme can use") }
        guard fm.fileExists(atPath: source.path), !fm.isDirectory(source) else {
            throw UThemeError.notFound("\(source.lastPathComponent) not found")
        }
        let dir = paths.studioPicturesDir(id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = Self.strippingOrderPrefix(source.lastPathComponent)
        let stem = (base as NSString).deletingPathExtension, ext = (base as NSString).pathExtension.lowercased()
        var dest = dir.appendingPathComponent("\(stem).\(ext)")
        var n = 2
        while fm.entryExists(dest) {
            dest = dir.appendingPathComponent("\(stem)-\(n).\(ext)")
            n += 1
        }
        if (try? fm.linkItem(at: source, to: dest)) == nil { try fm.copyItem(at: source, to: dest) }
        backgrounds.append(dest)
        // Adding a picture is choosing to have one: name it, so the theme brings it
        // (themes that name none leave the desktop alone; ThemeWallpapers.chosen).
        if meta.wallpaper == nil { meta.wallpaper = Self.wallpaperValue(dest) }
        return dest
    }

    /// Removes a picture from the draft (the file stays where it is, so undo can bring it
    /// back). A removed preferred picture clears `[macos] wallpaper`.
    public mutating func removeBackground(at index: Int) {
        guard backgrounds.indices.contains(index) else { return }
        let removed = backgrounds.remove(at: index)
        if meta.wallpaper == Self.wallpaperValue(removed) { meta.wallpaper = backgrounds.first.map(Self.wallpaperValue) }
    }

    /// Moves a picture; the folder's order is written with `01-` prefixes (`backgroundFileNames`).
    public mutating func moveBackground(from: Int, to: Int) {
        guard backgrounds.indices.contains(from), to >= 0, to < backgrounds.count, from != to else { return }
        let item = backgrounds.remove(at: from)
        backgrounds.insert(item, at: to)
    }

    /// The picture utheme sets as the wallpaper: the one `[macos] wallpaper` names, else the first.
    public var preferredBackground: URL? {
        if let w = meta.wallpaper, let named = backgrounds.first(where: { Self.wallpaperValue($0) == w }) { return named }
        return backgrounds.first
    }

    /// Names a picture in `[macos] wallpaper` (nil: none, so the theme leaves the desktop
    /// picture alone).
    public mutating func setPreferredBackground(_ url: URL?) {
        guard let url, backgrounds.contains(url) else { meta.wallpaper = nil; return }
        meta.wallpaper = Self.wallpaperValue(url)
    }

    static func wallpaperValue(_ url: URL) -> String { "backgrounds/" + url.lastPathComponent }

    /// Removes the pictures folders of drafts that aren't in `keep` (on closing the Studio,
    /// and when it opens, for drafts that are gone). Autosaved drafts don't need theirs:
    /// their pictures were written into their scratch folder's `backgrounds/`.
    public static func prunePictures(paths: Paths, keep: Set<String>) {
        let root = paths.studioDir.appendingPathComponent(".pictures", isDirectory: true)
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !keep.contains(name) {
            try? fm.removeItem(at: root.appendingPathComponent(name))
        }
    }
}

// MARK: - a palette from a picture

extension ThemeDraft {
    /// "Extract palette from picture": the wallpaper theme's analysis of `pixels`
    /// (`WallpaperTheme.analyze`, coverage and salience) as a recipe, regenerated into the
    /// draft's *unlocked* keys only. The draft keeps its light/dark mode unless
    /// `keepMode` is false (then a bright picture makes it light). Metadata, pictures and
    /// locked keys are untouched. Nil when the picture has no readable colours.
    public func extractingPalette(pixels: [RGB], keepMode: Bool = true) -> (draft: ThemeDraft, recipe: ThemeRecipe)? {
        guard let analysis = WallpaperTheme.analyze(pixels: pixels) else { return nil }
        let mode: ThemeRecipe.Mode? = keepMode ? (isLight ? .light : .dark) : nil
        let recipe = WallpaperTheme.recipe(analysis, mode: mode, name: name)
        return (ThemeGenerator.regenerate(self, recipe: recipe), recipe)
    }

    /// The colour keys whose resolved value differs between this draft and `other`.
    public func changedKeys(from other: ThemeDraft) -> [String] {
        ThemeCompare.differences(other.palette, palette).map(\.key)
    }

    /// The theme as last saved: its source folder loaded again (nil for a new draft).
    public func savedVersion() -> ThemeDraft? {
        guard let src = sourceDirectory else { return nil }
        return try? ThemeDraft(directory: src, origin: origin ?? .user)
    }
}

// MARK: - A/B compare

/// Comparing two palettes key by key (the Studio's A/B compare).
public enum ThemeCompare {
    public struct Difference: Sendable, Equatable, Identifiable {
        public var key: String
        public var a: RGB?
        public var b: RGB?
        /// How far apart they look: OKLab distance × 100 (≈ 1 is just noticeable; a key
        /// missing on one side counts as 100).
        public var distance: Double
        public var id: String { key }
    }

    /// The colour keys the Studio lists (`mode` aside), in Omarchy order.
    public static let keys: [String] = ThemeDraft.standardKeys.filter { $0 != "mode" }

    /// Keys whose colours differ, most different first (ties in Omarchy order).
    public static func differences(_ a: Palette, _ b: Palette, keys: [String] = ThemeCompare.keys) -> [Difference] {
        var out: [(Int, Difference)] = []
        for (i, k) in keys.enumerated() {
            let x = a.color(k), y = b.color(k)
            guard x != y else { continue }
            var d = 100.0
            if let x, let y {
                let p = x.oklab, q = y.oklab
                d = ((p.L - q.L) * (p.L - q.L) + (p.a - q.a) * (p.a - q.a) + (p.b - q.b) * (p.b - q.b)).squareRoot() * 100
            }
            out.append((i, Difference(key: k, a: x, b: y, distance: d)))
        }
        return out.sorted { ($0.1.distance, -$0.0) > ($1.1.distance, -$1.0) }.map(\.1)
    }

    /// The mean distance over every listed key (0 = identical): one number for "how close".
    public static func meanDistance(_ a: Palette, _ b: Palette, keys: [String] = ThemeCompare.keys) -> Double {
        let ds = differences(a, b, keys: keys)
        return keys.isEmpty ? 0 : ds.reduce(0) { $0 + $1.distance } / Double(keys.count)
    }
}

// MARK: - history strip

/// The Studio's history strip: snapshots of a draft's colours over time (each edit, undo
/// and redo, saves), persisted beside the autosave as `.history.json`. Unlike undo, it's
/// a timeline: going back to a snapshot is itself a new step, so nothing is ever lost.
/// Pictures and the rest of the metadata stay out of it (undo covers those).
public struct DraftHistory: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var id: Int
        public var date: Date
        /// What changed ("Change accent", "Regenerate", "Saved", "Opened").
        public var label: String
        public var colors: [ThemeDraft.Entry]
        public var locked: [String]
        public var lightModeFile: Bool
        public var name: String?
        /// The values as saved to the library at that moment.
        public var saved: Bool
        /// Which keys were auto (Simple mode); missing in strips from before it was kept.
        public var auto: [String]?

        public var raw: [String: String] { Dictionary(colors.map { ($0.key, $0.value) }, uniquingKeysWith: { _, b in b }) }
        public var palette: Palette { Palette.resolve(raw: raw, lightModeFile: lightModeFile) }

        func sameValues(as d: ThemeDraft) -> Bool {
            colors == d.colors && Set(locked) == d.locked && lightModeFile == d.lightModeFile && name == d.meta.name
        }
    }

    public private(set) var items: [Item] = []
    var nextID = 1
    /// Most snapshots kept. The first one (how the draft started) and saved ones are kept
    /// longest; the oldest others go first.
    public var limit = 80
    /// Edits with the same label this close together are one snapshot (a run of nudges).
    public static let coalesce: TimeInterval = 3

    public static let fileName = ".history.json"

    public init() {}

    /// Records the draft's values. Nothing is added when they equal the newest snapshot's;
    /// an edit with the same label as the newest, within `coalesce` seconds, replaces it.
    /// Returns true when the strip changed.
    @discardableResult
    public mutating func record(_ d: ThemeDraft, label: String, at date: Date = Date(), saved: Bool = false) -> Bool {
        if let last = items.last, last.sameValues(as: d) {
            guard saved, !last.saved else { return false }
            items[items.count - 1].saved = true
            items[items.count - 1].label = label
            return true
        }
        let item = Item(id: nextID, date: date, label: label, colors: d.colors, locked: d.locked.sorted(),
                        lightModeFile: d.lightModeFile, name: d.meta.name, saved: saved, auto: d.autoKeys.sorted())
        nextID += 1
        if let last = items.last, items.count > 1, !last.saved, !saved, last.label == label,
           date.timeIntervalSince(last.date) < Self.coalesce {
            items[items.count - 1] = Item(id: last.id, date: date, label: label, colors: item.colors, locked: item.locked,
                                          lightModeFile: item.lightModeFile, name: item.name, saved: false, auto: item.auto)
            return true
        }
        items.append(item)
        trim()
        return true
    }

    mutating func trim() {
        while items.count > max(2, limit) {
            // Oldest unsaved snapshot after the first; else the oldest after the first.
            if let i = items.indices.dropFirst().dropLast().first(where: { !items[$0].saved }) {
                items.remove(at: i)
            } else {
                items.remove(at: 1)
            }
        }
    }

    public func item(_ id: Int) -> Item? { items.first { $0.id == id } }

    /// The draft with a snapshot's values: colours, locks, `light.mode` and name.
    public static func restore(_ item: Item, into d: inout ThemeDraft) {
        let keep = Set(item.colors.map(\.key))
        for e in d.colors where !keep.contains(e.key) { d.set(e.key, nil) }
        for e in item.colors { d.set(e.key, e.value) }
        d.locked = Set(item.locked)
        d.lightModeFile = item.lightModeFile
        d.meta.name = item.name
        // Auto keys as they were then, or the next recompute would undo the restore.
        let computed = AutoKeys.compute(d.palette)
        d.autoKeys = (item.auto.map(Set.init) ?? d.autoKeys).filter { k in
            guard let own = d[k], let want = computed[k] else { return true }
            return RGB(hex: own) == RGB(hex: want)
        }
    }

    public func write(to dir: URL) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try atomicWrite(try e.encode(self), to: dir.appendingPathComponent(Self.fileName))
    }

    /// The history saved in a scratch folder (empty when there's none or it's unreadable).
    public static func load(from dir: URL) -> DraftHistory {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(fileName)),
              var h = try? d.decode(DraftHistory.self, from: data) else { return DraftHistory() }
        h.nextID = max(h.nextID, (h.items.map(\.id).max() ?? 0) + 1)
        return h
    }
}

extension ThemeDraft {
    /// Autosave with the history strip beside it (`.history.json` in the scratch folder).
    @discardableResult
    public func writeScratch(paths: Paths, history: DraftHistory) throws -> URL {
        let dir = try writeScratch(paths: paths)
        try history.write(to: dir)
        return dir
    }
}
