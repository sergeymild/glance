make_forge_repo() {
  local dir="$1" url="$2"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  seq 1 10 | sed 's/^/line /' > "$dir/a.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m init
  git -C "$dir" branch feature
  git -C "$dir" remote add origin "$url"
}

make_fakes() {
  local dir="$1" mode="${2:-}"
  rm -rf "${dir:?}"
  mkdir -p "$dir"
  if [ "$mode" != empty ]; then
    cp "$areas_dir"/fakes/* "$dir/"
    cp -R "$areas_dir/fixtures" "$dir/fixtures"
    {
      echo "FAKE_LOG=$dir/calls.jsonl"
      echo "FAKE_FIXTURES=$dir/fixtures"
      [ -n "${FAKE_FAIL_POST:-}" ] && echo "FAKE_FAIL_POST=$FAKE_FAIL_POST"
      [ "$mode" = logged-out ] && echo "FAKE_LOGGED_OUT=1"
    } > "$dir/fake.env"
  fi
  : > "$dir/calls.jsonl"
}

calls() {
  jq -c "$2" -s "$1/calls.jsonl"
}

only_fakes_ran() {
  local fakes="$1" total outside
  total="$(grep -c "tool-run path=" "$log" || true)"
  outside="$(grep "tool-run path=" "$log" | grep -vc "path=$fakes/" || true)"
  [ "$total" -gt 0 ] && [ "$outside" = 0 ]
}

area_forge() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local gh_repo="$tmp/forge-gh" gl_repo="$tmp/forge-gl" fakes="$tmp/forge-fakes" ok
  make_forge_repo "$gh_repo" "git@github.com:octo/demo.git"
  make_forge_repo "$gl_repo" "https://gitlab.com/group/sub/demo.git"

  make_fakes "$fakes"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --tab history --forge-probe
  ok=0
  expect_log "forge kind=github host=github.com review=#7 target=main threads=2" 30 && ok=1
  check "github: the probe finds PR #7 against main and 2 threads" "$ok"
  ok=0
  only_fakes_ran "$fakes" && ok=1
  check "github: only the fakes were run, never a real gh" "$ok"
  ok=0
  [ "$(calls "$fakes" 'any(.[]; .tool == "gh" and (.argv | last | startswith("repos/octo/demo/pulls?head=octo:feature")))')" = true ] && ok=1
  check "github: the PR is looked up by owner:branch" "$ok"
  stop

  make_fakes "$fakes"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --tab history --forge-probe --forge-probe-submit
  ok=0
  expect_log "forge-submit ok" 30 && ok=1
  check "github: submit finished" "$ok"
  ok=0
  [ "$(calls "$fakes" '
    [.[] | select(.tool == "gh" and (.argv | index("POST")) and (.argv | last) == "repos/octo/demo/pulls/7/reviews")]
    | length == 1 and (.[0].stdin | fromjson) == {
        commit_id: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        event: "APPROVE",
        body: "probe summary",
        comments: [{path: "a.txt", line: 3, side: "RIGHT", body: "probe comment"}]
      }')" = true ] && ok=1
  check "github: one POST review with commit_id, APPROVE, body and the line comment" "$ok"
  stop

  make_fakes "$fakes"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --tab history --forge-probe
  ok=0
  expect_log "forge kind=gitlab host=gitlab.com review=!3 target=main threads=3" 30 && ok=1
  check "gitlab: the probe finds MR !3 and 3 threads (system note dropped)" "$ok"
  ok=0
  only_fakes_ran "$fakes" && ok=1
  check "gitlab: only the fakes were run, never a real glab" "$ok"
  ok=0
  [ "$(calls "$fakes" 'any(.[]; .tool == "glab" and (.argv | last | startswith("projects/group%2Fsub%2Fdemo/merge_requests?source_branch=feature")))')" = true ] && ok=1
  check "gitlab: the project path is URL-encoded with subgroups" "$ok"
  stop

  make_fakes "$fakes"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --tab history --forge-probe --forge-probe-submit
  ok=0
  expect_log "forge-submit ok" 30 && ok=1
  check "gitlab: submit finished" "$ok"
  ok=0
  [ "$(calls "$fakes" '
    [.[] | select(.argv | index("POST")) | {path: (.argv | last), body: (.stdin | fromjson)}] as $posts
    | ($posts | map(.path)) == [
        "projects/group%2Fsub%2Fdemo/merge_requests/3/discussions",
        "projects/group%2Fsub%2Fdemo/merge_requests/3/approve",
        "projects/group%2Fsub%2Fdemo/merge_requests/3/notes"
      ]
    and $posts[0].body == {
        body: "probe comment",
        position: {
          position_type: "text",
          base_sha: "1111111111111111111111111111111111111111",
          start_sha: "2222222222222222222222222222222222222222",
          head_sha: "cccccccccccccccccccccccccccccccccccccccc",
          old_path: "a.txt",
          new_path: "a.txt",
          new_line: 3
        }
      }
    and $posts[1].body == {sha: "cccccccccccccccccccccccccccccccccccccccc"}
    and $posts[2].body == {body: "probe summary"}')" = true ] && ok=1
  check "gitlab: discussion with position, then approve, then the summary note" "$ok"
  stop

  make_fakes "$fakes" logged-out
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=not logged in to .*gh auth login" 30 && ok=1
  check "logged out of gh: unavailable with a login hint" "$ok"
  ok=0
  [ "$(calls "$fakes" 'all(.[]; .argv[0] == "auth")')" = true ] && ok=1
  check "logged out: no api call was made" "$ok"
  stop

  make_fakes "$fakes" logged-out
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=not logged in to .*glab auth login" 30 && ok=1
  check "logged out of glab: unavailable with a login hint" "$ok"
  stop

  local own_repo="$tmp/forge-own"
  make_forge_repo "$own_repo" "git@git.example.org:team/proj.git"
  make_fakes "$fakes" logged-out
  run "$own_repo" --review-branch feature --tools-path "$fakes" --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=No gh or glab account with access to team/proj on git.example.org" 30 && ok=1
  check "self-hosted host with no login in either CLI is unavailable" "$ok"
  stop

  forge_actions "$gh_repo" "$gl_repo" "$fakes"
  forge_pagination "$gh_repo" "$gl_repo" "$fakes"
  forge_runner "$gh_repo" "$fakes"

  make_fakes "$fakes" empty
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=gh is not installed" 30 && ok=1
  check "no gh on the path: unavailable, and nothing was run" "$ok"
  ok=1
  grep -q "tool-run" "$log" && ok=0
  check "no gh on the path: no process was started" "$ok"
  stop

  run "$gl_repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=glab is not installed" 30 && ok=1
  check "no glab on the path: unavailable" "$ok"
  stop
}

probe_case() {
  local repo="$1" fakes="$2" action="$3" pattern="$4"
  run "$repo" --review-branch feature --tools-path "$fakes" --tab history --forge-probe --forge-probe-case "$action"
  expect_log "$pattern" 30
}

jq_ok() {
  [ "$(calls "$1" "$2")" = true ]
}

forge_actions() {
  local gh_repo="$1" gl_repo="$2" fakes="$3" ok sha
  sha="$(printf 'a.txt' | shasum | cut -d' ' -f1)"
  local reviews="repos/octo/demo/pulls/7/reviews"
  local disc="projects/group%2Fsub%2Fdemo/merge_requests/3/discussions"

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" none "forge-threads total=2 resolved=1 outdated=1" && ok=1
  check "github: the outdated resolved thread is reported as outdated and resolved" "$ok"
  ok=0
  jq_ok "$fakes" '
    [.[] | select(.argv | index("graphql"))][0].argv as $a
    | ($a | index("owner=octo")) as $o | ($a | index("name=demo")) as $n | ($a | index("number=7")) as $d
    | $a[$o - 1] == "-f" and $a[$n - 1] == "-f" and $a[$d - 1] == "-F"' && ok=1
  check "github: owner and name go as raw -f strings, only the number as -F" "$ok"
  ok=0
  jq_ok "$fakes" '[.[] | select(.argv[0] == "api" or .argv[0:2] == ["auth", "status"])] | all(.argv | index("--hostname") != null and .[(index("--hostname") + 1)] == "github.com")' && ok=1
  check "github: every call, auth status included, names the host" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" context "forge-submit ok verdict=comment posted=\\[\"d1\"\\]" && ok=1
  check "github: a context line goes as line 3 on the RIGHT side with a comment verdict" "$ok"
  ok=0
  jq_ok "$fakes" "$(posts_cmd) | length == 1 and .[0].path == \"$reviews\" and .[0].body == {commit_id: \"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\", event: \"COMMENT\", comments: [{path: \"a.txt\", line: 3, side: \"RIGHT\", body: \"probe comment\"}]}" && ok=1
  check "github: the context-line review payload" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" removed "forge-submit ok" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | .[0].body.comments == [{path: \"a.txt\", line: 4, side: \"LEFT\", body: \"probe comment\"}]" || ok=0
  check "github: a removed line goes as the LEFT side" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" range "forge-submit ok" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | .[0].body.comments == [{path: \"a.txt\", line: 6, side: \"RIGHT\", start_line: 3, start_side: \"RIGHT\", body: \"probe comment\"}]" || ok=0
  check "github: a range carries start_line and start_side" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" empty "forge-action failed posted=\\[\\] reason=A review needs a comment or a summary" && ok=1
  check "github: a comment review with nothing in it is refused" "$ok"
  jq_ok "$fakes" '[.[] | select(.argv | index("POST"))] | length == 0' || ok=0
  check "github: and nothing was posted" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" revoke "forge-action failed posted=\\[\\] reason=GitHub has no way to revoke" && ok=1
  check "github: revoking an approval is unsupported" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" reply:0 "forge-action ok reply=PRRT_one" && ok=1
  jq_ok "$fakes" '
    [.[] | select(.argv | index("graphql"))][-1].argv as $a
    | ($a | index("id=PRRT_one")) as $i | ($a | index("body=probe reply")) as $b
    | $a[$i - 1] == "-f" and $a[$b - 1] == "-f" and (($a | join(" ")) | contains("addPullRequestReviewThreadReply"))' || ok=0
  check "github: a reply is the thread-reply mutation with -f id and body" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" resolve:0 "forge-action ok resolve=PRRT_one" && ok=1
  jq_ok "$fakes" '[.[] | select(.argv | index("id=PRRT_one"))][0].argv | (join(" ") | contains("resolveReviewThread(") and (contains("unresolveReviewThread") | not))' || ok=0
  check "github: resolve sends resolveReviewThread with the thread id" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gh_repo" "$fakes" unresolve:1 "forge-action ok unresolve=PRRT_two" && ok=1
  jq_ok "$fakes" '[.[] | select(.argv | index("id=PRRT_two"))][0].argv | (join(" ") | contains("unresolveReviewThread"))' || ok=0
  check "github: unresolve sends unresolveReviewThread" "$ok"
  stop

  make_fakes "$fakes"
  echo '[{"id": 501, "body": "general", "created_at": "2026-12-04T10:00:00Z", "user": {"login": "bob"}}]' > "$fakes/fixtures/repos_octo_demo_issues_7_comments.json"
  ok=0
  probe_case "$gh_repo" "$fakes" reply:2 "forge-action ok reply=issue:501" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | .[0].path == \"repos/octo/demo/issues/7/comments\" and .[0].body == {body: \"probe reply\"}" || ok=0
  check "github: a reply to a general comment is a new issue comment" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" none "forge-threads total=3 resolved=1 outdated=1" && ok=1
  check "gitlab: the thread on an older head is outdated" "$ok"
  jq_ok "$fakes" '[.[] | select(.argv[0] == "api" or .argv[0:2] == ["auth", "status"])] | all(.argv | index("--hostname") != null and .[(index("--hostname") + 1)] == "gitlab.com")' || ok=0
  check "gitlab: every call, auth status included, names the host" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" context "forge-submit ok" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | .[0].path == \"$disc\" and .[0].body.position == {position_type: \"text\", base_sha: \"1111111111111111111111111111111111111111\", start_sha: \"2222222222222222222222222222222222222222\", head_sha: \"cccccccccccccccccccccccccccccccccccccccc\", old_path: \"a.txt\", new_path: \"a.txt\", old_line: 3, new_line: 3}" || ok=0
  check "gitlab: a context line sends both old_line and new_line" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" removed "forge-submit ok" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | .[0].body.position | .old_line == 4 and (has(\"new_line\") | not)" || ok=0
  check "gitlab: a removed line sends only old_line" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" range "forge-submit ok" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | .[0].body.position | .new_line == 6 and .line_range == {
      start: {line_code: \"${sha}_3_3\", type: null, old_line: 3, new_line: 3},
      end: {line_code: \"${sha}_0_6\", type: \"new\", new_line: 6}
    }" || ok=0
  check "gitlab: a range sends line_range with line codes, types and both ends" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" many "forge-submit ok posted=\\[\"d1\", \"d2\", \"d3\"\\]" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | map(.path) == [\"$disc\", \"$disc\", \"$disc\", \"projects/group%2Fsub%2Fdemo/merge_requests/3/approve\"]" || ok=0
  check "gitlab: all discussions first, the verdict last, the ids of what was posted returned" "$ok"
  stop

  FAKE_FAIL_POST=2 make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" many "forge-action failed posted=\\[\"d1\"\\] reason=boom" && ok=1
  check "gitlab: the second discussion fails, the error names d1 as already posted" "$ok"
  jq_ok "$fakes" '[.[] | select(.argv | index("POST"))] | length == 2' || ok=0
  check "gitlab: and the approve was not sent after the failure" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" revoke "forge-submit ok verdict=revoke posted=\\[\\]" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | length == 1 and .[0].path == \"projects/group%2Fsub%2Fdemo/merge_requests/3/unapprove\"" || ok=0
  check "gitlab: revoke posts unapprove" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" request "forge-action failed posted=\\[\\] reason=GitLab merge requests have no request-changes" && ok=1
  check "gitlab: request changes is unsupported" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" reply:0 "forge-action ok reply=d1d1" && ok=1
  jq_ok "$fakes" "$(posts_cmd) | .[0].path == \"$disc/d1d1/notes\" and .[0].body == {body: \"probe reply\"}" || ok=0
  check "gitlab: a reply is a note on the discussion" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" resolve:0 "forge-action ok resolve=d1d1" && ok=1
  jq_ok "$fakes" '[.[] | select(.argv | index("PUT"))] | length == 1 and (.[0].argv | last) == "projects/group%2Fsub%2Fdemo/merge_requests/3/discussions/d1d1" and (.[0].stdin | fromjson) == {resolved: true}' || ok=0
  check "gitlab: resolve is PUT resolved true" "$ok"
  stop

  make_fakes "$fakes"
  ok=0
  probe_case "$gl_repo" "$fakes" unresolve:1 "forge-action ok unresolve=d2d2" && ok=1
  jq_ok "$fakes" '[.[] | select(.argv | index("PUT"))] | length == 1 and (.[0].stdin | fromjson) == {resolved: false}' || ok=0
  check "gitlab: unresolve is PUT resolved false" "$ok"
  stop

  make_fakes "$fakes"
  jq 'del(.diff_refs)' "$areas_dir/fixtures/projects_group_sub_demo_merge_requests_3.json" > "$fakes/fixtures/projects_group_sub_demo_merge_requests_3.json"
  ok=0
  probe_case "$gl_repo" "$fakes" line "forge-action failed posted=\\[\\] reason=merge request has no diff refs" && ok=1
  check "gitlab: a merge request without diff refs gives a clear error" "$ok"
  jq_ok "$fakes" '[.[] | select(.argv | index("POST"))] | length == 0' || ok=0
  check "gitlab: and nothing was posted" "$ok"
  stop

  local bad_repo="$tmp/forge-bad"
  make_forge_repo "$bad_repo" "https://github.com/octo/demo/../x.git"
  make_fakes "$fakes"
  ok=0
  expect_after_run "$bad_repo" "$fakes" "forge=failed reason=unsupported repository path octo/demo/../x" && ok=1
  check "github: a remote path with .. is refused before any URL is built" "$ok"
  jq_ok "$fakes" 'all(.[]; .argv[0] == "auth")' || ok=0
  check "github: and no api call was made for it" "$ok"
  stop
}

expect_after_run() {
  run "$1" --review-branch feature --tools-path "$2" --tab history --forge-probe
  expect_log "$3" 30
}

posts_cmd() {
  echo '[.[] | select(.argv | index("POST")) | {path: (.argv | last), body: (.stdin | fromjson)}]'
}

forge_pagination() {
  local gh_repo="$1" gl_repo="$2" fakes="$3" ok fx
  make_fakes "$fakes"
  fx="$fakes/fixtures"
  jq '.data.repository.pullRequest.reviewThreads |= (.pageInfo = {hasNextPage: true, endCursor: "CUR1"} | .nodes = [.nodes[0] | .comments.pageInfo = {hasNextPage: true, endCursor: "CC1"} | .comments.nodes = [.comments.nodes[0]]])' "$areas_dir/fixtures/graphql_reviewThreads.json" > "$fx/graphql_reviewThreads.json"
  jq '.data.repository.pullRequest.reviewThreads |= (.pageInfo = {hasNextPage: false, endCursor: null} | .nodes = [.nodes[1]])' "$areas_dir/fixtures/graphql_reviewThreads.json" > "$fx/graphql_reviewThreads_after_CUR1.json"
  jq -n '{data: {node: {comments: {pageInfo: {hasNextPage: false, endCursor: null}, nodes: [{id: "PRRC_9", body: "More", createdAt: "2026-12-01T12:00:00Z", author: {login: "bob"}}]}}}}' > "$fx/graphql_node_after_CC1.json"
  jq -n '[range(0; 100) | {id: ., body: "c", created_at: "2026-12-04T10:00:00Z", user: {login: "u"}}]' > "$fx/repos_octo_demo_issues_7_comments.json"
  jq -n '[{id: 900, body: "last", created_at: "2026-12-04T10:00:00Z", user: {login: "u"}}]' > "$fx/repos_octo_demo_issues_7_comments_p2.json"
  ok=0
  probe_case "$gh_repo" "$fakes" none "forge-threads total=103 resolved=1 outdated=1 notes=\\[2, 1, 1" && ok=1
  check "github: two pages of threads, a second page of comments and two pages of general comments are all read" "$ok"
  ok=0
  jq_ok "$fakes" '
    [.[] | select(.argv | index("graphql"))] as $g
    | ($g | length) == 3
    and ([$g[] | select(.argv | index("after=CUR1"))] | length) == 1
    and ([$g[] | select(.argv | index("after=CC1"))] | length) == 1
    and ([.[] | select(.argv | last | contains("page=2"))] | length) == 1' && ok=1
  check "github: the cursors were sent as -f strings and the second REST page was asked for" "$ok"
  stop

  make_fakes "$fakes"
  fx="$fakes/fixtures"
  jq -n '[range(0; 100) | {id: "x\(.)", notes: [{id: ., body: "b", created_at: "t", author: {username: "u"}, system: false, resolvable: false, resolved: false}]}]' > "$fx/projects_group_sub_demo_merge_requests_3_discussions.json"
  jq -n '[{id: "last", notes: [{id: 999, body: "b", created_at: "t", author: {username: "u"}, system: false, resolvable: false, resolved: false}]}]' > "$fx/projects_group_sub_demo_merge_requests_3_discussions_p2.json"
  ok=0
  probe_case "$gl_repo" "$fakes" none "forge-threads total=101 " && ok=1
  check "gitlab: two pages of discussions are read" "$ok"
  stop
}

forge_runner() {
  local repo="$1" fakes="$2" ok elapsed
  make_fakes "$fakes"
  run "$repo" --tools-path "$fakes" --tool-probe hanger
  ok=0
  expect_log "tool-probe error=hanger timed out elapsed=[0-9]+" 30 && ok=1
  check "runner: a tool that ignores SIGTERM is stopped and the call fails with a timeout" "$ok"
  elapsed="$(grep -oE 'tool-probe error=hanger timed out elapsed=[0-9]+' "$log" | grep -oE '[0-9]+$' | head -1)"
  ok=0
  [ -n "$elapsed" ] && [ "$elapsed" -le 8 ] && ok=1
  check "runner: and it returns within seconds, not minutes" "$ok"
  sleep 1
  ok=1
  for pidfile in leader child; do
    pid="$(cat "$fakes/$pidfile.pid" 2> /dev/null || true)"
    if [ -z "$pid" ]; then
      ok=0
    elif kill -0 "$pid" 2> /dev/null; then
      kill -9 "$pid" 2> /dev/null || true
      ok=0
    fi
  done
  check "runner: both the tool and its child are gone" "$ok"
  stop
}
