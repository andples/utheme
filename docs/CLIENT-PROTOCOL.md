# utheme client protocol, v1

How an app follows utheme **live**: it reads the current theme itself, notices
each switch within a second, and reports back what it is showing. utheme never
edits the app's files to make this work. ttyp and ctui are the first clients.

**Scope: macOS only, for now.** On every other OS a client must behave exactly
as it did before it learned this protocol (in Rust: put the whole client behind
`#[cfg(target_os = "macos")]`). utheme itself only reports clients on macOS.

## 1. Opting in

The app's existing theme setting is the switch: `theme = "utheme"` in the app's
config. That is the value utheme's integration already writes (it also writes a
static `themes/utheme.toml`), and a user can set it by hand.

| Platform | `theme = "utheme"` means |
|---|---|
| macOS, protocol supported | follow utheme live (this document) |
| anywhere else, or an older app version | load the static `themes/utheme.toml` as before |

If following fails (utheme not installed, files missing or unreadable), fall back
to whatever the app does with `theme = "utheme"` without this protocol: its normal
theme loading (typically the static `themes/utheme.toml`, by the app's usual rules
for when it reads theme files), else its default theme. Following utheme must never
stop the app from starting, crash it, or block its UI.

Any other theme value: the app ignores utheme completely (no watching, no heartbeat).

## 2. Where things are

`ROOT` is `$UTHEME_HOME` if set and non-empty, else `$HOME`. (`UTHEME_HOME`
moves every utheme path, which is how tests run against a scratch folder.)

| Path | What |
|---|---|
| `ROOT/.local/share/utheme/current` | symlink to the active generation folder. Replaced atomically on every switch |
| `…/current/theme.json` | theme metadata |
| `…/current/palette.json` | the fully resolved palette |
| `…/current/generation` | the generation id + `\n` |
| `ROOT/.local/state/utheme/clients/` | heartbeats (section 5). The only place a client writes |

A generation folder is never modified after `current` points at it. utheme
deletes old generations after a while.

## 3. The files

`theme.json`:
```json
{ "protocol": 1, "id": "nord", "name": "Nord", "mode": "dark",
  "generation": "20261018-123921-077-18ee-nord", "directory": "…" }
```
- `protocol`: integer. Later versions only add keys, so accept any value ≥ 1.
  Files from utheme before this protocol have no `protocol` key; accept those too.
- `mode`: `"dark"` or `"light"`.
- Ignore keys you don't know.

`palette.json`: a flat object of strings. Colours are `#rrggbb`. These keys are
always present:

```
background  foreground  accent  muted  selection  cursor
selection_background  selection_foreground
dark_background  lighter_background  light_foreground  bright_foreground
red  orange  yellow  green  cyan  blue  magenta  purple  brown
bright_red  bright_yellow  bright_green  bright_cyan  bright_blue  bright_magenta
color0 … color15     (the 16 terminal colours)
mode                 ("dark" | "light")
```
Other keys (aliases like `bg`, `fg`) may appear; don't depend on them. Parse colours
case-insensitively. A palette missing a key you need counts as unreadable.

## 4. Reading and watching

**Read a generation consistently.** Resolve the `current` symlink once (e.g.
`std::fs::canonicalize`) and read `theme.json` and `palette.json` from that
resolved folder. Reading `current/…` path by path can straddle a switch.

**Notice switches.** Watch the folder `ROOT/.local/share/utheme` (not recursive)
for changes to the `current` entry. On macOS use FSEvents or kqueue (e.g. the
`notify` crate). Also poll `readlink(current)` every 1 s as a fallback, since
watches can be dropped. When the resolved target differs from the one last applied:
1. debounce ~50 ms (a switch is one rename, but be tolerant),
2. read the new generation as above,
3. on success, swap your colours and redraw, then write a heartbeat,
4. on failure, keep the colours you have and write a heartbeat with `error`.
   Don't retry that generation: it was complete before `current` pointed at it and
   never changes, so a retry gets the same answer. The next switch (or a restart)
   tries again.

If `current` disappears (`utheme uninstall`), go back to the fallback in section 1
and remove your heartbeat. If it reappears later, follow it again.

Do the reading off the UI thread, or keep it to a few small file reads per switch.
Never busy-loop.

## 5. Heartbeat

After each apply (including the first, at startup), write
`ROOT/.local/state/utheme/clients/<app>-<pid>.json`:

```json
{ "protocol": 1, "app": "ttyp", "version": "0.3.0", "pid": 4242,
  "generation": "20261018-123921-077-18ee-nord" }
```
- `app`: the binary name. Lower-case, `[a-z0-9-]`.
- `generation`: the utheme generation whose colours are on screen, or `null` if
  you are showing your own theme (the fallback). After a read error you keep the
  colours you had, so this stays the generation still shown, and `error` is added.
- `error`: a short reason, present only when the last read failed.
- Write atomically: write `<app>-<pid>.json.tmp` in the same folder, then rename it
  over `<app>-<pid>.json`. Create the folder if it's missing. utheme only reads `*.json`.
- Delete your file on clean exit, and when the user switches the app to another
  theme. utheme deletes heartbeats of processes that no longer exist, so a crash
  leaves nothing stale for long.

`utheme clients` shows them:
```
✓ ttyp 0.3.0 (pid 4242): showing Nord
! ctui 0.5.1 (pid 4250): still on 20261018-120000-…
✗ ctui 0.5.1 (pid 4251): palette.json unreadable (still on 20261018-120000-…)
```

How a client structures its code (e.g. `read_current(needs: &[&str])` taking the keys
the app needs) is up to it; only the files and behaviour above are the protocol.

## 6. Rules

- Write nothing anywhere under `ROOT/.local/share/utheme` or `ROOT/.config/utheme`.
  Only your own heartbeat file, as above.
- Never change your own config because of utheme (don't write `theme = …`).
  The user's setting stays theirs.
- Don't run anything utheme's files point at. Palettes are data.
- Off macOS, none of this code runs.

## 7. Role mappings

These match the static themes utheme already generates, so live and static look
the same.

`mix(a, b, t)`: per 8-bit sRGB channel, `round(a·(1−t) + b·t)`, rounding half up.

**ttyp**

| ttyp | palette |
|---|---|
| `bg` | `background` |
| `fg` | `foreground` |
| `sub` | `muted` |
| `main` | `accent` |
| `correct` | `foreground` |
| `error` | `red` |
| `error_extra` | `mix(red, background, 0.35)` |

**ctui**

| ctui | palette |
|---|---|
| `bg` | `background` |
| `fg` | `foreground` |
| `sub` | `muted` |
| `main` | `accent` |
| `error` | `red` |
| `lists` | `red, orange, yellow, green, cyan, blue, magenta` |

## 8. Checking a client

```sh
export UTHEME_HOME=/tmp/uth && rm -rf $UTHEME_HOME && mkdir -p $UTHEME_HOME
utheme set nord                 # writes $UTHEME_HOME/.local/share/utheme/current
# run the app with UTHEME_HOME set in its environment, and theme = "utheme" in its own config
utheme set catppuccin-latte     # the app recolours within ~1 s
utheme clients                  # ✓ app (pid …): showing Catppuccin Latte
utheme uninstall -y             # the app falls back; its heartbeat is gone
```
