import Foundation
import UThemeKit
#if canImport(AppKit)
import AppKit
#endif
#if canImport(ImageIO)
import ImageIO
import CoreGraphics
#endif

let version = "0.1.0"

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

// MARK: - argument helpers

struct Args {
    var positional: [String] = []
    var flags: [String: String] = [:]
    var bools: Set<String> = []

    init(_ raw: [String], valued: Set<String>) {
        var i = 0
        while i < raw.count {
            let a = raw[i]
            if a == "--" { positional += raw[(i + 1)...]; break }
            if a.hasPrefix("--") {
                let name = String(a.dropFirst(2))
                if let eq = name.firstIndex(of: "=") {
                    flags[String(name[..<eq])] = String(name[name.index(after: eq)...])
                } else if valued.contains(name), i + 1 < raw.count {
                    flags[name] = raw[i + 1]
                    i += 1
                } else {
                    bools.insert(name)
                }
            } else if a.hasPrefix("-") && a.count == 2 {
                let map = ["y": "yes", "n": "dry-run", "h": "help", "j": "json"]
                bools.insert(map[String(a.dropFirst())] ?? String(a.dropFirst()))
            } else {
                positional.append(a)
            }
            i += 1
        }
    }

    func flag(_ n: String) -> String? { flags[n] }
    func has(_ n: String) -> Bool { bools.contains(n) }
}

let isTTY = isatty(STDOUT_FILENO) != 0
let useColor = isTTY && ProcessInfo.processInfo.environment["NO_COLOR"] == nil

func paint(_ s: String, _ code: String) -> String { useColor ? "\u{1b}[\(code)m\(s)\u{1b}[0m" : s }
func bold(_ s: String) -> String { paint(s, "1") }
func dim(_ s: String) -> String { paint(s, "2") }
func swatch(_ c: RGB, width: Int = 2) -> String {
    useColor ? "\u{1b}[48;2;\(c.r);\(c.g);\(c.b)m\(String(repeating: " ", count: width))\u{1b}[0m" : ""
}

func statusMark(_ s: ResultStatus) -> String {
    switch s {
    case .ok: return paint("✓", "32")
    case .warning: return paint("!", "33")
    case .failed: return paint("✗", "31")
    case .skipped: return dim("–")
    case .manual: return paint("✎", "36")
    }
}

func confirm(_ question: String, assumeYes: Bool) -> Bool {
    if assumeYes { return true }
    guard isatty(STDIN_FILENO) != 0 else {
        FileHandle.standardError.write(Data("\(question) (not a terminal; pass --yes)\n".utf8))
        return false
    }
    print("\(question) [y/N] ", terminator: "")
    let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
    return answer == "y" || answer == "yes"
}

func printJSON(_ obj: Any) {
    if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
        print(String(decoding: d, as: UTF8.self))
    }
}

func printReport(_ r: ApplyReport) {
    if r.dryRun {
        print(bold("Dry run: \(r.theme.name)") + dim("  (nothing was changed)"))
        for p in r.preview {
            print("\n" + bold(p.adapter))
            for (path, diff) in p.files {
                print("  file current/\(path)")
                if diff != "(unchanged)" { print(diff.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n")) }
                else { print(dim("    (unchanged)")) }
            }
            for c in p.changes { print("  • \(c)") }
            for rl in p.reloads { print("  ↻ \(rl)") }
            for n in p.notes { print(dim("  note: \(n)")) }
        }
        for res in r.results where res.status != .ok { print("\(statusMark(res.status)) \(res.name): \(res.message ?? "")") }
        return
    }
    let p = r.theme.palette
    print("\(swatch(p.background))\(swatch(p.accent))\(swatch(p.foreground)) " + bold(r.theme.name))
    if r.results.isEmpty {
        print(dim("  no integrations enabled yet: run `utheme setup`"))
    }
    for res in r.results {
        var line = "  \(statusMark(res.status)) \(res.name)"
        if let m = res.message { line += dim(" — \(m)") }
        print(line)
        for n in res.notes { print(dim("      \(n)")) }
    }
}

// MARK: - commands

let usage = """
utheme \(version): one theme, everywhere on your Mac.

USAGE
  utheme list [--all] [--dark|--light] [--json]
                                          installed themes (--all: every theme, marked)
  utheme set <theme> [--only a,b] [-n]    switch theme, installing it (-n: dry run, show the plan)
  utheme current [--json]                 the current theme
  utheme next | prev                      cycle installed themes (favourites, if 2 or more)
  utheme random                           a random installed theme (never the current one)
  utheme undo                             back to the previous theme
  utheme trial [--revert]                 the theme being tried (Try, or a Studio draft), if
                                          any; --revert goes back to the theme from before
  utheme pick                             choose a theme in the terminal (j/k, / search,
                                          tab all/dark/light, ⏎ apply, q quit)
  utheme open [store|studio]              open the menu bar app's picker (or the Store, the Studio)
  utheme studio [<theme>]                 open the Theme Studio on a new theme or that one
                                          (built-ins save as a copy)
  utheme wallpaper [list] [--theme T] [--json]
                                          a theme's wallpapers (current theme by default)
  utheme wallpaper add <file>... [--theme T]
                                          link pictures to a theme (hard link or copy; the
                                          original stays put) and use the last one
  utheme wallpaper generate [glow|diagonal|horizon] [--theme T]
                                          save a gradient from the theme's colours
  utheme wallpaper set <name|n> [--theme T]
                                          choose one (by file name or list number)
  utheme wallpaper remove <name|n> [--theme T]
                                          unlink one you added
  utheme wallpaper next | prev            cycle the current theme's wallpapers
  utheme auto                             pick the light or dark theme for the current appearance
  utheme show <theme>                     palette and a preview

  utheme setup                            choose integrations interactively
  utheme adapters [--json]                integrations and their state
  utheme enable <id>... [-y]              turn on (shows the exact edits first)
  utheme disable <id>...                  turn off and put files back as they were
  utheme style <id> [<style>]             an integration's colour styles, or choose one
                                          (e.g. claude-code: palette | exact)
  utheme doctor [--fix]                   check everything; --fix repairs it
  utheme clients [--json]                 running apps that follow utheme live (macOS)

  utheme new --accent '#89b4fa' [--secondary C] [--tertiary C] [--mode dark|light]
             [--intensity 0.35] [--name N] [--from-image PATH] [--apply | --studio]
                                          (--studio: open it unsaved in the Studio)
  utheme new --from-wallpaper [--mode dark|light] [--apply]
                                          a theme from the desktop picture (the app can
                                          follow it: Settings → Appearance)
  utheme store [<search>] [--dark|--light|--installed] [--collection C]
               [--sort name|collection|recent] [--json]
                                          every theme utheme has, with installed marks
                                          (search looks at names, authors, collections, tags)
  utheme store --collections [--json]     the libraries themes come from, with counts
  utheme store --open [<theme>]           open the Store window (on that theme's page)
  utheme add <theme>...                   install themes (show them in the picker)
  utheme remove <theme>...                hide built-in themes again (nothing is deleted)
  utheme code <theme>                     print its share code, to paste anywhere
  utheme import <code|file|folder|git-url> [--id ID]
                                          share codes start with ut1-
  utheme export <theme> --format slack|ghostty|base16
  utheme theme-dir add|remove <path>      extra folders of themes (e.g. ~/.config/omarchy/themes)
  utheme favorite <theme> [--remove]

  utheme uninstall [--all]                undo every integration and remove utheme's files
                                          (every file utheme edits is backed up first:
                                          ~/.local/state/utheme/backups)
  utheme version

Integrations stay off until you enable them; nothing outside ~/.config/utheme and
~/.local/share/utheme is touched before that. UTHEME_HOME=<dir> runs against a scratch home
and leaves the real desktop (wallpaper, light/dark, accent, running apps) alone.
"""

func run() throws -> Int32 {
    var argv = Array(CommandLine.arguments.dropFirst())
    guard let cmd = argv.first else { print(usage); return 0 }
    argv.removeFirst()
    let a = Args(argv, valued: ["only", "accent", "secondary", "tertiary", "mode", "intensity", "name",
                                "from-image", "id", "format", "collection", "sort", "theme"])
    if a.has("help") { print(usage); return 0 }
    let engine = Engine()
    if engine.isScratch, !["help", "--help", "-h", "version", "--version"].contains(cmd) {
        // On stderr, so --json output stays clean.
        FileHandle.standardError.write(Data((dim(
            "scratch home \(engine.paths.home.path): the wallpaper, light/dark, accent and other macOS settings, "
            + "and app reloads are simulated; the real desktop is left alone") + "\n").utf8))
    }

    switch cmd {
    case "help", "--help", "-h":
        print(usage)

    case "version", "--version":
        print("utheme \(version)")

    case "list", "ls":
        try listThemes(engine, a, all: a.has("all"))

    case "store":
        if a.has("open") {
            let q = a.positional.joined(separator: " ")
            try openStore(q.isEmpty ? .open : .theme(try resolveTheme(engine, q).id), engine: engine)
        } else if a.has("collections") {
            try listCollections(engine, a)
        } else {
            try listStore(engine, a)
            if !a.has("json") { print(dim("Install with `utheme add <theme>`; try one first with `utheme show <theme>`; browse with `utheme store --open`.")) }
        }

    case "add", "install":
        guard !a.positional.isEmpty else { throw CLIError("usage: utheme add <theme>...") }
        let themes = try a.positional.map { try resolveTheme(engine, $0) }
        let fresh = themes.filter { !engine.isInstalled($0) }
        try engine.addThemes(themes.map(\.id))
        for t in themes {
            print("\(statusMark(.ok)) \(t.name)" + dim(fresh.contains(t) ? " installed" : " was already installed"))
        }

    case "remove":
        guard !a.positional.isEmpty else { throw CLIError("usage: utheme remove <theme>...") }
        let themes = try a.positional.map { try resolveTheme(engine, $0) }
        try engine.removeThemes(themes.map(\.id))
        for t in themes { print("\(statusMark(.ok)) \(t.name)" + dim(" removed from the picker; `utheme add \(t.id)` brings it back")) }

    case "code", "share":
        let t = try resolveTheme(engine, a.positional.joined(separator: " "))
        print(ShareCode.encode(t))

    case "trial":
        guard let t = engine.pendingTrial else { print("no theme on trial"); return 0 }
        if a.has("revert") {
            if let r = try engine.revertTrial() { printReport(r) }
        } else {
            print("trying \(t.draftID == nil ? t.name : "Studio draft “\(t.name)”")" + dim(" since \(t.startedAt.formatted(date: .omitted, time: .standard)); `utheme trial --revert` goes back to \(t.previous ?? "?")"))
        }

    case "current":
        // A Studio draft on trial isn't in the library.
        if engine.currentTheme == nil, !a.has("json"), let t = engine.pendingTrial {
            print(t.name + dim(" (on trial; goes back to \(t.previous ?? "?"))"))
            return 0
        }
        guard let t = engine.currentTheme else { print("no theme applied yet"); return 1 }
        if a.has("json") {
            let st = engine.state
            printJSON(["id": t.id, "name": t.name, "mode": t.palette.mode, "generation": st.generation ?? "",
                       "results": st.results.map { ["id": $0.id, "status": $0.status.rawValue, "message": $0.message ?? ""] }])
        } else {
            print(t.name)
        }

    case "set", "apply", "use":
        guard let name = a.positional.first else { throw CLIError("usage: utheme set <theme>") }
        let only = a.flag("only").map { Set($0.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }) }
        let theme = try resolveTheme(engine, a.positional.joined(separator: " "))
        let r = try engine.apply(theme.id, only: only, dryRun: a.has("dry-run"))
        printReport(r)
        _ = name
        return r.failures.isEmpty ? 0 : 2

    case "next", "prev":
        guard let next = engine.cycleTarget(cmd == "next" ? 1 : -1) else {
            throw CLIError("no installed themes; see `utheme store`")
        }
        printReport(try engine.apply(next.id))

    case "wallpaper", "wallpapers", "wp":
        return try wallpaperCommand(engine, a)

    case "random":
        guard let t = engine.randomTarget() else { throw CLIError("no other installed theme to pick; see `utheme store`") }
        printReport(try engine.apply(t.id))

    case "undo":
        printReport(try engine.undo())

    case "pick", "ui", "tui":
        guard let t = try TerminalPicker(engine: engine).run() else { return 0 }
        let r = try engine.apply(t.id)
        printReport(r)
        return r.failures.isEmpty ? 0 : 2

    case "open":
        #if os(macOS)
        if a.positional.first == "store" {
            try openStore(.open, engine: engine)
            return 0
        }
        if a.positional.first == "studio" {
            try openStudio(.blank, engine: engine)
            return 0
        }
        // Launches the app with --picker; if it's running, the reopen event shows the picker.
        try openApp(["--picker"])
        #else
        throw CLIError("the picker app is macOS-only; try `utheme pick`")
        #endif

    case "studio":
        let q = a.positional.joined(separator: " ")
        let request: StudioRequest = q.isEmpty ? .blank : .theme(try resolveTheme(engine, q).id)
        try openStudio(request, engine: engine)

    case "auto":
        let dark: Bool
        if a.has("dark") { dark = true } else if a.has("light") { dark = false } else {
            dark = engine.platform.isDarkMode(engine.system)
        }
        guard let t = engine.autoTheme(dark: dark) else {
            throw CLIError("no \(dark ? "dark" : "light") theme to switch to; set one with `utheme set` first or add dark_theme/light_theme to config.toml")
        }
        if t.id == engine.state.current { print("already on \(t.name)"); return 0 }
        printReport(try engine.apply(t.id))

    case "show", "preview":
        let t = try resolveTheme(engine, a.positional.joined(separator: " "))
        showTheme(t)

    case "adapters", "integrations":
        let statuses = engine.statuses()
        if a.has("json") {
            printJSON(statuses.map { s -> [String: Any] in
                ["id": s.id, "name": s.info.name, "category": s.info.category.rawValue, "tier": s.info.tier.rawValue,
                 "enabled": s.enabled, "installed": s.installed, "experimental": s.info.experimental, "optional": s.info.optional,
                 "last": s.lastResult?.status.rawValue ?? "", "message": s.lastResult?.message ?? "",
                 "style": engine.config.style(for: s.info) ?? ""]
            })
            return 0
        }
        var lastCategory: AdapterCategory?
        for s in statuses {
            if s.info.category != lastCategory {
                print("\n" + bold(s.info.category.title))
                lastCategory = s.info.category
            }
            let state = s.enabled ? paint("on ", "32") : dim("off")
            let inst = s.installed ? "" : dim(" (not installed)")
            let exp = s.info.experimental ? paint(" experimental", "35") : s.info.optional ? paint(" optional", "36") : ""
            let last = s.lastResult.map { " " + statusMark($0.status) } ?? ""
            let style = engine.config.style(for: s.info).map { dim(" (style: \($0))") } ?? ""
            print("  \(state) \(s.id.padding(toLength: 18, withPad: " ", startingAt: 0)) \(s.info.name)\(style)\(inst)\(exp)\(last)")
            if let m = s.lastResult?.message, s.enabled { print(dim("        \(m)")) }
        }
        for p in engine.adapterProblems { print(paint("! ", "33") + p) }

    case "enable":
        guard !a.positional.isEmpty else { throw CLIError("usage: utheme enable <id>...") }
        for id in a.positional { try enableOne(engine, id, yes: a.has("yes")) }

    case "style":
        guard let id = a.positional.first, a.positional.count <= 2 else {
            throw CLIError("usage: utheme style <id> [<style>]")
        }
        guard let ad = engine.adapter(id) else { throw CLIError("no integration “\(id)”") }
        if a.positional.count == 2 {
            try engine.setStyle(id, a.positional[1])
            let applied = engine.config.isEnabled(id) ? "; applied" : "; used once it's enabled"
            print("\(statusMark(.ok)) \(ad.info.name): \(a.positional[1])\(applied)")
        } else if ad.info.styles.isEmpty {
            print(dim("\(ad.info.name) has a single colour style."))
        } else {
            let chosen = engine.config.style(for: ad.info)
            for s in ad.info.styles {
                let mark = s.id == chosen ? paint("● ", "32") : "  "
                print("\(mark)\(s.id.padding(toLength: 9, withPad: " ", startingAt: 0)) \(dim(s.summary))")
            }
        }

    case "disable":
        guard !a.positional.isEmpty else { throw CLIError("usage: utheme disable <id>...") }
        for id in a.positional {
            let notes = try engine.disable(id)
            print("\(statusMark(.ok)) \(id) disabled; its edits were undone")
            for n in notes { print(dim("    \(n)")) }
        }

    case "setup":
        try setup(engine, yes: a.has("yes"))

    case "clients":
        let gen = engine.state.generation
        let list = Clients.list(engine.paths, system: engine.system)
        if a.has("json") {
            let d = try JSONEncoder().encode(list)
            print(String(decoding: d, as: UTF8.self))
        } else if list.isEmpty {
            print(dim("No running apps are following utheme. Apps opt in with the client protocol (docs/CLIENT-PROTOCOL.md)."))
        } else {
            for c in list {
                let name = "\(c.app)\(c.version.map { " " + $0 } ?? "") (pid \(c.pid))"
                if c.isCurrent(gen) { print("\(statusMark(.ok)) \(name): showing \(engine.currentTheme?.name ?? "the current theme")") }
                else if let e = c.error { print("\(statusMark(.failed)) \(name): \(e)" + (c.generation.map { " (still on \($0))" } ?? "")) }
                else { print("\(statusMark(.warning)) \(name): still on \(c.generation ?? "its own theme")") }
            }
        }

    case "doctor":
        let items = engine.doctor()
        for i in items {
            let mark: String
            switch i.severity {
            case .ok: mark = statusMark(.ok)
            case .warning: mark = statusMark(.warning)
            case .error: mark = statusMark(.failed)
            }
            print("\(mark) \(i.adapter.map { "\($0): " } ?? "")\(i.message)")
        }
        if a.has("fix"), items.contains(where: { $0.fixable }) {
            print(bold("\nFixing…"))
            if let r = try engine.fix() { printReport(r) }
        } else if items.contains(where: { $0.fixable }) {
            print(dim("\nRun `utheme doctor --fix` to repair what can be repaired."))
        }
        return items.contains { $0.severity == .error } ? 1 : 0

    case "new", "create":
        if a.has("from-wallpaper") {
            #if canImport(AppKit)
            guard let screen = NSScreen.main ?? NSScreen.screens.first,
                  let url = DesktopPicture.known(NSWorkspace.shared.desktopImageURL(for: screen)) else {
                throw CLIError("no wallpaper to use: \(DesktopPicture.unknownMessage) (--from-image PATH)")
            }
            if WallpaperTheme.isUthemeImage(url, paths: engine.paths, library: engine.library) {
                print(dim("note: the desktop picture is a theme's background (utheme set it); using it anyway"))
            }
            let mode = a.flag("mode").flatMap(ThemeRecipe.Mode.init(rawValue:))
            try engine.makeWallpaperTheme(image: url, pixels: try loadPixels(url.path), mode: mode, force: true)
            print("\(statusMark(.ok)) made the wallpaper theme from \(engine.paths.tildify(url))")
            if let t = engine.library.theme(WallpaperTheme.themeID) { showTheme(t) }
            if a.has("apply") { printReport(try engine.apply(WallpaperTheme.themeID)) }
            return 0
            #else
            throw CLIError("--from-wallpaper needs macOS")
            #endif
        }
        if a.has("studio") {
            // A draft in the Studio's scratch folder, opened in the app; nothing goes into
            // the library until it's saved there.
            var recipe = a.flag("accent") == nil && a.flag("from-image") == nil
                ? ThemeRecipe(accent: RGB(oklch: OKLCH(L: 0.72, C: 0.14, h: 265)), name: a.flag("name") ?? "My Theme")
                : try makeRecipe(a)
            if let m = a.flag("mode").flatMap(ThemeRecipe.Mode.init(rawValue:)) { recipe.mode = m }
            var draft = ThemeDraft(recipe: recipe)
            if let img = a.flag("from-image") {
                draft.backgrounds = [URL(fileURLWithPath: NSString(string: img).expandingTildeInPath)]
            }
            try draft.writeScratch(paths: engine.paths)
            try openStudio(.draft(draft.id), engine: engine)
            return 0
        }
        let recipe = try makeRecipe(a)
        let id = try ThemeGenerator.save(recipe, paths: engine.paths)
        engine.reload()
        print("\(statusMark(.ok)) created \(recipe.name) (\(id)) in \(engine.paths.tildify(engine.paths.userThemesDir.appendingPathComponent(id)))")
        if let t = engine.library.theme(id) { showTheme(t) }
        if a.has("apply") { printReport(try engine.apply(id)) }

    case "import":
        guard let src = a.positional.first else { throw CLIError("usage: utheme import <code|file|folder|git-url>") }
        let r = try engine.importTheme(src, id: a.flag("id"))
        if r.existed {
            print("\(statusMark(.ok)) you already have \(r.theme.name) (\(r.theme.id)); it's installed")
        } else {
            print("\(statusMark(.ok)) imported \(r.theme.name) as \(r.theme.id)")
        }
        if !r.dropped.isEmpty { print(dim("  left out for safety: \(r.dropped.joined(separator: ", "))")) }
        if let old = r.replaced { print(dim("  your previous \(r.theme.id) was moved to \(engine.paths.tildify(old))")) }
        if !r.existed { showTheme(r.theme) }

    case "export":
        let t = try resolveTheme(engine, a.positional.joined(separator: " "))
        print(Exporter.export(t, format: a.flag("format") ?? "slack"))

    case "theme-dir":
        guard a.positional.count == 2 else { throw CLIError("usage: utheme theme-dir add|remove <path>") }
        let path = a.positional[1]
        try engine.updateConfig { c in
            if a.positional[0] == "add" { if !c.themeDirs.contains(path) { c.themeDirs.append(path) } }
            else { c.themeDirs.removeAll { $0 == path } }
        }
        print("theme folders: \(engine.config.themeDirs.isEmpty ? "(none)" : engine.config.themeDirs.joined(separator: ", "))")

    case "favorite", "fav":
        let t = try resolveTheme(engine, a.positional.joined(separator: " "))
        try engine.updateConfig { c in
            if a.has("remove") { c.favorites.removeAll { $0 == t.id } }
            else if !c.favorites.contains(t.id) { c.favorites.append(t.id) }
        }
        print("favourites: \(engine.config.favorites.joined(separator: ", "))")

    case "uninstall":
        guard confirm("Undo every integration and delete utheme's generated files?", assumeYes: a.has("yes")) else { return 1 }
        try engine.uninstall(removeConfig: a.has("all"))
        print("\(statusMark(.ok)) utheme removed its hooks, files and settings changes")

    default:
        throw CLIError("unknown command “\(cmd)”; see `utheme help`")
    }
    return 0
}

/// `list` (installed themes, or every theme with `all`) and `store`.
func listThemes(_ engine: Engine, _ a: Args, all: Bool) throws {
    var themes = all ? engine.catalog : engine.installedThemes
    if a.has("dark") { themes = themes.filter { !$0.isLight } }
    if a.has("light") { themes = themes.filter { $0.isLight } }
    if let q = a.positional.first { themes = engine.library.search(q).filter { themes.contains($0) } }
    let cur = engine.state.current
    let installed = Set(engine.installedThemes.map(\.id))
    if a.has("json") {
        printJSON(themes.map { ["id": $0.id, "name": $0.name, "mode": $0.palette.mode, "origin": $0.origin.rawValue,
                                "accent": $0.palette.accent.hex, "background": $0.palette.background.hex,
                                "current": $0.id == cur, "installed": installed.contains($0.id)] as [String: Any] })
        return
    }
    let fav = Set(engine.config.favorites)
    for t in themes {
        let p = t.palette
        let marker = t.id == cur ? paint("●", "32") : " "
        let star = fav.contains(t.id) ? "★" : " "
        let inst = all ? (installed.contains(t.id) ? paint("✓ ", "32") : dim("· ")) : ""
        let chips = p.swatches.map { swatch($0, width: 1) }.joined()
        print("\(marker)\(star) \(inst)\(swatch(p.background))\(chips) \(t.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(dim(t.id)) \(dim(p.mode))\(t.origin == .user ? dim(" · yours") : "")")
    }
    if all { print(dim("\n✓ installed (in the picker)   · not installed")) }
    for p in engine.library.problems { print(paint("! ", "33") + p) }
}

/// `store`: the catalog through the Store's index (same search, scopes and sorts as the window).
func listStore(_ engine: Engine, _ a: Args) throws {
    let index = StoreIndex(themes: engine.catalog)
    let installed = Set(engine.installedIDs)
    var scope = StoreScope.all
    if a.has("installed") { scope = .installed }
    if let c = a.flag("collection") {
        guard let match = index.collections.first(where: { $0.name.lowercased() == c.lowercased() }) else {
            throw CLIError("no collection “\(c)”; see `utheme store --collections`")
        }
        scope = .collection(match.name)
    }
    var sort = StoreSort.name
    if let s = a.flag("sort") {
        guard let v = StoreSort(rawValue: s.lowercased()) else { throw CLIError("--sort name|collection|recent") }
        sort = v
    }
    var themes = index.query(a.positional.joined(separator: " "), scope: scope, sort: sort, installed: installed)
    // --dark/--light narrow any listing, a collection or the installed set too.
    if a.has("dark") { themes = themes.filter { !$0.isLight } }
    if a.has("light") { themes = themes.filter { $0.isLight } }
    let cur = engine.state.current
    if a.has("json") {
        printJSON(themes.map { t -> [String: Any] in
            var d: [String: Any] = ["id": t.id, "name": t.name, "mode": t.palette.mode, "origin": t.origin.rawValue,
                                    "accent": t.palette.accent.hex, "background": t.palette.background.hex,
                                    "current": t.id == cur, "installed": t.origin == .user || installed.contains(t.id),
                                    "collection": StoreIndex.collection(of: t)]
            if let au = t.meta.author { d["author"] = au }
            if let added = t.meta.added { d["added"] = added }
            return d
        })
        return
    }
    let fav = Set(engine.config.favorites)
    for t in themes {
        let p = t.palette
        let marker = t.id == cur ? paint("●", "32") : " "
        let star = fav.contains(t.id) ? "★" : " "
        let inst = t.origin == .user || installed.contains(t.id) ? paint("✓ ", "32") : dim("· ")
        let chips = p.swatches.map { swatch($0, width: 1) }.joined()
        let by = t.meta.author.map { " · \($0)" } ?? ""
        print("\(marker)\(star) \(inst)\(swatch(p.background))\(chips) \(t.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(dim(t.id)) \(dim(p.mode + " · " + StoreIndex.collection(of: t) + by))")
    }
    if themes.isEmpty { print(dim("no theme matches")) }
    print(dim("\n✓ installed (in the picker)   · not installed"))
    for p in engine.library.problems { print(paint("! ", "33") + p) }
}

/// `store --collections`: the libraries in the catalog, with counts.
func listCollections(_ engine: Engine, _ a: Args) throws {
    let index = StoreIndex(themes: engine.catalog)
    if a.has("json") {
        printJSON(index.collections.map { ["name": $0.name, "themes": $0.count, "dark": $0.darkCount, "light": $0.count - $0.darkCount] as [String: Any] })
        return
    }
    for c in index.collections {
        print("\(c.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(c.count) \(dim("(\(c.darkCount) dark, \(c.count - c.darkCount) light)"))")
    }
}

let appBundleID = "com.andples.utheme"

/// Opens utheme.app with `args`. When the app is already running, `open` only sends it
/// a reopen event (which shows the picker) and drops the arguments.
func openApp(_ args: [String]) throws {
    #if os(macOS)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-b", appBundleID, "--args"] + args
    try p.run()
    p.waitUntilExit()
    if p.terminationStatus != 0 { throw CLIError("couldn't open utheme.app; is it installed? (scripts/build-app.sh --install)") }
    #else
    throw CLIError("the app is macOS-only")
    #endif
}

/// Asks the app to open the Studio: launch arguments when it isn't running (the same
/// path as `utheme open`), a distributed notification when it is.
func openStudio(_ request: StudioRequest, engine: Engine) throws {
    #if os(macOS)
    if engine.isScratch {
        FileHandle.standardError.write(Data((dim("note: the app reads its own home, not this scratch home") + "\n").utf8))
    }
    if !NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID).isEmpty {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(StudioRequest.notificationName), object: nil,
            userInfo: request.userInfo, deliverImmediately: true)
    } else {
        try openApp(request.arguments)
    }
    switch request {
    case .blank: print("opening a new theme in the Studio")
    case .theme(let id): print("opening \(id) in the Studio")
    case .draft(let id): print("opening the new draft in the Studio (\(id))")
    }
    #else
    throw CLIError("the Studio is part of the macOS app")
    #endif
}

/// Asks the app to open the Store window, like `openStudio`.
func openStore(_ request: StoreRequest, engine: Engine) throws {
    #if os(macOS)
    if engine.isScratch {
        FileHandle.standardError.write(Data((dim("note: the app reads its own home, not this scratch home") + "\n").utf8))
    }
    if !NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID).isEmpty {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(StoreRequest.notificationName), object: nil,
            userInfo: request.userInfo, deliverImmediately: true)
    } else {
        try openApp(request.arguments)
    }
    switch request {
    case .open: print("opening the Store")
    case .theme(let id): print("opening \(id) in the Store")
    }
    #else
    throw CLIError("the Store window is part of the macOS app; `utheme store` lists the themes here")
    #endif
}

/// `utheme wallpaper …` (docs/WALLPAPERS.md).
func wallpaperCommand(_ e: Engine, _ a: Args) throws -> Int32 {
    let sub = a.positional.first ?? "list"
    let rest = Array(a.positional.dropFirst())
    let themeID = try a.flag("theme").map { try resolveTheme(e, $0).id }
    func applied(_ entry: WallpaperEntry, _ t: String?) {
        let id = t ?? e.state.current
        let now = id == e.state.current && e.config.isEnabled(ThemeWallpapers.adapterID)
        print("\(statusMark(.ok)) \(entry.name)" + dim(now ? "  (set as the wallpaper)" : "  (chosen for \(id ?? "?"))"))
        for w in e.adapter(ThemeWallpapers.adapterID)?.warnings(e.planContext) ?? [] where now { print(paint("! ", "33") + w) }
    }
    switch sub {
    case "list", "ls":
        let (t, list, chosen) = try e.wallpapers(for: themeID)
        if a.has("json") {
            printJSON(["theme": t.id, "chosen": chosen?.id as Any,
                       "wallpapers": list.map { ["id": $0.id, "name": $0.name, "kind": $0.kind.rawValue,
                                                 "path": $0.url?.path as Any] }])
            return 0
        }
        print(bold(t.name) + dim("  \(list.count) wallpaper\(list.count == 1 ? "" : "s")"))
        if list.isEmpty { print(dim("  none: `utheme wallpaper add <file>` or `utheme wallpaper generate`")) }
        for (i, w) in list.enumerated() {
            let mark = w.id == chosen?.id ? paint("●", "32") : " "
            let kind = w.kind == .theme ? "theme's own" : w.kind == .linked ? "linked" : "from the palette"
            print("  \(mark) \(String(i + 1).padding(toLength: 3, withPad: " ", startingAt: 0))\(w.name)  \(dim(kind))")
        }
        if !e.config.isEnabled(ThemeWallpapers.adapterID) {
            print(dim("  the wallpaper integration is off: `utheme enable \(ThemeWallpapers.adapterID)`"))
        }
    case "add", "link":
        guard !rest.isEmpty else { throw CLIError("usage: utheme wallpaper add <file>... [--theme T]") }
        var last: WallpaperEntry?
        for p in rest {
            let url = URL(fileURLWithPath: (p as NSString).expandingTildeInPath).standardizedFileURL
            last = try e.linkWallpaper(url, to: themeID)
        }
        if let last { applied(last, themeID) }
    case "generate", "gen":
        let name = rest.first ?? "glow"
        guard let style = WallpaperGenerator.Style(rawValue: name) else {
            throw CLIError("styles: " + WallpaperGenerator.Style.allCases.map(\.rawValue).joined(separator: ", "))
        }
        applied(try e.generateWallpaper(style, for: themeID), themeID)
    case "set", "use":
        guard !rest.isEmpty else { throw CLIError("usage: utheme wallpaper set <name|number|none> [--theme T]") }
        if let entry = try e.setWallpaper(rest.joined(separator: " "), for: themeID) { applied(entry, themeID) }
        else { print("\(statusMark(.ok)) no wallpaper" + dim("  (switching to it leaves your desktop picture alone)")) }
    case "remove", "rm", "unlink":
        guard !rest.isEmpty else { throw CLIError("usage: utheme wallpaper remove <name|number> [--theme T]") }
        try e.unlinkWallpaper(rest.joined(separator: " "), from: themeID)
        print("\(statusMark(.ok)) removed \(rest.joined(separator: " "))" + dim("  (your original file is untouched)"))
    case "next", "prev":
        guard themeID == nil else { throw CLIError("next/prev cycle the current theme's wallpapers; use `set` for another theme") }
        guard let w = try e.nextWallpaper(sub == "next" ? 1 : -1) else {
            throw CLIError("this theme has no wallpapers; add one with `utheme wallpaper add <file>`")
        }
        applied(w, nil)
    default:
        throw CLIError("usage: utheme wallpaper [list|add <file>|generate [style]|set <name>|remove <name>|next|prev] [--theme T]")
    }
    return 0
}

func resolveTheme(_ e: Engine, _ q: String) throws -> Theme {
    guard !q.isEmpty else { throw CLIError("which theme? see `utheme list`") }
    if let t = e.library.theme(q) { return t }
    let hits = e.library.search(q)
    if hits.count == 1 { return hits[0] }
    if hits.isEmpty { throw CLIError("no theme matches “\(q)”; see `utheme list`") }
    throw CLIError("“\(q)” matches several themes: " + hits.prefix(8).map(\.id).joined(separator: ", "))
}

func showTheme(_ t: Theme) {
    let p = t.palette
    print(bold(t.name) + dim("  \(t.id) · \(p.mode) · \(t.origin.rawValue)"))
    let rows: [[String]] = [
        ["background", "dark_background", "lighter_background", "selection", "muted"],
        ["foreground", "light_foreground", "bright_foreground", "accent"],
        ["red", "orange", "yellow", "green", "cyan", "blue", "magenta", "brown"],
        ["bright_red", "bright_yellow", "bright_green", "bright_cyan", "bright_blue", "bright_magenta"],
    ]
    for row in rows {
        print(row.map { "\(swatch(p.rgb($0), width: 3)) \(dim($0)) \(p[$0] ?? "")" }.joined(separator: "  "))
    }
    if useColor {
        let bg = p.background, fg = p.foreground
        func on(_ s: String, _ c: RGB) -> String { "\u{1b}[38;2;\(c.r);\(c.g);\(c.b)m\(s)" }
        let line1 = on("  ~/project ", p.rgb("blue")) + on("main ", p.rgb("magenta")) + on("❯ ", p.rgb("green")) + on("make test", fg)
        let line2 = on("  ✓ 42 passed  ", p.rgb("green")) + on("! 1 warning  ", p.rgb("yellow")) + on("✗ 0 failed", p.rgb("red"))
        let line3 = on("  let ", p.rgb("magenta")) + on("theme", fg) + on(" = ", p.rgb("cyan")) + on("\"\(t.name)\"", p.rgb("green")) + on("  // accent", p.rgb("muted"))
        for l in [line1, line2, line3] {
            print("\u{1b}[48;2;\(bg.r);\(bg.g);\(bg.b)m\(l)\u{1b}[K\u{1b}[0m")
        }
    }
    let warnings = ThemeCheck.warnings(t.palette)
    for w in warnings { print(paint("! ", "33") + w) }
}

func enableOne(_ engine: Engine, _ id: String, yes: Bool) throws {
    let preview = try engine.previewEnable(id)
    print(bold("\(preview.adapter.name)") + dim(" (\(id), \(preview.adapter.tier.rawValue))"))
    print(dim("  \(preview.adapter.summary)"))
    for e in preview.edits {
        print("  edit \(e.file):")
        print(e.diff.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
    }
    for c in preview.changes { print("  • on each switch: \(c)") }
    for c in preview.conflicts { print(paint("  ! ", "33") + c.replacingOccurrences(of: "\n", with: "\n      ")) }
    if let m = preview.manual { print(paint("  ✎ ", "36") + m) }
    guard confirm("Enable \(preview.adapter.name)?", assumeYes: yes) else { print("  skipped"); return }
    let conflicts = try engine.enable(id)
    if conflicts.isEmpty {
        print("  \(statusMark(.ok)) enabled")
    } else {
        // Something was refused (e.g. a read-only config); say so instead of a plain tick.
        print("  \(statusMark(.warning)) enabled, but not everything could be hooked:")
        for c in conflicts { print(paint("  ! ", "33") + c.replacingOccurrences(of: "\n", with: "\n      ")) }
    }
}

func setup(_ engine: Engine, yes: Bool) throws {
    let statuses = engine.statuses().filter { $0.installed }
    print(bold("utheme can theme \(statuses.count) things on this machine.\n"))
    for s in statuses {
        if s.enabled { print("  \(statusMark(.ok)) \(s.info.name) (already on)"); continue }
        if (s.info.experimental || s.info.optional) && yes { continue }
        try enableOne(engine, s.id, yes: yes)
        print("")
    }
    if engine.state.current == nil {
        let suggestion = engine.library.theme("tokyo-night") ?? engine.library.themes.first
        if let t = suggestion, confirm("Apply \(t.name) now?", assumeYes: yes) { printReport(try engine.apply(t.id)) }
    }
}

func makeRecipe(_ a: Args) throws -> ThemeRecipe {
    let name = a.flag("name") ?? "My Theme"
    if let img = a.flag("from-image") {
        let pixels = try loadPixels(img)
        var r = ThemeGenerator.recipe(fromDominant: ThemeGenerator.dominantColors(pixels: pixels), name: name)
        if let m = a.flag("mode").flatMap(ThemeRecipe.Mode.init(rawValue:)) { r.mode = m }
        if let i = a.flag("intensity").flatMap(Double.init) { r.intensity = i }
        return r
    }
    guard let acc = a.flag("accent").flatMap(RGB.init(hex:)) else { throw CLIError("--accent '#rrggbb' is required (or --from-image)") }
    return ThemeRecipe(accent: acc, secondary: a.flag("secondary").flatMap(RGB.init(hex:)),
                       tertiary: a.flag("tertiary").flatMap(RGB.init(hex:)),
                       mode: a.flag("mode").flatMap(ThemeRecipe.Mode.init(rawValue:)) ?? .dark,
                       intensity: a.flag("intensity").flatMap(Double.init) ?? 0.35, name: name)
}

func loadPixels(_ path: String) throws -> [RGB] {
    #if canImport(ImageIO)
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary)
    else { throw CLIError("cannot read image \(path)") }
    let w = image.width, h = image.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CLIError("cannot decode image") }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return stride(from: 0, to: data.count, by: 4).map { RGB(data[$0], data[$0 + 1], data[$0 + 2]) }
    #else
    throw CLIError("--from-image needs macOS")
    #endif
}

do {
    exit(try run())
} catch {
    FileHandle.standardError.write(Data("utheme: \(error)\n".utf8))
    exit(1)
}
