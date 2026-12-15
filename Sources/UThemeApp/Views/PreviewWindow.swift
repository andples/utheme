#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The large preview opened from the picker, in a window of its own: an ordinary app
/// window (Dock icon, ⌘-Tab, full screen, resizable) instead of the floating picker panel,
/// so you can switch away and come back to it. Same stage and keys as before.
@MainActor
final class PreviewWindowModel: ObservableObject {
    @Published var themeID: String
    @Published var page: ScenePage = .desktop
    @Published var showHelp = false
    @Published var language: PreviewLanguage
    /// The themes ← → walk through (the picker's order when it was opened).
    var order: [String]
    let app: AppModel

    init(app: AppModel, themeID: String, order: [String], language: PreviewLanguage) {
        self.app = app
        self.themeID = themeID
        self.order = order.isEmpty ? app.installedThemes.map(\.id) : order
        self.language = language
    }

    var theme: Theme? { app.theme(themeID) }

    func step(_ d: Int) {
        guard !order.isEmpty else { return }
        let i = order.firstIndex(of: themeID) ?? 0
        themeID = order[((i + d) % order.count + order.count) % order.count]
    }

    func stepPage(_ d: Int) {
        let all = ScenePage.allCases
        let i = all.firstIndex(of: page) ?? 0
        let next = all[min(max(i + d, 0), all.count - 1)]
        if next != page { withAnimation(.easeInOut(duration: 0.22)) { page = next } }
    }

    func random() {
        if let id = Engine.randomPick(order, excluding: themeID) { themeID = id }
    }

    /// Keys, as in the picker's preview. Esc / P close the window.
    func handle(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        let chars = e.charactersIgnoringModifiers ?? ""
        let code = e.keyCode
        if mods == .command {
            switch chars {
            case "w": AppDelegate.shared?.closePreviewWindow()
            case "q": NSApp.terminate(nil)
            case "z": app.undo()
            default: return false
            }
            return true
        }
        if showHelp {
            withAnimation(.easeOut(duration: 0.15)) { showHelp = false }
            if code == 53 || chars == "?" { return true }
        }
        guard mods.isEmpty else { return false }
        switch code {
        case 53: AppDelegate.shared?.closePreviewWindow(); return true   // esc
        case 123: step(-1); return true
        case 124: step(1); return true
        case 126: stepPage(-1); return true
        case 125: stepPage(1); return true
        case 36, 76, 49: if let t = theme { app.apply(t) }; return true  // ⏎, space
        default: break
        }
        switch chars {
        case "h": step(-1)
        case "l": step(1)
        case "k": stepPage(-1)
        case "j": stepPage(1)
        case "1", "2", "3": withAnimation(.easeInOut(duration: 0.22)) { page = ScenePage(rawValue: Int(chars)! - 1) ?? .desktop }
        case "t": if let t = theme { app.tryTheme(t) }
        case "L":
            language = language.next
            UserDefaults.standard.set(language.rawValue, forKey: PreviewLanguage.defaultsKey) // the picker reads it when it opens
        case "s": random()
        case "?": withAnimation(.easeOut(duration: 0.15)) { showHelp = true }
        case "p", "P", "q": AppDelegate.shared?.closePreviewWindow()
        default: return false
        }
        return true
    }
}

struct PreviewWindowView: View {
    @ObservedObject var m: PreviewWindowModel
    @ObservedObject var app: AppModel

    var body: some View {
        Group {
            if let t = m.theme {
                LargePreviewStage(theme: t, page: m.page, language: m.language,
                                  isApplied: t.id == app.currentID,
                                  isApplying: app.applyingID == t.id && t.id != app.currentID,
                                  onPrevious: { m.step(-1) },
                                  onNext: { m.step(1) },
                                  onApply: { app.apply(t) },
                                  onClose: { AppDelegate.shared?.closePreviewWindow() },
                                  onPage: { p in withAnimation(.easeInOut(duration: 0.22)) { m.page = p } },
                                  help: m.showHelp ? KeyHelp.preview(store: false) : nil,
                                  onCloseHelp: { withAnimation(.easeOut(duration: 0.15)) { m.showHelp = false } })
            } else {
                Color.black
            }
        }
        .frame(minWidth: 720, minHeight: 450)
        .ignoresSafeArea()
    }
}

extension AppDelegate {
    static let previewWindowID = "preview"

    /// Opens (or retargets) the preview window on `themeID`, closing the picker.
    func showPreviewWindow(themeID: String, order: [String], language: PreviewLanguage) {
        closePicker(returnFocus: false)
        if let m = previewModel, let w = windows[Self.previewWindowID] {
            m.order = order.isEmpty ? m.order : order
            m.themeID = themeID
            m.page = .desktop
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let m = PreviewWindowModel(app: model, themeID: themeID, order: order, language: language)
        previewModel = m
        let host = NSHostingController(rootView: PreviewWindowView(m: m, app: model).followsAppLook())
        host.sizingOptions = [.minSize]
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.contentViewController = host
        w.title = "Theme Preview"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.tabbingMode = .disallowed
        w.identifier = NSUserInterfaceItemIdentifier(Self.previewWindowID)
        w.delegate = self
        w.setFrameAutosaveName("utheme.preview")
        if !w.setFrameUsingName("utheme.preview"), let screen = NSScreen.main?.visibleFrame {
            w.setFrame(screen.insetBy(dx: screen.width * 0.04, dy: screen.height * 0.04), display: false)
        }
        windows[Self.previewWindowID] = w
        previewKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak w] e in
            guard let self, let w, e.window === w, let m = self.previewModel else { return e }
            return m.handle(e) ? nil : e
        }
        updateActivationPolicy()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func closePreviewWindow() {
        windows[Self.previewWindowID]?.close()
    }

    func previewWillClose() {
        if let mon = previewKeyMonitor { NSEvent.removeMonitor(mon) }
        previewKeyMonitor = nil
        previewModel = nil
        DispatchQueue.main.async { [weak self] in self?.updateActivationPolicy() }
    }
}
#endif
