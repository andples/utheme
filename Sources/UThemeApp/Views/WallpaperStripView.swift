#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers
import UThemeKit

/// A theme's wallpapers as a row of thumbnails (docs/WALLPAPERS.md): the chosen one is
/// ringed; click to choose, right-click to remove a linked one, + (or drop pictures on the
/// row) to link more, and the + menu also generates gradients from the theme's colours.
/// Used in the picker's detail column and in Settings → Appearance.
struct WallpaperStripView: View {
    @ObservedObject var model: AppModel
    let theme: Theme
    var thumbSize = CGSize(width: 64, height: 40)
    @State private var strip: WallpaperStrip?
    @State private var dropTargeted = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                noneTile
                ForEach(strip?.items ?? []) { item in
                    WallpaperThumb(item: item, chosen: item.id == strip?.chosenID, size: thumbSize)
                        .onTapGesture { model.chooseWallpaper(item.entry, for: theme) }
                        .help(item.entry.name + (item.entry.kind == .linked ? " · right-click to remove" : ""))
                        .contextMenu {
                            Button("Use This Wallpaper") { model.chooseWallpaper(item.entry, for: theme) }
                            if let f = item.file, item.entry.kind != .generated {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f]) }
                            }
                            if item.entry.kind == .linked {
                                Divider()
                                Button("Remove") { model.removeWallpaper(item.entry, from: theme) }
                            }
                        }
                }
                addMenu
            }
            .padding(2)
        }
        .frame(height: thumbSize.height + 4)
        .background(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 2).opacity(dropTargeted ? 1 : 0))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            let theme = theme
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { MainActor.assumeIsolated { model.linkWallpapers([url], to: theme) } }
                }
            }
            return true
        }
        .onAppear(perform: load)
        .onChange(of: theme.id) { _, _ in strip = nil; load() }
        .onChange(of: model.wallpaperRevision) { _, _ in load() }
        .onChange(of: model.config.chosenWallpapers[theme.id]) { _, _ in load() }
    }

    /// None: switching to this theme leaves your desktop picture alone (the default).
    private var noneTile: some View {
        let on = strip != nil && strip?.chosenID == nil
        return ZStack {
            RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.5))
            Text("None").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
        }
        .frame(width: thumbSize.width, height: thumbSize.height)
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? Color.accentColor : .black.opacity(0.15), lineWidth: on ? 2 : 0.5))
        .contentShape(Rectangle())
        .onTapGesture { model.clearWallpaper(for: theme) }
        .help("Keep your own wallpaper")
    }

    private var addMenu: some View {
        Menu {
            Button("Add Pictures…") { model.chooseWallpaperFiles(for: theme) }
            Divider()
            ForEach(WallpaperGenerator.Style.allCases, id: \.self) { s in
                Button("Generate \(s.title) Gradient") { model.generateWallpaper(s, for: theme) }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                .frame(width: thumbSize.height, height: thumbSize.height)
                .background(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3])))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add a background")
    }

    private func load() {
        let id = theme.id
        model.loadWallpapers(theme) { s in if s.themeID == id { strip = s } }
    }
}

struct WallpaperThumb: View {
    let item: WallpaperStrip.Item
    let chosen: Bool
    let size: CGSize
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(chosen ? Color.accentColor : .black.opacity(0.15), lineWidth: chosen ? 2 : 0.5))
        .overlay(alignment: .bottomTrailing) {
            if chosen {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.white, Color.accentColor)
                    .padding(3)
            }
        }
        .contentShape(Rectangle())
        .onAppear(perform: load)
        .onChange(of: item.file) { _, _ in load() }
    }

    private func load() {
        guard let f = item.file else { image = nil; return }
        if let c = Thumbnails.shared.cached(f) { image = c; return }
        Thumbnails.shared.load(f, maxPixel: 160) { image = $0 }
    }
}
#endif
