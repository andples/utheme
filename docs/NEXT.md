# What's next (handoff, 2026-10-18)

Where utheme, ttyp and ctui stand after the live-theme, colour-style and store work, and
what to do next, in order. CLAUDE.md has the rules; this is the to-do list.

## Where things stand

| | State |
|---|---|
| **ttyp** (andples/tui-type) | **v2.7.0 released** (GitHub, Homebrew, crates.io): follows utheme live on macOS. `main` also has an **unreleased speed-up** (a12261f): recolour ~15 ms instead of ~400 ms, re-follow after a reinstall ~25 ms, idle wake 1/s instead of 5/s. |
| **ctui** (andples/ctui) | **v0.2.0 released** (GitHub, Homebrew, crates.io): same feature, plus `:theme utheme` works without the static file. `master` has the same **unreleased speed-up** (243559d). |
| **utheme** (private) | Client protocol settled (CLIENT-PROTOCOL.md, ca0f88b). **Colour styles** (DESIGN §12): Claude Code uses the terminal palette so Ghostty recolours its scrollback. **Theme store + share codes** (STORE.md): engine and CLI tested on Linux; **the app side has never been compiled**. |

`src/utheme_client.rs` and `scripts/utheme-e2e.sh` are byte-identical in ttyp and ctui;
change both together.

## Next, in order

1. **Compile and check the app on a Mac.** `swift build` will likely need small fixes
   in Sources/UThemeApp (the store UI was written on Linux; CLAUDE.md lists the
   uncertain spots). Then work through TESTING.md §6b (store, + card, share codes) and the
   claude-code row (scrollback recolours in Ghostty, light themes readable, Palette/Exact
   picker in Settings). Use `UTHEME_HOME=/tmp/uth` unless the owner says otherwise.
2. **Two small store decisions** (the owner's call; suggestions in brackets):
   - `utheme favorite` on a theme that isn't installed. [Install it.]
   - Removing a theme that auto mode uses as `dark_theme`/`light_theme` (auto mode
     silently installs it again). [Refuse, and say why.]
3. **Release the ttyp/ctui speed-ups** as ttyp 2.7.1 and ctui 0.2.1, once the owner says go
   (each repo's `scripts/release.sh patch`, pipe `y`; then `cargo publish`; ttyp-core is
   unchanged).
4. ~~Look into the 3 SafetyTests that fail on Linux.~~ **Done 2026-10-18:** Linux
   Foundation's `components(separatedBy: "\n")` can't split inside a `"\r\n"` grapheme
   (macOS can), so CRLF files were one long "line" on Linux. All line handling now goes
   through `splitLines` (scalar-level, same on both). 95 tests pass on Linux.
5. **Extend colour styles to other tools** that leave RGB colours in the scrollback
   (DESIGN §12): the shell integration's bat/delta when a theme names a native bat
   theme, glow, hex-coloured prompts or `LS_COLORS`. Only when someone notices it.

## Later, needs the owner first

- **Distribution.** Not the Mac App Store (the sandbox forbids editing other apps'
  files, signalling them and other apps' defaults). Instead: Developer ID signing +
  notarization, a DMG on GitHub releases, a Homebrew cask, Sparkle for updates. Needs the
  repo (or a release repo) to go public and a licensing check of the bundled themes
  (NOTICE, each theme's `license`).
- **Community themes** (STORE.md, "Community"): a public index of share codes, e.g.
  `andples/utheme-community`, submissions by pull request, a Community section in the
  Store. Needs: a public repo, moderation (reporting/removing entries), and the owner's OK
  for the app to fetch over the network.
- **iPhone companion.** iOS can't theme other apps or set an accent colour, but an
  App Store-friendly companion could: browse/install themes and share codes, sync with
  the Mac over iCloud, offer Shortcuts actions (current theme, theme wallpaper) so an
  automation sets the wallpaper and Light/Dark, and let the owner's own apps (upomo)
  follow the theme. Start by splitting UThemeKit into a portable core (palette, generator,
  share codes, catalog) and the Mac-only integrations. Write a design doc first, like
  STORE.md.
