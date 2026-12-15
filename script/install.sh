#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
install_dir="${GLANCE_INSTALL_DIR:-/Applications}"
target="$install_dir/Glance.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

open_app=false
for arg in "$@"; do
  case "$arg" in
    --open)
      open_app=true
      ;;
    *)
      echo "usage: script/install.sh [--open]" >&2
      exit 1
      ;;
  esac
done

app="$(bash "$root/script/build-app.sh" | tee /dev/stderr | tail -n 1)"
if [ ! -d "$app" ]; then
  echo "build did not produce $app" >&2
  exit 1
fi

running() {
  [[ "$(lsappinfo list)" == *"bundle path=\"$target\""* ]]
}

if running; then
  echo "quitting Glance"
  osascript -e "quit app \"$target\"" >/dev/null 2>&1 || true
  for _ in $(seq 1 100); do
    running || break
    sleep 0.1
  done
  if running; then
    echo "Glance is still running, quit it and try again" >&2
    exit 1
  fi
fi

staging="$(mktemp -d "$install_dir/.glance-install.XXXXXX")"
backup_dir="$(mktemp -d "$install_dir/.glance-backup.XXXXXX")"
backup="$backup_dir/Glance.app"
trap 'rm -rf "${staging:?}"; rmdir "${backup_dir:?}" 2>/dev/null || true' EXIT
ditto "$app" "$staging/Glance.app"
if [ -d "$target" ]; then
  mv "$target" "$backup"
fi
if ! mv "$staging/Glance.app" "$target"; then
  if [ -d "$backup" ]; then
    mv "$backup" "$target"
  fi
  echo "could not install $target" >&2
  exit 1
fi
rm -rf "${backup:?}"
"$lsregister" -f "$target"
echo "installed $target"

if $open_app; then
  open "$target"
fi
