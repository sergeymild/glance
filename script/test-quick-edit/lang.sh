lang="$tmp/lang"
mkdir -p "$lang"
cat > "$lang/known.ts" <<'TS'
export function handler(input: string): number {
  const value = { key: 1, other: "text" }
  // comment here
  return input.length + value.key
}
TS
for n in $(seq 1 100); do
  printf 'const value%s = { key: %s, other: "text" } // line %s\n' "$n" "$n" "$n"
done > "$lang/big.ts"
: > "$lang/empty.ts"
printf 'alpha beta\ngamma delta\n' > "$lang/plain.xyz"
cp "$lang/plain.xyz" "$lang/plain.before"

run_edit "$lang/big.ts" --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
expect_log "quick-highlight-ms=[0-9]+" 5 && value="$(grep -oE 'quick-highlight-ms=[0-9]+' "$log" | head -1 | cut -d= -f2)" \
  && [ "$value" -ge 0 ] && [ "$value" -le 150 ] && [ "$(grep -c 'quick-highlight-ms=' "$log")" = 1 ] && ok=1
check "lang: quick-highlight-ms of a 100-line .ts file is within 150 ms of the frame" "$ok"
echo "info: big.ts quick-highlight-ms=${value:-none}"
stop

run_edit "$lang/empty.ts" --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
expect_log "quick-highlight-ms=[0-9]+" 5 && [ "$(grep -c 'quick-highlight-ms=' "$log")" = 1 ] && ok=1
check "lang: an empty .ts file logs the highlight marker" "$ok"
stop

run_edit "$lang/known.ts" --check-highlight --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
expect_log "quick-first-frame-ms=" 5 && expect_log "quick-highlight-ms=[0-9]+" 5 && before "quick-first-frame-ms=" "quick-highlight-ms=" && ok=1
check "lang: a .ts file is highlighted after the first frame" "$ok"
ok=0
expect_log "edit-highlight-fresh=ok" 5 && ok=1
check "lang: a .ts file passes --check-highlight" "$ok"
echo "info: $(grep -oE 'quick-first-frame-ms=[0-9]+' "$log" | head -1) $(grep -oE 'quick-highlight-ms=[0-9]+' "$log" | head -1)"
stop

run_edit "$lang/plain.xyz" --toggle-comment --wait-ms 300 --quit-after
expect_log "edit-steps-done" 20 || true
ok=0
expect_log "quick-window title=plain.xyz" 5 && ! expect_log "quick-highlight-ms=" 2 && ok=1
check "lang: a .xyz file opens as plain text with no highlight" "$ok"
ok=0
expect_log "toggle-comment-disabled" 5 && ! grep -q "glance: comment-selection" "$log" && ok=1
check "lang: Toggle Comment is disabled for a .xyz file" "$ok"
ok=0
cmp -s "$lang/plain.xyz" "$lang/plain.before" && ok=1
check "lang: the .xyz file is unchanged" "$ok"
stop
