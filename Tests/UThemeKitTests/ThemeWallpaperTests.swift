import XCTest
@testable import UThemeCore
import UThemeKit

final class ThemeWallpaperTests: XCTestCase {
    var home: URL!
    var paths: Paths!
    let fm = FileManager.default

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("utheme-wp-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: home) }

    func picture(_ name: String, bytes: Int = 64) throws -> URL {
        let u = home.appendingPathComponent("Pictures/\(name)")
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: u)
        return u
    }

    func engine(_ sys: FakeSystem = FakeSystem(mac: true)) throws -> Engine {
        let e = Engine(paths: paths, system: sys)
        try e.updateConfig { $0.adapters[ThemeWallpapers.adapterID] = true }
        return e
    }

    func testLinkCopiesNeverMovesAndListsInOrder() throws {
        let e = try engine()
        let a = try picture("b-sea.jpg"), b = try picture("a-hill.png")
        let ea = try e.linkWallpaper(a, to: "nord")
        try e.linkWallpaper(b, to: "nord")
        XCTAssertTrue(fm.fileExists(atPath: a.path), "the original stays where it was")
        XCTAssertTrue(fm.fileExists(atPath: b.path))
        XCTAssertTrue(ea.url!.path.hasPrefix(paths.themeWallpapersDir.path + "/nord/"))
        let (_, list, chosen) = try e.wallpapers(for: "nord")
        XCTAssertEqual(list.map(\.id), ["linked/a-hill.png", "linked/b-sea.jpg", "generated"])
        XCTAssertEqual(chosen?.id, "linked/a-hill.png", "linking chooses the new picture")
        // Same name, same size: reused; different contents: a second name.
        try e.linkWallpaper(a, to: "nord")
        let other = home.appendingPathComponent("Other/b-sea.jpg")
        try fm.createDirectory(at: other.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 10).write(to: other)
        XCTAssertEqual(try e.linkWallpaper(other, to: "nord").id, "linked/b-sea 2.jpg")
        XCTAssertThrowsError(try e.linkWallpaper(home.appendingPathComponent("notes.txt"), to: "nord"))
    }

    func testLinkedPicturesAreUthemesOwnSoFollowingIgnoresThem() throws {
        let e = try engine()
        let entry = try e.linkWallpaper(try picture("sea.jpg"), to: "nord")
        XCTAssertTrue(WallpaperTheme.isUthemeImage(entry.url!, paths: paths, library: e.library))
    }

    func testChosenPersistsAndIsAppliedOnSwitch() throws {
        let sys = FakeSystem(mac: true)
        let e = try engine(sys)
        let sea = try e.linkWallpaper(try picture("sea.jpg"), to: "nord")
        try e.setWallpaper("generated", for: "nord")
        try e.apply("gruvbox")
        try e.apply("nord")
        XCTAssertTrue(sys.desktops.allSatisfy { $0.hasPrefix(paths.wallpapersDir.path) }, "\(sys.desktops)")
        try e.setWallpaper("sea.jpg", for: "nord")
        XCTAssertEqual(sys.desktops, [sea.url!.path, sea.url!.path], "choosing for the applied theme sets it now")
        let fresh = Engine(paths: paths, system: sys)
        XCTAssertEqual(fresh.config.chosenWallpapers["nord"], "linked/sea.jpg")
        try fresh.apply("gruvbox")
        try fresh.apply("nord")
        XCTAssertEqual(sys.desktops.first, sea.url!.path)
    }

    func testNextCyclesAndWraps() throws {
        let sys = FakeSystem(mac: true)
        let e = try engine(sys)
        try e.apply("nord")
        try e.linkWallpaper(try picture("a.jpg"), to: "nord")
        try e.linkWallpaper(try picture("b.jpg"), to: "nord")
        // List: a, b, generated; b is chosen (linked last).
        XCTAssertEqual(try e.nextWallpaper()?.id, "generated")
        XCTAssertEqual(try e.nextWallpaper()?.id, "linked/a.jpg")
        XCTAssertEqual(sys.desktops.first, ThemeWallpapers.linkedDir("nord", paths: paths).appendingPathComponent("a.jpg").path)
        XCTAssertEqual(try e.nextWallpaper(-1)?.id, "generated")
        XCTAssertEqual(e.state.current, "nord")
        XCTAssertEqual(e.state.history, ["nord"], "a wallpaper change isn't a theme switch")
    }

    func testUnlinkRemovesOnlyOurCopy() throws {
        let e = try engine()
        let src = try picture("sea.jpg")
        let entry = try e.linkWallpaper(src, to: "nord")
        try e.unlinkWallpaper("sea.jpg", from: "nord")
        XCTAssertFalse(fm.fileExists(atPath: entry.url!.path))
        XCTAssertTrue(fm.fileExists(atPath: src.path))
        XCTAssertNil(e.config.chosenWallpapers["nord"])
        XCTAssertThrowsError(try e.unlinkWallpaper("generated", from: "nord"), "the gradient isn't removable")
    }

    func testGeneratedVariantsAreLinkedPictures() throws {
        let e = try engine()
        let d = try e.generateWallpaper(.diagonal, for: "nord")
        let h = try e.generateWallpaper(.horizon, for: "nord")
        XCTAssertEqual(d.kind, .linked)
        XCTAssertNotEqual(try Data(contentsOf: d.url!), try Data(contentsOf: h.url!))
        let nord = try XCTUnwrap(e.library.theme("nord"))
        XCTAssertEqual(WallpaperGenerator.png(for: nord.palette, style: .glow), WallpaperGenerator.png(for: nord.palette),
                       "glow is the automatic gradient, unchanged")
    }

    func testRotationIsFavouritesElseInstalled() throws {
        let e = try engine()
        try e.addThemes(["nord", "gruvbox"])
        XCTAssertEqual(e.rotation.map(\.id), e.installedThemes.map(\.id))
        try e.updateConfig { $0.favorites = ["nord", "gruvbox"] }
        XCTAssertEqual(e.rotation.map(\.id), ["nord", "gruvbox"])
        try e.apply("nord")
        XCTAssertEqual(e.cycleTarget(1)?.id, "gruvbox")
        try e.apply("gruvbox")
        XCTAssertEqual(e.cycleTarget(1)?.id, "nord", "wraps")
    }

    func testHotkeysAndChoicesRoundTrip() throws {
        var c = Config()
        XCTAssertEqual(c.hotkey(for: .nextWallpaper), "ctrl+cmd+w")
        c.hotkeys[HotkeyAction.nextWallpaper.rawValue] = ""
        c.hotkeys[HotkeyAction.nextThemeWallpaper.rawValue] = "ctrl+opt+n"
        c.chosenWallpapers["my theme"] = "linked/sea 2.jpg"
        let back = Config.parse(try TOML.parse(c.serialized()))
        XCTAssertEqual(back, c)
        XCTAssertEqual(back.hotkey(for: .nextWallpaper), "", "empty disables")
        XCTAssertEqual(back.hotkey(for: .nextThemeWallpaper), "ctrl+opt+n")
    }

    /// Themes bring no wallpaper unless one is picked; picking turns the integration on;
    /// None puts the person's own picture back.
    func testNoWallpaperUntilPickedAndNonePutsYoursBack() throws {
        let sys = FakeSystem(mac: true)
        let e = Engine(paths: paths, system: sys)   // wallpaper integration off
        let mine = sys.desktops
        try e.apply("nord")
        XCTAssertNil(try e.wallpapers(for: "nord").chosen, "nothing picked: none")
        XCTAssertEqual(sys.desktops, mine)

        try e.setWallpaper("generated", for: "nord")
        XCTAssertTrue(e.config.isEnabled(ThemeWallpapers.adapterID), "picking one is the opt-in")
        XCTAssertTrue(sys.desktops.allSatisfy { $0.hasPrefix(paths.dataDir.path) }, "\(sys.desktops)")

        // Another theme, none picked: back to the person's own picture.
        try e.apply("gruvbox")
        XCTAssertEqual(sys.desktops, mine)

        // None for nord too: switching back leaves the desktop alone.
        XCTAssertNil(try e.setWallpaper("none", for: "nord"))
        try e.apply("nord")
        XCTAssertEqual(sys.desktops, mine)
    }

    func testNoneTakesEffectAtOnceAndBeatsTheThemesOwn() throws {
        let sys = FakeSystem(mac: true), mine = sys.desktops
        _ = try ThemeGenerator.save(ThemeRecipe(accent: RGB(0x80, 0x40, 0x20), name: "Photo"), paths: paths, background: try picture("sea.jpg"))
        let e = Engine(paths: paths, system: sys)
        try e.updateConfig { $0.adapters[ThemeWallpapers.adapterID] = true }
        try e.apply("photo")
        XCTAssertTrue(sys.desktops.allSatisfy { $0.hasSuffix("photo/backgrounds/sea.jpg") }, "a theme made from a picture brings it: \(sys.desktops)")
        try e.setWallpaper("none", for: "photo")
        XCTAssertEqual(sys.desktops, mine)
        XCTAssertNil(try e.wallpapers(for: "photo").chosen)
        try e.apply("photo")
        XCTAssertEqual(sys.desktops, mine)
        // A pick whose file was renamed falls back to the one the theme names.
        try e.updateConfig { $0.chosenWallpapers["photo"] = "theme/old-name.jpg" }
        XCTAssertEqual(try e.wallpapers(for: "photo").chosen?.id, "theme/sea.jpg")
    }

    func testTheSettingTurnsWallpapersOff() throws {
        let sys = FakeSystem(mac: true), mine = sys.desktops
        let e = Engine(paths: paths, system: sys)
        try e.apply("nord")
        try e.setWallpaper("generated", for: "nord")
        XCTAssertNotEqual(sys.desktops, mine)
        try e.updateConfig { $0.wallpaper = false }
        try e.apply("nord")
        XCTAssertEqual(sys.desktops, mine)
        try e.setWallpaper("generated", for: "nord") // picking one turns it back on
        XCTAssertNotEqual(sys.desktops, mine)
    }

    // MARK: wallpapers macOS doesn't name (dynamic, aerial)

    func testPlaceholderDesktopPictureIsUnknown() throws {
        let real = try picture("DefaultAerial.heic")
        let link = home.appendingPathComponent("DefaultDesktop.heic"), other = home.appendingPathComponent("alias.heic")
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        try fm.createSymbolicLink(at: other, withDestinationURL: link)
        let mine = try picture("mine.heic")
        for p in [link, real, other] { XCTAssertNil(DesktopPicture.known(p.path, placeholder: link.path), p.path) }
        XCTAssertEqual(DesktopPicture.known(mine.path, placeholder: link.path), mine.path)
        XCTAssertNil(DesktopPicture.known(DesktopPicture.placeholder))
        for s in [nil, "", "missing value"] as [String?] { XCTAssertNil(DesktopPicture.known(s)) }
    }

    /// An animated wallpaper can't be saved: utheme says so before and after, and turning it
    /// off never sets macOS's stand-in picture (or "missing value") as if it were the user's.
    func testDynamicWallpaperIsNeverRestoredAsThePlaceholder() throws {
        for unknown in ["missing value", DesktopPicture.placeholder] {
            let sys = FakeSystem(mac: true)
            sys.desktops = [unknown, "/Users/me/Pictures/mine.jpg"]
            let e = Engine(paths: paths, system: sys)
            try e.apply("nord")
            try e.updateConfig { $0.chosenWallpapers["nord"] = "generated"; $0.adapters[ThemeWallpapers.adapterID] = true }
            let plan = try e.apply("nord", dryRun: true).preview.flatMap(\.changes)
            XCTAssertTrue(plan.contains { $0.contains("can't put it back") }, "\(plan)")
            let r = try e.apply("nord")
            XCTAssertTrue(r.results.flatMap(\.notes).contains(DesktopPicture.cantRestoreMessage))
            XCTAssertTrue(e.doctor().contains { $0.adapter == ThemeWallpapers.adapterID && $0.message.contains("dynamic") })

            let ours = sys.desktops[0]
            let notes = try e.disable(ThemeWallpapers.adapterID)
            XCTAssertTrue(notes.contains { $0.contains("couldn't put back the wallpaper") }, "\(notes)")
            XCTAssertEqual(sys.desktops, [ours, "/Users/me/Pictures/mine.jpg"], "the known one is back, the other left as it is")
            // utheme's own picture, still showing, isn't mistaken for the user's next time.
            try e.setWallpaper("generated", for: "nord")
            XCTAssertTrue(e.doctor().contains { $0.adapter == ThemeWallpapers.adapterID && $0.message.contains("dynamic") })
            try e.disable(ThemeWallpapers.adapterID)
            try? fm.removeItem(at: paths.stateDir)
        }
    }
}
