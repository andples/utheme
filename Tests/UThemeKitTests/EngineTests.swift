import XCTest
@testable import UThemeCore
import UThemeKit

/// Records commands instead of running them. `binaries` decides what's "installed".
final class FakeSystem: SystemRunner, @unchecked Sendable {
    var binaries: Set<String>
    var mac: Bool
    var running: Set<String> = []
    private let lock = NSLock()
    private(set) var commands: [[String]] = []
    var defaultsStore: [String: String] = [:]
    var desktops = ["/Users/me/Pictures/mine.heic", "/Users/me/Pictures/other.jpg"]

    init(binaries: Set<String> = [], mac: Bool = false) {
        self.binaries = binaries
        self.mac = mac
    }

    var isMac: Bool { mac }

    func which(_ name: String) -> URL? { binaries.contains(name) ? URL(fileURLWithPath: "/fake/bin/\(name)") : nil }
    func isRunning(_ process: String) -> Bool { running.contains(process) }
    func appInstalled(_ appName: String) -> URL? { nil }

    func run(_ argv: [String], input: String?, timeout: Double) -> CommandResult {
        lock.lock(); defer { lock.unlock() }
        commands.append(argv)
        if argv.first == "osascript", argv.count >= 3 {
            // A fake System Events with two desktops.
            let script = argv[2]
            if script.contains("repeat with d in desktops") {
                return CommandResult(status: 0, stdout: desktops.joined(separator: "\n") + "\n", stderr: "", timedOut: false)
            }
            if let r = script.range(of: #"set picture of desktop (\d+) to POSIX file "(.*)""#, options: .regularExpression) {
                let m = String(script[r])
                let n = Int(m.split(separator: " ")[4])! - 1
                desktops[n] = String(m.split(separator: "\"")[1])
            } else if let r = script.range(of: #"tell every desktop to set picture to POSIX file "(.*)""#, options: .regularExpression) {
                let path = String(script[r].split(separator: "\"")[1])
                desktops = desktops.map { _ in path }
            }
            if script.hasSuffix("set dark mode to true") { defaultsStore["-g|AppleInterfaceStyle"] = "Dark" }
            if script.hasSuffix("set dark mode to false") { defaultsStore["-g|AppleInterfaceStyle"] = nil }
        }
        if argv.first == "defaults", argv.count >= 4 {
            let key = argv[2] + "|" + argv[3]
            switch argv[1] {
            case "read":
                if let v = defaultsStore[key] { return CommandResult(status: 0, stdout: v + "\n", stderr: "", timedOut: false) }
                return CommandResult(status: 1, stdout: "", stderr: "does not exist", timedOut: false)
            case "read-type":
                return CommandResult(status: defaultsStore[key] == nil ? 1 : 0, stdout: "Type is integer\n", stderr: "", timedOut: false)
            case "write": defaultsStore[key] = argv.last
            case "delete": defaultsStore[key] = nil
            default: break
            }
        }
        return CommandResult(status: 0, stdout: "", stderr: "", timedOut: false)
    }
}

final class EngineTests: XCTestCase {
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

    func write(_ rel: String, _ text: String) throws {
        let u = home.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    func read(_ rel: String) -> String? {
        try? String(contentsOf: home.appendingPathComponent(rel), encoding: .utf8)
    }

    func exists(_ rel: String) -> Bool {
        FileManager.default.entryExists(home.appendingPathComponent(rel))
    }

    /// A user's machine before utheme: configs with comments and their own settings.
    func seedConfigs() throws {
        try write(".zshrc", "export EDITOR=nvim\nalias ll='ls -l'\n")
        try write(".config/ghostty/config", "font-size = 14\ntheme = Dracula\n")
        try write(".config/kitty/kitty.conf", "font_size 13\n")
        try write(".config/alacritty/alacritty.toml", "[window]\nopacity = 0.95\n")
        try write(".config/helix/config.toml", "theme = \"onedark\"\n\n[editor]\nline-number = \"relative\"\n")
        try write(".config/nvim/init.lua", "vim.o.number = true\n")
        try write(".tmux.conf", "set -g mouse on\n")
        try write(".config/Code/User/settings.json", "{\n    // mine\n    \"editor.fontSize\": 14,\n    \"workbench.colorTheme\": \"Monokai\",\n}\n")
        try write(".claude/settings.json", "{\n  \"model\": \"x\"\n}\n")
    }

    var originals: [String: String] = [:]

    func snapshot() {
        for f in [".zshrc", ".config/ghostty/config", ".config/kitty/kitty.conf", ".config/alacritty/alacritty.toml",
                  ".config/helix/config.toml", ".config/nvim/init.lua", ".tmux.conf",
                  ".config/Code/User/settings.json", ".claude/settings.json"] {
            originals[f] = read(f)
        }
    }

    func makeEngine(_ sys: FakeSystem) -> Engine { Engine(paths: paths, system: sys) }

    let all: [String] = ["shell", "ghostty", "kitty", "alacritty", "helix", "neovim", "tmux", "vscode", "claude-code", "btop"]

    func testDisableSignalsAppToReloadRestoredConfig() throws {
        try write(".config/ghostty/config", "font-size = 14\n")
        let sys = FakeSystem(binaries: ["ghostty", "tmux"])
        sys.running = ["tmux"]
        let e = makeEngine(sys)
        try e.enable("ghostty", applyNow: false)
        try e.enable("tmux", applyNow: false)
        try e.apply("nord")
        XCTAssertTrue(sys.commands.contains { $0.first == "tmux" }, "tmux reload should run while applying")
        let before = sys.commands.count
        try e.disable("ghostty")
        try e.disable("tmux")
        let after = sys.commands.dropFirst(before)
        XCTAssertTrue(after.contains(["pkill", "-USR2", "-x", "ghostty"]))
        // Command reloads would re-apply utheme's own file, so they're not run.
        XCTAssertFalse(after.contains { $0.first == "tmux" })
    }

    func testClientHeartbeats() throws {
        let e = makeEngine(FakeSystem(mac: true))
        let r = try e.apply("nord")
        let meta = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.current.appendingPathComponent("theme.json"))) as? [String: Any]
        XCTAssertEqual(meta?["protocol"] as? Int, ClientProtocol.version)
        XCTAssertEqual(meta?["generation"] as? String, r.generation)

        try write(".local/state/utheme/clients/ttyp-100.json", #"{"protocol":1,"app":"ttyp","version":"0.3.0","pid":100,"generation":"\#(r.generation!)"}"#)
        try write(".local/state/utheme/clients/ctui-200.json", #"{"protocol":1,"app":"ctui","pid":200,"generation":null,"error":"palette.json unreadable"}"#)
        try write(".local/state/utheme/clients/ctui-300.json", #"{"protocol":1,"app":"ctui","pid":300,"generation":"old"}"#)
        try write(".local/state/utheme/clients/junk-1.json", "not json")
        let list = Clients.list(paths, system: FakeSystem(mac: true), isAlive: { $0 != 300 })
        XCTAssertEqual(list.map(\.app), ["ctui", "ttyp"])
        XCTAssertTrue(list[1].isCurrent(r.generation))
        XCTAssertEqual(list[0].error, "palette.json unreadable")
        XCTAssertFalse(exists(".local/state/utheme/clients/ctui-300.json"), "an exited client's heartbeat is cleared")
        XCTAssertTrue(exists(".local/state/utheme/clients/junk-1.json"), "unreadable files are never deleted")
        // Off macOS the protocol isn't active: nothing is reported or touched.
        XCTAssertEqual(Clients.list(paths, system: FakeSystem(mac: false), isAlive: { _ in false }), [])
        XCTAssertTrue(exists(".local/state/utheme/clients/ttyp-100.json"))
    }

    func testMissingHookFileIsReported() throws {
        let sys = FakeSystem(binaries: ["nvim"])
        let e = makeEngine(sys)
        try e.enable("neovim", applyNow: false)
        var r = try e.apply("nord")
        XCTAssertTrue(r.results.first { $0.id == "neovim" }?.notes.contains { $0.contains("init.lua doesn't exist") } == true)

        // A symlink loop (or dangling link) is reported as broken and left alone.
        let initLua = home.appendingPathComponent(".config/nvim/init.lua")
        try FileManager.default.createDirectory(at: initLua.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: initLua.path, withDestinationPath: initLua.path)
        r = try e.apply("gruvbox")
        XCTAssertTrue(r.results.first { $0.id == "neovim" }?.notes.contains { $0.contains("is a broken symlink") } == true)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: initLua.path), initLua.path)
    }

    func testFullLifecycleLeavesNoTrace() throws {
        try seedConfigs()
        snapshot()
        let sys = FakeSystem(binaries: ["zsh", "bash", "ghostty", "kitty", "alacritty", "hx", "nvim", "tmux", "code", "claude"])
        let e = makeEngine(sys)

        // Nothing is touched before an integration is enabled.
        try e.apply("tokyo-night")
        for (f, text) in originals { XCTAssertEqual(read(f), text, "\(f) changed before enable") }
        XCTAssertTrue(exists(".local/share/utheme/current/colors.toml"))
        XCTAssertTrue(FileManager.default.isSymlink(paths.current))

        for id in all { try e.enable(id, applyNow: false) }
        let report = try e.apply("catppuccin")
        let byID = Dictionary(uniqueKeysWithValues: report.results.map { ($0.id, $0) })
        XCTAssertEqual(byID["btop"]?.status, .skipped) // not installed
        for id in all where id != "btop" {
            XCTAssertEqual(byID[id]?.status, .ok, "\(id): \(byID[id]?.message ?? "")")
        }

        // Hooks: one marker block each, user content intact.
        let ghostty = try XCTUnwrap(read(".config/ghostty/config"))
        XCTAssertTrue(ghostty.hasPrefix("font-size = 14\ntheme = Dracula\n"))
        XCTAssertTrue(ghostty.contains("config-file = \"\(paths.current.path)/ghostty.conf\""))
        XCTAssertTrue(read(".local/share/utheme/current/ghostty.conf")!.contains("background = #1e1e2e"))
        XCTAssertTrue(read(".zshrc")!.contains(". \"\(paths.current.path)/shell.sh\""))
        XCTAssertNotNil(try TOML.parse(read(".config/alacritty/alacritty.toml")!).lookup("general.import"))
        XCTAssertTrue(read(".config/nvim/init.lua")!.contains("neovim-init.lua"))
        // Keys: one value changed, everything else byte-identical.
        XCTAssertEqual(KeyLineEdit.get(read(".config/helix/config.toml")!, key: "theme"), "\"catppuccin_mocha\"") // native
        XCTAssertTrue(read(".config/helix/config.toml")!.contains("line-number = \"relative\""))
        XCTAssertTrue(exists(".config/helix/themes/utheme.toml"))
        let vs = read(".config/Code/User/settings.json")!
        XCTAssertEqual(JSONCEdit.get(vs, key: "workbench.colorTheme"), "\"utheme\"") // official extension not installed
        XCTAssertTrue(vs.contains("// mine"))
        XCTAssertTrue(exists(".vscode/extensions/utheme.utheme-theme-1.0.0/package.json"))
        XCTAssertTrue(read(".vscode/extensions/extensions.json")!.contains("utheme.utheme-theme"))
        XCTAssertEqual(JSONCEdit.get(read(".claude/settings.json")!, key: "theme"), "\"custom:utheme\"")
        // Reloads were issued.
        XCTAssertTrue(sys.commands.contains(["pkill", "-USR2", "-x", "ghostty"]))
        XCTAssertTrue(sys.commands.contains(["pkill", "-USR1", "-x", "kitty"]))

        // Switching again only changes generated files and theme-dependent values.
        try e.apply("gruvbox")
        XCTAssertTrue(read(".local/share/utheme/current/ghostty.conf")!.contains("background = #282828"))
        XCTAssertEqual(KeyLineEdit.get(read(".config/helix/config.toml")!, key: "theme"), "\"gruvbox\"")
        XCTAssertEqual(ghostty, read(".config/ghostty/config"), "hook file rewritten on a switch")

        // Undo goes back.
        try e.undo()
        XCTAssertEqual(e.state.current, "catppuccin")
        XCTAssertTrue(read(".local/share/utheme/current/ghostty.conf")!.contains("background = #1e1e2e"))

        // Uninstall restores every file exactly and removes what utheme created.
        try e.uninstall()
        for (f, text) in originals { XCTAssertEqual(read(f), text, "\(f) not restored") }
        XCTAssertFalse(exists(".config/helix/themes"))
        XCTAssertFalse(exists(".vscode/extensions/utheme.utheme-theme-1.0.0"))
        XCTAssertFalse(exists(".claude/themes"))
        XCTAssertFalse(exists(".local/share/utheme"))
        XCTAssertFalse(read(".vscode/extensions/extensions.json")!.contains("utheme"))
    }

    func testDisableRestoresOneIntegration() throws {
        try seedConfigs()
        snapshot()
        let e = makeEngine(FakeSystem(binaries: ["hx", "ghostty"]))
        try e.apply("nord")
        try e.enable("helix")
        try e.enable("ghostty")
        XCTAssertEqual(KeyLineEdit.get(read(".config/helix/config.toml")!, key: "theme"), "\"nord\"")
        try e.disable("helix")
        XCTAssertEqual(read(".config/helix/config.toml"), originals[".config/helix/config.toml"])
        XCTAssertFalse(exists(".config/helix/themes/utheme.toml"))
        XCTAssertNotEqual(read(".config/ghostty/config"), originals[".config/ghostty/config"]) // still on
        XCTAssertFalse(e.config.isEnabled("helix"))
    }

    func testEnableAppliesTheCurrentThemeImmediately() throws {
        try seedConfigs()
        let e = makeEngine(FakeSystem(binaries: ["kitty"]))
        try e.apply("kanagawa")
        XCTAssertFalse(exists(".local/share/utheme/current/kitty.conf"))
        try e.enable("kitty")
        XCTAssertTrue(exists(".local/share/utheme/current/kitty.conf"))
        XCTAssertTrue(read(".config/kitty/kitty.conf")!.contains("include \(paths.current.path)/kitty.conf"))
    }

    func testDryRunTouchesNothing() throws {
        try seedConfigs()
        snapshot()
        let e = makeEngine(FakeSystem(binaries: ["ghostty", "hx"]))
        try e.updateConfig { $0.adapters = ["ghostty": true, "helix": true] }
        let r = try e.apply("nord", dryRun: true)
        XCTAssertTrue(r.dryRun)
        XCTAssertEqual(r.preview.count, 2)
        XCTAssertFalse(exists(".local/share/utheme"))
        for (f, text) in originals { XCTAssertEqual(read(f), text) }
    }

    func testAlacrittyImportConflictIsReportedNotClobbered() throws {
        try write(".config/alacritty/alacritty.toml", "[general]\nimport = [\"~/mine.toml\"]\n")
        let before = read(".config/alacritty/alacritty.toml")
        let e = makeEngine(FakeSystem(binaries: ["alacritty"]))
        let preview = try e.previewEnable("alacritty")
        XCTAssertEqual(preview.conflicts.count, 1)
        let conflicts = try e.enable("alacritty")
        XCTAssertEqual(conflicts.count, 1)
        XCTAssertEqual(read(".config/alacritty/alacritty.toml"), before)
    }

    func testSymlinkedDotfileIsEditedThroughTheLink() throws {
        try write("dotfiles/zshrc", "export A=1\n")
        try FileManager.default.createSymbolicLink(atPath: home.appendingPathComponent(".zshrc").path,
                                                   withDestinationPath: home.appendingPathComponent("dotfiles/zshrc").path)
        let e = makeEngine(FakeSystem(binaries: ["zsh"]))
        try e.apply("nord")
        try e.enable("shell")
        XCTAssertTrue(FileManager.default.isSymlink(home.appendingPathComponent(".zshrc")))
        XCTAssertTrue(read("dotfiles/zshrc")!.contains("utheme:shell"))
        try e.disable("shell")
        XCTAssertEqual(read("dotfiles/zshrc"), "export A=1\n")
        XCTAssertTrue(FileManager.default.isSymlink(home.appendingPathComponent(".zshrc")))
    }

    func testRefusesToOverwriteFilesItDidNotMake() throws {
        try write(".config/helix/config.toml", "")
        try write(".config/ctui/config.toml", "theme = \"nord\"\n")
        let e = makeEngine(FakeSystem(binaries: ["ctui"]))
        try e.apply("nord")
        try e.enable("ctui")
        XCTAssertEqual(KeyLineEdit.get(read(".config/ctui/config.toml")!, key: "theme"), "\"utheme\"")
        XCTAssertTrue(read(".config/ctui/themes/utheme.toml")!.contains("main  = \"#"))
        try e.disable("ctui")
        XCTAssertEqual(read(".config/ctui/config.toml"), "theme = \"nord\"\n")
        XCTAssertFalse(exists(".config/ctui/themes"))
    }

    func testMacAdaptersRecordAndRestoreDefaults() throws {
        let sys = FakeSystem(mac: true)
        sys.defaultsStore["-g|AppleAccentColor"] = "3"
        let e = makeEngine(sys)
        try e.updateConfig { $0.adapters["macos-accent"] = true }
        try e.apply("tokyo-night")
        XCTAssertEqual(sys.defaultsStore["-g|AppleAccentColor"], "4") // blue
        XCTAssertNotNil(sys.defaultsStore["-g|AppleHighlightColor"])
        try e.disable("macos-accent")
        XCTAssertEqual(sys.defaultsStore["-g|AppleAccentColor"], "3")
        XCTAssertNil(sys.defaultsStore["-g|AppleHighlightColor"])
    }

    func testUnchangedSystemSettingsAreNotRewritten() throws {
        let sys = FakeSystem(mac: true)
        let e = makeEngine(sys)
        try e.updateConfig { $0.adapters = ["macos-accent": true, "macos-appearance": true] }
        try e.apply("nord")
        let before = sys.commands.count
        try e.apply("nord")
        let again = sys.commands.dropFirst(before)
        XCTAssertFalse(again.contains { $0.first == "osascript" }, "\(again)")
        XCTAssertFalse(again.contains { $0.prefix(2) == ["defaults", "write"] }, "\(again)")
    }

    func testFastSwitchingAppliesLightDarkAndAccentEveryTime() throws {
        let sys = FakeSystem(mac: true)
        let e = makeEngine(sys)
        var clock = Date(timeIntervalSince1970: 1_000_000)
        e.now = { clock }
        try e.updateConfig { $0.adapters = ["macos-accent": true, "macos-appearance": true] }

        // Switches a fraction of a second apart: light/dark and the accent follow each one
        // straight away, with nothing held back for later.
        var accents: [String?] = []
        for (id, dark) in [("tokyo-night", true), ("catppuccin-latte", false), ("gruvbox", true), ("flexoki-light", false)] {
            clock += 0.2
            try e.apply(id)
            XCTAssertEqual(sys.defaultsStore["-g|AppleInterfaceStyle"], dark ? "Dark" : nil, id)
            accents.append(sys.defaultsStore["-g|AppleAccentColor"])
        }
        XCTAssertGreaterThan(Set(accents.map { $0 ?? "none" }).count, 1, "accent never changed: \(accents)")
    }

    func testWallpaperIsPutBackOnDisable() throws {
        let sys = FakeSystem(mac: true)
        let e = makeEngine(sys)
        // Themes bring no wallpaper unless one is picked for them.
        try e.updateConfig {
            $0.adapters["macos-wallpaper"] = true
            $0.chosenWallpapers = ["nord": "generated", "gruvbox": "generated"]
        }
        try e.apply("nord")
        try e.apply("gruvbox")
        XCTAssertTrue(sys.desktops.allSatisfy { $0.hasPrefix(paths.dataDir.path) }, "\(sys.desktops)")
        // The user picks their own picture on the second display: that one stays.
        sys.desktops[1] = "/Users/me/Pictures/new.png"
        try e.disable("macos-wallpaper")
        XCTAssertEqual(sys.desktops, ["/Users/me/Pictures/mine.heic", "/Users/me/Pictures/new.png"])
    }

    func testAppearanceIsPutBackOnDisable() throws {
        let sys = FakeSystem(mac: true)
        sys.defaultsStore["-g|AppleInterfaceStyle"] = "Dark"
        let e = makeEngine(sys)
        try e.updateConfig { $0.adapters["macos-appearance"] = true }
        try e.apply("catppuccin-latte")
        sys.defaultsStore["-g|AppleInterfaceStyle"] = nil // what System Events did
        let before = sys.commands.count
        try e.disable("macos-appearance")
        XCTAssertTrue(sys.commands.dropFirst(before).contains { $0.last?.hasSuffix("set dark mode to true") == true })
    }

    func testAppearanceAndWallpaperArePlannedOnMac() throws {
        let sys = FakeSystem(mac: true)
        let e = makeEngine(sys)
        try e.updateConfig {
            $0.adapters = ["macos-appearance": true, "macos-wallpaper": true]
            $0.chosenWallpapers = ["catppuccin-latte": "generated"]
        }
        let r = try e.apply("catppuccin-latte", dryRun: true)
        let changes = r.preview.flatMap(\.changes)
        XCTAssertTrue(changes.contains("set appearance to light"), "\(changes)")
        XCTAssertTrue(changes.contains("set wallpaper to a generated gradient"), "\(changes)")
    }

    func testOnlyAppliesASubsetAndKeepsOtherFiles() throws {
        try seedConfigs()
        let e = makeEngine(FakeSystem(binaries: ["ghostty", "kitty"]))
        try e.updateConfig { $0.adapters = ["ghostty": true, "kitty": true] }
        try e.apply("nord")
        try e.apply("gruvbox", only: ["kitty"])
        XCTAssertTrue(read(".local/share/utheme/current/kitty.conf")!.contains("#282828"))
        XCTAssertTrue(read(".local/share/utheme/current/ghostty.conf")!.contains("#2e3440")) // still nord
    }

    func testHookFileUthemeCreatedIsRemovedOnDisable() throws {
        let e = makeEngine(FakeSystem(binaries: ["zsh"]))
        try e.apply("nord")
        try e.enable("shell")
        XCTAssertTrue(exists(".zshrc"))
        try e.disable("shell")
        XCTAssertFalse(exists(".zshrc"))
        // But a file the user added to afterwards is kept.
        try e.enable("shell")
        try write(".zshrc", read(".zshrc")! + "alias g=git\n")
        try e.disable("shell")
        XCTAssertEqual(read(".zshrc"), "alias g=git\n")
    }

    func testCorruptStateFileIsSurvivable() throws {
        try write(".local/state/utheme/state.json", "{ not json")
        let e = makeEngine(FakeSystem())
        try e.apply("nord")
        XCTAssertEqual(e.state.current, "nord")
        try write(".local/state/utheme/state.json", "{\"current\": \"nord\", \"future_field\": 1}")
        XCTAssertEqual(e.state.current, "nord")
    }

    func testGenerationsArePruned() throws {
        let e = makeEngine(FakeSystem())
        for i in 0..<25 { try e.apply(i % 2 == 0 ? "nord" : "gruvbox") }
        let gens = try FileManager.default.contentsOfDirectory(atPath: paths.generationsDir.path)
        XCTAssertLessThanOrEqual(gens.count, 20)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.current.appendingPathComponent("generation").path))
    }

    func testDoctorFindsAndFixesARemovedHook() throws {
        try seedConfigs()
        let e = makeEngine(FakeSystem(binaries: ["kitty"]))
        try e.apply("nord")
        try e.enable("kitty")
        try write(".config/kitty/kitty.conf", "font_size 13\n") // user wiped the hook
        XCTAssertTrue(e.doctor().contains { $0.severity == .error && $0.message.contains("hook missing") })
        _ = try e.fix()
        XCTAssertTrue(read(".config/kitty/kitty.conf")!.contains("utheme:kitty"))
        XCTAssertFalse(e.doctor().contains { $0.severity == .error })
    }

    func testUnknownThemeIsAnErrorAndNothingChanges() throws {
        let e = makeEngine(FakeSystem())
        XCTAssertThrowsError(try e.apply("does-not-exist"))
        XCTAssertFalse(exists(".local/share/utheme"))
    }

    func testUserThemeOverridesBuiltinAndThemeDirs() throws {
        try write(".config/utheme/themes/nord/colors.toml", "background = \"#000000\"\nforeground = \"#ffffff\"\n")
        try write("omarchy-themes/mine/colors.toml", "background = \"#111111\"\nforeground = \"#eeeeee\"\n")
        let e = makeEngine(FakeSystem())
        try e.updateConfig { $0.themeDirs = ["~/omarchy-themes"] }
        XCTAssertEqual(e.library.theme("nord")?.palette.background.hex, "#000000")
        XCTAssertEqual(e.library.theme("mine")?.origin, .user)
    }

    /// macOS pkill leaves out its ancestors; switching from a shell inside Ghostty must
    /// still reach Ghostty, so the signal reload passes -a there.
    func testSignalReloadIncludesAncestorsOnMac() throws {
        let sys = FakeSystem(binaries: ["ghostty"], mac: true)
        let e = makeEngine(sys)
        try e.enable("ghostty", applyNow: false)
        try e.apply("nord")
        XCTAssertTrue(sys.commands.contains(["pkill", "-USR2", "-a", "-x", "ghostty"]))
    }

    /// A switch shows everywhere at once: files first, then reloads and the app's own
    /// update (onCommitted) together, and only then the slow system-wide steps.
    func testCommitComesAfterFilesAndBeforeSlowSystemChanges() throws {
        let sys = FakeSystem(binaries: ["ghostty"], mac: true)
        let e = makeEngine(sys)
        try e.enable("ghostty", applyNow: false)
        try e.enable("macos-appearance", applyNow: false)
        try e.apply("catppuccin-latte")  // light, so the next dark theme changes appearance
        let before = sys.commands.count
        let seen = CommitProbe()
        let conf = paths.current.appendingPathComponent("ghostty.conf")
        e.onCommitted = { commit in
            seen.record(commit.theme.id,
                        fileReady: (try? String(contentsOf: conf, encoding: .utf8))?.contains("#1e1e2e") ?? false,
                        slowBefore: sys.commands.dropFirst(before).contains { $0.first == "osascript" })
        }
        try e.apply("catppuccin")
        XCTAssertEqual(seen.ids, ["catppuccin"], "told once, about the new theme")
        XCTAssertTrue(seen.fileReady, "files are written before anyone is told")
        XCTAssertFalse(seen.slowBefore, "light/dark (AppleScript) runs after the commit, not before")
        XCTAssertTrue(sys.commands.dropFirst(before).contains { $0.first == "osascript" }, "and it still runs")
        XCTAssertTrue(sys.commands.contains(["pkill", "-USR2", "-a", "-x", "ghostty"]))
    }

    /// The commit tells the app which light/dark and accent macOS is about to get, so the
    /// app's own windows can change with the terminal instead of after the slow steps.
    func testCommitCarriesTheLookMacOSIsAboutToGet() throws {
        let sys = FakeSystem(binaries: ["ghostty"], mac: true)
        let e = makeEngine(sys)
        try e.enable("ghostty", applyNow: false)
        let seen = LookProbe()
        e.onCommitted = { seen.record($0.look) }

        try e.apply("catppuccin-latte")
        XCTAssertEqual(seen.looks.last, SystemLook(), "no system integrations on: nothing to predict")

        try e.enable("macos-appearance", applyNow: false)
        try e.enable("macos-accent", applyNow: false)
        try e.apply("catppuccin")
        let dark = try XCTUnwrap(seen.looks.last)
        XCTAssertEqual(dark.dark, true)
        let latte = try XCTUnwrap(e.library.theme("catppuccin-latte"))
        try e.apply("catppuccin-latte")
        XCTAssertEqual(seen.looks.last?.dark, false)
        let want = MacSystem.accent(for: latte.palette, override: latte.meta.accent)
        XCTAssertEqual(seen.looks.last?.accent?.name, want.name)
        XCTAssertEqual(seen.looks.last?.accent?.value, want.value)
        XCTAssertEqual(dark.accent, ScenePalette(theme: try XCTUnwrap(e.library.theme("catppuccin"))).macAccent,
                       "the same accent the large preview shows")

        // Auto mode follows macOS's light/dark, so there's no light/dark to predict.
        try e.updateConfig { $0.auto = true }
        try e.apply("catppuccin")
        XCTAssertNil(seen.looks.last?.dark)
        XCTAssertNotNil(seen.looks.last?.accent)
    }

    func testSystemLookFollowsTheThemesAppearanceOverride() throws {
        let e = makeEngine(FakeSystem(mac: true))
        for t in e.library.themes {
            let look = SystemLook.expected(for: t, changing: ["macos-appearance"])
            XCTAssertEqual(look.dark, (t.meta.appearance ?? t.palette.mode) != "light", t.id)
            XCTAssertNil(look.accent)
        }
        XCTAssertTrue(SystemLook.expected(for: try XCTUnwrap(e.library.theme("nord")), changing: []).isEmpty)
    }
}

final class LookProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var _looks: [SystemLook] = []
    var looks: [SystemLook] { lock.lock(); defer { lock.unlock() }; return _looks }
    func record(_ l: SystemLook) { lock.lock(); _looks.append(l); lock.unlock() }
}

final class CommitProbe: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var ids: [String] = []
    private(set) var fileReady = false
    private(set) var slowBefore = false
    func record(_ id: String, fileReady: Bool, slowBefore: Bool) {
        lock.lock(); defer { lock.unlock() }
        ids.append(id); self.fileReady = fileReady; self.slowBefore = slowBefore
    }
}
