#if os(macOS)
import SwiftUI
import UThemeKit

/// A terminal window painted in a palette: a prompt, `ls` colours, a `git diff`, a test
/// run, a selection and the 16-colour bar. Standalone (fed only by a `Palette`) so the
/// Studio canvas and the large live preview share it.
///
/// Honest about what terminals read: text uses `color0–15` (what the Ghostty / kitty /
/// Alacritty templates write), the window uses `background` / `foreground`, the
/// selection `selection_background` / `selection_foreground`, the cursor `cursor`.
@MainActor
struct TerminalTile: View {
    let palette: Palette
    var title = "zsh — ~/code/harbour"
    var fontSize: CGFloat = 12

    private func c(_ key: String) -> Color { Color(palette.rgb(key)) }
    private func ansi(_ i: Int) -> Color { Color(palette.rgb("color\(i)")) }
    private var mono: Font { .system(size: fontSize, design: .monospaced) }

    var body: some View {
        VStack(spacing: 0) {
            SceneTitleBar(palette: palette, title: title)
            VStack(alignment: .leading, spacing: 3) {
                prompt("ls")
                HStack(spacing: 14) {
                    Text("README.md").foregroundColor(c("foreground"))
                    Text("Sources/").foregroundColor(ansi(4)).bold()
                    Text("Tests/").foregroundColor(ansi(4)).bold()
                    Text("build.sh*").foregroundColor(ansi(2)).bold()
                    Text("notes.txt").foregroundColor(c("foreground"))
                    Text("logo.png").foregroundColor(ansi(5))
                }
                prompt("git diff --stat && git diff")
                (Text(" Sources/Harbour.swift | 3 ").foregroundColor(c("foreground"))
                 + Text("++").foregroundColor(ansi(2)) + Text("-").foregroundColor(ansi(1)))
                Text("@@ -12,4 +12,5 @@ struct Harbour {").foregroundColor(ansi(6))
                Text("     let name: String").foregroundColor(c("foreground"))
                Text("-    var ships = 1").foregroundColor(ansi(1))
                Text("+    var ships = 42").foregroundColor(ansi(2))
                Text("+    var tide: Tide = .high").foregroundColor(ansi(2))
                prompt("swift test")
                (Text("✓ ").foregroundColor(ansi(10)) + Text("42 passed  ").foregroundColor(ansi(2))
                 + Text("! 1 warning  ").foregroundColor(ansi(3)) + Text("✗ 0 failed").foregroundColor(ansi(1)))
                (Text("note: ").foregroundColor(ansi(8)) + Text("built in 3.1 s").foregroundColor(ansi(8)))
                HStack(spacing: 0) {
                    Text("grep ").foregroundColor(c("foreground"))
                    Text(" tide ").foregroundColor(c("selection_foreground")).background(c("selection_background"))
                    Text(" Sources/*.swift").foregroundColor(c("foreground"))
                }
                HStack(spacing: 0) {
                    promptText
                    Rectangle().fill(c("cursor")).frame(width: fontSize * 0.62, height: fontSize * 1.25)
                }
                ansiBar.padding(.top, 6)
            }
            .font(mono)
            .lineLimit(1)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(c("background"))
        }
        .sceneWindow()
        .animation(.easeInOut(duration: 0.18), value: palette)
        .accessibilityLabel("Terminal preview")
    }

    private var promptText: Text {
        Text("~/code/harbour ").foregroundColor(ansi(4)) + Text("main ").foregroundColor(ansi(5))
            + Text("❯ ").foregroundColor(ansi(2))
    }

    private func prompt(_ cmd: String) -> some View {
        (promptText + Text(cmd).foregroundColor(c("foreground"))).padding(.top, 4)
    }

    /// color0–7 over color8–15, as `msgcat --color=test` would show.
    private var ansiBar: some View {
        VStack(spacing: 2) {
            ForEach([0, 8], id: \.self) { base in
                HStack(spacing: 2) {
                    ForEach(0..<8, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2).fill(ansi(base + i)).frame(height: fontSize)
                    }
                }
            }
        }
    }
}

/// A window title bar for scene tiles: traffic lights in the palette's red/yellow/green
/// and a title, on `dark_background`.
struct SceneTitleBar: View {
    let palette: Palette
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(["red", "yellow", "green"], id: \.self) { Circle().fill(Color(palette.rgb($0))).frame(width: 9, height: 9) }
            Spacer()
            Text(title).font(.system(size: 11, weight: .medium)).foregroundColor(Color(palette.rgb("dark_foreground")))
            Spacer()
            Color.clear.frame(width: 39, height: 1)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Color(palette.rgb("dark_background")))
    }
}

extension View {
    /// The rounded, shadowed window look scene tiles share.
    func sceneWindow(cornerRadius: CGFloat = 10) -> some View {
        clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
    }
}
#endif
