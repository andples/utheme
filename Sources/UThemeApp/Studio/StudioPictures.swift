#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UThemeKit

/// The draft's pictures (docs/STUDIO.md "Wallpaper"): add (copied into the draft, the
/// original stays where it is), remove, drag to reorder, star the one utheme sets as the
/// wallpaper (`[macos] wallpaper`), and take the unlocked colours from a picture.
@MainActor
struct StudioPicturesPanel: View {
    @ObservedObject var studio: StudioModel
    @AppStorage("studioExtractKeepsMode") private var keepMode = true
    @State private var dropping = false

    var body: some View {
        let _ = studio.revision
        let d = studio.draft
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pictures").font(.headline)
                Text("The starred one is the wallpaper (else the first). They're copied into the theme when you save; drag to reorder.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if d.backgrounds.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle.angled").font(.title2).foregroundStyle(.secondary)
                    Text("No pictures: the wallpaper is a gradient made from the colours.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Text("Drop pictures here, or add some.").font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.tertiary))
            } else {
                List {
                    ForEach(Array(d.backgrounds.enumerated()), id: \.element) { i, url in
                        PictureRow(studio: studio, url: url, index: i, preferred: d.preferredBackground == url,
                                   keepMode: keepMode)
                    }
                    .onMove { from, to in
                        guard let f = from.first else { return }
                        studio.movePicture(from: f, to: f < to ? to - 1 : to)
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: false))
                .frame(height: min(300, CGFloat(d.backgrounds.count) * 62 + 8))
            }
            HStack {
                Button { choose() } label: { Label("Add Pictures…", systemImage: "plus") }
                Button { addDesktopPicture() } label: { Label("Use Desktop Picture", systemImage: "desktopcomputer") }
                    .help("Add the picture on this screen's desktop now (read only; nothing on your desktop changes)")
                Spacer()
            }
            .controlSize(.small)
            Divider()
            Toggle("Taking colours keeps \(studio.isLight ? "light" : "dark") mode", isOn: $keepMode)
                .font(.caption)
                .help("Off: a bright picture makes a light theme, a dark one a dark theme")
            let locked = d.locked.count
            Text(locked == 0 ? "Taking colours from a picture changes every colour (lock the ones to keep). ⌘Z undoes it."
                 : "Taking colours from a picture keeps the \(locked) locked colour\(locked == 1 ? "" : "s"). ⌘Z undoes it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 400)
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3).padding(4)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            load(providers)
            return true
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = "Pictures for “\(studio.draft.name)”. They're copied; the originals stay where they are."
        if panel.runModal() == .OK { studio.addPictures(panel.urls) }
    }

    private func addDesktopPicture() {
        guard let screen = NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen),
              ThemeDraft.isImage(url) else {
            studio.app.flash("Couldn't read the desktop picture")
            return
        }
        studio.addPictures([url])
    }

    private func load(_ providers: [NSItemProvider]) {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, ThemeDraft.isImage(url) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { studio.addPictures([url]) } }
            }
        }
    }
}

/// One picture: thumbnail, name, star (the wallpaper), take colours, remove.
@MainActor
struct PictureRow: View {
    @ObservedObject var studio: StudioModel
    let url: URL
    let index: Int
    let preferred: Bool
    let keepMode: Bool
    @State private var thumb: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                if let thumb {
                    Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color.gray.opacity(0.2)
                }
            }
            .frame(width: 80, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(preferred ? Color.accentColor : .clear, lineWidth: 2))
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
                Text(preferred ? "Wallpaper" : "#\(index + 1)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { studio.setPreferredPicture(url) } label: {
                Image(systemName: preferred ? "star.fill" : "star").foregroundStyle(preferred ? .yellow : .secondary)
            }
            .help(preferred ? "This is the wallpaper" : "Make this the wallpaper")
            Button { studio.extractPalette(from: url, keepMode: keepMode) } label: {
                if studio.extracting == url { ProgressView().controlSize(.mini) } else { Image(systemName: "eyedropper.halffull") }
            }
            .disabled(studio.extracting != nil)
            .help("Take the unlocked colours from this picture")
            Button { studio.removePicture(at: index) } label: { Image(systemName: "minus.circle") }
                .help("Remove from the theme (the file isn't deleted)")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 3)
        .onAppear { Thumbnails.shared.load(url, maxPixel: 200) { thumb = $0 } }
    }
}

// MARK: - history strip

/// A timeline of the draft's colours (each edit, undo, redo and save), autosaved with
/// the draft. Point at a snapshot to see it on the canvas, click to go back to it (an
/// undoable step of its own, so nothing is lost).
@MainActor
struct StudioHistoryStrip: View {
    @ObservedObject var studio: StudioModel

    var body: some View {
        let _ = studio.revision
        let items = studio.history.items
        let current = studio.currentHistoryID
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("History").font(.caption.weight(.semibold))
                Text("\(items.count) snapshot\(items.count == 1 ? "" : "s") · point to preview, click to go back")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let p = studio.previewItem {
                    Text("Previewing \(p.label), \(p.date.formatted(date: .omitted, time: .shortened))")
                        .font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                }
                Button { studio.showHistory = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Hide the history (⌘Y)")
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(items) { item in
                            HistoryCell(item: item, current: item.id == current, previewing: studio.previewItem?.id == item.id)
                                .id(item.id)
                                .onHover { inside in
                                    if inside { studio.previewItem = item } else if studio.previewItem?.id == item.id { studio.previewItem = nil }
                                }
                                .onTapGesture { if item.id != current { studio.restoreHistory(item) } }
                                .help(item.id == current ? "\(item.label): the draft now" : "Go back to “\(item.label)”")
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onAppear { proxy.scrollTo(items.last?.id, anchor: .trailing) }
                .onChange(of: items.count) { _, _ in proxy.scrollTo(items.last?.id, anchor: .trailing) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }
}

struct HistoryCell: View {
    let item: DraftHistory.Item
    let current: Bool
    let previewing: Bool

    var body: some View {
        let p = item.palette
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(Color(p.background))
                VStack(alignment: .leading, spacing: 3) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(p.foreground)).frame(width: 34, height: 3)
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(p.accent)).frame(width: 22, height: 3)
                    HStack(spacing: 2) {
                        ForEach(["red", "yellow", "green", "cyan", "blue", "magenta"], id: \.self) { k in
                            Circle().fill(Color(p.rgb(k))).frame(width: 6, height: 6)
                        }
                    }
                }
                .padding(5)
                if item.saved {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 9)).foregroundStyle(.green)
                        .padding(3).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(width: 74, height: 34)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(
                current ? Color.accentColor : previewing ? Color.primary.opacity(0.6) : Color.primary.opacity(0.12),
                lineWidth: current || previewing ? 2 : 1))
            Text(item.label).font(.system(size: 9.5, weight: current ? .semibold : .regular)).lineLimit(1)
                .frame(width: 74, alignment: .leading)
            Text(item.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}
#endif
