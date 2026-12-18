view_f() {
  grep "glance: diff-view " "$log" | sed -n "$1p" | sed -nE "s/.* $2=([^ ]*).*/\1/p"
}

area_clean() {
  local repo="$tmp/clean-review-repo" ok
  make_drafts_repo "$repo"
  rm -f "$support/ReviewDrafts.json"

  run "$repo" --review-branch feature --review-select a.txt --clean-file --wait-ms 800 --check-view \
    --review-gutter 6-7 --review-type "after the deletion" --review-press review.commentEditor.save --capture
  expect_log "edit-steps-done" 60 || true
  ok=0
  [ "$(view_f 1 clean)" = 0 ] && [ "$(view_f 1 hunks)" -gt 0 ] && [ "$(view_f 1 button)" = hidden ] \
    && [ "$(view_f 1 menuClean)" = 0 ] && ok=1
  check "Review tab: with the clean file option on the diff stays a diff, the clean button is hidden and the menu item is disabled" "$ok"
  ok=0
  [ "$(jq -r '.[][0] | [.side, .start, .end, .startOld, .endOld, .startNew, .endNew] | join(",")' "$support/ReviewDrafts.json")" = "new,6,7,7,8,6,7" ] && ok=1
  check "Review tab: a gutter comment made with the clean file option on keeps the old and new line numbers" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  run "$repo" --review-branch feature --review-select a.txt --expand 1 --wait-ms 800 --check-view \
    --toggle-clean-file --wait-ms 800 --check-view --toggle-clean-file --wait-ms 800 --check-view
  expect_log "edit-steps-done" 60 || true
  ok=0
  [ "$(view_f 1 rows)" -gt 0 ] && [ "$(view_f 2 rows)" = "$(view_f 1 rows)" ] && [ "$(view_f 3 rows)" = "$(view_f 1 rows)" ] \
    && [ "$(grep -c 'glance: diff-expand-ms=' "$log")" = 1 ] && ok=1
  check "Review tab: toggling the clean file option keeps the expanded context and does not expand again" "$ok"
  stop
}
