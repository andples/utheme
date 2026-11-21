import XCTest
@testable import UThemeCore

/// Studio tricks: contrast targets (WCAG / APCA) and the light/dark twin.
final class ContrastFitTests: XCTestCase {
    func hex(_ s: String) -> RGB { RGB(hex: s)! }

    func builtinDraft(_ id: String) throws -> ThemeDraft {
        let t = try Theme.load(from: XCTUnwrap(Resources.themesDir).appendingPathComponent(id), origin: .builtin)
        return try ThemeDraft(theme: t)
    }

    // MARK: APCA

    func testAPCAKnownValues() {
        // apca-w3 0.1.9 reference values.
        XCTAssertEqual(APCA.lc(text: hex("#000000"), background: hex("#ffffff")), 106.04067, accuracy: 0.01)
        XCTAssertEqual(APCA.lc(text: hex("#ffffff"), background: hex("#000000")), -107.88473, accuracy: 0.01)
        XCTAssertEqual(APCA.lc(text: hex("#888888"), background: hex("#ffffff")), 63.056469, accuracy: 0.01)
        XCTAssertEqual(APCA.lc(text: hex("#ffffff"), background: hex("#888888")), -68.54146, accuracy: 0.01)
        XCTAssertEqual(APCA.lc(text: hex("#000000"), background: hex("#aaaaaa")), 58.146262, accuracy: 0.01)
        XCTAssertEqual(APCA.lc(text: hex("#aaaaaa"), background: hex("#000000")), -56.24113, accuracy: 0.01)
        XCTAssertEqual(APCA.lc(text: hex("#777777"), background: hex("#787878")), 0)
    }

    // MARK: solver

    func testSolverHitsTargetsAndKeepsHue() {
        let bg = hex("#1e1e2e")
        let start = OKLCH(L: 0.4, C: 0.12, h: 145)
        for metric in ContrastMetric.allCases {
            for target in metric == .wcag ? [3.0, 4.5, 7.0] : [45.0, 60.0, 75.0] {
                let c = ContrastFit.solve(start, against: bg, target: target, metric: metric, lighter: true)
                let got = ContrastFit.measure(text: c, on: bg, metric)
                XCTAssertGreaterThanOrEqual(got, target - 1e-9, "\(metric) \(target)")
                XCTAssertEqual(got, target, accuracy: ContrastFit.tolerance(metric), "\(metric) \(target)")
                XCTAssertLessThan(hueDistance(c.oklch.h, 145), 3)
            }
        }
        // Light background: darker.
        let light = ContrastFit.solve(OKLCH(L: 0.8, C: 0.1, h: 25), against: hex("#fafafa"), target: 4.5, metric: .wcag)
        XCTAssertLessThan(light.oklch.L, 0.8)
        XCTAssertEqual(light.contrast(with: hex("#fafafa")), 4.5, accuracy: 0.15)
        XCTAssertLessThan(hueDistance(light.oklch.h, 25), 3)
    }

    func testFitAllMeetsTargetsAndRespectsLocks() throws {
        var d = try builtinDraft("catppuccin")
        d.locked = ["red"]
        let red = d["red"]
        let t = ContrastTargets(metric: .wcag)
        let fitted = ContrastFit.fittedAll(d, t)
        XCTAssertEqual(fitted["red"], red, "a locked key stays")
        for row in ContrastFit.rows(fitted, t) where !row.locked {
            XCTAssertTrue(row.onTarget(.wcag), "\(row.key): \(row.current) vs \(row.target ?? 0)")
        }
        XCTAssertTrue(ContrastFit.rows(fitted, t).first { $0.key == "color1" }!.locked)
        // Fitting `color1` writes `red` (no override line); `cursor` writes bright_foreground.
        XCTAssertEqual(ContrastFit.editKey(for: "color1", in: d), "red")
        XCTAssertEqual(ContrastFit.editKey(for: "cursor", in: d), "bright_foreground")
        XCTAssertFalse(fitted.isOverridden("color2"))

        let apca = ContrastTargets(metric: .apca)
        let one = ContrastFit.fitted(d, key: "color4", apca)
        let row = ContrastFit.rows(one, apca).first { $0.key == "color4" }!
        XCTAssertEqual(row.current, 60, accuracy: 1.5)
        XCTAssertLessThan(hueDistance(one.palette.color("blue")!.oklch.h, d.palette.color("blue")!.oklch.h), 3)
    }

    // MARK: twin

    func testTwinFlipsModeKeepsHuesAndMeetsTargets() throws {
        let d = try builtinDraft("catppuccin")
        XCTAssertFalse(d.isLight)
        let t = ContrastTargets(metric: .wcag)
        let twin = ContrastFit.twin(of: d, targets: t)
        XCTAssertTrue(twin.isLight)
        XCTAssertTrue(twin.lightModeFile)
        XCTAssertNotEqual(twin.id, d.id)
        XCTAssertNil(twin.themeID)
        XCTAssertEqual(twin.meta.variantOf, "catppuccin")
        XCTAssertTrue(twin.name.hasSuffix(" Light"))
        XCTAssertGreaterThan(twin.palette.color("background")!.oklch.L, 0.9)
        for k in ["red", "green", "blue", "magenta", "accent"] {
            let a = d.palette.color(k)!.oklch, b = twin.palette.color(k)!.oklch
            XCTAssertLessThan(hueDistance(a.h, b.h), 4, k)
        }
        for row in ContrastFit.rows(twin, t) where row.target != nil && row.key != "selection" {
            XCTAssertTrue(row.passes() || row.onTarget(.wcag), "\(row.key) \(row.current)")
        }
        // And back: a dark twin of a light theme.
        let back = ContrastFit.twin(of: twin, targets: t)
        XCTAssertFalse(back.isLight)
        XCTAssertLessThan(back.palette.color("background")!.oklch.L, 0.3)
        XCTAssertEqual(ContrastFit.twinName("Foo Light", light: false), "Foo Dark")
    }
}
