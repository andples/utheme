import XCTest
@testable import UThemeCore
import UThemeKit

/// The Studio's Roles list, contrast readouts and launch requests (app-side helpers kept
/// in UThemeKit so they're tested everywhere).
final class StudioRolesTests: XCTestCase {
    func testRolesListEveryKeyOnceAndOnlyRealKeys() {
        let keys = StudioRoles.keys
        XCTAssertEqual(Set(keys).count, keys.count, "a key is listed twice")
        // Every standard colour key is listed (mode is a switch, not a row).
        for k in ThemeDraft.standardKeys where k != "mode" {
            XCTAssertTrue(keys.contains(k), "\(k) missing from the Roles list")
        }
        // Every listed key is something Palette.resolve produces and a draft can hold.
        let resolved = Palette.resolve(raw: ["background": "#101010", "foreground": "#eeeeee", "accent": "#7aa2f7"]).values
        for k in keys {
            XCTAssertNotNil(resolved[k], "\(k) isn't a resolved key")
            XCTAssertTrue(ThemeDraft.isValidKey(k))
        }
        // cursor is always bright_foreground in Omarchy, so it isn't editable.
        XCTAssertFalse(keys.contains("cursor"))
    }

    func testContrastPartners() {
        let p = Palette.resolve(raw: ["background": "#000000", "foreground": "#ffffff", "red": "#222222",
                                      "selection": "#ffffff", "selection_foreground": "#000000"])
        let bg = StudioRoles.contrast(for: "background", in: p)
        XCTAssertEqual(bg.map(\.against), ["foreground"])
        XCTAssertEqual(bg[0].ratio, 21, accuracy: 0.01)
        XCTAssertEqual(bg[0].target, ThemeCheck.foregroundContrast)
        XCTAssertTrue(bg[0].passes)

        let red = StudioRoles.contrast(for: "red", in: p)
        XCTAssertEqual(red.map(\.against), ["background"])
        XCTAssertEqual(red[0].target, ThemeCheck.ansiContrast)
        XCTAssertFalse(red[0].passes)

        XCTAssertEqual(StudioRoles.contrast(for: "selection_foreground", in: p).map(\.against), ["selection"])
        XCTAssertEqual(StudioRoles.contrast(for: "foreground", in: p).map(\.against), ["background", "selection"])
        XCTAssertNil(StudioRoles.contrast(for: "bright_red", in: p).first?.target)
    }

    func testIssuesForKey() {
        var raw = ["background": "#000000", "foreground": "#ffffff"]
        for k in ThemeCheck.ansiKeys { raw[k] = "#c0c0c0" }
        raw["red"] = "#110000"
        let p = Palette.resolve(raw: raw)
        let all = ThemeCheck.issues(p)
        XCTAssertEqual(StudioRoles.issues(for: "red", in: all).map(\.kind), [.lowContrast])
        XCTAssertTrue(StudioRoles.issues(for: "blue", in: all).isEmpty)
    }

    func testRequestRoundTrips() {
        for r in [StudioRequest.blank, .theme("tokyo-night"), .draft("draft-1234abcd")] {
            XCTAssertEqual(StudioRequest(arguments: ["/path/UThemeApp"] + r.arguments), r)
            XCTAssertEqual(StudioRequest(userInfo: r.userInfo), r)
        }
        XCTAssertNil(StudioRequest(arguments: ["/path/UThemeApp", "--picker"]))
        XCTAssertEqual(StudioRequest(arguments: ["--studio", "--picker"]), .blank)
        XCTAssertNil(StudioRequest(userInfo: ["kind": "theme"]))
        XCTAssertNil(StudioRequest(userInfo: nil))
    }
}
