#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI
import UThemeKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    static weak var shared: AppDelegate?

    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var model: AppModel!
    private var picker: PickerState!
    /// While the picker is open: its keys, and clicks in other apps (which close it).
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    /// Whether the picker should be open. `popover.isShown` stays true while it animates
    /// closed, so toggling on it dropped fast presses (open, close, open: the third did nothing).
    private var pickerWanted = false
    private var cancellables = Set<AnyCancellable>()
    private var hotKey: HotKey?
    private var nextKey: HotKey?
    private var prevKey: HotKey?
    private var hotKeySpec = ""
    private var windows: [String: NSWindow] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApp.setActivationPolicy(.accessory)
        model = AppModel.shared

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = StatusIcon.image(for: nil)
            button.action = #selector(statusClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "utheme"
        }

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        picker = PickerState(model: model)
        popover.contentViewController = NSHostingController(rootView: PickerView(model: model, state: picker))

        // Switching to another app closes the picker, like Spotlight.
        NotificationCenter.default.addObserver(self, selector: #selector(appResigned),
                                               name: NSApplication.didResignActiveNotification, object: nil)

        model.$currentID.combineLatest(model.$themes)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.updateIcon() }
            .store(in: &cancellables)
        model.$config
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.configChanged() }
            .store(in: &cancellables)

        // Hotkeys follow the keyboard layout (HotKey.layoutKeyCode), so re-register on a switch.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(layoutChanged),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(appearanceChanged),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil)

        // Give the first reload a moment, then decide whether to onboard.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            if self.model.needsOnboarding { self.showOnboarding() }
            // `utheme open` launches the app with --picker.
            else if CommandLine.arguments.contains("--picker") { self.showPopover() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return false
    }

    // MARK: - status item

    func updateIcon() {
        statusItem?.button?.image = StatusIcon.image(for: model.currentTheme)
        statusItem?.button?.toolTip = model.currentTheme.map { "utheme: \($0.name)" } ?? "utheme"
    }

    @objc private func statusClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        if pickerWanted { closePopover() } else { showPopover() }
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        // Still animating closed: cut that short so this open takes effect at once.
        if popover.isShown { popover.close() }
        pickerWanted = true
        model.reload()
        picker.reset()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let window = popover.contentViewController?.view.window
        window?.makeKey()
        // Start on the grid, not in the search field, so hjkl move (/ searches).
        DispatchQueue.main.async { window?.makeFirstResponder(nil) }
        startMonitors()
    }

    func closePopover() {
        pickerWanted = false
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    func popoverWillClose(_ notification: Notification) {
        // Closed by macOS (transient click-away) as well as by us.
        pickerWanted = false
    }

    func popoverDidClose(_ notification: Notification) {
        // A close that a quick reopen already superseded keeps the new session's monitors.
        guard !pickerWanted else { return }
        model.hovered = nil
        stopMonitors()
    }

    private func startMonitors() {
        stopMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.popover.isShown, e.window === self.popover.contentViewController?.view.window else { return e }
            return self.picker.handle(e) ? nil : e
        }
        // A click in another app; needs no permission (only global key monitors do).
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePopover() }
        }
    }

    private func stopMonitors() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        clickMonitor = nil
    }

    @objc private func appResigned() { closePopover() }

    private func showMenu() {
        let menu = NSMenu()
        if let t = model.currentTheme {
            let item = NSMenuItem(title: t.name, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Choose Theme…", action: #selector(menuShowPicker), keyEquivalent: "").target = self
        let undo = menu.addItem(withTitle: "Undo Theme Change", action: #selector(menuUndo), keyEquivalent: "")
        undo.target = self
        undo.isEnabled = model.canUndo
        menu.addItem(withTitle: "Next Theme", action: #selector(menuNext), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Make Your Own…", action: #selector(menuMaker), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit utheme", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuShowPicker() { showPopover() }
    @objc private func menuUndo() { model.undo() }
    @objc private func menuNext() { model.next(1) }
    @objc private func menuMaker() { showMaker() }
    @objc private func menuSettings() { showSettings() }

    // MARK: - hotkeys and appearance

    @objc private func layoutChanged() {
        hotKeySpec = ""
        configChanged()
    }

    func configChanged() {
        let spec = model.config.hotkey
        guard spec != hotKeySpec else { return }
        hotKeySpec = spec
        hotKey = nil
        nextKey = nil
        prevKey = nil
        guard !spec.isEmpty else { return }
        hotKey = HotKey(spec) { [weak self] in self?.togglePopover() }
        if hotKey == nil { model.flash("Couldn't register the hotkey \(spec); it may be taken by another app.") }
        // Next/previous: the same chord with ] and [.
        let base = spec.split(separator: "+").dropLast().joined(separator: "+")
        if !base.isEmpty {
            nextKey = HotKey(base + "+]") { [weak self] in self?.model.next(1) }
            prevKey = HotKey(base + "+[") { [weak self] in self?.model.next(-1) }
        }
    }

    @objc private func appearanceChanged() {
        // The notification arrives before NSApp.effectiveAppearance updates.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.model.appearanceChanged()
        }
    }

    // MARK: - windows

    private func show<V: View>(_ id: String, title: String, size: NSSize, resizable: Bool = false, _ view: () -> V) {
        closePopover()
        if let w = windows[id] {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if resizable { style.insert(.resizable) }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.contentViewController = NSHostingController(rootView: view())
        w.setContentSize(size)
        w.center()
        w.delegate = self
        w.identifier = NSUserInterfaceItemIdentifier(id)
        windows[id] = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, let id = w.identifier?.rawValue else { return }
        // Drop the window so its SwiftUI state starts fresh next time.
        DispatchQueue.main.async { [weak self] in self?.windows[id] = nil }
    }

    /// Opens Settings on `tab`; an already open window switches to it. Nil keeps the open
    /// window's tab (a new window starts on Integrations).
    func showSettings(tab: SettingsView.Tab? = nil) {
        if let tab, windows["settings"] != nil { model.settingsTabRequest = tab }
        show("settings", title: "utheme Settings", size: NSSize(width: 720, height: 560), resizable: true) {
            SettingsView(model: model, initialTab: tab ?? .integrations)
        }
    }

    func showMaker() {
        show("maker", title: "Make Your Own Theme", size: NSSize(width: 820, height: 600)) {
            MakerView(model: model)
        }
    }

    func showOnboarding() {
        show("welcome", title: "Welcome to utheme", size: NSSize(width: 640, height: 600)) {
            OnboardingView(model: model) { [weak self] in self?.windows["welcome"]?.close() }
        }
    }

    // MARK: - launch at login

    var launchesAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            model.flash("Couldn't change launch at login: \(error.localizedDescription)")
        }
    }

    /// Links the bundled CLI into ~/.local/bin (or /opt/homebrew/bin when writable).
    func installCLI() -> String {
        guard let cli = Bundle.main.url(forAuxiliaryExecutable: "utheme") else { return "The command-line tool isn't in this app bundle." }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let candidates = [URL(fileURLWithPath: "/opt/homebrew/bin"), home.appendingPathComponent(".local/bin")]
        for dir in candidates {
            if dir.path.hasPrefix("/opt") && !fm.isWritableFile(atPath: dir.path) { continue }
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let link = dir.appendingPathComponent("utheme")
            try? fm.removeItem(at: link)
            do {
                try fm.createSymbolicLink(at: link, withDestinationURL: cli)
                return "Installed: \(link.path)" + (dir.path.hasSuffix(".local/bin") ? " (make sure ~/.local/bin is on your PATH)" : "")
            } catch { continue }
        }
        return "Couldn't install the command; link \(cli.path) somewhere on your PATH."
    }
}
#endif
