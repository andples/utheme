# Theme store, share codes and (later) community themes

Decided 2026-10-18 with the owner. Everything in the store is free; "install" is a
deliberate, satisfying step, not a purchase.

## What the user sees

- **The picker shows installed themes only**, plus the user's own themes (made in the
  maker, imported, or in their theme folders). A new install starts with **8 starter
  themes**: Tokyo Night, Catppuccin, Catppuccin Latte, Gruvbox, Nord, Everforest,
  Kanagawa, Rosé Pine (two light, six dark).
- The last tile in the picker grid is a **+** card, "Get themes". It opens the **Store**.
- **The Store** is its own window (2026-11-20; it used to be a Settings tab), described
  below. Installing is instant and the theme appears in the picker.
- Every theme card's context menu (picker and store) has **Copy share code**. The maker
  shows the code after saving.

## The Store window

Built 2026-11-20 (the owner: "it should have its own dedicated menu. It should be better").
A normal, resizable window that can go full screen; like the Studio, utheme gets a Dock
icon and a ⌘-Tab entry while it's open. Ways in: the picker's **+** card (and **+** / ⌘I
in the picker), the status menu's **Get Themes…**, the app menu (⇧⌘I), Settings →
Themes → Open the Theme Store, and `utheme store --open [<theme>]` / `utheme open store`
(launch arguments `--store [<id>]` when the app isn't running, the
`com.andples.utheme.store` distributed notification when it is: `StoreRequest`, the same
path as `StudioRequest`).

- **Sidebar:** Discover; Browse (All Themes, Dark, Light, Installed, with counts);
  Collections (one per library, `ThemeMeta.collection`; a built-in without one is
  "Omarchy", the user's own without one "Your Themes"; Omarchy first, the user's last);
  Share → Import Code. `[` / `]` step through it.
- **Discover:** a "Theme of the day" banner (a featured theme, a different one each day,
  stable within the day) with its desktop scene, Install / Apply, Try and Details; then
  shelves: Featured (themes tagged `featured`, else the starter set and the rest of
  Omarchy), New (only when at least three themes have an `added` date), one per
  collection with See All, and For Light Mode.
- **Grids** (All, Dark, Light, Installed, a collection, or search results from anywhere):
  cards with a small picture of the theme's desktop scene (the large preview's own
  `SceneCanvas`, rendered once and cached), name, collection · author, and **Install** /
  **Installed ✓** (Remove on hover; a refused Remove is disabled with the kit's reason).
  Sort: Name, Collection, Recently Added. Search looks at name, id, author, collection,
  family, mode and tags (every word must match); names that match come first.
- **A theme's page** (click a card, or `o`): the large preview's three pages at the top
  (↑ ↓, 1–3 or the dots; double-click or P for full size), then name, collection ·
  author · mode, Install / Remove, Try (the ten-second trial), Apply, and a ··· menu (Copy
  Share Code, Open in Studio, Open Source Page, Show in Finder). About: collection (a link
  to it), author, licence, source (a web link when `source` is http(s), opened in the
  browser), mode, the macOS accent utheme will pick, wallpapers, tags, share code (Copy).
  Colours: the five named swatches with hex, and colour0–15. Its family (the light/dark
  partner via `variant_of`, or the same `family`) and "More from <collection>".
- **Large preview:** P on a selected card, or on a theme's page: the same stage as
  the picker's (pill with ‹ ›, Apply ⏎ / space, esc / P; page dots) filling the Store window, or the
  screen in full screen. ← → walk the grid's order (or the shelf).
- **Import Code:** paste (or the Paste button) a `ut1-` code: the theme appears on the
  large preview's desktop / terminal / editor pages before anything is written, with
  **Install**. Bad codes say why inline. Files, folders and git URLs import as before
  (Choose File…). The field keeps its text while you look around the Store.
- **Keys:** arrows / hjkl move (Discover: along a shelf, ↑ ↓ between shelves), ⏎ or space
  installs (applies when already installed), P large preview, `o` the theme's page, `t` try,
  `e` Open in Studio, ⌘C copy share code, `/` or ⌘F search (↓ / ⏎ back to the grid),
  esc backs out (search → selection → close the window).
- A trial shows a banner (Revert / Keep and Install); messages show under the header.

**Speed.** The catalog is indexed once per change (`StoreIndex`: collection, lowercased
search text and date per theme), so search and sort are a filter over prepared strings.
Grids are `LazyVGrid`s. A card's scene picture is rendered on the main thread
(`ImageRenderer`, ~25 ms each in a release build) one per main-loop turn, newest request
first, only after cards stop appearing for 70 ms (so scrolling never waits for a
render), dropped when the card scrolls away, and kept in an `NSCache` (~190 MB cap).
Measured 2026-11-20 with 500 synthetic themes plus the 22 built-ins (release build,
M2 Pro, offscreen window 1240×820; `UThemeApp --window-snapshot <dir> perf`):

| what | time |
|---|---|
| model + index for 522 themes | ~100 ms (index alone: 3 ms) |
| first layout + draw of All | 51 ms |
| first screen of previews (16 cards) | 0.8 s, 27 ms each |
| scrolling top → bottom, 300-pt steps, layout + draw each | median 14 ms, p95 21 ms, max 27 ms |
| a search keystroke | 1–7 ms filtering; 5–55 ms with relayout and draw |
| changing the sort | 4 ms; ~39 ms with relayout and draw |

`UTHEME_STORE_SYNTHETIC=500` adds the fake themes (`SyntheticCatalog`) to a running
app's Store for trying it by hand; they can't be installed or applied.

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

In the app: clicking a card opens its page; ⏎ (or Install) installs; a refused Remove is
disabled with `Engine.removeRefusal`'s reason as its tooltip. The + card is reachable with
the picker's arrow keys (it's the last tile; Return opens the Store).

Themes whose `colors.toml` lacks some of the 22 keys use utheme's resolved palette
(Palette.swift already fills cursor/selection/color0–15), so every theme has a code.

## CLI

```
utheme list [--all]                  installed themes (--all: the whole catalog, marked)
utheme store [<search>] [--dark|--light|--installed] [--collection C]
             [--sort name|collection|recent] [--json]
                                     the catalog with installed marks, collection, author
utheme store --collections [--json]  the libraries and their counts
utheme store --open [<theme>]        the Store window (on that theme's page)
utheme open store                    the Store window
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

Store window (StoreIndexTests, Linux-testable): collections and their order, search
over author / collection / tags, ranking, scopes, the three sorts, Discover picks and the
daily hero, families, web-only source links, `added`, StoreRequest round trips, and 500
themes indexed and queried well under a frame. Kit: starter/migration rules, install/remove/set-installs, `list`/`next` limits, share
code round trip for every built-in (decode(encode(t)) gives the same 22 colours, name and
mode), CRC/length/version errors, import idempotence and id clashes, and that a code
import writes nothing outside `~/.config/utheme/themes`. App (Mac only): the + card, the
Store window (TESTING.md §6e), install/remove reflected in the picker at once, import code preview, copy code.
