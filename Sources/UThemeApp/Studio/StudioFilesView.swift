#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// "What will my apps get?" (docs/STUDIO.md, per-integration preview): for each
/// integration, the files it would write for the draft, rendered read-only from the real
/// templates (`Engine.studioFiles`), with diffs against what's live now and against the
/// theme as last saved. Lines that hold the selected colour are marked. Nothing is
/// applied; a style choice here is a preview and never changes config.toml.
@MainActor
struct StudioFilesView: View {
    @ObservedObject var studio: StudioModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                CentrePicker(studio: studio)
                Toggle("All integrations", isOn: $studio.filesEveryAdapter)
                    .toggleStyle(.checkbox)
                    .help("Also show integrations that are off or not installed")
                Spacer()
                if studio.filesLoading { ProgressView().controlSize(.small) }
                Text("Read-only · nothing is applied").font(.caption).foregroundStyle(.secondary)
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 7)
            Divider()
            if let err = studio.filesError {
                Text("Couldn't render the files: \(err)").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if studio.files.isEmpty {
                VStack(spacing: 8) {
                    if studio.filesLoading {
                        ProgressView()
                    } else {
                        Text("No integrations are on.").font(.callout)
                        Button("Show all integrations") { studio.filesEveryAdapter = true }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 210)
                    Divider()
                    if let item = studio.files.first(where: { $0.adapter == studio.filesAdapter }) {
                        IntegrationFilesDetail(studio: studio, item: item)
                    } else {
                        Spacer()
                    }
                }
            }
        }
    }

    private var list: some View {
        List(selection: $studio.filesAdapter) {
            ForEach(studio.files) { item in
                HStack(spacing: 6) {
                    Circle().fill(item.enabled ? Color.green : Color.secondary.opacity(0.35)).frame(width: 6, height: 6)
                    Text(item.name).lineLimit(1)
                    Spacer(minLength: 0)
                    if let s = item.style, item.styles.count > 1 {
                        Text(s).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Capsule().strokeBorder(.secondary.opacity(0.4)))
                    }
                    if item.problem != nil {
                        Image(systemName: "minus.circle").foregroundStyle(.tertiary).help(item.problem ?? "")
                    } else {
                        Text("\(item.files.count)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                            .help("\(item.files.count) file\(item.files.count == 1 ? "" : "s")")
                    }
                }
                .tag(item.adapter)
            }
        }
        .listStyle(.sidebar)
    }
}

/// One integration: its style toggle, notes, changes and reloads, and each file.
@MainActor
struct IntegrationFilesDetail: View {
    @ObservedObject var studio: StudioModel
    let item: StudioIntegration
    @AppStorage("studioFilesMode") private var mode = FileMode.rendered

    enum FileMode: String, CaseIterable, Identifiable {
        case rendered = "Rendered", saved = "vs. saved", live = "vs. live now"
        var id: String { rawValue }
        var help: String {
            switch self {
            case .rendered: return "The whole file as the integration would write it"
            case .saved: return "What your edits change, against the theme as last saved"
            case .live: return "Against the file in ~/.local/share/utheme/current now (the theme that's applied)"
            }
        }
    }

    var body: some View {
        let key = studio.selectedKey
        let color = studio.color(key)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.name).font(.title3.weight(.semibold))
                    Text(item.enabled ? "on" : "off").font(.caption).foregroundStyle(item.enabled ? .green : .secondary)
                    Spacer()
                    Picker("", selection: $mode) {
                        ForEach(FileMode.allCases) { Text($0.rawValue).tag($0).help($0.help) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .controlSize(.small)
                }
                if item.styles.count > 1 { styleRow }
                if let problem = item.problem {
                    Label(problem, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(item.notes, id: \.self) { n in
                    Label(n, systemImage: n.hasPrefix("using the theme's own") ? "doc.badge.gearshape" : "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                        .help(n.hasPrefix("using the theme's own") ? "The theme folder has its own file for this app, used verbatim instead of the template (unsafe lines dropped)" : "")
                }
                ForEach(item.files) { f in
                    FileBlock(file: f, mode: mode, key: key, color: color)
                }
                if !item.changes.isEmpty || !item.reloads.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ALSO, WHEN APPLIED").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(item.changes, id: \.self) { Text("• " + $0).font(.caption) }
                        ForEach(item.reloads, id: \.self) { Text("↻ " + $0).font(.caption) }
                    }
                    .textSelection(.enabled)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var styleRow: some View {
        HStack(spacing: 8) {
            Text("Colour style").font(.caption)
            Picker("", selection: Binding(get: { item.style ?? "" },
                                          set: { studio.previewStyle(item.adapter, $0 == item.configuredStyle ? nil : $0) })) {
                ForEach(item.styles, id: \.id) { s in
                    Text(s.id + (s.id == item.configuredStyle ? " (your setting)" : "")).tag(s.id)
                }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .controlSize(.small)
            if let s = item.styles.first(where: { $0.id == item.style }) {
                Text(s.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    .help(s.summary)
            }
        }
        .help("Preview only. `utheme style \(item.adapter) <style>` or Settings changes the setting.")
    }
}

/// One rendered file in the chosen view, with lines holding the selected colour marked.
struct FileBlock: View {
    let file: StudioFile
    let mode: IntegrationFilesDetail.FileMode
    let key: String
    let color: RGB?
    @State private var expanded = false

    static let maxLines = 400

    var body: some View {
        let lines = shownLines
        let marks = Set(mode == .rendered ? (color.map(file.lines(containing:)) ?? []) : [])
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                Text(file.path).font(.system(size: 12, weight: .semibold, design: .monospaced))
                Spacer()
                if mode == .rendered, let color, !marks.isEmpty {
                    Swatch(color: color, size: 10)
                    Text("\(marks.count) line\(marks.count == 1 ? "" : "s") with \(key)").font(.caption2).foregroundStyle(.secondary)
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.text, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless)
                .help("Copy the rendered file")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.quaternary.opacity(0.6))
            Divider()
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary).padding(10)
            } else {
                let visible = expanded ? lines : Array(lines.prefix(Self.maxLines))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { i, line in
                        lineView(line, marked: marks.contains(i))
                    }
                }
                .padding(.vertical, 6)
                .textSelection(.enabled)
                if lines.count > Self.maxLines && !expanded {
                    Button("Show all \(lines.count) lines") { expanded = true }
                        .buttonStyle(.link).font(.caption).padding(8)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var shownLines: [String] {
        let text: String?
        switch mode {
        case .rendered: text = file.text
        case .saved: text = file.saved.flatMap { $0.isEmpty ? nil : $0 }
        case .live: text = file.live.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let text else { return [] }
        var l = text.components(separatedBy: "\n")
        if l.last == "" { l.removeLast() }
        return l
    }

    private var message: String? {
        switch mode {
        case .rendered: return file.text.isEmpty ? "(empty file)" : nil
        case .saved:
            guard let s = file.saved else { return "This draft has never been saved, so there's nothing to compare with." }
            return s.isEmpty ? "Your edits don't change this file." : nil
        case .live:
            guard let l = file.live else { return "Nothing live for this file: it hasn't been applied yet." }
            return l.isEmpty ? "Same as what's live now." : nil
        }
    }

    @ViewBuilder private func lineView(_ line: String, marked: Bool) -> some View {
        let diff = mode != .rendered
        let tint: Color = diff && line.hasPrefix("+") ? .green.opacity(0.16)
            : diff && line.hasPrefix("-") ? .red.opacity(0.16)
            : marked ? .yellow.opacity(0.22) : .clear
        Text(line.isEmpty ? " " : line)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(diff && line.hasPrefix("  …") ? .secondary : .primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint)
            .overlay(alignment: .leading) {
                if marked { Rectangle().fill(Color.yellow).frame(width: 3) }
            }
    }
}
#endif
