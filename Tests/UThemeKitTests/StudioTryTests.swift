import XCTest
@testable import UThemeCore
import UThemeKit

/// Studio phase 3 (docs/STUDIO.md "Try and compare"): trying an unsaved draft on the
/// system and reverting it exactly (also after a crash), the draft's pictures, a palette
/// from a picture, A/B differences and the history strip.
final class StudioTryTests: XCTestCase {
    var home: URL!
    var paths: Paths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-studio3-\(UUID().uuidString.prefix(8))")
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

    func read(_ rel: String) -> String? { try? String(contentsOf: home.appendingPathComponent(rel), encoding: .utf8) }

    /// Ghostty and the wallpaper enabled, nord applied: the machine before a trial.
    func engineWithNord() throws -> (Engine, FakeSystem) {
        try write(".config/ghostty/config", "font-size = 14\n# mine\n")
        let sys = FakeSystem(binaries: ["ghostty"], mac: true)
        let e = Engine(paths: paths, system: sys)
        try e.enable("ghostty", applyNow: false)
        try e.updateConfig { $0.adapters["macos-wallpaper"] = true }
        try e.apply("nord")
        return (e, sys)
    }

    func draft(_ bg: String = "#203040") -> ThemeDraft {
        var d = ThemeDraft(recipe: ThemeRecipe(accent: RGB(0xe0, 0x6c, 0x75), name: "Harbour Night"))
        d.set("background", bg)
        return d
    }

    func png(_ color: RGB, _ second: RGB? = nil) -> Data {
        var px: [UInt8] = []
        for i in 0..<(16 * 16) {
            let c = (second != nil && i % 16 < 4) ? second! : color
            px += [c.r, c.g, c.b]
        }
        return PNG.encode(width: 16, height: 16, rgb: px)
    }

    // MARK: - Try on system

    func testTryingADraftAppliesItAndRevertPutsBackExactly() throws {
        let (e, sys) = try engineWithNord()
        let userConfig = read(".config/ghostty/config")
        let nordGhostty = read(".local/share/utheme/current/ghostty.conf")
        let nordDesktops = sys.desktops
        let history = e.state.history

        let d = draft()
        let r = try e.tryDraft(d)
        XCTAssertTrue(r.failures.isEmpty, "\(r.results)")
        XCTAssertTrue(read(".local/share/utheme/current/ghostty.conf")?.contains("203040") == true)
        let trial = try XCTUnwrap(e.pendingTrial)
        XCTAssertEqual(trial.previous, "nord")
        XCTAssertEqual(trial.draftID, d.id)
        XCTAssertEqual(trial.themeID, "harbour-night")
        XCTAssertEqual(e.state.current, "harbour-night")
        XCTAssertEqual(e.state.history, history, "a trial isn't history")
        // Not saved: no theme in the library, no autosave listed.
        XCTAssertNil(e.library.theme("harbour-night"))
        XCTAssertFalse(FileManager.default.entryExists(paths.userThemesDir.appendingPathComponent("harbour-night")))
        XCTAssertTrue(ThemeDraft.autosaved(paths: paths).isEmpty)
        XCTAssertTrue(FileManager.default.entryExists(paths.studioTrialDir))

        // Edits while trying re-apply; Revert still goes back to nord.
        var edited = d
        edited.set("background", "#302010")
        try e.tryDraft(edited)
        XCTAssertTrue(read(".local/share/utheme/current/ghostty.conf")?.contains("302010") == true)
        XCTAssertEqual(e.pendingTrial?.previous, "nord")

        let back = try XCTUnwrap(try e.revertTrial())
        XCTAssertEqual(back.theme.id, "nord")
        XCTAssertNil(e.pendingTrial)
        XCTAssertEqual(e.state.current, "nord")
        XCTAssertEqual(read(".local/share/utheme/current/ghostty.conf"), nordGhostty)
        XCTAssertEqual(read(".config/ghostty/config"), userConfig, "the user's file is never touched by a trial")
        XCTAssertEqual(sys.desktops, nordDesktops)
        XCTAssertEqual(e.state.history, history)
        XCTAssertFalse(FileManager.default.entryExists(paths.studioTrialDir))
        XCTAssertNil(try e.revertTrial(), "nothing left to revert")
    }

    func testATrialCutShortIsRevertedByTheNextProcess() throws {
        let (e, _) = try engineWithNord()
        let nordGhostty = read(".local/share/utheme/current/ghostty.conf")
        try e.tryDraft(draft())
        // The app crashed: a new engine (the next launch) finds the trial in state.json.
        let next = Engine(paths: paths, system: FakeSystem(binaries: ["ghostty"], mac: true))
        XCTAssertEqual(next.pendingTrial?.previous, "nord")
        XCTAssertEqual(try next.revertTrial()?.theme.id, "nord")
        XCTAssertEqual(read(".local/share/utheme/current/ghostty.conf"), nordGhostty)
        XCTAssertNil(Engine(paths: paths, system: FakeSystem()).pendingTrial)
    }

    func testAnyOtherApplyEndsTheTrial() throws {
        let (e, _) = try engineWithNord()
        try e.tryDraft(draft())
        try e.apply("gruvbox")
        XCTAssertNil(e.pendingTrial)
        XCTAssertFalse(FileManager.default.entryExists(paths.studioTrialDir))
        XCTAssertNil(try e.revertTrial())
        XCTAssertEqual(e.state.current, "gruvbox")
    }

    func testLibraryTrialsChainBackToTheFirstTheme() throws {
        let (e, _) = try engineWithNord()
        let installed = e.config.installed
        try e.tryTheme("gruvbox")
        try e.tryTheme("tokyo-night")
        XCTAssertEqual(e.pendingTrial?.previous, "nord")
        XCTAssertNil(e.pendingTrial?.draftID)
        XCTAssertEqual(e.state.history.last, "nord")
        XCTAssertEqual(e.config.installed, installed, "trying doesn't install")
        XCTAssertEqual(try e.revertTrial()?.theme.id, "nord")
        // Keep = an ordinary apply, which records history and ends the trial.
        try e.tryTheme("gruvbox")
        try e.apply("gruvbox")
        XCTAssertNil(e.pendingTrial)
        XCTAssertEqual(e.state.history.suffix(2), ["nord", "gruvbox"])
    }

    func testTryNeedsSomethingToGoBackTo() throws {
        let e = Engine(paths: paths, system: FakeSystem())
        XCTAssertThrowsError(try e.tryDraft(draft()))
        XCTAssertThrowsError(try e.tryTheme("nord"))
        XCTAssertNil(e.pendingTrial)
    }

    func testRevertToAThemeThatIsGoneClearsTheTrial() throws {
        let e = Engine(paths: paths, system: FakeSystem())
        try ThemeDraft(colors: [("background", "#111111"), ("foreground", "#eeeeee")], meta: {
            var m = ThemeMeta(); m.name = "Mine"; return m
        }()).write(to: paths.userThemesDir.appendingPathComponent("mine"))
        e.reload()
        try e.apply("mine")
        try e.tryDraft(draft())
        try FileManager.default.removeItem(at: paths.userThemesDir.appendingPathComponent("mine"))
        e.reload()
        XCTAssertThrowsError(try e.revertTrial())
        XCTAssertNil(e.pendingTrial, "a trial that can't be reverted isn't retried every launch")
    }

    func testTrialPictureIsTheWallpaperAndGoesAwayAfter() throws {
        let (e, sys) = try engineWithNord()
        let pic = home.appendingPathComponent("Pictures/harbour.png")
        try FileManager.default.createDirectory(at: pic.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png(RGB(10, 40, 90)).write(to: pic)
        var d = draft()
        try d.addBackground(pic, paths: paths)
        try e.tryDraft(d)
        XCTAssertTrue(sys.desktops.allSatisfy { $0.hasPrefix(paths.studioTrialDir.path) && $0.hasSuffix("harbour.png") }, "\(sys.desktops)")
        try e.revertTrial()
        XCTAssertFalse(sys.desktops.contains { $0.hasPrefix(paths.studioDir.path) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: pic.path), "the original picture stays")
    }

    // MARK: - pictures

    func testPicturesAreCopiedInReorderedAndPreferred() throws {
        let fm = FileManager.default
        let src = home.appendingPathComponent("Downloads")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        for (n, c) in [("b-sea.png", RGB(0, 0, 200)), ("a-sun.jpg", RGB(250, 200, 0)), ("c-moss.png", RGB(0, 120, 30))] {
            try png(c).write(to: src.appendingPathComponent(n))
        }
        var d = draft()
        XCTAssertThrowsError(try d.addBackground(home.appendingPathComponent("notes.txt"), paths: paths))
        let sea = try d.addBackground(src.appendingPathComponent("b-sea.png"), paths: paths)
        let sun = try d.addBackground(src.appendingPathComponent("a-sun.jpg"), paths: paths)
        let moss = try d.addBackground(src.appendingPathComponent("c-moss.png"), paths: paths)
        XCTAssertTrue(sea.path.hasPrefix(paths.studioPicturesDir(d.id).path))
        // The draft keeps its copy even when the original goes.
        try fm.removeItem(at: src.appendingPathComponent("b-sea.png"))
        XCTAssertTrue(fm.fileExists(atPath: sea.path))
        // Same name twice: a second copy, not a clash.
        try png(RGB(1, 2, 3)).write(to: src.appendingPathComponent("b-sea.png"))
        let sea2 = try d.addBackground(src.appendingPathComponent("b-sea.png"), paths: paths)
        XCTAssertNotEqual(sea2, sea)
        d.removeBackground(at: 3)
        XCTAssertEqual(d.backgrounds, [sea, sun, moss])

        XCTAssertEqual(d.preferredBackground, sea)
        d.setPreferredBackground(sun)
        XCTAssertEqual(d.meta.wallpaper, "backgrounds/a-sun.jpg")
        XCTAssertEqual(d.preferredBackground, sun)

        // Not in name order: written with 01- prefixes so the folder loads in this order,
        // and [macos] wallpaper follows its picture.
        XCTAssertEqual(d.backgroundFileNames, ["01-b-sea.png", "02-a-sun.jpg", "03-c-moss.png"])
        let dir = paths.userThemesDir.appendingPathComponent("harbour-night")
        try d.write(to: dir)
        let t = try Theme.load(from: dir, origin: .user)
        XCTAssertEqual(t.backgrounds.map(\.lastPathComponent), ["01-b-sea.png", "02-a-sun.jpg", "03-c-moss.png"])
        XCTAssertEqual(t.meta.wallpaper, "backgrounds/02-a-sun.jpg")
        XCTAssertEqual(t.preferredBackground?.lastPathComponent, "02-a-sun.jpg")

        // Loaded again and moved back: the old prefixes are replaced, not stacked.
        var again = try ThemeDraft(directory: dir)
        XCTAssertEqual(again.preferredBackground?.lastPathComponent, "02-a-sun.jpg")
        again.moveBackground(from: 2, to: 0)
        XCTAssertEqual(again.backgroundFileNames, ["01-c-moss.png", "02-b-sea.png", "03-a-sun.jpg"])
        // Back in name order: names as they are.
        again.moveBackground(from: 0, to: 2)
        XCTAssertEqual(again.backgroundFileNames, ["01-b-sea.png", "02-a-sun.jpg", "03-c-moss.png"])
        // Removing the preferred picture names the first one left (a theme with pictures
        // keeps one named, so it still brings a wallpaper).
        again.removeBackground(at: 1)
        XCTAssertEqual(again.meta.wallpaper, "backgrounds/01-b-sea.png")
        XCTAssertEqual(again.preferredBackground?.lastPathComponent, "01-b-sea.png")

        ThemeDraft.prunePictures(paths: paths, keep: [])
        XCTAssertFalse(fm.entryExists(paths.studioPicturesDir(d.id)))
        XCTAssertTrue(fm.fileExists(atPath: t.backgrounds[0].path), "the saved theme has its own copies")
    }

    func testBundledThemesKeepTheirBackgroundNames() throws {
        let root = try XCTUnwrap(Resources.themesDir)
        for id in try FileManager.default.contentsOfDirectory(atPath: root.path) where !id.hasPrefix(".") {
            let d = try ThemeDraft(directory: root.appendingPathComponent(id), origin: .builtin)
            XCTAssertEqual(d.backgroundFileNames, d.backgrounds.map(\.lastPathComponent), id)
        }
    }

    // MARK: - palette from a picture

    func testExtractingAPaletteChangesOnlyUnlockedKeysAndKeepsTheMode() throws {
        var d = draft("#101418")
        d.locked = ["background", "accent"]
        let before = d
        // A teal picture with an orange corner.
        let pixels = (0..<400).map { i in i % 20 < 5 ? RGB(240, 140, 40) : RGB(20, 110, 120) }
        let (out, recipe) = try XCTUnwrap(d.extractingPalette(pixels: pixels))
        XCTAssertEqual(out["background"], "#101418")
        XCTAssertEqual(out["accent"], before["accent"])
        XCTAssertEqual(out.locked, before.locked)
        XCTAssertFalse(out.isLight)
        XCTAssertEqual(recipe.mode, .dark)
        XCTAssertNotEqual(out["foreground"], before["foreground"])
        XCTAssertEqual(out.meta, before.meta)
        XCTAssertFalse(out.changedKeys(from: before).isEmpty)
        // A white picture may make it light only when asked.
        let white = [RGB](repeating: RGB(250, 250, 248), count: 400)
        XCTAssertFalse(try XCTUnwrap(d.extractingPalette(pixels: white)).draft.isLight)
        var free = draft()
        free.locked = []
        XCTAssertTrue(try XCTUnwrap(free.extractingPalette(pixels: white, keepMode: false)).draft.isLight)
        XCTAssertNil(d.extractingPalette(pixels: []))
    }

    // MARK: - A/B compare

    func testDifferencesListChangedKeysMostDifferentFirst() throws {
        let a = draft()
        XCTAssertTrue(ThemeCompare.differences(a.palette, a.palette).isEmpty)
        XCTAssertEqual(ThemeCompare.meanDistance(a.palette, a.palette), 0)
        var b = a
        b.set("red", "#ff0000")
        b.set("blue", "#0000ff")
        let diffs = ThemeCompare.differences(a.palette, b.palette)
        let keys = Set(diffs.map(\.key))
        // The named keys and the ANSI colours derived from them.
        XCTAssertTrue(keys.isSuperset(of: ["red", "blue", "color1", "color4"]), "\(keys)")
        XCTAssertFalse(keys.contains("background"))
        XCTAssertEqual(diffs.map(\.distance), diffs.map(\.distance).sorted(by: >))
        XCTAssertEqual(diffs.first { $0.key == "red" }?.b, RGB(255, 0, 0))
        XCTAssertGreaterThan(ThemeCompare.meanDistance(a.palette, b.palette), 0)
    }

    // MARK: - history strip

    func testHistoryRecordsCoalescesAndRestores() throws {
        var d = draft()
        var h = DraftHistory()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(h.record(d, label: "Opened", at: t0))
        XCTAssertFalse(h.record(d, label: "Nothing", at: t0), "same values, no snapshot")
        d.set("accent", "#111111")
        h.record(d, label: "Change accent", at: t0.addingTimeInterval(10))
        d.set("accent", "#222222")
        h.record(d, label: "Change accent", at: t0.addingTimeInterval(11))
        XCTAssertEqual(h.items.count, 2, "a run of the same edit is one snapshot")
        XCTAssertEqual(h.items.last?.raw["accent"], "#222222")
        d.set("red", "#ff0000")
        d.locked = ["red"]
        h.record(d, label: "Change red", at: t0.addingTimeInterval(12))
        h.record(d, label: "Saved", at: t0.addingTimeInterval(13), saved: true)
        XCTAssertEqual(h.items.count, 3)
        XCTAssertTrue(h.items.last!.saved)
        XCTAssertEqual(h.items.last?.palette["red"], "#ff0000")

        // Restoring a snapshot gives its colours, locks and name back.
        var back = d
        DraftHistory.restore(h.items[0], into: &back)
        XCTAssertEqual(back.colors, h.items[0].colors)
        XCTAssertEqual(back.locked, [])
        XCTAssertEqual(back.palette, draft().palette)

        // Persisted beside the autosave and loaded again.
        try d.writeScratch(paths: paths, history: h)
        let dir = paths.studioDraftDir(d.id)
        let loaded = DraftHistory.load(from: dir)
        XCTAssertEqual(loaded.items, h.items)
        var l2 = loaded
        d.set("green", "#00ff00")
        l2.record(d, label: "Change green", at: t0.addingTimeInterval(30))
        XCTAssertEqual(Set(l2.items.map(\.id)).count, l2.items.count, "ids stay unique after loading")
        XCTAssertEqual(ThemeDraft.autosaved(paths: paths).map(\.id), [d.id], "the history file doesn't make a second draft")
        XCTAssertTrue(DraftHistory.load(from: home).items.isEmpty)
    }

    func testHistoryKeepsTheFirstAndSavedSnapshotsLongest() throws {
        var d = draft()
        var h = DraftHistory()
        h.limit = 5
        h.record(d, label: "Opened", at: Date(timeIntervalSince1970: 0))
        for i in 1...12 {
            d.set("accent", String(format: "#%06x", i * 4111))
            h.record(d, label: i == 3 ? "Saved" : "Edit \(i)", at: Date(timeIntervalSince1970: Double(i) * 100), saved: i == 3)
        }
        XCTAssertEqual(h.items.count, 5)
        XCTAssertEqual(h.items.first?.label, "Opened")
        XCTAssertTrue(h.items.contains { $0.saved })
        XCTAssertEqual(h.items.last?.label, "Edit 12")
    }
}
