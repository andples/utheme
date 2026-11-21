import XCTest
@testable import UThemeCore

/// Studio tricks (docs/STUDIO.md "Studio tricks"): shuffle, harmonies, paths, taste.
final class PaletteGenTests: XCTestCase {
    let base = ThemeRecipe(accent: RGB(0x89, 0xb4, 0xfa), secondary: RGB(0xf5, 0xc2, 0xe7), mode: .dark, intensity: 0.35)

    func testShuffleIsDeterministicWithSeed() {
        let a = PaletteGen.shuffle(base, wildness: 0.7, seed: 42)
        let b = PaletteGen.shuffle(base, wildness: 0.7, seed: 42)
        let c = PaletteGen.shuffle(base, wildness: 0.7, seed: 43)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(a.mode, base.mode)
    }

    func testWildnessZeroChangesNothing() {
        XCTAssertEqual(PaletteGen.shuffle(base, wildness: 0, seed: 7), base)
        let d = ThemeDraft(recipe: base)
        XCTAssertEqual(PaletteGen.shuffle(d, recipe: base, wildness: 0, seed: 7).draft, d)
    }

    func testWildnessBoundsTheHueWander() {
        let h0 = base.accent.oklch.h
        for seed in 0..<50 as Range<UInt64> {
            let r = PaletteGen.shuffle(base, wildness: 0.1, seed: seed)
            XCTAssertLessThan(hueDistance(r.accent.oklch.h, h0), 18 + 3, "seed \(seed)")
        }
    }

    func testLocksSurviveShuffle() {
        var d = ThemeDraft(recipe: base)
        d.set("background", "#123456")
        d.set("red", "#ff0000")
        d.locked = ["background", "red"]
        for seed in 0..<10 as Range<UInt64> {
            let out = PaletteGen.shuffle(d, recipe: base, wildness: 1, seed: seed).draft
            XCTAssertEqual(out["background"], "#123456")
            XCTAssertEqual(out["red"], "#ff0000")
        }
        let path = PaletteGen.applyPath(d, recipe: base, shift: 40)
        XCTAssertEqual(path["background"], "#123456")
        XCTAssertEqual(path["red"], "#ff0000")
        XCTAssertNotEqual(path["green"], ThemeDraft(recipe: base)["green"])
    }

    func testHarmonyAngles() {
        let a = base.accent.oklch
        let expect: [PaletteGen.Harmony: [Double]] = [
            .analogous: [30, 330], .complementary: [180], .splitComplementary: [150, 210],
            .triadic: [120, 240], .tetradic: [90, 180],
        ]
        for (h, offsets) in expect {
            let dots = PaletteGen.harmony(h, accent: base.accent)
            XCTAssertEqual(dots.count, offsets.count)
            for (dot, off) in zip(dots, offsets) {
                // 8-bit rounding and gamut mapping move the hue a little.
                XCTAssertLessThan(hueDistance(dot.oklch.h, (a.h + off).truncatingRemainder(dividingBy: 360)), 3, "\(h) \(off)")
            }
        }
        let r = PaletteGen.applying(.complementary, to: base)
        XCTAssertNotNil(r.secondary)
        XCTAssertNil(r.tertiary)
        XCTAssertEqual(r.accent, base.accent)
    }

    func testPathEndpointsEqualAnchors() {
        let anchors = [OKLCH(L: 0.7, C: 0.15, h: 20), OKLCH(L: 0.8, C: 0.05, h: 140), OKLCH(L: 0.6, C: 0.2, h: 300)]
        let p = PaletteGen.path(anchors, count: 6)
        XCTAssertEqual(p.count, 6)
        for (got, want) in [(p[0], anchors[0]), (p[5], anchors[2])] {
            XCTAssertEqual(got.L, want.L, accuracy: 1e-9)
            XCTAssertEqual(got.C, want.C, accuracy: 1e-9)
            XCTAssertEqual(hueDistance(got.h, want.h), 0, accuracy: 1e-9)
        }
        // The shift rotates every point.
        let shifted = PaletteGen.path(anchors, count: 6, shift: 90)
        for (a, b) in zip(p, shifted) { XCTAssertEqual(hueDistance(a.h + 90, b.h), 0, accuracy: 1e-9) }
        // Short way round: 350° → 10° passes 0°, not 180°.
        let wrap = PaletteGen.path([OKLCH(L: 0.7, C: 0.1, h: 350), OKLCH(L: 0.7, C: 0.1, h: 10)], count: 3)
        XCTAssertLessThan(hueDistance(wrap[1].h, 0), 1e-6)
    }

    func testTasteDriftsTowardLikes() {
        var taste = PaletteGen.Taste()
        for _ in 0..<4 { taste.like(ThemeRecipe(accent: RGB(oklch: OKLCH(L: 0.7, C: 0.14, h: 145)))) }
        XCTAssertEqual(taste.mean!.accent.h, 145, accuracy: 1)
        func meanDistance(_ t: PaletteGen.Taste) -> Double {
            (0..<200 as Range<UInt64>).map { hueDistance(PaletteGen.shuffle(base, wildness: 1, taste: t, seed: $0).accent.oklch.h, 145) }
                .reduce(0, +) / 200
        }
        XCTAssertLessThan(meanDistance(taste), meanDistance(PaletteGen.Taste()) - 15)
    }
}
