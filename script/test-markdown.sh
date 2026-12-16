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
    *) echo "usage: script/test-markdown.sh [--no-build] [--shots <dir>]" >&2; exit 2 ;;
  esac
  shift
done

if [ "$build" = 1 ]; then
  bash "$root/script/build-app.sh" > /dev/null
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/test-markdown.XXXXXX")"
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

expect_log() {
  local pattern="$1" deadline=$((SECONDS + ${2:-20}))
  while [ "$SECONDS" -lt "$deadline" ]; do
    grep -qE "glance: $pattern" "$log" 2>/dev/null && return 0
    sleep 0.3
  done
  return 1
}

stop() {
  if [ "${launched:-0}" = 1 ]; then
    wait_app_pid "$support" || fail=1
  fi
  launched=0
  stop_app "$support"
  sleep 0.5
}

write_fixture() {
  cat > "$1" <<'MD'
# Heading one
Plain **bold** and *italic* and ~~strike~~ and `code` and [link](https://example.com/page) here

## Second heading
- bullet one
- bullet two
1. numbered one
2. numbered two
- [ ] open task
- [x] done task
> quoted text

```swift
let answer = 42
print("hi")
```

| Name | Value |
| --- | --- |
| a | 1 |
| longer name | 22 |

---
Last paragraph.
MD
}

doc="$tmp/note.md"
write_fixture "$doc"
want="$(shasum -a 256 "$doc" | cut -d' ' -f1)"

for theme in light dark; do
  launch --edit "$doc:1" --appearance "$theme" --snapshot "$shots/markdown-heading-$theme.png"
  ok=0
  expect_log "quick-markdown live=1" 30 && expect_log "snapshot=" 30 && [ -s "$shots/markdown-heading-$theme.png" ] && ok=1
  check "$theme: the window opens live and the caret-on-heading snapshot is written" "$ok"
  stop
  launch --edit "$doc:2" --appearance "$theme" --snapshot "$shots/markdown-inline-$theme.png"
  ok=0
  expect_log "snapshot=" 30 && [ -s "$shots/markdown-inline-$theme.png" ] && ok=1
  check "$theme: the caret-on-inline-styles snapshot is written" "$ok"
  stop
done

launch --edit "$doc:2" --type '\e' --wait-ms 200 --type '\h' --wait-ms 200 --type '\e' --wait-ms 300
expect_log "edit-steps-done" 30 || true
ok=0
[ "$(shasum -a 256 "$doc" | cut -d' ' -f1)" = "$want" ] && ok=1
check "the file bytes are unchanged after open and caret moves" "$ok"
stop

launch --edit "$doc:1" --click-task 9 --dump-text "$tmp/toggled.txt" --undo --dump-text "$tmp/undone.txt" --wait-ms 200
ok=0
expect_log "click-task line=9 toggled=true" 30 && expect_log "edit-steps-done" 30 \
  && grep -qx -- '- \[x\] open task' "$tmp/toggled.txt" && cmp -s "$tmp/undone.txt" "$doc" && ok=1
check "a checkbox click toggles [ ] to [x] and undo restores the text" "$ok"
stop

sed '9s/\[ \]/[x]/' "$doc" > "$tmp/toggled.md"
launch --edit "$doc:1" --click-task 9 --save --wait-ms 300
ok=0
expect_log "edit-saved" 30 && expect_log "edit-steps-done" 30 && cmp -s "$doc" "$tmp/toggled.md" && ok=1
check "the toggled checkbox is saved to the file and nothing else changes" "$ok"
stop
write_fixture "$doc"

launch --edit "$doc:5" --appearance light --type 'Z' --wait-ms 200 --toggle-markdown --capture-to "$shots/markdown-source-light" --dump-text "$tmp/source.txt" --toggle-markdown --capture-to "$shots/markdown-toggle-back-light" --dump-text "$tmp/back.txt" --undo --dump-text "$tmp/reverted.txt" --wait-ms 200
ok=0
expect_log "quick-markdown live=0 line=5" 30 && expect_log "quick-markdown live=1 line=5" 30 && expect_log "edit-steps-done" 30 \
  && [ -s "$shots/markdown-source-light.png" ] && [ -s "$shots/markdown-toggle-back-light.png" ] \
  && cmp -s "$tmp/source.txt" "$tmp/back.txt" && cmp -s "$tmp/reverted.txt" "$doc" && ! cmp -s "$tmp/back.txt" "$doc" && ok=1
check "the Markdown source toggle switches live=0 and back live=1 with the caret on the same line, keeps the typed edit, and undo reverts it" "$ok"
ok=0
[ "$(shasum -a 256 "$doc" | cut -d' ' -f1)" = "$want" ] && ok=1
check "the file on disk is unchanged by the toggle and the edits until saved" "$ok"
stop

repo="$tmp/repo"
mkdir -p "$repo"
git -C "$repo" init -q -b main
git -C "$repo" config user.name test
git -C "$repo" config user.email test@example.com
write_fixture "$repo/note.md"
git -C "$repo" add -A
git -C "$repo" commit -q -m init
printf 'extra line\n' >> "$repo/note.md"
launch --repo "$repo" --tab changes --file note.md --edit-line 2 --type x --wait-ms 300
ok=0
expect_log "edit-mode=on path=note.md" 30 && expect_log "edit-start-ms=.* markdown=false" 30 && expect_log "edit-steps-done" 30 \
  && ! grep -q "glance: quick-markdown live=1" "$log" && ok=1
check "the repository window Edit mode keeps .md as code" "$ok"
stop

md_case() {
  local name="$1" line="$2" orig="$3" want="$4"
  shift 4
  printf '%s' "$orig" > "$tmp/case.md"
  printf '%s' "$orig" > "$tmp/case.orig"
  printf '%s' "$want" > "$tmp/case.want"
  rm -f "$tmp/case.undone"
  launch --edit "$tmp/case.md:$line" "$@" --save --wait-ms 300 --undo --dump-text "$tmp/case.undone" --wait-ms 200
  local ok=0
  expect_log "edit-steps-done" 30 && cmp -s "$tmp/case.md" "$tmp/case.want" && cmp -s "$tmp/case.undone" "$tmp/case.orig" && ok=1
  check "$name" "$ok"
  stop
}

md_case "Enter continues a bullet, a numbered item, a task and a quote" 1 \
  $'- a\n' $'- a\n- \n' --type '\e\n'
md_case "Enter continues a task with an open checkbox" 1 \
  $'- [x] done\n' $'- [x] done\n- [ ] \n' --type '\e\n'
md_case "Enter continues a quote" 1 \
  $'> said\n' $'> said\n> \n' --type '\e\n'
md_case "Enter on an empty item removes the marker" 2 \
  $'- a\n- \n' $'- a\n\n' --type '\e\n'
md_case "Tab indents a single list item" 2 \
  $'- a\n- b\n' $'- a\n  - b\n' --type '\t'
md_case "Shift-Tab outdents a single list item" 2 \
  $'- a\n  - b\n' $'- a\n- b\n' --type '\u'
md_case "Tab with a multi-line selection indents every selected list line in one undo step" 1 \
  $'- a\n- b\n1. c\ntext\n- d\n' $'- a\n  - b\n   1. c\ntext\n- d\n' --select-lines 2-3 --type '\t'
md_case "Shift-Tab with a multi-line selection outdents every selected list line in one undo step" 1 \
  $'- a\n  - b\n   1. c\n- d\n' $'- a\n- b\n1. c\n- d\n' --select-lines 2-3 --type '\u'
md_case "Enter with a selection inside a bullet replaces it and continues the list" 1 \
  $'- alpha beta gamma\n' $'- alpha \n-  gamma\n' --select beta --type '\n'
md_case "Enter with a selection inside a numbered item replaces it and continues the list" 1 \
  $'1. alpha beta gamma\n2. next\n' $'1. alpha \n2.  gamma\n3. next\n' --select beta --type '\n'
md_case "Enter in a numbered list renumbers the items below" 2 \
  $'1. a\n2. b\n3. c\n4. d\n' $'1. a\n2. b\n3. \n4. c\n5. d\n' --type '\e\n'
md_case "Enter keeps the first number of a list that does not start at one" 1 \
  $'5. a\n6. b\n' $'5. a\n6. \n7. b\n' --type '\e\n'
md_case "Enter renumbers only the list at the same indent level" 1 \
  $'1. a\n  1. n1\n  2. n2\n2. b\n\n1. other\n' $'1. a\n2. \n  1. n1\n  2. n2\n3. b\n\n1. other\n' --type '\e\n'
md_case "deleting a numbered item as a selected line renumbers the items below" 1 \
  $'1. a\n2. b\n3. c\n4. d\n\n7. far\n' $'1. a\n2. c\n3. d\n\n7. far\n' --select-lines 2-2 --type '\b'
md_case "deleting through a line break with backspace renumbers the list" 1 \
  $'1. a\n2. b\n3. c\n4. d\n' $'1. a\n2. b\n3. d\n' --select $'\n3. c' --type '\b'
md_case "Enter in a fenced block keeps the indentation and does not continue a list marker" 2 \
  $'```\n  - x\n```\n' $'```\n  - x\n  \n```\n' --type '\e\n'
md_case "Enter in a fenced block does not continue a quote or a number" 2 \
  $'```\n> q\n```\n' $'```\n> q\n\n```\n' --type '\e\n'
md_case "Enter after a closed fenced block continues the list again" 4 \
  $'```\nc\n```\n- a\n' $'```\nc\n```\n- a\n- \n' --type '\e\n'
md_case "Tab in a fenced block inserts a plain tab instead of indenting a list-looking line" 2 \
  $'```\n- x\n```\n' $'```\n\t- x\n```\n' --type '\t'

launch --edit "$doc" --check-menu --toggle-markdown --check-menu --toggle-markdown
ok=0
expect_log "menu-toggle-markdown enabled=1 title=Show Markdown Source" 30 \
  && expect_log "menu-toggle-markdown enabled=1 title=Show Formatted Markdown" 30 && expect_log "edit-steps-done" 30 && ok=1
check "the Markdown toggle menu item is enabled for a quick-edit .md window and its title follows the view" "$ok"
stop

printf 'plain\n' > "$tmp/plain.txt"
launch --edit "$doc" --edit "$tmp/plain.txt" --target plain.txt --check-menu
ok=0
expect_log "menu-toggle-markdown enabled=0" 30 && expect_log "edit-steps-done" 30 && ok=1
check "the Markdown toggle menu item is disabled for a non-.md quick-edit window" "$ok"
stop

launch --repo "$repo" --tab changes --check-menu
ok=0
expect_log "menu-toggle-markdown enabled=0" 30 && expect_log "edit-steps-done" 30 && ok=1
check "the Markdown toggle menu item is disabled for the repository window" "$ok"
stop

mkdir -p "$tmp/sub"
printf '# Plan\n' > "$tmp/plan.md"
printf '# Other\n' > "$tmp/other.md"
cat > "$tmp/links.md" <<'MD'
# Links
[inline](https://example.com/page "title")
<https://auto.example/p>
<me@mail.example>
[full][ref]
[collapsed][]
[shortcut]
[plan](plan.md)
[up](sub/../other.md#top)
[missing](nope.md)

[ref]: https://ref.example/full
[collapsed]: https://ref.example/collapsed
[shortcut]: https://ref.example/short
MD

launch --edit "$tmp/links.md:1" --click-link 2 --click-link 3 --click-link 4 --click-link 5 --click-link 6 --click-link 7 --wait-ms 200
ok=0
expect_log "md-link-open kind=url target=https://example.com/page$" 30 \
  && expect_log "md-link-open kind=url target=https://auto.example/p$" 30 \
  && expect_log "md-link-open kind=url target=mailto:me@mail.example$" 30 \
  && expect_log "md-link-open kind=url target=https://ref.example/full$" 30 \
  && expect_log "md-link-open kind=url target=https://ref.example/collapsed$" 30 \
  && expect_log "md-link-open kind=url target=https://ref.example/short$" 30 \
  && expect_log "edit-steps-done" 30 && ok=1
check "command-click opens inline, auto, email, full, collapsed and shortcut reference links" "$ok"
stop

launch --edit "$tmp/links.md:1" --click-link 8 --wait-ms 500
ok=0
expect_log "md-link-open kind=file target=$tmp/plan.md$" 30 && expect_log "edit-steps-done" 30 \
  && [ "$(grep -c 'glance: quick-markdown live=1' "$log")" -ge 2 ] && ok=1
check "command-click on a relative .md link opens it in a second quick-edit window" "$ok"
stop

launch --edit "$tmp/links.md:1" --click-link 9 --wait-ms 500
ok=0
expect_log "md-link-open kind=file target=$tmp/other.md$" 30 && expect_log "edit-steps-done" 30 \
  && [ "$(grep -c 'glance: quick-markdown live=1' "$log")" -ge 2 ] && ok=1
check "command-click on a link with a folder hop and an anchor resolves against the file's folder" "$ok"
stop

launch --edit "$tmp/links.md:1" --click-link 10 --wait-ms 300
ok=0
expect_log "md-link-open kind=file target=$tmp/nope.md$" 30 && expect_log "quick-edit: refused path=$tmp/nope.md reason=missing" 30 \
  && expect_log "edit-steps-done" 30 && [ ! -e "$tmp/nope.md" ] && ok=1
check "command-click on a link to a missing file shows the refusal notice and creates nothing" "$ok"
stop

cat > "$tmp/wrap.md" <<'MD'
# Wrapping
- A long bullet item that keeps going and going so that it wraps onto several lines in the quick edit window, and the wrapped lines must start under the text of the item and not under the bullet
1. A long numbered item that keeps going and going so that it wraps onto several lines in the quick edit window, and the wrapped lines must start under the item text
- [ ] A long task item that keeps going and going so that it wraps onto several lines in the quick edit window, and the wrapped lines must start under the task text
  - A nested bullet that is also long enough to wrap onto a second line in the quick edit window, and its wrapped line must start under the nested text and not under the nested bullet

> A long quote that keeps going and going so that it wraps onto several lines in the quick edit window and stays indented
> > A nested quote that also keeps going and going so that it wraps onto several lines in the quick edit window
MD
launch --edit "$tmp/wrap.md:1" --appearance light --snapshot "$shots/markdown-wrap-light.png" --dump-style "$tmp/wrap.style"
ok=0
expect_log "snapshot=" 30 && expect_log "edit-steps-done" 30 && [ -s "$shots/markdown-wrap-light.png" ] \
  && [ "$(awk '$1 >= 6 {print $6}' "$tmp/wrap.style" | paste -sd, -)" = "quote=0,quote=1,quote=2" ] && ok=1
check "the wrapped list items, task and nested quote snapshot is written" "$ok"
stop

md_case "Tab inside a nested fence does not indent a list-looking line" 3 \
  $'````md\n```\n- x\n```\n````\n' $'````md\n```\n\t- x\n```\n````\n' --type '\t'
md_case "Enter inside a nested fence does not continue a list" 3 \
  $'````md\n```\n- x\n```\n````\n' $'````md\n```\n- x\n\n```\n````\n' --type '\e\n'
md_case "Shift-Tab removes one tab of a tab indent and not both" 2 \
  $'- a\n\t\t- b\n' $'- a\n\t- b\n' --type '\u'

for n in $(seq 1 24); do printf 'paragraph %s of the fence test\n' "$n"; done > "$tmp/fence.md"
launch --edit "$tmp/fence.md:1" --burst '```\nx' --dump-style "$tmp/fence.style"
ok=0
expect_log "edit-steps-done" 30 && [ "$(awk '$1 >= 2' "$tmp/fence.style" | wc -l)" -ge 10 ] \
  && [ "$(awk '$1 >= 2 && $4 == "code=1" && $5 == "stale=0"' "$tmp/fence.style" | wc -l)" = "$(awk '$1 >= 2' "$tmp/fence.style" | wc -l)" ] && ok=1
check "rapid edits after opening a fence leave every visible line below with the code block style" "$ok"
stop

printf '**bold** text\nplain second line\n' > "$tmp/undo.md"
launch --edit "$tmp/undo.md:1" --select '**bold**' --type '\b' --toggle-markdown --undo --dump-style "$tmp/undo.style"
ok=0
expect_log "edit-steps-done" 30 && [ -n "$(awk '$1 == 1 {print $2 $3}' "$tmp/undo.style")" ] \
  && [ "$(awk '$1 == 1 {print $2 $3}' "$tmp/undo.style")" = "$(awk '$1 == 2 {print $2 $3}' "$tmp/undo.style")" ] && ok=1
check "undo in source mode restores deleted bold text with the source font" "$ok"
stop

printf '# Self\n[me](selflink.md)\n[sub](selflink.md#self)\n' > "$tmp/selflink.md"
launch --edit "$tmp/selflink.md:1" --click-link 2 --wait-ms 300
ok=0
expect_log "md-link-open kind=file target=$tmp/selflink.md$" 30 && expect_log "quick-edit: reuse path=$tmp/selflink.md" 30 \
  && expect_log "edit-steps-done" 30 && [ "$(grep -c 'glance: quick-markdown live=1' "$log")" = 1 ] && ok=1
check "command-click on a link to the file that is already open brings its window front and opens no second one" "$ok"
stop

launch --edit "$tmp/selflink.md" --edit "$tmp/selflink.md:3" --wait-ms 300
ok=0
expect_log "quick-edit: reuse path=$tmp/selflink.md line=3" 30 && expect_log "edit-caret line=3" 30 && expect_log "edit-steps-done" 30 \
  && [ "$(grep -c 'glance: quick-markdown live=1' "$log")" = 1 ] && ok=1
check "opening the same file twice reuses its window and jumps to the requested line" "$ok"
stop

printf '# Plan\ntext\n## Step 3\nmore\n## Step 3\nend\n' > "$tmp/plan2.md"
printf '# Anchors\n[to plan](plan2.md#step-3)\n[local](#second-part)\n[dup](plan2.md#step-3-1)\n\ntext\n\n## Second part\nend\n' > "$tmp/anchors.md"
launch --edit "$tmp/anchors.md:1" --click-link 3 --wait-ms 300
ok=0
expect_log "md-link-open kind=anchor target=second-part line=8" 30 && expect_log "edit-caret line=8" 30 && expect_log "edit-steps-done" 30 \
  && [ "$(grep -c 'glance: quick-markdown live=1' "$log")" = 1 ] && ok=1
check "command-click on a bare #anchor link scrolls the current window to its heading" "$ok"
stop
launch --edit "$tmp/anchors.md:1" --click-link 2 --wait-ms 300
ok=0
expect_log "md-link-open kind=file target=$tmp/plan2.md$" 30 && expect_log "edit-caret line=3" 30 && expect_log "edit-steps-done" 30 && ok=1
check "command-click on file.md#anchor opens the file at the heading with that slug" "$ok"
stop
launch --edit "$tmp/anchors.md:1" --click-link 4 --wait-ms 300
ok=0
expect_log "md-link-open kind=file target=$tmp/plan2.md$" 30 && expect_log "edit-caret line=5" 30 && expect_log "edit-steps-done" 30 && ok=1
check "a repeated heading gets the -1 suffix slug" "$ok"
stop

printf '# Plan\r\ntext\r\n## Step 3\r\nmore\r\n## Step 3\r\nend\r\n' > "$tmp/plan-crlf.md"
printf '# CRLF\n[first](plan-crlf.md#step-3)\n[second](plan-crlf.md#step-3-1)\n' > "$tmp/crlf-links.md"
launch --edit "$tmp/crlf-links.md:1" --click-link 2 --wait-ms 300
ok=0
expect_log "md-link-open kind=file target=$tmp/plan-crlf.md$" 30 && expect_log "edit-caret line=3" 30 && expect_log "edit-steps-done" 30 && ok=1
check "an anchor link into a CRLF file finds the heading line" "$ok"
stop
launch --edit "$tmp/crlf-links.md:1" --click-link 3 --wait-ms 300
ok=0
expect_log "md-link-open kind=file target=$tmp/plan-crlf.md$" 30 && expect_log "edit-caret line=5" 30 && expect_log "edit-steps-done" 30 && ok=1
check "a repeated heading in a CRLF file gets the -1 suffix slug" "$ok"
stop

printf 'Setext one\n==========\n\ntext\n\n> ## Quoted head\n\n- item\n\n  ### Listed head\n\nSetext two\n---\n' > "$tmp/rich.md"
printf '# Rich\n[a](rich.md#setext-one)\n[b](rich.md#quoted-head)\n[c](rich.md#listed-head)\n[d](rich.md#setext-two)\n' > "$tmp/rich-links.md"
for pair in "2 1 a setext heading" "3 6 a heading in a quote" "4 10 a heading in a list item" "5 12 a setext heading with dashes"; do
  set -- $pair
  launch --edit "$tmp/rich-links.md:1" --click-link "$1" --wait-ms 300
  ok=0
  expect_log "edit-caret line=$2" 30 && expect_log "edit-steps-done" 30 && ok=1
  check "an anchor link finds ${*:3}" "$ok"
  stop
done

printf '# Old\ntext\n' > "$tmp/live-target.md"
printf '# Live\n[go](live-target.md#fresh-heading)\n' > "$tmp/live-links.md"
launch --edit "$tmp/live-target.md:1" --edit "$tmp/live-links.md:1" --target live-target.md --type '## Fresh heading\n' --target live-links.md --click-link 2 --wait-ms 300
ok=0
expect_log "quick-edit: reuse path=$tmp/live-target.md line=1" 30 && expect_log "edit-steps-done" 30 && ok=1
check "an anchor link into an already open window uses its unsaved text" "$ok"
stop

printf '# Case\n[me](readme.md)\n' > "$tmp/Readme.md"
if [ ! -e "$tmp/readme.md" ]; then
  echo "skip a link whose name differs only in case reuses the open window: case-sensitive volume"
else
  launch --edit "$tmp/Readme.md:1" --click-link 2 --wait-ms 300
  ok=0
  expect_log "quick-edit: reuse path=$tmp/readme.md" 30 && expect_log "edit-steps-done" 30 \
    && [ "$(grep -c 'glance: quick-markdown live=1' "$log")" = 1 ] && ok=1
  check "a link whose name differs only in case reuses the open window" "$ok"
  stop
fi

printf '> > ```\n> > code line\n> > ```\n> text\n' > "$tmp/quote-code.md"
launch --edit "$tmp/quote-code.md:1" --appearance light --snapshot "$shots/markdown-quote-code-light.png" --dump-style "$tmp/quote-code.style"
ok=0
expect_log "snapshot=" 30 && expect_log "edit-steps-done" 30 \
  && [ "$(awk '$1 >= 1 && $1 <= 3 {print $6}' "$tmp/quote-code.style" | paste -sd, -)" = "quote=2,quote=2,quote=2" ] && ok=1
check "the lines of a code block inside a nested quote keep the nested quote depth" "$ok"
stop

printf '%%PDF-1.4\n\0\0\0\n' > "$tmp/report.pdf"
printf '\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0' > "$tmp/pic.png"
printf '# Media\n[doc](report.pdf)\n![pic](pic.png)\n' > "$tmp/media.md"
launch --edit "$tmp/media.md:1" --click-link 2 --click-link 3 --wait-ms 300
ok=0
expect_log "md-link-open kind=external target=$tmp/report.pdf$" 30 && expect_log "md-link-open kind=external target=$tmp/pic.png$" 30 \
  && expect_log "edit-steps-done" 30 && ! grep -q "quick-edit: refused" "$log" && ok=1
check "command-click on a pdf link and an image opens them externally without the binary notice" "$ok"
stop

printf 'one\ntwo\n' > "$tmp/discard.md"
chmod 444 "$tmp/discard.md"
launch --edit "$tmp/discard.md:1" --toggle-markdown --type x --save --answer discard --wait-ms 500 --dump-style "$tmp/discard.style" --check-menu
ok=0
expect_log "edit-discarded path=$tmp/discard.md markdown=0" 30 && expect_log "menu-toggle-markdown enabled=1" 30 && expect_log "edit-steps-done" 30 \
  && [ "$(awk '$1 == 1 {print $2 $3}' "$tmp/discard.style")" = "$(awk '$1 == 2 {print $2 $3}' "$tmp/discard.style")" ] \
  && grep -q "Mono" "$tmp/discard.style" && ok=1
check "discarding in source mode keeps the window in source mode and the toggle available" "$ok"
stop
chmod 644 "$tmp/discard.md"

echo "front after: $(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
ok=1
grep -q -- "--support-dir $tmp" "$front_log" 2>/dev/null && ok=0
check "a test instance never became the frontmost app" "$ok"

[ "$fail" = 0 ] && echo "test-markdown: all passed" || echo "test-markdown: failures"
exit "$fail"
