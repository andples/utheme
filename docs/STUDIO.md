# Theme Studio: a full-screen place to make themes (phases 1–3 built)

Planned 2026-11-20 at the owner's request: "lean more into theme creation, with more
previews and better tools, in a full-screen app; it must not be the main way people use
utheme, but they should be able to work through it too." Phases 1–3 are built (see "Phases").

## Purpose

The maker (`MakerView`: colour pad with up to three dots, mode, intensity, "All
colours" disclosure) is good for "give me a theme in ten seconds". The Studio is
for people who want to **shape every colour and see it everywhere** before committing:
a full-screen window with a canvas of live previews and precise tools, producing the
same thing the maker does: **a normal Omarchy theme folder** in `~/.config/utheme/themes`.

## Non-goals

- **Not the main way in.** The menu bar picker stays the front door; the Studio is
  opened from it, never instead of it. utheme still launches as a menu bar app.
- **No new theme format.** `colors.toml` keeps Omarchy's keys and nothing else;
  utheme-only extras stay in `utheme.toml`; per-app overrides stay as files in the
  theme folder (`ghostty.conf`, `neovim.lua`, …). A Studio theme works on Omarchy.
- **No new palette rules.** The Studio edits *raw* `colors.toml` values; the resolved
  palette always comes from `Palette.resolve`, so derived keys (`color0–15`,
  `selection_foreground`, mixes, `_rgb`/`_strip`) stay byte-identical to Omarchy.
- **No template editing.** Integrations' templates are read-only in the Studio.
- **Nothing outside utheme's files changes** while editing. Only "Try on system" (the
  existing trial) touches enabled integrations, and it reverts.
- Not a general colour app, not an image editor, not a wallpaper generator beyond the
  existing `WallpaperGenerator`.

## Ways in

| From | Opens |
|---|---|
| Picker footer / maker: **Open in Studio** (maker carries its current recipe over) | a new draft |
| Picker / Store card context menu: **Edit in Studio** | that theme (built-ins open as a copy, see "Saving") |
| Picker: **⌘E** on the selected card | same as Edit in Studio |
| CLI: `utheme studio [<theme>]`, `utheme new --studio [--accent …]` | asks the app to open it (same path as `utheme open`: `open -b … --args --studio <id>`) |
| Import code… / drop an image on the Studio | a draft from the code or the image |

The Studio is an `NSWindow` (same `AppDelegate.show(_:…)` helper as Settings and the
maker) that can go full screen; while it's open the app's activation policy switches to
`.regular` so it has a Dock icon and ⌘-Tab, and back to `.accessory` when it closes.

## Layout

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ ◀ Draft: "Harbour Night" · dark   [A|B compare]  [Pair: light ▸]  Try  Save ▾│  toolbar
├───────────────┬──────────────────────────────────────────────┬───────────────┤
│ Roles         │                                              │ Inspector     │
│  Base         │   CANVAS (scrolls; tiles pick their size)    │  key: blue    │
│   background  │   ┌ terminal ────┐ ┌ editor (Swift/Rust) ┐   │  #7aa2f7      │
│   foreground  │   │ prompt, ls,  │ │ real syntax tokens  │   │  OKLCH  HSL   │
│   …           │   │ git diff, 16 │ │ diagnostics, sel.   │   │  [picker]     │
│  Accents      │   └──────────────┘ └─────────────────────┘   │  contrast 6.1 │
│  ANSI 8 + br. │   ┌ btop-like TUI ┐ ┌ Zed / VS Code chrome ┐ │  used by: …   │
│  Surfaces     │   └──────────────┘ └──────────────────────┘  │  lock ◻ derive│
│  ANSI 16 grid │   ┌ desktop: wallpaper, menu bar, window   ┐ │  warnings     │
│               │   │ borders (JankyBorders), Dock tint      │ │  ⚠ fix ▸      │
│               │   └────────────────────────────────────────┘ │               │
├───────────────┴──────────────────────────────────────────────┴───────────────┤
│ Integrations: ghostty ✓ neovim ✓ zed ✓ btop …  [show rendered files ▾]   ⌘P │  tray
└──────────────────────────────────────────────────────────────────────────────┘
```

- **Left: Roles.** Every `colors.toml` key grouped by role, matching the Omarchy
  schema: *Base* (`background`, `foreground`, `dark_/darker_/lighter_background`,
  `dark_/light_/bright_foreground`, `muted`, `selection`, `cursor`), *Accent*
  (`accent`), *ANSI* (`red…magenta`, `brown`, `orange` and `bright_` variants), and the
  resolved **ANSI 16 grid** (`color0–15`, read-only unless overridden in the file, as
  Omarchy allows). Each row: swatch, key, hex, a lock and a "derived" badge.
- **Centre: Canvas.** Tiles drawn from the *resolved* palette, every one a SwiftUI view
  in the style of today's `PreviewPane` (which becomes the first tile and stays shared
  with the picker):
  - **Terminal**: prompt, `ls` colours, a `git diff`, a test run, the 16-colour bar.
  - **Editor**: a real snippet tokenised per language (Swift, Rust, TS, Markdown) with
    the token→key mapping the neovim/zed/vscode templates use, plus diagnostics,
    selection, cursor line, gutter.
  - **TUI**: a btop-like panel (graphs, meters) using the btop template's keys.
  - **App chrome**: Zed and VS Code sidebars/tabs/status bar, coloured by the same
    keys their templates read (so the tile is honest).
  - **Desktop**: the wallpaper (theme's `backgrounds/` or `WallpaperGenerator`), a
    menu bar mock with SketchyBar colours, a window with JankyBorders colours, and the
    macOS accent utheme would pick (`[macos] accent`).
  - **Light/dark pair**: when a partner exists, the same tiles for both side by side.
  Clicking any coloured element selects its key in the Roles list and Inspector
  ("what is this?"); hovering a key highlights everywhere it's used.
- **Right: Inspector** for the selected key: hex field, OKLCH and HSL sliders, a 2D
  pad (the maker's `ColorPad`, reused), contrast against `background` and against what
  it usually sits on, "used by" (integrations and canvas tiles), lock/derive, and that
  key's warnings with one-click fixes.
- **Bottom: Integrations tray.** One chip per integration (enabled first) with its
  status for this draft; "show rendered files" opens the read-only renders (below).
- **⌘P** hides the canvas's secondary tiles and keeps the terminal + editor (same key
  as the picker's preview toggle).

### Simple mode: core and auto keys (built 2026-11-24, TESTING §6c-8)

The owner found ~27 keys too much to configure. The Roles list has a **Simple / All**
toggle at the top (Simple by default, remembered in UserDefaults `studioRolesSimple`).

- **Core keys** (all Simple shows): background, foreground, accent, muted, selection,
  red, yellow, green, cyan, blue, magenta (`AutoKeys.core`).
- **Auto keys**: every other named key (`AutoKeys.autoable`, 15: the surfaces, the
  foreground shades, selection_foreground, orange, brown, the six brights). The Studio
  computes them from the core keys in OKLCH (`AutoKeys.compute`, pure, AutoKeysTests) and
  **writes them to colors.toml**, because Omarchy's own fallbacks are poor
  (`lighter_background` → `background`, `muted` → `foreground`). `Palette.resolve` is
  untouched. Rules: dark/darker_background = background L −0.035/−0.07 (light themes
  −0.03/−0.06), lighter_background a step toward the foreground (+0.06 / −0.05);
  dark_foreground 45 % of the way to the background, solved to 4.5:1;
  light/bright_foreground +0.03/+0.07 L beyond the foreground; selection_foreground =
  the foreground solved to 4.5:1 on the selection; orange = halfway between red and
  yellow (hue, L, C), solved like the ANSI colours; brown = orange ×0.7 L, ×0.75 C;
  bright_* = the generator's rule (L ±0.07/0.06, C ×0.9, solved to 5.5/4.5:1). The
  maker (`ThemeGenerator.colors`) uses the same rules for the non-core keys, so recipe
  themes and Simple drafts agree.
- **Which keys are auto** is `ThemeDraft.autoKeys`, kept in the theme's utheme.toml as
  `[studio] auto = [...]` (Omarchy never reads utheme.toml; the table is written only when
  the set changes, so untouched themes stay byte for byte) and in the autosave's
  `.studio.json`. Undo snapshots carry it.
- **New drafts** (blank, maker recipe, picture → recipe) start with every non-core key
  auto. **Existing themes** open with every key manual (exact colours kept) unless their
  utheme.toml lists auto keys; **Make the Rest Auto** (Simple's "Set by hand" section,
  All's Bright section) turns every non-core, unlocked key auto in one undo step.
- Simple lists the core keys, then any non-core key set by hand ("Set by hand", so nothing
  you set is hidden), the selected key if it's hidden, and "N more set automatically ·
  Show" (switches to All). Overridden `color0–15` bring the ANSI 16 grid back. All shows
  every key with an **auto** badge. The Inspector shows "auto · computed from the core
  colours", or "Set by hand" with **Make Auto**.

**The rule for tools** (`StudioModel.edit(_:manual:)`): after every edit, each auto key
that isn't locked is recomputed from the core keys, in the same undo step. Keys the person
*targeted* become manual first: the Inspector (hex, sliders, colour picker, Derived
toggle), a check's fix, Chart drags / Even out / Nudge apart (`setColors`), Fit one key's
contrast, Brights from normals and the Adjust knobs with the Brights scope. Bulk tools
(Adjust on All/ANSI/Neutrals, Harmonize, Tint neutrals, Shuffle, harmonies, paths,
Regenerate, Fit All, Palette from Picture) leave auto keys auto, so they follow whatever
the tool did to the core keys. Locks win: a locked key is never recomputed. History
snapshots restore colours, not the auto set.

## Tools

- **Start from**: blank recipe (maker defaults), an existing theme (copy), a share
  code (`ShareCode.decode`), an image (`ThemeGenerator.dominantColors` →
  `recipe(fromDominant:)`), or the maker's current recipe.
- **Generator as a tool, not a mode.** "Regenerate from recipe" re-runs
  `ThemeGenerator.colors(_:)` with the dots/mode/intensity in a small recipe panel,
  but **only for unlocked keys**. Locked keys survive; so you can hand-tune
  `background` and `accent`, lock them, and regenerate the rest.
- **Harmonies**: from the accent, propose analogous / complementary / triadic sets for
  the secondary and tertiary dots (pure OKLCH hue maths next to `blendHue`).
- **Derive**: a key marked *derived* has no line in `colors.toml`; `Palette.resolve`
  fills it the Omarchy way (e.g. `bright_*`, `color*`, `selection_foreground`). Toggling
  derive on deletes the line; off writes the current resolved value. This is how the
  Studio stays honest about Omarchy parity.
- **Contrast and checks inline**: `ThemeCheck.warnings` runs on every edit; each warning
  is attached to its key(s) and offers a **fix** that moves only OKLCH lightness until
  the target is met (the generator's `solve(_:against:minContrast:)`, made public).
- **ANSI grid**: the 16 colours as a 2×8 grid, each with contrast against background;
  drag between cells to swap; shows which are derived.
- **Undo/redo** for every edit (one `UndoManager` over the draft's raw values), plus a
  **history strip** of snapshots you can jump back to.
- **Compare A/B**: pick another theme (or the saved version of this one) and flip the
  whole canvas between A and B with **Space**, or split it down the middle.
- **Wallpaper**: choose from the theme's backgrounds, add images (copied into the draft's
  `backgrounds/`), or generate; "extract palette" from the chosen image.
- **Meta**: name, family, author, license, tags, `[macos] appearance/accent`,
  `variant_of`: the `utheme.toml` fields, edited in a sheet.

### Studio tricks: Shuffle, harmonies, paths (built 2026-11-21, TESTING §6c-4)

Maths in `PaletteGen` (UThemeCore, PaletteGenTests); UI in `Studio/StudioTricks.swift`
(toolbar **Shuffle** popover). Everything goes through `StudioModel.edit`, so undo, the
history strip, autosave and locks behave as for any edit.

- **Shuffle with locks** (Coolors): a new recipe near the current one (`SeededRNG`,
  SplitMix64, so a seed always gives the same palette), then `regenerate` on unlocked keys.
  **Wildness** 0–1: hue wanders up to ±180°×w, L/C and background tint a little; extra dots
  may appear or go; mode never changes; 0 = no change. **Space** shuffles in the Studio
  window (not in a text field); while Compare is on, Space keeps swapping A/B and **⌘R**
  shuffles (⌘R works always). Each shuffle gets its own label ("Shuffle 3") so the history
  strip keeps it. **⌘[ / ⌘]** step back/forward through the history strip (⌘ so plain
  arrows stay with the Roles list and `[ ]` with lightness).
- **Harmonies**: analogous (±30°), complementary (180°), split complementary (150°/210°),
  triadic (120°/240°), tetradic (square: 90°/180°, the recipe has two spare dots), at the
  accent's L and C. Clickable swatch rows set secondary/tertiary and regenerate unlocked.
- **Path recipe** (poline / Colorbox): the recipe's dots are anchors (one dot: a mono path
  to a darker, greyer self); `red green yellow blue magenta cyan` (color1–6 order) and
  their brights are sampled along a curved OKLCH path: hue the short way round, L with
  smoothstep, C with a sine ease plus a mid-segment bulge (**Curve**). L is kept in a
  readable band and solved for contrast; `orange` keeps the generator's value. **Shift
  hue** rotates the whole path live (one undo step per drag).
- **Taste nudges** (Khroma without ML): ♥ Like stores the current recipe (session only);
  Shuffle pulls the accent toward the likes' circular-mean hue and mean L/C/tint, more
  with more likes (15% each, capped at 60%). Skip just shuffles again.
### Studio tricks: Adjust

*Built 2026-11-21 (`PaletteAdjust` in UThemeCore, PaletteAdjustTests; panel
`StudioAdjustPanel`, toolbar **Adjust**).* Whole-palette knobs over the unlocked keys, in OKLCH:

- **Knobs**: hue rotate, chroma scale, lightness offset, warm/cool (a small OKLab shift toward
  hue 60° or 240°), contrast (lightness stretched away from the background's). Scopes: All /
  ANSI (the chromatic 1–6, 9–14 and their named keys, orange, brown) / Brights (8–15 and
  `bright_*`) / Neutrals (background and foreground families, muted, selection, 0/7/8/15).
  A drag previews live from the values at its start; release is one undo step, and the knob
  springs back to zero for the next drag.
- **Harmonize** turns color1–6 and 9–14 toward the accent's hue by
  min(15°, half the distance) × amount (Material's `Blend.harmonize`; greys untouched).
  **Tint neutrals** blends up to 0.04 chroma of the accent's hue into background,
  foreground, muted, selection, color0/8.
- **Brights from normals** sets color9–15 (and `bright_*`) from color1–7: same, +ΔL (up to
  0.12 away from the background), or +ΔL with up to 35 % less chroma. **color8** gets a
  lightness slider (keeps the background's hue/tint) with its contrast against background.
- **How values are written** (parity): a key with its own line gets the new value; a derived
  key that moves with its source stays derived (no new lines for `color1`, mixed
  `bright_red`, ...); a derived key whose source is out of scope gets a line; `color0–15`
  go through `setColor`. Locked keys aren't written, and a locked key that would change
  through its source is pinned to its old value.
### Studio tricks: Chart, clashes, gamut, shades

Maths in `UThemeCore/PaletteAnalysis.swift` (PaletteAnalysisTests); UI in
`StudioChartView.swift`, `StudioShadeStrip.swift`, `StudioModel+Chart.swift`. Every change
goes through `StudioModel.edit` (undo, history, autosave) and skips locked keys.

- **Chart** (centre picker: Previews | Files | Chart; Huetone / uicolors): the six ANSI hues
  as columns, normal and `bright_*` as rows, with an OKLCH L, C and H line chart per row.
  Drag a point vertically to change that channel (live; one undo step per drag). "Spread"
  is max − min lightness × 100. **Even out** sets every unlocked key of a row to the same
  lightness (⇧: chroma); locked keys anchor the target.
- **Clashes** (Huemint adjacency): OKLab ΔE × 100 under a threshold flags red/magenta,
  green/cyan, blue/magenta (< 8), each hue vs its bright (< 4), `selection` vs background
  (< 4), `color8` vs background (< 8). Listed in the Chart and as "Look-alikes" in the
  Inspector. **Nudge apart** finds the smallest move of the unlocked key(s), hue for hue
  pairs, lightness otherwise (bright goes brighter on dark themes; the background never
  moves), measured on the resolved draft, preferring moves that make no new clash.
- **Gamut edge** (oklch.com): under the Inspector's Chroma slider, the sRGB max chroma at
  the current L and H (`OKLCH.maxChroma`) and a **Max chroma** snap.
- **Shades** (Coolors): in the Inspector, nine lightness steps and five chroma steps (grey
  to the gamut edge) of the selected key; click one to pick it.

## Per-integration preview ("what will my apps get?")

For each integration, show the **files it would write** for this draft and the
**reloads** it would run, read-only, from the real templates:

- Built on the existing dry run: `Engine.apply(id, dryRun: true)` already returns
  `ApplyReport.preview` with each adapter's rendered files and diffs. The Studio needs
  the same for a **draft that isn't in the library yet** (see engine changes).
- Show three views per file: rendered text, diff against what's live now
  (`current/`), and, where the theme folder has an override (`ghostty.conf` …), which
  one wins and why (override files are used verbatim; DESIGN Tier 2b).
- Styles: for integrations with `[[style]]`s (Claude Code: `palette` | `exact`), render
  the configured style and offer a toggle to preview the other.
- **Override files**: the Studio can create or edit a theme's per-app override file
  (e.g. `ghostty.conf`) in a plain text editor with the rendered template as the
  starting point. The adapter's `override_deny` patterns are checked on save, exactly as
  on import (DESIGN §4.4); denied lines are refused with the reason.

## Try on system

**Try** applies the draft to everything enabled using the existing trial
(`AppModel.tryTheme`, 10 s countdown, Keep/Revert), extended so a draft can be tried
before it's saved: the draft is written to a scratch theme folder (below) and applied
with `recordHistory: false`. **Keep** saves the draft first, then records history.
Rapid edits while trying are debounced (≥ 1 s), so a slider drag doesn't re-apply the
whole theme on every frame.

## Saving

- **Save** writes a theme folder to `~/.config/utheme/themes/<slug>/`:
  `colors.toml` (only non-derived keys, Omarchy key order, as `ThemeGenerator.files`
  does today), `utheme.toml`, `backgrounds/`, and any override files.
- Editing a **built-in** saves a copy ("Tokyo Night (mine)", `family` kept, `source`
  pointing at the original). User themes save in place, with the previous files in
  `~/.local/state/utheme/backups/` first (same backup rule as integrations).
- After saving: share code (`ShareCode.encode`), **Copy**, and exports (`Exporter`:
  Slack, Ghostty palette, base16). The theme appears in the picker (user themes are
  always installed, STORE.md).
- **Save as…** and **Revert to saved** in the toolbar menu. Unsaved drafts survive a
  quit (autosaved to the scratch folder, restored next open).

## Pairing flow (light partner for auto mode)

**Pair: make light ▸** (or dark) creates the opposite-mode partner:

1. Seed it with the generator in the other mode from the same dots (accent hue and
   chroma kept, lightness re-solved), plus each locked key mapped by OKLCH lightness
   flip so hand-tuned choices carry over.
2. Show both side by side on the canvas; edits stay per theme, with a "link" toggle per
   key that mirrors hue/chroma changes to the partner.
3. Save writes both folders, sets the same `family`, and `variant_of` on each, so
   `ThemeLibrary.partner(of:)` finds them and auto mode switches between them. Offer to
   set them as `dark_theme` / `light_theme`.

### Studio tricks: Contrast targets and twin

Built (2026-11-21, `ContrastFit.swift` in the core, `Studio/StudioContrast.swift`, ContrastFitTests).

- **Contrast targets** (toolbar ◐ Contrast). Each of `foreground`, `cursor`, `selection` and
  `color1–6`, `color8–14` has a target in **WCAG ratio** or **APCA Lc** (0.0.98G-4g, as
  |Lc|). Defaults: text 10:1 / Lc 90, cursor (= `bright_foreground`) 12:1 / Lc 95, foreground
  on selection 7:1 / Lc 75, ANSI 4.5:1 / Lc 60, `color8` 3:1 / Lc 45. `color0/7/15` have none
  (Omarchy makes them background / foreground / bright_foreground). Everything is measured
  against `background`, except `selection` (the foreground on it).
- **Fit / Fit all** move only OKLCH lightness, by bisection, to the target (Leonardo-style:
  onto it, not just past it; chroma reduced into sRGB, hue kept). A fit writes the key the
  colour comes from (`color1` → `red`, `cursor` → `bright_foreground`; an overridden `colorN`
  itself). Locked keys are left. Fit all is one undo step.
- Targets are Studio session settings on `StudioModel`, never in colors.toml / utheme.toml.
  Not persisted yet (a sidecar beside the autosave would be the place).
- **Make the other mode** (same panel) opens a **new draft** "<Name> Light/Dark"; the original
  is untouched. Surfaces mirror around the middle of OKLCH lightness (background kept in a
  usable band, darker variants stay darker, `lighter_background` and `selection` flip side);
  every other colour keeps hue and chroma and is re-solved against the new background to its
  target, or, without one, the contrast it had (colourful keys at most the ANSI default).
  `mode` and `light.mode` flip, `family` is kept (or set to the name), `variant_of` is the
  original's id. Per-app override files aren't carried over (they hold the old mode's colours).
- Future: linked-key sync between twins (the Pairing flow's "link" toggle), persisting targets,
  and saving both twins together.

## Keyboard model (same as the picker)

- **hjkl / arrows** move through the Roles list; **⏎** focuses the Inspector's hex field;
  **esc** leaves a field, then closes the Studio (asking about unsaved changes).
- **/** searches keys and canvas elements; **Tab** cycles Roles → Canvas → Inspector.
- **[ / ]** lightness −/+ for the selected key (⇧ for bigger steps); **{ / }** chroma;
  **, / .** hue. **L** lock, **D** derive, **F** apply the suggested fix.
- **Space** shuffles (Studio tricks), or flips A/B while comparing (⌘R shuffles then); **⌘[ / ⌘]** history; **⌘P** canvas tiles; **⌘T** try; **⌘S** save; **⌘Z / ⇧⌘Z** undo/redo.

## Engine and API changes

Keep UThemeKit portable (no AppKit/SwiftUI); everything new gets Linux tests.

**Reuse as-is:** `Palette.parseRaw` / `Palette.resolve(raw:)`, `ThemeCheck.warnings`,
`ShareCode.encode/decode`, `Exporter.export`, `ThemeGenerator.colors/palette/files/
save/slug/dominantColors/recipe(fromDominant:)`, `WallpaperGenerator.png`,
`ThemeLibrary.partner(of:)`, `Engine.apply(_:dryRun:)`, `TemplateRenderer.render`,
`AppModel.tryTheme/keepTrial/revertTrial`, `ColorPad`, `PreviewPane`.

**Add:**
- `ThemeDraft` (UThemeKit): raw `colors.toml` values as an ordered list, the set of
  locked keys, `ThemeMeta`, backgrounds and override files. `palette` =
  `Palette.resolve(raw:)`; `warnings` keyed by colour key (a structured
  `ThemeCheck.issues(_:) -> [Issue(keys:, message:, fix:)]` beside the string API,
  which keeps working for the CLI and picker).
- `ThemeDraft.write(to:)` / `ThemeDraft(theme:)`: round-trips a theme folder; colours
  written in Omarchy key order; derived keys omitted. Golden test: loading a built-in
  and writing it back is byte-identical for every bundled theme.
- `ThemeGenerator.regenerate(_ draft:, recipe:)`: generator output for unlocked keys only.
- `ThemeGenerator.solve` made public (it's the "fix contrast" tool), and
  `harmonies(for:)`.
- `ThemeGenerator.partner(of draft:)` for the pairing seed.
- `Engine.plan(draft:)`: the dry run for a theme folder that isn't in the library
  (load from the scratch folder with `Theme.load(from:origin:)`, origin `.user`), no
  state written. `Engine.apply(draftAt:recordHistory: false)` for Try.
- Scratch folder: `~/.local/state/utheme/studio/<draft-id>/`, ignored by the library
  (not under a theme dir), cleaned on save/discard. Paths gets `studioDir`.
- `ManifestAdapter` exposes which palette keys each template reads (scan the template
  for `{{ key }}` tokens) for "used by" and the canvas highlight. Cached per adapter.
- CLI: `utheme studio [<theme>]` and `utheme new --studio`; both just open the app.

**App:** `StudioView` (+ `StudioModel` holding the draft and `UndoManager`), canvas tile
views, `AppDelegate.showStudio(theme:recipe:)`, activation-policy switching, URL/args
handling for `--studio`.

## Phases

1. **MVP (the Studio exists and is honest).** Window + Roles list + Inspector (hex,
   OKLCH sliders, contrast), canvas with terminal + editor tiles (reusing
   `PreviewPane`), inline `ThemeCheck` warnings with lightness fix, lock + regenerate
   unlocked, undo/redo, save as user theme (copy for built-ins), share code. Entry
   from picker context menu, maker, and `utheme studio`. `ThemeDraft` + round-trip
   golden tests.
2. **Everywhere previews.** TUI, Zed/VS Code chrome, desktop tiles; click-to-select
   key; "used by"; per-integration rendered files and diffs (`Engine.plan(draft:)`);
   style toggle.

   *Built 2026-11-20 (TESTING.md §6c-2), as decided while building:*
   - The canvas shows the large preview's tiles (`SceneCanvas` pages + the phase 1
     close-up) from a `ScenePalette` of the live draft; no Studio-only tile code. Zed's
     own chrome isn't a separate tile: the VS Code-style editor page stands for editor chrome.
   - **Click-to-select by colour, not by tagging views.** The scene is rendered to a bitmap
     (`ImageRenderer`) and `ScenePick` (UThemeKit) maps the pixel under the pointer to the
     keys with that colour, ordered by context (terminal: `color0–15` first). Repeated
     clicks step through keys that share the colour. The tiles are untouched, so the
     picker's large preview can't be affected. Shaded artwork isn't pickable.
   - Hover in the Roles list (or the Highlight toggle) veils everything not painted in the
     key's colours: "hovering a key highlights everywhere it's used".
   - **Files view** (`Engine.studioFiles`): rendered / vs. saved (the source folder rendered
     under the same id and styles) / vs. live (`current/`); enabled integrations, or all.
     "Used by" rows open it. `plan(draft:)` now renders from a hidden, removed-after
     folder instead of the draft's scratch folder, so a dry run never shows up as an
     unsaved draft.
   - **Style toggle** is a preview override (`styles:` on `plan`), never written to config.
   - **Q2**: `ThemeDraft.setColor` writes `color0–15` only when they differ from the
     derived value (setting one back removes the line); `isOverridden`, `derivedValue`,
     `resetToDerived`; the Roles grid and Inspector show "overridden" with Reset.
   - Q4–Q6 as answered: maker separate, no override editing, one shared syntax
     approximation (the language menu switches all editor tiles).
3. **Try and compare.** Try-on-system for unsaved drafts, A/B compare and split,
   history strip, wallpaper management and extraction.

   *Built 2026-11-20 (TESTING.md §6c-3, StudioTryTests), as decided while building:*
   - **Trials are journaled in state.json** (`State.trial`: what was tried, the theme to go
     back to, the draft id). `Engine.tryTheme` / `tryDraft` / `revertTrial`; any other full
     apply clears it. The app reverts a leftover trial at launch (crash) and reverts before
     quitting and when the Studio window closes. Library trials (picker/Store "Try") got the
     same crash safety. Chained trials go back to the theme from before the first one.
     `utheme trial [--revert]` shows or ends one.
   - A draft is tried from `~/.local/state/utheme/studio/.trial/` (not its autosave folder),
     under the id it would be saved as; no history, not installed. Try needs a theme applied
     first (there must be something to go back to).
   - Draft trials count down from **30 s** (library trials keep 10 s); each re-apply after an
     edit (debounced 1 s) restarts it. **Keep and Save** saves, then applies the saved theme
     for real, even in Auto mode (Keep means "now").
   - **Compare**: B defaults to the theme as saved, else the applied one; any library theme
     can be picked. Side by side or split with a draggable divider; Space or ⇄ swaps sides;
     "N differ" lists `ThemeCompare.differences` (OKLab distance). B isn't pickable; in split
     only A's side picks. Controls live on a row of their own under the canvas header.
   - **History strip** (`DraftHistory`, `.history.json` beside the autosave): a timeline, not
     the undo stack: every edit, undo, redo and save adds a snapshot (same-label edits within
     3 s merge; 80 kept, the first and saved ones longest); going back is itself an undoable
     step. Snapshots hold colours, locks, light.mode and the name; pictures stay with undo.
   - **Pictures** are hard-linked/copied into `studio/.pictures/<draft-id>/` when added (the
     original can go), written into `backgrounds/` on save. A non-name order is written as
     `01-`, `02-` prefixes (the folder's order is name order for utheme and Omarchy alike);
     `[macos] wallpaper` follows the renamed file. The ★ always names the file explicitly.
   - **Palette from a picture** = `WallpaperTheme.analyze` → recipe → `regenerate` (unlocked
     keys only), keeping light/dark unless the panel's toggle is off; one undo step.
4. **Pairs and overrides.** Pairing flow with linked keys and auto-mode wiring;
   ~~override-file editor with `override_deny` checks~~ (dropped: Q5, overrides stay
   import-only); harmonies; full keyboard model.

### Studio tricks: Vision, hover, test screens, role map

Overlays and pages on the canvas that leave the shared `Views/Scene/*` tiles untouched
(code: `UThemeCore/{VisionSim,ScenePair,RoleMap}.swift`, `Studio/StudioOverlays.swift`,
`Studio/StudioTestScreens.swift`; tests: StudioTricksTests; TESTING §6c-4).
- **Vision** (eye menu): Normal / Protanopia / Deuteranopia / Tritanopia / Grayscale.
  `VisionMode.simulate(Palette)` runs Machado 2009 (severity 1.0, linear RGB) over every
  colour value, and the canvas (and B) draws from that palette, so every tile is simulated
  and picking still matches (it builds `ScenePick` from the same simulated palette). A
  banner flags meaningful pairs (red/green, yellow/green, color1/2, color9/10,
  blue/magenta) that are apart in full colour but fall below ΔE 0.07 (OKLab) simulated.
- **Hover badge**: the key chip now also shows the fg/bg pair under the pointer
  (`ScenePick.pair`: the ground is the commonest palette colour near the point, the text
  the picked one), their keys, the contrast ratio and AA / AAA lights. Clicks unchanged.
- **Tests page**: one 1320×1240 stage: the fg-on-bg ANSI table, `git diff` + `ls` + a swiftc
  error, an htop-like TUI and a Claude Code transcript. git and ls use the named keys
  (as git.conf.tpl and LS_COLORS do); compilers, htop and Claude Code use color0–15.
- **Role map** (Inspector): `RoleMap.table`, what a key paints in each app, read off the
  bundled templates by hand; tests check keys are Studio keys and apps bundled adapters.

## Open questions for the owner

Answered 2026-11-20: Q1 save a copy, Q2 write `color0–15` only when changed (flagged
"overridden"), Q3 Dock icon while open, Q4 the maker stays separate, Q5 overrides stay
import-only, Q6 one shared syntax approximation.

1. Editing a built-in: save a copy (proposed) or allow "edit in place" by shadowing it
   in `~/.config/utheme/themes` with the same id?
2. Should the Studio write `color0–15` explicitly when a user edits them, given Omarchy
   derives them from the named colours? (Proposed: only when changed, flagged
   "overridden".)
3. Dock icon while the Studio is open (proposed yes), or stay a pure accessory app?
4. Should the maker eventually become a mode of the Studio, or stay a separate small
   window? (Proposed: stay separate; it's the quick path.)
5. Editable override files in phase 4: worth it, or keep overrides import-only?
6. Is the editor tile's syntax mapping per integration (show "as Zed sees it" vs "as
   Neovim sees it"), or one shared approximation?

## Risks

- **Parity drift.** Any Studio-side derivation would fork from Omarchy. Mitigation:
  the Studio only edits raw keys; resolution is always `Palette.resolve`; round-trip
  golden tests over every bundled theme; ParityTests unchanged.
- **Preview honesty.** Mock tiles can lie about what an app shows. Mitigation: tiles read
  the same keys the templates read (scanned, not hand-listed), and the rendered-files
  view is the ground truth.
- **System churn while trying.** Live edits during Try could re-apply constantly.
  Mitigation: debounce; Try is explicit, never automatic.
- **Scope.** This can grow into a design tool. Phases keep the MVP to what the maker's
  "All colours" disclosure can't do well; later phases need the owner's go-ahead.
- **Safety.** Override files are user-authored text fed to apps. They go through the
  same `override_deny` checks as imports, and nothing leaves utheme's folders until an
  integration that's already enabled applies them.
