#if os(macOS)
import AppKit
import ImageIO
import QuartzCore
import UThemeKit

/// The theme switch transition (experimental, DESIGN §13): when a hotkey switches the
/// theme, the desktop comes forward over whatever app you're in, the new wallpaper swipes
/// in with a card naming the theme, and the apps come back in the new colours.
///
/// One borderless, click-through panel per screen, just under the menu bar (so the menu bar
/// stays, and you see it change too) and above the Dock and every app, on every Space and
/// over full-screen apps. It never becomes key or active, so focus and typing stay where
/// they were. No screen capture: only the wallpaper pictures (or the theme's gradient).
@MainActor
final class ThemeTransition {
    static let shared = ThemeTransition()

    // MARK: settings (app-only, UserDefaults)

    static let enabledKey = "transitionEnabled"
    static let styleKey = "transitionStyle"
    /// `defaults write <app> transitionSpeed 0.5` slows it down for a closer look.
    static let speedKey = "transitionSpeed"

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var style: TransitionStyle {
        UserDefaults.standard.string(forKey: styleKey).flatMap(TransitionStyle.init(rawValue:)) ?? .swipe
    }
    static var speed: Double {
        let s = UserDefaults.standard.double(forKey: speedKey)
        return s > 0 ? s : 1
    }

    /// The seam AppModel calls for hotkey switches: plays when the setting is on, else just
    /// commits.
    static let seam: (URL?, URL?, Theme, @escaping () -> Void) -> Void = { from, to, theme, commit in
        MainActor.assumeIsolated {
            if isEnabled { shared.play(from: from, to: to, theme: theme, commit: commit) } else { commit() }
        }
    }

    // MARK: state

    private struct Run {
        var token: Int
        var commit: () -> Void
        var committed = false
        var oldImage: CGImage?
        var newImage: CGImage?
    }
    private var run: Run?
    private var token = 0
    private var timers: [DispatchWorkItem] = []
    private var panels: [TransitionPanel] = []
    private var cache: [String: CGImage] = [:]
    private var cacheOrder: [String] = []

    var isPlaying: Bool { run != nil }

    /// Makes the switch that's waiting for its moment in the animation, if one is.
    func commitPending() {
        guard var r = run, !r.committed else { return }
        r.committed = true
        run = r
        r.commit()
    }

    /// Plays the transition from the picture `from` to `to` (nil: `theme`'s gradient, or the
    /// current theme's for `from`), calling `commit` (the real switch) as the wipe starts.
    /// A new call while one plays commits the old one at once and carries on from the
    /// desktop already showing.
    func play(from: URL?, to: URL?, theme: Theme, commit: @escaping () -> Void) {
        token += 1
        let my = token
        timers.forEach { $0.cancel() }
        timers = []
        // Whatever is on screen now becomes the next run's starting picture.
        var onScreen: CGImage?
        let resuming = run != nil
        if var r = run {
            onScreen = r.committed ? r.newImage : r.oldImage
            if !r.committed { r.committed = true; r.commit() }
            run = r
        }
        run = Run(token: my, commit: commit)

        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let timeline = TransitionTimeline(style: reduce ? .fade : Self.style, speed: Self.speed)
        let fromTheme = AppModel.shared.currentTheme ?? theme
        let maxPixel = Int((NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 2880) * 1.15)

        // Decode off the main thread; the intro only starts once both pictures are ready
        // (a cached pair is instant; a fresh 6K picture takes ~50–150 ms).
        let fromKey = from.map { Self.key($0, maxPixel) }, toKey = to.map { Self.key($0, maxPixel) }
        let cachedFrom = fromKey.flatMap { cache[$0] }, cachedTo = toKey.flatMap { cache[$0] }
        let fromPalette = fromTheme.palette, toPalette = theme.palette
        let needFrom = onScreen == nil && cachedFrom == nil
        DispatchQueue.global(qos: .userInteractive).async {
            // `decoded`: the picture itself (cached by path); `shown`: it, or the gradient.
            let fa = needFrom ? Self.decode(from, maxPixel: maxPixel) : nil
            let fb = cachedTo == nil ? Self.decode(to, maxPixel: maxPixel) : nil
            let a = ImageBox(decoded: fa, shown: fa ?? (needFrom ? Self.gradient(fromPalette) : nil))
            let b = ImageBox(decoded: fb, shown: fb ?? (cachedTo == nil ? Self.gradient(toPalette) : nil))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.token == my else { return }
                    if let k = fromKey, let i = a.decoded { self.remember(k, i) }
                    if let k = toKey, let i = b.decoded { self.remember(k, i) }
                    let old = onScreen ?? cachedFrom ?? a.shown
                    let new = cachedTo ?? b.shown
                    self.start(timeline, old: old, new: new, theme: theme, resuming: resuming)
                }
            }
        }
    }

    private func start(_ timeline: TransitionTimeline, old: CGImage?, new: CGImage?, theme: Theme, resuming: Bool) {
        guard var r = run else { return }
        r.oldImage = old
        r.newImage = new
        run = r
        let my = r.token
        syncPanels()
        let begin = resuming ? timeline.resumeAt : 0
        for p in panels {
            p.stage.setContent(old: old, new: new, theme: theme)
            p.stage.animate(timeline, from: begin)
            p.orderFrontRegardless()
        }
        let d = timeline.duration
        after(max(0, (timeline.wipeStart - begin) * d)) { [weak self] in
            guard let self, var r = self.run, r.token == my, !r.committed else { return }
            r.committed = true
            self.run = r
            ApplyTiming.shared.mark("transition commit")
            r.commit()
        }
        after((1 - begin) * d + 0.02) { [weak self] in
            guard let self, self.run?.token == my else { return }
            self.run = nil
            for p in self.panels {
                p.orderOut(nil)
                p.stage.clear()
            }
        }
    }

    private func after(_ seconds: Double, _ f: @escaping @MainActor () -> Void) {
        let item = DispatchWorkItem { MainActor.assumeIsolated { f() } }
        timers.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// One panel per screen; rebuilt when the screens change.
    private func syncPanels() {
        let screens = NSScreen.screens
        let same = panels.count == screens.count
            && zip(panels, screens).allSatisfy { $0.frame == $1.frame && $0.stage.scale == $1.backingScaleFactor }
        if same { return }
        panels.forEach { $0.orderOut(nil) }
        panels = screens.map(TransitionPanel.init(screen:))
    }

    // MARK: pictures

    private struct ImageBox: @unchecked Sendable {
        let decoded: CGImage?
        let shown: CGImage?
    }

    private func remember(_ key: String, _ image: CGImage) {
        cache[key] = image
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > 4 { cache[cacheOrder.removeFirst()] = nil }
    }

    private nonisolated static func key(_ url: URL, _ maxPixel: Int) -> String {
        let m = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(m)|\(maxPixel)"
    }

    /// The picture at `url`, at most `maxPixel` on its long side. Nil for a folder, a
    /// dynamic desktop it can't read, or anything else that isn't one image.
    nonisolated static func decode(_ url: URL?, maxPixel: Int) -> CGImage? {
        guard let url, let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// The gradient utheme sets as the wallpaper for a theme without a picture.
    nonisolated static func gradient(_ palette: Palette) -> CGImage? {
        let data = WallpaperGenerator.png(for: palette)
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: hooking up and previewing

    /// The pictures before and after switching to `theme`, as macOS will show them: the
    /// current desktop picture, then the one picked for the theme if the wallpaper integration
    /// is on, else the same picture (it won't change). Nil (macOS doesn't name the picture,
    /// e.g. a dynamic wallpaper): `play` draws the theme's gradient.
    static func wallpapers(for theme: Theme, model: AppModel) -> (from: URL?, to: URL?) {
        let from = WallpaperWatcher.currentURL()
        let on = model.config.wallpaper && model.statuses.contains { $0.id == "macos-wallpaper" && $0.enabled }
        let paths = model.engine.paths
        guard on, let chosen = ThemeWallpapers.chosen(for: theme, paths: paths, config: model.config) else { return (from, from) }
        return (from, (try? ThemeWallpapers.file(for: chosen, theme: theme, paths: paths)) ?? nil)
    }

    /// Settings → Preview: plays to the next theme without switching.
    func preview(model: AppModel) {
        model.work({ e in e.cycleTarget(1) }) { [weak self] r in
            guard let self, let t = (try? r.get()) ?? model.currentTheme else { return }
            let w = Self.wallpapers(for: t, model: model)
            self.play(from: w.from, to: w.to, theme: t, commit: {})
        }
    }
}

/// A full-screen, click-through panel that never takes focus.
@MainActor
final class TransitionPanel: NSPanel {
    let stage: TransitionStage

    init(screen: NSScreen) {
        stage = TransitionStage(size: screen.frame.size, scale: screen.backingScaleFactor)
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        // Under the menu bar (mainMenu = 24), over the Dock (20) and every app.
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none

        let content = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        content.wantsLayer = true
        // The apps behind blur as the desktop comes forward (the window server does this;
        // no screen capture involved).
        let blur = NSVisualEffectView(frame: content.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        content.addSubview(blur)
        let host = NSView(frame: content.bounds)
        host.autoresizingMask = [.width, .height]
        host.layer = stage.root   // layer-hosting: the stage's layers, untouched by AppKit
        host.wantsLayer = true
        content.addSubview(host)
        contentView = content
        stage.backdropLayer = blur.layer
        blur.layer?.opacity = 0
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
#endif
