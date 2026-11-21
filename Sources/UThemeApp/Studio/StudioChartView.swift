#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The Chart view (Huetone / uicolors): the six ANSI hues as columns, normal and bright as
/// rows of swatches, and an L, C and H line chart per row. Drag a point up or down to move
/// that key's lightness, chroma or hue (live, one undo step per drag). "Even out" makes a
/// row equally light (Shift: equally colourful). Clashing pairs are listed below with a
/// one-click "Nudge apart".
@MainActor
struct StudioChartView: View {
    @ObservedObject var studio: StudioModel

    static let column: CGFloat = 64

    var body: some View {
        let _ = studio.revision
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                CentrePicker(studio: studio)
                Text("Drag a point to change it · Even out ⇧ for chroma").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 7)
            Divider()
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(PaletteAnalysis.Row.allCases) { row in rowView(row) }
                    clashList
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func rowView(_ row: PaletteAnalysis.Row) -> some View {
        let p = studio.palette
        let spread = PaletteAnalysis.spread(row, in: p)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(row.title.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                Text(String(format: "spread %.0f", spread))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(spread > 15 ? .orange : .secondary)
                    .help("Highest minus lowest OKLCH lightness × 100. Under ~10 reads as even.")
                Button("Even out") {
                    studio.evenOut(row, NSEvent.modifierFlags.contains(.shift) ? .chroma : .lightness)
                }
                .controlSize(.small)
                .help("Give every unlocked colour in this row the same lightness (Shift-click: the same chroma). Locked colours set the target.")
            }
            HStack(spacing: 0) {
                ForEach(row.keys, id: \.self) { k in
                    Button { studio.select(k) } label: {
                        VStack(spacing: 3) {
                            Swatch(color: p.color(k), size: 34)
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.accentColor, lineWidth: studio.selectedKey == k ? 2 : 0).padding(-3))
                            HStack(spacing: 2) {
                                if studio.draft.isLocked(k) { Image(systemName: "lock.fill").font(.system(size: 7)) }
                                Text(k.replacingOccurrences(of: "bright_", with: "br ")).font(.system(size: 9.5, design: .monospaced))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .frame(width: Self.column)
                    }
                    .buttonStyle(.plain)
                    .help(p.color(k).map { "\(k) \($0.hex)" } ?? k)
                }
            }
            HStack(alignment: .top, spacing: 14) {
                ChartLine(studio: studio, row: row, channel: .lightness, range: 0...1)
                ChartLine(studio: studio, row: row, channel: .chroma, range: 0...0.32)
                ChartLine(studio: studio, row: row, channel: .hue, range: 0...360)
            }
        }
    }

    @ViewBuilder private var clashList: some View {
        let clashes = studio.clashes
        VStack(alignment: .leading, spacing: 6) {
            Text("CLASHES").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            if clashes.isEmpty {
                Label("No look-alike pairs", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(clashes) { c in ClashRow(studio: studio, clash: c) }
        }
    }
}

/// One clash: both swatches, the message, and "Nudge apart" (disabled when both are locked).
@MainActor
struct ClashRow: View {
    @ObservedObject var studio: StudioModel
    let clash: PaletteAnalysis.Clash

    var body: some View {
        HStack(spacing: 6) {
            Swatch(color: studio.color(clash.a), size: 14)
            Swatch(color: studio.color(clash.b), size: 14)
            Button(clash.message) { studio.select(clash.a) }
                .buttonStyle(.plain).font(.caption)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Nudge apart") { studio.nudgeApart(clash) }
                .controlSize(.mini)
                .disabled(PaletteAnalysis.nudge(clash, in: studio.draft) == nil)
                .help(clash.kind == .hues ? "Turns the unlocked hue(s) away from each other, as little as clears it"
                                          : "Moves the unlocked colour's lightness, as little as clears it")
        }
    }
}

/// A small line chart of one channel across a row; each point drags vertically.
@MainActor
struct ChartLine: View {
    @ObservedObject var studio: StudioModel
    let row: PaletteAnalysis.Row
    let channel: PaletteAnalysis.Channel
    let range: ClosedRange<Double>
    @State private var dragStart: (key: String, lch: OKLCH)?

    private let height: CGFloat = 90
    private var width: CGFloat { StudioChartView.column * CGFloat(PaletteAnalysis.hues.count) / 2 }

    var body: some View {
        let p = studio.palette
        let keys = row.keys
        let values = PaletteAnalysis.values(row, channel, in: p)
        let step = width / CGFloat(keys.count)
        func x(_ i: Int) -> CGFloat { step * (CGFloat(i) + 0.5) }
        func y(_ v: Double) -> CGFloat { height * (1 - CGFloat((v - range.lowerBound) / (range.upperBound - range.lowerBound))) }
        return VStack(alignment: .leading, spacing: 3) {
            Text(channel == .lightness ? "Lightness" : channel == .chroma ? "Chroma" : "Hue")
                .font(.caption2).foregroundStyle(.secondary)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.5))
                // The line through the points.
                Path { path in
                    var started = false
                    for (i, v) in values.enumerated() {
                        guard let v else { continue }
                        let pt = CGPoint(x: x(i), y: y(v))
                        if started { path.addLine(to: pt) } else { path.move(to: pt); started = true }
                    }
                }
                .stroke(.secondary.opacity(0.6), lineWidth: 1)
                // Chroma: the sRGB edge for each colour (how far it could go).
                if channel == .chroma {
                    ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                        if let c = p.color(k)?.oklch {
                            Rectangle().fill(.secondary.opacity(0.5)).frame(width: 12, height: 1)
                                .position(x: x(i), y: y(min(range.upperBound, c.maxChroma)))
                        }
                    }
                }
                ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                    if let v = values[i], let c = p.color(k) {
                        let locked = studio.draft.isLocked(k)
                        Circle().fill(Color(c))
                            .overlay(Circle().strokeBorder(studio.selectedKey == k ? Color.accentColor : .primary.opacity(0.35),
                                                           lineWidth: studio.selectedKey == k ? 2 : 1))
                            .frame(width: 11, height: 11)
                            .contentShape(Circle().inset(by: -5))
                            .position(x: x(i), y: y(v))
                            .help(locked ? "\(k) is locked" : "\(k): drag to change \(channel.rawValue)")
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { g in drag(k, c, locked, g.translation.height) }
                                .onEnded { _ in endDrag(k) })
                    }
                }
            }
            .frame(width: width, height: height)
        }
    }

    private func drag(_ key: String, _ c: RGB, _ locked: Bool, _ dy: CGFloat) {
        if dragStart?.key != key {
            dragStart = (key, c.oklch)
            studio.select(key)
            if !locked { studio.beginGesture() }
        }
        guard !locked, let start = dragStart?.lch else { return }
        let delta = -Double(dy / height) * (range.upperBound - range.lowerBound)
        var n = start
        switch channel {
        case .lightness: n.L = max(0, min(1, start.L + delta))
        case .chroma: n.C = max(0, start.C + delta)
        case .hue: n = OKLCH(L: start.L, C: start.C, h: (start.h + delta + 360).truncatingRemainder(dividingBy: 360))
        }
        studio.setColor(key, RGB(oklch: n))
    }

    private func endDrag(_ key: String) {
        dragStart = nil
        studio.endGesture("Adjust \(key) \(channel.rawValue)")
    }
}

extension WindowSnapshot {
    /// `--window-snapshot <dir> studio-chart`: the Chart view and the Inspector (gamut edge,
    /// shades, look-alikes) on Tokyo Night with red pushed toward magenta, then evened out
    /// and nudged apart.
    static func studioChart(_ model: AppModel, _ out: URL) {
        guard let t = model.themes.first(where: { $0.id == "tokyo-night" }) ?? model.themes.first,
              let draft = try? ThemeDraft(theme: t) else { return }
        let s = StudioModel(app: model, draft: draft)
        s.centre = .chart
        s.setColor("red", RGB(hex: "#c88ad8")!)
        s.select("red")
        let w = window(StudioView(studio: s, app: model), size: NSSize(width: 1440, height: 900), dark: true)
        spin(1.0)
        snap(w, out.appendingPathComponent("studio-chart.png"))
        print("before: spread \(PaletteAnalysis.spread(.normal, in: s.palette)), clashes \(s.clashes.map(\.id))")
        s.evenOut(.normal, .lightness)
        for c in s.clashes { s.nudgeApart(c) }
        spin(0.5)
        print("after: spread \(PaletteAnalysis.spread(.normal, in: s.palette)), clashes \(s.clashes.map(\.id)), undo \(s.undoManager.undoActionName)")
        snap(w, out.appendingPathComponent("studio-chart-fixed.png"))
        s.discard()
        w.close()
    }
}
#endif
