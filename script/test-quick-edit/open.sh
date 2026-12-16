outside="$tmp/outside"
mkdir -p "$outside"
printf 'first line\nsecond line\nthird line\n' > "$outside/a.txt"
folder="${outside/#$HOME/~}"

run_edit "$outside/a.txt" --appearance light --escape --snapshot "$shots/quick-open-light.png" --dump-ax "$tmp/open-ax.txt"
ok=0
expect_log "dump-ax=" 30 && expect_log "edit-steps-done" 10 \
  && expect_log "quick-window title=a.txt subtitle=$folder represented=$outside/a.txt edited=0 key=0 frame=-?[0-9]+,-?[0-9]+,900x700" 5 && ok=1
check "open: the window log has title, folder, represented path and 900x700" "$ok"
ok=0
grep -q "glance: quick-edit: repo-model=0 main-window=0 prefetch=0" "$log" && ! grep -q "glance: repo-model-created" "$log" \
  && ! grep -q "glance: main-window-created" "$log" && ! grep -q "glance: prefetch-started" "$log" && ok=1
check "open: no repo model, no repo window, no prefetch" "$ok"
ok=0
grep -qE "glance: edit-caret line=1 column=1" "$log" && ok=1
check "open: the caret is at line 1 column 1" "$ok"
ok=0
grep -qE "glance: quick-first-frame-ms=[0-9]+ epoch-ms=[0-9]+\.[0-9] lines=4" "$log" && ok=1
check "open: first frame is logged" "$ok"
echo "info: $(grep -oE 'quick-first-frame-ms=[0-9]+' "$log" | head -1)"
ok=0
expect_ax "$tmp/open-ax.txt" "id=quickEdit.window" && expect_ax "$tmp/open-ax.txt" "id=quickEdit.editorPane" \
  && expect_ax "$tmp/open-ax.txt" "id=quickEdit.editor .*value=first line\\\\nsecond line\\\\nthird line" \
  && expect_ax "$tmp/open-ax.txt" "id=quickEdit.editorGutter" && ok=1
check "open: dump has the quickEdit ids and the text" "$ok"
ok=0
! expect_ax "$tmp/open-ax.txt" "id=diff\\.editor" && ! expect_ax "$tmp/open-ax.txt" "id=changes.fileList" && ok=1
check "open: dump has no diff or changes ids" "$ok"
ok=0
! grep -q "glance: quick-window title=a.txt closed" "$log" && alive \
  && before "edit-step=escape" "dump-ax=" && expect_ax "$tmp/open-ax.txt" "id=quickEdit.window" && ok=1
check "open: Escape does not close the window" "$ok"
ok=0
[ -s "$shots/quick-open-light.png" ] && ok=1
check "open: light snapshot is not empty" "$ok"
stop

run_edit "$outside/a.txt" --appearance dark --snapshot "$shots/quick-open-dark.png"
ok=0
expect_log "snapshot=" 30 && [ -s "$shots/quick-open-dark.png" ] && ok=1
check "open: dark snapshot is not empty" "$ok"
stop

run_edit "$outside/a.txt" --close-window
ok=0
expect_log "quick-window title=a.txt closed" 20 && ok=1
check "open: --close-window closes the window" "$ok"
gone=0
for _ in $(seq 1 30); do
  alive || { gone=1; break; }
  sleep 0.2
done
check "open: the process ends after the last window closes" "$gone"
stop

mkdir -p "$outside/sub"
printf 'x\n' > "$outside/sub/rel.txt"
: > "$log"
arm
(cd "$outside" && "$app/Contents/MacOS/Glance" --support-dir "$support" --edit sub/rel.txt --close-window > /dev/null 2>&1 &)
ok=0
expect_log "quick-window title=rel.txt subtitle=$folder/sub represented=$outside/sub/rel.txt " 20 && ok=1
check "open: a relative path is made absolute" "$ok"
stop

run_edit "$outside/a.txt" --type x
ok=0
expect_log "edit-steps-done" 20 && sleep 1.5 && ! grep -q "glance: edit-step-unsupported" "$log" \
  && ! grep -q "glance: change-bars" "$log" && ok=1
check "open: typing in a file outside a repo draws no change bars" "$ok"
stop

run_edit "$outside/a.txt" --dump-menu
ok=0
expect_log "menu: .*Refresh.*\\(disabled\\)" 20 && sleep 0.5 && ! grep -q "glance: repo-model-created" "$log" && ok=1
check "open: validating the menu does not create the repo model" "$ok"
stop

run_edit "$outside/a.txt" --dump-menu
ok=0
expect_log "menu: .*Show Full File.*\\(disabled\\)" 20 && sleep 0.5 && ok=1
for title in "Open…" "Switch Repository…" "Import from GitHub Desktop" "Changes" "History" "Push" "Pull" "Fetch"; do
  grep -qE "glance: menu: +$title( .*)?  \\(disabled\\)" "$log" || ok=0
done
! grep -q "glance: repo-model-created" "$log" || ok=0
check "open: repo menu items are disabled with only quick-edit windows" "$ok"
stop

printf 'one\ntwo\nthree\n' > "$outside/b.txt:3"
printf 'one\ntwo\nthree\n' > "$outside/c.txt:0"
seq 1 20 > "$outside/a.txt"

run_edit "$outside/a.txt:12" --escape
ok=0
expect_log "edit-caret line=12 column=1" 20 && expect_log "quick-window title=a.txt " 5 && ok=1
check "open: a.txt:12 opens a.txt with the caret at line 12" "$ok"
stop

run_edit "$outside/a.txt:99" --escape
ok=0
expect_log "edit-caret line=20 column=1" 20 || expect_log "edit-caret line=21 column=1" 5 && ok=1
check "open: a line past the end puts the caret on the last line" "$ok"
stop

run_edit "$outside/b.txt:3" --escape
ok=0
expect_log "quick-window title=b.txt:3 " 20 && expect_log "edit-caret line=1 column=1" 5 && ok=1
check "open: an existing b.txt:3 opens as the whole name at line 1" "$ok"
stop

run_edit "$outside/c.txt:0"
ok=0
expect_log "quick-window title=c.txt:0 " 20 && ok=1
check "open: an existing c.txt:0 opens as the whole name" "$ok"
stop

run_edit "$outside/a.txt:0"
ok=0
sleep 3
! grep -q "quick-window title=a.txt " "$log" && ! grep -q "edit-caret line=0" "$log" && ok=1
check "open: a.txt:0 is not opened as a.txt and not as line 0" "$ok"
stop
