#!/bin/bash
# Packs .build/app/Traffic Police.app into dist/Traffic-Police-<version>.dmg: open it, drag the app onto Applications.
# Run ./build.sh first.
set -euo pipefail
cd "$(dirname "$0")"
APP=".build/app/Traffic Police.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="dist/Traffic-Police-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Traffic Police.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
hdiutil create -quiet -volname "Traffic Police $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
hdiutil verify -quiet "$DMG"
echo "Built $DMG"
