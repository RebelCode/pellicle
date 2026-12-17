#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIGURATION="${CONFIGURATION:-Release}"

xcodegen generate --quiet
xcodebuild \
  -project Pellicle.xcodeproj \
  -scheme Pellicle \
  -configuration "$CONFIGURATION" \
  -derivedDataPath build/DerivedData \
  -destination 'platform=macOS,arch=arm64' \
  -quiet \
  build

rm -rf build/Pellicle.app
ditto "build/DerivedData/Build/Products/$CONFIGURATION/Pellicle.app" build/Pellicle.app
echo "Built build/Pellicle.app ($CONFIGURATION)"
