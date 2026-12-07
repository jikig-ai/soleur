#!/usr/bin/env bash
# bastion-jump-log-read.sh (#12867 J-log, #13598): read the bastion's jump login log for a window and say which of
# three outcomes holds. Read-only: one SELECT over the bastion's own Better Stack source (2868384).
#
#   doppler run -p soleur -c prd_terraform -- bash scripts/bastion-jump-log-read.sh --since '2026-12-16 02:00:00' [--until '...']
#
# Times are UTC, 'YYYY-MM-DD HH:MM:SS' or 'YYYY-MM-DDTHH:MM:SSZ'; --until defaults to now.
#
# OUTCOMES (the last line, SOLEUR_JUMP_LOG_VERDICT outcome=<...> ...):
#   jump-use      accept/failed/open/denied lines fall in the window; each is printed. exit 0.
#   no-jump-use   none fall in the window AND the log was flowing across it: the emitter posts at least one line an
#                 hour (event=alive when idle), so consecutive lines, the window edges included, are at most
#                 MAX_HOLE_S (2 h) apart, and no gap or refused line falls in the window. exit 0.
#   not-flowing   no jump line, and a hole longer than MAX_HOLE_S or a gap/refused line: absence proves nothing. exit 2.
# A read that fails, or a row outside the grammar (a forgery or writer drift), exits 3 with no verdict of use.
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
if [[ -n "$until" ]]; then U="$(to_epoch "$until")" || usage; else U="$NOW"; fi
[[ "$S" -lt "$U" ]] || { echo "bastion-jump-log-read: --since must be before --until" >&2; exit 64; }

# The margins let the edge holes be measured from lines just outside the window.
lo="$(date -u -d "@$((S - MAX_HOLE_S))" '+%Y-%m-%d %H:%M:%S')"
hi="$(date -u -d "@$((U + MAX_HOLE_S))" '+%Y-%m-%d %H:%M:%S')"
pred="startsWith(JSONExtractString(raw,'message'),'SOLEUR_BASTION_JUMP v=1 role=bastion ') AND dt >= toDateTime('$lo') AND dt <= toDateTime('$hi')"
SQL="SELECT dt, raw FROM (SELECT dt, raw FROM remote(\$BS_TABLE) WHERE $pred UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1 AND $pred) ORDER BY dt LIMIT 20000 FORMAT JSONEachRow"
rows="$(bash "$QUERY" --table "$BS_BASTION_TABLE" --table-s3 "$BS_BASTION_TABLE_S3" "$SQL" 2>/dev/null)" || {
  echo "bastion-jump-log-read: the query failed; no verdict" >&2; exit 3; }

out="$(jq -n -r --argjson s "$S" --argjson u "$U" --argjson hole "$MAX_HOLE_S" '
  def ep: sub("\\.[0-9]+$"; "") | strptime("%Y-%m-%d %H:%M:%S") | mktime;
  "^SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=[0-9]{1,20} event=(?<e>start|accept|failed|open|denied|refused|gap|alive)( [a-z_]+=[A-Za-z0-9.:+/=_-]+)*$" as $g
  | [inputs | {t: (.dt | ep), m: ((.raw | fromjson? // {}) | .message // "")}] as $all
  | ($all | map(select(.m | test($g) | not))) as $bad
  | if ($bad | length) > 0 then "BAD \($bad | length)" else
    ($all | map(. + {e: (.m | capture($g).e)})) as $r
    | ($r | map(select(.t >= $s and .t <= $u))) as $in
    | ($in | map(select(.e | IN("accept","failed","open","denied")))) as $use
    | ($in | map(select(.e | IN("gap","refused")))) as $warn
    # Coverage: the last line at or before since (none: a hole), every line inside, then the first line at or
    # after until (none: until itself, so a log that stopped before "now" shows its tail as a hole).
    | ($r | map(.t)) as $ts
    | ([($ts | map(select(. <= $s)) | max // -1e12)] + ($ts | map(select(. > $s and . < $u))) + [($ts | map(select(. >= $u)) | min // $u)]) as $pts
    | ([range(1; $pts | length)] | map(select($pts[.] - $pts[. - 1] > $hole)) | length) as $holes
    | ($use[] | "EVENT \(.t | todate) \(.m)"),
      ($warn[] | "WARN \(.t | todate) \(.m)"),
      "SUM \($use | length) \($holes) \($warn | map(select(.e == "gap")) | length) \($warn | map(select(.e == "refused")) | length) \($r | length)"
    end' <<< "$rows" 2>/dev/null)" || { echo "bastion-jump-log-read: the rows did not decode; no verdict" >&2; exit 3; }

if [[ "$out" == BAD* ]]; then
  echo "bastion-jump-log-read: ${out#BAD } row(s) outside the SOLEUR_BASTION_JUMP grammar (forgery or writer drift); no verdict" >&2
  exit 3
fi
grep -E '^(EVENT|WARN) ' <<< "$out" | cut -d' ' -f2-
read -r _ n_use holes gaps refused n_rows < <(grep '^SUM ' <<< "$out")
[[ "${n_use:-}" =~ ^[0-9]+$ ]] || { echo "bastion-jump-log-read: no summary; no verdict" >&2; exit 3; }
if [[ "$n_use" -gt 0 ]]; then outcome=jump-use; rc=0
elif [[ "$holes" -eq 0 && "$gaps" -eq 0 && "$refused" -eq 0 ]]; then outcome=no-jump-use; rc=0
else outcome=not-flowing; rc=2; fi
printf 'SOLEUR_JUMP_LOG_VERDICT outcome=%s events=%s holes=%s gaps=%s refused=%s rows=%s since=%s until=%s\n' \
  "$outcome" "$n_use" "$holes" "$gaps" "$refused" "$n_rows" "$S" "$U"
exit "$rc"
