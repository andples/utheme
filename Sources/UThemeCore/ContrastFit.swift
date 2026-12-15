import Foundation

// Studio tricks: contrast targets and the light/dark twin (docs/STUDIO.md "Studio tricks:
// Contrast targets and twin"). Pure colour maths over a `ThemeDraft`: the Studio calls
// these inside `StudioModel.edit`, so undo, history and autosave see one ordinary edit.

/// Which contrast number a target is in.
public enum ContrastMetric: String, Sendable, Codable, CaseIterable, Identifiable {
    /// WCAG 2 ratio, 1…21.
    case wcag
    /// APCA 0.0.98G-4g lightness contrast, |Lc| 0…~108.
    case apca
    public var id: String { rawValue }
    public var label: String { self == .wcag ? "WCAG ratio" : "APCA Lc" }

    /// How a value reads in this metric ("4.5:1", "Lc 60").
    public func format(_ v: Double) -> String {
        self == .wcag ? String(format: "%.1f:1", v) : String(format: "Lc %.0f", v)
    }
}

/// APCA (Accessible Perceptual Contrast Algorithm) 0.0.98G-4g, the constants of
/// apca-w3 0.1.9. Text on background; positive for dark text on light, negative for
/// light text on dark.
public enum APCA {
    static let mainTRC = 2.4
    static let sR = 0.2126729, sG = 0.7151522, sB = 0.0721750
    static let normBG = 0.56, normTXT = 0.57, revTXT = 0.62, revBG = 0.65
    static let blkThrs = 0.022, blkClmp = 1.414
    static let scale = 1.14, loOffset = 0.027, loClip = 0.1, deltaYmin = 0.0005

    /// Screen luminance Y the APCA way (plain 2.4 power, no sRGB toe), soft-clamped near black.
    static func y(_ c: RGB) -> Double {
        let (r, g, b) = c.unit
        let y = sR * pow(r, mainTRC) + sG * pow(g, mainTRC) + sB * pow(b, mainTRC)
        return y > blkThrs ? y : y + pow(blkThrs - y, blkClmp)
    }

    /// Lc of `text` on `background`.
    public static func lc(text: RGB, background: RGB) -> Double {
        let yt = y(text), yb = y(background)
        guard abs(yb - yt) >= deltaYmin else { return 0 }
        if yb > yt {
            let s = (pow(yb, normBG) - pow(yt, normTXT)) * scale
            return s < loClip ? 0 : (s - loOffset) * 100
        } else {
            let s = (pow(yb, revBG) - pow(yt, revTXT)) * scale
            return s > -loClip ? 0 : (s + loOffset) * 100
        }
    }
}

/// The Studio session's contrast targets: per key, in one metric. Not theme data: nothing
/// here is written to colors.toml or utheme.toml.
public struct ContrastTargets: Sendable, Equatable, Codable {
    public var metric: ContrastMetric
    /// Target key → wanted contrast. A key that's missing has no target.
    public var values: [String: Double]

    public init(metric: ContrastMetric = .wcag, values: [String: Double]? = nil) {
        self.metric = metric
        self.values = values ?? Self.defaults(metric)
    }

    /// The keys a target can be set on, in list order. `color0`, `color7` and `color15`
    /// aren't: Omarchy makes them `background`, `foreground` and `bright_foreground`
    /// (the latter two have targets as `foreground` and `cursor`).
    public static let keys: [String] = ["foreground", "cursor", "selection"]
        + [1, 2, 3, 4, 5, 6, 8, 9, 10, 11, 12, 13, 14].map { "color\($0)" }

    /// Text 10:1, bright text (cursor) 12:1, foreground on selection 7:1, ANSI 4.5:1,
    /// `color8` (comments, muted) 3:1; APCA Lc 90 / 95 / 75 / 60 / 45.
    public static func defaults(_ metric: ContrastMetric) -> [String: Double] {
        let wcag = metric == .wcag
        var out: [String: Double] = [
            "foreground": wcag ? 10 : 90,
            "cursor": wcag ? 12 : 95,
            "selection": wcag ? 7 : 75,
        ]
        for k in keys where k.hasPrefix("color") { out[k] = wcag ? 4.5 : 60 }
        out["color8"] = wcag ? 3 : 45
        return out
    }

    public subscript(_ key: String) -> Double? {
        get { values[key] }
        set { values[key] = newValue }
    }

    /// The same targets in the other metric (defaults; the numbers don't translate).
    public func switched(to m: ContrastMetric) -> ContrastTargets {
        m == metric ? self : ContrastTargets(metric: m)
    }
}

public enum ContrastFit {
    /// One row of the targets panel.
    public struct Row: Sendable, Equatable, Identifiable {
        public var key: String
        /// The raw key a fit changes (`cursor` → `bright_foreground`, `color1` → `red`, ...).
        public var editKey: String
        public var against: String
        public var current: Double
        public var target: Double?
        public var locked: Bool
        public var id: String { key }
        /// Within tolerance of the target (fits move to the target, not just past it).
        public func onTarget(_ m: ContrastMetric) -> Bool {
            guard let target else { return true }
            return abs(current - target) <= tolerance(m)
        }
        public func passes() -> Bool { target.map { current >= $0 - 1e-9 } ?? true }
    }

    /// How close a fit gets with 8-bit colours.
    public static func tolerance(_ m: ContrastMetric) -> Double { m == .wcag ? 0.15 : 1.5 }

    static let ansiSource: [String: String] = [
        "color1": "red", "color2": "green", "color3": "yellow", "color4": "blue",
        "color5": "magenta", "color6": "cyan", "color8": "muted", "color9": "bright_red",
        "color10": "bright_green", "color11": "bright_yellow", "color12": "bright_blue",
        "color13": "bright_magenta", "color14": "bright_cyan", "color15": "bright_foreground",
    ]

    /// The raw key whose line a fit of `key` writes: an overridden `colorN` itself, else
    /// the named key Omarchy derives it from; `cursor` is always `bright_foreground`.
    public static func editKey(for key: String, in d: ThemeDraft) -> String {
        if key == "cursor" { return "bright_foreground" }
        if d.isOverridden(key) { return key }
        return ansiSource[key] ?? key
    }

    /// What `key` is measured against, and whether `key` is the surface (selection: the
    /// foreground is the text on it).
    public static func reference(for key: String) -> (key: String, keyIsSurface: Bool) {
        key == "selection" ? ("foreground", true) : ("background", false)
    }

    /// Contrast of `text` on `surface` in `metric` (APCA as |Lc|).
    public static func measure(text: RGB, on surface: RGB, _ metric: ContrastMetric) -> Double {
        metric == .wcag ? text.contrast(with: surface) : abs(APCA.lc(text: text, background: surface))
    }

    static func measure(_ c: RGB, ref: RGB, surface: Bool, _ m: ContrastMetric) -> Double {
        surface ? measure(text: ref, on: c, m) : measure(text: c, on: ref, m)
    }

    /// The colour with `c`'s hue and chroma (chroma reduced into sRGB where needed) whose
    /// contrast against `ref` is `target`: OKLCH lightness found by bisection on one side
    /// of `ref` (`lighter`, or the side `c` is on). It meets the target at the 8-bit colour
    /// (as close as rounding allows). When the side can't reach it, the other side is
    /// tried; failing both, the most contrasting end is returned.
    public static func solve(_ c: OKLCH, against ref: RGB, target: Double, metric: ContrastMetric,
                             keyIsSurface: Bool = false, lighter: Bool? = nil) -> RGB {
        let refL = ref.oklch.L
        func at(_ L: Double) -> RGB { RGB(oklch: OKLCH(L: max(0, min(1, L)), C: c.C, h: c.h)) }
        func m(_ L: Double) -> Double { measure(at(L), ref: ref, surface: keyIsSurface, metric) }
        func onSide(_ up: Bool) -> (RGB, reached: Bool) {
            let end: Double = up ? 1 : 0
            guard m(end) >= target else { return (at(end), false) }
            var lo = refL, hi = end   // lo: under the target (or at ref), hi: meets it
            for _ in 0..<40 {
                let mid = (lo + hi) / 2
                if m(mid) >= target { hi = mid } else { lo = mid }
            }
            return (at(hi), true)
        }
        let first = lighter ?? (c.L >= refL)
        let a = onSide(first)
        if a.reached { return a.0 }
        let b = onSide(!first)
        if b.reached { return b.0 }
        return measure(a.0, ref: ref, surface: keyIsSurface, metric) >= measure(b.0, ref: ref, surface: keyIsSurface, metric) ? a.0 : b.0
    }

    /// The targets panel: every target key, its current contrast and its target.
    public static func rows(_ d: ThemeDraft, _ t: ContrastTargets) -> [Row] {
        let p = d.palette
        return ContrastTargets.keys.compactMap { key in
            let (refKey, surface) = reference(for: key)
            guard let c = p.color(key), let ref = p.color(refKey) else { return nil }
            let edit = editKey(for: key, in: d)
            return Row(key: key, editKey: edit, against: refKey,
                       current: measure(c, ref: ref, surface: surface, t.metric),
                       target: t[key], locked: d.isLocked(key) || d.isLocked(edit))
        }
    }

    /// `key` moved to its target (lightness only); unchanged when it has no target or
    /// it (or the key it writes) is locked.
    public static func fitted(_ d: ThemeDraft, key: String, _ t: ContrastTargets) -> ThemeDraft {
        var d = d
        fit(&d, key: key, t)
        return d
    }

    /// Every target key fitted, in panel order (foreground before what's measured on it).
    /// A raw key written by an earlier row isn't moved again.
    public static func fittedAll(_ d: ThemeDraft, _ t: ContrastTargets) -> ThemeDraft {
        var d = d
        var done = Set<String>()
        for key in ContrastTargets.keys {
            let edit = editKey(for: key, in: d)
            guard !done.contains(edit) else { continue }
            if fit(&d, key: key, t) { done.insert(edit) }
        }
        return d
    }

    @discardableResult
    static func fit(_ d: inout ThemeDraft, key: String, _ t: ContrastTargets) -> Bool {
        guard let target = t[key] else { return false }
        let edit = editKey(for: key, in: d)
        guard !d.isLocked(key), !d.isLocked(edit) else { return false }
        let p = d.palette
        let (refKey, surface) = reference(for: key)
        guard let c = p.color(key), let ref = p.color(refKey) else { return false }
        if abs(measure(c, ref: ref, surface: surface, t.metric) - target) <= tolerance(t.metric) / 3 { return true }
        let out = solve(c.oklch, against: ref, target: target, metric: t.metric, keyIsSurface: surface)
        if out != c { d.setColor(edit, out.hex) }
        return true
    }

    // MARK: - light/dark twin

    static let surfaces: [String] = ["background", "dark_background", "darker_background", "lighter_background"]
    /// Raw key → the target key whose target it takes in the twin.
    static let twinTarget: [String: String] = {
        var m: [String: String] = ["foreground": "foreground", "bright_foreground": "cursor", "selection": "selection"]
        for (k, src) in ansiSource where k != "color15" { m[src] = k; m[k] = k }
        return m
    }()

    /// The opposite-mode partner of `d` as a new draft (`d` is untouched): surfaces
    /// mirrored around the middle of OKLCH lightness (the background kept in a usable
    /// band), every other colour keeps its hue and chroma and is re-solved to the same
    /// contrast against the new background: its target where it has one, else the
    /// contrast it had (colourful keys at most the ANSI default). `mode` and `light.mode` flip; `variant_of` points at the original.
    /// Per-app override files aren't carried over (they'd be in the old mode's colours).
    public static func twin(of d: ThemeDraft, targets t: ContrastTargets) -> ThemeDraft {
        let toLight = !d.isLight
        let p = d.palette
        var out = d
        out.id = ThemeDraft.newID()
        out.themeID = nil
        out.origin = nil
        out.sourceDirectory = nil
        out.files = [:]
        out.folders = []
        // Solved here to their contrast targets; left auto, the next edit would recompute them.
        out.autoKeys = []
        out.meta.name = twinName(d.name, light: toLight)
        out.meta.family = d.meta.family ?? d.name
        out.meta.variantOf = d.themeID
        out.meta.appearance = d.meta.appearance.map { _ in toLight ? "light" : "dark" }
        out.set("mode", toLight ? "light" : "dark")
        out.lightModeFile = toLight

        guard let oldBG = p.color("background") else { return out }
        let bgL = oldBG.oklch.L
        let band: ClosedRange<Double> = toLight ? 0.93...0.985 : 0.14...0.26
        let newBGL = min(band.upperBound, max(band.lowerBound, 1 - bgL))
        func shifted(_ c: RGB, by dl: Double) -> RGB {
            let l = c.oklch
            // Light surfaces show a tint more than dark ones: a little less chroma going light.
            return RGB(oklch: OKLCH(L: max(0, min(1, newBGL + dl)), C: l.C * (toLight ? 0.6 : 1), h: l.h))
        }
        // Surfaces: darker variants stay darker, `lighter_background` (and selection) flip side.
        for k in surfaces {
            guard d[k] != nil, let c = p.color(k) else { continue }
            let dl = c.oklch.L - bgL
            out.set(k, shifted(c, by: k == "lighter_background" ? -dl : dl).hex)
        }
        guard let newBG = out.palette.color("background") else { return out }

        func target(_ key: String, _ c: RGB, against old: RGB, surface: Bool = false) -> Double {
            if let tk = twinTarget[key], let v = t[tk] { return v }
            let had = measure(c, ref: old, surface: surface, t.metric)
            // Untargeted colours (accent, orange, ...) keep their contrast, but not more than
            // the ANSI target: a pastel at 9:1 on dark would turn near-black on light.
            return c.oklch.C > 0.04 ? min(had, t.metric == .wcag ? 4.5 : 60) : had
        }
        // Text-like colours, foreground first (selection and selection_foreground hang off it).
        let text = d.colors.map(\.key).filter { k in
            !surfaces.contains(k) && k != "selection" && k != "selection_foreground" && k != "mode"
                && !["color0", "color7"].contains(k) && RGB(hex: d[k] ?? "") != nil
        }.sorted { ($0 == "foreground" ? 0 : 1) < ($1 == "foreground" ? 0 : 1) }
        for k in text {
            guard let c = RGB(hex: d[k] ?? "") else { continue }
            let goal = target(k, c, against: oldBG)
            out.set(k, solve(c.oklch, against: newBG, target: goal, metric: t.metric, lighter: !toLight).hex)
        }
        let fgOld = p.color("foreground"), fgNew = out.palette.color("foreground")
        if d["selection"] != nil, let s = p.color("selection"), let fgOld, let fgNew {
            let flipped = shifted(s, by: -(s.oklch.L - bgL))
            let goal = target("selection", s, against: fgOld, surface: true)
            // On the background's side of the foreground (a surface, not text).
            out.set("selection", solve(flipped.oklch, against: fgNew, target: goal, metric: t.metric,
                                       keyIsSurface: true, lighter: toLight).hex)
        }
        if d["selection_foreground"] != nil, let c = p.color("selection_foreground"), let sOld = p.color("selection"),
           let sNew = out.palette.color("selection") {
            let goal = measure(text: c, on: sOld, t.metric)
            let lighter = sNew.oklch.L < 0.5
            out.set("selection_foreground", solve(c.oklch, against: sNew, target: goal, metric: t.metric, lighter: lighter).hex)
        }
        return out
    }

    /// "Rosé Dark" → "Rosé Light"; otherwise " Light" / " Dark" is added.
    public static func twinName(_ name: String, light: Bool) -> String {
        let from = light ? " Dark" : " Light", to = light ? " Light" : " Dark"
        if name.hasSuffix(from) { return String(name.dropLast(from.count)) + to }
        return name + to
    }
}
