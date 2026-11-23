import XCTest
@testable import UThemeCore
import UThemeKit

/// The Studio's engine side (docs/STUDIO.md): drafts, checks, regenerate, dry runs, used-by.
final class StudioTests: XCTestCase {
    var home: URL!
    var paths: Paths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-studio-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func builtin(_ id: String) throws -> Theme {
        try Theme.load(from: XCTUnwrap(Resources.themesDir).appendingPathComponent(id), origin: .builtin)
    }

    /// Every file under `dir`, relative path → bytes.
    func tree(_ dir: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        let fm = FileManager.default
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else { return out }
        let base = dir.resolvingSymlinksInPath().path
        for case let u as URL in e where !fm.isDirectory(u) {
            let rel = String(u.resolvingSymlinksInPath().path.dropFirst(base.count + 1))
            out[rel] = try? Data(contentsOf: u)
        }
        return out
    }

    // MARK: round trip (the golden test)

    func testEveryBundledThemeRoundTripsByteIdentical() throws {
        let dir = try XCTUnwrap(Resources.themesDir)
        let ids = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }.sorted()
        XCTAssertGreaterThan(ids.count, 20)
        for id in ids {
            let theme = try builtin(id)
            let draft = try ThemeDraft(theme: theme)
            let original = try String(contentsOf: theme.directory.appendingPathComponent("colors.toml"), encoding: .utf8)
            XCTAssertEqual(draft.colorsToml, original, id)
            let out = home.appendingPathComponent("out/\(id)")
            try draft.write(to: out)
            XCTAssertEqual(tree(out), tree(theme.directory), id)
            // And the palette is exactly what Omarchy's rules resolve from the file.
            XCTAssertEqual(draft.palette, theme.palette, id)
            XCTAssertEqual(try Theme.load(from: out, origin: .user).palette, theme.palette, id)
        }
    }

    func testPaletteIsAlwaysResolveOfTheWrittenFile() {
        var d = ThemeDraft(colors: [("background", "#101010"), ("foreground", "#e0e0e0"), ("red", "#cc3333")])
        d.set("orange", "#dd8800")
        XCTAssertEqual(d.palette.values, Palette.resolve(colorsToml: d.colorsToml).values)
        d.lightModeFile = true
        XCTAssertEqual(d.palette.values, Palette.resolve(colorsToml: d.colorsToml, lightModeFile: true).values)
        XCTAssertEqual(d.palette.mode, "light")
    }

    // MARK: editing raw values

    func testSetKeepsOmarchyOrderAndNilDerives() {
        var d = ThemeDraft()
        d.set("color4", "#0000ff")
        d.set("bright_red", "#ff8888")
        d.set("hyprland_active_border", "rgba(26a269ee) rgba(2ec27eee) 45deg")
        d.set("red", "#ff0000")
        d.set("background", "#000000")
        d.set("mode", "dark")
        XCTAssertEqual(d.colors.map(\.key), ["mode", "background", "hyprland_active_border", "red", "bright_red", "color4"])
        XCTAssertEqual(d.colorsToml, """
            mode = "dark"

            background = "#000000"

            hyprland_active_border = "rgba(26a269ee) rgba(2ec27eee) 45deg"

            red = "#ff0000"

            bright_red = "#ff8888"

            color4 = "#0000ff"

            """)
        XCTAssertFalse(d.isDerived("bright_red"))
        d["bright_red"] = nil
        XCTAssertTrue(d.isDerived("bright_red"))
        XCTAssertFalse(d.colorsToml.contains("bright_red"))
        // Derived again the Omarchy way: red mixed 20% toward white.
        XCTAssertEqual(d.palette["bright_red"], Palette.omarchyMix("#ff0000", "#ffffff", 0.2))

        // Values Omarchy would skip are refused, so the file never loses a line on load.
        XCTAssertFalse(d.set("red", "#ff0000\"; rm"))
        XCTAssertFalse(d.set("bad key", "#ffffff"))
        XCTAssertEqual(d["red"], "#ff0000")
    }

    func testDependents() throws {
        let d = ThemeDraft(colors: [("background", "#101010"), ("foreground", "#e0e0e0"), ("red", "#cc3333")])
        let deps = d.dependents(of: "red")
        XCTAssertTrue(deps.isSuperset(of: ["color1", "bright_red", "color9"]), "\(deps)")
        XCTAssertFalse(deps.contains("green"))
        // A key set explicitly cuts the chain.
        var e = d
        e.set("bright_red", "#ff0000")
        XCTAssertFalse(e.dependents(of: "red").contains("bright_red"))
    }

    // MARK: metadata

    func testMetaEditsChangeOnlyTheirLines() throws {
        let theme = try builtin("tokyo-night")
        let original = try String(contentsOf: theme.directory.appendingPathComponent("utheme.toml"), encoding: .utf8)
        var d = try ThemeDraft(theme: theme)
        XCTAssertEqual(d.uthemeToml, original)

        d.meta.name = "Harbour Night"
        let renamed = try XCTUnwrap(d.uthemeToml)
        let a = splitLines(original), b = splitLines(renamed)
        XCTAssertEqual(a.count, b.count)
        XCTAssertEqual(zip(a, b).filter { $0 != $1 }.map(\.1), ["name = \"Harbour Night\""])

        d.meta.appearance = "dark"
        d.meta.tags = ["blue", "mine"]
        let text = try XCTUnwrap(d.uthemeToml)
        XCTAssertTrue(text.contains("# The apps' own names"), "comments survive")
        let parsed = Theme.parseMeta(try TOML.parse(text))
        XCTAssertEqual(parsed.name, "Harbour Night")
        XCTAssertEqual(parsed.appearance, "dark")
        XCTAssertEqual(parsed.tags, ["blue", "mine"])
        XCTAssertEqual(parsed.native["neovim.colorscheme"], "tokyonight-night")
        XCTAssertEqual(parsed.license, theme.meta.license)

        // Native names (vscode.json's included) round-trip when edited.
        d.meta.native["helix"] = "tokyonight_moon"
        let nativeText = try XCTUnwrap(d.uthemeToml)
        XCTAssertTrue(nativeText.contains("vscode.json.\n[native]\n"), "the table stays under its comment:\n\(nativeText)")
        let n = Theme.parseMeta(try TOML.parse(nativeText))
        XCTAssertEqual(n.native["helix"], "tokyonight_moon")
        XCTAssertEqual(n.native["neovim.plugin"], "folke/tokyonight.nvim")
    }

    func testRecipeDraftMatchesTheMaker() throws {
        let r = ThemeRecipe(accent: RGB(hex: "#7aa2f7")!, mode: .dark, name: "Ocean Night")
        let d = ThemeDraft(recipe: r)
        XCTAssertEqual(d.palette.values, ThemeGenerator.palette(r).values)
        XCTAssertEqual(d.name, "Ocean Night")
        XCTAssertEqual(d.uthemeToml, ThemeGenerator.files(r, id: "ocean-night").meta)
    }

    // MARK: checks

    func testIssuesFollowWarningsAndFixesClearThem() {
        var d = ThemeDraft(colors: [("mode", "dark"), ("background", "#202020"), ("foreground", "#555555"),
                                    ("red", "#3a2020"), ("green", "#33ff33"), ("blue", "#202a40"), ("yellow", "#eeee55"),
                                    ("magenta", "#dd77dd"), ("cyan", "#55dddd")])
        let issues = d.issues
        XCTAssertFalse(ThemeCheck.warnings(d.palette).isEmpty)
        XCTAssertEqual(Set(issues.flatMap(\.keys)), ["foreground", "red", "blue"])
        for i in issues {
            let fix = try? XCTUnwrap(i.fix, i.message)
            XCTAssertEqual(fix.map { Array($0.values.keys) }, i.keys)
            // The fix moves lightness only: hue stays close.
            if let fix, let key = i.keys.first, let old = d.palette.color(key), let new = RGB(hex: fix.values[key]!) {
                XCTAssertLessThan(hueDistance(old.oklch.h, new.oklch.h), 15, key)
            }
        }
        for i in issues { if let f = i.fix { d.apply(f) } }
        XCTAssertEqual(d.issues, [])
        XCTAssertEqual(ThemeCheck.warnings(d.palette), [])

        var m = ThemeDraft(colors: [("mode", "dark"), ("background", "#fafafa"), ("foreground", "#111111")])
        let mode = m.issues.first { $0.kind == .modeMismatch }
        XCTAssertEqual(mode?.fix?.values, ["mode": "light"])
        m.apply(mode!.fix!)
        XCTAssertEqual(m.issues.filter { $0.kind == .modeMismatch }, [])

        let broken = ThemeCheck.issues(Palette.resolve(raw: ["background": "nope"]))
        XCTAssertEqual(broken.map(\.kind), [.missingBase])
    }

    func testBundledThemesHaveIssuesExactlyWhenTheyHaveWarnings() throws {
        let dir = try XCTUnwrap(Resources.themesDir)
        for id in try FileManager.default.contentsOfDirectory(atPath: dir.path) where !id.hasPrefix(".") {
            let p = try builtin(id).palette
            XCTAssertEqual(ThemeCheck.issues(p).isEmpty, ThemeCheck.warnings(p).isEmpty, id)
        }
    }

    // MARK: regenerate

    func testRegenerateOnlyTouchesUnlockedKeys() throws {
        var d = try ThemeDraft(theme: builtin("hackerman"))
        let bg = d["background"], accent = d["accent"]
        d.locked = ["background", "accent", "brown"]
        let r = ThemeRecipe(accent: RGB(hex: "#e06c75")!, mode: .dark)
        let g = ThemeGenerator.regenerate(d, recipe: r)
        XCTAssertEqual(g["background"], bg)
        XCTAssertEqual(g["accent"], accent)
        XCTAssertEqual(g["brown"], d["brown"], "locked")
        let made = Dictionary(ThemeGenerator.colors(r), uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(g["red"], made["red"])
        XCTAssertEqual(g["foreground"], made["foreground"])
        XCTAssertEqual(g["hyprland_active_border"], d["hyprland_active_border"], "theme-specific keys stay")
        XCTAssertEqual(g.meta, d.meta)

        d.locked = []
        let all = ThemeGenerator.regenerate(d, recipe: r)
        XCTAssertEqual(all["brown"], made["brown"], "the generator writes every auto key (AutoKeys)")
        XCTAssertEqual(ThemeDraft.ordered(all.colors.filter { $0.key != "hyprland_active_border" }),
                       ThemeDraft.ordered(made.map { ThemeDraft.Entry($0.key, $0.value) }))
    }

    // MARK: saving

    func testBuiltinSavesAsACopyAndLeavesTheOriginal() throws {
        let theme = try builtin("nord")
        let before = tree(theme.directory)
        var d = try ThemeDraft(theme: theme)
        d.set("accent", "#ff00ff")
        XCTAssertFalse(d.savesInPlace(paths: paths))
        let saved = try d.save(paths: paths)
        XCTAssertTrue(saved.isCopy)
        XCTAssertEqual(saved.id, "nord-mine")
        XCTAssertNil(saved.backup)
        XCTAssertEqual(tree(theme.directory), before)

        let lib = ThemeLibrary.load(paths: paths, config: Config())
        let copy = try XCTUnwrap(lib.theme("nord-mine"))
        XCTAssertEqual(copy.origin, .user)
        XCTAssertEqual(copy.name, "Nord (mine)")
        XCTAssertEqual(copy.meta.family, theme.meta.family)
        XCTAssertEqual(copy.palette["accent"], "#ff00ff")
        XCTAssertEqual(lib.theme("nord")?.palette, theme.palette)
        // Saving the same built-in again doesn't overwrite the first copy.
        XCTAssertEqual(try d.save(paths: paths).id, "nord-mine-2")
    }

    func testUserThemeSavesInPlaceWithABackup() throws {
        let id = try ThemeGenerator.save(ThemeRecipe(accent: RGB(hex: "#7aa2f7")!, name: "Ocean"), paths: paths)
        let dir = paths.userThemesDir.appendingPathComponent(id)
        try Data("palette = 0=#000000\n".utf8).write(to: dir.appendingPathComponent("ghostty.conf"))
        let before = tree(dir)
        let lib = ThemeLibrary.load(paths: paths, config: Config())
        var d = try ThemeDraft(theme: XCTUnwrap(lib.theme(id)))
        XCTAssertTrue(d.savesInPlace(paths: paths))
        d.set("red", "#ff0000")
        let saved = try d.save(paths: paths)
        XCTAssertEqual(saved.id, id)
        XCTAssertFalse(saved.isCopy)
        let backup = try XCTUnwrap(saved.backup)
        XCTAssertEqual(tree(backup), before)
        XCTAssertTrue(backup.path.hasPrefix(paths.themeBackupsDir.path))
        let after = try Theme.load(from: dir, origin: .user)
        XCTAssertEqual(after.palette["red"], "#ff0000")
        XCTAssertTrue(after.files.contains("ghostty.conf"), "override files are kept")
        XCTAssertEqual(after.name, "Ocean")
        // The maker's [maker] table and comments survive.
        XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent("utheme.toml"), encoding: .utf8).contains("[maker]"))
    }

    func testBackgroundsAndOtherFilesAreCarried() throws {
        let src = home.appendingPathComponent("src/pic")
        try FileManager.default.createDirectory(at: src.appendingPathComponent("backgrounds"), withIntermediateDirectories: true)
        try Data("background = \"#000000\"\n".utf8).write(to: src.appendingPathComponent("colors.toml"))
        try Data([1, 2, 3]).write(to: src.appendingPathComponent("backgrounds/a.png"))
        try Data([0xff, 0x00]).write(to: src.appendingPathComponent("preview.png"))
        try Data().write(to: src.appendingPathComponent("light.mode"))
        var d = try ThemeDraft(directory: src)
        XCTAssertTrue(d.lightModeFile)
        XCTAssertEqual(d.backgrounds.map(\.lastPathComponent), ["a.png"])
        d.lightModeFile = false
        let out = home.appendingPathComponent("out/pic")
        try d.write(to: out)
        XCTAssertEqual(tree(out).keys.sorted(), ["backgrounds/a.png", "colors.toml", "preview.png"])
        XCTAssertEqual(tree(out)["backgrounds/a.png"], Data([1, 2, 3]))
        // Writing over a folder from its own contents works (backgrounds are read first).
        let again = try ThemeDraft(directory: out)
        try again.write(to: out)
        XCTAssertEqual(tree(out)["backgrounds/a.png"], Data([1, 2, 3]))
    }

    // MARK: scratch folders

    func testScratchRoundTripAndTheLibraryNeverListsDrafts() throws {
        var d = try ThemeDraft(theme: builtin("gruvbox"))
        d.set("accent", "#123456")
        d.locked = ["accent"]
        d.meta.name = "Gruvbox Warm"
        let dir = try d.writeScratch(paths: paths)
        XCTAssertEqual(dir, paths.studioDraftDir(d.id))
        XCTAssertTrue(dir.path.hasPrefix(paths.stateDir.path))

        let back = try ThemeDraft.loadScratch(dir)
        XCTAssertEqual(back.id, d.id)
        XCTAssertEqual(back.themeID, "gruvbox")
        XCTAssertEqual(back.origin, .builtin)
        XCTAssertEqual(back.colors, d.colors)
        XCTAssertEqual(back.locked, ["accent"])
        XCTAssertEqual(back.meta.name, "Gruvbox Warm")
        XCTAssertEqual(back.uthemeToml, d.uthemeToml)
        XCTAssertEqual(ThemeDraft.autosaved(paths: paths).map(\.id), [d.id])

        // Not in the library, even when a theme_dirs entry points at the studio folder.
        var config = Config()
        config.themeDirs = [paths.studioDir.path]
        let lib = ThemeLibrary.load(paths: paths, config: config)
        XCTAssertNil(lib.theme(d.id))
        XCTAssertFalse(lib.themes.contains { $0.directory.path.hasPrefix(paths.studioDir.path) })

        // Saving cleans the scratch folder up.
        try back.save(paths: paths)
        XCTAssertFalse(FileManager.default.entryExists(dir))
        XCTAssertEqual(ThemeDraft.autosaved(paths: paths).count, 0)
    }

    // MARK: dry run

    func testPlanDraftRendersWithoutApplyingAnything() throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".config/ghostty"), withIntermediateDirectories: true)
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["ghostty"]))
        try e.updateConfig { $0.adapters = ["ghostty": true] }
        var d = try ThemeDraft(theme: builtin("nord"))
        d.set("background", "#0a0b0c")

        let r = try e.plan(draft: d)
        XCTAssertTrue(r.dryRun)
        XCTAssertEqual(r.theme.id, "nord-mine")
        let ghostty = try XCTUnwrap(r.preview.first { $0.adapter == "ghostty" })
        let conf = try XCTUnwrap(ghostty.rendered.first { $0.0 == "ghostty.conf" }?.1)
        XCTAssertTrue(conf.contains("background = #0a0b0c"))
        XCTAssertEqual(r.preview.map(\.adapter), ["ghostty"], "only enabled adapters by default")

        let every = try e.plan(draft: d, everyAdapter: true)
        XCTAssertTrue(every.preview.contains { $0.adapter == "kitty" })

        // Nothing applied, no state, the library unchanged.
        XCTAssertFalse(FileManager.default.entryExists(paths.dataDir))
        XCTAssertFalse(FileManager.default.entryExists(paths.stateFile))
        XCTAssertFalse(FileManager.default.entryExists(paths.userThemesDir))
        e.reload()
        XCTAssertNil(e.library.theme(d.id))
        XCTAssertNil(e.library.theme("nord-mine"))
    }

    // MARK: used by

    func testTemplateKeyScan() {
        let t = """
            bg = {{ background }} {{ background_strip }} {{ red_rgb }}
            {{ mix accent foreground 35% }} {{ ansi blue }}
            {{#if theme.is_light}}{{ bright_foreground_strip }}{{else}}{{ hyprland_active_border }}{{/if}}
            {{#if !selection_foreground}}x{{/if}} {{ paths.current }} {{ native.vscode.theme }} {{ style }}
            """
        XCTAssertEqual(TemplateKeys.scan(t), ["background", "red", "accent", "foreground", "blue",
                                              "bright_foreground", "hyprland_active_border", "selection_foreground"])
    }

    func testUsedByFollowsTemplatesAndDerivations() throws {
        let e = Engine(paths: paths, system: FakeSystem())
        try e.updateConfig { $0.adapters = ["kitty": true] }
        let keys = e.templateKeys()
        XCTAssertEqual(keys["ghostty"]?["ghostty.conf.tpl"]?.contains("background"), true)
        XCTAssertNotNil(keys["vscode"]?["vscode-theme.json.tpl"], "Swift adapters with templates count too")

        let bg = e.usedBy("background")
        XCTAssertTrue(bg.contains { $0.adapter == "ghostty" })
        XCTAssertEqual(bg.first?.adapter, "kitty", "enabled first")

        // bright_red is derived from red here, so anything reading bright_red uses red.
        let d = ThemeDraft(colors: [("background", "#101010"), ("foreground", "#e0e0e0"), ("red", "#cc3333")])
        let ghostty = try XCTUnwrap(e.usedBy("red", in: d).first { $0.adapter == "ghostty" })
        XCTAssertTrue(ghostty.keys.contains("red"))
        XCTAssertTrue(ghostty.keys.contains("bright_red"))
        XCTAssertEqual(ghostty.templates, ["ghostty.conf.tpl"])
    }
}
