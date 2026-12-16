refuse="$tmp/refuse"
mkdir -p "$refuse/folder"
mkfifo "$refuse/pipe"
ln -s "$refuse/nowhere" "$refuse/dangling"
ln -s "$refuse/loop-b" "$refuse/loop-a"
ln -s "$refuse/loop-a" "$refuse/loop-b"
printf "one\n" > "$refuse/ok.txt"

run_edit "$refuse/folder"
ok=0
expect_log "quick-edit: refused path=$refuse/folder reason=directory" 20 && expect_log "quick-edit: alert id=quickEdit.refused" 5 && ok=1
check "refuse: a folder is refused with reason=directory and the alert id" "$ok"
ok=0
! grep -q "glance: quick-window" "$log" && gone_within 10 && ok=1
check "refuse: no window opens and the process is gone after 2 s" "$ok"
stop

run_edit "$refuse/pipe"
ok=0
expect_log "quick-edit: refused path=$refuse/pipe reason=not-regular" 20 && expect_log "quick-edit: alert id=quickEdit.refused" 5 && ok=1
check "refuse: a FIFO is refused with reason=not-regular" "$ok"
ok=0
gone_within 10 && ok=1
check "refuse: the process is gone after a FIFO" "$ok"
stop

run_edit "$refuse/dangling"
ok=0
expect_log "quick-edit: refused path=$refuse/dangling reason=missing" 20 && ok=1
check "refuse: a dangling symlink is refused with reason=missing" "$ok"
ok=0
! grep -q "reason=symlink" "$log" && gone_within 10 && ok=1
check "refuse: a dangling symlink is not reported as a symlink and the process is gone" "$ok"
stop

run_edit "$refuse/loop-a"
ok=0
expect_log "quick-edit: refused path=$refuse/loop-a reason=unreadable" 20 && ok=1
check "refuse: a symlink loop is refused with reason=unreadable" "$ok"
ok=0
! grep -q "reason=symlink" "$log" && gone_within 10 && ok=1
check "refuse: a symlink loop is not reported as a symlink and the process is gone" "$ok"
stop

run_edit "$refuse/ok.txt" "$refuse/folder"
ok=0
expect_log "quick-window title=ok.txt subtitle=.* edited=0" 20 && expect_log "quick-edit: refused path=$refuse/folder reason=directory" 5 \
  && expect_log "quick-edit: alert id=quickEdit.refused" 5 && ok=1
check "refuse: a file plus a folder opens the file and logs the refusal" "$ok"
sleep 2
ok=0
alive && ! grep -q "glance: quick-window title=ok.txt closed" "$log" && ok=1
check "refuse: a file plus a folder keeps the process and the window alive" "$ok"
stop

limit_lines=100000
limit_bytes=$((16 * 1024 * 1024))
printf 'one\ntwo\n' | iconv -t UTF-16 > "$refuse/utf16.txt"
printf 'one\ntwo\n' | iconv -t UTF-16LE | { printf '\xff\xfe'; cat; } > "$refuse/utf16le.txt"
printf 'one\ntwo\n' | iconv -t UTF-16BE | { printf '\xfe\xff'; cat; } > "$refuse/utf16be.txt"
printf 'one\ntwo\n' | iconv -t UTF-32LE | { printf '\xff\xfe\x00\x00'; cat; } > "$refuse/utf32le.txt"
printf 'one\ntwo\n' | iconv -t UTF-32BE | { printf '\x00\x00\xfe\xff'; cat; } > "$refuse/utf32be.txt"
printf 'ab\0cd\n' > "$refuse/nul.bin"
printf 'a\rb\n' > "$refuse/cr.txt"
head -c 20001 /dev/zero | tr '\0' a > "$refuse/long.txt"
head -c 20000 /dev/zero | tr '\0' a > "$refuse/long-ok.txt"
yes x | head -n "$limit_lines" | perl -pe "chomp if eof" > "$refuse/lines-ok.txt" || true
yes x | head -n $((limit_lines + 1)) | perl -pe "chomp if eof" > "$refuse/lines-over.txt" || true
yes "$(head -c 255 /dev/zero | tr '\0' a)" | head -c "$limit_bytes" > "$refuse/bytes-ok.txt" || true
yes "$(head -c 255 /dev/zero | tr '\0' a)" | head -c $((limit_bytes + 1)) > "$refuse/bytes-over.txt" || true
printf 'secret\n' > "$refuse/locked.txt"
chmod 000 "$refuse/locked.txt"
: > "$refuse/empty.txt"

refused_case() {
  local name="$1" reason="$2" read="$3" label="$4"
  run_edit "$refuse/$name"
  ok=0
  expect_log "quick-edit: refused path=$refuse/$name reason=$reason" 30 && expect_log "edit-check-read=$read" 5 \
    && ! grep -q "glance: quick-window" "$log" && ok=1
  check "refuse: $label is refused with reason=$reason and edit-check-read=$read" "$ok"
  ok=0
  gone_within 10 && ok=1
  check "refuse: the process is gone after $label" "$ok"
  stop
}

refused_case nul.bin binary 1 "a NUL byte in the first 8 KB"
refused_case utf16.txt not-utf8 1 "a UTF-16 file made by iconv"
refused_case utf16le.txt not-utf8 1 "a UTF-16LE file with a BOM"
refused_case utf16be.txt not-utf8 1 "a UTF-16BE file with a BOM"
refused_case utf32le.txt not-utf8 1 "a UTF-32LE file with a BOM"
refused_case utf32be.txt not-utf8 1 "a UTF-32BE file with a BOM"
refused_case cr.txt unusual-line-breaks 1 "a lone CR"
refused_case long.txt line-too-long 1 "a line of 20001 characters"
refused_case lines-over.txt too-many-lines 1 "the line limit plus one"
refused_case bytes-over.txt too-large 0 "the byte limit plus one"
refused_case locked.txt unreadable 0 "a file with mode 000"

opened_case() {
  local name="$1" pattern="$2" label="$3"
  run_edit "$refuse/$name"
  ok=0
  expect_log "quick-window title=$name subtitle=.* edited=0" 40 && expect_log "$pattern" 20 \
    && ! grep -q "reason=" "$log" && ok=1
  check "refuse: $label opens" "$ok"
  rss=$(ps -o rss= -p "$(cat "$support/glance.pid")" | tr -d ' ')
  echo "rss-kb after open of $name: $rss"
  stop
}

opened_case empty.txt "quick-first-frame-ms=.* lines=1$" "an empty file with lines=1"
opened_case long-ok.txt "edit-check-read=1" "a line of exactly 20000 characters"
opened_case lines-ok.txt "quick-first-frame-ms=.* lines=$limit_lines$" "a file of exactly the line limit"
opened_case bytes-ok.txt "edit-check-read=1" "a file of exactly the byte limit"
