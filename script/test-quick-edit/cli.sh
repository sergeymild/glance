test_copy
cli="$copy/Contents/Resources/glance"
cli_dir="$tmp/cli"
stub="$cli_dir/stub"
mkdir -p "$cli_dir/with space" "$cli_dir/bin" "$cli_dir/other" "$stub"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "$OPEN_LOG"\nexit "${OPEN_RC:-0}"\n' > "$stub/open"
chmod +x "$stub/open"
open_log="$cli_dir/open.log"
cli_cmd() {
  GLANCE_APP="${GLANCE_APP-$copy}" GLANCE_OPEN_FLAGS=-g GLANCE_ARGS="--support-dir $support" "$@"
}
cli_ps() {
  ps -Ao command= | grep -F -- "--support-dir $support" | grep -v grep | sed 's/$/ /' || true
}
cli_stub() {
  rm -f "$open_log"
  OPEN_LOG="$open_log" PATH="$stub:$PATH" cli_cmd "$@"
}

ok=0
[ -x "$app/Contents/Resources/glance" ] && codesign --verify --deep "$app" 2>/dev/null && ok=1
check "cli: the script is executable in the bundle and the signature is valid" "$ok"

printf 'one\n' > "$cli_dir/f.ts"
: > "$log"
code=0
arm
cli_cmd "$cli" "$cli_dir/f.ts" || code=$?
ok=0
expect_log "quick-window title=f.ts" 20 && [ "$code" = 0 ] \
  && cli_ps | grep -qF -- "$copy/Contents/MacOS/Glance" \
  && cli_ps | grep -qF -- "--edit $cli_dir/f.ts " && ok=1
check "cli: glance f.ts starts a process with --edit <absolute path> and opens the window" "$ok"
stop

printf 'two\n' > "$cli_dir/with space/g h.ts"
: > "$log"
arm
cli_cmd "$cli" "$cli_dir/with space/g h.ts" || true
ok=0
expect_log "quick-window title=g h.ts" 20 && cli_ps | grep -qF -- "--edit $cli_dir/with space/g h.ts " && ok=1
check "cli: a path with a space works" "$ok"
stop

: > "$log"
arm
(cd "$cli_dir/other" && cli_cmd "$cli" ../f.ts) || true
ok=0
expect_log "quick-window title=f.ts" 20 && cli_ps | grep -qF -- "--edit $cli_dir/other/../f.ts " && ok=1
check "cli: a relative path resolves against the working folder" "$ok"
stop

: > "$log"
arm
cli_cmd "$cli" "$cli_dir/f.ts:7" "$cli_dir/with space/g h.ts" || true
ok=0
expect_log "edit-args=2" 20 && cli_ps | grep -qF -- "--edit $cli_dir/f.ts:7 --edit $cli_dir/with space/g h.ts " && ok=1
check "cli: several files and :N go as several --edit arguments in one process" "$ok"
stop

code=0
err="$(cli_cmd "$cli" "$cli_dir" 2>&1 > /dev/null)" || code=$?
ok=0
[ "$code" = 2 ] && [ -n "$err" ] && ok=1
check "cli: a folder gives code 2 and a message on stderr" "$ok"

code=0
err="$(cli_cmd "$cli" "$cli_dir/missing/new.ts" 2>&1 > /dev/null)" || code=$?
ok=0
[ "$code" = 1 ] && [ -n "$err" ] && ok=1
check "cli: a missing file in a missing folder gives code 1" "$ok"

code=0
err="$(GLANCE_APP="$cli_dir/Nope.app" cli_cmd "$cli" "$cli_dir/f.ts" 2>&1 > /dev/null)" || code=$?
ok=0
[ "$code" != 0 ] && [ -n "$err" ] && ok=1
check "cli: a bundle that does not exist gives a non-zero code and the stderr of open" "$ok"

code=0
out="$("$cli" --help)" || code=$?
ok=0
[ "$code" = 0 ] && printf '%s' "$out" | grep -q "usage: glance" && ok=1
check "cli: --help prints usage and exits 0" "$ok"

: > "$log"
arm
cli_cmd "$cli" || true
ok=0
expect_log "main-window-created" 20 && cli_ps | grep -qF -- "--support-dir $support" && ok=1
check "cli: glance with no arguments starts Glance" "$ok"
stop

cli_stub "$cli" || true
ok=0
[ -f "$open_log" ] && ! grep -qx -- "-n" "$open_log" && grep -qx -- "-a" "$open_log" && ok=1
check "cli: no files means open without -n" "$ok"
cli_stub "$cli" "$cli_dir/f.ts" || true
ok=0
grep -qx -- "-n" "$open_log" && grep -qx -- "--edit" "$open_log" && ok=1
check "cli: files mean open with -n" "$ok"
code=0
OPEN_RC=7 cli_stub "$cli" "$cli_dir/f.ts" || code=$?
check "cli: the exit code of open is passed through" "$([ "$code" = 7 ] && echo 1 || echo 0)"

code=0
err="$(cli_stub "$cli" "$cli_dir/f.ts" --help 2>&1 > /dev/null)" || code=$?
ok=0
[ "$code" = 64 ] && [ "$err" = "glance: unknown option --help" ] && [ ! -f "$open_log" ] && ok=1
check "cli: an option after a file is refused with code 64 and nothing starts" "$ok"
code=0
err="$(cli_stub "$cli" -x 2>&1 > /dev/null)" || code=$?
ok=0
[ "$code" = 64 ] && [ "$err" = "glance: unknown option -x" ] && [ ! -f "$open_log" ] && ok=1
check "cli: an unknown option is refused with code 64" "$ok"
code=0
cli_stub "$cli" -h > /dev/null || code=$?
check "cli: -h as the first argument exits 0" "$([ "$code" = 0 ] && echo 1 || echo 0)"

printf 'w\n' > "$cli_dir/-weird.txt"
: > "$log"
arm
(cd "$cli_dir" && cli_cmd "$cli" -- -weird.txt) || true
ok=0
expect_log "quick-window title=-weird.txt" 20 && cli_ps | grep -qF -- "--edit $cli_dir/-weird.txt " && ok=1
check "cli: -- ends options and the next argument is a file" "$ok"
stop

cli_stub "$cli" "$cli_dir/f.ts:0" || true
ok=0
grep -qx -- "--edit" "$open_log" && grep -qxF -- "$cli_dir/f.ts:0" "$open_log" && ok=1
check "cli: :0 is not stripped and goes through" "$ok"
mkdir -p "$cli_dir/d"
code=0
cli_stub "$cli" "$cli_dir/d:0" 2>/dev/null || code=$?
check "cli: d:0 with a folder d is a new file, not a folder" "$([ "$code" = 0 ] && echo 1 || echo 0)"

ln -s "$cli" "$cli_dir/bin/glance"
: > "$log"
arm
(unset GLANCE_APP; GLANCE_OPEN_FLAGS=-g GLANCE_ARGS="--support-dir $support" "$cli_dir/bin/glance" "$cli_dir/f.ts") || true
ok=0
expect_log "quick-window title=f.ts" 20 && cli_ps | grep -qF -- "$copy/Contents/MacOS/Glance --support-dir" \
  && cli_ps | grep -qF -- "--edit $cli_dir/f.ts " && ok=1
check "cli: through a symlink without GLANCE_APP the bundle is the one holding the script" "$ok"
stop
"$lsregister" -u "$copy" 2>/dev/null || true
