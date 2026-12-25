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

assert_sdk_bash_smoke() {
  local out rc d verdict
  local swap_msg="Canary passed, swapping to production"

  # SBS-1: green path. The probe runs ONCE with the pinned envelope; the ledger carries verdict, coverage and the soak
  # accumulators in ONE record; one SDK_BASH_SMOKE row; no page, no Sentry event; the deploy continues to the swap.
  out=$(run_sbs_deploy "") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  local probe_lines exec_line expected_re
  probe_lines=$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)
  exec_line=$({ grep 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true; } | head -n 1)
  expected_re='^exec -w /app soleur-web-platform-canary /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/home/soleur APP=/app SMOKE=1 NONCE=[0-9a-f]{32} ANTHROPIC_API_KEY=decoy-api-key-sentinel node /app/infra/lib/sdk-bash-probe.mjs$'
  sbs_check "SBS-1a" "the probe is exec'd once in the canary under env -i with the pinned allowlist, decoy key, real HOME and a 32-hex nonce (no -u, no -e)" \
    "$([[ "$rc" -eq 0 && "$probe_lines" -eq 1 && "$exec_line" =~ $expected_re ]] && echo 0 || echo 1)" "rc=$rc lines=$probe_lines argv: $exec_line"
  sbs_check "SBS-1b" "a green smoke records verdict=pass, coverage, the soak accumulators and the ledger stamp in one record; one SDK_BASH_SMOKE row; no page" \
    "$([[ "$(sbs_jq "$d/sb-state.json" '[.verdict,.coverage,.consecutive_pass,(.first_pass_at>0),.consecutive_infra_error,.ledger]|@tsv')" == $'pass\tsdk_wrapper_shim_prodtuple\t1\ttrue\t0\tsdk-bash-smoke-shim' \
        && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE: verdict=pass')" == 1 && "$(grep -cE 'SDK_BASH_SMOKE: verdict=pass .* image_tag=v[0-9]+\.[0-9]+\.[0-9]+ elapsed_s=[0-9]+$' "$d/logger.txt")" == 1 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  local smoke_line swap_line faith_line
  smoke_line=$(printf '%s\n' "$out" | { grep -n "SDK Bash smoke" || true; } | sed -n '1p' | cut -d: -f1)
  swap_line=$(printf '%s\n' "$out" | { grep -n "$swap_msg" || true; } | sed -n '1p' | cut -d: -f1)
  faith_line=$(printf '%s\n' "$out" | { grep -n "Faithful sandbox canary (non-blocking)" || true; } | sed -n '1p' | cut -d: -f1)
  sbs_check "SBS-1c" "the smoke runs after the faithful canary and before the prod swap" \
    "$([[ -n "$smoke_line" && -n "$swap_line" && -n "$faith_line" && "$faith_line" -lt "$smoke_line" && "$smoke_line" -lt "$swap_line" ]] && echo 0 || echo 1)" \
    "faithful=$faith_line smoke=$smoke_line swap=$swap_line"
  # F4 (CTO ruling 2026-10-19): the smoke runs AFTER the GitHub App key gate, the last gate before promotion, so it cannot fail that
  # gate (an OOM or a lingering post-124 probe in the memory-capped canary) and roll back a healthy deploy. MOCK_EXEC_ALL_LOG sees
  # every docker exec in order: the key probe's exec must precede the smoke's presence read.
  local key_ln smoke_ln
  key_ln=$({ grep -n 'github-app-key-probe' "$d/exec-all.log" || true; } | head -n 1 | cut -d: -f1)
  smoke_ln=$({ grep -n 'sdk-bash-probe.mjs' "$d/exec-all.log" || true; } | head -n 1 | cut -d: -f1)
  sbs_check "SBS-1c2" "the smoke's first exec comes AFTER the GitHub App key gate's exec (the smoke can no longer fail that gate)" \
    "$([[ -n "$key_ln" && -n "$smoke_ln" && "$key_ln" -lt "$smoke_ln" ]] && echo 0 || echo 1)" "key=$key_ln smoke=$smoke_ln"
  sbs_check "SBS-1d" "only the CANARY container is exec'd for the smoke (the live prod container, present in the mock, is never exec'd with the probe or the presence/HOME pre-exec), and the smoke makes exactly TWO execs: the one capped pre-exec and the probe" \
    "$([[ -s "$d/smoke-argv.log" ]] && ! grep -qE 'exec (-w /app )?soleur-web-platform( |$)' "$d/smoke-argv.log" && [[ "$(grep -cE 'exec (-w /app )?soleur-web-platform-canary ' "$d/smoke-argv.log" || true)" -eq 2 \
        && "$(grep -c '|| exit 66; printf %s' "$d/smoke-argv.log" || true)" -eq 1 ]] && echo 0 || echo 1)" \
    "$(tr '\n' '|' < "$d/smoke-argv.log")"
  sbs_check "SBS-1e" "no -u, -e or --env-file reaches the probe exec (the envelope is env -i only)" \
    "$([[ "$(grep 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" | grep -cE ' (-u|-e|--env-file|--user)[ =]' || true)" == 0 ]] && echo 0 || echo 1)"

  # SBS-2: a sandbox failure pages (ONE journald row in the alert's shape), resets the soak, never rolls back, then the DIAG bundle.
  local d2 s2 fail_line
  d2=$(mktemp -d)
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d2/sb.json\"" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d2/sb.json\"" >/dev/null 2>&1 || true
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d2/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"apply-seccomp: unshare(CLONE_NEWUSER): Operation not permitted\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  fail_line=$({ grep -F 'SANDBOX_CANARY_FAIL:' "$d/logger.txt" || true; } | head -n 1)
  sbs_check "SBS-2a" "a failed smoke exits 0 (no rollback), the deploy still swaps, and the verdict is recorded with the soak reset" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d2/sb.json" '[.verdict,.consecutive_pass,.first_pass_at,.consecutive_infra_error]|@tsv')" == $'sdk_bash_smoke_failed\t0\t0\t0' ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d2/sb.json" 2>/dev/null)"
  sbs_check "SBS-2b" "the page is ONE journald row: SANDBOX_CANARY_FAIL: verdict=sandbox_broken reason=sdk_bash_smoke_failed: <detail> ... (op=sandbox-canary;" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL:')" == 1 && "$fail_line" == *'SANDBOX_CANARY_FAIL: verdict=sandbox_broken reason=sdk_bash_smoke_failed: apply-seccomp: unshare(CLONE_NEWUSER): Operation not permitted sdk= (op=sandbox-canary; report-only canary, never gated)'* ]] && echo 0 || echo 1)" \
    "row: $fail_line"
  s2=$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')
  sbs_check "SBS-2c" "the Sentry event is posted with op=sandbox-canary and verdict=sandbox_broken, level error" \
    "$([[ "$s2" == 1 && "$(jq -s -r '[.[] | select(.tags.op == "sandbox-canary")][0] | [.level,.tags.op,.tags.verdict,.tags.feature] | @tsv' "$d/sentry.txt" 2>/dev/null)" == $'error\tsandbox-canary\tsandbox_broken\tagent-sandbox' ]] && echo 0 || echo 1)" \
    "$(head -c 300 "$d/sentry.txt")"
  local pg dg
  pg=$({ grep -n 'SANDBOX_CANARY_FAIL:' "$d/logger.txt" || true; } | head -n 1 | cut -d: -f1); dg=$({ grep -n 'SOLEUR_CANARY_SANDBOX_DIAG:' "$d/logger.txt" || true; } | head -n 1 | cut -d: -f1)
  sbs_check "SBS-2d" "the bounded DIAG bundle follows the page (every row carries trigger=sdk_smoke)" \
    "$([[ -n "$pg" && -n "$dg" && "$pg" -lt "$dg" && "$(grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$d/logger.txt" | grep -vc 'trigger=sdk_smoke' || true)" == 0 ]] && echo 0 || echo 1)" "page=$pg diag=$dg"
  # SBS-2e/2f: at least one Bash call ran without isolation. The line is the probe's own (pinned to its output by
  # test/sdk-bash-probe-parity.test.ts); it takes the same page and soak reset, and does not block a deploy while the gate is disarmed.
  # Rows whose result depends on SDK_BASH_GATE_ARMED run one of two copies of ci-deploy.sh, one per value, never the shipped file: so
  # arming the gate is a change of that one line and of no row here.
  local d2s gate_dir gate_value disarmed armed
  d2s=$(mktemp -d)
  gate_dir=$(mktemp -d)
  assert_fixture_dir "$gate_dir"
  for gate_value in 0 1; do
    mkdir "$gate_dir/$gate_value"
    cp "$(dirname "$DEPLOY_SCRIPT")/sdk-bash-verdict.sh" "$gate_dir/$gate_value/sdk-bash-verdict.sh"
    sed -E "s/^(readonly SDK_BASH_GATE_ARMED=)[01]\$/\\1$gate_value/" "$DEPLOY_SCRIPT" > "$gate_dir/$gate_value/ci-deploy.sh"
  done
  disarmed="DEPLOY_SCRIPT='$gate_dir/0/ci-deploy.sh'"
  armed="DEPLOY_SCRIPT='$gate_dir/1/ci-deploy.sh'"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d2s/sb.json\"" >/dev/null 2>&1 || true
  sbs_check "SBS-2e/precondition" "the ledger holds one green before the bypass" \
    "$([[ "$(sbs_jq "$d2s/sb.json" '.consecutive_pass')" == 1 ]] && echo 0 || echo 1)" "state: $(cat "$d2s/sb.json" 2>/dev/null)"
  local bypass_line='SDK_BASH_RESULT {"verdict":"sdk_bash_smoke_failed","reason":"shim_bypassed userns_denied=0 proc_pid_count=7","coverage":"replay_only"}'
  out=$(run_sbs_deploy "$disarmed; export SDK_BASH_SMOKE_STATE_FILE=\"$d2s/sb.json\"; export MOCK_SMOKE_OUT='$bypass_line'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-2e" "disarmed: a bypassed shim is recorded as sdk_bash_smoke_failed with both fields, resets the soak, and the deploy still swaps" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d2s/sb.json" '[.verdict,.reason,.coverage,.consecutive_pass,.consecutive_infra_error]|@tsv')" == $'sdk_bash_smoke_failed\tshim_bypassed userns_denied=0 proc_pid_count=7\treplay_only\t0\t0' ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d2s/sb.json" 2>/dev/null)"
  sbs_check "SBS-2f" "a bypassed shim pages with exactly one row in the alert's shape" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL:')" == 1 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL: verdict=sandbox_broken reason=sdk_bash_smoke_failed: shim_bypassed userns_denied=0 proc_pid_count=7 sdk= (op=sandbox-canary;')" == 1 ]] && echo 0 || echo 1)" \
    "$({ grep -F 'SANDBOX_CANARY_FAIL:' "$d/logger.txt" || true; } | head -c 400)"
  # SBS-3: a host-timeout (rc 124) is a Bash failure ONLY when the probe printed SDK_BASH_DISPATCHED (Bash was handed to the SDK);
  # before that it is a daemon stall or a wedged node start, which is smoke_infra_error and never pages (the #4941 class).
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=124; export MOCK_SMOKE_OUT='SDK_BASH_DISPATCHED'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3a" "docker exec rc 124 AFTER SDK_BASH_DISPATCHED is sdk_bash_smoke_failed host_timeout_150s, pages once, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "sdk_bash_smoke_failed host_timeout_150s" && "$(sbs_count "$d/logger.txt" 'reason=sdk_bash_smoke_failed: host_timeout_150s')" == 1 ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=124; export MOCK_SMOKE_OUT=''") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3b" "docker exec rc 124 BEFORE any SDK_BASH_DISPATCHED is smoke_infra_error host_timeout_before_dispatch: no page, no Sentry event, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error host_timeout_before_dispatch" \
        && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=124; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3c" "rc 124 with output but WITHOUT the dispatched marker is still before-dispatch (a stray result line is not the marker)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == host_timeout_before_dispatch ]] && echo 0 || echo 1)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=0; export MOCK_SMOKE_OUT=\$'SDK_BASH_DISPATCHED\nSDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3d" "the dispatched marker does not disturb the result parse: marker line + a pass line (rc 0) is a pass" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .coverage')" == "pass sdk_wrapper_shim_prodtuple" ]] && echo 0 || echo 1)" "state: $(cat "$d/sb-state.json" 2>/dev/null)"

  # SBS-3e (A10 b): a non-zero rc whose output carries the dispatch marker LINE is a Bash failure (Bash was handed to the SDK and the
  # run died after that) EXCEPT 137/143 (SIGKILL / SIGTERM: the OOM killer, a container stop), which are infra: probe_killed_rc_N,
  # no page. The same rc without the marker is the infra class it always was.
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=137; export MOCK_SMOKE_OUT='SDK_BASH_DISPATCHED'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3e" "rc 137 (SIGKILL: the OOM killer) AFTER SDK_BASH_DISPATCHED is smoke_infra_error probe_killed_rc_137: no page, no Sentry event, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_killed_rc_137" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 \
        && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
    "rc=$rc state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=143; export MOCK_SMOKE_OUT='SDK_BASH_DISPATCHED'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3e2" "rc 143 (SIGTERM) AFTER SDK_BASH_DISPATCHED is smoke_infra_error probe_killed_rc_143, no page" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_killed_rc_143" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=137; export MOCK_SMOKE_OUT='xSDK_BASH_DISPATCHEDx'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3e3" "rc 137 with a STRAY substring xSDK_BASH_DISPATCHEDx (not the marker line) is smoke_infra_error probe_rc_137, not the killed mapping and not a page" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_rc_137" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=2; export MOCK_SMOKE_OUT='SDK_BASH_DISPATCHED'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3e4" "any OTHER non-zero rc after the marker (rc 2) stays sdk_bash_smoke_failed probe_rc_2_after_dispatch and pages once" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "sdk_bash_smoke_failed probe_rc_2_after_dispatch" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 1 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=137; export MOCK_SMOKE_OUT=''") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3f" "the same rc 137 WITHOUT the marker stays smoke_infra_error probe_rc_137: no page, no Sentry event" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_rc_137" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=1; export MOCK_SMOKE_OUT=\$'SDK_BASH_DISPATCHED\nSDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-3g" "a non-zero rc after the marker is never a pass, even when a pass-shaped result line is also in the output" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "sdk_bash_smoke_failed probe_rc_1_after_dispatch" && "$(sbs_jq "$d/sb-state.json" '.consecutive_pass')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"

  # SBS-4: infra classes never page and never roll back: docker rc 125/126/127, any other probe rc, rc 0 without a result line.
  local rcv
  for rcv in 125 126 127; do
    out=$(run_sbs_deploy "export MOCK_SMOKE_RC=$rcv; export MOCK_SMOKE_OUT=''; export MOCK_SMOKE_ERR='docker: Error response from daemon: marker-cause-$rcv'") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    sbs_check "SBS-4/$rcv" "docker exec rc $rcv is smoke_infra_error docker_exec_rc_$rcv carrying docker's first stderr line; no page, no Sentry event, deploy continues" \
      "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict')" == smoke_infra_error && "$(sbs_jq "$d/sb-state.json" '.reason')" == "docker_exec_rc_${rcv}: docker: Error response from daemon: marker-cause-$rcv" \
          && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary"')" == 0 ]] && echo 0 || echo 1)" \
      "rc=$rc state: $(cat "$d/sb-state.json" 2>/dev/null)"
  done
  out=$(run_sbs_deploy "export MOCK_SMOKE_RC=1; export MOCK_SMOKE_OUT=''; export MOCK_SMOKE_ERR='node: bad things happened'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-4/probe-crash" "a probe that crashed (rc 1, no result line) is smoke_infra_error probe_rc_1, not a Bash verdict" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_rc_1: node: bad things happened" && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_OUT='no result here'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-4/no-line" "rc 0 without a SDK_BASH_RESULT line is smoke_infra_error no_result_line (never a pass)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error no_result_line" ]] && echo 0 || echo 1)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"surprise\",\"reason\":\"x\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-4/unknown-verdict" "a verdict outside the three known values is smoke_infra_error, not a pass or a page" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict')" == smoke_infra_error && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)"

  # SBS-5: image/script ordering. New script + old image: the probe file is absent -> probe_absent (never failed, never a rollback).
  out=$(run_sbs_deploy "export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5a" "new script + old image: probe_absent, no probe exec, no page, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict')" == smoke_infra_error && "$(sbs_jq "$d/sb-state.json" '.reason')" == probe_absent* \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_PROBE_ABSENT=1; export MOCK_SMOKE_ABSENT_ERR='Error response from daemon: No such container: soleur-web-platform-canary'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5b" "prod container present, canary absent: the smoke records probe_absent with docker's cause and never execs the live prod container" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == "probe_absent: Error response from daemon: No such container: soleur-web-platform-canary" ]] && ! grep -qE 'exec (-w /app )?soleur-web-platform ' "$d/smoke-argv.log" && echo 0 || echo 1)" \
    "$(tr '\n' '|' < "$d/smoke-argv.log")"
  out=$(run_sbs_deploy "export MOCK_SMOKE_HOME=''") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5c" "an unresolvable container HOME is smoke_infra_error container_home_unresolved (the probe is not exec'd with a guessed HOME)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == container_home_unresolved && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 ]] && echo 0 || echo 1)"

  # SBS-5k: the shared verdict lib (sdk-bash-verdict.sh) is absent while this script is present: the two ship through different
  # channels (apply-deploy-pipeline-fix.yml vs the web_bash_synthetic install blocks), so a host can run the new script before the
  # lib lands. The smoke must be an explicit, non-blocking HOLD (smoke_infra_error verdict_lib_absent), never a pass and never a
  # rollback. The lib is hidden by running a COPY of ci-deploy.sh from a directory that lacks it (there is no env override of the
  # lib path: this script is root). A host-wide /usr/local/bin copy would defeat the row, so it is skipped there with a reason.
  if [[ -e /usr/local/bin/sdk-bash-verdict.sh ]]; then
    echo "  SKIP: SBS-5k (a real /usr/local/bin/sdk-bash-verdict.sh exists on this machine: the lib cannot be hidden)"
  else
    local nolib_dir nolib_mut_dir
    nolib_dir=$(mktemp -d); nolib_mut_dir=$(mktemp -d)
    cp "$DEPLOY_SCRIPT" "$nolib_dir/ci-deploy.sh"
    # the mutant: the else branch (lib absent) reports a green pass instead (mutant C02 of the test-design review)
    python3 - "$DEPLOY_SCRIPT" "$nolib_mut_dir/ci-deploy.sh" <<'PY2'
import sys
s = open(sys.argv[1]).read()
old = 'verdict="smoke_infra_error"; reason="verdict_lib_absent"; coverage=""'
assert s.count(old) == 1, "verdict_lib_absent branch not found exactly once"
open(sys.argv[2], "w").write(s.replace(old, 'verdict="pass"; reason="ok"; coverage="sdk_wrapper_shim_prodtuple"'))
PY2
    out=$(run_sbs_deploy "DEPLOY_SCRIPT='$nolib_dir/ci-deploy.sh'") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    nolib_ok() {  # <out> <dir> <rc>: the lib-absent smoke is a HOLD: ledger verdict, no page, no Sentry event, deploy continues
      [[ "$3" -eq 0 && "$1" == *"$swap_msg"* && "$(sbs_jq "$2/sb-state.json" '.verdict')" == smoke_infra_error \
        && "$(sbs_jq "$2/sb-state.json" '.reason')" == verdict_lib_absent && "$(sbs_jq "$2/sb-state.json" '.coverage // ""')" == "" \
        && "$(sbs_count "$2/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_count "$2/logger.txt" 'SDK_BASH_SMOKE: verdict=smoke_infra_error reason=verdict_lib_absent')" == 1 ]]
    }
    sbs_check "SBS-5k" "lib absent: smoke_infra_error verdict_lib_absent in the ledger and the SDK_BASH_SMOKE row, no page, deploy continues (no rollback)" \
      "$(nolib_ok "$out" "$d" "$rc" && echo 0 || echo 1)" "state: $(cat "$d/sb-state.json" 2>/dev/null)"
    out=$(run_sbs_deploy "DEPLOY_SCRIPT='$nolib_mut_dir/ci-deploy.sh'") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    sbs_check "SBS-5k/mutant" "mutation: a lib-absent branch that reports a pass is caught by SBS-5k (the predicate is false for it)" \
      "$(nolib_ok "$out" "$d" "$rc" && echo 1 || echo 0)" "state: $(cat "$d/sb-state.json" 2>/dev/null)"
    sbs_check "SBS-5l" "ci-deploy.sh has no environment override of the lib path: the lib is found only next to the script or in /usr/local/bin" \
      "$([[ "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cE 'SDK_BASH_VERDICT_LIB:-|-z "\$\{SDK_BASH_VERDICT_LIB' || true)" == 0 \
          && "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cE '^SDK_BASH_VERDICT_LIB=""$' || true)" == 1 ]] && echo 0 || echo 1)"
    rm -rf "$nolib_dir" "$nolib_mut_dir"
  fi

  # SBS-5d: no weak nonce. When /dev/urandom cannot supply one the smoke is an infra error, never a $RANDOM-derived nonce.
  out=$(run_sbs_deploy "export MOCK_OD_FAIL=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5d" "no usable /dev/urandom nonce is smoke_infra_error nonce_unavailable (the probe is not exec'd with a weak nonce), no page, deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error nonce_unavailable" \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"

  # SBS-5f (A10 a): the pre-exec is ONE exec under the host cap. An absent probe answers rc 66 (no docker stderr: reason is exactly
  # probe_absent); a cap that fires in the pre-exec is an infra error that never dispatched; neither exec's the probe.
  out=$(run_sbs_deploy "export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5f" "rc 66 from the pre-exec is smoke_infra_error with the bare reason probe_absent (no cause to append), a single pre-exec, no probe exec" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_absent" && "$(grep -c '|| exit 66; printf %s' "$d/smoke-argv.log" || true)" == 1 \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  out=$(run_sbs_deploy "export MOCK_SMOKE_PREEXEC_RC=124; export MOCK_SMOKE_ABSENT_ERR='docker: stalled'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5g" "the host cap firing in the pre-exec is smoke_infra_error host_timeout_before_dispatch, never failed and never a page; the probe is not exec'd" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict')" == smoke_infra_error && "$(sbs_jq "$d/sb-state.json" '.reason')" == host_timeout_before_dispatch* \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  # SBS-5i: the pre-exec rc matrix. ONLY rc 66 is probe_absent; docker's own 125/126/127 and any other non-zero rc (a missing
  # container answers 1) are smoke_infra_error preflight_rc_<N> carrying docker's first stderr line; 124 is the cap. None pages.
  local prc
  for prc in 125 126 127 1; do
    out=$(run_sbs_deploy "export MOCK_SMOKE_PREEXEC_RC=$prc; export MOCK_SMOKE_ABSENT_ERR='docker: preflight-cause-$prc'") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    sbs_check "SBS-5i/$prc" "pre-exec rc $prc is smoke_infra_error preflight_rc_$prc with docker's first stderr line (NOT probe_absent); no page, the probe is not exec'd" \
      "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error preflight_rc_${prc}: docker: preflight-cause-$prc" \
          && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
      "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  done
  out=$(run_sbs_deploy "export MOCK_SMOKE_PREEXEC_RC=66; export MOCK_SMOKE_ABSENT_ERR=''") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5i/66" "pre-exec rc 66 (via the generic rc mock) is the one probe_absent answer" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error probe_absent" ]] && echo 0 || echo 1)" \
    "state: $(cat "$d/sb-state.json" 2>/dev/null)"
  # SBS-5j: the pre-exec cap FIRES (a real `timeout` kills a hanging pre-exec) under a 1 s scaled cap; the whole deploy stays far below
  # the 150 s probe cap that used to also bound the pre-exec.
  local t_pre0 t_pre1
  t_pre0=$(date +%s)
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_PREEXEC_TIMEOUT=1; export MOCK_SMOKE_PREEXEC_HANG=25") && rc=0 || rc=$?
  t_pre1=$(date +%s)
  d=$(sbs_dir "$out")
  sbs_check "SBS-5j" "a hanging pre-exec is killed by SDK_BASH_SMOKE_PREEXEC_TIMEOUT (1 s): smoke_infra_error host_timeout_before_dispatch: preflight, in well under the probe cap, no probe exec" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.verdict + " " + .reason')" == "smoke_infra_error host_timeout_before_dispatch: preflight" && $((t_pre1 - t_pre0)) -lt 20 \
        && "$(grep -c 'node /app/infra/lib/sdk-bash-probe.mjs' "$d/smoke-argv.log" || true)" == 0 ]] && echo 0 || echo 1)" \
    "elapsed=$((t_pre1 - t_pre0))s state: $(cat "$d/sb-state.json" 2>/dev/null)"
  # SBS-5h (A10 c): the probe_absent cause is scrubbed BEFORE it is cut to 120 chars. An env VALUE straddling the cut is the case a
  # cut-first order leaks (the truncated prefix no longer equals the value, so the value arm cannot match it any more).
  local sbs_secret="SbsSecretValue0123456789ABCDEFGHIJKLMNOP" sbs_prd sbs_err
  sbs_prd=$(mktemp)
  printf 'KEY=value\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\nSBS_LEAK_PROBE=%s\n' "$sbs_secret" > "$sbs_prd"
  sbs_err="Error response from daemon: $(printf 'p%.0s' $(seq 1 60)) ${sbs_secret} tail"
  out=$(run_sbs_deploy "export MOCK_GAK_PRD_BODY=\"$sbs_prd\"; export MOCK_SMOKE_PROBE_ABSENT=1; export MOCK_SMOKE_ABSENT_ERR='$sbs_err'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5h" "an env value straddling the 120-char cut of docker's cause never reaches the ledger, journald or Sentry (scrub first, then cut)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == probe_absent:* && "$(sbs_jq "$d/sb-state.json" '.reason')" == *"<redacted:SBS_LEAK_PROBE>"* ]] \
        && ! grep -qF "${sbs_secret:0:10}" "$d/sb-state.json" "$d/logger.txt" "$d/sentry.txt" && echo 0 || echo 1)" \
    "reason: $(sbs_jq "$d/sb-state.json" '.reason')"
  rm -f "$sbs_prd"

  # SBS-5e: the smoke only runs while the canary is still healthy AFTER the key gate: a rejected key refuses promotion, and the smoke
  # neither runs nor writes its ledger (it is behind its own CANARY_HEALTHY check).
  out=$(run_sbs_deploy "export MOCK_GAK_PROBE_OUT='github_app_key_probe=rejected reason=http_401'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-5e" "a rejected GitHub App key refuses promotion and the smoke does not run (no probe exec, no ledger), the key gate's exec did run" \
    "$([[ "$out" != *"$swap_msg"* && "$(grep -c 'github-app-key-probe' "$d/exec-all.log" || true)" -ge 1 && "$(grep -c 'sdk-bash-probe.mjs' "$d/exec-all.log" || true)" == 0 && ! -e "$d/sb-state.json" ]] && echo 0 || echo 1)" \
    "rc=$rc ledger: $(cat "$d/sb-state.json" 2>/dev/null) exec-all: $(tr '\n' '|' < "$d/exec-all.log" | head -c 400)"

  # SBS-6: coverage. A pass-shaped result with replay_only (or no) coverage is a HOLD: the counter does not move.
  local d6 cp6 fp6 fp6_first
  d6=$(mktemp -d)
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"" >/dev/null 2>&1 || true
  fp6_first=$(sbs_jq "$d6/sb.json" '.first_pass_at')
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\",\"coverage\":\"replay_only\"}'" >/dev/null 2>&1 || true
  cp6=$(sbs_jq "$d6/sb.json" '.consecutive_pass'); fp6=$(sbs_jq "$d6/sb.json" '.first_pass_at')
  sbs_check "SBS-6a" "a replay_only pass after two greens HOLDS the counter (smoke_infra_error coverage_replay_only, consecutive_pass stays 2, first_pass_at unchanged)" \
    "$([[ "$cp6" == 2 && "$fp6" == "$fp6_first" && "$(sbs_jq "$d6/sb.json" '[.verdict,.reason,.coverage,.consecutive_infra_error]|@tsv')" == $'smoke_infra_error\tcoverage_replay_only\treplay_only\t1' ]] && echo 0 || echo 1)" \
    "state: $(cat "$d6/sb.json" 2>/dev/null)"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"pass\",\"reason\":\"ok\"}'" >/dev/null 2>&1 || true
  sbs_check "SBS-6b" "a pass line with NO coverage field is also a hold (consecutive_pass stays 2), and the infra counter keeps counting (2)" \
    "$([[ "$(sbs_jq "$d6/sb.json" '[.consecutive_pass,.consecutive_infra_error,.reason]|@tsv')" == $'2\t2\tcoverage_replay_only' ]] && echo 0 || echo 1)" "state: $(cat "$d6/sb.json" 2>/dev/null)"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"" >/dev/null 2>&1 || true
  sbs_check "SBS-6c" "a green after the holds resumes the soak (consecutive_pass 3, first_pass_at unchanged) and resets the infra counter" \
    "$([[ "$(sbs_jq "$d6/sb.json" '[.consecutive_pass,.consecutive_infra_error,.first_pass_at]|@tsv')" == "3"$'\t'"0"$'\t'"$fp6_first" ]] && echo 0 || echo 1)" "state: $(cat "$d6/sb.json" 2>/dev/null)"
  # Passes recorded before the shim evidence existed carry the old stamp: they must not count toward the restarted soak.
  printf '{"verdict":"pass","reason":"ok","ledger":"sdk-bash-smoke","coverage":"sdk_wrapper_shim_prodtuple","checked_at":1,"consecutive_pass":4,"first_pass_at":1}\n' > "$d6/sb.json"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d6/sb.json\"" >/dev/null 2>&1 || true
  sbs_check "SBS-6d" "four passes from before the shim evidence do not count: the next pass is the first of a new soak" \
    "$([[ "$(sbs_jq "$d6/sb.json" '[.verdict,.consecutive_pass,(.first_pass_at>1),.ledger]|@tsv')" == $'pass\t1\ttrue\tsdk-bash-smoke-shim' ]] && echo 0 || echo 1)" "state: $(cat "$d6/sb.json" 2>/dev/null)"

  # SBS-7: the stale warning at 3 consecutive infra errors: a journald row and a Sentry WARNING, never the page marker.
  local d7 st1 st2 st3
  d7=$(mktemp -d)
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d7/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out"); st1=$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d7/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out"); st2=$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d7/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  d=$(sbs_dir "$out"); st3=$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')
  sbs_check "SBS-7a" "no stale warning at 1 or 2 consecutive infra errors; the third emits SDK_BASH_SMOKE_STALE and a Sentry event at level warning" \
    "$([[ "$st1" == 0 && "$st2" == 0 && "$st3" == 1 && "$rc" -eq 0 && "$(sbs_jq "$d7/sb.json" '.consecutive_infra_error')" == 3 \
        && "$(jq -s -r '[.[] | select(.tags.event == "sdk_bash_smoke_stale")] | if length == 1 then (.[0] | [.level,.tags.op,.tags.event] | @tsv) else "n=" + (length|tostring) end' "$d/sentry.txt" 2>/dev/null)" == $'warning\tsandbox-canary\tsdk_bash_smoke_stale' ]] && echo 0 || echo 1)" \
    "stale rows: $st1/$st2/$st3 sentry: $(head -c 300 "$d/sentry.txt")"
  sbs_check "SBS-7b" "the stale warning is never the page: no SANDBOX_CANARY_FAIL row, no level-error event" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary" and .level == "error"')" == 0 ]] && echo 0 || echo 1)"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d7/sb.json\"" >/dev/null 2>&1 || true
  sbs_check "SBS-7c" "a verdict after the infra errors resets consecutive_infra_error to 0 and starts the soak at 1" \
    "$([[ "$(sbs_jq "$d7/sb.json" '[.consecutive_infra_error,.consecutive_pass]|@tsv')" == $'0\t1' ]] && echo 0 || echo 1)"

  # SBS-8: ledger atomicity. A failed write can never leave (or report) a coverage-less pass.
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=/nonexistent-sbs-dir/sb.json") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-8a" "an unwritable ledger reports smoke_infra_error ledger_write_failed (never a pass), writes no file, logs the failure, and the deploy continues" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$out" == *"SDK Bash smoke: verdict=smoke_infra_error reason=ledger_write_failed"* && ! -e /nonexistent-sbs-dir/sb.json \
        && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE: ledger_write_failed')" == 1 ]] && echo 0 || echo 1)"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=/nonexistent-sbs-dir/sb.json; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"boom\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-8b" "a ledger write failure does NOT silence a real failure: the page row is still emitted" \
    "$([[ "$rc" -eq 0 && "$(sbs_count "$d/logger.txt" 'reason=sdk_bash_smoke_failed: boom')" == 1 ]] && echo 0 || echo 1)"
  # The write is ONE record: the extra fields and the verdict land together (a reader never sees a verdict without coverage).
  sbs_check "SBS-8c" "the atomic write is a single write_sandbox_canary_state call carrying the extra-JSON argument (no second patch of the ledger)" \
    "$([[ "$(grep -cE '^[[:space:]]*write_sdk_bash_smoke_state "\$verdict" "\$reason" "\$extra"' "$DEPLOY_SCRIPT" || true)" == 1 \
        && "$(grep -cF 'write_sandbox_canary_state "$1" "$2" "" "$SDK_BASH_SMOKE_STATE_FILE" '"'sdk_bash_smoke_failed'"' "$SDK_BASH_SMOKE_LEDGER_STAMP" "${3:-}"' "$DEPLOY_SCRIPT" || true)" == 1 \
        && "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -cE '>[[:space:]]*"?\$SDK_BASH_SMOKE_STATE_FILE|(^|[[:space:]])mv[[:space:]]' || true)" == 0 ]] && echo 0 || echo 1)"

  # SBS-8d (A9): a failed ledger write also raises the stale warning (the counter cannot accumulate in a ledger that cannot be
  # written, so without this a persistent write failure is silent forever): prior counter + 1, reason ledger_write_failed, once.
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=/nonexistent-sbs-dir/sb.json") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-8d" "a failed ledger write emits ONE SDK_BASH_SMOKE_STALE row (consecutive_infra_error=1 last_reason=ledger_write_failed) and one warning-level Sentry event" \
    "$([[ "$rc" -eq 0 && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')" == 1 && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE: consecutive_infra_error=1 last_reason=ledger_write_failed')" == 1 \
        && "$(jq -s -r '[.[] | select(.tags.event == "sdk_bash_smoke_stale")] | if length == 1 then (.[0] | [.level,.extra.reason,.extra.consecutive_infra_error] | @tsv) else "n=" + (length|tostring) end' "$d/sentry.txt" 2>/dev/null)" == $'warning\tledger_write_failed\t1' \
        && "$(sbs_count "$d/logger.txt" 'SANDBOX_CANARY_FAIL')" == 0 ]] && echo 0 || echo 1)" \
    "$(grep -F 'SDK_BASH_SMOKE' "$d/logger.txt" | head -n 3 | tr '\n' '|')"
  # SBS-8d2: its own wording (the counter did NOT advance), not "N consecutive ... blind".
  sbs_check "SBS-8d2" "the ledger-write stale row and its Sentry message say the ledger write failed (consecutive_infra_error not advanced), not that the check is blind" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SDK smoke ledger write failed (consecutive_infra_error not advanced)')" == 1 && "$(sbs_count "$d/logger.txt" 'deploys in a row')" == 0 \
        && "$(jq -s -r '[.[] | select(.tags.event == "sdk_bash_smoke_stale")] | .[0].message' "$d/sentry.txt" 2>/dev/null)" == "SDK smoke ledger write failed (consecutive_infra_error not advanced)" ]] && echo 0 || echo 1)" \
    "$(jq -s -r '[.[] | select(.tags.event == "sdk_bash_smoke_stale")] | .[0].message' "$d/sentry.txt" 2>/dev/null)"
  # With a prior counter (2 infra errors recorded) a failed write that follows reports 3, and does not ALSO emit the ordinary >=3 row.
  local d8 st8
  d8=$(mktemp -d)
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d8/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d8/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1" >/dev/null 2>&1 || true
  # Age the recorded verdict: the write read-back accepts a record from the same second as the run, and two mock deploys finish
  # within one, so without this the unchanged ledger would read as a landed write.
  jq '.checked_at = 1' "$d8/sb.json" > "$d8/sb.aged" && mv "$d8/sb.aged" "$d8/sb.json"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d8/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1; export MOCK_MV_FAIL_DEST=\"$d8/sb.json\"") && rc=0 || rc=$?
  d=$(sbs_dir "$out"); st8=$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')
  sbs_check "SBS-8e" "a failed write after two recorded infra errors reports consecutive_infra_error=3 with reason ledger_write_failed, exactly once (no double emit)" \
    "$([[ "$rc" -eq 0 && "$st8" == 1 && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE: consecutive_infra_error=3 last_reason=ledger_write_failed')" == 1 && "$(sbs_jq "$d8/sb.json" '.consecutive_infra_error')" == 2 ]] && echo 0 || echo 1)" \
    "stale rows: $st8 ledger: $(cat "$d8/sb.json" 2>/dev/null)"
  # A9 / data-integrity: a FAILED verdict whose write did not land must not leave the previous record behind (a stale
  # consecutive_pass would read as a soak this failure should have reset); an infra verdict leaves the prior record alone.
  local d9s
  d9s=$(mktemp -d)
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"" >/dev/null 2>&1 || true
  sbs_check "SBS-8f/precondition" "the prior ledger holds consecutive_pass 2 before the failing write (positive control for the rows below)" \
    "$([[ "$(sbs_jq "$d9s/sb.json" '.consecutive_pass')" == 2 ]] && echo 0 || echo 1)" "ledger: $(cat "$d9s/sb.json" 2>/dev/null)"
  # Age the recorded verdict: the removal is scoped to a record OLDER than this run (checked_at < t0), and two mock deploys finish
  # within one second of the third.
  jq '.checked_at = 1' "$d9s/sb.json" > "$d9s/sb.aged" && mv "$d9s/sb.aged" "$d9s/sb.json"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"; export MOCK_MV_FAIL_DEST=\"$d9s/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"boom\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-8f" "a sdk_bash_smoke_failed verdict whose write failed removes the stale record (no leftover consecutive_pass), still pages, deploy continues" \
    "$([[ "$rc" -eq 0 && ! -e "$d9s/sb.json" && "$(sbs_count "$d/logger.txt" 'reason=sdk_bash_smoke_failed: boom')" == 1 && "$out" == *"$swap_msg"* ]] && echo 0 || echo 1)" \
    "ledger: $(cat "$d9s/sb.json" 2>/dev/null)"
  # (M6 mutant) the failed-verdict + failed-write path ALSO raises the ledger-write stale row once, from the prior counter + 1.
  sbs_check "SBS-8f2" "a failed verdict whose write failed also raises ONE SDK_BASH_SMOKE_STALE row (ledger_write_failed, counter 1), so the lost write is not silent" \
    "$([[ "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE')" == 1 && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STALE: consecutive_infra_error=1 last_reason=ledger_write_failed')" == 1 ]] && echo 0 || echo 1)" \
    "$(grep -F 'SDK_BASH_SMOKE' "$d/logger.txt" | head -n 4 | tr '\n' '|')"
  # The removal is guarded: a record under a FOREIGN ledger stamp, or one that is not older than this run (it landed), stays.
  local d9f
  d9f=$(mktemp -d)
  printf '{"verdict":"pass","ledger":"workspace-isolation","checked_at":1,"consecutive_pass":2}\n' > "$d9f/sb.json"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9f/sb.json\"; export MOCK_MV_FAIL_DEST=\"$d9f/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"boom\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  sbs_check "SBS-8f3" "a failed verdict whose write failed does NOT delete a record stamped by another ledger" \
    "$([[ "$rc" -eq 0 && -e "$d9f/sb.json" && "$(sbs_jq "$d9f/sb.json" '.ledger')" == workspace-isolation ]] && echo 0 || echo 1)" "ledger: $(cat "$d9f/sb.json" 2>/dev/null)"
  printf '{"verdict":"pass","ledger":"sdk-bash-smoke-shim","checked_at":4102444800,"consecutive_pass":2}\n' > "$d9f/sb.json"
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9f/sb.json\"; export MOCK_MV_FAIL_DEST=\"$d9f/sb.json\"; export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"boom\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  sbs_check "SBS-8f4" "a failed verdict whose write failed does NOT delete a record that is not older than this run (checked_at >= t0: it landed)" \
    "$([[ "$rc" -eq 0 && -e "$d9f/sb.json" && "$(sbs_jq "$d9f/sb.json" '.checked_at')" == 4102444800 ]] && echo 0 || echo 1)" "ledger: $(cat "$d9f/sb.json" 2>/dev/null)"
  rm -rf "$d9f"
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"" >/dev/null 2>&1 || true
  run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"" >/dev/null 2>&1 || true
  out=$(run_sbs_deploy "export SDK_BASH_SMOKE_STATE_FILE=\"$d9s/sb.json\"; export MOCK_MV_FAIL_DEST=\"$d9s/sb.json\"; export MOCK_SMOKE_PROBE_ABSENT=1") && rc=0 || rc=$?
  sbs_check "SBS-8g" "control: an infra verdict whose write failed leaves the previous record untouched (the removal is scoped to a failed verdict)" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d9s/sb.json" '.consecutive_pass')" == 2 ]] && echo 0 || echo 1)" "ledger: $(cat "$d9s/sb.json" 2>/dev/null)"
  # One stamp: ci-deploy.sh has ONE readonly variable (every other use goes through it); cat-deploy-state.sh keeps its own literal
  # because it is a separate host script, so the two spellings are pinned equal here.
  local stamp_ci stamp_cat_n stamp_cat_ok
  stamp_ci=$(sed -n 's/^readonly SDK_BASH_SMOKE_LEDGER_STAMP="\(.*\)"$/\1/p' "$DEPLOY_SCRIPT")
  stamp_cat_n=$(grep -c 'sdk-bash-smoke-shim"' "$(dirname "$DEPLOY_SCRIPT")/cat-deploy-state.sh" || true)
  stamp_cat_ok=$(grep -E 'canary_state_json "\$f" "sdk-bash-smoke-shim"|\$stamp" == "sdk-bash-smoke-shim"' "$(dirname "$DEPLOY_SCRIPT")/cat-deploy-state.sh" | grep -c . || true)
  sbs_check "SBS-8h" "the ledger stamp has one spelling in ci-deploy.sh (the readonly variable) and equals cat-deploy-state.sh's literal at both of its uses" \
    "$([[ "$stamp_ci" == "sdk-bash-smoke-shim" && "$stamp_cat_n" -ge 2 && "$stamp_cat_ok" == 2 \
        && "$(grep -v '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -c "'sdk-bash-smoke[^']*'\|\"sdk-bash-smoke[^\"]*\"" || true)" == 1 ]] && echo 0 || echo 1)" \
    "ci=[$stamp_ci] cat-literals=$stamp_cat_n/$stamp_cat_ok"

  # SBS-9: scrubbing. A credential-shaped string in the probe's reason never reaches the ledger or journald (synthesized by concatenation).
  local fake_dp="dp.""st.""prd.""abcdefghijklmnop1234567890"
  out=$(run_sbs_deploy "export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"leak $fake_dp end\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-9" "a credential-shaped token in the reason is redacted before the ledger, the journald page and the Sentry event" \
    "$([[ "$rc" -eq 0 && "$(sbs_jq "$d/sb-state.json" '.reason')" == *"dp.REDACTED"* ]] && ! grep -qF "$fake_dp" "$d/sb-state.json" "$d/logger.txt" "$d/sentry.txt" && echo 0 || echo 1)" \
    "reason: $(sbs_jq "$d/sb-state.json" '.reason')"

  # SBS-10: a fresh nonce per run.
  local n1 n2
  out=$(run_sbs_deploy "") && rc=0 || rc=$?; d=$(sbs_dir "$out")
  n1=$({ sed -n 's/.* NONCE=\([0-9a-f]*\) .*/\1/p' "$d/smoke-argv.log" || true; } | head -n 1)
  out=$(run_sbs_deploy "") && rc=0 || rc=$?; d=$(sbs_dir "$out")
  n2=$(sed -n 's/.* NONCE=\([0-9a-f]*\) .*/\1/p' "$d/smoke-argv.log" | head -n 1)
  sbs_check "SBS-10" "the nonce is fresh per run (two runs, two different 32-hex values)" \
    "$([[ "$n1" =~ ^[0-9a-f]{32}$ && "$n2" =~ ^[0-9a-f]{32}$ && "$n1" != "$n2" ]] && echo 0 || echo 1)" "n1=$n1 n2=$n2"

  # SBS-11: ledger-aliasing guard. Pointing the smoke ledger at another canary ledger skips the smoke entirely.
  local d11
  d11=$(mktemp -d)
  out=$(run_sbs_deploy "export SANDBOX_CANARY_STATE_FILE=\"$d11/shared.json\"; export SDK_BASH_SMOKE_STATE_FILE=\"$d11/shared.json\"") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-11" "an aliased SDK_BASH_SMOKE_STATE_FILE skips the smoke (no exec, warning logged, nothing written, deploy continues)" \
    "$([[ "$rc" -eq 0 && ! -s "$d/smoke-argv.log" && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE_STATE_FILE aliases another canary ledger')" == 1 ]] && ! grep -q sdk-bash-smoke "$d11/shared.json" 2>/dev/null && echo 0 || echo 1)"

  # SBS-12: static source pins (the host-side timeout cannot be seen through the mock; the call site and wiring are census-checked).
  sbs_check "SBS-12a" "the host-side timeout wraps the probe's docker exec in SOURCE (SDK_BASH_SMOKE_TIMEOUT, default 150, above the probe's 120 s internal cap)" \
    "$(grep -qF 'timeout "$SDK_BASH_SMOKE_TIMEOUT" docker exec -w /app "$ctr" /usr/bin/env -i' "$DEPLOY_SCRIPT" && grep -qF 'SDK_BASH_SMOKE_TIMEOUT="${SDK_BASH_SMOKE_TIMEOUT:-150}"' "$DEPLOY_SCRIPT" && echo 0 || echo 1)"
  # (comment-stripped: a commented-out copy of the line must not satisfy the pin)
  sbs_check "SBS-12a2" "the PRE-exec is capped by its OWN SDK_BASH_SMOKE_PREEXEC_TIMEOUT (default 20) in SOURCE, not by the 150 s probe cap" \
    "$([[ "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cF 'timeout "$SDK_BASH_SMOKE_PREEXEC_TIMEOUT" docker exec "$ctr" /bin/sh -c' || true)" == 1 \
        && "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cF 'SDK_BASH_SMOKE_PREEXEC_TIMEOUT="${SDK_BASH_SMOKE_PREEXEC_TIMEOUT:-20}"' || true)" == 1 \
        && "$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" | grep -cF 'timeout "$SDK_BASH_SMOKE_TIMEOUT" docker exec "$ctr" /bin/sh' || true)" == 0 ]] && echo 0 || echo 1)"
  sbs_check "SBS-12b" "the call site is exactly one 'run_sdk_bash_smoke || true' (no verdict may abort a deploy under set -e)" \
    "$([[ "$(grep -cE '^[[:space:]]*run_sdk_bash_smoke( \|\| true)?[[:space:]]*(#.*)?$' "$DEPLOY_SCRIPT" || true)" == 1 && "$(grep -cE '^[[:space:]]*run_sdk_bash_smoke \|\| true[[:space:]]*$' "$DEPLOY_SCRIPT" || true)" == 1 ]] && echo 0 || echo 1)"
  sbs_check "SBS-12c" "the smoke never targets the live prod container: every docker exec in run_sdk_bash_smoke names \$ctr (the canary) and nothing else" \
    "$([[ "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -E 'docker exec' | grep -vc '"\$ctr"' || true)" == 0 \
        && "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -c 'ctr="soleur-web-platform-canary"' || true)" == 1 ]] && echo 0 || echo 1)"
  # (the one `exit 66` allowed is the in-container pre-exec script inside the single-quoted `sh -c` string, not the deploy's own exit)
  sbs_check "SBS-12d" "the smoke function never calls final_write_state, exit, or rollback (no verdict changes the deploy outcome)" \
    "$([[ "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -vE '^[[:space:]]*#' | grep -vF "|| exit 66; printf %s" | grep -cE 'final_write_state|(^|[^a-z_])exit([^a-z_]|$)|rollback|docker (stop|rm)' || true)" == 0 ]] && echo 0 || echo 1)"
  # SBS-12e (F4): source ordering. The smoke call is AFTER the GitHub App key gate and is the first statement of its own
  # `if [[ "$CANARY_HEALTHY" == "true" ]]` block (a rejected key must skip it).
  local key_src smoke_src prev_line want_if
  want_if='if [[ "$CANARY_HEALTHY" == "true" ]]; then'
  key_src=$({ grep -n '^[[:space:]]*if \[\[ "\$CANARY_HEALTHY" == "true" \]\] && ! github_app_key_canary_check' "$DEPLOY_SCRIPT" || true; } | head -n 1 | cut -d: -f1)
  smoke_src=$({ grep -nE '^[[:space:]]*run_sdk_bash_smoke \|\| true[[:space:]]*$' "$DEPLOY_SCRIPT" || true; } | head -n 1 | cut -d: -f1)
  prev_line=$(sed -n "$((${smoke_src:-1} - 1))p" "$DEPLOY_SCRIPT" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  sbs_check "SBS-12e" "the call site is after the GitHub App key gate, directly inside its own CANARY_HEALTHY check" \
    "$([[ -n "$key_src" && -n "$smoke_src" && "$key_src" -lt "$smoke_src" && "$prev_line" == "$want_if" ]] && echo 0 || echo 1)" \
    "key=$key_src smoke=$smoke_src prev=[$prev_line]"
  # SBS-12f (F4): the dispatched marker is ONE literal in both files, next to `state.dispatched = true` in the probe.
  local probe_src
  probe_src="$(dirname "$DEPLOY_SCRIPT")/lib/sdk-bash-probe.mjs"
  # The 124 arm moved out of run_sdk_bash_smoke into the sourced lib shared with the runtime synthetic (ADR-079 "Addendum — 2026-10-22 (#10455 b)"):
  # the marker is read there, and the function reaches it through sdk_bash_map_result.
  local verdict_lib
  verdict_lib="$(dirname "$DEPLOY_SCRIPT")/sdk-bash-verdict.sh"
  sbs_check "SBS-12f" "SDK_BASH_DISPATCHED is printed by the probe beside state.dispatched = true and read by the 124 arm in the shared verdict lib the smoke calls (parity)" \
    "$([[ "$(grep -A1 'state\.dispatched = true;' "$probe_src" | grep -c 'SDK_BASH_DISPATCHED' || true)" -ge 1 \
        && "$(grep -cF 'SDK_BASH_DISPATCHED' "$verdict_lib" || true)" -ge 1 \
        && "$(awk '/^run_sdk_bash_smoke\(\) \{/{f=1} f{print} f&&/^\}/{exit}' "$DEPLOY_SCRIPT" | grep -cF 'sdk_bash_map_result' || true)" -ge 1 ]] && echo 0 || echo 1)"
  # SBS-13: the deploy gate for a bypassed shim, on the two copies made for SBS-2e. Disarmed, every row says what an armed gate would
  # have done and nothing is blocked; armed, only a bypass is blocked.
  local bypass_out="export MOCK_SMOKE_OUT='$bypass_line'" gate_case gate_want gate_env
  sbs_check "SBS-13a" "the gate is one readonly constant, 0 or 1, with no environment override; the disarmed and the armed copy differ in that line only" \
    "$([[ "$(grep -cE '^readonly SDK_BASH_GATE_ARMED=[01]$' "$DEPLOY_SCRIPT" || true)" == 1 && "$(grep -cE 'SDK_BASH_GATE_ARMED[:=?+-]' "$DEPLOY_SCRIPT" || true)" == 1 \
        && "$({ diff "$gate_dir/0/ci-deploy.sh" "$gate_dir/1/ci-deploy.sh" || true; } | grep '^[<>]' || true)" == $'< readonly SDK_BASH_GATE_ARMED=0\n> readonly SDK_BASH_GATE_ARMED=1' ]] && echo 0 || echo 1)"
  gate_row() { { grep -F 'SDK_BASH_SMOKE: verdict=' "$1/logger.txt" || true; } | sed -n 's/.* coverage=[^ ]* \(gate_armed=[01] would_block=[01]\) image_tag=.*/\1/p'; }
  # One case per verdict class: <name>|<would_block>|<extra env>. Disarmed AND armed, only shim_bypassed may ever block.
  local -a gate_cases=(
    "pass|0|:"
    "shim_bypassed|1|$bypass_out"
    "other_failure|0|export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"apply-seccomp: shim_bypassed is quoted here\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'"
    "infra_error|0|export MOCK_SMOKE_PROBE_ABSENT=1"
    "infra_error_naming_the_reason|0|export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"smoke_infra_error\",\"reason\":\"shim_bypassed\",\"coverage\":\"replay_only\"}'"
    "bypass_other_fields|1|export MOCK_SMOKE_OUT='SDK_BASH_RESULT {\"verdict\":\"sdk_bash_smoke_failed\",\"reason\":\"shim_bypassed userns_denied=1 proc_pid_count=1\",\"coverage\":\"sdk_wrapper_shim_prodtuple\"}'"
    "bypass_ledger_write_failed|1|export SDK_BASH_SMOKE_STATE_FILE=/nonexistent-sbs-dir/sb.json; $bypass_out"
  )
  for gate_case in "${gate_cases[@]}"; do
    gate_want="${gate_case#*|}"; gate_env="${gate_want#*|}"; gate_want="${gate_want%%|*}"; gate_case="${gate_case%%|*}"
    out=$(run_sbs_deploy "$disarmed; $gate_env") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    sbs_check "SBS-13b/$gate_case" "disarmed: the deploy swaps and the row says gate_armed=0 would_block=$gate_want" \
      "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(gate_row "$d")" == "gate_armed=0 would_block=$gate_want" && "$(sbs_count "$d/logger.txt" 'canary_shim_bypassed')" == 0 ]] && echo 0 || echo 1)" \
      "rc=$rc row=[$(gate_row "$d")]"
    out=$(run_sbs_deploy "$armed; $gate_env") && rc=0 || rc=$?
    d=$(sbs_dir "$out")
    if [[ "$gate_want" == 1 ]]; then
      sbs_check "SBS-13c/$gate_case" "armed: no swap, exit 1, DEPLOY_ROLLBACK reason=canary_shim_bypassed, and the page says the deploy was blocked" \
        "$([[ "$rc" -eq 1 && "$out" != *"$swap_msg"* && "$(gate_row "$d")" == "gate_armed=1 would_block=1" \
            && "$(sbs_count "$d/logger.txt" '(reason=canary_shim_bypassed), keeping previous version')" == 1 \
            && "$(sbs_count "$d/logger.txt" '(op=sandbox-canary; deploy BLOCKED, the previous container still serves)')" == 1 \
            && "$(sbs_sentry_events "$d/sentry.txt" '.tags.op == "sandbox-canary" and (.message | endswith("deploy BLOCKED, the previous container still serves"))')" == 1 \
            && "$(grep -c 'NOT rolled back\|never gated' "$d/sentry.txt" || true)" == 0 ]] && echo 0 || echo 1)" \
        "rc=$rc row=[$(gate_row "$d")] $({ grep -F 'DEPLOY_ROLLBACK' "$d/logger.txt" || true; } | head -n 1)"
    else
      sbs_check "SBS-13c/$gate_case" "armed: this verdict does not block; the deploy swaps" \
        "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(gate_row "$d")" == "gate_armed=1 would_block=0" && "$(sbs_count "$d/logger.txt" 'deploy BLOCKED')" == 0 ]] && echo 0 || echo 1)" \
        "rc=$rc row=[$(gate_row "$d")]"
    fi
  done
  # A retry of the same bad image is blocked again: the decision is read from this run's verdict, never from the ledger.
  local d13
  d13=$(mktemp -d)
  run_sbs_deploy "$armed; export SDK_BASH_SMOKE_STATE_FILE=\"$d13/sb.json\"; $bypass_out" >/dev/null 2>&1 || true
  out=$(run_sbs_deploy "$armed; export SDK_BASH_SMOKE_STATE_FILE=\"$d13/sb.json\"; $bypass_out") && rc=0 || rc=$?
  sbs_check "SBS-13d" "armed: a second deploy of the same bypassing image is blocked too" \
    "$([[ "$rc" -eq 1 && "$out" != *"$swap_msg"* ]] && echo 0 || echo 1)" "rc=$rc"
  # ... and the good image after it is not: a recorded bypass must not outlive its deploy.
  out=$(run_sbs_deploy "$armed; export SDK_BASH_SMOKE_STATE_FILE=\"$d13/sb.json\"") && rc=0 || rc=$?
  sbs_check "SBS-13e" "armed: the next good image swaps although the ledger still holds the bypass" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* ]] && echo 0 || echo 1)" "rc=$rc"
  out=$(run_sbs_deploy "$armed; export SANDBOX_CANARY_STATE_FILE=\"$d13/shared.json\"; export SDK_BASH_SMOKE_STATE_FILE=\"$d13/shared.json\"; $bypass_out") && rc=0 || rc=$?
  d=$(sbs_dir "$out")
  sbs_check "SBS-13f" "armed with an aliased ledger: the smoke is skipped, no row is written, and the script neither aborts nor blocks" \
    "$([[ "$rc" -eq 0 && "$out" == *"$swap_msg"* && "$(sbs_count "$d/logger.txt" 'SDK_BASH_SMOKE: verdict=')" == 0 ]] && echo 0 || echo 1)" "rc=$rc"
  rm -rf "$gate_dir" "$d13"
  rm -rf "$d2" "$d6" "$d7" "$d8" "$d9s" "$d11"
}

assert_sdk_bash_smoke

echo ""
echo "--- Bwrap userns sysctl drift detector (non-blocking) ---"

assert_bwrap_userns_drift_detector_nonblocking() {
  # Follow-up to #4932/#4941: ci-deploy.sh must read the host sysctl
  # kernel.apparmor_restrict_unprivileged_userns after the prod container starts
  # and surface a drift WARN — but it must be NON-BLOCKING (detection only), so a
  # drift reading never rolls back a deploy the way the reverted #4932 gating
  # probe did. Source-level guard: the drift branch must use `logger`, and the
  # whole userns check must NOT call `final_write_state 1` or `exit` (anchored on
  # the unique message tokens; non-vacuous — neither token existed pre-#4941).
  TOTAL=$((TOTAL + 1))

  local block
  # Extract the userns check block: the logger lines from the first
  # BWRAP_USERNS_SYSCTL token through the trailing "Deploy succeeded".
  block=$(awk '/BWRAP_USERNS_SYSCTL/{f=1} f{print} /Deploy succeeded/{f=0}' "$DEPLOY_SCRIPT" 2>/dev/null)

  # `|| true`: grep -c exits 1 on zero matches, which would abort under set -e.
  local has_ok has_drift gates
  has_ok=$(printf '%s\n' "$block" | grep -cF "BWRAP_USERNS_SYSCTL_CHECK: ok" || true)
  has_drift=$(printf '%s\n' "$block" | grep -cF "BWRAP_USERNS_SYSCTL_DRIFT" || true)
  # Non-blocking: the block must not contain a failure-write or exit.
  gates=$(printf '%s\n' "$block" | grep -cE 'final_write_state 1|exit 1|exit 0' || true)

  if [[ "$has_ok" -ge 1 && "$has_drift" -ge 1 && "$gates" -eq 0 ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: userns sysctl drift detector present and non-blocking"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: userns drift detector must be present and non-blocking (ok=$has_ok drift=$has_drift gating_calls=$gates)"
  fi
}

assert_bwrap_userns_drift_detector_nonblocking

echo ""
echo "--- Env file cleanup on all exit paths ---"

assert_env_file_cleanup() {
  local description="$1"
  local extra_env="${2:-}"

  TOTAL=$((TOTAL + 1))

  # Tracker dir survives both the deploy process and test subshell
  local tracker_dir
  tracker_dir=$(mktemp -d)

  local output actual_exit
  output=$(
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
    # Redirect the plugin-seed bind-mount under MOCK_DIR so the seed block can
    # mkdir/find/cp/sentinel-write without needing /mnt/data on the runner.
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    # #5669: keep the cron-drain lease + state writes off /mnt/data and /var/run
    # on the runner unless the caller pinned them (drain tests do).
    if [[ -z "${CRON_DEPLOY_LEASE_FILE:-}" ]]; then
      export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    fi
    if [[ -z "${CRON_DRAIN_STATE_FILE:-}" ]]; then
      export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    fi
    export ENV_FILE_TRACKER="$tracker_dir/env_file_path"
    create_base_mocks "$MOCK_DIR"
    # Default docker mock already honors MOCK_DOCKER_RUN_FAIL_CANARY and returns
    # exit 0 for exec (the cleanup scenario never needs bwrap tracing).

    # Mock mktemp: create a real temp file but record its path to the tracker
    cat > "$MOCK_DIR/mktemp" << 'MOCK'
#!/bin/bash
tmpfile=$(/usr/bin/mktemp "$@")
if [[ -n "${ENV_FILE_TRACKER:-}" ]]; then
  echo "$tmpfile" > "$ENV_FILE_TRACKER"
fi
echo "$tmpfile"
MOCK
    chmod +x "$MOCK_DIR/mktemp"

    eval "$extra_env"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # Check: does the env file still exist?
  if [[ -f "$tracker_dir/env_file_path" ]]; then
    local env_file_path
    env_file_path=$(cat "$tracker_dir/env_file_path")
    if [[ ! -f "$env_file_path" ]]; then
      PASS=$((PASS + 1))
      echo "  PASS: $description"
    else
      FAIL=$((FAIL + 1))
      echo "  FAIL: $description (env file still exists: $env_file_path)"
      rm -f "$env_file_path"  # clean up leaked file
    fi
  else
    # No env file was ever created (e.g., failure before resolve_env_file)
    PASS=$((PASS + 1))
    echo "  PASS: $description (no env file created)"
  fi

  rm -rf "$tracker_dir"
}

assert_env_file_cleanup "canary crash cleans up env file" \
  "export MOCK_DOCKER_RUN_FAIL_CANARY=1"

assert_env_file_cleanup "successful deploy cleans up env file" ""

echo ""
echo "--- Deploy state file (#2185 observability) ---"

# assert_state_contains: runs deploy, then parses the state file written by ci-deploy.sh.
# Validates .exit_code and .reason via jq (falls back to grep if jq unavailable).
# Signature: assert_state_contains <description> <expected_reason> <expected_exit_code> [<cmd>] [<extra_env>] [<runner>]
#   <runner> defaults to run_deploy_traced. Pass run_deploy_doppler for scenarios
#   that need the restricted PATH + configurable doppler mock (doppler_* reasons).
assert_state_contains() {
  local description="$1"
  local expected_reason="$2"
  local expected_exit_code="$3"
  # Use ${4-default} (no colon) so an explicitly empty "" for cmd is preserved
  # -- needed to exercise the command_missing branch.
  local cmd="${4-deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0}"
  local extra_env="${5:-}"
  local runner="${6:-run_deploy_traced}"

  TOTAL=$((TOTAL + 1))

  # State file lives outside the per-run MOCK_DIR so we can read it after the subshell cleans up.
  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"

  local output actual_exit
  output=$(
    eval "$extra_env"
    export CI_DEPLOY_STATE="$state_file"
    "$runner" "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local actual_reason actual_exit_code
  if [[ ! -f "$state_file" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (state file was never written)"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

  if [[ "$actual_reason" == "$expected_reason" ]] && [[ "$actual_exit_code" == "$expected_exit_code" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description (reason=$actual_reason exit_code=$actual_exit_code script_exit=$actual_exit)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        expected: reason=$expected_reason exit_code=$expected_exit_code"
    echo "        actual:   reason=$actual_reason exit_code=$actual_exit_code"
    echo "        state:    $(cat "$state_file")"
    echo "        output:   $output"
  fi

  rm -rf "$state_dir"
}

# Happy path -> reason="ok", exit_code=0
assert_state_contains "happy path writes reason=ok" "ok" "0"

# Low disk -> reason="insufficient_disk_space"
assert_state_contains "low disk writes reason=insufficient_disk_space" \
  "insufficient_disk_space" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DF_LOW=1"

# Flock contention -> reason="lock_contention"
assert_state_contains "flock contention writes reason=lock_contention" \
  "lock_contention" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_FLOCK_CONTENDED=1"

# Docker pull failure -> reason=image_pull_failed (#6005). The pull is now against a
# PRIVATE package (M2 SPOF), so a denial is caught explicitly and a scrubbed, no-SSH
# pull_failure_event fires before aborting — replacing the legacy "unhandled" EXIT-trap
# fallthrough (the #2202 follow-up this comment anticipated).
assert_state_contains "docker pull fail writes reason=image_pull_failed (#6005)" \
  "image_pull_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_PULL_FAIL=1"

# Canary container run crash -> unhandled via set -e. Today's behavior: docker run
# failures for the canary container fall through to the EXIT trap as "unhandled"
# (no explicit canary_crashed handler). When the follow-up adds a canary_crashed
# reason, this assertion will fail and force a single-direction update.
assert_state_contains "canary container run crash writes reason=unhandled" \
  "unhandled" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_RUN_FAIL_CANARY=1"

# Canary health probe failure -> reason=canary_health_failed (per-layer reason
# taxonomy added in #3014 — replaces the legacy generic canary_failed reason).
assert_state_contains "canary health failure writes reason=canary_health_failed" \
  "canary_health_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_CANARY_FAIL=1"

# Per-layer canary failure reasons — each layer fails independently and writes
# its own reason for incident attribution.
assert_state_contains "canary /login 5xx writes reason=canary_login_failed" \
  "canary_login_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_LOGIN_5XX=1"

assert_state_contains "canary /dashboard 5xx writes reason=canary_dashboard_5xx" \
  "canary_dashboard_5xx" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_DASH_5XX=1"

assert_state_contains "canary error-boundary marker in body writes reason=canary_error_boundary" \
  "canary_error_boundary" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_CURL_DASH_ERROR_BODY=1"

assert_state_contains "canary Layer 3 JWT-claims failure writes reason=canary_layer3_jwt_claims" \
  "canary_layer3_jwt_claims" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_LAYER3_FAIL=1"

# -- Command parsing reason coverage (#2202) --
# These validations run BEFORE flock and Doppler resolution, so run_deploy_traced
# (with its generic docker/doppler mocks) exercises them correctly.

# Empty SSH_ORIGINAL_COMMAND -> reason=command_missing
assert_state_contains "empty command writes reason=command_missing" \
  "command_missing" "1" \
  ""

# Wrong field count (not 4) -> reason=command_malformed
assert_state_contains "malformed command writes reason=command_malformed" \
  "command_malformed" "1" \
  "deploy"

# Unknown action verb -> reason=action_unknown
assert_state_contains "unknown action writes reason=action_unknown" \
  "action_unknown" "1" \
  "notify web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# Unknown component -> reason=component_unknown
assert_state_contains "unknown component writes reason=component_unknown" \
  "component_unknown" "1" \
  "deploy unknown-app ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# Wrong image for component -> reason=image_mismatch
assert_state_contains "wrong image writes reason=image_mismatch" \
  "image_mismatch" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-attacker-repo v1.0.0"

# Malformed semver tag -> reason=tag_malformed
assert_state_contains "bad tag writes reason=tag_malformed" \
  "tag_malformed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform latest"

# -- Doppler reason coverage (#2202), RE-ORDERED by #8036 1c --------------------------------
# Doppler reasons require run_deploy_doppler (restricted PATH + configurable doppler mock);
# pass it as the 6th arg to assert_state_contains.
#
# THE TERMINAL REASON MOVED, AND THAT IS A REAL CONSEQUENCE OF 1c, NOT A TEST DETAIL.
# `resolve_env_file` still classifies a Doppler failure into `doppler_unavailable` /
# `doppler_token_missing` / `doppler_fetch_failed`, and those arms are UNCHANGED. But it runs
# AFTER the pull, and after 1c the pull is the first thing a Doppler-less host cannot do: zot is
# the only registry, its URL and credential come from Doppler, and there is no GHCR fallback to
# carry the deploy to `resolve_env_file` any more. So the deploy now dies at the pull with
# `image_pull_failed`, and the three specific reasons are UNREACHABLE on the paths that used to
# produce them.
#
# That loses diagnostic specificity, so 1c pays it back where it is lost rather than accepting
# it: the terminal `pull_failure_event` carries `ZOT_GATE_STATUS`, and `zot_gate_and_login` emits
# a matching `ZOT_GATE_DEGRADED: reason=<measured>` journald line. The rows below assert BOTH —
# the new terminal reason AND that the cause is still named — because asserting only
# `image_pull_failed` would pass against a version that reports a credential problem as a bare
# registry outage, which is the regression this pairing exists to prevent.
#
# (Pre-1c these read `doppler_unavailable` / `doppler_token_missing` / `doppler_fetch_failed`
# with exit 1. The exit code is unchanged.)
_assert_doppler_pull_terminal() {
  local desc="$1" extra="$2" want_gate_reason="$3"
  TOTAL=$((TOTAL + 1))
  local sd sf out rc=0 reason exitc
  sd=$(mktemp -d); sf="$sd/ci-deploy.state"
  out=$(
    eval "$extra"
    export CI_DEPLOY_STATE="$sf"
    export MOCK_LOGGER_CAPTURE_FILE="$sd/logger.txt"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || rc=$?
  read_state_reason_and_exit "$sf" reason exitc
  local gate_named=n
  grep -qF "ZOT_GATE_DEGRADED: reason=${want_gate_reason}" "$sd/logger.txt" 2>/dev/null && gate_named=y
  if [[ "$rc" -eq 1 && "$reason" == "image_pull_failed" && "$gate_named" == "y" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $desc (rc=$rc reason=$reason gate_reason_named=$gate_named, want rc=1 / image_pull_failed / ${want_gate_reason})"
    grep -E 'ZOT_GATE|IMAGE_PULL' "$sd/logger.txt" 2>/dev/null | sed 's/^/          /' | head -5
  fi
  rm -rf "$sd"
}
_assert_doppler_pull_terminal \
  "missing doppler binary -> image_pull_failed, cause named no_doppler_binary (#8036 1c)" \
  "export MOCK_DOPPLER_MISSING=1" no_doppler_binary
_assert_doppler_pull_terminal \
  "unset DOPPLER_TOKEN -> image_pull_failed, cause named no_doppler_token (#8036 1c)" \
  "export MOCK_DOPPLER_TOKEN_UNSET=1" no_doppler_token
_assert_doppler_pull_terminal \
  "doppler fetch failure -> image_pull_failed, cause named cred_read_failed (#8036 1c)" \
  "export MOCK_DOPPLER_FAIL=1" cred_read_failed

# -- Bwrap sandbox verification failure (#2202) --
# canary_sandbox_failed is written when `docker exec soleur-web-platform-canary bwrap ...`
# fails after the canary is running and healthy. Needs a custom docker mock that accepts
# `run` and curl-health-check but fails on `exec ... bwrap`.
assert_canary_sandbox_failed_state() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"

  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local actual_reason actual_exit_code
  if [[ ! -f "$state_file" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: canary_sandbox_failed writes reason (state file was never written)"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

  if [[ "$actual_reason" == "canary_sandbox_failed" ]] && [[ "$actual_exit_code" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: bwrap sandbox failure writes reason=canary_sandbox_failed"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: bwrap sandbox failure writes reason=canary_sandbox_failed"
    echo "        expected: reason=canary_sandbox_failed exit_code=1"
    echo "        actual:   reason=$actual_reason exit_code=$actual_exit_code"
    echo "        state:    $(cat "$state_file")"
    echo "        output:   $output"
  fi

  rm -rf "$state_dir"
}

assert_canary_sandbox_failed_state

# -- #8016: the blocking bwrap probe must self-report --------------------------------
# The 2026-09-09 v0.264.6 rollback emitted exactly one journald line:
#   DEPLOY_ROLLBACK: bwrap sandbox non-functional in <registry>/<image>:v0.264.6
# and nothing else. `2>&1` inside the `if !` merged the probe's stderr into the
# script's stdout, which journald never sees, so the deploy rolled back leaving zero
# evidence of cause. These scenarios pin the fields that make the next occurrence
# self-diagnosing.
#
# Anchor discipline (cq-assert-anchor-not-bare-token): every assertion SELECTS the one
# line containing the rollback marker and then tests fields ON THAT LINE. A bare
# `grep -q err_chars` over the whole capture would pass on any line anywhere. A second
# DEPLOY_ROLLBACK emitter (canary-health) lives in the same file, which is why the
# selector is the full 'bwrap sandbox non-functional' phrase and never DEPLOY_ROLLBACK
# alone -- and why the match count is asserted to be exactly 1 rather than head -1'd
# (head -1 stops at the first match and makes the count assertion vacuous).
assert_blocking_probe_line() {
  local desc="$1" stderr_val="$2" rc_val="$3" sleep_val="$4"
  shift 4
  # remaining args: extended-regex field assertions applied to the SELECTED line
  TOTAL=$((TOTAL + 1))

  local d state_file logger_file output
  d=$(mktemp -d)
  state_file="$d/ci-deploy.state"
  logger_file="$d/logger.txt"
  : > "$logger_file"

  output=$(
    # These exports live INSIDE this subshell on purpose. Hoisting
    # MOCK_LOGGER_CAPTURE_FILE to file scope contaminates the four later scenarios
    # that arm their own capture file.
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="$stderr_val"
    export MOCK_BWRAP_FAIL_RC="$rc_val"
    [[ -n "$sleep_val" ]] && export MOCK_BWRAP_FAIL_SLEEP="$sleep_val"
    [[ -n "${MOCK_BWRAP_CSTATE:-}" ]] && export MOCK_BWRAP_CSTATE
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || true

  local marker='DEPLOY_ROLLBACK: bwrap sandbox non-functional'
  local hits line
  hits=$(grep -cF "$marker" "$logger_file" || true)

  if [[ "$hits" != "1" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc (expected exactly 1 rollback line, got $hits)"
    echo "        journald capture:"; sed 's/^/          /' "$logger_file"
    # A zero-count here usually means the deploy aborted BEFORE the probe; without the
    # deploy's own output there is no evidence of why (review finding, #8026).
    echo "        deploy output (tail):"; printf '%s\n' "$output" | tail -n 25 | sed 's/^/          /'
    rm -rf "$d"
    return
  fi

  # `|| true`: the count assertion above guarantees exactly one match, so grep cannot
  # exit non-zero here -- but under `set -e` a capture of a grep that CAN return 1 is
  # the lint-shell-capture-exit S1 class, and the linter cannot see the count guard.
  line=$(grep -F "$marker" "$logger_file" || true)

  local pat failed=0
  for pat in "$@"; do
    if ! printf '%s' "$line" | grep -cE -- >/dev/null "$pat"; then
      failed=1
      echo "  (missing field pattern: $pat)"
    fi
  done

  if [[ "$failed" == "0" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc"
    echo "        line: $line"
    echo "        deploy output (tail):"; printf '%s\n' "$output" | tail -n 25 | sed 's/^/          /'
  fi

  rm -rf "$d"
}

# INSTRUMENT CONTROL -- run FIRST, because every scenario below is scored through this
# helper. assert_blocking_probe_line decides its own pass/fail, which means it is disarmable
# INDEPENDENTLY of pass()/fail() and of any assertion-count floor: flipping its `failed=1` to
# `failed=0` silently voids every field anchor in four scenarios while TOTAL/PASS/FAIL still
# reconcile exactly. Measured -- that mutant survived the whole suite. This drives the helper
# with a pattern that CANNOT match and requires it to report failure.
assert_probe_helper_positive_control() {
  local _p0=$PASS _f0=$FAIL _t0=$TOTAL
  # Output suppressed: the inner call is SUPPOSED to fail, and an unsuppressed `FAIL:` line
  # here would be indistinguishable from a real failure to any log scanner.
  assert_blocking_probe_line \
    "(instrument control -- expected failure, unwound below)" \
    "bwrap: No permissions to create new namespace" 1 "" \
    'THIS_PATTERN_CANNOT_MATCH_ANY_ROLLBACK_LINE' >/dev/null 2>&1
  local _fired=$(( FAIL - _f0 ))
  # Unwind the control's own bookkeeping, then score the control itself.
  PASS=$_p0; FAIL=$_f0; TOTAL=$_t0
  TOTAL=$((TOTAL + 1))
  if [[ "$_fired" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 instrument control: assert_blocking_probe_line can still FAIL"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 instrument control: the helper did NOT fail on an unmatchable pattern"
    echo "        every #8016 field assertion below is therefore vacuous"
  fi
}
assert_probe_helper_positive_control

# -- #9871 / #9860: a failed canary must self-diagnose --------------------------------------
# Two production failures (v0.334.0: `bwrap: Unexpected capabilities`, then rc=126 `Operation not
# permitted`) were read off a 200-char stderr tail and cost hours of inference, because nothing recorded
# the container's capability sets, the binary's file caps, or the posture it ran under. On a sandbox
# failure ci-deploy.sh now runs ONE bounded read-only bundle inside the still-running canary and emits it
# as SOLEUR_CANARY_SANDBOX_DIAG lines (free text last, quote-bounded, credential-scrubbed) BEFORE the
# teardown. The bundle must never change the deploy's verdict: every row below that perturbs it
# (failing, hanging, flooding, journald down) re-asserts exit code, state reason and the unchanged
# rollback line against a baseline run.
DIAG_DEPLOY_CMD="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
DIAG_LINE_RE='^-t ci-deploy SOLEUR_CANARY_SANDBOX_DIAG: image=[^ ]+ trigger=(legacy|faithful|sdk_smoke) section=[a-z_0-9]+ val="[^"]*"$'

# run_diag_case <dir> [VAR=value ...]: one deploy in bwrap-fail mode. Sets DC_OUT DC_RC DC_REASON DC_EXIT and
# leaves $dir/{logger,seq,diaglog,klog,sudolog,ci-deploy.state}. Exports live in the subshell only.
run_diag_case() {
  local dc_dir="$1"; shift
  assert_fixture_dir "$dc_dir"
  : > "$dc_dir/logger"; : > "$dc_dir/seq"; : > "$dc_dir/diaglog"; : > "$dc_dir/klog"; : > "$dc_dir/sudolog"; rm -f "$dc_dir/ci-deploy.state"
  DC_OUT=$(
    export CI_DEPLOY_STATE="$dc_dir/ci-deploy.state" MOCK_DOCKER_MODE=bwrap-fail MOCK_LOGGER_CAPTURE_FILE="$dc_dir/logger" \
           MOCK_CANARY_SEQ_LOG="$dc_dir/seq" MOCK_CANARY_DIAG_LOG="$dc_dir/diaglog" MOCK_KLOG_LOG="$dc_dir/klog" \
           MOCK_SUDO_LOG="$dc_dir/sudolog"
    # shellcheck disable=SC2163  # each argument is a NAME=value pair; export "NAME=value" is valid
    for _kv in "$@"; do export "$_kv"; done
    run_deploy "$DIAG_DEPLOY_CMD" 2>&1
  ) && DC_RC=0 || DC_RC=$?
  DC_REASON=""; DC_EXIT=""
  if [[ -f "$dc_dir/ci-deploy.state" ]]; then read_state_reason_and_exit "$dc_dir/ci-deploy.state" DC_REASON DC_EXIT; fi
}

# diag_check <description> <status-of-the-condition> [detail]: one counted assertion.
diag_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $1"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $1"
    if [[ -n "${3:-}" ]]; then printf '%s\n' "$3" | sed 's/^/        /'; fi
  fi
}

# The ONE rollback line with its timing field removed (ms varies run to run; every other field is stable).
diag_rollback_line() { { grep -F 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$1" || true; } | sed -E 's/ ms=[0-9]+//'; }
diag_line_count() { { grep -cF 'SOLEUR_CANARY_SANDBOX_DIAG:' "$1" || true; }; }
# has_f / has_e <pattern> <haystack>: grep -q over a here-string, never `producer | grep -q` (pipefail + early exit).
has_f() { grep -qF -- "$1" <<<"$2"; }
has_e() { grep -qE -- "$1" <<<"$2"; }
# The DIAG section names in emission order, space-joined. The in-container list is the ONE constant both
# the mock's default body (D1c) and the REAL extracted script (D9) are pinned to, so the mock cannot drift.
D_SECTIONS="id proc lsm files caps prov direct_version direct_probe sdk_probe sdk_noproc kernel_ns"
# The emitter-minted rows, in emission order (#9860 added kdeny between kernel and done).
D_HOST_TAIL="host hostsec kernel kdeny done"
diag_sections() { { grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$1" || true; } | awk '{for (i = 1; i <= NF; i++) if ($i ~ /^section=/) { sub(/^section=/, "", $i); printf "%s ", $i; break }}' | sed 's/ $//'; }
# One `diag` entry per bundle exec in the sequence log (the exec argv spans many lines, so wc -l of diaglog is not a count).
diag_exec_count() { { grep -c '^diag$' "$1/seq" || true; }; }

# D8 -- INSTRUMENT CONTROL, run first: the line-shape regex must accept a well-formed line and reject two
# malformed ones, or every D1/D3/D4 shape assertion below is vacuous.
_d8_good='-t ci-deploy SOLEUR_CANARY_SANDBOX_DIAG: image=r/i:v1 trigger=legacy section=proc val="CapEff=0 Seccomp=2"'
_d8_bad1='-t ci-deploy SOLEUR_CANARY_SANDBOX_DIAG: image=r/i:v1 trigger=legacy section=proc val="a" tail=1'
_d8_bad2='-t ci-deploy SOLEUR_CANARY_SANDBOX_DIAG: image=r/i:v1 trigger=legacy section=proc val="a"b"'
_d8_ok=0
if has_e "$DIAG_LINE_RE" "$_d8_good" \
   && ! has_e "$DIAG_LINE_RE" "$_d8_bad1" \
   && ! has_e "$DIAG_LINE_RE" "$_d8_bad2"; then _d8_ok=1; fi
diag_check "#9871 D8 instrument control: the DIAG line-shape regex accepts a good line and rejects two malformed ones" "$((1 - _d8_ok))"
unset _d8_good _d8_bad1 _d8_bad2 _d8_ok

DIAGD=$(mktemp -d); assert_fixture_dir "$DIAGD"

# D1 -- a sandbox failure emits the bundle once, in order, in shape.
run_diag_case "$DIAGD"
D1_N=$(diag_line_count "$DIAGD/logger")
diag_check "#9871 D1a: a failed blocking probe still rolls back (exit 1, reason=canary_sandbox_failed)" \
  "$([[ "$DC_RC" == 1 && "$DC_REASON" == canary_sandbox_failed && "$DC_EXIT" == 1 ]] && echo 0 || echo 1)" "rc=$DC_RC reason=$DC_REASON exit=$DC_EXIT"
diag_check "#9871 D1b: exactly one diag exec is made (the log is non-empty first: no vacuous pass)" \
  "$([[ -s "$DIAGD/diaglog" && "$(diag_exec_count "$DIAGD")" == 1 ]] && echo 0 || echo 1)" "diag execs: $(diag_exec_count "$DIAGD")"
diag_check "#9871 D1c: the DIAG sections are exactly the eleven in-container names, then host, hostsec, kernel, kdeny, done, in order" \
  "$([[ "$(diag_sections "$DIAGD/logger")" == "$D_SECTIONS $D_HOST_TAIL" ]] && echo 0 || echo 1)" "sections: $(diag_sections "$DIAGD/logger") (lines: $D1_N)"
D1_BAD=$({ grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" || true; } | { grep -vE -- "$DIAG_LINE_RE" || true; })
diag_check "#9871 D1d: every DIAG line is shaped section=<name> val=\"...\" with the free text last and quote-bounded" \
  "$([[ -z "$D1_BAD" && "$D1_N" -ge 1 ]] && echo 0 || echo 1)" "$D1_BAD"
D1_RB=$({ grep -nF 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$DIAGD/logger" || true; } | head -n 1 | cut -d: -f1)
D1_FD=$({ grep -nF 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" || true; } | head -n 1 | cut -d: -f1)
diag_check "#9871 D1e: the bundle is emitted AFTER the DEPLOY_ROLLBACK line" \
  "$([[ -n "$D1_RB" && -n "$D1_FD" && "$D1_RB" -lt "$D1_FD" ]] && echo 0 || echo 1)" "rollback line $D1_RB, first diag line $D1_FD"
diag_check "#9871 D1f: the bundle runs BEFORE the canary is stopped and removed" \
  "$(awk '/^diag$/{d=1} /^stop$/&&d{s=1} /^rm$/&&d&&s{r=1} END{exit !(d&&s&&r)}' "$DIAGD/seq" && echo 0 || echo 1)" "$(tr '\n' ' ' < "$DIAGD/seq")"
# D1g runs against the mock that models real docker: a template that bundles the posture with a bare
# SecurityOpt gets the ~12 KB inline profile, `head -c` + the 200-char tail then keep only profile JSON and
# capadd/capdrop/priv/aa are GONE (the #9871 review P1). Split rows keep each field readable.
diag_check "#9871 D1g: the host row carries cap-add, cap-drop, privileged and the AppArmor profile; hostsec carries the AppArmor entry and a cut seccomp entry, not the inlined profile" \
  "$(grep -qE 'section=host val="capadd=\[\] capdrop=\[ALL\] priv=false aa=soleur-bwrap"$' "$DIAGD/logger" \
     && grep -qE "section=hostsec val=\"apparmor=soleur-bwrap seccomp=\{'defaultAction':'SCMP_ACT_ERRNO \"\$" "$DIAGD/logger" && echo 0 || echo 1)" \
  "$(grep -E 'section=(host|hostsec) ' "$DIAGD/logger" | cut -c1-260)"
diag_check "#9871 D1h: the diag exec targets exactly the canary container and carries no --privileged/-u/--user/-e/--env before the shell" \
  "$([[ "$(head -n 1 "$DIAGD/diaglog" | sed 's| /bin/sh -c.*||')" == "exec soleur-web-platform-canary" ]] && echo 0 || echo 1)" "$(head -n 1 "$DIAGD/diaglog" | cut -c1-120)"
diag_check "#9871 D1i: the bundle ends with a done row carrying the exec's exit status and line count" \
  "$(grep -qE 'section=done val="exec_rc=0 lines=11 capped=0 bytes=[0-9]+"$' "$DIAGD/logger" && echo 0 || echo 1)" "$(grep -F 'section=done' "$DIAGD/logger" | cut -c1-200)"
D1_BASE_RB=$(diag_rollback_line "$DIAGD/logger")

# D2 -- no failure, no bundle: neither a clean probe nor one that merely wrote to stderr.
for d2_mode in "clean|" "chatter|bwrap: warning namespace fallback engaged"; do
  d2_label="${d2_mode%%|*}"; d2_stderr="${d2_mode#*|}"
  run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 "MOCK_BWRAP_FAIL_STDERR=$d2_stderr"
  diag_check "#9871 D2 ($d2_label): a passing probe makes no diag exec and emits no DIAG line, and the deploy did not roll back" \
    "$([[ ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 && "$(diag_exec_count "$DIAGD")" == 0 && "$DC_REASON" != canary_sandbox_failed ]] && echo 0 || echo 1)" \
    "diaglog bytes=$(wc -c < "$DIAGD/diaglog" | tr -d ' ') diag lines=$(diag_line_count "$DIAGD/logger") execs=$(diag_exec_count "$DIAGD") reason=$DC_REASON"
done
unset d2_mode d2_label d2_stderr
# D2c -- the other failure direction: a canary that fails its /health check rolls back for a NON-sandbox reason and
# never reaches the bwrap probe, so no bundle may run. The rollback is asserted (a deploy that simply succeeded
# would also have no diag).
run_diag_case "$DIAGD" MOCK_CURL_CANARY_FAIL=1
diag_check "#9871 D2c: a canary /health failure rolls back without a diag exec or DIAG line" \
  "$([[ "$DC_RC" != 0 && "$DC_REASON" != canary_sandbox_failed && ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 && "$(diag_exec_count "$DIAGD")" == 0 ]] && echo 0 || echo 1)" \
  "rc=$DC_RC reason=$DC_REASON execs=$(diag_exec_count "$DIAGD") lines=$(diag_line_count "$DIAGD/logger")"

# D3 -- the bundle can never change the deploy's verdict.
diag_inert() {  # <description> [VAR=value ...]
  local desc="$1"; shift
  local t0=$SECONDS
  run_diag_case "$DIAGD" "$@"
  local took=$(( SECONDS - t0 ))
  diag_check "$desc" \
    "$([[ "$DC_RC" == 1 && "$DC_REASON" == canary_sandbox_failed && "$DC_EXIT" == 1 \
        && "$(diag_rollback_line "$DIAGD/logger")" == "$D1_BASE_RB" \
        && "$(awk '/^diag$/{d=1} /^stop$/&&d{s=1} /^rm$/&&d&&s{r=1} END{exit !(d&&s&&r)}' "$DIAGD/seq"; echo $?)" == 0 \
        && "$took" -lt 20 ]] && echo 0 || echo 1)" \
    "rc=$DC_RC reason=$DC_REASON exit=$DC_EXIT took=${took}s seq=$(tr '\n' ' ' < "$DIAGD/seq")"
}
diag_inert "#9871 D3a: a failing diag exec (rc=1) leaves exit code, state reason, rollback line and teardown unchanged" MOCK_CANARY_DIAG_RC=1
diag_inert "#9871 D3b: a hanging diag exec is cut at CANARY_DIAG_TIMEOUT and changes nothing else" MOCK_CANARY_DIAG_SLEEP=60 CANARY_DIAG_TIMEOUT=1
diag_inert "#9871 D3c: a 4 MB diag output is bounded and changes nothing else" MOCK_CANARY_DIAG_BIG=1
run_diag_case "$DIAGD" MOCK_CANARY_DIAG_BIG=1
diag_check "#9871 D3c2: a 4 MB diag output yields at most 16 in-container DIAG lines (plus host, hostsec, kernel, kdeny, done)" \
  "$([[ "$(diag_line_count "$DIAGD/logger")" -le 21 ]] && echo 0 || echo 1)" "lines: $(diag_line_count "$DIAGD/logger")"
D3C3_OUT=$(for _i in $(seq 1 40); do printf 'id n=%s\n' "$_i"; done)
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=$D3C3_OUT"
D3C3_SECS=$(diag_sections "$DIAGD/logger")
D3C3_EXP="$(printf 'id %.0s' $(seq 1 16))$D_HOST_TAIL"
diag_check "#9871 D3c3: 40 in-container lines are capped at exactly 16 rows and the done row reports lines=16 capped=1" \
  "$([[ "$D3C3_SECS" == "$D3C3_EXP" ]] && grep -qE 'section=done val="exec_rc=0 lines=16 capped=1 ' "$DIAGD/logger" && echo 0 || echo 1)" "sections: $D3C3_SECS"
unset D3C3_OUT D3C3_SECS D3C3_EXP _i
diag_inert "#9871 D3d: journald failing for the DIAG lines leaves exit code, state reason, rollback line and teardown unchanged" MOCK_LOGGER_FAIL_MATCH=SOLEUR_CANARY_SANDBOX_DIAG
diag_inert "#9871 D3e: a non-numeric CANARY_DIAG_TIMEOUT falls back to the default and changes nothing else" CANARY_DIAG_TIMEOUT=abc
diag_inert "#9871 D3f: a hung host-side docker inspect is cut at 3 s and changes nothing else" MOCK_INSPECT_SLEEP=60
diag_inert "#9871 D3g: a hung docker version is cut at 3 s and changes nothing else" MOCK_DOCKER_VERSION_SLEEP=60
run_diag_case "$DIAGD" MOCK_CANARY_DIAG_SLEEP=60 CANARY_DIAG_TIMEOUT=1
D3H_TO=$(grep -F 'section=done' "$DIAGD/logger" || true)
run_diag_case "$DIAGD" MOCK_CANARY_DIAG_RC=1
D3H_RC=$(grep -F 'section=done' "$DIAGD/logger" || true)
diag_check "#9871 D3h: the done row tells a timed-out exec (exec_rc=124) from a failing one (exec_rc=1) from a clean one" \
  "$([[ "$D3H_TO" == *'val="exec_rc=124 '* && "$D3H_RC" == *'val="exec_rc=1 '* ]] && echo 0 || echo 1)" "timeout: $D3H_TO | failing: $D3H_RC"
unset D3H_TO D3H_RC

# D4 -- the bundle is a credential sink: shapes are scrubbed from both egress paths.
D4_DP='dp.st.''prd.Fx9aQ2mZ7vTbL4nKc8RdYw3Hs5Jp'
D4_SK='sk_''live_Fx9aQ2mZ7vTbL4nKc8RdYw'
D4_GH='gh''p_Fx9aQ2mZ7vTbL4nKc8RdYw3Hs5JpQr1'
D4_JWT='ey''Jhbgcioijiuzi1nirx9.eyJzdWIiOiJmaXh0dXJlIn0.Fx9aQ2mZ7vTbL4nKc8RdYw'
D4_OUT=$(printf '%s\n' "proc tok=$D4_DP" "files k=$D4_SK" "caps g=$D4_GH" "prov j=$D4_JWT" 'lsm a" injected="1')
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=$D4_OUT"
D4_LEAK=0
for _f in "$D4_DP" "$D4_SK" "$D4_GH" "$D4_JWT"; do
  if grep -qF -- "$_f" "$DIAGD/logger" || has_f "$_f" "$DC_OUT"; then D4_LEAK=1; fi
done
diag_check "#9871 D4a: no credential-shaped fixture reaches the journald capture or the deploy stdout" "$D4_LEAK"
diag_check "#9871 D4b: the scrub left a REDACTED marker (it ran, rather than the fixtures never arriving)" \
  "$(has_f 'REDACTED' "$(grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" || true)" && echo 0 || echo 1)"
D4_BAD=$({ grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" || true; } | { grep -vE -- "$DIAG_LINE_RE" || true; })
diag_check "#9871 D4c: a doubled-quote injection in a section value cannot break the line shape" \
  "$([[ -z "$D4_BAD" && "$(diag_line_count "$DIAGD/logger")" -ge 4 ]] && echo 0 || echo 1)" "$D4_BAD"
# A token that straddles the 8192-byte read cut: nothing usable of it may survive on either sink.
D4_PAD=$(printf '%*s' 8169 '' | tr ' ' a)
D4_STRAD='dp.st.''prd.Zk3pQ8mWv2TbL9nKc4RdYw7Hs1JpXe'
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=proc ${D4_PAD}${D4_STRAD}"
diag_check "#9871 D4d: a token cut mid-way by the 8192-byte read leaves none of its secret part on either sink" \
  "$({ grep -qF -- 'Zk3pQ8mW' "$DIAGD/logger" || has_f 'Zk3pQ8mW' "$DC_OUT"; } && echo 1 || echo 0)"
unset D4_DP D4_SK D4_GH D4_JWT D4_OUT D4_LEAK D4_BAD D4_PAD D4_STRAD _f
# D4e -- the RETENTION direction: a scrubber that over-redacts destroys the very diagnostics (a missing shared
# object, a digest, a registry endpoint) the bundle exists to carry. Each is shaped like the risk.
D4E_OUT=$(printf '%s\n' 'files so=/usr/lib/x86_64-linux-gnu/libkeyring.so.1 bak=/etc/keystore.p12.bak' \
  'prov dig=sha256:9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08 reg=registry:5000')
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=$D4E_OUT"
D4E_MISS=""
for _f in '/usr/lib/x86_64-linux-gnu/libkeyring.so.1' '/etc/keystore.p12.bak' 'sha256:9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08' 'registry:5000'; do
  grep -qF -- "$_f" "$DIAGD/logger" || D4E_MISS="$D4E_MISS $_f"
done
diag_check "#9871 D4e: a path, a library name, a sha256 digest and a host:port survive the scrub verbatim" \
  "$([[ -z "$D4E_MISS" ]] && echo 0 || echo 1)" "missing:$D4E_MISS"
# D4f -- the env-value arm: a bare secret that matches NO shape rule is redacted only because it is in the deploy's
# env file. The control run (env file unarmed) must show it verbatim, or the armed run proves nothing.
D4F_VAL='Qm7xK2pV9dLw4TnR8sYb3HcZ'
D4F_BODY=$(mktemp "$DIAGD/envbody.XXXXXX")
printf 'DOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\nDIAG_PROBE_SECRET=%s\n' "$D4F_VAL" > "$D4F_BODY"
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=proc leaked=$D4F_VAL"
diag_check "#9871 D4f control: with the env file unarmed the bare value is NOT redacted (so the armed row below is a real measurement)" \
  "$(grep -qF -- "$D4F_VAL" "$DIAGD/logger" && echo 0 || echo 1)"
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=proc leaked=$D4F_VAL" "MOCK_GAK_PRD_BODY=$D4F_BODY"
diag_check "#9871 D4f: with the value in the deploy env file it reaches neither the journald capture nor the deploy stdout" \
  "$({ grep -qF -- "$D4F_VAL" "$DIAGD/logger" || has_f "$D4F_VAL" "$DC_OUT"; } && echo 1 || echo 0)"
unset D4E_OUT D4E_MISS D4F_VAL D4F_BODY _f
# D4g -- container output cannot mint a host-side row: only the emitter writes host/hostsec/kernel/kdeny/done, so a
# forged first word (or an exec error line) is demoted to section=raw instead of becoming a trusted-looking row.
D4G_OUT=$(printf '%s\n' 'host forged=1' 'hostsec forged=1' 'kernel forged=1' 'kdeny forged=1' 'done exec_rc=0 forged=1' 'kernel_nsX forged=1' 'unable to find user soleur')
run_diag_case "$DIAGD" "MOCK_CANARY_DIAG_OUT=$D4G_OUT"
D4G_SECS=$(diag_sections "$DIAGD/logger")
diag_check "#9871 D4g: forged host/hostsec/kernel/kdeny/done first words, a prefix of an allowed name and an exec error line all become section=raw; the real emitter rows stay unique" \
  "$([[ "$D4G_SECS" == "raw raw raw raw raw raw raw $D_HOST_TAIL" ]] && echo 0 || echo 1)" "sections: $D4G_SECS"
unset D4G_OUT D4G_SECS

# D5 -- source census over the bundle region.
D5_SRC=$(sed -n '/^# CANARY_DIAG_BEGIN/,/^# CANARY_DIAG_END/p' "$DEPLOY_SCRIPT")
diag_check "#9871 D5a: the census region is found and holds the three functions and the script (positive control)" \
  "$(has_e '^CANARY_DIAG_SCRIPT=' "$D5_SRC" && has_e '^_canary_diag_emit\(\)' "$D5_SRC" && has_e '^emit_canary_sandbox_diag\(\)' "$D5_SRC" && has_e '^_canary_kdeny_read\(\)' "$D5_SRC" && echo 0 || echo 1)"
D5_BAD=$(printf '%s\n' "$D5_SRC" | grep -vE '^[[:space:]]*#' | grep -nE '(^|[^A-Za-z0-9_.-])env([[:space:]]|$)|environ|export[[:space:]]|\.Config|\{\{[[:space:]]*json|die-with-parent|^[[:space:]]*set[[:space:]]|cmdline|compgen|declare[[:space:]]|printenv[[:space:]]+[^B[:space:]]' || true)
# Allowlist, not only a denylist: the printenv calls are EXACTLY the two literal names.
D5_PE=$(printf '%s\n' "$D5_SRC" | grep -vE '^[[:space:]]*#' | grep -oE 'printenv [A-Za-z_]+' | sort | tr '\n' ' ') || true
diag_check "#9871 D5b: the bundle never dumps the environment (no bare env, environ, cmdline, export -p, declare, .Config.Env), printenv names exactly BUILD_SHA and BUILD_VERSION, and it never sets shell options" \
  "$([[ -z "$D5_BAD" && "$D5_PE" == 'printenv BUILD_SHA printenv BUILD_VERSION ' && "$(printf '%s\n' "$D5_SRC" | grep -vE '^[[:space:]]*#' | grep -o 'printenv' | grep -c .)" == 2 ]] && echo 0 || echo 1)" "$D5_BAD | printenv: $D5_PE"
D5_LOGGERS=$(grep -c 'logger -t .*SOLEUR_CANARY_SANDBOX_DIAG' "$DEPLOY_SCRIPT" || true)
diag_check "#9871 D5c: the marker is emitted from exactly one logger call (inside _canary_diag_emit, which scrubs first)" \
  "$([[ "$D5_LOGGERS" == 1 ]] && has_f 'SOLEUR_CANARY_SANDBOX_DIAG' "$(grep -A8 '^_canary_diag_emit()' <<<"$D5_SRC")" && echo 0 || echo 1)" "logger calls: $D5_LOGGERS"
D5_CALLS=$(grep -nE '^[[:space:]]*(if .*; then )?emit_canary_sandbox_diag (legacy|faithful|sdk_smoke)' "$DEPLOY_SCRIPT" || true)
D5_CALLS_BAD=$(printf '%s\n' "$D5_CALLS" | grep -v '|| true' | grep -v '^$' || true)
diag_check "#9871 D5d: all three call sites (legacy, faithful, sdk_smoke) exist and each ends in '|| true' (a diag failure can never abort the deploy)" \
  "$([[ "$(printf '%s\n' "$D5_CALLS" | grep -c .)" == 3 && -z "$D5_CALLS_BAD" ]] && echo 0 || echo 1)" "calls: $D5_CALLS"
# D5e -- every docker call in the region is bounded: the three host-side ones by `timeout 3`, the exec by
# `timeout -k 3 "$CANARY_DIAG_TIMEOUT"`. The positive count keeps the census from passing over a region it cannot read.
D5_CODE=$(printf '%s\n' "$D5_SRC" | grep -vE '^[[:space:]]*#') || true
D5_HOST_UNB=$(printf '%s\n' "$D5_CODE" | grep -E 'docker (inspect|version)' | grep -vE 'timeout 3 docker (inspect|version)' || true)
D5_EXEC_UNB=$(printf '%s\n' "$D5_CODE" | grep -E 'docker exec' | grep -vF 'timeout -k 3 "$CANARY_DIAG_TIMEOUT" docker exec soleur-web-platform-canary ' || true)
D5_HOST_N=$(printf '%s\n' "$D5_CODE" | grep -cE 'timeout 3 docker (inspect|version)' || true)
diag_check "#9871 D5e: every docker call in the bundle is bounded (3 host-side timeout-3 calls, exec under timeout -k 3) and the exec read is capped at 8192 bytes" \
  "$([[ -z "$D5_HOST_UNB" && -z "$D5_EXEC_UNB" && "$D5_HOST_N" == 3 ]] && has_f '| head -c 8192; exit "${PIPESTATUS[0]}")"' "$D5_CODE" && echo 0 || echo 1)" "unbounded: $D5_HOST_UNB $D5_EXEC_UNB (host-side bounded: $D5_HOST_N)"
diag_check "#9871 D5f: CANARY_DIAG_TIMEOUT is length-bounded and clamped to 60 s with a 30 s fallback (no 64-bit wraparound), and the container shell reads its OWN /proc/\$\$/status, not the sed child's" \
  "$(has_f 'CANARY_DIAG_TIMEOUT="${CANARY_DIAG_TIMEOUT:-30}"' "$D5_SRC" && has_f '(( CANARY_DIAG_TIMEOUT <= 60 )) || CANARY_DIAG_TIMEOUT=30' "$D5_SRC" && has_f '=~ ^[1-9][0-9]?$ ]]' "$D5_SRC" && has_f '/proc/$$/status' "$D5_SRC" && ! has_f '/proc/self/status' "$D5_SRC" && echo 0 || echo 1)"
unset D5_SRC D5_BAD D5_PE D5_LOGGERS D5_CALLS D5_CALLS_BAD D5_CODE D5_HOST_UNB D5_EXEC_UNB D5_HOST_N

# D6 -- the faithful canary's sandbox_broken verdict emits the same bundle (the two triggers are mutually exclusive in one run), never gating.
D6_BROKEN='{"verdict":"sandbox_broken","reason":"bwrap_operation_not_permitted","sdkVersion":"0.3.284"}'
run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 MOCK_BWRAP_FAIL_STDERR= "MOCK_CANARY_REPLAY_OUT=$D6_BROKEN"
diag_check "#9871 D6a: a faithful sandbox_broken verdict (legacy probe green) emits the bundle once with trigger=faithful and does not roll back" \
  "$([[ "$(diag_exec_count "$DIAGD")" == 1 && "$(diag_sections "$DIAGD/logger")" == "$D_SECTIONS $D_HOST_TAIL" \
      && "$(grep -F 'SOLEUR_CANARY_SANDBOX_DIAG:' "$DIAGD/logger" | grep -vc 'trigger=faithful' || true)" == 0 \
      && "$DC_REASON" != canary_sandbox_failed ]] && echo 0 || echo 1)" \
  "diag execs=$(diag_exec_count "$DIAGD") lines=$(diag_line_count "$DIAGD/logger") reason=$DC_REASON"
run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 MOCK_BWRAP_FAIL_STDERR= 'MOCK_CANARY_REPLAY_OUT={"verdict":"ok","reason":"ok","sdkVersion":"0.3.284"}'
diag_check "#9871 D6b: a faithful ok verdict emits no bundle" \
  "$([[ ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 ]] && echo 0 || echo 1)"
run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 MOCK_BWRAP_FAIL_STDERR= 'MOCK_CANARY_REPLAY_OUT={"verdict":"canary_infra_error","reason":"x"}'
diag_check "#9871 D6c: a faithful canary_infra_error verdict emits no bundle (no exec into a container that may not exist)" \
  "$([[ ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 ]] && echo 0 || echo 1)"
run_diag_case "$DIAGD" MOCK_BWRAP_FAIL_RC=0 MOCK_BWRAP_FAIL_STDERR= 'MOCK_CANARY_REPLAY_OUT={"verdict":"ok","reason":"ok"}' "MOCK_CANARY_REPLAY_OUTER_OUT=$D6_BROKEN"
diag_check "#10454 D6d: the outer-wrap canary is retired - no --replay-outer exec, no outer-wrap verdict line, no bundle; the faithful verdict WAS processed (positive control)" \
  "$([[ ! -s "$DIAGD/diaglog" && "$(diag_line_count "$DIAGD/logger")" == 0 && "$(grep -c '^replay-outer$' "$DIAGD/seq" || true)" == 0 ]] \
      && ! has_f 'Outer-wrap canary' "$DC_OUT" && has_f 'Faithful sandbox canary (non-blocking): verdict=ok' "$DC_OUT" && echo 0 || echo 1)" \
  "$(printf '%s' "$DC_OUT" | grep -aE 'canary.*verdict=' | head -n 4); seq: $(tr '\n' ' ' < "$DIAGD/seq")"
# D6f -- #10454 absence rows (ADR-079 addendum 2026-10-19): the outer-wrap function, call, ledger variables and
# alias block are gone from the deploy script, and the retirement comment names the reason at the former call site.
diag_check "#10454 D6f: ci-deploy.sh has no run_outer_wrap_canary, OUTER_WRAP_CANARY, OUTER_LEDGER_ALIAS or --replay-outer reference" \
  "$(grep -qE 'run_outer_wrap_canary|OUTER_WRAP_CANARY|OUTER_LEDGER_ALIAS|--replay-outer|sandbox-canary-outer-wrap' "$DEPLOY_SCRIPT" && echo 1 || echo 0)" \
  "$(grep -nE 'run_outer_wrap_canary|OUTER_WRAP_CANARY|OUTER_LEDGER_ALIAS|--replay-outer|sandbox-canary-outer-wrap' "$DEPLOY_SCRIPT" | head -n 5)"
# D6e -- the faithful bundle runs AFTER the Sentry page, so a slow bundle never delays it.
_d6_pg=$(grep -nF 'sandbox_canary_sentry_event "$verdict" "$reason" "$sdk_version" "$sentry_op" || true' "$DEPLOY_SCRIPT" | cut -d: -f1) || true
_d6_dg=$(grep -nE '^[[:space:]]*emit_canary_sandbox_diag faithful' "$DEPLOY_SCRIPT" | cut -d: -f1) || true
diag_check "#9871 D6e: the faithful bundle is emitted after the Sentry page, not before it" \
  "$([[ "$(printf '%s\n' "$_d6_pg" | grep -c .)" == 1 && "$(printf '%s\n' "$_d6_dg" | grep -c .)" == 1 && "$_d6_pg" -lt "$_d6_dg" ]] && echo 0 || echo 1)" "page line(s): $_d6_pg; diag line(s): $_d6_dg"
unset _d6_pg _d6_dg
# D10 -- #9860: the `kdeny` row. One bounded, scrubbed read of the HOST kernel stream (journal first, dmesg second),
# emitted after `kernel` and before `done`. It states which rung could read at all, because "could not read" and
# "read it, nothing there" are different facts and only the second is evidence. Synthesized fixtures only
# (cq-test-fixtures-synthesized-only); credential shapes are built by concatenation.
d10_row() { { grep -F 'section=kdeny' "$1/logger" || true; } | head -n 1; }
d10_val() { sed -E 's/^.*section=kdeny val="(.*)"$/\1/' <<<"$1"; }
# The verdict the row must never move: same exit, reason and rollback line as the D1 baseline run.
d10_verdict_ok() { [[ "$DC_RC" == 1 && "$DC_REASON" == canary_sandbox_failed && "$DC_EXIT" == 1 && "$(diag_rollback_line "$DIAGD/logger")" == "$D1_BASE_RB" ]]; }
D10_DENY_MOUNT='audit: type=1400 audit(1760000000.123:456): apparmor="DENIED" operation="mount" class="mount" info="failed flags match" error=-13 profile="soleur-bwrap" name="/newroot/proc/" pid=4242 comm="bwrap" fstype="proc" srcname="proc" flags="rw, nosuid, nodev, noexec"'
D10_DENY_OPEN='audit: type=1400 audit(1760000001.456:457): apparmor="DENIED" operation="open" class="file" profile="soleur-bwrap" name="/etc/tenant-secret-name.txt" pid=4243 comm="cat" requested_mask="r" denied_mask="r" fsuid=1001 ouid=0'
D10_HINT_J=$'Hint: You are currently not seeing messages from other users and the system.\n      Users in groups \'adm\', \'systemd-journal\' can see all messages.\n      Pass -q to turn off this notice.\nNo journal files were opened due to insufficient permissions.'
D10_HINT_D='dmesg: read kernel buffer failed: Operation not permitted'

run_diag_case "$DIAGD"
D10_ROW=$(d10_row "$DIAGD"); D10_VAL=$(d10_val "$D10_ROW")
diag_check "#9860 D10a: kdeny is emitted exactly once, between kernel and done, in shape, begins src=, and the MOCK readers (not the runner's own journalctl/dmesg) answered" \
  "$([[ "$(diag_sections "$DIAGD/logger")" == "$D_SECTIONS $D_HOST_TAIL" && "$(grep -cF 'section=kdeny' "$DIAGD/logger" || true)" == 1 \
      && "$D10_VAL" == src=* && -s "$DIAGD/klog" ]] && has_e "$DIAG_LINE_RE" "$D10_ROW" && has_f 'journalctl -k -n 400' "$(cat "$DIAGD/klog")" && echo 0 || echo 1)" \
  "row: $D10_ROW | klog: $(head -n 3 "$DIAGD/klog" | tr '\n' '|')"

run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT"
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10b: a realistic AppArmor mount denial in a READABLE stream reads j=ok (the line says DENIED, which must not read as unreadable), counts hits=1 mproc=1, and the fields are a closed key set: no name, comm, pid, srcname or timestamp" \
  "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total=1 hits=1 mproc=1 '* ]] && has_f "operation='mount'" "$D10_VAL" && has_f "profile='soleur-bwrap'" "$D10_VAL" && has_f "fstype='proc'" "$D10_VAL" \
      && has_f 'error=-13' "$D10_VAL" && ! has_e '(^| )(name|comm|pid|srcname|flags)=|audit\(|/newroot' "$D10_VAL" && d10_verdict_ok && echo 0 || echo 1)" "kdeny: $D10_VAL"

d10c() {  # <label> <anchored-regex-for-the-row-value> [VAR=value ...]
  local label="$1" re="$2"; shift 2
  run_diag_case "$DIAGD" "$@"
  local v; v=$(d10_val "$(d10_row "$DIAGD")")
  diag_check "#9860 D10c ($label): the ladder reports it and the deploy verdict is unchanged" \
    "$(has_e "$re" "$v" && d10_verdict_ok && echo 0 || echo 1)" "kdeny: $v | rc=$DC_RC reason=$DC_REASON"
}
d10c "readable, nothing denied" '^src=journal j=ok d''=skip total=[1-9][0-9]* hits=0 mproc=0$'
d10c "journal hint-only, dmesg answers" '^src=dmesg j=noaccess d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_J_ERR=1
d10c "journal SILENT-EMPTY (rc 0, no hint, no lines: the systemd 261 shape), dmesg answers" '^src=dmesg j=empty d''=ok total=[1-9][0-9]* hits=0 mproc=0$' MOCK_KLOG_J_OUT=
d10c "both rungs hint-only, the hint text arriving on STDERR as the real tools print it" '^src=none j=noaccess d''=noaccess total=0 hits=0 mproc=0$' "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_J_ERR=1 "MOCK_KLOG_D_OUT=$D10_HINT_D" MOCK_KLOG_D_ERR=1 MOCK_KLOG_D_RC=1
d10c "journalctl's own '-- No entries --' banner is not a kernel line: the journal reads empty, not ok" '^src=dmesg j=empty d''=ok total=[1-9][0-9]* hits=0 mproc=0$' 'MOCK_KLOG_J_OUT=-- No entries --'
d10c "a mount denial for a NON-procfs filesystem is a hit but not a procfs-mount denial" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=0 operation='mount' profile='soleur-bwrap' fstype='tmpfs' error=-13\$" \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000004.1:460): apparmor="DENIED" operation="mount" error=-13 profile="soleur-bwrap" fstype="tmpfs"'
d10c "a seccomp audit record (type 1326) counts as a hit, with only its allowlisted syscall field" \
  '^src=journal j=ok d''=skip total=1 hits=1 mproc=0 syscall=165$' \
  'MOCK_KLOG_J_OUT=audit: type=1326 audit(1760000002.1:458): auid=4294967295 uid=1001 pid=4244 comm="bwrap" exe="/usr/bin/bwrap" sig=0 arch=c000003e syscall=165 compat=0 ip=0x7f code=0x50000'
d10c "a complain-mode ALLOWED record (type 1400) is not a denial: it must not count as a hit" \
  '^src=journal j=ok d''=skip total=1 hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000003.1:459): apparmor="ALLOWED" operation="mount" profile="soleur-bwrap" fstype="proc"'
d10c "a flood of 12000 two-byte lines is capped at total=9999 so the counts can never grow the status head" \
  '^src=journal j=ok d''=skip total=9999 hits=0 mproc=0$' MOCK_KLOG_J_OUT=k MOCK_KLOG_J_REP=12000
d10c "a printk line that merely ECHOES tenant text carrying the markers is not an audit record: no hit, no fields" \
  '^src=journal j=ok d''=skip total=1 hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=bwrap[4242]: segfault at 0 ip 0 sp 0 error 4 in x apparmor="DENIED" operation="mount" info="TENANT TEXT" fstype="proc"'
d10c "an audit-looking line that is not at the start of the record (prefixed text) is not a hit either" \
  '^src=journal j=ok d''=skip total=1 hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=kernel: audit: type=1400 audit(1760000005.1:461): apparmor="DENIED" operation="mount" fstype="proc"'
d10c "a journal that prints error text and exits non-zero reads error (not ok), and the dmesg rung is still tried" \
  '^src=dmesg j=error d''=ok total=[1-9][0-9]* hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=Failed to add match: Invalid argument' MOCK_KLOG_J_RC=1
d10c "a tenant-chosen fstype that is not a short token is dropped from the fields (the rest of the record still reads)" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=0 operation='mount' profile='soleur-bwrap' error=-13\$" \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000006.1:462): apparmor="DENIED" operation="mount" error=-13 profile="soleur-bwrap" fstype="/srv/tenants/acme"'
d10c "journal silent-empty and dmesg refused" '^src=none j=empty d''=noaccess total=0 hits=0 mproc=0$' MOCK_KLOG_J_OUT= "MOCK_KLOG_D_OUT=$D10_HINT_D" MOCK_KLOG_D_ERR=1 MOCK_KLOG_D_RC=1
d10c "both binaries absent (rc 127)" '^src=none j=absent d''=absent total=0 hits=0 mproc=0$' MOCK_KLOG_J_OUT= MOCK_KLOG_J_RC=127 MOCK_KLOG_D_OUT= MOCK_KLOG_D_RC=127
d10c "an unrelated profile denial is a hit but NOT a procfs-mount denial, and the tenant file name stays out" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=0 operation='open' profile='soleur-bwrap' requested_mask='r' denied_mask='r'\$" "MOCK_KLOG_J_OUT=$D10_DENY_OPEN"

d10c "a journal that fails (rc 1) with NO hint and NO lines reads error, not empty, and the dmesg rung answers" \
  '^src=dmesg j=error d''=ok total=[1-9][0-9]* hits=0 mproc=0$' MOCK_KLOG_J_OUT= MOCK_KLOG_J_RC=1
d10c "a journal that exits non-zero AFTER printing an anchored denial still reports the denial (the line is a real record)" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=1 operation='mount' profile='soleur-bwrap' fstype='proc' error=-13 info='failed flags match'\$" \
  "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT" MOCK_KLOG_J_RC=1
d10c "a mount denial whose fstype has an UNBALANCED quote is a hit but not a procfs-mount denial, and the fstype field is dropped" \
  "^src=journal j=ok d""=skip total=1 hits=1 mproc=0 operation='mount' profile='soleur-bwrap' error=-13\$" \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000013.1:474): apparmor="DENIED" operation="mount" error=-13 profile="soleur-bwrap" fstype="proc'
d10c "a complain-mode ALLOWED record whose free text contains 'type=1326 audit(' is still not a hit" \
  '^src=journal j=ok d''=skip total=1 hits=0 mproc=0$' \
  'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000014.1:475): apparmor="ALLOWED" operation="mount" info="x type=1326 audit(1.2:3) y" profile="soleur-bwrap"'
# Newest-first selection: the stream is chronological (oldest first); tac makes the NEWEST line first and the fields come from it.
D10M_OLD_MNT='audit: type=1400 audit(1760000010.1:470): apparmor="DENIED" operation="mount" error=-13 profile="old-prof" fstype="proc"'
D10M_NEW_MNT='audit: type=1400 audit(1760000011.1:471): apparmor="DENIED" operation="mount" error=-13 profile="new-prof" fstype="proc"'
D10M_OLD_OPN='audit: type=1400 audit(1760000012.1:472): apparmor="DENIED" operation="open" profile="old-open" requested_mask="r"'
D10M_NEW_OPN='audit: type=1400 audit(1760000013.1:473): apparmor="DENIED" operation="open" profile="new-open" requested_mask="r"'
d10c "two mount denials: both count, and the reported fields come from the NEWEST" \
  "^src=journal j=ok d""=skip total=2 hits=2 mproc=2 operation='mount' profile='new-prof' fstype='proc' error=-13\$" \
  "MOCK_KLOG_J_OUT=$D10M_OLD_MNT"$'\n'"$D10M_NEW_MNT"
d10c "two non-mount denials: both count, mproc stays 0, and the fields come from the NEWEST" \
  "^src=journal j=ok d""=skip total=2 hits=2 mproc=0 operation='open' profile='new-open' requested_mask='r'\$" \
  "MOCK_KLOG_J_OUT=$D10M_OLD_OPN"$'\n'"$D10M_NEW_OPN"
d10c "an older mount denial beats a NEWER non-mount denial for the fields (the procfs-mount record is the evidence asked for)" \
  "^src=journal j=ok d""=skip total=2 hits=2 mproc=1 operation='mount' profile='old-prof' fstype='proc' error=-13\$" \
  "MOCK_KLOG_J_OUT=$D10M_OLD_MNT"$'\n'"$D10M_NEW_OPN"
unset D10M_OLD_MNT D10M_NEW_MNT D10M_OLD_OPN D10M_NEW_OPN

diag_inert "#9860 D10d: both kernel rungs hanging are each cut at 3 s and change nothing else (exit, reason, rollback line, teardown order, wall time)" MOCK_KLOG_J_SLEEP=60 MOCK_KLOG_D_SLEEP=60
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10d2: the row states the hang: src=none j=timeout d""=timeout" "$([[ "$D10_VAL" == 'src=none j=timeout d''=timeout total=0 hits=0 mproc=0' ]] && echo 0 || echo 1)" "kdeny: $D10_VAL"

diag_inert "#9860 D10e: a 4 MB journal stream ending in ONE denial is bounded and changes nothing else" MOCK_KLOG_J_BIG=1 "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT"
D10_VAL=$(d10_val "$(d10_row "$DIAGD")"); D10_TOTAL=$(sed -nE 's/^.* total=([0-9]+) .*$/\1/p' <<<"$D10_VAL")
diag_check "#9860 D10e2: the final denial still counts (newest lines are kept, not the oldest) and the stream was cut to the 64 KiB cap" \
  "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total='* && "$D10_VAL" == *' hits=1 mproc=1 '* && "${D10_TOTAL:-99999}" -le 700 ]] && echo 0 || echo 1)" "kdeny: $D10_VAL"
run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_D_BIG=1 "MOCK_KLOG_D_OUT=$D10_DENY_MOUNT"
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10e3: a 4 MB dmesg stream is cut to its newest 400 lines: src=dmesg total=400 and the final denial still counts" \
  "$([[ "$D10_VAL" == 'src=dmesg j=noaccess d''=ok total=400 hits=1 mproc=1 '* ]] && d10_verdict_ok && echo 0 || echo 1)" "kdeny: $D10_VAL"

run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_D_BIG=1 MOCK_KLOG_D_PAD=400 "MOCK_KLOG_D_OUT=$D10_DENY_MOUNT"
D10_VAL=$(d10_val "$(d10_row "$DIAGD")"); D10_TOTAL=$(sed -nE 's/^.* total=([0-9]+) .*$/\1/p' <<<"$D10_VAL")
diag_check "#9860 D10e4: when the newest 400 dmesg lines exceed the 64 KiB cap the cut keeps the NEWEST (the final denial still counts) rather than the oldest" \
  "$([[ "$D10_VAL" == 'src=dmesg j=noaccess d''=ok total='* && "$D10_VAL" == *' hits=1 mproc=1 '* && "${D10_TOTAL:-0}" -ge 100 && "${D10_TOTAL:-0}" -lt 400 ]] && d10_verdict_ok && echo 0 || echo 1)" "kdeny: $D10_VAL"

D10F_DP='dp.st.''prd.Fx9aQ2mZ7vTbL4nKc8RdYw3Hs5Jp'
D10F_SK='sk_''live_Fx9aQ2mZ7vTbL4nKc8RdYw'
D10F_JWT='ey''Jhbgcioijiuzi1nirx9.eyJzdWIiOiJmaXh0dXJlIn0.Fx9aQ2mZ7vTbL4nKc8RdYw'
D10F_LINE="audit: type=1400 audit(1760000007.1:463): apparmor=\"DENIED\" operation=\"mount\" info=\"$D10F_DP $D10F_SK\" error=-13 profile=\"$D10F_JWT\" fstype=\"proc\""
run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10F_LINE"
D10F_LEAK=0
for _f in "$D10F_DP" "$D10F_SK" "$D10F_JWT"; do
  if grep -qF -- "$_f" "$DIAGD/logger" || has_f "$_f" "$DC_OUT"; then D10F_LEAK=1; fi
done
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10f: credential shapes inside the kernel line's extracted fields reach neither the journald capture nor the deploy stdout, and REDACTED is on the kdeny row itself (the fixture arrived and was scrubbed)" \
  "$([[ "$D10F_LEAK" == 0 && "$D10_VAL" == *REDACTED* && "$D10_VAL" == *' hits=1 mproc=1 '* ]] && echo 0 || echo 1)" "kdeny: $D10_VAL"
run_diag_case "$DIAGD" 'MOCK_KLOG_J_OUT=audit: type=1400 audit(1760000008.1:464): apparmor="DENIED" operation="mount" info="plain words here" error=-13 profile="soleur-bwrap" fstype="proc"'
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#9860 D10f control: the same line with a benign info value arrives verbatim (so the REDACTED assertion above measures the scrub, not an extraction that drops the field)" \
  "$(has_f "info='plain words here'" "$D10_VAL" && echo 0 || echo 1)" "kdeny: $D10_VAL"
unset D10F_DP D10F_SK D10F_JWT D10F_LINE D10F_LEAK _f

# D10g -- source census over the kernel reads. Positive controls first: the predicate must flag every sudo shape OTHER
# THAN the one pinned grant, an unbounded -w read, a /var/log read and an unbounded dmesg, and must NOT flag either
# compliant shape — the unprivileged rung or the single pinned privileged read — or a clean verdict on the real
# region proves nothing. #10045 changed the compliant shape: the journal rung FIRST tries the KDENY_KERNEL_STREAM
# grant (`timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat`, timeout OUTSIDE sudo)
# and falls back to the unprivileged read only on sudo's own denial signature (`sudo:`- or
# `Sorry,`-prefixed — the sudo-rs and GNU-sudo denial bodies).
D10G_PRIV='timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat'
# BRE-escaped twin for the sed-strip rules — escapes every non-word non-space character (the
# argv carries no BRE metachars today; over-escaping keeps the strip honest if it ever gains one).
D10G_PRIV_RE=$(printf '%s' "$D10G_PRIV" | sed 's/[^[:alnum:] ]/\\&/g')
d10g_flags() {  # <region-text>: prints every violation, nothing when clean
  local code stripped kern out=""
  code=$(printf '%s\n' "$1" | grep -vE '^[[:space:]]*#') || true
  # strip the ONE pinned privileged read FIRST — per-occurrence, not per-line: a second kernel
  # read smuggled onto the pinned read's own line survives into `stripped` and is censused below.
  stripped=$(sed "s|$D10G_PRIV_RE||g" <<<"$code")
  # every remaining kernel-read token — the boundaries exclude only word-characters (plus `)`
  # and `|` on the trailing side so `$(dmesg)` and `dmesg|x` are reads too), so a
  # path-qualified `/usr/bin/journalctl` read or one smuggled next to the stripped literal is
  # counted. `;` is deliberately NOT a trailing boundary: `for rung in journal dmesg; do`
  # would false-flag.
  kern=$(grep -E '(^|[^A-Za-z0-9_])(journalctl|dmesg)([[:space:]()|]|$)' <<<"$stripped" || true)
  # every kernel read is timeout -k 1 3-bounded: the unprivileged rungs or the ONE pinned privileged read
  out+=$(grep -vE 'timeout -k 1 3 (journalctl|dmesg)([[:space:]]|$)' <<<"$kern" | grep -v '^$' || true)
  out+=$(grep -E '(^|[[:space:]])-[fwW]([[:space:]]|$)|--follow' <<<"$kern" || true)
  # a follow flag inside ANY journalctl-bearing line — covers a drift that appends `-f` to the
  # granted argv (the suffix check below catches that drift shape as well)
  out+=$(grep -F 'journalctl' <<<"$code" | grep -E '(^|[[:space:]])-[fwW]([[:space:]]|$)|--follow' || true)
  # every sudo in the region must be exactly the pinned argv: after the strip, flag any
  # invocation-shaped `sudo` that remains (`sudo timeout`, `sudo dmesg`, a drifted argv).
  # `sudo:`-prefixed text is the denial signature the fallback discriminator reads, not an
  # invocation (trailing `:` is not [[:space:]] or end-of-line).
  out+=$(grep -E 'sudo([[:space:]]|$)|/var/log|audit\.log|ausearch' <<<"$stripped" || true)
  # the pinned literal must terminate the granted argv: whatever follows it on its own line is
  # the ` 2>&1` capture and nothing else — an appended flag (`-u sshd`, `-f`) or a second
  # command smuggled behind it leaves a non-conforming residual.
  out+=$(grep -F "$D10G_PRIV" <<<"$code" | sed "s|.*$D10G_PRIV_RE||" | grep -vE '^ 2>&1([[:space:]]|$)' || true)
  printf '%s' "$out"
}
D10G_CLEAN='  r="$(timeout -k 1 3 journalctl -k -n 400 --since=-5min --no-pager -o cat 2>&1 | tac | head -c 65536; exit "${PIPESTATUS[0]}")"'
D10G_CLEAN_PRIV='  r="$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat 2>&1 | tac | head -c 65536; exit "${PIPESTATUS[0]}")"'
# Each fixture is compliant on EVERY rule except the one it exists to prove, so deleting any single ban leaves exactly
# one fixture unflagged: a fixture that trips two rules would let the ban under test be removed unnoticed. The
# multi-rule fixtures below prove the pinned-argv gate discriminates: a sudo'd dmesg or a mid-argv drift is caught
# BOTH as an unrecognized kernel read AND as an unpinned sudo (the stripped kern census sees /usr/bin/-qualified
# binaries); a smuggled sibling read survives the strip into kern; a trailing drift survives into the suffix check.
D10G_NOSUDO='  x=$(sudo timeout -k 1 3 journalctl -k -n 400 --since=-5min)'
D10G_SUDODRIFT='  x=$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-10min --no-pager -o cat)'
D10G_SUDODMESG='  x=$(timeout -k 1 3 sudo -n /usr/bin/dmesg | tail -n 400)'
D10G_PRIVFOLLOW='  x=$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat -f | head -c 9)'
D10G_SMUGGLE='  x=$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat 2>&1); y=$(dmesg)'
D10G_SUFFIX='  x=$(timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat -u sshd 2>&1 | head -c 9)'
# journalctl-helper is a substring collision: `-` is not a kern trailing boundary, so the name
# is invisible to rules 1/2 and invisible to the sudo and suffix rules — it is the lone fixture
# proving the follow-flag-on-any-journalctl-line ban on its own (PRIVFOLLOW trips two rules).
D10G_HELPERF='  x=$(journalctl-helper -f | head -c 9)'
D10G_NOFOLLOW='  x=$(timeout -k 1 3 dmesg -w | head -c 9)'
D10G_NOVARLOG='  x=$(timeout -k 1 3 cat /var/log/audit/audit.log | head -c 9)'
D10G_NOTIMEOUT='  x=$(dmesg | tail -n 400)'
diag_check "#9860 D10g control: the census predicate flags a sudo'd read OUTSIDE the pinned grant, a drifted grant argv, a sudo'd dmesg, a follow flag inside the granted argv, a second read smuggled onto the pinned line, a trailing argv drift, a -w read, a /var/log read and an unbounded dmesg, and passes BOTH compliant shapes" \
  "$([[ -n "$(d10g_flags "$D10G_NOSUDO")" && -n "$(d10g_flags "$D10G_SUDODRIFT")" && -n "$(d10g_flags "$D10G_SUDODMESG")" && -n "$(d10g_flags "$D10G_PRIVFOLLOW")" && -n "$(d10g_flags "$D10G_SMUGGLE")" && -n "$(d10g_flags "$D10G_SUFFIX")" && -n "$(d10g_flags "$D10G_NOFOLLOW")" && -n "$(d10g_flags "$D10G_NOVARLOG")" && -n "$(d10g_flags "$D10G_NOTIMEOUT")" \
      && -n "$(d10g_flags "$D10G_HELPERF")" \
      && -z "$(d10g_flags "$D10G_CLEAN")" && -z "$(d10g_flags "$D10G_CLEAN_PRIV")" ]] && echo 0 || echo 1)"
unset D10G_NOSUDO D10G_SUDODRIFT D10G_SUDODMESG D10G_PRIVFOLLOW D10G_SMUGGLE D10G_SUFFIX D10G_HELPERF D10G_NOFOLLOW D10G_NOVARLOG D10G_NOTIMEOUT
D10G_SRC=$(sed -n '/^# CANARY_DIAG_BEGIN/,/^# CANARY_DIAG_END/p' "$DEPLOY_SCRIPT")
D10G_CODE=$(printf '%s\n' "$D10G_SRC" | grep -vE '^[[:space:]]*#') || true
D10G_JLINE=$(grep -E 'timeout -k 1 3 journalctl' <<<"$D10G_CODE" || true)
D10G_PLINE=$(grep -F "$D10G_PRIV" <<<"$D10G_CODE" || true)
D10G_DLINE=$(grep -E 'timeout -k 1 3 dmesg' <<<"$D10G_CODE" || true)
diag_check "#9860 D10g: the region has exactly three kernel reads, each bounded by timeout -k 1 3 — the pinned privileged journal attempt (#10045), the unprivileged journal fallback and dmesg; the privileged argv is the KDENY_KERNEL_STREAM grant verbatim with 2>&1 capture and newest-first bounds; the unprivileged journal carries -n 400 --since=-5min --no-pager -o cat newest-first; dmesg takes tail -n 400 BEFORE head -c 65536; no sudo beyond the pinned argv, /var/log, audit log, -f/-w/--follow" \
  "$([[ -z "$(d10g_flags "$D10G_SRC")" && "$(grep -c . <<<"$D10G_JLINE" || true)" == 1 && "$(grep -c . <<<"$D10G_PLINE" || true)" == 1 && "$(grep -c . <<<"$D10G_DLINE" || true)" == 1 \
      && "$D10G_JLINE" == *'journalctl -k -n 400 --since=-5min --no-pager -o cat '* && "$D10G_JLINE" == *'head -c 65536'* \
      && "$D10G_PLINE" == *'2>&1'* && "$D10G_PLINE" == *'head -c 65536'* \
      && "$(awk '{ a = index($0, "tail -n 400"); b = index($0, "head -c 65536"); print (a > 0 && b > a) ? 1 : 0 }' <<<"$D10G_DLINE")" == 1 ]] && echo 0 || echo 1)" \
  "violations: $(d10g_flags "$D10G_SRC") | journal: $D10G_JLINE | priv: $D10G_PLINE | dmesg: $D10G_DLINE"
diag_check "#9860 D10g2: kdeny is emitted from exactly one _canary_diag_emit call, through the single scrubbing emitter, and kdeny is not in the in-container allowlist" \
  "$([[ "$(grep -cF '_canary_diag_emit "$trigger" kdeny "$(_canary_kdeny_read)"' <<<"$D10G_CODE" || true)" == 1 && "$(grep -cE '_canary_diag_emit "\$trigger" kdeny' <<<"$D10G_CODE" || true)" == 1 ]] \
      && ! has_e '\^\(id\|[^)]*kdeny' "$D10G_CODE" && echo 0 || echo 1)"
# The closed key list is a claim made in THREE places (the awk, the runbook, and what the rows above exercise). Pin the code
# literal to the expected set AND to the runbook's spelling, so appending a key (a path-valued one, say) is a visible edit.
D10G_KEYS=$(sed -nE 's/.*split\("([a-z_ ]+)", K, " "\).*/\1/p' <<<"$D10G_CODE")
D10G_RB="$SCRIPT_DIR/../../../knowledge-base/engineering/operations/runbooks/canary-probe-set.md"
diag_check "#9860 D10g3: the kdeny field-key allowlist is exactly the documented closed set, spelled identically in the runbook" \
  "$([[ "$D10G_KEYS" == 'operation profile fstype error info requested_mask denied_mask syscall' && -f "$D10G_RB" ]] && has_f "(\`$D10G_KEYS\`)" "$(cat "$D10G_RB")" && echo 0 || echo 1)" "code keys: $D10G_KEYS"
unset D10G_CLEAN D10G_CLEAN_PRIV D10G_PRIV D10G_PRIV_RE D10G_SRC D10G_CODE D10G_JLINE D10G_PLINE D10G_DLINE D10G_KEYS D10G_RB

# D10h -- boundary: the status head must survive _cred_err_tail's 200-character tail even when the counts are
# multi-digit and every allowlisted field is at its longest.
D10H_LINE='audit: type=1400 audit(1760000009.1:465): apparmor="DENIED" operation="mount" info="'"$(printf 'i%.0s' $(seq 1 100))"'" error=-13 profile="'"$(printf 'p%.0s' $(seq 1 60))"'" fstype="proc" requested_mask="rw" denied_mask="rw" syscall=165'
run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10H_LINE" MOCK_KLOG_J_REP=400
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
D10_TOTAL=$(sed -nE 's/^.* total=([0-9]+) .*$/\1/p' <<<"$D10_VAL"); D10_HITS=$(sed -nE 's/^.* hits=([0-9]+) .*$/\1/p' <<<"$D10_VAL"); D10_MPROC=$(sed -nE 's/^.* mproc=([0-9]+)( .*)?$/\1/p' <<<"$D10_VAL")
diag_check "#9860 D10h: with 3-digit counts (every repeated denial counted: hits == total >= 100, mproc within one of it because head -c cuts the OLDEST line mid-record) and every field at its longest the row still begins src= (the 200-char tail does not eat the status head) and never exceeds 200 characters" \
  "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total='* && "${#D10_VAL}" -le 200 && "${D10_TOTAL:-0}" -ge 100 && "${D10_HITS:-x}" == "${D10_TOTAL:-y}" && "${D10_MPROC:-0}" -ge $(( ${D10_TOTAL:-1} - 1 )) ]] && echo 0 || echo 1)" "len=${#D10_VAL} kdeny: $D10_VAL"
D10_FIELDS=$(sed -nE 's/^src=[a-z]+ j=[a-z]+ d''=[a-z]+ total=[0-9]+ hits=[0-9]+ mproc=[0-9]+ (.*)$/\1/p' <<<"$D10_VAL")
diag_check "#9860 D10h2: the extracted fields are cut at exactly 130 characters (the worst case 61 + 130 stays under the 200-char tail)" \
  "$([[ "${#D10_FIELDS}" -eq 130 && "$D10_FIELDS" == operation=* ]] && echo 0 || echo 1)" "fields(${#D10_FIELDS}): $D10_FIELDS"
# D10k -- #10045: the privileged journal read (KDENY_KERNEL_STREAM) and the denial fallback. The journal rung FIRST
# attempts `timeout -k 1 3 sudo -n /usr/bin/journalctl -k -n 400 --since=-5min --no-pager -o cat`; on a sudo-denial
# signature (non-zero rc + every non-blank captured line `sudo:`- or `Sorry,`-prefixed) it falls back to the
# pre-grant unprivileged read, so a grant-less host keeps today's verdicts instead of a new failure class. The
# sudolog/klog pair discriminates the arms arithmetically: a `journalctl` line in klog can come from EITHER path
# (both resolve to the same mock with the same argv), so  accepted privileged runs = (journalctl lines in sudolog)
# - (DENY markers)  and  unprivileged runs = (journalctl lines in klog) - accepted.
d10k_counts() {  # sets SJ (sudo journalctl attempts) SD (sudo denials) KJ (all journalctl runs) KD (dmesg runs)
  SJ=$(grep -c '/usr/bin/journalctl' "$DIAGD/sudolog" || true)
  SD=$(grep -c '^DENY$' "$DIAGD/sudolog" || true)
  KJ=$(grep -c '^journalctl ' "$DIAGD/klog" || true)
  KD=$(grep -c '^dmesg' "$DIAGD/klog" || true)
}

# grant present + a readable stream: the privileged arm answers, the unprivileged read never runs, dmesg stays skipped.
run_diag_case "$DIAGD" "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT"; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k1: the grant is exercised FIRST — exactly one sudo journalctl attempt, none denied, the only journalctl run is the privileged exec (zero unprivileged reads), dmesg stays skipped — and the stream reads src=journal j=ok" \
  "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total=1 hits=1 mproc=1 '* && "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 0 ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"

# grant present + the systemd-261 silent-empty shape: the privileged run classifies rc-0-no-lines as empty (not ok)
# and the dmesg rung proceeds — UNPRIVILEGED, it is never wrapped in sudo.
run_diag_case "$DIAGD" MOCK_KLOG_J_OUT=; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k2: grant present + journal silent-empty reads j=empty (not ok), the dmesg rung proceeds and is never elevated (zero dmesg in the sudo log)" \
  "$(has_e '^src=dmesg j=empty d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "$D10_VAL" && [[ "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 1 && -z "$(grep 'dmesg' "$DIAGD/sudolog" || true)" ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"

# grant absent under BOTH recorded denial bodies — sudo-rs' `sudo: deploy : command not allowed` and GNU sudo's
# unprefixed `Sorry, user deploy is not allowed to execute ...` — each on STDERR (rc 1, journalctl never exec'd):
# the fallback fires for either signature, and permission-denied unprivileged rungs then read the PRE-GRANT
# contract — src=none j=noaccess d=noaccess — not a new error class.
for DENY_SHAPE in rs gnu; do
  run_diag_case "$DIAGD" MOCK_SUDO_DENY=$DENY_SHAPE "MOCK_KLOG_J_OUT=$D10_HINT_J" MOCK_KLOG_J_ERR=1 "MOCK_KLOG_D_OUT=$D10_HINT_D" MOCK_KLOG_D_ERR=1 MOCK_KLOG_D_RC=1; d10k_counts
  D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
  diag_check "#10045 D10k3/$DENY_SHAPE: grant absent (denial on stderr, rc 1, journalctl never exec'd) + permission-denied unprivileged rungs reads the pre-grant src=none j=noaccess d=noaccess — the sole journalctl run was the unprivileged fallback" \
    "$([[ "$D10_VAL" == 'src=none j=noaccess d''=noaccess total=0 hits=0 mproc=0' && "$SJ" == 1 && "$SD" == 1 && "$KJ" == 1 && "$KD" == 1 ]] && d10_verdict_ok && echo 0 || echo 1)" \
    "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"
done

# grant absent but the unprivileged journal is READABLE (e.g. a host without dmesg_restrict): the denial falls back
# and the fallback reaches a working read — src=journal j=ok through the SAME stream the pre-grant reader used.
# Both denial bodies select the same arm — the denial is an arm selector, not a verdict.
for DENY_SHAPE in rs gnu; do
  run_diag_case "$DIAGD" MOCK_SUDO_DENY=$DENY_SHAPE "MOCK_KLOG_J_OUT=$D10_DENY_MOUNT"; d10k_counts
  D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
  diag_check "#10045 D10k4/$DENY_SHAPE: grant denied but the unprivileged journal is readable: the fallback still reaches src=journal j=ok — the denial is an arm selector, not a verdict" \
    "$([[ "$D10_VAL" == 'src=journal j=ok d''=skip total=1 hits=1 mproc=1 '* && "$SJ" == 1 && "$SD" == 1 && "$KJ" == 1 && "$KD" == 0 ]] && d10_verdict_ok && echo 0 || echo 1)" \
    "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"
done
unset DENY_SHAPE

# sudo ACCEPTED the pinned argv but journalctl-under-root failed (rc 1, no lines, no hint): a denial is the ONLY
# fallback trigger, so this classifies j=error through the normal ladder with ZERO unprivileged journalctl runs
# (KJ - accepted-sudo-journalctl = 1 - (1 - 0) = 0) — never a re-read.
run_diag_case "$DIAGD" MOCK_KLOG_J_OUT= MOCK_KLOG_J_RC=1; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k5: sudo accepted the argv but journalctl-under-root exits rc 1 with no lines and no hint — j=error and NO unprivileged re-run (denial-vs-tool-failure discrimination)" \
  "$(has_e '^src=dmesg j=error d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "$D10_VAL" && [[ "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 1 && $(( KJ - SJ + SD )) -eq 0 ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"

# grant present + a `sudo:`-prefixed WARNING on the accepted run (stderr, merged by 2>&1):
# the warning is stripped before classification — it must NOT count as a journal line, so
# the silent-empty stream still reads j=empty (never phantom-ok) and dmesg proceeds.
run_diag_case "$DIAGD" MOCK_SUDO_WARN=1 MOCK_KLOG_J_OUT=; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k6: an accepted run's `sudo:` warning is stripped before counting — silent-empty still reads j=empty (the warning is not a journal line), dmesg proceeds unprivileged" \
  "$(has_e '^src=dmesg j=empty d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "$D10_VAL" && [[ "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 1 ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"

# grant present + warning + journalctl-under-root fails silently (rc 1, no lines): the warning
# alone is NOT a denial (no recognized denial phrase), so there is NO spurious fallback —
# the run classifies j=error through the normal ladder.
run_diag_case "$DIAGD" MOCK_SUDO_WARN=1 MOCK_KLOG_J_OUT= MOCK_KLOG_J_RC=1; d10k_counts
D10_VAL=$(d10_val "$(d10_row "$DIAGD")")
diag_check "#10045 D10k7: a `sudo:` warning plus a silent journalctl-under-root failure does NOT masquerade as a denial — j=error and zero unprivileged re-runs (the phrase requirement kills the warning-only fallback edge)" \
  "$(has_e '^src=dmesg j=error d''=ok total=[1-9][0-9]* hits=0 mproc=0$' "$D10_VAL" && [[ "$SJ" == 1 && "$SD" == 0 && "$KJ" == 1 && "$KD" == 1 && $(( KJ - SJ + SD )) -eq 0 ]] && d10_verdict_ok && echo 0 || echo 1)" \
  "kdeny: $D10_VAL | sudo-j:$SJ deny:$SD klog-j:$KJ klog-d:$KD"
unset -f d10k_counts; unset SJ SD KJ KD

unset D10H_LINE D10_ROW D10_VAL D10_TOTAL D10_HITS D10_MPROC D10_FIELDS D10_DENY_MOUNT D10_DENY_OPEN D10_HINT_J D10_HINT_D
unset -f d10_row d10_val d10_verdict_ok d10c d10g_flags

# D9 -- the REAL in-container script, EXECUTED (the mock never runs it): under sh and under bash it must print
# exactly the eleven pinned sections, one well-formed `name value` line each. D9c is the control for the checker.
D9_BODY=$(sed -n "/^CANARY_DIAG_SCRIPT='/,/'\$/p" "$DEPLOY_SCRIPT")
D9_SCRIPT=$(bash -c "$D9_BODY"'; printf "%s" "$CANARY_DIAG_SCRIPT"')
d9_names() { awk '{ if ($0 ~ /^[a-z_0-9]+ ./) printf "%s ", $1; else printf "BAD(%s) ", $0 }' | sed 's/ $//'; }
D9_SH=$(sh -c "$D9_SCRIPT" soleur-canary-diag 2>/dev/null | d9_names)
D9_BASH=$(bash -c "$D9_SCRIPT" soleur-canary-diag 2>/dev/null | d9_names)
D9_GUT=$(sh -c 'echo gutted' soleur-canary-diag 2>/dev/null | d9_names)
diag_check "#9871 D9a: the real container script, run under sh, prints exactly the eleven pinned sections, each well-formed" \
  "$([[ -n "$D9_SCRIPT" && "$D9_SH" == "$D_SECTIONS" ]] && echo 0 || echo 1)" "got: $D9_SH"
diag_check "#9871 D9b: the real container script, run under bash, prints exactly the eleven pinned sections" \
  "$([[ -n "$D9_SCRIPT" && "$D9_BASH" == "$D_SECTIONS" ]] && echo 0 || echo 1)" "got: $D9_BASH"
D9_PROC=$(grep -m1 '^proc ' < <(sh -c "$D9_SCRIPT" soleur-canary-diag 2>/dev/null) || true)
diag_check "#9871 D9d: the real script's sdk_probe carries the SDK flags and its proc row reports NoNewPrivs and Seccomp" \
  "$(has_f '--unshare-pid --proc /proc' "$(grep '^v=.*--unshare-user' <<<"$D9_SCRIPT" || true)" && has_f 'NoNewPrivs=' "$D9_PROC" && has_f 'Seccomp=' "$D9_PROC" && echo 0 || echo 1)" "proc: $D9_PROC"
# D11 -- #9860: sdk_noproc is sdk_probe WITHOUT --proc. If it carried --proc it would repeat sdk_probe and decide nothing.
D11_LINES=$(grep -E '^v=.*--unshare-user' <<<"$D9_SCRIPT" || true)
D11_NOPROC=$(grep -vF -- '--proc' <<<"$D11_LINES" || true)
D11_PROBE=$(grep -F -- '--proc /proc' <<<"$D11_LINES" || true)
# It must be a CONTROL: the same argv minus exactly ` --proc /proc`, with its own real exit code printed. Any second difference
# would confound the H6-H8 reading. The five `timeout 5` probes are what the CANARY_DIAG_TIMEOUT default (30) is sized against.
diag_check "#9860 D11: the real script's sdk_noproc argv is sdk_probe's argv minus exactly the ' --proc /proc' pair (so it carries --unshare-user --unshare-pid and no --proc), prints its own rc, and the script runs five timeout-5 probes" \
  "$([[ "$(grep -c . <<<"$D11_NOPROC" || true)" == 1 && "$(grep -c . <<<"$D11_PROBE" || true)" == 1 && "${D11_PROBE// --proc \/proc/}" == "$D11_NOPROC" \
      && "$(grep -vE '^[[:space:]]*#' <<<"$D9_SCRIPT" | grep -cE '=\$\(timeout 5 ' || true)" == 5 ]] && has_f '--unshare-user --unshare-pid' "$D11_NOPROC" \
      && has_f 'p sdk_noproc "rc=$r ' "$(grep -A1 -xF -- "$D11_NOPROC" <<<"$D9_SCRIPT" | tail -n 1)" && echo 0 || echo 1)" \
  "noproc: $D11_NOPROC | probe: $D11_PROBE"
unset D11_LINES D11_NOPROC D11_PROBE
diag_check "#9871 D9c control: a gutted script does NOT satisfy the D9 check (so D9a/D9b can fail)" \
  "$([[ "$D9_GUT" != "$D_SECTIONS" ]] && echo 0 || echo 1)"
unset D9_BODY D9_SCRIPT D9_SH D9_BASH D9_GUT D9_PROC
unset -f d9_names
unset D6_BROKEN D1_N D1_BAD D1_RB D1_FD D1_BASE_RB
rm -rf "$DIAGD"; unset DIAGD

# Scenario 1 -- SPOKEN: the probe failed and said why. The message must ride the line.
MOCK_BWRAP_CSTATE=running assert_blocking_probe_line \
  "#8016 spoken: rc + message ride the rollback line" \
  "bwrap: No permissions to create new namespace" 1 "" \
  'rc=1' 'ms=[0-9]{1,3} ' 'cstate=running ' 'err_chars=[0-9]+' \
  'bwrap_err="[^"]*No permissions to create new namespace[^"]*"$'

# Scenario 2 -- SILENT: the ACTUAL production shape. Zero bytes, signalled rc.
# This is the scenario that makes the <empty> sentinel load-bearing: without it,
# "bwrap failed silently" and "we discarded the message" render identically, and
# that distinction IS the diagnosis.
# cstate is asserted HERE specifically: rc=137 with zero bytes is the exact production
# shape, and cstate is the only field that separates "the container died" from "bwrap
# itself failed". Asserting it anywhere else would leave that discrimination unpinned.
MOCK_BWRAP_CSTATE=exited assert_blocking_probe_line \
  "#8016 silent: rc=137 with zero output renders the <empty> sentinel" \
  "" 137 "" \
  'rc=137' 'ms=[0-9]{1,3} ' 'cstate=exited ' 'err_chars=0' 'bwrap_err="<empty>"$'

# Scenario 3 -- PASS-WITH-CHATTER: rc=0 but the probe wrote to stderr.
# The deploy must NOT roll back, so there must be NO rollback line at all.
assert_probe_pass_chatter_reemits() {
  TOTAL=$((TOTAL + 1))
  local d state_file logger_file
  d=$(mktemp -d); state_file="$d/ci-deploy.state"; logger_file="$d/logger.txt"; : > "$logger_file"
  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="bwrap: warning namespace fallback engaged"
    export MOCK_BWRAP_FAIL_RC=0
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local rb; rb=$(grep -cF 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$logger_file" || true)
  # The probe passed, so the deploy must not have rolled back for a sandbox reason,
  # and the chatter must still have been re-emitted rather than swallowed.
  # SANDBOX_PROBE_OK is the pass-path liveness marker: without it, "no bwrap line in
  # journald" is ambiguous across five states, and a probe that silently stopped running is
  # indistinguishable from a healthy fleet. Deleting it left the suite green.
  local ok; ok=$(grep -cF 'SANDBOX_PROBE_OK' "$logger_file" || true)
  # The OK line must carry the chatter itself as a quote-bounded, LAST bwrap_err field --
  # `err_chars>0` alone says only THAT bwrap spoke, and the stdout copy lands untagged in
  # the webhook leg where no literal can find it (review finding, #8026).
  local ok_line; ok_line=$(grep -F 'SANDBOX_PROBE_OK' "$logger_file" || true)
  local ok_err=0
  printf '%s' "$ok_line" | grep -cE 'err_chars=[0-9]+ bwrap_err="[^"]*namespace fallback engaged"$' >/dev/null && ok_err=1
  if [[ "$rb" == "0" ]] && [[ "$ok" == "1" ]] && [[ "$ok_err" == "1" ]] && printf '%s' "$output" | grep -cF 'namespace fallback engaged' >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 pass-with-chatter: no rollback, probe output re-emitted AND carried on the OK line"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 pass-with-chatter: no rollback, probe output re-emitted AND carried on the OK line"
    echo "        rollback_lines=$rb probe_ok_markers=$ok ok_line_carries_bwrap_err=$ok_err exit=$actual_exit"
    echo "        ok_line: $ok_line"
    echo "        output: $output"
  fi
  rm -rf "$d"
}
assert_probe_pass_chatter_reemits

# Scenario 4 -- PURITY: the security gate. The canary runs with --env-file, so the
# production secret set lives in its Config.Env and is re-injected into EVERY
# docker exec. Capturing the probe's stream therefore opens a path from container
# env -> journald -> Vector -> Better Stack. Nothing secret-shaped, and no control
# byte that could forge a second journald record, may survive to any sink.
#
# The token fixtures are built by CONCATENATION so no contiguous secret-shaped
# literal exists in this source file -- GitHub Push Protection scans the diff and
# blocks the push on a synthesized value with a real token shape, even though it is
# entirely fake (cq-test-fixtures-synthesized-only).
assert_probe_output_purity() {
  TOTAL=$((TOTAL + 1))
  local d state_file logger_file
  d=$(mktemp -d); state_file="$d/ci-deploy.state"; logger_file="$d/logger.txt"; : > "$logger_file"

  local dp_tok sk_tok jwt_tok wh_tok dirty
  dp_tok="dp.""st.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
  sk_tok="sk_""live_AAAAAAAAAAAAAAAAAAAAAAAA"
  jwt_tok="eyJ""hbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.AAAAAAAAAAAA"
  wh_tok="whsec_""AAAAAAAAAAAAAAAAAAAAAAAA"
  # CR (forges a second journald record), a double quote (breaks the quoted field),
  # a non-ASCII byte, and a leak canary that must never appear in any sink.
  # $'...' is required for the non-ASCII leg: bash does NOT expand \x escapes inside
  # "..." , so the previous form put the 12 literal ASCII chars `caf\xc3\xa9` in the
  # fixture and that leg tested nothing.
  dirty="SENTINEL_LEAK_CANARY $(printf 'a\rb') \"quoted\" "$'caf\xc3\xa9'" $dp_tok $sk_tok $jwt_tok $wh_tok"

  local output
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DOCKER_MODE="bwrap-fail"
    export MOCK_LOGGER_CAPTURE_FILE="$logger_file"
    export MOCK_BWRAP_FAIL_STDERR="$dirty"
    export MOCK_BWRAP_FAIL_RC=1
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) || true

  local line problems=""
  line=$(grep -F 'DEPLOY_ROLLBACK: bwrap sandbox non-functional' "$logger_file" || true)

  # Every raw token must be absent from BOTH sinks. This loop used to test only
  # $line while its comment claimed both -- and $output IS a sink: ci-deploy runs
  # under adnanh/webhook -v, so this script's stdout is captured and re-logged to
  # journald under SYSLOG_IDENTIFIER=webhook, which vector.toml allowlists. That
  # gap is exactly what let an unsanitized re-emit ship; the assertion that would
  # have caught it was the one asserting half of what it said.
  local t
  for t in "$dp_tok" "$sk_tok" "$jwt_tok" "$wh_tok"; do
    if printf '%s' "$line"   | grep -cF -- >/dev/null "$t"; then problems="$problems raw-token-in-journald"; fi
    if printf '%s' "$output" | grep -cF -- >/dev/null "$t"; then problems="$problems raw-token-in-stdout"; fi
  done
  # RETENTION, not absence. The canary is ordinary diagnostic text, and preserving
  # ordinary text is the sanitizer's JOB -- asserting its absence would demand
  # over-redaction. Every fixture here asserts a secret is REMOVED; without this
  # arm nothing catches _cred_err_tail becoming too aggressive and destroying the
  # diagnostic the whole change exists to produce. Direction axis, not content.
  if ! printf '%s' "$line" | grep -cF -- >/dev/null 'SENTINEL_LEAK_CANARY'; then
    problems="$problems diagnostic-text-destroyed-in-journald"
  fi
  # A CR must not survive into the journald line -- it would forge a second record.
  if printf '%s' "$line" | grep -c $'\r' >/dev/null; then problems="$problems CR-survived"; fi
  # The non-ASCII leg must ASSERT something (review finding, #8026): the two bytes of `é`
  # are blanked by `tr -c '[:print:]'` under LC_ALL=C, so no byte outside printable ASCII
  # may reach the journald line, and the `caf` prefix must survive as ordinary text.
  if LC_ALL=C grep -q '[^ -~]' <<<"$line"; then problems="$problems non-ascii-byte-in-journald"; fi
  if ! printf '%s' "$line" | grep -cF 'caf ' >/dev/null; then problems="$problems non-ascii-leg-shredded-neighbour"; fi
  # The field must remain parseable: bwrap_err is last, value carries no bare quote.
  if ! printf '%s' "$line" | grep -cE 'bwrap_err="[^"]*"$' >/dev/null; then problems="$problems err-field-unparseable"; fi

  if [[ -z "$problems" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 purity: no secret-shaped token, CR, or bare quote reaches any sink"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 purity: no secret-shaped token, CR, or bare quote reaches any sink"
    echo "        problems:$problems"
    echo "        line: $line"
  fi
  rm -rf "$d"
}
assert_probe_output_purity

# Scenario 5 -- TRUNCATION provenance. err_chars reports the PRE-sanitization length,
# so a 200-char field beside err_chars=4000 is visibly truncated. If err_chars were
# computed from the sanitized value it would report 200 beside a 200-char value and
# truncation would become permanently undetectable -- one field's provenance carries
# the whole property.
# The tail anchor is load-bearing twice over. `err_chars=4000` alone is computed from
# ${#BWRAP_ERR} and so is satisfied whether truncation happened or not (raising the clamp to
# 100000 passes) AND whether the helper keeps the head or the tail (the fixture is 4000
# identical X, so head and tail are indistinguishable by construction). Pinning a distinct
# TAILMARKER present + the head absent kills both mutants. The field is EXACTLY 200 chars
# (nothing in this fixture is redactable, so sanitized length == clamp): a `{1,200}` bound let
# a pre-clamp of 100 survive the battery, silently shrinking the diagnostic (#8026 review).
assert_blocking_probe_line \
  "#8016 truncation: err_chars is pre-sanitization AND the TAIL is what survives" \
  "HEADMARKER$(printf 'X%.0s' $(seq 1 4000))TAILMARKER" 1 "" \
  'err_chars=402[0-9]' 'bwrap_err="[^"]{200}"$' 'bwrap_err="[^"]*TAILMARKER"$'

# Scenario 6 -- SLOW: without this, ms has one value across the whole set and a
# hardcoded ms=0 would satisfy every other scenario. Bounded, never exact.
# 2.0s, not 1.1s: the fast scenarios now bound ms at <=3 digits (<1000), so the gap between
# fast-max and slow-min is 2x rather than touching, and no single hardcoded constant can
# satisfy both arms. A BOUND, never a pin -- pinning a wall-clock quantity would flake.
assert_blocking_probe_line \
  "#8016 slow probe: ms reflects real elapsed time (>=1000)" \
  "" 137 "2.0" \
  'ms=[1-9][0-9]{3,}'

# H4 -- the knobs must not leak into later scenarios. A hoisted export would
# contaminate the four later scenarios that arm their own MOCK_LOGGER_CAPTURE_FILE.
assert_probe_knobs_unset() {
  TOTAL=$((TOTAL + 1))
  if [[ -z "${MOCK_LOGGER_CAPTURE_FILE:-}" && -z "${MOCK_BWRAP_FAIL_STDERR:-}" \
     && -z "${MOCK_BWRAP_FAIL_RC:-}" && -z "${MOCK_BWRAP_FAIL_SLEEP:-}" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: #8016 probe scenario knobs did not leak to file scope"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: #8016 probe scenario knobs did not leak to file scope"
  fi
}
assert_probe_knobs_unset

# Production container start failure (after canary passes) -> reason=production_start_failed
assert_state_contains "production start failure writes reason=production_start_failed" \
  "production_start_failed" "1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "export MOCK_DOCKER_RUN_FAIL_PROD=1"

# Note: no_handler is unreachable without modifying ci-deploy.sh (requires a
# component allowlisted in ALLOWED_IMAGES but missing from the case statement).
# Skipped per #2202 scope.

# Issue #2199 fix 1: initial "running" write must happen AFTER command parsing,
# so tag/component are populated (not empty strings).
# We snapshot the state file mid-deploy by making `df` (called after the initial
# "running" write) copy the live state file to a side location before returning.
assert_initial_running_has_tag() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"
  local snapshot="$state_dir/running.snapshot"

  local output actual_exit
  output=$(
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
    # Redirect the plugin-seed bind-mount under MOCK_DIR so the seed block can
    # mkdir/find/cp/sentinel-write without needing /mnt/data on the runner.
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount"
    export CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    # #5669: keep the cron-drain lease + state writes off /mnt/data and /var/run
    # on the runner unless the caller pinned them (drain tests do).
    if [[ -z "${CRON_DEPLOY_LEASE_FILE:-}" ]]; then
      export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease"
    fi
    if [[ -z "${CRON_DRAIN_STATE_FILE:-}" ]]; then
      export CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    fi
    export CI_DEPLOY_STATE="$state_file"
    export RUNNING_SNAPSHOT="$snapshot"
    create_base_mocks "$MOCK_DIR"

    # df runs immediately after the initial "running" write_state; snapshot state here.
    cat > "$MOCK_DIR/df" << 'MOCK'
#!/bin/bash
if [[ -n "${RUNNING_SNAPSHOT:-}" ]] && [[ -f "${CI_DEPLOY_STATE:-}" ]]; then
  cp "$CI_DEPLOY_STATE" "$RUNNING_SNAPSHOT"
fi
echo "Avail"
echo "20000000"
MOCK
    chmod +x "$MOCK_DIR/df"

    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ ! -f "$snapshot" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: initial running state snapshot was not captured"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  local snap_reason snap_exit snap_tag snap_component
  if command -v jq >/dev/null 2>&1; then
    snap_reason=$(jq -r '.reason // ""' "$snapshot" 2>/dev/null)
    snap_exit=$(jq -r '.exit_code // ""' "$snapshot" 2>/dev/null)
    snap_tag=$(jq -r '.tag // ""' "$snapshot" 2>/dev/null)
    snap_component=$(jq -r '.component // ""' "$snapshot" 2>/dev/null)
  else
    snap_reason=$(grep -oE '"reason":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
    snap_exit=$(grep -oE '"exit_code":-?[0-9]+' "$snapshot" | sed 's/.*://') || true
    snap_tag=$(grep -oE '"tag":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
    snap_component=$(grep -oE '"component":"[^"]*"' "$snapshot" | sed 's/.*:"\(.*\)"/\1/') || true
  fi

  if [[ "$snap_reason" == "running" ]] && [[ "$snap_exit" == "-1" ]] && \
     [[ "$snap_tag" == "v1.0.0" ]] && [[ "$snap_component" == "web-platform" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: initial running state has populated tag/component (tag=$snap_tag component=$snap_component)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: initial running state has populated tag/component"
    echo "        expected: reason=running exit_code=-1 tag=v1.0.0 component=web-platform"
    echo "        actual:   reason=$snap_reason exit_code=$snap_exit tag=$snap_tag component=$snap_component"
    echo "        snapshot: $(cat "$snapshot")"
  fi

  rm -rf "$state_dir"
}

assert_initial_running_has_tag

# Issue #2199 fix 3: a stale ${STATE_FILE}.final sentinel from a prior SIGKILLed
# run must not suppress the current run's failure reason. We pre-create the
# sentinel, trigger a known failure (low disk), and verify the explicit reason
# is still written (not silently dropped by the EXIT trap's "unhandled" guard).
assert_stale_sentinel_cleared() {
  TOTAL=$((TOTAL + 1))

  local state_dir
  state_dir=$(mktemp -d)
  local state_file="$state_dir/ci-deploy.state"
  # Pre-create the stale sentinel as if a prior run was SIGKILLed.
  touch "${state_file}.final"

  local output actual_exit
  output=$(
    export CI_DEPLOY_STATE="$state_file"
    export MOCK_DF_LOW=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local actual_reason actual_exit_code
  if [[ ! -f "$state_file" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: stale sentinel test (state file was never written)"
    echo "        output: $output"
    rm -rf "$state_dir"
    return
  fi

  read_state_reason_and_exit "$state_file" actual_reason actual_exit_code

  if [[ "$actual_reason" == "insufficient_disk_space" ]] && [[ "$actual_exit_code" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: stale sentinel cleared; new run's explicit reason is preserved"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: stale sentinel cleared; new run's explicit reason is preserved"
    echo "        expected: reason=insufficient_disk_space exit_code=1"
    echo "        actual:   reason=$actual_reason exit_code=$actual_exit_code"
    echo "        state:    $(cat "$state_file")"
  fi

  rm -rf "$state_dir"
}

assert_stale_sentinel_cleared

# ADR-027 — pre-`docker run` single-replica assertion. When a leftover
# soleur-web-platform container is still running after docker stop|| rm
# masked a failure (|| true), the script must abort with a clear,
# ADR-027-referencing error rather than letting docker run produce a
# cryptic "name already in use".
echo ""
