panel_frame() {
  sed -nE "s/.*id=$2 .*frame=(-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/p" "$1" | ${3:-head -1}
}

panel_long() {
  local fakes="$1"
  jq --argjson table "$(jq -c '.[0].body_html' "$fakes/fixtures/repos_octo_demo_issues_7_comments.json")" \
    '[range(39) | {id: (700 + .), body: "**audit \(.)**", body_html: $table, created_at: "2026-12-03T10:\(10 + .):00Z", updated_at: "2026-12-03T10:\(10 + .):00Z", user: {login: "audit-bot"}}]
      + [{id: 800, body: "the end", body_html: "<p>the end</p>", created_at: "2026-12-03T11:30:00Z", updated_at: "2026-12-03T11:30:00Z", user: {login: "last-bot"}}]' \
    -n > "$fakes/fixtures/comments.new"
  mv "$fakes/fixtures/comments.new" "$fakes/fixtures/repos_octo_demo_issues_7_comments.json"
}

panel_close() {
  local fakes="$1" state="$2"
  jq --arg state "$state" '.[0].state = "closed" | .[0].merged_at = (if $state == "merged" then "2026-12-01T10:00:00Z" else null end)' \
    "$fakes/fixtures/repos_octo_demo_pulls.json" > "$fakes/fixtures/pulls.new"
  mv "$fakes/fixtures/pulls.new" "$fakes/fixtures/repos_octo_demo_pulls.json"
}

panel_readonly_ok() {
  local ax="$1"
  ! expect_ax "$ax" "id=review.submit " && ! expect_ax "$ax" "id=review.markReviewed " && ! expect_ax "$ax" "id=review.agentPicker " \
    && ! expect_ax "$ax" "id=review.runAgent " && ! expect_ax "$ax" "id=review.applyFixes " && ! expect_ax "$ax" "id=review.thread.reply " \
    && ! expect_ax "$ax" "id=review.thread.resolve "
}

area_panel() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local gh_repo="$tmp/panel-gh" gl_repo="$tmp/panel-gl" fakes="$tmp/panel-fakes" ok ax scroll title last window
  make_submit_repo "$gh_repo" "git@github.com:octo/demo.git"
  make_submit_repo "$gl_repo" "https://gitlab.com/group/sub/demo.git"
  rm -f "$support/ReviewDrafts.json" "$support/ReviewMarks.json" "$support/ReviewHTML.json"

  make_rich_fakes "$fakes" "$gh_repo"
  panel_long "$fakes"
  ax="$tmp/ax-panel-scroll.txt"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --wait-ms 2000 \
    --review-scroll-panel-bottom --capture --dump-ax "$ax" --snapshot "$shots/review-panel-scroll-dark.png"
  expect_log "dump-ax=" 60
  ok=0
  [ "$(grep -c 'id=review.general.comment ' "$ax")" = 40 ] && ok=1
  check "panel: 40 comments are listed" "$ok"
  scroll="$(panel_frame "$ax" review.panel.scroll)"
  window="$(sed -nE 's/^ *AXWindow .*frame=(-?[0-9]+),(-?[0-9]+) ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/p' "$ax" | head -1)"
  last="$(panel_frame "$ax" review.general.comment 'tail -1')"
  title="$(panel_frame "$ax" review.title)"
  ok=0
  [ -n "$scroll" ] && [ -n "$last" ] && echo "$scroll $last" | awk '{ exit !($6 >= $2 - 2 && $6 + $8 <= $2 + $4 + 2) }' && ok=1
  check "panel: after scrolling to the end the last comment is inside the panel's visible rect (scroll: $scroll, last: $last)" "$ok"
  ok=0
  grep 'id=review.general.comment ' "$ax" | tail -1 | grep -q "label=last-bot: the end" && ok=1
  check "panel: the last comment is the newest one" "$ok"
  ok=0
  [ -n "$scroll" ] && [ -n "$window" ] && echo "$scroll $window" | awk '{ d = $2 - $6; exit !(d >= -2 && d <= 2) }' && ok=1
  check "panel: the scroll view's bottom is the window's bottom (scroll: $scroll, window: $window)" "$ok"
  ok=0
  [ -n "$scroll" ] && [ -n "$title" ] && echo "$scroll $title" | awk '{ exit !($6 >= $2 + $4) }' && ok=1
  check "panel: the header scrolled out above the visible rect (scroll: $scroll, title: $title)" "$ok"
  ok=0
  expect_log "snapshot=" 20 && [ -s "$shots/review-panel-scroll-dark.png" ] && ok=1
  check "panel: scrolled screenshot written" "$ok"
  stop

  make_rich_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-panel-top.txt"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-found --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  expect_ax "$ax" "id=review.submit " && expect_ax "$ax" "id=review.markReviewed " && expect_ax "$ax" "id=review.agentPicker " \
    && expect_ax "$ax" "id=review.runAgent " && ! expect_ax "$ax" "id=review.state " && ok=1
  check "panel: an open pull request keeps its review actions and shows no state badge" "$ok"
  stop

  for state in merged closed; do
    make_rich_fakes "$fakes" "$gh_repo"
    panel_close "$fakes" "$state"
    ax="$tmp/ax-panel-$state.txt"
    run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-read-only \
      --capture --dump-ax "$ax" --snapshot "$shots/review-$state-dark.png"
    expect_log "dump-ax=" 60
    ok=0
    panel_readonly_ok "$ax" && ok=1
    check "panel: $state github pull request has no submit, mark, AI review or thread actions" "$ok"
    ok=0
    local word=Merged
    [ "$state" = closed ] && word=Closed
    expect_ax "$ax" "id=review.state .*value=.*$word" && expect_ax "$ax" "id=review.thread.remote " && expect_ax "$ax" "id=review.general.comment " && ok=1
    check "panel: $state github pull request shows a $word badge and keeps its threads and discussion" "$ok"
    ok=0
    [ -s "$shots/review-$state-dark.png" ] && ok=1
    check "panel: $state screenshot written" "$ok"
    stop
  done

  make_threads_fakes "$fakes" "$gl_repo"
  jq '.[0].state = "merged"' "$fakes/fixtures/projects_group_sub_demo_merge_requests.json" > "$fakes/fixtures/mrs.new"
  mv "$fakes/fixtures/mrs.new" "$fakes/fixtures/projects_group_sub_demo_merge_requests.json"
  jq '.state = "merged"' "$fakes/fixtures/projects_group_sub_demo_merge_requests_3.json" > "$fakes/fixtures/mr.new"
  mv "$fakes/fixtures/mr.new" "$fakes/fixtures/projects_group_sub_demo_merge_requests_3.json"
  ax="$tmp/ax-panel-gl.txt"
  run "$gl_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-read-only --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  panel_readonly_ok "$ax" && expect_ax "$ax" "id=review.general.comment " && expect_ax "$ax" "id=review.thread.remote " && expect_ax "$ax" "id=review.state .*value=.*Merged" && ok=1
  check "panel: a merged gitlab merge request is read-only with a Merged badge" "$ok"
  stop

  make_rich_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-panel-flip.txt"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-threads-interval-ms 1000 --review-wait-read-only \
    --capture --dump-ax "$ax"
  expect_log "review-found " 60
  panel_close "$fakes" merged
  expect_log "review-read-only" 60
  expect_log "dump-ax=" 60
  ok=0
  panel_readonly_ok "$ax" && expect_ax "$ax" "id=review.thread.remote " && expect_ax "$ax" "id=review.state .*value=.*Merged" && ok=1
  check "panel: a pull request that gets merged while open turns read-only after the timer reload" "$ok"
  stop

  make_rich_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-panel-drafts.txt"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-threads-interval-ms 1000 \
    --review-comment a.txt:3 "draft one" --review-comment a.txt:4 "draft two" --review-wait-read-only --capture --dump-ax "$ax"
  expect_log "review-draft added path=a.txt side=new lines=3" 60
  expect_log "review-draft added path=a.txt side=new lines=4" 60
  panel_close "$fakes" merged
  expect_log "review-read-only" 60
  expect_log "dump-ax=" 60
  ok=0
  expect_ax "$ax" "id=review.note .*value=2 unsent drafts" && ! expect_ax "$ax" "id=review.submit " && ok=1
  check "panel: drafts written before the pull request got merged stay stored, are counted as unsent and cannot be submitted" "$ok"
  ok=0
  grep -q "draft one" "$support/ReviewDrafts.json" && ok=1
  check "panel: the drafts are still in the store" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_rich_fakes "$fakes" "$gh_repo"
  panel_close "$fakes" merged
  ax="$tmp/ax-panel-refused.txt"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-found --review-reload \
    --review-comment a.txt:3 "refused draft" --review-reply 0 "refused reply" --review-resolve 0 --review-submit comment --review-summary "refused summary" \
    --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  expect_log "review-draft refused spec=a.txt:3 reason=read-only" 5 && ! grep -q "refused draft" "$support/ReviewDrafts.json" 2> /dev/null \
    && ! expect_ax "$ax" "id=review.note .*unsent" && ok=1
  check "panel: a merged pull request refuses new drafts in the model" "$ok"
  ok=0
  threads_ok "$fakes" '[.[] | select(.tool != null and ((.argv | index("POST")) != null or (.argv | join(" ") | contains("mutation"))))] | length == 0' && ok=1
  check "panel: a reply, a resolve and a review are never sent to a merged pull request" "$ok"
  ok=0
  ! expect_ax "$ax" "id=review.submitPreview" && ok=1
  check "panel: the submit sheet does not open for a merged pull request" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_rich_fakes "$fakes" "$gh_repo"
  panel_close "$fakes" merged
  ax="$tmp/ax-panel-flags.txt"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --show-filter --review-wait-filter --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  expect_ax "$ax" "id=filter.comments " && ! expect_ax "$ax" "id=filter.findings " && ok=1
  check "panel: the filter menu of a merged pull request has no With findings" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_rich_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-panel-sheet.txt"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-threads-interval-ms 1000 \
    --review-comment a.txt:3 "late draft" --review-submit comment --review-wait-read-only --review-submit-send --capture --dump-ax "$ax"
  expect_log "review-draft added path=a.txt side=new lines=3" 60
  expect_log "review-verdicts available" 60
  panel_close "$fakes" merged
  expect_log "review-submit-closed reason=read-only" 60
  expect_log "review-submit-send" 60
  expect_log "review-submit refused read-only" 60
  expect_log "dump-ax=" 60
  ok=0
  grep -q "glance: review-submit-closed reason=read-only" "$log" && grep -q "glance: review-verdicts available" "$log" \
    && ! expect_ax "$ax" "id=review.submitPreview" && expect_ax "$ax" "id=review.state .*value=.*Merged" && ! grep -q "glance: review-submit verdict=" "$log" && ok=1
  check "panel: the submit sheet closes when the pull request gets merged while it is open" "$ok"
  ok=0
  threads_ok "$fakes" '[.[] | select(.tool != null and (.argv | join(" ") | contains("/reviews")) and (.argv | index("POST")) != null)] | length == 0' && ok=1
  check "panel: nothing is posted to the reviews endpoint while the sheet closes because the pull request got merged" "$ok"
  stop
}
