#!/usr/bin/env bash
# First-probe liveness gate for the dedicated inngest host, shared by the replace job
# (#12708) and the birth job (#13663): "terraform apply succeeded" is not "the new host is
# alive". Resolves the host's server id from terraform state, then polls
# scripts/inngest-host-state.sh pinned to THAT id until a SOLEUR_INNGEST_SERVER_PROBE row
# lands or 20 minutes pass.
#
# Usage:  bash tests/scripts/lib/inngest-first-probe-gate.sh <replace|birth>
# Env:    DOPPLER_TOKEN (required; read-scope token for prd_terraform), GITHUB_WORKSPACE
#         (repo root; falls back to this file's checkout), INFRA_DIR (default
#         apps/web-platform/infra, relative to the repo root), GITHUB_STEP_SUMMARY (optional).
#         Test seam, ignored under GITHUB_ACTIONS: INNGEST_PROBE_DEADLINE_S (the 1200s window).
# Mode:   the message wording, and the read window: replace reads 30m (the new host emits at boot),
#         birth reads 90m (the probe timer is hourly, and a no-op birth re-dispatch reads an
#         EXISTING host whose last row can be up to an hour old; 30m would red a healthy host
#         about one dispatch in six).
# Exit:   0 a probe row for the new iid landed | 1 the id did not resolve, or no row in 20min
#         | 64 usage.
#
# A birth that is a no-op re-dispatch resolves the EXISTING host's iid and passes on its
# rows from the last 90 minutes. The probe row is emitted unconditionally by inngest-bootstrap.sh (ADR-117), so
# a healthy host awaiting resume (#13534) still passes: the gate reads the row, not the server.

set -euo pipefail

MODE="${1:-}"
case "$MODE" in
  replace) WHAT="inngest-host-replace"; TAG="#12708"; NOUN="replacement host"; SINCE=30m ;;
  birth)   WHAT="inngest-host (birth)"; TAG="#13663"; NOUN="newly born host"; SINCE=90m ;;
  *) echo "::error::inngest-first-probe-gate.sh: usage: $0 <replace|birth>"; exit 64 ;;
esac

# DOPPLER_TOKEN is in scope: refuse tracing before any line expands it.
case "$-" in
  *x*) echo "::error::inngest-first-probe-gate.sh: refusing to run under shell tracing (a live credential is in scope)"; exit 1 ;;
esac

REPO="${GITHUB_WORKSPACE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
INFRA_DIR="${REPO}/${INFRA_DIR:-apps/web-platform/infra}"
STATE_SCRIPT="${REPO}/scripts/inngest-host-state.sh"

# --- resolve the new host's server id (state read inside INFRA_DIR; the poll runs from anywhere) ---
INNGEST_NEW_IID="$( ( cd "$INFRA_DIR" && doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- \
  terraform show -json ) \
  | jq -r '[.values.root_module.resources[]? | select(.address == "hcloud_server.inngest")] | .[0].values.id // empty')" || INNGEST_NEW_IID=""
case "$INNGEST_NEW_IID" in
  ''|*[!0-9]*)
    IID_SAN="$(printf '%s' "$INNGEST_NEW_IID" | tr -cd '0-9a-zA-Z._-' | cut -c1-40)"
    echo "::error::could not resolve the new inngest server id from terraform state (got '${IID_SAN}'). The apply reported success but the state read did not — treat the host as UNVERIFIED and read the BOOT_STAGE channel before anything else."
    exit 1 ;;
esac
echo "new host iid=$INNGEST_NEW_IID"

# --- the poll: set +e so the expected first rc=4 reads do not kill the step (ADR-170) ---
set +e
deadline=$(( SECONDS + 1200 ))
# Test seam, honoured ONLY outside Actions: a short window lets the suite drive the failing arms.
if [ -z "${GITHUB_ACTIONS-}" ] && [[ "${INNGEST_PROBE_DEADLINE_S-}" =~ ^[0-9]{1,4}$ ]]; then
  deadline=$(( SECONDS + INNGEST_PROBE_DEADLINE_S ))
fi
last_rc=9
verdict_reads=0
while [ "$SECONDS" -lt "$deadline" ]; do
  timeout 90 doppler run --preserve-env -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- \
    env -u INNGEST_STATE_QUERY -u INNGEST_STATE_SINCE -u INNGEST_PROBE_ROW_LIB -u INNGEST_PROBE_EMITTER -u INNGEST_PROBE_MARKER \
    "$STATE_SCRIPT" --since "$SINCE" --instance-id "$INNGEST_NEW_IID" --no-errors
  last_rc=$?
  if [ "$last_rc" -eq 0 ]; then
    echo "liveness gate PASSED: a SOLEUR_INNGEST_SERVER_PROBE row for iid=$INNGEST_NEW_IID has landed — the $NOUN is emitting."
    exit 0
  fi
  case "$last_rc" in
    4)
      verdict_reads=$(( verdict_reads + 1 ))
      echo "liveness gate: no probe row for iid=$INNGEST_NEW_IID yet (rc=4, host not shipping) — retrying in 60s." ;;
    6)
      echo "liveness gate: the read path failed (rc=6, instrument fault, not a host verdict) — retrying in 60s." ;;
    *)
      echo "liveness gate: unexpected read rc=$last_rc (not a host verdict) — retrying in 60s." ;;
  esac
  sleep 60
done
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "## $WHAT liveness gate FAILED ($TAG)"
    echo ""
    if [ "$verdict_reads" -eq 0 ]; then
      echo "No read completed a verdict in 20min (last rc=\`$last_rc\`) — the host's emission"
      echo "state is UNMEASURED (instrument fault), not confirmed dark."
    else
      echo "No \`SOLEUR_INNGEST_SERVER_PROBE\` row for iid=\`$INNGEST_NEW_IID\` within 20min of apply"
      echo "(last read rc=\`$last_rc\`; 4 = host not shipping, 6 = the read path itself failed)."
    fi
    echo ""
    echo "The apply succeeded. Read the BOOT_STAGE channel for the"
    echo "first failing stage — \`isolation-check-FAILED\` now names the offending secret in its"
    echo "detail (#12707). NOTE: a host whose metadata read failed emits probe rows with"
    echo "\`instance_id=unknown\`, which cannot satisfy the pin — check unfiltered"
    echo "\`inngest-host-state.sh\` output before re-dispatching:"
    echo ""
    echo '```'
    echo "doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since $SINCE --grep SOLEUR_INNGEST_BOOT_STAGE"
    echo '```'
  } >> "$GITHUB_STEP_SUMMARY"
fi
# The read command goes to the log too: a step summary has no REST read.
echo "BOOT_STAGE read: doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since $SINCE --grep SOLEUR_INNGEST_BOOT_STAGE (a row with instance_id=unknown cannot satisfy the pin: check the unfiltered inngest-host-state.sh output before re-dispatching)"
if [ "$verdict_reads" -eq 0 ]; then
  echo "::error::liveness gate: no verdict read completed within 20min of apply (last rc=$last_rc, instrument fault — the host's emission state is UNMEASURED, not confirmed dark). Run the BOOT_STAGE read printed above directly before re-dispatching."
else
  echo "::error::liveness gate: no SOLEUR_INNGEST_SERVER_PROBE row for iid=$INNGEST_NEW_IID within 20min of apply (last rc=$last_rc). The host is provisioned but not emitting — read SOLEUR_INNGEST_BOOT_STAGE rows for the failing stage before re-dispatching."
fi
exit 1
