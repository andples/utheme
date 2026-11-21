import Foundation

/// The Studio's "Adjust" panel (docs/STUDIO.md "Studio tricks: Adjust"): whole-palette
/// knobs as OKLCH deltas, harmonize toward the accent, tint neutrals, brights from normals
/// and the comment grey. Pure functions on a `ThemeDraft`; the app runs them through
/// `StudioModel.edit` so undo, history and autosave see one step.
///
/// How values are written (`assign`): a key with its own line gets the new value; a derived
/// key that already moves with its source (e.g. `color1` with `red`, `bright_red` mixed from
/// `red`) stays derived; a derived key whose source didn't move gets a line. Locked keys
/// are never written, and a locked key that would change through its source is pinned to
/// its old value. Nothing changes when the result equals what's there.
public enum PaletteAdjust {
    /// Which keys the global knobs touch.
    public enum Scope: String, CaseIterable, Sendable, Identifiable {
        case all, ansi, bright, neutrals
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .all: "All"
            case .ansi: "ANSI"
            case .bright: "Brights"
            case .neutrals: "Neutrals"
            }
        }
    }

    /// The global knobs. All zero (chroma 1) is the identity.
    public struct Knobs: Sendable, Equatable {
        /// Degrees added to every hue.
        public var hue: Double = 0
        /// Chroma multiplier (1 = unchanged).
        public var chroma: Double = 1
        /// Added to OKLCH lightness (−1…1, useful ±0.2).
        public var lightness: Double = 0
        /// −1 (cool, toward blue) … 1 (warm, toward orange).
        public var temperature: Double = 0
        /// Stretches lightness away from the background's: 0 = unchanged, 0.5 = 50 % further.
        public var contrast: Double = 0

        public init(hue: Double = 0, chroma: Double = 1, lightness: Double = 0, temperature: Double = 0, contrast: Double = 0) {
            self.hue = hue; self.chroma = chroma; self.lightness = lightness
            self.temperature = temperature; self.contrast = contrast
        }

        public var isIdentity: Bool { self == Knobs() }
    }

    // MARK: key sets

    static let hueNames = ["red", "green", "yellow", "blue", "magenta", "cyan"]
    static let brightNames = hueNames.map { "bright_\($0)" }
    /// `color1–6` in hue-name order (red=1, green=2, yellow=3, blue=4, magenta=5, cyan=6).
    static let normalANSI = (1...6).map { "color\($0)" }
    static let brightANSI = (9...14).map { "color\($0)" }
    static let neutralKeys = ["background", "dark_background", "darker_background", "lighter_background",
                              "foreground", "dark_foreground", "light_foreground", "bright_foreground",
                              "muted", "selection", "selection_background", "selection_foreground",
                              "color0", "color7", "color8", "color15"]
    /// The chromatic ANSI keys harmonize pulls (named first, so `colorN` can follow them).
    static let chromaticKeys = hueNames + brightNames + normalANSI + brightANSI

    /// The keys a scope covers, in an order where sources come before what derives from them.
    public static func keys(_ scope: Scope, in d: ThemeDraft) -> [String] {
        switch scope {
        case .all:
            let std = Set(ThemeDraft.standardKeys)
            let extras = d.colors.map(\.key).filter { !std.contains($0) && RGB(hex: d[$0] ?? "") != nil }
            let named = ThemeCompare.keys.filter { !$0.hasPrefix("color") }
            return named + extras + ThemeDraft.ansiKeys
        case .ansi:
            return hueNames + ["orange", "brown"] + brightNames + normalANSI + brightANSI
        case .bright:
            return brightNames + ["color8"] + brightANSI + ["color15"]
        case .neutrals:
            return neutralKeys
        }
    }

    // MARK: colour maths

    /// Warm is toward OKLCH hue 60° (orange), cool the opposite way (240°, blue).
    static let warmHue = 60.0
    static let temperatureStrength = 0.03

    /// One colour through the knobs. `background` is the lightness contrast stretches from.
    public static func transform(_ c: RGB, _ k: Knobs, backgroundL: Double) -> RGB {
        guard !k.isIdentity else { return c }
        var l = c.oklch
        l.h = wrap(l.h + k.hue)
        l.C = max(0, l.C * k.chroma)
        var lab = l.lab
        if k.temperature != 0 {
            let r = warmHue * .pi / 180
            lab.a += k.temperature * temperatureStrength * cos(r)
            lab.b += k.temperature * temperatureStrength * sin(r)
        }
        var L = lab.L + k.lightness
        L = backgroundL + (L - backgroundL) * (1 + k.contrast)
        var out = lab.lch
        out.L = clamp(L)
        return RGB(oklch: out)
    }

    static func wrap(_ h: Double) -> Double {
        let x = h.truncatingRemainder(dividingBy: 360)
        return x < 0 ? x + 360 : x
    }

    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }

    /// Signed shortest turn from `from` to `to`, −180…180.
    static func signedHueDelta(from: Double, to: Double) -> Double {
        var d = (to - from).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// Material's `Blend.harmonize`: turns `h` toward `target` by min(15°, half the distance).
    public static func harmonizedHue(_ h: Double, toward target: Double, amount: Double) -> Double {
        let d = signedHueDelta(from: h, to: target)
        let turn = min(15, abs(d) / 2) * max(0, min(1, amount))
        return wrap(h + (d < 0 ? -turn : turn))
    }

    // MARK: operations

    /// The global knobs over `scope`.
    public static func adjust(_ d: ThemeDraft, _ k: Knobs, scope: Scope) -> ThemeDraft {
        guard !k.isIdentity else { return d }
        let bgL = d.palette.background.oklch.L
        return map(d, keys: keys(scope, in: d)) { _, c in transform(c, k, backgroundL: bgL) }
    }

    /// Pulls the hues of `color1–6` and `color9–14` toward the accent's (0…1). Greys and a
    /// grey accent are left alone.
    public static func harmonize(_ d: ThemeDraft, amount: Double) -> ThemeDraft {
        let acc = d.palette.accent.oklch
        guard amount > 0, acc.C >= 0.03 else { return d }
        return map(d, keys: chromaticKeys) { _, c in
            var l = c.oklch
            guard l.C >= 0.03 else { return c }
            l.h = harmonizedHue(l.h, toward: acc.h, amount: amount)
            return RGB(oklch: l)
        }
    }

    /// Most chroma "Tint neutrals" adds at amount 1.
    static let tintChroma = 0.04

    /// Blends a little of the accent's hue into the neutrals (background, foreground,
    /// `color0/8`, selection), 0…1.
    public static func tintNeutrals(_ d: ThemeDraft, amount: Double) -> ThemeDraft {
        let acc = d.palette.accent.oklch
        let t = max(0, min(1, amount))
        guard t > 0, acc.C >= 0.01 else { return d }
        let r = acc.h * .pi / 180, cap = min(acc.C, tintChroma)
        let keys = ["background", "foreground", "muted", "selection", "color0", "color8"]
        return map(d, keys: keys) { _, c in
            var lab = c.oklab
            lab.a = lab.a * (1 - t) + cap * cos(r) * t
            lab.b = lab.b * (1 - t) + cap * sin(r) * t
            return RGB(oklch: lab.lch)
        }
    }

    public enum BrightMode: String, CaseIterable, Sendable, Identifiable {
        case same, lighter, lighterMuted
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .same: "Same as normal"
            case .lighter: "+ΔL"
            case .lighterMuted: "+ΔL −chroma"
            }
        }
    }

    /// Lightness step at amount 1 (away from the background: lighter on dark themes).
    static let brightStep = 0.12
    /// Share of chroma `lighterMuted` takes off at amount 1.
    static let brightMute = 0.35

    /// One bright from its normal.
    public static func bright(from c: RGB, mode: BrightMode, amount: Double, darkBackground: Bool) -> RGB {
        guard mode != .same else { return c }
        let a = max(0, min(1, amount))
        var l = c.oklch
        l.L = clamp(l.L + brightStep * a * (darkBackground ? 1 : -1))
        if mode == .lighterMuted { l.C *= 1 - brightMute * a }
        return RGB(oklch: l)
    }

    /// Sets `color9–15` (and `bright_*`) from `color1–7`. `color8` has its own control.
    public static func brightsFromNormals(_ d: ThemeDraft, mode: BrightMode, amount: Double) -> ThemeDraft {
        let p = d.palette
        let dark = p.background.oklch.L < 0.5
        var wanted: [(String, RGB)] = []
        for i in 0..<6 {
            guard let n = p.color("color\(i + 1)") else { continue }
            let b = bright(from: n, mode: mode, amount: amount, darkBackground: dark)
            wanted.append((brightNames[i], b))
            wanted.append(("color\(i + 9)", b))
        }
        if let fg = p.color("color7") {
            wanted.append(("color15", bright(from: fg, mode: mode, amount: amount, darkBackground: dark)))
        }
        return assign(d, wanted)
    }

    /// `color8` (comments, autosuggestions) at OKLCH lightness `L`, keeping the background's
    /// hue and tint.
    public static func setComment(_ d: ThemeDraft, lightness L: Double) -> ThemeDraft {
        let bg = d.palette.background.oklch
        return assign(d, [("color8", RGB(oklch: OKLCH(L: clamp(L), C: min(bg.C, 0.05), h: bg.h)))])
    }

    /// `color8`'s contrast against the background.
    public static func commentContrast(_ p: Palette) -> Double {
        p.rgb("color8").contrast(with: p.background)
    }

    // MARK: writing

    /// Runs `f` over the resolved colour of each unlocked key in `keys`.
    static func map(_ d: ThemeDraft, keys: [String], _ f: (String, RGB) -> RGB) -> ThemeDraft {
        let p = d.palette
        var seen = Set<String>()
        var wanted: [(String, RGB)] = []
        for k in keys where !d.isLocked(k) && seen.insert(k).inserted {
            if let c = p.color(k) { wanted.append((k, f(k, c))) }
        }
        return assign(d, wanted)
    }

    /// Writes `wanted` in order (see the type's comment for the rules).
    static func assign(_ d: ThemeDraft, _ wanted: [(String, RGB)]) -> ThemeDraft {
        let before = d.palette
        var out = d
        var now = before
        // Own lines first, so derived keys see where their sources went.
        for (k, w) in wanted where !d.isLocked(k) {
            guard let v = d[k], RGB(hex: v) != nil, now.color(k) != w else { continue }
            out.setColor(k, w.hex)
        }
        now = out.palette
        // A derived key that already moved (with its source) stays derived; one whose
        // source stayed put gets a line. Values we can't read are left alone.
        for (k, w) in wanted where !d.isLocked(k) && d[k] == nil {
            guard let cur = now.color(k), cur != w, cur == before.color(k) else { continue }
            out.setColor(k, w.hex)
            now = out.palette
        }
        // Locks: a locked key that changed through its source keeps its old value.
        for k in ThemeDraft.standardKeys where k != "mode" && d.isLocked(k) {
            guard let old = before.color(k), now.color(k) != old else { continue }
            var pinned = out
            pinned.setColor(k, old.hex)
            let p = pinned.palette
            if p.color(k) == old { out = pinned; now = p }  // color0/7 follow background/foreground
        }
        return out
    }
}
