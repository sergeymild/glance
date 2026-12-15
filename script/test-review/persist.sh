area_persist() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  source "$areas_dir/submit.sh"
  source "$areas_dir/threads.sh"
  local repo="$tmp/persist-repo" other="$tmp/persist-other" gh_repo="$tmp/persist-gh" fakes="$tmp/persist-fakes" ok ax
  make_agent_repo "$repo"
  make_agent_repo "$other"
  rm -f "$support/ReviewDrafts.json"

  run "$repo" --review-branch feature --review-base main --review-select a.txt \
    --review-comment a.txt:3 "first" --review-set-text 0 "edited fast" --quit-after
  ok=0
  expect_log "review-draft added path=a.txt side=new lines=3$" 30 && sleep 2.5 && ok=1
  check "flush on quit: the draft is added and the app quits within the debounce window" "$ok"
  ok=0
  [ "$(jq -r '.[][0].text' "$support/ReviewDrafts.json")" = "edited fast" ] && ok=1
  check "flush on quit: the text edited just before quitting is on disk" "$ok"
  stop
  ax="$tmp/ax-persist.txt"
  run "$repo" --review-branch feature --review-base main --review-select a.txt --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.thread label=Line 3: edited fast" && ok=1
  check "flush on quit: after a restart the edited draft is shown" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  run "$repo" --review-branch feature --review-base main --review-select a.txt \
    --review-comment a.txt:3 "first" --review-set-text 0 "edited at switch" --open-repo "$other"
  ok=0
  expect_log "review-drafts flushed count=1" 30 && ok=1
  check "flush on repo switch: the pending save is written when another repo is opened" "$ok"
  ok=0
  [ "$(jq -r 'to_entries[0].value[0].text' "$support/ReviewDrafts.json")" = "edited at switch" ] && [ "$(jq -r 'length' "$support/ReviewDrafts.json")" = 1 ] && ok=1
  check "flush on repo switch: the text is stored under the first repo, nothing under the second" "$ok"
  stop

  make_submit_repo "$gh_repo" "git@github.com:octo/demo.git"
  make_threads_fakes "$fakes" "$gh_repo"
  jq '.data.repository.pullRequest.reviewThreads.nodes[0].comments.nodes += [{"id":"PRRC_x","body":"extra note","createdAt":"2026-12-03T10:00:00Z","author":{"login":"carl"}}]
    | .data.repository.pullRequest.reviewThreads.nodes[2].comments.nodes[0].body = "changed later"' \
    "$fakes/fixtures/graphql_reviewThreads.json" > "$fakes/fixtures/graphql_reviewThreads.second.json"
  ax="$tmp/ax-persist-reply.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-press review.thread.reply --review-type "half typed reply" --review-reload --wait-ms 600 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ "$(threads_loads)" = 2 ] && expect_ax "$ax" "id=review.thread.remote label=bob: Why three\? / ann: Because it reads better\. / carl: extra note" && ok=1
  check "reply text: the reload brought the changed threads around the open reply editor" "$ok"
  ok=0
  expect_ax "$ax" "id=review.thread.replyEditor " && expect_ax "$ax" "id=review.thread.replyEditor.text .*value=half typed reply" && ok=1
  check "reply text: the reply editor is still open and keeps the text typed before the reload" "$ok"
  stop
}
