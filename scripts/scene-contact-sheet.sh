#!/usr/bin/env bash
# Renders the large live preview for every bundled theme into PNG grids (macOS), so one
# look catches a theme that breaks a scene. Reads only the bundled themes; never starts
# the app or touches settings.
#   ./scripts/scene-contact-sheet.sh [out-dir]          desktop, terminal and editor sheets
#   PAGES=desktop ./scripts/scene-contact-sheet.sh       one page
#   THEMES=nord,white SCALE=1 ./scripts/scene-contact-sheet.sh   a closer look
#   CONTROLS=1 ...                                       with the pill and page dots
#   SCREENS="1920x1080 3440x1440" ...                    laid out for those screens (points),
#                                                        at their real size; SCREENS=all for
#                                                        the usual set; THEMES defaults to four
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:-build/contact-sheet}
mkdir -p "$OUT"
swift build --product UThemeApp >/dev/null
BIN=$(swift build --show-bin-path)
# A scratch home, in case anything ever reads one.
export UTHEME_HOME=$(mktemp -d)
trap 'rm -rf "$UTHEME_HOME"' EXIT
SCREENS=${SCREENS:-}
if [[ "$SCREENS" == all ]]; then
  # MacBook 16:10, MacBook Pro 14", 16:9 FHD and QHD, 21:9, 16:9 small, 4:3, 32:9, 3:2,
  # portrait, and the 2000×1140 capture from the first bug report.
  SCREENS="1440x900 1512x982 1920x1080 2560x1440 3440x1440 1366x768 1024x768 5120x1440 1500x1000 1080x1920 2000x1140"
fi
for page in ${PAGES:-desktop terminal editor}; do
  if [[ -z "$SCREENS" ]]; then
    args=(--scene-contact-sheet "$OUT/$page.png" --page "$page" --scale "${SCALE:-0.5}")
    [[ -n "${THEMES:-}" ]] && args+=(--themes "$THEMES")
    [[ -n "${CONTROLS:-}" ]] && args+=(--controls)
    "$BIN/UThemeApp" "${args[@]}"
  else
    for screen in $SCREENS; do
      args=(--scene-contact-sheet "$OUT/$page-$screen.png" --page "$page" --screen "$screen"
            --themes "${THEMES:-lupine,nord,catppuccin-latte,white}" --columns "${COLUMNS_:-2}")
      [[ -n "${SCALE:-}" ]] && args+=(--scale "$SCALE")
      [[ -n "${CONTROLS:-}" ]] && args+=(--controls)
      "$BIN/UThemeApp" "${args[@]}"
    done
  fi
done
