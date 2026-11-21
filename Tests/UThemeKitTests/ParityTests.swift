import XCTest
@testable import UThemeCore
import UThemeKit

/// utheme must produce exactly what Omarchy produces: the fixtures were
/// generated on an Omarchy machine by `omarchy-theme-color --all` and
/// `omarchy-theme-set-templates` (see scripts/make-parity-fixtures.sh).
final class ParityTests: XCTestCase {
    var fixtures: URL { Bundle.module.resourceURL!.appendingPathComponent("Fixtures/omarchy") }

    func testResolvedPaletteMatchesOmarchyForEveryBuiltinTheme() throws {
        let themes = try XCTUnwrap(Resources.themesDir)
        let files = try FileManager.default.contentsOfDirectory(atPath: fixtures.appendingPathComponent("resolved").path)
        XCTAssertEqual(files.count, 22)
        for f in files {
            let id = String(f.dropLast(4))
            let expected = try String(contentsOf: fixtures.appendingPathComponent("resolved/\(f)"), encoding: .utf8)
            let dir = themes.appendingPathComponent(id)
            let text = try String(contentsOf: dir.appendingPathComponent("colors.toml"), encoding: .utf8)
            let light = FileManager.default.fileExists(atPath: dir.appendingPathComponent("light.mode").path)
            let got = Palette.resolve(colorsToml: text, lightModeFile: light).omarchyListing
            XCTAssertEqual(got, expected, "palette mismatch for \(id)")
        }
    }

    func testResolvedPaletteMatchesOmarchyForEdgeCases() throws {
        for name in ["legacy", "short-light", "ansi-only"] {
            let text = try String(contentsOf: fixtures.appendingPathComponent("edge/\(name).toml"), encoding: .utf8)
            let expected = try String(contentsOf: fixtures.appendingPathComponent("edge/\(name).tsv"), encoding: .utf8)
            XCTAssertEqual(Palette.resolve(colorsToml: text).omarchyListing, expected, "edge case \(name)")
        }
    }

    func testCRLFColorsFileParsesLikeLF() {
        // bash's `read` splits on "\n" and leaves the "\r"; quoted values are unaffected.
        let lf = "background = \"#101010\"\nforeground = \"#eeeeee\"\nmode = dark\n"
        let crlf = lf.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(Palette.resolve(colorsToml: crlf), Palette.resolve(colorsToml: lf))
        XCTAssertEqual(splitLines("a\r\nb\nc"), ["a\r", "b", "c"])
    }

    func testTemplatesRenderByteForByteLikeOmarchy() throws {
        let adapters = try XCTUnwrap(Resources.adaptersDir)
        let templates: [String: URL] = [
            "ghostty.conf": adapters.appendingPathComponent("ghostty/ghostty.conf.tpl"),
            "kitty.conf": adapters.appendingPathComponent("kitty/kitty.conf.tpl"),
            "alacritty.toml": adapters.appendingPathComponent("alacritty/alacritty.toml.tpl"),
            "helix.toml": adapters.appendingPathComponent("helix/helix.toml.tpl"),
            "btop.theme": adapters.appendingPathComponent("btop/btop.theme.tpl"),
            "vscode-theme.json": adapters.appendingPathComponent("vscode/vscode-theme.json.tpl"),
            "obsidian.css": adapters.appendingPathComponent("obsidian/obsidian.css.tpl"),
            "claude.json": adapters.appendingPathComponent("claude-code/claude.json.tpl"),
            "forms.txt": Bundle.module.resourceURL!.appendingPathComponent("Fixtures/forms.txt.tpl"),
        ]
        let rendered = fixtures.appendingPathComponent("rendered")
        var checked = 0
        for theme in try FileManager.default.contentsOfDirectory(atPath: rendered.path) {
            let text = try String(contentsOf: Resources.themesDir!.appendingPathComponent("\(theme)/colors.toml"), encoding: .utf8)
            let r = TemplateRenderer(palette: Palette.resolve(colorsToml: text))
            for (out, tpl) in templates {
                let expectedURL = rendered.appendingPathComponent("\(theme)/\(out)")
                guard var expected = try? String(contentsOf: expectedURL, encoding: .utf8) else { continue }
                if out == "claude.json" { expected = expected.replacingOccurrences(of: "\"name\": \"Omarchy\"", with: "\"name\": \"utheme\"") }
                let got = r.render(try String(contentsOf: tpl, encoding: .utf8))
                XCTAssertEqual(got, expected, "\(theme)/\(out) differs from Omarchy's render")
                checked += 1
            }
        }
        XCTAssertEqual(checked, 22 * 9)
    }
}
