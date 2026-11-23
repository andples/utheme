#if os(macOS)
import SwiftUI

/// One line of the `?` sheet: its keys (each drawn as a keycap) and what they do. A key
/// written in lower case words ("drag") is drawn as plain text, not a cap.
struct KeyRow {
    let keys: [String]
    let what: String
    init(_ keys: [String], _ what: String) { self.keys = keys; self.what = what }
}

struct KeyGroup {
    let title: String
    let rows: [KeyRow]
    init(_ title: String, _ rows: [KeyRow]) { self.title = title; self.rows = rows }
}

/// Every key the picker and the large previews take, grouped for the `?` sheet. The key
/// monitors are `PickerState.handle` / `handlePreview` and `StoreModel.handle`.
enum KeyHelp {
    static let picker: [KeyGroup] = [
        KeyGroup("Move", [
            KeyRow(["hjkl", "←↓↑→"], "move"),
            KeyRow(["g", "G"], "first / last"),
            KeyRow(["⌃D", "⌃U"], "down / up 3 rows"),
            KeyRow(["/", "⌘F"], "search"),
            KeyRow(["⇥"], "all / dark / light"),
        ]),
        KeyGroup("Apply & preview", [
            KeyRow(["⏎", "space"], "apply · open a folder"),
            KeyRow(["p"], "large preview"),
            KeyRow(["t"], "try for 10 seconds"),
            KeyRow(["s"], "random theme"),
            KeyRow(["]", "["], "next / previous"),
            KeyRow(["u", "⌘Z"], "undo"),
            KeyRow(["L"], "code preview language"),
            KeyRow(["⌘P"], "detail column on / off"),
        ]),
        KeyGroup("Organise", [
            KeyRow(["f"], "favourite"),
            KeyRow(["drag"], "onto a theme: new folder"),
            KeyRow(["o"], "open / close a folder"),
            KeyRow(["r"], "rename the folder"),
            KeyRow(["x"], "take out of its folder"),
            KeyRow(["X"], "ungroup the folder"),
            KeyRow(["c", "⌘C"], "copy share code"),
            KeyRow(["⌘E"], "edit in the Theme Studio"),
            KeyRow(["w"], "theme from wallpaper"),
            KeyRow(["W"], "follow wallpaper on / off"),
            KeyRow(["A"], "auto light / dark on / off"),
        ]),
        KeyGroup("Windows", [
            KeyRow([",", "⌘,"], "settings"),
            KeyRow(["⌘1–5"], "a settings page"),
            KeyRow(["+", "⌘I"], "the Theme Store"),
            KeyRow(["n", "⌘N"], "make your own"),
            KeyRow(["?"], "these keys"),
            KeyRow(["esc", "⌫"], "back out of a folder"),
            KeyRow(["esc", "q", "⌘W"], "close"),
            KeyRow(["⌘Q"], "quit"),
        ]),
    ]

    static let pickerNote = "Anywhere: ⌃⌘T opens the picker, ⌃⌘] / ⌃⌘[ next / previous theme."

    /// The theme arc's keys (Arc/ArcState.handle).
    static let arc: [KeyGroup] = [
        KeyGroup("Move", [
            KeyRow(["←", "→", "h", "l"], "previous / next theme"),
            KeyRow(["scroll", "swipe"], "turn the arc"),
            KeyRow(["H", "L"], "5 back / on"),
            KeyRow(["g", "G"], "first / last"),
            KeyRow(["s"], "a random theme"),
            KeyRow(["⇥"], "all / favourites"),
        ]),
        KeyGroup("Apply & preview", [
            KeyRow(["⏎", "space", "click"], "apply"),
            KeyRow(["p"], "large preview"),
            KeyRow(["t"], "try for 10 seconds"),
            KeyRow(["f"], "favourite"),
            KeyRow(["u", "⌘Z"], "undo"),
        ]),
        KeyGroup("Windows", [
            KeyRow(["?"], "these keys"),
            KeyRow(["esc", "q", "⌘W"], "close"),
        ]),
    ]

    /// The large preview's keys; the Store's has no code language and copies a share code.
    static func preview(store: Bool) -> [KeyGroup] {
        [
            KeyGroup("Move", [
                KeyRow(["←", "→", "h", "l"], "previous / next theme"),
                KeyRow(["↑", "↓", "k", "j"], "previous / next page"),
                KeyRow(["1", "2", "3"], "desktop · terminal · editor"),
            ]),
            KeyGroup("Apply & preview", [
                KeyRow(["⏎", "space"], "apply this theme"),
                KeyRow(["t"], "try for 10 seconds"),
                KeyRow(["s"], "a random theme"),
            ] + (store ? [KeyRow(["⌘C"], "copy share code")]
                       : [KeyRow(["L"], "code preview language"), KeyRow(["⌘Z"], "undo")])),
            KeyGroup("Windows", [
                KeyRow(["?"], "these keys"),
                KeyRow(["esc", "p", "q"], store ? "back to the Store" : "back to the picker"),
            ] + (store ? [] : [KeyRow(["⌘W"], "close the picker"), KeyRow(["⌘Q"], "quit")])),
        ]
    }
}

/// The `?` sheet: the keys in groups, in up to three columns that drop to two or one when
/// the space is narrow, scrolling only if it still doesn't fit. Never bigger than the space
/// it's shown in (the picker panel, or the whole screen in the large preview). A click
/// outside the card closes it; the key monitors close it on ? or esc (any key, really).
struct KeySheet: View {
    let groups: [KeyGroup]
    var note: String?
    /// Full-screen (the large preview): bigger type, a darker backdrop over the scene.
    var large = false
    var onDismiss: () -> Void = {}

    private var s: CGFloat { large ? 1.25 : 1 }
    private var margin: CGFloat { large ? 48 : 16 }
    private var columnWidth: CGFloat { 236 * s }
    private var spacing: CGFloat { 22 * s }
    private var padding: CGFloat { 18 * s }

    var body: some View {
        GeometryReader { geo in
            let room = CGSize(width: max(0, geo.size.width - margin * 2), height: max(0, geo.size.height - margin * 2))
            let n = columnCount(for: room.width)
            ZStack {
                backdrop
                // One column on a narrow space: as wide as there's room for.
                card(columns: n, width: n == 1 ? min(columnWidth, room.width - padding * 2) : columnWidth)
                    .frame(maxWidth: room.width, maxHeight: room.height)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var backdrop: some View {
        Group {
            if large { Rectangle().fill(.black.opacity(0.4)) } else { Rectangle().fill(.ultraThinMaterial) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Close the keys")
    }

    /// As many columns as fit (at most 3, at most one per group).
    private func columnCount(for width: CGFloat) -> Int {
        let inner = width - padding * 2
        let fit = Int((inner + spacing) / (columnWidth + spacing))
        return max(1, min(3, groups.count, fit))
    }

    private func card(columns n: Int, width: CGFloat) -> some View {
        // Exactly as wide as its columns, so the card hugs them on a big screen.
        let contentWidth = CGFloat(n) * width + CGFloat(n - 1) * spacing
        let body = VStack(alignment: .leading, spacing: 12 * s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Keys").font(.system(size: 15 * s, weight: .semibold))
                Spacer(minLength: 16)
                HStack(spacing: 4) {
                    Cap("?", s: s * 0.92)
                    Text("or").foregroundStyle(.tertiary)
                    Cap("esc", s: s * 0.92)
                    Text("to close").foregroundStyle(.tertiary)
                }
                .font(.system(size: 10.5 * s))
            }
            HStack(alignment: .top, spacing: spacing) {
                ForEach(Array(Self.split(groups, into: n).enumerated()), id: \.offset) { _, column in
                    VStack(alignment: .leading, spacing: 14 * s) {
                        ForEach(column, id: \.title) { group($0) }
                    }
                    .frame(width: width, alignment: .leading)
                }
            }
            if let note {
                Text(note).font(.system(size: 10.5 * s)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: contentWidth, alignment: .leading)
        .padding(padding)

        return ViewThatFits(in: .vertical) {
            body
            ScrollView(.vertical) { body }.scrollIndicators(.visible)
        }
        .background(RoundedRectangle(cornerRadius: 14 * s, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 14 * s, style: .continuous).strokeBorder(.primary.opacity(0.12)))
        .clipShape(RoundedRectangle(cornerRadius: 14 * s, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 24 * s, y: 10 * s)
    }

    private func group(_ g: KeyGroup) -> some View {
        VStack(alignment: .leading, spacing: 5 * s) {
            Text(g.title.uppercased())
                .font(.system(size: 9.5 * s, weight: .semibold)).tracking(0.4)
                .foregroundStyle(.secondary)
            ForEach(g.rows, id: \.what) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8 * s) {
                    HStack(spacing: 3 * s) {
                        ForEach(row.keys, id: \.self) { k in
                            if k == "drag" { Text("drag").font(.system(size: 11 * s)).foregroundStyle(.secondary) }
                            else { Cap(k, s: s) }
                        }
                    }
                    .frame(width: 84 * s, alignment: .leading)
                    Text(row.what).font(.system(size: 11.5 * s))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Groups in order into `n` columns, as even in height as the order allows.
    static func split(_ groups: [KeyGroup], into n: Int) -> [[KeyGroup]] {
        guard n > 1 else { return [groups] }
        let weight = groups.map { $0.rows.count + 2 }   // the title counts as a little more
        let total = weight.reduce(0, +)
        var out: [[KeyGroup]] = [[]]
        var acc = 0
        for (g, w) in zip(groups, weight) {
            let target = total * out.count / n
            // Start the next column when this group would overshoot more than it fills.
            if !out[out.count - 1].isEmpty, out.count < n, acc + w / 2 > target { out.append([]) }
            out[out.count - 1].append(g)
            acc += w
        }
        return out
    }
}

/// A keycap: the key in a small raised rounded box.
private struct Cap: View {
    let key: String
    var s: CGFloat = 1
    init(_ key: String, s: CGFloat = 1) { self.key = key; self.s = s }

    var body: some View {
        Text(key)
            .font(.system(size: 10.5 * s, weight: .medium, design: .rounded))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5 * s)
            .frame(minWidth: 19 * s, minHeight: 17 * s)
            .background(
                RoundedRectangle(cornerRadius: 4.5 * s, style: .continuous)
                    .fill(.primary.opacity(0.07))
                    .shadow(color: .black.opacity(0.18), radius: 0, y: 1)
            )
            .overlay(RoundedRectangle(cornerRadius: 4.5 * s, style: .continuous).strokeBorder(.primary.opacity(0.2), lineWidth: 0.5))
    }
}
#endif
