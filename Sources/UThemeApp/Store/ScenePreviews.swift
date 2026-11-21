#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// Small pictures of the large preview's scenes (`SceneCanvas`), for the Store's cards.
/// A scene is a big SwiftUI tree, so drawing hundreds of them live would make scrolling
/// crawl: each card asks for a picture when it appears, pictures are rendered one per
/// main-loop turn (newest request first, so what you scrolled to comes first; requests
/// for cards that scrolled away are dropped) and kept in a memory cache.
@MainActor
final class ScenePreviews {
    static let shared = ScenePreviews()

    private let cache = NSCache<NSString, NSImage>()
    private struct Job {
        var key: String
        var theme: Theme
        var page: ScenePage
        var width: CGFloat
        var scale: CGFloat
    }
    /// Pending keys, newest last; and who waits for each.
    private var queue: [Job] = []
    private var waiters: [String: [(UUID, (NSImage) -> Void)]] = [:]
    private var pumping = false

    /// Render statistics, for the snapshot harness (`--store-snapshot`).
    private(set) var renders = 0
    private(set) var renderSeconds = 0.0
    private(set) var slowestRender = 0.0

    init() {
        // ~0.8 MB per 280-pt card at 2x (the cost is its pixels): room for ~240 cards,
        // a few screenfuls of the biggest window.
        cache.totalCostLimit = 192 << 20
    }

    static func key(_ t: Theme, _ page: ScenePage, _ width: CGFloat, _ scale: CGFloat) -> String {
        "\(t.id)|\(page.rawValue)|\(Int(width))@\(Int(scale * 100))|\(t.palette.values.hashValue)|\(t.meta.accent ?? "")|\(t.preferredBackground?.path ?? "")"
    }

    func cached(_ t: Theme, page: ScenePage, width: CGFloat, scale: CGFloat) -> NSImage? {
        cache.object(forKey: Self.key(t, page, width, scale) as NSString)
    }

    /// Asks for a picture; `done` runs on the main actor once it's ready (not at all if
    /// cancelled first). Returns a token for `cancel`.
    @discardableResult
    func request(_ t: Theme, page: ScenePage, width: CGFloat, scale: CGFloat,
                 done: @escaping (NSImage) -> Void) -> UUID {
        let key = Self.key(t, page, width, scale)
        let token = UUID()
        if let img = cache.object(forKey: key as NSString) { done(img); return token }
        waiters[key, default: []].append((token, done))
        if let i = queue.firstIndex(where: { $0.key == key }) { queue.remove(at: i) }
        queue.append(Job(key: key, theme: t, page: page, width: width, scale: scale))
        lastRequest = CFAbsoluteTimeGetCurrent()
        schedule()
        return token
    }

    /// When the last card asked: while cards keep appearing (scrolling), wait.
    private var lastRequest = 0.0
    private var scheduled = false
    /// How long requests must pause before rendering starts; a render takes the main thread
    /// for ~5–25 ms, which would drop frames mid-scroll.
    static let settle = 0.07

    private func schedule() {
        guard !scheduled, !pumping else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scheduled = false
                if CFAbsoluteTimeGetCurrent() - self.lastRequest < Self.settle { self.schedule() } else { self.pump() }
            }
        }
    }

    func cancel(_ token: UUID) {
        for (key, list) in waiters {
            guard list.contains(where: { $0.0 == token }) else { continue }
            let rest = list.filter { $0.0 != token }
            if rest.isEmpty {
                waiters[key] = nil
                queue.removeAll { $0.key == key }
            } else {
                waiters[key] = rest
            }
            return
        }
    }

    var pending: Int { queue.count }

    private func pump() {
        guard !pumping, let job = queue.popLast() else { return }
        pumping = true
        let finish: (NSImage?) -> Void = { [weak self] wallpaper in
            guard let self else { return }
            let t0 = CFAbsoluteTimeGetCurrent()
            let img = Self.render(job.theme, page: job.page, width: job.width, scale: job.scale, wallpaper: wallpaper)
            let dt = CFAbsoluteTimeGetCurrent() - t0
            self.renders += 1
            self.renderSeconds += dt
            self.slowestRender = max(self.slowestRender, dt)
            if let img {
                self.cache.setObject(img, forKey: job.key as NSString, cost: Self.cost(img))
                for (_, done) in self.waiters[job.key] ?? [] { done(img) }
            }
            self.waiters[job.key] = nil
            self.pumping = false
            // One render per turn of the main loop, so input stays responsive; if new cards
            // appeared meanwhile (scrolling again), wait for them to settle.
            if CFAbsoluteTimeGetCurrent() - self.lastRequest < Self.settle { self.schedule() }
            else { DispatchQueue.main.async { MainActor.assumeIsolated { self.pump() } } }
        }
        if let url = job.theme.preferredBackground {
            // The picture is decoded off the main thread; a card needs only a small one.
            Thumbnails.shared.load(url, maxPixel: Int(job.width * job.scale * 1.25)) { img in
                MainActor.assumeIsolated { finish(img) }
            }
        } else {
            finish(nil)
        }
    }

    /// A picture's memory in bytes (4 per pixel).
    static func cost(_ img: NSImage) -> Int {
        guard let rep = img.representations.first else { return Int(img.size.width * img.size.height * 16) }
        return rep.pixelsWide * rep.pixelsHigh * 4
    }

    /// The scene drawn at `width` points and `scale` pixels per point (the window's backing
    /// scale: 2 on a Retina screen), so a card is as sharp as the text around it.
    static func render(_ t: Theme, page: ScenePage, width: CGFloat, scale: CGFloat, wallpaper: NSImage?) -> NSImage? {
        let scene = ScenePalette(theme: t)
        let canvas = SceneCanvas(scene: scene, page: page, themeName: t.name, wallpaper: wallpaper, language: .saved)
        let r = ImageRenderer(content: canvas)
        r.scale = width * max(1, scale) / SceneCanvas.size.width
        guard let cg = r.cgImage else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: width * SceneCanvas.size.height / SceneCanvas.size.width))
    }
}

/// A theme's scene as a cached picture (`ScenePreviews`), with a quick stand-in in the
/// theme's colours until it's ready.
struct SceneThumbnail: View {
    let theme: Theme
    var page: ScenePage = .desktop
    /// The picture's width in points (cards use one size so the cache is shared).
    var renderWidth: CGFloat = 260
    var cornerRadius: CGFloat = 10
    @State private var image: NSImage?
    @State private var token: UUID?
    @State private var probe = UUID()
    /// The window's backing scale (2 on Retina): pictures are rendered at it.
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let p = theme.palette
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                // Stand-in: the theme's background with its accent glow and a hint of windows.
                ZStack {
                    Color(p.background)
                    RadialGradient(colors: [Color(p.accent).opacity(0.45), .clear], center: .topTrailing, startRadius: 2, endRadius: 160)
                    RoundedRectangle(cornerRadius: 4).fill(Color(p.rgb("dark_background")).opacity(0.9))
                        .padding(.horizontal, 30).padding(.vertical, 22)
                }
            }
        }
        .aspectRatio(SceneCanvas.size.width / SceneCanvas.size.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        .onAppear {
            load()
            if image == nil { SceneThumbnailProbe.waiting.insert(probe) }
        }
        .onChange(of: image == nil) { _, blank in
            if blank { SceneThumbnailProbe.waiting.insert(probe) } else { SceneThumbnailProbe.waiting.remove(probe) }
        }
        .onDisappear {
            SceneThumbnailProbe.waiting.remove(probe)
            if let token { ScenePreviews.shared.cancel(token) }
            token = nil
        }
        .onChange(of: ScenePreviews.key(theme, page, renderWidth, displayScale)) { _, _ in
            image = nil
            load()
        }
    }

    private func load() {
        if let img = ScenePreviews.shared.cached(theme, page: page, width: renderWidth, scale: displayScale) { image = img; return }
        let id = theme.id
        token = ScenePreviews.shared.request(theme, page: page, width: renderWidth, scale: displayScale) { img in
            guard id == theme.id else { return }
            withAnimation(.easeOut(duration: 0.15)) { image = img }
        }
    }
}
#endif
