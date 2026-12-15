make_filter_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  git -C "$dir" remote add origin "git@github.com:octo/demo.git"
  seq 1 10 | sed 's/^/line /' > "$dir/a.txt"
  printf 'gone\n' > "$dir/c.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m init
  git -C "$dir" checkout -q -b feature
  sed -i '' -e 's/^line 3$/line three/' -e '/^line 5$/d' "$dir/a.txt"
  printf 'new\n' > "$dir/b.txt"
  printf 'newer\n' > "$dir/e.txt"
  git -C "$dir" rm -q c.txt
  git -C "$dir" add -A
  git_in "$dir" commit -q -m work
  git -C "$dir" checkout -q -b other main
  sed -i '' 's/^line 2$/line two/' "$dir/a.txt"
  printf 'f\n' > "$dir/f.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m side
  git -C "$dir" checkout -q main
}

make_filter_findings_repo() {
  local dir="$1"
  make_agent_repo "$dir"
  git -C "$dir" checkout -q feature
  printf 'plain\n' > "$dir/c.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m more
  git -C "$dir" checkout -q main
}

filter_rows() {
  grep -oE "id=commit\.fileRow label=[a-z]\.txt" "$1" | sed 's/.*label=//' | tr '\n' ',' | sed 's/,$//'
}

filter_count() {
  sed -nE 's/.*id=review\.fileCount .*value=(.*)$/\1/p' "$1" | head -1
}

filter_run() {
  local name="$1" rows="$2" count="$3" desc="$4"
  shift 4
  local ax="$tmp/ax-filter-$name.txt" ok=0
  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 "$@" --capture --dump-ax "$ax"
  expect_log "dump-ax=" 40 && [ "$(filter_rows "$ax")" = "$rows" ] && [ "$(filter_count "$ax")" = "$count" ] && ok=1
  check "$desc" "$ok"
  stop
}

area_filter() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  source "$areas_dir/submit.sh"
  source "$areas_dir/threads.sh"
  source "$areas_dir/agent.sh"
  local repo="$tmp/filter-repo" fakes="$tmp/filter-fakes" ok ax
  make_filter_repo "$repo"
  rm -f "$support/ReviewDrafts.json" "$support/ReviewMarks.json" "$support/ReviewFindings.json"
  make_threads_fakes "$fakes" "$repo"

  filter_run all "a.txt,b.txt,c.txt,e.txt" "4 files" "no filter: 4 files, the header counts them plainly"
  filter_run new "b.txt,e.txt" "2 of 4 files" "status filter New: 2 of 4 files" --set-filter new
  filter_run modified "a.txt" "1 of 4 files" "status filter Modified: 1 of 4 files" --set-filter modified
  filter_run multi "a.txt,c.txt" "2 of 4 files" "two statuses combine as OR: Modified and Deleted" --set-filter modified,deleted
  filter_run comments "a.txt" "1 of 4 files" "With comments: only the file with threads" --set-filter comments
  filter_run both "a.txt" "1 of 4 files" "With comments and Modified combine" --set-filter comments,modified
  ax="$tmp/ax-filter-none.txt"
  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --set-filter comments,new --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ -z "$(filter_rows "$ax")" ] && [ "$(filter_count "$ax")" = "0 of 4 files" ] && expect_ax "$ax" "id=review.noMatches" && ok=1
  check "With comments and New together match nothing and say so" "$ok"
  stop

  ax="$tmp/ax-filter-keep.txt"
  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --review-select a.txt --set-filter modified,new --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "id=diff.path .*value=a.txt" && expect_ax "$ax" "id=review.fileList .*selectedRow=0" && ok=1
  check "the selected file stays selected while it is still visible" "$ok"
  stop

  ax="$tmp/ax-filter-move.txt"
  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --review-select a.txt --set-filter new --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "id=diff.path .*value=b.txt" && expect_ax "$ax" "id=review.fileList .*selectedRow=0" && ok=1
  check "a selected file that gets hidden hands the selection to the first visible one" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  ax="$tmp/ax-filter-follow.txt"
  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --review-comment b.txt:1 "temporary" --set-filter comments --wait-ms 600 \
    --review-delete-comment 0 --wait-ms 1200 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ "$(filter_rows "$ax")" = "a.txt" ] && expect_ax "$ax" "id=diff.path .*value=a.txt" && ok=1
  check "when the only draft of the selected file is deleted under With comments, the selection moves to a visible file" "$ok"
  stop
  rm -f "$support/ReviewDrafts.json"

  ax="$tmp/ax-filter-popover.txt"
  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --show-filter --wait-ms 1200 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "id=filter.new .*label=New files \(2\)" && expect_ax "$ax" "id=filter.modified .*label=Modified files \(1\)" \
    && expect_ax "$ax" "id=filter.deleted .*label=Deleted files \(1\)" && expect_ax "$ax" "id=filter.renamed .*label=Renamed files \(0\)" \
    && expect_ax "$ax" "id=filter.comments .*label=With comments \(1\)" && expect_ax "$ax" "id=filter.findings .*label=With findings \(0\)" \
    && ! expect_ax "$ax" "id=filter.clear" && ok=1
  check "the menu counts every status, With comments (1) and With findings (0), and has no Clear" "$ok"
  stop

  ax="$tmp/ax-filter-popover-on.txt"
  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --set-filter comments --show-filter --wait-ms 1200 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "id=filter.clear" && [ "$(filter_rows "$ax")" = "a.txt" ] && [ "$(filter_count "$ax")" = "1 of 4 files" ] && ok=1
  check "a filter set while the menu is open narrows the list and Clear appears" "$ok"
  stop

  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --show-filter --wait-ms 1200 --capture-to "$tmp/pop-before" --press-filter modified --wait-ms 800 --capture-to "$tmp/pop-after"
  frames() {
    grep -E "AXPopover|id=filter.popover|id=filter.(new|comments) " "$1" | sed -E 's/^ *//; s/ label=[^=]* frame=/ frame=/; s/ enabled.*//'
  }
  ok=0
  expect_log "edit-steps-done" 40 && [ -n "$(frames "$tmp/pop-before.ax.txt")" ] && expect_ax "$tmp/pop-after.ax.txt" "id=filter.modified .*value=1" && expect_ax "$tmp/pop-after.ax.txt" "id=filter.clear" \
    && [ "$(sed -nE 's/.*glance: popover-frame=(.*)$/\1/p' "$log" | sort -u | wc -l | tr -d ' ')" = 1 ] && [ "$(frames "$tmp/pop-before.ax.txt")" = "$(frames "$tmp/pop-after.ax.txt")" ] && ok=1
  check "clicking a row in the Review menu does not move or resize the popover or its rows" "$ok"
  stop

  ax="$tmp/ax-filter-branch.txt"
  run "$repo" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --set-filter new --review-set-branch other --wait-ms 1500 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ "$(filter_rows "$ax")" = "a.txt,f.txt" ] && [ "$(filter_count "$ax")" = "2 files" ] && ok=1
  check "changing the branch resets the filter" "$ok"
  stop

  ok=0
  only_fakes_ran "$fakes" && ok=1
  check "only the fakes were run, never a real gh" "$ok"

  for mode in light dark; do
    run "$repo" --appearance "$mode" --review-branch feature --tools-path "$fakes" --wait-ms 1200 --set-filter comments --show-filter --wait-ms 1200 \
      --capture --snapshot "$shots/review-filter-$mode.png"
    ok=0
    expect_log "snapshot=" 40 && [ -s "$shots/review-filter-$mode.png" ] && ok=1
    check "screenshot of the Review filter menu in $mode" "$ok"
    stop
  done

  repo="$tmp/filter-agent-repo"
  fakes="$tmp/filter-agent-fakes"
  make_filter_findings_repo "$repo"
  make_agent_fakes "$fakes"
  ax="$tmp/ax-filter-findings.txt"
  run "$repo" --review-branch feature --review-base main --tools-path "$fakes" --review-run-agent claude --set-filter findings --show-filter --wait-ms 1200 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-agent done findings=2" 40 && expect_log "dump-ax=" 40 && [ "$(filter_rows "$ax")" = "a.txt,b.txt" ] \
    && [ "$(filter_count "$ax")" = "2 of 3 files" ] && expect_ax "$ax" "id=filter.findings .*label=With findings \(2\)" && ok=1
  check "With findings: only the files with findings, the menu counts them" "$ok"
  stop
}
