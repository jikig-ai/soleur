#!/usr/bin/env bash
# Offline tests for scripts/followthroughs/claude-5-6-watch-14844.sh: both vendors are stubbed, nothing leaves the machine.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$SCRIPT_DIR/claude-5-6-watch-14844.sh"
DAY=86400

SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT

PASS=0
FAIL=0

cat > "$SCRATCH/query.sh" <<'EOF'
#!/usr/bin/env bash
[[ -z "${SENTRY_ACTIONS_RO_TOKEN:-}" ]] || exit 99
# Both stores, the marker's own component, and the watched model.
for need in 's3Cluster' '_row_type = 1' "'claude-cost'" "= 'claude-sonnet-5-6'"; do
  [[ "$1" == *"$need"* ]] || exit 92
done
# `dt` is compared once, in the WHERE: see `markers` in the probe.
[[ "$(grep -oE 'dt [<>]' <<<"${1%%WHERE dt >*}" | wc -l)" == 0 ]] || exit 93
case "$1" in
  *"AND dt < toDateTime("*) period=before ;;
  *) period=after ;;
esac
[[ "${MOCK_BS_FAIL:-}" != "$period" ]] || exit 3
jq -c --arg p "$period" 'if has($p) then {s} + .[$p] else empty end' <<<"$MOCK_ROWS" 2>/dev/null || printf '%s\n' "$MOCK_ROWS"
EOF

cat > "$SCRATCH/curl" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $2 $3 $4 $5 $6" == "--disable --noproxy * --proto =https -g" ]] || exit 91
[[ -z "${SSLKEYLOGFILE:-}" ]] || exit 95
[[ "$*" != *sntrys_* ]] || exit 97
read -r header
[[ "$header" == 'header = "Authorization: Bearer sntrys_'* ]] || exit 98
url="${*: -1}"
[[ "$url" == "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?"*"model%3Aclaude-sonnet-5-6"* ]] || exit 99
case "$url" in
  *field=outcome*) tag=outcome list="${MOCK_CHAT:-}" ;;
  *field=reason*) tag=reason list="${MOCK_LEADER:-}" ;;
  *) exit 96 ;;
esac
body="$(jq -cn --arg t "$tag" --arg l "$list" '{data: ($l | split(" ") | map(select(. != "") | {($t): .}))}')"
printf '%s\nHTTP_STATUS:%s\n' "${MOCK_BODY:-$body}" "${MOCK_STATUS:-200}"
EOF
chmod +x "$SCRATCH/curl"

# The Better Stack rows of one source. ClickHouse sends counts as strings, and no row for a source without markers.
row() { # source; after the deploy: turns, ids, runs, failed; before it: runs, failed; markers on Sonnet or Opus
  jq -cn '$ARGS.positional as [$s, $turns, $ids, $runs, $failed, $was, $was_failed, $moved]
    | {s: $s}
      + (if $runs == "0" then {} else {after: {turns: $turns, ids: $ids, runs: $runs, failed: $failed, moved: $moved}} end)
      + (if $was == "0" then {} else {before: {turns: "0", ids: "0", runs: $was, failed: $was_failed, moved: $moved}} end)' \
    --args "$@"
}
CHAT="$(row agent-runner 5 2 5 0 9 0 14; row cc-soleur-go 15 6 15 0 20 0 35)"
LEADER="$(row leader-loop 12 5 12 0 0 0 12)"
JOB="$(row cron:cron-digest 0 0 2 0 5 0 7)"
GOOD="$CHAT"$'\n'"$LEADER"$'\n'"$JOB"

# check <name> <exit code> <text> <age in days> [VAR=value...]
check() {
  local name="$1" want="$2" text="$3" age="$4" out rc=0
  shift 4
  out="$(env PATH="$SCRATCH:$PATH" FT14844_QUERY_SH="$SCRATCH/query.sh" \
    FT14844_MERGE_EPOCH="$(($(date -u +%s) - age * DAY - 2760))" \
    BETTERSTACK_QUERY_HOST=h BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=p \
    SENTRY_ACTIONS_RO_TOKEN=sntrys_test SSLKEYLOGFILE=/dev/null MOCK_ROWS="$GOOD" "$@" bash "$PROBE" 2>&1)" || rc=$?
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
check "one failure needs a look" 5 "hosted chat: 1 failure(s) in 20" 9 MOCK_CHAT="rejected"
check "two failures in 41 turns are under 5%" 5 "hosted chat: 2 failure(s) in 41" 9 MOCK_CHAT="cut cut" MOCK_ROWS="$(row cc-soleur-go 41 9 41 0 0 0 41)"$'\n'"$LEADER"
check "two failures in 40 turns are 5%" 1 "hosted chat: 2 failures in 40" 9 MOCK_CHAT="cut cut" MOCK_ROWS="$(row cc-soleur-go 40 9 40 0 0 0 40)"$'\n'"$LEADER"
check "two failures with no turn counted" 1 "hosted chat: 2 failures in 0" 9 MOCK_CHAT="cut cut" MOCK_ROWS="$LEADER"
check "failures of the two surfaces do not add up" 5 "leader runs: 1 failure(s) in 5" 9 MOCK_CHAT="cut" MOCK_LEADER="leader_refused"
check "capped and fallback turns never revert" 5 "3 capped or fallback event(s)" 9 MOCK_CHAT="capped capped fallback"
check "two leader failures revert" 1 "leader runs: 2 failures in 5" 9 MOCK_LEADER="leader_tool_invalid leader_max_turns_exceeded"
check "the other model-caused leader reasons" 1 "leader runs: 3 failures in 5" 9 MOCK_LEADER="leader_refused leader_response_truncated anthropic_request_rejected"
check "a leader cost cap needs a look" 5 "leader runs: 2 capped or fallback event(s)" 9 MOCK_LEADER="cost_ceiling_exceeded byok_cap_exceeded"
check "a leader reason the model did not cause" 0 "PASS:" 9 MOCK_LEADER="anthropic_timeout anthropic_timeout"

check "a job that fails more often" 5 "cron-digest 1/2, before 0/5" 9 MOCK_ROWS="$CHAT"$'\n'"$LEADER"$'\n'"$(row cron:cron-digest 0 0 2 1 5 0 7)"
check "a job that fails as often as before" 0 "PASS:" 9 MOCK_ROWS="$CHAT"$'\n'"$LEADER"$'\n'"$(row cron:cron-digest 0 0 2 1 4 2 6)"
check "a new job that fails" 5 "cron-new 1/1, before 0/0" 9 MOCK_ROWS="$GOOD"$'\n'"$(row cron:cron-new 0 0 1 1 0 0 1)"
check "a job on another model family is not ours" 0 "PASS:" 9 MOCK_ROWS="$GOOD"$'\n'"$(row cron:cron-haiku 0 0 3 3 3 0 0)"
check "a job without a run is listed" 0 "since the deploy: cron-monthly" 9 MOCK_ROWS="$GOOD"$'\n'"$(row cron:cron-monthly 0 0 0 0 1 0 1)"

check "no marker at all" 3 "no SOLEUR_CLAUDE_COST marker" 2 MOCK_ROWS=""
check "Better Stack fails for the time after the deploy" 3 "Better Stack query failed" 9 MOCK_BS_FAIL=after
check "Better Stack fails for the time before it" 3 "Better Stack query failed" 9 MOCK_BS_FAIL=before
check "Better Stack sends an error text" 3 "unexpected shape" 9 MOCK_ROWS="Code: 159. Timeout"
check "Sentry refuses" 3 "Sentry query for hosted chat failed" 9 MOCK_STATUS=401
check "Sentry sends no data array" 3 "Sentry query for hosted chat failed" 9 MOCK_BODY='{"detail":"x"}'
check "no Sentry token" 3 "SENTRY_ACTIONS_RO_TOKEN" 9 SENTRY_ACTIONS_RO_TOKEN=
check "a token that would inject into curl's config" 3 "SENTRY_ACTIONS_RO_TOKEN" 9 SENTRY_ACTIONS_RO_TOKEN='sntrys_"x'
check "no Better Stack password" 3 "BETTERSTACK_QUERY_PASSWORD" 9 BETTERSTACK_QUERY_PASSWORD=
check "the release is still deploying" 2 "still deploying" 0 FT14844_MERGE_EPOCH="$(date -u +%s)"
check "no merge commit" 3 "(#14839)" 9 FT14844_MERGE_EPOCH=none

xtrace_rc=0
SENTRY_ACTIONS_RO_TOKEN=sntrys_test bash -x "$PROBE" >/dev/null 2>&1 || xtrace_rc=$?
if [[ "$xtrace_rc" == 78 ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: xtrace is not refused"; fi

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
TOTAL=$((PASS + FAIL))
if [[ "$TOTAL" -lt 34 ]]; then
  printf '[FATAL] anti-vacuity floor: only %d check(s) ran, expected >= 34.\n' "$TOTAL" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
