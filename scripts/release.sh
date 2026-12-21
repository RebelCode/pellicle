#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -z "${NOTARY_PROFILE:-}" ] && ! command -v asc >/dev/null; then
  echo "Set NOTARY_PROFILE to a notarytool keychain profile, or sign in to asc" >&2
  exit 1
fi
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
NOTES=${1:-}

CONFIGURATION=Release scripts/build.sh

APP=build/Pellicle.app
VERSION=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleShortVersionString)
DMG="build/Pellicle-$VERSION.dmg"

# Xcode signs Sparkle.framework as it copies it but leaves the helpers inside on Sparkle's ad-hoc signature, which
# notarisation rejects. Sign them inside out (no --deep: the Downloader service keeps its own entitlements), then the app.
sign() { codesign --force --sign "$IDENTITY" --options runtime --timestamp "$@"; }
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign --preserve-metadata=entitlements "$APP"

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
codesign --sign "$IDENTITY" --timestamp "$DMG"

if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
else
  asc notarization submit --file "$DMG" --wait
fi
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -v "$DMG"
echo "Built $DMG"

scripts/appcast.sh "$DMG" ${NOTES:+"$NOTES"}
echo "Attach $DMG and build/appcast.xml to the v$VERSION release"
