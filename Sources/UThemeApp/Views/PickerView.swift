#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

enum ModeFilter: String, CaseIterable, Identifiable {
    case all = "All", dark = "Dark", light = "Light"
    var id: String { rawValue }
}

/// Search and the dark/light filter, shared by the picker and the Store.
enum ThemeSearch {
    static func filter(_ themes: [Theme], query: String, mode: ModeFilter) -> [Theme] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        return themes.filter { t in
            switch mode {
            case .all: break
            case .dark: if t.isLight { return false }
            case .light: if !t.isLight { return false }
            }
            guard !q.isEmpty else { return true }
            let hay = ([t.name, t.id, t.meta.family ?? "", t.palette.mode] + t.meta.tags).joined(separator: " ").lowercased()
            return q.split(separator: " ").allSatisfy { hay.contains($0) }
        }
    }
}

/// The popover: search, filter, preview, and a grid of folders and theme cards.
/// Drop one theme on another to make a folder. A folder opens inline: the grid splits under
/// its row and its themes slide into the list in a drawer.
@MainActor
struct PickerView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: PickerState
    @FocusState private var focus: PickerState.Field?
    @State private var background: NSImage?
    @State private var renameText = ""
    @State private var codeHovered = false

    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 10), count: state.columnCount) }

    /// What the preview shows: the hovered card, else the keyboard selection, else the current theme.
    private var shown: Theme? {
        if case .theme(let t)? = state.subject { return t }
        return nil
    }

    var body: some View {
        Group {
            if state.largePreview != nil {
                LargePreviewView(model: model, state: state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                gridPanel
            }
        }
        .onAppear { focus = nil }
        // Mirror focus both ways so the key monitor knows when a field is being typed in.
        .onChange(of: focus) { _, f in if state.focus != f { state.focus = f } }
        .onChange(of: state.focus) { _, f in if focus != f { focus = f } }
        .onChange(of: state.query) { _, _ in
            if state.isSearching { state.selection = state.searchResults.first?.id }
        }
    }

    /// The picker itself: header, grid, footer, and the detail column.
    private var gridPanel: some View {
        ZStack {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    header
                    if let trial = model.trial { trialBanner(trial) }
                    if let msg = model.message { messageBanner(msg) }
                    Divider()
                    grid
                    Divider()
                    footer
                }
                .frame(maxWidth: .infinity)
                if state.showPreview, let subject = state.subject {
                    Divider()
                    Group {
                        switch subject {
                        case .theme(let t): detail(t)
                        case .folder(let f): folderDetail(f)
                        }
                    }
                    .frame(width: 330)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            if state.showHelp {
                keySheet.transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .frame(width: PickerWindow.size.width, height: PickerWindow.size.height)
    }

    // MARK: detail

    /// The right-hand column: the hovered or selected theme as code, its name, every
    /// colour (labelled), and Apply with the theme's own chip, then plain icons.
    private func detail(_ t: Theme) -> some View {
        let p = t.palette
        let fav = model.config.favorites.contains(t.id)
        return VStack(alignment: .leading, spacing: 14) {
            CodePreview(palette: p, language: state.previewLanguage) { state.previewLanguage = state.previewLanguage.next }
                .frame(height: 300)
                .contentShape(Rectangle())
                .onTapGesture { state.openLargePreview(t.id) }
                .onHover { codeHovered = $0 }
                .overlay(alignment: .bottomTrailing) {
                    if codeHovered {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold))
                            Text("Large preview").font(.system(size: 11, weight: .medium))
                            KeyHint("space")
                        }
                        .foregroundStyle(.white)
                        .padding(.leading, 9).padding(.trailing, 5).padding(.vertical, 4)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .padding(10)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: codeHovered)
                .help("Open the large preview (space)")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(t.name).font(.system(size: 19, weight: .bold)).lineLimit(1)
                    if t.id == model.currentID {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(p.accent))
                    }
                    if fav { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow) }
                }
                Text(([t.isLight ? "Light" : "Dark", t.meta.author.map { "by \($0)" }, model.config.folder(of: t.id).map { "in \($0.name)" }]
                      .compactMap { $0 }).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            swatches(p)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ApplyChipButton(palette: p, isApplied: t.id == model.currentID,
                                isApplying: model.applyingID == t.id && t.id != model.currentID) { model.apply(t) }
                Spacer()
                iconButton("arrow.up.left.and.arrow.down.right", "Large preview · Space") { state.openLargePreview(t.id) }
                iconButton("timer", "Try for 10 s · T") { model.tryTheme(t) }
                iconButton(fav ? "star.fill" : "star", "Favourite · F", tint: fav ? .yellow : nil) { model.toggleFavorite(t) }
                iconButton("link", "Copy share code · C") { model.copyShareCode(t) }
                Menu {
                    Button("Open in Studio") { AppDelegate.shared?.showStudio(.theme(t)) }
                    Button("Make Your Own…") { AppDelegate.shared?.showMaker() }
                    Menu("Move to Folder") {
                        ForEach(model.config.folders.filter { !$0.themes.contains(t.id) }) { f in
                            Button(f.name) { model.drop(t.id, on: .folder(f.name)) }
                        }
                        if !model.config.folders.isEmpty { Divider() }
                        Button("New Folder") {
                            let id = t.id
                            model.updateConfig { c in c.file([id], into: c.freeFolderName(t.isLight ? "Light" : "Dark")) }
                        }
                    }
                    Divider()
                    Button("Copy Slack Theme") { copy(Exporter.export(t, format: "slack")) }
                    Button("Copy Ghostty Palette") { copy(Exporter.export(t, format: "ghostty")) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([t.directory]) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(width: 32, height: 32)
                .help("More: make your own, move to folder, copy for Slack or Ghostty, show in Finder")
            }
        }
        .padding(14)
        .animation(.easeOut(duration: 0.15), value: t.id)
    }

    /// The detail column for a folder: what's inside (each theme in its own colours), a
    /// strip of their key colours, and what you can do with the folder.
    private func folderDetail(_ f: ThemeFolder) -> some View {
        let all = state.allContents(of: f.name)
        let shown = state.contents(of: f.name)
        let dark = all.filter { !$0.isLight }.count
        let isOpen = state.openFolder == f.name
        let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
        let visible = Array(shown.prefix(shown.count > 10 ? 9 : 10))
        return VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                if shown.isEmpty {
                    Text(all.isEmpty ? "This folder is empty." : "No \(state.filter.rawValue.lowercased()) themes in this folder.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(visible) { t in
                            FolderMemberTile(theme: t, isCurrent: t.id == model.currentID)
                                .onTapGesture {
                                    if state.openFolder != f.name { state.open(folder: f.name) }
                                    state.selection = t.id
                                }
                                .help("\(t.name): open the folder on it")
                        }
                        if shown.count > visible.count {
                            Text("+\(shown.count - visible.count) more")
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(0.05)))
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(8)
            .frame(height: 300)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Image(systemName: "folder.fill").foregroundStyle(.secondary)
                    Text(f.name).font(.system(size: 19, weight: .bold)).lineLimit(1)
                }
                Text(["\(all.count) theme\(all.count == 1 ? "" : "s")",
                      dark > 0 ? "\(dark) dark" : nil,
                      all.count - dark > 0 ? "\(all.count - dark) light" : nil,
                      state.filter == .all ? nil : "\(shown.count) shown"]
                     .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }

            // The folder's key colours: each theme's background into its accent, side by side.
            VStack(alignment: .leading, spacing: 4) {
                Text("colours").font(.system(size: 9.5)).foregroundStyle(.secondary)
                LinearGradient(colors: all.isEmpty ? [Color.secondary.opacity(0.2)]
                               : all.flatMap { [Color($0.palette.background), Color($0.palette.accent)] },
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.1)))
            }

            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Button { state.open(folder: f.name) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isOpen ? "folder" : "folder.fill").font(.system(size: 13))
                        Text(isOpen ? "Close" : "Open").font(.system(size: 13, weight: .semibold))
                        KeyHint("⏎")
                    }
                    .padding(.leading, 10).padding(.trailing, 12)
                    .frame(height: 34)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                iconButton("pencil", "Rename · R") { state.renameFolderNamed(f.name) }
                iconButton("folder.badge.minus", "Ungroup: themes back to the grid · Shift-X") { state.ungroupFolder(f.name) }
            }
        }
        .padding(14)
        .animation(.easeOut(duration: 0.15), value: f.name)
    }

    /// The 16 terminal colours (normal, then bright) and the app colours, each row labelled.
    private func swatches(_ p: Palette) -> some View {
        let ui: [(String, String)] = [("background", "bg"), ("lighter_background", "surface"), ("selection", "select"),
                                      ("muted", "muted"), ("foreground", "text"), ("accent", "accent")]
        func chip(_ key: String) -> some View {
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(p.rgb(key)))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.1)))
                .frame(height: 18)
                .help("\(key) \(p.rgb(key).hex)")
        }
        func label(_ s: String) -> some View {
            Text(s).font(.system(size: 9.5)).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                label("terminal")
                HStack(spacing: 4) { ForEach(0..<8, id: \.self) { chip("color\($0)") } }
            }
            HStack(spacing: 6) {
                label("bright")
                HStack(spacing: 4) { ForEach(8..<16, id: \.self) { chip("color\($0)") } }
            }
            HStack(alignment: .top, spacing: 6) {
                label("app").frame(height: 18)
                HStack(spacing: 4) {
                    ForEach(ui, id: \.0) { key, short in
                        VStack(spacing: 3) {
                            chip(key)
                            Text(short).font(.system(size: 8.5)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    /// A plain icon: grey, white on hover, with a tooltip naming the action and its key.
    private func iconButton(_ symbol: String, _ help: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        IconButton(symbol: symbol, tint: tint, action: action).help(help)
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search themes", text: $state.query)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .search)
                if state.query.isEmpty && focus != .search {
                    KeyHint("/")
                } else if !state.query.isEmpty {
                    Button { state.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))

            filterMenu

            Button { state.togglePreview() } label: {
                Image(systemName: state.showPreview ? "sidebar.right" : "rectangle")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .help(state.showPreview ? "Hide the preview (P or ⌘P)" : "Show the preview (P or ⌘P)")
        }
        .padding(12)
    }

    /// Show all, dark or light themes. Folders stay; they show only what matches inside.
    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $state.filter) {
                Label("All Themes", systemImage: "circle.lefthalf.filled").tag(ModeFilter.all)
                Label("Dark Themes", systemImage: "moon.fill").tag(ModeFilter.dark)
                Label("Light Themes", systemImage: "sun.max.fill").tag(ModeFilter.light)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: state.filter == .all ? "line.3.horizontal.decrease.circle"
                      : "line.3.horizontal.decrease.circle.fill")
                Text(state.filter.rawValue)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Show all, dark or light themes (Tab cycles)")
    }

    // MARK: grid

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if state.isSearching {
                        sectionTitle("\(state.searchResults.count) found")
                        if state.searchResults.isEmpty {
                            Text("No theme matches “\(state.query)”.").foregroundStyle(.secondary).padding(.vertical, 20)
                                .frame(maxWidth: .infinity)
                        }
                    } else if state.filter == .all && !model.favorites.isEmpty {
                        sectionTitle("Favourites")
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(model.favorites) { t in card(t, idPrefix: "fav-", draggable: false) }
                        }
                    }
                    if !state.isSearching {
                        sectionTitle(state.filter == .all ? "Your themes" : "\(state.filter.rawValue) themes")
                    }
                    VStack(spacing: 10) {
                        ForEach(state.lines) { line in
                            switch line {
                            case .items(let ids):
                                row(ids)
                            case .drawer(let name, let column, let rows):
                                drawer(name, column: column, rows: rows)
                                    .transition(.asymmetric(
                                        insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .top)),
                                        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))))
                            }
                        }
                    }
                    if !state.isSearching { makeYourOwnCard }
                }
                .padding(12)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: model.config.folders)
                .animation(.easeOut(duration: 0.2), value: state.filter)
                .background {
                    // Dropping a theme between the cards takes it out of its folder.
                    Color.clear.contentShape(Rectangle())
                        .onDrop(of: [.text], delegate: UnfileDrop(state: state, model: model))
                }
            }
            .onChange(of: state.selection) { _, new in
                guard let new else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    /// A row of up to three cards; empty slots keep the columns lined up.
    private func row(_ ids: [String]) -> some View {
        HStack(spacing: 10) {
            ForEach(ids, id: \.self) { id in cell(id) }
            ForEach(0..<(state.columnCount - ids.count), id: \.self) { _ in Color.clear.frame(height: 1) }
        }
    }

    @ViewBuilder private func cell(_ id: String) -> some View {
        Group {
            if id == PickerState.storeCardID {
                getThemesCard
            } else if id.hasPrefix(PickerState.folderPrefix),
                      let f = state.folders.first(where: { $0.name == String(id.dropFirst(PickerState.folderPrefix.count)) }) {
                folderCard(f)
            } else if let t = model.theme(id) {
                card(t)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).tracking(0.6)
    }

    private func card(_ t: Theme, idPrefix: String = "", draggable: Bool = true) -> some View {
        let base = ThemeCard(theme: t,
                             isCurrent: t.id == model.currentID,
                             isSelected: idPrefix.isEmpty && t.id == state.selection,
                             isFavorite: model.config.favorites.contains(t.id),
                             isApplying: model.applyingID == t.id && t.id != model.currentID,
                             isDropTarget: state.dropTarget == .theme(t.id) && state.dragging != t.id)
            .id(idPrefix + t.id)
            .opacity(state.dragging == t.id ? 0.4 : 1)
            .onHover { inside in
                if inside { model.hovered = t; state.hoveredFolder = nil }
                else if model.hovered?.id == t.id { model.hovered = nil }
            }
            .onTapGesture { state.activate(t.id) }
            .contextMenu { cardMenu(t) }
            .help(t.isLight ? "\(t.name) · light" : "\(t.name) · dark")
        return Group {
            if draggable {
                base
                    .onDrag { startDrag(t.id) }
                    .onDrop(of: [.text], delegate: PickerDrop(target: .theme(t.id), state: state, model: model))
            } else {
                base
            }
        }
    }

    private func startDrag(_ id: String) -> NSItemProvider {
        state.dragging = id
        model.hovered = nil
        return NSItemProvider(object: id as NSString)
    }

    @ViewBuilder private func cardMenu(_ t: Theme) -> some View {
        Button("Apply") { model.apply(t) }
        Button("Try for 10 Seconds") { model.tryTheme(t) }
        Button("Open in Studio") { AppDelegate.shared?.showStudio(.theme(t)) }
        Divider()
        Button(model.config.favorites.contains(t.id) ? "Remove from Favourites" : "Add to Favourites") { model.toggleFavorite(t) }
        Menu("Move to Folder") {
            ForEach(model.config.folders.filter { !$0.themes.contains(t.id) }) { f in
                Button(f.name) { model.drop(t.id, on: .folder(f.name)) }
            }
            if !model.config.folders.isEmpty { Divider() }
            Button("New Folder") {
                let id = t.id
                model.updateConfig { c in c.file([id], into: c.freeFolderName(t.isLight ? "Light" : "Dark")) }
            }
        }
        if model.config.folder(of: t.id) != nil {
            Button("Remove from Folder") { model.unfile(t.id) }
        }
        Button("Use as \(t.isLight ? "Light" : "Dark") Theme in Auto Mode") {
            let id = t.id, light = t.isLight
            model.updateConfig { c in if light { c.lightTheme = id } else { c.darkTheme = id } }
        }
        Divider()
        Button("Copy Share Code") { model.copyShareCode(t) }
        Button("Copy Slack Theme") { copy(Exporter.export(t, format: "slack")) }
        Button("Copy Ghostty Palette") { copy(Exporter.export(t, format: "ghostty")) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([t.directory]) }
    }

    // MARK: folders

    private func folderCard(_ f: ThemeFolder) -> some View {
        let id = PickerState.folderPrefix + f.name
        let isOpen = state.openFolder == f.name
        return FolderCard(name: f.name,
                          themes: state.allContents(of: f.name),
                          matching: state.contents(of: f.name).count,
                          filtered: state.filter != .all,
                          isSelected: state.selection == id,
                          isDropTarget: state.dropTarget == .folder(f.name),
                          hidesName: state.renamingCard == f.name)
            .overlay(alignment: .bottomLeading) {
                if state.renamingCard == f.name {
                    TextField("Folder name", text: $renameText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .focused($focus, equals: .rename)
                        .onSubmit { state.focus = nil }  // saved by the focus change below
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.45)))
                        .padding(5)
                        .onAppear { renameText = f.name }
                        .onChange(of: focus) { old, new in
                            if old == .rename && new != .rename { commitRename(f.name); state.renamingCard = nil }
                        }
                }
            }
            .overlay(alignment: .topTrailing) {
                // Only while open: points back up to close.
                if isOpen {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(.black.opacity(0.45)))
                        .padding(5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .id(id)
            .onHover { inside in
                if inside { state.hoveredFolder = f.name; model.hovered = nil }
                else if state.hoveredFolder == f.name { state.hoveredFolder = nil }
            }
            .onTapGesture { state.open(folder: f.name) }
            .onDrop(of: [.text], delegate: PickerDrop(target: .folder(f.name), state: state, model: model))
            .contextMenu {
                Button(isOpen ? "Close" : "Open") { state.open(folder: f.name) }
                Button("Ungroup") { model.deleteFolder(f.name) }
            }
            .help("\(f.name): \(f.themes.count) theme\(f.themes.count == 1 ? "" : "s")")
    }

    /// The open folder, inline under its row: a tinted drawer with a notch pointing up at
    /// the folder, its name (click to rename) and its themes, which slide in one by one.
    private func drawer(_ name: String, column: Int, rows: [[String]]) -> some View {
        let all = state.allContents(of: name)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                TextField("Folder name", text: $renameText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .bold))
                    .focused($focus, equals: .rename)
                    .onSubmit { state.focus = nil }  // saved by the focus change below
                    .onChange(of: focus) { old, new in if old == .rename && new != .rename { commitRename(name) } }
                    .fixedSize()
                Text(state.filter == .all ? "\(all.count)" : "\(rows.joined().count) of \(all.count)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { state.closeFolder() } label: {
                    Image(systemName: "chevron.up").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close the folder (Esc)")
            }
            if rows.isEmpty {
                Text(state.filter == .all ? "This folder is empty." : "No \(state.filter.rawValue.lowercased()) themes in this folder.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { r, ids in
                HStack(spacing: 10) {
                    ForEach(Array(ids.enumerated()), id: \.element) { c, id in
                        cell(id).modifier(SlideIn(index: r * state.columnCount + c, fromColumn: column - c))
                    }
                    ForEach(0..<(state.columnCount - ids.count), id: \.self) { _ in Color.clear.frame(height: 1) }
                }
            }
        }
        .padding(10)
        .background(DrawerShape(column: column, columns: state.columnCount)
            .fill(Color.accentColor.opacity(0.09)))
        .overlay(DrawerShape(column: column, columns: state.columnCount)
            .stroke(Color.accentColor.opacity(0.22), lineWidth: 1))
        .padding(.top, 6)
        .onDrop(of: [.text], delegate: PickerDrop(target: .folder(name), state: state, model: model))
        .onAppear { renameText = name }
        .onChange(of: name) { _, n in renameText = n }
    }

    private func commitRename(_ old: String) {
        if state.renameCancelled { state.renameCancelled = false; renameText = old; return }
        let n = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != old else { renameText = old; return }
        if state.openFolder == old { state.openFolder = n }
        if state.selection == PickerState.folderPrefix + old { state.selection = PickerState.folderPrefix + n }
        model.renameFolder(old, to: n)
    }

    /// The last tile: opens the Store. Same size and shape as a ThemeCard; arrow keys reach it.
    private var getThemesCard: some View {
        let selected = state.selection == PickerState.storeCardID
        return Button { state.activate(PickerState.storeCardID) } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                Text("Get themes").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 78)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.primary.opacity(0.7) : .secondary.opacity(0.4),
                                  style: StrokeStyle(lineWidth: selected ? 2.5 : 1, dash: [4]))
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .id(PickerState.storeCardID)
        .help("Get themes: every theme utheme knows, in the Store")
        .accessibilityLabel("Get themes")
    }

    private var makeYourOwnCard: some View {
        Button { AppDelegate.shared?.showMaker() } label: {
            HStack {
                Image(systemName: "paintpalette.fill")
                Text("Make your own…")
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: banners

    private func trialBanner(_ t: Trial) -> some View {
        HStack {
            Text("Keep \(model.theme(t.themeID)?.name ?? t.themeID)? Reverting in \(t.secondsLeft)s")
                .font(.callout)
            Spacer()
            Button("Revert") { model.revertTrial() }
            Button("Keep") { model.keepTrial() }.keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.yellow.opacity(0.15))
    }

    private func messageBanner(_ m: String) -> some View {
        HStack(alignment: .top) {
            Image(systemName: "info.circle")
            Text(m).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button { model.flash(nil) } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.blue.opacity(0.10))
    }

    // MARK: footer

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                hint("hjkl", "move")
                hint("⏎", returnHint)
                hint("space", "preview")
                hint("esc", state.openFolder == nil ? "close" : "back")
                hint("?", "keys")
            }
            Spacer()
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .help("Undo theme change (u or ⌘Z)")
                .disabled(!model.canUndo || model.busy)
            Button { AppDelegate.shared?.showSettings() } label: { Image(systemName: "gearshape") }
                .help("Settings (, or ⌘,)")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .help("Quit utheme (⌘Q)")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    /// What Return does on the selection: open or close a folder, else apply.
    private var returnHint: String {
        guard let sel = state.selection, sel.hasPrefix(PickerState.folderPrefix) else { return "apply" }
        return state.openFolder == String(sel.dropFirst(PickerState.folderPrefix.count)) ? "close" : "open"
    }

    /// `?`: every key, over the picker. Any key or a click closes it.
    private var keySheet: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
                .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { state.showHelp = false } }
            VStack(alignment: .leading, spacing: 10) {
                Text("Keys").font(.headline)
                ForEach(PickerState.keyHelp, id: \.0) { section, rows in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(section.uppercased()).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(rows, id: \.0) { key, what in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(key).font(.system(size: 11, design: .monospaced)).frame(width: 150, alignment: .leading)
                                Text(what).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Text("Anywhere: ⌃⌘T opens this, ⌃⌘] / ⌃⌘[ next / previous theme.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .padding(18)
        }
    }

    private func hint(_ key: String, _ what: String) -> some View {
        HStack(spacing: 3) {
            KeyHint(key)
            Text(what).font(.caption2).foregroundStyle(.tertiary)
        }
    }

    // MARK: helpers

    private func loadBackground(_ t: Theme) {
        guard let url = t.preferredBackground else { background = nil; return }
        if let img = Thumbnails.shared.cached(url) { background = img; return }
        background = nil
        Thumbnails.shared.load(url, maxPixel: 900) { img in
            if shown?.id == t.id { background = img }
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        model.flash("Copied to the clipboard")
    }
}

/// One theme inside a folder's preview: its background, name in its own text colour,
/// and a strip of its colours.
struct FolderMemberTile: View {
    let theme: Theme
    let isCurrent: Bool

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(theme.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(p.foreground)).lineLimit(1)
                Spacer(minLength: 0)
                if isCurrent { Image(systemName: "checkmark.circle.fill").font(.system(size: 10)).foregroundStyle(Color(p.accent)) }
            }
            HStack(spacing: 0) { ForEach(Array(p.swatches.enumerated()), id: \.offset) { _, c in Color(c) } }
                .frame(height: 5)
                .clipShape(Capsule())
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(p.background)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(p.foreground).opacity(0.12)))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// A bare icon that brightens on hover.
struct IconButton: View {
    let symbol: String
    var tint: Color?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint ?? (hovering ? Color.primary : Color.secondary))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// The ring around the card under the cursor. It sits outside the card, separated by a
/// sliver of the panel, so it only has to stand out against the panel (which never
/// changes), not against the card (which can be any colour). Theme cards ring in their
/// own accent, moved in lightness until it clearly contrasts with the panel.
enum SelectionRing {
    /// The picker's panel colour in each appearance (the popover material, roughly).
    static func panel(dark: Bool) -> RGB { dark ? RGB(0x26, 0x26, 0x28) : RGB(0xEC, 0xEC, 0xEE) }

    static let neutral = Color.primary.opacity(0.7)

    static func color(for p: Palette, darkPanel: Bool) -> Color {
        let panel = panel(dark: darkPanel)
        var c = p.accent.oklch
        // A grey accent (e.g. Vantablack) still rings clearly: no chroma needed, just lightness.
        for _ in 0..<40 where RGB(oklch: c).contrast(with: panel) < 3.2 {
            c.L += darkPanel ? 0.02 : -0.02
            if c.L <= 0.05 || c.L >= 0.97 { break }
        }
        // Not glaring: cap how far from the panel it goes.
        if darkPanel { c.L = min(c.L, 0.86) } else { c.L = max(c.L, 0.38) }
        return Color(RGB(oklch: c))
    }
}

extension View {
    func selectionRing(_ on: Bool, color: Color) -> some View {
        overlay {
            if on {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(color, lineWidth: 2)
                    .padding(-4)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(.easeOut(duration: 0.12), value: on)
    }
}

/// A small key cap, for hints.
struct KeyHint: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key)
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.35)))
    }
}

/// Dropping a dragged theme on a theme (makes a folder) or a folder (adds to it).
/// Hovering highlights the target the way an iPhone icon swells before it folds.
@MainActor
struct PickerDrop: DropDelegate {
    let target: PickerTarget
    let state: PickerState
    let model: AppModel

    func dropEntered(info: DropInfo) {
        guard state.dragging != nil, target != .theme(state.dragging ?? "") else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) { state.dropTarget = target }
    }

    func dropExited(info: DropInfo) {
        if state.dropTarget == target { withAnimation(.easeOut(duration: 0.15)) { state.dropTarget = nil } }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func validateDrop(info: DropInfo) -> Bool { state.dragging != nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { state.dragging = nil; state.dropTarget = nil }
        guard let id = state.dragging, target != .theme(id) else { return false }
        if case .folder(let name) = target, model.config.folder(of: id)?.name == name { return false }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { model.drop(id, on: target) }
        return true
    }
}

/// The dimmed area around an open folder: dropping a theme there takes it out of the folder.
@MainActor
struct UnfileDrop: DropDelegate {
    let state: PickerState
    let model: AppModel

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func validateDrop(info: DropInfo) -> Bool { state.dragging != nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { state.dragging = nil; state.dropTarget = nil }
        guard let id = state.dragging else { return false }
        let leavesEmpty = state.openFolder.map { state.allContents(of: $0).count <= 1 } ?? false
        model.unfile(id)
        if leavesEmpty { state.closeFolder() }
        return true
    }
}

/// A rounded panel with a small notch on top, under column `column` (of `columns`).
struct DrawerShape: Shape {
    let column: Int
    let columns: Int

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 14, notch: CGFloat = 7
        let colWidth = (rect.width + 10) / CGFloat(columns)   // the grid's 10pt spacing
        let x = rect.minX + colWidth * (CGFloat(column) + 0.5) - 5
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: x - notch, y: rect.minY))
        p.addLine(to: CGPoint(x: x, y: rect.minY - notch))
        p.addLine(to: CGPoint(x: x + notch, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + r), radius: r)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - r, y: rect.maxY), radius: r)
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - r), radius: r)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
        p.closeSubpath()
        return p
    }
}

/// A folder's themes come out of the folder: each starts small, up and over toward the
/// folder's column, and springs into its slot a beat after the one before.
struct SlideIn: ViewModifier {
    let index: Int
    /// Columns between this card and the folder (positive: the folder is to the right).
    let fromColumn: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.4)
            .offset(x: shown ? 0 : CGFloat(fromColumn) * 60, y: shown ? 0 : -50)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.78).delay(Double(min(index, 12)) * 0.03)) { shown = true }
            }
    }
}

/// A folder in the grid: a 2×2 mosaic of the themes inside (their wallpapers, or their
/// colours), over a soft gradient of their key colours, with the name and count.
@MainActor
struct FolderCard: View {
    let name: String
    let themes: [Theme]
    /// How many match the light/dark filter.
    let matching: Int
    let filtered: Bool
    let isSelected: Bool
    let isDropTarget: Bool
    var hidesName = false
    @State private var hovering = false

    /// Backgrounds and accents of the first few themes, for the folder's own gradient.
    private var wash: [Color] {
        let ps = themes.prefix(4).map(\.palette)
        guard !ps.isEmpty else { return [Color.secondary.opacity(0.2)] }
        return ps.flatMap { [Color($0.background), Color($0.accent).opacity(0.85)] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            mosaic
            HStack(spacing: 4) {
                Text(name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(filtered ? "\(matching)/\(themes.count)" : "\(themes.count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(.black.opacity(0.28)))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .opacity(hidesName ? 0 : 1)
        }
        .padding(7)
        .frame(height: 78)
        .background {
            ZStack {
                LinearGradient(colors: wash, startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
            }
            .saturation(0.9)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
        .selectionRing(isSelected, color: SelectionRing.neutral)
        .opacity(filtered && matching == 0 ? 0.5 : 1)
        .scaleEffect(isDropTarget ? 1.1 : hovering ? 1.035 : 1)
        .shadow(color: .black.opacity(hovering || isDropTarget ? 0.3 : 0.12), radius: isDropTarget ? 14 : hovering ? 8 : 3,
                y: isDropTarget ? 6 : hovering ? 4 : 1)
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .animation(.spring(response: 0.28, dampingFraction: 0.65), value: isDropTarget)
        .onHover { hovering = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Folder \(name), \(themes.count) themes")
        .accessibilityAddTraits(.isButton)
    }

    /// Up to four mini themes; a fifth+ shows as "+n" in the last slot.
    private var mosaic: some View {
        let shown = Array(themes.prefix(themes.count > 4 ? 3 : 4))
        let extra = themes.count - shown.count
        return Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            ForEach(0..<2, id: \.self) { r in
                GridRow {
                    ForEach(0..<2, id: \.self) { c in
                        let i = r * 2 + c
                        if i < shown.count {
                            MiniTheme(theme: shown[i])
                        } else if i == 3 && extra > 0 {
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.black.opacity(0.3))
                                .overlay(Text("+\(extra)").font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white))
                        } else {
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(0.08))
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// A theme at icon size: its wallpaper (or background with an accent glow) and a strip
/// of its colours along the bottom.
@MainActor
struct MiniTheme: View {
    let theme: Theme
    @State private var thumb: NSImage?

    var body: some View {
        let p = theme.palette
        ZStack(alignment: .bottomLeading) {
            Color(p.background)
            if let thumb {
                Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill)
            } else {
                RadialGradient(colors: [Color(p.accent).opacity(0.7), .clear], center: .topTrailing, startRadius: 1, endRadius: 40)
            }
            HStack(spacing: 0) {
                ForEach(Array(p.swatches.prefix(5).enumerated()), id: \.offset) { _, c in Color(c) }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
        .onAppear {
            guard thumb == nil, let url = theme.preferredBackground else { return }
            Thumbnails.shared.load(url) { thumb = $0 }
        }
    }
}

/// One theme in the grid.
@MainActor
struct ThemeCard: View {
    let theme: Theme
    let isCurrent: Bool
    let isSelected: Bool
    let isFavorite: Bool
    let isApplying: Bool
    /// A dragged theme hovers over this one: it swells, ready to fold into a folder.
    var isDropTarget = false
    @State private var hovering = false
    @State private var thumb: NSImage?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let p = theme.palette
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                ForEach(Array(p.swatches.enumerated()), id: \.offset) { _, c in
                    Circle().fill(Color(c)).frame(width: 9, height: 9)
                }
                Spacer(minLength: 0)
                if isApplying { ProgressView().controlSize(.mini) }
                else if isCurrent { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(p.accent)) }
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text(theme.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(p.foreground))
                    .lineLimit(1)
                    .shadow(color: Color(p.background).opacity(thumb == nil ? 0 : 0.9), radius: 2)
                Spacer(minLength: 0)
                if isFavorite { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Color(p.rgb("yellow"))) }
            }
        }
        .padding(10)
        .frame(height: 78)
        .background(backdrop(p))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(p.foreground).opacity(0.14), lineWidth: 1)
        )
        .selectionRing(isSelected, color: SelectionRing.color(for: p, darkPanel: colorScheme == .dark))
        .overlay {
            if isDropTarget {
                Image(systemName: "folder.fill.badge.plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(9)
                    .background(Circle().fill(.black.opacity(0.45)))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .shadow(color: .black.opacity(hovering || isDropTarget ? 0.3 : 0.12), radius: isDropTarget ? 14 : hovering ? 8 : 3,
                y: isDropTarget ? 6 : hovering ? 4 : 1)
        .scaleEffect(isDropTarget ? 1.1 : hovering ? 1.035 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: hovering)
        .animation(.spring(response: 0.28, dampingFraction: 0.65), value: isDropTarget)
        .onHover { hovering = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear(perform: loadThumb)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(theme.name)\(isCurrent ? ", current" : "")")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func backdrop(_ p: Palette) -> some View {
        ZStack {
            Color(p.background)
            if let thumb {
                Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill).opacity(0.55)
                LinearGradient(colors: [Color(p.background).opacity(0.1), Color(p.background).opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                RadialGradient(colors: [Color(p.accent).opacity(0.55), .clear], center: .topTrailing, startRadius: 2, endRadius: 110)
                RadialGradient(colors: [Color(p.rgb("magenta")).opacity(0.25), .clear], center: .bottomLeading, startRadius: 2, endRadius: 90)
            }
        }
    }

    private func loadThumb() {
        guard thumb == nil, let url = theme.preferredBackground else { return }
        Thumbnails.shared.load(url) { thumb = $0 }
    }
}
#endif
