import Foundation

/// An 8-bit sRGB colour.
public struct RGB: Hashable, Sendable, CustomStringConvertible {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
        self.r = r; self.g = g; self.b = b
    }

    /// Accepts `#rrggbb`, `rrggbb`, `#rgb`, `#rrggbbaa` (alpha dropped).
    public init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        if h.count == 8 { h = String(h.prefix(6)) }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff))
    }

    /// Unit-interval components.
    public init(unit r: Double, _ g: Double, _ b: Double) {
        func c(_ x: Double) -> UInt8 { UInt8(max(0, min(255, (x * 255).rounded()))) }
        self.init(c(r), c(g), c(b))
    }

    public var hex: String { String(format: "#%02x%02x%02x", r, g, b) }
    public var description: String { hex }
    public var strip: String { String(hex.dropFirst()) }
    public var rgbList: String { "\(r),\(g),\(b)" }
    public var unit: (Double, Double, Double) { (Double(r) / 255, Double(g) / 255, Double(b) / 255) }

    /// Omarchy's `mix_color`: per channel `int(a*(1-t) + b*t + 0.5)`, so mixes
    /// come out identical on both systems.
    public func mixed(with other: RGB, _ amount: Double) -> RGB {
        let t = max(0, min(1, amount))
        func m(_ a: UInt8, _ b: UInt8) -> UInt8 {
            UInt8(Int(Double(a) * (1 - t) + Double(b) * t + 0.5))
        }
        return RGB(m(r, other.r), m(g, other.g), m(b, other.b))
    }

    // MARK: perceptual maths

    private static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func fromLinear(_ c: Double) -> Double {
        c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    /// WCAG relative luminance.
    public var luminance: Double {
        let (r, g, b) = unit
        return 0.2126 * Self.toLinear(r) + 0.7152 * Self.toLinear(g) + 0.0722 * Self.toLinear(b)
    }

    /// WCAG contrast ratio, 1...21.
    public func contrast(with other: RGB) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public var oklab: OKLab {
        let (r0, g0, b0) = unit
        let r = Self.toLinear(r0), g = Self.toLinear(g0), b = Self.toLinear(b0)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return OKLab(
            L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    public var oklch: OKLCH { oklab.lch }

    init(oklab c: OKLab) {
        let l = pow(c.L + 0.3963377774 * c.a + 0.2158037573 * c.b, 3)
        let m = pow(c.L - 0.1055613458 * c.a - 0.0638541728 * c.b, 3)
        let s = pow(c.L - 0.0894841775 * c.a - 1.2914855480 * c.b, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        self.init(unit: Self.fromLinear(max(0, min(1, r))),
                  Self.fromLinear(max(0, min(1, g))),
                  Self.fromLinear(max(0, min(1, b))))
    }

    static func inGamut(_ c: OKLab) -> Bool {
        let l = pow(c.L + 0.3963377774 * c.a + 0.2158037573 * c.b, 3)
        let m = pow(c.L - 0.1055613458 * c.a - 0.0638541728 * c.b, 3)
        let s = pow(c.L - 0.0894841775 * c.a - 1.2914855480 * c.b, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        let e = 1e-4
        return r >= -e && r <= 1 + e && g >= -e && g <= 1 + e && b >= -e && b <= 1 + e
    }

    /// From OKLCH, reducing chroma until the colour fits in sRGB (so hues
    /// stay true instead of clipping toward a different hue).
    public init(oklch c: OKLCH) {
        var chroma = c.C
        var lab = OKLCH(L: c.L, C: chroma, h: c.h).lab
        var steps = 0
        while !RGB.inGamut(lab) && chroma > 0.0005 && steps < 60 {
            chroma *= 0.94
            lab = OKLCH(L: c.L, C: chroma, h: c.h).lab
            steps += 1
        }
        self.init(oklab: lab)
    }

    /// Perceptual distance (ΔE in OKLab).
    public func distance(to other: RGB) -> Double {
        let a = oklab, b = other.oklab
        return sqrt(pow(a.L - b.L, 2) + pow(a.a - b.a, 2) + pow(a.b - b.b, 2))
    }
}

public struct OKLab: Sendable, Equatable {
    public var L: Double
    public var a: Double
    public var b: Double

    public var lch: OKLCH {
        let c = sqrt(a * a + b * b)
        var h = atan2(b, a) * 180 / .pi
        if h < 0 { h += 360 }
        return OKLCH(L: L, C: c, h: h)
    }
}

public struct OKLCH: Sendable, Equatable {
    /// 0...1
    public var L: Double
    /// ~0...0.37
    public var C: Double
    /// degrees, 0..<360
    public var h: Double

    public init(L: Double, C: Double, h: Double) {
        self.L = L; self.C = C
        self.h = h.truncatingRemainder(dividingBy: 360) + (h < 0 ? 360 : 0)
    }

    public var lab: OKLab {
        let r = h * .pi / 180
        return OKLab(L: L, a: C * cos(r), b: C * sin(r))
    }
}

/// Smallest signed angle between two hues, in degrees.
func hueDistance(_ a: Double, _ b: Double) -> Double {
    let d = abs(a - b).truncatingRemainder(dividingBy: 360)
    return d > 180 ? 360 - d : d
}
