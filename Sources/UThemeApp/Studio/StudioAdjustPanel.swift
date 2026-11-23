#if os(macOS)
import SwiftUI
import UThemeKit

/// "Adjust" (docs/STUDIO.md "Studio tricks: Adjust"): whole-palette knobs over the
/// unlocked keys. Each drag previews live from the values at its start and lands as one
/// undo step on release (`StudioModel.beginGesture` / `endGesture`). The relative knobs
/// (hue, chroma, ...) spring back to zero after each drag, so the next one starts fresh.
@MainActor
struct StudioAdjustPanel: View {
    @ObservedObject var studio: StudioModel

    @State private var scope: PaletteAdjust.Scope = .all
    @State private var knobs = PaletteAdjust.Knobs()
    @State private var harmonize = 0.0
    @State private var tint = 0.0
    @State private var brightMode: PaletteAdjust.BrightMode = .lighter
    @State private var brightAmount = 0.5
    @State private var commentL = 0.5
    /// The draft at the start of the drag in progress.
    @State private var base: ThemeDraft?

    var body: some View {
        let _ = studio.revision
        VStack(alignment: .leading, spacing: 12) {
            Text("Adjust the whole palette").font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Picker("", selection: $scope) {
                    ForEach(PaletteAdjust.Scope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                knob("Hue", \.hue, -180...180, 0, "%+.0f°")
                knob("Chroma", \.chroma, 0...2, 1, "×%.2f")
                knob("Lightness", \.lightness, -0.25...0.25, 0, "%+.2f")
                knob("Warm/cool", \.temperature, -1...1, 0, "%+.2f")
                knob("Contrast", \.contrast, -0.5...0.5, 0, "%+.2f")
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Toward the accent").font(.subheadline.weight(.medium))
                row("Harmonize", value: $harmonize, range: 0...1, format: "%.2f", resets: 0, name: "Harmonize") {
                    PaletteAdjust.harmonize($0, amount: harmonize)
                }
                .help("Turns the hues of color1–6 and 9–14 toward the accent, at most 15° (red stays red)")
                row("Tint neutrals", value: $tint, range: 0...1, format: "%.2f", resets: 0, name: "Tint Neutrals") {
                    PaletteAdjust.tintNeutrals($0, amount: tint)
                }
                .help("Blends a little of the accent into background, foreground, color0/8 and selection")
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Brights from normals").font(.subheadline.weight(.medium))
                HStack {
                    Picker("", selection: $brightMode) {
                        ForEach(PaletteAdjust.BrightMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    Spacer()
                    Button("Apply") {
                        studio.edit("Brights from Normals", manual: Self.brights) { PaletteAdjust.brightsFromNormals($0, mode: brightMode, amount: brightAmount).assign(to: &$0) }
                    }
                    .help("Sets color9–15 from color1–7")
                }
                if brightMode != .same {
                    row("Amount", value: $brightAmount, range: 0...1, format: "%.2f", resets: nil, name: "Brights from Normals") {
                        PaletteAdjust.brightsFromNormals($0, mode: brightMode, amount: brightAmount)
                    }
                }
                let c = PaletteAdjust.commentContrast(studio.palette)
                row("color8", value: $commentL, range: 0...1, format: "L %.2f", resets: nil, name: "Change color8") {
                    PaletteAdjust.setComment($0, lightness: commentL)
                }
                .help("Comments and autosuggestions: lightness, keeping the background's tint")
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(studio.palette.rgb("color8")))
                        .frame(width: 14, height: 14)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary.opacity(0.4)))
                    Text(String(format: "%.1f:1 against background", c)).font(.caption.monospacedDigit())
                    Text(c < 3 ? "· hard to read" : c > 7 ? "· loud for a comment" : "")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            let locked = studio.draft.locked.count
            Text(locked == 0 ? "Every colour can change; lock one in the Inspector to keep it."
                 : "\(locked) locked colour\(locked == 1 ? "" : "s") stay\(locked == 1 ? "s" : "") as they are.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 340)
        .onAppear { commentL = studio.palette.rgb("color8").oklch.L }
        .onChange(of: studio.revision) { _, _ in
            if base == nil { commentL = studio.palette.rgb("color8").oklch.L }
        }
    }

    /// A global knob: previews `PaletteAdjust.adjust` from the drag's start, then resets.
    private func knob(_ label: String, _ path: WritableKeyPath<PaletteAdjust.Knobs, Double>,
                      _ range: ClosedRange<Double>, _ zero: Double, _ format: String) -> some View {
        row(label, value: Binding(get: { knobs[keyPath: path] }, set: { knobs[keyPath: path] = $0 }),
            range: range, format: format, resets: zero, name: "Adjust \(label)") {
            PaletteAdjust.adjust($0, knobs, scope: scope)
        }
    }

    /// A slider that re-runs `make` on the draft from the drag's start at every step.
    /// `resets`: the value it springs back to on release (nil: it stays).
    private func row(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, format: String,
                     resets: Double?, name: String, make: @escaping (ThemeDraft) -> ThemeDraft) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).frame(width: 78, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue }, set: { v in
                value.wrappedValue = v
                if base == nil { start() }
                guard let b = base else { return }
                studio.edit(name, manual: targets(name)) { make(b).assign(to: &$0) }
            }), in: range) { editing in
                if editing { start() } else { finish(name) { if let r = resets { value.wrappedValue = r } } }
            }
            .controlSize(.small)
            Text(String(format: format, value.wrappedValue))
                .font(.caption.monospacedDigit()).frame(width: 52, alignment: .trailing)
        }
    }

    /// Simple mode: the bright keys become manual when the person aims a tool at them
    /// (Brights from normals, or a knob with the Brights scope). Bulk tools leave auto keys
    /// auto; `StudioModel.edit` recomputes them.
    static let brights = ["red", "yellow", "green", "cyan", "blue", "magenta"].map { "bright_\($0)" }
    private func targets(_ name: String) -> [String] {
        name == "Brights from Normals" || (name.hasPrefix("Adjust ") && scope == .bright) ? Self.brights : []
    }

    private func start() {
        guard base == nil else { return }
        base = studio.draft
        studio.beginGesture()
    }

    private func finish(_ name: String, reset: () -> Void) {
        base = nil
        studio.endGesture(name)
        reset()
    }
}

private extension ThemeDraft {
    /// Replaces `d` with this draft (for `StudioModel.edit`'s inout closure).
    func assign(to d: inout ThemeDraft) { d = self }
}
#endif
