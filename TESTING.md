# Testing utheme on macOS

This is the checklist for the Mac verification pass. Everything was written and
unit-tested on Linux: the engine and CLI are built and tested there in the official
Swift 6.1 image, with 64 tests passing. **The menu bar app (`Sources/UThemeApp`) has
never been compiled**, because SwiftUI and AppKit don't exist on Linux. Expect a few
compile errors there; fix them in place.

Work top to bottom. Record results in the table at the end (✅ / ❌ + notes), and
commit fixes as you go (small commits, plain messages).

## 0. Ground rules

- Use a scratch home for anything destructive: `export UTHEME_HOME=/tmp/uth`
  makes every path (configs, state, generated files) live under that folder.
  The real-machine sections (4–6) touch real dotfiles. utheme backs up every
  file it hooks to `~/.local/state/utheme/backups/`, and `utheme uninstall`
  restores everything. Still, `cp -R ~/.config ~/config-backup` first.
- Don't push to anything public, publish, or release.
- If a mechanism marked **VERIFY** doesn't work, find the one that does, fix
  the adapter (usually just `Sources/UThemeCore/Resources/adapters/<id>/adapter.toml`),
  and note it in the results table.

## 1. Build and unit tests

```sh
swift --version            # 5.9+ (Xcode 15+); macOS 14+
swift build 2>&1 | tee /tmp/build.log
swift test                 # expect: Executed 72 tests, with 0 failures
```

- [ ] `swift build` succeeds. App compile errors: fix them, keep behaviour the same.
- [ ] `swift test` passes on macOS. The tests run with a fake system, so they
      never touch the machine.

## 2. CLI in a scratch home

```sh
export UTHEME_HOME=/tmp/uth; rm -rf $UTHEME_HOME; mkdir -p $UTHEME_HOME
U="swift run -c release utheme"
$U list                          # 22 themes with colour swatches
$U show catppuccin               # palette rows + a coloured preview
$U adapters                      # macOS rows present; apps detected via /Applications
$U set tokyo-night               # "no integrations enabled yet"
$U enable shell -y && $U set nord && tail -5 $UTHEME_HOME/.zshrc
$U set gruvbox -n                # dry run shows a diff and changes nothing
$U undo; $U current              # back to tokyo-night (the dry run isn't in history)
$U new --from-image /System/Library/Desktop\ Pictures/*.heic --name Test 2>/dev/null || \
  $U new --accent '#ff6b9d' --name Test
$U doctor
$U uninstall -y && ls -la $UTHEME_HOME   # hooks gone; .zshrc removed (utheme created it)
unset UTHEME_HOME
```

- [ ] All of the above behave as described.

## 3. Build the app

```sh
./scripts/build-app.sh
open build/utheme.app
```

- [ ] `build/utheme.app` builds and is ad-hoc signed (`codesign -dv build/utheme.app`).
- [ ] An icon of three dots appears in the menu bar. No Dock icon.
- [ ] The welcome window opens on first launch: detected integrations, a review of the
      exact edits, a theme grid, and "Turn On & Apply".
- [ ] `build/utheme.app/Contents/MacOS/utheme list` works (the bundled CLI finds its resources).

## 4. The picker (popover)

- [ ] Click the menu bar icon to open the popover. Right-click it for the menu (Undo / Next / Settings / Quit).
- [ ] **⌃⌘T** toggles the popover from any app; **⌃⌘]** / **⌃⌘[** cycle themes. `utheme open` shows it too.
- [ ] Clicking another app, or the desktop, closes the popover.
- [ ] Hovering a card updates the preview pane instantly and changes nothing on the system.
- [ ] ↑↓←→ and hjkl move the selection ring, g/G jump, Return and Space apply, Esc closes. / focuses
      search; Return in search keeps the results and hands back to mouse/hjkl; Esc clears, then closes. Tab cycles All/Dark/Light (also the filter menu).
- [ ] ⌘P hides and shows the detail column, animated; the choice is remembered (default on).
      P alone opens the large preview (2026-11-21; §6d).
- [ ] No "n themed" status dots in the footer; key hints instead.
- [ ] Drag a theme onto another: the target swells with a folder badge; dropping makes a folder.
      Drop on a folder adds to it. Folders survive a relaunch (`[[folder]]` in config.toml).
- [ ] Clicking a folder (or Return on it) opens a drawer under its row (notch under the folder);
      the rows below slide down and the themes spring out of the folder one by one. The cursor stays on the
      folder; j moves into the drawer. ⏎/space/o on the open folder closes it; Esc closes it
      from anywhere in the drawer, and the cursor lands back on the folder. Rename by
      clicking the drawer's title. Drop a theme in the gaps between cards to take it out of
      its folder; an emptied folder disappears.
- [ ] On Colemak/Dvorak/AZERTY the hotkey uses the key that types T in that layout, and
      follows a layout switch.
- [ ] With Dark selected, folders stay, show "n/m", and open to only their dark themes.
- [ ] Clicking applies. The card shows a spinner, then a checkmark. The menu bar dots take the new colours.
- [ ] ⌥-click shows the "Keep / Revert in 10s" banner, and it reverts on its own.
- [ ] ⌘Z undoes. Right-click a card → Favourites / Copy Share Code / Copy Slack Theme / Show in Finder.
- [ ] Switching quickly through many themes ends on the last one picked, with no errors.

## 4b. Theme from the wallpaper. VERIFY all

- [ ] `utheme new --from-wallpaper` prints a sensible palette for a few different pictures
      (night photo: dark with the brightest vivid colour as accent; bright pastel: light;
      greyscale: quiet, readable).
- [ ] Settings → General → Follow my wallpaper: switches to "Wallpaper" at once. Change the
      desktop picture in System Settings: a new theme within ~1 s, desktop unchanged.
- [ ] Pick another theme by hand while following: it stays (its background doesn't count
      as a wallpaper change). Changing the picture again switches back.
- [ ] With Auto mode on too, toggling macOS light/dark remakes it in that mode.
- [ ] Maker → Use My Wallpaper fills the dots; saving keeps the picture as the background
      (the ✕ drops it). The maker's "Keep following my wallpaper" mirrors the setting.
- [ ] ⌃⌘T pressed three times fast: open, closed, open (no dropped press).
- [ ] A switch lands everywhere together: Ghostty (with Claude Code in it), ttyp/ctui and
      the menu bar icon / picker tick change at the same moment; light/dark, accent and
      wallpaper may follow a beat later (they're slow by nature and run after).
      **utheme's own windows** (picker, Store, Studio, Settings: light/dark material and
      the accent on buttons and selections) flip together with the terminal too, not with
      the rest of macOS ~0.6 s later (2026-11-21, AppLook; see §6d timing). When macOS
      catches up there's no second flicker. Auto mode: only the accent is held.
- [ ] Claude Code on a light theme (palette style): plain code in diffs is readable (it was
      drawn in slot 0, the background); selecting text in Claude Code uses the muted band.
- [ ] Hovering or selecting a folder shows the folder in the right column (its themes in
      their own colours, a strip of their key colours, counts, Open / Rename / Ungroup),
      never the current theme. Clicking a tile there opens the folder on that theme.
- [ ] (branch center-picker) ⌃⌘T and clicking the icon open the picker centred on the
      screen under the mouse, the rest dimmed, popping in. Works over a full-screen app,
      with Hidden Bar collapsing the icon, and on a second display. Esc, ⌃⌘T, or a click on
      the dimmed area close it and give focus back to the app you were in; switching apps
      closes it. Opening Settings from it closes it without hiding Settings.
- [ ] The right column follows hover/selection: a code preview (no line clipped) whose
      language chip / Shift-L / Settings → General → Preview language switch Swift, Rust,
      Python, TypeScript, Shell; the name; labelled colour rows (terminal, bright, app).
      Apply shows the theme's colour chip; while applying it spins, then pops with a tick
      and reads "Applied". Try / Favourite / Copy code are bare icons (grey, white on hover,
      tooltips with keys); ⋯ has Make Your Own, Move to Folder, Slack/Ghostty, Finder.
      ⌘P hides the column and the grid goes from 4 to 6 columns.
- [ ] `?` in the picker shows the key sheet; every key listed does what it says.
      Redesigned 2026-11-21 (owner: "too large on small screens"): a card of four groups
      (Move / Apply & preview / Organise / Windows) in three columns on the picker, two or
      one in a narrower space, scrolling if still too tall; keys as keycaps. ? / esc / any
      key / a click outside closes it. `?` with the search field focused and empty opens
      it (with text typed, `?` is part of the search); `/` still focuses search. Rendered
      with `--window-snapshot <dir> help` (picker 900×620 dark and light, the sheet alone
      at 700×520 / 520×420 / 360×300, over the large preview at 1440×900, 1024×768,
      2560×1440, 1080×1920 and the Store's at 1440×900) and looked at. Eyes: the real
      blur behind it (offscreen renders drop materials), the click-outside close, scrolling.
- [ ] Random theme (2026-11-21): **s** or the small grey dice beside the filter (tooltip
      "Random theme"; the key is only in the ? sheet) applies a random theme from what the
      search and the light/dark filter show (themes in folders included), never the
      current one, like ⏎. `utheme random` does the same from the CLI (RandomThemeTests).
      Check: the dice is quiet enough; pressing s repeatedly never repeats the current theme.
- [ ] ⌘1–4 /
      ⌘[ ⌘] switch Settings tabs; ⌘W, ⌘Q, ⌘V (share-code box) work in Settings; maker ⌘S,
      ⌘D, ⌘R, ⌘O, ⇧⌘W, ⌘=, ⌘-, Esc.
- [x] Fixed (2026-11-20): `UTHEME_HOME` scratch runs changed the real desktop picture.
      A scratch home (any `UTHEME_HOME` other than the real home) now gets `ScratchSystem`:
      wallpaper, light/dark, accent/highlight and every other `defaults` write, the colour
      notification, the Terminal.app profile, and app reloads (signals, `tmux source-file`,
      AppleScript, …) are faked into `<scratch>/.local/state/utheme/scratch-system.json` or
      skipped. The CLI says so on stderr, and each integration's result lists what it left
      alone ("scratch home, real Mac left alone: …"). Checked on macOS 27: `set` with
      accent/appearance/wallpaper on left `defaults read -g` and the desktop pictures as
      they were. ScratchSystemTests.
- [ ] Open the app with `UTHEME_HOME=<dir> open -n …/utheme.app` (or the binary), switch a
      few themes with the wallpaper, accent and light/dark integrations on: the real desktop
      doesn't change.

## 4c. Wallpapers per theme (docs/WALLPAPERS.md). VERIFY all (eyes)

- [ ] Scratch home first: `UTHEME_HOME=<dir> utheme wallpaper add <pic> --theme nord`, then
      `list`, `generate diagonal`, `set 1`, `next`, `remove <name>`: the original picture is
      still where it was; the copies live in `<dir>/.config/utheme/wallpapers/nord/`.
- [ ] Picker detail column: the wallpaper strip shows under the swatches without pushing
      the buttons off the column; the chosen one is ringed. Click another: the desktop
      changes (current theme) or it's remembered (other theme: switch to it and check).
- [ ] + → Add Pictures…, and dropping a picture from Finder on the strip: linked, chosen,
      set at once for the current theme. + → Generate Horizon Gradient looks good on a few
      themes, light and dark.
- [ ] Right-click → Remove on a linked picture: gone from the strip; the theme's own
      pictures and "Generated" have no Remove.
- [ ] ⌃⌘W cycles the current theme's wallpapers and wraps; ⌃⌘N steps through favourites
      (or installed themes) with each theme's chosen wallpaper. Change both in Settings →
      General; empty turns one off. A clash with another app shows a message.
- [ ] Settings → Appearance → Wallpaper shows the current theme's strip.
- [ ] With Follow my wallpaper on, choosing a linked picture doesn't make a new
      "Wallpaper" theme.

## 5. Integrations (real machine). VERIFY items

Enable each in Settings → Integrations (the toggle shows a consent sheet with the
exact edit). Then switch between a dark and a light theme a few times, with the app
open.

| id | What to check | Mechanism to verify |
|---|---|---|
| macos-appearance | Light/dark flips. First time: an Automation prompt for System Events (allow it). | osascript System Events. Needs `NSAppleEventsUsageDescription` (in Info.plist) |
| macos-accent | The accent colour (buttons, checkboxes) and text highlight change | **VERIFY**: do apps pick it up live after `AppleColorPreferencesChangedNotification`, or only after relaunch? |
| macos-wallpaper | Wallpaper changes on every display. Themes without a background get a generated gradient. | **VERIFY**: other Spaces aren't changed (known limitation; note what happens) |
| ghostty | Colours change in open windows | SIGUSR2 is documented to reload since Ghostty 1.2. **VERIFY** it does so on macOS (fallback: the `reload_config` action, ⌘⇧,). Also check that the `config-file = "…"` absolute path works |
| kitty | Live recolour | SIGUSR1 |
| alacritty | Live recolour (import + live_config_reload) | the `[general] import` hook lands correctly in your alacritty.toml |
| iterm2 | A "utheme" profile appears in Settings → Profiles and updates live | Dynamic Profiles copy |
| warp | A "utheme" theme appears in Appearance → Themes | `~/.warp/themes/utheme.yaml`; **VERIFY** that Warp reloads it |
| terminal-app (experimental) | A "utheme" profile is created and set as default; new windows use it | writes Terminal prefs via `UserDefaults(suiteName:)`. **VERIFY** it doesn't break other profiles |
| shell | In an open zsh in *any* terminal: switch, press Enter, and the colours change (OSC) | precmd hook + OSC 4/10/11. `echo $BAT_THEME $UTHEME_THEME`. bat/eza: `bat` on a source file and `ls` show the palette's colours (BAT_THEME=utheme, a cache in current/bat-cache built in the background; EZA_CONFIG_DIR=current/eza), unless you keep your own bat cache or eza theme.yml |
| neovim | Running `nvim` recolours within about a second of a switch. The native colorscheme is used if the plugin is installed. | fs_event watcher on `~/.local/share/utheme` |
| vscode / cursor | Theme "utheme" (generated) or the official one is selected; live | **VERIFY**: VS Code accepts the local extension registered in `~/.vscode/extensions/extensions.json` |
| zed | Theme switches live | `~/.config/zed/themes/utheme.json` + `"theme"` key |
| helix | Running `hx` recolours | SIGUSR1 (documented) |
| xcode (experimental) | After restarting Xcode, the "utheme" theme is selected | `.xccolortheme` + defaults |
| tmux | Status bar recolours in running sessions | `tmux source-file` |
| btop | Running btop recolours | SIGUSR2 (documented, 1.3.1+). Known upstream crash if signalled right after btop starts; note whether it happens |
| claude-code | Claude Code retints, **including the scrollback** (default `palette` style): scroll up after a switch; text is readable in a light theme too. `utheme style claude-code exact` then switch: exact colours, scrollback keeps the old ones. **VERIFY** the Palette/Exact picker under Settings → Integrations → Claude Code (written on Linux, never compiled) | `~/.claude/themes/utheme.json` (base `dark-ansi`/`light-ansi` + `ansi:` overrides) + `"theme": "custom:utheme"` |
| ctui / ttyp | Theme "utheme" in their configs | **VERIFY**: on macOS their config dir is `~/Library/Application Support/<name>`. Check it picks the right one |
| jankyborders / sketchybar | Colours update if installed | command reloads |
| obsidian | Each vault gets a "utheme" theme, selected | `obsidian.json` vault discovery on macOS |
| peek | Peek follows switches live; `theme = "utheme"` in ~/.config/peek/config.toml, restored on disable | Peek's default is already utheme; the key matters only if it was set to `system` |
| zen | After quitting and reopening Zen, its sidebar, toolbar and accent follow the theme, in every profile | `~/Library/Application Support/zen/profiles.ini` discovery. **VERIFY** that the CSS variables in `adapters/zen/zen.css.tpl` cover Zen's current UI; adjust the template if parts stay unthemed |
| vscodium | Same as VS Code, using `~/Library/Application Support/VSCodium` and `~/.vscode-oss/extensions` | |
| zed | Also try a `"theme": { "mode": "system", "light": …, "dark": … }` object: enabling replaces it, and disabling puts the object back exactly | |

Then:
- [ ] Settings → Integrations shows a green dot per working integration. Failures show their message.
- [ ] Turning each one **off** restores its file byte for byte (`git diff --no-index ~/config-backup/... ~/.config/...`).
- [ ] Settings → General → Run Checks reports "everything looks good". Delete a hook line by hand, Run Checks → Fix Problems, and it's restored.

## 6. Settings, auto mode, maker

Settings was rebuilt on 2026-11-20 (owner: "it doesn't scroll"): five pages in a
sidebar, each a grouped form. Rendered offscreen at 640×420 and 1000×760, light and dark,
scrolled to the bottom (`UThemeApp --window-snapshot <dir> settings`); nobody has used it.

- [ ] **Scrolls (the owner's bug)**: open Settings, shrink the window to its smallest
      (640×420); every page scrolls with the trackpad / mouse wheel to its last row
      (Integrations: the last category; Maintenance: Remove). Grow it; it stays usable
      at full screen width. Closing and reopening keeps the size and place.
- [ ] **Pages**: Integrations, Appearance, Themes, General, Maintenance in the sidebar with
      ⌘1–⌘5 (also ⌘[ / ⌘]); esc closes. Each page has a title and one-line summary at the
      top; help text sits under its section, left-aligned, never clipped.
- [ ] **Every setting still works** and lands in config.toml as before: Integrations
      (toggle → consent sheet → on; ⓘ details; colour styles; "Show apps that aren't
      installed"; "Finish by hand" box), Appearance (Auto mode toggle, dark/light theme
      pickers, now both disabled while Auto mode is off; Follow my wallpaper; From the
      Current Wallpaper; wallpaper toggles), Themes (installed count, favourites, Open the
      Theme Store, Make Your Own, Theme Studio, folders add/remove, import field and
      Import File or Folder…), General (shortcut field + Save, preview language, launch
      at login, Install `utheme` Command, Show Welcome Screen), Maintenance (Run Checks,
      Fix Problems, Open Backups Folder, Undo All Integrations… with its confirmation).
- [ ] The picker's ⌘1–⌘5 open those pages; a failed switch's banner says "Settings →
      Integrations"; the maker's follow-wallpaper help says "Settings → Appearance".

- [ ] Auto mode: turn it on, pick dark and light themes, then toggle macOS appearance in
      System Settings. utheme follows within about a second. Picking a light theme while
      dark saves it as the light choice (banner) without applying it.
- [ ] Hotkey field: change it to `ctrl+opt+cmd+y` and confirm it works. An invalid value shows an error.
- [ ] Launch at login toggles (check System Settings → General → Login Items).
- [ ] Install `utheme` Command creates the symlink, and `utheme list` works in a new shell.
- [ ] Themes tab: add `~/.config/omarchy/themes` (or any folder) and its themes appear. Import a
      git URL of an Omarchy theme (e.g. `https://github.com/bjarneo/omarchy-aura-theme`, if it
      exists) and check that "left out for safety" lists any .lua files.
- [ ] Make Your Own: dragging dots updates the preview live, Light/Dark and intensity work,
      dropping an image or "Use My Wallpaper" builds a matching theme, and Save & Apply applies it
      and adds it to the picker. No contrast warnings in normal use.
- [ ] Undo All Integrations… restores everything (compare with the backup).

## 6b. Store and share codes in the app. VERIFY all

(The Store moved out of Settings into its own window on 2026-11-20: §6e. Where this
section says "Store tab", read "Store window"; the rules are unchanged.)

Written on Linux without compiling (docs/STORE.md, "What the user sees"). Expect compile
fixes first; keep the behaviour. Use a scratch home with no `installed` key in config.toml,
so the starter set applies.

- [ ] **Picker shows installed themes only**: the 8 starters plus the current theme,
      favourites, dark/light picks and your own themes. Search and Dark/Light only find those.
- [ ] **+ card**: the last tile, "Get themes", is the same size and shape as a theme card.
      Clicking it opens Settings on the **Store** tab (second in the sidebar). With Settings
      already open on another tab, it switches to Store. Arrow keys reach it (it's after the
      last theme, with a selection ring) and Return opens the Store.
- [ ] **Store tab**: every built-in theme as cards, with search and the Dark/Light filter.
      Installed ones show "Installed ✓"; hovering shows **Remove**.
- [ ] **Install / Remove reflect in the picker at once**: install a theme, open the
      popover, it's there; remove it, it's gone (and unfavourited). Nothing outside
      config.toml changes (`installed = [...]`).
- [ ] **Remove refused**: on the current theme and on one of your own themes, Remove is
      disabled and its tooltip gives the kit's reason ("…is the current theme; switch to
      another one first" / "…one of your own themes…"). Check the tooltip shows on the
      disabled button (it's set on the button's row).
- [ ] **Trial from the store**: clicking a not-installed card starts the ten-second trial
      (banner in the Store with Revert / Keep and Install). Letting it run out reverts and
      doesn't install; Keep installs it. Clicking an installed card applies it.
- [ ] **Import code…**: paste the output of `utheme code nord` (or a theme's code from
      Copy Share Code): a preview with the name and a swatch row in the theme's own colours
      appears as you paste, with **Install**. Installing a built-in's code finds the
      built-in (no copy); a new code adds it to the picker under your themes.
- [ ] **Import errors inline**: change one character of a code: "Can't read this code: …
      doesn't check out…" in red under the field, and no Install button. `ut2-abc` says it's
      a newer version. A path or git URL shows an Import button instead; a bad path shows
      "Import failed: …" inline. Choose… imports a file or folder.
- [ ] **Copy share code**: right-click a card → Copy Share Code, in the picker and in the
      Store; the clipboard holds a `ut1-` code that imports back to the same colours.
- [ ] **Maker**: after Save (or Save & Apply), the share code for the saved theme shows
      under the buttons with a Copy button.
- [ ] **Favourites**: the Store's context menu offers Add to Favourites only on installed
      themes. ⌃⌥⌘] / ⌃⌥⌘[ only cycle installed themes (favourites first if 2+).

## 6c. Theme Studio (phase 1). VERIFY all (eyes)

docs/STUDIO.md. Built and driven on the Mac on 2026-11-20 in a scratch home with a
temporary script (not committed) that edited, undid, fixed, regenerated and saved, and
rendered the window to PNG; nobody has clicked through it yet. Use a scratch home
(`UTHEME_HOME=/tmp/ut .build/debug/UThemeApp --studio nord`) or the installed app.

- [ ] **Ways in**: picker right-click → Open in Studio; the card's ··· menu; ⌘E on the
      selected card (and it's in the `?` sheet); maker → Open in Studio (carries the dots,
      mode, intensity and picture; the maker closes); status menu → Theme Studio…;
      `utheme studio`, `utheme studio nord`, `utheme new --studio --accent '#e06c75'`
      both with the app running (distributed notification) and not running (launch args).
      Opening a theme that's already open just brings the window forward.
- [ ] **Window**: resizable, the green button goes full screen, a Dock icon and ⌘-Tab entry
      while it's open, gone again after closing (utheme back to a menu bar app). Title is
      "<name> — Theme Studio" with the close button's edited dot while there are unsaved changes.
- [ ] **Not in the name field at start**: typing doesn't rename and ⌘Z undoes Studio edits.
      Renaming (⏎ or clicking away) is one undo step.
- [ ] **Roles list**: Base / Accent / ANSI / Bright rows with swatch, value, a `derived`
      badge for keys with no line in colors.toml, a lock for locked keys, ⚠ on keys with a
      warning; ANSI 16 as a 2×8 grid (dot = set in the file). Clicking selects.
- [ ] **Inspector**: hex field (⏎ or leaving it applies, bad input beeps and reverts),
      system colour picker, Lightness / Chroma / Hue sliders move the previews live and a
      whole drag is **one** undo step; contrast readout with ✓/⚠ against the target;
      warnings with a "Lighten red to 2.3:1" button that fixes it; Derived and Locked
      switches; "Also changes" (e.g. red → color1, bright_red when derived); "Used by"
      lists integrations (enabled ones first, green dot).
- [ ] **Canvas**: terminal and editor tiles recolour on every edit (Track C will add more
      tiles); swatch strip selects keys; the warning bar at the bottom has Fix buttons.
      The editor's language switch works. Narrow windows stack the tiles.
- [ ] **Undo / redo**: toolbar arrows enable right after an edit, ⌘Z / ⇧⌘Z and Edit ▸ Undo
      work, action names show in the tooltips. Undo still works after a save and doesn't
      turn the saved copy back into the built-in.
- [ ] **Dark / Light** segmented control writes `mode`; Regenerate (popover with the maker's
      pad, intensity) changes only unlocked colours: lock `background`, regenerate, it stays.
- [ ] **Save** (⌘S, ⌥⌘S saves and applies): a built-in saves as "Nord (mine)" in
      `~/.config/utheme/themes/nord-mine`, the built-in folder is untouched; saving again
      saves in place with the old folder in `~/.local/state/utheme/backups/themes/<id>/`.
      The share code shows in the toolbar with Copy; the theme is in the picker and applies.
- [ ] **Unsaved changes**: closing asks Save / Keep as Draft / Discard Changes / Cancel.
      Keep as Draft (and quitting with ⌘Q) leaves the draft in
      `~/.local/state/utheme/studio/<draft-id>/`; next time the Studio opens, a banner offers
      Restore / Discard. Discard removes the folder. A blank draft you never touched closes
      without asking and isn't kept.
- [ ] **Nothing else changes while editing**: no integration file, `defaults` or wallpaper
      changes until you Save & Apply (compare `utheme doctor` and the integrations' files).
- Known: a copy of a built-in keeps its `[native]` names and `vscode.json` from Track A's
      save, so editors that use native themes (Neovim's tokyonight, VS Code) still show the
      original, not your edits. Needs an owner decision (drop `[native]` on copies whose
      colours changed?).
- Known: launching the app and sending `utheme studio` within the same second can lose
      the request (the notification arrives before the app listens); run it again.

### 6c-2. Studio phase 2, everywhere previews. VERIFY all (eyes)

docs/STUDIO.md phase 2. Built 2026-11-20; the window was rendered offscreen to PNG with a
temporary snapshot flag (not committed) for Tokyo Night and Catppuccin Latte (canvas pages,
highlight, Files view, an overridden `color1`) and looked at. Nobody has clicked through it.
Engine side: StudioPreviewTests.

- [ ] **Canvas pages**: the bar above the canvas has Previews | Files, then All / Close-up /
      Desktop / Terminal / Editor (remembered). All stacks the four, captioned. They are the
      large preview's own tiles (menu bar, folders, notes, Zen, editor window; tmux + btop,
      lazygit; full VS Code-style editor) drawn from the draft: drag a slider and every page
      follows live. The Swift ▾ menu switches the code language everywhere. The picker's
      large preview looks exactly as before (§6d).
- [ ] **What is this?**: pointing at anything coloured shows a chip with the key that paints
      it ("color4 also blue, accent"); a click selects it in the Roles list and Inspector;
      clicking the same thing again steps to the next key with that colour. On the Terminal
      page (and the close-up's left half) `color0–15` come first, elsewhere the named keys.
      The editor tile's language button still works. Anti-aliased text picks the text, not
      the background around it (most of the time; try small text).
- [ ] **Highlight**: the Highlight toggle veils everything not painted in the selected key's
      colour (the macOS accent counts for `accent`); hovering a row in the Roles list (or an
      ANSI cell) does the same while the pointer is there. Does it feel slow after an edit
      on a big screen? (Each scene is re-rendered once after edits stop, ~60–90 ms debug.)
- [ ] **Files view**: Previews | Files → integrations (enabled first, green dot), "All
      integrations" adds the rest (not installed ones say so). Each shows its files as
      rendered from the real templates, with Rendered / vs. saved / vs. live now; diffs are
      green/red, lines holding the selected colour are marked yellow with a count. A theme
      with its own `ghostty.conf` etc. says "using the theme's own …". "Also, when applied"
      lists the changes and reloads. Edits refresh it (½ s). Nothing is applied, no file
      outside `~/.local/state/utheme/studio/.plan-*` (removed straight away) is written.
- [ ] **Used by → Files**: in the Inspector, a "Used by" row opens that integration's files
      (switching on All integrations when it's off).
- [ ] **Style toggle**: Claude Code shows palette | exact with "(your setting)"; switching
      re-renders `claude.json` (dark-ansi vs. exact colours) and the list badge, and
      config.toml / `utheme style claude-code` are unchanged afterwards.
- [ ] **ANSI overrides (owner's answer Q2)**: select `color1`, change it: the grid cell gets
      a dot, "Overridden: 1 · Reset All" appears under the grid, the Inspector says
      Overridden with "Omarchy would derive #…" and Reset to Derived; colors.toml after
      saving has `color1 = …` last. Setting it back to the derived hex removes the line
      (no dot). Right-click a cell → Reset to Derived. Undo works for all of these.
- Known: Ghostty's and kitty's templates write the palette from the named colours (as
      Omarchy's do), so a `color1` override reaches only the apps "Used by" lists (iTerm2,
      Neovim, Warp, WezTerm, Zed); the scene's terminal tiles paint with `color0–15`, so
      they show the override where Ghostty wouldn't. The Files view is the ground truth.
- Known: shaded artwork (folder icons, the wallpaper, gradients) has no single key colour,
      so it isn't picked or highlighted.

### 6c-3. Studio phase 3, try and compare. VERIFY all (eyes)

docs/STUDIO.md phase 3. Built 2026-11-20. Engine side: StudioTryTests (trial applies and
reverts byte for byte, a trial cut short is reverted by the next process, any other apply
ends it, chained trials go back to the first theme, pictures, extraction, compare, history).
Rendered offscreen with `UTHEME_HOME=<scratch> .build/debug/UThemeApp --window-snapshot
<dir> studio` (base, history + scrubbed snapshot, compare side by side / split / swapped /
1100 pt wide, pictures panel, palette from a picture, trial banner) and looked at; `studio-try`
also really tried and reverted a draft in the scratch home. Offscreen renders draw bordered
buttons as blank boxes and drop banner opacity, so button labels and colours need eyes.
**Use a scratch home or be ready for your apps to change: Try applies to the real apps.**

- [ ] **Try** (toolbar, ⌘T; disabled before any theme was applied): every enabled app takes
      the draft at once, nothing is saved (no new theme in the picker, no folder in
      `~/.config/utheme/themes`). An orange banner says "Trying … back to <theme> in 30 s".
      `utheme trial` in a terminal shows it; `utheme current` names the draft "(on trial)".
- [ ] **Edits while trying** reach the apps about a second after you stop (a slider drag
      doesn't re-theme on every frame) and restart the countdown.
- [ ] **Revert** (or the countdown running out) puts back exactly what was there: compare
      Ghostty/VS Code/wallpaper/light-dark/accent to before, and `~/.local/share/utheme/current`
      matches the old theme. History (`utheme undo`) has no entry for the trial.
- [ ] **Keep and Save** saves the draft (built-ins as a copy) and applies the saved theme for
      real; the trial ends; the theme is in the picker. The picker's and the Store's trial
      banners say "Keep and Save" for a draft and do the same.
- [ ] **Safe exits**: closing the Studio window while trying reverts; ⌘Q while trying reverts
      before quitting; `kill -9` the app while trying, relaunch: it goes back and says
      "utheme quit while you were trying …".
- [ ] **Compare** (canvas header toggle): a row with Side by Side | Split, `B:` menu (As
      Saved / Applied Now / your themes / All Themes), swap ⇄ (and **Space**, except while
      typing in a field), "N differ" with a list of keys and both colours (click selects the
      key). Side by side: A and B labelled, every page; Split: drag the round handle, A's side
      still picks keys on click, B's side doesn't. Narrow windows keep the side columns.
- [ ] **History** (toolbar, ⌘Y): a strip under the canvas with a snapshot per edit (runs of
      the same edit within 3 s merge), undo/redo and saves (green tick). Pointing at one shows
      it on the canvas ("history preview" in A's label); clicking goes back to it as one
      undoable step. Keep as Draft / quit, restore the draft: the strip comes back with it.
- [ ] **Pictures** (toolbar): Add Pictures… (several), drop files on the panel, Use Desktop
      Picture (reads only); rows with thumbnail, ★ for the wallpaper, eyedropper, remove;
      drag rows to reorder. All undoable. The canvas backdrop follows the ★. Delete the
      original file before saving: the saved theme still has it. Saved order shows as
      `01-…`, `02-…` in `backgrounds/` (only when it isn't name order), `[macos] wallpaper`
      names the starred one.
- [ ] **Take colours from a picture** (eyedropper): unlocked colours change, locked ones stay,
      light/dark stays unless the panel's toggle is off; a note says how many changed; ⌘Z.
- Known: B is drawn without picking or highlight; the history strip holds colours, locks,
      light.mode and the name, not pictures (undo covers pictures).
- [ ] **Contrast targets** (toolbar ◐ Contrast, scratch `UTHEME_HOME`): rows for foreground,
      cursor, selection and color1–6/8–14 show current → target; red when below. Switch WCAG ⇄
      APCA (targets reset to that metric's defaults). Fit on one row moves only its lightness
      (hue looks the same) and lands on the target; Fit All is one ⌘Z. A locked key shows a lock
      and isn't moved. `color1` fits write `red`, not an override line (Files view).
- [ ] **Make Light / Make Dark** (same panel): a new draft "<Name> Light" opens, mode flipped,
      hues recognisable, readable on the new background; the original theme is unchanged
      (reopen it). Saved, its utheme.toml has `variant_of` = the original's id.

### 6c-4. Studio tricks: Shuffle, harmonies, paths. VERIFY all (eyes)

- [ ] Toolbar **Shuffle** (dice) opens the panel. Lock `background` and `accent`, then press
      **Space** in the Studio window (not in a text field): unlocked colours change, the locked
      two stay; each shuffle is one ⌘Z and one entry in the history strip. Wildness 0: nothing
      changes; 1: hues go anywhere. With Compare on, Space still swaps A/B and **⌘R** shuffles.
- [ ] **⌘[ / ⌘]** step back and forward through the history strip (it opens); beep at the ends.
- [ ] **♥ Like** a few greenish candidates, then shuffle: results lean green. Forget resets.
- [ ] **Harmonies**: each row's swatches look right (complementary = opposite hue); a click
      regenerates unlocked colours with those dots.
- [ ] **Path recipe** on: ANSI red…cyan follow the swatch strip (mono with one dot, duotone
      with two); **Shift hue** drags live and is one undo step; Curve applies on release.
### 6c-5. Studio tricks: Adjust. VERIFY all (eyes)

docs/STUDIO.md "Studio tricks: Adjust". Maths in PaletteAdjustTests; the panel compiles but
hasn't been opened. Use a scratch `UTHEME_HOME`.

- [ ] Toolbar **Adjust** opens the panel. Dragging Hue/Chroma/Lightness/Warm-cool/Contrast
      recolours the canvas live; on release the knob goes back to 0 and ⌘Z undoes the
      whole drag in one step (history strip shows one snapshot).
- [ ] Scopes: Neutrals leaves the reds alone; ANSI leaves background and accent alone;
      locked keys never change (lock `background`, drag Lightness on All).
- [ ] Harmonize at 1 pulls the hues toward the accent without red turning orange/pink;
      Tint neutrals gives the background a visible but slight accent cast.
- [ ] Brights from normals: Apply with each mode; Amount drags live. The color8 slider
      moves the comment grey in the editor/terminal tiles and the contrast figure updates.
- [ ] Files view after an adjust: colors.toml keeps derived keys derived (no flood of
      `color1 = …` lines after a hue rotate on All).
### 6c-6. Studio tricks: Chart, clashes, gamut, shades. VERIFY all (eyes)

Offscreen render: `UTHEME_HOME=<scratch> .build/debug/UThemeApp --window-snapshot <dir> studio-chart`.

- [ ] **Chart** (Previews | Files | Chart): Normal and Bright rows of six swatches, an L, C
      and H chart each, "spread N" (orange over 15). Drag a point: the colour changes live,
      one ⌘Z undoes the whole drag; a locked key's point doesn't move. Chroma chart shows a
      tick at each colour's sRGB edge.
- [ ] **Even out**: click flattens the row's lightness (spread near 0), ⇧-click its chroma;
      locked colours stay and set the target. One undo step.
- [ ] **Clashes** (Chart, and "Look-alikes" in the Inspector for the selected key): red/magenta,
      green/cyan, blue/magenta, each colour vs its bright, selection and color8 vs background.
      "Nudge apart" clears it with a small move, never touches the background or a locked key,
      and avoids making a new clash when it can.
- [ ] **Gamut edge**: under the Chroma slider, "sRGB max" follows L and H; "Max chroma" snaps.
- [ ] **Shades**: nine lightness and five chroma steps under the colour; click picks one (⌘Z).

### 6c-7. Studio tricks: vision, hover, test screens, role map. VERIFY all (eyes)
Offscreen first: `UTHEME_HOME=<scratch> .build/debug/UThemeApp --window-snapshot <dir> studio-tricks`.
- [ ] **Vision** (canvas header, eye menu): each mode recolours every page (and B in compare);
      Grayscale is grey. The banner names merging pairs (Tokyo Night, Deuteranopia: yellow /
      green, blue / magenta); clicking a key selects it; "Normal" turns it off.
- [ ] **Hover badge**: pointing at text shows its key, "fg on bg" swatches, the ratio and
      AA / AAA lights; on a flat fill only the key line. Click still selects (and cycles).
- [ ] **Tests page**: ANSI 16×16 table, git diff + ls + swiftc, htop, Claude Code; all
      follow edits live and pick keys on click.
- [ ] **Role map** (Inspector, below Used by): e.g. `blue` lists Zed functions, Neovim
      functions, git function names, ls directories, Obsidian H4/links, terminals' ANSI 4.

### 6c-8. Studio Simple mode (core and auto keys). VERIFY all (eyes)
Offscreen first: `UTHEME_HOME=<scratch> .build/debug/UThemeApp --window-snapshot <dir> studio-simple`
(new draft, one key set by hand, an auto key selected, Tokyo Night as opened; looked at
2026-11-24, AppKit controls draw blank offscreen).
- [ ] **Toggle**: Simple / All at the top of the Roles list; Simple is the default and is
      remembered after closing and reopening the Studio.
- [ ] **New draft** (blank or from the maker): Simple shows 11 core keys and "15 more set
      automatically · Show"; Show switches to All, where those keys carry an **auto** badge.
- [ ] **Core edit**: change background (or red): the surfaces (or orange, brown, bright_red)
      follow in the canvas; one ⌘Z undoes both.
- [ ] **Hand edit**: change an auto key: it becomes "Set by hand" in Simple; the Inspector's
      **Make Auto** brings back the computed colour (undoable). A locked auto key stays put.
- [ ] **Existing theme** (Tokyo Night): every non-core key is under "Set by hand" with its
      exact colour; **Make the Rest Auto** recomputes them in one step; save, reopen: they
      are still auto (utheme.toml has `[studio] auto`).
- [ ] **Tools**: Adjust (All), Shuffle, Fit All keep auto keys auto; Brights from normals
      makes the brights "Set by hand".

## 6d. Large live preview. VERIFY all (eyes)

docs/NEXT.md track C. Built on the Mac on 2026-11-20; every page was rendered for every
bundled theme with `./scripts/scene-contact-sheet.sh` (PNGs in `build/contact-sheet/`;
`CONTROLS=1` adds the pill, `THEMES=a,b SCALE=1` for a close look) and looked at. Opening
it from the picker, the keys and the full-screen window have **not** been tried by a
person. Use a scratch home (`UTHEME_HOME=/tmp/ut .build/debug/UThemeApp --picker`).

- [ ] **Ways in** (keys changed 2026-11-21, owner's request): P on a selected theme; a
      click on the detail column's code preview (a "Large preview · P" hint shows on
      hover; the language button inside still switches language and doesn't open it); the
      ⤢ button beside Try. P on a folder or the "Get themes" card does nothing. Space now
      does what ⏎ does everywhere: applies the theme, opens/closes a folder, opens the
      Store from the "Get themes" card.
- [ ] **Window**: fills the screen the picker is on, covering the real menu bar and Dock,
      with no rounded corners; esc or P shrinks it back to the picker where it was,
      with the theme you ended on selected. Clicking another app or the hotkey closes it
      like the picker. Reopening the picker shows the grid, not the preview.
- [ ] **Keys**: ↑ ↓ (k j) pages, clamped at the ends; 1 2 3 jump; ← → (h l) previous/next
      theme in the grid's order (search results and the light/dark filter respected,
      wraps at the ends, an open folder's themes included); ⏎ or space applies (the pill shows
      Applying… then Applied); t tries; L changes the code language; ⌘W closes everything.
      s shows a random theme from the same order (doesn't apply); ? opens the key sheet
      sized for the screen, ? / esc / a click closes it (also in the Store's large preview).
- [ ] **Pill and dots**: ‹ › and the dots are clickable; the pill shows the macOS accent
      utheme will set on the desktop page; it sits above the editor's status bar on page 3.
- [ ] **Fills any screen** (2026-11-21, SceneLayout): no bars on any display, the wallpaper
      reaches every edge, the menu bar spans the width, the folders sit in the top-right
      corner. Try the MacBook screen, a 16:9 external, and an ultrawide if there is one
      (21:9 and wider get a fourth window, a terminal). Since 2026-11-21 the scene is
      laid out at the screen's own point size and drawn at scale 1 (no upscaling): windows
      are real-size, so a big screen shows more wallpaper around them; at 1440×900 it's
      the old layout. **Text is as sharp as a real window** on the MacBook screen (the
      owner's "grainy" report: before, a 900-pt scene was scaled ×1.24 to 1117 pt) and on
      every external display.
- [ ] **Page 1, desktop**: a theme with a picture shows it as the wallpaper (`[macos]
      wallpaper` or the first in `backgrounds/`); others get colour blooms. Menu bar light
      or dark per `mode`. **Folders** (fixed 2026-11-21): icon, a gap, then the name under
      it, never over it; the selected one has a grey highlight and its name on an accent
      pill below the icon. Compare with real Finder folders after applying the theme (does
      macOS 27 tint them with the accent? NEXT.md open check). Editor in front with all 26
      code lines and its status bar above the pill, Zen with vertical tabs, Obsidian with
      the open note in the accent.
- [ ] **Page 2, terminal**: tmux (shell pane, btop pane, status line with the current
      window on the accent) and lazygit. Compare with a real Ghostty + tmux + btop after
      applying: ANSI colours, btop box colours, tmux status line.
- [ ] **Page 3, editor**: VS Code-like full window: activity bar, explorer, tabs, code in
      the preview language, terminal panel, status bar in the accent.
- [ ] **Studio** still shows its terminal and editor tiles unchanged.
- Known: the browser page and the Obsidian sidebar use the theme's colours as the
      snippets set them; real pages follow their own design. lazygit's selected line is on
      blue as lazygit's default; where the text wouldn't read on blue it turns black/white.
      Portrait screens work but leave the lower third as wallpaper.

**Checked on 2026-11-21 (owner's bug report: bars at the sides, folder names over the
icons, utheme's UI changing after the terminal):**
- `SCREENS=all CONTROLS=1 ./scripts/scene-contact-sheet.sh` renders every page for four
  themes at 1440×900, 1512×982, 1920×1080, 2560×1440, 3440×1440, 1366×768, 1024×768,
  5120×1440, 1500×1000, 1080×1920 and the report's 2000×1140; all looked at.
- `--window-snapshot <dir> large-preview` (scratch home; `THEMES=a,b`) renders the large
  preview in real windows at the same sizes (capped at this Mac's screen). The folder bug
  only shows there: a `.shadow` on the gradient folder front draws it too big and low in
  a live window, while ImageRenderer (the contact sheet) draws it right. Look at both.
- Switch timing, `UTHEME_TIMING=1 UTHEME_HOME=<scratch> UThemeApp --window-snapshot <dir>
  apply-timing` (picker + Store open offscreen, 10 switches, medians from the engine's
  commit, when the terminal's reload fires): before, the app heard of it after 15 ms (an
  empty `trial = nil` and the "Applying…" label re-rendered every window just before),
  drew it at 47 ms, and its light/dark + accent came only with macOS, after the accent
  (257 ms) and AppleScript appearance (338 ms) steps on the owner's Mac. After: heard at
  0.3 ms (4 ms with the look change), the windows' look switched at 4 ms, drawn at
  52 ms without a light/dark flip and ~90 ms with one (every window redraws).
- Eyes: the switch on the real desktop (Ghostty, picker, Store chrome, menu bar icon
  together), and no flicker when macOS catches up.

**Checked on 2026-11-21 (owner: "why is the preview so grainy?"; space/P keys):**
- Cause: the scene was laid out 900 pt tall and scaled up with `.scaleEffect`; SwiftUI
  scales the drawn layers, so text was stretched bitmaps (×1.24 on a 1728×1117 MacBook).
  Now `SceneLayout` lays out the screen's own size (1000×640 up to 6K, wide, portrait)
  and `SceneFit` draws it unscaled; only containers under 1000×640 scale down.
- `SIZES=1728x1117,1440x900,1024x768,2560x1440,1000x640,5120x1440,1080x1920,6016x3384
  THEMES=tokyo-night --window-snapshot <dir> large-preview` (now drawn on the Retina
  screen at 2x, borderless so big sizes aren't capped): text crops at 1728×1117 before
  (soft, smeared) and after (identical to 1440×900 at scale 1). Store cards now render at
  the window's backing scale (`displayScale`), and the Studio's pick bitmap/veil too.
- Eyes: open it on the MacBook screen and an external display and compare its text with
  a real Code / Ghostty window; on a 6K or 5K-at-1x screen the windows are real-size, so
  most of the screen is wallpaper (intended, like a real desktop). Keys: space/⏎ apply,
  P opens and closes, in the picker and the Store.

## 6d-2. Theme arc. VERIFY all (eyes)

Offscreen look: `UTHEME_HOME=<scratch> .build/debug/UThemeApp --window-snapshot <dir> arc`
(at rest, mid-turn, tinted, start of the list, ? sheet; the blur only shows live).
- ⌃⌘Y opens the crescent in the middle of the screen under the mouse, glass blurred behind
  it (masked to the crescent), a faint scrim; it rises in. Esc, click away, or switching
  apps closes it and hands focus back. Right-click menu → Theme Arc… opens it too.
- ← → / h l / ↑ ↓ spring the cards round; scroll wheel steps; a trackpad swipe follows
  the fingers and snaps on lift. Smooth at 120 Hz with ~40 themes (wraps round once
  there are more than 8; fewer stop at the ends with a small rubber band).
- Cards: wallpaper (or scene picture), name, palette dots, ★ for favourites, "Current" on
  the applied theme. After ~0.4 s resting, the crescent tints to the focused theme.
- ⏎ / space / click the middle card applies and closes; click a side card turns to it;
  Tab toggles All / Favourites; P closes the arc and opens the large preview; f, t, s, u,
  g/G, H/L, ? work.
- Hold-to-step: hold ⌃⌘, tap Y repeatedly: each tap steps right; releasing ⌃ or ⌘
  applies. Press ⌃⌘Y and let go without stepping: stays open to browse; ⌃⌘Y again closes.
- Settings → General → Theme arc: change / clear the shortcut (empty: ⌃⌘Y does nothing);
  Picker style Arc: ⌃⌘T opens the arc (and steps like above), Grid: the picker again.
- Decide: centred vs rising from the bottom edge (`ArcController.placement`); centred is
  the default, not yet compared live.

## 6e. Store window. VERIFY all (eyes)

docs/STORE.md "The Store window". Built 2026-11-20; rendered offscreen to PNG (Discover
light/dark, All, search, a collection, a theme's page and its terminal page, the large
preview, Import Code empty and with a code, a small 860×560 window) and looked at, and
timed with 500 synthetic themes (STORE.md "Speed"). Nobody has clicked through it. Use a
scratch home: `UTHEME_HOME=/tmp/ut .build/debug/UThemeApp --store`, and once with
`UTHEME_STORE_SYNTHETIC=500` for the big catalog.

- [ ] **Ways in**: picker + card (click, and arrow keys + Return), `+` and ⌘I in the
      picker, status menu → Get Themes…, ⇧⌘I, Settings → Themes → Open the Theme Store,
      `utheme store --open`, `utheme store --open nord` (opens Nord's page),
      `utheme open store`, each with the app running and not running. A second request
      brings the open window forward.
- [ ] **Window**: resizable (smallest 860×560, nothing clipped), green button goes full
      screen, Dock icon + ⌘-Tab while open, gone after closing (with the Studio open too,
      the icon stays until both are closed). Size and place are remembered.
- [ ] **Discover**: the banner shows a theme's desktop on the right over its blurred
      picture, with Install (Apply / In Use when installed), Try, Details; a different
      theme tomorrow. Shelves scroll sideways; See All opens the section.
- [ ] **Cards**: each shows its own desktop picture within a moment of appearing (a
      coloured stand-in first). Install installs at once (the picker has it; the
      Installed count changes); hover an installed card → Remove; Remove on the current
      theme or one of your own is disabled and its tooltip says why. Right-click menu:
      Show Details, Large Preview, Apply / Install, Try, favourites, Remove, Copy Share
      Code, Open in Studio, Open Source Page (only with a web source), Show in Finder.
- [ ] **Search and sort**: `/` focuses search; "catppuccin", an author's name, "light",
      a collection name all find themes; typing from Discover shows results; esc clears,
      ↓ / ⏎ go back to the grid. Sort menu: Name, Collection, Recently Added (dated themes
      first). Nothing found → "Search All Themes" from a narrower section.
- [ ] **A theme's page**: ↑ ↓ / 1–3 / dots switch Desktop / Terminal / Editor; ← → next
      theme in the grid's order; ⏎ installs (applies when installed); `t` tries (banner
      with Revert / Keep and Install, reverts after 10 s); `e` opens it in the Studio;
      ··· menu works; the source link opens the browser; family and "More from" cards
      open their pages; esc or ‹ goes back with the card still selected.
- [ ] **Large preview**: P on a card or on a page: fills the window (the screen in
      full screen), drawn at the window's size (crisp); ← → themes, ↑ ↓ pages, ⏎ or space
      applies, esc / P back. Space on a card or a page installs (applies when installed),
      like ⏎.
- [ ] **Keyboard on grids**: arrows and hjkl move the selection ring and scroll to it;
      on Discover ↑ ↓ jump between the banner and shelves; `[` `]` change section.
- [ ] **Import Code**: paste `utheme code rose-pine` output: the theme appears on the scene
      at once, Desktop / Terminal / Editor switch, Install installs (finds the built-in).
      A changed character shows the inline error and no Install. A path or git URL shows
      Import. The text survives switching sections.
- [ ] **Big catalog** (`UTHEME_STORE_SYNTHETIC=500`): flick-scroll All from top to bottom
      and back: smooth, pictures fill in when you stop; typing a search stays instant;
      22+ collections in the sidebar scroll. Memory stays reasonable (Activity Monitor;
      the picture cache is capped at ~190 MB).
- Known: pictures are rendered on the main thread (SwiftUI's `ImageRenderer`), ~25 ms
      each, only while scrolling has paused; a first look at a full grid takes ~1 s to
      fill in. A disk cache would make reopening instant if that bothers anyone.

## 6f. Switch transition (experimental). VERIFY all (eyes)

DESIGN §13. Built 2026-11-23; key frames rendered offscreen and looked at
(`UTHEME_HOME=/tmp/ut .build/debug/UThemeApp --window-snapshot /tmp/snap transition`,
`THEMES=tokyo-night,kanagawa`). Never seen live. Settings → Appearance → Switch transition.

- [ ] **Preview Transition** (Settings): desktop comes forward over Settings, the swipe
      shows the next theme's wallpaper and card, apps come back; nothing is applied.
- [ ] **Hotkey** ⌃⌘] / ⌃⌘[ from inside another app (a full-screen one too): focus and
      typing stay in that app (type during the transition), clicks pass through, the menu
      bar stays visible, the terminal recolours while the card shows.
- [ ] **Smooth** on a 120 Hz screen (no hitch at the start or at the commit); a big HEIC
      wallpaper starts within ~0.1 s.
- [ ] **Fast presses** (]]] quickly): each lands, no flashes back to the old wallpaper,
      ends on the last theme.
- [ ] **Two displays**: plays on both; Spaces / full-screen apps covered.
- [ ] **Reduce Motion** on: a plain fade. **Style** Fade: the same. Toggle off: instant
      switch as before.
- [ ] Wallpaper integration off: the same picture on both sides, only the card changes.
- Tune: `defaults write <bundle id> transitionSpeed 0.5` for half speed.

## 7. Safety (the most important section). Read SAFETY.md first

For each of Ghostty, VS Code, Zed, VSCodium, Helix and Zen, starting from a real config with
comments and your own settings:
- [ ] Enable → switch themes 3× → disable: the file is byte-identical to before
      (`cmp ~/config-backup/… ~/.config/…`).
- [ ] Enable, then change the theme setting yourself in the app (e.g. pick a theme in VS Code),
      then disable: **your pick is kept** and the app shows "kept your own …".
- [ ] Enable, add your own setting to a settings file utheme created, then disable: the file
      and your setting are still there.
- [ ] Each edit left a copy in `~/.local/state/utheme/backups/<id>/` (Settings → General →
      Open Backups Folder).
- [ ] Make a config read-only (`chmod 444`) and enable: utheme reports "left untouched for
      safety" and changes nothing.
- [ ] If anything in this section fails, it's a release blocker. Stop, fix it, and add a test
      to `SafetyTests`.

## 8. Robustness spot checks

- [ ] Quit the app mid-switch (Cmd-Q right after clicking): the next launch works and
      `utheme doctor` is clean (the `current` link is never half-written).
- [ ] Make `~/.config/ghostty/config` a symlink into a dotfiles folder: enabling Ghostty
      edits the target and leaves the symlink in place.
- [ ] Run `utheme set nord` in a terminal while the app is open: the app shows Nord the next
      time the popover opens (shared lock + state).

## Results

Mac pass 2026-10-18: macOS 27.0.1 (26A434), Swift 6.4, M2 Pro, two displays. No Screen
Recording permission, so colours were checked by asking the terminal for its background
(OSC 11) from inside a real window, plus file/defaults comparisons. Items that need a
person looking at the screen are marked **eyes**.

| Section | Result | Notes / fixes made |
|---|---|---|
| 1 build + tests | ✅ | App compiled after one fix: `main.swift` top-level AppKit calls need `MainActor.assumeIsolated` under Swift 6. One Linux-only-green test failed on macOS: folder import broke because `FileManager`'s URL enumerator returns `/private/var/…` for `/var/…` (fixed with the path enumerator). 64 → 72 tests, all passing. |
| 2 CLI | ✅ | All steps as described. The checklist's "undo → back to nord" was wrong (the dry run isn't history; undo goes to tokyo-night) and is fixed above. `.heic` wallpapers no longer live in `/System/Library/Desktop Pictures` top level on macOS 27 (there's an `iMac Blue.heic` one level down). CLI now prints why an enable was refused (it used to say ✓ for a read-only config). |
| 3 app bundle | ✅ / eyes | Builds, ad-hoc signed, LSUIElement. Bundled CLI finds its resources with `.build` moved away. Welcome window opens on first run with 13 detected integrations; Review Changes shows the exact diffs and `defaults` commands. Menu bar item present (`utheme: Nord`). Icon look: eyes. SwiftUI buttons/checkboxes have no accessibility labels (VoiceOver can't name them). |
| 4 picker | eyes | Not verified: the popover is transient, and the ⌃⌥⌘T keystroke sent via System Events opened no window I could see. Needs a person (or Screen Recording for the agent). |
| 5 integrations | see notes | **ghostty** ✅ SIGUSR2 reloads live on macOS (Ghostty 1.3.2), absolute `config-file` path works; disable now signals too, so the user's colours come back at once. **zed** ✅ settings + theme object round trip; no theme errors in Zed's log; live look: eyes. **zen** ✅ files: both profiles, `@import` goes first, everything removed on disable; CSS coverage: eyes (Zen was in use). Leftover: once Zen restarts while enabled, `prefs.js` keeps `toolkit.legacyUserProfileCustomizations.stylesheets=true`. **terminal-app** ✅ other profiles untouched (checked with a domain compare), new windows use the utheme profile; ❌ live: a running Terminal ignores profile edits from outside, so the AppleScript reload was removed (Shell integration covers open windows). **macos-accent** ✅ written, and an unset (Multicolour) accent is deleted again on disable; live pickup: eyes. **macos-appearance** ✅ flips; was not restored on disable (fixed). **macos-wallpaper** ✅ both displays; was not restored on disable and uninstall deleted the picture it pointed to (fixed). Other Spaces: eyes. **xcode** ✅ defaults + valid `.xccolortheme`, removed on disable; Xcode picking it up: eyes. **ctui / ttyp** ✅ `~/Library/Application Support/<name>` is where both keep their data. **claude-code**, **shell** ✅ round trip. **neovim**: the real `init.lua` here is a self-referencing symlink, so nothing could be hooked; utheme now says so instead of a silent ✓. VS Code, VSCodium, Helix, kitty, iTerm2, Warp, btop, tmux, Obsidian, JankyBorders, SketchyBar: not installed, so only file round trips in a scratch home. |
| 4c wallpapers per theme | eyes | 2026-11-23: engine + CLI tested (ThemeWallpaperTests; CLI run in a scratch home); app compiles. Strip, drops, hotkeys: eyes. |
| 6 settings / auto / maker | eyes | Not verified (GUI). `utheme new --from-image` and `--accent` work from the CLI. |
| 6 settings (rebuilt) | eyes | 2026-11-20: five sidebar pages, grouped forms; window sized by the window (hosting controller `.minSize` only), min 640×420, remembers its frame. Every page rendered offscreen at 640×420 (dark) and 1000×760 (light) and scrolled to the bottom; footers and controls checked. The owner's "doesn't scroll" didn't reproduce offscreen with the old code (it scrolled programmatically there), so whether wheel scrolling now works: eyes. |
| 6b store / share codes (app) | VERIFY | Written on Linux 2026-10-18, never compiled. The Store is now a window (6e). |
| 6e store window | eyes | 2026-11-20: compiles; rendered offscreen and looked at (fixes made: banner layout, detail stage letterboxing, footers); 500-theme timings in STORE.md. Clicking, keys, full screen, Dock icon: eyes. |
| 6c theme studio | eyes | 2026-11-20: compiles; driven by a throwaway script in a scratch home (edit, warning + fix, undo/redo, lock + regenerate, save as copy, save in place with backup, autosave on quit, restore banner, `--studio-draft` from `utheme new --studio`, the running-app notification from `utheme studio nord`); window rendered to PNG and looked right. Clicking, sliders, full screen, Dock icon, close sheet: eyes. |
| 6c-3 studio try/compare | eyes | 2026-11-20: compiles; StudioTryTests (13) on macOS and Linux; window rendered offscreen in a scratch home for every new state and looked at (fix made: the canvas header overflowed and pushed the side columns off narrow windows); a real Try → Revert in a scratch home via `--window-snapshot … studio-try`. Clicking, drag reorder, drops, real apps during Try, kill -9 recovery: eyes. |
| 6c-4 studio tricks | eyes | 2026-11-21: compiles; PaletteGenTests (seeded determinism, locks, wildness 0, harmony angles, path endpoints, taste drift). Panel, keys, live shift: eyes. |
| 6c-5 studio adjust | eyes | 2026-11-21: PaletteAdjustTests (9); panel builds, not opened. |
| 6d large preview | eyes | 2026-11-20: compiles; all three pages rendered for all 22 bundled themes with the contact sheet and looked at (layout fixes made: windows no longer hide the browser's tabs; lazygit's selected line kept readable). ScenePaletteTests cover contrast, light, monochrome and missing keys. Opening it, keys, full-screen window: eyes. 2026-11-21 (owner's report): fills any screen shape (SceneLayout + SceneLayoutTests), folder labels no longer run under the icons (live-window-only shadow bug), utheme's own windows switch with the terminal (AppLook, commit carries the SystemLook; timings in §6d). Rendered at 11 screen sizes, contact sheet and real windows. On the real desktop: eyes. |
| 7 safety | ✅ after fixes | Ghostty, Zed, Zen, Claude Code, ttyp, ctui, .zshrc, Terminal prefs, Xcode/accent defaults, wallpaper and appearance: enable → 3 switches → disable/uninstall gives the original back byte for byte. Kept-own-pick (Zed) ✅, backups per edit ✅, `chmod 444` refused with "left untouched for safety" ✅. VS Code/VSCodium/Helix in a scratch home. **Release-blocking bugs found and fixed, each with a SafetyTests case:** (1) a TOML/conf key edit dropped a trailing comment and reformatted the line, so Helix's `theme = "x"  # mine` came back without the comment; (2) CRLF files lost their final newline on every edit type (`"\r\n"` is one Character, so `hasSuffix("\n")` is false); (3) VS Code's `extensions.json` (every installed extension) was re-serialised with `atomicWrite`, bypassing the guard; now a guarded one-entry edit (`EditKind.arrayEntry`); (4) Terminal.app rewrote all profiles from a possibly empty read, with no backup or check; now refused/backed up/verified, and utheme's profile is removed on disable. |
| 8 robustness | ✅ | Symlinked config: target edited, link kept. 8 concurrent `set`s: no errors, doctor clean. `kill -9` mid-switch ×5: `current` always valid, doctor clean. App + CLI sharing state: eyes. |

Still open: everything marked eyes, plus VS Code accepting the local extension (not installed
here), Warp reload, btop's signal crash, and Ghostty's ⌘⇧, fallback (not needed: SIGUSR2 works).
