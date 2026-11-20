#if os(macOS)
import SwiftUI
import UThemeKit

/// A code editor painted in a palette: the picker's `CodePreview` (tokens, gutter marks,
/// cursor line, a diagnostic) with its language switch, plus a status bar. Standalone
/// (fed only by a `Palette`) so the Studio canvas and the large live preview share it.
@MainActor
struct EditorTile: View {
    let palette: Palette
    @State private var language = PreviewLanguage.saved

    private func c(_ key: String) -> Color { Color(palette.rgb(key)) }

    var body: some View {
        VStack(spacing: 0) {
            CodePreview(palette: palette, language: language) {
                language = language.next
                UserDefaults.standard.set(language.rawValue, forKey: PreviewLanguage.defaultsKey)
            }
            statusBar
        }
        .background(c("background"))
        .sceneWindow(cornerRadius: 12)
    }

    /// Mode, branch, diagnostics and position, the way editors' status lines use the palette.
    private var statusBar: some View {
        HStack(spacing: 10) {
            Text(" NORMAL ").font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(c("background")).background(c("accent"))
            Text("main").foregroundColor(c("magenta"))
            Text("● 1").foregroundColor(c("yellow"))
            Text("✗ 0").foregroundColor(c("red"))
            Spacer()
            Text(language.file).foregroundColor(c("dark_foreground"))
            Text("12:9").foregroundColor(c("muted"))
        }
        .font(.system(size: 10.5, design: .monospaced))
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(c("darker_background"))
    }
}
#endif
