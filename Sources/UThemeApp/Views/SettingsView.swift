#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The Settings window: a sidebar of pages like System Settings, each a grouped form that
/// scrolls on its own. ⌘1–⌘5 switch pages, ⌘[ ⌘] step, esc closes.
@MainActor
struct SettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case integrations = "Integrations", appearance = "Appearance", themes = "Themes",
             general = "General", maintenance = "Maintenance"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .integrations: return "puzzlepiece.extension"
            case .appearance: return "circle.lefthalf.filled"
            case .themes: return "swatchpalette"
            case .general: return "gearshape"
            case .maintenance: return "stethoscope"
            }
        }
        var subtitle: String {
            switch self {
            case .integrations: return "The apps utheme themes. Nothing changes until you turn one on, and you see the exact edit first."
            case .appearance: return "Light and dark, wallpapers, and themes made from your desktop picture."
            case .themes: return "Where your themes live, importing, and your library."
            case .general: return "The picker's shortcut and preview, and the app itself."
            case .maintenance: return "Checks, backups, and undoing everything utheme did."
            }
        }
    }

    /// The smallest the window gets; every page scrolls below this.
    static let minSize = NSSize(width: 640, height: 420)

    @ObservedObject var model: AppModel
    @State var initialTab: Tab
    @State private var tab: Tab = .integrations

    private func step(_ d: Int) {
        let all = Tab.allCases
        let i = all.firstIndex(of: tab) ?? 0
        tab = all[(i + d + all.count) % all.count]
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding<Tab?>(get: { tab }, set: { if let t = $0 { tab = t } })) {
                ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in
                    HStack {
                        Label(t.rawValue, systemImage: t.icon)
                        Spacer(minLength: 4)
                        Text("⌘\(i + 1)").font(.caption).foregroundStyle(.tertiary)
                    }
                    .tag(t)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 190)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tab.rawValue).font(.title2.bold())
                    Text(tab.subtitle).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 4)
                Group {
                    switch tab {
                    case .integrations: IntegrationsPane(model: model)
                    case .appearance: AppearancePane(model: model)
                    case .themes: ThemesPane(model: model)
                    case .general: GeneralPane(model: model)
                    case .maintenance: MaintenancePane(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .scrollContentBackground(.hidden)
                if let m = model.message {
                    Divider()
                    Text(m).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.vertical, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
        // ⌘1–⌘5 switch pages; ⌘[ / ⌘] step through them; esc closes the window.
        .background {
            ForEach(Array(Tab.allCases.enumerated()), id: \.offset) { i, t in
                Button("") { tab = t }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
            Button("") { step(-1) }.keyboardShortcut("[", modifiers: .command)
            Button("") { step(1) }.keyboardShortcut("]", modifiers: .command)
        }
        .onExitCommand { NSApp.keyWindow?.performClose(nil) }
        .onAppear {
            tab = initialTab
            model.settingsTabRequest = nil
            model.reload()
        }
        // A request to show a page while this window is already open.
        .onChange(of: model.settingsTabRequest) { _, new in
            guard let new else { return }
            tab = new
            model.settingsTabRequest = nil
        }
    }

    /// The Settings window. Sized by the window, not by the content (a hosting controller
    /// that follows the content's ideal size makes a window as tall as the whole form, so
    /// nothing scrolls); resizable down to `minSize`, and it remembers its frame.
    static func makeWindow(model: AppModel, tab: Tab) -> NSWindow {
        let host = NSHostingController(rootView: SettingsView(model: model, initialTab: tab).followsAppLook())
        host.sizingOptions = [.minSize]
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.contentViewController = host
        w.title = "utheme Settings"
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.contentMinSize = minSize
        w.setContentSize(NSSize(width: 820, height: 620))
        w.setFrameAutosaveName("utheme.settings")
        if !w.setFrameUsingName("utheme.settings") { w.center() }
        return w
    }
}

/// Help under a setting, the same everywhere.
struct SettingHelp: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Integrations

@MainActor
struct IntegrationsPane: View {
    @ObservedObject var model: AppModel
    @State private var pending: EnablePreview?
    @State private var conflicts: [String] = []
    @State private var expanded: Set<String> = []
    @State private var showUninstalled = false

    struct CategoryGroup: Identifiable {
        var category: AdapterCategory
        var items: [AdapterStatus]
        var id: String { category.rawValue }
    }

    private var grouped: [CategoryGroup] {
        let visible = model.statuses.filter { showUninstalled || $0.installed || $0.enabled }
        return AdapterCategory.allCases.compactMap { cat in
            let items = visible.filter { $0.info.category == cat }
            return items.isEmpty ? nil : CategoryGroup(category: cat, items: items)
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Show apps that aren't installed", isOn: $showUninstalled)
            } footer: {
                SettingHelp("\(model.statuses.filter(\.enabled).count) on, \(model.statuses.filter(\.installed).count) found on this Mac. The ⓘ button shows where each one is and what it changes.")
            }
            if !conflicts.isEmpty {
                Section {
                    ForEach(conflicts, id: \.self) { c in
                        Text(c).font(.callout.monospaced()).textSelection(.enabled)
                    }
                    Button("Dismiss") { conflicts = [] }
                } header: {
                    Label("Finish by hand", systemImage: "hand.raised").foregroundStyle(.orange)
                }
            }
            ForEach(grouped) { g in
                Section(g.category.title) {
                    ForEach(g.items) { s in row(s) }
                }
            }
            if grouped.isEmpty {
                Text(model.statuses.isEmpty ? "Loading…" : "No integrations found. Turn on “Show apps that aren't installed” to see them all.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(item: Binding(get: { pending.map { IdentifiedPreview(preview: $0) } },
                             set: { if $0 == nil { pending = nil } })) { p in
            ConsentSheet(preview: p.preview) {
                let id = p.preview.adapter.id
                pending = nil
                model.setEnabled(id, true) { c in conflicts += c }
            } cancel: { pending = nil }
        }
    }

    private func row(_ s: AdapterStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(dot(s)).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(s.info.name).font(.body.weight(.medium))
                        badge(s.info.tier.rawValue, .secondary)
                        if s.info.experimental { badge("experimental", .purple) }
                        if s.info.optional { badge("optional", .gray) }
                        if !s.installed { badge("not installed", .gray) }
                    }
                    Text(s.info.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if s.enabled, let r = result(s), let m = r.message {
                        Text(m).font(.caption).foregroundStyle(r.status == .failed ? Color.red : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Button { toggleExpanded(s.id) } label: {
                    Image(systemName: expanded.contains(s.id) ? "chevron.up" : "info.circle")
                }
                .buttonStyle(.borderless)
                Toggle("", isOn: Binding(get: { s.enabled }, set: { on in toggle(s, on) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!s.installed && !s.enabled)
            }
            if expanded.contains(s.id) { details(s) }
        }
        .padding(.vertical, 4)
    }

    private func details(_ s: AdapterStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if case .installed(let where_) = s.detection {
                Text("Found: \(where_)").font(.caption.monospaced())
            }
            ForEach(s.hooks, id: \.file) { h in
                Label("\(h.file)\(h.present ? "" : " (hook missing)")", systemImage: h.present ? "link" : "exclamationmark.triangle")
                    .font(.caption.monospaced())
            }
            if let r = result(s) {
                ForEach(r.notes, id: \.self) { n in Text(n).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            if let m = s.info.manualSteps {
                Text(m).font(.caption).textSelection(.enabled)
            }
            if s.info.styles.count > 1 { styles(s) }
        }
        .padding(.leading, 18)
    }

    /// Colour styles (DESIGN §12): e.g. palette colours that recolour the scrollback, or exact ones.
    private func styles(_ s: AdapterStatus) -> some View {
        let chosen = model.config.style(for: s.info) ?? ""
        return VStack(alignment: .leading, spacing: 2) {
            Picker("Colours", selection: Binding(get: { chosen }, set: { model.setStyle(s.id, $0) })) {
                ForEach(s.info.styles, id: \.id) { st in Text(st.id.capitalized).tag(st.id) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            if let st = s.info.styles.first(where: { $0.id == chosen }) {
                Text(st.summary).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 9, weight: .semibold)).padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.15))).foregroundStyle(color)
    }

    private func result(_ s: AdapterStatus) -> AdapterResult? { model.results.first { $0.id == s.id } ?? s.lastResult }

    private func dot(_ s: AdapterStatus) -> Color {
        guard s.enabled else { return .gray.opacity(0.35) }
        switch result(s)?.status {
        case .ok?: return .green
        case .warning?: return .orange
        case .failed?: return .red
        case .manual?: return .teal
        default: return .gray
        }
    }

    private func toggleExpanded(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    private func toggle(_ s: AdapterStatus, _ on: Bool) {
        if on {
            model.previewEnable(s.id) { r in
                switch r {
                case .success(let p):
                    // Nothing to consent to (no edits to your files): just enable.
                    if p.edits.isEmpty && p.conflicts.isEmpty && p.changes.allSatisfy({ !$0.hasPrefix("set ") && !$0.hasPrefix("defaults") }) {
                        model.setEnabled(s.id, true) { c in conflicts += c }
                    } else {
                        pending = p
                    }
                case .failure(let e): model.flash("\(e)")
                }
            }
        } else {
            model.setEnabled(s.id, false)
        }
    }
}

struct IdentifiedPreview: Identifiable {
    var preview: EnablePreview
    var id: String { preview.adapter.id }
}

/// Shows exactly what enabling an integration will change, before it happens.
@MainActor
struct ConsentSheet: View {
    let preview: EnablePreview
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Turn on \(preview.adapter.name)?").font(.title2.bold())
            Text(preview.adapter.summary).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(preview.edits, id: \.file) { e in
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Adds to \(e.file)", systemImage: "doc.badge.plus").font(.headline)
                            Text(e.diff).font(.caption.monospaced()).textSelection(.enabled)
                                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                        }
                    }
                    if !preview.changes.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("On every theme switch", systemImage: "arrow.triangle.2.circlepath").font(.headline)
                            ForEach(preview.changes, id: \.self) { c in Text("• \(c)").font(.caption.monospaced()).textSelection(.enabled) }
                        }
                    }
                    ForEach(preview.conflicts, id: \.self) { c in
                        Label(c, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    }
                    if let m = preview.manual {
                        Label(m, systemImage: "hand.point.right").font(.callout).textSelection(.enabled)
                    }
                    Text("Turning it off later removes these edits and restores the original values.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Copy Lines") {
                    let text = preview.edits.map(\.diff).joined(separator: "\n")
                        .split(separator: "\n").filter { $0.hasPrefix("+ ") }.map { String($0.dropFirst(2)) }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .help("Copy the lines to add them yourself instead")
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Turn On", action: confirm).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 440)
    }
}
// MARK: - Appearance

@MainActor
struct AppearancePane: View {
    @ObservedObject var model: AppModel

    private var darkThemes: [Theme] { model.themes.filter { !$0.isLight } }
    private var lightThemes: [Theme] { model.themes.filter(\.isLight) }

    var body: some View {
        Form {
            Section {
                Toggle("Follow macOS light / dark", isOn: Binding(get: { model.config.auto },
                                                                   set: { v in model.updateConfig { $0.auto = v } }))
                Picker("Dark theme", selection: Binding(get: { model.config.darkTheme ?? "" },
                                                        set: { v in model.updateConfig { $0.darkTheme = v.isEmpty ? nil : v } })) {
                    Text("Automatic (partner of current)").tag("")
                    ForEach(themeChoices(darkThemes, chosen: model.config.darkTheme)) { Text($0.name).tag($0.id) }
                }
                .disabled(!model.config.auto)
                Picker("Light theme", selection: Binding(get: { model.config.lightTheme ?? "" },
                                                         set: { v in model.updateConfig { $0.lightTheme = v.isEmpty ? nil : v } })) {
                    Text("Automatic (partner of current)").tag("")
                    ForEach(themeChoices(lightThemes, chosen: model.config.lightTheme)) { Text($0.name).tag($0.id) }
                }
                .disabled(!model.config.auto)
            } header: {
                Text("Auto mode")
            } footer: {
                SettingHelp("utheme switches between your dark and light theme when macOS changes appearance, and stops setting the appearance itself.")
            }
            Section {
                Toggle("Follow my wallpaper", isOn: Binding(get: { model.config.followWallpaper },
                                                            set: { v in model.updateConfig { $0.followWallpaper = v } }))
                LabeledContent("Make one now") {
                    Button("From the Current Wallpaper") { model.themeFromWallpaperNow() }
                }
            } header: {
                Text("Theme from your wallpaper")
            } footer: {
                SettingHelp(model.config.auto
                     ? "When you change the desktop picture, utheme makes a theme from its colours and switches to it, light or dark to match macOS. Picking another theme keeps it until the picture changes again."
                     : "When you change the desktop picture, utheme makes a theme from its colours and switches to it: light for a bright picture, dark otherwise. Picking another theme keeps it until the picture changes again.")
            }
            Section {
                Toggle("Use the theme's background", isOn: Binding(get: { model.config.wallpaper },
                                                                    set: { v in model.updateConfig { $0.wallpaper = v } }))
                Toggle("Generate a gradient for themes without one", isOn: Binding(get: { model.config.generatedWallpaper },
                                                                                    set: { v in model.updateConfig { $0.generatedWallpaper = v } }))
                    .disabled(!model.config.wallpaper)
                if let t = model.currentTheme {
                    LabeledContent("\(t.name)'s wallpapers") {
                        WallpaperStripView(model: model, theme: t)
                    }
                }
            } header: {
                Text("Wallpaper")
            } footer: {
                SettingHelp("The wallpaper integration must be on (Integrations → macOS). Only the current Space on each display changes. Any theme can have more pictures: click + or drop pictures on the row (they're linked into ~/.config/utheme/wallpapers, never moved), click one to use it, right-click to remove it. The picker shows the same row for every theme; \(HotKey.display(model.config.hotkey(for: .nextWallpaper)).ifEmpty("the Next wallpaper hotkey")) cycles them (Settings → General).")
            }
            TransitionSettingsSection(model: model)
        }
        .formStyle(.grouped)
    }

    /// Installed themes of that mode, plus the chosen one if it isn't installed (so the
    /// picker can still show it).
    private func themeChoices(_ list: [Theme], chosen: String?) -> [Theme] {
        guard let chosen, !list.contains(where: { $0.id == chosen }), let t = model.theme(chosen) else { return list }
        return list + [t]
    }
}

// MARK: - Themes

@MainActor
struct ThemesPane: View {
    @ObservedObject var model: AppModel
    @State private var importURL = ""

    var body: some View {
        Form {
            Section {
                LabeledContent("Installed") {
                    Text("\(model.installedThemes.count) of \(model.themes.count)")
                }
                LabeledContent("Favourites") {
                    Text(model.favorites.map(\.name).joined(separator: ", ").ifEmpty("none"))
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("More themes") {
                    Button("Open the Theme Store…") { AppDelegate.shared?.showStore() }
                }
                LabeledContent("Your own") {
                    HStack {
                        Button("Make Your Own…") { AppDelegate.shared?.showMaker() }
                        Button("Theme Studio…") { AppDelegate.shared?.showStudio(.blank) }
                    }
                }
            } header: {
                Text("Library")
            } footer: {
                SettingHelp("The picker shows installed themes and your own. Install and remove them in the Store (⇧⌘I).")
            }
            Section {
                LabeledContent("Your themes") {
                    Button(model.engine.paths.tildify(model.userThemesDir)) { NSWorkspace.shared.open(model.userThemesDir) }
                        .buttonStyle(.link)
                }
                ForEach(model.config.themeDirs, id: \.self) { d in
                    HStack {
                        Text(d).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(role: .destructive) { model.updateConfig { $0.themeDirs.removeAll { $0 == d } } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Stop reading themes from this folder (nothing is deleted)")
                    }
                }
                Button("Add Folder…") { addFolder() }
            } header: {
                Text("Theme folders")
            } footer: {
                SettingHelp("Each folder holds themes in Omarchy's format (one folder per theme, each with colors.toml). Point one at ~/.config/omarchy/themes or your dotfiles to share themes between machines.")
            }
            Section {
                HStack {
                    TextField("Import", text: $importURL, prompt: Text("ut1-… or https://github.com/someone/omarchy-sunset-theme"))
                        .labelsHidden()
                        .onSubmit(runImport)
                    Button("Import", action: runImport).disabled(importURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Button("Import File or Folder…") { importFile() }
            } header: {
                Text("Import")
            } footer: {
                SettingHelp("Share codes (ut1-…), base16/base24 .yaml, iTerm2 .itermcolors, Ghostty theme files, Omarchy theme folders or git URLs. Files that could run code are left out. To see a share code before importing it, use Import Code in the Store.")
            }
        }
        .formStyle(.grouped)
    }

    private func runImport() {
        let s = importURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        model.importTheme(s)
        importURL = ""
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            let path = model.engine.paths.tildify(url)
            model.updateConfig { c in if !c.themeDirs.contains(path) { c.themeDirs.append(path) } }
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url { model.importTheme(url.path) }
    }
}

extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}

// MARK: - General

@MainActor
struct GeneralPane: View {
    @AppStorage(PreviewLanguage.defaultsKey) private var previewLanguage = PreviewLanguage.swift.rawValue
    @ObservedObject var model: AppModel
    @State private var hotkey = ""
    @State private var cliResult: String?
    @State private var launchAtLogin = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Open the picker") {
                    HStack(spacing: 8) {
                        TextField("Shortcut", text: $hotkey, prompt: Text(Config.defaultHotkey))
                            .labelsHidden()
                            .onSubmit(saveHotkey)
                            .frame(width: 150)
                        Text(HotKey.display(hotkey)).foregroundStyle(.secondary).frame(minWidth: 50, alignment: .leading)
                        Button("Save", action: saveHotkey).disabled(hotkey == model.config.hotkey)
                    }
                }
                ForEach(HotkeyAction.allCases) { action in
                    HotkeyRow(model: model, action: action)
                }
            } header: {
                Text("Keyboard")
            } footer: {
                SettingHelp("The picker's keys open it from anywhere (e.g. ctrl+cmd+t); the same keys with ] and [ switch to the next / previous theme, favourites first. Next wallpaper cycles the current theme's wallpapers; Next theme + wallpaper steps to the next theme (favourites if two or more, else installed) with its chosen wallpaper. Leave a field empty to turn it off.")
            }
            ArcSettingsSection(model: model)
            Section {
                Picker("Preview language", selection: $previewLanguage) {
                    ForEach(PreviewLanguage.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
            } header: {
                Text("Picker")
            } footer: {
                SettingHelp("The code the picker's previews show. Shift-L in the picker switches it too.")
            }
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, v in
                        if v != (AppDelegate.shared?.launchesAtLogin ?? false) { AppDelegate.shared?.setLaunchAtLogin(v) }
                    }
                LabeledContent("Command line") {
                    Button("Install `utheme` Command") { cliResult = AppDelegate.shared?.installCLI() }
                }
                if let r = cliResult { SettingHelp(r).textSelection(.enabled) }
                LabeledContent("First steps") {
                    Button("Show Welcome Screen") { AppDelegate.shared?.showOnboarding() }
                }
            } header: {
                Text("App")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            hotkey = model.config.hotkey
            launchAtLogin = AppDelegate.shared?.launchesAtLogin ?? false
        }
    }

    private func saveHotkey() {
        let spec = hotkey.trimmingCharacters(in: .whitespaces)
        if !spec.isEmpty && HotKey.parse(spec) == nil {
            model.flash("“\(spec)” isn't a shortcut I understand. Try ctrl+cmd+t.")
            return
        }
        model.updateConfig { $0.hotkey = spec }
    }
}

/// One named hotkey (`HotkeyAction`): a spec field, its symbols, and Save. Empty turns it off.
@MainActor
struct HotkeyRow: View {
    @ObservedObject var model: AppModel
    let action: HotkeyAction
    @State private var spec = ""

    var body: some View {
        LabeledContent(action.title) {
            HStack(spacing: 8) {
                TextField("Shortcut", text: $spec, prompt: Text("off"))
                    .labelsHidden()
                    .onSubmit(save)
                    .frame(width: 150)
                Text(HotKey.display(spec)).foregroundStyle(.secondary).frame(minWidth: 50, alignment: .leading)
                Button("Save", action: save).disabled(spec == model.config.hotkey(for: action))
            }
        }
        .onAppear { spec = model.config.hotkey(for: action) }
    }

    private func save() {
        let s = spec.trimmingCharacters(in: .whitespaces)
        if !s.isEmpty && HotKey.parse(s) == nil {
            model.flash("“\(s)” isn't a shortcut I understand. Try \(action.defaultSpec).")
            return
        }
        let key = action.rawValue
        model.updateConfig { $0.hotkeys[key] = s }
    }
}

// MARK: - Maintenance

@MainActor
struct MaintenancePane: View {
    @ObservedObject var model: AppModel
    @State private var doctor: [DoctorItem] = []
    @State private var runningDoctor = false
    @State private var ranDoctor = false
    @State private var confirmUninstall = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Button(runningDoctor ? "Checking…" : "Run Checks") {
                        runningDoctor = true
                        model.doctor { items in doctor = items; runningDoctor = false; ranDoctor = true }
                    }
                    .disabled(runningDoctor)
                    if doctor.contains(where: \.fixable) {
                        Button("Fix Problems") {
                            runningDoctor = true
                            model.fix { model.doctor { items in doctor = items; runningDoctor = false } }
                        }
                    }
                    if runningDoctor { ProgressView().controlSize(.small) }
                }
                ForEach(Array(doctor.enumerated()), id: \.offset) { _, item in
                    Label("\(item.adapter.map { "\($0): " } ?? "")\(item.message)",
                          systemImage: item.severity == .ok ? "checkmark.circle" : item.severity == .warning ? "exclamationmark.triangle" : "xmark.octagon")
                        .foregroundStyle(item.severity == .ok ? Color.green : item.severity == .warning ? Color.orange : Color.red)
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if ranDoctor && doctor.isEmpty {
                    Label("Everything looks fine.", systemImage: "checkmark.circle").foregroundStyle(.green)
                }
            } header: {
                Text("Health")
            } footer: {
                SettingHelp("Checks every integration's hooks and files, like `utheme doctor`. Fix Problems repairs what it can.")
            }
            Section {
                LabeledContent("Backups") {
                    Button("Open Backups Folder") {
                        try? FileManager.default.createDirectory(at: model.backupsDir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(model.backupsDir)
                    }
                }
            } header: {
                Text("Safety")
            } footer: {
                SettingHelp("Before changing any file of yours, utheme saves a copy. It only ever adds one marked block or changes one setting, checks the result, and puts the original back if anything looks wrong. Turning an integration off keeps anything you changed yourself.")
            }
            Section {
                Button("Undo All Integrations and Remove utheme's Files…", role: .destructive) { confirmUninstall = true }
            } header: {
                Text("Remove")
            } footer: {
                SettingHelp("Removes every hook, restores every setting utheme changed, and deletes generated files. Your own themes stay.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Undo all integrations?", isPresented: $confirmUninstall) {
            Button("Undo Everything", role: .destructive) { model.uninstall {} }
        } message: {
            Text("Your config files go back to how they were before utheme.")
        }
    }
}
#endif
