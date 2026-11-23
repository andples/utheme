import XCTest
@testable import UThemeCore

/// The theme switch transition's timeline and wipe geometry (TransitionTimeline.swift).
final class TransitionTests: XCTestCase {
    func testStartsAndEndsInvisible() {
        for style in TransitionStyle.allCases {
            let tl = TransitionTimeline(style: style)
            for t in [0.0, 1.0] {
                let f = tl.frame(at: t)
                XCTAssertEqual(f.cover, 0, accuracy: 1e-9, "\(style) cover at \(t)")
                XCTAssertEqual(f.backdrop, 0, accuracy: 1e-9, "\(style) backdrop at \(t)")
                XCTAssertEqual(f.cardOpacity, 0, accuracy: 1e-9, "\(style) card at \(t)")
            }
        }
    }

    func testDesktopCoversAppsBeforeTheSwitchCommits() {
        for style in TransitionStyle.allCases {
            let tl = TransitionTimeline(style: style)
            let atCommit = tl.frame(at: tl.wipeStart)
            XCTAssertGreaterThan(atCommit.cover, 0.9, "\(style): the old wallpaper is up when the switch lands")
            XCTAssertLessThan(tl.wipeStart, tl.wipeEnd)
            XCTAssertLessThan(tl.wipeEnd, tl.outStart)
            XCTAssertEqual(tl.commitDelay, tl.wipeStart * tl.duration, accuracy: 1e-9)
            // Fully up through the wipe and hold.
            for t in stride(from: tl.introEnd, through: tl.outStart, by: 0.01) {
                XCTAssertEqual(tl.frame(at: t).cover, 1, accuracy: 1e-9, "\(style) at \(t)")
            }
        }
    }

    func testSwipeWipeIsMonotonicAndComplete() {
        let tl = TransitionTimeline(style: .swipe)
        XCTAssertEqual(tl.frame(at: tl.wipeStart).wipe, 0, accuracy: 1e-9)
        XCTAssertEqual(tl.frame(at: tl.wipeEnd).wipe, 1, accuracy: 1e-9)
        XCTAssertEqual(tl.frame(at: tl.wipeEnd).newShift, 0, accuracy: 1e-9)
        var last = -1.0
        for t in tl.samples(count: 200) {
            let w = tl.frame(at: t).wipe
            XCTAssertGreaterThanOrEqual(w, last)
            last = w
        }
        XCTAssertEqual(tl.frame(at: tl.wipeStart).glow, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(tl.frame(at: (tl.wipeStart + tl.wipeEnd) / 2).glow, 0.9)
    }

    func testFadeHasNoMovement() {
        let tl = TransitionTimeline(style: .fade)
        for t in tl.samples(count: 50) {
            let f = tl.frame(at: t)
            XCTAssertEqual(f.zoom, 1)
            XCTAssertEqual(f.oldShift, 0)
            XCTAssertEqual(f.newShift, 0)
            XCTAssertEqual(f.wipe, 1)
        }
        XCTAssertEqual(tl.frame(at: tl.wipeEnd).newOpacity, 1, accuracy: 1e-9)
        XCTAssertEqual(tl.frame(at: tl.wipeStart).newOpacity, 0, accuracy: 1e-9)
    }

    func testCardShowsDuringTheHold() {
        for style in TransitionStyle.allCases {
            let tl = TransitionTimeline(style: style)
            XCTAssertGreaterThan(tl.frame(at: (tl.wipeEnd + tl.outStart) / 2).cardOpacity, 0.95, "\(style)")
        }
    }

    func testResumeSkipsTheIntroButStillCommitsLater() {
        let tl = TransitionTimeline(style: .swipe)
        XCTAssertLessThan(tl.resumeAt, tl.wipeStart)
        XCTAssertGreaterThan(tl.frame(at: tl.resumeAt).cover, 0.8)
        let s = tl.samples(from: tl.resumeAt, count: 10)
        XCTAssertEqual(s.first!, tl.resumeAt, accuracy: 1e-9)
        XCTAssertEqual(s.last!, 1, accuracy: 1e-9)
    }

    func testSpeedScalesDuration() {
        XCTAssertEqual(TransitionTimeline(style: .swipe, speed: 2).duration, TransitionTimeline.swipeDuration / 2, accuracy: 1e-9)
    }

    func testWipeEdgeStartsAndEndsOffScreen() {
        let g = WipeGeometry(width: 1440, height: 900)
        // At 0 the leftmost point of the tilted edge (and its glow) is right of the screen.
        XCTAssertGreaterThanOrEqual(g.edgeX(0) - g.overhang - g.soft, 1440 - 1e-9)
        // At 1 the rightmost point is left of it.
        XCTAssertLessThanOrEqual(g.edgeX(1) + g.overhang + g.soft, 1e-9)
    }

    func testInnerPositionKeepsWallpaperOnScreen() {
        let g = WipeGeometry(width: 1728, height: 1117)
        for p in [0.0, 0.3, 0.7, 1.0] {
            for shift in [0.0, 50.0] {
                let e = g.edgeX(p)
                let inner = g.innerPosition(edgeX: e, shift: shift)
                let s = g.screenPoint(clipX: inner.x, clipY: inner.y, edgeX: e)
                XCTAssertEqual(s.x, 1728 / 2 + shift, accuracy: 1e-6)
                XCTAssertEqual(s.y, 1117 / 2, accuracy: 1e-6)
            }
        }
    }

    func testEasing() {
        XCTAssertEqual(Ease.seg(0.5, 0.2, 0.8), 0.5, accuracy: 1e-9)
        XCTAssertEqual(Ease.seg(-1, 0.2, 0.8), 0)
        XCTAssertEqual(Ease.seg(2, 0.2, 0.8), 1)
        for f in [Ease.outCubic, Ease.inCubic, Ease.inOutCubic, { Ease.outBack($0) }] {
            XCTAssertEqual(f(0), 0, accuracy: 1e-9)
            XCTAssertEqual(f(1), 1, accuracy: 1e-9)
        }
        XCTAssertGreaterThan(Ease.outBack(0.8), 1)
    }
}
