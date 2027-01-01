#!/usr/bin/env bash
# Follow-through for #14844: hosted chat, leader runs and scheduled jobs after the Claude 5.6 swap (#14551, PR #14839).
#
# Reads two channels, both from the deploy onwards:
#   - Better Stack: SOLEUR_CLAUDE_COST markers (turns per surface and model, and each scheduled job's failed runs), and the
#     chat runner's `runner_runaway fired` lines, for turns that end without a marker.
#   - Sentry events: `hosted-chat` / `chat-turn-stop` for chat, the spawn dead letter for leader runs.
#
# The revert rule and the window are ruling P16 in that PR's decision-challenges.md, and in the body of #14844.
# A gated tool that ran without approval also means revert, but no signal shows it: this probe cannot see that case.
# Nor does it count a conversation that ended with `internal_error` (the turn that picks a PDF chapter gave no text, or the CLI
# died without a result). Sentry has those, without the tags that a query here needs.
#
# Exit codes (scripts/sweep-followthroughs.sh):
#   0 = PASS              both surfaces met their floor, nothing failed, and the eight days for jobs are over
#   1 = FAIL              revert rule met
#   2 = NOT YET           the window is open
#   3 = CANNOT ESTABLISH  a query failed, or no marker arrived at all
#   5 = ACTION REQUIRED   one failure, any other event but a chat cap, a run or turn that hung, a job that fails more often or
#                         stopped running, or a surface short of its floor
# A chat turn that reached its cost cap is normal use: the status line counts it, the verdict does not.
#
# Directive:
#   <!-- soleur:followthrough script=scripts/followthroughs/claude-5-6-watch-14844.sh earliest=<deploy> secrets=BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD,SENTRY_ACTIONS_RO_TOKEN,GH_TOKEN -->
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

# What an event means. A value in neither list of its surface is "look into it" too, so a new one never reads as a pass.
# claude-5-6-watch-14844.test.sh compares these values, and the names in the queries, with the TypeScript that sends them.
readonly CHAT_FAILED='refused|cut|rejected|errored:403|errored:404'
readonly CHAT_LOOK='fallback|errored:429|errored:5xx|errored:other'
readonly LEADER_FAILED='leader_refused|leader_response_truncated|anthropic_request_rejected|leader_tool_invalid|leader_max_turns_exceeded'
readonly LEADER_LOOK='cost_ceiling_exceeded|byok_cap_exceeded'

cannot() { printf 'CANNOT ESTABLISH: %s\n' "$1" >&2; exit 3; }
is_count() { [[ "$1" =~ ^[0-9]+$ ]]; }
is_epoch() { [[ "$1" =~ ^[1-9][0-9]*$ ]]; }

# (#9597) A quote or a newline in the token would inject into curl's stdin config.
bearer_ok() { case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}" || cannot "SENTRY_ACTIONS_RO_TOKEN is missing or malformed"
for v in BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD; do
  [[ -n "${!v:-}" ]] || cannot "$v is not set"
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || cannot "no repository root"
QUERY_SH="${FT14844_QUERY_SH:-$REPO_ROOT/scripts/betterstack-query.sh}"
[[ -f "$QUERY_SH" ]] || cannot "betterstack-query.sh not found"

# The post-deploy window starts when verify-peer-deploy finished for #14839 (not commit time + 45m:
# under a merge queue, commit time is when the PR joined the queue, hours before deploy). `merge_s`
# is kept only for the pre-merge baseline queries (`before`/`recent`). Read the subject only:
# `git log --grep` also matches a body line, and a later commit can quote this PR there.
merge_sha="" merge_s="${FT14844_MERGE_EPOCH:-}"
if [[ -z "$merge_s" || -z "${FT14844_DEPLOY_END_EPOCH:-}" ]]; then
  merge_info="$(git -C "${FT14844_REPO:-$REPO_ROOT}" log --format='%H %ct %s' HEAD 2>/dev/null | awk '/\(#14839\)$/ { print $1, $2; exit }')"
  read -r _git_sha _git_ct <<<"$merge_info"
  merge_sha="${_git_sha:-}"
  [[ -n "$merge_s" ]] || merge_s="${_git_ct:-}"
fi
is_epoch "$merge_s" || cannot "no commit whose subject ends in (#14839)"
if [[ -n "${FT14844_NOW_EPOCH:-}" ]]; then
  is_epoch "$FT14844_NOW_EPOCH" || cannot "FT14844_NOW_EPOCH is not a valid epoch"
  now_s="$FT14844_NOW_EPOCH"
else
  now_s="$(date -u +%s)"
  is_epoch "$now_s" || cannot "could not read current UTC epoch"
fi
if [[ -n "${FT14844_DEPLOY_END_EPOCH:-}" ]]; then
  is_epoch "$FT14844_DEPLOY_END_EPOCH" || cannot "FT14844_DEPLOY_END_EPOCH is not numeric"
  floor_s="$FT14844_DEPLOY_END_EPOCH"
else
  [[ -n "${GH_TOKEN:-}" ]] || cannot "GH_TOKEN is not set"
  [[ "$merge_sha" =~ ^[0-9a-fA-F]{40}$ ]] || cannot "no commit whose subject ends in (#14839)"
  # shellcheck source=../lib/deploy-window-start.sh
  source "$REPO_ROOT/scripts/lib/deploy-window-start.sh"
  dws_rc=0
  floor_s="$(
    unset SENTRY_ACTIONS_RO_TOKEN BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD
    deploy_window_start_epoch "$merge_sha"
  )" || dws_rc=$?
  if [[ "$dws_rc" -eq 2 ]]; then echo "NOT YET: the release is still deploying"; exit 2; fi
  if [[ "$dws_rc" -ne 0 ]] || ! is_epoch "$floor_s"; then cannot "deploy-window-start failed"; fi
fi
unset GH_TOKEN
age_s=$((now_s - floor_s))
if ((age_s <= 0)); then echo "NOT YET: the release is still deploying"; exit 2; fi

# ---- Better Stack: one row per source, for the time after the deploy, the 35 days before the merge and the last 8 of them ----
# 35 days, so that a monthly job has a run to compare with. One query per period: with a second comparison on `dt` in the
# SELECT, the store leaves out archived rows without an error (measured 2026-12-28: 242 markers read as 1).
# Rows are chosen by JSONExtract on fields of the message object, so a log line that only quotes a marker does not count. The
# LIKE conditions just narrow the scan. A chat turn counts when the model answered: a founder without credit sends markers too. The runner's runaway lines come back as one more source, `runaway`.
markers() { # $1: the period, as a condition on dt
  env -u SENTRY_ACTIONS_RO_TOKEN -u GH_TOKEN bash "$QUERY_SH" "SELECT s,
    countIf(m = '${WATCHED_MODEL}' AND answered) AS turns, uniqExactIf(id, m = '${WATCHED_MODEL}') AS ids,
    count() AS runs, countIf(bad) AS failed,
    countIf(m LIKE 'claude-sonnet-5-%' OR m LIKE 'claude-opus-5-%') AS moved
  FROM (SELECT if(JSONExtractString(raw, 'message', 'context') = 'soleur-go-runner', 'runaway',
                  JSONExtractString(raw, 'message', 'source')) AS s,
               JSONExtractString(raw, 'message', 'id') AS id,
               JSONExtractString(raw, 'message', 'model') AS m,
               JSONExtractInt(raw, 'message', 'output_tokens') > 0 AS answered,
               (JSONExtractBool(raw, 'message', 'is_error')
                 OR JSONExtractString(raw, 'message', 'capture_status') != 'ok') AS bad
        FROM (SELECT dt, raw FROM remote(\$BS_TABLE)
              UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1)
        WHERE $1
          AND ((raw LIKE '%\"SOLEUR_CLAUDE_COST\":true%'
                AND JSONExtractString(raw, 'message', 'component') = 'claude-cost')
            OR (raw LIKE '%runner_runaway fired%'
                AND JSONExtractString(raw, 'message', 'context') = 'soleur-go-runner'
                AND startsWith(JSONExtractString(raw, 'message', 'msg'), 'runner_runaway fired'))))
  GROUP BY s FORMAT JSONEachRow" 2>/dev/null
}
after="$(markers "dt > toDateTime(${floor_s})")" || cannot "the Better Stack query failed"
before="$(markers "dt > toDateTime($((merge_s - 35 * DAY))) AND dt < toDateTime(${merge_s})")" || cannot "the Better Stack query failed"
recent="$(markers "dt > toDateTime($((merge_s - CRON_AGE))) AND dt < toDateTime(${merge_s})")" || cannot "the Better Stack query failed"

# ClickHouse sends 64-bit counts as strings. A job with no earlier run has nothing to compare with, so any failure counts.
facts="$(jq -e -n --slurpfile after <(printf '%s' "$after") --slurpfile before <(printf '%s' "$before") --slurpfile recent <(printf '%s' "$recent") '
  def by_source: map({(.s): (del(.s) | map_values(tonumber))}) | add // {};
  def total(f): map(f) | add // 0;
  ($after | by_source) as $a | ($before | by_source) as $b | ($recent | by_source) as $r
  | {runs: 0, failed: 0, moved: 0} as $none
  | [($a + $b | keys[] | select(startswith("cron:"))) as $s
     | {job: $s[5:], now: ($a[$s] // $none), was: ($b[$s] // $none), recent: ($r[$s] // $none)}
     | select(.now.moved + .was.moved > 0)] as $jobs
  | { all: ([$a | del(.runaway)[]] | total(.runs)),
      runaway: ($a.runaway.runs // 0),
      stopped: ($jobs | map(select(.now.runs == 0 and .recent.runs > 0) | .job) | join(", ")),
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
runaway="$(fact runaway)" stopped="$(fact stopped)"
for n in "$all" "$chat_n" "$leader_n" "$runaway"; do is_count "$n" || cannot "a count is not a number"; done

# ---- Sentry ----
utc() { date -u -d "@$1" '+%Y-%m-%dT%H:%M:%SZ'; }
START_ISO="$(utc "$floor_s")" END_ISO="$(utc "$now_s")"

# Prints the value of tag $1 for each event that matches $2, one per line. One page: 100 events are past every threshold.
# $1 can ask for a second tag, as in `outcome&field=api_status`: an event that has it prints as `errored:404`.
# NODE_ENV is the environment. The browser code holds this project's address, so anyone can send such an event: the FAIL line
# asks for a look at the events first.
sentry_values() {
  local tag="$1" query_enc resp status body
  query_enc="$(jq -rn --arg q "$2 project:web-platform environment:production" '$q | @uri')" || return 1
  resp="$(curl --disable --noproxy '*' --proto '=https' -g -sS --max-time 20 -w '\nHTTP_STATUS:%{http_code}' -H "Accept: application/json" --config - "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&start=${START_ISO}&end=${END_ISO}&per_page=100&field=${tag}&field=timestamp&sort=-timestamp" < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN"))" || return 1
  status="${resp##*HTTP_STATUS:}"
  body="${resp%$'\n'HTTP_STATUS:*}"
  [[ "$status" == 200 ]] || return 1
  # The output becomes an issue comment, so a tag value is cut down to plain characters.
  jq -r --arg t "${tag%%&*}" 'if (.data | type) != "array" then error("shape") else .data[]
    | [.[$t] // "unknown", .api_status] | map(select(. != null and . != "")) | join(":") | if . == "" then "unknown" else gsub("[^a-z0-9_:]"; "?") end end' <<<"$body" 2>/dev/null
}
count_of() { grep -cxE "$1" <<<"$2" || true; }
# The lines of $1 that match $2, or with -v those that do not: "1 fallback, 2 errored:5xx".
kinds() { grep -xE ${3:+"$3"} "$2" <<<"$1" | grep . | sort | uniq -c | awk '{ printf "%s%s %s", sep, $1, $2; sep = ", " }'; }

CHAT="feature:hosted-chat op:chat-turn-stop"
LEADER="feature:spawn-agent op:agent-on-spawn-requested"
# Caps have a query of their own: they are normal use, and must not push failures off the page. A cap that was reached before
# the turn ran has no model. The turn that picks a chapter of a large PDF has a query of its own too: on the legacy runner the
# answer to the same message runs after it and often stops as well, and that is one failure, not two.
chat_events="$(sentry_values 'outcome&field=api_status' "$CHAT model:${WATCHED_MODEL} !outcome:capped !has:routing")" \
  && routing_events="$(sentry_values 'outcome&field=api_status' "$CHAT model:${WATCHED_MODEL} !outcome:capped has:routing")" \
  && chat_caps="$(sentry_values outcome "$CHAT model:[${WATCHED_MODEL},unknown] outcome:capped")" \
  || cannot "the Sentry query for hosted chat failed"
# A run that timed out or crashed is reported from outside the run, where its model is not known.
leader_events="$(sentry_values reason "$LEADER model:${WATCHED_MODEL}")" \
  && leader_hung="$(sentry_values reason "$LEADER reason:leader_internal_error !has:model")" \
  || cannot "the Sentry query for leader runs failed"

chat_bad="$(count_of "$CHAT_FAILED" "$chat_events")"
leader_bad="$(count_of "$LEADER_FAILED" "$leader_events")"
capped="$(count_of '.+' "$chat_caps")" hung="$(count_of '.+' "$leader_hung")"

# ---- Verdict ----
revert="" look="" waiting=""

# Arguments: name, failures, turns or runs, floor, all events, the values that are failures, the values that need a look.
judge() {
  local name="$1" bad="$2" n="$3" floor="$4" events="$5" failed="$6" known="$7" some
  # With no turn counted, the failures are 100%.
  if ((bad >= 2 && bad * 100 >= 5 * n)); then
    revert+=" $name: $bad failures in $n."
  elif ((bad > 0)); then
    look+=" $name: $bad failure(s) in $n."
  fi
  some="$(kinds "$events" "$known")"
  if [[ -n "$some" ]]; then look+=" $name: $some."; fi
  some="$(kinds "$events" "$failed|$known" -v)"
  if [[ -n "$some" ]]; then look+=" $name: no rule for $some."; fi
  if ((n < floor && age_s >= MAX_AGE)); then
    look+=" $name: not exercised, $n of $floor after 30 days."
  elif ((n < floor || age_s < MIN_AGE)); then
    waiting+=" $name: $n of $floor."
  fi
}
judge "hosted chat" "$chat_bad" "$chat_n" "$CHAT_FLOOR" "$chat_events" "$CHAT_FAILED" "$CHAT_LOOK"
judge "leader runs" "$leader_bad" "$leader_n" "$LEADER_FLOOR" "$leader_events" "$LEADER_FAILED" "$LEADER_LOOK"
some="$(kinds "$routing_events" '.+')"
if [[ -n "$some" ]]; then look+=" hosted chat, choosing a chapter of a PDF: $some."; fi
if ((runaway > 0)); then look+=" hosted chat: $runaway turn(s) that the runner ended because they hung or ran too long."; fi
if ((hung > 0)); then look+=" leader runs: $hung that timed out or crashed, on any model."; fi
if [[ -n "$worse" ]]; then look+=" jobs that fail more often than before: $worse."; fi
if ((age_s < CRON_AGE)); then
  waiting+=" scheduled jobs: day $((age_s / DAY)) of 8."
elif [[ -n "$stopped" ]]; then
  look+=" jobs that ran in the 8 days before the merge and not since the deploy: $stopped."
fi

share="n/a"
if ((chat_n > 0)); then share="$((capped * 100 / chat_n))%"; fi
printf 'since=%s chat=%s/%s capped=%s (%s) leader=%s/%s jobs without a run since the deploy: %s\n' \
  "$START_ISO" "$chat_bad" "$chat_n" "$capped" "$share" "$leader_bad" "$leader_n" "${idle:-none}"

if [[ -n "$revert" ]]; then echo "FAIL: revert PR #14839.$revert First check the events against the server's own log lines."; exit 1; fi
if ((all == 0 && age_s >= DAY)); then cannot "no SOLEUR_CLAUDE_COST marker since the deploy, so turns could not be counted"; fi
if [[ -n "$look" ]]; then echo "ACTION REQUIRED: look into it.$look"; exit 5; fi
if [[ -n "$waiting" ]]; then echo "NOT YET:$waiting"; exit 2; fi
echo "PASS: hosted chat, leader runs and scheduled jobs held up on Claude 5.6. Not counted: conversations that ended with internal_error (see Sentry)."
