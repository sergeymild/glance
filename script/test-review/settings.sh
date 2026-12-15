make_settings_fakes() {
  local dir="$1"
  rm -rf "${dir:?}"
  mkdir -p "$dir"
  cp "$areas_dir/fakes/claude" "$dir/"
  {
    echo "FAKE_LOG=$dir/calls.jsonl"
    echo "FAKE_FIXTURES=$areas_dir/fixtures"
  } > "$dir/fake.env"
  : > "$dir/calls.jsonl"
}

area_settings() {
  local repo="$tmp/settings-repo" fakes="$tmp/settings-fakes" ax="$tmp/ax-settings.txt" ok id style
  mkdir -p "$repo"
  git -C "$repo" init -q -b main
  echo a > "$repo/a.txt"
  git -C "$repo" add -A
  git_in "$repo" commit -q -m init
  make_settings_fakes "$fakes"
  local tools=(--tools-path "$fakes" --tools-only)

  rm -f "$ax"
  run "$repo" "${tools[@]}" --open-settings --settings-dump --settings-ax "$ax"
  ok=0
  expect_log "settings-ready" 30 && expect_log "settings agent=claude model=default level=medium language=auto style-bytes=0" 10 && expect_log "settings-ax=" 10 && ok=1
  check "settings: defaults are claude, CLI default model, medium, auto, empty style" "$ok"
  ok=1
  for id in settings.review.agent settings.review.model settings.review.level settings.review.commentStyle settings.review.commentStyle.placeholder settings.review.language; do
    expect_ax "$ax" "id=$id( |$)" || { ok=0; echo "     missing $id"; }
  done
  check "settings: the window has every control id" "$ok"
  ok=0
  expect_ax "$ax" "id=settings.review.agent .*Claude:1\|Codex — codex is not installed:0\|None:1" && ok=1
  check "settings: codex is listed disabled with its reason" "$ok"
  ok=0
  expect_ax "$ax" "id=settings.review.commentStyle.placeholder value=.* hidden=false" && ok=1
  check "settings: the empty style shows its placeholder" "$ok"
  stop

  style='Short and direct.\nOne idea per comment.'
  rm -f "$ax"
  launch --repo "$repo" "${tools[@]}" \
    --settings-set agent=claude --settings-set model=opus --settings-set level=high \
    --settings-set "style=$style" --settings-set language=ru --settings-set agent=codex --settings-set agent=claude --settings-set model=sonnet \
    --settings-dump --settings-ax "$ax"
  ok=0
  expect_log "settings agent=claude model=sonnet level=high language=ru style-bytes=39" 30 && ok=1
  check "settings: values set through the controls are saved at once" "$ok"
  ok=0
  expect_log "settings-set key=agent ok" 5 && ! grep -q "settings-set key=.* unknown" "$log" && ok=1
  check "settings: every launch step found its control" "$ok"
  ok=0
  expect_log "settings-ax=" 10 && expect_ax "$ax" "id=settings.review.commentStyle value=Short and direct\.\\\\nOne idea per comment\." && expect_ax "$ax" "id=settings.review.commentStyle.placeholder value=.* hidden=true" && ok=1
  check "settings: the style text shows in the field and hides the placeholder" "$ok"
  stop

  launch --repo "$repo" "${tools[@]}" --open-settings --settings-dump --settings-ax "$ax"
  ok=0
  expect_log "settings agent=claude model=sonnet level=high language=ru style-bytes=39" 30 && expect_log "settings-ax=" 10 && ok=1
  check "settings: the values survive a restart with the same support dir" "$ok"
  ok=0
  expect_ax "$ax" "id=settings.review.model value=Sonnet" && expect_ax "$ax" "id=settings.review.level value=High" && expect_ax "$ax" "id=settings.review.language value=Russian" && ok=1
  check "settings: the reopened window shows the saved values" "$ok"
  stop

  launch --repo "$repo" "${tools[@]}" \
    --settings-set agent=none --settings-set "style=$(head -c 2500 /dev/zero | tr '\0' 'x')" --settings-dump
  ok=0
  expect_log "settings agent=none model=default level=high language=ru style-bytes=2000" 30 && ok=1
  check "settings: agent none resets the model, the style is cut at 2000 characters" "$ok"
  stop

  local mode
  for mode in light dark; do
    launch --repo "$repo" "${tools[@]}" --appearance "$mode" \
      --open-settings --settings-set agent=claude --settings-set model=opus --settings-set level=high \
      --settings-set "style=Short and direct. One idea per comment, say what breaks and when." --settings-set language=en \
      --settings-snapshot "$shots/step8-settings-$mode.png"
    ok=0
    expect_log "settings-snapshot=" 30 && [ -s "$shots/step8-settings-$mode.png" ] && ok=1
    check "settings: snapshot in $mode" "$ok"
    stop
  done
  local pid
  ok=1
  [ -n "${stopped_pids// /}" ] || ok=0
  for pid in $stopped_pids; do
    ! owned "$pid" "--support-dir $tmp" || ok=0
  done
  check "settings: no test instance is left running" "$ok"
}
