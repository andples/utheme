#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

@MainActor
struct SettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case integrations = "Integrations", themes = "Themes", general = "General"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .integrations: return "puzzlepiece.extension"
            case .themes: return "swatchpalette"
            case .general: return "gearshape"
            }
        }
    }

    @ObservedObject var model: AppModel
    @State var initialTab: Tab
    @State private var tab: Tab? = .integrations

    private func step(_ d: Int) {
        let all = Tab.allCases
        let i = all.firstIndex(of: tab ?? .integrations) ?? 0
        tab = all[(i + d + all.count) % all.count]
    }

    var body: some View {
        NavigationSplitView {
            List(Tab.allCases, selection: $tab) { t in
                HStack {
                    Label(t.rawValue, systemImage: t.icon)
                    Spacer()
                    Text("⌘\((Tab.allCases.firstIndex(of: t) ?? 0) + 1)").font(.caption).foregroundStyle(.tertiary)
                }
                .tag(t)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            Group {
                switch tab ?? .integrations {
                case .integrations: IntegrationsPane(model: model)
                case .themes: ThemesPane(model: model)
                case .general: GeneralPane(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // ⌘1–⌘4 switch tabs; ⌘[ / ⌘] step through them; esc closes the window.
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
        // The picker's + card, while this window is already open.
        .onChange(of: model.settingsTabRequest) { _, new in
            guard let new else { return }
            tab = new
            model.settingsTabRequest = nil
        }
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
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Integrations").font(.title2.bold())
                    Text("Nothing is changed until you turn an integration on, and you'll see the exact edit first.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Show not installed", isOn: $showUninstalled).toggleStyle(.checkbox).font(.caption)
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 10)

            if !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Finish by hand", systemImage: "hand.raised").font(.headline)
                    ForEach(conflicts, id: \.self) { c in
                        Text(c).font(.callout.monospaced()).textSelection(.enabled)
                    }
                    Button("Dismiss") { conflicts = [] }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(.orange.opacity(0.12)))
                .padding(.horizontal, 20)
            }

            List {
                ForEach(grouped) { g in
                    Section(g.category.title) {
                        ForEach(g.items) { s in row(s) }
                    }
                }
            }
            .listStyle(.inset)
        }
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

// MARK: - Themes

@MainActor
struct ThemesPane: View {
    @ObservedObject var model: AppModel
    @State private var importURL = ""

    var body: some View {
        Form {
            Section("Theme folders") {
                Text("Every folder here holds themes in Omarchy's format (one folder per theme, each with colors.toml). Point one at ~/.config/omarchy/themes or your dotfiles to share themes between machines.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Your themes") {
                    Button(model.engine.paths.tildify(model.userThemesDir)) { NSWorkspace.shared.open(model.userThemesDir) }
                        .buttonStyle(.link)
                }
                ForEach(model.config.themeDirs, id: \.self) { d in
                    HStack {
                        Text(d).font(.callout.monospaced())
                        Spacer()
                        Button(role: .destructive) { model.updateConfig { $0.themeDirs.removeAll { $0 == d } } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Button("Add Folder…") { addFolder() }
            }
            Section("Import") {
                Text("Share codes (ut1-…), base16/base24 .yaml, iTerm2 .itermcolors, Ghostty theme files, Omarchy theme folders or git URLs. Files that could run code are left out. More themes are in the Store.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("https://github.com/someone/omarchy-sunset-theme", text: $importURL)
                    Button("Import") { model.importTheme(importURL); importURL = "" }.disabled(importURL.isEmpty)
                }
                Button("Import File or Folder…") { importFile() }
            }
            Section("Library") {
                LabeledContent("Themes", value: "\(model.themes.count)")
                LabeledContent("Favourites", value: model.favorites.map(\.name).joined(separator: ", ").ifEmpty("none"))
                Button("Make Your Own…") { AppDelegate.shared?.showMaker() }
            }
            if let m = model.message { Text(m).font(.caption) }
        }
        .formStyle(.grouped)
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
    @State private var doctor: [DoctorItem] = []
    @State private var runningDoctor = false
    @State private var cliResult: String?
    @State private var confirmUninstall = false
    @State private var launchAtLogin = false

    private var darkThemes: [Theme] { model.themes.filter { !$0.isLight } }
    private var lightThemes: [Theme] { model.themes.filter(\.isLight) }

    var body: some View {
        Form {
            Section("Auto mode") {
                Toggle("Follow macOS light / dark", isOn: Binding(get: { model.config.auto },
                                                                   set: { v in model.updateConfig { $0.auto = v } }))
                Text("utheme switches between your dark and light theme when macOS changes appearance, and stops setting the appearance itself.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Dark theme", selection: Binding(get: { model.config.darkTheme ?? "" },
                                                        set: { v in model.updateConfig { $0.darkTheme = v.isEmpty ? nil : v } })) {
                    Text("Automatic (partner of current)").tag("")
                    ForEach(darkThemes) { Text($0.name).tag($0.id) }
                }
                Picker("Light theme", selection: Binding(get: { model.config.lightTheme ?? "" },
                                                         set: { v in model.updateConfig { $0.lightTheme = v.isEmpty ? nil : v } })) {
                    Text("Automatic (partner of current)").tag("")
                    ForEach(lightThemes) { Text($0.name).tag($0.id) }
                }
                .disabled(!model.config.auto)
            }
            Section("Picker") {
                Picker("Preview language", selection: $previewLanguage) {
                    ForEach(PreviewLanguage.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Text("The code the picker's preview shows. Shift-L in the picker switches it too.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Theme from your wallpaper") {
                Toggle("Follow my wallpaper", isOn: Binding(get: { model.config.followWallpaper },
                                                            set: { v in model.updateConfig { $0.followWallpaper = v } }))
                Text(model.config.auto
                     ? "When you change the desktop picture, utheme makes a theme from its colours and switches to it, light or dark to match macOS. Picking another theme keeps it until the picture changes again."
                     : "When you change the desktop picture, utheme makes a theme from its colours and switches to it: light for a bright picture, dark otherwise. Picking another theme keeps it until the picture changes again.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Make It Now from the Current Wallpaper") { model.themeFromWallpaperNow() }
            }
            Section("Wallpaper") {
                Toggle("Use the theme's background", isOn: Binding(get: { model.config.wallpaper },
                                                                    set: { v in model.updateConfig { $0.wallpaper = v } }))
                Toggle("Generate a gradient for themes without one", isOn: Binding(get: { model.config.generatedWallpaper },
                                                                                    set: { v in model.updateConfig { $0.generatedWallpaper = v } }))
                    .disabled(!model.config.wallpaper)
                Text("The wallpaper integration must be on (Integrations → macOS). Only the current Space on each display changes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Keyboard") {
                HStack {
                    TextField(Config.defaultHotkey, text: $hotkey)
                        .onSubmit(saveHotkey)
                        .frame(width: 180)
                    Text(HotKey.display(hotkey)).font(.title3).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save", action: saveHotkey).disabled(hotkey == model.config.hotkey)
                }
                Text("Opens the picker from anywhere. The same keys with ] and [ switch to the next / previous theme (favourites first). Leave empty to turn off.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("App") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, v in
                        if v != (AppDelegate.shared?.launchesAtLogin ?? false) { AppDelegate.shared?.setLaunchAtLogin(v) }
                    }
                HStack {
                    Button("Install `utheme` Command") { cliResult = AppDelegate.shared?.installCLI() }
                    if let r = cliResult { Text(r).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                Button("Show Welcome Screen") { AppDelegate.shared?.showOnboarding() }
            }
            Section("Health") {
                HStack {
                    Button(runningDoctor ? "Checking…" : "Run Checks") {
                        runningDoctor = true
                        model.doctor { items in doctor = items; runningDoctor = false }
                    }
                    .disabled(runningDoctor)
                    if doctor.contains(where: \.fixable) {
                        Button("Fix Problems") {
                            runningDoctor = true
                            model.fix { model.doctor { items in doctor = items; runningDoctor = false } }
                        }
                    }
                }
                ForEach(Array(doctor.enumerated()), id: \.offset) { _, item in
                    Label("\(item.adapter.map { "\($0): " } ?? "")\(item.message)",
                          systemImage: item.severity == .ok ? "checkmark.circle" : item.severity == .warning ? "exclamationmark.triangle" : "xmark.octagon")
                        .foregroundStyle(item.severity == .ok ? Color.green : item.severity == .warning ? Color.orange : Color.red)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
            Section("Safety") {
                Text("Before changing any file of yours, utheme saves a copy. It only ever adds one marked block or changes one setting, checks the result, and puts the original back if anything looks wrong. Turning an integration off keeps anything you changed yourself.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Backups Folder") {
                    try? FileManager.default.createDirectory(at: model.backupsDir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(model.backupsDir)
                }
            }
            Section("Remove") {
                Button("Undo All Integrations and Remove utheme's Files…", role: .destructive) { confirmUninstall = true }
                Text("Removes every hook, restores every setting utheme changed, and deletes generated files. Your own themes stay.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            hotkey = model.config.hotkey
            launchAtLogin = AppDelegate.shared?.launchesAtLogin ?? false
        }
        .confirmationDialog("Undo all integrations?", isPresented: $confirmUninstall) {
            Button("Undo Everything", role: .destructive) { model.uninstall {} }
        } message: {
            Text("Your config files go back to how they were before utheme.")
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
#endif
