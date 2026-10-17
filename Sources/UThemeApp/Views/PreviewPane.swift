#if os(macOS)
import SwiftUI
import UThemeKit

/// A tiny mock desktop painted in a palette: a terminal and an editor side by
/// side, so hovering a card shows what you'd get without touching anything.
@MainActor
struct PreviewPane: View {
    let palette: Palette
    let name: String
    var background: NSImage?
    var compact = false

    private func c(_ key: String) -> Color { Color(palette.rgb(key)) }

    var body: some View {
        ZStack {
            if let background {
                Image(nsImage: background).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [c("background"), c("accent").opacity(0.55), c("magenta").opacity(0.35)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
                    .background(c("background"))
            }
            HStack(alignment: .top, spacing: 10) {
                window { terminal }
                window { editor }
            }
            .padding(compact ? 10 : 14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .animation(.easeInOut(duration: 0.18), value: palette)
        .accessibilityLabel("Preview of \(name)")
    }

    private func window<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach([c("red"), c("yellow"), c("green")].indices, id: \.self) { i in
                    Circle().fill([c("red"), c("yellow"), c("green")][i]).frame(width: 6, height: 6)
                }
                Spacer()
            }
            .padding(.horizontal, 7)
            .frame(height: 14)
            .background(c("dark_background"))
            content()
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(c("background"))
        }
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
    }

    private var mono: Font { .system(size: compact ? 9 : 10, design: .monospaced) }

    private var terminal: some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text("~/code ").foregroundColor(c("blue")) + Text("main ").foregroundColor(c("magenta"))
             + Text("❯ ").foregroundColor(c("green")) + Text("make test").foregroundColor(c("foreground")))
            (Text("✓ 42 passed ").foregroundColor(c("green")) + Text("! 1 warn").foregroundColor(c("yellow")))
            Text("✗ 0 failed").foregroundColor(c("red"))
            HStack(spacing: 2) {
                ForEach(0..<8, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(palette.rgb("color\(i)"))).frame(width: 9, height: 6)
                }
            }.padding(.top, 2)
        }
        .font(mono)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text("func ").foregroundColor(c("magenta")) + Text("greet").foregroundColor(c("blue"))
             + Text("(name: ").foregroundColor(c("foreground")) + Text("String").foregroundColor(c("yellow"))
             + Text(") {").foregroundColor(c("foreground")))
            (Text("  // say hi").foregroundColor(c("muted")))
            (Text("  print(").foregroundColor(c("foreground")) + Text("\"Hi, \\(name)\"").foregroundColor(c("green"))
             + Text(")").foregroundColor(c("foreground")))
            HStack(spacing: 0) {
                Text("  let n = ").foregroundColor(c("foreground"))
                Text("42").foregroundColor(c("orange"))
                Rectangle().fill(c("cursor")).frame(width: 1.5, height: compact ? 9 : 11).padding(.leading, 1)
            }
            .background(c("lighter_background").opacity(0.6))
            Text("}").foregroundColor(c("foreground"))
        }
        .font(mono)
    }
}
#endif
