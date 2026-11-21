import XCTest
@testable import UThemeCore
import UThemeKit

/// The theme store and share codes (docs/STORE.md): the installed set, install/remove,
/// install on use, next/prev limits, share codes and importing them.
final class StoreTests: XCTestCase {
    var home: URL!
    var paths: Paths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-store-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func write(_ rel: String, _ text: String) throws {
        let u = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    func read(_ rel: String) -> String? {
        try? String(contentsOf: home.appendingPathComponent(rel), encoding: .utf8)
    }

    func engine() -> Engine { Engine(paths: paths, system: FakeSystem()) }

    /// Every file under the scratch home and its contents (the lock file aside: taking the
    /// lock creates it empty).
    func files() -> [String: Data] {
        var out: [String: Data] = [:]
        let fm = FileManager.default
        let e = fm.enumerator(atPath: home.path)
        while let rel = e?.nextObject() as? String {
            let u = home.appendingPathComponent(rel)
            guard !fm.isDirectory(u), rel != ".local/state/utheme/lock" else { continue }
            out[rel] = (try? Data(contentsOf: u)) ?? Data()
        }
        return out
    }

    func changed(_ before: [String: Data], _ after: [String: Data]) -> Set<String> {
        Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
    }

    func makeUserTheme(_ id: String, name: String) throws {
        try write(".config/utheme/themes/\(id)/colors.toml", "background = \"#101010\"\nforeground = \"#e0e0e0\"\naccent = \"#ff8800\"\n")
        try write(".config/utheme/themes/\(id)/utheme.toml", "name = \"\(name)\"\n")
    }

    // MARK: - catalog

    /// Every bundled theme credits who made it (CREDITS.md, NOTICE) and pairs sensibly.
    func testEveryBuiltinHasAuthorLicenseAndSource() throws {
        let lib = engine().library
        let builtins = lib.themes.filter { $0.origin == .builtin }
        XCTAssertGreaterThan(builtins.count, 300)
        for t in builtins {
            XCTAssertFalse((t.meta.author ?? "").trimmingCharacters(in: .whitespaces).isEmpty, "\(t.id): author")
            XCTAssertFalse((t.meta.license ?? "").trimmingCharacters(in: .whitespaces).isEmpty, "\(t.id): license")
            XCTAssertTrue((t.meta.source ?? "").hasPrefix("https://"), "\(t.id): source")
            XCTAssertTrue(ShareCode.isSafeName(t.name), "\(t.id): name \(t.name)")
            if let v = t.meta.variantOf {
                let partner = try XCTUnwrap(lib.theme(v), "\(t.id): variant_of \(v)")
                XCTAssertNotEqual(partner.isLight, t.isLight, "\(t.id) and \(v) have the same mode")
            }
            if t.meta.family != nil, let p = lib.partner(of: t) {
                XCTAssertNotEqual(p.isLight, t.isLight, t.id)
            }
        }
        // Collections the Store groups by; missing means Omarchy.
        let collections = Set(builtins.compactMap(\.meta.collection))
        XCTAssertTrue(collections.isSuperset(of: ["Base16", "Base24", "Catppuccin", "Tokyo Night"]), "\(collections)")
        XCTAssertEqual(builtins.filter { $0.meta.collection == nil }.count, 22, "the Omarchy themes")
    }

    // MARK: - installed set

    func testStarterSetIsEightBuiltinsTwoLight() throws {
        let e = engine()
        let starters = try ThemeLibrary.starterThemes.map { try XCTUnwrap(e.library.theme($0), $0) }
        XCTAssertEqual(starters.count, 8)
        XCTAssertTrue(starters.allSatisfy { $0.origin == .builtin })
        XCTAssertEqual(starters.filter(\.isLight).count, 2)
        // A fresh install: the picker shows exactly the starters, the store everything.
        XCTAssertNil(e.config.installed)
        XCTAssertEqual(Set(e.installedThemes.map(\.id)), Set(ThemeLibrary.starterThemes))
        XCTAssertEqual(e.catalog.count, e.library.themes.count)
        XCTAssertGreaterThan(e.catalog.count, 8)
        XCTAssertFalse(e.isInstalled(try XCTUnwrap(e.library.theme("lumon"))))
        // Sorted like the library.
        XCTAssertEqual(e.installedThemes.map(\.id), e.library.themes.map(\.id).filter { ThemeLibrary.starterThemes.contains($0) })
    }

    func testConfigInstalledParsesAndSerializes() throws {
        var c = Config()
        XCTAssertFalse(c.serialized().contains("installed"), "a missing key stays missing")
        XCTAssertNil(Config.parse(try TOML.parse(c.serialized())).installed)
        c.installed = []
        XCTAssertEqual(Config.parse(try TOML.parse(c.serialized())).installed, [])
        c.installed = ["nord", "lumon"]
        XCTAssertTrue(c.serialized().contains("installed = [\"nord\", \"lumon\"]"))
        XCTAssertEqual(Config.parse(try TOML.parse(c.serialized())).installed, ["nord", "lumon"])
    }

    func testMissingKeyKeepsEveryThemeInUseAndIsWrittenOnFirstSave() throws {
        // A config from before the store, and a current theme outside the starters.
        try write(".config/utheme/config.toml", """
        favorites = ["lumon", "nord"]
        dark_theme = "miasma"
        light_theme = "white"
        """)
        var st = State()
        st.current = "retro-82"
        try st.save(paths)

        let e = engine()
        XCTAssertNil(e.config.installed)
        let expected = ThemeLibrary.starterThemes + ["retro-82", "miasma", "white", "lumon"]
        XCTAssertEqual(e.installedIDs, expected)
        for id in ["retro-82", "miasma", "white", "lumon"] { XCTAssertTrue(e.isInstalled(e.library.theme(id)!), id) }
        XCTAssertFalse(e.isInstalled(e.library.theme("hackerman")!))

        // Any save writes the derived set out, so it no longer moves with the current theme.
        try e.updateConfig { $0.hotkey = "" }
        XCTAssertEqual(e.config.installed, expected)
        XCTAssertEqual(try Config.load(paths).installed, expected)
    }

    func testSwitchWithMissingKeyKeepsThePreviousTheme() throws {
        var st = State()
        st.current = "retro-82"
        try st.save(paths)
        let e = engine()
        // A trial doesn't install, but the theme the user was on must not drop out.
        try e.apply("nord", recordHistory: false)
        XCTAssertTrue(e.config.installed?.contains("retro-82") == true)
        XCTAssertFalse(e.config.installed?.contains("hackerman") == true)
    }

    // MARK: - add / remove

    func testAddAndRemoveOnlyWriteConfig() throws {
        let e = engine()
        try e.apply("nord")
        let before = files()
        try e.addThemes(["lumon", "Retro 82"])
        XCTAssertTrue(e.isInstalled(e.library.theme("lumon")!))
        XCTAssertTrue(e.isInstalled(e.library.theme("retro-82")!))
        XCTAssertTrue(try Config.load(paths).installed!.contains("retro-82"))
        XCTAssertEqual(changed(before, files()), [".config/utheme/config.toml"])

        let mid = files()
        try e.removeThemes(["lumon"])
        XCTAssertFalse(e.isInstalled(e.library.theme("lumon")!))
        XCTAssertNotNil(e.library.theme("lumon"), "removing only hides it")
        XCTAssertEqual(changed(mid, files()), [".config/utheme/config.toml"])
    }

    func testAddIsIdempotentAndUnknownWritesNothing() throws {
        let e = engine()
        try e.addThemes(["lumon"])
        try e.addThemes(["lumon", "nord"])
        XCTAssertEqual(e.config.installed?.filter { $0 == "lumon" }.count, 1)
        let before = files()
        XCTAssertThrowsError(try e.addThemes(["miasma", "no-such-theme"]))
        XCTAssertThrowsError(try e.removeThemes(["nord", "no-such-theme"]))
        XCTAssertEqual(changed(before, files()), [])
        XCTAssertFalse(e.isInstalled(e.library.theme("miasma")!))
        XCTAssertTrue(e.isInstalled(e.library.theme("nord")!))
    }

    func testRemoveRefusesCurrentAndUserThemesAndUnfavourites() throws {
        try makeUserTheme("mine", name: "Mine")
        let e = engine()
        try e.apply("nord")
        try e.addThemes(["lumon"])
        try e.updateConfig { $0.favorites = ["lumon", "nord"] }

        XCTAssertThrowsError(try e.removeThemes(["nord"])) { err in
            XCTAssertTrue("\(err)".contains("current theme"), "\(err)")
        }
        let mine = try XCTUnwrap(e.library.theme("mine"))
        XCTAssertEqual(mine.origin, .user)
        XCTAssertTrue(e.isInstalled(mine), "user themes are always installed")
        XCTAssertTrue(e.installedThemes.contains(mine))
        XCTAssertThrowsError(try e.removeThemes(["mine"])) { err in
            XCTAssertTrue("\(err)".contains("your own themes"), "\(err)")
            XCTAssertTrue("\(err)".contains("~/.config/utheme/themes/mine"), "\(err)")
        }
        // A refused batch changes nothing.
        XCTAssertThrowsError(try e.removeThemes(["lumon", "nord"]))
        XCTAssertTrue(e.isInstalled(e.library.theme("lumon")!))

        // The Store shows the same reasons before trying.
        XCTAssertTrue(e.removeRefusal(e.library.theme("nord")!)?.contains("current theme") == true)
        XCTAssertTrue(e.removeRefusal(mine)?.contains("your own themes") == true)
        XCTAssertNil(e.removeRefusal(e.library.theme("lumon")!))

        try e.removeThemes(["lumon"])
        XCTAssertEqual(e.config.favorites, ["nord"])
        XCTAssertFalse(e.config.installed!.contains("lumon"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mine.directory.path))
    }

    // MARK: - install on use, next/prev

    func testSetInstallsButTrialsAndDryRunsDont() throws {
        let e = engine()
        try e.apply("hackerman", dryRun: true)
        XCTAssertFalse(e.isInstalled(e.library.theme("hackerman")!))
        try e.apply("hackerman", recordHistory: false) // ⌥-click trial
        XCTAssertFalse(e.config.installed!.contains("hackerman"))
        try e.apply("nord")
        try e.apply("lumon")
        XCTAssertTrue(e.isInstalled(e.library.theme("lumon")!))
        XCTAssertEqual(try Config.load(paths).installed!.filter { $0 == "lumon" }.count, 1)
        try e.apply("miasma", recordHistory: false, install: true)
        XCTAssertTrue(e.isInstalled(e.library.theme("miasma")!))
        // A user theme is never added to the list.
        try makeUserTheme("mine", name: "Mine")
        e.reload()
        try e.apply("mine")
        XCTAssertFalse(e.config.installed!.contains("mine"))
    }

    func testCycleStaysInsideTheInstalledSet() throws {
        let e = engine()
        try e.apply("nord")
        let installed = Set(e.installedIDs)
        var seen: [String] = []
        for _ in 0..<12 {
            let t = try XCTUnwrap(e.cycleTarget(1))
            XCTAssertTrue(installed.contains(t.id), t.id)
            seen.append(t.id)
            try e.apply(t.id)
        }
        XCTAssertEqual(Set(seen), installed, "next visits every installed theme")
        XCTAssertEqual(Set(e.installedIDs), installed, "cycling installs nothing new")

        // prev undoes next.
        let start = e.state.current
        try e.apply(e.cycleTarget(1)!.id)
        XCTAssertEqual(e.cycleTarget(-1)?.id, start)

        // Two or more installed favourites make the ring; uninstalled ones are skipped.
        try e.updateConfig { $0.favorites = ["gruvbox", "hackerman", "nord"] }
        try e.apply("nord")
        XCTAssertEqual(e.cycleTarget(1)?.id, "gruvbox")
        try e.apply("gruvbox")
        XCTAssertEqual(e.cycleTarget(1)?.id, "nord")
    }

    // MARK: - share codes

    func testCRC32() {
        XCTAssertEqual(ShareCode.crc32(Array("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(ShareCode.crc32([]), 0)
    }

    func testRoundTripForEveryBuiltin() throws {
        let e = engine()
        let builtins = e.library.themes.filter { $0.origin == .builtin }
        XCTAssertGreaterThanOrEqual(builtins.count, 20)
        for t in builtins {
            let code = ShareCode.encode(t)
            XCTAssertTrue(code.hasPrefix("ut1-"), t.id)
            XCTAssertTrue((100...150).contains(code.count), "\(t.id): \(code.count) characters")
            let s = try ShareCode.decode(code)
            XCTAssertEqual(s.name, t.name, t.id)
            XCTAssertEqual(s.isLight, t.isLight, t.id)
            XCTAssertEqual(s.colors.count, 22)
            XCTAssertEqual(s.color("background"), t.palette.background, t.id)
            XCTAssertEqual(s.color("foreground"), t.palette.foreground, t.id)
            XCTAssertEqual(s.color("accent"), t.palette.accent, t.id)
            for k in ShareCode.keys where !["background", "foreground", "accent"].contains(k) {
                XCTAssertEqual(s.color(k), t.palette.rgb(k), "\(t.id) \(k)")
            }
            // The preview palette is what an import will get, and re-encodes to the same code.
            XCTAssertEqual(ShareCode.encode(name: s.name, isLight: s.isLight, palette: s.palette), code, t.id)
            XCTAssertEqual(s.code, code)
        }
    }

    func testImportedCodeKeepsTheColoursOfEveryBuiltin() throws {
        let e = engine()
        for t in e.library.themes where t.origin == .builtin {
            let code = ShareCode.encode(t)
            // Without the library to match against, every code makes a folder.
            let r = try Importer.importCode(code, paths: paths, id: t.id)
            XCTAssertFalse(r.existed)
            XCTAssertEqual(r.id, "\(t.id)-2", "built-in ids are taken")
            let copy = try Theme.load(from: paths.userThemesDir.appendingPathComponent(r.id), origin: .user)
            XCTAssertEqual(ShareCode.encode(copy), code, t.id)
            XCTAssertEqual(copy.isLight, t.isLight, t.id)
            XCTAssertEqual(copy.name, t.name, t.id)
            XCTAssertEqual(copy.meta.source, "share code")
            XCTAssertEqual(copy.files.contains("light.mode"), t.isLight, t.id)
            XCTAssertEqual(copy.palette.ansi, t.palette.ansi, t.id)
            // Each import scans the user themes for an identical one: keep the folder
            // small so the test stays linear in the number of built-ins.
            try FileManager.default.removeItem(at: paths.userThemesDir.appendingPathComponent(r.id))
        }
    }

    /// Builds a code by hand: lets tests make codes the encoder never would.
    func rawCode(version: UInt8 = 1, flags: UInt8 = 0, name: [UInt8] = Array("X".utf8),
                 nameLength: UInt8? = nil, colors: Int = 22, crc: UInt32? = nil) -> String {
        var b: [UInt8] = [version, flags, nameLength ?? UInt8(name.count)] + name
        for i in 0..<colors { b += [UInt8(i), UInt8(i * 2), UInt8(i * 3)] }
        let c = crc ?? ShareCode.crc32(b)
        b += [UInt8(c & 0xff), UInt8((c >> 8) & 0xff), UInt8((c >> 16) & 0xff), UInt8(c >> 24)]
        return ShareCode.prefix + ShareCode.base64url(b)
    }

    func assertDecodeError(_ code: String, _ expected: ShareCode.DecodeError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ShareCode.decode(code), file: file, line: line) { err in
            XCTAssertEqual(err as? ShareCode.DecodeError, expected, file: file, line: line)
            XCTAssertFalse("\(err)".isEmpty)
        }
    }

    func testDecodeErrors() throws {
        let good = ShareCode.encode(engine().library.theme("nord")!)
        XCTAssertNoThrow(try ShareCode.decode(good))
        XCTAssertNoThrow(try ShareCode.decode("  " + good.prefix(40) + "\n" + good.dropFirst(40) + " \n"), "chat line wraps are fine")
        XCTAssertNoThrow(try ShareCode.decode(rawCode()))

        assertDecodeError("nord", .notACode)
        assertDecodeError("UT1-" + good.dropFirst(4), .notACode)
        assertDecodeError("ut2-" + good.dropFirst(4), .unsupportedVersion(2))
        assertDecodeError(rawCode(version: 2), .unsupportedVersion(2))
        assertDecodeError(good + "!", .badCharacters)
        assertDecodeError(String(good.prefix(30)), .badLength)
        assertDecodeError(good + "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", .badLength)
        assertDecodeError(rawCode(nameLength: 0), .badLength)
        assertDecodeError(rawCode(colors: 21), .badLength)

        // A one-character typo anywhere fails the checksum.
        var chars = Array(good)
        for i in [4, 20, chars.count / 2, chars.count - 8] {
            let saved = chars[i]
            chars[i] = saved == "A" ? "B" : "A"
            XCTAssertThrowsError(try ShareCode.decode(String(chars)), "position \(i)")
            chars[i] = saved
        }
        assertDecodeError(rawCode(crc: 12345), .badChecksum)

        // Content the encoder never makes.
        XCTAssertThrowsError(try ShareCode.decode(rawCode(flags: 2)))
        XCTAssertThrowsError(try ShareCode.decode(rawCode(name: [0xff, 0xfe])))
        XCTAssertThrowsError(try ShareCode.decode(rawCode(name: Array("Evil\n[general]".utf8))))
        XCTAssertThrowsError(try ShareCode.decode(rawCode(name: Array("x */ body {".utf8))))
        XCTAssertThrowsError(try ShareCode.decode(rawCode(name: Array(repeating: 65, count: 65))))
    }

    func testEncoderCleansNames() throws {
        XCTAssertEqual(ShareCode.safeName("Rosé Pine Dawn"), "Rosé Pine Dawn")
        XCTAssertEqual(ShareCode.safeName("a/b\n*c"), "a b c")
        XCTAssertEqual(ShareCode.safeName("   "), "Shared Theme")
        XCTAssertLessThanOrEqual(ShareCode.safeName(String(repeating: "é", count: 60)).utf8.count, 64)
        let p = engine().library.theme("nord")!.palette
        let s = try ShareCode.decode(ShareCode.encode(name: "My \"theme\" */", isLight: false, palette: p))
        XCTAssertEqual(s.name, "My theme")
    }

    // MARK: - importing codes

    func testImportIsIdempotentAndAvoidsClashes() throws {
        let nord = engine().library.theme("nord")!
        var raw = nord.palette.values
        raw["accent"] = "#ff0000"
        let mine = ShareCode.encode(name: "Party", isLight: false, palette: Palette.resolve(raw: raw))

        let a = try Importer.importCode(mine, paths: paths)
        XCTAssertEqual(a.id, "party")
        XCTAssertFalse(a.existed)
        let b = try Importer.importCode(mine, paths: paths)
        XCTAssertTrue(b.existed)
        XCTAssertEqual(b.id, "party")
        // Same name, other colours: a second folder.
        raw["accent"] = "#00ff00"
        let other = ShareCode.encode(name: "Party", isLight: false, palette: Palette.resolve(raw: raw))
        XCTAssertEqual(try Importer.importCode(other, paths: paths).id, "party-2")
        XCTAssertEqual(try Importer.importCode(other, paths: paths).id, "party-2")
        let folders = try FileManager.default.contentsOfDirectory(atPath: paths.userThemesDir.path).sorted()
        XCTAssertEqual(folders, ["party", "party-2"], "no copies, no staging leftovers")

        // An existing folder is never overwritten, even one that isn't a theme.
        try write(".config/utheme/themes/neon/notes.txt", "mine")
        XCTAssertEqual(try Importer.importCode(mine, paths: paths, id: "neon").id, "party", "identical theme found first")
        XCTAssertEqual(try Importer.importCode(ShareCode.encode(name: "Neon", isLight: true, palette: nord.palette), paths: paths).id, "neon-2")
        XCTAssertEqual(read(".config/utheme/themes/neon/notes.txt"), "mine")
        XCTAssertNotNil(read(".config/utheme/themes/neon-2/light.mode"))
    }

    func testCodeImportWritesOnlyInsideUserThemes() throws {
        let e = engine()
        try e.apply("nord")
        let before = files()
        let code = ShareCode.encode(name: "Elsewhere", isLight: true, palette: e.library.theme("catppuccin-latte")!.palette)
        let r = try Importer.importTheme(code, paths: paths, system: FakeSystem())
        let diff = changed(before, files())
        XCTAssertFalse(diff.isEmpty)
        for f in diff { XCTAssertTrue(f.hasPrefix(".config/utheme/themes/\(r.id)/"), f) }
        XCTAssertEqual(diff, [".config/utheme/themes/elsewhere/colors.toml", ".config/utheme/themes/elsewhere/utheme.toml",
                              ".config/utheme/themes/elsewhere/light.mode"])
        XCTAssertEqual(read(".config/utheme/themes/elsewhere/utheme.toml"), "name = \"Elsewhere\"\nsource = \"share code\"\n")
        XCTAssertThrowsError(try Importer.importTheme("ut1-nonsense", paths: paths, system: FakeSystem()))
        XCTAssertEqual(changed(before, files()), diff, "a bad code writes nothing")
    }

    func testEngineImportReturnsTheThemeAndFindsBuiltins() throws {
        let e = engine()
        // The code of a built-in finds the built-in and installs it; nothing is copied.
        let lumon = e.library.theme("lumon")!
        let r = try e.importTheme(ShareCode.encode(lumon))
        XCTAssertTrue(r.existed)
        XCTAssertEqual(r.theme.id, "lumon")
        XCTAssertEqual(r.theme.origin, .builtin)
        XCTAssertTrue(e.isInstalled(r.theme))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.userThemesDir.path))

        // A new code becomes a user theme the library already knows, shown in the picker.
        let code = ShareCode.encode(name: "Fresh", isLight: false, palette: lumon.palette.with(accent: "#123456"))
        let f = try e.importTheme(code)
        XCTAssertFalse(f.existed)
        XCTAssertEqual(f.theme.id, "fresh")
        XCTAssertEqual(f.theme.origin, .user)
        XCTAssertEqual(e.library.theme("fresh"), f.theme)
        XCTAssertTrue(e.installedThemes.contains(f.theme))
        XCTAssertEqual(ShareCode.encode(f.theme), code)
        XCTAssertTrue(try e.importTheme(code).existed)
    }
}

private extension Palette {
    func with(accent: String) -> Palette {
        var v = values
        v["accent"] = accent
        return Palette(values: v)
    }
}
