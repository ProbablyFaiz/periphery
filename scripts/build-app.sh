#!/usr/bin/env bash
# Builds Periphery.app from the SwiftPM executable. No Xcode required.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG" --product Periphery
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/Periphery.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Periphery" "$APP/Contents/MacOS/Periphery"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
echo "$APP"
