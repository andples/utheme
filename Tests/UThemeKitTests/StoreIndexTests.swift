import XCTest
@testable import UThemeCore
import UThemeKit

/// The Store window's catalog index (docs/STORE.md, "The Store window"): collections,
/// search fields, ranking, sorting, Discover picks, families, and speed with 500 themes.
final class StoreIndexTests: XCTestCase {
    func theme(_ id: String, name: String? = nil, light: Bool = false, origin: ThemeOrigin = .builtin,
               collection: String? = nil, author: String? = nil, family: String? = nil,
               variantOf: String? = nil, tags: [String] = [], added: String? = nil,
               source: String? = nil) -> Theme {
        var m = ThemeMeta()
        m.name = name
        m.collection = collection
        m.author = author
        m.family = family
        m.variantOf = variantOf
        m.tags = tags
        m.added = added
        m.source = source
        let toml = light ? "background = \"#fafafa\"\nforeground = \"#202020\"\n" : "background = \"#101010\"\nforeground = \"#e0e0e0\"\n"
        return Theme(id: id, directory: URL(fileURLWithPath: "/nonexistent/\(id)"), origin: origin,
                     palette: Palette.resolve(colorsToml: toml, lightModeFile: light),
                     meta: m, backgrounds: [], files: [])
    }

    lazy var sample: [Theme] = [
        theme("tokyo-night", name: "Tokyo Night", author: "enkia", family: "tokyo-night"),
        theme("tokyo-day", name: "Tokyo Day", light: true, author: "enkia", family: "tokyo-night"),
        theme("catppuccin", name: "Catppuccin Mocha", collection: "Catppuccin", author: "Catppuccin Org",
              family: "catppuccin", added: "2026-11-01"),
        theme("catppuccin-latte", name: "Catppuccin Latte", light: true, collection: "Catppuccin",
              author: "Catppuccin Org", variantOf: "catppuccin", added: "2026-11-02"),
        theme("base16-ocean", name: "Ocean", collection: "Base16", author: "Chris Kempson", tags: ["blue"],
              added: "2026-11-20", source: "https://github.com/tinted-theming/schemes"),
        theme("mine", name: "Night Owl Remix", origin: .user, source: "share code"),
    ]

    func testCollectionsDefaultAndOrder() {
        let idx = StoreIndex(themes: sample)
        XCTAssertEqual(StoreIndex.collection(of: sample[0]), "Omarchy")
        XCTAssertEqual(StoreIndex.collection(of: sample[5]), "Your Themes")
        XCTAssertEqual(StoreIndex.collection(of: sample[2]), "Catppuccin")
        // Omarchy first, then by name, the user's own last.
        XCTAssertEqual(idx.collections.map(\.name), ["Omarchy", "Base16", "Catppuccin", "Your Themes"])
        XCTAssertEqual(idx.collections.first { $0.name == "Catppuccin" }?.count, 2)
        XCTAssertEqual(idx.collections.first { $0.name == "Catppuccin" }?.darkCount, 1)
        XCTAssertEqual(idx.count(.collection("Omarchy")), 2)
    }

    func testSearchCoversAuthorCollectionAndTags() {
        let idx = StoreIndex(themes: sample)
        XCTAssertEqual(idx.query("kempson").map(\.id), ["base16-ocean"])
        XCTAssertEqual(idx.query("base16").map(\.id), ["base16-ocean"])
        XCTAssertEqual(idx.query("blue").map(\.id), ["base16-ocean"])
        XCTAssertEqual(Set(idx.query("catppuccin org").map(\.id)), ["catppuccin", "catppuccin-latte"])
        XCTAssertEqual(idx.query("omarchy light").map(\.id), ["tokyo-day"])
        XCTAssertEqual(idx.query("  ENKIA  ").count, 2)
        XCTAssertTrue(idx.query("nothing-like-this").isEmpty)
        // The library's own search (CLI) uses the same fields.
        let lib = ThemeLibrary(themes: sample)
        XCTAssertEqual(lib.search("kempson").map(\.id), ["base16-ocean"])
    }

    func testRankingPutsNameMatchesFirst() {
        let idx = StoreIndex(themes: sample + [theme("x", name: "Midnight", author: "Ocean Person")])
        // "ocean": the theme named Ocean beats the one whose author mentions it.
        XCTAssertEqual(idx.query("ocean").map(\.id), ["base16-ocean", "x"])
        // "night": names starting a word ("Night Owl", "Tokyo Night"), then "Midnight", then
        // Tokyo Day (only its family says night).
        let night = idx.query("night").map(\.id)
        XCTAssertEqual(night, ["mine", "tokyo-night", "x", "tokyo-day"])
    }

    func testScopes() {
        let idx = StoreIndex(themes: sample)
        XCTAssertEqual(Set(idx.query(scope: .light).map(\.id)), ["tokyo-day", "catppuccin-latte"])
        XCTAssertEqual(idx.query(scope: .dark).count, 4)
        // Installed: the user's own always, built-ins when in the set.
        XCTAssertEqual(Set(idx.query(scope: .installed, installed: ["catppuccin"]).map(\.id)), ["catppuccin", "mine"])
        XCTAssertEqual(idx.count(.installed, installed: ["catppuccin"]), 2)
        XCTAssertEqual(idx.query("latte", scope: .collection("Catppuccin")).map(\.id), ["catppuccin-latte"])
        XCTAssertTrue(idx.query("latte", scope: .collection("Base16")).isEmpty)
    }

    func testSorts() {
        let idx = StoreIndex(themes: sample)
        XCTAssertEqual(idx.query(sort: .name).map(\.name),
                       ["Catppuccin Latte", "Catppuccin Mocha", "Night Owl Remix", "Ocean", "Tokyo Day", "Tokyo Night"])
        XCTAssertEqual(idx.query(sort: .collection).map(\.id),
                       ["tokyo-day", "tokyo-night", "base16-ocean", "catppuccin-latte", "catppuccin", "mine"])
        // Recently added: dated ones newest first, then the rest by name.
        XCTAssertEqual(Array(idx.query(sort: .recent).map(\.id).prefix(3)), ["base16-ocean", "catppuccin-latte", "catppuccin"])
        XCTAssertEqual(idx.recentlyAdded(limit: 2).map(\.id), ["base16-ocean", "catppuccin-latte"])
    }

    func testFamily() {
        let idx = StoreIndex(themes: sample)
        XCTAssertEqual(idx.family(of: sample[3]).map(\.id), ["catppuccin"])      // variant_of
        XCTAssertEqual(idx.family(of: sample[2]).map(\.id), ["catppuccin-latte"]) // pointed at
        XCTAssertEqual(idx.family(of: sample[0]).map(\.id), ["tokyo-day"])       // same family, other mode
        XCTAssertTrue(idx.family(of: sample[4]).isEmpty)
    }

    func testFeaturedAndHero() {
        let lib = ThemeLibrary.load(paths: Paths(home: FileManager.default.temporaryDirectory.appendingPathComponent("none-\(UUID())")),
                                    config: Config())
        let idx = StoreIndex(themes: lib.themes)
        let featured = idx.featured(limit: 10)
        XCTAssertEqual(Array(featured.prefix(8).map(\.id)), ThemeLibrary.starterThemes)
        XCTAssertEqual(featured.count, min(10, lib.themes.count))
        // The hero is stable within a day and changes between days.
        let d = Date(timeIntervalSince1970: 1_790_000_000)
        XCTAssertEqual(idx.hero(on: d)?.id, idx.hero(on: d.addingTimeInterval(60))?.id)
        XCTAssertNotEqual(idx.hero(on: d)?.id, idx.hero(on: d.addingTimeInterval(86_400))?.id)
        // A `featured` tag wins over the starter list.
        let tagged = StoreIndex(themes: sample + [theme("pick", tags: ["Featured"])])
        XCTAssertEqual(tagged.featured().map(\.id), ["pick"])
    }

    func testSourceURLOnlyForWebLinks() {
        XCTAssertEqual(StoreIndex.sourceURL(sample[4])?.host, "github.com")
        XCTAssertNil(StoreIndex.sourceURL(sample[5]))      // "share code"
        XCTAssertNil(StoreIndex.sourceURL(theme("f", source: "file:///etc/passwd")))
        XCTAssertNil(StoreIndex.sourceURL(theme("j", source: "javascript:alert(1)")))
    }

    func testAddedParsesFromMeta() throws {
        let m = Theme.parseMeta(try TOML.parse("collection = \"Base16\"\nadded = \"2026-11-20\"\n"))
        XCTAssertEqual(m.collection, "Base16")
        XCTAssertEqual(m.added, "2026-11-20")
        XCTAssertNotNil(StoreIndex.parseDate("2026-11-20"))
        XCTAssertNil(StoreIndex.parseDate("yesterday"))
    }

    func testStoreRequestRoundTrips() {
        for r in [StoreRequest.open, .theme("nord")] {
            XCTAssertEqual(StoreRequest(arguments: ["app"] + r.arguments), r)
            XCTAssertEqual(StoreRequest(userInfo: r.userInfo), r)
        }
        XCTAssertNil(StoreRequest(arguments: ["app", "--picker"]))
        XCTAssertEqual(StoreRequest(arguments: ["app", "--store", "--picker"]), .open)
        XCTAssertNil(StoreRequest(userInfo: ["kind": "theme"]))
        // The Studio's own flags aren't mistaken for the Store's.
        XCTAssertNil(StoreRequest(arguments: StudioRequest.theme("nord").arguments))
        XCTAssertNil(StudioRequest(arguments: StoreRequest.theme("nord").arguments))
    }

    /// The Store with a big catalog: indexing and every query stay well under a frame.
    func testFiveHundredThemesStayFast() {
        let themes = SyntheticCatalog.themes(count: 500)
        XCTAssertEqual(Set(themes.map(\.id)).count, 500)
        XCTAssertTrue(themes.contains { $0.isLight } && themes.contains { !$0.isLight })
        var t0 = Date()
        let idx = StoreIndex(themes: themes)
        let build = Date().timeIntervalSince(t0)
        XCTAssertEqual(idx.collections.count, SyntheticCatalog.collections.count)

        t0 = Date()
        let queries = ["", "a", "au", "aur", "auro", "aurora", "author 3", "base16", "vivid light", "zzz"]
        var total = 0
        for q in queries {
            for sort in StoreSort.allCases { total += idx.query(q, scope: .all, sort: sort).count }
            total += idx.query(q, scope: .collection("Neon")).count
        }
        let perQuery = Date().timeIntervalSince(t0) / Double(queries.count * (StoreSort.allCases.count + 1))
        XCTAssertGreaterThan(total, 0)
        print(String(format: "StoreIndex: 500 themes indexed in %.1f ms; %.2f ms per query", build * 1000, perQuery * 1000))
        // Generous bounds (debug build, shared CI): a frame is 16 ms.
        XCTAssertLessThan(build, 0.5)
        XCTAssertLessThan(perQuery, 0.016)
    }
}
