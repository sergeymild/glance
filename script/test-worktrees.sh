#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/script/proc.sh"
app="$root/.build/xcode/Build/Products/Release/Glance.app"

build=1
shots=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-build) build=0 ;;
    --shots) shots="$2"; shift ;;
    *) echo "usage: script/test-worktrees.sh [--no-build] [--shots <dir>]" >&2; exit 2 ;;
  esac
  shift
done

if [ "$build" = 1 ]; then
  bash "$root/script/build-app.sh" > /dev/null
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/test-worktrees.XXXXXX")"
tmp="$(cd "$tmp" && pwd -P)"
support="$tmp/support"
log="$support/glance.log"
mkdir -p "$support"
[ -n "$shots" ] || shots="$tmp/shots"
mkdir -p "$shots"

cleanup() {
  stop_all_apps "$tmp"
  rm -rf "${tmp:?}"
}
trap cleanup EXIT

fail=0
check() {
  if [ "$2" = 1 ]; then
    echo "ok   $1"
  else
    echo "FAIL $1"
    fail=1
  fi
}

has() {
  grep -qE "$2" "$1" 2>/dev/null && echo 1 || echo 0
}

lacks() {
  grep -qE "$2" "$1" 2>/dev/null && echo 0 || echo 1
}

stop() {
  wait_app_pid "$support" || fail=1
  stop_app "$support"
  sleep 0.5
}

wait_log() {
  local pattern="$1" deadline=$((SECONDS + ${2:-30}))
  while [ "$SECONDS" -lt "$deadline" ]; do
    grep -qE "glance: $pattern" "$log" 2>/dev/null && return 0
    sleep 0.2
  done
  return 1
}

make_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b main
  git -C "$dir" config user.name test
  git -C "$dir" config user.email test@example.com
  printf 'one\n' > "$dir/a.txt"
  git -C "$dir" add -A
  git -C "$dir" commit -q -m init
  printf 'two\n' >> "$dir/a.txt"
}

repo="$tmp/repo"
trees="$tmp/trees"
make_repo "$repo"
mkdir -p "$trees"
git -C "$repo" worktree add -q "$trees/keep" -b keep
git -C "$repo" worktree add -q "$trees/gone" -b gone
git -C "$repo" worktree add -q "$trees/lost" -b lost

go="$tmp/go"
go2="$tmp/go2"
ax="$tmp/ax.txt"
ax_before="$tmp/ax-before.ax.txt"
launch --repo "$repo" --tab changes --show-worktrees --wait-file "$go" --wait-ms 1200 --capture-to "$tmp/ax-before" --wait-file "$go2" --activate --wait-ms 1200 --capture --dump-ax "$ax" --quit-after
wait_log "edit-step=wait-file" || fail=1
rm -rf "${trees:?}/lost"
sleep 3
touch "$go"
wait_log "dump-ax=.*ax-before" || fail=1
check "no refresh before activation: the deleted worktree is still listed" "$(has "$ax_before" 'id=worktrees.row label=lost,')"
check "nothing refreshed on focus before activation" "$(lacks "$log" 'glance: refresh-on-focus')"
git -C "$repo" worktree remove "$trees/gone"
touch "$go2"
wait_log "dump-ax=.*/ax.txt" || fail=1
check "activation refreshed the repository once" "$([ "$(grep -cE 'glance: refresh-on-focus' "$log")" = 1 ] && echo 1 || echo 0)"
check "worktree removed with git is gone after activation" "$(lacks "$ax" 'id=worktrees.row label=gone,')"
check "worktree deleted from disk is gone after activation" "$(lacks "$ax" 'id=worktrees.row label=lost,')"
check "other worktree stays after activation" "$(has "$ax" 'id=worktrees.row label=keep,')"
stop

branches="$tmp/branches"
make_repo "$branches"
git -C "$branches" worktree add -q "$trees/feat-tree" -b feat
git -C "$branches" branch free
for mode in light dark; do
  launch --repo "$branches" --tab changes --show-branches --appearance "$mode" --dump-ax "$ax" --snapshot "$shots/branches-worktree-$mode.png"
  wait_log "dump-ax=" || fail=1
  check "branch in another worktree carries its path ($mode)" "$(has "$ax" 'id=branches.row label=feat .*value=[^ ]*feat-tree')"
  check "free branch has no worktree path ($mode)" "$(lacks "$ax" 'id=branches.row label=free .*feat-tree')"
  stop
done

launch --repo "$branches" --tab changes --show-branches --wait-ms 1500 --checkout feat --wait-ms 2500 --dump-ax "$ax" --capture --quit-after
wait_log "dump-ax=" || fail=1
check "checkout of a worktree branch runs no git checkout" "$(lacks "$log" 'git-op=checkout')"
check "checkout of a worktree branch opens that worktree" "$(has "$ax" 'Current Worktree, feat-tree')"
stop

away="$tmp/away"
make_repo "$away"
git -C "$away" worktree add -q "$trees/offline" -b offline
git -C "$away" worktree lock "$trees/offline"
rm -rf "${trees:?}/offline"
launch --repo "$away" --tab changes --show-branches --wait-ms 1500 --checkout offline --wait-ms 1500 --dump-ax "$ax" --capture --quit-after
wait_log "dump-ax=" || fail=1
check "checkout of a branch whose worktree folder is missing reports it" "$(has "$log" 'checkout-blocked=missing-worktree')"
check "checkout of a branch whose worktree folder is missing runs no git checkout" "$(lacks "$log" 'git-op=checkout')"
check "checkout of a branch whose worktree folder is missing stays in the current worktree" "$(lacks "$ax" 'Current Worktree, offline')"
stop

nested="$tmp/nested"
make_repo "$nested"
git -C "$nested" worktree add -q "$nested/.worktrees/inner" -b inner
printf 'fresh\n' > "$nested/fresh.txt"
for mode in light dark; do
  launch --repo "$nested" --tab changes --appearance "$mode" --dump-ax "$ax" --snapshot "$shots/changes-nested-$mode.png"
  wait_log "dump-ax=" || fail=1
  check "nested worktree is not listed in changes ($mode)" "$(lacks "$ax" '\.worktrees')"
  check "real untracked file is still listed ($mode)" "$(has "$ax" 'fresh.txt')"
  stop
done

[ "$fail" = 0 ] && echo "all worktree checks passed"
exit "$fail"
