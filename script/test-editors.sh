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
    *) echo "usage: script/test-editors.sh [--no-build] [--shots <dir>]" >&2; exit 2 ;;
  esac
  shift
done

if [ "$build" = 1 ]; then
  bash "$root/script/build-app.sh" > /dev/null
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/test-editors.XXXXXX")"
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

fake="com.microsoft.VSCode,com.todesktop.230313mzl4w4u92,dev.zed.Zed,com.sublimetext.4,com.jetbrains.WebStorm,com.jetbrains.pycharm,com.jetbrains.rustrover,com.jetbrains.goland,com.google.android.studio,com.apple.dt.Xcode,com.jetbrains.intellij"

menu() {
  local repo="$1"
  shift
  launch --repo "$repo" --tab changes --fake-editors "$fake" --log-open-external "$@" --editor menu --capture --dump-ax "$ax" --quit-after
  wait_log "dump-ax=" || fail=1
}

ids() {
  grep -E "glance: editor-menu (match|other) " "$log" | sed -E 's/.*id=([^ ]+) .*/\1/' | paste -sd, -
}

first_match() {
  grep -E "glance: editor-menu match " "$log" | sed -E 's/.*id=([^ ]+) .*/\1/' | paste -sd, -
}

ax="$tmp/ax.txt"

web="$tmp/web"
make_repo "$web"
printf '{"name":"w","dependencies":{"react":"1"}}\n' > "$web/package.json"
menu "$web" --snapshot "$shots/header-web.png"
check "web project lists web editors first, in order" "$([ "$(first_match)" = "editor.com.jetbrains.WebStorm,editor.com.microsoft.VSCode,editor.com.todesktop.230313mzl4w4u92,editor.dev.zed.Zed" ] && echo 1 || echo 0)"
check "web project offers other installed editors after the matching ones" "$(has "$log" 'editor-menu other id=editor.com.apple.dt.Xcode')"
check "web project does not list Xcode as matching" "$(lacks "$log" 'editor-menu match id=editor.com.apple.dt.Xcode')"
check "header has the editor button" "$(has "$ax" 'id=header.editor ')"
check "header has the editor arrow" "$(has "$ax" 'id=header.editorMenu ')"
check "the editor menu opens below the button, not over it" "$(has "$log" 'editor-popup below=1')"
check "main button names the first matching editor" "$(has "$ax" 'id=header.editor .*Open in WebStorm')"
stop

rn="$tmp/rn"
make_repo "$rn"
printf '{"name":"r","dependencies":{"react-native":"0.7"}}\n' > "$rn/package.json"
mkdir -p "$rn/ios/App.xcworkspace" "$rn/ios/App.xcodeproj" "$rn/android" "$rn/node_modules/x"
printf 'apply plugin: "com.android.application"\n' > "$rn/android/build.gradle"
printf '{"dependencies":{"react-native":"1"}}\n' > "$rn/node_modules/x/package.json"
menu "$rn"
check "react native lists WebStorm and VS Code for the whole project" "$(has "$log" "editor-menu match id=editor.com.jetbrains.WebStorm title=WebStorm url=$rn\$")"
check "react native does not list IntelliJ for android/" "$(lacks "$log" 'editor-menu match id=editor.com.jetbrains.intellij')"
check "react native does not list Cursor as matching" "$(lacks "$log" 'editor-menu match id=editor.com.todesktop')"
check "react native opens the ios workspace in Xcode" "$(has "$log" "editor-menu match id=editor.com.apple.dt.Xcode title=Xcode — ios/App.xcworkspace url=$rn/ios/App.xcworkspace\$")"
check "react native opens android/ in Android Studio" "$(has "$log" "editor-menu match id=editor.com.google.android.studio title=Android Studio — android url=$rn/android\$")"
stop

nat="$tmp/native"
make_repo "$nat"
mkdir -p "$nat/Thing.xcodeproj"
menu "$nat"
check "native project lists Xcode first on the xcodeproj" "$(has "$log" "editor-menu root=$nat scanned=true primary=com.apple.dt.Xcode:Thing.xcodeproj")"
check "native project opens the xcodeproj" "$(has "$log" "editor-menu match id=editor.com.apple.dt.Xcode title=Xcode — Thing.xcodeproj url=$nat/Thing.xcodeproj\$")"
stop

py="$tmp/py"
make_repo "$py"
printf '[project]\n' > "$py/pyproject.toml"
menu "$py"
check "python project lists PyCharm then VS Code" "$([ "$(first_match)" = "editor.com.jetbrains.pycharm,editor.com.microsoft.VSCode" ] && echo 1 || echo 0)"
stop

empty="$tmp/empty"
make_repo "$empty"
menu "$empty"
check "unknown project lists the general editors" "$([ "$(first_match)" = "editor.com.microsoft.VSCode,editor.com.todesktop.230313mzl4w4u92,editor.dev.zed.Zed,editor.com.sublimetext.4" ] && echo 1 || echo 0)"
stop

mono="$tmp/mono"
make_repo "$mono"
mkdir -p "$mono/app" "$mono/core"
printf 'name: App\ntargets:\n  App:\n    type: application\n' > "$mono/app/project.yml"
printf '[package]\n' > "$mono/core/Cargo.toml"
menu "$mono"
check "monorepo lists Xcode for app/" "$(has "$log" "editor-menu match id=editor.com.apple.dt.Xcode title=Xcode — app url=$mono/app\$")"
check "monorepo lists RustRover for core/" "$(has "$log" "editor-menu match id=editor.com.jetbrains.rustrover title=RustRover — core url=$mono/core\$")"
check "monorepo lists VS Code once" "$([ "$(grep -cE 'editor-menu match id=editor.com.microsoft.VSCode ' "$log")" = 1 ] && echo 1 || echo 0)"
stop

launch --repo "$web" --tab changes --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "click opens the repo in the first matching editor" "$(has "$log" "open-editor app=com.jetbrains.WebStorm strategy=jetbrains url=$web url=$web/a.txt\$")"
stop

launch --repo "$web" --tab changes --fake-editors "$fake" --log-open-external --editor pick:com.microsoft.VSCode --quit-after
wait_log "open-editor " || fail=1
check "picking an editor from the menu opens it" "$(has "$log" "open-editor app=com.microsoft.VSCode strategy=cli url=$web url=$web/a.txt\$")"
stop

launch --repo "$web" --tab changes --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "the chosen editor is remembered for the repository" "$(has "$log" "open-editor app=com.microsoft.VSCode strategy=cli url=$web url=$web/a.txt\$")"
stop

launch --repo "$py" --tab changes --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "another repository keeps its own default" "$(has "$log" "open-editor app=com.jetbrains.pycharm strategy=jetbrains url=$py url=$py/a.txt\$")"
stop

trees="$tmp/trees"
mkdir -p "$trees"
wt="$tmp/wt"
mkdir -p "$wt"
printf '{"name":"w"}\n' > "$wt/package.json"
make_repo "$wt"
git -C "$wt" worktree add -q "$trees/feat-tree" -b feat
launch --repo "$wt" --tab changes --show-branches --fake-editors "$fake" --log-open-external --wait-ms 1500 --checkout feat --wait-ms 2500 --editor pick:com.jetbrains.WebStorm --quit-after
wait_log "open-editor " || fail=1
check "with a worktree selected the worktree opens, not the repo" "$(has "$log" "open-editor app=com.jetbrains.WebStorm strategy=jetbrains url=$trees/feat-tree\$")"
stop

filed="$tmp/filed"
make_repo "$filed"
printf 'x\n' > "$filed/gone.txt"
printf 'y\n' > "$filed/kept.txt"
mkdir -p "$filed/dir"
printf 'z\n' > "$filed/dir/ж file.txt"
git -C "$filed" add -A
git -C "$filed" commit -q -m more
rm "$filed/gone.txt"
printf 'more\n' >> "$filed/kept.txt"

launch --repo "$filed" --tab changes --file kept.txt --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "changes tab passes the selected file with the project" "$(has "$log" "open-editor app=[^ ]+ strategy=[^ ]+ url=$filed url=$filed/kept.txt\$")"
stop

launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "history tab passes the selected commit file with the project" "$(has "$log" "open-editor app=[^ ]+ strategy=[^ ]+ url=$filed url=$filed/kept.txt\$")"
stop

launch --repo "$filed" --tab history --file "dir/ж file.txt" --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "a file path with a space and a non-ASCII character is logged percent-encoded" "$(has "$log" "open-editor app=[^ ]+ strategy=[^ ]+ url=$filed url=$filed/dir/%D0%B6%20file.txt\$")"
stop

launch --repo "$filed" --tab history --file gone.txt --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "history file deleted in the working tree opens only the project" "$(has "$log" "open-editor app=[^ ]+ strategy=[^ ]+ url=$filed\$")"
stop

launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake" --log-open-external --editor pick:com.jetbrains.WebStorm --quit-after
wait_log "open-editor " || fail=1
check "an editor picked from the menu gets the file too" "$(has "$log" "open-editor app=com.jetbrains.WebStorm strategy=jetbrains url=$filed url=$filed/kept.txt\$")"
stop

for pair in com.microsoft.VSCodeInsiders:cli com.todesktop.230313mzl4w4u92:cli dev.zed.Zed:cli com.sublimetext.4:cli com.jetbrains.intellij:jetbrains com.jetbrains.goland:jetbrains com.jetbrains.rustrover:jetbrains com.google.android.studio:jetbrains com.apple.dt.Xcode:xcode; do
  editor="${pair%%:*}"
  strategy="${pair##*:}"
  launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake,com.microsoft.VSCodeInsiders" --log-open-external --editor "pick:$editor" --quit-after
  wait_log "open-editor " || fail=1
  check "$editor opens with the $strategy strategy" "$(has "$log" "open-editor app=$editor strategy=$strategy url=$filed url=$filed/kept.txt\$")"
  stop
done

external() {
  grep -E "glance: open-external " "$log" | sed -E 's/.*glance: open-external //'
}

launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake" --log-open-external --editor pick:com.microsoft.VSCode --quit-after
wait_log "open-external cli " || fail=1
check "a CLI editor runs its binary with the project and the file" "$(has "$log" "open-external cli exec=/Applications/VS%20Code.app/Contents/Resources/app/bin/code arg=$filed arg=$filed/kept.txt\$")"
stop

launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake" --log-open-external --editor pick:com.jetbrains.WebStorm --quit-after
wait_log "open-external jetbrains " || fail=1
check "a JetBrains IDE starts a new instance with the project and the file as arguments" "$(has "$log" "open-external jetbrains app=/Applications/WebStorm.app new-instance=1 arg=$filed arg=$filed/kept.txt\$")"
stop

launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake" --fake-running-editors none --log-open-external --editor pick:com.apple.dt.Xcode --quit-after
wait_log "open-external workspace app=/Applications/Xcode.app arg=$filed/kept.txt" || fail=1
check "Xcode that is not running opens the project, waits, then opens the file" "$([ "$(external | paste -sd'|' -)" = "workspace app=/Applications/Xcode.app arg=$filed|xcode wait=cold|workspace app=/Applications/Xcode.app arg=$filed/kept.txt" ] && echo 1 || echo 0)"
stop

launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake" --fake-running-editors com.apple.dt.Xcode --log-open-external --editor pick:com.apple.dt.Xcode --quit-after
wait_log "open-external workspace app=/Applications/Xcode.app arg=$filed/kept.txt" || fail=1
check "Xcode that is already running opens the project and the file without waiting" "$([ "$(external | paste -sd'|' -)" = "workspace app=/Applications/Xcode.app arg=$filed|xcode wait=warm|workspace app=/Applications/Xcode.app arg=$filed/kept.txt" ] && echo 1 || echo 0)"
stop

apps="$tmp/apps"
mkdir -p "$apps/VS Code.app/Contents/Resources/app/bin"
printf '#!/bin/sh\n' > "$apps/VS Code.app/Contents/Resources/app/bin/code"
chmod +x "$apps/VS Code.app/Contents/Resources/app/bin/code"
launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake" --fake-editors-dir "$apps" --log-open-external --editor pick:com.microsoft.VSCode --quit-after
wait_log "open-external " || fail=1
check "a CLI that exists in the app bundle is used" "$(has "$log" "open-editor app=com.microsoft.VSCode strategy=cli url=$filed url=$filed/kept.txt\$")"
check "the CLI of the app bundle is the one that runs" "$(has "$log" "open-external cli exec=$apps/VS%20Code.app/Contents/Resources/app/bin/code arg=$filed arg=$filed/kept.txt\$")"
stop

launch --repo "$filed" --tab history --file kept.txt --fake-editors "$fake" --fake-editors-dir "$apps" --log-open-external --editor pick:com.sublimetext.4 --quit-after
wait_log "open-external " || fail=1
check "an editor whose bundle lacks the CLI falls back to workspace" "$(has "$log" "open-editor app=com.sublimetext.4 strategy=workspace url=$filed url=$filed/kept.txt\$")"
check "the fallback opens both urls with the app" "$(has "$log" "open-external workspace app=$apps/Sublime%20Text.app arg=$filed arg=$filed/kept.txt\$")"
stop

printf 'n\n' > "$trees/feat-tree/n.txt"
launch --repo "$wt" --tab changes --show-branches --fake-editors "$fake" --log-open-external --wait-ms 1500 --checkout feat --wait-ms 2500 --switch-file n.txt --wait-ms 500 --editor pick:com.jetbrains.WebStorm --quit-after
wait_log "open-editor " || fail=1
check "with a worktree selected the file is under the worktree" "$(has "$log" "open-editor app=com.jetbrains.WebStorm strategy=jetbrains url=$trees/feat-tree url=$trees/feat-tree/n.txt\$")"
stop

launch --repo "$filed" --tab review --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "review tab without a selected file opens only the project" "$(has "$log" "open-editor app=[^ ]+ strategy=[^ ]+ url=$filed\$")"
stop

rv="$tmp/rv"
mkdir -p "$rv"
git -C "$rv" init -q -b main
git -C "$rv" config user.name test
git -C "$rv" config user.email test@example.com
printf 'one\n' > "$rv/a.txt"
printf 'gone\n' > "$rv/c.txt"
git -C "$rv" add -A
git -C "$rv" commit -q -m init
git -C "$rv" checkout -q -b feature
printf 'two\n' >> "$rv/a.txt"
git -C "$rv" rm -q c.txt
git -C "$rv" add -A
git -C "$rv" commit -q -m work
launch --repo "$rv" --tab review --review-branch feature --review-select a.txt --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "review tab with a selected file opens the project and the file" "$(has "$log" "open-editor app=[^ ]+ strategy=[^ ]+ url=$rv url=$rv/a.txt\$")"
stop

launch --repo "$rv" --tab review --review-branch feature --review-select c.txt --fake-editors "$fake" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "review file missing on disk opens only the project" "$(has "$log" "open-editor app=[^ ]+ strategy=[^ ]+ url=$rv\$")"
stop

gofull="$tmp/gorepo"
make_repo "$gofull"
printf 'module x\n' > "$gofull/go.mod"
menu "$gofull"
check "go project lists GoLand then VS Code" "$([ "$(first_match)" = "editor.com.jetbrains.goland,editor.com.microsoft.VSCode" ] && echo 1 || echo 0)"
stop

andr="$tmp/andr"
make_repo "$andr"
mkdir -p "$andr/app" "$andr/lib"
printf 'include(":app")\n' > "$andr/settings.gradle.kts"
printf 'plugins {}\n' > "$andr/app/build.gradle.kts"
printf 'plugins {}\n' > "$andr/lib/build.gradle.kts"
menu "$andr"
check "android project lists Android Studio and IntelliJ on the root" "$([ "$(first_match)" = "editor.com.google.android.studio,editor.com.jetbrains.intellij" ] && echo 1 || echo 0)"
check "android modules add no duplicate entries" "$(lacks "$log" 'title=[A-Za-z ]+ — (app|lib)')"
stop

pyroot="$tmp/pyroot"
make_repo "$pyroot"
mkdir -p "$pyroot/docs"
printf '[project]\n' > "$pyroot/pyproject.toml"
printf 'sphinx\n' > "$pyroot/docs/requirements.txt"
menu "$pyroot"
check "a kind found at the root is not repeated for subfolders" "$(lacks "$log" 'title=PyCharm — docs')"
stop

broken="$tmp/broken"
make_repo "$broken"
printf '{ "react-native": nope' > "$broken/package.json"
menu "$broken"
check "unparsable package.json counts as web" "$(has "$log" 'editor-menu match id=editor.dev.zed.Zed ')"
stop

webnm="$tmp/webnm"
make_repo "$webnm"
printf '{"name":"w"}\n' > "$webnm/package.json"
mkdir -p "$webnm/node_modules/x"
printf '{"dependencies":{"react-native":"1"}}\n' > "$webnm/node_modules/x/package.json"
menu "$webnm"
check "package.json inside node_modules is ignored" "$(has "$log" 'editor-menu match id=editor.dev.zed.Zed ')"
stop

peer="$tmp/peer"
make_repo "$peer"
printf '{"peerDependencies":{"react-native":"1"}}\n' > "$peer/package.json"
menu "$peer"
check "react-native in peerDependencies counts as react native" "$(lacks "$log" 'editor-menu match id=editor.dev.zed.Zed ')"
stop

gen="$tmp/gen"
make_repo "$gen"
mkdir -p "$gen/Pkg.framework" "$gen/Thing.xcodeproj/inner" "$gen/dep.bundle"
printf '[package]\n' > "$gen/Pkg.framework/Cargo.toml"
printf '[package]\n' > "$gen/dep.bundle/Cargo.toml"
printf 'name: Notes\n' > "$gen/project.yml"
menu "$gen"
check "bundle folders are not scanned" "$(lacks "$log" 'editor-menu match id=editor.com.jetbrains.rustrover')"
check "project.yml without targets is not an Xcode project" "$(has "$log" 'editor-menu match id=editor.com.apple.dt.Xcode title=Xcode — Thing.xcodeproj ')"
stop

gen2="$tmp/gen2"
make_repo "$gen2"
printf 'name: Notes\ntargets:\n  App:\n    type: application\n' > "$gen2/project.yml"
menu "$gen2"
check "project.yml with targets opens the folder in Xcode" "$(has "$log" "editor-menu match id=editor.com.apple.dt.Xcode title=Xcode url=$gen2\$")"
stop

launch --repo "$web" --tab changes --fake-editors "${fake/com.microsoft.VSCode,/}" --log-open-external --editor click --quit-after
wait_log "open-editor " || fail=1
check "a remembered editor that is gone falls back to the first matching one" "$(has "$log" "open-editor app=com.jetbrains.WebStorm strategy=jetbrains url=$web url=$web/a.txt\$")"
stop

launch --repo "$web" --tab changes --fake-editors "$fake" --log-open-external --open-repo "$py" --editor menu --quit-after
wait_log "editor-menu root" || fail=1
check "switching the repository rescans the project" "$(has "$log" "editor-menu root=$py scanned=true primary=com.jetbrains.pycharm")"
stop

launch --repo "$web" --tab changes --fake-editors "$fake" --log-open-external --editor-scan-delay-ms 8000 --open-repo "$py" --wait-ms 1500 --editor menu-now --editor click-now --quit-after
wait_log "editor-click " || fail=1
check "right after a switch no entries of the previous repository remain" "$(has "$log" "editor-menu root=$py scanned=false primary=\$")"
check "clicking before the scan finishes opens nothing" "$(lacks "$log" 'open-editor ')"
stop

clean="$tmp/clean"
make_repo "$clean"
git -C "$clean" add -A
git -C "$clean" commit -q -m all
launch --repo "$clean" --tab changes --fake-editors "$fake" --editor-scan-delay-ms 6000 --dump-ax "$ax" --snapshot "$shots/header-scanning.png"
wait_log "dump-ax=" || fail=1
check "clean repository shows the editor button while scanning" "$(has "$ax" 'id=header.editor label=Open in Editor .*enabled=false')"
check "clean repository shows the editor arrow while scanning" "$(has "$ax" 'id=header.editorMenu ')"
stop

launch --repo "$clean" --tab changes --fake-editors "$fake" --dump-ax "$ax" --snapshot "$shots/header-clean.png"
wait_log "dump-ax=" || fail=1
check "clean repository shows the editor button" "$(has "$ax" 'id=header.editor ')"
stop

launch --repo "$web" --tab changes --fake-editors "$fake" --log-open-external --editor other:/System/Applications/TextEdit.app --editor pick:com.apple.TextEdit --quit-after
wait_log "open-editor " || fail=1
check "an app chosen with Other… opens" "$(has "$log" "open-editor app=com.apple.TextEdit strategy=workspace url=$web url=$web/a.txt\$")"
stop

launch --repo "$web" --tab changes --fake-editors "$fake" --log-open-external --editor menu --editor click --quit-after
wait_log "open-editor " || fail=1
check "an app chosen with Other… stays in the menu" "$(has "$log" 'editor-menu other id=editor.com.apple.TextEdit ')"
check "an app chosen with Other… is remembered for the repository" "$(has "$log" "open-editor app=com.apple.TextEdit strategy=workspace url=$web url=$web/a.txt\$")"
stop

launch --repo "$web" --tab changes --fake-editors "$fake" --dump-menu
wait_log "menu: Help" 90 || fail=1
check "Repository menu has Open in <Editor> with shift-command-E" "$(has "$log" 'menu:   Open in .*  ⇧⌘E')"
check "Repository menu has the Open in… submenu" "$(has "$log" 'menu:   Open in…')"
stop

[ "$fail" = 0 ] && echo "all editor checks passed"
exit "$fail"
