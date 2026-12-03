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
# Ad-hoc signature, but with a designated requirement pinned to the bundle id so macOS privacy
# grants (Location Services) survive rebuilds instead of re-prompting every time.
codesign --force --sign - \
  --requirements '=designated => identifier "com.probablyfaiz.periphery"' \
  "$APP" >/dev/null
echo "$APP"
