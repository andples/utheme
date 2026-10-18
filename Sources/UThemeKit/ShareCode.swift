import Foundation

/// A theme decoded from a share code: its name, mode and 22 colours, ready to preview
/// before anything is written (docs/STORE.md, "Share codes").
public struct SharedTheme: Sendable, Equatable {
    /// At most 64 bytes of UTF-8, in the character set `ShareCode.isSafeName` allows.
    public let name: String
    public let isLight: Bool
    /// The 22 colours in `ShareCode.keys` order.
    public let colors: [RGB]

    public init(name: String, isLight: Bool, colors: [RGB]) {
        self.name = name
        self.isLight = isLight
        self.colors = colors
    }

    /// One of the 22 colours by key (`background`, `accent`, `color4`, …).
    public func color(_ key: String) -> RGB? {
        ShareCode.keys.firstIndex(of: key).map { colors[$0] }
    }

    public var mode: String { isLight ? "light" : "dark" }

    /// The `colors.toml` an import writes, as key/value pairs in file order.
    var colorsTomlEntries: [(String, String)] {
        func hex(_ k: String) -> String { color(k)!.hex }
        var out: [(String, String)] = [("mode", mode), ("accent", hex("accent")),
                                       ("background", hex("background")), ("foreground", hex("foreground")),
                                       // Palette resolution sets cursor to bright_foreground.
                                       ("bright_foreground", hex("cursor")),
                                       ("selection", hex("selection_background")),
                                       ("selection_background", hex("selection_background")),
                                       ("selection_foreground", hex("selection_foreground"))]
        let named = ["red", "green", "yellow", "blue", "magenta", "cyan"]
        for (i, n) in named.enumerated() { out.append((n, hex("color\(i + 1)"))) }
        out.append(("muted", hex("color8")))
        for (i, n) in named.enumerated() { out.append(("bright_\(n)", hex("color\(i + 9)"))) }
        for i in 0..<16 { out.append(("color\(i)", hex("color\(i)"))) }
        return out
    }

    /// The palette the theme gets once imported, resolved exactly as utheme (and Omarchy)
    /// resolve the `colors.toml` an import writes. Use it to draw a `ThemeCard` preview.
    public var palette: Palette {
        var raw: [String: String] = [:]
        for (k, v) in colorsTomlEntries { raw[k] = v }
        return Palette.resolve(raw: raw, lightModeFile: isLight)
    }

    /// The canonical code for this theme.
    public var code: String { ShareCode.encode(name: name, isLight: isLight, colors: colors) }
}

/// Share codes: a theme's colours in one short string, `ut1-<base64url, no padding>`.
///
/// Payload: version (1 byte, = 1), flags (1 byte, bit 0 = light), name length n (1 byte,
/// ≤ 64) and n bytes of UTF-8, 22 × RGB in `keys` order, then the CRC-32 (IEEE) of
/// everything before it, little-endian. A code carries colours only, so importing one
/// can't bring files, paths or scripts.
public enum ShareCode {
    public static let prefix = "ut1-"
    public static let version: UInt8 = 1
    public static let maxNameBytes = 64

    /// The 22 colours a code carries, in payload order.
    public static let keys: [String] = ["background", "foreground", "accent", "cursor",
                                        "selection_background", "selection_foreground"]
        + (0..<16).map { "color\($0)" }

    /// Why a code can't be decoded. Every case reads as a full sentence.
    public enum DecodeError: Error, Equatable, CustomStringConvertible {
        /// It doesn't start with `ut1-`.
        case notACode
        /// The prefix or payload names a format version this utheme doesn't know.
        case unsupportedVersion(Int)
        /// Not valid base64url.
        case badCharacters
        /// Too short, too long, or a name length that doesn't fit.
        case badLength
        /// The checksum doesn't match: a typo or a truncated paste.
        case badChecksum
        /// Unknown flag bits, or a name that isn't UTF-8 or has characters a code may not carry.
        case badContent(String)

        public var description: String {
            switch self {
            case .notACode: return "that isn't a utheme share code (they start with “ut1-”)"
            case .unsupportedVersion(let v): return "this share code is version \(v); this utheme reads version 1. Update utheme to import it"
            case .badCharacters: return "this share code has characters that don't belong in one; check it was copied whole"
            case .badLength: return "this share code is the wrong length; check it was copied whole"
            case .badChecksum: return "this share code doesn't check out (a typo, or part of it is missing); copy it again"
            case .badContent(let why): return "this share code is damaged: \(why)"
            }
        }
    }

    // MARK: encode

    /// The share code of `theme`, from its resolved palette (so themes whose colors.toml
    /// lacks some keys still get a code). The name is cleaned with `safeName`.
    public static func encode(_ theme: Theme) -> String {
        encode(name: theme.name, isLight: theme.isLight, palette: theme.palette)
    }

    /// The code for a name, mode and palette (e.g. a theme the maker hasn't saved yet).
    public static func encode(name: String, isLight: Bool, palette: Palette) -> String {
        let colors = keys.map { k -> RGB in
            switch k {
            case "accent": return palette.accent
            case "background": return palette.background
            case "foreground": return palette.foreground
            default: return palette.rgb(k)
            }
        }
        return encode(name: name, isLight: isLight, colors: colors)
    }

    static func encode(name: String, isLight: Bool, colors: [RGB]) -> String {
        precondition(colors.count == keys.count)
        let nameBytes = Array(safeName(name).utf8)
        var bytes: [UInt8] = [version, isLight ? 1 : 0, UInt8(nameBytes.count)] + nameBytes
        for c in colors { bytes += [c.r, c.g, c.b] }
        let crc = crc32(bytes)
        bytes += [UInt8(crc & 0xff), UInt8((crc >> 8) & 0xff), UInt8((crc >> 16) & 0xff), UInt8(crc >> 24)]
        return prefix + base64url(bytes)
    }

    // MARK: decode

    /// Whether `text` looks like a share code (any version), for routing `utheme import`.
    public static func looksLikeCode(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.range(of: #"^ut[0-9]+-"#, options: .regularExpression) != nil
    }

    /// Decodes and validates a code. Whitespace anywhere is ignored (chat apps wrap lines).
    public static func decode(_ code: String) throws -> SharedTheme {
        let text = code.filter { !$0.isWhitespace }
        guard let m = text.range(of: #"^ut([0-9]+)-"#, options: .regularExpression) else { throw DecodeError.notACode }
        let v = Int(text[text.index(text.startIndex, offsetBy: 2)..<text.index(before: m.upperBound)]) ?? -1
        guard v == Int(version) else { throw DecodeError.unsupportedVersion(v) }
        guard let bytes = unbase64url(String(text[m.upperBound...])) else { throw DecodeError.badCharacters }

        let fixed = 3 + keys.count * 3 + 4
        guard bytes.count >= fixed, bytes.count <= fixed + maxNameBytes else { throw DecodeError.badLength }
        let body = Array(bytes.dropLast(4))
        let tail = bytes.suffix(4).map(UInt32.init)
        let stored = tail[0] | tail[1] << 8 | tail[2] << 16 | tail[3] << 24
        guard crc32(body) == stored else { throw DecodeError.badChecksum }

        guard body[0] == version else { throw DecodeError.unsupportedVersion(Int(body[0])) }
        guard body[1] & ~1 == 0 else { throw DecodeError.badContent("it sets options this utheme doesn't know") }
        let n = Int(body[2])
        guard n <= maxNameBytes, body.count == 3 + n + keys.count * 3 else { throw DecodeError.badLength }
        guard let name = String(bytes: body[3..<(3 + n)], encoding: .utf8) else {
            throw DecodeError.badContent("its name isn't valid text")
        }
        guard isSafeName(name) else { throw DecodeError.badContent("its name has characters a theme name can't have") }
        var colors: [RGB] = []
        var i = 3 + n
        for _ in keys {
            colors.append(RGB(body[i], body[i + 1], body[i + 2]))
            i += 3
        }
        return SharedTheme(name: name.isEmpty ? "Shared Theme" : name, isLight: body[1] & 1 == 1, colors: colors)
    }

    // MARK: names

    /// Theme names end up in generated files' comments (`# Generated by utheme (Name)`), so a
    /// shared name is limited to letters, digits, spaces and a little punctuation: no line
    /// breaks, quotes, slashes or `*` that could end a comment.
    public static func isSafeName(_ s: String) -> Bool {
        s.utf8.count <= maxNameBytes && s.unicodeScalars.allSatisfy(isSafeNameScalar)
    }

    static func isSafeNameScalar(_ u: Unicode.Scalar) -> Bool {
        if u == " " || "-_.,&+!?()'#".unicodeScalars.contains(u) { return true }
        let p = u.properties
        return p.isAlphabetic || p.numericType != nil || p.generalCategory == .nonspacingMark
            || p.generalCategory == .spacingMark
    }

    /// `name` with disallowed characters turned into spaces, trimmed to 64 bytes of UTF-8.
    public static func safeName(_ name: String) -> String {
        var out = ""
        for ch in name {
            let piece = ch.unicodeScalars.allSatisfy(isSafeNameScalar) ? String(ch) : " "
            if out.utf8.count + piece.utf8.count > maxNameBytes { break }
            out += piece
        }
        let collapsed = out.split(separator: " ").joined(separator: " ")
        return collapsed.isEmpty ? "Shared Theme" : collapsed
    }

    // MARK: base64url and CRC-32

    static func base64url(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func unbase64url(_ s: String) -> [UInt8]? {
        let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard s.allSatisfy({ alphabet.contains($0) }), s.count % 4 != 1 else { return nil }
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        return Data(base64Encoded: b).map { [UInt8]($0) }
    }

    /// CRC-32 (IEEE 802.3, as in zlib and PNG); shares the PNG writer's table.
    public static func crc32(_ bytes: [UInt8]) -> UInt32 { PNG.crc32(bytes) }
}
