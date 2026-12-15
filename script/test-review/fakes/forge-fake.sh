here="$(cd "$(dirname "$0")" && pwd)"
source "$here/fake.env"
tool="$(basename "$0")"
echo $$ >> "$here/fake.pids"

if [ "$tool" = gh ]; then
  cfg_env="${GH_CONFIG_DIR:-}"
else
  cfg_env="${GLAB_CONFIG_DIR:-}"
fi
cfg="${cfg_env:-$here/config-default}"
cfg_name="default"
[ -n "$cfg_env" ] && cfg_name="$(basename "$cfg_env")"
as=""
if [ -n "${GH_TOKEN:-}" ]; then
  as="${GH_TOKEN#tok-}"
elif [ -f "$cfg/logins" ]; then
  as="$(head -1 "$cfg/logins")"
fi

host=""
user=""
prev=""
for arg in "$@"; do
  [ "$prev" = --hostname ] && host="$arg"
  [ "$prev" = --user ] && user="$arg"
  prev="$arg"
done
hostok=1
if [ -f "$cfg/hosts-allowed" ] && ! grep -qxF "$host" "$cfg/hosts-allowed"; then
  hostok=0
fi

if [ "${1:-}" = auth ]; then
  jq -cn --arg tool "$tool" --arg cfg "$cfg_name" --arg as "$as" '{tool: $tool, cfg: $cfg, as: $as, argv: $ARGS.positional, stdin: ""}' --args -- "$@" >> "$FAKE_LOG"
  if [ "${2:-}" = token ]; then
    echo "tok-$user"
    exit 0
  fi
  if [ -n "${FAKE_LOGGED_OUT:-}" ] || [ "$hostok" = 0 ]; then
    echo "You are not logged in" >&2
    exit 1
  fi
  if [ -f "$cfg/logins" ]; then
    if [ ! -s "$cfg/logins" ]; then
      echo "You are not logged in" >&2
      exit 1
    fi
    echo "$host"
    while read -r login; do
      echo "  Logged in to $host account $login ($cfg/hosts.yml)"
      echo "  - Active account: true"
    done < "$( [ -f "$cfg/status-logins" ] && echo "$cfg/status-logins" || echo "$cfg/logins" )"
  fi
  exit 0
fi

stdin=""
method=GET
prev=""
after=""
for arg in "$@"; do
  [ "$prev" = --method ] && method="$arg"
  case "$arg" in after=*) after="${arg#after=}" ;; esac
  [ "$arg" = "-" ] && [ "$prev" = --input ] && stdin="$(cat)"
  prev="$arg"
done
jq -cn --arg tool "$tool" --arg cfg "$cfg_name" --arg as "$as" --arg stdin "$stdin" '{tool: $tool, cfg: $cfg, as: $as, argv: $ARGS.positional, stdin: $stdin}' --args -- "$@" >> "$FAKE_LOG"

if [ -f "$here/hang" ]; then
  exec -a "$here/$tool hang" sleep 300
  exit 1
fi
if [ -f "$here/slow-markdown" ]; then
  for arg in "$@"; do
    if [ "$arg" = markdown ]; then
      jq -cn '{marker: "markdown-start"}' >> "$FAKE_LOG"
      touch "$here/markdown-started"
      for _ in $(seq 150); do
        [ -f "$here/slow-markdown" ] || exit 0
        sleep 0.1
      done
      jq -cn '{marker: "markdown-end"}' >> "$FAKE_LOG"
    fi
  done
fi
if [ -f "$here/always-401" ]; then
  echo "glab: 401 Unauthorized" >&2
  exit 1
fi
if [ -f "$here/require-cf" ]; then
  header=""
  prev=""
  for arg in "$@"; do
    [ "$prev" = -H ] && case "$arg" in cf-access-token:*) header="$arg" ;; esac
    prev="$arg"
  done
  if [ "$header" != "cf-access-token: $(cat "$here/cf-token" 2> /dev/null)" ] || [ ! -s "$here/cf-token" ]; then
    echo "Get \"https://$host/api/v4/user\": redirected to https://team.cloudflareaccess.com/cdn-cgi/access/login" >&2
    exit 1
  fi
fi
if [ -f "$here/require-pat" ] && [ -n "${GITLAB_TOKEN:-}" ] && [ "${GITLAB_HOST:-}" != "$host" ]; then
  echo "! GITLAB_TOKEN is set, but \"$host\" is neither the default host nor a configured host, so $tool did not send the credential to it." >&2
  exit 1
fi
if [ -f "$here/require-pat" ] && [ "${GITLAB_TOKEN:-}" != "glpat-fake0123abc" ]; then
  echo "glab: 401 Unauthorized" >&2
  exit 1
fi
if [ -f "$cfg/unreachable" ] && [ "$hostok" = 1 ]; then
  echo "Get \"https://$host/api\": dial tcp: lookup $host: no such host" >&2
  exit 1
fi
if { [ "$hostok" = 0 ] && [ -z "${GITLAB_TOKEN:-}" ]; } || { [ -f "$cfg/access" ] && ! grep -qxF "$as" "$cfg/access"; }; then
  echo "$tool: Not Found (HTTP 404)" >&2
  exit 1
fi

if [ "$method" = POST ] && [ -n "${FAKE_FAIL_POST:-}" ] && [ "$(grep -c '"POST"' "$FAKE_LOG")" = "$FAKE_FAIL_POST" ]; then
  echo "boom" >&2
  exit 1
fi

full="${!#}"
path="${full%%\?*}"
if [ -f "$here/gh-401-once" ] && [ "$tool" = gh ] && [[ "$path" == */pulls ]]; then
  rm -f "$here/gh-401-once"
  echo "gh: HTTP 401" >&2
  exit 1
fi
if [ "$path" = user ] && [ -n "${FAKE_USER:-$as}" ]; then
  jq -cn --arg user "${FAKE_USER:-$as}" '{login: $user, username: $user}'
  exit 0
fi
case "$path" in
  */approvals)
    if [ -n "${FAKE_APPROVED:-}" ]; then
      jq -cn --arg user "$FAKE_APPROVED" '{approved_by: [{user: {username: $user}}]}'
      exit 0
    fi
    ;;
esac
if [ -f "$here/endless" ] && [[ "$full" == *"&page="* ]]; then
  jq -cn '[range(100) | {id: "n\(.)", individual_note: true, notes: [{id: (. + 1), body: "x", author: {username: "u"}, created_at: "2026-01-01T00:00:00Z", system: true}]}]'
  exit 0
fi
if [ "$path" = graphql ]; then
  kind="$(printf '%s\n' "$*" | grep -oE 'unresolveReviewThread|resolveReviewThread|addPullRequestReviewThreadReply|on PullRequestReviewThread|reviewThreads' | head -1)"
  [ "$kind" = "on PullRequestReviewThread" ] && kind=node
  name="graphql_${kind:-query}"
  [ -n "$after" ] && name="${name}_after_${after}"
else
  name="$(printf '%s' "$path" | sed 's/%2F/\//g' | tr -c 'A-Za-z0-9' '_')"
  page="$(printf '%s' "$full" | sed -nE 's/.*[?&]page=([0-9]+).*/\1/p')"
  [ -n "$page" ] && [ "$page" != 1 ] && name="${name}_p${page}"
fi
[ "$method" = GET ] || name="${method}_$name"
file="$FAKE_FIXTURES/$name.json"
if [ "${kind:-}" = reviewThreads ] && [ "$(grep -c reviewThreads "$FAKE_LOG")" -ge 2 ] && [ -f "$FAKE_FIXTURES/$name.second.json" ]; then
  file="$FAKE_FIXTURES/$name.second.json"
fi
if [ -n "${FAKE_SWITCH:-}" ] && [ -f "$FAKE_FIXTURES/$name.second.json" ] && [ "$(grep -cF "$path?" "$FAKE_LOG")" -ge "$FAKE_SWITCH" ]; then
  file="$FAKE_FIXTURES/$name.second.json"
fi
if [ -f "$file" ]; then
  cat "$file"
elif [ "$method" = GET ]; then
  echo '{"message":"Not Found"}'
  exit 1
else
  echo '{}'
fi
