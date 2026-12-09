#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
target="aarch64-apple-darwin"
app="$root/.build/xcode/Build/Products/Release/Glance.app"
changes_min=3900

build=1
for arg in "$@"; do
  case "$arg" in
    --no-build) build=0 ;;
    *) echo "usage: script/perf.sh [--no-build]" >&2; exit 2 ;;
  esac
done

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/perf.XXXXXX")"
tmp="$(cd "$tmp" && pwd -P)"
support="$tmp/support"
fixtures="$tmp/fixtures"
log="$support/glance.log"
mkdir -p "$support" "$fixtures"

cleanup() {
  pkill -f -- "--support-dir $support" 2>/dev/null || true
  sleep 0.3
  pkill -9 -f -- "--support-dir $support" 2>/dev/null || true
  rm -rf "${tmp:?}"
}
trap cleanup EXIT

export PATH="$HOME/.cargo/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET="26.0"
export CARGO_TARGET_DIR="$root/.build/cargo"
export CARGO_HOME="$(cd "${CARGO_HOME:-$HOME/.cargo}" && pwd -P)"

echo "== core read paths =="
GLANCE_PERF_DIR="$fixtures" cargo test --release \
  --manifest-path "$root/core/Cargo.toml" --target "$target" \
  --test perf -- --ignored --nocapture

if [ "$build" = 1 ]; then
  echo "== building app =="
  bash "$root/script/build-app.sh"
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }

echo "== app =="
work="$fixtures/work"
big="$(git -C "$work" rev-list --max-count=1 --skip=2500 main)"
before="$( { wc -c < "$log"; } 2>/dev/null || echo 0)"

appended() {
  tail -c +"$((before + 1))" "$log" 2>/dev/null || true
}

metric() {
  local key="$1"
  appended | grep -E "glance: $key=" | awk -v min="$changes_min" -v key="$key" '
    {
      line = $0
      sub(".*glance: " key "=", "", line)
      split(line, parts, " ")
      value = parts[1]
      files = 0
      if (match(line, /files=[0-9]+/)) files = substr(line, RSTART + 6, RLENGTH - 6)
      if (key != "changes-open-ms" && key != "changes-refresh-ms" || files + 0 >= min) {
        print value
        exit
      }
    }'
}

wait_for() {
  local key="$1" limit="$2" value=""
  local deadline=$((SECONDS + limit))
  while [ "$SECONDS" -lt "$deadline" ]; do
    value="$(metric "$key")"
    [ -n "$value" ] && { echo "$value"; return 0; }
    sleep 0.3
  done
  return 1
}

open -g -n "$app" --args --support-dir "$support" --repo "$work" --tab changes
wait_for first-changes-ms 60 > /dev/null || true
sleep 1
pkill -f -- "--support-dir $support" 2>/dev/null || true
sleep 1

before="$( { wc -c < "$log"; } 2>/dev/null || echo 0)"
open -g -n "$app" --args --support-dir "$support" --repo "$work" --tab changes

changes_open="$(wait_for changes-open-ms 60)" || changes_open=""
first_changes="$(wait_for first-changes-ms 5)" || first_changes=""

sleep 1.5
echo "touched" >> "$work/d0/f0.txt"
refresh="$(wait_for changes-refresh-ms 15)" || refresh=""

pkill -f -- "--support-dir $support" 2>/dev/null || true
sleep 1

before="$( { wc -c < "$log"; } 2>/dev/null || echo 0)"
open -g -n "$app" --args --support-dir "$support" --repo "$work" --tab history \
  --commit "$big" --file bulk/b7.txt
first_commits="$(wait_for first-commits-ms 30)" || first_commits=""
commit_open="$(wait_for commit-open-ms 15)" || commit_open=""
diff_open="$(wait_for diff-open-ms 15)" || diff_open=""

pkill -f -- "--support-dir $support" 2>/dev/null || true

fail=0
printf '\n%-22s %10s %10s  %s\n' "app metric" "ms" "budget ms" "result"
check() {
  local name="$1" value="$2" budget="$3"
  if [ -z "$value" ]; then
    printf '%-22s %10s %10s  %s\n' "$name" "-" "$budget" "MISSING"
    fail=1
  elif [ "$value" -gt "$budget" ]; then
    printf '%-22s %10s %10s  %s\n' "$name" "$value" "$budget" "OVER"
    echo "$name: $value ms > budget $budget ms" >&2
    fail=1
  else
    printf '%-22s %10s %10s  %s\n' "$name" "$value" "$budget" "ok"
  fi
}

check changes-open-ms "$changes_open" 300
check startup-ms "$first_changes" 500
check changes-refresh-ms "$refresh" 200
check first-commits-ms "$first_commits" 700
check commit-open-ms "$commit_open" 150
check diff-open-ms "$diff_open" 100

[ "$fail" = 0 ] && echo "perf: all budgets met" || echo "perf: budget breached"
exit "$fail"
