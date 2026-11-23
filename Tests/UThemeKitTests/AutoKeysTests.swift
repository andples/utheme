import XCTest
@testable import UThemeCore

/// Simple mode's auto keys (docs/STUDIO.md "Simple mode: core and auto keys").
final class AutoKeysTests: XCTestCase {
    let darkCore: [String: String] = [
        "background": "#1a1b26", "foreground": "#c0caf5", "accent": "#7aa2f7", "muted": "#565f89",
        "selection": "#283457", "red": "#f7768e", "yellow": "#e0af68", "green": "#9ece6a",
        "cyan": "#7dcfff", "blue": "#7aa2f7", "magenta": "#bb9af7",
    ]
    let lightCore: [String: String] = [
        "background": "#eff1f5", "foreground": "#4c4f69", "accent": "#1e66f5", "muted": "#8c8fa1",
        "selection": "#ccd0da", "red": "#d20f39", "yellow": "#df8e1d", "green": "#40a02b",
        "cyan": "#04a5e5", "blue": "#1e66f5", "magenta": "#8839ef",
    ]

    func rgb(_ m: [String: String]) -> [String: RGB] { m.compactMapValues { RGB(hex: $0) } }

    func testEveryAutoKeyIsValidHexAndBrightsDiffer() {
        XCTAssertEqual(AutoKeys.core.count, 11)
        XCTAssertEqual(Set(AutoKeys.autoable).intersection(AutoKeys.core), [])
        for (core, light) in [(darkCore, false), (lightCore, true)] {
            let out = AutoKeys.compute(core: rgb(core), light: light)
            XCTAssertEqual(Set(out.keys), Set(AutoKeys.autoable), "light \(light)")
            for (k, v) in out {
                XCTAssertNotNil(RGB(hex: v), k)
                XCTAssertTrue(v.hasPrefix("#") && v.count == 7, k)
            }
            for h in ["red", "yellow", "green", "cyan", "blue", "magenta"] {
                XCTAssertNotEqual(out["bright_\(h)"], core[h], "bright_\(h) light \(light)")
            }
            XCTAssertEqual(out, AutoKeys.compute(core: rgb(core), light: light), "deterministic")
        }
    }

    func testDirectionsSuitTheMode() throws {
        let d = AutoKeys.compute(core: rgb(darkCore), light: false)
        let bgL = try XCTUnwrap(RGB(hex: darkCore["background"]!)).oklch.L
        XCTAssertLessThan(RGB(hex: d["darker_background"]!)!.oklch.L, RGB(hex: d["dark_background"]!)!.oklch.L)
        XCTAssertLessThan(RGB(hex: d["dark_background"]!)!.oklch.L, bgL)
        XCTAssertGreaterThan(RGB(hex: d["lighter_background"]!)!.oklch.L, bgL)
        let fgL = RGB(hex: darkCore["foreground"]!)!.oklch.L
        XCTAssertGreaterThan(RGB(hex: d["bright_foreground"]!)!.oklch.L, fgL)
        XCTAssertLessThan(RGB(hex: d["dark_foreground"]!)!.oklch.L, fgL)

        let l = AutoKeys.compute(core: rgb(lightCore), light: true)
        let lbg = RGB(hex: lightCore["background"]!)!.oklch.L
        XCTAssertLessThan(RGB(hex: l["lighter_background"]!)!.oklch.L, lbg, "toward the (dark) foreground")
        XCTAssertLessThan(RGB(hex: l["bright_foreground"]!)!.oklch.L, RGB(hex: lightCore["foreground"]!)!.oklch.L)
        // Readable text on the selection.
        let sel = RGB(hex: lightCore["selection"]!)!
        XCTAssertGreaterThanOrEqual(RGB(hex: l["selection_foreground"]!)!.contrast(with: sel), 4.4)
        // Orange sits between red and yellow in hue; brown is darker than orange.
        let o = RGB(hex: l["orange"]!)!.oklch, r = RGB(hex: lightCore["red"]!)!.oklch, y = RGB(hex: lightCore["yellow"]!)!.oklch
        XCTAssertLessThan(hueDistance(o.h, r.h), hueDistance(r.h, y.h))
        XCTAssertLessThan(hueDistance(o.h, y.h), hueDistance(r.h, y.h))
        XCTAssertLessThan(RGB(hex: l["brown"]!)!.oklch.L, o.L)
    }

    func testDraftRecomputeKeepsLocksAndManualKeys() {
        var d = ThemeDraft(colors: darkCore.map { ($0.key, $0.value) })
        d.set("brown", "#123456")
        d.autoKeys = Set(AutoKeys.autoable)
        d.locked = ["orange"]
        d.makeManual(["brown"])
        d.recomputeAuto()
        XCTAssertNil(d["orange"], "locked: never recomputed")
        XCTAssertEqual(d["brown"], "#123456", "manual: kept")
        XCTAssertEqual(d["dark_background"], AutoKeys.compute(d.palette)["dark_background"])
        // A core edit moves the auto keys.
        let before = d["bright_red"]
        d.setColor("red", "#ff0000")
        d.recomputeAuto()
        XCTAssertNotEqual(d["bright_red"], before)
    }

    func testNewDraftsStartAutoAndTheSetSurvivesSaving() throws {
        let d = ThemeDraft(recipe: ThemeRecipe(accent: RGB(0xe0, 0x6c, 0x75), name: "Auto Test"))
        XCTAssertEqual(d.autoKeys, Set(AutoKeys.autoable))
        XCTAssertEqual(d["lighter_background"], AutoKeys.compute(d.palette)["lighter_background"])
        let toml = try XCTUnwrap(d.uthemeToml)
        XCTAssertTrue(toml.contains("[studio]\nauto = [\"dark_background\""), toml)
        XCTAssertTrue(toml.contains("[maker]"), "other tables survive")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-auto-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: dir) }
        var e = d
        e.makeManual(["brown"])
        try e.write(to: dir)
        let back = try ThemeDraft(directory: dir)
        XCTAssertEqual(back.autoKeys, Set(AutoKeys.autoable).subtracting(["brown"]))
        XCTAssertEqual(back.uthemeToml, e.uthemeToml, "unchanged: written back byte for byte")
        // The theme library ignores the table.
        XCTAssertEqual(try Theme.load(from: dir, origin: .user).meta.name, "Auto Test")
    }

    func testExistingThemesOpenManual() throws {
        let t = try Theme.load(from: XCTUnwrap(Resources.themesDir).appendingPathComponent("tokyo-night"), origin: .builtin)
        let d = try ThemeDraft(theme: t)
        XCTAssertEqual(d.autoKeys, [])
        XCTAssertEqual(d.uthemeToml, try ThemeDraft(theme: t).uthemeToml)
        var all = d
        all.makeAuto(AutoKeys.autoable + ["background"])
        XCTAssertFalse(all.autoKeys.contains("background"), "core keys are never auto")
        XCTAssertEqual(all["orange"], AutoKeys.compute(all.palette)["orange"])
    }
}
