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
    /// reloads, rendered under the id it will be saved as. No state is written: the draft
    /// is rendered from a hidden folder in `Paths.studioDir` that's removed afterwards (not
    /// its scratch folder, so a dry run never looks like an unsaved draft next launch).
    /// - Parameter everyAdapter: every integration for this platform, not just enabled ones.
    /// - Parameter styles: adapter id → colour style to preview instead of the configured one.
    public func plan(draft: ThemeDraft, only: Set<String>? = nil, everyAdapter: Bool = false,
                     styles: [String: String] = [:]) throws -> ApplyReport {
        let dir = paths.studioDir.appendingPathComponent(".plan-\(draft.id)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try draft.write(to: dir)
        return try plan(draftAt: dir, id: draft.saveID(paths: paths), only: only, everyAdapter: everyAdapter, styles: styles)
    }

    /// The same for any theme folder outside the library (loaded with origin `.user`).
    public func plan(draftAt dir: URL, id: String? = nil, only: Set<String>? = nil,
                     everyAdapter: Bool = false, styles: [String: String] = [:]) throws -> ApplyReport {
        let t = try Theme.load(from: dir, origin: .user)
        let theme = Theme(id: id ?? t.id, directory: t.directory, origin: .user, palette: t.palette,
                          meta: t.meta, backgrounds: t.backgrounds, files: t.files)
        return try plan(theme, only: only, everyAdapter: everyAdapter, styles: styles)
    }

    // MARK: - the Studio's Files view

    /// Per integration, what it would write for `draft` (docs/STUDIO.md "Per-integration
    /// preview"): each file's rendered text, its diff against what's live in `current/`
    /// and against the theme as last saved (the folder the draft was opened from, rendered
    /// under the same id and styles, so only the edits show). Enabled integrations first.
    /// Nothing is applied and config.toml isn't touched, even with `styles`.
    public func studioFiles(draft: ThemeDraft, everyAdapter: Bool = false,
                            styles: [String: String] = [:]) throws -> [StudioIntegration] {
        let id = draft.saveID(paths: paths)
        let report = try plan(draft: draft, everyAdapter: everyAdapter, styles: styles)
        var saved: [String: [String: String]]?
        if let src = draft.sourceDirectory, FileManager.default.entryExists(src.appendingPathComponent("colors.toml")),
           let r = try? plan(draftAt: src, id: id, everyAdapter: everyAdapter, styles: styles) {
            var m: [String: [String: String]] = [:]
            for p in r.preview { m[p.adapter] = Dictionary(p.rendered, uniquingKeysWith: { _, b in b }) }
            saved = m
        }
        var preview = config
        for (k, v) in styles { preview.styles[k] = v }
        var out: [StudioIntegration] = []
        for result in report.results {
            guard let a = adapter(result.id) else { continue }
            var item = StudioIntegration(adapter: a.info.id, name: a.info.name, enabled: config.isEnabled(a.info.id),
                                         styles: a.info.styles, style: preview.style(for: a.info),
                                         configuredStyle: config.style(for: a.info))
            if result.status != .ok { item.problem = result.message ?? result.status.rawValue }
            if let p = report.preview.first(where: { $0.adapter == a.info.id }) {
                item.changes = p.changes
                item.reloads = p.reloads
                item.notes = p.notes
                let before = saved?[a.info.id]
                item.files = p.rendered.map { path, text in
                    var f = StudioFile(path: path, text: text)
                    if let live = try? String(contentsOf: paths.current.appendingPathComponent(path), encoding: .utf8) {
                        f.live = live == text ? "" : TextDiff.lines(old: live, new: text, context: 2)
                    }
                    if let before {
                        let old = before[path] ?? ""
                        f.saved = old == text ? "" : TextDiff.lines(old: old, new: text, context: 2)
                    }
                    return f
                }
            }
            out.append(item)
        }
        return out.sorted { ($0.enabled ? 0 : 1, $0.name.lowercased()) < ($1.enabled ? 0 : 1, $1.name.lowercased()) }
    }
}

/// One integration in the Studio's Files view.
public struct StudioIntegration: Sendable, Equatable, Identifiable {
    public var adapter: String
    public var name: String
    public var enabled: Bool
    /// The colour styles it offers (`[[style]]`), the default first; empty for most.
    public var styles: [AdapterStyle]
    /// The style these files were rendered with (a preview choice, or the configured one).
    public var style: String?
    /// The style config.toml chooses (what `utheme style` set).
    public var configuredStyle: String?
    public var files: [StudioFile] = []
    public var changes: [String] = []
    public var reloads: [String] = []
    public var notes: [String] = []
    /// Why there are no files (not installed, the render failed).
    public var problem: String?
    public var id: String { adapter }

    public init(adapter: String, name: String, enabled: Bool, styles: [AdapterStyle] = [],
                style: String? = nil, configuredStyle: String? = nil) {
        self.adapter = adapter; self.name = name; self.enabled = enabled
        self.styles = styles; self.style = style; self.configuredStyle = configuredStyle
    }
}

/// One file an integration would write (a path in `current/`).
public struct StudioFile: Sendable, Equatable, Identifiable {
    public var path: String
    /// The full rendered text.
    public var text: String
    /// Diff against the file live in `current/` now: nil when there's none there, ""
    /// when it's the same.
    public var live: String?
    /// Diff against the theme as last saved: nil for a draft that was never saved, ""
    /// when the edits don't change this file.
    public var saved: String?
    public var id: String { path }

    public init(path: String, text: String, live: String? = nil, saved: String? = nil) {
        self.path = path; self.text = text; self.live = live; self.saved = saved
    }

    /// Line numbers (0-based) of `text` that hold `color`: as hex in any case, with or
    /// without the `#`, or as `r,g,b` / `r, g, b`. For "where does this colour land".
    public func lines(containing color: RGB) -> [Int] {
        let needles = [color.strip.lowercased(), "\(color.r),\(color.g),\(color.b)", "\(color.r), \(color.g), \(color.b)"]
        var out: [Int] = []
        for (i, line) in splitLines(text).enumerated() {
            let l = line.lowercased()
            if needles.contains(where: { l.contains($0) }) { out.append(i) }
        }
        return out
    }
}
