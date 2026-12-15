make_submit_repo() {
  local dir="$1" url="$2"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  seq 1 10 | sed 's/^/line /' > "$dir/a.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m init
  [ -n "$url" ] && git -C "$dir" remote add origin "$url"
  git -C "$dir" checkout -q -b feature
  sed -i '' -e 's/^line 3$/line three/' -e '/^line 5$/d' "$dir/a.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m work
}

make_submit_fakes() {
  local dir="$1" repo="${2:-}" head
  rm -rf "${dir:?}"
  mkdir -p "$dir"
  cp "$areas_dir"/fakes/* "$dir/"
  cp -R "$areas_dir/fixtures" "$dir/fixtures"
  if [ -n "$repo" ]; then
    head="$(git -C "$repo" rev-parse feature)"
    jq --arg s "$head" '.[0].head.sha = $s' "$dir/fixtures/repos_octo_demo_pulls.json" > "$dir/fixtures/pulls.tmp"
    mv "$dir/fixtures/pulls.tmp" "$dir/fixtures/repos_octo_demo_pulls.json"
    jq --arg s "$head" '.sha = $s | .diff_refs.head_sha = $s' "$dir/fixtures/projects_group_sub_demo_merge_requests_3.json" > "$dir/fixtures/mr.tmp"
    mv "$dir/fixtures/mr.tmp" "$dir/fixtures/projects_group_sub_demo_merge_requests_3.json"
  fi
  {
    echo "FAKE_LOG=$dir/calls.jsonl"
    echo "FAKE_FIXTURES=$dir/fixtures"
    [ -n "${FAKE_FAIL_POST:-}" ] && echo "FAKE_FAIL_POST=$FAKE_FAIL_POST"
    [ -n "${FAKE_USER:-}" ] && echo "FAKE_USER=$FAKE_USER"
    [ -n "${FAKE_APPROVED:-}" ] && echo "FAKE_APPROVED=$FAKE_APPROVED"
  } > "$dir/fake.env"
  : > "$dir/calls.jsonl"
}

submit_count_ax() {
  grep -cE "$2" "$1" 2>/dev/null || true
}

submit_only_fakes() {
  local total outside
  total="$(grep -c "tool-run path=" "$log" || true)"
  outside="$(grep "tool-run path=" "$log" | grep -vc "path=$1/" || true)"
  [ "$total" -gt 0 ] && [ "$outside" = 0 ]
}

submit_ok() {
  [ "$(jq -c "$2" -s "$1/calls.jsonl")" = true ]
}

submit_posts() {
  echo '[.[] | select(.tool != null and (.argv | index("POST")))] | map({path: (.argv | last), body: (.stdin | fromjson? // null)})'
}

area_submit() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local gh_repo="$tmp/submit-gh" gl_repo="$tmp/submit-gl" none_repo="$tmp/submit-none" fakes="$tmp/submit-fakes" ok ax
  local sha
  sha="$(printf 'a.txt' | shasum | cut -d' ' -f1)"
  local reviews="repos/octo/demo/pulls/7/reviews"
  local disc="projects/group%2Fsub%2Fdemo/merge_requests/3/discussions"
  make_submit_repo "$gh_repo" "git@github.com:octo/demo.git"
  make_submit_repo "$gl_repo" "https://gitlab.com/group/sub/demo.git"
  make_submit_repo "$none_repo" ""
  git -C "$gh_repo" branch develop main
  rm -f "$support/ReviewDrafts.json" "$support/ReviewMarks.json"

  make_submit_fakes "$fakes" "$gh_repo"
  python3 -I - "$fakes/fixtures/repos_octo_demo_pulls.json" <<'PY2'
import json, sys
path = sys.argv[1]
data = json.load(open(path))
data[0]["base"]["ref"] = "develop"
json.dump(data, open(path, "w"))
PY2
  run "$gh_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt --wait-ms 2500 \
    --review-comment a.txt:3 "single line" --review-comment a.txt:5-7 "range comment" \
    --capture --dump-ax "$tmp/ax-panel.txt" --snapshot "$shots/step3b-panel-light.png"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$tmp/ax-panel.txt" "id=review.title .*value=#7 Add the thing" \
    && expect_ax "$tmp/ax-panel.txt" "id=review.meta .*value=ann" \
    && expect_ax "$tmp/ax-panel.txt" "id=review.target .*value=Target branch: develop" \
    && expect_ax "$tmp/ax-panel.txt" "id=review.open " && ok=1
  check "panel shows the PR title, number, author, state, target and an open link" "$ok"
  ok=0
  expect_ax "$tmp/ax-panel.txt" "id=review.submit .*enabled=true" && expect_ax "$tmp/ax-panel.txt" "id=review.markReviewed " && ok=1
  check "panel has Submit (enabled) and Mark as reviewed" "$ok"
  ok=0
  expect_ax "$tmp/ax-panel.txt" "id=review.note .*value=2 draft comments" && ok=1
  check "panel counts the 2 drafts" "$ok"
  ok=0
  expect_log "review-found kind=github number=7 target=develop state=open" 5 && expect_log "review-base develop" 5 && ok=1
  check "the PR is found and the base switches from the default to its target branch" "$ok"
  stop

  make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --wait-ms 2500 --capture --snapshot "$shots/step3b-panel-dark.png"
  ok=0
  expect_log "snapshot=" 40 && [ -s "$shots/step3b-panel-dark.png" ] && ok=1
  check "screenshot of the review panel in dark" "$ok"
  stop

  make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-submit approve --review-return --wait-ms 300 --capture --dump-ax "$tmp/ax-return.txt" --answer cancel
  ok=0
  expect_log "review-return" 40 && expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-return.txt" "id=review.submitPreview.send " \
    && grep "id=review.summary " "$tmp/ax-return.txt" | grep -q 'value=.*\\n' && ok=1
  check "Return in the summary inserts a newline and the sheet stays open" "$ok"
  ok=0
  submit_ok "$fakes" '[.[] | select(.argv | index("POST"))] | length == 0' && ok=1
  check "Return in the summary sends nothing" "$ok"
  stop

  make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-submit approve --capture --answer cancel --dump-ax "$tmp/ax-sheet.txt" --snapshot "$shots/step3b-sheet-light.png"
  ok=0
  expect_log "review-verdicts available=approve,requestChanges,comment" 40 && expect_log "dump-ax=" 30 && ok=1
  check "github: the preview offers Approve, Request changes and Comment" "$ok"
  ok=0
  expect_ax "$tmp/ax-sheet.txt" "id=review.submitPreview " && expect_ax "$tmp/ax-sheet.txt" "id=review.verdict " \
    && expect_ax "$tmp/ax-sheet.txt" "id=review.submitPreview.send " && expect_ax "$tmp/ax-sheet.txt" "id=review.submitPreview.cancel " && ok=1
  check "the preview sheet has the verdict picker, Send and Cancel" "$ok"
  sleep 1
  ok=0
  submit_ok "$fakes" '[.[] | select(.argv | index("POST"))] | length == 0' && ok=1
  check "github: Cancel in the preview posts nothing" "$ok"
  stop

  ok=0
  [ "$(submit_count_ax "$tmp/ax-sheet.txt" 'id=review\.submitPreview\.draft ')" -ge 2 ] \
    && expect_ax "$tmp/ax-sheet.txt" "label=a.txt:3" && expect_ax "$tmp/ax-sheet.txt" "label=a.txt:5-7" && ok=1
  check "the preview lists both drafts as file:lines" "$ok"
  ok=0
  grep -q "single line" "$support/ReviewDrafts.json" && grep -q "range comment" "$support/ReviewDrafts.json" && ok=1
  check "github: Cancel keeps both drafts" "$ok"
  stop

  make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-submit approve --capture --answer cancel --snapshot "$shots/step3b-sheet-dark.png"
  ok=0
  expect_log "snapshot=" 40 && [ -s "$shots/step3b-sheet-dark.png" ] && ok=1
  check "screenshot of the preview sheet in dark" "$ok"
  stop

  make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-submit approve --review-summary "ship it" --answer send
  ok=0
  expect_log "review-submit verdict=approve comments=2 posted=2" 40 && ok=1
  check "github: Send submits both drafts with APPROVE" "$ok"
  ok=0
  submit_ok "$fakes" "$(submit_posts) | length == 1 and .[0].path == \"$reviews\" and .[0].body == {
      commit_id: \"$(git -C "$gh_repo" rev-parse feature)\",
      event: \"APPROVE\",
      body: \"ship it\",
      comments: [
        {path: \"a.txt\", line: 3, side: \"RIGHT\", body: \"single line\"},
        {path: \"a.txt\", line: 7, side: \"RIGHT\", start_line: 5, start_side: \"RIGHT\", body: \"range comment\"}
      ]
    }" && ok=1
  check "github: one POST review with commit_id, APPROVE and both comments (single line, range with start_line/start_side)" "$ok"
  ok=0
  ! grep -q "single line\|range comment" "$support/ReviewDrafts.json" && ok=1
  check "github: posted drafts are gone from the store" "$ok"
  ok=0
  submit_only_fakes "$fakes" && ok=1
  check "github: only the fakes were run, never a real gh" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  FAKE_USER=ann make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-submit approve --capture --answer cancel --dump-ax "$tmp/ax-own.txt"
  ok=0
  expect_log "review-verdicts available=comment$" 40 && expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-own.txt" "id=review.note .*value=This is your own pull request" && ok=1
  check "github: on your own PR Approve and Request changes are unavailable" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_submit_fakes "$fakes" "$gh_repo"
  jq --arg s "$(git -C "$gh_repo" rev-parse main)" '.[0].head.sha = $s' "$fakes/fixtures/repos_octo_demo_pulls.json" > "$fakes/fixtures/repos_octo_demo_pulls.second.json"
  echo "FAKE_SWITCH=3" >> "$fakes/fake.env"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-comment a.txt:3 "single line" --review-submit comment --answer send
  ok=0
  expect_log "review-submit refused reason=plan-changed" 40 && ok=1
  check "pull request head moved after the preview: Send refuses" "$ok"
  ok=0
  submit_ok "$fakes" "$(submit_posts) | length == 0" && ok=1
  check "pull request head moved after the preview: nothing was posted" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_submit_fakes "$fakes" "$gl_repo"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-comment a.txt:4 "context line" --review-comment a.txt:2-3 "added range" \
    --review-submit approve --answer send
  ok=0
  expect_log "review-submit verdict=approve comments=2 posted=2" 40 && ok=1
  check "gitlab: Send submits both drafts and approves" "$ok"
  ok=0
  submit_ok "$fakes" "$(submit_posts) | map(.path) == [
      \"$disc\", \"$disc\",
      \"projects/group%2Fsub%2Fdemo/merge_requests/3/approve\"
    ]" && ok=1
  check "gitlab: two discussions, then the approve endpoint" "$ok"
  ok=0
  submit_ok "$fakes" "$(submit_posts) | .[0].body == {
      body: \"context line\",
      position: {
        position_type: \"text\",
        base_sha: \"1111111111111111111111111111111111111111\",
        start_sha: \"2222222222222222222222222222222222222222\",
        head_sha: \"$(git -C "$gl_repo" rev-parse feature)\",
        old_path: \"a.txt\",
        new_path: \"a.txt\",
        old_line: 4,
        new_line: 4
      }
    }" && ok=1
  check "gitlab: a context-line draft sends old_line and new_line" "$ok"
  ok=0
  submit_ok "$fakes" "$(submit_posts) | .[1].body.position.line_range == {
      start: {old_line: 2, new_line: 2, line_code: \"${sha}_2_2\", type: null},
      end: {new_line: 3, line_code: \"${sha}_4_3\", type: \"new\"}
    } and (.[1].body.position | has(\"old_line\") | not) and .[1].body.position.new_line == 3" && ok=1
  check "gitlab: an added-line range sends line_range with line_code from the diff counters (end ${sha:0:7}_4_3), no old_line for the added line" "$ok"
  ok=0
  submit_ok "$fakes" "$(submit_posts) | .[2].body == {sha: \"$(git -C "$gl_repo" rev-parse feature)\"}" && ok=1
  check "gitlab: approve carries the head sha" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  FAKE_FAIL_POST=2 make_submit_fakes "$fakes" "$gl_repo"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-comment a.txt:4 "first draft" --review-comment a.txt:2-3 "second draft" \
    --review-submit comment --answer send --wait-ms 800 --capture --dump-ax "$tmp/ax-partial.txt"
  ok=0
  expect_log "review-submit verdict=comment comments=2 posted=1" 40 && ok=1
  check "gitlab: the second discussion fails, one was posted" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-partial.txt" "id=review.submitError .*value=boom" \
    && expect_ax "$tmp/ax-partial.txt" "id=review.submitPreview " && expect_ax "$tmp/ax-partial.txt" "id=review.submitPreview.error .*value=boom" && ok=1
  check "gitlab: after a partial send the error is shown and the sheet stays open" "$ok"
  ok=0
  ! grep -q "first draft" "$support/ReviewDrafts.json" && grep -q "second draft" "$support/ReviewDrafts.json" && ok=1
  check "gitlab: the posted draft is removed, the failed one stays" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  FAKE_APPROVED=reviewer make_submit_fakes "$fakes" "$gl_repo"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-submit revoke --answer send
  ok=0
  expect_log "review-verdicts available=comment,revoke" 40 && expect_log "review-submit verdict=revoke comments=0 posted=0" 30 && ok=1
  check "gitlab: an approved MR offers Revoke approval and sends it" "$ok"
  ok=0
  submit_ok "$fakes" "$(submit_posts) | map(.path) == [\"projects/group%2Fsub%2Fdemo/merge_requests/3/unapprove\"]" && ok=1
  check "gitlab: revoke calls the unapprove endpoint" "$ok"
  stop

  make_submit_fakes "$fakes" "$gl_repo"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt
  ok=0
  expect_log "review-found kind=gitlab number=3 target=main state=opened" 40 && ok=1
  check "gitlab: the MR is found" "$ok"
  ok=0
  submit_only_fakes "$fakes" && ok=1
  check "gitlab: only the fakes were run, never a real glab" "$ok"
  stop

  rm -f "$support/ReviewMarks.json"
  run "$none_repo" --review-branch feature --review-base main --review-select a.txt \
    --review-comment a.txt:3 "local only" --capture --dump-ax "$tmp/ax-none.txt"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$tmp/ax-none.txt" "id=review.status .*value=No pull request" \
    && expect_ax "$tmp/ax-none.txt" "id=review.submit .*enabled=false" && expect_ax "$tmp/ax-none.txt" "id=review.markReviewed .*enabled=true" && ok=1
  check "no PR: the panel says so, Submit is disabled, Mark as reviewed is available" "$ok"
  stop

  run "$none_repo" --review-branch feature --review-base main --review-mark
  ok=0
  expect_log "review-mark sha=[0-9a-f]{7} marked=true" 40 && ok=1
  check "no PR: marking the head as reviewed is logged" "$ok"
  stop
  ok=0
  sha="$(git -C "$none_repo" rev-parse feature)"
  grep -q "$sha" "$support/ReviewMarks.json" && grep -q "submit-none" "$support/ReviewMarks.json" && ok=1
  check "the mark is stored in the support dir with the repository path and the head sha" "$ok"

  run "$none_repo" --tab history --dump-ax "$tmp/ax-history.txt"
  ok=0
  expect_log "dump-ax=" 40 && [ "$(submit_count_ax "$tmp/ax-history.txt" 'id=history\.commitRow label=work, .*, reviewed')" = 1 ] \
    && [ "$(submit_count_ax "$tmp/ax-history.txt" 'id=history\.commitRow label=init, .*, reviewed')" = 0 ] && ok=1
  check "after a restart History marks the reviewed commit and only that one" "$ok"
  ok=0
  expect_ax "$tmp/ax-history.txt" "id=history.reviewedBadge" && ok=1
  check "the History row has a Reviewed badge" "$ok"
  stop

  run "$none_repo" --review-branch feature --review-base main --review-mark --review-press review.markReviewed
  ok=0
  expect_log "review-mark sha=[0-9a-f]{7} marked=false" 40 && ! grep -q "$sha" "$support/ReviewMarks.json" && ok=1
  check "pressing Mark as reviewed again unmarks the commit" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-comment a.txt:3 "will move" --review-comment a.txt:7 "will vanish"
  ok=0
  expect_log "review-draft added path=a.txt side=new lines=7$" 40 && sleep 1 && ok=1
  check "head moved: two drafts are written at the old head" "$ok"
  stop
  git -C "$gh_repo" checkout -q feature
  sed -i '' -e '1a\
extra A\
extra B' -e '/^line 8$/d' "$gh_repo/a.txt"
  git -C "$gh_repo" add -A
  git_in "$gh_repo" commit -q -m moved
  make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --wait-ms 1500 --capture --dump-ax "$tmp/ax-moved.txt"
  ok=0
  expect_log "review-drafts outdated=1" 40 && ok=1
  check "head moved: one draft is re-anchored, one is outdated" "$ok"
  ok=0
  python3 -I - "$support/ReviewDrafts.json" "$(git -C "$gh_repo" rev-parse feature)" <<'PY' && ok=1
import json, sys
drafts = [d for v in json.load(open(sys.argv[1])).values() for d in v]
by = {d["text"]: d for d in drafts}
moved = by["will move"]
gone = by["will vanish"]
assert moved["startNew"] == 5 and moved["endNew"] == 5 and moved["head"] == sys.argv[2] and not moved.get("outdated")
assert gone["outdated"] is True and gone["head"] == sys.argv[2]
PY
  check "head moved: line 3 moved to line 5, the other is marked outdated, both carry the new head" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-moved.txt" "id=review.note .*value=2 draft comments .* 1 outdated" \
    && expect_ax "$tmp/ax-moved.txt" "id=review.thread .*outdated" && ok=1
  check "head moved: the panel and the thread row show the outdated draft" "$ok"
  stop

  make_submit_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-submit comment --answer send
  ok=0
  expect_log "review-submit verdict=comment comments=1 posted=1" 40 && ok=1
  check "head moved: only the non-outdated draft is sent" "$ok"
  ok=0
  submit_ok "$fakes" "$(submit_posts) | length == 1 and .[0].body.comments == [{path: \"a.txt\", line: 5, side: \"RIGHT\", body: \"will move\"}]" && ok=1
  check "head moved: the POST carries the re-anchored line 5 only" "$ok"
  ok=0
  grep -q "will vanish" "$support/ReviewDrafts.json" && ! grep -q "will move" "$support/ReviewDrafts.json" && ok=1
  check "head moved: the outdated draft is kept locally" "$ok"
  stop
}
