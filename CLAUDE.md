# utheme: handoff

macOS theme switcher on Omarchy's theme format. The plan is in DESIGN.md, the user docs in
README.md, and the Mac verification checklist in TESTING.md.

## State (2026-10-18)
- Engine (`Sources/UThemeKit`), CLI (`Sources/utheme`), 20+ adapters (incl. Zen, VSCodium, Zed) and 64 tests: built and
  tested on Linux via `./scripts/linux-test.sh` (Docker `swift:6.1`).
- Menu bar app (`Sources/UThemeApp`): written but **never compiled**. The first Mac pass
  must build it and fix compile errors (TESTING.md §1).
- Every "VERIFY" item (reload signals, accent liveness, VS Code local extension, …) is
  unconfirmed until tested on a Mac.

## Rules
- **Never wipe or damage a user's settings (SAFETY.md).** Every write to a non-utheme file
  goes through `UserFiles.edit` with an `EditKind`. Never call `atomicWrite` on a user
  file directly. New edit types need a matching `EditGuard.verify` case and a SafetyTests test.
- Never rewrite a user's config file. Only marker blocks (`MarkerBlock`) or one-key edits
  (`JSONCEdit`, `KeyLineEdit`), recorded in state so `disable` restores them exactly.
- Palette resolution and `.tpl` rendering must stay byte-identical to Omarchy. The
  ParityTests fixtures come from `scripts/make-parity-fixtures.sh` (run on Omarchy).
- Most integrations are data: `Sources/UThemeKit/Resources/adapters/<id>/adapter.toml` +
  templates. Write Swift (`BuiltinAdapters.swift`) only when a manifest can't express it.
- Repo is private. Going public or releasing needs explicit approval.
- Commit after each working step.
