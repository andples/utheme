#if os(macOS)
import AppKit
import UThemeKit

/// Notices when the desktop picture changes, cheaply. macOS has no public notification
/// for it, so this listens for the moments it usually changes (System Settings writing
/// its wallpaper store, a Space or display change, waking) and otherwise looks every
/// 20 s. A look is one `desktopImageURL` call and a stat; the picture is only read when
/// its path, date or size actually changed.
@MainActor
final class WallpaperWatcher {
    private let onChange: (URL) -> Void
    private var lastKey: String?
    private var timer: Timer?
    private var dirSource: DispatchSourceFileSystemObject?
    private var observers: [NSObjectProtocol] = []
    private var pending: DispatchWorkItem?

    init(onChange: @escaping (URL) -> Void) { self.onChange = onChange }

    var isRunning: Bool { timer != nil }

    /// Starts watching; `fireNow` reports the current picture straight away.
    func start(fireNow: Bool) {
        stop()
        lastKey = fireNow ? nil : Self.key(Self.currentURL())
        let t = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        t.tolerance = 10  // let macOS batch it with other wakeups
        timer = t

        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.soon() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.soon() }
            })
        watchStore()
        if fireNow { check() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        dirSource?.cancel()
        dirSource = nil
        for o in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(o)
            NotificationCenter.default.removeObserver(o)
        }
        observers = []
        pending?.cancel()
    }

    /// Forget the last picture, so the next look reports it again (e.g. light/dark changed).
    func reset() { lastKey = nil }

    /// System Settings saves the choice here (macOS 14+); a write means a likely change.
    private func watchStore() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store")
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .extend],
                                                            queue: .main)
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.soon() } }
        src.setCancelHandler { close(fd) }
        src.resume()
        dirSource = src
    }

    /// Debounced: the store is written several times per change, and the picture settles late.
    private func soon() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.check() } }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    private func check() {
        guard let url = Self.currentURL() else { return }
        let key = Self.key(url)
        guard key != lastKey else { return }
        lastKey = key
        onChange(url)
    }

    /// The picture on the main screen; nil when macOS doesn't say (`DesktopPicture`).
    static func currentURL() -> URL? {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return nil }
        return DesktopPicture.known(NSWorkspace.shared.desktopImageURL(for: screen))
    }

    private static func key(_ url: URL?) -> String? {
        guard let url else { return nil }
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(mtime)|\((a?[.size] as? NSNumber)?.intValue ?? 0)"
    }
}
#endif
