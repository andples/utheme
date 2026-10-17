import Foundation

/// Renders Omarchy `.tpl` templates, plus a few utheme extensions.
///
/// Omarchy syntax (identical output to `omarchy-theme-set-templates`):
/// - `{{ key }}`, `{{ key_strip }}` (no leading #), `{{ key_rgb }}` ("30,30,46")
/// - `{{ mix a b 35% }}`, `{{ mix_strip a b 0.35 }}`, `{{ mix_rgb a b 35% }}`
/// Unknown placeholders are left untouched, like Omarchy's sed does.
///
/// utheme extensions (never used by vendored Omarchy templates, so parity holds):
/// - `{{ key_float }}` ("0.117647 0.117647 0.180392"), `{{ key_argb }}` ("ff1e1e2e")
/// - `{{ key_hex }}` (`#rrggbb` normalised), `{{ key_json }}` (a JSON string literal)
/// - dotted context keys: `{{ native.vscode.theme }}`, `{{ theme.name }}`, `{{ paths.current }}`
/// - `{{#if key}} … {{else}} … {{/if}}` (nestable; true when the key is non-empty)
public struct TemplateRenderer: Sendable {
    public var palette: Palette
    /// Extra values: theme metadata, native names, paths. Dotted keys.
    public var context: [String: String]

    public init(palette: Palette, context: [String: String] = [:]) {
        self.palette = palette
        self.context = context
    }

    public func render(_ template: String) -> String {
        let withBlocks = renderConditionals(Substring(template))
        return substitute(withBlocks)
    }

    // MARK: lookups

    func value(_ key: String) -> String? {
        if let v = palette.values[key] { return v }
        if let v = context[key] { return v }
        return nil
    }

    func truthy(_ key: String) -> Bool {
        let k = key.trimmingCharacters(in: .whitespaces)
        if k.hasPrefix("!") { return !truthy(String(k.dropFirst())) }
        guard let v = value(k) else { return false }
        return !v.isEmpty && v != "false" && v != "0"
    }

    /// The value of one `{{ … }}` body, or nil to leave it literal.
    func resolve(token body: String, exact: Bool) -> String? {
        // Plain keys must be written exactly `{{ key }}` (one space each side),
        // as Omarchy's sed patterns are.
        if exact {
            let key = String(body.dropFirst().dropLast())
            if let v = value(key) { return v }
            for (suffix, transform) in Self.suffixes where key.hasSuffix(suffix) {
                let base = String(key.dropLast(suffix.count))
                if let v = value(base), let out = transform(v) { return out }
            }
        }
        // Function calls: whitespace-tolerant, like Omarchy's grep -E.
        let parts = body.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if parts.count == 4, ["mix", "mix_strip", "mix_rgb"].contains(parts[0]) {
            guard let a = palette.values[parts[1]], let b = palette.values[parts[2]],
                  Self.isHex6(a), Self.isHex6(b),
                  let amount = Self.parseAmount(parts[3]),
                  let x = RGB(hex: a), let y = RGB(hex: b) else { return nil }
            let mixed = x.mixed(with: y, amount)
            switch parts[0] {
            case "mix": return mixed.hex
            case "mix_strip": return mixed.strip
            default: return mixed.rgbList
            }
        }
        return nil
    }

    static let suffixes: [(String, (String) -> String?)] = [
        ("_strip", { v in v.hasPrefix("#") ? String(v.dropFirst()) : v }),
        ("_rgb", { v in isHex6(v) ? RGB(hex: v)!.rgbList : nil }),
        ("_float", { v in
            guard let c = RGB(hex: v) else { return nil }
            let (r, g, b) = c.unit
            return String(format: "%.6f %.6f %.6f", r, g, b)
        }),
        ("_argb", { v in RGB(hex: v).map { "ff" + $0.strip } }),
        ("_r01", { v in RGB(hex: v).map { String(format: "%.6f", $0.unit.0) } }),
        ("_g01", { v in RGB(hex: v).map { String(format: "%.6f", $0.unit.1) } }),
        ("_b01", { v in RGB(hex: v).map { String(format: "%.6f", $0.unit.2) } }),
        ("_hex", { v in RGB(hex: v)?.hex }),
        ("_json", { v in jsonString(v) }),
    ]

    static func isHex6(_ v: String) -> Bool {
        v.count == 7 && v.hasPrefix("#") && v.dropFirst().allSatisfy(\.isHexDigit)
    }

    /// Omarchy's amount rule: "35%" or "0.35"; plain numbers > 1 are percent.
    static func parseAmount(_ s: String) -> Double? {
        if s.hasSuffix("%") {
            guard let n = Double(s.dropLast()) else { return nil }
            return max(0, min(1, n / 100))
        }
        guard var n = Double(s) else { return nil }
        if n > 1 { n /= 100 }
        return max(0, min(1, n))
    }

    // MARK: substitution

    private func substitute(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        var rest = Substring(s)
        while let open = rest.range(of: "{{") {
            out += rest[..<open.lowerBound]
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else {
                out += rest[open.lowerBound...]
                return out
            }
            let body = String(afterOpen[..<close.lowerBound])
            if body.contains("{{") {
                // "{{ {{ x }}": emit the first braces literally, retry from the inner one.
                out += "{{"
                rest = afterOpen
                continue
            }
            let exact = body.hasPrefix(" ") && body.hasSuffix(" ") && body.count >= 3
                && !body.dropFirst().dropLast().contains(" ")
            if let v = resolve(token: body, exact: exact) {
                out += v
            } else {
                out += "{{" + body + "}}"
            }
            rest = afterOpen[close.upperBound...]
        }
        out += rest
        return out
    }

    // MARK: conditionals

    private func renderConditionals(_ s: Substring) -> String {
        guard s.contains("{{#if") else { return String(s) }
        var out = ""
        var rest = s
        while let start = rest.range(of: "{{#if") {
            out += rest[..<start.lowerBound]
            guard let headerEnd = rest[start.upperBound...].range(of: "}}") else {
                out += rest[start.lowerBound...]
                return out
            }
            let condition = String(rest[start.upperBound..<headerEnd.lowerBound])
            let body = rest[headerEnd.upperBound...]
            guard let (thenPart, elsePart, after) = Self.splitBlock(body) else {
                out += rest[start.lowerBound...] // unbalanced: leave as-is
                return out
            }
            out += renderConditionals(truthy(condition) ? thenPart : (elsePart ?? ""))
            rest = after
        }
        out += rest
        return out
    }

    /// Finds the matching `{{else}}` / `{{/if}}` for a block body, honouring nesting.
    private static func splitBlock(_ body: Substring) -> (Substring, Substring?, Substring)? {
        var depth = 0
        var elseRange: Range<Substring.Index>?
        var i = body.startIndex
        while let tag = body[i...].range(of: "{{") {
            let tail = body[tag.lowerBound...]
            if tail.hasPrefix("{{#if") {
                depth += 1
                i = tag.upperBound
            } else if tail.hasPrefix("{{/if}}") {
                if depth == 0 {
                    let end = body.index(tag.lowerBound, offsetBy: 7)
                    if let e = elseRange {
                        return (body[..<e.lowerBound], body[e.upperBound..<tag.lowerBound], body[end...])
                    }
                    return (body[..<tag.lowerBound], nil, body[end...])
                }
                depth -= 1
                i = tag.upperBound
            } else if tail.hasPrefix("{{else}}") && depth == 0 && elseRange == nil {
                elseRange = tag.lowerBound..<body.index(tag.lowerBound, offsetBy: 8)
                i = elseRange!.upperBound
            } else {
                i = tag.upperBound
            }
        }
        return nil
    }
}

/// A JSON string literal, quotes included.
func jsonString(_ s: String) -> String {
    var out = "\""
    for c in s.unicodeScalars {
        switch c {
        case "\"": out += "\\\""
        case "\\": out += "\\\\"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        default:
            if c.value < 0x20 { out += String(format: "\\u%04x", c.value) } else { out.unicodeScalars.append(c) }
        }
    }
    return out + "\""
}
