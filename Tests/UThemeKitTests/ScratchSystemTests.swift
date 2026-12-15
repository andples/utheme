import XCTest
@testable import UThemeCore
import UThemeKit

/// A scratch home (`UTHEME_HOME`) must leave the real desktop alone: wallpaper, light/dark,
/// accent and other macOS defaults, and running apps (TESTING.md §4).
final class ScratchSystemTests: XCTestCase {
    var home: URL!
    var paths: Paths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-scratch-\(UUID().uuidString.prefix(8))")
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

    /// Only reads may reach the real system from a scratch home.
    func assertOnlyReads(_ sys: FakeSystem, file: StaticString = #filePath, line: UInt = #line) {
        let writes = sys.commands.filter { !($0.first == "defaults" && ["read", "read-type"].contains($0[safe: 1] ?? "")) }
        XCTAssertEqual(writes, [], "commands that reached the real system", file: file, line: line)
    }

    func testScratchHomeIsDetected() {
        let real = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertTrue(Paths(home: real).isRealHome)
        XCTAssertTrue(Paths(home: URL(fileURLWithPath: real.path + "/")).isRealHome)
        XCTAssertFalse(paths.isRealHome)
        XCTAssertFalse(Paths(home: real.appendingPathComponent("scratch")).isRealHome)

        // With no runner passed in, a scratch home gets the faking one; tests passing their
        // own runner keep it.
        let e = Engine(paths: paths)
        XCTAssertTrue(e.isScratch)
        XCTAssertTrue(e.system is ScratchSystem)
        XCTAssertFalse(Engine(paths: paths, system: FakeSystem()).isScratch)
    }

    func testScratchHomeLeavesTheRealDesktopAlone() throws {
        let real = FakeSystem(binaries: ["ghostty", "tmux"], mac: true)
        real.running = ["tmux"]
        real.defaultsStore["-g|AppleAccentColor"] = "3"
        real.defaultsStore["-g|AppleInterfaceStyle"] = "Dark"
        let realDesktops = real.desktops
        let scratch = ScratchSystem(inner: real, paths: paths)
        let e = Engine(paths: paths, system: scratch)
        try write(".config/ghostty/config", "font-size = 14\n")
        for id in ["macos-accent", "macos-appearance", "macos-wallpaper", "ghostty", "tmux"] {
            try e.enable(id, applyNow: false)
        }
        try e.updateConfig { $0.chosenWallpapers = ["catppuccin-latte": "generated"] }

        let r = try e.apply("catppuccin-latte")
        assertOnlyReads(real)
        XCTAssertEqual(real.defaultsStore, ["-g|AppleAccentColor": "3", "-g|AppleInterfaceStyle": "Dark"])
        XCTAssertEqual(real.desktops, realDesktops)

        // Every integration still "worked", against the fakes, and says what it didn't do.
        for res in r.results { XCTAssertEqual(res.status, .ok, "\(res.id): \(res.message ?? "")") }
        func note(_ id: String) -> String { r.results.first { $0.id == id }?.notes.joined(separator: " | ") ?? "" }
        XCTAssertTrue(note("macos-accent").contains("scratch home"), note("macos-accent"))
        XCTAssertTrue(note("macos-accent").contains("defaults write -g AppleAccentColor"), note("macos-accent"))
        XCTAssertTrue(note("macos-appearance").contains("set appearance to light"), note("macos-appearance"))
        XCTAssertTrue(note("macos-wallpaper").contains("set the wallpaper"), note("macos-wallpaper"))
        XCTAssertTrue(note("ghostty").contains("signal ghostty"), note("ghostty"))
        XCTAssertTrue(note("tmux").contains("run tmux source-file"), note("tmux"))

        // The fakes moved; files inside the scratch home are written as usual.
        XCTAssertFalse(MacSystem.isDarkMode(scratch))
        XCTAssertNotEqual(scratch.run(["defaults", "read", "-g", "AppleAccentColor"]).stdout, "3\n")
        XCTAssertTrue(scratch.store.desktops.allSatisfy { $0.hasPrefix(paths.dataDir.path) }, "\(scratch.store.desktops)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.current.appendingPathComponent("ghostty.conf").path))
        XCTAssertTrue(try String(contentsOf: home.appendingPathComponent(".config/ghostty/config"), encoding: .utf8)
            .contains("utheme:ghostty"))

        // Turning them off restores the fakes, from the baselines read off the real system.
        for id in ["macos-accent", "macos-appearance", "macos-wallpaper", "ghostty"] {
            let notes = try e.disable(id)
            if id != "ghostty" { XCTAssertTrue(notes.contains { $0.contains("scratch home") }, "\(id): \(notes)") }
        }
        assertOnlyReads(real)
        XCTAssertEqual(real.defaultsStore, ["-g|AppleAccentColor": "3", "-g|AppleInterfaceStyle": "Dark"])
        XCTAssertEqual(scratch.run(["defaults", "read", "-g", "AppleAccentColor"]).stdout, "3\n")
        XCTAssertFalse(scratch.run(["defaults", "read", "-g", "AppleHighlightColor"]).ok)
        XCTAssertTrue(MacSystem.isDarkMode(scratch), (try? String(contentsOf: scratch.store.file, encoding: .utf8)) ?? "")
        XCTAssertEqual(scratch.store.desktops, ["/scratch/desktop.png"])
    }

    func testFakesLastAcrossRuns() {
        let a = ScratchSystem(inner: FakeSystem(mac: true), paths: paths)
        _ = a.run(["defaults", "write", "com.example", "k", "-bool", "true"])
        let b = ScratchSystem(inner: FakeSystem(mac: true), paths: paths)
        XCTAssertEqual(b.run(["defaults", "read", "com.example", "k"]).stdout, "1\n")
        XCTAssertEqual(b.run(["defaults", "read-type", "com.example", "k"]).stdout, "Type is boolean\n")
        XCTAssertTrue(b.run(["defaults", "delete", "com.example", "k"]).ok)
        XCTAssertFalse(a.run(["defaults", "read", "com.example", "k"]).ok)
    }

    func testOtherCommandsAreSkippedExceptSafeOnes() {
        let real = FakeSystem(mac: true)
        let s = ScratchSystem(inner: real, paths: paths)
        XCTAssertEqual(s.run(["pkill", "-USR2", "-a", "-x", "ghostty"]).status, 1) // "not running"
        XCTAssertTrue(s.run(["sketchybar", "--reload"]).ok)
        XCTAssertTrue(s.run(["osascript", "-e", "tell application \"Zed\" to activate"]).ok)
        MacSystem.postColorChange(s)
        _ = s.run(["git", "clone", "--depth", "1", "x", "/tmp/y"])
        XCTAssertEqual(real.commands, [["git", "clone", "--depth", "1", "x", "/tmp/y"]])
        XCTAssertEqual(s.skipped, ["signal ghostty (SIGUSR2)", "run sketchybar --reload", "run AppleScript",
                                   "notify apps of the colour change"])
        // A child shares the fakes but keeps its own list.
        let c = s.child()
        _ = c.run(["defaults", "write", "-g", "X", "-int", "1"])
        XCTAssertEqual(c.skipped, ["defaults write -g X -int 1"])
        XCTAssertEqual(s.run(["defaults", "read", "-g", "X"]).stdout, "1\n")
        XCTAssertEqual(s.drain().count, 4)
        XCTAssertEqual(s.skipped, [])
    }
}
