import Foundation
import UThemeCore

/// Sets light/dark off the switch's critical path. System Events can take 10–15 s to
/// answer while macOS is still redrawing for the previous change, and a switch waiting on
/// it held up the next one. Requests coalesce: only the newest wanted mode is sent once
/// the one in flight is done. A failure is reported on the next switch's result.
///
/// Only used when `enabled` (the menu bar app sets it; a CLI process would exit before the
/// change landed) and only for the live system (tests and scratch homes stay synchronous).
public final class AppearanceSwitcher: @unchecked Sendable {
    public static let shared = AppearanceSwitcher()
    public static var enabled = false

    private let lock = NSLock()
    private var wanted: Bool?
    private var running = false
    private var lastError: String?
    private let queue = DispatchQueue(label: "utheme.appearance", qos: .userInitiated)

    static func applies(to sys: SystemRunner) -> Bool { enabled && sys is LiveSystem }

    /// Asks for `dark`; returns at once with the previous request's error, if it had one.
    func request(_ dark: Bool, _ sys: SystemRunner) -> String? {
        lock.lock()
        wanted = dark
        let err = lastError
        lastError = nil
        let start = !running
        running = true
        lock.unlock()
        if start { queue.async { self.drain(sys) } }
        return err
    }

    private func drain(_ sys: SystemRunner) {
        while true {
            lock.lock()
            guard let w = wanted else { running = false; lock.unlock(); return }
            wanted = nil
            lock.unlock()
            // Setting the mode it already has still makes every app redraw; skip it.
            if MacSystem.isDarkMode(sys) == w { continue }
            if let e = MacSystem.setDarkMode(w, sys) {
                lock.lock(); lastError = e; lock.unlock()
            }
        }
    }
}
