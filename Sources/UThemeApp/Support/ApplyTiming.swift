#if os(macOS)
import Foundation

/// Developer timing for a theme switch (`UTHEME_TIMING=1`): when the switch was asked for,
/// when the engine committed (the terminal reloads fire then), when the app heard about it,
/// when its views re-rendered and when the whole apply finished. Off by default; the marks
/// cost one flag check. `--window-snapshot <dir> apply-timing` drives it offscreen.
final class ApplyTiming: @unchecked Sendable {
    static let shared = ApplyTiming()
    static let enabled = ProcessInfo.processInfo.environment["UTHEME_TIMING"] != nil

    private let lock = NSLock()
    private var start: Double?
    private var marks: [(String, Double)] = []

    static func now() -> Double { CFAbsoluteTimeGetCurrent() }

    /// Starts a new run (a switch was asked for).
    func begin() {
        guard Self.enabled else { return }
        lock.lock(); defer { lock.unlock() }
        start = Self.now()
        marks = []
    }

    /// Records `name` once per run (the first time is what counts).
    func mark(_ name: String) {
        guard Self.enabled else { return }
        let t = Self.now()
        lock.lock(); defer { lock.unlock() }
        guard start != nil, !marks.contains(where: { $0.0 == name }) else { return }
        marks.append((name, t))
    }

    /// Called from a view's body: the first body after the app heard of the switch is its
    /// re-render; the next main-queue turn comes after AppKit's display pass (drawn).
    static func rendered(_ view: String) {
        guard enabled, shared.has("app model published"), !shared.has(view + " re-render") else { return }
        shared.mark(view + " re-render")
        DispatchQueue.main.async { shared.mark(view + " drawn") }
    }

    func has(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return marks.contains { $0.0 == name }
    }

    /// Milliseconds from the start to each mark, in order.
    func report() -> [(String, Double)] {
        lock.lock(); defer { lock.unlock() }
        guard let s = start else { return [] }
        return marks.sorted { $0.1 < $1.1 }.map { ($0.0, ($0.1 - s) * 1000) }
    }

    /// Milliseconds from mark `a` to mark `b`.
    func between(_ a: String, _ b: String) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let x = marks.first(where: { $0.0 == a })?.1, let y = marks.first(where: { $0.0 == b })?.1 else { return nil }
        return (y - x) * 1000
    }
}
#endif
