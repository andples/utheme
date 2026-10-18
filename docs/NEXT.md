# What's next (handoff, 2026-10-18, evening)

Where utheme, ttyp and ctui stand, and what's open. CLAUDE.md in each repo has the rules.

## Where things stand

| | State |
|---|---|
| **ttyp** (andples/tui-type) | **2.7.1** on GitHub, Homebrew and crates.io (ttyp-core stays 2.5.0). Follows utheme live on macOS with `theme = "utheme"`: about 15 ms to recolour, back at once after a utheme reinstall. |
| **ctui** (andples/ctui) | **0.2.1** on GitHub, Homebrew and crates.io. Same live following; `:theme utheme` works without a static `themes/utheme.toml`. |
| **utheme** (private) | Client protocol settled (CLIENT-PROTOCOL.md). **Colour styles** (DESIGN §12): Claude Code uses the terminal palette, so Ghostty recolours its scrollback on a switch. **Theme store and share codes** (STORE.md): engine and CLI tested; 95 tests pass on Linux. **The app side of the store has never been compiled.** |

`src/utheme_client.rs` and `scripts/utheme-e2e.sh` are byte-identical in ttyp and ctui;
change both together.

## Open

1. **Compile and check the utheme app on a Mac.** The store UI (picker + card, Settings →
   Store, Import code…, Copy Share Code, the maker's code) was written on Linux, so
   `swift build` may need small fixes in Sources/UThemeApp; CLAUDE.md lists the uncertain
   spots. Then TESTING.md §6b and the claude-code row (scrollback recolours in Ghostty,
   light themes readable, the Palette/Exact picker in Settings).
2. **Check the Sol crash fix on the Mac.** Flipping through themes about once a second
   crashed Sol (segfault in its appearance/accent handling). utheme now skips light/dark
   and accent changes that wouldn't change anything, posts the accent notification only
   when the accent changes, and while switches come less than 3 s apart
   (`Engine.settleGap`) holds light/dark and accent back, applying them once for the
   theme you stop on (`Engine.settle`; the CLI starts a background `utheme settle`, the
   app uses its worker queue). To check: `swift build`, then run `utheme next` 15 times,
   one a second, with Sol open. Sol should stay up, and light/dark and accent should
   match the last theme about 3 s after you stop.
3. **Two store decisions for the owner** (suggestions in brackets):
   - `utheme favorite` on a theme that isn't installed. [Install it.]
   - Removing a theme auto mode uses as `dark_theme`/`light_theme`; auto mode quietly
     installs it again. [Refuse, and say why.]
4. **ttyp's update notice is slow to notice releases.** It checks GitHub at most once a
   day (`CHECK_EVERY` in `src/update.rs`), so releases close together are missed: a Mac
   on 2.7.0 showed no notice for 2.7.1. Checking on launch when the last check is over
   about an hour old would fix it. ctui has no update notice.
5. **Colour styles for other tools**, when someone notices the same scrollback problem
   (DESIGN §12): bat/delta with a native bat theme, glow, hex-coloured prompts or
   `LS_COLORS`.

## Later, needs the owner first

- **Distribution:** not the Mac App Store (its sandbox forbids what utheme does).
  Developer ID signing + notarization, a DMG on GitHub releases, a Homebrew cask, Sparkle
  for updates. Needs a public repo (or release repo) and a licensing check of the bundled
  themes (NOTICE, each theme's `license`).
- **Community themes** (STORE.md, "Community"): a public index of share codes with
  submissions by pull request and a Community section in the Store. Needs a public repo,
  moderation, and the owner's OK for the app to go online.
- **iPhone companion:** iOS can't theme other apps, but a companion could browse and
  install themes, use share codes, sync with the Mac over iCloud, give Shortcuts the
  current theme's wallpaper and light/dark for an automation, and let the owner's own
  apps (upomo) follow the theme. Split UThemeKit into a portable core first, and write a
  design doc like STORE.md.
