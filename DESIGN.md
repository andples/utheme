# utheme: design

One theme, applied everywhere on the Mac: terminal, editor, shell tools, wallpaper,
system appearance, and as many apps as can be reached. It's Omarchy's theme
switching brought to macOS, plus a menu bar app with an Arc-style picker.

Status (2026-10-18): M0–M4 implemented. The engine and CLI are tested on Linux, and the
menu bar app is written; macOS verification is pending (TESTING.md). Decisions made
while building are in §12.

---

## 1. Goals

1. **Robust.** A theme switch never leaves the machine half-themed or with broken
   configs. Every write can be undone, and one failing integration never blocks
   the others.
2. **Wide reach.** Integrate with as many apps as possible. Most integrations
   should be *data* (a template plus a manifest), not code, so adding an app
   is cheap and community-contributable.
3. **Use existing conventions first, hardcode last.** In order of preference:
   1. The app already ships the theme → just select it by name.
   2. The app has a theme/include file format → generate a file and include it.
   3. Only then, app-specific code (AppleScript, `defaults`, private formats).
4. **Usable by people who don't know what a dotfile is.** The menu bar app is
   the product; the CLI is for power users and scripting.
5. **Compatible with Omarchy.** An Omarchy theme works in utheme unchanged, so
   the same theme folder can live in `andples/dotfiles` and theme both machines.

## Non-goals

- Patching app binaries or injecting code into apps. Client mods like
  Spicetify or Vencord are opt-in adapters at most, and never on by default.
- Theming apps that have no theming hook at all (Safari, Mail, most Apple
  apps beyond light/dark and the accent color). We'll say so plainly in the UI
  instead of pretending.
- Mac App Store distribution. The app writes dotfiles, so it can't be
  sandboxed. It ships notarized via Homebrew cask and Sparkle.
- Being a Linux tool. On Omarchy, `omarchy-theme-set` already does this job.
  utheme only shares its formats.

---

## 2. Prior art and what we borrow

| Source | What we take |
|---|---|
| **Omarchy** (`/usr/share/omarchy`, MIT) | The theme format (`colors.toml` + optional per-app files + `backgrounds/`), the `.tpl` template syntax and variable set, the user-override rule (user templates beat built-in ones), and the **security rule for themes installed from git**: drop files that run code (`*.lua`, terminal configs that name a program, `vscode.json` that installs an extension). |
| **tinted-theming** (base16 / base24) | Importer for ~300 schemes, plus its builder spec as a second template dialect, so existing base16 templates work. |
| **iTerm2-Color-Schemes** | Importer, and a source of upstream terminal palettes. |
| **Ghostty / Neovim / VS Code / bat / delta built-in theme names** | A mapping table from a utheme theme to each app's *own* official variant (Tier 1 below). Catppuccin Mocha in Ghostty should be Ghostty's Catppuccin Mocha, not our approximation. |
| **Monkeytype** (via ctui/ttyp) | ctui and ttyp already have ~40 converted themes, with the OKLCH derivation documented in their `themes/MONKEYTYPE.md`. Reuse the converter. |
| **Arc browser** | The feel of its Space colour picker (see §6). |

---

## 3. Theme model

A theme is a folder, matching Omarchy:

```
catppuccin/
  colors.toml          # required — Omarchy's keys, unchanged
  utheme.toml          # optional — utheme-only extras (below)
  backgrounds/*.{png,jpg,heic}
  preview.png          # optional; generated if missing
  ghostty.conf         # optional per-app overrides, used verbatim (Tier 2b)
  neovim.lua
  vscode.json
  ...
```

`colors.toml` is the Omarchy schema as-is: `mode`, `accent`, `selection`,
`muted`, the `background` / `foreground` families, the 8 named colours and their
`bright_` variants. utheme reads it and never adds keys to it, so a theme stays
valid for Omarchy.

`utheme.toml` holds the extras Omarchy has no place for:

```toml
name = "Catppuccin Mocha"
family = "catppuccin"          # groups light/dark variants
variant_of = "catppuccin-latte" # the opposite-mode partner, for auto mode
author = "..."
license = "MIT"
source = "https://github.com/catppuccin/catppuccin"

[native]                        # Tier 1: the app's own name for this theme
ghostty = "Catppuccin Mocha"
neovim = { colorscheme = "catppuccin-mocha", plugin = "catppuccin/nvim" }
vscode = { theme = "Catppuccin Mocha", extension = "Catppuccin.catppuccin-vsc" }
bat = "Catppuccin Mocha"
zed = "Catppuccin Mocha"
xcode = "Catppuccin Mocha"

[macos]
appearance = "dark"            # default: from colors.toml `mode`
accent = "auto"                # nearest of the 8 macOS accents, or an explicit one
```

**Derived palette.** At load time the engine computes a resolved palette:
`color0`–`color15`, `selection_foreground`, `_rgb` / `_strip` forms, and
mixes. These are the same derived variables Omarchy templates expect, worked
out by the same rules. **Golden tests are run against Omarchy's output**, so a
template renders byte-identically on both systems.

**Validation** (on every load and import):
- every colour parses;
- WCAG contrast of foreground on background ≥ 4.5, and of each ANSI colour on
  background ≥ 3. Failures are warnings shown in the picker, not hard errors;
- `mode` matches the background lightness, otherwise warn.

**Where themes live**
- Built-ins: inside the app bundle, read-only.
- User themes: `~/.config/utheme/themes/`, and also any extra folders listed in
  config. Point that at `~/.config/omarchy/themes` or `~/dotfiles/themes` to
  share themes with Omarchy.
- State: `~/.local/state/utheme/` holds the current theme, journal, backups and
  logs. Generated files go in `~/.local/share/utheme/current/`.

Use XDG paths, not `~/Library`, so dotfiles can reference
`~/.local/share/utheme/current/...` on any machine.

---

## 4. Integration architecture

### 4.1 Adapters

Each integration is an **adapter**. Most adapters are a manifest plus
templates, with no Swift code:

```toml
# adapters/ghostty/adapter.toml
id = "ghostty"
name = "Ghostty"
category = "terminal"

[detect]                         # any match = installed
bundle_id = "com.mitchellh.ghostty"
binary = "ghostty"
config_dir = "~/.config/ghostty"

[apply]
tier1 = "native"                 # use [native].ghostty if the theme has one
template = "ghostty.conf.tpl"    # else render this
override = "ghostty.conf"        # but prefer the theme's own file if it ships one
output = "ghostty.conf"          # -> ~/.local/share/utheme/current/ghostty.conf

[hook]                           # how the user's config picks up our file
file = "~/.config/ghostty/config"
line = 'config-file = "~/.local/share/utheme/current/ghostty.conf"'
position = "end"                 # later lines win in Ghostty

[reload]
method = "signal"                # signal | command | applescript | watch | relaunch | none
signal = "SIGUSR2"               # VERIFY on Mac
process = "ghostty"
```

Hardcoded adapters implement a Swift protocol for the cases a manifest can't
express:

```swift
protocol Adapter {
    var id: String { get }
    func detect() async -> Detection            // .installed(version) / .absent / .needsSetup(reason)
    func plan(_ theme: ResolvedTheme) async throws -> [Change]   // pure: no side effects
    func reload() async -> ReloadResult
    func verify(_ theme: ResolvedTheme) async -> Verification    // did it actually take?
}
```

`plan` → `Change` (write file / run `defaults` / AppleEvent / …) is the key
split. All side effects go through one **Applier**, which provides the
transaction, backup, timeout and logging behaviour for every adapter
(manifest-based or Swift) in one place.

### 4.2 Hooking into configs: never own the user's file

utheme **never rewrites a user's config file**. Instead:

1. It generates its own file in `~/.local/share/utheme/current/`.
2. The first time an adapter is enabled, it adds **one include line**, wrapped
   in a marker comment, to the user's config. This needs a one-time consent
   that shows the exact diff. The line points at a stable path, so later switches
   only rewrite utheme's own files.

   ```
   # >>> utheme >>>  (managed by utheme — remove with `utheme unhook ghostty`)
   config-file = "~/.local/share/utheme/current/ghostty.conf"
   # <<< utheme <<<
   ```
3. If the config is a symlink into a dotfiles repo, follow it and say so, so
   the user knows the change lands in their repo. Offer "print the line, I'll
   add it myself" instead.
4. Apps without includes (e.g. VS Code / Zed `settings.json`) get a **minimal,
   format-preserving key edit**: a JSONC-aware edit of one key that keeps
   comments and ordering. It never round-trips the whole file through a
   serializer.

### 4.3 Transactions and safety

A switch runs as follows:

1. **Resolve** the theme and validate it.
2. **Plan**: every enabled adapter returns its `[Change]`, in parallel, with
   no side effects. Any error here aborts before anything is touched.
3. **Stage**: render every file into `current.next/`.
4. **Commit**: atomically swap `current.next/` → `current/` (rename of a
   symlinked dir). Non-file changes (`defaults`, AppleEvents) run after the
   swap, and each records its previous value in the journal.
5. **Reload**: in parallel, with a per-adapter timeout (default 3 s). A slow or
   hung app never blocks the switch.
6. **Verify**, where possible (e.g. read the value back with `defaults read`).
7. Record the outcome in the journal, and show a status dot per adapter in the UI.

Guarantees:
- **Undo**: `utheme undo` and ⌘Z in the picker restore the previous theme from
  the journal, including `defaults` values. The last 20 states are kept.
- **Isolation**: a failing adapter is marked red, and the others still apply.
- **Idempotence**: applying the same theme twice is a no-op, since rendered
  output is diffed before writing.
- **Concurrency**: one switch at a time, behind a lock file. A newer request
  cancels a queued one, so mashing through themes in the picker just works.
- **Clean uninstall**: `utheme uninstall` removes every marker block and
  restores every journaled `defaults` value.
- **`utheme doctor`**: re-detects everything and checks every hook line is
  still present and every generated file is current. It explains each problem
  with a one-click fix.

### 4.4 Security for imported themes

Use Omarchy's rule, made stricter. A theme imported from a URL or git repo
**must not run code**:
- drop every `.lua`, `.vim`, `.js`, `.sh` and `vscode.json` with an extension
  id;
- drop terminal configs that set a command or shell (`command =`,
  `shell =`, `initial-command`, kitty `shell`, alacritty `[terminal.shell]`),
  and keep only colour keys;
- background images are re-encoded before use;
- each dropped file is shown in the import summary.

Built-in themes and themes the user created locally are trusted.

---

## 5. Integration coverage

Tiers: **1** = select the app's own built-in theme, **2** = generate a file and
include it, **2b** = the theme ships its own file, **3** = hardcoded logic.
"Live" means the change shows without restarting the app. Every **VERIFY**
item gets checked on the Mac in M0 or M2.

### macOS itself (all Tier 3, unavoidable)

| Target | Method | Live | Notes |
|---|---|---|---|
| Light/dark appearance | AppleEvent to System Events `appearance preferences` | yes | Needs the Automation permission. Ask for it at the moment it's needed, with an explanation. |
| Accent colour | `defaults write -g AppleAccentColor` + distributed notification | partial | Only 8 accents exist. Map the theme accent to the nearest by OKLCH hue. Some apps need a relaunch (VERIFY). |
| Highlight colour | `defaults write -g AppleHighlightColor` | partial | This one accepts any RGB. |
| Wallpaper | `NSWorkspace.setDesktopImageURL` per screen | yes | Known limitation: only the current Space on each screen. VERIFY workarounds (Spaces iteration, or the wallpaper store on Sonoma+). |
| Menu bar / Dock tint | follows appearance + wallpaper | — | Nothing to do. |

### Terminals

| App | Tier | Hook | Reload |
|---|---|---|---|
| Ghostty | 1 / 2 | `config-file =` | SIGUSR2 or AppleScript (VERIFY) |
| kitty | 1 / 2 | `include` | `kitten @ set-colors --all --configured` if remote control is on, else SIGUSR1 |
| Alacritty | 2 | `[general] import` | file watch (built in) |
| WezTerm | 2 | `color_schemes` + `dofile` of generated lua (trusted, generated by us) | config watch (built in) |
| iTerm2 | 2 | Dynamic Profiles JSON in `~/Library/Application Support/iTerm2/DynamicProfiles` | live, then AppleScript to switch the session profile |
| Terminal.app | 3 | generated `.terminal` profile | AppleScript sets the default and the open windows |
| Warp | 2 | `~/.warp/themes/utheme.yaml` | VERIFY whether it's live |

### Editors

| App | Tier | Method | Reload |
|---|---|---|---|
| Neovim | 1 / 2 | Tiny companion plugin `utheme.nvim` watches `current/neovim.lua` and re-sources it. Uses the native colorscheme if installed, else a generated base16 scheme. | live, every instance |
| VS Code / Cursor / VSCodium | 1 | JSONC key edit of `workbench.colorTheme`. Offer to install the extension (needs a click, never automatic). | live (settings watch) |
| Zed | 1 / 2 | `theme` key edit, or a generated theme JSON in `~/.config/zed/themes/` | live |
| Xcode | 2 + 3 | generated `.xccolortheme` + `defaults write com.apple.dt.Xcode XCFontAndColorCurrentTheme` | relaunch (VERIFY) |
| Helix | 1 / 2 | generated `themes/utheme.toml` + `theme` key | `:config-reload` via signal (VERIFY) |
| Sublime Text | 1 / 2 | `.sublime-color-scheme` + preferences key | live |
| JetBrains IDEs | 1 | VERIFY. Likely only Tier 1 via the `laf` option, relaunch required | relaunch |
| Obsidian | 2 | CSS snippet in each vault's `.obsidian/snippets/` (vaults discovered from `obsidian.json`) | live |

### Shell and CLI tools (mostly env vars, from one generated file)

The shell hook is **one line** in `.zshrc` / `.bashrc`:
`source ~/.local/share/utheme/current/shell.sh`. That file exports `BAT_THEME`,
`FZF_DEFAULT_OPTS` colours, `LS_COLORS` / `EZA_COLORS` (via vivid's format if
installed), `GLAMOUR_STYLE` and so on. New shells pick it up. Already-open
shells get it through a `precmd` hook that re-sources the file when its mtime
changes. That's cheap: one `stat` per prompt.

| Tool | Method |
|---|---|
| bat, delta | Tier 1 theme name, else generated `.tmTheme` + `bat cache --build` |
| fzf, eza/ls, glow | env vars in `shell.sh` |
| starship | generated `[palettes.utheme]` + `palette = "utheme"`. Starship supports one config file, so the hook is a marker-block edit (VERIFY whether it can include) |
| tmux | `source-file` of generated conf + `tmux source-file` on every server socket |
| btop, lazygit, yazi, k9s, zellij, gitui | generated theme file in each app's theme dir + config key (data-only adapters) |
| Claude Code | port Omarchy's `claude.json.tpl` (VERIFY the mechanism on Mac) |
| ctui, ttyp | Today: a generated `themes/utheme.toml` + `theme = "utheme"`. Next: live, via the client protocol (docs/CLIENT-PROTOCOL.md, macOS first), the model integration to point other developers at. |

### Mac desktop and window chrome

| Tool | Method |
|---|---|
| JankyBorders | `borders active_color=0xff… inactive_color=…` (live) |
| SketchyBar | generated `colors.sh` + `sketchybar --reload` |
| AeroSpace | nothing to theme. Skip |
| Raycast, Alfred | Alfred: generated `.alfredappearance` (VERIFY). Raycast: no API, so "Copy theme" opens a Raycast theme deeplink if it supports one (VERIFY), else manual |

### Apps with paste-in themes (manual, but one click)

Slack (sidebar theme string), Discord (no API without mods), Chrome/Arc
(Chrome: generated unpacked theme extension; Arc: none). For these the picker
offers **"Copy for Slack"** and similar buttons, and the status dot is grey
("manual") rather than red.

### Opt-in mods (off by default, warning shown)

Spicetify (Spotify), Vencord/BetterDiscord CSS. Only if already installed. utheme
never installs a client mod.

---

## 6. The menu bar app

`MenuBarExtra` (SwiftUI), with an icon showing the current accent as a dot.

### Popover

```
┌─────────────────────────────────────────┐
│  🔍 Search themes…            ◐ Auto ▾  │
├─────────────────────────────────────────┤
│  ★ Favorites                            │
│  ▣ ▣ ▣ ▣                                │   palette cards: bg, fg, 6 colour chips,
│  All                                    │   wallpaper thumbnail as the card backdrop
│  ▣ ▣ ▣ ▣                                │
│  ▣ ▣ ▣ ▣                                │
├─────────────────────────────────────────┤
│  🎨 Make your own…                      │
│  ● Ghostty  ● Neovim  ● VS Code  ○ Slack│   integration status dots, click for details
│  Undo  ·  Settings  ·  Doctor           │
└─────────────────────────────────────────┘
```

- **Hover a card** for a live mini mockup (a fake terminal + editor + window
  chrome painted in that theme), rendered in the popover. It's instant, with no
  system changes.
- **Click** to apply. **⌥-click** to apply with a 10-second "Keep / Revert"
  countdown, like the macOS display settings.
- Fully keyboard-driven: arrow keys move between cards, Return applies, ⌘F
  searches, ⌘Z undoes. A **global hotkey** opens the picker from anywhere
  (default ⌃⌘T, rebindable), plus a "next/previous theme" hotkey pair.
- Light/dark toggle: **Light / Dark / Auto**. Auto follows macOS appearance
  (or sunrise/sunset) and switches between a theme and its `variant_of` partner.

### "Make your own": the Arc-style picker

Modelled on Arc's Space colour picker:

- A **2D colour pad** (hue × chroma, in OKLCH so steps look even) with 1–3
  draggable dots. One dot sets the accent. A second and third tint the
  background gradient and secondary colours.
- A **Light / Dark / Auto** segmented control, and an **intensity** slider
  (how much the accent tints the background, from neutral grey to strongly
  tinted).
- A **"Generate from wallpaper"** drop zone: drop an image, run k-means in OKLab,
  and the dominant colours become the dots.
- The full palette (16 ANSI colours etc.) is **derived** and **contrast-checked**.
  Hues are spaced around the accent, and lightness is solved per colour to hit
  the WCAG targets against the background. The user never has to pick 22 hex values,
  but an "Advanced" disclosure exposes them all.
- The preview updates live as the dots move. "Save" writes a normal theme
  folder, so it's shareable, git-friendly and Omarchy-compatible.

### Settings window

- **Integrations**: a list of every detected app with a toggle, tier badge,
  last result and "Show hook line" / "Fix" / "Unhook". Undetected apps are
  listed below, greyed out ("Install X to theme it").
- **Sources**: theme folders, plus import from URL / git / base16 YAML /
  iTerm2 `.itermcolors` / Omarchy theme repo.
- **Schedule**: Auto mode, and optional time-of-day themes.
- **Launch at login** (`SMAppService`), update channel (Sparkle).

### First run

1. Detect apps, then show the list: "utheme can theme these 9 apps."
2. Per-app consent, showing the exact hook line it will add, with "Do it" /
   "Show me the line" / "Skip".
3. Pick a starting theme. Default is the theme closest to what Ghostty and
   Neovim already use, so nothing jarring happens on first apply.

---

## 7. CLI

The same engine, as a separate executable target (`utheme`), installed by the
cask:

```
utheme list [--json]            utheme set <name> [--only ghostty,nvim] [--dry-run]
utheme current                  utheme next / prev [--family]
utheme undo                     utheme import <url|path>
utheme doctor [--fix]           utheme hook <adapter> / unhook <adapter>
utheme adapters                 utheme new --from-wallpaper img.jpg
utheme uninstall
```

`--dry-run` prints the full plan (every file diff and `defaults` change). The
app and CLI share the lock and journal, so they never fight.

---

## 8. Code layout

Swift Package, macOS 14+:

```
utheme/
  Package.swift
  Sources/
    UThemeKit/          # engine: model, palette derivation, templates, applier, journal
      Theme/            # colors.toml + utheme.toml parsing, validation, OKLCH maths
      Template/         # Omarchy .tpl renderer + base16 mustache renderer
      Adapters/         # manifest loader + hardcoded Swift adapters
      Apply/            # planner, stager, transaction, reloaders, journal
    utheme/             # CLI (swift-argument-parser)
    UThemeApp/          # menu bar app (SwiftUI) — Xcode project wraps this target
  Resources/
    themes/             # built-in themes (Omarchy-format folders)
    adapters/           # adapter.toml + *.tpl per app
  Tests/
    UThemeKitTests/     # golden renders, Omarchy parity, contrast, transaction/rollback
    Fixtures/           # sample user configs (with comments, symlinks, weird formatting)
  integrations/
    utheme.nvim/        # tiny Neovim plugin
```

Dependencies are kept to a minimum: TOMLKit (or a small TOML parser),
swift-argument-parser and Sparkle.

---

## 9. Testing (robustness is the whole point)

- **Omarchy parity**: for every built-in theme × every shared template, the
  render matches `omarchy-theme-set-templates` byte for byte. Generate the
  expected outputs on the Omarchy box and commit them as fixtures.
- **Adapter golden tests**: fixture config → hook insertion → expected file,
  covering comments, CRLF, missing trailing newline, symlinked configs,
  read-only files and existing marker blocks.
- **Transaction tests**: inject a failure at each step and assert the
  filesystem and journal are fully restored.
- **Contrast tests**: every built-in theme passes validation.
- **Fuzz** the JSONC key editor (output must parse and keep every other byte).
- **Manual matrix** before each release: each Tier 3 adapter on the current
  and previous macOS version.
- CI: GitHub Actions macOS runner, `swift test`.

---

## 10. Milestones

**M0: engine + CLI, the proof.** Parse Omarchy themes, palette derivation,
template renderer with parity tests, transaction/journal/undo, and adapters
for macOS appearance, wallpaper, Ghostty, Neovim (+ `utheme.nvim`) and the
shell file. Run all the VERIFY items for these. *Done when `utheme set` and
`utheme undo` work on the Mac.*

**M1: menu bar app.** Popover grid, hover preview, click to apply, undo,
global hotkey, integration status dots, first-run flow.

**M2: breadth.** Terminals (kitty, Alacritty, WezTerm, iTerm2, Terminal.app),
VS Code/Zed/Xcode, bat/delta/fzf/eza/starship/tmux/btop/lazygit, accent and
highlight colours, JankyBorders/SketchyBar. Native support in ctui and ttyp.

**M3: make your own.** The Arc-style pad, palette derivation solver,
generate from wallpaper.

**M4: import + sharing.** base16 / iTerm2 / Omarchy-repo / URL import with
the security filter. Shared theme folder with dotfiles.

**M5: release.** Notarization, Sparkle, Homebrew cask, Auto mode and
schedules, doctor polish, docs for writing an adapter. Going public and
publishing need an explicit go-ahead.

---

## 11. Open questions (resolve on the Mac)

1. Ghostty's live reload mechanism on macOS (signal vs AppleScript vs neither).
2. Whether accent colour changes apply live, or need a logout or app relaunch.
3. Wallpaper on all Spaces: is there a supported way?
4. Can starship include a second config, or is a marker block unavoidable?
5. Licensing of built-in themes: each palette keeps its upstream licence,
   recorded in `utheme.toml`. Omarchy's own themes are MIT.
6. Should the Omarchy box get the same **CLI** (Linux build of UThemeKit
   delegating to `omarchy-theme-set`), so `utheme set` works the same on both
   machines? Probably later, a thin wrapper.

---

## 12. Decisions made while building

- **Zero dependencies.** It ships its own small TOML reader, JSONC editor, PNG writer and
  argument parser, so the CLI and app build anywhere `swift build` works, with nothing to fetch.
- **Terminals always get the generated palette, not a native theme name.** For a terminal
  the 16 colours *are* the theme, so the generated file is exact, and a wrong native
  name (names drift between app versions) would silently fall back to defaults. Tier 1
  (native names) is used where it adds something the palette can't: editors (Neovim,
  VS Code, Helix, Zed) and bat.
- **Shell integration recolours open terminal windows with OSC sequences** (Omarchy's
  `omarchy-theme-osc`) at the next prompt. This covers terminals utheme can't configure.
- **Neovim needs no plugin.** The hook `dofile`s a generated loader that watches
  `~/.local/share/utheme` for the `current` swap.
- **Undo re-applies the previous theme** instead of replaying file snapshots. Generated
  files are a pure function of the theme, and the original values of user settings live
  in the baseline (used by `disable`/`uninstall`).
- **Imported themes are filtered at import time**, using Omarchy's rule made stricter.
  Theme-shipped per-app overrides are also sanitised again when used (`override_deny`).
- **The app is AppKit-hosted** (NSStatusItem + NSPopover + SwiftUI views), not
  `MenuBarExtra`, so the global hotkey can toggle it and right-click can show a menu.
- **In Auto mode, picking a theme sets the preference for its mode**, and it only
  applies right away if it matches the current appearance.
- **Scrollback keeps old colours, so some integrations offer colour styles** (decided
  2026-10-18, after Claude Code in Ghostty showed old-theme colours above the visible
  screen). *The problem:* an app that prints into the terminal (rather than taking over
  the whole screen) leaves its text in the scrollback with the colours it was drawn in.
  Exact RGB colours stay as they were forever, because the app can't repaint the
  scrollback. Colours that name a palette slot (the 16 ANSI colours, default fg/bg) are
  looked up again by the terminal, so they follow a switch, scrollback included.
  *The decision:* an integration may declare **colour styles** (`[[style]]` in its
  adapter.toml), and the user picks one per integration (`utheme style <id> <style>`,
  stored under `[styles]` in config.toml; a nested, per-tool setting). The usual pair is
  `palette` (refer to the terminal's colours; history recolours; colours limited to the
  16 slots, accents snap to the nearest one with `{{ ansi key }}`) and `exact` (the
  theme's own RGB and blends; history keeps the old colours). [[file]] entries can be
  limited to one style (`style = "palette"`), and templates see `{{ style }}` and
  `{{#if style.<id>}}`. Vendored Omarchy templates stay untouched as the `exact` style,
  so parity holds.
  - **Claude Code** is the first: `palette` is the default (base `dark-ansi` for every
    theme, light ones too, plus overrides that use utheme's slot meanings: 0 background,
    7 foreground, 8 muted, 15 bright foreground). `light-ansi` assumes slot 0 is dark
    text: its code/diff highlighter draws plain code with `foreground = dark ? 7 : 0`,
    which on utheme's light themes is the background, so identifiers vanished
    (fixed 2026-11-20). With an ANSI base the highlighter is ANSI too (bright 9–14 and
    8 for comments), the same in both bases.
  - **May need the same treatment later** (any tool whose output stays in the
    scrollback with RGB colours): the shell integration's bat and delta when a theme
    names a native bat theme (`BAT_THEME=ansi` already follows the palette), glow,
    prompts or `LS_COLORS`/eza colours with hex values, and other inline TUIs. Add
    styles to those adapters when someone notices it. Full-screen apps (Neovim, Helix,
    btop, ttyp, ctui) repaint everything on a switch and don't need styles.
- **A theme store and share codes** (decided 2026-10-18): the picker shows installed
  themes only (8 starters, plus the user's own), the Store installs the rest, and a
  `ut1-` share code carries a theme's 22 colours, nothing else. Rules, code format and
  CLI: [docs/STORE.md](docs/STORE.md).
  - **Considered and not done:** keep exact colours *and* recolour history by putting
    them in spare 256-colour slots (`ansi256(N)`, which Claude Code accepts) and having
    the terminal adapters set `palette = N=…`. That would change those slots for every
    other program, only works in terminals utheme configures, and ties two
    integrations together. Revisit if `palette` looks too coarse.

## 13. Switch transition (experimental)

Hotkey switches (next / previous theme) can play a short transition so the change feels
physical even inside another app (`Sources/UThemeApp/Transition/`). One click-through,
non-activating panel per screen sits just under the menu bar (level `mainMenu - 1`: over the
Dock and every app, on every Space and over full-screen apps; the menu bar stays so you see
it change too). The apps blur (an `NSVisualEffectView` behind the window, no screen
capture) and dim while the current wallpaper zooms in over them; a tilted wipe with a light
edge sweeps the new wallpaper in from the right with a little parallax, and a card names the
theme with its palette; the real switch commits as the wipe starts so terminals recolour
underneath; then everything fades out onto the apps in the new theme (~1.25 s). `Fade`
(and Reduce Motion) is the same without movement (~0.8 s). A theme without a picture shows
its generated gradient (`WallpaperGenerator`).

- The timing is a pure function (`TransitionTimeline`, `WipeGeometry` in the core,
  TransitionTests); the app samples it at 120/s into Core Animation keyframes, so the
  render server plays it and the main thread does nothing per frame. Pictures are decoded
  off the main thread at screen size and the last four are cached.
- A new press while one plays commits the old switch at once and starts the next from the
  desktop already showing (skipping the intro).
- AppModel's `transition` seam (shared with the wallpaper track) is set by AppDelegate to
  `ThemeTransition.seam`. Settings (UserDefaults, app only): `transitionEnabled` (on),
  `transitionStyle` (`swipe` / `fade`), `transitionSpeed` (1; 0.5 is half speed).
- `UThemeApp --window-snapshot <dir> transition` draws key frames of both styles to PNGs.
