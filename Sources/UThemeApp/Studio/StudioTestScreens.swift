#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The Studio's "Tests" page (docs/STUDIO.md "Studio tricks"): terminal test screens on one
/// 1320×1240 stage, drawn from the draft's palette with plain text so they pick like the
/// other pages: the fg-on-bg ANSI table (Gogh / iTerm2 style), `git diff` + `ls` + a
/// compiler error, an htop-like TUI, and a Claude Code transcript.
///
/// Colours follow what utheme writes: git and `ls` use the named keys (git.conf.tpl,
/// LS_COLORS), compilers, htop and Claude Code use the terminal's ANSI slots.
struct TestScreensScene: View {
    static let size = CGSize(width: 1320, height: 1240)
    let palette: Palette

    var body: some View {
        let p = palette
        VStack(spacing: 20) {
            HStack(alignment: .top, spacing: 20) {
                panel("ANSI 16 × 16") { AnsiTable(p: p) }
                panel("git diff · ls · swiftc") { ShellOutput(p: p) }
            }
            HStack(alignment: .top, spacing: 20) {
                panel("htop") { HtopScreen(p: p) }
                panel("Claude Code") { ClaudeTranscript(p: p) }
            }
        }
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(p.rgb("darker_background")))
    }

    private func panel<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundColor(Color(palette.rgb("dark_foreground")))
                .frame(maxWidth: .infinity).frame(height: 26)
                .background(Color(palette.rgb("dark_background")))
            content()
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(palette.background))
        }
        .frame(width: 630, height: 580)
        .sceneWindow(cornerRadius: 8)
    }
}

/// A run of terminal text: colour, optional background, bold.
private struct Seg {
    var text: String
    var fg: RGB
    var bg: RGB?
    var bold = false
}

/// One terminal line from segments, monospaced.
private struct TermLine: View {
    let segs: [Seg]
    var size: CGFloat = 12
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, s in
                Text(s.text)
                    .font(.system(size: size, weight: s.bold ? .bold : .regular, design: .monospaced))
                    .foregroundColor(Color(s.fg))
                    .background(s.bg.map { Color($0) } ?? .clear)
            }
        }
        .fixedSize()
    }
}

/// Rows: foreground then color0–15 as text; columns: background then color0–15 as fill.
private struct AnsiTable: View {
    let p: Palette
    var body: some View {
        let fgs: [(String, RGB)] = [("fg", p.foreground)] + (0..<16).map { ("\($0)", p.ansi[$0]) }
        let bgs: [(String, RGB)] = [("bg", p.background)] + (0..<16).map { ("\($0)", p.ansi[$0]) }
        let label = Color(p.rgb("muted"))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text("").frame(width: 28)
                ForEach(bgs, id: \.0) { b in
                    Text(b.0).font(.system(size: 9, design: .monospaced)).foregroundColor(label).frame(width: 33, height: 22)
                }
            }
            ForEach(fgs, id: \.0) { f in
                HStack(spacing: 0) {
                    Text(f.0).font(.system(size: 9, design: .monospaced)).foregroundColor(label).frame(width: 28, alignment: .leading)
                    ForEach(bgs, id: \.0) { b in
                        Text("gYw").font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(Color(f.1))
                            .frame(width: 33, height: 29)
                            .background(Color(b.1))
                    }
                }
            }
        }
    }
}

private struct ShellOutput: View {
    let p: Palette

    private func k(_ key: String) -> RGB { p.rgb(key) }
    private func prompt(_ cmd: String) -> [Seg] {
        [Seg(text: "~/utheme ", fg: k("blue"), bold: true), Seg(text: "❯ ", fg: k("green")), Seg(text: cmd, fg: p.foreground)]
    }

    private var lines: [[Seg]] {
        let fg = p.foreground, a = p.ansi
        return [
            prompt("git diff"),
            [Seg(text: "diff --git a/Palette.swift b/Palette.swift", fg: k("yellow"), bold: true)],
            [Seg(text: "@@ -36,7 +36,7 @@", fg: k("magenta"), bold: true), Seg(text: " public struct Palette {", fg: k("blue"))],
            [Seg(text: "     public var mode: String { values[\"mode\"] }", fg: fg)],
            [Seg(text: "-    public var accent: RGB { color(\"blue\") }", fg: k("red"))],
            [Seg(text: "+    public var accent: RGB { color(\"accent\") ?? blue }", fg: k("green"))],
            [Seg(text: "     public var swatches: [RGB] {", fg: fg)],
            [],
            prompt("ls --color"),
            [Seg(text: "Sources  ", fg: k("blue"), bold: true), Seg(text: "Tests  ", fg: k("blue"), bold: true),
             Seg(text: "build.sh  ", fg: k("green"), bold: true), Seg(text: "latest -> v2  ", fg: k("cyan")),
             Seg(text: "README.md  ", fg: fg), Seg(text: "fifo", fg: k("yellow"))],
            [],
            prompt("swift build"),
            [Seg(text: "Palette.swift:38:42: ", fg: fg, bold: true), Seg(text: "error: ", fg: a[1], bold: true),
             Seg(text: "cannot find 'blue' in scope", fg: fg, bold: true)],
            [Seg(text: "    public var accent: RGB { color(\"accent\") ?? blue }", fg: fg)],
            [Seg(text: "                                             ^~~~", fg: a[2], bold: true)],
            [Seg(text: "Theme.swift:12:9: ", fg: fg, bold: true), Seg(text: "warning: ", fg: a[5], bold: true),
             Seg(text: "variable 'x' was never used", fg: fg, bold: true)],
            [Seg(text: "Theme.swift:12:9: ", fg: fg, bold: true), Seg(text: "note: ", fg: a[8], bold: true),
             Seg(text: "consider replacing with '_'", fg: fg)],
            [Seg(text: "error: ", fg: a[1], bold: true), Seg(text: "fatalError", fg: fg)],
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                if l.isEmpty { Color.clear.frame(height: 6) } else { TermLine(segs: l) }
            }
        }
    }
}

private struct HtopScreen: View {
    let p: Palette

    private func meter(_ label: String, _ parts: [(Int, RGB)], _ tail: String) -> [Seg] {
        let a = p.ansi, fg = p.foreground
        let used = parts.reduce(0) { $0 + $1.0 }
        return [Seg(text: label, fg: a[6], bold: true), Seg(text: "[", fg: fg, bold: true)]
                + parts.map { Seg(text: String(repeating: "|", count: $0.0), fg: $0.1) }
                + [Seg(text: String(repeating: " ", count: max(0, 30 - used)), fg: fg),
                   Seg(text: tail, fg: a[8]), Seg(text: "]", fg: fg, bold: true)]
    }

    var body: some View {
        let a = p.ansi, fg = p.foreground
        let header: [[Seg]] = [
            meter("  0", [(12, a[2]), (5, a[1]), (2, a[4])], " 61.2%"),
            meter("  1", [(6, a[2]), (2, a[1])], " 27.0%"),
            meter("Mem", [(14, a[2]), (3, a[4]), (6, a[3])], "9.1G/16G"),
            meter("Swp", [(2, a[1])], "0.4G/4G"),
            [Seg(text: "  Tasks: ", fg: a[6], bold: true), Seg(text: "312", fg: fg, bold: true),
             Seg(text: ", 1 running   Load average: ", fg: a[6], bold: true), Seg(text: "2.41 1.98 1.77", fg: fg, bold: true)],
        ]
        let cols = "    PID USER       PRI  NI  VIRT   RES S  CPU% MEM%  Command"
        let rows = [("  4211", "andples", "S", " 12.4", " 3.1", "UThemeApp"), ("   981", "andples", "R", "  8.0", " 1.2", "ghostty"),
                    ("  1337", "root", "S", "  2.2", " 0.4", "WindowServer"), ("  5150", "andples", "S", "  0.7", " 0.9", "nvim Palette.swift"),
                    ("   212", "root", "S", "  0.0", " 0.1", "launchd")]
        let keys = [("F1", "Help"), ("F2", "Setup"), ("F3", "Search"), ("F5", "Tree"), ("F9", "Kill"), ("F10", "Quit")]
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(header.enumerated()), id: \.offset) { _, l in TermLine(segs: l) }
            Color.clear.frame(height: 6)
            TermLine(segs: [Seg(text: cols + String(repeating: " ", count: 10), fg: a[0], bg: a[2])])
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                let sel = i == 1
                let line = "\(r.0) \(r.1.padding(toLength: 10, withPad: " ", startingAt: 0))  20   0  4.1G  210M \(r.2) \(r.3) \(r.4)  "
                TermLine(segs: sel
                    ? [Seg(text: line + r.5.padding(toLength: 20, withPad: " ", startingAt: 0), fg: a[0], bg: a[6])]
                    : [Seg(text: line, fg: r.1 == "root" ? a[8] : fg), Seg(text: r.5, fg: i == 3 ? a[2] : fg, bold: i == 3)])
            }
            Spacer(minLength: 0)
            TermLine(segs: keys.flatMap { [Seg(text: $0.0, fg: fg), Seg(text: $0.1.padding(toLength: 6, withPad: " ", startingAt: 0), fg: a[0], bg: a[6])] })
        }
    }
}

/// Claude Code with utheme's palette style: its colours are ANSI slot names
/// (claude-palette.json.tpl), the accent drawn as the nearest slot.
private struct ClaudeTranscript: View {
    let p: Palette
    var body: some View {
        let a = p.ansi, fg = p.foreground
        let claude = nearestSlot(p.accent)
        VStack(alignment: .leading, spacing: 5) {
            VStack(alignment: .leading, spacing: 3) {
                TermLine(segs: [Seg(text: "✻ ", fg: claude), Seg(text: "Welcome to Claude Code", fg: fg, bold: true)])
                TermLine(segs: [Seg(text: "  cwd: ~/utheme", fg: a[8])])
            }
            .padding(8)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(claude)))
            TermLine(segs: [Seg(text: " > make the accent readable on light themes ", fg: a[7], bg: a[8])])
            TermLine(segs: [Seg(text: "⏺ ", fg: fg), Seg(text: "I'll check the contrast first.", fg: fg)])
            TermLine(segs: [Seg(text: "⏺ ", fg: a[2]), Seg(text: "Bash", fg: fg, bold: true), Seg(text: "(swift test --filter Studio)", fg: fg)])
            TermLine(segs: [Seg(text: "  ⎿  Executed 42 tests, with 0 failures", fg: a[8])])
            TermLine(segs: [Seg(text: "⏺ ", fg: a[2]), Seg(text: "Update", fg: fg, bold: true), Seg(text: "(Palette.swift)", fg: fg)])
            TermLine(segs: [Seg(text: "  38 ", fg: a[8]), Seg(text: "-  return color(\"blue\")            ", fg: fg, bg: a[1].mixed(with: p.background, 0.7))])
            TermLine(segs: [Seg(text: "  38 ", fg: a[8]), Seg(text: "+  return color(\"accent\") ?? blue  ", fg: fg, bg: a[2].mixed(with: p.background, 0.7))])
            TermLine(segs: [Seg(text: "⏺ ", fg: a[1]), Seg(text: "Error: ", fg: a[1], bold: true), Seg(text: "file changed on disk", fg: a[1])])
            VStack(alignment: .leading, spacing: 3) {
                TermLine(segs: [Seg(text: "Do you want to proceed?", fg: a[4], bold: true)])
                TermLine(segs: [Seg(text: "❯ 1. Yes", fg: a[4])])
                TermLine(segs: [Seg(text: "  2. No, and tell Claude what to do differently", fg: fg)])
            }
            .padding(8)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(a[4])))
            TermLine(segs: [Seg(text: "✶ ", fg: claude), Seg(text: "Pondering… ", fg: claude), Seg(text: "(esc to interrupt)", fg: a[8])])
            Spacer(minLength: 0)
            TermLine(segs: [Seg(text: "> ", fg: fg), Seg(text: "Try \"fix the warnings\"", fg: a[8])])
                .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(claude)))
            TermLine(segs: [Seg(text: "  ⏵⏵ auto-accept edits on ", fg: a[3]), Seg(text: "(shift+tab to cycle)", fg: a[8])], size: 11)
        }
    }

    /// The slot Claude Code's `{{ ansi accent }}` would name (Template.paletteSlots).
    private func nearestSlot(_ c: RGB) -> RGB {
        let keys = ["red", "green", "yellow", "blue", "magenta", "cyan",
                    "bright_red", "bright_green", "bright_yellow", "bright_blue", "bright_magenta", "bright_cyan"]
        return keys.compactMap { p.color($0) }.min { c.distance(to: $0) < c.distance(to: $1) } ?? p.rgb("blue")
    }
}
#endif
