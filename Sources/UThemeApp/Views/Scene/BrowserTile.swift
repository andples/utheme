#if os(macOS)
import SwiftUI
import UThemeKit

/// A Zen browser window with utheme's Zen colours: the sidebar of vertical tabs on
/// `dark_background` (with the URL field and the selected tab on `lighter_background`,
/// essentials as tiles, workspaces at the bottom), and the page inset in a rounded card.
struct BrowserTile: View {
    let scene: ScenePalette

    private let tabs = ["Make your own theme", "Omarchy themes", "Colour picker", "Release notes", "Inbox"]

    var body: some View {
        let s = scene
        HStack(spacing: 0) {
            sidebar(s)
            page(s)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: .black.opacity(s.isLight ? 0.12 : 0.35), radius: 3, y: 1)
                .padding(.vertical, 8).padding(.trailing, 8)
        }
        .background(Color(s.surface))
        .macWindow(light: s.isLight)
    }

    private func sidebar(_ s: ScenePalette) -> some View {
        let bright = s.palette.rgb("bright_foreground")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                TrafficLights()
                Spacer()
                Image(systemName: "sidebar.left").font(.system(size: 11)).foregroundStyle(Color(s.dimText))
            }
            .padding(.top, 4)
            HStack(spacing: 5) {
                Image(systemName: "lock.fill").font(.system(size: 8))
                Text("utheme.app/studio").font(.system(size: 11)).lineLimit(1)
            }
            .foregroundStyle(Color(s.text))
            .padding(.horizontal, 8).frame(height: 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(s.raised)))
            HStack(spacing: 6) {
                ForEach([s.red, s.blue, s.green], id: \.self) { c in
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(s.text, 0.06))
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color(c)).frame(width: 13, height: 13))
                        .frame(height: 32)
                }
            }
            Rectangle().fill(Color(s.text, 0.08)).frame(height: 1).padding(.vertical, 2)
            ForEach(Array(tabs.enumerated()), id: \.offset) { i, t in
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 3).fill(Color([s.accent, s.magenta, s.green, s.yellow, s.cyan][i]))
                        .frame(width: 11, height: 11)
                    Text(t).font(.system(size: 11.5)).lineLimit(1)
                        .foregroundStyle(Color(i == 0 ? bright : s.text, i == 0 ? 1 : 0.8))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7).frame(height: 27)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(i == 0 ? Color(s.raised) : .clear)
                    .shadow(color: .black.opacity(i == 0 ? 0.12 : 0), radius: 1, y: 0.5))
            }
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                Text("New Tab").font(.system(size: 11.5))
            }
            .foregroundStyle(Color(s.dimText)).padding(.horizontal, 7).padding(.top, 2)
            Spacer()
            HStack(spacing: 14) {
                Circle().fill(Color(s.accent)).frame(width: 7, height: 7)
                Circle().fill(Color(s.dimText)).frame(width: 5, height: 5)
                Circle().fill(Color(s.dimText)).frame(width: 5, height: 5)
                Spacer()
                Image(systemName: "plus").font(.system(size: 10)).foregroundStyle(Color(s.dimText))
            }
            .padding(.horizontal, 6).padding(.bottom, 4)
        }
        .padding(10)
        .frame(width: 140)
    }

    /// The page: a site in the theme's colours (as if it follows the colour scheme).
    private func page(_ s: ScenePalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(Color(s.accent)).frame(width: 9, height: 9)
                Text("utheme").font(.system(size: 12, weight: .bold))
                Spacer()
                Text("Docs").font(.system(size: 11)).foregroundStyle(Color(s.dimText))
                Text("Themes").font(.system(size: 11)).foregroundStyle(Color(s.dimText))
            }
            .foregroundStyle(Color(s.text))
            .padding(.bottom, 8)
            Text("Make your own theme").font(.system(size: 20, weight: .bold)).foregroundStyle(Color(s.text))
            Text("Start from a picture or a colour, then fine-tune every role in the Studio.")
                .font(.system(size: 12.5)).foregroundStyle(Color(s.dimText)).lineSpacing(3)
            Text("Read the guide →").font(.system(size: 12.5)).foregroundStyle(Color(s.blue))
            LinearGradient(colors: [Color(s.blue), Color(s.cyan), Color(s.green)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .frame(height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            RoundedRectangle(cornerRadius: 4).fill(Color(s.line)).frame(height: 8).frame(maxWidth: .infinity)
            RoundedRectangle(cornerRadius: 4).fill(Color(s.line)).frame(width: 150, height: 8)
            Text("Get started").font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color(s.onAccent))
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(s.accent)))
                .padding(.top, 4)
            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(s.background))
    }
}
#endif
