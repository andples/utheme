#if os(macOS)
import AppKit
import Combine
import SwiftUI
import UThemeKit

/// Developer tool: `UThemeApp --window-snapshot <out-dir> [store|settings|perf|large-preview|
/// help|apply-timing]...` (`help`: the picker and the large preview with the ? sheet open) renders the Store and Settings windows offscreen (an invisible window,
/// never key, no Dock icon) to PNGs, and with `perf` times the Store with a 500-theme
/// synthetic catalog (scrolling, search, preview renders); `large-preview` renders the large
/// preview at the usual screen sizes; `apply-timing` (UTHEME_TIMING=1) times a switch. Use a scratch `UTHEME_HOME`: it reads that home's config and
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
        if what.contains("apply-timing") { applyTiming(model, out) }
        if what.contains("large-preview") { largePreview(model, out) }
        if what.contains("help") { help(model, out) }
        if what.contains("transition") { TransitionSnapshot.run(model, out) }
        if what.contains("arc") { ArcSnapshot.run(model, out) }
        if what.contains("scroll-perf") { ScrollPerf.run(model, out, picker: what.contains("picker")) }
        if what.contains("studio-chart") { studioChart(model, out) }
        if what.contains("studio") || what.contains("studio-try") { studio(model, out, tryIt: what.contains("studio-try")) }
        if what.contains("studio-tricks") { studioTricks(model, out) }
        if what.contains("studio-simple") { studioSimple(model, out) }
        return 0
    }

    // MARK: studio Simple mode

    /// The Roles list in Simple mode: a new (all-auto) draft, then one auto key set by hand
    /// (it shows under "Set by hand"), then Tokyo Night as opened (every key manual).
    static func studioSimple(_ model: AppModel, _ out: URL) {
        let s = StudioModel(app: model, draft: ThemeDraft(recipe: ThemeRecipe(accent: RGB(0x7a, 0xa2, 0xf7), name: "Simple")))
        let w = window(StudioView(studio: s, app: model), size: NSSize(width: 1440, height: 900), dark: true)
        spin(1.0)
        snap(w, out.appendingPathComponent("studio-simple-new.png"))
        s.select("dark_background")
        s.setColor("dark_background", RGB(0x10, 0x10, 0x18))
        spin(0.6)
        snap(w, out.appendingPathComponent("studio-simple-manual.png"))
        s.setColor("background", RGB(0x22, 0x18, 0x30))
        s.select("bright_red")
        spin(0.6)
        snap(w, out.appendingPathComponent("studio-simple-auto-inspector.png"))
        if let t = model.themes.first(where: { $0.id == "tokyo-night" }), let d = try? ThemeDraft(theme: t) {
            s.replace(with: d, dirty: false)
            spin(0.6)
            snap(w, out.appendingPathComponent("studio-simple-existing.png"))
        }
        s.discard()
    }

    // MARK: studio (phase 3: try, compare, history, pictures)

    /// The Studio on Tokyo Night with a few edits: the plain window, the history strip (and
    /// a scrubbed snapshot), A/B side by side and split (and swapped), the pictures panel,
    /// a palette taken from a picture, and the trial banner. With `studio-try` (scratch home
    /// only) it also really tries the draft and reverts it, printing what happened.
    static func studio(_ model: AppModel, _ out: URL, tryIt: Bool) {
        guard let t = model.themes.first(where: { $0.id == "tokyo-night" }) ?? model.themes.first,
              let draft = try? ThemeDraft(theme: t) else { return }
        let s = StudioModel(app: model, draft: draft)
        let w = window(StudioView(studio: s, app: model), size: NSSize(width: 1440, height: 900), dark: true)
        spin(1.0)
        snap(w, out.appendingPathComponent("studio-base.png"))

        // A few edits for the history strip.
        s.setColor("accent", RGB(0xff, 0x9e, 0x64))
        spin(0.2)
        s.setColor("red", RGB(0xff, 0x55, 0x77))
        spin(0.2)
        s.setColor("background", RGB(0x14, 0x16, 0x22))
        spin(0.2)
        s.undo()
        spin(0.2)
        s.showHistory = true
        spin(0.8)
        snap(w, out.appendingPathComponent("studio-history.png"))
        s.previewItem = s.history.items.first
        spin(0.8)
        snap(w, out.appendingPathComponent("studio-history-preview.png"))
        s.previewItem = nil

        // A/B compare against the saved theme.
        s.compareMode = .sideBySide
        spin(until: { s.compareSide != nil }, timeout: 5)
        spin(1.0)
        snap(w, out.appendingPathComponent("studio-compare-side.png"))
        w.setContentSize(NSSize(width: 1100, height: 720))
        spin(1.0)
        snap(w, out.appendingPathComponent("studio-compare-small.png"))
        w.setContentSize(NSSize(width: 1440, height: 900))
        s.compareMode = .split
        s.splitAt = 0.4
        spin(1.0)
        snap(w, out.appendingPathComponent("studio-compare-split.png"))
        s.compareSwapped = true
        spin(0.8)
        snap(w, out.appendingPathComponent("studio-compare-swapped.png"))
        s.compareSwapped = false
        s.compareMode = .off
        s.showHistory = false

        // Pictures: two generated ones, one starred, then colours taken from a picture.
        var pics: [URL] = []
        for (i, id) in ["rose-pine", "everforest"].enumerated() {
            guard let src = model.themes.first(where: { $0.id == id }) else { continue }
            let u = out.appendingPathComponent("pic-\(i + 1)-\(id).png")
            try? WallpaperGenerator.png(for: src.palette).write(to: u)
            pics.append(u)
        }
        s.addPictures(pics)
        if let second = s.draft.backgrounds.last { s.setPreferredPicture(second) }
        spin(0.5)
        // A popover gives the panel its background; here the window does.
        let panel = window(StudioPicturesPanel(studio: s).background(Color(nsColor: .windowBackgroundColor)),
                           size: NSSize(width: 400, height: 360), dark: true)
        spin(1.0)
        snap(panel, out.appendingPathComponent("studio-pictures.png"))
        panel.close()
        s.toggleLock("background")
        if let pic = s.draft.backgrounds.last {
            s.extractPalette(from: pic)
            spin(until: { s.extracting == nil }, timeout: 5)
        }
        spin(1.0)
        snap(w, out.appendingPathComponent("studio-extracted.png"))
        print("extracted: background \(s.draft["background"] ?? "-") (locked), accent \(s.draft["accent"] ?? "-"), message: \(model.message ?? "")")

        // The trial banner (drawn only: nothing is applied here).
        let previous = model.currentID ?? "nord"
        if !tryIt {
            model.trial = Trial(themeID: s.draft.id, name: s.draft.name, previousID: previous, secondsLeft: 27, draftID: s.draft.id)
            spin(0.5)
            snap(w, out.appendingPathComponent("studio-trying.png"))
            model.trial = nil
        } else if model.engine.isScratch {
            // A real try in the scratch home (ScratchSystem keeps the real Mac as it is).
            if model.currentID == nil {
                _ = try? model.engine.apply("nord")
                model.reload()
                spin(until: { model.currentID != nil }, timeout: 5)
            }
            s.tryOnSystem()
            spin(until: { !model.busy && model.trial != nil }, timeout: 20)
            spin(0.5)
            print("trying: state.trial = \(model.engine.pendingTrial.map { "\($0.name) → back to \($0.previous ?? "-")" } ?? "none"), current \(model.engine.state.current ?? "-")")
            snap(w, out.appendingPathComponent("studio-trying.png"))
            s.revertTrial()
            spin(until: { !model.busy }, timeout: 20)
            spin(0.5)
            print("reverted: state.trial = \(model.engine.pendingTrial == nil ? "none" : "still set"), current \(model.engine.state.current ?? "-")")
        } else {
            print("studio-try needs a scratch UTHEME_HOME; skipped the real try")
        }
        s.discard()
        w.close()
    }

    // MARK: apply timing (UTHEME_TIMING=1, scratch home only)

    /// Applies a few themes (light and dark in turn) with the picker and the Store open
    /// offscreen, and prints when each step happened (ApplyTiming): the engine's commit (the
    /// terminal's reload fires then), the app model hearing of it, the views re-rendering and
    /// drawing, the menu bar icon, the system look, and the end of the whole apply.
    static func applyTiming(_ model: AppModel, _ out: URL) {
        guard model.engine.isScratch else { print("apply-timing needs a scratch UTHEME_HOME; skipped"); return }
        guard ApplyTiming.enabled else { print("apply-timing needs UTHEME_TIMING=1; skipped"); return }
        let picker = PickerState(model: model)
        let pw = window(PickerView(model: model, state: picker).followsAppLook(), size: NSSize(width: 860, height: 640), dark: true)
        let store = StoreModel(app: model, synthetic: 0)
        let sw = window(StoreView(store: store, app: model).followsAppLook(), size: NSSize(width: 1240, height: 820), dark: true)
        // Follow the app's appearance like the real windows do.
        pw.appearance = nil
        sw.appearance = nil
        // The menu bar icon's subscription, as AppDelegate makes it.
        let icon = model.$currentID.combineLatest(model.$themes)
            .receive(on: RunLoop.main)
            .sink { _, _ in if ApplyTiming.shared.has("app model published") { ApplyTiming.shared.mark("menu bar icon") } }
        spin(1.5)
        waitForPreviews(20)
        let ids = ["catppuccin-latte", "tokyo-night", "lupine", "nord", "gruvbox-light", "rose-pine",
                   "everforest-light", "catppuccin", "white", "tokyo-night-storm"]
        var lines: [String] = []
        var rows: [[String: Double]] = []
        let want = ["engine commit", "app model published", "picker drawn", "store drawn", "menu bar icon", "apply finished"]
        for id in ids {
            guard let t = model.theme(id) else { continue }
            model.apply(t)
            spin(until: { !model.busy && want.allSatisfy(ApplyTiming.shared.has) }, timeout: 15)
            spin(0.4)
            let r = ApplyTiming.shared.report()
            var row: [String: Double] = [:]
            for (k, v) in r { row[k] = v }
            rows.append(row)
            let line = "\(id): " + r.map { String(format: "%@ %.1f", $0.0, $0.1) }.joined(separator: " · ")
            print(line); lines.append(line)
        }
        func median(_ a: String, _ b: String) -> String {
            let v = rows.compactMap { r -> Double? in guard let x = r[a], let y = r[b] else { return nil }; return y - x }.sorted()
            guard !v.isEmpty else { return "\(a) → \(b): n/a" }
            return String(format: "%@ → %@: median %.1f ms (min %.1f, max %.1f, n=%d)", a, b, v[v.count / 2], v.first!, v.last!, v.count)
        }
        lines.append("")
        for b in ["app model published", "app look", "picker re-render", "picker drawn", "store re-render", "store drawn",
                  "menu bar icon", "apply finished"] {
            let l = median("engine commit", b); print(l); lines.append(l)
        }
        let l = median("requested", "engine commit"); print(l); lines.append(l)
        try? lines.joined(separator: "\n").write(to: out.appendingPathComponent("apply-timing.txt"), atomically: true, encoding: .utf8)
        icon.cancel()
        pw.close(); sw.close()
    }

    // MARK: large preview in a real window

    /// The large preview as the picker shows it (LargePreviewStage in a window of the
    /// screen's size, laid out by AppKit, not ImageRenderer), at the usual screen sizes, for
    /// each page: catches bars at the edges and anything that only goes wrong in a window.
    static func largePreview(_ model: AppModel, _ out: URL) {
        let ids = ProcessInfo.processInfo.environment["THEMES"]?.split(separator: ",").map(String.init) ?? ["lupine", "nord"]
        var sizes = [(1440, 900), (1512, 982), (1728, 1117), (1920, 1080), (2560, 1440), (3440, 1440), (1366, 768),
                     (1024, 768), (5120, 1440), (1500, 1000), (1080, 1920), (2000, 1140)]
        // SIZES=1728x1117,1024x768 picks the sizes; PAGES=desktop,editor the pages.
        let env = ProcessInfo.processInfo.environment
        if let list = env["SIZES"] {
            sizes = list.split(separator: ",").compactMap { item in
                let p = item.split(separator: "x").compactMap { Int($0) }
                return p.count == 2 ? (p[0], p[1]) : nil
            }
        }
        let pages = env["PAGES"].map { list in
            ScenePage.allCases.filter { list.lowercased().contains($0.title.lowercased()) }
        } ?? ScenePage.allCases
        for id in ids {
            guard let t = model.theme(id) else { print("no theme \(id)"); continue }
            for page in pages {
                for (w, h) in sizes {
                    // Borderless, so a window bigger than this Mac's screen keeps its size.
                    let win = window(LargePreviewStage(theme: t, page: page), size: NSSize(width: w, height: h),
                                     dark: !t.isLight, borderless: true)
                    spin(page == .desktop && t.preferredBackground != nil ? 1.2 : 0.3)
                    snap(win, out.appendingPathComponent("large-\(id)-\(page.title.lowercased())-\(w)x\(h).png"))
                    win.close()
                }
            }
        }
    }

    // MARK: the ? sheet

    /// The picker with its `?` sheet (dark and light), the sheet alone in smaller spaces (it
    /// drops to two, then one column, then scrolls), and over the large preview at screen
    /// sizes (THEMES picks the theme, the first one).
    static func help(_ model: AppModel, _ out: URL) {
        for dark in [true, false] {
            let state = PickerState(model: model)
            state.reset()
            state.showHelp = true
            let w = window(PickerView(model: model, state: state), size: PickerWindow.size, dark: dark, borderless: true)
            spin(0.6)
            snap(w, out.appendingPathComponent("help-picker-\(dark ? "dark" : "light")-\(Int(PickerWindow.size.width))x\(Int(PickerWindow.size.height)).png"))
            w.close()
        }
        for (w, h) in [(700, 520), (520, 420), (360, 300)] {
            let win = window(KeySheet(groups: KeyHelp.picker, note: KeyHelp.pickerNote).background(Color.gray.opacity(0.3)),
                             size: NSSize(width: w, height: h), dark: true, borderless: true)
            spin(0.4)
            snap(win, out.appendingPathComponent("help-sheet-\(w)x\(h).png"))
            win.close()
        }
        let id = ProcessInfo.processInfo.environment["THEMES"]?.split(separator: ",").first.map(String.init) ?? "lupine"
        guard let t = model.theme(id) ?? model.themes.first else { return }
        for (w, h) in [(1440, 900), (1024, 768), (2560, 1440), (1080, 1920)] {
            for store in [false, true] where !store || w == 1440 {
                let win = window(LargePreviewStage(theme: t, page: .terminal, help: KeyHelp.preview(store: store)),
                                 size: NSSize(width: w, height: h), dark: !t.isLight, borderless: true)
                spin(0.5)
                snap(win, out.appendingPathComponent("help-large\(store ? "-store" : "")-\(t.id)-\(w)x\(h).png"))
                win.close()
            }
        }
    }

    // MARK: plumbing

    static func spin(_ seconds: Double = 0.15) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    static func spin(until done: () -> Bool, timeout: Double) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end { spin(0.05) }
    }

    /// The screen snapshots are drawn on: the sharpest one (a Retina screen when there is
    /// one, so the PNGs come out at 2x like the owner's MacBook).
    static var snapshotScreen: NSScreen? { NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor } }

    static func window<V: View>(_ view: V, size: NSSize, dark: Bool, borderless: Bool = false) -> NSWindow {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let origin = snapshotScreen?.frame.origin ?? .zero
        let w = NSWindow(contentRect: NSRect(origin: origin, size: size),
                         styleMask: borderless ? [.borderless] : [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false, screen: snapshotScreen)
        w.contentViewController = host
        w.setContentSize(size)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.alphaValue = 0          // drawn for the snapshot, never seen
        w.ignoresMouseEvents = true
        w.setFrameOrigin(origin)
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
        spin(until: { SceneThumbs.shared.pendingVisible == 0 && SceneThumbnailProbe.blank == 0 }, timeout: timeout)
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
        let r0 = SceneThumbs.shared.renders
        t = CFAbsoluteTimeGetCurrent()
        waitForPreviews(60)
        log(String(format: "first screen of previews: %d rendered (helper processes) in %.0f ms wall",
                   SceneThumbs.shared.renders - r0, (CFAbsoluteTimeGetCurrent() - t) * 1000))
        snap(w, out.appendingPathComponent("perf-500-top.png"))

        // Scroll the whole grid in 300-pt steps, laying out and drawing each step like a frame.
        if let sv = biggestScrollView(in: w.contentView), let doc = sv.documentView {
            let clip = sv.contentView
            let total = doc.frame.height - clip.bounds.height
            var frames: [Double] = []
            var y: CGFloat = 0
            let rBefore = SceneThumbs.shared.renders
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
                       SceneThumbs.shared.renders - rBefore))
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
        log(String(format: "pictures rendered in total: %d; decoded %d, %.2f ms each off the main thread",
                   SceneThumbs.shared.renders, SceneThumbs.shared.decodes,
                   SceneThumbs.shared.decodeSeconds / Double(max(1, SceneThumbs.shared.decodes)) * 1000))
        try? report.joined(separator: "\n").write(to: out.appendingPathComponent("perf.txt"), atomically: true, encoding: .utf8)
        w.close()
    }
}
#endif
