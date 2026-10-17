#if !os(macOS)
// The menu bar app is macOS-only (SwiftUI + AppKit). On Linux this target
// builds to a stub so `swift build` works for the engine and CLI.
print("UThemeApp runs on macOS only.")
#endif
