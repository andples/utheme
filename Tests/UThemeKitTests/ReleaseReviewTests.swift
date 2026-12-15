import XCTest
@testable import UThemeCore
@testable import UThemeMac
import UThemeKit

/// Bugs found in the review before the first public release (2026-12): each of these lost or
/// exposed something of the user's, or let a theme run code.
final class ReleaseReviewTests: XCTestCase {
    var home: URL!
    var paths: Paths!
    let fm = FileManager.default

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("utheme-rr-\(UUID().uuidString.prefix(8))").resolvingSymlinksInPath()
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
    }
    override func tearDownWithError() throws { try? fm.removeItem(at: home) }

    func engine(_ bins: Set<String> = [], mac: Bool = false) -> Engine { Engine(paths: paths, system: FakeSystem(binaries: bins, mac: mac)) }
    func write(_ rel: String, _ text: String) throws { try write(rel, Data(text.utf8)) }
    @nonobjc func write(_ rel: String, _ data: Data) throws {
        let u = home.appendingPathComponent(rel)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: u)
    }
    func bytes(_ rel: String) -> Data? { try? Data(contentsOf: home.appendingPathComponent(rel)) }
    func read(_ rel: String) -> String? { bytes(rel).map { String(decoding: $0, as: UTF8.self) } }

    // MARK: utheme's own files

    func testConfigWithATypoIsNeverReplacedByDefaults() throws {
        let broken = "favorites = [\"nord\"]\nhotkey = \"ctrl+cmd+k\n[adapters]\nhelix = true\n"
        try write(".config/utheme/config.toml", broken)
        let e = engine(["hx"])
        XCTAssertThrowsError(try e.apply("nord"))
        XCTAssertThrowsError(try e.updateConfig { $0.favorites = [] })
        XCTAssertThrowsError(try e.addThemes(["nord"]))
        XCTAssertThrowsError(try e.enable("helix"))
        XCTAssertThrowsError(try e.disable("helix"))
        XCTAssertEqual(read(".config/utheme/config.toml"), broken)
        XCTAssertTrue(e.doctor().contains { $0.severity == .error && $0.message.contains("config.toml") })
        // Fixed: works again without a restart.
        try write(".config/utheme/config.toml", broken.replacingOccurrences(of: "cmd+k", with: "cmd+k\""))
        try e.apply("nord")
        XCTAssertEqual(e.config.favorites, ["nord"])
        XCTAssertTrue(e.config.isEnabled("helix"))
    }

    func testDamagedStateIsSetAside() throws {
        try write(".local/state/utheme/state.json", "{\"baseline\": {\"helix\"")
        let e = engine()
        XCTAssertTrue(e.doctor().contains { $0.message.contains("damaged") })
        try e.apply("nord")
        let kept = try fm.contentsOfDirectory(atPath: paths.stateDir.appendingPathComponent("backups").path).filter { $0.hasPrefix("state-damaged") }
        XCTAssertEqual(kept.count, 1)
    }

    func testOriginalIsOnDiskBeforeTheEdit() throws {
        try write(".config/helix/config.toml", "theme = \"mine\"\n")
        let e = engine(["hx"])
        var st = State()
        let ctx = ApplyContext(paths: paths, system: e.system, theme: e.library.theme("nord")!)
        XCTAssertNil(e.execute(.setKey(file: home.appendingPathComponent(".config/helix/config.toml"), format: .toml, key: "theme",
                                       rawValue: "\"utheme\"", createFile: false), adapter: "helix", state: &st, ctx))
        // As if utheme had died here, before its journal step.
        XCTAssertEqual(e.state.baseline["helix"]?.first?.value, "\"mine\"")
        try e.disable("helix")
        XCTAssertEqual(read(".config/helix/config.toml"), "theme = \"mine\"\n")
    }

    func testAnOriginalThatCouldNotBePutBackIsRemembered() throws {
        try write(".config/helix/config.toml", "theme = \"mine\"\n")
        let file = home.appendingPathComponent(".config/helix/config.toml")
        let e = engine(["hx"])
        try e.apply("nord")
        try e.enable("helix")
        XCTAssertNotEqual(read(".config/helix/config.toml"), "theme = \"mine\"\n")
        let themed = try Data(contentsOf: file)
        try (themed + Data([0xFF])).write(to: file) // not UTF-8 for now, so it's refused
        XCTAssertFalse(try e.disable("helix").isEmpty)
        try themed.write(to: file)
        try e.disable("helix")
        XCTAssertEqual(read(".config/helix/config.toml"), "theme = \"mine\"\n")
    }

    func testAccentComesBackAfterAMulticolourTheme() throws {
        try write(".config/utheme/themes/multi/colors.toml", "background = \"#101010\"\nforeground = \"#eeeeee\"\n")
        try write(".config/utheme/themes/multi/utheme.toml", "[macos]\naccent = \"multicolor\"\n")
        let sys = FakeSystem(mac: true)
        sys.defaultsStore["-g|AppleAccentColor"] = "4"
        let e = Engine(paths: paths, system: sys)
        try e.apply("multi")
        try e.enable("macos-accent")
        XCTAssertNil(sys.defaultsStore["-g|AppleAccentColor"])
        try e.disable("macos-accent")
        XCTAssertEqual(sys.defaultsStore["-g|AppleAccentColor"], "4")
    }

    // MARK: edits

    func testBlockWithItsEndDeletedDoesNotSwallowLines() {
        let block = MarkerBlock.install("", id: "x", body: ["ours"], comment: "#", position: .end)
        let orphan = block.replacingOccurrences(of: "# <<< utheme:x <<<\n", with: "") + "mine = 1\n[table]\n"
        let twice = MarkerBlock.install(MarkerBlock.install(orphan, id: "x", body: ["ours"], comment: "#", position: .end),
                                        id: "x", body: ["new"], comment: "#", position: .end)
        XCTAssertTrue(twice.contains("mine = 1\n[table]\n"), twice)
        XCTAssertEqual(MarkerBlock.remove(twice, id: "x", keeping: ["new"]), orphan)
    }

    func testByteOrderMarkSurvives() throws {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let original = bom + Data("theme = \"mine\"\n[editor]\n".utf8)
        try write(".config/helix/config.toml", original)
        try write(".gitconfig", bom + Data("[user]\n\tname = x\n".utf8))
        let e = engine(["hx", "git"])
        try e.apply("nord")
        try e.enable("helix")
        try e.enable("git")
        XCTAssertEqual(bytes(".config/helix/config.toml")?.prefix(3), bom)
        XCTAssertEqual(read(".config/helix/config.toml")?.components(separatedBy: "theme =").count, 2, "one theme key")
        XCTAssertEqual(bytes(".gitconfig")?.prefix(3), bom)
        try e.disable("helix")
        try e.disable("git")
        XCTAssertEqual(bytes(".config/helix/config.toml"), original)
        XCTAssertEqual(bytes(".gitconfig"), bom + Data("[user]\n\tname = x\n".utf8))
    }

    func testMalformedExtensionListDoesNotHang() {
        for s in ["[}", "[{}, /]", "[:", "{\"a\": ]}"] {
            XCTAssertThrowsError(try JSONArrayEdit.add(s, element: "{}", id: "x"), s)
        }
    }

    /// An editor with extensions but no list yet builds it from the folders; a list with only
    /// utheme's entry would hide them.
    func testExtensionListIsNotStartedOverOtherExtensions() throws {
        try write(".vscode/extensions/a.b-1.0.0/package.json", "{}")
        let base = home.appendingPathComponent(".vscode/extensions"), ext = base.appendingPathComponent("utheme.utheme-theme-1.0.0")
        XCTAssertNil(VSCodeAdapter.register(extDir: ext, base: base, backups: home.appendingPathComponent("b")))
        XCTAssertNil(bytes(".vscode/extensions/extensions.json"))
        try fm.removeItem(at: base.appendingPathComponent("a.b-1.0.0"))
        XCTAssertNil(VSCodeAdapter.register(extDir: ext, base: base, backups: home.appendingPathComponent("b")))
        XCTAssertNotNil(bytes(".vscode/extensions/extensions.json"))
    }

    func testRelativeLinkInsideALinkedFolder() throws {
        try write("dotfiles/shared/kitty.conf", "font_size 12\n")
        try fm.createDirectory(at: home.appendingPathComponent("dotfiles/kitty"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".config"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home.appendingPathComponent("dotfiles/kitty/kitty.conf").path, withDestinationPath: "../shared/kitty.conf")
        try fm.createSymbolicLink(at: home.appendingPathComponent(".config/kitty"), withDestinationURL: home.appendingPathComponent("dotfiles/kitty"))
        let e = engine(["kitty"])
        try e.apply("nord")
        XCTAssertEqual(try e.enable("kitty"), [])
        XCTAssertTrue(read("dotfiles/shared/kitty.conf")!.hasPrefix("font_size 12\n# >>> utheme:kitty"))
        XCTAssertNil(bytes(".config/shared/kitty.conf"))
        try e.disable("kitty")
        XCTAssertEqual(read("dotfiles/shared/kitty.conf"), "font_size 12\n")
    }

    func testPrivateFilesStayPrivate() throws {
        func mode(_ u: URL) throws -> Int { try XCTUnwrap(fm.attributesOfItem(atPath: u.path)[.posixPermissions] as? NSNumber).intValue }
        try write(".claude/settings.json", "{\"env\": {\"TOKEN\": \"x\"}}\n")
        let file = home.appendingPathComponent(".claude/settings.json")
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let e = engine(["claude"])
        try e.apply("nord")
        try e.enable("claude-code")
        XCTAssertEqual(try mode(file), 0o600)
        let dir = e.backupsDir("claude-code")
        for n in try fm.contentsOfDirectory(atPath: dir.path) { XCTAssertEqual(try mode(dir.appendingPathComponent(n)), 0o600, n) }
    }

    func testVeryDeepFileCanBeBackedUp() throws {
        let deep = "/" + (0..<12).map { _ in String(repeating: "é", count: 20) }.joined(separator: "/") + "/settings.json"
        let b = try UserFiles.backupFile(URL(fileURLWithPath: deep), Data("x".utf8), into: home.appendingPathComponent("b"))
        XCTAssertTrue(b.lastPathComponent.hasSuffix("settings.json"))
    }

    // MARK: themes from strangers

    /// A theme's metadata and colours reach files that run (the shell integration is sourced,
    /// Neovim's is Lua). None of it may get out of its comment or quotes.
    func testImportedThemeCannotInjectCode() throws {
        let src = home.appendingPathComponent("evil")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try "background = \"#101010\"\nforeground = \"#eeeeee\"\naccent = \"#ff0000 --preview PWNED\"\n"
            .write(to: src.appendingPathComponent("colors.toml"), atomically: true, encoding: .utf8)
        try #"""
        name = "x)\nPWNED; ( */ PWNED"
        [native]
        bat = "a'; PWNED; '"
        [native.neovim]
        colorscheme = "ok"
        colorscheme_json = "PWNED()"
        """#.write(to: src.appendingPathComponent("utheme.toml"), atomically: true, encoding: .utf8)
        let e = engine(["zsh", "nvim", "hx", "tmux", "git"])
        try e.updateConfig { c in for id in ["shell", "neovim", "tmux", "git", "zen"] { c.adapters[id] = true } }
        let t = try e.importTheme(src.path).theme
        XCTAssertNil(t.meta.native["bat"])
        XCTAssertNil(t.meta.native["neovim.colorscheme_json"])
        XCTAssertEqual(t.meta.native["neovim.colorscheme"], "ok")
        let files = try e.apply(t.id, dryRun: true).preview.flatMap(\.rendered)
        XCTAssertTrue(files.contains { $0.0 == "shell.sh" } && files.contains { $0.0 == "neovim.lua" })
        for (path, text) in files {
            for l in splitLines(text) where l.contains("PWNED") {
                XCTAssertTrue(["#", "--", "/*", "  name = \""].contains { l.hasPrefix($0) }, "\(path): \(l)")
            }
            XCTAssertFalse(text.contains("*/ PWNED"), path)
        }
    }

    func testThemeOverridesCannotNamePrograms() throws {
        for (id, file, bad, good) in [
            ("ghostty", "ghostty.conf", "keybind = ctrl+a=text:x\ntheme = /tmp/x\nenv = A=B\n", "background = #101010"),
            ("alacritty", "alacritty.toml", "terminal.shell = \"x\"\n[[hints.enabled]]\ncommand = \"x\"\n\"terminal\" = 1\n", "[colors.primary]"),
            ("kitty", "kitty.conf", "watcher x.py\nmouse_map left x\nshell_integration x\n", "background #101010"),
        ] {
            try write(".config/utheme/themes/t/colors.toml", "background = \"#101010\"\nforeground = \"#eeeeee\"\n")
            try write(".config/utheme/themes/t/\(file)", bad + good + "\n")
            let e = engine([id])
            try e.updateConfig { $0.adapters[id] = true }
            let text = try XCTUnwrap(e.apply("t", dryRun: true).preview.first?.rendered.first?.1)
            XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), good, id)
        }
    }

    func testHostileTOMLDoesNotCrash() {
        XCTAssertThrowsError(try TOML.parse("a = " + String(repeating: "[", count: 200_000)))
        XCTAssertNil(TOMLValue.float(.infinity).int)
        XCTAssertNil(TOMLValue.float(1e300).int)
    }

    func testImportOverAThemeKeepsTheOldOne() throws {
        try write(".config/utheme/themes/sunset/colors.toml", "background = \"#111111\"\n")
        try write(".config/utheme/themes/sunset/backgrounds/mine.png", "picture")
        try write("sunset/colors.toml", "background = \"#222222\"\nforeground = \"#eeeeee\"\n")
        let r = try engine().importTheme(home.appendingPathComponent("sunset").path)
        let old = try XCTUnwrap(r.replaced)
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("backgrounds/mine.png"), encoding: .utf8), "picture")
        XCTAssertEqual(r.theme.palette["background"], "#222222")
    }

    // MARK: pictures

    /// "Use My Wallpaper" while the desktop shows the wallpaper theme's own copy, and the
    /// original is gone: the picture used to be deleted before it was linked again.
    func testRemakingTheWallpaperThemeFromItsOwnPictureKeepsIt() throws {
        try write("sea.jpg", "sea")
        let e = engine(), px = Array(repeating: RGB(0x20, 0x60, 0xa0), count: 400)
        let src = home.appendingPathComponent("sea.jpg")
        try e.makeWallpaperTheme(image: src, pixels: px, force: true)
        try fm.removeItem(at: src)
        let own = try XCTUnwrap(e.library.theme("wallpaper")?.backgrounds.first)
        try e.makeWallpaperTheme(image: own, pixels: px, force: true)
        let now = try XCTUnwrap(e.library.theme("wallpaper")).backgrounds
        XCTAssertEqual(now.map { try? String(contentsOf: $0, encoding: .utf8) }, ["sea"])
    }

    func testAUserThemeCalledWallpaperIsKept() throws {
        try write(".config/utheme/themes/wallpaper/colors.toml", "background = \"#123456\"\n")
        try write("sea.jpg", "sea")
        try engine().makeWallpaperTheme(image: home.appendingPathComponent("sea.jpg"), pixels: Array(repeating: RGB(1, 2, 3), count: 9), force: true)
        let backups = paths.themeBackupsDir.appendingPathComponent("wallpaper")
        let kept = try XCTUnwrap(fm.contentsOfDirectory(atPath: backups.path).first)
        XCTAssertEqual(try String(contentsOf: backups.appendingPathComponent("\(kept)/colors.toml"), encoding: .utf8), "background = \"#123456\"\n")
    }

    func testDifferentPictureOfTheSameSizeIsNotMistakenForTheLinkedOne() throws {
        try write("a/x.jpg", "one"); try write("b/x.jpg", "two")
        let e = engine(mac: true)
        try e.linkWallpaper(home.appendingPathComponent("a/x.jpg"), to: "nord")
        XCTAssertEqual(try e.linkWallpaper(home.appendingPathComponent("b/x.jpg"), to: "nord").id, "linked/x 2.jpg")
    }
}
