#!/usr/bin/env bash
# Regenerates Tests/UThemeKitTests/Fixtures/omarchy with Omarchy's own scripts.
# Run on an Omarchy machine (needs /usr/share/omarchy and omarchy-theme-color on PATH).
set -euo pipefail
cd "$(dirname "$0")/.."
OMARCHY=${OMARCHY_PATH:-/usr/share/omarchy}
F=Tests/UThemeKitTests/Fixtures/omarchy
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
rm -rf "$F"; mkdir -p "$F/resolved" "$F/rendered" "$F/edge" "$TMP/tpl"

for t in ghostty.conf kitty.conf alacritty.toml helix.toml btop.theme vscode-theme.json obsidian.css claude.json; do
  cp "$OMARCHY/default/themed/$t.tpl" "$TMP/tpl/"
done
cp Tests/UThemeKitTests/Fixtures/forms.txt.tpl "$TMP/tpl/"

# Omarchy's renderer, pointed at our templates and a scratch output folder.
sed -e 's|^TEMPLATES_DIR=.*|TEMPLATES_DIR="$PARITY_TPL"|' \
    -e 's|^USER_TEMPLATES_DIR=.*|USER_TEMPLATES_DIR="/nonexistent"|' \
    -e 's|^NEXT_THEME_DIR=.*|NEXT_THEME_DIR="$PARITY_OUT"|' \
    "$OMARCHY/bin/omarchy-theme-set-templates" > "$TMP/render.sh"

for dir in Sources/UThemeKit/Resources/themes/*/; do
  n=$(basename "$dir")
  omarchy-theme-color --file "$dir/colors.toml" --all > "$F/resolved/$n.tsv"
  out="$TMP/out/$n"; mkdir -p "$out"; cp "$dir/colors.toml" "$out/"
  PARITY_TPL="$TMP/tpl" PARITY_OUT="$out" bash "$TMP/render.sh" 2>/dev/null
  mkdir -p "$F/rendered/$n"
  for f in "$out"/*; do [[ $(basename "$f") == colors.toml ]] || cp "$f" "$F/rendered/$n/"; done
done

printf 'background = "#101010"\ncolor1 = "#ff0000"\ncolor2="#00ff00"\n# comment\nbad key = "#123456"\nfoo = "#12$456"\naccent = #abcdef\n[section]\nbg = "#202020"\n' > "$F/edge/legacy.toml"
printf 'bg = "#f0f0f0"\nfg = "#101010"\nred = "#cc0000"\n' > "$F/edge/short-light.toml"
printf 'color0 = "#000000"\ncolor7 = "#cccccc"\ncolor4 = "#0000ff"\ncolor8 = "#555555"\ncolor15 = "#ffffff"\npurple = "#aa00aa"\n' > "$F/edge/ansi-only.toml"
for e in "$F"/edge/*.toml; do omarchy-theme-color --file "$e" --all > "${e%.toml}.tsv" 2>/dev/null; done
echo "fixtures written to $F"
