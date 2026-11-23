# utheme

One theme, applied everywhere on your Mac: terminals, editors, shell tools,
wallpaper, light/dark and the accent colour. You pick it from a menu bar app,
or from the `utheme` command. utheme uses Omarchy's theme format, so the same
themes work on both systems.

- **400+ built-in themes**: Omarchy's 22, 54 hand-made from popular themes' own colours
  (Catppuccin, Tokyo Night, Rosé Pine, Kanagawa, Nightfox, Dracula, Solarized, GitHub, Ayu,
  ...) and 341 Base16/Base24 schemes. A new install shows 8; the Store has the rest.
  Plus any Omarchy theme folder or git repo, base16/base24, iTerm2 and Ghostty theme files.
  Every bundled theme's author and licence is in [CREDITS.md](CREDITS.md).
- **Make your own** with an Arc-style colour pad. The full palette is derived
  and checked for readability.
- **It never wipes your settings.** Nothing is touched until you turn an integration
  on, and you see the exact edit first. utheme only adds one marked block or changes
  one setting. Every edit is checked, backed up and read back, and turning an
  integration off restores the original while keeping anything you changed yourself.
  See [SAFETY.md](SAFETY.md).

Free. Optional donations; nothing is forced on you.

## Integrations

| | |
|---|---|
| macOS | light/dark, accent + highlight colour, wallpaper (the theme's own or a generated gradient) |
| Terminals | Ghostty, kitty, Alacritty, iTerm2, Warp, WezTerm (one manual step), Terminal.app (experimental) |
| Editors | Neovim (live), VS Code, Cursor, VSCodium, Windsurf, Zed, Helix, Xcode (experimental) |
| Shell & CLI | zsh/bash (bat and delta with a generated syntax theme, eza, fzf, glow, zsh-autosuggestions, man pages, LS_COLORS, plus live recolouring of open terminal windows), git (optional: off until you turn it on), tmux, btop, Claude Code, ctui, ttyp |
| Browsers | Zen Browser (every profile; applies when Zen next starts) |
| Desktop & apps | JankyBorders, SketchyBar, Obsidian, Peek |
| Paste-in | Slack and others: right-click a theme → Copy Slack Theme |

Tools that use the terminal's 16 colours (lazygit, eza, ls, starship's
defaults, git) follow the terminal automatically.

## Install

```sh
./scripts/build-app.sh --install   # builds utheme.app into /Applications
```

Open utheme from Applications. The welcome screen walks you through choosing
integrations. To get the command in your shell, use Settings → General →
Install `utheme` Command.

## Use

- Click the dots in the menu bar, or press **⌃⌘T** anywhere. Move with the arrow keys
  or **h j k l**, **Return** or **Space** applies, **P** opens the large preview,
  **/** searches, **Tab** cycles All / Dark / Light, **⌘P** hides the detail column, **Esc** closes, **?** lists every key (undo, settings,
  next/previous, **S** for a random theme, wallpaper, folder rename/ungroup…), also in the
  large preview. A small dice beside the filter applies a random theme too. Clicking another app closes it too.
  The picker opens in the middle of the screen under the mouse with the rest dimmed
  (like Peek), so it works over full-screen apps and with the menu bar icon hidden.
  The right-hand column shows the hovered theme large, with all its colours and actions;
  **⌘P** hides it for a wider grid.
- **Theme arc:** **⌃⌘Y** (Settings → General, config `arc_hotkey`; empty turns it off)
  shows your themes as a crescent of cards, favourites first, the current one marked.
  **← →** / **h l**, scrolling or a two-finger swipe turn it; **Return**, **Space** or a
  click on the middle card applies, **P** opens the large preview, **Tab** switches
  All / Favourites, **?** lists the keys, **Esc** or a click away closes. Like ⌘-Tab: keep
  ⌃⌘ held and tap **Y** again to step, let go to apply. Resting on a card tints the arc in
  its colours. Settings → Picker style **Arc** (`picker_style = "arc"`) makes ⌃⌘T open
  the arc instead of the grid. Also in the menu bar icon's right-click menu.
- **Large preview:** **P** (or a click on the code preview, or ⤢) shows the theme on a whole
  Mac desktop filling the screen: wallpaper, menu bar, accent-coloured folders and themed
  apps (desktop), tmux, btop and lazygit (terminal), and a full editor. **↑ ↓** switch
  pages, **← →** the previous/next theme in the picker's order, **Return** or **Space**
  applies, **S** shows a random theme, **?** lists the keys, **P** or **Esc** go back. It's drawn at your screen's real size (as sharp as
  real windows) on any display.
- Settings: **⌘1–⌘5** switch pages (Integrations, Appearance, Themes, General, Maintenance). Maker: **⌘S** save, **⏎** save & apply, **⌘D** dark/light,
  **⌘R** shuffle, **⌘O** image, **⇧⌘W** wallpaper. **⌘W** / **Esc** close windows.
- **Folders:** drag a theme onto another to make a folder, onto a folder to add it,
  and out of an open folder to take it out. Click the folder name to rename it.
  The Dark / Light filter keeps folders and shows only what matches inside them.
- **⌥-click** a theme (or press **T**) to try it for ten seconds.
- **⌃⌘]** / **⌃⌘[** switch to the next or previous theme (favourites first).
- **Wallpapers per theme**: any theme can have more pictures. In the picker's detail
  column, click **+** (or drop pictures on the row) to link them: they're hard-linked or
  copied into `~/.config/utheme/wallpapers/<theme>/`, never moved. **+** also generates
  gradients from the theme's colours. Click a picture to use it with that theme,
  right-click to remove it. **⌃⌘W** cycles the current theme's wallpapers, **⌃⌘N** goes to
  the next theme (favourites first) with its wallpaper (Settings → General to change or
  turn off). CLI: `utheme wallpaper add ~/Pictures/sea.jpg`, `utheme wallpaper next`.
  Details: docs/WALLPAPERS.md.
- **Auto mode** (Settings → Appearance) follows macOS light/dark.
- **Follow my wallpaper** (Settings → Appearance, or the maker) makes a theme from the
  desktop picture whenever it changes and switches to it, with the picture as its
  background. Light for a bright picture, dark otherwise (or as macOS is, with Auto mode).
  Once: "Use My Wallpaper" in the maker, or `utheme new --from-wallpaper --apply`.

```sh
utheme list                    # installed themes (--all: every theme)
utheme set tokyo-night         # switch (-n shows the plan without doing it)
utheme undo
utheme random                  # any installed theme but the current one
utheme pick                    # choose in the terminal (same keys and folders)
utheme open                    # open the menu bar picker
utheme setup                   # choose integrations
utheme enable ghostty neovim   # shows the exact edit, then asks
utheme doctor --fix
utheme new --accent '#ff6b9d' --name "Hot Pink" --apply
utheme import https://github.com/someone/omarchy-sunset-theme
utheme theme-dir add ~/.config/omarchy/themes
utheme style claude-code       # colour styles an integration offers
utheme style claude-code exact
```

**Colour styles.** Text an app has already printed stays in your terminal's
scrollback in the colours it was drawn in. Some integrations can draw with your
terminal's palette instead, so a switch recolours the scrollback too. Claude Code
does this by default (`palette`); `utheme style claude-code exact` uses the theme's
exact colours instead, at the cost of the scrollback keeping the old ones.

**Store and share codes.** The picker shows the themes you've installed, plus your own.
A new install starts with eight (Tokyo Night, Catppuccin, Catppuccin Latte, Gruvbox,
Nord, Everforest, Kanagawa, Rosé Pine); the rest are in the **Theme Store**, free: the
picker's **+** card, **Get Themes…** in the menu bar menu, or `utheme store --open`. It's
its own window: a daily featured theme, shelves per collection, search by name, author or
collection, sorting, a page per theme with its desktop / terminal / editor previews,
licence and source, and **P** for the full-size preview (**Space** / **Return** install
or apply). Switching to a theme
installs it, and removing one only hides it. A share code is a theme's colours in
one short line (`ut1-…`) you can paste in a chat; it carries nothing but colours, so
importing one is safe. Details in [docs/STORE.md](docs/STORE.md).

```sh
utheme store --dark            # every theme, ✓ marks the installed ones
utheme store --collections     # the libraries themes come from
utheme store catppuccin --sort recent
utheme store --open nord       # the Store window on Nord's page
utheme add lumon miasma        # install (show in the picker)
utheme remove hackerman        # hide again; nothing is deleted
utheme code nord               # print Nord's share code
utheme import ut1-AQAETm9yZ…   # a code becomes a theme in ~/.config/utheme/themes
```

## Files

| | |
|---|---|
| `~/.config/utheme/config.toml` | settings and which integrations are on |
| `~/.config/utheme/themes/` | your themes (Omarchy format) |
| `~/.config/utheme/templates/` | override any template by file name |
| `~/.config/utheme/adapters/` | add your own integration (an `adapter.toml` + templates) |
| `~/.local/share/utheme/current/` | the generated files apps include (a symlink, swapped atomically) |
| `~/.local/state/utheme/` | history, the originals of everything utheme changed, backups, log |

## Development

```sh
swift build && swift test       # macOS
./scripts/linux-test.sh         # engine + CLI on Linux, in Docker
```

See [DESIGN.md](DESIGN.md) for how it works, and [TESTING.md](TESTING.md) for the
macOS verification checklist. Includes material from
[Omarchy](https://github.com/basecamp/omarchy) (MIT); see [NOTICE](NOTICE).
