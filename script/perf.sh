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
  kill "${front_pid:-}" 2>/dev/null && wait "$front_pid" 2>/dev/null || true
  pkill -f -- "--support-dir $support" 2>/dev/null || true
  sleep 0.3
  pkill -9 -f -- "--support-dir $support" 2>/dev/null || true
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

source "$root/script/cargo-env.sh"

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

keys=40
bar_keys=20

p95() {
  local key="$1" want="$2" limit="$3"
  local deadline=$((SECONDS + limit))
  while [ "$SECONDS" -lt "$deadline" ]; do
    [ "$(appended | grep -cE "glance: $key=")" -ge "$want" ] && break
    sleep 0.3
  done
  appended | grep -E "glance: $key=" | sed -E "s/.*glance: $key=([0-9.]+).*/\1/" | sort -n | awk '
    { v[NR] = $1 }
    END {
      if (NR == 0) exit
      i = int(NR * 0.95 + 0.999999)
      if (i > NR) i = NR
      print v[i]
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
first_diff="$(wait_for first-diff-ms 5)" || first_diff=""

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
sleep 1

editrepo="$fixtures/edit"
before="$( { wc -c < "$log"; } 2>/dev/null || echo 0)"
open -g -n "$app" --args --support-dir "$support" --repo "$editrepo" --tab changes \
  --file huge.ts --type-gap-ms 20 --edit-line 10000 --type "$(printf 'x%.0s' $(seq 1 "$keys"))" --quit-after
edit_start="$(wait_for edit-start-ms 30)" || edit_start=""
edit_key="$(p95 edit-keystroke-ms "$keys" 15)"
edit_highlight="$(p95 edit-highlight-ms "$keys" 5)"
edit_objects="$(wait_for edit-objects 10)" || edit_objects=""

pkill -f -- "--support-dir $support" 2>/dev/null || true
sleep 1

before="$( { wc -c < "$log"; } 2>/dev/null || echo 0)"
open -g -n "$app" --args --support-dir "$support" --repo "$editrepo" --tab changes \
  --file huge.ts --type-gap-ms 152 --edit-line 10000 --type "$(printf 'x%.0s' $(seq 1 "$bar_keys"))" --quit-after
edit_bar_key="$(p95 edit-keystroke-ms "$bar_keys" 30)"
bars="$(appended | grep -c "glance: change-bars")"
bars_ms="$(appended | grep "glance: change-bars" | sed -E 's/.*ms=([0-9.]+).*/\1/' | sort -n | tail -1)"

pkill -f -- "--support-dir $support" 2>/dev/null || true
sleep 1

before="$( { wc -c < "$log"; } 2>/dev/null || echo 0)"
open -g -n "$app" --args --support-dir "$support" --repo "$editrepo" --tab changes \
  --file huge.ts --edit-line 10000 --type x --save --quit-after
edit_save="$(wait_for edit-save-ms 30)" || edit_save=""

pkill -f -- "--support-dir $support" 2>/dev/null || true

fail=0
printf '\n%-22s %10s %10s  %s\n' "app metric" "ms" "budget ms" "result"
check() {
  local name="$1" value="$2" budget="$3"
  if [ -z "$value" ]; then
    printf '%-22s %10s %10s  %s\n' "$name" "-" "$budget" "MISSING"
    fail=1
  elif awk -v v="$value" -v b="$budget" 'BEGIN { exit !(v > b) }'; then
    printf '%-22s %10s %10s  %s\n' "$name" "$value" "$budget" "OVER"
    echo "$name: $value ms > budget $budget ms" >&2
    fail=1
  else
    printf '%-22s %10s %10s  %s\n' "$name" "$value" "$budget" "ok"
  fi
}

check changes-open-ms "$changes_open" 300
check startup-ms "$first_changes" 210
check first-diff-ms "$first_diff" 210
check changes-refresh-ms "$refresh" 200
check first-commits-ms "$first_commits" 700
check commit-open-ms "$commit_open" 150
check diff-open-ms "$diff_open" 100
check edit-start-ms "$edit_start" 50
check edit-keystroke-p95-ms "$edit_key" 8
check edit-highlight-p95-ms "$edit_highlight" 30
check edit-key-bars-p95-ms "$edit_bar_key" 12
check edit-save-ms "$edit_save" 150
echo "change-bars during typing: runs=${bars:-0} max-ms=${bars_ms:--}"
[ "${bars:-0}" -ge "$((bar_keys / 2))" ] || { echo "change-bars: ${bars:-0} runs during typing, want >= $((bar_keys / 2))" >&2; fail=1; }
[ "$edit_objects" = 0 ] || { echo "edit-objects: ${edit_objects:-missing}, want 0" >&2; fail=1; }

echo "front after: $(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
if grep -q -- "--support-dir $support" "$front_log" 2>/dev/null; then
  echo "a perf instance became the frontmost app" >&2
  fail=1
fi

[ "$fail" = 0 ] && echo "perf: all budgets met" || echo "perf: budget breached"
exit "$fail"
