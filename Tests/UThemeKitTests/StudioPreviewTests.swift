import XCTest
@testable import UThemeCore
import UThemeKit

/// Studio phase 2 (docs/STUDIO.md "Everywhere previews"): ANSI 16 overrides written only
/// when changed (owner's answer Q2), the Files view with diffs and the style toggle, and
/// "what is this?" picking on the canvas.
final class StudioPreviewTests: XCTestCase {
    var home: URL!
    var paths: Paths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-studio2-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func builtin(_ id: String) throws -> Theme {
        try Theme.load(from: XCTUnwrap(Resources.themesDir).appendingPathComponent(id), origin: .builtin)
    }

    func bundledIDs() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(Resources.themesDir).path)
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    // MARK: Q2: color0–15 only when changed

    func testANSIOverridesAreWrittenOnlyWhenChanged() throws {
        var d = ThemeDraft(colors: [("background", "#101010"), ("foreground", "#e0e0e0"), ("red", "#cc3333")])
        XCTAssertEqual(d.derivedValue(of: "color1"), "#cc3333")
        XCTAssertEqual(d.overriddenANSI, [])

        // Setting it to what it derives to writes nothing.
        d.setColor("color1", "#CC3333")
        XCTAssertFalse(d.isOverridden("color1"))
        XCTAssertFalse(d.colorsToml.contains("color1"))

        // A real change writes the line, last, and it's flagged.
        d.setColor("color1", "#ff0000")
        XCTAssertTrue(d.isOverridden("color1"))
        XCTAssertEqual(d.overriddenANSI, ["color1"])
        XCTAssertTrue(d.colorsToml.hasSuffix("color1 = \"#ff0000\"\n"))
        XCTAssertEqual(d.palette["color1"], "#ff0000")
        // The override wins over the named colour; the derived value is still known.
        d.set("red", "#aa2222")
        XCTAssertEqual(d.palette["color1"], "#ff0000")
        XCTAssertEqual(d.derivedValue(of: "color1"), "#aa2222")

        // Dragging it back onto the derived value drops the line again.
        d.setColor("color1", "#aa2222")
        XCTAssertFalse(d.isOverridden("color1"))
        d.setColor("color9", "#123456")
        d.resetToDerived("color9")
        XCTAssertEqual(d.overriddenANSI, [])
        XCTAssertEqual(d.palette["color9"], d.derivedValue(of: "color9"))

        // Named keys are written even when equal to the derived value (unchanged rule).
        d.setColor("bright_red", try XCTUnwrap(d.palette["bright_red"]))
        XCTAssertFalse(d.isDerived("bright_red"))
    }

    func testBundledOverridesAreKeptAndFlagged() throws {
        // A theme that ships color lines keeps them byte for byte (round trip unchanged)
        // and the Studio shows them as overridden.
        for id in try bundledIDs() {
            let d = try ThemeDraft(theme: builtin(id))
            let text = try String(contentsOf: XCTUnwrap(Resources.themesDir).appendingPathComponent(id).appendingPathComponent("colors.toml"), encoding: .utf8)
            for k in ThemeDraft.ansiKeys {
                let inFile = Palette.parseRaw(text).values.contains { $0.0 == k }
                XCTAssertEqual(d.isOverridden(k), inFile, "\(id) \(k)")
            }
        }
    }

    // MARK: dry run and Files view

    func testPlanDraftLeavesNoScratchFolder() throws {
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["ghostty"]))
        var d = try ThemeDraft(theme: builtin("nord"))
        d.set("background", "#0a0b0c")
        _ = try e.plan(draft: d, everyAdapter: true)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: paths.studioDir.path)) ?? []
        XCTAssertEqual(left, [], "a dry run must not look like an unsaved draft")
        XCTAssertTrue(ThemeDraft.autosaved(paths: paths).isEmpty)
    }

    func testStylePreviewDoesNotTouchConfig() throws {
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["claude"]))
        try e.updateConfig { $0.adapters = ["claude-code": true] }
        let configBefore = try String(contentsOf: paths.configFile, encoding: .utf8)
        let d = try ThemeDraft(theme: builtin("nord"))

        func claude(_ styles: [String: String]) throws -> (StudioIntegration, String) {
            let all = try e.studioFiles(draft: d, styles: styles)
            let c = try XCTUnwrap(all.first { $0.adapter == "claude-code" })
            return (c, try XCTUnwrap(c.files.first { $0.path == "claude.json" }?.text))
        }
        let (palette, pText) = try claude([:])
        XCTAssertEqual(palette.style, "palette")
        XCTAssertEqual(palette.configuredStyle, "palette")
        XCTAssertEqual(palette.styles.map(\.id), ["palette", "exact"])
        XCTAssertTrue(pText.contains("dark-ansi"))

        let (exact, eText) = try claude(["claude-code": "exact"])
        XCTAssertEqual(exact.style, "exact")
        XCTAssertEqual(exact.configuredStyle, "palette", "the setting is unchanged")
        XCTAssertFalse(eText.contains("dark-ansi"))
        XCTAssertEqual(try String(contentsOf: paths.configFile, encoding: .utf8), configBefore)
        XCTAssertEqual(e.config.styles, [:])
    }

    func testStudioFilesDiffAgainstLiveAndSaved() throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".config/ghostty"), withIntermediateDirectories: true)
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["ghostty"]))
        try e.updateConfig { $0.adapters = ["ghostty": true] }

        var d = try ThemeDraft(theme: builtin("nord"))
        var list = try e.studioFiles(draft: d)
        XCTAssertEqual(list.map(\.adapter), ["ghostty"], "enabled only by default")
        var conf = try XCTUnwrap(list[0].files.first { $0.path == "ghostty.conf" })
        XCTAssertNil(conf.live, "nothing applied yet")
        XCTAssertEqual(conf.saved, "", "unchanged from the saved theme")

        // After applying nord, the live file matches; an edit shows in both diffs.
        try e.apply("nord")
        d.set("background", "#0a0b0c")
        list = try e.studioFiles(draft: d)
        conf = try XCTUnwrap(list[0].files.first { $0.path == "ghostty.conf" })
        let saved = try XCTUnwrap(conf.saved)
        XCTAssertTrue(saved.contains("+ background = #0a0b0c"), saved)
        XCTAssertTrue(saved.contains("- background = #2e3440"), saved)
        XCTAssertTrue(try XCTUnwrap(conf.live).contains("+ background = #0a0b0c"))
        XCTAssertFalse(conf.lines(containing: RGB(hex: "#0A0B0C")!).isEmpty)

        // Every integration on request, enabled first; a new draft has no saved version.
        let every = try e.studioFiles(draft: ThemeDraft(recipe: ThemeRecipe(accent: RGB(hex: "#e06c75")!)), everyAdapter: true)
        XCTAssertGreaterThan(every.count, 5)
        XCTAssertEqual(every.first?.adapter, "ghostty")
        XCTAssertTrue(every.flatMap(\.files).allSatisfy { $0.saved == nil })
    }

    func testLinesContainingFindsHexAndRGBForms() {
        let f = StudioFile(path: "x", text: "a = #7AA2F7\nb = 7aa2f7\nc = rgb(122, 162, 247)\nd = 122,162,247\ne = #000000")
        XCTAssertEqual(f.lines(containing: RGB(0x7a, 0xa2, 0xf7)), [0, 1, 2, 3])
    }

    // MARK: picking keys on the canvas

    func testEveryKeyColourPicksItsKey() throws {
        for id in try bundledIDs() {
            let scene = ScenePalette(theme: try builtin(id))
            let pick = ScenePick(scene: scene)
            for k in StudioRoles.keys {
                guard let c = scene.palette.color(k) else { continue }
                XCTAssertTrue(pick.keys(for: c).contains(k), "\(id): \(k)")
            }
            XCTAssertFalse(pick.keys(for: scene.dimText).isEmpty, "\(id): dim text")
            XCTAssertFalse(pick.keys(for: scene.macAccentColor).isEmpty, "\(id): the macOS accent")
        }
    }

    func testContextOrdersTerminalSlotsFirst() throws {
        let scene = ScenePalette(theme: try builtin("tokyo-night"))
        let pick = ScenePick(scene: scene)
        let blue = scene.palette.rgb("blue")
        XCTAssertEqual(pick.keys(for: blue, context: .app).first, pick.keys(for: blue).first)
        XCTAssertFalse(ThemeDraft.ansiKeys.contains(pick.keys(for: blue, context: .app).first ?? ""))
        XCTAssertTrue(ThemeDraft.ansiKeys.contains(pick.keys(for: blue, context: .terminal).first ?? ""))
        XCTAssertEqual(pick.keys(for: RGB(1, 2, 3)), [])
    }

    func testBitmapPickAndVeil() {
        // 10×10 of background with a 1-pixel "glyph" line of red at x = 5 and an
        // anti-aliased rim at x = 4.
        let bg = RGB(0x10, 0x10, 0x10), red = RGB(0xcc, 0x33, 0x33), rim = RGB(0x6e, 0x22, 0x22)
        var px = [UInt8]()
        for _ in 0..<10 {
            for x in 0..<10 {
                let c = x == 5 ? red : x == 4 ? rim : bg
                px += [c.r, c.g, c.b, 255]
            }
        }
        let b = SceneBitmap(width: 10, height: 10, rgba: px)
        XCTAssertEqual(b.pick(x: 5, y: 5, among: [bg, red]), red, "on the glyph")
        XCTAssertEqual(b.pick(x: 1, y: 5, among: [bg, red]), bg, "on the fill")
        XCTAssertEqual(b.pick(x: 4, y: 5, among: [bg, red]), red, "the rim picks the thin thing")
        XCTAssertNil(b.pick(x: 20, y: 5, among: [bg, red]))
        // Off by one from rounding still matches.
        XCTAssertEqual(b.pick(x: 5, y: 5, among: [RGB(0xcd, 0x33, 0x32)]), RGB(0xcd, 0x33, 0x32))

        let v = b.veil(except: red, alpha: 100)
        XCTAssertEqual(v.matched, 10)
        XCTAssertEqual(v.rgba[(5 * 10 + 5) * 4 + 3], 0)
        XCTAssertEqual(v.rgba[(5 * 10 + 1) * 4 + 3], 100)
        XCTAssertEqual(b.veil(except: [red, rim]).matched, 20)

        // A key's colours include the roles made from it (the macOS accent from accent).
        let scene = ScenePalette(palette: Palette.resolve(raw: ["background": "#101010", "foreground": "#e0e0e0", "accent": "#e06c75"]))
        let pick = ScenePick(scene: scene)
        XCTAssertTrue(pick.colors(of: "accent").contains(scene.accent))
        XCTAssertTrue(pick.colors(of: "accent").contains(scene.macAccentColor))
    }
}
