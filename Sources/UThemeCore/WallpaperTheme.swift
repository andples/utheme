import Foundation

/// A theme made from the desktop picture: "Use My Wallpaper" in the maker, `utheme new
/// --from-wallpaper`, and the app's "Follow my wallpaper" setting, which remakes it
/// whenever the picture changes.
///
/// The theme is one user theme, `wallpaper`, rewritten in place each time, with the
/// picture itself as its background, so applying it leaves the desktop as it is.
public enum WallpaperTheme {
    public static let themeID = "wallpaper"

    /// What the picture is like, from its dominant colours (k-means in OKLab, with the
    /// share of the picture each covers).
    public struct Analysis: Sendable, Equatable {
        /// The colour covering most of the picture: tints the background.
        public var base: OKLCH
        /// The most eye-catching colour: big enough to matter, colourful, not too dark.
        public var accent: OKLCH
        /// A second, clearly different colour, if the picture has one.
        public var second: OKLCH?
        /// Coverage-weighted lightness (0...1) and chroma of the whole picture.
        public var lightness: Double
        public var chroma: Double
    }

    public static func analyze(pixels: [RGB]) -> Analysis? {
        let clusters = ThemeGenerator.dominantClusters(pixels: pixels, k: 8, iterations: 14)
            .map { (lch: $0.color.oklch, share: $0.share) }
        guard let base = clusters.first else { return nil }
        let lightness = clusters.reduce(0) { $0 + $1.lch.L * $1.share }
        let chroma = clusters.reduce(0) { $0 + $1.lch.C * $1.share }

        // Salience: colour matters most, area counts with diminishing returns (a small
        // vivid flower beats a big dull field), and near-black/near-white can't be accents.
        func salience(_ c: (lch: OKLCH, share: Double)) -> Double {
            guard c.lch.C > 0.035, c.share > 0.008, c.lch.L > 0.25, c.lch.L < 0.96 else { return 0 }
            return c.lch.C * sqrt(c.share) * (1 - 0.8 * abs(c.lch.L - 0.68))
        }
        let ranked = clusters.map { ($0, salience($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }

        let accent: OKLCH
        if let top = ranked.first?.0.lch {
            accent = top
        } else if base.lch.C > 0.015 {
            // A nearly grey picture: a quiet accent in its own hue.
            accent = OKLCH(L: 0.7, C: 0.08, h: base.lch.h)
        } else {
            accent = OKLCH(L: 0.7, C: 0.06, h: 250)
        }
        let second = ranked.dropFirst().first { r in
            hueDistance(r.0.lch.h, accent.h) > 40 && r.1 > (ranked.first?.1 ?? 0) * 0.25
        }?.0.lch
        return Analysis(base: base.lch, accent: accent, second: second, lightness: lightness, chroma: chroma)
    }

    /// A recipe for the analysis. `mode` nil: light for a bright picture, else dark.
    public static func recipe(_ a: Analysis, mode: ThemeRecipe.Mode? = nil, name: String = "Wallpaper") -> ThemeRecipe {
        let m = mode ?? (a.lightness > 0.62 ? .light : .dark)
        // A colourful picture gets a more tinted background; a muted one stays near grey.
        let intensity = max(0.12, min(0.65, a.chroma / 0.11 * 0.5))
        // Tint the background with the picture's main colour when it has one.
        let tint = a.base.C > 0.02 ? RGB(oklch: OKLCH(L: 0.6, C: max(a.base.C, 0.05), h: a.base.h)) : nil
        // Keep the accent's hue and colourfulness; the generator fixes lightness for contrast.
        let accent = RGB(oklch: OKLCH(L: 0.72, C: min(0.2, max(0.07, a.accent.C)), h: a.accent.h))
        return ThemeRecipe(accent: accent, secondary: tint,
                           tertiary: a.second.map { RGB(oklch: OKLCH(L: 0.72, C: min(0.18, max(0.06, $0.C)), h: $0.h)) },
                           mode: m, intensity: intensity, name: name)
    }

    /// A fingerprint of the picture and the choices, so an unchanged wallpaper isn't redone.
    public static func fingerprint(image: URL, mode: ThemeRecipe.Mode?) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: image.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        return "\(image.path)|\(Int(mtime))|\(size)|\(mode?.rawValue ?? "auto")"
    }

    /// Whether `image` is utheme's own (a theme's background or a generated wallpaper),
    /// i.e. utheme set it while switching themes, not the user.
    public static func isUthemeImage(_ image: URL, paths: Paths, library: ThemeLibrary) -> Bool {
        let p = image.resolvingSymlinksInPath().path
        let dirs = [paths.dataDir, paths.configDir, paths.stateDir] + library.themes.map(\.directory)
        return dirs.contains { p.hasPrefix($0.resolvingSymlinksInPath().path + "/") }
    }

    /// The fingerprint the saved wallpaper theme was made from, if any.
    public static func savedFingerprint(paths: Paths) -> String? {
        let meta = paths.userThemesDir.appendingPathComponent(themeID).appendingPathComponent("utheme.toml")
        return (try? TOML.parse(contentsOf: meta))?.lookup("wallpaper.fingerprint")?.string
    }

    /// Writes the `wallpaper` user theme: colours from `recipe`, `image` copied in as its
    /// background. Only utheme's own folder is written.
    public static func save(_ recipe: ThemeRecipe, image: URL?, fingerprint: String, paths: Paths) throws {
        let fm = FileManager.default
        let dir = paths.userThemesDir.appendingPathComponent(themeID)
        // A theme of the user's own that happens to be called "Wallpaper" isn't ours to rewrite.
        if savedFingerprint(paths: paths) == nil { _ = try Importer.setAside(themeID, paths: paths) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = ThemeGenerator.files(recipe, id: themeID)
        try atomicWrite(f.colors, to: dir.appendingPathComponent("colors.toml"))
        var meta = f.meta.replacingOccurrences(of: "author = \"utheme theme maker\"", with: "author = \"utheme, from your wallpaper\"")
            .replacingOccurrences(of: "tags = [\"custom\"]", with: "tags = [\"custom\", \"wallpaper\"]")
        meta += "\n[wallpaper]\nfingerprint = \(TOML.quote(fingerprint))\n"
        let bg = dir.appendingPathComponent("backgrounds")
        if let image {
            // A new name each time, so macOS sees a new file.
            try fm.createDirectory(at: bg, withIntermediateDirectories: true)
            let old = ((try? fm.contentsOfDirectory(atPath: bg.path)) ?? []).filter { $0.hasPrefix("wallpaper-") }
            let ext = image.pathExtension.isEmpty ? "jpg" : image.pathExtension.lowercased()
            var h: UInt32 = 2166136261  // FNV-1a, stable across runs (hashValue isn't)
            for b in fingerprint.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
            let stamp = String(h, radix: 36)
            let dest = bg.appendingPathComponent("wallpaper-\(stamp).\(ext)")
            // A hard link is instant and costs no space; copy across volumes.
            if !fm.fileExists(atPath: dest.path), (try? fm.linkItem(at: image, to: dest)) == nil { try fm.copyItem(at: image, to: dest) }
            // The old one goes last: the desktop may be showing it, and then it's `image` itself.
            for n in old where n != dest.lastPathComponent { try? fm.removeItem(at: bg.appendingPathComponent(n)) }
            meta += "source = \(TOML.quote(image.path))\n"
        }
        try atomicWrite(meta, to: dir.appendingPathComponent("utheme.toml"))
    }
}

extension Engine {
    /// Makes (or remakes) the wallpaper theme from `image`'s pixels. Returns false when
    /// the theme already matches this picture and mode (nothing written), unless `force`.
    @discardableResult
    public func makeWallpaperTheme(image: URL, pixels: [RGB], mode: ThemeRecipe.Mode? = nil,
                                   force: Bool = false) throws -> Bool {
        let print = WallpaperTheme.fingerprint(image: image, mode: mode)
        if !force, WallpaperTheme.savedFingerprint(paths: paths) == print, library.theme(WallpaperTheme.themeID) != nil {
            return false
        }
        guard let analysis = WallpaperTheme.analyze(pixels: pixels) else {
            throw UThemeError.invalid("couldn't read any colours from \(image.lastPathComponent)")
        }
        let recipe = WallpaperTheme.recipe(analysis, mode: mode)
        try withLock { try WallpaperTheme.save(recipe, image: image, fingerprint: print, paths: paths) }
        reload()
        return true
    }
}
