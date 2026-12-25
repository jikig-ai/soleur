#!/usr/bin/env bash
# runner-observability-probe.sh - the factory-runner's local discoverability command (ADR-352,
# hr-observability-as-plan-quality-gate): reads the runner's Better Stack log table through
# scripts/betterstack-query.sh (the ClickHouse connection; the Telemetry API token reads source
# metadata only, never rows) and prints the event names it finds. Never SSH.
#
#   runner-observability-probe.sh                         the default selectors: runner_heartbeat from
#                                                         factory-runner-heartbeat, sweeper_run from the
#                                                         factory-runner container, and cloudflared's
#                                                         configuration-update line carrying "required":true
#                                                         (the only observable sign origin Access is enforced)
#   runner-observability-probe.sh --event <emitter>=<needle> [--event ...] [--since <t>]
#                                                         exit 0 only when EVERY selector matched a row
#                                                         (runner-apply.sh's boot-marker and heartbeat polls)
#
# EMITTER SELECTION (#8875, scripts/lint-betterstack-emitter-read.sh). The needle only narrows the query;
# a row counts only when its DECODED record's emitter field equals the selector's emitter. Vector ships the
# journald SYSLOG_IDENTIFIER as the lowercase key `syslog_identifier` (apps/factory-runner/host/vector.toml
# remap), so the jq select reads `.SYSLOG_IDENTIFIER // .syslog_identifier`: a doppler event-log row, or any
# other emitter quoting the needle, never counts as a runner emission.
#
# Invocation:
#   doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh
#
# The table identifier is a committed constant (F16), landed by the post-A1 PR that also adds the log
# alerts, once create-betterstack-source.sh has printed it. Until then the probe exits 3.
#
# Exit: 0 rows found | 2 no rows | 3 unknown table (constant unset or the table does not exist) |
#       10 missing credentials | 1 query error | 64 usage or a refused environment or input (such as a query host other than the pinned one) |
#       78 xtrace with a credential.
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
# No env override of the query script: the password goes only where this line says (the suite rewrites this line
# in a sandbox copy, as it rewrites CURL= in the other scripts).
QUERY="$SCRIPT_DIR/../../../../scripts/betterstack-query.sh"
# The ONE query host BETTERSTACK_QUERY_PASSWORD may be sent to (runbook betterstack-log-query.md "Query host"):
# betterstack-query.sh allows any *.betterstackdata.com, this probe pins the exact region endpoint (review SA-C1).
RUNNER_BS_QUERY_HOST='eu-central-1a-connect.betterstackdata.com'
# The query script resolves a bare `curl` from PATH and reads BASH_ENV at start-up, so it runs in a closed
# environment (review SR-03): only the three BETTERSTACK_QUERY_* values, LC_ALL and this absolute PATH are passed, no
# exported function survives. The host passed on is the caller's value only after the equality check below pinned it
# (the suite's census deletes that check in a mutant and sees the query aimed elsewhere).
QUERY_PATH=/usr/bin:/bin
CLUSTER_RETRIES="${RUNNER_OBS_CLUSTER_RETRIES:-10}" # x 30 s for a fresh source's CLUSTER_DOESNT_EXIST
SLEEP="${RUNNER_OBS_SLEEP:-30}"

usage() { printf 'usage: runner-observability-probe.sh [--event <emitter>=<needle>]... [--since <t>]\n' >&2; exit 64; }
SELECTORS=()
SINCE=1h
while [ "$#" -gt 0 ]; do
  case "$1" in
    --event)
      [ "$#" -ge 2 ] || usage
      [[ "$2" =~ ^[a-z][a-z0-9-]*=.+$ ]] || usage
      case "$2" in
        *[[:cntrl:]]*)
          printf 'runner-observability-probe: refused: an --event needle carrying a control character can never match (the raw column stores it JSON-escaped, review CQ-01b)\n' >&2
          exit 64 ;;
      esac
      SELECTORS+=("$2"); shift 2 ;;
    --since) { [ "$#" -ge 2 ] && [ -n "$2" ]; } || usage; SINCE="$2"; shift 2 ;;
    *) usage ;;
  esac
done
if [ "${#SELECTORS[@]}" -eq 0 ]; then
  SELECTORS=('factory-runner-heartbeat=event=runner_heartbeat' 'factory-runner="event":"sweeper_run"' 'cloudflared="required":true')
fi

if [ -z "${BETTERSTACK_QUERY_HOST:-}" ] || [ -z "${BETTERSTACK_QUERY_USERNAME:-}" ] || [ -z "${BETTERSTACK_QUERY_PASSWORD:-}" ]; then
  printf 'runner-observability-probe: BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} not set: re-run as doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh\n' >&2
  exit 10
fi
if [ "$BETTERSTACK_QUERY_HOST" != "$RUNNER_BS_QUERY_HOST" ]; then
  printf 'runner-observability-probe: refused: BETTERSTACK_QUERY_HOST is not the pinned query host %s; the password is never sent elsewhere\n' "$RUNNER_BS_QUERY_HOST" >&2
  exit 64
fi
if ! [[ "$RUNNER_BS_TABLE" =~ ^t[0-9]+_[a-z0-9_]+_logs$ ]]; then
  printf 'runner-observability-probe: the runner table constant is not landed yet (post-A1 PR, F16)\n' >&2
  exit 3
fi

args=(--table "$RUNNER_BS_TABLE" --since "$SINCE" --limit 500)
# The SQL prefilter (betterstack-query.sh: raw LIKE '%<grep>%') runs on the JSON-SERIALISED `raw` column, where a
# quote in the message is stored as \" (review CQ-01). A needle with no quote or backslash is stored verbatim and
# prefilters as itself; any other needle prefilters on its longest [A-Za-z0-9_] token, and the full needle is
# matched only by the jq stage below, on the decoded message.
prefilter() { # <needle>
  local n="$1" t best=""
  case "$n" in *[\"\\]*) : ;; *) printf '%s' "$n"; return ;; esac
  for t in $(printf '%s' "$n" | tr -c 'A-Za-z0-9_' ' '); do [ "${#t}" -gt "${#best}" ] && best="$t"; done
  printf '%s' "$best"
}
for s in "${SELECTORS[@]}"; do
  g="$(prefilter "${s#*=}")"
  [ -n "$g" ] || usage
  args+=(--grep "$g")
done
# Runs in its own subshell: every exported name but the allowlist is dropped, then the query script runs. The password
# stays in the environment (betterstack-query.sh reads it there), never on argv.
# What this closes, and only this (review SR2-01):
#   - The loops call compgen/read/unset/export through `builtin`, so an imported function of one of those names cannot
#     empty them.
#   - The child is started by absolute path (no function lookup) as `/bin/bash -p`. Whatever the loops did, that child
#     imports no function from the environment and ignores BASH_ENV, ENV, SHELLOPTS and BASHOPTS. PATH and LC_ALL are
#     prefix assignments on that same command.
# Not closed here: the probe's OWN start-up (its BASH_ENV, or an imported function named `builtin`) runs before this
# code and is the caller's trust boundary.
query_closed() {
  (
    while IFS= builtin read -r n; do builtin unset -f "$n"; done < <(builtin compgen -A function)
    while IFS= builtin read -r n; do
      # shellcheck disable=SC2163 # indirect on purpose: un-export the variable NAMED by $n (a readonly one)
      case "$n" in
        BETTERSTACK_QUERY_HOST | BETTERSTACK_QUERY_USERNAME | BETTERSTACK_QUERY_PASSWORD) ;;
        *) builtin unset -v "$n" 2>/dev/null || builtin export -n "$n" 2>/dev/null || builtin exit 64 ;;
      esac
    done < <(builtin compgen -e)
    PATH="$QUERY_PATH" LC_ALL=C /bin/bash -p "$QUERY" "$@"
  )
}
ERRF="$(mktemp -t runner-obs.XXXXXX)" || exit 1
trap 'rm -f "$ERRF"' EXIT

attempt=0
while :; do
  out="$(query_closed "${args[@]}" 2>"$ERRF")"
  rc=$?
  err="$(cat "$ERRF" 2>/dev/null)"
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
# Decode each JSONEachRow row's double-encoded `raw`, then select on the emitter field. The needle is matched
# with backslashes removed: cloudflared prints its configuration JSON escaped inside its message. Event names and
# counts only (never the raw rows, which can carry hostnames and ids).
missing=0
for s in "${SELECTORS[@]}"; do
  emitter="${s%%=*}" needle="${s#*=}"
  n="$(jq -rn --arg e "$emitter" --arg m "$needle" '
    [inputs | objects | (.raw | if type == "string" then (fromjson? // null) else . end) | objects
      | select((.SYSLOG_IDENTIFIER // .syslog_identifier) == $e)
      | select((.message | type) == "string" and (.message | gsub("\\\\"; "") | contains($m)))] | length' <<<"$out")"
  jrc=$?
  if [ "$jrc" -ne 0 ]; then printf 'runner-observability-probe: selector_failed jq_rc=%d\n' "$jrc" >&2; exit 1; fi
  printf '%s %s rows=%s\n' "$emitter" "$needle" "$n"
  [ "$n" -gt 0 ] || missing=1
done
if [ "$missing" -ne 0 ]; then
  printf 'runner-observability-probe: no emitter-selected rows since %s for at least one selector\n' "$SINCE" >&2
  exit 2
fi
exit 0
