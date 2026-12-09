#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

build=true
for arg in "$@"; do
  case "$arg" in
    --no-build)
      build=false
      ;;
    *)
      echo "usage: script/make-dmg.sh [--no-build]" >&2
      exit 1
      ;;
  esac
done

version="$(awk '/MARKETING_VERSION:/ { print $2 }' app/project.yml)"
if [ -z "$version" ]; then
  echo "no MARKETING_VERSION in app/project.yml" >&2
  exit 1
fi

app="$root/.build/xcode/Build/Products/Release/Glance.app"
if $build; then
  export RUSTFLAGS="--remap-path-prefix=$HOME=~ --remap-path-prefix=$(cd "$HOME" && pwd -P)=~"
  app="$(bash "$root/script/build-app.sh" | tee /dev/stderr | tail -n 1)"
fi
if [ ! -d "$app" ]; then
  echo "no app at $app" >&2
  exit 1
fi

mkdir -p "$root/.build" "$root/dist"
staging="$(mktemp -d "$root/.build/dmg.XXXXXX")"
trap 'rm -rf "${staging:?}"' EXIT

ditto "$app" "$staging/Glance.app"
codesign --force -s - "$staging/Glance.app"
codesign --verify --deep --strict "$staging/Glance.app"
ln -s /Applications "$staging/Applications"

dmg="$root/dist/Glance-$version.dmg"
rm -f "${dmg:?}"
hdiutil create \
  -volname "Glance" \
  -srcfolder "$staging" \
  -fs HFS+ \
  -format UDZO \
  -ov \
  "$dmg" > /dev/null

hdiutil verify "$dmg" > /dev/null

echo "$dmg"
shasum -a 256 "$dmg"
