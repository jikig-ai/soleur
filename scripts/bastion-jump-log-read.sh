#!/usr/bin/env bash
# bastion-jump-log-read.sh (#12867 J-log, #13598): read the bastion's jump login log for a window and say which of
# three outcomes holds. Read-only: one SELECT over the bastion's own Better Stack source (2868384).
#
#   doppler run -p soleur -c prd_terraform -- bash scripts/bastion-jump-log-read.sh --since '2026-12-16 02:00:00' [--until '...']
#
# Times are UTC, 'YYYY-MM-DD HH:MM:SS' or 'YYYY-MM-DDTHH:MM:SSZ'; --until defaults to now.
#
# Every line is placed by its own ts= (the event's time on the bastion), never by when Better Stack received it: the
# emitter delivers in order but can deliver late (a failed post keeps its cursor and retries every minute).
#
# OUTCOMES (the last line, SOLEUR_JUMP_LOG_VERDICT outcome=<...> reason=<...> ...):
#   jump-use      accept/failed/open/denied lines have ts in the window; each is printed. exit 0.
#   no-jump-use   none, AND the log is proven to cover the window: a line at or before --since; a line other than
#                 start or gap with ts at or after --until (the tail proof: everything the bastion journalled before
#                 it has been posted); consecutive lines at most MAX_HOLE_S (2 h, twice the emitter's hourly alive)
#                 apart; no refused line in the window; no gap whose [since, ts] overlaps it (since=unknown: ts - 2 h);
#                 and no `start cursor=fresh` (a new host or lost state) between --since and the tail proof. exit 0.
#   not-flowing   no jump line and one of those fails (reason=tail-unproven|fresh-start|gap|refused|hole): absence
#                 proves nothing. exit 2.
# --until defaults to the newest tail-proof line, so the verdict covers what the log proves; the verdict's until=
# says how far that is. A read that fails, a row outside the grammar (a forgery or writer drift), or a read that hit
# the row cap exits 3 with no verdict.
# Only rows whose message starts with the SOLEUR_BASTION_JUMP prefix are read; the kernel marker's rows are not.
#
# TEST SEAM (BJR_TEST=1 only): BJR_QUERY (a stub for scripts/betterstack-query.sh).
set -uo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QUERY="$HERE/betterstack-query.sh"
if [[ "${BJR_TEST:-}" == 1 ]]; then
  QUERY="${BJR_QUERY:-$QUERY}"
fi
MAX_HOLE_S=7200
# shellcheck source=lib/betterstack-sources.sh disable=SC1091
. "$HERE/lib/betterstack-sources.sh" || { echo "bastion-jump-log-read: cannot load lib/betterstack-sources.sh" >&2; exit 3; }

usage() { echo "usage: bastion-jump-log-read.sh --since <UTC time> [--until <UTC time>]" >&2; exit 64; }
since=""; until=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --since) [[ $# -ge 2 ]] || usage; since="$2"; shift 2 ;;
    --until) [[ $# -ge 2 ]] || usage; until="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$since" ]] || usage
to_epoch() { # <UTC time>: epoch seconds, or nothing
  local t="${1/T/ }"; t="${t%Z}"
  [[ "$t" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}:[0-9]{2}$ ]] || return 1
  date -u -d "$t" +%s 2>/dev/null
}
S="$(to_epoch "$since")" || usage
U=""
if [[ -n "$until" ]]; then
  U="$(to_epoch "$until")" || usage
  [[ "$S" -lt "$U" ]] || { echo "bastion-jump-log-read: --since must be before --until" >&2; exit 64; }
fi

# Rows arrive after their ts, so the fetch is bounded below by ts's floor less a margin and has no upper bound.
LIMIT=20000
lo="$(date -u -d "@$((S - MAX_HOLE_S - 600))" '+%Y-%m-%d %H:%M:%S')"
pred="startsWith(JSONExtractString(raw,'message'),'SOLEUR_BASTION_JUMP v=1 role=bastion ') AND dt >= toDateTime('$lo')"
SQL="SELECT dt, raw FROM (SELECT dt, raw FROM remote(\$BS_TABLE) WHERE $pred UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1 AND $pred) ORDER BY dt LIMIT $LIMIT FORMAT JSONEachRow"
rows="$(bash "$QUERY" --table "$BS_BASTION_TABLE" --table-s3 "$BS_BASTION_TABLE_S3" "$SQL" 2>/dev/null)" || {
  echo "bastion-jump-log-read: the query failed; no verdict" >&2; exit 3; }
n_fetched="$(grep -c . <<< "$rows")"
if [[ "$n_fetched" -ge "$LIMIT" ]]; then
  echo "bastion-jump-log-read: the read hit its $LIMIT-row cap; narrow the window; no verdict" >&2; exit 3
fi

out="$(jq -n -r --argjson s "$S" --arg u "$U" --argjson hole "$MAX_HOLE_S" '
  "^SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=(?<ts>[0-9]{1,20}) event=(?<e>start|accept|failed|open|denied|refused|gap|alive)( [a-z_]+=[A-Za-z0-9.:+/=_-]+)*$" as $g
  | [inputs | (.raw | fromjson? // {}) | .message // ""] as $all
  | ($all | map(select(test($g) | not))) as $bad
  | if ($bad | length) > 0 then "BAD \($bad | length)" else
    ($all | map(capture($g) as $c | {m: ., e: $c.e, t: ($c.ts | tonumber / 1000000 | floor)}) | sort_by(.t)) as $r
    | ($r | map(select(.e | IN("start", "gap") | not) | .t)) as $proofs
    | (if $u == "" then ($proofs | max | if . != null and . >= $s then . else null end) else ($u | tonumber) end) as $u
    | ($r | map(select(.t >= $s and ($u == null or .t <= $u)))) as $in
    | ($in | map(select(.e | IN("accept", "failed", "open", "denied")))) as $use
    | ($in | map(select(.e == "refused"))) as $ref
    | ($r | map(select(.e == "gap")
        | . + {sv: ((.m | capture(" since=(?<v>[0-9]{1,20})$").v | tonumber / 1000000 | floor) // (.t - $hole))}
        | select(.t >= $s and ($u == null or .sv <= $u)))) as $gap
    | (if $u == null then null else ($proofs | map(select(. >= $u)) | min) end) as $tail
    | ($r | map(select((.m | endswith(" event=start cursor=fresh")) and .t >= $s and ($tail == null or .t <= $tail)))) as $fresh
    | ($r | map(.t)) as $ts
    | (if $tail == null then 0 else
        ([($ts | map(select(. <= $s)) | max // -1e12)] + ($ts | map(select(. > $s and . < $tail))) + [$tail]) as $pts
        | [range(1; $pts | length)] | map(select($pts[.] - $pts[. - 1] > $hole)) | length end) as $holes
    | (if $tail == null then "tail-unproven" elif ($fresh | length) > 0 then "fresh-start" elif ($gap | length) > 0 then "gap"
       elif ($ref | length) > 0 then "refused" elif $holes > 0 then "hole" else "none" end) as $why
    | ($use[] | "EVENT \(.t | todate) \(.m)"),
      (($gap + $ref + $fresh)[] | "WARN \(.t | todate) \(.m)"),
      "SUM \($use | length) \($holes) \($gap | length) \($ref | length) \($r | length) \($why) \($u // "none")"
    end' <<< "$rows" 2>/dev/null)" || { echo "bastion-jump-log-read: the rows did not decode; no verdict" >&2; exit 3; }

if [[ "$out" == BAD* ]]; then
  echo "bastion-jump-log-read: ${out#BAD } row(s) outside the SOLEUR_BASTION_JUMP grammar (forgery or writer drift); no verdict" >&2
  exit 3
fi
grep -E '^(EVENT|WARN) ' <<< "$out" | cut -d' ' -f2-
read -r _ n_use holes gaps refused n_rows why U < <(grep '^SUM ' <<< "$out")
[[ "${n_use:-}" =~ ^[0-9]+$ && "${why:-}" =~ ^[a-z-]+$ ]] || { echo "bastion-jump-log-read: no summary; no verdict" >&2; exit 3; }
if [[ "$n_use" -gt 0 ]]; then outcome=jump-use; rc=0
elif [[ "$why" == none ]]; then outcome=no-jump-use; rc=0
else outcome=not-flowing; rc=2; fi
printf 'SOLEUR_JUMP_LOG_VERDICT outcome=%s reason=%s events=%s holes=%s gaps=%s refused=%s rows=%s since=%s until=%s\n' \
  "$outcome" "$why" "$n_use" "$holes" "$gaps" "$refused" "$n_rows" "$S" "$U"
exit "$rc"
