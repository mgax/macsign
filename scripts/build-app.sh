#!/bin/sh
# Builds build/MacSign.app, signed ad hoc. Arguments are passed to swift build,
# and VERSION, if set, replaces the version in Info.plist.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product MacSign "$@"
app=build/MacSign.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path "$@")/MacSign" "$app/Contents/MacOS/"
cp scripts/Info.plist "$app/Contents/"
if [ -n "${VERSION:-}" ]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$VERSION" "$app/Contents/Info.plist"
fi
cp scripts/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "Built $app"
