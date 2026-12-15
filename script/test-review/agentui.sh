finding_lines() {
  python3 -I - "$1" <<'PY'
import re, sys
last = None
found = []
for line in open(sys.argv[1]):
    if 'id=review.finding ' in line:
        found.append(last)
        continue
    match = re.search(r'label=line (\d+),', line)
    if match:
        last = match.group(1)
print(','.join(str(item) for item in found))
PY
}

count_ids() {
  grep -cE "$2" "$1" 2>/dev/null || true
}

agentui_run() {
  local repo="$1"
  shift
  run "$repo" --review-branch feature --review-base main --tools-path "$fakes" "$@"
}

area_agentui() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local repo="$tmp/ui-repo" fakes="$tmp/ui-fakes" ok ax head_before status_before
  source "$areas_dir/submit.sh"
  source "$areas_dir/threads.sh"
  make_agent_repo "$repo"
  head_before="$(git -C "$repo" rev-parse HEAD)"
  status_before="$(git -C "$repo" status --porcelain)"
  rm -rf "${support:?}/review-worktrees"
  rm -f "$support/ReviewFindings.json" "$support/ReviewDrafts.json"

  make_agent_fakes "$fakes"
  ax="$tmp/ax-ui-run.txt"
  agentui_run "$repo" --appearance light --review-select a.txt --review-run-agent claude --review-agent-level high --capture --dump-ax "$ax"
  ok=0
  expect_log "review-agent start tool=claude level=high mode=fix" 30 && expect_log "review-agent done findings=2 ms=[0-9]+" 30 && ok=1
  check "run: start and done are logged with the tool, level and mode" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ids "$ax" 'id=review\.finding ')" = 1 ] && [ "$(finding_lines "$ax")" = 3 ] && ok=1
  check "run: the finding of a.txt sits under line 3 as review.finding" "$ok"
  ok=0
  expect_ax "$ax" "id=review.finding label=major: Value changed without a check" \
    && expect_ax "$ax" "id=review.finding.dismiss " && expect_ax "$ax" "id=review.finding.toComment " \
    && expect_ax "$ax" "id=review.finding.fix .*enabled=false" && ok=1
  check "run: the finding has Dismiss, To comment and a disabled Fix" "$ok"
  ok=0
  expect_ax "$ax" "id=review.agentPicker " && expect_ax "$ax" "id=review.levelPicker .*value=High" && expect_ax "$ax" "id=review.modelPicker " \
    && expect_ax "$ax" "id=review.agentMode " && expect_ax "$ax" "id=review.runAgent " && ok=1
  check "run: the panel has the agent, level and model pickers, the mode switch and Run" "$ok"
  ok=0
  expect_ax "$ax" "id=review.findings.summary .*value=2 findings: 1 major, 1 minor" && [ "$(count_ids "$ax" 'id=review\.findings\.item ')" = 2 ] && ok=1
  check "run: the panel summarises 2 findings by severity and lists both" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude 'length == 1')" = true ] && agent_only_fakes "$fakes" && ok=1
  check "run: exactly one fake claude run" "$ok"
  ok=0
  [ -z "$(ls -A "$support/review-worktrees" 2>/dev/null)" ] && [ "$(git -C "$repo" rev-parse HEAD)" = "$head_before" ] && [ "$(git -C "$repo" status --porcelain)" = "$status_before" ] \
    && [ "$(git -C "$repo" branch --show-current)" = main ] && ok=1
  check "run: the worktree is gone, the user's HEAD, branch and working tree are unchanged" "$ok"
  stop

  make_agent_fakes "$fakes" absolute
  rm -f "$support/ReviewFindings.json"
  ax="$tmp/ax-ui-abs.txt"
  agentui_run "$repo" --review-select a.txt --review-run-agent claude --capture --dump-ax "$ax"
  ok=0
  expect_log "review-agent done findings=2" 30 && expect_log "dump-ax=" 30 && [ "$(finding_lines "$ax")" = 3 ] && [ "$(count_ids "$ax" 'id=review\.findings\.item ')" = 2 ] && ok=1
  check "absolute path: the finding with an absolute path is normalised and kept at its line" "$ok"
  stop

  make_agent_fakes "$fakes"
  rm -f "$support/ReviewFindings.json"
  ax="$tmp/ax-ui-dismiss.txt"
  agentui_run "$repo" --review-select a.txt --review-run-agent claude --review-dismiss-finding 0 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-finding dismissed id=f1 left=1" 30 && expect_log "dump-ax=" 30 && [ "$(count_ids "$ax" 'id=review\.finding ')" = 0 ] && [ "$(count_ids "$ax" 'id=review\.findings\.item ')" = 1 ] && ok=1
  check "dismiss: the finding row and its list entry are gone, the other stays" "$ok"
  stop
  ax="$tmp/ax-ui-restart.txt"
  agentui_run "$repo" --review-select a.txt --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ids "$ax" 'id=review\.finding ')" = 0 ] && [ "$(count_ids "$ax" 'id=review\.findings\.item ')" = 1 ] \
    && expect_ax "$ax" "id=review.findings.summary .*value=1 finding: 1 minor" && ok=1
  check "dismiss: after a restart the dismissed finding stays dismissed and the other one is still there" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude 'length == 1')" = true ] && ok=1
  check "dismiss: the restart did not run the agent again" "$ok"
  stop

  make_agent_fakes "$fakes"
  rm -f "$support/ReviewFindings.json" "$support/ReviewDrafts.json"
  ax="$tmp/ax-ui-comment.txt"
  agentui_run "$repo" --review-select a.txt --review-run-agent claude --review-finding-to-comment 0 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-draft added path=a.txt side=new lines=3$" 30 && expect_log "review-finding to-comment id=f1" 10 && ok=1
  check "to comment: a draft is created at the finding's line" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.thread label=Line 3: Value changed without a check" && [ "$(count_ids "$ax" 'id=review\.finding ')" = 0 ] && ok=1
  check "to comment: the draft shows in the diff and the finding row is gone" "$ok"
  ok=0
  [ "$(jq -r '.[][0].source' "$support/ReviewDrafts.json")" = agent ] && [ "$(jq -r '.[][0].text' "$support/ReviewDrafts.json")" = "$(printf 'Value changed without a check\n\nThe line was rewritten and nothing validates the new value.')" ] && ok=1
  check "to comment: the draft has source agent and the title and body as text" "$ok"
  stop

  make_agent_fakes "$fakes"
  rm -f "$support/ReviewFindings.json" "$support/ReviewDrafts.json"
  ax="$tmp/ax-ui-only.txt"
  agentui_run "$repo" --review-select a.txt --review-agent-mode comments --review-run-agent claude --capture --dump-ax "$ax"
  ok=0
  expect_log "review-agent start tool=claude level=medium mode=comments" 30 && expect_log "review-agent drafts added=2" 30 && ok=1
  check "comments only: both findings became drafts" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ids "$ax" 'id=review\.finding')" = 0 ] && [ "$(count_ids "$ax" 'id=review\.findings\.item ')" = 0 ] \
    && expect_ax "$ax" "id=review.thread label=Line 3: Value changed without a check" && ok=1
  check "comments only: no finding rows, no fix controls, the draft is in the diff" "$ok"
  ok=0
  [ "$(jq -r '[.[][] | .source] | unique | join(",")' "$support/ReviewDrafts.json")" = agent ] && [ "$(jq -r '.[] | length' "$support/ReviewDrafts.json")" = 2 ] && ok=1
  check "comments only: two drafts with source agent are stored" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude '.[0].stdin | contains("neutral review comment")')" = true ] && ok=1
  check "comments only: the prompt asks for neutral comments" "$ok"
  stop

  make_agent_fakes "$fakes" sleep
  rm -f "$support/ReviewFindings.json" "$support/ReviewDrafts.json"
  ax="$tmp/ax-ui-cancel.txt"
  agentui_run "$repo" --review-select a.txt --review-run-agent claude --review-cancel-agent --capture --dump-ax "$ax"
  ok=0
  expect_log "review-agent cancelled" 30 && expect_log "review-agent worktree removed" 20 && ok=1
  check "cancel: the run is cancelled and the worktree removed" "$ok"
  ok=0
  local deadline=$((SECONDS + 3))
  while [ "$SECONDS" -le "$deadline" ]; do
    if [ -z "$(live_fakes "$fakes")" ]; then ok=1; break; fi
    sleep 0.2
  done
  [ -z "$(ls -A "$support/review-worktrees" 2>/dev/null)" ] && [ "$(git -C "$repo" worktree list | wc -l | tr -d ' ')" = 1 ] || ok=0
  check "cancel: the fake and its child are gone and git knows no extra worktree" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.runAgent .*enabled=true" && [ "$(count_ids "$ax" 'id=review\.finding ')" = 0 ] && ! expect_ax "$ax" "id=review.cancelAgent " && ok=1
  check "cancel: the panel is back to Run, no findings" "$ok"
  stop

  make_agent_fakes "$fakes" error
  ax="$tmp/ax-ui-error.txt"
  agentui_run "$repo" --review-select a.txt --review-run-agent claude --capture --dump-ax "$ax"
  ok=0
  expect_log "review-agent failed reason=Credit balance is too low" 30 && expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.agentError .*value=Credit balance is too low" && ok=1
  check "error: the agent error is shown in the panel" "$ok"
  stop

  make_agent_fakes "$fakes" ui
  rm -f "$support/ReviewFindings.json"
  local mode
  for mode in light dark; do
    agentui_run "$repo" --appearance "$mode" --review-select a.txt --review-run-agent claude --capture --snapshot "$shots/step5b-$mode.png"
    ok=0
    expect_log "snapshot=" 40 && [ -s "$shots/step5b-$mode.png" ] && ok=1
    check "snapshot $mode: findings of several severities" "$ok"
    stop
  done
  rm -f "$support/ReviewFindings.json"
  make_agent_fakes "$fakes" sleep
  agentui_run "$repo" --appearance light --review-select a.txt --review-agent-nowait --review-run-agent claude --wait-ms 2500 --capture --snapshot "$shots/step5b-running.png" --dump-ax "$tmp/ax-ui-running.txt"
  ok=0
  expect_log "snapshot=" 40 && [ -s "$shots/step5b-running.png" ] && ok=1
  check "snapshot: the running state" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-ui-running.txt" "id=review.cancelAgent " && expect_ax "$tmp/ax-ui-running.txt" "id=review.agentStatus .*value=Running" && ok=1
  check "running: Cancel and the elapsed time are shown while the agent works" "$ok"
  stop
  sleep 1
  rm -rf "${support:?}/review-worktrees"

  local ru="$tmp/ui-ru" jp="$tmp/ui-jp" jpfakes="$tmp/ui-jp-fakes"
  make_agent_repo "$ru"
  git -C "$ru" checkout -q feature
  echo "extra" >> "$ru/a.txt"
  git -C "$ru" add -A
  git_in "$ru" commit -q -m "Исправил обработку пустого значения в настройках приложения"
  git -C "$ru" checkout -q main
  make_agent_fakes "$fakes"
  agentui_run "$ru" --review-select a.txt --review-run-agent claude
  ok=0
  expect_log "review-language source=commits code=ru" 40 && expect_log "review-agent done" 30 && ok=1
  check "language: no PR and Russian commit messages give Russian" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude '.[0].stdin | contains("Write all comment text in Russian.")')" = true ] && ok=1
  check "language: the prompt on stdin carries the Russian instruction" "$ok"
  stop

  make_agent_fakes "$fakes"
  agentui_run "$ru" --review-select a.txt --settings-set language=de --wait-ms 2500 --review-run-agent claude
  ok=0
  expect_log "review-language source=settings code=de" 40 && expect_log "review-agent done" 30 && ok=1
  check "language: an explicit language in Settings wins over the commits" "$ok"
  ok=0
  [ "$(agent_runs "$fakes" claude '.[0].stdin | contains("Write all comment text in German.") and (contains("Russian") | not)')" = true ] && ok=1
  check "language: the prompt carries the German instruction only" "$ok"
  stop
  agentui_run "$ru" --settings-set language=auto
  expect_log "settings-set key=language ok" 30
  sleep 1
  stop

  make_submit_repo "$jp" "git@github.com:octo/demo.git"
  git_in "$jp" commit -q --allow-empty -m "Исправил обработку пустого значения в настройках приложения"
  make_threads_fakes "$jpfakes" "$jp"
  jq 'walk(if type == "object" and has("body") then .body = "この変更には確認が必要です。" else . end)' "$jpfakes/fixtures/graphql_reviewThreads.json" > "$jpfakes/fixtures/t.tmp"
  mv "$jpfakes/fixtures/t.tmp" "$jpfakes/fixtures/graphql_reviewThreads.json"
  jq 'walk(if type == "object" and has("body") then .body = "この変更には確認が必要です。" else . end)' "$jpfakes/fixtures/repos_octo_demo_issues_7_comments.json" > "$jpfakes/fixtures/t.tmp"
  mv "$jpfakes/fixtures/t.tmp" "$jpfakes/fixtures/repos_octo_demo_issues_7_comments.json"
  run "$jp" --review-branch feature --tools-path "$jpfakes" --review-select a.txt --review-run-agent claude
  ok=0
  expect_log "review-language source=pr code=ja" 40 && expect_log "review-agent done" 30 && ok=1
  check "language: Japanese PR comments give Japanese, ahead of the Russian commits" "$ok"
  ok=0
  [ "$(agent_runs "$jpfakes" claude '.[0].stdin | contains("Write all comment text in Japanese.")')" = true ] && ok=1
  check "language: the prompt on stdin carries the Japanese instruction" "$ok"
  stop
  [ -z "${KEEP_AX_DIR:-}" ] || cp "$tmp"/ax-ui-*.txt "$KEEP_AX_DIR/"
}
