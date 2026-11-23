import Foundation

// The Studio's file side (docs/STUDIO.md): scratch folders for unsaved drafts, and
// saving a draft into the library. Nothing here touches anything outside utheme's
// own folders.

extension Paths {
    /// `~/.local/state/utheme/studio`: one scratch folder per unsaved draft. Not a theme
    /// dir, so the library never lists drafts (and `ThemeLibrary.load` skips it even if
    /// a `theme_dirs` entry points inside it).
    public var studioDir: URL { stateDir.appendingPathComponent("studio", isDirectory: true) }

    /// `~/.local/state/utheme/studio/<draft-id>/`: a normal theme folder plus `.studio.json`.
    public func studioDraftDir(_ draftID: String) -> URL {
        studioDir.appendingPathComponent(draftID, isDirectory: true)
    }

    /// Previous versions of user themes the Studio saved over (newest 20 per theme).
    public var themeBackupsDir: URL { stateDir.appendingPathComponent("backups/themes", isDirectory: true) }
}

/// What `ThemeDraft.save` did.
public struct SavedTheme: Sendable, Equatable {
    /// The theme's id (its folder name in `~/.config/utheme/themes`).
    public var id: String
    public var directory: URL
    /// Where the previous version went, when an existing user theme was saved over.
    public var backup: URL?
    /// True when the draft was saved as a new theme (a copy of a built-in, a new draft).
    public var isCopy: Bool
}

extension ThemeDraft {
    /// Whether `save` writes over the theme it came from: only themes that live in
    /// `~/.config/utheme/themes`. Built-ins and themes in extra `theme_dirs` (the user's
    /// own folders, which utheme doesn't write to) save as a copy.
    public func savesInPlace(paths: Paths) -> Bool {
        guard origin == .user, let themeID, let sourceDirectory else { return false }
        return sourceDirectory.standardizedFileURL.path
            == paths.userThemesDir.appendingPathComponent(themeID).standardizedFileURL.path
    }

    /// The id `save` would use right now.
    public func saveID(paths: Paths) -> String {
        if savesInPlace(paths: paths), let themeID { return themeID }
        let base = ThemeGenerator.slug(copyMeta().name ?? name)
        var id = base
        var n = 2
        while FileManager.default.entryExists(paths.userThemesDir.appendingPathComponent(id)) {
            id = "\(base)-\(n)"; n += 1
        }
        return id
    }

    /// Metadata for a copy: a built-in keeps its family but gets "(mine)" added to its name
    /// unless the user renamed it, and `source` points at the original when it had none.
    func copyMeta() -> ThemeMeta {
        var m = meta
        guard let themeID, origin != nil else { return m }
        let original = originalMeta.name ?? Theme.prettify(themeID)
        if m.name == nil || m.name == original { m.name = "\(original) (mine)" }
        if m.source == nil { m.source = themeID }
        return m
    }

    /// Saves into `~/.config/utheme/themes`: in place for a user theme there (the old
    /// folder is kept in `Paths.themeBackupsDir` first), as a new theme otherwise. The
    /// draft's scratch folder is removed. Reload the engine's library afterwards.
    @discardableResult
    public func save(paths: Paths) throws -> SavedTheme {
        let inPlace = savesInPlace(paths: paths)
        let id = saveID(paths: paths)
        let dir = paths.userThemesDir.appendingPathComponent(id, isDirectory: true)
        var out = self
        var backup: URL?
        if inPlace {
            if FileManager.default.entryExists(dir) {
                let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
                backup = paths.themeBackupsDir.appendingPathComponent(id)
                    .appendingPathComponent("\(stamp)-\(UUID().uuidString.prefix(4))")
            }
        } else {
            out.meta = copyMeta()
        }
        try out.write(to: dir, backup: backup)
        if backup != nil { Self.prune(paths.themeBackupsDir.appendingPathComponent(id), keep: 20) }
        discardScratch(paths: paths)
        return SavedTheme(id: id, directory: dir, backup: backup, isCopy: !inPlace)
    }

    static func prune(_ dir: URL, keep: Int) {
        let fm = FileManager.default
        let items = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        for name in items.dropLast(keep) { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
    }

    // MARK: scratch folder

    /// What a scratch folder keeps beside the theme files.
    struct ScratchInfo: Codable {
        var id: String
        var themeID: String?
        var origin: ThemeOrigin?
        var sourceDirectory: String?
        var locked: [String]
        var originalMeta: String?
        /// Auto keys (Simple mode); also in the scratch utheme.toml.
        var auto: [String]?
    }

    static let scratchInfoName = ".studio.json"

    /// Writes the draft to its scratch folder (autosave, and what `Engine.plan(draft:)`
    /// renders from). Returns the folder.
    @discardableResult
    public func writeScratch(paths: Paths) throws -> URL {
        let dir = paths.studioDraftDir(id)
        try write(to: dir)
        let info = ScratchInfo(id: id, themeID: themeID, origin: origin, sourceDirectory: sourceDirectory?.path,
                               locked: locked.sorted(), originalMeta: metaSource,
                               auto: autoKeys.sorted())
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(info).write(to: dir.appendingPathComponent(Self.scratchInfoName))
        return dir
    }

    /// Restores a draft from its scratch folder.
    public static func loadScratch(_ dir: URL) throws -> ThemeDraft {
        let info = try? JSONDecoder().decode(ScratchInfo.self, from: Data(contentsOf: dir.appendingPathComponent(scratchInfoName)))
        var d = try ThemeDraft(directory: dir, origin: info?.origin ?? .user, id: info?.id ?? dir.lastPathComponent)
        d.themeID = info?.themeID
        d.origin = info?.origin
        d.sourceDirectory = info?.sourceDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) }
        d.locked = Set(info?.locked ?? [])
        // Edits are measured against the theme as it was opened, not the autosave.
        d.metaSource = info?.originalMeta
        d.originalAuto = Self.parseAuto(d.metaSource)
        if let auto = info?.auto { d.autoKeys = Set(auto).intersection(AutoKeys.autoable) }
        d.originalMeta = d.metaSource.flatMap { try? TOML.parse($0) }.map(Theme.parseMeta) ?? ThemeMeta()
        if let src = d.sourceDirectory, let t = try? Theme.load(from: src, origin: d.origin ?? .user) {
            d.originalMeta = t.meta
        }
        return d
    }

    /// Every autosaved draft, newest first.
    public static func autosaved(paths: Paths) -> [ThemeDraft] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: paths.studioDir.path)) ?? []
        let dirs = names.filter { !$0.hasPrefix(".") }.map { paths.studioDraftDir($0) }
        func mtime(_ u: URL) -> Date {
            ((try? fm.attributesOfItem(atPath: u.appendingPathComponent("colors.toml").path))?[.modificationDate] as? Date) ?? .distantPast
        }
        return dirs.sorted { mtime($0) > mtime($1) }.compactMap { try? loadScratch($0) }
    }

    /// Removes the draft's scratch folder (on save or discard).
    public func discardScratch(paths: Paths) {
        let dir = paths.studioDraftDir(id)
        // Only ever inside the studio folder.
        guard dir.standardizedFileURL.path.hasPrefix(paths.studioDir.standardizedFileURL.path + "/") else { return }
        try? FileManager.default.removeItem(at: dir)
    }
}
