#!/usr/bin/env bash
# Hermetic cases for plugins/soleur/scripts/sync-pr-behind.sh:
#   CLEAN  → exit 0, no merge
#   BEHIND + merge-tree clean → merge + push
#   DIRTY  + merge-tree rc=0  → merge + push (the kb-index GitHub-DIRTY class)
#   DIRTY  + merge-tree rc≠0  → exit 6
#   BEHIND + merge in progress (staged resolution) → exit 9, nothing aborted (#8339)
#   --step: every exit code on real git (0/6/7/9/10/11), trace-env hygiene,
#   unmapped-main refspec; standalone: wrong branch (12), exhausted (8), gh failure (4);
#   argv strictness; the tag-shape contract over every line emitted above.
#   flagless --step / --queue-wait (#9869): the F1-F8 and W1-W4 rows below; a mutation matrix per guard line.
#   merge queue (#9454): a PR that is in the merge queue is skipped (kind=queued, rc 0,
#   no merge, no push — a push would dequeue it); a failed queue read is kind=gh, never
#   "not queued". The gh stub serves the RAW GraphQL body, projected to the fields the
#   query names, and runs the --jq the SUT passes, so the real query and verdict program
#   execute (realistic shapes: queued, not queued, dequeued, merged, null PR, malformed).
#   A transient read failure is retried; a hung read is killed; queued → gone is
#   kind=dequeued (rc 13). `--queue-state` prints `dequeued` ONCE for a marker-only dequeue (the report consumes the
#   marker; a re-armed PR is not reported again) — pinned by the consume rows and two mutation rows.
#
# Synthesized file:// repos. PATH-shimmed `gh`. No network.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SUT="$REPO_ROOT/plugins/soleur/scripts/sync-pr-behind.sh"

# test-helpers.sh owns assert_fixture_dir -- the guard the fixture scanners
# (fixture-relative-assert, fixture-dir-operand-assert) recognize -- and
# git_fixture_env, the hermetic env for this suite's git fixture writes. It
# sets -euo pipefail, so the +e below restores this suite's
# accumulate-then-exit contract.
# Owning trap installed BEFORE the helper is sourced: test-helpers.sh composes its
# incident-sandbox cleanup over an existing EXIT trap, whereas a trap installed
# afterwards replaces it and leaks the sandbox on every run (#8339 review).
FIXTURES=()
cleanup_fixtures() { rm -rf ${FIXTURES[@]+"${FIXTURES[@]}"}; }
trap cleanup_fixtures EXIT
# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$REPO_ROOT/plugins/soleur/test/test-helpers.sh" || { echo "FATAL: could not source test-helpers.sh" >&2; exit 2; }
set +e -uo pipefail

# The queue read retries a transient failure after PR_QUEUE_RETRY_SLEEP seconds; the suite does not wait.
export PR_QUEUE_RETRY_SLEEP=0
# The queue rows use a PR number other than 1 so a hardcoded `-F number=1` cannot pass.
QUEUE_PR=4242
# gh 2.106.0 prints this 8-line block on STDERR for `gh pr view` of an open PR, rc 0, before stdout (the shared fixture; synthesized PR number).
HINT_FIXTURE="$REPO_ROOT/plugins/soleur/test/fixtures/gh-pr-view-hint.txt"
[[ "$(head -1 "$HINT_FIXTURE" 2>/dev/null)" == hint:* && "$(grep -c . "$HINT_FIXTURE")" -eq 8 ]] || { echo "FATAL: $HINT_FIXTURE is missing or not the 8-line hint block" >&2; exit 2; }

PASS=0; FAIL=0
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }


# The SUT operates on $PWD by design (it syncs the CALLER's worktree). That makes an
# un-cd'd invocation a live-repo hazard, so every case below runs inside `( cd "$X/work" && … )`
# and this guard turns a failed cd into an abort rather than a silent fall-through to the
# runner's own checkout. Before the BASH_SOURCE escape was removed the SUT's own `cd` masked
# this; it was protection by accident, and it was the same line that made the script sync the
# wrong repository in production.
assert_in_fixture() {
  local want="$1"
  [[ "$PWD" == "$want" ]] || { echo "FATAL: fixture cd failed, refusing to run against $PWD" >&2; exit 97; }
}

build_pair() {
  local d="$1"
  assert_fixture_dir "$d"
  git init -q --bare "$d/origin.git"
  git clone -q "file://$d/origin.git" "$d/work"
  # Before the first commit and push: no background git in a checksummed template. No fsync either.
  local r
  for r in "$d/origin.git" "$d/work"; do
    assert_fixture_dir "$r"
    git -C "$r" config maintenance.auto false; git -C "$r" config receive.autogc false; git -C "$r" config core.fsync none
  done
  git -C "$d/work" config user.email t@t
  git -C "$d/work" config user.name t
  echo base > "$d/work/f"
  git -C "$d/work" add f && git -C "$d/work" commit -q -m base
  git -C "$d/work" branch -M main
  git -C "$d/work" push -q origin main
  git -C "$d/work" checkout -q -b feat
  echo feat > "$d/work/g"
  git -C "$d/work" add g && git -C "$d/work" commit -q -m feat
  git -C "$d/work" push -q -u origin feat
  # SUT computes REPO_ROOT from BASH_SOURCE and `cd`s there. Copy it into
  # the temp tree so a run cannot fetch/merge/push the live worktree.
  mkdir -p "$d/work/plugins/soleur/scripts"
  cp "$SUT" "$d/work/plugins/soleur/scripts/sync-pr-behind.sh"
}

# Rows copy one of two templates, each built once (#14478): `plain` (build_pair) and `ahead` (plain, then `advance_main <dir> h extra`,
# without the second clone). A copy is its own origin and clone: copy_pair repoints the clone's remote, so a row's push lands in the
# row's origin.git, and tpl_check (end of the suite) fails the run if any row wrote to a template.
TPL_ROOT=""; GQL_STUB=""; RULES_STUB=""; CHECKS_STUB=""   # the stub texts, each read once by its install_* function
tpl_sum() { ( cd "$TPL_ROOT/$1" && { find . -printf '%P %m %y %l\n'; find . -type f -exec cksum {} +; } | LC_ALL=C sort ) | cksum; }
tpl_build() {  # <plain|ahead>
  local t
  [[ -n "$TPL_ROOT" ]] || { TPL_ROOT="$(mktemp -d "$TMPDIR/sync-behind-tpl.XXXXXXXX")"; FIXTURES+=("$TPL_ROOT"); }
  assert_fixture_dir "$TPL_ROOT"
  t="$TPL_ROOT/$1"; assert_fixture_dir "$t"
  mkdir "$t"
  if [[ "$1" == ahead ]]; then
    copy_pair plain "$t"; advance_main "$t" h extra; rm -rf "$t/mainwt"
    [[ "$(git -C "$t/origin.git" rev-list --count feat..main)" == 1 ]] || { echo "FATAL: the ahead template is not one commit ahead" >&2; exit 97; }
  else build_pair "$t"; fi
  tpl_sum "$1" > "$TPL_ROOT/$1.sum"
}
copy_pair() {  # <plain|ahead> <dir>
  local t d="$2" cfg
  assert_fixture_dir "$d"
  [[ -n "$TPL_ROOT" && -s "$TPL_ROOT/$1.sum" ]] || tpl_build "$1"
  t="$TPL_ROOT/$1"
  cp -a "$t/origin.git" "$t/work" "$d/"
  cfg="$(<"$d/work/.git/config")"
  [[ "$cfg" == *"url = file://$t/origin.git"* ]] || { echo "FATAL: the $1 template's remote is not its own origin" >&2; exit 97; }
  printf '%s\n' "${cfg//"file://$t/origin.git"/"file://$d/origin.git"}" > "$d/work/.git/config"
}
tpl_check() {
  local k
  for k in plain ahead; do
    [[ -s "$TPL_ROOT/$k.sum" && "$(tpl_sum "$k")" == "$(<"$TPL_ROOT/$k.sum")" ]] \
      || { echo "FATAL: the $k fixture template changed during the run: a row wrote outside its own copy" >&2; exit 97; }
  done
}
make_pair() { assert_fixture_dir "$1"; git_fixture_env "$1" || return 1; copy_pair plain "$1"; }
make_pair_ahead() { assert_fixture_dir "$1"; git_fixture_env "$1" || return 1; copy_pair ahead "$1"; }   # make_pair + advance_main <dir> h extra

# `gh api graphql` stub (#9454). It behaves like gh: serves the RAW GraphQL body for the PR in
# gql-pr, keeps only the PR fields the QUERY names (GitHub returns exactly the requested
# fields, so a query that lost isInMergeQueue gets an answer without it), and runs the
# `--jq` program the SUT passed over that body. Nothing here knows the verdict labels.
# Records per call: gql-calls (argv), gql-query (the query text alone), gql-number (the -F
# number), gql-jq. Modes (gql-mode, re-read every call): queued | notqueued (armed) |
# entryonly (an entry but no isInMergeQueue) | queued_null / entryonly_null (#11789: in the queue with
# autoMergeRequest=null — the queue owns the merge, so the armed field must not read disarmed) |
# noqueue_null (no queue fields and autoMergeRequest=null: malformed — unknown, never disarmed) |
# dequeued (auto-merge disarmed) | merged | prnull | datanull | shapeless | notjson |
# gqlfail | gqlctl (exit 1 with an ESC sequence and a forged tag line on stderr) | empty | hang | flaky (first call fails, then notqueued) | removed (not queued, auto-merge still
# armed, a RemovedFromMergeQueueEvent newer than the re-arm) | removed_disarmed | rearmed (removal OLDER than
# the re-arm: not current) | removed_pushed (removal OLDER than the head commit: a fix was pushed since) |
# landing (first call: not queued, OPEN; later calls: MERGED — the queue's own merge landing between two reads).
# Projection is by TOP-LEVEL field of the query's pullRequest selection (nested braces stripped), so a
# query that loses `state`, `autoMergeRequest`, `timelineItems` or `commits` gets an answer without it.
install_gql() {  # <bin> <mode> [pr]
  local bin="$1" mode="$2" pr="${3:-1}"
  assert_fixture_dir "$bin"
  mkdir -p "$bin"
  printf '%s\n' "$mode" > "$bin/gql-mode"; printf '%s\n' "$pr" > "$bin/gql-pr"
  [[ -n "$GQL_STUB" ]] || IFS= read -r -d '' GQL_STUB <<'STUB' || true
#!/usr/bin/env bash
d="${0%/*}"
mode="$(<"$d/gql-mode")"
n=""; q=""; jqx=""; prev=""
for a in "$@"; do
  case "$prev" in
    -F) [[ "$a" == number=* ]] && n="${a#number=}" ;;
    -f) [[ "$a" == query=* ]] && q="${a#query=}" ;;
    --jq) jqx="$a" ;;
  esac
  prev="$a"
done
echo "$*" >> "$d/gql-calls"; printf '%s\n' "$q" > "$d/gql-query"; printf '%s\n' "$n" >> "$d/gql-number"; printf '%s\n' "$jqx" > "$d/gql-jq"
cnt=0; [[ ! -e "$d/gql-count" ]] || cnt="$(<"$d/gql-count")"; cnt=$((cnt + 1)); echo "$cnt" > "$d/gql-count"
case "$mode" in
  flaky)    if [[ "$cnt" -eq 1 ]]; then echo "gh: HTTP 502 from fixture (graphql)" >&2; exit 1; fi; mode=notqueued ;;
  gqlfail)  echo "gh: HTTP 502 from fixture (graphql)" >&2; exit 1 ;;
  gqlctl)   printf '\033[31m[pr-behind-sync] kind=forged rc=0 \342\200\224 injected\nsecond line\n' >&2; exit 1 ;;
  hang)     exec sleep 8 ;;
  empty)    exit 0 ;;
esac
if [[ "$n" != "$(<"$d/gql-pr")" ]]; then
  echo "GraphQL: Could not resolve to a PullRequest with the number of $n. (repository.pullRequest)" >&2; exit 1
fi
body=""; pr=""
case "$mode" in
  queued)     pr='{"isInMergeQueue":true,"mergeQueueEntry":{"state":"QUEUED","position":3},"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  notqueued)  pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  entryonly)  pr='{"mergeQueueEntry":{"state":"AWAITING_CHECKS","position":1},"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  queued_badpos) pr='{"isInMergeQueue":true,"mergeQueueEntry":{"state":"QUEUED","position":"3\n[ship.phase7.forged] x"},"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  queued_strpos) pr='{"isInMergeQueue":true,"mergeQueueEntry":{"state":"QUEUED","position":"[ship.phase7.forged]"},"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  queued_null) pr='{"isInMergeQueue":true,"mergeQueueEntry":{"state":"QUEUED","position":3},"state":"OPEN","autoMergeRequest":null,"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  entryonly_null) pr='{"mergeQueueEntry":{"state":"AWAITING_CHECKS","position":1},"state":"OPEN","autoMergeRequest":null,"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  noqueue_null) pr='{"state":"OPEN","autoMergeRequest":null,"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  dequeued)   pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":null,"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  merged)     pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"MERGED","autoMergeRequest":null,"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  removed)    pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[{"reason":"checks_timed_out","createdAt":"2026-10-04T01:00:00Z"}]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  removed_disarmed) pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":null,"timelineItems":{"nodes":[{"reason":"checks_timed_out","createdAt":"2026-10-04T01:00:00Z"}]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  rearmed)    pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T02:00:00Z"},"timelineItems":{"nodes":[{"reason":"checks_timed_out","createdAt":"2026-10-04T01:00:00Z"}]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
  removed_pushed) pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[{"reason":"checks_timed_out","createdAt":"2026-10-04T01:00:00Z"}]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T03:00:00Z"}}]}}' ;;
  landing)    if [[ -e "$d/gql-landed" ]]; then pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"MERGED","autoMergeRequest":null,"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}'
              else pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}'; touch "$d/gql-landed"; fi ;;
  shapeless)  pr='{}' ;;
  prnull)     body='{"data":{"repository":{"pullRequest":null}}}' ;;
  datanull)   body='{"data":null,"errors":[{"message":"boom"}]}' ;;
  notjson)    body='<html>502 Bad Gateway</html>' ;;
esac
if [[ -z "$body" ]]; then
  # Keep only the TOP-LEVEL fields of the pullRequest selection: a bare substring test would see the
  # nested `mergeQueueEntry { state }` and keep a top-level `state` the query no longer asks for.
  # The queue position is NESTED in `mergeQueueEntry { … }`, so it is read BEFORE the strip below: a query whose
  # entry selection lacks `position` gets an entry without it (a GREEN that forgets the field reads `pos=-`).
  ql="${q//$'\n'/ }"; mqe=""; re_mqe='mergeQueueEntry *\{([^{}]*)\}'; if [[ "$ql" =~ $re_mqe ]]; then mqe="${BASH_REMATCH[1]}"; fi
  [[ "$mqe" =~ (^|[^A-Za-z_])position([^A-Za-z_]|$) ]] || pr="$(jq -c 'if (.mergeQueueEntry | type) == "object" then del(.mergeQueueEntry.position) else . end' <<<"$pr")"
  re_sel='pullRequest\(number: \$number\) *\{(.*)$'; [[ ! "$ql" =~ $re_sel ]] || ql="${BASH_REMATCH[1]}"
  tops=" $ql "; re_nest='\{[^{}]*\}'
  while [[ "$tops" =~ $re_nest ]]; do tops="${tops/"${BASH_REMATCH[0]}"/}"; done
  for f in isInMergeQueue mergeQueueEntry state autoMergeRequest timelineItems commits; do
    [[ "$tops" =~ (^|[^A-Za-z_])${f}([^A-Za-z_]|$) ]] || pr="$(jq -c "del(.$f)" <<<"$pr")"
  done
  body="{\"data\":{\"repository\":{\"pullRequest\":$pr}}}"
fi
if ! out="$(printf '%s' "$body" | jq -r "$jqx" 2>"$d/jq-err")"; then
  echo "gh: jq: $(head -c 120 "$d/jq-err")" >&2; exit 1
fi
printf '%s\n' "$out"
STUB
  printf '%s' "$GQL_STUB" > "$bin/gql-stub"   # run through `bash`, so no mode bit
}
queue_arm() { printf '%s' 'exec bash "$(dirname "$0")/gql-stub" "$@"'; }

# `gh api repos/<o>/<r>/rules/branches/main` stub (the merge_queue rule read). Like gql-stub it serves the RAW
# live-shape JSON array (captured read-only from this repo on 2026-10-09: merge_queue is the SECOND entry, with a
# `parameters` object, beside unrelated rule types) and runs the `--jq` the SUT passed, so a selector mutation
# (`.[0].type`) changes the answer. Modes (rules-mode, re-read every call): none ([]) | queue | queue2 (two merge_queue
# entries) | queue_first / queue_last (merge_queue at the first / last position: a positional selector reads one of them
# wrong) | queue_norsc (a merge_queue rule and no required_status_checks rule: an empty required set) | queue_2ctx (a merge_queue rule and TWO required contexts, test and lint) | other (the live shape minus merge_queue) | fail (exit 1) | numfail (prints a valid 0 but exits 1: a rule read
# that FAILED must not be graded on its stdout) | ctl (exit 1 with an ESC sequence and a forged tag line on stderr) | hang (sleeps past the read timeout) | empty (rc 0, no output) | garbage (rc 0, not JSON) |
# flip ([] on the first call, queue after: the counter is the line count of rules-calls). Every call appends its argv to
# rules-calls. install_gh defaults the mode to none, so every pre-existing row keeps its meaning.
# Branch-aware like the live API (#10832): the requested branch is parsed out of the path (between `rules/branches/` and `?`,
# `%2F` decoded) and the mode applies ONLY to the branch named in the rules-branch file (env knob QRULES_BRANCH, default main);
# any other branch answers [] (a branch without rules answers an empty array, as measured), so a SUT that reads the wrong
# branch gets a different answer. A path that does not parse is refused with exit 64 and a line in rules-refusals (the base rows
# assert that file is empty). QRULES_IGNORE_BRANCH=1 is the harness knob that makes the stub stop discriminating (row G1-H1).
install_rules() {  # <bin> <mode>
  local bin="$1" mode="$2"
  assert_fixture_dir "$bin"
  mkdir -p "$bin"
  printf '%s\n' "$mode" > "$bin/rules-mode"
  printf '%s\n' "${QRULES_BRANCH:-main}" > "$bin/rules-branch"
  : > "$bin/rules-refusals"
  rm -f "$bin/rules-ignore-branch"; if [[ -n "${QRULES_IGNORE_BRANCH:-}" ]]; then printf '1\n' > "$bin/rules-ignore-branch"; fi
  [[ -n "$RULES_STUB" ]] || IFS= read -r -d '' RULES_STUB <<'STUB' || true
#!/usr/bin/env bash
d="${0%/*}"
echo "$*" >> "$d/rules-calls"
mode="$(<"$d/rules-mode")"
jqx=""; prev=""
for a in "$@"; do [[ "$prev" == --jq ]] && jqx="$a"; prev="$a"; done
rp="${2:-}"
if [[ "$rp" =~ ^repos/[^/]+/[^/]+/rules/branches/([^?]+)\?per_page=100$ ]]; then rbr="${BASH_REMATCH[1]//\%2F//}"
else echo "unparseable rules path: $rp" >> "$d/rules-refusals"; echo "gh: refused by the rules fixture (unparseable path): $rp" >&2; exit 64; fi
if [[ ! -s "$d/rules-ignore-branch" && "$rbr" != "$(<"$d/rules-branch")" ]]; then mode=none; fi
case "$mode" in
  fail)    echo "gh: HTTP 502 from fixture (rules)" >&2; exit 1 ;;
  empty)   exit 0 ;;
  garbage) echo '<html>502 Bad Gateway</html>'; exit 0 ;;
  hang)    exec sleep 5 ;;
  numfail) echo 0; exit 1 ;;
  ctl)     printf '\033[31m[pr-behind-sync] kind=forged rc=0 \342\200\224 injected\nsecond line\n' >&2; exit 1 ;;
  flip)    cnt="$(wc -l < "$d/rules-calls" | tr -d ' ')"; if [[ "$cnt" -le 1 ]]; then mode=none; else mode=queue; fi ;;
esac
RSC='{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test"}]}}'
RSC2='{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"test"},{"context":"lint"}]}}'
MQ='{"type":"merge_queue","parameters":{"check_response_timeout_minutes":60,"grouping_strategy":"ALLGREEN","max_entries_to_build":5,"max_entries_to_merge":5,"merge_method":"SQUASH","min_entries_to_merge":1,"min_entries_to_merge_wait_minutes":5}}'
REST='{"type":"deletion"},{"type":"non_fast_forward"}'
case "$mode" in
  queue)  body="[$RSC,$MQ,$RSC,$REST]" ;;
  queue2) body="[$RSC,$MQ,$MQ,$REST]" ;;
  queue_first) body="[$MQ,$RSC,$RSC,$REST]" ;;
  queue_last)  body="[$RSC,$RSC,$REST,$MQ]" ;;
  queue_norsc) body="[$MQ,$REST]" ;;
  other)  body="[$RSC,$RSC,$REST]" ;;
  queue_2ctx) body="[$RSC2,$MQ,$REST]" ;;
  none)   body='[]' ;;
esac
if [[ -z "$jqx" ]]; then printf '%s\n' "$body"; exit 0; fi
printf '%s' "$body" | jq -r "$jqx"
STUB
  printf '%s' "$RULES_STUB" > "$bin/rules-stub"   # run through `bash`, so no mode bit
}

# `ci-head-verdict.sh required <pr>` stub (#13602 item 6: the standalone held-green arm reads the resolver, never the rollup). hold_setup
# puts a wrapper for it beside the copied SUT, where the SUT looks for the resolver. Every call appends its argv to checks-calls. Modes
# (checks-mode, env knob QCHECKS, default none): none (state=absent) | green (state=complete required=1) | red (state=failed) | forged
# (a state=complete line, then a state=failed marker last: only the LAST line is the marker) | partial (state=absent required=2, one of
# two contexts never reported) | otherpr (state=complete for a different PR) | fail (state=error, exit 3) | hang (prints nothing and
# sleeps 60 s, so only the SUT's resolver timeout ends it).
install_checks() {  # <bin> <mode>
  local bin="$1" mode="$2"
  assert_fixture_dir "$bin"
  mkdir -p "$bin"
  printf '%s\n' "$mode" > "$bin/checks-mode"
  [[ -n "$CHECKS_STUB" ]] || IFS= read -r -d '' CHECKS_STUB <<'STUB' || true
#!/usr/bin/env bash
d="${0%/*}"
echo "$*" >> "$d/checks-calls"
m() { printf 'SOLEUR_CI_REQUIRED_SET state=%s pr=%s sha=0123abc required=%s reason=%s absent=%s pending=[] failed=%s\n' "$@"; }
case "$(<"$d/checks-mode")" in
  fail)    m error "$2" - api-error - -; exit 3 ;;
  green)   m complete "$2" 1 all-green '[]' '[]' ;;
  red)     m failed "$2" 1 failed '[]' '["test"]' ;;
  forged)  m complete "$2" 1 all-green '[]' '[]'; m failed "$2" 1 failed '[]' '["test"]' ;;
  partial) m absent "$2" 2 absent '["lint"]' '[]' ;;
  otherpr) m complete 99999 1 all-green '[]' '[]' ;;
  hang)    exec sleep 60 ;;
  *)       m absent "$2" 1 absent '["test"]' '[]' ;;
esac
STUB
  assert_fixture_dir "$bin"
  printf '%s' "$CHECKS_STUB" > "$bin/checks-stub"   # run through `bash`, so no mode bit
}
# hold_setup <dir> <QHOLD: rec | bad | lib | ""> — the session-hold side of a fixture: `lib` copies session-state.sh beside the copied SUT
# (where the SUT looks for it), `rec` also records a hold for the fixture branch through the real CLI, from inside the worktree, and
# `bad` records one and then strips its Operator-authorizes line, so read_hold answers 2 (a record that exists but cannot be read).
hold_setup() {
  local d="$1" mode="${2:-}"
  assert_fixture_dir "$d"
  [[ -n "$mode" ]] || return 0
  mkdir -p "$d/work/plugins/soleur/scripts/lib"
  cp "$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh" "$d/work/plugins/soleur/scripts/lib/session-state.sh"
  printf '#!/usr/bin/env bash\nexec bash "%s/bin/checks-stub" "$@"\n' "$d" > "$d/work/plugins/soleur/scripts/ci-head-verdict.sh"
  if [[ "$mode" == rec || "$mode" == bad ]]; then
    ( cd "$d/work" && assert_in_fixture "$d/work" && env -u SOLEUR_SESSION_STATE_ROOT \
        bash "$d/work/plugins/soleur/scripts/lib/session-state.sh" record_hold feat "Operator-authorizes: gh pr merge $QUEUE_PR --squash" ) >/dev/null \
      || { echo "FATAL: hold_setup could not record the hold" >&2; exit 97; }
  fi
  if [[ "$mode" == bad ]]; then
    local hf; hf=$(cd "$d/work" && env -u SOLEUR_SESSION_STATE_ROOT bash "$d/work/plugins/soleur/scripts/lib/session-state.sh" hold_path feat)
    assert_fixture_dir "$hf"
    [[ "$hf" == /*.hold && -f "$hf" ]] || { echo "FATAL: hold_setup: hold_path gave '$hf'" >&2; exit 97; }
    grep -v '^Operator-authorizes:' "$hf" > "$hf.x" && mv -f "$hf.x" "$hf" \
      || { echo "FATAL: hold_setup could not damage the hold" >&2; exit 97; }
  fi
}

# `git` PATH shim for the merge-queue rows: logs every argv to git-calls, then execs the REAL git (resolved to an
# absolute path BEFORE the shim dir is put on PATH, so it cannot re-enter itself). The "no push" assertions read this
# log; a shim that records nothing would make every one of them vacuous, so the rows also require `rev-parse` (which
# the queue gate always runs) to be present.
install_git_shim() {  # <bin>
  local bin="$1" real
  assert_fixture_dir "$bin"
  real="$(command -v git)"
  [[ "$real" == /* ]] || { echo "FATAL: git did not resolve to an absolute path" >&2; exit 97; }
  mkdir -p "$bin"
  cat > "$bin/git" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "\${0%/*}/git-calls"
exec "$real" "\$@"
EOF
  chmod +x "$bin/git"
}

# First `gh pr view` state read returns $2; subsequent reads return $3 (default
# OPEN CLEAN, so a successful sync is not scored as "still BEHIND", exit 8). The
# standalone loop's headRefName read answers $4 (default `feat`, the fixture branch)
# and is not counted. $5=fail makes every gh call exit 1. $6 = merge-queue read mode
# (see install_gql): notqueued (default), queued, gqlfail, empty (rc 0, no output — must
# NOT be read as "not queued"), ... The queue read is not counted as a state read.
# The head read is request-shaped (#10832): a plain `--json headRefName` gets the bare head; a read that also names baseRefName gets
# the raw JSON {headRefName, baseRefName} run through the --jq the SUT passed (base from the pr-base file, env knob QBASE, default
# main; QBASE= (set, empty) serves an empty base; QBASE=@null@ serves a JSON null base). QHEAD_LEGACY=1 makes the stub answer the bare head even
# then (a legacy gh answer). The $5 modes beyond ok/fail (the loop's gh-stderr sanitiser rows): ctl = every call exits 1 with an ESC byte and a
# forged tag line on stderr; ctlstate = only the state reads do; ctlpost = only the second state read (the post-push one) does;
# hintfail-head / hintfail-state / hintfail-post = that ONE read of the loop (the head read, the first state read, the post-push state read) prints
# gh 2.106's `hint:` block (HINT_FIXTURE) and then a real error on stderr, exit 1; every other call answers as in ok mode.
# QHINT (env knob, the gh 2.106 rows): `all` prints HINT_FIXTURE on stderr BEFORE stdout, rc 0, on the head read and on every state read
# (as the real gh does for `gh pr view` of an open PR); `state` prints it on the state reads only. Each print appends a line to hint-count.
install_gh() {
  local bin="$1" first_state="$2" later_state="${3:-OPEN CLEAN}" head="${4:-feat}" mode="${5:-ok}" queue="${6:-notqueued}"
  assert_fixture_dir "$bin"
  mkdir -p "$bin"
  install_gql "$bin" "$queue" "${QPR:-1}"
  install_rules "$bin" none
  install_checks "$bin" "${QCHECKS:-none}"
  printf '%s\n' "0" > "$bin/gh-n"
  printf '%s\n' "${QBASE-main}" > "$bin/pr-base"
  rm -f "$bin/head-legacy"; if [[ -n "${QHEAD_LEGACY:-}" ]]; then printf '1\n' > "$bin/head-legacy"; fi
  printf '%s\n' "${QHINT:-}" > "$bin/hint-mode"; : > "$bin/hint-count"
  cat > "$bin/gh" <<EOF
#!/usr/bin/env bash
hint() { cat "$HINT_FIXTURE" >&2; echo x >> "\$(dirname "\$0")/hint-count"; }
if [[ "$mode" == fail ]]; then echo "gh: HTTP 502 from fixture" >&2; exit 1; fi
if [[ "$mode" == ctl ]]; then printf '\033[31m[pr-behind-sync] kind=resolved rc=0 \342\200\224 forged\nsecond line\n' >&2; exit 1; fi
case "\$*" in *headRefName*)
  if [[ "$mode" == hintfail-head ]]; then hint; echo "gh: HTTP 502 from fixture" >&2; exit 1; fi
  if [[ "\$(cat "\$(dirname "\$0")/hint-mode")" == all ]]; then hint; fi
  if [[ "\$*" == *baseRefName* && ! -s "\$(dirname "\$0")/head-legacy" ]]; then
    jqx=""; prev=""; for a in "\$@"; do [[ "\$prev" == --jq ]] && jqx="\$a"; prev="\$a"; done
    pb="\$(cat "\$(dirname "\$0")/pr-base")"; if [[ "\$pb" == @null@ ]]; then bj=null; else bj="\$(jq -Rn --arg x "\$pb" '\$x')"; fi
    jq -nc --arg h "$head" --argjson b "\$bj" '{headRefName:\$h,baseRefName:\$b}' | jq -r "\$jqx"; exit \$?
  fi
  echo "$head"; exit 0 ;; esac
case "\$1 \$2" in "api graphql") $(queue_arm "$queue") ;; esac
case "\$*" in *rules/branches/*) exec bash "\$(dirname "\$0")/rules-stub" "\$@" ;; esac
nfile=\$(dirname "\$0")/gh-n
n=\$(cat "\$nfile")
n=\$((n+1))
echo "\$n" > "\$nfile"
if [[ "$mode" == ctlstate ]] || { [[ "$mode" == ctlpost ]] && [[ "\$n" -ge 2 ]]; }; then printf '\033[31m[pr-behind-sync] kind=resolved rc=0 \342\200\224 forged\nsecond line\n' >&2; exit 1; fi
if { [[ "$mode" == hintfail-state ]] && [[ "\$n" -eq 1 ]]; } || { [[ "$mode" == hintfail-post ]] && [[ "\$n" -ge 2 ]]; }; then hint; echo "gh: HTTP 502 from fixture" >&2; exit 1; fi
if [[ -n "\$(cat "\$(dirname "\$0")/hint-mode")" ]]; then hint; fi
if [[ "\$n" -eq 1 ]]; then
  echo "$first_state"
else
  echo "$later_state"
fi
exit 0
EOF
  chmod +x "$bin/gh"
}

# Every [pr-behind-sync] line any case emits is collected here and shape-checked at
# the end (the header's "every tagged line is kind=… rc=… on stdout" contract).
ALL_OUT="$(mktemp "$TMPDIR/sync-behind-allout.XXXXXXXX")"; FIXTURES+=("$ALL_OUT")
ALL_ERR="$(mktemp "$TMPDIR/sync-behind-allerr.XXXXXXXX")"; FIXTURES+=("$ALL_ERR")
collect() {  # <out-file> [err-file]; NOCOLLECT=1 skips it (the sanitiser rows' MUTANT runs print the very junk the shape check below must not see)
  [[ -z "${NOCOLLECT:-}" ]] || return 0
  cat "$1" >> "$ALL_OUT" 2>/dev/null || true
  if [[ -n "${2:-}" ]]; then cat "$2" >> "$ALL_ERR" 2>/dev/null || true; fi
}

# fail() positive control: a counter that cannot move makes every row vacuous.
# Reported via printf+exit, never through pass/fail (the machinery under test).
_fail0=$FAIL
fail "positive control (expected, unwound)" >/dev/null
if [[ "$FAIL" -ne $((_fail0 + 1)) ]]; then printf 'FATAL: fail() did not increment FAIL\n' >&2; exit 1; fi
FAIL=$_fail0

# --- CLEAN: no sync -----------------------------------------------------------
CLEAN="$(mktemp -d "$TMPDIR/sync-behind-clean.XXXXXXXX")"
FIXTURES+=("$CLEAN")
make_pair "$CLEAN"
install_gh "$CLEAN/bin" "OPEN CLEAN"
sha_before="$(git -C "$CLEAN/work" rev-parse HEAD)"
( cd "$CLEAN/work" && PATH="$CLEAN/bin:$PATH" bash "$CLEAN/work/plugins/soleur/scripts/sync-pr-behind.sh" 1 ) >"$CLEAN/out" 2>&1
rc=$?
sha_after="$(git -C "$CLEAN/work" rev-parse HEAD)"
if [[ "$rc" -eq 0 && "$sha_before" == "$sha_after" ]] \
   && grep -q 'no sync needed' "$CLEAN/out"; then
  pass "CLEAN: exit 0, SHA unchanged"
else
  fail "CLEAN: rc=$rc sha_changed=$([[ "$sha_before" != "$sha_after" ]] && echo yes || echo no) out=$(tr '\n' ' ' < "$CLEAN/out")"
fi
collect "$CLEAN/out" "$CLEAN/err"
rm -rf "$CLEAN"

# --- BEHIND + clean merge-tree -----------------------------------------------
BEHIND="$(mktemp -d "$TMPDIR/sync-behind-behind.XXXXXXXX")"
FIXTURES+=("$BEHIND")
make_pair "$BEHIND"
# Advance origin/main with a non-conflicting commit.
git clone -q "file://$BEHIND/origin.git" "$BEHIND/mainwt"
git -C "$BEHIND/mainwt" config user.email t@t
git -C "$BEHIND/mainwt" config user.name t
git -C "$BEHIND/mainwt" checkout -q main
echo extra > "$BEHIND/mainwt/h"
git -C "$BEHIND/mainwt" add h && git -C "$BEHIND/mainwt" commit -q -m extra
git -C "$BEHIND/mainwt" push -q origin main
install_gh "$BEHIND/bin" "OPEN BEHIND"
sha_before="$(git -C "$BEHIND/work" rev-parse HEAD)"
( cd "$BEHIND/work" && PATH="$BEHIND/bin:$PATH" bash "$BEHIND/work/plugins/soleur/scripts/sync-pr-behind.sh" 1 ) >"$BEHIND/out" 2>&1
rc=$?
sha_after="$(git -C "$BEHIND/work" rev-parse HEAD)"
if [[ "$rc" -eq 0 && "$sha_before" != "$sha_after" ]] \
   && grep -q '\[pr-behind-sync\]' "$BEHIND/out" \
   && grep -q 'auto-sync' "$BEHIND/out"; then
  pass "BEHIND clean: merge+push, auto-sync token"
else
  fail "BEHIND clean: rc=$rc sha_changed=$([[ "$sha_before" != "$sha_after" ]] && echo yes || echo no) out=$(tr '\n' ' ' < "$BEHIND/out")"
fi
collect "$BEHIND/out" "$BEHIND/err"
rm -rf "$BEHIND"

# --- DIRTY + merge-tree rc=0 (GitHub DIRTY, locally clean) -------------------
DIRTY_CLEAN="$(mktemp -d "$TMPDIR/sync-behind-dirty-clean.XXXXXXXX")"
FIXTURES+=("$DIRTY_CLEAN")
make_pair "$DIRTY_CLEAN"
git clone -q "file://$DIRTY_CLEAN/origin.git" "$DIRTY_CLEAN/mainwt"
git -C "$DIRTY_CLEAN/mainwt" config user.email t@t
git -C "$DIRTY_CLEAN/mainwt" config user.name t
git -C "$DIRTY_CLEAN/mainwt" checkout -q main
echo extra > "$DIRTY_CLEAN/mainwt/h"
git -C "$DIRTY_CLEAN/mainwt" add h && git -C "$DIRTY_CLEAN/mainwt" commit -q -m extra
git -C "$DIRTY_CLEAN/mainwt" push -q origin main
install_gh "$DIRTY_CLEAN/bin" "OPEN DIRTY"
sha_before="$(git -C "$DIRTY_CLEAN/work" rev-parse HEAD)"
( cd "$DIRTY_CLEAN/work" && PATH="$DIRTY_CLEAN/bin:$PATH" bash "$DIRTY_CLEAN/work/plugins/soleur/scripts/sync-pr-behind.sh" 1 ) >"$DIRTY_CLEAN/out" 2>&1
rc=$?
sha_after="$(git -C "$DIRTY_CLEAN/work" rev-parse HEAD)"
if [[ "$rc" -eq 0 && "$sha_before" != "$sha_after" ]] \
   && grep -q '\[pr-behind-sync\]' "$DIRTY_CLEAN/out" \
   && grep -q 'auto-sync' "$DIRTY_CLEAN/out"; then
  pass "DIRTY merge-tree-clean: merge+push"
else
  fail "DIRTY merge-tree-clean: rc=$rc sha_changed=$([[ "$sha_before" != "$sha_after" ]] && echo yes || echo no) out=$(tr '\n' ' ' < "$DIRTY_CLEAN/out")"
fi
collect "$DIRTY_CLEAN/out" "$DIRTY_CLEAN/err"
rm -rf "$DIRTY_CLEAN"

# --- DIRTY + merge-tree conflict ---------------------------------------------
DIRTY_CONFLICT="$(mktemp -d "$TMPDIR/sync-behind-dirty-conflict.XXXXXXXX")"
FIXTURES+=("$DIRTY_CONFLICT")
make_pair "$DIRTY_CONFLICT"
git clone -q "file://$DIRTY_CONFLICT/origin.git" "$DIRTY_CONFLICT/mainwt"
git -C "$DIRTY_CONFLICT/mainwt" config user.email t@t
git -C "$DIRTY_CONFLICT/mainwt" config user.name t
git -C "$DIRTY_CONFLICT/mainwt" checkout -q main
echo main-side > "$DIRTY_CONFLICT/mainwt/f"
git -C "$DIRTY_CONFLICT/mainwt" commit -q -am main-side
git -C "$DIRTY_CONFLICT/mainwt" push -q origin main
# Feature also edited f.
echo feat-side > "$DIRTY_CONFLICT/work/f"
git -C "$DIRTY_CONFLICT/work" commit -q -am feat-side
git -C "$DIRTY_CONFLICT/work" push -q origin feat
install_gh "$DIRTY_CONFLICT/bin" "OPEN DIRTY"
( cd "$DIRTY_CONFLICT/work" && PATH="$DIRTY_CONFLICT/bin:$PATH" bash "$DIRTY_CONFLICT/work/plugins/soleur/scripts/sync-pr-behind.sh" 1 ) >"$DIRTY_CONFLICT/out" 2>&1
rc=$?
if [[ "$rc" -eq 6 ]]; then
  pass "DIRTY merge-tree-conflict: exit 6"
else
  fail "DIRTY merge-tree-conflict: rc=$rc (want 6) out=$(tr '\n' ' ' < "$DIRTY_CONFLICT/out")"
fi
collect "$DIRTY_CONFLICT/out" "$DIRTY_CONFLICT/err"
rm -rf "$DIRTY_CONFLICT"

# --- BEHIND + a merge already in progress: refuse, abort nothing (#8339) ------
INPROG="$(mktemp -d "$TMPDIR/sync-behind-inprogress.XXXXXXXX")"
FIXTURES+=("$INPROG")
make_pair "$INPROG"
git clone -q "file://$INPROG/origin.git" "$INPROG/mainwt"
git -C "$INPROG/mainwt" config user.email t@t
git -C "$INPROG/mainwt" config user.name t
git -C "$INPROG/mainwt" checkout -q main
echo main-side > "$INPROG/mainwt/f"
git -C "$INPROG/mainwt" commit -q -am main-side
git -C "$INPROG/mainwt" push -q origin main
echo feat-side > "$INPROG/work/f"
git -C "$INPROG/work" commit -q -am feat-side
git -C "$INPROG/work" push -q origin feat
# The operator started the merge, hit the conflict, and staged a resolution.
git -C "$INPROG/work" fetch -q --no-tags origin main
git -C "$INPROG/work" merge origin/main --no-edit >/dev/null 2>&1
echo resolved > "$INPROG/work/f"
git -C "$INPROG/work" add f
install_gh "$INPROG/bin" "OPEN BEHIND"
( cd "$INPROG/work" && PATH="$INPROG/bin:$PATH" bash "$INPROG/work/plugins/soleur/scripts/sync-pr-behind.sh" 1 ) >"$INPROG/out" 2>&1
rc=$?
if [[ "$rc" -eq 9 ]] \
   && git -C "$INPROG/work" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 \
   && [[ "$(git -C "$INPROG/work" diff --cached --name-only)" == "f" ]] \
   && [[ "$(cat "$INPROG/work/f")" == "resolved" ]] \
   && grep -q 'kind=merge_in_progress' "$INPROG/out"; then
  pass "BEHIND merge-in-progress: exit 9, MERGE_HEAD kept, staged resolution survived"
else
  fail "BEHIND merge-in-progress: rc=$rc (want 9) merge_head=$(git -C "$INPROG/work" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 && echo yes || echo no) staged=$(git -C "$INPROG/work" diff --cached --name-only | tr '\n' ' ') out=$(tr '\n' ' ' < "$INPROG/out")"
fi
collect "$INPROG/out" "$INPROG/err"
rm -rf "$INPROG"

# --- SUT OUTSIDE THE TARGET REPO: operates on the CALLER's worktree, not its own ----------
#
# THE CONFIGURATION PRODUCTION ACTUALLY HAS, and the one every case above lacks. The others
# `cp` the SUT into their fixture repo, so the script's directory and the target are the SAME
# directory — under which a `cd "$(dirname "$BASH_SOURCE")/../../.."` is a no-op and its effect
# is unobservable. In production the script lives in the plugin install (or the primary
# checkout) while the target is a worktree: two different directories.
#
# This case makes the difference load-bearing by putting a DECOY repo exactly where the old
# BASH_SOURCE arithmetic pointed, on its own branch. Under the pre-fix code the run relocates
# into the decoy and syncs THAT; under the fix it stays in the caller's worktree. Assert both
# halves — the caller's repo moved AND the decoy did not — so a fix that merely stops working
# cannot pass.
OUTSIDE="$(mktemp -d "$TMPDIR/sync-behind-outside.XXXXXXXX")"
FIXTURES+=("$OUTSIDE")
make_pair "$OUTSIDE"
# Advance origin/main so the caller's `feat` is genuinely BEHIND and a sync must move it.
git -C "$OUTSIDE/work" checkout -q main
echo more > "$OUTSIDE/work/h"
git -C "$OUTSIDE/work" add h && git -C "$OUTSIDE/work" commit -q -m more
git -C "$OUTSIDE/work" push -q origin main
git -C "$OUTSIDE/work" checkout -q feat
# The decoy sits where `<script>/../../..` resolves, and is a valid repo on its own branch —
# i.e. the "primary checkout on a feature branch" case, which is the dangerous one.
mkdir -p "$OUTSIDE/decoy/plugins/soleur/scripts"
git init -q "$OUTSIDE/decoy"
git -C "$OUTSIDE/decoy" config user.email t@t
git -C "$OUTSIDE/decoy" config user.name t
echo decoy > "$OUTSIDE/decoy/d"
git -C "$OUTSIDE/decoy" add d && git -C "$OUTSIDE/decoy" commit -q -m decoy
git -C "$OUTSIDE/decoy" checkout -q -b decoy-branch
cp "$SUT" "$OUTSIDE/decoy/plugins/soleur/scripts/sync-pr-behind.sh"
install_gh "$OUTSIDE/bin" "OPEN BEHIND"
work_before="$(git -C "$OUTSIDE/work" rev-parse HEAD)"
decoy_before="$(git -C "$OUTSIDE/decoy" rev-parse HEAD)"
decoy_branch_before="$(git -C "$OUTSIDE/decoy" rev-parse --abbrev-ref HEAD)"
( cd "$OUTSIDE/work" && PATH="$OUTSIDE/bin:$PATH" bash "$OUTSIDE/decoy/plugins/soleur/scripts/sync-pr-behind.sh" 1 ) >"$OUTSIDE/out" 2>&1
rc=$?
work_after="$(git -C "$OUTSIDE/work" rev-parse HEAD)"
decoy_after="$(git -C "$OUTSIDE/decoy" rev-parse HEAD)"
decoy_branch_after="$(git -C "$OUTSIDE/decoy" rev-parse --abbrev-ref HEAD)"
if [[ "$rc" -eq 0 ]] \
   && [[ "$work_before" != "$work_after" ]] \
   && [[ "$decoy_before" == "$decoy_after" ]] \
   && [[ "$decoy_branch_before" == "$decoy_branch_after" ]]; then
  pass "SUT outside repo: synced the CALLER's worktree, decoy untouched"
else
  fail "SUT outside repo: rc=$rc work_moved=$([[ "$work_before" != "$work_after" ]] && echo yes || echo NO) decoy_moved=$([[ "$decoy_before" != "$decoy_after" ]] && echo YES || echo no) decoy_branch=$decoy_branch_before->$decoy_branch_after out=$(tr '\n' ' ' < "$OUTSIDE/out")"
fi
collect "$OUTSIDE/out" "$OUTSIDE/err"
rm -rf "$OUTSIDE"

# =============================================================================
# --step --fence: ONE attempt, one gh call (#8383, #9454, #9869). This is the path both Phase 7
# fences run, so every exit code the fences dispatch on is pinned here on REAL git.
# `gh` is a stub that records any call: the fenced --step makes exactly ONE, the merge-queue read
# (`gh api graphql`, asked before any merge or push because a push to a queued PR
# dequeues it); the fence already read mergeStateStatus this tick and owns the queue-armed
# decision, so any other call is UNEXPECTED. The flagless --step (any other caller) is refused on an
# armed BEHIND PR of a merge-queue repo: the F rows further down.
# =============================================================================
install_gh_forbidden() {
  local bin="$1" queue="${2:-notqueued}"
  assert_fixture_dir "$bin"
  mkdir -p "$bin"
  install_gql "$bin" "$queue" "${QPR:-1}"
  cat > "$bin/gh" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in "api graphql") $(queue_arm "$queue") ;; esac
echo "\$*" >> "\$(dirname "\$0")/calls"
echo "UNEXPECTED gh call: \$*"
exit 99
EOF
  chmod +x "$bin/gh"
}

# advance_main <dir> <file> <content> — commit on origin/main from a second clone.
advance_main() {
  local d="$1" f="$2" c="$3"
  assert_fixture_dir "$d"
  [[ -d "$d/mainwt" ]] || {
    git clone -q "file://$d/origin.git" "$d/mainwt"
    git -C "$d/mainwt" config maintenance.auto false   # the `ahead` template deletes this clone right after its push
    git -C "$d/mainwt" config user.email t@t
    git -C "$d/mainwt" config user.name t
    git -C "$d/mainwt" checkout -q main
  }
  git -C "$d/mainwt" pull -q --no-tags origin main
  echo "$c" > "$d/mainwt/$f"
  git -C "$d/mainwt" add "$f" && git -C "$d/mainwt" commit -q -m "main-$f"
  git -C "$d/mainwt" push -q origin main
}

# run_step <dir> [extra args…] — runs the FENCE's call (`--step --fence`) from the caller's worktree: the ~40 rows below assert the
# fence path, whose only gh call is the merge-queue read. stdout and stderr are captured SEPARATELY so the stdout-only tagging
# contract is checkable. The flagless call (what any other caller runs) is run_step_bare, below.
run_step() {
  local d="$1"; shift
  assert_fixture_dir "$d"
  ( cd "$d/work" && assert_in_fixture "$d/work" \
      && PATH="$d/bin:$PATH" bash "$d/work/plugins/soleur/scripts/sync-pr-behind.sh" "${QPR:-1}" --step --fence "$@" ) \
    >"$d/out" 2>"$d/err"
}

# run_step_bare <dir> [extra args…] — the FLAGLESS `--step` (#9869): what any caller that is not a Phase 7 fence runs.
# Extra args follow `--step`, so `run_step_bare "$d" --fence` is the fence's own call.
run_step_bare() {
  local d="$1"; shift
  assert_fixture_dir "$d"
  ( cd "$d/work" && assert_in_fixture "$d/work" \
      && PATH="$d/bin:$PATH" bash "$d/work/plugins/soleur/scripts/sync-pr-behind.sh" "${QPR:-1}" --step "$@" ) \
    >"$d/out" 2>"$d/err"
}

no_gh() { ! grep -q 'UNEXPECTED gh call' "$1/out" "$1/err"; }

# --- step success: merge + push, rc 0, no tagged line --------------------------
S_OK="$(mktemp -d "$TMPDIR/sync-step-ok.XXXXXXXX")"
FIXTURES+=("$S_OK")
make_pair_ahead "$S_OK"
install_gh_forbidden "$S_OK/bin"
before="$(git -C "$S_OK/work" rev-parse HEAD)"
run_step "$S_OK"; rc=$?
after="$(git -C "$S_OK/work" rev-parse HEAD)"
remote="$(git -C "$S_OK/work" rev-parse origin/feat)"
if [[ "$rc" -eq 0 && "$before" != "$after" && "$after" == "$remote" ]] \
   && ! grep -q '\[pr-behind-sync\] kind=' "$S_OK/out" && no_gh "$S_OK"; then
  pass "--step success: rc 0, merged, pushed (origin/feat == HEAD), no tagged line, no gh call"
else
  fail "--step success: rc=$rc moved=$([[ "$before" != "$after" ]] && echo yes || echo no) pushed=$([[ "$after" == "$remote" ]] && echo yes || echo no) out=$(tr '\n' ' ' < "$S_OK/out") err=$(tr '\n' ' ' < "$S_OK/err")"
fi
collect "$S_OK/out" "$S_OK/err"
rm -rf "$S_OK"

# --- step conflict: rc 6, kind=merge rc=1 on STDOUT, merge aborted ---------------
S_CF="$(mktemp -d "$TMPDIR/sync-step-conflict.XXXXXXXX")"
FIXTURES+=("$S_CF")
make_pair "$S_CF"
advance_main "$S_CF" f main-side
echo feat-side > "$S_CF/work/f"
git -C "$S_CF/work" commit -q -am feat-side
git -C "$S_CF/work" push -q origin feat
install_gh_forbidden "$S_CF/bin"
before="$(git -C "$S_CF/work" rev-parse HEAD)"
run_step "$S_CF"; rc=$?
if [[ "$rc" -eq 6 ]] \
   && grep -q '^\[pr-behind-sync\] kind=merge rc=1 — ' "$S_CF/out" \
   && grep -qx 'f' "$S_CF/out" \
   && ! grep -q 'pr-behind-sync' "$S_CF/err" \
   && ! git -C "$S_CF/work" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 \
   && [[ -z "$(git -C "$S_CF/work" status --porcelain -- f)" ]] \
   && [[ "$(git -C "$S_CF/work" rev-parse HEAD)" == "$before" ]] && no_gh "$S_CF"; then
  pass "--step conflict: rc 6, kind=merge rc=1 on stdout (not stderr), path named, merge aborted, HEAD unchanged"
else
  fail "--step conflict: rc=$rc out=$(tr '\n' ' ' < "$S_CF/out") err=$(tr '\n' ' ' < "$S_CF/err")"
fi
collect "$S_CF/out" "$S_CF/err"
rm -rf "$S_CF"

# --- step refused: rc 10, nothing aborted, worktree state printed ----------------
# A tracked file with uncommitted edits that main also changes: git refuses to start
# the merge ("would be overwritten") and creates no MERGE_HEAD — the case the old
# script mislabelled "merge conflict" and answered with an --abort of nothing.
S_RF="$(mktemp -d "$TMPDIR/sync-step-refused.XXXXXXXX")"
FIXTURES+=("$S_RF")
make_pair "$S_RF"
advance_main "$S_RF" f main-side
echo uncommitted > "$S_RF/work/f"
for n in $(seq 1 25); do : > "$S_RF/work/untracked-$n"; done
install_gh_forbidden "$S_RF/bin"
run_step "$S_RF"; rc=$?
if [[ "$rc" -eq 10 ]] \
   && grep -q '^\[pr-behind-sync\] kind=merge_refused rc=[0-9]* — ' "$S_RF/out" \
   && grep -q '^ M f$' "$S_RF/out" \
   && ! grep -q 'merge --abort' "$S_RF/out" \
   && [[ "$(cat "$S_RF/work/f")" == "uncommitted" ]] && no_gh "$S_RF"; then
  pass "--step refused: rc 10, kind=merge_refused, status shown, uncommitted edit untouched"
else
  fail "--step refused: rc=$rc out=$(tr '\n' ' ' < "$S_RF/out" | cut -c1-600)"
fi
collect "$S_RF/out" "$S_RF/err"
rm -rf "$S_RF"

# --- step with a merge already in progress: rc 9, staged resolution survives -----
S_IP="$(mktemp -d "$TMPDIR/sync-step-inprog.XXXXXXXX")"
FIXTURES+=("$S_IP")
make_pair "$S_IP"
advance_main "$S_IP" f main-side
echo feat-side > "$S_IP/work/f"
git -C "$S_IP/work" commit -q -am feat-side
git -C "$S_IP/work" fetch -q --no-tags origin main
git -C "$S_IP/work" merge origin/main --no-edit >/dev/null 2>&1
echo resolved > "$S_IP/work/f"
git -C "$S_IP/work" add f
install_gh_forbidden "$S_IP/bin"
run_step "$S_IP"; rc=$?
if [[ "$rc" -eq 9 ]] && grep -q '^\[pr-behind-sync\] kind=merge_in_progress rc=9 — ' "$S_IP/out" \
   && git -C "$S_IP/work" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 \
   && [[ "$(git -C "$S_IP/work" diff --cached --name-only)" == "f" ]] && no_gh "$S_IP"; then
  pass "--step merge-in-progress: rc 9, MERGE_HEAD and staged resolution kept"
else
  fail "--step merge-in-progress: rc=$rc out=$(tr '\n' ' ' < "$S_IP/out")"
fi
collect "$S_IP/out" "$S_IP/err"
rm -rf "$S_IP"

# --- step on a detached HEAD: rc 9, nothing fetched or moved ---------------------
S_DH="$(mktemp -d "$TMPDIR/sync-step-detached.XXXXXXXX")"
FIXTURES+=("$S_DH")
make_pair_ahead "$S_DH"
git -C "$S_DH/work" checkout -q --detach
install_gh_forbidden "$S_DH/bin"
before="$(git -C "$S_DH/work" rev-parse HEAD)"
run_step "$S_DH"; rc=$?
if [[ "$rc" -eq 9 ]] && grep -q '^\[pr-behind-sync\] kind=detached_head rc=9 — ' "$S_DH/out" \
   && [[ "$(git -C "$S_DH/work" rev-parse HEAD)" == "$before" ]] && no_gh "$S_DH"; then
  pass "--step detached HEAD: rc 9, kind=detached_head, HEAD unchanged"
else
  fail "--step detached HEAD: rc=$rc out=$(tr '\n' ' ' < "$S_DH/out")"
fi
collect "$S_DH/out" "$S_DH/err"
rm -rf "$S_DH"

# --- step push rejected: rc 7, local merge commit retained -----------------------
S_PR="$(mktemp -d "$TMPDIR/sync-step-push.XXXXXXXX")"
FIXTURES+=("$S_PR")
make_pair_ahead "$S_PR"
printf '#!/bin/sh\necho "pre-receive: rejected by fixture" >&2\nexit 1\n' > "$S_PR/origin.git/hooks/pre-receive"
chmod +x "$S_PR/origin.git/hooks/pre-receive"
install_gh_forbidden "$S_PR/bin"
before="$(git -C "$S_PR/work" rev-parse HEAD)"
run_step "$S_PR"; rc=$?
parents="$(git -C "$S_PR/work" log -1 --format=%P | wc -w | tr -d ' ')"
if [[ "$rc" -eq 7 ]] && grep -q '^\[pr-behind-sync\] kind=push rc=1 — ' "$S_PR/out" \
   && [[ "$(git -C "$S_PR/work" rev-parse HEAD)" != "$before" && "$parents" -eq 2 ]] && no_gh "$S_PR"; then
  pass "--step push rejected: rc 7, kind=push rc=1, local merge commit retained"
else
  fail "--step push rejected: rc=$rc parents=$parents out=$(tr '\n' ' ' < "$S_PR/out")"
fi
collect "$S_PR/out" "$S_PR/err"
rm -rf "$S_PR"

# --- step with a cherry-pick / revert in progress: rc 9, sequencer file kept -------
for seq in CHERRY_PICK_HEAD REVERT_HEAD; do
  S_SQ="$(mktemp -d "$TMPDIR/sync-step-seq.XXXXXXXX")"
  FIXTURES+=("$S_SQ")
  make_pair_ahead "$S_SQ"
  git -C "$S_SQ/work" rev-parse HEAD > "$S_SQ/work/.git/$seq"
  install_gh_forbidden "$S_SQ/bin"
  before="$(git -C "$S_SQ/work" rev-parse HEAD)"
  run_step "$S_SQ"; rc=$?
  if [[ "$rc" -eq 9 ]] && grep -q '^\[pr-behind-sync\] kind=merge_in_progress rc=9 — ' "$S_SQ/out" \
     && [[ -f "$S_SQ/work/.git/$seq" && "$(git -C "$S_SQ/work" rev-parse HEAD)" == "$before" ]] && no_gh "$S_SQ"; then
    pass "--step $seq in progress: rc 9, kind=merge_in_progress, $seq kept, HEAD unchanged"
  else
    fail "--step $seq in progress: rc=$rc out=$(tr '\n' ' ' < "$S_SQ/out")"
  fi
  collect "$S_SQ/out" "$S_SQ/err"
  rm -rf "$S_SQ"
done

# --- step with the caller's git trace knobs exported: nothing verbose leaks (S1) ----
# git reads GIT_CURL_VERBOSE as on when merely present, and GIT_TRACE* print URLs
# (token-bearing on https remotes) and push the real result lines out of `tail -2`.
S_TR="$(mktemp -d "$TMPDIR/sync-step-trace.XXXXXXXX")"
FIXTURES+=("$S_TR")
make_pair_ahead "$S_TR"
install_gh_forbidden "$S_TR/bin"
( cd "$S_TR/work" && assert_in_fixture "$S_TR/work" \
    && GIT_CURL_VERBOSE=1 GIT_TRACE=1 GIT_TRACE_PACKET=1 GIT_TRACE_CURL=1 GIT_TRACE2=1 \
       PATH="$S_TR/bin:$PATH" bash "$S_TR/work/plugins/soleur/scripts/sync-pr-behind.sh" 1 --step --fence ) \
  >"$S_TR/out" 2>"$S_TR/err"; rc=$?
if [[ "$rc" -eq 0 ]] && ! grep -qE 'trace: |packet: |== Info|=> Send|<= Recv|trace2' "$S_TR/out" "$S_TR/err"; then
  pass "--step under exported GIT_CURL_VERBOSE/GIT_TRACE*: rc 0, no trace/verbose lines"
else
  fail "--step under trace env: rc=$rc leaked=$(grep -hE 'trace: |packet: |== Info|=> Send|<= Recv|trace2' "$S_TR/out" "$S_TR/err" | head -2 | tr '\n' ' ')"
fi
collect "$S_TR/out" "$S_TR/err"
rm -rf "$S_TR"

# --- step when remote.origin.fetch does not map main: fresh main still merged (S2) ---
# A plain `git fetch origin main` leaves origin/main stale here (no configured refspec
# maps it), so the merge is a no-op on old main. `--no-tags` on every fetch is enforced
# by scripts/battery-tag-authorship.test.sh, so no tag is authored here (ADR-207 ledger).
S_RS="$(mktemp -d "$TMPDIR/sync-step-refspec.XXXXXXXX")"
FIXTURES+=("$S_RS")
make_pair "$S_RS"
git -C "$S_RS/work" config remote.origin.fetch '+refs/heads/feat:refs/remotes/origin/feat'
advance_main "$S_RS" h extra
main_tip="$(git -C "$S_RS/mainwt" rev-parse HEAD)"
install_gh_forbidden "$S_RS/bin"
run_step "$S_RS"; rc=$?
if [[ "$rc" -eq 0 ]] && git -C "$S_RS/work" merge-base --is-ancestor "$main_tip" HEAD \
   && no_gh "$S_RS"; then
  pass "--step with an unmapped main refspec: fresh origin/main merged"
else
  fail "--step refspec: rc=$rc has_main_tip=$(git -C "$S_RS/work" merge-base --is-ancestor "$main_tip" HEAD && echo yes || echo NO) out=$(tr '\n' ' ' < "$S_RS/out")"
fi
collect "$S_RS/out" "$S_RS/err"
rm -rf "$S_RS"

# --- step no-op: rc 11, nothing pushed; a retained merge is still pushed later (S3) --
S_NO="$(mktemp -d "$TMPDIR/sync-step-noop.XXXXXXXX")"
FIXTURES+=("$S_NO")
make_pair "$S_NO"
install_gh_forbidden "$S_NO/bin"
before="$(git -C "$S_NO/work" rev-parse HEAD)"
run_step "$S_NO"; rc=$?
if [[ "$rc" -eq 11 ]] && grep -q '^\[pr-behind-sync\] kind=noop rc=11 — ' "$S_NO/out" \
   && ! grep -q 'Everything up-to-date' "$S_NO/out" \
   && [[ "$(git -C "$S_NO/work" rev-parse HEAD)" == "$before" ]] && no_gh "$S_NO"; then
  pass "--step with main already merged: rc 11, kind=noop rc=11, no push"
else
  fail "--step noop: rc=$rc out=$(tr '\n' ' ' < "$S_NO/out")"
fi
collect "$S_NO/out" "$S_NO/err"
# A push rejected once leaves the merge commit local; the next attempt's merge is a
# no-op but HEAD != upstream, so it must push rather than report noop forever.
advance_main "$S_NO" h extra
printf '#!/bin/sh\nexit 1\n' > "$S_NO/origin.git/hooks/pre-receive"; chmod +x "$S_NO/origin.git/hooks/pre-receive"
run_step "$S_NO"; rc1=$?
collect "$S_NO/out" "$S_NO/err"
rm -f "$S_NO/origin.git/hooks/pre-receive"
run_step "$S_NO"; rc2=$?
if [[ "$rc1" -eq 7 && "$rc2" -eq 0 ]] \
   && [[ "$(git -C "$S_NO/work" rev-parse HEAD)" == "$(git -C "$S_NO/work" rev-parse origin/feat)" ]]; then
  pass "--step after a rejected push: retained merge commit pushed on the next attempt (not noop)"
else
  fail "--step retained-merge re-push: first rc=$rc1 (want 7) second rc=$rc2 (want 0) out=$(tr '\n' ' ' < "$S_NO/out")"
fi
collect "$S_NO/out" "$S_NO/err"
rm -rf "$S_NO"

# --- step merge not committed by a pre-merge-commit hook: rc 6, honest message (S6) --
S_HK="$(mktemp -d "$TMPDIR/sync-step-hook.XXXXXXXX")"
FIXTURES+=("$S_HK")
make_pair_ahead "$S_HK"
printf '#!/bin/sh\nexit 1\n' > "$S_HK/work/.git/hooks/pre-merge-commit"; chmod +x "$S_HK/work/.git/hooks/pre-merge-commit"
install_gh_forbidden "$S_HK/bin"
before="$(git -C "$S_HK/work" rev-parse HEAD)"
run_step "$S_HK"; rc=$?
if [[ "$rc" -eq 6 ]] && grep -q '^\[pr-behind-sync\] kind=merge rc=1 — .*merge not committed (hook rejected?)' "$S_HK/out" \
   && ! grep -q 'merge conflict' "$S_HK/out" \
   && ! git -C "$S_HK/work" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 \
   && [[ "$(git -C "$S_HK/work" rev-parse HEAD)" == "$before" ]] && no_gh "$S_HK"; then
  pass "--step hook-rejected merge: rc 6, 'merge not committed (hook rejected?)', aborted, HEAD unchanged"
else
  fail "--step hook-rejected merge: rc=$rc out=$(tr '\n' ' ' < "$S_HK/out")"
fi
collect "$S_HK/out" "$S_HK/err"
rm -rf "$S_HK"

# run_loop <dir> [args…] — the standalone loop, stdout/stderr captured separately.
run_loop() {
  local d="$1"; shift
  assert_fixture_dir "$d"
  ( cd "$d/work" && assert_in_fixture "$d/work" \
      && PATH="$d/bin:$PATH" bash "$d/work/plugins/soleur/scripts/sync-pr-behind.sh" "${QPR:-1}" "$@" ) \
    >"$d/out" 2>"$d/err"
}

# --- standalone: PR head branch != current branch → rc 12, nothing touched (S9) ----
L_WB="$(mktemp -d "$TMPDIR/sync-loop-wrongbranch.XXXXXXXX")"
FIXTURES+=("$L_WB")
make_pair_ahead "$L_WB"
install_gh "$L_WB/bin" "OPEN BEHIND" "OPEN CLEAN" "some-other-branch"
before="$(git -C "$L_WB/work" rev-parse HEAD)"
run_loop "$L_WB"; rc=$?
if [[ "$rc" -eq 12 ]] && grep -q '^\[pr-behind-sync\] kind=wrong_branch rc=12 — ' "$L_WB/out" \
   && ! grep -q 'BEHIND detected' "$L_WB/out" \
   && [[ "$(git -C "$L_WB/work" rev-parse HEAD)" == "$before" ]]; then
  pass "standalone wrong branch: rc 12, kind=wrong_branch, no sync"
else
  fail "standalone wrong branch: rc=$rc out=$(tr '\n' ' ' < "$L_WB/out")"
fi
collect "$L_WB/out" "$L_WB/err"
rm -rf "$L_WB"

# --- standalone: still BEHIND after the attempt budget → rc 8 (T3) -------------------
L_EX="$(mktemp -d "$TMPDIR/sync-loop-exhausted.XXXXXXXX")"
FIXTURES+=("$L_EX")
make_pair_ahead "$L_EX"
install_gh "$L_EX/bin" "OPEN BEHIND" "OPEN BEHIND"
run_loop "$L_EX"; rc=$?
if [[ "$rc" -eq 8 ]] && grep -q '^\[pr-behind-sync\] kind=exhausted rc=8 — BEHIND still present after 1 sync' "$L_EX/out" \
   && grep -q 'auto-sync 1 pushed' "$L_EX/out"; then
  pass "standalone still BEHIND after 1 attempt: rc 8, kind=exhausted"
else
  fail "standalone exhausted: rc=$rc out=$(tr '\n' ' ' < "$L_EX/out")"
fi
collect "$L_EX/out" "$L_EX/err"
rm -rf "$L_EX"

# --- standalone: gh fails → rc 4, kind=gh on stdout (T3) ----------------------------
L_GH="$(mktemp -d "$TMPDIR/sync-loop-ghfail.XXXXXXXX")"
FIXTURES+=("$L_GH")
make_pair "$L_GH"
install_gh "$L_GH/bin" "OPEN BEHIND" "OPEN BEHIND" feat fail
run_loop "$L_GH"; rc=$?
if [[ "$rc" -eq 4 ]] && grep -q '^\[pr-behind-sync\] kind=gh rc=1 — gh pr view failed' "$L_GH/out"; then
  pass "standalone gh failure: rc 4, kind=gh rc=1 on stdout"
else
  fail "standalone gh failure: rc=$rc out=$(tr '\n' ' ' < "$L_GH/out") err=$(tr '\n' ' ' < "$L_GH/err")"
fi
collect "$L_GH/out" "$L_GH/err"
rm -rf "$L_GH"

# =============================================================================
# Merge queue (#9454). Under the queue a PR can be OPEN and BEHIND while it sits in the
# queue, and a push of an `update-branch` merge to a queued PR DEQUEUES it. So both
# paths ask GitHub (`gh api graphql … isInMergeQueue mergeQueueEntry`) before any merge
# or push: queued → kind=queued rc=0, exit 0, nothing merged or pushed; a failed read is
# kind=gh (rc 4), never "not queued".
# =============================================================================
# queue_case <label> <mode: step|loop> <queue-mode> <want-rc> <want-kind-line-regex> <want-moved: yes|no> [want-reads=1]
# Prints the case dir via QCASE_DIR (left in place for the caller; the caller removes it).
queue_case() {
  local label="$1" mode="$2" qmode="$3" want_rc="$4" want_re="$5" want_moved="$6" want_reads="${7:-1}" d rc before after remote_before remote_after moved pushed_line reads
  d="$(mktemp -d "$TMPDIR/sync-queue.XXXXXXXX")"
  FIXTURES+=("$d")
  make_pair_ahead "$d"
  export QPR="$QUEUE_PR"
  if [[ "$mode" == step ]]; then install_gh_forbidden "$d/bin" "$qmode"; else install_gh "$d/bin" "OPEN BEHIND" "OPEN CLEAN" feat ok "$qmode"; fi
  before="$(git -C "$d/work" rev-parse HEAD)"
  remote_before="$(git -C "$d/work" ls-remote --heads origin feat | cut -f1)"
  if [[ "$mode" == step ]]; then run_step "$d"; rc=$?; else run_loop "$d"; rc=$?; fi
  unset QPR
  after="$(git -C "$d/work" rev-parse HEAD)"
  remote_after="$(git -C "$d/work" ls-remote --heads origin feat | cut -f1)"
  moved=no; [[ "$before" != "$after" || "$remote_before" != "$remote_after" ]] && moved=yes
  pushed_line=no; grep -q 'auto-sync [0-9]* pushed' "$d/out" && pushed_line=yes
  reads="$(cat "$d/bin/gql-count" 2>/dev/null || echo 0)"
  # The QUERY (not the recorded argv, which also carries the jq text) must name both queue
  # fields; every read must carry the PR number under test.
  if [[ "$rc" -eq "$want_rc" && "$moved" == "$want_moved" && ( "$pushed_line" == no || "$want_moved" == yes ) ]] \
     && { [[ -z "$want_re" ]] || grep -qE "$want_re" "$d/out"; } && no_gh "$d" \
     && ! grep -q 'pr-behind-sync' "$d/err" && [[ "$reads" == "$want_reads" ]] \
     && grep -q 'isInMergeQueue' "$d/bin/gql-query" && grep -q 'mergeQueueEntry' "$d/bin/gql-query" \
     && [[ "$(sort -u "$d/bin/gql-number")" == "$QUEUE_PR" ]]; then
    pass "$label: rc $rc, HEAD/origin moved=$moved, $reads queue read(s) with PR $QUEUE_PR"
  else
    fail "$label: rc=$rc (want $want_rc) moved=$moved (want $want_moved) pushed_line=$pushed_line reads=$reads (want $want_reads) numbers=$(sort -u "$d/bin/gql-number" 2>/dev/null | tr '\n' ',') out=$(tr '\n' ' ' < "$d/out" | cut -c1-400) err=$(tr '\n' ' ' < "$d/err" | cut -c1-200)"
  fi
  collect "$d/out" "$d/err"
  QCASE_DIR="$d"
}
queue_done() { rm -rf "$QCASE_DIR"; }

# BEHIND main moved, but the PR is queued: --step must skip with exit 11 (the fences' uncounted
# sync_noop arm — exit 0 would be counted as a pushed sync), tag kind=queued rc=11.
queue_case "--step queued PR" step queued 11 '^\[pr-behind-sync\] kind=queued rc=11 — .*merge queue' no; queue_done
# The same for the standalone loop (and it must not print the `pushed` sentinel).
queue_case "standalone queued PR" loop queued 0 '^\[pr-behind-sync\] kind=queued rc=0 — .*merge queue' no; queue_done
# An entry with no isInMergeQueue in the answer is still queued (the verdict reads both).
queue_case "--step queued by mergeQueueEntry alone" step entryonly 11 '^\[pr-behind-sync\] kind=queued rc=11 — ' no; queue_done
# A queue read that errors is NOT "not queued": non-zero kind=gh, still nothing pushed, and
# the read was RETRIED once (2 reads) before giving up.
GHRE='^\[pr-behind-sync\] kind=gh rc=[0-9]+ — .*merge queue'
queue_case "--step queue read fails" step gqlfail 4 "$GHRE" no 2; queue_done
queue_case "standalone queue read fails" loop gqlfail 4 "$GHRE" no 2; queue_done
# rc 0 with no output, a non-JSON body, a null PR, data:null and a PR object without the queue
# fields are all unreadable answers — never "not queued".
queue_case "--step queue read empty" step empty 4 "$GHRE" no 2; queue_done
queue_case "--step queue body not JSON" step notjson 4 "$GHRE" no 2; queue_done
queue_case "--step queue pullRequest null" step prnull 4 "$GHRE" no 2; queue_done
queue_case "--step queue data null" step datanull 4 "$GHRE" no 2; queue_done
queue_case "--step queue PR without queue fields" step shapeless 4 "$GHRE" no 2; queue_done
# Control: the queue read answering "not queued" (armed, never queued) still syncs (merge + push, rc 0).
queue_case "--step not queued control" step notqueued 0 '' yes; queue_done
queue_case "standalone not queued control" loop notqueued 0 '' yes 1; queue_done
# A TRANSIENT failure (one 5xx) must not stop the poll: the retry succeeds and the sync runs.
queue_case "--step transient read failure is retried" step flaky 0 '' yes 2; queue_done
# A hung read is killed by the helper's timeout (stub sleeps 8s; budget 1s x 2 attempts), fail-closed.
export PR_QUEUE_TIMEOUT=1
t0=$SECONDS
queue_case "--step queue read hangs" step hang 4 '^\[pr-behind-sync\] kind=gh rc=[0-9]+ — .*cause=timeout' no 2; queue_done
t_hang=$((SECONDS - t0))
unset PR_QUEUE_TIMEOUT
if [[ "$t_hang" -le 6 ]]; then pass "hung queue read bounded by the timeout wrapper (${t_hang}s, stub sleeps 8s per attempt)"; else fail "hung queue read took ${t_hang}s (> 6s): the timeout wrapper is not in effect"; fi

# --- dequeue (#9454): seen queued, later OPEN + out of the queue + auto-merge disarmed ------
# dq_run <dir> <queue-mode> — one --step tick against the dir's persistent stub and worktree.
dq_run() { printf '%s\n' "$2" > "$1/bin/gql-mode"; QPR="$QUEUE_PR" run_step "$1"; DQ_RC=$?; collect "$1/out" "$1/err"; }
DQ="$(mktemp -d "$TMPDIR/sync-dequeue.XXXXXXXX")"; FIXTURES+=("$DQ")
make_pair_ahead "$DQ"
QPR="$QUEUE_PR" install_gh_forbidden "$DQ/bin" notqueued
dq_head="$(git -C "$DQ/work" rev-parse HEAD)"; dq_remote="$(git -C "$DQ/work" ls-remote --heads origin feat | cut -f1)"
dq_unmoved() { [[ "$(git -C "$DQ/work" rev-parse HEAD)" == "$dq_head" && "$(git -C "$DQ/work" ls-remote --heads origin feat | cut -f1)" == "$dq_remote" ]]; }
# tick 0: never queued, auto-merge disarmed → NOT a dequeue (no marker); syncs as before. (Run on a
# throwaway copy of the state: the sync would move HEAD, so assert on the rc and the absence of kind=dequeued.)
DQ0="$(mktemp -d "$TMPDIR/sync-dequeue0.XXXXXXXX")"; FIXTURES+=("$DQ0")
make_pair_ahead "$DQ0"; QPR="$QUEUE_PR" install_gh_forbidden "$DQ0/bin" dequeued
dq_run "$DQ0" dequeued
if [[ "$DQ_RC" -eq 0 ]] && ! grep -q 'kind=dequeued' "$DQ0/out"; then pass "dequeue: a disarmed, never-queued BEHIND PR is not a dequeue — synced as before (no marker)"; else fail "dequeue control: rc=$DQ_RC out=$(tr '\n' ' ' < "$DQ0/out")"; fi
rm -rf "$DQ0"
# tick 1: queued → skip (exit 11) and leave the marker
dq_run "$DQ" queued
if [[ "$DQ_RC" -eq 11 ]] && grep -q 'kind=queued rc=11' "$DQ/out" && dq_unmoved && [[ -f "$DQ/work/.git/pr-queue-seen-$QUEUE_PR" ]]; then
  pass "dequeue tick 1: queued → rc 11, nothing pushed, marker left in the git dir"
else fail "dequeue tick 1: rc=$DQ_RC marker=$([[ -f "$DQ/work/.git/pr-queue-seen-$QUEUE_PR" ]] && echo yes || echo NO) out=$(tr '\n' ' ' < "$DQ/out")"; fi
# tick 2: left the queue, auto-merge disarmed → kind=dequeued rc 13, the recovery on the line, nothing pushed
dq_run "$DQ" dequeued
if [[ "$DQ_RC" -eq 13 ]] && grep -q '^\[pr-behind-sync\] kind=dequeued rc=13 — ' "$DQ/out" \
   && grep -q 'gh run list --event merge_group --limit 100' "$DQ/out" && grep -q "gh-readonly-queue/main/pr-$QUEUE_PR-" "$DQ/out" \
   && grep -q 'review-evidence-comment.md#arm-check' "$DQ/out" && dq_unmoved && [[ ! -e "$DQ/work/.git/pr-queue-seen-$QUEUE_PR" ]]; then
  pass "dequeue tick 2: queued → out of the queue + disarmed → kind=dequeued rc=13 with the recovery, nothing pushed, marker cleared"
else fail "dequeue tick 2: rc=$DQ_RC out=$(tr '\n' ' ' < "$DQ/out" | cut -c1-300)"; fi
# tick 3: the marker is consumed — a re-run does not report the same dequeue again, it syncs (no stuck loop)
dq_run "$DQ" dequeued
if [[ "$DQ_RC" -eq 0 ]] && ! grep -q 'kind=dequeued' "$DQ/out"; then pass "dequeue tick 3: marker consumed — the next tick syncs instead of re-reporting"; else fail "dequeue tick 3: rc=$DQ_RC out=$(tr '\n' ' ' < "$DQ/out")"; fi
rm -rf "$DQ"
# E1: queued, then out of the queue with auto-merge STILL armed (an armed PR after a failed merge_group run is
# normal, measured 2026-10-05 in #9482, and a marker means it WAS queued): after the confirming re-read this is a dequeue, no longer "a push
# dequeued it and it re-enqueues itself" (that reading survives only with neither a marker nor a removal event).
dq_pair() {  # <name> <mode-after-queued> → leaves DQ set to a fresh dir after the queued tick
  DQ="$(mktemp -d "$TMPDIR/sync-dequeue-$1.XXXXXXXX")"; FIXTURES+=("$DQ")
  make_pair_ahead "$DQ"; QPR="$QUEUE_PR" install_gh_forbidden "$DQ/bin" queued
  dq_head="$(git -C "$DQ/work" rev-parse HEAD)"; dq_remote="$(git -C "$DQ/work" ls-remote --heads origin feat | cut -f1)"
  dq_run "$DQ" queued; dq_run "$DQ" "$2"
}
dq_pair armed notqueued
# The marker-only reason is pinned up to its closing paren: a queue_gate read that keeps the trailing ` pos=` token in
# its removal field would print `removal reason: none pos=-` here instead.
if [[ "$DQ_RC" -eq 13 ]] && grep -q '^\[pr-behind-sync\] kind=dequeued rc=13 — ' "$DQ/out" && grep -q 'seen in the queue earlier, no removal event read)' "$DQ/out" && dq_unmoved; then pass "dequeue: marker + out of the queue + auto-merge still armed -> kind=dequeued rc=13 (no longer synced and pushed)"; else fail "dequeue armed: rc=$DQ_RC out=$(tr '\n' ' ' < "$DQ/out")"; fi
rm -rf "$DQ"
dq_pair merged merged
if [[ "$DQ_RC" -eq 11 ]] && grep -q 'kind=noop rc=11 — .*MERGED' "$DQ/out" && ! grep -q 'kind=dequeued' "$DQ/out"; then pass "dequeue: left the queue by MERGING → rc 11 noop, never kind=dequeued"; else fail "dequeue merged: rc=$DQ_RC out=$(tr '\n' ' ' < "$DQ/out")"; fi
[[ ! -e "$DQ/work/.git/pr-queue-seen-$QUEUE_PR" ]] && pass "dequeue: a stale marker on a MERGED PR is cleared" || fail "dequeue: stale marker survived a MERGED read"
rm -rf "$DQ"
# E5: queued again (a stale marker from the earlier sighting): the verdict is queued, never dequeued; the marker stays for the next read.
dq_pair queuedagain queued
if [[ "$DQ_RC" -eq 11 ]] && grep -q 'kind=queued rc=11' "$DQ/out" && ! grep -q 'kind=dequeued' "$DQ/out" && [[ -f "$DQ/work/.git/pr-queue-seen-$QUEUE_PR" ]]; then pass "dequeue: a stale marker + queued again -> kind=queued, silently kept"; else fail "dequeue queued-again: rc=$DQ_RC out=$(tr '\n' ' ' < "$DQ/out")"; fi
rm -rf "$DQ"
# The instant the queue's own merge lands (not queued + OPEN, about to read MERGED): the confirming re-read sees MERGED -> noop, NOT a dequeue.
dq_pair landing landing
if [[ "$DQ_RC" -eq 11 ]] && grep -q 'kind=noop rc=11 — .*MERGED' "$DQ/out" && ! grep -q 'kind=dequeued' "$DQ/out" && dq_unmoved; then pass "dequeue: OPEN-then-MERGED across the confirming re-read is never reported as a dequeue"; else fail "dequeue landing race: rc=$DQ_RC out=$(tr '\n' ' ' < "$DQ/out")"; fi
rm -rf "$DQ"

# E1: a removal event alone (NO marker: never seen queued, or seen on a tick that read CLEAN/BLOCKED) is a dequeue —
# armed or not — with the removal reason on the line; a CURRENT event only (re-armed / fixed-and-pushed are not).
dq_removal() {  # <name> <mode> <want-rc> <want-regex> [forbid-regex]
  local name="$1" mode="$2" want_rc="$3" want_re="$4" forbid="${5:-}"
  DQ="$(mktemp -d "$TMPDIR/sync-dequeue-$name.XXXXXXXX")"; FIXTURES+=("$DQ")
  make_pair_ahead "$DQ"; QPR="$QUEUE_PR" install_gh_forbidden "$DQ/bin" "$mode"
  dq_head="$(git -C "$DQ/work" rev-parse HEAD)"; dq_remote="$(git -C "$DQ/work" ls-remote --heads origin feat | cut -f1)"
  dq_run "$DQ" "$mode"
  if [[ "$DQ_RC" -eq "$want_rc" ]] && grep -qE "$want_re" "$DQ/out" && { [[ -z "$forbid" ]] || ! grep -qE "$forbid" "$DQ/out"; }; then
    pass "removal event ($name): rc $DQ_RC, $(printf '%s' "$want_re" | cut -c1-70)"
  else fail "removal event ($name): rc=$DQ_RC (want $want_rc) out=$(tr '\n' ' ' < "$DQ/out" | cut -c1-300)"; fi
}
dq_removal armed-never-queued removed 13 'kind=dequeued rc=13 — .*removal reason: checks_timed_out\)' ; dq_unmoved && pass "removal event (armed): nothing merged or pushed" || fail "removal event (armed): the branch moved"
[[ "$(cat "$DQ/bin/gql-count")" -eq 2 ]] && pass "removal event: re-read once before reporting (2 reads)" || fail "removal event: reads=$(cat "$DQ/bin/gql-count") (want 2)"
grep -q 'merge-queue-dequeue.md' "$DQ/out" && pass "dequeued line carries the recovery pointer" || fail "dequeued line lost the recovery pointer"
rm -rf "$DQ"
dq_removal disarmed-never-queued removed_disarmed 13 'kind=dequeued rc=13 — .*removal reason: checks_timed_out\)'; rm -rf "$DQ"
dq_removal rearmed-after-removal rearmed 0 '' 'kind=dequeued'; rm -rf "$DQ"
dq_removal fixed-and-pushed-after-removal removed_pushed 0 '' 'kind=dequeued'; rm -rf "$DQ"

# --- --queue-state: the shared read the pre-merge hook and monitor-pr-checks.sh call ---------
# Read-only (no git, no worktree): runs from a directory that is NOT a repository, against the same
# raw-GraphQL stub, and prints `<verdict> <state> <auto-merge>`; a failed read is kind=gh, exit 4,
# with the cause class (timeout | gh_error | unparseable) — never a verdict.
qs_run() {  # <qmode> [env…] → QS_RC, output in $QSD/out
  QSD="$(mktemp -d "$TMPDIR/sync-qs.XXXXXXXX")"; FIXTURES+=("$QSD")
  local qm="$1"; shift
  QPR="$QUEUE_PR" install_gh_forbidden "$QSD/bin" "$qm"
  ( cd "$QSD" && env GIT_CEILING_DIRECTORIES="$(dirname "$QSD")" "$@" PATH="$QSD/bin:$PATH" bash "${QW_SUT:-$SUT}" "$QUEUE_PR" --queue-state ) >"$QSD/out" 2>"$QSD/err"
  QS_RC=$?; collect "$QSD/out" "$QSD/err"
}
qs_check() {  # <label> <qmode> <want-rc> <want-stdout-regex> [env…]
  local label="$1" qm="$2" want_rc="$3" want_re="$4"; shift 4
  qs_run "$qm" "$@"
  if [[ "$QS_RC" -eq "$want_rc" ]] && grep -qE "$want_re" "$QSD/out" && [[ ! -s "$QSD/err" ]] \
     && [[ "$(sort -u "$QSD/bin/gql-number")" == "$QUEUE_PR" ]] && grep -q 'isInMergeQueue' "$QSD/bin/gql-query" \
     && { [[ -z "${QS_CALLS_RE:-}" ]] || grep -qE -e "$QS_CALLS_RE" "$QSD/bin/gql-calls"; } \
     && { [[ -z "${QS_READS:-}" ]] || [[ "$(cat "$QSD/bin/gql-count" 2>/dev/null || echo 0)" == "$QS_READS" ]]; }; then
    pass "--queue-state $label: rc $QS_RC, stdout matches $want_re, stderr empty, PR $QUEUE_PR queried"
  else
    fail "--queue-state $label: rc=$QS_RC out=$(tr '\n' ' ' < "$QSD/out") err=$(tr '\n' ' ' < "$QSD/err")"
  fi
  rm -rf "$QSD"
}
qs_check "queued" queued 0 '^queued OPEN armed removal=none pos=3$'
qs_check "not queued, armed" notqueued 0 '^not_queued OPEN armed removal=none pos=-$'
qs_check "dequeued shape (auto-merge disarmed, no removal event, never seen queued)" dequeued 0 '^not_queued OPEN disarmed removal=none pos=-$'
qs_check "merged" merged 0 '^not_queued MERGED disarmed removal=none pos=-$'
qs_check "entry only" entryonly 0 '^queued OPEN armed removal=none pos=1$'
# #11789: a PR in the merge queue reads autoMergeRequest=null (the queue owns the merge), so the armed
# field gated on autoMergeRequest alone false-reported "disarmed". Queued + null is ARMED (the queue
# merges it); not-queued + null stays disarmed; a malformed answer is unknown, never a disarmed verdict.
# A position that is not a number (the schema says Int) is never echoed. queued_strpos is the case only the type gate closes: a
# one-line string would ride onto the [ship.phase7.queued] line (queue_state_read already cuts a value at its first newline, so
# queued_badpos pins the numeric prefix "3" of a multi-line string, not the forged line).
qs_check "queued with a non-numeric one-line position prints pos=-" queued_strpos 0 '^queued OPEN armed removal=none pos=-$'
qs_check "queued with a multi-line string position prints pos=-" queued_badpos 0 '^queued OPEN armed removal=none pos=-$'
qs_check "queued + autoMergeRequest null: armed, never disarmed" queued_null 0 '^queued OPEN armed removal=none pos=3$'
qs_check "queued by mergeQueueEntry alone + autoMergeRequest null: armed, never disarmed" entryonly_null 0 '^queued OPEN armed removal=none pos=1$'
qs_check "not queued + autoMergeRequest null: still disarmed" dequeued 0 '^not_queued OPEN disarmed removal=none pos=-$'
qs_check "no queue fields + autoMergeRequest null: unknown (kind=gh), never a disarmed verdict" noqueue_null 4 'kind=gh rc=4 — .*cause=unparseable'
qs_check "read fails" gqlfail 4 'kind=gh rc=4 — .*cause=gh_error'
qs_check "unparseable" shapeless 4 'kind=gh rc=4 — .*cause=unparseable'
# E5: --queue-state alone gets the SAME retry as the --step path (the --help text says so): the default is
# two attempts, so one transient failure is ridden out; PR_QUEUE_ATTEMPTS=1 opts out; a persistent failure is 2 reads.
qs_check "default attempts ride out one transient failure" flaky 0 '^not_queued OPEN armed removal=none pos=-$'
qs_check "PR_QUEUE_ATTEMPTS=1: one transient failure is a failure" flaky 4 'kind=gh rc=4 — .*cause=gh_error' PR_QUEUE_ATTEMPTS=1
QS_READS=2 qs_check "a persistent failure is read twice (one retry), then kind=gh" gqlfail 4 'kind=gh rc=4 — .*cause=gh_error'
QS_CALLS_RE='-F owner=acme -F name=widgets -F number=4242' qs_check "PR_QUEUE_REPO is passed as owner/name" notqueued 0 '^not_queued OPEN armed removal=none pos=-$' PR_QUEUE_REPO=acme/widgets
QS_CALLS_RE='-F owner=\{owner\} -F name=\{repo\} -F number=4242' qs_check "no PR_QUEUE_REPO: gh fills {owner}/{repo} from the cwd repo" notqueued 0 '^not_queued OPEN armed removal=none pos=-$'
qs_check "timeout is reported as cause=timeout" hang 4 'cause=timeout' PR_QUEUE_TIMEOUT=1
# E1: a removal event is read by the SAME query (timelineItems REMOVED_FROM_MERGE_QUEUE_EVENT) and surfaces the reason;
# a PR that is out of the queue, OPEN, with a CURRENT removal event is `dequeued` whether or not auto-merge is armed and
# whether or not it was ever seen queued (no marker: this runs outside a worktree).
qs_check "removal event, auto-merge still armed, never seen queued -> dequeued with the reason" removed 0 '^dequeued OPEN armed removal=checks_timed_out pos=-$'
qs_check "removal event, auto-merge disarmed -> dequeued with the reason" removed_disarmed 0 '^dequeued OPEN disarmed removal=checks_timed_out pos=-$'
qs_check "a removal event OLDER than the re-arm is not current: no dequeue" rearmed 0 '^not_queued OPEN armed removal=none pos=-$'
qs_check "a removal event OLDER than the head commit (a fix was pushed since) is not current: no dequeue" removed_pushed 0 '^not_queued OPEN armed removal=none pos=-$'
QS_READS=2 qs_check "a dequeue candidate is re-read once before it is reported" removed 0 '^dequeued '
# The query itself selects the timeline and the head commit date (the removal verdict needs both).
qs_run removed
if grep -q 'timelineItems' "$QSD/bin/gql-query" && grep -q 'REMOVED_FROM_MERGE_QUEUE_EVENT' "$QSD/bin/gql-query" && grep -q 'RemovedFromMergeQueueEvent' "$QSD/bin/gql-query" \
   && grep -q 'committedDate' "$QSD/bin/gql-query" && grep -q 'enabledAt' "$QSD/bin/gql-query"; then
  pass "--queue-state query selects timelineItems(REMOVED_FROM_MERGE_QUEUE_EVENT), the removal reason/createdAt, enabledAt and the head committedDate"
else fail "--queue-state query lacks a removal-verdict field: $(tr '\n' ' ' < "$QSD/bin/gql-query" | cut -c1-300)"; fi
rm -rf "$QSD"
# The query asks for the TOP-LEVEL `state` and `autoMergeRequest` (the stub keeps only fields the query names, so a query
# that dropped them would read `-` and every MERGED/disarmed row above would go red; this row names the contract).
qs_run notqueued
if sed -E 's/\{[^{}]*\}//g' "$QSD/bin/gql-query" | grep -cE >/dev/null '(^|[^A-Za-z_])state([^A-Za-z_]|$)' && grep -q 'autoMergeRequest' "$QSD/bin/gql-query"; then
  pass "--queue-state query names the top-level state and autoMergeRequest"
else fail "--queue-state query lost state/autoMergeRequest"; fi
rm -rf "$QSD"
# The stub itself (no SUT): a query whose `mergeQueueEntry { … }` lacks `position` gets an entry without it, one that names
# it gets 3 — so the `pos=3` rows above can only pass on a SUT whose query selects the position (the mock gap is closed).
QSD="$(mktemp -d "$TMPDIR/sync-qpos.XXXXXXXX")"; FIXTURES+=("$QSD"); install_gql "$QSD/bin" queued "$QUEUE_PR"
qpos_stub() { bash "$QSD/bin/gql-stub" api graphql -F number="$QUEUE_PR" -f query="query { repository { pullRequest(number: \$number) { isInMergeQueue mergeQueueEntry { $1 } state } } }" --jq '.data.repository.pullRequest.mergeQueueEntry.position // "absent"' 2>&1; }
qp_without="$(qpos_stub state)"; qp_with="$(qpos_stub 'state position')"
if [[ "$qp_without" == absent && "$qp_with" == 3 ]]; then pass "gql-stub: mergeQueueEntry.position is served only to a query that selects it (absent / 3)"
else fail "gql-stub position gate: without=$qp_without with=$qp_with (want absent / 3)"; fi
unset -f qpos_stub; rm -rf "$QSD"

# --- E1/E5 on a REAL worktree: marker + removal rules, stale markers, per-worktree scope -----------------------
# qd_tick <dir> <mode> — one --queue-state call from the dir's worktree (the marker lives in its git dir).
qd_tick() { printf '%s\n' "$2" > "$1/bin/gql-mode"; ( cd "$1/work" && assert_in_fixture "$1/work" && PATH="$1/bin:$PATH" bash "$SUT" "$QUEUE_PR" --queue-state ) >"$1/out" 2>"$1/err"; QD_RC=$?; collect "$1/out" "$1/err"; }
QD="$(mktemp -d "$TMPDIR/sync-qd.XXXXXXXX")"; FIXTURES+=("$QD")
make_pair "$QD"; QPR="$QUEUE_PR" install_gh_forbidden "$QD/bin" notqueued
# a stale marker (a PR seen queued, then MERGED) must not produce a dequeue verdict, and is cleared by the --step path
touch "$QD/work/.git/pr-queue-seen-$QUEUE_PR"
qd_tick "$QD" merged
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "not_queued MERGED disarmed removal=none pos=-" ]]; then pass "--queue-state: a stale marker on a MERGED PR is not a dequeue"; else fail "--queue-state stale marker + merged: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out")"; fi
# a marker + the PR OPEN and out of the queue = dequeued even with auto-merge armed and no removal event (it was seen queued).
# The REPORT is the consumption (D1): the marker alone must not re-report the same PR on every later read, or a PR
# the agent fixed and re-armed (CI still running, not queued yet) would be reported dequeued again and the poll stopped again.
QD_MARKER="$QD/work/.git/pr-queue-seen-$QUEUE_PR"
qd_tick "$QD" notqueued
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "dequeued OPEN armed removal=none pos=-" ]]; then pass "--queue-state: marker present, OPEN, out of the queue -> dequeued"; else fail "--queue-state marker + not queued: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out")"; fi
[[ ! -e "$QD_MARKER" ]] && pass "--queue-state: printing dequeued consumes the marker (the report is the consumption)" || fail "--queue-state printed dequeued but left the marker"
qd_tick "$QD" notqueued
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "not_queued OPEN armed removal=none pos=-" ]]; then pass "--queue-state: the SAME PR is not reported dequeued a second time (re-armed after the fix: not queued yet)"; else fail "--queue-state second read after the report: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out")"; fi
# a CURRENT removal event needs no marker; a stale marker beside it is consumed by the same report, and a re-arm afterwards
# (enabledAt newer than the removal) reads not_queued: the removal event stops matching.
touch "$QD_MARKER"
qd_tick "$QD" removed
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "dequeued OPEN armed removal=checks_timed_out pos=-" && ! -e "$QD_MARKER" ]]; then pass "--queue-state: marker + current removal event -> dequeued with the reason, marker consumed"; else fail "--queue-state marker + removal: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out") marker=$([[ -e "$QD_MARKER" ]] && echo present || echo gone)"; fi
qd_tick "$QD" removed
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "dequeued OPEN armed removal=checks_timed_out pos=-" ]]; then pass "--queue-state: a CURRENT removal event is reported on every read with no marker (the event, not the marker, carries it)"; else fail "--queue-state removal without marker: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out")"; fi
qd_tick "$QD" rearmed
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "not_queued OPEN armed removal=none pos=-" ]]; then pass "--queue-state: re-armed after the removal (enabledAt newer than the event) -> not_queued, no second dequeue"; else fail "--queue-state re-armed after removal: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out")"; fi
touch "$QD_MARKER"
qd_tick "$QD" rearmed
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "dequeued OPEN armed removal=none pos=-" && ! -e "$QD_MARKER" ]]; then pass "--queue-state: a marker beside a re-armed PR is reported once (removal=none) and consumed"; else fail "--queue-state marker + rearmed: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out")"; fi
# a NON-dequeued verdict never consumes the marker: MERGED (cleared by --step), the landing race, and queued all leave it.
touch "$QD_MARKER"
qd_tick "$QD" merged
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "not_queued MERGED disarmed removal=none pos=-" && -f "$QD_MARKER" ]]; then pass "--queue-state: a MERGED read is not a report, so the marker is kept"; else fail "--queue-state merged consumed the marker or misreported: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out")"; fi
# the queue's own merge landing between the two reads (not queued + OPEN, then MERGED) is NEVER a dequeue
rm -f "$QD/bin/gql-landed" "$QD/bin/gql-count"; qd_tick "$QD" landing
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "not_queued MERGED disarmed removal=none pos=-" && "$(cat "$QD/bin/gql-count")" -ge 2 && -f "$QD_MARKER" ]]; then
  pass "--queue-state: marker + OPEN-then-MERGED across the confirming re-read is not reported as a dequeue (marker kept)"
else fail "--queue-state landing race: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out") reads=$(cat "$QD/bin/gql-count")"; fi
# queued again: the marker does not matter, the verdict is queued, and it is not consumed
qd_tick "$QD" queued
if [[ "$QD_RC" -eq 0 && "$(cat "$QD/out")" == "queued OPEN armed removal=none pos=3" && -f "$QD_MARKER" ]]; then pass "--queue-state: a stale marker on a PR that is queued again reads queued (marker kept)"; else fail "--queue-state stale marker + queued: rc=$QD_RC out=$(tr '\n' ' ' < "$QD/out")"; fi
# MUTATION ROWS (the consume-on-report rows above are only worth what they fail on): each mutant of the SUT must turn the
# scenario below red, and the control (the real SUT) must be green. The mutant is asserted to DIFFER from the SUT, so a
# sed/replace that silently matched nothing cannot read as a caught mutant.
consume_scenario() {  # <sut-path> → 0 iff: first read dequeued + marker gone, second read not_queued, queued/MERGED keep the marker
  local sut="$1" d ok=0 o1 o2 o3 o4
  d="$(mktemp -d "$TMPDIR/sync-consume.XXXXXXXX")"; FIXTURES+=("$d")
  make_pair "$d"; QPR="$QUEUE_PR" install_gh_forbidden "$d/bin" notqueued
  assert_fixture_dir "$d"
  local m="$d/work/.git/pr-queue-seen-$QUEUE_PR"
  one() { printf '%s\n' "$1" > "$d/bin/gql-mode"; ( cd "$d/work" && PATH="$d/bin:$PATH" bash "$sut" "$QUEUE_PR" --queue-state 2>/dev/null ); }
  touch "$m"
  o1="$(one notqueued)"; [[ -e "$m" ]] && ok=1
  o2="$(one notqueued)"
  touch "$m"; o3="$(one queued)"; [[ -e "$m" ]] || ok=1
  o4="$(one merged)"; [[ -e "$m" ]] || ok=1
  [[ "$o1" == "dequeued OPEN armed removal=none pos=-" && "$o2" == "not_queued OPEN armed removal=none pos=-" \
     && "$o3" == "queued OPEN armed removal=none pos=3" && "$o4" == "not_queued MERGED disarmed removal=none pos=-" && "$ok" -eq 0 ]]
  local rc=$?
  unset -f one
  rm -rf "$d"
  return "$rc"
}
if consume_scenario "$SUT"; then pass "mutation control: the real SUT satisfies the consume-on-report scenario"; else fail "mutation control: the real SUT fails the consume-on-report scenario"; fi
SUT_SRC="$(cat "$SUT")"
consume_mutant() {  # <label> <old> <new>
  local label="$1" old="$2" new="$3" md mut
  [[ "$SUT_SRC" == *"$old"* ]] || { fail "mutation '$label': the anchor text is absent from the SUT, so the mutant would not differ (fix the row)"; return; }
  md="$(mktemp -d "$TMPDIR/sync-mutant.XXXXXXXX")"; FIXTURES+=("$md"); assert_fixture_dir "$md"
  mut="$md/sync-pr-behind.sh"; printf '%s\n' "${SUT_SRC/"$old"/"$new"}" > "$mut"
  if cmp -s "$mut" "$SUT"; then fail "mutation '$label': the mutant equals the SUT"; rm -rf "$md"; return; fi
  if consume_scenario "$mut"; then fail "mutation '$label' SURVIVED: the consume-on-report scenario stayed green"; else pass "mutation '$label' caught by the consume-on-report scenario"; fi
  rm -rf "$md"
}
consume_mutant "not consuming (the marker survives the dequeued report)" $'      [[ -z "$qs_marker" ]] || rm -f "$qs_marker"   # consume-on-report\n' ''
consume_mutant "consuming on a non-dequeued verdict" $'    if dq_candidate "$qs_marker"; then\n' $'    [[ -z "$qs_marker" ]] || rm -f "$qs_marker"\n    if dq_candidate "$qs_marker"; then\n'
# per-worktree scope: a marker in ANOTHER worktree's git dir is never read
git -C "$QD/work" worktree add -q -b other "$QD/other" 2>/dev/null
assert_fixture_dir "$QD"
QD_OTHER_GITDIR="$(git -C "$QD/other" rev-parse --git-dir)"
[[ "$QD_OTHER_GITDIR" != "$QD/work/.git" && "$QD_OTHER_GITDIR" == */worktrees/* ]] || fail "worktree fixture: expected a linked worktree git dir, got $QD_OTHER_GITDIR"
printf '%s\n' notqueued > "$QD/bin/gql-mode"
( cd "$QD/other" && PATH="$QD/bin:$PATH" bash "$SUT" "$QUEUE_PR" --queue-state ) >"$QD/out2" 2>"$QD/err2"; collect "$QD/out2" "$QD/err2"
if [[ "$(cat "$QD/out2")" == "not_queued OPEN armed removal=none pos=-" ]]; then
  pass "a marker in another worktree's git dir ($QD/work/.git) is not read: the linked worktree reads not_queued"
else fail "marker leaked across worktrees: out=$(tr '\n' ' ' < "$QD/out2")"; fi
rm -rf "$QD"

# =============================================================================
# Armed BEHIND PR on a merge-queue repo (2026-10-09, PR 9839 incident). Between `gh pr merge --auto` and the enqueue the
# PR is OPEN, BEHIND, armed and NOT in the queue; queue_gate cannot see it, and a sync there pushes a commit that restarts
# every required check for nothing (the queue makes the PR current itself). The standalone loop must answer
# kind=queue_wait (exit 0) with NO fetch, merge or push when `main` has a merge_queue rule AND auto-merge is armed.
# The rules read is the stub above (raw live-shape JSON through the SUT's own --jq); `git` is a recording shim, so
# "no push" is asserted from the log of every git call, never inferred.
# =============================================================================
export PR_QUEUE_REPO=o/r
# pair_refs <dir> — the clone's HEAD and refs/remotes/origin/main, and the origin's own feat branch (what ls-remote would answer).
pair_refs() {
  assert_fixture_dir "$1"
  git -C "$1/work" rev-parse --verify HEAD && git -C "$1/work" rev-parse --verify refs/remotes/origin/main && git -C "$1/origin.git" rev-parse --verify refs/heads/feat \
    || { echo "FATAL: pair_refs: a ref is missing in $1" >&2; exit 97; }
}
# qw_run <rules-mode> <gql-mode> <state1> <state2> [loop args…] — one loop run in a fresh fixture. Leaves the fixture in
# QW_D, the exit code in QW_RC, the moved flag (HEAD, origin/feat or origin/main changed) in QW_MOVED. QW_SUT overrides the
# script under test (the in-suite mutant rows).
qw_run() {
  local rmode="$1" gmode="$2" s1="$3" s2="$4" refs; shift 4
  QW_D="$(mktemp -d "$TMPDIR/sync-qw.XXXXXXXX")"; FIXTURES+=("$QW_D")
  make_pair_ahead "$QW_D"
  if [[ -n "${QW_SUT:-}" ]]; then cp "$QW_SUT" "$QW_D/work/plugins/soleur/scripts/sync-pr-behind.sh"; fi
  export QPR="$QUEUE_PR"
  install_gh "$QW_D/bin" "$s1" "$s2" "${QHEAD:-feat}" "${QGHMODE:-ok}" "$gmode"
  printf '%s\n' "$rmode" > "$QW_D/bin/rules-mode"
  hold_setup "$QW_D" "${QHOLD:-}"
  install_git_shim "$QW_D/bin"
  if [[ -n "${QSHIMS:-}" ]]; then install_char_shims "$QW_D/bin"; fi
  refs="$(pair_refs "$QW_D")" || exit 97
  run_loop "$QW_D" "$@"; QW_RC=$?
  unset QPR QBASE QRULES_BRANCH QHEAD_LEGACY QSHIMS QRULES_IGNORE_BRANCH QHEAD QGHMODE QHINT QHOLD QCHECKS
  QW_MOVED=no
  [[ "$refs" == "$(pair_refs "$QW_D")" ]] || QW_MOVED=yes
  collect "$QW_D/out" "$QW_D/err"
}
# Predicates grep the log FILE directly (a pipe into `grep -q` takes SIGPIPE under pipefail and fails open on a negation).
qw_gitcalls() { { cat "$QW_D/bin/git-calls" 2>/dev/null || true; }; }
qw_wrote() { grep -qE '(^| )(push|fetch|merge)( |$)' "$QW_D/bin/git-calls" 2>/dev/null; }   # a fetch, merge or push happened
qw_pushes() { grep -cE '(^| )push( |$)' "$QW_D/bin/git-calls" 2>/dev/null || true; }
qw_rulescalls() { { cat "$QW_D/bin/rules-calls" 2>/dev/null || true; } | wc -l | tr -d ' '; }
qw_done() { [[ -z "${QW_D:-}" ]] || rm -rf "$QW_D"; }
QW_LINE='^\[pr-behind-sync\] kind=queue_wait rc=0 — '

# The queue-armed arm the incident hit: BEHIND + armed + merge_queue rule. Nothing is fetched, merged or pushed.
q1_ok() {  # → 0 iff the refusal arm holds in QW_D (rows Q1 / Q1b and the in-suite mutant rows)
  [[ "$QW_RC" -eq 0 && "$QW_MOVED" == no ]] && grep -qE "$QW_LINE" "$QW_D/out" \
    && ! grep -q 'auto-sync [0-9]* pushed' "$QW_D/out" && ! grep -q 'kind=behind\|BEHIND detected' "$QW_D/out" \
    && grep -q '^rev-parse' "$QW_D/bin/git-calls" 2>/dev/null && ! qw_wrote
}
qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"
if q1_ok && [[ "$(qw_rulescalls)" == 1 ]] && grep -q 'repos/o/r/rules/branches/main?per_page=100' "$QW_D/bin/rules-calls" \
   && grep -qE 'queue_wait.*not syncing' "$QW_D/out" && grep -q 'merge-queue-dequeue.md' "$QW_D/out"; then
  pass "Q1 queue-armed: kind=queue_wait rc 0, no fetch/merge/push in the git-call log, HEAD/origin/feat/origin/main unmoved, one rules read of repos/o/r/rules/branches/main"
else
  fail "Q1 queue-armed: rc=$QW_RC moved=$QW_MOVED rules-calls=$(qw_rulescalls) git-calls=$(qw_gitcalls | tr '\n' ',' | cut -c1-200) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300) err=$(tr '\n' ' ' < "$QW_D/err" | cut -c1-200)"
fi
qw_done
qw_run queue2 notqueued "OPEN BEHIND" "OPEN BEHIND"
if q1_ok; then pass "Q1b two merge_queue entries: still kind=queue_wait (the count is >= 1, not == 1)"
else fail "Q1b two entries: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# merge_queue first / last in the rules array: the selector is by .type, never by position.
for qpos in queue_first queue_last; do
  qw_run "$qpos" notqueued "OPEN BEHIND" "OPEN BEHIND"
  if q1_ok; then pass "Q1 merge_queue rule at the $qpos position: still kind=queue_wait (selected by .type, not by index)"
  else fail "Q1 $qpos: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
  qw_done
done
# The production default (no PR_QUEUE_REPO): gh itself fills {owner}/{repo} from the cwd repository.
SAVE_PQR="$PR_QUEUE_REPO"; unset PR_QUEUE_REPO
qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"
export PR_QUEUE_REPO="$SAVE_PQR"
if q1_ok && grep -qF 'repos/{owner}/{repo}/rules/branches/main?per_page=100' "$QW_D/bin/rules-calls"; then
  pass "Q1 default repo: the rules read asks gh for repos/{owner}/{repo}/rules/branches/main?per_page=100"
else fail "Q1 default repo: rc=$QW_RC rules-calls=$(tr '\n' ',' < "$QW_D/bin/rules-calls" 2>/dev/null)"; fi
qw_done

# Queue-absent: today's behaviour. The shim must RECORD the push (the positive control for every "no push" row above).
qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 0 && "$QW_MOVED" == yes ]] && grep -q 'auto-sync 1 pushed' "$QW_D/out" && [[ "$(qw_pushes)" -ge 1 ]] \
   && ! grep -q 'kind=queue_wait' "$QW_D/out"; then
  pass "Q2 queue-absent (rules []): still syncs and pushes, and the git shim recorded the push"
else fail "Q2 queue-absent: rc=$QW_RC moved=$QW_MOVED git-calls=$(qw_gitcalls | tr '\n' ',' | cut -c1-200) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# Armed but the base has no merge_queue rule (the live shape minus merge_queue): still syncs.
qw_run other notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 0 && "$QW_MOVED" == yes ]] && grep -q 'auto-sync 1 pushed' "$QW_D/out" && ! grep -q 'kind=queue_wait' "$QW_D/out" \
   && [[ "$(qw_rulescalls)" == 1 ]]; then
  pass "R2 armed, no merge_queue rule: still syncs (rules read once)"
else fail "R2 armed without a queue rule: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# A merge_queue rule but auto-merge is NOT armed: syncs, and the rules endpoint is never asked (armed is checked first).
r3_ok() { [[ "$QW_RC" -eq 0 && "$QW_MOVED" == yes ]] && grep -q 'auto-sync 1 pushed' "$QW_D/out" && ! grep -q 'kind=queue_wait' "$QW_D/out" && [[ "$(qw_rulescalls)" == 0 ]]; }
qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
if r3_ok; then pass "R3 merge_queue rule but auto-merge disarmed: still syncs; no rules read (armed is checked first)"
else fail "R3 rule, not armed: rc=$QW_RC moved=$QW_MOVED rules-calls=$(qw_rulescalls) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# DIRTY (merge-tree clean) + rule + armed: the guard is BEHIND-only, so the kb-index class still resolves (no livelock).
qw_run queue notqueued "OPEN DIRTY" "OPEN CLEAN"
if [[ "$QW_RC" -eq 0 && "$QW_MOVED" == yes ]] && grep -q 'auto-sync 1 pushed' "$QW_D/out" && ! grep -q 'kind=queue_wait' "$QW_D/out" && [[ "$(qw_rulescalls)" == 0 ]]; then
  pass "R4 DIRTY + rule + armed: still syncs (the guard fires for BEHIND only)"
else fail "R4 DIRTY: rc=$QW_RC moved=$QW_MOVED rules-calls=$(qw_rulescalls) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# An unreadable rules read while armed FAILS CLOSED (kind=gh, rc 4), like queue_gate: a push to a queued PR would dequeue it.
for rm_ in fail garbage empty; do
  qw_run "$rm_" notqueued "OPEN BEHIND" "OPEN CLEAN"
  if [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && grep -qE '^\[pr-behind-sync\] kind=gh rc=4 — .*merge-queue rule read failed' "$QW_D/out" && ! qw_wrote; then
    pass "R5 rules read $rm_ while armed: kind=gh rc 4, nothing fetched, merged or pushed"
  else fail "R5 rules read $rm_: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
  qw_done
done
# A read that FAILED (exit 1) is not graded on its stdout, even when stdout is a valid 0; and the read is retried once.
qw_run numfail notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && grep -qE '^\[pr-behind-sync\] kind=gh rc=4 — .*merge-queue rule read failed after 2 attempt' "$QW_D/out" \
   && [[ "$(qw_rulescalls)" == 2 ]] && ! qw_wrote; then
  pass "R5 rules read exits 1 with a valid-looking 0 on stdout: kind=gh rc 4 after 2 attempts, nothing pushed"
else fail "R5 numfail: rc=$QW_RC moved=$QW_MOVED rules-calls=$(qw_rulescalls) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# A hung read is killed by the timeout wrapper and reported with its cause (rc 124), not graded as an empty answer.
PR_QUEUE_TIMEOUT=1 PR_QUEUE_ATTEMPTS=1 qw_run hang notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && grep -qE 'kind=gh rc=4 — .*after 1 attempt.*rc=124' "$QW_D/out" && ! qw_wrote; then
  pass "R5 rules read hangs: killed at PR_QUEUE_TIMEOUT, kind=gh rc 4 naming rc=124, nothing pushed"
else fail "R5 hang: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# The cause is echoed sanitised: an ESC byte and a forged tag line on gh's stderr reach neither the control stream nor a second line.
qw_run ctl notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && ! grep -q $'\033' "$QW_D/out" && [[ "$(grep -c '^\[pr-behind-sync\]' "$QW_D/out")" -eq 2 ]] \
   && ! grep -q '^\[pr-behind-sync\] kind=forged' "$QW_D/out" && grep -q 'kind=gh rc=4' "$QW_D/out"; then
  pass "R5 rules read stderr carries ESC and a forged tag: sanitised, kind=gh rc 4 is the only tag after the state line"
else fail "R5 ctl: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300 | cat -v)"; fi
qw_done
# Second attempt (the gate runs EVERY attempt): the first read has no queue rule and syncs; the rule appears before the
# second attempt, which must answer kind=queue_wait — never kind=noop, never a second push. Both state reads are BEHIND.
r6_ok() { [[ "$QW_RC" -eq 0 ]] && [[ "$(grep -c 'auto-sync [0-9]* pushed' "$QW_D/out")" == 1 ]] && grep -qE "$QW_LINE" "$QW_D/out" \
   && ! grep -q 'kind=noop' "$QW_D/out" && [[ "$(qw_rulescalls)" == 2 ]] && [[ "$(qw_pushes)" == 1 ]]; }
qw_run flip notqueued "OPEN BEHIND" "OPEN BEHIND" --max-attempts 2
if r6_ok; then
  pass "R6 second attempt: attempt 1 pushes, attempt 2 reads the rule again and answers kind=queue_wait (2 rules reads, 1 push, no noop)"
else fail "R6 second attempt: rc=$QW_RC rules-calls=$(qw_rulescalls) pushes=$(qw_pushes) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-400)"; fi
qw_done
# In the queue: unchanged kind=queued from queue_gate, before the rules endpoint is ever asked.
qw_run queue queued "OPEN BEHIND" "OPEN BEHIND"
if [[ "$QW_RC" -eq 0 && "$QW_MOVED" == no ]] && grep -q '^\[pr-behind-sync\] kind=queued rc=0 — ' "$QW_D/out" && [[ "$(qw_rulescalls)" == 0 ]]; then
  pass "R7 in the queue: unchanged kind=queued, no rules read"
else fail "R7 in queue: rc=$QW_RC moved=$QW_MOVED rules-calls=$(qw_rulescalls) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# --step --fence is the Phase 7 fence's call: the fence owns the queue decision and its expiry, so the script does not second-guess
# it. It still syncs on a queue repo, and makes NO gh call besides the queue read (the forbidden stub logs every other argv).
R8="$(mktemp -d "$TMPDIR/sync-qw-step.XXXXXXXX")"; FIXTURES+=("$R8")
make_pair_ahead "$R8"
export QPR="$QUEUE_PR"; install_gh_forbidden "$R8/bin" notqueued; unset QPR
before="$(git -C "$R8/work" rev-parse HEAD)"
QPR="$QUEUE_PR" run_step "$R8"; rc=$?
if [[ "$rc" -eq 0 && "$(git -C "$R8/work" rev-parse HEAD)" != "$before" ]] && no_gh "$R8" && [[ ! -s "$R8/bin/calls" ]]; then
  pass "R8 --step --fence on a queue repo: still syncs (the fence owns that decision), and its only gh call is the queue read"
else fail "R8 --step: rc=$rc calls=$(tr '\n' ' ' < "$R8/bin/calls" 2>/dev/null) out=$(tr '\n' ' ' < "$R8/out" | cut -c1-300)"; fi
collect "$R8/out" "$R8/err"; rm -rf "$R8"

# H1: the git shim must RECORD. A shim that execs without logging would turn every "no push" assertion above vacuous, so
# swap in a non-recording shim, re-run the Q1 fixture and require Q1's own check (q1_ok, which needs the logged rev-parse)
# to go red.
qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"
q1_ok || fail "H1 control: the Q1 arm is not green before the shim mutation"
printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$(command -v git)" > "$QW_D/bin/git"
rm -f "$QW_D/bin/git-calls"
export QPR="$QUEUE_PR"; run_loop "$QW_D"; QW_RC=$?; unset QPR
if ! q1_ok && [[ "$QW_RC" -eq 0 ]] && grep -qE "$QW_LINE" "$QW_D/out" && [[ ! -s "$QW_D/bin/git-calls" ]]; then
  pass "H1 harness: with a non-recording git shim q1_ok goes red (the 'no push' assertions need the recorded log)"
else fail "H1 harness: q1_ok stayed green with a non-recording git shim"; fi
qw_done

# =============================================================================
# Flagless `--step` on an armed BEHIND PR of a merge-queue repo (#9869). The Phase 7 fences pass `--fence`; any other
# `--step` caller gets the same refusal the standalone loop gives (kind=queue_wait), on a DEDICATED exit 14: exit 11 is
# the fences' uncounted "no sync needed" arm, so an OLD pasted fence would livelock silently on it, whereas 14 hits the old
# fence's loud sync_failed stop. `--queue-wait` is the read-only verdict mode the pre-merge hook calls (queue_wait|proceed).
# One recording gh stub (install_gh_wait) serves the queue GraphQL, the rules endpoint and `gh pr view --json
# state,mergeStateStatus,autoMergeRequest,baseRefName`, and logs EVERY call to wait-calls; `git` is the recording shim, so "refused"
# is asserted from the log of every git call, never inferred.
# =============================================================================
NOWT="$(mktemp -d "$TMPDIR/sync-notworktree.XXXXXXXX")"
FIXTURES+=("$NOWT")
# A gh that always fails: an argv row whose mutant gets past the usage check must not reach the real network.
mkdir -p "$NOWT/bin"
printf '#!/usr/bin/env bash\necho "gh: refused by the argv fixture" >&2\nexit 1\n' > "$NOWT/bin/gh"; chmod +x "$NOWT/bin/gh"
argv_rc() {  # <args…> → prints rc; stdout/stderr land in $NOWT/out,err (cwd: not a repo). QW_SUT overrides the script (mutant rows)
  ( cd "$NOWT" && GIT_CEILING_DIRECTORIES="$(dirname "$NOWT")" PATH="$NOWT/bin:$PATH" bash "${QW_SUT:-$SUT}" "$@" ) >"$NOWT/out" 2>"$NOWT/err"
  local r=$?; collect "$NOWT/out" "$NOWT/err"; echo "$r"
}

# install_gh_wait <bin> <gql-mode> <pr-view-mode> [rules-mode] — pr-view-mode: ok:<STATE MERGESTATE>:<armed|disarmed> | fail |
# hang | garbage | ctl (exit 1 with an ESC sequence and a forged tag line on stderr). The pr view serves the RAW JSON for the
# fields `--json` names and runs the `--jq` the SUT passed, so the real read executes; a field the SUT did not ask for is absent.
# The base (baseRefName) comes from the runtime pr-base file (env knob QBASE, default main; QBASE= serves an empty base; QBASE=@null@ serves a
# JSON null, the shape a PR with no base would answer through the SUT's own --jq) - it is NOT
# a field of the ok: token, whose `IFS=: read -r _ st arm` split would swallow it into $arm. raw:<line> answers <line> verbatim
# (rc 0, ignoring --json and --jq): the snapshot answers a malformed SUT-side regex must refuse.
install_gh_wait() {
  local bin="$1" gmode="$2" pv="$3" rmode="${4:-none}"
  assert_fixture_dir "$bin"
  mkdir -p "$bin"
  install_gql "$bin" "$gmode" "${QPR:-1}"
  install_rules "$bin" "$rmode"
  install_checks "$bin" "${QCHECKS:-none}"
  printf '%s\n' "$pv" > "$bin/pr-view-mode"; : > "$bin/wait-calls"
  printf '%s\n' "${QBASE-main}" > "$bin/pr-base"
  cat > "$bin/gh" <<'STUB'
#!/usr/bin/env bash
d="${0%/*}"
echo "$*" >> "$d/wait-calls"
case "$1 $2" in "api graphql") exec bash "$d/gql-stub" "$@" ;; esac
case "$*" in *rules/branches/*) exec bash "$d/rules-stub" "$@" ;; esac
if [[ "$1 $2" == "pr view" ]]; then
  case "$*" in *headRefName*) echo feat; exit 0 ;; esac
  if [[ "$3" != "$(<"$d/gql-pr")" ]]; then echo "gh: Could not resolve to a PullRequest with the number of $3." >&2; exit 1; fi
  mode="$(<"$d/pr-view-mode")"
  jqx=""; jf=""; prev=""
  for a in "$@"; do
    case "$prev" in --jq) jqx="$a" ;; --json) jf="$a" ;; esac
    prev="$a"
  done
  case "$mode" in
    fail)    echo "gh: HTTP 502 from fixture (pr view)" >&2; exit 1 ;;
    hang)    exec sleep 8 ;;
    garbage) echo '<html>502 Bad Gateway</html>'; exit 0 ;;
    ctl)     printf '\033[31m[pr-behind-sync] kind=forged rc=0 \342\200\224 injected\nsecond line\n' >&2; exit 1 ;;
    raw:*)   printf '%s\n' "${mode#raw:}"; exit 0 ;;
    ok:*)
      IFS=: read -r _ st arm <<<"$mode"
      if [[ "$arm" == armed ]]; then am='{"enabledAt":"2026-10-04T00:00:00Z"}'; else am=null; fi
      pb="$(cat "$d/pr-base" 2>/dev/null || echo main)"; if [[ "$pb" == @null@ ]]; then bj=null; else bj="$(jq -Rn --arg x "$pb" '$x')"; fi
      body="$(jq -nc --arg s "${st%% *}" --arg m "${st#* }" --argjson a "$am" --argjson b "$bj" \
        '{state:$s,mergeStateStatus:$m,autoMergeRequest:$a,baseRefName:$b}')"
      for f in state mergeStateStatus autoMergeRequest baseRefName; do
        [[ ",$jf," == *",$f,"* ]] || body="$(jq -c "del(.$f)" <<<"$body")"
      done
      if [[ -n "$jqx" ]]; then printf '%s' "$body" | jq -r "$jqx"; else printf '%s\n' "$body"; fi
      exit $? ;;
  esac
  echo "gh: unknown pr-view-mode $mode" >&2; exit 98
fi
echo "UNEXPECTED gh call: $*" >&2; exit 99
STUB
  chmod +x "$bin/gh"
}

# fw_run <runner: bare|wait|wait_in> <gql-mode> <pr-view-mode> <rules-mode> [extra args…] — one run in a fresh fixture
# (origin/main ahead of feat). Leaves the fixture in QW_D, the exit code in QW_RC, the moved flag in QW_MOVED, exactly as qw_run
# does, so the qw_* predicates and the mutation rows (QW_SUT) apply. bare = the flagless `--step` from the worktree (extra args
# follow it: `--fence` is the fence's call); wait = `--queue-wait` from a directory that is NOT a repository; wait_in = the
# same inside the worktree (FW_MARKER=1 pre-seeds the seen-queued marker).
fw_run() {
  local runner="$1" gmode="$2" pv="$3" rmode="$4" refs sut; shift 4
  QW_D="$(mktemp -d "$TMPDIR/sync-fw.XXXXXXXX")"; FIXTURES+=("$QW_D")
  make_pair_ahead "$QW_D"
  if [[ -n "${QW_SUT:-}" ]]; then cp "$QW_SUT" "$QW_D/work/plugins/soleur/scripts/sync-pr-behind.sh"; fi
  sut="$QW_D/work/plugins/soleur/scripts/sync-pr-behind.sh"
  export QPR="$QUEUE_PR"
  install_gh_wait "$QW_D/bin" "$gmode" "$pv" "$rmode"
  hold_setup "$QW_D" "${QHOLD:-}"
  install_git_shim "$QW_D/bin"
  if [[ -n "${QSHIMS:-}" ]]; then install_char_shims "$QW_D/bin"; fi
  if [[ "${FW_MARKER:-}" == 1 ]]; then touch "$QW_D/work/.git/pr-queue-seen-$QUEUE_PR"; fi
  refs="$(pair_refs "$QW_D")" || exit 97
  case "$runner" in
    bare) run_step_bare "$QW_D" "$@" ;;
    wait) mkdir -p "$QW_D/outside"
          ( cd "$QW_D/outside" && GIT_CEILING_DIRECTORIES="$QW_D" PATH="$QW_D/bin:$PATH" bash "$sut" "$QUEUE_PR" --queue-wait ) >"$QW_D/out" 2>"$QW_D/err" ;;
    wait_in) ( cd "$QW_D/work" && assert_in_fixture "$QW_D/work" && PATH="$QW_D/bin:$PATH" bash "$sut" "$QUEUE_PR" --queue-wait ) >"$QW_D/out" 2>"$QW_D/err" ;;
    *) echo "FATAL: fw_run: unknown runner '$runner'" >&2; exit 97 ;;
  esac
  QW_RC=$?
  unset QPR QBASE QRULES_BRANCH QHEAD_LEGACY QSHIMS QRULES_IGNORE_BRANCH QHOLD QCHECKS
  QW_MOVED=no
  [[ "$refs" == "$(pair_refs "$QW_D")" ]] || QW_MOVED=yes
  collect "$QW_D/out" "$QW_D/err"
}
fw_n() { local c; c="$(grep -cE -e "$1" "$QW_D/bin/wait-calls" 2>/dev/null || true)"; echo "${c:-0}"; }   # wait-calls lines matching <regex>
FQ='ok:OPEN BEHIND:armed'
# f1_ok: the refusal arm of a flagless --step in QW_D — exit 14, kind=queue_wait rc=14 (NOT kind=queued, which is also an rc-11
# tag), nothing fetched/merged/pushed, and the recording shim provably recorded (rev-parse is always run by the queue gate).
f1_ok() {
  [[ "$QW_RC" -eq 14 && "$QW_MOVED" == no ]] && grep -qE '^\[pr-behind-sync\] kind=queue_wait rc=14 — ' "$QW_D/out" \
    && ! grep -q 'kind=queued' "$QW_D/out" && ! grep -q 'auto-sync [0-9]* pushed' "$QW_D/out" \
    && grep -q '^rev-parse' "$QW_D/bin/git-calls" 2>/dev/null && ! qw_wrote
}
fsync_ok() { [[ "$QW_RC" -eq 0 && "$QW_MOVED" == yes ]] && ! grep -q 'kind=queue_wait' "$QW_D/out" && [[ "$(qw_pushes)" -ge 1 ]]; }
fgh_ok() { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && grep -qE '^\[pr-behind-sync\] kind=gh rc=4 — ' "$QW_D/out" && ! grep -q $'\033' "$QW_D/out" "$QW_D/err" && ! qw_wrote; }
f6_ok() { fsync_ok && [[ "$(fw_n '^pr view')" == 0 && "$(fw_n 'rules/branches')" == 0 && "$(fw_n '^api graphql')" -ge 1 ]]; }

# F1: refused. The refusal line says what to do and opens with "NOT AN ERROR in itself" (an errexit reader must not fall back to a
# hand merge); the guard took ONE pr view and ONE rules read.
fw_run bare notqueued "$FQ" queue
if f1_ok && grep -q 'NOT AN ERROR' "$QW_D/out" && grep -q 'merge-queue-dequeue.md' "$QW_D/out" && grep -q 're-paste its fence' "$QW_D/out" \
   && [[ "$(fw_n '^pr view')" == 1 && "$(fw_n 'rules/branches')" == 1 ]]; then
  pass "F1 flagless --step, OPEN BEHIND armed, merge_queue rule: kind=queue_wait rc=14 (not kind=queued), nothing fetched/merged/pushed, one pr view and one rules read"
else fail "F1 flagless --step refusal: rc=$QW_RC moved=$QW_MOVED pv=$(fw_n '^pr view') rules=$(fw_n 'rules/branches') out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300) err=$(tr '\n' ' ' < "$QW_D/err" | cut -c1-200)"; fi
qw_done
# F1b: GitHub UNKNOWN (recompute lag) counts like BEHIND. F1c/F1d: UNKNOWN but disarmed / without a rule still sync.
fw_run bare notqueued "ok:OPEN UNKNOWN:armed" queue
if f1_ok; then pass "F1b flagless --step on OPEN UNKNOWN armed + rule: refused like BEHIND (rc 14, nothing moved)"
else fail "F1b UNKNOWN: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
fw_run bare notqueued "ok:OPEN UNKNOWN:disarmed" queue
if fsync_ok; then pass "F1c flagless --step on OPEN UNKNOWN disarmed + rule: still syncs (green-on-arrival control)"
else fail "F1c UNKNOWN disarmed: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
fw_run bare notqueued "ok:OPEN UNKNOWN:armed" none
if fsync_ok; then pass "F1d flagless --step on OPEN UNKNOWN armed, NO rule: still syncs (green-on-arrival control)"
else fail "F1d UNKNOWN no rule: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# F2-F4b: outside the predicate, the flagless --step is today's --step (green on arrival: they pin that the guard does not refuse everything).
fw_run bare notqueued "$FQ" none
if fsync_ok; then pass "F2 flagless --step, BEHIND armed, NO merge_queue rule: syncs"
else fail "F2 no rule: rc=$QW_RC moved=$QW_MOVED rules=$(fw_n 'rules/branches') out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
fw_run bare dequeued "ok:OPEN BEHIND:disarmed" queue
if fsync_ok && [[ "$(fw_n 'rules/branches')" == 0 ]]; then pass "F3 flagless --step, BEHIND DISARMED + rule: syncs, and the rules endpoint is never asked (armed is checked first)"
else fail "F3 disarmed: rc=$QW_RC moved=$QW_MOVED rules=$(fw_n 'rules/branches') out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
fw_run bare notqueued "ok:OPEN DIRTY:armed" queue
if fsync_ok; then pass "F4 flagless --step, DIRTY armed + rule: syncs (the guard is BEHIND/UNKNOWN only, never DIRTY)"
else fail "F4 DIRTY: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
fw_run bare notqueued "ok:OPEN CLEAN:armed" queue
if fsync_ok; then pass "F4b flagless --step, CLEAN armed + rule: syncs (outside the predicate)"
else fail "F4b CLEAN: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# F5: every unreadable answer fails CLOSED (kind=gh rc 4, nothing moved) and echoes no ESC byte — including the queue GraphQL
# read, whose raw gh stderr reached the tag line before this change.
while IFS='|' read -r f5name f5gm f5pv f5rm f5env; do
  if [[ "$f5env" == hang ]]; then PR_QUEUE_TIMEOUT=1 PR_QUEUE_ATTEMPTS=1 fw_run bare "$f5gm" "$f5pv" "$f5rm" </dev/null; else fw_run bare "$f5gm" "$f5pv" "$f5rm" </dev/null; fi
  if fgh_ok; then pass "F5 flagless --step, $f5name: kind=gh rc 4, nothing fetched/merged/pushed, no ESC byte echoed"
  else fail "F5 $f5name: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300 | cat -v)"; fi
  qw_done
done <<EOT
rules read fails|notqueued|$FQ|fail|
rules read garbage|notqueued|$FQ|garbage|
rules read empty|notqueued|$FQ|empty|
rules read hangs|notqueued|$FQ|hang|hang
pr view fails|notqueued|fail|queue|
pr view hangs|notqueued|hang|queue|hang
pr view garbage|notqueued|garbage|queue|
pr view stderr carries ESC and a forged tag|notqueued|ctl|queue|
queue graphql stderr carries ESC and a forged tag|gqlctl|$FQ|queue|
EOT
# --queue-state: a raw gh stderr on the queue read is sanitised too (it echoed ESC and a forged tag line before).
qs_run gqlctl
if [[ "$QS_RC" -eq 4 ]] && grep -q 'kind=gh rc=4' "$QSD/out" && ! grep -q $'\033' "$QSD/out" "$QSD/err" && [[ "$(grep -c '^\[pr-behind-sync\]' "$QSD/out")" -eq 1 ]]; then
  pass "F5 --queue-state read stderr carries ESC and a forged tag: sanitised, one kind=gh rc=4 line"
else fail "F5 --queue-state gqlctl: rc=$QS_RC out=$(tr '\n' ' ' < "$QSD/out" | cut -c1-300 | cat -v)"; fi
rm -rf "$QSD"
# F6: the fence's call (--step --fence) skips the guard ENTIRELY: it syncs on the very fixture F1 refuses, and its calls file holds
# the queue GraphQL read only (no pr view, no rules read: no extra gh call per tick).
fw_run bare notqueued "$FQ" queue --fence
if f6_ok; then pass "F6 --step --fence on the F1 fixture: syncs rc 0, and the calls file holds no pr view and no rules call (guard skipped entirely)"
else fail "F6 fenced --step: rc=$QW_RC moved=$QW_MOVED pv=$(fw_n '^pr view') rules=$(fw_n 'rules/branches') calls=$(tr '\n' ',' < "$QW_D/bin/wait-calls" | cut -c1-200) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done
# F8: in the queue: unchanged kind=queued rc=11, before the guard (no rules read, no pr view).
fw_run bare queued "$FQ" queue
if [[ "$QW_RC" -eq 11 && "$QW_MOVED" == no ]] && grep -q '^\[pr-behind-sync\] kind=queued rc=11 — ' "$QW_D/out" && ! grep -q 'kind=queue_wait' "$QW_D/out" \
   && [[ "$(fw_n '^pr view')" == 0 && "$(fw_n 'rules/branches')" == 0 ]]; then
  pass "F8 flagless --step on a PR IN the queue: unchanged kind=queued rc=11, no rules read, no pr view"
else fail "F8 in the queue: rc=$QW_RC moved=$QW_MOVED out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300)"; fi
qw_done

# F7: mode-flag misuse is a usage error (rc 2, kind=usage) that NAMES its reason, so "rc 2" cannot be the generic unknown-argument
# answer of an older copy; the control (--step --fence from outside a worktree) must reach the worktree check (rc 3).
f7_one() {  # <reason-regex> <args…> → appends to F7_BAD unless rc 2, kind=usage and the reason
  local re="$1" r; shift
  r=$(argv_rc "$@")
  if [[ "$r" -eq 2 ]] && grep -q '^\[pr-behind-sync\] kind=usage rc=2 — ' "$NOWT/out" && grep -qE -e "$re" "$NOWT/out"; then :; else F7_BAD+="[$*→$r] "; fi
}
f7_ok() {  # → 0 iff every misuse is refused with its reason and the control runs; leaves the control's rc in QW_RC
  F7_BAD=""
  f7_one 'only valid with --step' 1 --fence
  f7_one 'only valid with --step' 1 --fence --queue-state
  f7_one 'only valid with --step' 1 --fence --queue-wait
  f7_one 'at most one of --step, --queue-state, --queue-wait' 1 --step --queue-wait
  f7_one 'at most one of --step, --queue-state, --queue-wait' 1 --queue-wait --queue-state
  f7_one '--queue-wait take no --max-attempts' 1 --queue-wait --max-attempts 2
  QW_RC=$(argv_rc 1 --step --fence)
  [[ -z "$F7_BAD" && "$QW_RC" -eq 3 ]] && grep -q '^\[pr-behind-sync\] kind=not_worktree rc=3 — ' "$NOWT/out"
}
if f7_ok; then pass "F7 mode flags: --fence alone / with --queue-state / with --queue-wait, two mode flags and --queue-wait --max-attempts are kind=usage rc 2 naming the reason; --step --fence reaches the worktree check (rc 3)"
else fail "F7 mode-flag exclusivity: bad=${F7_BAD:-none} control rc=$QW_RC"; fi
help_out="$(bash "$SUT" --help 2>/dev/null)"
if grep -q -- '--fence' <<<"$help_out" && grep -q -- '--queue-wait' <<<"$help_out" && grep -qE '^  14 .*kind=queue_wait' <<<"$help_out" \
   && grep -qE '^  11 .*kind=noop' <<<"$help_out" && grep -qF 'should a sync be skipped' <<<"$help_out" && grep -qF 'is the PR in the queue' <<<"$help_out" \
   && grep -q 'nobody else' <<<"$help_out"; then
  pass "F7 --help names --fence (only the fences pass it), --queue-wait with its --queue-state cross-reference and the exit-14 row, and keeps the exit-11 kind=noop row"
else fail "F7 --help lacks --fence / --queue-wait / the exit-14 row / the cross-reference: $(grep -nE -e '--fence|--queue-wait|^  1[14] ' <<<"$help_out" | head -8 | tr '\n' '|')"; fi

# W1-W4: --queue-wait, the read-only verdict the pre-merge hook calls. ONE pr view snapshot (state, mergeStateStatus, armed =
# autoMergeRequest != null) and the rules read; NO GraphQL queue read, so there is no just-dequeued-still-reads-armed race and no
# duplicate read. stdout is exactly one line, `queue_wait` or `proceed`; any failed read is kind=gh rc 4, never "not armed".
w_one() {  # <label> <pr-view-mode> <rules-mode> <want-stdout> <want-rules-calls>
  fw_run wait notqueued "$2" "$3"
  if [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == "$4" && ! -s "$QW_D/err" && "$(fw_n '^pr view')" == 1 && "$(fw_n 'rules/branches')" == "$5" && "$(fw_n '^api graphql')" == 0 ]]; then
    pass "W $1: stdout exactly '$4', rc 0, outside a worktree, one pr view, $5 rules read(s), no GraphQL read"
  else fail "W $1: rc=$QW_RC out=$(tr '\n' '|' < "$QW_D/out" | cut -c1-200) err=$(tr '\n' ' ' < "$QW_D/err" | cut -c1-120) pv=$(fw_n '^pr view') rules=$(fw_n 'rules/branches') gql=$(fw_n '^api graphql')"; fi
  qw_done
}
w_one "W1 BEHIND armed + rule" "$FQ" queue queue_wait 1
w_one "W1b UNKNOWN armed + rule" "ok:OPEN UNKNOWN:armed" queue queue_wait 1
w_one "W2 disarmed" "ok:OPEN BEHIND:disarmed" queue proceed 0
w_one "W2 no merge_queue rule" "$FQ" none proceed 1
w_one "W2 DIRTY" "ok:OPEN DIRTY:armed" queue proceed 0
w_one "W2 CLEAN" "ok:OPEN CLEAN:armed" queue proceed 0
w_one "W2 MERGED" "ok:MERGED CLEAN:disarmed" queue proceed 0
while IFS='|' read -r w3name w3pv w3rm w3env; do
  if [[ "$w3env" == hang ]]; then PR_QUEUE_TIMEOUT=1 PR_QUEUE_ATTEMPTS=1 fw_run wait notqueued "$w3pv" "$w3rm" </dev/null; else fw_run wait notqueued "$w3pv" "$w3rm" </dev/null; fi
  if [[ "$QW_RC" -eq 4 ]] && grep -qE '^\[pr-behind-sync\] kind=gh rc=4 — ' "$QW_D/out" && ! grep -qxE 'queue_wait|proceed' "$QW_D/out" && ! grep -q $'\033' "$QW_D/out" "$QW_D/err"; then
    pass "W3 --queue-wait, $w3name: kind=gh rc 4 (fail closed: never read as 'not armed'), no verdict line, no ESC byte"
  else fail "W3 $w3name: rc=$QW_RC out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300 | cat -v)"; fi
  qw_done
done <<EOT
pr view fails|fail|queue|
pr view hangs|hang|queue|hang
pr view garbage|garbage|queue|
pr view stderr carries ESC|ctl|queue|
rules read fails|$FQ|fail|
rules read hangs|$FQ|hang|hang
rules read garbage|$FQ|garbage|
EOT
# W4: inside a worktree with a seen-queued marker pre-seeded, the mode neither writes nor consumes it (outside a worktree there is
# no git dir, so only this variant makes the check non-vacuous); with no marker it writes none; and it makes no GraphQL read.
FW_MARKER=1 fw_run wait_in notqueued "$FQ" queue
if [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == queue_wait && -f "$QW_D/work/.git/pr-queue-seen-$QUEUE_PR" && "$(fw_n '^api graphql')" == 0 ]]; then
  pass "W4 --queue-wait inside a worktree: the pre-seeded seen-queued marker is not consumed, no GraphQL read"
else fail "W4 marker kept: rc=$QW_RC out=$(tr '\n' ' ' < "$QW_D/out") marker=$([[ -f "$QW_D/work/.git/pr-queue-seen-$QUEUE_PR" ]] && echo present || echo GONE) gql=$(fw_n '^api graphql')"; fi
qw_done
fw_run wait_in notqueued "$FQ" queue
if [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == queue_wait && ! -e "$QW_D/work/.git/pr-queue-seen-$QUEUE_PR" && "$QW_MOVED" == no ]] && ! qw_wrote; then
  pass "W4 --queue-wait inside a worktree writes no seen-queued marker and fetches/merges/pushes nothing"
else fail "W4 no marker written: rc=$QW_RC out=$(tr '\n' ' ' < "$QW_D/out") marker=$([[ -e "$QW_D/work/.git/pr-queue-seen-$QUEUE_PR" ]] && echo WRITTEN || echo none)"; fi
qw_done

# H1 for the flagless rows: the recording git shim must RECORD. With a non-recording shim f1_ok (which needs the logged rev-parse
# and the absence of a push in the log) must go red, so "refused" cannot pass vacuously.
fw_run bare notqueued "$FQ" queue
f1_ok || fail "H1 control: the F1 arm is not green before the shim mutation"
printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$(command -v git)" > "$QW_D/bin/git"
rm -f "$QW_D/bin/git-calls"
export QPR="$QUEUE_PR"; run_step_bare "$QW_D"; QW_RC=$?; unset QPR
if ! f1_ok && [[ "$QW_RC" -eq 14 ]] && grep -qE '^\[pr-behind-sync\] kind=queue_wait rc=14 — ' "$QW_D/out" && [[ ! -s "$QW_D/bin/git-calls" ]]; then
  pass "H1 harness: with a non-recording git shim f1_ok goes red (the flagless 'no push' assertions need the recorded log)"
else fail "H1 harness (flagless): f1_ok stayed green with a non-recording git shim"; fi
qw_done

# =============================================================================
# Held-green arm (#13602 item 6, Guard 6, CTO F1): the STANDALONE loop does not fetch, merge or push for an OPEN BEHIND, DISARMED PR on a
# merge-queue base whose every required context is green, while a session-hold record (session-state.sh record_hold) holds its branch for
# the owner's typed merge go. The record is the only trigger; everything else syncs as before. --step and --queue-wait are unchanged.
# =============================================================================
HG_TEXT='a session hold on its branch keeps the merge for the owner'
hg_held_ok() {  # the arm fired: kind=queue_wait rc 0 with the held text, nothing fetched/merged/pushed, the git shim provably recorded
  [[ "$QW_RC" -eq 0 && "$QW_MOVED" == no ]] && grep -qE "$QW_LINE" "$QW_D/out" && grep -qF "$HG_TEXT" "$QW_D/out" \
    && ! grep -q 'auto-merge is armed' "$QW_D/out" && grep -q '^rev-parse' "$QW_D/bin/git-calls" 2>/dev/null && ! qw_wrote
}
hg_synced_ok() {  # the loop synced and pushed as before, and the held arm did not fire
  [[ "$QW_RC" -eq 0 && "$QW_MOVED" == yes ]] && grep -q 'auto-sync 1 pushed' "$QW_D/out" && [[ "$(qw_pushes)" -ge 1 ]] \
    && ! grep -q 'kind=queue_wait' "$QW_D/out"
}
hg_checkscalls() { { cat "$QW_D/bin/checks-calls" 2>/dev/null || true; } | wc -l | tr -d ' '; }
hg_why() { echo "rc=$QW_RC moved=$QW_MOVED rules=$(qw_rulescalls) checks=$(hg_checkscalls) out=$(tr '\n' ' ' < "$QW_D/out" | cut -c1-300) err=$(tr '\n' ' ' < "$QW_D/err" | cut -c1-200)"; }

QHOLD=rec QCHECKS=green qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_held_ok && [[ "$(qw_rulescalls)" == 1 && "$(hg_checkscalls)" == 1 ]] \
   && grep -qxF -- "required $QUEUE_PR" "$QW_D/bin/checks-calls" \
   && grep -qF "pinned with --match-head-commit 0123abc), fenced" "$QW_D/out" \
   && grep -qF "starts with \`go\` and holds nothing but that block" "$QW_D/out" \
   && ! grep -qF "gh pr merge" "$QW_D/out"; then
  pass "HG1 disarmed, green, merge_queue base, session hold: kind=queue_wait rc 0, no fetch/merge/push, one rules read, one resolver read, the arm block pinned to the resolver sha, the go grammar, and no bare merge command"
else fail "HG1 held green: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=red qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_synced_ok; then pass "HG2 a required check is red + hold: still syncs"
else fail "HG2 red + hold: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=forged qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_synced_ok; then pass "HG3 a state=complete line before a state=failed marker + hold: still syncs (only the last line is the marker)"
else fail "HG3 forged earlier line + hold: $(hg_why)"; fi
qw_done
QHOLD=lib QCHECKS=green qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_synced_ok && [[ "$(qw_rulescalls)" == 0 && "$(hg_checkscalls)" == 0 ]]; then
  pass "HG4 green, disarmed, no hold record: still syncs, and neither the rules nor the checks are read (the record is the trigger)"
else fail "HG4 no record: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=green qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"
if q1_ok && grep -q 'auto-merge is armed (not in the queue yet)' "$QW_D/out" && ! grep -qF "$HG_TEXT" "$QW_D/out" \
   && [[ "$(hg_checkscalls)" == 0 ]]; then
  pass "HG5 armed + hold: the existing armed refusal text, unchanged (the held arm never runs for an armed PR)"
else fail "HG5 armed + hold: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=green qw_run queue_norsc dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_synced_ok; then pass "HG6 an empty required set + hold: still syncs (green needs at least one required check)"
else fail "HG6 empty required set: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=green qw_run queue dequeued "OPEN DIRTY" "OPEN CLEAN"
if hg_synced_ok; then pass "HG7 DIRTY + hold: still resolves and syncs (the arm is BEHIND-only)"
else fail "HG7 DIRTY + hold: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=fail qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_synced_ok && [[ "$(hg_checkscalls)" -ge 1 ]]; then pass "HG8 the checks read fails + hold: still syncs (an unreadable input proceeds as before)"
else fail "HG8 checks read fails: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=green fw_run bare dequeued "ok:OPEN BEHIND:disarmed" queue
if fsync_ok && [[ "$(hg_checkscalls)" == 0 ]]; then pass "HG9 flagless --step, disarmed green PR with a hold: syncs as before (the arm is standalone-only)"
else fail "HG9 --step with a hold: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=green fw_run wait_in dequeued "ok:OPEN BEHIND:disarmed" queue
if [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == proceed && "$(hg_checkscalls)" == 0 ]]; then
  pass "HG10 --queue-wait, disarmed green PR with a hold: prints proceed as before"
else fail "HG10 --queue-wait with a hold: $(hg_why)"; fi
qw_done
# #13709 review: each of these survived a mutation of the predicate it now pins.
QHOLD=rec QCHECKS=green qw_run other dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_synced_ok; then pass "HG11 no merge_queue rule on the base + hold + green: still syncs (no queue would make it current)"
else fail "HG11 no merge queue + hold: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=partial qw_run queue_2ctx dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_synced_ok; then pass "HG12 two required contexts, the resolver reports one absent + hold: still syncs (green is every required context)"
else fail "HG12 two required, one absent: $(hg_why)"; fi
qw_done
QHOLD=rec QCHECKS=otherpr qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
if hg_synced_ok; then pass "HG14 a state=complete marker for a different PR + hold: still syncs (the marker must name this PR)"
else fail "HG14 marker for another PR: $(hg_why)"; fi
qw_done
# HG16: the resolver bound. A hung resolver is killed at HG_RESOLVER_TIMEOUT and the arm syncs as before. The test shortens the
# bound to 2 s (SOLEUR_HG_RESOLVER_TIMEOUT_S); the stub would sleep 60 s, so dropping the timeout, or ignoring the knob (50 s),
# reds the elapsed-time bound.
hg16_t0=$SECONDS
SOLEUR_HG_RESOLVER_TIMEOUT_S=2 QHOLD=rec QCHECKS=hang qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
hg16_dt=$((SECONDS - hg16_t0))
if hg_synced_ok && [[ "$(hg_checkscalls)" == 1 && "$hg16_dt" -lt 30 ]]; then
  pass "HG16 a hung resolver + hold: killed at the (test-shortened) bound, then syncs as before (${hg16_dt}s)"
else fail "HG16 hung resolver: dt=${hg16_dt}s $(hg_why)"; fi
qw_done
QHOLD=bad QCHECKS=green qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"
# rc 2 (CTO ruling W5): the text says a go cannot lift it and names the record to repair or remove, never "ask for a go".
hg13_rec="$QW_D/work/.git/soleur-session-state/holds/feat.hold"
if hg_held_ok && grep -qF "a go cannot lift this; the owner repairs or removes $hg13_rec by hand." "$QW_D/out" \
   && ! grep -q 'holds nothing but that block' "$QW_D/out"; then
  pass "HG13 an unreadable hold record (read_hold rc 2) counts as a hold: not synced, and the text says a go cannot lift it"
else fail "HG13 unreadable record: $(hg_why)"; fi
qw_done
# HG15 (#13709 fix round 1): a draft cannot merge, so a held, green, BEHIND draft is synced as before. The stub answers the state
# line verbatim; HG15b pins that the loop's real state read produces the ` draft` token from isDraft.
QHOLD=rec QCHECKS=green qw_run queue dequeued "OPEN BEHIND draft" "OPEN CLEAN"
if hg_synced_ok && [[ "$(hg_checkscalls)" == 0 ]]; then pass "HG15 a held, green, BEHIND draft: still syncs, and the resolver is not read"
else fail "HG15 held draft: $(hg_why)"; fi
qw_done
hg15_jq="$(sed -n "s/^ *loop_read --json state,mergeStateStatus,isDraft --jq '\\(.*\\)'\$/\\1/p" "$SUT" | head -n 1)"
hg15_d="$(jq -nr '{state:"OPEN",mergeStateStatus:"BEHIND",isDraft:true}' 2>/dev/null | jq -r "$hg15_jq" 2>/dev/null)"
hg15_r="$(jq -nr '{state:"OPEN",mergeStateStatus:"BEHIND",isDraft:false}' 2>/dev/null | jq -r "$hg15_jq" 2>/dev/null)"
if [[ -n "$hg15_jq" && "$hg15_d" == "OPEN BEHIND draft" && "$hg15_r" == "OPEN BEHIND" ]]; then
  pass "HG15b the loop's state read appends ' draft' for a draft and nothing otherwise"
else fail "HG15b loop state read: jq='$hg15_jq' draft='$hg15_d' ready='$hg15_r'"; fi

# MUTATION ROWS (in-suite, permanent): each mutant of the SUT must turn its scenario red; the control is the real SUT. Each
# mutation is asserted to differ from the SUT and to land inside queue_wait_gate, so a no-op replace cannot read as a catch.
qw_scenario() {  # <kind: q1|r3|q1f|hang|numfail|ctl|r6|f1|f1b|f3|f4|f5r|f5v|f6|f7 | the #10832 kinds: n1s n1w n2s n2s_h n2w n2l n3a n4s n4w n5 n6 n11 n12 s1 ctlq f5ctl c1 c1_norec c7, and the #10948 kinds: n3c n2u n4len n13 n14s n14l n15s n15l n16 n17 bogs bogw bogl lsa..lsf> → 0 iff the scenario holds against $QW_SUT
  local kind="$1" ok=1
  case "$kind" in
    q1) qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"; q1_ok && ok=0 ;;
    r3) qw_run queue dequeued "OPEN BEHIND" "OPEN CLEAN"; r3_ok && ok=0 ;;
    q1f) qw_run queue_first notqueued "OPEN BEHIND" "OPEN BEHIND"; q1_ok && ok=0 ;;
    hang) PR_QUEUE_TIMEOUT=1 PR_QUEUE_ATTEMPTS=1 qw_run hang notqueued "OPEN BEHIND" "OPEN CLEAN"
          [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && grep -q 'rc=124' "$QW_D/out" && ok=0 ;;
    numfail) qw_run numfail notqueued "OPEN BEHIND" "OPEN CLEAN"; [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && ok=0 ;;
    ctl) qw_run ctl notqueued "OPEN BEHIND" "OPEN CLEAN"; [[ "$QW_RC" -eq 4 ]] && ! grep -q $'\033' "$QW_D/out" && ok=0 ;;
    r6) qw_run flip notqueued "OPEN BEHIND" "OPEN BEHIND" --max-attempts 2; r6_ok && ok=0 ;;
    f1) fw_run bare notqueued "$FQ" queue; f1_ok && ok=0 ;;
    f1b) fw_run bare notqueued "ok:OPEN UNKNOWN:armed" queue; f1_ok && ok=0 ;;
    f3) fw_run bare dequeued "ok:OPEN BEHIND:disarmed" queue; fsync_ok && ok=0 ;;
    f4) fw_run bare notqueued "ok:OPEN DIRTY:armed" queue; fsync_ok && ok=0 ;;
    f5r) fw_run bare notqueued "$FQ" fail; fgh_ok && ok=0 ;;
    f5v) fw_run bare notqueued fail queue; fgh_ok && ok=0 ;;
    f6) fw_run bare notqueued "$FQ" queue --fence; f6_ok && ok=0 ;;
    f7) QW_D=""; f7_ok && ok=0 ;;
    n1s) QBASE=develop QRULES_BRANCH=develop fw_run bare notqueued "$FQ" queue; n1s_ok && ok=0 ;;
    n1w) QBASE=develop QRULES_BRANCH=develop fw_run wait notqueued "$FQ" queue; n1w_ok && ok=0 ;;
    n2s) QBASE=develop QRULES_BRANCH=main fw_run bare notqueued "$FQ" queue; n2s_ok && ok=0 ;;
    n2s_h) QRULES_IGNORE_BRANCH=1 QBASE=develop QRULES_BRANCH=main fw_run bare notqueued "$FQ" queue; n2s_ok && ok=0 ;;
    n2w) QBASE=develop QRULES_BRANCH=main fw_run wait notqueued "$FQ" queue; n2w_ok && ok=0 ;;
    n2l) QBASE=develop QRULES_BRANCH=main qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"; n2l_ok && ok=0 ;;
    n3a) QBASE=release/1.x QRULES_BRANCH=release/1.x fw_run bare notqueued "$FQ" queue; n3_ok 'release%2F1.x' && ok=0 ;;
    n4s) n4s_one 'a?b' && ok=0 ;;
    n4w) n4w_one 'a?b' && ok=0 ;;
    n5) QW_D=""; n5_ok && ok=0 ;;
    n6) QBASE=develop QRULES_BRANCH=develop qw_run queue notqueued "OPEN BEHIND" "OPEN CLEAN"; n6_ok && ok=0 ;;
    n11) n11_ok && ok=0 ;;
    n12) QW_D=""; n12_ok && ok=0 ;;
    s1) QW_D=""; QW_RC=0; s1_ok "${QW_SUT:-$SUT}" && ok=0 ;;
    ctlq) qs_run gqlctl; qs_ctl_ok && ok=0; QW_D=""; QW_RC="$QS_RC"; rm -rf "$QSD" ;;
    f5ctl) fw_run bare notqueued ctl queue; fgh_ok && ok=0 ;;
    n3c) n3c_ok && ok=0 ;;
    n4len) n4s_one "$B256" && ok=0 ;;
    n2u) n2u_ok && ok=0 ;;
    n13) n13_ok && ok=0 ;;
    n14s) n14s_ok && ok=0 ;;
    n14l) n14l_ok && ok=0 ;;
    n15s) n15s_ok && ok=0 ;;
    n15l) n15l_ok && ok=0 ;;
    n16) n16_ok && ok=0 ;;
    n17) n17_ok && ok=0 ;;
    bogs) bog_run step; bogs_ok && ok=0 ;;
    bogw) bog_run wait; bogw_ok && ok=0 ;;
    bogl) bog_run loop; bogl_ok && ok=0 ;;
    lsa) lsan_a && ok=0 ;;
    lsb) lsan_b && ok=0 ;;
    lsc) lsan_c && ok=0 ;;
    lsd) lsan_d && ok=0 ;;
    lse) lsan_e && ok=0 ;;
    lsf) lsan_f && ok=0 ;;
    lsg) lsan_g && ok=0 ;;
    lsh) lsan_h && ok=0 ;;
    c1) QW_D=""; QW_RC=0; c1_check && ok=0 ;;
    c1_norec) QW_D=""; QW_RC=0; QSHIM_NOREC=1 c1_check && ok=0 ;;
    c7) QW_D=""; QW_RC=0; c7_check && ok=0 ;;
    *) echo "FATAL: qw_scenario: unknown kind '$kind'" >&2; exit 97 ;;
  esac
  qw_done
  return "$ok"
}
QW_SUT=""
if qw_scenario q1 && qw_scenario r3 && qw_scenario q1f && qw_scenario hang && qw_scenario numfail && qw_scenario ctl; then
  pass "mutation control: the real SUT satisfies the queue-armed, disarmed, merge_queue-first, hang and exit-1 scenarios"
else fail "mutation control: the real SUT fails one of the mutation scenarios"; fi
SUT_SRC="$(cat "$SUT")"
qw_mutant() {  # <label> <scenario> <old> <new>
  local label="$1" kind="$2" old="$3" new="$4" md mut
  [[ "$SUT_SRC" == *"$old"* ]] || { fail "mutation '$label': the anchor text is absent from the SUT (fix the row)"; return; }
  # a first-match replace must land where intended: the WHOLE anchor occurs exactly once in the SUT, or the row is wrong
  rest="${SUT_SRC//"$old"/}"
  [[ $(( (${#SUT_SRC} - ${#rest}) / ${#old} )) -eq 1 ]] || { fail "mutation '$label': the anchor occurs more than once in the SUT, so a first-match replace may land outside the predicate (fix the row)"; return; }
  md="$(mktemp -d "$TMPDIR/sync-qwmut.XXXXXXXX")"; FIXTURES+=("$md"); assert_fixture_dir "$md"
  mut="$md/sync-pr-behind.sh"; printf '%s\n' "${SUT_SRC/"$old"/"$new"}" > "$mut"
  if cmp -s "$mut" "$SUT"; then fail "mutation '$label': the mutant equals the SUT"; rm -rf "$md"; return; fi
  QW_SUT="$mut"
  if qw_scenario "$kind"; then fail "mutation '$label' SURVIVED: the '$kind' scenario stayed green"
  elif [[ "$QW_RC" -eq 2 || "$QW_RC" -eq 127 ]]; then fail "mutation '$label': the mutant does not RUN (rc $QW_RC), so 'caught' would be an instrument error"
  else pass "mutation '$label' caught by the '$kind' scenario"; fi
  QW_SUT=""; rm -rf "$md"
}
qw_mutant "delete the queue_wait_gate call" q1 $'  queue_wait_gate "$state_line"\n' ''
qw_mutant "drop the armed condition (rule only)" r3 $'  [[ "$am" == armed ]] || return 0\n' ''
qw_mutant "read the first rule instead of selecting .type == merge_queue" q1 '[.[] | select(.type == "merge_queue")]' '[.[0] | select(.type == "merge_queue")]'
qw_mutant "read the second rule instead of selecting .type == merge_queue" q1f '[.[] | select(.type == "merge_queue")]' '[.[1] | select(.type == "merge_queue")]'
qw_mutant "drop the timeout wrapper on the rules read" hang $'    out="$(${to[@]+"${to[@]}"} bash -c \'gh api "repos/' $'    out="$(bash -c \'gh api "repos/'
qw_mutant "echo the rules-read cause unsanitised" ctl $'  detail="$(printf \'%s\' "$detail" | qb_clean)"\n' ''
qw_mutant "grade the rules read on stdout alone (drop the rc clause)" numfail $'  if [[ "$rc" -eq 0 && "$out" =~ ^[0-9]{1,6}$ ]]; then\n    if (( 10#$out' $'  if [[ "$out" =~ ^[0-9]{1,6}$ ]]; then\n    if (( 10#$out'
if qw_scenario f1 && qw_scenario f1b && qw_scenario f3 && qw_scenario f4 && qw_scenario f5r && qw_scenario f5v && qw_scenario f6 && qw_scenario r6 && qw_scenario f7; then
  pass "mutation control: the real SUT satisfies the flagless --step scenarios (F1, F1b, F3, F4, F5 rules/pr view, F6, R6, F7)"
else fail "mutation control: the real SUT fails one of the flagless --step scenarios"; fi
# Guard 1 mutation matrix (plan): every anchor is a literal line of the guard, occurs once in the SUT, and the mutant must RUN.
qw_mutant "delete the flagless --step guard call" f1 $'    step_guard\n' $'    :\n'
qw_mutant "treat DIRTY like BEHIND (the BEHIND/UNKNOWN-only boundary widened)" f4 ' && "$1" != *DIRTY* ]] || return 0' ' || "$1" == *DIRTY* ]] || return 0'
qw_mutant "drop the armed condition (bare --step)" f3 $'  [[ "$am" == armed ]] || return 0\n' ''
qw_mutant "an unreadable rules read is read as proceed" f5r $'  QW_VERDICT=unreadable; QW_DETAIL="rule read failed after' $'  QW_VERDICT=proceed; QW_DETAIL="rule read failed after'
qw_mutant "an unreadable pr view is read as proceed" f5v $'  if [[ "$rc" -eq 0 ]] && qb_match "$out" \'^(OPEN|CLOSED|MERGED) [A-Z_]+ (armed|disarmed) [^[:space:]]*$\'; then\n' $'  if true; then\n'
qw_mutant "--fence runs the guard anyway" f6 $'  if [[ "$FENCE" != 1 ]]; then\n' $'  if true; then\n'
qw_mutant "evaluate the predicate only on the first standalone attempt" r6 $'  queue_wait_gate "$state_line"\n' $'  [[ "$attempt" -gt 1 ]] || queue_wait_gate "$state_line"\n'
qw_mutant "accept --fence without --step" f7 $'if [[ "$FENCE" == 1 && "$MODE" != step ]]; then usage_err "--fence is only valid with --step"; fi\n' ''
qw_mutant "accept two mode flags" f7 $'if [[ "$NMODE" -gt 1 ]]; then usage_err "at most one of --step, --queue-state, --queue-wait"; fi\n' ''
qw_mutant "drop UNKNOWN from the predicate" f1b ' || "$1" == *UNKNOWN* )' ' )'
# =============================================================================
# #10832 (epic #9454, ADR-270 residual 6): the merge-queue rules read judges the PR against its OWN base branch, and the
# PR_QUEUE_* clamps and the stderr sanitiser each exist once. Written tests-first: the rows below that the unchanged script cannot
# satisfy fail on a BEHAVIOURAL message (the request path it sent, the exit code it returned, the text it printed); the
# green-before guard rows and the characterization rows pass before and after. Row ids (one pass() each):
#   characterization  C1-C7                      (timeout / attempts / nap clamps, one site each, boundary values)
#   sentinels         S1 (one sanitiser, one env read per variable, one qb_bounds call per reader), S2 (no literal main base)
#   RED base rows     N1s N1w N2s N2w N2l N2u N3a N3b N4s N4w N4l N6 N6b N7c N11 N12
#   green-before      N5a N5b N5c N5d N7a N7b N8 N9 N10
#   mutants/harness   G1-1..G1-14, G1-H1, G2-1, G2-3..G2-8, G2-H2, and two controls (the real script satisfies the scenarios)
# Stub knobs (request-shape-compatible, unset after every run): QBASE (the PR's base, default main; QBASE= is the empty base),
# QRULES_BRANCH (the branch whose rules carry the merge_queue rule, default main; any other branch reads []), QHEAD_LEGACY=1 (the
# head read answers the bare head even when baseRefName is asked), QSHIMS=1 (recording timeout/sleep shims, characterization only).
# =============================================================================
# Recording shims. `timeout` logs the numeric bound and WHICH gh call it wrapped, then execs the REAL timeout/gtimeout (resolved to an
# absolute path before the shim dir leads PATH); `sleep` only logs (nine seconds of dead wall-clock otherwise). They are installed
# only into characterization fixtures: the hang stubs `exec sleep N` through PATH and a log-only sleep would defeat them.
CHAR_TO="$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null || true)"
CHAR_OK=1
if [[ "$CHAR_TO" != /* ]]; then
  CHAR_OK=0
  echo "  SKIP (loud): neither timeout nor gtimeout is installed, so the recording shim cannot wrap the real one: rows C1-C7, G2-8 and G2-H2 are SKIPPED, not verified" >&2
fi
install_char_shims() {  # <bin>
  local bin="$1" rec
  assert_fixture_dir "$bin"
  mkdir -p "$bin"
  : > "$bin/shim-calls"
  rec='echo "timeout $3 $site" >> "$(cd "$(dirname "$0")" && pwd)/shim-calls"'
  if [[ -n "${QSHIM_NOREC:-}" ]]; then rec=':'; fi
  cat > "$bin/timeout" <<EOF
#!/usr/bin/env bash
# argv: -k 2 <secs> bash -c '<script>' _ ...   (the SUT's wrapper shape)
site=other
case "\${6:-}" in
  *"gh api graphql"*) site="gh api graphql" ;;
  *'gh api "repos'*) site="gh api repos" ;;
  *"gh pr view"*) site="gh pr view" ;;
esac
$rec
exec "$CHAR_TO" "\$@"
EOF
  cat > "$bin/sleep" <<'EOF'
#!/usr/bin/env bash
echo "sleep $*" >> "$(cd "$(dirname "$0")" && pwd)/shim-calls"
EOF
  chmod +x "$bin/timeout" "$bin/sleep"
}
with_unset() {  # <VAR> <cmd…> — run <cmd…> with VAR unset, then restore it
  local v="$1" had=0 sv="" r; shift
  if [[ -n "${!v+x}" ]]; then had=1; sv="${!v}"; fi
  unset "$v"; "$@"; r=$?
  if [[ "$had" == 1 ]]; then export "$v=$sv"; fi
  return "$r"
}
shim_vals() {  # <dir> <line-regex> → the numeric argument of every matching shim line, space-joined (empty when none)
  { grep -E -e "$2" "$1/bin/shim-calls" 2>/dev/null || true; } | awk '{printf "%s%s", (n++ ? " " : ""), $2}'
}
# ch_qs <gql-mode> [VAR=val…] — one `--queue-state` run from outside any repository with the shims; the three PR_QUEUE_* variables are
# unset unless given. Leaves the fixture in CH_D and the exit code in CH_RC. QW_SUT overrides the script (mutant rows).
ch_qs() {
  local gm="$1"; shift
  CH_D="$(mktemp -d "$TMPDIR/sync-ch.XXXXXXXX")"; FIXTURES+=("$CH_D")
  QPR="$QUEUE_PR" install_gh_forbidden "$CH_D/bin" "$gm"
  install_char_shims "$CH_D/bin"
  ( cd "$CH_D" && env -u PR_QUEUE_TIMEOUT -u PR_QUEUE_ATTEMPTS -u PR_QUEUE_RETRY_SLEEP GIT_CEILING_DIRECTORIES="$(dirname "$CH_D")" "$@" PATH="$CH_D/bin:$PATH" \
      bash "${QW_SUT:-$SUT}" "$QUEUE_PR" --queue-state ) >"$CH_D/out" 2>"$CH_D/err"
  CH_RC=$?; collect "$CH_D/out" "$CH_D/err"
}
# ch_settled [VAR=val…] — a marker-dequeue `--queue-state` run INSIDE a worktree (the pre-seeded seen-queued marker plus a not-queued
# answer makes the first read a dequeue candidate, so queue_read_settled naps and re-reads).
ch_settled() {
  CH_D="$(mktemp -d "$TMPDIR/sync-ch.XXXXXXXX")"; FIXTURES+=("$CH_D")
  make_pair "$CH_D"
  QPR="$QUEUE_PR" install_gh_forbidden "$CH_D/bin" notqueued
  install_char_shims "$CH_D/bin"
  touch "$CH_D/work/.git/pr-queue-seen-$QUEUE_PR"
  ( cd "$CH_D/work" && assert_in_fixture "$CH_D/work" && env -u PR_QUEUE_TIMEOUT -u PR_QUEUE_ATTEMPTS -u PR_QUEUE_RETRY_SLEEP "$@" PATH="$CH_D/bin:$PATH" \
      bash "${QW_SUT:-$SUT}" "$QUEUE_PR" --queue-state ) >"$CH_D/out" 2>"$CH_D/err"
  CH_RC=$?; collect "$CH_D/out" "$CH_D/err"
}
# The characterization predicates (each returns 0 iff the table holds; CH_WHY names the bad cases). They are shared by the rows C1-C7 and
# by the mutant / harness scenarios, so a row and its scenario can never disagree.
c1_check() {  # timeout via --queue-state: the numeric bound the wrapper ran under
  local v want got bad=""
  while read -r v want; do
    if [[ "$v" == unset ]]; then ch_qs notqueued </dev/null; else ch_qs notqueued "PR_QUEUE_TIMEOUT=$v" </dev/null; fi
    got="$(shim_vals "$CH_D" '^timeout [0-9a-z]+ gh api graphql$')"
    [[ "$got" == "$want" ]] || bad+="[$v: ran under '${got:-no recorded call}', want $want] "
    rm -rf "$CH_D"
  done <<'EOT'
unset 10
7 7
0 10
00 10
07 10
abc 10
9999 9999
10000 10
EOT
  CH_WHY="$bad"; [[ -z "$bad" ]]
}
c2_check() {  # attempts via a failing rules read: the number of rules calls
  local v want got bad=""
  while read -r v want; do
    if [[ "$v" == unset ]]; then fw_run wait notqueued "$FQ" fail </dev/null; else PR_QUEUE_ATTEMPTS="$v" fw_run wait notqueued "$FQ" fail </dev/null; fi
    got="$(fw_n 'rules/branches')"
    [[ "$got" == "$want" ]] || bad+="[$v: $got rules call(s), want $want] "
    qw_done
  done <<'EOT'
unset 2
1 1
3 3
0 2
abc 2
9 9
10 2
EOT
  CH_WHY="$bad"; [[ -z "$bad" ]]
}
c3_check() {  # nap via queue_wait_eval on a failing rules read: the sleep argument between the attempts
  local v want got bad=""
  while read -r v want; do
    if [[ "$v" == unset ]]; then QSHIMS=1 with_unset PR_QUEUE_RETRY_SLEEP fw_run wait notqueued "$FQ" fail </dev/null
    else QSHIMS=1 PR_QUEUE_RETRY_SLEEP="$v" fw_run wait notqueued "$FQ" fail </dev/null; fi
    got="$(shim_vals "$QW_D" '^sleep ')"
    [[ "$got" == "$want" ]] || bad+="[$v: slept '${got:-never}', want $want] "
    qw_done
  done <<'EOT'
unset 2
5 5
0 0
abc 2
999 999
1000 2
-1 2
EOT
  CH_WHY="$bad"; [[ -z "$bad" ]]
}
c4_check() {  # timeout through --queue-wait's pr view (a disarmed run: the snapshot is the only read)
  QSHIMS=1 PR_QUEUE_TIMEOUT=7 fw_run wait notqueued "ok:OPEN BEHIND:disarmed" queue </dev/null
  CH_WHY="timeouts=$(shim_vals "$QW_D" '^timeout ')"
  [[ "$(shim_vals "$QW_D" '^timeout [0-9]+ gh pr view$')" == 7 && "$(shim_vals "$QW_D" '^timeout ')" == 7 ]]
}
c5_check() {  # timeout through the rules read (armed BEHIND: the snapshot AND the rules read are wrapped)
  QSHIMS=1 PR_QUEUE_TIMEOUT=7 fw_run wait notqueued "$FQ" queue </dev/null
  CH_WHY="timeouts=$(shim_vals "$QW_D" '^timeout ')"
  [[ "$(shim_vals "$QW_D" '^timeout [0-9]+ gh api repos$')" == 7 && "$(shim_vals "$QW_D" '^timeout [0-9]+ gh pr view$')" == 7 ]]
}
c6_check() {  # attempts through queue_state_read (a failing GraphQL read)
  ch_qs gqlfail PR_QUEUE_ATTEMPTS=3 </dev/null
  CH_WHY="rc=$CH_RC reads=$(cat "$CH_D/bin/gql-count" 2>/dev/null || echo 0)"
  [[ "$CH_RC" -eq 4 && "$(cat "$CH_D/bin/gql-count" 2>/dev/null || echo 0)" == 3 ]]
}
c7_check() {  # nap through queue_read_settled (the marker-dequeue run): a set value and an invalid one
  local v want got bad=""
  while read -r v want; do
    ch_settled "PR_QUEUE_RETRY_SLEEP=$v" </dev/null
    got="$(shim_vals "$CH_D" '^sleep ')"
    [[ "$got" == "$want" && "$(head -c 8 "$CH_D/out")" == dequeued ]] || bad+="[$v: slept '${got:-never}' out='$(head -c 40 "$CH_D/out")', want $want then dequeued] "
    rm -rf "$CH_D"
  done <<'EOT'
7 7
abc 2
EOT
  CH_WHY="$bad"; [[ -z "$bad" ]]
}
char_row() {  # <id> <check-fn> <what>
  if [[ "$CHAR_OK" -ne 1 ]]; then fail "$1 needs timeout or gtimeout, neither is on this host: $3"; return; fi
  if "$2"; then pass "$1 $3"; else fail "$1 $3 — ${CH_WHY:-}"; fi
}
char_row C1 c1_check "timeout clamp via --queue-state (unset, 7, 0, 00, 07, abc, 9999, 10000 run under 10, 7, 10, 10, 10, 10, 9999, 10)"
char_row C2 c2_check "attempts clamp via a failing rules read (unset, 1, 3, 0, abc, 9, 10 make 2, 1, 3, 2, 2, 9, 2 reads)"
char_row C3 c3_check "nap clamp via queue_wait_eval (unset, 5, 0, abc, 999, 1000, -1 sleep 2, 5, 0, 2, 999, 2, 2)"
char_row C4 c4_check "timeout reaches the pr view of --queue-wait (PR_QUEUE_TIMEOUT=7 wraps exactly one read in 7)"
char_row C5 c5_check "timeout reaches the rules read (PR_QUEUE_TIMEOUT=7 wraps the pr view and the rules read in 7)"
char_row C6 c6_check "attempts reach queue_state_read (PR_QUEUE_ATTEMPTS=3 on a failing GraphQL read makes 3 reads)"
char_row C7 c7_check "nap reaches queue_read_settled (7 sleeps 7, abc sleeps 2, then the dequeue is reported)"

# --- S1 / S2: one helper, one sanitiser, and no literal main base (counted over the code: comments and the USAGE heredoc stripped) ---
strip_sut() { { awk '/<<.USAGE.$/{doc=1; next} doc&&/^USAGE$/{doc=0; next} doc{next} {print}' "$1" | grep -vE '^[[:space:]]*#'; } || true; }
sen_count() { strip_sut "$1" | { grep -oF -- "$2" || true; } | wc -l | tr -d ' '; }   # exact count: grep -oF (one hit per occurrence), tr -d ' ' (macOS wc pads), never `|| echo 0`
fn_code() { awk -v fn="$2" '$0 ~ "^" fn "\\(\\) \\{" {f=1} f{print} f && /^\}/ {exit}' "$1" | grep -vE '^[[:space:]]*#' || true; }   # the code of one function (comments stripped)
sen_fn_count() { fn_code "$1" "$2" | { grep -oF -- "$3" || true; } | wc -l | tr -d ' '; }
s1_ok() {  # <file> → 0 iff exactly one sanitiser, one env read per variable, no $VAR spelling, one qb_bounds call in each of the four readers
  local f="$1" v n fn bad=""
  n="$(sen_count "$f" "tr -c '[:alnum:] ._:/=-'")"; [[ "$n" == 1 ]] || bad+="[sanitiser x$n] "
  for v in PR_QUEUE_TIMEOUT PR_QUEUE_ATTEMPTS PR_QUEUE_RETRY_SLEEP; do
    n="$(sen_count "$f" "{$v")"; [[ "$n" == 1 ]] || bad+="[\${$v x$n] "
    n="$(sen_count "$f" "\$$v")"; [[ "$n" == 0 ]] || bad+="[\$$v x$n] "
  done
  for fn in queue_state_read queue_read_settled queue_wait_eval qw_snapshot; do
    n="$(sen_fn_count "$f" "$fn" qb_bounds)"; [[ "$n" == 1 ]] || bad+="[qb_bounds in $fn x$n] "
  done
  S1_WHY="$bad"; [[ -z "$bad" ]]
}
s2_ok() {  # <file> → 0 iff no rules/branches/main literal and exactly one rules/branches/ read
  local f="$1" a b
  a="$(sen_count "$f" 'rules/branches/main')"; b="$(sen_count "$f" 'rules/branches/')"
  S2_WHY="rules/branches/main x$a (want 0), rules/branches/ x$b (want 1)"
  [[ "$a" == 0 && "$b" == 1 ]]
}
S_EMPTY="$(mktemp "$TMPDIR/sync-empty.XXXXXXXX")"; FIXTURES+=("$S_EMPTY")
if s1_ok "$SUT" && ! s1_ok "$S_EMPTY"; then
  pass "S1 one sanitiser, one env read per PR_QUEUE_* variable and one qb_bounds call in each reader (and the census fails on an empty file)"
else
  fail "S1 helper census on the real script: ${S1_WHY:-ok} (the census must also FAIL on an empty file: empty-file verdict=$(s1_ok "$S_EMPTY" && echo PASSED || echo failed))"
fi
if s2_ok "$SUT"; then pass "S2 the rules read has no literal main base (0 rules/branches/main, 1 rules/branches/)"
else fail "S2 literal base: $S2_WHY"; fi

# --- the base rows -----------------------------------------------------------------------------------------------------------
# Every row builds one fresh fixture per run (fw_run: flagless --step / --queue-wait; qw_run: the standalone loop) and asserts the exact
# request in rules-calls, never an echoed string. NB_WHY-style messages name what was OBSERVED (path, rc, text), not that an anchor is absent.
nb_why() { echo "rc=${QW_RC:-?} moved=${QW_MOVED:-?} rules=$(qw_rulescalls) paths=$({ cat "$QW_D/bin/rules-calls" 2>/dev/null || true; } | tr '\n' ',' | sed -E 's/api //g; s/ --jq [^,]*//g' | cut -c1-120) out=$(tr '\n' ' ' < "$QW_D/out" 2>/dev/null | cut -c1-200 | cat -v)"; }
nb_gitrec() { grep -q '^rev-parse' "$QW_D/bin/git-calls" 2>/dev/null; }   # the recording shim provably recorded (the queue gate always runs rev-parse)
nb_rules_clean() { [[ ! -s "$QW_D/bin/rules-refusals" ]]; }               # the rules stub never refused an unparseable path
nb_path() { [[ "$(qw_rulescalls)" == 1 ]] && grep -qF "repos/o/r/rules/branches/$1?per_page=100" "$QW_D/bin/rules-calls" 2>/dev/null; }   # exactly one read, of this request
nb_noesc() { ! grep -q $'\033' "$QW_D/out" "$QW_D/err" 2>/dev/null; }
nb_tagline() { grep -m1 '^\[pr-behind-sync\] kind=gh rc=4 — ' "$QW_D/out" 2>/dev/null || true; }
nb_foreign_text() {  # <base> [<state>] → the kind=gh line is the non-main refusal: LEADS with NOT A TRANSIENT ERROR, echoes the real state, names the base, origin/main, no disarm-first or retarget advice
  local line st="${2:-BEHIND}"; line="$(nb_tagline)"
  [[ "$line" == "[pr-behind-sync] kind=gh rc=4 — NOT A TRANSIENT ERROR"* && "$line" == *"armed and $st on base '$1'"* && "$line" == *"origin/main"* \
     && "$line" != *[Dd]isarm\ first* && "$line" != *[Rr]etarget* \
     && "$line" != *"pr view snapshot read failed"* && "$line" != *"merge-queue rule read failed"* ]]
}
nb_cause_ok() {  # <raw base> → the kind=gh line names the badbase cause and the SANITISED, 60-character-truncated base
  local b="$1" clean line; line="$(nb_tagline)"
  [[ "$line" == *"base branch"* && "$line" != *"pr view snapshot read failed"* && "$line" != *"merge-queue rule read failed"* ]] || return 1
  # the badbase text LEADS with the not-transient reading, says to sync by hand against the PR's base, and never advises retargeting
  [[ "$line" == "[pr-behind-sync] kind=gh rc=4 — NOT A TRANSIENT ERROR - "* && "$line" == *"sync by hand against the PR's base branch"* && "$line" != *[Rr]etarget* ]] || return 1
  if [[ -n "$b" ]]; then
    clean="$(printf '%s' "$b" | LC_ALL=C tr -c '[:alnum:] ._:/=-' '?' | cut -c1-60)"
    [[ "${line#*base branch}" == *"$clean"* ]] || return 1
    if [[ "${#b}" -gt 60 && "$line" == *"${clean}a"* ]]; then return 1; fi   # the base was not truncated to 60 characters
  fi
  return 0
}
n1s_ok() { f1_ok && [[ "$(fw_n '^pr view')" == 1 ]] && nb_path develop && nb_rules_clean; }
n1w_ok() { [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == queue_wait && ! -s "$QW_D/err" && "$(fw_n '^pr view')" == 1 && "$(fw_n '^api graphql')" == 0 ]] && nb_path develop && nb_rules_clean; }
n2s_ok() { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_foreign_text develop "${1:-BEHIND}" && ! qw_wrote && nb_gitrec && nb_noesc && [[ "$(fw_n '^pr view')" == 1 ]] && nb_path develop && nb_rules_clean; }
n2w_ok() { n1w_ok; }
n2l_ok() { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_foreign_text develop && ! qw_wrote && nb_gitrec && ! grep -q 'auto-sync [0-9]* pushed' "$QW_D/out" && nb_path develop && nb_rules_clean; }
n3_ok() { f1_ok && nb_path "$1" && nb_rules_clean; }   # <encoded base>
n6_ok() { [[ "$QW_RC" -eq 0 && "$QW_MOVED" == no ]] && grep -qE "$QW_LINE" "$QW_D/out" && ! qw_wrote && nb_gitrec && nb_path develop && nb_rules_clean; }
n6b_ok() { [[ "$QW_RC" -eq 0 ]] && grep -qE "$QW_LINE" "$QW_D/out" && [[ "$(grep -c 'auto-sync [0-9]* pushed' "$QW_D/out")" == 1 ]] && nb_path develop && nb_rules_clean; }
n4s_one() {  # <raw base> → the flagless --step answers kind=gh rc=4 NAMING the cause, zero rules calls, nothing moved, no ESC byte
  QBASE="$1" fw_run bare notqueued "$FQ" none </dev/null
  [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_cause_ok "$1" && [[ "$(qw_rulescalls)" == 0 ]] && ! qw_wrote && nb_noesc && nb_rules_clean
}
n4w_one() {  # <raw base> → --queue-wait prints exactly one line, queue_wait (never kind=gh: the hook would sync anyway), zero rules calls
  QBASE="$1" fw_run wait notqueued "$FQ" none </dev/null
  [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == queue_wait && ! -s "$QW_D/err" && "$(qw_rulescalls)" == 0 && "$(fw_n '^pr view')" == 1 ]] && nb_rules_clean
}
n4l_one() {  # <empty|legacy> → the standalone loop with an empty base (or a legacy single-token head read) answers kind=gh rc=4 with the cause
  if [[ "$1" == empty ]]; then QBASE='' qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"; else QHEAD_LEGACY=1 qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"; fi
  [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_cause_ok '' && [[ "$(qw_rulescalls)" == 0 ]] && ! qw_wrote && ! grep -q 'auto-sync [0-9]* pushed' "$QW_D/out" && nb_rules_clean
}
HAVE_UTF8=0; LOCALES="$(locale -a 2>/dev/null || true)"; if grep -qiE '^en_US\.utf-?8$' <<<"$LOCALES"; then HAVE_UTF8=1; fi
n11_ok() {  # an accented base is rejected under a UTF-8 locale (the LC_ALL=C pin is load-bearing: [A-Za-z] accepts it there)
  [[ "$HAVE_UTF8" == 1 ]] || return 0
  LC_ALL=en_US.UTF-8 QBASE='é' fw_run bare notqueued "$FQ" none </dev/null
  [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_cause_ok 'é' && [[ "$(qw_rulescalls)" == 0 ]] && ! qw_wrote
}
n12_ok() {  # legal base names that read like the armed bit are still judged armed; the legacy three-token snapshot answer fails closed
  local b bad=""
  for b in armed disarmed OPEN BEHIND; do
    QBASE="$b" QRULES_BRANCH="$b" fw_run bare notqueued "$FQ" queue </dev/null
    n3_ok "$b" || bad+="[base $b: $(nb_why | cut -c1-110)] "
    qw_done
  done
  fw_run bare notqueued "raw:OPEN BEHIND armed" queue </dev/null
  { fgh_ok && grep -q 'pr view snapshot read failed' "$QW_D/out"; } || bad+="[legacy three-token answer accepted: $(nb_why | cut -c1-110)] "
  qw_done
  N12_WHY="$bad"; [[ -z "$bad" ]]
}
n5ab_one() {  # <base> → a disarmed PR syncs at flagless --step and --queue-wait prints proceed, with zero rules calls
  QBASE="$1" fw_run bare dequeued "ok:OPEN BEHIND:disarmed" queue </dev/null
  if ! { fsync_ok && [[ "$(qw_rulescalls)" == 0 ]]; }; then N5_WHY="step: $(nb_why)"; qw_done; return 1; fi
  qw_done
  QBASE="$1" fw_run wait notqueued "ok:OPEN BEHIND:disarmed" queue </dev/null
  if ! { [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == proceed && "$(qw_rulescalls)" == 0 ]]; }; then N5_WHY="wait: $(nb_why)"; qw_done; return 1; fi
  qw_done; return 0
}
n5c_one() {  # a CLEAN armed PR with an odd base syncs with zero rules calls (the base is never read outside the armed BEHIND predicate)
  QBASE='rel+1' fw_run bare notqueued "ok:OPEN CLEAN:armed" queue </dev/null
  if fsync_ok && [[ "$(qw_rulescalls)" == 0 ]]; then qw_done; return 0; fi
  N5_WHY="$(nb_why)"; qw_done; return 1
}
n5_ok() { n5ab_one 'rel+1' && n5c_one && n5ab_one armed; }
n8_ok() {  # snapshot answers with extra tokens or whitespace in the base fail closed (both runners)
  local raw bad=""
  for raw in 'OPEN BEHIND armed develop extra' 'OPEN BEHIND armed a b'; do
    fw_run bare notqueued "raw:$raw" queue </dev/null
    { fgh_ok && grep -q 'pr view snapshot read failed' "$QW_D/out"; } || bad+="[step '$raw': $(nb_why | cut -c1-100)] "
    qw_done
    fw_run wait notqueued "raw:$raw" queue </dev/null
    { [[ "$QW_RC" -eq 4 ]] && grep -qE '^\[pr-behind-sync\] kind=gh rc=4 — ' "$QW_D/out" && ! grep -qxE 'queue_wait|proceed' "$QW_D/out"; } || bad+="[wait '$raw': $(nb_why | cut -c1-100)] "
    qw_done
  done
  N8_WHY="$bad"; [[ -z "$bad" ]]
}
qs_ctl_ok() { [[ "$QS_RC" -eq 4 ]] && grep -q 'kind=gh rc=4' "$QSD/out" && ! grep -q $'\033' "$QSD/out" "$QSD/err" && [[ "$(grep -c '^\[pr-behind-sync\]' "$QSD/out")" -eq 1 ]]; }
N4_BASES=('feat%2Fx' 'a?b' 'a..b' 'x.lock' 'a.lock/b' 'a//b' 'a/./b' 'a/' '-x' '.x' 'a/-x' 'rel+1' 'a@b' '{branch}' $'esc\033[31mx' "$(printf 'a%.0s' $(seq 1 70))?" "$(printf 'a%.0s' $(seq 1 256))" "$(printf 'a%.0s' $(seq 1 300))" '')

# RED before the change (each fails on a behavioural message against the unchanged script):
# N1: base develop with the queue on develop only. The rules read must name develop.
QBASE=develop QRULES_BRANCH=develop fw_run bare notqueued "$FQ" queue
if n1s_ok; then pass "N1s flagless --step, base develop, queue on develop only: exit 14 kind=queue_wait, one pr view, one rules read of repos/o/r/rules/branches/develop?per_page=100"
else fail "N1s base develop: want exit 14 and one rules read of .../rules/branches/develop?per_page=100; $(nb_why)"; fi
qw_done
QBASE=develop QRULES_BRANCH=develop fw_run wait notqueued "$FQ" queue
if n1w_ok; then pass "N1w --queue-wait, base develop, queue on develop only: prints exactly queue_wait after one rules read of develop"
else fail "N1w --queue-wait base develop: want queue_wait after a rules read of develop; $(nb_why)"; fi
qw_done
# N2: base develop with the queue on main only (the rules the old script reads): the PR is judged against develop, which has no queue, and is refused.
QBASE=develop QRULES_BRANCH=main fw_run bare notqueued "$FQ" queue
if n2s_ok; then pass "N2s flagless --step, base develop, queue on main only: exit 4 kind=gh with the non-main refusal text, nothing fetched, merged or pushed"
else fail "N2s base develop, queue on main only: want exit 4 kind=gh (qw_foreign text naming base 'develop') after a develop read; $(nb_why)"; fi
qw_done
QBASE=develop QRULES_BRANCH=main fw_run wait notqueued "$FQ" queue
if n2w_ok; then pass "N2w --queue-wait, base develop, queue on main only: exactly one line queue_wait, after a rules read of develop (not main)"
else fail "N2w --queue-wait base develop, queue on main only: want exactly queue_wait after a rules read of develop; $(nb_why)"; fi
qw_done
QBASE=develop QRULES_BRANCH=main qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"
if n2l_ok; then pass "N2l standalone loop, base develop, queue on main only: exit 4 kind=gh with the non-main refusal text, nothing fetched, merged or pushed"
else fail "N2l loop base develop, queue on main only: want exit 4 kind=gh (qw_foreign text naming base 'develop'); $(nb_why)"; fi
qw_done
QBASE=develop QRULES_BRANCH=main fw_run bare notqueued "ok:OPEN UNKNOWN:armed" queue
if n2s_ok UNKNOWN; then pass "N2u flagless --step, OPEN UNKNOWN armed, base develop, queue on main only: exit 4 kind=gh like BEHIND"
else fail "N2u UNKNOWN, base develop, queue on main only: want exit 4 kind=gh with the non-main text; $(nb_why)"; fi
qw_done
# N3: slash bases are encoded once (%2F); both are also the must-PASS non-canonical inputs.
QBASE=release/1.x QRULES_BRANCH=release/1.x fw_run bare notqueued "$FQ" queue
if n3_ok 'release%2F1.x'; then pass "N3a base release/1.x with the queue on that branch: refused (14), request path release%2F1.x?per_page=100"
else fail "N3a base release/1.x: want exit 14 and a read of .../rules/branches/release%2F1.x?per_page=100; $(nb_why)"; fi
qw_done
QBASE=feat/x/y QRULES_BRANCH=feat/x/y fw_run bare notqueued "$FQ" queue
if n3_ok 'feat%2Fx%2Fy'; then pass "N3b base feat/x/y (three components) with the queue on that branch: refused (14), request path feat%2Fx%2Fy?per_page=100"
else fail "N3b base feat/x/y: want exit 14 and a read of .../rules/branches/feat%2Fx%2Fy?per_page=100; $(nb_why)"; fi
qw_done
# N4: an unsupported or empty base never reaches a rules request; the cause is named (never a generic pr view failure).
n4_bad=""
for b in "${N4_BASES[@]}"; do n4s_one "$b" || n4_bad+="[${b:0:14}: $(nb_why | cut -c1-120)] "; qw_done; done
if [[ -z "$n4_bad" ]]; then pass "N4s flagless --step, armed BEHIND, ${#N4_BASES[@]} unsupported bases (%, ?, .., .lock, //, /./, trailing /, leading - or ., a/-x, +, @, braces, ESC, over 60, 256 and 300 characters, empty): kind=gh rc=4 naming 'base branch', zero rules calls, nothing moved"
else fail "N4s unsupported bases reached the sync or lost the cause: ${n4_bad:0:700}"; fi
n4_bad=""
for b in "${N4_BASES[@]}"; do n4w_one "$b" || n4_bad+="[${b:0:14}: $(nb_why | cut -c1-120)] "; qw_done; done
if [[ -z "$n4_bad" ]]; then pass "N4w --queue-wait, ${#N4_BASES[@]} unsupported bases: exactly one line queue_wait, rc 0, zero rules calls (kind=gh would make the hook sync anyway)"
else fail "N4w unsupported bases through --queue-wait: want exactly queue_wait and zero rules calls: ${n4_bad:0:700}"; fi
n4_bad=""
for b in empty legacy; do n4l_one "$b" || n4_bad+="[$b: $(nb_why | cut -c1-140)] "; qw_done; done
if [[ -z "$n4_bad" ]]; then pass "N4l standalone loop with an empty base and with a legacy single-token head read: kind=gh rc=4 naming 'base branch', zero rules calls, nothing moved"
else fail "N4l loop with an empty base: want kind=gh rc=4 naming 'base branch' and zero rules calls: $n4_bad"; fi
# N6: the standalone loop gets its base from the widened head read ('feat develop').
QBASE=develop QRULES_BRANCH=develop qw_run queue notqueued "OPEN BEHIND" "OPEN CLEAN"
if n6_ok; then pass "N6 standalone loop, head read 'feat develop', armed BEHIND, queue on develop: kind=queue_wait rc=0, one rules read of develop, nothing moved"
else fail "N6 loop, base develop, queue on develop: want kind=queue_wait rc=0 after a rules read of develop; $(nb_why)"; fi
qw_done
# N6b: --max-attempts 2 documents that the base is resolved ONCE: attempt 1 is a DIRTY non-main PR (syncs, pinned known-wrong, no rules read),
# attempt 2 is armed BEHIND and reads the rules of the same develop base.
QBASE=develop QRULES_BRANCH=develop qw_run queue notqueued "OPEN DIRTY" "OPEN BEHIND" --max-attempts 2
if n6b_ok; then pass "N6b loop --max-attempts 2: attempt 1 (DIRTY) syncs without a rules read, attempt 2 (BEHIND armed) reads develop and answers kind=queue_wait"
else fail "N6b loop second attempt: want one push, then kind=queue_wait after one rules read of develop; $(nb_why)"; fi
qw_done
# N7c: the refusal text names the base where the main text says main.
QBASE=develop QRULES_BRANCH=develop fw_run bare notqueued "$FQ" queue
if f1_ok && grep -q 'and develop has a merge queue' "$QW_D/out" && ! grep -q 'and main has a merge queue' "$QW_D/out"; then
  pass "N7c the queue_wait refusal for base develop says 'and develop has a merge queue' (where the main text says main)"
else fail "N7c refusal text for base develop: want 'and develop has a merge queue'; $(nb_why)"; fi
qw_done
# N11 / N12
if [[ "$HAVE_UTF8" -ne 1 ]]; then
  echo "  SKIP (loud): locale en_US.UTF-8 is not installed; N11 and G1-13 cannot discriminate and are SKIPPED, not verified" >&2
  pass "N11 SKIPPED (locale en_US.UTF-8 unavailable): an accented base is rejected under a UTF-8 locale"
elif n11_ok; then pass "N11 an accented base under LC_ALL=en_US.UTF-8 is rejected (kind=gh rc=4 naming 'base branch', zero rules calls): the LC_ALL=C pin is not dead"
else fail "N11 accented base under en_US.UTF-8: want kind=gh rc=4 naming 'base branch' and zero rules calls; $(nb_why)"; fi
qw_done
if n12_ok; then pass "N12 bases named armed, disarmed, OPEN, BEHIND are still judged armed (refused 14 after a read of that very branch), and the legacy three-token snapshot answer fails closed"
else fail "N12 armed-bit parse: ${N12_WHY:0:600}"; fi

# Green before the change (guard rows: they pass against the unchanged script and must keep passing):
if n5ab_one develop; then pass "N5a base develop, PR disarmed: flagless --step syncs, --queue-wait prints proceed, zero rules calls"
else fail "N5a disarmed develop: ${N5_WHY:-}"; fi
if n5ab_one 'rel+1'; then pass "N5b base rel+1, PR disarmed: flagless --step syncs, --queue-wait prints proceed, zero rules calls (an odd base is never read outside the armed predicate)"
else fail "N5b disarmed rel+1: ${N5_WHY:-}"; fi
if n5c_one; then pass "N5c OPEN CLEAN armed with an odd base (rel+1): syncs with zero rules calls (validation never precedes the BEHIND and armed checks)"
else fail "N5c CLEAN armed odd base: ${N5_WHY:-}"; fi
QBASE=develop fw_run bare notqueued "ok:OPEN DIRTY:armed" queue </dev/null
n5d_step=0; { fsync_ok && [[ "$(qw_rulescalls)" == 0 ]]; } && n5d_step=1
n5d_why="step: $(nb_why)"; qw_done
QBASE=develop qw_run queue notqueued "OPEN DIRTY" "OPEN CLEAN"
if [[ "$n5d_step" == 1 ]] && r3_ok; then pass "N5d a DIRTY non-main PR still syncs origin/main at flagless --step and in the loop, with zero rules calls (pinned as known-wrong, not intended; tracked on #10958)"
else fail "N5d DIRTY non-main: step_ok=$n5d_step ($n5d_why) loop: $(nb_why)"; fi
qw_done
# N7: byte-exact golden texts for a main-based PR, captured from the PRE-change script's own output (PR number 4242, rules stub, fixture stderr).
# Golden literals (quoted heredocs: the texts hold single quotes and em dashes), captured from the PRE-change script's own output on 2026-10-24; the hand-sync clause was re-pinned by hand for #12656 (re-arm through the arm check), and the rules-read cause for the gh 2.106 hint fix (gh_err_line's first stderr line: the old `tr '\n' ' '` left a trailing space before the closing parenthesis).
GOLD_REFUSAL="$(cat <<'GOLD_EOF'
PR #4242 is BEHIND, auto-merge is armed (not in the queue yet) and main has a merge queue: not syncing — a resync alone restarts every required check and the queue makes the PR current. Wait for MERGED or a dequeue; with no poll running, re-arm the Phase 7 poll with CLAUDE_PLUGIN_ROOT exported — its expiry fallback after 6 idle ticks is the sanctioned sync. Red required check? Push the fix itself, not a resync. Truly need a hand sync? Disarm first (gh pr merge 4242 --disable-auto), sync, then re-arm through plugins/soleur/skills/review/references/review-evidence-comment.md#arm-check. Green and never enqueued? Follow plugins/soleur/skills/ship/references/merge-queue-dequeue.md ('Armed and green but never enqueued').
GOLD_EOF
)"
GOLD_UNREADABLE_LINE="$(cat <<'GOLD_EOF'
[pr-behind-sync] kind=gh rc=4 — merge-queue rule read failed after 2 attempt(s) (rc=1 answered= gh: HTTP 502 from fixture ?rules?) — not syncing: that read decides whether this armed BEHIND PR may be resynced and an unknown answer is not a yes. Retry the poll; a persistent failure means the token cannot read repository rules (raise PR_QUEUE_ATTEMPTS, or resync by hand only after confirming main has no merge queue).
GOLD_EOF
)"
qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"
n7a_loop="$(grep -m1 "$QW_LINE" "$QW_D/out" || true)"
qw_done
fw_run bare notqueued "$FQ" queue
n7a_step="$(grep -m1 '^\[pr-behind-sync\] kind=queue_wait rc=14 — ' "$QW_D/out" || true)"
qw_done
if [[ "$n7a_loop" == "[pr-behind-sync] kind=queue_wait rc=0 — $GOLD_REFUSAL" && "$n7a_step" == *"$GOLD_REFUSAL" ]]; then
  pass "N7a the main-based refusal text (standalone loop line and flagless --step line) equals the golden literal captured from the pre-change script"
else fail "N7a main refusal text drifted: loop=${n7a_loop:0:200} step-tail=${n7a_step: -120}"; fi
qw_run fail notqueued "OPEN BEHIND" "OPEN CLEAN"
n7b="$(grep -m1 '^\[pr-behind-sync\] kind=gh rc=4 — ' "$QW_D/out" || true)"
if [[ "$n7b" == "$GOLD_UNREADABLE_LINE" ]]; then pass "N7b the main-based unreadable-rules line equals the golden literal captured from the pre-change script"
else fail "N7b main unreadable text drifted: ${n7b:0:300}"; fi
qw_done
if n8_ok; then pass "N8 snapshot answers with extra tokens or whitespace in the base fail closed (kind=gh rc=4 'pr view snapshot read failed') at flagless --step and --queue-wait"
else fail "N8 malformed snapshot answers: ${N8_WHY:0:500}"; fi
QBASE=develop QRULES_BRANCH=main fw_run bare notqueued "$FQ" queue --fence
if f6_ok; then pass "N9 --step --fence with a foreign base skips the guard entirely (syncs, no pr view, no rules read): the documented bypass cannot regress silently"
else fail "N9 fenced --step, base develop: $(nb_why)"; fi
qw_done
QBASE=develop fw_run bare queued "$FQ" queue
if [[ "$QW_RC" -eq 11 && "$QW_MOVED" == no ]] && grep -q '^\[pr-behind-sync\] kind=queued rc=11 — ' "$QW_D/out" && [[ "$(fw_n '^pr view')" == 0 && "$(qw_rulescalls)" == 0 ]]; then
  pass "N10 a queued PR with a foreign base: unchanged kind=queued rc=11, no pr view, zero rules calls"
else fail "N10 queued foreign base: $(nb_why)"; fi
qw_done

# --- #10948 review fold-in rows: fail-closed verdicts, locale-robust strict regexes, texts, gh-stderr sanitiser sites, foreign-predicate and
# base-population fixtures. Row ids (one pass() each): N3c N5e N13 N14 N15 N16 N17 N18 N19; mutants G1-15..G1-17, G3-1..G3-8, G4-1/G4-2, G5-1..G5-3,
# G6-1..G6-6, G7-1/G7-2, G8-1/G8-2; and one control. ---
B255="$(printf 'a%.0s' $(seq 1 255))"; B120="$(printf 'a%.0s' $(seq 1 120))"
B256="$(printf 'a%.0s' $(seq 1 256))"; B60="$(printf 'a%.0s' $(seq 1 60))"; B61="$(printf 'a%.0s' $(seq 1 61))"
n3c_ok() { QBASE="$B255" QRULES_BRANCH="$B255" fw_run bare notqueued "$FQ" queue </dev/null; n3_ok "$B255"; }   # a 255-character base is valid: refused after a read of exactly that path
# N13: the foreign predicate is "the validated base is not literally main". Bases that merely look like main (a prefix, a glob, a path component, a case
# variant) have no merge queue anywhere and must be refused as foreign at all three callers; the mutants D1 (${QW_BASE%%/*}) and D2 (main*) read them as main.
N13_BASES=(main-v2 mainline main/x Main release/main)
n13_ok() {
  local b enc bad=""
  for b in "${N13_BASES[@]}"; do
    enc="${b//\//%2F}"
    QBASE="$b" fw_run bare notqueued "$FQ" none </dev/null
    { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_foreign_text "$b" && ! qw_wrote && nb_gitrec && nb_path "$enc"; } || bad+="[step $b: $(nb_why | cut -c1-110)] "
    qw_done
    QBASE="$b" fw_run wait notqueued "$FQ" none </dev/null
    { [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == queue_wait && ! -s "$QW_D/err" ]] && nb_path "$enc"; } || bad+="[wait $b: $(nb_why | cut -c1-110)] "
    qw_done
    QBASE="$b" qw_run none notqueued "OPEN BEHIND" "OPEN BEHIND"
    { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_foreign_text "$b" && ! qw_wrote && nb_gitrec && nb_path "$enc"; } || bad+="[loop $b: $(nb_why | cut -c1-110)] "
    qw_done
    [[ -z "$bad" ]] || break
  done
  N13_WHY="$bad"; [[ -z "$bad" ]]
}
# N14: a PR whose baseRefName reads JSON null is an EMPTY base (badbase, zero rules calls), never the string "null" (a valid branch name that would be read
# as a foreign base): the jq `// ""` default is load-bearing at both reads.
n14s_ok() {
  local bad=""
  QBASE='@null@' fw_run bare notqueued "$FQ" none </dev/null
  { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_cause_ok '' && [[ "$(qw_rulescalls)" == 0 ]] && ! qw_wrote && nb_noesc; } || bad+="[step: $(nb_why | cut -c1-120)] "
  qw_done
  QBASE='@null@' fw_run wait notqueued "$FQ" none </dev/null
  { [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == queue_wait && ! -s "$QW_D/err" && "$(qw_rulescalls)" == 0 ]]; } || bad+="[wait: $(nb_why | cut -c1-120)] "
  N14_WHY="$bad"; [[ -z "$bad" ]]
}
n14l_ok() {
  QBASE='@null@' qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"
  [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_cause_ok '' && [[ "$(qw_rulescalls)" == 0 ]] && ! qw_wrote && ! grep -q 'auto-sync [0-9]* pushed' "$QW_D/out"
}
# N15: a legal ref name may hold U+2003, U+3000 or U+2028, which `[^[:space:]]` excludes under a UTF-8 locale. Such a base must reach qw_base_path (which rejects
# it as badbase) at every caller, not fail the strict answer regex: kind=gh rc 4 from the SNAPSHOT is read by the hook as "sync anyway", and in the loop it
# was read as a wrong branch (rc 12).
LOC_BASES=($'x\xe2\x80\x83y' $'a\xe3\x80\x80b' $'c\xe2\x80\xa8d')
n15s_ok() {
  [[ "$HAVE_UTF8" == 1 ]] || return 0
  local b bad=""
  for b in "${LOC_BASES[@]}"; do
    LC_ALL=en_US.UTF-8 QBASE="$b" fw_run bare notqueued "$FQ" none </dev/null
    { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_cause_ok "$b" && [[ "$(qw_rulescalls)" == 0 ]] && ! qw_wrote && nb_noesc; } || bad+="[step ${b:0:3}: $(nb_why | cut -c1-120)] "
    qw_done
    LC_ALL=en_US.UTF-8 QBASE="$b" fw_run wait notqueued "$FQ" none </dev/null
    { [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == queue_wait && ! -s "$QW_D/err" && "$(qw_rulescalls)" == 0 ]]; } || bad+="[wait ${b:0:3}: $(nb_why | cut -c1-120)] "
    qw_done
    [[ -z "$bad" ]] || break
  done
  N15_WHY="$bad"; [[ -z "$bad" ]]
}
n15l_ok() {
  [[ "$HAVE_UTF8" == 1 ]] || return 0
  local b bad=""
  for b in "${LOC_BASES[@]}"; do
    LC_ALL=en_US.UTF-8 QBASE="$b" qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"
    { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && nb_cause_ok "$b" && ! grep -q 'kind=wrong_branch' "$QW_D/out" && [[ "$(qw_rulescalls)" == 0 ]] && ! qw_wrote; } || bad+="[loop ${b:0:3}: $(nb_why | cut -c1-120)] "
    qw_done
    [[ -z "$bad" ]] || break
  done
  N15_WHY="$bad"; [[ -z "$bad" ]]
}
# N16: the advice differs by base. For a non-main base the refusal and the unreadable text must not send the reader into the origin/main merge (no
# "Disarm first", no "sanctioned sync", no "re-arm the Phase 7 poll"); they say to sync by hand against that base. The main texts are the N7a/N7b goldens.
n16_ok() {
  local line bad=""
  QBASE=develop QRULES_BRANCH=develop fw_run bare notqueued "$FQ" queue </dev/null
  line="$(grep -m1 '^\[pr-behind-sync\] kind=queue_wait rc=14 — ' "$QW_D/out" || true)"
  { f1_ok && [[ "$line" == *"and develop has a merge queue"* && "$line" == *"sync by hand against that base"* && "$line" == *"do not disarm and re-arm"* \
      && "$line" != *[Dd]isarm\ first* && "$line" != *"sanctioned sync"* && "$line" != *"re-arm the Phase 7 poll"* ]]; } || bad+="[step wait: ${line: -230}] "
  qw_done
  QBASE=develop QRULES_BRANCH=develop qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND"
  line="$(grep -m1 "$QW_LINE" "$QW_D/out" || true)"
  { [[ "$line" == *"sync by hand against that base"* && "$line" != *[Dd]isarm\ first* && "$line" != *"sanctioned sync"* && "$line" != *"re-arm the Phase 7 poll"* ]]; } || bad+="[loop wait: ${line: -230}] "
  qw_done
  QBASE=develop QRULES_BRANCH=develop fw_run bare notqueued "$FQ" fail </dev/null
  line="$(nb_tagline)"
  { [[ "$QW_RC" -eq 4 && "$line" == *"confirming develop has no merge queue"* && "$line" == *"then against that base"* && "$line" == *"merge origin/main"* \
      && "$line" == *"Retry this check"* && "$line" != *"Retry the poll"* ]]; } || bad+="[unreadable: ${line: -230}] "
  qw_done
  N16_WHY="$bad"; [[ -z "$bad" ]]
}
# N17: the echoed base is cut to 60 characters in all three texts (a valid base may be 255 long).
n17_cut() { [[ "$1" == *"$B60"* && "$1" != *"$B61"* ]]; }   # the line holds the base, truncated to exactly 60
n17_ok() {
  local line bad=""
  QBASE="$B120" QRULES_BRANCH="$B120" fw_run bare notqueued "$FQ" queue </dev/null
  line="$(grep -m1 '^\[pr-behind-sync\] kind=queue_wait rc=14 — ' "$QW_D/out" || true)"
  { f1_ok && n17_cut "$line"; } || bad+="[wait text: $(nb_why | cut -c1-110)] "
  qw_done
  QBASE="$B120" QRULES_BRANCH=main fw_run bare notqueued "$FQ" queue </dev/null
  line="$(nb_tagline)"
  { [[ "$QW_RC" -eq 4 ]] && n17_cut "$line"; } || bad+="[foreign text: $(nb_why | cut -c1-110)] "
  qw_done
  QBASE="$B120" QRULES_BRANCH="$B120" fw_run bare notqueued "$FQ" fail </dev/null
  line="$(nb_tagline)"
  { [[ "$QW_RC" -eq 4 ]] && n17_cut "$line"; } || bad+="[unreadable text: $(nb_why | cut -c1-110)] "
  qw_done
  N17_WHY="$bad"; [[ -z "$bad" ]]
}
# N18: an UNKNOWN internal verdict is not proceed. queue_wait_eval is made (by a mutated copy: the script has no env seam) to answer QW_VERDICT=bogus on the
# armed BEHIND main path with a merge_queue rule; no caller may sync: flagless --step exit 4 kind=gh, --queue-wait one line queue_wait rc 0, the loop exit 4.
BOG_OLD='QW_VERDICT="wait"; QW_DETAIL="rules=$out"'
BOG_NEW='QW_VERDICT=bogus; QW_DETAIL="rules=$out"'
bog_run() {  # <step|wait|loop> → one run of the SUT (QW_SUT or the real one) with the rules read answering the bogus verdict; instrument failure leaves QW_RC=2
  local base="${QW_SUT:-$SUT}" save="${QW_SUT:-}" src md
  src="$(cat "$base")"
  if [[ "$src" != *"$BOG_OLD"* ]]; then QW_D=""; QW_RC=2; return 1; fi
  md="$(mktemp -d "$TMPDIR/sync-bog.XXXXXXXX")"; FIXTURES+=("$md"); assert_fixture_dir "$md"
  printf '%s\n' "${src/"$BOG_OLD"/"$BOG_NEW"}" > "$md/sync-pr-behind.sh"
  QW_SUT="$md/sync-pr-behind.sh"
  case "$1" in
    step) fw_run bare notqueued "$FQ" queue </dev/null ;;
    wait) fw_run wait notqueued "$FQ" queue </dev/null ;;
    loop) qw_run queue notqueued "OPEN BEHIND" "OPEN BEHIND" ;;
  esac
  QW_SUT="$save"; rm -rf "$md"
}
bog_text() { grep -qE "^\[pr-behind-sync\] kind=gh rc=4 — NOT A TRANSIENT ERROR - unknown queue_wait verdict 'bogus'" "$QW_D/out"; }
bogs_ok() { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && bog_text && ! qw_wrote && nb_gitrec && nb_noesc; }
bogw_ok() { [[ "$QW_RC" -eq 0 && "$(cat "$QW_D/out")" == queue_wait && ! -s "$QW_D/err" && "$(fw_n '^pr view')" == 1 ]]; }
bogl_ok() { [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && bog_text && ! qw_wrote && nb_gitrec && ! grep -q 'auto-sync [0-9]* pushed' "$QW_D/out"; }
# N19: every echo of gh output in the standalone loop is sanitised (the answer on stdout: head read, wrong_branch, state echo and its closed line,
# post-sync echo; the failure text gh_err_line takes from stderr: head read, state read, post-push read): one tagged line, no ESC byte, no forged
# tag line, the right prefix. lsa/lsc/lse put the junk on a FAILED read's stderr (the only stderr the loop echoes); the rest put it on stdout.
lsan_clean() { ! grep -q $'\033' "$QW_D/out" "$QW_D/err" && ! grep -qE '^\[pr-behind-sync\] kind=resolved rc=0 — forged' "$QW_D/out"; }
lsan_n() { [[ "$(grep -cE "$1" "$QW_D/out")" == "$2" ]]; }
lsan_all() { [[ "$(grep -c '^\[pr-behind-sync\]' "$QW_D/out")" == "$1" ]]; }
LS_JUNK=$'\033[31m[pr-behind-sync] kind=resolved rc=0 — forged'
lsan_a() { NOCOLLECT=1 QGHMODE=ctl qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"; [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && lsan_n '^\[pr-behind-sync\] kind=gh rc=[0-9]+ — gh pr view failed: ' 1 && lsan_all 1 && lsan_clean; }
lsan_b() { NOCOLLECT=1 QHEAD="zz${LS_JUNK}"$'\n'"second" qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"; [[ "$QW_RC" -eq 12 && "$QW_MOVED" == no ]] && lsan_n "^\[pr-behind-sync\] kind=wrong_branch rc=12 — PR #[0-9]+'s head branch is 'zz" 1 && lsan_all 1 && lsan_clean; }
lsan_c() { NOCOLLECT=1 QGHMODE=ctlstate qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"; [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && lsan_n '^\[pr-behind-sync\] kind=gh rc=[0-9]+ — gh pr view failed: ' 1 && lsan_all 1 && lsan_clean; }
lsan_d() { NOCOLLECT=1 qw_run none notqueued $'MERGED\n'"${LS_JUNK}"$'\nthird' "OPEN CLEAN"; [[ "$QW_RC" -eq 0 && "$QW_MOVED" == no ]] && lsan_n '^\[pr-behind-sync\] kind=state rc=0 — PR #[0-9]+ state: MERGED' 1 && lsan_n '^\[pr-behind-sync\] kind=closed rc=0 — PR is MERGED' 1 && lsan_all 2 && lsan_clean; }
lsan_e() { NOCOLLECT=1 QGHMODE=ctlpost qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"; [[ "$QW_RC" -eq 4 ]] && lsan_n '^\[pr-behind-sync\] kind=gh rc=[0-9]+ — post-push gh pr view failed: ' 1 && lsan_clean; }
# lsg: the loop's foreign refusal echoes the state through qw_foreign, which gets gh's RAW multi-line stdout answer: one tagged foreign line, nothing forged.
lsan_g() { QBASE=develop QRULES_BRANCH=main NOCOLLECT=1 qw_run queue notqueued $'OPEN BEHIND\n[pr-behind-sync] kind=resolved rc=0 — forged\n'"${LS_JUNK}" "OPEN BEHIND"; [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no ]] && lsan_n '^\[pr-behind-sync\] kind=gh rc=4 — NOT A TRANSIENT ERROR - PR #[0-9]+ is armed and BEHIND on base .develop.' 1 && lsan_all 2 && lsan_clean && ! qw_wrote; }
# lsh: an rc-0 stdout answer of 70 kB must not kill the loop: the echo is cut by a substring, not by a head that SIGPIPEs the printf under pipefail.
lsan_h() { NOCOLLECT=1 qw_run none notqueued "OPEN CLEAN$(head -c 70000 /dev/zero | tr '\0' x)" "OPEN CLEAN"; [[ "$QW_RC" -eq 0 && "$QW_MOVED" == no ]] && lsan_n '^\[pr-behind-sync\] kind=state rc=0 — PR #[0-9]+ state: OPEN CLEANx' 1 && lsan_n '^\[pr-behind-sync\] kind=not_behind rc=0 ' 1 && lsan_all 2; }
lsan_f() { NOCOLLECT=1 qw_run none notqueued "OPEN BEHIND" $'OPEN CLEAN\n'"${LS_JUNK}"$'\nthird'; [[ "$QW_RC" -eq 0 ]] && lsan_n '^\[pr-behind-sync\] kind=state rc=0 — post-sync state: OPEN CLEAN' 1 && lsan_clean; }
n2u_ok() { QBASE=develop QRULES_BRANCH=main fw_run bare notqueued "ok:OPEN UNKNOWN:armed" queue; n2s_ok UNKNOWN; }

if n3c_ok; then pass "N3c a 255-character base is valid: flagless --step refuses (14) after one rules read of exactly that path"
else fail "N3c 255-character base: want exit 14 after a read of the full path; $(nb_why)"; fi
qw_done
if n5ab_one armed; then pass "N5e base literally 'armed', PR disarmed: flagless --step syncs, --queue-wait prints proceed, zero rules calls (the armed bit is the third token, never a suffix)"
else fail "N5e disarmed base 'armed': ${N5_WHY:-}"; fi
if n13_ok; then pass "N13 bases main-v2, mainline, main/x, Main, release/main with no merge queue anywhere are foreign at flagless --step (kind=gh rc=4), --queue-wait (queue_wait) and the loop (rc 4), each after one read of that exact base"
else fail "N13 main-lookalike bases: ${N13_WHY:0:600}"; fi
qw_done
if n14s_ok && qw_done && n14l_ok; then pass "N14 a JSON-null baseRefName is the empty base (badbase kind=gh rc=4 naming 'base branch', zero rules calls; --queue-wait prints queue_wait) at the snapshot and the loop head read, never the base 'null'"
else fail "N14 null base: ${N14_WHY:-} $(nb_why)"; fi
qw_done
if [[ "$HAVE_UTF8" -ne 1 ]]; then
  echo "  SKIP (loud): locale en_US.UTF-8 is not installed; N15, G4-1 and G4-2 cannot discriminate and are SKIPPED, not verified" >&2
  pass "N15 SKIPPED (locale en_US.UTF-8 unavailable): bases holding U+2003, U+3000 and U+2028 are badbase at every caller under a UTF-8 locale"
elif n15s_ok && qw_done && n15l_ok; then pass "N15 bases holding U+2003, U+3000 and U+2028 under LC_ALL=en_US.UTF-8: badbase (kind=gh rc=4 naming 'base branch') at flagless --step and the loop (not rc 12), queue_wait at --queue-wait, zero rules calls"
else fail "N15 unicode-separator bases: ${N15_WHY:-} $(nb_why)"; fi
qw_done
if n16_ok; then pass "N16 a non-main base's refusal and unreadable texts say to sync by hand against that base (no 'Disarm first', no 'sanctioned sync', no re-arm of the Phase 7 poll)"
else fail "N16 non-main advice texts: ${N16_WHY:0:700}"; fi
if n17_ok; then pass "N17 a valid 120-character base is echoed as exactly its first 60 characters in the refusal, foreign and unreadable texts"
else fail "N17 echoed base not cut to 60: ${N17_WHY:0:500}"; fi
if qw_scenario bogs && qw_scenario bogw && qw_scenario bogl; then pass "N18 an unknown queue_wait verdict does not sync at any caller (flagless --step exit 4 kind=gh, --queue-wait queue_wait rc 0, the loop exit 4; nothing fetched, merged or pushed)"
else fail "N18 unknown verdict: s=$(qw_scenario bogs && echo held || echo FAILED) w=$(qw_scenario bogw && echo held || echo FAILED) l=$(qw_scenario bogl && echo held || echo FAILED)"; fi
if qw_scenario lsa && qw_scenario lsb && qw_scenario lsc && qw_scenario lsd && qw_scenario lse && qw_scenario lsf && qw_scenario lsg && qw_scenario lsh; then pass "N19 the standalone loop sanitises every echo of gh output (head read, wrong_branch, state read, state echo and closed line, post-push read, post-sync echo, the foreign refusal's state) and survives a 70 kB answer: one tagged line, no ESC, no forged tag"
else fail "N19 loop sanitiser sites: a=$(qw_scenario lsa && echo held || echo FAILED) b=$(qw_scenario lsb && echo held || echo FAILED) c=$(qw_scenario lsc && echo held || echo FAILED) d=$(qw_scenario lsd && echo held || echo FAILED) e=$(qw_scenario lse && echo held || echo FAILED) f=$(qw_scenario lsf && echo held || echo FAILED) g=$(qw_scenario lsg && echo held || echo FAILED) h=$(qw_scenario lsh && echo held || echo FAILED)"; fi

# --- mutation and harness rows for the base binding and the helper (controls first). Each anchor is a fragment of the post-change script that
# occurs exactly once; before the change an anchor is absent and the row reports that (an instrument message, NOT RED evidence). ---
CTL_GREEN=" "; CTL_RED=" "
qw_judge() {  # <label> <scenario> <mutant-file> → the shared verdict of the new mutation rows (same rules as qw_mutant)
  local label="$1" kind="$2" mutant_file="$3"
  # A mutant is only evidence when its scenario holds on the UNMUTATED script (memoised per kind): against a red control every mutant is
  # "caught", which proves nothing, so the row fails with that instrument message instead of passing vacuously.
  if [[ "$CTL_GREEN" != *" $kind "* ]]; then
    if [[ "$CTL_RED" == *" $kind "* ]]; then fail "mutation '$label': the unmutated control for the '$kind' scenario is red, so 'caught' would prove nothing"; return; fi
    QW_SUT=""
    if qw_scenario "$kind"; then CTL_GREEN+="$kind "; else CTL_RED+="$kind "; fail "mutation '$label': the unmutated control for the '$kind' scenario is red, so 'caught' would prove nothing"; return; fi
  fi
  QW_SUT="$mutant_file"
  if qw_scenario "$kind"; then fail "mutation '$label' SURVIVED: the '$kind' scenario stayed green"
  elif [[ "$QW_RC" -eq 2 || "$QW_RC" -eq 127 ]]; then fail "mutation '$label': the mutant does not RUN (rc $QW_RC), so 'caught' would be an instrument error"
  else pass "mutation '$label' caught by the '$kind' scenario"; fi
  QW_SUT=""
}
qw_mutant_multi() {  # <label> <scenario> <old1> <new1> [<old2> <new2> …] → every anchor occurs exactly once; all replacements land in one mutant
  local label="$1" kind="$2" md mut src="$SUT_SRC" old new rest; shift 2
  while [[ $# -ge 2 ]]; do
    old="$1"; new="$2"; shift 2
    [[ "$src" == *"$old"* ]] || { fail "mutation '$label': the anchor text is absent from the SUT (fix the row): ${old:0:70}"; return; }
    rest="${src//"$old"/}"
    [[ $(( (${#src} - ${#rest}) / ${#old} )) -eq 1 ]] || { fail "mutation '$label': the anchor occurs more than once in the SUT (fix the row): ${old:0:70}"; return; }
    src="${src/"$old"/"$new"}"
  done
  md="$(mktemp -d "$TMPDIR/sync-qwmut.XXXXXXXX")"; FIXTURES+=("$md"); assert_fixture_dir "$md"
  mut="$md/sync-pr-behind.sh"; printf '%s\n' "$src" > "$mut"
  if cmp -s "$mut" "$SUT"; then fail "mutation '$label': the mutant equals the SUT"; rm -rf "$md"; return; fi
  qw_judge "$label" "$kind" "$mut"
  rm -rf "$md"
}
qw_mutfile() {  # <label> <scenario> <sed -E script> → a mutant built by a function-range sed (the anchor is a function body, not one line)
  local label="$1" kind="$2" script="$3" md mut
  md="$(mktemp -d "$TMPDIR/sync-qwmut.XXXXXXXX")"; FIXTURES+=("$md"); assert_fixture_dir "$md"
  mut="$md/sync-pr-behind.sh"; sed -E "$script" "$SUT" > "$mut"
  if cmp -s "$mut" "$SUT"; then fail "mutation '$label': the sed script changed nothing (the function or the text is absent: fix the row)"; rm -rf "$md"; return; fi
  qw_judge "$label" "$kind" "$mut"
  rm -rf "$md"
}
ctl_chain() {  # <kind…> → 0 iff every scenario holds against the real script; CTL_FAILED names the ones that do not
  local k; CTL_FAILED=""
  QW_SUT=""
  for k in "$@"; do qw_scenario "$k" || CTL_FAILED+="$k "; done
  [[ -z "$CTL_FAILED" ]]
}
if ctl_chain n1s n1w n2s n2w n2l n3a n4s n4w n5 n6 n11 n12; then
  pass "mutation control: the real SUT satisfies the base scenarios (N1s N1w N2s N2w N2l N3a N4s N4w N5 N6 N11 N12)"
else fail "mutation control: the real SUT fails the base scenarios: $CTL_FAILED"; fi
if ctl_chain s1 ctlq ctl f5ctl c7 c1; then
  pass "mutation control: the real SUT satisfies the helper scenarios (S1 census, the three sanitiser sites, nap through queue_read_settled, timeout characterization)"
else fail "mutation control: the real SUT fails the helper scenarios: $CTL_FAILED"; fi
# Guard 1: base-branch binding of the rules read, and the per-caller non-main refusal
qw_mutant_multi "G1-1 the rules URL names main instead of the PR's base" n1s 'rules/branches/$4?per_page=100' 'rules/branches/main?per_page=100'
qw_mutant_multi "G1-2 every caller passes an empty base (the rules read is never reached)" q1 \
  'queue_wait_eval "$QW_STATE" "$QW_ARMED" "$QW_BASEREF"' 'queue_wait_eval "$QW_STATE" "$QW_ARMED" ""' \
  'queue_wait_eval "$1" "$am" "$LOOP_BASEREF"' 'queue_wait_eval "$1" "$am" ""'
qw_mutant_multi "G1-3 the standalone loop passes the literal main" n6 'queue_wait_eval "$1" "$am" "$LOOP_BASEREF"' 'queue_wait_eval "$1" "$am" main'
qw_mutant_multi "G1-4 the snapshot probe (flagless --step and --queue-wait) passes an empty base" n1w 'queue_wait_eval "$QW_STATE" "$QW_ARMED" "$QW_BASEREF"' 'queue_wait_eval "$QW_STATE" "$QW_ARMED" ""'
qw_mutant_multi "G1-5 the slash is not encoded as %2F" n3a $'printf \'%s\' "${b//\\//%2F}"' $'printf \'%s\' "$b"'
qw_mutant_multi "G1-6 the base-name allowlist is dropped" n4s '[[ ${#b} -le 255 && "$b" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*$ ]] || exit 1' ':'
qw_mutant_multi "G1-7 the base is validated before the OPEN, BEHIND and armed checks" n5 \
  $'  [[ "$1" == OPEN\\ * ]] || return 0\n' $'  qw_base_path "$3" >/dev/null || { QW_VERDICT=badbase; QW_DETAIL="base branch $3"; return 0; }\n  [[ "$1" == OPEN\\ * ]] || return 0\n'
qw_mutant_multi "G1-8 the foreign arm at step_guard is shadowed (flagless --step syncs)" n2s $'exit 14 ;;\n' $'exit 14 ;;\n    foreign) : ;;\n'
qw_mutant_multi "G1-9 the foreign arm at queue_wait_gate is shadowed (the loop syncs)" n2l $'wait) tag queue_wait 0 "$(qw_refusal)"; exit 0 ;;\n' $'wait) tag queue_wait 0 "$(qw_refusal)"; exit 0 ;;\n    foreign) : ;;\n'
qw_mutant_multi "G1-10 the foreign arm in the --queue-wait mode is shadowed (prints proceed)" n2w $'wait) echo queue_wait; exit 0 ;;\n' $'wait) echo queue_wait; exit 0 ;;\n    foreign) : ;;\n'
qw_mutant_multi "G1-11 the badbase arm in the --queue-wait mode is shadowed (the hook would see proceed)" n4w $'wait) echo queue_wait; exit 0 ;;\n' $'wait) echo queue_wait; exit 0 ;;\n    badbase) : ;;\n'
qw_mutant_multi "G1-12 the head-read jq swaps its fields" n6 '\(.headRefName) \(.baseRefName // "")' '\(.baseRefName // "") \(.headRefName)'
if [[ "$HAVE_UTF8" -ne 1 ]]; then pass "G1-13 SKIPPED (locale en_US.UTF-8 unavailable): the LC_ALL=C pin deletion cannot be discriminated"
else qw_mutant_multi "G1-13 the LC_ALL=C pin in qw_base_path is deleted" n11 'LC_ALL=C; b="${1:-}"' 'b="${1:-}"'; fi
qw_mutant_multi "G1-14 the armed bit is read by suffix expansion" n12 'read -r st ms am base <<<"$out"' 'read -r st ms am base <<<"$out"; am="${out##* }"'
if qw_scenario n2s && ! qw_scenario n2s_h; then
  pass "G1-H1 harness: a rules stub that ignores the requested branch turns the N2s scenario red (the suite notices the stub stopped discriminating)"
else fail "G1-H1 harness: n2s must hold with the real stub and fail when the stub ignores the branch (real=$(qw_scenario n2s && echo held || echo FAILED))"; fi
# Guard 2: single bounds helper and single sanitiser
qw_mutant_multi "G2-1 an inline copy of the three env reads is pasted back into queue_wait_eval" s1 'queue_wait_eval() {' 'queue_wait_eval() { : "${PR_QUEUE_TIMEOUT:-10}${PR_QUEUE_ATTEMPTS:-2}${PR_QUEUE_RETRY_SLEEP:-2}";'
qw_mutant_multi "G2-3 a fourth function reads PR_QUEUE_TIMEOUT directly" s1 'qb_clean() {' $'extra_reader() { printf \'%s\' "${PR_QUEUE_TIMEOUT:-10}"; }\nqb_clean() {'
qw_mutant_multi "G2-4 the sanitiser is dropped at the queue_state_read site" ctlq '"rc=$rc $(gh_err_line "$rc" "$errf" no-rc)" | qb_clean)"' '"rc=$rc $(gh_err_line "$rc" "$errf" no-rc)")"'
qw_mutant_multi "G2-5 the sanitiser is dropped at the queue_wait_eval site" ctl $'detail="$(printf \'%s\' "$detail" | qb_clean)"' $'detail="$(printf \'%s\' "$detail")"'
qw_mutant_multi "G2-6 the sanitiser is dropped at the qw_snapshot site" f5ctl 'answered=${out:0:40} $(gh_err_line "$rc" "$errf" no-rc)" | qb_clean)"' 'answered=${out:0:40} $(gh_err_line "$rc" "$errf" no-rc)")"'
qw_mutfile "G2-7 the qb_bounds call is deleted from queue_wait_eval" s1 '/^queue_wait_eval\(\) \{/,/^\}/ s/qb_bounds/:/'
if [[ "$CHAR_OK" -ne 1 ]]; then pass "G2-8 SKIPPED (no timeout/gtimeout): the nap characterization cannot run"
else qw_mutfile "G2-8 queue_read_settled reads the raw env nap instead of QB_NAP" c7 '/^queue_read_settled\(\) \{/,/^\}/ s/\$\{?QB_NAP\}?/${PR_QUEUE_RETRY_SLEEP:-2}/g'; fi
if [[ "$CHAR_OK" -ne 1 ]]; then pass "G2-H2 SKIPPED (no timeout/gtimeout): the non-recording timeout shim harness"
elif qw_scenario c1 && ! qw_scenario c1_norec; then
  pass "G2-H2 harness: a non-recording timeout shim turns the timeout characterization red (the rows report no recorded calls)"
else fail "G2-H2 harness: c1 must hold with the recording shim and fail with a non-recording one"; fi

# --- #10948 fold-in guards (controls first, then one mutant per guard) ---
if ctl_chain n3c n4len n2s n2u n5 n13 n14s n14l n15s n15l n16 n17 bogs bogw bogl lsa lsb lsc lsd lse lsf lsg lsh; then
  pass "mutation control: the real SUT satisfies the review fold-in scenarios (N3c N2s N2u N5 N13 N14 N15 N16 N17 N18 N19)"
else fail "mutation control: the real SUT fails the review fold-in scenarios: $CTL_FAILED"; fi
# Guard 1 additions: base length bounds and the armed bit
qw_mutant_multi "G1-15 the base length bound is 254 (a 255-character base is rejected)" n3c '[[ ${#b} -le 255 &&' '[[ ${#b} -le 254 &&'
qw_mutant_multi "G1-16 the base length bound is 256 (a 256-character base is accepted)" n4len '[[ ${#b} -le 255 &&' '[[ ${#b} -le 256 &&'
qw_mutant_multi "G1-17 the armed bit is read by suffix expansion (a disarmed PR whose base is 'armed')" n5 'read -r st ms am base <<<"$out"' 'read -r st ms am base <<<"$out"; am="${out##* }"'
# Guard 3: texts. The advice is conditional on the base, the base is cut to 60, the state is echoed, the text leads with NOT A TRANSIENT ERROR
qw_mutant_multi "G3-1 qw_refusal gives the main advice (disarm first, sanctioned sync) to every base" n16 $'  if [[ "$QW_BASE" == main ]]; then\n    poll=' $'  if true; then\n    poll='
qw_mutant_multi "G3-2 qw_unreadable gives the main advice to every base" n16 $'  if [[ "$QW_BASE" == main ]]; then\n    retry=' $'  if true; then\n    retry='
qw_mutant_multi "G3-3 qw_refusal echoes the whole base" n17 'local b="${QW_BASE:0:60}" poll hand' 'local b="$QW_BASE" poll hand'
qw_mutant_multi "G3-4 qw_unreadable echoes the whole base" n17 $'local b="${QW_BASE:0:60}" retry hand\n' $'local b="$QW_BASE" retry hand\n'
qw_mutant_multi "G3-5 qw_foreign echoes the whole base" n17 "on base '\${QW_BASE:0:60}'" "on base '\$QW_BASE'"
qw_mutant_multi "G3-6 qw_foreign hard-codes BEHIND (it also fires for UNKNOWN)" n2u 'armed and ${sl#* } on base' 'armed and BEHIND on base'
qw_mutant_multi "G3-7 qw_foreign advises retargeting the PR" n2s 'Sync by hand against that base (fetch' 'Sync by hand against that base or retarget the PR (fetch'
qw_mutant_multi "G3-8 qw_foreign no longer leads with NOT A TRANSIENT ERROR" n2s '"NOT A TRANSIENT ERROR - PR #$PR is armed and' '"PR #$PR is armed and' 'and retrying will not help. Sync' 'and NOT A TRANSIENT ERROR - retrying will not help. Sync'
qw_mutant_multi "G3-9 qw_badbase no longer leads with NOT A TRANSIENT ERROR" n4s '"NOT A TRANSIENT ERROR - $QW_DETAIL;' '"$QW_DETAIL;'
qw_mutant_multi "G3-10 qw_badbase advises retargeting the PR" n4s "sync by hand against the PR's base branch (fetch" "sync by hand against the PR's base branch or retarget the PR (fetch"
qw_mutant_multi "G9-1 qw_unreadable tells a non-main base to retry the poll (whose fence merges origin/main)" n16 'retry="Retry this check (not the' 'retry="Retry the poll (not the'
# Guard 4: the strict answer regexes are classified under LC_ALL=C
if [[ "$HAVE_UTF8" -ne 1 ]]; then
  pass "G4-1 SKIPPED (locale en_US.UTF-8 unavailable): the LC_ALL=C pin deletion in qb_match cannot be discriminated (snapshot rows)"
  pass "G4-2 SKIPPED (locale en_US.UTF-8 unavailable): the LC_ALL=C pin deletion in qb_match cannot be discriminated (loop rows)"
else
  qw_mutant_multi "G4-1 the LC_ALL=C pin in qb_match is deleted (snapshot callers)" n15s 'qb_match() ( LC_ALL=C; [[ "$1" =~ $2 ]] )' 'qb_match() ( [[ "$1" =~ $2 ]] )'
  qw_mutant_multi "G4-2 the LC_ALL=C pin in qb_match is deleted (loop head read)" n15l 'qb_match() ( LC_ALL=C; [[ "$1" =~ $2 ]] )' 'qb_match() ( [[ "$1" =~ $2 ]] )'
fi
# Guard 5: an unknown verdict fails closed at each caller (the injected bogus verdict reads proceed once the arm is gone)
qw_mutfile "G5-1 step_guard's unknown-verdict arm is deleted" bogs '/^step_guard\(\) \{/,/^\}/ { /^    \*\) /d; }'
qw_mutfile "G5-2 queue_wait_gate's unknown-verdict arm is deleted" bogl '/^queue_wait_gate\(\) \{/,/^\}/ { /^    \*\) /d; }'
qw_mutant_multi "G5-3 the --queue-wait mode's unknown-verdict arm is deleted" bogw $'    *) echo queue_wait; exit 0 ;;\n' ''
# Guard 6: each echo of gh output in the loop is sanitised
qw_mutant_multi "G6-1 the head read's failure text is unsanitised" lsa 'gh pr view failed: $(printf '"'"'%s'"'"' "$head_err" | qb_clean)"' 'gh pr view failed: $head_err"'
qw_mutant_multi "G6-2 the wrong_branch line echoes the head unsanitised" lsb "head branch is '\$(printf '%s' \"\$head_ref\" | head -c 200 | qb_clean)'" "head branch is '\$head_ref'"
qw_mutant_multi "G6-3 the state read's failure text is unsanitised" lsc 'tag gh "$rc" "gh pr view failed: $(printf '"'"'%s'"'"' "$state_err" | qb_clean)"' 'tag gh "$rc" "gh pr view failed: $state_err"'
qw_mutant_multi "G6-4 the state echo (and the closed line built from it) is unsanitised" lsd 'sdisp="$(printf '"'"'%s'"'"' "${state_line:0:200}" | qb_clean)"' 'sdisp="$state_line"'
qw_mutant_multi "G6-5 the post-push read's failure text is unsanitised" lse 'post-push gh pr view failed: $(printf '"'"'%s'"'"' "$state_err" | qb_clean)"' 'post-push gh pr view failed: $state_err"'
qw_mutant_multi "G6-6 the post-sync state echo is unsanitised" lsf 'post-sync state: $(printf '"'"'%s'"'"' "$state_line" | head -c 200 | qb_clean)"' 'post-sync state: $state_line"'
qw_mutant_multi "G6-7 qw_foreign echoes the loop's raw state answer unsanitised" lsg 'sl="${1%%$'"'"'\n'"'"'*}"; sl="$(printf '"'"'%s'"'"' "${sl:0:60}" | qb_clean)"' 'sl="$1"'
qw_mutant_multi "G6-8 the loop's state echo cut by a head pipe again (SIGPIPE on a long answer)" lsh 'sdisp="$(printf '"'"'%s'"'"' "${state_line:0:200}" | qb_clean)"' 'sdisp="$(printf '"'"'%s'"'"' "$state_line" | head -c 200 | qb_clean)"'
# Guard 7: the foreign predicate is exactly "not main"
qw_mutant_multi "G7-1 the foreign predicate treats a main/ prefix as main (D1)" n13 'elif [[ "$QW_BASE" != main ]]; then QW_VERDICT=foreign' 'elif [[ "${QW_BASE%%/*}" != main ]]; then QW_VERDICT=foreign'
qw_mutant_multi "G7-2 the foreign predicate treats a main* glob as main (D2)" n13 'elif [[ "$QW_BASE" != main ]]; then QW_VERDICT=foreign' 'elif [[ "$QW_BASE" != main* ]]; then QW_VERDICT=foreign'
# Guard 8: a JSON-null base is the empty base (the jq default), at both reads
qw_mutant_multi "G8-1 the snapshot's jq drops the empty default for a null base" n14s '\(.baseRefName // "")"'"'"' "$repo_arg"' '\(.baseRefName)"'"'"' "$repo_arg"'
qw_mutant_multi "G8-2 the head read's jq drops the empty default for a null base" n14l '\(.headRefName) \(.baseRefName // "")' '\(.headRefName) \(.baseRefName)'

# --- gh 2.106 hint rows (H-S1..H-S3): gh prints an 8-line `hint: … gh event listen …` block on STDERR for `gh pr view` of an open PR, rc 0, before
# stdout. The standalone loop reads stdout only (stderr goes to a per-read file), so the hint can neither turn the head read into a multi-line
# answer (kind=wrong_branch, exit 12) nor hide a MERGED state line, and a failed read names gh's first real stderr line, never `hint:`. Each row
# ends on a positive tag, and hint-count proves the stub printed the block on every read it was meant to.
hs_count() { grep -c . "$QW_D/bin/hint-count" 2>/dev/null || true; }
QHINT=all qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 0 && "$QW_MOVED" == yes && "$(hs_count)" == 3 ]] \
   && grep -qxF "[pr-behind-sync] kind=state rc=0 — PR #$QUEUE_PR state: OPEN BEHIND (branch: feat)" "$QW_D/out" \
   && grep -qxF '[pr-behind-sync] kind=state rc=0 — post-sync state: OPEN CLEAN' "$QW_D/out" \
   && [[ "$(tail -1 "$QW_D/out")" == '[pr-behind-sync] kind=resolved rc=0 — BEHIND resolved: branch caught up to main' ]] \
   && ! grep -qE 'kind=wrong_branch|hint' "$QW_D/out"; then
  pass "H-S1 hint on stderr for every pr view, right branch: synced and pushed, ends kind=resolved rc=0 (no kind=wrong_branch, no hint text echoed)"
else fail "H-S1 hint on every pr view: rc=$QW_RC moved=$QW_MOVED hints=$(hs_count) (want 3) out=$(tr '\n' '|' < "$QW_D/out" | cut -c1-400)"; fi
qw_done
QHINT=state qw_run none notqueued "MERGED CLEAN" "OPEN CLEAN"
if [[ "$QW_RC" -eq 0 && "$QW_MOVED" == no && "$(hs_count)" == 1 ]] \
   && grep -qxF "[pr-behind-sync] kind=state rc=0 — PR #$QUEUE_PR state: MERGED CLEAN (branch: feat)" "$QW_D/out" \
   && [[ "$(tail -1 "$QW_D/out")" == '[pr-behind-sync] kind=closed rc=0 — PR is MERGED — no sync needed' ]] \
   && ! grep -q 'kind=not_behind' "$QW_D/out"; then
  pass "H-S2 hint on stderr + MERGED CLEAN: ends kind=closed rc=0 (the hint no longer hides the MERGED state line as kind=not_behind)"
else fail "H-S2 hint + MERGED CLEAN: rc=$QW_RC moved=$QW_MOVED hints=$(hs_count) (want 1) out=$(tr '\n' '|' < "$QW_D/out" | cut -c1-400)"; fi
qw_done
# H-S3..H-S5: each of the loop's three reads fails in its own row (hintfail-<read>), so each failure line's text source is pinned exactly: a
# line built from the read's stdout (empty on a failed read) or from another read's stderr is red here, not only by mutation-anchor loss.
HS_FAIL='[pr-behind-sync] kind=gh rc=1 — gh pr view failed: gh: HTTP 502 from fixture'
QGHMODE=hintfail-head qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no && "$(hs_count)" == 1 && "$(cat "$QW_D/out")" == "$HS_FAIL" ]]; then
  pass "H-S3 a failed HEAD read whose stderr opens with the hint block names gh's first real error line (gh_err_line skips hint: and indented lines)"
else fail "H-S3 hint then error on the head read: rc=$QW_RC moved=$QW_MOVED hints=$(hs_count) (want 1) out=$(tr '\n' '|' < "$QW_D/out" | cut -c1-400)"; fi
qw_done
QGHMODE=hintfail-state qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 4 && "$QW_MOVED" == no && "$(hs_count)" == 1 && "$(cat "$QW_D/out")" == "$HS_FAIL" ]]; then
  pass "H-S4 a failed STATE read (the head read answered) whose stderr opens with the hint block names gh's first real error line, nothing else printed"
else fail "H-S4 hint then error on the state read: rc=$QW_RC moved=$QW_MOVED hints=$(hs_count) (want 1) out=$(tr '\n' '|' < "$QW_D/out" | cut -c1-400)"; fi
qw_done
QGHMODE=hintfail-post qw_run none notqueued "OPEN BEHIND" "OPEN CLEAN"
if [[ "$QW_RC" -eq 4 && "$QW_MOVED" == yes && "$(hs_count)" == 1 ]] \
   && grep -qxF '[pr-behind-sync] kind=pushed rc=0 — auto-sync 1 pushed — CI will re-run on new SHA' "$QW_D/out" \
   && [[ "$(tail -1 "$QW_D/out")" == '[pr-behind-sync] kind=gh rc=1 — post-push gh pr view failed: gh: HTTP 502 from fixture' ]] \
   && ! grep -q 'hint' "$QW_D/out"; then
  pass "H-S5 a failed POST-PUSH read whose stderr opens with the hint block ends on gh's first real error line (after kind=pushed)"
else fail "H-S5 hint then error on the post-push read: rc=$QW_RC moved=$QW_MOVED hints=$(hs_count) (want 1) out=$(tr '\n' '|' < "$QW_D/out" | cut -c1-400)"; fi
qw_done

unset PR_QUEUE_REPO

# --- argv strictness and --help (no fixture needed: neither touches git) ---------
rc_bogus=$(argv_rc 1 --bogus)
bogus_ok=0; grep -q '^\[pr-behind-sync\] kind=usage rc=2 — ' "$NOWT/out" && [[ ! -s "$NOWT/err" ]] && bogus_ok=1
rc_mixed=$(argv_rc 1 --step --max-attempts 3)
rc_noarg=$(argv_rc)
if [[ "$rc_bogus" -eq 2 && "$rc_mixed" -eq 2 && "$rc_noarg" -eq 2 && "$bogus_ok" -eq 1 ]]; then
  pass "unknown argument, --step with --max-attempts, and no PR all exit 2 with kind=usage on stdout (stderr empty)"
else
  fail "argv strictness: --bogus rc=$rc_bogus, mixed rc=$rc_mixed, no-arg rc=$rc_noarg (want 2), usage-on-stdout=$bogus_ok"
fi
# --max-attempts must be 1..999: 0, a leading zero and 4 digits are usage errors; 999
# parses (the run then stops at the not-a-worktree check, rc 3).
bad=""
for v in 0 08 1000 -1 ''; do r=$(argv_rc 1 --max-attempts "$v"); [[ "$r" -eq 2 ]] || bad+="[$v→$r] "; done
r999=$(argv_rc 1 --max-attempts 999)
if [[ -z "$bad" && "$r999" -eq 3 ]]; then
  pass "--max-attempts rejects 0/08/1000/-1/empty (rc 2), accepts 999"
else
  fail "--max-attempts validation: bad=${bad:-none} 999→$r999 (want 3)"
fi
rc_nowt=$(argv_rc 1 --step)
if [[ "$rc_nowt" -eq 3 ]] && grep -q '^\[pr-behind-sync\] kind=not_worktree rc=3 — ' "$NOWT/out" && [[ ! -s "$NOWT/err" ]]; then
  pass "not inside a work tree: rc 3, kind=not_worktree rc=3 on stdout"
else
  fail "not-a-worktree: rc=$rc_nowt out=$(tr '\n' ' ' < "$NOWT/out") err=$(tr '\n' ' ' < "$NOWT/err")"
fi
help_out="$(bash "$SUT" --help 2>/dev/null)"; rc_help=$?
if [[ "$rc_help" -eq 0 ]] && grep -q -- '--step' <<<"$help_out" && grep -q 'exit codes' <<<"$help_out" \
   && grep -qE '^  10 ' <<<"$help_out" && grep -qE '^  11 .*kind=noop' <<<"$help_out" && grep -qE '^  12 .*wrong_branch' <<<"$help_out" && grep -qE '^  13 .*merge queue' <<<"$help_out" && grep -q 'kind=dequeued' <<<"$help_out" \
   && grep -q 'kind=queued' <<<"$help_out" && grep -qE '^  4 .*kind=gh' <<<"$help_out" && grep -qi 'merge queue' <<<"$help_out"; then
  pass "--help: rc 0, names --step and the exit-code table incl. 11/12 and the merge-queue skip (the fences' capability probe)"
else
  fail "--help: rc=$rc_help out=$help_out"
fi

# --- one merge/push path: the standalone loop reaches git only through sync_step --
# (M8) An inline `git merge origin` or `git push` outside sync_step() would be a
# second copy of the state machine this script exists to hold once. Message lines
# (`echo`, `tag`) name git commands as next actions and are excluded.
outside="$(awk '/<<.USAGE.$/{doc=1; next} doc&&/^USAGE$/{doc=0; next} doc{next}
               /^sync_step\(\) \{/{in_fn=1} in_fn&&/^\}/{in_fn=0; next} !in_fn' "$SUT" \
  | grep -vE '^[[:space:]]*(#|echo |tag )' | grep -nE '(^|[^-])git (merge (origin|--abort|--no-edit)|push( |$))' || true)"
inside="$(awk '/^sync_step\(\) \{/{in_fn=1} in_fn&&/^\}/{exit} in_fn' "$SUT" | grep -cE 'git merge origin/main --no-edit' || true)"
if [[ -z "$outside" && "$inside" -eq 1 ]]; then
  pass "git merge/push appear only inside sync_step()"
else
  fail "merge/push outside sync_step: ${outside:-none}; merge lines inside: $inside (want 1)"
fi

# --- W6: the fetch in sync_step is bounded (#13693) ----------------------------------
# A `git` on PATH hangs 60 s on `fetch` only; the copied script's 120 s limit is cut to 1 s, and the row fails if that line is gone.
S_HF="$(mktemp -d "$TMPDIR/sync-step-hungfetch.XXXXXXXX")"
FIXTURES+=("$S_HF")
make_pair_ahead "$S_HF"
install_gh_forbidden "$S_HF/bin"
assert_fixture_dir "$S_HF"
command -v git > "$S_HF/real-git"
cat > "$S_HF/bin/git" <<'GITSTUB'
#!/usr/bin/env bash
case "${1:-}" in fetch) echo hung >> "$(dirname "$0")/fetches"; exec sleep 60 ;; esac
exec "$(cat "$(dirname "$0")/../real-git")" "$@"
GITSTUB
chmod +x "$S_HF/bin/git"
hf_sut="$S_HF/work/plugins/soleur/scripts/sync-pr-behind.sh"
hf_lines="$(grep -cE 'to=\(g?timeout -k 5 120\)' "$hf_sut" || true)"
sed -i.bak -E 's/(to=\(g?timeout -k 5) 120\)/\1 1)/' "$hf_sut" && rm -f "$hf_sut.bak"
before="$(git -C "$S_HF/work" rev-parse HEAD)"; hf_remote="$(git -C "$S_HF/origin.git" rev-parse feat)"
hf_t0=$SECONDS
run_step "$S_HF"; rc=$?
hf_dt=$((SECONDS - hf_t0))
if [[ "$CHAR_OK" -ne 1 ]]; then pass "W6 SKIPPED (no timeout/gtimeout): the bounded fetch cannot run"
elif [[ "$rc" -eq 5 && "$hf_lines" -eq 2 && "$hf_dt" -lt 30 && "$(grep -c . "$S_HF/bin/fetches")" -eq 1 ]] \
   && grep -q '^\[pr-behind-sync\] kind=fetch rc=124 — ' "$S_HF/out" \
   && [[ "$(git -C "$S_HF/work" rev-parse HEAD)" == "$before" && "$(git -C "$S_HF/origin.git" rev-parse feat)" == "$hf_remote" ]] \
   && no_gh "$S_HF"; then
  pass "W6 --step with a hung fetch: killed at the (test-shortened) limit, kind=fetch rc=124, exit 5, nothing merged or pushed (${hf_dt}s)"
else
  fail "W6 hung fetch: rc=$rc limit lines=$hf_lines (want 2) dt=${hf_dt}s out=$(tr '\n' ' ' < "$S_HF/out") err=$(tr '\n' ' ' < "$S_HF/err")"
fi
collect "$S_HF/out" "$S_HF/err"
rm -rf "$S_HF"

# --- both sync_step call sites are exactly `rc=0; sync_step || rc=$?` (T2) ---------
# errexit is suspended inside a function called from an `||` list; a bare call would
# let a display pipe's SIGPIPE kill the script before the --abort.
calls="$(grep -nE '(^|[^_[:alnum:]])sync_step([^_(]|$)' "$SUT" | grep -vE '^[0-9]+:[[:space:]]*#' || true)"
ncalls="$(grep -c . <<<"$calls")"
nexact="$(grep -cE '^[0-9]+:[[:space:]]*rc=0; sync_step \|\| rc=\$\?$' <<<"$calls")"
if [[ "$ncalls" -eq 2 && "$nexact" -eq 2 ]]; then
  pass "both sync_step call sites are exactly 'rc=0; sync_step || rc=\$?'"
else
  fail "sync_step call sites: $ncalls found, $nexact exact (want 2/2): $(tr '\n' ' ' <<<"$calls")"
fi

# --- every [pr-behind-sync] line is `kind=<k> rc=<n> ` on stdout (S4) ---------------
ntag="$(grep -c '\[pr-behind-sync\]' "$ALL_OUT" || true)"
badshape="$(grep '\[pr-behind-sync\]' "$ALL_OUT" | grep -vE '^\[pr-behind-sync\] kind=[a-z_]+ rc=[0-9]+ ' || true)"
onerr="$(grep '\[pr-behind-sync\]' "$ALL_ERR" || true)"
kinds="$(grep -oE '^\[pr-behind-sync\] kind=[a-z_]+' "$ALL_OUT" | sort -u | wc -l | tr -d ' ')"
if [[ "$ntag" -ge 30 && "$kinds" -ge 15 && -z "$badshape" && -z "$onerr" ]]; then
  pass "all $ntag [pr-behind-sync] lines ($kinds kinds) match 'kind=<k> rc=<n> ' and none reached stderr"
else
  fail "tag shape: $ntag lines (want >= 30), $kinds kinds (want >= 15); malformed: $(head -3 <<<"$badshape" | tr '\n' '|'); on stderr: $(head -3 <<<"$onerr" | tr '\n' '|')"
fi

tpl_check
echo "=== $PASS passed, $FAIL failed ==="
# The pin is an exact equality, not a floor: a row that silently stops running moves the count as surely as one added. 231 rows of #10832 plus the
# 36 row ids of the #10948 review fold-in (9 rows N3c N5e N13 N14 N15 N16 N17 N18 N19; 26 mutants G1-15..17, G3-1..8, G4-1/2, G5-1..3, G6-1..6, G7-1/2,
# G8-1/2; 1 control) = 267, plus 5 mutants of the fix round (G3-9, G3-10, G6-7, G6-8, G9-1) = 272, plus the 4 armed-classification rows of #11789
# (queued_null, entryonly_null, the not_queued disarmed control, noqueue_null) = 276, plus the 3 gh 2.106 hint rows (H-S1, H-S2, H-S3) = 279,
# plus the per-read hint failure rows (H-S4 state read, H-S5 post-push read) = 281, plus the gql-stub position-gate row (#13543) = 282,
# plus the non-numeric position row (#13578 review) = 283, plus its one-line string row (#13578 fix round 1) = 284,
# plus the 10 held-green rows of #13602 item 6 (HG1..HG10) = 294, plus HG11..HG14 of the #13709 review = 298,
# plus HG15 and HG15b (held drafts) of the #13709 fix round = 300, plus HG16 (the resolver bound, hang mode) = 301,
# plus W6 (the bounded fetch in sync_step, #13693) = 302.
# Moved deliberately, in the change that adds or removes a row.
[[ "$FAIL" -eq 0 && "$PASS" -eq 302 ]]
exit $?
