import Foundation

/// A small TOML reader, enough for utheme.toml, adapter manifests and
/// config.toml: strings (all four kinds), integers, floats, booleans, arrays,
/// inline tables, `[tables]`, `[[arrays of tables]]` and dotted keys. Dates
/// are kept as strings. colors.toml is *not* read with this; it goes through
/// `OmarchyColors`, which mirrors Omarchy's own line parser for parity.
public indirect enum TOMLValue: Equatable, Sendable {
    case string(String)
    case integer(Int)
    case float(Double)
    case bool(Bool)
    case array([TOMLValue])
    case table([String: TOMLValue])

    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var int: Int? {
        switch self {
        case .integer(let i): return i
        case .float(let d): return Int(exactly: d.rounded(.towardZero))
        default: return nil
        }
    }
    public var double: Double? {
        switch self {
        case .float(let d): return d
        case .integer(let i): return Double(i)
        default: return nil
        }
    }
    public var array: [TOMLValue]? { if case .array(let a) = self { return a }; return nil }
    public var table: [String: TOMLValue]? { if case .table(let t) = self { return t }; return nil }
    public var stringArray: [String]? { array?.compactMap(\.string) }

    public subscript(key: String) -> TOMLValue? { table?[key] }

    /// Follows a dotted path ("native.vscode.theme").
    public func lookup(_ path: String) -> TOMLValue? {
        var cur: TOMLValue? = self
        for part in path.split(separator: ".") {
            cur = cur?[String(part)]
        }
        return cur
    }
}

public enum TOML {
    public static func parse(_ text: String) throws -> TOMLValue {
        var p = Parser(Array((text.unicodeScalars.first == "\u{FEFF}" ? text.unicodeScalars.dropFirst() : text.unicodeScalars[...])))
        return .table(try p.document())
    }

    public static func parse(contentsOf url: URL) throws -> TOMLValue {
        let text: String
        do { text = try String(contentsOf: url, encoding: .utf8) } catch {
            throw UThemeError.io("cannot read \(url.path)")
        }
        do { return try parse(text) } catch let UThemeError.parse(msg) {
            throw UThemeError.parse("\(url.lastPathComponent): \(msg)")
        }
    }

    /// Encodes a string as a TOML basic string.
    public static func quote(_ s: String) -> String {
        var out = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                if c.value < 0x20 { out += String(format: "\\u%04X", c.value) } else { out.unicodeScalars.append(c) }
            }
        }
        return out + "\""
    }
}

private struct Parser {
    let s: [Unicode.Scalar]
    var i = 0
    var line = 1
    var depth = 0

    init(_ s: [Unicode.Scalar]) { self.s = s }

    var atEnd: Bool { i >= s.count }
    var peek: Unicode.Scalar? { i < s.count ? s[i] : nil }

    func fail(_ msg: String) -> UThemeError { .parse("line \(line): \(msg)") }

    mutating func advance() {
        if s[i] == "\n" { line += 1 }
        i += 1
    }

    mutating func skipSpaces() {
        while let c = peek, c == " " || c == "\t" { advance() }
    }

    mutating func skipComment() {
        if peek == "#" { while let c = peek, c != "\n" { advance() } }
    }

    /// Whitespace, newlines and comments (inside arrays).
    mutating func skipAll() {
        while let c = peek {
            if c == " " || c == "\t" || c == "\n" || c == "\r" { advance() }
            else if c == "#" { skipComment() }
            else { break }
        }
    }

    mutating func endOfLine() throws {
        skipSpaces()
        skipComment()
        if peek == "\r" { advance() }
        if let c = peek, c != "\n" { throw fail("unexpected '\(c)' after value") }
        if peek == "\n" { advance() }
    }

    mutating func document() throws -> [String: TOMLValue] {
        var root: [String: TOMLValue] = [:]
        var currentPath: [String] = []
        var currentIsArrayElement = false
        var definedTables = Set<String>()

        while true {
            skipAll()
            guard let c = peek else { break }
            if c == "[" {
                advance()
                let isArray = peek == "["
                if isArray { advance() }
                skipSpaces()
                let path = try key()
                skipSpaces()
                guard peek == "]" else { throw fail("expected ]") }
                advance()
                if isArray {
                    guard peek == "]" else { throw fail("expected ]]") }
                    advance()
                }
                try endOfLine()
                if isArray {
                    try Self.appendArrayTable(&root, path)
                } else {
                    let joined = path.joined(separator: "\u{1}")
                    if definedTables.contains(joined) { throw fail("table [\(path.joined(separator: "."))] defined twice") }
                    definedTables.insert(joined)
                    try Self.ensureTable(&root, path)
                }
                currentPath = path
                currentIsArrayElement = isArray
            } else {
                let k = try key()
                skipSpaces()
                guard peek == "=" else { throw fail("expected = after key") }
                advance()
                skipSpaces()
                let v = try value()
                try endOfLine()
                try Self.insert(&root, currentPath, arrayElement: currentIsArrayElement, key: k, value: v, line: line)
            }
        }
        return root
    }

    mutating func key() throws -> [String] {
        var parts: [String] = []
        while true {
            skipSpaces()
            guard let c = peek else { throw fail("expected key") }
            if c == "\"" {
                parts.append(try basicString())
            } else if c == "'" {
                parts.append(try literalString())
            } else {
                var k = ""
                while let c = peek, c.properties.isAlphabetic || ("0"..."9").contains(c) || c == "_" || c == "-" {
                    k.unicodeScalars.append(c)
                    advance()
                }
                if k.isEmpty { throw fail("invalid key") }
                parts.append(k)
            }
            skipSpaces()
            if peek == "." { advance() } else { break }
        }
        return parts
    }

    mutating func value() throws -> TOMLValue {
        guard let c = peek else { throw fail("expected value") }
        // A file of nothing but "[" would otherwise run out of stack.
        depth += 1
        defer { depth -= 1 }
        guard depth < 100 else { throw fail("nested too deeply") }
        switch c {
        case "\"":
            if match("\"\"\"") { return .string(try multilineBasic()) }
            return .string(try basicString())
        case "'":
            if match("'''") { return .string(try multilineLiteral()) }
            return .string(try literalString())
        case "[":
            advance()
            var items: [TOMLValue] = []
            while true {
                skipAll()
                if peek == "]" { advance(); break }
                items.append(try value())
                skipAll()
                if peek == "," { advance(); continue }
                skipAll()
                guard peek == "]" else { throw fail("expected , or ] in array") }
                advance()
                break
            }
            return .array(items)
        case "{":
            advance()
            var table: [String: TOMLValue] = [:]
            skipSpaces()
            if peek == "}" { advance(); return .table(table) }
            while true {
                skipSpaces()
                let k = try key()
                skipSpaces()
                guard peek == "=" else { throw fail("expected = in inline table") }
                advance()
                skipSpaces()
                let v = try value()
                try Self.insert(&table, [], arrayElement: false, key: k, value: v, line: line)
                skipSpaces()
                if peek == "," { advance(); continue }
                guard peek == "}" else { throw fail("expected , or } in inline table") }
                advance()
                break
            }
            return .table(table)
        default:
            var raw = ""
            while let c = peek, !(c == "," || c == "]" || c == "}" || c == "\n" || c == "\r" || c == "#" || c == " " || c == "\t") {
                raw.unicodeScalars.append(c)
                advance()
            }
            if raw == "true" { return .bool(true) }
            if raw == "false" { return .bool(false) }
            let cleaned = raw.replacingOccurrences(of: "_", with: "")
            if let n = Int(cleaned) { return .integer(n) }
            if cleaned.hasPrefix("0x"), let n = Int(cleaned.dropFirst(2), radix: 16) { return .integer(n) }
            if let d = Double(cleaned) { return .float(d) }
            if raw == "inf" || raw == "+inf" { return .float(.infinity) }
            if raw == "-inf" { return .float(-.infinity) }
            if raw == "nan" { return .float(.nan) }
            if !raw.isEmpty, raw.first!.isNumber { return .string(raw) } // dates/times, kept as text
            throw fail("invalid value '\(raw)'")
        }
    }

    mutating func match(_ lit: String) -> Bool {
        let scalars = Array(lit.unicodeScalars)
        guard i + scalars.count <= s.count else { return false }
        for (n, c) in scalars.enumerated() where s[i + n] != c { return false }
        for _ in scalars { advance() }
        return true
    }

    mutating func basicString() throws -> String {
        advance() // "
        var out = ""
        while true {
            guard let c = peek else { throw fail("unterminated string") }
            if c == "\n" { throw fail("newline in string") }
            advance()
            if c == "\"" { return out }
            if c == "\\" { out.unicodeScalars.append(contentsOf: try escape()) } else { out.unicodeScalars.append(c) }
        }
    }

    mutating func literalString() throws -> String {
        advance() // '
        var out = ""
        while true {
            guard let c = peek else { throw fail("unterminated string") }
            if c == "\n" { throw fail("newline in string") }
            advance()
            if c == "'" { return out }
            out.unicodeScalars.append(c)
        }
    }

    mutating func multilineBasic() throws -> String {
        if peek == "\r" { advance() }
        if peek == "\n" { advance() }
        var out = ""
        while true {
            guard peek != nil else { throw fail("unterminated multi-line string") }
            if match("\"\"\"") {
                // Up to two extra quotes may close the string.
                while peek == "\"" { out += "\""; advance() }
                return out
            }
            let c = peek!
            advance()
            if c == "\\" {
                if let n = peek, n == "\n" || n == " " || n == "\t" || n == "\r" {
                    // Line-ending backslash: trim whitespace up to the next content.
                    while let w = peek, w == "\n" || w == " " || w == "\t" || w == "\r" { advance() }
                } else {
                    out.unicodeScalars.append(contentsOf: try escape())
                }
            } else {
                out.unicodeScalars.append(c)
            }
        }
    }

    mutating func multilineLiteral() throws -> String {
        if peek == "\r" { advance() }
        if peek == "\n" { advance() }
        var out = ""
        while true {
            guard peek != nil else { throw fail("unterminated multi-line string") }
            if match("'''") {
                while peek == "'" { out += "'"; advance() }
                return out
            }
            out.unicodeScalars.append(peek!)
            advance()
        }
    }

    mutating func escape() throws -> [Unicode.Scalar] {
        guard let c = peek else { throw fail("bad escape") }
        advance()
        switch c {
        case "n": return ["\n"]
        case "t": return ["\t"]
        case "r": return ["\r"]
        case "b": return ["\u{8}"]
        case "f": return ["\u{c}"]
        case "e": return ["\u{1b}"]
        case "\"": return ["\""]
        case "\\": return ["\\"]
        case "u", "U":
            let len = c == "u" ? 4 : 8
            var hex = ""
            for _ in 0..<len {
                guard let h = peek else { throw fail("bad unicode escape") }
                hex.unicodeScalars.append(h)
                advance()
            }
            guard let v = UInt32(hex, radix: 16), let sc = Unicode.Scalar(v) else { throw fail("bad unicode escape") }
            return [sc]
        default:
            throw fail("unknown escape \\\(c)")
        }
    }

    // MARK: tree building

    static func ensureTable(_ root: inout [String: TOMLValue], _ path: [String]) throws {
        guard let first = path.first else { return }
        var child: [String: TOMLValue]
        switch root[first] {
        case nil: child = [:]
        case .table(let t): child = t
        case .array(var arr):
            // [a.b] after [[a]] extends the last element.
            guard case .table(var last)? = arr.last else { throw UThemeError.parse("\(first) is not a table") }
            try ensureTable(&last, Array(path.dropFirst()))
            arr[arr.count - 1] = .table(last)
            root[first] = .array(arr)
            return
        default: throw UThemeError.parse("\(first) is not a table")
        }
        try ensureTable(&child, Array(path.dropFirst()))
        root[first] = .table(child)
    }

    static func appendArrayTable(_ root: inout [String: TOMLValue], _ path: [String]) throws {
        let first = path[0]
        if path.count == 1 {
            switch root[first] {
            case nil: root[first] = .array([.table([:])])
            case .array(var arr): arr.append(.table([:])); root[first] = .array(arr)
            default: throw UThemeError.parse("\(first) is not an array of tables")
            }
            return
        }
        switch root[first] {
        case nil:
            var t: [String: TOMLValue] = [:]
            try appendArrayTable(&t, Array(path.dropFirst()))
            root[first] = .table(t)
        case .table(var t):
            try appendArrayTable(&t, Array(path.dropFirst()))
            root[first] = .table(t)
        case .array(var arr):
            guard case .table(var last)? = arr.last else { throw UThemeError.parse("bad array table") }
            try appendArrayTable(&last, Array(path.dropFirst()))
            arr[arr.count - 1] = .table(last)
            root[first] = .array(arr)
        default: throw UThemeError.parse("\(first) is not a table")
        }
    }

    /// Inserts `key` (possibly dotted) under the table at `path`. When the
    /// header was `[[x]]`, `arrayElement` targets the last element.
    static func insert(_ root: inout [String: TOMLValue], _ path: [String], arrayElement: Bool,
                       key: [String], value: TOMLValue, line: Int) throws {
        if path.isEmpty {
            try insertKey(&root, key, value, line: line)
            return
        }
        let first = path[0]
        let rest = Array(path.dropFirst())
        switch root[first] {
        case .table(var t):
            try insert(&t, rest, arrayElement: arrayElement, key: key, value: value, line: line)
            root[first] = .table(t)
        case .array(var arr):
            guard case .table(var last)? = arr.last else { throw UThemeError.parse("line \(line): bad table") }
            try insert(&last, rest, arrayElement: arrayElement, key: key, value: value, line: line)
            arr[arr.count - 1] = .table(last)
            root[first] = .array(arr)
        case nil:
            var t: [String: TOMLValue] = [:]
            try insert(&t, rest, arrayElement: arrayElement, key: key, value: value, line: line)
            root[first] = .table(t)
        default:
            throw UThemeError.parse("line \(line): \(first) is not a table")
        }
    }

    static func insertKey(_ table: inout [String: TOMLValue], _ key: [String], _ value: TOMLValue, line: Int) throws {
        let first = key[0]
        if key.count == 1 {
            if table[first] != nil { throw UThemeError.parse("line \(line): duplicate key '\(first)'") }
            table[first] = value
            return
        }
        var child: [String: TOMLValue]
        switch table[first] {
        case nil: child = [:]
        case .table(let t): child = t
        default: throw UThemeError.parse("line \(line): '\(first)' is not a table")
        }
        try insertKey(&child, Array(key.dropFirst()), value, line: line)
        table[first] = .table(child)
    }
}
