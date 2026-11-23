#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

// Studio tricks: contrast targets and the light/dark twin (docs/STUDIO.md). The maths is
// `ContrastFit` in the core; every change goes through `StudioModel.edit`.

extension StudioModel {
    var contrastRows: [ContrastFit.Row] { ContrastFit.rows(draft, contrastTargets) }

    /// Moves one key's lightness to its target (one undo step).
    func fitContrast(_ key: String) {
        let t = contrastTargets
        edit("Fit \(key) Contrast", manual: [key, ContrastFit.editKey(for: key, in: draft)]) { $0 = ContrastFit.fitted($0, key: key, t) }
    }

    /// Every unlocked key with a target, as one undo step.
    func fitAllContrast() {
        let t = contrastTargets
        edit("Fit All Contrast") { $0 = ContrastFit.fittedAll($0, t) }
    }

    func setContrastMetric(_ m: ContrastMetric) {
        contrastTargets = contrastTargets.switched(to: m)
    }

    /// "Make the other mode": opens the opposite-mode twin as a new draft. This draft is
    /// left as it is (autosaved if it has unsaved changes, like any switch of drafts).
    func makeTwin() {
        let twin = ContrastFit.twin(of: draft, targets: contrastTargets)
        AppDelegate.shared?.showStudio(.draft(twin))
        app.flash("Made “\(twin.name)”: a new draft; “\(draft.name)” is unchanged")
    }
}

/// The toolbar button and its popover.
@MainActor
struct StudioContrastButton: View {
    @ObservedObject var studio: StudioModel
    @State private var show = false

    var body: some View {
        Button { show = true } label: { Label("Contrast", systemImage: "circle.lefthalf.filled") }
            .help("Contrast targets per key, Fit / Fit All, and make the light or dark twin")
            .popover(isPresented: $show, arrowEdge: .bottom) { StudioContrastPanel(studio: studio) }
    }
}

@MainActor
struct StudioContrastPanel: View {
    @ObservedObject var studio: StudioModel

    var body: some View {
        let _ = studio.revision
        let t = studio.contrastTargets
        let rows = studio.contrastRows
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Contrast targets").font(.headline)
                Spacer()
                Picker("", selection: Binding(get: { t.metric }, set: { studio.setContrastMetric($0) })) {
                    ForEach(ContrastMetric.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 190)
            }
            Text("Fit moves only OKLCH lightness (hue and chroma stay) until the key is at its target against the background; selection is measured with the foreground on it. Targets last for this session; they aren't saved in the theme.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(rows) { row in rowView(row, t) }
                }
            }
            .frame(height: 330)
            HStack {
                Button("Reset Targets") { studio.contrastTargets = ContrastTargets(metric: t.metric) }
                Spacer()
                Button("Fit All") { studio.fitAllContrast() }
                    .disabled(rows.allSatisfy { $0.locked || $0.onTarget(t.metric) })
                    .help("Every unlocked key with a target, as one undo step")
            }
            Divider()
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Make the \(studio.isLight ? "dark" : "light") twin").font(.callout.weight(.medium))
                    Text("A new draft: neutrals mirrored, hues kept, colours re-solved to these targets against the new background.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(studio.isLight ? "Make Dark" : "Make Light") { studio.makeTwin() }
            }
        }
        .controlSize(.small)
        .padding(14)
        .frame(width: 400)
    }

    private func rowView(_ row: ContrastFit.Row, _ t: ContrastTargets) -> some View {
        HStack(spacing: 8) {
            Swatch(color: studio.color(row.key), size: 16)
            Button(row.key) { studio.select(row.editKey) }
                .buttonStyle(.plain)
                .font(.caption.monospaced())
                .frame(width: 78, alignment: .leading)
                .help(row.editKey == row.key ? "vs \(row.against)" : "Writes \(row.editKey); vs \(row.against)")
            Text(t.metric.format(row.current))
                .font(.caption.monospacedDigit())
                .foregroundStyle(row.passes() ? Color.primary : Color.red)
                .frame(width: 58, alignment: .trailing)
            Image(systemName: "arrow.right").font(.system(size: 8)).foregroundStyle(.tertiary)
            TextField("–", value: Binding(get: { t[row.key] }, set: { studio.contrastTargets[row.key] = $0 }),
                      format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 52)
                .help("Target (empty: none)")
            Spacer()
            if row.locked {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).help("Locked: Fit leaves it")
            } else if row.target != nil && !row.onTarget(t.metric) {
                Button("Fit") { studio.fitContrast(row.key) }
            } else if row.target != nil {
                Image(systemName: "checkmark").foregroundStyle(.green)
            }
        }
        .frame(height: 22)
    }
}
#endif
