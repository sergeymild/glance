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

product="$root/.build/xcode/Build/Products/Release/Glance.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$product" 2>/dev/null || true
touch "$root/.build/.metadata_never_index"
echo "$product"
