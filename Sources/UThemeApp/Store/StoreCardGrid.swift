#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI
import UThemeKit

// The Store's grids and shelves as NSCollectionViews of plain AppKit cards. SwiftUI's
// LazyVGrid / LazyHStack build every card that scrolls into view as a new view tree, which
// costs 10–40 ms per row and can't hold 120 frames a second; a collection view reuses a
// few dozen layer-backed cards and only swaps their picture, text and colours.

/// What a card shows besides its theme.
struct StoreCardState: Equatable {
    var installed = false
    var current = false
    var selected = false
    var synthetic = false
    var userTheme = false
    var refusal: String?
}

/// The cards' link to the models: their state, and what clicks and menus do.
@MainActor
final class StoreCardActions {
    weak var store: StoreModel?
    weak var app: AppModel?
    /// Discover: the shelf's row (for the keyboard) and its order (for ← → on a page).
    var row: Int?
    var order: [String]?

    func state(_ t: Theme, selected: Bool) -> StoreCardState {
        guard let app, let store else { return StoreCardState() }
        return StoreCardState(installed: app.isInstalled(t), current: t.id == app.currentID, selected: selected,
                              synthetic: store.isSynthetic(t), userTheme: t.origin == .user,
                              refusal: app.removeRefusals[t.id])
    }

    func click(_ t: Theme) {
        guard let store else { return }
        store.selection = t.id
        if let row { store.selectionRow = row }
        store.openDetail(t.id, order: order)
    }

    func primary(_ t: Theme) { store?.primaryAction(t) }
    func remove(_ t: Theme) { app?.remove(t.id) }

    /// The same items as `StoreThemeMenu`.
    func menu(_ t: Theme) -> NSMenu {
        let m = NSMenu()
        guard let store, let app else { return m }
        func add(_ title: String, enabled: Bool = true, _ action: @escaping () -> Void) {
            let i = ClosureMenuItem(title: title, action: action)
            i.isEnabled = enabled
            m.addItem(i)
        }
        let installed = app.isInstalled(t)
        add("Show Details") { store.openDetail(t.id) }
        add("Large Preview") { store.openLargePreview(t.id) }
        m.addItem(.separator())
        if store.isSynthetic(t) {
            add("Test theme (UTHEME_STORE_SYNTHETIC)", enabled: false) {}
            return m
        }
        if installed { add("Apply") { app.apply(t) } } else { add("Install") { app.install(t.id) } }
        add("Try for 10 Seconds") { app.tryTheme(t) }
        if installed {
            add(app.config.favorites.contains(t.id) ? "Remove from Favourites" : "Add to Favourites") { app.toggleFavorite(t) }
            if t.origin == .builtin {
                add("Remove from Picker", enabled: app.removeRefusals[t.id] == nil) { app.remove(t.id) }
            }
        }
        m.addItem(.separator())
        add("Copy Share Code") { app.copyShareCode(t) }
        add("Open in Studio") { AppDelegate.shared?.showStudio(.theme(t)) }
        if let url = StoreIndex.sourceURL(t) { add("Open Source Page") { NSWorkspace.shared.open(url) } }
        add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([t.directory]) }
        return m
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        autoenablesItemsIfNeeded()
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
    private func autoenablesItemsIfNeeded() {}
}

// MARK: - card

/// One theme: its scene picture, name, collection · author, and Install / Installed ✓ /
/// Remove (on hover). Click for its page; right-click for the menu.
@MainActor
final class StoreCardView: NSView {
    static let minWidth: CGFloat = 220
    static let maxWidth: CGFloat = SceneThumbs.width + 2 * pad
    static let pad: CGFloat = 8
    static let textHeight: CGFloat = 32
    static func height(width: CGFloat) -> CGFloat {
        let shot = (width - 2 * pad) * SceneCanvas.size.height / SceneCanvas.size.width
        return (pad + shot + 8 + textHeight + pad).rounded(.up)
    }

    private(set) var theme: Theme?
    private var state = StoreCardState()
    weak var actions: StoreCardActions?
    private var hovering = false
    private var token: UUID?
    private var probe = UUID()
    private var imageKey: String?

    private let shot = ShotView()
    private let badge = NSTextField(labelWithString: "IN USE")
    private let nameLabel = NSTextField(labelWithString: "")
    private let subLabel = NSTextField(labelWithString: "")
    private let pill = PillView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        for l in [nameLabel, subLabel] {
            l.lineBreakMode = .byTruncatingTail
            l.maximumNumberOfLines = 1
            l.cell?.truncatesLastVisibleLine = true
            l.drawsBackground = false
            l.isSelectable = false
        }
        nameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        subLabel.font = .systemFont(ofSize: 11)
        subLabel.textColor = .secondaryLabelColor
        badge.font = .systemFont(ofSize: 9, weight: .bold)
        badge.attributedStringValue = NSAttributedString(string: "IN USE", attributes: [.kern: 0.5, .font: NSFont.systemFont(ofSize: 9, weight: .bold), .foregroundColor: NSColor.white])
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        badge.isHidden = true
        pill.onClick = { [weak self] in self?.pillClicked() }
        [shot, badge, nameLabel, subLabel, pill].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func layout() {
        super.layout()
        let p = Self.pad, w = bounds.width
        let shotH = (w - 2 * p) * SceneCanvas.size.height / SceneCanvas.size.width
        shot.frame = NSRect(x: p, y: p, width: w - 2 * p, height: shotH)
        let bs = badge.intrinsicContentSize
        badge.frame = NSRect(x: p + 7, y: p + 7, width: bs.width + 12, height: bs.height + 4)
        badge.layer?.cornerRadius = badge.frame.height / 2
        let ps = pill.fittingSize
        let textTop = p + shotH + 8
        pill.frame = NSRect(x: w - p - 2 - ps.width, y: textTop + (Self.textHeight - ps.height) / 2, width: ps.width, height: ps.height)
        let textW = max(0, pill.frame.minX - 4 - (p + 2))
        nameLabel.frame = NSRect(x: p + 2, y: textTop, width: textW, height: 17)
        subLabel.frame = NSRect(x: p + 2, y: textTop + 18, width: textW, height: 14)
    }

    /// Shows `t`. The picture comes from memory when it's there (the usual case: rows
    /// ahead of the scroll are decoded in advance), else as soon as it's decoded.
    func configure(_ t: Theme, state s: StoreCardState, actions a: StoreCardActions) {
        actions = a
        let sameTheme = theme == t
        theme = t
        if !sameTheme {
            nameLabel.stringValue = t.name
            subLabel.stringValue = Self.subtitle(t)
            loadImage(t)
        }
        if !sameTheme || s != state {
            state = s
            applyState()
        }
    }

    private func loadImage(_ t: Theme) {
        if let token { SceneThumbs.shared.cancel(token) }
        token = nil
        let thumbs = SceneThumbs.shared
        let k = thumbs.key(t)
        imageKey = k
        if let img = thumbs.image(t) {
            shot.show(img, palette: nil, animated: false)
            SceneThumbnailProbe.waiting.remove(probe)
            return
        }
        shot.show(nil, palette: t.palette, animated: false)
        SceneThumbnailProbe.waiting.insert(probe)
        token = thumbs.request(t) { [weak self] img in
            guard let self, self.imageKey == k else { return }
            self.token = nil
            self.shot.show(img, palette: nil, animated: true)
            SceneThumbnailProbe.waiting.remove(self.probe)
        }
    }

    /// Scrolled out of view: stop waiting.
    func endDisplay() {
        if let token { SceneThumbs.shared.cancel(token) }
        token = nil
        SceneThumbnailProbe.waiting.remove(probe)
        if hovering { hovering = false; applyState() }
    }

    func willDisplay() {
        if token != nil || shot.hasImage { return }
        if let t = theme { loadImage(t) }
    }

    static func subtitle(_ t: Theme) -> String {
        let c = StoreIndex.collection(of: t)
        if let a = t.meta.author, !a.isEmpty, a != c { return "\(c) · \(a)" }
        return "\(c) · \(t.isLight ? "Light" : "Dark")"
    }

    private func applyState() {
        guard let t = theme else { return }
        badge.isHidden = !state.current
        let pillTip: String
        if !state.installed {
            pill.set(.install, enabled: true, dimmed: state.synthetic)
            pillTip = state.synthetic ? "A test theme; it can't be installed" : "Add \(t.name) to the picker"
        } else if hovering && !state.userTheme {
            pill.set(.remove, enabled: state.refusal == nil)
            pillTip = state.refusal ?? "Hide \(t.name) from the picker; nothing is deleted"
        } else {
            pill.set(.installed, enabled: true)
            pillTip = state.userTheme ? "One of your own themes: always in the picker" : (state.refusal ?? "In the picker")
        }
        // Setting a tooltip re-registers the view's tooltip areas: only when it changes.
        if pill.toolTip != pillTip { pill.toolTip = pillTip }
        let tip = t.name + (state.installed ? " (installed)" : "") + ": click for details, P for the large preview"
        if toolTip != tip { toolTip = tip }
        setAccessibilityLabel("\(t.name), \(subLabel.stringValue)\(state.installed ? ", installed" : "")")
        needsLayout = true
        needsDisplay = true      // updateLayer: the card's colours
        shot.setHover(hovering)
    }

    override func updateLayer() {
        let accent = NSColor.controlAccentColor
        if state.selected {
            layer?.backgroundColor = accent.withAlphaComponent(0.16).cgColor
            layer?.borderColor = accent.withAlphaComponent(0.9).cgColor
            layer?.borderWidth = 2
        } else {
            layer?.backgroundColor = hovering ? NSColor.labelColor.withAlphaComponent(0.045).cgColor : nil
            layer?.borderWidth = 0
        }
        shot.updateColors()
    }

    // MARK: mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if trackingAreas.isEmpty {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        }
    }

    override func mouseEntered(with event: NSEvent) { setHovering(true) }
    override func mouseExited(with event: NSEvent) { setHovering(false) }

    private func setHovering(_ h: Bool) {
        guard h != hovering else { return }
        hovering = h
        applyState()
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard let t = theme, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        actions?.click(t)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let t = theme else { return nil }
        return actions?.menu(t)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let t = theme else { return false }
        actions?.click(t)
        return true
    }

    private func pillClicked() {
        guard let t = theme else { return }
        if !state.installed { actions?.primary(t) } else if hovering && !state.userTheme && state.refusal == nil { actions?.remove(t) }
    }
}

/// The scene picture: a shadow (with a path, so it's cheap) under the rounded picture.
@MainActor
final class ShotView: NSView {
    private let shadowLayer = CALayer()
    private let imageLayer = CALayer()
    private let standInGlow = CAGradientLayer()
    private let standInWindow = CALayer()
    private var palette: Palette?
    private(set) var hasImage = false
    private var hover = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let root = layer!
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.14
        shadowLayer.shadowRadius = 4
        shadowLayer.shadowOffset = CGSize(width: 0, height: -2)
        imageLayer.cornerRadius = 10
        imageLayer.cornerCurve = .continuous
        imageLayer.masksToBounds = true
        imageLayer.borderWidth = 0.5
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.minificationFilter = .trilinear
        imageLayer.contentsScale = SceneThumbs.scale
        imageLayer.isOpaque = false
        standInGlow.type = .radial
        standInWindow.cornerRadius = 4
        imageLayer.addSublayer(standInGlow)
        imageLayer.addSublayer(standInWindow)
        root.addSublayer(shadowLayer)
        root.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let b = bounds
        for l in [shadowLayer, imageLayer] {
            l.bounds = b
            l.position = CGPoint(x: b.midX, y: b.midY)
        }
        shadowLayer.shadowPath = CGPath(roundedRect: b, cornerWidth: 10, cornerHeight: 10, transform: nil)
        standInGlow.frame = b
        standInGlow.startPoint = CGPoint(x: 1, y: 1)
        standInGlow.endPoint = CGPoint(x: 1 - 160 / max(1, b.width), y: 1 - 160 / max(1, b.height))
        standInWindow.frame = b.insetBy(dx: 30, dy: 22)
        CATransaction.commit()
    }

    /// The picture, or (nil) the stand-in in `palette`'s colours.
    func show(_ img: CGImage?, palette p: Palette?, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.15
            imageLayer.add(fade, forKey: "fade")
        }
        imageLayer.contents = img
        hasImage = img != nil
        palette = p
        standInGlow.isHidden = img != nil
        standInWindow.isHidden = img != nil
        updateColors()
        CATransaction.commit()
    }

    func updateColors() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            imageLayer.borderColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
        }
        if !hasImage, let p = palette {
            imageLayer.backgroundColor = NSColor(p.background).cgColor
            standInGlow.colors = [NSColor(p.accent).withAlphaComponent(0.45).cgColor, NSColor(p.accent).withAlphaComponent(0).cgColor]
            standInWindow.backgroundColor = NSColor(p.rgb("dark_background")).withAlphaComponent(0.9).cgColor
        } else {
            imageLayer.backgroundColor = nil
        }
        CATransaction.commit()
    }

    func setHover(_ h: Bool) {
        guard h != hover else { return }
        hover = h
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        let t = h ? CATransform3DMakeScale(1.015, 1.015, 1) : CATransform3DIdentity
        imageLayer.transform = t
        shadowLayer.transform = t
        shadowLayer.shadowOpacity = h ? 0.28 : 0.14
        shadowLayer.shadowRadius = h ? 9 : 4
        shadowLayer.shadowOffset = CGSize(width: 0, height: h ? -4 : -2)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() { updateColors() }
}

/// Install (filled), Installed ✓, or Remove.
@MainActor
final class PillView: NSView {
    enum Kind { case install, installed, remove }
    private let label = NSTextField(labelWithString: "")
    private var kind: Kind = .installed
    private var enabled = true
    private var dimmed = false
    private var pressed = false
    var onClick: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        label.isSelectable = false
        label.drawsBackground = false
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard window != nil else { return }
        // The accent changes with the theme: redo the fill and the text colour on it.
        NotificationCenter.default.addObserver(self, selector: #selector(colorsChanged),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
    }

    @objc private func colorsChanged() { refresh() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }

    private func refresh() {
        let (k, e, d) = (kind, enabled, dimmed)
        label.stringValue = ""
        set(k, enabled: e, dimmed: d)
    }

    func set(_ k: Kind, enabled e: Bool, dimmed d: Bool = false) {
        guard k != kind || e != enabled || d != dimmed || label.stringValue.isEmpty else { return }
        kind = k; enabled = e; dimmed = d
        switch k {
        case .install:
            label.attributedStringValue = NSAttributedString(string: "Install", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                                                                                          .foregroundColor: Self.textOnAccent()])
        case .remove:
            label.attributedStringValue = NSAttributedString(string: "Remove", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                                                                                         .foregroundColor: e ? NSColor.systemRed : NSColor.secondaryLabelColor])
        case .installed:
            let s = NSMutableAttributedString()
            if let img = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold)) {
                let a = NSTextAttachment()
                a.image = img
                s.append(NSAttributedString(attachment: a))
                s.append(NSAttributedString(string: " "))
            }
            s.append(NSAttributedString(string: "Installed"))
            s.addAttributes([.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor],
                            range: NSRange(location: 0, length: s.length))
            label.attributedStringValue = s
        }
        // Centred by the text itself, across the whole pill (exact, whatever the insets).
        let centred = NSMutableAttributedString(attributedString: label.attributedStringValue)
        let ps = NSMutableParagraphStyle()
        ps.alignment = .center
        centred.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: centred.length))
        label.attributedStringValue = centred
        alphaValue = d ? 0.5 : 1
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
    }

    private var padH: CGFloat { kind == .install ? 12 : kind == .remove ? 10 : 8 }

    /// The text's own size (NSTextField's intrinsic size came out short and clipped "Install").
    private var textSize: NSSize {
        let s = label.attributedStringValue.size()
        return NSSize(width: ceil(s.width) + 2, height: ceil(s.height))
    }

    override var fittingSize: NSSize {
        let s = textSize
        return NSSize(width: s.width + 2 * padH, height: s.height + 8)
    }

    /// Dark text on a light accent (yellow, orange), white otherwise.
    static func textOnAccent() -> NSColor {
        guard let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return .white }
        let lum = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return lum > 0.6 ? NSColor.black.withAlphaComponent(0.85) : .white
    }
    override var intrinsicContentSize: NSSize { fittingSize }

    override func layout() {
        super.layout()
        // The whole pill's width, text centred in it (a text-wide frame clipped "Install").
        let s = textSize
        label.frame = NSRect(x: 0, y: ((bounds.height - s.height) / 2).rounded(), width: bounds.width, height: s.height)
        layer?.cornerRadius = bounds.height / 2
    }

    override func updateLayer() {
        let c: NSColor
        switch kind {
        case .install: c = .controlAccentColor
        case .remove: c = NSColor.systemRed.withAlphaComponent(enabled ? 0.13 : 0.05)
        case .installed: c = NSColor.quaternaryLabelColor.withAlphaComponent(0.6)
        }
        layer?.backgroundColor = (pressed ? c.blended(withFraction: 0.2, of: .black) ?? c : c).cgColor
    }

    override func mouseDown(with event: NSEvent) {
        guard enabled else { return }
        pressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        needsDisplay = true
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The label never takes the click.
        frame.contains(point) ? self : nil
    }
}

final class StoreCardItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("StoreCard")
    override func loadView() { view = StoreCardView(frame: NSRect(x: 0, y: 0, width: 236, height: 200)) }
    var card: StoreCardView { view as! StoreCardView }
}

/// The grid's caption ("417 THEMES").
final class StoreGridHeader: NSView, NSCollectionViewElement {
    static let id = NSUserInterfaceItemIdentifier("StoreGridHeader")
    let label = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        label.frame = NSRect(x: StoreGridLayout.inset, y: 20, width: bounds.width - 2 * StoreGridLayout.inset, height: 15)
    }
    func set(_ s: String) {
        label.attributedStringValue = NSAttributedString(string: s, attributes: [.kern: 0.5, .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                                                                                 .foregroundColor: NSColor.secondaryLabelColor])
    }
}

// MARK: - layouts

/// Columns of cards between `StoreCardView.minWidth` and `maxWidth` wide, filling the width.
final class StoreGridLayout: NSCollectionViewFlowLayout {
    static let inset: CGFloat = 20
    static let spacing: CGFloat = 18
    static let lineSpacing: CGFloat = 20
    private(set) var columns = 1
    var onColumns: ((Int) -> Void)?
    /// The Store's zoom: the narrowest a card may be (fewer, bigger cards as it grows).
    var minCardWidth: CGFloat = StoreCardView.minWidth {
        didSet { if minCardWidth != oldValue { invalidateLayout() } }
    }

    override init() {
        super.init()
        scrollDirection = .vertical
        minimumLineSpacing = Self.lineSpacing
        headerReferenceSize = NSSize(width: 0, height: 35)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var preparedWidth: CGFloat = -1

    override func prepare() {
        let w = collectionView?.enclosingScrollView?.contentView.bounds.width ?? collectionView?.bounds.width ?? 800
        preparedWidth = w
        let avail = w - 2 * Self.inset
        let minW = minCardWidth
        let cols = max(1, Int((avail + Self.spacing) / (minW + Self.spacing)))
        // Cards stretch to fill the row, but not past the scene pictures' own size (sharp).
        let maxW = min(StoreCardView.maxWidth, max(minW, minW * 1.3))
        let cardW = max(40, min(maxW, floor((avail - CGFloat(cols - 1) * Self.spacing) / CGFloat(cols))))
        let gap = cols > 1 ? floor((avail - CGFloat(cols) * cardW) / CGFloat(cols - 1)) : 0
        itemSize = NSSize(width: cardW, height: StoreCardView.height(width: cardW))
        minimumInteritemSpacing = max(0, gap - 0.5)
        sectionInset = NSEdgeInsets(top: 14, left: Self.inset, bottom: Self.inset, right: Self.inset)
        if cols != columns { columns = cols; let c = cols; DispatchQueue.main.async { [weak self] in self?.onColumns?(c) } }
        super.prepare()
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        abs(newBounds.width - preparedWidth) > 0.5
    }
}

// MARK: - scroll views

/// A shelf: scrolls sideways, and hands gestures that are mostly up/down to the page
/// around it.
final class ShelfScrollView: NSScrollView {
    private var vertical: Bool?

    override func scrollWheel(with e: NSEvent) {
        if e.phase == .began || (e.phase == [] && e.momentumPhase == []) { vertical = nil }
        if vertical == nil, e.scrollingDeltaX != 0 || e.scrollingDeltaY != 0 {
            vertical = abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX)
        }
        if vertical == true, let outer = superview?.enclosingScrollView ?? (nextResponder as? NSView)?.enclosingScrollView {
            outer.scrollWheel(with: e)
        } else if vertical == true {
            nextResponder?.scrollWheel(with: e)
        } else {
            super.scrollWheel(with: e)
        }
        if e.phase == .ended || e.phase == .cancelled { if e.momentumPhase == [] { /* momentum may follow */ } }
        if e.momentumPhase == .ended { vertical = nil }
    }
}

/// Never takes the keyboard (the Store's key monitor and search field keep it).
final class StoreCollectionView: NSCollectionView {
    override var acceptsFirstResponder: Bool { false }

    /// Pictures are decoded for the screen the window is on.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        guard let w = window else { return }
        SceneThumbs.shared.useScreen(w.screen)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSWindow.didChangeScreenNotification, object: w)
    }

    @objc private func screenChanged() { SceneThumbs.shared.useScreen(window?.screen) }
}

// MARK: - SwiftUI

/// A grid (vertical, with a caption) or a shelf (one row, sideways) of Store cards.
struct StoreCardGrid: NSViewRepresentable {
    enum Kind: Equatable { case grid, shelf(cardWidth: CGFloat) }
    let themes: [Theme]
    var kind: Kind = .grid
    var caption = ""
    /// The selected theme (for a shelf, only when the selection is on its row).
    var selection: String?
    /// When this changes, the grid goes back to the top.
    var resetKey = ""
    let store: StoreModel
    let app: AppModel
    var row: Int?
    var order: [String]?

    static func shelfHeight(cardWidth: CGFloat) -> CGFloat { StoreCardView.height(width: cardWidth) + 8 }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let c = context.coordinator
        let sv: NSScrollView = kind == .grid ? NSScrollView() : ShelfScrollView()
        let cv = StoreCollectionView()
        cv.isSelectable = false
        cv.backgroundColors = [.clear]
        switch kind {
        case .grid:
            let l = StoreGridLayout()
            l.onColumns = { [weak store] n in store?.columns = n }
            cv.collectionViewLayout = l
            cv.register(StoreGridHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: StoreGridHeader.id)
            sv.hasVerticalScroller = true
        case .shelf(let w):
            let l = NSCollectionViewFlowLayout()
            l.scrollDirection = .horizontal
            l.itemSize = NSSize(width: w, height: StoreCardView.height(width: w))
            l.minimumLineSpacing = 14
            l.minimumInteritemSpacing = 0
            l.sectionInset = NSEdgeInsets(top: 4, left: 2, bottom: 4, right: 2)
            cv.collectionViewLayout = l
            sv.hasHorizontalScroller = false
            sv.hasVerticalScroller = false
            sv.verticalScrollElasticity = .none
        }
        sv.autohidesScrollers = true
        sv.drawsBackground = false
        sv.documentView = cv
        cv.register(StoreCardItem.self, forItemWithIdentifier: StoreCardItem.id)
        cv.dataSource = c
        cv.delegate = c
        c.collection = cv
        c.scroll = sv
        c.kind = kind
        sv.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.scrolled), name: NSView.boundsDidChangeNotification, object: sv.contentView)
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        for item in coordinator.collection?.visibleItems() ?? [] { (item as? StoreCardItem)?.card.endDisplay() }
    }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
        weak var collection: NSCollectionView?
        weak var scroll: NSScrollView?
        var kind: Kind = .grid
        let actions = StoreCardActions()
        private var themes: [Theme] = []
        private var ids: [String] = []
        private var caption = ""
        private var selection: String?
        private var resetKey: String?
        private var lastOffset: CGFloat = 0
        private var lastPrefetchRow = Int.min

        func update(_ v: StoreCardGrid) {
            actions.store = v.store
            actions.app = v.app
            actions.row = v.row
            actions.order = v.order
            guard let cv = collection else { return }
            if kind == .grid, let l = cv.collectionViewLayout as? StoreGridLayout { l.minCardWidth = v.store.cardWidth }
            let newIDs = v.themes.map(\.id)
            let reset = resetKey != nil && resetKey != v.resetKey
            resetKey = v.resetKey
            let captionChanged = v.caption != caption
            caption = v.caption
            // (Same ids: the cards on screen check their own theme in `configure`.)
            if newIDs != ids {
                themes = v.themes
                ids = newIDs
                selection = v.selection
                cv.reloadData()
                if reset { scrollToStart() }
                lastPrefetchRow = .min
                DispatchQueue.main.async { [weak self] in self?.prefetch() }
                return
            }
            if captionChanged, kind == .grid {
                for h in cv.visibleSupplementaryViews(ofKind: NSCollectionView.elementKindSectionHeader) { (h as? StoreGridHeader)?.set(caption) }
            }
            themes = v.themes
            if reset { scrollToStart() }
            let selChanged = v.selection != selection
            selection = v.selection
            refreshVisible()
            if selChanged, let s = selection, let i = ids.firstIndex(of: s) { reveal(i) }
        }

        /// The state (installed, current, selected) of the cards on screen.
        func refreshVisible() {
            guard let cv = collection else { return }
            for ip in cv.indexPathsForVisibleItems() {
                guard let item = cv.item(at: ip) as? StoreCardItem, themes.indices.contains(ip.item) else { continue }
                let t = themes[ip.item]
                item.card.configure(t, state: actions.state(t, selected: t.id == selection), actions: actions)
            }
        }

        private func scrollToStart() {
            guard let sv = scroll else { return }
            sv.contentView.scroll(to: .zero)
            sv.reflectScrolledClipView(sv.contentView)
        }

        /// Scrolls the card into view (just enough), animated.
        private func reveal(_ i: Int) {
            guard let cv = collection, let sv = scroll,
                  let a = cv.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: i, section: 0)) else { return }
            let visible = sv.contentView.bounds
            var r = a.frame.insetBy(dx: -10, dy: -10)
            if kind == .grid, i < (cv.collectionViewLayout as? StoreGridLayout)?.columns ?? 1 { r.origin.y = 0; r.size.height = a.frame.maxY + 10 }
            guard !visible.contains(r) else { return }
            var o = visible.origin
            if kind == .grid {
                o.y = r.minY < visible.minY ? r.minY : r.maxY - visible.height
            } else {
                o.x = r.minX < visible.minX ? r.minX : r.maxX - visible.width
            }
            let docSize = cv.frame.size
            o.x = max(0, min(o.x, docSize.width - visible.width))
            o.y = max(0, min(o.y, docSize.height - visible.height))
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                sv.contentView.animator().setBoundsOrigin(o)
            }
            sv.reflectScrolledClipView(sv.contentView)
        }

        @objc func scrolled() {
            prefetch()
        }

        /// Decodes the pictures two screens ahead of the scroll (and one behind).
        func prefetch() {
            guard let cv = collection, let sv = scroll, let layout = cv.collectionViewLayout else { return }
            let b = sv.contentView.bounds
            let vertical = kind == .grid
            let offset = vertical ? b.minY : b.minX
            let forward = offset >= lastOffset
            lastOffset = offset
            // Only when the scroll crosses into a new half-screen.
            let step = max(1, (vertical ? b.height : b.width) / 2)
            let bucket = Int(offset / step) * (forward ? 1 : -1)
            guard bucket != lastPrefetchRow else { return }
            lastPrefetchRow = bucket
            let ahead: NSRect
            if vertical {
                ahead = NSRect(x: b.minX, y: b.minY - (forward ? b.height : 2 * b.height), width: b.width, height: b.height * 4)
            } else {
                ahead = NSRect(x: b.minX - (forward ? b.width : 2 * b.width), y: b.minY, width: b.width * 4, height: b.height)
            }
            let attrs = layout.layoutAttributesForElements(in: ahead)
            var list: [Theme] = []
            // Nearest first in the direction of travel.
            let sorted = attrs.compactMap(\.indexPath).filter { themes.indices.contains($0.item) }
                .sorted { forward ? $0.item < $1.item : $0.item > $1.item }
            for ip in sorted { list.append(themes[ip.item]) }
            SceneThumbs.shared.prefetch(list)
        }

        // MARK: data source

        func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { themes.count }

        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: StoreCardItem.id, for: indexPath)
            if let card = item as? StoreCardItem, themes.indices.contains(indexPath.item) {
                let t = themes[indexPath.item]
                card.card.configure(t, state: actions.state(t, selected: t.id == selection), actions: actions)
            }
            return item
        }

        func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                            at indexPath: IndexPath) -> NSView {
            let v = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: StoreGridHeader.id, for: indexPath)
            (v as? StoreGridHeader)?.set(caption)
            return v
        }

        func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
            (item as? StoreCardItem)?.card.willDisplay()
        }

        func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
            (item as? StoreCardItem)?.card.endDisplay()
        }
    }
}
#endif
