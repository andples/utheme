#if os(macOS)
import AppKit
import UThemeKit

/// A theme's wallpapers for the picker strip and Settings (docs/WALLPAPERS.md).
struct WallpaperStrip: Equatable {
    struct Item: Equatable, Identifiable {
        var entry: WallpaperEntry
        /// The picture to show (a generated one is written first).
        var file: URL?
        var id: String { entry.id }
    }
    var themeID: String
    var items: [Item]
    var chosenID: String?
}

extension AppModel {
    /// Loads `theme`'s wallpapers on the worker.
    func loadWallpapers(_ theme: Theme, done: @escaping @MainActor (WallpaperStrip) -> Void) {
        let id = theme.id
        work({ e -> WallpaperStrip in
            let (t, list, chosen) = try e.wallpapers(for: id)
            let items = list.map { WallpaperStrip.Item(entry: $0, file: try? ThemeWallpapers.file(for: $0, theme: t, paths: e.paths)) }
            return WallpaperStrip(themeID: t.id, items: items, chosenID: chosen?.id)
        }) { r in if case .success(let s) = r { done(s) } }
    }

    /// Runs a wallpaper change on the worker, then refreshes strips and settings.
    private func wallpaperJob(_ job: @escaping @Sendable (Engine) throws -> Void) {
        work({ e -> String? in
            let had = e.adapter(ThemeWallpapers.adapterID)?.warnings(e.planContext) ?? []
            try job(e)
            // The first change over a wallpaper utheme can't put back: say so once.
            return had.isEmpty ? e.adapter(ThemeWallpapers.adapterID)?.warnings(e.planContext).first : nil
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let warning): if let warning { self.flash("Wallpaper set. Note: " + warning + ".") }
            case .failure(let err): self.flash("\(err)")
            }
            self.wallpaperRevision += 1
            self.refreshStatuses()
        }
    }

    /// Links pictures (e.g. dropped files) to `theme`; the last one becomes its wallpaper.
    func linkWallpapers(_ urls: [URL], to theme: Theme) {
        let id = theme.id
        wallpaperJob { e in for u in urls { try e.linkWallpaper(u, to: id) } }
    }

    func generateWallpaper(_ style: WallpaperGenerator.Style, for theme: Theme) {
        let id = theme.id
        wallpaperJob { e in try e.generateWallpaper(style, for: id) }
    }

    func chooseWallpaper(_ entry: WallpaperEntry, for theme: Theme) {
        let id = theme.id, eid = entry.id
        wallpaperJob { e in try e.setWallpaper(eid, for: id) }
    }

    func clearWallpaper(for theme: Theme) {
        let id = theme.id
        wallpaperJob { e in try e.clearWallpaper(for: id) }
    }

    func removeWallpaper(_ entry: WallpaperEntry, from theme: Theme) {
        let id = theme.id, eid = entry.id
        wallpaperJob { e in try e.unlinkWallpaper(eid, from: id) }
    }

    /// An open panel for pictures to link to `theme`.
    func chooseWallpaperFiles(for theme: Theme) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        panel.message = "Backgrounds for \(theme.name)"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK { linkWallpapers(panel.urls, to: theme) }
    }

    /// The "Next wallpaper" hotkey: the current theme's next wallpaper, through `transition`.
    func nextWallpaperByHotkey() {
        commitPendingTransition?()
        work({ e -> (Theme, URL?, WallpaperEntry, URL?)? in
            let (t, list, chosen) = try e.wallpapers()
            guard !list.isEmpty else { return nil }
            let i = chosen.flatMap { c in list.firstIndex { $0.id == c.id } } ?? -1
            let next = list[(i + 1) % list.count]
            let from = chosen.flatMap { try? ThemeWallpapers.file(for: $0, theme: t, paths: e.paths) }
            return (t, from, next, try? ThemeWallpapers.file(for: next, theme: t, paths: e.paths))
        }) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let (t, from, next, to)?):
                self.viaTransition(from, to, t) { self.chooseWallpaper(next, for: t) }
            case .success(nil): self.flash("This theme has no wallpapers yet. Add some in the picker.")
            case .failure(let err): self.flash("\(err)")
            }
        }
    }

    /// The "Next theme + wallpaper" hotkey: the next theme in the rotation (favourites if
    /// two or more, else installed), with its chosen wallpaper, through `transition`.
    func nextThemeByHotkey() {
        commitPendingTransition?()
        work({ e -> (Theme, URL?, URL?)? in
            guard let target = e.cycleTarget(1) else { return nil }
            func file(_ t: Theme?) -> URL? {
                guard let t, let c = ThemeWallpapers.chosen(for: t, paths: e.paths, config: e.config) else { return nil }
                return try? ThemeWallpapers.file(for: c, theme: t, paths: e.paths)
            }
            return (target, file(e.currentTheme), file(target))
        }) { [weak self] r in
            guard let self, case .success(let (t, from, to)?) = r else { return }
            // Auto mode only saves a pick for the other appearance: nothing to animate.
            if self.config.auto && t.isLight == Self.systemIsDark { self.apply(t); return }
            self.viaTransition(from, to, t) { self.apply(t) }
        }
    }

    /// Hands the switch to `transition` if one is plugged in, else commits now. Wallpapers
    /// only count when the wallpaper integration is on.
    /// It starts from the real desktop picture, and ends on the theme's picked wallpaper or,
    /// with none picked, the same desktop picture (it won't change).
    private func viaTransition(_ from: URL?, _ to: URL?, _ theme: Theme, _ commit: @escaping () -> Void) {
        let on = config.isEnabled(ThemeWallpapers.adapterID)
        let desk = WallpaperWatcher.currentURL()
        if let transition { transition(desk ?? from, (on ? to : nil) ?? desk, theme, commit) } else { commit() }
    }
}
#endif
