# Theme store, share codes and (later) community themes

Decided 2026-10-18 with the owner. Everything in the store is free; "install" is a
deliberate, satisfying step, not a purchase.

## What the user sees

- **The picker shows installed themes only**, plus the user's own themes (made in the
  maker, imported, or in their theme folders). A new install starts with **8 starter
  themes**: Tokyo Night, Catppuccin, Catppuccin Latte, Gruvbox, Nord, Everforest,
  Kanagawa, Rosé Pine (two light, six dark).
- The last tile in the picker grid is a **+** card, "Get themes". It opens the **Store**.
- **Store** (a tab in the Settings window, first in the sidebar order after
  Integrations): every theme utheme knows, as the same `ThemeCard`s the picker uses,
  with search and the dark/light filter. Each card has **Install** (or **Installed ✓**
  and, on hover, **Remove**). Installing is instant and the theme appears in the
  picker; clicking a not-installed card previews it like ⌥-click does in the picker
  (ten-second trial) so people can try before installing.
- At the top of the Store: **Import code…** — paste a share code, see the preview,
  **Install**. Also accepts a file, folder or git URL like `utheme import` does.
- Every theme card's context menu (picker and store) has **Copy share code**. The maker
  shows the code after saving.

## Rules

- **Installed set** lives in config.toml: `installed = ["tokyo-night", …]` (theme ids).
  When the key is missing (fresh install, or upgrading from a version without the
  store), it means: the starter set, plus the current theme, favourites, `dark_theme`
  and `light_theme`, so nobody loses a theme they use. It's written out the first time
  the config is saved.
- **User themes are always installed** (`ThemeOrigin.user`: `~/.config/utheme/themes`,
  extra `theme_dirs`). Removing one from the picker is not offered; delete the folder.
- **Removing** a built-in only hides it; nothing is deleted. The current theme can't be
  removed (switch first); removing a favourite also unfavourites it.
- `utheme set <id>`, auto mode and `next/prev` install a theme on use if it isn't yet
  (`set` is explicit intent). `next/prev` only cycle installed themes.
- The catalog is the bundled built-ins today. It's an interface (`Catalog`) so a remote
  community index can be added later without changing the store's UI or rules.

## Share codes

A theme's colours in one short string people can paste in chat:

```
ut1-<base64url, no padding>
```

Payload (binary, little-endian where it matters):

| bytes | field |
|---|---|
| 1 | version = 1 |
| 1 | flags: bit 0 = light |
| 1 + n | name: length n (≤ 64) then UTF-8 |
| 22 × 3 | RGB, in this order: background, foreground, accent, cursor, selection_background, selection_foreground, color0 … color15 |
| 4 | CRC-32 (IEEE) of everything before it |

About 100–120 characters. Decoding validates the version, lengths and CRC (a typo is a
clear error, never a wrong theme). A code carries **colours only**: no files, paths,
wallpapers or scripts, so importing one is safe by construction (SAFETY.md, DESIGN §4.4).
Importing writes an Omarchy-format theme folder (`colors.toml`, plus `light.mode` for
light themes and a `utheme.toml` with the name and `source = "share code"`) into
`~/.config/utheme/themes/<slug>`, with `-2`, `-3`… on a clash. Importing the same code
twice finds the existing identical theme instead of making a copy (a built-in's own
code finds the built-in and installs it).

Details settled while building: names are limited to letters, digits, spaces and
`-_.,&+!?()'#` (names end up in generated files' comments, so no line breaks, quotes,
slashes or `*`); the encoder replaces anything else with a space. Whitespace inside a
pasted code is ignored, and unknown flag bits are an error. A ten-second trial or an
undo doesn't install (`Engine.apply(install:)` defaults to `recordHistory`).

In the app (written on Linux, not yet compiled): clicking an installed card in the Store
applies it; the Store's trial banner offers Revert / Keep and Install. A refused Remove is
disabled with `Engine.removeRefusal`'s reason as its tooltip. The + card is reachable with
the picker's arrow keys (it's the last tile; Return opens the Store).

Themes whose `colors.toml` lacks some of the 22 keys use utheme's resolved palette
(Palette.swift already fills cursor/selection/color0–15), so every theme has a code.

## CLI

```
utheme list [--all]                  installed themes (--all: the whole catalog, marked)
utheme store [--dark|--light] [--json]   the catalog with installed marks
utheme add <theme>...                install (show in the picker)
utheme remove <theme>...             hide a built-in again
utheme code <theme>                  print its share code
utheme import <code|file|folder|git-url>   codes are detected by the ut1- prefix
```

## Community (later, not built yet)

A mini marketplace of codes, so no theme files or code ever change hands:

- A public index, `community.json`: entries `{code, name, author, tags, added}`. Hosted
  as a public GitHub repo (e.g. `andples/utheme-community`) served raw; submissions are
  pull requests or an issue form that a bot turns into one; the owner reviews them.
- The Store gets a **Community** section fed by that index through the same `Catalog`
  interface, cached for offline use, with the same Install button.
- Needs the owner's decisions first: making a repo public, moderation, and whether the
  app fetches anything over the network (today utheme makes no network requests except
  `utheme import <git-url>`).

## Testing

Kit: starter/migration rules, install/remove/set-installs, `list`/`next` limits, share
code round trip for every built-in (decode(encode(t)) gives the same 22 colours, name and
mode), CRC/length/version errors, import idempotence and id clashes, and that a code
import writes nothing outside `~/.config/utheme/themes`. App (Mac only): the + card, the
Store tab, install/remove reflected in the picker at once, import code preview, copy code.
