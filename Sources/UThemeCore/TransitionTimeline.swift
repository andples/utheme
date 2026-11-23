import Foundation

/// The maths of the app's theme switch transition (UThemeApp/Transition, DESIGN §14): what
/// every part of the scene looks like at a moment `t` (0…1) of the sequence. Pure and
/// platform-neutral so it can be tested; the app samples it into Core Animation keyframes
/// (the render server then plays them at the display's rate) and the snapshot tool draws
/// single frames from it.
///
/// Sequence (swipe): the apps dim and blur while the current wallpaper zooms in over them
/// ("show desktop"); a tilted wipe sweeps the new wallpaper in from the right with a little
/// parallax, the theme card sliding in with it (the real switch is committed as the wipe
/// starts, so terminals recolour underneath); a short hold; then everything fades and
/// eases out, showing the apps in the new theme. `fade` (and Reduce Motion) is the same
/// story with no movement: fade in, cross-fade, fade out.
public enum TransitionStyle: String, CaseIterable, Sendable {
    case swipe, fade

    public var title: String {
        switch self {
        case .swipe: return "Swipe"
        case .fade: return "Fade"
        }
    }
}

/// One moment of the transition. Opacities and progresses are 0…1; shifts are fractions
/// of the screen width.
public struct TransitionFrame: Equatable, Sendable {
    /// The blur and dim over the apps.
    public var backdrop = 0.0
    /// The wallpaper stage's opacity.
    public var cover = 0.0
    /// The wallpaper stage's scale (1 = the screen).
    public var zoom = 1.0
    /// How far the wipe has gone: 0 = all old wallpaper, 1 = all new.
    public var wipe = 0.0
    /// Horizontal drift of the old and new wallpapers (parallax), × screen width.
    public var oldShift = 0.0
    public var newShift = 0.0
    /// The glow along the wipe's edge.
    public var glow = 0.0
    /// The new wallpaper's opacity (the cross-fade in `fade`; 1 in `swipe`).
    public var newOpacity = 1.0
    /// The theme card coming in (may overshoot 1 a little) and going out.
    public var cardIn = 0.0
    public var cardOut = 0.0

    public init() {}

    /// The card's opacity, from `cardIn` and `cardOut`.
    public var cardOpacity: Double { min(1, max(0, cardIn)) * (1 - cardOut) }
}

public struct TransitionTimeline: Equatable, Sendable {
    public var style: TransitionStyle
    /// Seconds, start to finish.
    public var duration: Double

    // Phase boundaries, as fractions of `duration`.
    /// The desktop is fully over the apps.
    public let introEnd: Double
    /// The wipe (or cross-fade) runs from `wipeStart` to `wipeEnd`; the switch commits at `wipeStart`.
    public let wipeStart: Double
    public let wipeEnd: Double
    /// Everything starts going away.
    public let outStart: Double

    public static let swipeDuration = 1.25
    public static let fadeDuration = 0.8

    public init(style: TransitionStyle, speed: Double = 1) {
        self.style = style
        let s = max(0.1, speed)
        switch style {
        case .swipe:
            duration = Self.swipeDuration / s
            introEnd = 0.24; wipeStart = 0.22; wipeEnd = 0.60; outStart = 0.76
        case .fade:
            duration = Self.fadeDuration / s
            introEnd = 0.28; wipeStart = 0.26; wipeEnd = 0.56; outStart = 0.74
        }
    }

    /// Seconds from the start until the switch should be committed.
    public var commitDelay: Double { wipeStart * duration }

    /// Where a transition that starts while another is still showing begins: the desktop is
    /// already up, so skip most of the intro and go straight to the next wipe.
    public var resumeAt: Double { max(0, wipeStart - 0.05) }

    /// The scene at `t` (clamped to 0…1).
    public func frame(at t: Double) -> TransitionFrame {
        let t = min(1, max(0, t))
        var f = TransitionFrame()
        let out = Ease.inOutCubic(Ease.seg(t, outStart, 1))
        switch style {
        case .swipe:
            let backIn = Ease.outCubic(Ease.seg(t, 0, introEnd * 0.8))
            let backOut = Ease.inOutCubic(Ease.seg(t, outStart + 0.06, 1))
            f.backdrop = backIn * (1 - backOut)
            let coverIn = Ease.outCubic(Ease.seg(t, 0.03, introEnd))
            f.cover = coverIn * (1 - out)
            // Zoom from slightly close to the screen while coming in, a breath larger going out.
            f.zoom = 1 + 0.07 * (1 - Ease.outCubic(Ease.seg(t, 0, introEnd + 0.04))) + 0.035 * out
            let w = Ease.inOutCubic(Ease.seg(t, wipeStart, wipeEnd))
            f.wipe = w
            f.oldShift = -0.045 * w
            f.newShift = 0.08 * (1 - w)
            f.glow = pow(max(0, sin(.pi * w)), 0.6)
            f.newOpacity = 1
            f.cardIn = Ease.outBack(Ease.seg(t, wipeStart + 0.08, wipeEnd + 0.04))
            f.cardOut = Ease.inCubic(Ease.seg(t, outStart - 0.02, outStart + 0.16))
        case .fade:
            let into = Ease.inOutCubic(Ease.seg(t, 0, introEnd))
            f.backdrop = into * (1 - out)
            f.cover = into * (1 - out)
            f.wipe = 1
            f.newOpacity = Ease.inOutCubic(Ease.seg(t, wipeStart, wipeEnd))
            f.cardIn = Ease.inOutCubic(Ease.seg(t, wipeStart + 0.06, wipeEnd))
            f.cardOut = Ease.inOutCubic(Ease.seg(t, outStart - 0.04, outStart + 0.14))
        }
        return f
    }

    /// `count` evenly spaced moments from `from` to 1 (inclusive), for keyframes.
    public func samples(from: Double = 0, count: Int) -> [Double] {
        let n = max(2, count)
        let a = min(1, max(0, from))
        return (0..<n).map { a + (1 - a) * Double($0) / Double(n - 1) }
    }
}

/// Easing curves and the phase helper.
public enum Ease {
    /// Where `t` is inside `a…b`, clamped to 0…1.
    public static func seg(_ t: Double, _ a: Double, _ b: Double) -> Double {
        guard b > a else { return t >= b ? 1 : 0 }
        return min(1, max(0, (t - a) / (b - a)))
    }

    public static func outCubic(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    public static func inCubic(_ x: Double) -> Double { x * x * x }
    public static func inOutCubic(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }
    /// Ease out with a small overshoot (peaks a few per cent past 1).
    public static func outBack(_ x: Double, _ s: Double = 1.2) -> Double {
        let c3 = s + 1
        return 1 + c3 * pow(x - 1, 3) + s * pow(x - 1, 2)
    }
}

/// Where the tilted wipe edge is, and how the clipped new wallpaper stays put on screen
/// while its clip moves. Screen coordinates have their origin bottom left (Core Animation
/// on macOS).
public struct WipeGeometry: Equatable, Sendable {
    public var width: Double
    public var height: Double
    /// The edge's tilt from vertical, radians (positive leans the top to the left).
    public var angle: Double
    /// Half the width of the soft glow along the edge, in points.
    public var soft: Double

    public init(width: Double, height: Double, angle: Double = 10 * .pi / 180, soft: Double = 90) {
        self.width = width; self.height = height; self.angle = angle; self.soft = soft
    }

    /// How far the tilted edge leans across half the screen height.
    public var overhang: Double { height / 2 * abs(tan(angle)) }

    /// The edge's x at mid-height for wipe progress `p`: just past the right side of the
    /// screen at 0 (nothing new shows), just past the left at 1 (all new).
    public func edgeX(_ p: Double) -> Double {
        let start = width + overhang + soft, end = -(overhang + soft)
        return start + (end - start) * p
    }

    /// The clip's size: wide and tall enough to cover the screen right of the edge at any tilt.
    public var clipSize: (width: Double, height: Double) {
        (width * 2 + 4 * (overhang + soft), height * 3)
    }

    /// The new wallpaper's position inside the clip (whose anchor is its left-middle, placed
    /// at (edgeX, height/2) and turned by `angle`), so that the wallpaper's centre lands on
    /// the screen at (width/2 + shift, height/2), and the wallpaper is turned back by −angle.
    public func innerPosition(edgeX: Double, shift: Double) -> (x: Double, y: Double) {
        let dx = width / 2 + shift - edgeX
        // Rotate the screen offset (dx, 0) by −angle into the clip's frame.
        let c = cos(angle), s = sin(angle)
        return (dx * c, clipSize.height / 2 - dx * s)
    }

    /// The screen point a point in the clip's frame lands on (the inverse of the above; for tests).
    public func screenPoint(clipX x: Double, clipY y: Double, edgeX: Double) -> (x: Double, y: Double) {
        let lx = x, ly = y - clipSize.height / 2
        let c = cos(angle), s = sin(angle)
        return (edgeX + lx * c - ly * s, height / 2 + lx * s + ly * c)
    }
}
