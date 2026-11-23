import Foundation

/// The Studio's Simple mode (docs/STUDIO.md "Simple mode: core and auto keys"): eleven
/// *core* keys a person picks, and every other named key computed from them in OKLCH.
/// Auto keys are written to colors.toml like any other key (Omarchy's own fallbacks are
/// poor: `lighter_background` falls back to `background`, `muted` to `foreground`), so
/// `Palette.resolve` is untouched and the theme looks the same everywhere.
///
/// The rules mirror `ThemeGenerator` where it has one (surface steps, the bright rule and
/// its contrast targets), so recipe themes and auto keys agree.
public enum AutoKeys {
    /// The keys Simple mode shows.
    public static let core: [String] = ["background", "foreground", "accent", "muted", "selection",
                                        "red", "yellow", "green", "cyan", "blue", "magenta"]
    /// The keys that can be auto: every other named key the Roles list shows (`color0–15`
    /// stay Omarchy-derived).
    public static let autoable: [String] = StudioRoles.groups.filter { $0.name != "ANSI 16" }
        .flatMap(\.keys).filter { !core.contains($0) }

    static let hueNames = ["red", "yellow", "green", "cyan", "blue", "magenta"]

    /// Every auto key's value from a resolved palette's core keys.
    public static func compute(_ p: Palette) -> [String: String] {
        var core: [String: RGB] = [:]
        for k in Self.core { if let c = p.color(k) { core[k] = c } }
        return compute(core: core, light: p.isLight)
    }

    /// Every auto key's value from the core colours (a missing core key skips the rules
    /// that need it). Pure and deterministic.
    public static func compute(core c: [String: RGB], light: Bool) -> [String: String] {
        var out: [String: String] = [:]
        guard let bgRGB = c["background"] else { return out }
        let bg = bgRGB.oklch
        let dark = !light
        func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
        func at(_ base: OKLCH, dl: Double, cScale: Double = 1) -> RGB {
            RGB(oklch: OKLCH(L: clamp(base.L + dl), C: base.C * cScale, h: base.h))
        }

        // Surfaces: ThemeGenerator's steps. lighter_background moves toward the foreground.
        out["dark_background"] = at(bg, dl: dark ? -0.035 : -0.03).hex
        out["darker_background"] = at(bg, dl: dark ? -0.07 : -0.06).hex
        out["lighter_background"] = at(bg, dl: dark ? 0.06 : -0.05).hex

        if let fgRGB = c["foreground"] {
            let fg = fgRGB.oklch
            // Away from the background: lighter on dark themes, darker on light ones.
            let away: Double = fg.L >= bg.L ? 1 : -1
            // dark_foreground: part way to the background, still readable (like muted).
            let mid = OKLab(L: fg.L + (bg.L - fg.L) * 0.45,
                            a: fgRGB.oklab.a * 0.55 + bgRGB.oklab.a * 0.45,
                            b: fgRGB.oklab.b * 0.55 + bgRGB.oklab.b * 0.45).lch
            out["dark_foreground"] = ThemeGenerator.solve(mid, against: bgRGB, minContrast: 4.5).hex
            out["light_foreground"] = at(fg, dl: 0.03 * away, cScale: 0.9).hex
            out["bright_foreground"] = at(fg, dl: 0.07 * away, cScale: 0.8).hex
            // Text on the selection: the foreground, moved until it reads on it.
            if let sel = c["selection"] {
                out["selection_foreground"] = ThemeGenerator.solve(fg, against: sel, minContrast: 4.5).hex
            }
        }

        // orange: halfway between red and yellow in hue, lightness and chroma.
        let ansiTarget = dark ? 4.5 : 4.0
        if let r = c["red"]?.oklch, let y = c["yellow"]?.oklch {
            let h = ThemeGenerator.blendHue(r.h, y.h, 0.5)
            let o = ThemeGenerator.solve(OKLCH(L: (r.L + y.L) / 2, C: (r.C + y.C) / 2, h: h),
                                         against: bgRGB, minContrast: ansiTarget)
            out["orange"] = o.hex
            // brown: orange, darker and a little duller.
            let ol = o.oklch
            out["brown"] = RGB(oklch: OKLCH(L: clamp(ol.L * 0.7), C: ol.C * 0.75, h: ol.h)).hex
        }

        // Brights: ThemeGenerator's rule from the normal: lightness a step away from the
        // background, chroma ×0.9, then the bright contrast target.
        for name in hueNames {
            guard let n = c[name] else { continue }
            let l = n.oklch
            var b = ThemeGenerator.solve(OKLCH(L: clamp(min(0.97, l.L + (dark ? 0.07 : -0.06))), C: l.C * 0.9, h: l.h),
                                         against: bgRGB, minContrast: dark ? 5.5 : 4.5)
            if b == n {
                // Already at the end of the range: step the other way so it still differs.
                b = RGB(oklch: OKLCH(L: clamp(l.L + (dark ? -0.05 : 0.05)), C: l.C * 0.9, h: l.h))
            }
            out["bright_\(name)"] = b.hex
        }
        return out
    }
}

extension ThemeDraft {
    /// Every auto key not locked gets its computed value (a line in colors.toml). Locked
    /// keys are never recomputed. Run after every Studio edit, so an auto key is always
    /// what the core keys make it.
    public mutating func recomputeAuto() {
        guard !autoKeys.isEmpty else { return }
        let values = AutoKeys.compute(palette)
        for k in AutoKeys.autoable where autoKeys.contains(k) && !isLocked(k) {
            if let v = values[k], self[k] != v { set(k, v) }
        }
    }

    /// Non-core keys a person set by hand stop being auto.
    public mutating func makeManual<S: Sequence>(_ keys: S) where S.Element == String {
        autoKeys.subtract(keys)
    }

    /// Turns `keys` (non-core only) auto and recomputes them.
    public mutating func makeAuto<S: Sequence>(_ keys: S) where S.Element == String {
        autoKeys.formUnion(Set(keys).intersection(AutoKeys.autoable))
        recomputeAuto()
    }

    /// Non-core keys that are manual (shown in Simple mode so nothing set by hand hides).
    public var manualNonCore: [String] { AutoKeys.autoable.filter { !autoKeys.contains($0) } }
}
