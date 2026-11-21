import XCTest
@testable import UThemeCore
@testable import UThemeMac
import UThemeKit

/// utheme must never wipe or damage anyone's settings. These tests try hard to make it.
final class SafetyTests: XCTestCase {
    var home: URL!
    var paths: Paths!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("utheme-safe-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        paths = Paths(home: home)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    func write(_ rel: String, _ text: String) throws {
        let u = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
    }
    func read(_ rel: String) -> String? { try? String(contentsOf: home.appendingPathComponent(rel), encoding: .utf8) }
    func exists(_ rel: String) -> Bool { FileManager.default.entryExists(home.appendingPathComponent(rel)) }

    // MARK: the guard itself

    func testGuardRejectsAnEditThatDropsUserLines() {
        let old = "font-size = 14\ntheme = Dracula\n"
        // A buggy hook install that also lost a line.
        let bad = "font-size = 14\n# >>> utheme:g >>> x\nconfig-file = a\n# <<< utheme:g <<<\n"
        XCTAssertThrowsError(try EditGuard.verify(old, bad, .hookInstall(id: "g")))
        // A buggy hook removal that took a user line with it.
        let installed = MarkerBlock.install(old, id: "g", body: ["a"], comment: "#", position: .end)
        XCTAssertThrowsError(try EditGuard.verify(installed, "font-size = 14\n", .hookRemove(id: "g")))
        XCTAssertNoThrow(try EditGuard.verify(installed, MarkerBlock.remove(installed, id: "g"), .hookRemove(id: "g")))
        // A key edit that touched another key.
        XCTAssertThrowsError(try EditGuard.verify("theme = \"a\"\nscrolloff = 5\n", "theme = \"b\"\n", .key("theme", .toml)))
        XCTAssertNoThrow(try EditGuard.verify("theme = \"a\"\nscrolloff = 5\n", "theme = \"b\"\nscrolloff = 5\n", .key("theme", .toml)))
    }

    func testGuardRejectsJSONEditsThatChangeOtherSettings() {
        let old = "{\n  // keep me\n  \"a\": 1,\n  \"workbench.colorTheme\": \"x\",\n  \"b\": [1, 2]\n}\n"
        XCTAssertNoThrow(try EditGuard.verify(old, try JSONCEdit.set(old, key: "workbench.colorTheme", rawValue: "\"y\""),
                                             .key("workbench.colorTheme", .jsonc)))
        let changedOther = old.replacingOccurrences(of: "\"a\": 1", with: "\"a\": 2").replacingOccurrences(of: "\"x\"", with: "\"y\"")
        XCTAssertThrowsError(try EditGuard.verify(old, changedOther, .key("workbench.colorTheme", .jsonc)))
        let droppedComment = old.replacingOccurrences(of: "  // keep me\n", with: "")
        XCTAssertThrowsError(try EditGuard.verify(old, droppedComment, .key("workbench.colorTheme", .jsonc)))
        let droppedKey = "{\n  // keep me\n  \"workbench.colorTheme\": \"y\"\n}\n"
        XCTAssertThrowsError(try EditGuard.verify(old, droppedKey, .key("workbench.colorTheme", .jsonc)))
        XCTAssertThrowsError(try EditGuard.verify(old, "{ broken", .key("workbench.colorTheme", .jsonc)))
    }

    func testRefusesBinaryHugeAndChangingFiles() throws {
        let backups = home.appendingPathComponent("b")
        try Data([0x41, 0, 0x42]).write(to: home.appendingPathComponent("bin"))
        XCTAssertThrowsError(try UserFiles.edit(home.appendingPathComponent("bin"), kind: .hookInstall(id: "x"), create: false, backups: backups) { $0 + "x" })
        try Data(repeating: 0x41, count: EditGuard.maxBytes + 1).write(to: home.appendingPathComponent("big"))
        XCTAssertThrowsError(try UserFiles.edit(home.appendingPathComponent("big"), kind: .hookInstall(id: "x"), create: false, backups: backups) { $0 })
        // The file changes while utheme is computing its edit: utheme backs off.
        try write("conf", "a = 1\n")
        let url = home.appendingPathComponent("conf")
        XCTAssertThrowsError(try UserFiles.edit(url, kind: .hookInstall(id: "x"), create: false, backups: backups) { t in
            try? Data("a = 1\nuser = typed this\n".utf8).write(to: url)
            return MarkerBlock.install(t, id: "x", body: ["b"], comment: "#", position: .end)
        })
        XCTAssertEqual(read("conf"), "a = 1\nuser = typed this\n")
    }

    func testEveryEditIsBackedUp() throws {
        try write(".config/kitty/kitty.conf", "font_size 13\n")
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["kitty"]))
        try e.apply("nord")
        try e.enable("kitty")
        try e.disable("kitty")
        let backups = try FileManager.default.contentsOfDirectory(atPath: paths.stateDir.appendingPathComponent("backups/kitty").path)
        XCTAssertEqual(backups.count, 2) // before enable, before disable
    }

    // MARK: user changes after enabling are respected

    func testSettingsFileUthemeCreatedSurvivesWhenTheUserAddedToIt() throws {
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["code"]))
        try e.apply("nord")
        try e.enable("vscode") // creates settings.json with just our key
        let settings = ".config/Code/User/settings.json"
        XCTAssertTrue(exists(settings))
        // The user (or VS Code) adds their own settings.
        var text = read(settings)!
        text = try JSONCEdit.set(text, key: "editor.fontSize", rawValue: "15")
        try write(settings, text)
        try e.disable("vscode")
        XCTAssertTrue(exists(settings), "the user's settings file was deleted")
        XCTAssertEqual(JSONCEdit.get(read(settings)!, key: "editor.fontSize"), "15")
        XCTAssertNil(JSONCEdit.get(read(settings)!, key: "workbench.colorTheme"))
    }

    func testSettingsFileUthemeCreatedIsRemovedWhenUntouched() throws {
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["code"]))
        try e.apply("nord")
        try e.enable("vscode")
        try e.disable("vscode")
        XCTAssertFalse(exists(".config/Code/User/settings.json"))
    }

    func testAValueTheUserChangedIsNotRevertedOnDisable() throws {
        try write(".config/helix/config.toml", "theme = \"onedark\"\n")
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["hx"]))
        try e.apply("gruvbox")
        try e.enable("helix")
        XCTAssertEqual(KeyLineEdit.get(read(".config/helix/config.toml")!, key: "theme"), "\"gruvbox\"")
        try write(".config/helix/config.toml", "theme = \"monokai\"\n") // the user picks their own
        let notes = try e.disable("helix")
        XCTAssertEqual(read(".config/helix/config.toml"), "theme = \"monokai\"\n")
        XCTAssertTrue(notes.contains { $0.contains("kept your own theme") }, "\(notes)")
    }

    func testAChoiceMadeBetweenSwitchesBecomesTheRestoreValue() throws {
        try write(".config/helix/config.toml", "theme = \"onedark\"\n")
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["hx"]))
        try e.apply("gruvbox")
        try e.enable("helix")
        try write(".config/helix/config.toml", "theme = \"monokai\"\n")
        try e.apply("nord") // utheme sets it again…
        XCTAssertEqual(KeyLineEdit.get(read(".config/helix/config.toml")!, key: "theme"), "\"nord\"")
        try e.disable("helix") // …and disabling restores the user's latest choice, not the old one.
        XCTAssertEqual(read(".config/helix/config.toml"), "theme = \"monokai\"\n")
    }

    func testAFileUthemeWroteButTheUserEditedIsKept() throws {
        try write(".config/helix/config.toml", "")
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["hx"]))
        try e.apply("nord")
        try e.enable("helix")
        try write(".config/helix/themes/utheme.toml", "# my tweaks\n")
        try e.disable("helix")
        XCTAssertEqual(read(".config/helix/themes/utheme.toml"), "# my tweaks\n")
    }

    func testLinesTheUserAddedInsideTheBlockAreKept() throws {
        try write(".zshrc", "export A=1\n")
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["zsh"]))
        try e.apply("nord")
        try e.enable("shell")
        var text = read(".zshrc")!
        text = text.replacingOccurrences(of: "# <<< utheme:shell <<<", with: "alias g=git\n# <<< utheme:shell <<<")
        try write(".zshrc", text)
        try e.disable("shell")
        XCTAssertEqual(read(".zshrc"), "export A=1\nalias g=git\n")
    }

    func testAnUnrecordedFileWithoutUthemeInItsPathIsNeverOverwritten() throws {
        try write(".config/zed/settings.json", "{ \"theme\": \"One Dark\" }")
        try write(".config/zed/themes/utheme.json", "{\"mine\": true}") // a stranger's file with our name: backed up first
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["zed"]))
        try e.apply("nord")
        try e.enable("zed")
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: paths.stateDir.appendingPathComponent("backups/zed").path)) ?? []
        XCTAssertTrue(backups.contains { $0.hasSuffix("utheme.json") }, "\(backups)")
    }

    // MARK: Zed's object form, VSCodium, Zen

    func testZedThemeObjectWithCommentsRestoresExactly() throws {
        let original = """
        // Zed settings
        {
          "theme": {
            // follow the system
            "mode": "system",
            "light": "One Light",
            "dark": "One Dark"
          },
          "buffer_font_size": 15
        }

        """
        try write(".config/zed/settings.json", original)
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["zed"]))
        try e.apply("nord")
        try e.enable("zed")
        XCTAssertEqual(JSONCEdit.get(read(".config/zed/settings.json")!, key: "theme"), "\"utheme\"")
        XCTAssertEqual(JSONCEdit.get(read(".config/zed/settings.json")!, key: "buffer_font_size"), "15")
        try e.disable("zed")
        XCTAssertEqual(read(".config/zed/settings.json"), original)
    }

    func testVSCodiumUsesItsOwnFolders() throws {
        try write(".config/VSCodium/User/settings.json", "{\n  \"editor.fontSize\": 13\n}\n")
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["codium"]))
        try e.apply("catppuccin")
        try e.enable("vscodium")
        XCTAssertEqual(JSONCEdit.get(read(".config/VSCodium/User/settings.json")!, key: "workbench.colorTheme"), "\"utheme\"")
        XCTAssertTrue(exists(".vscode-oss/extensions/utheme.utheme-theme-1.0.0/package.json"))
        XCTAssertFalse(exists(".vscode"))
        try e.disable("vscodium")
        XCTAssertEqual(read(".config/VSCodium/User/settings.json"), "{\n  \"editor.fontSize\": 13\n}\n")
        XCTAssertFalse(exists(".vscode-oss/extensions/utheme.utheme-theme-1.0.0"))
    }

    func testZenThemesEveryProfileAndRestoresExactly() throws {
        try write(".zen/profiles.ini", """
        [Profile0]
        Name=Default
        IsRelative=1
        Path=abc.Default (release)

        [Profile1]
        Name=Work
        IsRelative=1
        Path=def.Work

        [General]
        Version=2
        """)
        let userChrome = "@charset \"UTF-8\";\n#nav-bar { opacity: 0.9 }\n"
        try write(".zen/abc.Default (release)/chrome/userChrome.css", userChrome)
        try write(".zen/abc.Default (release)/user.js", "user_pref(\"browser.startup.page\", 3);\n")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".zen/def.Work"), withIntermediateDirectories: true)

        let e = Engine(paths: paths, system: FakeSystem())
        try e.apply("tokyo-night")
        try e.enable("zen")
        let uc = read(".zen/abc.Default (release)/chrome/userChrome.css")!
        XCTAssertTrue(uc.hasPrefix("/* >>> utheme:zen >>>"), uc)
        XCTAssertTrue(uc.contains("@import url(\"utheme.css\");"))
        XCTAssertTrue(uc.hasSuffix(userChrome))
        XCTAssertTrue(read(".zen/abc.Default (release)/user.js")!.contains("legacyUserProfileCustomizations"))
        XCTAssertTrue(read(".zen/abc.Default (release)/chrome/utheme.css")!.contains("--zen-primary-color: #"))
        XCTAssertTrue(exists(".zen/def.Work/chrome/utheme.css"))
        XCTAssertTrue(exists(".zen/def.Work/chrome/userChrome.css"))

        try e.disable("zen")
        XCTAssertEqual(read(".zen/abc.Default (release)/chrome/userChrome.css"), userChrome)
        XCTAssertEqual(read(".zen/abc.Default (release)/user.js"), "user_pref(\"browser.startup.page\", 3);\n")
        XCTAssertFalse(exists(".zen/abc.Default (release)/chrome/utheme.css"))
        XCTAssertFalse(exists(".zen/def.Work/chrome"), "folders utheme created should go")
        XCTAssertFalse(exists(".zen/def.Work/user.js"))
        XCTAssertTrue(exists(".zen/def.Work"))
    }

    func testKeyEditKeepsTheRestOfTheLine() throws {
        // Only the value's text changes: indent, spacing and a trailing comment are the user's.
        for original in ["theme = \"onedark\"  # mine\n[editor]\n", "  theme=\"onedark\"\n", "theme = 'onedark' # x",
                         "theme = \"a \\\" # b\" # c\n", "theme = onedark # bare\r\n"] {
            let set = KeyLineEdit.set(original, key: "theme", rawValue: "\"utheme\"")
            XCTAssertNoThrow(try EditGuard.verify(original, set, .key("theme", .toml)), original)
            let value = try XCTUnwrap(KeyLineEdit.get(original, key: "theme"))
            XCTAssertEqual(KeyLineEdit.set(set, key: "theme", rawValue: value), original)
        }
        XCTAssertEqual(KeyLineEdit.get("theme = \"a \\\" # b\" # c\n", key: "theme"), "\"a \\\" # b\"")
        // A key edit that drops the comment (or reformats the line) is refused.
        XCTAssertThrowsError(try EditGuard.verify("theme = \"a\" # mine\n", "theme = \"b\"\n", .key("theme", .toml)))
        XCTAssertThrowsError(try EditGuard.verify("  theme=\"a\"\n", "theme = \"b\"\n", .key("theme", .toml)))

        // End to end through enable → switch → disable.
        let original = "# helix\ntheme = \"onedark\"  # mine\n\n[editor]\nline-number = \"relative\"\n"
        try write(".config/helix/config.toml", original)
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["hx"]))
        try e.enable("helix", applyNow: false)
        try e.apply("nord")
        XCTAssertTrue(read(".config/helix/config.toml")?.contains("  # mine\n") == true)
        try e.apply("gruvbox")
        try e.disable("helix")
        XCTAssertEqual(read(".config/helix/config.toml"), original)
    }

    func testCRLFConfigsRestoreExactly() throws {
        // "\r\n" is one Character in Swift, so a String-level hasSuffix("\n") misses it.
        let ghostty = "font-size = 14\r\ntheme = Dracula\r\n"
        let helix = "theme = \"onedark\" # mine\r\n[editor]\r\nline-number = \"relative\"\r\n"
        try write(".config/ghostty/config", ghostty)
        try write(".config/helix/config.toml", helix)
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["ghostty", "hx"]))
        for id in ["ghostty", "helix"] { try e.enable(id, applyNow: false) }
        try e.apply("nord")
        try e.apply("gruvbox")
        try e.uninstall()
        XCTAssertEqual(read(".config/ghostty/config"), ghostty)
        XCTAssertEqual(read(".config/helix/config.toml"), helix)
    }

    func testVSCodeExtensionRegistryKeepsEveryOtherEntryExactly() throws {
        let id = "utheme.utheme-theme"
        let ours = "{\"identifier\":{\"id\":\"\(id)\"},\"version\":\"1.0.0\"}"
        let theirs = "{\"identifier\":{\"id\":\"ms-python.python\",\"uuid\":\"f1f59ae4\"},\"version\":\"2024.0.1\",\"metadata\":{\"installedTimestamp\":1700000000000.5}}"
        // The guard: other entries must keep their exact text, and the result must be strict JSON.
        XCTAssertNoThrow(try EditGuard.verify("[\(theirs)]", "[\(theirs),\(ours)]", .arrayEntry(id: id)))
        XCTAssertNoThrow(try EditGuard.verify("[\(theirs),\(ours)]", "[\(theirs)]", .arrayEntry(id: id)))
        XCTAssertThrowsError(try EditGuard.verify("[\(theirs)]", "[\(ours)]", .arrayEntry(id: id)))
        let reserialised = theirs.replacingOccurrences(of: "1700000000000.5", with: "1700000000000")
        XCTAssertThrowsError(try EditGuard.verify("[\(theirs)]", "[\(reserialised),\(ours)]", .arrayEntry(id: id)))
        XCTAssertThrowsError(try EditGuard.verify("[\(theirs)]", "[\(theirs),\(ours),]", .arrayEntry(id: id)))
        XCTAssertThrowsError(try EditGuard.verify("[\(theirs)]", "[\(theirs),\(ours)] // utheme", .arrayEntry(id: id)))
        XCTAssertThrowsError(try EditGuard.verify("[\(theirs)]", "[\(theirs),\(ours),\(ours)]", .arrayEntry(id: id)))

        // End to end: VS Code's own one-line file, and a pretty-printed one, come back byte for byte.
        for original in ["[\(theirs)]", "[\n  \(theirs),\n  {\"identifier\":{\"id\":\"a.b\"}}\n]\n", "[]"] {
            try? FileManager.default.removeItem(at: home)
            try write(".vscode/extensions/extensions.json", original)
            try write(".config/Code/User/settings.json", "{\n  \"a\": 1\n}\n")
            let e = Engine(paths: paths, system: FakeSystem(binaries: ["code"]))
            try e.enable("vscode", applyNow: false)
            try e.apply("nord")
            let registered = try XCTUnwrap(read(".vscode/extensions/extensions.json"))
            XCTAssertTrue(registered.contains(id), original)
            if original != "[]" { XCTAssertTrue(registered.contains(theirs), original) }
            try e.apply("gruvbox")
            try e.apply("rose-pine")
            XCTAssertEqual(read(".vscode/extensions/extensions.json"), registered, "re-registering changes nothing")
            try e.disable("vscode")
            XCTAssertEqual(read(".vscode/extensions/extensions.json"), original)
        }

        // A file that isn't a JSON array is left alone.
        try write(".vscode/extensions/extensions.json", "{ not: json")
        let e = Engine(paths: paths, system: FakeSystem(binaries: ["code"]))
        try e.enable("vscode", applyNow: false)
        try e.apply("nord")
        XCTAssertEqual(read(".vscode/extensions/extensions.json"), "{ not: json")
        try e.disable("vscode")
        XCTAssertEqual(read(".vscode/extensions/extensions.json"), "{ not: json")
    }

    #if canImport(AppKit)
    func testTerminalProfilesOtherThanOursAreNeverChanged() throws {
        // A throwaway domain, never the real com.apple.Terminal.
        let suite = "utheme-test-terminal-\(UUID().uuidString.prefix(8))"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            prefs.removePersistentDomain(forName: suite)
            let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(suite).plist")
            try? FileManager.default.removeItem(at: file)
        }
        let backups = home.appendingPathComponent("backups")
        let mine: [String: Any] = ["Basic": ["name": "Basic", "Font": Data([1, 2, 3]), "columnCount": 120],
                                   "Pro": ["name": "Pro", "BackgroundBlur": 0.5]]
        prefs.set(mine, forKey: "Window Settings")
        prefs.set("Pro", forKey: "Default Window Settings")
        let lib = ThemeLibrary.load(paths: paths, config: Config())
        let palette = try XCTUnwrap(lib.theme("nord")).palette

        XCTAssertNil(TerminalAppAdapter.writeProfile(palette, prefs: prefs, backups: backups))
        var now = try XCTUnwrap(prefs.dictionary(forKey: "Window Settings"))
        XCTAssertNotNil(now["utheme"])
        XCTAssertEqual((now["utheme"] as? [String: Any])?["BackgroundBlur"] as? Double, 0.5) // based on the default
        XCTAssertEqual(NSDictionary(dictionary: now.filter { $0.key != "utheme" }), NSDictionary(dictionary: mine))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: backups.path).isEmpty)

        // Not removed while it's still the default; removed once it isn't.
        prefs.set("utheme", forKey: "Default Window Settings")
        TerminalAppAdapter.removeProfile(prefs: prefs, backups: backups)
        XCTAssertNotNil(prefs.dictionary(forKey: "Window Settings")?["utheme"])
        prefs.set("Pro", forKey: "Default Window Settings")
        TerminalAppAdapter.removeProfile(prefs: prefs, backups: backups)
        now = try XCTUnwrap(prefs.dictionary(forKey: "Window Settings"))
        XCTAssertEqual(NSDictionary(dictionary: now), NSDictionary(dictionary: mine))

        // Profiles in an unexpected shape are left alone.
        prefs.set("not a dictionary", forKey: "Window Settings")
        XCTAssertNotNil(TerminalAppAdapter.writeProfile(palette, prefs: prefs, backups: backups))
        XCTAssertEqual(prefs.string(forKey: "Window Settings"), "not a dictionary")
    }
    #endif

    // MARK: property test: random configs always come back byte for byte

    func testRandomConfigsAlwaysRestoreExactly() throws {
        var rng = SplitMix(seed: 42)
        let tomlLines = ["# comment", "", "scrolloff = 5", "theme = \"onedark\"", "  indented = true", "[editor]",
                         "theme = \"onedark\"  # mine", "theme='onedark'", "  theme\t=  \"a \\\" # b\" # c",
                         "line-number = \"relative\"", "[keys.normal]", "C-s = \":w\"", "theme_dir = \"x\"", "\t# tab"]
        let confLines = ["font-size = 14", "# >>> not ours", "theme = Dracula", "", "keybind = cmd+t=new_tab", "  ", "x"]
        for round in 0..<40 {
            let r = home.appendingPathComponent("r\(round)")
            let p = Paths(home: r)
            func put(_ rel: String, _ text: String) throws {
                let u = r.appendingPathComponent(rel)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: u)
            }
            func pick(_ pool: [String]) -> String {
                var s = (0..<rng.next(8)).map { _ in pool[rng.next(pool.count)] }.joined(separator: "\n")
                if rng.next(2) == 0 { s += "\n" }
                return s
            }
            // Keep the TOML valid-ish: dedupe top-level keys by construction.
            var helix = pick(tomlLines)
            if (try? TOML.parse(helix)) == nil { helix = "theme = \"onedark\"\n[editor]\nline-number = \"relative\"\n" }
            let ghostty = pick(confLines)
            let vscode = rng.next(2) == 0 ? "{\n  // c\n  \"a\": 1,\n}\n" : "{\"workbench.colorTheme\":\"X\" /* c */}"
            try put(".config/helix/config.toml", helix)
            try put(".config/ghostty/config", ghostty)
            try put(".config/Code/User/settings.json", vscode)
            let e = Engine(paths: p, system: FakeSystem(binaries: ["hx", "ghostty", "code"]))
            let themes = ["nord", "gruvbox", "catppuccin", "rose-pine"]
            try e.apply(themes[rng.next(4)])
            for id in ["helix", "ghostty", "vscode"] { try e.enable(id) }
            for _ in 0..<rng.next(4) { try e.apply(themes[rng.next(4)]) }
            try e.uninstall()
            XCTAssertEqual(try String(contentsOf: r.appendingPathComponent(".config/helix/config.toml"), encoding: .utf8), helix, "round \(round)")
            XCTAssertEqual(try String(contentsOf: r.appendingPathComponent(".config/ghostty/config"), encoding: .utf8), ghostty, "round \(round)")
            XCTAssertEqual(try String(contentsOf: r.appendingPathComponent(".config/Code/User/settings.json"), encoding: .utf8), vscode, "round \(round)")
        }
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next(_ n: Int) -> Int {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return Int((z ^ (z >> 31)) % UInt64(max(1, n)))
    }
}
