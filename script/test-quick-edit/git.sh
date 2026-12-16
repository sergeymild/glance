gitdir="$tmp/git"
mkdir -p "$gitdir"
git -C "$gitdir" init -q -b main
git -C "$gitdir" config user.name test
git -C "$gitdir" config user.email test@example.com
seq 1 40 | sed 's/^/line /' > "$gitdir/tracked.txt"
printf 'ignored.txt\n' > "$gitdir/.gitignore"
git -C "$gitdir" add -A
git -C "$gitdir" commit -q -m init
sed -i '' -e 's/^line 3$/line three/' -e 's/^line 10$/line ten/' -e 's/^line 20$/line twenty/' -e 's/^line 30$/line thirty/' "$gitdir/tracked.txt"
printf 'new file\n' > "$gitdir/untracked.txt"
printf 'ignored file\n' > "$gitdir/ignored.txt"

run_edit "$gitdir/tracked.txt" --appearance light --wait-ms 1500 --snapshot "$shots/quick-repo-light.png"
ok=0
expect_log "change-bars added=0 modified=4 deleted=0" 20 && expect_log "quick-bars-ms=[0-9]+" 5 \
  && before "quick-first-frame-ms=" "change-bars" && ok=1
check "git: a tracked file with 4 changed lines gets 4 modified bars after the first frame" "$ok"
echo "info: $(grep -oE 'quick-(first-frame|bars)-ms=[0-9]+' "$log" | tr '\n' ' ')"
ok=0
expect_log "snapshot=" 30 && [ -s "$shots/quick-repo-light.png" ] && ok=1
check "git: the repo snapshot is not empty" "$ok"
ok=0
grep -q "glance: quick-edit: repo-model=0 main-window=0 prefetch=0" "$log" && ! grep -q "glance: repo-model-created" "$log" \
  && ! grep -q "glance: main-window-created" "$log" && ok=1
check "git: no repo model and no repo window" "$ok"
stop

for name in untracked ignored; do
  run_edit "$gitdir/$name.txt" --wait-ms 3000 --quit-after
  expect_log "edit-steps-done" 20
  ok=0
  expect_log "quick-first-frame-ms=" 5 && ! grep -q "glance: change-bars" "$log" && ! grep -q "glance: quick-bars-ms" "$log" && ok=1
  check "git: an $name file gets no bars" "$ok"
  stop
done

outside="$(mktemp -d "${TMPDIR:-/tmp}/glance-outside.XXXXXX")"
outside="$(cd "$outside" && pwd -P)"
seq 1 10 > "$outside/plain.txt"
ok=0
git -C "$outside" rev-parse --git-dir > /dev/null 2>&1 || ok=1
check "git: the outside folder has no .git anywhere above" "$ok"
run_edit "$outside/plain.txt" --wait-ms 3000 --quit-after
expect_log "edit-steps-done" 20
ok=0
expect_log "quick-first-frame-ms=" 5 && ! grep -q "glance: change-bars" "$log" && ok=1
check "git: a file outside a repo gets no bars" "$ok"
stop
rm -rf "${outside:?}"

mkdir -p "$gitdir/sub/deep"
seq 1 40 | sed 's/^/row /' > "$gitdir/sub/deep/nested.txt"
git -C "$gitdir" add sub
git -C "$gitdir" commit -q -m nested
sed -i '' 's/^row 5$/row five/' "$gitdir/sub/deep/nested.txt"
run_edit "$gitdir/sub/deep/nested.txt" --wait-ms 1500 --quit-after
ok=0
expect_log "change-bars added=0 modified=1 deleted=0" 20 && ok=1
check "git: a file in a subfolder of the repo gets bars" "$ok"
stop

link_dir="$tmp/git-link"
mkdir -p "$link_dir"
ln -s "$gitdir/sub/deep/nested.txt" "$link_dir/link.txt"
run_edit "$link_dir/link.txt" --wait-ms 1500 --quit-after
ok=0
expect_log "change-bars added=0 modified=1 deleted=0" 20 && ok=1
check "git: a file opened through a symlink into the repo gets bars" "$ok"
stop

git -C "$gitdir" worktree add -q -b side "$tmp/git-wt"
sed -i '' 's/^line 7$/line seven/' "$tmp/git-wt/tracked.txt"
run_edit "$tmp/git-wt/tracked.txt" --wait-ms 1500 --quit-after
ok=0
[ -f "$tmp/git-wt/.git" ] && expect_log "change-bars added=0 modified=1 deleted=0" 20 && ok=1
check "git: a worktree whose .git is a file gets bars" "$ok"
stop
