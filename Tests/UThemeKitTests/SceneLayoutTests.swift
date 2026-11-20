import Foundation
import XCTest
@testable import UThemeKit

/// The large preview's layout for any screen shape (SceneLayout): fills the screen, keeps
/// the hand-made 16:10 layout, and keeps every window on screen and clear of the folders.
final class SceneLayoutTests: XCTestCase {
    /// Screens in points: 16:10, MacBook Pro 14", 16:9, QHD, 21:9, small 16:9, 4:3, 32:9,
    /// 3:2, 5:4, portrait 9:16 and 3:4, and the 2000×1140 capture from the bug report.
    let screens: [CGSize] = [
        CGSize(width: 1440, height: 900), CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080),
        CGSize(width: 2560, height: 1440), CGSize(width: 3440, height: 1440), CGSize(width: 1366, height: 768),
        CGSize(width: 1024, height: 768), CGSize(width: 5120, height: 1440), CGSize(width: 1500, height: 1000),
        CGSize(width: 1280, height: 1024), CGSize(width: 1080, height: 1920), CGSize(width: 768, height: 1024),
        CGSize(width: 2000, height: 1140), CGSize(width: 1728, height: 1117),
    ]

    func testLogicalSizeHasTheScreensShape() {
        for s in screens {
            let l = SceneLayout.logicalSize(for: s)
            XCTAssertEqual(l.width / l.height, s.width / s.height, accuracy: 1e-9, "\(s)")
            XCTAssertGreaterThanOrEqual(l.width, SceneLayout.minWidth - 1e-9, "\(s)")
            XCTAssertGreaterThanOrEqual(l.height, SceneLayout.baseHeight - 1e-9, "\(s)")
            // Scaling it to the screen fills both directions at once: no bars.
            let scale = min(s.width / l.width, s.height / l.height)
            XCTAssertEqual(l.width * scale, s.width, accuracy: 1e-6)
            XCTAssertEqual(l.height * scale, s.height, accuracy: 1e-6)
        }
        XCTAssertEqual(SceneLayout.logicalSize(for: CGSize(width: 1440, height: 900)), SceneLayout.reference)
        XCTAssertEqual(SceneLayout.logicalSize(for: .zero), SceneLayout.reference, "an empty container gets the default")
    }

    /// At 1440×900 every window is where it was placed by hand before layouts existed.
    func testReferenceSizeKeepsTheHandMadeLayout() {
        let l = SceneLayout()
        XCTAssertEqual(l.notes, CGRect(x: 40, y: 66, width: 480, height: 500))
        XCTAssertEqual(l.browser, CGRect(x: 930, y: 86, width: 390, height: 560))
        // The editor is taller than the old 580 pt, which drew past its frame (its code needs 637).
        XCTAssertEqual(l.editor, CGRect(x: 330, y: 192, width: 610, height: 640))
        XCTAssertEqual(l.folders, CGPoint(x: 1328, y: 52))
        XCTAssertEqual(l.tmux, CGRect(x: 64, y: 62, width: 900, height: 650))
        XCTAssertEqual(l.lazygit, CGRect(x: 790, y: 300, width: 600, height: 480))
        XCTAssertNil(l.desktopTerminal)
        XCTAssertNil(l.extraTerminal)
        XCTAssertEqual(l.fullEditor, CGRect(x: 0, y: 30, width: 1440, height: 870))
    }

    func testWindowsStayOnScreenBelowTheMenuBar() {
        for s in screens {
            let l = SceneLayout(size: SceneLayout.logicalSize(for: s))
            let screen = CGRect(x: 0, y: SceneLayout.menuBarHeight, width: l.size.width, height: l.size.height - SceneLayout.menuBarHeight)
            for r in l.desktopWindows + l.terminalWindows + [l.fullEditor] {
                XCTAssertTrue(screen.contains(r), "\(s): \(r) is off screen \(screen)")
                XCTAssertGreaterThan(r.width, 300, "\(s): \(r) too small")
                XCTAssertGreaterThan(r.height, 300, "\(s): \(r) too small")
            }
            // Room under the front windows for the floating pill.
            XCTAssertLessThanOrEqual(l.editor.maxY, l.size.height - 66, "\(s)")
        }
    }

    /// The folders sit in the top-right corner, and no window covers them.
    func testFoldersAnchorTopRightAndStayClear() {
        for s in screens {
            let l = SceneLayout(size: SceneLayout.logicalSize(for: s))
            XCTAssertEqual(l.folders.x + SceneLayout.folderColumnWidth + SceneLayout.folderMargin, l.size.width, accuracy: 1e-9)
            XCTAssertEqual(l.folders.y, SceneLayout.folderTop)
            for r in l.desktopWindows {
                XCTAssertLessThanOrEqual(r.maxX, l.folders.x, "\(s): \(r) covers the folders")
            }
        }
    }

    /// The editor in front never hides the browser's tab column or the notes' sidebar, and
    /// wide screens use their width (windows grow, a fourth window appears).
    func testImportantContentStaysVisible() {
        for s in screens {
            let l = SceneLayout(size: SceneLayout.logicalSize(for: s))
            XCTAssertLessThanOrEqual(l.editor.maxX, l.browser.minX + 10, "\(s): editor over the browser's tabs")
            XCTAssertGreaterThanOrEqual(l.editor.minX, l.notes.minX + 120, "\(s): editor over the notes' sidebar")
            XCTAssertGreaterThan(l.editor.minY, l.notes.minY + 120, "\(s): notes' title hidden")
            XCTAssertGreaterThan(l.lazygit.minY, l.tmux.minY + 150, "\(s): tmux's top hidden")
            if let t = l.desktopTerminal {
                XCTAssertGreaterThanOrEqual(t.minX, l.editor.maxX - 60, "\(s)")
                XCTAssertLessThanOrEqual(t.maxX, l.browser.minX + 40, "\(s)")
            }
            if let t = l.extraTerminal {
                XCTAssertGreaterThanOrEqual(t.minX, l.tmux.maxX - 40, "\(s)")
                XCTAssertLessThanOrEqual(t.maxX, l.lazygit.minX + 40, "\(s)")
            }
        }
        let wide = SceneLayout(size: SceneLayout.logicalSize(for: CGSize(width: 5120, height: 1440)))
        XCTAssertNotNil(wide.desktopTerminal, "32:9 gets a fourth window")
        XCTAssertNotNil(wide.extraTerminal)
        let qhd = SceneLayout(size: SceneLayout.logicalSize(for: CGSize(width: 2560, height: 1440)))
        XCTAssertGreaterThan(qhd.editor.width, SceneLayout().editor.width, "16:9 windows grow with the width")
    }
}
