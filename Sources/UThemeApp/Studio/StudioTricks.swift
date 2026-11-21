#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

// Studio tricks (docs/STUDIO.md "Studio tricks: Vision, hover, test screens, role map"):
// canvas overlays that sit on top of the shared scene tiles without changing them.

extension StudioModel {
    /// What the canvas draws: the shown palette under the Vision menu's simulation.
    var canvasPalette: Palette { vision.simulate(displayPalette) }
    /// What canvas picking matches pixels against (the same simulation of the draft).
    var pickPalette: Palette { vision.simulate(palette) }
}

/// Normal / Protanopia / Deuteranopia / Tritanopia / Grayscale.
@MainActor
struct VisionMenu: View {
    @ObservedObject var studio: StudioModel

    var body: some View {
        Menu {
            Picker("Vision", selection: $studio.vision) {
                ForEach(VisionMode.allCases) { m in
                    Text("\(m.rawValue): \(m.summary)").tag(m)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(studio.vision == .normal ? "Vision" : studio.vision.rawValue, systemImage: "eye")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Simulate colour vision deficiencies on the canvas (Machado 2009)")
    }
}

/// Pairs that carry meaning by hue and merge under the active simulation.
@MainActor
struct VisionBanner: View {
    @ObservedObject var studio: StudioModel

    var body: some View {
        let _ = studio.revision
        if studio.vision != .normal {
            let merges = studio.vision.merges(in: studio.palette)
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Image(systemName: "eye").foregroundStyle(.secondary)
                    Text("Simulating \(studio.vision.rawValue)").font(.caption.weight(.semibold))
                    if merges.isEmpty {
                        Text("Key pairs stay apart").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(merges, id: \.a) { m in
                        HStack(spacing: 3) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                            Button(m.a) { studio.select(m.a) }.buttonStyle(.link)
                            Text("/")
                            Button(m.b) { studio.select(m.b) }.buttonStyle(.link)
                            Text("merge (\(m.what))").foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        .help(String(format: "ΔE %.3f under the simulation (below %.2f reads as one colour)", m.distance, VisionMode.mergeThreshold))
                    }
                    Spacer()
                    Button("Normal") { studio.vision = .normal }.controlSize(.mini)
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
            }
            .background(.bar)
        }
    }
}

/// The hover badge: the keys under the pointer, the fg/bg pair there and its contrast
/// with AA / AAA lights. Replaces the plain key chip; clicking still selects.
struct HoverBadge: View {
    let keys: [String]
    let pair: ScenePair?
    let selected: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            KeyChipLine(keys: keys, selected: selected)
            if let pair, !pair.isFill {
                HStack(spacing: 6) {
                    swatch(pair.fg)
                    Text(pair.fgKeys.first ?? pair.fg.hex).font(.system(size: 10, design: .monospaced))
                    Text("on").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                    swatch(pair.bg)
                    Text(pair.bgKeys.first ?? pair.bg.hex).font(.system(size: 10, design: .monospaced))
                    Text(String(format: "%.2f:1", pair.ratio)).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    light("AA", pair.ratio >= 4.5)
                    light("AAA", pair.ratio >= 7)
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
    }

    private func swatch(_ c: RGB) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(Color(c)).frame(width: 11, height: 11)
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.primary.opacity(0.25)))
    }

    private func light(_ label: String, _ on: Bool) -> some View {
        HStack(spacing: 2) {
            Circle().fill(on ? Color.green : Color.red.opacity(0.75)).frame(width: 6, height: 6)
            Text(label).font(.system(size: 9, weight: .semibold))
        }
    }
}

/// The key line of the badge (the old key chip's text, without its capsule).
struct KeyChipLine: View {
    let keys: [String]
    let selected: String

    var body: some View {
        HStack(spacing: 5) {
            Text(keys.first ?? "").font(.system(size: 11, weight: .semibold, design: .monospaced))
            if keys.count > 1 {
                Text("also " + keys.dropFirst().prefix(3).joined(separator: ", ") + (keys.count > 4 ? "…" : ""))
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            }
            Text(keys.contains(selected) && keys.count > 1 ? "click: next" : "click to select")
                .font(.system(size: 9.5)).foregroundStyle(.tertiary)
        }
    }
}

/// The Inspector's role map: what the selected key drives in each app.
struct RoleMapSection: View {
    let key: String

    var body: some View {
        let uses = RoleMap.uses(of: key)
        if !uses.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("ROLE MAP").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(uses, id: \.app) { u in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(RoleMap.name(u.app)).font(.caption.weight(.semibold)).frame(width: 82, alignment: .leading)
                        Text(u.what.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("What \(key) paints in each app's utheme colours").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}

extension WindowSnapshot {
    /// `--window-snapshot <dir> studio-tricks`: the Tests page under each vision, and the
    /// Studio window with Deuteranopia on and `blue` selected (banner, role map).
    static func studioTricks(_ model: AppModel, _ out: URL) {
        guard let t = model.themes.first(where: { $0.id == "tokyo-night" }) ?? model.themes.first,
              let draft = try? ThemeDraft(theme: t) else { return }
        for m in VisionMode.allCases {
            let v = TestScreensScene(palette: m.simulate(t.palette))
            let r = ImageRenderer(content: v.frame(width: TestScreensScene.size.width, height: TestScreensScene.size.height))
            if let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: out.appendingPathComponent("tests-\(m.rawValue.lowercased()).png"))
            }
        }
        let s = StudioModel(app: model, draft: draft)
        let w = window(StudioView(studio: s, app: model), size: NSSize(width: 1440, height: 900), dark: true)
        s.select("blue")
        s.vision = .deuteranopia
        spin(1.0)
        _ = snap(w, out.appendingPathComponent("studio-tricks.png"))
        w.close()
    }
}
#endif
