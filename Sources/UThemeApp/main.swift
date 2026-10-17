#if os(macOS)
import AppKit

// A plain AppKit lifecycle: a status item with a popover gives full control
// (global hotkey toggling, right-click menu) that SwiftUI's MenuBarExtra lacks.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
#else
// The menu bar app is macOS-only. On Linux this target builds to a stub so
// `swift build` works for the engine and CLI.
print("UThemeApp runs on macOS only.")
#endif
