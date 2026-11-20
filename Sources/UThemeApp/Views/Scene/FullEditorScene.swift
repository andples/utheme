#if os(macOS)
import SwiftUI
import UThemeKit

/// VS Code-style editors in the theme's colours, the code drawn by `CodeLines` (the picker's
/// highlighting, in the chosen preview language). `EditorWindowTile` is the window on the
/// desktop page; `FullEditorScene` fills the editor page.
enum CodeChrome {
    static func title(_ s: ScenePalette, file: String, height: CGFloat = 36, lights: Bool = true) -> some View {
        HStack(spacing: 0) {
            if lights { TrafficLights().padding(.leading, 14) }
            HStack(spacing: 14) {
                Image(systemName: "arrow.left").font(.system(size: 11))
                Image(systemName: "arrow.right").font(.system(size: 11)).opacity(0.5)
            }
            .foregroundStyle(Color(s.dimText))
            .padding(.leading, 22)
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 10.5))
                Text("utheme").font(.system(size: 12))
            }
            .foregroundStyle(Color(s.dimText))
            .frame(width: 280, height: 23)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(s.text, 0.06)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color(s.text, 0.1), lineWidth: 0.5))
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "sidebar.left")
                Image(systemName: "rectangle.bottomhalf.inset.filled")
                Image(systemName: "sidebar.right")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Color(s.dimText))
            .padding(.trailing, 14)
        }
        .frame(height: height)
        .background(Color(s.surface))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(s.line)).frame(height: 0.5) }
    }

    static func activityBar(_ s: ScenePalette, width: CGFloat = 48, iconSize: CGFloat = 19) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(["doc.on.doc", "magnifyingglass", "arrow.triangle.branch", "play", "square.grid.2x2"].enumerated()), id: \.offset) { i, sym in
                Image(systemName: sym)
                    .font(.system(size: iconSize, weight: .light))
                    .foregroundStyle(Color(i == 0 ? s.text : s.dimText))
                    .frame(width: width, height: width)
                    .overlay(alignment: .leading) { if i == 0 { Rectangle().fill(Color(s.accent)).frame(width: 2) } }
                    .overlay(alignment: .bottomTrailing) {
                        if i == 2 {
                            Text("3").font(.system(size: 9, weight: .bold)).foregroundStyle(Color(s.onAccent))
                                .frame(width: 15, height: 15).background(Circle().fill(Color(s.accent)))
                                .offset(x: -9, y: -9)
                        }
                    }
            }
            Spacer()
            ForEach(["person.crop.circle", "gearshape"], id: \.self) { sym in
                Image(systemName: sym).font(.system(size: iconSize, weight: .light))
                    .foregroundStyle(Color(s.dimText)).frame(width: width, height: width)
            }
        }
        .frame(width: width)
        .background(Color(s.surface))
        .overlay(alignment: .trailing) { Rectangle().fill(Color(s.line)).frame(width: 0.5) }
    }

    static func tabs(_ s: ScenePalette, _ names: [String], height: CGFloat = 35, fontSize: CGFloat = 12.5) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                HStack(spacing: 7) {
                    fileGlyph(s, name, size: fontSize - 2)
                    Text(name).font(.system(size: fontSize)).italic(i == names.count - 1)
                    if i == 0 {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color(s.dimText))
                    } else if i == 1 {
                        Circle().fill(Color(s.text, 0.7)).frame(width: 7, height: 7)
                    }
                }
                .foregroundStyle(Color(i == 0 ? s.text : s.dimText))
                .padding(.horizontal, 14)
                .frame(height: height)
                .background(i == 0 ? Color(s.background) : .clear)
                .overlay(alignment: .top) { if i == 0 { Rectangle().fill(Color(s.accent)).frame(height: 1.5) } }
                .overlay(alignment: .trailing) { Rectangle().fill(Color(s.line)).frame(width: 0.5) }
            }
            Spacer()
        }
        .frame(height: height)
        .background(Color(s.surface))
    }

    static func breadcrumbs(_ s: ScenePalette, _ parts: [String], fontSize: CGFloat = 12) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                if i > 0 { Image(systemName: "chevron.right").font(.system(size: 7.5, weight: .semibold)) }
                Text(p)
            }
            Spacer()
        }
        .font(.system(size: fontSize))
        .foregroundStyle(Color(s.dimText))
        .padding(.leading, 16)
        .frame(height: 22)
    }

    /// Seti-style file icons: a coloured letter per file type.
    static func fileGlyph(_ s: ScenePalette, _ name: String, size: CGFloat) -> some View {
        let ext = (name as NSString).pathExtension.lowercased()
        let (glyph, color): (String, RGB) = {
            switch ext {
            case "swift": return ("◆", s.orange)
            case "rs": return ("®", s.orange)
            case "py": return ("◆", s.blue)
            case "ts": return ("TS", s.blue)
            case "sh": return ("$", s.green)
            case "md": return ("M↓", s.blue)
            case "toml": return ("⚙", s.dimText)
            case "json": return ("{}", s.yellow)
            default: return ("≡", s.dimText)
            }
        }()
        return Text(glyph).font(.system(size: size, weight: .bold, design: .rounded)).foregroundStyle(Color(color))
            .fixedSize().frame(minWidth: size + 2)
    }

    /// The minimap: each line as faint coloured bars.
    static func minimap(_ s: ScenePalette, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                let indent = l.prefix { $0 == " " }.count
                let body = l.trimmingCharacters(in: .whitespaces)
                HStack(spacing: 2) {
                    if !body.isEmpty {
                        RoundedRectangle(cornerRadius: 0.5).fill(Color(s.magenta, 0.55)).frame(width: CGFloat(min(body.count, 8)) * 1.6, height: 2)
                        RoundedRectangle(cornerRadius: 0.5).fill(Color(i % 3 == 0 ? s.green : s.text, 0.4))
                            .frame(width: CGFloat(max(0, body.count - 8)) * 1.3, height: 2)
                    }
                }
                .padding(.leading, CGFloat(indent) * 1.5)
                .frame(height: 2)
            }
            Spacer()
        }
        .padding(.top, 6)
        .padding(.leading, 6)
        .frame(width: 70, alignment: .leading)
    }
}

/// The front window on the desktop page: a compact VS Code with the activity bar, tabs,
/// the code and a status bar.
struct EditorWindowTile: View {
    let scene: ScenePalette
    let language: PreviewLanguage

    var body: some View {
        let s = scene
        VStack(spacing: 0) {
            CodeChrome.title(s, file: language.file)
            HStack(spacing: 0) {
                CodeChrome.activityBar(s, width: 42, iconSize: 16)
                VStack(spacing: 0) {
                    CodeChrome.tabs(s, [language.file, "README.md"], height: 33, fontSize: 12)
                    CodeChrome.breadcrumbs(s, ["Sources", language.file], fontSize: 11.5)
                    CodeLines(palette: s.palette, language: language, lines: language.longCode,
                              fontSize: 12.5, lineHeight: 20, gutterWidth: 26, cursorLine: language.code.count - 4)
                        .padding(.top, 2)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                        .clipped()
                }
                .background(Color(s.background))
            }
            statusBar(s)
        }
        .background(Color(s.background))
        .macWindow(light: s.isLight, front: true)
    }

    private func statusBar(_ s: ScenePalette) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 10))
                Text("main")
            }
            .foregroundStyle(Color(s.accent))
            Text("⊗ 0  ⚠ 1")
            Spacer()
            Text("Ln 12, Col 9")
            Text(language.rawValue)
        }
        .font(.system(size: 11))
        .foregroundStyle(Color(s.dimText))
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(Color(s.surface))
        .overlay(alignment: .top) { Rectangle().fill(Color(s.line)).frame(height: 0.5) }
    }
}

/// The editor page: a full-screen VS Code. Activity bar, explorer, tabs, breadcrumbs, the
/// code with a minimap, the terminal panel, and the status bar in the accent.
struct FullEditorScene: View {
    let scene: ScenePalette
    let language: PreviewLanguage

    var body: some View {
        let s = scene
        VStack(spacing: 0) {
            CodeChrome.title(s, file: language.file, height: 38)
            HStack(spacing: 0) {
                CodeChrome.activityBar(s)
                explorer(s)
                VStack(spacing: 0) {
                    CodeChrome.tabs(s, [language.file, "README.md", "colors.toml"])
                    CodeChrome.breadcrumbs(s, ["utheme", "Sources", language.file, "Greeter"])
                    HStack(alignment: .top, spacing: 0) {
                        CodeLines(palette: s.palette, language: language, lines: language.longCode,
                                  fontSize: 13.5, lineHeight: 21, gutterWidth: 34, cursorLine: language.code.count - 4)
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                            .clipped()
                        CodeChrome.minimap(s, lines: language.longCode)
                    }
                    .padding(.top, 4)
                    panel(s)
                }
                .background(Color(s.background))
            }
            statusBar(s)
        }
        .background(Color(s.background))
    }

    private var tree: [(name: String, depth: Int, folder: Bool, open: Bool)] {
        [("utheme", 0, true, true), (".github", 1, true, false), ("Sources", 1, true, true), ("UThemeApp", 2, true, false),
         ("UThemeKit", 2, true, true), ("Resources", 3, true, false), (language.file, 3, false, false),
         ("Palette.swift", 3, false, false), ("Theme.swift", 3, false, false), ("Tests", 1, true, false),
         ("docs", 1, true, false), ("colors.toml", 1, false, false), ("Package.swift", 1, false, false), ("README.md", 1, false, false)]
    }

    private func explorer(_ s: ScenePalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("EXPLORER").font(.system(size: 11, weight: .medium)).tracking(0.4)
                Spacer()
                Image(systemName: "ellipsis").font(.system(size: 12))
            }
            .foregroundStyle(Color(s.dimText))
            .padding(.horizontal, 18).frame(height: 35)
            ForEach(Array(tree.enumerated()), id: \.offset) { i, item in
                HStack(spacing: 5) {
                    if item.folder {
                        Image(systemName: item.open ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold)).frame(width: 14)
                    } else {
                        CodeChrome.fileGlyph(s, item.name, size: 10).frame(width: 14)
                    }
                    Text(i == 0 ? "UTHEME" : item.name)
                        .font(.system(size: i == 0 ? 11 : 13, weight: i == 0 ? .bold : .regular))
                    Spacer()
                    if item.name == language.file {
                        Text("M").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(s.yellow))
                    }
                }
                .foregroundStyle(Color(item.name == language.file ? s.yellow : s.text, item.folder || item.name == language.file ? 1 : 0.88))
                .padding(.leading, 8 + CGFloat(item.depth) * 12).padding(.trailing, 12)
                .frame(height: 23)
                .background(item.name == language.file ? Color(s.accent, 0.19) : .clear)
                .overlay { if item.name == language.file { Rectangle().strokeBorder(Color(s.accent, 0.6), lineWidth: 1) } }
            }
            Spacer()
            ForEach(["OUTLINE", "TIMELINE"], id: \.self) { t in
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    Text(t).font(.system(size: 11, weight: .bold))
                    Spacer()
                }
                .foregroundStyle(Color(s.text))
                .padding(.horizontal, 8).frame(height: 24)
                .overlay(alignment: .top) { Rectangle().fill(Color(s.line)).frame(height: 0.5) }
            }
        }
        .frame(width: 260)
        .background(Color(s.surface))
        .overlay(alignment: .trailing) { Rectangle().fill(Color(s.line)).frame(width: 0.5) }
    }

    private func panel(_ s: ScenePalette) -> some View {
        let a = s.ansi
        let mono = Font.system(size: 12.5, design: .monospaced)
        let prompt: [Runs.Run] = [.init("~/utheme ", a[4]), .init("main ", a[5]), .init("❯ ", a[2])]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 22) {
                ForEach(["PROBLEMS", "OUTPUT", "DEBUG CONSOLE", "TERMINAL", "PORTS"], id: \.self) { t in
                    Text(t).font(.system(size: 11)).tracking(0.3)
                        .foregroundStyle(Color(t == "TERMINAL" ? s.text : s.dimText))
                        .padding(.vertical, 5)
                        .overlay(alignment: .bottom) { if t == "TERMINAL" { Rectangle().fill(Color(s.accent)).frame(height: 1) } }
                }
                Spacer()
                Image(systemName: "plus").font(.system(size: 11))
                Image(systemName: "trash").font(.system(size: 11))
                Image(systemName: "xmark").font(.system(size: 11))
            }
            .foregroundStyle(Color(s.dimText))
            .padding(.horizontal, 18).padding(.top, 4)
            VStack(alignment: .leading, spacing: 3) {
                Runs(runs: prompt + [.init("swift build", a[7])], font: mono)
                Runs(runs: [.init("[12/12] ", a[8]), .init("Linking utheme-app", a[7])], font: mono)
                Runs(runs: [.init("Build complete! ", a[2]), .init("(3.41s)", a[8])], font: mono)
                Runs(runs: prompt + [.init("swift test --filter Scene", a[7])], font: mono)
                Runs(runs: [.init("Executed 7 tests, with ", a[7]), .init("0 failures", a[2])], font: mono)
                HStack(spacing: 0) {
                    Runs(runs: prompt, font: mono)
                    Rectangle().fill(Color(s.cursor)).frame(width: 8, height: 16)
                }
            }
            .padding(.horizontal, 18).padding(.top, 8)
            Spacer(minLength: 0)
        }
        .frame(height: 200)
        .overlay(alignment: .top) { Rectangle().fill(Color(s.line)).frame(height: 0.5) }
    }

    private func statusBar(_ s: ScenePalette) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 10, weight: .bold))
                .frame(width: 34, height: 24).background(Color.black.opacity(0.14))
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 10.5))
                Text("main*")
            }
            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 10.5))
            Text("⊗ 0  ⚠ 1")
            Spacer()
            Text("Ln 12, Col 9")
            Text("Spaces: 4")
            Text("UTF-8")
            Text("LF")
            Text(language.rawValue)
            Image(systemName: "bell").font(.system(size: 10.5)).padding(.trailing, 10)
        }
        .font(.system(size: 12))
        .foregroundStyle(Color(s.onAccent))
        .frame(height: 24)
        .background(Color(s.accent))
    }
}
#endif
