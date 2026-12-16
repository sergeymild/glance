saves="$tmp/saves"
mkdir -p "$saves"

build_text() {
  local eol="$1" final="$2" bom="$3" mark="$4" out="$5" n
  : > "$out"
  [ "$bom" = 1 ] && printf '\xef\xbb\xbf' >> "$out"
  for n in 1 2 3 4 5 6 7 8; do
    [ "$n" = 5 ] && printf '%s' "$mark" >> "$out"
    printf 'line %s' "$n" >> "$out"
    if [ "$n" != 8 ] || [ "$final" = 1 ]; then
      printf "$eol" >> "$out"
    fi
  done
}

for variant in "lf:\\n:1:0" "crlf:\\r\\n:1:0" "bom:\\n:1:1" "nofinal:\\n:0:0"; do
  IFS=: read -r name eol final bom <<< "$variant"
  file="$saves/$name.txt"
  build_text "$eol" "$final" "$bom" "" "$file"
  build_text "$eol" "$final" "$bom" "x" "$saves/$name.expected"
  chmod 755 "$file"
  run_edit "$file:5" --type x --save --quit-after
  ok=0
  expect_log "edit-saved sha=[0-9a-f]{64}" 20 && expect_log "edit-save-ms=" 5 && ok=1
  check "save $name: edit-saved and edit-save-ms are logged" "$ok"
  expect_log "edit-steps-done" 10 || true
  ok=0
  cmp -s "$file" "$saves/$name.expected" && ok=1
  check "save $name: the file equals the expected bytes" "$ok"
  stop
done

ok=0
[ "$(stat -f %Lp "$saves/lf.txt")" = 755 ] && ok=1
check "save: mode 755 is kept" "$ok"

build_text '\n' 1 0 "" "$saves/dirty.txt"
run_edit "$saves/dirty.txt:5" --type x --wait-ms 300 --save --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
before "edit-step=type" "quick-window title=dirty.txt subtitle=.* edited=1" \
  && before "quick-window title=dirty.txt subtitle=.* edited=1" "edit-saved" \
  && [ "$(grep -E 'glance: (edit-saved|quick-window title=dirty.txt .* edited=)' "$log" | tail -1 | grep -c 'edited=0')" = 1 ] && ok=1
check "save: edited=1 after type, edited=0 after save" "$ok"
stop

build_text '\n' 1 0 "" "$saves/undo.txt"
cp "$saves/undo.txt" "$saves/undo.orig"
run_edit "$saves/undo.txt:5" --type x --wait-ms 300 --undo --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
before "quick-window title=undo.txt subtitle=.* edited=1" "undo-done" \
  && [ "$(grep -E 'glance: quick-window title=undo.txt .* edited=' "$log" | tail -1 | grep -c 'edited=0')" = 1 ] && ok=1
check "save: edited=0 after type then undo" "$ok"
ok=0
! grep -q "glance: edit-saved" "$log" && cmp -s "$saves/undo.txt" "$saves/undo.orig" && ok=1
check "save: undo does not write the file" "$ok"
stop

mkdir -p "$saves/real"
build_text '\n' 1 0 "" "$saves/real/zshrc"
ln -s real/zshrc "$saves/link.zshrc"
before_link="$(readlink "$saves/link.zshrc")"
run_edit "$saves/link.zshrc:5" --type x --save --quit-after
expect_log "edit-saved" 20 || true
expect_log "edit-steps-done" 10 || true
ok=0
expect_log "quick-window title=link.zshrc subtitle=.* represented=$saves/link.zshrc " 5 && ok=1
check "save link: title is the link name, represented is the link path" "$ok"
ok=0
[ -L "$saves/link.zshrc" ] && [ "$(readlink "$saves/link.zshrc")" = "$before_link" ] && ok=1
check "save link: the symlink is still a symlink with the same target" "$ok"
build_text '\n' 1 0 "x" "$saves/link.expected"
ok=0
cmp -s "$saves/real/zshrc" "$saves/link.expected" && ok=1
check "save link: the target file is changed" "$ok"
stop

mkdir -p "$saves/ro-dir"
build_text '\n' 1 0 "" "$saves/ro-dir/f.txt"
chmod 644 "$saves/ro-dir/f.txt"
chmod 555 "$saves/ro-dir"
inode_before="$(stat -f %i "$saves/ro-dir/f.txt")"
run_edit "$saves/ro-dir/f.txt:5" --type x --save --quit-after
ok=0
expect_log "edit-saved sha=" 20 && expect_log "edit-steps-done" 10 && ok=1
check "save in place: a file in a 555 folder is saved" "$ok"
build_text '\n' 1 0 "x" "$saves/ro-dir.expected"
ok=0
cmp -s "$saves/ro-dir/f.txt" "$saves/ro-dir.expected" && [ "$(stat -f %i "$saves/ro-dir/f.txt")" = "$inode_before" ] && ok=1
check "save in place: the content is new and the inode is unchanged" "$ok"
stop
chmod 755 "$saves/ro-dir"

build_text '\n' 1 0 "x" "$saves/ro-stay.expected"
for answer in stay discard; do
  file="$saves/ro-$answer.txt"
  build_text '\n' 1 0 "" "$file"
  cp "$file" "$saves/ro-$answer.orig"
  chmod 444 "$file"
  run_edit "$file:5" --type x --save --answer "$answer" --wait-ms 500 --dump-text "$saves/ro-$answer.dump" --quit-after
  ok=0
  expect_log "edit-save-failed" 20 && expect_log "edit-alert title=Couldn't save ro-$answer.txt ids=quickEdit.saveError.discard,quickEdit.saveError.stay" 20 \
    && expect_log "edit-steps-done" 10 && ok=1
  check "save error $answer: the sheet shows with its ids" "$ok"
  ok=0
  cmp -s "$file" "$saves/ro-$answer.orig" && ok=1
  check "save error $answer: the file is unchanged" "$ok"
  last="$(grep -E "glance: quick-window title=ro-$answer.txt .* edited=" "$log" | tail -1)"
  ok=0
  if [ "$answer" = stay ]; then
    [ "$(grep -c 'edited=1' <<< "$last")" = 1 ] && ! grep -q "edit-discarded" "$log" && cmp -s "$saves/ro-stay.dump" "$saves/ro-stay.expected" && ok=1
  else
    [ "$(grep -c 'edited=0' <<< "$last")" = 1 ] && grep -q "glance: edit-discarded" "$log" && cmp -s "$saves/ro-discard.dump" "$file" && ok=1
  fi
  check "save error $answer: edited flag and the editor text follow the choice" "$ok"
  stop
done

for kind in delete binary; do
  file="$saves/gone-$kind.txt"
  build_text '\n' 1 0 "" "$file"
  chmod 444 "$file"
  run_edit "$file:5" --type x --save --wait-ms 3000 --answer discard --wait-ms 500 --dump-text "$saves/gone-$kind.dump" --quit-after
  expect_log "edit-save-failed" 20 || true
  rm -f "$file"
  [ "$kind" = binary ] && printf 'a\0b\n' > "$file"
  expect_log "edit-steps-done" 20 || true
  reason=missing
  [ "$kind" = binary ] && reason=binary
  ok=0
  expect_log "edit-discard-failed reason=$reason" 5 && ! grep -q "glance: edit-discarded" "$log" \
    && [ "$(grep -E "glance: quick-window title=gone-$kind.txt .* edited=" "$log" | tail -1 | grep -c 'edited=1')" = 1 ] && ok=1
  check "discard $kind: the failed reload keeps the dirty edit and logs the reason" "$ok"
  ok=0
  grep -q "xline 5" "$saves/gone-$kind.dump" && ok=1
  check "discard $kind: the editor still holds the typed text" "$ok"
  stop
done

build_text '\n' 1 0 "" "$saves/queue.txt"
run_edit "$saves/queue.txt:5" --type x --save-twice y --wait-ms 800 --dump-text "$saves/queue.dump" --quit-after
expect_log "edit-steps-done" 20 || true
build_text '\n' 1 0 "xy" "$saves/queue.expected"
ok=0
[ "$(grep -c 'glance: edit-saved' "$log")" = 2 ] && ! grep -q "edit-save-failed" "$log" && cmp -s "$saves/queue.txt" "$saves/queue.expected" && ok=1
check "save queue: a second save during a save writes once more and the last text is on disk" "$ok"
stop

build_text '\n' 1 0 "" "$saves/queue-ro.txt"
cp "$saves/queue-ro.txt" "$saves/queue-ro.orig"
chmod 444 "$saves/queue-ro.txt"
run_edit "$saves/queue-ro.txt:5" --type x --save-twice y --answer stay --wait-ms 800
expect_log "edit-steps-done" 20 || true
ok=0
[ "$(grep -c 'glance: edit-save-failed' "$log")" = 1 ] && ! grep -q "glance: edit-saved" "$log" && cmp -s "$saves/queue-ro.txt" "$saves/queue-ro.orig" && ok=1
check "save queue: after a failed save the queued save does not run" "$ok"
stop

build_text '\n' 1 0 "" "$saves/sheet.txt"
chmod 444 "$saves/sheet.txt"
run_edit "$saves/sheet.txt:5" --type x --save --save --answer stay --wait-ms 500
expect_log "edit-steps-done" 20 || true
ok=0
[ "$(grep -c 'glance: edit-save-failed' "$log")" = 1 ] && expect_log "edit-save-skipped sheet=1" 5 && ok=1
check "save sheet: a save while the sheet is up is skipped and shows no second sheet" "$ok"
stop

build_text '\n' 1 0 "" "$saves/redo.txt"
run_edit "$saves/redo.txt:5" --type x --save --wait-ms 300 --undo --wait-ms 300
expect_log "edit-steps-done" 20 || true
ok=0
before "edit-saved" "undo-done" \
  && [ "$(grep -E 'glance: quick-window title=redo.txt .* edited=' "$log" | tail -1 | grep -c 'edited=1')" = 1 ] && ok=1
check "save: undo after a save gives edited=1" "$ok"
stop
run_edit "$saves/redo.txt:5" --type y --save --wait-ms 300 --undo --wait-ms 300 --redo --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
before "undo-done" "redo-done" \
  && [ "$(grep -E 'glance: quick-window title=redo.txt .* edited=' "$log" | tail -1 | grep -c 'edited=0')" = 1 ] && ok=1
check "save: redo after undo gives edited=0" "$ok"
stop

mkdir -p "$saves/chain"
build_text '\n' 1 0 "" "$saves/chain/real.txt"
ln -s real.txt "$saves/chain/inner"
ln -s inner "$saves/chain/outer"
run_edit "$saves/chain/outer:5" --type x --save --quit-after
expect_log "edit-saved sha=" 20 || true
expect_log "edit-steps-done" 10 || true
build_text '\n' 1 0 "x" "$saves/chain.expected"
ok=0
[ -L "$saves/chain/outer" ] && [ -L "$saves/chain/inner" ] && [ "$(readlink "$saves/chain/outer")" = inner ] \
  && [ "$(readlink "$saves/chain/inner")" = real.txt ] && [ ! -L "$saves/chain/real.txt" ] && cmp -s "$saves/chain/real.txt" "$saves/chain.expected" && ok=1
check "save chain: the final target is written and both links stay links" "$ok"
stop
