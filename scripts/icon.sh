#!/bin/bash
# Renders the app icon set and the README icon from design/icon.svg. The 16 and 32 pixel images come from
# design/icon-small.svg, which drops the corner brackets so the card stays crisp at that size.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
set="$root/Pellicle/Assets.xcassets/AppIcon.appiconset"

render() {
  rsvg-convert -w "$2" -h "$2" "$root/design/$1" -o "$3"
}

render icon-small.svg 16 "$set/icon_16x16.png"
render icon-small.svg 32 "$set/icon_16x16@2x.png"
render icon-small.svg 32 "$set/icon_32x32.png"
render icon.svg 64 "$set/icon_32x32@2x.png"
for size in 128 256 512; do
  render icon.svg "$size" "$set/icon_${size}x${size}.png"
  render icon.svg $((size * 2)) "$set/icon_${size}x${size}@2x.png"
done
render icon.svg 256 "$root/docs/images/icon.png"
