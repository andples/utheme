#!/usr/bin/env bash
# Builds build/utheme.app (menu bar app + the `utheme` CLI inside it), ad-hoc signed.
#   ./scripts/build-app.sh            release build
#   CONFIG=debug ./scripts/build-app.sh
#   ./scripts/build-app.sh --install  also copy to /Applications (or ~/Applications)
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-release}
VERSION=$(sed -n 's/^let version = "\(.*\)"/\1/p' Sources/utheme/main.swift)

swift build -c "$CONFIG" --product UThemeApp
swift build -c "$CONFIG" --product utheme
BIN=$(swift build -c "$CONFIG" --show-bin-path)

APP=build/utheme.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/UThemeApp" "$APP/Contents/MacOS/utheme-app"
cp "$BIN/utheme" "$APP/Contents/MacOS/utheme"
cp -R "$BIN/utheme_UThemeCore.bundle" "$APP/Contents/Resources/"
# The bundled themes' licences ask for their notices in every copy.
cp NOTICE CREDITS.md licenses/Apache-2.0.txt "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.andples.utheme</string>
  <key>CFBundleName</key><string>utheme</string>
  <key>CFBundleDisplayName</key><string>utheme</string>
  <key>CFBundleExecutable</key><string>utheme-app</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>utheme switches macOS between light and dark, and recolours open Terminal windows, through System Events and Terminal.</string>
  <key>NSHumanReadableCopyright</key><string>Free and open. Optional donations.</string>
</dict>
</plist>
PLIST

# App icon (non-fatal if it fails).
if swift scripts/make-icon.swift build/AppIcon.iconset >/dev/null 2>&1 && \
   iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"; then
  rm -rf build/AppIcon.iconset
else
  echo "note: icon generation skipped"
fi

codesign --force --deep --sign - "$APP"
echo "built $APP ($VERSION)"

if [[ "${1:-}" == "--install" ]]; then
  DEST=/Applications
  [[ -w $DEST ]] || DEST="$HOME/Applications"
  mkdir -p "$DEST"
  rm -rf "$DEST/utheme.app"
  cp -R "$APP" "$DEST/"
  echo "installed $DEST/utheme.app"
fi
