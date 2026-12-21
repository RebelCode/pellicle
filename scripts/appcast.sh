#!/bin/bash
# Signs a notarised DMG for in-app updates and writes build/appcast.xml, to upload beside it on the GitHub release.
#
#   scripts/appcast.sh build/Pellicle-0.2.0.dmg [release-notes.md]
#
# The app's feed is releases/latest/download/appcast.xml, so each release carries an appcast with just its own item.
# sign_update reads the private key that generate_keys stored in the login Keychain under the account "pellicle".
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -lt 1 ]]; then
  sed -n '4p' "$0" | sed 's/^# *//'
  exit 2
fi

dmg=$1 notes=${2:-}
app=build/Pellicle.app
repo=https://github.com/RebelCode/pellicle
sign_update=${SIGN_UPDATE:-build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update}
[[ -f $dmg ]] || { echo "No DMG at $dmg" >&2; exit 1; }
[[ -x $sign_update ]] || { echo "No sign_update at $sign_update; build once so Xcode fetches Sparkle" >&2; exit 1; }

plist() { /usr/libexec/PlistBuddy -c "Print $1" "$app/Contents/Info.plist"; }
build=$(plist CFBundleVersion)
version=$(plist CFBundleShortVersionString)
minimum=$(plist LSMinimumSystemVersion)
feed=$(plist SUFeedURL)
tag="v$version"
[[ $(basename "$dmg") == "Pellicle-$version.dmg" ]] || { echo "$dmg doesn't match the built app's version $version" >&2; exit 1; }

# Sparkle compares CFBundleVersion, so a release that doesn't raise it reaches nobody.
[[ $build =~ ^[0-9]+$ ]] || { echo "CFBundleVersion $build isn't a whole number" >&2; exit 1; }
published=$(curl -fsL "$feed" 2>/dev/null | sed -n 's:.*<sparkle\:version>\([0-9]*\)</sparkle\:version>.*:\1:p' | head -1 || true)
if [[ -n $published ]] && (( build <= published )); then
  echo "Build $build isn't newer than the published $published: raise CURRENT_PROJECT_VERSION in Config/Base.xcconfig" >&2
  exit 1
fi

attributes=$("$sign_update" --account pellicle "$dmg")
[[ $attributes =~ ^sparkle:edSignature=\"[A-Za-z0-9+/=]+\"\ length=\"[0-9]+\"$ ]] || { echo "sign_update didn't return a signature" >&2; exit 1; }

description=
if [[ -n $notes ]]; then
  [[ -f $notes ]] || { echo "No release notes at $notes" >&2; exit 1; }
  description="      <description sparkle:format=\"markdown\"><![CDATA[$(cat "$notes")]]></description>
"
fi

cat > build/appcast.xml <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Pellicle</title>
    <link>$repo</link>
    <item>
      <title>Pellicle $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>$repo/releases/tag/$tag</sparkle:fullReleaseNotesLink>
${description}      <enclosure url="$repo/releases/download/$tag/$(basename "$dmg")" $attributes type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF
xmllint --noout build/appcast.xml
echo "Wrote build/appcast.xml for $version ($build)"
