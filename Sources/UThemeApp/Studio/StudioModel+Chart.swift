#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// Studio tricks (docs/STUDIO.md "Studio tricks"): the Chart view's edits, the clash
/// nudges and the shade strip, all through `edit` so undo, history and autosave follow.
/// Locked keys are never changed here.
extension StudioModel {
    /// Sets several colours as one undo step, skipping locked keys. `color0–15` get a
    /// line only when they differ from what Omarchy derives (`ThemeDraft.setColor`).
    func setColors(_ name: String, _ values: [String: String]) {
        guard !values.isEmpty else { return }
        edit(name, manual: Array(values.keys)) { d in
            for k in values.keys.sorted() where !d.isLocked(k) { d.setColor(k, values[k]!) }
        }
    }

    var clashes: [PaletteAnalysis.Clash] { PaletteAnalysis.clashes(palette) }

    func nudgeApart(_ c: PaletteAnalysis.Clash) {
        guard let v = PaletteAnalysis.nudge(c, in: draft) else { NSSound.beep(); return }
        setColors("Nudge \(c.a) and \(c.b) Apart", v)
    }

    /// Even out a Chart row: lightness, or chroma with Shift held.
    func evenOut(_ row: PaletteAnalysis.Row, _ channel: PaletteAnalysis.Channel) {
        let v = PaletteAnalysis.evenOut(row, channel, in: draft)
        if v.isEmpty { NSSound.beep(); return }
        setColors("Even Out \(row.title) \(channel == .lightness ? "Lightness" : "Chroma")", v)
    }
}
#endif
