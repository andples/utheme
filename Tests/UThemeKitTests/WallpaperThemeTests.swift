import Foundation
import XCTest
@testable import UThemeCore
import UThemeKit

final class WallpaperThemeTests: XCTestCase {
    /// A picture made of colour patches, by share of the area.
    private func picture(_ parts: [(RGB, Int)]) -> [RGB] {
        parts.flatMap { Array(repeating: $0.0, count: $0.1) }
    }

    func testDarkNightSkyWithAnOrangeMoonGetsADarkThemeWithAnOrangeAccent() throws {
        let pixels = picture([(RGB(0x0f, 0x17, 0x2a), 8000), (RGB(0x1e, 0x29, 0x4b), 3000), (RGB(0xf5, 0x9e, 0x0b), 600)])
        let a = try XCTUnwrap(WallpaperTheme.analyze(pixels: pixels))
        let r = WallpaperTheme.recipe(a)
        XCTAssertEqual(r.mode, .dark)
        XCTAssertLessThan(hueDistance(r.accent.oklch.h, RGB(0xf5, 0x9e, 0x0b).oklch.h), 15,
                          "a small vivid patch beats a big dull one for the accent")
        let bg = ThemeGenerator.palette(r).background.oklch
        XCTAssertLessThan(hueDistance(bg.h, RGB(0x0f, 0x17, 0x2a).oklch.h), 30, "the background takes the sky's hue")
    }

    func testBrightPastelPictureGetsALightTheme() throws {
        let pixels = picture([(RGB(0xfd, 0xf2, 0xf8), 9000), (RGB(0xbf, 0xdb, 0xfe), 2000), (RGB(0xdb, 0x27, 0x77), 500)])
        let r = WallpaperTheme.recipe(try XCTUnwrap(WallpaperTheme.analyze(pixels: pixels)))
        XCTAssertEqual(r.mode, .light)
        XCTAssertEqual(WallpaperTheme.recipe(try XCTUnwrap(WallpaperTheme.analyze(pixels: pixels)), mode: .dark).mode, .dark,
                       "auto mode can ask for the other one")
    }

    func testGreyPictureStillMakesAReadableQuietTheme() throws {
        let pixels = picture([(RGB(0x30, 0x30, 0x30), 5000), (RGB(0x80, 0x80, 0x80), 3000), (RGB(0xd0, 0xd0, 0xd0), 2000)])
        let a = try XCTUnwrap(WallpaperTheme.analyze(pixels: pixels))
        let r = WallpaperTheme.recipe(a)
        XCTAssertLessThanOrEqual(r.intensity, 0.15, "no colour in the picture, barely tinted background")
        let p = ThemeGenerator.palette(r)
        XCTAssertGreaterThanOrEqual(p.foreground.contrast(with: p.background), 7)
        XCTAssertGreaterThanOrEqual(p.accent.contrast(with: p.background), 3)
    }

    func testSaveWritesOneThemeWithThePictureAndSkipsAnUnchangedOne() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("wp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = Engine(paths: Paths(home: home))
        let image = home.appendingPathComponent("Pictures/sunset.png")
        try FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4e, 0x47]).write(to: image)
        let pixels = picture([(RGB(0x2a, 0x10, 0x30), 5000), (RGB(0xff, 0x70, 0x40), 800)])

        XCTAssertTrue(try engine.makeWallpaperTheme(image: image, pixels: pixels))
        let t = try XCTUnwrap(engine.library.theme(WallpaperTheme.themeID))
        XCTAssertEqual(t.backgrounds.count, 1)
        XCTAssertEqual(t.origin, .user)
        XCTAssertTrue(WallpaperTheme.isUthemeImage(t.backgrounds[0], paths: engine.paths, library: engine.library),
                      "applying it sets a picture utheme owns, which the watcher must ignore")
        XCTAssertFalse(WallpaperTheme.isUthemeImage(image, paths: engine.paths, library: engine.library))

        XCTAssertFalse(try engine.makeWallpaperTheme(image: image, pixels: pixels), "same picture: nothing to do")
        XCTAssertTrue(try engine.makeWallpaperTheme(image: image, pixels: pixels, mode: .light), "new mode: remade")
        XCTAssertTrue(engine.library.theme(WallpaperTheme.themeID)?.isLight ?? false)
        XCTAssertEqual(engine.library.theme(WallpaperTheme.themeID)?.backgrounds.count, 1, "the old picture is replaced")
    }
}
