#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

: "${NOTARY_PROFILE:?set NOTARY_PROFILE to a notarytool keychain profile}"

CONFIGURATION=Release scripts/build.sh

APP=build/Pellicle.app
VERSION=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleShortVersionString)
DMG="build/Pellicle-$VERSION.dmg"

codesign --verify --deep --strict "$APP"
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow; then
  echo "Release build carries get-task-allow; refusing to ship it" >&2
  exit 1
fi

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Pellicle.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname Pellicle -srcfolder "$STAGE" -format UDZO "$DMG"
codesign --sign "Developer ID Application" --timestamp "$DMG"

xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -v "$DMG"
echo "Built $DMG"
