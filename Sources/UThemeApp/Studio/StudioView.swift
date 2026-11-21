#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The Theme Studio (docs/STUDIO.md, phase 1): Roles on the left, the canvas of live
/// previews in the middle, the Inspector on the right, and a toolbar with name, mode,
/// undo/redo, Regenerate, share code and Save.
@MainActor
struct StudioView: View {
    @ObservedObject var studio: StudioModel
    @ObservedObject var app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            StudioToolbar(studio: studio, app: app)
            Divider()
            if let t = app.trial, t.draftID == studio.draft.id { StudioTrialBanner(studio: studio, app: app, trial: t) }
            if !studio.autosaved.isEmpty { restoreBanner }
            HStack(spacing: 0) {
                StudioRolesList(studio: studio)
                    .frame(width: 250)
                Divider()
                StudioCentreView(studio: studio)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                StudioInspector(studio: studio)
                    .frame(width: 300)
            }
            if let m = app.message {
                Divider()
                Text(m).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 5)
            }
        }
        .frame(minWidth: 1040, minHeight: 640)
        // ⌘S save, ⌘Z / ⇧⌘Z undo / redo (also in the Edit menu, through the window).
        .background {
            Button("") { studio.save() }.keyboardShortcut("s", modifiers: .command)
            Button("") { studio.save(apply: true) }.keyboardShortcut("s", modifiers: [.command, .option])
            Button("") { studio.tryOnSystem() }.keyboardShortcut("t", modifiers: .command)
            Button("") { studio.showHistory.toggle() }.keyboardShortcut("y", modifiers: .command)
        }
    }

    /// Drafts left unsaved last time (autosaved to the scratch folder).
    private var restoreBanner: some View {
        let first = studio.autosaved[0]
        let more = studio.autosaved.count - 1
        return HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
            Text("Unsaved draft “\(first.name)”" + (more > 0 ? " and \(more) more" : "") + " from last time.")
                .font(.callout)
            Spacer()
            if more > 0 {
                Menu("Restore…") {
                    ForEach(studio.autosaved, id: \.id) { d in
                        Button(d.name + (d.themeID.map { " (\($0))" } ?? "")) { studio.restore(d) }
                    }
                }
                .fixedSize()
            } else {
                Button("Restore") { studio.restore(first) }
            }
            Button("Discard") { studio.discardAutosaved(first) }
                .help("Delete this autosaved draft")
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.12))
    }
}

// MARK: - toolbar

@MainActor
struct StudioToolbar: View {
    @ObservedObject var studio: StudioModel
    @ObservedObject var app: AppModel
    @State private var name = ""
    @State private var showRegenerate = false
    @State private var showPictures = false
    @State private var showAdjust = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        let _ = studio.revision
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                TextField("Theme name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: 280)
                    .focused($nameFocused)
                    .onSubmit { studio.setName(name) }
                    .onChange(of: nameFocused) { _, f in if !f && name != studio.draft.name { studio.setName(name) } }
                    .onChange(of: studio.draft.name) { _, n in if !nameFocused { name = n } }
                    .onAppear { name = studio.draft.name }
                Text(studio.saveNote + (studio.isDirty ? " · edited" : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("", selection: Binding(get: { studio.isLight }, set: { studio.setMode(light: $0) })) {
                Text("Dark").tag(false)
                Text("Light").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 120)
            .help("mode in colors.toml")

            Spacer()

            if let code = studio.savedCode {
                SavedCodeStrip(code: code) { studio.copyShareCode() }
            }

            HStack(spacing: 2) {
                Button { studio.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!studio.undoManager.canUndo)
                    .help(studio.undoManager.canUndo ? "Undo \(studio.undoManager.undoActionName) (⌘Z)" : "Undo (⌘Z)")
                Button { studio.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!studio.undoManager.canRedo)
                    .help(studio.undoManager.canRedo ? "Redo \(studio.undoManager.redoActionName) (⇧⌘Z)" : "Redo (⇧⌘Z)")
            }
            .buttonStyle(.borderless)

            Button { showRegenerate = true } label: { Label("Regenerate", systemImage: "wand.and.stars") }
                .help("Re-make every unlocked colour from a few dots, like the maker")
                .popover(isPresented: $showRegenerate, arrowEdge: .bottom) {
                    RegeneratePanel(studio: studio) { showRegenerate = false }
                }
            StudioTricksButton(studio: studio)

            Button { showAdjust = true } label: { Label("Adjust", systemImage: "slider.horizontal.3") }
                .help("Whole-palette knobs: hue, chroma, lightness, warmth, contrast, harmonize, brights")
                .popover(isPresented: $showAdjust, arrowEdge: .bottom) { StudioAdjustPanel(studio: studio) }

            Button { showPictures = true } label: {
                Label(studio.draft.backgrounds.isEmpty ? "Pictures" : "Pictures (\(studio.draft.backgrounds.count))", systemImage: "photo.on.rectangle")
            }
            .help("The theme's wallpapers: add, order, choose one, take colours from a picture")
            .popover(isPresented: $showPictures, arrowEdge: .bottom) {
                StudioPicturesPanel(studio: studio)
            }

            StudioContrastButton(studio: studio)

            Toggle(isOn: $studio.showHistory) { Label("History", systemImage: "clock.arrow.circlepath") }
                .toggleStyle(.button)
                .help("Snapshots of the colours over time: point to preview, click to go back (⌘Y)")

            Button { studio.copyShareCode() } label: { Image(systemName: "link") }
                .help("Copy this theme's share code (ut1-…)")

            Button { studio.tryOnSystem() } label: {
                Label(studio.isTrying ? "Trying…" : "Try", systemImage: "play.circle")
            }
            .help(studio.isTrying ? "On your Mac now; click to apply the latest edits again (⌘T)"
                  : "Apply this draft to your apps for \(AppModel.draftTrialSeconds) s without saving it; it goes back unless you keep it (⌘T)")
            .disabled(app.currentID == nil && app.trial == nil)

            Menu {
                Button("Save and Apply") { studio.save(apply: true) }
                Button("Revert to Saved") { studio.revertToSaved() }.disabled(!studio.canRevert)
                Divider()
                Button("Show Saved Theme in Finder") {
                    if let dir = studio.draft.sourceDirectory { NSWorkspace.shared.activateFileViewerSelecting([dir]) }
                }
                .disabled(studio.draft.sourceDirectory == nil || !studio.savesInPlace)
            } label: {
                Text(studio.saving ? "Saving…" : "Save")
            } primaryAction: {
                studio.save()
            }
            .menuStyle(.borderedButton)
            .fixedSize()
            .disabled(studio.saving)
            .help("Save to your themes (⌘S); ⌥⌘S saves and applies")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
}

/// While the draft is on trial: what's happening, the countdown, Revert and Keep.
@MainActor
struct StudioTrialBanner: View {
    @ObservedObject var studio: StudioModel
    @ObservedObject var app: AppModel
    let trial: Trial

    var body: some View {
        let back = app.theme(trial.previousID)?.name ?? trial.previousID ?? "the theme from before"
        HStack(spacing: 10) {
            Image(systemName: "play.circle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Trying “\(studio.draft.name)” on your Mac: back to \(back) in \(trial.secondsLeft) s")
                    .font(.callout.weight(.medium))
                Text("Not saved. Edits apply to your apps a second after you make them, and restart the countdown.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if app.busy { ProgressView().controlSize(.small) }
            Button("Revert") { studio.revertTrial() }
                .help("Go back to \(back) now")
            Button("Keep and Save") { studio.keepTrial() }
                .keyboardShortcut(.defaultAction)
                .help(studio.saveNote + ", then apply it for real")
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color.orange.opacity(0.14))
    }
}

/// After a save: the share code, to paste in chat.
struct SavedCodeStrip: View {
    let code: String
    let copy: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(code).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                .frame(maxWidth: 200)
                .help("The share code of the saved theme")
            Button("Copy", action: copy).controlSize(.small)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(.quaternary))
    }
}

// MARK: - regenerate

/// The generator as a tool: dots, mode and intensity; only unlocked keys change.
@MainActor
struct RegeneratePanel: View {
    @ObservedObject var studio: StudioModel
    let close: () -> Void
    @State private var dots: [OKLCH] = []
    @State private var intensity = 0.35
    @State private var light = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Regenerate unlocked colours").font(.headline)
            ColorPad(dots: $dots, lightness: light ? 0.62 : 0.72)
                .frame(width: 300, height: 170)
            HStack {
                Button { if dots.count < 3 { dots.append(OKLCH(L: 0.72, C: 0.12, h: ((dots.last?.h ?? 0) + 120).truncatingRemainder(dividingBy: 360))) } } label: {
                    Image(systemName: "plus.circle")
                }.disabled(dots.count >= 3).help("Add a colour")
                Button { if dots.count > 1 { dots.removeLast() } } label: { Image(systemName: "minus.circle") }
                    .disabled(dots.count <= 1).help("Remove a colour")
                Spacer()
                Picker("", selection: $light) { Text("Dark").tag(false); Text("Light").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 110)
            }
            .buttonStyle(.borderless)
            HStack {
                Text("Background tint").font(.caption)
                Slider(value: $intensity, in: 0...1)
            }
            let locked = studio.draft.locked.count
            Text(locked == 0 ? "Nothing is locked: every colour will change. Lock a colour in the Inspector to keep it."
                 : "\(locked) locked colour\(locked == 1 ? "" : "s") stay\(locked == 1 ? "s" : "") as they are.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Regenerate") {
                    studio.regenerate(recipe)
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 330)
        .onAppear(perform: seed)
    }

    private var recipe: ThemeRecipe {
        let d = dots.isEmpty ? [studio.palette.accent.oklch] : dots
        return ThemeRecipe(accent: RGB(oklch: d[0]),
                           secondary: d.count > 1 ? RGB(oklch: d[1]) : nil,
                           tertiary: d.count > 2 ? RGB(oklch: d[2]) : nil,
                           mode: light ? .light : .dark, intensity: intensity, name: studio.draft.name)
    }

    /// From the recipe the draft came from, or from its accent.
    private func seed() {
        light = studio.isLight
        if let r = studio.recipe {
            dots = [r.accent.oklch] + [r.secondary, r.tertiary].compactMap { $0?.oklch }
            intensity = r.intensity
        } else {
            dots = [studio.palette.accent.oklch]
        }
    }
}
#endif
