import Foundation

/// The Studio canvas's hover badge (docs/STUDIO.md "Studio tricks"): the text colour and
/// the ground under the pointer, the keys that paint each, and their contrast, read off
/// the same rendered bitmap `ScenePick` uses for click-to-select.
public struct ScenePair: Sendable, Equatable {
    public var fg: RGB
    public var fgKeys: [String]
    public var bg: RGB
    public var bgKeys: [String]

    public var ratio: Double { fg.contrast(with: bg) }
    /// The pointer is on a flat fill (no other colour close by).
    public var isFill: Bool { fg == bg }

    /// WCAG levels for body text: AA 4.5, AAA 7, and 3 for large text / UI.
    public enum Grade: String, Sendable { case fail = "Fail", large = "AA Large", aa = "AA", aaa = "AAA" }
    public var grade: Grade { Self.grade(ratio) }

    public static func grade(_ ratio: Double) -> Grade {
        ratio >= 7 ? .aaa : ratio >= 4.5 ? .aa : ratio >= 3 ? .large : .fail
    }
}

extension ScenePick {
    /// The pair under `(x, y)`: the ground is the commonest palette colour within
    /// `radius` pixels, the text the colour picked at the point (`SceneBitmap.pick`); on a
    /// fill, the text is the commonest other colour near by, if any.
    public func pair(at x: Int, _ y: Int, in bitmap: SceneBitmap, context: Context = .app, radius: Int = 12) -> ScenePair? {
        let cs = colors
        guard let picked = bitmap.pick(x: x, y: y, among: cs) else { return nil }
        var counts: [RGB: Int] = [:]
        for dy in stride(from: -radius, through: radius, by: 2) {
            for dx in stride(from: -radius, through: radius, by: 2) {
                guard let c = bitmap.pixel(x + dx, y + dy),
                      let m = cs.first(where: { ScenePick.close($0, c, SceneBitmap.tolerance) }) else { continue }
                counts[m, default: 0] += 1
            }
        }
        let ranked = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.hex < $1.key.hex }.map(\.key)
        let bg = ranked.first ?? picked
        var fg = picked
        if fg == bg, let other = ranked.dropFirst().first { fg = other }
        return ScenePair(fg: fg, fgKeys: keys(for: fg, context: context), bg: bg, bgKeys: keys(for: bg, context: .app))
    }
}
