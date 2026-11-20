#if os(macOS)
import SwiftUI
import UThemeKit

/// An Obsidian window with utheme's Obsidian snippet: the ribbon, the file list with the
/// open note in the accent, a tab, and a note with tags, a link and tasks. Colours follow
/// the snippet: one background, `muted` borders, `accent` for interactive bits, `blue`
/// links, `cyan` tags, coloured headings.
struct NotesTile: View {
    let scene: ScenePalette

    private let files = ["Daily note", "Reading list", "Recipes", "Studio plan", "Theme ideas"]
    private let open = 4

    var body: some View {
        let s = scene
        let border = Color(s.comment, s.isLight ? 0.45 : 0.5)
        HStack(spacing: 0) {
            ribbon(s)
            Rectangle().fill(border).frame(width: 0.5)
            sidebar(s)
            Rectangle().fill(border).frame(width: 0.5)
            VStack(spacing: 0) {
                tabStrip(s, border: border)
                note(s)
            }
        }
        .background(Color(s.background))
        .overlay(alignment: .topLeading) { TrafficLights().padding(.leading, 14).padding(.top, 12) }
        .macWindow(light: s.isLight)
    }

    private func ribbon(_ s: ScenePalette) -> some View {
        VStack(spacing: 16) {
            Color.clear.frame(height: 30)
            ForEach(["square.and.pencil", "point.3.connected.trianglepath.dotted", "calendar", "doc.on.doc", "terminal"], id: \.self) {
                Image(systemName: $0).font(.system(size: 13)).foregroundStyle(Color(s.dimText))
            }
            Spacer()
            Image(systemName: "questionmark.circle").font(.system(size: 13)).foregroundStyle(Color(s.dimText))
            Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(Color(s.dimText)).padding(.bottom, 12)
        }
        .frame(width: 40)
    }

    private func sidebar(_ s: ScenePalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 34)
            HStack(spacing: 12) {
                ForEach(["folder", "magnifyingglass", "bookmark"], id: \.self) { sym in
                    Image(systemName: sym).font(.system(size: 11.5))
                        .foregroundStyle(Color(sym == "folder" ? s.text : s.dimText))
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 8)
            HStack(spacing: 4) {
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                Text("notes").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Color(s.text))
            .padding(.horizontal, 8).padding(.bottom, 3)
            ForEach(Array(files.enumerated()), id: \.offset) { i, f in
                Text(f)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color(i == open ? s.accent : s.dimText))
                    .lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 5).fill(i == open ? Color(s.accent, 0.14) : .clear))
                    .padding(.leading, 10)
            }
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                Text("notes").font(.system(size: 12, weight: .medium))
                Spacer()
                Image(systemName: "gearshape").font(.system(size: 11))
            }
            .foregroundStyle(Color(s.dimText))
            .padding(.horizontal, 10).padding(.bottom, 12)
        }
        .padding(.trailing, 6)
        .frame(width: 150)
    }

    private func tabStrip(_ s: ScenePalette, border: Color) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            HStack(spacing: 8) {
                Text("Theme ideas").font(.system(size: 12)).foregroundStyle(Color(s.text))
                Spacer()
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Color(s.dimText))
            }
            .padding(.horizontal, 10)
            .frame(width: 150, height: 26)
            .background(UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7, style: .continuous)
                .fill(Color(s.raised, s.isLight ? 0.7 : 0.9)))
            Image(systemName: "plus").font(.system(size: 10, weight: .medium)).foregroundStyle(Color(s.dimText))
                .padding(.horizontal, 10).padding(.bottom, 7)
            Spacer()
        }
        .padding(.leading, 8)
        .frame(height: 34, alignment: .bottom)
        .overlay(alignment: .bottom) { Rectangle().fill(border).frame(height: 0.5) }
    }

    private func note(_ s: ScenePalette) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Theme ideas").font(.system(size: 22, weight: .bold)).foregroundStyle(Color(s.text))
            HStack(spacing: 6) {
                ForEach(["#themes", "#studio"], id: \.self) { tag in
                    Text(tag).font(.system(size: 11.5))
                        .foregroundStyle(Color(s.cyan))
                        .padding(.horizontal, 8).padding(.vertical, 1.5)
                        .background(Capsule().fill(Color(s.comment, 0.28)))
                }
            }
            (Text("Warm night palette from the ") + Text("Kyoto photo").foregroundColor(Color(s.blue)).underline()
             + Text(", accent pulled from the lanterns."))
                .font(.system(size: 13)).foregroundStyle(Color(s.text)).lineSpacing(4)
            Text("To try").font(.system(size: 16, weight: .bold)).foregroundStyle(Color(s.palette.rgb("green")))
                .padding(.top, 2)
            task("Lock the background, regenerate the rest", done: true, s)
            task("Check contrast on the comments", done: true, s)
            task("Make a light partner for daytime", done: false, s)
            HStack(spacing: 0) {
                Rectangle().fill(Color(s.accent)).frame(width: 2.5)
                Text("Colours are a feeling first, numbers second.").italic()
                    .font(.system(size: 12.5)).foregroundStyle(Color(s.dimText))
                    .padding(.leading, 10)
            }
            .frame(height: 22)
            .padding(.top, 4)
            Spacer()
        }
        .padding(.horizontal, 24).padding(.top, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func task(_ text: String, done: Bool, _ s: ScenePalette) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(done ? Color(s.accent) : .clear)
                .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(Color(done ? s.accent : s.dimText), lineWidth: 1.3))
                .overlay { if done { Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(Color(s.onAccent)) } }
                .frame(width: 14, height: 14)
            Text(text).font(.system(size: 13))
                .foregroundStyle(Color(done ? s.dimText : s.text))
                .strikethrough(done, color: Color(s.dimText))
        }
    }
}
#endif
