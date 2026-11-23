#if os(macOS)
import SwiftUI
import UThemeKit

/// Every colour key by role (StudioRoles.groups): swatch, key, value, and badges for
/// auto (Simple mode), derived (no line in colors.toml), locked, and readability warnings.
/// The resolved ANSI 16 are a 2×8 grid.
///
/// Simple (the default, remembered) shows the eleven core keys, any non-core key set by
/// hand, and a line for the rest (auto); All shows every key (docs/STUDIO.md "Simple mode").
@MainActor
struct StudioRolesList: View {
    @ObservedObject var studio: StudioModel
    @AppStorage("studioRolesSimple") private var simple = true

    var body: some View {
        let _ = studio.revision
        let issues = studio.issues
        let warned = Set(issues.flatMap(\.keys))
        VStack(spacing: 0) {
            Picker("", selection: $simple) {
                Text("Simple").tag(true)
                Text("All").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10).padding(.vertical, 6)
            .help("Simple: the core colours and anything you set by hand; the rest is computed. All: every key.")
            ScrollViewReader { proxy in
                List(selection: Binding(get: { studio.selectedKey }, set: { if let k = $0 { studio.select(k) } })) {
                    if simple { simpleSections(warned) } else { allSections(warned) }
                }
                .listStyle(.sidebar)
                .onChange(of: studio.selectedKey) { _, k in withAnimation { proxy.scrollTo(k) } }
            }
        }
    }

    // MARK: Simple

    @ViewBuilder private func simpleSections(_ warned: Set<String>) -> some View {
        let manual = studio.draft.manualNonCore
        let autoCount = studio.draft.autoKeys.count
        let selected = studio.selectedKey
        let hiddenSelected = !AutoKeys.core.contains(selected) && !manual.contains(selected)
            && !ThemeDraft.ansiKeys.contains(selected)
        Section("Core") {
            ForEach(AutoKeys.core, id: \.self) { key in row(key, warned: warned.contains(key)).tag(key) }
        }
        if !manual.isEmpty {
            Section("Set by hand") {
                ForEach(manual, id: \.self) { key in row(key, warned: warned.contains(key)).tag(key) }
                makeRestAutoRow(manual)
            }
        }
        if hiddenSelected {
            Section("Selected") { row(selected, warned: warned.contains(selected)).tag(selected) }
        }
        Section {
            HStack(spacing: 4) {
                Text("\(autoCount) more set automatically").foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Button("Show") { simple = false }.buttonStyle(.link)
            }
            .font(.caption)
            .selectionDisabled()
        }
        if !studio.draft.overriddenANSI.isEmpty || ThemeDraft.ansiKeys.contains(selected) {
            Section("ANSI 16") { ansiGrid(warned).selectionDisabled() }
        }
    }

    /// "Make the rest auto": every non-core, unlocked key computed again (one undo step).
    @ViewBuilder private func makeRestAutoRow(_ manual: [String]) -> some View {
        let unlocked = manual.filter { !studio.draft.isLocked($0) }
        if !unlocked.isEmpty {
            HStack {
                Spacer(minLength: 0)
                Button("Make the Rest Auto") { studio.makeRestAuto() }
                    .buttonStyle(.link).font(.caption)
                    .help("Compute \(unlocked.count) key\(unlocked.count == 1 ? "" : "s") from the core colours; locked keys stay")
            }
            .selectionDisabled()
        }
    }

    // MARK: All

    @ViewBuilder private func allSections(_ warned: Set<String>) -> some View {
                ForEach(StudioRoles.groups) { group in
                    Section(group.name) {
                        if group.name == "ANSI 16" {
                            ansiGrid(warned)
                                .selectionDisabled()
                        } else {
                            ForEach(group.keys, id: \.self) { key in
                                row(key, warned: warned.contains(key)).tag(key)
                            }
                            if group.name == "Bright" { makeRestAutoRow(studio.draft.manualNonCore) }
                        }
                    }
                }
    }

    private func row(_ key: String, warned: Bool) -> some View {
        let raw = studio.draft[key]
        let shown = raw ?? studio.palette.values[key] ?? ""
        return HStack(spacing: 8) {
            Swatch(color: studio.color(key), size: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(key).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                Text(shown).font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(raw == nil ? .tertiary : .secondary)
            }
            Spacer(minLength: 0)
            if warned {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).font(.caption)
                    .help("Has a readability warning")
            }
            if studio.isAuto(key) {
                AutoBadge()
            } else if raw == nil {
                Text("derived").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Capsule().strokeBorder(.secondary.opacity(0.5)))
                    .help("No line in colors.toml: filled in the Omarchy way")
            }
            if studio.draft.isLocked(key) {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).help("Locked: Regenerate keeps it")
            }
        }
        .id(key)
        .contentShape(Rectangle())
        .onHover { inside in hover(key, inside) }
    }

    /// The canvas veils everything this key doesn't paint while the pointer is on it.
    private func hover(_ key: String, _ inside: Bool) {
        if inside { studio.hoveredKey = key } else if studio.hoveredKey == key { studio.hoveredKey = nil }
    }

    private func ansiGrid(_ warned: Set<String>) -> some View {
        VStack(spacing: 4) {
            ForEach([0, 8], id: \.self) { base in
                HStack(spacing: 4) {
                    ForEach(0..<8, id: \.self) { i in
                        let key = "color\(base + i)"
                        let selected = studio.selectedKey == key
                        Button { studio.select(key) } label: {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(studio.color(key).map(Color.init) ?? .clear)
                                .frame(height: 22)
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(selected ? Color.accentColor : .primary.opacity(0.15), lineWidth: selected ? 2 : 1))
                                .overlay(alignment: .topTrailing) {
                                    if studio.draft[key] != nil {
                                        Circle().fill(.white).frame(width: 4, height: 4).padding(3)
                                            .shadow(radius: 1)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .help("\(key): \(studio.palette.values[key] ?? "")" + (studio.draft.isOverridden(key) ? " (overridden; derived would be \(studio.draft.derivedValue(of: key) ?? "?"))" : " (derived)"))
                        .id(key)
                        .onHover { inside in hover(key, inside) }
                        .contextMenu {
                            Button("Reset \(key) to Derived") { studio.resetToDerived(key) }
                                .disabled(!studio.draft.isOverridden(key))
                        }
                    }
                }
            }
            let overridden = studio.draft.overriddenANSI
            if overridden.isEmpty {
                Text("Derived from the named colours. Change one to override it; a dot marks an override.")
                    .font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Overridden: " + overridden.map { $0.replacingOccurrences(of: "color", with: "") }.joined(separator: ", "))
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Reset All") { studio.resetAllANSI() }
                        .buttonStyle(.link).font(.caption2)
                        .help("Remove every color0–15 line from colors.toml, back to the derived colours")
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Simple mode's "auto" mark: the key is computed from the core colours.
struct AutoBadge: View {
    var body: some View {
        Text("auto").font(.system(size: 9, weight: .medium)).foregroundStyle(Color.accentColor)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Capsule().strokeBorder(Color.accentColor.opacity(0.6)))
            .help("Auto: computed from the core colours (written to colors.toml)")
    }
}

/// A colour swatch with a hairline border (and a slash for "no colour").
struct Swatch: View {
    let color: RGB?
    var size: CGFloat = 18
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25)
            .fill(color.map(Color.init) ?? .clear)
            .frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: size * 0.25).strokeBorder(.primary.opacity(0.2)))
            .overlay { if color == nil { Image(systemName: "slash.circle").font(.system(size: size * 0.6)).foregroundStyle(.secondary) } }
    }
}
#endif
