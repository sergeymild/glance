make_rich_fakes() {
  local dir="$1" repo="$2"
  make_threads_fakes "$dir" "$repo"
  cp "$areas_dir"/fixtures/richtext/*.json "$dir/fixtures/"
  sed -i '' "s/HEADSHA/$(git -C "$repo" rev-parse feature)/g" "$dir/fixtures/projects_group_sub_demo_merge_requests_3_discussions.json"
}

rich_lines() {
  grep -E 'id=review\.(markup|general\.comment|thread\.remote) ' "$1" || true
}

rich_repeat() {
  yes "$1" 2> /dev/null | head -n "$2" | tr -d '\n' || true
}

rich_raw_free() {
  ! rich_lines "$1" | grep -qE '<table|<tr|<td|<!--|\*\*|## |&lt;|<p'
}

area_threadsrich() {
  command -v jq > /dev/null || { check "jq is installed" 0; return; }
  local gh_repo="$tmp/rich-gh" gl_repo="$tmp/rich-gl" fakes="$tmp/rich-fakes" ok ax lines
  make_submit_repo "$gh_repo" "git@github.com:octo/demo.git"
  make_submit_repo "$gl_repo" "https://gitlab.com/group/sub/demo.git"
  rm -f "$support/ReviewDrafts.json" "$support/ReviewMarks.json" "$support/ReviewHTML.json"

  make_rich_fakes "$fakes" "$gh_repo"
  ax="$tmp/ax-rich-gh.txt"
  run "$gh_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads \
    --capture --dump-ax "$ax" --snapshot "$shots/review-markdown-light.png"
  expect_log "dump-ax=" 40
  ok=0
  rich_raw_free "$ax" && [ -n "$(rich_lines "$ax")" ] && ok=1
  check "github: no raw Markdown or HTML markers reach the thread cards or the discussion list" "$ok"
  ok=0
  expect_ax "$ax" "id=review.markup .*value=Naming" && expect_ax "$ax" "id=review.markup .*value=.*Please rename this:" \
    && expect_ax "$ax" "id=review.markup .*value=.*the guide" && expect_ax "$ax" "id=review.markup .*value=.*foo\(\)" && ok=1
  check "github: the thread card shows the heading, bold text, the link and the code from bodyHTML" "$ok"
  ok=0
  expect_ax "$ax" "id=review.markup .*value=.*\[diagram\]" && ok=1
  check "github: an image is shown as its alt text, not loaded" "$ok"
  ok=0
  expect_ax "$ax" "id=review.markup .*value=Dependency Audit Report.*290 vulnerabilities found.*Package.*Severity.*left-pad.*critical.*lodash.*high" && ok=1
  check "github: the bot comment shows its heading, bold line and every table cell" "$ok"
  ok=0
  expect_ax "$ax" "id=review.markup .*value=Fallback heading.*Bold fallback text with a link.*cellA.*cellB" && ok=1
  check "github: a comment without bodyHTML falls back to local rendering, tables included, comments hidden" "$ok"
  ok=0
  expect_ax "$ax" "id=review.general.comment label=bob: Plain words only\." && ok=1
  check "github: a plain comment keeps its text" "$ok"
  ok=0
  [ "$(grep -c 'id=review.general.comment ' "$ax")" = 3 ] && expect_ax "$ax" "id=review.discussion.title .*value=Discussion \(3\)" && ok=1
  check "github: the panel lists the 3 general comments" "$ok"
  ok=0
  threads_ok "$fakes" '[.[] | select(.argv | index("graphql")) | select(.argv | join(" ") | contains("bodyHTML"))] | length >= 1' \
    && threads_ok "$fakes" '[.[] | select(.argv | index("Accept: application/vnd.github.full+json"))] | length >= 1' && ok=1
  check "github: bodyHTML is requested in the same queries and the REST comments ask for body_html" "$ok"
  ok=0
  only_fakes_ran "$fakes" && ok=1
  check "github: only the fakes were run" "$ok"
  stop

  make_rich_fakes "$fakes" "$gh_repo"
  run "$gh_repo" --appearance dark --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads \
    --capture --snapshot "$shots/review-markdown-dark.png"
  ok=0
  expect_log "snapshot=" 40 && [ -s "$shots/review-markdown-dark.png" ] && [ -s "$shots/review-markdown-light.png" ] && ok=1
  check "light and dark screenshots of rendered comments" "$ok"
  stop

  rm -f "$support/ReviewHTML.json"
  make_rich_fakes "$fakes" "$gl_repo"
  ax="$tmp/ax-rich-gl.txt"
  run "$gl_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  expect_log "dump-ax=" 40
  ok=0
  rich_raw_free "$ax" && expect_ax "$ax" "id=review.markup .*value=Dependency Audit Report.*290 vulnerabilities found.*left-pad.*critical.*lodash.*high" && ok=1
  check "gitlab: the note is rendered from the markdown endpoint, table included" "$ok"
  ok=0
  threads_ok "$fakes" '
    [.[] | select(.argv | index("markdown"))] as $r
    | ($r | length) == 1
    and ($r[0].argv | index("POST")) != null
    and ($r[0].stdin | fromjson | .gfm == true and .project == "group/sub/demo" and (.text | contains("290 vulnerabilities")))' && ok=1
  check "gitlab: only the note with Markdown is sent to POST markdown, with gfm and the project" "$ok"
  stop

  make_rich_fakes "$fakes" "$gl_repo"
  ax="$tmp/ax-rich-gl-cache.txt"
  run "$gl_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  expect_log "dump-ax=" 40
  ok=0
  threads_ok "$fakes" '[.[] | select(.argv | index("markdown"))] | length == 0' \
    && expect_ax "$ax" "id=review.markup .*value=Dependency Audit Report.*left-pad" && ok=1
  check "gitlab: a second launch renders from the cache without calling markdown" "$ok"
  stop

  rm -f "$support/ReviewHTML.json"
  make_rich_fakes "$fakes" "$gl_repo"
  rm -f "$fakes/fixtures/POST_markdown.json"
  ax="$tmp/ax-rich-gl-fail.txt"
  run "$gl_repo" --appearance light --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  expect_log "dump-ax=" 40
  ok=0
  rich_raw_free "$ax" && expect_ax "$ax" "id=review.markup .*value=Dependency Audit Report.*290 vulnerabilities found.*left-pad.*critical" \
    && ! expect_ax "$ax" "id=review.note .*Couldn't load discussions" && ok=1
  check "gitlab: when the markdown call yields nothing the note falls back to local rendering" "$ok"
  stop

  make_rich_fakes "$fakes" "$gh_repo"
  jq '.data.repository.pullRequest.reviewThreads.nodes[0].comments.nodes[0] |= (.body = ([range(30) | "- item \(.)"] | join("\n")) | .bodyHTML = "<ul>" + ([range(30) | "<li>item \(.)</li>"] | join("")) + "</ul>")' \
    "$fakes/fixtures/graphql_reviewThreads.json" > "$fakes/fixtures/t.tmp"
  mv "$fakes/fixtures/t.tmp" "$fakes/fixtures/graphql_reviewThreads.json"
  ax="$tmp/ax-rich-long.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  expect_log "dump-ax=" 40
  ok=0
  expect_ax "$ax" "id=review.thread.more .*Show more" \
    && grep 'id=review.markup ' "$ax" | sed -nE 's/.*frame=[-0-9]+,[-0-9]+ [0-9]+x([0-9]+).*/\1/p' | awk '$1 > 150 && $1 < 230 { found = 1 } END { exit !found }' && ok=1
  check "a long comment is cut to about 12 lines with Show more" "$ok"
  stop

  make_rich_fakes "$fakes" "$gh_repo"
  jq '.data.repository.pullRequest.reviewThreads.nodes[0].comments.nodes[0] |= (.body = ([range(30) | "- item \(.)"] | join("\n")) | .bodyHTML = "<ul>" + ([range(30) | "<li>item \(.)</li>"] | join("")) + "</ul>")' \
    "$fakes/fixtures/graphql_reviewThreads.json" > "$fakes/fixtures/t.tmp"
  mv "$fakes/fixtures/t.tmp" "$fakes/fixtures/graphql_reviewThreads.json"
  ax="$tmp/ax-rich-more.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-press review.thread.more --wait-ms 800 \
    --capture --dump-ax "$ax"
  expect_log "dump-ax=" 40
  ok=0
  expect_ax "$ax" "id=review.thread.more .*Show less" && expect_ax "$ax" "id=review.markup .*item 29" && ok=1
  check "Show more reveals the whole comment and turns into Show less" "$ok"
  stop

  make_rich_fakes "$fakes" "$gh_repo"
  jq --argjson table "$(jq -c '.[0].body_html' "$fakes/fixtures/repos_octo_demo_issues_7_comments.json")" \
    '[range(50) | {id: (700 + .), body: "**audit \(.)**", body_html: $table, created_at: "2026-12-03T10:00:00Z", updated_at: "2026-12-03T10:00:00Z", user: {login: "audit-bot"}}]' \
    -n > "$fakes/fixtures/repos_octo_demo_issues_7_comments.json.new"
  mv "$fakes/fixtures/repos_octo_demo_issues_7_comments.json.new" "$fakes/fixtures/repos_octo_demo_issues_7_comments.json"
  ax="$tmp/ax-rich-many.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  [ "$(grep -c 'id=review.general.comment ' "$ax")" = 50 ] && ok=1
  check "50 rendered comments are all listed" "$ok"
  ok=0
  local open_ms
  open_ms="$(sed -nE 's/.*glance: review-open-ms=([0-9]+).*/\1/p' "$log" | head -1)"
  [ -n "$open_ms" ] && [ "$open_ms" -lt 200 ] && ok=1
  check "review-open-ms stays under its 200 ms budget with 50 rich comments (got ${open_ms:-none})" "$ok"
  ok=0
  local spent
  spent="$(sed -nE 's/.*glance: review-markup-ms=([0-9.]+).*/\1/p' "$log" | awk '{ sum += $1 } END { print sum + 0 }')"
  awk -v n="$spent" 'BEGIN { exit !(n < 400) }' && ok=1
  check "rendering 50 rich comments takes under 400 ms in total (got ${spent} ms)" "$ok"
  stop

  make_rich_fakes "$fakes" "$gh_repo"
  jq '. + [{id: 710, body: "**links**", body_html: "<p>linkcheck <a href=\"javascript:alert(1)\">js</a> <a href=\"file:///etc/passwd\">file</a> <a href=\"data:text/html,x\">data</a> <a href=\"https://ok.example/safe\">safe</a> <a href=\"mailto:me@example.org\">mail</a></p>", created_at: "2026-12-05T10:00:00Z", updated_at: "2026-12-05T10:00:00Z", user: {login: "link-bot"}},
    {id: 711, body: "**table**", body_html: "<table><tr><td>cellone</tr></table><p>afterwards</p>", created_at: "2026-12-05T11:00:00Z", updated_at: "2026-12-05T11:00:00Z", user: {login: "table-bot"}},
    {id: 712, body: "if a<b and c>d then & more", body_html: null, created_at: "2026-12-05T12:00:00Z", updated_at: "2026-12-05T12:00:00Z", user: {login: "angle-bot"}}]' \
    "$fakes/fixtures/repos_octo_demo_issues_7_comments.json" > "$fakes/fixtures/comments.new"
  mv "$fakes/fixtures/comments.new" "$fakes/fixtures/repos_octo_demo_issues_7_comments.json"
  ax="$tmp/ax-rich-links.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  grep 'id=review.markup ' "$ax" | grep 'value=.*linkcheck' | grep -qE 'help=Links: https://ok\.example/safe mailto:me@example\.org$' && ok=1
  check "only http, https and mailto hrefs become links: javascript:, file: and data: stay plain text" "$ok"
  ok=0
  expect_ax "$ax" "id=review.markup .*value=cellone.*afterwards" && ok=1
  check "a table cell closed implicitly by its row does not swallow the rest of the comment" "$ok"
  ok=0
  expect_ax "$ax" "id=review.markup .*value=if a<b and c>d then & more" && ok=1
  check "the local fallback keeps angle brackets and ampersands as text" "$ok"
  stop

  rm -f "$support/ReviewHTML.json"
  make_rich_fakes "$fakes" "$gl_repo"
  jq '.html = "<p>relcheck <a href=\"/group/sub/demo/-/issues/9\">issue</a> <img src=\"/uploads/shot.png\" alt=\"shot\"></p>"' \
    "$fakes/fixtures/POST_markdown.json" > "$fakes/fixtures/markdown.new"
  mv "$fakes/fixtures/markdown.new" "$fakes/fixtures/POST_markdown.json"
  ax="$tmp/ax-rich-relative.txt"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  grep 'id=review.markup ' "$ax" | grep 'value=.*relcheck' | grep -qE 'help=Links: https://gitlab\.com/group/sub/demo/-/issues/9 https://gitlab\.com/uploads/shot\.png$' && ok=1
  check "gitlab: relative href and src from the markdown endpoint are rewritten to the host" "$ok"
  stop

  rm -f "$support/ReviewHTML.json"
  make_rich_fakes "$fakes" "$gl_repo"
  rm -f "$fakes/fixtures/POST_markdown.json"
  ax="$tmp/ax-rich-nonblocking.txt"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-threads-interval-ms 600 --wait-ms 4000 --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  [ "$(jq -c '[.[] | select(.argv | index("markdown"))] | length' -s "$fakes/calls.jsonl")" = 1 ] && ok=1
  check "gitlab: a note whose markdown call failed is not sent again on every timer tick" "$ok"
  stop

  rm -f "$support/ReviewHTML.json"
  make_rich_fakes "$fakes" "$gl_repo"
  touch "$fakes/slow-markdown"
  ax="$tmp/ax-rich-slow.txt"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-threads-interval-ms 400 --wait-ms 4000 --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  [ "$(jq -c 'to_entries as $all | ($all | map(select(.value.marker == "markdown-start") | .key) | first) as $start | ($all | map(select(.value.marker == "markdown-end") | .key) | first) as $end | if $start == null then 0 else [$all[] | select(.key > $start and ($end == null or .key < $end) and ((.value.argv // []) | join(" ") | contains("/discussions")))] | length end' -s "$fakes/calls.jsonl")" -ge 2 ] && ok=1
  check "gitlab: timer ticks keep loading threads while a slow markdown render is running" "$ok"
  stop
  rm -f "$fakes/slow-markdown"

  rm -f "$support/ReviewHTML.json"
  make_rich_fakes "$fakes" "$gl_repo"
  touch "$fakes/slow-markdown"
  rm -f "$fakes/markdown-started"
  run "$gl_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-threads-interval-ms 60000 --wait-file "$fakes/markdown-started" --review-reload
  expect_log "review-reload-done loaded=true" 60
  ok=0
  [ "$(jq -c 'to_entries as $all | ($all | map(select(.value.marker == "markdown-start") | .key) | first) as $start | ($all | map(select(.value.marker == "markdown-end") | .key) | first) as $end | if $start == null or $end != null then -1 else [$all[] | select(.key > $start and ((.value.argv // []) | join(" ") | contains("/discussions")))] | length end' -s "$fakes/calls.jsonl")" -ge 1 ] && ok=1
  check "gitlab: a forced reload gives up waiting for a slow markdown render and loads the threads before it ends" "$ok"
  stop
  rm -f "$fakes/slow-markdown"

  make_rich_fakes "$fakes" "$gh_repo"
  jq --rawfile a <(rich_repeat '[a](' 15000) --rawfile b <(rich_repeat '*a ' 20000) --rawfile c <(rich_repeat '_a ' 20000) \
    --rawfile d <(rich_repeat '![' 30000) --rawfile e <(rich_repeat 'word ' 400000) \
    '. + ([{id: 720, body: $a}, {id: 721, body: $b}, {id: 722, body: $c}, {id: 723, body: $d}, {id: 724, body: ("**tail** " + $e)}]
      | map(. + {body_html: null, created_at: "2026-12-06T10:00:00Z", updated_at: "2026-12-06T10:00:00Z", user: {login: "hostile"}}))' \
    "$fakes/fixtures/repos_octo_demo_issues_7_comments.json" > "$fakes/fixtures/comments.new"
  mv "$fakes/fixtures/comments.new" "$fakes/fixtures/repos_octo_demo_issues_7_comments.json"
  ax="$tmp/ax-rich-hostile.txt"
  run "$gh_repo" --review-branch feature --tools-path "$fakes" --review-select a.txt --review-wait-threads --capture --dump-ax "$ax"
  expect_log "dump-ax=" 60
  ok=0
  [ "$(grep -c 'id=review.general.comment ' "$ax")" = 8 ] && ok=1
  check "pathological comments (nested links, unclosed emphasis, images, a 2 MB body) are all listed" "$ok"
  ok=0
  spent="$(sed -nE 's/.*glance: review-markup-ms=([0-9.]+).*/\1/p' "$log" | awk '{ sum += $1 } END { print sum + 0 }')"
  awk -v n="$spent" 'BEGIN { exit !(n < 1000) }' && ok=1
  check "the local fallback renders 60 KB of hostile Markdown per comment in under 1 s in total (got ${spent} ms)" "$ok"
  stop
}
