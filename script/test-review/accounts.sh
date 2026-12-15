source "$areas_dir/forge.sh"
source "$areas_dir/submit.sh"
source "$areas_dir/settings.sh"
source "$areas_dir/agent.sh"

use_support() {
  support="$tmp/accounts-$1"
  log="$support/glance.log"
  rm -rf "${support:?}"
  mkdir -p "$support"
}

fresh_repo() {
  rm -rf "${1:?}"
  make_forge_repo "$1" "$2"
}

account_config() {
  local dir="$1" access="$2"
  shift 2
  mkdir -p "$dir"
  printf 'github.com:\n    user: x\n' > "$dir/hosts.yml"
  printf '%s\n' "$@" > "$dir/logins"
  printf '%s\n' $access > "$dir/access"
}

account_default() {
  account_config "$1/config-default" nobody dave
}

account_folder() {
  local repo="$1" fakes="$2" folder="$3" expect="$4" ok
  run "$repo" --tab history --tools-path "$fakes" --tools-only --open-settings --settings-set "accounts=$folder" --settings-dump --settings-ax "$tmp/ax-accounts-settings.txt"
  ok=0
  expect_log "settings-accounts folders=1 $expect" 30 && expect_log "settings-ax=" 10 && ok=1
  stop
  [ "$ok" = 1 ]
}

account_calls_ok() {
  [ "$(calls "$1" "$2")" = true ]
}

area_accounts() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local fakes="$tmp/accounts-fakes" repo="$tmp/accounts-repo" ax="$tmp/ax-accounts.txt" ok folder="$tmp/accounts-folder"
  local keep_support="$support" keep_log="$log"

  use_support alias
  fresh_repo "$repo" "git@forge-alias:octo/demo.git"
  make_fakes "$fakes"
  echo "forge-alias github.com" > "$fakes/ssh-hosts"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=github host=github.com review=#7 target=main threads=2" 30 && ok=1
  check "ssh alias: the remote host is resolved through ssh -G and the PR is found" "$ok"
  ok=0
  grep -q "^-G forge-alias$" "$fakes/ssh.log" && expect_log "forge-host resolved=github.com changed=true" 5 && ok=1
  check "ssh alias: ssh -G was asked about the alias" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api" or .argv[0:2] == ["auth", "status"])] | length > 0 and all(.argv | index("--hostname") != null and .[(index("--hostname") + 1)] == "github.com")' && only_fakes_ran "$fakes" && ok=1
  check "ssh alias: gh is called with the resolved host and only the fakes ran" "$ok"
  stop

  use_support insteadof
  fresh_repo "$repo" "ia:octo/demo"
  git -C "$repo" config 'url.git@forge-alias:.insteadOf' 'ia:'
  make_fakes "$fakes"
  echo "forge-alias github.com" > "$fakes/ssh-hosts"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=github host=github.com review=#7" 30 && grep -q "^-G forge-alias$" "$fakes/ssh.log" && ok=1
  check "insteadOf: the rewritten remote is parsed and its alias resolved" "$ok"
  stop

  use_support unknown
  fresh_repo "$repo" "git@forge-alias:octo/demo.git"
  make_fakes "$fakes" logged-out
  echo "forge-alias forge.example.net" > "$fakes/ssh-hosts"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=No gh or glab account with access to octo/demo on forge\\.example\\.net \\(remote host alias forge-alias\\)\\. Add a config folder in Settings .* Accounts, or run gh auth login --hostname forge\\.example\\.net\\." 30 && ok=1
  check "nothing works: the error names the repo, the host, the alias and what to do" "$ok"
  stop

  use_support empty
  make_fakes "$fakes" empty
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=gh and glab are not installed" 30 && ok=1
  check "tools only: with no ssh, gh or glab in the tools dir nothing is started and the alias stays" "$ok"
  ok=1
  grep -qE "tool-run|forge-host" "$log" && ok=0
  check "tools only: no process was started for the alias remote" "$ok"
  stop

  use_support two
  fresh_repo "$repo" "git@github.com:octo/demo.git"
  make_fakes "$fakes"
  account_default "$fakes"
  account_config "$folder/projects/a" nobody alice
  account_config "$folder/projects/b" bob bob
  account_config "$folder/projects/deep/c/d/e" bob bob
  ok=0
  account_folder "$repo" "$fakes" "$folder" "profiles=2 entries=2" && ok=1
  check "settings: two config folders are found, the one below depth 2 is not" "$ok"
  ok=0
  expect_ax "$tmp/ax-accounts-settings.txt" "id=settings.accounts( |$)" \
    && expect_ax "$tmp/ax-accounts-settings.txt" "id=settings.accounts.profile value=gh .* github.com .* alice .* a hidden=false" \
    && expect_ax "$tmp/ax-accounts-settings.txt" "id=settings.accounts.profile value=gh .* github.com .* bob .* b hidden=false" \
    && expect_ax "$tmp/ax-accounts-settings.txt" "id=settings.accounts.add( |$)" && ok=1
  check "settings: the Accounts list shows each profile with its host and login" "$ok"
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=github host=github.com review=#7" 30 && ok=1
  check "two configs: the PR is found with the second profile" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api" and (.argv | last) == "repos/octo/demo") | .cfg] == ["default", "a", "b"]' && ok=1
  check "two configs: the default and the first profile are probed and answer 404, the second answers" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api" and (.argv | last) != "repos/octo/demo")] | length > 0 and all(.cfg == "b" and .as == "bob")' && ok=1
  check "two configs: every later call uses the chosen config" "$ok"
  ok=0
  expect_log "forge-account tool=gh profile=2 host=github.com candidates=3 via=probe" 5 && ok=1
  check "two configs: the log names the profile index and host only" "$ok"
  ok=1
  grep -qE "alice|bob|dave|$folder" "$log" && ok=0
  check "two configs: no login and no folder path in the log" "$ok"
  stop
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=github host=github.com review=#7" 30 && expect_log "forge-account tool=gh profile=2 host=github.com candidates=3 via=remembered" 5 && ok=1
  check "two configs: the second launch uses the remembered profile" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api")] | length > 0 and all(.cfg == "b") and ([.[] | select(.argv | last == "repos/octo/demo")] | length) == 0' && ok=1
  check "two configs: the second launch calls only the remembered profile and probes nothing" "$ok"
  stop

  use_support multi
  rm -rf "${folder:?}"
  make_fakes "$fakes"
  account_default "$fakes"
  account_config "$folder/shared" bob alice bob
  ok=0
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=2" && ok=1
  check "settings: a config with two accounts lists both" "$ok"
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=github host=github.com review=#7" 30 && ok=1
  check "multi-account config: the PR is found with the second account" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0:2] == ["auth", "token"]) | .argv[-1]] | length > 0 and all(. == "bob" or . == "alice")' \
    && account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api" and (.argv | last) != "repos/octo/demo")] | length > 0 and all(.cfg == "shared" and .as == "bob")' \
    && account_calls_ok "$fakes" '[.[] | select(.argv[0:2] == ["auth", "token"] and .argv[-1] == "bob")] | length > 0' && ok=1
  check "multi-account config: the token of the chosen --user is used for every call" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0:2] == ["auth", "token"] and .argv[-1] == "bob")] | length == 1' && ok=1
  check "multi-account config: the token of an account is asked from gh once and then kept in memory" "$ok"
  ok=1
  grep -q "tok-" "$log" && ok=0
  check "multi-account config: no token is logged" "$ok"
  stop

  use_support none
  rm -rf "${folder:?}"
  make_fakes "$fakes"
  account_default "$fakes"
  account_config "$folder/a" nobody alice
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=1" || true
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=No gh account with access to octo/demo on github\\.com\\. Add the folder with your gh or glab configs in Settings .* Accounts\\." 30 && ok=1
  check "no account has access: the panel error tells what to do" "$ok"
  stop

  use_support sshhost
  rm -rf "${folder:?}"
  fresh_repo "$repo" "git@ssh-forge.example.org:group/sub/demo.git"
  make_fakes "$fakes"
  mkdir -p "$fakes/config-default" "$folder/g1"
  echo nothing.example > "$fakes/config-default/hosts-allowed"
  printf 'hosts:\n    old.example.org:\n        api_host: api-old.example.org\n        user:\n    web.example.org:\n        user:\n' > "$folder/g1/config.yml"
  echo web.example.org > "$folder/g1/hosts-allowed"
  mkdir -p "$folder/g2"
  printf 'hosts:\n    other.example.net:\n        user:\n    third.example.com:\n        api_host: api.third.example.com\n        user:\n' > "$folder/g2/config.yml"
  printf '%s\n' other.example.net third.example.com api.third.example.com > "$folder/g2/hosts-allowed"
  ok=0
  account_folder "$repo" "$fakes" "$folder" "profiles=2 entries=6" && ok=1
  check "settings: a glab config with several hosts and no login shows the host and the folder" "$ok"
  ok=0
  expect_ax "$tmp/ax-accounts-settings.txt" "id=settings.accounts.profile value=glab .* web.example.org .* g1 hidden=false" && ok=1
  check "settings: the empty user is replaced by the host and folder name" "$ok"
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=gitlab host=web.example.org review=!3 target=main threads=3" 30 && ok=1
  check "ssh-only host: the project is found on a host listed in a glab config" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api" and (.argv | last) == "projects/group%2Fsub%2Fdemo") | .argv[2]] == ["old.example.org", "api-old.example.org", "web.example.org"]' && ok=1
  check "ssh-only host: every host of the config is probed in order, api_host included" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv | map(tostring) | join(" ") | test("example\\.net|third\\.example\\.com"))] | length == 0' && ok=1
  check "ssh-only host: configs of unrelated domains get no request at all for this repository" "$ok"
  ok=0
  expect_log "forge-account tool=glab profile=2 host=web.example.org candidates=3 via=probe" 5 && ok=1
  check "ssh-only host: the log names the profile and the API host" "$ok"
  stop
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge-account tool=glab profile=2 host=web.example.org candidates=3 via=remembered" 30 && ok=1
  check "ssh-only host: the second launch uses the remembered host" "$ok"
  ok=0
  expect_log "forge kind=gitlab host=web.example.org review=!3" 30 && account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api")] | length > 0 and all(.argv[2] == "web.example.org")' && ok=1
  check "ssh-only host: and calls only that host" "$ok"
  stop

  use_support unreach
  rm -rf "${folder:?}"
  fresh_repo "$repo" "git@github.com:octo/demo.git"
  make_fakes "$fakes"
  account_default "$fakes"
  account_config "$folder/a" alice alice
  touch "$folder/a/unreachable"
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=1" || true
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=github\\.com did not answer" 30 && ok=1
  check "unreachable host: the error says the host did not answer, not that there is no login" "$ok"
  stop
  rm -f "$folder/a/unreachable"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=github host=github.com review=#7" 30 && expect_log "forge-account tool=gh profile=1 host=github.com candidates=2 via=probe" 5 && ok=1
  check "unreachable host: nothing was remembered against the account, the next launch probes again" "$ok"
  stop

  accounts_web "$fakes" "$folder" "$repo"
  accounts_cloudflare "$fakes" "$folder" "$repo"
  accounts_ssh_token "$fakes" "$folder"
  accounts_hardening "$fakes" "$folder" "$repo"

  accounts_ui "$fakes" "$folder"
  accounts_live "$fakes" "$folder"
  accounts_label "$fakes" "$folder"
  accounts_tools "$fakes"
  accounts_hang "$fakes"

  support="$keep_support"
  log="$keep_log"
}

accounts_ui() {
  local fakes="$1" folder="$2" repo="$tmp/accounts-ui-repo" ax="$tmp/ax-accounts-ui.txt" ok
  use_support ui
  rm -rf "${folder:?}"
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@github.com:octo/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_default "$fakes"
  account_config "$folder/a" alice alice
  echo mallory > "$folder/a/status-logins"
  account_config "$folder/b" "alice bob" bob
  account_folder "$repo" "$fakes" "$folder" "profiles=2 entries=2" || true
  : > "$fakes/calls.jsonl"
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --review-account bob --wait-ms 500 --capture --dump-ax "$ax"
  ok=0
  expect_log "forge-account tool=gh profile=1 host=github.com candidates=3 via=probe" 40 && expect_log "forge-account tool=gh profile=2 host=github.com candidates=3 via=remembered" 20 && ok=1
  check "account popup: the first lookup probes to alice, choosing bob looks the PR up again" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.account .*value=bob \\(gh\\)" && ok=1
  check "account popup: review.account shows the chosen account" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api" and (.argv | last | startswith("repos/octo/demo/pulls?head=")))] | map(.as) | .[0] == "alice" and .[-1] == "bob" and ([.[] | select(. == "alice")] | length) == 1' && ok=1
  check "account popup: the PR lookup ran as alice, then as bob" "$ok"
  stop

  : > "$fakes/calls.jsonl"
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "id=review.account .*value=bob \\(gh\\)" && ok=1
  check "account popup: the override is remembered after a restart" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api")] | length > 0 and all(.as == "bob") and ([.[] | select(.argv | last == "repos/octo/demo")] | length) == 0' && ok=1
  check "account popup: and nothing is probed on that restart" "$ok"
  stop

  printf '%s\n' carol > "$folder/b/access"
  : > "$fakes/calls.jsonl"
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --capture --dump-ax "$ax"
  ok=0
  expect_log "forge-account tool=gh profile=2 host=github.com candidates=3 via=remembered" 40 && expect_log "forge-account tool=gh profile=1 host=github.com candidates=3 via=probe" 20 && ok=1
  check "account popup: a remembered account that gets 404 is dropped and the others are probed again" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.account .*value=alice \\(gh\\)" && ok=1
  check "account popup: the popup shows the login the profile really answers as, not the one auth status printed" "$ok"
  ok=1
  expect_ax "$ax" "id=review.account .*value=mallory" && ok=0
  check "account popup: the wrong login from auth status is not shown" "$ok"
  stop

  use_support single
  rm -rf "${folder:?}"
  make_submit_fakes "$fakes" "$repo"
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 1000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && ! expect_ax "$ax" "id=review.account" && ok=1
  check "account popup: with one account there is no popup" "$ok"
  stop
}

accounts_live() {
  local fakes="$1" folder="$2" repo="$tmp/accounts-live-repo" ax="$tmp/ax-accounts-live.txt" ok
  local message="No gh account with access to octo/demo on github\\.com\\. Add the folder with your gh or glab configs in Settings .* Accounts\\."
  use_support live
  rm -rf "${folder:?}"
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@github.com:octo/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_config "$fakes/config-default" carol nobody
  account_config "$folder/a" alice alice
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 3000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "id=review.status .*value=$message" && expect_ax "$ax" "id=review.openAccounts( |$)" && ok=1
  check "no access: a repo the only account cannot see shows the message and the Open Settings button" "$ok"
  ok=1
  expect_ax "$ax" "HTTP 404|Not Found" && ok=0
  check "no access: the raw CLI 404 text is not shown" "$ok"
  stop

  use_support live-add
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 1500 --review-add-account-folder "$folder" --wait-ms 500 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-no-access tool=gh host=github.com" 40 && expect_log "review-accounts-changed" 20 && expect_log "review-found kind=github number=7" 40 && ok=1
  check "add folder: without a relaunch the account lookup runs again and finds the PR" "$ok"
  ok=0
  expect_log "dump-ax=" 30 && expect_ax "$ax" "id=review.title .*value=#7 " && ! expect_ax "$ax" "id=review.openAccounts( |$)" && ok=1
  check "add folder: the panel shows the PR and no Open Settings button" "$ok"
  stop

  use_support live-remove
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 1500 --review-add-account-folder "$folder" --review-remove-account-folder "$folder" --wait-ms 500 --capture --dump-ax "$ax"
  ok=0
  expect_log "review-found kind=github number=7" 40 && expect_log "dump-ax=" 40 && expect_ax "$ax" "id=review.status .*value=$message" && expect_ax "$ax" "id=review.openAccounts( |$)" && ok=1
  check "remove folder: the panel goes back to the message and the button" "$ok"
  stop
}

accounts_label() {
  local fakes="$1" folder="$2" repo="$tmp/accounts-label-repo" ax="$tmp/ax-accounts-label.txt" ok
  use_support label
  rm -rf "${folder:?}" "${repo:?}"
  make_submit_repo "$repo" "git@github.com:octo/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_config "$fakes/config-default" nobody bob
  account_config "$folder/a" nobody alice
  account_config "$folder/b" bob bob
  account_config "$folder/other/b" nobody bob
  account_folder "$repo" "$fakes" "$folder" "profiles=3 entries=3" || true
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 500 --capture --dump-ax "$ax"
  ok=0
  expect_log "forge-account tool=gh profile=2 host=github.com candidates=4 via=probe" 40 && ok=1
  check "account label: the profile that has access is probed out of four candidates" "$ok"
  stop
  : > "$fakes/calls.jsonl"
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --capture --dump-ax "$ax"
  ok=0
  expect_log "forge-account tool=gh profile=2 host=github.com candidates=4 via=remembered" 40 && expect_log "dump-ax=" 30 && ok=1
  check "account label: the remembered profile is used again" "$ok"
  ok=0
  expect_ax "$ax" "id=review.account .*value=bob \\(gh\\) · accounts-folder/b( |$)" && ok=1
  check "account label: the popup shows the login of the profile in use with its own folder, not the default config or the other copy" "$ok"
  ok=1
  expect_ax "$ax" "id=review.account .*value=[^ ]* \\(gh\\) · (default config|other/b)( |$)" && ok=0
  check "account label: the label never names the default config or the other folder" "$ok"
  stop
}

account_glab_config() {
  local dir="$1" host="$2"
  mkdir -p "$dir"
  printf 'hosts:\n    %s:\n        user:\n' "$host" > "$dir/config.yml"
  echo "$host" > "$dir/hosts-allowed"
}

account_no_default() {
  mkdir -p "$1/config-default"
  echo nothing.example > "$1/config-default/hosts-allowed"
}

accounts_web() {
  local fakes="$1" folder="$2" repo="$3" ok
  use_support web
  rm -rf "${folder:?}"
  fresh_repo "$repo" "git@ssh-forge.example.test:group/sub/demo.git"
  make_fakes "$fakes"
  account_no_default "$fakes"
  account_glab_config "$folder/g1" forge.example.test
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=1" || true
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=gitlab host=forge.example.test review=!3 target=main threads=3" 30 \
    && expect_log "forge-account tool=glab profile=0 host=forge.example.test candidates=1 via=probe" 5 && ok=1
  check "web host: ssh-<web host> is matched to a config that has the web host" "$ok"
  stop

  use_support webnone
  make_fakes "$fakes"
  account_no_default "$fakes"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=No gh or glab account with access to group/sub/demo on ssh-forge\\.example\\.test\\. Add a config folder in Settings .* Accounts, or run gh auth login --hostname forge\\.example\\.test\\." 30 && ok=1
  check "web host: the hint names the derived web host" "$ok"
  stop
}

accounts_cloudflare() {
  local fakes="$1" folder="$2" repo="$3" ok ax="$tmp/ax-accounts-cf.txt" header='cf-access-token: aaa.bbb.ccc'
  use_support cfprobe
  rm -rf "${folder:?}"
  fresh_repo "$repo" "git@forge-cf.example.test:group/sub/demo.git"
  make_fakes "$fakes"
  account_no_default "$fakes"
  account_glab_config "$folder/g1" forge-cf.example.test
  echo forge-cf.example.test > "$fakes/ssh-cloudflare"
  touch "$fakes/require-cf"
  echo aaa.bbb.ccc > "$fakes/cf-token"
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=1" || true
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=gitlab host=forge-cf.example.test review=!3 target=main threads=3" 30 && ok=1
  check "cloudflare: an ssh ProxyCommand with cloudflared access is detected and the calls succeed" "$ok"
  ok=0
  account_calls_ok "$fakes" "[.[] | select(.argv[0] == \"api\")] | length > 0 and all(.argv | index(\"$header\") != null)" && ok=1
  check "cloudflare: every api call carries the cf-access-token header" "$ok"
  ok=0
  grep -q "access token -app=https://forge-cf.example.test" "$fakes/cloudflared.log" && ok=1
  check "cloudflare: the token is asked from cloudflared for the API host" "$ok"
  ok=1
  grep -q "aaa.bbb.ccc" "$log" && ok=0
  check "cloudflare: the token is never logged" "$ok"
  stop

  use_support cftext
  rm -f "$fakes/ssh-cloudflare" "$fakes/cloudflared.log"
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=1" || true
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=gitlab host=forge-cf.example.test review=!3 target=main threads=3" 30 && ok=1
  check "cloudflare: an Access redirect in the api error switches the header on" "$ok"
  ok=0
  account_calls_ok "$fakes" "[.[] | select(.argv[0] == \"api\")] | (.[0].argv | index(\"$header\")) == null and (.[1].argv | index(\"$header\")) != null" && ok=1
  check "cloudflare: the first call had no header, the retry has it" "$ok"
  stop

  use_support cfui
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@forge-cf.example.test:group/sub/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  echo forge-cf.example.test > "$fakes/ssh-cloudflare"
  touch "$fakes/require-cf"
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=1" || true
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "forge-cf.example.test is behind Cloudflare Access" && expect_ax "$ax" "id=review.cloudflareSignIn" && ok=1
  check "cloudflare: without a token the panel says the host is behind Access and offers Sign in" "$ok"
  stop
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.cloudflareSignIn --wait-ms 4000 --capture
  ok=0
  expect_log "review-found kind=gitlab number=3" 40 && ok=1
  check "cloudflare: Sign in runs cloudflared access login and the lookup is retried" "$ok"
  ok=0
  grep -q "access login https://forge-cf.example.test" "$fakes/cloudflared.log" && ok=1
  check "cloudflare: the login was for the API host" "$ok"
  ok=1
  grep -q "aaa.bbb.ccc" "$log" && ok=0
  check "cloudflare: no token in the log after sign-in" "$ok"
  stop
}

accounts_ssh_token() {
  local fakes="$1" folder="$2" repo="$tmp/accounts-pat-repo" ax="$tmp/ax-accounts-pat.txt" ok hash header='cf-access-token: aaa.bbb.ccc'
  use_support pat
  rm -rf "${folder:?}" "${repo:?}"
  make_submit_repo "$repo" "git@ssh-forge.example.test:group/sub/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  echo ssh-forge.example.test > "$fakes/ssh-cloudflare"
  touch "$fakes/require-cf" "$fakes/require-pat"
  echo aaa.bbb.ccc > "$fakes/cf-token"
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "id=review.sshToken" && expect_ax "$ax" "No gh or glab account with access" && ok=1
  check "ssh token: with no account the panel offers a temporary token and does not mint one yet" "$ok"
  ok=1
  grep -q personal_access_token "$fakes/ssh.log" && ok=0
  check "ssh token: nothing was minted before the click" "$ok"
  stop
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.sshToken --wait-ms 5000 --capture
  ok=0
  expect_log "review-found kind=gitlab number=3" 40 && ok=1
  check "ssh token: the click mints a token and the MR is found on the web host" "$ok"
  ok=0
  grep -q "personal_access_token glance-review api 1" "$fakes/ssh.log" && ok=1
  check "ssh token: the token was asked over ssh with the fixed name, scope and days" "$ok"
  ok=0
  grep -q "^forge.example.test header$" "$fakes/curl.log" && ok=1
  check "ssh token: the derived web host was confirmed as GitLab (with the Access header) before the token was sent" "$ok"
  ok=0
  [ -s "$fakes/curl-argv.log" ] && [ "$(grep -vc '^-q ' "$fakes/curl-argv.log")" = 0 ] && ok=1
  check "ssh token: curl gets -q as its first argument so ~/.curlrc is not read" "$ok"
  ok=0
  expect_log "ssh-token minted host=forge.example.test expires=2099-01-01$" 5 && ok=1
  check "ssh token: one log line says a token was minted, with the API host and the expiry only" "$ok"
  ok=0
  account_calls_ok "$fakes" "[.[] | select(.tool == \"glab\" and .argv[0] == \"api\")] | length > 0 and all(.argv[2] == \"forge.example.test\" and (.argv | index(\"$header\")) != null)" && ok=1
  check "ssh token: glab calls go to the web host with the Cloudflare header" "$ok"
  stop
  : > "$fakes/ssh.log"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 5000 --capture
  ok=0
  expect_log "review-found kind=gitlab number=3" 40 && grep -q personal_access_token "$fakes/ssh.log" && ok=1
  check "ssh token: after a restart the opt-in is remembered and a new token is minted without a click" "$ok"
  stop
  hash="$(printf '%s' "$support" | shasum -a 256 | cut -c1-16)"
  ok=1
  grep -rq "glpat-fake0123abc" "$support" && ok=0
  defaults read "org.golishnikov.glance.test.$hash" 2> /dev/null | grep -q "glpat-" && ok=0
  grep -rq "aaa.bbb.ccc" "$support" && ok=0
  check "ssh token: the token is in neither the log, the support dir nor the defaults" "$ok"

  use_support patconf
  rm -rf "${folder:?}"
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  echo ssh-forge.example.test > "$fakes/ssh-cloudflare"
  touch "$fakes/require-cf" "$fakes/require-pat"
  echo aaa.bbb.ccc > "$fakes/cf-token"
  account_glab_config "$folder/g1" other.example.net
  account_config "$folder/gh1" nobody alice
  echo github.com > "$folder/gh1/hosts-allowed"
  account_folder "$repo" "$fakes" "$folder" "profiles=2 entries=2" || true
  : > "$fakes/calls.jsonl"
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && expect_ax "$ax" "id=review.sshToken" && expect_ax "$ax" "No gh or glab account with access" && ok=1
  check "ssh token: configs for other hosts exist, the offer is still shown for the web host" "$ok"
  ok=1
  expect_ax "$ax" "(github.com|other.example.net) is behind Cloudflare Access|id=review.cloudflareSignIn" && ok=0
  check "ssh token: other hosts in the configs never produce a Cloudflare sign-in for the wrong host" "$ok"
  ok=1
  grep -q "personal_access_token" "$fakes/ssh.log" && ok=0
  check "ssh token: nothing was minted before the click with configs present" "$ok"
  ok=1
  grep -q "other.example.net" "$fakes/calls.jsonl" && ok=0
  check "ssh token: a config host of another domain got no request" "$ok"
  stop
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.sshToken --wait-ms 5000 --capture
  ok=0
  expect_log "review-found kind=gitlab number=3" 40 && grep -q "personal_access_token glance-review api 1" "$fakes/ssh.log" && ok=1
  check "ssh token: with configs present the click mints a token and the MR is found" "$ok"
  stop
  hash="$(printf '%s' "$support" | shasum -a 256 | cut -c1-16)"
  ok=1
  grep -rq "glpat-fake0123abc" "$support" && ok=0
  defaults read "org.golishnikov.glance.test.$hash" 2> /dev/null | grep -q "glpat-" && ok=0
  check "ssh token: with configs present the token is in neither the support dir nor the defaults" "$ok"

  use_support patsignin
  rm -rf "${folder:?}"
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  echo ssh-forge.example.test > "$fakes/ssh-cloudflare"
  touch "$fakes/require-cf" "$fakes/require-pat"
  rm -f "$fakes/cf-token" "$fakes/cloudflared.log" "$fakes/ssh.log"
  touch "$fakes/require-cf-ssh"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.sshToken --wait-ms 4000 --review-press review.cloudflareSignIn --wait-ms 5000 --capture
  ok=0
  expect_log "review-found kind=gitlab number=3" 40 && ok=1
  check "ssh token: a Cloudflare sign-in demand from ssh shows Sign in, which retries and finds the MR" "$ok"
  ok=0
  grep -q "access login https://forge.example.test" "$fakes/cloudflared.log" && ok=1
  check "ssh token: the sign-in was for the API host" "$ok"
  ok=1
  grep -rq "glpat-fake0123abc" "$support" && ok=0
  check "ssh token: still no token on disk after the sign-in flow" "$ok"
  stop
}

accounts_tools() {
  local fakes="$1" broken="$tmp/tools-broken" good="$tmp/tools-good" repo="$tmp/accounts-tools-repo" ax="$tmp/ax-accounts-tools.txt" ok
  use_support tools
  rm -rf "${repo:?}" "${broken:?}" "${good:?}"
  make_submit_repo "$repo" ""
  mkdir -p "$broken"
  printf '#!/usr/bin/env bash\necho "Error: claude native binary not installed" >&2\nexit 1\n' > "$broken/claude"
  chmod +x "$broken/claude"
  make_settings_fakes "$good"
  run "$repo" --tools-path "$broken:$good" --tools-only --open-settings --settings-dump --settings-ax "$ax"
  ok=0
  expect_log "settings-ready" 30 && expect_log "tool-resolve tool=claude path=$good/claude candidates=2" 10 && ok=1
  check "tool resolution: a claude that cannot run --help is skipped for the next one that can" "$ok"
  ok=0
  expect_log "settings-ax=" 10 && expect_ax "$ax" "id=settings.review.agent .*Claude:1" && ok=1
  check "tool resolution: the agent list then offers Claude" "$ok"
  stop
  run "$repo" --tools-path "$broken" --tools-only --open-settings --settings-dump --settings-ax "$ax"
  ok=0
  expect_log "settings-ax=" 30 && expect_ax "$ax" "id=settings.review.agent .*Claude — claude has no --json-schema: update the CLI:0" && ok=1
  check "tool resolution: with only the broken claude the reason is shown" "$ok"
  stop

  make_agent_fakes "$tmp/accounts-old-fakes" old
  rm -f "$ax"
  run "$repo" --review-branch feature --tools-path "$tmp/accounts-old-fakes" --wait-ms 2000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && ok=1
  check "pickers: the panel renders with an unavailable agent" "$ok"
  local width
  width="$(sed -nE 's/.*id=review\.levelPicker .*frame=-?[0-9]+,-?[0-9]+ ([0-9]+)x.*/\1/p' "$ax" | head -1)"
  ok=0
  [ -n "$width" ] && [ "$width" -ge 50 ] && ok=1
  check "pickers: the level picker keeps its natural width next to a long agent title" "$ok"
  width="$(sed -nE 's/.*id=review\.agentPicker .*frame=-?[0-9]+,-?[0-9]+ ([0-9]+)x.*/\1/p' "$ax" | head -1)"
  ok=0
  [ -n "$width" ] && [ "$width" -le 200 ] && ok=1
  check "pickers: the agent picker is capped" "$ok"
  stop
}

accounts_hang() {
  local fakes="$1" repo="$tmp/accounts-hang-repo" ax="$tmp/ax-accounts-hang.txt" ok started
  use_support hang
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@github.com:octo/demo.git"
  make_submit_fakes "$fakes" "$repo"
  touch "$fakes/hang"
  rm -f "$ax"
  started=$SECONDS
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 3000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ $((SECONDS - started)) -lt 25 ] && ok=1
  check "hang: the UI dump is written while a forge call never answers" "$ok"
  stop

  use_support hangempty
  rm -rf "${repo:?}"
  make_forge_repo "$repo" "git@gitlab.com:group/sub/demo.git"
  make_submit_fakes "$fakes"
  touch "$fakes/hang"
  rm -f "$ax"
  started=$SECONDS
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 2000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ $((SECONDS - started)) -lt 25 ] && ok=1
  check "hang: a review with no changed files still lets the launch steps and the dump run while the forge never answers" "$ok"
  stop

  use_support endless
  make_submit_fakes "$fakes"
  touch "$fakes/endless"
  rm -f "$ax"
  started=$SECONDS
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 2000 --capture --dump-ax "$ax"
  ok=0
  expect_log "dump-ax=" 40 && [ $((SECONDS - started)) -lt 25 ] && ok=1
  check "paging: the dump is written while the forge pages endlessly" "$ok"
  ok=0
  expect_log "review-threads" 60 && account_calls_ok "$fakes" '[.[] | select(.argv | last | test("discussions[?]"))] | length > 1 and length <= 50' && ok=1
  check "paging: discussion paging stops at the page cap" "$ok"
  stop
}

accounts_hardening() {
  local fakes="$1" folder="$2" repo="$3" ok ax="$tmp/ax-accounts-hard.txt"

  use_support signswitch
  rm -rf "${folder:?}" "${repo:?}"
  make_submit_repo "$repo" "git@forge-cf.example.test:group/sub/demo.git"
  git -C "$repo" branch other feature
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  account_glab_config "$folder/g1" forge-cf.example.test
  echo forge-cf.example.test > "$fakes/ssh-cloudflare"
  touch "$fakes/require-cf" "$fakes/login-slow"
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=1" || true
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.cloudflareSignIn --review-set-branch other --wait-ms 7000 --capture
  ok=0
  expect_log "review-found kind=gitlab number=3" 40 && ok=1
  check "sign-in: a branch switch during the browser sign-in ends with the new branch's MR" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0] == "api" and (.argv | last | contains("merge_requests?source_branch=")))] | length > 0 and all(.argv | last | contains("source_branch=other"))' && ok=1
  check "sign-in: after the sign-in only the new branch was looked up, never the old one" "$ok"
  stop

  use_support notgitlab
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@ssh-forge.example.test:group/sub/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  echo ssh-forge.example.test > "$fakes/ssh-cloudflare"
  touch "$fakes/require-cf" "$fakes/require-pat"
  echo aaa.bbb.ccc > "$fakes/cf-token"
  echo forge.example.test > "$fakes/not-gitlab"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.sshToken --wait-ms 4000 --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  grep -q "^forge.example.test header$" "$fakes/curl.log" && ok=1
  check "derived host: the web host was asked for its API version first" "$ok"
  ok=1
  grep -q personal_access_token "$fakes/ssh.log" && ok=0
  check "derived host: a host that does not answer like GitLab got no token minted or sent" "$ok"
  ok=1
  account_calls_ok "$fakes" '[.[] | select(.tool == "glab" and .argv[0] == "api")] | length == 0' || ok=0
  check "derived host: glab was never called against it" "$ok"
  stop

  use_support remint
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@ssh-forge.example.test:group/sub/demo.git"
  git -C "$repo" branch other feature
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  echo ssh-forge.example.test > "$fakes/ssh-cloudflare"
  touch "$fakes/require-cf" "$fakes/require-pat" "$fakes/always-401"
  echo aaa.bbb.ccc > "$fakes/cf-token"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.sshToken --wait-ms 4000 --review-set-branch other --wait-ms 4000 --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  [ "$(grep -c personal_access_token "$fakes/ssh.log")" = 1 ] && ok=1
  check "re-mint: a forge that always answers 401 got one token over two lookups, not one per 401" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.tool == "glab" and .argv[0] == "api")] | length >= 3' && ok=1
  check "re-mint: the 401s were really answered on both lookups" "$ok"
  stop

  use_support compound
  rm -rf "${folder:?}" "${repo:?}"
  fresh_repo "$repo" "git@git.example.co.uk:group/sub/demo.git"
  make_fakes "$fakes"
  account_no_default "$fakes"
  account_glab_config "$folder/g1" forge.example.co.uk
  account_glab_config "$folder/g2" other.co.uk
  account_folder "$repo" "$fakes" "$folder" "profiles=2 entries=2" || true
  : > "$fakes/calls.jsonl"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge kind=gitlab host=forge.example.co.uk review=!3 target=main threads=3" 30 && ok=1
  check "two-level suffix: a config host under the same registered domain is used" "$ok"
  ok=1
  grep -q "other.co.uk" "$fakes/calls.jsonl" && ok=0
  check "two-level suffix: another site under the same public suffix got no request" "$ok"
  stop

  use_support badhost
  rm -rf "${repo:?}"
  fresh_repo "$repo" "git@-oProxyCommand=x:group/sub/demo.git"
  make_fakes "$fakes"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --tab history --forge-probe
  ok=0
  expect_log "forge=unavailable reason=the remote host name .* is not a valid host name" 30 && ok=1
  check "host name: a remote host that looks like an ssh option is rejected with a clear reason" "$ok"
  ok=1
  [ -s "$fakes/ssh.log" ] || [ -n "$(jq -s 'length' "$fakes/calls.jsonl" | grep -v '^0$')" ] && ok=0
  check "host name: ssh, gh and glab were not started for it" "$ok"
  stop

  use_support directcf
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@ssh-forge.example.test:group/sub/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  touch "$fakes/require-cf" "$fakes/require-pat"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.sshToken --wait-ms 4000 --review-press review.cloudflareSignIn --wait-ms 5000 --capture
  ok=0
  expect_log "forge-probe tool=glab host=forge.example.test result=signIn" 60 && ok=1
  check "direct ssh: a web host that redirects to a Cloudflare Access login asks for sign-in" "$ok"
  ok=0
  expect_log "review-found kind=gitlab number=3" 40 && ok=1
  check "direct ssh: after Sign in the host is checked again with the Access token and the MR is found" "$ok"
  ok=0
  grep -q "access login https://forge.example.test" "$fakes/cloudflared.log" && grep -q "^forge.example.test header$" "$fakes/curl.log" && ok=1
  check "direct ssh: the sign-in was for the web host and the second check carried the header" "$ok"
  ok=1
  [ "$(grep -c personal_access_token "$fakes/ssh.log")" = 1 ] && [ "$(grep -c '^forge.example.test $' "$fakes/curl.log")" = 1 ] || ok=0
  check "direct ssh: the first check had no header and the token was minted only after the second" "$ok"
  stop

  use_support curldown
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@ssh-forge.example.test:group/sub/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  touch "$fakes/curl-down" "$fakes/require-pat"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-press review.sshToken --wait-ms 4000 --capture --dump-ax "$ax"
  ok=0
  expect_log "forge-probe tool=glab host=forge.example.test result=failed error=forge.example.test did not answer" 60 && ok=1
  check "network error: the error says the host did not answer" "$ok"
  ok=1
  grep -q "does not answer like GitLab" "$log" && ok=0
  check "network error: it is not reported as not being GitLab" "$ok"
  ok=1
  grep -q personal_access_token "$fakes/ssh.log" && ok=0
  check "network error: no token was minted" "$ok"
  stop

  use_support remintok
  rm -rf "${repo:?}"
  make_submit_repo "$repo" "git@ssh-forge.example.test:group/sub/demo.git"
  make_submit_fakes "$fakes" "$repo"
  account_no_default "$fakes"
  touch "$fakes/require-pat" "$fakes/stale-once"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --remint-window-ms 0 --wait-ms 4000 --review-press review.sshToken --wait-ms 5000 --capture
  ok=0
  expect_log "review-found kind=gitlab number=3" 40 && ok=1
  check "re-mint: a stale token past the window gets a 401, one new token, and the lookup succeeds" "$ok"
  ok=0
  [ "$(grep -c personal_access_token "$fakes/ssh.log")" = 2 ] && ok=1
  check "re-mint: exactly two tokens were minted" "$ok"
  stop

  use_support gh401
  rm -rf "${folder:?}" "${repo:?}"
  fresh_repo "$repo" "git@github.com:octo/demo.git"
  git -C "$repo" branch other feature
  make_fakes "$fakes"
  account_default "$fakes"
  account_config "$folder/shared" bob alice bob
  account_folder "$repo" "$fakes" "$folder" "profiles=1 entries=2" || true
  : > "$fakes/calls.jsonl"
  touch "$fakes/gh-401-once"
  run "$repo" --review-branch feature --tools-path "$fakes" --tools-only --wait-ms 4000 --review-set-branch other --wait-ms 5000 --capture
  ok=0
  expect_log "review-found kind=github number=7" 40 && ok=1
  check "gh 401: the next lookup after a 401 succeeds" "$ok"
  ok=0
  account_calls_ok "$fakes" '[.[] | select(.argv[0:2] == ["auth", "token"] and .argv[-1] == "bob")] | length == 2' && ok=1
  check "gh 401: a fresh gh auth token --user was asked after the 401" "$ok"
  stop
}
