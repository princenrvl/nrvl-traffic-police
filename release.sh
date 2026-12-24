#!/bin/bash
# Publishes the version in Resources/Info.plist: tests, builds the DMG, pushes, and creates the GitHub release.
# Installed copies notify their users once the release is live.
# First: raise CFBundleShortVersionString, add a "## <version>" section to CHANGELOG.md, and commit.
#   ./release.sh --dry-run   does everything except push and publish
set -euo pipefail
cd "$(dirname "$0")"
REPO=princenrvl/nrvl-traffic-police
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
TAG="v$VERSION"
NOTES=$(awk -v h="## $VERSION" '$0 == h {on = 1; next} /^## / {on = 0} on' CHANGELOG.md)
fail() { echo "Not released: $1" >&2; exit 1; }

[[ -n "${NOTES//[[:space:]]/}" ]] || fail "CHANGELOG.md has no \"## $VERSION\" section."
[[ -z "$(git status --porcelain)" ]] || fail "commit your changes first."
[[ "$(git branch --show-current)" == main ]] || fail "switch to main first."
[[ -z "$(git tag -l "$TAG")" ]] || fail "$TAG already exists. Raise the version in Resources/Info.plist."

swift test
./build.sh
./make-dmg.sh
DMG="dist/Traffic-Police-$VERSION.dmg"
# The app shows everything above "**Install" as what's new.
BODY="$NOTES

**Install** (macOS 14 or later): download \`Traffic-Police-$VERSION.dmg\`, open it and drag Traffic Police onto Applications. The app isn't notarized: open it once, then choose **System Settings › Privacy & Security › Open Anyway**. Version 0.2.0 and later can update themselves."

if [[ "${1:-}" == --dry-run ]]; then echo "Dry run, nothing published. Notes:"; echo "$BODY"; exit 0; fi
git push origin main
gh release create "$TAG" "$DMG" --repo "$REPO" --target "$(git rev-parse HEAD)" --title "Traffic Police $VERSION" --notes "$BODY"
git fetch --quiet --tags origin
