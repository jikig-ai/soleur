#!/usr/bin/env bash
# Is every web host's workspace-tree erasure reconciler ticking? (#13364 discoverability test)
#   doppler run -p soleur -c prd_terraform -- bash apps/web-platform/scripts/workspace-tree-erasure-status.sh [--since 15m] [--build <sha>]
# Reads the reconciler's plain stdout tick line (`workspace_tree_erasure_reconciler host=<web-N> build=<sha> ...`,
# every 5 min per host) from Better Stack through scripts/betterstack-query.sh. The LATEST line (by dt) of each
# expected host decides, and prints one verdict:
#   RECONCILER_OK open=<sum> failed=<sum> oldest_open_age_s=<max>
#                                         every host's latest line is root=ok paused=0 with no reasons=     exit 0
#   RECONCILER_STALE missing=<hosts>      at least one expected host has no line (or none on --build)       exit 1
#   RECONCILER_ROOT_UNVERIFIED hosts=<hosts> reasons=<reasons>   a latest line has root!=ok                 exit 4
#   RECONCILER_PAUSED hosts=<hosts>       a latest line has paused=1 (the emergency-stop flag is ON)        exit 3
#   RECONCILER_DEGRADED hosts=<hosts> reasons=<reasons>          a latest line carries reasons=            exit 5
# Precedence when several apply: STALE > ROOT_UNVERIFIED > PAUSED > DEGRADED.
# Expected hosts: $WORKSPACE_TREE_ERASURE_HOSTS (space-separated, default "web-1 web-2").
# Exit 2 = usage, 6 = the query failed (not a verdict). Counts, host keys and reason words only.
set -uo pipefail

QUERY="${BETTERSTACK_QUERY_SH:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../scripts/betterstack-query.sh}"
SINCE="15m"
BUILD=""
HOSTS="${WORKSPACE_TREE_ERASURE_HOSTS:-web-1 web-2}"

while [ $# -gt 0 ]; do
  case "$1" in
    --since) SINCE="${2:-}"; shift 2 ;;
    --build) BUILD="${2:-}"; shift 2 ;;
    *) printf 'usage: %s [--since 15m] [--build <sha>]\n' "$0" >&2; exit 2 ;;
  esac
done
[[ "$SINCE" =~ ^[0-9]+[mhd]$ ]] || { printf 'bad --since: %s\n' "$SINCE" >&2; exit 2; }
[ -z "$BUILD" ] || [[ "$BUILD" =~ ^[0-9a-f]{7,40}$|^dev$ ]] || { printf 'bad --build\n' >&2; exit 2; }

out="$(bash "$QUERY" --since "$SINCE" --grep 'workspace_tree_erasure_reconciler host=' --limit 400)" \
  || { printf 'betterstack query failed\n' >&2; exit 6; }
# One "<dt>\t<message>" row per tick line, sorted by dt (stable), so the last match per host is its latest.
rows="$(printf '%s\n' "$out" | jq -r 'select(.raw != null) | [(.dt // "" | tostring), (.raw | fromjson | (.message // .msg // "") | if type == "string" then . else tostring end)] | @tsv')" \
  || { printf 'could not decode the query output\n' >&2; exit 6; }
rows="$(printf '%s\n' "$rows" | LC_ALL=C sort -s -t "$(printf '\t')" -k1,1)"

field() { # field <name> <line> -> the value of " <name>=<value>" (empty when absent)
  printf '%s\n' "$2" | sed -n "s/.* $1=\([^ ]*\).*/\1/p" | head -n1
}
csv_add() { # csv_add <csv> <items-csv> -> union, sorted, comma-joined
  printf '%s,%s\n' "$1" "$2" | tr ',' '\n' | sed '/^$/d' | LC_ALL=C sort -u | paste -sd, -
}

missing=""
root_hosts=""; root_reasons=""
paused_hosts=""
degraded_hosts=""; degraded_reasons=""
sum_open=0; sum_failed=0; max_age=0
for h in $HOSTS; do
  pat="$(printf '\t')workspace_tree_erasure_reconciler host=${h} build=${BUILD:-[^ ]+} "
  latest="$(printf '%s\n' "$rows" | grep -E -- "$pat" | tail -n1 | cut -f2-)"
  if [ -z "$latest" ]; then
    missing="${missing:+$missing,}$h"
    continue
  fi
  root="$(field root "$latest")"
  paused="$(field paused "$latest")"
  reasons="$(field reasons "$latest")"
  open="$(field open "$latest")"; failed="$(field failed "$latest")"; age="$(field oldest_open_age_s "$latest")"
  [[ "$open" =~ ^[0-9]+$ ]] && sum_open=$((sum_open + open))
  [[ "$failed" =~ ^[0-9]+$ ]] && sum_failed=$((sum_failed + failed))
  [[ "$age" =~ ^[0-9]+$ ]] && [ "$age" -gt "$max_age" ] && max_age="$age"
  if [ "$root" != "ok" ]; then
    root_hosts="${root_hosts:+$root_hosts,}$h"
    root_reasons="$(csv_add "$root_reasons" "${reasons:-unknown}")"
  elif [ "$paused" != "0" ]; then
    paused_hosts="${paused_hosts:+$paused_hosts,}$h"
  elif [ -n "$reasons" ]; then
    degraded_hosts="${degraded_hosts:+$degraded_hosts,}$h"
    degraded_reasons="$(csv_add "$degraded_reasons" "$reasons")"
  fi
done

if [ -n "$missing" ]; then
  echo "RECONCILER_STALE missing=$missing"
  exit 1
fi
if [ -n "$root_hosts" ]; then
  echo "RECONCILER_ROOT_UNVERIFIED hosts=$root_hosts reasons=$root_reasons"
  exit 4
fi
if [ -n "$paused_hosts" ]; then
  echo "RECONCILER_PAUSED hosts=$paused_hosts"
  exit 3
fi
if [ -n "$degraded_hosts" ]; then
  echo "RECONCILER_DEGRADED hosts=$degraded_hosts reasons=$degraded_reasons"
  exit 5
fi
echo "RECONCILER_OK open=$sum_open failed=$sum_failed oldest_open_age_s=$max_age"
exit 0
