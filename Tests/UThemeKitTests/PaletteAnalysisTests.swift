import XCTest
@testable import UThemeCore

/// Studio tricks: gamut edge, ΔE, clash rules, nudge apart, even out, shade strip.
final class PaletteAnalysisTests: XCTestCase {
    func testMaxChromaSitsOnTheGamutEdge() {
        for (L, h) in [(0.5, 30.0), (0.7, 140), (0.4, 265), (0.9, 100)] {
            let m = OKLCH.maxChroma(L: L, h: h)
            XCTAssertGreaterThan(m, 0.02)
            XCTAssertTrue(RGB.inGamut(OKLCH(L: L, C: m, h: h).lab), "edge itself is in gamut")
            XCTAssertFalse(RGB.inGamut(OKLCH(L: L, C: m + 0.01, h: h).lab), "just past it is not")
        }
        XCTAssertEqual(OKLCH.maxChroma(L: 0, h: 30), 0)
        XCTAssertEqual(OKLCH.maxChroma(L: 1, h: 30), 0)
        // Pure sRGB red is on the edge.
        let red = RGB(255, 0, 0).oklch
        XCTAssertEqual(red.maxChroma, red.C, accuracy: 0.003)
    }

    func testDeltaE() {
        XCTAssertEqual(PaletteAnalysis.deltaE(RGB(0, 0, 0), RGB(255, 255, 255)), 100, accuracy: 0.1)
        XCTAssertEqual(PaletteAnalysis.deltaE(RGB(10, 20, 30), RGB(10, 20, 30)), 0)
    }

    /// red ≈ magenta, bright_green = green, selection ≈ background.
    private func clashing() -> ThemeDraft {
        ThemeDraft(colors: [
            ("background", "#1a1b26"), ("foreground", "#c0caf5"),
            ("red", "#e0607a"), ("magenta", "#e0609a"), ("green", "#9ece6a"), ("bright_green", "#9ece6a"),
            ("yellow", "#e0af68"), ("blue", "#7aa2f7"), ("cyan", "#7dcfff"),
            ("selection", "#1c1d29"),
        ])
    }

    func testClashDetection() {
        let ids = Set(PaletteAnalysis.clashes(clashing().palette).map(\.id))
        XCTAssertTrue(ids.contains("red~magenta"))
        XCTAssertTrue(ids.contains("green~bright_green"))
        XCTAssertTrue(ids.contains("selection~background"))
        XCTAssertFalse(ids.contains("green~cyan"))
        XCTAssertFalse(ids.contains("blue~magenta"))
    }

    func testNudgeResolvesClashAndKeepsLocks() throws {
        var d = clashing()
        for c in PaletteAnalysis.clashes(d.palette) {
            let fix = try XCTUnwrap(PaletteAnalysis.nudge(c, in: d), c.id)
            XCTAssertFalse(fix.keys.contains("background"), "the background never moves")
            var probe = d
            for (k, v) in fix { probe.setColor(k, v) }
            XCTAssertFalse(PaletteAnalysis.clashes(probe.palette).contains { $0.id == c.id }, c.id)
        }
        // Locked: only the other key moves; both locked: no fix.
        d.locked = ["red"]
        let c = try XCTUnwrap(PaletteAnalysis.clashes(d.palette).first { $0.id == "red~magenta" })
        XCTAssertEqual(PaletteAnalysis.nudge(c, in: d).map { Array($0.keys) }, ["magenta"])
        d.locked = ["red", "magenta"]
        XCTAssertNil(PaletteAnalysis.nudge(c, in: d))
    }

    func testEvenOutFlattensLightness() {
        var d = clashing()
        XCTAssertGreaterThan(PaletteAnalysis.spread(.normal, in: d.palette), 5)
        for (k, v) in PaletteAnalysis.evenOut(.normal, .lightness, in: d) { d.setColor(k, v) }
        XCTAssertLessThan(PaletteAnalysis.spread(.normal, in: d.palette), 1.5)
        // Hues stay where they were.
        XCTAssertEqual(d.palette.color("blue")!.oklch.h, RGB(hex: "#7aa2f7")!.oklch.h, accuracy: 3)
    }

    func testEvenOutAnchorsOnLockedKeys() {
        var d = clashing()
        d.locked = ["blue"]
        let target = RGB(hex: "#7aa2f7")!.oklch.L
        let values = PaletteAnalysis.evenOut(.normal, .lightness, in: d)
        XCTAssertNil(values["blue"])
        for (k, v) in values { XCTAssertEqual(RGB(hex: v)!.oklch.L, target, accuracy: 0.01, k) }
    }

    func testShadeStrip() {
        let s = PaletteAnalysis.shades(of: RGB(hex: "#7aa2f7")!)
        XCTAssertEqual(s.lightness.count, 9)
        XCTAssertEqual(s.chroma.count, 5)
        let ls = s.lightness.map { $0.oklch.L }
        XCTAssertEqual(ls, ls.sorted())
        XCTAssertLessThan(s.chroma[0].oklch.C, 0.005)
        XCTAssertEqual(s.chroma[4].oklch.C, RGB(hex: "#7aa2f7")!.oklch.maxChroma, accuracy: 0.01)
    }
}
