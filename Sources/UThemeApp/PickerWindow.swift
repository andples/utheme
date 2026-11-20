#if os(macOS)
import AppKit
import SwiftUI

/// The picker as a "peek", like the owner's Peek app: a rounded panel in the middle of the
/// screen under the mouse with the rest dimmed, opened by the hotkey or the menu bar icon.
/// It doesn't hang from the menu bar, so a full-screen app, Hidden Bar or the notch can't
/// stop it showing. Esc, a click outside, or switching apps closes it and hands focus back.
@MainActor
final class PickerWindow: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 900, height: 620)

    let panel: PickerPanel
    private let scrim: NSWindow
    private let container = NSView()
    private(set) var isOpen = false
    private var closing = false
    /// Called after it closes (stops the key monitor, clears hover).
    var onClose: (() -> Void)?

    init(root: some View) {
        panel = PickerPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                            styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        scrim = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()

        let host = NSHostingView(rootView: root)
        host.autoresizingMask = [.width, .height]
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]

        container.wantsLayer = true
        container.layer?.cornerRadius = 16
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        container.frame = NSRect(origin: .zero, size: Self.size)
        effect.frame = container.bounds
        host.frame = container.bounds
        container.addSubview(effect)
        container.addSubview(host)

        panel.contentView = container
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.delegate = self

        let shade = ScrimView()
        shade.wantsLayer = true
        shade.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.22).cgColor
        shade.onClick = { [weak self] in self?.close(returnFocus: true) }
        scrim.contentView = shade
        scrim.isOpaque = false
        scrim.backgroundColor = .clear
        scrim.hasShadow = false
        scrim.level = .floating
        scrim.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        scrim.isReleasedWhenClosed = false
        scrim.animationBehavior = .none
        scrim.ignoresMouseEvents = false
    }

    var isVisible: Bool { panel.isVisible && !closing }

    func show() {
        closing = false
        if panel.isVisible {
            // Mid-close (or already open): stop any fade and bring it back at once.
            panel.alphaValue = 1
            scrim.alphaValue = 1
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            isOpen = true
            return
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        let w = min(Self.size.width, vf.width - 40), h = min(Self.size.height, vf.height - 40)
        // A touch above centre, where the eye goes first.
        let target = NSRect(x: vf.midX - w / 2, y: vf.midY - h / 2 + vf.height * 0.04, width: w, height: h).integral

        applyExpandedLook(false)
        scrim.setFrame(screen.frame, display: false)
        panel.setFrame(target, display: true)
        scrim.alphaValue = 0
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        scrim.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        // Start on the grid, not in the search field, so hjkl move (/ searches).
        DispatchQueue.main.async { [weak self] in self?.panel.makeFirstResponder(nil) }
        isOpen = true

        popIn(container, from: 0.96)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            scrim.animator().alphaValue = 1
        }
    }

    /// `returnFocus`: hand focus back to the app that was in front (esc, a click on the scrim).
    func close(returnFocus: Bool) {
        guard panel.isVisible, !closing else { return }
        closing = true
        isOpen = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            scrim.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.closing else { return }  // reopened during the fade
                self.panel.orderOut(nil)
                self.scrim.orderOut(nil)
                self.closing = false
                self.onClose?()
                // Only when no other utheme window (Settings, the maker) is open.
                let others = NSApp.windows.contains { $0.isVisible && $0 !== self.panel && $0 !== self.scrim && $0.canBecomeMain }
                if returnFocus, !others { NSApp.hide(nil) }
            }
        })
    }

    /// Where the panel sat before the large preview filled the screen.
    private var normalFrame: NSRect?
    private(set) var isExpanded = false

    /// The large live preview: the panel grows to cover the whole screen it's on (menu bar
    /// and Dock included), then shrinks back to where it was. A quick fade hides the relayout.
    func setExpanded(_ on: Bool) {
        guard on != isExpanded, panel.isVisible else { return }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens[0]
        if on { normalFrame = panel.frame }
        let target = on ? screen.frame : (normalFrame ?? panel.frame)
        panel.alphaValue = 0
        applyExpandedLook(on)
        panel.setFrame(target, display: true)
        popIn(container, from: on ? 0.985 : 0.97, duration: 0.2)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func applyExpandedLook(_ on: Bool) {
        isExpanded = on
        panel.level = on ? NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1) : .floating
        container.layer?.cornerRadius = on ? 0 : 16
        container.layer?.borderWidth = on ? 0 : 1
    }

    /// Scales the panel's layer up around its centre; the content lays out once.
    private func popIn(_ view: NSView, from s: CGFloat, duration: CFTimeInterval = 0.18) {
        guard let layer = view.layer else { return }
        let b = view.bounds
        let start = CATransform3DConcat(CATransform3DMakeScale(s, s, 1),
                                        CATransform3DMakeTranslation(b.width * (1 - s) / 2, b.height * (1 - s) / 2, 0))
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = NSValue(caTransform3D: start)
        a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.05)
        layer.add(a, forKey: "popIn")
    }

    func windowDidResignKey(_ notification: Notification) {
        // Like a popover: going to another app closes it. A utheme window (Settings opened
        // from the picker) taking focus closes it too, without hiding the app.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isOpen, !self.panel.isKeyWindow else { return }
            self.close(returnFocus: false)
        }
    }
}

/// A borderless panel that still takes keyboard focus.
final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The dimmed screen behind the picker; a click on it closes the picker.
final class ScrimView: NSView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
}
#endif
