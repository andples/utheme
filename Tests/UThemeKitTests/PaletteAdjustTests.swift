import XCTest
@testable import UThemeCore

/// The Studio's Adjust panel maths (PaletteAdjust).
final class PaletteAdjustTests: XCTestCase {
    /// A small dark draft: named colours only, so ANSI and brights are derived.
    func draft() -> ThemeDraft {
        ThemeDraft(colors: [
            ("accent", "#7aa2f7"), ("background", "#1a1b26"), ("foreground", "#c0caf5"),
            ("red", "#f7768e"), ("green", "#9ece6a"), ("yellow", "#e0af68"),
            ("blue", "#7aa2f7"), ("magenta", "#bb9af7"), ("cyan", "#7dcfff"),
        ])
    }

    func testIdentityAtZeroChangesNothing() {
        let d = draft()
        for s in PaletteAdjust.Scope.allCases {
            XCTAssertEqual(PaletteAdjust.adjust(d, .init(), scope: s), d)
        }
        XCTAssertEqual(PaletteAdjust.harmonize(d, amount: 0), d)
        XCTAssertEqual(PaletteAdjust.tintNeutrals(d, amount: 0), d)
    }

    func testHueRotateWrapsAndKeepsDerivedKeysDerived() {
        let d = draft()
        let out = PaletteAdjust.adjust(d, .init(hue: 350), scope: .all)
        let before = d.palette.rgb("red").oklch.h, after = out.palette.rgb("red").oklch.h
        XCTAssertLessThan(hueDistance(PaletteAdjust.wrap(before - 10), after), 2)
        // color1 follows red and bright_red is still mixed from it: no new lines.
        XCTAssertTrue(out.isDerived("color1"))
        XCTAssertTrue(out.isDerived("bright_red"))
        XCTAssertEqual(Set(out.colors.map(\.key)), Set(d.colors.map(\.key)))
        XCTAssertEqual(PaletteAdjust.wrap(-30), 330)
        XCTAssertEqual(PaletteAdjust.wrap(725), 5)
    }

    func testLockedKeysStayAndDerivedLocksArePinned() {
        var d = draft()
        d.locked = ["background", "color1"]
        let out = PaletteAdjust.adjust(d, .init(hue: 90, lightness: 0.05), scope: .all)
        XCTAssertEqual(out["background"], "#1a1b26")
        XCTAssertEqual(out.palette.color("color1"), d.palette.color("color1"))
        XCTAssertNotEqual(out.palette.color("red"), d.palette.color("red"))
    }

    func testScopes() {
        let d = draft()
        let k = PaletteAdjust.Knobs(lightness: 0.08)
        let neutrals = PaletteAdjust.adjust(d, k, scope: .neutrals)
        XCTAssertNotEqual(neutrals.palette.color("background"), d.palette.color("background"))
        XCTAssertEqual(neutrals.palette.color("red"), d.palette.color("red"))

        let ansi = PaletteAdjust.adjust(d, k, scope: .ansi)
        XCTAssertEqual(ansi.palette.color("background"), d.palette.color("background"))
        XCTAssertEqual(ansi.palette.color("accent"), d.palette.color("accent"))
        XCTAssertNotEqual(ansi.palette.color("color1"), d.palette.color("color1"))

        let bright = PaletteAdjust.adjust(d, k, scope: .bright)
        XCTAssertEqual(bright.palette.color("color1"), d.palette.color("color1"))
        XCTAssertNotEqual(bright.palette.color("color9"), d.palette.color("color9"))
        XCTAssertNotNil(bright["bright_red"])  // its source didn't move: it gets a line
        XCTAssertTrue(bright.isDerived("color9"))  // and color9 follows it
    }

    func testContrastStretchesFromBackground() {
        let d = draft()
        let out = PaletteAdjust.adjust(d, .init(contrast: 0.3), scope: .all)
        let bgL = d.palette.background.oklch.L
        XCTAssertGreaterThan(out.palette.foreground.oklch.L - bgL, d.palette.foreground.oklch.L - bgL)
        XCTAssertEqual(out.palette.background, d.palette.background)
    }

    func testHarmonizeIsCapped() {
        XCTAssertEqual(PaletteAdjust.harmonizedHue(0, toward: 100, amount: 1), 15, accuracy: 1e-9)
        XCTAssertEqual(PaletteAdjust.harmonizedHue(0, toward: 20, amount: 1), 10, accuracy: 1e-9)
        XCTAssertEqual(PaletteAdjust.harmonizedHue(10, toward: 300, amount: 1), 355, accuracy: 1e-9)  // wraps the short way
        XCTAssertEqual(PaletteAdjust.harmonizedHue(0, toward: 100, amount: 0.5), 7.5, accuracy: 1e-9)

        let d = draft()
        let out = PaletteAdjust.harmonize(d, amount: 1)
        let acc = d.palette.accent.oklch.h
        for k in ["red", "green", "yellow"] {
            let a = d.palette.rgb(k).oklch.h, b = out.palette.rgb(k).oklch.h
            XCTAssertLessThanOrEqual(hueDistance(a, b), 16, k)  // gamut mapping can nudge by a hair
            XCTAssertLessThanOrEqual(hueDistance(b, acc), hueDistance(a, acc) + 0.5, k)
        }
        XCTAssertEqual(out.palette.background, d.palette.background)
    }

    func testTintNeutralsMovesTowardAccentHue() {
        let d = draft()
        let out = PaletteAdjust.tintNeutrals(d, amount: 1)
        let bg = out.palette.background.oklch
        XCTAssertLessThan(hueDistance(bg.h, d.palette.accent.oklch.h), 20)
        XCTAssertEqual(out.palette.color("red"), d.palette.color("red"))
    }

    func testBrightsFromNormals() {
        let d = draft()
        let same = PaletteAdjust.brightsFromNormals(d, mode: .same, amount: 1)
        XCTAssertEqual(same.palette.color("color9"), d.palette.color("color1"))
        XCTAssertEqual(same.palette.color("color15"), d.palette.color("color7"))

        let lighter = PaletteAdjust.brightsFromNormals(d, mode: .lighter, amount: 1)
        XCTAssertGreaterThan(lighter.palette.rgb("color10").oklch.L, d.palette.rgb("color2").oklch.L + 0.05)

        // (A soft colour: vivid ones sit at the sRGB edge, where chroma is capped anyway.)
        let soft = RGB(hex: "#7d8a6a")!
        let a = PaletteAdjust.bright(from: soft, mode: .lighter, amount: 1, darkBackground: true)
        let b = PaletteAdjust.bright(from: soft, mode: .lighterMuted, amount: 1, darkBackground: true)
        XCTAssertLessThan(b.oklch.C, a.oklch.C)
        XCTAssertLessThan(PaletteAdjust.bright(from: soft, mode: .lighter, amount: 1, darkBackground: false).oklch.L, soft.oklch.L)

        var locked = d
        locked.locked = ["color9", "bright_green"]
        let l = PaletteAdjust.brightsFromNormals(locked, mode: .same, amount: 1)
        XCTAssertEqual(l.palette.color("color9"), d.palette.color("color9"))
        XCTAssertEqual(l.palette.color("bright_green"), d.palette.color("bright_green"))
    }

    func testCommentGrey() {
        let d = draft()
        let out = PaletteAdjust.setComment(d, lightness: 0.6)
        XCTAssertEqual(out.palette.rgb("color8").oklch.L, 0.6, accuracy: 0.01)
        XCTAssertNotNil(out["color8"])
        let dim = PaletteAdjust.setComment(d, lightness: 0.4)
        XCTAssertGreaterThan(PaletteAdjust.commentContrast(out.palette), PaletteAdjust.commentContrast(dim.palette))
    }
}
