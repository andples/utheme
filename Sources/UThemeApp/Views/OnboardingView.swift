#if os(macOS)
import SwiftUI
import UThemeKit

/// First run: what utheme found, what it will change, and a starting theme.
@MainActor
struct OnboardingView: View {
    @ObservedObject var model: AppModel
    let close: () -> Void

    enum Step { case found, review, theme, done }
    @State private var step: Step = .found
    @State private var selected: Set<String> = []
    @State private var previews: [EnablePreview] = []
    @State private var start: String?
    @State private var conflicts: [String] = []
    @State private var working = false

    private var installed: [AdapterStatus] { model.statuses.filter(\.installed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case .found: found
            case .review: review
            case .theme: themePick
            case .done: done
            }
        }
        .padding(28)
        .frame(width: 640, height: 600, alignment: .topLeading)
        .onAppear {
            model.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { preselect() }
        }
        .onChange(of: model.statuses.count) { _, _ in preselect() }
    }

    private func preselect() {
        guard selected.isEmpty else { return }
        selected = Set(installed.filter { !$0.info.experimental && !$0.info.optional && $0.info.tier != .manual }.map(\.id))
    }

    private var found: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One theme, everywhere.").font(.largeTitle.bold())
            Text("utheme found \(installed.count) things it can theme on this Mac. Pick the ones you want; you'll see every change before anything happens.")
                .foregroundStyle(.secondary)
            List {
                ForEach(installed) { s in
                    Toggle(isOn: Binding(get: { selected.contains(s.id) },
                                         set: { if $0 { selected.insert(s.id) } else { selected.remove(s.id) } })) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text(s.info.name)
                                if s.info.experimental { Text("experimental").font(.caption2).foregroundStyle(.purple) }
                                if s.info.optional { Text("optional").font(.caption2).foregroundStyle(.secondary) }
                                if s.info.tier == .manual { Text("needs a manual step").font(.caption2).foregroundStyle(.teal) }
                            }
                            Text(s.info.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .listStyle(.inset)
            HStack {
                Button("Skip") { close() }
                Spacer()
                Button("Review Changes") { loadPreviews() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || working)
            }
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Here's what changes").font(.title.bold())
            Text("Each edit is one marked block (or one setting) that utheme can remove again exactly.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(previews, id: \.adapter.id) { p in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.adapter.name).font(.headline)
                            ForEach(p.edits, id: \.file) { e in
                                Text("\(e.file)\n\(e.diff)").font(.caption.monospaced()).textSelection(.enabled)
                                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                            }
                            ForEach(p.changes.filter { $0.hasPrefix("set ") || $0.hasPrefix("defaults") }, id: \.self) { c in
                                Text("• \(c)").font(.caption.monospaced())
                            }
                            if p.edits.isEmpty && p.changes.isEmpty {
                                Text("Only writes files in utheme's own folder.").font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(p.conflicts, id: \.self) { c in Text(c).font(.caption).foregroundStyle(.orange) }
                        }
                    }
                }
            }
            HStack {
                Button("Back") { step = .found }
                Spacer()
                Button("Looks Good") { step = .theme }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private var themePick: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pick a starting theme").font(.title.bold())
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(model.installedThemes) { t in
                        ThemeCard(theme: t, isCurrent: false, isSelected: start == t.id, isFavorite: false, isApplying: false)
                            .onTapGesture { start = t.id }
                    }
                }
                .padding(4)
            }
            HStack {
                Button("Back") { step = .review }
                Spacer()
                Button(working ? "Applying…" : "Turn On & Apply") { finish() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(working)
            }
        }
        .onAppear {
            if start == nil {
                let dark = AppModel.systemIsDark
                start = (model.themes.first { $0.id == (dark ? "tokyo-night" : "catppuccin-latte") } ?? model.themes.first)?.id
            }
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("You're set.").font(.largeTitle.bold())
            Text("Click the dots in the menu bar (or press \(HotKey.display(model.config.hotkey))) to switch themes. ⌥-click a theme to try it for ten seconds.")
                .foregroundStyle(.secondary)
            if !conflicts.isEmpty {
                Text("A few need a manual step:").font(.headline)
                ScrollView {
                    ForEach(conflicts, id: \.self) { c in Text(c).font(.caption.monospaced()).textSelection(.enabled) }
                }
            }
            let manual = model.statuses.filter { selected.contains($0.id) && $0.info.manualSteps != nil }
            if !manual.isEmpty {
                Text("One-time steps:").font(.headline)
                ForEach(manual) { s in
                    Text("\(s.info.name): \(s.info.manualSteps ?? "")").font(.caption).textSelection(.enabled)
                }
            }
            Spacer()
            HStack {
                Spacer()
                Button("Done") { close() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func loadPreviews() {
        working = true
        previews = []
        let ids = installed.map(\.id).filter { selected.contains($0) }
        var remaining = ids.count
        var collected: [EnablePreview] = []
        for id in ids {
            model.previewEnable(id) { r in
                if case .success(let p) = r { collected.append(p) }
                remaining -= 1
                if remaining == 0 {
                    previews = ids.compactMap { id in collected.first { $0.adapter.id == id } }
                    working = false
                    step = .review
                }
            }
        }
    }

    private func finish() {
        working = true
        let ids = installed.map(\.id).filter { selected.contains($0) }
        model.enableAll(ids, thenApply: model.theme(start)) { c in
            conflicts = c
            working = false
            step = .done
        }
    }
}
#endif
