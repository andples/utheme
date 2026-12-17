# utheme

One theme for your whole Mac, switched from the menu bar or the terminal.

utheme is an early version, and some parts are unfinished.

- Themes your terminals, editors, shell tools, wallpaper, light/dark mode and accent colour together
- Over 400 built-in themes, and it works with [Omarchy](https://github.com/basecamp/omarchy) themes
- Make your own from a colour, a picture or your wallpaper, or edit every colour in the Studio
- Vim inspired hotkeys in the theme picker
- Shows you each edit to your config files before making it, and can undo it

## Install

Requires macOS 14 or later and Swift.

With Homebrew:

```sh
brew tap andples/tap
brew trust andples/tap   # needed on Homebrew 6 and later
brew install andples/tap/utheme
ln -sf "$(brew --prefix)/opt/utheme/utheme.app" /Applications/utheme.app
```

Or from a clone of this repo:

```sh
./scripts/build-app.sh --install
```

The script builds `utheme.app` into `/Applications`.

Open utheme and choose which apps to theme. macOS asks for permission to control System Events,
which utheme uses to change light/dark mode and the wallpaper.

Homebrew also installs the `utheme` command. With the script, go to Settings → General → Install
`utheme` Command to use it in the terminal.

## Supported apps

| | |
|---|---|
| macOS | light/dark mode, accent colour, wallpaper |
| Terminals | Ghostty, kitty, Alacritty, iTerm2, Warp, WezTerm, Terminal.app (experimental) |
| Editors | Neovim, VS Code, Cursor, VSCodium, Windsurf, Zed, Helix, Xcode (experimental) |
| Command line | zsh, bash, bat, delta, eza, fzf, glow, git, tmux, btop, Claude Code |
| Other apps | Zen Browser, Obsidian, JankyBorders, SketchyBar, Slack (paste in) |
| My apps | [Peek](https://github.com/andples/peek), [ctui](https://github.com/andples/ctui), [ttyp](https://github.com/andples/tui-type) |

iTerm2, Warp and WezTerm need one step by hand, which utheme explains when you turn them on. Zen and
Xcode show a new theme after a restart. Programs that use the terminal's own colours, such as
lazygit, follow the terminal's theme.

## Keys

`⌃⌘T` opens the picker from any app.

| Key | Action |
|---|---|
| `h` `j` `k` `l` or the arrow keys | move |
| `enter` / `space` | apply |
| `/` | search |
| `tab` | all, dark or light themes |
| `p` | large preview |
| `t` | try the theme for ten seconds |
| `s` | random theme |
| `?` | all keys |
| `esc` | close |

These work from any app:

| Key | Action |
|---|---|
| `⌃⌘]` / `⌃⌘[` | next and previous theme |
| `⌃⌘W` | next wallpaper for the current theme |
| `⌃⌘N` | next theme, with its wallpaper |
| `⌃⌘Y` | theme arc, a smaller switcher |

`⌃⌘T` and `⌃⌘N` replace two Finder shortcuts while utheme is running. You can change or turn off the
shortcuts in Settings → General.

## Command line

```sh
utheme list                    # installed themes
utheme set tokyo-night         # switch theme
utheme undo                    # go back to the previous theme
utheme pick                    # choose a theme in the terminal
utheme enable ghostty neovim   # choose which apps to theme
utheme disable ghostty         # stop theming an app and undo the edit
utheme store catppuccin        # search all the themes
utheme new --accent '#ff6b9d' --name "Hot Pink" --apply
utheme import https://github.com/someone/omarchy-sunset-theme
utheme doctor --fix            # find and repair problems
```

`utheme --help` lists the rest. The command also builds on Linux, but it can't theme the desktop
there yet.

## Your config files

utheme doesn't touch an app's config until you turn that app on. It then adds one marked block or
changes one setting, and backs the file up first. Turning the app off puts the file back and keeps
any changes you made yourself. [SAFETY.md](SAFETY.md) explains this in detail.

macOS doesn't let utheme save an animated wallpaper, so if you use one and turn on the wallpaper
integration, you will have to choose it again yourself afterwards.

To undo everything and remove utheme's files, run `utheme uninstall`. Backups are in
`~/.local/state/utheme/backups`.

## Config

Settings are in `~/.config/utheme/config.toml`, and your own themes are in
`~/.config/utheme/themes/`. You can support another app by adding a folder to
`~/.config/utheme/adapters/`.

## Development

```sh
swift test
```

[DESIGN.md](DESIGN.md) explains how utheme works. To make your own app follow the theme, see
[docs/CLIENT-PROTOCOL.md](docs/CLIENT-PROTOCOL.md).

## License

MIT. The bundled themes keep their own licences, which are listed in [CREDITS.md](CREDITS.md).
utheme includes material from Omarchy (MIT); see [NOTICE](NOTICE).
