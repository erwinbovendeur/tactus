#!/bin/bash
# Builds Tactus.app. Requires macOS 13+ and the Command Line Tools (xcode-select --install).
#   ./build.sh            builds to build/Tactus.app
#   ./build.sh dmg        builds for Apple silicon and Intel, to build/Tactus.dmg
#   ./build.sh install    also puts the app in Applications and in the Dock, and launches it
# With your own certificate: SIGN_ID="Developer ID Application: ..." ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
ARCHS=""
if [ "${1:-}" = dmg ]; then ARCHS="--arch arm64 --arch x86_64"; fi
# $ARCHS is unquoted on purpose: it holds separate arguments.
swift build -c release --product Tactus $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)/Tactus"
APP=build/Tactus.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Tactus"
cp Resources/index.html Resources/Tactus.icns "$APP/Contents/Resources/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -n "${VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
fi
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

if [ "${1:-}" = dmg ]; then
  STAGE="$(mktemp -d)"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  cp LICENSE "$STAGE/LICENSE.txt"
  hdiutil create -volname Tactus -srcfolder "$STAGE" -format UDZO -ov build/Tactus.dmg
  rm -rf "$STAGE"
  if [ -n "${SIGN_ID:-}" ]; then codesign --force --timestamp --sign "$SIGN_ID" build/Tactus.dmg; fi
  echo "Done: build/Tactus.dmg"
fi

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
