import Foundation

/// The roles the large live preview (and the Studio canvas) paint with, worked out from a
/// theme's resolved palette the way the real integrations read it (docs/NEXT.md track C):
///
/// - terminals use `color0–15`, `background` / `foreground`, `cursor` and the selection
///   pair, as the Ghostty / kitty / Alacritty templates write them;
/// - editors and app chrome use `background`, `dark_background` (sidebars, like Zen's
///   `--sidebar-background-color`), `foreground`, `muted`, `selection_background` and
///   `accent`, with `background` as the text on the accent (VS Code's `button.foreground`,
///   tmux's current window);
/// - the menu bar follows `mode`, and folders and the desktop selection follow the macOS
///   preset accent the accent adapter picks (`MacSystem.accent(for:)`), not the exact colour.
///
/// Two roles are nudged so chrome text stays readable whatever the theme does: `dimText`
/// (labels, inactive tabs) and `onAccent`. Everything else is the theme's own colour.
/// Pure data, no AppKit, so it's tested on Linux over every bundled theme.
public struct ScenePalette: Sendable, Equatable {
    /// The macOS accent utheme would set for this theme, with both appearance variants.
    public struct MacAccent: Sendable, Equatable {
        /// `graphite`, `red` … `pink`, or `multicolor` (shown as blue, like macOS).
        public var name: String
        /// The `AppleAccentColor` value; nil for multicolor.
        public var value: Int?
        public var light: RGB
        public var dark: RGB
        public func color(light isLight: Bool) -> RGB { isLight ? light : dark }
        /// "Graphite", "Blue" … for labels.
        public var displayName: String { name.prefix(1).uppercased() + name.dropFirst() }

        public init(name: String, value: Int?, light: RGB, dark: RGB) {
            self.name = name
            self.value = value
            self.light = light
            self.dark = dark
        }
    }

    public let palette: Palette
    public let isLight: Bool

    // Surfaces
    public let background: RGB
    /// Sidebars, title bars, status lines: `dark_background`.
    public let surface: RGB
    /// Deeper wells: `darker_background`.
    public let sunken: RGB
    /// Raised fields and the selected tab: `lighter_background`.
    public let raised: RGB
    /// A hairline divider between panes.
    public let line: RGB

    // Text
    public let text: RGB
    public let brightText: RGB
    /// Secondary labels and inactive tabs: `dark_foreground` or `muted`, nudged toward the
    /// foreground when it would be too faint on the surface.
    public let dimText: RGB
    /// Comments and line numbers, as editors use them: `muted`, as is.
    public let comment: RGB

    // Selection and accent
    public let selection: RGB
    public let selectionText: RGB
    public let accent: RGB
    /// Text on the accent: `background` when it reads, else black or white.
    public let onAccent: RGB

    // Hues (the named keys editors and apps use)
    public let red, orange, yellow, green, cyan, blue, magenta: RGB

    // Terminal
    /// `color0–15`.
    public let ansi: [RGB]
    public let cursor: RGB

    public let macAccent: MacAccent

    /// What chrome text must reach on the surface it sits on.
    public static let dimTextContrast = 3.0
    public static let onAccentContrast = 3.0

    public init(palette p: Palette, accentOverride: String? = nil) {
        palette = p
        isLight = p.isLight
        background = p.background
        surface = p.color("dark_background") ?? p.background
        sunken = p.color("darker_background") ?? surface
        raised = p.color("lighter_background") ?? p.background
        text = p.foreground
        brightText = p.color("bright_foreground") ?? p.foreground
        line = p.background.mixed(with: p.foreground, p.isLight ? 0.14 : 0.11)
        comment = p.rgb("muted")

        let grounds = [p.color("dark_background") ?? p.background, p.background]
        let dimCandidates = [p.color("dark_foreground"), p.color("muted")].compactMap { $0 }
        dimText = dimCandidates.first { c in grounds.allSatisfy { c.contrast(with: $0) >= Self.dimTextContrast } }
            ?? Self.readable(dimCandidates.first ?? p.foreground, toward: p.foreground, on: grounds, min: Self.dimTextContrast + 0.3)

        selection = p.color("selection_background") ?? p.rgb("selection")
        selectionText = p.color("selection_foreground") ?? p.foreground
        accent = p.accent
        onAccent = Self.textOn(p.accent, preferred: p.background)

        red = p.rgb("red"); orange = p.rgb("orange"); yellow = p.rgb("yellow"); green = p.rgb("green")
        cyan = p.rgb("cyan"); blue = p.rgb("blue"); magenta = p.rgb("magenta")
        ansi = p.ansi
        cursor = p.rgb("cursor")

        let chosen = MacSystem.accent(for: p, override: accentOverride)
        let variants = MacSystem.accentColors(chosen.name)
        macAccent = MacAccent(name: chosen.name, value: chosen.value, light: variants.light, dark: variants.dark)
    }

    public init(theme: Theme) { self.init(palette: theme.palette, accentOverride: theme.meta.accent) }

    /// The macOS accent in this theme's appearance (folders, the desktop selection).
    public var macAccentColor: RGB { macAccent.color(light: isLight) }

    /// Colours for the made-up wallpaper when a theme has no picture: soft blooms of these
    /// over `background` (accent top left, magenta bottom right, cyan, yellow).
    public var wallpaperBlooms: [RGB] { [accent, magenta, cyan, yellow] }

    /// `preferred` if it reads on `fill`, else whichever of black and white reads better.
    public static func textOn(_ fill: RGB, preferred: RGB) -> RGB {
        if preferred.contrast(with: fill) >= onAccentContrast { return preferred }
        let black = RGB(0x11, 0x11, 0x11), white = RGB(0xff, 0xff, 0xff)
        return black.contrast(with: fill) >= white.contrast(with: fill) ? black : white
    }

    /// `c` moved toward `target` in small steps until it reaches `min` on every surface
    /// (or `target` itself).
    static func readable(_ c: RGB, toward target: RGB, on surfaces: [RGB], min: Double) -> RGB {
        var t = 0.0
        while t < 1 {
            let x = c.mixed(with: target, t)
            if surfaces.allSatisfy({ x.contrast(with: $0) >= min }) { return x }
            t += 0.05
        }
        return target
    }
}
