import XCTest
@testable import UThemeCore
import UThemeKit

final class TOMLTests: XCTestCase {
    func testParsesTheShapesUthemeUses() throws {
        let t = try TOML.parse(#"""
        # comment
        name = "Catppuccin \"Mocha\""   # trailing
        n = 1_000
        f = 0.35
        ok = true
        list = ["a", 'b',
          "c", # comment in array
        ]
        dotted.key = "x"
        inline = { a = 1, b = { c = "d" } }
        multi = """
        line1
        line2"""
        lit = '''C:\no\escape'''

        [native]
        neovim = { colorscheme = "catppuccin-mocha" }

        [[file]]
        template = "a.tpl"
        [[file]]
        template = "b.tpl"
        [file.extra]
        x = 1
        """#)
        XCTAssertEqual(t["name"]?.string, "Catppuccin \"Mocha\"")
        XCTAssertEqual(t["n"]?.int, 1000)
        XCTAssertEqual(t["f"]?.double, 0.35)
        XCTAssertEqual(t["ok"]?.bool, true)
        XCTAssertEqual(t["list"]?.stringArray, ["a", "b", "c"])
        XCTAssertEqual(t.lookup("dotted.key")?.string, "x")
        XCTAssertEqual(t.lookup("inline.b.c")?.string, "d")
        XCTAssertEqual(t["multi"]?.string, "line1\nline2")
        XCTAssertEqual(t["lit"]?.string, "C:\\no\\escape")
        XCTAssertEqual(t.lookup("native.neovim.colorscheme")?.string, "catppuccin-mocha")
        XCTAssertEqual(t["file"]?.array?.count, 2)
        XCTAssertEqual(t["file"]?.array?[1]["template"]?.string, "b.tpl")
        XCTAssertEqual(t["file"]?.array?[1].lookup("extra.x")?.int, 1)
    }

    func testRejectsBrokenTOMLWithALineNumber() {
        XCTAssertThrowsError(try TOML.parse("a = 1\nb = \"open\n")) { e in
            XCTAssertTrue("\(e)".contains("line 2"), "\(e)")
        }
        XCTAssertThrowsError(try TOML.parse("a = 1\na = 2\n"))
        XCTAssertThrowsError(try TOML.parse("[t]\n[t]\n"))
    }

    func testEveryBundledManifestAndThemeParses() throws {
        let adapters = ManifestAdapter.loadAll(from: try XCTUnwrap(Resources.adaptersDir))
        XCTAssertEqual(adapters.problems, [])
        XCTAssertGreaterThanOrEqual(adapters.adapters.count, 17)
        let lib = ThemeLibrary.load(paths: Paths(home: FileManager.default.temporaryDirectory.appendingPathComponent("none")), config: Config())
        XCTAssertEqual(lib.problems, [])
        let folders = try FileManager.default.contentsOfDirectory(atPath: try XCTUnwrap(Resources.themesDir).path).filter { !$0.hasPrefix(".") }
        XCTAssertEqual(lib.themes.count, folders.count)
        XCTAssertGreaterThan(lib.themes.count, 300)
        XCTAssertEqual(lib.theme("catppuccin")?.name, "Catppuccin Mocha")
        XCTAssertEqual(lib.theme("catppuccin")?.meta.native["vscode.theme"], "Catppuccin Mocha")
        XCTAssertEqual(lib.theme("catppuccin")?.meta.native["neovim.colorscheme"], "catppuccin-mocha")
        XCTAssertEqual(lib.partner(of: lib.theme("catppuccin")!)?.id, "catppuccin-latte")
        XCTAssertEqual(lib.theme("Tokyo Night")?.id, "tokyo-night")
    }
}

final class MarkerBlockTests: XCTestCase {
    func testInstallIsIdempotentAndRemoveRestoresExactly() {
        let original = "font-size = 14\ntheme = Dracula\n"
        let once = MarkerBlock.install(original, id: "ghostty", body: ["config-file = \"/x\""], comment: "#", position: .end)
        XCTAssertTrue(once.hasPrefix(original))
        XCTAssertTrue(once.contains("config-file = \"/x\""))
        let twice = MarkerBlock.install(once, id: "ghostty", body: ["config-file = \"/x\""], comment: "#", position: .end)
        XCTAssertEqual(once, twice)
        XCTAssertEqual(MarkerBlock.remove(once, id: "ghostty"), original)
    }

    func testReplacesBodyInPlace() {
        let a = MarkerBlock.install("x\n", id: "t", body: ["one"], comment: "#", position: .end)
        let b = MarkerBlock.install(a + "y\n", id: "t", body: ["two"], comment: "#", position: .end)
        XCTAssertEqual(MarkerBlock.body(b, id: "t"), ["two"])
        XCTAssertTrue(b.hasSuffix("y\n"))
    }

    func testStartPositionKeepsShebang() {
        let s = "#!/bin/bash\necho hi\n"
        let out = MarkerBlock.install(s, id: "sb", body: [". x"], comment: "#", position: .start)
        XCTAssertTrue(out.hasPrefix("#!/bin/bash\n# >>> utheme:sb"))
        XCTAssertEqual(MarkerBlock.remove(out, id: "sb"), s)
    }

    func testTomlTableInsertsUnderExistingHeader() {
        let s = "[window]\nopacity = 0.9\n\n[general]\nlive_config_reload = true\n"
        let out = MarkerBlock.install(s, id: "alacritty", body: ["import = [\"/x.toml\"]"], comment: "#", position: .tomlTable("general"))
        let t = try? TOML.parse(out)
        XCTAssertEqual(t?.lookup("general.import")?.stringArray, ["/x.toml"])
        XCTAssertEqual(t?.lookup("general.live_config_reload")?.bool, true)
        XCTAssertEqual(MarkerBlock.remove(out, id: "alacritty"), s)
    }

    func testTomlTableCreatesHeaderInsideBlockWhenMissing() throws {
        let s = "[window]\nopacity = 0.9\n"
        let out = MarkerBlock.install(s, id: "alacritty", body: ["import = [\"/x.toml\"]"], comment: "#", position: .tomlTable("general"))
        XCTAssertEqual(try TOML.parse(out).lookup("general.import")?.stringArray, ["/x.toml"])
        XCTAssertEqual(try TOML.parse(out).lookup("window.opacity")?.double, 0.9)
        XCTAssertEqual(MarkerBlock.remove(out, id: "alacritty"), s)
        // Re-installing keeps the header we created.
        let again = MarkerBlock.install(out, id: "alacritty", body: ["import = [\"/y.toml\"]"], comment: "#", position: .tomlTable("general"))
        XCTAssertEqual(try TOML.parse(again).lookup("general.import")?.stringArray, ["/y.toml"])
    }

    func testNoFinalNewlineAndWhitespaceLinesSurvive() {
        for s in ["x", "  ", "a\n\n", "\n", "a\n  ", "[general]\nx = 1"] {
            for pos in [HookPosition.end, .start, .tomlTable("general")] {
                let out = MarkerBlock.install(s, id: "t", body: ["b"], comment: "#", position: pos)
                XCTAssertEqual(MarkerBlock.remove(out, id: "t"), s, "\(s.debugDescription) \(pos)")
                let again = MarkerBlock.install(out, id: "t", body: ["c"], comment: "#", position: pos)
                XCTAssertEqual(MarkerBlock.remove(again, id: "t"), s, "reinstall \(s.debugDescription) \(pos)")
            }
            XCTAssertEqual(KeyLineEdit.remove(KeyLineEdit.set(s, key: "theme", rawValue: "\"u\""), key: "theme"), s, s.debugDescription)
        }
    }

    func testEmptyFile() {
        let out = MarkerBlock.install("", id: "z", body: ["a"], comment: "#", position: .end)
        XCTAssertEqual(MarkerBlock.body(out, id: "z"), ["a"])
        XCTAssertEqual(MarkerBlock.remove(out, id: "z"), "")
    }
}

final class JSONCTests: XCTestCase {
    let vscode = """
    // VS Code settings
    {
        "editor.fontSize": 14, // comment with "quotes": and {braces}
        /* block
           comment */
        "workbench.colorTheme": "Default Dark Modern",
        "nested": { "workbench.colorTheme": "inner", "a": [1, 2, {"b": "}"}] },
        "trailing": true,
    }

    """

    func testReplacesOnlyTheValue() throws {
        let out = try JSONCEdit.set(vscode, key: "workbench.colorTheme", rawValue: "\"utheme\"")
        XCTAssertEqual(out, vscode.replacingOccurrences(of: "\"Default Dark Modern\"", with: "\"utheme\""))
        XCTAssertEqual(JSONCEdit.get(out, key: "workbench.colorTheme"), "\"utheme\"")
        XCTAssertEqual(JSONCEdit.get(out, key: "nested"), "{ \"workbench.colorTheme\": \"inner\", \"a\": [1, 2, {\"b\": \"}\"}] }")
    }

    func testInsertsAndRemovesAMissingKey() throws {
        let out = try JSONCEdit.set(vscode, key: "theme", rawValue: "\"custom:utheme\"")
        XCTAssertEqual(JSONCEdit.get(out, key: "theme"), "\"custom:utheme\"")
        XCTAssertTrue(out.contains("\n    \"theme\": \"custom:utheme\","))
        XCTAssertEqual(try JSONCEdit.remove(out, key: "theme"), vscode)
    }

    func testEmptyAndMinimalFiles() throws {
        let a = try JSONCEdit.set("", key: "theme", rawValue: "\"x\"")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(a.utf8)) as? [String: String], ["theme": "x"])
        let b = try JSONCEdit.set("{}", key: "theme", rawValue: "\"x\"")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(b.utf8)) as? [String: String], ["theme": "x"])
        let c = try JSONCEdit.set("{\n  \"a\": 1\n}\n", key: "b", rawValue: "2")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(c.utf8)) as? [String: Int], ["a": 1, "b": 2])
        XCTAssertEqual(try JSONCEdit.remove(c, key: "b"), "{\n  \"a\": 1\n}\n")
        XCTAssertEqual(try JSONCEdit.remove("{\n  \"a\": 1,\n  \"b\": 2\n}\n", key: "b"), "{\n  \"a\": 1\n}\n")
    }

    func testRejectsNonObjects() {
        XCTAssertThrowsError(try JSONCEdit.set("[1,2]", key: "a", rawValue: "1"))
    }
}

final class KeyLineTests: XCTestCase {
    func testTopLevelOnly() {
        let s = "# helix\ntheme = \"onedark\" # mine\n\n[editor]\ntheme = \"no\"\n"
        XCTAssertEqual(KeyLineEdit.get(s, key: "theme"), "\"onedark\"")
        let out = KeyLineEdit.set(s, key: "theme", rawValue: "\"utheme\"")
        XCTAssertEqual(out, "# helix\ntheme = \"utheme\" # mine\n\n[editor]\ntheme = \"no\"\n")
    }

    func testInsertsBeforeFirstTable() throws {
        let s = "[editor]\nline-number = \"relative\"\n"
        let out = KeyLineEdit.set(s, key: "theme", rawValue: "\"utheme\"")
        XCTAssertEqual(try TOML.parse(out)["theme"]?.string, "utheme")
        XCTAssertEqual(try TOML.parse(out).lookup("editor.line-number")?.string, "relative")
        XCTAssertEqual(KeyLineEdit.remove(out, key: "theme"), s)
    }

    func testDoesNotMatchPrefixKeys() {
        let s = "theme_dir = \"x\"\n"
        XCTAssertNil(KeyLineEdit.get(s, key: "theme"))
    }
}

final class TemplateTests: XCTestCase {
    func testExtensionsAndConditionals() {
        let p = Palette.resolve(colorsToml: "background = \"#1e1e2e\"\nforeground = \"#cdd6f4\"\naccent = \"#89b4fa\"\nred = \"#f38ba8\"\n")
        let r = TemplateRenderer(palette: p, context: ["native.vscode.theme": "Catppuccin \"Mocha\"", "theme.name": "X"])
        XCTAssertEqual(r.render("{{ accent_argb }}"), "ff89b4fa")
        XCTAssertEqual(r.render("{{ accent_sgr }}"), "38;2;137;180;250")
        XCTAssertEqual(r.render("{{ accent_sgrbg }}"), "48;2;137;180;250")
        XCTAssertEqual(r.render("{{ background_float }}"), "0.117647 0.117647 0.180392")
        XCTAssertEqual(r.render("{{ native.vscode.theme_json }}"), "\"Catppuccin \\\"Mocha\\\"\"")
        XCTAssertEqual(r.render("{{#if native.vscode.theme}}yes{{else}}no{{/if}}"), "yes")
        XCTAssertEqual(r.render("{{#if native.zed}}yes{{else}}no{{/if}}"), "no")
        XCTAssertEqual(r.render("{{#if !native.zed}}a{{#if theme.name}}b{{/if}}{{/if}}c"), "abc")
        XCTAssertEqual(r.render("{{ unknown }} {{accent}}"), "{{ unknown }} {{accent}}")
        XCTAssertEqual(r.render("{{ {{ accent }}"), "{{ #89b4fa")
    }
}
