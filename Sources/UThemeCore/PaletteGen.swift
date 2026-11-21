import Foundation

/// The Studio's generation tricks (docs/STUDIO.md "Studio tricks"): Shuffle with locks,
/// harmonies, path recipes and taste nudges. Pure OKLCH maths on `ThemeRecipe`s; drafts
/// only change through `ThemeGenerator.regenerate`, so locked keys always survive.
/// Everything random takes a seed, so the same seed gives the same palette.

/// SplitMix64: small, fast, and the same on every platform.
public struct SeededRNG: RandomNumberGenerator, Sendable {
    var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// Uniform in -1...1.
    mutating func signed() -> Double { Double.random(in: -1...1, using: &self) }
}

public enum PaletteGen {
    // MARK: - a recipe for any draft

    /// The recipe the draft came from, or one made from its accent and mode.
    public static func recipe(for draft: ThemeDraft, known: ThemeRecipe?) -> ThemeRecipe {
        if var r = known {
            r.mode = draft.isLight ? .light : .dark
            return r
        }
        return ThemeRecipe(accent: draft.palette.accent, mode: draft.isLight ? .light : .dark, name: draft.name)
    }

    // MARK: - taste (session-only likes)

    /// What the owner liked while shuffling; Shuffle drifts toward the likes' mean.
    public struct Taste: Sendable, Equatable {
        public private(set) var likes: [ThemeRecipe] = []
        public private(set) var skips = 0
        public init() {}

        public mutating func like(_ r: ThemeRecipe) { likes.append(r) }
        public mutating func skip() { skips += 1 }

        /// How strongly Shuffle is pulled toward the mean: grows with likes, capped.
        public var pull: Double { min(0.6, 0.15 * Double(likes.count)) }

        /// Mean accent (circular mean hue, mean L and C) and mean background tint.
        public var mean: (accent: OKLCH, intensity: Double)? {
            guard !likes.isEmpty else { return nil }
            let n = Double(likes.count)
            var x = 0.0, y = 0.0, L = 0.0, C = 0.0, t = 0.0
            for r in likes {
                let c = r.accent.oklch
                x += cos(c.h * .pi / 180); y += sin(c.h * .pi / 180)
                L += c.L; C += c.C; t += r.intensity
            }
            var h = atan2(y, x) * 180 / .pi
            if h < 0 { h += 360 }
            return (OKLCH(L: L / n, C: C / n, h: h), t / n)
        }
    }

    // MARK: - shuffle

    /// A new recipe near `r`: `wildness` 0 returns `r` unchanged, 1 lets hues go anywhere.
    /// Mode never changes. With likes in `taste`, the accent leans toward their mean.
    public static func shuffle(_ r: ThemeRecipe, wildness: Double, taste: Taste = Taste(), seed: UInt64) -> ThemeRecipe {
        let w = max(0, min(1, wildness))
        guard w > 0 else { return r }
        var rng = SeededRNG(seed: seed)
        var out = r

        func wander(_ c: OKLCH) -> OKLCH {
            OKLCH(L: clamp(c.L + rng.signed() * 0.12 * w, 0.45, 0.88),
                  C: clamp(c.C + rng.signed() * 0.10 * w, 0.03, 0.24),
                  h: c.h + rng.signed() * 180 * w)
        }

        var a = wander(r.accent.oklch)
        var intensity = clamp(r.intensity + rng.signed() * 0.35 * w, 0, 1)
        if let m = taste.mean {
            let p = taste.pull
            a = OKLCH(L: a.L + (m.accent.L - a.L) * p, C: a.C + (m.accent.C - a.C) * p,
                      h: ThemeGenerator.blendHue(a.h, m.accent.h, p))
            intensity += (m.intensity - intensity) * p
        }
        out.accent = RGB(oklch: a)
        out.intensity = intensity

        // Secondary / tertiary wander too; at higher wildness one may appear or go.
        func dot(_ c: RGB?) -> RGB? {
            let roll = Double.random(in: 0..<1, using: &rng)
            if let c {
                if roll < 0.15 * w { return nil }
                return RGB(oklch: wander(c.oklch))
            }
            guard roll < 0.5 * w else { return nil }
            return RGB(oklch: OKLCH(L: a.L, C: max(0.06, a.C), h: a.h + 60 + Double.random(in: 0..<240, using: &rng)))
        }
        out.secondary = dot(r.secondary)
        out.tertiary = out.secondary == nil ? nil : dot(r.tertiary)
        return out
    }

    /// The draft with unlocked keys re-made from a shuffled recipe.
    public static func shuffle(_ draft: ThemeDraft, recipe: ThemeRecipe, wildness: Double,
                               taste: Taste = Taste(), seed: UInt64) -> (draft: ThemeDraft, recipe: ThemeRecipe) {
        let r = shuffle(recipe, wildness: wildness, taste: taste, seed: seed)
        return (ThemeGenerator.regenerate(draft, recipe: r), r)
    }

    // MARK: - harmonies

    public enum Harmony: String, CaseIterable, Sendable, Identifiable {
        case analogous, complementary, splitComplementary, triadic, tetradic
        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .analogous: "Analogous"
            case .complementary: "Complementary"
            case .splitComplementary: "Split complementary"
            case .triadic: "Triadic"
            case .tetradic: "Tetradic"
            }
        }

        /// Hue offsets from the accent for the secondary and tertiary dots.
        /// Tetradic is the square (90°, 180°; the recipe has room for two more dots).
        public var offsets: [Double] {
            switch self {
            case .analogous: [30, -30]
            case .complementary: [180]
            case .splitComplementary: [150, 210]
            case .triadic: [120, 240]
            case .tetradic: [90, 180]
            }
        }
    }

    /// The harmony's dots from `accent`: same lightness and chroma, rotated hue.
    public static func harmony(_ h: Harmony, accent: RGB) -> [RGB] {
        let a = accent.oklch
        return h.offsets.map { RGB(oklch: OKLCH(L: a.L, C: a.C, h: a.h + $0)) }
    }

    /// `r` with its secondary and tertiary dots set from the harmony.
    public static func applying(_ h: Harmony, to r: ThemeRecipe) -> ThemeRecipe {
        var out = r
        let dots = harmony(h, accent: r.accent)
        out.secondary = dots.first
        out.tertiary = dots.count > 1 ? dots[1] : nil
        return out
    }

    // MARK: - path recipes (poline / Colorbox)

    /// ANSI hues in color1…6 order, sampled along the path start to end.
    public static let pathKeys = ["red", "green", "yellow", "blue", "magenta", "cyan"]

    /// `count` points on a curved OKLCH path through `anchors` (2 or 3). Hue goes the short
    /// way round; lightness eases in and out (smoothstep) and chroma eases with a sine,
    /// bulging by `curve` × 0.06 mid-segment. `shift` rotates every hue. With `shift` 0 the
    /// first and last points are the first and last anchors.
    public static func path(_ anchors: [OKLCH], count: Int, shift: Double = 0, curve: Double = 0.5) -> [OKLCH] {
        guard let first = anchors.first, count > 0 else { return [] }
        guard anchors.count > 1 else {
            return Array(repeating: OKLCH(L: first.L, C: first.C, h: first.h + shift), count: count)
        }
        let segments = anchors.count - 1
        return (0..<count).map { i in
            let t = count == 1 ? 0 : Double(i) / Double(count - 1)
            let pos = t * Double(segments)
            let s = min(segments - 1, Int(pos))
            let u = pos - Double(s)
            let a = anchors[s], b = anchors[s + 1]
            let eL = u * u * (3 - 2 * u)
            let eC = (1 - cos(u * .pi)) / 2
            let bulge = curve * 0.06 * sin(u * .pi)
            return OKLCH(L: a.L + (b.L - a.L) * eL,
                         C: max(0, a.C + (b.C - a.C) * eC + bulge),
                         h: ThemeGenerator.blendHue(a.h, b.h, u) + shift)
        }
    }

    /// The recipe's dots as path anchors (accent, secondary, tertiary). A recipe with one
    /// dot gets a mono path: the accent to a darker, greyer version of itself.
    public static func anchors(_ r: ThemeRecipe) -> [OKLCH] {
        let dots = [r.accent, r.secondary, r.tertiary].compactMap { $0?.oklch }
        if dots.count > 1 { return dots }
        let a = dots[0]
        return [a, OKLCH(L: a.L * 0.85, C: a.C * 0.45, h: a.h + 20)]
    }

    /// Regenerate, then the ANSI hues (and brights) from the path, solved for contrast
    /// against the background. Locked keys stay; `orange` keeps the generator's value.
    public static func applyPath(_ draft: ThemeDraft, recipe: ThemeRecipe, shift: Double, curve: Double = 0.5) -> ThemeDraft {
        var d = ThemeGenerator.regenerate(draft, recipe: recipe)
        let dark = recipe.mode == .dark
        let bg = d.palette.color("background") ?? RGB(0, 0, 0)
        let points = path(anchors(recipe), count: pathKeys.count, shift: shift, curve: curve)
        for (key, p) in zip(pathKeys, points) {
            // Keep the path's lightness shape, inside a band that reads on the background.
            let L = dark ? clamp(p.L, 0.62, 0.88) : clamp(p.L, 0.38, 0.62)
            let C = max(0.04, p.C)
            if !d.isLocked(key) {
                d.set(key, ThemeGenerator.solve(OKLCH(L: L, C: C, h: p.h), against: bg, minContrast: dark ? 4.5 : 4).hex)
            }
            let bk = "bright_\(key)"
            if !d.isLocked(bk) {
                let bright = OKLCH(L: min(0.95, L + (dark ? 0.07 : -0.06)), C: C * 0.9, h: p.h)
                d.set(bk, ThemeGenerator.solve(bright, against: bg, minContrast: dark ? 5.5 : 4.5).hex)
            }
        }
        return d
    }

    static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { max(lo, min(hi, x)) }
}
