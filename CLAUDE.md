# utheme

A macOS theme switcher that uses Omarchy's theme format.

- `DESIGN.md`: how it works. `SAFETY.md`: how it protects users' config files.
- `docs/`: the Studio, Store, wallpapers, client protocol and Linux.
- Test with `swift test`, and `./scripts/linux-test.sh` for Linux (Docker).

## Layout

- `UThemeCore`: everything platform-neutral, including the bundled themes and adapters.
- `UThemeMac` and `UThemeLinux`: each system's integration.
- `UThemeKit`: a thin umbrella over those three. Front ends import this.
- `utheme`: the command line tool. `UThemeApp`: the menu bar app.

## Rules
- **Never wipe or damage a user's settings (SAFETY.md).** Every write to a non-utheme file
  goes through `UserFiles.edit` with an `EditKind`. Never call `atomicWrite` on a user
  file directly. New edit types need a matching `EditGuard.verify` case and a SafetyTests test.
- Never rewrite a user's config file. Only marker blocks (`MarkerBlock`) or one-key edits
  (`JSONCEdit`, `KeyLineEdit`), recorded in state so `disable` restores them exactly.
- Palette resolution and `.tpl` rendering must stay byte-identical to Omarchy. The
  ParityTests fixtures come from `scripts/make-parity-fixtures.sh` (run on Omarchy).
- Most integrations are data: `Sources/UThemeCore/Resources/adapters/<id>/adapter.toml` +
  templates (`platforms = [...]` when one OS only). Write Swift (`BuiltinAdapters.swift` in the
  core, `MacAdapters.swift` / `UThemeLinux` per platform) only when a manifest can't express it.
- Releasing needs explicit approval.
- Split text into lines with `splitLines` only, so CRLF behaves the same on macOS and Linux.
- Never edit generated theme folders by hand. Rerun `scripts/make-base16-themes.py`.
- Run anything that applies themes with `UTHEME_HOME=<scratch dir>`, so the real Mac is left alone.
- Commit after each working step.
