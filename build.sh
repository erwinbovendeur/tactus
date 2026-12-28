#!/bin/bash
# Builds Tactus.app. Requires macOS 13+ and the Command Line Tools (xcode-select --install).
#   ./build.sh            builds to build/Tactus.app
#   ./build.sh install    also puts the app in Applications and in the Dock, and launches it
# With your own certificate: SIGN_ID="Developer ID Application: ..." ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product Tactus
BIN="$(swift build -c release --show-bin-path)/Tactus"
APP=build/Tactus.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Tactus"
cp Resources/index.html Resources/Tactus.icns "$APP/Contents/Resources/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# The website embeds the same panel.
cp Resources/index.html site/panel.html
# File attributes from iCloud or a download make codesign fail.
xattr -cr "$APP"
if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --options runtime --timestamp --entitlements Resources/Tactus.entitlements --sign "$SIGN_ID" "$APP"
else
  codesign --force --sign - "$APP"
fi
echo "Done: $APP"

if [ "${1:-}" = install ]; then
  DEST=/Applications/Tactus.app
  osascript -e 'if application "Tactus" is running then tell application "Tactus" to quit' >/dev/null 2>&1 || true
  sleep 1
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  if ! defaults read com.apple.dock persistent-apps 2>/dev/null | grep -q 'Tactus.app'; then
    defaults write com.apple.dock persistent-apps -array-add "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>$DEST</string><key>_CFURLStringType</key><integer>0</integer></dict></dict></dict>"
    killall Dock
  fi
  open "$DEST"
  echo "Installed in $DEST and added to the Dock."
fi
