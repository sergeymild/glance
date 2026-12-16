#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
target="aarch64-apple-darwin"
app="$root/.build/xcode/Build/Products/Release/Glance.app"
changes_min=3900
source "$root/script/proc.sh"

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
  stop_all_apps "$tmp"
  rm -rf "${tmp:?}"
  [ -z "${cold:-}" ] || rm -rf "${cold:?}"
}
trap cleanup EXIT
fail=0
stop() {
  if [ "${launched:-0}" = 1 ]; then
    wait_app_pid "$support" || fail=1
  fi
  launched=0
  stop_app "$support"
}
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
appended() {
  cat "$log" 2>/dev/null || true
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
  local key="$1" want="$2" limit="$3" kind="${4:-}"
  local pattern="glance: $key=[0-9.]+${kind:+ key=$kind}"
  local deadline=$((SECONDS + limit))
  while [ "$SECONDS" -lt "$deadline" ]; do
    [ "$(appended | grep -cE "$pattern")" -ge "$want" ] && break
    sleep 0.3
  done
  appended | grep -E "$pattern" | sed -E "s/.*glance: $key=([0-9.]+).*/\1/" | sort -n | awk '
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

launch --repo "$work" --tab changes
wait_for first-changes-ms 60 > /dev/null || true
sleep 1
stop
sleep 1

launch --repo "$work" --tab changes

changes_open="$(wait_for changes-open-ms 60)" || changes_open=""
first_changes="$(wait_for first-changes-ms 5)" || first_changes=""
first_diff="$(wait_for first-diff-ms 5)" || first_diff=""

sleep 1.5
echo "touched" >> "$work/d0/f0.txt"
refresh="$(wait_for changes-refresh-ms 15)" || refresh=""

stop
sleep 1

launch --repo "$work" --tab history \
  --commit "$big" --file bulk/b7.txt
first_commits="$(wait_for first-commits-ms 30)" || first_commits=""
commit_open="$(wait_for commit-open-ms 15)" || commit_open=""
diff_open="$(wait_for diff-open-ms 15)" || diff_open=""

stop
sleep 1

launch --repo "$work" --tab review \
  --review-branch main --review-base "$big"
review_open="$(wait_for review-open-ms 30)" || review_open=""

stop
sleep 1

editrepo="$fixtures/edit"
launch --repo "$editrepo" --tab changes \
  --file huge.ts --type-gap-ms 20 --edit-line 10000 --type "$(printf 'x%.0s' $(seq 1 "$keys"))" --quit-after
edit_start="$(wait_for edit-start-ms 30)" || edit_start=""
edit_key="$(p95 edit-keystroke-ms "$keys" 15)"
edit_highlight="$(p95 edit-highlight-ms "$keys" 5)"
edit_objects="$(wait_for edit-objects 10)" || edit_objects=""

stop
sleep 1

launch --repo "$editrepo" --tab changes \
  --file huge.ts --type-gap-ms 152 --edit-line 10000 --type "$(printf 'x%.0s' $(seq 1 "$bar_keys"))" --quit-after
edit_bar_key="$(p95 edit-keystroke-ms "$bar_keys" 30)"
bars="$(appended | grep -c "glance: change-bars")"
bars_ms="$(appended | grep "glance: change-bars" | sed -E 's/.*ms=([0-9.]+).*/\1/' | sort -n | tail -1)"

stop
sleep 1

launch --repo "$editrepo" --tab changes \
  --file huge.ts --edit-line 10000 --type x --save --quit-after
edit_save="$(wait_for edit-save-ms 30)" || edit_save=""

stop
sleep 1

md_keys=200
md_enters=15
md_file="$editrepo/huge.md"
md_reset() {
  git -C "$editrepo" checkout -q -- huge.md
}

md_reset
launch --edit "$md_file:24978" --type-gap-ms 20 --type "$(printf 'x%.0s' $(seq 1 "$md_keys"))" --report-memory --quit-after
md_key="$(p95 edit-keystroke-ms "$md_keys" 30 char)"
md_styles="$(p95 edit-highlight-ms "$md_keys" 10 char)"
md_memory="$(wait_for memory-footprint-mb 20)" || md_memory=""

stop
sleep 1

md_reset
launch --edit "$md_file:24983" --type-gap-ms 20 --type "\\e$(printf '\\nab%.0s' $(seq 1 "$md_enters"))" --report-memory --quit-after
md_enter="$(p95 edit-highlight-ms "$md_enters" 30 enter)"

stop
sleep 1

md_reset
launch --edit "$md_file:24978" --type-gap-ms 2 --burst "$(printf 'x%.0s' $(seq 1 "$md_keys"))" --quit-after
md_burst="$(p95 edit-keystroke-ms "$md_keys" 30 burst)"
md_apply="$(p95 md-restyle-apply-ms 1 30)"
md_dropped="$(appended | grep -c "glance: md-restyle-dropped")"

stop
sleep 1
md_reset

median() {
  sort -n | awk '
    { v[NR] = $1 }
    END {
      if (NR == 0) exit
      print (NR % 2) ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2
    }'
}

cold="$(mktemp -d "${TMPDIR:-/tmp}/glance-perf.XXXXXX")"
cold="$(cd "$cold" && pwd -P)"
mkdir -p "$cold/outside"
cp "$editrepo/huge.ts" "$cold/outside/huge.ts"
cp -R "$editrepo" "$cold/repo"
if git -C "$cold/outside" rev-parse --git-dir > /dev/null 2>&1; then
  echo "cold outside folder $cold/outside is inside a repo" >&2
  exit 1
fi
git -C "$cold/repo" rev-parse --git-dir > /dev/null 2>&1 || { echo "cold repo is not a repo" >&2; exit 1; }

cold_runs() {
  local file="$1" out="$2" i t0 line frame epoch deadline
  : > "$out.frame"; : > "$out.wall"; : > "$out.highlight"; : > "$out.bars"
  for i in 1 2 3 4 5 6; do
    t0="$(perl -MTime::HiRes=time -e 'printf "%.1f", time*1000')"
    launch --edit "$file" --wait-ms 1500 --quit-after
    wait_app_pid "$support" || fail=1
    deadline=$((SECONDS + 15))
    while [ "$SECONDS" -lt "$deadline" ]; do
      owned "$(cat "$support/glance.pid" 2>/dev/null || true)" "--support-dir $support" || break
      sleep 0.2
    done
    stop
    sleep 0.5
    [ "$i" = 1 ] && continue
    line="$(appended | grep -E "glance: quick-first-frame-ms=" | head -1)"
    frame="$(echo "$line" | sed -nE 's/.*quick-first-frame-ms=([0-9.]+).*/\1/p')"
    epoch="$(echo "$line" | sed -nE 's/.*epoch-ms=([0-9.]+).*/\1/p')"
    [ -n "$frame" ] && echo "$frame" >> "$out.frame"
    [ -n "$epoch" ] && awk -v e="$epoch" -v t="$t0" 'BEGIN { printf "%.1f\n", e - t }' >> "$out.wall"
    appended | grep -E "glance: quick-highlight-ms=" | head -1 | sed -nE 's/.*quick-highlight-ms=([0-9.]+).*/\1/p' >> "$out.highlight" || true
    appended | grep -E "glance: quick-bars-ms=" | head -1 | sed -nE 's/.*quick-bars-ms=([0-9.]+).*/\1/p' >> "$out.bars" || true
  done
}

cold_runs "$cold/outside/huge.ts" "$cold/o"
cold_runs "$cold/repo/huge.ts" "$cold/r"
quick_open="$(median < "$cold/o.frame")"
quick_wall="$(median < "$cold/o.wall")"
quick_highlight="$(median < "$cold/o.highlight")"
quick_open_repo="$(median < "$cold/r.frame")"
quick_bars="$(median < "$cold/r.bars")"

printf '\n%-22s %10s %10s  %s\n' "app metric" "ms" "budget ms" "result"
check() {
  local name="$1" value="$2" budget="$3" unit="${4:-ms}"
  if [ -z "$value" ]; then
    printf '%-22s %10s %10s  %s\n' "$name" "-" "$budget" "MISSING"
    fail=1
  elif awk -v v="$value" -v b="$budget" 'BEGIN { exit !(v > b) }'; then
    printf '%-22s %10s %10s  %s\n' "$name" "$value" "$budget" "OVER"
    echo "$name: $value $unit > budget $budget $unit" >&2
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
check review-open-ms "$review_open" 200
check edit-start-ms "$edit_start" 50
check edit-keystroke-p95-ms "$edit_key" 8
check edit-highlight-p95-ms "$edit_highlight" 30
check edit-key-bars-p95-ms "$edit_bar_key" 12
check edit-save-ms "$edit_save" 150
check quick-open-ms "$quick_open" 170
check quick-open-wall-ms "$quick_wall" 200
check quick-open-repo-ms "$quick_open_repo" 170
check quick-highlight-ms "$quick_highlight" 150
check quick-bars-ms "$quick_bars" 200
check md-keystroke-p95-ms "$md_key" 8
check md-key-styles-p95-ms "$md_styles" 30
check md-enter-styles-p95-ms "$md_enter" 30
check md-memory-mb "$md_memory" 350 MB
check md-burst-keystroke-p95-ms "$md_burst" 8
check md-burst-apply-p95-ms "$md_apply" 30
echo "md burst: dropped restyles=${md_dropped:-0}"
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
