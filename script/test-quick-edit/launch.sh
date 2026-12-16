launch_repo="$tmp/launch-repo"
make_repo "$launch_repo"
url_repo="$tmp/url-repo"
make_repo "$url_repo"
printf 'url\n' > "$url_repo/url-only.txt"

code=0
"$app/Contents/MacOS/Glance" --support-dir "$support" --edit > /dev/null 2>&1 || code=$?
check "launch: --edit without a path is a parse error" "$([ "$code" = 2 ] && echo 1 || echo 0)"

run "$launch_repo" --tab changes --dump-ax "$tmp/launch-ax.txt"
ok=0
expect_log "dump-ax=" 20 && grep -q "glance: prefetch-started" "$log" && grep -q "glance: repo-model-created" "$log" \
  && grep -q "glance: main-window-created" "$log" && grep -qE "glance: first-changes-ms=" "$log" \
  && expect_ax "$tmp/launch-ax.txt" "id=changes.fileList" && ok=1
check "launch: a normal launch builds the repo window" "$ok"
ok=0
before "repo-model-created" "main-window-created" && before "main-window-created" "first-changes-ms" && ok=1
check "launch: the repo model comes before the window and the window before the changes" "$ok"
stop

test_copy
ok=0
[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$copy/Contents/Info.plist")" = "$(copy_id_for "$root")" ] && ok=1
check "test copy: bundle id $copy_id" "$ok"
ok=0
[ "$(copy_id_for "$root")" != "$(copy_id_for "$root/../glance-other")" ] && ok=1
check "test copy: another worktree root gets another bundle id" "$ok"
ok=0
! /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes" "$copy/Contents/Info.plist" > /dev/null 2>&1 \
  && ! /usr/libexec/PlistBuddy -c "Print :CFBundleDocumentTypes" "$copy/Contents/Info.plist" > /dev/null 2>&1 \
  && codesign --verify "$copy" 2>/dev/null && ok=1
check "test copy: no URL or document types, signature valid" "$ok"
ok=0
[ "$(registered "$copy_id")" = 0 ] && ok=1
check "test copy: unregistered after the first launch" "$ok"

: > "$log"
url_path="$(printf '%s' "$url_repo" | perl -pe 's/([^A-Za-z0-9\/._~-])/sprintf("%%%02X", ord($1))/ge')"
arm
open -g -n -a "$copy" "glance://open?path=$url_path" --args --support-dir "$support" --dump-ax "$tmp/url-ax.txt"
ok=0
expect_log "url: open $url_repo" 20 && expect_log "dump-ax=" 20 && grep -q "glance: main-window-created" "$log" \
  && expect_ax "$tmp/url-ax.txt" "id=changes.fileList" && expect_ax "$tmp/url-ax.txt" "url-only.txt" && ok=1
check "launch: a cold glance:// launch opens the repo window with that repo" "$ok"
ok=0
[ "$(grep -c "glance: main-window-created" "$log")" = 1 ] && ok=1
check "launch: the repo window is built once on a cold glance:// launch" "$ok"
stop

printf 'plain\n' > "$tmp/launch-open.txt"
: > "$log"
arm
open -g -n -a "$copy" "$tmp/launch-open.txt" --args --support-dir "$support"
ok=0
expect_log "url: file $tmp/launch-open.txt" 20 && expect_log "main-window-created" 20 && ok=1
check "launch: an open-file event without --edit builds the repo window" "$ok"
stop
"$lsregister" -u "$copy" 2>/dev/null || true

printf 'hello\n' > "$tmp/launch-edit.txt"
run_edit "$tmp/launch-edit.txt" --repo "$launch_repo"
ok=0
expect_log "edit-args=1" 20 && sleep 2 && ! grep -q "glance: prefetch-started" "$log" \
  && ! grep -q "glance: repo-model-created" "$log" && ! grep -q "glance: main-window-created" "$log" && ok=1
check "launch: --edit parses the file and starts no prefetch, repo model or repo window" "$ok"
stop

run_edit "$tmp/launch-edit.txt" "$tmp/launch-edit.txt"
ok=0
expect_log "edit-args=2" 20 && ok=1
check "launch: --edit repeats" "$ok"
stop
