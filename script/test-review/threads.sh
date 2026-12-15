make_threads_fakes() {
  local dir="$1" repo="$2" head
  make_submit_fakes "$dir" "$repo"
  head="$(git -C "$repo" rev-parse feature)"
  cp "$areas_dir"/fixtures/threads/*.json "$dir/fixtures/"
  sed -i '' "s/HEADSHA/$head/g" "$dir/fixtures/projects_group_sub_demo_merge_requests_3_discussions.json"
}

threads_lines() {
  python3 -I - "$1" <<'PY'
import re, sys
last = None
found = []
for line in open(sys.argv[1]):
    if 'id=review.thread.remote ' in line:
        found.append(last)
        continue
    match = re.search(r'label=line (\d+),', line)
    if match:
        last = match.group(1)
print(','.join(str(item) for item in found))
PY
}

threads_loads() {
  grep -c "glance: review-threads count=" "$log" || true
}

threads_calls() {
  jq -c "$2" -s "$1/calls.jsonl"
}

threads_ok() {
  [ "$(threads_calls "$1" "$2")" = true ]
}

area_threads() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local gh_repo="$tmp/threads-gh" gl_repo="$tmp/threads-gl" fakes="$tmp/threads-fakes" ok ax
  make_submit_repo "$gh_repo" "git@github.com:octo/demo.git"
  make_submit_repo "$gl_repo" "https://gitlab.com/group/sub/demo.git"
  rm -f "$support/ReviewDrafts.json" "$support/ReviewMarks.json"

  make_threads_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-threads-gh.txt"
  run "$gh_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads \
    --capture --dump-ax "$ax" --snapshot "$shots/step4-light.png"
  ok=0
  expect_log "review-threads count=5 inline=3 general=2 outdated=1" 40 && ok=1
  check "github: 5 threads are loaded, 3 inline, 2 general, 1 outdated" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(grep -c 'id=review\.thread\.remote ' "$ax")" = 3 ] && ok=1
  check "github: the AX dump has 3 remote thread rows" "$ok"
  ok=0
  [ "$(threads_lines "$ax")" = "3,6,7" ] && ok=1
  check "github: the threads sit under lines 3, 6 and 7 (the outdated one at the nearest line to 9)" "$ok"
  ok=0
  expect_ax "$ax" "id=review.thread.remote label=bob: Why three\? / ann: Because it reads better\." && ok=1
  check "github: an open thread shows every note with its author" "$ok"
  ok=0
  expect_ax "$ax" "id=review.thread.remote label=Resolved thread, 1 comments" \
    && expect_ax "$ax" "id=review.thread.summary .*value=Resolved . 1 comment" && ok=1
  check "github: the resolved thread is collapsed to a one-line summary" "$ok"
  ok=0
  expect_ax "$ax" "id=review.thread.remote label=bob: This line moved away\. \(outdated\)" \
    && expect_ax "$ax" "id=review.thread.outdated .*value=Outdated" && ok=1
  check "github: the outdated thread is tagged Outdated" "$ok"
  ok=0
  expect_ax "$ax" "id=review.thread.expand " && [ "$(grep -c 'id=review\.thread\.reply ' "$ax")" = 2 ] && ok=1
  check "github: open threads have Reply, the collapsed one has Expand" "$ok"
  ok=0
  [ "$(grep -c 'id=review\.general\.comment ' "$ax")" = 2 ] && expect_ax "$ax" "id=review.discussion.title .*value=Discussion \(2\)" && ok=1
  check "github: the panel lists the 2 general comments" "$ok"
  ok=0
  python3 -I - "$ax" <<'PY' && ok=1
import re, sys
labels = [m.group(1) for m in (re.search(r'id=review\.general\.comment label=(.*) frame=', l) for l in open(sys.argv[1])) if m]
assert labels == ['bob: Looks good overall.', 'ann: Please add a test.'], labels
PY
  check "github: general comments are listed oldest first, newest last" "$ok"
  ok=0
  expect_ax "$ax" "id=review.thread.remote .*" && ! expect_ax "$ax" "id=review.note .*Couldn't load discussions" && ok=1
  check "github: there is no load error" "$ok"
  ok=0
  only_fakes_ran "$fakes" && ok=1
  check "github: only the fakes were run, never a real gh" "$ok"
  stop

  make_threads_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads \
    --capture --snapshot "$shots/step4-dark.png"
  ok=0
  expect_log "snapshot=" 40 && [ -s "$shots/step4-dark.png" ] && [ -s "$shots/step4-light.png" ] && ok=1
  check "light and dark screenshots with an open, a resolved and an outdated thread" "$ok"
  stop

  make_threads_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-threads-reload.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-reload --review-reload --wait-ms 500 \
    --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ "$(threads_loads)" = 3 ] && ok=1
  check "reloading twice loads three times in total" "$ok"
  ok=0
  [ "$(grep -c 'id=review\.thread\.remote ' "$ax")" = 3 ] && [ "$(grep -c 'id=review\.general\.comment ' "$ax")" = 2 ] && ok=1
  check "reloading twice does not duplicate threads or general comments" "$ok"
  stop

  make_threads_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-fetched --wait-ms 800
  ok=0
  expect_log "review-threads count=5" 40 && sleep 1.5 && [ "$(threads_loads)" = 2 ] && ok=1
  check "a finished fetch reloads the threads" "$ok"
  stop

  make_threads_fakes "$fakes" "$gh_repo"
  jq '.data.repository.pullRequest.reviewThreads.nodes[2].path = "gone.txt"' "$fakes/fixtures/graphql_reviewThreads.json" > "$fakes/fixtures/t.tmp"
  mv "$fakes/fixtures/t.tmp" "$fakes/fixtures/graphql_reviewThreads.json"
  ax="$tmp/ax-threads-outside.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ "$(grep -c 'id=review\.thread\.remote ' "$ax")" = 2 ] && [ "$(grep -c 'id=review\.general\.comment ' "$ax")" = 3 ] && ok=1
  check "a thread on a file outside the diff is listed in the panel, not in the diff" "$ok"
  ok=0
  expect_ax "$ax" "id=review.general.comment label=bob on gone.txt:9 . Outdated: This line moved away\." && ok=1
  check "the panel entry names the file and line and is marked Outdated" "$ok"
  stop

  make_threads_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-threads-reply.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-press review.thread.reply --review-type "Thanks, fixed." --review-press review.thread.replyEditor.send --wait-ms 800 \
    --capture --dump-ax "$ax"
  ok=0
  expect_log "review-thread reply thread=PRRT_one note=PRRC_new" 40 && ok=1
  check "github: Reply opens the editor and Send posts it to the first thread" "$ok"
  ok=0
  threads_ok "$fakes" '
    [.[] | select(.argv | index("graphql")) | select(.argv | index("id=PRRT_one")) | select(.argv | index("body=Thanks, fixed."))] as $r
    | ($r | length) == 1
    and ($r[0].argv | join(" ") | contains("addPullRequestReviewThreadReply"))
    and (($r[0].argv | index("id=PRRT_one")) as $i | $r[0].argv[$i - 1] == "-f")' && ok=1
  check "github: the fake got the thread-reply mutation with the thread id and the body" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.thread.remote label=bob: Why three\? / ann: Because it reads better\. / me: Thanks, fixed\." \
    && ! expect_ax "$ax" "id=review.thread.replyEditor " && ok=1
  check "github: the returned note is appended to the thread and the editor is gone" "$ok"
  stop

  make_threads_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-threads-resolve.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-resolve 0 --review-unresolve 1 --wait-ms 500 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-thread resolved thread=PRRT_one" 40 && expect_log "review-thread unresolved thread=PRRT_two" 20 && ok=1
  check "github: resolve and unresolve are logged" "$ok"
  ok=0
  threads_ok "$fakes" '
    [.[] | select(.argv | index("graphql"))] as $g
    | ([$g[] | select(.argv | index("id=PRRT_one")) | select(.argv | join(" ") | contains("resolveReviewThread(") and (contains("unresolveReviewThread") | not))] | length) == 1
    and ([$g[] | select(.argv | index("id=PRRT_two")) | select(.argv | join(" ") | contains("unresolveReviewThread("))] | length) == 1' && ok=1
  check "github: the fake got resolveReviewThread for the first thread and unresolveReviewThread for the second" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.thread.remote label=Resolved thread, 2 comments" \
    && [ "$(grep -c 'id=review\.thread\.summary ' "$ax")" = 1 ] && ok=1
  check "github: the resolved thread collapses and the unresolved one opens" "$ok"
  stop

  make_threads_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-threads-interval-ms 500 --wait-ms 3500
  ok=0
  expect_log "review-threads-tick active=true" 40 && sleep 3 && [ "$(threads_loads)" -ge 3 ] && ok=1
  check "the timer reloads the threads while the Review tab is shown" "$ok"
  stop

  make_threads_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-threads-interval-ms 1000 \
    --wait-ms 1800 --switch-tab history --wait-ms 4500
  ok=0
  expect_log "review-threads-timer stopped" 40 && sleep 3 && ok=1
  check "the timer stops when the Review tab is left" "$ok"
  ok=0
  python3 -I - "$log" <<'PY' && ok=1
import sys
lines = open(sys.argv[1]).read().splitlines()
stop = next(i for i, l in enumerate(lines) if 'review-threads-timer stopped' in l)
assert not any('review-threads-tick' in l or 'review-threads count=' in l for l in lines[stop:]), 'the timer ran after the tab was left'
PY
  check "no tick and no thread load happens once the Review tab is not shown" "$ok"
  stop

  make_threads_fakes "$fakes" "$gl_repo"
  ax="$tmp/ax-threads-gl.txt"
  run "$gl_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  ok=0
  expect_log "review-threads count=5 inline=3 general=2 outdated=1" 40 && ok=1
  check "gitlab: 5 threads are loaded, 3 inline, 2 general, 1 outdated (the system note is dropped)" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(threads_lines "$ax")" = "3,6,7" ] && ok=1
  check "gitlab: the threads sit under lines 3, 6 and 7" "$ok"
  ok=0
  expect_ax "$ax" "id=review.thread.remote label=Resolved thread, 1 comments" \
    && expect_ax "$ax" "id=review.thread.remote label=bob: This line moved away\. \(outdated\)" \
    && [ "$(grep -c 'id=review\.general\.comment ' "$ax")" = 2 ] && ok=1
  check "gitlab: the resolved thread is collapsed, the outdated one is tagged, 2 general comments are listed" "$ok"
  stop

  make_threads_fakes "$fakes" "$gl_repo"
  ax="$tmp/ax-threads-gl-reply.txt"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-reply 0 "Thanks, fixed." --review-press review.thread.resolve --review-unresolve 1 --wait-ms 500 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-thread reply thread=d1d1 note=21" 40 && expect_log "review-thread unresolved thread=d2d2" 40 && ok=1
  check "gitlab: a reply step posts to the thread" "$ok"
  ok=0
  threads_ok "$fakes" '
    [.[] | select(.argv | index("POST")) | {path: (.argv | last), body: (.stdin | fromjson)}] as $p
    | ($p | length) == 1
    and $p[0].path == "projects/group%2Fsub%2Fdemo/merge_requests/3/discussions/d1d1/notes"
    and $p[0].body == {body: "Thanks, fixed."}' && ok=1
  check "gitlab: the fake got POST notes on discussion d1d1 with the body" "$ok"
  ok=0
  threads_ok "$fakes" '
    [.[] | select(.argv | index("PUT")) | {path: (.argv | last), body: (.stdin | fromjson)}] as $p
    | ($p | map(.path)) == [
        "projects/group%2Fsub%2Fdemo/merge_requests/3/discussions/d1d1",
        "projects/group%2Fsub%2Fdemo/merge_requests/3/discussions/d2d2"
      ]
    and ($p | map(.body.resolved)) == [true, false]' && ok=1
  check "gitlab: the Resolve button sends PUT resolved true, unresolve sends PUT resolved false" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.thread.remote label=Resolved thread, 3 comments" && ok=1
  check "gitlab: the new note shows in the thread before it collapses" "$ok"
  stop

  FAKE_FAIL_POST=1 make_threads_fakes "$fakes" "$gl_repo"
  ax="$tmp/ax-threads-gl-fail.txt"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-press review.thread.reply --review-type "keep this text" --review-press review.thread.replyEditor.send --wait-ms 800 \
    --capture --dump-ax "$ax"
  ok=0
  expect_log "review-thread reply-failed thread=d1d1 reason=boom" 40 && ok=1
  check "gitlab: a failed reply is logged" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.thread.replyEditor.error .*value=boom" \
    && expect_ax "$ax" "id=review.thread.replyEditor " && ok=1
  check "gitlab: the error is shown inside the reply editor, which stays open" "$ok"
  stop
}
