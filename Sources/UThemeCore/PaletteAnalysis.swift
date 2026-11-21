import Foundation

// Studio tricks (docs/STUDIO.md "Studio tricks: Chart, clashes, gamut, shades"): the
// colour maths behind the Chart view, the clash warnings, the Inspector's gamut edge and
// the shade strip. Pure functions over palettes and drafts, so they run on Linux too.
// Nothing here writes a file: edits come back as raw values for `ThemeDraft.setColor`.

extension OKLCH {
    /// The most chroma sRGB can show at lightness `L` and hue `h` (the gamut edge on
    /// oklch.com). 0 at black and white.
    public static func maxChroma(L: Double, h: Double) -> Double {
        guard L > 0.0005, L < 0.9995 else { return 0 }
        var lo = 0.0, hi = 0.4
        for _ in 0..<26 {
            let mid = (lo + hi) / 2
            if RGB.inGamut(OKLCH(L: L, C: mid, h: h).lab) { lo = mid } else { hi = mid }
        }
        return lo
    }

    /// This colour's own gamut edge.
    public var maxChroma: Double { Self.maxChroma(L: L, h: h) }
}

public enum PaletteAnalysis {
    /// The six ANSI hues in terminal order (columns of the Chart view).
    public static let hues = ["red", "green", "yellow", "blue", "magenta", "cyan"]
    /// The Chart view's rows: the named colours and their bright partners.
    public enum Row: String, CaseIterable, Sendable, Identifiable {
        case normal, bright
        public var id: String { rawValue }
        public var keys: [String] { self == .normal ? PaletteAnalysis.hues : PaletteAnalysis.hues.map { "bright_" + $0 } }
        public var title: String { self == .normal ? "Normal" : "Bright" }
    }

    public enum Channel: String, Sendable { case lightness = "L", chroma = "C", hue = "H" }

    /// OKLab ΔE × 100 (≈ 2 is just noticeable), the scale `ThemeCompare` uses.
    public static func deltaE(_ a: RGB, _ b: RGB) -> Double { a.distance(to: b) * 100 }

    /// The value of one channel for each key of a row (nil where a key doesn't resolve).
    public static func values(_ row: Row, _ channel: Channel, in p: Palette) -> [Double?] {
        row.keys.map { k in
            guard let c = p.color(k)?.oklch else { return nil }
            switch channel {
            case .lightness: return c.L
            case .chroma: return c.C
            case .hue: return c.h
            }
        }
    }

    /// How uneven a row is: highest minus lowest OKLCH lightness (or chroma), × 100.
    /// Uneven lightness is the main reason an ANSI palette looks off.
    public static func spread(_ row: Row, _ channel: Channel = .lightness, in p: Palette) -> Double {
        let v = values(row, channel, in: p).compactMap { $0 }
        guard let lo = v.min(), let hi = v.max() else { return 0 }
        return (hi - lo) * 100
    }

    /// "Even out": every unlocked key of the row set to the same OKLCH lightness (or chroma),
    /// keeping its other two channels. The target is the mean of the locked keys when there
    /// are any (they can't move), else of the whole row. Returns raw values to set; keys
    /// already there are left out.
    public static func evenOut(_ row: Row, _ channel: Channel, in d: ThemeDraft) -> [String: String] {
        guard channel != .hue else { return [:] }
        let p = d.palette
        let cols = row.keys.compactMap { k in p.color(k).map { (k, $0, $0.oklch) } }
        let anchors = cols.filter { d.isLocked($0.0) }
        let pool = anchors.isEmpty ? cols : anchors
        guard !pool.isEmpty else { return [:] }
        let target = pool.map { channel == .lightness ? $0.2.L : $0.2.C }.reduce(0, +) / Double(pool.count)
        var out: [String: String] = [:]
        for (k, rgb, c) in cols where !d.isLocked(k) {
            var n = c
            if channel == .lightness { n.L = target } else { n.C = target }
            let new = RGB(oklch: n)
            if new != rgb { out[k] = new.hex }
        }
        return out
    }

    // MARK: - clashes

    /// Two colours that should look different but are close (Huemint's adjacency idea).
    public struct Clash: Sendable, Equatable, Identifiable {
        public enum Kind: String, Sendable {
            /// Two hues terminals put side by side (red/magenta, green/cyan, blue/magenta).
            case hues
            /// A colour and its bright partner: bright looks the same.
            case bright
            /// Something that has to stand out from the background (selection, color8).
            case background
        }
        public var kind: Kind
        public var a: String
        public var b: String
        public var deltaE: Double
        public var minimum: Double
        public var id: String { a + "~" + b }
        public var keys: [String] { [a, b] }
        public var message: String {
            String(format: "\(a) and \(b) look alike (ΔE %.1f, want %.0f)", deltaE, minimum)
        }
    }

    /// The pairs checked, with the ΔE (× 100) under which they count as a clash.
    public static let rules: [(Clash.Kind, String, String, Double)] = {
        var r: [(Clash.Kind, String, String, Double)] = [
            (.hues, "red", "magenta", 8), (.hues, "green", "cyan", 8), (.hues, "blue", "magenta", 8),
        ]
        for h in hues { r.append((.bright, h, "bright_" + h, 4)) }
        r.append((.background, "selection", "background", 4))
        r.append((.background, "color8", "background", 8))
        return r
    }()

    public static func clashes(_ p: Palette) -> [Clash] {
        rules.compactMap { kind, a, b, min in
            guard let x = p.color(a), let y = p.color(b) else { return nil }
            let d = deltaE(x, y)
            return d < min ? Clash(kind: kind, a: a, b: b, deltaE: d, minimum: min) : nil
        }
    }

    /// "Nudge apart": the smallest move of the unlocked key(s) that clears the clash. Hue
    /// pairs turn their hues away from each other; the rest move OKLCH lightness (a bright
    /// colour gets brighter on a dark theme, darker on a light one; the background never
    /// moves). Nil when every movable key is locked or no move within reach helps.
    public static func nudge(_ c: Clash, in d: ThemeDraft) -> [String: String]? {
        let p = d.palette
        guard let ca = p.color(c.a), let cb = p.color(c.b) else { return nil }
        var movers = c.keys.filter { !d.isLocked($0) }
        if c.kind == .background { movers.removeAll { $0 == "background" } }
        guard !movers.isEmpty else { return nil }
        let la = ca.oklch, lb = cb.oklch
        let both = movers.count == 2
        // Unit direction for each key: +1 / -1 along the axis.
        var dirA: Double, dirB: Double
        switch c.kind {
        case .hues:
            var diff = la.h - lb.h
            if diff > 180 { diff -= 360 }
            if diff < -180 { diff += 360 }
            dirA = diff >= 0 ? 1 : -1
            dirB = -dirA
        case .bright:
            let up: Double = p.isLight ? -1 : 1
            dirA = -up; dirB = up
        case .background:
            dirA = la.L >= lb.L ? 1 : -1
            if la.L == lb.L { dirA = p.isLight ? -1 : 1 }
            dirB = -dirA
        }
        func moved(_ base: OKLCH, _ dir: Double, _ t: Double) -> RGB {
            var n = base
            if c.kind == .hues { n.h = (base.h + dir * t).truncatingRemainder(dividingBy: 360); if n.h < 0 { n.h += 360 } }
            else { n.L = max(0, min(1, base.L + dir * t)) }
            return RGB(oklch: n)
        }
        let steps = c.kind == .hues ? stride(from: 1.0, through: 90, by: 1).map { $0 } : stride(from: 0.005, through: 0.5, by: 0.005).map { $0 }
        // Prefer a move that makes no new clash; else the first that clears this one.
        let before = Set(clashes(p).map(\.id))
        var fallback: [String: String]?
        for flip in [1.0, -1.0] {
            for s in steps {
                let t = both ? s / 2 : s
                let na = movers.contains(c.a) ? moved(la, dirA * flip, t) : ca
                let nb = movers.contains(c.b) ? moved(lb, dirB * flip, t) : cb
                var out: [String: String] = [:]
                if na != ca { out[c.a] = na.hex }
                if nb != cb { out[c.b] = nb.hex }
                guard !out.isEmpty else { continue }
                // Measured on the resolved draft: a derived partner (bright_red from red)
                // follows the key it comes from.
                var probe = d
                for k in out.keys.sorted() { probe.setColor(k, out[k]!) }
                let q = probe.palette
                guard let x = q.color(c.a), let y = q.color(c.b), deltaE(x, y) >= c.minimum else { continue }
                if Set(clashes(q).map(\.id)).isSubset(of: before) { return out }
                if fallback == nil { fallback = out }
            }
        }
        return fallback
    }

    // MARK: - shade strip

    /// The shade strip (Coolors): `lightness` steps from dark to light at the colour's own
    /// chroma and hue (gamut-fitted), and `chroma` steps from grey to the gamut edge at its
    /// lightness and hue.
    public static func shades(of c: RGB, lightness: Int = 9, chroma: Int = 5) -> (lightness: [RGB], chroma: [RGB]) {
        let o = c.oklch
        let ls = (0..<lightness).map { i -> RGB in
            let L = 0.12 + 0.84 * Double(i) / Double(max(1, lightness - 1))
            return RGB(oklch: OKLCH(L: L, C: o.C, h: o.h))
        }
        let edge = o.maxChroma
        let cs = (0..<chroma).map { i -> RGB in
            RGB(oklch: OKLCH(L: o.L, C: edge * Double(i) / Double(max(1, chroma - 1)), h: o.h))
        }
        return (ls, cs)
    }
}
