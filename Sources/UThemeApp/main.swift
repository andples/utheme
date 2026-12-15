#if os(macOS)
import AppKit

// A plain AppKit lifecycle: a status item with a popover gives full control
// (global hotkey toggling, right-click menu) that SwiftUI's MenuBarExtra lacks.
// Top-level code isn't main-actor isolated in Swift 6, but it does run on the
// main thread, so assume the isolation the AppKit calls need.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    signal(SIGPIPE, SIG_IGN) // writing to a helper that just died is an error, not the end of the app
    // The Store's picture renderer (SceneThumbs.swift): a helper process the app starts
    // itself, reading jobs from stdin. Never starts the app.
    if CommandLine.arguments.contains(SceneThumbWorker.flag) {
        exit(SceneThumbWorker.run(CommandLine.arguments))
    }
    // Developer tool: render the large preview for every bundled theme, then quit
    // (scripts/scene-contact-sheet.sh). Never starts the app.
    if CommandLine.arguments.contains(SceneContactSheet.flag) {
        exit(SceneContactSheet.run(CommandLine.arguments))
    }
    // Developer tool: the Store and Settings windows rendered offscreen to PNG, and the
    // Store's performance with 500 themes (WindowSnapshot.swift). Never starts the app.
    if CommandLine.arguments.contains(WindowSnapshot.flag) {
        exit(WindowSnapshot.run(CommandLine.arguments))
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
#else
// The menu bar app is macOS-only. On Linux this target builds to a stub so
// `swift build` works for the engine and CLI.
print("UThemeApp runs on macOS only.")
#endif
