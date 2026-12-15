#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UThemeKit

/// "Make your own": an Arc-style colour pad with up to three dots, a mode
/// switch and an intensity slider. Everything else is derived and checked.
@MainActor
struct MakerView: View {
    @ObservedObject var model: AppModel
    @State private var dots: [OKLCH] = [OKLCH(L: 0.72, C: 0.14, h: 265)]
    @State private var mode: ThemeRecipe.Mode = AppModel.systemIsDark ? .dark : .light
    @State private var intensity = 0.35
    @State private var name = "My Theme"
    @State private var showAdvanced = false
    @State private var dropTargeted = false
    /// The share code of the theme just saved, and its name.
    @State private var saved: (name: String, code: String)?
    /// The picture the colours came from; saved as the theme's background.
    @State private var image: URL?

    private var recipe: ThemeRecipe {
        ThemeRecipe(accent: RGB(oklch: dots[0]),
                    secondary: dots.count > 1 ? RGB(oklch: dots[1]) : nil,
                    tertiary: dots.count > 2 ? RGB(oklch: dots[2]) : nil,
                    mode: mode, intensity: intensity, name: name)
    }

    var body: some View {
        content
            // ⌘D flips dark/light, ⌘= / ⌘- add or remove a colour, esc closes.
            .background {
                Button("") { mode = mode == .dark ? .light : .dark }.keyboardShortcut("d", modifiers: .command)
                Button("") { if dots.count < 3 { dots.append(nextDot()) } }.keyboardShortcut("=", modifiers: .command)
                Button("") { if dots.count > 1 { dots.removeLast() } }.keyboardShortcut("-", modifiers: .command)
            }
            .onExitCommand { NSApp.keyWindow?.performClose(nil) }
    }

    private var content: some View {
        let palette = ThemeGenerator.palette(recipe)
        return HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Pick colours").font(.headline)
                ColorPad(dots: $dots, lightness: mode == .dark ? 0.72 : 0.62)
                    .frame(height: 210)
                HStack {
                    Button { if dots.count < 3 { dots.append(nextDot()) } } label: { Label("Add colour", systemImage: "plus.circle") }.help("Add a colour (⌘=)")
                        .disabled(dots.count >= 3)
                    Button { if dots.count > 1 { dots.removeLast() } } label: { Label("Remove", systemImage: "minus.circle") }
                        .disabled(dots.count <= 1)
                    Spacer()
                    Button("Shuffle") { shuffle() }
                        .keyboardShortcut("r", modifiers: .command)
                        .help("Shuffle (⌘R)")
                }
                .buttonStyle(.borderless)
                Text("Drag the big dot for the accent. Extra dots tint the background and pull nearby colours their way.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

                Picker("Mode (⌘D)", selection: $mode) {
                    Text("Dark").tag(ThemeRecipe.Mode.dark)
                    Text("Light").tag(ThemeRecipe.Mode.light)
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Intensity").font(.subheadline)
                    HStack {
                        Image(systemName: "circle").foregroundStyle(.secondary)
                        Slider(value: $intensity, in: 0...1)
                        Image(systemName: "circle.fill").foregroundStyle(Color(palette.accent))
                    }
                }

                dropZone

                Spacer()
            }
            .frame(width: 330)

            VStack(alignment: .leading, spacing: 12) {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
                PreviewPane(palette: palette, name: name)
                    .frame(height: 230)
                swatchRows(palette)
                let warnings = ThemeCheck.warnings(palette)
                if !warnings.isEmpty {
                    ForEach(warnings, id: \.self) { w in
                        Label(w, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    }
                }
                DisclosureGroup("All colours", isExpanded: $showAdvanced) {
                    advanced(palette)
                }
                .font(.callout)
                Spacer()
                HStack {
                    Button("Open Themes Folder") { NSWorkspace.shared.open(model.userThemesDir) }
                        .buttonStyle(.link)
                    Spacer()
                    Button("Open in Studio") {
                        let r = recipe, bg = image
                        NSApp.keyWindow?.close()
                        AppDelegate.shared?.showStudio(.recipe(r, background: bg))
                    }
                    .help("Shape every colour in the Theme Studio, starting from these")
                    Button("Save") { save(apply: false) }
                        .keyboardShortcut("s", modifiers: .command)
                        .help("Save (⌘S)")
                    Button("Save & Apply") { save(apply: true) }
                        .keyboardShortcut(.defaultAction)
                        .help("Save and apply (⏎)")
                }
                if let saved { savedCode(saved.name, saved.code) }
                if let m = model.message { Text(m).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(22)
        .frame(minWidth: 780, minHeight: 560)
    }

    private func swatchRows(_ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(["background", "lighter_background", "selection", "muted", "foreground", "accent"], id: \.self) { k in
                    swatch(p, k, size: 26)
                }
            }
            HStack(spacing: 4) {
                ForEach((0..<16).map { "color\($0)" }, id: \.self) { k in swatch(p, k, size: 18) }
            }
        }
    }

    private func swatch(_ p: Palette, _ key: String, size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(Color(p.rgb(key)))
            .frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.15)))
            .help("\(key) \(p[key] ?? "")")
    }

    private func advanced(_ p: Palette) -> some View {
        let keys = ThemeGenerator.colors(recipe).map(\.0).filter { $0 != "mode" }
        return ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 4) {
                ForEach(keys, id: \.self) { k in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(Color(p.rgb(k))).frame(width: 14, height: 14)
                        Text(k).font(.caption)
                        Spacer()
                        Text(p[k] ?? "").font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
        }
        .frame(maxHeight: 150)
    }

    private var dropZone: some View {
        VStack(spacing: 6) {
            Image(systemName: "photo.on.rectangle.angled").font(.title2)
            Text("Drop an image to build a theme from it").font(.callout)
            HStack {
                Button("Choose Image…") { chooseImage() }
                    .keyboardShortcut("o", modifiers: .command)
                    .help("Choose an image (⌘O)")
                Button("Use My Wallpaper") { useWallpaper() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .help("Use the desktop picture (⇧⌘W)")
            }
            .controlSize(.small)
            if let image {
                HStack(spacing: 4) {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                    Text("Background: \(image.lastPathComponent)").lineLimit(1).truncationMode(.middle)
                    Button { self.image = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Save without this picture as the background")
                }
                .font(.caption)
            }
            Toggle("Keep following my wallpaper", isOn: Binding(get: { model.config.followWallpaper },
                                                                set: { v in model.updateConfig { $0.followWallpaper = v } }))
                .font(.caption)
                .help("Remake and apply a theme whenever the desktop picture changes (also in Settings → Appearance)")
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).strokeBorder(dropTargeted ? Color.accentColor : .secondary.opacity(0.4),
                                                                     style: StrokeStyle(lineWidth: 1.5, dash: [5])))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { fromImage(url) } }
            }
            return true
        }
    }

    /// After saving: the theme's share code, to paste in chat.
    private func savedCode(_ name: String, _ code: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Share code for “\(name)”").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Text(code)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                Button { model.copy(code, note: "Copied the share code for \(name)") } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .controlSize(.small)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
        }
    }

    // MARK: actions

    private func save(apply: Bool) {
        let r = recipe
        model.saveRecipe(r, background: image, apply: apply) { code in saved = (r.name, code) }
    }

    private func nextDot() -> OKLCH {
        let h = (dots.last?.h ?? 0) + 120
        return OKLCH(L: 0.72, C: 0.12, h: h.truncatingRemainder(dividingBy: 360))
    }

    private func shuffle() {
        let h = Double.random(in: 0..<360)
        dots = [OKLCH(L: 0.72, C: Double.random(in: 0.09...0.2), h: h)]
            + (dots.count > 1 ? [OKLCH(L: 0.7, C: Double.random(in: 0.05...0.15), h: (h + Double.random(in: 90...200)).truncatingRemainder(dividingBy: 360))] : [])
            + (dots.count > 2 ? [OKLCH(L: 0.7, C: Double.random(in: 0.05...0.15), h: (h + Double.random(in: 200...300)).truncatingRemainder(dividingBy: 360))] : [])
        intensity = Double.random(in: 0.15...0.7)
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { fromImage(url) }
    }

    private func useWallpaper() {
        guard let url = WallpaperWatcher.currentURL() else {
            model.flash("No wallpaper to use: \(DesktopPicture.unknownMessage).")
            return
        }
        fromImage(url)
    }

    private func fromImage(_ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            let base = url.deletingPathExtension().lastPathComponent
            guard let analysis = WallpaperTheme.analyze(pixels: Thumbnails.pixels(url)) else { return }
            let r = WallpaperTheme.recipe(analysis, name: Theme.prettify(base))
            DispatchQueue.main.async {
                var d = [r.accent.oklch]
                if let s = r.secondary { d.append(s.oklch) }
                if let t = r.tertiary { d.append(t.oklch) }
                dots = d.map { OKLCH(L: 0.72, C: min(PadImage.maxChroma, max(PadImage.minChroma, $0.C)), h: $0.h) }
                mode = r.mode
                intensity = r.intensity
                name = r.name
                image = url
            }
        }
    }
}

/// The hue × chroma pad. x = hue (0–360°), y = chroma (vivid at the top).
@MainActor
struct ColorPad: View {
    @Binding var dots: [OKLCH]
    var lightness: Double
    @State private var image: NSImage?
    @State private var imageL: Double = -1

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high)
                } else {
                    Color.gray.opacity(0.2)
                }
                ForEach(Array(dots.enumerated()), id: \.offset) { i, dot in
                    let big = i == 0
                    Circle()
                        .fill(Color(RGB(oklch: dot)))
                        .frame(width: big ? 30 : 22, height: big ? 30 : 22)
                        .overlay(Circle().strokeBorder(.white, lineWidth: big ? 3 : 2.5))
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                        .position(point(for: dot, in: geo.size))
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("pad")).onChanged { v in
                            if i < dots.count { dots[i] = value(at: v.location, in: geo.size) }
                        })
                }
            }
            .coordinateSpace(name: "pad")
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .named("pad")) { loc in
                dots[0] = value(at: loc, in: geo.size)
            }
        }
        .onAppear(perform: render)
        .onChange(of: lightness) { _, _ in render() }
    }

    private func render() {
        guard imageL != lightness else { return }
        let l = lightness
        imageL = l
        DispatchQueue.global(qos: .userInitiated).async {
            let img = PadImage.image(lightness: l)
            DispatchQueue.main.async { if imageL == l { image = img } }
        }
    }

    private func point(for c: OKLCH, in size: CGSize) -> CGPoint {
        let x = c.h / 360 * size.width
        let t = (PadImage.maxChroma - min(PadImage.maxChroma, max(PadImage.minChroma, c.C))) / (PadImage.maxChroma - PadImage.minChroma)
        return CGPoint(x: x, y: t * size.height)
    }

    private func value(at p: CGPoint, in size: CGSize) -> OKLCH {
        let x = max(0, min(size.width - 0.001, p.x))
        let y = max(0, min(size.height, p.y))
        let chroma = PadImage.maxChroma - (PadImage.maxChroma - PadImage.minChroma) * Double(y / max(1, size.height))
        return OKLCH(L: lightness, C: chroma, h: 360 * Double(x / max(1, size.width)))
    }
}
#endif
