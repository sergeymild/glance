#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/script/proc.sh"
app="$root/.build/xcode/Build/Products/Release/Glance.app"

build=1
shots=""
only=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-build) build=0 ;;
    --shots) shots="$2"; shift ;;
    --only) only="$2"; shift ;;
    *) echo "usage: script/test-markdown.sh [--no-build] [--shots <dir>] [--only table]" >&2; exit 2 ;;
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

finish() {
  echo "front after: $(lsappinfo info -only name "$(lsappinfo front)" | head -1)"
  local ok=1
  grep -q -- "--support-dir $tmp" "$front_log" 2>/dev/null && ok=0
  check "a test instance never became the frontmost app" "$ok"

  [ "$fail" = 0 ] && echo "test-markdown: all passed" || echo "test-markdown: failures"
  exit "$fail"
}

tfield() {
  sed -nE "s/^table .* $2=([^ ]+).*/\\1/p" "$1" | head -1
}

table_tests() {
  cat > "$tmp/table.md" <<'MD'
# Names

Text above the table.

| Имя | Что нашлось | Вывод |
| --- | --- | --- |
| Board King | «Board Kings» — первая в выдаче США по «board king», 93,5 тыс. оценок; BOARD KINGS есть среди товарных знаков США | отказаться |
| **Boomville** | App Store США и Россия, Google Play, Steam: совпадений нет. boomville.app и .games свободны, .com занят. На itch.io есть маленькая игра BoomVille с джема | первый выбор |
| Rent Rumble | App Store США и Россия, Google Play, Steam: совпадений нет. .com, .app, .games свободны. Рядом: настолка Rental Rumble (2–4 игрока), браузерная Rumble Avenue про недвижимость | запасной |
| Rolltown | App Store США и Россия, Google Play, Steam: совпадений нет. .app и .games свободны | свободно, но безлико |
| Boom Street | так в Европе называлась Fortune Street от Nintendo, игра такого же жанра | нельзя |
| Kaboom … | KABOOM! — действующий знак Activision на компьютерные игры | нельзя |
| Rentoon | похоже на прямого конкурента Rento | нельзя |
| Inkville, Kapow Town | свободны в сторах, но у INKVILLE есть знак США (редактура текстов), у KAPOW — живой знак на игры | хуже |
| Rent Riot | в сторах свободно; Riot Games — крупный владелец похожего имени | не стоит риска |

Text below the table.
MD
  cat > "$tmp/inline.md" <<'MD'
Intro

| Left | Center | Right |
| :--- | :---: | ---: |
| **bold** text | *italic* | `a|b` code |
| [link](https://example.com/x) | a \| b | ~~gone~~ |
| `mono` | a much longer middle cell | 1 |

End
MD
  local table="$tmp/table.md"
  local want_table
  want_table="$(shasum -a 256 "$table" | cut -d' ' -f1)"
  local theme
  for theme in light dark; do
    launch --edit "$table:1" --appearance "$theme" --dump-table "$tmp/table-grid.txt" --capture-to "$shots/table-grid-$theme"
    ok=0
    expect_log "edit-steps-done" 30 && [ -s "$shots/table-grid-$theme.png" ] \
      && grep -q "^table line=5 shown=1 clipped=1 rows=10 cols=3 aligns=l,l,l head=bold " "$tmp/table-grid.txt" \
      && [ "$(tfield "$tmp/table-grid.txt" mono)" = 0 ] \
      && [ "$(tfield "$tmp/table-grid.txt" lines)" = "$(tfield "$tmp/table-grid.txt" fragments)" ] && ok=1
    check "$theme: a table without the caret is a 3 column grid with a bold header, one fragment per source line and no monospaced source text drawn" "$ok"
    stop
  done
  ok=0
  [ "$(shasum -a 256 "$table" | cut -d' ' -f1)" = "$want_table" ] && ok=1
  check "the table file bytes are unchanged after rendering the grid" "$ok"

  launch --edit "$table:8" --appearance light --dump-table "$tmp/table-raw.txt" --capture-to "$shots/table-raw-light"
  ok=0
  expect_log "edit-steps-done" 30 && [ -s "$shots/table-raw-light.png" ] \
    && grep -q "^table line=5 shown=0 clipped=0 rows=10 cols=3 " "$tmp/table-raw.txt" \
    && [ "$(tfield "$tmp/table-raw.txt" fragments)" -gt "$(tfield "$tmp/table-raw.txt" lines)" ] \
    && [ "$(tfield "$tmp/table-raw.txt" mono)" -gt 0 ] && ok=1
  check "the caret inside a table shows the whole table as raw wrapped text" "$ok"
  stop

  launch --edit "$table:8" --dump-table "$tmp/table-in.txt" --caret-line 17 --dump-table "$tmp/table-out.txt" --caret-line 7 --dump-table "$tmp/table-back.txt"
  ok=0
  expect_log "edit-steps-done" 30 \
    && grep -q "^table line=5 shown=0 " "$tmp/table-in.txt" \
    && grep -q "^table line=5 shown=1 clipped=1 " "$tmp/table-out.txt" \
    && grep -q "^table line=5 shown=0 clipped=0 " "$tmp/table-back.txt" && ok=1
  check "the caret leaving the table brings the grid back and entering it shows raw text again" "$ok"
  stop

  launch --edit "$table:7" --select 'отказаться' --type 'принять' --caret-line 17 --dump-table "$tmp/table-edit.txt" --wait-ms 200
  ok=0
  expect_log "edit-steps-done" 30 && grep -q "^table line=5 shown=1 " "$tmp/table-edit.txt" \
    && grep -q "^row 1 Board King | .* | принять$" "$tmp/table-edit.txt" && ok=1
  check "text typed into a raw cell shows up in the grid once the caret leaves" "$ok"
  stop
  cp "$table" "$tmp/saved.md"
  sed 's/отказаться/принять/' "$table" > "$tmp/saved.want"
  launch --edit "$tmp/saved.md:7" --select 'отказаться' --type 'принять' --save --wait-ms 300 --caret-line 17 --dump-table "$tmp/table-saved.txt"
  ok=0
  expect_log "edit-saved" 30 && expect_log "edit-steps-done" 30 && cmp -s "$tmp/saved.md" "$tmp/saved.want" \
    && grep -q "^row 1 Board King | .* | принять$" "$tmp/table-saved.txt" && ok=1
  check "an edit of a raw cell saves only that change and the grid shows it" "$ok"
  stop

  launch --edit "$table:3" --select-lines 3-8 --wait-ms 300 --dump-table "$tmp/sel-in.txt" --select-lines 3-3 --wait-ms 300 --dump-table "$tmp/sel-out.txt" --select-lines 5-17 --wait-ms 300 --dump-table "$tmp/sel-all.txt"
  ok=0
  expect_log "edit-steps-done" 30 \
    && grep -q "^table line=5 shown=0 clipped=0 " "$tmp/sel-in.txt" \
    && [ "$(tfield "$tmp/sel-in.txt" fragments)" -gt "$(tfield "$tmp/sel-in.txt" lines)" ] \
    && grep -q "^table line=5 shown=1 clipped=1 " "$tmp/sel-out.txt" \
    && [ "$(tfield "$tmp/sel-out.txt" fragments)" = "$(tfield "$tmp/sel-out.txt" lines)" ] \
    && grep -q "^table line=5 shown=0 clipped=0 " "$tmp/sel-all.txt" \
    && [ "$(tfield "$tmp/sel-all.txt" fragments)" -gt "$(tfield "$tmp/sel-all.txt" lines)" ] && ok=1
  check "a selection that starts above the table and runs into it shows the table raw with raw layout, and back to the grid layout when it shrinks" "$ok"
  stop

  printf 'Top\n\n| a | b |\n| --- | --- |\n| 1 | 2 |' > "$tmp/eof.md"
  launch --edit "$tmp/eof.md:1" --dump-table "$tmp/eof.txt"
  ok=0
  expect_log "edit-steps-done" 30 && grep -q "^table line=3 shown=1 clipped=1 rows=2 cols=2 " "$tmp/eof.txt" \
    && [ "$(tfield "$tmp/eof.txt" lines)" = "$(tfield "$tmp/eof.txt" fragments)" ] && ok=1
  check "a table at the end of the file without a trailing newline is a grid" "$ok"
  stop

  printf 'Top\n\n| a | b |\n| --- | --- |\n| 1 |\n| 1 | 2 | 3 |\n| | |\n' > "$tmp/ragged.md"
  launch --edit "$tmp/ragged.md:1" --dump-table "$tmp/ragged.txt"
  ok=0
  expect_log "edit-steps-done" 30 && grep -q "^table line=3 shown=1 clipped=1 rows=4 cols=2 " "$tmp/ragged.txt" \
    && grep -q "^row 1 1 | $" "$tmp/ragged.txt" && grep -q "^row 2 1 | 2$" "$tmp/ragged.txt" && grep -q "^row 3  | $" "$tmp/ragged.txt" && ok=1
  check "rows with fewer or more cells than the header and empty cells keep the header column count" "$ok"
  stop

  printf 'Top\n\n| | b |\n| --- | --- |\n| x | |\n' > "$tmp/empty.md"
  launch --edit "$tmp/empty.md:1" --dump-table "$tmp/empty.txt"
  ok=0
  expect_log "edit-steps-done" 30 && grep -q "^table line=3 shown=1 clipped=1 rows=2 cols=2 " "$tmp/empty.txt" \
    && grep -q "^row 0  | <b>b</>$" "$tmp/empty.txt" && grep -q "^row 1 x | $" "$tmp/empty.txt" && ok=1
  check "an empty header cell and an empty body cell stay in their columns" "$ok"
  stop

  launch --edit "$table:1" --toggle-markdown --dump-table "$tmp/src-on.txt" --toggle-markdown --dump-table "$tmp/src-back.txt"
  ok=0
  expect_log "quick-markdown live=0" 30 && expect_log "quick-markdown live=1" 30 && expect_log "edit-steps-done" 30 \
    && [ ! -s "$tmp/src-on.txt" ] && grep -q "^table line=5 shown=1 clipped=1 " "$tmp/src-back.txt" \
    && [ "$(shasum -a 256 "$table" | cut -d' ' -f1)" = "$want_table" ] && ok=1
  check "the Markdown source toggle shows the table as plain text and toggling back brings the grid" "$ok"
  stop

  launch --edit "$tmp/inline.md:1" --click-cell 2:0:cmd --wait-ms 200
  ok=0
  expect_log "md-link-open kind=url target=https://example.com/x$" 30 && expect_log "edit-steps-done" 30 && ok=1
  check "command-click on a link drawn in the grid opens that link" "$ok"
  stop

  printf 'Intro\n\n| Left | Right |\n| --- | ---: |\n| alpha | [last](https://example.com/y) |\n' > "$tmp/linkend.md"
  launch --edit "$tmp/linkend.md:1" --click-cell 1:1:cmd:end --wait-ms 200
  ok=0
  expect_log "md-link-open kind=url target=https://example.com/y$" 30 && expect_log "edit-steps-done" 30 && ok=1
  check "command-click on the right half of the last character of a link at the end of a cell opens that link" "$ok"
  stop

  printf 'Intro\n\n| Left | Right |\n| --- | --- |\n| alpha one | beta two |\n| delta four | zeta six |\n\nEnd\n' > "$tmp/click.md"
  launch --edit "$tmp/click.md:1" --click-cell 2:0 --dump-table "$tmp/click-plain.txt" --type Z --dump-text "$tmp/click-plain.out"
  ok=0
  expect_log "edit-steps-done" 30 && grep -q "^table line=3 shown=0 clipped=0 " "$tmp/click-plain.txt" \
    && grep -q '^| Zdelta four | zeta six |$' "$tmp/click-plain.out" && ok=1
  check "a plain click on a cell of the grid puts the caret at that cell text and shows the table raw" "$ok"
  stop

  launch --edit "$tmp/click.md:1" --find 'alpha' --wait-ms 300 --dump-table "$tmp/find-open.txt" --escape --wait-ms 300 --caret-line 1 --dump-table "$tmp/find-closed.txt"
  ok=0
  expect_log "edit-steps-done" 30 && grep -q "^table line=3 shown=0 clipped=0 " "$tmp/find-open.txt" \
    && grep -q "^table line=3 shown=1 clipped=1 " "$tmp/find-closed.txt" \
    && [ "$(tfield "$tmp/find-closed.txt" lines)" = "$(tfield "$tmp/find-closed.txt" fragments)" ] && ok=1
  check "the grid comes back when the find bar closes" "$ok"
  stop

  launch --edit "$tmp/click.md:1" --find-key --find-type 'alpha' --dump-table "$tmp/ftype-on.txt" --find-type 'zzzz' --dump-table "$tmp/ftype-off.txt"
  ok=0
  expect_log "edit-steps-done" 30 && grep -q "^table line=3 shown=0 clipped=0 " "$tmp/ftype-on.txt" \
    && grep -q "^table line=3 shown=1 clipped=1 " "$tmp/ftype-off.txt" && ok=1
  check "typing into the find field reveals a table that has the text and collapses it when the text is gone" "$ok"
  stop

  launch --edit "$tmp/click.md:1" --dump-table "$tmp/fresh.txt"
  expect_log "edit-steps-done" 30
  stop
  local want_height
  want_height="$(tfield "$tmp/fresh.txt" height)"
  local edit_type
  for edit_type in 'Intro and much more' 'In'; do
    cp "$tmp/click.md" "$tmp/shift.md"
    launch --edit "$tmp/shift.md:1" --select 'Intro' --type "$edit_type" --caret-line 1 --wait-ms 300 --dump-table "$tmp/shift.txt" --click-cell 2:0 --type Z --dump-text "$tmp/shift.out"
    ok=0
    expect_log "edit-steps-done" 30 && grep -q "^table line=3 shown=1 clipped=1 " "$tmp/shift.txt" \
      && [ "$(tfield "$tmp/shift.txt" height)" = "$want_height" ] \
      && grep -q '^| Zdelta four | zeta six |$' "$tmp/shift.out" && ok=1
    check "an edit above the table ($edit_type) keeps the grid in place so a click still lands in the right cell" "$ok"
    stop
  done

  printf 'Intro\n\n| A | B |\n| --- | --- |\n| apple | pear |\n| plum | kiwi |\n\nEnd\n' > "$tmp/brk.md"
  launch --edit "$tmp/brk.md:1" --dump-table "$tmp/brk-fresh.txt"
  expect_log "edit-steps-done" 30
  stop
  launch --edit "$tmp/brk.md:1" --select '| --- | --- |' --type 'broken line' --caret-line 1 --wait-ms 300 --undo --caret-line 1 --wait-ms 300 --dump-table "$tmp/brk-undo.txt"
  ok=0
  expect_log "edit-steps-done" 30 && [ -n "$(tfield "$tmp/brk-fresh.txt" height)" ] \
    && [ "$(tfield "$tmp/brk-undo.txt" height)" = "$(tfield "$tmp/brk-fresh.txt" height)" ] && ok=1
  check "undo of a broken separator row gives the same grid height as a fresh open" "$ok"
  stop

  launch --edit "$table:1" --appearance light --find 'Rent Rumble' --wait-ms 400 --dump-table "$tmp/find.txt" --capture-to "$shots/table-find-light"
  ok=0
  expect_log "find-bar visible=true" 30 && expect_log "edit-steps-done" 30 && [ -s "$shots/table-find-light.png" ] \
    && grep -q "^table line=5 shown=0 clipped=0 " "$tmp/find.txt" && ok=1
  check "a table that contains the find text is shown raw while the find bar is open so the highlights land on text" "$ok"
  stop

  { for n in $(seq 1 400); do printf 'filler paragraph %s\n\n' "$n"; done; printf '| A | B | C |\n| --- | --- | --- |\n'; for n in $(seq 1 150); do printf '| row %s | some longer text for row %s | end %s |\n' "$n" "$n" "$n"; done; printf '\nTail.\n'; } > "$tmp/long.md"
  launch --edit "$tmp/long.md:953" --dump-table "$tmp/long.txt"
  ok=0
  expect_log "edit-steps-done" 60 && grep -q "^table line=801 shown=1 clipped=1 rows=151 cols=3 " "$tmp/long.txt" \
    && [ "$(tfield "$tmp/long.txt" lines)" = "$(tfield "$tmp/long.txt" fragments)" ] && ok=1
  check "a long table opened with only its lower part in view is detected and laid out as a whole grid" "$ok"
  stop

  for theme in light dark; do
    launch --edit "$tmp/inline.md:1" --appearance "$theme" --dump-table "$tmp/inline-grid.txt" --capture-to "$shots/table-inline-$theme"
    ok=0
    expect_log "edit-steps-done" 30 && [ -s "$shots/table-inline-$theme.png" ] \
      && grep -q "^table line=3 shown=1 clipped=1 rows=4 cols=3 aligns=l,c,r head=bold " "$tmp/inline-grid.txt" \
      && grep -q "^row 1 <b>bold</> text | <i>italic</> | <c>a|b</> code$" "$tmp/inline-grid.txt" \
      && grep -q "^row 2 <a>link</> | a | b | <s>gone</>$" "$tmp/inline-grid.txt" \
      && grep -q "^row 3 <c>mono</> | a much longer middle cell | 1$" "$tmp/inline-grid.txt" && ok=1
    check "$theme: column alignments come from the separator row and cells keep bold, italic, code, link, strike, an escaped pipe and a pipe inside code" "$ok"
    stop
  done

  for theme in light dark; do
    launch --edit "$table:1" --appearance "$theme" --resize-window -420 --dump-table "$tmp/table-narrow.txt" --capture-to "$shots/table-narrow-$theme"
    ok=0
    expect_log "edit-steps-done" 30 && [ -s "$shots/table-narrow-$theme.png" ] \
      && grep -q "^table line=5 shown=1 clipped=1 rows=10 cols=3 " "$tmp/table-narrow.txt" \
      && awk '/^table / {for (i = 1; i <= NF; i++) {split($i, kv, "="); v[kv[1]] = kv[2]}; exit !(v["right"] + 0 <= v["limit"] + 0 && v["limit"] + 0 < 600)}' "$tmp/table-narrow.txt" \
      && [ "$(tfield "$tmp/table-narrow.txt" lines)" = "$(tfield "$tmp/table-narrow.txt" fragments)" ] && ok=1
    check "$theme: in a narrow window the grid right edge stays inside the text width" "$ok"
    stop
  done
}

if [ "$only" = table ]; then
  table_tests
  finish
fi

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

table_tests
finish
