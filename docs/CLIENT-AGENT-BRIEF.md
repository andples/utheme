# Brief: make ttyp and ctui follow utheme live (macOS)

You are adding utheme's client protocol to two Rust TUIs owned by the same person:

- **ttyp**: typing test. Repo `andples/tui-type` (binary `ttyp`, ratatui + crossterm).
- **ctui**: calendar and tasks. Repo `andples/ctui` (binary `ctui`, default branch `master`).

utheme (`andples/utheme`, private) is a macOS theme switcher. It already themes both
apps the static way: it writes `themes/utheme.toml` into each app's config folder and
sets `theme = "utheme"`. The change only shows up on the next launch. Your job is live
switching: a running ttyp or ctui recolours within a second of `utheme set <theme>`.

## Read first
1. `git clone https://github.com/andples/utheme` (private; use `gh auth login` if needed).
2. `docs/CLIENT-PROTOCOL.md` is **the spec. Follow it exactly.**
3. For background only: `SAFETY.md` explains why clients write nothing but their heartbeat,
   and the `adapters/ttyp` and `adapters/ctui` folders under
   `Sources/UThemeKit/Resources/adapters/` hold the static themes the role tables match.
4. In each app repo, read its CLAUDE.md / README and how it loads themes and runs its
   event loop before changing anything.

## The hard constraints
- **macOS only.** On Linux and Windows each app must build and behave exactly as today:
  same dependencies, same behaviour, no new threads, no new files. Put the module and any
  new dependency behind `#[cfg(target_os = "macos")]` /
  `[target.'cfg(target_os = "macos")'.dependencies]`.
  `cargo build` and `cargo test` must pass unchanged on Linux. Use CI or Docker
  (`docker run --rm -v "$PWD":/w -w /w rust:latest cargo test`) to prove it.
- **Opt-in is the existing `theme = "utheme"`.** Any other theme value: no watching, no heartbeat.
- **Never write the app's own config** because of utheme, and never write anything under
  `~/.local/share/utheme` or `~/.config/utheme`. The only file a client writes is its
  heartbeat in `~/.local/state/utheme/clients/` (spec section 5).
- **Never crash, block startup, or freeze the UI** because of utheme. Every failure falls back
  (spec section 1) and is reported in the heartbeat's `error`.
- Respect `UTHEME_HOME` (spec section 2). That's how you test without touching real files.

## What to build (in both apps)
1. **`src/utheme_client.rs`**, the same file in both repos. It has no app-specific types,
   so it can become a shared crate later. ttyp and ctui are public and utheme is private,
   so don't add a git dependency on utheme. It should:
   - resolve `ROOT` and the paths;
   - `fn read_current() -> Result<Snapshot, String>`: canonicalize `current`, then parse
     `theme.json` and `palette.json` from that folder. `Snapshot { generation, id, name,
     mode, palette: HashMap<String, Rgb> }`. Fail if any key the app needs is missing;
   - a watcher: `notify` on the data folder (non-recursive), plus a 1 s `readlink` poll as a
     fallback. Debounce ~50 ms. Deliver a `Snapshot` (or error) whenever the resolved
     target changes, and `None` when `current` goes away. Integrate it however suits the
     app's event loop (a channel the loop polls, or a crossterm-friendly wake);
   - `heartbeat::write(app, version, generation: Option<&str>, error: Option<&str>)`
     (atomic tmp + rename, `mkdir -p`), and `heartbeat::remove()` on exit and on opting out;
   - `fn mix(a, b, t)` exactly as in spec section 7.
2. **App wiring:**
   - startup: if the theme is `"utheme"` on macOS, read the current snapshot before the first
     draw (so there's no flash of the default theme), start the watcher, write a heartbeat;
   - on each snapshot: map roles (spec section 7), swap the active theme, redraw;
   - the user picks another theme in the app (e.g. ttyp's command palette): stop watching,
     remove the heartbeat. Picking `utheme` again starts it;
   - exit (including Ctrl-C paths the app already handles): remove the heartbeat.
3. **Tests** (unit, in each repo): parsing a sample `theme.json`/`palette.json`; a
   missing or bad key gives an error, not a panic; `mix` matches the spec
   (`mix(#ff0000, #000000, 0.35) = #a60000`); role mapping; resolving through a symlink
   whose target is replaced mid-test. Gate macOS-only tests with `#[cfg(target_os = "macos")]`.
4. **Docs:** a short "Live themes with utheme (macOS)" section in each README.

## How to check it end to end (on a Mac)
Build utheme from its repo (`swift build -c release`, binary at `.build/release/utheme`).
Then follow spec section 8 with `UTHEME_HOME=/tmp/uth`, running each app with the same
environment and `theme = "utheme"` in its own config:
- the app starts already in the utheme theme;
- `utheme set catppuccin-latte` → recolours within ~1 s, with no restart and no flicker storm;
- `utheme clients` → `✓ ttyp … showing Catppuccin Latte` (and ctui);
- switch 10 themes quickly in a loop → the app ends on the last one;
- `utheme uninstall -y` → the app falls back cleanly and its heartbeat is gone;
- quit the app → its heartbeat is gone; `kill -9` it → `utheme clients` clears it;
- the app's own config file is byte-identical before and after (`cmp`).

## Git
- Work on a branch `utheme-live` in each repo. Commit in small working steps.
- Push the branches and open a PR in each repo, but **don't merge, tag, release, publish
  to crates.io, or touch the Homebrew taps** (`homebrew-ttyp`, `homebrew-ctui`). The owner
  reviews first.
- Don't change utheme. If the spec is wrong or missing something, write it down in the PR
  description ("Spec questions") rather than working around it silently.

## Report back
Per app: what works, the PR link, test output (macOS and Linux), and anything in the spec
you'd change.
