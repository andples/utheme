import Foundation

// Format-preserving edits of files utheme does not own. The rule (DESIGN §4.2):
// never round-trip a user's config through a serializer. Either add one
// marker-wrapped block, or change exactly one key's value and leave every
// other byte alone.

/// Where a hook block goes.
public enum HookPosition: Equatable, Sendable {
    case end
    /// The top of the file, but after a `#!` line.
    case start
    /// Inside the TOML table `[name]`: right after its header if present,
    /// else a new `[name]` table (inside the block) at the end.
    case tomlTable(String)

    public init(_ s: String?) {
        guard let s else { self = .end; return }
        if s == "start" { self = .start }
        else if s.hasPrefix("toml-table:") { self = .tomlTable(String(s.dropFirst(11))) }
        else { self = .end }
    }
}

/// Splits on "\n" at the Unicode-scalar level, keeping any "\r" with its line.
/// Character-level splitting can't see the "\n" inside a "\r\n" grapheme, and
/// Foundation's `components(separatedBy:)` does it differently on macOS and Linux,
/// so all line handling goes through here to behave the same everywhere.
package func splitLines(_ text: String) -> [String] {
    text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
        .map { String(String.UnicodeScalarView($0)) }
}

/// A UTF-8 byte-order mark some Windows editors put first. Edits happen after it.
enum ByteOrderMark {
    static func split(_ text: String) -> (mark: String, rest: String) {
        guard text.unicodeScalars.first == "\u{FEFF}" else { return ("", text) }
        return ("\u{FEFF}", String(text.unicodeScalars.dropFirst()))
    }
}

public enum MarkerBlock {
    /// Recorded in the opening marker when the file had no final newline, so removal
    /// gives back the exact original bytes.
    static let noEOL = " (file had no final newline)"

    static func open(_ id: String, _ c: String, _ end: String = "", noEOL flag: Bool = false) -> String {
        "\(c) >>> utheme:\(id) >>> managed by utheme; `utheme disable \(id)` removes it" + (flag ? noEOL : "")
            + (end.isEmpty ? "" : " \(end)")
    }
    static func close(_ id: String, _ c: String, _ end: String = "") -> String {
        "\(c) <<< utheme:\(id) <<<" + (end.isEmpty ? "" : " \(end)")
    }

    /// Byte-level check: "\r\n" is a single Character, so `hasSuffix("\n")` misses CRLF files.
    static func endsWithNewline(_ text: String) -> Bool { text.utf8.last == UInt8(ascii: "\n") }

    static func lines(_ text: String) -> [String] {
        var ls = splitLines(text)
        if ls.last == "" { ls.removeLast() }
        return ls
    }

    /// The block's line range, if present: a closing marker and the nearest opening one
    /// before it. An opening marker whose end was deleted doesn't count, or everything the
    /// user wrote between it and a later block would pass for utheme's.
    static func range(in ls: [String], id: String) -> ClosedRange<Int>? {
        var start: Int?
        for (i, l) in ls.enumerated() {
            if l.contains(">>> utheme:\(id) >>>") { start = i }
            else if let a = start, l.contains("<<< utheme:\(id) <<<") { return a...i }
        }
        return nil
    }

    public static func contains(_ text: String, id: String) -> Bool {
        range(in: lines(text), id: id) != nil
    }

    /// The lines currently inside the block.
    public static func body(_ text: String, id: String) -> [String]? {
        let ls = lines(text)
        guard let r = range(in: ls, id: id) else { return nil }
        return Array(ls[(r.lowerBound + 1)..<r.upperBound])
    }

    /// Adds the block, or replaces its body if it is already there. The block is
    /// purely additive (no separator lines), so `remove` restores the exact original.
    public static func install(_ text: String, id: String, body: [String], comment c: String, commentEnd e: String = "",
                               position: HookPosition) -> String {
        let (mark, text) = ByteOrderMark.split(text)
        if !mark.isEmpty { return mark + install(text, id: id, body: body, comment: c, commentEnd: e, position: position) }
        var ls = lines(text)
        if let r = range(in: ls, id: id) {
            let flag = ls[r.lowerBound].contains(noEOL)
            var block = [open(id, c, e, noEOL: flag)] + body + [close(id, c, e)]
            // Keep a table header we created earlier inside the block.
            if case .tomlTable(let name) = position,
               ls[r].contains(where: { isHeader($0, name) }), !body.contains(where: { isHeader($0, name) }) {
                block = [open(id, c, e, noEOL: flag), "[\(name)]"] + body + [close(id, c, e)]
            }
            ls.replaceSubrange(r, with: block)
            return join(ls, trailingNewline: true)
        }
        let flag = !text.isEmpty && !endsWithNewline(text)
        let block = [open(id, c, e, noEOL: flag)] + body + [close(id, c, e)]
        switch position {
        case .end:
            ls += block
        case .start:
            let at = (ls.first?.hasPrefix("#!") ?? false) ? 1 : 0
            ls.insert(contentsOf: block, at: at)
        case .tomlTable(let name):
            if let h = ls.firstIndex(where: { isHeader($0, name) }) {
                ls.insert(contentsOf: block, at: h + 1)
            } else {
                ls += [open(id, c, e, noEOL: flag), "[\(name)]"] + body + [close(id, c, e)]
            }
        }
        return join(ls, trailingNewline: true)
    }

    /// Removes the block. With `keeping`, lines inside the block that utheme didn't put
    /// there (anything not in `keeping`) stay where they were, unmarked.
    public static func remove(_ text: String, id: String, keeping expected: [String]? = nil) -> String {
        var ls = lines(text)
        guard let r = range(in: ls, id: id) else { return text }
        let hadNoEOL = ls[r.lowerBound].contains(noEOL)
        var replacement: [String] = []
        if let expected {
            let inner = Array(ls[(r.lowerBound + 1)..<r.upperBound])
            // The `[table]` header utheme added itself is the block's first line.
            replacement = inner.enumerated().filter { i, l in
                !expected.contains(l) && !(i == 0 && l.hasPrefix("[") && l.hasSuffix("]"))
            }.map(\.element)
        }
        ls.replaceSubrange(r, with: replacement)
        if ls.isEmpty { return "" }
        return join(ls, trailingNewline: !hadNoEOL && (endsWithNewline(text) || text.isEmpty))
    }

    static func isHeader(_ line: String, _ name: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("[\(name)]") else { return false }
        let rest = t.dropFirst(name.count + 2).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty || rest.hasPrefix("#")
    }

    static func join(_ ls: [String], trailingNewline: Bool) -> String {
        ls.joined(separator: "\n") + (trailingNewline ? "\n" : "")
    }

    /// Lines of a TOML table `[name]` (outside any utheme block), for conflict checks.
    static func tableLines(_ text: String, _ name: String, excluding id: String) -> [String] {
        let ls = lines(text)
        let block = range(in: ls, id: id)
        var out: [String] = []
        var inside = false
        for (i, l) in ls.enumerated() {
            if let b = block, b.contains(i) { continue }
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { inside = isHeader(l, name); continue }
            if inside { out.append(l) }
        }
        return out
    }
}

/// One-key edits of JSON-with-comments files (VS Code, Zed, Claude Code settings).
public enum JSONCEdit {
    struct Member {
        var key: String
        var keyStart: Int
        var valueRange: Range<Int>
    }

    /// Byte scanner shared by the object and array editors. Comments are skipped like whitespace.
    struct Scanner {
        let b: [UInt8]
        var i = 0

        mutating func skipWS() {
            while i < b.count {
                let c = b[i]
                if c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d { i += 1; continue }
                if c == 0x2f, i + 1 < b.count, b[i + 1] == 0x2f { // //
                    while i < b.count, b[i] != 0x0a { i += 1 }
                    continue
                }
                if c == 0x2f, i + 1 < b.count, b[i + 1] == 0x2a { // /* */
                    i += 2
                    while i + 1 < b.count, !(b[i] == 0x2a && b[i + 1] == 0x2f) { i += 1 }
                    i += 2
                    continue
                }
                break
            }
        }

        mutating func skipString() throws {
            // at opening quote
            i += 1
            while i < b.count {
                if b[i] == 0x5c { i += 2; continue }
                if b[i] == 0x22 { i += 1; return }
                i += 1
            }
            throw UThemeError.parse("unterminated string")
        }

        mutating func skipValue() throws {
            skipWS()
            guard i < b.count else { throw UThemeError.parse("expected value") }
            switch b[i] {
            case 0x22: try skipString()
            case 0x7b, 0x5b: // { [
                var depth = 0
                while i < b.count {
                    let c = b[i]
                    if c == 0x22 { try skipString(); continue }
                    if c == 0x2f, i + 1 < b.count, b[i + 1] == 0x2f || b[i + 1] == 0x2a { skipWS(); continue }
                    if c == 0x7b || c == 0x5b { depth += 1 }
                    if c == 0x7d || c == 0x5d {
                        depth -= 1
                        if depth == 0 { i += 1; return }
                    }
                    i += 1
                }
                throw UThemeError.parse("unbalanced brackets")
            default:
                let start = i
                defer { if i == start { i = b.count } } // no value here: malformed, stop
                while i < b.count, ![0x2c, 0x7d, 0x5d, 0x0a, 0x0d, 0x20, 0x09, 0x2f].contains(b[i]) { i += 1 }
            }
        }
    }

    /// Scans the top-level object. Returns members and the offsets of `{` and `}`.
    static func scan(_ b: [UInt8]) throws -> (members: [Member], open: Int, close: Int) {
        var sc = Scanner(b: b)
        sc.skipWS()
        guard sc.i < b.count, b[sc.i] == 0x7b else { throw UThemeError.parse("settings file is not a JSON object") }
        let open = sc.i
        sc.i += 1
        var members: [Member] = []
        while true {
            sc.skipWS()
            guard sc.i < b.count else { throw UThemeError.parse("unterminated object") }
            if b[sc.i] == 0x7d { return (members, open, sc.i) }
            if b[sc.i] == 0x2c { sc.i += 1; continue }
            guard b[sc.i] == 0x22 else { throw UThemeError.parse("expected key") }
            let keyStart = sc.i
            try sc.skipString()
            let keyData = Data(b[(keyStart + 1)..<(sc.i - 1)])
            let key = (try? JSONSerialization.jsonObject(with: Data("\"".utf8) + keyData + Data("\"".utf8),
                                                         options: .fragmentsAllowed) as? String)
                ?? String(decoding: keyData, as: UTF8.self)
            sc.skipWS()
            guard sc.i < b.count, b[sc.i] == 0x3a else { throw UThemeError.parse("expected :") }
            sc.i += 1
            sc.skipWS()
            let vStart = sc.i
            try sc.skipValue()
            members.append(Member(key: key, keyStart: keyStart, valueRange: vStart..<sc.i))
        }
    }

    /// The raw JSON text of a top-level key's value.
    public static func get(_ text: String, key: String) -> String? {
        let b = Array(text.utf8)
        guard let s = try? scan(b), let m = s.members.last(where: { $0.key == key }) else { return nil }
        return String(decoding: b[m.valueRange], as: UTF8.self)
    }

    /// Sets a top-level key to a raw JSON value, editing only that value
    /// (or inserting one member). An empty/missing file becomes `{ key: value }`.
    public static func set(_ text: String, key: String, rawValue: String) throws -> String {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "{\n    \(jsonString(key)): \(rawValue)\n}\n"
        }
        var b = Array(text.utf8)
        let s = try scan(b)
        if let m = s.members.last(where: { $0.key == key }) {
            b.replaceSubrange(m.valueRange, with: Array(rawValue.utf8))
            return String(decoding: b, as: UTF8.self)
        }
        // Insert as the first member, matching the indentation of the existing first member.
        let indent: String
        if let first = s.members.first {
            var j = first.keyStart
            while j > 0, b[j - 1] == 0x20 || b[j - 1] == 0x09 { j -= 1 }
            indent = String(decoding: b[j..<first.keyStart], as: UTF8.self)
        } else {
            indent = "    "
        }
        let entry = "\n\(indent.isEmpty ? "    " : indent)\(jsonString(key)): \(rawValue)" + (s.members.isEmpty ? "\n" : ",")
        b.insert(contentsOf: Array(entry.utf8), at: s.open + 1)
        return String(decoding: b, as: UTF8.self)
    }

    /// Removes a top-level key (used to restore "key was absent").
    public static func remove(_ text: String, key: String) throws -> String {
        var b = Array(text.utf8)
        let s = try scan(b)
        guard let idx = s.members.lastIndex(where: { $0.key == key }) else { return text }
        let m = s.members[idx]
        // Extend over the trailing comma (or the preceding one for the last member).
        var start = m.keyStart
        var end = m.valueRange.upperBound
        var k = end
        while k < b.count, [0x20, 0x09].contains(b[k]) { k += 1 }
        if k < b.count, b[k] == 0x2c {
            end = k + 1
        } else if idx > 0 {
            var p = start - 1
            while p > s.open, [0x20, 0x09, 0x0a, 0x0d].contains(b[p]) { p -= 1 }
            if b[p] == 0x2c { start = p }
        }
        // Take the line's leading whitespace with it.
        while start > 0, [0x20, 0x09].contains(b[start - 1]) { start -= 1 }
        if start > 0, b[start - 1] == 0x0a, b[start] != 0x2c { start -= 1 }
        b.removeSubrange(start..<end)
        return String(decoding: b, as: UTF8.self)
    }
}

/// One-entry edits of a JSON array of objects keyed by `identifier.id` (VS Code's
/// extensions.json). Only utheme's own entry is added or removed; every other entry,
/// and all text around them, keeps its exact bytes. The file is never re-serialised.
public enum JSONArrayEdit {
    /// Scans the top-level array. Returns each element's byte range and the offsets of `[` and `]`.
    static func scan(_ b: [UInt8]) throws -> (elements: [Range<Int>], open: Int, close: Int) {
        var sc = JSONCEdit.Scanner(b: b)
        sc.skipWS()
        guard sc.i < b.count, b[sc.i] == 0x5b else { throw UThemeError.parse("not a JSON array") }
        let open = sc.i
        sc.i += 1
        var elements: [Range<Int>] = []
        while true {
            sc.skipWS()
            guard sc.i < b.count else { throw UThemeError.parse("unterminated array") }
            if b[sc.i] == 0x5d { return (elements, open, sc.i) }
            if b[sc.i] == 0x2c { sc.i += 1; continue }
            let start = sc.i
            try sc.skipValue()
            elements.append(start..<sc.i)
        }
    }

    /// `identifier.id` of one element, if it is an object that has one.
    static func id(_ element: ArraySlice<UInt8>) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(element)) as? [String: Any] else { return nil }
        return (o["identifier"] as? [String: Any])?["id"] as? String
    }

    /// Removes every element whose id is `id`, with its separating comma.
    public static func remove(_ text: String, id: String) throws -> String {
        var b = Array(text.utf8)
        let s = try scan(b)
        for (n, r) in s.elements.enumerated().reversed() where Self.id(b[r]) == id {
            var start = r.lowerBound, end = r.upperBound
            var k = end
            while k < s.close, [0x20, 0x09, 0x0a, 0x0d].contains(b[k]) { k += 1 }
            if k < s.close, b[k] == 0x2c {
                end = k + 1 // "ours," — take the comma after
            } else if n > 0 {
                start = s.elements[n - 1].upperBound // ",ours" (last) — take from the previous element's end
            }
            b.removeSubrange(start..<end)
        }
        return String(decoding: b, as: UTF8.self)
    }

    /// Adds `element` (replacing any element with the same id) at the end of the array.
    /// An empty or missing file becomes `[element]`.
    public static func add(_ text: String, element: String, id: String) throws -> String {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "[\(element)]" }
        var b = Array(try remove(text, id: id).utf8)
        let s = try scan(b)
        if let last = s.elements.last {
            b.insert(contentsOf: Array(",\(element)".utf8), at: last.upperBound)
        } else {
            b.insert(contentsOf: Array(element.utf8), at: s.open + 1)
        }
        return String(decoding: b, as: UTF8.self)
    }
}

/// One-key edits of flat `key = value` files: TOML top-level keys (Helix,
/// ctui, ttyp) and btop.conf.
public enum KeyLineEdit {
    static func keyLineIndex(_ ls: [String], key: String) -> Int? {
        for (i, l) in ls.enumerated() {
            let t = (i == 0 ? ByteOrderMark.split(l).rest : l).trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { return nil } // first table: top level ends
            guard t.hasPrefix(key) else { continue }
            let rest = t.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("=") { return i }
        }
        return nil
    }

    /// Where the value's text sits on a `key = value` line: a quoted string ("…" with
    /// escapes, or '…'), else everything up to a `#` comment. The rest of the line
    /// (indent, spacing, comment) is the user's and is never touched.
    static func valueRange(_ line: String) -> Range<String.Index>? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let blank: (Character) -> Bool = { $0 == " " || $0 == "\t" || $0 == "\r" }
        var start = line.index(after: eq)
        while start < line.endIndex, line[start] == " " || line[start] == "\t" { start = line.index(after: start) }
        guard start < line.endIndex else { return start..<start }
        let quote = line[start]
        if quote == "\"" || quote == "'" {
            var i = line.index(after: start)
            while i < line.endIndex {
                if quote == "\"", line[i] == "\\" {
                    i = line.index(after: i)
                    if i < line.endIndex { i = line.index(after: i) }
                    continue
                }
                if line[i] == quote { return start..<line.index(after: i) }
                i = line.index(after: i)
            }
            return start..<line.endIndex
        }
        var end = line[start...].firstIndex(of: "#") ?? line.endIndex
        while end > start, blank(line[line.index(before: end)]) { end = line.index(before: end) }
        return start..<end
    }

    public static func get(_ text: String, key: String) -> String? {
        let ls = MarkerBlock.lines(text)
        guard let i = keyLineIndex(ls, key: key), let r = valueRange(ls[i]) else { return nil }
        return String(ls[i][r])
    }

    /// Sets `key = rawValue` at the top level (before any `[table]`). Inserts exactly
    /// one line and keeps the file's final-newline style, so `remove` undoes it exactly.
    public static func set(_ text: String, key: String, rawValue: String) -> String {
        let (mark, text) = ByteOrderMark.split(text)
        if !mark.isEmpty { return mark + set(text, key: key, rawValue: rawValue) }
        var ls = MarkerBlock.lines(text)
        let line = "\(key) = \(rawValue)"
        if let i = keyLineIndex(ls, key: key) {
            if let r = valueRange(ls[i]) { ls[i].replaceSubrange(r, with: rawValue) } else { ls[i] = line }
        } else if let firstTable = ls.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[") }) {
            var at = firstTable
            while at > 0, ls[at - 1].trimmingCharacters(in: .whitespaces).hasPrefix("#") { at -= 1 }
            ls.insert(line, at: at)
        } else {
            ls.append(line)
        }
        return MarkerBlock.join(ls, trailingNewline: text.isEmpty || MarkerBlock.endsWithNewline(text))
    }

    public static func remove(_ text: String, key: String) -> String {
        let (mark, text) = ByteOrderMark.split(text)
        if !mark.isEmpty { return mark + remove(text, key: key) }
        var ls = MarkerBlock.lines(text)
        guard let i = keyLineIndex(ls, key: key) else { return text }
        ls.remove(at: i)
        if ls.isEmpty { return "" }
        return MarkerBlock.join(ls, trailingNewline: MarkerBlock.endsWithNewline(text))
    }
}

/// A tiny unified-style diff for showing hook changes before consent.
public enum TextDiff {
    public static func lines(old: String, new: String, context: Int = 2) -> String {
        let a = MarkerBlock.lines(old), b = MarkerBlock.lines(new)
        // LCS table (configs are small).
        let n = a.count, m = b.count
        if n * m > 4_000_000 { return "(file too large to diff)" }
        var t = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                t[i][j] = a[i] == b[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
            }
        }
        var ops: [(Character, String)] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] { ops.append((" ", a[i])); i += 1; j += 1 }
            else if i < n, j == m || t[i + 1][j] >= t[i][j + 1] { ops.append(("-", a[i])); i += 1 }
            else { ops.append(("+", b[j])); j += 1 }
        }
        var keep = Set<Int>()
        for (k, op) in ops.enumerated() where op.0 != " " {
            for x in max(0, k - context)...min(ops.count - 1, k + context) { keep.insert(x) }
        }
        var out: [String] = []
        var last = -1
        for k in keep.sorted() {
            if last >= 0, k != last + 1 { out.append("  …") }
            out.append("\(ops[k].0) \(ops[k].1)")
            last = k
        }
        return out.joined(separator: "\n")
    }
}
