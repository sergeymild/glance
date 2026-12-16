#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/script/proc.sh"
app="$root/.build/xcode/Build/Products/Release/Glance.app"
ffmpeg="${FFMPEG:-/opt/homebrew/bin/ffmpeg}"

build=1
out="$root/docs/screenshots/live-markdown.gif"
frames=""
theme=light
width=960
fps=15
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-build) build=0 ;;
    --out) out="$2"; shift ;;
    --frames) frames="$2"; shift ;;
    --appearance) theme="$2"; shift ;;
    --width) width="$2"; shift ;;
    --fps) fps="$2"; shift ;;
    *) echo "usage: script/demo-markdown.sh [--no-build] [--out <gif>] [--frames <dir>] [--appearance light|dark] [--width <px>] [--fps <n>]" >&2; exit 2 ;;
  esac
  shift
done

if [ "$build" = 1 ]; then
  bash "$root/script/build-app.sh" > /dev/null
fi
[ -d "$app" ] || { echo "no app at $app" >&2; exit 1; }
[ -x "$ffmpeg" ] || { echo "no ffmpeg at $ffmpeg" >&2; exit 1; }

mkdir -p "$root/.build"
tmp="$(mktemp -d "$root/.build/demo-markdown.XXXXXX")"
tmp="$(cd "$tmp" && pwd -P)"
support="$tmp/support"
log="$support/glance.log"
mkdir -p "$support"
[ -n "$frames" ] || frames="$tmp/frames"
mkdir -p "$frames"

docs="/tmp/notes"
mkdir "$docs"
doc="$docs/launch-plan.md"

cleanup() {
  stop_all_apps "$tmp"
  rm -rf "${docs:?}"
  chmod -R u+w "$tmp" 2>/dev/null || true
  rm -rf "${tmp:?}"
}
trap cleanup EXIT

cat > "$doc" <<'MD'
# Launch plan
The **v2 release**: *what ships*, what slips, and ~~what we dropped~~. Run `make release` when ready.
## Tasks
- Write the changelog
- Update the docs
- Tag the build

1. Freeze the branch
2. Run the checks

- [x] Draft the announcement
- [ ] Review the migration guide

> Keep it small.
> > Ship what is ready.

```swift
func release(_ version: String) {
  print("Shipping \(version)")
}
```

| Step | Owner | Status |
| --- | --- | --- |
| Docs | Ana | done |
| Build | Sam | open |

See the [release notes](https://example.com/notes) for details.
MD

steps=()
manifest="$tmp/manifest.txt"
: > "$manifest"
n=0

shot() {
  n=$((n + 1))
  local name
  name="$(printf 'f%03d' "$n")"
  steps+=(--wait-ms 120 --capture-to "$frames/$name")
  echo "$name $1" >> "$manifest"
}

caret() {
  steps+=(--select-lines "$1-$1" --type '\h' --wait-ms 200)
}

typing() {
  local text="$1" chunk
  while [ -n "$text" ]; do
    chunk="${text:0:2}"
    text="${text:2}"
    steps+=(--type "$chunk")
    shot 0.12
  done
}

caret 7
shot 1.6
caret 1
shot 1.2
caret 2
shot 1.8
caret 5
shot 1.0
caret 6
steps+=(--type '\e')
shot 0.5
steps+=(--type '\n')
shot 0.9
typing "Announce it"
shot 0.5
steps+=(--type '\t')
shot 1.4
steps+=(--click-task 13)
shot 1.6
steps+=(--toggle-markdown)
shot 2.2
steps+=(--toggle-markdown)
shot 1.6

launch --edit "$doc:7" --appearance "$theme" "${steps[@]}"
wait_app_pid "$support"
tries=0
while ! grep -q "glance: edit-steps-done" "$log" 2>/dev/null && [ "$tries" -lt 900 ]; do
  sleep 0.2
  tries=$((tries + 1))
done
grep -q "glance: edit-steps-done" "$log" || { echo "steps did not finish" >&2; exit 1; }
stop_app "$support"
rm -f "$frames"/*.ax.txt

list="$tmp/frames.txt"
: > "$list"
last=""
while read -r name hold; do
  printf "file '%s/%s.png'\nduration %s\n" "$frames" "$name" "$hold" >> "$list"
  last="$name"
done < "$manifest"
printf "file '%s/%s.png'\n" "$frames" "$last" >> "$list"

mkdir -p "$(dirname "$out")"
"$ffmpeg" -v error -y -f concat -safe 0 -i "$list" \
  -vf "fps=$fps,scale=$width:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=full[p];[b][p]paletteuse=dither=none" \
  -loop 0 "$out"
ls -l "$out"
