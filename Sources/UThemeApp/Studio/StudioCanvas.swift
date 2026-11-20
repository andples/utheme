#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// The canvas: the draft's resolved palette on the shared scene tiles (terminal and
/// editor in phase 1), on a backdrop of the theme's colours, with the draft's warnings
/// along the bottom. Everything is drawn from `ThemeDraft.palette` (`Palette.resolve`),
/// so derived keys look exactly as Omarchy would make them.
@MainActor
struct StudioCanvas: View {
    @ObservedObject var studio: StudioModel
    @State private var background: NSImage?

    var body: some View {
        let _ = studio.revision
        let p = studio.palette
        VStack(spacing: 0) {
            GeometryReader { geo in
                let wide = geo.size.width > 900
                ScrollView {
                    VStack(spacing: 18) {
                        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 18)) : AnyLayout(VStackLayout(spacing: 18))
                        layout {
                            TerminalTile(palette: p, fontSize: wide ? 12 : 11.5)
                                .frame(minHeight: 400)
                            EditorTile(palette: p)
                                .frame(minHeight: 400)
                        }
                        swatchStrip(p)
                    }
                    .padding(26)
                    .frame(minHeight: geo.size.height)
                }
                .background(backdrop(p))
            }
            issuesBar
        }
        .onAppear(perform: loadBackground)
        .onChange(of: studio.draft.backgrounds) { _, _ in loadBackground() }
    }

    /// The theme's own background picture when it has one, else a gradient of its colours.
    @ViewBuilder private func backdrop(_ p: Palette) -> some View {
        if let background {
            Image(nsImage: background).resizable().aspectRatio(contentMode: .fill)
                .overlay(Color(p.background).opacity(0.25))
                .clipped()
        } else {
            LinearGradient(colors: [Color(p.background), Color(p.accent).opacity(0.5), Color(p.rgb("magenta")).opacity(0.3)],
                           startPoint: .bottomLeading, endPoint: .topTrailing)
                .background(Color(p.rgb("darker_background")))
        }
    }

    /// The main roles at a glance; click one to select it.
    private func swatchStrip(_ p: Palette) -> some View {
        HStack(spacing: 0) {
            ForEach(["background", "lighter_background", "selection", "muted", "foreground", "accent",
                     "red", "orange", "yellow", "green", "cyan", "blue", "magenta"], id: \.self) { k in
                Button { studio.select(k) } label: {
                    Rectangle().fill(Color(p.rgb(k)))
                        .frame(height: 34)
                        .overlay(alignment: .bottom) {
                            if studio.selectedKey == k { Rectangle().fill(Color(p.foreground)).frame(height: 3) }
                        }
                }
                .buttonStyle(.plain)
                .help(k)
            }
        }
        .sceneWindow(cornerRadius: 8)
    }

    @ViewBuilder private var issuesBar: some View {
        let issues = studio.issues
        if !issues.isEmpty {
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("\(issues.count) warning\(issues.count == 1 ? "" : "s")").font(.caption.weight(.semibold))
                    ForEach(issues) { issue in
                        HStack(spacing: 4) {
                            Button(issue.keys.first ?? "") { studio.select(issue.keys.first ?? studio.selectedKey) }
                                .buttonStyle(.link)
                                .help(issue.message)
                            if let fix = issue.fix {
                                Button("Fix") { studio.apply(fix) }.controlSize(.mini).help(fix.summary)
                            }
                        }
                        .font(.caption)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
            }
            .background(.bar)
        }
    }

    private func loadBackground() {
        guard let url = studio.draft.backgrounds.first else { background = nil; return }
        if let img = Thumbnails.shared.cached(url) { background = img; return }
        Thumbnails.shared.load(url, maxPixel: 1600) { img in background = img }
    }
}
#endif
