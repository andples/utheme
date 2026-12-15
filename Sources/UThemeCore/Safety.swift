import Foundation

// The rule utheme lives by: it must never wipe or damage anyone's settings.
//
// Every write to a file utheme doesn't own goes through `UserFiles.edit`, which:
//   1. refuses files that look unsafe to touch (binary, huge, unreadable, not UTF-8);
//   2. computes the new text, then *proves* the edit is the narrow one intended:
//      every line of the old file must survive except the few the edit is allowed
//      to replace, and structured files (JSONC) must keep every other member's value;
//   3. backs up the original (every time, not just the first);
//   4. re-reads the file right before writing, and aborts if it changed meanwhile;
//   5. writes atomically, re-reads, and restores the backup if the result isn't
//      exactly what was intended.
// Anything that fails a check is skipped and reported; the file is left as it was.

public enum SafetyError: Error, CustomStringConvertible, Equatable {
    case refused(String)

    public var description: String {
        switch self { case .refused(let s): return "left untouched for safety: \(s)" }
    }
}

/// What kind of change an edit is, which decides what it may remove.
package enum EditKind {
    /// Add (or refresh) a utheme marker block.
    case hookInstall(id: String)
    /// Remove a utheme marker block.
    case hookRemove(id: String)
    /// Set or restore one key; `format` decides how the change is checked.
    case key(String, KeyFormat)
    /// Remove one key we added.
    case keyRemove(String, KeyFormat)
    /// Add or remove utheme's own entry (by `identifier.id`) in a JSON array of
    /// entries owned by another app (VS Code's extensions.json).
    case arrayEntry(id: String)
}

enum EditGuard {
    static let maxBytes = 5 * 1024 * 1024

    static func checkReadable(_ data: Data, _ url: URL) throws -> String {
        if data.count > maxBytes { throw SafetyError.refused("\(url.lastPathComponent) is larger than 5 MB") }
        if data.contains(0) { throw SafetyError.refused("\(url.lastPathComponent) looks like a binary file") }
        guard let s = String(data: data, encoding: .utf8) else {
            throw SafetyError.refused("\(url.lastPathComponent) isn't UTF-8 text")
        }
        // Foundation drops a byte-order mark; keep it, so every byte can go back.
        return s.utf8.count == data.count ? s : String(decoding: data, as: UTF8.self)
    }

    /// Lines of `old` that are missing from `new` (as a multiset).
    static func removedLines(_ old: String, _ new: String) -> [String] {
        var counts: [String: Int] = [:]
        for l in MarkerBlock.lines(new) { counts[l, default: 0] += 1 }
        var removed: [String] = []
        for l in MarkerBlock.lines(old) {
            if let c = counts[l], c > 0 { counts[l] = c - 1 } else { removed.append(l) }
        }
        return removed
    }

    static func addedLines(_ old: String, _ new: String) -> [String] { removedLines(new, old) }

    /// Throws unless `new` differs from `old` only in the way `kind` allows.
    static func verify(_ old: String, _ new: String, _ kind: EditKind) throws {
        if old == new { return }
        switch kind {
        case .hookInstall(let id):
            // Only the lines of our own previous block may go.
            let ours = Set(MarkerBlock.body(old, id: id) ?? []).union(markerLines(old, id))
            let removed = removedLines(old, new).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if let bad = removed.first(where: { !ours.contains($0) }) {
                throw SafetyError.refused("adding the hook would have removed “\(bad.prefix(80))”")
            }
            guard MarkerBlock.contains(new, id: id) else { throw SafetyError.refused("hook block missing after edit") }
            // Removing the block again must give back the original, apart from blank lines.
            let roundTrip = MarkerBlock.remove(new, id: id)
            let base = MarkerBlock.contains(old, id: id) ? MarkerBlock.remove(old, id: id) : old
            if squash(roundTrip) != squash(base) {
                throw SafetyError.refused("the hook edit wasn't a clean insertion")
            }

        case .hookRemove(let id):
            let block = Set(MarkerBlock.body(old, id: id) ?? []).union(markerLines(old, id))
            for l in removedLines(old, new) where !l.trimmingCharacters(in: .whitespaces).isEmpty && !block.contains(l) {
                throw SafetyError.refused("removing the hook would also have removed “\(l.prefix(80))”")
            }
            if !addedLines(old, new).filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).isEmpty {
                throw SafetyError.refused("removing the hook would have added lines")
            }

        case .key(let key, .toml), .keyRemove(let key, .toml):
            let removed = removedLines(old, new)
            let added = addedLines(old, new).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let keyLine: (String) -> Bool = { l in
                let t = ByteOrderMark.split(l).rest.trimmingCharacters(in: .whitespaces)
                return t.hasPrefix(key) && t.dropFirst(key.count).trimmingCharacters(in: .whitespaces).hasPrefix("=")
            }
            if removed.count > 1 || removed.contains(where: { !keyLine($0) && !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                throw SafetyError.refused("setting \(key) would have changed other lines")
            }
            if added.count > 1 || added.contains(where: { !keyLine($0) }) {
                throw SafetyError.refused("setting \(key) would have added other lines")
            }
            // Changing the value in place: the rest of that line (indent, spacing, a
            // trailing comment) must stay exactly as it was.
            if let r = removed.first(where: keyLine), let a = added.first,
               let rv = KeyLineEdit.valueRange(r), let av = KeyLineEdit.valueRange(a),
               r[..<rv.lowerBound] != a[..<av.lowerBound] || r[rv.upperBound...] != a[av.upperBound...] {
                throw SafetyError.refused("setting \(key) would have changed the rest of its line")
            }
            // If we could read the file before, it must still be readable after.
            if (try? TOML.parse(old)) != nil, (try? TOML.parse(new)) == nil {
                throw SafetyError.refused("setting \(key) would have made the file invalid")
            }

        case .arrayEntry(let id):
            try verifyArrayEntry(old, new, id: id)

        case .key(let key, .jsonc), .keyRemove(let key, .jsonc):
            let a = Array(old.utf8), b = Array(new.utf8)
            if old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // A brand-new settings file holds exactly our one key.
                let s = try JSONCEdit.scan(b)
                guard s.members.map(\.key) == [key] else { throw SafetyError.refused("new settings file has unexpected content") }
                return
            }
            let sa = try JSONCEdit.scan(a)
            let sb: (members: [JSONCEdit.Member], open: Int, close: Int)
            do { sb = try JSONCEdit.scan(b) } catch {
                throw SafetyError.refused("setting \(key) would have made the file invalid")
            }
            func others(_ s: (members: [JSONCEdit.Member], open: Int, close: Int), _ bytes: [UInt8]) -> [(String, [UInt8])] {
                s.members.filter { $0.key != key }.map { ($0.key, Array(bytes[$0.valueRange])) }
            }
            let oa = others(sa, a), ob = others(sb, b)
            guard oa.count == ob.count, zip(oa, ob).allSatisfy({ $0.0 == $1.0 && $0.1 == $1.1 }) else {
                throw SafetyError.refused("setting \(key) would have changed other settings")
            }
            // Text before the object and after it (comments, whitespace) is untouched.
            guard Array(a[..<sa.open]) == Array(b[..<sb.open]), Array(a[(sa.close + 1)...]) == Array(b[(sb.close + 1)...]) else {
                throw SafetyError.refused("setting \(key) would have changed text outside the settings")
            }
            // Comments are all kept (those inside the value being replaced excepted; the
            // original value, comments and all, is in the baseline for restoring).
            func withoutTarget(_ sc: (members: [JSONCEdit.Member], open: Int, close: Int), _ bytes: [UInt8]) -> String {
                guard let m = sc.members.last(where: { $0.key == key }) else { return String(decoding: bytes, as: UTF8.self) }
                var copy = bytes
                copy.removeSubrange(m.valueRange)
                return String(decoding: copy, as: UTF8.self)
            }
            if commentCount(withoutTarget(sa, a)) > commentCount(withoutTarget(sb, b)) {
                throw SafetyError.refused("setting \(key) would have dropped a comment")
            }
        }
    }

    static func verifyArrayEntry(_ old: String, _ new: String, id: String) throws {
        let a = Array(old.utf8), b = Array(new.utf8)
        // Whatever we write must be strict JSON (the owning app parses it as such).
        guard (try? JSONSerialization.jsonObject(with: Data(b))) is [Any] else {
            throw SafetyError.refused("the \(id) entry edit would have made the file invalid")
        }
        // Foundation's parser also accepts trailing commas; the owning app may not.
        if laxities(b) > laxities(a) {
            throw SafetyError.refused("the \(id) entry edit would have made the file invalid")
        }
        let sb = try JSONArrayEdit.scan(b)
        if sb.elements.filter({ JSONArrayEdit.id(b[$0]) == id }).count > 1 {
            throw SafetyError.refused("the edit would have duplicated the \(id) entry")
        }
        if old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard sb.elements.allSatisfy({ JSONArrayEdit.id(b[$0]) == id }) else {
                throw SafetyError.refused("new file has unexpected content")
            }
            return
        }
        let sa: (elements: [Range<Int>], open: Int, close: Int)
        do { sa = try JSONArrayEdit.scan(a) } catch { throw SafetyError.refused("the file isn't a JSON array") }
        // Every other entry keeps its exact text and order.
        let others: ((elements: [Range<Int>], open: Int, close: Int), [UInt8]) -> [[UInt8]] = { s, bytes in
            s.elements.filter { JSONArrayEdit.id(bytes[$0]) != id }.map { Array(bytes[$0]) }
        }
        guard others(sa, a) == others(sb, b) else {
            throw SafetyError.refused("the \(id) entry edit would have changed other entries")
        }
        guard Array(a[..<sa.open]) == Array(b[..<sb.open]), Array(a[(sa.close + 1)...]) == Array(b[(sb.close + 1)...]) else {
            throw SafetyError.refused("the \(id) entry edit would have changed text outside the list")
        }
    }

    /// Things strict JSON forbids but lenient parsers accept: trailing commas and comments.
    static func laxities(_ b: [UInt8]) -> Int {
        var n = 0, i = 0, lastSignificant: UInt8 = 0
        while i < b.count {
            let c = b[i]
            if c == 0x22 { // skip the string
                i += 1
                while i < b.count, b[i] != 0x22 { i += b[i] == 0x5c ? 2 : 1 }
                lastSignificant = 0x22
            } else if c == 0x2f, i + 1 < b.count, b[i + 1] == 0x2f || b[i + 1] == 0x2a {
                n += 1
            } else if c == 0x5d || c == 0x7d {
                if lastSignificant == 0x2c { n += 1 }
                lastSignificant = c
            } else if ![0x20, 0x09, 0x0a, 0x0d].contains(c) {
                lastSignificant = c
            }
            i += 1
        }
        return n
    }

    static func markerLines(_ text: String, _ id: String) -> Set<String> {
        let ls = MarkerBlock.lines(text)
        guard let r = MarkerBlock.range(in: ls, id: id) else { return [] }
        return Set(ls[r])
    }

    static func squash(_ s: String) -> String {
        MarkerBlock.lines(s).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
    }

    static func commentCount(_ s: String) -> Int {
        s.components(separatedBy: "//").count + s.components(separatedBy: "/*").count - 2
    }
}

/// Fingerprint of file contents, to know whether a file is still exactly what utheme wrote.
func fingerprint(_ data: Data) -> String {
    var h: UInt64 = 0xcbf29ce484222325
    for b in data { h = (h ^ UInt64(b)) &* 0x100000001b3 }
    return String(h, radix: 16) + "-\(data.count)"
}

package enum UserFiles {
    /// Safely edits a file utheme doesn't own. `transform` gets the current text
    /// ("" if missing). Returns false if nothing needed to change.
    @discardableResult
    package static func edit(_ url: URL, kind: EditKind, create: Bool, backups: URL,
                     transform: (String) throws -> String) throws -> Bool {
        let fm = FileManager.default
        let target = resolvingSymlinks(url)
        let exists = fm.fileExists(atPath: target.path)
        if !exists && !create { throw SafetyError.refused("\(url.path) doesn't exist") }
        if exists, fm.isDirectory(target) { throw SafetyError.refused("\(url.path) is a folder") }
        if exists, !fm.isWritableFile(atPath: target.path) { throw SafetyError.refused("\(url.path) is read-only") }

        let oldData = exists ? try Data(contentsOf: target) : Data()
        let old = try EditGuard.checkReadable(oldData, url)
        let new = try transform(old)
        if new == old { return false }
        try EditGuard.verify(old, new, kind)

        var backup: URL?
        if exists { backup = try backupFile(target, oldData, into: backups) }

        // The file must not have changed while we were working.
        let again = exists ? (try? Data(contentsOf: target)) : nil
        if exists && again != oldData {
            throw SafetyError.refused("\(url.lastPathComponent) changed while utheme was editing it; try again")
        }
        if !exists && fm.fileExists(atPath: target.path) {
            throw SafetyError.refused("\(url.lastPathComponent) appeared while utheme was editing it; try again")
        }

        try atomicWrite(new, to: url, sync: true)

        // Read back. Anything other than exactly what we meant: put the original back.
        let written = try? Data(contentsOf: target)
        if written != Data(new.utf8) {
            if let backup { try? fm.removeItem(at: target); try? fm.copyItem(at: backup, to: target) }
            throw SafetyError.refused("\(url.lastPathComponent) didn't read back correctly; restored the original")
        }
        return true
    }

    /// Copies the file into the backups folder (keeping the 20 newest per file name).
    package static func backupFile(_ file: URL, _ data: Data, into dir: URL) throws -> URL {
        let fm = FileManager.default
        // Settings files can hold tokens, so copies are for the user's eyes only.
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        // Encode the full path so two settings.json files don't collide.
        var tag = file.path.replacingOccurrences(of: "/", with: "%")
        // File names stop at 255 bytes: for a very deep path, its end and a fingerprint.
        if tag.utf8.count > 200 {
            let id = fingerprint(Data(tag.utf8))
            while tag.utf8.count > 170 { tag.removeFirst() }
            tag = "%\(id)…\(tag)"
        }
        let dest = dir.appendingPathComponent("\(f.string(from: Date()))-\(UUID().uuidString.prefix(4))\(tag)")
        try writeNew(data, to: dest, mode: 0o600)
        let mine = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(tag) }.sorted()
        for old in mine.dropLast(20) { try? fm.removeItem(at: dir.appendingPathComponent(old)) }
        return dest
    }
}
