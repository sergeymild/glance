fix_repo() {
  local dir="$1"
  rm -rf "${dir:?}"
  make_agent_repo "$dir"
  git -C "$dir" checkout -q feature
  head="$(git -C "$dir" rev-parse HEAD)"
}

fix_run() {
  local repo="$1"
  shift
  run "$repo" --review-branch feature --review-base main --tools-path "$fakes" --review-select a.txt --review-run-agent claude "$@"
}

fix_clean() {
  rm -f "$support/ReviewFindings.json" "$support/ReviewDrafts.json"
  rm -rf "${support:?}/review-worktrees"
}

area_fix() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local repo="$tmp/fix-repo" fakes="$tmp/fix-fakes" ok ax head count mode
  fix_repo "$repo"
  count="$(git -C "$repo" rev-list --count HEAD)"
  fix_clean
  make_agent_fakes "$fakes" fixflow

  ax="$tmp/ax-fix-a.txt"
  fix_run "$repo" --review-select b.txt --review-fix 1 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-agent done findings=3" 30 && expect_log "review-fix applied=1 agent=0 failed=0" 30 && ok=1
  check "fix one: the patch applies and review-fix is logged with applied=1 agent=0 failed=0" "$ok"
  ok=0
  [ "$(head -1 "$repo/b.txt")" = new ] && [ "$(git -C "$repo" rev-parse HEAD)" = "$head" ] && [ "$(git -C "$repo" rev-list --count HEAD)" = "$count" ] \
    && [ "$(git -C "$repo" status --porcelain)" = " M b.txt" ] && ok=1
  check "fix one: b.txt changed as the patch says, HEAD and history are the same, nothing staged or committed" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude 'length == 1')" = true ] && ok=1
  check "fix one: no agent run for a finding whose patch applies" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ids "$ax" 'id=review\.finding\.applied ')" = 1 ] && ! expect_ax "$ax" "id=review.finding.fix " \
    && ! expect_ax "$ax" "id=review.finding.select " && ok=1
  check "fix one: the finding shows Applied, its Fix and checkbox are gone" "$ok"
  ok=0
  expect_log "review-findings order=g1,g2,g3" 5 && ok=1
  check "sorting: findings are ordered critical, major, minor whatever order the agent returned" "$ok"
  stop

  fix_repo "$repo"
  fix_clean
  make_agent_fakes "$fakes" fixflow
  ax="$tmp/ax-fix-changes.txt"
  fix_run "$repo" --review-fix 1 --switch-tab changes --wait-ms 800 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-fix applied=1" 30 && expect_log "dump-ax=" 30 && expect_ax "$ax" "id=commit.fileRow label=b.txt .*value=Modified" && ok=1
  check "fix one: the Changes tab lists b.txt as Modified" "$ok"
  stop

  fix_repo "$repo"
  fix_clean
  make_agent_fakes "$fakes" fixflow
  fix_run "$repo" --review-fix 0
  ok=0
  expect_log "review-fix applied=0 agent=1 failed=0" 30 && ok=1
  check "patch conflict: the agent fixes the finding instead" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude 'length == 2 and (.[1].argv | index("acceptEdits")) != null and (.[1].stdin | contains("Value changed without a check")) and (.[1].stdin | contains("Typo in the new file") | not)')" = true ] && ok=1
  check "patch conflict: the fake agent ran once in fix mode with only that finding" "$ok"
  ok=0
  [ "$(jq -sr --arg x "$(cd "$repo" && pwd -P)" '[.[] | select((.argv | index("acceptEdits")) != null)] | .[0].cwd == $x' "$fakes/calls.jsonl")" = true ] && ok=1
  check "patch conflict: the agent runs in the working copy" "$ok"
  ok=0
  [ "$(tail -1 "$repo/a.txt")" = "fixed by agent" ] && [ "$(git -C "$repo" rev-parse HEAD)" = "$head" ] && [ "$(git -C "$repo" status --porcelain)" = " M a.txt" ] && ok=1
  check "patch conflict: the agent's edit is in a.txt, HEAD is the same, nothing committed" "$ok"
  stop

  fix_repo "$repo"
  fix_clean
  make_agent_fakes "$fakes" fixflow
  ax="$tmp/ax-fix-select.txt"
  fix_run "$repo" --review-select-finding 0 --review-select-finding 1 --review-select-finding 2 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.applyFixes .*enabled=true" && expect_ax "$ax" "id=review.applyFixes label=Apply fixes \(3\)|id=review.applyFixes .*value=Apply fixes \(3\)|id=review.applyFixes .*title=Apply fixes \(3\)" && ok=1
  check "selection: three selected findings enable Apply fixes (3)" "$ok"
  ok=0
  [ "$(grep -c "review-finding select id=g[0-9] on=true" "$log")" = 3 ] && expect_log "review-finding select id=g3 on=true total=3" 5 && ok=1
  check "selection: three findings are ticked" "$ok"
  stop

  fix_repo "$repo"
  fix_clean
  make_agent_fakes "$fakes" fixflow
  ax="$tmp/ax-fix-all.txt"
  fix_run "$repo" --review-select-finding 0 --review-select-finding 1 --review-select-finding 2 --review-apply-fixes --capture --dump-ax "$ax"
  ok=0
  expect_log "review-fix applied=1 agent=2 failed=0" 30 && ok=1
  check "apply fixes: one patch applied, the other two findings fixed by one agent run" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude 'length == 2 and (.[1].stdin | contains("Value changed without a check") and contains("Missing note") and (contains("Typo in the new file") | not))')" = true ] && ok=1
  check "apply fixes: the agent run carries exactly the two findings without a working patch" "$ok"
  ok=0
  [ "$(head -1 "$repo/b.txt")" = new ] && [ "$(tail -1 "$repo/a.txt")" = "fixed by agent" ] && [ "$(git -C "$repo" rev-parse HEAD)" = "$head" ] \
    && [ "$(git -C "$repo" status --porcelain | sort | paste -sd, -)" = " M a.txt, M b.txt" ] && ok=1
  check "apply fixes: both files changed in the working copy only" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ids "$ax" 'id=review\.finding\.applied ')" = 2 ] && ! expect_ax "$ax" "id=review.applyFixes " && ok=1
  check "apply fixes: findings are marked Applied and Apply fixes is gone" "$ok"
  stop
  ax="$tmp/ax-fix-restart.txt"
  run "$repo" --review-branch feature --review-base main --tools-path "$fakes" --review-select a.txt --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ids "$ax" 'id=review\.finding\.applied ')" = 2 ] && ok=1
  check "apply fixes: Applied survives a restart" "$ok"
  stop

  fix_repo "$repo"
  echo "my edit" >> "$repo/a.txt"
  fix_clean
  make_agent_fakes "$fakes" fixflow
  local before
  before="$(shasum "$repo/a.txt")"
  for mode in light dark; do
    fix_clean
    make_agent_fakes "$fakes" fixflow
    fix_run "$repo" --appearance "$mode" --review-fix 0 --capture --snapshot "$shots/step6-sheet-$mode.png" --answer cancel
    ok=0
    expect_log "snapshot=" 40 && [ -s "$shots/step6-sheet-$mode.png" ] && ok=1
    check "snapshot $mode: the confirm sheet over uncommitted changes" "$ok"
    ok=0
    expect_log "review-fix confirm files=a.txt" 20 && expect_log "review-fix cancelled" 20 && ok=1
    check "dirty file $mode: the sheet lists a.txt and Cancel is logged" "$ok"
    stop
  done
  ok=0
  [ "$(shasum "$repo/a.txt")" = "$before" ] && [ "$(agent_runs "$fakes" claude 'length == 1')" = true ] && [ "$(git -C "$repo" status --porcelain)" = " M a.txt" ] && ok=1
  check "dirty file: Cancel changes nothing and runs no agent" "$ok"
  ax="$tmp/ax-fix-cancel.txt"
  fix_clean
  make_agent_fakes "$fakes" fixflow
  fix_run "$repo" --review-fix 0 --answer cancel --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ids "$ax" 'id=review\.finding\.applied ')" = 0 ] && ! expect_ax "$ax" "id=review.agentError" && ok=1
  check "dirty file: after Cancel the finding is not marked applied" "$ok"
  stop

  fix_clean
  make_agent_fakes "$fakes" fixflow
  for mode in light dark; do
    fix_repo "$repo"
    echo "my edit" >> "$repo/a.txt"
    fix_clean
    make_agent_fakes "$fakes" fixflow
    ax="$tmp/ax-fix-apply-$mode.txt"
    fix_run "$repo" --appearance "$mode" --review-fix 0 --answer apply --capture --snapshot "$shots/step6-applied-$mode.png" --dump-ax "$ax"
    ok=0
    expect_log "review-fix confirm files=a.txt" 40 && expect_log "review-fix applied=0 agent=1 failed=0" 30 && expect_log "snapshot=" 40 && [ -s "$shots/step6-applied-$mode.png" ] && ok=1
    check "snapshot $mode: Apply over the dirty file and a finding marked Applied" "$ok"
    expect_log "dump-ax=" 30
    stop
  done
  ok=0
  [ "$(grep -c "my edit" "$repo/a.txt")" = 1 ] && [ "$(tail -1 "$repo/a.txt")" = "fixed by agent" ] && [ "$(git -C "$repo" rev-parse HEAD)" = "$head" ] && ok=1
  check "dirty file: Apply keeps the user's edit, adds the agent's, HEAD is the same" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.finding.applied " && ok=1
  check "dirty file: Apply marks the finding Applied" "$ok"

  fix_repo "$repo"
  git -C "$repo" checkout -q main
  fix_clean
  make_agent_fakes "$fakes" fixflow
  ax="$tmp/ax-fix-nocheckout.txt"
  fix_run "$repo" --review-select-finding 0 --review-apply-fixes --capture --dump-ax "$ax"
  ok=0
  expect_log "review-fix refused reason=Check out feature to apply fixes" 30 && ok=1
  check "not checked out: Apply fixes refuses with the reason" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.fixReason .*value=Check out feature to apply fixes" && expect_ax "$ax" "id=review.finding.fix .*enabled=false" \
    && expect_ax "$ax" "id=review.applyFixes .*enabled=false" && ok=1
  check "not checked out: Fix and Apply fixes are disabled and the panel says to check out feature" "$ok"
  ok=0
  [ -z "$(git -C "$repo" status --porcelain)" ] && [ "$(agent_runs "$fakes" claude 'length == 1')" = true ] && ok=1
  check "not checked out: the working copy is untouched and no fix agent ran" "$ok"
  stop

  fix_repo "$repo"
  head="$(git -C "$repo" rev-parse HEAD)"
  fix_clean
  make_agent_fakes "$fakes" fixcommit
  ax="$tmp/ax-fix-moved.txt"
  fix_run "$repo" --review-fix 0 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-fix head-moved" 30 && ok=1
  check "agent commits: head-moved is logged" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.agentError .*moved HEAD" && [ "$(count_ids "$ax" 'id=review\.finding\.applied ')" = 0 ] && ok=1
  check "agent commits: the error is shown in the panel and nothing is marked applied" "$ok"
  ok=0
  [ "$(git -C "$repo" rev-parse HEAD)" != "$head" ] && ! grep -q "glance: review-fix applied=" "$log" && ok=1
  check "agent commits: the fake really committed and no applied line is logged" "$ok"
  stop
  fix_repo "$repo"
  fix_clean
  make_agent_fakes "$fakes" scope
  fix_run "$repo" --review-fix 0 --review-fix 1 --answer apply --review-fix 2 --answer apply
  ok=0
  expect_log "review-fix patch-rejected id=s1 reason=path outside the finding: b.txt" 40 \
    && expect_log "review-fix patch-rejected id=s2 reason=file mode 120000" 20 \
    && expect_log "review-fix patch-rejected id=s3 reason=path with \.\. " 20 && ok=1
  check "patch scope: another file, a symlink and a .. path are rejected with their reason" "$ok"
  ok=0
  [ "$(head -1 "$repo/b.txt")" = nwe ] && [ ! -e "$repo/../evil.txt" ] && [ ! -L "$repo/a.txt" ] \
    && [ "$(agent_runs "$fakes" claude 'map(select(.stdin | contains("hacked") or contains("120000"))) | length')" = 0 ] && ok=1
  check "patch scope: nothing was written by the rejected patches and the agent never saw them" "$ok"
  stop

  fix_repo "$repo"
  fix_clean
  make_agent_fakes "$fakes" fixgit
  cp "$repo/.git/config" "$tmp/git-config-before"
  fix_run "$repo" --review-fix 0
  ok=0
  expect_log "review-fix git-dir-modified" 40 && ok=1
  check "git dir: an agent writing .git/config and a hook is detected" "$ok"
  ok=0
  cmp -s "$repo/.git/config" "$tmp/git-config-before" && [ ! -e "$repo/.git/hooks/post-checkout" ] && ok=1
  check "git dir: config and hooks are restored" "$ok"
  ok=0
  ! grep -q "glance: review-fix applied=" "$log" && ok=1
  check "git dir: nothing is marked applied" "$ok"
  stop

  fix_repo "$repo"
  printf 'old\n' > "$repo/a[1].txt"
  git -C "$repo" add -A
  git_in "$repo" commit -q -m glob
  fix_clean
  make_agent_fakes "$fakes" glob
  fix_run "$repo" --review-select "a[1].txt" --review-fix 0
  ok=0
  expect_log "review-fix applied=1 agent=0 failed=0" 40 && ok=1
  check "glob path: a patch for a[1].txt is applied" "$ok"
  ok=0
  [ "$(cat "$repo/a[1].txt")" = new ] && [ "$(git -C "$repo" status --porcelain)" = " M a[1].txt" ] && ok=1
  check "glob path: a[1].txt really changed on disk" "$ok"
  stop

  fix_repo "$repo"
  fix_clean
  local linked="$tmp/fix-linked"
  rm -rf "${linked:?}"
  git -C "$repo" checkout -q main
  git -C "$repo" worktree add -q "$linked" feature
  make_agent_fakes "$fakes" fixgitfile
  cp "$linked/.git" "$tmp/git-file-before"
  fix_run "$linked" --review-fix 0
  ok=0
  expect_log "review-fix git-dir-modified" 40 && ok=1
  check "linked worktree: an agent rewriting the .git file is detected" "$ok"
  ok=0
  cmp -s "$linked/.git" "$tmp/git-file-before" && [ -z "$(git -C "$linked" config --get core.fsmonitor)" ] && ok=1
  check "linked worktree: the .git file is restored" "$ok"
  ok=0
  ! grep -q "glance: review-fix applied=" "$log" \
    && [ "$(agent_runs "$fakes" claude 'map(select(.argv | index("--disallowedTools"))) | .[0].argv | .[index("--disallowedTools") + 1] | contains("Edit(.git),Write(.git)")')" = true ] && ok=1
  check "linked worktree: nothing is marked applied and claude fix denies Edit(.git) and Write(.git)" "$ok"
  stop
  git -C "$repo" worktree remove --force "$linked"
  rm -rf "${linked:?}"

  fix_repo "$repo"
  fix_clean
  make_agent_fakes "$fakes" fixsleep
  fix_run "$repo" --review-agent-nowait --review-fix 0 --wait-ms 1500 --quit-after
  ok=0
  expect_log "review-fix cancelled moved=false git-dir-modified=false" 40 && expect_log "review-agent shutdown left=0" 20 && ok=1
  check "quit during Fix: the agent is cancelled and the HEAD guard is evaluated" "$ok"
  ok=0
  [ -z "$(live_fakes "$fakes" "sleep 47.37")" ] && ok=1
  check "quit during Fix: no agent process is left" "$ok"
  stop

  fix_repo "$repo"
  fix_clean
  make_agent_fakes "$fakes" sleep
  fix_run "$repo" --review-agent-nowait --wait-ms 1500 --quit-after
  ok=0
  expect_log "review-agent worktree removed" 40 && expect_log "review-agent shutdown left=0" 20 && ok=1
  check "quit during a review: the agent stops and the temp worktree is removed" "$ok"
  ok=0
  [ -z "$(live_fakes "$fakes" "sleep 47.31")" ] && [ -z "$(ls -A "$support/review-worktrees" 2>/dev/null)" ] && ok=1
  check "quit during a review: no agent process and no worktree left" "$ok"
  stop

  fix_repo "$repo"
  echo "my edit" >> "$repo/a.txt"
  fix_clean
  make_agent_fakes "$fakes" fixflow
  fix_run "$repo" --review-fix 0 --wait-ms 8000 --answer apply
  ok=0
  expect_log "review-fix confirm files=a.txt" 40 && ok=1
  git_in "$repo" commit -q -am "moved while the sheet is open"
  check "recheck: the sheet is open" "$ok"
  ok=0
  expect_log "review-fix refused reason=The branch moved past the reviewed commit" 30 && ok=1
  check "recheck: after the sheet the moved branch refuses the fix" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude 'length == 1')" = true ] && ok=1
  check "recheck: no fix agent ran" "$ok"
  stop

  fix_repo "$repo"
  fix_clean
  local other="$tmp/fix-other"
  fix_repo "$other"
  make_agent_fakes "$fakes" sleep
  ax="$tmp/ax-fix-generation.txt"
  fix_run "$repo" --review-agent-nowait --open-repo "$other" --wait-ms 1500 --switch-tab changes --switch-tab review --wait-ms 1500 --review-run-agent claude --wait-ms 4000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 60 && [ "$(grep -c "glance: review-agent start" "$log")" = 2 ] && expect_ax "$ax" "id=review.agentStatus .*value=Running" && ok=1
  check "agent runs: the cancelled run of the first repo does not stop the status of the second" "$ok"
  ok=0
  [ "$(live_fakes "$fakes" "sleep 47.31" | wc -l | tr -d " ")" = 1 ] && ok=1
  check "agent runs: only one agent process is alive" "$ok"
  stop
  rm -rf "${other:?}"

  [ -z "${KEEP_AX_DIR:-}" ] || cp "$tmp"/ax-fix-*.txt "$KEEP_AX_DIR/"
}
