quit="$tmp/quit"
mkdir -p "$quit"

printf 'one\n' > "$quit/close.txt"
run_edit "$quit/close.txt" --type x --close-window
ok=0
expect_log "quick-window title=close.txt closed" 20 && before "edit-saved sha=" "quick-window title=close.txt closed" && gone_within 10 && ok=1
check "quit: closing a dirty window saves before it closes and ends the process" "$ok"
ok=0
grep -q x "$quit/close.txt" && ok=1
check "quit: the closed window's file holds the typed text" "$ok"
stop

for answer in stay discard; do
  file="$quit/ro-$answer.txt"
  printf 'one\n' > "$file"
  cp "$file" "$quit/ro-$answer.orig"
  chmod 444 "$file"
  run_edit "$file" --type x --close-window --answer "$answer" --wait-ms 800
  ok=0
  expect_log "edit-alert title=Couldn't save ro-$answer.txt ids=quickEdit.saveError.discard,quickEdit.saveError.stay" 20 && ok=1
  check "quit: closing a 444 dirty window shows the save-error sheet ($answer)" "$ok"
  ok=0
  cmp -s "$file" "$quit/ro-$answer.orig" && ok=1
  check "quit: the 444 file is unchanged ($answer)" "$ok"
  ok=0
  if [ "$answer" = stay ]; then
    alive && ! grep -q "quick-window title=ro-stay.txt closed" "$log" \
      && [ "$(grep -E 'glance: quick-window title=ro-stay.txt .* edited=' "$log" | tail -1 | grep -c 'edited=1')" = 1 ] && ok=1
  else
    expect_log "quick-window title=ro-discard.txt closed" 10 && gone_within 10 && ok=1
  fi
  check "quit: $answer keeps or closes the window as chosen" "$ok"
  stop
done

printf 'a\n' > "$quit/a.txt"
printf 'b\n' > "$quit/b.txt"
run_edit "$quit/a.txt" "$quit/b.txt" --target a.txt --type x --target b.txt --type y --quit-after
ok=0
expect_log "quick-window title=b.txt closed" 20 && gone_within 10 && ok=1
check "quit: quitting with two dirty windows ends the process" "$ok"
ok=0
[ "$(grep -c 'glance: edit-saved' "$log")" = 2 ] && grep -q x "$quit/a.txt" && grep -q y "$quit/b.txt" && ok=1
check "quit: both dirty files are saved" "$ok"
stop

printf 'a\n' > "$quit/c.txt"
printf 'b\n' > "$quit/d.txt"
cp "$quit/c.txt" "$quit/c.orig"
chmod 444 "$quit/c.txt"
run_edit "$quit/c.txt" "$quit/d.txt" --target c.txt --type x --quit-after --answer stay --wait-ms 800
ok=0
expect_log "quit-cancelled window=c.txt" 20 && expect_log "edit-steps-done" 10 && alive && ok=1
check "quit: stay on a 444 window cancels the quit and the process stays alive" "$ok"
ok=0
cmp -s "$quit/c.txt" "$quit/c.orig" && [ "$(cat "$quit/d.txt")" = b ] && ! grep -q "quick-window title=d.txt closed" "$log" && ok=1
check "quit: the other window is untouched" "$ok"
stop

printf 'a\n' > "$quit/m1a.txt"
printf 'b\n' > "$quit/m1b.txt"
cp "$quit/m1a.txt" "$quit/m1a.orig"
chmod 444 "$quit/m1a.txt"
run_edit "$quit/m1a.txt" "$quit/m1b.txt" --target m1a.txt --type x --quit-after --wait-ms 500 --target m1b.txt --type y --answer discard
ok=0
expect_log "quick-window title=m1b.txt closed" 20 && gone_within 10 && ok=1
check "quit: an edit typed in another window while a sheet is up is saved before the quit" "$ok"
ok=0
grep -q y "$quit/m1b.txt" && cmp -s "$quit/m1a.txt" "$quit/m1a.orig" && ok=1
check "quit: the late edit is on disk and the discarded file is unchanged" "$ok"
stop

printf 'a\n' > "$quit/qd.txt"
cp "$quit/qd.txt" "$quit/qd.orig"
chmod 444 "$quit/qd.txt"
run_edit "$quit/qd.txt" --type x --quit-after --answer discard
ok=0
expect_log "quick-window title=qd.txt closed" 20 && gone_within 10 && cmp -s "$quit/qd.txt" "$quit/qd.orig" && ok=1
check "quit: discard on quit ends the process and leaves the file unchanged" "$ok"
stop

printf 'a\n' > "$quit/ca.txt"
printf 'b\n' > "$quit/cb.txt"
run_edit "$quit/ca.txt" "$quit/cb.txt" --target ca.txt --type x --target cb.txt --type y --close-all
ok=0
expect_log "quick-window title=cb.txt closed" 20 && gone_within 10 && ok=1
check "quit: Close All ends the process" "$ok"
ok=0
grep -q x "$quit/ca.txt" && grep -q y "$quit/cb.txt" && ok=1
check "quit: Close All saves both dirty files" "$ok"
stop

printf 'a\n' > "$quit/bg.txt"
run_edit "$quit/bg.txt" --type x --save-bg --close-window --close-window
ok=0
expect_log "quick-window title=bg.txt closed" 20 && gone_within 10 && ok=1
check "quit: closing during a save ends the process" "$ok"
ok=0
grep -q x "$quit/bg.txt" && [ "$(grep -c 'glance: quick-window title=bg.txt closed' "$log")" = 1 ] && [ "$(grep -c 'glance: edit-saved' "$log")" = 1 ] && ok=1
check "quit: two closes during a save save once and close once" "$ok"
stop

printf 'a\n' > "$quit/sh.txt"
cp "$quit/sh.txt" "$quit/sh.orig"
chmod 444 "$quit/sh.txt"
run_edit "$quit/sh.txt" --type x --save --close-window --answer stay --wait-ms 1500
expect_log "edit-steps-done" 20 || true
ok=0
alive && [ "$(grep -c 'glance: edit-alert' "$log")" = 1 ] && [ "$(grep -c 'glance: edit-save-failed' "$log")" = 1 ] && ok=1
check "quit: a close while the save sheet is up shows no second sheet" "$ok"
stop
