import Foundation

/// Which palette keys a template reads, scanned from its `{{ … }}` tokens (not
/// hand-listed), so the Studio's "used by" and canvas highlights stay honest.
public enum TemplateKeys {
    /// Every key `Palette.resolve` produces, for telling `bright_red_strip` (a suffix on
    /// `bright_red`) from a key that happens to end the same way.
    public static let resolvedKeys: Set<String> = Set(Palette.resolve(raw: [:]).values.keys)

    /// The palette keys `template` reads: `{{ key }}` with any suffix (`_strip`, `_rgb`,
    /// ...), both keys of `{{ mix a b 35% }}`, `{{ ansi key }}`, and `{{#if key}}`.
    /// Context values (`theme.name`, `paths.current`, `style`) are left out.
    public static func scan(_ template: String) -> Set<String> {
        var out = Set<String>()
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "}}") else { break }
            var body = after[..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            rest = after[close.upperBound...]
            if body.hasPrefix("#if") { body = String(body.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
            if body.hasPrefix("!") { body.removeFirst() }
            let parts = body.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            var names: [String] = []
            if parts.count == 1 { names = [parts[0]] }
            else if parts.count == 2, parts[0] == "ansi" { names = [parts[1]] }
            else if parts.count == 4, ["mix", "mix_strip", "mix_rgb"].contains(parts[0]) { names = [parts[1], parts[2]] }
            for n in names { if let k = paletteKey(n) { out.insert(k) } }
        }
        return out
    }

    static func paletteKey(_ token: String) -> String? {
        guard !token.isEmpty, !token.contains("."), !token.hasPrefix("/"), !token.hasPrefix("#"),
              token != "else", token != "style", token.allSatisfy({ ThemeDraft.keyChars.contains($0) }) else { return nil }
        if resolvedKeys.contains(token) { return token }
        for (suffix, _) in TemplateRenderer.suffixes where token.hasSuffix(suffix) {
            let base = String(token.dropLast(suffix.count))
            if resolvedKeys.contains(base) { return base }
        }
        // A theme-specific key (`hyprland_active_border`), read as is.
        return token
    }
}

/// One integration that reads a colour key ("used by").
public struct KeyUse: Sendable, Equatable, Identifiable {
    public var adapter: String
    public var name: String
    public var enabled: Bool
    /// The templates that read it.
    public var templates: [String]
    /// The resolved keys it reads that come from this key: the key itself and/or keys
    /// derived from it (`red` is read as `color1` by terminals).
    public var keys: [String]
    public var id: String { adapter }
}

extension Engine {
    // MARK: - used by

    /// adapter id → template name → palette keys it reads, for every adapter on this
    /// platform. Scanned once and cached until `reload()`.
    public func templateKeys() -> [String: [String: Set<String>]] {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let c = templateKeyCache { return c }
        let store = planContext.templates
        var out: [String: [String: Set<String>]] = [:]
        for a in adapters {
            var m: [String: Set<String>] = [:]
            for (name, text) in a.colorSources(store) {
                let keys = TemplateKeys.scan(text)
                if !keys.isEmpty { m[name] = keys }
            }
            if !m.isEmpty { out[a.info.id] = m }
        }
        templateKeyCache = out
        return out
    }

    /// The integrations that read `key`, directly or through keys derived from it in
    /// `draft` (without a draft, only direct reads count). Enabled ones first.
    public func usedBy(_ key: String, in draft: ThemeDraft? = nil) -> [KeyUse] {
        let wanted = Set([key]).union(draft?.dependents(of: key) ?? [])
        let scan = templateKeys()
        var out: [KeyUse] = []
        for a in adapters {
            guard let m = scan[a.info.id] else { continue }
            var templates: [String] = []
            var keys = Set<String>()
            for (name, ks) in m {
                let hit = ks.intersection(wanted)
                if !hit.isEmpty { templates.append(name); keys.formUnion(hit) }
            }
            guard !templates.isEmpty else { continue }
            out.append(KeyUse(adapter: a.info.id, name: a.info.name, enabled: config.isEnabled(a.info.id),
                              templates: templates.sorted(), keys: keys.sorted()))
        }
        return out.sorted { ($0.enabled ? 0 : 1, $0.name.lowercased()) < ($1.enabled ? 0 : 1, $1.name.lowercased()) }
    }

    // MARK: - dry run for a draft

    /// What applying `draft` would do, without applying it: each adapter's rendered files
    /// (`PlanPreview.rendered`), diffs against what's live in `current/`, changes and
    /// reloads. The draft is written to its scratch folder (`Paths.studioDraftDir`) and
    /// rendered from there under the id it will be saved as; no state is written.
    /// - Parameter everyAdapter: every integration for this platform, not just enabled ones.
    public func plan(draft: ThemeDraft, only: Set<String>? = nil, everyAdapter: Bool = false) throws -> ApplyReport {
        let dir = try draft.writeScratch(paths: paths)
        return try plan(draftAt: dir, id: draft.saveID(paths: paths), only: only, everyAdapter: everyAdapter)
    }

    /// The same for any theme folder outside the library (loaded with origin `.user`).
    public func plan(draftAt dir: URL, id: String? = nil, only: Set<String>? = nil,
                     everyAdapter: Bool = false) throws -> ApplyReport {
        let t = try Theme.load(from: dir, origin: .user)
        let theme = Theme(id: id ?? t.id, directory: t.directory, origin: .user, palette: t.palette,
                          meta: t.meta, backgrounds: t.backgrounds, files: t.files)
        return try plan(theme, only: only, everyAdapter: everyAdapter)
    }
}
