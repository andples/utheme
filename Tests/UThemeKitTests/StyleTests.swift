import XCTest
@testable import UThemeCore
import UThemeKit

/// Colour styles (DESIGN §12, "Scrollback keeps old colours"): integrations that offer
/// `palette` and `exact`, chosen per integration in config.toml's [styles].
final class StyleTests: XCTestCase {
    var home: URL!
    var paths: Paths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-style-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func read(_ rel: String) -> String? {
        try? String(contentsOf: home.appendingPathComponent(rel), encoding: .utf8)
    }

    func claudeTheme() throws -> [String: Any] {
        let text = try XCTUnwrap(read(".claude/themes/utheme.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testClaudeCodeDefaultsToPaletteAndSwitchesToExact() throws {
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["claude"]))
        try e.apply("nord")
        try e.enable("claude-code")
        XCTAssertEqual(e.config.style(for: try XCTUnwrap(e.adapter("claude-code")).info), "palette")

        // Palette: only terminal colour names, so the terminal recolours the scrollback.
        var t = try claudeTheme()
        XCTAssertEqual(t["base"] as? String, "dark-ansi")
        var o = try XCTUnwrap(t["overrides"] as? [String: String])
        XCTAssertFalse(o.isEmpty)
        for (k, v) in o { XCTAssertTrue(v.hasPrefix("ansi:"), "\(k) = \(v)") }
        XCTAssertEqual(o["text"], "ansi:white") // utheme's slot 7 is the foreground
        XCTAssertEqual(o["inverseText"], "ansi:black") // and slot 0 the background
        XCTAssertTrue(o["claude"]!.hasPrefix("ansi:"))

        // A light theme keeps the dark ANSI base: utheme's slots mean the same in both
        // modes, and light-ansi would draw plain code on slot 0 (the background).
        try e.apply("catppuccin-latte")
        t = try claudeTheme()
        XCTAssertEqual(t["base"] as? String, "dark-ansi")
        o = try XCTUnwrap(t["overrides"] as? [String: String])
        XCTAssertEqual(o["text"], "ansi:white")
        XCTAssertNotEqual(o["selectionBg"], "ansi:black", "never the background slot")

        // Exact: Omarchy's theme with the palette's own colours; applied at once.
        try e.setStyle("claude-code", "exact")
        t = try claudeTheme()
        XCTAssertEqual(t["base"] as? String, "light")
        o = try XCTUnwrap(t["overrides"] as? [String: String])
        XCTAssertTrue(o["text"]!.hasPrefix("#"), o["text"]!)
        XCTAssertTrue(read(".config/utheme/config.toml")!.contains("[styles]\nclaude-code = \"exact\""))
        XCTAssertEqual(JSONCEdit.get(read(".claude/settings.json")!, key: "theme"), "\"custom:utheme\"")

        // A fresh engine reads it back.
        let again = Engine(paths: paths, system: FakeSystem(binaries: ["claude"]))
        XCTAssertEqual(again.config.style(for: try XCTUnwrap(again.adapter("claude-code")).info), "exact")

        XCTAssertThrowsError(try e.setStyle("claude-code", "neon"))
        XCTAssertThrowsError(try e.setStyle("ghostty", "palette")) // no styles
        XCTAssertThrowsError(try e.setStyle("nope", "palette"))
    }

    /// Claude Code watches ~/.claude/themes and repaints running sessions when a theme
    /// file changes. The palette file's colours are the same for every theme, so its name
    /// carries the theme: each switch changes the file and long-running sessions repaint.
    func testPaletteFileChangesOnEverySwitchSoRunningSessionsRepaint() throws {
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["claude"]))
        try e.apply("nord")
        try e.enable("claude-code")
        let nord = try XCTUnwrap(read(".claude/themes/utheme.json"))
        XCTAssertEqual(try claudeTheme()["name"] as? String, try XCTUnwrap(e.library.theme("nord")).name)
        try e.apply("tokyo-night")
        let tokyo = try XCTUnwrap(read(".claude/themes/utheme.json"))
        XCTAssertNotEqual(nord, tokyo)
        XCTAssertEqual(try claudeTheme()["name"] as? String, try XCTUnwrap(e.library.theme("tokyo-night")).name)
    }

    func testStyleIsKeptUntilEnabled() throws {
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["claude"]))
        try e.apply("nord")
        try e.setStyle("claude-code", "exact")
        XCTAssertNil(read(".claude/themes/utheme.json"), "nothing touched before enable")
        try e.enable("claude-code")
        XCTAssertEqual(try claudeTheme()["base"] as? String, "dark")
    }

    func testAnsiPicksTheNearestPaletteSlot() {
        let p = Palette(values: [
            "red": "#bf616a", "green": "#a3be8c", "yellow": "#ebcb8b", "blue": "#81a1c1",
            "magenta": "#b48ead", "cyan": "#88c0d0",
            "bright_red": "#bf616a", "bright_green": "#a3be8c", "bright_yellow": "#ebcb8b",
            "bright_blue": "#5e81ac", "bright_magenta": "#b48ead", "bright_cyan": "#8fbcbb",
            "accent": "#88c0d0", "deep": "#5e81ac", "near_red": "#c0606b", "background": "#2e3440",
        ])
        let r = TemplateRenderer(palette: p)
        XCTAssertEqual(r.render("{{ ansi accent }}"), "ansi:cyan")
        XCTAssertEqual(r.render("{{ ansi deep }}"), "ansi:blueBright")
        XCTAssertEqual(r.render("{{ ansi near_red }}"), "ansi:red", "a tie goes to the normal slot")
        XCTAssertEqual(r.render("{{ ansi missing }}"), "{{ ansi missing }}")
    }

    func testConfigStylesRoundTripAndFallBack() throws {
        var c = Config()
        c.styles = ["claude-code": "exact", "other": "x"]
        let back = Config.parse(try TOML.parse(c.serialized()))
        XCTAssertEqual(back.styles, c.styles)

        let info = AdapterInfo(id: "claude-code", name: "Claude Code", category: .cli, tier: .generated,
                               summary: "", platforms: ["macos"], manualSteps: nil, experimental: false,
                               styles: [AdapterStyle(id: "palette", summary: ""), AdapterStyle(id: "exact", summary: "")])
        XCTAssertEqual(back.style(for: info), "exact")
        var unknown = Config()
        unknown.styles = ["claude-code": "neon"]
        XCTAssertEqual(unknown.style(for: info), "palette", "unknown → the default")
        var plain = info
        plain.styles = []
        XCTAssertNil(Config().style(for: plain))
        XCTAssertFalse(Config().serialized().contains("[styles]"), "no table until something is chosen")
    }

    func testManifestStylesAreConsistent() throws {
        let dir = try XCTUnwrap(Resources.adaptersDir)
        let (adapters, problems) = ManifestAdapter.loadAll(from: dir)
        XCTAssertEqual(problems, [])
        let claude = try XCTUnwrap(adapters.first { $0.info.id == "claude-code" })
        XCTAssertEqual(claude.info.styles.map(\.id), ["palette", "exact"])
        for a in adapters {
            let ids = Set(a.info.styles.map(\.id))
            for f in a.tables("file") {
                if let s = f["style"]?.string { XCTAssertTrue(ids.contains(s), "\(a.info.id): file style \(s) not declared") }
            }
            // Every style must produce each output, or switching style would drop a file.
            let outputs = Set(a.tables("file").compactMap { $0["output"]?.string })
            for s in ids {
                let made = Set(a.tables("file").filter { $0["style"]?.string == nil || $0["style"]?.string == s }
                    .compactMap { $0["output"]?.string })
                XCTAssertEqual(made, outputs, "\(a.info.id) style \(s)")
            }
        }
        XCTAssertEqual(ManifestAdapter.styles([["id": .string("b")], ["id": .string("a"), "default": .bool(true)]]).map(\.id),
                       ["a", "b"])
    }
}
