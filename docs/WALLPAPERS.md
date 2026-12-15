# Wallpapers per theme

Any theme, built-ins included, can have several wallpapers. One is chosen per theme, and
the wallpaper integration (`macos-wallpaper`) sets that one on every switch.

## A theme's wallpapers (`ThemeWallpapers.list`)

In this order:

1. **The theme's own** `backgrounds/` pictures, by file name. Id `theme/<file>`.
2. **Linked pictures** in `~/.config/utheme/wallpapers/<theme-id>/`, by file name. Id
   `linked/<file>`. Linking hard-links the user's file there (instant, no space), or copies it
   when it's on another volume. The original is never moved, changed or deleted; removing a
   linked picture deletes only utheme's link or copy (only inside that folder). A second
   picture with the same name but different contents gets "name 2.jpg"; the same one again is
   reused.
3. **Generated**, the automatic gradient from the palette (`WallpaperGenerator.png`, the
   "glow" style, file in `~/.local/share/utheme/wallpapers`), only when the theme has no
   pictures of its own and `generated_wallpaper` is on. Id `generated`. It can't be removed.

"Generate" in the + menu (or `utheme wallpaper generate [glow|diagonal|horizon]`) saves a
gradient variant from the palette as a linked picture, `generated-<style>-<palette hash>.png`,
shown as "Diagonal gradient" etc. An edited theme gets a new file (macOS caches by path).

## The chosen one

Stored in config.toml, `[chosen_wallpapers]`: theme id → entry id. **Default: none** (owner,
2026-11-26): a theme brings no wallpaper unless one was picked for it, or its own utheme.toml
names one (`[macos] wallpaper`; the Studio names the first picture you add, the maker the
picture the colours came from). No built-in or
imported theme names one. With none, switching puts the person's own picture back if utheme
had changed it, else leaves the desktop alone. The strip's "None" tile and
`utheme wallpaper set none` go back to none, at once for the applied theme (stored as
`"none"` only for a theme that names a wallpaper of its own). With `wallpaper = false`
(Settings → Use the theme's background) no theme sets one. Picking, linking or generating a picture chooses
it, and turns the wallpaper integration on if it was off (picking is the opt-in). Choosing, linking or
removing the chosen picture of the applied theme re-applies just the wallpaper
(`apply(only: ["macos-wallpaper"])`, no history, no install).

Engine: `wallpapers(for:)`, `linkWallpaper(_:to:)`, `generateWallpaper(_:for:)`,
`unlinkWallpaper(_:from:)`, `setWallpaper(_:for:)`, `nextWallpaper(_ step:)` (current theme,
wraps). Names accept the id, the file name, the display name or a 1-based number.

## Wallpapers macOS doesn't name

For a dynamic wallpaper (aerials, the Sonoma-style landscapes, plain colours) there is no
picture file: `NSWorkspace.desktopImageURL` returns the stand-in
`/System/Library/CoreServices/DefaultDesktop.heic` and System Events says "missing value".
`DesktopPicture.known` turns both into nil, and every reader goes through it: the switch
transition draws the themes' gradients, and "use my wallpaper" says it has nothing to read.
The wallpaper integration can't save such a wallpaper, so it can't put it back either. It
says so in the preview, the switch's notes and `utheme doctor`, and on disable leaves the
desktop as it is, to be chosen again in System Settings → Wallpaper.

## Follow my wallpaper

Linked pictures live under `~/.config/utheme`, so `WallpaperTheme.isUthemeImage` treats them
as utheme's own: setting one never triggers a wallpaper-theme remake.

## Hotkeys

Named hotkeys live in config.toml `[hotkeys]` (`HotkeyAction`; "" turns one off; Settings →
General). Adding one is a case in `HotkeyAction` plus its action in `AppDelegate.perform`.

| Action | Default | Does |
|---|---|---|
| `next_wallpaper` | ⌃⌘W | the current theme's next wallpaper |
| `next_theme_wallpaper` | ⌃⌘N | the next theme in the rotation (installed favourites if two or more, else installed themes, `Engine.rotation`), with its chosen wallpaper |

The picker stays on ⌃⌘T, next/previous theme on ⌃⌘] / ⌃⌘[. ⌃⌘ chords are rare in
apps, but Finder has two of these: ⌃⌘N (New Folder with Selection) and ⌃⌘T (Add to Sidebar).

Both hotkeys go through `AppModel.transition` (from picture, to picture, theme, commit), the
seam a full-screen transition plugs into; with none plugged in they commit at once.

## Where to change them

- Picker detail column: a strip of thumbnails under the swatches. Click to choose, + to add
  pictures or generate a gradient, drop picture files on the strip, right-click to remove.
- Settings → Appearance → Wallpaper: the same strip for the current theme.
- CLI: `utheme wallpaper [list|add <file>...|generate [style]|set <name>|remove <name>|next|prev] [--theme T]`.
