#!/usr/bin/env bash
# Tests for cat-deploy-state.sh — verifies the JSON merge contract
# (#2185 base + #4116 services.inngest_heartbeat extension).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$SCRIPT_DIR/cat-deploy-state.sh"

# #6425: MANDATORY, not a convenience. Every test below runs `bash "$TARGET"`, and the target
# now resolves a host_id. Without this override each invocation issues resolve_host_id's
# `curl --max-time 3` at the link-local metadata address, which BLACKHOLES off-host (measured:
# a full 3.0s per call). It also pins determinism: runners have /etc/machine-id, so an unset
# override falls through to a nondeterministic `machine-<id>`. Tests that exercise resolution
# itself set their own value inline (a local assignment wins over this export).
export SOLEUR_HOST_ID_OVERRIDE="hetzner-test-1"

PASS=0
FAIL=0
TOTAL=0

assert() {
  local description="$1"
  local condition="$2"
  TOTAL=$((TOTAL + 1))
  if eval "$condition"; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        condition: $condition"
  fi
}

# --- docker mock factory (#5960) ---------------------------------------------
# PORTED from audit-bwrap-uid.test.sh:26 (this suite mocked nothing before).
# Returns DOCKER_INSPECT_FIXTURE contents verbatim for ANY `docker inspect`
# call, so the seccomp_live_json discriminators (and container_restart_json,
# which safe-sentinels on garbage) can be exercised without a real daemon.
FIXTURE_DIR="$SCRIPT_DIR/test-fixtures/audit-bwrap"

create_docker_mock() {
  cat > "$1/docker" << 'MOCK'
#!/usr/bin/env bash
case "$1" in
  inspect)
    if [[ -n "${DOCKER_INSPECT_FIXTURE:-}" && -r "${DOCKER_INSPECT_FIXTURE}" ]]; then
      cat "$DOCKER_INSPECT_FIXTURE"
    else
      exit 1
    fi
    ;;
  *)
    echo "unexpected docker arg: $*" >&2
    exit 99
    ;;
esac
MOCK
  chmod +x "$1/docker"
}

# --- curl mock factory for the #8743 peers_json coverage ---------------------
# peers_json GETs https://<peer>:9443/hooks/deploy-status (#14081 PR 2a: TLS 1.3
# verified against the pinned CA) HMAC-signed over the empty GET body, the
# signature riding curl's stdin `--config` channel. This mock answers per-peer
# fixtures: MOCK_PEER_DIR/<ip>.status is the HTTP code (`000` models a failed
# connect or handshake — curl exits non-zero), <ip>.body the body, and <ip>.rc
# the curl exit code for BOTH paths (default 7 on `000`, 0 otherwise), so a
# tls_error rc and a 200-with-rc-63 transfer are modelled. The peer is keyed off
# the https:// URL only (scheme stripped, then everything from the first `:`):
# a plaintext http:// dial finds no fixture and answers the default 200 `{}`.
# Emulates `-w '\n%{http_code}'` by printing body, newline, code. Records argv
# and the stdin config block to MOCK_PEER_CURL_LOG so the signature channel and
# the --max-time bound are observable. Drains stdin ONLY when `--config -` is in
# argv — a hook invoked with real stdin would otherwise hang the mock on `cat`.
create_peer_curl_mock() {
  cat > "$1/curl" << 'MOCK'
#!/usr/bin/env bash
url=""; drain=0; prev=""
for a in "$@"; do
  case "$a" in https://*) url="$a" ;; esac
  [[ "$prev" == "--config" && "$a" == "-" ]] && drain=1
  prev="$a"
done
ip="${url#https://}"; ip="${ip%%:*}"
# Exact records beside the line log (#14081 PR 2a, TD-1): <log>.d/<ip>.argv holds every argv token NUL-terminated
# (appended, so a second call to one peer shows as extra tokens) and <log>.d/<ip>.cfg the stdin config byte-for-byte.
argd=""
if [[ -n "${MOCK_PEER_CURL_LOG:-}" ]]; then argd="${MOCK_PEER_CURL_LOG}.d"; mkdir -p "$argd"; fi
if [[ "$drain" == "1" ]]; then
  cfg_raw="$(cat 2>/dev/null; printf x)"; cfg_raw="${cfg_raw%x}"
  cfg="${cfg_raw%$'\n'}"
  [[ -n "${MOCK_PEER_CURL_LOG:-}" ]] && printf 'CFG %s\n' "$cfg" >> "$MOCK_PEER_CURL_LOG"
  [[ -n "$argd" ]] && printf '%s' "$cfg_raw" >> "$argd/$ip.cfg"
fi
[[ -n "${MOCK_PEER_CURL_LOG:-}" ]] && printf 'ARGV %s\n' "$*" >> "$MOCK_PEER_CURL_LOG"
[[ -n "$argd" ]] && printf '%s\0' "$@" >> "$argd/$ip.argv"
code="200"; body='{}'
if [[ -n "${MOCK_PEER_DIR:-}" && -f "${MOCK_PEER_DIR}/${ip}.status" ]]; then code="$(cat "${MOCK_PEER_DIR}/${ip}.status")"; fi
if [[ -n "${MOCK_PEER_DIR:-}" && -f "${MOCK_PEER_DIR}/${ip}.body" ]]; then body="$(cat "${MOCK_PEER_DIR}/${ip}.body")"; fi
rc=""
if [[ -n "${MOCK_PEER_DIR:-}" && -f "${MOCK_PEER_DIR}/${ip}.rc" ]]; then rc="$(cat "${MOCK_PEER_DIR}/${ip}.rc")"; fi
if [[ "$code" == "000" ]]; then printf '\n000'; exit "${rc:-7}"; fi
printf '%s\n%s' "$body" "$code"
exit "${rc:-0}"
MOCK
  chmod +x "$1/curl"
}

echo "=== cat-deploy-state.sh tests ==="
echo ""

assert "script exists and is executable" "[[ -x '$TARGET' ]]"

# --- no_prior_deploy sentinel + services field ---
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
NO_DEPLOY_OUT=$(CI_DEPLOY_STATE="$TMP/nonexistent.state" bash "$TARGET")
assert "no_prior_deploy sentinel exit_code = -2" \
  "[[ \$(printf '%s' '$NO_DEPLOY_OUT' | jq -r .exit_code) == '-2' ]]"
assert "no_prior_deploy carries services.inngest_heartbeat" \
  "printf '%s' '$NO_DEPLOY_OUT' | jq -e '.services.inngest_heartbeat' >/dev/null"
assert "no_prior_deploy carries services.inngest_heartbeat_timer" \
  "printf '%s' '$NO_DEPLOY_OUT' | jq -e '.services.inngest_heartbeat_timer' >/dev/null"
# #6536 / FR7: the heartbeat's own journal tail. `inngest_heartbeat: failed` says the unit
# broke but never WHY; the tail carries the deciding stderr (curl's rc=2 line, doppler's
# project/auth error, or the dark-arm row) off-box with no SSH. Uses `has` rather than
# truthiness: the tail is legitimately an empty string off-host / when journalctl is absent,
# and an empty value must still prove the FIELD is wired.
assert "no_prior_deploy carries services.inngest_heartbeat_journal_tail (#6536)" \
  "printf '%s' '$NO_DEPLOY_OUT' | jq -e '.services | has(\"inngest_heartbeat_journal_tail\")' >/dev/null"
# #6536: WHICH arm the host rendered. inngest-bootstrap.sh resolves host identity at render
# time, so the dedicated and co-located hosts run different ping scripts — and nothing else
# reports which one a live host carries. Off-host (the CI case) the script does not exist, so
# the field must read `script-missing`: that value is itself the assertion that the -r probe
# ran rather than silently defaulting. Constrained to the closed value set so a future refactor
# cannot quietly widen it to an unhandled state.
assert "no_prior_deploy carries services.inngest_heartbeat_dark_arm (#6536)" \
  "printf '%s' '$NO_DEPLOY_OUT' | jq -e '.services | has(\"inngest_heartbeat_dark_arm\")' >/dev/null"
# `IN` (exact equality), never `inside`: jq's `inside`/`contains` are SUBSTRING matches on
# strings, so `[""] | inside([...])` and `["render"] | inside([...])` both return true — an
# empty/unset value would sail through the very assertion meant to bound the set. Verified.
assert "inngest_heartbeat_dark_arm is one of rendered|absent|script-missing (#6536)" \
  "printf '%s' '$NO_DEPLOY_OUT' | jq -e '.services.inngest_heartbeat_dark_arm | IN(\"rendered\",\"absent\",\"script-missing\")' >/dev/null"

# --- successful state file merge ---
echo '{"exit_code":0,"target":"inngest","tag":"vinngest-v1.2.3"}' > "$TMP/ok.state"
OK_OUT=$(CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "OK state preserves exit_code" \
  "[[ \$(printf '%s' '$OK_OUT' | jq -r .exit_code) == '0' ]]"
assert "OK state preserves target field" \
  "[[ \$(printf '%s' '$OK_OUT' | jq -r .target) == 'inngest' ]]"
assert "OK state injects services.inngest_heartbeat" \
  "printf '%s' '$OK_OUT' | jq -e '.services.inngest_heartbeat' >/dev/null"
assert "OK state injects services.inngest_heartbeat_timer" \
  "printf '%s' '$OK_OUT' | jq -e '.services.inngest_heartbeat_timer' >/dev/null"

# --- #8609: the GitHub App key fields ci-deploy.sh write_state records ride through verbatim ---
# (github-app-key-status.sh and the release workflow's ::warning:: read them off this output.) An
# ABSENT field means the deploy never reached the overlay — it must not be fabricated.
echo '{"exit_code":0,"reason":"ok","github_app_key_source":"isolated","github_app_key_fetch":"ok","github_app_key_probe":"rejected","github_app_key_probe_reason":"http_401"}' > "$TMP/gak.state"
GAK_OUT=$(CI_DEPLOY_STATE="$TMP/gak.state" bash "$TARGET")
for _gak in "github_app_key_source isolated" "github_app_key_fetch ok" "github_app_key_probe rejected" "github_app_key_probe_reason http_401"; do
  assert "#8609 ${_gak% *} is printed (${_gak#* })" \
    "[[ \$(printf '%s' '$GAK_OUT' | jq -r '.${_gak% *}') == '${_gak#* }' ]]"
done
assert "#8609 a state without the overlay fields prints none (absent = never ran, not a default)" \
  "printf '%s' '$OK_OUT' | jq -e 'has(\"github_app_key_source\") or has(\"github_app_key_fetch\") or has(\"github_app_key_probe\") or has(\"github_app_key_probe_reason\") | not' >/dev/null"

# --- #10934: inngest_link_selfgate_phase, which ci-deploy.sh write_state records only for a deploy whose https self-gate failed, rides through verbatim ---
# (the runbook and deploy-status-debugging read it off this output.) An ABSENT key means the gate did not fail: it must not be fabricated or defaulted.
echo '{"exit_code":1,"reason":"inngest_link_selfgate_failed","inngest_link_selfgate_phase":"request"}' > "$TMP/sgp.state"
SGP_OUT=$(CI_DEPLOY_STATE="$TMP/sgp.state" bash "$TARGET")
assert "#10934 inngest_link_selfgate_phase is printed verbatim (request) beside the constant reason" \
  "[[ \$(printf '%s' '$SGP_OUT' | jq -r '.inngest_link_selfgate_phase') == 'request' ]] \
   && [[ \$(printf '%s' '$SGP_OUT' | jq -r '.reason') == 'inngest_link_selfgate_failed' ]]"
assert "#10934 a state without inngest_link_selfgate_phase prints none (absent = the gate did not fail, not a default)" \
  "printf '%s' '$OK_OUT' | jq -e 'has(\"inngest_link_selfgate_phase\") | not' >/dev/null"

# --- pre-existing services.* keys preserved ---
echo '{"exit_code":0,"services":{"web":"healthy"}}' > "$TMP/svc.state"
SVC_OUT=$(CI_DEPLOY_STATE="$TMP/svc.state" bash "$TARGET")
assert "pre-existing services.web preserved" \
  "[[ \$(printf '%s' '$SVC_OUT' | jq -r .services.web) == 'healthy' ]]"
assert "services.inngest_heartbeat still added alongside services.web" \
  "printf '%s' '$SVC_OUT' | jq -e '.services.inngest_heartbeat' >/dev/null"
assert "services.inngest_heartbeat_timer still added alongside services.web" \
  "printf '%s' '$SVC_OUT' | jq -e '.services.inngest_heartbeat_timer' >/dev/null"

# --- corrupt state sentinel ---
echo 'not valid json {' > "$TMP/corrupt.state"
CORRUPT_OUT=$(CI_DEPLOY_STATE="$TMP/corrupt.state" bash "$TARGET")
assert "corrupt_state sentinel exit_code = -3" \
  "[[ \$(printf '%s' '$CORRUPT_OUT' | jq -r .exit_code) == '-3' ]]"
assert "corrupt_state carries services.inngest_heartbeat" \
  "printf '%s' '$CORRUPT_OUT' | jq -e '.services.inngest_heartbeat' >/dev/null"
assert "corrupt_state carries services.inngest_heartbeat_timer" \
  "printf '%s' '$CORRUPT_OUT' | jq -e '.services.inngest_heartbeat_timer' >/dev/null"

# --- #5417 container restart / OOM observability fields (AC7) ---
# Use a guaranteed-absent container so docker inspect fails → safe sentinels,
# and a non-existent rate file so the rolling rate defaults to 0.
CR_OUT=$(CI_DEPLOY_STATE="$TMP/ok.state" CONTAINER_NAME="soleur-absent-test-xyz" \
  CONTAINER_RESTART_RATE_FILE="$TMP/nope.rate" bash "$TARGET")
# Collision guard: the top-level exit_code MUST remain the DEPLOY sentinel (0),
# NOT the container's State.ExitCode (which is exposed as container_exit_code).
assert "deploy exit_code preserved (container exit code did NOT clobber it)" \
  "[[ \$(printf '%s' '$CR_OUT' | jq -r .exit_code) == '0' ]]"
assert "restart_count present with absent-container sentinel -1" \
  "[[ \$(printf '%s' '$CR_OUT' | jq -r .restart_count) == '-1' ]]"
assert "oom_killed present (boolean false sentinel)" \
  "[[ \$(printf '%s' '$CR_OUT' | jq -r .oom_killed) == 'false' ]]"
assert "container_exit_code present (distinct key from deploy exit_code)" \
  "printf '%s' '$CR_OUT' | jq -e 'has(\"container_exit_code\")' >/dev/null"
assert "restart_rate_per_hour present (0 when no rate file)" \
  "[[ \$(printf '%s' '$CR_OUT' | jq -r .restart_rate_per_hour) == '0' ]]"
assert "oom_journal_tail present and a string" \
  "printf '%s' '$CR_OUT' | jq -e '.oom_journal_tail | type == \"string\"' >/dev/null"

# Rolling-rate passthrough from the container-restart-monitor's persisted file.
echo '7' > "$TMP/has.rate"
RATE_OUT=$(CI_DEPLOY_STATE="$TMP/ok.state" CONTAINER_NAME="soleur-absent-test-xyz" \
  CONTAINER_RESTART_RATE_FILE="$TMP/has.rate" bash "$TARGET")
assert "restart_rate_per_hour reads the monitor's persisted rate (7)" \
  "[[ \$(printf '%s' '$RATE_OUT' | jq -r .restart_rate_per_hour) == '7' ]]"

# --- #5669 cron-drain observability fields (ADR-078) ---
# Absent drain-state file → safe sentinels (wait -1, timed_out false), so a
# deploy that never reached the drain is distinguishable from a real 0-wait drain.
CD_ABSENT=$(CI_DEPLOY_STATE="$TMP/ok.state" CRON_DRAIN_STATE_FILE="$TMP/no-drain.json" bash "$TARGET")
assert "cron_drain_wait_secs sentinel -1 when no drain state file" \
  "[[ \$(printf '%s' '$CD_ABSENT' | jq -r .cron_drain_wait_secs) == '-1' ]]"
assert "cron_drain_timed_out sentinel false when no drain state file" \
  "[[ \$(printf '%s' '$CD_ABSENT' | jq -r .cron_drain_timed_out) == 'false' ]]"
assert "deploy exit_code preserved alongside cron_drain fields (not clobbered)" \
  "[[ \$(printf '%s' '$CD_ABSENT' | jq -r .exit_code) == '0' ]]"

# Present drain-state file → fields reflect the recorded drain outcome.
echo '{"cron_drain_wait_secs":3000,"cron_drain_timed_out":true}' > "$TMP/drain.json"
CD_PRESENT=$(CI_DEPLOY_STATE="$TMP/ok.state" CRON_DRAIN_STATE_FILE="$TMP/drain.json" bash "$TARGET")
assert "cron_drain_wait_secs read from drain state file (3000)" \
  "[[ \$(printf '%s' '$CD_PRESENT' | jq -r .cron_drain_wait_secs) == '3000' ]]"
assert "cron_drain_timed_out read from drain state file (true)" \
  "[[ \$(printf '%s' '$CD_PRESENT' | jq -r .cron_drain_timed_out) == 'true' ]]"

# Malformed drain-state content → cron_drain_json's regex guards reject the bad
# values and fall back to the safe sentinels (never emit a non-numeric wait or a
# non-boolean timed_out into the webhook payload).
echo '{"cron_drain_wait_secs":"not-a-number","cron_drain_timed_out":"maybe"}' > "$TMP/bad-drain.json"
CD_BAD=$(CI_DEPLOY_STATE="$TMP/ok.state" CRON_DRAIN_STATE_FILE="$TMP/bad-drain.json" bash "$TARGET")
assert "malformed cron_drain_wait_secs falls back to sentinel -1" \
  "[[ \$(printf '%s' '$CD_BAD' | jq -r .cron_drain_wait_secs) == '-1' ]]"
assert "malformed cron_drain_timed_out falls back to sentinel false" \
  "[[ \$(printf '%s' '$CD_BAD' | jq -r .cron_drain_timed_out) == 'false' ]]"

# Faithful sandbox canary verdict (#5875 / ADR-079) surfaced under sandbox_canary.
# Absent state file → verdict "unknown" sentinel (a deploy that never ran the canary).
SC_ABSENT=$(CI_DEPLOY_STATE="$TMP/ok.state" SANDBOX_CANARY_STATE_FILE="$TMP/no-canary.json" bash "$TARGET")
assert "sandbox_canary.verdict sentinel 'unknown' when no canary state file" \
  "[[ \$(printf '%s' '$SC_ABSENT' | jq -r .sandbox_canary.verdict) == 'unknown' ]]"
assert "deploy exit_code preserved alongside sandbox_canary (not clobbered)" \
  "[[ \$(printf '%s' '$SC_ABSENT' | jq -r .exit_code) == '0' ]]"
# Present state file → fields reflect the recorded canary verdict.
echo '{"verdict":"sandbox_broken","reason":"bwrap_operation_not_permitted","sdk_version":"0.3.197","checked_at":1751000000}' > "$TMP/canary.json"
SC_PRESENT=$(CI_DEPLOY_STATE="$TMP/ok.state" SANDBOX_CANARY_STATE_FILE="$TMP/canary.json" bash "$TARGET")
assert "sandbox_canary.verdict read from state file (sandbox_broken)" \
  "[[ \$(printf '%s' '$SC_PRESENT' | jq -r .sandbox_canary.verdict) == 'sandbox_broken' ]]"
assert "sandbox_canary.reason read from state file" \
  "[[ \$(printf '%s' '$SC_PRESENT' | jq -r .sandbox_canary.reason) == 'bwrap_operation_not_permitted' ]]"
assert "sandbox_canary.sdk_version read from state file" \
  "[[ \$(printf '%s' '$SC_PRESENT' | jq -r .sandbox_canary.sdk_version) == '0.3.197' ]]"
# Soak accumulators (consecutive_pass / first_pass_at) surface for the follow-through.
echo '{"verdict":"pass","reason":"ok","sdk_version":"0.3.197","checked_at":1751000500,"consecutive_pass":5,"first_pass_at":1750740500}' > "$TMP/soak-canary.json"
SC_SOAK=$(CI_DEPLOY_STATE="$TMP/ok.state" SANDBOX_CANARY_STATE_FILE="$TMP/soak-canary.json" bash "$TARGET")
assert "sandbox_canary.consecutive_pass surfaced (5)" \
  "[[ \$(printf '%s' '$SC_SOAK' | jq -r .sandbox_canary.consecutive_pass) == '5' ]]"
assert "sandbox_canary.first_pass_at surfaced" \
  "[[ \$(printf '%s' '$SC_SOAK' | jq -r .sandbox_canary.first_pass_at) == '1750740500' ]]"
# Absent-file sentinels include the soak accumulators at 0.
assert "sandbox_canary.consecutive_pass sentinel 0 when no state file" \
  "[[ \$(printf '%s' '$SC_ABSENT' | jq -r .sandbox_canary.consecutive_pass) == '0' ]]"

# Malformed checked_at → falls back to numeric sentinel 0 (never a non-numeric).
echo '{"verdict":"pass","reason":"ok","sdk_version":"0.3.197","checked_at":"not-a-number"}' > "$TMP/bad-canary.json"
SC_BAD=$(CI_DEPLOY_STATE="$TMP/ok.state" SANDBOX_CANARY_STATE_FILE="$TMP/bad-canary.json" bash "$TARGET")
assert "malformed sandbox_canary.checked_at falls back to sentinel 0" \
  "[[ \$(printf '%s' '$SC_BAD' | jq -r .sandbox_canary.checked_at) == '0' ]]"

# Outer-wrap canary RETIRED (#10454, ADR-079 addendum 2026-10-19): deploy-status carries no outer_wrap_canary key
# and the reader function is gone, even when a legacy ledger file is still on the host's /mnt/data volume or the
# old env override is still exported. Positive control: the sibling sandbox_canary key IS still emitted.
echo '{"verdict":"pass","reason":"ok","sdk_version":"0.3.197","checked_at":1751000600,"consecutive_pass":3,"first_pass_at":1750900000,"ledger":"sandbox-canary-outer-wrap"}' > "$TMP/owc.json"
OWC_RETIRED=$(CI_DEPLOY_STATE="$TMP/ok.state" SANDBOX_OUTER_WRAP_CANARY_STATE_FILE="$TMP/owc.json" bash "$TARGET")
assert "retired: deploy-status has no outer_wrap_canary key even with a legacy ledger present" \
  "[[ \$(printf '%s' '$OWC_RETIRED' | jq 'has(\"outer_wrap_canary\")') == 'false' ]]"
assert "retired positive control: sandbox_canary key is still emitted" \
  "[[ \$(printf '%s' '$OWC_RETIRED' | jq 'has(\"sandbox_canary\")') == 'true' ]]"
assert "retired: cat-deploy-state.sh has no outer_wrap_canary_json / OUTER_WRAP_CANARY / sandbox-canary-outer-wrap reference" \
  "! grep -qE 'outer_wrap_canary|OUTER_WRAP_CANARY|sandbox-canary-outer-wrap' \"$TARGET\""

# Workspace-isolation probe verdict (#2640) surfaced under workspace_isolation —
# the same canary_state_json shape on the separate WORKSPACE_ISOLATION_STATE_FILE
# ledger (sdk_version rides as "" — a vitest run carries none).
WI_ABSENT=$(CI_DEPLOY_STATE="$TMP/ok.state" WORKSPACE_ISOLATION_STATE_FILE="$TMP/no-wi.json" bash "$TARGET")
assert "workspace_isolation.verdict sentinel 'unknown' when no state file" \
  "[[ \$(printf '%s' '$WI_ABSENT' | jq -r .workspace_isolation.verdict) == 'unknown' ]]"
assert "workspace_isolation.consecutive_pass sentinel 0 when no state file" \
  "[[ \$(printf '%s' '$WI_ABSENT' | jq -r .workspace_isolation.consecutive_pass) == '0' ]]"
echo '{"verdict":"workspace_isolation_failed","reason":"vitest_rc_1","sdk_version":"","checked_at":1751000700,"consecutive_pass":0,"first_pass_at":0}' > "$TMP/wi.json"
WI_PRESENT=$(CI_DEPLOY_STATE="$TMP/ok.state" WORKSPACE_ISOLATION_STATE_FILE="$TMP/wi.json" bash "$TARGET")
assert "workspace_isolation.verdict read from state file (workspace_isolation_failed)" \
  "[[ \$(printf '%s' '$WI_PRESENT' | jq -r .workspace_isolation.verdict) == 'workspace_isolation_failed' ]]"
echo '{"verdict":"pass","reason":"ok","sdk_version":"","checked_at":1751000800,"consecutive_pass":4,"first_pass_at":1750800000}' > "$TMP/wi-soak.json"
WI_SOAK=$(CI_DEPLOY_STATE="$TMP/ok.state" WORKSPACE_ISOLATION_STATE_FILE="$TMP/wi-soak.json" bash "$TARGET")
assert "workspace_isolation.consecutive_pass surfaced (4)" \
  "[[ \$(printf '%s' '$WI_SOAK' | jq -r .workspace_isolation.consecutive_pass) == '4' ]]"
assert "workspace_isolation.first_pass_at surfaced" \
  "[[ \$(printf '%s' '$WI_SOAK' | jq -r .workspace_isolation.first_pass_at) == '1750800000' ]]"
echo '{"verdict":"pass","reason":"ok","sdk_version":"","checked_at":"not-a-number"}' > "$TMP/wi-bad.json"
WI_BAD=$(CI_DEPLOY_STATE="$TMP/ok.state" WORKSPACE_ISOLATION_STATE_FILE="$TMP/wi-bad.json" bash "$TARGET")
assert "malformed workspace_isolation.checked_at falls back to sentinel 0" \
  "[[ \$(printf '%s' '$WI_BAD' | jq -r .workspace_isolation.checked_at) == '0' ]]"
# The ledger identity stamp (#2640 review): a file stamped by a FOREIGN
# mechanism (an env-aliased canary writer interleaving vocabularies) must read
# as the sentinel — foreign `pass` verdicts can never inflate this soak. The
# matching stamp reads normally; an ABSENT stamp is a pre-stamp-era file and is
# read normally (rolling deploys must not blind the existing soak).
echo '{"verdict":"pass","reason":"ok","sdk_version":"","checked_at":1751000900,"consecutive_pass":9,"first_pass_at":1750700000,"ledger":"sandbox-canary"}' > "$TMP/wi-foreign.json"
WI_FOREIGN=$(CI_DEPLOY_STATE="$TMP/ok.state" WORKSPACE_ISOLATION_STATE_FILE="$TMP/wi-foreign.json" bash "$TARGET")
assert "workspace_isolation reads 'unknown' on a foreign ledger stamp" \
  "[[ \$(printf '%s' '$WI_FOREIGN' | jq -r .workspace_isolation.verdict) == 'unknown' ]]"
assert "workspace_isolation.reason names the foreign stamp" \
  "[[ \$(printf '%s' '$WI_FOREIGN' | jq -r .workspace_isolation.reason) == 'foreign_ledger_stamp' ]]"
echo '{"verdict":"pass","reason":"ok","sdk_version":"","checked_at":1751000900,"consecutive_pass":9,"first_pass_at":1750700000,"ledger":"workspace-isolation"}' > "$TMP/wi-own.json"
WI_OWN=$(CI_DEPLOY_STATE="$TMP/ok.state" WORKSPACE_ISOLATION_STATE_FILE="$TMP/wi-own.json" bash "$TARGET")
assert "workspace_isolation reads normally on its own ledger stamp" \
  "[[ \$(printf '%s' '$WI_OWN' | jq -r .workspace_isolation.verdict) == 'pass' && \$(printf '%s' '$WI_OWN' | jq -r .workspace_isolation.consecutive_pass) == '9' ]]"

# SDK Bash smoke (#10453, ADR-079 addendum): deploy-status carries sdk_bash_smoke from its OWN ledger. Beyond the shared
# ledger shape it surfaces `coverage` (a replay_only pass never counts toward promotion) and `consecutive_infra_error`
# (the stale-probe counter). An ABSENT file reads as the `unknown` sentinel (an old script + a new image, or a deploy that
# never reached the smoke), distinguishable from a failed verdict, never a false green.
SB_ABSENT=$(CI_DEPLOY_STATE="$TMP/ok.state" SDK_BASH_SMOKE_STATE_FILE="$TMP/no-sb.json" bash "$TARGET")
assert "sdk_bash_smoke.verdict sentinel 'unknown' when no state file" \
  "[[ \$(printf '%s' '$SB_ABSENT' | jq -r .sdk_bash_smoke.verdict) == 'unknown' ]]"
assert "sdk_bash_smoke sentinel carries coverage '' and consecutive_infra_error 0 and consecutive_pass 0" \
  "[[ \$(printf '%s' '$SB_ABSENT' | jq -c '.sdk_bash_smoke | [.coverage, .consecutive_infra_error, .consecutive_pass]') == '[\"\",0,0]' ]]"
echo '{"verdict":"pass","reason":"ok","sdk_version":"","checked_at":1751001000,"consecutive_pass":4,"first_pass_at":1750800000,"ledger":"sdk-bash-smoke-shim","coverage":"sdk_wrapper_shim_prodtuple","consecutive_infra_error":0}' > "$TMP/sb-pass.json"
SB_PASS=$(CI_DEPLOY_STATE="$TMP/ok.state" SDK_BASH_SMOKE_STATE_FILE="$TMP/sb-pass.json" bash "$TARGET")
assert "sdk_bash_smoke reads verdict, coverage and the soak accumulators from its ledger" \
  "[[ \$(printf '%s' '$SB_PASS' | jq -c '.sdk_bash_smoke | [.verdict, .coverage, .consecutive_pass, .first_pass_at, .consecutive_infra_error]') == '[\"pass\",\"sdk_wrapper_shim_prodtuple\",4,1750800000,0]' ]]"
echo '{"verdict":"smoke_infra_error","reason":"probe_absent","sdk_version":"","checked_at":1751001100,"consecutive_pass":4,"first_pass_at":1750800000,"ledger":"sdk-bash-smoke-shim","coverage":"replay_only","consecutive_infra_error":3}' > "$TMP/sb-infra.json"
SB_INFRA=$(CI_DEPLOY_STATE="$TMP/ok.state" SDK_BASH_SMOKE_STATE_FILE="$TMP/sb-infra.json" bash "$TARGET")
assert "sdk_bash_smoke surfaces consecutive_infra_error and a held consecutive_pass" \
  "[[ \$(printf '%s' '$SB_INFRA' | jq -c '.sdk_bash_smoke | [.verdict, .reason, .consecutive_pass, .consecutive_infra_error]') == '[\"smoke_infra_error\",\"probe_absent\",4,3]' ]]"
echo '{"verdict":"pass","reason":"ok","checked_at":"not-a-number","consecutive_pass":"x","ledger":"sdk-bash-smoke-shim","coverage":"<script>","consecutive_infra_error":"many"}' > "$TMP/sb-bad.json"
SB_BAD=$(CI_DEPLOY_STATE="$TMP/ok.state" SDK_BASH_SMOKE_STATE_FILE="$TMP/sb-bad.json" bash "$TARGET")
assert "malformed sdk_bash_smoke fields fall back to sentinels (numbers 0, unrecognised coverage '')" \
  "[[ \$(printf '%s' '$SB_BAD' | jq -c '.sdk_bash_smoke | [.checked_at, .consecutive_pass, .coverage, .consecutive_infra_error]') == '[0,0,\"\",0]' ]]"
printf 'not json{' > "$TMP/sb-garbage.json"
SB_GARBAGE=$(CI_DEPLOY_STATE="$TMP/ok.state" SDK_BASH_SMOKE_STATE_FILE="$TMP/sb-garbage.json" bash "$TARGET")
assert "an unparseable sdk_bash_smoke ledger is still a well-formed object with a string verdict" \
  "printf '%s' '$SB_GARBAGE' | jq -e '.sdk_bash_smoke | (.verdict | type) == \"string\" and (.consecutive_infra_error | type) == \"number\"' >/dev/null"
echo '{"verdict":"pass","reason":"ok","sdk_version":"","checked_at":1751001200,"consecutive_pass":9,"first_pass_at":1750700000,"ledger":"workspace-isolation","coverage":"sdk_wrapper_shim_prodtuple","consecutive_infra_error":0}' > "$TMP/sb-foreign.json"
SB_FOREIGN=$(CI_DEPLOY_STATE="$TMP/ok.state" SDK_BASH_SMOKE_STATE_FILE="$TMP/sb-foreign.json" bash "$TARGET")
assert "sdk_bash_smoke refuses a foreign ledger stamp: 'unknown', reason names it, coverage and counters do not leak through" \
  "[[ \$(printf '%s' '$SB_FOREIGN' | jq -c '.sdk_bash_smoke | [.verdict, .reason, .consecutive_pass, .coverage]') == '[\"unknown\",\"foreign_ledger_stamp\",0,\"\"]' ]]"
assert "the other ledgers' fields are unchanged by the new key (sandbox_canary and workspace_isolation still present)" \
  "printf '%s' '$SB_PASS' | jq -e 'has(\"sandbox_canary\") and has(\"workspace_isolation\") and has(\"sdk_bash_smoke\")' >/dev/null"
assert "cat-deploy-state.sh default ledger path matches ci-deploy.sh SDK_BASH_SMOKE_STATE_FILE" \
  "grep -qF 'SDK_BASH_SMOKE_STATE_FILE:-/mnt/data/ci-deploy-sdk-bash-smoke.json' \"$TARGET\" && grep -qF 'SDK_BASH_SMOKE_STATE_FILE:-/mnt/data/ci-deploy-sdk-bash-smoke.json' \"$SCRIPT_DIR/ci-deploy.sh\""

# --- #5960 live seccomp loaded/host discriminators (Phase 1) ------------------
# seccomp_profile_loaded_matches_host (reload leg, host-jq skew-immune),
# seccomp_profile_host_sha256 (raw sha256sum — delivery leg), and
# seccomp_profile_host_present. Mock docker; env-override SECCOMP_PROFILE_HOST_PATH
# to a fixture; run against ok.state so top-level exit_code stays 0.
VALID_SECCOMP="$FIXTURE_DIR/valid-seccomp.json"
HOST_RAW_SHA=$(sha256sum "$VALID_SECCOMP" | cut -d' ' -f1)

# Case 1: loaded == host. Inlined seccomp (inspect-pass.txt, different key order)
# canonical-equals the on-host file after jq -cS; host fields populated.
MOCK1=$(mktemp -d)
create_docker_mock "$MOCK1"
SL1=$(PATH="$MOCK1:$PATH" CI_DEPLOY_STATE="$TMP/ok.state" \
  DOCKER_INSPECT_FIXTURE="$FIXTURE_DIR/inspect-pass.txt" \
  SECCOMP_PROFILE_HOST_PATH="$VALID_SECCOMP" bash "$TARGET")
rm -rf "$MOCK1"
assert "case1 loaded==host → seccomp_profile_loaded_matches_host true" \
  "[[ \$(printf '%s' '$SL1' | jq -r .seccomp_profile_loaded_matches_host) == 'true' ]]"
assert "case1 seccomp_profile_host_present true" \
  "[[ \$(printf '%s' '$SL1' | jq -r .seccomp_profile_host_present) == 'true' ]]"
assert "case1 seccomp_profile_host_sha256 is the RAW sha256sum of the host file" \
  "[[ \$(printf '%s' '$SL1' | jq -r .seccomp_profile_host_sha256) == '$HOST_RAW_SHA' ]]"

# Case 2: loaded != host (drift fixture — defaultAction differs) → matches false.
MOCK2=$(mktemp -d)
create_docker_mock "$MOCK2"
SL2=$(PATH="$MOCK2:$PATH" CI_DEPLOY_STATE="$TMP/ok.state" \
  DOCKER_INSPECT_FIXTURE="$FIXTURE_DIR/inspect-drift.txt" \
  SECCOMP_PROFILE_HOST_PATH="$VALID_SECCOMP" bash "$TARGET")
rm -rf "$MOCK2"
assert "case2 drift → seccomp_profile_loaded_matches_host false" \
  "[[ \$(printf '%s' '$SL2' | jq -r .seccomp_profile_loaded_matches_host) == 'false' ]]"
assert "case2 host_present still true (host file exists; only reload leg drifted)" \
  "[[ \$(printf '%s' '$SL2' | jq -r .seccomp_profile_host_present) == 'true' ]]"

# Case 3: literal-path seccomp entry (Docker did not resolve the flag) → matches false.
MOCK3=$(mktemp -d)
create_docker_mock "$MOCK3"
SL3=$(PATH="$MOCK3:$PATH" CI_DEPLOY_STATE="$TMP/ok.state" \
  DOCKER_INSPECT_FIXTURE="$FIXTURE_DIR/inspect-literal-path.txt" \
  SECCOMP_PROFILE_HOST_PATH="$VALID_SECCOMP" bash "$TARGET")
rm -rf "$MOCK3"
assert "case3 literal-path entry → seccomp_profile_loaded_matches_host false" \
  "[[ \$(printf '%s' '$SL3' | jq -r .seccomp_profile_loaded_matches_host) == 'false' ]]"

# Case 4: container down / docker inspect fails (no fixture) → matches false, but
# the host-file discriminators are still populated (delivery leg is docker-free).
MOCK4=$(mktemp -d)
create_docker_mock "$MOCK4"
SL4=$(PATH="$MOCK4:$PATH" CI_DEPLOY_STATE="$TMP/ok.state" \
  SECCOMP_PROFILE_HOST_PATH="$VALID_SECCOMP" bash "$TARGET")
rm -rf "$MOCK4"
assert "case4 container-down → seccomp_profile_loaded_matches_host false" \
  "[[ \$(printf '%s' '$SL4' | jq -r .seccomp_profile_loaded_matches_host) == 'false' ]]"
assert "case4 host fields still populated (present true, raw sha set)" \
  "[[ \$(printf '%s' '$SL4' | jq -r .seccomp_profile_host_present) == 'true' \
    && \$(printf '%s' '$SL4' | jq -r .seccomp_profile_host_sha256) == '$HOST_RAW_SHA' ]]"

# Case 5: host file absent → present false, host_sha256 "", matches false.
MOCK5=$(mktemp -d)
create_docker_mock "$MOCK5"
SL5=$(PATH="$MOCK5:$PATH" CI_DEPLOY_STATE="$TMP/ok.state" \
  DOCKER_INSPECT_FIXTURE="$FIXTURE_DIR/inspect-pass.txt" \
  SECCOMP_PROFILE_HOST_PATH="$TMP/no-such-seccomp.json" bash "$TARGET")
rm -rf "$MOCK5"
assert "case5 host-absent → seccomp_profile_host_present false" \
  "[[ \$(printf '%s' '$SL5' | jq -r .seccomp_profile_host_present) == 'false' ]]"
assert "case5 host-absent → seccomp_profile_host_sha256 empty string" \
  "[[ \$(printf '%s' '$SL5' | jq -r .seccomp_profile_host_sha256) == '' ]]"
assert "case5 host-absent → seccomp_profile_loaded_matches_host false" \
  "[[ \$(printf '%s' '$SL5' | jq -r .seccomp_profile_loaded_matches_host) == 'false' ]]"

# Case 6: merge integrity — new fields present AND top-level deploy exit_code (0)
# NOT clobbered by any live-seccomp read.
assert "case6 top-level deploy exit_code preserved (0) alongside seccomp fields" \
  "[[ \$(printf '%s' '$SL1' | jq -r .exit_code) == '0' ]]"
assert "case6 all three seccomp_profile_* live keys present" \
  "printf '%s' '$SL1' | jq -e 'has(\"seccomp_profile_loaded_matches_host\") and has(\"seccomp_profile_host_sha256\") and has(\"seccomp_profile_host_present\")' >/dev/null"
assert "case6 recorded seccomp_profile_sha256 diagnostic field still emitted" \
  "printf '%s' '$SL1' | jq -e 'has(\"seccomp_profile_sha256\")' >/dev/null"

# Case 7: empty-hash guard. Host file is NON-JSON (raw sha exists so the reload
# leg runs) and the inlined entry is also non-JSON+non-path — BOTH jq -cS calls
# fail and hash the empty stream to sha256(""). Without the `!= EMPTY_HASH` guard
# that reads as loaded==host (empty==empty); the guard must force matches=false.
NONJSON_HOST=$(mktemp --suffix=.json)
printf 'not valid json at all\n' > "$NONJSON_HOST"
NONJSON_INSPECT=$(mktemp)
printf 'apparmor=soleur-bwrap\nseccomp=also-not-json\n' > "$NONJSON_INSPECT"
MOCK7=$(mktemp -d)
create_docker_mock "$MOCK7"
SL7=$(PATH="$MOCK7:$PATH" CI_DEPLOY_STATE="$TMP/ok.state" \
  DOCKER_INSPECT_FIXTURE="$NONJSON_INSPECT" \
  SECCOMP_PROFILE_HOST_PATH="$NONJSON_HOST" bash "$TARGET")
rm -rf "$MOCK7"; rm -f "$NONJSON_HOST" "$NONJSON_INSPECT"
assert "case7 empty-hash guard → matches false (not a sha256(\"\") true-match)" \
  "[[ \$(printf '%s' '$SL7' | jq -r .seccomp_profile_loaded_matches_host) == 'false' ]]"

# --- #6425: host_id on the read surface ---
# deploy.soleur.ai is a tunnel hostname whose connector Cloudflare picks per edge colo, so a
# response that does not identify its own emitter cannot be told apart from a wrong-host answer.
# SOLEUR_HOST_ID_OVERRIDE is MANDATORY here: CI runners have /etc/machine-id, so an unset
# override falls through to a nondeterministic `machine-<id>`.
HID_OUT=$(CI_DEPLOY_STATE="$TMP/ok.state" SOLEUR_HOST_ID_OVERRIDE="hetzner-4242" bash "$TARGET")
assert "host_id is emitted top-level" \
  "[[ \$(printf '%s' '$HID_OUT' | jq -r .host_id) == 'hetzner-4242' ]]"
assert "host_id does not disturb the exit_code sentinel (#2205)" \
  "[[ \$(printf '%s' '$HID_OUT' | jq -r .exit_code) == '0' ]]"

# A state file is written by ci-deploy.sh but is attacker-shaped input to THIS reader: it is
# merged in as $base. jq's `+` is right-wins and the host_id literal is last in the merge chain,
# so a state file carrying its own host_id must NOT be able to forge the answer.
printf '%s\n' '{"exit_code":0,"host_id":"evil-forged","services":{}}' > "$TMP/hostile-hid.state"
HID_CLOBBER=$(CI_DEPLOY_STATE="$TMP/hostile-hid.state" SOLEUR_HOST_ID_OVERRIDE="hetzner-4242" bash "$TARGET")
assert "a state-file host_id CANNOT clobber the resolved one" \
  "[[ \$(printf '%s' '$HID_CLOBBER' | jq -r .host_id) == 'hetzner-4242' ]]"

# Fail-soft: resolve_host_id return-1s when metadata is unreachable AND machine-id is unreadable.
# `set -euo pipefail` + a bare assignment would abort the hook (non-200), losing the entire state
# read to protect one field. Point the metadata seam at a closed port to prove the read survives
# an unreachable metadata service and still exits 0 with parseable JSON.
# `|| NOMETA_RC=$?` is load-bearing: this suite is `set -euo pipefail`, so a bare
# `X=$(cmd); RC=$?` ABORTS the whole suite the moment cmd is non-zero — meaning RC could only
# ever hold 0 and the "exit 0" assertion below could never fail. That is a false-PASS anchor
# (the fea871b40 class), not a test. The `||` catches the failure so the rc is real.
NOMETA_RC=0
HID_NOMETA=$(CI_DEPLOY_STATE="$TMP/ok.state" SOLEUR_HOST_ID_OVERRIDE="" \
  SOLEUR_HOST_ID_METADATA_URL="http://127.0.0.1:1/dead" bash "$TARGET") || NOMETA_RC=$?
assert "unreachable metadata does not abort the hook (exit 0)" "[[ '$NOMETA_RC' == '0' ]]"
assert "unreachable metadata still emits parseable JSON with a host_id key" \
  "printf '%s' '$HID_NOMETA' | jq -e 'has(\"host_id\")' >/dev/null"

# --- #9151: ci_deploy_sha256 — the live sha of the script the host serves ---
# The parity anchor scripts/check-deploy-script-parity.sh reads: the field must be
# the sha256 of /usr/local/bin/ci-deploy.sh computed at REQUEST time (not at last
# deploy), and its failure contract mirrors host_id's — EMPTY on a read failure,
# never ABSENT (absent reads as an old reporter) and never a non-200.
KNOWN_SH="$TMP/fake-ci-deploy.sh"
printf '#!/bin/sh\necho fake\n' > "$KNOWN_SH"
WANT_SHA="$(sha256sum "$KNOWN_SH" | cut -d' ' -f1)"
CDS_OUT=$(CI_DEPLOY_STATE="$TMP/ok.state" CI_DEPLOY_SH_PATH="$KNOWN_SH" \
  SOLEUR_HOST_ID_OVERRIDE="hetzner-4242" bash "$TARGET")
assert "ci_deploy_sha256 is the sha256 of the served script" \
  "[[ \$(printf '%s' '$CDS_OUT' | jq -r .ci_deploy_sha256) == '$WANT_SHA' ]]"

CDS_MISS=$(CI_DEPLOY_STATE="$TMP/ok.state" CI_DEPLOY_SH_PATH="$TMP/does-not-exist.sh" \
  SOLEUR_HOST_ID_OVERRIDE="hetzner-4242" bash "$TARGET")
assert "unreadable script emits an EMPTY ci_deploy_sha256 (never absent, never an abort)" \
  "[[ \$(printf '%s' '$CDS_MISS' | jq -r .ci_deploy_sha256) == '' ]]"
assert "unreadable script keeps the hook 200-parseable" \
  "printf '%s' '$CDS_MISS' | jq -e '.exit_code == 0' >/dev/null"

echo ""
echo "--- #7286: services.inngest_redis* probe fields ---"
#
# WHY THESE FIELDS EXIST. #7286 spent 16 hours knowing exactly one bit about the failing
# component: it exited non-zero. inngest-redis.service's stderr was unreadable from every remote
# surface, so the watchdog printed a hard-coded GUESS at the cause and the operator had no way to
# adjudicate it. These fields make the unit self-report over the already-authenticated
# /hooks/deploy-status read, with no SSH.
#
# ALL fixtures below are SYNTHESIZED (cq-test-fixtures-synthesized-only). The secret-shaped
# strings are deliberately non-conforming to real token grammars so they cannot trip push
# protection while still exercising every scrub rule.

# Mock factory: a systemctl that answers is-active / show / is-enabled.
# The `show` output deliberately returns properties in systemd's OWN canonical order rather than
# the caller's requested order, and omits MemoryPeak entirely (systemd < 253 emits a BLANK line
# for an unsupported property). Both are the exact conditions under which a positional `--value`
# parse silently MISALIGNS — pinning them here is what makes the by-key parse load-bearing rather
# than stylistic.
create_systemctl_mock() {
  cat > "$1/systemctl" << 'MOCK'
#!/usr/bin/env bash
case "$1" in
  is-active)
    case "$2" in
      inngest-redis.service) echo "${MOCK_REDIS_ACTIVE:-activating}"; exit 3 ;;
      *) echo "active"; exit 0 ;;
    esac
    ;;
  show)
    if [[ "$*" == *"DropInPaths"* ]]; then
      echo "EnvironmentFiles=${MOCK_REDIS_ENVFILES:-/etc/default/inngest-server (ignore_errors=no)}"
      echo "DropInPaths=${MOCK_REDIS_DROPINS:-}"
      exit 0
    fi
    echo "LoadState=${MOCK_REDIS_LOADSTATE:-loaded}"
    echo "ActiveState=activating"
    echo "SyslogIdentifier=inngest-redis"
    echo "ExecMainCode=1"
    echo "NRestarts=${MOCK_REDIS_NRESTARTS:-11704}"
    echo "Result=exit-code"
    echo "ActiveEnterTimestamp="
    echo "ExecMainStatus=1"
    echo "ExecMainStartTimestamp=Wed 2026-08-05 22:39:35 UTC"
    exit 0
    ;;
  is-enabled)
    echo "${MOCK_DISTRO_REDIS_ENABLED:-masked}"; exit 1
    ;;
esac
exit 0
MOCK
  chmod +x "$1/systemctl"
}

# Mock journalctl. Emits a synthesized redis crash tail carrying one instance of EVERY secret
# class the extended scrubber must neutralize. No single quotes (the assert helper eval's its
# condition through a single-quoted expansion).
create_journalctl_mock() {
  cat > "$1/journalctl" << 'MOCK'
#!/usr/bin/env bash
if [[ "$*" == *"--header"* ]]; then echo "File path: /var/log/journal/x/system.journal"; exit 0; fi
if [[ "$*" == *"-k"* ]]; then exit 0; fi
if [[ "$*" == *"inngest-redis.service"* ]]; then
  if [[ "${MOCK_REDIS_TAIL_EMPTY:-0}" == "1" ]]; then exit 0; fi
  echo "*** FATAL CONFIG FILE ERROR (Redis 7.0.15) ***"
  echo "Reading the configuration file, at line 12"
  echo ">>> requirepass hunter2synthetic"
  echo "Bad directive or wrong number of arguments"
  echo "connecting to redis://:hunter2synthetic@127.0.0.1:6379 failed"
  echo "Doppler Error: Invalid Auth token dp.st.prd.SYNTHETIC_NOT_A_REAL_TOKEN"
  echo "AUTH hunter2synthetic"
  echo "masterauth hunter2synthetic"
  exit 0
fi
exit 0
MOCK
  chmod +x "$1/journalctl"
}

create_redis_server_mock() {
  mkdir -p "$1/usr/bin"
  cat > "$1/usr/bin/redis-server" << 'MOCK'
#!/usr/bin/env bash
echo "Redis server v=7.0.15 sha=00000000:0 malloc=jemalloc bits=64 build=synthetic"
MOCK
  chmod +x "$1/usr/bin/redis-server"
}

REDIS_MOCK=$(mktemp -d)
create_systemctl_mock "$REDIS_MOCK"
create_journalctl_mock "$REDIS_MOCK"
create_docker_mock "$REDIS_MOCK"
create_redis_server_mock "$REDIS_MOCK"

REDIS_OUT=$(PATH="$REDIS_MOCK:$PATH" \
  SOLEUR_REDIS_SERVER_BIN="$REDIS_MOCK/usr/bin/redis-server" \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")

for k in inngest_redis inngest_redis_journal_tail inngest_redis_result inngest_redis_dropin \
         inngest_redis_credfile inngest_redis_datadir inngest_redis_binary \
         inngest_redis_tail_status vector_config_identity; do
  assert "services.$k is wired" \
    "printf '%s' '$REDIS_OUT' | jq -e '.services | has(\"$k\")' >/dev/null"
done

# The three fields that distinguish "still looping" from "recently fixed". A single `is-active`
# sample on a unit restarting every 5s is a coin flip — #7286 measured `degraded, degraded,
# durable` from three probes 8s apart — so any AC keyed on is-active alone asserts a proxy.
for prop in NRestarts ExecMainStartTimestamp ActiveEnterTimestamp Result ExecMainStatus; do
  assert "inngest_redis_result carries $prop" \
    "printf '%s' '$REDIS_OUT' | jq -r '.services.inngest_redis_result' | grep -cF '$prop=' >/dev/null"
done
# By-key parse, NOT positional: the mock returns properties in systemd's canonical order and
# omits MemoryPeak. A positional read would bind NRestarts to whatever sits at that index.
assert "inngest_redis_result binds NRestarts to its VALUE, not a positional neighbour" \
  "printf '%s' '$REDIS_OUT' | jq -r '.services.inngest_redis_result' | grep -cF 'NRestarts=11704' >/dev/null"
assert "inngest_redis_result tolerates an unsupported MemoryPeak (systemd < 253) without shifting" \
  "printf '%s' '$REDIS_OUT' | jq -r '.services.inngest_redis_result' | grep -cF 'Result=exit-code' >/dev/null"

# --- Scrub: no secret class may reach the HTTP response body -----------------
# This is load-bearing, not hygiene. On a config-parse failure redis echoes the offending
# argument VERBATIM, and that is the predicted tail for two of the seven #7286 hypotheses.
# The response body is a different path from Vector's pii_scrub (which covers log SHIPPING),
# so it needs its own coverage.
REDIS_TAIL=$(printf '%s' "$REDIS_OUT" | jq -r '.services.inngest_redis_journal_tail')
for secret in "hunter2synthetic" "SYNTHETIC_NOT_A_REAL_TOKEN"; do
  assert "scrubbed from inngest_redis_journal_tail: $secret" \
    "! printf '%s' \"\$REDIS_TAIL\" | grep -cF '$secret' >/dev/null"
done

# --- #7286 review: the three falsifying inputs the first-draft scrubber let through ---------
# These are not extra coverage of the same rule; each is a DISTINCT class the first draft missed,
# each supplied as a working bypass by review, and each verified against the real pipeline.
#   (a) The DSN rule was redis-only, so a Postgres DSN survived verbatim — and the tail this
#       script takes of inngest-server.service is exactly where INNGEST_POSTGRES_URI surfaces.
#   (b) The rules were case-sensitive; redis matches directives with strcasecmp and echoes the
#       ORIGINAL casing, so REQUIREPASS / RequirePass / REDIS:// all passed through.
#   (c) `AUTH` was unanchored and ate `NOAUTH Authentication required` — the single most useful
#       redis-auth diagnostic on the surface this PR exists to build.
SCRUB_CASES=$(mktemp)
cat > "$SCRUB_CASES" <<'CASES'
postgres://inngest:S3cretPwABC@db.abcd.supabase.co:5432/postgres|S3cretPwABC|postgres DSN (non-redis scheme)
REQUIREPASS Ab3xK9pQzz|Ab3xK9pQzz|uppercase REQUIREPASS
RequirePass Ab3xK9pQzz|Ab3xK9pQzz|mixed-case RequirePass
Masterauth Ab3xK9pQzz|Ab3xK9pQzz|mixed-case Masterauth
dial REDIS://default:S3cretVal@127.0.0.1:6379|S3cretVal|uppercase REDIS:// scheme
CASES
while IFS='|' read -r line secret why; do
  [[ -n "$line" ]] || continue
  scrubbed=$(printf '%s\n' "$line" \
    | sed -E 's/(requirepass|masterauth)[[:space:]]+[^[:space:]]+/\1 REDACTED/gI' \
    | sed -E 's/(^|[^A-Za-z])(AUTH)[[:space:]]+[^[:space:]]+/\1\2 REDACTED/gI' \
    | sed -E 's#([a-z][a-z0-9+.-]*://)[^:/@[:space:]]+:[^@/[:space:]]+@#\1REDACTED@#gI' \
    | sed -E 's#(rediss?://):[^@[:space:]]+@#\1REDACTED@#gI')
  assert "scrubber neutralizes: $why" \
    "! printf '%s' \"\$scrubbed\" | grep -cF '$secret' >/dev/null"
done < "$SCRUB_CASES"
rm -f "$SCRUB_CASES"

# The anti-over-redaction bound. A scrubber that eats the diagnostic is not a win: NOAUTH is the
# message that actually names a redis auth failure, and the unanchored AUTH rule destroyed it.
NOAUTH_LINE='NOAUTH Authentication required. connection refused'
NOAUTH_OUT=$(printf '%s\n' "$NOAUTH_LINE" \
  | sed -E 's/(^|[^A-Za-z])(AUTH)[[:space:]]+[^[:space:]]+/\1\2 REDACTED/gI')
assert "scrubber PRESERVES 'NOAUTH Authentication required' (no over-redaction)" \
  "[[ \"\$NOAUTH_OUT\" == \"\$NOAUTH_LINE\" ]]"
assert "the redis tail is non-empty (scrub proves something, not nothing)" \
  "[[ -n \"\$REDIS_TAIL\" ]]"

# SIGNAL RETENTION — the absence assertions above cannot detect OVER-redaction, and `-n` does not
# rescue them. Review's surviving mutation was appending
#   sed -E 's/^.*(requirepass|masterauth|dp\.).*$/LINE-NUKED/gI'
# to the pipeline: 108/108 green. Every `! grep <secret>` passes (secrets gone), `-n` passes
# (other lines survive), and even the NOAUTH-preservation assert passes because that line carries
# none of the three tokens — while every line carrying the actual #7286 diagnosis is destroyed.
#
# Over-redaction is the NATURAL failure mode of hardening a scrubber (this one was hardened twice
# in a single review round), and this PR deletes the runbook's last-resort host login, so this
# field is the only surface left. Bound the scrubber from BOTH sides: secrets must go, and the
# diagnosis must stay. Substring asserts rather than an exact-tail match, so a future rule
# addition does not force a fixture rewrite.
for signal in "FATAL CONFIG FILE ERROR" "Bad directive or wrong number of arguments" "Doppler Error"; do
  assert "diagnostic SURVIVES the scrubber (no over-redaction): $signal" \
    "printf '%s' \"\$REDIS_TAIL\" | grep -cF '$signal' >/dev/null"
done
# The scrubber must be the SHARED one, so hardening it hardens all six tails at once — and so a
# future rule added for one tail cannot silently miss the others. Asserted structurally rather
# than by call-site spelling: exactly ONE unit-journal reader exists in the file (`journalctl -k`
# in container_restart_json is a different, kernel-ring reader and is excluded by the `-u`
# anchor), and the redis tail is assigned from it.
assert "exactly one unit-journal reader exists (no second scrubber was introduced)" \
  "[[ \$(grep -c 'journalctl -u' '$TARGET') == '1' ]]"
# AC2, anchored on the INVOCATION shape rather than on the bare word. A `grep -c journalctl`
# also counts comment prose, a `command -v journalctl` availability guard, and the literal
# string "no-journalctl" — so the bare-token form moves for reasons that are not new calls and
# would force this AC to be restated on every doc edit. Three invocations: the shared unit tail,
# journald_storage_json's --header, and container_restart_json's -k kernel ring. Adding a
# fourth is what this pins against; #7286 added none.
assert "no new standalone journalctl invocation was introduced (exactly 3)" \
  "[[ \$(grep -vE '^[[:space:]]*#' '$TARGET' | grep -cE '(\\\$\\(|^[[:space:]]*|\\|[[:space:]]*)journalctl[[:space:]]+(-|--)') == '3' ]]"
assert "the redis tail is assigned from the shared service_journal_tail" \
  "grep -qE 'INNGEST_REDIS_JOURNAL_TAIL=\"\\\$\\(service_journal_tail' '$TARGET'"

# --- inngest_redis_dropin reads systemd's LOADED view, not the filesystem ----
# A filesystem-presence check here would be a FALSE GREEN: after delivery the file is on disk
# whether or not daemon-reload merged it, so "fix landed and working" and "fix landed inert"
# would be byte-identical. DropInPaths is the only form that adjudicates the credential
# hypothesis rather than restating the push.
assert "inngest_redis_dropin is empty when systemd has loaded no drop-in" \
  "[[ -z \$(printf '%s' '$REDIS_OUT' | jq -r '.services.inngest_redis_dropin') ]]"
REDIS_OUT_LOADED=$(PATH="$REDIS_MOCK:$PATH" \
  MOCK_REDIS_DROPINS="/etc/systemd/system/inngest-redis.service.d/10-inngest-redis-doppler-token.conf" \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
# EXACT basename, not substring: a full path CONTAINS its own basename, so `grep -qF <basename>`
# is satisfied by emitting `$_p` verbatim — the "BASENAMES ONLY" contract was unpinned.
assert "inngest_redis_dropin names the loaded drop-in by EXACT basename" \
  "[[ \$(printf '%s' '$REDIS_OUT_LOADED' | jq -r '.services.inngest_redis_dropin') == '10-inngest-redis-doppler-token.conf' ]]"
assert "inngest_redis_dropin emits no PATH separator (basenames only)" \
  "! printf '%s' '$REDIS_OUT_LOADED' | jq -r '.services.inngest_redis_dropin' | grep -cF '/' >/dev/null"
# The comment's stated hazard is `Environment=`, which the longer `EnvironmentFile=` literal does
# not match — so the original negative forbade the wrong token. Forbid the shorter one.
assert "inngest_redis_dropin emits basenames only (never drop-in CONTENT)" \
  "! printf '%s' '$REDIS_OUT_LOADED' | jq -r '.services.inngest_redis_dropin' | grep -cE 'Environment=' >/dev/null"

# --- tail_status disambiguates the four states service_journal_tail collapses ---
assert "inngest_redis_tail_status is ok when the tail has content" \
  "[[ \$(printf '%s' '$REDIS_OUT' | jq -r '.services.inngest_redis_tail_status') == 'ok' ]]"
REDIS_OUT_EMPTY=$(PATH="$REDIS_MOCK:$PATH" MOCK_REDIS_TAIL_EMPTY=1 \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "inngest_redis_tail_status is empty when the unit logged nothing" \
  "[[ \$(printf '%s' '$REDIS_OUT_EMPTY' | jq -r '.services.inngest_redis_tail_status') == 'empty' ]]"

# #7286 review: the fourth branch had ZERO coverage — the mock never emitted a LoadState line, so
# `unit-unknown` was dead in the suite. A four-branch enum with three tested branches is a
# three-branch enum plus an assertion nobody checked.
REDIS_OUT_UNKNOWN=$(PATH="$REDIS_MOCK:$PATH" MOCK_REDIS_LOADSTATE="not-found" \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "inngest_redis_tail_status is unit-unknown when systemd reports LoadState=not-found" \
  "[[ \$(printf '%s' '$REDIS_OUT_UNKNOWN' | jq -r '.services.inngest_redis_tail_status') == 'unit-unknown' ]]"

# #7286 review: LoadState was computed for tail_status and then THROWN AWAY, and ActiveState was
# never fetched — so a MASKED unit was invisible (is-active says inactive, DropInPaths empty,
# tail reads empty) and the plan's "never latches failed" failure mode could not be evaluated
# from the payload at all. SyslogIdentifier is the emitter half of the Source-4 pair.
for prop in LoadState ActiveState SyslogIdentifier; do
  assert "inngest_redis_result emits $prop (was fetched-and-discarded or absent)" \
    "printf '%s' '$REDIS_OUT' | jq -r '.services.inngest_redis_result' | grep -cF '$prop=' >/dev/null"
done

# --- #7286 review: the PRESENT branches were unreachable in the entire suite -----------------
# Review measured that credfile / datadir / vector_config_identity only ever took their `absent`
# branch, because none of the three paths exists on a CI runner and no fixture set the env
# seams — so every stat/df/sha256sum/grep this PR adds was UNEXECUTED by the tests. Drive them.
PRESENT_DIR=$(mktemp -d)
mkdir -p "$PRESENT_DIR/redis"
printf 'DOPPLER_TOKEN=dp.st.prd.SYNTHETIC_FIXTURE\n' > "$PRESENT_DIR/token"
printf 'sources.j.include = [\n  "inngest-redis",\n]\n' > "$PRESENT_DIR/vector.toml"
REDIS_OUT_PRESENT=$(PATH="$REDIS_MOCK:$PATH" \
  SOLEUR_DOPPLER_TOKEN_FILE="$PRESENT_DIR/token" \
  INNGEST_REDIS_DATA_DIR="$PRESENT_DIR/redis" \
  VECTOR_CONFIG_PATH="$PRESENT_DIR/vector.toml" \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")

assert "credfile present branch reports presence + mtime + bytes" \
  "printf '%s' '$REDIS_OUT_PRESENT' | jq -r '.services.inngest_redis_credfile' | grep -cE '^present mtime=[0-9]+ bytes=[0-9]+$' >/dev/null"
# The whole point of the field: length, never value.
assert "credfile NEVER emits the credential value" \
  "! printf '%s' '$REDIS_OUT_PRESENT' | jq -r '.services.inngest_redis_credfile' | grep -cF 'SYNTHETIC_FIXTURE' >/dev/null"
assert "datadir present branch reports owner:group mode and use%" \
  "printf '%s' '$REDIS_OUT_PRESENT' | jq -r '.services.inngest_redis_datadir' | grep -cE '^present [^ ]+:[^ ]+ [0-7]{3,4} use=' >/dev/null"
# vector_config_identity's load-bearing half: does the RUNNING config allowlist the tag?
assert "vector_config_identity answers redis_allowlisted=yes on a config carrying the entry" \
  "printf '%s' '$REDIS_OUT_PRESENT' | jq -r '.services.vector_config_identity' | grep -cF 'redis_allowlisted=yes' >/dev/null"

# The discriminating case: a config that only MENTIONS inngest-redis in a comment must NOT
# report the allowlist as live. Without this the grep could be satisfied by prose — the exact
# comment-matches-the-assertion class this PR's other guards are anchored against.
printf '# inngest-redis is discussed here but not allowlisted\nsources.j.include = [\n  "vector",\n]\n' > "$PRESENT_DIR/vector-comment-only.toml"
REDIS_OUT_COMMENT=$(PATH="$REDIS_MOCK:$PATH" \
  VECTOR_CONFIG_PATH="$PRESENT_DIR/vector-comment-only.toml" \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "vector_config_identity reports redis_allowlisted=no when only a COMMENT names the tag" \
  "printf '%s' '$REDIS_OUT_COMMENT' | jq -r '.services.vector_config_identity' | grep -cF 'redis_allowlisted=no' >/dev/null"

# The file-disclosure guard had NO assertion at all — deleting the `test -L` branch left the
# suite fully green, because no fixture ever pointed the data dir at a symlink. The code comment
# calls a list-then-read on an HTTP surface "a file-disclosure primitive"; the defense it
# describes was untested.
ln -s "$PRESENT_DIR/redis" "$PRESENT_DIR/redis-link"
REDIS_OUT_SYMLINK=$(PATH="$REDIS_MOCK:$PATH" \
  INNGEST_REDIS_DATA_DIR="$PRESENT_DIR/redis-link" \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "datadir REFUSES a symlinked data dir (the file-disclosure guard is live)" \
  "[[ \$(printf '%s' '$REDIS_OUT_SYMLINK' | jq -r '.services.inngest_redis_datadir') == 'refused-symlink' ]]"

# binary: the absent discriminator. Was a bare ' distro_unit=' for three different causes.
REDIS_OUT_NOBIN=$(PATH="$REDIS_MOCK:$PATH" \
  SOLEUR_REDIS_SERVER_BIN="$PRESENT_DIR/definitely-not-here" \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "inngest_redis_binary says 'absent' rather than emitting a bare distro_unit= " \
  "printf '%s' '$REDIS_OUT_NOBIN' | jq -r '.services.inngest_redis_binary' | grep -cE '^absent ' >/dev/null"

rm -rf "$PRESENT_DIR"

# --- The probe must never be able to take the endpoint down ------------------
# The PR that adds these fields is the same PR that deletes the runbook's last-resort host
# login, so a probe that can 500 the one remaining diagnostic surface would be a strict
# regression.
#
# The fixture removes exactly the three binaries the new fields depend on — systemctl,
# journalctl, redis-server — while keeping the interpreter's own toolchain (jq, coreutils)
# present. A bare empty PATH would ALSO remove jq, and the resulting 127 would say nothing
# about this script's robustness: it would be the harness failing, not the SUT. That
# distinction matters because the over-broad version of this fixture LOOKS stricter.
BARE_PATH_DIR=$(mktemp -d)
for _b in jq sed tr awk basename stat df sha256sum cut head tail date du grep cat timeout env; do
  _p=$(command -v "$_b" 2>/dev/null || true)
  [[ -n "$_p" ]] && ln -sf "$_p" "$BARE_PATH_DIR/$_b"
done
# Precondition self-check: if the loop silently linked nothing, every assertion below would pass
# or fail for reasons unrelated to the SUT.
assert "bare-PATH fixture linked its toolchain (guard against a vacuous fixture)" \
  "[[ -x '$BARE_PATH_DIR/jq' ]]"
assert "bare-PATH fixture genuinely removes systemctl/journalctl/redis-server" \
  "[[ ! -e '$BARE_PATH_DIR/systemctl' && ! -e '$BARE_PATH_DIR/journalctl' && ! -e '$BARE_PATH_DIR/redis-server' ]]"

# The interpreter is resolved BEFORE the narrowed PATH takes effect and is not part of what is
# under test — an unfound `bash` would exit 127 and read as an SUT failure.
BARE_BASH=$(command -v bash)
BARE_RC=0
BARE_OUT=$(PATH="$BARE_PATH_DIR" CI_DEPLOY_STATE="$TMP/ok.state" \
  SOLEUR_REDIS_SERVER_BIN="$BARE_PATH_DIR/redis-server" \
  "$BARE_BASH" "$TARGET" 2>/dev/null) || BARE_RC=$?
assert "exits 0 with systemctl/journalctl/redis-server absent from PATH" "[[ '$BARE_RC' == '0' ]]"
assert "still emits parseable JSON with the redis keys present" \
  "printf '%s' \"\$BARE_OUT\" | jq -e '.services | has(\"inngest_redis\") and has(\"inngest_redis_tail_status\")' >/dev/null"
assert "tail_status reports no-journalctl rather than a bare empty string" \
  "[[ \$(printf '%s' \"\$BARE_OUT\" | jq -r '.services.inngest_redis_tail_status') == 'no-journalctl' ]]"

rm -rf "$REDIS_MOCK" "$BARE_PATH_DIR"

# --- #7308: services.inngest_server_version ----------------------------------
# The field reports the INSTALLED binary's self-reported version (the doppler
# wrap + yama ptrace scope make a running-process read structurally dead — see
# the comment block in cat-deploy-state.sh). Sentinel contract under test:
# key always present; discriminating tokens (absent/version-unreadable/
# unknown-no-timeout), never a bare "".
ISV_DIR=$(mktemp -d)
mkdir -p "$ISV_DIR/bin"
# Stub binaries: bare token, prose-embedded token, ANSI garbage, and a hang.
cat > "$ISV_DIR/bin/inngest" << 'MOCK'
#!/usr/bin/env bash
if [[ "${1:-}" == "version" ]]; then echo "1.45.1-testsha"; exit 0; fi
exit 1
MOCK
cat > "$ISV_DIR/bin/inngest-prose" << 'MOCK'
#!/usr/bin/env bash
if [[ "${1:-}" == "version" ]]; then echo "inngest version 1.45.1"; exit 0; fi
exit 1
MOCK
cat > "$ISV_DIR/bin/inngest-bad" << 'MOCK'
#!/usr/bin/env bash
printf '\033[31mgarbage-no-version\033[0m\n'
MOCK
cat > "$ISV_DIR/bin/inngest-hang" << 'MOCK'
#!/usr/bin/env bash
sleep 30
MOCK
chmod +x "$ISV_DIR/bin/inngest" "$ISV_DIR/bin/inngest-prose" "$ISV_DIR/bin/inngest-bad" "$ISV_DIR/bin/inngest-hang"
# An executable DIRECTORY is not a binary (-f guard, not just -x).
mkdir -p "$ISV_DIR/bin/inngest-dir"

ISV_OUT=$(INNGEST_SERVER_BIN="$ISV_DIR/bin/inngest"   CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "inngest_server_version emits the installed binary's version token" \
  "[[ \$(printf '%s' '$ISV_OUT' | jq -r '.services.inngest_server_version') == '1.45.1-testsha' ]]"

# grep -oE extracts the semver token out of prose — the whole stdout must NOT
# pass through (a bare-capture regression would emit 'inngest version 1.45.1').
ISV_OUT=$(INNGEST_SERVER_BIN="$ISV_DIR/bin/inngest-prose"   CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "inngest_server_version extracts the semver token out of surrounding prose" \
  "[[ \$(printf '%s' '$ISV_OUT' | jq -r '.services.inngest_server_version') == '1.45.1' ]]"

ISV_OUT=$(INNGEST_SERVER_BIN="$ISV_DIR/bin/definitely-absent"   CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "inngest_server_version reports 'absent' (not absent-key, not bare empty) when no binary" \
  "[[ \$(printf '%s' '$ISV_OUT' | jq -r '.services.inngest_server_version') == 'absent' ]] && printf '%s' '$ISV_OUT' | jq -e '.services | has(\"inngest_server_version\")' >/dev/null"

ISV_OUT=$(INNGEST_SERVER_BIN="$ISV_DIR/bin/inngest-dir"   CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "inngest_server_version refuses an executable DIRECTORY (the -f guard)" \
  "[[ \$(printf '%s' '$ISV_OUT' | jq -r '.services.inngest_server_version') == 'absent' ]]"

ISV_OUT=$(INNGEST_SERVER_BIN="$ISV_DIR/bin/inngest-bad"   CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "garbage version output yields 'version-unreadable', not raw text" \
  "[[ \$(printf '%s' '$ISV_OUT' | jq -r '.services.inngest_server_version') == 'version-unreadable' ]]"

# A hung binary cannot wedge the hook (timeout -k 1 5 — SIGTERM then SIGKILL).
_isv_t0=$(date +%s)
ISV_OUT=$(INNGEST_SERVER_BIN="$ISV_DIR/bin/inngest-hang"   CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
_isv_t1=$(date +%s)
assert "a hung 'version' invocation is killed by the timeout bound" \
  "[[ \$(printf '%s' '$ISV_OUT' | jq -r '.services.inngest_server_version') == 'version-unreadable' ]] && (( $_isv_t1 - $_isv_t0 < 20 ))"

# Presence on every payload class (absent key would read as 'old script').
ISV_ND=$(INNGEST_SERVER_BIN="$ISV_DIR/bin/inngest"   CI_DEPLOY_STATE="$TMP/nonexistent2.state" bash "$TARGET")
printf 'not-json{' > "$TMP/bad.state"
ISV_CB=$(INNGEST_SERVER_BIN="$ISV_DIR/bin/inngest"   CI_DEPLOY_STATE="$TMP/bad.state" bash "$TARGET")
assert "inngest_server_version present under no_prior_deploy sentinel" \
  "printf '%s' '$ISV_ND' | jq -e '.services | has(\"inngest_server_version\")' >/dev/null"
assert "inngest_server_version present under corrupt_state sentinel" \
  "printf '%s' '$ISV_CB' | jq -e '.services | has(\"inngest_server_version\")' >/dev/null"
# And the measured value survives the no_prior_deploy path too (the probe is
# state-independent).
assert "no_prior_deploy still carries the measured version" \
  "[[ \$(printf '%s' '$ISV_ND' | jq -r '.services.inngest_server_version') == '1.45.1-testsha' ]]"

rm -rf "$ISV_DIR"

# --- #8743 Phase 2: the `peers` map (ADR-068 constraint (c)) -----------------
# peers_json reads .fanout_peers off the state file (written by ci-deploy.sh
# write_state from the effective SOLEUR_DEPLOY_PEERS minus self) and GETs each
# peer's /hooks/deploy-status over the private net, HMAC-signed over the empty
# GET body with the shared webhook_deploy_secret read from hooks.json. The slot
# embeds the peer's WHOLE status JSON; errors are discriminating
# (unreachable | tls_error | ca_missing | http_<code> | not_json | unsigned |
# bad_peer, plus `curl_rc` on every slot a failed curl produced) and NEVER fail
# the hook — the release workflow's `Verify peer deploy completion` owns the verdict.
PEER_MOCK=$(mktemp -d)
create_peer_curl_mock "$PEER_MOCK"
# #14081 PR 2a: the pinned-CA seam. Exported HERE so every peers run below passes
# the CA precheck (including the decoy-secret row). The CA-absent and symlink
# rows point it at a bad path instead of unsetting it: unset falls back to the
# real /etc/soleur/ path, which a developer machine may or may not have.
CA_FIXTURE="$TMP/webhook-tls-ca.pem"
printf '%s\n' '-----BEGIN CERTIFICATE-----' 'U1lOVEhFU0laRUQtVEVTVC1GSVhUVVJFLU5PVC1BLVJFQUwtQ0E=' '-----END CERTIFICATE-----' > "$CA_FIXTURE"
export SOLEUR_WEBHOOK_TLS_CA_FILE="$CA_FIXTURE"
PEER_DIR=$(mktemp -d)
jq -n '[{id:"deploy-status","trigger-rule":{match:{type:"payload-hmac-sha256",secret:"fixture-peer-secret",parameter:{source:"header",name:"X-Signature-256"}}}}]' \
  > "$PEER_DIR/hooks.json"
# A decoy hook first: the secret read must be scoped to id=="deploy-status" (the
# hook being called), never a sibling's.
jq -n '[{id:"deploy","trigger-rule":{match:{type:"payload-hmac-sha256",secret:"decoy-secret",parameter:{source:"header",name:"X-Signature-256"}}}},{id:"deploy-status","trigger-rule":{match:{type:"payload-hmac-sha256",secret:"fixture-peer-secret",parameter:{source:"header",name:"X-Signature-256"}}}}]' \
  > "$PEER_DIR/hooks-decoy.json"

echo '{"exit_code":0,"reason":"ok","tag":"v1.0.0","fanout_peers":"10.9.9.1,10.9.9.2,10.9.9.3,10.9.9.4,10.9.9.5"}' > "$TMP/peers.state"
printf '200' > "$PEER_DIR/10.9.9.1.status"
printf '%s' '{"exit_code":0,"reason":"ok","tag":"v1.0.0","ci_deploy_sha256":"deadbeef01"}' > "$PEER_DIR/10.9.9.1.body"
printf '200' > "$PEER_DIR/10.9.9.2.status"
printf '%s' '{"exit_code":1,"reason":"plugin_seed_copy_failed","tag":"v1.0.0"}' > "$PEER_DIR/10.9.9.2.body"
printf '000' > "$PEER_DIR/10.9.9.3.status"
printf '403' > "$PEER_DIR/10.9.9.4.status"
printf 'Forbidden' > "$PEER_DIR/10.9.9.4.body"
printf '200' > "$PEER_DIR/10.9.9.5.status"
printf 'webhook trigger mismatch' > "$PEER_DIR/10.9.9.5.body"

PEERS_RC=0
PEERS_OUT=$(PATH="$PEER_MOCK:$PATH" MOCK_PEER_DIR="$PEER_DIR" \
  MOCK_PEER_CURL_LOG="$PEER_DIR/curl.log" \
  SOLEUR_HOOKS_JSON="$PEER_DIR/hooks.json" \
  CI_DEPLOY_STATE="$TMP/peers.state" bash "$TARGET") || PEERS_RC=$?

assert "peers: hook still exits 0 with a mixed peer set (fail-open)" "[[ '$PEERS_RC' == '0' ]]"
assert "peers: top-level exit_code preserved (0)" \
  "[[ \$(printf '%s' '$PEERS_OUT' | jq -r .exit_code) == '0' ]]"
assert "peers: peer-ok slot embeds the peer's whole status JSON" \
  "[[ \$(printf '%s' '$PEERS_OUT' | jq -r '.peers[\"10.9.9.1\"].exit_code') == '0' && \$(printf '%s' '$PEERS_OUT' | jq -r '.peers[\"10.9.9.1\"].reason') == 'ok' ]]"
assert "peers: peer-ok slot carries ci_deploy_sha256 (parity read)" \
  "[[ \$(printf '%s' '$PEERS_OUT' | jq -r '.peers[\"10.9.9.1\"].ci_deploy_sha256') == 'deadbeef01' ]]"
assert "peers: a FAILING peer's verdict lands verbatim (plugin_seed_copy_failed)" \
  "[[ \$(printf '%s' '$PEERS_OUT' | jq -r '.peers[\"10.9.9.2\"].exit_code') == '1' && \$(printf '%s' '$PEERS_OUT' | jq -r '.peers[\"10.9.9.2\"].reason') == 'plugin_seed_copy_failed' ]]"
assert "peers: connect failure (000, rc 7) → error=unreachable with curl_rc 7" \
  "[[ \$(printf '%s' '$PEERS_OUT' | jq -c '.peers[\"10.9.9.3\"]') == '{\"error\":\"unreachable\",\"curl_rc\":7}' ]]"
assert "peers: non-200 HTTP → error=http_<code>" \
  "[[ \$(printf '%s' '$PEERS_OUT' | jq -r '.peers[\"10.9.9.4\"].error') == 'http_403' ]]"
assert "peers: 200 with a non-JSON body → error=not_json" \
  "[[ \$(printf '%s' '$PEERS_OUT' | jq -r '.peers[\"10.9.9.5\"].error') == 'not_json' ]]"

# The wire contract: every peer curl is --max-time 3, takes the signature on
# stdin `--config -` (never argv), and signs the EMPTY GET body — the signature
# is hmac-sha256(secret, "") like the workflow's own deploy-status reads.
WANT_SIG=$(printf '' | openssl dgst -sha256 -hmac fixture-peer-secret | sed 's/.*= //')
# NOTE: the SUT's -w $'\n%{http_code}' arg embeds a literal newline, so each ARGV
# record wraps to two log lines — --max-time/--config land on the continuation,
# hence non-anchored greps below.
assert "peers: every peer fetch is bounded (--max-time 3) and stdin-config signed" \
  "[[ \$(grep -c '^ARGV ' '$PEER_DIR/curl.log') == '5' ]] \
   && [[ \$(grep -c -- '--max-time 3 ' '$PEER_DIR/curl.log') == '5' ]] \
   && [[ \$(grep -c -- '--config - ' '$PEER_DIR/curl.log') == '5' ]] \
   && [[ \$(grep -c 'X-Signature-256: sha256=$WANT_SIG' '$PEER_DIR/curl.log') == '5' ]]"
assert "peers: the HMAC signature never rides curl's argv" \
  "! grep -c 'sha256=$WANT_SIG' <(grep '^ARGV ' '$PEER_DIR/curl.log') >/dev/null"

# #14081 PR 2a Guard 1: every peer dial is verified TLS 1.3 on :9443. Asserted on
# the EXECUTED argv the mock recorded (one https://<ip>:9443 URL per fan-out
# peer), not on source text. Non-anchored greps for the same -w wrap reason.
assert "peers: every ARGV record dials https://<ip>:9443/hooks/deploy-status (one per peer)" \
  "( for _ip in 10.9.9.1 10.9.9.2 10.9.9.3 10.9.9.4 10.9.9.5; do \
     [[ \$(grep -cF \"https://\$_ip:9443/hooks/deploy-status\" '$PEER_DIR/curl.log') == '1' ]] || exit 1; \
   done )"
assert "peers: every ARGV record carries --proto =https --proto-redir =https --tlsv1.3 --cacert <fixture>" \
  "[[ \$(grep -cF -- '--proto =https ' '$PEER_DIR/curl.log') == '5' ]] \
   && [[ \$(grep -cF -- '--proto-redir =https ' '$PEER_DIR/curl.log') == '5' ]] \
   && [[ \$(grep -cF -- '--tlsv1.3 ' '$PEER_DIR/curl.log') == '5' ]] \
   && [[ \$(grep -cF -- '--cacert $CA_FIXTURE ' '$PEER_DIR/curl.log') == '5' ]]"
assert "peers: no ARGV record carries http://, :9000, -k or --insecure" \
  "! grep -qF 'http://' '$PEER_DIR/curl.log' && ! grep -qF ':9000' '$PEER_DIR/curl.log' \
   && ! grep -qE -- '(^| )(-k|--insecure)( |\$)' '$PEER_DIR/curl.log'"

# #14081 PR 2a TD-1/SS-3: the WHOLE argv, token by token. The mock wrote each peer's argv NUL-separated to
# curl.log.d/<ip>.argv; it must EQUAL the expected list (only the URL's IP varies, per peer). An added flag anywhere
# (`-s` -> `-sk`, a trailing `--tlsv1.2 --proto =all`) breaks equality, and the forbidden-token scan names it.
_pf_want_argv() {  # _pf_want_argv <ip>: the expected _peer_fetch argv, NUL-terminated
  printf '%s\0' --disable --noproxy '*' -s -w $'\n%{http_code}' --max-time 3 --max-filesize 1048576 \
    --proto '=https' --proto-redir '=https' --tlsv1.3 --cacert "$CA_FIXTURE" --config - "https://$1:9443/hooks/deploy-status"
}
# _argv_forbidden <argv0-file>: prints each forbidden token (empty = clean). -k/--insecure and any short-flag bundle
# carrying k, x or L (-sk, -kL, -x), --proxy/--location/--capath in any spelling, a TLS floor below 1.3, and a
# --proto/--proto-redir whose value is not exactly =https.
_argv_forbidden() {
  local -a t=(); local i
  mapfile -d '' -t t < "$1"
  for i in "${!t[@]}"; do
    case "${t[$i]}" in
      --insecure|--proxy|--proxy=*|--proxy-*|--location|--location-trusted|--capath|--capath=*|--tlsv1|--tlsv1.0|--tlsv1.1|--tlsv1.2|--sslv2|--sslv3|--proto=*|--proto-redir=*|--proto-default*)
        printf '%s ' "${t[$i]}" ;;
      --proto|--proto-redir)
        [[ "${t[$((i + 1))]-}" == "=https" ]] || printf '%s ' "${t[$i]} ${t[$((i + 1))]-}" ;;
    esac
    [[ "${t[$i]}" =~ ^-[A-Za-z]*[kxL][A-Za-z]*$ ]] && printf '%s ' "${t[$i]}"
  done
  return 0
}
_argv_count() {  # _argv_count <argv0-file> <token>: exact-token occurrences
  local -a t=(); local n=0 x
  mapfile -d '' -t t < "$1"
  for x in "${t[@]}"; do [[ "$x" == "$2" ]] && n=$((n + 1)); done
  printf '%s' "$n"
}
PF_EXACT_BAD=""; PF_FORBID=""; PF_ONCE_BAD=""; PF_CFG_BAD=""
for _ip in 10.9.9.1 10.9.9.2 10.9.9.3 10.9.9.4 10.9.9.5; do
  _af="$PEER_DIR/curl.log.d/$_ip.argv"
  if [[ ! -f "$_af" ]] || ! cmp -s "$_af" <(_pf_want_argv "$_ip"); then
    PF_EXACT_BAD+=" $_ip:[$( [[ -f "$_af" ]] && tr '\0\n' ' ~' < "$_af" | cut -c1-240)]"
  fi
  [[ -f "$_af" ]] && _fb="$(_argv_forbidden "$_af")" && [[ -n "$_fb" ]] && PF_FORBID+=" $_ip:[$_fb]"
  for _tok in --proto --proto-redir --tlsv1.3 --cacert; do
    _n="$( [[ -f "$_af" ]] && _argv_count "$_af" "$_tok" || printf 0)"
    [[ "$_n" == 1 ]] || PF_ONCE_BAD+=" $_ip:$_tok=$_n"
  done
  # The stdin --config channel byte-for-byte: ONE header line and nothing else (no `insecure`, no proxy, no cacert).
  _cf="$PEER_DIR/curl.log.d/$_ip.cfg"
  if [[ ! -f "$_cf" ]] || ! cmp -s "$_cf" <(printf 'header = "X-Signature-256: sha256=%s"\n' "$WANT_SIG") \
     || grep -qiE '(^|[[:space:]-])(insecure|proxy|capath|cacert|location)' "$_cf"; then
    PF_CFG_BAD+=" $_ip:[$( [[ -f "$_cf" ]] && tr '\n' '~' < "$_cf" | cut -c1-160)]"
  fi
done
assert "peers: every peer's argv EQUALS the pinned list (--disable --noproxy * -s -w ... --max-time 3 --max-filesize 1048576 --proto =https --proto-redir =https --tlsv1.3 --cacert <fixture> --config - <url>)${PF_EXACT_BAD:+ — got$PF_EXACT_BAD}" \
  "[[ -z \"\$PF_EXACT_BAD\" ]]"
assert "peers: no argv token is -k/--insecure, a k/x/L short-flag bundle, --proxy/-x, -L/--location, --capath, a sub-1.3 TLS flag or a non-=https --proto${PF_FORBID:+ — got$PF_FORBID}" \
  "[[ -z \"\$PF_FORBID\" ]]"
assert "peers: --proto, --proto-redir, --tlsv1.3 and --cacert each occur EXACTLY once per argv${PF_ONCE_BAD:+ — got$PF_ONCE_BAD}" \
  "[[ -z \"\$PF_ONCE_BAD\" ]]"
assert "peers: the stdin --config is exactly one X-Signature-256 header line (no insecure/proxy/capath/cacert/location line)${PF_CFG_BAD:+ — got$PF_CFG_BAD}" \
  "[[ -z \"\$PF_CFG_BAD\" ]]"
# Self-check of the scanner: a known-bad argv must be flagged, or a scanner that matches nothing would pass vacuously.
printf '%s\0' --disable -sk --proto =all --tlsv1.2 -x http://p:1 -L --capath /x --proxy http://p > "$PEER_DIR/bad.argv0"
assert "peers: the forbidden-token scanner flags a planted bad argv (-sk, --proto =all, --tlsv1.2, -x, -L, --capath, --proxy)" \
  "[[ \"\$(_argv_forbidden '$PEER_DIR/bad.argv0')\" == '-sk --proto =all --tlsv1.2 -x -L --capath --proxy ' ]]"
# Census (as ci-deploy test-06 (h)): exactly one peer-status dial site on
# non-comment lines, and no plaintext :9000 hook URL anywhere outside a comment —
# a second dial site added beside the _peer_fetch chokepoint goes red here.
assert "peers: census — exactly one https://\${p}:9443 deploy-status dial site, no :9000/hooks on non-comment lines" \
  "[[ \$(grep -cE '^[^#]*\"https://\\\$\\{p\\}:9443/hooks/deploy-status\"' '$TARGET') == '1' ]] \
   && ! grep -nE '^[^#]*:9000/hooks' '$TARGET' >/dev/null"

# Decoy-secret scoping: the secret must come from the deploy-status hook's own
# trigger-rule — a reader scoped to deploy-peer (fan_out_to_peers' id) would
# sign with the WRONG key here because this fixture only carries deploy-status.
rm -rf "$PEER_DIR/curl.log" "$PEER_DIR/curl.log.d"
PEERS_DECOY=$(PATH="$PEER_MOCK:$PATH" MOCK_PEER_DIR="$PEER_DIR" \
  MOCK_PEER_CURL_LOG="$PEER_DIR/curl.log" \
  SOLEUR_HOOKS_JSON="$PEER_DIR/hooks-decoy.json" \
  CI_DEPLOY_STATE="$TMP/peers.state" bash "$TARGET")
assert "peers: the signature is the deploy-status hook secret, not a decoy hook's" \
  "[[ \$(grep -c 'X-Signature-256: sha256=$WANT_SIG' '$PEER_DIR/curl.log') == '5' ]] \
   && [[ \$(printf '%s' '$PEERS_DECOY' | jq -r '.peers[\"10.9.9.1\"].reason') == 'ok' ]]"

# Absent fanout_peers → NO peers key at all (an absent key distinguishes a
# deploy-peer-received/stale-script host from one whose deploy fanned out).
NOPEERS_OUT=$(CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "peers: absent fanout_peers emits NO peers key (merge inert)" \
  "printf '%s' '$NOPEERS_OUT' | jq -e 'has(\"peers\") | not' >/dev/null"

# ...and no peers key means no peer curl fires at all.
rm -rf "$PEER_DIR/curl.log" "$PEER_DIR/curl.log.d"
NOPEERS_MOCKED=$(PATH="$PEER_MOCK:$PATH" MOCK_PEER_DIR="$PEER_DIR" \
  MOCK_PEER_CURL_LOG="$PEER_DIR/curl.log" \
  SOLEUR_HOOKS_JSON="$PEER_DIR/hooks.json" \
  CI_DEPLOY_STATE="$TMP/ok.state" bash "$TARGET")
assert "peers: absent fanout_peers never issues a peer curl" \
  "[[ ! -s '$PEER_DIR/curl.log' ]] && printf '%s' '$NOPEERS_MOCKED' | jq -e 'has(\"peers\") | not' >/dev/null"

# No signing secret (missing/unreadable hooks.json) → per-peer error slots,
# still fail-open, never a non-200.
PEERS_NOSEC=$(PATH="$PEER_MOCK:$PATH" MOCK_PEER_DIR="$PEER_DIR" \
  SOLEUR_HOOKS_JSON="$PEER_DIR/no-such-hooks.json" \
  CI_DEPLOY_STATE="$TMP/peers.state" bash "$TARGET")
assert "peers: an unreadable hooks.json fills every slot with a discriminating error" \
  "[[ \$(printf '%s' '$PEERS_NOSEC' | jq -r '.peers[\"10.9.9.1\"].error') != '' && \$(printf '%s' '$PEERS_NOSEC' | jq -r '.peers[\"10.9.9.1\"].error') != 'null' ]] \
   && [[ \$(printf '%s' '$PEERS_NOSEC' | jq -r '.exit_code') == '0' ]]"

# --- #14081 PR 2a Guard 2: the rc-first slot taxonomy ---------------------------
# Table-driven over the same ten tls_error rcs and four unreachable controls as
# ci-deploy test-06 (f). Every peer is a distinct fan-out token and TEN carry a
# tls_error rc, so an arm that matches only the first member goes red on the
# second. The mock prints `000` and exits with the rc; each slot also carries
# "curl_rc":<rc>. Two code+rc combinations ride the same run: a 200 status line
# with rc 63 (over --max-filesize; the body of a failed transfer is never
# trusted, even a well-formed object) is not_json, and a 502 with rc 56 is
# http_502 — the class is http whenever a status line arrived.
TLS_RCS=(35 51 58 59 60 66 77 83 90 91)
UNR_RCS=(56 28 7 6)
declare -A RC_IP=() RC_WANT=()
_n=6
for _rc in "${TLS_RCS[@]}" "${UNR_RCS[@]}"; do
  RC_IP[$_rc]="10.9.9.$_n"
  printf '000' > "$PEER_DIR/10.9.9.$_n.status"
  printf '%s' "$_rc" > "$PEER_DIR/10.9.9.$_n.rc"
  _n=$((_n + 1))
done
for _rc in "${TLS_RCS[@]}"; do RC_WANT[$_rc]="tls_error"; done
for _rc in "${UNR_RCS[@]}"; do RC_WANT[$_rc]="unreachable"; done
printf '200' > "$PEER_DIR/10.9.9.20.status"
printf '%s' '{"exit_code":0,"reason":"ok","tag":"v1.0.0"}' > "$PEER_DIR/10.9.9.20.body"
printf '63' > "$PEER_DIR/10.9.9.20.rc"
printf '502' > "$PEER_DIR/10.9.9.21.status"
printf 'Bad Gateway' > "$PEER_DIR/10.9.9.21.body"
printf '56' > "$PEER_DIR/10.9.9.21.rc"
_rc_peers="$(printf '10.9.9.%s,' $(seq 6 21))"
printf '{"exit_code":0,"reason":"ok","tag":"v1.0.0","fanout_peers":"%s"}\n' "${_rc_peers%,}" > "$TMP/peers-rc.state"
rm -rf "$PEER_DIR/curl.log" "$PEER_DIR/curl.log.d"
PEERS_RC_RC=0
PEERS_RC_OUT=$(PATH="$PEER_MOCK:$PATH" MOCK_PEER_DIR="$PEER_DIR" \
  MOCK_PEER_CURL_LOG="$PEER_DIR/curl.log" \
  SOLEUR_HOOKS_JSON="$PEER_DIR/hooks.json" \
  CI_DEPLOY_STATE="$TMP/peers-rc.state" bash "$TARGET") || PEERS_RC_RC=$?
for _rc in "${TLS_RCS[@]}" "${UNR_RCS[@]}"; do
  assert "peers: 000 with curl rc $_rc (${RC_IP[$_rc]}) → {\"error\":\"${RC_WANT[$_rc]}\",\"curl_rc\":$_rc}" \
    "[[ '$PEERS_RC_RC' == '0' ]] && [[ \$(printf '%s' '$PEERS_RC_OUT' | jq -c '.peers[\"${RC_IP[$_rc]}\"]') == '{\"error\":\"${RC_WANT[$_rc]}\",\"curl_rc\":$_rc}' ]]"
done
assert "peers: 200 with curl rc 63 → {\"error\":\"not_json\",\"curl_rc\":63} (rc first; a failed transfer's body is never trusted)" \
  "[[ \$(printf '%s' '$PEERS_RC_OUT' | jq -c '.peers[\"10.9.9.20\"]') == '{\"error\":\"not_json\",\"curl_rc\":63}' ]]"
assert "peers: 502 with curl rc 56 → {\"error\":\"http_502\",\"curl_rc\":56} (a status line arrived)" \
  "[[ \$(printf '%s' '$PEERS_RC_OUT' | jq -c '.peers[\"10.9.9.21\"]') == '{\"error\":\"http_502\",\"curl_rc\":56}' ]]"

# Literal parity (R6): the tls_error rc set is ONE list in two scripts. Extract
# the numeric case pattern that opens with the set's first member (`35|`) from
# the NON-comment lines of both (ci-deploy.sh carries an unrelated
# `124|125|...` timeout-rc pattern, hence the anchor), and require exactly one
# per script and byte-identical text, so dropping an rc from one script's list
# alone goes red here (and dropping 35 empties that script's extraction).
_tls_rc_pattern() {
  grep -vE '^[[:space:]]*#' "$1" | grep -oE '(^|[^0-9|])35(\|[0-9]+)+\)' | sed -E 's/^[^0-9]*//; s/\)$//' || true
}
CDS_RC_PAT="$(_tls_rc_pattern "$TARGET")"
CID_RC_PAT="$(_tls_rc_pattern "$SCRIPT_DIR/ci-deploy.sh")"
assert "peers: tls_error rc set is literally identical in cat-deploy-state.sh and ci-deploy.sh (cds='$CDS_RC_PAT' ci='$CID_RC_PAT')" \
  "[[ -n '$CDS_RC_PAT' && '$CDS_RC_PAT' != *\$'\\n'* && '$CDS_RC_PAT' == '$CID_RC_PAT' ]]"

# --- #14081 PR 2a: the CA precheck (ca_missing) --------------------------------
# A PATH-shim python3 records any call: with the CA unusable, peers_json must
# return before the hooks.json secret read and the HMAC child (CTO F2), so the
# shim log stays empty. Positive control first: with the CA present the same
# shim DOES record the HMAC call (the shim is on the path the SUT resolves).
PY_SHIM="$TMP/py-shim"
mkdir -p "$PY_SHIM"
cat > "$PY_SHIM/python3" << 'MOCK'
#!/usr/bin/env bash
printf 'CALL %s\n' "$*" >> "${MOCK_PY_LOG:?}"
exit 1
MOCK
chmod +x "$PY_SHIM/python3"
# The secret read is a jq call naming hooks.json: a PATH-shim jq (delegating to the real one) logs every call whose
# argv carries the watched hooks.json path, so "the secret was never read" is a measured zero, not an inference.
REAL_JQ="$(command -v jq)"
cat > "$PY_SHIM/jq" << MOCK
#!/usr/bin/env bash
for _a in "\$@"; do
  if [[ -n "\${MOCK_HOOKS_WATCH:-}" && "\$_a" == "\$MOCK_HOOKS_WATCH" ]]; then printf 'READ\n' >> "\${MOCK_JQ_LOG:?}"; fi
done
exec "$REAL_JQ" "\$@"
MOCK
chmod +x "$PY_SHIM/jq"
# _ca_run <ca-path|<unset>> <hooks.json> <state>: prints the hook's JSON; logs to $PEER_DIR/{curl,py,jq}.log.
# `<unset>` removes SOLEUR_WEBHOOK_TLS_CA_FILE from the environment, so the script's own default path applies.
_ca_run() {
  rm -rf "$PEER_DIR/curl.log" "$PEER_DIR/curl.log.d" "$PEER_DIR/py.log" "$PEER_DIR/jq.log"
  local -a _ca_env=("SOLEUR_WEBHOOK_TLS_CA_FILE=$1")
  [[ "$1" != "<unset>" ]] || _ca_env=(-u SOLEUR_WEBHOOK_TLS_CA_FILE)
  env "${_ca_env[@]}" PATH="$PY_SHIM:$PEER_MOCK:$PATH" MOCK_PEER_DIR="$PEER_DIR" MOCK_PY_LOG="$PEER_DIR/py.log" \
    MOCK_PEER_CURL_LOG="$PEER_DIR/curl.log" MOCK_HOOKS_WATCH="$2" MOCK_JQ_LOG="$PEER_DIR/jq.log" \
    SOLEUR_HOOKS_JSON="$2" CI_DEPLOY_STATE="$3" bash "$TARGET"
}
_ca_run "$CA_FIXTURE" "$PEER_DIR/hooks.json" "$TMP/peers.state" > /dev/null || true
assert "peers: positive control — the python3 shim records the HMAC call when the CA is present" \
  "[[ -s '$PEER_DIR/py.log' ]]"
assert "peers: positive control — the jq shim records the hooks.json secret read when the CA is present" \
  "[[ -s '$PEER_DIR/jq.log' ]]"

CA_ABSENT_RC=0
CA_ABSENT_OUT=$(_ca_run "$TMP/no-such-webhook-tls-ca.pem" "$PEER_DIR/hooks.json" "$TMP/peers.state") || CA_ABSENT_RC=$?
assert "peers: CA path absent → hook exits 0 and every slot is exactly {\"error\":\"ca_missing\"}" \
  "[[ '$CA_ABSENT_RC' == '0' ]] && [[ \$(printf '%s' '$CA_ABSENT_OUT' | jq -c '[.peers | to_entries[] | .value] | unique') == '[{\"error\":\"ca_missing\"}]' ]] \
   && [[ \$(printf '%s' '$CA_ABSENT_OUT' | jq -r '.peers | length') == '5' ]]"
assert "peers: CA path absent → no peer curl, no hooks.json secret read and no python3 (secret/HMAC never computed)" \
  "[[ ! -s '$PEER_DIR/curl.log' && ! -s '$PEER_DIR/jq.log' && ! -s '$PEER_DIR/py.log' ]]"

ln -s "$CA_FIXTURE" "$TMP/webhook-tls-ca-link.pem"
CA_LINK_RC=0
CA_LINK_OUT=$(_ca_run "$TMP/webhook-tls-ca-link.pem" "$PEER_DIR/hooks.json" "$TMP/peers.state") || CA_LINK_RC=$?
assert "peers: CA path is a symlink → hook exits 0 and every slot is exactly {\"error\":\"ca_missing\"}" \
  "[[ '$CA_LINK_RC' == '0' ]] && [[ \$(printf '%s' '$CA_LINK_OUT' | jq -c '[.peers | to_entries[] | .value] | unique') == '[{\"error\":\"ca_missing\"}]' ]] \
   && [[ \$(printf '%s' '$CA_LINK_OUT' | jq -r '.peers | length') == '5' ]]"
assert "peers: CA path is a symlink → no peer curl, no hooks.json secret read and no python3" \
  "[[ ! -s '$PEER_DIR/curl.log' && ! -s '$PEER_DIR/jq.log' && ! -s '$PEER_DIR/py.log' ]]"

# TD-4: a DIRECTORY at the CA path and a mode-000 CA file are ca_missing too (the -f and -r arms). Root reads any
# mode, so the mode-000 row is skipped (and says so) when running as uid 0.
ROOT_SKIPS=0
mkdir -p "$TMP/webhook-tls-ca-dir.pem"
cp "$CA_FIXTURE" "$TMP/webhook-tls-ca-000.pem"; chmod 000 "$TMP/webhook-tls-ca-000.pem"
for _case in "directory|$TMP/webhook-tls-ca-dir.pem" "mode-000|$TMP/webhook-tls-ca-000.pem"; do
  IFS='|' read -r _label _ca <<< "$_case"
  if [[ "$_label" == mode-000 && "$(id -u)" -eq 0 ]]; then
    echo "  SKIP: peers: CA path $_label (running as root, which reads any mode)"
    ROOT_SKIPS=$((ROOT_SKIPS + 1))
    continue
  fi
  _cr_rc=0
  _cr_out=$(_ca_run "$_ca" "$PEER_DIR/hooks.json" "$TMP/peers.state") || _cr_rc=$?
  assert "peers: CA path is $_label → hook exits 0, all 5 slots exactly {\"error\":\"ca_missing\"}, no peer curl, no secret read, no python3" \
    "[[ '$_cr_rc' == '0' ]] && [[ \$(printf '%s' '$_cr_out' | jq -c '[.peers | to_entries[] | .value] | unique') == '[{\"error\":\"ca_missing\"}]' ]] \
     && [[ \$(printf '%s' '$_cr_out' | jq -r '.peers | length') == '5' ]] \
     && [[ ! -s '$PEER_DIR/curl.log' && ! -s '$PEER_DIR/jq.log' && ! -s '$PEER_DIR/py.log' ]]"
done
chmod 600 "$TMP/webhook-tls-ca-000.pem"

# TD-2: the DEFAULT CA path. Every row above exports SOLEUR_WEBHOOK_TLS_CA_FILE, so a typo in either script's
# `${SOLEUR_WEBHOOK_TLS_CA_FILE:-<default>}` would pass them all. Read the default off the NON-comment lines of both
# dialers and the path the installer writes off the installer source (soleur-host-bootstrap.sh's `install ...
# "$WTLS_CA_NORM" <path>` and its activate helper's SOLEUR_WTLS_CA_FILE default; soleur-webhook-tls.sh's
# WEBHOOK_TLS_CA_FILE default): all five must be one absolute path.
_ca_default() {  # _ca_default <file> <var>: every distinct ${<var>:-<default>} default on non-comment lines
  grep -vE '^[[:space:]]*#' "$1" | grep -oE "[$][{]$2:-[^}]+[}]" | sed -E "s/^[$][{]$2:-//; s/[}]\$//" | sort -u || true
}
CA_DEF_CDS="$(_ca_default "$TARGET" SOLEUR_WEBHOOK_TLS_CA_FILE)"
CA_DEF_CID="$(_ca_default "$SCRIPT_DIR/ci-deploy.sh" SOLEUR_WEBHOOK_TLS_CA_FILE)"
CA_DEF_WTLS="$(_ca_default "$SCRIPT_DIR/soleur-webhook-tls.sh" WEBHOOK_TLS_CA_FILE)"
CA_DEF_ACT="$(_ca_default "$SCRIPT_DIR/soleur-host-bootstrap.sh" SOLEUR_WTLS_CA_FILE)"
CA_DEF_INST="$(grep -vE '^[[:space:]]*#' "$SCRIPT_DIR/soleur-host-bootstrap.sh" | grep -oE 'install -D [^;|&]*"[$]WTLS_CA_NORM" [^[:space:];]+' | awk '{print $NF}' | sort -u || true)"
assert "peers: the default CA path is ONE absolute path in cat-deploy-state.sh, ci-deploy.sh and the installer (cds='$CA_DEF_CDS' ci='$CA_DEF_CID' install='$CA_DEF_INST' activate='$CA_DEF_ACT' health='$CA_DEF_WTLS')" \
  "[[ '$CA_DEF_INST' == /* && '$CA_DEF_INST' != *\$'\\n'* && '$CA_DEF_CDS' == '$CA_DEF_INST' && '$CA_DEF_CID' == '$CA_DEF_INST' \
     && '$CA_DEF_ACT' == '$CA_DEF_INST' && '$CA_DEF_WTLS' == '$CA_DEF_INST' ]]"

# ...and the default is what an UNSET variable reaches: the installer path does not exist on a test host, so every
# slot is ca_missing with no curl, no secret read and no python3 (a host that has the file is not a test host).
CA_UNSET_RC=0
CA_UNSET_OUT=$(_ca_run "<unset>" "$PEER_DIR/hooks.json" "$TMP/peers.state") || CA_UNSET_RC=$?
assert "peers: SOLEUR_WEBHOOK_TLS_CA_FILE unset → the default path ('$CA_DEF_CDS', absent here) is used: all 5 slots ca_missing, no curl, no secret read, no python3" \
  "[[ -n '$CA_DEF_CDS' && ! -e '$CA_DEF_CDS' && '$CA_UNSET_RC' == '0' ]] \
   && [[ \$(printf '%s' '$CA_UNSET_OUT' | jq -c '[.peers | to_entries[] | .value] | unique') == '[{\"error\":\"ca_missing\"}]' ]] \
   && [[ \$(printf '%s' '$CA_UNSET_OUT' | jq -r '.peers | length') == '5' ]] \
   && [[ ! -s '$PEER_DIR/curl.log' && ! -s '$PEER_DIR/jq.log' && ! -s '$PEER_DIR/py.log' ]]"

# CQA-4: the CA precheck PREDICATE is the same in both dialers (regular file, readable, not a symlink). ci-deploy.sh
# writes the refusal form (`! -f || ! -r || -L`), cat-deploy-state.sh the acceptance form (`-f && -r && ! -L`), so
# the row extracts each `[[ ... -L "$ca_file" ]]` test from the non-comment lines, requires -f, -r and -L once each,
# and EVALUATES both over the same fixtures: refusal must be the exact negation of acceptance on every one.
_ca_pred() {
  grep -vE '^[[:space:]]*#' "$1" | grep -oE '\[\[ [^]]*-L "[$]ca_file" \]\]' || true
}
CA_PRED_CID="$(_ca_pred "$SCRIPT_DIR/ci-deploy.sh")"
CA_PRED_CDS="$(_ca_pred "$TARGET")"
_ca_pred_ops() { local o n; for o in -f -r -L; do n="$(grep -oE -- "(^| )$o \"[$]ca_file\"" <<< "$1" | wc -l)"; [[ "$n" == 1 ]] || return 1; done; }
CA_PRED_BAD=""
if [[ -z "$CA_PRED_CID" || -z "$CA_PRED_CDS" || "$CA_PRED_CID" == *$'\n'* || "$CA_PRED_CDS" == *$'\n'* ]] \
   || ! _ca_pred_ops "$CA_PRED_CID" || ! _ca_pred_ops "$CA_PRED_CDS"; then
  CA_PRED_BAD="extraction"
else
  for _case in "1|$CA_FIXTURE" "0|$TMP/no-such-webhook-tls-ca.pem" "0|$TMP/webhook-tls-ca-link.pem" "0|$TMP/webhook-tls-ca-dir.pem" "0|$TMP/webhook-tls-ca-000.pem"; do
    IFS='|' read -r _want ca_file <<< "$_case"
    [[ "$(id -u)" -eq 0 && "$ca_file" == *-000.pem ]] && continue
    [[ "$ca_file" != *-000.pem ]] || chmod 000 "$ca_file"
    _refuse=0; _accept=0
    eval "$CA_PRED_CID" && _refuse=1
    eval "$CA_PRED_CDS" && _accept=1
    [[ "$ca_file" != *-000.pem ]] || chmod 600 "$ca_file"
    [[ "$_accept" == "$_want" && "$_refuse" == "$((1 - _want))" ]] || CA_PRED_BAD+=" ${ca_file##*/}:accept=$_accept,refuse=$_refuse"
  done
  unset ca_file
fi
assert "peers: the CA precheck predicate is the same in both dialers (-f, -r, not -L; ci refusal == NOT cds acceptance on regular/absent/symlink/dir/mode-000)${CA_PRED_BAD:+ — got $CA_PRED_BAD}" \
  "[[ -z \"\$CA_PRED_BAD\" ]]"

# Precedence: bad_peer, then ca_missing, then unsigned. A non-peer token keeps
# bad_peer with the CA absent; with the CA AND hooks.json both absent the
# signable token reads ca_missing, not unsigned.
printf '%s\n' '{"exit_code":0,"reason":"ok","tag":"v1.0.0","fanout_peers":"10.9.9.1,not-a-peer"}' > "$TMP/peers-prec.state"
CA_PREC_OUT=$(_ca_run "$TMP/no-such-webhook-tls-ca.pem" "$PEER_DIR/no-such-hooks.json" "$TMP/peers-prec.state") || true
assert "peers: precedence — a bad_peer token with the CA absent stays bad_peer" \
  "[[ \$(printf '%s' '$CA_PREC_OUT' | jq -c '.peers[\"not-a-peer\"]') == '{\"error\":\"bad_peer\"}' ]]"
assert "peers: precedence — CA absent AND hooks.json absent → ca_missing, not unsigned (and no curl)" \
  "[[ \$(printf '%s' '$CA_PREC_OUT' | jq -c '.peers[\"10.9.9.1\"]') == '{\"error\":\"ca_missing\"}' && ! -s '$PEER_DIR/curl.log' ]]"

# S7: an HTTP 200 with an EMPTY body and curl rc 0 is not_json (jq prints nothing on empty input and still exits 0,
# so without the empty-output guard the slot would be an empty string and drop out of the merge).
printf '200' > "$PEER_DIR/10.9.9.22.status"
: > "$PEER_DIR/10.9.9.22.body"
printf '%s\n' '{"exit_code":0,"reason":"ok","tag":"v1.0.0","fanout_peers":"10.9.9.22"}' > "$TMP/peers-empty.state"
PEERS_EMPTY_RC=0
rm -rf "$PEER_DIR/curl.log" "$PEER_DIR/curl.log.d"
PEERS_EMPTY_OUT=$(PATH="$PEER_MOCK:$PATH" MOCK_PEER_DIR="$PEER_DIR" MOCK_PEER_CURL_LOG="$PEER_DIR/curl.log" \
  SOLEUR_HOOKS_JSON="$PEER_DIR/hooks.json" CI_DEPLOY_STATE="$TMP/peers-empty.state" bash "$TARGET") || PEERS_EMPTY_RC=$?
assert "peers: 200 with an empty body and curl rc 0 → exactly {\"error\":\"not_json\"} (one curl ran)" \
  "[[ '$PEERS_EMPTY_RC' == '0' ]] && [[ \$(printf '%s' '$PEERS_EMPTY_OUT' | jq -c '.peers[\"10.9.9.22\"]') == '{\"error\":\"not_json\"}' ]] \
   && [[ \$(grep -c '^ARGV ' '$PEER_DIR/curl.log') == '1' ]]"

rm -rf "$PEER_MOCK" "$PEER_DIR"

echo ""
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="
# Assertion floor (literal, read straight off the counter, derived from a green run): a suite that silently stops reaching its
# assertions (an early return, a swallowed extraction failure, an emptied loop) must not pass on the strength of the few that ran.
# #10934 review round 2: 151 -> 167, the measured total of the green run (165 before this round, +2 rows: inngest_link_selfgate_phase passes through / is absent).
# #14081 PR 2a: 167 -> 195, the measured total of the green run (+28 rows): 3 ARGV pins (https://<ip>:9443 per peer; --proto/--proto-redir/--tlsv1.3/--cacert; no http:// / :9000 / -k) + 1 census
# + 14 rc-table slots (10 tls_error + 4 unreachable) + 1 200/rc-63 not_json + 1 502/rc-56 http_502 + 1 rc-set literal parity + 1 python3-shim positive control
# + 2 CA-absent (slots+rc 0; no curl/no python3) + 2 CA-symlink (same) + 2 precedence (bad_peer kept; ca_missing over unsigned). The rc-7 unreachable row was tightened in place (+0).
# #14081 PR 2a review fix round: 195 -> 207, the measured total of the green run (+12 rows): 4 whole-argv rows (exact
# argv equality per peer; forbidden-token scan; --proto/--proto-redir/--tlsv1.3/--cacert exactly once; exact stdin
# config) + 1 scanner self-check + 1 jq secret-read positive control + 2 TD-4 ca_missing (directory, mode 000; the
# mode-000 row SKIPs as root) + 1 default-CA-path parity with the installer + 1 unset-variable ca_missing + 1 CA
# predicate parity + 1 S7 empty-body not_json. The two CA-absent/symlink "no curl" rows now also check the secret read (+0).
# A root run skips exactly the mode-000 row (ROOT_SKIPS), so the floor drops by the rows it SKIPPED, never more.
MIN_ASSERTIONS=$((207 - ROOT_SKIPS))
if (( TOTAL < MIN_ASSERTIONS )); then
  printf 'FAIL: only %d assertions ran (floor %d)\n' "$TOTAL" "$MIN_ASSERTIONS"
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
