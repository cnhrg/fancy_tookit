#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product MenuVitals
bin_path="$(swift build -c release --show-bin-path)"
app="$PWD/dist/MenuVitals.app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$bin_path/MenuVitals" "$app/Contents/MacOS/MenuVitals"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp -R "$bin_path/MenuVitals_MenuVitals.bundle" "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf 'Built: %s\n' "$app"
