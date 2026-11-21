import XCTest
@testable import UThemeCore
import UThemeKit

final class FolderTests: XCTestCase {
    func testFoldersRoundTripInOrder() throws {
        var c = Config()
        c.file(["tokyo-night", "nord"], into: "Cool \"blues\"")
        c.file(["rose-pine-dawn"], into: "Light")
        let back = Config.parse(try TOML.parse(c.serialized()))
        XCTAssertEqual(back.folders, c.folders)
        XCTAssertEqual(back.folders.map(\.name), ["Cool \"blues\"", "Light"])
        XCTAssertFalse(Config().serialized().contains("[[folder]]"), "no folders until one is made")
    }

    func testFilingMovesBetweenFoldersAndDropsEmptyOnes() {
        var c = Config()
        c.file(["a", "b"], into: "One")
        c.file(["b"], into: "Two")
        XCTAssertEqual(c.folder(of: "b")?.name, "Two")
        XCTAssertEqual(c.folders.first?.themes, ["a"])
        c.unfile("a")
        XCTAssertEqual(c.folders.map(\.name), ["Two"], "an emptied folder goes away")
        XCTAssertEqual(c.freeFolderName("Two"), "Two 2")
        XCTAssertFalse(c.renameFolder("Two", to: "  "))
        c.file(["x"], into: "Other")
        XCTAssertFalse(c.renameFolder("Two", to: "Other"), "a taken name is refused")
        XCTAssertTrue(c.renameFolder("Two", to: "Dark"))
        XCTAssertEqual(c.folder(of: "b")?.name, "Dark")
    }

    func testAThemeIsReadIntoOneFolderOnly() throws {
        let toml = """
        [[folder]]
        name = "A"
        themes = ["x", "y"]
        [[folder]]
        name = "B"
        themes = ["y", "z"]
        """
        let c = Config.parse(try TOML.parse(toml))
        XCTAssertEqual(c.folders.map(\.themes), [["x", "y"], ["z"]])
    }

    func testTheOldDefaultHotkeyMovesToTheNewOne() throws {
        let c = Config.parse(try TOML.parse("hotkey = \"ctrl+opt+cmd+t\""))
        XCTAssertEqual(c.hotkey, "ctrl+cmd+t")
        XCTAssertEqual(Config.parse(try TOML.parse("hotkey = \"cmd+shift+y\"")).hotkey, "cmd+shift+y")
    }
}
