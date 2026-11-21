import XCTest
@testable import UThemeCore
import UThemeKit

/// The platform seam (docs/LINUX.md): `platforms` in manifests, and each platform only
/// offering its own integrations.
final class PlatformTests: XCTestCase {
    var home: URL!
    var paths: Paths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-test-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func writeManifest(_ id: String, _ extra: String, in dir: URL) throws -> URL {
        let d = dir.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try "id = \"\(id)\"\nname = \"\(id)\"\n\(extra)".write(to: d.appendingPathComponent("adapter.toml"), atomically: true, encoding: .utf8)
        return d
    }

    func testManifestPlatformsDefaultToBoth() throws {
        let dir = home.appendingPathComponent("m")
        let both = try ManifestAdapter(directory: writeManifest("both", "", in: dir))
        XCTAssertEqual(both.info.platforms, ["macos", "linux"])
        let mac = try ManifestAdapter(directory: writeManifest("maconly", "platforms = [\"macos\"]\n", in: dir))
        XCTAssertEqual(mac.info.platforms, ["macos"])
        let linux = try ManifestAdapter(directory: writeManifest("linuxonly", "platforms = [\"linux\"]\n", in: dir))
        XCTAssertEqual(linux.info.platforms, ["linux"])
    }

    func testRunnerPicksThePlatform() {
        XCTAssertEqual(Platforms.native(for: FakeSystem(mac: true)).id, "macos")
        XCTAssertEqual(Platforms.native(for: FakeSystem(mac: false)).id, "linux")
        XCTAssertEqual(Engine(paths: paths, system: FakeSystem(mac: true)).platform.id, "macos")
        XCTAssertEqual(Engine(paths: paths, system: FakeSystem(mac: false)).platform.id, "linux")
    }

    func testEachPlatformOffersOnlyItsOwnIntegrations() throws {
        let macOnly: Set = ["macos-appearance", "macos-accent", "macos-wallpaper", "terminal-app",
                            "xcode", "iterm2", "sketchybar", "jankyborders", "peek"]
        let mac = Engine(paths: paths, system: FakeSystem(mac: true))
        let linux = Engine(paths: paths, system: FakeSystem(mac: false))
        let macIDs = Set(mac.adapters.map(\.info.id))
        let linuxIDs = Set(linux.adapters.map(\.info.id))

        XCTAssertTrue(macOnly.isSubset(of: macIDs), "missing on macOS: \(macOnly.subtracting(macIDs))")
        XCTAssertTrue(linuxIDs.isDisjoint(with: macOnly), "macOS-only on Linux: \(linuxIDs.intersection(macOnly))")
        XCTAssertTrue(mac.adapters.allSatisfy { $0.info.platforms.contains("macos") })
        XCTAssertTrue(linux.adapters.allSatisfy { $0.info.platforms.contains("linux") })
        // The shared ones are on both.
        for id in ["ghostty", "kitty", "neovim", "tmux", "vscode", "obsidian", "zen"] {
            XCTAssertTrue(macIDs.contains(id) && linuxIDs.contains(id), id)
        }
        XCTAssertEqual(macIDs.subtracting(linuxIDs), macOnly, "only the macOS-only ones differ")
    }

    func testUserManifestPlatformsAreRespected() throws {
        _ = try writeManifest("my-bar", "platforms = [\"linux\"]\n", in: paths.userAdaptersDir)
        XCTAssertNotNil(Engine(paths: paths, system: FakeSystem(mac: false)).adapter("my-bar"))
        XCTAssertNil(Engine(paths: paths, system: FakeSystem(mac: true)).adapter("my-bar"))
    }

    func testLinuxPlatformIsInert() throws {
        let p = LinuxPlatform()
        XCTAssertTrue(p.builtinAdapters.isEmpty)
        let sys = FakeSystem(mac: false)
        p.postColorChange(accent: true, sys)
        XCTAssertFalse(p.isDarkMode(sys))
        XCTAssertNotNil(p.setDarkMode(true, sys))
        XCTAssertNotNil(p.setWallpaper(home, sys))
        XCTAssertTrue(sys.commands.isEmpty, "the stub runs nothing")
        let e = Engine(paths: paths, system: sys)
        let theme = try XCTUnwrap(e.library.theme("nord"))
        XCTAssertTrue(p.expectedLook(for: theme, changing: ["macos-appearance", "macos-accent"]).isEmpty)
    }
}
