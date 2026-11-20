import Foundation

/// "What is this?" for the Studio canvas (docs/STUDIO.md: clicking any coloured element
/// selects its key). The scene tiles paint only with a `ScenePalette`, so every flat
/// colour on the canvas is some key's resolved colour. The app renders the scene to a
/// bitmap; this finds the colour under the pointer and the keys that paint it, and the
/// pixels a key paints (for highlighting it). The tiles need no changes, so the picker's
/// large preview, which draws the same tiles, is unaffected.
public struct ScenePick: Sendable, Equatable {
    /// Which keys come first when several share a colour: terminals paint with
    /// `color0–15`, apps and editors with the named keys.
    public enum Context: Sendable { case terminal, app }

    /// One colour on the canvas and the keys that paint it, in Roles-list order.
    public struct Candidate: Sendable, Equatable {
        public var color: RGB
        public var keys: [String]
    }

    public let candidates: [Candidate]

    public init(scene: ScenePalette) {
        let p = scene.palette
        var list: [Candidate] = []
        func add(_ c: RGB, _ key: String) {
            if let i = list.firstIndex(where: { $0.color == c }) {
                if !list[i].keys.contains(key) { list[i].keys.append(key) }
            } else {
                list.append(Candidate(color: c, keys: [key]))
            }
        }
        for k in StudioRoles.keys { if let c = p.color(k) { add(c, k) } }
        // Roles the scene nudges or picks from a key: still that key's doing.
        let has = { (c: RGB) in list.contains { $0.color == c } }
        if let source = ["dark_foreground", "muted"].first(where: { p.color($0) != nil }), !has(scene.dimText) {
            add(scene.dimText, source)
        }
        if !has(scene.macAccentColor) { add(scene.macAccentColor, "accent") }
        if !has(scene.selection) { add(scene.selection, "selection") }
        if !has(scene.cursor) { add(scene.cursor, "bright_foreground") }
        candidates = list
    }

    public var colors: [RGB] { candidates.map(\.color) }

    /// Every colour on the canvas that `key` paints (its own, plus roles made from it).
    public func colors(of key: String) -> [RGB] {
        candidates.filter { $0.keys.contains(key) }.map(\.color)
    }

    /// The keys that paint `color`, best first for `context`; empty when no key does.
    public func keys(for color: RGB, context: Context = .app, tolerance: Int = 2) -> [String] {
        guard let c = candidates.min(by: { Self.diff($0.color, color) < Self.diff($1.color, color) }),
              Self.close(c.color, color, tolerance) else { return [] }
        switch context {
        case .app: return c.keys
        case .terminal:
            let ansi = c.keys.filter { ThemeDraft.ansiKeys.contains($0) }
            return ansi + c.keys.filter { !ThemeDraft.ansiKeys.contains($0) }
        }
    }

    /// The keys under `(x, y)` in `bitmap` (see `SceneBitmap.pick`).
    public func keys(at x: Int, _ y: Int, in bitmap: SceneBitmap, context: Context = .app) -> [String] {
        guard let c = bitmap.pick(x: x, y: y, among: colors) else { return [] }
        return keys(for: c, context: context)
    }

    static func diff(_ a: RGB, _ b: RGB) -> Int {
        max(abs(Int(a.r) - Int(b.r)), abs(Int(a.g) - Int(b.g)), abs(Int(a.b) - Int(b.b)))
    }

    static func close(_ a: RGB, _ b: RGB, _ tolerance: Int) -> Bool { diff(a, b) <= tolerance }
}

/// A rendered scene as 8-bit sRGB pixels (RGBA, row by row, top row first).
public struct SceneBitmap: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]

    /// Colour rounding and anti-aliasing leave flat fills within this of the key's colour.
    public static let tolerance = 2

    public init(width: Int, height: Int, rgba: [UInt8]) {
        precondition(rgba.count >= width * height * 4)
        self.width = width; self.height = height; self.rgba = rgba
    }

    public func pixel(_ x: Int, _ y: Int) -> RGB? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let i = (y * width + x) * 4
        return RGB(rgba[i], rgba[i + 1], rgba[i + 2])
    }

    /// The colour of `colors` under `(x, y)`: the pixel itself when it's one of them;
    /// otherwise (an anti-aliased edge, a glyph's rim) the rarest of them close by, which
    /// is the thin thing you aimed at (text, a line) rather than the fill around it.
    public func pick(x: Int, y: Int, among colors: [RGB], radius: Int = 3) -> RGB? {
        guard let centre = pixel(x, y) else { return nil }
        func match(_ c: RGB) -> RGB? {
            colors.filter { ScenePick.close($0, c, Self.tolerance) }.min { ScenePick.diff($0, c) < ScenePick.diff($1, c) }
        }
        if let m = match(centre) { return m }
        var counts: [RGB: (n: Int, d: Int)] = [:]
        for dy in -radius...radius {
            for dx in -radius...radius {
                guard let c = pixel(x + dx, y + dy), let m = match(c) else { continue }
                let d = dx * dx + dy * dy
                let old = counts[m] ?? (0, Int.max)
                counts[m] = (old.n + 1, min(old.d, d))
            }
        }
        return counts.min { a, b in (a.value.n, a.value.d) < (b.value.n, b.value.d) }?.key
    }

    /// An RGBA overlay (premultiplied, same size) that's clear where `color` is painted and
    /// a black veil of `alpha` everywhere else: laid over the scene, it shows where a key
    /// lands. Also returns how many pixels matched.
    public func veil(except color: RGB, alpha: UInt8 = 150) -> (rgba: [UInt8], matched: Int) {
        veil(except: [color], alpha: alpha)
    }

    /// The same for several colours (a key and the roles the scene makes from it, like the
    /// macOS accent made from `accent`).
    public func veil(except colors: [RGB], alpha: UInt8 = 150) -> (rgba: [UInt8], matched: Int) {
        var out = [UInt8](repeating: 0, count: width * height * 4)
        var matched = 0
        let t = Self.tolerance
        let cs = colors.map { (Int($0.r), Int($0.g), Int($0.b)) }
        rgba.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for i in 0..<(width * height) {
                    let o = i * 4
                    let (pr, pg, pb) = (Int(src[o]), Int(src[o + 1]), Int(src[o + 2]))
                    if cs.contains(where: { abs(pr - $0.0) <= t && abs(pg - $0.1) <= t && abs(pb - $0.2) <= t }) {
                        matched += 1
                    } else {
                        dst[o + 3] = alpha
                    }
                }
            }
        }
        return (out, matched)
    }
}
