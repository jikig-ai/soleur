# shellcheck shell=bash
set -euo pipefail
echo "--- #10453: deploy-time SDK Bash smoke (report-only dark-launch, canary container only) ---"

# run_sbs_deploy [extra_env]: one web-platform deploy with every observation channel pinned under a fresh mktemp dir created
# INSIDE the function (so every artifact path is provably absolute for the fixture-relative ratchet). The dir is reported on the
# LAST stdout line as `SBS_ARTIFACT_DIR=<path>`. extra_env is eval'd inside the subshell AFTER the defaults (so a row can re-pin
# SDK_BASH_SMOKE_STATE_FILE for multi-run soak rows or arm MOCK_SMOKE_*). The SENTRY_* triple is armed so the page arm is reachable.
run_sbs_deploy() {
  local extra_env="${1:-}"
  local d src
  d=$(mktemp -d)
  (
    export SDK_BASH_SMOKE_STATE_FILE="$d/sb-state.json"
    export MOCK_SMOKE_LOG="$d/smoke-argv.log"; : > "$d/smoke-argv.log"
    export MOCK_EXEC_ALL_LOG="$d/exec-all.log"; : > "$d/exec-all.log"
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"; : > "$d/logger.txt"
    export MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"; : > "$d/sentry.txt"
    export MOCK_CANARY_DIAG_LOG="$d/diag.log"; : > "$d/diag.log"
    export SENTRY_INGEST_DOMAIN="sentry.invalid" SENTRY_PROJECT_ID="1" SENTRY_PUBLIC_KEY="sbs-mock-key"
    eval "$extra_env"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && src=0 || src=$?
  printf 'SBS_ARTIFACT_DIR=%s\n' "$d"
  return "$src"
}

# sbs_check <id> <description> <0|1 condition-rc> [detail]: one counted row.
sbs_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$3" == "0" ]]; then PASS=$((PASS + 1)); echo "  PASS: $1 $2"
  else FAIL=$((FAIL + 1)); echo "  FAIL: $1 $2"; [[ -n "${4:-}" ]] && printf '        %s\n' "$4"; fi
  return 0
}
sbs_dir() { printf '%s\n' "$1" | sed -n 's/^SBS_ARTIFACT_DIR=//p' | tail -1; }
sbs_jq() { jq -r "$2" "$1" 2>/dev/null || echo "<unreadable>"; }
# Count the Sentry events in a capture file (a stream of pretty-printed JSON objects) matching a jq select expression.
sbs_sentry_events() { jq -s "[.[] | select($2)] | length" "$1" 2>/dev/null || echo "<unreadable>"; }
# Count lines of a file matching a fixed string (0 when the file is empty).
sbs_count() { local n; n=$({ grep -cF -- "$2" "$1" 2>/dev/null || true; }); printf '%s' "${n:-0}"; }

# sbs_gate_setup: the two copies of ci-deploy.sh that the gate rows run, one per value of SDK_BASH_GATE_ARMED, and the probe line of a
# bypassed shim. It fills the caller's locals gate_dir, disarmed, armed and bypass_line; the caller removes gate_dir.
sbs_gate_setup() {
  local gate_value
  gate_dir=$(mktemp -d)
  assert_fixture_dir "$gate_dir"
  for gate_value in 0 1; do
    mkdir "$gate_dir/$gate_value"
    cp "$(dirname "$DEPLOY_SCRIPT")/sdk-bash-verdict.sh" "$gate_dir/$gate_value/sdk-bash-verdict.sh"
    sed -E "s/^(readonly SDK_BASH_GATE_ARMED=)[01]\$/\\1$gate_value/" "$DEPLOY_SCRIPT" > "$gate_dir/$gate_value/ci-deploy.sh"
  done
  disarmed="DEPLOY_SCRIPT='$gate_dir/0/ci-deploy.sh'"
  armed="DEPLOY_SCRIPT='$gate_dir/1/ci-deploy.sh'"
  bypass_line='SDK_BASH_RESULT {"verdict":"sdk_bash_smoke_failed","reason":"shim_bypassed userns_denied=0 proc_pid_count=7","coverage":"replay_only"}'
}
