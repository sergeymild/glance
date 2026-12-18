#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/script/proc.sh"
app="$root/.build/xcode/Build/Products/Release/Glance.app"

build=1
shots=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-build) build=0 ;;
    --shots) shots="$2"; shift ;;
    *) echo "usage: script/test-diff.sh [--no-build] [--shots <dir>]" >&2; exit 2 ;;
  esac
  shift
done

if [ "$build" = 1 ]; then
  bash "$root/script/build-app.sh" > /dev/null
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/test-diff.XXXXXX")"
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
  launch --repo "$dir" --tab changes --file "${file:-a.txt}" "$@"
}

stop() {
  if [ "${launched:-0}" = 1 ]; then
    wait_app_pid "$support" || fail=1
  fi
  launched=0
  stop_app "$support"
  sleep 0.5
}

app_alive() {
  owned "$(cat "$support/glance.pid" 2>/dev/null || true)" "--support-dir $support"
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


init_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  git -C "$dir" config user.name test
  git -C "$dir" config user.email test@example.com
  git -C "$dir" config gc.auto 0
  git -C "$dir" config maintenance.auto false
}

make_repo() {
  local dir="$1"
  init_repo "$dir"
  seq 1 40 | sed 's/^/line /' > "$dir/a.txt"
  for n in 1 2 3 4 5; do
    seq 1 30 | sed "s/^/f$n line /" > "$dir/f$n.txt"
  done
  seq 1 30 | sed 's/^/row /; s/$/ lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet lorem ipsum dolor sit amet/' > "$dir/long.md"
  git -C "$dir" add -A
  git -C "$dir" commit -q -m init
  sed -i '' 's/^line 5$/line five/' "$dir/a.txt"
  sed -i '' '10,20s/$/ changed/' "$dir/long.md"
  for n in 1 2 3 4 5; do
    echo "added $n" >> "$dir/f$n.txt"
  done
}

fresh_repo() {
  rm -rf "${repo:?}"
  make_repo "$repo"
}

repo="$tmp/repo"
fresh_repo

width_of() {
  grep "glance: diff-width" "$log" | tail -1 | sed -nE "s/.*$1=([0-9]+).*/\1/p"
}

file=long.md
run "$repo" --resize-window 400 --wait-ms 500
expect_log "edit-steps-done" 30 || true
need="$(width_of need)"
column="$(width_of column)"
table="$(width_of table)"
visible="$(width_of visible)"
cells="$(width_of cells)"
ok=0
[ -n "$need" ] && [ "$column" -ge "$need" ] && [ "$column" -ge "$visible" ] && [ "$table" = "$column" ] && [ "$cells" = "$column" ] && ok=1
check "width: the diff column and its rows cover the longest line and the widened window (need=$need column=$column cells=$cells visible=$visible)" "$ok"
ok=0
[ "$need" -gt "$visible" ] && ok=1
check "width: a long line is wider than the window, so the diff scrolls horizontally" "$ok"
stop
unset file

run "$repo" --resize-window 3000 --wait-ms 500
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(width_of column)" = "$(width_of visible)" ] && [ "$(width_of table)" = "$(width_of visible)" ] && ok=1
check "width: a window wider than the content stretches the diff to the window" "$ok"
stop

copied() {
  sed -nE 's/.*glance: diff-copied=(.*)$/\1/p' "$log" | tail -1
}

run "$repo" --select-text 3:2-4:3 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'ne 3\nlin' ] && ok=1
check "select: dragging across two lines and Cmd-C copies the text without gutter or markers" "$ok"
stop

run "$repo" --select-text 4:0-6:4 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'line 4\nline 5\nline five\nline' ] && ok=1
check "select: a drag over a removed and an added row copies the text of every row it covers" "$ok"
stop

run "$repo" --double-click-text 3:1 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'line' ] && ok=1
check "select: double-click selects the word" "$ok"
stop

run "$repo" --double-click-text 3:6 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = '3' ] && ok=1
check "select: double-click on a number selects only the number" "$ok"
stop

run "$repo" --select-text 3:6-3:1 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'ine 3' ] && ok=1
check "select: dragging left on one line selects the characters it passes" "$ok"
stop

run "$repo" --select-text 4:3-3:2 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'ne 3\nlin' ] && ok=1
check "select: dragging up and left across two lines selects the text between the points" "$ok"
stop

run "$repo" --double-click-text 3:1-4:2 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'line 3\nline' ] && ok=1
check "select: double-click and drag forward extends the selection by whole words" "$ok"
stop

run "$repo" --double-click-text 4:5-3:2 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'line 3\nline 4' ] && ok=1
check "select: double-click and drag backward extends the selection by whole words" "$ok"
stop

run "$repo" --appearance dark --double-click-text 4:5-3:2 --wait-ms 300 --snapshot "$shots/diff-word-drag-dark.png" --capture
ok=0
expect_log "snapshot=" 30 && [ -s "$shots/diff-word-drag-dark.png" ] && ! grep -q "edit-step-unsupported" "$log" && ok=1
check "screenshot of a backward word drag selection in dark" "$ok"
stop

run "$repo" --triple-click-text 3:2-4:2 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'line 3\nline 4\n' ] && ok=1
check "select: triple-click and drag forward extends the selection by whole lines" "$ok"
stop

run "$repo" --triple-click-text 4:2-3:2 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'line 3\nline 4\n' ] && ok=1
check "select: triple-click and drag backward extends the selection by whole lines" "$ok"
stop

run "$repo" --triple-click-text 3:2 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(copied)" = 'line 3\n' ] && ok=1
check "select: triple-click copies the line with its line break" "$ok"
stop

seq 1 200 | sed 's/^/big /' > "$repo/big.txt"
file=big.txt
run "$repo" --select-text 3:2-150:3 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
! grep -q "edit-step-unsupported" "$log" && case "$(copied)" in 'g 3\nbig 4\n'*'\nbig 149\nbig') ok=1 ;; esac
check "select: a drag over many lines, past the visible rows, copies every row up to the end point" "$ok"
stop
unset file
rm -f "$repo/big.txt"

printf 'a\nb\n\xf0\x9f\x9a\x80 ok \xe2\x9c\x85 \xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e \xe2\x9d\xa4\xef\xb8\x8f end\n' > "$repo/wide.txt"
file=wide.txt
run "$repo" --select-text 3:6-3:15 --copy-selection --select-text 3:8-3:11 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(sed -nE 's/.*glance: diff-copied=(.*)$/\1/p' "$log" | head -1)" = '✅ 日本語 ❤️ ' ] && [ "$(copied)" = '日本語' ] && ! grep -q "edit-step-unsupported" "$log" && ok=1
check "select: a drag over emoji and CJK copies exactly the characters under the highlight" "$ok"
stop
unset file
rm -f "$repo/wide.txt"

run "$repo" --select-text 3:2-4:3 --copy-selection --select-text 6:0 --copy-selection --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(grep -c 'glance: diff-copied=' "$log")" = 1 ] && [ "$(copied)" = 'ne 3\nlin' ] && ! grep -q "edit-step-unsupported" "$log" && ok=1
check "select: a click in the diff clears the selection" "$ok"
stop

for mode in light dark; do
  file=long.md
  run "$repo" --appearance "$mode" --resize-window 500 --select-text 12:4-15:60 --wait-ms 300 --snapshot "$shots/diff-wide-selection-$mode.png" --capture
  ok=0
  expect_log "snapshot=" 30 && [ -s "$shots/diff-wide-selection-$mode.png" ] && ! grep -q "edit-step-unsupported" "$log" && ok=1
  check "screenshot of a wide diff with a selection in $mode" "$ok"
  stop
  unset file
done

sel_row() {
  sed -nE "s/.*id=$2 .*selectedRow=(-?[0-9]+).*/\1/p" "$1" | head -1
}

go="$tmp/go"
rm -f "$go"
file=f3.txt
run "$repo" --wait-file "$go" --wait-ms 2500 --capture --dump-ax "$tmp/ax-keep.txt"
wait_app_pid "$support" || fail=1
sleep 2
printf 'hi\n' > "$repo/0new.txt"
printf 'more\n' >> "$repo/f4.txt"
printf 'more\n' >> "$repo/f3.txt"
touch "$go"
ok=0
expect_log "dump-ax=" 40 && expect_ax "$tmp/ax-keep.txt" "id=diff.path .*value=f3.txt" \
  && [ "$(sel_row "$tmp/ax-keep.txt" changes.fileList)" = 4 ] && ok=1
check "Changes: the selected file stays selected when files change on disk and a file appears above it" "$ok"
stop
rm -f "$go"

fresh_repo
printf 'u\n' > "$repo/z.txt"
file=z.txt
run "$repo" --wait-file "$go" --wait-ms 2500 --capture --dump-ax "$tmp/ax-lost.txt"
wait_app_pid "$support" || fail=1
sleep 2
rm "$repo/z.txt"
expect_log "changes-lost path=z.txt" 20 || true
printf 'u\n' > "$repo/z.txt"
expect_log "changes-restored path=z.txt" 20 || true
touch "$go"
ok=0
expect_log "dump-ax=" 40 && expect_log "changes-lost path=z.txt" 1 && expect_log "changes-restored path=z.txt" 1 \
  && expect_ax "$tmp/ax-lost.txt" "id=diff.path .*value=z.txt" && ok=1
check "Changes: a file that vanishes for a moment and comes back is selected again" "$ok"
stop
rm -f "$go"

fresh_repo
printf 'u\n' > "$repo/z.txt"
file=z.txt
go2="$tmp/go2"
rm -f "$go2"
run "$repo" --wait-file "$go" --switch-file f2.txt --wait-file "$go2" --wait-ms 500 --capture --dump-ax "$tmp/ax-moved.txt"
wait_app_pid "$support" || fail=1
sleep 2
rm "$repo/z.txt"
expect_log "changes-lost path=z.txt" 20 || true
touch "$go"
expect_log "edit-step=switch-file" 20 || true
sleep 1.5
printf 'u\n' > "$repo/z.txt"
sleep 2.5
touch "$go2"
ok=0
expect_log "dump-ax=" 40 && expect_log "changes-lost path=z.txt" 1 && ! grep -q "changes-restored" "$log" \
  && expect_ax "$tmp/ax-moved.txt" "id=diff.path .*value=f2.txt" && ok=1
check "Changes: a file the user moved to is kept when the vanished one comes back" "$ok"
stop
rm -f "$go" "$go2"
unset file

fresh_repo
printf 'n\n' > "$repo/new.txt"
rm -f "$repo/f5.txt"
run "$repo" --show-filter --wait-ms 1200 --set-filter modified --wait-ms 600 --switch-file f2.txt --wait-ms 600 --capture --dump-ax "$tmp/ax-filter.txt"
ok=0
expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-filter.txt" "id=filter.modified .*label=Modified files \(6\)" \
  && expect_ax "$tmp/ax-filter.txt" "id=filter.deleted .*label=Deleted files \(1\)" && expect_ax "$tmp/ax-filter.txt" "id=filter.untracked .*label=Untracked files \(1\)" \
  && expect_ax "$tmp/ax-filter.txt" "id=filter.clear" && expect_ax "$tmp/ax-filter.txt" "id=diff.path .*value=f2.txt" && ok=1
check "Filter Options: counts and Clear follow the filter after another file is selected" "$ok"
stop

fresh_repo
for n in 1 2 3; do echo "$n" > "$repo/n$n.txt"; done
echo "x" >> "$repo/a.txt"
rm -f "$repo/f5.txt"
git -C "$repo" add -A
git -C "$repo" commit -q -m wide
launch --repo "$repo" --tab history --file a.txt --show-filter --wait-ms 1200 --press-filter new --wait-ms 600 --capture --dump-ax "$tmp/ax-filter-click.txt"
ok=0
expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-filter-click.txt" "id=filter.new .*label=New files \(3\).*value=1" \
  && expect_ax "$tmp/ax-filter-click.txt" "id=filter.modified .*value=0" && expect_ax "$tmp/ax-filter-click.txt" "id=filter.clear" && ok=1
check "Filter Options: clicking a row in History checks it while the popover stays open" "$ok"
stop

popover_frames() {
  grep -E "AXPopover|id=filter.popover|id=filter.(new|copied) " "$1" | sed -E 's/.*(id=[a-z.]*) .*frame=([-0-9,]+ [0-9]+x[0-9]+).*/\1 \2/; s/^AXPopover.*frame=([-0-9,]+ [0-9]+x[0-9]+).*/popover \1/'
}

popover_log() {
  sed -nE 's/.*glance: popover-frame=(.*)$/\1/p' "$log"
}

popover_still() {
  local before="$1" after="$2" lines
  lines="$(popover_log | wc -l | tr -d ' ')"
  [ "$lines" = 2 ] && [ "$(popover_log | sort -u | wc -l | tr -d ' ')" = 1 ] \
    && [ -n "$(popover_frames "$before")" ] && [ "$(popover_frames "$before")" = "$(popover_frames "$after")" ] \
    && expect_ax "$after" "id=filter.new .*value=1" && expect_ax "$after" "id=filter.clear"
}

big_repo="$tmp/big-repo"
rm -rf "${big_repo:?}"
init_repo "$big_repo"
mkdir -p "$big_repo/d" "$big_repo/n"
for i in $(seq 1 120); do printf 'mod %s\nline\n' "$i" > "$big_repo/d/m$i.txt"; done
for i in $(seq 1 1100); do printf 'del %s\n' "$i" > "$big_repo/d/x$i.txt"; done
git -C "$big_repo" add -A
git -C "$big_repo" commit -q -m base
for i in $(seq 1 120); do printf 'mod %s\nchanged\n' "$i" > "$big_repo/d/m$i.txt"; done
rm -f "$big_repo"/d/x*.txt
for i in $(seq 1 90); do printf 'new %s\n' "$i" > "$big_repo/n/n$i.txt"; done
git -C "$big_repo" add -A
git -C "$big_repo" commit -q -m big

launch --repo "$big_repo" --tab history --file d/m1.txt --show-filter --wait-ms 1500 --capture-to "$tmp/pop-h-before" --press-filter new --wait-ms 800 --capture-to "$tmp/pop-h-after"
ok=0
expect_log "edit-steps-done" 40 && popover_still "$tmp/pop-h-before.ax.txt" "$tmp/pop-h-after.ax.txt" && ok=1
check "Filter Options: clicking a row in History does not move or resize the popover or its rows (counts up to 1100)" "$ok"
stop

git -C "$big_repo" reset -q --mixed HEAD~1
launch --repo "$big_repo" --tab changes --file d/m1.txt --show-filter --wait-ms 1500 --capture-to "$tmp/pop-c-before" --press-filter modified --wait-ms 800 --capture-to "$tmp/pop-c-after"
ok=0
expect_log "edit-steps-done" 40 && [ -n "$(popover_frames "$tmp/pop-c-before.ax.txt")" ] && [ "$(popover_log | sort -u | wc -l | tr -d ' ')" = 1 ] \
  && [ "$(popover_log | wc -l | tr -d ' ')" = 2 ] && expect_ax "$tmp/pop-c-after.ax.txt" "id=filter.modified .*value=1" && expect_ax "$tmp/pop-c-after.ax.txt" "id=filter.clear" \
  && [ "$(popover_frames "$tmp/pop-c-before.ax.txt")" = "$(popover_frames "$tmp/pop-c-after.ax.txt")" ] && ok=1
check "Filter Options: clicking a row in Changes does not move or resize the popover or its rows" "$ok"
stop

history_repo="$tmp/history-repo"
rm -rf "${history_repo:?}"
init_repo "$history_repo"
for i in $(seq 1 230); do
  printf 'file %s\n' "$i" > "$history_repo/a.txt"
  printf 'b%s\n' "$i" > "$history_repo/b$((i % 5)).txt"
  git -C "$history_repo" add -A
  git -C "$history_repo" commit -q -m "commit $i"
done
deep="$(git -C "$history_repo" rev-parse HEAD~215)"
rm -f "$go"
launch --repo "$history_repo" --tab history --commit "$deep" --file a.txt --wait-file "$go" --wait-ms 2500 --capture --dump-ax "$tmp/ax-history.txt"
wait_app_pid "$support" || fail=1
sleep 4
git -C "$history_repo" commit -q --allow-empty -m "newer"
git -C "$history_repo" commit -q --allow-empty -m "newest"
touch "$go"
ok=0
expect_log "dump-ax=" 40 && expect_ax "$tmp/ax-history.txt" "AXStaticText id= .*value=commit 15$" \
  && [ "$(sel_row "$tmp/ax-history.txt" history.commitList)" = 217 ] && ok=1
check "History: a commit deeper than the first page stays selected when new commits appear" "$ok"
stop

nav_dir="navigation/with/a/rather/long/folder/path/for/header"
nav_file="$nav_dir/nav.txt"

make_nav_repo() {
  local dir="$1"
  init_repo "$dir"
  mkdir -p "$dir/$nav_dir"
  seq 1 400 | sed 's/^/base /' > "$dir/$nav_file"
  printf 'x\n' > "$dir/plain.txt"
  printf 'old\n' > "$dir/moved.txt"
  git -C "$dir" add -A
  git -C "$dir" commit -q -m init
  awk '
    { print }
    NR == 30 || NR == 110 || NR == 160 { for (i = 1; i <= 60; i++) print "added " NR "-" i }
    NR == 70 { print "close one a"; print "close one b" }
    NR == 72 { print "close two a"; print "close two b" }
  ' "$dir/$nav_file" > "$dir/nav.tmp"
  mv "$dir/nav.tmp" "$dir/$nav_file"
}

no_removed_rows() {
  ! grep -qE "glance: diff-doc clean=1 .* removed=[1-9]" "$log"
}

nav_lines() {
  grep "glance: diff-nav " "$log" || true
}

nav_n() {
  nav_lines | sed -n "$1p"
}

nav_f() {
  nav_n "$1" | sed -nE "s/.* $2=(\"[^\"]*\"|[^ ]*).*/\1/p" | tr -d '"'
}

nav_is() {
  local n="$1" want="$2" got
  shift 2
  got=""
  while [ "$#" -gt 0 ]; do
    got="$got $1=$(nav_f "$n" "$1")"
    shift
  done
  [ "${got# }" = "$want" ]
}

nav_step() {
  local n="$1" counter="$2" up="$3" down="$4" line="$5" pct
  nav_is "$n" "counter=$counter up=$up down=$down menuUp=$up menuDown=$down line=$line" counter up down menuUp menuDown line || return 1
  [ -z "${6:-}" ] && return 0
  pct="$(nav_f "$n" topPct)"
  [ -n "$pct" ] && [ "$pct" -ge 30 ] && [ "$pct" -le 36 ]
}


nav_repo="$tmp/nav-repo"
rm -rf "${nav_repo:?}"
make_nav_repo "$nav_repo"
file="$nav_file"

run "$nav_repo" --check-nav --next-change --next-change --next-change --prev-change --next-change
expect_log "edit-steps-done" 40 || true
ok=0
nav_step 1 "1 / 5" 0 1 +31 && nav_step 2 "2 / 5" 0 1 +131 1 && nav_step 3 "5 / 5" 1 0 +285 1 \
  && nav_step 4 "5 / 5" 1 0 +285 && nav_step 5 "3 / 5" 0 1 +135 1 && nav_step 6 "5 / 5" 1 0 +285 1 && ok=1
check "change nav: Next and Previous Change keys jump to the next hidden change on the 1/3 line and skip visible ones, arrows and menu disable at the edges" "$ok"
ok=0
[ "$(grep -c 'diff-nav-key dir=next menu=0' "$log")" = 1 ] && ok=1
check "change nav: at the last change the menu item is disabled and the key does nothing" "$ok"
stop

run "$nav_repo" --focus-diff --check-nav --next-change --prev-change
expect_log "edit-steps-done" 40 || true
ok=0
grep -q "key-event .*responder=DiffTable" "$log" && nav_step 1 "1 / 5" 0 1 +31 && nav_step 2 "2 / 5" 0 1 +131 1 && nav_step 3 "2 / 5" 0 1 +131 && ok=1
check "change nav: the shortcuts work with the focus in the diff" "$ok"
stop

run "$nav_repo" --check-nav --press-next-change --press-next-change --press-prev-change --press-prev-change
expect_log "edit-steps-done" 40 || true
ok=0
nav_step 1 "1 / 5" 0 1 +31 && nav_step 2 "2 / 5" 0 1 +131 1 && nav_step 3 "5 / 5" 1 0 +285 1 && nav_step 4 "3 / 5" 0 1 +135 1 \
  && nav_step 5 "3 / 5" 0 1 +135 && grep -q "diff-nav-press button=prev enabled=0" "$log" && ok=1
check "change nav: the header arrows do the same, and a disabled arrow does nothing" "$ok"
stop

run "$nav_repo" --scroll-diff 1700 --check-nav --scroll-diff 100000 --check-nav --scroll-diff -100000 --check-nav
expect_log "edit-steps-done" 40 || true
ok=0
nav_step 1 "4 / 5" 1 1 +175 && nav_step 2 "5 / 5" 1 0 +285 && nav_step 3 "1 / 5" 0 1 +31 && ok=1
check "change nav: the counter and arrows follow a manual scroll" "$ok"
stop

run "$nav_repo" --toggle-full-file --wait-ms 800 --check-nav --next-change --next-change --next-change --prev-change --toggle-full-file
expect_log "edit-steps-done" 40 || true
ok=0
nav_step 1 "1 / 5" 0 1 +31 && nav_step 2 "2 / 5" 1 1 +131 1 && nav_step 3 "4 / 5" 1 1 +175 1 && nav_step 4 "5 / 5" 1 0 +285 1 \
  && nav_step 5 "4 / 5" 1 1 +175 1 && ok=1
check "change nav: full file mode jumps the same way, a close change that is already visible is skipped" "$ok"
stop

run "$nav_repo" --clean-file --wait-ms 800 --check-nav --next-change --next-change --next-change --prev-change --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=0
nav_step 1 "1 / 5" 0 1 +31 && nav_step 2 "2 / 5" 1 1 +131 1 && nav_step 3 "4 / 5" 1 1 +175 1 && nav_step 4 "5 / 5" 1 0 +285 1 \
  && nav_step 5 "4 / 5" 1 1 +175 1 && no_removed_rows && ok=1
check "change nav: clean mode shows the counter and jumps between the added runs on the same lines as full file mode, the menu items follow" "$ok"
stop

run "$nav_repo" --toggle-edit --next-change --check-nav
expect_log "edit-steps-done" 40 || true
ok=0
grep -q "diff-nav-key dir=next menu=0" "$log" && ! grep -q "diff-nav-jump" "$log" && nav_n 1 | grep -q "pane=none" && ok=1
check "change nav: in Edit mode the menu item and the arrows are disabled, so the keys stay with the text view" "$ok"
stop

git -C "$nav_repo" add -A
git -C "$nav_repo" commit -q -m nav
launch --repo "$nav_repo" --tab history --file "$nav_file" --check-nav --next-change --next-change --next-change --prev-change
expect_log "edit-steps-done" 40 || true
ok=0
nav_step 1 "1 / 5" 0 1 +31 && nav_step 2 "2 / 5" 0 1 +131 1 && nav_step 3 "5 / 5" 1 0 +285 1 && nav_step 4 "5 / 5" 1 0 +285 && nav_step 5 "3 / 5" 1 1 +135 1 && ok=1
check "change nav: the same in the History tab" "$ok"
stop
launch --repo "$nav_repo" --tab history --file "$nav_file" --toggle-full-file --wait-ms 800 --check-nav --next-change --next-change --next-change --toggle-full-file
expect_log "edit-steps-done" 40 || true
ok=0
nav_step 1 "1 / 5" 0 1 +31 && nav_step 2 "2 / 5" 1 1 +131 1 && nav_step 3 "4 / 5" 1 1 +175 1 && nav_step 4 "5 / 5" 1 0 +285 1 && ok=1
check "change nav: full file mode in the History tab" "$ok"
stop
git -C "$nav_repo" reset -q --mixed HEAD~1

printf '\0\1\2\3' > "$nav_repo/bin.dat"
: > "$nav_repo/empty.txt"
git -C "$nav_repo" mv moved.txt renamed.txt
for name in nav.txt bin.dat empty.txt renamed.txt; do
  if [ "$name" = nav.txt ]; then file="$nav_file"; else file="$name"; fi
  run "$nav_repo" --dump-ax "$tmp/nav-$name.ax.txt"
  expect_log "dump-ax=" 40 || true
  seen=0
  grep -qE "id=diff.nextChange|id=diff.changeCounter" "$tmp/nav-$name.ax.txt" && seen=1
  ok=0
  if [ "$name" = nav.txt ]; then
    [ "$seen" = 1 ] && ok=1
    check "change nav: a file with changes shows the counter and arrows in the header" "$ok"
  else
    [ "$seen" = 0 ] && expect_ax "$tmp/nav-$name.ax.txt" "id=diff.path" && ok=1
    check "change nav: $name has no changes, so there are no arrows and no counter" "$ok"
  fi
  stop
done
unset file

file="$nav_file"
run "$nav_repo" --resize-window -2000 --wait-ms 600 --capture-to "$tmp/nav-narrow"
expect_log "edit-steps-done" 40 || true
frame_of() {
  grep "id=$1 " "$tmp/nav-narrow.ax.txt" | head -1 | sed -E 's/.*frame=(-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+).*/\1 \3/'
}
set -- $(frame_of diff.path) "" ""
path_x="$1"; path_w="$2"
set -- $(frame_of diff.changeCounter) "" ""
counter_x="$1"; counter_w="$2"
set -- $(frame_of diff.prevChange) "" ""
prev_x="$1"
set -- $(frame_of diff.nextChange) "" ""
next_x="$1"; next_w="$2"
set -- $(frame_of diff.cleanFileToggle) "" ""
clean_x="$1"; clean_w="$2"
set -- $(frame_of diff.fullFileToggle) "" ""
full_x="$1"
ok=0
right="${counter_x:-$prev_x}"
[ -n "$path_x" ] && [ -n "$full_x" ] && [ "$path_w" -ge 80 ] && [ $((path_x + path_w)) -le "$right" ] \
  && { [ -z "$counter_x" ] || [ $((counter_x + counter_w)) -le "$prev_x" ]; } \
  && [ $((prev_x + 22)) -le $((next_x + 1)) ] && [ $((next_x + next_w)) -le $((clean_x + 1)) ] \
  && [ $((clean_x + clean_w)) -le $((full_x + 1)) ] && expect_ax "$tmp/nav-narrow.ax.txt" "id=diff.path .*value=.*nav.txt$" && ok=1
check "change nav: on the narrowest window the window keeps its old minimum width, the counter and stats give way, the path keeps the file name, and nothing runs into the arrows (path $path_x+$path_w counter ${counter_x:-hidden} arrows $prev_x $next_x clean $clean_x full $full_x)" "$ok"
stop
unset file

clean_repo="$tmp/clean-repo"
init_repo "$clean_repo"
seq 1 20 | sed 's/^/row /' > "$clean_repo/c.txt"
git -C "$clean_repo" add -A
git -C "$clean_repo" commit -q -m init
awk '
  NR == 3 { next }
  NR == 6 { print "row six changed"; next }
  { print }
  NR == 8 { print "row extra" }
' "$clean_repo/c.txt" > "$clean_repo/c.tmp"
mv "$clean_repo/c.tmp" "$clean_repo/c.txt"
file="c.txt"

run "$clean_repo" --wait-ms 800 --dump-ax "$tmp/clean-diff.ax.txt"
expect_log "dump-ax=" 40 || true
ok=0
expect_ax "$tmp/clean-diff.ax.txt" "id=diff.cleanFileToggle" && expect_ax "$tmp/clean-diff.ax.txt" "label=\"?line [0-9]+, removed" \
  && expect_ax "$tmp/clean-diff.ax.txt" "id=diff.changeCounter" && expect_ax "$tmp/clean-diff.ax.txt" "id=diff.fullFileToggle" && ok=1
check "clean file: the header has the Show Clean File button, the diff still has removed rows, the counter and the full file button" "$ok"
stop

run "$clean_repo" --clean-file --wait-ms 800 --dump-ax "$tmp/clean-on.ax.txt"
expect_log "dump-ax=" 40 || true
ok=0
expect_ax "$tmp/clean-on.ax.txt" "id=diff.cleanFileToggle .*label=Show Diff" \
  && expect_ax "$tmp/clean-on.ax.txt" "line 1, context" && expect_ax "$tmp/clean-on.ax.txt" "line 20, context" \
  && expect_ax "$tmp/clean-on.ax.txt" "line 5, added" && expect_ax "$tmp/clean-on.ax.txt" "line 8, added" \
  && ! expect_ax "$tmp/clean-on.ax.txt" "line [0-9]+, removed" && ! expect_ax "$tmp/clean-on.ax.txt" "line (1|2|3|4|6|7|9|10), added" \
  && expect_ax "$tmp/clean-on.ax.txt" "id=diff.changeCounter.*[12] / 2" \
  && expect_ax "$tmp/clean-on.ax.txt" "id=diff.(prevChange|nextChange)" && ! expect_ax "$tmp/clean-on.ax.txt" "id=diff.fullFileToggle" && ok=1
check "clean file: the whole new file is shown, only the added lines 5 and 8 are added rows, no removed rows, the counter counts 2 changes, no full file button" "$ok"
ok=0
grep -qE "glance: diff-doc clean=1 rows=20 changed=2 added=2 removed=0 words=" "$log" && ! grep -qE "diff-doc clean=1 .*words=0$" "$log" && ok=1
check "clean file: 20 rows, 2 added rows, no removed rows, the modified line carries word ranges" "$ok"
ok=0
grep -q "diff-full-ms=" "$log" && ok=1
check "clean file: the file is loaded through the full file path" "$ok"
stop

run "$clean_repo" --clean-file --toggle-clean-file --wait-ms 800 --dump-ax "$tmp/clean-off.ax.txt"
expect_log "dump-ax=" 40 || true
ok=0
expect_ax "$tmp/clean-off.ax.txt" "id=diff.cleanFileToggle .*label=Show Clean File" && expect_ax "$tmp/clean-off.ax.txt" "label=\"?line [0-9]+, removed" \
  && expect_ax "$tmp/clean-off.ax.txt" "id=diff.changeCounter" && expect_ax "$tmp/clean-off.ax.txt" "id=diff.fullFileToggle" && ok=1
check "clean file: toggling it off brings the diff, the counter and the full file button back" "$ok"
stop

git -C "$clean_repo" add -A
git -C "$clean_repo" commit -q -m clean
launch --repo "$clean_repo" --tab history --file c.txt --clean-file --wait-ms 800 --dump-ax "$tmp/clean-history.ax.txt"
expect_log "dump-ax=" 40 || true
ok=0
expect_ax "$tmp/clean-history.ax.txt" "id=diff.cleanFileToggle .*label=Show Diff" && expect_ax "$tmp/clean-history.ax.txt" "line 20, context" \
  && expect_ax "$tmp/clean-history.ax.txt" "line 5, added" && expect_ax "$tmp/clean-history.ax.txt" "line 8, added" \
  && ! expect_ax "$tmp/clean-history.ax.txt" "line [0-9]+, removed" && expect_ax "$tmp/clean-history.ax.txt" "id=diff.changeCounter" && ok=1
check "clean file: the History tab shows the commit's file with its added lines marked and no removed rows" "$ok"
stop
launch --repo "$clean_repo" --tab history --file c.txt --clean-file --toggle-clean-file --wait-ms 800 --dump-ax "$tmp/clean-history-off.ax.txt"
expect_log "dump-ax=" 40 || true
ok=0
expect_ax "$tmp/clean-history-off.ax.txt" "label=\"?line [0-9]+, removed" && expect_ax "$tmp/clean-history-off.ax.txt" "id=diff.changeCounter" && ok=1
check "clean file: toggling it off in the History tab brings the diff back" "$ok"
stop
git -C "$clean_repo" reset -q --mixed HEAD~1

view_f() {
  grep "glance: diff-view " "$log" | sed -n "$1p" | sed -nE "s/.* $2=([^ ]*).*/\1/p"
}

no_diff_rows() {
  grep -E "glance: diff-(view|doc) " "$log" | awk '
    /diff-view / { last = NR }
    { line[NR] = $0 }
    END {
      for (i = 1; i <= last; i++) {
        if (line[i] ~ /diff-doc clean=0 rows=[1-9]/) bad = 1
      }
      exit bad
    }
  '
}

nav_total=$(wc -l < "$nav_repo/$nav_file" | tr -d ' ')
file="$nav_file"
run "$nav_repo" --scroll-diff 1000 --check-view --toggle-clean-file --wait-ms 800 --check-view --toggle-clean-file --wait-ms 800 --check-view
expect_log "edit-steps-done" 40 || true
ok=0
top="$(view_f 1 top)"
[ "$top" != "-" ] && [ -n "$top" ] && [ "$(view_f 2 top)" = "$top" ] && [ "$(view_f 3 top)" = "$top" ] \
  && [ "$(view_f 1 clean)" = 0 ] && [ "$(view_f 2 clean)" = 1 ] && [ "$(view_f 3 clean)" = 0 ] && ok=1
check "clean file: the same top line stays on screen when clean mode is switched on and off after scrolling a long file (line $top)" "$ok"
ok=0
[ "$(view_f 2 rows)" = "$nav_total" ] && [ "$(view_f 2 changed)" = 184 ] && [ "$(view_f 2 hunks)" = 0 ] \
  && [ "$(view_f 1 hunks)" -gt 0 ] && [ "$(view_f 3 hunks)" -gt 0 ] && [ "$(view_f 3 changed)" -gt 0 ] && ok=1
check "clean file: a long file is one row per line with no hunk separator and only its 184 added rows marked, the diff has hunks" "$ok"
ok=0
[ "$(view_f 1 button)" = off ] && [ "$(view_f 2 button)" = on ] && [ "$(view_f 3 button)" = off ] \
  && [ "$(view_f 1 full)" = shown ] && [ "$(view_f 2 full)" = hidden ] && [ "$(view_f 3 full)" = shown ] && ok=1
check "clean file: the clean button is lit and the full file button hidden only while clean mode is shown" "$ok"
ok=0
[ "$(view_f 1 menuFull)" = 1 ] && [ "$(view_f 2 menuFull)" = 0 ] && [ "$(view_f 3 menuFull)" = 1 ] \
  && [ "$(view_f 1 menuClean)" = 1 ] && [ "$(view_f 2 menuClean)" = 1 ] && ok=1
check "clean file: the Show Full File menu item is disabled while clean mode is shown" "$ok"
stop

run "$nav_repo" --toggle-full-file --wait-ms 800 --scroll-diff 1000 --check-view --toggle-clean-file --wait-ms 800 --check-view --toggle-clean-file --wait-ms 800 --check-view --toggle-full-file
expect_log "edit-steps-done" 40 || true
ok=0
top="$(view_f 1 top)"
[ "$top" != "-" ] && [ -n "$top" ] && [ "$(view_f 2 top)" = "$top" ] && [ "$(view_f 3 top)" = "$top" ] \
  && [ "$(view_f 1 clean)" = 0 ] && [ "$(view_f 2 clean)" = 1 ] && [ "$(view_f 3 clean)" = 0 ] \
  && [ "$(view_f 2 changed)" = 184 ] && [ "$(view_f 3 changed)" -gt 0 ] && [ "$(view_f 3 hunks)" = 0 ] && ok=1
check "clean file: with full file on, clean mode keeps the top line both ways and full file comes back (line $top)" "$ok"
stop

run "$nav_repo" --clean-file --scroll-diff 1000 --check-view --external-write "$nav_file" --wait-ms 2500 --check-view --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=0
top="$(view_f 1 top)"
[ "$top" != "-" ] && [ -n "$top" ] && [ "$(view_f 2 top)" = "$top" ] && [ "$(view_f 2 clean)" = 1 ] \
  && [ "$(view_f 2 rows)" = $((nav_total + 1)) ] && no_diff_rows && ok=1
check "clean file: a refresh of the same file after an external change keeps the top line and never shows diff rows (line $top)" "$ok"
stop
sed -i '' '$d' "$nav_repo/$nav_file"

stale_repo="$tmp/stale-repo"
make_nav_repo "$stale_repo"
rm -f "$go"
file="$nav_file"
launch --repo "$stale_repo" --tab changes --file "$nav_file" --clean-file --wait-ms 800 --check-view --wait-file "$go" --wait-ms 2500 --check-view --dump-ax "$tmp/clean-stale.ax.txt" --toggle-clean-file
wait_app_pid "$support" || fail=1
expect_log "diff-view " 20 || true
sed -i '' -e '41,42d' -e '1i\
fresh first line' "$stale_repo/$nav_file"
touch "$go"
expect_log "edit-steps-done" 40 || true
ok=0
[ "$(view_f 1 clean)" = 1 ] && [ "$(view_f 2 clean)" = 1 ] && [ "$(view_f 1 changed)" = 184 ] && [ "$(view_f 2 changed)" = 183 ] \
  && [ "$(view_f 2 rows)" = $((nav_total - 1)) ] && no_removed_rows \
  && expect_ax "$tmp/clean-stale.ax.txt" "line 1, added" && expect_ax "$tmp/clean-stale.ax.txt" "line 2, context" \
  && expect_ax "$tmp/clean-stale.ax.txt" "line 31, context" && expect_ax "$tmp/clean-stale.ax.txt" "line 32, added" \
  && ! expect_ax "$tmp/clean-stale.ax.txt" "line 31, added" && ok=1
check "clean file: after the file changes on disk the marks follow the new diff, the two dropped added lines and the shifted lines carry no stale mark (183 added rows, line 32 added, line 31 context)" "$ok"
stop
unset file

del_repo="$tmp/del-repo"
init_repo "$del_repo"
for name in mixed only; do
  seq 1 40 | sed "s/^/$name /" > "$del_repo/$name.txt"
done
git -C "$del_repo" add -A
git -C "$del_repo" commit -q -m init
sed -i '' -e '5,7d' -e '30s/$/ added/' "$del_repo/mixed.txt"
sed -i '' '5,7d' "$del_repo/only.txt"
file="mixed.txt"
run "$del_repo" --wait-ms 800 --check-nav --toggle-clean-file --wait-ms 800 --check-nav --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=0
[ "$(nav_f 1 count)" = 2 ] && [ "$(nav_f 2 count)" = 1 ] && [ "$(nav_f 1 shown)" = 1 ] && [ "$(nav_f 2 shown)" = 1 ] && nav_f 2 counter | grep -qE "^1 / 1$" && ok=1
check "clean file: the deletion-only hunk is not counted, the counter equals the added runs (diff 2, clean 1)" "$ok"
ok=0
grep -qE "glance: diff-doc clean=1 rows=37 changed=1 added=1 removed=0 words=1" "$log" && no_removed_rows && ok=1
check "clean file: a deletion leaves no trace, 37 rows, one added row and no removed rows" "$ok"
stop
file="only.txt"
run "$del_repo" --clean-file --wait-ms 800 --check-nav --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=0
nav_is 1 "shown=0" shown && grep -qE "glance: diff-doc clean=1 rows=37 changed=0 added=0 removed=0 words=0" "$log" && ok=1
check "clean file: a file with only deletions has no marks, no counter and no arrows" "$ok"
stop
unset file

swap_repo="$tmp/swap-repo"
init_repo "$swap_repo"
for name in c d; do
  seq 1 30 | sed "s/^/$name /" > "$swap_repo/$name.txt"
done
git -C "$swap_repo" add -A
git -C "$swap_repo" commit -q -m init
for name in c d; do
  sed -i '' -e '5d' -e '10s/$/ changed/' "$swap_repo/$name.txt"
done
sed -i '' '7d' "$swap_repo/d.txt"
printf '\0\1\2\3' > "$swap_repo/bin.dat"
file="c.txt"
run "$swap_repo" --clean-file --wait-ms 600 --check-view --switch-file d.txt --wait-ms 600 --check-view --switch-file c.txt --wait-ms 600 --check-view --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=1
[ "$(view_f 1 rows)" = 29 ] && [ "$(view_f 2 rows)" = 28 ] && [ "$(view_f 3 rows)" = 29 ] || ok=0
for n in 1 2 3; do
  [ "$(view_f $n clean)" = 1 ] && [ "$(view_f $n changed)" = 1 ] && [ "$(view_f $n hunks)" = 0 ] || ok=0
done
no_diff_rows || ok=0
no_removed_rows || ok=0
check "clean file: switching between files in clean mode never shows a diff row or a removed row (the table is empty until the clean file is ready)" "$ok"
stop

run "$swap_repo" --clean-file --wait-ms 600 --switch-file d.txt --switch-file c.txt --switch-file d.txt --wait-ms 800 --check-view --switch-file c.txt --switch-file d.txt --switch-file c.txt --wait-ms 800 --check-view --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=0
[ "$(view_f 1 rows)" = 28 ] && [ "$(view_f 2 rows)" = 29 ] && [ "$(view_f 1 clean)" = 1 ] && [ "$(view_f 2 clean)" = 1 ] \
  && [ "$(view_f 1 changed)" = 1 ] && [ "$(view_f 2 changed)" = 1 ] && no_diff_rows && ok=1
check "clean file: switching files several times in a row ends on the right file, as a clean document, with no stale fill" "$ok"
stop

run "$swap_repo" --clean-file --scroll-diff 100 --check-view --activate --wait-ms 800 --check-view --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=0
[ "$(view_f 1 top)" != "-" ] && [ "$(view_f 2 top)" = "$(view_f 1 top)" ] && [ "$(view_f 2 clean)" = 1 ] && [ "$(view_f 2 rows)" = 29 ] && ok=1
check "clean file: showing the same document again keeps the clean file and the top line" "$ok"
stop

run "$swap_repo" --clean-file --check-view --switch-file bin.dat --wait-ms 800 --check-view --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=0
[ "$(view_f 1 clean)" = 1 ] && [ "$(view_f 2 pane)" = none ] && [ "$(view_f 2 menuFull)" = 1 ] && [ "$(view_f 2 menuClean)" = 0 ] && ok=1
check "clean file: on a binary file message the full file menu item is enabled and the clean one is disabled" "$ok"
stop

file="c.txt"
run "$clean_repo" --clean-file --fail-clean-fill --wait-ms 800 --check-view --toggle-clean-file --wait-ms 800 --check-view
expect_log "edit-steps-done" 40 || true
ok=0
[ "$(view_f 1 clean)" = 0 ] && [ "$(view_f 1 changed)" -gt 0 ] && [ "$(view_f 1 hunks)" -gt 0 ] \
  && [ "$(view_f 1 button)" = disabled ] && [ "$(view_f 1 tip)" = "The_clean_file_could_not_be_loaded" ] \
  && [ "$(view_f 1 menuClean)" = 1 ] && [ "$(view_f 1 checkedClean)" = 1 ] \
  && [ "$(view_f 2 clean)" = 0 ] && [ "$(view_f 2 button)" = off ] && [ "$(view_f 2 menuClean)" = 1 ] \
  && [ "$(view_f 2 checkedClean)" = 0 ] && ok=1
check "clean file: when the file cannot be loaded the diff is shown, the button is disabled with its tooltip, the menu item stays enabled and checked and switches the option off" "$ok"
stop

large_repo="$tmp/large-repo"
init_repo "$large_repo"
seq 1 20100 | sed 's/^/big /' > "$large_repo/big.txt"
printf 'x\n' > "$large_repo/gone.txt"
git -C "$large_repo" add -A
git -C "$large_repo" commit -q -m init
sed -i '' '5s/$/ changed/' "$large_repo/big.txt"
file="big.txt"
run "$large_repo" --clean-file --wait-ms 1500 --check-view --toggle-clean-file
expect_log "edit-steps-done" 60 || true
ok=0
[ "$(view_f 1 clean)" = 0 ] && [ "$(view_f 1 button)" = disabled ] && [ "$(view_f 1 changed)" -gt 0 ] && [ "$(view_f 1 menuClean)" = 0 ] && ok=1
check "clean file: a file too large for the full view stays a diff, the clean button is disabled and not lit" "$ok"
stop
rm "$large_repo/gone.txt"
file="big.txt"
run "$large_repo" --expand 1 --wait-ms 1500 --check-view --toggle-clean-file --wait-ms 1000 --check-view --toggle-clean-file --wait-ms 1000 --check-view
expect_log "edit-steps-done" 60 || true
ok=0
[ "$(view_f 1 rows)" -gt 0 ] && [ "$(view_f 2 rows)" = "$(view_f 1 rows)" ] && [ "$(view_f 3 rows)" = "$(view_f 1 rows)" ] \
  && [ "$(grep -c 'glance: diff-expand-ms=' "$log")" = 1 ] && ok=1
check "clean file: toggling the option keeps the expanded context of a file too large for the full view" "$ok"
stop
file="gone.txt"
run "$large_repo" --clean-file --wait-ms 800 --check-view --toggle-clean-file
expect_log "edit-steps-done" 40 || true
ok=0
[ "$(view_f 1 clean)" = 0 ] && [ "$(view_f 1 button)" = hidden ] && [ "$(view_f 1 changed)" -gt 0 ] && [ "$(view_f 1 menuClean)" = 0 ] && ok=1
check "clean file: a deleted file stays a diff and has no clean button" "$ok"
stop
file="c.txt"

for variant in clean diff; do
  flag="--toggle-clean-file"
  [ "$variant" = clean ] && flag="--clean-file"
  run "$clean_repo" --appearance light $flag --wait-ms 800 --snapshot "$shots/clean-file-changes-$variant.png" --capture
  ok=0
  expect_log "snapshot=" 30 && [ -s "$shots/clean-file-changes-$variant.png" ] && ! grep -q "edit-step-unsupported" "$log" && ok=1
  check "screenshot of the working tree file as $variant" "$ok"
  stop
done
git -C "$clean_repo" add -A
git -C "$clean_repo" commit -q -m clean
for variant in clean diff; do
  flag="--toggle-clean-file"
  [ "$variant" = clean ] && flag="--clean-file"
  launch --repo "$clean_repo" --tab history --file c.txt --appearance light $flag --wait-ms 800 --snapshot "$shots/clean-file-history-$variant.png" --capture
  ok=0
  expect_log "snapshot=" 30 && [ -s "$shots/clean-file-history-$variant.png" ] && ! grep -q "edit-step-unsupported" "$log" && ok=1
  check "screenshot of the History commit file as $variant" "$ok"
  stop
done
unset file

for mode in light dark; do
  file="$nav_file"
  run "$nav_repo" --appearance "$mode" --next-change --snapshot "$shots/diff-nav-jump-$mode.png" --capture
  ok=0
  expect_log "snapshot=" 30 && [ -s "$shots/diff-nav-jump-$mode.png" ] && ! grep -q "edit-step-unsupported" "$log" && ok=1
  check "screenshot of a diff right after a change jump in $mode (highlight on the change)" "$ok"
  stop
  run "$nav_repo" --appearance "$mode" --resize-window -2000 --next-change --wait-ms 1500 --snapshot "$shots/diff-nav-header-narrow-$mode.png" --capture
  ok=0
  expect_log "snapshot=" 30 && [ -s "$shots/diff-nav-header-narrow-$mode.png" ] && ! grep -q "edit-step-unsupported" "$log" && ok=1
  check "screenshot of the header on a narrow window in $mode (highlight faded)" "$ok"
  stop
  unset file
done

echo "front after: $(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
ok=1
grep -q -- "--support-dir $tmp" "$front_log" 2>/dev/null && ok=0
check "a test instance never became the frontmost app" "$ok"

[ "$fail" = 0 ] && echo "test-diff: all passed" || echo "test-diff: failures"
exit "$fail"
