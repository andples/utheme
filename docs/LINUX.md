# utheme on Linux: maintainer's guide

One repo, one shared core, a macOS build and a Linux build on top (docs/NEXT.md, "Linux
build"). The themes, the integrations, Omarchy parity and the safety rules are shared, so
fixes reach both platforms. Read CLAUDE.md (rules), SAFETY.md and DESIGN.md first.

## Layout

| Target | What's in it | Builds on |
|---|---|---|
| `UThemeCore` (`Sources/UThemeCore`) | Everything platform-neutral: palette, themes, templates, manifest adapters, the engine, store and share codes, Studio engine, safety (`UserFiles`), scene layout and palette maths, the cross-platform built-in adapters (VS Code family, Obsidian, Zen), `LiveSystem`/`ScratchSystem`, and the bundled `Resources/themes` and `Resources/adapters`. Also the `Platform` protocol. | both |
| `UThemeMac` (`Sources/UThemeMac`) | `MacPlatform`; macOS-only built-in adapters (light/dark, accent, wallpaper, Terminal.app); `MacSystem`'s system calls (AppleScript, `defaults`, notifications); `SystemLook.expected`. | both (AppKit behind `canImport`, so the tests drive it through fake runners on Linux too) |
| `UThemeLinux` (`Sources/UThemeLinux`) | `LinuxPlatform`: a stub. **Start here.** | both |
| `UThemeKit` (`Sources/UThemeKit`) | Thin umbrella: re-exports the three above and adds `Engine(paths:system:)`, which picks the platform at start-up. Front ends and tests `import UThemeKit`. | both |
| `utheme` (`Sources/utheme`) | The CLI, incl. the terminal picker (`utheme pick`). A few commands are macOS-only (`open`, `studio`, `new --from-wallpaper`; behind `#if os(macOS)`). | both |
| `UThemeApp` (`Sources/UThemeApp`) | The macOS menu bar app (SwiftUI/AppKit). Compiles to an empty program on Linux. | macOS |

The macOS accent table and maths (`MacSystem.accents`, `nearestAccent`, `accentColors`)
stay in the core because `ScenePalette` (previews) uses them; they're pure data.

## The platform seam

`Sources/UThemeCore/Platform.swift`:

```swift
public protocol Platform: Sendable {
    var id: String { get }                       // "macos" | "linux", as in manifests
    var builtinAdapters: [Adapter] { get }       // Swift adapters only this platform has
    func isDarkMode(_ system: SystemRunner) -> Bool
    func setDarkMode(_ dark: Bool, _ system: SystemRunner) -> String?   // nil = ok
    func setWallpaper(_ url: URL, _ system: SystemRunner) -> String?
    func postColorChange(accent: Bool, _ system: SystemRunner)
    func expectedLook(for theme: Theme, changing: Set<String>) -> SystemLook
}
```

- `Engine(paths:system:)` (UThemeKit) calls `Platforms.native(for: system)`: `MacPlatform`
  when the runner reports a Mac (`SystemRunner.isMac`), else `LinuxPlatform`. Tests with
  `FakeSystem(mac: false)` get Linux on either OS. The engine's `platform` is public.
- The engine offers built-ins as `platform.builtinAdapters + BuiltinAdapters.all` plus the
  manifests, then keeps only adapters whose `platforms` contains `platform.id`.
- Adapters plan `Change.darkMode` / `.wallpaper` / `.colorNotification`; the engine hands
  them to the platform. Every command goes through the `SystemRunner` it's given: never
  run processes yourself, or tests and scratch homes (`UTHEME_HOME`, `ScratchSystem`)
  would touch the real desktop.

## Build and test

In Docker (what the owner runs on the Mac; colima works):

```sh
./scripts/linux-test.sh                    # swift build + swift test, image swift:6.1
BUILD_ONLY=1 ./scripts/linux-test.sh       # build only
./scripts/linux-test.sh --filter Platform  # extra arguments go to swift test
```

Natively on Linux (Swift 6.1 or newer, swift.org toolchain):

```sh
swift build                     # engine, CLI, all library targets
swift test                      # the whole suite (core, plus macOS integrations via fakes)
.build/debug/utheme list
UTHEME_HOME=/tmp/scratch .build/debug/utheme set tokyo-night   # a scratch home: safe
```

Both platforms run the same tests; both must stay green. On macOS: `swift test` and
`./scripts/build-app.sh` (the app).

Text and lines: split text with `splitLines` only (CRLF behaves the same on both).

## Adding a Linux integration

1. **Prefer a manifest** (no Swift): `Sources/UThemeCore/Resources/adapters/<id>/adapter.toml`
   plus templates; the format is documented at the top of `ManifestAdapter.swift` and in
   `adapters/README.md`. Set `platforms = ["linux"]` if it only makes sense on Linux
   (waybar, mako, hyprland, …); leave it out if it works on both. Use Linux paths in
   `[detect]`/`[[hook]]` (`~/.config/...`); a manifest may list both OSes' paths, the first
   existing one wins.
2. **Built-in in Swift** only when a manifest can't express it: a type conforming to
   `Adapter` in `Sources/UThemeLinux/`, with `platforms: ["linux"]` in its `AdapterInfo`,
   listed in `LinuxPlatform.builtinAdapters`. System-wide steps (light/dark via gsettings,
   wallpaper) go in `LinuxPlatform`'s methods, through the runner.
3. Tests in `Tests/UThemeKitTests` with `FakeSystem(mac: false)` and a temp home (see
   `PlatformTests`, `EngineTests`). `PlatformTests` checks that each platform only offers
   its own integrations; update its macOS-only list if you mark more.

Front ends: on Linux start from the CLI and `utheme pick`; a tray/GTK front end would be
a new executable target depending on `UThemeKit`.

## Safety rules (SAFETY.md; non-negotiable)

- Every write to a file utheme doesn't own goes through `UserFiles.edit(_:kind:create:backups:transform:)`
  with an `EditKind`. Never call `atomicWrite` on a user file directly. (`UserFiles`,
  `EditKind` and `atomicWrite` are `package`-visible, so UThemeLinux can use them.)
- Only marker blocks (`MarkerBlock`) or one-key edits (`JSONCEdit`, `KeyLineEdit`),
  recorded in state so `disable` restores them byte for byte. Never rewrite a config file.
- A new kind of edit needs a new `EditKind` case, a matching `EditGuard.verify` case
  (`Sources/UThemeCore/Safety.swift`) and a test in `SafetyTests`.
- System-wide settings (gsettings keys, …) are restored on disable only while still at
  utheme's value; record the user's original first (see the macOS appearance and accent
  adapters in `Sources/UThemeMac/MacAdapters.swift` for the pattern).

## Omarchy parity

Palette resolution and `.tpl` rendering must stay byte-identical to Omarchy. `ParityTests`
checks fixtures made on an Omarchy machine with `scripts/make-parity-fixtures.sh`. Don't
change `Palette.swift` / `Template.swift` behaviour without regenerating and passing them.

## Where the macOS-only bits live

- `Sources/UThemeMac/`: everything that talks to macOS.
- macOS-only manifests (`platforms = ["macos"]`): xcode, iterm2, sketchybar, jankyborders, peek.
- `LiveSystem.searchPath`/`appInstalled` (core) also look in `/Applications` and Homebrew
  dirs; harmless on Linux.
- `Sources/UThemeApp/` (whole app) and the `#if os(macOS)` commands in `Sources/utheme/main.swift`.

## Ownership

`.github/CODEOWNERS` is a commented template: the owner fills in handles (Linux maintainer
on `Sources/UThemeLinux`, owner on `Sources/UThemeMac` and the app, both on the core).
