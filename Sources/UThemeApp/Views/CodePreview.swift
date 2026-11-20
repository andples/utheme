#if os(macOS)
import SwiftUI
import UThemeKit

/// The languages the detail column's code preview can show. The choice is remembered
/// (Settings → General, or L in the picker).
enum PreviewLanguage: String, CaseIterable, Identifiable {
    case swift = "Swift", rust = "Rust", python = "Python", typescript = "TypeScript", shell = "Shell"
    var id: String { rawValue }

    static let defaultsKey = "previewLanguage"
    static var saved: PreviewLanguage {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(PreviewLanguage.init(rawValue:)) ?? .swift
    }

    var next: PreviewLanguage {
        let all = Self.allCases
        return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
    }

    var file: String {
        switch self {
        case .swift: return "Greeter.swift"
        case .rust: return "greeter.rs"
        case .python: return "greeter.py"
        case .typescript: return "greeter.ts"
        case .shell: return "greet.sh"
        }
    }

    fileprivate var comment: String { [.python, .shell].contains(self) ? "#" : "//" }

    fileprivate var keywords: Set<String> {
        switch self {
        case .swift: return ["struct", "let", "var", "func", "guard", "else", "return", "import", "extension", "static", "in"]
        case .rust: return ["struct", "impl", "fn", "let", "if", "return", "use", "pub", "mut", "for"]
        case .python: return ["class", "def", "return", "if", "not", "import", "from", "for", "in"]
        case .typescript: return ["export", "class", "const", "let", "return", "if", "import", "from", "function", "for", "of"]
        case .shell: return ["if", "then", "fi", "for", "in", "do", "done", "local", "return", "echo", "set"]
        }
    }

    fileprivate var constants: Set<String> { ["true", "false", "nil", "self", "None", "True", "False", "this", "null"] }

    /// Short on purpose: every line fits the column without clipping.
    var code: [String] {
        switch self {
        case .swift: return [
            "import SwiftUI", "", "// Says hi to the team", "struct Greeter {", "    let name: String",
            "    var count = 3", "", "    func greet() -> String {", "        guard count > 0 else {",
            "            return \"nobody\"", "        }", "        return \"Hi, \\(name)!\"", "    }", "}",
        ]
        case .rust: return [
            "use std::fmt;", "", "// Says hi to the team", "pub struct Greeter {", "    name: String,",
            "    count: u32,", "}", "", "impl Greeter {", "    fn greet(&self) -> String {",
            "        if self.count == 0 {", "            return \"nobody\".into();", "        }",
            "        format!(\"Hi, {}!\", self.name)",
        ]
        case .python: return [
            "from dataclasses import dataclass", "", "# Says hi to the team", "@dataclass", "class Greeter:",
            "    name: str", "    count: int = 3", "", "    def greet(self) -> str:", "        if not self.count:",
            "            return \"nobody\"", "        return f\"Hi, {self.name}!\"",
        ]
        case .typescript: return [
            "import { log } from \"./log\";", "", "// Says hi to the team", "export class Greeter {",
            "  count = 3;", "  name = \"utheme\";", "", "  greet(): string {", "    if (this.count === 0) {",
            "      return \"nobody\";", "    }", "    return `Hi, ${this.name}!`;", "  }", "}",
        ]
        case .shell: return [
            "#!/usr/bin/env bash", "# Says hi to the team", "set -euo pipefail", "", "name=\"utheme\"",
            "count=3", "", "greet() {", "  if [[ $count -eq 0 ]]; then", "    echo \"nobody\"; return",
            "  fi", "  echo \"Hi, $name!\"", "}",
        ]
        }
    }

    /// `code` and a few more lines, for the large preview's full-size editors.
    var longCode: [String] {
        switch self {
        case .swift: return code + [
            "", "extension Greeter {", "    // Greets everyone, one line each",
            "    static func greetAll(_ names: [String]) -> [String] {",
            "        names.map { Greeter(name: $0).greet() }", "    }", "",
            "    static let team = [\"Ada\", \"Linus\", \"Grace\"]", "}", "",
            "let greeter = Greeter(name: \"utheme\", count: 3)", "print(greeter.greet())",
        ]
        case .rust: return code + [
            "    }", "", "    // Greets everyone, one line each",
            "    pub fn greet_all(names: &[&str]) -> Vec<String> {",
            "        names.iter().map(|n| format!(\"Hi, {}!\", n)).collect()", "    }", "}", "",
            "impl fmt::Display for Greeter {", "    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {",
            "        write!(f, \"Greeter({})\", self.name)", "    }", "}",
        ]
        case .python: return code + [
            "", "    # Greets everyone, one line each", "    @staticmethod",
            "    def greet_all(names: list[str]) -> list[str]:", "        return [f\"Hi, {n}!\" for n in names]",
            "", "", "TEAM = [\"Ada\", \"Linus\", \"Grace\"]", "", "if __name__ == \"__main__\":",
            "    for line in Greeter.greet_all(TEAM):", "        print(line)",
        ]
        case .typescript: return code + [
            "", "// Greets everyone, one line each", "export function greetAll(names: string[]): string[] {",
            "  return names.map((n) => `Hi, ${n}!`);", "}", "", "const team = [\"Ada\", \"Linus\", \"Grace\"];",
            "for (const line of greetAll(team)) {", "  log(line);", "}",
        ]
        case .shell: return code + [
            "", "# Greets everyone, one line each", "greet_all() {", "  for n in \"$@\"; do",
            "    echo \"Hi, $n!\"", "  done", "}", "", "team=(Ada Linus Grace)", "greet",
            "greet_all \"${team[@]}\"",
        ]
        }
    }
}

/// A small editor painted in a palette: line numbers, git marks, a cursor line, an
/// inline warning, and code that uses the syntax colours integrations get.
@MainActor
struct CodePreview: View {
    let palette: Palette
    let language: PreviewLanguage
    var onNextLanguage: () -> Void

    private func c(_ key: String) -> Color { Color(palette.rgb(key)) }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            CodeLines(palette: palette, language: language)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(c("background"))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.35), radius: 9, y: 4)
        .animation(.easeInOut(duration: 0.18), value: palette)
        .accessibilityLabel("Code preview in \(language.rawValue)")
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                ForEach(["red", "yellow", "green"], id: \.self) { Circle().fill(c($0)).frame(width: 8, height: 8) }
            }
            Text(language.file)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(c("foreground"))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(c("background")))
            Spacer()
            Button(action: onNextLanguage) {
                HStack(spacing: 5) {
                    Text(language.rawValue).font(.system(size: 11, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    KeyHint("L")
                }
                .padding(.leading, 8).padding(.trailing, 5).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.09)))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .help("Preview language (L): \(PreviewLanguage.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        .padding(.leading, 10).padding(.trailing, 8)
        .frame(height: 30)
        .background(c("dark_background"))
        .overlay(alignment: .bottom) { Rectangle().fill(c("selection")).frame(height: 1) }
    }

}

/// The highlighted lines of a code sample: git marks, line numbers, a cursor line, an inline
/// warning, and code in the syntax colours integrations get. The detail column's preview
/// and the large preview's editors share it (sizes differ, colours don't).
@MainActor
struct CodeLines: View {
    let palette: Palette
    let language: PreviewLanguage
    /// The lines to show; the short sample by default.
    var lines: [String]?
    var fontSize: CGFloat = 11.5
    var lineHeight: CGFloat = 18
    var gutterWidth: CGFloat = 22
    /// The cursor line (0-based); four from the end by default.
    var cursorLine: Int?

    private func c(_ key: String) -> Color { Color(palette.rgb(key)) }

    var body: some View {
        let lines = self.lines ?? language.code
        let cursor = cursorLine ?? lines.count - 4
        let hint = lines.firstIndex { $0.contains("count") }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, src in
                HStack(spacing: 0) {
                    Rectangle().fill(mark(i, cursor: cursor)).frame(width: 2)
                    Text("\(i + 1)")
                        .foregroundColor(i == cursor ? c("foreground") : c("muted"))
                        .frame(width: gutterWidth, alignment: .trailing)
                        .padding(.trailing, gutterWidth * 0.45)
                    (tokens(src).reduce(Text("")) { $0 + $1 }
                     + (i == hint ? Text("  ● never read").italic().foregroundColor(c("yellow")) : Text("")))
                        .lineLimit(1)
                    if i == cursor {
                        Rectangle().fill(c("accent")).frame(width: 1.5, height: lineHeight * 0.78)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: fontSize, design: .monospaced))
                .frame(height: lineHeight)
                .background(i == cursor ? c("lighter_background") : .clear)
            }
            Spacer(minLength: 0)
        }
    }

    /// Git marks in the gutter: two added lines at the cursor, one changed comment.
    private func mark(_ i: Int, cursor: Int) -> Color {
        if i == cursor || i == cursor - 1 { return c("green") }
        if i == 2 || (language == .shell && i == 1) { return c("blue") }
        return .clear
    }

    /// Syntax colours the way editors map a palette: keywords magenta, functions blue,
    /// types yellow, strings green, numbers orange, constants cyan, comments muted.
    private func tokens(_ src: String) -> [Text] {
        var code = Substring(src), comment = Substring("")
        if let r = src.range(of: language.comment), !inString(src, before: r.lowerBound) {
            code = src[..<r.lowerBound]
            comment = src[r.lowerBound...]
        }
        var out: [Text] = []
        let parts = Self.split(String(code))
        for (i, t) in parts.enumerated() {
            let next = parts[(i + 1)...].first { !$0.allSatisfy(\.isWhitespace) } ?? ""
            let key: String
            if t.first == "\"" || t.first == "`" { key = "green" }
            else if t.allSatisfy(\.isNumber) { key = "orange" }
            else if language.keywords.contains(t) { key = "magenta" }
            else if language.constants.contains(t) { key = "cyan" }
            else if t.first?.isUppercase == true || ["str", "int", "u32", "string"].contains(t) { key = "yellow" }
            else if t.first?.isLetter == true, next == "(" || next == "!" { key = "blue" }
            else if ["@", "$", "#"].contains(t) { key = "red" }
            else { key = "foreground" }
            out.append(Text(t).foregroundColor(c(key)))
        }
        if !comment.isEmpty { out.append(Text(comment).foregroundColor(c("muted"))) }
        return out
    }

    private func inString(_ s: String, before idx: String.Index) -> Bool {
        s[..<idx].filter { $0 == "\"" || $0 == "`" }.count % 2 == 1
    }

    /// Strings, numbers, words, runs of spaces, and single other characters.
    static func split(_ s: String) -> [String] {
        var out: [String] = []
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            var j = s.index(after: i)
            if ch == "\"" || ch == "`" {
                while j < s.endIndex, s[j] != ch { if s[j] == "\\" { j = s.index(after: j) }; if j < s.endIndex { j = s.index(after: j) } }
                if j < s.endIndex { j = s.index(after: j) }
            } else if ch.isLetter || ch == "_" {
                while j < s.endIndex, s[j].isLetter || s[j].isNumber || s[j] == "_" { j = s.index(after: j) }
            } else if ch.isNumber {
                while j < s.endIndex, s[j].isNumber { j = s.index(after: j) }
            } else if ch.isWhitespace {
                while j < s.endIndex, s[j].isWhitespace { j = s.index(after: j) }
            }
            out.append(String(s[i..<j]))
            i = j
        }
        return out
    }
}

/// Apply, with the theme's colour chip (half background, half accent). The chip is the
/// progress: it spins while the theme is applied, then pops with a tick.
@MainActor
struct ApplyChipButton: View {
    let palette: Palette
    let isApplied: Bool
    let isApplying: Bool
    let action: () -> Void
    @State private var spin = false
    @State private var pop = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(LinearGradient(stops: [.init(color: Color(palette.background), location: 0.5),
                                                         .init(color: Color(palette.accent), location: 0.5)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1.5))
                        .rotationEffect(.degrees(spin ? 360 : 0))
                    if isApplied {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .black))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.8), radius: 1.5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 16, height: 16)
                .scaleEffect(pop ? 1.3 : 1)
                Text(isApplied ? "Applied" : isApplying ? "Applying…" : "Apply")
                    .font(.system(size: 13, weight: .semibold))
                    .contentTransition(.opacity)
                KeyHint("⏎")
            }
            .padding(.leading, 9).padding(.trailing, 12)
            .frame(height: 34)
            .foregroundStyle(isApplied ? Color.secondary : isApplying ? Color.white.opacity(0.8) : .white)
            .background(Capsule().fill(.white.opacity(isApplied ? 0 : isApplying ? 0.06 : 0.1)))
            .overlay(Capsule().strokeBorder(.white.opacity(isApplied ? 0.12 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isApplied || isApplying)
        .animation(.easeOut(duration: 0.2), value: isApplied)
        .animation(.easeOut(duration: 0.2), value: isApplying)
        .onChange(of: isApplying) { _, on in
            if on {
                withAnimation(.linear(duration: 0.7).repeatForever(autoreverses: false)) { spin = true }
            } else {
                withAnimation(.linear(duration: 0)) { spin = false }
            }
        }
        .onChange(of: isApplied) { _, done in
            guard done else { return }
            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) { pop = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { pop = false }
            }
        }
        .help(isApplied ? "This theme is on" : "Apply this theme (⏎)")
    }
}
#endif
