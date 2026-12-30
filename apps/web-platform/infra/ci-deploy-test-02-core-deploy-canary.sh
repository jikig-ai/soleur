# shellcheck shell=bash
set -euo pipefail
echo "--- Happy path ---"
assert_exit "web-platform deploy succeeds" 0 \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# PR-F follow-up (#3960): inngest component branch.
#
# The inngest branch in ci-deploy.sh now extracts the script + ENV vars from
# the OCI image and runs the script on the HOST (not in a container), because
# the Alpine base image lacks `systemctl`. The branch routes through:
#   docker pull → docker create → docker cp → docker inspect → docker rm → sudo
# Each of these is exercised below.
#
# Image mismatch: an attacker-style image suffix injection should be rejected.
assert_exit_contains "inngest: wrong image rejected" 1 "invalid image" \
  "deploy inngest ghcr.io/attacker/soleur-inngest-bootstrap v1.0.0"

# Branch routing in trace mode: verify the inngest branch actually invokes
# `docker pull` (the first observable docker call). Default mode exits 0
# unconditionally; trace mode emits DOCKER_TRACE:<subcmd> markers we can
# assert against. The branch routes pull → create → cp → inspect → rm → sudo,
# but the mock docker's trace output for `inspect` doesn't contain the ENV
# vars the script greps for (INNGEST_CLI_VERSION, INNGEST_CLI_SHA256), so
# the branch exits with "inngest_image_env_missing" after `cp`. The pull
# marker is reliable; a deeper test would need a richer docker-inspect mock.
assert_inngest_docker_trace() {
  local description="$1"
  local cmd="deploy inngest ghcr.io/jikig-ai/soleur-inngest-bootstrap v1.0.0"
  TOTAL=$((TOTAL + 1))

  local output
  output=$(
    export MOCK_DOCKER_MODE="trace"
    export SSH_ORIGINAL_COMMAND="$cmd"
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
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
    export CI_DEPLOY_STATE="$MOCK_DIR/ci-deploy.state"
    # #8077 D3: the default mock unit is quiesced (inactive+disabled) and the deploy arm refuses
    # it before the pull — arm an enabled unit so this row still exercises the pull routing.
    export MOCK_SYSTEMCTL_ENABLED_STATE=enabled
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$DEPLOY_SCRIPT" 2>&1 || true
  )

  # The inngest branch's first observable docker call is `pull`. If we see
  # the trace marker, the branch routed correctly.
  if printf '%s' "$output" | grep -cF "DOCKER_TRACE:pull" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_TRACE:pull found)"
    echo "        output: $output"
  fi
}

assert_inngest_docker_trace "inngest deploy routes through docker pull (trace mode)"

echo ""
echo "--- #10479: host :443 pre-swap check ---"
h443_deploy() {
  # $1 = scenario name; the remaining args are VAR=value pairs exported for the mocks.
  local name="$1"; shift
  H443_DIR="$(mktemp -d)"
  H443_OUT="$(
    export CI_DEPLOY_STATE="$H443_DIR/state"
    for kv in "$@"; do export "$kv"; done
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )" && H443_RC=0 || H443_RC=$?
  H443_REASON="$(jq -r '.reason' "$H443_DIR/state" 2>/dev/null)"
  H443_TRACE="$(printf '%s\n' "$H443_OUT" | { grep '^DOCKER_TRACE:' || true; } | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//')"
  rm -rf "$H443_DIR"
}
h443_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == ok ]]; then PASS=$((PASS + 1)); echo "  PASS: $1"; else FAIL=$((FAIL + 1)); echo "  FAIL: $1 (rc=$H443_RC reason=$H443_REASON trace=$H443_TRACE)"; fi
}

h443_deploy in-use MOCK_SS_443=1
[[ "$H443_RC" -ne 0 && "$H443_REASON" == host_443_in_use && "$H443_TRACE" == "image|pull|stop|rm|run" ]] \
  && h443_check "host :443 held by something else: refused (host_443_in_use) after the plugin seed, before the canary starts or the old container stops" ok \
  || h443_check "host :443 held by something else: refused (host_443_in_use) after the plugin seed, before the canary starts or the old container stops" bad

h443_deploy unavailable MOCK_SS_FAIL=1
[[ "$H443_RC" -ne 0 && "$H443_REASON" == host_443_check_unavailable && "$H443_TRACE" == "image|pull|stop|rm|run" ]] \
  && h443_check "ss unavailable: fails CLOSED (host_443_check_unavailable), canary never started, old container untouched" ok \
  || h443_check "ss unavailable: fails CLOSED (host_443_check_unavailable), canary never started, old container untouched" bad

h443_deploy owned MOCK_SS_443=1 MOCK_DOCKER_PORT_RC=0
[[ "$H443_RC" -eq 0 && "$H443_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" ]] \
  && h443_check "the running prod container already owns :443 (docker port succeeds): a redeploy proceeds" ok \
  || h443_check "the running prod container already owns :443 (docker port succeeds): a redeploy proceeds" bad

h443_deploy free
[[ "$H443_RC" -eq 0 && "$H443_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" ]] \
  && h443_check "nothing on :443: the deploy proceeds" ok \
  || h443_check "nothing on :443: the deploy proceeds" bad

echo "--- Empty/missing command ---"
assert_exit_contains "empty command rejected" 1 "no command provided" ""

echo ""
echo "--- Field count validation ---"
assert_exit_contains "single word rejected" 1 "expected 4 fields, got 1" "whoami"

assert_exit_contains "two fields rejected" 1 "expected 4 fields, got 2" "deploy web-platform"

assert_exit_contains "three fields rejected" 1 "expected 4 fields, got 3" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform"

assert_exit_contains "five fields rejected (extra arg)" 1 "expected 4 fields, got 5" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0 extra-arg"

echo ""
echo "--- Action validation ---"
assert_exit_contains "unknown action rejected" 1 "unknown action" \
  "exec web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Component validation ---"
assert_exit_contains "unknown component rejected" 1 "unknown component" \
  "deploy unknown-svc ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Image allowlist (exact match, not prefix) ---"
assert_exit_contains "suffix injection rejected" 1 "invalid image" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-attacker-repo v1.0.0"

assert_exit_contains "arbitrary image rejected" 1 "invalid image" \
  "deploy web-platform evil-image:latest v1.0.0"

echo ""
echo "--- Tag format validation ---"
assert_exit_contains "latest tag rejected" 1 "invalid tag format" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform latest"

assert_exit_contains "tag without v prefix rejected" 1 "invalid tag format" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform 1.0.0"

assert_exit_contains "tag with extra suffix rejected" 1 "invalid tag format" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0-rc1"

echo ""
echo "--- Adversarial input (shell injection) ---"
assert_exit_contains "command substitution in tag rejected" 1 "invalid tag format" \
  'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform $(whoami)'

assert_exit_contains "semicolon injection in tag rejected" 1 "invalid tag format" \
  'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0;id'

assert_exit_contains "backtick injection in tag rejected" 1 "invalid tag format" \
  'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform `whoami`'

assert_exit_contains "newline injection rejected" 1 "expected 4 fields" \
  $'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0\nwhoami'

assert_exit_contains "pipe injection in tag rejected" 1 "invalid tag format" \
  'deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0|id'

echo ""
echo "--- Docker prune before pull ---"

assert_prune_before_pull() {
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output
  local actual_exit
  output=$(run_deploy_traced "$cmd" 2>&1) && actual_exit=0 || actual_exit=$?

  # Check that DOCKER_TRACE:image appears before DOCKER_TRACE:pull in output
  local prune_line pull_line
  prune_line=$(printf '%s\n' "$output" | { grep -n "DOCKER_TRACE:image" || true; } | sed -n '1p' | cut -d: -f1)
  pull_line=$(printf '%s\n' "$output" | { grep -n "DOCKER_TRACE:pull" || true; } | sed -n '1p' | cut -d: -f1)

  if [[ "$actual_exit" -eq 0 ]] && [[ -n "$prune_line" ]] && [[ -n "$pull_line" ]] && [[ "$prune_line" -lt "$pull_line" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (prune_line=$prune_line pull_line=$pull_line exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_prune_before_pull "web-platform: prune runs before pull" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Disk space pre-flight check ---"

assert_disk_space_rejection() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(export MOCK_DF_LOW=1; run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 1 ]] && printf '%s\n' "$output" | grep -cF "insufficient disk space" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: low disk space rejects deploy"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: low disk space rejects deploy (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_disk_space_rejection

echo ""
echo "--- Canary rollback (web-platform) ---"

assert_canary_trace_order() {
  # Verify canary deploy produces correct Docker trace ordering.
  local description="$1"
  local cmd="$2"
  local expected_order="$3"  # pipe-separated trace markers, e.g., "image|pull|stop|rm|run|stop|rm|run|stop|rm"
  local extra_env="${4:-}"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    eval "$extra_env"
    run_deploy_traced "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # Extract ordered DOCKER_TRACE lines
  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  if [[ "$traces" == "$expected_order" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        expected traces: $expected_order"
    echo "        actual traces:   $traces"
    echo "        exit: $actual_exit"
  fi
}

# Canary success: prune → pull → stop(stale canary) → rm(stale canary) →
#   run(#8743 plugin-mount seed, container-side) → run(canary) →
#   bwrap sandbox check (docker exec) → #12857 cron plugin-mount readiness gate (docker exec into the
#   canary, #13227) → stop(canary) → rm(canary) [#5669 memory-dwell:
#   torn down BEFORE the drain] → stop(old) → rm(old) →
#   ps(ADR-027 single-replica assertion) → run(prod)
# (#5669/ADR-078: the post-success canary teardown was removed — the canary is now
#  torn down before the cron drain gate, so it no longer appears after run(prod).
#  #8743: the seed is ONE `docker run -u 0` — its DOCKER_TRACE:run marker IS
#  visible because the run's stdout carries PLUGIN_SEED_PROBE to journald.)
assert_canary_trace_order "canary success: correct docker trace order" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" \
  "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run"

# Canary failure / rollback: prune → pull → stop(stale) → rm(stale) → run(canary) →
#   logs(canary) → stop(canary) → rm(canary)
# Old container is NOT stopped or removed.
assert_canary_rollback() {
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_CURL_CANARY_FAIL=1
    run_deploy_traced "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # Expected: system|pull|stop|rm|run|run|stop|rm
  # (prune, pull, stale canary cleanup [stop, rm], #8743 seed run, canary run, canary stop, canary rm)
  # Note: docker logs is piped to logger so its trace marker is consumed.
  # Crucially: only 2 stop/rm pairs (stale cleanup + canary cleanup), NOT 3 (no old production stop/rm)
  local expected="image|pull|stop|rm|run|run|stop|rm"

  if [[ "$actual_exit" -eq 1 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        expected traces: $expected (exit 1)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_canary_rollback "canary failure: rollback preserves old container" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

# Layered canary probe set (#3014): /health success alone is not enough — the
# probe must also exercise /login (public route) and /dashboard (auth-required)
# and reject any rendered body containing the error.tsx sentinel string. These
# tests cover the failure modes the legacy /health-only probe missed.
assert_canary_layered_rollback() {
  local description="$1"
  local fail_var="$2"  # e.g., MOCK_CURL_LOGIN_5XX
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export "$fail_var"=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # Expected on rollback (CANARY_HEALTHY=false): no swap to prod.
  # image|pull|stop|rm|run|run|stop|rm — same shape as the existing rollback
  # test plus the #8743 container-side seed run before the canary run.
  local expected="image|pull|stop|rm|run|run|stop|rm"

  if [[ "$actual_exit" -eq 1 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description"
    echo "        expected traces: $expected (exit 1)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_canary_layered_rollback \
  "layered canary: /login 5xx → rollback (no swap)" \
  "MOCK_CURL_LOGIN_5XX"

assert_canary_layered_rollback \
  "layered canary: /dashboard 5xx → rollback (no swap)" \
  "MOCK_CURL_DASH_5XX"

assert_canary_layered_rollback \
  "layered canary: /dashboard renders error.tsx sentinel in body → rollback" \
  "MOCK_CURL_DASH_ERROR_BODY"

assert_canary_layered_rollback \
  "layered canary: /login returns empty body → rollback" \
  "MOCK_CURL_LOGIN_EMPTY"

assert_canary_layered_rollback \
  "layered canary: Layer 3 JWT-claims check fails → rollback" \
  "MOCK_LAYER3_FAIL"

# Wire assert (#9217): the Layer 3 failure output reaches the logger mock on stdin (`$CANARY_LAYER_3_SCRIPT ... 2>&1 | logger -t TAG -p
# user.warning`), so the mock's first-statement drain really ran. ${KNOB:-default}: an exported-empty knob must not compare "" with "".
assert_layer3_logger_stdin() {
  TOTAL=$((TOTAL + 1))
  local d got want="${MOCK_LAYER3_LINE:-canary-bundle-claim-check: simulated bad JWT}"
  d=$(mktemp -d)
  ( export MOCK_LAYER3_FAIL=1 MOCK_LOGGER_STDIN_FILE="$d/logger.stdin"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 ) || true
  got="$(cat "$d/logger.stdin" 2>/dev/null || true)"
  if [[ "$got" == *"$want"* ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: layered canary: the logger mock received the Layer 3 failure output on stdin (drained first)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: layered canary: the logger mock received the Layer 3 failure output on stdin (drained first)"
    echo "        want to contain: $want"
    echo "        got:             $got"
  fi
  rm -rf "$d"
}
assert_layer3_logger_stdin

# Docker pull failure: no canary started
assert_pull_failure() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_PULL_FAIL=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # Should only have prune and pull (which fails), then script exits
  local expected="image|pull"

  if [[ "$actual_exit" -ne 0 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: docker pull failure: no canary started"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: docker pull failure: no canary started"
    echo "        expected traces: $expected (exit != 0)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_pull_failure

# #6396: pull_failure_event carries tags.host_id so a deploy-path `image pull failed` is host-
# attributable from Sentry alone (PR #6395 had to cross-reference the release aggregate JSON to
# pin it to web-2). Assert the wiring at the source, scoped to the pull_failure_event body: the
# payload builder must thread the readonly HOST_ID global (empty-safe) into the tags object.
# Runtime HOST_ID resolution is unit-tested (host-identity.test.ts) and its docker-run injection
# is proven by assert_soleur_host_id above; this guards the ONE remaining seam — host_id reaching
# the pull_failure_event Sentry payload. Body-scoped so an unrelated `host_id` (e.g. the other
# Sentry emits, which do NOT tag host_id) cannot satisfy it vacuously.
assert_pull_failure_host_id() {
  TOTAL=$((TOTAL + 1))
  local body
  body="$(awk '/^pull_failure_event\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  if printf '%s' "$body" | grep -cE -- >/dev/null '--arg h "\$\{HOST_ID:-\}"' \
     && printf '%s' "$body" | grep -cE 'host_id: \$h' >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: pull_failure_event threads --arg h \"\${HOST_ID:-}\" into tags.host_id (#6396)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: pull_failure_event must pass --arg h \"\${HOST_ID:-}\" AND put host_id: \$h in tags (#6396)"
  fi
}

assert_pull_failure_host_id

# Canary crash on start: docker run fails for canary
assert_canary_crash() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_RUN_FAIL_CANARY=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # prune, pull, stale cleanup (stop, rm), #8743 seed run, canary run (fails)
  # → script exits via set -e
  local expected="image|pull|stop|rm|run|run"

  if [[ "$actual_exit" -ne 0 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: canary crash on start: no health check, old untouched"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: canary crash on start: no health check, old untouched"
    echo "        expected traces: $expected (exit != 0)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_canary_crash

# Production start failure after canary success
assert_prod_start_failure() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_RUN_FAIL_PROD=1
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local traces
  traces=$(printf '%s\n' "$output" | grep "^DOCKER_TRACE:" | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//') || true

  # prune, pull, stale cleanup (stop, rm), #8743 seed run, canary run (ok),
  # canary health ok,
  # bwrap sandbox check, #12857 cron plugin-mount readiness exec (#13227),
  # #5669 pre-drain canary teardown (stop, rm), old stop,
  # old rm, ADR-027 ps assertion (empty in this mock mode), prod run (fails),
  # production_start_failed defensive canary teardown (stop, rm)
  local expected="image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run|stop|rm"

  if [[ "$actual_exit" -ne 0 ]] && [[ "$traces" == "$expected" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: production start failure after canary success"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: production start failure after canary success"
    echo "        expected traces: $expected (exit != 0)"
    echo "        actual traces:   $traces (exit $actual_exit)"
  fi
}

assert_prod_start_failure

echo ""
echo "--- #12857: cron plugin-mount canary readiness gate (#13227) ---"
# The gate is the second canary exec in the success trace above. These rows pin what the trace cannot: it runs in the
# CANARY (never the live prod container), checks the manifest, the seed sentinel and a non-writable root and hooks/ (the
# shell approximation of resolveCronPluginRoot()'s invariants), logs PLUGIN_MOUNT_OK on a pass, and on any non-zero check
# refuses promotion with reason canary_plugin_mount_untrusted, tearing down only the canary (the old container untouched).
pm_deploy() {
  # $@ = VAR=value pairs exported for the mocks. Sets PM_RC, PM_REASON, PM_TRACE, PM_EXECS (gate argv lines), PM_LOG (journald),
  # PM_STOPRM (every docker stop/rm argv, in order: the trace records only the verb, this records the container).
  local d; d="$(mktemp -d)"
  local out
  out="$(
    export CI_DEPLOY_STATE="$d/state" MOCK_PLUGIN_MOUNT_LOG="$d/pm.log" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" \
      MOCK_DOCKER_STOPRM_LOG="$d/stoprm.log"
    # shellcheck disable=SC2163 # each kv is a VAR=value pair, exported as such
    for kv in "$@"; do export "$kv"; done
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )" && PM_RC=0 || PM_RC=$?
  PM_REASON="$(jq -r '.reason' "$d/state" 2>/dev/null)"
  PM_TRACE="$(printf '%s\n' "$out" | { grep '^DOCKER_TRACE:' || true; } | sed 's/DOCKER_TRACE://' | tr '\n' '|' | sed 's/|$//')"
  PM_EXECS="$(cat "$d/pm.log" 2>/dev/null || true)"
  PM_LOG="$(cat "$d/logger.txt" 2>/dev/null || true)"
  PM_STOPRM="$(cat "$d/stoprm.log" 2>/dev/null || true)"
  rm -rf "$d"
}
pm_check() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == ok ]]; then PASS=$((PASS + 1)); echo "  PASS: $1"; else FAIL=$((FAIL + 1)); echo "  FAIL: $1 (rc=$PM_RC reason=$PM_REASON trace=$PM_TRACE execs=$(grep -c . <<<"$PM_EXECS") stoprm=${PM_STOPRM//$'\n'/;})"; fi
}

# Stale-canary cleanup, the #8743 seed container's rm -f, then the canary teardown: no stop/rm names the prod container.
PM_STOPRM_CANARY_TWICE="stop soleur-web-platform-canary"$'\n'"rm soleur-web-platform-canary"$'\n'"rm -f soleur-plugin-seed"$'\n'"stop soleur-web-platform-canary"$'\n'"rm soleur-web-platform-canary"
pm_deploy MOCK_PLUGIN_MOUNT_RC=0
_pm_cmd="$(head -n 1 <<<"$PM_EXECS")"
if [[ "$PM_RC" -eq 0 && "$PM_REASON" == ok && "$(grep -c . <<<"$PM_EXECS")" -eq 1 \
   && "$_pm_cmd" == "exec soleur-web-platform-canary /bin/sh -c "* \
   && "$_pm_cmd" == *'R=/app/shared/plugins/soleur;'* \
   && "$_pm_cmd" == *'[ -f "$R/.claude-plugin/plugin.json" ] || exit 11;'* \
   && "$_pm_cmd" == *'[ -f "$R/.seed-complete" ] || exit 12;'* \
   && "$_pm_cmd" == *'if [ -w "$R" ] || [ -w "$R/hooks" ]; then exit 13; fi'* \
   && "$PM_LOG" == *"PLUGIN_MOUNT_OK: cron plugin mount verified in "* \
   && "$PM_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm|stop|rm|ps|run" \
   && "$PM_STOPRM" == "$PM_STOPRM_CANARY_TWICE"$'\n'"stop --time=12 soleur-web-platform"$'\n'"rm soleur-web-platform" ]]; then
  pm_check "PM-1 a passing check: ONE exec into the canary (never prod) checks manifest, seed sentinel and non-writable root/hooks, logs PLUGIN_MOUNT_OK, the deploy promotes" ok
else
  pm_check "PM-1 a passing check: ONE exec into the canary (never prod) checks manifest, seed sentinel and non-writable root/hooks, logs PLUGIN_MOUNT_OK, the deploy promotes" bad
fi
_pm_script="${_pm_cmd#exec soleur-web-platform-canary /bin/sh -c }"
unset _pm_cmd

# Each failing check rolls back: canary torn down (stop, rm), the old container never stopped, no prod run, state reason
# canary_plugin_mount_untrusted, and the DEPLOY_ROLLBACK line names the rc.
for _pm_rc in 11 12 13; do
  pm_deploy "MOCK_PLUGIN_MOUNT_RC=$_pm_rc"
  if [[ "$PM_RC" -eq 1 && "$PM_REASON" == canary_plugin_mount_untrusted \
     && "$PM_TRACE" == "image|pull|stop|rm|run|run|exec|exec|stop|rm" \
     && "$PM_LOG" == *"DEPLOY_ROLLBACK: cron plugin mount unusable in "*" rc=$_pm_rc "* \
     && "$PM_LOG" != *"PLUGIN_MOUNT_OK"* \
     && "$PM_STOPRM" == "$PM_STOPRM_CANARY_TWICE" ]]; then
    pm_check "PM-2 check rc=$_pm_rc: no promotion (canary_plugin_mount_untrusted), canary torn down, old container untouched" ok
  else
    pm_check "PM-2 check rc=$_pm_rc: no promotion (canary_plugin_mount_untrusted), canary torn down, old container untouched" bad
  fi
done
unset _pm_rc

# PM-3: the mock answers the rc, so PM-1/PM-2 only text-match the check script. Run the script PM-1 captured, re-rooted at a
# fixture dir, so each exit code is produced by the check it names. Root can write a mode-555 dir, so the "complete and
# read-only -> 0" fixture is skipped (reported as '-') under uid 0.
_pm_fx="$(mktemp -d)"
_pm_run() { local s="${_pm_script/R=\/app\/shared\/plugins\/soleur;/R=\$1;}"; [[ "$s" != "$_pm_script" ]] || { echo norebase; return; }; sh -c "$s" sh "$1"; echo "$?"; }
mkdir -p "$_pm_fx/m" "$_pm_fx/s/.claude-plugin" "$_pm_fx/w/.claude-plugin" "$_pm_fx/w/hooks" "$_pm_fx/o/.claude-plugin" "$_pm_fx/o/hooks"
touch "$_pm_fx/s/.claude-plugin/plugin.json" "$_pm_fx/w/.claude-plugin/plugin.json" "$_pm_fx/w/.seed-complete" \
  "$_pm_fx/o/.claude-plugin/plugin.json" "$_pm_fx/o/.seed-complete"
chmod 555 "$_pm_fx/o/hooks" "$_pm_fx/o"
_pm_got="$(_pm_run "$_pm_fx/m") $(_pm_run "$_pm_fx/s") $(_pm_run "$_pm_fx/w") $( [[ "$(id -u)" -eq 0 ]] && echo - || _pm_run "$_pm_fx/o")"
_pm_want="11 12 13 $( [[ "$(id -u)" -eq 0 ]] && echo - || echo 0)"
chmod 755 "$_pm_fx/o" "$_pm_fx/o/hooks"; rm -rf "$_pm_fx"
if [[ -n "${_pm_script:-}" && "$_pm_got" == "$_pm_want" ]]; then
  pm_check "PM-3 the captured check script exits 11 (no manifest), 12 (no seed sentinel), 13 (writable), 0 (complete, read-only): got $_pm_got" ok
else
  pm_check "PM-3 the captured check script exits 11 (no manifest), 12 (no seed sentinel), 13 (writable), 0 (complete, read-only): got '$_pm_got' want '$_pm_want'" bad
fi
unset _pm_fx _pm_got _pm_want _pm_script PM_STOPRM_CANARY_TWICE
unset -f _pm_run

echo ""
echo "--- #8743: container-side plugin-mount seed ---"
# #8743 (fchmodat2 EPERM on a foreign-uid mount tree): the seed is ONE
# container-side `docker run --rm --name soleur-plugin-seed -u 0 --entrypoint /bin/sh -v <mount>:/plugin-mount`
# that probes, clears, `cp -a`s and writes .seed-complete INSIDE the image —
# replacing the host-side `docker create` + `docker cp` + `docker rm` whose
# deploy-uid untar could not touch a root/1001-owned tree. These rows pin the
# argv shape (root user, pinned interpreter, the mount binding, SEED_TAG env),
# the probe-before-mutate order, the absence of every remnant of the old
# three-call form, and the unchanged plugin_seed_copy_failed abort contract.

assert_seed_run_argv() {
  TOTAL=$((TOTAL + 1))
  local d output actual_exit argv
  d=$(mktemp -d)
  output=$(
    export MOCK_SEED_ARGV_LOG="$d/seed-argv"
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?
  argv="$(cat "$d/seed-argv" 2>/dev/null || true)"
  rm -rf "$d"
  if [[ "$actual_exit" -eq 0 && "$(printf '%s\n' "$argv" | wc -l)" -eq 1 ]] \
     && grep -qF 'run --rm --name soleur-plugin-seed -u 0 --entrypoint /bin/sh -v ' <<<"$argv" \
     && grep -qF ':/plugin-mount -e SEED_TAG=v1.0.0 ' <<<"$argv" \
     && grep -qF '@sha256:' <<<"$argv" \
     && grep -qF ' -c ' <<<"$argv" \
     && grep -qF 'PLUGIN_SEED_PROBE' <<<"$argv" \
     && grep -qF 'find "$DST" -mindepth 1 -delete' <<<"$argv" \
     && grep -qF 'cp -a /opt/soleur/plugin/. "$DST"/' <<<"$argv" \
     && grep -qF '.seed-complete' <<<"$argv"; then
    PASS=$((PASS + 1))
    echo "  PASS: seed is one container-side docker run: --rm --name soleur-plugin-seed -u 0 --entrypoint /bin/sh, -v <mount>:/plugin-mount, -e SEED_TAG, verified-digest ref, probe→clear→cp -a→sentinel argv (#8743)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: seed docker run argv wrong (exit=$actual_exit)"
    echo "        argv: $argv"
  fi
}
assert_seed_run_argv

# The probe must precede the mutation inside the -c script — an in-surface
# discriminator emitted into journald (→ Better Stack) BEFORE the tree is
# touched, because web-2's true mount ownership cannot be read off-box.
assert_seed_probe_order() {
  TOTAL=$((TOTAL + 1))
  local probe_before
  # The -c script is one physical line (the docker-run-tuple census cannot
  # tokenize a quote spanning continuation lines), so order is pinned
  # INTRA-line: PLUGIN_SEED_PROBE must appear before the find -delete on it.
  probe_before=$(grep -cE 'PLUGIN_SEED_PROBE dst_owner=.*find "\$DST" -mindepth 1 -delete' "$DEPLOY_SCRIPT" || true)
  if [[ "$probe_before" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: PLUGIN_SEED_PROBE emits before the find -delete inside the seed container script"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: PLUGIN_SEED_PROBE must precede the find -delete in the seed -c line (matches=$probe_before)"
  fi
}
assert_seed_probe_order

# No remnant of the old host-side extract survives in the deploy path — the
# `docker cp`/`docker create` on soleur-plugin-seed and the host-side
# .seed-complete write are all gone (cloud-init.yml keeps its own root seed;
# that file is out of scope here).
assert_no_host_side_seed() {
  TOTAL=$((TOTAL + 1))
  local body
  body=$(grep -vE '^[[:space:]]*#' "$DEPLOY_SCRIPT" || true)
  if ! grep -qF 'docker cp soleur-plugin-seed' <<<"$body" \
     && ! grep -qF 'docker create --name soleur-plugin-seed' <<<"$body" \
     && ! grep -qF 'find "$PLUGIN_MOUNT_DIR" -mindepth 1 -delete' <<<"$body" \
     && ! grep -qF '"$PLUGIN_MOUNT_DIR/.seed-complete"' <<<"$body"; then
    PASS=$((PASS + 1))
    echo "  PASS: no host-side docker cp/create/-delete/.seed-complete remnant survives on soleur-plugin-seed (#8743)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: a host-side seed remnant survives in ci-deploy.sh"
  fi
}
assert_no_host_side_seed

# Failure path: a seed run that exits non-zero aborts the deploy with the SAME
# reason the docker cp failure used — plugin_seed_copy_failed — and the canary
# never runs.
assert_seed_failure_aborts() {
  TOTAL=$((TOTAL + 1))
  local d output actual_exit reason exitc
  d=$(mktemp -d)
  output=$(
    export MOCK_DOCKER_SEED_RUN_FAIL=1
    export CI_DEPLOY_STATE="$d/ci-deploy.state"
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?
  read_state_reason_and_exit "$d/ci-deploy.state" reason exitc
  local seed_seen canary_after=0
  seed_seen=$(printf '%s\n' "$output" | grep -c '^DOCKER_TRACE:run$' || true)
  rm -rf "$d"
  # exit 1, reason=plugin_seed_copy_failed, and exactly the ONE seed run marker
  # (the canary `run` must never appear after the abort).
  if [[ "$actual_exit" -ne 0 && "$reason" == "plugin_seed_copy_failed" && "$exitc" == "1" && "$seed_seen" == "1" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: seed run failure aborts with plugin_seed_copy_failed and never reaches the canary (#8743)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: seed failure path (exit=$actual_exit reason=$reason state_exit=$exitc seed_runs=$seed_seen)"
    echo "        output: $output"
  fi
}
assert_seed_failure_aborts

# Shape guard (review finding, #8743): the seed's `find -delete` runs as
# container root on the bind source, so an env-derived PLUGIN_MOUNT_DIR that is
# not /mnt/data/.../plugins/soleur must be REFUSED — marker on stderr,
# reason=plugin_seed_mount_unsafe, and no seed docker run issued at all. The
# row CANNOT ride run_deploy/run_deploy_traced: both overwrite PLUGIN_MOUNT_DIR
# with their own mktemp path, so the unsafe value has to be set inside a
# bespoke subshell (and the guard re-armed — this file exports
# PLUGIN_MOUNT_DIR_ALLOW_UNSAFE=1 for the tmpdir redirects everywhere else).
assert_seed_mount_unsafe() {
  TOTAL=$((TOTAL + 1))
  local d output actual_exit reason exitc seed_seen
  d=$(mktemp -d)
  output=$(
    MOCK_DIR=$(mktemp -d)
    trap 'rm -rf "$MOCK_DIR"' EXIT
    create_base_mocks "$MOCK_DIR"
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    export MOCK_SEED_ARGV_LOG="$d/seed-argv"
    export CI_DEPLOY_STATE="$d/ci-deploy.state" CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export PLUGIN_MOUNT_DIR="$d/evil-mount" PLUGIN_MOUNT_DIR_ALLOW_UNSAFE=0
    export DOPPLER_TOKEN="dp.st.prd.mock-token"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    MOCK_DOCKER_MODE=trace bash "$DEPLOY_SCRIPT" 2>&1
  ) && actual_exit=0 || actual_exit=$?
  read_state_reason_and_exit "$d/ci-deploy.state" reason exitc
  seed_seen="$(wc -l < "$d/seed-argv" 2>/dev/null || echo 0)"
  rm -rf "$d"
  if [[ "$actual_exit" -ne 0 && "$reason" == "plugin_seed_mount_unsafe" && "$exitc" == "1" \
     && "$seed_seen" == "0" ]] \
     && grep -qF 'PLUGIN_SEED_MOUNT_UNSAFE' <<<"$output"; then
    PASS=$((PASS + 1))
    echo "  PASS: unsafe PLUGIN_MOUNT_DIR refuses the seed with plugin_seed_mount_unsafe before any docker run (#8743)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: mount guard (exit=$actual_exit reason=$reason state_exit=$exitc seed_runs=$seed_seen)"
    echo "        output: $output"
  fi
}
assert_seed_mount_unsafe

echo ""
echo "--- #8743 Phase 2: write_state persists fanout_peers ---"
# The peers map on /hooks/deploy-status (cat-deploy-state.sh peers_json) reads
# `fanout_peers` off this state file, so write_state must persist the EFFECTIVE
# fan-out set: SOLEUR_DEPLOY_PEERS minus self, blank entries stripped — the same
# filter fan_out_to_peers applies. A deploy-peer-received run carries no
# SOLEUR_DEPLOY_PEERS, so the key must be ABSENT there (the merge stays inert —
# no recursion). The 202 arm in the curl mock makes the peer-accept leg reach
# `ok` rather than `ok_peer_fanout_degraded`.

FPEERS_DIR="$(mktemp -d)"
jq -n '[{id:"deploy-peer","trigger-rule":{match:{type:"payload-hmac-sha256",secret:"fixture-fanout-secret",parameter:{source:"header",name:"X-Signature-256"}}}}]' \
  > "$FPEERS_DIR/hooks.json"

# $4 (optional): the deploy-status .reason the run must also leave. #14081 PR 2a: a missing CA fixture makes the fan-out
# fail its precheck, which yields ok_peer_fanout_degraded with fanout_peers STILL written, so a fanout_peers-only check
# would pass silently on that regression.
assert_fanout_peers_state() {
  local description="$1" peers_val="$2" want="$3" want_reason="${4:-}"
  TOTAL=$((TOTAL + 1))
  local d out rc
  d=$(mktemp -d)
  out=$(
    export SOLEUR_DEPLOY_PEERS="$peers_val" SOLEUR_HOOKS_JSON="$FPEERS_DIR/hooks.json" \
      CI_DEPLOY_STATE="$d/state"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1
  ) && rc=0 || rc=$?
  local got absent got_reason
  got="$(jq -r '.fanout_peers // "<absent>"' "$d/state" 2>/dev/null || echo "<absent>")"
  got_reason="$(jq -r '.reason // "<absent>"' "$d/state" 2>/dev/null || echo "<absent>")"
  rm -rf "$d"
  if [[ -n "$want_reason" && "$got_reason" != "$want_reason" ]]; then
    FAIL=$((FAIL + 1)); echo "  FAIL: $description (want reason='$want_reason', got '$got_reason'; fanout_peers='$got')"
  elif [[ "$want" == "<absent>" ]]; then
    absent=0; [[ "$got" == "<absent>" ]] && absent=1
    if [[ "$absent" == "1" ]]; then
      PASS=$((PASS + 1)); echo "  PASS: $description"
    else
      FAIL=$((FAIL + 1)); echo "  FAIL: $description (fanout_peers should be ABSENT, got '$got')"
    fi
  elif [[ "$got" == "$want" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: $description (want fanout_peers='$want', got '$got')"
  fi
}

assert_fanout_peers_state \
  "fanout_peers persisted for a fan-out deploy (reason ok on a 202 accept)" \
  "10.9.9.9" "10.9.9.9" "ok"
assert_fanout_peers_state \
  "fanout_peers drops self (127.0.0.1) and blank entries" \
  "127.0.0.1, 10.9.9.9,," "10.9.9.9"
assert_fanout_peers_state \
  "fanout_peers ABSENT on a no-peers run (the deploy-peer-received shape)" \
  "" "<absent>"
assert_fanout_peers_state \
  "fanout_peers ABSENT when every peer filtered to self" \
  "127.0.0.1" "<absent>"

# Self-filter parity pin (review finding): write_state's comment claims the
# self-IP filter is "THE SAME ONE fan_out_to_peers applies" — pin that claim
# mechanically. The probe pipeline must be byte-identical in both functions
# (exactly 2 occurrences), and each loop's member-test must use the same
# `*" <ip> "*` containment shape (one per function — `$peer` in
# fan_out_to_peers, `$_fp` in write_state).
assert_self_filter_parity() {
  TOTAL=$((TOTAL + 1))
  local probes member_tests
  probes=$(grep -cF "ip -4 -o addr show 2>/dev/null | awk '{print \$4}' | cut -d/ -f1 | tr '\n' ' '" "$DEPLOY_SCRIPT" || true)
  member_tests=$(printf '%s\n' "$(grep -oE '\*"[[:space:]]\$[a-z_]+[[:space:]]"\*' "$DEPLOY_SCRIPT" | sort -u | tr '\n' ' ')" )
  if [[ "$probes" == "2" && "$member_tests" == *'$peer '* && "$member_tests" == *'$_fp '* ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: write_state self-IP filter is shape-identical to fan_out_to_peers' (probe ×2, *\" <var> \"* member test in each)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: self-IP filter drift (probes=$probes member_tests=[$member_tests]) — write_state's comment claims parity with fan_out_to_peers"
  fi
}
assert_self_filter_parity
rm -rf "$FPEERS_DIR"

# Flock rejects concurrent deploy
assert_flock_rejection() {
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_FLOCK_CONTENDED=1
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 1 ]] && printf '%s\n' "$output" | grep -cF "another deploy in progress" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: flock rejects concurrent deploy"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: flock rejects concurrent deploy (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_flock_rejection

echo ""
echo "--- Doppler hardening (resolve_env_file) ---"

# #8036 1c: the "Doppler CLI not installed" and "DOPPLER_TOKEN not set" arms of
# `resolve_env_file` are STRUCTURALLY UNREACHABLE THROUGH A FULL DEPLOY, and both rows that
# drove them are re-pointed here rather than left asserting an outcome that can no longer occur.
#
# WHY: resolve_env_file runs AFTER the pull. With zot the only registry, and its URL and
# credential both read from Doppler, a host with no Doppler CLI (or no DOPPLER_TOKEN) cannot
# activate the gate, and there is no GHCR fallback to carry it further — so the deploy ends at
# `image_pull_failed` before resolve_env_file is entered. The new terminal behaviour, INCLUDING
# that the Doppler-shaped cause is still named, is asserted behaviourally by
# `_assert_doppler_pull_terminal` in the state-reason block below.
#
# WHAT SURVIVES HERE is the property those two rows were really protecting and which no
# behavioural row can now reach: the arms are still FAIL-CLOSED. A future edit that made either
# of them fall back to a local `.env` would be invisible to every other test in this file, and
# that fallback is the actual hazard (`no fallback to /mnt/data/.env`, asserted just below,
# covers the same class from the other side). This is a source-level guard, stated as one:
# it pins that the messages and their `exit 1`s are still there, not that they still fire.
assert_doppler_arms_still_failclosed() {
  TOTAL=$((TOTAL + 1))
  local body bad=""
  body="$(awk '/^resolve_env_file\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  [[ -n "$body" ]] || bad="${bad} resolve_env_file-not-found"
  printf '%s' "$body" | grep -cF 'Doppler CLI not installed' >/dev/null || bad="${bad} missing-cli-message"
  printf '%s' "$body" | grep -cF 'DOPPLER_TOKEN environment variable not set' >/dev/null || bad="${bad} missing-token-message"
  # Fail-closed: neither arm may reach a local env file. Anchored on the redirect/source shapes,
  # not on the bare word ".env", which the surrounding rationale comments also contain.
  printf '%s' "$body" | grep -cE '(^|[^#]*)(\. |source )[^|]*\.env' >/dev/null && bad="${bad} sources-a-local-env"
  if [[ -z "$bad" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: resolve_env_file's doppler-absent and token-absent arms are present and fail-closed (source guard; unreachable through a full deploy since #8036 1c)"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: resolve_env_file doppler arms:${bad}"
  fi
}

assert_doppler_arms_still_failclosed

# Test: Doppler download fails -> exit with error (no .env fallback)
assert_doppler_download_fails() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(
    export MOCK_DOPPLER_DOWNLOAD_FAIL=1
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 1 ]] && printf '%s\n' "$output" | grep -cF "Failed to download secrets from Doppler:" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: doppler download failure exits with error"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: doppler download failure exits with error (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_doppler_download_fails

# Test: Doppler download fails -> error message includes actual Doppler error
assert_doppler_error_logged() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(
    export MOCK_DOPPLER_DOWNLOAD_FAIL=1
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 1 ]] && printf '%s\n' "$output" | grep -cF "read-only file system" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: doppler error message included in output"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: doppler error message included in output (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_doppler_error_logged

# Test: No fallback to /mnt/data/.env in any failure case
assert_no_env_fallback() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  # With Doppler missing, the old code would fall back to /mnt/data/.env
  # The new code must never reference /mnt/data/.env
  output=$(
    export MOCK_DOPPLER_MISSING=1
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if ! printf '%s\n' "$output" | grep -cF "/mnt/data/.env" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: no fallback to /mnt/data/.env"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: no fallback to /mnt/data/.env (output references .env)"
    echo "        output: $output"
  fi
}

assert_no_env_fallback

# Test: Doppler works -> deploy succeeds
assert_doppler_success() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 0 ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: doppler success deploys successfully"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: doppler success deploys successfully (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_doppler_success

# --- #5933 Item 4: image signature verify (ENFORCE default since #6129; WARN override) ---
# WARN mode (explicit IMAGE_VERIFY_MODE=warn override) must NEVER block a healthy deploy on a verify failure —
# these two pass IDENTICALLY with or without the gate, so the ENFORCE test below
# is what proves the gate is actually load-bearing (WARN and ENFORCE diverge on
# the SAME MOCK_COSIGN_VERIFY_FAIL input).
assert_verify_warn_does_not_block() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_VERIFY_FAIL=1; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?
  if [[ "$actual_exit" -eq 0 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: WARN cosign verify FAIL does not block the deploy (#5933 Item 4)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: WARN cosign verify FAIL blocked the deploy (exit=$actual_exit)"; echo "        output: $output"
  fi
}
assert_verify_warn_does_not_block

assert_inspect_warn_does_not_block() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit
  output=$(export IMAGE_VERIFY_MODE=warn MOCK_INSPECT_NO_DIGEST=1; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?
  if [[ "$actual_exit" -eq 0 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: WARN inspect_failed (no RepoDigest) does not block the deploy (#5933 Item 4)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: WARN inspect_failed blocked the deploy (exit=$actual_exit)"; echo "        output: $output"
  fi
}
assert_inspect_warn_does_not_block

# ENFORCE mode MUST block the SAME verify failure (proves the gate is load-bearing,
# not vacuous) and keep the old container live via final_write_state 1.
assert_verify_enforce_blocks() {
  TOTAL=$((TOTAL + 1))
  local output actual_exit sf reason exitc
  sf=$(mktemp)
  output=$(export IMAGE_VERIFY_MODE=enforce MOCK_COSIGN_VERIFY_FAIL=1 CI_DEPLOY_STATE="$sf"; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?
  read_state_reason_and_exit "$sf" reason exitc
  rm -f "$sf"
  if [[ "$actual_exit" -ne 0 && "$reason" == "cosign_verify_failed" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: ENFORCE cosign verify FAIL blocks the deploy (reason=$reason — gate is load-bearing)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: ENFORCE verify fail did not block as expected (exit=$actual_exit reason=$reason)"; echo "        output: $output"
  fi
}
assert_verify_enforce_blocks

# #6129: ENFORCE is the DEFAULT (no IMAGE_VERIFY_MODE set), a transient verifier-image pull failure
# is retried ONCE and the deploy proceeds, a persistent one blocks after exactly 2 attempts, a
# cosign-side failure is never retried, and an unknown mode value fails CLOSED.
assert_verify_6129() {
  local label="$1" envs="$2" want_ok="$3" want_attempts="$4" want_reason="$5"
  TOTAL=$((TOTAL + 1))
  local output actual_exit sf af reason exitc attempts
  sf=$(mktemp); af=$(mktemp)
  output=$(unset IMAGE_VERIFY_MODE; eval "export $envs"; export MOCK_COSIGN_ATTEMPTS_FILE="$af" CI_DEPLOY_STATE="$sf"; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1) && actual_exit=0 || actual_exit=$?
  read_state_reason_and_exit "$sf" reason exitc
  attempts="$(wc -l < "$af" | tr -d ' ')"
  rm -f "$sf" "$af"
  if { [[ "$want_ok" == 1 && "$actual_exit" -eq 0 ]] || [[ "$want_ok" == 0 && "$actual_exit" -ne 0 && "$reason" == "$want_reason" ]]; } \
     && [[ "$attempts" == "$want_attempts" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: #6129 $label (exit=$actual_exit attempts=$attempts${reason:+ reason=$reason})"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: #6129 $label (exit=$actual_exit attempts=$attempts reason=$reason; want ok=$want_ok attempts=$want_attempts)"; echo "        output: $output"
  fi
}
assert_verify_6129 "default mode blocks a signature failure, no retry" "MOCK_COSIGN_VERIFY_FAIL=1" 0 1 cosign_verify_failed
assert_verify_6129 "transient verifier pull failure retried once, deploy proceeds" "MOCK_COSIGN_PULL_FAIL=once" 1 2 ""
assert_verify_6129 "persistent verifier pull failure blocks after 2 attempts" "MOCK_COSIGN_PULL_FAIL=always" 0 2 cosign_verify_failed
assert_verify_6129 "unknown mode value (ENFORCE) fails closed" "IMAGE_VERIFY_MODE=ENFORCE MOCK_COSIGN_VERIFY_FAIL=1" 0 1 cosign_verify_failed

# --- #6005 Design B′: cosign invocation shape + SENTRY-before-verify ordering -----
# The verify `docker run` MUST run `--network host` (host-egress .sig fetch, ADR-087),
# mount the deploy docker config :ro (private-pull auth) and the pinned trusted root
# :ro, and pass `--offline --trusted-root` (offline verify). SENTRY_* MUST already be
# in the script env at verify time (the Phase-3 early Doppler fetch ran first → the
# WARN telemetry is not dark, which is the whole point of this ENFORCE-prep issue).
assert_bprime_cosign_invocation() {
  TOTAL=$((TOTAL + 1))
  local argsfile args sentry ok=1
  argsfile=$(mktemp)
  ( export MOCK_COSIGN_ARGS_FILE="$argsfile"; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 ) || true
  args=$(grep '^COSIGN_VERIFY_ARGS:' "$argsfile" 2>/dev/null | head -1) || true
  sentry=$(grep '^SENTRY_AT_VERIFY:' "$argsfile" 2>/dev/null | head -1) || true
  rm -f "$argsfile"
  [[ -n "$args" ]] || ok=0
  printf '%s' "$args" | grep -cF -- >/dev/null '--network host' || ok=0
  # T-1a-2 (#8036 P2): the :ro mount is the DEPLOY config specifically — the anonymous CLI config
  # the verifier-image pull now uses must never replace the credential the in-container .sig
  # fetch authenticates with. (#8037: mounted where DOCKER_CONFIG points, never /root/.docker —
  # see T-8037-1 below for why.)
  printf '%s' "$args" | grep -cF -- >/dev/null "-v $DEPLOY_DOCKER_CONFIG_DIR/config.json:/cosign-docker/config.json:ro" || ok=0
  printf '%s' "$args" | grep -cE -- >/dev/null '-v [^ ]+:/etc/cosign/trusted_root\.json:ro' || ok=0
  printf '%s' "$args" | grep -cF -- >/dev/null '--offline' || ok=0
  printf '%s' "$args" | grep -cF -- >/dev/null '--trusted-root=/etc/cosign/trusted_root.json' || ok=0
  # SENTRY_* set at verify time (not the UNSET sentinel) — telemetry not dark.
  [[ -n "$sentry" && "$sentry" != "SENTRY_AT_VERIFY:UNSET" ]] || ok=0
  if [[ "$ok" == "1" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: B′ cosign run (--network host + config/trusted-root :ro mounts + --offline --trusted-root) and SENTRY set before verify (#6005)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: B′ cosign invocation/ordering (#6005)"; echo "        args: $args"; echo "        sentry: $sentry"
  fi
}
assert_bprime_cosign_invocation

# T-8037-1: the in-container .sig fetch must actually READ the mounted credential. The pinned
# cosign image runs as uid 65532 (home /home/nonroot) with no HOME/DOCKER_CONFIG set, so a mount
# at /root/.docker/config.json is never consulted (measured: a bogus credsStore there is ignored,
# the same file at /home/nonroot/.docker is read), and the fetch goes out anonymous — zot 401,
# `result=verify_failed` on the first post-#8456 deploy. And `docker login` writes the file 0600
# as the deploy user, so uid 65532 cannot read it even at the right path (measured: `permission
# denied`). The property, asserted on the ARGV rather than one spelling of it:
#   (a) the container runs as the invoking uid:gid — the owner of the 0600 file;
#   (b) DOCKER_CONFIG is set, exactly once, and a :ro mount of the deploy config lands at
#       "$DOCKER_CONFIG/config.json" — derived from the argv, so the two cannot drift apart;
#   (c) nothing is mounted under /root/.docker, there is exactly one user flag in EITHER form
#       (-u / --user; a second would supersede the first), exactly one DOCKER_CONFIG env in any
#       form (-e / --env / --env=), and no --env-file (which could re-point it invisibly).
assert_cosign_reads_mounted_config() {
  TOTAL=$((TOTAL + 1))
  local argsfile args dc n_user n_dc ok=1 why=""
  argsfile=$(mktemp)
  ( export MOCK_COSIGN_ARGS_FILE="$argsfile"; run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" >/dev/null 2>&1 ) || true
  args=$(grep '^COSIGN_VERIFY_ARGS:' "$argsfile" 2>/dev/null | head -1) || true
  rm -f "$argsfile"
  [[ -n "$args" ]] || { ok=0; why="no verify argv captured"; }
  n_user=$( { printf '%s' "$args" | grep -oE -- '(^| )(-u|--user)( |=)' || true; } | wc -l | tr -d ' ')
  [[ "$n_user" == "1" ]] || { ok=0; why="$why; --user count=$n_user"; }
  [[ " $args " == *" --user $(id -u):$(id -g) "* ]] || { ok=0; why="$why; --user is not the invoking uid:gid"; }
  n_dc=$( { printf '%s' "$args" | grep -oE -- '(^| )(-e|--env)( |=)DOCKER_CONFIG=' || true; } | wc -l | tr -d ' ')
  [[ "$n_dc" == "1" ]] || { ok=0; why="$why; -e DOCKER_CONFIG count=$n_dc"; }
  dc=$(printf '%s' "$args" | sed -n 's/.*-e DOCKER_CONFIG=\([^ ]*\).*/\1/p')
  [[ "$dc" == /* ]] || { ok=0; why="$why; DOCKER_CONFIG not absolute ($dc)"; }
  [[ " $args " == *" -v $DEPLOY_DOCKER_CONFIG_DIR/config.json:$dc/config.json:ro "* ]] \
    || { ok=0; why="$why; deploy config not mounted at \$DOCKER_CONFIG/config.json"; }
  [[ "$args" != *"/root/.docker"* ]] || { ok=0; why="$why; a /root/.docker mount survives"; }
  [[ " $args " != *" --env-file"* ]] || { ok=0; why="$why; an --env-file could re-point DOCKER_CONFIG unseen"; }
  if [[ "$ok" == "1" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-8037-1 cosign runs as the config owner and DOCKER_CONFIG points at the mounted deploy config (#8037)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-8037-1 cosign would not read the mounted credential:${why}"; echo "        args: $args"
  fi
}
assert_cosign_reads_mounted_config

# --- #8036 1a: the cosign VERIFIER-IMAGE pull is anonymous -------------------------------------
# The docker CLI resolves the implicit `$COSIGN_IMAGE` pull's credentials from its own
# DOCKER_CONFIG. A dead ghcr.io inline auth in the deploy config turned the pull of a PUBLIC image
# into a 401 (cosign_absent on every deploy). ci-deploy.sh now hands the verify run an isolated
# anonymous `{"auths":{},"credHelpers":{"ghcr.io":""}}` config + `env -u DOCKER_AUTH_CONFIG`; the deploy config stays on the :ro mount.
# Every canary below is synthesized (cq-test-fixtures-synthesized-only).
COSIGN_ANON_CANARY="canary-ghcr-auth-5d2b"

# run_cosign_anon_capture <workdir> [extra]: one full deploy with a PRIVATE deploy config dir
# ($workdir/deploy-cfg, seeded by the caller) and both the cosign argv recorder and the journald
# sink captured. $2 is eval'd inside the subshell (arms the failure seams). Writes the deploy rc
# to $workdir/rc; never aborts the suite.
run_cosign_anon_capture() {
  local d="$1" extra="${2:-}" rc=0
  assert_fixture_dir "$d"
  : > "$d/cosign.args"; : > "$d/logger.txt"
  ( export DEPLOY_DOCKER_CONFIG_DIR="$d/deploy-cfg" MOCK_COSIGN_ARGS_FILE="$d/cosign.args" \
      MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" MOCK_COSIGN_CANARY="$COSIGN_ANON_CANARY"
    eval "$extra"
    run_deploy_doppler "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" ) >"$d/out.txt" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}
# seed_canary_deploy_cfg <workdir>: a deploy config holding an inline ghcr.io canary auth.
seed_canary_deploy_cfg() {
  mkdir -p "$1/deploy-cfg"
  # #8036 1c: the canary is keyed on the ZOT registry, not on ghcr.io. It used to be a ghcr.io
  # auth, and `sweep_stale_registry_auth` now DELETES exactly that key on every deploy — so by
  # verify time the fixture had scrubbed itself and T-1a-3's positive control ("the canary IS in
  # the deploy config, so its absence from the pull's view is a measurement") was false. The
  # property under test is registry-agnostic: NO credential from the mounted deploy config may be
  # visible to the anonymous verifier-image pull. Keying it on the credential that actually
  # persists post-1c makes the control true again and tests the live case rather than a retired
  # one. (The ghcr.io half of the hazard is still covered: the DOCKER_AUTH_CONFIG canary the
  # caller exports alongside this one is a ghcr.io auth and must also be invisible.)
  printf '{"auths":{"10.0.1.30:5000":{"auth":"%s"}}}\n' "$COSIGN_ANON_CANARY" > "$1/deploy-cfg/config.json"
}
# _anon_field <argsfile> <key>: the value of one `ANON_CFG_AT_VERIFY` key (empty if absent).
_anon_field() {
  grep '^ANON_CFG_AT_VERIFY:' "$1" 2>/dev/null | sed -n '1p' | tr ' :' '\n\n' | sed -n "s/^$2=//p" | sed -n '1p'
}

# T-1a-1 (P1) + T-1a-3 (the canary is not visible to the pull) — one deploy, two assertions.
T1A_DIR="$(mktemp -d)"
seed_canary_deploy_cfg "$T1A_DIR"
run_cosign_anon_capture "$T1A_DIR" "export DOCKER_AUTH_CONFIG='{\"auths\":{\"ghcr.io\":{\"auth\":\"$COSIGN_ANON_CANARY\"}}}'"
T1A_DC="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$T1A_DIR/cosign.args" | sed -n '1p')"
TOTAL=$((TOTAL + 1))
if [[ -n "$T1A_DC" && "$T1A_DC" != "UNSET" && "$T1A_DC" == /* \
      && "$T1A_DC" != "$T1A_DIR/deploy-cfg" && "${T1A_DC%/}" != "$T1A_DIR/deploy-cfg" \
      && "$(_anon_field "$T1A_DIR/cosign.args" isdir)" == "1" \
      && "$(_anon_field "$T1A_DIR/cosign.args" has_config_json)" == "1" \
      && "$(_anon_field "$T1A_DIR/cosign.args" config_is_anon)" == "1" \
      && "$(_anon_field "$T1A_DIR/cosign.args" auth_config_env)" == "unset" \
      && "$(cat "$T1A_DIR/rc")" == "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-1 verify run gets an absolute, existing, non-deploy DOCKER_CONFIG holding exactly the anonymous config with DOCKER_AUTH_CONFIG unset (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-1 anonymous verifier config (#8036 1a) rc=$(cat "$T1A_DIR/rc")"
  sed 's/^/        /' "$T1A_DIR/cosign.args"
fi
TOTAL=$((TOTAL + 1))
# Positive control on the SAME run: the canary IS in the deploy config (the :ro mount source), so
# its absence from what the pull can read is a measurement, not an unarmed fixture.
if grep -qF "$COSIGN_ANON_CANARY" "$T1A_DIR/deploy-cfg/config.json" \
   && grep -qx 'CANARY_VISIBLE_AT_VERIFY:0' "$T1A_DIR/cosign.args"; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-3 neither the deploy-config ghcr.io canary nor a DOCKER_AUTH_CONFIG canary is visible to the verifier-image pull (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-3 a credential canary is visible to the verifier-image pull (#8036 1a)"
  sed 's/^/        /' "$T1A_DIR/cosign.args"
fi
rm -rf "$T1A_DIR"

# H2 (Guard 2 must-PASS): a deploy config holding ONLY a zot auths entry (no ghcr.io key) — the
# verify still sees the empty anonymous config, not some narrower "ghcr-only" rewrite of it.
T1A_DIR="$(mktemp -d)"
mkdir -p "$T1A_DIR/deploy-cfg"
printf '{"auths":{"10.0.1.30:5000":{"auth":"%s"}}}\n' "$COSIGN_ANON_CANARY" > "$T1A_DIR/deploy-cfg/config.json"
run_cosign_anon_capture "$T1A_DIR" ""
TOTAL=$((TOTAL + 1))
if [[ "$(_anon_field "$T1A_DIR/cosign.args" config_is_anon)" == "1" ]] \
   && grep -qx 'CANARY_VISIBLE_AT_VERIFY:0' "$T1A_DIR/cosign.args" \
   && [[ "$(cat "$T1A_DIR/rc")" == "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: H2 zot-only deploy config: the verify still sees the empty anonymous config (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: H2 zot-only deploy config (#8036 1a)"; sed 's/^/        /' "$T1A_DIR/cosign.args"
fi
rm -rf "$T1A_DIR"

# T-1a-4: the anonymous dir is removed after BOTH the verify-ok and the verify-fail arms. The
# recorded path is the one the mock saw at verify time, so this is the dir actually used.
assert_anon_dir_removed() {
  local label="$1" extra="$2" want_rc="${3:-0}" d dc
  TOTAL=$((TOTAL + 1))
  d="$(mktemp -d)"
  seed_canary_deploy_cfg "$d"
  run_cosign_anon_capture "$d" "$extra"
  dc="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$d/cosign.args" | sed -n '1p')"
  if [[ -n "$dc" && "$dc" == /* && "$dc" != "$d/deploy-cfg" && ! -e "$dc" \
        && -f "$d/deploy-cfg/config.json" && "$(cat "$d/rc")" == "$want_rc" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: T-1a-4 anonymous verifier config dir removed after the $label arm; deploy config untouched (#8036 1a)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-4 anonymous dir after the $label arm (dc=$dc exists=$([[ -e "$dc" ]] && echo y || echo n) rc=$(cat "$d/rc"))"
  fi
  rm -rf "$d"
}
assert_anon_dir_removed "verify-ok" ""
assert_anon_dir_removed "verify-fail" "export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_VERIFY_FAIL=1"
# #6129: ENFORCE is the default, so its verify-fail arm (deploy exits 1) must clean up too.
assert_anon_dir_removed "verify-fail (enforce default)" "export MOCK_COSIGN_VERIFY_FAIL=1" 1

# T-1a-5a: the primary `mktemp -d` fails (the named seam, NOT a mktemp stub — ci-deploy.sh calls
# mktemp ~20 times). The fallback dir is recreated (a PRE-SEEDED one holding a real-looking auth is
# wiped), is not $DOCKER_CONFIG, holds exactly the anonymous config, and is removed afterwards. No
# fail-open line: the fallback succeeded.
T1A_DIR="$(mktemp -d)"
seed_canary_deploy_cfg "$T1A_DIR"
mkdir -p "$T1A_DIR/deploy-cfg/anon-cosign"
printf '{"auths":{"ghcr.io":{"auth":"%s"}}}\n' "$COSIGN_ANON_CANARY" > "$T1A_DIR/deploy-cfg/anon-cosign/config.json"
run_cosign_anon_capture "$T1A_DIR" "export SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=1"
T1A_DC="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$T1A_DIR/cosign.args" | sed -n '1p')"
TOTAL=$((TOTAL + 1))
if [[ "$T1A_DC" == "$T1A_DIR/deploy-cfg/anon-cosign" \
      && "$(_anon_field "$T1A_DIR/cosign.args" config_is_anon)" == "1" \
      && "$(_anon_field "$T1A_DIR/cosign.args" auth_config_env)" == "unset" ]] \
   && grep -qx 'CANARY_VISIBLE_AT_VERIFY:0' "$T1A_DIR/cosign.args" \
   && ! grep -qF 'anon_config=unavailable' "$T1A_DIR/logger.txt" \
   && [[ ! -e "$T1A_DIR/deploy-cfg/anon-cosign" && -f "$T1A_DIR/deploy-cfg/config.json" && "$(cat "$T1A_DIR/rc")" == "0" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-5 mktemp failure → fallback dir recreated (pre-seeded auth wiped), not \$DOCKER_CONFIG, anonymous config, removed after (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-5 fallback dir (dc=$T1A_DC rc=$(cat "$T1A_DIR/rc"))"; sed 's/^/        /' "$T1A_DIR/cosign.args"
fi
rm -rf "$T1A_DIR"

# T-1a-5b: the fallback ALSO fails → the content check cannot pass → a LOGGED fail-open to today's
# behaviour: `IMAGE_VERIFY_PREP: anon_config=unavailable` reaches journald, the verify still runs
# (against the deploy config, as before #8036), and the deploy completes.
T1A_DIR="$(mktemp -d)"
seed_canary_deploy_cfg "$T1A_DIR"
run_cosign_anon_capture "$T1A_DIR" "export SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=all"
T1A_DC="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$T1A_DIR/cosign.args" | sed -n '1p')"
TOTAL=$((TOTAL + 1))
if grep -qF 'IMAGE_VERIFY_PREP: anon_config=unavailable' "$T1A_DIR/logger.txt" \
   && [[ "$T1A_DC" == "$T1A_DIR/deploy-cfg" && -f "$T1A_DIR/deploy-cfg/config.json" && "$(cat "$T1A_DIR/rc")" == "0" ]] \
   && ! grep -qF 'anon_config=unavailable' "$T1A_DIR/out.txt"; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-5 content check fails → logged fail-open (anon_config=unavailable via logger only), verify still runs, deploy exits 0 (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-5 fail-open (dc=$T1A_DC rc=$(cat "$T1A_DIR/rc"))"; sed 's/^/        /' "$T1A_DIR/logger.txt" | grep -F IMAGE_VERIFY || true
fi
rm -rf "$T1A_DIR"

# T-1a-5c: the CONTENT check, driven on its own. The fallback dir is a real, absolute, non-symlink
# directory that cannot be wiped or rewritten (0555, so the recreate fails) and still holds a
# credential. Every structural check passes; only the byte comparison stands between the canary
# and the verifier-image pull. As root, DAC override lets the wipe succeed, so the row is skipped.
if [[ "$(id -u)" -ne 0 ]]; then
  T1A_DIR="$(mktemp -d)"
  seed_canary_deploy_cfg "$T1A_DIR"
  mkdir -p "$T1A_DIR/deploy-cfg/anon-cosign"
  printf '{"auths":{"ghcr.io":{"auth":"%s"}}}\n' "$COSIGN_ANON_CANARY" > "$T1A_DIR/deploy-cfg/anon-cosign/config.json"
  chmod 555 "$T1A_DIR/deploy-cfg/anon-cosign"
  run_cosign_anon_capture "$T1A_DIR" "export SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=1"
  T1A_DC="$(sed -n 's/^DOCKER_CONFIG_AT_VERIFY://p' "$T1A_DIR/cosign.args" | sed -n '1p')"
  TOTAL=$((TOTAL + 1))
  if [[ -d "$T1A_DIR/deploy-cfg/anon-cosign" && "$T1A_DC" == "$T1A_DIR/deploy-cfg" && "$(cat "$T1A_DIR/rc")" == "0" ]] \
     && grep -qF 'IMAGE_VERIFY_PREP: anon_config=unavailable' "$T1A_DIR/logger.txt"; then
    PASS=$((PASS + 1)); echo "  PASS: T-1a-5c a valid dir with the WRONG content is refused (logged unavailable), never handed to the pull (#8036 1a)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-5c wrong-content anon dir (dc=$T1A_DC rc=$(cat "$T1A_DIR/rc"))"
  fi
  chmod -R u+rwx "$T1A_DIR" 2>/dev/null || true
  rm -rf "$T1A_DIR"
else
  echo "  SKIP: T-1a-5c a valid dir with the wrong content (running as root, which can rewrite it)"
  CI_DEPLOY_ROOT_SKIPS=$((CI_DEPLOY_ROOT_SKIPS + 1))
fi

# T-1a-7: the verify `docker run` is the ONE $COSIGN_IMAGE site, and it carries `--quiet` (the cold
# pull's "Unable to find image" line must not reach the stderr classifier) and closes FD 200 (#5062).
T1A7_JOINED="$(awk '/^[[:space:]]*#/ { next } { line = buf $0 } /\\[[:space:]]*$/ { sub(/\\[[:space:]]*$/, "", line); buf = line " "; next } { print line; buf = "" }' "$DEPLOY_SCRIPT" \
  | grep -F '"${verify_env[@]}" docker run ' || true)"
TOTAL=$((TOTAL + 1))
if [[ "$(printf '%s\n' "$T1A7_JOINED" | grep -c .)" == "1" \
      && "$T1A7_JOINED" == *'docker run --rm --network host --quiet '* \
      && "$T1A7_JOINED" == *' >/dev/null 2>"$err" 200>&-; then'* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-7 the one verify docker run carries --quiet and closes FD 200 (#8036 1a, #5062)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-7 verify docker run: --quiet / 200>&- missing, or not exactly one site"
fi
unset T1A7_JOINED

# T-1a-6: verify_image_signature runs inside VERIFIED_REF="$(…)", so its stdout IS the ref the
# deploy runs. Executed (not grepped): the function is extracted and called under the production
# `set -euo pipefail`, against the same docker/logger mocks, on every arm — ok, verify-fail (WARN),
# fallback dir, fail-open. Each capture must be EXACTLY the repo digest: any new stdout line
# anywhere in the new code corrupts it.
T1A6_DIR="$(mktemp -d)"
mkdir -p "$T1A6_DIR/bin" "$T1A6_DIR/deploy-cfg"
create_docker_mock "$T1A6_DIR/bin"
create_mock_logger "$T1A6_DIR/bin"
{
  awk '/^_cosign_anon_cleanup\(\) \{/,/^\}/' "$DEPLOY_SCRIPT"
  awk '/^verify_image_signature\(\) \{/,/^\}/' "$DEPLOY_SCRIPT"
} > "$T1A6_DIR/fn.sh"
cat > "$T1A6_DIR/harness.sh" <<'HARNESS'
set -euo pipefail
LOG_TAG="ci-deploy"; IMAGE_VERIFY_MODE="warn"; ZOT_REGISTRY_URL=""
COSIGN_IMAGE="gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870"
COSIGN_TRUSTED_ROOT_HOST="/nonexistent/trusted_root.json"
COSIGN_IDENTITY_REGEXP='^x$'; COSIGN_OIDC_ISSUER='https://issuer.invalid'
COSIGN_WORKFLOW_REF='refs/heads/main'; COSIGN_WORKFLOW_REPOSITORIES=('jikig-ai/soleur' 'soleur-ai/soleur')
DEPLOY_DOCKER_CONFIG_DIR="$T1A6_DIR/deploy-cfg"; export DOCKER_CONFIG="$DEPLOY_DOCKER_CONFIG_DIR"
GHCR_DOCKER_CONFIG="$DOCKER_CONFIG/config.json"
cosign_verify_event() { :; }
# shellcheck source=/dev/null
. "$T1A6_DIR/fn.sh"
# #8609: the production call site's capture form — rc 3 is the WARN fail-open (runnable, NOT
# verified), which the caller must be able to tell from rc 0 without aborting under set -e.
vrc=0
ref="$(verify_image_signature "ghcr.io/jikig-ai/soleur-web-platform:v1.0.0")" || vrc=$?
printf '%s' "$ref" > "$T1A6_DIR/ref"
printf '%s' "$vrc" > "$T1A6_DIR/vrc"
HARNESS
T1A6_WANT="ghcr.io/jikig-ai/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
T1A6_BAD=""
for _arm in "ok|0|" "verify-fail|3|MOCK_COSIGN_VERIFY_FAIL=1" "fallback|0|SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=1" "fail-open|0|SOLEUR_COSIGN_ANON_DIR_FORCE_FAIL=all"; do
  _name="${_arm%%|*}"; _env="${_arm#*|}"; _wvrc="${_env%%|*}"; _env="${_env#*|}"
  rm -f "$T1A6_DIR/ref" "$T1A6_DIR/vrc"
  _hrc=0
  # shellcheck disable=SC2086  # _env is one NAME=value word (or empty) by construction above
  env ${_env:+"$_env"} T1A6_DIR="$T1A6_DIR" PATH="$T1A6_DIR/bin:$TEST_PATH_BASE" \
    bash "$T1A6_DIR/harness.sh" >/dev/null 2>&1 || _hrc=$?
  _got="$(cat "$T1A6_DIR/ref" 2>/dev/null || true)"
  _gvrc="$(cat "$T1A6_DIR/vrc" 2>/dev/null || true)"
  if [[ "$_hrc" -ne 0 || "$_got" != "$T1A6_WANT" || "$_gvrc" != "$_wvrc" ]]; then T1A6_BAD="${T1A6_BAD} ${_name}(rc=${_hrc} verify_rc=${_gvrc} want=${_wvrc} ref=[${_got}])"; fi
done
TOTAL=$((TOTAL + 1))
if [[ -z "$T1A6_BAD" && -s "$T1A6_DIR/fn.sh" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: T-1a-6 VERIFIED_REF is exactly the repo digest on the ok / verify-fail / fallback / fail-open arms — no new stdout (#8036 1a); verify-fail alone returns 3 (#8609)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: T-1a-6 VERIFIED_REF corrupted or harness aborted:${T1A6_BAD}"
fi
rm -rf "$T1A6_DIR"
unset _arm _name _env _hrc _got

# Guard 2 — set identity: every docker invocation in ci-deploy.sh that names $COSIGN_IMAGE is
# the ONE verify run, and it carries the anonymous-config env prefix. Continuation lines are
# JOINED first (the image sits on a continuation line of the `docker run`), whole-line comments
# and the `readonly COSIGN_IMAGE=` declaration are excluded, and the remaining references are
# counted. A second pull/run site added later is a second member and fails here until it is
# routed through the same prefix. The one sanctioned exception, the fail-open, must be LOGGED.
G2_JOINED="$(awk '
  /^[[:space:]]*#/ { next }
  { line = buf $0 }
  /\\[[:space:]]*$/ { sub(/\\[[:space:]]*$/, "", line); buf = line " "; next }
  { print line; buf = "" }
' "$DEPLOY_SCRIPT")"
G2_REFS="$(printf '%s\n' "$G2_JOINED" | grep -E '\$\{?COSIGN_IMAGE\}?' | grep -vE '^[[:space:]]*readonly[[:space:]]+COSIGN_IMAGE=' || true)"
G2_N="$(printf '%s' "$G2_REFS" | grep -c . || true)"
TOTAL=$((TOTAL + 1))
# Glob matches, not `printf | grep -q`: under pipefail an early-exiting `grep -q` SIGPIPEs the
# printf of this multi-KB string and the row flakes RED (observed once while writing it).
if [[ "$G2_N" == "1" \
      && "$G2_REFS" == *'"${verify_env[@]}" docker run --rm --network host'* \
      && "$G2_JOINED" == *'verify_env+=("DOCKER_CONFIG=$anon_dir")'* \
      && "$G2_JOINED" == *'logger -t "$LOG_TAG" "IMAGE_VERIFY_PREP: anon_config=unavailable'* ]]; then
  PASS=$((PASS + 1)); echo "  PASS: Guard 2 set identity: exactly one \$COSIGN_IMAGE docker site, carrying the anonymous-config prefix; fail-open is logged (#8036 1a)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: Guard 2 set identity: $G2_N \$COSIGN_IMAGE site(s), or the prefix / logged fail-open is missing (#8036 1a)"
  printf '%s\n' "$G2_REFS" | cut -c1-160 | sed 's/^/        /'
fi
unset G2_JOINED G2_REFS G2_N

# ADR-087 rejects widening the shared container egress allowlist — ghcr.io reach is
# confined to the ephemeral host-net verifier. Guard against a regression that adds
# ghcr.io back into cron-egress-allowlist.txt.
assert_no_ghcr_allowlist_widening() {
  TOTAL=$((TOTAL + 1))
  local allowlist
  allowlist="$(dirname "$DEPLOY_SCRIPT")/cron-egress-allowlist.txt"
  if [[ -f "$allowlist" ]] && grep -qiE '(^|[^a-z0-9.-])ghcr\.io' "$allowlist"; then
    FAIL=$((FAIL + 1)); echo "  FAIL: ghcr.io must NOT be in cron-egress-allowlist.txt (ADR-087 host-net design) (#6005)"
  else
    PASS=$((PASS + 1)); echo "  PASS: ghcr.io absent from cron-egress-allowlist.txt (ADR-087 — no container allowlist widening) (#6005)"
  fi
}
assert_no_ghcr_allowlist_widening

# AC (#6129): the default is ENFORCE, flipped after the #6122 zot soak passed. warn is an
# explicit override only; a revert to a warn default must red here.
TOTAL=$((TOTAL + 1))
if grep -qE '^IMAGE_VERIFY_MODE="\$\{IMAGE_VERIFY_MODE:-enforce\}"' "$DEPLOY_SCRIPT" \
   && grep -qE '^case "\$IMAGE_VERIFY_MODE" in enforce\|warn\) ;; \*\) IMAGE_VERIFY_MODE=enforce ;; esac$' "$DEPLOY_SCRIPT"; then
  PASS=$((PASS + 1)); echo "  PASS: IMAGE_VERIFY_MODE default is 'enforce' and an unknown value fails closed (#6129)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: IMAGE_VERIFY_MODE default must be 'enforce' (#6129)"
fi

echo ""
echo "--- AppArmor profile on docker run ---"

assert_apparmor_profile() {
  # Verify that docker run commands include --security-opt apparmor=soleur-bwrap
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    run_deploy "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # Check that all DOCKER_RUN_ARGS lines contain apparmor=soleur-bwrap
  local run_lines
  run_lines=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -v ':/plugin-mount' || true)

  if [[ -z "$run_lines" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_RUN_ARGS lines found)"
    echo "        output: $output"
    return
  fi

  local all_have_apparmor=true
  while IFS= read -r line; do
    if ! printf '%s\n' "$line" | grep -cF "apparmor=soleur-bwrap" >/dev/null; then
      all_have_apparmor=false
      break
    fi
  done <<< "$run_lines"

  if [[ "$all_have_apparmor" == "true" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (docker run missing --security-opt apparmor=soleur-bwrap)"
    echo "        docker run lines:"
    printf '%s\n' "$run_lines" | head -5
  fi
}

assert_apparmor_profile "web-platform: docker run has apparmor=soleur-bwrap" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
