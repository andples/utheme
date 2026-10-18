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

/// The popover: search, preview, a grid of theme cards, and status.
@MainActor
struct PickerView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var filter: ModeFilter = .all
    @State private var selection: String?
    @FocusState private var searchFocused: Bool
    @State private var background: NSImage?

    private let columnCount = 3
    /// The selection id of the last tile, the + card that opens the Store.
    private static let storeCardID = "+get-themes"
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 10), count: columnCount) }

    /// Installed themes only (docs/STORE.md); the rest are in the Store.
    private var filtered: [Theme] {
        ThemeSearch.filter(model.installedThemes, query: query, mode: filter)
    }

    /// What the preview shows: the hovered card, else the keyboard selection, else the current theme.
    private var shown: Theme? {
        model.hovered ?? model.theme(selection) ?? model.currentTheme ?? model.themes.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let t = shown {
                PreviewPane(palette: t.palette, name: t.name, background: background)
                    .frame(height: 128)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .onAppear { loadBackground(t) }
                    .onChange(of: t.id) { _, _ in loadBackground(t) }
            }
            if let trial = model.trial { trialBanner(trial) }
            if let msg = model.message { messageBanner(msg) }
            Divider()
            grid
            Divider()
            footer
        }
        .frame(width: 452, height: 640)
        .onAppear {
            selection = model.currentID
            searchFocused = true
        }
        .onKeyPress(.downArrow) { move(columnCount) }
        .onKeyPress(.upArrow) { move(-columnCount) }
        .onKeyPress(.rightArrow) { query.isEmpty ? move(1) : .ignored }
        .onKeyPress(.leftArrow) { query.isEmpty ? move(-1) : .ignored }
        .onExitCommand { AppDelegate.shared?.closePopover() }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search themes", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit { applySelection() }
                    .onChange(of: query) { _, _ in selection = filtered.first?.id }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))

            Picker("", selection: $filter) {
                ForEach(ModeFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)
        }
        .padding(12)
    }

    // MARK: grid

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if query.isEmpty && filter == .all && !model.favorites.isEmpty {
                        sectionTitle("Favourites")
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(model.favorites) { t in card(t, idPrefix: "fav-") }
                        }
                    }
                    sectionTitle(query.isEmpty ? "Your themes" : "\(filtered.count) found")
                    if filtered.isEmpty {
                        Text("No theme matches “\(query)”.").foregroundStyle(.secondary).padding(.vertical, 20)
                            .frame(maxWidth: .infinity)
                    }
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(filtered) { t in card(t, idPrefix: "") }
                        getThemesCard
                    }
                    makeYourOwnCard
                }
                .padding(12)
            }
            .onChange(of: selection) { _, new in
                guard let new else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).tracking(0.6)
    }

    private func card(_ t: Theme, idPrefix: String) -> some View {
        ThemeCard(theme: t,
                  isCurrent: t.id == model.currentID,
                  isSelected: idPrefix.isEmpty && t.id == selection,
                  isFavorite: model.config.favorites.contains(t.id),
                  isApplying: model.applyingID == t.id)
            .id(idPrefix + t.id)
            .onHover { inside in
                if inside { model.hovered = t } else if model.hovered?.id == t.id { model.hovered = nil }
            }
            .onTapGesture {
                selection = t.id
                if NSEvent.modifierFlags.contains(.option) { model.tryTheme(t) } else { model.apply(t) }
            }
            .contextMenu { cardMenu(t) }
            .help(t.isLight ? "\(t.name) · light" : "\(t.name) · dark")
    }

    @ViewBuilder private func cardMenu(_ t: Theme) -> some View {
        Button("Apply") { model.apply(t) }
        Button("Try for 10 Seconds") { model.tryTheme(t) }
        Divider()
        Button(model.config.favorites.contains(t.id) ? "Remove from Favourites" : "Add to Favourites") { model.toggleFavorite(t) }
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

    /// The last tile: opens the Store. Same size and shape as a ThemeCard; arrow keys reach it.
    private var getThemesCard: some View {
        let selected = selection == Self.storeCardID
        return Button { openStore() } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                Text("Get themes").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 78)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : .secondary.opacity(0.4),
                                  style: StrokeStyle(lineWidth: selected ? 2.5 : 1, dash: [4]))
            )
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .id(Self.storeCardID)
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
            statusDots
            Spacer()
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .help("Undo theme change (⌘Z)")
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!model.canUndo || model.busy)
            Button { AppDelegate.shared?.showSettings() } label: { Image(systemName: "gearshape") }
                .help("Settings (⌘,)")
                .keyboardShortcut(",", modifiers: .command)
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .help("Quit utheme")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private var statusDots: some View {
        let enabled = model.enabledStatuses
        return Button { AppDelegate.shared?.showSettings(tab: .integrations) } label: {
            HStack(spacing: 6) {
                if enabled.isEmpty {
                    Text("No integrations on. Set up…").font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 3) {
                        ForEach(enabled) { s in
                            Circle().fill(color(for: s)).frame(width: 7, height: 7).help("\(s.info.name): \(label(for: s))")
                        }
                    }
                    Text(summary(enabled)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func result(_ s: AdapterStatus) -> AdapterResult? { model.results.first { $0.id == s.id } ?? s.lastResult }

    private func color(for s: AdapterStatus) -> Color {
        guard s.installed else { return .gray.opacity(0.5) }
        switch result(s)?.status {
        case .ok?: return .green
        case .warning?: return .orange
        case .failed?: return .red
        case .manual?: return .teal
        case .skipped?, nil: return .gray
        }
    }

    private func label(for s: AdapterStatus) -> String {
        guard s.installed else { return "not installed" }
        guard let r = result(s) else { return "not applied yet" }
        return r.message ?? r.status.rawValue
    }

    private func summary(_ enabled: [AdapterStatus]) -> String {
        let bad = enabled.filter { [.failed, .warning].contains(result($0)?.status) }.count
        return bad == 0 ? "\(enabled.count) themed" : "\(enabled.count) themed · \(bad) need attention"
    }

    // MARK: actions

    private func move(_ delta: Int) -> KeyPress.Result {
        // The + card is the last tile, after the installed themes.
        let list = filtered.map(\.id) + [Self.storeCardID]
        let idx = list.firstIndex { $0 == selection } ?? -1
        let next = max(0, min(list.count - 1, idx < 0 ? 0 : idx + delta))
        selection = list[next]
        model.hovered = nil
        return .handled
    }

    private func openStore() {
        AppDelegate.shared?.showSettings(tab: .store)
    }

    private func applySelection() {
        if selection == Self.storeCardID { openStore(); return }
        guard let t = model.theme(selection) ?? filtered.first else { return }
        if NSEvent.modifierFlags.contains(.option) { model.tryTheme(t) } else { model.apply(t) }
    }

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

/// One theme in the grid.
@MainActor
struct ThemeCard: View {
    let theme: Theme
    let isCurrent: Bool
    let isSelected: Bool
    let isFavorite: Bool
    let isApplying: Bool
    @State private var hovering = false
    @State private var thumb: NSImage?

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
                .strokeBorder(isSelected ? Color.accentColor : Color(p.foreground).opacity(0.14),
                              lineWidth: isSelected ? 2.5 : 1)
        )
        .shadow(color: .black.opacity(hovering ? 0.28 : 0.12), radius: hovering ? 8 : 3, y: hovering ? 4 : 1)
        .scaleEffect(hovering ? 1.035 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: hovering)
        .onHover { hovering = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 12))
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
