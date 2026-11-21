import Foundation

/// An adapter described entirely by data: `adapters/<id>/adapter.toml` plus
/// templates. Most integrations are one of these (DESIGN §4.1).
///
/// ```toml
/// id = "kitty"
/// name = "kitty"
/// category = "terminal"
/// tier = "generated"
/// summary = "Colours via an include file; live reload with SIGUSR1."
/// platforms = ["macos", "linux"]
///
/// [detect]
/// apps = ["kitty.app"]          # any match = installed
/// binaries = ["kitty"]
/// paths = ["~/.config/kitty"]
///
/// [[style]]                     # optional colour styles; the first (or `default = true`)
/// id = "palette"                # is the default, chosen per adapter in config [styles]
/// summary = "Terminal palette colours; a switch recolours the scrollback too"
///
/// [[file]]                      # rendered into current/<output>
/// template = "kitty.conf.tpl"
/// output = "kitty.conf"
/// style = "exact"               # optional: only when this colour style is chosen
/// override = "kitty.conf"       # a theme's own file wins (sanitised by override_deny)
/// override_deny = ['^\s*shell\b']
///
/// [[hook]]                      # added once, on enable
/// files = ["~/.config/kitty/kitty.conf"]   # first existing; else the first if create = true
/// create = true
/// comment = "#"
/// position = "end"              # end | start | toml-table:<name>
/// lines = ["include {{ paths.current }}/kitty.conf"]
/// conflict = '^\s*import\s*='   # optional: lines that make the hook unsafe → manual
///
/// [[link]]   path = "~/.config/x/themes/utheme.toml"   target = "x.toml"
/// [[copy]]   path = "~/.warp/themes/utheme.yaml"       source = "warp.yaml"
/// [[key]]    file = "~/.config/helix/config.toml"  format = "toml"  key = "theme"
///            value = '"utheme"'   create = false
/// [[defaults]] domain = "com.apple.dt.Xcode" key = "XCFontAndColorCurrentTheme" string = "utheme.xccolortheme"
/// [[reload]] kind = "signal"  process = "kitty"  signal = "USR1"
/// [[reload]] kind = "command" argv = ["tmux", "source-file", "{{ paths.current }}/tmux.conf"] if_running = "tmux"
/// ```
/// Every string except `id` is rendered as a template against the theme,
/// so paths and values can use `{{ native.x }}`, `{{ paths.current }}` etc.
/// With styles, templates also see `{{ style }}` and `{{#if style.<id>}}`.
public struct ManifestAdapter: Adapter {
    public let info: AdapterInfo
    let raw: TOMLValue
    let dir: URL

    public init(directory: URL) throws {
        let t = try TOML.parse(contentsOf: directory.appendingPathComponent("adapter.toml"))
        guard let id = t["id"]?.string, let name = t["name"]?.string else {
            throw UThemeError.invalid("\(directory.lastPathComponent)/adapter.toml needs id and name")
        }
        info = AdapterInfo(
            id: id, name: name,
            category: AdapterCategory(rawValue: t["category"]?.string ?? "app") ?? .app,
            tier: AdapterTier(rawValue: t["tier"]?.string ?? "generated") ?? .generated,
            summary: t["summary"]?.string ?? "",
            platforms: t["platforms"]?.stringArray ?? ["macos", "linux"],
            manualSteps: t["manual"]?.string,
            experimental: t["experimental"]?.bool ?? false,
            styles: Self.styles((t["style"]?.array ?? []).compactMap(\.table)),
            optional: t["optional"]?.bool ?? false
        )
        raw = t
        dir = directory
    }

    /// `[[style]]` entries, the default first.
    static func styles(_ list: [[String: TOMLValue]]) -> [AdapterStyle] {
        var out: [AdapterStyle] = []
        for s in list {
            guard let id = s["id"]?.string, !out.contains(where: { $0.id == id }) else { continue }
            let style = AdapterStyle(id: id, summary: s["summary"]?.string ?? "")
            if s["default"]?.bool == true { out.insert(style, at: 0) } else { out.append(style) }
        }
        return out
    }

    func tables(_ key: String) -> [[String: TOMLValue]] {
        (raw[key]?.array ?? []).compactMap(\.table)
    }

    public func detect(_ ctx: PlanContext) -> Detection {
        let d = raw["detect"]
        for app in d?["apps"]?.stringArray ?? [] {
            if let u = ctx.system.appInstalled(app) { return .installed(u.path) }
        }
        for bin in d?["binaries"]?.stringArray ?? [] {
            if let u = ctx.system.which(bin) { return .installed(u.path) }
        }
        for p in (d?["paths"]?.stringArray ?? []) + (raw["base_dirs"]?.stringArray ?? []) {
            let u = ctx.paths.expand(p)
            if FileManager.default.fileExists(atPath: u.path) { return .installed(ctx.paths.tildify(u)) }
        }
        return .absent
    }

    /// Picks the first existing candidate path, else the first one.
    func pick(_ candidates: [String], _ ctx: PlanContext) -> (URL, exists: Bool)? {
        let urls = candidates.map { ctx.paths.expand($0) }
        if let e = urls.first(where: { FileManager.default.fileExists(atPath: $0.path) }) { return (e, true) }
        return urls.first.map { ($0, false) }
    }

    func candidates(_ t: [String: TOMLValue], _ single: String, _ plural: String) -> [String] {
        if let a = t[plural]?.stringArray { return a }
        if let s = t[single]?.string { return [s] }
        return []
    }

    public func hooks(_ ctx: PlanContext) -> [Hook] {
        // Hook lines use only paths, never theme colours, so any palette renders them.
        let r = TemplateRenderer(palette: Palette(values: [:]), context: [
            "paths.current": ctx.paths.current.path,
            "paths.home": ctx.paths.home.path,
            "paths.current_tilde": ctx.paths.tildify(ctx.paths.current),
        ])
        var out: [Hook] = []
        for h in tables("hook") {
            let create = h["create"]?.bool ?? false
            if (h["unless"]?.stringArray ?? []).contains(where: {
                FileManager.default.fileExists(atPath: ctx.paths.expand($0).path)
            }) { continue }
            guard let (file, exists) = pick(candidates(h, "file", "files"), ctx), exists || create else { continue }
            let conflict = h["conflict"]?.string.flatMap { try? NSRegularExpression(pattern: $0, options: [.anchorsMatchLines]) }
            out.append(Hook(
                file: file,
                body: (h["lines"]?.stringArray ?? []).map { r.render($0) },
                comment: h["comment"]?.string ?? "#",
                commentEnd: h["comment_end"]?.string ?? "",
                position: HookPosition(h["position"]?.string),
                create: create,
                conflict: conflict
            ))
        }
        return out
    }

    /// `base_dirs`: the app's config folder, which differs by platform/version.
    /// The first that exists is `{{ paths.base }}`.
    func baseDir(_ ctx: PlanContext) -> String? {
        guard let dirs = raw["base_dirs"]?.stringArray else { return nil }
        let urls = dirs.map { ctx.paths.expand($0) }
        return (urls.first { FileManager.default.isDirectory($0) } ?? urls.first)?.path
    }

    public func plan(_ theme: Theme, _ ctx: PlanContext) throws -> AdapterPlan {
        var p = AdapterPlan()
        var r = renderer(for: theme, ctx)
        if let b = baseDir(ctx) { r.context["paths.base"] = b }
        let style = ctx.config.style(for: info)
        if let style {
            r.context["style"] = style
            r.context["style.\(style)"] = "true"
        }

        for f in tables("file") {
            guard let output = f["output"]?.string else { continue }
            if let only = f["style"]?.string, only != style { continue }
            if let ov = f["override"]?.string, theme.files.contains(ov),
               let text = try? String(contentsOf: theme.directory.appendingPathComponent(ov), encoding: .utf8) {
                let deny = (f["override_deny"]?.stringArray ?? []).compactMap {
                    try? NSRegularExpression(pattern: $0, options: [.anchorsMatchLines])
                }
                let (clean, dropped) = sanitize(text, deny)
                p.files.append(GeneratedFile(path: output, text: clean))
                p.notes.append("using the theme's own \(ov)" + (dropped > 0 ? " (\(dropped) unsafe line(s) dropped)" : ""))
                continue
            }
            guard let tpl = f["template"]?.string else { continue }
            p.files.append(GeneratedFile(path: output, text: r.render(try ctx.templates.load(tpl, adapter: info.id, adapterDir: dir))))
        }

        // A hook that only edits an existing file (create = false) silently does nothing when
        // that file is missing, so say so: otherwise the app looks themed but never loads it.
        if let h = tables("hook").first, hooks(ctx).isEmpty,
           let (file, _) = pick(candidates(h, "file", "files"), ctx) {
            let broken = (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil
            p.notes.append("\(ctx.paths.tildify(file)) \(broken ? "is a broken symlink" : "doesn't exist"), so nothing loads the theme yet; once it's there, `utheme doctor --fix` adds the hook")
        }

        for l in tables("link") {
            guard let path = l["path"]?.string, let target = l["target"]?.string else { continue }
            p.changes.append(.link(at: ctx.paths.expand(r.render(path)), target: r.render(target)))
        }
        for c in tables("copy") {
            guard let path = c["path"]?.string, let source = c["source"]?.string else { continue }
            p.changes.append(.copy(source: r.render(source), to: ctx.paths.expand(r.render(path))))
        }
        for k in tables("key") {
            guard let key = k["key"]?.string, let value = k["value"]?.string,
                  let (file, exists) = pick(candidates(k, "file", "files").map { r.render($0) }, ctx) else { continue }
            let create = k["create"]?.bool ?? false
            guard exists || create else {
                p.notes.append("\(ctx.paths.tildify(file)) doesn't exist; skipped \(key)")
                continue
            }
            let format = KeyFormat(rawValue: k["format"]?.string ?? "toml") ?? .toml
            p.changes.append(.setKey(file: file, format: format, key: key, rawValue: r.render(value), createFile: create))
        }
        for d in tables("defaults") {
            guard let domain = d["domain"]?.string, let key = d["key"]?.string else { continue }
            let v: DefaultsValue
            if let s = d["string"]?.string { v = .string(r.render(s)) }
            else if let i = d["int"]?.int { v = .int(i) }
            else if let b = d["bool"]?.bool { v = .bool(b) }
            else if let f = d["float"]?.double { v = .float(f) }
            else { continue }
            p.changes.append(.defaults(domain: domain, key: key, value: v))
        }
        for rl in tables("reload") {
            switch rl["kind"]?.string {
            case "signal":
                if let proc = rl["process"]?.string {
                    p.reloads.append(.signal(process: proc, signal: rl["signal"]?.string ?? "USR1"))
                }
            case "command":
                if let argv = rl["argv"]?.stringArray, !argv.isEmpty {
                    p.reloads.append(.command(argv: argv.map { r.render($0) }, ifRunning: rl["if_running"]?.string))
                }
            case "applescript":
                if let s = rl["script"]?.string {
                    p.reloads.append(.appleScript(script: r.render(s), ifRunning: rl["if_running"]?.string))
                }
            default: break
            }
        }
        if let m = info.manualSteps { p.notes.append(r.render(m)) }
        return p
    }

    /// Every `[[file]]` template (all styles), plus the strings of `[[key]]`, `[[defaults]]`
    /// and `[[reload]]` entries, which are rendered against the theme too.
    public func colorSources(_ templates: TemplateStore) -> [String: String] {
        var out: [String: String] = [:]
        for f in tables("file") {
            guard let tpl = f["template"]?.string,
                  let text = try? templates.load(tpl, adapter: info.id, adapterDir: dir) else { continue }
            out[tpl] = text
        }
        var inline: [String] = []
        for k in tables("key") { inline += [k["value"]?.string].compactMap { $0 } }
        for d in tables("defaults") { inline += [d["string"]?.string].compactMap { $0 } }
        for r in tables("reload") { inline += (r["argv"]?.stringArray ?? []) + [r["script"]?.string].compactMap { $0 } }
        if inline.contains(where: { $0.contains("{{") }) { out["adapter.toml"] = inline.joined(separator: "\n") }
        return out
    }

    func sanitize(_ text: String, _ deny: [NSRegularExpression]) -> (String, Int) {
        guard !deny.isEmpty else { return (text, 0) }
        var dropped = 0
        let lines = splitLines(text).filter { line in
            let range = NSRange(line.startIndex..., in: line)
            if deny.contains(where: { $0.firstMatch(in: line, range: range) != nil }) {
                dropped += 1
                return false
            }
            return true
        }
        return (lines.joined(separator: "\n"), dropped)
    }

    /// Every adapter.toml under a folder (each in its own subfolder).
    public static func loadAll(from dir: URL) -> (adapters: [ManifestAdapter], problems: [String]) {
        var out: [ManifestAdapter] = []
        var problems: [String] = []
        let fm = FileManager.default
        for name in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() where !name.hasPrefix("_") && !name.hasPrefix(".") {
            let sub = dir.appendingPathComponent(name)
            guard fm.fileExists(atPath: sub.appendingPathComponent("adapter.toml").path) else { continue }
            do { out.append(try ManifestAdapter(directory: sub)) } catch { problems.append("\(name): \(error)") }
        }
        return (out, problems)
    }
}
