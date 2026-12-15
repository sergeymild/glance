stopped_pids=""

launch() {
  : > "$log"
  rm -f "$support/glance.pid"
  launched=1
  open -g -n "$app" --args --support-dir "$support" "$@"
}

owned() {
  local cmd pid="$1" pattern
  shift
  cmd="$(ps -p "$pid" -o command= 2>/dev/null || true)"
  [ -n "$cmd" ] || return 1
  for pattern in "$@"; do
    case "$cmd" in *"$pattern"*) return 0 ;; esac
  done
  return 1
}

kill_pid() {
  local pid="$1" tries=0
  shift
  [ -n "$pid" ] || return 0
  owned "$pid" "$@" || return 0
  kill "$pid" 2>/dev/null || true
  while owned "$pid" "$@" && [ "$tries" -lt 30 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  if owned "$pid" "$@"; then
    kill -9 "$pid" 2>/dev/null || true
    sleep 0.2
  fi
}

stop_app() {
  local support="$1" pid
  pid="$(cat "$support/glance.pid" 2>/dev/null || true)"
  [ -z "$pid" ] || stopped_pids="$stopped_pids $pid"
  kill_pid "$pid" "--support-dir $support"
  rm -f "$support/glance.pid"
}

wait_app_pid() {
  local support="$1" tries=0
  while [ ! -s "$support/glance.pid" ] && [ "$tries" -lt 300 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  [ -s "$support/glance.pid" ] && return 0
  echo "FAIL no glance.pid appeared in $support within 30s" >&2
  return 1
}

live_fakes() {
  local root="$1" match="${2:-}" list listing alive pid
  list="$(find "$root" -name fake.pids -type f -exec cat {} + 2>/dev/null | sort -u | paste -sd, - || true)"
  [ -n "$list" ] || return 0
  listing="$(ps -p "$list" -o pid=,command= 2>/dev/null || true)"
  if [ -n "$match" ]; then
    alive="$(printf '%s\n' "$listing" | grep -F -e "$match" | awk '{printf " %s ", $1}' || true)"
  else
    alive="$(printf '%s\n' "$listing" | grep -F -e "$root" -e "sleep 47." | awk '{printf " %s ", $1}' || true)"
  fi
  for pid in ${list//,/ }; do
    case "$alive" in *" $pid "*) echo "$pid" ;; esac
  done
}

stop_fakes() {
  local root="$1" pid tries=0
  while [ -n "$(live_fakes "$root")" ] && [ "$tries" -lt 20 ]; do
    for pid in $(live_fakes "$root"); do
      kill "$pid" 2>/dev/null || true
    done
    sleep 0.1
    tries=$((tries + 1))
  done
  for pid in $(live_fakes "$root"); do
    kill -9 "$pid" 2>/dev/null || true
  done
  find "$root" -name fake.pids -type f -delete 2>/dev/null || true
}

stop_all_apps() {
  local root="$1" file
  for file in "$root"/*/glance.pid; do
    [ -f "$file" ] && stop_app "$(dirname "$file")"
  done
  return 0
}
