make_code_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  printf '%s\n' 'fn a() {' '  one' '}' 'fn b() {' '  two' '}' 'fn c() {' '  three' '}' > "$dir/code.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m init
  git -C "$dir" checkout -q -b feature
  sed -i '' 's/^  one$/  ONE/' "$dir/code.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m work
}

fix_posts() {
  echo '[.[] | select(.tool != null and (.argv | index("POST")))] | map({path: (.argv | last), body: (.stdin | fromjson? // null)})'
}

fix_ok() {
  [ "$(jq -c "$2" -s "$1/calls.jsonl")" = true ]
}

fix_pr_head() {
  local fakes="$1" sha="$2"
  jq --arg s "$sha" '.[0].head.sha = $s' "$fakes/fixtures/repos_octo_demo_pulls.json" > "$fakes/fixtures/pulls.tmp"
  mv "$fakes/fixtures/pulls.tmp" "$fakes/fixtures/repos_octo_demo_pulls.json"
}

area_submitfixes() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local gh_repo="$tmp/fix-gh" gl_repo="$tmp/fix-gl" ed_repo="$tmp/fix-edit" code_repo="$tmp/fix-code" fakes="$tmp/fix-fakes" ok ax pr
  local disc="projects/group%2Fsub%2Fdemo/merge_requests/3/discussions"
  local gl_base="projects/group%2Fsub%2Fdemo/merge_requests/3"

  make_submit_repo "$gh_repo" "git@github.com:octo/demo.git"
  pr="$(git -C "$gh_repo" rev-parse feature)"
  sed -i '' '1i\
top A\
top B' "$gh_repo/a.txt"
  git -C "$gh_repo" add -A
  git_in "$gh_repo" commit -q -m top
  rm -f "$support/ReviewDrafts.json"

  make_submit_fakes "$fakes" "$gh_repo"
  fix_pr_head "$fakes" "$pr"
  ax="$tmp/ax-fix-diverge.txt"
  run "$gh_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-comment a.txt:5 "shifted" --review-comment a.txt:1 "top comment" \
    --review-submit comment --capture --answer cancel --dump-ax "$ax"
  ok=0
  expect_log "review-divergence ahead=1 behind=0 missing=false" 40 && ok=1
  check "diverged: the local branch is 1 commit ahead of the PR head" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.note .*differs from the pull request: 1 commit ahead, 0 behind" && ok=1
  check "diverged: the panel says the local branch differs" "$ok"
  ok=0
  expect_ax "$ax" "id=review.submitPreview.warning .*value=Your local branch differs from the pull request: 1 commit ahead, 0 behind" \
    && expect_ax "$ax" "id=review.submitPreview.count .*value=Comments: 1 to send.*1 not on the head of the pull request" && ok=1
  check "diverged: the preview warns and counts 1 comment to send, 1 not placeable" "$ok"
  sleep 1
  stop

  make_submit_fakes "$fakes" "$gh_repo"
  fix_pr_head "$fakes" "$pr"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-submit comment --answer send
  ok=0
  expect_log "review-submit verdict=comment comments=1 posted=1" 40 && ok=1
  check "diverged: only the comment that exists on the PR head is sent" "$ok"
  ok=0
  fix_ok "$fakes" "$(fix_posts) | length == 1 and .[0].body == {
      commit_id: \"$pr\",
      event: \"COMMENT\",
      comments: [{path: \"a.txt\", line: 3, side: \"RIGHT\", body: \"shifted\"}]
    }" && ok=1
  check "diverged: the POST is placed against the PR head (line 3, not local line 5) with the PR head as commit_id" "$ok"
  ok=0
  grep -q "top comment" "$support/ReviewDrafts.json" && ! grep -q "shifted" "$support/ReviewDrafts.json" && ok=1
  check "diverged: the draft that could not be placed stays, the sent one is removed" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_submit_fakes "$fakes" "$gh_repo"
  fix_pr_head "$fakes" "dddddddddddddddddddddddddddddddddddddddd"
  ax="$tmp/ax-fix-missing.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-comment a.txt:5 "blocked" \
    --review-submit comment --capture --answer cancel --dump-ax "$ax"
  ok=0
  expect_log "review-divergence ahead=0 behind=0 missing=true" 40 && expect_log "dump-ax=" 30 && ok=1
  check "PR head missing locally: the divergence is reported as missing" "$ok"
  ok=0
  expect_ax "$ax" "id=review.submitPreview.warning .*isn't in this repository" \
    && expect_ax "$ax" "id=review.submitPreview.send .*enabled=false" && ok=1
  check "PR head missing locally: the preview explains it and Send is disabled" "$ok"
  stop
  ok=0
  fix_ok "$fakes" '[.[] | select(.argv | index("POST"))] | length == 0' && ok=1
  check "PR head missing locally: nothing was posted" "$ok"

  rm -f "$support/ReviewDrafts.json"
  make_submit_repo "$ed_repo" "git@github.com:octo/demo.git"
  make_submit_fakes "$fakes" "$ed_repo"
  run "$ed_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-comment a.txt:3 "will move" --review-comment a.txt:7 "will vanish"
  ok=0
  expect_log "review-draft added path=a.txt side=new lines=7$" 40 && sleep 1 && ok=1
  check "outdated edit: two drafts are written" "$ok"
  stop
  sed -i '' -e '1a\
extra A\
extra B' -e '/^line 8$/d' "$ed_repo/a.txt"
  git -C "$ed_repo" add -A
  git_in "$ed_repo" commit -q -m moved
  make_submit_fakes "$fakes" "$ed_repo"
  run "$ed_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --wait-ms 1200 \
    --review-edit-comment 1 --review-type "edited text" --review-press review.commentEditor.save --wait-ms 500
  ok=0
  expect_log "review-drafts outdated=1" 40 && sleep 2 && ok=1
  check "outdated edit: one draft is outdated after the head moved" "$ok"
  ok=0
  python3 -I - "$support/ReviewDrafts.json" <<'PY' && ok=1
import json, sys
drafts = [d for v in json.load(open(sys.argv[1])).values() for d in v]
by = {d["text"]: d for d in drafts}
assert "edited text" in by and "will move" in by, sorted(by)
assert by["edited text"]["outdated"] is True
assert not by["will move"].get("outdated")
PY
  check "outdated edit: editing the text keeps the draft outdated" "$ok"
  stop
  make_submit_fakes "$fakes" "$ed_repo"
  run "$ed_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-submit comment --answer send
  ok=0
  expect_log "review-submit verdict=comment comments=1 posted=1" 40 && ok=1
  check "outdated edit: the edited outdated draft is not sent" "$ok"
  ok=0
  fix_ok "$fakes" "$(fix_posts) | length == 1 and (.[0].body.comments | map(.body)) == [\"will move\"]" && ok=1
  check "outdated edit: only the re-anchored draft is in the POST" "$ok"
  ok=0
  grep -q "edited text" "$support/ReviewDrafts.json" && ok=1
  check "outdated edit: the edited draft is kept locally" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_code_repo "$code_repo"
  git -C "$code_repo" remote add origin "git@github.com:octo/demo.git"
  make_submit_fakes "$fakes" "$code_repo"
  run "$code_repo" --review-branch feature --tools-path "$fakes" --review-select code.txt --review-comment code.txt:3 "closing brace"
  ok=0
  expect_log "review-draft added path=code.txt side=new lines=3$" 40 && sleep 1 && ok=1
  check "weak anchor: a draft on a lone closing brace is written" "$ok"
  stop
  sed -i '' '3,4d' "$code_repo/code.txt"
  git -C "$code_repo" add -A
  git_in "$code_repo" commit -q -m reshape
  make_submit_fakes "$fakes" "$code_repo"
  run "$code_repo" --review-branch feature --tools-path "$fakes" --review-select code.txt --wait-ms 1200
  ok=0
  expect_log "review-drafts outdated=1" 40 && sleep 1 && ok=1
  check "weak anchor: the lone } does not move to another } and is marked outdated" "$ok"
  ok=0
  python3 -I - "$support/ReviewDrafts.json" <<'PY' && ok=1
import json, sys
drafts = [d for v in json.load(open(sys.argv[1])).values() for d in v]
assert len(drafts) == 1
d = drafts[0]
assert d["outdated"] is True and d["startNew"] == 3 and d["endNew"] == 3, d
assert d["before"] == ["fn a() {", "  ONE"] and d["after"] == ["fn b() {", "  two"], d
PY
  check "weak anchor: the draft keeps its old line and stores two neighbours on each side" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  make_submit_repo "$gl_repo" "https://gitlab.com/group/sub/demo.git"
  FAKE_FAIL_POST=1 make_submit_fakes "$fakes" "$gl_repo"
  ax="$tmp/ax-fix-error.txt"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-comment a.txt:4 "only draft" \
    --review-submit comment --answer send --wait-ms 800 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-submit verdict=comment comments=1 posted=0" 40 && expect_log "dump-ax=" 30 && ok=1
  check "failed send with nothing posted: the failure is logged" "$ok"
  ok=0
  expect_ax "$ax" "id=review.submitPreview " && expect_ax "$ax" "id=review.submitPreview.error .*value=boom" && ok=1
  check "failed send with nothing posted: the preview stays open and shows the error" "$ok"
  ok=0
  grep -q "only draft" "$support/ReviewDrafts.json" && ok=1
  check "failed send with nothing posted: the draft is kept" "$ok"
  stop

  rm -f "$support/ReviewDrafts.json"
  FAKE_FAIL_POST=4 make_submit_fakes "$fakes" "$gl_repo"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt \
    --review-comment a.txt:4 "first draft" --review-comment a.txt:2-3 "second draft" \
    --review-submit approve --review-summary "retry me" --answer send --wait-ms 800 \
    --review-submit approve --answer send --wait-ms 800
  ok=0
  expect_log "review-submit verdict=approve comments=0 posted=0" 40 && ok=1
  check "partial retry: the second attempt finishes" "$ok"
  ok=0
  fix_ok "$fakes" "$(fix_posts) | map(.path) == [\"$disc\", \"$disc\", \"$gl_base/approve\", \"$gl_base/notes\", \"$gl_base/notes\"]" && ok=1
  check "partial retry: the summary is sent again but approve is not" "$ok"
  ok=0
  fix_ok "$fakes" "$(fix_posts) | .[3].body == {body: \"retry me\"} and .[4].body == {body: \"retry me\"}" && ok=1
  check "partial retry: both summary attempts carry the same text" "$ok"
  stop
}
