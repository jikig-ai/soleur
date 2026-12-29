#!/usr/bin/env bash
# Is every web host's workspace-tree erasure reconciler ticking? (#13364 discoverability test)
#   doppler run -p soleur -c prd_terraform -- bash apps/web-platform/scripts/workspace-tree-erasure-status.sh [--since 15m] [--build <sha>]
# Reads the reconciler's plain stdout tick line (`workspace_tree_erasure_reconciler host=<web-N> build=<sha> ...`,
# every 5 min per host) from Better Stack through scripts/betterstack-query.sh. The LATEST line (by dt) of each
# expected host decides, and prints one verdict:
#   RECONCILER_OK open=<sum> failed=<sum> oldest_open_age_s=<max>
#                                         every host's latest line is root=ok paused=0 with no reasons=     exit 0
#   RECONCILER_STALE missing=<hosts>      at least one expected host has no line (or none on --build)       exit 1
#   RECONCILER_ROOT_UNVERIFIED hosts=<hosts> reasons=<reasons>   a latest line has root=unverified          exit 4
#   RECONCILER_PAUSED hosts=<hosts> [reasons=<reasons>]          a latest line has paused=1 (the flag is ON,
#                                         or unreadable with no known value: reasons=flag_unavailable)      exit 3
#   RECONCILER_DEGRADED hosts=<hosts> reasons=<reasons>          a latest line carries reasons= (roster
#                                         faults, identity_unverified, service_unavailable, heartbeat_absent,
#                                         heartbeat_failed, retained_late_member, escalation_20d, escalation_28d
#                                         and stale_owner included), or
#                                         root=skipped unpaused                                             exit 5
# Per host: paused=1 -> PAUSED (a paused tick prints root=skipped: the proof did not run; it still reads the ages,
# so an escalation word can ride a PAUSED verdict); else root other than ok/skipped -> ROOT_UNVERIFIED; else any
# reasons= (or root=skipped: identity unverified, no service client) -> DEGRADED. The escalation and stale-owner
# words stay on every tick while the condition holds, so OK means no request is past 20 days nor stale-owner.
# Precedence when several apply: STALE > ROOT_UNVERIFIED > PAUSED > DEGRADED. The first line is the top verdict
# (and sets the exit code); every other non-OK class follows as one `also: <VERDICT> hosts=... reasons=...` line.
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

# Container selection (#8875 census): --grep is a substring match, so a row another emitter wrote that
# QUOTES a tick line (doppler event-log rows quote issue and PR text verbatim) would otherwise count as a
# reconciler tick. Only rows the web container wrote count. The axis is CONTAINER_NAME, not
# SYSLOG_IDENTIFIER: the container runs on docker's journald driver with no tag option, so its
# SYSLOG_IDENTIFIER is the short container ID, which changes on every deploy (live rows, 2026-12-04).
# CONTAINER_NAME is a field any local `logger --journald` sender can set, so the row must also carry the
# journald-stamped _SYSTEMD_UNIT=docker.service and PRIORITY 6 (docker maps stdout to 6, stderr to 3; the
# reconciler writes its tick to stdout only, so a line injected through stderr does not count). Vector's
# app_container_compaction can concat following lines onto a tick's message, so only the FIRST line is
# read: a merged line carrying ` root=ok paused=0` must not rewrite the tick's own fields.
out="$(bash "$QUERY" --since "$SINCE" --grep 'workspace_tree_erasure_reconciler host=' --limit 400)" \
  || { printf 'betterstack query failed\n' >&2; exit 6; }
# One "<dt>\t<message>" row per tick line, sorted by dt (stable), so the last match per host is its latest.
rows="$(printf '%s\n' "$out" | jq -r 'select(.raw != null) | (.raw | fromjson) as $r | select(($r | type) == "object" and $r.CONTAINER_NAME == "soleur-web-platform" and $r._SYSTEMD_UNIT == "docker.service" and (($r.PRIORITY // "") | tostring) == "6") | [(.dt // "" | tostring), ($r | (.message // .msg // "") | if type == "string" then . else tostring end | split("\n")[0])] | @tsv')" \
  || { printf 'could not decode the query output\n' >&2; exit 6; }
# One stderr count so a STALE verdict says whether rows matched the needle but none came from the web
# container (a renamed journald field reads as every host STALE, exit 1, not as a dead host).
printf 'rows matched=%s kept=%s\n' "$(printf '%s\n' "$out" | grep -c '"raw"')" "$(printf '%s\n' "$rows" | grep -c .)" >&2
rows="$(printf '%s\n' "$rows" | LC_ALL=C sort -s -t "$(printf '\t')" -k1,1)"

field() { # field <name> <line> -> the value of " <name>=<value>" (empty when absent)
  printf '%s\n' "$2" | sed -n "s/.* $1=\([^ ]*\).*/\1/p" | head -n1
}
csv_add() { # csv_add <csv> <items-csv> -> union, sorted, comma-joined
  printf '%s,%s\n' "$1" "$2" | tr ',' '\n' | sed '/^$/d' | LC_ALL=C sort -u | paste -sd, -
}

missing=""
root_hosts=""; root_reasons=""
paused_hosts=""; paused_reasons=""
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
  if [ "$paused" != "0" ]; then
    paused_hosts="${paused_hosts:+$paused_hosts,}$h"
    [ -z "$reasons" ] || paused_reasons="$(csv_add "$paused_reasons" "$reasons")"
  elif [ "$root" != "ok" ] && [ "$root" != "skipped" ]; then
    root_hosts="${root_hosts:+$root_hosts,}$h"
    root_reasons="$(csv_add "$root_reasons" "${reasons:-unknown}")"
  elif [ -n "$reasons" ] || [ "$root" != "ok" ]; then
    degraded_hosts="${degraded_hosts:+$degraded_hosts,}$h"
    degraded_reasons="$(csv_add "$degraded_reasons" "${reasons:-root_skipped}")"
  fi
done

# Every non-OK class, in precedence order; the first is the verdict, the rest are `also:` lines.
verdicts=()
[ -z "$missing" ] || verdicts+=("1|RECONCILER_STALE missing=$missing")
[ -z "$root_hosts" ] || verdicts+=("4|RECONCILER_ROOT_UNVERIFIED hosts=$root_hosts reasons=$root_reasons")
[ -z "$paused_hosts" ] || verdicts+=("3|RECONCILER_PAUSED hosts=$paused_hosts${paused_reasons:+ reasons=$paused_reasons}")
[ -z "$degraded_hosts" ] || verdicts+=("5|RECONCILER_DEGRADED hosts=$degraded_hosts reasons=$degraded_reasons")
if [ "${#verdicts[@]}" -eq 0 ]; then
  echo "RECONCILER_OK open=$sum_open failed=$sum_failed oldest_open_age_s=$max_age"
  exit 0
fi
echo "${verdicts[0]#*|}"
for v in "${verdicts[@]:1}"; do
  echo "also: ${v#*|}"
done
exit "${verdicts[0]%%|*}"
