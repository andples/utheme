import Foundation

/// What the Store window lists (docs/STORE.md, "The Store window").
public enum StoreScope: Hashable, Sendable {
    /// Every theme.
    case all
    case dark
    case light
    /// Themes the picker shows (user themes and installed built-ins).
    case installed
    /// One library, by `StoreIndex.collection(of:)`.
    case collection(String)
}

/// The Store's sort orders.
public enum StoreSort: String, CaseIterable, Sendable, Identifiable {
    case name, collection, recent
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .name: return "Name"
        case .collection: return "Collection"
        case .recent: return "Recently Added"
        }
    }
}

/// One library and how many themes it has.
public struct StoreCollection: Hashable, Sendable, Identifiable {
    public var name: String
    public var count: Int
    public var darkCount: Int
    public var id: String { name }
}

/// The Store's catalog, indexed once per catalog change so search, filters and sorting stay
/// fast with hundreds of themes: each theme's collection, a lowercased search text (name, id,
/// author, collection, family, mode, tags) and when it was added, worked out up front.
/// Pure data; the app rebuilds it when its theme list changes.
public struct StoreIndex: Sendable {
    /// The collection of a built-in without `collection` in its utheme.toml.
    public static let defaultCollection = "Omarchy"
    /// The collection of the user's own themes without one.
    public static let userCollection = "Your Themes"

    public struct Entry: Sendable, Identifiable {
        public let theme: Theme
        public let collection: String
        /// Lowercased name, for sorting and ranking.
        let name: String
        /// Lowercased, space-joined search text.
        let haystack: String
        /// `added` from utheme.toml, else (own themes only) the folder's creation date.
        public let added: Date?
        public var id: String { theme.id }
    }

    public let entries: [Entry]
    private let byID: [String: Int]
    /// Libraries in display order: Omarchy first, then by name, the user's own last.
    public let collections: [StoreCollection]

    public init(themes: [Theme]) {
        let fm = FileManager.default
        var entries: [Entry] = []
        entries.reserveCapacity(themes.count)
        for t in themes {
            let coll = Self.collection(of: t)
            var added = t.meta.added.flatMap(Self.parseDate)
            if added == nil, t.origin == .user {
                added = (try? fm.attributesOfItem(atPath: t.directory.path))?[.creationDate] as? Date
            }
            entries.append(Entry(theme: t, collection: coll, name: t.name.lowercased(),
                                 haystack: Self.searchText(t, collection: coll), added: added))
        }
        self.entries = entries
        var byID: [String: Int] = [:]
        for (i, e) in entries.enumerated() where byID[e.id] == nil { byID[e.id] = i }
        self.byID = byID

        var counts: [String: (Int, Int)] = [:]
        for e in entries {
            var c = counts[e.collection] ?? (0, 0)
            c.0 += 1
            if !e.theme.isLight { c.1 += 1 }
            counts[e.collection] = c
        }
        collections = counts.map { StoreCollection(name: $0.key, count: $0.value.0, darkCount: $0.value.1) }
            .sorted { a, b in
                let ra = Self.collectionRank(a.name), rb = Self.collectionRank(b.name)
                if ra != rb { return ra < rb }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    public var themes: [Theme] { entries.map(\.theme) }
    public var count: Int { entries.count }

    public func entry(_ id: String) -> Entry? { byID[id].map { entries[$0] } }
    public func theme(_ id: String) -> Theme? { entry(id)?.theme }

    /// The library a theme is from: its `collection`, else Omarchy for a built-in and
    /// "Your Themes" for the user's own.
    public static func collection(of t: Theme) -> String {
        if let c = t.meta.collection?.trimmingCharacters(in: .whitespaces), !c.isEmpty { return c }
        return t.origin == .builtin ? defaultCollection : userCollection
    }

    private static func collectionRank(_ name: String) -> Int {
        name == defaultCollection ? 0 : name == userCollection ? 2 : 1
    }

    /// What search looks through: name, id, author, collection, family, mode and tags.
    public static func searchText(_ t: Theme, collection: String? = nil) -> String {
        ([t.name, t.id, t.meta.author ?? "", collection ?? Self.collection(of: t), t.meta.family ?? "",
          t.palette.mode] + t.meta.tags).joined(separator: " ").lowercased()
    }

    /// Every word of `query` appears in the theme's search text (case-insensitive).
    public static func matches(_ t: Theme, query: String) -> Bool {
        let words = queryWords(query)
        guard !words.isEmpty else { return true }
        let hay = searchText(t)
        return words.allSatisfy { hay.contains($0) }
    }

    static func queryWords(_ q: String) -> [Substring] {
        q.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
    }

    /// "2026-11-20" (anything after the day, like a time, is ignored), as UTC midnight.
    static func parseDate(_ s: String) -> Date? {
        let parts = s.trimmingCharacters(in: .whitespaces).prefix(10).split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: y, month: m, day: d))
    }

    // MARK: - queries

    /// The themes in `scope` matching every word of `query`, in `sort` order. With a query,
    /// better matches come first: the name itself, then names starting with a word, then
    /// names containing one, then matches elsewhere (author, collection, tags…); `sort`
    /// orders within each of those.
    public func query(_ query: String = "", scope: StoreScope = .all, sort: StoreSort = .name,
                      installed: Set<String> = []) -> [Theme] {
        let words = Self.queryWords(query)
        let q = words.joined(separator: " ")
        var hits: [(rank: Int, entry: Entry)] = []
        hits.reserveCapacity(entries.count)
        for e in entries {
            switch scope {
            case .all: break
            case .dark: if e.theme.isLight { continue }
            case .light: if !e.theme.isLight { continue }
            case .installed: if e.theme.origin != .user && !installed.contains(e.id) { continue }
            case .collection(let c): if e.collection != c { continue }
            }
            guard words.allSatisfy({ e.haystack.contains($0) }) else { continue }
            hits.append((words.isEmpty ? 0 : Self.rank(e, q, words), e))
        }
        hits.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return Self.ordered(a.entry, b.entry, sort)
        }
        return hits.map(\.entry.theme)
    }

    private static func rank(_ e: Entry, _ q: String, _ words: [Substring]) -> Int {
        if e.name == q || e.id == q { return 0 }
        if e.name.hasPrefix(q) { return 1 }
        let nameWords = e.name.split(separator: " ")
        if words.allSatisfy({ w in nameWords.contains { $0.hasPrefix(w) } }) { return 2 }
        if words.allSatisfy({ e.name.contains($0) }) { return 3 }
        return 4
    }

    private static func ordered(_ a: Entry, _ b: Entry, _ sort: StoreSort) -> Bool {
        switch sort {
        case .name:
            break
        case .collection:
            if a.collection != b.collection {
                let ra = collectionRank(a.collection), rb = collectionRank(b.collection)
                if ra != rb { return ra < rb }
                return a.collection.localizedCaseInsensitiveCompare(b.collection) == .orderedAscending
            }
        case .recent:
            switch (a.added, b.added) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
        }
        if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return a.id < b.id
    }

    /// How many themes `scope` holds (for the sidebar's counts).
    public func count(_ scope: StoreScope, installed: Set<String> = []) -> Int {
        switch scope {
        case .all: return entries.count
        case .dark: return entries.lazy.filter { !$0.theme.isLight }.count
        case .light: return entries.lazy.filter { $0.theme.isLight }.count
        case .installed: return entries.lazy.filter { $0.theme.origin == .user || installed.contains($0.id) }.count
        case .collection(let c): return collections.first { $0.name == c }?.count ?? 0
        }
    }

    // MARK: - discover

    /// Hand-picked themes for the Discover page: those tagged `featured`, else the starter
    /// themes, then the rest of the Omarchy set, up to `limit`.
    public func featured(limit: Int = 12) -> [Theme] {
        let tagged = entries.filter { $0.theme.meta.tags.contains { $0.lowercased() == "featured" } }.map(\.theme)
        if !tagged.isEmpty { return Array(tagged.prefix(limit)) }
        var out = ThemeLibrary.starterThemes.compactMap { theme($0) }
        let have = Set(out.map(\.id))
        out += entries.filter { $0.collection == Self.defaultCollection && !have.contains($0.id) }.map(\.theme)
        if out.count < limit {
            let more = Set(out.map(\.id))
            out += entries.filter { !more.contains($0.id) }.map(\.theme)
        }
        return Array(out.prefix(limit))
    }

    /// The Discover page's banner theme: one of the featured themes, a different one each
    /// day (stable within the day, so reopening the window doesn't reshuffle it).
    public func hero(on date: Date = Date(), calendar: Calendar = Calendar(identifier: .gregorian)) -> Theme? {
        let pool = featured()
        guard !pool.isEmpty else { return nil }
        let day = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        return pool[day % pool.count]
    }

    /// The newest themes with a known date (newest first), for a "New" shelf.
    public func recentlyAdded(limit: Int = 12) -> [Theme] {
        entries.filter { $0.added != nil }
            .sorted { ($0.added!, $1.name) > ($1.added!, $0.name) }
            .prefix(limit).map(\.theme)
    }

    /// The theme's family: its light/dark partner (`variant_of`), and every other theme
    /// with the same `family`, partner first.
    public func family(of t: Theme) -> [Theme] {
        var out: [Theme] = []
        func add(_ x: Theme?) { if let x, x.id != t.id, !out.contains(where: { $0.id == x.id }) { out.append(x) } }
        if let v = t.meta.variantOf { add(theme(v)) }
        for e in entries where e.theme.meta.variantOf == t.id { add(e.theme) }
        if let fam = t.meta.family?.lowercased(), !fam.isEmpty {
            let same = entries.filter { $0.theme.meta.family?.lowercased() == fam }.map(\.theme)
            add(same.first { $0.isLight != t.isLight })
            same.forEach(add)
        }
        return out
    }

    /// A web link for `meta.source` when it is one (http/https), for "Open source".
    public static func sourceURL(_ t: Theme) -> URL? {
        guard let s = t.meta.source?.trimmingCharacters(in: .whitespaces),
              let u = URL(string: s), let scheme = u.scheme?.lowercased(),
              scheme == "https" || scheme == "http", u.host != nil else { return nil }
        return u
    }
}

/// Fake themes for trying the Store with a big catalog (`UTHEME_STORE_SYNTHETIC=500` in the
/// app, StoreIndexTests). Varied hues, both modes, a dozen collections, authors and tags;
/// their folders don't exist, so they can be shown but never installed or applied.
public enum SyntheticCatalog {
    public static let collections = ["Base16", "Base24", "Catppuccin", "Gogh", "Retro", "Pastel",
                                     "Neon", "Earth", "Mono", "Ocean", "Forest", "Desert"]

    /// Where the fake themes claim to live (nothing is there).
    public static let directory = URL(fileURLWithPath: "/nonexistent/utheme-synthetic")

    public static func themes(count: Int, seed: UInt64 = 0x5eed) -> [Theme] {
        var rng = seed
        func next() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double(rng >> 11) / Double(1 << 53)
        }
        let words = ["Aurora", "Basalt", "Cinder", "Dune", "Ember", "Fjord", "Glacier", "Harbor", "Iris",
                     "Juniper", "Kelp", "Lagoon", "Moss", "Nebula", "Onyx", "Pine", "Quartz", "Reef",
                     "Sable", "Tundra", "Umber", "Velvet", "Willow", "Xenon", "Yarrow", "Zephyr"]
        let dir = directory
        return (0..<count).map { i in
            let hue = next() * 360
            let light = next() < 0.3
            let accent = RGB(oklch: OKLCH(L: light ? 0.55 : 0.74, C: 0.12 + next() * 0.08, h: hue))
            let bg = RGB(oklch: OKLCH(L: light ? 0.96 - next() * 0.04 : 0.17 + next() * 0.08, C: 0.02, h: hue))
            let fg = RGB(oklch: OKLCH(L: light ? 0.3 : 0.88, C: 0.02, h: hue))
            var toml = "background = \"\(bg.hex)\"\nforeground = \"\(fg.hex)\"\naccent = \"\(accent.hex)\"\n"
            for (k, off) in [("red", 25.0), ("green", 145), ("yellow", 95), ("blue", 255), ("magenta", 320), ("cyan", 200)] {
                let c = RGB(oklch: OKLCH(L: light ? 0.55 : 0.75, C: 0.13, h: (off + hue * 0.15).truncatingRemainder(dividingBy: 360)))
                toml += "\(k) = \"\(c.hex)\"\n"
            }
            var meta = ThemeMeta()
            let name = "\(words[i % words.count]) \(words[(i / words.count + i * 7) % words.count]) \(i + 1)"
            meta.name = name
            meta.collection = collections[i % collections.count]
            meta.author = "Author \(i % 37)"
            meta.tags = [light ? "light" : "dark", ["warm", "cool", "muted", "vivid"][i % 4]]
            meta.added = String(format: "2026-%02d-%02d", 1 + i % 11, 1 + i % 28)
            let id = "synthetic-\(i + 1)"
            return Theme(id: id, directory: dir.appendingPathComponent(id), origin: .builtin,
                         palette: Palette.resolve(colorsToml: toml, lightModeFile: light),
                         meta: meta, backgrounds: [], files: [])
        }
    }
}

/// "Open the Store": what `utheme store --open [<theme>]` / `utheme open store` ask the app
/// for, the same way as `StudioRequest`: launch arguments when the app isn't running, a
/// distributed notification when it is.
public enum StoreRequest: Sendable, Equatable {
    /// The Store on its Discover page.
    case open
    /// The Store showing one theme's page, by id.
    case theme(String)

    public static let notificationName = "com.andples.utheme.store"
    static let flag = "--store"

    public var arguments: [String] {
        switch self {
        case .open: return [Self.flag]
        case .theme(let id): return [Self.flag, id]
        }
    }

    public init?(arguments args: [String]) {
        guard let i = args.firstIndex(of: Self.flag) else { return nil }
        let next = i + 1 < args.count ? args[i + 1] : ""
        self = next.isEmpty || next.hasPrefix("-") ? .open : .theme(next)
    }

    public var userInfo: [String: String] {
        switch self {
        case .open: return ["kind": "open"]
        case .theme(let id): return ["kind": "theme", "id": id]
        }
    }

    public init?(userInfo: [AnyHashable: Any]?) {
        guard let info = userInfo, let kind = info["kind"] as? String else { return nil }
        let id = info["id"] as? String ?? ""
        switch kind {
        case "open": self = .open
        case "theme" where !id.isEmpty: self = .theme(id)
        default: return nil
        }
    }
}
