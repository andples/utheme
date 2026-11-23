import Foundation

/// Generates a soft gradient wallpaper from a palette. It's small (macOS
/// scales it to fill the screen, and a smooth gradient survives that), and
/// written with a dependency-free PNG encoder so it works in the CLI and tests.
public enum WallpaperGenerator {
    public static let width = 320
    public static let height = 200

    /// Background → accent glow in one corner, a second hue in the other, plus
    /// light dithering so the upscaled gradient doesn't band.
    public static func png(for palette: Palette) -> Data {
        let bg = palette.background.oklab
        let glow1 = palette.accent.oklab
        let glow2 = (palette.color("magenta") ?? palette.accent).oklab
        let strength = palette.isLight ? 0.22 : 0.30
        var pixels = [UInt8](repeating: 0, count: width * height * 3)
        var seed: UInt32 = 0x9e3779b9
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) / Double(width - 1), v = Double(y) / Double(height - 1)
                let d1 = max(0, 1 - hypot(u - 0.85, v - 0.15) / 0.95)
                let d2 = max(0, 1 - hypot(u - 0.1, v - 0.95) / 0.9)
                let w1 = pow(d1, 2.2) * strength
                let w2 = pow(d2, 2.4) * strength * 0.6
                var c = OKLab(
                    L: bg.L + (glow1.L - bg.L) * w1 * 0.5 + (glow2.L - bg.L) * w2 * 0.5,
                    a: bg.a + (glow1.a - bg.a) * w1 + (glow2.a - bg.a) * w2,
                    b: bg.b + (glow1.b - bg.b) * w1 + (glow2.b - bg.b) * w2
                )
                seed = seed &* 1664525 &+ 1013904223
                c.L += (Double(seed >> 24) / 255 - 0.5) * 0.004
                let rgb = RGB(oklab: c)
                let i = (y * width + x) * 3
                pixels[i] = rgb.r; pixels[i + 1] = rgb.g; pixels[i + 2] = rgb.b
            }
        }
        return PNG.encode(width: width, height: height, rgb: pixels)
    }

    /// The gradient styles "Generate" offers in the wallpaper strip and `utheme wallpaper
    /// generate`. `glow` is the automatic one (`png(for:)`); the others are variants.
    public enum Style: String, Sendable, CaseIterable {
        case glow, diagonal, horizon

        public var title: String {
            switch self {
            case .glow: return "Glow"
            case .diagonal: return "Diagonal"
            case .horizon: return "Horizon"
            }
        }
    }

    public static func png(for palette: Palette, style: Style) -> Data {
        style == .glow ? png(for: palette) : variant(palette, style)
    }

    /// Diagonal: background to a dim accent wash corner to corner. Horizon: a dark sky
    /// over a band of the second colour, like a low sun.
    static func variant(_ palette: Palette, _ style: Style) -> Data {
        let bg = palette.background.oklab
        let a = palette.accent.oklab
        let b = (palette.color("blue") ?? palette.color("cyan") ?? palette.accent).oklab
        let s = palette.isLight ? 0.25 : 0.38
        var pixels = [UInt8](repeating: 0, count: width * height * 3)
        var seed: UInt32 = 0x85ebca6b
        func mix(_ x: OKLab, _ y: OKLab, _ t: Double) -> OKLab {
            OKLab(L: x.L + (y.L - x.L) * t * 0.5, a: x.a + (y.a - x.a) * t, b: x.b + (y.b - x.b) * t)
        }
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) / Double(width - 1), v = Double(y) / Double(height - 1)
                var c: OKLab
                switch style {
                case .diagonal:
                    let t = pow((u + (1 - v)) / 2, 1.6) * s
                    c = mix(mix(bg, b, (1 - (u + v) / 2) * s * 0.5), a, t)
                default:
                    let band = max(0, 1 - abs(v - 0.72) / 0.28)
                    let sun = max(0, 1 - hypot(u - 0.5, (v - 0.72) * 1.6) / 0.55)
                    c = mix(mix(bg, b, pow(band, 2) * s * 0.7), a, pow(sun, 2.5) * s)
                }
                seed = seed &* 1664525 &+ 1013904223
                c.L += (Double(seed >> 24) / 255 - 0.5) * 0.004
                let rgb = RGB(oklab: c)
                let i = (y * width + x) * 3
                pixels[i] = rgb.r; pixels[i + 1] = rgb.g; pixels[i + 2] = rgb.b
            }
        }
        return PNG.encode(width: width, height: height, rgb: pixels)
    }

    /// A stable file per palette, so the same theme reuses its image and a
    /// different theme gets a new path (macOS caches pictures by path).
    public static func file(for theme: Theme, in dir: URL) throws -> URL {
        let key = theme.palette.omarchyListing
        var h: UInt64 = 0xcbf29ce484222325
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let url = dir.appendingPathComponent("\(theme.id)-\(String(h, radix: 16).prefix(10)).png")
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try atomicWrite(png(for: theme.palette), to: url)
        }
        return url
    }
}

/// Minimal PNG writer: 8-bit RGB, stored (uncompressed) deflate blocks.
public enum PNG {
    public static func encode(width: Int, height: Int, rgb: [UInt8]) -> Data {
        var raw = [UInt8]()
        raw.reserveCapacity((width * 3 + 1) * height)
        for y in 0..<height {
            raw.append(0) // filter: none
            raw.append(contentsOf: rgb[(y * width * 3)..<((y + 1) * width * 3)])
        }
        var out = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        var ihdr = [UInt8]()
        ihdr += be32(UInt32(width)) + be32(UInt32(height))
        ihdr += [8, 2, 0, 0, 0] // depth 8, colour type RGB
        out += chunk("IHDR", ihdr)
        out += chunk("IDAT", zlibStored(raw))
        out += chunk("IEND", [])
        return out
    }

    static func be32(_ v: UInt32) -> [UInt8] {
        [UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
    }

    static func chunk(_ type: String, _ data: [UInt8]) -> Data {
        let t = Array(type.utf8)
        var d = Data(be32(UInt32(data.count)))
        d += t
        d += data
        d += be32(crc32(t + data))
        return d
    }

    static func zlibStored(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        var i = 0
        repeat {
            let n = min(65535, data.count - i)
            let final: UInt8 = i + n >= data.count ? 1 : 0
            out.append(final)
            out += [UInt8(n & 0xff), UInt8(n >> 8), UInt8(~n & 0xff), UInt8((~n >> 8) & 0xff)]
            out += data[i..<(i + n)]
            i += n
        } while i < data.count
        var a: UInt32 = 1, b: UInt32 = 0
        for x in data { a = (a + UInt32(x)) % 65521; b = (b + a) % 65521 }
        out += be32((b << 16) | a)
        return out
    }

    static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xffffffff
        for b in data { c = crcTable[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xffffffff
    }
}
