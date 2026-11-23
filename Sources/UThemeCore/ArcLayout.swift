import Foundation

/// The theme arc's geometry (the app's crescent switcher, `Arc/` in UThemeApp): theme cards
/// on a shallow circle, the focused one upright at the apex, its neighbours smaller, tilted
/// along the curve and fading toward the tips. Pure maths so it can be tested anywhere.
///
/// Coordinates are points relative to the apex card's centre, y pointing down; the circle's
/// centre is `(0, radius)`. A card's "slot" is its position minus the (animated, fractional)
/// focus, so slot 0 is the apex and ±1 its neighbours.
public struct ArcLayout: Equatable, Sendable {
    /// The circle the card centres sit on. Big = shallow curve.
    public var radius: Double = 1250
    /// The focused card's size (scale 1).
    public var cardWidth: Double = 196
    public var cardHeight: Double = 148
    /// Each slot away from the apex shrinks a card by this much, down to `minScale`.
    public var shrink: Double = 0.14
    public var minScale: Double = 0.52
    /// Space between neighbouring cards along the arc.
    public var gap: Double = 14
    /// Fully opaque up to this |slot|, transparent at `reach`.
    public var fadeStart: Double = 2.0
    /// How far from the apex a card is drawn at all.
    public var reach: Double = 3.7

    public init() {}

    public struct Placement: Equatable, Sendable {
        /// Card centre, relative to the apex card's centre (y down).
        public var x: Double
        public var y: Double
        /// Tilt in radians, clockwise positive (follows the curve: right of the apex leans right).
        public var angle: Double
        public var scale: Double
        public var opacity: Double
        /// Higher draws on top: the apex card over its neighbours.
        public var z: Double
    }

    public func scale(_ slot: Double) -> Double { max(minScale, 1 - shrink * abs(slot)) }

    /// Distance along the arc from the apex to `slot`: the integral of the card spacing
    /// (scaled card width + gap), so shrunken cards sit closer together and never overlap.
    public func arcDistance(_ slot: Double) -> Double {
        let x = abs(slot)
        let x0 = shrink > 0 ? (1 - minScale) / shrink : .infinity
        func linear(_ x: Double) -> Double { (cardWidth + gap) * x - cardWidth * shrink * x * x / 2 }
        let d = x <= x0 ? linear(x) : linear(x0) + (cardWidth * minScale + gap) * (x - x0)
        return slot < 0 ? -d : d
    }

    public func angle(_ slot: Double) -> Double { arcDistance(slot) / radius }

    public func opacity(_ slot: Double) -> Double {
        let a = abs(slot)
        guard a > fadeStart else { return 1 }
        return max(0, min(1, 1 - (a - fadeStart) / (reach - fadeStart)))
    }

    public func placement(_ slot: Double) -> Placement {
        let th = angle(slot)
        return Placement(x: radius * sin(th), y: radius * (1 - cos(th)), angle: th,
                         scale: scale(slot), opacity: opacity(slot), z: -abs(slot))
    }

    // MARK: - positions, wrapping

    /// Wrap around the ends only when there are enough themes that no theme shows twice.
    public func wraps(count: Int) -> Bool { Double(count) > 2 * reach + 1 }

    /// `i` into 0..<count, also for negative positions.
    public static func wrap(_ i: Int, _ count: Int) -> Int {
        guard count > 0 else { return 0 }
        let r = i % count
        return r < 0 ? r + count : r
    }

    /// The theme index at integer arc position `position`.
    public func index(at position: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        if wraps(count: count) { return Self.wrap(position, count) }
        return (0..<count).contains(position) ? position : nil
    }

    /// The focus kept inside the list when it doesn't wrap.
    public func clamp(_ focus: Double, count: Int) -> Double {
        guard count > 0 else { return 0 }
        if wraps(count: count) { return focus }
        return max(0, min(Double(count - 1), focus))
    }

    /// The integer positions to draw around `focus`, in order.
    public func visiblePositions(focus: Double, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let lo = Int((focus - reach).rounded(.up)), hi = Int((focus + reach).rounded(.down))
        guard lo <= hi else { return [] }
        return (lo...hi).filter { index(at: $0, count: count) != nil }
    }

    /// The arc position for theme `index` nearest to `focus` (the short way round when wrapping),
    /// so jumping to a theme spins the arc the least.
    public func position(of index: Int, near focus: Double, count: Int) -> Int {
        guard wraps(count: count), count > 0 else { return index }
        let here = Int(focus.rounded())
        let delta = Self.wrap(index - Self.wrap(here, count), count)
        return here + (delta > count / 2 ? delta - count : delta)
    }

    // MARK: - the crescent pane

    /// Angle at which the pane's tips end: just past the last visible card.
    public var tipAngle: Double { angle(reach + 0.15) }

    /// The crescent pane's outline, relative to the apex card's centre: the outer edge from
    /// the left tip over the top to the right tip, then the inner edge back. It is thickest
    /// over the apex (room for the focused card, a label above and hints below) and narrows
    /// toward the tips with a fairly firm taper, ending in short rounded caps.
    public func crescent(above: Double, below: Double, tip: Double = 20, samples: Int = 64) -> [(x: Double, y: Double)] {
        let tipA = tipAngle
        let cx = 0.0, cy = radius
        func band(_ a: Double) -> Double {
            // 1 at the apex, 0 at the tips; the exponent < 1 keeps it full until near the ends.
            let t = min(1, abs(a) / tipA)
            return pow(max(0, cos(t * .pi / 2)), 0.7)
        }
        func point(_ a: Double, _ r: Double) -> (x: Double, y: Double) { (cx + r * sin(a), cy - r * cos(a)) }
        var outer: [(x: Double, y: Double)] = [], inner: [(x: Double, y: Double)] = []
        for i in 0...samples {
            let a = -tipA + 2 * tipA * Double(i) / Double(samples)
            let f = band(a)
            outer.append(point(a, radius + tip + (above - tip) * f))
            inner.append(point(a, radius - tip - (below - tip) * f))
        }
        // Rounded caps: a half circle from the outer tip to the inner tip, around the tip end.
        func cap(_ side: Double) -> [(x: Double, y: Double)] {
            (1..<8).map { j in
                // Right tip: outer → inner (u 0 → π); left tip: inner → outer.
                let u = Double(side > 0 ? j : 8 - j) / 8 * .pi
                let push = tip * sin(u) / radius        // bulge outward past the tip angle
                return point(side * (tipA + push), radius + tip * cos(u))
            }
        }
        return outer + cap(1) + inner.reversed() + cap(-1)
    }
}
