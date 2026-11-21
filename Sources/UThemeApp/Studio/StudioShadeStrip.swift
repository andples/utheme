#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The Inspector's gamut edge (oklch.com): the most chroma sRGB shows at the current
/// lightness and hue, and a button that snaps to it.
@MainActor
struct GamutEdgeRow: View {
    @ObservedObject var studio: StudioModel
    @Binding var lch: OKLCH
    let key: String

    var body: some View {
        let edge = OKLCH.maxChroma(L: lch.L, h: lch.h)
        HStack(spacing: 8) {
            Spacer().frame(width: 62)
            Text(String(format: "sRGB max %.3f", edge)).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
            Spacer()
            Button("Max chroma") {
                lch.C = edge
                studio.setColor(key, RGB(oklch: lch), name: "Max Chroma \(key)")
            }
            .controlSize(.mini)
            .disabled(abs(edge - lch.C) < 0.002)
            .help("As colourful as sRGB allows at this lightness and hue")
        }
    }
}

/// The shade strip (Coolors): nine lightness steps and five chroma steps of the selected
/// key; click one to pick it (one undo step).
@MainActor
struct StudioShadeStrip: View {
    @ObservedObject var studio: StudioModel
    let key: String

    var body: some View {
        if let c = studio.color(key) {
            let s = PaletteAnalysis.shades(of: c)
            VStack(alignment: .leading, spacing: 4) {
                Text("SHADES").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                strip(s.lightness, current: c, label: "Lightness")
                strip(s.chroma, current: c, label: "Chroma")
            }
        }
    }

    private func strip(_ colors: [RGB], current: RGB, label: String) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, rgb in
                Button { studio.setColor(key, rgb, name: "Shade \(key)") } label: {
                    Rectangle().fill(Color(rgb))
                        .frame(maxWidth: .infinity).frame(height: 18)
                        .overlay(Rectangle().strokeBorder(.primary.opacity(rgb == current ? 0.9 : 0), lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .help("\(label): \(rgb.hex)")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// Clashes that involve the selected key, beside the Inspector's warnings.
@MainActor
struct StudioClashNotes: View {
    @ObservedObject var studio: StudioModel
    let key: String

    var body: some View {
        let mine = studio.clashes.filter { $0.keys.contains(key) }
        if !mine.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("LOOK-ALIKES").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(mine) { ClashRow(studio: studio, clash: $0) }
            }
        }
    }
}
#endif
