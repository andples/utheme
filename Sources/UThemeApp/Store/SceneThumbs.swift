#if os(macOS)
import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import UThemeKit

/// Pictures of the desktop scene (`SceneCanvas`) for the Store's cards: rendered once per
/// theme and kept on disk, so scrolling only ever shows pictures that are already there.
///
/// - **Rendering** is SwiftUI's `ImageRenderer`, which must run on a main thread (~25 ms
///   each). So it runs on the main thread of a helper process: the app's own executable
///   started with `--render-thumbs <dir>` (`SceneThumbWorker`), at utility QoS, one to three
///   of them, fed one job at a time over a pipe (what's on screen first, then rows ahead
///   of the scroll, then the rest of the catalog). The app's main thread never renders.
/// - **Disk:** `~/Library/Caches/utheme/thumbs/<renderer>/<key>.png` (under `UTHEME_HOME`
///   for a scratch home). The key hashes everything the picture depends on (palette,
///   accent, name, picture file and its date, page, size, preview language, the scene's
///   `version` and the executable's identity), so a changed theme or a new build of the
///   scene is just a different file; other renderer folders and files no theme uses any
///   more are deleted.
/// - **Memory:** decoded pictures (already in the screen's pixel format, so Core Animation
///   uses them as they are) in an LRU capped at `limit`. Decoding is off the main thread;
///   cards ask for rows ahead of the scroll so pictures are decoded before they show.
@MainActor
final class SceneThumbs {
    static let shared = SceneThumbs()

    /// Bump when the card picture's look changes in a way the executable's identity
    /// wouldn't catch (it does catch every rebuild).
    nonisolated static let version = 1
    /// Every card's picture: 244 × 152.5 pt at 2 px per point (488 × 305 px), the widest a
    /// card gets (`StoreCardView.maxWidth`); narrower cards and 1x screens scale it down
    /// (trilinear), never up.
    nonisolated static let width: CGFloat = 244
    nonisolated static let scale: CGFloat = 2
    nonisolated static var height: CGFloat { width * SceneCanvas.size.height / SceneCanvas.size.width }

    enum Priority: Int, Comparable {
        case fill, ahead, visible
        static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
    }

    let dir: URL
    /// Keys with a picture on disk.
    private var onDisk: Set<String> = []
    private var failed: [String: Int] = [:]

    // Memory: an LRU of decoded pictures.
    private var memory: [String: (image: CGImage, use: UInt64)] = [:]
    private var useCounter: UInt64 = 0
    private(set) var memoryBytes = 0
    /// Core Animation keeps its own copy of a picture that has been on screen while the
    /// picture lives, so the real cost is about twice this. 96 MB holds ~165 pictures, ten
    /// screens of cards: plenty for prefetching both ways; the rest come back from disk
    /// in ~3 ms each, off the main thread.
    var limit = 96 << 20

    // Who waits for which key.
    private var waiters: [String: [(UUID, (CGImage) -> Void)]] = [:]
    private var decoding: [String: Priority] = [:]
    private let decodeQueue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        q.name = "utheme.thumbs.decode"
        return q
    }()

    // Rendering: jobs by priority; within one, newest first (what you scrolled to last).
    private struct Job { var key: String; var request: String; var priority: Priority; var seq: UInt64 }
    private var jobs: [String: Job] = [:]
    private var jobSeq: UInt64 = 0
    /// Keys a helper is drawing right now.
    private var rendering: Set<String> = []
    private var workers: [Worker] = []
    private var idleTimer: Timer?

    // Keys are computed once per theme value (cleared when the catalog reloads).
    private var keys: [String: (theme: Theme, key: String)] = [:]
    private var language = PreviewLanguage.saved

    /// Statistics, for the perf harness.
    private(set) var renders = 0
    private(set) var decodes = 0
    private(set) var decodeSeconds = 0.0
    private(set) var renderStarted: CFAbsoluteTime?

    init(dir: URL? = nil) {
        let root = dir ?? Self.defaultRoot
        self.dir = root.appendingPathComponent(Self.rendererStamp, isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: self.dir, withIntermediateDirectories: true)
        // Pictures from other builds of the scene are never used again.
        for old in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where old != Self.rendererStamp {
            try? fm.removeItem(at: root.appendingPathComponent(old))
        }
        for f in (try? fm.contentsOfDirectory(atPath: self.dir.path)) ?? [] where f.hasSuffix(".png") {
            onDisk.insert(String(f.dropLast(4)))
        }
    }

    nonisolated static var defaultRoot: URL {
        Paths().home.appendingPathComponent("Library/Caches/utheme/thumbs", isDirectory: true)
    }

    /// The executable's identity (size and date) plus `version`: a new build may draw the
    /// scene differently, so it gets fresh pictures.
    nonisolated static let rendererStamp: String = {
        var s = "v\(version)"
        if let exe = Bundle.main.executableURL,
           let a = try? FileManager.default.attributesOfItem(atPath: exe.resolvingSymlinksInPath().path) {
            s += "-\((a[.size] as? NSNumber)?.int64Value ?? 0)-\(Int(((a[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970))"
        }
        return s
    }()

    /// Everything the picture depends on, hashed.
    nonisolated static func key(_ t: Theme, language: PreviewLanguage, page: ScenePage = .desktop) -> String {
        var s = "\(rendererStamp)|\(t.id)|\(t.name)|\(page.rawValue)|\(Int(width))@\(Int(scale))|\(language.rawValue)|\(t.isLight)|\(t.meta.accent ?? "")|"
        for k in t.palette.values.keys.sorted() { s += k + "=" + (t.palette.values[k] ?? "") + ";" }
        if let bg = t.preferredBackground {
            let a = try? FileManager.default.attributesOfItem(atPath: bg.path)
            s += "|bg=\(bg.path):\((a?[.size] as? NSNumber)?.int64Value ?? 0):\(((a?[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970)"
        }
        return SHA256.hash(data: Data(s.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    func key(_ t: Theme) -> String {
        if let k = keys[t.id], k.theme == t { return k.key }
        let k = Self.key(t, language: language)
        keys[t.id] = (t, k)
        return k
    }

    /// The catalog changed (or the preview language): keys are worked out again.
    func catalogChanged() {
        keys = [:]
        language = PreviewLanguage.saved
    }

    func url(_ key: String) -> URL { dir.appendingPathComponent(key + ".png") }

    // MARK: asking

    /// The picture, if it's in memory (instant).
    func image(_ t: Theme) -> CGImage? {
        let k = key(t)
        guard var m = memory[k] else { return nil }
        useCounter += 1
        m.use = useCounter
        memory[k] = m
        return m.image
    }

    /// Asks for the picture; `done` runs on the main thread when it's ready (never, if
    /// cancelled first). Returns the token for `cancel`.
    @discardableResult
    func request(_ t: Theme, priority: Priority = .visible, done: @escaping (CGImage) -> Void) -> UUID {
        let token = UUID()
        if let img = image(t) { done(img); return token }
        let k = key(t)
        waiters[k, default: []].append((token, done))
        load(t, k, priority)
        return token
    }

    func cancel(_ token: UUID) {
        for (k, list) in waiters where list.contains(where: { $0.0 == token }) {
            let rest = list.filter { $0.0 != token }
            waiters[k] = rest.isEmpty ? nil : rest
            // Still worth rendering (it's kept on disk), just not first.
            if rest.isEmpty, var j = jobs[k], j.priority == .visible { j.priority = .ahead; jobs[k] = j }
            return
        }
    }

    /// Rows ahead of the scroll: decoded (or rendered) before they show.
    func prefetch(_ themes: [Theme]) {
        for t in themes {
            let k = key(t)
            if memory[k] != nil { continue }
            load(t, k, .ahead)
        }
    }

    /// Renders every picture that isn't on disk yet, in the background (lowest priority),
    /// and deletes pictures no theme here uses any more when `prune`.
    func fill(_ themes: [Theme], prune: Bool = false) {
        var wanted = Set<String>()
        for t in themes {
            let k = key(t)
            wanted.insert(k)
            if !onDisk.contains(k), jobs[k] == nil, !rendering.contains(k), failed[k, default: 0] < 2 {
                enqueue(Job(key: k, request: Self.request(t, language: language), priority: .fill, seq: 0))
            }
        }
        if prune {
            for k in onDisk.subtracting(wanted) {
                try? FileManager.default.removeItem(at: url(k))
                onDisk.remove(k)
            }
        }
        pumpWorkers()
    }

    var pendingRenders: Int { jobs.count + rendering.count }
    var pendingVisible: Int { jobs.values.filter { $0.priority == .visible }.count + decoding.count }
    var diskCount: Int { onDisk.count }
    var diskBytes: Int {
        onDisk.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: url($1).path)[.size] as? Int) ?? 0) }
    }

    /// The colour space of the screen the cards are on. Pictures are decoded into it, so
    /// Core Animation can show them as they are; in any other space it converts each one
    /// on the main thread when it's first shown (~1 ms a picture).
    private(set) var colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    func useScreen(_ screen: NSScreen?) {
        guard let cs = screen?.colorSpace?.cgColorSpace, cs != colorSpace else { return }
        colorSpace = cs
        dropMemory()     // decoded for the other screen
    }

    /// Forgets everything in memory (the harness uses it to test the cold start).
    func dropMemory() { memory = [:]; memoryBytes = 0 }

    // MARK: loading

    private func load(_ t: Theme, _ k: String, _ p: Priority) {
        if onDisk.contains(k) {
            decode(k, p)
        } else if rendering.contains(k) {
            return      // decoded for the waiters when the helper is done
        } else if failed[k, default: 0] < 2 {
            if var j = jobs[k] {
                jobSeq += 1
                if p >= j.priority { j.priority = p; j.seq = jobSeq }
                jobs[k] = j
            } else {
                enqueue(Job(key: k, request: Self.request(t, language: language), priority: p, seq: 0))
            }
            pumpWorkers()
        }
    }

    private func decode(_ k: String, _ p: Priority) {
        if let q = decoding[k] {
            if p > q { decoding[k] = p }
            return
        }
        decoding[k] = p
        let u = url(k)
        let cs = colorSpace
        let op = BlockOperation {
            let t0 = CFAbsoluteTimeGetCurrent()
            let img = Self.decodeFile(u, colorSpace: cs)
            let dt = CFAbsoluteTimeGetCurrent() - t0
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.decoded(k, img, dt) }
            }
        }
        op.queuePriority = p == .visible ? .veryHigh : .normal
        decodeQueue.addOperation(op)
    }

    private func decoded(_ k: String, _ img: CGImage?, _ dt: Double) {
        decoding[k] = nil
        decodes += 1
        decodeSeconds += dt
        guard let img else {
            // A broken file: render it again.
            onDisk.remove(k)
            try? FileManager.default.removeItem(at: url(k))
            if let t = keys.values.first(where: { $0.key == k })?.theme, waiters[k] != nil { load(t, k, .visible) }
            return
        }
        store(k, img)
        for (_, done) in waiters[k] ?? [] { done(img) }
        waiters[k] = nil
    }

    private func store(_ k: String, _ img: CGImage) {
        useCounter += 1
        if let old = memory[k] { memoryBytes -= old.image.bytesPerRow * old.image.height }
        memory[k] = (img, useCounter)
        memoryBytes += img.bytesPerRow * img.height
        guard memoryBytes > limit else { return }
        // Evict the least recently used quarter of what's over (cards on screen hold their
        // own reference, so nothing visible goes blank).
        let sorted = memory.sorted { $0.value.use < $1.value.use }
        for (key, v) in sorted where memoryBytes > limit * 9 / 10 {
            memory[key] = nil
            memoryBytes -= v.image.bytesPerRow * v.image.height
        }
    }

    /// Reads a PNG and redraws it into the screen's native format (BGRA, opaque, in the
    /// screen's colour space), so nothing is converted on the main thread when a card shows it.
    nonisolated static func decodeFile(_ u: URL, colorSpace: CGColorSpace) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let w = cg.width, h = cg.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return cg }
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? cg
    }

    // MARK: rendering (helper processes)

    /// One line for a worker: how to get the theme, and the preview language.
    nonisolated static func request(_ t: Theme, language: PreviewLanguage) -> String {
        if t.id.hasPrefix("synthetic-"), t.directory.path.hasPrefix(SyntheticCatalog.directory.path),
           let n = Int(t.id.dropFirst("synthetic-".count)) {
            return "syn\t\(n)\t\(language.rawValue)"
        }
        return "dir\t\(t.directory.path)\t\(language.rawValue)"
    }

    private func enqueue(_ j: Job) {
        var j = j
        jobSeq += 1
        j.seq = jobSeq
        jobs[j.key] = j
    }

    private func nextJob() -> Job? {
        // Highest priority; newest first among visible and ahead, oldest first for the fill.
        var best: Job?
        for j in jobs.values {
            guard let b = best else { best = j; continue }
            if j.priority != b.priority { if j.priority > b.priority { best = j }; continue }
            if j.priority == .fill ? j.seq < b.seq : j.seq > b.seq { best = j }
        }
        return best
    }

    private func pumpWorkers() {
        guard !jobs.isEmpty else { return }
        idleTimer?.invalidate()
        idleTimer = nil
        let urgent = jobs.values.contains { $0.priority > .fill }
        // On-screen work gets up to three helpers; the background fill one, at the lowest QoS.
        let want = urgent ? min(3, max(1, ProcessInfo.processInfo.activeProcessorCount / 3)) : 1
        while workers.count < min(want, jobs.count) {
            guard let w = Worker(dir: dir, qos: urgent ? .utility : .background, owner: self) else { break }
            workers.append(w)
        }
        for w in workers where w.job == nil {
            guard let j = nextJob() else { break }
            jobs[j.key] = nil
            rendering.insert(j.key)
            w.send(j.key, j.request)
            if renderStarted == nil { renderStarted = CFAbsoluteTimeGetCurrent() }
        }
    }

    fileprivate func workerFinished(_ w: Worker, key: String, ok: Bool) {
        rendering.remove(key)
        if ok {
            renders += 1
            onDisk.insert(key)
            failed[key] = nil
            if let ws = waiters[key], !ws.isEmpty { decode(key, .visible) }
        } else {
            failed[key, default: 0] += 1
        }
        if jobs.isEmpty && workers.allSatisfy({ $0.job == nil }) {
            renderStarted = nil
            // Quit the helpers once nothing has come for a while.
            idleTimer?.invalidate()
            idleTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.jobs.isEmpty else { return }
                    for w in self.workers { w.stop() }
                    self.workers = []
                }
            }
        }
        pumpWorkers()
    }

    fileprivate func workerDied(_ w: Worker) {
        workers.removeAll { $0 === w }
        if let k = w.job {
            rendering.remove(k)
            failed[k, default: 0] += 1
            if failed[k, default: 0] < 2, let t = keys.values.first(where: { $0.key == k })?.theme {
                enqueue(Job(key: k, request: Self.request(t, language: language), priority: waiters[k] == nil ? .ahead : .visible, seq: 0))
            }
        }
        pumpWorkers()
    }

    /// A helper process (`--render-thumbs`), one job at a time.
    @MainActor
    fileprivate final class Worker {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        var job: String?
        weak var owner: SceneThumbs?

        init?(dir: URL, qos: QualityOfService, owner: SceneThumbs) {
            guard let exe = Bundle.main.executableURL else { return nil }
            self.owner = owner
            process.executableURL = exe
            process.arguments = [SceneThumbWorker.flag, dir.path]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.qualityOfService = qos
            final class Buffer: @unchecked Sendable { var data = Data() }
            let buffer = Buffer()     // only touched on the handle's own queue
            output.fileHandleForReading.readabilityHandler = { [weak self] h in
                let d = h.availableData
                if d.isEmpty { h.readabilityHandler = nil; return }
                buffer.data.append(d)
                while let nl = buffer.data.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer.data[buffer.data.startIndex..<nl], as: UTF8.self)
                    buffer.data.removeSubrange(buffer.data.startIndex...nl)
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(line) } }
                }
            }
            process.terminationHandler = { [weak self] _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self.map { $0.owner?.workerDied($0) } } }
            }
            do { try process.run() } catch { return nil }
        }

        func send(_ key: String, _ request: String) {
            job = key
            try? input.fileHandleForWriting.write(contentsOf: Data("\(key)\t\(request)\n".utf8)) // dead: workerDied follows
        }

        func received(_ line: String) {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 2, let k = job, parts[1] == k else { return }
            job = nil
            owner?.workerFinished(self, key: k, ok: parts[0] == "ok")
        }

        func stop() {
            try? input.fileHandleForWriting.close()
        }
    }
}

/// The helper process: `UThemeApp --render-thumbs <dir>` reads jobs from stdin
/// (`<key>\t<dir|syn>\t<theme folder | synthetic number>\t<language>`), renders each scene
/// on its own main thread and writes `<dir>/<key>.png`, answering `ok\t<key>` (or
/// `err\t<key>\t<why>`, also when the theme on disk no longer matches the key). Quits
/// when stdin closes (the app quit or stopped it). No Dock icon, no windows.
@MainActor
enum SceneThumbWorker {
    static let flag = "--render-thumbs"

    static func run(_ args: [String]) -> Int32 {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return 2 }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var synthetic: [Theme] = []
        while let line = readLine() {
            autoreleasepool {
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard f.count >= 4 else { return }
                let key = f[0]
                func answer(_ s: String) { print(s); fflush(stdout) }
                let language = PreviewLanguage(rawValue: f[3]) ?? .swift
                var theme: Theme?
                if f[1] == "syn", let n = Int(f[2]) {
                    if synthetic.count < n { synthetic = SyntheticCatalog.themes(count: max(n, 500)) }
                    theme = synthetic[safe: n - 1]
                } else {
                    theme = try? Theme.load(from: URL(fileURLWithPath: f[2], isDirectory: true), origin: .builtin)
                }
                guard let t = theme else { answer("err\t\(key)\tno theme"); return }
                guard SceneThumbs.key(t, language: language) == key else { answer("err\t\(key)\tchanged"); return }
                guard let cg = render(t, language: language) else { answer("err\t\(key)\trender"); return }
                let out = dir.appendingPathComponent(key + ".png")
                let tmp = dir.appendingPathComponent(".\(key).\(getpid()).tmp")
                guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                    answer("err\t\(key)\twrite"); return
                }
                CGImageDestinationAddImage(dest, cg, nil)
                guard CGImageDestinationFinalize(dest) else { answer("err\t\(key)\twrite"); return }
                _ = try? FileManager.default.removeItem(at: out)
                do { try FileManager.default.moveItem(at: tmp, to: out) } catch { answer("err\t\(key)\tmove"); return }
                answer("ok\t\(key)")
            }
        }
        return 0
    }

    /// The scene at the cards' size (`SceneThumbs.width` points at `scale`).
    static func render(_ t: Theme, language: PreviewLanguage, page: ScenePage = .desktop) -> CGImage? {
        let width = SceneThumbs.width, scale = SceneThumbs.scale
        let wallpaper = t.preferredBackground.flatMap { Thumbnails.thumbnail($0, maxPixel: Int(width * scale * 1.25)) }
        let canvas = SceneCanvas(scene: ScenePalette(theme: t), page: page, themeName: t.name, wallpaper: wallpaper, language: language)
        let r = ImageRenderer(content: canvas)
        r.scale = width * scale / SceneCanvas.size.width
        r.isOpaque = true
        return r.cgImage
    }
}

/// A theme's scene as a cached picture (`SceneThumbs`), for SwiftUI (the AppKit cards in
/// StoreCardGrid.swift use `SceneThumbs` directly). A stand-in in the theme's colours
/// shows only until the picture exists at all (the first time a theme is seen).
struct SceneThumbnail: View {
    let theme: Theme
    var cornerRadius: CGFloat = 10
    @State private var image: CGImage?
    @State private var token: UUID?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: SceneThumbs.scale).resizable().aspectRatio(contentMode: .fill)
            } else {
                SceneStandIn(palette: theme.palette)
            }
        }
        .aspectRatio(SceneCanvas.size.width / SceneCanvas.size.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        .onAppear(perform: load)
        .onDisappear { if let token { SceneThumbs.shared.cancel(token) }; token = nil }
        .onChange(of: theme) { _, _ in image = nil; load() }
    }

    private func load() {
        if let img = SceneThumbs.shared.image(theme) { image = img; return }
        let id = theme.id
        token = SceneThumbs.shared.request(theme) { img in
            guard id == theme.id else { return }
            image = img
        }
    }
}

/// The stand-in: the theme's background with its accent glow and a hint of windows.
struct SceneStandIn: View {
    let palette: Palette
    var body: some View {
        ZStack {
            Color(palette.background)
            RadialGradient(colors: [Color(palette.accent).opacity(0.45), .clear], center: .topTrailing, startRadius: 2, endRadius: 160)
            RoundedRectangle(cornerRadius: 4).fill(Color(palette.rgb("dark_background")).opacity(0.9))
                .padding(.horizontal, 30).padding(.vertical, 22)
        }
    }
}
#endif
