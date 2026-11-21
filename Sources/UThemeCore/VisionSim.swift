import Foundation

/// The Studio canvas's "Vision" menu (docs/STUDIO.md "Studio tricks"): how the draft looks
/// with a colour vision deficiency, like Coolors' and Leonardo's simulators. The canvas
/// draws from a simulated `Palette`, so every tile is simulated without knowing about it.
///
/// Protanopia, deuteranopia and tritanopia use Machado, Oliveira & Fernandes (2009) at
/// severity 1.0, applied to linear RGB; grayscale keeps only WCAG luminance.
public enum VisionMode: String, CaseIterable, Sendable, Identifiable {
    case normal = "Normal"
    case protanopia = "Protanopia"
    case deuteranopia = "Deuteranopia"
    case tritanopia = "Tritanopia"
    case grayscale = "Grayscale"

    public var id: String { rawValue }

    /// One line for the menu.
    public var summary: String {
        switch self {
        case .normal: return "Full colour vision"
        case .protanopia: return "No red cones (about 1% of men)"
        case .deuteranopia: return "No green cones (about 1% of men)"
        case .tritanopia: return "No blue cones (rare)"
        case .grayscale: return "Lightness only"
        }
    }

    /// Machado 2009, severity 1.0, rows for R', G', B' over linear R, G, B.
    static let matrices: [VisionMode: [[Double]]] = [
        .protanopia: [[0.152286, 1.052583, -0.204868],
                      [0.114503, 0.786281, 0.099216],
                      [-0.003882, -0.048116, 1.051998]],
        .deuteranopia: [[0.367322, 0.860646, -0.227968],
                        [0.280085, 0.672501, 0.047413],
                        [-0.011820, 0.042940, 0.968881]],
        .tritanopia: [[1.255528, -0.076749, -0.178779],
                      [-0.078411, 0.930809, 0.147602],
                      [0.004733, 0.691367, 0.303900]],
    ]

    /// `c` as seen with this vision.
    public func simulate(_ c: RGB) -> RGB {
        if self == .normal { return c }
        let (r0, g0, b0) = c.unit
        let r = Self.toLinear(r0), g = Self.toLinear(g0), b = Self.toLinear(b0)
        let out: (Double, Double, Double)
        if self == .grayscale {
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            out = (y, y, y)
        } else {
            let m = Self.matrices[self]!
            out = (m[0][0] * r + m[0][1] * g + m[0][2] * b,
                   m[1][0] * r + m[1][1] * g + m[1][2] * b,
                   m[2][0] * r + m[2][1] * g + m[2][2] * b)
        }
        func back(_ x: Double) -> Double { Self.fromLinear(max(0, min(1, x))) }
        return RGB(unit: back(out.0), back(out.1), back(out.2))
    }

    /// Every colour value in `p` simulated; non-colour values (`mode`) kept as they are.
    public func simulate(_ p: Palette) -> Palette {
        if self == .normal { return p }
        var values = p.values
        for (k, v) in values where v.hasPrefix("#") {
            if let c = RGB(hex: v) { values[k] = simulate(c).hex }
        }
        return Palette(values: values, warnings: p.warnings)
    }

    private static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func fromLinear(_ c: Double) -> Double {
        c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    // MARK: merging pairs

    /// Pairs that carry meaning by hue alone: git's removed / added (named keys, which
    /// utheme's git colours use), changed / added, and the terminal's red / green slots.
    public static let meaningfulPairs: [(String, String, String)] = [
        ("red", "green", "git removed vs added"),
        ("yellow", "green", "git changed vs added"),
        ("color1", "color2", "terminal red vs green"),
        ("color9", "color10", "bright red vs green"),
        ("blue", "magenta", "functions vs keywords"),
    ]

    /// Below this OKLab distance two colours read as one.
    public static let mergeThreshold = 0.07

    public struct Merge: Sendable, Equatable {
        public var a: String
        public var b: String
        public var what: String
        /// OKLab distance under the simulation.
        public var distance: Double
    }

    /// The meaningful pairs that are apart in full colour but merge with this vision.
    public func merges(in p: Palette, threshold: Double = VisionMode.mergeThreshold) -> [Merge] {
        guard self != .normal else { return [] }
        return Self.meaningfulPairs.compactMap { a, b, what in
            guard let x = p.color(a), let y = p.color(b), x.distance(to: y) >= threshold else { return nil }
            let d = simulate(x).distance(to: simulate(y))
            return d < threshold ? Merge(a: a, b: b, what: what, distance: d) : nil
        }
    }
}
