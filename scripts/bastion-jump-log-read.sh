#!/usr/bin/env bash
# bastion-jump-log-read.sh (#12867 J-log, #13598): read the bastion's jump login log for a window and say which of
# three outcomes holds. Read-only: one SELECT over the bastion's own Better Stack source (2868384).
#
#   doppler run -p soleur -c prd_terraform -- bash scripts/bastion-jump-log-read.sh --since '2026-12-16 02:00:00' [--until '...']
#
# Times are UTC, 'YYYY-MM-DD HH:MM:SS' or 'YYYY-MM-DDTHH:MM:SSZ'.
#
# Every line is placed by its own ts= (the event's time on the bastion), never by when Better Stack received it: the
# emitter delivers in order but can deliver late (a failed post keeps its cursor and retries every minute).
#
# VERDICT (the last line, always: SOLEUR_JUMP_LOG_VERDICT outcome=<...> reason=<...> ...). reason=none means the log
# is proven to cover the window: a line at or before --since; a line other than start or gap with ts at or after
# --until (the tail proof: everything the bastion journalled before it has been posted); consecutive lines at most
# MAX_HOLE_S (2 h, twice the emitter's hourly alive) apart; no refused line in the window; no gap whose [since, ts]
# overlaps it (since=unknown: back to the line before it, at least 2 h); no `start` between --since and the tail
# proof (cursor=fresh: a new host or lost state; cursor=resumed: an in-place reboot, whose unsynced journal tail
# may be lost). Otherwise reason=tail-unproven|stale|start|gap|refused|hole. Exact copies of a line (a re-post after
# an interruption) count once. boot_id is the boot that posted the line, not always the one that journalled it.
#   exit 0  outcome=no-jump-use, reason=none: no accept/failed/open/denied line in a covered window.
#   exit 4  outcome=jump-use, reason=none: jump lines (each printed, tagged EVENT) in a covered window.
#   exit 2  reason is not none: outcome=jump-use (lines printed; others may be missing) or not-flowing. Not covered.
#   exit 3  outcome=no-verdict reason=query-failed|row-cap|grammar|decode. grammar: a row outside the
#           SOLEUR_BASTION_JUMP grammar, which the emitter never posts (a forgery or writer drift).
# --until defaults to the newest tail-proof line (until= in the verdict says how far that is); if that line is more
# than MAX_HOLE_S old, the log has stopped and the reason is stale.
# Only rows whose message starts with the SOLEUR_BASTION_JUMP prefix are read; the kernel marker's rows are not.
#
# TEST SEAM (BJR_TEST=1 only): BJR_QUERY (a stub for scripts/betterstack-query.sh), BJR_NOW (epoch seconds).
set -uo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QUERY="$HERE/betterstack-query.sh"
NOW="$(date -u +%s)"
if [[ "${BJR_TEST:-}" == 1 ]]; then
  QUERY="${BJR_QUERY:-$QUERY}"
  [[ "${BJR_NOW:-}" =~ ^[0-9]{1,12}$ ]] && NOW="$BJR_NOW"
fi
no_verdict() { # <reason> <message>
  echo "bastion-jump-log-read: $2; no verdict" >&2
  printf 'SOLEUR_JUMP_LOG_VERDICT outcome=no-verdict reason=%s\n' "$1"
  exit 3
}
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

# Rows arrive after their ts, so the fetch is bounded below by ts's floor less a margin. Above, it is unbounded
# without --until; with it, bounded a day past it (a tail proof that arrived later than that reads tail-unproven,
# never clean), so an old window does not fetch everything posted since.
LIMIT=20000
lo="$(date -u -d "@$((S - MAX_HOLE_S - 600))" '+%Y-%m-%d %H:%M:%S')"
pred="startsWith(JSONExtractString(raw,'message'),'SOLEUR_BASTION_JUMP v=1 role=bastion ') AND dt >= toDateTime('$lo')"
if [[ -n "$U" ]]; then pred+=" AND dt <= toDateTime('$(date -u -d "@$((U + 86400))" '+%Y-%m-%d %H:%M:%S')')"; fi
SQL="SELECT dt, raw FROM (SELECT dt, raw FROM remote(\$BS_TABLE) WHERE $pred UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1 AND $pred) ORDER BY dt LIMIT $LIMIT FORMAT JSONEachRow"
rows="$(bash "$QUERY" --table "$BS_BASTION_TABLE" --table-s3 "$BS_BASTION_TABLE_S3" "$SQL")" || no_verdict query-failed "the query failed"
n_fetched="$(grep -c . <<< "$rows")"
[[ "$n_fetched" -lt "$LIMIT" ]] || no_verdict row-cap "the read hit its $LIMIT-row cap; move --since later or set an earlier --until"


# The per-event grammar mirrors the emitter's GRAMMAR_* lines (the suite holds the event list equal).
IP='[0-9]{1,3}(\.[0-9]{1,3}){3}'
EV="start cursor=(fresh|resumed)|accept src=$IP key_fp=SHA256:[A-Za-z0-9+/]{43} pid=[0-9]{1,10}"
EV+="|failed reason=(publickey|invalid_user|not_allowed|preauth) src=(unparsed|$IP)|open dst=$IP:22|denied src=(unparsed|$IP)"
EV+="|refused unit=(ssh|kernel|unknown)|gap since=(unknown|[0-9]{1,20})|alive"
out="$(jq -n -r --argjson s "$S" --arg u_arg "$U" --argjson hole "$MAX_HOLE_S" --argjson now "$NOW" --arg ev "$EV" '
  "^SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=(?<ts>[0-9]{1,20}) event=(?<body>\($ev))$" as $g
  | [inputs | (.raw | fromjson? // {}) | .message // ""] as $all
  | ($all | map(select((test($g) | not) or test("\n")))) as $bad
  | if ($bad | length) > 0 then "BAD \($bad | length)" else
    ($all | map(capture($g) as $c | {m: ., e: ($c.body | split(" ")[0]), t: ($c.ts | tonumber / 1000000 | floor)}) | unique_by(.m) | sort_by(.t)) as $r
    | ($r | map(select(.e | IN("start", "gap") | not) | .t)) as $proofs
    | ($u_arg == "" and ($proofs | max) != null and $now - ($proofs | max) > $hole) as $stale
    | (if $u_arg == "" then ($proofs | max | if . != null and . > $s then . else null end) else ($u_arg | tonumber) end) as $u
    | ($r | map(select(.t >= $s and ($u == null or .t <= $u)))) as $in
    | ($in | map(select(.e | IN("accept", "failed", "open", "denied")))) as $use
    | ($in | map(select(.e == "refused"))) as $ref
    # A gap covers [since, ts]; since=unknown (or a since after ts, a clock step) reaches back to the earlier of the
    # line before it and ts - 2 h.
    | ($r | map(select(.e == "gap") | .t as $gt
        | . + {sv: ([(.m | capture(" since=(?<v>[0-9]{1,20})$").v | tonumber / 1000000 | floor) // null]
            | map(select(. != null and . <= $gt)) | first
            // ([$gt - $hole, ($r | map(.t | select(. < $gt)) | max)] | map(select(. != null)) | min))}
        | select(.t >= $s and ($u == null or .sv <= $u)))) as $gap
    | (if $u == null then null else ($proofs | map(select(. >= $u)) | min) end) as $tail
    | ($r | map(select(.e == "start" and .t >= $s and ($tail == null or .t <= $tail)))) as $fresh
    | ($r | map(.t)) as $ts
    | (if $tail == null then 0 else
        ([($ts | map(select(. <= $s)) | max // -1e12)] + ($ts | map(select(. > $s and . < $tail))) + [$tail]) as $pts
        | [range(1; $pts | length)] | map(select($pts[.] - $pts[. - 1] > $hole)) | length end) as $holes
    | (if $tail == null then "tail-unproven" elif $stale then "stale" elif ($fresh | length) > 0 then "start" elif ($gap | length) > 0 then "gap"
       elif ($ref | length) > 0 then "refused" elif $holes > 0 then "hole" else "none" end) as $why
    | ($use[] | "EVENT \(.t | todate) \(.m)"),
      (($gap + $ref + $fresh)[] | "WARN \(.t | todate) \(.m)"),
      "SUM \($use | length) \($holes) \($gap | length) \($ref | length) \($r | length) \($why) \($u // "none")"
    end' <<< "$rows")" || no_verdict decode "the rows did not decode"

[[ "$out" == BAD* ]] && no_verdict grammar "${out#BAD } row(s) outside the SOLEUR_BASTION_JUMP grammar (forgery or writer drift)"
grep -E '^(EVENT|WARN) ' <<< "$out"
read -r _ n_use holes gaps refused n_rows why u_out < <(grep '^SUM ' <<< "$out")
[[ "${n_use:-}" =~ ^[0-9]+$ && "${why:-}" =~ ^[a-z-]+$ ]] || no_verdict decode "no summary"
if [[ "$n_use" -gt 0 ]]; then outcome=jump-use; else outcome=no-jump-use; fi
if [[ "$why" != none ]]; then rc=2; [[ "$outcome" == jump-use ]] || outcome=not-flowing
elif [[ "$outcome" == jump-use ]]; then rc=4
else rc=0; fi
printf 'SOLEUR_JUMP_LOG_VERDICT outcome=%s reason=%s events=%s holes=%s gaps=%s refused=%s rows=%s since=%s until=%s\n' \
  "$outcome" "$why" "$n_use" "$holes" "$gaps" "$refused" "$n_rows" "$S" "$u_out"
exit "$rc"
