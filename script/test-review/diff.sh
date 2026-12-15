make_diff_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  seq 1 20 | sed 's/^/line /' > "$dir/a.txt"
  printf 'gone\n' > "$dir/c.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m init
  fork="$(git -C "$dir" rev-parse HEAD)"
  git -C "$dir" checkout -q -b feature
  sed -i '' 's/^line 5$/line five/' "$dir/a.txt"
  printf 'new\n' > "$dir/b.txt"
  git -C "$dir" rm -q c.txt
  git -C "$dir" add -A
  git_in "$dir" commit -q -m work
  tip="$(git -C "$dir" rev-parse HEAD)"
  git -C "$dir" checkout -q main
  printf 'later\n' > "$dir/later.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m "main moved on"
}

area_diff() {
  local repo="$tmp/diff-repo" fork tip ok
  make_diff_repo "$repo"

  run "$repo" --review-branch feature --dump-ax "$tmp/ax-review.txt"
  ok=0
  expect_log "review-files count=3 base=${fork:0:7} head=${tip:0:7}" 30 && expect_log "dump-ax=" 20 && ok=1
  check "files of feature against main: 3, merge-base and head named" "$ok"
  ok=0
  expect_ax "$tmp/ax-review.txt" "id=review.fileList" && expect_ax "$tmp/ax-review.txt" "id=review.branchPicker" \
    && expect_ax "$tmp/ax-review.txt" "id=review.basePicker" && expect_ax "$tmp/ax-review.txt" "id=tabs.review" && ok=1
  check "AX dump has review.fileList, review.branchPicker, review.basePicker and tabs.review" "$ok"
  ok=1
  grep -q "later.txt" "$tmp/ax-review.txt" && ok=0
  grep -q "glance: review-files count=[^3]" "$log" && ok=0
  check "a later commit on main does not show up" "$ok"
  ok=0
  grep -qE "glance: review-open-ms=[0-9]+" "$log" && ok=1
  check "review-open-ms is logged" "$ok"
  stop

  run "$repo" --review-branch feature --review-select b.txt --review-select c.txt --review-select a.txt
  ok=0
  expect_log "review-diff path=a.txt rows=10" 30 && expect_log "review-diff path=b.txt rows=2" 20 \
    && expect_log "review-diff path=c.txt rows=2" 20 && expect_log "edit-steps-done" 20 && ok=1
  check "selecting each file logs its diff rows (a.txt 10, b.txt 2, c.txt 2)" "$ok"
  stop

  run "$repo" --review-branch feature --review-base main --dump-ax "$tmp/ax-edit.txt"
  ok=0
  expect_log "dump-ax=" 30 && ! expect_ax "$tmp/ax-edit.txt" "id=diff.edit|id=diff.save" && ok=1
  check "the diff in Review is read-only (no Edit or Save)" "$ok"
  stop

  run "$repo" --review-branch main --review-base feature
  ok=0
  expect_log "review-files count=1 " 30 && ok=1
  check "swapping branch and base compares from their merge-base" "$ok"
  stop

  run "$repo" --review-branch nope --dump-ax "$tmp/ax-nope.txt"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-nope.txt" "id=review.error" && ok=1
  check "an unknown branch shows an error instead of files" "$ok"
  stop

  for mode in light dark; do
    run "$repo" --appearance "$mode" --review-branch feature --snapshot "$shots/review-$mode.png"
    ok=0
    expect_log "snapshot=" 30 && [ -s "$shots/review-$mode.png" ] && ok=1
    check "screenshot of Review in $mode" "$ok"
    stop
  done
}
