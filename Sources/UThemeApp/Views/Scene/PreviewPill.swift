#if os(macOS)
import SwiftUI
import UThemeKit

/// The large preview's floating controls: ‹ theme › with the page name (and on the desktop
/// page, the macOS accent utheme will pick), Apply (⏎ or space) and esc (or P).
struct PreviewPill: View {
    let scene: ScenePalette
    let themeName: String
    let page: ScenePage
    var isApplied = false
    var isApplying = false
    var onPrevious: () -> Void = {}
    var onNext: () -> Void = {}
    var onApply: () -> Void = {}
    var onClose: () -> Void = {}

    var body: some View {
        let chrome = MacChrome(light: scene.isLight)
        HStack(spacing: 10) {
            arrow("chevron.left", "Previous theme (←)", onPrevious)
            Circle().fill(Color(scene.accent)).frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(chrome.hudEdge, lineWidth: 0.5))
            Text(themeName).font(.system(size: 14, weight: .bold)).lineLimit(1).frame(minWidth: 120, alignment: .leading)
            Text(page.title).font(.system(size: 12)).opacity(0.65)
            if page == .desktop {
                HStack(spacing: 5) {
                    Circle().fill(Color(scene.macAccentColor)).frame(width: 8, height: 8)
                    Text("macOS accent: \(scene.macAccent.displayName)")
                }
                .font(.system(size: 12)).opacity(0.8)
            }
            arrow("chevron.right", "Next theme (→)", onNext)
            Button(action: onApply) {
                HStack(spacing: 6) {
                    Text(isApplied ? "Applied" : isApplying ? "Applying…" : "Apply").font(.system(size: 13, weight: .semibold))
                    if !isApplied { Text("⏎").font(.system(size: 11)).opacity(0.8) }
                }
                .foregroundStyle(Color(scene.onAccent))
                .padding(.horizontal, 13).padding(.vertical, 6)
                .background(Capsule().fill(Color(scene.accent).opacity(isApplied ? 0.55 : 1)))
            }
            .buttonStyle(.plain)
            .disabled(isApplied || isApplying)
            .help(isApplied ? "This theme is on" : "Apply this theme (⏎ or space)")
            Button(action: onClose) {
                Text("esc").font(.system(size: 13))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(chrome.chip))
            }
            .buttonStyle(.plain)
            .help("Back (P or esc) · ? shows every key")
        }
        .foregroundStyle(chrome.hudText)
        .padding(.leading, 8).padding(.trailing, 6).padding(.vertical, 6)
        .background(Capsule().fill(chrome.hud))
        .overlay(Capsule().strokeBorder(chrome.hudEdge, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.3), radius: 15, y: 10)
    }

    private func arrow(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold)).frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The page dots on the right edge, with ↑ ↓ buttons.
struct PageDots: View {
    let scene: ScenePalette
    let page: ScenePage
    var onSelect: (ScenePage) -> Void = { _ in }

    var body: some View {
        let chrome = MacChrome(light: scene.isLight)
        VStack(spacing: 8) {
            step("chevron.up", "Previous page (↑)", ScenePage(rawValue: page.rawValue - 1))
            ForEach(ScenePage.allCases) { p in
                Button { onSelect(p) } label: {
                    Capsule().fill(p == page ? Color(scene.accent) : chrome.dotOff)
                        .frame(width: 8, height: p == page ? 22 : 8)
                        .padding(4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(p.title)
            }
            step("chevron.down", "Next page (↓)", ScenePage(rawValue: page.rawValue + 1))
        }
        .foregroundStyle(chrome.hudText)
        .padding(.vertical, 6).padding(.horizontal, 4)
        .background(Capsule().fill(chrome.hud))
        .overlay(Capsule().strokeBorder(chrome.hudEdge, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: page)
    }

    private func step(_ symbol: String, _ help: String, _ target: ScenePage?) -> some View {
        Button { if let target { onSelect(target) } } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(target == nil ? 0.35 : 1)
        .help(help)
    }
}
#endif
