#!/usr/bin/env bash
# runner-observability-probe.sh - the factory-runner's local discoverability command (ADR-352,
# hr-observability-as-plan-quality-gate): reads the runner's Better Stack log table through
# scripts/betterstack-query.sh (the ClickHouse connection; the Telemetry API token reads source
# metadata only, never rows) and prints the event names it finds. Never SSH.
#
#   runner-observability-probe.sh                         runner_heartbeat, sweeper_run, and cloudflared's
#                                                         configuration-update line carrying "required":true
#                                                         (the only observable sign origin Access is enforced)
#   runner-observability-probe.sh --grep <s> [--grep <s>] [--since <t>]
#                                                         exit 0 only when a row matches (runner-apply.sh's
#                                                         boot-marker and heartbeat polls use this form)
#
# Invocation: doppler run -p soleur -c prd_terraform -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh
#
# The table identifier is a committed constant (F16), landed by the post-A1 PR that also adds the log
# alerts, once create-betterstack-source.sh has printed it. Until then the probe exits 3.
#
# Exit: 0 rows found | 2 no rows | 3 unknown table (constant unset or the table does not exist) |
#       10 missing credentials | 1 query error | 64 usage | 78 xtrace with a credential.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
export LC_ALL=C

# t<team>_<table>_logs of source soleur-factory-runner-stg; empty until the post-A1 PR (F16).
RUNNER_BS_TABLE=""

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
QUERY="${RUNNER_OBS_QUERY:-$SCRIPT_DIR/../../../../scripts/betterstack-query.sh}"
CLUSTER_RETRIES="${RUNNER_OBS_CLUSTER_RETRIES:-10}" # x 30 s for a fresh source's CLUSTER_DOESNT_EXIST
SLEEP="${RUNNER_OBS_SLEEP:-30}"

GREPS=()
SINCE=1h
DEFAULT=1
while [ "$#" -gt 0 ]; do
  case "$1" in
    --grep) [ "$#" -ge 2 ] && [ -n "$2" ] || { printf 'usage: runner-observability-probe.sh [--grep <s>]... [--since <t>]\n' >&2; exit 64; }; GREPS+=("$2"); DEFAULT=0; shift 2 ;;
    --since) [ "$#" -ge 2 ] && [ -n "$2" ] || exit 64; SINCE="$2"; shift 2 ;;
    *) printf 'usage: runner-observability-probe.sh [--grep <s>]... [--since <t>]\n' >&2; exit 64 ;;
  esac
done
[ "$DEFAULT" -eq 1 ] && GREPS=(event=runner_heartbeat event=sweeper_run '"required":true')

if [ -z "${BETTERSTACK_QUERY_HOST:-}" ] || [ -z "${BETTERSTACK_QUERY_USERNAME:-}" ] || [ -z "${BETTERSTACK_QUERY_PASSWORD:-}" ]; then
  printf 'runner-observability-probe: BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} not set: re-run under doppler run -p soleur -c prd_terraform\n' >&2
  exit 10
fi
if ! [[ "$RUNNER_BS_TABLE" =~ ^t[0-9]+_[a-z0-9_]+_logs$ ]]; then
  printf 'runner-observability-probe: the runner table constant is not landed yet (post-A1 PR, F16)\n' >&2
  exit 3
fi

args=(--table "$RUNNER_BS_TABLE" --since "$SINCE" --limit 200)
for g in "${GREPS[@]}"; do args+=(--grep "$g"); done

attempt=0
while :; do
  out="$(/bin/bash "$QUERY" "${args[@]}" 2>"${TMPDIR:-/tmp}/runner-obs.$$.err")"
  rc=$?
  err="$(cat "${TMPDIR:-/tmp}/runner-obs.$$.err" 2>/dev/null)"
  rm -f "${TMPDIR:-/tmp}/runner-obs.$$.err"
  if [ "$rc" -ne 0 ] && grep -q 'CLUSTER_DOESNT_EXIST' <<<"$err" && [ "$attempt" -lt "$CLUSTER_RETRIES" ]; then
    attempt=$((attempt + 1))
    printf 'runner-observability-probe: fresh source, CLUSTER_DOESNT_EXIST (retry %d/%d)\n' "$attempt" "$CLUSTER_RETRIES" >&2
    sleep "$SLEEP"
    continue
  fi
  break
done
if [ "$rc" -ne 0 ]; then
  if grep -q 'UNKNOWN_TABLE' <<<"$err"; then printf 'runner-observability-probe: table %s does not exist\n' "$RUNNER_BS_TABLE" >&2; exit 3; fi
  [ "$rc" -eq 3 ] && exit 10
  printf 'runner-observability-probe: query failed (rc %d)\n' "$rc" >&2
  exit 1
fi
if [ -z "$(printf '%s' "$out" | tr -d '[:space:]')" ]; then
  printf 'runner-observability-probe: no rows since %s for: %s\n' "$SINCE" "${GREPS[*]}" >&2
  exit 2
fi
# Event names only (never the raw rows, which can carry hostnames and ids).
printf '%s\n' "$out" | grep -oE 'event=[a-z_]+' | LC_ALL=C sort | uniq -c
if grep -qF '"required":true' <<<"${out//\\/}"; then printf 'cloudflared origin Access: "required":true seen\n'; fi
exit 0
