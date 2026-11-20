#if os(macOS)
import SwiftUI
import UThemeKit

/// A Ghostty window running tmux: a shell pane in `color0–15` (what the terminal templates
/// write), a btop pane in utheme's btop theme, and tmux's status line from utheme's tmux
/// snippet (`dark_background` bar, the current window on the accent).
struct TmuxTile: View {
    let scene: ScenePalette
    let themeName: String
    var fontSize: CGFloat = 12.5

    private var mono: Font { .system(size: fontSize, design: .monospaced) }

    var body: some View {
        let s = scene
        VStack(spacing: 0) {
            // Ghostty's title bar takes the terminal's background.
            ZStack {
                Text("tmux — utheme").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color(s.text, 0.7))
                HStack { TrafficLights(); Spacer() }.padding(.leading, 14)
            }
            .frame(height: 32)
            HStack(spacing: 0) {
                shell(s)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(Color(s.palette.rgb("lighter_background"))).frame(width: 1)
                    .overlay(alignment: .top) { Rectangle().fill(Color(s.accent)).frame(width: 1, height: 300) }
                BtopPane(scene: s, fontSize: fontSize - 1)
                    .frame(width: 360)
            }
            statusLine(s)
        }
        .background(Color(s.background))
        .macWindow(light: s.isLight)
    }

    private func shell(_ s: ScenePalette) -> some View {
        let a = s.ansi
        let fg = s.text
        let prompt: [Runs.Run] = [.init("~/utheme ", a[4]), .init("main ", a[5]), .init("❯ ", a[2])]
        return VStack(alignment: .leading, spacing: fontSize * 0.42) {
            Runs(runs: prompt + [.init("git log --oneline -4", fg)], font: mono)
            Runs(runs: [.init("e7e885a ", a[3]), .init("(", a[3]), .init("HEAD -> ", a[6], bold: true),
                        .init("main", a[2], bold: true), .init(") ", a[3]), .init("Large preview pages", fg)], font: mono)
            Runs(runs: [.init("0c86bde ", a[3]), .init("Studio phase 1", fg)], font: mono)
            Runs(runs: [.init("e6bc331 ", a[3]), .init("Undo buttons refresh", fg)], font: mono)
            Runs(runs: [.init("beb848e ", a[3]), .init("Theme Studio app", fg)], font: mono)
            Runs(runs: prompt + [.init("ls", fg)], font: mono)
            Runs(runs: [.init("Sources  ", a[4], bold: true), .init("Tests  ", a[4], bold: true), .init("docs  ", a[4], bold: true),
                        .init("build.sh*  ", a[2], bold: true), .init("README.md  ", fg), .init("icon.png", a[5])], font: mono)
            Runs(runs: prompt + [.init("swift test", fg)], font: mono)
            Runs(runs: [.init("Build complete! ", a[8]), .init("(4.12s)", a[8])], font: mono)
            Runs(runs: [.init("✔ ", a[10]), .init("Executed 132 tests, with ", fg), .init("0 failures", a[2])], font: mono)
            Runs(runs: [.init("⚠ ", a[3]), .init("1 warning: ", a[3]), .init("'tide' was never used", fg)], font: mono)
            Runs(runs: prompt + [.init("utheme set ", fg), .init("\"\(themeName)\"", a[2])], font: mono)
            Runs(runs: [.init(" ✓ ", a[2]), .init("ghostty tmux btop nvim zen obsidian accent", fg)], font: mono)
            Runs(runs: prompt + [.init("grep -n ", fg), .init("tide", s.selectionText, bg: s.selection), .init(" Sources/*.swift", fg)], font: mono)
            HStack(spacing: 0) {
                Runs(runs: prompt, font: mono)
                Rectangle().fill(Color(s.cursor)).frame(width: fontSize * 0.62, height: fontSize * 1.3)
            }
            VStack(spacing: 2) {
                ForEach([0, 8], id: \.self) { base in
                    HStack(spacing: 2) {
                        ForEach(0..<8, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2).fill(Color(a[base + i])).frame(height: fontSize * 0.9)
                        }
                    }
                }
            }
            .frame(width: 300)
            .padding(.top, 6)
        }
    }

    private func statusLine(_ s: ScenePalette) -> some View {
        let p = s.palette
        return HStack(spacing: 0) {
            Text("[utheme] ").foregroundStyle(Color(s.accent)).padding(.leading, 4)
            Text("1:zsh*").fontWeight(.bold).foregroundStyle(Color(p.rgb("background"))).padding(.horizontal, 4)
                .background(Color(s.accent))
            Text(" 2:nvim  3:btop- ").foregroundStyle(Color(p.rgb("muted")))
            Spacer()
            Text("\"utheme\" 15:42 20-Nov-26").foregroundStyle(Color(p.rgb("muted"))).padding(.trailing, 6)
        }
        .font(mono)
        .frame(height: fontSize * 1.65)
        .background(Color(p.rgb("dark_background")))
        .foregroundStyle(Color(s.text))
    }
}

/// btop in utheme's btop theme: boxes in their theme colours (cpu `magenta`, mem `green`,
/// proc `accent`), the cpu graph from `cpu_start…cpu_end` (cyan → blue → magenta), meters
/// on `selection`, the selected process in `accent` on `selection`.
struct BtopPane: View {
    let scene: ScenePalette
    var fontSize: CGFloat = 11.5

    private var mono: Font { .system(size: fontSize, design: .monospaced) }

    private static let load: [Double] = (0..<56).map { i in
        let x = Double(i)
        return max(0.06, min(0.98, 0.42 + 0.25 * sin(x / 3.1) + 0.18 * sin(x / 1.3 + 1) + 0.1 * cos(x / 7)))
    }

    var body: some View {
        let s = scene
        let p = s.palette
        VStack(spacing: 6) {
            box("cpu", hotkey: "¹", color: p.rgb("magenta"), s) {
                VStack(alignment: .leading, spacing: 4) {
                    graph(s).frame(height: 64)
                    ForEach(0..<4, id: \.self) { i in
                        let v = [0.38, 0.72, 0.15, 0.91][i]
                        HStack(spacing: 6) {
                            Text("C\(i)").foregroundStyle(Color(p.rgb("light_foreground")))
                            meter(v, s, start: p.rgb("cyan"), mid: p.rgb("blue"), end: p.rgb("magenta"))
                            Text("\(Int(v * 100))%").foregroundStyle(Color(s.text)).frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }
            box("mem", hotkey: "²", color: p.rgb("green"), s) {
                VStack(alignment: .leading, spacing: 4) {
                    memRow("Used", 0.62, "9.9G", s, [p.rgb("green"), p.rgb("cyan"), p.rgb("blue")])
                    memRow("Avail", 0.38, "6.1G", s, [p.rgb("yellow"), p.rgb("red"), p.rgb("red")])
                    memRow("Cache", 0.24, "3.8G", s, [p.rgb("blue"), p.rgb("cyan"), p.rgb("magenta")])
                }
            }
            box("proc", hotkey: "⁴", color: s.accent, s) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 0) {
                        Text("Pid").frame(width: 44, alignment: .leading)
                        Text("Program:"); Spacer(); Text("Cpu%")
                    }
                    .foregroundStyle(Color(s.text)).fontWeight(.bold)
                    ForEach(Array(procs.enumerated()), id: \.offset) { i, r in
                        HStack(spacing: 0) {
                            Text(r.0).frame(width: 44, alignment: .leading)
                            Text(r.1); Spacer(); Text(r.2)
                        }
                        .foregroundStyle(Color(i == 1 ? s.accent : (i > 3 ? p.rgb("muted") : p.rgb("light_foreground"))))
                        .padding(.horizontal, 2)
                        .background(i == 1 ? Color(p.rgb("selection")) : .clear)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .font(mono)
        .padding(8)
    }

    private let procs = [("4121", "swift-frontend", "41.2"), ("2210", "utheme-app", " 6.8"), ("1877", "ghostty", " 3.1"),
                         ("982", "nvim", " 1.9"), ("655", "zen", " 1.4"), ("201", "tmux", " 0.3")]

    private func box<C: View>(_ title: String, hotkey: String, color: RGB, _ s: ScenePalette, @ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(color), lineWidth: 1))
            .overlay(alignment: .topLeading) {
                (Text(hotkey).foregroundColor(Color(s.accent)) + Text(title).foregroundColor(Color(s.text)).bold())
                    .padding(.horizontal, 3)
                    .background(Color(s.background))
                    .offset(x: 10, y: -fontSize * 0.6)
            }
    }

    private func graph(_ s: ScenePalette) -> some View {
        let p = s.palette
        return GeometryReader { geo in
            let w = geo.size.width / CGFloat(Self.load.count)
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color(p.rgb("cyan")), Color(p.rgb("blue")), Color(p.rgb("magenta"))],
                               startPoint: .bottom, endPoint: .top)
                    .mask(alignment: .bottomLeading) {
                        HStack(alignment: .bottom, spacing: w * 0.25) {
                            ForEach(Array(Self.load.enumerated()), id: \.offset) { _, v in
                                Rectangle().frame(width: w * 0.75, height: geo.size.height * v)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    }
            }
        }
    }

    private func meter(_ v: Double, _ s: ScenePalette, start: RGB, mid: RGB, end: RGB) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color(s.palette.rgb("selection")))
                LinearGradient(colors: [Color(start), Color(mid), Color(end)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width)
                    .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * v) }
            }
        }
        .frame(height: fontSize * 0.7)
    }

    private func memRow(_ label: String, _ v: Double, _ amount: String, _ s: ScenePalette, _ g: [RGB]) -> some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(Color(s.palette.rgb("light_foreground"))).frame(width: 44, alignment: .leading)
            meter(v, s, start: g[0], mid: g[1], end: g[2])
            Text(amount).foregroundStyle(Color(s.text)).frame(width: 40, alignment: .trailing)
        }
    }
}
#endif
