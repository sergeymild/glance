#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if [ -f script/build-core.sh ]; then
  bash script/build-core.sh
fi

if [ -f app/Generated/glance_core.swift ]; then
  export GLANCE_CORE=generated
else
  export GLANCE_CORE=stub
fi
echo "core: $GLANCE_CORE"

xcodegen generate --spec app/project.yml --quiet

xcodebuild \
  -project app/Glance.xcodeproj \
  -scheme Glance \
  -configuration Release \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/xcode \
  -quiet \
  build

echo "$root/.build/xcode/Build/Products/Release/Glance.app"
