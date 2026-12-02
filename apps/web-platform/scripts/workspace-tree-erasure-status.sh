#!/usr/bin/env bash
# Is every web host's workspace-tree erasure reconciler ticking? (#13364 discoverability test)
#   doppler run -p soleur -c prd_terraform -- bash apps/web-platform/scripts/workspace-tree-erasure-status.sh [--since 15m] [--build <sha>]
# Reads the reconciler's plain stdout tick line (`workspace_tree_erasure_reconciler host=<web-N> build=<sha> ...`,
# every 5 min per host) from Better Stack through scripts/betterstack-query.sh, and prints:
#   RECONCILER_OK                      every expected host has a tick line in the window (and on --build, if given)
#   RECONCILER_STALE missing=<hosts>   at least one expected host has none
# Expected hosts: $WORKSPACE_TREE_ERASURE_HOSTS (space-separated, default "web-1 web-2").
# Exit 0 = OK, 1 = STALE, 2 = usage, 6 = the query failed (not a verdict). Counts and host keys only.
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
msgs="$(printf '%s\n' "$out" | jq -r 'select(.raw != null) | .raw | fromjson | (.message // .msg // "") | if type == "string" then . else tostring end')" \
  || { printf 'could not decode the query output\n' >&2; exit 6; }

missing=""
for h in $HOSTS; do
  pat="workspace_tree_erasure_reconciler host=${h} build=${BUILD:-[^ ]+} "
  printf '%s\n' "$msgs" | grep -Eq -- "$pat" || missing="${missing:+$missing,}$h"
done

if [ -z "$missing" ]; then
  echo "RECONCILER_OK"
  exit 0
fi
echo "RECONCILER_STALE missing=$missing"
exit 1
