#if os(macOS)
import SwiftUI
import UThemeKit

/// lazygit in a Ghostty window, in its default theme, so it's all `color0–15`: the focused
/// panel's border green, others in the foreground, the selected line on blue, options blue,
/// unstaged files red and staged green, and a diff.
struct LazygitTile: View {
    let scene: ScenePalette
    var fontSize: CGFloat = 11.5

    private var mono: Font { .system(size: fontSize, design: .monospaced) }

    var body: some View {
        let s = scene
        let a = s.ansi
        VStack(spacing: 0) {
            ZStack {
                Text("lazygit").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color(s.text, 0.7))
                HStack { TrafficLights(); Spacer() }.padding(.leading, 14)
            }
            .frame(height: 32)
            HStack(alignment: .top, spacing: 2) {
                VStack(spacing: 2) {
                    panel("[1]-Status", active: false, s) {
                        Runs(runs: [.init("✓ ", a[2]), .init("utheme → ", a[7]), .init("main", a[2])], font: mono)
                    }
                    panel("[2]-Files", active: true, s) {
                        line([.init(" M", a[1]), .init(" PickerView.swift", a[7])], selected: true, s)
                        line([.init("??", a[1]), .init(" Scene/", a[7])], selected: false, s)
                        line([.init(" M", a[1]), .init(" NEXT.md", a[7])], selected: false, s)
                        line([.init("A ", a[2]), .init(" ScenePalette.swift", a[7])], selected: false, s)
                    }
                    panel("[3]-Local branches", active: false, s) {
                        line([.init("* ", a[7]), .init("main", a[2])], selected: false, s)
                        line([.init("2h ", a[6]), .init("center-picker", a[7])], selected: false, s)
                        line([.init("1d ", a[6]), .init("studio", a[7])], selected: false, s)
                    }
                    panel("[4]-Commits", active: false, s) {
                        line([.init("e7e885a ", a[1]), .init("AP ", a[5]), .init("Track C pages", a[7])], selected: false, s)
                        line([.init("100a4d7 ", a[3]), .init("AP ", a[5]), .init("Three pages", a[7])], selected: false, s)
                        line([.init("26a68dd ", a[3]), .init("AP ", a[5]), .init("Desktop preview", a[7])], selected: false, s)
                        line([.init("0c86bde ", a[3]), .init("AP ", a[5]), .init("Studio merged", a[7])], selected: false, s)
                    }
                    panel("[5]-Stash", active: false, s) {
                        line([.init("0 ", a[8]), .init("WIP on main", a[7])], selected: false, s)
                    }
                }
                .frame(width: 214)
                VStack(spacing: 2) {
                    panel("Unstaged changes", active: false, s, grow: true) {
                        ForEach(Array(diff(a).enumerated()), id: \.offset) { _, d in
                            line([.init(d.0, d.1)], selected: false, s, bold: d.2)
                        }
                    }
                    panel("Command log", active: false, s) {
                        line([.init("git add Sources/UThemeKit/ScenePalette.swift", a[6])], selected: false, s)
                        line([.init("git diff -- PickerView.swift", a[6])], selected: false, s)
                    }
                }
            }
            .padding(.horizontal, 4)
            HStack(spacing: 0) {
                Runs(runs: [.init("Commit: c | Stash: s | Reset: D | Keybindings: ?", a[4])], font: mono)
                Spacer()
                Runs(runs: [.init("Donate ", a[5]), .init("Ask Question ", a[3]), .init("0.44", a[7])], font: mono)
            }
            .padding(.horizontal, 6)
            .frame(height: fontSize * 1.7)
        }
        .background(Color(s.background))
        .macWindow(light: s.isLight, front: true)
    }

    private func diff(_ a: [RGB]) -> [(String, RGB, Bool)] {
        [("diff --git a/PickerView.swift b/PickerView.swift", a[7], true),
         ("@@ -112,6 +112,9 @@ struct PickerView", a[6], false),
         ("   .onKeyPress(.space) {", a[7], false),
         ("-      showDetail.toggle()", a[1], false),
         ("+      if detailShown {", a[2], false),
         ("+          openLargePreview()", a[2], false),
         ("+      }", a[2], false),
         ("       return .handled", a[7], false),
         ("   }", a[7], false),
         ("@@ -240,4 +243,7 @@", a[6], false),
         ("+  func openLargePreview() {", a[2], false),
         ("+      page = .desktop", a[2], false),
         ("+      withAnimation { shown = true }", a[2], false),
         ("+  }", a[2], false)]
    }

    private func line(_ runs: [Runs.Run], selected: Bool, _ s: ScenePalette, bold: Bool = false) -> some View {
        // The selected line sits on blue (lazygit's default). Where the theme's colours
        // wouldn't read on it, the text switches to black or white, like a readable fork.
        let onBlue = ScenePalette.textOn(s.ansi[4], preferred: s.ansi[7])
        return Runs(runs: runs.map { var r = $0; r.bold = bold
                                     if selected && r.fg.contrast(with: s.ansi[4]) < ScenePalette.onAccentContrast { r.fg = onBlue }
                                     return r }, font: mono)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(s.ansi[4]) : .clear)
    }

    private func panel<C: View>(_ title: String, active: Bool, _ s: ScenePalette, grow: Bool = false,
                                @ViewBuilder _ content: () -> C) -> some View {
        let border = active ? s.ansi[2] : s.ansi[7]
        return VStack(alignment: .leading, spacing: 2) { content() }
            .padding(.horizontal, 6).padding(.top, 9).padding(.bottom, 5)
            .frame(maxWidth: .infinity, maxHeight: grow ? .infinity : nil, alignment: .topLeading)
            .clipped()
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(border, active ? 1 : 0.55), lineWidth: active ? 1.4 : 1))
            .overlay(alignment: .topLeading) {
                Text(title).font(mono).fontWeight(active ? .bold : .regular)
                    .foregroundStyle(Color(active ? s.ansi[2] : s.ansi[7]))
                    .padding(.horizontal, 2)
                    .background(Color(s.background))
                    .offset(x: 8, y: -fontSize * 0.62)
            }
            .padding(.top, fontSize * 0.5)
    }
}
#endif
