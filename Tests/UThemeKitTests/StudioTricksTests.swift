import XCTest
@testable import UThemeCore

/// Studio tricks (docs/STUDIO.md): vision simulation, merge flags, the hover pair and the role map.
final class StudioTricksTests: XCTestCase {
    let samples = [RGB(255, 0, 0), RGB(0, 255, 0), RGB(0, 0, 255), RGB(0x1e, 0x1e, 0x2e), RGB(0xf3, 0x8b, 0xa8), RGB(255, 255, 255)]

    func testNormalIsIdentity() {
        for c in samples { XCTAssertEqual(VisionMode.normal.simulate(c), c) }
        let p = Palette(values: ["background": "#112233", "mode": "dark"])
        XCTAssertEqual(VisionMode.normal.simulate(p), p)
    }

    func testGrayscaleHasEqualChannels() {
        for c in samples {
            let g = VisionMode.grayscale.simulate(c)
            XCTAssertEqual(g.r, g.g); XCTAssertEqual(g.g, g.b)
        }
        XCTAssertEqual(VisionMode.grayscale.simulate(RGB(255, 255, 255)), RGB(255, 255, 255))
    }

    func testKnownProtanSample() {
        // Machado 2009 protanopia on pure red: linear (0.1523, 0.1145, 0) → sRGB ≈ (109, 95, 0).
        let s = VisionMode.protanopia.simulate(RGB(255, 0, 0))
        XCTAssertEqual(Int(s.r), 109, accuracy: 1)
        XCTAssertEqual(Int(s.g), 95, accuracy: 1)
        XCTAssertEqual(Int(s.b), 0, accuracy: 1)
        // White and black stay put for the dichromacies (each row sums to 1).
        for m in [VisionMode.protanopia, .deuteranopia, .tritanopia] {
            XCTAssertEqual(m.simulate(RGB(255, 255, 255)), RGB(255, 255, 255), m.rawValue)
            XCTAssertEqual(m.simulate(RGB(0, 0, 0)), RGB(0, 0, 0), m.rawValue)
        }
    }

    func testPaletteSimulationKeepsNonColours() {
        let p = Palette(values: ["red": "#ff0000", "mode": "light", "empty": ""])
        let s = VisionMode.deuteranopia.simulate(p)
        XCTAssertEqual(s["mode"], "light")
        XCTAssertEqual(s["empty"], "")
        XCTAssertNotEqual(s["red"], "#ff0000")
    }

    func testMergeDetection() {
        // A typical red and green that deuteranopes confuse.
        let p = Palette(values: ["red": "#d0473d", "green": "#5f9e3a", "color1": "#d0473d", "color2": "#5f9e3a",
                                 "blue": "#3d6fd0", "magenta": "#c040c0"])
        XCTAssertTrue(VisionMode.normal.merges(in: p).isEmpty)
        let merged = VisionMode.deuteranopia.merges(in: p).map { "\($0.a)/\($0.b)" }
        XCTAssertTrue(merged.contains("red/green"), "\(merged)")
        XCTAssertTrue(merged.contains("color1/color2"), "\(merged)")
        // Pairs already the same colour aren't the vision's doing.
        let same = Palette(values: ["red": "#808080", "green": "#808080"])
        XCTAssertTrue(VisionMode.protanopia.merges(in: same).isEmpty)
    }

    func testHoverPairOnText() {
        // A 20×20 background with a 2-pixel foreground stroke down the middle.
        let bg = RGB(0x10, 0x10, 0x10), fg = RGB(0xe0, 0xe0, 0xe0)
        var px: [UInt8] = []
        for _ in 0..<20 { for x in 0..<20 { let c = (x == 10 || x == 11) ? fg : bg; px += [c.r, c.g, c.b, 255] } }
        let bitmap = SceneBitmap(width: 20, height: 20, rgba: px)
        let pick = ScenePick(scene: ScenePalette(palette: Palette(values: ["background": bg.hex, "foreground": fg.hex])))
        let pair = try! XCTUnwrap(pick.pair(at: 10, 10, in: bitmap, radius: 6))
        XCTAssertEqual(pair.fg, fg); XCTAssertEqual(pair.bg, bg)
        XCTAssertTrue(pair.fgKeys.contains("foreground")); XCTAssertTrue(pair.bgKeys.contains("background"))
        XCTAssertEqual(pair.grade, .aaa)
        XCTAssertEqual(ScenePair.grade(4.6), .aa)
        XCTAssertEqual(ScenePair.grade(3.2), .large)
        XCTAssertEqual(ScenePair.grade(2), .fail)
    }

    func testRoleMapKeysAndApps() throws {
        let keys = Set(StudioRoles.keys)
        let adapters = try XCTUnwrap(Resources.root).appendingPathComponent("adapters")
        for (key, uses) in RoleMap.table {
            XCTAssertTrue(keys.contains(key), "\(key) isn't a Studio key")
            XCTAssertFalse(uses.isEmpty, key)
            for u in uses {
                XCTAssertTrue(FileManager.default.fileExists(atPath: adapters.appendingPathComponent(u.app).path), "\(u.app) isn't a bundled adapter")
                XCTAssertNotNil(RoleMap.appNames[u.app], u.app)
            }
        }
        XCTAssertEqual(RoleMap.uses(of: "blue").first?.app, "zed")
        XCTAssertNotNil(RoleMap.table["color4"])
    }
}
