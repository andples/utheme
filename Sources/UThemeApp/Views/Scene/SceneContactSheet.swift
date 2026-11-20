#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// `utheme-app --scene-contact-sheet <out.png> [--page desktop|terminal|editor] [--scale 0.5]
/// [--screen WxH] [--themes id,id] [--columns 4]`: renders a large-preview page for every bundled theme (or
/// the listed ones) into one PNG grid, so one look catches a theme that breaks a scene.
/// Reads only the bundled themes; touches no settings. Used by scripts/scene-contact-sheet.sh.
@MainActor
enum SceneContactSheet {
    static let flag = "--scene-contact-sheet"

    static func run(_ args: [String]) -> Int32 {
        func value(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        guard let out = value(flag) else {
            FileHandle.standardError.write(Data("usage: \(flag) <out.png> [--page desktop|terminal|editor] [--scale s] [--screen WxH] [--themes a,b] [--columns n] [--controls]\n".utf8))
            return 2
        }
        let page = value("--page").flatMap { name in ScenePage.allCases.first { $0.title.lowercased() == name.lowercased() } } ?? .desktop
        // --screen WxH: lay the scene out for a screen of that many points (its shape), as
        // the large preview does there; the scale then defaults to that screen's real size.
        let screen = value("--screen").flatMap { s -> CGSize? in
            let p = s.lowercased().split(separator: "x").compactMap { Double($0) }
            return p.count == 2 ? CGSize(width: p[0], height: p[1]) : nil
        }
        let size = screen.map(SceneLayout.logicalSize(for:)) ?? SceneCanvas.size
        let scale = value("--scale").flatMap(Double.init) ?? screen.map { $0.width / size.width } ?? 0.5
        let only = value("--themes").map { Set($0.split(separator: ",").map(String.init)) }
        guard let dir = Resources.themesDir,
              let ids = try? FileManager.default.contentsOfDirectory(atPath: dir.path).filter({ !$0.hasPrefix(".") }).sorted() else {
            FileHandle.standardError.write(Data("no bundled themes found\n".utf8))
            return 1
        }
        let themes = ids.filter { only?.contains($0) ?? true }
            .compactMap { try? Theme.load(from: dir.appendingPathComponent($0), origin: .builtin) }
        let columns = value("--columns").flatMap(Int.init) ?? min(4, max(1, themes.count))
        let controls = args.contains("--controls")

        let cellW = size.width * scale, cellH = size.height * scale
        let where_ = screen.map { String(format: " · %.0f×%.0f screen (scene %.0f×%.0f)", $0.width, $0.height, size.width, size.height) } ?? ""
        let sheet = VStack(alignment: .leading, spacing: 18) {
            Text("utheme large preview · \(page.title) page · \(themes.count) themes\(where_)")
                .font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
            Grid(horizontalSpacing: 16, verticalSpacing: 16) {
                ForEach(Array(stride(from: 0, to: themes.count, by: columns)), id: \.self) { start in
                    GridRow {
                        ForEach(themes[start..<min(start + columns, themes.count)], id: \.id) { t in
                            cell(t, page: page, size: size, scale: scale, width: cellW, height: cellH, controls: controls)
                        }
                    }
                }
            }
        }
        .padding(24)
        .background(Color(white: 0.12))
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 1
        guard let cg = renderer.cgImage else {
            FileHandle.standardError.write(Data("render failed\n".utf8))
            return 1
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        do {
            try png.write(to: URL(fileURLWithPath: out))
        } catch {
            FileHandle.standardError.write(Data("can't write \(out): \(error.localizedDescription)\n".utf8))
            return 1
        }
        print("wrote \(out) (\(cg.width)×\(cg.height), \(themes.count) themes, \(page.title))")
        return 0
    }

    private static func cell(_ t: Theme, page: ScenePage, size: CGSize, scale: Double, width: Double, height: Double, controls: Bool) -> some View {
        let scene = ScenePalette(theme: t)
        let picture = t.preferredBackground.flatMap { Thumbnails.thumbnail($0, maxPixel: 1800) }
        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                SceneCanvas(scene: scene, page: page, themeName: t.name, wallpaper: picture, language: .saved, size: size)
                if controls {
                    VStack { Spacer(); PreviewPill(scene: scene, themeName: t.name, page: page).padding(.bottom, page == .editor ? 40 : 22) }
                    HStack { Spacer(); PageDots(scene: scene, page: page).padding(.trailing, 18) }
                }
            }
            .frame(width: size.width, height: size.height)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: width, height: height, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack(spacing: 8) {
                Text(t.name).font(.system(size: 15, weight: .semibold))
                Text("\(t.id) · \(t.isLight ? "light" : "dark") · accent \(scene.macAccent.displayName)")
                    .font(.system(size: 12)).opacity(0.6)
            }
            .foregroundStyle(.white)
        }
    }
}
#endif
