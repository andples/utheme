import XCTest
@testable import UThemeCore

/// The theme arc's layout maths (ArcLayout): placement along the curve, fading, wrapping.
final class ArcLayoutTests: XCTestCase {
    let l = ArcLayout()

    func testApexIsUprightFullSizeAndOnTop() {
        let p = l.placement(0)
        XCTAssertEqual(p.x, 0); XCTAssertEqual(p.y, 0); XCTAssertEqual(p.angle, 0)
        XCTAssertEqual(p.scale, 1); XCTAssertEqual(p.opacity, 1)
        XCTAssertGreaterThan(p.z, l.placement(1).z)
    }

    func testNeighboursAreMirroredSmallerAndLowerAlongTheCurve() {
        for s in [0.5, 1, 2, 3.5] {
            let r = l.placement(s), left = l.placement(-s)
            XCTAssertEqual(r.x, -left.x, accuracy: 1e-9)
            XCTAssertEqual(r.y, left.y, accuracy: 1e-9)
            XCTAssertEqual(r.angle, -left.angle, accuracy: 1e-9)
            XCTAssertGreaterThan(r.x, 0); XCTAssertGreaterThan(r.y, 0); XCTAssertGreaterThan(r.angle, 0)
            XCTAssertLessThan(r.scale, 1)
            // On the circle round (0, radius).
            XCTAssertEqual(hypot(r.x, r.y - l.radius), l.radius, accuracy: 1e-6)
        }
        // Monotonic outward: further, lower, more tilted, smaller.
        var last = l.placement(0)
        for s in stride(from: 0.25, through: 3.7, by: 0.25) {
            let p = l.placement(s)
            XCTAssertGreaterThan(p.x, last.x); XCTAssertGreaterThan(p.y, last.y); XCTAssertGreaterThan(p.angle, last.angle)
            XCTAssertLessThanOrEqual(p.scale, last.scale); XCTAssertLessThanOrEqual(p.opacity, last.opacity)
            last = p
        }
    }

    func testScaleFloorsAndFadeEndsAtReach() {
        XCTAssertEqual(l.scale(20), l.minScale)
        XCTAssertEqual(l.opacity(l.fadeStart), 1)
        XCTAssertEqual(l.opacity(l.reach), 0, accuracy: 1e-9)
        XCTAssertEqual(l.opacity(-l.reach - 3), 0)
    }

    func testNeighbouringCardsDontOverlap() {
        // Arc distance between consecutive slots ≥ half of each card's width (+ the gap, roughly).
        for k in 0..<5 {
            let a = Double(k), b = Double(k + 1)
            let d = l.arcDistance(b) - l.arcDistance(a)
            XCTAssertGreaterThanOrEqual(d + 1e-9, l.cardWidth * (l.scale(a) + l.scale(b)) / 2 * 0.9)
        }
        // Continuous across the point where the scale floors.
        let x0 = (1 - l.minScale) / l.shrink
        XCTAssertEqual(l.arcDistance(x0 - 1e-7), l.arcDistance(x0 + 1e-7), accuracy: 1e-3)
    }

    func testWrapAndClamp() {
        XCTAssertEqual(ArcLayout.wrap(-1, 5), 4)
        XCTAssertEqual(ArcLayout.wrap(12, 5), 2)
        XCTAssertEqual(ArcLayout.wrap(3, 0), 0)
        // Few themes: no wrap, clamped, nothing drawn past the ends.
        XCTAssertFalse(l.wraps(count: 5))
        XCTAssertEqual(l.clamp(-2, count: 5), 0)
        XCTAssertEqual(l.clamp(9, count: 5), 4)
        XCTAssertEqual(l.visiblePositions(focus: 0, count: 5), [0, 1, 2, 3], "slot 4 is past reach")
        XCTAssertNil(l.index(at: -1, count: 5))
        // Many: wraps, each theme drawn at most once.
        XCTAssertTrue(l.wraps(count: 40))
        let vis = l.visiblePositions(focus: 0.4, count: 40)
        XCTAssertEqual(vis, Array(-3...4))
        XCTAssertEqual(Set(vis.compactMap { l.index(at: $0, count: 40) }).count, vis.count)
        XCTAssertEqual(l.index(at: -1, count: 40), 39)
        XCTAssertEqual(l.clamp(-7.5, count: 40), -7.5)
        XCTAssertEqual(l.visiblePositions(focus: 0, count: 0), [])
    }

    func testJumpGoesTheShortWayRound() {
        XCTAssertEqual(l.position(of: 39, near: 0, count: 40), -1)
        XCTAssertEqual(l.position(of: 2, near: 41, count: 40), 42)
        XCTAssertEqual(l.position(of: 3, near: 0, count: 5), 3, "no wrap: the index itself")
    }

    func testCrescentIsClosedSymmetricAndThickestAtTheApex() {
        let pts = l.crescent(above: 110, below: 120)
        XCTAssertGreaterThan(pts.count, 100)
        let minY = pts.map(\.y).min()!, maxY = pts.map(\.y).max()!
        XCTAssertEqual(minY, -110, accuracy: 1e-6, "outer edge over the apex")
        XCTAssertGreaterThan(maxY, 120, "tips hang below the apex")
        let xs = pts.map(\.x)
        XCTAssertEqual(xs.min()!, -xs.max()!, accuracy: 1e-6)
    }

    func testArcConfigDefaultsAndRoundTrip() throws {
        let d = Config.parse(try TOML.parse(""))
        XCTAssertEqual(d.arcHotkey, "ctrl+cmd+y")
        XCTAssertEqual(d.pickerStyle, "grid")
        var c = Config()
        c.arcHotkey = ""
        c.pickerStyle = "arc"
        let back = Config.parse(try TOML.parse(c.serialized()))
        XCTAssertEqual(back.arcHotkey, "", "empty turns the arc hotkey off and stays off")
        XCTAssertEqual(back.pickerStyle, "arc")
        XCTAssertEqual(Config.parse(try TOML.parse("picker_style = \"bogus\"")).pickerStyle, "grid")
    }
}
