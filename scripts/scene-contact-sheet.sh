#!/usr/bin/env bash
# Renders the large live preview for every bundled theme into PNG grids (macOS), so one
# look catches a theme that breaks a scene. Reads only the bundled themes; never starts
# the app or touches settings.
#   ./scripts/scene-contact-sheet.sh [out-dir]          desktop, terminal and editor sheets
#   PAGES=desktop ./scripts/scene-contact-sheet.sh       one page
#   THEMES=nord,white SCALE=1 ./scripts/scene-contact-sheet.sh   a closer look
#   CONTROLS=1 ...                                       with the pill and page dots
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:-build/contact-sheet}
mkdir -p "$OUT"
swift build --product UThemeApp >/dev/null
BIN=$(swift build --show-bin-path)
# A scratch home, in case anything ever reads one.
export UTHEME_HOME=$(mktemp -d)
trap 'rm -rf "$UTHEME_HOME"' EXIT
for page in ${PAGES:-desktop terminal editor}; do
  args=(--scene-contact-sheet "$OUT/$page.png" --page "$page" --scale "${SCALE:-0.5}")
  [[ -n "${THEMES:-}" ]] && args+=(--themes "$THEMES")
  [[ -n "${CONTROLS:-}" ]] && args+=(--controls)
  "$BIN/UThemeApp" "${args[@]}"
done
