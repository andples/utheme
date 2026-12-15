#if os(macOS)
import AppKit
import Combine
import SwiftUI
import UThemeKit

/// What to open the Studio on.
enum StudioSource {
    /// A new draft from the maker's defaults.
    case blank
    /// Whatever is open now (or a blank draft when nothing is).
    case current
    /// A theme from the library (built-ins and other folders save as a copy).
    case theme(Theme)
    /// The maker's current recipe ("Open in Studio"), with its picture if it has one.
    case recipe(ThemeRecipe, background: URL?)
    /// A draft loaded from the scratch folder.
    case draft(ThemeDraft)
}

/// The Theme Studio window (docs/STUDIO.md): a normal, resizable window that can go full
/// screen. While it's open utheme is a regular app (Dock icon, ⌘-Tab, menu bar); when it
/// closes, utheme goes back to being a menu bar accessory.
extension AppDelegate {
    static let studioWindowID = "studio"

    static var defaultRecipe: ThemeRecipe {
        ThemeRecipe(accent: RGB(oklch: OKLCH(L: 0.72, C: 0.14, h: 265)),
                    mode: AppModel.systemIsDark ? .dark : .light, name: "My Theme")
    }

    func showStudio(_ source: StudioSource) {
        closePicker(returnFocus: false)
        var draft: ThemeDraft
        var recipe: ThemeRecipe?
        var dirty = true
        switch source {
        case .current:
            if studio != nil { return frontStudio() }
            return showStudio(.blank)
        case .blank:
            recipe = Self.defaultRecipe
            draft = ThemeDraft(recipe: recipe!)
            // Nothing worth keeping until it's edited (no autosave, no "save changes?").
            dirty = false
        case .theme(let t):
            if let s = studio, s.draft.sourceDirectory?.standardizedFileURL == t.directory.standardizedFileURL {
                return frontStudio()
            }
            do { draft = try ThemeDraft(theme: t) } catch {
                model.flash("Couldn't open \(t.name) in the Studio: \(error)")
                return
            }
            dirty = false
        case .recipe(let r, let bg):
            recipe = r
            draft = ThemeDraft(recipe: r)
            if let bg {
                draft.backgrounds = [bg]
                draft.setPreferredBackground(bg)
            }
        case .draft(let d):
            if let s = studio, s.draft.id == d.id { return frontStudio() }
            draft = d
        }

        if let s = studio {
            // Switching drafts: unsaved changes stay autosaved, offered next time.
            if s.isDirty {
                s.autosaveNow()
                model.flash("Your changes to “\(s.draft.name)” are kept as a draft")
            } else {
                s.discard()
            }
            s.replace(with: draft, recipe: recipe, dirty: dirty)
            return frontStudio()
        }

        let s = StudioModel(app: model, draft: draft, recipe: recipe, dirty: dirty)
        studio = s
        let host = NSHostingController(rootView: StudioView(studio: s, app: model).followsAppLook())
        host.sizingOptions = [.minSize]
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.contentViewController = host
        w.title = "Theme Studio"
        w.isReleasedWhenClosed = false
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.tabbingMode = .disallowed
        w.identifier = NSUserInterfaceItemIdentifier(Self.studioWindowID)
        w.delegate = self
        if let screen = NSScreen.main?.visibleFrame {
            w.setContentSize(NSSize(width: min(1440, screen.width * 0.9), height: min(900, screen.height * 0.9)))
        }
        w.center()
        windows[Self.studioWindowID] = w

        // Title and the close button's "edited" dot follow the draft.
        s.$revision.receive(on: RunLoop.main).sink { [weak s, weak w] _ in
            DispatchQueue.main.async {
                guard let s, let w else { return }
                MainActor.assumeIsolated {
                    w.title = "\(s.draft.name) — Theme Studio"
                    w.isDocumentEdited = s.isDirty
                }
            }
        }.store(in: &studioObservers)

        // Space swaps A and B while comparing (not while typing in a field).
        studioKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak w] event in
            if let w, event.window === w, let s = self?.studio, s.handleTrickKey(event, in: w) { return nil }  // StudioTricks
            guard let self, let w, event.window === w, w.attachedSheet == nil, let s = self.studio,
                  event.keyCode == 49, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  s.compareMode != .off, !(w.firstResponder is NSText) else { return event }
            s.swapCompare()
            return nil
        }

        // A Dock icon and ⌘-Tab while the Studio is open (STUDIO.md Q3, proposed yes).
        updateActivationPolicy()
        frontStudio()    }

    private func frontStudio() {
        guard let w = windows[Self.studioWindowID] else { return }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        // Don't start in the name field: typing and ⌘Z belong to the Studio until you click it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak w] in
            MainActor.assumeIsolated { _ = w?.makeFirstResponder(nil) }
        }
    }

    func studioWillClose() {
        studioObservers.removeAll()
        if let m = studioKeyMonitor { NSEvent.removeMonitor(m) }
        studioKeyMonitor = nil
        if let s = studio {
            // A draft on trial goes back when its window closes (Keep is the way to keep it).
            s.revertTrial()
            model.keepDraftTrial = nil
            let paths = model.engine.paths
            model.work({ _ in ThemeDraft.prunePictures(paths: paths, keep: []) }) { _ in }
        }
        studio = nil
        DispatchQueue.main.async { [weak self] in self?.updateActivationPolicy() }
    }

    // MARK: requests from the CLI

    @objc func studioRequested(_ n: Notification) {
        guard let r = StudioRequest(userInfo: n.userInfo) else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.handle(r) } }
    }

    func handle(_ r: StudioRequest) {
        switch r {
        case .blank:
            showStudio(.blank)
        case .theme(let id):
            model.work({ e -> Theme? in
                e.reload()
                return e.library.theme(id)
            }) { [weak self] res in
                guard let self else { return }
                if case .success(let t?) = res { self.showStudio(.theme(t)) } else { self.model.flash("No theme “\(id)”") }
            }
        case .draft(let id):
            // A draft id is a folder name inside the studio folder, nothing else.
            guard !id.isEmpty, !id.contains("/"), !id.hasPrefix(".") else { return }
            model.work({ e in try ThemeDraft.loadScratch(e.paths.studioDraftDir(id)) }) { [weak self] res in
                guard let self else { return }
                switch res {
                case .success(let d): self.showStudio(.draft(d))
                case .failure(let error): self.model.flash("Couldn't open the draft: \(error)")
                }
            }
        }
    }

    // MARK: window delegate bits

    /// Closing with unsaved changes: save, keep them as an autosaved draft, or discard.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender.identifier?.rawValue == Self.studioWindowID, let s = studio, s.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save your changes to “\(s.draft.name)”?"
        alert.informativeText = s.saveNote + ". If you keep it as a draft, the Studio offers it again next time."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Keep as Draft")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: sender) { response in
            MainActor.assumeIsolated {
                switch response {
                case .alertFirstButtonReturn:
                    s.save { ok in if ok { sender.close() } }
                case .alertSecondButtonReturn:
                    s.autosaveNow()
                    sender.close()
                case .alertThirdButtonReturn:
                    s.discard()
                    sender.close()
                default:
                    break
                }
            }
        }
        return false
    }

    /// The Studio's edits are the window's undo (Edit ▸ Undo, ⌘Z); other windows get their own.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        if window.identifier?.rawValue == Self.studioWindowID, let s = studio { return s.undoManager }
        let id = ObjectIdentifier(window)
        if let u = windowUndoManagers[id] { return u }
        let u = UndoManager()
        windowUndoManagers[id] = u
        return u
    }

    /// Quitting with the Studio open: unsaved changes survive as an autosaved draft.
    func applicationWillTerminate(_ notification: Notification) {
        studio?.autosaveBeforeQuit()
        // A trial never outlives the app (a crash is caught at the next launch instead).
        model.revertTrialBeforeQuit()
    }
}
#endif
