#if os(macOS)
import AppKit
import SwiftUI
import UThemeKit

/// Paints utheme's own windows (picker, Store, Studio, Settings) in the light/dark and
/// accent a switch is about to give macOS, at the engine's commit, so they change together
/// with the terminal. macOS itself only gets there a few hundred milliseconds later (the
/// accent's `defaults` and the AppleScript for light/dark run after the reloads), and the
/// app's chrome follows macOS, so without this it lagged behind every other app.
///
/// The override is let go once macOS has caught up (its light/dark and accent match), so
/// from then on the app follows the system again as usual. Nothing here writes anywhere.
@MainActor
final class AppLook: ObservableObject {
    static let shared = AppLook()

    /// The accent to draw with until macOS has it too; nil: the system's own.
    @Published private(set) var accent: Color?
    private(set) var held: SystemLook?
    private var releaseTimer: Timer?

    /// Take on `look` now (called at the commit).
    func hold(_ look: SystemLook) {
        // Nothing to hold (a wallpaper-only change): leave a release in progress running.
        guard !look.isEmpty else { return }
        releaseTimer?.invalidate()
        releaseTimer = nil
        held = look
        if let dark = look.dark {
            let want = NSAppearance(named: dark ? .darkAqua : .aqua)
            if NSApp.appearance?.name != want?.name { NSApp.appearance = want }
        }
        if let a = look.accent {
            let c = Color(nsColor: Self.dynamic(a))
            accent = c
        }
        ApplyTiming.shared.mark("app look")
    }

    /// The apply finished: let go as soon as macOS shows the same look (checked every 50 ms,
    /// for up to 3 s; after that the system wins).
    func releaseWhenSystemMatches() {
        guard held != nil else { return }
        releaseTimer?.invalidate()
        // Light/dark lands in the background and System Events can take ~15 s when busy.
        let deadline = Date().addingTimeInterval(20)
        var matchedAt: Date?
        releaseTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, let look = self.held else { t.invalidate(); return }
                if matchedAt == nil, Self.systemMatches(look) { matchedAt = Date() }
                // A beat after the defaults match, so AppKit has had the change notifications.
                if let m = matchedAt, Date().timeIntervalSince(m) >= 0.15 { self.release() }
                else if Date() > deadline { self.release() }
            }
        }
    }

    /// Back to following macOS.
    func release() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        guard held != nil else { return }
        held = nil
        if NSApp.appearance != nil { NSApp.appearance = nil }
        if accent != nil { accent = nil }
    }

    /// The accent in both appearances, resolved per view like the system colour is.
    static func dynamic(_ a: ScenePalette.MacAccent) -> NSColor {
        func ns(_ c: RGB) -> NSColor {
            NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
        }
        let light = ns(a.light), dark = ns(a.dark)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    /// Whether the global defaults already say what `look` says.
    static func systemMatches(_ look: SystemLook) -> Bool {
        let any = kCFPreferencesAnyApplication
        CFPreferencesAppSynchronize(any)
        if let dark = look.dark {
            let style = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, any) as? String
            if (style == "Dark") != dark { return false }
        }
        if let a = look.accent {
            let v = CFPreferencesCopyAppValue("AppleAccentColor" as CFString, any) as? Int
            if v != a.value { return false }
        }
        return true
    }
}

/// Root views draw with the held accent (Color.accentColor and control tints) while one is held.
struct FollowsAppLook: ViewModifier {
    @ObservedObject private var look = AppLook.shared

    func body(content: Content) -> some View {
        content.tint(look.accent).accentColor(look.accent)
    }
}

extension View {
    func followsAppLook() -> some View { modifier(FollowsAppLook()) }
}
#endif
