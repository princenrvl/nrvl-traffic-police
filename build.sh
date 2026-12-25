#!/bin/bash
# Builds .build/app/Traffic Police.app (Apple silicon + Intel, ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")"
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
# In a hidden folder, so macOS does not list this copy next to the installed app.
APP=".build/app/Traffic Police.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release "${ARCHS[@]}" --show-bin-path)/TrafficPolice" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
