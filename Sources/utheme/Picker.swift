import Foundation
import UThemeKit

/// `utheme pick`: the picker in the terminal. Same folders and keys as the app:
/// j/k or arrows move, l/⏎ opens a folder, h/esc goes back, / searches, tab cycles
/// all/dark/light, ⏎ applies and quits, space applies and stays, q quits.
final class TerminalPicker {
    private enum Row {
        case folder(ThemeFolder, Int)
        case theme(Theme)
    }

    private enum Mode: String, CaseIterable { case all = "All", dark = "Dark", light = "Light" }

    private let engine: Engine
    private var query = ""
    private var searching = false
    private var mode = Mode.all
    private var folder: String?
    private var cursor = 0
    private var top = 0
    private var status = ""
    private var saved = termios()

    init(engine: Engine) { self.engine = engine }

    // MARK: - rows

    private func matches(_ t: Theme) -> Bool {
        switch mode {
        case .all: return true
        case .dark: return !t.isLight
        case .light: return t.isLight
        }
    }

    private var rows: [Row] {
        let installed = engine.installedThemes
        let byID = Dictionary(installed.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if !query.isEmpty {
            let hits = Set(engine.library.search(query).map(\.id))
            return installed.filter { hits.contains($0.id) && matches($0) }.map(Row.theme)
        }
        if let name = folder, let f = engine.config.folders.first(where: { $0.name == name }) {
            return f.themes.compactMap { byID[$0] }.filter(matches).map(Row.theme)
        }
        let filed = Set(engine.config.folders.flatMap(\.themes))
        let folders = engine.config.folders.map { f in
            Row.folder(f, f.themes.compactMap { byID[$0] }.filter(matches).count)
        }
        return folders + installed.filter { !filed.contains($0.id) && matches($0) }.map(Row.theme)
    }

    // MARK: - run

    /// Returns the theme to apply on exit (⏎), or nil (q).
    func run() throws -> Theme? {
        guard isatty(STDIN_FILENO) != 0, isatty(STDOUT_FILENO) != 0 else {
            throw CLIError("`utheme pick` needs a terminal; use `utheme set <theme>` in scripts")
        }
        if let cur = engine.state.current {
            let filed = engine.config.folder(of: cur)
            folder = filed?.name
            cursor = rows.firstIndex { if case .theme(let t) = $0 { return t.id == cur }; return false } ?? 0
        }
        enterRaw()
        defer { leaveRaw() }
        while true {
            draw()
            guard let key = readKey() else { continue }
            if let result = try handle(key) { return result.theme }
        }
    }

    private struct Exit { var theme: Theme? }

    private func handle(_ key: Key) throws -> Exit? {
        let list = rows
        if searching {
            switch key {
            case .esc: query = ""; searching = false; cursor = 0
            case .enter: searching = false
            case .backspace: if !query.isEmpty { query.removeLast() }; cursor = 0
            case .up: move(-1, list.count)
            case .down: move(1, list.count)
            case .char(let c): query.append(c); cursor = 0
            default: break
            }
            return nil
        }
        switch key {
        case .char("q"), .ctrlC: return Exit(theme: nil)
        case .esc, .char("h"), .left, .backspace:
            if !query.isEmpty { query = ""; cursor = 0 }
            else if let f = folder { leave(f) }
            else if key == .esc { return Exit(theme: nil) }  // esc at the top closes, like the app
        case .char("j"), .down: move(1, list.count)
        case .char("k"), .up: move(-1, list.count)
        case .char("g"): cursor = 0
        case .char("G"): cursor = max(0, list.count - 1)
        case .ctrlD: move(10, list.count)
        case .ctrlU: move(-10, list.count)
        case .char("/"): searching = true; query = ""
        case .tab:
            let all = Mode.allCases
            mode = all[((all.firstIndex(of: mode) ?? 0) + 1) % all.count]
            cursor = min(cursor, max(0, rows.count - 1))
        case .char("l"), .right, .enter, .char(" "):
            guard cursor < list.count else { break }
            switch list[cursor] {
            case .folder(let f, _):
                folder = f.name
                cursor = 0
                top = 0
            case .theme(let t):
                if key == .char(" ") {
                    let r = try engine.apply(t.id)
                    let bad = r.failures.count
                    status = "✓ \(t.name)" + (bad == 0 ? "" : " (\(bad) couldn't be themed; see `utheme current --json`)")
                } else if key == .enter {
                    return Exit(theme: t)
                }
            }
        default: break
        }
        return nil
    }

    private func leave(_ name: String) {
        folder = nil
        cursor = rows.firstIndex { if case .folder(let f, _) = $0 { return f.name == name }; return false } ?? 0
    }

    private func move(_ d: Int, _ count: Int) {
        guard count > 0 else { cursor = 0; return }
        cursor = max(0, min(count - 1, cursor + d))
    }

    // MARK: - drawing

    private func size() -> (rows: Int, cols: Int) {
        var ws = winsize()
        #if os(macOS)
        if ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0, ws.ws_row > 0 { return (Int(ws.ws_row), Int(ws.ws_col)) }
        #else
        if ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &ws) == 0, ws.ws_row > 0 { return (Int(ws.ws_row), Int(ws.ws_col)) }
        #endif
        return (24, 80)
    }

    private func draw() {
        let (h, w) = size()
        let list = rows
        cursor = min(cursor, max(0, list.count - 1))
        var out = "\u{1b}[H\u{1b}[2J"
        func line(_ s: String) { out += s + "\u{1b}[K\r\n" }

        let place = folder.map { "utheme › \($0)" } ?? "utheme"
        let modes = Mode.allCases.map { $0 == mode ? bold("[\($0.rawValue)]") : dim($0.rawValue) }.joined(separator: " ")
        line(bold(place) + "   " + modes)
        if searching || !query.isEmpty {
            line("/" + query + (searching ? "█" : ""))
        } else {
            line(dim("/ search · tab all/dark/light"))
        }

        let previewLines = 4
        let listHeight = max(3, h - 2 - previewLines - 2)
        if cursor < top { top = cursor }
        if cursor >= top + listHeight { top = cursor - listHeight + 1 }
        let cur = engine.state.current
        let favs = Set(engine.config.favorites)
        for i in 0..<listHeight {
            let idx = top + i
            guard idx < list.count else {
                line(idx == 0 ? dim(query.isEmpty ? "  nothing here" : "  no theme matches “\(query)”") : "")
                continue
            }
            let sel = idx == cursor
            let pointer = sel ? paint("❯", "36") : " "
            switch list[idx] {
            case .folder(let f, let n):
                let count = mode == .all ? "\(f.themes.count)" : "\(n)/\(f.themes.count)"
                let name = sel ? bold(f.name) : f.name
                line("\(pointer) 📁 \(name) \(dim("(\(count))"))")
            case .theme(let t):
                let p = t.palette
                let mark = t.id == cur ? paint("●", "32") : " "
                let star = favs.contains(t.id) ? "★" : " "
                let chips = p.swatches.map { swatch($0, width: 1) }.joined()
                let name = t.name.padding(toLength: min(26, max(10, w - 30)), withPad: " ", startingAt: 0)
                line("\(pointer)\(mark)\(star)\(swatch(p.background))\(chips) \(sel ? bold(name) : name) \(dim(p.mode))")
            }
        }

        line(dim(String(repeating: "─", count: min(w, 80))))
        if cursor < list.count, case .theme(let t) = list[cursor] {
            for l in previewRows(t) { line(l) }
        } else {
            for _ in 0..<3 { line("") }
        }
        let help = folder == nil
            ? "j/k move · ⏎ apply & quit · space apply · l open folder · q quit"
            : "j/k move · ⏎ apply & quit · space apply · h back · q quit"
        line(status.isEmpty ? dim(help) : paint(status, "32") + dim("   " + help))
        print(out, terminator: "")
        fflush(stdout)
    }

    private func previewRows(_ t: Theme) -> [String] {
        let p = t.palette
        let bg = p.background
        func on(_ s: String, _ c: RGB) -> String { "\u{1b}[38;2;\(c.r);\(c.g);\(c.b)m\(s)" }
        let rows = [
            on("  ~/project ", p.rgb("blue")) + on("main ", p.rgb("magenta")) + on("❯ ", p.rgb("green")) + on("make test", p.foreground),
            on("  ✓ 42 passed  ", p.rgb("green")) + on("! 1 warning  ", p.rgb("yellow")) + on("✗ 0 failed", p.rgb("red")),
            on("  let ", p.rgb("magenta")) + on("theme", p.foreground) + on(" = ", p.rgb("cyan")) + on("\"\(t.name)\"", p.rgb("green")),
        ]
        guard useColor else { return [t.name, "", ""] }
        return rows.map { "\u{1b}[48;2;\(bg.r);\(bg.g);\(bg.b)m\($0)\u{1b}[K\u{1b}[0m" }
    }

    // MARK: - terminal

    private func enterRaw() {
        tcgetattr(STDIN_FILENO, &saved)
        var raw = saved
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        print("\u{1b}[?1049h\u{1b}[?25l", terminator: "")
        fflush(stdout)
    }

    private func leaveRaw() {
        print("\u{1b}[?25h\u{1b}[?1049l", terminator: "")
        fflush(stdout)
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &saved)
    }

    private enum Key: Equatable {
        case char(Character), up, down, left, right, enter, esc, tab, backspace, ctrlC, ctrlD, ctrlU
    }

    private func readByte(timeoutMs: Int32? = nil) -> UInt8? {
        if let t = timeoutMs {
            var fds = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            guard poll(&fds, 1, t) > 0 else { return nil }
        }
        var b: UInt8 = 0
        return read(STDIN_FILENO, &b, 1) == 1 ? b : nil
    }

    private func readKey() -> Key? {
        guard let b = readByte() else { return nil }
        switch b {
        case 3: return .ctrlC
        case 4: return .ctrlD
        case 21: return .ctrlU
        case 9: return .tab
        case 13, 10: return .enter
        case 127, 8: return .backspace
        case 14: return .down   // ctrl-n
        case 16: return .up     // ctrl-p
        case 27:
            guard let b2 = readByte(timeoutMs: 30) else { return .esc }
            guard b2 == UInt8(ascii: "["), let b3 = readByte(timeoutMs: 30) else { return .esc }
            switch b3 {
            case UInt8(ascii: "A"): return .up
            case UInt8(ascii: "B"): return .down
            case UInt8(ascii: "C"): return .right
            case UInt8(ascii: "D"): return .left
            default: return nil
            }
        default:
            // UTF-8: gather continuation bytes so typed accents search properly.
            var bytes = [b]
            let extra = b >= 0xF0 ? 3 : b >= 0xE0 ? 2 : b >= 0xC0 ? 1 : 0
            for _ in 0..<extra { if let c = readByte(timeoutMs: 30) { bytes.append(c) } }
            guard let s = String(bytes: bytes, encoding: .utf8), let c = s.first, !c.isNewline else { return nil }
            return .char(c)
        }
    }
}
