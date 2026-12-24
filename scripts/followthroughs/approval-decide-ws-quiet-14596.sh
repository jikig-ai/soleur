#!/usr/bin/env bash
# Quiet-period probe for #14596: may the WebSocket decide path of the approval queue be removed?
#
# PROPERTY. It prints QUIET and exits 0 only when, over the last 7 days and as far as the log shows at the time of the run, no
# decision reached the WebSocket handler's case, no recorded decision came from an older release, the app log of both web
# hosts covers the window, and the HTTP path was really used by a browser session. A false QUIET is the costly error, so what
# these checks do not prove is NOT YET or CANNOT ESTABLISH, apart from the limits below. It covers decisions made through the
# web app.
# Limits:
#   - Both hosts ran the release at the start of the window (see EVIDENCE GATE). A later rollback could hide only arrivals that
#     were not recorded, or whose database answer was lost.
#   - A frame refused before the handler's case (no session, an outdated consent) is not logged and records nothing.
#   - Coverage is sampled: one line proves an hour. An outage of almost two hours on one host can pass, or of almost three with
#     the one spare hour, and shorter ones can repeat. An arrival in such a gap would not be seen.
#   - An arrival merged into a multi-line dump and cut off or redacted with it would not be seen.
#
# WHAT IT READS. The approval markers of apps/web-platform/server/approval/ops.ts, written by the web app only:
#   SOLEUR_APPROVAL_DECIDE_RECEIVED  one per decision that reaches the WebSocket handler's case, recorded or not
#   SOLEUR_APPROVAL_DECIDED          one per recorded answer; `path` is ws or http. A line without `path`, or an http
#                                    line without ui_surface, audience or sign_in, comes from an older release.
#                                    audience `other` includes a session that could not be read in time
#   SOLEUR_APPROVAL_SWEEP            every 5 minutes, flag on or off: proves that a marker of this kind reaches the log
# A second query asks whether the app container of each web host logged its `relay_probe` line (every minute) in 167 of the 168 hours:
# the sweep runs on one host at a time, so it says nothing about the other one.
#
# FIELD ISOLATION. A row counts only when the decoded record's CONTAINER_NAME field is the app container. The log source
# is shared with webhook logs, which quote issue and PR text (this tracker's too). An app row that names a decision marker
# but cannot be read is never skipped, and neither is a structured decision marker from another container: CANNOT ESTABLISH.
#
# EVIDENCE GATE. SOLEUR_FT_EARLIEST (the sweeper forwards the directive's earliest=) is the end of the release run's
# verify-peer-deploy job plus 7 days, so the window never starts before both hosts ran the release.
#
# Exit semantics (sweep-followthroughs.sh contract), never 1:
#   0 = QUIET              the property holds; the sweeper closes the tracker (never enrol this probe on #14596 itself)
#   2 = NOT YET            measured, and something in the window speaks against it
#   3 = CANNOT ESTABLISH   not measured: no credentials, a failed, truncated or unreadable read, a gap in the window
#   78 = refused to run under xtrace with a live credential bound (#7797)
#
# Output goes into a PUBLIC issue comment: yes or no per condition, never a number of decisions, an id, a row or the query
# tool's own output.
#
# CREDENTIAL POSTURE: BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}, read-only log queries. Nothing else.
# Test seam: APPROVAL_QUIET_14596_BQ (the sweeper's scrubbed environment does not forward it).
#
# `sign_in` leaves the log when PR-2 of #14596 merges, or by 2027-01-31 at the latest. If it goes while this probe still
# runs, remove every read of it here in the same PR: a line without it counts as an older release.
#
# RETIREMENT, when its tracker is closed and the WebSocket decide path is gone: this file, its .test.sh, its run_suite
# line in scripts/test-all.sh, its rows in scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv.

set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}${BETTERSTACK_QUERY_USERNAME:+x}${BETTERSTACK_QUERY_HOST:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
export LC_ALL=C

readonly WINDOW_DAYS=7
# Twelve missed sweeps.
readonly MAX_GAP_S=3600
# Of the 168 full hours: a deploy cannot empty an hour of one-minute lines; one spare hour covers a host replacement.
readonly MIN_HOURS=167
readonly ROW_LIMIT=20000
readonly APP_CONTAINER="soleur-web-platform"
# Rendered per host into Vector's host_name (apps/web-platform/infra/vector.toml, @@HOST_NAME@@).
readonly WEB_HOSTS="soleur-web-platform soleur-web-2"

cannot() { printf 'CANNOT ESTABLISH: %s\n' "$1"; exit 3; }
not_yet() { printf 'NOT YET: %s\n' "$1"; exit 2; }

for v in BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD; do
  [[ -n "${!v:-}" ]] || cannot "$v is not set in the probe environment."
done
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QUERY="${APPROVAL_QUIET_14596_BQ:-$SCRIPT_DIR/../betterstack-query.sh}"
[[ -f "$QUERY" ]] || cannot "the Better Stack query script is missing."
command -v jq >/dev/null 2>&1 || cannot "jq is not on PATH."

EARLIEST="${SOLEUR_FT_EARLIEST:-}"
[[ "$EARLIEST" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] \
  || cannot "SOLEUR_FT_EARLIEST is unset or not YYYY-MM-DDTHH:MM:SSZ, so the window could start before the release."
EARLIEST_EPOCH="$(date -u -d "$EARLIEST" +%s 2>/dev/null)" || EARLIEST_EPOCH=""
NOW="$(date -u +%s)"
[[ "$EARLIEST_EPOCH" =~ ^[0-9]+$ && "$NOW" =~ ^[0-9]+$ ]] || cannot "the clock or SOLEUR_FT_EARLIEST is not a date."
(( NOW >= EARLIEST_EPOCH )) || not_yet "the ${WINDOW_DAYS} days after the release are not over."

START=$(( NOW - WINDOW_DAYS * 86400 ))
SINCE="$(date -u -d "@$START" '+%Y-%m-%d %H:%M:%S')"
UNTIL="$(date -u -d "@$NOW" '+%Y-%m-%d %H:%M:%S')"

# --- read 1: the markers, hot table and archive ------------------------------------------------------------------
OUT="$(bash "$QUERY" --since "$SINCE" --grep SOLEUR_APPROVAL_DECIDE --grep SOLEUR_APPROVAL_SWEEP --limit "$ROW_LIMIT" 2>/dev/null)" \
  || cannot "the marker query failed (its output is withheld)."

# One line of counts, for this script only. `gap` is the longest time in the window without a sweep line, both ends included.
FACTS="$(printf '%s\n' "$OUT" | jq -R -n -r --arg c "$APP_CONTAINER" --argjson start "$START" --argjson now "$NOW" '
  def known($set): . as $v | $set | index($v) != null;
  [inputs | select(test("[^ \t\r]")) | (fromjson? // null)
    | if type == "object" and (.raw | type) == "string" then
        . as $row | ($row.raw | fromjson? // null) as $o
        | if ($o | type) != "object" then {k: "unreadable"}
          else
            ($o.message | if type == "string" then (fromjson? // .) else . end) as $m
            | (if ($m | type) == "object" then $m else {} end) as $p
            | if $o.CONTAINER_NAME != $c then
                {k: (if ($p.marker | tostring | startswith("SOLEUR_APPROVAL_DECIDE")) then "unreadable" else "foreign" end)}
              else (try ($row.dt[0:19] | strptime("%Y-%m-%d %H:%M:%S") | mktime) catch null) as $t
            | if $t == null then {k: "unreadable"}
              elif $p.marker == "SOLEUR_APPROVAL_SWEEP" then {k: "sweep", t: $t}
              elif $p.marker == "SOLEUR_APPROVAL_DECIDE_RECEIVED" then {k: "ws"}
              elif $p.marker == "SOLEUR_APPROVAL_DECIDED" then
                if $p.path == "ws" then {k: "ws"}
                elif $p.path != "http" or $p.ui_surface == null or $p.audience == null or $p.sign_in == null then {k: "old"}
                else {k: "http", p: $p} end
              elif ($row.raw | contains("SOLEUR_APPROVAL_DECIDE")) then {k: "unreadable"}
              else {k: "foreign"} end end
          end
      else {k: "unreadable"} end] as $r
  | ([$r[] | select(.k == "sweep") | .t] | sort) as $s
  | ([$start] + $s + [$now]) as $edges
  | [ ($r | length),
      ([$r[] | select(.k == "unreadable")] | length),
      ([$r[] | select(.k == "ws")] | length),
      ([$r[] | select(.k == "old")] | length),
      ([$r[] | select(.k == "http")] | length),
      ([$r[] | select(.k == "http" and .p.audience != "web")] | length),
      ([$r[] | select(.k == "http" and (.p.sign_in | known(["oauth", "otp", "password"]) | not))] | length),
      ([$r[] | select(.k == "http" and .p.sign_in == "password")] | length),
      ([$r[] | select(.k == "http" and .p.ui_surface == "chat" and .p.audience == "web"
                      and (.p.outcome | known(["decided", "revoked"])))] | length),
      ([range(1; $edges | length) as $i | $edges[$i] - $edges[$i - 1]] | max) ]
  | map(tostring) | join(" ")' 2>/dev/null)"
[[ "$FACTS" =~ ^[0-9]+(\ [0-9]+){9}$ ]] || cannot "the marker rows could not be counted."
read -r ROWS UNREADABLE WS OLD HTTP NOT_WEB ODD_SIGN_IN PASSWORD CHAT GAP <<<"$FACTS"

some() { if (( $1 > 0 )); then printf yes; else printf no; fi; }
COUNTS="$(printf 'websocket=%s older_release=%s http=%s http_not_web=%s sign_in_unknown=%s sign_in_password=%s chat_recorded=%s' \
  "$(some "$WS")" "$(some "$OLD")" "$(some "$HTTP")" "$(some "$NOT_WEB")" "$(some "$ODD_SIGN_IN")" "$(some "$PASSWORD")" "$(some "$CHAT")")"

# --- what speaks against it -------------------------------------------------------------------------------------
(( WS == 0 )) || not_yet "decisions still arrive over the WebSocket. ${COUNTS}"
(( OLD == 0 )) || not_yet "a decision was logged by an older release. ${COUNTS}"
(( NOT_WEB == 0 )) || not_yet "an HTTP decision came without a browser session. ${COUNTS}"
(( ODD_SIGN_IN == 0 )) || not_yet "an HTTP decision has a sign-in class that needs an explanation. ${COUNTS}"

# --- what makes the zeros mean something -------------------------------------------------------------------------
(( ROWS < ROW_LIMIT )) || cannot "the marker query reached its ${ROW_LIMIT}-row limit, so the window is cut off."
(( UNREADABLE == 0 )) || cannot "a row could not be read; the stored shape may have changed."
(( GAP <= MAX_GAP_S )) || cannot "the regular sweep line is missing for more than an hour, so the log does not cover the window."

# --- read 2: does the app log of every web host cover the window? ------------------------------------------------
# The plain LIKE comes first: it spares the JSON functions most rows.
HOST_PRED="dt >= '${SINCE}' AND dt < '${UNTIL}' AND raw LIKE '%relay_probe proxy_state=%' AND JSONExtractString(raw, 'host_name') LIKE 'soleur-web-%' AND JSONExtractString(raw, 'CONTAINER_NAME') = '${APP_CONTAINER}' AND startsWith(JSONExtractString(raw, 'message', 'msg'), 'relay_probe proxy_state=')"
HOSTS_OUT="$(bash "$QUERY" "SELECT host, uniqExact(intDiv(toUnixTimestamp(dt) - ${START}, 3600)) AS hours FROM (SELECT dt, JSONExtractString(raw, 'host_name') AS host FROM remote(\$BS_TABLE) WHERE ${HOST_PRED} UNION ALL SELECT dt, JSONExtractString(raw, 'host_name') AS host FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1 AND ${HOST_PRED}) GROUP BY host FORMAT JSONEachRow" 2>/dev/null)" \
  || cannot "the host query failed (its output is withheld)."
# "<host> <hours>" per line; a line that is no such row becomes "? 0".
HOURS="$(printf '%s\n' "$HOSTS_OUT" | jq -R -n -r '
  inputs | select(test("[^ \t\r]")) | (fromjson? // null)
  | if type == "object" and (.host | type) == "string" and (.host | test("^[a-z0-9-]+$")) then "\(.host) \(.hours | tonumber? // 0)" else "? 0" end' 2>/dev/null)" \
  || cannot "the host answer could not be read."
while read -r host _; do
  [[ -z "$host" || " $WEB_HOSTS " == *" $host "* ]] || cannot "the host answer names a web host this probe does not know; add it to WEB_HOSTS."
done <<<"$HOURS"
for host in $WEB_HOSTS; do
  LIVE="$(awk -v h="$host" -v m="$MIN_HOURS" '$1 == h && $2 + 0 >= m { n++ } END { print n + 0 }' <<<"$HOURS")"
  [[ "$LIVE" == "1" ]] || cannot "the app log of web host ${host} covers fewer than ${MIN_HOURS} of the 168 hours of the window."
done

(( CHAT > 0 )) || not_yet "nobody recorded a decision from the chat over HTTP, so the zeros prove nothing. ${COUNTS}"

echo "QUIET: for ${WINDOW_DAYS} days, as far as the log shows now, no approval decision reached the WebSocket handler, and the HTTP path was used by a browser session. ${COUNTS}"
exit 0
