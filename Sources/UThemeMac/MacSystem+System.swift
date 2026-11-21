import Foundation
#if canImport(AppKit)
import AppKit
#endif
import UThemeCore

/// macOS specifics. Each returns a human-readable error, or nil on success.
extension MacSystem {
    /// Light/dark appearance via System Events. Needs the Automation permission.
    public static func setDarkMode(_ dark: Bool, _ sys: SystemRunner) -> String? {
        let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)"
        let r = sys.run(["osascript", "-e", script], timeout: 10)
        if r.ok { return nil }
        if r.stderr.contains("-1743") || r.stderr.lowercased().contains("not authori") {
            return "macOS blocked utheme from changing the appearance. Allow it in System Settings → Privacy & Security → Automation → System Events."
        }
        return r.timedOut ? "timed out asking System Events" : r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func isDarkMode(_ sys: SystemRunner) -> Bool {
        let r = sys.run(["defaults", "read", "-g", "AppleInterfaceStyle"], timeout: 3)
        return r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "Dark"
    }

    /// Sets the picture on every screen (the current Space of each; see DESIGN §11.3).
    public static func setWallpaper(_ url: URL, _ sys: SystemRunner) -> String? {
        #if canImport(AppKit)
        // NSWorkspace bypasses the runner, so only the real system may use it (tests never
        // change the real desktop).
        var failure: String? = sys is LiveSystem ? nil : "not the live system"
        let work = {
            for screen in NSScreen.screens {
                do {
                    let opts = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
                    try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: opts)
                } catch {
                    failure = "\(error.localizedDescription)"
                }
            }
        }
        if failure == nil {
            if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
            if failure == nil { return nil }
        }
        #endif
        let escaped = url.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let r = sys.run(["osascript", "-e",
                         "tell application \"System Events\" to tell every desktop to set picture to POSIX file \"\(escaped)\""],
                        timeout: 10)
        return r.ok ? nil : r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Posts the notifications apps listen to for accent/highlight changes. Every app on the
    /// Mac redraws for each one, so post only what changed: the accent variant notification
    /// only when the accent itself did.
    public static func postColorChange(accent: Bool = true, _ sys: SystemRunner) {
        if let s = sys.scratch { s.note("notify apps of the colour change"); return }
        #if os(macOS)
        let c = DistributedNotificationCenter.default()
        c.postNotificationName(NSNotification.Name("AppleColorPreferencesChangedNotification"), object: nil,
                               userInfo: nil, deliverImmediately: true)
        if accent {
            c.postNotificationName(NSNotification.Name("AppleAquaColorVariantChanged"), object: nil,
                                   userInfo: nil, deliverImmediately: true)
        }
        #endif
    }
}
