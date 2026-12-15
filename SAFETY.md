# Safety: utheme never wipes your settings

utheme edits other apps' config files, so it is built around one rule: **it must
never lose or damage anything of yours.** Here is how that's enforced in code
(`Sources/UThemeCore/Safety.swift`, `Engine.swift`) and tested
(`Tests/UThemeKitTests/SafetyTests.swift`).

## Before anything happens
- **Nothing is touched until you turn an integration on**, and turning one on first
  shows the exact edit (a diff). Applying a theme with nothing enabled only writes
  inside `~/.local/share/utheme`, plus utheme's own `config.toml`, which records the
  theme as installed (docs/STORE.md).
- Installing or removing a theme only writes `config.toml`. Importing a share code
  only writes a new folder in `~/.config/utheme/themes`, never over an existing one;
  a code holds colours and a name, nothing that can run. Importing a file, folder or
  repo under the id of a theme you already have moves yours to
  `~/.local/state/utheme/backups/themes/` first.
- `utheme set <theme> -n` shows the full plan without doing anything.

## The only edits utheme makes to your files
1. **One marked block**, e.g. in `~/.config/ghostty/config`:
   ```
   # >>> utheme:ghostty >>> managed by utheme; `utheme disable ghostty` removes it
   config-file = "/Users/you/.local/share/utheme/current/ghostty.conf"
   # <<< utheme:ghostty <<<
   ```
   The block is purely additive: no separator lines, and a missing final newline is
   remembered, so removing it gives back the original byte for byte.
2. **One setting's value** (e.g. `workbench.colorTheme` in VS Code, `theme` in Helix
   or Zed). Only that value's text changes. Comments (including one at the end of that
   same line), order, formatting and every other setting stay exactly as they were.
   utheme never re-serialises your file.

3. **One entry in VS Code's extension list** (`~/.vscode/extensions/extensions.json`,
   and the VSCodium / Cursor equivalents), so the editor loads utheme's local theme
   extension. Only that entry is added or removed. Every other extension's entry keeps
   its exact text, and the list is never re-serialised.

Everything else utheme writes is its own: files under `~/.local/share/utheme`, or
files with `utheme` in their name (`themes/utheme.toml`, `utheme.css`, …).

## The guard on every write
Every change to a file utheme doesn't own goes through `UserFiles.edit`:
- **It refuses files that look unsafe to touch**: binary, over 5 MB, not UTF-8,
  read-only, or a folder.
- **It proves the edit is the narrow one intended** before writing:
  - Adding a block: no existing line may disappear, and removing the block again
    must give the original.
  - Removing a block: only the block's own lines may go, and nothing may be added.
  - Setting a TOML/conf key: at most the one key line changes, and a file that
    parsed before must still parse.
  - Setting a JSON key: every other setting keeps its exact value text, all text
    outside the object is unchanged, and no comment is lost.
  - Adding or removing utheme's extension-list entry: every other entry keeps its
    exact text and order, nothing outside the list changes, and the result is still
    strict JSON (no trailing commas or comments).
- **It backs the file up**, every time (`~/.local/state/utheme/backups/`, the 20
  newest copies per file, readable only by you).
- **It writes down the original value first**, so a crash part way can't lose it.
- **It re-reads the file just before writing**, and backs off if you or the app
  changed it in the meantime.
- **It writes atomically** (temp file + rename, keeping permissions and symlinks),
  **reads the result back**, and restores the backup if the result isn't exactly
  what was intended.

If any check fails, that one integration is skipped with a clear message. The file
stays as it was, and the other integrations still apply.

## Turning things off respects your changes
- **A setting you changed yourself is kept.** utheme restores the original only while
  the value is still the one it set. If you pick a different theme in VS Code, turning
  utheme off leaves your pick.
- **Files utheme created are removed only while they're exactly what it wrote**
  (checked by fingerprint). A settings file it created and you then added to is kept,
  with just utheme's key removed.
- **Lines you added inside a utheme block are kept** when the block is removed.
- **Folders utheme created are removed only if empty.**
- **Symlinks are removed only if they still point into utheme's folder.**
- macOS settings (accent, highlight) are restored only if still at utheme's value.
- **A setting that can't be put back right now** (a read-only file, say) stays on
  record; turn the integration off again once the file can be written.
- **The exception: a dynamic wallpaper.** macOS doesn't tell apps which aerial, dynamic
  or colour wallpaper you have, so if you pick a wallpaper for a theme, utheme can't put
  yours back. It says so first; choose it again in System Settings → Wallpaper.

## Never
- Never rewrites, reformats or re-serialises a user config file.
- Never installs extensions, plugins or client mods on its own.
- Never restarts your apps (Zen, Xcode: changes show at their next launch).
- Never runs code from an imported theme. Lua, scripts, terminal configs that name
  programs, and CSS are dropped at import. Names and app settings in its `utheme.toml`
  can't leave the comment or quotes they're written into, and its own `ghostty.conf`,
  `kitty.conf` or `alacritty.toml` (in a folder you placed yourself) loses any line that
  could name a program.
- Never saves over a `config.toml` of its own that it can't read; it says what's wrong.

## Tested
`SafetyTests` checks each rule above, including a randomized test: dozens of random
config files (comments, tables, whitespace-only lines, no final newline) go through
enable → several switches → uninstall, and must come back byte for byte.
