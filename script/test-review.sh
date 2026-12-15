#!/usr/bin/env bash
set -euo pipefail

unset GH_CONFIG_DIR GLAB_CONFIG_DIR GH_TOKEN GH_ENTERPRISE_TOKEN GH_HOST GITLAB_TOKEN GITLAB_HOST GITLAB_API_URL GITLAB_PERSONAL_ACCESS_TOKEN

root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/.build/xcode/Build/Products/Release/Glance.app"
areas_dir="$root/script/test-review"
source "$root/script/proc.sh"

build=1
shots=""
only=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-build) build=0 ;;
    --shots) shots="$2"; shift ;;
    --only) only="$2"; shift ;;
    *) echo "usage: script/test-review.sh [--no-build] [--only <area>] [--shots <dir>]" >&2; exit 2 ;;
  esac
  shift
done

if [ -n "$only" ] && [ ! -f "$areas_dir/$only.sh" ]; then
  echo "no area $only in script/test-review" >&2
  exit 2
fi

if [ "$build" = 1 ]; then
  bash "$root/script/build-app.sh" > /dev/null
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/test-review.XXXXXX")"
tmp="$(cd "$tmp" && pwd -P)"
support="$tmp/support"
log="$support/glance.log"
mkdir -p "$support"
[ -n "$shots" ] || shots="$tmp/shots"
mkdir -p "$shots"

cleanup() {
  kill "${front_pid:-}" 2>/dev/null && wait "$front_pid" 2>/dev/null || true
  chmod -R u+w "$tmp" 2>/dev/null || true
  stop_all_apps "$tmp"
  stop_fakes "$tmp"
  rm -rf "${tmp:?}"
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

run() {
  local dir="$1"
  shift
  local tools="$tmp/no-tools" arg prev="" has=0
  for arg in "$@"; do
    [ "$prev" = --tools-path ] && tools="$arg"
    [ "$arg" = --tools-only ] && has=1
    prev="$arg"
  done
  mkdir -p "$tools"
  [ -e "$tools/git" ] || ln -s "$(command -v git)" "$tools/git"
  local extra=(--tools-only)
  [ "$has" = 1 ] && extra=()
  case " $* " in *" --tools-path "*) ;; *) extra+=(--tools-path "$tools") ;; esac
  launch --repo "$dir" --tab review ${extra[@]+"${extra[@]}"} "$@"
}

stop() {
  if [ "${launched:-0}" = 1 ]; then
    wait_app_pid "$support" || fail=1
  fi
  launched=0
  stop_app "$support"
  stop_fakes "$tmp"
  sleep 0.5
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

git_in() {
  git -C "$1" -c user.name=test -c user.email=test@example.com "${@:2}"
}

for area in "$areas_dir"/*.sh; do
  source "$area"
done

for area in "$areas_dir"/*.sh; do
  name="$(basename "$area" .sh)"
  if [ -z "$only" ] || [ "$only" = "$name" ]; then
    echo "== $name =="
    "area_$name"
  fi
done

echo "front after: $(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
ok=1
grep -q -- "--support-dir $tmp" "$front_log" 2>/dev/null && ok=0
check "a test instance never became the frontmost app" "$ok"

[ "$fail" = 0 ] && echo "test-review: all passed" || echo "test-review: failures"
exit "$fail"
