#if os(macOS)
import AppKit
import Combine
import SwiftUI
import UThemeKit

/// The theme arc's state: which themes it shows, where it's focused (a fractional arc
/// position that animates), and its keys. The view (ArcView) only reads this.
@MainActor
final class ArcState: ObservableObject {
    enum Mode: String, CaseIterable { case all = "All", favourites = "Favourites" }

    let model: AppModel
    let layout = ArcLayout()
    @Published private(set) var themes: [Theme] = []
    @Published var mode: Mode = .all
    /// The arc position at the apex; integer when at rest. Positions wrap onto `themes`.
    @Published var focus: Double = 0
    /// The theme the pane is tinted with: the focused one after resting on it a moment.
    @Published var tint: Theme?
    @Published var showHelp = false
    private var tintTimer: Timer?

    /// What happens on apply / large preview / close; the controller sets them.
    var onApply: (Theme) -> Void = { _ in }
    var onPreview: (Theme) -> Void = { _ in }
    var onClose: () -> Void = {}

    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.84)

    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        // The stars and "Current" come from the model, which the view doesn't observe.
        model.$config.map(\.favorites).removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.favouritesChanged() }.store(in: &cancellables)
        model.$currentID.removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
    }

    /// The star is redrawn; the Favourites list loses (or gains) the theme. All keeps its
    /// order until it's opened again, so nothing jumps under you.
    private func favouritesChanged() {
        objectWillChange.send()
        if mode == .favourites { withAnimation(Self.spring) { rebuild(keep: focused?.id) } }
    }

    /// Installed themes in the picker's order (folders, then the rest), favourites first.
    func rebuild(keep id: String? = nil) {
        let favs = model.favorites
        var seen = Set(favs.map(\.id))
        var list = favs
        if mode == .all {
            let installed = model.installedThemes
            let byID = Dictionary(installed.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let filed = model.config.folders.flatMap(\.themes).compactMap { byID[$0] }
            for t in filed + installed where seen.insert(t.id).inserted { list.append(t) }
        }
        if list.isEmpty, mode == .favourites { mode = .all; return rebuild(keep: id) }
        themes = list
        let target = id.flatMap { i in list.firstIndex { $0.id == i } } ?? 0
        focus = Double(target)
        settle()
    }

    /// Each time it opens: everything, on the current theme.
    func reset() {
        mode = .all
        showHelp = false
        tint = nil
        rebuild(keep: model.currentID)
    }

    var count: Int { themes.count }
    var focusedIndex: Int? { layout.index(at: Int(focus.rounded()), count: count) }
    var focused: Theme? { focusedIndex.map { themes[$0] } }

    // MARK: moving

    func step(_ delta: Int, animated: Bool = true) {
        guard count > 0 else { return }
        let target = layout.clamp(focus.rounded() + Double(delta), count: count)
        if animated { withAnimation(Self.spring) { focus = target } } else { focus = target }
        settle()
    }

    func jump(to index: Int) {
        guard count > 0 else { return }
        let p = Double(layout.position(of: index, near: focus, count: count))
        withAnimation(Self.spring) { focus = p }
        settle()
    }

    /// Trackpad / wheel: follow the fingers without animation, snap when they lift.
    func drag(by positions: Double) {
        guard count > 0 else { return }
        var f = focus + positions
        if !layout.wraps(count: count) {
            // Rubber band a little past the ends.
            let lo = 0.0, hi = Double(count - 1)
            if f < lo { f = lo - min(0.4, (lo - f) * 0.4) }
            if f > hi { f = hi + min(0.4, (f - hi) * 0.4) }
        }
        focus = f
        tintTimer?.invalidate()
    }

    func snap() {
        guard count > 0 else { return }
        withAnimation(Self.spring) { focus = layout.clamp(focus.rounded(), count: count) }
        settle()
    }

    /// The pane takes the focused theme's colours once the arc rests on it ~0.4 s.
    private func settle() {
        tintTimer?.invalidate()
        tintTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                withAnimation(.easeInOut(duration: 0.35)) { self.tint = self.focused }
            }
        }
    }

    func toggleMode() {
        let id = focused?.id
        mode = mode == .all ? .favourites : .all
        if mode == .favourites && model.favorites.isEmpty {
            mode = .all
            model.flash("No favourites yet: press f on a theme to add it")
            return
        }
        withAnimation(Self.spring) { rebuild(keep: id) }
    }

    // MARK: keys

    /// Keys while the arc is key. Returns true when handled.
    func handle(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        let chars = e.charactersIgnoringModifiers ?? ""
        let code = e.keyCode
        if showHelp { withAnimation(.easeOut(duration: 0.15)) { showHelp = false }; return true }
        switch code {
        case 53: onClose(); return true                         // esc
        case 123: step(-1); return true                          // ←
        case 124: step(1); return true                           // →
        case 126: step(-1); return true                          // ↑
        case 125: step(1); return true                           // ↓
        case 36, 76, 49: if let t = focused { onApply(t) }; return true  // ⏎, enter, space
        case 48: toggleMode(); return true                       // tab
        case 115: if count > 0 { jump(to: 0) }; return true      // home
        case 119: if count > 0 { jump(to: count - 1) }; return true  // end
        default: break
        }
        if mods == .command {
            switch chars {
            case "w": onClose(); return true
            case "z": model.undo(); return true
            default: return false
            }
        }
        guard mods.isEmpty else { return false }
        switch chars {
        case "h", "k": step(-1)
        case "l", "j": step(1)
        case "H": step(-5)
        case "L": step(5)
        case "g": if count > 0 { jump(to: 0) }
        case "G": if count > 0 { jump(to: count - 1) }
        case "p", "P": if let t = focused { onPreview(t) }
        case "t": if let t = focused { model.tryTheme(t); onClose() }
        case "f": if let t = focused { model.toggleFavorite(t) }
        case "s":
            if let id = Engine.randomPick(themes.map(\.id), excluding: focused?.id),
               let i = themes.firstIndex(where: { $0.id == id }) { jump(to: i) }
        case "u": model.undo()
        case "q": onClose()
        case "?", "/": withAnimation(.easeOut(duration: 0.15)) { showHelp = true }
        default: return false
        }
        return true
    }
}
#endif
