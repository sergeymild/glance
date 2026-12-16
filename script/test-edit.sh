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
    *) echo "usage: script/test-edit.sh [--no-build] [--shots <dir>]" >&2; exit 2 ;;
  esac
  shift
done

if [ "$build" = 1 ]; then
  bash "$root/script/build-app.sh" > /dev/null
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/test-edit.XXXXXX")"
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

repo="$tmp/repo"
make_repo "$repo"

fresh_repo() {
  rm -rf "${repo:?}"
  make_repo "$repo"
  cp "$repo/a.txt" "$tmp/a.ref"
}

code=0
"$app/Contents/MacOS/Glance" --support-dir "$support" --type --save > /dev/null 2>&1 || code=$?
check "--type --save is a parse error" "$([ "$code" != 0 ] && echo 1 || echo 0)"

code=0
"$app/Contents/MacOS/Glance" --support-dir "$support" --edit-line abc > /dev/null 2>&1 || code=$?
check "--edit-line abc is a parse error" "$([ "$code" != 0 ] && echo 1 || echo 0)"

fresh_repo
run "$repo" --edit-line 5 --type "foo" --save --quit-after
ok=0
if expect_log "edit-steps-done|edit-step=quit-after" 30; then
  order="$(grep -oE 'edit-step=[a-z-]+' "$log" | tr '\n' ' ')"
  [ "$order" = "edit-step=edit-line edit-step=type edit-step=save edit-step=quit-after " ] && ok=1
fi
check "steps are logged in order" "$ok"
stop

fresh_repo
run "$repo" --edit-line 5 --type '\efoo' --save --dump-ax "$tmp/ax1.txt"
ok=0
expect_log "edit-saved sha=[0-9a-f]{64}" 20 && ok=1
check "edit: edit-saved logged" "$ok"
sed 's/^line five$/line fivefoo/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1 || ok=0
check "edit: typed text lands at the end of the line, other bytes unchanged" "$ok"
ok=0
expect_log "dump-ax=" 20 && expect_ax "$tmp/ax1.txt" "AXTextArea id=diff.editor .*value=.*line fivefoo[\\]nline 6" && ok=1
check "edit: the editor holds the whole file" "$ok"
stop

fresh_repo
run "$repo" --edit-line 12 --dump-ax "$tmp/ax2.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: edit-mode=on path=a.txt line=12" "$log" && grep -q "glance: edit-caret line=12" "$log" \
  && expect_ax "$tmp/ax2.txt" "id=diff.editorPane" && expect_ax "$tmp/ax2.txt" "id=diff.editorGutter" \
  && expect_ax "$tmp/ax2.txt" "AXButton id=diff.edit label=Back to Diff" && ! expect_ax "$tmp/ax2.txt" "label=line 6, context" && ok=1
check "edit mode: enters at a line outside the hunks and replaces the diff" "$ok"
stop

fresh_repo
run "$repo" --edit-line 12 --type '\eX' --save
expect_log "edit-saved" 20 || true
sed 's/^line 12$/line 12X/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1 || ok=0
check "edit mode: a line hidden in the diff is edited in place" "$ok"
stop

fresh_repo
run "$repo" --double-click-line 6 --type '\eD' --save --dump-ax "$tmp/ax3.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: edit-mode=on path=a.txt line=6" "$log" && expect_ax "$tmp/ax3.txt" "id=diff.editor" \
  && sed 's/^line 6$/line 6D/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "double-click on a diff row enters Edit at that line" "$ok"
stop

fresh_repo
run "$repo" --toggle-edit --type "T" --toggle-edit --wait-ms 500 --dump-ax "$tmp/ax5.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: edit-mode=on path=a.txt" "$log" && grep -q "glance: edit-mode=off path=a.txt" "$log" \
  && grep -q "glance: leave reason=edit" "$log" && before "edit-saved" "edit-mode=off" \
  && ! expect_ax "$tmp/ax5.txt" "id=diff.editor|id=diff.dirty" && expect_ax "$tmp/ax5.txt" "label=line 6, context" && ok=1
check "Edit File toggles the editor off and saves the edits first" "$ok"
stop

fresh_repo
run "$repo" --dump-menu
ok=0
expect_log "menu:   Edit File" 20 && grep -qE "menu:   Edit File .*E" "$log" && ! grep -E "menu:   Edit File.*disabled" "$log" > /dev/null && ok=1
check "File > Edit File with Cmd-E is in the menu" "$ok"
stop

fresh_repo
run "$repo" --edit-line 2 --type '\e\nx\ny\nz' --escape --wait-ms 500 --dump-ax "$tmp/ax6.txt"
ok=0
expect_log "dump-ax=" 20 && ! expect_ax "$tmp/ax6.txt" "id=diff.editor" && expect_ax "$tmp/ax6.txt" "label=line 5, added" \
  && grep -qE "glance: edit-mode=off path=a.txt line=5" "$log" && grep -qE "glance: diff-reveal line=5" "$log" && ok=1
check "escape returns to the diff at the corresponding line" "$ok"
ok=0
grep -q "glance: leave reason=edit" "$log" && before "edit-saved" "edit-mode=off" && sed 's/^line 2$/line 2\
x\
y\
z/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "escape saves the edits first" "$ok"
! expect_ax "$tmp/ax6.txt" "id=diff.dirty|id=changes.dirtyDot" && ok=1 || ok=0
check "escape leaves the file clean" "$ok"
stop

fresh_repo
run "$repo" --edit-line 2 --type '\e\nx\ny\nz' --escape --wait-ms 500 --double-click-line 7 --type '\eD' --save
ok=0
expect_log "edit-steps-done" 20 && grep -q "glance: edit-mode=on path=a.txt line=7" "$log" && grep -q "glance: edit-caret line=7" "$log" \
  && sed -e 's/^line 2$/line 2\
x\
y\
z/' -e 's/^line 4$/line 4D/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "double-click after escape edits the line it shows" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\eQ' --toggle-edit --wait-ms 500 --dump-ax "$tmp/ax6b.txt"
ok=0
expect_log "dump-ax=" 20 && before "edit-saved" "edit-mode=off" && grep -qE "glance: diff-reveal line=6" "$log" \
  && expect_ax "$tmp/ax6b.txt" "label=line 6, added" && sed 's/^line 6$/line 6Q/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "Cmd-E back to the diff saves and shows the line" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\ebar' --save --escape --wait-ms 500 --dump-ax "$tmp/ax7.txt"
ok=0
expect_log "dump-ax=" 20 && expect_ax "$tmp/ax7.txt" "label=line 6, added" && ok=1
check "the diff is refreshed after leaving Edit" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\ea\nb' --save
expect_log "edit-saved" 20 || true
sed 's/^line 6$/line 6a\
b/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1 || ok=0
check "enter splits the line and the rest of the file is unchanged" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\h\b' --save
expect_log "edit-saved" 20 || true
awk '/^line five$/ { printf "%s", $0; next } { print }' "$tmp/a.ref" | sed 's/^line fiveline 6$/line fiveline 6/' | cmp -s - "$repo/a.txt" && ok=1 || ok=0
check "backspace at the start of a line joins it with the previous one" "$ok"
stop

eol_repo() {
  rm -rf "${repo:?}"
  mkdir -p "$repo"
  git -C "$repo" init -q -b main
  git -C "$repo" config user.name test
  git -C "$repo" config user.email test@example.com
  printf 'l1\nl2\nl3\nx4\r\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n' > "$repo/m.txt"
  git -C "$repo" add -A
  git -C "$repo" commit -q -m init
  printf 'l1\nL2\nl3\nx4\r\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n' > "$repo/m.txt"
}

file=m.txt
eol_repo
run "$repo" --edit-line 4 --type '\h\n' --save
expect_log "edit-saved" 20 || true
printf 'l1\nL2\nl3\n\nx4\r\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n' | cmp -s - "$repo/m.txt" && ok=1 || ok=0
check "eol: enter at line start keeps the line's CRLF" "$ok"
stop

eol_repo
run "$repo" --edit-line 4 --type '\e\b\n4' --save
expect_log "edit-saved" 20 || true
printf 'l1\nL2\nl3\nx\r\n4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n' | cmp -s - "$repo/m.txt" && ok=1 || ok=0
check "eol: enter mid-line keeps CRLF on the first half" "$ok"
stop

eol_repo
run "$repo" --edit-line 6 --type '\ex' --save
expect_log "edit-saved" 20 || true
printf 'l1\nL2\nl3\nx4\r\nl5\nl6x\nl7\nl8\nl9\nl10\nl11\nl12\n' | cmp -s - "$repo/m.txt" && ok=1 || ok=0
check "eol: a CRLF line elsewhere in the file survives a save" "$ok"
stop

crlf_repo() {
  rm -rf "${repo:?}"
  mkdir -p "$repo"
  git -C "$repo" init -q -b main
  git -C "$repo" config user.name test
  git -C "$repo" config user.email test@example.com
  git -C "$repo" config core.autocrlf false
  printf '\357\273\277c1\r\nc2\r\nc3\r\nc4' > "$repo/w.txt"
  chmod 755 "$repo/w.txt"
  git -C "$repo" add -A
  git -C "$repo" commit -q -m init
  printf '\357\273\277c1\r\nC2\r\nc3\r\nc4' > "$repo/w.txt"
}

file=w.txt
crlf_repo
run "$repo" --edit-line 4 --type '\e\nz' --save
expect_log "edit-saved" 20 || true
printf '\357\273\277c1\r\nC2\r\nc3\r\nc4\r\nz' | cmp -s - "$repo/w.txt" && ok=1 || ok=0
check "format: BOM, CRLF and no final newline kept" "$ok"
[ "$(stat -f %p "$repo/w.txt")" = "100755" ] && ok=1 || ok=0
check "format: mode 755 kept" "$ok"
stop

crlf_repo
run "$repo" --edit-line 1 --type '\h\n' --save
expect_log "edit-saved" 20 || true
printf '\357\273\277\r\nc1\r\nC2\r\nc3\r\nc4' | cmp -s - "$repo/w.txt" && ok=1 || ok=0
check "format: line inserted before the first line keeps the BOM first" "$ok"
stop
unset file

fresh_repo
run "$repo" --edit-line 6 --type '\ex\r\ny\rz' --save
expect_log "edit-saved" 20 || true
sed 's/^line 6$/line 6x\
y\
z/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1 || ok=0
check "typed CR and CRLF become LF lines" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type 'x\b' --save
ok=0
expect_log "edit-save-skipped clean" 20 && ok=1
check "typing and erasing leaves the session clean" "$ok"
cmp -s "$tmp/a.ref" "$repo/a.txt" && ok=1 || ok=0
check "clean session does not write" "$ok"
stop

fresh_repo
ln -s b.txt "$repo/link.txt"
file=link.txt
run "$repo" --edit-line 1 --type "x"
ok=0
expect_log "edit-refused reason=readonly" 20 && [ -L "$repo/link.txt" ] && ! grep -q "reason=stale" "$log" && ok=1
check "symlink is read-only" "$ok"
stop
unset file

fresh_repo
run "$repo" --dump-ax "$tmp/ax8.txt"
ok=0
expect_log "dump-ax=" 20 && expect_ax "$tmp/ax8.txt" "AXButton id=diff.save .*enabled=false" && expect_ax "$tmp/ax8.txt" "AXButton id=diff.edit label=Edit File .*enabled=true" \
  && ! expect_ax "$tmp/ax8.txt" "id=diff.dirty|id=changes.dirtyDot" && ok=1
check "clean file has Edit, a disabled Save and no dirty marks" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "x" --dump-ax "$tmp/ax9.txt"
ok=0
expect_log "dump-ax=" 20 && expect_ax "$tmp/ax9.txt" "id=diff.dirty" && expect_ax "$tmp/ax9.txt" "id=changes.dirtyDot" && expect_ax "$tmp/ax9.txt" "id=diff.save .*enabled=true" && ok=1
check "typing shows dirty dots and an enabled Save" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "x" --save --dump-ax "$tmp/ax10.txt"
ok=0
expect_log "dump-ax=" 20 && expect_ax "$tmp/ax10.txt" "id=diff.save .*enabled=false" && ! expect_ax "$tmp/ax10.txt" "id=diff.dirty|id=changes.dirtyDot" \
  && expect_ax "$tmp/ax10.txt" "id=diff.editor" && ok=1
check "after save Save is disabled, the marks are gone, the editor stays" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "abcdef" --type "x" --save
expect_log "edit-steps-done" 20 || true
ok=0
[ "$(grep -c 'glance: dirty-path=' "$log")" = 2 ] && grep -q 'glance: dirty-path=a.txt' "$log" && grep -q 'glance: dirty-path=none' "$log" && ok=1
check "dirtyPath changes only on transitions" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type 'x\b' --save
expect_log "edit-save-skipped clean" 20 || true
ok=0
[ "$(grep -c 'glance: dirty-path=' "$log")" = 2 ] && [ "$(grep 'glance: dirty-path=' "$log" | tail -1 | grep -c none)" = 1 ] && ok=1
check "typing and erasing returns dirtyPath to none" "$ok"
stop

fresh_repo
run "$repo" --dump-menu
ok=0
expect_log "menu:   Save .*disabled" 20 && ok=1
check "File > Save is disabled without edits" "$ok"
stop

fresh_repo
run "$repo" --edit-line 5 --type "x" --dump-menu
ok=0
expect_log "menu:   Save" 20 && ! grep -E "menu:   Save.*disabled" "$log" > /dev/null && ok=1
check "File > Save is enabled after typing" "$ok"
stop

fresh_repo
printf 'more\n' >> "$repo/b.txt"
run "$repo" --edit-line 6 --type '\ex' --switch-file b.txt --dump-ax "$tmp/ax11.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: leave reason=file" "$log" && before "edit-saved" "dump-ax=" \
  && git -C "$repo" diff | grep -q '^+line 6x$' && expect_ax "$tmp/ax11.txt" "id=diff.path .*value=b.txt" \
  && expect_ax "$tmp/ax11.txt" "id=changes.fileList .*selectedRow=1" && ! expect_ax "$tmp/ax11.txt" "id=diff.editor" && ok=1
check "leave: switching the file saves it first and shows its diff" "$ok"
stop

fresh_repo
printf 'new\n' > "$repo/c.txt"
run "$repo" --edit-line 6 --type '\ex' --set-filter untracked --dump-ax "$tmp/ax12.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: leave reason=filter" "$log" && grep -q "glance: edit-saved" "$log" \
  && git -C "$repo" diff | grep -q '^+line 6x$' && expect_ax "$tmp/ax12.txt" "id=diff.path .*value=c.txt" && ok=1
check "leave: a filter that hides the file saves it first" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\ex' --switch-tab history
ok=0
expect_log "edit-saved" 20 && grep -q "glance: leave reason=tab" "$log" && git -C "$repo" diff | grep -q '^+line 6x$' && ok=1
check "leave: switching the tab saves the file first" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\ea\nb' --switch-tab history --wait-ms 800 --switch-tab changes --wait-ms 800 --edit-line 8 --type '\eZ' --save
expect_log "edit-steps-done" 30 || true
ok=0
sed -e 's/^line 6$/line 6a\
b/' -e 's/^line 7$/line 7Z/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "leave: back from History the editor opens on the saved text" "$ok"
stop

remote_repo() {
  fresh_repo
  git init -q --bare "$tmp/remote.git"
  git -C "$repo" remote add origin "$tmp/remote.git"
  git -C "$repo" push -q -u origin main
  git -C "$repo" branch other
  rm -rf "${tmp:?}/clone"
  git clone -q "$tmp/remote.git" "$tmp/clone"
  git -C "$tmp/clone" config user.name test
  git -C "$tmp/clone" config user.email test@example.com
  printf 'remote\n' > "$tmp/clone/r.txt"
  git -C "$tmp/clone" add -A
  git -C "$tmp/clone" commit -q -m remote
  git -C "$tmp/clone" push -q origin main
}

cleanup_remote() {
  rm -rf "${tmp:?}/remote.git" "${tmp:?}/clone"
}

remote_repo
run "$repo" --edit-line 6 --type '\ex' --pull
ok=0
expect_log "git-op=pull" 30 && before "edit-saved" "git-op=pull" && grep -q "glance: git-op=pull .*ok=true" "$log" \
  && [ -f "$repo/r.txt" ] && git -C "$repo" diff | grep -q '^+line 6x$' && ok=1
check "leave: pull saves the file first" "$ok"
stop
cleanup_remote

remote_repo
run "$repo" --edit-line 6 --type '\ex' --checkout other
ok=0
expect_log "git-op=checkout" 30 && before "edit-saved" "git-op=checkout" && grep -q "glance: leave reason=checkout" "$log" \
  && [ "$(git -C "$repo" branch --show-current)" = other ] && git -C "$repo" diff | grep -q '^+line 6x$' && ok=1
check "leave: checkout saves the file first" "$ok"
stop
cleanup_remote

remote_repo
run "$repo" --edit-line 6 --type "x" --fetch
ok=0
expect_log "git-op=fetch" 30 || true
grep -q "glance: git-op=fetch" "$log" && ! grep -q "glance: leave" "$log" && ! grep -q "glance: edit-saved" "$log" && ok=1
check "leave: fetch does not ask to leave" "$ok"
stop
cleanup_remote

readonly_repo() {
  fresh_repo
  printf 'more\n' >> "$repo/b.txt"
  chmod 444 "$repo/a.txt"
  chmod 555 "$repo"
}

writable_repo() {
  chmod 755 "$repo"
  chmod 644 "$repo/a.txt"
}

readonly_repo
run "$repo" --edit-line 6 --type '\ex' --switch-file b.txt --answer stay --dump-ax "$tmp/ax13.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: edit-alert title=Couldn't save a.txt ids=diff.saveError.discard,diff.saveError.stay" "$log" \
  && grep -q "glance: leave-cancelled reason=file" "$log" && expect_ax "$tmp/ax13.txt" "id=diff.path .*value=a.txt" \
  && expect_ax "$tmp/ax13.txt" "id=changes.fileList .*selectedRow=0" && expect_ax "$tmp/ax13.txt" "id=diff.dirty" \
  && expect_ax "$tmp/ax13.txt" "id=changes.dirtyDot" && expect_ax "$tmp/ax13.txt" "id=diff.editor .*value=.*line 6x" && ok=1
check "save error: Stay keeps the file selected, dirty and in the editor" "$ok"
stop
writable_repo
cmp -s "$tmp/a.ref" "$repo/a.txt" && ok=1 || ok=0
check "save error: Stay does not write the file" "$ok"

readonly_repo
run "$repo" --edit-line 6 --type "x" --switch-file b.txt --answer discard --dump-ax "$tmp/ax14.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: edit-discarded path=a.txt" "$log" && expect_ax "$tmp/ax14.txt" "id=diff.path .*value=b.txt" \
  && ! expect_ax "$tmp/ax14.txt" "id=diff.dirty|id=changes.dirtyDot|id=diff.editor" && ok=1
check "save error: Discard Changes drops the edits and switches" "$ok"
stop
writable_repo
cmp -s "$tmp/a.ref" "$repo/a.txt" && ok=1 || ok=0
check "save error: Discard Changes leaves the file on disk" "$ok"

remote_repo
chmod 444 "$repo/a.txt"
chmod 555 "$repo"
run "$repo" --edit-line 6 --type "x" --pull --answer stay
ok=0
expect_log "leave-cancelled reason=pull" 20 && sleep 2 && ! grep -q "glance: git-op=pull" "$log" && ok=1
check "save error: Stay cancels the pull" "$ok"
stop
writable_repo
[ ! -f "$repo/r.txt" ] && ok=1 || ok=0
check "save error: cancelled pull leaves the tree" "$ok"
cleanup_remote

readonly_repo
run "$repo" --edit-line 6 --type "x" --switch-file b.txt --switch-tab history --answer stay --wait-ms 800 --answer discard --wait-ms 800 --dump-ax "$tmp/ax15.txt"
ok=0
expect_log "edit-steps-done" 30 && grep -q "glance: leave-queued reason=tab" "$log" && grep -q "glance: leave-cancelled reason=file" "$log" \
  && grep -q "glance: edit-discarded path=a.txt" "$log" && ! expect_ax "$tmp/ax15.txt" "id=changes.fileList" && ok=1
check "save error: a second leave waits for the first and then runs" "$ok"
stop
writable_repo

readonly_repo
run "$repo" --edit-line 6 --type '\ex' --escape --answer stay --wait-ms 500 --dump-ax "$tmp/ax15b.txt"
ok=0
expect_log "dump-ax=" 30 && grep -q "glance: edit-alert title=Couldn't save a.txt" "$log" && grep -q "glance: leave-cancelled reason=edit" "$log" \
  && expect_ax "$tmp/ax15b.txt" "id=diff.editor .*value=.*line 6x" && expect_ax "$tmp/ax15b.txt" "id=diff.dirty" && ok=1
check "save error on escape: Stay keeps the editor and the edits" "$ok"
stop
run "$repo" --edit-line 6 --type '\ex' --escape --answer discard --wait-ms 800 --dump-ax "$tmp/ax15c.txt"
ok=0
expect_log "dump-ax=" 30 && grep -q "glance: edit-discarded path=a.txt" "$log" && grep -q "glance: edit-mode=off path=a.txt" "$log" \
  && ! expect_ax "$tmp/ax15c.txt" "id=diff.editor|id=diff.dirty" && expect_ax "$tmp/ax15c.txt" "label=line 6, context" && ok=1
check "save error on escape: Discard Changes returns to the diff" "$ok"
stop
writable_repo
cmp -s "$tmp/a.ref" "$repo/a.txt" && ok=1 || ok=0
check "save error on escape: the file is not written" "$ok"

remote_repo
run "$repo" --edit-line 6 --type '\eZ' --external-write a.txt --answer cancel --wait-ms 500 --pull --answer useDisk --wait-ms 1500 --dump-ax "$tmp/ax15d.txt"
ok=0
expect_log "dump-ax=" 30 && expect_log "git-op=pull .*ok=true" 20 && grep -q "glance: edit-mode=off path=a.txt discarded" "$log" \
  && ! expect_ax "$tmp/ax15d.txt" "id=diff.editor" && expect_ax "$tmp/ax15d.txt" "AXButton id=diff.edit label=Edit File" && ok=1
check "pull with Use Disk Version leaves Edit mode" "$ok"
stop
cleanup_remote

readonly_repo
other="$tmp/other-repo"
rm -rf "${other:?}"
mkdir -p "$other"
git -C "$other" init -q -b main
git -C "$other" config user.name test
git -C "$other" config user.email test@example.com
printf 'o\n' > "$other/o.txt"
git -C "$other" add -A
git -C "$other" commit -q -m init
printf 'o2\n' >> "$other/o.txt"
run "$repo" --edit-line 6 --type "x" --open-repo "$other" --answer stay --wait-ms 800 --dump-ax "$tmp/ax16.txt"
ok=0
expect_log "dump-ax=" 30 && grep -q "glance: leave-cancelled reason=repo" "$log" \
  && expect_ax "$tmp/ax16.txt" "id=diff.path .*value=a.txt" && expect_ax "$tmp/ax16.txt" "id=diff.dirty" \
  && ! grep -q "other-repo" "$tmp/ax16.txt" && ok=1
check "save error: Stay on a repo open keeps the old repo" "$ok"
stop
writable_repo
rm -rf "${other:?}"

fresh_repo
run "$repo" --edit-line 6 --type '\ea\nb' --save --wait-ms 1500 --dump-ax "$tmp/ax17.txt"
ok=0
expect_log "dump-ax=" 30 && ! grep -qE "glance: edit-(conflict|session-closed|reopen)" "$log" \
  && expect_ax "$tmp/ax17.txt" "id=diff.editor .*value=.*line 6a[\\]nb[\\]nline 7" && ok=1
check "own save is no conflict and the editor stays" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --external-write a.txt --wait-ms 1500 --type '\eQ' --save
ok=0
expect_log "edit-steps-done" 30 && grep -q "glance: edit-session-closed path=a.txt" "$log" \
  && grep -q "glance: edit-reopen line=6" "$log" && grep -q '^line 6Q$' "$repo/a.txt" && grep -q '^external$' "$repo/a.txt" && ok=1
check "external write to a clean file reloads the editor on the same line" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "Z" --external-write a.txt --wait-ms 1500 --dump-ax "$tmp/ax18.txt" --snapshot "$shots/edit-mode-conflict.png" --capture
ok=0
expect_log "dump-ax=" 30 && expect_ax "$tmp/ax18.txt" "id=diff.conflict.keepMine" && expect_ax "$tmp/ax18.txt" "id=diff.conflict.useDisk" \
  && expect_ax "$tmp/ax18.txt" "id=diff.conflict.cancel" && grep -q "glance: edit-conflict path=a.txt disk=changed" "$log" && ok=1
check "conflict: external write while dirty opens the conflict sheet" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\eZ' --external-write a.txt --answer keepMine --wait-ms 1000
ok=0
expect_log "edit-steps-done" 30 && grep -q "glance: edit-alert title=a.txt changed on disk. ids=diff.conflict.cancel,diff.conflict.keepMine,diff.conflict.useDisk" "$log" \
  && sed 's/^line 6$/line 6Z/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "conflict: Keep My Version writes my edits" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "Z" --external-write a.txt --answer useDisk --wait-ms 1000 --dump-ax "$tmp/ax19.txt"
ok=0
expect_log "dump-ax=" 30 && grep -q "glance: edit-discarded path=a.txt" "$log" && { cat "$tmp/a.ref"; echo external; } | cmp -s - "$repo/a.txt" \
  && ! expect_ax "$tmp/ax19.txt" "id=diff.dirty|id=changes.dirtyDot" && expect_ax "$tmp/ax19.txt" "id=diff.editor .*value=.*[\\]nexternal" && ok=1
check "conflict: Use Disk Version drops the edits and shows the disk text" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\eZ' --external-write a.txt --answer cancel --wait-ms 1000 --dump-ax "$tmp/ax20.txt" --capture --save --answer keepMine --wait-ms 800
ok=0
expect_log "edit-steps-done" 30 && grep -q "glance: edit-conflict-cancelled path=a.txt" "$log" && expect_ax "$tmp/ax20.txt" "id=diff.dirty" \
  && expect_ax "$tmp/ax20.txt" "id=diff.editor .*value=.*line 6Z" \
  && [ "$(grep -c "glance: edit-conflict path=a.txt" "$log")" = 2 ] && sed 's/^line 6$/line 6Z/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "conflict: Cancel keeps my text and save asks again" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\eZ' --external-write a.txt --save --answer cancel --wait-ms 800 --type "Y" --save --answer keepMine --wait-ms 800
ok=0
expect_log "edit-steps-done" 30 && [ "$(grep -c "glance: edit-saved" "$log")" = 1 ] && sed 's/^line 6$/line 6ZY/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "conflict: a cancelled conflict does not leave a pending second save" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\eZ' --external-delete a.txt --answer recreate --wait-ms 1000
ok=0
expect_log "edit-steps-done" 30 && grep -q "glance: edit-alert title=File was deleted ids=diff.deleted.discard,diff.deleted.recreate" "$log" \
  && sed 's/^line 6$/line 6Z/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "deleted: Recreate with My Edits writes the file back" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "Z" --external-delete a.txt --answer discard --wait-ms 1000
ok=0
expect_log "edit-steps-done" 30 && grep -q "glance: edit-discarded path=a.txt" "$log" && [ ! -e "$repo/a.txt" ] && ok=1
check "deleted: Discard Edits leaves the file deleted" "$ok"
stop

main_support="$support"
support="$tmp/support-full"
log="$support/glance.log"
mkdir -p "$support"
fresh_repo
run "$repo" --full-file --edit-line 14 --type '\eF' --save
expect_log "edit-saved" 20 || true
sed 's/^line 14$/line 14F/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1 || ok=0
check "full-file view: Edit at a line lands in the file" "$ok"
stop
support="$main_support"
log="$support/glance.log"

readonly_case() {
  local name="$1" path="$2" note="$3"
  shift 3
  file="$path"
  local ref="$tmp/ro.ref"
  if [ -f "$repo/$path" ]; then cp "$repo/$path" "$ref"; else rm -f "$ref"; fi
  run "$repo" --dump-ax "$tmp/ax-ro.txt" "$@"
  ok=0
  expect_log "dump-ax=" 20 && expect_ax "$tmp/ax-ro.txt" "id=diff.readOnlyNote .*$note" && ok=1
  check "read-only: $name shows the note" "$ok"
  if [ -f "$ref" ]; then cmp -s "$ref" "$repo/$path" && ok=1 || ok=0; else [ ! -e "$repo/$path" ] && ok=1 || ok=0; fi
  check "read-only: $name is not written" "$ok"
  stop
  unset file
}

fresh_repo
printf 'new\n' > "$repo/u.txt"
file=u.txt
run "$repo" --edit-line 1 --type '\ex' --save --dump-ax "$tmp/ax21.txt"
ok=0
expect_log "edit-saved" 20 && [ "$(cat "$repo/u.txt")" = newx ] && ok=1
check "read-only: untracked file is editable" "$ok"
expect_log "dump-ax=" 20 && ! expect_ax "$tmp/ax21.txt" "diff.readOnlyNote" && ok=1 || ok=0
check "read-only: editable file has no note" "$ok"
stop
unset file

fresh_repo
rm "$repo/b.txt"
readonly_case "deleted file" b.txt "file is deleted" --toggle-edit
ok=0
grep -q "glance: edit-refused reason=readonly" "$log" && grep -q "glance: readonly-note-flash" "$log" && ok=1
check "read-only: Edit File on a deleted file beeps and flashes the note" "$ok"

fresh_repo
printf '\000\001\002binary' > "$repo/bin.dat"
readonly_case "binary file" bin.dat "binary file"

fresh_repo
printf 'caf\351\n' > "$repo/l.txt"
readonly_case "latin-1 file" l.txt "file is not UTF-8" --toggle-edit
ok=0
grep -q "glance: edit-refused reason=readonly" "$log" && grep -q "glance: readonly-note-flash" "$log" && ! grep -q "reason=stale" "$log" && ok=1
check "read-only: Edit File on a latin-1 file beeps and flashes" "$ok"

fresh_repo
printf 'a\rb\nc\n' > "$repo/r.txt"
readonly_case "lone CR" r.txt "unusual line breaks" --toggle-edit

fresh_repo
git -C "$repo" mv b.txt c.txt
readonly_case "renamed without changes" c.txt "no content changes"

fresh_repo
: > "$repo/e.txt"
readonly_case "empty untracked file" e.txt "file is empty"

fresh_repo
ln -s b.txt "$repo/link.txt"
readonly_case "symlink" link.txt "file is a symlink"

fresh_repo
seq 1 20001 > "$repo/big.txt"
readonly_case "file over 20 000 lines" big.txt "too large to edit here"

fresh_repo
{ echo first; head -c 20001 /dev/zero | tr '\0' a; echo; } > "$repo/wide.txt"
readonly_case "line over 20 000 columns" wide.txt "line too long" --toggle-edit
ok=0
grep -q "glance: edit-refused reason=readonly" "$log" && ok=1
check "read-only: Edit File on a file with a very long line is refused" "$ok"

fresh_repo
git -C "$repo" commit -qam second
run "$repo" --tab history --dump-ax "$tmp/ax22.txt"
ok=0
expect_log "dump-ax=" 20 && ! expect_ax "$tmp/ax22.txt" "id=diff.save|id=diff.edit |diff.readOnlyNote" && ok=1
check "History has no Edit, no Save and no note" "$ok"
stop

fresh_repo
run "$repo" --edit-line 5 --type '\ex' --quit-after
ok=0
expect_log "edit-saved sha=" 30 && sleep 1.5 && ! app_alive && git -C "$repo" diff | grep -q '^+line fivex$' && ok=1
check "quit with edits saves the file first" "$ok"
stop

fresh_repo
run "$repo" --edit-line 5 --type '\ex' --close-window
ok=0
expect_log "edit-saved sha=" 30 && sleep 1.5 && ! app_alive && git -C "$repo" diff | grep -q '^+line fivex$' && ok=1
check "closing the window with edits saves the file first" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "Z" --external-write a.txt --quit-after --answer cancel --wait-ms 1500
ok=0
expect_log "edit-steps-done" 30 && grep -q "glance: edit-conflict-cancelled path=a.txt" "$log" && app_alive \
  && { cat "$tmp/a.ref"; echo external; } | cmp -s - "$repo/a.txt" && ok=1
check "conflict on quit, Cancel keeps the app running" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "x" --undo --dump-ax "$tmp/ax23.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: undo-done" "$log" && ! expect_ax "$tmp/ax23.txt" "id=diff.dirty" && expect_ax "$tmp/ax23.txt" "id=diff.editor .*value=.*line 6[\\]nline 7" && ok=1
check "undo: undo restores the text and the file is clean" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\ex' --undo --redo --save
ok=0
expect_log "edit-saved" 20 && grep -q "glance: redo-done" "$log" && sed 's/^line 6$/line 6x/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "undo: undo, redo, save writes the edit" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type 'a\nb' --undo --save
expect_log "edit-steps-done" 20 || true
cmp -s "$tmp/a.ref" "$repo/a.txt" && ok=1 || ok=0
check "undo: one undo removes a typed line break with its text" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\ex' --escape --toggle-edit --undo --dump-ax "$tmp/ax24.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: undo-done" "$log" && expect_ax "$tmp/ax24.txt" "id=diff.dirty" \
  && expect_ax "$tmp/ax24.txt" "id=diff.editor .*value=.*line 6[\\]nline 7" && sed 's/^line 6$/line 6x/' "$tmp/a.ref" | cmp -s - "$repo/a.txt" && ok=1
check "undo: history survives leaving and re-entering Edit" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\ex' --escape --edit-line 6 --type '\ey' --undo --dump-ax "$tmp/ax24b.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: undo-done" "$log" && expect_ax "$tmp/ax24b.txt" "id=diff.editor .*value=.*line 6x[\\]nline 7" && ok=1
check "undo: typing after re-entering Edit is a separate undo step" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "x" --save --wait-ms 800 --undo --dump-ax "$tmp/ax25.txt" --capture --save
ok=0
expect_log "edit-steps-done" 20 && grep -q "glance: undo-done" "$log" && expect_ax "$tmp/ax25.txt" "id=diff.dirty" \
  && [ "$(grep -c "glance: edit-saved" "$log")" = 2 ] && cmp -s "$tmp/a.ref" "$repo/a.txt" && ok=1
check "undo: history survives a save and undo makes the file dirty again" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type "x" --switch-file b.txt --wait-ms 800 --switch-file a.txt --wait-ms 800 --toggle-edit --undo
ok=0
expect_log "edit-steps-done" 30 && grep -q "glance: undo-empty" "$log" && ok=1
check "undo: switching the file clears the history" "$ok"
stop

fresh_repo
run "$repo" --dump-menu --dump-ax "$tmp/ax26.txt"
ok=0
expect_log "menu:   Open in Default App .*O" 20 && ! grep -E "menu:   Open in Default App.*disabled" "$log" > /dev/null && ok=1
check "Open in Default App is enabled on Changes" "$ok"
ok=0
expect_log "dump-ax=" 20 && expect_ax "$tmp/ax26.txt" "id=diff.openInEditor" && ok=1
check "the Open in editor button is on Changes" "$ok"
stop

fresh_repo
rm "$repo/b.txt"
file=b.txt
run "$repo" --dump-menu --dump-ax "$tmp/ax27.txt"
ok=0
expect_log "menu:   Open in Default App .*disabled" 20 && ok=1
check "Open in Default App is disabled on a deleted file" "$ok"
ok=0
expect_log "dump-ax=" 20 && ! expect_ax "$tmp/ax27.txt" "id=diff.openInEditor" && ok=1
check "no Open in editor button on a deleted file" "$ok"
stop
unset file

fresh_repo
run "$repo" --tab history --dump-menu --dump-ax "$tmp/ax28.txt"
ok=0
expect_log "menu:   Open in Default App .*disabled" 20 && ok=1
check "Open in Default App is disabled on History" "$ok"
ok=0
expect_log "dump-ax=" 20 && ! expect_ax "$tmp/ax28.txt" "id=diff.openInEditor" && ok=1
check "no Open in editor button on History" "$ok"
stop

fresh_repo
run "$repo" --log-open-external --edit-line 5 --type '\ex' --open-in-editor
ok=0
expect_log "open-external path=.*/a.txt" 30 && before "edit-saved" "open-external" && git -C "$repo" diff | grep -q '^+line fivex$' && ok=1
check "Open in editor saves first and then opens the file" "$ok"
stop

fresh_repo
run "$repo" --log-open-external --open-in-editor
ok=0
expect_log "open-external path=.*/a.txt" 30 && ! grep -q "glance: leave" "$log" && ! grep -q "glance: edit-saved" "$log" && ok=1
check "Open in editor on a clean file just opens it" "$ok"
stop

code=0
out="$("$app/Contents/MacOS/Glance" --self-test-format 2>&1)" || code=$?
check "format self-test passes" "$([ "$code" = 0 ] && [ "$out" = "format-self-test=ok" ] && echo 1 || echo 0)"

bom_repo() {
  rm -rf "${repo:?}"
  mkdir -p "$repo"
  git -C "$repo" init -q -b main
  git -C "$repo" config user.name test
  git -C "$repo" config user.email test@example.com
  { seq 1 14 | sed 's/^/n/'; printf '\357\273\277n15\n'; seq 16 20 | sed 's/^/n/'; } > "$repo/u.txt"
  git -C "$repo" add -A
  git -C "$repo" commit -q -m init
  sed -i '' 's/^n3$/N3/' "$repo/u.txt"
  cp "$repo/u.txt" "$tmp/u.ref"
}

file=u.txt
bom_repo
run "$repo" --edit-line 3 --type '\ey' --save
ok=0
expect_log "edit-saved" 20 && sed 's/^N3$/N3y/' "$tmp/u.ref" | cmp -s - "$repo/u.txt" && ok=1
check "a BOM in the middle of the file survives a save" "$ok"
stop
unset file

fresh_repo
printf 'line caf\303\251\n' > "$tmp/nfc.txt"
sed -i '' "s/^line five\$/$(cat "$tmp/nfc.txt")/" "$repo/a.txt"
run "$repo" --edit-line 5 --type "$(printf '\\e\\be\314\201')" --save
ok=0
expect_log "edit-saved" 20 && ! grep -q "glance: edit-save-skipped" "$log" \
  && [ "$(sed -n 5p "$repo/a.txt" | xxd -p)" = "$(printf 'line cafe\314\201\n' | xxd -p)" ] && ok=1
check "an NFC to NFD edit makes the file dirty and saves it" "$ok"
stop

fresh_repo
run "$repo" --edit-line 6 --type '\eZ\nnew' --wait-ms 600
ok=0
expect_log "edit-steps-done" 20 && sleep 0.5 && grep "glance: change-bars" "$log" | tail -1 | grep -qE "added=1 modified=3 deleted=0" && ok=1
check "change bars: an edit updates the bars against HEAD" "$ok"
stop

fresh_repo
git -C "$repo" mv a.txt moved.txt
file=moved.txt
run "$repo" --edit-line 6 --type '\eZ' --wait-ms 600
ok=0
expect_log "edit-steps-done" 20 && sleep 0.5 && grep "glance: change-bars" "$log" | tail -1 | grep -qE "added=1 modified=2 deleted=0" && ok=1
check "change bars: a renamed file is compared with its old path in HEAD" "$ok"
stop
unset file

fresh_repo
{ echo first; printf '    '; head -c 400 /dev/zero | tr '\0' a; echo; } > "$repo/indent.txt"
file=indent.txt
run "$repo" --edit-line 2 --type 'Q' --save
ok=0
expect_log "edit-saved" 20 && grep -q "glance: edit-caret line=2 column=5 visible=true" "$log" \
  && [ "$(sed -n 2p "$repo/indent.txt" | cut -c1-6)" = "    Qa" ] && ok=1
check "caret enters at the first non-blank character of a long line and is visible" "$ok"
stop
unset file

file=s.ts
fresh_repo
run "$repo" --edit-line 2 --type '\e /* c */\nlet q = "s" + `t${1}`\b' --check-highlight --edit-line 4 --type '\h\b' --check-highlight \
  --edit-line 1 --type '\e // 注释 😀 👍🏽\nconst s = "日本語 🎉" + `漢字 ${1}`' --check-highlight --edit-line 2 --type '/* 中文 🚀 */' --check-highlight
ok=0
expect_log "edit-steps-done" 20 && [ "$(grep -c "glance: edit-highlight-fresh=ok" "$log")" = 4 ] && ! grep -q "edit-highlight-fresh=fail" "$log" && ok=1
check "applied highlighting after edits, emoji and CJK included, equals a fresh parse" "$ok"
stop

fresh_repo
run "$repo" --edit-line 3 --find value --escape --type '\eQ' --escape --wait-ms 300 --dump-ax "$tmp/ax30.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: find-bar visible=true string=value" "$log" && grep -q "glance: key-event key=f responder=EditorTextView" "$log" \
  && [ "$(grep -c "glance: edit-mode=off" "$log")" = 1 ] && grep -q '^  // comment hereQ$' "$repo/s.ts" && grep -q "glance: edit-mode=off path=s.ts" "$log" \
  && ! expect_ax "$tmp/ax30.txt" "id=diff.editor" && ok=1
check "Cmd-F opens the find bar and Escape closes it before leaving Edit" "$ok"
stop

fresh_repo
run "$repo" --edit-line 3 --find value --snapshot "$shots/edit-find.png" --capture --find-next --escape --find-next --find-previous
ok=0
expect_log "edit-steps-done" 20 && grep -q "glance: find-bar visible=true string=value" "$log" \
  && grep -q "glance: find-selection from=4 line=2 length=5" "$log" && grep -q "glance: find-selection from=2 line=4 length=5" "$log" && ok=1
check "Cmd-G and Shift-Cmd-G move the selection between matches" "$ok"
ok=0
expect_log "snapshot=" 20 && [ -s "$shots/edit-find.png" ] && ok=1
check "screenshot of the find bar" "$ok"
stop

run "$repo" --dump-menu
ok=0
expect_log "menu:   Find" 20 && grep -qE "menu:     Find… .*F" "$log" && grep -qE "menu:     Find Next .*G" "$log" && grep -qE "menu:     Find Previous" "$log" \
  && ! grep -qE "menu:     Use Selection for Find .*E" "$log" && ok=1
check "Edit > Find has Find, Find Next and Find Previous" "$ok"
stop

file=s.ts
fresh_repo
cp "$repo/s.ts" "$tmp/s.ref"
run "$repo" --edit-line 2 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && grep -q "glance: key-event key=/ responder=EditorTextView" "$log" && grep -q "glance: comment-selection from=2 to=2 length=0" "$log" \
  && sed 's|^  const value|  // const value|' "$tmp/s.ref" | cmp -s - "$repo/s.ts" && ok=1
check "Cmd-/ comments the caret's line at its indentation" "$ok"
stop

fresh_repo
run "$repo" --edit-line 1 --select-lines 2-4 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && grep -q "glance: comment-selection from=2 to=5" "$log" \
  && sed -E '2,4s|^  |  // |' "$tmp/s.ref" | cmp -s - "$repo/s.ts" && ok=1
check "Cmd-/ on mixed lines comments every line and keeps the selection over them" "$ok"
stop

fresh_repo
run "$repo" --edit-line 1 --select-lines 2-4 --toggle-comment --toggle-comment --edit-line 3 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && [ "$(grep -c "glance: comment-selection from=2 to=5" "$log")" = 2 ] \
  && sed 's|^  // comment here|  comment here|' "$tmp/s.ref" | cmp -s - "$repo/s.ts" && ok=1
check "Cmd-/ twice restores the lines and uncomments a commented line" "$ok"
stop

fresh_repo
run "$repo" --edit-line 2 --type '\eX' --toggle-comment --undo --save
ok=0
expect_log "edit-saved" 20 && grep -q "glance: undo-done" "$log" \
  && sed 's|^\(  const value.*\)$|\1X|' "$tmp/s.ref" | cmp -s - "$repo/s.ts" && ok=1
check "one undo takes back the whole comment toggle" "$ok"
stop

fresh_repo
printf 'def f():\n    a = 1\n\n        b = 2\n    return a\n' > "$repo/x.py"
git -C "$repo" add x.py
git -C "$repo" commit -q -m py
printf '# tail\n' >> "$repo/x.py"
file=x.py
run "$repo" --edit-line 1 --select-lines 2-4 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 \
  && printf 'def f():\n    # a = 1\n\n    #     b = 2\n    return a\n# tail\n' | cmp -s - "$repo/x.py" && ok=1
check "Cmd-/ skips blank lines and uses # at the smallest indentation in Python" "$ok"
stop
run "$repo" --edit-line 1 --select-lines 2-4 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 \
  && printf 'def f():\n    a = 1\n\n        b = 2\n    return a\n# tail\n' | cmp -s - "$repo/x.py" && ok=1
check "Cmd-/ uncomments the Python lines back" "$ok"
stop

fresh_repo
printf 'a {\n  color: red;\n}\n' > "$repo/s.css"
git -C "$repo" add s.css
git -C "$repo" commit -q -m css
printf 'b {}\n' >> "$repo/s.css"
file=s.css
run "$repo" --edit-line 1 --select-lines 1-3 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf '/* a {\n  color: red;\n} */\nb {}\n' | cmp -s - "$repo/s.css" && ok=1
check "Cmd-/ wraps CSS lines in a block comment" "$ok"
stop
run "$repo" --edit-line 1 --select-lines 1-3 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf 'a {\n  color: red;\n}\nb {}\n' | cmp -s - "$repo/s.css" && ok=1
check "Cmd-/ unwraps the CSS block comment" "$ok"
stop

css_repo() {
  fresh_repo
  printf '/* header */\n.a { color: red; } /* note */\nb {}\n' > "$repo/t.css"
  git -C "$repo" add t.css
  git -C "$repo" commit -q -m css2
  printf 'c {}\n' >> "$repo/t.css"
}

file=t.css
css_repo
run "$repo" --edit-line 1 --select-lines 1-2 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf '/* /* header */\n.a { color: red; } /* note */ */\nb {}\nc {}\n' | cmp -s - "$repo/t.css" && ok=1
check "Cmd-/ wraps CSS lines that already hold separate block comments" "$ok"
stop
css_repo
run "$repo" --edit-line 1 --select-lines 2-2 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf '/* header */\n/* .a { color: red; } /* note */ */\nb {}\nc {}\n' | cmp -s - "$repo/t.css" && ok=1
check "Cmd-/ wraps a CSS line that only ends with a comment" "$ok"
stop
css_repo
run "$repo" --edit-line 1 --select-lines 1-1 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf 'header\n.a { color: red; } /* note */\nb {}\nc {}\n' | cmp -s - "$repo/t.css" && ok=1
check "Cmd-/ unwraps a CSS line that is one whole comment" "$ok"
stop

fresh_repo
printf '#!/bin/bash\necho a\n# note\n' > "$repo/x.sh"
git -C "$repo" add x.sh
git -C "$repo" commit -q -m sh
printf 'echo z\n' >> "$repo/x.sh"
file=x.sh
run "$repo" --edit-line 1 --select-lines 1-3 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf '#!/bin/bash\n# echo a\n# # note\necho z\n' | cmp -s - "$repo/x.sh" && ok=1
check "Cmd-/ leaves a shebang line alone and comments the rest" "$ok"
stop
run "$repo" --edit-line 1 --select-lines 1-3 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf '#!/bin/bash\necho a\n# note\necho z\n' | cmp -s - "$repo/x.sh" && ok=1
check "Cmd-/ uncomments the lines below a shebang" "$ok"
stop

fresh_repo
printf 'a();\r\n  b();\r\nc();\r\n' > "$repo/c.ts"
git -C "$repo" add c.ts
git -C "$repo" commit -q -m crlf
printf 'd();\r\n' >> "$repo/c.ts"
file=c.ts
run "$repo" --edit-line 1 --select-lines 1-2 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf '// a();\r\n//   b();\r\nc();\r\nd();\r\n' | cmp -s - "$repo/c.ts" && ok=1
check "Cmd-/ in a CRLF file keeps every line break byte for byte" "$ok"
stop
run "$repo" --edit-line 1 --select-lines 1-2 --toggle-comment --save
ok=0
expect_log "edit-saved" 20 && printf 'a();\r\n  b();\r\nc();\r\nd();\r\n' | cmp -s - "$repo/c.ts" && ok=1
check "Cmd-/ twice in a CRLF file restores the bytes" "$ok"
stop

fresh_repo
printf '{\n  "a": 1\n}\n' > "$repo/d.json"
git -C "$repo" add d.json
git -C "$repo" commit -q -m json
printf '{\n  "a": 2\n}\n' > "$repo/d.json"
file=d.json
run "$repo" --edit-line 2 --toggle-comment --dump-menu
ok=0
expect_log "menu:   Toggle Comment" 20 && grep -qE "menu:   Toggle Comment +⌘/ +\(disabled\)" "$log" && ok=1
check "Edit > Toggle Comment is disabled for a JSON file in Edit mode" "$ok"
stop
file=s.ts
fresh_repo
run "$repo" --edit-line 2 --toggle-comment --dump-menu
ok=0
expect_log "menu:   Toggle Comment" 20 && ! grep -qE "menu:   Toggle Comment.*\(disabled\)" "$log" && ok=1
check "Edit > Toggle Comment is enabled for a TypeScript file in Edit mode" "$ok"
stop

run "$repo" --edit-line 2 --find value --toggle-comment --undo
ok=0
expect_log "edit-steps-done" 20 && grep -q "glance: find-bar visible=true string=value" "$log" && ! grep -q "glance: key-event key=/ responder=EditorTextView" "$log" \
  && grep -q "glance: undo-empty" "$log" && ok=1
check "Cmd-/ with focus in the find bar leaves the document alone" "$ok"
stop

file=s.ts
fresh_repo
run "$repo" --dump-menu
ok=0
expect_log "menu:   Toggle Comment" 20 && grep -qE "menu:   Toggle Comment +⌘/ +\(disabled\)" "$log" && ok=1
check "Edit > Toggle Comment with Cmd-/ is in the menu and disabled outside Edit" "$ok"
stop

fresh_repo
run "$repo" --edit-line 1 --select value@2 --find-key --snapshot "$shots/edit-find-selection.png" --capture
ok=0
expect_log "edit-steps-done" 20 && grep -q "glance: key-event key=f responder=EditorTextView" "$log" \
  && grep -q "glance: find-bar visible=true string=value line=4 length=5 matches=2$" "$log" && ok=1
check "Cmd-F with a selection searches for it at once: string, match count and the selected second match kept" "$ok"
stop

fresh_repo
run "$repo" --edit-line 1 --find comment --escape --select-lines 2-3 --find-key --escape --edit-line 4 --find-key
ok=0
expect_log "edit-steps-done" 20 && [ "$(grep -c "glance: find-bar visible=true string=comment" "$log")" = 3 ] && ok=1
check "Cmd-F keeps the search string with a multi-line selection or no selection" "$ok"
stop

unset file
fresh_repo
many="$(printf '\\n%.0s' $(seq 1 350))"
run "$repo" --edit-line 5 --type '\e\n' --check-gutter --wait-ms 400 --check-gutter --type '\b' --check-gutter --wait-ms 400 --check-gutter \
  --type "$many" --wait-ms 300 --undo --check-gutter
ok=0
if expect_log "edit-steps-done" 60; then
  numbers="$(grep -oE 'gutter-numbers=[a-z]+ first=[0-9]+ last=[0-9]+ rolling=[0-9]+' "$log" | sed -E 's/gutter-numbers=//; s/ first=[0-9]+//; s/rolling=[1-9][0-9]*/rolling/' | tr '\n' '|')"
  [ "$numbers" = "ok last=23 rolling|ok last=23 rolling=0|ok last=22 rolling|ok last=22 rolling=0|ok last=22 rolling=0|" ] \
    && grep -q "glance: gutter-roll line=6 delta=1" "$log" && grep -q "glance: gutter-roll line=5 delta=-1" "$log" \
    && ! grep -q "glance: gutter-roll line=[0-9]* delta=-350" "$log" && ok=1
fi
check "line numbers are right at once after Enter and Backspace, roll below the edit and jump on a huge undo" "$ok"
stop

fresh_repo
seq 1 400 | sed 's/^/row /' > "$repo/long.txt"
git -C "$repo" add long.txt
git -C "$repo" commit -q -m long
seq 1 401 | sed 's/^/row /' > "$repo/long.txt"
file=long.txt
run "$repo" --edit-line 1 --check-gutter --edit-line 300 --check-gutter --wait-ms 300 --check-gutter
ok=0
expect_log "edit-steps-done" 30 && [ "$(grep -c 'gutter-numbers=ok' "$log")" = 3 ] && ! grep -q "glance: gutter-roll" "$log" && ok=1
check "line numbers do not roll when a file opens or scrolls" "$ok"
stop

run "$repo" --edit-line 5 --type-gap-ms 30 --type '\n\n\n\n\n\n\n\n\n\n' --check-gutter --wait-ms 400 --check-gutter
ok=0
if expect_log "edit-steps-done" 60; then
  numbers="$(grep -oE 'gutter-numbers=[a-z]+ first=[0-9]+ last=[0-9]+ rolling=[0-9]+' "$log" | sed -E 's/ first=[0-9]+//' | tr '\n' '|')"
  [ "$(grep -c 'gutter-numbers=ok' "$log")" = 2 ] && ! grep -q 'rolling=[1-9]' "$log" && [ "$(grep -c 'glance: gutter-roll' "$log")" = 1 ] && ok=1
  [ "$ok" = 1 ] || echo "$numbers"
fi
check "a burst of Enter keys rolls once at most and ends with the right numbers and no stuck roll" "$ok"
stop
unset file

for mode in light dark; do
  fresh_repo
  run "$repo" --appearance "$mode" --edit-line 5 --type '\e\n' --snapshot "$shots/edit-roll-$mode.png" --capture
  ok=0
  expect_log "snapshot=" 20 && [ -s "$shots/edit-roll-$mode.png" ] && grep -q "glance: gutter-roll line=6 delta=1" "$log" && ok=1
  check "screenshot of line numbers rolling in $mode" "$ok"
  stop
done

file=s.ts
for mode in light dark; do
  fresh_repo
  run "$repo" --appearance "$mode" --edit-line 3 --type '\e\nconst more = "x"' --wait-ms 600 --snapshot "$shots/edit-mode-$mode.png" --capture
  ok=0
  expect_log "snapshot=" 20 && [ -s "$shots/edit-mode-$mode.png" ] && grep -q "glance: change-bars" "$log" && ok=1
  check "screenshot of Edit mode in $mode" "$ok"
  stop
done
unset file

fresh_repo
sed 's/^line 6$/line 6x/' "$tmp/a.ref" > "$tmp/a.want"
xattr -w org.test.k v "$repo/a.txt"
chmod +a "staff allow read" "$repo/a.txt"
acl="$(ls -le "$repo/a.txt" | tail -n +2)"
chmod 555 "$repo"
inode="$(stat -f %i "$repo/a.txt")"
run "$repo" --edit-line 6 --type '\ex' --save
ok=0
expect_log "edit-saved" 20 && ok=1
stop
writable_repo
[ "$ok" = 1 ] && [ "$(stat -f %i "$repo/a.txt")" = "$inode" ] && cmp -s "$tmp/a.want" "$repo/a.txt" \
  && [ "$(xattr -p org.test.k "$repo/a.txt")" = v ] && [ -n "$acl" ] && [ "$(ls -le "$repo/a.txt" | tail -n +2)" = "$acl" ] || ok=0
check "save in a read-only folder writes the file in place and keeps xattr and ACL" "$ok"

fresh_repo
chmod 444 "$repo/a.txt"
inode="$(stat -f %i "$repo/a.txt")"
run "$repo" --edit-line 6 --type '\ex' --escape --answer stay --wait-ms 500
ok=0
expect_log "edit-alert title=Couldn't save a.txt" 20 && ok=1
stop
[ "$ok" = 1 ] && [ "$(stat -f %i "$repo/a.txt")" = "$inode" ] && cmp -s "$tmp/a.ref" "$repo/a.txt" && ! grep -q "glance: edit-saved" "$log" || ok=0
check "save of a read-only file in a writable folder fails and leaves the file" "$ok"
writable_repo

fresh_repo
sed 's/^line 6$/line 6x/' "$tmp/a.ref" > "$tmp/a.want"
xattr -w org.test.k v "$repo/a.txt"
chmod +a "staff allow read" "$repo/a.txt"
inode="$(stat -f %i "$repo/a.txt")"
acl="$(ls -le "$repo/a.txt" | tail -n +2)"
run "$repo" --edit-line 6 --type '\ex' --save
ok=0
expect_log "edit-saved" 20 && ok=1
stop
[ "$ok" = 1 ] && [ "$(stat -f %i "$repo/a.txt")" != "$inode" ] && [ "$(xattr -p org.test.k "$repo/a.txt")" = v ] \
  && [ -n "$acl" ] && [ "$(ls -le "$repo/a.txt" | tail -n +2)" = "$acl" ] && cmp -s "$tmp/a.want" "$repo/a.txt" || ok=0
check "atomic save keeps the xattr and the ACL on the new file" "$ok"

echo "front after: $(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
ok=1
grep -q -- "--support-dir $tmp" "$front_log" 2>/dev/null && ok=0
check "a test instance never became the frontmost app" "$ok"

[ "$fail" = 0 ] && echo "test-edit: all passed" || echo "test-edit: failures"
exit "$fail"
