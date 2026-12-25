#!/bin/sh
# Builds build/MacSign.app, signed ad hoc for use on this Mac.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product MacSign
app=build/MacSign.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/MacSign" "$app/Contents/MacOS/"
cp scripts/Info.plist "$app/Contents/"
cp scripts/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "Built $app"
