missing="$tmp/missing"
mkdir -p "$missing"

run_edit "$missing/new.ts" --type x --save --quit-after
ok=0
expect_log "edit-saved sha=[0-9a-f]{64}" 20 && expect_log "edit-steps-done" 10 && ok=1
check "missing: a new file is created on save and edit-saved is logged" "$ok"
ok=0
[ "$(cat "$missing/new.ts")" = x ] && [ "$(wc -c < "$missing/new.ts" | tr -d ' ')" = 1 ] && ok=1
check "missing: new.ts holds exactly x" "$ok"
stop

run_edit "$missing/new2.ts"
ok=0
expect_log "quick-window title=new2.ts subtitle=.* represented=$missing/new2.ts edited=0" 20 && expect_log "quick-first-frame-ms=[0-9]+ .* lines=1" 5 && ok=1
check "missing: an empty window opens for a missing file and does not create it" "$ok"
ok=0
[ ! -e "$missing/new2.ts" ] && ok=1
check "missing: the file does not exist while the window is open" "$ok"
stop

run_edit "$missing/new2.ts" --close-window
ok=0
expect_log "quick-window title=new2.ts closed" 20 && gone_within 10 && ok=1
check "missing: closing a clean window ends the process" "$ok"
ok=0
[ ! -e "$missing/new2.ts" ] && ok=1
check "missing: closing a clean window does not create the file" "$ok"
stop

run_edit "$missing/nodir/x.ts"
ok=0
expect_log "quick-edit: refused path=$missing/nodir/x.ts reason=no-folder" 20 && expect_log "quick-edit: alert id=quickEdit.refused" 5 && ok=1
check "missing: a missing parent folder is refused with reason=no-folder" "$ok"
ok=0
! grep -q "glance: quick-window" "$log" && gone_within 10 && [ ! -e "$missing/nodir" ] && ok=1
check "missing: no window opens, no folder is created, the process is gone" "$ok"
stop

run_edit "$missing/new3.ts:5" --type x --save --quit-after
ok=0
expect_log "quick-window title=new3.ts subtitle=.* represented=$missing/new3.ts edited=0" 20 && expect_log "edit-saved sha=" 20 && ok=1
check "missing: new3.ts:5 opens new3.ts as the name" "$ok"
ok=0
[ "$(cat "$missing/new3.ts")" = x ] && [ ! -e "$missing/new3.ts:5" ] && ok=1
check "missing: new3.ts:5 creates new3.ts with x and no file named with :5" "$ok"
ok=0
grep -qE "glance: edit-caret line=1 column=" "$log" && ok=1
check "missing: line 5 of an empty file puts the caret on line 1" "$ok"
stop

temp_root="$(getconf DARWIN_USER_TEMP_DIR)TemporaryItems"

stray_temp() {
  [ -n "$(find "$temp_root" -name "$1" 2>/dev/null)" ]
}

mkdir -p "$temp_root/NSIRD_Glance_probe"
: > "$temp_root/NSIRD_Glance_probe/stray-probe.ts"
ok=0
stray_temp stray-probe.ts && ok=1
check "missing: the temp check sees a stray file named like the app's temp" "$ok"
rm -f "$temp_root/NSIRD_Glance_probe/stray-probe.ts"
rmdir "$temp_root/NSIRD_Glance_probe"
ok=0
! stray_temp stray-probe.ts && ok=1
check "missing: the temp check is quiet once the stray file is gone" "$ok"

appears() {
  local name="$1" kind="$2" path="$missing/$1"
  run_edit "$path" --wait-ms 2500 --type x --save --wait-ms 500 --quit-after
  expect_log "quick-window title=$name subtitle=.* edited=0" 20
  case "$kind" in
    folder) mkdir "$path"; printf 'keep\n' > "$path/inner.txt" ;;
    link) ln -s "$missing/link-target" "$path" ;;
    file) printf 'keep\n' > "$path" ;;
  esac
  local ok=0
  expect_log "edit-save-failed" 20 && expect_log "edit-steps-done" 10 && ok=1
  check "missing: $kind at the path makes the save fail" "$ok"
  ok=0
  ! grep -q "glance: edit-saved" "$log" \
    && [ "$(grep -E 'glance: quick-window title='"$name"' .* edited=' "$log" | tail -1 | grep -c 'edited=1')" = 1 ] && ok=1
  check "missing: $kind at the path leaves the edit dirty" "$ok"
  ok=0
  case "$kind" in
    folder) [ -d "$path" ] && [ "$(cat "$path/inner.txt")" = keep ] && [ "$(ls "$path" | wc -l | tr -d ' ')" = 1 ] && ok=1 ;;
    link) [ -L "$path" ] && [ "$(readlink "$path")" = "$missing/link-target" ] && [ ! -e "$missing/link-target" ] && ok=1 ;;
    file) [ "$(cat "$path")" = keep ] && ok=1 ;;
  esac
  check "missing: $kind at the path is untouched" "$ok"
  ok=0
  [ -z "$(ls -A "$missing" | grep -E '^\.')" ] && [ -z "$(find "$tmp" -name "$name" -not -path "$missing/$name" -not -path "$missing/$name/*")" ] \
    && ! stray_temp "$name" && ok=1
  check "missing: $kind at the path leaves no temp file" "$ok"
  stop
}

appears folder-new.ts folder
appears link-new.ts link
appears file-new.ts file

run_edit "$missing/empty.ts" --save --quit-after
ok=0
expect_log "edit-saved sha=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" 20 && ok=1
check "missing: saving an empty new window creates an empty file" "$ok"
ok=0
[ -f "$missing/empty.ts" ] && [ ! -s "$missing/empty.ts" ] && ok=1
check "missing: empty.ts exists and is empty" "$ok"
stop

run_edit "$missing/menu.ts" --find x --dump-menu
ok=0
expect_log "menu: +Save " 20 && ! grep -qE "glance: menu: +Save .*\\(disabled\\)" "$log" && ok=1
check "missing: Save is enabled in the menu for a new file with no edits" "$ok"
stop

run_edit "$missing/undo.ts" --type x --wait-ms 300 --undo --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
before "quick-window title=undo.ts subtitle=.* edited=1" "undo-done" \
  && [ "$(grep -E 'glance: quick-window title=undo.ts .* edited=' "$log" | tail -1 | grep -c 'edited=0')" = 1 ] && ok=1
check "missing: type then undo in an empty new window gives edited=0" "$ok"
ok=0
[ ! -e "$missing/undo.ts" ] && ! grep -q "glance: edit-saved" "$log" && ok=1
check "missing: type then undo does not create the file" "$ok"
stop

run_edit "$missing/twice.ts" --type x --save --type y --save --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
[ "$(grep -c 'glance: edit-saved' "$log")" = 2 ] && ! grep -q "edit-save-failed" "$log" && ok=1
check "missing: type, save, type, save saves twice" "$ok"
ok=0
[ "$(cat "$missing/twice.ts")" = xy ] && ok=1
check "missing: twice.ts holds the last text" "$ok"
stop

mkdir -p "$missing/rodir"
chmod 555 "$missing/rodir"
run_edit "$missing/rodir/n.ts" --type x --save --answer discard --wait-ms 500 --dump-text "$missing/rodir.dump" --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
expect_log "edit-save-failed .*Permission denied" 5 && expect_log "edit-alert title=Couldn't save n.ts ids=quickEdit.saveError.discard,quickEdit.saveError.stay" 5 && ok=1
check "missing: a new file in a 555 folder fails with a permission reason and shows the sheet" "$ok"
ok=0
[ ! -e "$missing/rodir/n.ts" ] && [ -f "$missing/rodir.dump" ] && [ ! -s "$missing/rodir.dump" ] \
  && grep -q "glance: edit-discarded" "$log" \
  && [ "$(grep -E 'glance: quick-window title=n.ts .* edited=' "$log" | tail -1 | grep -c 'edited=0')" = 1 ] && ok=1
check "missing: discard of a file that never existed clears to empty and the file stays missing" "$ok"
stop
chmod 755 "$missing/rodir"

appears_discard() {
  local name="$1" content="$2" path="$missing/$1"
  run_edit "$path" --wait-ms 2500 --type x --save --answer discard --wait-ms 500 --dump-text "$missing/$name.dump" --quit-after
  expect_log "quick-window title=$name subtitle=.* edited=0" 20
  printf "$content" > "$path"
  expect_log "edit-steps-done" 20 || true
}

appears_discard appear-d.ts 'keep\n'
ok=0
grep -q "glance: edit-discarded" "$log" && cmp -s "$missing/appear-d.ts" "$missing/appear-d.ts.dump" && [ "$(cat "$missing/appear-d.ts")" = keep ] \
  && [ "$(grep -E 'glance: quick-window title=appear-d.ts .* edited=' "$log" | tail -1 | grep -c 'edited=0')" = 1 ] && ok=1
check "missing: discard when the file appeared loads the disk text and gives edited=0" "$ok"
stop

appears_discard appear-b.ts 'a\0b\n'
ok=0
expect_log "edit-discard-failed reason=binary" 5 && ! grep -q "glance: edit-discarded" "$log" \
  && [ "$(grep -E 'glance: quick-window title=appear-b.ts .* edited=' "$log" | tail -1 | grep -c 'edited=1')" = 1 ] \
  && [ "$(cat "$missing/appear-b.ts.dump")" = x ] && ok=1
check "missing: discard when the file appeared as binary keeps the edit and logs the reason" "$ok"
stop
