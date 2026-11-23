#if os(macOS)
import AppKit
import QuartzCore
import UThemeKit

/// One screen's layers for the theme switch transition (ThemeTransition). Every moving part
/// is a plain Core Animation property driven from `TransitionTimeline.frame(at:)`: `apply`
/// sets one frame (the snapshot tool), `animate` samples the whole timeline into keyframe
/// animations that the render server plays on its own, so the main thread does nothing
/// per frame and it runs at the display's full rate.
///
///     root
///     ├── dim                 black veil over the apps (the blur is a view behind, live only)
///     ├── stage               wallpapers; opacity = cover, scale = zoom
///     │   ├── oldWall         drifts left (parallax)
///     │   ├── clip            tilted clip whose left side is the wipe edge
///     │   │   └── newWall     turned back upright and held still on screen
///     │   └── glow            soft light along the edge, in the new accent
///     └── card                the new theme's name and palette
@MainActor
final class TransitionStage {
    let size: CGSize
    let scale: CGFloat
    let geometry: WipeGeometry

    let root = CALayer()
    private let dim = CALayer()
    private let stage = CALayer()
    private let oldWall = CALayer()
    private let clip = CALayer()
    private let newWall = CALayer()
    private let glow = CAGradientLayer()
    private let line = CAGradientLayer()
    private let card = CALayer()
    /// The live window's blur view layer; its opacity follows `backdrop`.
    var backdropLayer: CALayer?

    /// Extra wallpaper width on each side, so the parallax never shows an edge.
    private var pad: CGFloat { (size.width * 0.06).rounded() }
    private static let dimAmount = 0.3

    init(size: CGSize, scale: CGFloat) {
        self.size = size
        self.scale = scale
        geometry = WipeGeometry(width: size.width, height: size.height,
                                soft: max(60, min(120, size.width * 0.06)))
        let all = [root, dim, stage, oldWall, clip, newWall, glow, line, card]
        for l in all {
            l.contentsScale = scale
            l.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "transform": NSNull()]
        }
        root.frame = CGRect(origin: .zero, size: size)
        dim.frame = root.bounds
        dim.backgroundColor = NSColor.black.cgColor
        stage.frame = root.bounds
        stage.masksToBounds = true

        let wallBounds = CGRect(x: 0, y: 0, width: size.width + 2 * pad, height: size.height)
        for w in [oldWall, newWall] {
            w.bounds = wallBounds
            w.contentsGravity = .resizeAspectFill
            w.masksToBounds = true
            w.minificationFilter = .trilinear
        }
        oldWall.position = CGPoint(x: size.width / 2, y: size.height / 2)

        let cs = geometry.clipSize
        clip.bounds = CGRect(x: 0, y: 0, width: cs.width, height: cs.height)
        clip.anchorPoint = CGPoint(x: 0, y: 0.5)
        clip.transform = CATransform3DMakeRotation(geometry.angle, 0, 0, 1)
        clip.masksToBounds = true
        newWall.transform = CATransform3DMakeRotation(-geometry.angle, 0, 0, 1)
        clip.addSublayer(newWall)

        // The glow: wider on the new side, a crisp bright line at the edge itself.
        let soft = geometry.soft
        glow.bounds = CGRect(x: 0, y: 0, width: soft * 2, height: size.height * 3)
        glow.startPoint = CGPoint(x: 0, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 0.5)
        glow.locations = [0, 0.42, 0.5, 0.62, 1]
        glow.transform = CATransform3DMakeRotation(geometry.angle, 0, 0, 1)
        line.frame = CGRect(x: soft - 1, y: 0, width: 2, height: size.height * 3)
        line.startPoint = CGPoint(x: 0.5, y: 0)
        line.endPoint = CGPoint(x: 0.5, y: 1)
        glow.addSublayer(line)

        stage.addSublayer(oldWall)
        stage.addSublayer(clip)
        stage.addSublayer(glow)
        root.addSublayer(dim)
        root.addSublayer(stage)
        root.addSublayer(card)
        apply(TransitionFrame())
    }

    /// The pictures on each side and the theme the card shows.
    func setContent(old: CGImage?, new: CGImage?, theme: Theme) {
        let p = ScenePalette(theme: theme)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        oldWall.contents = old
        newWall.contents = new
        newWall.backgroundColor = NSColor(p.background).cgColor
        let light = NSColor(p.accent.mixed(with: RGB(255, 255, 255), 0.55))
        glow.colors = [light.withAlphaComponent(0), light.withAlphaComponent(0.10), light.withAlphaComponent(0.55),
                       light.withAlphaComponent(0.16), light.withAlphaComponent(0)].map(\.cgColor)
        line.colors = [NSColor.white.withAlphaComponent(0), NSColor.white.withAlphaComponent(0.9),
                       NSColor.white.withAlphaComponent(0)].map(\.cgColor)
        buildCard(theme, p)
        CATransaction.commit()
    }

    // MARK: frames

    /// Every animated property's value for frame `f`.
    private func values(_ f: TransitionFrame) -> [(CALayer, String, Any)] {
        let w = size.width, h = size.height
        let edge = geometry.edgeX(f.wipe)
        let inner = geometry.innerPosition(edgeX: edge, shift: f.newShift * w)
        let cardIn = f.cardIn
        var v: [(CALayer, String, Any)] = [
            (dim, "opacity", Float(f.backdrop * Self.dimAmount)),
            (stage, "opacity", Float(f.cover)),
            (stage, "transform.scale", f.zoom),
            (oldWall, "transform.translation.x", f.oldShift * w),
            (clip, "position", NSValue(point: CGPoint(x: edge, y: h / 2))),
            (clip, "opacity", Float(f.newOpacity)),
            (newWall, "position", NSValue(point: CGPoint(x: inner.x, y: inner.y))),
            (glow, "position", NSValue(point: CGPoint(x: edge, y: h / 2))),
            (glow, "opacity", Float(f.glow)),
            (card, "opacity", Float(f.cardOpacity)),
            (card, "transform.translation.x", 90 * (1 - cardIn)),
            (card, "transform.translation.y", -16 * f.cardOut),
            (card, "transform.scale", 1 - 0.03 * f.cardOut),
        ]
        if let b = backdropLayer { v.append((b, "opacity", Float(f.backdrop))) }
        return v
    }

    /// Shows frame `f` at once (no animation).
    func apply(_ f: TransitionFrame) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, key, value) in values(f) {
            layer.removeAllAnimations()
            layer.setValue(value, forKeyPath: key)
        }
        CATransaction.commit()
    }

    /// Plays `timeline` from `start` (0…1) to the end, as keyframe animations sampled at
    /// ~120 per second (linear between samples).
    func animate(_ timeline: TransitionTimeline, from start: Double) {
        let span = (1 - start) * timeline.duration
        let count = max(8, Int((span * 120).rounded()))
        let times = timeline.samples(from: start, count: count)
        let frames = times.map(timeline.frame(at:))
        let keyTimes = times.map { NSNumber(value: (1 - start) > 0 ? ($0 - start) / (1 - start) : 0) }
        // Sample each frame once; values(_:) returns the properties in a fixed order.
        let table = frames.map(values)
        guard let first = table.first else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let now = CACurrentMediaTime()
        for (i, (layer, key, _)) in first.enumerated() {
            let a = CAKeyframeAnimation(keyPath: key)
            a.values = table.map { $0[i].2 }
            a.keyTimes = keyTimes
            a.calculationMode = .linear
            a.duration = span
            a.beginTime = now
            a.fillMode = .both
            a.isRemovedOnCompletion = false
            layer.removeAnimation(forKey: "t." + key)
            layer.setValue(table.last![i].2, forKeyPath: key)
            layer.add(a, forKey: "t." + key)
        }
        CATransaction.commit()
    }

    /// Drops the pictures (the stage is hidden between switches).
    func clear() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [root, dim, stage, oldWall, clip, newWall, glow, card] { l.removeAllAnimations() }
        backdropLayer?.removeAllAnimations()
        oldWall.contents = nil
        newWall.contents = nil
        apply(TransitionFrame())
        CATransaction.commit()
    }

    // MARK: the card

    private func buildCard(_ theme: Theme, _ p: ScenePalette) {
        card.sublayers?.forEach { $0.removeFromSuperlayer() }
        let ui = min(1.25, max(0.85, size.width / 1500))
        let pad = 26 * ui
        let nameFont = NSFont.systemFont(ofSize: 30 * ui, weight: .semibold)
        let subFont = NSFont.systemFont(ofSize: 14 * ui, weight: .medium)
        let mode = theme.isLight ? "Light theme" : "Dark theme"
        let sub = [mode, theme.meta.collection ?? theme.meta.author].compactMap { $0 }.joined(separator: " · ")
        let name = NSAttributedString(string: theme.name, attributes: [.font: nameFont, .foregroundColor: NSColor(p.brightText)])
        let subtitle = NSAttributedString(string: sub, attributes: [.font: subFont, .foregroundColor: NSColor(p.dimText)])
        let nameSize = name.size(), subSize = subtitle.size()

        let dots = [p.accent, p.red, p.orange, p.yellow, p.green, p.cyan, p.blue, p.magenta]
        let d = 16 * ui, gap = 8 * ui
        let dotsWidth = CGFloat(dots.count) * d + CGFloat(dots.count - 1) * gap
        let width = min(size.width - 40, max(300 * ui, max(nameSize.width, subSize.width, dotsWidth) + 2 * pad))
        let height = pad + nameSize.height + 2 * ui + subSize.height + 16 * ui + d + pad

        card.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        card.position = CGPoint(x: size.width / 2, y: max(70, size.height * 0.15) + height / 2)
        card.cornerRadius = 24 * ui
        card.cornerCurve = .continuous
        card.backgroundColor = NSColor(p.background).withAlphaComponent(0.94).cgColor
        card.borderWidth = 1
        card.borderColor = NSColor(p.line).cgColor
        card.shadowColor = NSColor.black.cgColor
        card.shadowOpacity = 0.35
        card.shadowRadius = 30
        card.shadowOffset = CGSize(width: 0, height: -10)

        var y = height - pad - nameSize.height
        func text(_ s: NSAttributedString, _ sz: CGSize, _ y: CGFloat) {
            let t = CATextLayer()
            t.contentsScale = scale
            t.string = s
            t.truncationMode = .end
            t.frame = CGRect(x: pad, y: y, width: width - 2 * pad, height: ceil(sz.height))
            card.addSublayer(t)
        }
        text(name, nameSize, y)
        y -= 2 * ui + subSize.height
        text(subtitle, subSize, y)
        y -= 16 * ui + d
        for (i, c) in dots.enumerated() {
            let dot = CALayer()
            dot.contentsScale = scale
            dot.frame = CGRect(x: pad + CGFloat(i) * (d + gap), y: y, width: d, height: d)
            dot.cornerRadius = d / 2
            dot.backgroundColor = NSColor(c).cgColor
            dot.borderWidth = 1
            dot.borderColor = NSColor(p.brightText).withAlphaComponent(0.12).cgColor
            card.addSublayer(dot)
        }
    }
}
#endif
