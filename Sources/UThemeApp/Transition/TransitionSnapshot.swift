#if os(macOS)
import AppKit
import QuartzCore
import UThemeKit

/// `UThemeApp --window-snapshot <dir> transition`: key frames of the switch transition,
/// both styles, drawn offscreen to PNGs (transition-<style>-<t>.png) over a made-up desktop
/// of "apps" in the old theme's colours. THEMES=from,to picks the pair (default: the current
/// theme, else Tokyo Night, to Rose Pine); SIZE=1728x1117 the screen. The live blur isn't
/// drawn (the window server makes it); the dim veil is. Changes nothing.
@MainActor
enum TransitionSnapshot {
    static func run(_ model: AppModel, _ out: URL) {
        let env = ProcessInfo.processInfo.environment
        let ids = env["THEMES"]?.split(separator: ",").map(String.init) ?? []
        let from = ids.first.flatMap(model.theme) ?? model.currentTheme ?? model.theme("tokyo-night") ?? model.themes[0]
        let to = (ids.count > 1 ? model.theme(ids[1]) : nil) ?? model.theme("rose-pine") ?? model.themes[1]
        let dims = env["SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? []
        let size = dims.count == 2 ? CGSize(width: dims[0], height: dims[1]) : CGSize(width: 1440, height: 900)
        let scale: CGFloat = 2
        let maxPixel = Int(max(size.width, size.height) * scale)
        let old = ThemeTransition.decode(from.preferredBackground, maxPixel: maxPixel) ?? ThemeTransition.gradient(from.palette)
        let new = ThemeTransition.decode(to.preferredBackground, maxPixel: maxPixel) ?? ThemeTransition.gradient(to.palette)

        for style in TransitionStyle.allCases {
            let tl = TransitionTimeline(style: style)
            let stage = TransitionStage(size: size, scale: scale)
            stage.setContent(old: old, new: new, theme: to)
            for t in [0, 0.12, 0.24, 0.32, 0.42, 0.52, 0.65, 0.82, 0.92, 1.0] {
                stage.apply(tl.frame(at: t))
                let name = String(format: "transition-%@-%03d.png", style.rawValue, Int((t * 100).rounded()))
                write(stage, apps: from, size: size, scale: scale, to: out.appendingPathComponent(name))
            }
        }
        print("transition: \(from.name) → \(to.name), commit at t=\(TransitionTimeline(style: .swipe).wipeStart)")
    }

    private static func write(_ stage: TransitionStage, apps theme: Theme, size: CGSize, scale: CGFloat, to url: URL) {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        drawApps(ctx, theme, size)
        stage.root.layoutIfNeeded()
        stage.root.render(in: ctx)
        guard let image = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("wrote \(url.path)")
    }

    /// Stand-in "apps": a grey desktop with two windows in the old theme's colours.
    private static func drawApps(_ ctx: CGContext, _ theme: Theme, _ size: CGSize) {
        let p = ScenePalette(theme: theme)
        ctx.setFillColor(NSColor(white: 0.32, alpha: 1).cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        func window(_ r: CGRect, _ fill: RGB, _ bar: RGB) {
            let path = CGPath(roundedRect: r, cornerWidth: 12, cornerHeight: 12, transform: nil)
            ctx.addPath(path); ctx.setFillColor(NSColor(fill).cgColor); ctx.fillPath()
            ctx.setFillColor(NSColor(bar).cgColor)
            ctx.fill(CGRect(x: r.minX + 12, y: r.maxY - 30, width: r.width - 24, height: 18))
            for i in 0..<8 {
                ctx.setFillColor(NSColor(p.ansi[1 + i % 6]).withAlphaComponent(0.8).cgColor)
                ctx.fill(CGRect(x: r.minX + 24, y: r.maxY - 60 - CGFloat(i) * 24, width: CGFloat(80 + (i * 53) % 260), height: 10))
            }
        }
        window(CGRect(x: size.width * 0.06, y: size.height * 0.12, width: size.width * 0.5, height: size.height * 0.72), p.background, p.surface)
        window(CGRect(x: size.width * 0.48, y: size.height * 0.22, width: size.width * 0.44, height: size.height * 0.6), p.raised, p.sunken)
    }
}
#endif
