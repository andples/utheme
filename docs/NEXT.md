# What's next (handoff, 2026-11-20)

## Store scrolling: status (2026-11-21, partly done, merged into main)

Owner's goal: scrolling all themes is instant, at least 120 FPS, and every card shows its
scene picture. Stopped part-way when the owner asked to stop.

**Done**
- `UThemeApp --window-snapshot <dir> scroll-perf [picker]` (Support/ScrollPerf.swift) opens a
  real on-screen window on the ProMotion display. It drives flicks from the display link,
  posts wheel events, types searches, switches sections and scrolls a Discover shelf. It
  reports main-thread time per frame, dropped frames, frames with a blank card, and memory.
  `UTHEME_PERF_TRACE=1` adds detail for each keystroke. Use a scratch `UTHEME_HOME`.
- Grids and shelves are now NSCollectionViews that reuse AppKit cards
  (Store/StoreCardGrid.swift). SwiftUI's LazyVGrid can't reach the target: even a trivial
  card measured p95 9 ms, max 16 ms.
- Scene pictures (Store/SceneThumbs.swift) are rendered by helper processes
  (`--render-thumbs`, running ImageRenderer on their own main thread) and saved as PNG in
  `~/Library/Caches/utheme/thumbs/<build stamp>/<sha key>.png` (about 45 MB for 417 themes).
  The cache fills in the background 8 s after launch. Pictures are decoded off the main
  thread into the screen's colour space; an sRGB decode made Core Animation convert every
  picture on the main thread. In memory: an LRU capped at 96 MB, with prefetch two screens
  ahead.
- The sidebar List is `Equatable`, so typing a search doesn't rebuild it.

**Numbers** (release build, M2 Pro, built-in 120 Hz display at 2x, 1240×820 window, 417 themes)

| scenario | before (LazyVGrid) | now |
|---|---|---|
| flick All top→bottom→top | p95 13.3, max 39.9 ms, 31 dropped, a blank card in nearly every frame | p95 5–6.6, max 10–12 ms, 0 dropped, no blank cards (warm cache) |
| cold flick (empty cache) | n/a | max 9.7 ms; cards stay blank until rendered; whole cache ready in about 10 s |
| search typing | p95 37.9, max 62 ms | p95 21.6, max 43 ms (still over budget) |
| switching sections | max 104 ms | max ~144 ms (building Discover the first time; still over) |
| Discover vertical flick | max 74 ms | max ~50 ms (still over) |
| picker grid, 417 installed | 20 ms every frame | not changed |
| memory after a full scroll | 129–168 MB | ~60–80 MB footprint |

**Not done; next steps**
1. Typing and section switching cost about 1 ms for each card that changes (NSTextField
   drawing, and the pill's attributed string with its SF Symbol is rebuilt every time, so
   cache it), plus about 5 ms of SwiftUI work per publish. When the results change, cards
   whose picture isn't in memory are blank for 1–2 frames. Next idea to try: keep
   LZ4-compressed raw pixels for every theme in memory (synchronous decode ~0.15 ms)
   instead of decoding PNG.
2. Discover: its LazyVStack builds a collection view for each shelf as it scrolls into
   view (~50 ms spikes). Make Discover one AppKit scroll view, or build the shelves up front.
3. Picker grid (Views/PickerView.swift) with many themes installed: rows aren't lazy and
   every card has a shadow and a text shadow, so frames take 20 ms. Not started.
4. Still to do:
   - run the harness with `UTHEME_STORE_SYNTHETIC=500`;
   - fix the wheel test on the vertical grid: it moves 0 pt, because the harness's posted
     events don't reach the grid yet;
   - update the STORE.md timings and TESTING.md §6e;
   - have a person check the new cards: hover, Remove, menus, selection ring, IN USE badge;
   - run `./scripts/linux-test.sh` (merged on macOS only: build-app and swift test passed).

Read `CLAUDE.md` first (rules: never damage a user's settings, Omarchy parity, adapters
as data, commit after each working step, repo stays private). This file is the order of
work. The owner wants as much of it in parallel as possible: one agent per track, each
in its own git worktree off `main`, merging back to `main` when its tests pass.

## Where things stand

| | State |
|---|---|
| **utheme** | `main` (the installed app is built from it; `center-picker` merged in `89b52cf`): Peek-style centred picker with a detail column (code preview, language setting, labelled colours, Apply chip), folders with previews, layout-aware hotkeys, wallpaper themes, switches landing everywhere together, Claude Code readable on light themes, light/dark and accent applied on every switch (the old 3 s hold-back is gone). 108 tests pass on macOS. |
| **Integrations** | The dotfiles session did the bat theme + eza theme + zsh-autosuggestions colour (`5253612`), Peek (`a5b44dc`) and git / man pages / `LS_COLORS` (`e794754`), all on `main`. Its ranked shortlist of further apps (handoff `/private/tmp/utheme-handoff-new-integrations.md`, item 4) hasn't reached this repo; ask the owner for it. |
| **Sol** (launcher) | Crashed when the appearance flipped quickly. Fixed upstream: issue ospfranco/sol#349, PR ospfranco/sol#350 (one commit, from `andples/sol`, branch `fix/restart-crash`). The owner runs a local build of that branch with Sparkle auto-update **off**; clone at `~/Documents/Personal Programming/sol`, stock 2.1.364 backed up in its `stock-backup/`. |
| **ttyp / ctui** | ttyp 2.8.1, ctui 0.2.1; both follow utheme live (CLIENT-PROTOCOL.md). |

## Wave 0: merge (done 2026-11-20, `89b52cf`)

Done: merged with Engine.swift taken from the branch (the merged tree equals
`center-picker`), 108 tests on macOS and 107 on Linux, app installed and relaunched, `main`
pushed. The steps are kept below for the record.

`center-picker` is 7 commits ahead of `main`; `main` has 1 commit the branch lacks
(`bc609c6`), which is the same change as `1a8866d` on the branch (identical diff,
applied twice). The merge conflicts only in `Sources/UThemeKit/Engine.swift`, where the
branch later removed the hold-back (`285a071`): take the branch's side there.

1. `git checkout main && git merge center-picker`, resolve Engine.swift as above.
2. `swift test` (expect 108 or more passing), `./scripts/linux-test.sh`,
   `./scripts/build-app.sh --install`, relaunch utheme.app.
3. Push `main`. Keep `center-picker` until the owner has used the merged build.

Everything below starts from the merged `main`.

## Wave 1: in parallel

| Track | Work | Touches | Depends on |
|---|---|---|---|
| **A** | Studio phase 1, engine (done, `3185762`, `12e96a1`) | `Sources/UThemeKit` (new files), tests | Wave 0 |
| **B** | Studio phase 1, app (done, `beb848e`; eyeball pass in TESTING.md §6c) | new `Sources/UThemeApp/Studio/`, AppDelegate, CLI | A's API (first commit of A) |
| **C** | (done, `7993538`) Large live preview as a whole desktop + shared scene tiles (draft on the design canvas, artboard "C · Desktop preview (draft)"; waiting on the owner's OK. B already made `TerminalTile`/`EditorTile` in `Views/Scene/`) | new `Sources/UThemeApp/Views/Scene/`, PickerView | Wave 0 |
| **D** | Bug: scratch `UTHEME_HOME` runs change the real wallpaper (done, `2c569ca`) | wallpaper adapter / LiveSystem, tests | Wave 0 |
| **E** | Next integrations | `adapters/<id>/` data files | owner's pick from the shortlist |
| **F** | ttyp update check (done upstream: `CHECK_EVERY` is an hour, ttyp 2.8.1) | other repo (andples/tui-type) | nothing |

Coordination: **A** publishes its types first (`ThemeDraft`, `ThemeCheck.issues`,
`Engine.plan(draft:)` signatures, stubbed if need be) so **B** can build against them.
**C** owns the preview tile views; **B** reuses them on the Studio canvas instead of
building its own. Only one track edits `PickerView.swift` at a time (C, then B adds the
"Open in Studio" / ⌘E entry points after C merges).

### A + B: Theme Studio, phase 1 (the full-screen app)

The plan is `docs/STUDIO.md`; follow it rather than this summary. Phase 1 ("the Studio
exists and is honest"):

- **Engine (A, Linux-testable, no AppKit):** `ThemeDraft` (raw `colors.toml` values in
  Omarchy key order, locked keys, `ThemeMeta`, backgrounds, override files) with
  `ThemeDraft(theme:)` / `write(to:)` and a golden test that every bundled theme
  round-trips byte-identical; `ThemeCheck.issues(_:)` (structured, beside the string
  API); `ThemeGenerator.regenerate(_:recipe:)` for unlocked keys; `solve` public;
  `Engine.plan(draft:)` dry run for a folder outside the library; `Paths.studioDir`
  (`~/.local/state/utheme/studio/<draft-id>/`, ignored by the library); the template
  key scan for "used by".
- **App (B):** `StudioView` + `StudioModel` (draft + `UndoManager`) in an `NSWindow`
  that can go full screen; activation policy `.regular` while it's open, back to
  `.accessory` after; Roles list, Inspector (hex, OKLCH sliders, contrast, warnings with
  the lightness fix), canvas with the terminal + editor tiles from C; lock +
  regenerate; save as a user theme (built-ins save as a copy); share code. Entry points:
  maker "Open in Studio", picker ⌘E / context menu, `utheme studio [<theme>]`,
  `utheme new --studio` (both go through the same path as `utheme open`).
- **Owner questions** (STUDIO.md "Open questions"): phase 1 needs only Q1 (editing a
  built-in) and Q3 (Dock icon). Build with the proposed answers (save a copy; Dock icon
  while open) and list them in the PR/summary so the owner can overrule; ask before
  phase 2 about the rest.
- Done when: open a theme in the Studio from the picker, change colours with live
  previews and warnings, undo/redo, save, see it in the picker and apply it; built-ins
  untouched; `swift test` + Linux tests green; TESTING.md gets a Studio section.

### C: large live preview (a whole Mac desktop)

**Built 2026-11-20 (branch of track C), pending the eyeball pass (TESTING §6d).**
`ScenePalette` (UThemeKit, ScenePaletteTests), tiles in `Views/Scene/` (MenuBarStrip,
DesktopFolders, NotesTile, BrowserTile, EditorWindowTile, TmuxTile + BtopPane,
LazygitTile, FullEditorScene, SceneCanvas, PreviewPill, PageDots), `LargePreviewView`
wired from the picker (P / click the code / ⤢), `scripts/scene-contact-sheet.sh`.
The Studio canvas still uses B's TerminalTile/EditorTile; switching it to SceneCanvas
pages is a small follow-up.

Draft: design canvas (https://claude.ai/artifact/Txo84dsM2Zki4G1HfAX4kx), artboard
"C · Desktop preview (draft)", 1440×900, interactive. Owner's direction (2026-11-20):
three full-screen pages per theme, ↑ ↓ between pages, ← → between themes, opening on
page 1; must look like a Mac; no fake Dock.
1. **Desktop**: only things utheme changes. Wallpaper, light/dark menu bar, desktop
   folders in the macOS preset accent utheme picks (`nearestAccent`, not the exact theme
   colour), and themed windows: editor in front, Zen-style browser, Obsidian-style notes.
   (A Finder window was tried and dropped: Finder only follows appearance + accent.)
2. **Terminal**: tmux (shell pane + btop-style pane, status bar) and a lazygit window,
   all from the ANSI colours.
3. **Editor**: a full-window VS Code-style editor (explorer, tabs, code, terminal panel,
   accent status bar).
A pill at the bottom: ← theme →, page name, Apply ⏎, esc; page dots on the right.
On the canvas: the interactive artboard plus Page1–3 artboards side by side.
Open check: do Finder/desktop folder icons follow the accent on macOS 27? Switch the
accent and look.
Waiting on the owner's OK of this draft.

How to build it so it holds for every theme:
- **One role mapping, in UThemeKit** (Linux-tested): `ScenePalette(palette:)` turns the
  Omarchy keys into scene roles (background, surface, dim text, selection, accent, text on
  accent, ANSI) the same way the real integrations read them (terminal = `color0–15` like
  the Ghostty template; editor = the code preview's highlighting; menu bar, Dock and
  folders follow the appearance and the accent the accent adapter would pick, by calling
  the same functions). Tests over every bundled theme: text/surface contrast, light
  themes, near-monochrome themes (Vantablack), themes missing optional keys.
- **Tiles are plain SwiftUI views fed by a `ScenePalette`** (B's `TerminalTile` /
  `EditorTile` in `Views/Scene/` plus `BrowserTile`, `MusicTile`, `MenuBarStrip`,
  `DockStrip`, `DesktopIcons`), drawn at a fixed 1440×900 logical size and scaled to fit
  any screen or panel, so the Studio canvas and the picker share them.
- **A contact sheet for eyes:** a script renders the scene for every bundled theme with
  `ImageRenderer` into one PNG grid (macOS), so one look catches a theme that breaks it.

### D: scratch runs touch the real desktop (done)

Merged 2026-11-20 (`2c569ca`): `ScratchSystem` wraps the live system when `UTHEME_HOME` is
not the real home (fake `defaults`, appearance, wallpaper; reloads skipped and noted).
Still open: run the app itself under `UTHEME_HOME` (TESTING.md §4).


TESTING.md §4 "Known": with `UTHEME_HOME` set, the wallpaper integration still changes
the real desktop picture (and light/dark and accent go to the real `defaults`). Make
system-wide effects follow the scratch home: skip or fake them when `UTHEME_HOME` isn't
the real home, say so in the output, and add a test.

### E: next integrations

Get the owner's pick from the dotfiles session's shortlist, then one agent per app.
Data-only adapters first; anything needing Swift goes through `UserFiles.edit` with a
SafetyTests case (SAFETY.md).

### F: ttyp update notice (done)

Already on tui-type `main` (checked 2026-11-20): `CHECK_EVERY` is an hour and
`start_update_check` checks on launch when due. Nothing left here.


ttyp checks GitHub at most once a day (`CHECK_EVERY` in `src/update.rs`), so releases
close together are missed. Check on launch when the last check is over about an hour
old. ctui has no update notice.

## Wave 2: in order

- **Studio phases 2–4** (STUDIO.md "Phases"; phase 2 done 2026-11-20, `cc58b73`; phase 3
  done 2026-11-20 on its own branch, eyeball list TESTING.md §6c-3): everywhere previews (TUI, editor chrome,
  desktop; per-integration rendered files and diffs) → Try on system for unsaved drafts,
  A/B compare, history, pictures → pairs (light partner for auto mode) and overrides.
  Next: phase 4 (pairing flow with linked keys, harmonies, full keyboard model). Each phase
  splits into an engine track and an app track like phase 1.
- **TESTING.md eyeball pass with the owner**: the picker, the store UI, Settings, the
  Studio, and the integrations marked "eyes" (Zen CSS coverage, Xcode, accent pickup).

## Linux build: one repo, shared core (decided 2026-11-21; groundwork done 2026-11-21)

The owner and a friend will maintain a Linux build too. Decision: **one repo**, a shared
core with a macOS build and a Linux build on top (not a second repo: the value is the shared
themes, integrations, Omarchy parity and safety rules, which would drift if duplicated).

**Groundwork done** (owner: "just the required groundwork"; the guide is docs/LINUX.md):
targets `UThemeCore` / `UThemeMac` / `UThemeLinux` (a stub `LinuxPlatform`) behind a
`Platform` protocol, `UThemeKit` as the umbrella that picks the platform at start-up
(`Engine(paths:system:)`); `platforms` in manifests honoured and tested (PlatformTests);
the CLI and core tests build and pass on Linux; `docs/LINUX.md`; `.github/CODEOWNERS` as a
commented template. macOS behaviour unchanged. Items 1-3 and 5-6 below are done as far as
the shared side goes. **What's left is the Linux maintainer's:** the Linux system
integration in `UThemeLinux` (gsettings light/dark, wallpaper, `isDarkMode`), Linux
adapters (waybar, mako, Hyprland/Sway borders, …), a Linux front end (item 4), CI, and
filling in CODEOWNERS. The original plan, for reference:

1. Split `UThemeKit` into `UThemeCore` (palette, themes, templates, manifest adapters,
   engine, store, share codes, Studio engine, safety; no Darwin-only code), `UThemeMac`
   (MacSystem: defaults, AppleScript appearance, accent, wallpaper, Terminal.app, Xcode,
   SystemLook, ScratchSystem's mac parts) and `UThemeLinux` (gsettings light/dark for
   GNOME/KDE, Hyprland/Sway borders, wallpaper via hyprpaper/swaybg, waybar, mako, …).
   Today the Mac-specific code is concentrated in System.swift, SystemLook.swift,
   ScratchSystem.swift, BuiltinAdapters.swift and parts of Engine/Adapter/Theme.
2. Adapter manifests declare `platforms = ["macos", "linux"]` (default: both); each build
   only offers integrations that work there. 5 of 25 manifests use macOS-only paths now.
3. Pick the platform's `SystemRunner`/system integration at start-up instead of
   `#if os(macOS)` spread through the engine.
4. Front ends stay per platform: the SwiftUI app is Mac-only; on Linux start from the
   terminal picker (`utheme pick`) and the CLI, then a tray/GTK front end owned by the
   Linux maintainer.
5. Folders per platform (`adapters/` shared, platform-only adapters marked), CODEOWNERS
   (Linux maintainer on the Linux parts, owner on the Mac parts, both on the core), CI or
   scripts that build and test both (`swift test` on macOS, `./scripts/linux-test.sh`).
6. A short `docs/LINUX.md` guide: building, testing, adding a Linux integration, the
   safety rules (UserFiles.edit / EditKind / SafetyTests) and Omarchy parity.
Same split also unblocks the iPhone companion's "portable core" (see "Later").
Repo stays private; adding the friend as a collaborator is the owner's call.

## Waiting on the owner

- **Studio phase 3 decisions** (STUDIO.md phase 3; overrule if wanted): draft trials last
  30 s and every edit restarts the countdown; Keep and Save applies even in Auto mode; trials
  (library ones too) are journaled in state.json and reverted at the next launch after a
  crash; a reordered picture list is saved with `01-` name prefixes.

- **Studio phase 1 follow-ups** (TESTING.md §6c Known): a copy of a built-in keeps the
  original's `[native]` names and `vscode.json`, so colour edits don't reach Neovim, Helix
  and VS Code [proposed: drop `[native]`/`vscode.json` from a copy whose colours changed];
  `utheme studio` right after launching the app can lose the request (run it again).
- Studio Q1/Q3 were built with the proposed answers (built-ins save as a copy; Dock icon
  while the Studio is open). Overrule if wanted.
- Track C: OK or changes on the large live preview draft.

- ~~Studio open questions~~ answered 2026-11-20 (STUDIO.md): all the proposed answers.
- Store: `utheme favorite` on a theme that isn't installed [install it]; removing a theme
  auto mode uses [refuse, and say why].
- Which integrations from the shortlist (track E).
- **Sol:** when #350 is released, turn updates back on
  (`defaults write com.ospfranco.sol SUEnableAutomaticChecks -bool true` and
  `SUAutomaticallyUpdate -bool true`) and let Sparkle replace the local build. If the PR
  is rejected, keep the local build and rebase it on each Sol release.

## Later, needs the owner first

- **Studio guide / tutorial (pencilled in 2026-11-23, owner asked; don't build yet).** The
  Studio tricks (branch `studio-tricks`: Adjust, Contrast, Shuffle, Chart, Vision, Tests
  page) are confusing on first use. Wanted: a guide or interactive tutorial on how to use
  them. Wait until the owner has tested the tricks, then plan it with them (in-app
  walkthrough vs. a help page vs. a short doc).


- **Distribution:** not the Mac App Store (its sandbox forbids what utheme does).
  Developer ID signing + notarization, a DMG on GitHub releases, a Homebrew cask, Sparkle
  for updates. Needs a public repo (or release repo) and a licensing check of the bundled
  themes (NOTICE, each theme's `license`).
- **Community themes** (STORE.md, "Community"): a public index of share codes with
  submissions by pull request and a Community section in the Store. Needs a public repo,
  moderation, and the owner's OK for the app to go online.
- **iPhone companion:** browse and install themes, share codes, iCloud sync, Shortcuts
  for wallpaper and light/dark. Needs UThemeKit split into a portable core first, which
  collides with Studio's engine work, so it comes after the Studio.
