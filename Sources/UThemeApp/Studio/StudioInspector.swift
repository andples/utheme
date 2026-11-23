#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The selected key: hex field, OKLCH sliders, system colour picker, contrast, warnings
/// with their one-click lightness fix, derived / lock, what else it changes, and which
/// integrations read it.
@MainActor
struct StudioInspector: View {
    @ObservedObject var studio: StudioModel
    @State private var hex = ""
    @State private var lch = OKLCH(L: 0.5, C: 0, h: 0)
    @State private var dragging = false
    @FocusState private var hexFocused: Bool

    private var key: String { studio.selectedKey }

    var body: some View {
        let _ = studio.revision
        let current = studio.color(key)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(current)
                valueSection(current)
                StudioShadeStrip(studio: studio, key: key)
                contrastSection
                warningsSection
                StudioClashNotes(studio: studio, key: key)
                optionsSection
                dependentsSection
                usedBySection
                RoleMapSection(key: key)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { sync() }
        .onChange(of: key) { _, _ in sync() }
        .onChange(of: current) { _, _ in if !dragging { sync() } }
    }

    /// Fields follow the draft (undo, fixes, regenerate), except while you're editing them.
    private func sync() {
        let c = studio.color(key)
        if !hexFocused { hex = studio.draft[key] ?? c?.hex ?? "" }
        if let c, c != RGB(oklch: lch) { lch = c.oklch }
    }

    // MARK: sections

    private func header(_ c: RGB?) -> some View {
        HStack(spacing: 12) {
            Swatch(color: c, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(key).font(.system(size: 15, weight: .semibold, design: .monospaced))
                Text(statusLine).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var isANSI: Bool { ThemeDraft.ansiKeys.contains(key) }

    private var statusLine: String {
        if isANSI {
            return studio.draft.isOverridden(key) ? "overridden · its own line in colors.toml" : "derived from the named colours"
        }
        if studio.isAuto(key) {
            return studio.draft.isLocked(key) ? "auto, but locked · not recomputed" : "auto · computed from the core colours"
        }
        return studio.draft.isDerived(key) ? "derived · no line in colors.toml" : "set in colors.toml"
    }

    private func valueSection(_ c: RGB?) -> some View {
        section("Colour") {
            HStack {
                TextField("#rrggbb", text: $hex)
                    .font(.system(size: 13, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .focused($hexFocused)
                    .onSubmit(commitHex)
                    .onChange(of: hexFocused) { _, f in if !f { commitHex() } }
                ColorPicker("", selection: Binding(
                    get: { c.map(Color.init) ?? .clear },
                    set: { new in if let rgb = NSColor(new).rgb, rgb != c { studio.setColor(key, rgb) } }
                ), supportsOpacity: false)
                .labelsHidden()
                .help("System colour picker")
            }
            slider("Lightness", value: $lch.L, range: 0...1, format: "%.2f")
            slider("Chroma", value: $lch.C, range: 0...0.37, format: "%.3f")
            GamutEdgeRow(studio: studio, lch: $lch, key: key)
            slider("Hue", value: $lch.h, range: 0...360, format: "%.0f°")
            if let c, RGB(oklch: lch).oklch.C + 0.002 < lch.C {
                Text("Outside sRGB: \(c.hex) is the closest colour").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private func commitHex() {
        let t = hex.trimmingCharacters(in: .whitespaces)
        let norm = t.hasPrefix("#") ? t : "#" + t
        if let rgb = RGB(hex: norm) {
            if rgb != studio.color(key) || studio.draft.isDerived(key) { studio.setColor(key, rgb) }
            hex = rgb.hex
        } else {
            hex = studio.draft[key] ?? studio.color(key)?.hex ?? ""
            if !t.isEmpty { NSSound.beep() }
        }
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, format: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).frame(width: 62, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue }, set: { v in
                value.wrappedValue = v
                studio.setColor(key, RGB(oklch: lch))
            }), in: range) { editing in
                dragging = editing
                if editing { studio.beginGesture() } else { studio.endGesture("Adjust \(key)"); sync() }
            }
            .controlSize(.small)
            Text(String(format: format, value.wrappedValue)).font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
        }
    }

    @ViewBuilder private var contrastSection: some View {
        let rows = StudioRoles.contrast(for: key, in: studio.palette)
        if !rows.isEmpty {
            section("Contrast") {
                ForEach(rows, id: \.against) { r in
                    HStack(spacing: 6) {
                        Swatch(color: studio.color(r.against), size: 14)
                        Text("on \(r.against)").font(.caption)
                        Spacer()
                        Text(String(format: "%.1f:1", r.ratio)).font(.caption.monospacedDigit().weight(.semibold))
                        if let t = r.target {
                            Image(systemName: r.passes ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(r.passes ? .green : .yellow)
                                .help(String(format: "Wants %.1f:1", t))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var warningsSection: some View {
        let mine = StudioRoles.issues(for: key, in: studio.issues)
        let others = studio.issues.filter { !$0.keys.contains(key) }
        if !mine.isEmpty || !others.isEmpty {
            section("Warnings") {
                ForEach(mine) { issue in
                    VStack(alignment: .leading, spacing: 5) {
                        Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.primary)
                            .symbolRenderingMode(.multicolor)
                            .fixedSize(horizontal: false, vertical: true)
                        if let fix = issue.fix {
                            Button(fix.summary) { studio.apply(fix) }
                                .controlSize(.small)
                                .help("Moves only OKLCH lightness")
                        }
                    }
                }
                if !others.isEmpty {
                    Text("Other colours: " + others.flatMap(\.keys).filter { $0 != "mode" }.joined(separator: ", "))
                        .font(.caption2).foregroundStyle(.secondary)
                    HStack {
                        ForEach(others.prefix(4)) { i in
                            Button(i.keys.first ?? "") { studio.select(i.keys.first ?? key) }
                                .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }

    private var optionsSection: some View {
        section("Options") {
            if isANSI {
                // Owner's answer Q2: color0–15 are written only when changed.
                if studio.draft.isOverridden(key) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Overridden").font(.callout)
                            Text("Omarchy would derive \(studio.draft.derivedValue(of: key) ?? "?")").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Reset to Derived") { studio.resetToDerived(key) }
                            .help("Remove the \(key) line from colors.toml")
                    }
                } else {
                    Text("Derived from the named colours. Change it here to override it; it's written to colors.toml only if it differs.")
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                if AutoKeys.autoable.contains(key) { autoRow }
                Toggle(isOn: Binding(get: { studio.draft.isDerived(key) }, set: { studio.setDerived(key, $0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Derived").font(.callout)
                        Text("Leave it out of colors.toml and let Omarchy's rules fill it").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .disabled(studio.draft.isDerived(key) && (studio.palette.values[key] ?? "").isEmpty)
            }
            Toggle(isOn: Binding(get: { studio.draft.isLocked(key) }, set: { _ in studio.toggleLock(key) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Locked").font(.callout)
                    Text("Regenerate keeps it as it is").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    /// Simple mode: an auto key follows the core colours; editing it makes it manual.
    private var autoRow: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(studio.isAuto(key) ? "Auto" : "Set by hand").font(.callout)
                    if studio.isAuto(key) { AutoBadge() }
                }
                Text(studio.isAuto(key) ? "Computed from the core colours. Change it to set it by hand."
                     : "Make it auto to compute it from the core colours again")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !studio.isAuto(key) {
                Button("Make Auto") { studio.makeAuto(key) }
                    .disabled(studio.draft.isLocked(key))
                    .help(studio.draft.isLocked(key) ? "Unlock it first" : "Compute \(key) from the core colours")
            }
        }
    }

    @ViewBuilder private var dependentsSection: some View {
        // Only the keys the Studio lists (plus cursor), not legacy aliases like `bg` / `purple`.
        let shown = Set(StudioRoles.keys + ["cursor", "selection_background"])
        let deps = studio.draft.dependents(of: key).filter(shown.contains).sorted { a, b in
            (StudioRoles.keys.firstIndex(of: a) ?? 99, a) < (StudioRoles.keys.firstIndex(of: b) ?? 99, b)
        }
        if !deps.isEmpty {
            section("Also changes") {
                FlowText(items: deps) { if StudioRoles.keys.contains($0) { studio.select($0) } }
                Text("Derived keys that follow this one").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private var usedBySection: some View {
        section("Used by") {
            if studio.usedBy.isEmpty {
                Text("No integration reads it directly").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(studio.usedBy) { u in
                Button { studio.showFiles(u.adapter) } label: {
                    HStack(spacing: 6) {
                        Circle().fill(u.enabled ? Color.green : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
                        Text(u.name).font(.caption.weight(u.enabled ? .semibold : .regular))
                        Spacer()
                        Text(u.keys.joined(separator: ", ")).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(u.enabled ? "On" : "Off") · reads \(u.keys.joined(separator: ", ")) in \(u.templates.joined(separator: ", ")). Click to see its files.")
            }
        }
    }

    private func section<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

/// Small key buttons that wrap.
struct FlowText: View {
    let items: [String]
    let tap: (String) -> Void
    var body: some View {
        FlowLayout(spacing: 4) {
            ForEach(items, id: \.self) { k in
                Button(k) { tap(k) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, design: .monospaced))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            }
        }
    }
}

/// A left-to-right layout that wraps to new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 280
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
#endif
