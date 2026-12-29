#!/bin/sh
# Builds build/QuickNote.app. Needs only the Xcode Command Line Tools.
set -eu
cd "$(dirname "$0")"
app=build/QuickNote.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# The icon is cached and only redrawn when its script changes.
icon=
if [ ! -f build/AppIcon.icns ] || [ Tools/make-icon.swift -nt build/AppIcon.icns ]; then
    (xcrun swift Tools/make-icon.swift build/AppIcon.iconset &&
        iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns) &
    icon=$!
fi
xcrun swiftc -swift-version 5 -O -whole-module-optimization -target "$(uname -m)-apple-macosx26.0" \
    Sources/*.swift -o "$app/Contents/MacOS/QuickNote"
if [ -n "$icon" ]; then wait "$icon"; fi
cp build/AppIcon.icns "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
strip -x "$app/Contents/MacOS/QuickNote"
codesign --force --sign - "$app"
echo "Built $app"
