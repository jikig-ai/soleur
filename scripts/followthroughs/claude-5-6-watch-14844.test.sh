#!/usr/bin/env bash
# Offline tests for scripts/followthroughs/claude-5-6-watch-14844.sh: both vendors are stubbed, nothing leaves the machine.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$SCRIPT_DIR/claude-5-6-watch-14844.sh"
DAY=86400
FIXED_NOW=1800000000

SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT

PASS=0
FAIL=0

cat > "$SCRATCH/query.sh" <<'EOF'
#!/usr/bin/env bash
[[ -z "${SENTRY_ACTIONS_RO_TOKEN:-}" ]] || exit 99
[[ -z "${GH_TOKEN:-}" ]] || exit 98
# Both stores, the watched model, and every field that the verdict needs.
sql="$(tr -s ' \n' ' ' <<<"$1")"
while IFS= read -r need; do
  [[ "$sql" == *"$need"* ]] || { echo "the query lacks: $need" >&2; exit 92; }
done <<'NEED'
s3Cluster(primary, $BS_TABLE_S3) WHERE _row_type = 1
countIf(m = 'claude-sonnet-5-6' AND answered) AS turns, uniqExactIf(id, m = 'claude-sonnet-5-6') AS ids
count() AS runs, countIf(bad) AS failed
if(JSONExtractString(raw, 'message', 'context') = 'soleur-go-runner', 'runaway', JSONExtractString(raw, 'message', 'source')) AS s
JSONExtractString(raw, 'message', 'id') AS id
JSONExtractString(raw, 'message', 'model') AS m
JSONExtractInt(raw, 'message', 'output_tokens') > 0 AS answered
(JSONExtractBool(raw, 'message', 'is_error') OR JSONExtractString(raw, 'message', 'capture_status') != 'ok') AS bad
raw LIKE '%"SOLEUR_CLAUDE_COST":true%' AND JSONExtractString(raw, 'message', 'component') = 'claude-cost'
JSONExtractString(raw, 'message', 'context') = 'soleur-go-runner' AND startsWith(JSONExtractString(raw, 'message', 'msg'), 'runner_runaway fired')
NEED
# `dt` is compared once, in the WHERE: see `markers` in the probe.
[[ "$(grep -oE 'dt [<>]' <<<"${1%%WHERE dt >*}" | wc -l)" == 0 ]] || exit 93
if [[ "$sql" =~ WHERE\ dt\ \>\ toDateTime\(([0-9]+)\)\ AND\ dt\ \<\ toDateTime\(([0-9]+)\) ]]; then
  case $(((BASH_REMATCH[2] - BASH_REMATCH[1]) / 86400)) in
    35) period=before ;;
    8) period=recent ;;
    *) exit 94 ;;
  esac
else
  period=after
  if [[ -n "${MOCK_EXPECT_FLOOR:-}" ]]; then
    [[ "$sql" == *"WHERE dt > toDateTime(${MOCK_EXPECT_FLOOR})"* ]] || {
      echo "expected after floor ${MOCK_EXPECT_FLOOR}, got: $sql" >&2
      exit 90
    }
  fi
fi
[[ "${MOCK_BS_FAIL:-}" != "$period" ]] || exit 3
jq -c --arg p "$period" 'if has($p) then {s} + .[$p] else empty end' <<<"$MOCK_ROWS" 2>/dev/null || printf '%s\n' "$MOCK_ROWS"
EOF

cat > "$SCRATCH/curl" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $2 $3 $4 $5 $6" == "--disable --noproxy * --proto =https -g" ]] || exit 91
[[ -z "${SSLKEYLOGFILE:-}" ]] || exit 95
[[ -z "${GH_TOKEN:-}" ]] || exit 94
[[ "$*" != *sntrys_* ]] || exit 97
read -r header
[[ "$header" == 'header = "Authorization: Bearer sntrys_'* ]] || exit 98
url="${*: -1}"
[[ "$url" == "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?"* ]] || exit 99
query="${url#*&query=}"
query="${query%%&*}"
fields="$(grep -oE 'field=[a-z_]+' <<<"$url" | cut -d= -f2 | tr '\n' ' ')"
# The whole query, decoded: Sentry answers a mistyped one with an empty list, which reads as "no failures".
case "$(printf '%b' "${query//%/\\x}") -> $fields" in
  "feature:hosted-chat op:chat-turn-stop model:claude-sonnet-5-6 !outcome:capped !has:routing project:web-platform environment:production -> outcome api_status timestamp ")
    tag=outcome list="${MOCK_CHAT:-}" ;;
  "feature:hosted-chat op:chat-turn-stop model:claude-sonnet-5-6 !outcome:capped has:routing project:web-platform environment:production -> outcome api_status timestamp ")
    tag=outcome list="${MOCK_ROUTING:-}" ;;
  "feature:hosted-chat op:chat-turn-stop model:[claude-sonnet-5-6,unknown] outcome:capped project:web-platform environment:production -> outcome timestamp ")
    tag=outcome list="${MOCK_CAPS:-}" ;;
  "feature:spawn-agent op:agent-on-spawn-requested model:claude-sonnet-5-6 project:web-platform environment:production -> reason timestamp ")
    tag=reason list="${MOCK_LEADER:-}" ;;
  "feature:spawn-agent op:agent-on-spawn-requested reason:leader_internal_error !has:model project:web-platform environment:production -> reason timestamp ")
    tag=reason list="${MOCK_HUNG:-}" ;;
  *) exit 96 ;;
esac
# "errored:404" is an event with the outcome `errored` and the api_status `404`.
body="$(jq -cn --arg t "$tag" --arg l "$list" \
  '{data: ($l | split(" ") | map(select(. != "") | split(":") | {($t): .[0], api_status: .[1]}))}')"
printf '%s\nHTTP_STATUS:%s\n' "${MOCK_BODY:-$body}" "${MOCK_STATUS:-200}"
EOF
chmod +x "$SCRATCH/curl"

# The Better Stack rows of one source. ClickHouse sends counts as strings, and no row for a source without markers.
row() { # source; after the deploy: turns, ids, runs, failed; before it: runs, failed; markers on Sonnet or Opus; runs in the last 8 days before it
  jq -cn '$ARGS.positional as [$s, $turns, $ids, $runs, $failed, $was, $was_failed, $moved, $recent]
    | {s: $s}
      + (if $runs == "0" then {} else {after: {turns: $turns, ids: $ids, runs: $runs, failed: $failed, moved: $moved}} end)
      + (if $was == "0" then {} else {before: {turns: "0", ids: "0", runs: $was, failed: $was_failed, moved: $moved}} end)
      + (if ($recent // "0") == "0" then {} else {recent: {turns: "0", ids: "0", runs: $recent, failed: "0", moved: $moved}} end)' \
    --args "$@"
}
CHAT="$(row agent-runner 5 2 5 0 9 0 14; row cc-soleur-go 15 6 15 0 20 0 35)"
LEADER="$(row leader-loop 12 5 12 0 0 0 12)"
JOB="$(row cron:cron-digest 0 0 2 0 5 0 7 1)"
GOOD="$CHAT"$'\n'"$LEADER"$'\n'"$JOB"

# check <name> <exit code> <text> <age in days> [VAR=value...]
check() {
  local name="$1" want="$2" text="$3" age="$4" out rc=0
  shift 4
  out="$(env PATH="$SCRATCH:$PATH" FT14844_QUERY_SH="$SCRATCH/query.sh" \
    FT14844_NOW_EPOCH="$FIXED_NOW" \
    FT14844_MERGE_EPOCH="$((FIXED_NOW - age * DAY - 2760))" \
    FT14844_DEPLOY_END_EPOCH="$((FIXED_NOW - age * DAY - 60))" \
    BETTERSTACK_QUERY_HOST=h BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=p \
    SENTRY_ACTIONS_RO_TOKEN=sntrys_test GH_TOKEN=ghs_test SSLKEYLOGFILE=/dev/null MOCK_ROWS="$GOOD" "$@" bash "$PROBE" 2>&1)" || rc=$?
  if [[ "$rc" == "$want" && "$out" == *"$text"* ]]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL: %s (want %s and "%s", got %s)\n%s\n' "$name" "$want" "$text" "$rc" "$out"
  fi
}

check "all floors met after eight days" 0 "PASS:" 9
check "day 5: the jobs still wait" 2 "scheduled jobs: day 5 of 8" 5
check "day 2: both floors met, 72 hours not over" 2 "hosted chat: 20 of 20" 2
check "short of the chat floor" 2 "hosted chat: 5 of 20" 9 MOCK_ROWS="$(row agent-runner 5 2 5 0 9 0 14)"$'\n'"$LEADER"
check "short of the leader floor: runs count, not turns" 2 "leader runs: 4 of 5" 9 MOCK_ROWS="$CHAT"$'\n'"$(row leader-loop 30 4 30 0 0 0 30)"
check "short of a floor at day 30 is not a pass" 5 "leader runs: not exercised, 0 of 5" 31 MOCK_ROWS="$CHAT"

check "two chat failures revert, also on day 0" 1 "hosted chat: 2 failures in 20" 0 MOCK_CHAT="refused cut"
check "a failure is not also listed as a value without a rule" 5 \
  "hosted chat: 1 failure(s) in 20. leader runs: 1 byok_cap_exceeded." 9 MOCK_CHAT="rejected" MOCK_LEADER="byok_cap_exceeded"
check "one failure needs a look" 5 "hosted chat: 1 failure(s) in 20" 9 MOCK_CHAT="rejected"
check "two failures in 41 turns are under 5%" 5 "hosted chat: 2 failure(s) in 41" 9 MOCK_CHAT="cut cut" MOCK_ROWS="$(row cc-soleur-go 41 9 41 0 0 0 41)"$'\n'"$LEADER"
check "two failures in 40 turns are 5%" 1 "hosted chat: 2 failures in 40" 9 MOCK_CHAT="cut cut" MOCK_ROWS="$(row cc-soleur-go 40 9 40 0 0 0 40)"$'\n'"$LEADER"
check "two failures with no turn counted" 1 "hosted chat: 2 failures in 0" 9 MOCK_CHAT="cut cut" MOCK_ROWS="$LEADER"
check "failures of the two surfaces do not add up" 5 "leader runs: 1 failure(s) in 5" 9 MOCK_CHAT="cut" MOCK_LEADER="leader_refused"
check "a turn that the fallback model finished needs a look" 5 "hosted chat: 2 fallback." 9 MOCK_CHAT="fallback fallback"
check "capped turns are normal use" 0 "capped=3 (15%) " 9 MOCK_CAPS="capped capped capped"
check "a stopped chapter choice is not a second failure" 5 \
  "hosted chat: 1 failure(s) in 20. hosted chat, choosing a chapter of a PDF: 1 errored:404." 9 MOCK_CHAT="errored:404" MOCK_ROUTING="errored:404"
check "a model the key cannot use is a failure" 1 "hosted chat: 2 failures in 20" 9 MOCK_CHAT="errored:404 errored:403"
check "another API error needs a look" 5 "look into it. hosted chat: 1 errored:429, 2 errored:5xx, 1 errored:other." 9 \
  MOCK_CHAT="errored:5xx errored:other errored:429 errored:5xx"
check "a chat outcome without a rule" 5 "hosted chat: no rule for 1 errored, 1 paused." 9 MOCK_CHAT="paused errored"
check "a tag value is cut down before it is printed" 5 "no rule for 1 ?b?x?." 9 MOCK_CHAT="<b>x;"
check "turns that the runner ended" 5 "hosted chat: 2 turn(s) that the runner ended" 9 MOCK_ROWS="$GOOD"$'\n'"$(row runaway 0 0 2 2 1 1 0)"
check "a runaway line is not a cost marker" 3 "no SOLEUR_CLAUDE_COST marker" 2 MOCK_ROWS="$(row runaway 0 0 2 2 0 0 0)"
check "leader runs that timed out or crashed" 5 "leader runs: 1 that timed out or crashed" 9 MOCK_HUNG="leader_internal_error"
check "two leader failures revert" 1 "leader runs: 2 failures in 5" 9 MOCK_LEADER="leader_tool_invalid leader_max_turns_exceeded"
check "the other model-caused leader reasons" 1 "leader runs: 3 failures in 5" 9 MOCK_LEADER="leader_refused leader_response_truncated anthropic_request_rejected"
check "a leader cost cap needs a look" 5 "leader runs: 1 byok_cap_exceeded, 1 cost_ceiling_exceeded." 9 MOCK_LEADER="cost_ceiling_exceeded byok_cap_exceeded"
check "a leader reason without a rule" 5 "leader runs: no rule for 2 anthropic_timeout." 9 MOCK_LEADER="anthropic_timeout anthropic_timeout"

check "a job that fails more often" 5 "cron-digest 1/2, before 0/5" 9 MOCK_ROWS="$CHAT"$'\n'"$LEADER"$'\n'"$(row cron:cron-digest 0 0 2 1 5 0 7)"
check "a job that fails as often as before" 0 "PASS:" 9 MOCK_ROWS="$CHAT"$'\n'"$LEADER"$'\n'"$(row cron:cron-digest 0 0 2 1 4 2 6)"
check "a new job that fails" 5 "cron-new 1/1, before 0/0" 9 MOCK_ROWS="$GOOD"$'\n'"$(row cron:cron-new 0 0 1 1 0 0 1)"
check "a job on another model family is not ours" 0 "PASS:" 9 MOCK_ROWS="$GOOD"$'\n'"$(row cron:cron-haiku 0 0 3 3 3 0 0)"
check "a job without a run is listed" 0 "since the deploy: cron-monthly" 9 MOCK_ROWS="$GOOD"$'\n'"$(row cron:cron-monthly 0 0 0 0 1 0 1)"
STOPPED="$GOOD"$'\n'"$(row cron:cron-promote 0 0 0 0 5 0 5 1)"
check "a weekly job that did not run since" 5 "not since the deploy: cron-promote." 9 MOCK_ROWS="$STOPPED"
check "a weekly job gets eight days" 2 "scheduled jobs: day 7 of 8" 7 MOCK_ROWS="$STOPPED"

check "no marker at all" 3 "no SOLEUR_CLAUDE_COST marker" 2 MOCK_ROWS=""
check "Better Stack fails for the time after the deploy" 3 "Better Stack query failed" 9 MOCK_BS_FAIL=after
check "Better Stack fails for the time before it" 3 "Better Stack query failed" 9 MOCK_BS_FAIL=before
check "Better Stack fails for the last week before it" 3 "Better Stack query failed" 9 MOCK_BS_FAIL=recent
check "Better Stack sends an error text" 3 "unexpected shape" 9 MOCK_ROWS="Code: 159. Timeout"
check "Sentry refuses" 3 "Sentry query for hosted chat failed" 9 MOCK_STATUS=401
check "Sentry sends no data array" 3 "Sentry query for hosted chat failed" 9 MOCK_BODY='{"detail":"x"}'
check "no Sentry token" 3 "SENTRY_ACTIONS_RO_TOKEN" 9 SENTRY_ACTIONS_RO_TOKEN=
check "a token that would inject into curl's config" 3 "SENTRY_ACTIONS_RO_TOKEN" 9 SENTRY_ACTIONS_RO_TOKEN='sntrys_"x'
check "no Better Stack password" 3 "BETTERSTACK_QUERY_PASSWORD" 9 BETTERSTACK_QUERY_PASSWORD=
check "the release is still deploying" 2 "still deploying" 0 FT14844_DEPLOY_END_EPOCH="$((FIXED_NOW + 60))"
check "non-numeric deploy end override is rejected" 3 "FT14844_DEPLOY_END_EPOCH is not numeric" 9 FT14844_DEPLOY_END_EPOCH=abc
check "leading-zero deploy end override is rejected" 3 "FT14844_DEPLOY_END_EPOCH is not numeric" 9 FT14844_DEPLOY_END_EPOCH=08
check "non-numeric now override is rejected" 3 "FT14844_NOW_EPOCH is not a valid epoch" 9 FT14844_NOW_EPOCH=abc
check "leading-zero now override is rejected" 3 "FT14844_NOW_EPOCH is not a valid epoch" 9 FT14844_NOW_EPOCH=08

# The merge commit, looked up in a small repository: the squash commit nine days ago, then commits that only quote it.
REPO="$SCRATCH/repo"
commit() { # days ago, message...
  local when
  when="$((FIXED_NOW - $1 * DAY - 7200))"
  shift
  GIT_AUTHOR_DATE="$when +0000" GIT_COMMITTER_DATE="$when +0000" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
    git -C "$REPO" -c user.name=t -c user.email=t@example.test commit -q --allow-empty "$@"
}
GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git init -q "$REPO"
commit 10 -m "chore: before"
check "no merge commit" 3 "no commit whose subject ends in (#14839)" 9 FT14844_MERGE_EPOCH= FT14844_REPO="$REPO"
commit 9 -m "feat: move to Claude 5.6 (#14839)"
MERGE_14839_SHA="$(git -C "$REPO" rev-parse HEAD)"
commit 1 -m "fix: a follow-up (#14900)" -m "Goes with feat: move to Claude 5.6 (#14839)"
commit 1 -m "chore: name (#14839) in the subject (#14901)"
check "pre-merge baseline resolves the squash commit" 0 "PASS:" 9 FT14844_MERGE_EPOCH= FT14844_REPO="$REPO"

# Stub deploy-arm.sh and gh to exercise real deploy-window-start.sh integration (and mutual secret isolation).
cat > "$SCRATCH/deploy-arm.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ -z "${SENTRY_ACTIONS_RO_TOKEN:-}${BETTERSTACK_QUERY_HOST:-}${BETTERSTACK_QUERY_USERNAME:-}${BETTERSTACK_QUERY_PASSWORD:-}" ]] || exit 88
[[ -n "${GH_TOKEN:-}" ]] || exit 89
[[ "$1" == "find" && "$2" == "${EXPECT_MERGE_SHA}" ]] || exit 87
printf '%s\n' "${MOCK_ARM_OUT:-ARM=52587683786 DEPLOYED_SHA=$2 MATCH=exact DEPLOY=success CI=success}"
exit "${MOCK_ARM_RC:-0}"
EOF
chmod +x "$SCRATCH/deploy-arm.sh"

cat > "$SCRATCH/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ -z "${SENTRY_ACTIONS_RO_TOKEN:-}${BETTERSTACK_QUERY_HOST:-}${BETTERSTACK_QUERY_USERNAME:-}${BETTERSTACK_QUERY_PASSWORD:-}" ]] || exit 88
[[ -n "${GH_TOKEN:-}" ]] || exit 89
want_url="repos/{owner}/{repo}/actions/runs/${MOCK_ARM_ID:-52587683786}/jobs?per_page=100"
if [[ $# -ne 4 || "$1" != "api" || "$2" != "--paginate" || "$3" != "--slurp" || "$4" != "$want_url" ]]; then
  printf 'unexpected gh argv: %s\n' "$*" >&2
  exit 64
fi
printf '%s\n' "${MOCK_GH_JSON:-}"
EOF
chmod +x "$SCRATCH/gh"

DEPLOY_END_9D="$((FIXED_NOW - 9 * DAY))"
DEPLOY_END_9D_ISO="$(jq -nr --argjson t "$DEPLOY_END_9D" '$t | todateiso8601')"
GH_JOBS_OK="[{\"jobs\":[{\"id\":101,\"name\":\"verify-peer-deploy\",\"status\":\"completed\",\"conclusion\":\"success\",\"completed_at\":\"${DEPLOY_END_9D_ISO}\"}]}]"
GH_JOBS_PENDING='[{"jobs":[{"id":101,"name":"verify-peer-deploy","status":"in_progress","conclusion":null,"completed_at":null}]}]'
GH_JOBS_FAIL="[{\"jobs\":[{\"id\":101,\"name\":\"verify-peer-deploy\",\"status\":\"completed\",\"conclusion\":\"failure\",\"completed_at\":\"${DEPLOY_END_9D_ISO}\"}]}]"

# Commit time is 2 hours before deploy end; after-query floor must be deploy end (not commit time + 45m).
check "deploy-window-start rc 0 uses verify-peer-deploy completion epoch" 0 "since=${DEPLOY_END_9D_ISO}" 9 \
  FT14844_MERGE_EPOCH= FT14844_DEPLOY_END_EPOCH= FT14844_REPO="$REPO" \
  DEPLOY_ARM_SH="$SCRATCH/deploy-arm.sh" EXPECT_MERGE_SHA="$MERGE_14839_SHA" \
  MOCK_GH_JSON="$GH_JOBS_OK" MOCK_EXPECT_FLOOR="$DEPLOY_END_9D"
check "deploy-window-start rc 2 (still deploying) -> NOT YET" 2 "still deploying" 9 \
  FT14844_MERGE_EPOCH= FT14844_DEPLOY_END_EPOCH= FT14844_REPO="$REPO" \
  DEPLOY_ARM_SH="$SCRATCH/deploy-arm.sh" EXPECT_MERGE_SHA="$MERGE_14839_SHA" \
  MOCK_GH_JSON="$GH_JOBS_PENDING"
check "deploy-window-start rc 3 (failed verify-peer-deploy) -> CANNOT ESTABLISH" 3 "deploy-window-start failed" 9 \
  FT14844_MERGE_EPOCH= FT14844_DEPLOY_END_EPOCH= FT14844_REPO="$REPO" \
  DEPLOY_ARM_SH="$SCRATCH/deploy-arm.sh" EXPECT_MERGE_SHA="$MERGE_14839_SHA" \
  MOCK_GH_JSON="$GH_JOBS_FAIL"
check "missing GH_TOKEN when deploy-end seam unset -> CANNOT ESTABLISH" 3 "GH_TOKEN is not set" 9 \
  FT14844_MERGE_EPOCH= FT14844_DEPLOY_END_EPOCH= FT14844_REPO="$REPO" GH_TOKEN=

# ---- The names in the probe are the names in the TypeScript that sends them ----
SERVER="$SCRIPT_DIR/../../apps/web-platform/server"
same() { # name, value from the probe, value from the source
  if [[ -n "$2" && "$2" == "$3" ]]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL: %s\n  probe:  %s\n  source: %s\n' "$1" "$2" "$3"
  fi
}
set_of() { tr -s ' \n' '\n' | sort -u | paste -sd' ' -; }
probe_list() { sed -nE "s/^readonly $1='(.*)'\$/\1/p" "$PROBE" | tr '|' '\n'; }
const() { sed -nE "s/^export const $2 = \"([^\"]+)\".*/\1/p" "$SERVER/$1"; }
# The string members of `export type <name> = "a" | "b";`, without comments.
union() { sed 's@ *//.*@@' "$1" | awk -v t="$2" '$0 ~ "^export type " t " =" { on = 1 } on { print } on && /;$/ { exit }' | grep -oE '"[a-z0-9_-]+"' | tr -d '"'; }
missing() { comm -23 <(printf '%s\n' "$1" | sort -u) <(printf '%s\n' "$2" | sort -u) | set_of; }

same "the chat event" "$(sed -nE 's/^CHAT="(.*)"$/\1/p' "$PROBE")" \
  "feature:$(const chat-turn-stop.ts CHAT_TURN_STOP_FEATURE) op:$(const chat-turn-stop.ts CHAT_TURN_STOP_OP)"
same "the leader event" "$(sed -nE 's/^LEADER="(.*)"$/\1/p' "$PROBE")" \
  "feature:$(const spawn-dead-letter.ts SPAWN_DEAD_LETTER_FEATURE) op:$(const spawn-dead-letter.ts SPAWN_DEAD_LETTER_OP)"
same "the tag of a chapter choice" "$(grep -oE ' has:[a-z]+' "$PROBE" | sort -u | cut -d: -f2)" \
  "$(sed -nE 's/.*\? \{ ([a-z]+): "true" \}.*/\1/p' "$SERVER/chat-turn-stop.ts")"
same "the watched model is the model of hosted chat" "$(sed -nE 's/^readonly WATCHED_MODEL="(.*)"$/\1/p' "$PROBE")" \
  "$(const agent-model-defaults.ts AGENT_DEFAULT_MODEL)"
same "and of the leader runs" "$(sed -nE 's/^readonly WATCHED_MODEL="(.*)"$/\1/p' "$PROBE")" \
  "$(const inngest/leader-prompts/constants.ts SONNET_MODEL)"
# Both ways: an outcome that is new in the source needs a rule here.
same "the chat outcomes" "$( (probe_list CHAT_FAILED; probe_list CHAT_LOOK; echo capped) | cut -d: -f1 | set_of)" \
  "$(union "$SERVER/chat-turn-stop.ts" ChatTurnOutcome | set_of)"
same "the API statuses" "$( (probe_list CHAT_FAILED; probe_list CHAT_LOOK) | sed -n 's/^errored://p' | set_of)" \
  "$(union "$SERVER/chat-turn-stop.ts" ChatTurnApiStatus | set_of)"
reasons="$(union "$SERVER/../lib/failure-reason.ts" FailureReason)"
same "every leader reason exists" "none:$(missing "$(probe_list LEADER_FAILED; probe_list LEADER_LOOK; echo leader_internal_error)" "$reasons")" "none:"
same "every cost source exists" \
  "none:$(missing "$(grep -oE '\$a\["[^]]+\]' "$PROBE" | grep -oE '"[a-z-]+"' | tr -d '"')" "$(union "$SERVER/claude-cost-marker.ts" ClaudeCostSource)")" "none:"
same "jobs have the cron: prefix" "$(grep -oE 'startswith\("[a-z]+:"\)' "$PROBE" | cut -d'"' -f2)" \
  "$(sed -nE 's/^  \| `([a-z]+:)\$\{string\}`;$/\1/p' "$SERVER/claude-cost-marker.ts")"
same "every marker field exists" \
  "none:$(missing "$(printf '%s\n' source id model output_tokens is_error capture_status)" \
    "$(sed -n '/^export interface ClaudeCostMarker {/,/^}/p' "$SERVER/claude-cost-marker.ts" | sed -nE 's/^  ([a-z_]+)\??:.*/\1/p')")" "none:"
same "the marker's component" "$(grep -oE "'component'\) = '[a-z-]+'" "$PROBE" | cut -d"'" -f4)" \
  "$(sed -nE 's/^const log = pino\(\{ base: \{ component: "([a-z-]+)" \} \}\);$/\1/p' "$SERVER/claude-cost-marker.ts")"
same "the runner's log context" "$(grep -oE "'context'\) = '[a-z-]+'" "$PROBE" | cut -d"'" -f4 | set_of)" \
  "$(sed -nE 's/^const log = createChildLogger\("([a-z-]+)"\);$/\1/p' "$SERVER/soleur-go-runner.ts")"
same "both runaway lines" "$(printf "runner_runaway fired\nrunner_runaway fired")" \
  "$(grep -oE '^ +"runner_runaway fired \(' "$SERVER/soleur-go-runner.ts" | sed -E 's/^ +"(.*) \($/\1/')"
same "the Sentry environment" "environment: process.env.NODE_ENV," \
  "$(sed -nE 's/^  (environment: .*)$/\1/p' "$SERVER/../sentry.server.config.ts")"

xtrace_rc=0
SENTRY_ACTIONS_RO_TOKEN=sntrys_test bash -x "$PROBE" >/dev/null 2>&1 || xtrace_rc=$?
if [[ "$xtrace_rc" == 78 ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: xtrace is not refused"; fi

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
TOTAL=$((PASS + FAIL))
if [[ "$TOTAL" -lt 71 ]]; then
  printf '[FATAL] anti-vacuity floor: only %d check(s) ran, expected >= 71.\n' "$TOTAL" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
