#!/usr/bin/env bash
# Follow-through verification for #10548 (deploy-time SDK Bash smoke, dark -> blocking soak; ADR-079 addendum 2026-10-19).
#
# #10453 dark-launched `run_sdk_bash_smoke` NON-BLOCKING: each deploy runs TWO real Bash calls through the real Agent SDK, the
# shipped shim and the production sandbox config inside the canary container and records a verdict in its own ledger
# (/mnt/data/ci-deploy-sdk-bash-smoke.json, surfaced on /hooks/deploy-status as `.sdk_bash_smoke`). Promotion to a BLOCKING gate has two
# steps (ADR-079 addendum 2026-12-23). Step 1 arms the gate that already ships disarmed, for a `shim_bypassed` reason only
# (SDK_BASH_GATE_ARMED in ci-deploy.sh). Step 2 lets every failed verdict block. Both are soak-gated by ADR-079: 5 consecutive green verdicts spanning >= 3 days of real deploys, with the coverage field present and
# equal to the shim-and-wrapper tuple (a `replay_only` pass never counts; the writer holds the counter on it).
#
# The soak signal is accumulated on the host (ci-deploy.sh run_sdk_bash_smoke through write_sandbox_canary_state: `consecutive_pass`
# increments on each `pass`, resets on `sdk_bash_smoke_failed`, HOLDS on `smoke_infra_error`; `first_pass_at` self-pins the window
# to the first green). So this script is a single stateless GET of /hooks/deploy-status (no issue ledger, no Sentry query), the
# workspace-isolation-verdict-2640.sh precedent. It reads the smoke's OWN ledger, never the shared deploy frame,
# and only that of the host that answers (web-1). The other hosts' ledgers are in the same body under `.peers["<ip>"].sdk_bash_smoke`;
# read them by hand before arming: a missing slot or an error there is not a pass.
#
# Every path prints ONE stdout line starting `sdk_bash_smoke` (the discoverability probe's expected output, and the sweeper's
# summary), with the verdict values reduced to a safe charset (they come from a remote JSON body).
#
# Exit semantics (per scripts/sweep-followthroughs.sh contract). NEVER exit 0: the sweeper CLOSES the tracker on exit 0, and #10548
# also tracks the promotion itself and the operator-authorized agent-sandbox-unix-deny flag enablement, neither of which this script
# can observe. A complete soak is therefore reported as ACTION REQUIRED (exit 5: the sweeper comments, leaves the issue open and,
# on a closed issue, comments without reopening), and a human closes the tracker when promotion and the flag decision are done.
#   5 = ACTION REQUIRED (soak complete: >= 5 consecutive green verdicts over >= 3 days, latest verdict `pass evidence=in_sandbox`, coverage
#                   sdk_wrapper_shim_prodtuple. Step 1: arm the gate for `shim_bypassed` (SDK_BASH_GATE_ARMED=1), after the same check on the other
#                   hosts. Step 2, later: let every failure block, with the memory evidence, then remove the alert. And decide the agent-sandbox-unix-deny flag enablement, a
#                   separate operator-authorized step. Status line: `status=PASS`; the exit code is what keeps the tracker open)
#   1 = FAIL       (an `sdk_bash_smoke_failed` verdict is recorded: investigate before promoting; do NOT flip. Also: >= 3 consecutive
#                   `smoke_infra_error` verdicts, `consecutive_infra_error` >= 3 -- the probe is blind and has not exercised Bash on the
#                   last 3 deploys; flags the tracker. The host records the same condition as `SDK_BASH_SMOKE_STALE` in journald and
#                   Sentry; nothing emails it)
#   2 = TRANSIENT  (endpoint unreachable / non-JSON / field absent / soak not complete / 1-2 `smoke_infra_error` / unknown / a pass whose
#                   coverage is not the shim-and-wrapper tuple / a non-numeric counter / a complete soak whose ledger `checked_at` is
#                   older than 3 days (`reason=ledger_stale`: the host has not recorded a verdict recently, so the soak is not
#                   evidence; retry next sweep)
#   (any other code is read by the sweeper as TRANSIENT; this script exits only 1, 2 or 5, plus 78 on the xtrace refusal at the top
#   (declined before any request), and never 0)
#
# Required env (declared in the #10548 followthrough directive): WEBHOOK_DEPLOY_SECRET, CF_ACCESS_CLIENT_ID, CF_ACCESS_CLIENT_SECRET.
#
# RETIREMENT: when #10548 closes (soak green, the smoke promoted and the flag decision made) delete this file, its .test.sh, the `sdk-bash-smoke-verdict-10548`
# line in scripts/test-all.sh, the shard-TSV rows and the bearer-sweep manifest row (and lower the `section_rows` count on the last line of each fragment that loses rows). ALSO remove the `follow-through` label when closing
# #10548: exit 5 comments ACTION REQUIRED at every sweep on an open follow-through tracker (and on a closed one that still carries the
# label), so a finished soak with the label left on is a daily comment forever.

# #7797: refuse to run under xtrace while a live credential is bound. `$-` is tested FIRST and the
# bindings ONLY with `${VAR:+x}` (expands to a literal `x`): a `-n "$VAR"` test would itself print
# the value under `-x` before the refusal fires. HMAC_KEY is the signing key's per-command name.
case "$-" in
  *x*)
    if [ -n "${WEBHOOK_DEPLOY_SECRET:+x}" ] || [ -n "${CF_ACCESS_CLIENT_ID:+x}" ] || [ -n "${CF_ACCESS_CLIENT_SECRET:+x}" ] || [ -n "${HMAC_KEY:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

set -uo pipefail

# One summary line on stdout for every path (the first token is the discoverability contract).
_say() { printf 'sdk_bash_smoke %s\n' "$1"; }
# Reduce a remote value to a safe one-line charset (no newline, no workflow-command prefix) and cap it.
_safe() { printf '%s' "${1:-}" | LC_ALL=C tr -dc 'A-Za-z0-9_.=: -' | cut -c1-80; }

if [[ -z "${WEBHOOK_DEPLOY_SECRET:-}" ]]; then _say "status=TRANSIENT reason=WEBHOOK_DEPLOY_SECRET_not_set"; echo "TRANSIENT: WEBHOOK_DEPLOY_SECRET not set" >&2; exit 2; fi
if [[ -z "${CF_ACCESS_CLIENT_ID:-}" ]]; then _say "status=TRANSIENT reason=CF_ACCESS_CLIENT_ID_not_set"; echo "TRANSIENT: CF_ACCESS_CLIENT_ID not set" >&2; exit 2; fi
if [[ -z "${CF_ACCESS_CLIENT_SECRET:-}" ]]; then _say "status=TRANSIENT reason=CF_ACCESS_CLIENT_SECRET_not_set"; echo "TRANSIENT: CF_ACCESS_CLIENT_SECRET not set" >&2; exit 2; fi

STATUS_URL="https://deploy.soleur.ai/hooks/deploy-status"
REQUIRED_GREENS=5
MIN_SPAN_SECS=$((3 * 24 * 3600)) # >= 3 days
FULL_COVERAGE="sdk_wrapper_shim_prodtuple"
MAX_LEDGER_AGE_SECS=$((3 * 24 * 3600)) # a complete soak is only reported from a ledger the host touched within 3 days

# (#9597, S2) The three credentials ride curl's stdin as `header = "..."` config lines, values checked first (the why and the
# process-substitution rule: the comment above `_bs_refuse` in scripts/betterstack-query.sh). The signature must be exactly 64
# lowercase hex (python3 missing or an empty key leaves SIGNATURE empty, and an unsigned request must never be sent). A refusal
# is TRANSIENT (exit 2, never 1: exit 1 is the FAIL verdict that flags a tracker), sends no request and prints one value-free
# marker.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
_refuse() { _say "status=TRANSIENT reason=credential_shape_refused"; echo "TRANSIENT: $1 is unusable; no request was sent" >&2; echo "SOLEUR_CREDENTIAL_REFUSED script=sdk-bash-smoke-verdict-10548 reason=token_shape" >&2; exit 2; }
_bearer_ok "$CF_ACCESS_CLIENT_ID" || _refuse "the Cloudflare Access client id"
_bearer_ok "$CF_ACCESS_CLIENT_SECRET" || _refuse "the Cloudflare Access client secret"

# /hooks/deploy-status is a GET whose HMAC is computed over an EMPTY body
# (mirrors the deploy-inngest-image.yml status poll), plus CF-Access headers.
SIGNATURE="$(printf '' | HMAC_KEY="$WEBHOOK_DEPLOY_SECRET" python3 -I -c 'import hashlib,hmac,os,sys;k=os.environb.get(b"HMAC_KEY");k or sys.exit(1);sys.stdout.write(hmac.new(k,sys.stdin.buffer.read(),hashlib.sha256).hexdigest())' 2>/dev/null)" || SIGNATURE=""
[[ "$SIGNATURE" =~ ^[0-9a-f]{64}$ ]] || _refuse "the request signature (python3 missing or the webhook key empty)"

RESP="$(curl --disable --noproxy '*' -sS --max-time 15 -w '\nHTTP_STATUS:%{http_code}' \
  -X GET \
  "$STATUS_URL" \
  --config - < <(printf 'header = "X-Signature-256: sha256=%s"\nheader = "CF-Access-Client-Id: %s"\nheader = "CF-Access-Client-Secret: %s"\n' "$SIGNATURE" "$CF_ACCESS_CLIENT_ID" "$CF_ACCESS_CLIENT_SECRET" 2>/dev/null) 2>/dev/null)"

HTTP_STATUS="$(printf '%s' "$RESP" | sed -n 's/^HTTP_STATUS://p' | tr -d '[:space:]')"
BODY="$(printf '%s' "$RESP" | sed '$d')"

if [[ "$HTTP_STATUS" != "200" ]]; then
  _say "status=TRANSIENT reason=http_$(_safe "$HTTP_STATUS")"
  echo "TRANSIENT: /hooks/deploy-status returned HTTP $(_safe "$HTTP_STATUS")" >&2
  exit 2
fi
if ! printf '%s' "$BODY" | jq -e '.sdk_bash_smoke' >/dev/null 2>&1; then
  _say "status=TRANSIENT reason=field_absent"
  echo "TRANSIENT: deploy-status body missing .sdk_bash_smoke (non-JSON, an old host script, or a deploy that never reached the smoke)" >&2
  exit 2
fi

VERDICT="$(_safe "$(printf '%s' "$BODY" | jq -r '.sdk_bash_smoke.verdict // "unknown"')")"
REASON="$(_safe "$(printf '%s' "$BODY" | jq -r '.sdk_bash_smoke.reason // ""')")"
COVERAGE="$(_safe "$(printf '%s' "$BODY" | jq -r '.sdk_bash_smoke.coverage // ""')")"
CONSEC="$(printf '%s' "$BODY" | jq -r '.sdk_bash_smoke.consecutive_pass // 0')"
FIRST="$(printf '%s' "$BODY" | jq -r '.sdk_bash_smoke.first_pass_at // 0')"
CHECKED="$(printf '%s' "$BODY" | jq -r '.sdk_bash_smoke.checked_at // 0')"
# Consecutive `smoke_infra_error` verdicts (the host bumps it on an infra error and resets it on any other verdict). It is the ONLY
# signal that the probe itself is dead (e.g. a .dockerignore regression drops sdk-bash-probe.mjs: `probe_absent` every deploy), which
# the soak counters cannot show: they HOLD on an infra error. See the stale-probe rule below.
CIE="$(printf '%s' "$BODY" | jq -r '.sdk_bash_smoke.consecutive_infra_error // 0')"
BLIND_THRESHOLD=3

for n in "$CONSEC" "$FIRST" "$CIE"; do
  [[ "$n" =~ ^[0-9]+$ ]] || { _say "status=TRANSIENT reason=non_numeric_soak_field verdict=$VERDICT"; echo "TRANSIENT: non-numeric soak field" >&2; exit 2; }
done
# Span endpoint is the host's last-observation time (`checked_at`); if absent, fall back to this client's now. Residual (the 2640
# precedent): a ledger frozen AFTER the criteria were met still reports PASS; the promotion PR is human-reviewed and re-reads the
# ledger's freshness.
if [[ "$CHECKED" =~ ^[0-9]+$ ]] && [[ "$CHECKED" -gt 0 ]]; then
  NOW="$CHECKED"
else
  NOW="$(date +%s)"
fi
SPAN=$((NOW - FIRST))
SUMMARY="verdict=$VERDICT coverage=${COVERAGE:-none} consecutive_pass=$CONSEC consecutive_infra_error=$CIE span_days=$((SPAN / 86400)) reason=${REASON:-none}"

case "$VERDICT" in
  sdk_bash_smoke_failed)
    _say "status=FAIL $SUMMARY"
    what="a real wrapped Bash call failed in the canary image. Investigate"
    [[ "$REASON" == shim_bypassed* ]] && what="at least one Bash call ran with its isolation OFF in a deployed image. Read the SDK_BASH_SMOKE row of that deploy: gate_armed=0 means this build went to production, gate_armed=1 would_block=1 means the deploy was blocked and the old container still serves. If it went to production, FIRST follow the runbook section \"Rollback for a bypassed shim\", then investigate"
    echo "FAIL: sdk_bash_smoke verdict=$VERDICT (reason=$REASON): $what (canary-probe-set.md, SDK Bash smoke section) before promoting the smoke to blocking (do NOT promote)." >&2
    exit 1
    ;;
esac

# The latest verdict must itself be `pass` (`smoke_infra_error` HOLDS counters rather than resetting them, so a stale counter could
# otherwise PASS while the current verdict is an infra flake), it must carry the evidence from inside the sandbox (an image whose
# probe predates that evidence proves nothing about the shim), and the coverage must be the shim-and-wrapper tuple.
if [[ "$VERDICT" == "pass" && "$REASON" == *"evidence=in_sandbox"* && "$COVERAGE" == "$FULL_COVERAGE" && "$CONSEC" -ge "$REQUIRED_GREENS" && "$FIRST" -gt 0 && "$SPAN" -ge "$MIN_SPAN_SECS" ]]; then
  # A ledger the host has not touched for more than MAX_LEDGER_AGE_SECS is not evidence that the smoke is still green (a frozen
  # ledger would otherwise comment ACTION REQUIRED forever): refuse to report PASS from it. Only a PRESENT checked_at is judged;
  # a future one (clock skew) is not stale.
  if [[ "$CHECKED" =~ ^[0-9]+$ ]] && [[ "$CHECKED" -gt 0 ]] && [[ $(( $(date +%s) - CHECKED )) -gt "$MAX_LEDGER_AGE_SECS" ]]; then
    _say "status=TRANSIENT reason=ledger_stale $SUMMARY"
    echo "TRANSIENT: the soak criteria are met but the smoke ledger's last observation (checked_at=$CHECKED) is more than 3 days old: the host has not recorded a verdict since. Not reporting ACTION REQUIRED from a stale ledger; retry next sweep (a long-running staleness means deploys have stopped or the smoke is not writing)." >&2
    exit 2
  fi
  _say "status=PASS $SUMMARY"
  echo "ACTION REQUIRED: soak complete: $CONSEC consecutive green sdk_bash_smoke verdicts over $((SPAN / 86400))d (>= ${REQUIRED_GREENS} / >= 3d) with coverage $COVERAGE since first_pass_at=$FIRST. This is web-1 only: read the other hosts under .peers[<ip>].sdk_bash_smoke first (a missing slot or an error is not a pass). Step 1: arm the gate for shim_bypassed in its own PR (SDK_BASH_GATE_ARMED=1 in ci-deploy.sh, nothing else); a gate_armed=1 row from each host proves it. Step 2, a later PR: let every sdk_bash_smoke_failed block, once memory.peak and oom_kill of a smoke run are recorded (no OOM kill, peak below 80% of 1536m) and the alert rows match the real failed verdicts; only then remove the alert. Also decide the agent-sandbox-unix-deny flag enablement (operator-authorized). This tracker stays OPEN until all of it is done: this probe exits 5, never 0, so the sweeper cannot close it." >&2
  exit 5
fi

# A dead probe must not stay silent (2026-10-19 review ruling; rationale: ADR-079 addendum): >= 3 consecutive `smoke_infra_error` verdicts mean no deploy has
# actually exercised Bash for 3 deploys running. Exit 1 so the sweeper flags the #10548 tracker; the host side only records it in
# journald and Sentry (`SDK_BASH_SMOKE_STALE`), it does not email.
if [[ "$CIE" -ge "$BLIND_THRESHOLD" ]]; then
  _say "status=FAIL stale=1 $SUMMARY"
  echo "FAIL: sdk_bash_smoke probe is blind: $CIE consecutive smoke_infra_error verdicts (latest reason=$REASON). The deploy smoke has not proven Bash and its shim on the last $CIE deploys: fix the probe (image missing sdk-bash-probe.mjs? docker exec failing? shim_evidence_missing: Bash ran but could not measure the shim) before relying on the soak (canary-probe-set.md, SDK Bash smoke section)." >&2
  exit 1
fi

_say "status=TRANSIENT $SUMMARY"
echo "TRANSIENT: soak not complete: verdict=$VERDICT coverage=${COVERAGE:-none} consecutive_pass=$CONSEC (need >= ${REQUIRED_GREENS}) span=$((SPAN / 86400))d (need >= 3d, coverage $FULL_COVERAGE). Retry next sweep." >&2
exit 2
