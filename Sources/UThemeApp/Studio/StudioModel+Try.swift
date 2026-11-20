#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// A/B compare: how the canvas shows the draft against another theme.
enum CompareMode: String, CaseIterable, Identifiable {
    case off = "Off", sideBySide = "Side by Side", split = "Split"
    var id: String { rawValue }
}

/// What the draft is compared with.
enum CompareSource: Equatable {
    /// The theme as last saved (or as opened); the applied theme for a new draft.
    case saved
    /// Any theme in the library.
    case theme(String)
}

/// The B side, ready to draw.
struct CompareSide: Equatable {
    var name: String
    /// "Saved", "Applied now", "Library"…
    var caption: String
    var palette: Palette
    var accentOverride: String?
    var wallpaper: URL?
}

/// Studio phase 3 (docs/STUDIO.md "Try and compare"): trying the draft on the system,
/// A/B compare, the history strip, and the draft's pictures.
extension StudioModel {
    // MARK: - try on system

    /// The draft is applied to the real apps on trial right now.
    var isTrying: Bool { app.trial?.draftID == draft.id }

    /// Applies the draft as it is to everything enabled, without saving it
    /// (Engine.tryDraft). It goes back to the theme from before unless kept.
    func tryOnSystem() {
        trialTimer?.invalidate()
        app.tryDraft(draft)
    }

    /// Edits while trying re-apply, at most once a second (a slider drag doesn't
    /// re-theme every app on every frame). Each re-apply restarts the countdown.
    func scheduleTrialRefresh() {
        trialTimer?.invalidate()
        trialTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isTrying else { return }
                self.app.tryDraft(self.draft)
            }
        }
    }

    /// Keep: save the draft (as Save does), then apply the saved theme for real.
    func keepTrial() {
        guard isTrying else { return }
        trialTimer?.invalidate()
        app.pauseTrial()
        save(keepTrial: true)
    }

    func revertTrial() {
        trialTimer?.invalidate()
        if isTrying { app.revertTrial() }
    }

    // MARK: - history strip

    /// A new draft's strip starts with how it was opened; a restored draft gets the strip
    /// autosaved with it.
    func startHistory(dirty: Bool) {
        history = dirty ? DraftHistory.load(from: app.engine.paths.studioDraftDir(draft.id)) : DraftHistory()
        history.record(draft, label: history.items.isEmpty ? "Opened" : "Restored")
    }

    func recordHistory(_ label: String) {
        history.record(draft, label: label)
    }

    /// The snapshot whose values the draft has now, if any (highlighted in the strip).
    var currentHistoryID: Int? {
        history.items.last { item in
            item.colors == draft.colors && Set(item.locked) == draft.locked
                && item.lightModeFile == draft.lightModeFile && item.name == draft.meta.name
        }?.id
    }

    /// Back to a snapshot's colours (one undoable step, and a new snapshot in the strip).
    func restoreHistory(_ item: DraftHistory.Item) {
        previewItem = nil
        let when = item.date.formatted(date: .omitted, time: .shortened)
        edit("Back to \(when)") { DraftHistory.restore(item, into: &$0) }
    }

    /// What the canvas draws: a snapshot being scrubbed in the strip, else the draft.
    var displayPalette: Palette { previewItem?.palette ?? palette }

    // MARK: - A/B compare

    /// Loads the B side for `compareSource` on the worker.
    func loadCompare() {
        let source = compareSource, d = draft, current = app.currentID
        app.work({ e -> CompareSide? in
            func side(_ t: Theme, _ caption: String) -> CompareSide {
                CompareSide(name: t.name, caption: caption, palette: t.palette, accentOverride: t.meta.accent,
                            wallpaper: t.preferredBackground)
            }
            switch source {
            case .theme(let id):
                return e.library.theme(id).map { side($0, $0.origin == .builtin ? "Built-in" : "Your theme") }
            case .saved:
                if let saved = d.savedVersion() {
                    return CompareSide(name: saved.name, caption: "As saved", palette: saved.palette,
                                       accentOverride: saved.meta.accent, wallpaper: saved.preferredBackground)
                }
                if let id = current, let t = e.library.theme(id) { return side(t, "Applied now") }
                return e.library.themes.first.map { side($0, "Library") }
            }
        }) { [weak self] r in
            guard let self, source == self.compareSource, case .success(let s) = r else { return }
            self.compareSide = s
        }
    }

    func compare(with source: CompareSource) {
        compareSource = source
        if compareMode == .off { compareMode = .sideBySide }
        loadCompare()
    }

    /// The draft (A) and B swap places (Space).
    func swapCompare() {
        guard compareMode != .off else { return }
        compareSwapped.toggle()
    }

    /// Colours that differ between the draft and B, most different first.
    var compareDifferences: [ThemeCompare.Difference] {
        guard let b = compareSide else { return [] }
        return ThemeCompare.differences(palette, b.palette)
    }

    // MARK: - pictures

    /// Adds pictures (copied into the draft's own folder, so the originals can go).
    func addPictures(_ urls: [URL]) {
        var failed: [String] = []
        let paths = app.engine.paths
        edit(urls.count == 1 ? "Add Picture" : "Add Pictures") { d in
            for u in urls {
                do { try d.addBackground(u, paths: paths) } catch { failed.append("\(error)") }
            }
        }
        if !failed.isEmpty { app.flash(failed.joined(separator: "; ")) }
    }

    func removePicture(at i: Int) {
        edit("Remove Picture") { $0.removeBackground(at: i) }
    }

    func movePicture(from: Int, to: Int) {
        edit("Reorder Pictures") { $0.moveBackground(from: from, to: to) }
    }

    func setPreferredPicture(_ url: URL) {
        // Named even when it's the first, so a later reorder doesn't change the pick.
        edit("Choose Wallpaper") { d in
            d.meta.wallpaper = d.backgrounds.contains(url) ? "backgrounds/" + url.lastPathComponent : nil
        }
    }

    /// The draft's unlocked colours from a picture (WallpaperTheme's analysis), as one
    /// undoable step. Locked keys stay, and so does light/dark unless `keepMode` is off.
    func extractPalette(from url: URL, keepMode: Bool = true) {
        guard extracting == nil else { return }
        extracting = url
        let d = draft
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = d.extractingPalette(pixels: Thumbnails.pixels(url), keepMode: keepMode)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.extracting = nil
                    guard let (next, recipe) = out else {
                        self.app.flash("Couldn't read any colours from \(url.lastPathComponent)")
                        return
                    }
                    self.recipe = recipe
                    let changed = next.changedKeys(from: self.draft).count
                    self.edit("Palette from Picture") { $0 = Self.merge(next, into: $0) }
                    let locked = self.draft.locked.count
                    self.app.flash("Took \(changed) colour\(changed == 1 ? "" : "s") from \(url.lastPathComponent)"
                                   + (locked > 0 ? "; \(locked) locked stayed" : "") + ". ⌘Z undoes it.")
                }
            }
        }
    }

    /// The extracted colours applied over whatever the draft is now (edits made while the
    /// picture was being read survive in keys the extraction didn't touch).
    static func merge(_ extracted: ThemeDraft, into d: ThemeDraft) -> ThemeDraft {
        var out = d
        for key in ThemeDraft.standardKeys where !d.isLocked(key) { out.set(key, extracted[key]) }
        return out
    }
}
#endif
