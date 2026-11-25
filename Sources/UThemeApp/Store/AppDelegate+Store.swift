#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The Store window (docs/STORE.md): its own resizable window that can go full screen.
/// Like the Studio, utheme is a regular app (Dock icon, ⌘-Tab) while it's open.
extension AppDelegate {
    static let storeWindowID = "store"

    /// Opens the Store (or brings it forward), optionally on a section or a theme's page.
    func showStore(_ section: StoreSection? = nil, theme id: String? = nil) {
        closePicker(returnFocus: false)
        let s = storeModel ?? StoreModel(app: model)
        if let section { s.section = section }
        if let id {
            if s.theme(id) != nil { s.openDetail(id, order: [id]) }
            else { model.flash("No theme “\(id)” in the Store") }
        }
        if let w = windows[Self.storeWindowID] {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        storeModel = s
        model.reload()
        let w = makeStoreWindow(s)
        windows[Self.storeWindowID] = w
        storeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak w] e in
            guard let self, let w, e.window === w, let store = self.storeModel else { return e }
            // Sheets and menus on the window get their own keys.
            if w.attachedSheet != nil { return e }
            return store.handle(e) ? nil : e
        }
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func makeStoreWindow(_ s: StoreModel) -> NSWindow {
        let host = NSHostingController(rootView: StoreView(store: s, app: model).followsAppLook())
        host.sizingOptions = [.minSize]
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.contentViewController = host
        w.title = "Theme Store"
        w.isReleasedWhenClosed = false
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.tabbingMode = .disallowed
        w.identifier = NSUserInterfaceItemIdentifier(Self.storeWindowID)
        w.delegate = self
        w.setFrameAutosaveName("utheme.store")
        if !w.setFrameUsingName("utheme.store"), let screen = NSScreen.main?.visibleFrame {
            w.setContentSize(NSSize(width: min(1320, screen.width * 0.85), height: min(860, screen.height * 0.88)))
            w.center()
        }
        return w
    }

    func storeWillClose() {
        if let m = storeKeyMonitor { NSEvent.removeMonitor(m) }
        storeKeyMonitor = nil
        storeModel = nil
        DispatchQueue.main.async { [weak self] in self?.updateActivationPolicy() }
    }

    /// A Dock icon while the Studio, the Store or the preview window is open; a menu bar
    /// accessory otherwise.
    func updateActivationPolicy() {
        let open = [Self.studioWindowID, Self.storeWindowID, Self.previewWindowID].contains { id in windows[id]?.isVisible == true }
        let policy: NSApplication.ActivationPolicy = open || studio != nil ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    // MARK: requests from the CLI

    @objc func storeRequested(_ n: Notification) {
        guard let r = StoreRequest(userInfo: n.userInfo) else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.handle(r) } }
    }

    func handle(_ r: StoreRequest) {
        switch r {
        case .open: showStore()
        case .theme(let id):
            // The theme may be new on disk (just imported): reload first.
            model.work({ e -> String? in
                e.reload()
                return e.library.theme(id)?.id
            }) { [weak self] res in
                guard let self else { return }
                if case .success(let found?) = res {
                    self.model.reload()
                    self.showStore(theme: nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                        self?.storeModel?.openDetail(found, order: [found])
                    }
                } else {
                    self.showStore()
                    self.model.flash("No theme “\(id)”")
                }
            }
        }
    }
}
#endif
