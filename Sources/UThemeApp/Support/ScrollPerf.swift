#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI
import UThemeKit

/// Developer tool: `UThemeApp --window-snapshot <out-dir> scroll-perf [picker]` measures
/// scrolling in a real, visible window on the sharpest screen (the built-in ProMotion
/// display when there is one), driven frame by frame from that screen's display link:
/// flicks of the whole All grid top to bottom and back, real scroll-wheel events (a
/// trackpad gesture with momentum) sent to the window, search typing, section switching,
/// and a Discover shelf scrolled sideways; `picker` does the picker's grid. Each frame's
/// main-thread time is measured from the display-link tick to the run loop going idle
/// (after Core Animation's commit), and a frame counts as dropped when a vsync passes
/// with no tick. The window is ordered front without activating utheme (it never takes
/// focus) and is up for a few seconds per scenario. Use a scratch `UTHEME_HOME`.
@MainActor
enum ScrollPerf {
    struct Stats {
        var name: String
        var busy: [Double]          // ms per frame on the main thread
        var dropped: Int
        var frames: Int
        var interval: Double        // the display's frame interval, ms
        var blankFrames = 0         // frames with a visible card still waiting for its picture
        var maxBlank = 0

        func line() -> String {
            let s = busy.sorted()
            func p(_ q: Double) -> Double { s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * q))] }
            let over = s.filter { $0 > interval }.count
            return String(format: "%@: %d frames @ %.1f ms, main thread median %.2f ms, p95 %.2f, p99 %.2f, max %.2f; over budget %d, dropped %d; frames with a blank card %d (most at once %d)",
                          name, frames, interval, p(0.5), p(0.95), p(0.99), s.last ?? 0, over, dropped, blankFrames, maxBlank)
        }
    }

    /// Calls `step` once per display frame (with the frame index) until it returns false,
    /// recording each frame's main-thread time and missed vsyncs.
    final class Meter: NSObject {
        private var step: ((Int) -> Bool)?
        private var link: CADisplayLink?
        private var observer: CFRunLoopObserver?
        private var tickStart: CFAbsoluteTime?
        private var last: CFTimeInterval = 0
        private var index = 0
        var busy: [Double] = []
        var dropped = 0
        var interval = 1.0 / 60
        var done = false
        var blankFrames = 0
        var maxBlank = 0
        weak var eventWindow: NSWindow?

        @MainActor
        func run(_ view: NSView, step: @escaping (Int) -> Bool) {
            self.step = step
            let obs = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { [weak self] _, _ in
                guard let self, let t = self.tickStart else { return }
                self.busy.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
                self.tickStart = nil
                let blank = SceneThumbnailProbe.blank
                if blank > 0 { self.blankFrames += 1; self.maxBlank = max(self.maxBlank, blank) }
            }
            observer = obs
            CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
            let l = view.displayLink(target: self, selector: #selector(tick(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            link = l
            let end = Date().addingTimeInterval(60)
            // Events are dispatched like the app's own loop would (the wheel scenarios post
            // theirs to the queue; an AppKit scroll view tracks a gesture by pulling the
            // rest of it from there).
            while !done && Date() < end {
                if let e = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.002), inMode: .default, dequeue: true) {
                    // A posted wheel event has no window of its own: the harness's window gets it.
                    if e.type == .scrollWheel, e.windowNumber == 0, let w = eventWindow { w.sendEvent(e) } else { NSApp.sendEvent(e) }
                }
            }
            link?.invalidate()
            if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
            // let the last frame finish
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        @objc func tick(_ l: CADisplayLink) {
            MainActor.assumeIsolated {
                if done { return }
                let iv = l.targetTimestamp - l.timestamp
                if iv > 0.001 { interval = iv }
                if last > 0 {
                    let missed = Int(((l.timestamp - last) / interval).rounded()) - 1
                    if missed > 0 { dropped += missed }
                }
                last = l.timestamp
                tickStart = CFAbsoluteTimeGetCurrent()
                if !(step?(index) ?? false) { done = true; tickStart = nil }
                index += 1
            }
        }

        func stats(_ name: String) -> Stats {
            Stats(name: name, busy: busy, dropped: dropped, frames: busy.count, interval: interval * 1000,
                  blankFrames: blankFrames, maxBlank: maxBlank)
        }
    }

    static func measure(_ name: String, _ view: NSView, _ step: @escaping (Int) -> Bool) -> Stats {
        let m = Meter()
        m.eventWindow = view.window
        m.run(view, step: step)
        return m.stats(name)
    }

    // MARK: windows

    static var screen: NSScreen? {
        NSScreen.screens.max { a, b in
            (a.backingScaleFactor, a.maximumFramesPerSecond) < (b.backingScaleFactor, b.maximumFramesPerSecond)
        }
    }

    static func onScreenWindow<V: View>(_ view: V, size: NSSize, dark: Bool) -> NSWindow {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
        let origin = NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2)
        let w = NSWindow(contentRect: NSRect(origin: origin, size: size),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false, screen: screen)
        w.contentViewController = host
        w.setContentSize(size)
        w.setFrameOrigin(origin)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.title = "utheme scroll-perf"
        w.orderFrontRegardless()     // visible, but utheme isn't activated: no focus taken
        return w
    }

    static func scrollViews(in v: NSView?) -> [NSScrollView] {
        guard let v else { return [] }
        var out: [NSScrollView] = []
        func walk(_ x: NSView) {
            if let s = x as? NSScrollView { out.append(s) }
            x.subviews.forEach(walk)
        }
        walk(v)
        return out
    }

    static func tallest(in v: NSView?) -> NSScrollView? {
        scrollViews(in: v).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    static func setY(_ sv: NSScrollView, _ y: CGFloat) {
        guard let doc = sv.documentView else { return }
        let clip = sv.contentView
        let total = max(0, doc.frame.height - clip.bounds.height)
        let yy = min(max(0, y), total)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: doc.isFlipped ? yy : total - yy))
        sv.reflectScrolledClipView(clip)
    }

    static func maxY(_ sv: NSScrollView) -> CGFloat {
        max(0, (sv.documentView?.frame.height ?? 0) - sv.contentView.bounds.height)
    }

    static func y(_ sv: NSScrollView) -> CGFloat {
        guard let doc = sv.documentView else { return 0 }
        return doc.isFlipped ? sv.contentView.bounds.origin.y : maxY(sv) - sv.contentView.bounds.origin.y
    }

    /// Repeated flicks (momentum: v0 · e^(−t/τ)) to the end and back, then a steady
    /// scroll-bar drag down at `drag` pt/s.
    static func flick(_ name: String, _ w: NSWindow, _ sv: @escaping () -> NSScrollView?, v0: CGFloat = 9000, tau: CGFloat = 0.35,
                      flickLength: Double = 0.45) -> Stats {
        guard let first = sv() else { return Stats(name: name + " (no scroll view)", busy: [], dropped: 0, frames: 0, interval: 0) }
        setY(first, 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        var dir: CGFloat = 1
        var t0 = CACurrentMediaTime()
        var pos: CGFloat = 0
        var trips = 0
        return measure(name, w.contentView!) { _ in
            guard let s = sv() else { return false }
            let now = CACurrentMediaTime()
            var t = now - t0
            if t > flickLength { t0 = now; t = 0 }
            let v = v0 * exp(-CGFloat(t) / tau)
            pos += dir * v / 120
            let top = maxY(s)
            if pos >= top { pos = top; dir = -1; trips += 1 }
            if pos <= 0 && dir < 0 { pos = 0; trips += 1 }
            setY(s, pos)
            return trips < 2
        }
    }

    /// Real scroll-wheel events, as a trackpad sends them: a gesture (began, changed…,
    /// ended) then momentum (began, changed…, ended), sent to the window like the system
    /// would; repeated `count` times, downwards.
    static func wheel(_ name: String, _ w: NSWindow, count: Int = 6, down: Bool = true, horizontal: Bool = false, at: NSPoint? = nil) -> Stats {
        // One event per frame: 6 gesture frames, 70 momentum frames.
        var plan: [(phase: Int64, momentum: Int64, delta: Int32)] = []
        for _ in 0..<count {
            plan.append((1, 0, 0))
            for _ in 0..<6 { plan.append((2, 0, 60)) }
            plan.append((4, 0, 0))
            var v: Double = 180
            plan.append((0, 1, Int32(v)))
            for _ in 0..<70 { v *= 0.95; plan.append((0, 2, Int32(max(1, v)))) }
            plan.append((0, 3, 0))
        }
        let content = w.contentView!
        let p = at ?? NSPoint(x: content.bounds.midX + 100, y: content.bounds.midY)
        // A windowless event's location reads as a screen point, and the window takes it
        // as its own: so give it the point in window coordinates.
        let inWindow = content.convert(p, to: nil)
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let cgPoint = CGPoint(x: inWindow.x, y: primaryH - inWindow.y)
        let sign: Int32 = down ? -1 : 1
        // Posted to the app's event queue for the window (the pointer isn't moved): the
        // window hands it to the view under that point.
        let target = content.hitTest(content.convert(p, to: content.superview))
        let sv = target?.enclosingScrollView
        let before = sv.map { horizontal ? $0.contentView.bounds.origin.x : y($0) } ?? 0
        var st = measure(name, content) { i in
            guard i < plan.count else { return false }
            let e = plan[i]
            let d = e.delta * sign
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                   wheel1: horizontal ? 0 : d, wheel2: horizontal ? d : 0, wheel3: 0) else { return false }
            cg.location = cgPoint
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: e.phase)
            cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: e.momentum)
            if let ns = NSEvent(cgEvent: cg) {
                NSApp.postEvent(ns, atStart: false)
            }
            return true
        }
        let after = sv.map { horizontal ? $0.contentView.bounds.origin.x : y($0) } ?? 0
        st.name += String(format: " [moved %.0f pt]", abs(after - before))
        return st
    }

    // MARK: memory

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    // MARK: scenarios

    static func run(_ model: AppModel, _ out: URL, picker: Bool) {
        var report: [String] = []
        func log(_ s: String) { print(s); fflush(stdout); report.append(s) }
        log("screen: \(screen?.localizedName ?? "?") @\(screen?.backingScaleFactor ?? 0)x, \(screen?.maximumFramesPerSecond ?? 0) Hz")
        log(String(format: "memory at start: %.0f MB", footprintMB()))

        let thumbs = SceneThumbs.shared
        let onDiskAtStart = thumbs.diskCount
        let s = StoreModel(app: model)
        WindowSnapshot.spin(until: { s.index.count > 0 }, timeout: 5)
        let cold = onDiskAtStart < s.index.count
        log("catalog: \(s.index.count) themes (\(s.synthetic.count) synthetic); \(onDiskAtStart) pictures on disk at start (\(cold ? "COLD" : "warm")) in \(thumbs.dir.path)")
        s.section = .all
        let w = onScreenWindow(StoreView(store: s, app: model), size: NSSize(width: 1240, height: 820), dark: true)
        let t0 = CFAbsoluteTimeGetCurrent()
        WindowSnapshot.spin(0.05)
        log(String(format: "window up and first frame: %.0f ms", (CFAbsoluteTimeGetCurrent() - t0) * 1000))
        // Like a person opening the Store: a moment's look at the first screen, then scroll.
        let waitStart = CFAbsoluteTimeGetCurrent()
        WindowSnapshot.spin(until: { SceneThumbnailProbe.blank == 0 }, timeout: 15)
        log(String(format: "first screen of pictures shown after %.0f ms", (CFAbsoluteTimeGetCurrent() - waitStart) * 1000))

        if ProcessInfo.processInfo.environment["UTHEME_PERF_ONLY"] == "typing" {
            for _ in 0..<15 {
                for word in ["tokyo", "catppuccin", "light", "nord", "rose"] {
                    s.query = ""
                    WindowSnapshot.spin(0.03)
                    for ch in word { s.query.append(ch); WindowSnapshot.spin(0.03) }
                }
                for sec: StoreSection in [.all, .dark, .light, .installed, .discover, .all] { s.section = sec; WindowSnapshot.spin(0.05) }
            }
            exit(0)
        }

        let grid = { tallest(in: w.contentView) }
        log(flick("All: flick top→bottom→top" + (cold ? " (cold: pictures still being rendered)" : ""), w, grid).line())
        log(String(format: "memory after the full catalog scrolled: %.0f MB (pictures in memory: %.0f MB)", footprintMB(), Double(thumbs.memoryBytes) / 1_048_576))
        if cold {
            let f0 = CFAbsoluteTimeGetCurrent()
            WindowSnapshot.spin(until: { thumbs.pendingRenders == 0 && thumbs.pendingVisible == 0 }, timeout: 120)
            log(String(format: "cold fill: every picture on disk %.1f s after the flick ended (%d rendered by helper processes in this run)",
                       CFAbsoluteTimeGetCurrent() - f0, thumbs.renders))
        }
        if let g = grid() { setY(g, 0) }
        WindowSnapshot.spin(0.3)
        log(wheel("All: scroll-wheel gestures with momentum", w, count: 5).line())
        log(flick("All: second flick (everything seen once)", w, grid).line())

        // Search typing: one keystroke per 4 frames (~30 per second).
        if let g = grid() { setY(g, 0) }
        let words = ["tokyo", "catppuccin", "light", "nord", "rose"]
        var keys: [String] = []
        for word in words { keys.append(""); for ch in word { keys.append(String(ch)) } }
        var typed = ""
        var k = 0
        var setter: [String] = []
        let typing = measure("search typing (\(keys.count) keystrokes, a new one every 4th frame)", w.contentView!) { i in
            if i % 4 == 0 {
                guard k < keys.count else { return false }
                if keys[k].isEmpty { typed = "" } else { typed += keys[k] }
                let t0 = CFAbsoluteTimeGetCurrent()
                s.query = typed
                setter.append(String(format: "%@ %.1f/%.1f", typed, s.lastRefresh * 1000, (CFAbsoluteTimeGetCurrent() - t0) * 1000))
                k += 1
            }
            return true
        }
        log(typing.line())
        if ProcessInfo.processInfo.environment["UTHEME_PERF_TRACE"] != nil {
            print("TRACE keystroke frames (query refresh/setter ms → frame ms): " + zip(setter, stride(from: 0, to: typing.busy.count, by: 4).map { typing.busy[$0] })
                .map { String(format: "%@ → %.1f", $0.0, $0.1) }.joined(separator: ", "))
            print("TRACE all frames: " + typing.busy.map { String(format: "%.1f", $0) }.joined(separator: " "))
        }
        s.query = ""

        // Section switching: one every 10 frames.
        var sections: [StoreSection] = [.all, .dark, .light, .installed]
        sections += s.index.collections.prefix(6).map { .collection($0.name) }
        sections += [.discover, .all]
        var si = 0
        log(measure("switching sections (\(sections.count), one every 10th frame)", w.contentView!) { i in
            if i % 10 == 0 {
                guard si < sections.count else { return false }
                s.section = sections[si]
                si += 1
            }
            return true
        }.line())

        // Discover: scroll down the page, then a shelf sideways.
        s.section = .discover
        WindowSnapshot.spin(0.3)
        WindowSnapshot.spin(until: { SceneThumbnailProbe.blank == 0 }, timeout: 10)
        log(flick("Discover: flick down and back", w, grid, v0: 5000).line())
        if let g = grid() { setY(g, 0) }
        WindowSnapshot.spin(0.2)
        let shelf = {
            scrollViews(in: w.contentView).filter { ($0.documentView?.frame.width ?? 0) > $0.contentView.bounds.width + 100 }
                .min { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        }
        if let sh = shelf() {
            let mid = sh.convert(NSPoint(x: sh.bounds.midX, y: sh.bounds.midY), to: w.contentView)
            log(wheel("Discover: a shelf scrolled sideways (wheel events)", w, count: 4, horizontal: true, at: mid).line())
        } else {
            log("Discover: no horizontal shelf found")
        }
        log(String(format: "memory at the end: %.0f MB (pictures in memory: %.0f MB); disk cache: %d pictures, %.1f MB; decoded %d pictures, %.2f ms each (off the main thread)",
                   footprintMB(), Double(thumbs.memoryBytes) / 1_048_576, thumbs.diskCount, Double(thumbs.diskBytes) / 1_048_576,
                   thumbs.decodes, thumbs.decodeSeconds / Double(max(1, thumbs.decodes)) * 1000))
        w.close()

        if picker { runPicker(model, log) }
        try? report.joined(separator: "\n").write(to: out.appendingPathComponent("scroll-perf.txt"), atomically: true, encoding: .utf8)
    }

    static func runPicker(_ model: AppModel, _ log: (String) -> Void) {
        let state = PickerState(model: model)
        let w = onScreenWindow(PickerView(model: model, state: state).followsAppLook(), size: NSSize(width: 470, height: 640), dark: true)
        WindowSnapshot.spin(0.5)
        let n = model.themes.filter { model.isInstalled($0) }.count
        log("picker: \(n) installed themes")
        log(flick("picker: flick top→bottom→top", w, { tallest(in: w.contentView) }, v0: 5000).line())
        log(wheel("picker: scroll-wheel gestures", w, count: 3).line())
        w.close()
    }
}

/// How many visible scene pictures are still waiting (the harness's blank-card count).
@MainActor
enum SceneThumbnailProbe {
    static var waiting = Set<UUID>()
    static var blank: Int { waiting.count }
}
#endif
