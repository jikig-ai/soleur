#!/usr/bin/env bash
# Follow-through for #14844: hosted chat, leader runs and scheduled jobs after the Claude 5.6 swap (#14551, PR #14839).
#
# Reads two channels, both from the deploy onwards:
#   - Better Stack SOLEUR_CLAUDE_COST markers: turns per surface and model, and each scheduled job's failed runs.
#   - Sentry events: `hosted-chat` / `chat-turn-stop` for chat, the spawn dead letter for leader runs.
#
# The revert rule and the window are ruling P16 in that PR's decision-challenges.md, and in the body of #14844.
# A gated tool that ran without approval also means revert, but no signal shows it: this probe cannot see that case.
#
# Exit codes (scripts/sweep-followthroughs.sh):
#   0 = PASS              both surfaces met their floor, nothing failed, and the eight days for jobs are over
#   1 = FAIL              revert rule met
#   2 = NOT YET           the window is open
#   3 = CANNOT ESTABLISH  a query failed, or no marker arrived at all
#   5 = ACTION REQUIRED   one failure, a capped or fallback turn, a job that fails more often, or a surface short of its floor
#
# Directive:
#   <!-- soleur:followthrough script=scripts/followthroughs/claude-5-6-watch-14844.sh earliest=<deploy> secrets=BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD,SENTRY_ACTIONS_RO_TOKEN -->
set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this probe handles live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac

export LC_ALL=C
# (#7873) Clear TLS, CA and proxy overrides before any credentialed curl.
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME \
      HOSTALIASES LOCALDOMAIN RES_OPTIONS \
      OPENSSL_CONF OPENSSL_MODULES OPENSSL_ENGINES LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT

readonly WATCHED_MODEL="claude-sonnet-5-6"
readonly CHAT_FLOOR=20 LEADER_FLOOR=5
readonly DAY=86400
readonly MIN_AGE=$((3 * DAY)) MAX_AGE=$((30 * DAY)) CRON_AGE=$((8 * DAY))

cannot() { printf 'CANNOT ESTABLISH: %s\n' "$1" >&2; exit 3; }
is_count() { [[ "$1" =~ ^[0-9]+$ ]]; }

# (#9597) A quote or a newline in the token would inject into curl's stdin config.
bearer_ok() { case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}" || cannot "SENTRY_ACTIONS_RO_TOKEN is missing or malformed"
for v in BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD; do
  [[ -n "${!v:-}" ]] || cannot "$v is not set"
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || cannot "no repository root"
QUERY_SH="${FT14844_QUERY_SH:-$REPO_ROOT/scripts/betterstack-query.sh}"
[[ -f "$QUERY_SH" ]] || cannot "betterstack-query.sh not found"

# The window starts 45 minutes after the squash commit, when the release is live on both servers.
merge_s="${FT14844_MERGE_EPOCH:-$(git -C "$REPO_ROOT" log -1 --format=%ct -E --grep='\(#14839\)$' HEAD 2>/dev/null)}"
is_count "$merge_s" || cannot "no commit whose subject ends in (#14839)"
now_s="$(date -u +%s)"
floor_s=$((merge_s + 2700))
age_s=$((now_s - floor_s))
if ((age_s <= 0)); then echo "NOT YET: the release is still deploying"; exit 2; fi

# ---- Better Stack: one row per source, for the time after the deploy and for the 35 days before the merge ----
# 35 days, so that a monthly job has a run to compare with. One query per period: with a second comparison on `dt` in the
# SELECT, the store leaves out archived rows without an error (measured 2026-12-28: 242 markers read as 1).
markers() { # $1: the period, as a condition on dt
  env -u SENTRY_ACTIONS_RO_TOKEN bash "$QUERY_SH" "SELECT s,
    countIf(m = '${WATCHED_MODEL}') AS turns, uniqExactIf(id, m = '${WATCHED_MODEL}') AS ids,
    count() AS runs, countIf(bad) AS failed,
    countIf(m LIKE 'claude-sonnet-5-%' OR m LIKE 'claude-opus-5-%') AS moved
  FROM (SELECT JSONExtractString(raw, 'message', 'source') AS s,
               JSONExtractString(raw, 'message', 'id') AS id,
               JSONExtractString(raw, 'message', 'model') AS m,
               (JSONExtractBool(raw, 'message', 'is_error')
                 OR JSONExtractString(raw, 'message', 'capture_status') != 'ok') AS bad
        FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
              UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
        WHERE $1
          AND raw LIKE '%\"SOLEUR_CLAUDE_COST\":true%'
          AND JSONExtractString(raw, 'message', 'component') = 'claude-cost')
  GROUP BY s FORMAT JSONEachRow" 2>/dev/null
}
after="$(markers "dt > toDateTime(${floor_s})")" || cannot "the Better Stack query failed"
before="$(markers "dt > toDateTime($((merge_s - 35 * DAY))) AND dt < toDateTime(${merge_s})")" || cannot "the Better Stack query failed"

# ClickHouse sends 64-bit counts as strings. A job with no earlier run has nothing to compare with, so any failure counts.
facts="$(jq -e -n --slurpfile after <(printf '%s' "$after") --slurpfile before <(printf '%s' "$before") '
  def by_source: map({(.s): (del(.s) | map_values(tonumber))}) | add // {};
  def total(f): map(f) | add // 0;
  ($after | by_source) as $a | ($before | by_source) as $b
  | {runs: 0, failed: 0, moved: 0} as $none
  | [($a + $b | keys[] | select(startswith("cron:"))) as $s
     | {job: $s[5:], now: ($a[$s] // $none), was: ($b[$s] // $none)}
     | select(.now.moved + .was.moved > 0)] as $jobs
  | { all: ([$a[]] | total(.runs)),
      chat: ([$a["agent-runner", "cc-soleur-go"] // empty] | total(.turns)),
      leader: ($a["leader-loop"].ids // 0),
      worse: ($jobs
        | map(select(.now.failed > 0 and (.was.runs == 0 or .now.failed * .was.runs > .was.failed * .now.runs))
              | "\(.job) \(.now.failed)/\(.now.runs), before \(.was.failed)/\(.was.runs)")
        | join("; ")),
      idle: ($jobs | map(select(.now.runs == 0) | .job) | join(", ")) }' 2>/dev/null)" \
  || cannot "the Better Stack reply has an unexpected shape"

fact() { jq -r --arg k "$1" '.[$k]' <<<"$facts"; }
all="$(fact all)" chat_n="$(fact chat)" leader_n="$(fact leader)" worse="$(fact worse)" idle="$(fact idle)"
for n in "$all" "$chat_n" "$leader_n"; do is_count "$n" || cannot "a count is not a number"; done

# ---- Sentry ----
utc() { date -u -d "@$1" '+%Y-%m-%dT%H:%M:%SZ'; }
START_ISO="$(utc "$floor_s")" END_ISO="$(utc "$now_s")"

# Prints the value of tag $1 for each event that matches $2, one per line. One page: 100 events are past every threshold.
sentry_values() {
  local tag="$1" query_enc resp status body
  query_enc="$(jq -rn --arg q "$2" '$q | @uri')" || return 1
  resp="$(curl --disable --noproxy '*' --proto '=https' -g -sS --max-time 20 -w '\nHTTP_STATUS:%{http_code}' -H "Accept: application/json" --config - "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&start=${START_ISO}&end=${END_ISO}&per_page=100&field=${tag}&field=timestamp&sort=-timestamp" < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN"))" || return 1
  status="${resp##*HTTP_STATUS:}"
  body="${resp%$'\n'HTTP_STATUS:*}"
  [[ "$status" == 200 ]] || return 1
  jq -r --arg t "$tag" 'if (.data | type) == "array" then (.data[] | .[$t] // "unknown") else error("shape") end' <<<"$body" 2>/dev/null
}
count_of() { grep -cxE "$1" <<<"$2" || true; }

chat_events="$(sentry_values outcome "feature:hosted-chat op:chat-turn-stop model:${WATCHED_MODEL}")" \
  || cannot "the Sentry query for hosted chat failed"
leader_events="$(sentry_values reason "feature:spawn-agent op:agent-on-spawn-requested model:${WATCHED_MODEL}")" \
  || cannot "the Sentry query for leader runs failed"

chat_bad="$(count_of 'refused|cut|rejected' "$chat_events")"
chat_look="$(count_of 'capped|fallback' "$chat_events")"
leader_bad="$(count_of 'leader_refused|leader_response_truncated|anthropic_request_rejected|leader_tool_invalid|leader_max_turns_exceeded' "$leader_events")"
leader_look="$(count_of 'cost_ceiling_exceeded|byok_cap_exceeded' "$leader_events")"

# ---- Verdict ----
revert="" look="" waiting=""

# Arguments: name, failures, turns or runs, floor, events that only need a look.
judge() {
  local name="$1" bad="$2" n="$3" floor="$4" other="$5"
  # With no turn counted, the failures are 100%.
  if ((bad >= 2 && bad * 100 >= 5 * n)); then
    revert+=" $name: $bad failures in $n."
  elif ((bad > 0)); then
    look+=" $name: $bad failure(s) in $n."
  fi
  if ((other > 0)); then look+=" $name: $other capped or fallback event(s)."; fi
  if ((n < floor && age_s >= MAX_AGE)); then
    look+=" $name: not exercised, $n of $floor after 30 days."
  elif ((n < floor || age_s < MIN_AGE)); then
    waiting+=" $name: $n of $floor."
  fi
}
judge "hosted chat" "$chat_bad" "$chat_n" "$CHAT_FLOOR" "$chat_look"
judge "leader runs" "$leader_bad" "$leader_n" "$LEADER_FLOOR" "$leader_look"
if [[ -n "$worse" ]]; then look+=" jobs that fail more often than before: $worse."; fi
if ((age_s < CRON_AGE)); then waiting+=" scheduled jobs: day $((age_s / DAY)) of 8."; fi

printf 'since=%s chat=%s/%s leader=%s/%s jobs without a run since the deploy: %s\n' \
  "$START_ISO" "$chat_bad" "$chat_n" "$leader_bad" "$leader_n" "${idle:-none}"

if [[ -n "$revert" ]]; then echo "FAIL: revert PR #14839.$revert"; exit 1; fi
if ((all == 0 && age_s >= DAY)); then cannot "no SOLEUR_CLAUDE_COST marker since the deploy, so turns could not be counted"; fi
if [[ -n "$look" ]]; then echo "ACTION REQUIRED: look into it.$look"; exit 5; fi
if [[ -n "$waiting" ]]; then echo "NOT YET:$waiting"; exit 2; fi
echo "PASS: hosted chat, leader runs and scheduled jobs held up on Claude 5.6."
