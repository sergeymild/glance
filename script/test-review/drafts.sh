make_drafts_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  seq 1 10 | sed 's/^/line /' > "$dir/a.txt"
  seq 1 40 | sed 's/^/row /' > "$dir/b.txt"
  seq 1 10 | sed 's/^/item /' > "$dir/c.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m init
  git -C "$dir" checkout -q -b feature
  sed -i '' -e 's/^line 3$/line three/' -e '/^line 5$/d' "$dir/a.txt"
  sed -i '' -e 's/^row 3$/row three/' -e 's/^row 30$/row thirty/' "$dir/b.txt"
  git -C "$dir" mv c.txt d.txt
  sed -i '' 's/^item 2$/item two/' "$dir/d.txt"
  git -C "$dir" add -A
  git_in "$dir" commit -q -m work
}

count_ax() {
  grep -cE "$2" "$1" 2>/dev/null || true
}

area_drafts() {
  local repo="$tmp/drafts-repo" ok n
  make_drafts_repo "$repo"
  sed -i '' 's/^line 8$/line eight/' "$repo/a.txt"
  rm -f "$support/ReviewDrafts.json"

  run "$repo" --review-branch feature \
    --review-select a.txt \
    --review-comment a.txt:3 "single line comment" \
    --review-comment a.txt:5-7 "range comment" \
    --review-comment a.txt:5:old "deleted line comment" \
    --capture --dump-ax "$tmp/ax-add.txt"
  ok=0
  expect_log "review-draft added path=a.txt side=new lines=3$" 40 \
    && expect_log "review-draft added path=a.txt side=new lines=5-7$" 20 \
    && expect_log "review-draft added path=a.txt side=old lines=5$" 20 && ok=1
  check "a single line, a range and a deleted line each log a draft" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ax "$tmp/ax-add.txt" 'id=review\.thread ')" = 3 ] && ok=1
  check "AX dump has three review.thread rows" "$ok"
  ok=0
  [ "$(count_ax "$tmp/ax-add.txt" 'id=review\.thread\.edit ')" = 3 ] && [ "$(count_ax "$tmp/ax-add.txt" 'id=review\.thread\.delete ')" = 3 ] && ok=1
  check "every thread has Edit and Delete" "$ok"
  ok=0
  [ -s "$support/ReviewDrafts.json" ] && grep -q "range comment" "$support/ReviewDrafts.json" && ok=1
  check "drafts are stored in the support dir" "$ok"
  ok=0
  python3 -I - "$support/ReviewDrafts.json" <<'PY' && ok=1
import json, sys
drafts = [d for v in json.load(open(sys.argv[1])).values() for d in v]
by = {d["text"]: d for d in drafts}
added = by["single line comment"]
context = by["range comment"]
removed = by["deleted line comment"]
assert added["side"] == "new" and added["startNew"] == 3 and added["endNew"] == 3 and "startOld" not in added and "endOld" not in added
assert context["startOld"] == 6 and context["startNew"] == 5 and context["endOld"] == 8 and context["endNew"] == 7
assert removed["side"] == "old" and removed["startOld"] == 5 and removed["endOld"] == 5 and "startNew" not in removed
assert all(d["path"] == "a.txt" and d["source"] == "user" and d["context"] for d in drafts)
PY
  check "stored drafts carry old and new line numbers of both range ends" "$ok"
  stop

  run "$repo" --review-branch feature --dump-ax "$tmp/ax-restart.txt"
  ok=0
  expect_log "review-drafts count=3" 30 && expect_log "dump-ax=" 30 && [ "$(count_ax "$tmp/ax-restart.txt" 'id=review\.thread ')" = 3 ] && ok=1
  check "after a restart the same branch loads 3 drafts and shows 3 threads" "$ok"
  stop

  run "$repo" --review-branch main --review-base feature --dump-ax "$tmp/ax-other.txt"
  ok=0
  expect_log "review-drafts count=0" 30 && expect_log "dump-ax=" 30 && [ "$(count_ax "$tmp/ax-other.txt" 'id=review\.thread ')" = 0 ] && ok=1
  check "another branch of the same repository has no drafts" "$ok"
  stop

  run "$repo" --review-branch feature \
    --review-delete-comment 1 \
    --review-comment b.txt:3-30 "across hunks" \
    --review-comment a.txt:9 "outside the changes" \
    --capture --dump-ax "$tmp/ax-delete.txt"
  ok=0
  expect_log "review-draft deleted path=a.txt side=new lines=5-7$" 30 && ok=1
  check "deleting a draft by index logs it" "$ok"
  ok=0
  expect_log "review-draft refused path=b.txt side=new lines=3-30 " 30 && ok=1
  check "a range across two hunks is refused" "$ok"
  ok=0
  expect_log "review-draft refused path=a.txt side=new lines=9 " 30 && ok=1
  check "a line that is not in the diff is refused" "$ok"
  ok=1
  grep -q "across hunks" "$support/ReviewDrafts.json" && ok=0
  check "a refused range is not stored" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ax "$tmp/ax-delete.txt" 'id=review\.thread ')" = 2 ] && ok=1
  check "two threads remain after the delete" "$ok"
  stop

  run "$repo" --review-branch feature --dump-ax "$tmp/ax-after-delete.txt"
  ok=0
  expect_log "review-drafts count=2" 30 && expect_log "dump-ax=" 30 && [ "$(count_ax "$tmp/ax-after-delete.txt" 'id=review\.thread ')" = 2 ] && ok=1
  check "after a restart the deleted draft stays deleted (2 drafts, 2 threads)" "$ok"
  stop

  run "$repo" --review-branch feature --review-select a.txt \
    --review-gutter 6-7 --capture --dump-ax "$tmp/ax-editor.txt"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$tmp/ax-editor.txt" "id=review.commentEditor " \
    && expect_ax "$tmp/ax-editor.txt" "id=review.commentEditor.save" && expect_ax "$tmp/ax-editor.txt" "id=review.commentEditor.cancel" && ok=1
  check "dragging over two lines in the gutter opens review.commentEditor with Save and Cancel" "$ok"
  stop

  run "$repo" --review-branch feature --review-select a.txt \
    --review-gutter 1 --review-type "typed in the editor" --review-press review.commentEditor.save \
    --capture --dump-ax "$tmp/ax-saved.txt"
  ok=0
  expect_log "review-draft added path=a.txt side=new lines=1$" 40 && ok=1
  check "Save in the editor adds a draft for the clicked line" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && [ "$(count_ax "$tmp/ax-saved.txt" 'id=review\.thread ')" = 3 ] \
    && ! expect_ax "$tmp/ax-saved.txt" "id=review.commentEditor " && ok=1
  check "the editor row turns into a thread (3 threads, no editor)" "$ok"
  stop

  run "$repo" --review-branch feature --review-select a.txt \
    --review-gutter 1 --review-press review.commentEditor.cancel \
    --capture --dump-ax "$tmp/ax-cancel.txt"
  ok=0
  expect_log "dump-ax=" 40 && [ "$(count_ax "$tmp/ax-cancel.txt" 'id=review\.thread ')" = 3 ] \
    && ! expect_ax "$tmp/ax-cancel.txt" "id=review.commentEditor " && ok=1
  check "Cancel closes the editor and adds nothing" "$ok"
  stop

  run "$repo" --review-branch feature --review-select a.txt \
    --review-edit-comment 0 --review-type "edited text" --review-press review.commentEditor.save \
    --capture --dump-ax "$tmp/ax-edit.txt"
  ok=0
  expect_log "review-draft edited path=a.txt side=new lines=3$" 40 && grep -q "edited text" "$support/ReviewDrafts.json" && ok=1
  check "Edit rewrites the draft text in place" "$ok"
  stop

  run "$repo" --review-branch feature --review-select d.txt --review-comment d.txt:3 "renamed file comment"
  ok=0
  expect_log "review-draft added path=d.txt side=new lines=3$" 40 && ok=1
  check "a comment on a renamed file is added" "$ok"
  ok=0
  python3 -I - "$support/ReviewDrafts.json" <<'PY' && ok=1
import json, sys
drafts = [d for v in json.load(open(sys.argv[1])).values() for d in v]
d = next(d for d in drafts if d["path"] == "d.txt")
assert d["oldPath"] == "c.txt" and d["startOld"] == 3 and d["startNew"] == 3 and d["endOld"] == 3 and d["endNew"] == 3
PY
  check "a draft on a renamed file stores oldPath and both line numbers" "$ok"
  stop

  run "$repo" --tab changes --review-branch feature --dump-ax "$tmp/ax-changes.txt"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$tmp/ax-changes.txt" "id=diff.view" \
    && ! expect_ax "$tmp/ax-changes.txt" "id=review\.(thread|commentEditor)" && ok=1
  check "the Changes tab diff has no review rows" "$ok"
  stop

  for mode in light dark; do
    run "$repo" --appearance "$mode" --review-branch feature --review-select a.txt --snapshot "$shots/step2-$mode.png"
    ok=0
    expect_log "snapshot=" 30 && [ -s "$shots/step2-$mode.png" ] && ok=1
    check "screenshot of Review with drafts in $mode" "$ok"
    stop
  done

  run "$repo" --review-branch feature \
    --review-select a.txt --review-gutter 1 --review-type "kept across a resize" --resize-window -80 --resize-window 80 \
    --capture --dump-ax "$tmp/ax-resize.txt"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$tmp/ax-resize.txt" "id=review.commentEditor.text .*value=kept across a resize" && ok=1
  check "a typed new comment survives the editor row being recreated by a window resize" "$ok"
  stop
  rm -f "$support/ReviewDrafts.json"
  run "$repo" --review-branch feature \
    --review-select a.txt --review-comment a.txt:3 "first text" --review-edit-comment 0 --review-type "edited and kept" \
    --resize-window -80 --resize-window 80 --capture --dump-ax "$tmp/ax-resize-edit.txt"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$tmp/ax-resize-edit.txt" "id=review.commentEditor.text .*value=edited and kept" && ok=1
  check "a typed edit of a draft survives the editor row being recreated by a window resize" "$ok"
  stop
}
