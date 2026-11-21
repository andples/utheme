Adapters: one folder per integration (adapter.toml + templates). _shared holds common templates.

Colour styles (DESIGN §12, "Scrollback keeps old colours"): an adapter can offer several
ways to colour its app with `[[style]]` entries (`id`, `summary`, `default = true` on one).
`[[file]]` entries with `style = "<id>"` are only rendered for that style, and templates
see `{{ style }}` and `{{#if style.<id>}}`. `{{ ansi key }}` names the terminal palette
slot nearest a colour ("ansi:blue"). Every style must produce the same set of outputs
(StyleTests checks this). Users choose with `utheme style <id> <style>`.

Platforms: `platforms = ["macos"]` (or `["linux"]`) limits an adapter to one OS; without it
an adapter is offered on both. Mark an adapter macOS-only when it needs a macOS app, a
`~/Library` path or `defaults`/AppleScript (xcode, iterm2, sketchybar, jankyborders, peek).
Each build only offers and detects its own platform's adapters (PlatformTests). docs/LINUX.md.
