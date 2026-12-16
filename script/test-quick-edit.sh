#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/script/proc.sh"
app="$root/.build/xcode/Build/Products/Release/Glance.app"
areas="$root/script/test-quick-edit"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

build=1
shots=""
only=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-build) build=0 ;;
    --shots) shots="$2"; shift ;;
    --only) only="$2"; shift ;;
    *) echo "usage: script/test-quick-edit.sh [--no-build] [--shots <dir>] [--only <area>]" >&2; exit 2 ;;
  esac
  shift
done

if [ -n "$only" ] && [ ! -f "$areas/$only.sh" ]; then
  echo "no area $only in $areas" >&2
  exit 2
fi

if [ "$build" = 1 ]; then
  bash "$root/script/build-app.sh" > /dev/null
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/test-quick-edit.XXXXXX")"
tmp="$(cd "$tmp" && pwd -P)"
support="$tmp/support"
log="$support/glance.log"
mkdir -p "$support"
[ -n "$shots" ] || shots="$tmp/shots"
mkdir -p "$shots"

copies=()
copy_ids=()
registered() {
  local pattern="${1//./\\.}([^.A-Za-z0-9]|$)"
  "$lsregister" -dump 2>/dev/null | grep -cE "$pattern" || true
}

cleanup() {
  local status=$?
  kill "${front_pid:-}" 2>/dev/null && wait "$front_pid" 2>/dev/null || true
  chmod -R u+w "$tmp" 2>/dev/null || true
  stop_all_apps "$tmp"
  for copy in ${copies[@]+"${copies[@]}"}; do
    "$lsregister" -u "$copy" 2>/dev/null || true
  done
  rm -rf "${tmp:?}"
  for id in ${copy_ids[@]+"${copy_ids[@]}"}; do
    if [ "$(registered "$id")" = 0 ]; then
      echo "ok   cleanup: $id is not registered"
    else
      echo "FAIL cleanup: $id is still registered"
      status=1
    fi
  done
  exit "$status"
}
trap cleanup EXIT
front_log="$tmp/front.log"
watch_front() {
  while :; do
    local pid
    pid="$(lsappinfo info -only pid "$(lsappinfo front)" 2>/dev/null | sed -nE 's/.*pid = ([0-9]+).*/\1/p')"
    [ -n "$pid" ] && ps -o command= -p "$pid" >> "$front_log" 2>/dev/null
    sleep 0.25
  done
}
echo "front before: $(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
watch_front &
front_pid=$!

fail=0
check() {
  local name="$1" ok="$2"
  if [ "$ok" = 1 ]; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    fail=1
  fi
}

expect_log() {
  local pattern="$1" deadline=$((SECONDS + ${2:-20}))
  while [ "$SECONDS" -lt "$deadline" ]; do
    grep -qE "glance: $pattern" "$log" 2>/dev/null && return 0
    sleep 0.3
  done
  return 1
}

expect_ax() {
  local file="$1" pattern="$2"
  grep -qE "$pattern" "$file" 2>/dev/null
}

line_of() {
  grep -nE "glance: $1" "$log" | head -1 | cut -d: -f1
}

before() {
  local first second
  first="$(line_of "$1")"
  second="$(line_of "$2")"
  [ -n "$first" ] && [ -n "$second" ] && [ "$first" -lt "$second" ]
}

make_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  git -C "$dir" config user.name test
  git -C "$dir" config user.email test@example.com
  seq 1 20 | sed 's/^/line /' > "$dir/a.txt"
  printf 'other\n' > "$dir/b.txt"
  cat > "$dir/s.ts" <<'TS'
export function handler(input: string): number {
  const value = { key: 1, other: "text" }
  // comment here
  return input.length + value.key
}
TS
  git -C "$dir" add -A
  git -C "$dir" commit -q -m init
  echo "changed" >> "$dir/a.txt"
  sed -i '' 's/^line 5$/line five/' "$dir/a.txt"
  printf 'const added = 2\n' >> "$dir/s.ts"
}

run() {
  local dir="$1"
  shift
  launch --repo "$dir" "$@"
}

run_edit() {
  local args=()
  while [ "$#" -gt 0 ] && [ "${1#--}" = "$1" ]; do
    args+=(--edit "$1")
    shift
  done
  launch ${args[@]+"${args[@]}"} "$@"
}

arm() {
  rm -f "$support/glance.pid"
  launched=1
}

stop() {
  if [ "${launched:-0}" = 1 ]; then
    wait_app_pid "$support" || fail=1
  fi
  launched=0
  stop_app "$support"
  sleep 0.5
}

alive() {
  owned "$(cat "$support/glance.pid" 2>/dev/null || true)" "--support-dir $support"
}

gone_within() {
  for _ in $(seq 1 "$1"); do
    alive || return 0
    sleep 0.2
  done
  return 1
}

copy_id_for() {
  echo "org.golishnikov.glance.test.$(printf '%s' "$1" | shasum -a 256 | cut -c1-8)"
}

test_copy() {
  local id dest="$tmp/GlanceTest.app"
  id="$(copy_id_for "$root")"
  if [ "${1:-}" = fixed ]; then
    id="org.golishnikov.glance.test"
    dest="$tmp/GlanceTestFixed.app"
  fi
  copy="$dest"
  copy_id="$id"
  [ -d "$dest" ] && return 0
  ditto "$app" "$dest"
  local plist="$dest/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $id" "$plist"
  /usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Delete :CFBundleDocumentTypes" "$plist" 2>/dev/null || true
  codesign --force --sign - "$dest" 2>/dev/null
  copies+=("$dest")
  copy_ids+=("$id")
  local warm="$tmp/copy-warm"
  mkdir -p "$warm"
  : > "$warm/warm.txt"
  open -g -n "$dest" --args --support-dir "$warm" --edit "$warm/warm.txt"
  local deadline=$((SECONDS + 20)) started=0
  while [ "$SECONDS" -lt "$deadline" ]; do
    grep -q "glance: core=" "$warm/glance.log" 2>/dev/null && { started=1; break; }
    sleep 0.2
  done
  if [ "$started" = 0 ]; then
    echo "FAIL test copy $dest did not start within 20 s" >&2
    exit 1
  fi
  wait_app_pid "$warm" || exit 1
  stop_app "$warm"
  "$lsregister" -u "$dest" 2>/dev/null || true
}

for area in "$areas"/*.sh; do
  name="$(basename "$area" .sh)"
  [ -z "$only" ] || [ "$only" = "$name" ] || continue
  echo "== $name =="
  source "$area"
  stop
done

echo "front after: $(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
ok=1
grep -q -- "--support-dir $tmp" "$front_log" 2>/dev/null && ok=0
check "a test instance never became the frontmost app" "$ok"

[ "$fail" = 0 ] && echo "test-quick-edit: all passed" || echo "test-quick-edit: failures"
exit "$fail"
