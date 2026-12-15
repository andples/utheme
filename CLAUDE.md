# utheme: handoff

macOS theme switcher on Omarchy's theme format. The plan is in DESIGN.md, the user docs in
README.md, and the Mac verification checklist in TESTING.md. **What to do next: docs/NEXT.md.**

## State (2026-11-20, after merging the centred picker)
- Engine, CLI, 20+ adapters and the test suite pass on macOS 27 / Swift 6.4 (`swift test`)
  and on Linux (`./scripts/linux-test.sh`, Docker swift:6.1): 188 tests (187 on Linux) as of 2026-11-21; 417 bundled themes.
  Split text into lines with `splitLines` only (CRLF behaves the same on both platforms).
- Menu bar app compiles and launches; its UI (picker, settings, maker) hasn't been checked by
  a person yet. See the results table in TESTING.md for what's verified and what's open.
- Colour styles (2026-10-18, DESIGN §12 "Scrollback keeps old colours"): integrations can
  offer `[[style]]`s, chosen per integration with `utheme style` / config `[styles]`.
  Claude Code defaults to `palette` so Ghostty recolours its scrollback; `exact` is the
  Omarchy template. Tested on Linux; the Settings picker and the Ghostty look need the Mac.
- Theme store and share codes (2026-10-18, docs/STORE.md): engine and CLI done and tested
  on Linux (`installed` in config.toml, `utheme store/add/remove/code`, `ut1-` codes in
  `utheme import`, StoreTests). The picker shows installed themes + a "Get
  themes" card that opens the Store window (see the 2026-11-20 entry below; the old
  Settings → Store tab is gone). Copy Share Code; the maker shows the code. TESTING.md §6b.
- Picker folders and keys (2026-11-20): `[[folder]]` tables in config.toml (Config.folders,
  FolderTests). Popover: drag to make folders, zoom-open panel, All/Dark/Light filter menu,
  hjkl/arrows/esc via a key monitor (PickerState.handle), closes on click-away, preview
  toggle (P/⌘P), s random theme, ? key sheet (KeySheet / KeyHelp, also in the large preview). Default hotkey ⌃⌘T (old ⌃⌥⌘T default migrates). CLI `utheme pick` (terminal
  picker, tested in tmux) and `utheme open`. App UI built and launched, not yet eyeballed.
- Theme from the wallpaper (2026-11-20): WallpaperTheme (analysis weighs coverage and
  salience; one `wallpaper` user theme rewritten in place with the picture hard-linked as
  its background; fingerprint skips unchanged pictures), `follow_wallpaper` config, the
  app's WallpaperWatcher (store dir watch + space/wake + 20 s look), maker + CLI
  `new --from-wallpaper`. Pictures inside any theme dir or utheme dir are ignored so manual
  picks aren't undone. WallpaperThemeTests. Hotkey toggle tracks intent (fast presses).
  Folders open inline as a drawer; hotkey letters go through the keyboard layout.
- Centred picker (2026-11-20, merged from `center-picker` into `main` as `89b52cf`): Peek-style
  centred picker with a detail column, folder previews, switches landing everywhere together
  (Engine.onCommitted), Claude Code on light themes. The light/dark + accent hold-back is
  gone: Sol's crash was Sol's bug (ospfranco/sol#350). 108 tests on macOS, 107 on Linux;
  the installed app is built from `main`. `center-picker` is kept until the owner has used
  the merged build. Next big item: the Theme Studio (docs/STUDIO.md), in parallel tracks
  per docs/NEXT.md "Wave 1".

- Scratch homes (2026-11-20): with `UTHEME_HOME` not the real home, `Engine` wraps the live
  system in `ScratchSystem` (fake `defaults`/appearance/wallpaper in the scratch state dir,
  reloads skipped), so test runs leave the real Mac alone. ScratchSystemTests.

- Theme Studio engine (2026-11-20, phase 1 track A): `ThemeDraft` (byte-identical
  round-trip of every bundled theme, locked keys, save in place for user themes with a
  backup in `state/backups/themes`, built-ins save as a " (mine)" copy, scratch drafts in
  `Paths.studioDir`), `ThemeCheck.issues` with fixes, `ThemeGenerator.regenerate`,
  `Engine.plan(draft:)`, `Engine.usedBy`. StudioTests.
- Theme Studio app (2026-11-20, phase 1 track B): `Sources/UThemeApp/Studio/` (StudioModel with
  undo, Roles, Inspector, canvas, autosave/restore, Dock icon while open), scene tiles in
  `Views/Scene/`, entry points (picker ⌘E/menus, maker, status menu, `utheme studio`,
  `utheme new --studio` via `StudioRequest`). Driven by script, not yet eyeballed (TESTING
  §6c). - Large live preview (2026-11-20, track C): P / ⤢ / clicking the code preview opens a
  full-screen scene laid out at the screen's own size, drawn unscaled (Desktop, Terminal,
  Editor pages; ↑↓ pages, ←→ themes, ⏎/space apply, P/esc back). `ScenePalette` (UThemeCore, ScenePaletteTests) feeds the tiles in
  `Views/Scene/`; the macOS accent comes from `MacSystem.accent(for:)`, shared with the
  accent adapter. `scripts/scene-contact-sheet.sh` renders every theme. Keys (2026-11-21):
  space and ⏎ both apply, P opens the preview, ⌘P hides the detail column. Not yet eyeballed (TESTING §6d).
- Studio phase 2 (2026-11-20): canvas shows the large-preview scenes from the live draft,
  click-to-select by colour (`ScenePick`), Files view (`Engine.studioFiles`, diffs vs saved
  and live), preview-only style toggle, `color0–15` written only when changed
  (`ThemeDraft.setColor`). Owner answered STUDIO Q1–Q6 (all as proposed). TESTING §6c-2.
- Next: owner's eyeball pass (TESTING §6c, §6c-2, §6d), track E (needs the owner's pick),
  Studio phase 4 (phase 3, try/compare/history/pictures, merged 2026-11-21; TESTING §6c-3).

- More bundled themes (2026-11-20): 417 built-ins = 22 Omarchy + 54 hand-made from upstream
  terminal colours + 341 generated by `scripts/make-base16-themes.py` (tinted-theming/schemes,
  pinned commit). `collection` in utheme.toml groups them; CREDITS.md + NOTICE credit all.
  Never edit generated folders by hand (rerun the script). Library load ~0.13 s (release CLI).
- Store window + Settings rebuild (2026-11-20, docs/STORE.md "The Store window"): the Store
  is its own window (`Store/`, `StoreIndex` in the kit: collections, search incl. author and
  collection, sorts, Discover picks); not a Settings tab any more. Settings is five sidebar
  pages of grouped forms (Integrations, Appearance, Themes, General, Maintenance).
  `UThemeApp --window-snapshot <dir> [store] [settings] [perf]` renders both offscreen and
  times the Store with 500 synthetic themes. Eyeball lists: TESTING §6 and §6e.

- Linux groundwork (2026-11-21, docs/LINUX.md): the engine is split into SwiftPM targets
  `UThemeCore` (everything platform-neutral, incl. resources: `Sources/UThemeCore/Resources`),
  `UThemeMac` (MacPlatform, macOS built-in adapters, MacSystem's system calls,
  SystemLook.expected) and `UThemeLinux` (stub LinuxPlatform), behind the `Platform`
  protocol. `UThemeKit` is a thin umbrella (re-exports, `Engine(paths:system:)` picks the
  platform from the runner's `isMac`); front ends keep `import UThemeKit`, tests
  `@testable import UThemeCore`. Shared internals for the platform targets are `package`.
  Manifests' `platforms` are honoured (PlatformTests). A friend of the owner maintains the
  Linux side; the rest of the Linux work is theirs (docs/NEXT.md "Linux build").

- Studio tricks (2026-11-21, branch `studio-tricks`, not merged to main): Adjust knobs,
  harmonize/tint, brights from normals (PaletteAdjust); contrast targets WCAG/APCA, Fit all,
  light/dark twin (ContrastFit); shuffle with locks, harmonies, path recipes, like/skip
  (PaletteGen); chart view, clashes, gamut edge, shade strip (PaletteAnalysis); vision
  simulation, hover badge, Tests page, role map (VisionSim, ScenePair, RoleMap). 224 tests
  (223 on Linux). Not yet eyeballed: TESTING §6c-4 to §6c-7. Built from research of
  Coolors, Leonardo, Huetone, Material, poline, 4bit, terminal.sexy, Huemint, oklch.com.
- Wallpapers per theme (2026-11-23, docs/WALLPAPERS.md): `ThemeWallpapers` (own backgrounds +
  pictures linked into `~/.config/utheme/wallpapers/<id>/` + generated gradient/variants),
  chosen one in config `[chosen_wallpapers]`, used by the wallpaper adapter. Named hotkeys in
  config `[hotkeys]` (`HotkeyAction`: next wallpaper ⌃⌘W, next theme + wallpaper ⌃⌘N), going
  through `AppModel.transition`. CLI `utheme wallpaper`, picker/Settings strip. ThemeWallpaperTests;
  UI: TESTING §4c.

- Wallpaper switch + arc (2026-11-23, branch `wallpaper-switch`, built on `studio-tricks`, not
  merged to main): switch transition overlay (`Transition/`, TransitionTimeline, Swipe/Fade,
  plugged into `AppModel.transition`; DESIGN §13, TESTING §6f) and the theme arc (`Arc/`,
  ArcLayout, ⌃⌘Y `arc_hotkey`, `picker_style = "arc"`; TESTING §6d-2). 250 tests (249 on
  Linux). None of it eyeballed yet. The arc's hotkey isn't in `[hotkeys]` yet (could be folded in).

- Studio Simple mode (2026-11-24, branch `wallpaper-switch`): 11 core keys (background,
  foreground, accent, muted, selection, six hues); the other 15 are "auto" (`AutoKeys.compute`,
  written to colors.toml, recomputed on core edits; resolve untouched). Auto set in utheme.toml
  `[studio] auto`. The maker uses the same rules. History snapshots keep the auto set
  (2026-12-16); keys whose value in colors.toml isn't the computed one load as manual.

## Rules
- **Never wipe or damage a user's settings (SAFETY.md).** Every write to a non-utheme file
  goes through `UserFiles.edit` with an `EditKind`. Never call `atomicWrite` on a user
  file directly. New edit types need a matching `EditGuard.verify` case and a SafetyTests test.
- Never rewrite a user's config file. Only marker blocks (`MarkerBlock`) or one-key edits
  (`JSONCEdit`, `KeyLineEdit`), recorded in state so `disable` restores them exactly.
- Palette resolution and `.tpl` rendering must stay byte-identical to Omarchy. The
  ParityTests fixtures come from `scripts/make-parity-fixtures.sh` (run on Omarchy).
- Most integrations are data: `Sources/UThemeCore/Resources/adapters/<id>/adapter.toml` +
  templates (`platforms = [...]` when one OS only). Write Swift (`BuiltinAdapters.swift` in the
  core, `MacAdapters.swift` / `UThemeLinux` per platform) only when a manifest can't express it.
- Repo is private. Going public or releasing needs explicit approval.
- Commit after each working step.
