#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement
import SwiftUI
import UThemeKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static weak var shared: AppDelegate?

    private var statusItem: NSStatusItem!
    /// The picker: a centred "peek" panel (PickerWindow), from the hotkey or the icon.
    private var pickerWindow: PickerWindow!
    var model: AppModel!
    private var picker: PickerState!
    /// While the picker is open: its keys.
    private var keyMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    private var hotKey: HotKey?
    private var nextKey: HotKey?
    private var prevKey: HotKey?
    private var hotKeySpec = ""
    /// The named hotkeys (`HotkeyAction`), registered from config; and the specs they were made from.
    private var actionKeys: [HotkeyAction: HotKey] = [:]
    private var actionSpecs: [HotkeyAction: String] = [:]
    /// The theme arc, the crescent switcher (Arc/).
    var arc: ArcController!
    var windows: [String: NSWindow] = [:]
    /// The Theme Studio, while its window is open (AppDelegate+Studio.swift).
    var studio: StudioModel?
    var studioObservers = Set<AnyCancellable>()
    /// The Studio's plain keys (Space swaps A/B), outside text fields.
    var studioKeyMonitor: Any?
    /// The Store window's state and keys, while it's open (AppDelegate+Store.swift).
    var storeModel: StoreModel?
    var storeKeyMonitor: Any?
    /// The large preview's own window (PreviewWindow.swift).
    var previewModel: PreviewWindowModel?
    var previewKeyMonitor: Any?
    /// Undo managers for utheme's other windows (the Studio's is the StudioModel's).
    var windowUndoManagers: [ObjectIdentifier: UndoManager] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        AppearanceSwitcher.enabled = true // light/dark lands in the background
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = makeMainMenu()
        model = AppModel.shared
        model.transition = ThemeTransition.seam  // hotkey switches animate (Transition/)
        model.commitPendingTransition = { ThemeTransition.shared.commitPending() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = StatusIcon.image(for: nil)
            button.action = #selector(statusClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "utheme"
        }

        picker = PickerState(model: model)
        pickerWindow = PickerWindow(root: PickerView(model: model, state: picker).followsAppLook())
        pickerWindow.onClose = { [weak self] in
            self?.model.hovered = nil
            self?.picker.largePreview = nil
            self?.stopMonitors()
        }

        setUpArc()

        model.$currentID.combineLatest(model.$themes)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.updateIcon() }
            .store(in: &cancellables)
        // The Store's card pictures: rendered once, in a background helper process, a little
        // after launch (and whenever the catalog changes), so the Store opens with all of
        // them on disk. Pictures of themes that are gone are deleted.
        model.$themes
            .filter { !$0.isEmpty }
            .debounce(for: .seconds(8), scheduler: RunLoop.main)
            .sink { themes in
                SceneThumbs.shared.catalogChanged()
                SceneThumbs.shared.fill(themes, prune: true)
            }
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

        // `utheme studio` / `utheme new --studio` while the app is running.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(studioRequested(_:)),
            name: Notification.Name(StudioRequest.notificationName), object: nil)
        // `utheme store --open` / `utheme open store` while the app is running.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(storeRequested(_:)),
            name: Notification.Name(StoreRequest.notificationName), object: nil)

        // A trial cut short by a crash (or a quit that couldn't finish) goes back now.
        model.recoverTrial()

        // Give the first reload a moment, then decide whether to onboard.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            // Launched by `utheme studio` (--studio [<id>] / --studio-draft <id>).
            if let r = StudioRequest(arguments: CommandLine.arguments) { self.handle(r) }
            // Launched by `utheme store --open [<theme>]`.
            else if let r = StoreRequest(arguments: CommandLine.arguments) { self.handle(r) }
            else if self.model.needsOnboarding { self.showOnboarding() }
            // `utheme open` launches the app with --picker.
            else if CommandLine.arguments.contains("--picker") { self.showPicker() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPicker()
        return false
    }

    /// Never shown (the app has no menu bar), but its key equivalents work in utheme's
    /// windows: ⌘W, ⌘Q, ⌘, and ⌘N, and copy/paste/undo in text fields (the share-code box).
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let host = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            host.submenu = m
            main.addItem(host)
        }
        func item(_ t: String, _ a: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            i.target = target
            return i
        }
        sub("utheme", [
            item("Settings…", #selector(menuSettings), ",", target: self),
            item("Make Your Own…", #selector(menuMaker), "n", target: self),
            item("Theme Studio…", #selector(menuStudio), "", target: self),
            item("Get Themes…", #selector(menuStore), "i", [.command, .shift], target: self),
            item("Choose Theme…", #selector(menuShowPicker), "t", [.command, .shift], target: self),
            item("Quit utheme", #selector(NSApplication.terminate(_:)), "q"),
        ])
        sub("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        sub("Window", [
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return main
    }

    // MARK: - status item

    func updateIcon() {
        if ApplyTiming.shared.has("app model published") { ApplyTiming.shared.mark("menu bar icon") }
        statusItem?.button?.image = StatusIcon.image(for: model.currentTheme)
        statusItem?.button?.toolTip = model.currentTheme.map { "utheme: \($0.name)" } ?? "utheme"
    }

    @objc private func statusClicked(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            togglePicker()
        }
    }

    func togglePicker() {
        if pickerWindow.isVisible { closePicker(returnFocus: true) } else { showPicker() }
    }

    func showPicker() {
        let wasOpen = pickerWindow.isVisible
        if !wasOpen {
            model.reload()
            picker.reset()
        }
        pickerWindow.show()
        startMonitors()
    }

    /// The large preview for `t`, from the theme arc's P.
    func openLargePreview(_ t: Theme) {
        showPicker()
        picker.openLargePreview(t.id)
    }

    /// The large live preview fills the screen the picker is on; back to the panel after.
    func setPickerExpanded(_ on: Bool) {
        pickerWindow.setExpanded(on)
    }

    /// `returnFocus`: give focus back to the app you came from (esc, hotkey, clicking outside).
    func closePicker(returnFocus: Bool = true) {
        pickerWindow.close(returnFocus: returnFocus)
    }

    private func startMonitors() {
        stopMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.pickerWindow.panel, self.pickerWindow.isVisible else { return e }
            return self.picker.handle(e) ? nil : e
        }
    }

    private func stopMonitors() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
    }

    private func showMenu() {
        let menu = NSMenu()
        if let t = model.currentTheme {
            let item = NSMenuItem(title: t.name, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Choose Theme…", action: #selector(menuShowPicker), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Theme Arc…", action: #selector(menuArc), keyEquivalent: "").target = self
        let undo = menu.addItem(withTitle: "Undo Theme Change", action: #selector(menuUndo), keyEquivalent: "")
        undo.target = self
        undo.isEnabled = model.canUndo
        menu.addItem(withTitle: "Next Theme", action: #selector(menuNext), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Make Your Own…", action: #selector(menuMaker), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Theme Studio…", action: #selector(menuStudio), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Get Themes…", action: #selector(menuStore), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit utheme", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuShowPicker() { showPicker() }
    @objc private func menuArc() { arc.show() }
    @objc private func menuUndo() { model.undo() }
    @objc private func menuNext() { model.next(1) }
    @objc private func menuMaker() { showMaker() }
    @objc private func menuSettings() { showSettings() }
    @objc private func menuStore() { showStore() }
    @objc private func menuStudio() { showStudio(studio == nil ? .blank : .current) }

    // MARK: - hotkeys and appearance

    @objc private func layoutChanged() {
        arc?.layoutChanged()
        hotKeySpec = ""
        actionSpecs = [:]
        configChanged()
    }

    /// What each named hotkey does.
    private func perform(_ action: HotkeyAction) {
        switch action {
        case .nextWallpaper: model.nextWallpaperByHotkey()
        case .nextThemeWallpaper: model.nextThemeByHotkey()
        }
    }

    /// (Re)registers the named hotkeys whose spec changed. "" leaves one off.
    private func registerActionKeys() {
        for action in HotkeyAction.allCases {
            let spec = model.config.hotkey(for: action)
            guard actionSpecs[action] != spec else { continue }
            actionSpecs[action] = spec
            actionKeys[action] = nil
            guard !spec.isEmpty else { continue }
            actionKeys[action] = HotKey(spec) { [weak self] in self?.perform(action) }
            if actionKeys[action] == nil {
                model.flash("Couldn't register \(HotKey.display(spec)) for “\(action.title)”; it may be taken by another app.")
            }
        }
    }

    func configChanged() {
        // The picker's own hotkey first: a default of the others never takes one you chose.
        registerPickerKey()
        registerActionKeys()
        arc?.configure(model.config)
    }

    private func registerPickerKey() {
        let spec = model.config.hotkey
        guard spec != hotKeySpec else { return }
        hotKeySpec = spec
        hotKey = nil
        nextKey = nil
        prevKey = nil
        guard !spec.isEmpty else { return }
        hotKey = HotKey(spec) { [weak self] in self?.mainHotkey(spec) }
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
        closePicker(returnFocus: false)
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
        w.contentViewController = NSHostingController(rootView: view().followsAppLook())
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
        windowUndoManagers[ObjectIdentifier(w)] = nil
        if id == Self.studioWindowID { studioWillClose() }
        if id == Self.storeWindowID { storeWillClose() }
        if id == Self.previewWindowID { previewWillClose() }
        // Drop the window so its SwiftUI state starts fresh next time.
        DispatchQueue.main.async { [weak self] in self?.windows[id] = nil }
    }

    /// Opens Settings on `tab`; an already open window switches to it. Nil keeps the open
    /// window's tab (a new window starts on Integrations).
    func showSettings(tab: SettingsView.Tab? = nil) {
        closePicker(returnFocus: false)
        if let w = windows["settings"] {
            if let tab { model.settingsTabRequest = tab }
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let w = SettingsView.makeWindow(model: model, tab: tab ?? .integrations)
        w.delegate = self
        w.identifier = NSUserInterfaceItemIdentifier("settings")
        windows["settings"] = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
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
            // Replace an earlier link, never a program of someone else's.
            let isLink = (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil
            if !isLink, fm.fileExists(atPath: link.path) { continue }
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
