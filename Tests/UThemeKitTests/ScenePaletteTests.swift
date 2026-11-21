import XCTest
@testable import UThemeCore
import UThemeKit

/// The large live preview's role mapping (docs/NEXT.md track C): every bundled theme gives
/// readable chrome, light themes stay light, greys get graphite, and missing keys don't break it.
final class ScenePaletteTests: XCTestCase {
    func bundled() throws -> [Theme] {
        let dir = try XCTUnwrap(Resources.themesDir)
        let ids = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }.sorted()
        XCTAssertGreaterThan(ids.count, 20)
        return try ids.map { try Theme.load(from: dir.appendingPathComponent($0), origin: .builtin) }
    }

    func testEveryBundledThemeIsReadable() throws {
        for t in try bundled() {
            let s = ScenePalette(theme: t)
            XCTAssertGreaterThanOrEqual(s.text.contrast(with: s.background), ThemeCheck.foregroundContrast, "\(t.id) text on background")
            XCTAssertGreaterThanOrEqual(s.text.contrast(with: s.surface), 4.0, "\(t.id) text on surface")
            XCTAssertGreaterThanOrEqual(s.dimText.contrast(with: s.surface), ScenePalette.dimTextContrast, "\(t.id) dim text on surface")
            XCTAssertGreaterThanOrEqual(s.dimText.contrast(with: s.background), ScenePalette.dimTextContrast, "\(t.id) dim text on background")
            XCTAssertGreaterThanOrEqual(s.onAccent.contrast(with: s.accent), ScenePalette.onAccentContrast, "\(t.id) text on accent")
            XCTAssertEqual(s.ansi.count, 16)
            XCTAssertEqual(s.isLight, t.isLight)
            // The accent is the one the accent adapter would set.
            XCTAssertEqual(s.macAccent.name, MacSystem.accent(for: t.palette, override: t.meta.accent).name, t.id)
        }
    }

    func testReadsKeysLikeTheIntegrations() throws {
        let t = try XCTUnwrap(try bundled().first { $0.id == "tokyo-night" })
        let s = ScenePalette(theme: t)
        let p = t.palette
        XCTAssertEqual(s.background, p.rgb("background"))
        XCTAssertEqual(s.surface, p.rgb("dark_background"))   // Zen's sidebar, tmux's status line
        XCTAssertEqual(s.comment, p.rgb("muted"))             // VS Code's comments and line numbers
        XCTAssertEqual(s.selection, p.rgb("selection_background"))
        XCTAssertEqual(s.onAccent, p.rgb("background"))       // VS Code button.foreground, tmux current window
        XCTAssertEqual(s.ansi, (0..<16).map { p.rgb("color\($0)") })
        XCTAssertEqual(s.cursor, p.rgb("bright_foreground"))
        XCTAssertEqual(s.macAccent.name, "blue")
        XCTAssertEqual(s.macAccentColor, RGB(0x0a, 0x84, 0xff))  // dark appearance variant
    }

    func testLightThemes() throws {
        let light = try bundled().filter(\.isLight)
        XCTAssertFalse(light.isEmpty)
        for t in light {
            let s = ScenePalette(theme: t)
            XCTAssertTrue(s.isLight)
            XCTAssertGreaterThan(s.background.luminance, s.text.luminance, t.id)
            XCTAssertEqual(s.macAccentColor, s.macAccent.light, t.id)
        }
    }

    func testNearMonochromeGetsGraphite() throws {
        for id in ["vantablack", "white"] {
            let t = try XCTUnwrap(try bundled().first { $0.id == id })
            let s = ScenePalette(theme: t)
            XCTAssertEqual(s.macAccent.name, "graphite", id)
            XCTAssertGreaterThanOrEqual(s.onAccent.contrast(with: s.accent), ScenePalette.onAccentContrast, id)
        }
    }

    func testOverrideWins() {
        let p = Palette.resolve(raw: ["background": "#101010", "foreground": "#eeeeee", "accent": "#7aa2f7"])
        XCTAssertEqual(ScenePalette(palette: p).macAccent.name, "blue")
        XCTAssertEqual(ScenePalette(palette: p, accentOverride: "pink").macAccent.name, "pink")
        XCTAssertEqual(ScenePalette(palette: p, accentOverride: "auto").macAccent.name, "blue")
    }

    func testMissingOptionalKeys() {
        // Only the two required colours: everything else comes from Omarchy's fallbacks.
        for raw in [["background": "#202020", "foreground": "#d0d0d0"],
                    ["background": "#fafafa", "foreground": "#303030"],
                    ["color0": "#000000", "color7": "#aaaaaa"]] {
            let s = ScenePalette(palette: Palette.resolve(raw: raw))
            XCTAssertEqual(s.ansi.count, 16)
            XCTAssertGreaterThanOrEqual(s.dimText.contrast(with: s.surface), ScenePalette.dimTextContrast, "\(raw)")
            XCTAssertGreaterThanOrEqual(s.onAccent.contrast(with: s.accent), ScenePalette.onAccentContrast, "\(raw)")
        }
    }

    func testTextOnAccentFallsBackToBlackOrWhite() {
        // Accent as dark as the background: background text can't read on it.
        let p = Palette.resolve(raw: ["background": "#1a1a1a", "foreground": "#eeeeee", "accent": "#222244"])
        let s = ScenePalette(palette: p)
        XCTAssertEqual(s.onAccent, RGB(0xff, 0xff, 0xff))
    }
}
