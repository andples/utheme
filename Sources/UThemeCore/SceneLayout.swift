import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGSize/CGRect Equatable on Darwin (Foundation alone lacks it)
#endif

/// Where the large preview's windows sit (docs/NEXT.md track C), for a scene of any size.
///
/// The scene is laid out in points at the screen's own size (`logicalSize(for:)`) and drawn
/// at scale 1, like real windows on a real desktop: nothing is ever scaled up, so text and
/// edges stay pixel-crisp (a 900-pt scene scaled up to a 1117-pt screen looked grainy).
/// Windows keep real point sizes; a bigger screen gets more room around them (and very
/// wide ones a fourth window), a smaller one overlaps them more. Only a container smaller
/// than any Mac screen (a small Store window) gets a bigger scene of its shape, scaled
/// down to fit.
///
/// At 1440×900 every frame is the original hand-placed one; other sizes grow or shrink the
/// gaps and windows from there, within limits, from 1000×640 up to 6K, wide and portrait.
///
/// Pure geometry (no SwiftUI), so it's tested on Linux (SceneLayoutTests).
public struct SceneLayout: Sendable, Equatable {
    /// The size the hand-placed layout was made for (a 16:10 MacBook screen).
    public static let reference = CGSize(width: 1440, height: 900)
    /// The smallest scene laid out: a smaller container gets a scene of its shape at least
    /// this big, scaled down. Every Mac screen (in points) is at least this big.
    public static let minWidth: CGFloat = 1000
    public static let minHeight: CGFloat = 640
    public static let menuBarHeight: CGFloat = 30

    /// The desktop folders' column: its width and its gap to the screen's right edge.
    public static let folderColumnWidth: CGFloat = 100
    public static let folderMargin: CGFloat = 12
    public static let folderTop: CGFloat = 52

    public let size: CGSize

    // Desktop page, back to front: notes, browser, (extra terminal on wide scenes), editor.
    public let notes: CGRect
    public let browser: CGRect
    public let desktopTerminal: CGRect?
    public let editor: CGRect
    /// The folders column's top-left corner.
    public let folders: CGPoint

    // Terminal page: tmux behind, lazygit in front, and a plain terminal on wide scenes.
    public let tmux: CGRect
    public let lazygit: CGRect
    public let extraTerminal: CGRect?

    /// The editor page's full-screen window (everything under the menu bar).
    public var fullEditor: CGRect {
        CGRect(x: 0, y: Self.menuBarHeight, width: size.width, height: size.height - Self.menuBarHeight)
    }

    /// The scene size for a screen (or any container) of `screen` points: the screen's own
    /// size, drawn at scale 1; for a container smaller than `minWidth`×`minHeight`, the
    /// smallest size of the same shape that's at least that big (scaled down to fit).
    public static func logicalSize(for screen: CGSize) -> CGSize {
        guard screen.width > 1, screen.height > 1 else { return reference }
        let up = max(1, minWidth / screen.width, minHeight / screen.height)
        return CGSize(width: screen.width * up, height: screen.height * up)
    }

    public init(size: CGSize = SceneLayout.reference) {
        self.size = size
        let w = size.width, h = size.height
        // How much bigger (or smaller) than the reference; growth on the right of the
        // screen also pushes the outer windows a little away from the edges.
        let ex = w - Self.reference.width, ey = h - Self.reference.height
        let grow = max(0, ex), growY = max(0, ey)
        let edge = grow * 0.04
        /// `v` kept within lo…hi; when the room is smaller than `lo`, `hi` wins.
        func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { min(max(v, lo), hi) }

        folders = CGPoint(x: w - Self.folderMargin - Self.folderColumnWidth, y: Self.folderTop)
        // Windows stay left of the folders.
        let windowsRight = folders.x - 8

        // Notes, top left.
        let notesW = clamp(480 + ex * 0.2, 380, 640)
        let notesH = clamp(500 + ey * 0.3, 400, min(900, h - 66 - 60))
        notes = CGRect(x: 40 + edge, y: 66, width: notesW, height: notesH)

        // Browser, right, beside the folders.
        let browserW = clamp(390 + ex * 0.15, 360, 560)
        let browserH = clamp(560 + ey * 0.3, 440, min(1000, h - 86 - 60))
        browser = CGRect(x: windowsRight - edge - browserW, y: 86, width: browserW, height: browserH)

        // Editor, in front, between the notes and the browser, overlapping the browser by
        // only a sliver so its tabs stay visible. Below the notes' title bar; tall enough
        // for its 26 lines of code and its chrome (637 pt) where the screen allows, ending
        // above the pill.
        let editorY = 192 + growY * 0.25
        let editorH = clamp(640 + ey * 0.4, 460, min(1100, h - editorY - 68))
        let left = notes.minX + notes.width * 0.6, right = browser.minX + 10
        let editorMax: CGFloat = 1000, editorMin: CGFloat = 470
        var ex0: CGFloat, ew: CGFloat
        if right - left >= editorMax {
            ew = editorMax
            ex0 = left + ((right - left) - editorMax) * 0.35
        } else if right - left >= editorMin {
            ew = clamp(610 + ex * 0.3, editorMin, right - left)
            ex0 = right - ew
        } else {
            // Narrow: reach further over the notes, never past their sidebar.
            ew = editorMin
            ex0 = max(notes.minX + 120, right - ew)
            ew = right - ex0
        }
        editor = CGRect(x: ex0, y: editorY, width: ew, height: editorH)

        // Very wide: a terminal in the wallpaper between the editor and the browser.
        let gapL = editor.maxX - 60, gapR = browser.minX + 40
        if gapR - gapL >= 480 {
            let tw = min(720, gapR - gapL - 40)
            desktopTerminal = CGRect(x: gapL + (gapR - gapL - tw) / 2, y: 140 + growY * 0.15,
                                     width: tw, height: clamp(440 + ey * 0.3, 380, min(860, h - 200)))
        } else {
            desktopTerminal = nil
        }

        // Terminal page.
        let tmuxW = clamp(900 + ex * 0.45, 700, 1500)
        tmux = CGRect(x: 64 + edge, y: 62, width: tmuxW, height: clamp(650 + ey * 0.5, 560, min(1200, h - 62 - 80)))
        let lgW = clamp(600 + ex * 0.25, 480, 900)
        // Low enough to leave tmux's top in sight; higher on short screens.
        let lgY = max(tmux.minY + 160, 300 + ey * 0.3)
        lazygit = CGRect(x: w - 50 - edge - lgW, y: lgY, width: lgW,
                         height: clamp(480 + ey * 0.3, 400, min(900, h - lgY - 90)))
        let tGapL = tmux.maxX - 40, tGapR = lazygit.minX + 40
        if tGapR - tGapL >= 480 {
            let tw = min(680, tGapR - tGapL - 40)
            extraTerminal = CGRect(x: tGapL + (tGapR - tGapL - tw) / 2, y: 120 + growY * 0.1, width: tw,
                                   height: clamp(420 + ey * 0.2, 380, min(760, h - 240)))
        } else {
            extraTerminal = nil
        }
    }

    /// Every window frame on the desktop page, back to front.
    public var desktopWindows: [CGRect] { [notes, browser] + (desktopTerminal.map { [$0] } ?? []) + [editor] }
    /// Every window frame on the terminal page, back to front.
    public var terminalWindows: [CGRect] { [tmux] + (extraTerminal.map { [$0] } ?? []) + [lazygit] }
}
