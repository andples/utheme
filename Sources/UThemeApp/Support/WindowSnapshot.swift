#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// Developer tool: `UThemeApp --window-snapshot <out-dir> [store|settings|perf]...` renders the
/// Store and Settings windows offscreen (an invisible window, never key, no Dock icon) to
/// PNGs, and with `perf` times the Store with a 500-theme synthetic catalog (scrolling,
/// search, preview renders). Use a scratch `UTHEME_HOME`: it reads that home's config and
/// themes and changes nothing. Never starts the app.
@MainActor
enum WindowSnapshot {
    static let flag = "--window-snapshot"

    static func run(_ args: [String]) -> Int32 {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else {
            FileHandle.standardError.write(Data("usage: \(flag) <out-dir> [store] [settings] [perf]\n".utf8))
            return 2
        }
        let out = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var what = Set(args[(i + 2)...].filter { !$0.hasPrefix("-") })
        if what.isEmpty { what = ["store", "settings"] }
        NSApp.setActivationPolicy(.accessory)

        let model = AppModel.shared
        spin(until: { !model.themes.isEmpty }, timeout: 8)
        guard !model.themes.isEmpty else {
            FileHandle.standardError.write(Data("no themes loaded\n".utf8))
            return 1
        }
        if what.contains("store") { store(model, out) }
        if what.contains("settings") { settings(model, out) }
        if what.contains("perf") { perf(model, out) }
        return 0
    }

    // MARK: plumbing

    static func spin(_ seconds: Double = 0.15) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    static func spin(until done: () -> Bool, timeout: Double) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end { spin(0.05) }
    }

    static func window<V: View>(_ view: V, size: NSSize, dark: Bool) -> NSWindow {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.contentViewController = host
        w.setContentSize(size)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.alphaValue = 0          // drawn for the snapshot, never seen
        w.ignoresMouseEvents = true
        w.setFrameOrigin(NSPoint(x: 0, y: 0))
        w.orderFrontRegardless()
        return w
    }

    @discardableResult
    static func snap(_ w: NSWindow, _ url: URL) -> Bool {
        guard let v = w.contentView else { return false }
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: url) } catch { return false }
        print("wrote \(url.path) (\(rep.pixelsWide)×\(rep.pixelsHigh))")
        return true
    }

    static func waitForPreviews(_ timeout: Double = 20) {
        spin(0.3)
        spin(until: { ScenePreviews.shared.pending == 0 }, timeout: timeout)
        spin(0.3)
    }

    // MARK: store

    static func store(_ model: AppModel, _ out: URL) {
        for dark in [true, false] {
            let suffix = dark ? "dark" : "light"
            let s = StoreModel(app: model, synthetic: 0)
            let w = window(StoreView(store: s, app: model), size: NSSize(width: 1240, height: 820), dark: dark)
            spin(0.5)
            waitForPreviews()
            snap(w, out.appendingPathComponent("store-discover-\(suffix).png"))
            if !dark { w.close(); continue }

            s.section = .all
            waitForPreviews()
            snap(w, out.appendingPathComponent("store-all.png"))
            s.selection = s.results.dropFirst(2).first?.id
            s.query = "night"
            waitForPreviews()
            snap(w, out.appendingPathComponent("store-search.png"))
            s.query = ""

            if let c = s.index.collections.first {
                s.section = .collection(c.name)
                waitForPreviews()
                snap(w, out.appendingPathComponent("store-collection.png"))
            }
            let id = s.index.theme("tokyo-night")?.id ?? s.results.first?.id ?? ""
            s.section = .all
            s.openDetail(id)
            spin(0.6)
            waitForPreviews()
            snap(w, out.appendingPathComponent("store-detail.png"))
            s.setDetailPage(.terminal)
            spin(0.6)
            snap(w, out.appendingPathComponent("store-detail-terminal.png"))
            s.openLargePreview(id)
            spin(0.6)
            snap(w, out.appendingPathComponent("store-large-preview.png"))
            s.closeLargePreview()
            s.closeDetail()

            s.section = .importCode
            spin(0.3)
            snap(w, out.appendingPathComponent("store-import-empty.png"))
            if let t = s.index.theme("rose-pine") ?? s.results.first {
                s.importText = ShareCode.encode(t)
                spin(0.6)
                snap(w, out.appendingPathComponent("store-import-code.png"))
                s.importText = ""
            }

            // Small window.
            s.section = .all
            w.setContentSize(NSSize(width: 860, height: 560))
            spin(0.5)
            waitForPreviews()
            snap(w, out.appendingPathComponent("store-small.png"))
            s.section = .discover
            spin(0.5)
            waitForPreviews()
            snap(w, out.appendingPathComponent("store-small-discover.png"))
            w.close()
        }
    }

    // MARK: settings

    static func settings(_ model: AppModel, _ out: URL) {
        for (label, size) in [("small", SettingsView.minSize), ("large", NSSize(width: 1000, height: 760))] {
            for tab in SettingsView.Tab.allCases {
                // The real window (its sizing is what decides whether panes scroll).
                let w = SettingsView.makeWindow(model: model, tab: tab)
                w.setFrameAutosaveName("")
                w.appearance = NSAppearance(named: label == "small" ? .darkAqua : .aqua)
                w.alphaValue = 0
                w.ignoresMouseEvents = true
                w.setContentSize(size)
                w.orderFrontRegardless()
                spin(0.8)
                let content = w.contentView?.frame.size ?? .zero
                if abs(content.height - size.height) > 1 {
                    print("! settings \(tab.rawValue) \(label): window is \(Int(content.width))×\(Int(content.height)), asked for \(Int(size.width))×\(Int(size.height))")
                }
                snap(w, out.appendingPathComponent("settings-\(tab.id.lowercased())-\(label).png"))
                // Scrolled to the bottom: is everything reachable?
                if let sv = biggestScrollView(in: w.contentView), let doc = sv.documentView,
                   doc.frame.height > sv.contentView.bounds.height + 1 {
                    sv.contentView.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? doc.frame.height - sv.contentView.bounds.height : 0))
                    sv.reflectScrolledClipView(sv.contentView)
                    spin(0.3)
                    snap(w, out.appendingPathComponent("settings-\(tab.id.lowercased())-\(label)-bottom.png"))
                }
                w.close()
            }
        }
    }

    // MARK: performance

    static func biggestScrollView(in v: NSView?) -> NSScrollView? {
        guard let v else { return nil }
        var best: NSScrollView?
        func walk(_ x: NSView) {
            if let s = x as? NSScrollView, let d = s.documentView,
               d.frame.height > (best?.documentView?.frame.height ?? 0) { best = s }
            x.subviews.forEach(walk)
        }
        walk(v)
        return best
    }

    static func perf(_ model: AppModel, _ out: URL) {
        var report: [String] = []
        func log(_ s: String) { print(s); report.append(s) }
        let t0 = CFAbsoluteTimeGetCurrent()
        let s = StoreModel(app: model, synthetic: 500)
        spin(until: { s.index.count >= 500 }, timeout: 5)
        log(String(format: "catalog: %d themes (%d synthetic), model + index ready in %.0f ms",
                   s.index.count, s.synthetic.count, (CFAbsoluteTimeGetCurrent() - t0) * 1000))
        s.section = .all
        let w = window(StoreView(store: s, app: model), size: NSSize(width: 1240, height: 820), dark: true)
        var t = CFAbsoluteTimeGetCurrent()
        w.contentView?.layoutSubtreeIfNeeded()
        w.contentView?.displayIfNeeded()
        log(String(format: "first layout + draw of the All grid: %.0f ms", (CFAbsoluteTimeGetCurrent() - t) * 1000))
        let r0 = ScenePreviews.shared.renders, s0 = ScenePreviews.shared.renderSeconds
        t = CFAbsoluteTimeGetCurrent()
        waitForPreviews(60)
        let n = ScenePreviews.shared.renders - r0
        log(String(format: "first screen of previews: %d renders in %.0f ms wall (%.1f ms each, slowest %.0f ms)",
                   n, (CFAbsoluteTimeGetCurrent() - t) * 1000,
                   n > 0 ? (ScenePreviews.shared.renderSeconds - s0) / Double(n) * 1000 : 0,
                   ScenePreviews.shared.slowestRender * 1000))
        snap(w, out.appendingPathComponent("perf-500-top.png"))

        // Scroll the whole grid in 300-pt steps, laying out and drawing each step like a frame.
        if let sv = biggestScrollView(in: w.contentView), let doc = sv.documentView {
            let clip = sv.contentView
            let total = doc.frame.height - clip.bounds.height
            var frames: [Double] = []
            var y: CGFloat = 0
            let rBefore = ScenePreviews.shared.renders
            while y < total {
                y = min(total, y + 300)
                let f0 = CFAbsoluteTimeGetCurrent()
                clip.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? y : total - y))
                sv.reflectScrolledClipView(clip)
                w.contentView?.layoutSubtreeIfNeeded()
                w.contentView?.displayIfNeeded()
                RunLoop.main.run(until: Date())   // let one queued preview render, as a real frame would
                frames.append(CFAbsoluteTimeGetCurrent() - f0)
            }
            frames.sort()
            let avg = frames.reduce(0, +) / Double(max(1, frames.count))
            log(String(format: "scroll top→bottom (%.0f pt, %d steps of 300 pt): avg %.1f ms/step, median %.1f, p95 %.1f, max %.1f; %d previews rendered meanwhile",
                       total, frames.count, avg * 1000, frames[frames.count / 2] * 1000,
                       frames[min(frames.count - 1, Int(Double(frames.count) * 0.95))] * 1000, frames.last! * 1000,
                       ScenePreviews.shared.renders - rBefore))
            waitForPreviews(60)
            snap(w, out.appendingPathComponent("perf-500-bottom.png"))
        }

        // Typing a search, one keystroke at a time (refresh + layout + draw).
        var steps: [String] = []
        for word in ["aurora", "author 1", "neon"] {
            s.query = ""
            for ch in word {
                let k0 = CFAbsoluteTimeGetCurrent()
                s.query.append(ch)
                w.contentView?.layoutSubtreeIfNeeded()
                w.contentView?.displayIfNeeded()
                steps.append(String(format: "%@ %.1f/%.1f", String(s.query), s.lastRefresh * 1000, (CFAbsoluteTimeGetCurrent() - k0) * 1000))
            }
        }
        log("search keystrokes (query: refresh ms / refresh+layout+draw ms): " + steps.joined(separator: ", "))
        s.query = ""
        for sort in StoreSort.allCases {
            let k0 = CFAbsoluteTimeGetCurrent()
            s.sort = sort
            w.contentView?.layoutSubtreeIfNeeded()
            w.contentView?.displayIfNeeded()
            log(String(format: "sort by %@: %.1f ms refresh, %.1f ms with layout + draw", sort.rawValue, s.lastRefresh * 1000, (CFAbsoluteTimeGetCurrent() - k0) * 1000))
        }
        s.sort = .name
        s.section = .discover
        t = CFAbsoluteTimeGetCurrent()
        w.contentView?.layoutSubtreeIfNeeded()
        w.contentView?.displayIfNeeded()
        log(String(format: "Discover with %d shelves: %.0f ms layout + draw", s.shelves.count, (CFAbsoluteTimeGetCurrent() - t) * 1000))
        waitForPreviews(60)
        snap(w, out.appendingPathComponent("perf-500-discover.png"))
        log(String(format: "preview renders in total: %d, %.1f ms average, slowest %.0f ms",
                   ScenePreviews.shared.renders, ScenePreviews.shared.renderSeconds / Double(max(1, ScenePreviews.shared.renders)) * 1000,
                   ScenePreviews.shared.slowestRender * 1000))
        try? report.joined(separator: "\n").write(to: out.appendingPathComponent("perf.txt"), atomically: true, encoding: .utf8)
        w.close()
    }
}
#endif
