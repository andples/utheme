#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The theme arc's window and keys: a crescent of glass (blur masked to ArcLayout's
/// outline) in a borderless, non-activating-looking key panel like the picker's, over a
/// faint full-screen scrim that closes it on a click away.
///
/// Its hotkey (config `arc_hotkey`, default ⌃⌘Y; also the main hotkey with
/// `picker_style = "arc"`) works like ⌘-Tab: keep the modifiers held and tap the key again
/// to step to the next theme; letting go of the modifiers after stepping applies it. Let go
/// without stepping and the arc stays open to browse.
@MainActor
final class ArcController: NSObject, NSWindowDelegate {
    /// Where the arc shows: in the middle of the screen, or rising from its bottom edge.
    enum Placement { case center, bottom }
    static let placement: Placement = .center

    let model: AppModel
    let state: ArcState
    let panel: PickerPanel
    private let scrim: NSWindow
    private var monitors: [Any] = []
    private var hotKey: HotKey?
    private var spec = ""
    /// While the hotkey's modifiers are still held from the press that opened the arc.
    private var holdMods: NSEvent.ModifierFlags?
    private var stepped = false
    private var holdTimer: Timer?
    private var scrollAccum = 0.0
    private(set) var isOpen = false
    /// Hands the large preview to the picker (AppDelegate).
    var openLargePreview: (Theme) -> Void = { _ in }

    init(model: AppModel) {
        self.model = model
        state = ArcState(model: model)
        let g = ArcView.geometry(state.layout)
        panel = PickerPanel(contentRect: NSRect(origin: .zero, size: g.size),
                            styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        scrim = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()

        let container = NSView(frame: NSRect(origin: .zero, size: g.size))
        let effect = NSVisualEffectView(frame: container.bounds)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        let outline = CrescentShape(points: g.outline, apex: g.apex)
        effect.maskImage = NSImage(size: g.size, flipped: false) { _ in
            NSColor.black.setFill()
            outline.bezier(height: g.size.height).fill()
            return true
        }
        let host = NSHostingView(rootView: ArcView(state: state))
        host.frame = container.bounds
        container.addSubview(effect)
        container.addSubview(host)
        container.wantsLayer = true

        panel.contentView = container
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.delegate = self

        let shade = ScrimView()
        shade.wantsLayer = true
        shade.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.12).cgColor
        shade.onClick = { [weak self] in self?.close() }
        scrim.contentView = shade
        scrim.isOpaque = false
        scrim.backgroundColor = .clear
        scrim.level = .floating
        scrim.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        scrim.isReleasedWhenClosed = false
        scrim.animationBehavior = .none

        state.onApply = { [weak self] t in self?.apply(t) }
        state.onClose = { [weak self] in self?.close() }
        state.onPreview = { [weak self] t in
            self?.close(returnFocus: false)
            self?.openLargePreview(t)
        }
    }

    // MARK: hotkey

    /// (Re)registers the arc hotkey; `alsoMain` is the main hotkey when the picker style is arc
    /// (AppDelegate registers that one and calls `hotkeyPressed`).
    func configure(_ config: Config) {
        let s = config.arcHotkey.trimmingCharacters(in: .whitespaces)
        let wanted = (s == config.hotkey && config.pickerStyle == "arc") ? "" : s
        guard wanted != spec || (hotKey == nil && !wanted.isEmpty) else { return }
        spec = wanted
        hotKey = nil
        guard !wanted.isEmpty else { return }
        hotKey = HotKey(wanted) { [weak self] in self?.hotkeyPressed(wanted) }
        if hotKey == nil { model.flash("Couldn't register the theme arc's hotkey \(wanted); it may be taken by another app.") }
    }

    /// Re-register after a keyboard layout switch.
    func layoutChanged() { spec = ""; hotKey = nil; configure(model.config) }

    /// First press opens; with the modifiers still held, more presses step; otherwise it closes.
    func hotkeyPressed(_ spec: String) {
        let mods = Self.modifiers(spec)
        if isOpen {
            if holdMods != nil { state.step(1); stepped = true } else { close() }
            return
        }
        show()
        if !mods.isEmpty, NSEvent.modifierFlags.intersection([.command, .control, .option, .shift]).isSuperset(of: mods) {
            holdMods = mods
            stepped = false
            // The release goes to the app you came from until utheme is active, so look too.
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] t in
                MainActor.assumeIsolated {
                    guard let self, self.isOpen, self.holdMods != nil else { t.invalidate(); return }
                    self.modifiersAre(NSEvent.modifierFlags)
                }
            }
        }
    }

    static func modifiers(_ spec: String) -> NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        for raw in spec.lowercased().split(separator: "+") {
            switch raw.trimmingCharacters(in: .whitespaces) {
            case "ctrl", "control", "⌃": m.insert(.control)
            case "opt", "option", "alt", "⌥": m.insert(.option)
            case "cmd", "command", "⌘": m.insert(.command)
            case "shift", "⇧": m.insert(.shift)
            default: break
            }
        }
        return m
    }

    // MARK: open / close

    func toggle() { if isOpen { close() } else { show() } }

    func show() {
        if isOpen { return }
        model.reload()
        state.reset()
        holdMods = nil
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        var size = ArcView.geometry(state.layout).size
        // A narrow screen: scale the whole arc down rather than cut its tips.
        let fit = min(1, (vf.width - 20) / size.width)
        size = NSSize(width: size.width * fit, height: size.height * fit)
        let y = Self.placement == .center ? vf.midY - size.height / 2 : vf.minY + 8
        panel.setFrame(NSRect(x: vf.midX - size.width / 2, y: y, width: size.width, height: size.height).integral, display: true)
        panel.contentView?.bounds = NSRect(origin: .zero, size: ArcView.geometry(state.layout).size)
        scrim.setFrame(screen.frame, display: false)
        scrim.alphaValue = 0
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        scrim.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        isOpen = true
        startMonitors()
        rise()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            scrim.animator().alphaValue = 1
        }
    }

    /// The arc swings up into place.
    private func rise() {
        guard let layer = panel.contentView?.layer else { return }
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = NSValue(caTransform3D: CATransform3DMakeTranslation(0, -26, 0))
        a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        a.duration = 0.24
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.04)
        layer.add(a, forKey: "rise")
    }

    func close(returnFocus: Bool = true) {
        guard isOpen else { return }
        isOpen = false
        holdMods = nil
        stopMonitors()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            panel.animator().alphaValue = 0
            scrim.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isOpen else { return }
                self.panel.orderOut(nil)
                self.scrim.orderOut(nil)
                let others = NSApp.windows.contains { $0.isVisible && $0 !== self.panel && $0 !== self.scrim && $0.canBecomeMain }
                if returnFocus, !others { NSApp.hide(nil) }
            }
        })
    }

    private func apply(_ t: Theme) {
        close()
        if t.id != model.currentID { model.apply(t) }
    }

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen, !self.panel.isKeyWindow else { return }
            self.close(returnFocus: false)
        }
    }

    // MARK: input

    private func startMonitors() {
        stopMonitors()
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard let self, self.isOpen, e.window === self.panel else { return e }
            return self.state.handle(e) ? nil : e
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in
            self?.flagsChanged(e)
            return e
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            guard let self, self.isOpen, e.window === self.panel else { return e }
            self.scrolled(e)
            return nil
        }) { monitors.append(m) }
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// ⌘-Tab style: the hotkey's modifiers let go.
    private func flagsChanged(_ e: NSEvent) { modifiersAre(e.modifierFlags) }

    private func modifiersAre(_ flags: NSEvent.ModifierFlags) {
        guard isOpen, let held = holdMods else { return }
        if !flags.intersection([.command, .control, .option, .shift]).isSuperset(of: held) {
            holdMods = nil
            holdTimer?.invalidate()
            if stepped, let t = state.focused { apply(t) }
        }
    }

    /// Trackpads follow the fingers and snap when they lift; a mouse wheel steps per notch.
    private func scrolled(_ e: NSEvent) {
        let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? -e.scrollingDeltaX : -e.scrollingDeltaY
        if e.hasPreciseScrollingDeltas {
            // Momentum is ignored: the arc springs to the nearest card when the fingers lift.
            guard e.momentumPhase == [] else { return }
            if e.phase == .ended || e.phase == .cancelled { state.snap(); return }
            state.drag(by: Double(d) / 160)
        } else {
            scrollAccum += Double(d)
            if abs(scrollAccum) >= 1 {
                state.step(scrollAccum > 0 ? 1 : -1)
                scrollAccum = 0
            }
        }
    }
}
#endif
