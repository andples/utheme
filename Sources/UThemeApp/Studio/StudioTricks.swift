#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// Studio tricks (docs/STUDIO.md "Studio tricks: Shuffle, harmonies, paths"): shuffle with
/// locks, harmonies, path recipes and taste nudges. The maths is `PaletteGen` (UThemeCore);
/// every change goes through `StudioModel.edit`, so undo, the history strip, autosave and
/// locks work as for any edit.
@MainActor
final class StudioTricks: ObservableObject {
    /// How far Shuffle may wander from the current recipe (0 = nowhere, 1 = anywhere).
    @Published var wildness = 0.5
    /// Path mode: the ANSI hues follow a curved OKLCH path through the recipe's dots.
    @Published var pathMode = false
    @Published var shift = 0.0
    @Published var curve = 0.5
    /// Likes this session (never saved).
    @Published var taste = PaletteGen.Taste()
    var shuffles = 0
    /// Stepping through the history strip with ⌘[ / ⌘]: where we are, and the newest
    /// snapshot from before stepping began (restoring adds snapshots past it).
    var historyCursor: Int?
    var historyEnd: Int?
}

extension StudioModel {
    /// The recipe tricks start from: the draft's own, or one from its accent.
    var trickRecipe: ThemeRecipe { PaletteGen.recipe(for: draft, known: recipe) }

    /// Re-makes unlocked keys from `r` (with the path when path mode is on) as one edit.
    func applyTrick(_ name: String, _ r: ThemeRecipe) {
        let t = tricks
        recipe = r
        edit(name) { d in
            d = t.pathMode ? PaletteGen.applyPath(d, recipe: r, shift: t.shift, curve: t.curve)
                           : ThemeGenerator.regenerate(d, recipe: r)
        }
    }

    /// Space / ⌘R: a new palette near the current one; locked keys stay.
    func shuffle(seed: UInt64 = UInt64.random(in: 0...UInt64.max)) {
        tricks.shuffles += 1
        let r = PaletteGen.shuffle(trickRecipe, wildness: tricks.wildness, taste: tricks.taste, seed: seed)
        // A distinct label per shuffle so the history strip keeps each one (same labels merge).
        applyTrick("Shuffle \(tricks.shuffles)", r)
    }

    /// ♥: Shuffle drifts toward what you like.
    func likeCandidate() {
        tricks.taste.like(trickRecipe)
        app.flash("Liked; shuffles lean toward \(tricks.taste.likes.count) liked palette\(tricks.taste.likes.count == 1 ? "" : "s")")
    }

    func skipCandidate() {
        tricks.taste.skip()
        shuffle()
    }

    func applyHarmony(_ h: PaletteGen.Harmony) {
        applyTrick("Harmony: \(h.title)", PaletteGen.applying(h, to: trickRecipe))
    }

    func setPathMode(_ on: Bool) {
        tricks.pathMode = on
        applyTrick(on ? "Path Recipe" : "Path Recipe Off", trickRecipe)
    }

    /// The shift knob: live during a drag (one undo step at the end).
    func setPathShift(_ degrees: Double) {
        tricks.shift = degrees
        guard tricks.pathMode else { return }
        applyTrick("Shift Path Hue", trickRecipe)
    }

    /// ⌘[ / ⌘]: back / forward through the history strip.
    func stepHistory(_ delta: Int) {
        let items = history.items
        guard !items.isEmpty else { return }
        let idx: Int
        if let c = tricks.historyCursor, let i = items.firstIndex(where: { $0.id == c }), items[i].colors == draft.colors {
            idx = i
        } else {
            idx = items.firstIndex { $0.id == currentHistoryID } ?? items.count - 1
            tricks.historyEnd = items[idx].id
        }
        let end = items.firstIndex { $0.id == tricks.historyEnd } ?? items.count - 1
        let next = idx + delta
        guard next >= 0, next <= end else { NSSound.beep(); return }
        showHistory = true
        restoreHistory(items[next])
        tricks.historyCursor = items[next].id
    }

    /// The Studio window's keys for tricks (from the window's key monitor). Space shuffles
    /// unless Compare is on (then Space swaps A/B and ⌘R shuffles); ⌘[ / ⌘] step history.
    func handleTrickKey(_ event: NSEvent, in w: NSWindow) -> Bool {
        guard w.attachedSheet == nil, !(w.firstResponder is NSText) else { return false }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers ?? ""
        if event.keyCode == 49 && mods.isEmpty && compareMode == .off { shuffle(); return true }
        guard mods == .command else { return false }
        switch key {
        case "r": shuffle(); return true
        case "[": stepHistory(-1); return true
        case "]": stepHistory(1); return true
        default: return false
        }
    }
}

// MARK: - toolbar button and panel

@MainActor
struct StudioTricksButton: View {
    @ObservedObject var studio: StudioModel
    @State private var show = false

    var body: some View {
        Button { show = true } label: { Label("Shuffle", systemImage: "dice") }
            .help("Shuffle unlocked colours (Space, or ⌘R while comparing), harmonies and path recipes")
            .popover(isPresented: $show, arrowEdge: .bottom) {
                StudioTricksPanel(studio: studio, tricks: studio.tricks)
            }
    }
}

@MainActor
struct StudioTricksPanel: View {
    @ObservedObject var studio: StudioModel
    @ObservedObject var tricks: StudioTricks

    var body: some View {
        let _ = studio.revision
        let r = studio.trickRecipe
        VStack(alignment: .leading, spacing: 12) {
            Text("Shuffle").font(.headline)
            HStack {
                Text("Wildness").font(.caption)
                Slider(value: $tricks.wildness, in: 0...1)
                Text(String(format: "%.2f", tricks.wildness)).font(.caption.monospacedDigit()).frame(width: 32)
            }
            HStack {
                Button { studio.shuffle() } label: { Label("Shuffle", systemImage: "dice") }
                    .keyboardShortcut("r", modifiers: .command)
                Button { studio.likeCandidate() } label: { Label("Like", systemImage: "heart") }
                    .help("Shuffles lean toward palettes you like (this session only)")
                Button("Skip") { studio.skipCandidate() }
                Spacer()
                if !tricks.taste.likes.isEmpty {
                    Text("♥ \(tricks.taste.likes.count)").font(.caption).foregroundStyle(.secondary)
                    Button("Forget") { tricks.taste = PaletteGen.Taste() }.controlSize(.small)
                }
            }
            Text("Space shuffles in the Studio window (⌘R while comparing). ⌘[ / ⌘] step through the history strip. Locked colours stay.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Divider()
            Text("Harmonies").font(.headline)
            ForEach(PaletteGen.Harmony.allCases) { h in
                Button { studio.applyHarmony(h) } label: {
                    HStack(spacing: 4) {
                        swatch(r.accent)
                        ForEach(Array(PaletteGen.harmony(h, accent: r.accent).enumerated()), id: \.offset) { swatch($0.element) }
                        Text(h.title).font(.callout).padding(.leading, 6)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Set the second and third dots to a \(h.title.lowercased()) set and regenerate unlocked colours")
            }

            Divider()
            Toggle(isOn: Binding(get: { tricks.pathMode }, set: { studio.setPathMode($0) })) {
                Text("Path recipe").font(.headline)
            }
            Text("ANSI colours follow a curved path through the recipe's dots (one dot: a mono path). Good for duotone and mono themes.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 3) {
                ForEach(Array(PaletteGen.path(PaletteGen.anchors(r), count: 6, shift: tricks.shift, curve: tricks.curve).enumerated()), id: \.offset) {
                    swatch(RGB(oklch: $0.element))
                }
            }
            HStack {
                Text("Shift hue").font(.caption)
                Slider(value: Binding(get: { tricks.shift }, set: { studio.setPathShift($0) }), in: -180...180) { editing in
                    if editing { studio.beginGesture() } else { studio.endGesture("Shift Path Hue") }
                }
                Text("\(Int(tricks.shift))°").font(.caption.monospacedDigit()).frame(width: 36)
            }
            .disabled(!tricks.pathMode)
            HStack {
                Text("Curve").font(.caption)
                Slider(value: $tricks.curve, in: 0...1) { editing in
                    if !editing && tricks.pathMode { studio.applyTrick("Path Curve", studio.trickRecipe) }
                }
            }
            .disabled(!tricks.pathMode)
        }
        .padding(14)
        .frame(width: 340)
    }

    private func swatch(_ c: RGB) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Color(c)).frame(width: 22, height: 22)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.15)))
    }
}
#endif
