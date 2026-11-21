import XCTest
@testable import UThemeCore
import UThemeKit

final class GeneratorTests: XCTestCase {
    func testEveryHueAndModeIsReadable() {
        for mode in ThemeRecipe.Mode.allCases {
            for hue in stride(from: 0.0, to: 360, by: 15) {
                for intensity in [0.0, 0.5, 1.0] {
                    let accent = RGB(oklch: OKLCH(L: 0.7, C: 0.15, h: hue))
                    let p = ThemeGenerator.palette(ThemeRecipe(accent: accent, mode: mode, intensity: intensity))
                    let bg = p.background
                    XCTAssertGreaterThanOrEqual(p.foreground.contrast(with: bg), 7, "fg \(mode) \(hue) \(intensity)")
                    for k in ["red", "green", "yellow", "blue", "magenta", "cyan", "accent"] {
                        XCTAssertGreaterThanOrEqual(p.rgb(k).contrast(with: bg), 3.4, "\(k) \(mode) \(hue) \(intensity)")
                    }
                    XCTAssertEqual(p.isLight, mode == .light)
                    XCTAssertEqual(bg.luminance > 0.4, mode == .light)
                }
            }
        }
    }

    func testAccentHueIsKept() {
        let accent = RGB(hex: "#e06c75")!
        let p = ThemeGenerator.palette(ThemeRecipe(accent: accent))
        XCTAssertLessThan(hueDistance(p.accent.oklch.h, accent.oklch.h), 6)
    }

    func testSaveWritesAnOmarchyCompatibleTheme() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-gen-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = Paths(home: home)
        let id = try ThemeGenerator.save(ThemeRecipe(accent: RGB(hex: "#7aa2f7")!, name: "Ocean Night"), paths: paths)
        XCTAssertEqual(id, "ocean-night")
        let id2 = try ThemeGenerator.save(ThemeRecipe(accent: RGB(hex: "#7aa2f7")!, name: "Ocean Night"), paths: paths)
        XCTAssertEqual(id2, "ocean-night-2")
        let theme = try Theme.load(from: paths.userThemesDir.appendingPathComponent(id), origin: .user)
        XCTAssertEqual(theme.name, "Ocean Night")
        XCTAssertEqual(ThemeCheck.warnings(theme.palette), [])
        // Every key a template might need resolves to a real colour.
        for k in ["color0", "color8", "color15", "brown", "selection_foreground", "cursor", "dark_background"] {
            XCTAssertNotNil(theme.palette.color(k), k)
        }
    }

    func testDominantColorsFindsTheBlocks() {
        var px: [RGB] = []
        px += Array(repeating: RGB(10, 20, 60), count: 6000)
        px += Array(repeating: RGB(240, 120, 40), count: 3000)
        px += Array(repeating: RGB(30, 200, 120), count: 1000)
        let d = ThemeGenerator.dominantColors(pixels: px, k: 3)
        XCTAssertEqual(d.count, 3)
        XCTAssertLessThan(d[0].distance(to: RGB(10, 20, 60)), 0.02)
        let r = ThemeGenerator.recipe(fromDominant: d, name: "Img")
        XCTAssertEqual(r.mode, .dark)
        XCTAssertLessThan(r.accent.distance(to: RGB(240, 120, 40)), 0.05)
    }

    func testBuiltinThemesPassBasicChecks() {
        let lib = ThemeLibrary.load(paths: Paths(home: FileManager.default.temporaryDirectory.appendingPathComponent("none")), config: Config())
        for t in lib.themes {
            XCTAssertNotNil(t.palette.color("background"), t.id)
            XCTAssertNotNil(t.palette.color("foreground"), t.id)
            XCTAssertGreaterThan(t.palette.foreground.contrast(with: t.palette.background), 3, t.id)
        }
    }

    func testNearestAccent() {
        XCTAssertEqual(MacSystem.nearestAccent(to: RGB(hex: "#7aa2f7")!).name, "blue")
        XCTAssertEqual(MacSystem.nearestAccent(to: RGB(hex: "#f38ba8")!).name, "pink")
        XCTAssertEqual(MacSystem.nearestAccent(to: RGB(hex: "#a6e3a1")!).name, "green")
        XCTAssertEqual(MacSystem.nearestAccent(to: RGB(hex: "#888888")!).name, "graphite")
        XCTAssertEqual(MacSystem.nearestAccent(to: RGB(hex: "#cba6f7")!).name, "purple")
        XCTAssertEqual(MacSystem.nearestAccent(to: RGB(hex: "#fe8019")!).name, "orange")
    }
}

final class PNGTests: XCTestCase {
    func testWallpaperIsAValidPNG() throws {
        let lib = ThemeLibrary.load(paths: Paths(home: FileManager.default.temporaryDirectory.appendingPathComponent("none")), config: Config())
        let data = WallpaperGenerator.png(for: try XCTUnwrap(lib.theme("tokyo-night")).palette)
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        XCTAssertEqual(PNG.crc32(Array("IEND".utf8)), 0xae426082)
        XCTAssertEqual(Array(data.suffix(12)), [0, 0, 0, 0, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82])
        let raw = (WallpaperGenerator.width * 3 + 1) * WallpaperGenerator.height
        let blocks = (raw + 65534) / 65535
        let expected = 8 + 25 + (12 + 2 + raw + 5 * blocks + 4) + 12
        XCTAssertEqual(data.count, expected)
    }
}

final class ImporterTests: XCTestCase {
    var home: URL!
    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-imp-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    func testBase16() throws {
        let yaml = """
        system: "base16"
        name: "Ocean Test"
        variant: "dark"
        palette:
          base00: "2b303b"
          base01: "343d46"
          base02: "4f5b66"
          base03: "65737e"
          base04: "a7adba"
          base05: "c0c5ce"
          base06: "dfe1e8"
          base07: "eff1f5"
          base08: "bf616a"
          base09: "d08770"
          base0A: "ebcb8b"
          base0B: "a3be8c"
          base0C: "96b5b4"
          base0D: "8fa1b3"
          base0E: "b48ead"
          base0F: "ab7967"
        """
        let f = home.appendingPathComponent("ocean.yaml")
        try yaml.write(to: f, atomically: true, encoding: .utf8)
        let paths = Paths(home: home)
        let r = try Importer.importTheme(f.path, paths: paths, system: FakeSystem())
        XCTAssertEqual(r.id, "ocean-test")
        let t = try Theme.load(from: paths.userThemesDir.appendingPathComponent(r.id), origin: .user)
        XCTAssertEqual(t.palette["background"], "#2b303b")
        XCTAssertEqual(t.palette["red"], "#bf616a")
        XCTAssertEqual(t.palette["accent"], "#8fa1b3")
        XCTAssertEqual(t.name, "Ocean Test")
    }

    func testGhosttyThemeFile() throws {
        var text = "background = 1a1b26\nforeground = c0caf5\n"
        for i in 0..<16 { text += "palette = \(i)=#\(String(format: "%02x", i * 10))2030\n" }
        let f = home.appendingPathComponent("Night")
        try text.write(to: f, atomically: true, encoding: .utf8)
        let r = try Importer.importTheme(f.path, paths: Paths(home: home), system: FakeSystem())
        let t = try Theme.load(from: Paths(home: home).userThemesDir.appendingPathComponent(r.id), origin: .user)
        XCTAssertEqual(t.palette["background"], "#1a1b26")
        XCTAssertEqual(t.palette["red"], "#0a2030")
        XCTAssertEqual(t.palette["bright_cyan"], "#8c2030")
    }

    func testFolderImportDropsCode() throws {
        let src = home.appendingPathComponent("omarchy-sunset-theme")
        try FileManager.default.createDirectory(at: src.appendingPathComponent("backgrounds"), withIntermediateDirectories: true)
        try "background = \"#101010\"\nforeground = \"#eeeeee\"\n".write(to: src.appendingPathComponent("colors.toml"), atomically: true, encoding: .utf8)
        for f in ["neovim.lua", "ghostty.conf", "hyprland.lua", "install.sh", "btop.theme"] {
            try "x".write(to: src.appendingPathComponent(f), atomically: true, encoding: .utf8)
        }
        try Data([0x89]).write(to: src.appendingPathComponent("backgrounds/1.png"))
        try "#!/bin/sh".write(to: src.appendingPathComponent("backgrounds/evil.sh"), atomically: true, encoding: .utf8)
        let r = try Importer.importTheme(src.path, paths: Paths(home: home), system: FakeSystem(), id: "sunset")
        XCTAssertEqual(r.dropped, ["backgrounds/evil.sh", "ghostty.conf", "hyprland.lua", "install.sh", "neovim.lua"])
        let dest = Paths(home: home).userThemesDir.appendingPathComponent("sunset")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("btop.theme").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("backgrounds/1.png").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("neovim.lua").path))
    }

    func testRepoIDs() {
        XCTAssertEqual(Importer.repoID("https://github.com/x/omarchy-sunset-theme.git"), "sunset")
        XCTAssertEqual(Importer.repoID("https://github.com/x/Neon"), "neon")
    }

    func testExport() {
        let lib = ThemeLibrary.load(paths: Paths(home: home), config: Config())
        let t = lib.theme("nord")!
        XCTAssertEqual(Exporter.export(t, format: "slack").split(separator: ",").count, 4)
        XCTAssertTrue(Exporter.export(t, format: "base16").contains("base0F"))
    }
}
