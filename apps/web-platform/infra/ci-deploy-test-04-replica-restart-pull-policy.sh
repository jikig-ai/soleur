# shellcheck shell=bash
set -euo pipefail
echo "--- ADR-027 pre-run single-replica assertion ---"

assert_adr027_pre_run_assertion() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="trace"
    export MOCK_DOCKER_PS_PROD_RUNNING=1
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # Three invariants must hold:
  # 1. Exit non-zero (assertion fired).
  # 2. Output names ADR-027 (operator can grep the doc).
  # 3. The production docker-run trace must NOT appear after the assertion —
  #    without this, a regression that fired the assertion but still ran the
  #    `docker run -d --name soleur-web-platform` would pass invariants 1&2
  #    while corrupting the deploy. The canary trace uses a -canary suffix and
  #    is permitted; the bare prod-name run is what we forbid.
  local prod_run_lines
  prod_run_lines=$(
    printf '%s\n' "$output" \
      | awk '/ADR-027/{found=1} found' \
      | grep -E 'DOCKER_TRACE:run' \
      | grep -vE -- '-canary' \
      || true
  )

  if [[ "$actual_exit" -ne 0 ]] \
    && printf '%s\n' "$output" | grep -cF "ADR-027" >/dev/null \
    && [[ -z "$prod_run_lines" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: leftover soleur-web-platform aborts deploy with ADR-027 message (no prod docker-run after abort)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: leftover soleur-web-platform aborts deploy with ADR-027 message"
    echo "        expected: non-zero exit AND output contains 'ADR-027' AND no prod 'docker run' after abort"
    echo "        actual exit: $actual_exit"
    echo "        prod_run_after_abort: $prod_run_lines"
    echo "        output: $output"
  fi
}

assert_adr027_pre_run_assertion

# SIGTERM trap (#3704). The trap pattern in ci-deploy.sh writes terminal
# state (exit_code=124 reason=timeout) when SIGTERM is delivered to the
# script's bash AND bash can run the trap. The latter holds when bash is
# between commands, in `wait`, or in shell logic — NOT during a hung
# foreground command (bash queues the trap until the foreground command
# returns). For the hung-foreground case, the wall-clock fallback is
# ci-deploy-wrapper.sh's `--kill-after=20s`, which sends SIGKILL after the
# 20s grace; the bash dies, no trap fires, the state stays at "running"
# until the workflow's pre-rerun probe sees `elapsed > 900s` and falls
# through (degraded-permissive). This is documented in the plan's Risks
# section.
#
# Two assertions:
#   1. STATIC: ci-deploy.sh has `set -m` AND the canonical TERM/INT trap.
#   2. RUNTIME: the trap pattern, exercised in an isolated reproduction
#      (bash script in `sleep & wait $!`), writes the expected state file
#      and exits 124. Covers the trap's correctness contract without
#      depending on ci-deploy.sh's specific code path.
echo ""
echo "--- SIGTERM trap (#3704) ---"

assert_ci_deploy_has_trap_installed() {
  TOTAL=$((TOTAL + 1))
  local found_set_m found_trap
  found_set_m=$(grep -cE '^set -m\b' "$DEPLOY_SCRIPT" || true)
  # Canonical trap shape: final_write_state 124 "timeout" followed by
  # pkill -P $$ and exit 124, bound to TERM/INT. We don't pin every
  # token (set -m vs trap order can shift), just the load-bearing parts.
  found_trap=$(grep -cE 'trap .*final_write_state 124 "timeout".*pkill -TERM -P .*TERM INT' "$DEPLOY_SCRIPT" || true)
  if [[ "$found_set_m" -ge 1 ]] && [[ "$found_trap" -ge 1 ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: ci-deploy.sh has 'set -m' and the canonical TERM/INT trap installed"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: trap-install static check (set -m matches: $found_set_m, trap matches: $found_trap)"
  fi
}

assert_ci_deploy_has_trap_installed

assert_trap_writes_timeout_state_in_isolation() {
  TOTAL=$((TOTAL + 1))
  local verdict
  verdict=$(
    set +e
    local mock_dir state_file repro pid i
    mock_dir=$(mktemp -d)
    state_file="$mock_dir/state"
    repro="$mock_dir/repro.sh"

    # Minimal reproduction of ci-deploy.sh's trap setup. Uses `sleep & wait`
    # so the TERM trap fires immediately (vs. foreground `sleep` which would
    # defer until the sleep returns — the production limitation called out
    # above). The trap line MUST be byte-identical to ci-deploy.sh's.
    cat > "$repro" <<REPRO
#!/usr/bin/env bash
set -euo pipefail
set -m
STATE_FILE="$state_file"
START_TS=\$(date +%s)
COMPONENT="web-platform"
IMAGE="test"
TAG="v1.0.0"
write_state() {
  local tmp
  tmp=\$(mktemp "\$STATE_FILE.XXXXXX") || return 0
  printf '{"start_ts":%d,"end_ts":%d,"exit_code":%d,"component":"%s","image":"%s","tag":"%s","reason":"%s"}\n' \\
    "\$START_TS" "\$(date +%s)" "\$1" "\$COMPONENT" "\$IMAGE" "\$TAG" "\$2" > "\$tmp"
  mv "\$tmp" "\$STATE_FILE"
}
final_write_state() {
  touch "\$STATE_FILE.final" 2>/dev/null || true
  write_state "\$1" "\$2"
}
trap 'final_write_state 124 "timeout"; trap - TERM INT; pkill -TERM -P \$\$ 2>/dev/null || true; exit 124' TERM INT
sleep 30 &
wait \$!
REPRO
    chmod +x "$repro"

    "$repro" &
    pid=$!

    # Let the script enter `wait` (interruptible builtin).
    sleep 0.3

    kill -TERM "$pid" 2>/dev/null || true

    # Wait up to 5s for the script to exit.
    for i in $(seq 1 50); do
      if ! kill -0 "$pid" 2>/dev/null; then break; fi
      sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      echo "FAIL: repro script did not exit within 5s after SIGTERM"
      rm -rf "$mock_dir"
      return 0
    fi
    wait "$pid" 2>/dev/null
    local exit_rc=$?

    # Verify state file
    if [[ ! -f "$state_file" ]]; then
      echo "FAIL: state file not written by trap (exit_rc=$exit_rc)"
      rm -rf "$mock_dir"
      return 0
    fi

    local actual_reason actual_exit_code
    read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

    # Verify no orphan sleep child (pkill -P $$ should have killed it).
    local orphan
    orphan=$(pgrep -P "$pid" 2>/dev/null || true)
    if [[ -n "$orphan" ]]; then
      kill -KILL $orphan 2>/dev/null || true
      echo "FAIL: orphan child PIDs survived pkill -P (pids: $orphan)"
      rm -rf "$mock_dir"
      return 0
    fi

    if [[ "$actual_reason" == "timeout" ]] && [[ "$actual_exit_code" == "124" ]] && [[ "$exit_rc" -eq 124 ]]; then
      echo "PASS: trap writes exit_code=124 reason=timeout, repro exits 124, no orphan children"
      rm -rf "$mock_dir"
      return 0
    else
      echo "FAIL: state/exit mismatch (expected reason=timeout exit_code=124 rc=124; got reason=$actual_reason exit_code=$actual_exit_code rc=$exit_rc)"
      rm -rf "$mock_dir"
      return 0
    fi
  )

  if [[ "$verdict" == PASS:* ]]; then
    PASS=$((PASS + 1))
    echo "  $verdict"
  else
    FAIL=$((FAIL + 1))
    echo "  $verdict"
  fi
}

assert_trap_writes_timeout_state_in_isolation

# --- Restart action tests (#4538) ---
echo ""
echo "--- Restart action ---"

# AC1: restart inngest succeeds with healthy server + registered functions
# #8077 D3: the default systemctl mock IS the quiesced shape (inactive + disabled), which the
# restart handler now refuses — every row that expects the restart to RUN arms an enabled unit.
assert_state_contains "restart inngest succeeds" \
  "success" "0" \
  "restart inngest _ latest" \
  "export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC2: restart of non-inngest component rejected
assert_state_contains "restart web-platform rejected" \
  "component_not_restartable" "1" \
  "restart web-platform _ latest"

# AC5(a): systemctl restart failure
assert_state_contains "restart inngest systemctl failure" \
  "inngest_restart_failed" "1" \
  "restart inngest _ latest" \
  "export MOCK_SYSTEMCTL_FAIL=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC5(b): restart with inngest health check failure
assert_state_contains "restart inngest health failure" \
  "inngest_health_failed" "1" \
  "restart inngest _ latest" \
  "export MOCK_CURL_INNGEST_HEALTH_FAIL=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# #4650 AC9, reframed #5159: the cron-plan check is now ADVISORY. A server that
# is /health-healthy but whose cron triggers are de-planned (H9b) no longer FAILS
# the deploy — a standalone inngest restart de-plans crons until a web-platform
# redeploy (modified:true sync) or the --poll-interval self-heal re-arms them, so
# failing the deploy on a de-planned registry would be a false negative. The
# Sentry cron monitors are the real safety net for persistent de-plans. The
# default mock returns a cron-triggered function, so the AC1 "restart inngest
# succeeds" test above exercises the cron-present path; this exercises the
# cron-absent path now resolving to `success`.
assert_state_contains "restart inngest succeeds when cron plan de-planned (advisory, #5159)" \
  "success" "0" \
  "restart inngest _ latest" \
  "export MOCK_CURL_INNGEST_FUNCTIONS_NOCRON=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# --- #8077 D3: restart / deploy-inngest refuse the QUIESCED unit shape ---------------------
# run_inngest_row <cmd> [extra_env]: one ci-deploy.sh run whose observation channels live
# OUTSIDE the runner's self-deleting MOCK_DIR. Sets ROW_DIR (row_verdict removes it), ROW_RC,
# ROW_OUT, ROW_REASON, ROW_EXIT, ROW_UNITV (the verb log filtered to capture + unit-state verbs,
# comma-joined, in order). $ROW_DIR/verbs is the full log; $ROW_DIR/logger the journald capture.
# The quiesce marker, persisted capture and boot id are pinned in $ROW_DIR (marker, capture.json,
# boot_id) BEFORE extra_env runs, so a row can pre-seed them and read them back after the run.
# Pass extra_env in SINGLE quotes when it names $ROW_DIR — it is eval'd inside the run subshell.
run_inngest_row() {
  local cmd="$1" extra_env="${2:-}"
  ROW_DIR=$(mktemp -d)
  printf '%s\n' "11111111-2222-4333-8444-555555555555" > "$ROW_DIR/boot_id"
  ROW_OUT=$(
    export INNGEST_QUIESCE_MARKER="$ROW_DIR/marker" INNGEST_CUTOVER_CAPTURE_FILE="$ROW_DIR/capture.json" INNGEST_BOOT_ID_FILE="$ROW_DIR/boot_id"
    eval "$extra_env"
    export CI_DEPLOY_STATE="$ROW_DIR/state" MOCK_SYSTEMCTL_LOG="$ROW_DIR/verbs" MOCK_LOGGER_CAPTURE_FILE="$ROW_DIR/logger"
    run_deploy_traced "$cmd" 2>&1
  ) && ROW_RC=0 || ROW_RC=$?
  ROW_REASON=""; ROW_EXIT=""
  if [[ -f "$ROW_DIR/state" ]]; then read_state_reason_and_exit "$ROW_DIR/state" ROW_REASON ROW_EXIT; fi
  ROW_UNITV=""
  if [[ -f "$ROW_DIR/verbs" ]]; then
    ROW_UNITV=$(grep -xE 'capture|disable|stop|start|restart|enable' "$ROW_DIR/verbs" | paste -sd, - || true)
  fi
}
# row_verdict <description> <ok 0|1> <detail>
row_verdict() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == "1" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $1"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $1 — $3"
    echo "        output: $(printf '%s' "$ROW_OUT" | tail -5)"
  fi
  rm -rf "$ROW_DIR"
}
# qs_write_marker <path> <epoch> [v]: a contract-§1 quiesce marker (the handler is the only prod
# writer; rows seed one to model "op=quiesce-web already ran").
qs_write_marker() {
  printf '{"v":%s,"epoch":%s,"boot_id":"11111111-2222-4333-8444-555555555555","host_id":"h","run_id":"r","capture_sha256":"%s","capture_count":0}\n' \
    "${3:-1}" "$2" "0000000000000000000000000000000000000000000000000000000000000000" > "$1"
}

# --- Harness self-test (#8077 review, mutation N_rowv2): the verdict helpers must still REJECT.
# A row_verdict forced to pass turns every row below into a tautology — the panel's mutation that
# also deleted the restart refusal's `exit 1` stayed fully green. Drive each helper that decides its
# own verdict ONCE with a must-fail input, snapshot/restore the counters, and record the outcome
# with a DIRECT counter write (never through the helper under test).
RV_SNAP_P=$PASS; RV_SNAP_F=$FAIL; RV_SNAP_T=$TOTAL
ROW_DIR=$(mktemp -d); ROW_OUT="selftest"
row_verdict "selftest: must-fail input" 0 "selftest" >/dev/null
RV_REJ_F=$((FAIL - RV_SNAP_F)); RV_REJ_P=$((PASS - RV_SNAP_P)); RV_REJ_DIR_GONE=0; [[ -d "$ROW_DIR" ]] || RV_REJ_DIR_GONE=1
ROW_DIR=$(mktemp -d)
row_verdict "selftest: must-pass input" 1 "selftest" >/dev/null
RV_ACC_P=$((PASS - RV_SNAP_P - RV_REJ_P)); RV_ACC_F=$((FAIL - RV_SNAP_F - RV_REJ_F))
assert_state_contains "selftest: impossible reason" "selftest_reason_that_never_exists" "1" "restart web-platform _ latest" >/dev/null
RV_ASC_F=$((FAIL - RV_SNAP_F - RV_REJ_F - RV_ACC_F))
assert_exit_contains "selftest: impossible text" 1 "selftest text that never appears" "restart web-platform _ latest" >/dev/null
RV_AEC_F=$((FAIL - RV_SNAP_F - RV_REJ_F - RV_ACC_F - RV_ASC_F))
PASS=$RV_SNAP_P; FAIL=$RV_SNAP_F; TOTAL=$RV_SNAP_T
TOTAL=$((TOTAL + 1))
if [[ "$RV_REJ_F" -eq 1 && "$RV_REJ_P" -eq 0 && "$RV_REJ_DIR_GONE" -eq 1 && "$RV_ACC_P" -eq 1 && "$RV_ACC_F" -eq 0 \
      && "$RV_ASC_F" -eq 1 && "$RV_AEC_F" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: harness self-test — row_verdict / assert_state_contains / assert_exit_contains each REJECT a must-fail input (and row_verdict accepts a must-pass one)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: harness self-test — a verdict helper cannot reject (row_verdict fail=$RV_REJ_F pass=$RV_REJ_P dir_gone=$RV_REJ_DIR_GONE; accept pass=$RV_ACC_P fail=$RV_ACC_F; assert_state_contains fail=$RV_ASC_F; assert_exit_contains fail=$RV_AEC_F)"
fi
unset RV_SNAP_P RV_SNAP_F RV_SNAP_T RV_REJ_F RV_REJ_P RV_REJ_DIR_GONE RV_ACC_P RV_ACC_F RV_ASC_F RV_AEC_F

# A marker written "now" (valid, 10 digits) — the quiesced state needs a marker newer than the
# unit's ActiveEnterTimestamp (the mock prints none by default, which is not void).
QS_NOW=$(date +%s)

# Guard 2 #1/#4/#5: the refused rows assert the verb log EXISTS (the handler's own is-active
# query wrote it) before asserting it carries no `restart` — an absent log would pass vacuously.
# Default mock unit: inactive + disabled. With a valid marker → quiesced; without → unattributed.
run_inngest_row "restart inngest _ latest" 'qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0
if [[ "$ROW_REASON" == "inngest_quiesced_restart_refused" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 \
      && -s "$ROW_DIR/verbs" ]] && grep -qx 'is-active' "$ROW_DIR/verbs" \
      && ! grep -qx 'restart' "$ROW_DIR/verbs" \
      && grep -qF 'INNGEST_RESTART_REFUSED: state=quiesced unit=inactive enabled=disabled' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart refuses a quiesced unit (inactive+disabled+marker) → inngest_quiesced_restart_refused, no restart verb" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC verbs=$(paste -sd, "$ROW_DIR/verbs" 2>/dev/null || echo '<no log>')"

run_inngest_row "restart inngest _ latest"
ok=0
if [[ "$ROW_REASON" == "inngest_disabled_unattributed_restart_refused" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 \
      && -s "$ROW_DIR/verbs" ]] && grep -qx 'is-active' "$ROW_DIR/verbs" \
      && ! grep -qx 'restart' "$ROW_DIR/verbs" \
      && grep -qF 'INNGEST_RESTART_REFUSED: state=disabled_unattributed unit=inactive enabled=disabled' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart refuses a disabled unit with NO marker → inngest_disabled_unattributed_restart_refused (distinct reason), no restart verb" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC verbs=$(paste -sd, "$ROW_DIR/verbs" 2>/dev/null || echo '<no log>')"

# Guard 2 #9 (deepen C1): a stop that ended in SIGKILL leaves failed+disabled — still quiesced, and
# the log names the OBSERVED unit state (failed), not a hardcoded "inactive".
run_inngest_row "restart inngest _ latest" 'export MOCK_SYSTEMCTL_ACTIVE_STATE=failed; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0
if [[ "$ROW_REASON" == "inngest_quiesced_restart_refused" && "$ROW_EXIT" == "1" && -s "$ROW_DIR/verbs" ]] \
      && ! grep -qx 'restart' "$ROW_DIR/verbs" \
      && grep -qF 'INNGEST_RESTART_REFUSED: state=quiesced unit=failed enabled=disabled' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart refuses a failed+disabled unit (the post-SIGKILL quiesce shape) and logs unit=failed" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV"

# Void rule: the unit entered active AFTER the marker epoch → the marker does not attribute it.
run_inngest_row "restart inngest _ latest" 'export MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d @'"$((QS_NOW + 60))"')"; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0
if [[ "$ROW_REASON" == "inngest_disabled_unattributed_restart_refused" && "$ROW_EXIT" == "1" && -s "$ROW_DIR/verbs" ]] \
      && ! grep -qx 'restart' "$ROW_DIR/verbs"; then ok=1; fi
row_verdict "restart: a marker older than the unit's ActiveEnterTimestamp is void → inngest_disabled_unattributed_restart_refused" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV"

# Guard 2 #3/#8/#10 + static/masked: every non-quiesced shape proceeds to its own restart verb.
for qs_en in enabled enabled-runtime static masked not-found; do
  run_inngest_row "restart inngest _ latest" "export MOCK_SYSTEMCTL_ENABLED_STATE=$qs_en"
  ok=0; if [[ "$ROW_REASON" == "success" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "restart" ]]; then ok=1; fi
  row_verdict "restart proceeds on is-enabled=$qs_en + inactive (not the quiesced shape) → success" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"
done
unset qs_en

# Guard 2 #2: ACTIVE + disabled is not the quiesced shape (even with a marker).
run_inngest_row "restart inngest _ latest" 'export MOCK_SYSTEMCTL_ACTIVE=1; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0; if [[ "$ROW_REASON" == "success" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "restart" ]]; then ok=1; fi
row_verdict "restart proceeds on an ACTIVE disabled unit → success" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# Guard 2 #6 / FR14: `deploy inngest` refuses BOTH non-running disabled states BEFORE the pull — the
# bootstrap it would run enables and restarts the unit. The logger marker is the positive control
# that the run reached the inngest arm (a validation exit would also show no pull).
for qs_case in "quiesced|qs_write_marker \"\$ROW_DIR/marker\" $QS_NOW" "disabled_unattributed|:"; do
  qs_want="${qs_case%%|*}"
  run_inngest_row "deploy inngest ghcr.io/jikig-ai/soleur-inngest-bootstrap v1.0.0" "${qs_case#*|}"
  if [[ "$qs_want" == quiesced ]]; then qs_reason=inngest_quiesced_deploy_refused; else qs_reason=inngest_disabled_unattributed_deploy_refused; fi
  ok=0
  if [[ "$ROW_REASON" == "$qs_reason" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
        && ! printf '%s' "$ROW_OUT" | grep -cF 'DOCKER_TRACE:pull' >/dev/null \
        && ! printf '%s' "$ROW_OUT" | grep -cF 'DOCKER_TRACE:create' >/dev/null \
        && grep -qF "INNGEST_DEPLOY_REFUSED: state=$qs_want unit=inactive enabled=disabled" "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
  row_verdict "deploy inngest _ <tag> refuses a $qs_want unit → $qs_reason, no DOCKER_TRACE:pull" "$ok" \
    "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"
done
unset qs_case qs_want qs_reason

# --- #11920: restart vector — the no-SSH egress-token-rotation lever ----------------------
# The arm runs `sudo /usr/bin/systemctl try-restart vector.service` — the EXACT argv of the
# already-live DROPIN_TRY_RESTART sudoers grant — then verifies is-active=active AND an
# ActiveEnterTimestamp advanced past a baseline taken BEFORE the verb (try-restart on an
# inactive unit is a silent exit-0 no-op: the VERIFY, not sudo rc, is the gate), and fans
# out AFTER the local verify passes (quiesce ordering). The inngest quiesce/health checks
# do NOT apply to vector.
echo ""
echo "--- Restart vector (#11920) ---"

# The grant argv is read back out of the shipped sudoers file — the lockstep pin is against
# the live grant, not a restated literal, so drifting EITHER side goes red. An empty read
# fails the assert arm (never vacuous).
VR_SUDOERS="$SCRIPT_DIR/deploy-inngest-bootstrap.sudoers"
VR_GRANT="$(grep -oE '/usr/bin/systemctl try-restart vector\.service' "$VR_SUDOERS" | head -1 || true)"

# Happy path + argv lockstep: active unit whose timestamp advances past the pre-verb baseline
# → success. The sudo log must carry the grant's exact argv line and never the plain
# `restart` argv (Guard 3 mutation 3 — argv drift is a sudo denial on a real host).
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SUDO_LOG="$ROW_DIR/sudo" MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d "@'"$((QS_NOW - 120))"'")"'
ok=0
if [[ -n "$VR_GRANT" && "$ROW_REASON" == "success" && "$ROW_EXIT" == "0" && "$ROW_RC" -eq 0 ]] \
     && grep -qx 'try-restart' "$ROW_DIR/verbs" \
     && grep -qxF "$VR_GRANT" "$ROW_DIR/sudo" \
     && ! grep -qxF '/usr/bin/systemctl restart vector.service' "$ROW_DIR/sudo" \
     && [[ "$(jq -r '.component // ""' "$ROW_DIR/state" 2>/dev/null)" == "vector" ]] \
     && grep -qF 'VECTOR_RESTART_VERIFY: ok' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector succeeds on an active unit — exact try-restart argv in the sudo log, component=vector frame" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC grant='$VR_GRANT' sudo=$(cat "$ROW_DIR/sudo" 2>/dev/null | tr '\n' '|')"

# try-restart itself denied/failed (rc≠0 — e.g. a host missing the DROPIN_TRY_RESTART grant)
# → vector_restart_failed BEFORE the verify.
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_TRY_RESTART_FAIL=1 MOCK_SUDO_LOG="$ROW_DIR/sudo"'
ok=0
if [[ "$ROW_REASON" == "vector_restart_failed" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qxF "$VR_GRANT" "$ROW_DIR/sudo" 2>/dev/null \
     && ! grep -qF 'VECTOR_RESTART_VERIFY: ok' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector: sudo/try-restart rc≠0 → vector_restart_failed (verify never reached)" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"

# Guard 3 mutation 5: a stub systemctl that exits 0 on try-restart while is-active reports
# inactive (the try-restart no-op on an inactive unit — silent by design). sudo rc alone
# would pass this; the VERIFY must catch it → vector_restart_unverified.
run_inngest_row "restart vector _ _" 'export MOCK_SUDO_LOG="$ROW_DIR/sudo"'
ok=0
if [[ "$ROW_REASON" == "vector_restart_unverified" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qx 'try-restart' "$ROW_DIR/verbs" \
     && grep -qF 'VECTOR_RESTART_VERIFY: is-active=inactive' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector: exit-0-but-inactive (try-restart no-op) → vector_restart_unverified" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"

# The second verify half: unit IS active but ActiveEnterTimestamp did not advance past the
# pre-verb baseline (accepted restart that did not actually re-enter active) → unverified.
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_TRY_RESTART_NOADVANCE=1 MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d "@'"$((QS_NOW - 120))"'")"'
ok=0
if [[ "$ROW_REASON" == "vector_restart_unverified" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qx 'try-restart' "$ROW_DIR/verbs" \
     && grep -qF 'VECTOR_RESTART_VERIFY: ActiveEnterTimestamp did not advance' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector: active but timestamp not advanced → vector_restart_unverified" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"

# Fan-out (Guard 3 mutation 2): with SOLEUR_DEPLOY_PEERS armed the SAME `restart vector _ _`
# forwards to every peer AFTER the local restart+verify pass — quiesce ordering, proven by
# the logger line order VERIFY:ok → FANOUT:accepted → SUCCESS.
VRF_DIR="$(mktemp -d)"
jq -n '[{id:"deploy-peer","trigger-rule":{match:{type:"payload-hmac-sha256",secret:"fixture-fanout-secret",parameter:{source:"header",name:"X-Signature-256"}}}}]' \
  > "$VRF_DIR/hooks.json"
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SUDO_LOG="$ROW_DIR/sudo" MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d "@'"$((QS_NOW - 120))"'")" SOLEUR_DEPLOY_PEERS="10.9.9.9" SOLEUR_HOOKS_JSON="'"$VRF_DIR"'/hooks.json"'
ok=0
_vln="$(grep -nF 'VECTOR_RESTART_VERIFY: ok' "$ROW_DIR/logger" 2>/dev/null | head -1 | cut -d: -f1 || true)"
_fln="$(grep -nF 'FANOUT: peer 10.9.9.9 accepted' "$ROW_DIR/logger" 2>/dev/null | head -1 | cut -d: -f1 || true)"
_sln="$(grep -nF 'SUCCESS: restart vector' "$ROW_DIR/logger" 2>/dev/null | head -1 | cut -d: -f1 || true)"
if [[ "$ROW_REASON" == "success" && "$ROW_EXIT" == "0" \
     && -n "$_vln" && -n "$_fln" && -n "$_sln" \
     && "$_vln" -lt "$_fln" && "$_fln" -lt "$_sln" ]]; then ok=1; fi
row_verdict "restart vector fans out to peers AFTER local restart+verify (VERIFY → FANOUT → SUCCESS ordering)" "$ok" \
  "reason=$ROW_REASON verify@$_vln fanout@$_fln success@$_sln"
unset _vln _fln _sln

# A peer that does NOT accept the forward fails the arm loud — mirrors the quiesce/enable
# arms' `*_peer_fanout_unaccepted` contract (the peer's own verdict is unreadable here).
run_inngest_row "restart vector _ _" 'export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ACTIVE_ENTER="$(date -d "@'"$((QS_NOW - 120))"'")" SOLEUR_DEPLOY_PEERS="10.9.9.9" SOLEUR_HOOKS_JSON="'"$VRF_DIR"'/hooks.json" MOCK_CURL_DEPLOY_PEER_CODE=500'
ok=0
if [[ "$ROW_REASON" == "vector_peer_fanout_unaccepted" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qF 'FANOUT: peer 10.9.9.9 NOT accepted' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector: a non-accepted peer fan-out → vector_peer_fanout_unaccepted" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"
rm -rf "$VRF_DIR"; unset VRF_DIR VR_SUDOERS VR_GRANT

# Component scoping: the allowlist stays CLOSED — an inert component still refuses
# component_not_restartable (vector's addition did not widen it).
assert_state_contains "restart of an inert component rejected (component_not_restartable)" \
  "component_not_restartable" "1" \
  "restart grafana _ _"

# Quiesce-check scoping: the inngest-only refusal must NOT leak into the vector arm. Seed the
# quiesced-inngest shape (inactive+disabled+valid marker): if the refusal ran here it would
# exit inngest_quiesced_restart_refused BEFORE the verb — instead the vector arm still runs
# try-restart (a no-op on the inactive stub) and lands vector_restart_unverified on verify.
run_inngest_row "restart vector _ _" 'qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0
if [[ "$ROW_REASON" == "vector_restart_unverified" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 ]] \
     && grep -qx 'try-restart' "$ROW_DIR/verbs" \
     && ! grep -qF 'INNGEST_RESTART_REFUSED' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "restart vector skips the inngest quiesce refusal (quiesced inngest shape + marker → arm still runs)" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC"

# inngest_quiesce_state, driven DIRECTLY (the contract §2 tri-state): extracted from ci-deploy.sh by
# its definition line and run against the systemctl mock. Covers the marker-validity and void rules
# the handler rows reach only indirectly.
QSF_BODY=$(awk '/^inngest_quiesce_state\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT")
# qsf <expected> <description> <env...>: run the function once in a subshell with the given env.
qsf() {
  local want="$1" desc="$2"; shift 2
  local qd got
  qd=$(mktemp -d)
  create_mock_systemctl "$qd"
  got=$(
    export PATH="$qd:$TEST_PATH_BASE" INNGEST_QUIESCE_MARKER="$qd/marker"
    unset MOCK_SYSTEMCTL_FAIL
    unset MOCK_SYSTEMCTL_ACTIVE MOCK_SYSTEMCTL_ACTIVE_STATE MOCK_SYSTEMCTL_ENABLED_STATE MOCK_SYSTEMCTL_ACTIVE_ENTER MOCK_SYSTEMCTL_STATEFUL MOCK_SYSTEMCTL_LOG
    local kv
    for kv in "$@"; do
      case "$kv" in
        MARKER=*) printf '%s' "${kv#MARKER=}" > "$qd/marker" ;;
        MARKER_PATH=*) export INNGEST_QUIESCE_MARKER="${kv#MARKER_PATH=}" ;;
        *) export "${kv?}" ;;
      esac
    done
    eval "$QSF_BODY"
    inngest_quiesce_state
  ) || got="<rc=$?>"
  rm -rf "$qd"
  TOTAL=$((TOTAL + 1))
  if [[ -n "$QSF_BODY" && "$got" == "$want" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: inngest_quiesce_state: $desc → $want"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: inngest_quiesce_state: $desc → expected $want, got '${got}' (body extracted: ${#QSF_BODY} bytes)"
  fi
}
QSF_M="{\"v\":1,\"epoch\":$QS_NOW}"
qsf disabled_unattributed "inactive+disabled, no marker"
qsf quiesced "inactive+disabled + valid marker" "MARKER=$QSF_M"
qsf quiesced "failed+disabled + valid marker" MOCK_SYSTEMCTL_ACTIVE_STATE=failed "MARKER=$QSF_M"
qsf not_quiesced "active+disabled + valid marker" MOCK_SYSTEMCTL_ACTIVE=1 "MARKER=$QSF_M"
qsf not_quiesced "inactive+enabled + valid marker" MOCK_SYSTEMCTL_ENABLED_STATE=enabled "MARKER=$QSF_M"
qsf not_quiesced "inactive+static" MOCK_SYSTEMCTL_ENABLED_STATE=static
qsf not_quiesced "inactive+not-found" MOCK_SYSTEMCTL_ENABLED_STATE=not-found
qsf not_quiesced "activating+disabled" MOCK_SYSTEMCTL_ACTIVE_STATE=activating "MARKER=$QSF_M"
qsf disabled_unattributed "marker v=2" "MARKER={\"v\":2,\"epoch\":$QS_NOW}"
qsf disabled_unattributed "marker epoch is a string" "MARKER={\"v\":1,\"epoch\":\"$QS_NOW\"}"
qsf disabled_unattributed "marker epoch 8 digits" "MARKER={\"v\":1,\"epoch\":12345678}"
qsf disabled_unattributed "marker not JSON" "MARKER=not json"
qsf disabled_unattributed "ActiveEnterTimestamp AFTER marker epoch (void)" "MARKER=$QSF_M" "MOCK_SYSTEMCTL_ACTIVE_ENTER=$(date -d "@$((QS_NOW + 60))")"
qsf quiesced "ActiveEnterTimestamp BEFORE marker epoch" "MARKER=$QSF_M" "MOCK_SYSTEMCTL_ACTIVE_ENTER=$(date -d "@$((QS_NOW - 60))")"
qsf quiesced "ActiveEnterTimestamp n/a (after a reboot — not void)" "MARKER=$QSF_M" "MOCK_SYSTEMCTL_ACTIVE_ENTER=n/a"
unset QSF_M

# #4652 AC3: the `deploy inngest` SUCCESS path must gate on verify_inngest_health
# (the restart action already does — see the four restart tests above; the
# deploy path did NOT before #4652). verify_inngest_health's runtime behavior
# (healthy → success, /health-fail → inngest_health_failed, cron-deplaned →
# inngest_health_failed) is execution-tested via those restart-action tests.
# Driving the deploy-inngest path to its success branch would need a new
# docker-inspect ENV mode + a sudo-bootstrap stub (the existing trace test stops
# at inngest_image_env_missing) — out of scope here; instead assert the WIRING:
# in the deploy-inngest branch verify_inngest_health runs BEFORE the success
# state-write, with an inngest_health_failed branch between them.
# ORDERING DEPENDENCY: the `tail -1` anchors below assume the `deploy inngest`
# case arm appears AFTER the `restart inngest` arm in ci-deploy.sh (so the last
# verify_inngest_health / last inngest_health_failed belong to the deploy arm).
# That holds today; if the case arms are reordered, re-anchor these greps to the
# deploy-inngest block (e.g. via awk between the arm's case label and `;;`).
TOTAL=$((TOTAL + 1))
DI_VERIFY_LINE=$(grep -nE '^[[:space:]]*verify_inngest_health[[:space:]]*$' "$DEPLOY_SCRIPT" | tail -1 | cut -d: -f1) || true
DI_SUCCESS_LINE=$(grep -nE 'SUCCESS: inngest .* deployed' "$DEPLOY_SCRIPT" | head -1 | cut -d: -f1) || true
DI_FAIL_LINE=$(grep -nE 'final_write_state 1 "inngest_health_failed"' "$DEPLOY_SCRIPT" | tail -1 | cut -d: -f1) || true
if [[ -n "$DI_VERIFY_LINE" && -n "$DI_SUCCESS_LINE" && -n "$DI_FAIL_LINE" \
      && "$DI_VERIFY_LINE" -lt "$DI_FAIL_LINE" && "$DI_FAIL_LINE" -lt "$DI_SUCCESS_LINE" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: deploy inngest success path gates on verify_inngest_health (#4652 AC3 wiring)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: deploy inngest verify_inngest_health wiring (verify=$DI_VERIFY_LINE fail=$DI_FAIL_LINE success=$DI_SUCCESS_LINE)"
fi

# Existing deploy validation still rejects `deploy inngest restart latest`
# (image mismatch since "restart" != expected image)
assert_state_contains "deploy inngest restart latest rejected as image_mismatch" \
  "image_mismatch" "1" \
  "deploy inngest restart latest"

# --- Quiesce / enable action tests (#6178 — no-SSH web-host scheduler quiesce) ---
echo ""
echo "--- Quiesce / enable action (#6178, #8077 review contract §6) ---"

# AC-Q1 (re-dispatch): the unit is already in the quiesced shape (inactive + disabled + a valid
# marker) → no capture, marker untouched, verify → quiesced, exit 0. The verify is the gate.
run_inngest_row "quiesce inngest _ _" 'export MOCK_CURL_INNGEST_HEALTH_FAIL=1; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0; if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "disable,stop" ]]; then ok=1; fi
row_verdict "quiesce inngest re-dispatch on a quiesced unit succeeds (not-serving + not-enabled + marker)" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# AC-Q2: already-stopped idempotency — the sudo stop exits non-zero (absent/already-down)
# but is TOLERATED; the verify (health down, unit disabled) still declares quiesced.
run_inngest_row "quiesce inngest _ _" 'export MOCK_CURL_INNGEST_HEALTH_FAIL=1 MOCK_SYSTEMCTL_STOP_FAIL=1; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"
ok=0; if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" ]] && grep -qF 'INNGEST_QUIESCE: stop returned non-zero' "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "quiesce tolerates an already-stopped unit on re-dispatch (stop non-zero)" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# AC-Q5: still-serving fail-closed — an active enabled unit whose /health keeps answering after the
# stop (non-stateful mock) → inngest_still_serving, exit 1.
assert_state_contains "quiesce fails closed when inngest still serves (inngest_still_serving)" \
  "inngest_still_serving" "1" \
  "quiesce inngest _ _" \
  "export MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-Q6: unit still ACTIVE despite /health down (arch P2-3) — a scheduler executing
# queued jobs can outlive /health; the is-active assertion catches it → inngest_still_serving.
assert_state_contains "quiesce fails closed when /health is down but the unit is still active" \
  "inngest_still_serving" "1" \
  "quiesce inngest _ _" \
  "export MOCK_CURL_INNGEST_HEALTH_FAIL=1 MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-Q7: non-inngest component rejected (mirror component_not_restartable).
assert_state_contains "quiesce web-platform rejected (component_not_quiescible)" \
  "component_not_quiescible" "1" \
  "quiesce web-platform _ _"

# --- #6921 D1b / Guard 5 + contract §6: quiesce captures an ACTIVE scheduler BEFORE it stops it ---
# Stateful mock: the unit starts active + ENABLED and serving; `disable` flips is-enabled to
# disabled, `stop` flips is-active to inactive and takes /health down — so the post-stop verify and
# the final shape check read the verbs this run issued, not a static fixture.
QC_ENV="export MOCK_SYSTEMCTL_STATEFUL=1 MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# Guard 5 #1/#4: order capture → disable → stop, then the marker binds the capture it was taken with.
QC_T0=$(date +%s)
run_inngest_row "quiesce inngest _ _" "$QC_ENV"
QC_T1=$(date +%s)
QC_SHA=$(sha256sum "$ROW_DIR/capture.json" 2>/dev/null | awk '{print $1}' || true)
QC_M_OK=0
if jq -e --arg sha "$QC_SHA" --argjson t0 "$QC_T0" --argjson t1 "$QC_T1" \
      '(keys_unsorted == ["v","epoch","boot_id","host_id","run_id","capture_sha256","capture_count"])
       and .v == 1 and (.epoch | type) == "number" and .epoch >= $t0 and .epoch <= $t1
       and .boot_id == "11111111-2222-4333-8444-555555555555"
       and (.host_id | type) == "string" and (.run_id | type) == "string" and (.run_id | length) > 0
       and ($sha | test("^[0-9a-f]{64}$")) and .capture_sha256 == $sha and .capture_count == 2' \
      "$ROW_DIR/marker" >/dev/null 2>&1; then QC_M_OK=1; fi
ok=0; if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "capture,disable,stop" && "$QC_M_OK" == 1 ]]; then ok=1; fi
row_verdict "quiesce (active) captures BEFORE disable+stop and writes the marker {v,epoch,boot_id,host_id,run_id,capture_sha256==sha256(capture),capture_count}" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV marker_ok=$QC_M_OK marker=$(cat "$ROW_DIR/marker" 2>/dev/null || echo '<none>') sha=$QC_SHA"

# Guard 5 #2/#5c: a failed capture stops NOTHING, writes no marker, and its cause reaches journald —
# redacted.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_FAIL=1"
ok=0
if [[ "$ROW_REASON" == "quiesce_capture_failed" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 && "$ROW_UNITV" == "capture" && ! -e "$ROW_DIR/marker" ]] \
      && grep -qE 'INNGEST_QUIESCE_CAPTURE_FAILED rc=1 stderr_tail=.*enumeration failed' "$ROW_DIR/logger" 2>/dev/null \
      && ! grep -qF 'MOCKLEAKVALUE123' "$ROW_DIR/logger"; then ok=1; fi
row_verdict "quiesce fails closed when the capture fails (quiesce_capture_failed) and stops NOTHING" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT rc=$ROW_RC unit_verbs=$ROW_UNITV logger=$(grep -F INNGEST_QUIESCE_CAPTURE "$ROW_DIR/logger" 2>/dev/null | sed -n '1p')"

# Capture stderr carrying a connection string is logged SCRUBBED (URI, user:pass@, password=).
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_FAIL=1 MOCK_REARM_CAPTURE_FAIL_TEXT='ERROR: capture: db down postgresql://u:Secret@h/db password=Hunter2x'" # gitleaks:allow # issue:#9294 synthesized test fixture moved from ci-deploy.test.sh
QC_LINE=$(grep -F 'INNGEST_QUIESCE_CAPTURE_FAILED' "$ROW_DIR/logger" 2>/dev/null | sed -n '1p' || true)
ok=0
if [[ "$ROW_REASON" == "quiesce_capture_failed" && -n "$QC_LINE" && "$QC_LINE" == *"db down"* && "$QC_LINE" == *"redacted"* \
      && "$QC_LINE" != *Secret* && "$QC_LINE" != *postgresql://* && "$QC_LINE" != *Hunter2x* ]] \
      && ! grep -qF 'Secret' "$ROW_DIR/logger"; then ok=1; fi
row_verdict "quiesce capture stderr with postgresql://u:Secret@h/db is scrubbed before journald" "$ok" "reason=$ROW_REASON line=$QC_LINE" # gitleaks:allow # issue:#9294 synthesized test fixture moved from ci-deploy.test.sh

# Guard 5 #5b: the capture is bounded. The mock blocks 8 s against a 1 s bound; asserted as
# non-zero (not exactly 124 — dev boxes may carry uutils timeout) and nothing stopped.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_SLEEP=8 QUIESCE_CAPTURE_TIMEOUT=1"
QC_RC=$(grep -oE 'INNGEST_QUIESCE_CAPTURE_FAILED rc=[0-9]+' "$ROW_DIR/logger" 2>/dev/null | sed -n '1p' | grep -oE '[0-9]+$' || true)
ok=0
if [[ "$ROW_REASON" == "quiesce_capture_failed" && "$ROW_EXIT" == "1" && "$ROW_UNITV" == "capture" \
      && "$QC_RC" =~ ^[0-9]+$ && "$QC_RC" -ne 0 ]]; then ok=1; fi
row_verdict "quiesce capture is bounded (QUIESCE_CAPTURE_TIMEOUT) → quiesce_capture_failed, nothing stopped" "$ok" \
  "reason=$ROW_REASON capture_rc=${QC_RC:-<none>} unit_verbs=$ROW_UNITV"

# A capture that exits 0 but persists no capture file cannot be hashed into a marker → failed capture.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_NOFILE=1"
ok=0; if [[ "$ROW_REASON" == "quiesce_capture_failed" && "$ROW_UNITV" == "capture" && ! -e "$ROW_DIR/marker" ]]; then ok=1; fi
row_verdict "quiesce refuses a capture that persisted no file (quiesce_capture_failed, nothing stopped)" "$ok" \
  "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# Guard 5 #7: an empty capture (captured:0) is a capture — quiesce proceeds, marker count 0.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_REARM_CAPTURE_EMPTY=1"
ok=0
if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && "$ROW_UNITV" == "capture,disable,stop" ]] \
      && jq -e '.capture_count == 0' "$ROW_DIR/marker" >/dev/null 2>&1; then ok=1; fi
row_verdict "quiesce proceeds on an empty capture (captured:0, marker capture_count=0)" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# Marker write failure → quiesce_marker_write_failed, NOTHING stopped. The marker's parent is a
# regular file, so mktemp in it fails even as root.
run_inngest_row "quiesce inngest _ _" "$QC_ENV"'; : > "$ROW_DIR/notadir"; export INNGEST_QUIESCE_MARKER="$ROW_DIR/notadir/marker"'
ok=0
if [[ "$ROW_REASON" == "quiesce_marker_write_failed" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 && "$ROW_UNITV" == "capture" ]] \
      && [[ -z "$(find "$ROW_DIR" -maxdepth 1 -name 'notadir.*' -print -quit)" ]]; then ok=1; fi
row_verdict "quiesce: marker write failure → quiesce_marker_write_failed, no disable/stop" "$ok" \
  "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV"

# Re-dispatch on a quiesced unit: no capture, and the marker is left BYTE-IDENTICAL (epoch must not move).
run_inngest_row "quiesce inngest _ _" 'export MOCK_SYSTEMCTL_STATEFUL=1; qs_write_marker "$ROW_DIR/marker" 1700000000; cp "$ROW_DIR/marker" "$ROW_DIR/marker.before"'
ok=0
if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && -s "$ROW_DIR/verbs" && "$ROW_UNITV" == "disable,stop" ]] \
      && cmp -s "$ROW_DIR/marker" "$ROW_DIR/marker.before" && jq -e '.epoch == 1700000000' "$ROW_DIR/marker" >/dev/null 2>&1; then ok=1; fi
row_verdict "quiesce re-dispatch on a quiesced unit: no capture, marker untouched (epoch unchanged) → quiesced" "$ok" \
  "reason=$ROW_REASON unit_verbs=$ROW_UNITV marker=$(cat "$ROW_DIR/marker" 2>/dev/null || echo '<none>')"

# Absent unit (web-2: is-enabled not-found, inactive): no capture, no marker → verify/fan-out → quiesced.
run_inngest_row "quiesce inngest _ _" "export MOCK_SYSTEMCTL_STATEFUL=1 MOCK_SYSTEMCTL_ENABLED_STATE=not-found"
ok=0
if [[ "$ROW_REASON" == "quiesced" && "$ROW_EXIT" == "0" && -s "$ROW_DIR/verbs" && "$ROW_UNITV" != *capture* && ! -e "$ROW_DIR/marker" ]]; then ok=1; fi
row_verdict "quiesce on an absent unit (not-found + inactive) succeeds with no capture and no marker" "$ok" \
  "reason=$ROW_REASON unit_verbs=$ROW_UNITV marker_present=$([[ -e "$ROW_DIR/marker" ]] && echo yes || echo no)"

# Capture gate DIRECTION (contract §6): every non-capturable shape refuses BEFORE any disable/stop.
for qc_case in "failed|enabled|export MOCK_SYSTEMCTL_ACTIVE_STATE=failed MOCK_SYSTEMCTL_ENABLED_STATE=enabled" \
               "activating|disabled|export MOCK_SYSTEMCTL_ACTIVE_STATE=activating" \
               "deactivating|enabled|export MOCK_SYSTEMCTL_ACTIVE_STATE=deactivating MOCK_SYSTEMCTL_ENABLED_STATE=enabled" \
               "inactive|enabled|export MOCK_SYSTEMCTL_ENABLED_STATE=enabled" \
               "inactive|static|export MOCK_SYSTEMCTL_ENABLED_STATE=static" \
               "inactive|disabled|:"; do
  qc_a="${qc_case%%|*}"; qc_rest="${qc_case#*|}"; qc_e="${qc_rest%%|*}"; qc_env="${qc_rest#*|}"
  run_inngest_row "quiesce inngest _ _" "$qc_env"
  qc_st=not_quiesced; if [[ "$qc_a|$qc_e" == "inactive|disabled" ]]; then qc_st=disabled_unattributed; fi
  ok=0
  if [[ "$ROW_REASON" == "quiesce_capture_unavailable" && "$ROW_EXIT" == "1" && "$ROW_RC" -ne 0 && -s "$ROW_DIR/verbs" && -z "$ROW_UNITV" && ! -e "$ROW_DIR/marker" ]] \
        && grep -qF "INNGEST_QUIESCE_CAPTURE_UNAVAILABLE unit=$qc_a enabled=$qc_e state=$qc_st" "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
  row_verdict "quiesce on $qc_a+$qc_e ($qc_st) → quiesce_capture_unavailable, no capture/disable/stop" "$ok" \
    "reason=$ROW_REASON exit=$ROW_EXIT unit_verbs=$ROW_UNITV logger=$(grep -F INNGEST_QUIESCE_CAPTURE_UNAVAILABLE "$ROW_DIR/logger" 2>/dev/null | sed -n '1p')"
done
unset qc_case qc_a qc_rest qc_e qc_env qc_st

# AC-Q4: GENUINE disable failure fail-closed (data-integrity P1-A) — disable fails AND is-enabled
# still reports `enabled` → the enabled-state assertion catches it → inngest_still_enabled, exit 1.
run_inngest_row "quiesce inngest _ _" "$QC_ENV MOCK_SYSTEMCTL_DISABLE_FAIL=1"
ok=0; if [[ "$ROW_REASON" == "inngest_still_enabled" && "$ROW_EXIT" == "1" && "$ROW_UNITV" == "capture,disable,stop" ]]; then ok=1; fi
row_verdict "quiesce fails closed when the unit stays enabled (inngest_still_enabled)" "$ok" "reason=$ROW_REASON unit_verbs=$ROW_UNITV"

# AC-Q3 → contract §6 final shape: an active no-[Install] unit (is-enabled=static, disable non-zero)
# passes verify_inngest_quiesced (static cannot auto-start) but is NOT the shape any reader
# recognises → quiesced_shape_unrecognized, not `quiesced`.
run_inngest_row "quiesce inngest _ _" "export MOCK_SYSTEMCTL_STATEFUL=1 MOCK_SYSTEMCTL_ACTIVE=1 MOCK_SYSTEMCTL_ENABLED_STATE=static MOCK_SYSTEMCTL_DISABLE_FAIL=1"
ok=0; if [[ "$ROW_REASON" == "quiesced_shape_unrecognized" && "$ROW_EXIT" == "1" && "$ROW_UNITV" == "capture,disable,stop" ]]; then ok=1; fi
row_verdict "quiesce of a static (no-[Install]) unit verifies not-serving but ends quiesced_shape_unrecognized" "$ok" \
  "reason=$ROW_REASON unit_verbs=$ROW_UNITV"
unset QC_ENV QC_RC QC_T0 QC_T1 QC_SHA QC_M_OK QC_LINE

# AC-E1: enable inngest = enable + start + verify-serving-and-enabled → enabled, exit 0.
# Default mock: /health 200 (serving); is-enabled=enabled (re-enable confirmed).
assert_state_contains "enable inngest succeeds (enable + start + verify serving+enabled)" \
  "enabled" "0" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-E2: enable is idempotent — an already-enabled unit (enable exits 0) still verifies → enabled.
assert_state_contains "enable is idempotent on an already-enabled unit" \
  "enabled" "0" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-E3: start failure fail-closed → inngest_start_failed, exit 1.
assert_state_contains "enable fails closed when start fails (inngest_start_failed)" \
  "inngest_start_failed" "1" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_START_FAIL=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-E4: enable failure fail-closed → inngest_enable_failed, exit 1.
assert_state_contains "enable fails closed when enable fails (inngest_enable_failed)" \
  "inngest_enable_failed" "1" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_ENABLE_FAIL=1"

# AC-E5: started but not serving (health fails) → inngest_reenable_unverified, exit 1.
assert_state_contains "enable fails closed when serving is unverified (inngest_reenable_unverified)" \
  "inngest_reenable_unverified" "1" \
  "enable inngest _ _" \
  "export MOCK_CURL_INNGEST_HEALTH_FAIL=1 MOCK_SYSTEMCTL_ENABLED_STATE=enabled"

# AC-E6: served but unit not enabled after enable (is-enabled=disabled) → inngest_reenable_unverified.
assert_state_contains "enable fails closed when the unit is not enabled afterward" \
  "inngest_reenable_unverified" "1" \
  "enable inngest _ _" \
  "export MOCK_SYSTEMCTL_ENABLED_STATE=disabled"

# AC-E7: non-inngest component rejected.
assert_state_contains "enable web-platform rejected (component_not_enableable)" \
  "component_not_enableable" "1" \
  "enable web-platform _ _"

# Contract §6 enable: the capture is RETIRED (mv to .retired-<epoch>) and the marker REMOVED before
# enable/start. The mock's watch lines record both paths' existence AT the enable verb.
run_inngest_row "enable inngest _ _" 'export MOCK_SYSTEMCTL_ENABLED_STATE=enabled MOCK_SYSTEMCTL_WATCH="$ROW_DIR/marker $ROW_DIR/capture.json"; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"'; printf "[]" > "$ROW_DIR/capture.json"'
QE_SEQ=$(grep -E '^(enable|start|watch:.*)$' "$ROW_DIR/verbs" 2>/dev/null | paste -sd, - || true)
QE_RETIRED=$(find "$ROW_DIR" -maxdepth 1 -name 'capture.json.retired-*' -print 2>/dev/null | sed -n '1p')
ok=0
if [[ "$ROW_REASON" == "enabled" && "$ROW_EXIT" == "0" \
      && "$QE_SEQ" == "enable,watch:marker=absent,watch:capture.json=absent,start,watch:marker=absent,watch:capture.json=absent" \
      && -n "$QE_RETIRED" && "$QE_RETIRED" =~ \.retired-[0-9]{9,11}$ && ! -e "$ROW_DIR/marker" && ! -e "$ROW_DIR/capture.json" ]] \
      && grep -qF "INNGEST_ENABLE: retired capture=$QE_RETIRED marker_removed=true" "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "enable retires the capture and removes the marker BEFORE enable/start (logged)" "$ok" \
  "reason=$ROW_REASON seq=$QE_SEQ retired=${QE_RETIRED:-<none>} logger=$(grep -F INNGEST_ENABLE "$ROW_DIR/logger" 2>/dev/null | sed -n '1p')"

# Nothing to retire → capture=none marker_removed=false.
run_inngest_row "enable inngest _ _" "export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"
ok=0
if [[ "$ROW_REASON" == "enabled" ]] && grep -qF "INNGEST_ENABLE: retired capture=none marker_removed=false" "$ROW_DIR/logger" 2>/dev/null; then ok=1; fi
row_verdict "enable with no capture/marker logs capture=none marker_removed=false" "$ok" "reason=$ROW_REASON"

# A FAILED enable after the retire leaves inactive + disabled with no marker — which the tri-state
# must read as disabled_unattributed (the retire is not undone; op=rollback is re-dispatched).
QE_MARKER_AFTER=present
run_inngest_row "enable inngest _ _" 'export MOCK_SYSTEMCTL_ENABLE_FAIL=1; qs_write_marker "$ROW_DIR/marker" '"$QS_NOW"'; printf "[]" > "$ROW_DIR/capture.json"'
if [[ ! -e "$ROW_DIR/marker" ]]; then QE_MARKER_AFTER=absent; fi
QE_REASON="$ROW_REASON"
# The tri-state read against THIS row's marker path, before row_verdict removes $ROW_DIR.
qsf disabled_unattributed "after a failed enable (inactive+disabled, the row's marker path retired)" "MARKER_PATH=$ROW_DIR/marker"
ok=0; if [[ "$ROW_REASON" == "inngest_enable_failed" && "$ROW_UNITV" == "enable" && "$QE_MARKER_AFTER" == absent ]]; then ok=1; fi
row_verdict "enable failure after the retire: inngest_enable_failed with the marker already removed" "$ok" "reason=$QE_REASON unit_verbs=$ROW_UNITV marker=$QE_MARKER_AFTER"
unset QE_SEQ QE_RETIRED QE_MARKER_AFTER QE_REASON

# Contract §6 web-platform deploy health hint: a down inngest on a quiesced/disabled unit must NOT
# suggest restart-inngest-server.yml (the restart handler refuses exactly that shape).
for wh_case in "quiesced|qs_write_marker \"\$ROW_DIR/marker\" $QS_NOW" "disabled_unattributed|:" "not_quiesced|export MOCK_SYSTEMCTL_ENABLED_STATE=enabled"; do
  wh_st="${wh_case%%|*}"
  run_inngest_row "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" "export MOCK_CURL_INNGEST_HEALTH_FAIL=1; ${wh_case#*|}"
  ok=0
  if [[ "$wh_st" == not_quiesced ]]; then
    if [[ "$ROW_EXIT" == "0" ]] && grep -qF 'INNGEST_WARN: inngest-server not reachable after deploy' "$ROW_DIR/logger" 2>/dev/null \
          && ! grep -qF 'INNGEST_HEALTH_CHECK: quiesced' "$ROW_DIR/logger"; then ok=1; fi
  else
    if [[ "$ROW_EXIT" == "0" ]] && grep -qF "INNGEST_HEALTH_CHECK: quiesced ($wh_st) — no restart hint" "$ROW_DIR/logger" 2>/dev/null \
          && ! grep -qF 'restart-inngest-server.yml' "$ROW_DIR/logger"; then ok=1; fi
  fi
  row_verdict "web-platform deploy with inngest down on a $wh_st unit → $([[ "$wh_st" == not_quiesced ]] && echo 'restart hint' || echo 'no restart hint')" "$ok" \
    "reason=$ROW_REASON exit=$ROW_EXIT logger=$(grep -E 'INNGEST_(WARN|HEALTH_CHECK)' "$ROW_DIR/logger" 2>/dev/null | head -2 | paste -sd'|' -)"
done
unset wh_case wh_st

# AC-Q8: PESSIMISTIC not-serving (all probes must fail) — a return-on-first-failure impl
# would falsely read quiesced. Bespoke: use a REAL multi-count seq (the shared mock returns
# only "1") so the verify loop runs >1 probe; health FAILS on probe 1 then SERVES on probe 2.
# The correct all-probes-must-fail impl continues past the probe-1 failure, sees the probe-2
# serve, and declares still-serving. A naive early-return-on-first-failure would wrongly
# declare quiesced after probe 1 (the unit is the re-dispatch shape: inactive + disabled + marker,
# so nothing else in the handler would stop it short of `quiesced`).
run_quiesce_pessimism() {
  (
    export SSH_ORIGINAL_COMMAND="quiesce inngest _ _"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$1"
    export INNGEST_QUIESCE_MARKER="$MOCK_DIR/quiesced-by-op"
    qs_write_marker "$INNGEST_QUIESCE_MARKER" "$QS_NOW"
    create_base_mocks "$MOCK_DIR"
    rm -f "$MOCK_DIR/seq"   # use the REAL multi-count seq, not the single-"1" mock
    # Small probe budget so the real multi-iteration loop stays fast.
    export QUIESCE_PROBE_ATTEMPTS=3 QUIESCE_PROBE_INTERVAL=0
    # Health: fail on probe 1, serve on probe 2 (counter file).
    export MOCK_CURL_INNGEST_HEALTH_COUNTER="$MOCK_DIR/hcount"
    export MOCK_CURL_INNGEST_HEALTH_SERVE_ON="2"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1
  )
}
TOTAL=$((TOTAL + 1))
PESS_STATE=$(mktemp)
# shellcheck disable=SC2034  # PESS_RC captured only to swallow expected non-zero under set -e; asserted via state file
run_quiesce_pessimism "$PESS_STATE" && PESS_RC=0 || PESS_RC=$?
read_state_reason_and_exit "$PESS_STATE" PESS_REASON PESS_EXIT
if [[ "$PESS_REASON" == "inngest_still_serving" && "$PESS_EXIT" == "1" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: quiesce verify is PESSIMISTIC (a serve on probe 2 blocks quiesced) — reason=$PESS_REASON"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: quiesce pessimism (expected inngest_still_serving/1; got $PESS_REASON/$PESS_EXIT)"
  echo "        state: $(cat "$PESS_STATE")"
fi
rm -f "$PESS_STATE"

# Wiring guard: `restart` STAYS PURE — it must NEVER fold in an enable/re-enable (a
# post-cutover restart-inngest-server.yml on a web host would otherwise re-arm the
# deliberately-disabled scheduler → double-fire; Premise #3 + security regression guard).
TOTAL=$((TOTAL + 1))
# Scope to the restart handler ONLY (it now precedes the quiesce/enable handlers, which
# legitimately DO enable/disable). Range: the restart handler comment → the quiesce handler comment.
RESTART_BLOCK=$(awk '/^# --- Restart action handler/,/^# --- Quiesce action handler/' "$DEPLOY_SCRIPT")
# Non-vacuity guard: if either marker comment is renamed the awk range is empty and the
# purity grep below passes for the WRONG reason. Prove the block was actually captured —
# non-empty AND containing the restart handler's own `systemctl restart` — before trusting
# the enable/disable-absence assertion.
TOTAL=$((TOTAL + 1))
if [[ -n "$RESTART_BLOCK" ]] && printf '%s\n' "$RESTART_BLOCK" | grep -cE 'systemctl restart' >/dev/null; then
  PASS=$((PASS + 1))
  echo "  PASS: restart-purity guard captured a non-empty block containing 'systemctl restart' (awk range not vacuous)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: restart-purity awk range captured empty/wrong block (marker renamed?) — the purity grep would pass vacuously"
fi
if ! printf '%s\n' "$RESTART_BLOCK" | grep -cE 'systemctl (enable|disable)' >/dev/null; then
  PASS=$((PASS + 1))
  echo "  PASS: restart handler stays pure (no enable/disable folded in) — #6178 regression guard"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: restart handler must NOT enable/disable inngest (re-arm footgun; Premise #3)"
fi

# Regression guard for #5062: the long-running foreground docker children
# (prune/pull) MUST close the FD-200 advisory lock (`200>&-`) so an orphaned
# child (bash SIGKILLed mid-`docker pull`, TERM trap never dispatched) cannot
# hold the flock past ci-deploy.sh's death and block all future deploys. A
# source-grep gate — a future edit that drops `200>&-` re-introduces the
# 40-min-stuck-lock class the v0.116.1 PIR documented.
TOTAL=$((TOTAL + 1))
# NB: #6122 wrapped BOTH pulls in pull_image_with_fallback (zot-primary + atomic GHCR
# fallback), so the pull is no longer a single literal `docker pull "$IMAGE:$TAG"`. The
# load-bearing INVARIANT is unchanged: EVERY real `docker pull` command must close
# FD-200. Assert the invariant (no pull command line lacks `200>&-`) rather than a brittle
# literal ref shape — matches command lines only (`docker pull`, `if docker pull`,
# `if ! docker pull`), so the `\`docker pull\`` mention inside verify's comment is
# excluded by the `^[[:space:]]*` anchor. A future edit dropping `200>&-` on any pull
# re-introduces the 40-min-stuck-lock class the v0.116.1 PIR documented.
_bad_pull="$(grep -nE '^[[:space:]]*(if (! )?)?docker pull ' "$DEPLOY_SCRIPT" | grep -v '200>&-' || true)"
if [[ -z "$_bad_pull" ]] \
   && grep -qE '^[[:space:]]*(if (! )?)?docker pull ' "$DEPLOY_SCRIPT" \
   && grep -qE '^[[:space:]]*docker image prune -af 200>&-' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1))
  echo "  PASS: long-running docker children close FD-200 lock (200>&-) — #5062 guard"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: docker pull/prune must close FD-200 via '200>&-' (#5062) — an orphaned pull would hold the deploy lock"
  [[ -n "$_bad_pull" ]] && echo "        pull line(s) missing 200>&-: $_bad_pull"
fi

echo ""
echo "--- #6122 zot-primary pull + atomic GHCR fallback + Edge B ---"

# Runs a web-platform deploy with zot CONFIGURED (MOCK_ZOT_CONFIGURED) and capture files
# for docker pull targets + cosign args. Echoes nothing; the caller greps the files.
run_deploy_zot() {
  local pull_file="$1" cosign_file="$2" extra="${3:-}"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    export MOCK_ZOT_CONFIGURED=1
    export MOCK_PULL_ARGS_FILE="$pull_file"
    export MOCK_COSIGN_ARGS_FILE="$cosign_file"
    eval "$extra"
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1 || true
  )
}

# T-ZOT-1: zot live + zot pull ok → the zot ref is pulled (never GHCR) and cosign verify
# carries --allow-insecure-registry (Edge B — plain-HTTP zot .sig fetch).
assert_zot_primary() {
  TOTAL=$((TOTAL + 1))
  local pf cf; pf=$(mktemp); cf=$(mktemp)
  run_deploy_zot "$pf" "$cf" ""
  if grep -q '^PULL:10.0.1.30:5000/jikig-ai/soleur-web-platform:v1.0.0$' "$pf" \
     && ! grep -q '^PULL:ghcr.io' "$pf" \
     && grep -q -- '--allow-insecure-registry' "$cf" \
     && grep -q -- '--trusted-root=/etc/cosign/trusted_root.json' "$cf" \
     && grep -q -- '--certificate-identity-regexp' "$cf"; then
    PASS=$((PASS + 1)); echo "  PASS: zot-primary pulls the zot ref + cosign --allow-insecure-registry + unchanged trust root/identity (Edge B, Phase 4)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: zot-primary (pulls=[$(tr '\n' ' ' < "$pf")] cosign_has_insecure=$(grep -qc -- '--allow-insecure-registry' "$cf" && echo y || echo n))"
  fi
  rm -f "$pf" "$cf"
}
assert_zot_primary

# T-ZOT-2, REWRITTEN for #8036 1c: zot live + zot pull FAILS -> THERE IS NO FALLBACK. The row it
# replaces asserted the atomic GHCR fallback pull; that branch is deleted, so its PASS condition
# is now a statement that the retirement did not happen. The inverse is the property worth
# holding, and it is the one that would catch the branch coming back.
assert_zot_no_fallback() {
  TOTAL=$((TOTAL + 1))
  local pf cf; pf=$(mktemp); cf=$(mktemp)
  run_deploy_zot "$pf" "$cf" "export MOCK_ZOT_PULL_FAIL=1"
  if grep -q '^PULL:10.0.1.30:5000/jikig-ai/soleur-web-platform:v1.0.0$' "$pf" \
     && ! grep -q '^PULL:ghcr.io/' "$pf"; then
    PASS=$((PASS + 1)); echo "  PASS: T-ZOT-2 a failed zot pull attempts NO ghcr.io pull -- the atomic fallback is retired (#8036 1c)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-ZOT-2 a ghcr.io pull was attempted after a zot miss (pulls=[$(tr '\n' ' ' < "$pf")])"
  fi
  rm -f "$pf" "$cf"
}
assert_zot_no_fallback

# T-ZOT-3, REWRITTEN for #8036 1c: zot DARK is now a TERMINAL state, not a fall-through. The row
# it replaces asserted "single GHCR pull, zot never attempted"; with no second registry the
# correct outcome is zero pulls of any kind past the gate, image_pull_failed, and the OLD
# container still live. MOCK_ZOT_DARK=1 is the explicit opt-out from the harness's new
# zot-armed default -- this row is ABOUT the dark gate, so it must set it rather than rely on
# an unset variable, which is what the default now fills.
assert_zot_dark_is_terminal() {
  TOTAL=$((TOTAL + 1))
  local pf st; pf=$(mktemp); st="${pf}.state"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$st"
    export MOCK_PULL_ARGS_FILE="$pf"
    export MOCK_ZOT_DARK=1
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" >/dev/null 2>&1 || true
  )
  local zd_reason zd_exit
  read_state_reason_and_exit "$st" zd_reason zd_exit
  if ! grep -q '^PULL:' "$pf" && [[ "$zd_reason" == "image_pull_failed" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-ZOT-3 zot dark is terminal -- zero pulls of any registry, image_pull_failed, old container live (#8036 1c)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-ZOT-3 zot dark (reason=$zd_reason pulls=[$(tr '\n' ' ' < "$pf")])"
  fi
  rm -f "$pf" "$st"
}
assert_zot_dark_is_terminal

# --- #6122 Phase 4: cosign continuity (trust anchor unchanged) ---
# The zot migration must NOT alter the cosign trust anchor (ADR-096 G3 / task 4.2). Assert
# the pinned cosign image SHA (v3.1.1), the offline trusted-root flag, and the reusable-
# release identity regexp are still present verbatim — only --allow-insecure-registry is
# CONDITIONALLY added on the zot branch (proven by T-ZOT-1/T-ZOT-2 above, which also assert
# the trusted-root + identity flags ride BOTH the zot and the GHCR-fallback branch = 4.1).
TOTAL=$((TOTAL + 1))
if grep -qF 'gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870' "$DEPLOY_SCRIPT" \
   && grep -qF 'verify --offline' "$DEPLOY_SCRIPT" \
   && grep -qF -- '--trusted-root=/etc/cosign/trusted_root.json' "$DEPLOY_SCRIPT" \
   && grep -qF 'reusable-release' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: cosign trust anchor unchanged (pinned v3.1.1 SHA + offline trusted-root + identity regexp) — Phase 4 continuity"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: cosign trust anchor drifted (Phase 4 continuity)"
fi

# --- #8714 5.3b-iii: the verifier image is NOT pulled from ghcr.io ---------------------------------
# The ONE `readonly COSIGN_IMAGE=` line (column 0, so a comment naming a ref cannot satisfy it) must
# name a non-ghcr.io registry and carry EXACTLY the v3.1.1 digest the trust anchor was verified
# against: the registry moved, the bytes did not. A digest bump is a deliberate edit to this row.
TOTAL=$((TOTAL + 1))
T8714_DECL="$(grep -E '^readonly COSIGN_IMAGE=' "$DEPLOY_SCRIPT" || true)"
T8714_REF="$(printf '%s' "$T8714_DECL" | sed -n 's/^readonly COSIGN_IMAGE="\([^"]*\)".*$/\1/p')"
if [[ "$(printf '%s' "$T8714_DECL" | grep -c . || true)" == 1 \
      && "$T8714_REF" == */*@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870 \
      && "$T8714_REF" != ghcr.io/* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-8714-1 COSIGN_IMAGE is off ghcr.io and pinned to the unchanged v3.1.1 digest (#8714 5.3b-iii)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-8714-1 COSIGN_IMAGE declaration is on ghcr.io, not the v3.1.1 digest, or not exactly one line: [$T8714_DECL]"
fi

# T-8714-2: a failed verifier-image PULL classifies as cosign_absent, not verify_failed. The classifier
# is the if/elif chain in verify_image_signature, executed here on its real bytes against a stderr file
# per case. The positive cases are docker 29.7.2's MEASURED pull-error shape (the digest repeated twice,
# so the prefix falls outside the last 400 bytes) — one keyword per case. The negatives are the shapes a
# weaker implementation would mislabel: a daemon error that is NOT a pull failure, and a cosign-side
# error quoting a daemon-looking message from a hostile registry.
T8714_CHAIN="$(awk '/^  local result="verify_failed" tail$/{f=1} f{print} f&&/^  fi$/{exit}' "$DEPLOY_SCRIPT")"
T8714_BAD=""
T8714_N=0
_ref='gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870'
_pre="docker: Error response from daemon: failed to resolve reference \\\"$_ref\\\": failed to do request: Head \\\"https://gcr.io/v2/projectsigstore/cosign/manifests/sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870\\\": "
_run="\\nRun 'docker run --help' for more information\\n"
if [[ "$(printf '%s\n' "$T8714_CHAIN" | grep -c 'result="cosign_absent"' || true)" -lt 2 ]]; then
  T8714_BAD=" chain-not-extracted"
else
  while IFS='|' read -r _want _tail; do
    [[ -n "$_want" ]] || continue
    _err="$(mktemp)"; printf '%b' "$_tail" > "$_err"
    _got="$(err="$_err" bash -c "set -uo pipefail; f() { $T8714_CHAIN
      printf '%s' \"\$result\"; }; f" 2>/dev/null || true)"
    rm -f "$_err"; T8714_N=$((T8714_N + 1))
    [[ "$_got" == "$_want" ]] || T8714_BAD="${T8714_BAD} [${_tail:0:70}]->${_got:-<none>}(want ${_want})"
  done <<CASES
cosign_absent|${_pre}lookup gcr.io on 127.0.0.53:53: no such host${_run}
cosign_absent|${_pre}GET https://gcr.io/v2/token: toomanyrequests: rate exceeded${_run}
cosign_absent|${_pre}net/http: TLS handshake timeout${_run}
cosign_absent|${_pre}read tcp 10.0.0.2:4420->142.250.0.1:443: i/o timeout${_run}
cosign_absent|${_pre}net/http: request canceled (Client.Timeout exceeded while awaiting headers)${_run}
cosign_absent|${_pre}connect: connection refused (dial tcp 142.250.0.1:443)${_run}
cosign_absent|${_pre}received unexpected HTTP status: 503 Service Unavailable${_run}
cosign_absent|${_pre}read tcp 10.0.0.2:4420->142.250.0.1:443: read: connection reset by peer${_run}
cosign_absent|${_pre}context deadline exceeded${_run}
cosign_absent|Unable to find image '${_ref}' locally
unsigned|Error: no matching signatures: no signatures found
wrong_identity|Error: no matching signatures: expected GitHub Workflow Repository not found in certificate
wrong_identity|Error: no matching attestations: failed to verify certificate identity: no matching CertificateIdentity found, last error: expected GithubWorkflowRepository to be "soleur-ai/soleur", got "jikig-ai/soleur"
verify_failed|docker: Error response from daemon: failed to create task: OCI runtime create failed: mount /etc/cosign/trusted_root.json: no such file or directory${_run}
verify_failed|Error: GET http://10.0.1.30:5000/v2/: Error response from daemon: dial tcp 10.0.1.30:5000: connect: connection refused
CASES
fi
TOTAL=$((TOTAL + 1))
if [[ -z "$T8714_BAD" && "$T8714_N" -eq 15 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-8714-2 a verifier pull failure (DNS/429/5xx/TLS/i-o/reset/timeout/deadline/dial) is cosign_absent; overlapping identity/signature errors stay wrong_identity; non-pull daemon errors stay verify_failed"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-8714-2 classifier (cases run=$T8714_N of 15):${T8714_BAD}"
fi
unset T8714_DECL T8714_REF T8714_CHAIN T8714_BAD T8714_N _want _tail _got _err _ref _pre _run

# #6665: the two properties the inverted sleep-mock default rests on (see create_mock_sleep's
# header). Both are one-token edits away, so per ADR-139 they are pinned mechanically rather than
# asserted in prose. Neither is covered by the invocation cap: a real `seq` yields ~50 invocations
# (a tenth of the cap) and a bypassed `sleep` never reaches the mock to be counted at all.
echo ""
echo "--- #6665 sleep-mock preconditions (seq mock collapses loops; no sleep bypass) ---"
TOTAL=$((TOTAL + 1))
# (1) The seq mock must still collapse every loop to ONE iteration. Assert the GENERATED mock's
#     output, not its source text — that is the property the safety argument uses.
SEQ_PIN_DIR=$(mktemp -d)
create_mock_seq "$SEQ_PIN_DIR"
SEQ_PIN_OUT=$("$SEQ_PIN_DIR/seq" 1 10 | tr '\n' ' ' | sed 's/[[:space:]]*$//')
rm -rf "$SEQ_PIN_DIR"
# (2) No ABSOLUTE-PATH sleep may exist in ci-deploy.sh — that is the only form that escapes the
#     PATH shadow (measured: `command`/`exec`/`env sleep` all still hit the mock, so forbidding
#     them would ban harmless forms). Matches any absolute path ending in /sleep, not just
#     /bin and /usr/bin. Full-line comments are stripped and the match is anchored at a command
#     position: a body-grep for a bare substring goes falsely red the moment a comment in
#     ci-deploy.sh mentions /bin/sleep (cq-assert-anchor-not-bare-token — a comment is not inert).
SLEEP_BYPASS_COUNT=$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" \
  | grep -cE '(^|[;&|(]|[[:space:]])/[^[:space:];|&]*/sleep([[:space:]]|$)' || true)
if [[ "$SEQ_PIN_OUT" == "1" ]] && [[ "$SLEEP_BYPASS_COUNT" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: seq mock still collapses loops to one iteration, and ci-deploy.sh has no absolute-path sleep"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6665 sleep-mock precondition (seq mock emitted '$SEQ_PIN_OUT', expected '1'; absolute-path sleep count=$SLEEP_BYPASS_COUNT, expected 0). A real seq multiplies every retry loop's iterations under a free sleep; an absolute-path sleep pays real wall clock and never reaches the mock at all."
fi

# #6665: pin the DEFAULT-INSTALL itself — the property this whole change buys, and the one nothing
# else in this suite can see. Adding a single conjunct to create_base_mocks' condition (e.g.
# `&& [[ -n "${MOCK_SLEEP_LOG:-}" ]]` — exactly the opt-in shape #6525 had) leaves every assertion
# green with a byte-identical PASS name-set while the suite silently returns to ~9 minutes. Since
# the job ceiling is now 8 minutes, that regression would surface only as an intermittent
# deploy-script-tests cancellation with no red test naming the cause. T-6525-8 cannot serve as the
# canary: it sets MOCK_SLEEP_LOG, so it keeps its mock under precisely that mutation.
# Asserts the factory directly — no runner, no deploy, no wall clock.
echo ""
echo "--- #6665 sleep-mock install matrix (default ON; opt-out; recorder precedence) ---"
TOTAL=$((TOTAL + 1))
MI_DIR=$(mktemp -d)
( unset MOCK_SLEEP_REAL MOCK_SLEEP_LOG; create_base_mocks "$MI_DIR" ) >/dev/null 2>&1
MI_DEFAULT=$([[ -x "$MI_DIR/sleep" ]] && echo present || echo absent)
rm -rf "${MI_DIR:?}"/*
( export MOCK_SLEEP_REAL=1; unset MOCK_SLEEP_LOG; create_base_mocks "$MI_DIR" ) >/dev/null 2>&1
MI_OPTOUT=$([[ -x "$MI_DIR/sleep" ]] && echo present || echo absent)
rm -rf "${MI_DIR:?}"/*
( export MOCK_SLEEP_REAL=1 MOCK_SLEEP_LOG="$MI_DIR/log"; create_base_mocks "$MI_DIR" ) >/dev/null 2>&1
MI_RECORDER=$([[ -x "$MI_DIR/sleep" ]] && echo present || echo absent)
rm -rf "$MI_DIR"
if [[ "$MI_DEFAULT" == "present" && "$MI_OPTOUT" == "absent" && "$MI_RECORDER" == "present" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: sleep mock installs by DEFAULT, is suppressed by MOCK_SLEEP_REAL=1, and is reinstated when MOCK_SLEEP_LOG requests recording"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6665 install matrix (default=$MI_DEFAULT expected present; opt-out=$MI_OPTOUT expected absent; recorder-precedence=$MI_RECORDER expected present). default!=present means the suite has silently reverted to paying real sleep; opt-out!=absent means Scenario T2 can no longer attribute the speedup; recorder!=present means a test asking to record gets an empty log and fails on a missing channel."
fi

# #5145 / reframed #5159: the cron-plan loop owns its own (advisory) budget,
# distinct from the /health loop. Post-#5159 the cron-plan check is best-effort
# (crons re-arm async via redeploy or --poll-interval), so the budget is the
# narrower cron_max_attempts=10 rather than the old 40.
# Budget VALUES are runtime-untestable here: create_mock_seq collapses every
# loop to one iteration, so these are static source pins.
# #6665 CHANGED WHY THAT MOCK MATTERS — do not weaken it, but the old reason is
# gone. It used to be "the seq mock is what keeps this suite inside the job
# timeout"; since the no-op `sleep` mock became the default, the iterations it
# would add are nearly free in wall clock, so that deterrent no longer bites.
# What it now bounds is ITERATION COUNT under a free sleep: with sleep no-opped,
# a real `seq` turns every retry loop into an unbounded-in-CPU spin. The mock's
# output is pinned mechanically above (search "seq mock still collapses").
# (The old note also cited a "5-min job timeout"; the ceiling has since been
# 8 → 12 → 8 minutes — see infra-validation.yml. Numbers in prose rot; the pin
# does not.) Regression classes guarded:
#   - shared-budget collapse (cron loop reverting to $max_attempts)
#   - loop swap (the cron budget driving the FIRST loop instead of the second)
#   - curl-tail retune (--max-time 5 is the source of the drift guard's +5
#     term below; retuning it silently invalidates that arithmetic)
# The `seq` FORM pin is itself load-bearing: a C-style for ((...)) refactor
# would escape the seq mock and blow the 5-min CI timeout.
echo ""
echo "--- verify_inngest_health cron-plan budget (#5145) ---"
TOTAL=$((TOTAL + 1))
CRON_PIN_COUNT=$(grep -cE '^[[:space:]]*local cron_max_attempts=10\b' "$DEPLOY_SCRIPT" || true)
CRON_SEQ_COUNT=$(grep -cE 'seq 1 "\$cron_max_attempts"' "$DEPLOY_SCRIPT" || true)
HEALTH_SEQ_LINE=$(grep -nE 'seq 1 "\$max_attempts"' "$DEPLOY_SCRIPT" | sed -n '1p' | cut -d: -f1 || true)
CRON_SEQ_LINE=$(grep -nE 'seq 1 "\$cron_max_attempts"' "$DEPLOY_SCRIPT" | sed -n '1p' | cut -d: -f1 || true)
FUNCTIONS_CURL_LINE=$(grep -nE 'curl -sf --max-time 5 .*http://127\.0\.0\.1:8288/v0/gql' "$DEPLOY_SCRIPT" | sed -n '1p' | cut -d: -f1 || true)
# Probe pin scoped to the function region — a third `curl -sf --max-time 5`
# exists outside verify_inngest_health (the deploy-arm web-platform health
# probe), so a file-global count would be wrong.
VERIFY_FN_MAXTIME=$(awk '/^verify_inngest_health\(\) \{/,/^\}/' "$DEPLOY_SCRIPT" | grep -c 'curl -sf --max-time 5' || true)
if [[ "$CRON_PIN_COUNT" -eq 1 && "$CRON_SEQ_COUNT" -eq 1 \
      && -n "$HEALTH_SEQ_LINE" && -n "$CRON_SEQ_LINE" && -n "$FUNCTIONS_CURL_LINE" \
      && "$HEALTH_SEQ_LINE" -lt "$CRON_SEQ_LINE" && "$CRON_SEQ_LINE" -lt "$FUNCTIONS_CURL_LINE" \
      && "$VERIFY_FN_MAXTIME" -eq 2 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: cron-plan loop owns its pinned budget (cron_max_attempts=10 drives the second loop; both probes --max-time 5) — #5145"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: cron-budget pin (#5145) (pin=$CRON_PIN_COUNT seq_form=$CRON_SEQ_COUNT health_seq_line=$HEALTH_SEQ_LINE cron_seq_line=$CRON_SEQ_LINE functions_curl_line=$FUNCTIONS_CURL_LINE fn_maxtime=$VERIFY_FN_MAXTIME)"
fi

# #5145 cross-file drift guard: the restart workflow's client-side poll window
# must exceed ci-deploy.sh's server-side verify worst case, or the workflow
# times out on exactly the slow-resync case the wider budget tolerates.
# Values are extracted generically BY SHAPE (not pinned literals) so a
# legitimate retune re-runs the inequality with the new numbers instead of
# dying as "unparseable" — exact-value pinning is the assertion above's job.
# Server worst case (right side of the inequality):
#   (health_attempts + cron_attempts) * (interval + 5)
#     +5 = per-attempt `curl --max-time 5` tail (source: the --max-time pin
#          above; sleep-only arithmetic undercounts the true worst case ~2.6x)
#   +stop = TimeoutStopSec hung-stop budget the systemd restart can consume
#          BEFORE the verify starts — extracted by shape from the
#          inngest-server unit heredoc in inngest-bootstrap.sh (scoped: a
#          second TimeoutStopSec=30 exists in the vector unit)
#   +60  = webhook handoff/flock/client-curl margin
# Same invariant class as web-platform-release.yml's STATUS_POLL ==
# IN_FLIGHT_CEILING_S runtime assert.
TOTAL=$((TOTAL + 1))
RESTART_WORKFLOW="$SCRIPT_DIR/../../../.github/workflows/restart-inngest-server.yml"
BOOTSTRAP_SCRIPT="$SCRIPT_DIR/inngest-bootstrap.sh"
# tail -1 on the digit runs: "${1:-10}" tokenizes to "1" then "10" — the
# DEFAULT is the last run, not the first.
DG_HEALTH=$(grep -oE '\$\{1:-[0-9]+\}' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' | tail -1 || true)
DG_INTERVAL=$(grep -oE '\$\{2:-[0-9]+\}' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' | tail -1 || true)
DG_CRON=$(grep -oE '^[[:space:]]*local cron_max_attempts=[0-9]+' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' || true)
DG_INNGEST_UNIT=$(awk '/Description=Inngest self-hosted server/,/^UNITEOF$/' "$BOOTSTRAP_SCRIPT")
DG_STOP=$(printf '%s\n' "$DG_INNGEST_UNIT" | grep -oE '^TimeoutStopSec=[0-9]+' | sed -n '1p' | grep -oE '[0-9]+' || true)
DG_MAX_POLLS=$(grep -oE 'MAX_POLLS=[0-9]+' "$RESTART_WORKFLOW" | sed -n '1p' | grep -oE '[0-9]+' || true)
DG_POLL_INTERVAL=$(grep -oE 'POLL_INTERVAL=[0-9]+' "$RESTART_WORKFLOW" | sed -n '1p' | grep -oE '[0-9]+' || true)
# Exactly-one assignment per extraction shape — a duplicate (or zero) match
# makes the head -1 extraction silently ambiguous (e.g. a future helper
# earlier in ci-deploy.sh with its own ${1:-N} default would hijack
# DG_HEALTH and shrink the inequality's right side without failing).
DG_HEALTH_COUNT=$(grep -cE '\$\{1:-[0-9]+\}' "$DEPLOY_SCRIPT" || true)
DG_INTERVAL_COUNT=$(grep -cE '\$\{2:-[0-9]+\}' "$DEPLOY_SCRIPT" || true)
DG_CRON_COUNT=$(grep -cE '^[[:space:]]*local cron_max_attempts=[0-9]+' "$DEPLOY_SCRIPT" || true)
DG_STOP_COUNT=$(printf '%s\n' "$DG_INNGEST_UNIT" | grep -cE '^TimeoutStopSec=[0-9]+' || true)
DG_MAX_POLLS_COUNT=$(grep -cE 'MAX_POLLS=[0-9]+' "$RESTART_WORKFLOW" || true)
DG_POLL_INTERVAL_COUNT=$(grep -cE 'POLL_INTERVAL=[0-9]+' "$RESTART_WORKFLOW" || true)
DG_OK=1
DG_WHY=""
# Validate BEFORE arithmetic: bash $((v * 5)) on an empty string evaluates to
# 0 silently and the inequality would pass for the wrong reason.
for pair in "health:$DG_HEALTH" "interval:$DG_INTERVAL" "cron:$DG_CRON" "stop:$DG_STOP" "max_polls:$DG_MAX_POLLS" "poll_interval:$DG_POLL_INTERVAL"; do
  if ! [[ "${pair#*:}" =~ ^[0-9]+$ ]]; then
    DG_OK=0
    DG_WHY="non-integer extraction: ${pair%%:*}"
  fi
done
for pair in "health:$DG_HEALTH_COUNT" "interval:$DG_INTERVAL_COUNT" "cron:$DG_CRON_COUNT" "stop:$DG_STOP_COUNT" "max_polls:$DG_MAX_POLLS_COUNT" "poll_interval:$DG_POLL_INTERVAL_COUNT"; do
  if [[ "$DG_OK" -eq 1 && "${pair#*:}" -ne 1 ]]; then
    DG_OK=0
    DG_WHY="expected exactly one assignment match for ${pair%%:*} (got ${pair#*:})"
  fi
done
DG_LEFT=""
DG_RIGHT=""
if [[ "$DG_OK" -eq 1 ]]; then
  DG_LEFT=$((DG_MAX_POLLS * DG_POLL_INTERVAL))
  DG_RIGHT=$(((DG_HEALTH + DG_CRON) * (DG_INTERVAL + 5) + DG_STOP + 60))
  if [[ "$DG_LEFT" -lt "$DG_RIGHT" ]]; then
    DG_OK=0
    DG_WHY="client window ${DG_LEFT}s < server worst case ${DG_RIGHT}s"
  fi
fi
if [[ "$DG_OK" -eq 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: restart workflow client window (${DG_LEFT}s) covers verify worst case (${DG_RIGHT}s) — #5145 drift guard"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: client/server budget drift guard (#5145): $DG_WHY (health=$DG_HEALTH interval=$DG_INTERVAL cron=$DG_CRON stop=$DG_STOP MAX_POLLS=$DG_MAX_POLLS POLL_INTERVAL=$DG_POLL_INTERVAL left=$DG_LEFT right=$DG_RIGHT; files: ci-deploy.sh, inngest-bootstrap.sh, .github/workflows/restart-inngest-server.yml)"
fi

# #6178 quiesce-web poll drift guard (sibling of the #5145 restart guard): the
# op=quiesce-web deploy-status poll window in cutover-inngest.yml must cover the host-side
# quiesce worst case: verify_inngest_quiesced attempts × (interval + 5 per-probe curl tail)
# + TimeoutStopSec (the systemd stop the webhook fires asynchronously can consume before the
# host writes `quiesced`) + a webhook/flock/client-curl margin. Extracted BY SHAPE (not
# pinned literals) — the distinct QMAX_POLLS/QPOLL_INTERVAL names in the quiesce-web arm keep
# this grep unambiguous vs the other polls in that workflow.
TOTAL=$((TOTAL + 1))
# #7002: the cutover run body was extracted verbatim from the workflow into
# scripts/cutover-inngest.sh (the 118722-byte body deadlocked actionlint). The QMAX_POLLS /
# QPOLL_INTERVAL literals moved with it, so this guard now reads the SCRIPT — pointing it at
# the YAML would extract empty strings and fail on "non-integer extraction", which is how
# this fired on the extraction PR.
CUTOVER_WORKFLOW="$SCRIPT_DIR/../../../scripts/cutover-inngest.sh"
QDG_ATTEMPTS=$(grep -oE 'QUIESCE_PROBE_ATTEMPTS:-[0-9]+' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' || true)
QDG_INTERVAL=$(grep -oE 'QUIESCE_PROBE_INTERVAL:-[0-9]+' "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '[0-9]+' || true)
QDG_STOP=$(printf '%s\n' "$DG_INNGEST_UNIT" | grep -oE '^TimeoutStopSec=[0-9]+' | sed -n '1p' | grep -oE '[0-9]+' || true)
QDG_MAX_POLLS=$(grep -oE 'QMAX_POLLS=[0-9]+' "$CUTOVER_WORKFLOW" | sed -n '1p' | grep -oE '[0-9]+' || true)
QDG_POLL_INTERVAL=$(grep -oE 'QPOLL_INTERVAL=[0-9]+' "$CUTOVER_WORKFLOW" | sed -n '1p' | grep -oE '[0-9]+' || true)
# Exactly-one-assignment guards so a duplicate/zero match can't silently skew the inequality.
QDG_ATTEMPTS_COUNT=$(grep -cE 'QUIESCE_PROBE_ATTEMPTS:-[0-9]+' "$DEPLOY_SCRIPT" || true)
QDG_INTERVAL_COUNT=$(grep -cE 'QUIESCE_PROBE_INTERVAL:-[0-9]+' "$DEPLOY_SCRIPT" || true)
QDG_MAX_POLLS_COUNT=$(grep -cE 'QMAX_POLLS=[0-9]+' "$CUTOVER_WORKFLOW" || true)
QDG_POLL_INTERVAL_COUNT=$(grep -cE 'QPOLL_INTERVAL=[0-9]+' "$CUTOVER_WORKFLOW" || true)
QDG_STOP_COUNT=$(printf '%s\n' "$DG_INNGEST_UNIT" | grep -cE '^TimeoutStopSec=[0-9]+' || true)
# #6921 D1b: the quiesce handler now runs a bounded capture BEFORE its stop, on the same
# deploy-status clock. Extracted by shape from the ONE `timeout --kill-after=K "${QUIESCE_CAPTURE_TIMEOUT:-N}"`
# invocation: N is the bound, K the SIGKILL grace timeout adds after it (both are wall clock the
# poll must cover). The `:-N` shape must occur exactly once in ci-deploy.sh (comments included).
# #8077 review: ANCHORED on the whole `timeout --kill-after=K "${QUIESCE_CAPTURE_TIMEOUT:-N}" ` shape
# (closing brace, quote and a space after N; a space after K). An unanchored `[0-9]+` read `120s`
# as 120 and `--kill-after=1m` as 1 — a unit suffix changes the wall clock by 60x while the guard
# stayed green. With the anchors a suffix breaks the shape, extraction is empty, and the guard fails.
QDG_CAP_SHAPE='timeout --kill-after=[0-9]+ "\$\{QUIESCE_CAPTURE_TIMEOUT:-[0-9]+\}" '
QDG_CAPTURE=$(grep -oE "$QDG_CAP_SHAPE" "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE ':-[0-9]+\}' | grep -oE '[0-9]+' || true)
QDG_CAPTURE_COUNT=$(grep -cE 'QUIESCE_CAPTURE_TIMEOUT:-' "$DEPLOY_SCRIPT" || true)
QDG_KILL_AFTER=$(grep -oE "$QDG_CAP_SHAPE" "$DEPLOY_SCRIPT" | sed -n '1p' | grep -oE '^timeout --kill-after=[0-9]+ ' | grep -oE '[0-9]+' || true)
# The peer fan-out runs on the SAME deploy-status clock after the verify: one
# `curl … --max-time T` per peer inside fan_out_to_peers. T is extracted by shape from that
# function's body (exactly one `--max-time <int> ` there). PEERS is hardcoded to 1: the peer list is
# SOLEUR_DEPLOY_PEERS, rendered at apply time from the web host set (web-2 is the only peer today),
# not a literal in this repo. Raise QDG_PEERS in lockstep when a third web host joins.
QDG_PEERS=1
QDG_FANOUT_BODY=$(awk '/^fan_out_to_peers\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$DEPLOY_SCRIPT")
QDG_FANOUT=$(printf '%s\n' "$QDG_FANOUT_BODY" | grep -oE 'curl [^#]*--max-time [0-9]+ ' | grep -oE -- '--max-time [0-9]+ $' | grep -oE '[0-9]+' || true)
QDG_FANOUT_COUNT=$(printf '%s\n' "$QDG_FANOUT_BODY" | grep -cE -- '--max-time' || true)
QDG_OK=1
QDG_WHY=""
for pair in "attempts:$QDG_ATTEMPTS" "interval:$QDG_INTERVAL" "stop:$QDG_STOP" "qmax:$QDG_MAX_POLLS" "qint:$QDG_POLL_INTERVAL" "capture:$QDG_CAPTURE" "kill_after:$QDG_KILL_AFTER" "fanout:$QDG_FANOUT"; do
  if ! [[ "${pair#*:}" =~ ^[0-9]+$ ]]; then QDG_OK=0; QDG_WHY="non-integer extraction: ${pair%%:*}"; fi
done
for pair in "attempts:$QDG_ATTEMPTS_COUNT" "interval:$QDG_INTERVAL_COUNT" "stop:$QDG_STOP_COUNT" "qmax:$QDG_MAX_POLLS_COUNT" "qint:$QDG_POLL_INTERVAL_COUNT" "capture:$QDG_CAPTURE_COUNT" "fanout:$QDG_FANOUT_COUNT"; do
  if [[ "$QDG_OK" -eq 1 && "${pair#*:}" -ne 1 ]]; then QDG_OK=0; QDG_WHY="expected exactly one match for ${pair%%:*} (got ${pair#*:})"; fi
done
QDG_LEFT=""; QDG_RIGHT=""
if [[ "$QDG_OK" -eq 1 ]]; then
  QDG_LEFT=$((QDG_MAX_POLLS * QDG_POLL_INTERVAL))
  QDG_RIGHT=$((QDG_ATTEMPTS * (QDG_INTERVAL + 5) + QDG_STOP + QDG_CAPTURE + QDG_KILL_AFTER + QDG_PEERS * QDG_FANOUT + 60))
  if [[ "$QDG_LEFT" -lt "$QDG_RIGHT" ]]; then QDG_OK=0; QDG_WHY="quiesce-web poll window ${QDG_LEFT}s < host worst case ${QDG_RIGHT}s"; fi
fi
if [[ "$QDG_OK" -eq 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: op=quiesce-web poll window (${QDG_LEFT}s) covers host quiesce worst case (${QDG_RIGHT}s) — #6178 drift guard"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: quiesce-web poll drift guard (#6178): $QDG_WHY (attempts=$QDG_ATTEMPTS interval=$QDG_INTERVAL stop=$QDG_STOP capture=$QDG_CAPTURE kill_after=$QDG_KILL_AFTER fanout=${QDG_PEERS}x$QDG_FANOUT QMAX_POLLS=$QDG_MAX_POLLS QPOLL_INTERVAL=$QDG_POLL_INTERVAL; files: ci-deploy.sh, inngest-bootstrap.sh, scripts/cutover-inngest.sh)"
fi

# #8077 Guard 2 #6c (review rewrite) — PINNED PER-FILE INVENTORY of every line that can START
# inngest-server. The previous row accepted a hit when the quiesced predicate appeared anywhere in
# the 30 lines above it — a heuristic an unrelated `disabled` literal satisfied. This row enumerates
# instead and pins the per-file count, so ANY new start writer (or a moved one) reds here, naming
# its file, and the author must add the quiesce-state gate plus a behavioural row for it.
#   Inventory A: `systemctl [flags] start|restart|enable|try-restart|reload-or-restart [flags]
#                inngest-server[.service]` (a logged message quoting the verb counts too — the pin
#                is a change detector, not a writer classifier).
#   Inventory B: variable-unit forms `systemctl[_cmd] [flags] start|restart [flags] "$…` — a unit
#                list that could come to include inngest-server.
# Scope: apps/web-platform/infra, scripts, .github. Excluded: *.test.sh, the sourced
# ci-deploy-test-*.sh fragments (test bytes by construction), *.md, comment lines,
# sudoers grants (Cmnd_Alias lines, *sudoers* files) — permissions, not writers.
# How each pinned writer is gated (and where its behavioural row lives):
#   ci-deploy.sh             restart → inngest_quiesce_state refusal (rows above); enable/start →
#                            the op=rollback re-arm, the ONE start allowed on a quiesced unit (rows above)
#   inngest-bootstrap.sh     reached only through ci-deploy's gated `deploy inngest` arm (rows above)
#   inngest-wiped-volume-verify.sh  shape gate, quiesced_refused (named row below + its own suite)
#   workspaces-cutover.sh    reconcile + dead-man shape gates (named row below + its own suite)
#   inngest-cutover-flip.sh / inngest-redis-bootstrap.sh  variable units on the DEDICATED host / redis
#   git-data-luks-reopen.sh  (#8210) `systemctl start "$_munit"` on the GIT-DATA host, where no
#                            inngest-server unit exists; and the variable is provably never it:
#                            `_munit=$(systemd-escape -p --suffix=mount "$TARGET")` with TARGET
#                            allow-listed to /mnt/git-data|/mnt/git-data-luks two lines earlier
#                            (git-data-luks-reopen.test.sh S11c pins the case). A `.mount` unit
#                            cannot be inngest-server.service. Pinned as a change detector.
QI_RE_A='systemctl([[:space:]]+-{1,2}[A-Za-z][A-Za-z-]*)*[[:space:]]+(start|restart|enable|try-restart|reload-or-restart)([[:space:]]+-{1,2}[A-Za-z][A-Za-z-]*)*[[:space:]]+inngest-server(\.service)?([^-A-Za-z0-9_.]|\.service|$)'
QI_RE_B='systemctl(_cmd)?([[:space:]]+-{1,2}[A-Za-z][A-Za-z-]*)*[[:space:]]+(start|restart)([[:space:]]+-{1,2}[A-Za-z][A-Za-z-]*)*[[:space:]]+"\$'
# shellcheck disable=SC2034  # read through qi_inventory's nameref
declare -A QI_PIN_A=(
  [apps/web-platform/infra/ci-deploy.sh]=6
  [apps/web-platform/infra/inngest-bootstrap.sh]=2
  [apps/web-platform/infra/inngest-wiped-volume-verify.sh]=1
  [apps/web-platform/infra/workspaces-cutover.sh]=2
)
# shellcheck disable=SC2034  # read through qi_inventory's nameref
declare -A QI_PIN_B=(
  [apps/web-platform/infra/inngest-cutover-flip.sh]=1
  [apps/web-platform/infra/inngest-redis-bootstrap.sh]=1
  [apps/web-platform/infra/workspaces-cutover.sh]=2
  # (#6894 inngest-luks-cutover.sh's single variable-unit resume was pinned here until the script was retired, #10112.)
  [apps/web-platform/infra/git-data-luks-reopen.sh]=1
  # #8562 cloud-init-inngest.yml — ONE variable-unit start, in soleur-inngest-provision's on_exit.
  # It restores the cutover-FSM timers the provision attempt paused. `_fsm_timers_stopped` is
  # built only from `inngest-cutover-flip.timer`, and only if it was `active`
  # before the stop. So the variable is provably never
  # inngest-server, and it never starts a timer that was not already running. Behavioural rows:
  # cloud-init-inngest-provision-unit.test.sh G2-r15 ("the failed attempt restarts the flip
  # timer") and G2-r17 (a flip timer that was inactive is not started). Pinned as a change detector.
  [apps/web-platform/infra/cloud-init-inngest.yml]=1
  # #9123 workspaces-luks-reopen.sh — the web-1 sibling of the #8210 git-data line above:
  # `systemctl start "$_munit"` where `_munit=$(systemd-escape -p --suffix=mount "$TARGET")`
  # with TARGET allow-listed to /mnt/data — a `.mount` unit is provably never
  # inngest-server.service, and web-1 carries no inngest-server unit regardless. Pinned as a
  # change detector.
  [apps/web-platform/infra/workspaces-luks-reopen.sh]=1
)
QS_REPO="$SCRIPT_DIR/../../.."
# qi_inventory <regex> <pin-array-name> <label>: sets QI_BAD (appends) and QI_SEEN (hit count).
qi_inventory() {
  local re="$1" label="$3" hits rc=0 qf
  local -n pins="$2"
  hits=$(git -C "$QS_REPO" grep -nE "$re" -- apps/web-platform/infra scripts .github 2>/dev/null) || rc=$?
  if [[ "$rc" -gt 1 ]]; then QI_BAD="${QI_BAD} [$label] git-grep-rc=$rc"; return 0; fi
  declare -A got=()
  while IFS= read -r h; do
    [[ -n "$h" ]] || continue
    qf="${h%%:*}"
    case "$qf" in *.test.sh|apps/web-platform/infra/ci-deploy-test-*.sh|*.md|*sudoers*) continue ;; esac
    local text="${h#*:}"; text="${text#*:}"
    if [[ "$text" =~ ^[[:space:]]*# ]] || [[ "$text" == *Cmnd_Alias* ]]; then continue; fi
    got[$qf]=$(( ${got[$qf]:-0} + 1 ))
    QI_SEEN=$((QI_SEEN + 1))
  done <<< "$hits"
  for qf in "${!got[@]}"; do
    if [[ -z "${pins[$qf]+x}" ]]; then
      QI_BAD="${QI_BAD}"$'\n'"        [$label] $qf: ${got[$qf]} NEW start writer line(s) of inngest-server — add the inngest_quiesce_state gate (a start on a quiesced/disabled unit re-arms the web scheduler mid-cutover) plus a behavioural row proving it refuses, then pin the file here"
    elif [[ "${got[$qf]}" -ne "${pins[$qf]}" ]]; then
      QI_BAD="${QI_BAD}"$'\n'"        [$label] $qf: ${got[$qf]} start writer line(s), pinned ${pins[$qf]} — a writer was added/moved/removed: gate any new one on the quiesce state, add a behavioural row, then update the pin"
    fi
  done
  for qf in "${!pins[@]}"; do
    if [[ -z "${got[$qf]+x}" ]]; then
      QI_BAD="${QI_BAD}"$'\n'"        [$label] $qf: 0 start writer lines, pinned ${pins[$qf]} — the inventory lost a writer (renamed file? changed verb shape?); re-derive the pin"
    fi
  done
}
QI_BAD=""; QI_SEEN=0
qi_inventory "$QI_RE_A" QI_PIN_A "unit=inngest-server"
qi_inventory "$QI_RE_B" QI_PIN_B "variable-unit"
TOTAL=$((TOTAL + 1))
# 15 -> 16 at #6894: inngest-luks-cutover.sh's single variable-unit resume (see QI_PIN_B).
# 16 -> 17 at #8210: git-data-luks-reopen.sh's mount-unit start (see QI_PIN_B).
# 17 -> 18 at #8562: cloud-init-inngest.yml's FSM-timer restore (see QI_PIN_B).
# 18 -> 19 at #9123: workspaces-luks-reopen.sh's mount-unit start (see QI_PIN_B).
# 19 -> 18 at #10112: inngest-luks-cutover.sh (the 15 -> 16 line above) is retired with the cutover trio.
if [[ -z "$QI_BAD" && "$QI_SEEN" -eq 18 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: inngest-server start-writer inventory matches the per-file pins ($QI_SEEN lines across 9 files) (Guard 2 #6c)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: inngest-server start-writer inventory drifted (seen=$QI_SEEN, pinned total 18):${QI_BAD:- <per-file counts match but the total does not>}"
fi
# Positive control: the inventory regex still MATCHES the flag-bearing forms it claims to cover
# (a regex that silently matched nothing would pin an empty inventory as green).
QI_CTRL_OK=1
for qi_line in 'sudo /usr/bin/systemctl restart inngest-server.service' 'systemctl --no-block start inngest-server' \
               'systemctl enable --now inngest-server.service' 'systemctl try-restart inngest-server' 'systemctl reload-or-restart inngest-server.service; x'; do
  if ! grep -qE "$QI_RE_A" <<< "$qi_line"; then QI_CTRL_OK=0; fi
done
for qi_line in 'systemctl start inngest-server-probe.service' 'systemctl stop inngest-server.service' 'systemctl is-enabled inngest-server.service'; do
  if grep -qE "$QI_RE_A" <<< "$qi_line"; then QI_CTRL_OK=0; fi
done
for qi_line in 'systemctl_cmd start "$SERVER_UNIT"' 'systemctl --no-block restart "${u}.timer"'; do
  if ! grep -qE "$QI_RE_B" <<< "$qi_line"; then QI_CTRL_OK=0; fi
done
TOTAL=$((TOTAL + 1))
if [[ "$QI_CTRL_OK" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: start-writer inventory regexes match the flag-bearing forms and reject stop/is-enabled/-probe units (positive control)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: start-writer inventory regex control — a covered form no longer matches or an excluded one does"
fi
unset qi_line QI_CTRL_OK QI_SEEN

# #8077 review task 3.5 — BYTE-IDENTICAL parity of inngest_quiesce_state() (contract §2). The
# definitions are DERIVED, not listed: every non-test apps/web-platform/infra/*.sh defining it.
# Fewer than 3 is a failure (ci-deploy.sh, inngest-inventory.sh, inngest-rearm-reminders.sh must all
# carry it), and every body — from `inngest_quiesce_state() {` to the closing `^}` — must hash equal.
QP_BAD=""; QP_N=0; QP_REF=""; QP_FILES=""
while IFS= read -r qp_path; do
  case "$qp_path" in *.test.sh) continue ;; esac
  qp_count=$(grep -cE '^inngest_quiesce_state\(\) \{$' "$qp_path" || true)
  if [[ "$qp_count" -ne 1 ]]; then QP_BAD="${QP_BAD} $(basename "$qp_path"):definitions=$qp_count"; continue; fi
  qp_body=$(awk '/^inngest_quiesce_state\(\) \{$/{f=1} f{print} f&&/^}$/{exit}' "$qp_path")
  qp_sha=$(printf '%s\n' "$qp_body" | sha256sum | awk '{print $1}')
  QP_N=$((QP_N + 1)); QP_FILES="${QP_FILES} $(basename "$qp_path")"
  if [[ -z "$qp_body" || "$(printf '%s\n' "$qp_body" | tail -1)" != "}" ]]; then QP_BAD="${QP_BAD} $(basename "$qp_path"):unterminated-body"; continue; fi
  if [[ -z "$QP_REF" ]]; then QP_REF="$qp_sha"; elif [[ "$qp_sha" != "$QP_REF" ]]; then QP_BAD="${QP_BAD} $(basename "$qp_path"):body-differs(sha=${qp_sha:0:12} ref=${QP_REF:0:12})"; fi
done < <(grep -lE '^inngest_quiesce_state\(\) \{$' "$SCRIPT_DIR"/*.sh 2>/dev/null || true)
TOTAL=$((TOTAL + 1))
if [[ "$QP_N" -ge 3 && -z "$QP_BAD" ]] && [[ " $QP_FILES " == *" ci-deploy.sh "* && " $QP_FILES " == *" inngest-inventory.sh "* && " $QP_FILES " == *" inngest-rearm-reminders.sh "* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: inngest_quiesce_state() is byte-identical across $QP_N definitions:$QP_FILES (contract §2)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: inngest_quiesce_state() parity (contract §2): found $QP_N definition(s) [${QP_FILES# }], need >= 3 incl. ci-deploy.sh, inngest-inventory.sh, inngest-rearm-reminders.sh, all byte-identical:${QP_BAD:- <missing file>}"
fi
unset qp_path qp_count qp_body qp_sha QP_N QP_REF QP_FILES QP_BAD

# Contract §3 named rows: the two scripts that keep the SHAPE-ONLY guard (no marker) still carry it,
# and it still precedes their start. (Owned elsewhere; their own suites prove the behaviour — this
# pins that the start writer the inventory above counts is still behind the guard.)
QW_F="$SCRIPT_DIR/inngest-wiped-volume-verify.sh"
QW_GATE=$(grep -nE '\( "\$unit_active" == inactive \|\| "\$unit_active" == failed \) && "\$unit_enabled" == disabled' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
QW_ABORT=$(grep -nE 'abort "quiesced_refused"' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
QW_START=$(grep -nE '^[^#]*systemctl start inngest-server\.service' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
TOTAL=$((TOTAL + 1))
if [[ -n "$QW_GATE" && -n "$QW_ABORT" && -n "$QW_START" && "$QW_GATE" -lt "$QW_ABORT" && "$QW_ABORT" -lt "$QW_START" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: inngest-wiped-volume-verify.sh keeps its shape-only quiesced_refused gate ahead of its start (contract §3)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: inngest-wiped-volume-verify.sh shape-only gate (contract §3): gate_line=${QW_GATE:-<none>} abort_line=${QW_ABORT:-<none>} start_line=${QW_START:-<none>} — need gate < abort < start"
fi
QW_F="$SCRIPT_DIR/workspaces-cutover.sh"
# reconcile: an is-enabled == disabled test ahead of the plain start; dead-man: `= disabled ] || systemctl start` in the sh -c string.
QW_REC_GATE=$(grep -nE '^[^#]*"\$\(systemctl is-enabled inngest-server\.service[^)]*\)" = disabled' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
QW_REC_START=$(grep -nE '^[[:space:]]*systemctl start inngest-server\.service' "$QW_F" 2>/dev/null | head -1 | cut -d: -f1) || true
QW_DEADMAN=$(grep -cE 'is-enabled inngest-server\.service 2>/dev/null\)\\?" = disabled \] \|\| systemctl start inngest-server\.service' "$QW_F" 2>/dev/null || true)
TOTAL=$((TOTAL + 1))
if [[ -n "$QW_REC_GATE" && -n "$QW_REC_START" && "$QW_REC_GATE" -lt "$QW_REC_START" && "$QW_DEADMAN" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: workspaces-cutover.sh keeps its shape-only disabled guards on the reconcile start and the dead-man start (contract §3)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: workspaces-cutover.sh shape-only guards (contract §3): reconcile gate_line=${QW_REC_GATE:-<none>} start_line=${QW_REC_START:-<none>} dead-man guarded starts=$QW_DEADMAN (need gate < start and exactly 1)"
fi
unset QW_F QW_GATE QW_ABORT QW_START QW_REC_GATE QW_REC_START QW_DEADMAN

echo ""
echo "--- Container memory caps (#5417 AC3) ---"

# Both docker-run blocks (canary --restart no, prod --restart unless-stopped)
# must carry --memory + --memory-swap + --init so a heavy-cron memory spike
# becomes a deterministic cgroup-OOM of the container instead of an arbitrary
# HOST-OOM victim. Source-grep gate (the AC3 verification shape): mutating any
# flag out of ci-deploy.sh fails this. Counts assert BOTH sites are covered.
TOTAL=$((TOTAL + 1))
MEM_FLAG_COUNT=$(grep -cE -- '--memory "\$(PROD|CANARY)_MEMORY_CAP"' "$DEPLOY_SCRIPT" || true)
SWAP_FLAG_COUNT=$(grep -cE -- '--memory-swap "\$(PROD|CANARY)_MEMORY_CAP"' "$DEPLOY_SCRIPT" || true)
INIT_FLAG_COUNT=$(grep -cE -- '^[[:space:]]+--init \\' "$DEPLOY_SCRIPT" || true)
# Both docker runs pass a COMPOSED NODE_OPTIONS carrying our heap cap (the #5417 append-to-a-
# Doppler-value lever is retired under #8609: the overlay refuses any prd NODE_* but NODE_ENV).
# Assert both call-sites use the composed var AND that each composed var sets the heap cap.
NODE_OPT_COUNT=$(grep -cE -- '-e NODE_OPTIONS="\$(PROD|CANARY)_NODE_OPTIONS"' "$DEPLOY_SCRIPT" || true)
NODE_OPT_COMPOSE_COUNT=$(grep -cE -- '^[[:space:]]+(PROD|CANARY)_NODE_OPTIONS=.*--max-old-space-size=\$(PROD|CANARY)_NODE_MAX_OLD_SPACE_MB' "$DEPLOY_SCRIPT" || true)
CAP_CONST_COUNT=$(grep -cE '^readonly (PROD_MEMORY_CAP|CANARY_MEMORY_CAP|PROD_NODE_MAX_OLD_SPACE_MB|CANARY_NODE_MAX_OLD_SPACE_MB)=' "$DEPLOY_SCRIPT" || true)
if [[ "$MEM_FLAG_COUNT" -eq 2 && "$SWAP_FLAG_COUNT" -eq 2 && "$INIT_FLAG_COUNT" -eq 2 \
   && "$NODE_OPT_COUNT" -eq 2 && "$NODE_OPT_COMPOSE_COUNT" -eq 2 && "$CAP_CONST_COUNT" -eq 4 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: prod+canary docker run carry --memory/--memory-swap/--init from named caps; both set --max-old-space-size below the cap (#5417 AC1/AC3)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: memory-cap source gate (mem=$MEM_FLAG_COUNT/2 swap=$SWAP_FLAG_COUNT/2 init=$INIT_FLAG_COUNT/2 node_opt=$NODE_OPT_COUNT/2 compose=$NODE_OPT_COMPOSE_COUNT/2 consts=$CAP_CONST_COUNT/4; file: ci-deploy.sh)"
fi

echo ""
echo "--- #5547 Gap 1: existing-host deploy stages the durable Redis assets ---"
# The existing-host deploy path runs inngest-bootstrap.sh DIRECTLY on the host
# (the Alpine extract container has no systemctl), bypassing the OCI image
# ENTRYPOINT that stages /tmp/inngest-redis.* on the fresh-host cloud-init path.
# So ci-deploy.sh's `case "inngest")` MUST docker-cp the three Redis assets to
# the /tmp staging path itself, or inngest-bootstrap.sh's Redis-install guard
# (`[[ -f /tmp/inngest-redis.conf && ... ]]`) is always false → Redis never
# installed → the durable ExecStart crash-loops (#5547 Gap 1).
# Per-asset line-start greps (NOT a `grep -c >= 3`, which a WHY-comment naming
# inngest-redis would inflate — AC1).
TOTAL=$((TOTAL + 1))
G1_CONF=$(grep -cE '^[[:space:]]*docker cp .*inngest-redis\.conf' "$DEPLOY_SCRIPT" || true)
G1_SERVICE=$(grep -cE '^[[:space:]]*docker cp .*inngest-redis\.service' "$DEPLOY_SCRIPT" || true)
G1_BOOTSTRAP=$(grep -cE '^[[:space:]]*docker cp .*inngest-redis-bootstrap\.sh' "$DEPLOY_SCRIPT" || true)
if [[ "$G1_CONF" -ge 1 && "$G1_SERVICE" -ge 1 && "$G1_BOOTSTRAP" -ge 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: ci-deploy.sh stages inngest-redis.{conf,service} + inngest-redis-bootstrap.sh to /tmp (#5547 Gap 1 / AC1)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: ci-deploy.sh must docker cp all three Redis assets in case inngest (conf=$G1_CONF service=$G1_SERVICE bootstrap=$G1_BOOTSTRAP; file: ci-deploy.sh / #5547 AC1)"
fi

echo ""
echo "--- #5547 Gap 3: verify_inngest_health degraded advisory + success_degraded_durability ---"
# Source-scoped (runtime-driving the deploy path is out of scope per the #4652
# AC3 wiring comment above). AC5 — verify_inngest_health emits a degraded
# ADVISORY (NOT return 1) via `logger -t "$LOG_TAG"` when the ExecStart lacks the
# durable sentinel (the SQLite-only fail-safe), while the durable FAIL branch
# (inngest-redis not active) still `return 1`. #5560: the "--redis-uri absent" FAIL
# branch was REMOVED — the postgres/redis URIs are env-delivered now, so the only
# durable-failure signal on argv is the sentinel + the redis-service-active check.
VIH_FN=$(awk '/^verify_inngest_health\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")
VIH_ADVISORY=$(printf '%s\n' "$VIH_FN" | grep -cE 'logger -t "\$LOG_TAG" "INNGEST_DURABLE: advisory' || true)
VIH_FAIL_NOT_ACTIVE=$(printf '%s\n' "$VIH_FN" | grep -cE 'INNGEST_DURABLE: FAIL .*not active' || true)
VIH_SENTINEL=$(printf '%s\n' "$VIH_FN" | grep -cF -- '--postgres-max-open-conns' || true)
# Negative: the removed --redis-uri-absent FAIL branch must NOT reappear (it would
# be dead code — redis-uri is never on argv after #5560).
VIH_FAIL_NO_REDIS=$(printf '%s\n' "$VIH_FN" | grep -cE 'INNGEST_DURABLE: FAIL .*--redis-uri absent' || true)
TOTAL=$((TOTAL + 1))
if [[ "$VIH_ADVISORY" -ge 1 && "$VIH_FAIL_NOT_ACTIVE" -ge 1 && "$VIH_SENTINEL" -ge 1 && "$VIH_FAIL_NO_REDIS" -eq 0 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: verify_inngest_health emits degraded advisory + redis-not-active FAIL, keys on --postgres-max-open-conns sentinel, no dead --redis-uri-absent branch (#5547 AC5 / #5560)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: AC5 (advisory=$VIH_ADVISORY fail_not_active=$VIH_FAIL_NOT_ACTIVE sentinel=$VIH_SENTINEL dead_redis_branch=$VIH_FAIL_NO_REDIS; verify_inngest_health in ci-deploy.sh)"
fi

# AC5b — on a 0-exit bootstrap that left inngest on the SQLite-only ExecStart,
# the case "inngest") block writes final_write_state 0 "success_degraded_durability"
# (NOT plain "success") so /hooks/deploy-status .reason distinguishes a degraded
# deploy from a healthy durable one. Detection re-derives from the WRITTEN
# ExecStart via a case-local `inngest_exec_start=` (verify_inngest_health uses a
# `local exec_start=`, so this name is unique to the deploy arm).
G3_REASON=$(grep -cE 'final_write_state 0 "success_degraded_durability"' "$DEPLOY_SCRIPT" || true)
G3_DETECT=$(grep -cE 'inngest_exec_start=' "$DEPLOY_SCRIPT" || true)
TOTAL=$((TOTAL + 1))
if [[ "$G3_REASON" -ge 1 && "$G3_DETECT" -ge 1 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: case inngest writes success_degraded_durability on a degraded 0-exit deploy (#5547 AC5b)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: AC5b (degraded_reason=$G3_REASON detect=$G3_DETECT; file: ci-deploy.sh)"
fi

echo ""
echo "--- Cron drain (#5669 / ADR-078) ---"

# This section drives real (mocked) deploys whose runners return non-zero on the
# negative paths (L2) and uses grep|head extractions that SIGPIPE under
# `set -o pipefail`; turn errexit/pipefail off for the section (each test below
# reports PASS/FAIL explicitly, so errexit adds no safety here).
set +e +o pipefail

# T6 (AC4c memory-dwell): inside the swap success branch the canary is
# stopped+removed BEFORE the `while cron_in_flight` drain loop, so the up-to-70min
# drain wait does not hold the 1536m canary resident on the 8GB host. Source-order
# assertion scoped to the swap block (the stale-canary cleanup in the canary-start
# block far above is a false match otherwise).
TOTAL=$((TOTAL + 1))
# `f &&` guards the exit rule so the same literal in the top-of-file comment does
# not terminate awk before the swap section begins.
SWAP_BLOCK=$(awk '/SUCCESS: swap canary to production/{f=1} f{print} f && /docker stop --time=12 soleur-web-platform/{exit}' "$DEPLOY_SCRIPT")
T6_CANARY=$(printf '%s\n' "$SWAP_BLOCK" | grep -nE 'docker stop soleur-web-platform-canary' | sed -n '1p' | cut -d: -f1)
T6_DRAIN=$(printf '%s\n' "$SWAP_BLOCK" | grep -nE 'while cron_in_flight' | sed -n '1p' | cut -d: -f1)
if [[ -n "$T6_CANARY" && -n "$T6_DRAIN" && "$T6_CANARY" -lt "$T6_DRAIN" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T6 canary torn down before the drain loop in the swap branch (memory-dwell fix)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T6 canary-before-drain ordering (canary=$T6_CANARY drain=$T6_DRAIN; file: ci-deploy.sh)"
fi

# T7 (AC4d probe own timeout): cron_in_flight wraps the pool-agnostic detection
# probe in its own `timeout "${CRON_DRAIN_PROBE_TIMEOUT}"` so a hung docker exec
# cannot extend the drain past the wall-clock (G5).
TOTAL=$((TOTAL + 1))
T7_FN=$(awk '/^cron_in_flight\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT")
if printf '%s' "$T7_FN" | grep -cF 'timeout "${CRON_DRAIN_PROBE_TIMEOUT}"' >/dev/null \
   && printf '%s' "$T7_FN" | grep -cF 'pgrep -f "claude"' >/dev/null; then
  PASS=$((PASS + 1))
  echo "  PASS: T7 cron_in_flight is pool-agnostic (pgrep -f claude) with its own probe timeout"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T7 cron_in_flight probe shape (file: ci-deploy.sh)"
fi

# T9 (AC1): CRON_DRAIN_TIMEOUT default ≥ MAX per-function maxTurnDurationMs, so
# the longest cron (cron-growth-audit, 70min) survives the drain rather than being
# killed by the timeout. Re-derives the max from the actual function source — a
# future cron raising its ceiling above the drain default fails this gate.
TOTAL=$((TOTAL + 1))
FN_DIR="$(dirname "$DEPLOY_SCRIPT")/../server/inngest/functions"
T9_MAX_MIN=$(grep -rhoE 'MAX_TURN_DURATION_MS = [0-9]+ \* 60 \* 1000' "$FN_DIR" 2>/dev/null \
  | grep -oE '= [0-9]+ \*' | grep -oE '[0-9]+' | sort -n | tail -1)
T9_DRAIN_DEFAULT=$(grep -oE 'CRON_DRAIN_TIMEOUT:-[0-9]+' "$DEPLOY_SCRIPT" | grep -oE '[0-9]+$')
if [[ -n "$T9_MAX_MIN" && -n "$T9_DRAIN_DEFAULT" && "$T9_DRAIN_DEFAULT" -ge $(( T9_MAX_MIN * 60 )) ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T9 CRON_DRAIN_TIMEOUT default ${T9_DRAIN_DEFAULT}s ≥ max per-function ceiling ${T9_MAX_MIN}min ($(( T9_MAX_MIN * 60 ))s)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T9 drain default ${T9_DRAIN_DEFAULT}s < max ceiling ${T9_MAX_MIN}min (raise CRON_DRAIN_TIMEOUT)"
fi

# T-PARITY (#5669 cross-language drift guard): the lease basename is replicated in
# bash (ci-deploy.sh CRON_DEPLOY_LEASE_FILE default path) AND TypeScript
# (_cron-shared.ts DEPLOY_LEASE_BASENAME). The host writes the file and the
# container substrate reads it; a silent divergence reopens the start-race while
# both sides' own tests stay green. Assert they agree.
TOTAL=$((TOTAL + 1))
PARITY_SHARED="$(dirname "$DEPLOY_SCRIPT")/../server/inngest/functions/_cron-shared.ts"
BASH_LEASE_BASENAME=$(grep -oE 'CRON_DEPLOY_LEASE_FILE:-[^}]+' "$DEPLOY_SCRIPT" | sed -E 's#.*/##')
TS_LEASE_BASENAME=$(grep -oE 'DEPLOY_LEASE_BASENAME = "[^"]+"' "$PARITY_SHARED" | sed -E 's/.*"([^"]+)"/\1/')
if [[ -n "$BASH_LEASE_BASENAME" && "$BASH_LEASE_BASENAME" == "$TS_LEASE_BASENAME" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T-PARITY lease basename agrees across bash + TS ('$BASH_LEASE_BASENAME')"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T-PARITY lease basename drift (ci-deploy.sh='$BASH_LEASE_BASENAME' vs _cron-shared.ts='$TS_LEASE_BASENAME')"
fi

# T-WALLCLOCK (pattern review): the wrapper / IN_FLIGHT_CEILING_S wall-clock must
# stay >= CRON_DRAIN_TIMEOUT + overhead, else the wrapper SIGKILLs ci-deploy.sh
# mid-drain (killing the very cron the drain protects). T9 ties CRON_DRAIN_TIMEOUT
# UP to the cron ceiling; this ties it UNDER the wall-clock — so a future ceiling
# raise that lifts the drain default can't silently exceed the wrapper budget while
# T6/T9/wrapper-Test-6 all stay green.
TOTAL=$((TOTAL + 1))
WC_YML="$(dirname "$DEPLOY_SCRIPT")/../../../.github/workflows/web-platform-release.yml"
WC_CEILING=$(grep -oE 'IN_FLIGHT_CEILING_S:[[:space:]]*[0-9]+' "$WC_YML" 2>/dev/null | grep -oE '[0-9]+$' | sed -n '1p')
WC_DRAIN=$(grep -oE 'CRON_DRAIN_TIMEOUT:-[0-9]+' "$DEPLOY_SCRIPT" | grep -oE '[0-9]+$')
WC_MARGIN=300
if [[ -n "$WC_CEILING" && -n "$WC_DRAIN" && $(( WC_CEILING - WC_DRAIN )) -ge "$WC_MARGIN" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T-WALLCLOCK IN_FLIGHT_CEILING_S ${WC_CEILING}s − CRON_DRAIN_TIMEOUT ${WC_DRAIN}s ≥ ${WC_MARGIN}s overhead"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T-WALLCLOCK wall-clock ${WC_CEILING}s − drain ${WC_DRAIN}s < ${WC_MARGIN}s margin (wrapper would SIGKILL mid-drain)"
fi

# T-LEASE-ORDER (test-design review): the lease MUST be written BEFORE the drain
# loop and the prod stop — that ordering is what closes the start-race (a new run
# launching claude into the about-to-die container while the loop drains). Source
# order: lease write < `while cron_in_flight` < `docker stop --time=12`.
TOTAL=$((TOTAL + 1))
LO_BLOCK=$(awk '/SUCCESS: swap canary to production/{f=1} f{print} f && /docker stop --time=12 soleur-web-platform/{exit}' "$DEPLOY_SCRIPT")
LO_LEASE=$(printf '%s\n' "$LO_BLOCK" | grep -nE ': > "\$CRON_DEPLOY_LEASE_FILE"' | sed -n '1p' | cut -d: -f1)
LO_DRAIN=$(printf '%s\n' "$LO_BLOCK" | grep -nE 'while cron_in_flight' | sed -n '1p' | cut -d: -f1)
if [[ -n "$LO_LEASE" && -n "$LO_DRAIN" && "$LO_LEASE" -lt "$LO_DRAIN" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T-LEASE-ORDER lease written (L$LO_LEASE) before drain loop (L$LO_DRAIN) — start-race closed"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T-LEASE-ORDER lease-write/drain ordering (lease=$LO_LEASE drain=$LO_DRAIN)"
fi

# T1 (AC1): with a cron in flight for N polls then gone, the drain loops until the
# probe goes false (counter drains to 0), does NOT time out, and clears the lease
# on success.
TOTAL=$((TOTAL + 1))
DTMP=$(mktemp -d)
echo 3 > "$DTMP/inflight"
export CRON_DEPLOY_LEASE_FILE="$DTMP/lease" CRON_DRAIN_STATE_FILE="$DTMP/state.json" \
  MOCK_CRON_INFLIGHT_FILE="$DTMP/inflight" CRON_DRAIN_POLL=0
T1_OUT=$(run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && T1_RC=0 || T1_RC=$?
unset CRON_DEPLOY_LEASE_FILE CRON_DRAIN_STATE_FILE MOCK_CRON_INFLIGHT_FILE CRON_DRAIN_POLL
T1_TIMED=$(jq -r '.cron_drain_timed_out' "$DTMP/state.json" 2>/dev/null || echo "MISSING")
T1_LEFT=$(cat "$DTMP/inflight" 2>/dev/null || echo "MISSING")
T1_LEASE=$([[ -f "$DTMP/lease" ]] && echo yes || echo no)
if [[ "$T1_RC" -eq 0 && "$T1_TIMED" == "false" && "$T1_LEFT" == "0" && "$T1_LEASE" == "no" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T1 drain waited for in-flight cron (counter→0), no timeout, lease cleared on success"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T1 (rc=$T1_RC timed_out=$T1_TIMED inflight_left=$T1_LEFT lease_present=$T1_LEASE)"
fi
rm -rf "$DTMP"

# T3 (AC3 no-cron fast path): no claude in flight → zero-wait drain, immediate
# stop, no timeout, lease cleared.
TOTAL=$((TOTAL + 1))
DTMP=$(mktemp -d)
export CRON_DEPLOY_LEASE_FILE="$DTMP/lease" CRON_DRAIN_STATE_FILE="$DTMP/state.json" CRON_DRAIN_POLL=0
T3_OUT=$(run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && T3_RC=0 || T3_RC=$?
unset CRON_DEPLOY_LEASE_FILE CRON_DRAIN_STATE_FILE CRON_DRAIN_POLL
T3_TIMED=$(jq -r '.cron_drain_timed_out' "$DTMP/state.json" 2>/dev/null || echo "MISSING")
T3_WAIT=$(jq -r '.cron_drain_wait_secs' "$DTMP/state.json" 2>/dev/null || echo "MISSING")
# `^[0-9]+$` already excludes the never-reached -1 sentinel (no minus sign); the
# `-le 2` upper bound pins the no-cron FAST path (a single false probe, 0–1s of
# wall-clock tick) and excludes any real multi-second drain — without asserting a
# brittle exact 0 (the single docker-exec probe can cross a 1s boundary).
if [[ "$T3_RC" -eq 0 && "$T3_TIMED" == "false" && "$T3_WAIT" =~ ^[0-9]+$ && "$T3_WAIT" -le 2 ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T3 no-cron deploy: zero-wait drain (${T3_WAIT}s), no timeout"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T3 (rc=$T3_RC timed_out=$T3_TIMED wait=$T3_WAIT)"
fi
rm -rf "$DTMP"

# T2 (AC2 bounded, not infinite): a cron that never finishes is killed once the
# drain passes CRON_DRAIN_TIMEOUT — the state records cron_drain_timed_out=true and
# the deploy still proceeds (a drain timeout must NOT fail the deploy under set -e).
TOTAL=$((TOTAL + 1))
DTMP=$(mktemp -d)
echo 99 > "$DTMP/inflight"
export CRON_DEPLOY_LEASE_FILE="$DTMP/lease" CRON_DRAIN_STATE_FILE="$DTMP/state.json" \
  MOCK_CRON_INFLIGHT_FILE="$DTMP/inflight" CRON_DRAIN_TIMEOUT=0 CRON_DRAIN_POLL=0
T2_OUT=$(run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && T2_RC=0 || T2_RC=$?
unset CRON_DEPLOY_LEASE_FILE CRON_DRAIN_STATE_FILE MOCK_CRON_INFLIGHT_FILE CRON_DRAIN_TIMEOUT CRON_DRAIN_POLL
T2_TIMED=$(jq -r '.cron_drain_timed_out' "$DTMP/state.json" 2>/dev/null || echo "MISSING")
if [[ "$T2_RC" -eq 0 && "$T2_TIMED" == "true" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: T2 drain timeout sets cron_drain_timed_out=true and does not fail the deploy"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: T2 (rc=$T2_RC timed_out=$T2_TIMED)"
fi
rm -rf "$DTMP"

# L2 (lease lifecycle): on a FAILED swap (new prod run fails), the lease is NOT
# cleared — it is left for the substrate's TTL fail-open backstop (CTO guardrail
# 2). Proves the lease was written (exists) and that clear is gated on swap
# success (T1 proves the success-clear).
TOTAL=$((TOTAL + 1))
DTMP=$(mktemp -d)
export CRON_DEPLOY_LEASE_FILE="$DTMP/lease" CRON_DRAIN_STATE_FILE="$DTMP/state.json" \
  CRON_DRAIN_POLL=0 MOCK_DOCKER_RUN_FAIL_PROD=1
L2_OUT=$(run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && L2_RC=0 || L2_RC=$?
unset CRON_DEPLOY_LEASE_FILE CRON_DRAIN_STATE_FILE CRON_DRAIN_POLL MOCK_DOCKER_RUN_FAIL_PROD
L2_LEASE=$([[ -f "$DTMP/lease" ]] && echo yes || echo no)
if [[ "$L2_RC" -ne 0 && "$L2_LEASE" == "yes" ]]; then
  PASS=$((PASS + 1))
  echo "  PASS: L2 lease written + retained on swap failure (TTL backstop, not cleared)"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: L2 (rc=$L2_RC lease_present=$L2_LEASE; expected nonzero rc + lease retained)"
fi
rm -rf "$DTMP"

# --- #8036 1c: §1A (#6090) and #6400 AC1/AC2/AC14/AC4 are DELETED, not moved -----------------
# What stood here: four rows driving the host-side GHCR credential recovery machinery — §1A's
# "a stale baked token's login failed, so re-fetch from Doppler and retry the login", and #6400's
# pull-site sibling "the credential logs in but cannot pull, so re-fetch, relogin and retry the
# pull exactly once". Every one of them is gone with the code: there is no `docker login ghcr.io`,
# no `refetch_ghcr_and_relogin`, and no auth-denied leg in the pull helper.
#
# They are DELETED rather than re-pointed at zot, and the distinction matters. The #6525 transient
# rows WERE re-pointed, because the retry LOOP is registry-neutral and survives on the zot arm.
# These four are not: their subject is re-fetching a GHCR READ CREDENTIAL from Doppler, which has
# no zot equivalent (the zot gate reads its own cred once and degrades loudly if it cannot).
# Re-pointing them would have produced rows that pass while asserting nothing.
#
# AC4 ("recovery is GHCR-cred-scoped — does NOT fire on the zot leg") is worth naming separately:
# it asserted that a zot pull failure falls through to a GHCR fallback pull. That is the deleted
# branch itself, so the row's PASS condition is now a statement that the retirement did NOT
# happen. Its surviving half — a zot miss must not trigger a credential recovery — is subsumed by
# T-1c-6 and T-1c-13, which assert zero ghcr.io pulls on both arms.
#
# The residual-zero guard for all of this is T-1c-1; the token-hygiene property AC6 asserted is
# re-pointed onto the surviving zot login below.


echo ""
echo "--- FR-C1: the zot-pull-failure log line carries a bounded, single-line stderr tail ---"
# The zot arm captured $perr and then threw it away: it logged only the bare
# `IMAGE_PULL: zot pull failed for <ref> — falling back to GHCR`, so the one operator-visible
# record of WHY zot missed said nothing. On 2026-07-29 (v0.244.1) that silence is what sent the
# diagnosis at the tunnel instead of the registry. The GHCR arm already routes $perr through
# pull_failure_event's `tail -c 400`; this asserts the zot arm does the same.
#
# The fixture is deliberately MULTI-LINE and OVER-LONG because those are the two properties
# under test, and neither is reachable with a short single-line stderr:
#   - collapse: journald records are newline-delimited and Vector parses per line, so an
#     UNCOLLAPSED tail splits the record — MID/TAIL would land on a different line than the
#     marker. Requiring all three on ONE line is what discriminates collapse from no-collapse.
#   - bound: HEAD sits >400 bytes from the end, so `tail -c 400` must drop it.
# The HEAD assertion is a negative and would pass vacuously against today's no-reason code —
# it is only meaningful BECAUSE the MID/TAIL assertion proves content is present at all. Read
# the three together; individually the third proves nothing.
TFRC1=$(mktemp -d)
export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1
export MOCK_ZOT_PULL_FAIL_STDERR="ZOTSENTINELHEAD $(printf 'x%.0s' $(seq 1 500))
ZOTSENTINELMID failed to resolve reference
ZOTSENTINELTAIL manifest unknown"
export MOCK_LOGGER_CAPTURE_FILE="$TFRC1/logger.txt"; : > "$MOCK_LOGGER_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 || true
TOTAL=$((TOTAL + 1))
_frc1_marker='IMAGE_PULL: zot pull failed for'
_frc1_hits=$(grep -cF "$_frc1_marker" "$MOCK_LOGGER_CAPTURE_FILE" || true)
_frc1_line=$(grep -F "$_frc1_marker" "$MOCK_LOGGER_CAPTURE_FILE" | sed -n '1p')
if [[ "$_frc1_hits" == "1" ]] \
   && [[ "$_frc1_line" == *"ZOTSENTINELMID"* ]] \
   && [[ "$_frc1_line" == *"ZOTSENTINELTAIL"* ]] \
   && [[ "$_frc1_line" != *"ZOTSENTINELHEAD"* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: zot-arm log carries reason=<bounded, newline-collapsed stderr tail> on ONE line"
else
  FAIL=$((FAIL + 1))
  echo "  FAIL: FR-C1 — marker lines=$_frc1_hits (want 1); the marker line must contain"
  echo "        ZOTSENTINELMID + ZOTSENTINELTAIL (collapse) and NOT ZOTSENTINELHEAD (400-byte bound)"
  echo "        journald capture:"; sed 's/^/          /' "$MOCK_LOGGER_CAPTURE_FILE"
fi
unset MOCK_ZOT_CONFIGURED MOCK_ZOT_PULL_FAIL MOCK_ZOT_PULL_FAIL_STDERR MOCK_LOGGER_CAPTURE_FILE
rm -rf "$TFRC1"

echo ""
echo "--- #6512 local-cache reload tier (the registry fails → reuse the RUNNING image) ---"
# The item-4 seccomp redeploy targets v<running_version> — the image the container is
# ALREADY running (cosign-verified at its original deploy, immutable @sha256, always in the
# host's local docker store). When the registry fails to serve that already-present image
# (zot GC'd the several-releases-old tag from its 5-v* keep-set), the reload must NOT die
# image_pull_failed — it reuses the running container's image ID.
#
# #8036 1c RE-POINTED THESE ROWS FROM GHCR TO ZOT, and the tier got MORE load-bearing, not less:
# it is now the ONLY tier between a zot miss and image_pull_failed. The phrase "both registries
# fail" was this block's premise and is no longer a reachable state — there is one registry. The
# TIER ITSELF IS UNEDITED by that change; only the fixtures that drive it to its entry condition
# moved, which is why these rows are re-pointed rather than rewritten.
# Extracts the local-cache event's level from the captured Sentry payload stream via jq -s.
_lc_level() { jq -rs '.[] | select(.tags.registry=="local-cache") | .level' "$1" 2>/dev/null; }

# (a) the registry misses (zot pull fails) + web + immutable semver + running image present →
#     RESCUED: registry=local-cache level=warning + cosign_reused_local_reload, deploy proceeds.
T6512=$(mktemp -d)
export MOCK_ZOT_PULL_FAIL=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
export MOCK_RUNNING_IMAGE_TAG="v9.9.9"   # the running image IS the deploy version → same-version reload
export MOCK_SENTRY_CAPTURE_FILE="$T6512/a.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/a.state"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && A_RC=0 || A_RC=$?
read_state_reason_and_exit "$CI_DEPLOY_STATE" A_REASON A_EXIT
TOTAL=$((TOTAL + 1))
if [[ "$A_RC" -eq 0 ]] && [[ "$A_REASON" != "image_pull_failed" ]] \
   && grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE" \
   && [[ "$(_lc_level "$MOCK_SENTRY_CAPTURE_FILE")" == "warning" ]] \
   && grep -q 'reused_local_reload' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: both-fail + running image present → reused local image (rc=$A_RC), local-cache level=warning, cosign_reused_local_reload"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(a) rc=$A_RC reason=$A_REASON level=$(_lc_level "$MOCK_SENTRY_CAPTURE_FILE")"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_FAIL MOCK_RUNNING_IMAGE_ID MOCK_RUNNING_IMAGE_TAG MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE
rm -rf "$T6512"

# (b) #6512's ZOT-SERVED topology: zot ACTIVE + zot pull fails + GHCR deny (both fail via the
#     ZOT_ACTIVE both-failed exit) → still rescued via the running image ID (IMAGE stays the
#     ghcr ref, un-reassigned; a tier keyed on ${IMAGE}:${TAG} would MISS). Proves BOTH
#     both-failed exits rescue (P2-5), not only the zot-dark one.
T6512=$(mktemp -d)
export MOCK_ZOT_CONFIGURED=1 MOCK_ZOT_PULL_FAIL=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
export MOCK_RUNNING_IMAGE_TAG="v9.9.9"   # same-version reload
export MOCK_SENTRY_CAPTURE_FILE="$T6512/b.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/b.state"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && B_RC=0 || B_RC=$?
read_state_reason_and_exit "$CI_DEPLOY_STATE" B_REASON B_EXIT
TOTAL=$((TOTAL + 1))
# The rescue fires on the ZOT_ACTIVE both-failed exit and the deploy then proceeds past the pull
# (observed terminal reason `ok` — a full successful reload from the running image). Assert the two
# discriminating invariants rather than an exact rc: (1) the local-cache event fired — a zot-dark-ONLY
# tier would MISS the ZOT_ACTIVE exit → no event → RED (this is the P2-5 both-exits discriminator);
# (2) the reason is a POST-PULL reason (neither the hard-fail `image_pull_failed` nor an early
# validation exit like `image_mismatch`) — a positive control proving the run genuinely traversed the
# ZOT_ACTIVE both-failed exit and the tier rescued it, not that it bailed earlier.
if [[ "$B_REASON" != "image_pull_failed" ]] && [[ "$B_REASON" != "image_mismatch" ]] \
   && grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: zot-served topology (ZOT_ACTIVE both-fail) → rescued via running image ID (post-pull reason: $B_REASON)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(b) rc=$B_RC reason=$B_REASON (expected local-cache event + reason != image_pull_failed)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_CONFIGURED MOCK_ZOT_PULL_FAIL MOCK_ZOT_PULL_FAIL MOCK_RUNNING_IMAGE_ID MOCK_RUNNING_IMAGE_TAG MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE
rm -rf "$T6512"

# (e) NEW-VERSION deploy with both registries down: the running container is an OLDER version
#     (tagged v9.9.8) than the deploy TAG (v9.9.9). The tier MUST NOT fire — reusing the running
#     image would silently serve stale bits and report the new release as "deployed" (a version
#     rollback masked as success). Falls through to the existing hard image_pull_failed.
T6512=$(mktemp -d)
export MOCK_ZOT_PULL_FAIL=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
export MOCK_RUNNING_IMAGE_TAG="v9.9.8"   # running image is an OLDER version than the deploy TAG
export MOCK_SENTRY_CAPTURE_FILE="$T6512/e.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/e.state"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && E_RC=0 || E_RC=$?
read_state_reason_and_exit "$CI_DEPLOY_STATE" E_REASON E_EXIT
TOTAL=$((TOTAL + 1))
if [[ "$E_RC" -ne 0 ]] && [[ "$E_REASON" == "image_pull_failed" ]] \
   && ! grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: new-version deploy (running image is an older version) → tier does NOT fire, hard image_pull_failed (no stale-bits rollback)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(e) rc=$E_RC reason=$E_REASON — tier fired on a NEW-version deploy (stale-bits rollback risk)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_FAIL MOCK_RUNNING_IMAGE_ID MOCK_RUNNING_IMAGE_TAG MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE
rm -rf "$T6512"

# (c) both fail + running image ABSENT (MOCK_RUNNING_IMAGE_ID unset) → unchanged hard
#     image_pull_failed, NO local-cache event (the tier's presence-probe gates it out).
T6512=$(mktemp -d)
export MOCK_ZOT_PULL_FAIL=1
export MOCK_SENTRY_CAPTURE_FILE="$T6512/c.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/c.state"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && C_RC=0 || C_RC=$?
read_state_reason_and_exit "$CI_DEPLOY_STATE" C_REASON C_EXIT
TOTAL=$((TOTAL + 1))
if [[ "$C_RC" -ne 0 ]] && [[ "$C_REASON" == "image_pull_failed" ]] \
   && ! grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: running image absent → hard image_pull_failed (unchanged), no local-cache event"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(c) rc=$C_RC reason=$C_REASON (expected nonzero + image_pull_failed + no local-cache)"
fi
unset MOCK_ZOT_PULL_FAIL MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE
rm -rf "$T6512"

# (c2) non-web (inngest) both-fail with EVERY other tier precondition satisfiable (running image
#      present + same-version tag + immutable semver) → ONLY the image_kind==web guard prevents the
#      rescue. Uses the exact allowlisted inngest ref so the run REACHES the pull (a wrong ref exits
#      early at image_mismatch, which would make the "no local-cache event" assertion vacuous —
#      passing because the tier was never reached, not because the web guard gated it out). The
#      reason==image_pull_failed positive control proves the pull was reached; removing the web
#      guard from source would then fire the tier → local-cache event → RED.
T6512=$(mktemp -d)
export MOCK_ZOT_PULL_FAIL=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
export MOCK_RUNNING_IMAGE_TAG="v9.9.9"   # same-version tag present, so ONLY the web guard gates the tier out
export MOCK_SENTRY_CAPTURE_FILE="$T6512/c2.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
export CI_DEPLOY_STATE="$T6512/c2.state"
export MOCK_SYSTEMCTL_ENABLED_STATE=enabled   # #8077 D3: not quiesced, so the arm reaches the pull
run_deploy "deploy inngest ghcr.io/jikig-ai/soleur-inngest-bootstrap v9.9.9" >/dev/null 2>&1 || true
read_state_reason_and_exit "$CI_DEPLOY_STATE" C2_REASON C2_EXIT
TOTAL=$((TOTAL + 1))
if [[ "$C2_REASON" == "image_pull_failed" ]] \
   && ! grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: inngest (non-web) both-fail reached the pull (reason=$C2_REASON) → tier does NOT fire (web-only guard), no local-cache event"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(c2) reason=$C2_REASON — expected image_pull_failed (reached the pull) + no local-cache event; a non-image_pull_failed reason means the run exited early and the assertion is vacuous"
fi
unset MOCK_ZOT_PULL_FAIL MOCK_RUNNING_IMAGE_ID MOCK_RUNNING_IMAGE_TAG MOCK_SENTRY_CAPTURE_FILE CI_DEPLOY_STATE MOCK_SYSTEMCTL_ENABLED_STATE
rm -rf "$T6512"

# (d) zot SERVES the image → the pull succeeds; the local-cache tier is never reached even
#     with a running image present. No local-cache event.
T6512=$(mktemp -d)
export MOCK_ZOT_CONFIGURED=1
export MOCK_RUNNING_IMAGE_ID="sha256:6512dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
export MOCK_SENTRY_CAPTURE_FILE="$T6512/d.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && D_RC=0 || D_RC=$?
TOTAL=$((TOTAL + 1))
if [[ "$D_RC" -eq 0 ]] && ! grep -q 'image pulled from local-cache' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: zot serves → tier never reached, no local-cache event (rc=$D_RC)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: #6512(d) rc=$D_RC (expected 0 + no local-cache event)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_CONFIGURED MOCK_RUNNING_IMAGE_ID MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6512"

echo "--- #6400 AC3/AC6/AC13: single classifier, content-not-path, token hygiene, cosign continuity ---"
# AC3 (#6400), REWRITTEN for #8036 1c. It used to anchor on
# `_pull_result_is_auth_denied "$(tail -c 400 "$perr"` -- the recovery gate's call shape -- to
# prove the classifier reads stderr CONTENT and not a file path. That call site was deleted with
# the auth leg, and the assertion then passed on a COMMENT in ci-deploy.sh that quoted the retired
# call shape while explaining its removal: a bare-token anchor satisfied by prose, which is the
# defect class this file has shipped repeatedly. The surviving property is narrower and still
# worth pinning: ONE auth-denied regex in the whole script, at least one caller passing it a
# VARIABLE (content, never a path), and pull_failure_event still receiving recovery_stage.
TOTAL=$((TOTAL + 1))
REGEX_COUNT=$(grep -cE 'unauthorized\|authentication required\|denied\|forbidden' "$DEPLOY_SCRIPT")
AC3_CALLERS=$(grep -cE '_pull_result_is_auth_denied "\$\{?[a-z_]' "$DEPLOY_SCRIPT" || true)
if [[ "$REGEX_COUNT" -eq 1 ]] \
   && [[ "$AC3_CALLERS" -ge 1 ]] \
   && grep -q 'pull_failure_event .* "\${RECOVERY_STAGE:-}"' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: AC3 single auth-denied regex, called with a VARIABLE (content, never a path), recovery_stage threaded to pull_failure_event"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: AC3 (regex_count=$REGEX_COUNT callers=$AC3_CALLERS - expected 1 regex, >=1 content-classify caller, recovery_stage arg)"
fi

# AC6, RE-POINTED. Its property -- the token reaches `docker login` via --password-stdin only and
# never on an argv -- lives in `_docker_login_capture`, which SURVIVES: the zot gate still calls
# it. Only the GHCR caller half is deleted, so the assertion follows the property to the one
# remaining caller rather than being dropped with the caller that went away.
#
# The `HELPER_BODY=$(awk '/^refetch_ghcr_and_relogin.../' ...)` extraction that stood here is
# DELETED rather than left in place: once the function is gone the awk range yields an EMPTY
# STRING, and every `! printf '%s' "$HELPER_BODY" | grep -q ...` negative over it is then
# vacuously true -- a block that reports green while measuring nothing.
TOTAL=$((TOTAL + 1))
CAPTURE_BODY=$(awk '/^_docker_login_capture\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")
ZOT_GATE_BODY=$(awk '/^zot_gate_and_login\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")
RECOV_BODY=$(awk '/^pull_auth_recovery_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")
if printf '%s' "$CAPTURE_BODY" | grep -c -- >/dev/null '--password-stdin' \
   && printf '%s' "$CAPTURE_BODY" | grep -cE 'printf .*"\$_tok" \| docker login' >/dev/null \
   && ! printf '%s' "$CAPTURE_BODY" | grep -cE 'docker login[^|]*\$_tok' >/dev/null \
   && printf '%s' "$ZOT_GATE_BODY" | grep -cE '_docker_login_capture "\$' >/dev/null \
   && printf '%s' "$RECOV_BODY" | grep -c 'jq -n --arg' >/dev/null \
   && ! printf '%s' "$RECOV_BODY" | grep -cE 'detail_raw|tail -c 400|\$perr' >/dev/null; then
  PASS=$((PASS + 1)); echo "  PASS: AC6 token via --password-stdin inside the shared capture helper, reached only through it; recovery payload jq -n --arg, no raw stderr"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: AC6 token/stderr hygiene (re-pointed onto the surviving zot login)"
fi

# AC13 (#6400 cosign continuity) is DELETED. It asserted that the RECOVERY RELOGIN targets
# ghcr.io, so a recovered pull would not 401 the cosign .sig fetch. There is no recovery relogin,
# and after #8036 1c there is no ghcr.io auth in the deploy config at all -- the sweep removes it.
# The cosign .sig fetch now authenticates with the ZOT entry `zot_gate_and_login` writes into the
# same $GHCR_DOCKER_CONFIG, and that continuity is asserted by T-8037-1 (the mount lands at
# $DOCKER_CONFIG/config.json, readable by the verifier's uid) plus T-1c-2 (the sweep leaves the
# co-resident zot auths entry equal as a JSON value). The deletion is recorded rather than done
# silently: AC13's own comment records that it had ALREADY been vacuous once, matching a logger
# message instead of the call it meant to pin.

# --- #6565: docker config relocated off the ProtectHome=read-only sandbox ------------------
# `docker login` persists creds to $DOCKER_CONFIG/config.json. The old default
# /home/deploy/.docker sits under webhook.service's ProtectHome=read-only mount and is NOT in
# its ReadWritePaths -> EROFS ("error saving credentials"; measured class=cred_store
# kw=errsaving,erofs). The fix relocates the config dir onto /mnt/data (a ReadWritePath).
#
# These assertions pin the runtime INVARIANT, not a line-shape (the recurring vacuous-guard
# class: a guard whose deletion/inversion leaves the suite green pins nothing). Invariant:
#   (1) the config-dir default resolves under /mnt/data and NO assignment default resolves
#       under /home/deploy; AND the variable DOCKER_CONFIG is assigned EXACTLY ONCE — a second
#       assignment (`export DOCKER_CONFIG="$HOME/.docker"`, or a bare keyword-less
#       `DOCKER_CONFIG=/home/deploy/...`) re-points the runtime value under last-assignment-wins
#       and reintroduces EROFS while leaving the pinned lines intact. The count is the behavioral
#       part a static line-shape grep cannot see.
#   (2) GHCR_DOCKER_CONFIG (the cosign :ro mount source, `-v "$GHCR_DOCKER_CONFIG:...:ro"`) is
#       DERIVED from the exported DOCKER_CONFIG, so the login-WRITE and cosign mount-READ paths
#       cannot split; AND no `--config` is ever passed a PATH-like argument (a docker config-dir
#       override that would bypass the exported DOCKER_CONFIG).
# Comment-strip via `grep -vE '^[[:space:]]*#'` so the Phase-1 rationale comment (which names
# /home/deploy and ${DOCKER_CONFIG}) cannot false-match (cq-assert-anchor-not-bare-token).
TOTAL=$((TOTAL + 1))
DOCKERCFG_CODE="$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT")"
DOCKERCFG_ASSIGN_LINES="$(printf '%s\n' "$DOCKERCFG_CODE" | grep -E '^[[:space:]]*(readonly|export)[[:space:]]+(DEPLOY_DOCKER_CONFIG_DIR|DOCKER_CONFIG|GHCR_DOCKER_CONFIG)=')"
# Word-boundary before DOCKER_CONFIG so GHCR_DOCKER_CONFIG= and DEPLOY_DOCKER_CONFIG_DIR=
# (different variables) are NOT counted; ALL forms (keyworded + bare) ARE counted.
# #8036 1a: the ONE exclusion is the cosign verify's per-command env entry, matched as a WHOLE
# line (-x) so nothing can ride along on it. It is an argv word handed to `env` for that single
# child, never a shell assignment, so it cannot re-point this script's runtime DOCKER_CONFIG
# (T-1a-1/T-1a-4 pin that the deploy config dir is untouched by it).
# #8037: the second exclusion is the verify `docker run`'s CONTAINER-side `-e DOCKER_CONFIG=…`,
# also matched as a whole line. It sets the variable inside the cosign container only (so cosign
# reads the mounted deploy config); it is an argv word to `docker run`, never a shell assignment
# here. T-8037-1 pins its value against the mount target.
# #8036 1c: the THIRD exclusion is `sweep_stale_registry_auth`'s `docker logout` line, matched as
# a WHOLE line. It is a per-command ENV PREFIX (`DOCKER_CONFIG=… docker logout ghcr.io`), which
# scopes the variable to that one child process and cannot re-point this script's runtime
# DOCKER_CONFIG — the same argument the two exclusions above rest on. The value it sets is
# `dirname "$GHCR_DOCKER_CONFIG"`, i.e. the deploy config dir itself, DERIVED rather than
# restated, so the sweep and the login can never be pointed at different files. The whole-line
# anchor is what keeps this from being a licence: nothing can ride along on it.
dc_assign_count="$(printf '%s\n' "$DOCKERCFG_CODE" \
  | grep -vxE '[[:space:]]*verify_env\+=\("DOCKER_CONFIG=\$anon_dir"\)' \
  | grep -vxE '[[:space:]]*--user "\$cosign_user" -e "DOCKER_CONFIG=\$cosign_cfg_dir" \\' \
  | grep -vxE '[[:space:]]*DOCKER_CONFIG="\$\(dirname "\$f"\)" docker logout ghcr\.io >/dev/null 2>&1 \|\| true' \
  | grep -cE '(^|[^A-Za-z0-9_])DOCKER_CONFIG=' || true)"
if printf '%s\n' "$DOCKERCFG_ASSIGN_LINES" | grep -cE 'DEPLOY_DOCKER_CONFIG_DIR:-/mnt/data/' >/dev/null \
   && ! printf '%s\n' "$DOCKERCFG_ASSIGN_LINES" | grep -cE '/home/deploy' >/dev/null \
   && [[ "$dc_assign_count" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: docker config relocated off ProtectHome (/mnt/data default; DOCKER_CONFIG assigned exactly once; no /home/deploy)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: docker config relocation broken (EROFS regression — /home/deploy default, or DOCKER_CONFIG re-pointed; count=$dc_assign_count)"
fi

# (2) GHCR_DOCKER_CONFIG derived from exported DOCKER_CONFIG; DOCKER_CONFIG exported off
# DEPLOY_DOCKER_CONFIG_DIR; and NO `--config` passed a PATH-like arg anywhere. The ONLY
# legitimate --config in this file is doppler's env-name form (`doppler … --config prd`), whose
# argument starts with a LETTER; a docker `--config` always takes a path (/, ., ~, $, or a quote
# wrapping one). The one exemption is the `fan_out_to_peers` body: its curl takes the HMAC header on
# the stdin config (`--config -`, #9795; pinned by T-9795-1), which is not a docker flag. The exemption
# removes that FUNCTION from the scan, so a docker `--config -` elsewhere is still flagged.
# Comment-stripped and NOT single-line-scoped, so a `--config <path>` on a
# `docker run` CONTINUATION line is caught (a per-line docker-scoped negative missed it).
TOTAL=$((TOTAL + 1))
if grep -qE '^[[:space:]]*readonly[[:space:]]+GHCR_DOCKER_CONFIG="\$\{DOCKER_CONFIG\}/config\.json"' "$DEPLOY_SCRIPT" \
   && grep -qE '^[[:space:]]*export[[:space:]]+DOCKER_CONFIG="\$DEPLOY_DOCKER_CONFIG_DIR"' "$DEPLOY_SCRIPT" \
   && ! printf '%s\n' "$DOCKERCFG_CODE" | awk '/^fan_out_to_peers\(\) \{$/{s=1} !s{print} s&&/^}$/{s=0}' | grep -cE -- >/dev/null '--config[[:space:]]+[^a-zA-Z[:space:]]'; then
  PASS=$((PASS + 1)); echo "  PASS: GHCR_DOCKER_CONFIG derived from exported DOCKER_CONFIG; no --config path override (login-write == cosign-mount by construction)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: GHCR_DOCKER_CONFIG not single-sourced, or a --config path override can split login-write from cosign-mount"
fi

# --- #6525: widen the GHCR retry beyond auth-denied to cover TRANSIENT/network stderr ----
# Root cause: the pull helper (then `_ghcr_pull_or_recover`, now `_pull_with_transient_retry`
# since #8036 1c) retried a failed pull ONLY when the stderr was
# auth-classified (_pull_result_is_auth_denied). A transient first-attempt failure (timeout,
# connection reset, EOF, no-such-host, ...) took the return-1 path with ZERO retries — the
# observed v0.216.1/.2 "first attempt fails, rerun succeeds" shape. The fix adds a shared
# _pull_result_is_transient predicate + a bounded, capped backoff loop; the both-registries
# fail-closed semantics and the entire #6400 auth-recovery branch stay byte-identical.

# T-6525-1..2: _pull_result_is_transient classifies the fleet's real transient stderr as
# transient (return 0) and does NOT swallow the higher-precedence auth/manifest classes
# (return non-zero). Sources the real predicate body (pure grep|printf, no deps — like
# _login_kw/_login_tok at T-5B-16) rather than re-running the deploy per fixture.
echo "--- #6525 T-6525-1..2: _pull_result_is_transient classifier (positive + negative) ---"
TOTAL=$((TOTAL + 1))
PT_BODY="$(awk '/^_pull_result_is_transient\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
PT_LIB=$(mktemp)
printf '%s\n' "$PT_BODY" > "$PT_LIB"
# shellcheck disable=SC1090
source "$PT_LIB" 2>/dev/null || true
# Positive fixtures — the fleet-real transient shapes (mirror :3555-3600) plus the deepen
# docker-stderr research additions (context deadline exceeded / registry 5xx / net-http
# client-timeout / DNS server-misbehaving).
PT_POS=(
  'read tcp 10.0.1.10:44444->140.82.112.34:443: read: connection reset by peer'
  'Get "https://ghcr.io/v2/": dial tcp 140.82.112.34:443: connect: network is unreachable'
  'Get "https://ghcr.io/v2/": EOF'
  'dial tcp: lookup ghcr.io: no such host'
  'dial tcp 140.82.112.34:443: connect: connection refused'
  'Get "https://ghcr.io/v2/": net/http: TLS handshake timeout'
  'Get "https://ghcr.io/v2/": read: i/o timeout'
  'temporary failure in name resolution'
  'Get "https://ghcr.io/v2/": context deadline exceeded'
  'received unexpected HTTP status: 503 Service Unavailable'
  'Get "https://ghcr.io/v2/": request canceled while waiting for connection'
  'dial tcp: lookup ghcr.io on 10.0.0.1:53: server misbehaving'
)
# Negative fixtures — auth (higher precedence, owned by _pull_result_is_auth_denied), manifest, and
# durable non-transient failures. EVERY token in the auth regex (unauthorized|authentication
# required|denied|forbidden) gets its OWN fixture: with only `denied` present, a transient regex
# widened to overlap the other three auth tokens would pass the "all negatives rejected" assertion
# vacuously (test-design M12). Manifest carries both tokens (`no such manifest` shares the `no such`
# prefix with the transient `no such host`); the durable classes (disk-full, bad reference) must
# never be retried as transient.
PT_NEG=(
  'denied: requested access to the resource is denied'
  'unauthorized: authentication required'
  'Get "https://ghcr.io/v2/token": 403 Forbidden'
  'manifest unknown: manifest unknown'
  'manifest for ghcr.io/x:v1 not found: no such manifest'
  'failed to register layer: write /var/lib/docker: no space left on device'
  'invalid reference format'
)
PT_BAD=""
if ! declare -F _pull_result_is_transient >/dev/null; then
  FAIL=$((FAIL + 1)); echo "  FAIL: could not source _pull_result_is_transient (fixture error / function absent)"
else
  for _s in "${PT_POS[@]}"; do
    if ! _pull_result_is_transient "$_s"; then PT_BAD+=$'\n'"    positive NOT matched: $_s"; fi
  done
  for _s in "${PT_NEG[@]}"; do
    if _pull_result_is_transient "$_s"; then PT_BAD+=$'\n'"    negative WRONGLY matched: $_s"; fi
  done
  if [[ -z "$PT_BAD" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: all ${#PT_POS[@]} transient shapes matched; all ${#PT_NEG[@]} auth/manifest shapes rejected"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: classifier mismatch:$PT_BAD"
  fi
fi
rm -f "$PT_LIB"

# T-6525-3: transient retry RECOVERS — count=1 (first pull transient, retry succeeds),
# PULL_TRANSIENT_RETRY_SLEEPS="0 0" (no real sleep): the zot pull leg recovers on the 2nd pull —
# 2 zot pulls, a transient_recovered breadcrumb (op:image-pull-recovery), NO pull_failure_event.
# (Asserts the pull-leg recovery via events, not the full-deploy exit code — mirrors #6400 AC1,
# which likewise verifies recovery by event, since a later mocked deploy step is out of scope here.)
echo "--- #6525 T-6525-3: transient retry RECOVERS (count=1 → 2 pulls, transient_recovered) ---"
T6525=$(mktemp -d)
echo 1 > "$T6525/transient-count"
export MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE="$T6525/transient-count"
export PULL_TRANSIENT_RETRY_SLEEPS="0 0"
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 || true
TOTAL=$((TOTAL + 1))
T3_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T3_PULLS" -eq 2 ]] \
   && grep -q 'image pull recovered (transient_recovered)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'image pull failed' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: transient recovered — 2 zot pulls (blip+retry), transient_recovered event, no failure event"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-3 (zot_pulls=$T3_PULLS; expected 2 + transient_recovered, no failure event)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_COUNT_FILE PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6525-4: transient retry EXHAUSTS — transient on every pull, PULL_TRANSIENT_RETRY_SLEEPS="0 0"
# (max=2): exactly 3 zot pulls (1 + 2 retries), pull_failure_event with pull_result=network
# AND recovery_stage=transient_exhausted, overall FAILURE (old container stays live — fail-closed),
# NO recovery event.
echo "--- #6525 T-6525-4: transient retry EXHAUSTS (3 pulls, network/transient_exhausted, fail-closed) ---"
T6525=$(mktemp -d)
export MOCK_ZOT_PULL_TRANSIENT_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS="0 0"
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T4_RC=0 || T4_RC=$?
TOTAL=$((TOTAL + 1))
T4_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T4_RC" -ne 0 ]] && [[ "$T4_PULLS" -eq 3 ]] \
   && grep -q 'image pull failed (network)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && grep -q '"recovery_stage": *"transient_exhausted"' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'image pull recovered' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: exhausted — rc=$T4_RC, 3 zot pulls (1+2 retries), failure tagged network/transient_exhausted, no recovery"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-4 (rc=$T4_RC zot_pulls=$T4_PULLS; expected nonzero + 3 pulls + network + transient_exhausted)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_TRANSIENT_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6525-5: manifest/unknown stderr → exactly 1 zot pull (NO retry), pull_result=manifest_unknown,
# empty recovery_stage. Regression guard: we did NOT widen retries to the manifest class.
echo "--- #6525 T-6525-5: manifest stderr → exactly 1 pull, no retry (regression guard) ---"
T6525=$(mktemp -d)
export MOCK_ZOT_PULL_MANIFEST_ALWAYS=1
export PULL_TRANSIENT_RETRY_SLEEPS="0 0"
export MOCK_PULL_ARGS_FILE="$T6525/pulls.txt";  : > "$MOCK_PULL_ARGS_FILE"
export MOCK_SENTRY_CAPTURE_FILE="$T6525/sentry.txt"; : > "$MOCK_SENTRY_CAPTURE_FILE"
run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v9.9.9" >/dev/null 2>&1 && T5_RC=0 || T5_RC=$?
TOTAL=$((TOTAL + 1))
T5_PULLS=$(grep -c '^PULL:10.0.1.30:5000/' "$MOCK_PULL_ARGS_FILE" 2>/dev/null || true)
if [[ "$T5_RC" -ne 0 ]] && [[ "$T5_PULLS" -eq 1 ]] \
   && grep -q 'image pull failed (manifest_unknown)' "$MOCK_SENTRY_CAPTURE_FILE" \
   && grep -q '"recovery_stage": *""' "$MOCK_SENTRY_CAPTURE_FILE" \
   && ! grep -q 'transient_exhausted' "$MOCK_SENTRY_CAPTURE_FILE"; then
  PASS=$((PASS + 1)); echo "  PASS: manifest → 1 zot pull (no retry), manifest_unknown, empty recovery_stage"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-6525-5 (rc=$T5_RC zot_pulls=$T5_PULLS; expected nonzero + 1 pull + manifest_unknown + empty recovery_stage)"
  echo "        sentry:"; sed 's/^/          /' "$MOCK_SENTRY_CAPTURE_FILE"
fi
unset MOCK_ZOT_PULL_MANIFEST_ALWAYS PULL_TRANSIENT_RETRY_SLEEPS MOCK_PULL_ARGS_FILE MOCK_SENTRY_CAPTURE_FILE
rm -rf "$T6525"

# T-6525-6 (deepen GAP-7): a transient blip FOLLOWED BY a manifest failure — arm transient
# once, then manifest on the retry: exactly 2 zot pulls, terminal pull_result=manifest_unknown,
# and recovery_stage EMPTY (NOT transient_exhausted — the retries were not spent AND the
# terminal cause is manifest). Guards against polluting the transient_exhausted Sentry
# discriminator with manifest tails.
