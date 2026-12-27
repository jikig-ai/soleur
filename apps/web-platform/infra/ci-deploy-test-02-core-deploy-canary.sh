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

# Helper: run deploy with Doppler-specific environment controls.
# MOCK_DOPPLER_MISSING=1  -> doppler binary not in PATH
# MOCK_DOPPLER_TOKEN=""   -> DOPPLER_TOKEN unset
# MOCK_DOPPLER_FAIL=1     -> doppler secrets download fails
run_deploy_doppler() {
  local cmd="${1:-}"
  (
    export SSH_ORIGINAL_COMMAND="$cmd"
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
    create_base_mocks "$MOCK_DIR"

    # Effective tool PATH: mocks first, then standard system dirs.
    local effective_path="$MOCK_DIR:$TEST_PATH_BASE"

    # Override: doppler mock with MOCK_DOPPLER_MISSING/MOCK_DOPPLER_FAIL support
    if [[ "${MOCK_DOPPLER_MISSING:-}" == "1" ]]; then
      rm -f "$MOCK_DIR/doppler"
      # ci-deploy.sh gates on `command -v doppler`. Removing the MOCK_DIR mock is
      # NOT enough on hosts that ALSO ship a system-wide doppler in a TEST_PATH_BASE
      # dir (e.g. /usr/bin/doppler on many dev boxes — NOT the CI runner): it leaks
      # past the removed mock, the real binary runs against the fake token, and the
      # "not installed" branch is never exercised (false FAIL, local-only). When we
      # detect such a leak, mirror the base dirs into a farm WITHOUT doppler so the
      # negative path is reachable everywhere. No-op on CI (no system doppler).
      if PATH="$TEST_PATH_BASE" command -v doppler >/dev/null 2>&1; then
        local _farm="$MOCK_DIR/nodoppler-bin"; mkdir -p "$_farm"
        local _d _f _b _oldifs="$IFS"; IFS=:
        for _d in $TEST_PATH_BASE; do
          [[ -d "$_d" ]] || continue
          for _f in "$_d"/*; do
            _b="${_f##*/}"
            [[ "$_b" == doppler ]] && continue
            [[ -e "$_farm/$_b" ]] || ln -s "$_f" "$_farm/$_b" 2>/dev/null || true
          done
        done
        IFS="$_oldifs"
        effective_path="$MOCK_DIR:$_farm"
      fi
    elif [[ "${MOCK_DOPPLER_DOWNLOAD_FAIL:-}" == "1" ]]; then
      # #8036 1c: fail ONLY `secrets download`, leaving `secrets get` working.
      #
      # MOCK_DOPPLER_FAIL below replaces the whole binary, so it also kills `secrets get` — and
      # after 1c that means the zot gate cannot read its URL or credential, ZOT_ACTIVE stays 0,
      # and with no GHCR fallback the deploy dies at the PULL. `resolve_env_file` is then never
      # reached and its three fail-closed error messages become untestable through a full deploy.
      # This mode keeps the gate working so the rows that are ABOUT resolve_env_file still drive
      # the code they name. The stderr text is unchanged, so the message assertions are untouched.
      cat > "$MOCK_DIR/doppler" << 'MOCK'
#!/bin/bash
if [[ "${1:-}" == "secrets" && "${2:-}" == "download" ]]; then
  echo "Doppler Error: mkdir /home/deploy/.doppler: read-only file system" >&2
  exit 1
fi
if [[ "${1:-}" == "secrets" && "${2:-}" == "get" ]]; then
  [[ -n "${MOCK_DOPPLER_GET_LOG:-}" ]] && printf '%s\n' "${3:-}" >> "$MOCK_DOPPLER_GET_LOG"
  case "${3:-}" in
    ZOT_REGISTRY_URL) echo "10.0.1.30:5000" ;;
    *) echo "mock-${3}" ;;
  esac
  exit 0
fi
exit 0
MOCK
      chmod +x "$MOCK_DIR/doppler"
    elif [[ "${MOCK_DOPPLER_FAIL:-}" == "1" ]]; then
      cat > "$MOCK_DIR/doppler" << 'MOCK'
#!/bin/bash
echo "Doppler Error: mkdir /home/deploy/.doppler: read-only file system" >&2
exit 1
MOCK
      chmod +x "$MOCK_DIR/doppler"
    fi

    # Set DOPPLER_TOKEN unless explicitly empty
    if [[ "${MOCK_DOPPLER_TOKEN_UNSET:-}" != "1" ]]; then
      export DOPPLER_TOKEN="dp.st.prd.mock-token"
    else
      unset DOPPLER_TOKEN
    fi

    # MOCK_DIR mocks win over system tools; for MOCK_DOPPLER_MISSING on a host with
    # a system doppler, effective_path is a doppler-free farm (see above).
    export PATH="$effective_path"
    bash "$DEPLOY_SCRIPT" 2>&1
  )
}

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

# The canonical fixture-dir assertion, byte-equal to the definition in
# plugins/soleur/test/test-helpers.sh (copied, not sourced: that file also defines counters this
# suite owns itself). plugins/soleur/test/fixture-dir-operand-assert.test.sh compares every copy
# against that one — edit there, then re-sync here. The #8036 capture helpers below write into a
# caller-supplied dir and call it first, so a relative or empty workdir aborts instead of writing.
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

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

echo ""
echo "--- Inngest link on docker run (#10136, Guard 1: the resolver chokepoint) ---"

# Default path (flag absent): BOTH app starts carry the resolver's http value, the CA env and the read-only CA volume, and the
# resolver wrote the placeholder + link env under the scratch dir. The unit suite (inngest-link-resolver.test.sh) owns the
# flag/CA/self-gate matrix; these rows prove the WIRING into the real deploy flow.
TOTAL=$((TOTAL + 1))
IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace"; rm -f "$INNGEST_LINK_DIR"/inngest-*; rmdir "$INNGEST_LINK_DIR" 2>/dev/null || true; run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
IL_RUNS=$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)
IL_OK=1
[[ "$IL_RUNS" -eq 2 ]] || IL_OK=0
[[ "$(printf '%s\n' "$IL_OUT" | grep '^DOCKER_RUN_ARGS:' | grep -cF -- '-e INNGEST_BASE_URL=http://10.0.1.40:8288')" -eq 2 ]] || IL_OK=0
[[ "$(printf '%s\n' "$IL_OUT" | grep '^DOCKER_RUN_ARGS:' | grep -cF -- '-e NODE_EXTRA_CA_CERTS=/etc/soleur/inngest-ca.pem')" -eq 2 ]] || IL_OK=0
[[ "$(printf '%s\n' "$IL_OUT" | grep '^DOCKER_RUN_ARGS:' | grep -cF -- '-v /mnt/data/inngest-link/inngest-ca.pem:/etc/soleur/inngest-ca.pem:ro')" -eq 2 ]] || IL_OK=0
[[ -f "$INNGEST_LINK_DIR/inngest-ca.pem" && ! -s "$INNGEST_LINK_DIR/inngest-ca.pem" ]] || IL_OK=0
[[ "$(cat "$INNGEST_LINK_DIR/inngest-link.env" 2>/dev/null)" == $'INNGEST_LINK_URL=http://10.0.1.40:8288\nINNGEST_LINK_SCHEME=http\nINNGEST_LINK_CACERT=' ]] || IL_OK=0
if [[ "$IL_OK" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: flag absent: canary + prod get INNGEST_BASE_URL=http://10.0.1.40:8288, NODE_EXTRA_CA_CERTS and the :ro CA volume; placeholder + http link env written"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: flag absent wiring (rc=$IL_RC runs=$IL_RUNS)"; printf '%s\n' "$IL_OUT" | grep -E 'DOCKER_RUN_ARGS|INNGEST_LINK|DEPLOY_ABORT' | head -6
fi

# Flag on, the CA secret unusable (the mock serves a non-PEM value): the deploy FAILS before any container is touched - no
# `docker run`, no stop of the serving container, no http downgrade - and the reason names the resolver.
TOTAL=$((TOTAL + 1))
IL_DIR=$(mktemp -d)
printf 'DOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nINNGEST_LINK_TLS=1\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n' > "$IL_DIR/prd.env"
IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_GAK_PRD_BODY="$IL_DIR/prd.env" CI_DEPLOY_STATE="$IL_DIR/state.json"; run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
IL_OK=1
[[ "$IL_RC" -ne 0 ]] || IL_OK=0
[[ "$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)" -eq 0 ]] || IL_OK=0
[[ "$(jq -r '.reason' "$IL_DIR/state.json" 2>/dev/null)" == inngest_link_ca_invalid ]] || IL_OK=0
if [[ "$IL_OK" -eq 1 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: flag on + unusable CA: exit non-zero, reason=inngest_link_ca_invalid, no docker run (the old container keeps serving)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: flag on + unusable CA (rc=$IL_RC reason=$(jq -r '.reason' "$IL_DIR/state.json" 2>/dev/null))"; printf '%s\n' "$IL_OUT" | grep -E 'DOCKER_|DEPLOY_ABORT|INNGEST_LINK' | head -6
fi

# A snapshot bound to another project (a mis-bound token) fails the deploy instead of reading "flag absent".
TOTAL=$((TOTAL + 1))
printf 'DOPPLER_PROJECT=soleur-inngest\nDOPPLER_CONFIG=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n' > "$IL_DIR/prd.env"
IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_GAK_PRD_BODY="$IL_DIR/prd.env" CI_DEPLOY_STATE="$IL_DIR/state2.json"; run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
if [[ "$IL_RC" -ne 0 && "$(jq -r '.reason' "$IL_DIR/state2.json" 2>/dev/null)" == inngest_link_scope_mismatch && "$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)" -eq 0 ]]; then
  PASS=$((PASS + 1)); echo "  PASS: a snapshot bound to another Doppler project fails the deploy (reason=inngest_link_scope_mismatch), no docker run"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: scope guard wiring (rc=$IL_RC reason=$(jq -r '.reason' "$IL_DIR/state2.json" 2>/dev/null))"
fi
rm -rf "$IL_DIR"

# --- the flag-ON path and the new trust-anchor ordering through the REAL deploy flow (resolver + canary layer 5 + both docker runs) ---
# A throwaway CA:FALSE certificate with the real profile (synthesized here, never committed; cq-test-fixtures-synthesized-only).
IL_DIR=$(mktemp -d)
IL_CERT_OK=0
if command -v openssl >/dev/null 2>&1 \
   && openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$IL_DIR/k.pem" -out "$IL_DIR/good.pem" -days 30 -subj /CN=il-test \
        -addext subjectAltName=IP:10.0.1.40 -addext basicConstraints=critical,CA:FALSE -addext extendedKeyUsage=serverAuth >/dev/null 2>&1 \
   && printf 'keyUsage=keyCertSign\n' > "$IL_DIR/kcs.ext" \
   && openssl req -new -key "$IL_DIR/k.pem" -out "$IL_DIR/kcs.csr" -subj /CN=il-kcs >/dev/null 2>&1 \
   && openssl x509 -req -in "$IL_DIR/kcs.csr" -signkey "$IL_DIR/k.pem" -out "$IL_DIR/kcs.pem" -days 30 -extfile "$IL_DIR/kcs.ext" >/dev/null 2>&1; then
  IL_CERT_OK=1
fi
IL_GOOD_B64="$(base64 -w0 < "$IL_DIR/good.pem" 2>/dev/null)"
IL_KCS_B64="$(base64 -w0 < "$IL_DIR/kcs.pem" 2>/dev/null)"
IL_GOOD_FP="$(openssl x509 -in "$IL_DIR/good.pem" -noout -fingerprint -sha256 2>/dev/null)"

# il_deploy <label> <flag line or ''> <ca b64 or ''> [extra KEY=VALUE env for the deploy subshell...]
# Sets IL_OUT, IL_RC, IL_RUNLOG (the docker run lines), IL_LOG (logger capture), IL_STATE (state json path).
il_deploy() {
  local label="$1" flag="$2" ca="$3"; shift 3
  rm -rf "$INNGEST_LINK_DIR"
  if [[ -n "${IL_PRESEED_CA:-}" ]]; then mkdir -p "$INNGEST_LINK_DIR"; cp "$IL_PRESEED_CA" "$INNGEST_LINK_DIR/inngest-ca.pem"; fi
  IL_STATE="$IL_DIR/$label.state"; IL_RUNLOG="$IL_DIR/$label.runs"; IL_LOG="$IL_DIR/$label.log"
  : > "$IL_RUNLOG"; : > "$IL_LOG"; rm -f "$IL_RUNLOG".eff* "$IL_RUNLOG".inspect
  {
    printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n'
    [[ -n "$flag" ]] && printf '%s\n' "$flag"
    [[ -n "$ca" ]] && printf 'INNGEST_TLS_CA=%s\n' "$ca"
    # IL_SNAP_EXTRA: extra snapshot lines (newline-separated), e.g. a pinned INNGEST_BASE_URL the Doppler config carries
    [[ -n "${IL_SNAP_EXTRA:-}" ]] && printf '%s\n' "$IL_SNAP_EXTRA"
  } > "$IL_DIR/$label.env"
  IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_CANARY=1 MOCK_IL_RUN_LOG="$IL_RUNLOG" MOCK_GAK_PRD_BODY="$IL_DIR/$label.env" \
      CI_DEPLOY_STATE="$IL_STATE" MOCK_LOGGER_CAPTURE_FILE="$IL_LOG" "$@"
      run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
}
il_runs() { grep -c '^' "$IL_RUNLOG" || true; }
il_url_clean() { # <expected url>: every docker run line has EXACTLY ONE INNGEST_BASE_URL, equal to <expected>, and no other scheme survived
  local n; n="$(il_runs)"
  [[ "$n" -ge 1 ]] || return 1
  [[ "$(grep -c -- "-e INNGEST_BASE_URL=$1 " "$IL_RUNLOG")" -eq "$n" ]] || return 1
  [[ "$(grep -o -- 'INNGEST_BASE_URL=' "$IL_RUNLOG" | wc -l | tr -d ' ')" -eq "$n" ]] || return 1
}
# il_effective_clean <url> <ca path>: every run in the log (canary and prod) carries, in its EFFECTIVE env (<log>.eff<N>: the env-file
# lines plus the -e pairs, as Docker keeps them), exactly one INNGEST_BASE_URL= equal to <url> and exactly one NODE_EXTRA_CA_CERTS=
# equal to <ca path>. il_url_clean reads the -e flags only; this is the view `docker inspect` reports.
il_effective_clean() {
  local n i f; n="$(il_runs)"
  [[ "$n" -ge 1 ]] || return 1
  for ((i = 1; i <= n; i++)); do
    f="$IL_RUNLOG.eff$i"
    [[ -r "$f" ]] || return 1
    [[ "$(grep -c '^INNGEST_BASE_URL=' "$f")" -eq 1 && "$(grep -cxF "INNGEST_BASE_URL=$1" "$f")" -eq 1 ]] || return 1
    [[ "$(grep -c '^NODE_EXTRA_CA_CERTS=' "$f")" -eq 1 && "$(grep -cxF "NODE_EXTRA_CA_CERTS=$2" "$f")" -eq 1 ]] || return 1
  done
}

TOTAL=$((TOTAL + 1))
if [[ "$IL_CERT_OK" -ne 1 ]]; then
  FAIL=$((FAIL + 1)); echo "  FAIL: IL flag-on rows need openssl to synthesize the throwaway certificates"
else
  il_deploy on "INNGEST_LINK_TLS=1" "$IL_GOOD_B64"
  IL_OK=1
  [[ "$IL_RC" -eq 0 ]] || IL_OK=0
  [[ "$(il_runs)" -eq 2 ]] || IL_OK=0
  il_url_clean "https://10.0.1.40:8443" || IL_OK=0
  grep -qF 'http://10.0.1.40:8288' "$IL_RUNLOG" && IL_OK=0
  grep -qF 'class=canary_ok' "$IL_LOG" || IL_OK=0
  grep -qF 'class=resolved level=info state=https_flag scheme=https' "$IL_LOG" || IL_OK=0
  [[ "$(cat "$INNGEST_LINK_DIR/inngest-link.env" 2>/dev/null)" == "INNGEST_LINK_URL=https://10.0.1.40:8443"$'\n'"INNGEST_LINK_SCHEME=https"$'\n'"INNGEST_LINK_CACERT=$INNGEST_LINK_DIR/inngest-ca.pem" ]] || IL_OK=0
  [[ "$(openssl x509 -in "$INNGEST_LINK_DIR/inngest-ca.pem" -noout -fingerprint -sha256 2>/dev/null)" == "$IL_GOOD_FP" ]] || IL_OK=0
  [[ "$(cat "$INNGEST_LINK_DIR/last-scheme" 2>/dev/null)" == https ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + valid CA: canary AND prod run with INNGEST_BASE_URL=https://10.0.1.40:8443 exactly once (not clobbered), canary layer 5 passed, CA installed, last-scheme=https"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: flag-on happy path (rc=$IL_RC runs=$(il_runs))"; grep -o -- '-e INNGEST_BASE_URL=[^ ]*' "$IL_RUNLOG" | head -4; grep -E 'INNGEST_LINK|DEPLOY_ABORT' "$IL_LOG" | head -6
  fi

  # the canary result is HONOURED: a negative control that is accepted (a container trusting everything) ends the deploy before the swap
  TOTAL=$((TOTAL + 1))
  il_deploy neg "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_IL_NEG=inngest_link_canary_neg=accepted
  IL_OK=1
  [[ "$IL_RC" -ne 0 ]] || IL_OK=0
  [[ "$(il_runs)" -eq 1 ]] || IL_OK=0   # the canary only: no production container was started
  grep -qF 'class=canary_failed level=error check=negative_control cause=accepted' "$IL_LOG" || IL_OK=0
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == canary_inngest_link_failed ]] || IL_OK=0
  [[ ! -e "$INNGEST_LINK_DIR/last-scheme" ]] || IL_OK=0   # the scheme is recorded only after the production container started
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + negative control accepted: deploy fails (reason=canary_inngest_link_failed), only the canary was started, last-scheme not recorded, event carries check=negative_control cause=accepted"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: canary result not honoured (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"
  fi

  TOTAL=$((TOTAL + 1))
  il_deploy pos "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" "MOCK_IL_POS=inngest_link_canary health=fail:ECONNREFUSED events=ok send=ok registry=ok"
  IL_OK=1
  [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 1 ]] || IL_OK=0
  grep -qF 'class=canary_failed level=error check=health cause=ECONNREFUSED' "$IL_LOG" || IL_OK=0
  # a failing in-container check keeps the generic reason; only the inspect check carries canary_inngest_link_inspect_failed
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == canary_inngest_link_failed ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + a failing in-container check: deploy fails before the swap, the event names check=health cause=ECONNREFUSED"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: failing positive check not honoured (rc=$IL_RC runs=$(il_runs))"
  fi

  # --- #10934: the self-gate failure event names the stage the LAST attempt reached (phase=, tcp=, tls=, verify=) ---
  # End to end through the real deploy flow with the unified curl mock answering from the shared measured profile table. req_reset is
  # the incident signature (rc 56, TLS completed and verified, no HTTP status): the gate fails (3 attempts), nothing is started, the
  # reason stays the constant token, and the ONE event line is exactly the anchored grammar with phase=request tcp=3 tls=3 verify=0.
  TOTAL=$((TOTAL + 1))
  rm -f "$CURL_W_SENTINEL"
  il_deploy sg-reset "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_IL_SELFGATE_PROFILE=req_reset
  IL_SG_LINE="$(grep -F 'class=selfgate_failed' "$IL_LOG" | sed -E 's/^-t [^ ]+ //' || true)"
  IL_OK=1
  [[ "$IL_RC" -ne 0 ]] || IL_OK=0
  [[ "$(il_runs)" -eq 0 ]] || IL_OK=0   # no container of any kind was started
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == inngest_link_selfgate_failed ]] || IL_OK=0
  [[ "$(printf '%s\n' "$IL_SG_LINE" | grep -c '^')" -eq 1 ]] || IL_OK=0
  [[ "$IL_SG_LINE" == 'INNGEST_LINK: class=selfgate_failed level=error rc=56 http=000 attempts=3 phase=request tcp=3 tls=3 verify=0' ]] || IL_OK=0
  # CTO R2: the stage is ALSO a closed-enum key of the deploy state (the run-log reason stays the constant token above)
  [[ "$(jq -r '.inngest_link_selfgate_phase' "$IL_STATE" 2>/dev/null)" == request ]] || IL_OK=0
  [[ ! -e "$CURL_W_SENTINEL" ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + the incident signature (TLS verified, rc 56): deploy fails (reason=inngest_link_selfgate_failed), no docker run, the event reads phase=request tcp=3 tls=3 verify=0, and the deploy state carries inngest_link_selfgate_phase=request"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: self-gate failure event (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null) state_phase=$(jq -r '.inngest_link_selfgate_phase' "$IL_STATE" 2>/dev/null)) line=[$IL_SG_LINE] sentinel=$(head -n1 "$CURL_W_SENTINEL" 2>/dev/null)"
  fi

  # a healthy listener whose -w line is SHORT (rc 0, code 200, the later fields missing) still passes the gate: the verdict is decided
  # from the exit code and the first token before any other field is looked at
  TOTAL=$((TOTAL + 1))
  rm -f "$CURL_W_SENTINEL"
  il_deploy sg-short "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_IL_SELFGATE_PROFILE=raw_short3@0
  IL_OK=1
  [[ "$IL_RC" -eq 0 ]] || IL_OK=0
  [[ "$(il_runs)" -eq 2 ]] || IL_OK=0   # the canary and the production container were started: the gate passed
  il_url_clean "https://10.0.1.40:8443" || IL_OK=0
  grep -qF 'class=selfgate_failed' "$IL_LOG" && IL_OK=0
  # a passing gate leaves no phase key in the deploy state (ABSENT, the cat-deploy-state convention)
  [[ "$(jq 'has("inngest_link_selfgate_phase")' "$IL_STATE" 2>/dev/null)" == false ]] || IL_OK=0
  [[ ! -e "$CURL_W_SENTINEL" ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + a healthy listener with a short -w line (rc 0, code 200): the gate passes, both containers start, and the deploy state has no inngest_link_selfgate_phase key"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: a short -w line from a healthy listener (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"; grep -E 'selfgate' "$IL_LOG" | head -3
  fi

  # flag ABSENT: the canary layer is a no-op even when the container mock would fail every check, and the value stays http, once per run
  TOTAL=$((TOTAL + 1))
  il_deploy off "" "$IL_GOOD_B64" MOCK_IL_NEG=inngest_link_canary_neg=accepted "MOCK_IL_POS=garbage"
  IL_OK=1
  [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 ]] || IL_OK=0
  il_url_clean "http://10.0.1.40:8288" || IL_OK=0
  grep -qE 'class=canary_(ok|failed)' "$IL_LOG" && IL_OK=0
  # security F1: the Doppler CA is neither read from the snapshot nor installed with the flag absent
  [[ -f "$INNGEST_LINK_DIR/inngest-ca.pem" && ! -s "$INNGEST_LINK_DIR/inngest-ca.pem" ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag absent: canary layer 5 does not run, both runs keep INNGEST_BASE_URL=http://10.0.1.40:8288 once, the snapshot CA is NOT installed (empty placeholder)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: flag-absent wiring with a hostile container mock (rc=$IL_RC runs=$(il_runs))"; grep -o -- '-e INNGEST_BASE_URL=[^ ]*' "$IL_RUNLOG" | head -4
  fi

  # a hostile CA in the snapshot (keyCertSign, no basicConstraints) cannot fail - or reach - a flag-absent deploy
  TOTAL=$((TOTAL + 1))
  il_deploy hostile "" "$IL_KCS_B64"
  if [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 && ! -s "$INNGEST_LINK_DIR/inngest-ca.pem" ]] && ! grep -qF 'class=ca_invalid' "$IL_LOG"; then
    PASS=$((PASS + 1)); echo "  PASS: flag absent + hostile snapshot CA: the deploy succeeds and nothing is installed or even validated"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: hostile CA touched a flag-absent deploy (rc=$IL_RC runs=$(il_runs))"
  fi

  # flag on + the same hostile CA: refused by the validator, nothing started
  TOTAL=$((TOTAL + 1))
  il_deploy hostile-on "INNGEST_LINK_TLS=1" "$IL_KCS_B64"
  if [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 0 && "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == inngest_link_ca_invalid ]] && grep -qF 'class=ca_invalid level=error' "$IL_LOG" && grep -qF 'why=ca' "$IL_LOG"; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + keyCertSign CA: refused (reason=inngest_link_ca_invalid why=ca), no container started"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: hostile CA with the flag on (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"
  fi

  # --- #10136: the canary inspect check sees the EFFECTIVE env (env-file lines plus -e pairs, as Docker keeps them) ---
  # T1: the Doppler snapshot carries its own INNGEST_BASE_URL. Docker keeps both entries in Config.Env, so without the env-file scrub
  # the canary's inspect check counts 2 and fails with the cause unnamed. Both the flag-on and the flag-off deploy must run the
  # scrub (one code path), and every run (canary and prod) must carry exactly one of each pinned name in its effective env.
  for IL_ARM in on off; do
    TOTAL=$((TOTAL + 1))
    if [[ "$IL_ARM" == on ]]; then IL_T1_FLAG="INNGEST_LINK_TLS=1"; IL_T1_URL="https://10.0.1.40:8443"; else IL_T1_FLAG=""; IL_T1_URL="http://10.0.1.40:8288"; fi
    IL_SNAP_EXTRA="INNGEST_BASE_URL=http://10.0.1.40:8288" il_deploy "t1-$IL_ARM" "$IL_T1_FLAG" "$IL_GOOD_B64"
    IL_OK=1
    [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 ]] || IL_OK=0
    il_effective_clean "$IL_T1_URL" "/etc/soleur/inngest-ca.pem" || IL_OK=0
    grep -qE 'class=env_scrubbed level=info removed=1$' "$IL_LOG" || IL_OK=0
    # the scrub removes the two pinned names only: every other snapshot line reaches the container
    grep -qx 'KEY=value' "$IL_RUNLOG.eff1" && grep -q '^INNGEST_TLS_CA=' "$IL_RUNLOG.eff1" || IL_OK=0
    if [[ "$IL_ARM" == on ]]; then
      grep -qx 'INNGEST_LINK_TLS=1' "$IL_RUNLOG.eff1" || IL_OK=0
      grep -qF 'class=canary_ok' "$IL_LOG" || IL_OK=0
      # harness sentinel: the mocked inspect must carry the env-file lines (a mock that reported the -e pairs only would make this row vacuous)
      grep -qx 'KEY=value' "$IL_RUNLOG.inspect" || IL_OK=0
    fi
    if [[ "$IL_OK" -eq 1 ]]; then
      PASS=$((PASS + 1)); echo "  PASS: snapshot pins INNGEST_BASE_URL (flag $IL_ARM): scrubbed (env_scrubbed removed=1), canary and prod each carry exactly one INNGEST_BASE_URL and one NODE_EXTRA_CA_CERTS in their effective env"
    else
      FAIL=$((FAIL + 1)); echo "  FAIL: snapshot-pinned INNGEST_BASE_URL (flag $IL_ARM; rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"; grep -E 'INNGEST_LINK' "$IL_LOG" | head -4
    fi
  done

  # T3 (characterization): a NODE_EXTRA_CA_CERTS line in the snapshot is the existing overlay refusal, before any container starts
  TOTAL=$((TOTAL + 1))
  IL_SNAP_EXTRA="NODE_EXTRA_CA_CERTS=/tmp/x" il_deploy t3 "INNGEST_LINK_TLS=1" "$IL_GOOD_B64"
  if [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 0 && "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == github_app_key_env_hijack ]]; then
    PASS=$((PASS + 1)); echo "  PASS: snapshot NODE_EXTRA_CA_CERTS: refused by the overlay (github_app_key_env_hijack), no container started"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: snapshot NODE_EXTRA_CA_CERTS not refused (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"
  fi

  # T5: strictness is kept - a REAL duplicate (a second http URL reaching the canary's Config.Env) still fails the canary, and the event names why
  TOTAL=$((TOTAL + 1))
  il_deploy t5 "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" "MOCK_IL_INSPECT_EXTRA=INNGEST_BASE_URL=http://10.0.1.40:8288"
  IL_OK=1
  [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 1 ]] || IL_OK=0
  grep -qF 'class=canary_failed level=error check=inspect cause=url_count url_lines=2 url_https=1 ca_lines=1 ca_ok=1' "$IL_LOG" || IL_OK=0
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == canary_inngest_link_inspect_failed ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: a real duplicate INNGEST_BASE_URL still fails the canary: check=inspect cause=url_count with the counts, reason canary_inngest_link_inspect_failed, only the canary started"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: real duplicate not named (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"; grep -E 'check=inspect' "$IL_LOG" | head -3
  fi

  # T6: a failed `docker inspect` is its own cause - never "none", never a wrong count
  TOTAL=$((TOTAL + 1))
  il_deploy t6 "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_IL_INSPECT_FAIL=1
  IL_OK=1
  [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 1 ]] || IL_OK=0
  grep -qF 'class=canary_failed level=error check=inspect cause=inspect_failed url_lines=0 url_https=0 ca_lines=0 ca_ok=0' "$IL_LOG" || IL_OK=0
  grep -qF 'cause=none' "$IL_LOG" && IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: docker inspect failing: check=inspect cause=inspect_failed with zero counts, no cause=none"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: failed inspect not named (rc=$IL_RC runs=$(il_runs))"; grep -E 'check=inspect' "$IL_LOG" | head -3
  fi

  # T8a / T8b: the scrub cannot write. A strict (flag on) deploy aborts before any container starts; a non-strict one logs the error
  # and continues with the env-file untouched, so a persistent scrub fault can never block a rollback or a hotfix.
  TOTAL=$((TOTAL + 1))
  IL_SNAP_EXTRA="INNGEST_BASE_URL=http://10.0.1.99:8288" il_deploy t8a "INNGEST_LINK_TLS=1" "$IL_GOOD_B64" MOCK_SCRUB_MKTEMP_FAIL=1
  IL_OK=1
  [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 0 ]] || IL_OK=0
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" == inngest_env_scrub_failed ]] || IL_OK=0
  grep -qE 'class=env_scrub_failed level=error stage=write$' "$IL_LOG" || IL_OK=0
  # the Better Stack copy of the abort (the logger line), not only the state reason
  grep -qF 'DEPLOY_ABORT: the env-file scrub failed (inngest_env_scrub_failed)' "$IL_LOG" || IL_OK=0
  [[ ! -e "$INNGEST_LINK_DIR/last-scheme" ]] || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag on + scrub cannot write: aborts (reason=inngest_env_scrub_failed, stage=write), no container started, last-scheme not recorded"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: strict scrub failure not an abort (rc=$IL_RC runs=$(il_runs) reason=$(jq -r '.reason' "$IL_STATE" 2>/dev/null))"
  fi
  TOTAL=$((TOTAL + 1))
  IL_SNAP_EXTRA="INNGEST_BASE_URL=http://10.0.1.99:8288" il_deploy t8b "" "$IL_GOOD_B64" MOCK_SCRUB_MKTEMP_FAIL=1
  IL_OK=1
  [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 ]] || IL_OK=0
  grep -qE 'class=env_scrub_failed level=error stage=write$' "$IL_LOG" || IL_OK=0
  [[ "$(jq -r '.reason' "$IL_STATE" 2>/dev/null)" != inngest_env_scrub_failed ]] || IL_OK=0
  # the env-file reached the containers unchanged: the snapshot's own line is still there (the -e pair follows it)
  grep -qxF 'INNGEST_BASE_URL=http://10.0.1.99:8288' "$IL_RUNLOG.eff1" || IL_OK=0
  if [[ "$IL_OK" -eq 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag off + scrub cannot write: the error is logged and the deploy continues with the env-file unchanged"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: non-strict scrub failure blocked or changed the deploy (rc=$IL_RC runs=$(il_runs))"
  fi

  # userimpact F1: a snapshot WITHOUT the Doppler metadata lines must not fail every deploy while the flag is absent
  TOTAL=$((TOTAL + 1))
  printf 'KEY=value\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n' > "$IL_DIR/nometa.env"
  rm -rf "$INNGEST_LINK_DIR"; : > "$IL_DIR/nometa.runs"; : > "$IL_DIR/nometa.log"
  IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_RUN_LOG="$IL_DIR/nometa.runs" MOCK_GAK_PRD_BODY="$IL_DIR/nometa.env" CI_DEPLOY_STATE="$IL_DIR/nometa.state" MOCK_LOGGER_CAPTURE_FILE="$IL_DIR/nometa.log"
      run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
  if [[ "$IL_RC" -eq 0 && "$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)" -eq 2 ]] && grep -qF 'class=scope_unverified level=warning' "$IL_DIR/nometa.log"; then
    PASS=$((PASS + 1)); echo "  PASS: snapshot without DOPPLER_PROJECT/CONFIG lines + flag absent: the deploy proceeds on http with a scope_unverified warning"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: a metadata-less snapshot broke the flag-absent deploy (rc=$IL_RC)"
  fi

  # on->off: the stale pinned CA is emptied only AFTER the new container started. A canary that fails (the old https container is still
  # the live one) leaves the OLD bytes at the path, so a restart of that container still mounts the pin; a successful deploy empties it.
  TOTAL=$((TOTAL + 1))
  IL_PRESEED_CA="$IL_DIR/good.pem" il_deploy stale-fail "" "" MOCK_CURL_CANARY_FAIL=1
  if [[ "$IL_RC" -ne 0 && "$(il_runs)" -eq 1 ]] && [[ "$(openssl x509 -in "$INNGEST_LINK_DIR/inngest-ca.pem" -noout -fingerprint -sha256 2>/dev/null)" == "$IL_GOOD_FP" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag off + canary fails: the previously pinned CA is still at the bind-source path (the live https container's restart keeps its trust anchor)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: the stale pinned CA was reset before the production container started (rc=$IL_RC runs=$(il_runs) size=$(wc -c < "$INNGEST_LINK_DIR/inngest-ca.pem" 2>/dev/null))"
  fi
  TOTAL=$((TOTAL + 1))
  IL_PRESEED_CA="$IL_DIR/good.pem" il_deploy stale-ok "" ""
  if [[ "$IL_RC" -eq 0 && "$(il_runs)" -eq 2 && -f "$INNGEST_LINK_DIR/inngest-ca.pem" && ! -s "$INNGEST_LINK_DIR/inngest-ca.pem" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: flag off + successful deploy: the stale pinned CA is replaced by the empty placeholder after the production container started"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: the stale pinned CA survived a successful flag-off deploy (rc=$IL_RC runs=$(il_runs) size=$(wc -c < "$INNGEST_LINK_DIR/inngest-ca.pem" 2>/dev/null))"
  fi

  # security P2: a metadata-less snapshot with the flag absent on a host that last ran https is a wrong-token/partial download,
  # not an `off`: the deploy FAILS CLOSED (no container started) and the evidence in last-scheme survives
  TOTAL=$((TOTAL + 1))
  printf 'KEY=value\nGITHUB_APP_ID=4242\nGITHUB_APP_PRIVATE_KEY=mock-prd-app-key\n' > "$IL_DIR/partial.env"
  rm -rf "$INNGEST_LINK_DIR"; mkdir -p "$INNGEST_LINK_DIR"; printf 'https\n' > "$INNGEST_LINK_DIR/last-scheme"
  : > "$IL_DIR/partial.runs"; : > "$IL_DIR/partial.log"
  IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_RUN_LOG="$IL_DIR/partial.runs" MOCK_GAK_PRD_BODY="$IL_DIR/partial.env" CI_DEPLOY_STATE="$IL_DIR/partial.state" MOCK_LOGGER_CAPTURE_FILE="$IL_DIR/partial.log"
      run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
  if [[ "$IL_RC" -ne 0 && "$(printf '%s\n' "$IL_OUT" | grep -vF ':/plugin-mount' | grep -c '^DOCKER_RUN_ARGS:' || true)" -eq 0 \
        && "$(jq -r '.reason' "$IL_DIR/partial.state" 2>/dev/null)" == inngest_link_scope_mismatch \
        && "$(cat "$INNGEST_LINK_DIR/last-scheme" 2>/dev/null)" == https ]] && grep -qF 'field=unverified previous=https' "$IL_DIR/partial.log"; then
    PASS=$((PASS + 1)); echo "  PASS: unverifiable scope + flag absent + last-scheme=https: the deploy fails closed (inngest_link_scope_mismatch), no container started, last-scheme untouched"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: unverified scope after https did not fail closed (rc=$IL_RC reason=$(jq -r '.reason' "$IL_DIR/partial.state" 2>/dev/null))"
  fi

  # security F4: https -> http is signalled through the real flow (first run and http->http are covered by the unit suite)
  TOTAL=$((TOTAL + 1))
  il_deploy down "" ""
  : > "$IL_DIR/down.log"; mkdir -p "$INNGEST_LINK_DIR"; printf 'https\n' > "$INNGEST_LINK_DIR/last-scheme"
  IL_STATE="$IL_DIR/down.state"; IL_RUNLOG="$IL_DIR/down.runs"; IL_LOG="$IL_DIR/down.log"; : > "$IL_RUNLOG"
  IL_OUT=$( ( export MOCK_DOCKER_MODE="apparmor-trace" MOCK_IL_RUN_LOG="$IL_RUNLOG" MOCK_GAK_PRD_BODY="$IL_DIR/down.env" CI_DEPLOY_STATE="$IL_STATE" MOCK_LOGGER_CAPTURE_FILE="$IL_LOG"
      run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1 ) ) && IL_RC=0 || IL_RC=$?
  if [[ "$IL_RC" -eq 0 ]] && grep -qF 'class=https_to_http level=warning' "$IL_LOG" && [[ "$(cat "$INNGEST_LINK_DIR/last-scheme" 2>/dev/null)" == http ]]; then
    PASS=$((PASS + 1)); echo "  PASS: a host that last resolved https and now resolves http emits https_to_http (warning) without failing the deploy"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: https->http not signalled through the deploy flow (rc=$IL_RC)"
  fi
fi
rm -rf "$IL_DIR"

# #10934: the shared curl profile printer refused nothing during any flag-on deploy of this suite (an unknown profile or write-out variable
# exits 99 and drops the sentinel; the deploy would only have seen one more failed gate attempt)
TOTAL=$((TOTAL + 1))
if [[ ! -e "$CURL_W_SENTINEL" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: the shared curl profile printer refused no profile or write-out variable in this suite"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: the shared curl profile printer refused: $(head -n1 "$CURL_W_SENTINEL")"
fi

echo ""
echo "--- tmpfs /tmp on docker run (closes #2473) ---"

assert_tmpfs_flag() {
  # Verify every docker run line contains --tmpfs /tmp:…size=256m AND that
  # noexec is NOT on the tmpfs argument. The negative check locks the
  # regression class documented in Research Reconciliation row 5: Docker's
  # default --tmpfs set applies noexec, which silently breaks git credential
  # helpers in /tmp/git-cred-<uuid> (randomCredentialPath in github-app.ts,
  # consumed by workspace.ts / session-sync.ts / push-branch.ts).
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    run_deploy "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local run_lines
  run_lines=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -v ':/plugin-mount' || true)

  if [[ -z "$run_lines" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_RUN_ARGS lines found)"
    echo "        output: $output"
    return
  fi

  local all_have_tmpfs=true
  local any_has_noexec=false
  while IFS= read -r line; do
    # Positive: --tmpfs /tmp:<opts with size=256m>
    if ! printf '%s\n' "$line" | grep -cE -- >/dev/null "--tmpfs /tmp:[^ ]*size=256m"; then
      all_have_tmpfs=false
    fi
    # Negative: no noexec on the /tmp tmpfs argument specifically.
    if printf '%s\n' "$line" | grep -cE -- >/dev/null "--tmpfs /tmp:[^ ]*noexec"; then
      any_has_noexec=true
    fi
  done <<< "$run_lines"

  if [[ "$all_have_tmpfs" == "true" ]] && [[ "$any_has_noexec" == "false" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    if [[ "$all_have_tmpfs" != "true" ]]; then
      echo "  FAIL: $description (missing --tmpfs /tmp:…size=256m on some docker run)"
    fi
    if [[ "$any_has_noexec" == "true" ]]; then
      echo "  FAIL: $description (tmpfs has noexec — breaks git credential helper)"
    fi
    echo "        docker run lines:"
    printf '%s\n' "$run_lines" | head -5 | sed 's/^/    /'
  fi
}

assert_tmpfs_flag "web-platform: docker run has --tmpfs /tmp:size=256m without noexec" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- CRON_WORKSPACE_ROOT on docker run (#4684/#4689) ---"

assert_cron_workspace_root() {
  # Verify every docker run line carries -e CRON_WORKSPACE_ROOT=/workspaces.
  # Crons mkdtemp their ephemeral clone workspace under this root; in prod it
  # must be the roomy /mnt/data/workspaces volume, NOT the 256 MB /tmp tmpfs,
  # or a git clone of the ~100 MB soleur tree ENOSPCs. The assertion spans ALL
  # docker run lines (canary AND prod) — scoping it to one line would let a
  # canary/prod environment skew ship silently. (The `.cron` subdir isolation
  # was reverted in the #4886 follow-up — a deploy-critical-path mkdir on a full
  # volume deadlocked the deploy; cron-workspace-gc sweeps /workspaces directly,
  # guarded by the `soleur-` prefix. Dedicated-volume isolation deferred to #4891.)
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    run_deploy "$cmd" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  local run_lines
  run_lines=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -v ':/plugin-mount' || true)

  if [[ -z "$run_lines" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_RUN_ARGS lines found)"
    echo "        output: $output"
    return
  fi

  local all_have_root=true
  while IFS= read -r line; do
    if ! printf '%s\n' "$line" | grep -cF -- >/dev/null "-e CRON_WORKSPACE_ROOT=/workspaces"; then
      all_have_root=false
      break
    fi
  done <<< "$run_lines"

  if [[ "$all_have_root" == "true" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (docker run missing -e CRON_WORKSPACE_ROOT=/workspaces)"
    echo "        docker run lines:"
    printf '%s\n' "$run_lines" | head -5 | sed 's/^/    /'
  fi
}

assert_cron_workspace_root "web-platform: docker run has -e CRON_WORKSPACE_ROOT=/workspaces" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- SOLEUR_HOST_ID on docker run (#5274 Phase 3, ADR-068) ---"

assert_soleur_host_id() {
  # Verify EVERY docker run line (canary AND prod) carries -e SOLEUR_HOST_ID=<id> —
  # the per-user worktree write-lease's placement authority (host-identity.ts). A
  # canary/prod skew (one host-id-tagged, one not) would let a lease-mismatch ship
  # silently once the git-data flag flips. Uses SOLEUR_HOST_ID_OVERRIDE so the id is
  # deterministic (the on-host metadata/machine-id resolution is unit-tested in
  # host-identity.test.ts; here we prove the INJECTION reaches both containers).
  local description="$1"
  local cmd="$2"
  local expected="host-under-test-42"

  TOTAL=$((TOTAL + 1))

  local output
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    export SOLEUR_HOST_ID_OVERRIDE="$expected"
    run_deploy "$cmd" 2>&1
  ) || true

  local run_lines
  run_lines=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -v ':/plugin-mount' || true)

  if [[ -z "$run_lines" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no DOCKER_RUN_ARGS lines found)"
    return
  fi

  local all_have_id=true
  while IFS= read -r line; do
    if ! printf '%s\n' "$line" | grep -cF -- >/dev/null "-e SOLEUR_HOST_ID=${expected}"; then
      all_have_id=false
      break
    fi
  done <<< "$run_lines"

  if [[ "$all_have_id" == "true" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (docker run missing -e SOLEUR_HOST_ID=${expected})"
    printf '%s\n' "$run_lines" | head -5 | sed 's/^/    /'
  fi
}

assert_soleur_host_id "web-platform: docker run has -e SOLEUR_HOST_ID on both canary and prod" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- egress-token mount and reaper flag on the PROD docker run ---"

assert_prod_egress_tokens() {
  # The deploy-started PROD container must bind-mount the host session-token dir and set
  # SOLEUR_EGRESS_REAPER=1 (the fresh-host start in cloud-init.yml has both). Without the
  # mount the forwarder's mkdir fails EACCES inside the container and an entitled web-egress
  # session degrades to zero egress. The canary gets neither (ADR-278 canary isolation; pinned
  # by docker-run-tuple.test.sh K26a-b). The prod line is told apart by its exact --name word with
  # a trailing space, because the canary name begins with the same text.
  local description="$1"
  local cmd="$2"

  TOTAL=$((TOTAL + 1))

  local output
  output=$(
    export MOCK_DOCKER_MODE="apparmor-trace"
    run_deploy "$cmd" 2>&1
  ) || true

  local prod_line
  prod_line=$(printf '%s\n' "$output" | grep "^DOCKER_RUN_ARGS:" | grep -F -- "--name soleur-web-platform " || true)

  if [[ -z "$prod_line" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (no prod DOCKER_RUN_ARGS line found)"
    return
  fi

  local missing=""
  if ! grep -qF -- "-v /var/lib/soleur/egress-tokens:/var/lib/soleur/egress-tokens " <<<"$prod_line"; then
    missing="${missing} egress-tokens mount"
  fi
  if ! grep -qF -- "-e SOLEUR_EGRESS_REAPER=1 " <<<"$prod_line"; then
    missing="${missing} SOLEUR_EGRESS_REAPER=1"
  fi

  if [[ -z "$missing" ]]; then
    PASS=$((PASS + 1))
    echo "  PASS: $description"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $description (prod docker run missing:${missing})"
    printf '%s\n' "$prod_line" | head -2 | sed 's/^/    /'
  fi
}

assert_prod_egress_tokens "web-platform: prod docker run mounts the egress-tokens dir and sets SOLEUR_EGRESS_REAPER=1" \
  "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"

echo ""
echo "--- Deploy fan-out loop-prevention (#5274 Phase 3, ADR-068) ---"
# The 2-host fan-out is loop-safe ONLY if the /hooks/deploy-peer hook does NOT
# receive the peer list — otherwise a forwarded deploy would re-fan (A->B->A...).
# The invariant lives in hooks.json.tmpl: /hooks/deploy passes SOLEUR_DEPLOY_PEERS,
# /hooks/deploy-peer does NOT. Parsed structurally (jq over each hook's
# pass-environment envnames) so a future edit that leaks peers into deploy-peer
# fails CI. Template exprs (${jsonencode(...)}) are neutralised to valid JSON first.
HOOKS_TMPL="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hooks.json.tmpl"
if [[ -f "$HOOKS_TMPL" ]]; then
  rendered="$(sed -E -e '/^[[:space:]]*%\{[[:space:]]*(if|else|endif)([^%]*)\}[[:space:]]*$/d' -e 's/\$\{jsonencode\([^)]*\)\}/"REDACTED"/g' "$HOOKS_TMPL")"
  deploy_env="$(printf '%s' "$rendered" | jq -r '.[] | select(.id=="deploy") | (.["pass-environment-to-command"] // [])[].envname' 2>/dev/null)"
  peer_env="$(printf '%s' "$rendered" | jq -r '.[] | select(.id=="deploy-peer") | (.["pass-environment-to-command"] // [])[].envname' 2>/dev/null)"

  TOTAL=$((TOTAL + 1))
  if printf '%s\n' "$deploy_env" | grep -cx "SOLEUR_DEPLOY_PEERS" >/dev/null; then
    PASS=$((PASS + 1)); echo "  PASS: /hooks/deploy passes SOLEUR_DEPLOY_PEERS (fan-out trigger)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: /hooks/deploy is missing SOLEUR_DEPLOY_PEERS — fan-out would never fire"
  fi

  TOTAL=$((TOTAL + 1))
  if printf '%s\n' "$peer_env" | grep -cx "SOLEUR_DEPLOY_PEERS" >/dev/null; then
    FAIL=$((FAIL + 1)); echo "  FAIL: /hooks/deploy-peer passes SOLEUR_DEPLOY_PEERS — a forwarded deploy would RE-FAN (loop)"
  else
    PASS=$((PASS + 1)); echo "  PASS: /hooks/deploy-peer does NOT pass SOLEUR_DEPLOY_PEERS (loop-prevented)"
  fi
else
  echo "  SKIP: hooks.json.tmpl not found at $HOOKS_TMPL"
fi

echo ""
echo "--- Bwrap canary sandbox check ---"

assert_bwrap_canary_check() {
  # Verify that a bwrap check runs against the canary container after health check.
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="bwrap-trace"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -eq 0 ]] && printf '%s\n' "$output" | grep -cF "BWRAP_CANARY_CHECK" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: bwrap canary sandbox check runs during deploy"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: bwrap canary sandbox check runs during deploy (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_bwrap_canary_check

assert_bwrap_canary_failure_rollback() {
  # Verify that bwrap check failure triggers canary rollback.
  TOTAL=$((TOTAL + 1))

  local output actual_exit
  output=$(
    export MOCK_DOCKER_MODE="bwrap-fail"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  if [[ "$actual_exit" -ne 0 ]] && printf '%s\n' "$output" | grep -ciF "sandbox" >/dev/null; then
    PASS=$((PASS + 1))
    echo "  PASS: bwrap canary failure triggers rollback"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: bwrap canary failure triggers rollback (exit=$actual_exit)"
    echo "        output: $output"
  fi
}

assert_bwrap_canary_failure_rollback

echo ""
echo "--- #8016 Guard 2: the blocking probe's recorded argv ---"

# A bwrap spawned by `docker exec` is a child of the short-lived runc exec parent. --die-with-parent
# arms PR_SET_PDEATHSIG(SIGKILL) on it and races that parent's exit, so a healthy sandbox is
# SIGKILLed at startup (rc=137, empty stderr, container still running) on a few to ~11% of deploys.
# See knowledge-base/project/learnings/bug-fixes/2026-10-01-docker-exec-pdeathsig-race-sigkills-bwrap-probe.md
# The assertion reads the argv the script actually SENT (mock hook), not a grep of its source, so
# a refactor that moves or builds the statement cannot hide the flag.
assert_bwrap_probe_argv() {
  local mode="$1" label="$2"
  TOTAL=$((TOTAL + 1))

  local d log output actual_exit
  d=$(mktemp -d); log="$d/bwrap-argv.log"; : > "$log"
  output=$(
    export MOCK_DOCKER_MODE="$mode"
    export MOCK_DOCKER_ARGV_LOG="$log"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && actual_exit=0 || actual_exit=$?

  # EXACT match on exactly ONE recorded line, deliberately. The #4932 lesson is that an argv ADDITION
  # (--unshare-user --proc /proc) rolled back every deploy, and the #8016 lesson is that a PDEATHSIG
  # arm under docker exec SIGKILLs the probe; a token-presence check passes both (extra flags, a
  # setpriv prefix, a second bwrap exec carrying all the tokens). Any intended change to the probe
  # argv is a conscious edit of EXPECTED here.
  local expected="exec soleur-web-platform-canary bwrap --new-session --dev /dev --unshare-pid --bind / / -- true"
  local contents n_lines
  contents=$(cat "$log" 2>/dev/null || true)
  n_lines=$(printf '%s\n' "$contents" | grep -c . || true)

  if [[ -z "$contents" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label: no bwrap docker exec was recorded (the checks below would be vacuous; exit=$actual_exit)"
    echo "        output: $output"
  elif [[ "$n_lines" -ne 1 ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label: expected exactly one bwrap docker exec, recorded $n_lines (a second one can mask a changed probe)"
    echo "        argv log: $contents"
  elif [[ "$contents" == *"--die-with-parent"* || "$contents" == *"--pdeathsig"* ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label: probe argv arms PDEATHSIG (race under docker exec)"
    echo "        argv log: $contents"
  elif [[ "$contents" != "$expected" ]]; then
    FAIL=$((FAIL + 1))
    echo "  FAIL: $label: probe argv differs from the pinned argv"
    echo "        expected: $expected"
    echo "        argv log: $contents"
  else
    PASS=$((PASS + 1))
    echo "  PASS: $label: probe argv is exactly the pinned argv (no PDEATHSIG arm, capability tokens intact)"
  fi
  rm -rf "$d"
}

assert_bwrap_probe_argv "bwrap-trace" "G2 trace mode"
assert_bwrap_probe_argv "bwrap-fail" "G2 fail mode"

echo ""
echo "--- #8016 Guard 1: no PDEATHSIG-arming flag on a docker-exec bwrap statement ---"

# Every statement (backslash continuations joined, full-line comments dropped, trailing
# ` # ...` comments stripped) that contains `docker exec` AND bwrap as a COMMAND token AND
# --die-with-parent / --pdeathsig. `soleur-bwrap` (the AppArmor / seccomp option names on
# `docker run`) is not a command token. SCOPE, stated plainly: a lexical tripwire over the literal
# spellings in non-test infra/**/*.sh. It does NOT see a flag carried in a variable, array or heredoc,
# a non-.sh carrier, or the faithful-canary replay (sandbox-canary.mjs spawns bwrap from a long-lived
# node parent via spawnSync, which is safe). The exact probe argv is pinned by Guard 2, not here.
bwrap_exec_flag_violations() {
  local f
  for f in "$@"; do
    awk -v file="$f" -v q="'" '
      function flush(   s, t, re) {
        if (stmt == "") return
        s = stmt; stmt = ""
        t = s
        sub(/[[:space:]]+#.*$/, "", t)
        re = "(^|[[:space:];|&(/\"" q "])bwrap([[:space:]\"" q "]|$)"
        if (t ~ /docker[^|;&]*[[:space:]]exec[[:space:]]/ && t ~ re && t ~ /(--die-with-parent|--pdeathsig)/)
          printf "%s:%d: %s\n", file, startline, s
      }
      /^[[:space:]]*#/ { next }
      {
        line = $0
        if (stmt == "") startline = NR
        if (line ~ /\\[[:space:]]*$/) { sub(/\\[[:space:]]*$/, "", line); stmt = stmt " " line; next }
        stmt = stmt " " line
        flush()
      }
      END { flush() }
    ' "$f"
  done
}

assert_bwrap_flag_guard() {
  local d out n f
  d=$(mktemp -d)

  # Real tree: every non-test shell script under infra/ (recursive) must be clean.
  TOTAL=$((TOTAL + 1))
  local -a files=()
  while IFS= read -r -d '' f; do files+=("$f"); done < <(find "$SCRIPT_DIR" -type f -name '*.sh' ! -name '*.test.sh' ! -name 'ci-deploy-test-*.sh' -print0)
  if [[ ${#files[@]} -lt 1 ]]; then
    FAIL=$((FAIL + 1)); echo "  FAIL: G1 real tree: scanned zero files (vacuous)"
  elif out=$(bwrap_exec_flag_violations "${files[@]}"); [[ -n "$out" ]]; then
    FAIL=$((FAIL + 1)); echo "  FAIL: G1 real tree: a docker-exec bwrap statement arms PDEATHSIG:"; printf '        %s\n' "$out"
  else
    PASS=$((PASS + 1)); echo "  PASS: G1 real tree: ${#files[@]} infra scripts, no docker-exec bwrap statement arms PDEATHSIG"
  fi

  # Must-flag fixtures: the matcher is proven to see each shape, so an empty or broken matcher goes RED.
  printf '%s\n' 'docker exec c bwrap \' '  --new-session --die-with-parent \' '  -- true' > "$d/cont.sh"
  printf '%s\n' 'docker exec c setpriv --pdeathsig SIGKILL bwrap --dev /dev -- true' > "$d/setpriv.sh"
  printf '%s\n' 'docker -H ssh://h container exec c bwrap --die-with-parent -- true' > "$d/dockerH.sh"
  printf '%s\n' 'docker exec a bwrap --dev /dev -- true' \
    'docker exec b bwrap --die-with-parent -- true' \
    'docker exec c bwrap --die-with-parent -- true' > "$d/two.sh"

  TOTAL=$((TOTAL + 1))
  out=$(bwrap_exec_flag_violations "$d/cont.sh")
  if [[ -n "$out" ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 flags the flag on a backslash-continuation line"
  else FAIL=$((FAIL + 1)); echo "  FAIL: G1 missed --die-with-parent on a continuation line"; fi

  TOTAL=$((TOTAL + 1))
  out=$(bwrap_exec_flag_violations "$d/setpriv.sh")
  if [[ -n "$out" ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 flags the equivalent --pdeathsig form"
  else FAIL=$((FAIL + 1)); echo "  FAIL: G1 missed --pdeathsig"; fi

  TOTAL=$((TOTAL + 1))
  out=$(bwrap_exec_flag_violations "$d/dockerH.sh")
  if [[ -n "$out" ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 flags docker -H <host> container exec"
  else FAIL=$((FAIL + 1)); echo "  FAIL: G1 missed docker -H <host> container exec"; fi

  TOTAL=$((TOTAL + 1))
  out=$(bwrap_exec_flag_violations "$d/two.sh")
  n=$(printf '%s\n' "$out" | grep -c . || true)
  if [[ "$n" -eq 2 ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 reports both violating statements (does not stop at the first)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: G1 reported $n violations for a file with 2 (expected 2)"; fi

  # Must-PASS inputs that differ from the real tree: none of these may be flagged.
  # `soleur-bwrap` is an option/file NAME, not the command token: this fixture carries `docker exec` AND
  # the flag, so it is flagged unless the matcher insists on bwrap as a command token.
  printf '%s\n' 'docker exec c cat /etc/apparmor.d/soleur-bwrap --die-with-parent' > "$d/run.sh"
  printf '%s\n' '# docker exec c bwrap --die-with-parent -- true (a comment is not a statement)' > "$d/comment.sh"
  printf '%s\n' 'bwrap --die-with-parent --dev /dev -- true' > "$d/host.sh"
  local pass_case
  for pass_case in run comment host; do
    TOTAL=$((TOTAL + 1))
    out=$(bwrap_exec_flag_violations "$d/$pass_case.sh")
    if [[ -z "$out" ]]; then PASS=$((PASS + 1)); echo "  PASS: G1 does not flag the $pass_case input"
    else FAIL=$((FAIL + 1)); echo "  FAIL: G1 false positive on the $pass_case input: $out"; fi
  done
  rm -rf "$d"
}

assert_bwrap_flag_guard

echo ""
echo "--- #2640 Guard 1: cross-workspace isolation canary probe (report-only dark-launch) ---"

# run_cwi_deploy [extra_env]: one web-platform deploy with every probe-
# observation channel pinned under a fresh dir the function creates itself —
# mktemp-rooted INSIDE the function so every artifact path is provably absolute
# for the fixture-relative ratchet (a param-passed dir is not). The dir is
# reported on the LAST stdout line as `CWI_ARTIFACT_DIR=<path>` for the caller to
# parse out; it survives the run's ephemeral MOCK_DIR. extra_env is eval'd
# inside the subshell AFTER the default exports (so a row can re-pin
# WORKSPACE_ISOLATION_STATE_FILE for multi-run soak rows, or arm
# MOCK_CWI_PROBE_RC / MOCK_CWI_PROBE_OUT / MOCK_CWI_PROBE_ERR /
# MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST). The SENTRY_* triple is armed so the page
# arm is reachable; on a healthy deploy nothing else POSTs to /store/.
run_cwi_deploy() {
  local extra_env="${1:-}"
  local d src
  d=$(mktemp -d)
  (
    export WORKSPACE_ISOLATION_STATE_FILE="$d/wi-state.json"
    # Redirects run on the LITERAL path, never through the *_LOG/_CAPTURE_FILE
    # vars: MOCK_LOGGER_CAPTURE_FILE is bound elsewhere in this file to roots the
    # fixture-relative ratchet cannot prove absolute, so a redirect through the
    # var would inherit that taint. $d is mktemp-rooted in this function.
    export MOCK_CWI_LOG="$d/cwi-argv.log"; : > "$d/cwi-argv.log"
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"; : > "$d/logger.txt"
    export MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"; : > "$d/sentry.txt"
    export SENTRY_INGEST_DOMAIN="sentry.invalid" SENTRY_PROJECT_ID="1" SENTRY_PUBLIC_KEY="cwi-mock-key"
    eval "$extra_env"
    run_deploy "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  ) && src=0 || src=$?
  printf 'CWI_ARTIFACT_DIR=%s\n' "$d"
  # Return the SUBSHELL's rc — the deploy's real exit code — not printf's. A
  # caller's `&& rc=0 || rc=$?` must measure whether the DEPLOY succeeded; an
  # unconditional-0 return would make every rc assertion in the CWI rows
  # vacuous (the CWI-4 report-only claim especially).
  return "$src"
}

# The probe is report-only (wg-dark-launch-deploy-gates): it execs the direct
# tier of test/sandbox-isolation.test.ts inside the canary between
# run_faithful_sandbox_canary and the prod swap, classifies the docker-exec rc
# (0 → pass; 124 host-timeout → workspace_isolation_timeout; 125/126/127 infra →
# canary_infra_error; other non-zero → workspace_isolation_failed), persists the
# verdict + soak accumulators to WORKSPACE_ISOLATION_STATE_FILE, logs one
# WORKSPACE_ISOLATION: journald line per run, and pages Sentry ONLY on the two
# red verdicts — while `|| true` keeps it from ever rolling back a deploy.
assert_cross_workspace_isolation() {
  local d out rc
  out=$(run_cwi_deploy "") && rc=0 || rc=$?
  d=$(printf '%s\n' "$out" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)

  # CWI-1: the vitest exec reaches the canary exactly once, with the pinned argv.
  # EXACT match on exactly ONE recorded line, deliberately — the #8016 Guard 2
  # convention: a token-presence check passes dropped flags AND injected ones, so
  # any intended argv change is a conscious edit of EXPECTED here.
  TOTAL=$((TOTAL + 1))
  local expected log_contents n_lines
  expected="exec -w /app soleur-web-platform-canary /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/tmp CI=true SOLEUR_ISOLATION_TEST_HOST=1 SOLEUR_ISOLATION_TIERS=direct SOLEUR_ISOLATION_IN_IMAGE=1 /usr/local/bin/vitest run --config test/vitest.canary.config.ts --no-color"
  log_contents=$(cat "$d/cwi-argv.log" 2>/dev/null || true)
  n_lines=$(printf '%s\n' "$log_contents" | grep -c . || true)
  if [[ "$rc" -eq 0 && "$n_lines" -eq 1 && "$log_contents" == "$expected" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-1 the vitest exec reaches the canary once with the pinned argv"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-1 the vitest exec record (rc=$rc, lines=$n_lines)"
    echo "        expected: $expected"
    echo "        argv log: $log_contents"
    echo "        deploy output (tail):"; printf '%s\n' "$out" | tail -n 20 | sed 's/^/          /'
  fi

  # CWI-2: ordering — the probe's echo precedes the swap echo in deploy output
  # (the call site sits inside CANARY_HEALTHY, before github_app_key_canary_check
  # and the prod swap; a probe moved after `docker run ... soleur-web-platform`
  # re-orders these lines).
  TOTAL=$((TOTAL + 1))
  local probe_line swap_line
  probe_line=$(printf '%s\n' "$out" | { grep -n "Workspace isolation probe" || true; } | sed -n '1p' | cut -d: -f1)
  swap_line=$(printf '%s\n' "$out" | { grep -n "Canary passed, swapping to production" || true; } | sed -n '1p' | cut -d: -f1)
  if [[ -n "$probe_line" && -n "$swap_line" && "$probe_line" -lt "$swap_line" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-2 the probe runs between the faithful canary and the prod swap"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-2 probe/swap ordering (probe_line=$probe_line swap_line=$swap_line)"
    echo "        deploy output (tail):"; printf '%s\n' "$out" | tail -n 25 | sed 's/^/          /'
  fi

  # CWI-3: the green path — verdict=pass, the soak accumulators start
  # (consecutive_pass=1, first_pass_at set), one WORKSPACE_ISOLATION journald
  # line, and NO Sentry page (a green probe never pages). NOTE: sentry.txt is
  # never literally empty — the zot pull posts an unrelated info event — so the
  # no-page check is a zero COUNT of the probe's own event, not an empty file.
  TOTAL=$((TOTAL + 1))
  local v3 cp3 fp3 jrnl3 s3
  v3=$(jq -r '.verdict // ""' "$d/wi-state.json" 2>/dev/null || echo "")
  cp3=$(jq -r '.consecutive_pass // -1' "$d/wi-state.json" 2>/dev/null || echo -1)
  fp3=$(jq -r '.first_pass_at // 0' "$d/wi-state.json" 2>/dev/null || echo 0)
  jrnl3=$(grep -cF 'WORKSPACE_ISOLATION: verdict=pass' "$d/logger.txt" || true)
  s3=$(grep -ci 'workspace.isolation' "$d/sentry.txt" || true)
  if [[ "$rc" -eq 0 && "$v3" == "pass" && "$cp3" == "1" && "$fp3" =~ ^[0-9]+$ && "$fp3" -gt 0 && "$jrnl3" -ge 1 && "$s3" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-3 pass records verdict=pass, starts the soak (consecutive_pass=1, first_pass_at set), logs WORKSPACE_ISOLATION, pages nothing"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-3 green path (rc=$rc verdict=$v3 cp=$cp3 fp=$fp3 journald_lines=$jrnl3 wi_sentry_events=$s3)"
    echo "        state file:"; { cat "$d/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
    echo "        sentry:"; sed 's/^/          /' "$d/sentry.txt"
  fi

  # CWI-4/5: MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST=1 (the deploy-gate contract's
  # vitest-FAIL arm) — the deploy STILL exits 0 (the `|| true` is load-bearing —
  # this probe must never gate during dark-launch), the verdict reads
  # workspace_isolation_failed, and a Sentry event fires (op=workspace-isolation).
  local d2 out2 rc2 v2 s2 jrnl2
  out2=$(run_cwi_deploy "export MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST=1") && rc2=0 || rc2=$?
  d2=$(printf '%s\n' "$out2" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v2=$(jq -r '.verdict // ""' "$d2/wi-state.json" 2>/dev/null || echo "")
  jrnl2=$(grep -cF 'WORKSPACE_ISOLATION_FAIL: verdict=workspace_isolation_failed' "$d2/logger.txt" || true)

  TOTAL=$((TOTAL + 1))
  if [[ "$rc2" -eq 0 && "$v2" == "workspace_isolation_failed" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-4 a vitest FAIL still exits 0 (report-only) and records workspace_isolation_failed"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-4 vitest FAIL must not abort the deploy (rc=$rc2 verdict=$v2)"
    echo "        deploy output (tail):"; printf '%s\n' "$out2" | tail -n 20 | sed 's/^/          /'
  fi

  TOTAL=$((TOTAL + 1))
  s2=$(grep -ci 'workspace.isolation' "$d2/sentry.txt" || true)
  # The page TEXT is the operator-facing contract, not just its firing: it must
  # carry the report-only qualifier — a workspace_isolation_failed page means
  # "the suspect image IS live; nothing auto-rolled back" and an operator woken
  # at 3am must read that from the alert itself (review finding: the qualifier
  # previously lived only on the journald line, which does not page).
  local s2_ro
  s2_ro=$(grep -c 'report-only canary; deploy NOT rolled back' "$d2/sentry.txt" || true)
  if [[ "$s2" -ge 1 && "$jrnl2" -ge 1 && "$s2_ro" -ge 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-5 a failed verdict pages Sentry (op=workspace-isolation), logs WORKSPACE_ISOLATION_FAIL, and the page text says report-only/NOT-rolled-back"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-5 red verdict must page with the report-only qualifier (sentry_hits=$s2 fail_lines=$jrnl2 qualifier_lines=$s2_ro)"
    echo "        sentry:"; sed 's/^/          /' "$d2/sentry.txt"
    echo "        journald capture:"; sed 's/^/          /' "$d2/logger.txt"
  fi

  # CWI-6: rc 127 (a canary image predating the vitest tooling) — infra, never a
  # verdict: canary_infra_error is recorded and NOTHING pages. This is the
  # deploy-order coupling window the classification exists for.
  local d3 out3 rc3 v6 s6
  out3=$(run_cwi_deploy "export MOCK_CWI_PROBE_RC=127") && rc3=0 || rc3=$?
  d3=$(printf '%s\n' "$out3" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v6=$(jq -r '.verdict // ""' "$d3/wi-state.json" 2>/dev/null || echo "")
  s6=$(grep -ci 'workspace.isolation' "$d3/sentry.txt" || true)

  TOTAL=$((TOTAL + 1))
  if [[ "$rc3" -eq 0 && "$v6" == "canary_infra_error" && "$s6" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-6 rc 127 (vitest absent) records canary_infra_error and pages nothing"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-6 rc-127 arm (rc=$rc3 verdict=$v6 wi_sentry_events=$s6)"
    echo "        state file:"; { cat "$d3/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
    echo "        sentry:"; sed 's/^/          /' "$d3/sentry.txt"
    echo "        deploy output (tail):"; printf '%s\n' "$out3" | tail -n 20 | sed 's/^/          /'
  fi

  # CWI-7: rc 124 — the host `timeout` cap fired on a wedged suite. A RED verdict
  # (workspace_isolation_timeout) that DOES page, distinguished from infra.
  local d4 out4 rc4 v7 s7
  out4=$(run_cwi_deploy "export MOCK_CWI_PROBE_RC=124") && rc4=0 || rc4=$?
  d4=$(printf '%s\n' "$out4" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v7=$(jq -r '.verdict // ""' "$d4/wi-state.json" 2>/dev/null || echo "")
  s7=$(grep -ci 'workspace.isolation' "$d4/sentry.txt" || true)

  TOTAL=$((TOTAL + 1))
  if [[ "$rc4" -eq 0 && "$v7" == "workspace_isolation_timeout" && "$s7" -gt 0 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-7 rc 124 (host timeout) records workspace_isolation_timeout and pages"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-7 rc-124 arm (rc=$rc4 verdict=$v7 wi_sentry_events=$s7)"
    echo "        state file:"; { cat "$d4/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
    echo "        sentry:"; sed 's/^/          /' "$d4/sentry.txt"
    echo "        deploy output (tail):"; printf '%s\n' "$out4" | tail -n 20 | sed 's/^/          /'
  fi

  # CWI-8: the on-host soak accumulation (the promotion follow-through is a
  # stateless GET keyed on these counters — mirroring write_sandbox_canary_state):
  # pass,pass → consecutive_pass=2; canary_infra_error → HOLD (a hiccup is a
  # non-signal); a red verdict → reset both accumulators to 0. The state file is
  # re-pinned OUTSIDE the per-run artifact dir via extra_env so all four deploys
  # accumulate onto one file.
  local d5 cp8 fp8 cp8r fp8r fp8_first
  d5=$(mktemp -d)
  run_cwi_deploy "export WORKSPACE_ISOLATION_STATE_FILE=\"$d5/wi-state.json\"" >/dev/null 2>&1 || true
  fp8_first=$(jq -r '.first_pass_at // 0' "$d5/wi-state.json" 2>/dev/null || echo 0)
  run_cwi_deploy "export WORKSPACE_ISOLATION_STATE_FILE=\"$d5/wi-state.json\"" >/dev/null 2>&1 || true
  run_cwi_deploy "export WORKSPACE_ISOLATION_STATE_FILE=\"$d5/wi-state.json\"; export MOCK_CWI_PROBE_RC=127" >/dev/null 2>&1 || true
  cp8=$(jq -r '.consecutive_pass // -1' "$d5/wi-state.json" 2>/dev/null || echo -1)
  fp8=$(jq -r '.first_pass_at // 0' "$d5/wi-state.json" 2>/dev/null || echo 0)
  run_cwi_deploy "export WORKSPACE_ISOLATION_STATE_FILE=\"$d5/wi-state.json\"; export MOCK_DOCKER_EXEC_FAIL_CANARY_VITEST=1" >/dev/null 2>&1 || true
  cp8r=$(jq -r '.consecutive_pass // -1' "$d5/wi-state.json" 2>/dev/null || echo -1)
  fp8r=$(jq -r '.first_pass_at // -1' "$d5/wi-state.json" 2>/dev/null || echo -1)

  TOTAL=$((TOTAL + 1))
  if [[ "$fp8_first" =~ ^[0-9]+$ && "$fp8_first" -gt 0 && "$cp8" == "2" && "$fp8" == "$fp8_first" && "$cp8r" == "0" && "$fp8r" == "0" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-8 the soak accumulator increments on pass, HOLDS on canary_infra_error, resets on a red verdict"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-8 soak accumulation (after 2x pass + infra: cp=$cp8 fp=$fp8 first_fp=$fp8_first; after red: cp=$cp8r fp=$fp8r)"
    echo "        state file:"; { cat "$d5/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # CWI-9: ledger-aliasing guard (mirrors OUTER_LEDGER_ALIAS) — pointing
  # WORKSPACE_ISOLATION_STATE_FILE at the sandbox-canary ledger skips the probe
  # entirely: zero vitest execs, the alias warn logged, deploy still succeeds.
  local d6 out6 rc6 n9 w9
  out6=$(run_cwi_deploy "export SANDBOX_CANARY_STATE_FILE=\"\$d/wi-state.json\"") && rc6=0 || rc6=$?
  d6=$(printf '%s\n' "$out6" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  n9=$(grep -c . "$d6/cwi-argv.log" 2>/dev/null || true)
  w9=$(grep -c 'WORKSPACE_ISOLATION_STATE_FILE aliases' "$d6/logger.txt" 2>/dev/null || true)

  TOTAL=$((TOTAL + 1))
  if [[ "$rc6" -eq 0 && "$n9" == "0" && "$w9" -ge 1 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-9 an aliased WORKSPACE_ISOLATION_STATE_FILE skips the probe (no exec, warn logged)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-9 alias guard (rc=$rc6 exec_lines=$n9 warn_lines=$w9)"
    echo "        argv log:"; { cat "$d6/cwi-argv.log" 2>/dev/null || true; } | sed 's/^/          /'
    echo "        journald capture:"; { cat "$d6/logger.txt" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # The reverse direction of the same aliasing class (detected but the probe's
  # skip alone used to be the whole mitigation): the canary writer still ran
  # first and wrote ITS verdict into the aliased file — the `ledger` stamp is
  # what makes the foreign content detectable (cat-deploy-state's reader
  # refuses a present-but-foreign stamp, so this pollution can never inflate
  # the workspace_isolation soak).
  local l9
  l9=$(jq -r '.ledger // ""' "$d6/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$l9" == "sandbox-canary" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-9b the foreign writer's verdict into the aliased file carries its own ledger stamp"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-9b aliased file must carry the FOREIGN ledger stamp (ledger=$l9)"
    echo "        state file:"; { cat "$d6/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # CWI-10: vacuous-green guard — vitest rc 0 with NO nonzero-passed marker in
  # stdout (a future skip-knob/tier regression running zero tests) is a RED
  # verdict, not a pass. rc-only classification would promote a suite that
  # measured nothing.
  local d7 out7 rc7 v10 r10
  # ($'...' quoting so \n lands as a real newline — the mock's `printf '%s'`
  # does not interpret escapes, and a single-line blob would test nothing.)
  out7=$(run_cwi_deploy "export MOCK_CWI_PROBE_OUT=\$' Test Files  1 skipped (1)\n      Tests  0 passed (0)'") && rc7=0 || rc7=$?
  d7=$(printf '%s\n' "$out7" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v10=$(jq -r '.verdict // ""' "$d7/wi-state.json" 2>/dev/null || echo "")
  r10=$(jq -r '.reason // ""' "$d7/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$rc7" -eq 0 && "$v10" == "workspace_isolation_failed" && "$r10" == "vacuous_green_no_tests_passed" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-10 an rc-0 run with no nonzero-passed marker records vacuous_green, not pass"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-10 vacuous green must be RED (rc=$rc7 verdict=$v10 reason=$r10)"
    echo "        state file:"; { cat "$d7/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # CWI-10b: ANSI-resilience — vitest colors its summary even under env -i +
  # CI=true, and the escapes interleave BETWEEN "Tests" and the count
  # (`Tests  \e[1m\e[32m13 passed`). --no-color (argv, pinned by CWI-1) is the
  # source fix; the sed strip inside the function is the belt that must keep a
  # colored pass green — a passing suite may never read vacuous (#9860, the
  # first deploy carrying a loadable config reported exactly that).
  local d7b out7b rc7b v10b r10b
  out7b=$(run_cwi_deploy "export MOCK_CWI_PROBE_OUT=\$' Test Files  1 passed (1)\n      Tests  \e[1m\e[32m13 passed\e[39m\e[2m | \e[22m\e[33m4 skipped\e[39m\e[90m (17)\e[39m'") && rc7b=0 || rc7b=$?
  d7b=$(printf '%s\n' "$out7b" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  v10b=$(jq -r '.verdict // ""' "$d7b/wi-state.json" 2>/dev/null || echo "")
  r10b=$(jq -r '.reason // ""' "$d7b/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$rc7b" -eq 0 && "$v10b" == "pass" && "$r10b" == "ok" ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-10b an ANSI-colored pass summary still reads pass, not vacuous_green"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-10b ANSI-colored pass must be pass (rc=$rc7b verdict=$v10b reason=$r10b)"
    echo "        state file:"; { cat "$d7b/wi-state.json" 2>/dev/null || true; } | sed 's/^/          /'
  fi

  # CWI-11: the reason channel is load-bearing diagnostics, not a formatter —
  # on a red verdict it carries vitest's first FAIL line from STDOUT (where the
  # reporter writes detail); with no FAIL-shaped stdout line it falls back to
  # the exec's first stderr line. Both arms sanitize through _cred_err_tail.
  local d8 out8 rc8 r11a
  out8=$(run_cwi_deploy "export MOCK_CWI_PROBE_RC=1; export MOCK_CWI_PROBE_OUT=\$'Test Files  1 failed (1)\n FAIL  test/sandbox-isolation.test.ts > FR3 sibling read crossed workspaces\n      Tests  5 passed | 1 failed (6)'") && rc8=0 || rc8=$?
  d8=$(printf '%s\n' "$out8" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  r11a=$(jq -r '.reason // ""' "$d8/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$rc8" -eq 0 && "$r11a" == *"FR3 sibling read crossed workspaces"* ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-11a a red verdict's reason carries the vitest FAIL line from stdout"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-11a reason must carry the stdout FAIL line (reason=$r11a)"
  fi

  local d9 out9 rc9 r11b
  out9=$(run_cwi_deploy "export MOCK_CWI_PROBE_RC=1; export MOCK_CWI_PROBE_OUT=''; export MOCK_CWI_PROBE_ERR='OCI runtime exec failed: marker-stderr-cause'") && rc9=0 || rc9=$?
  d9=$(printf '%s\n' "$out9" | sed -n 's/^CWI_ARTIFACT_DIR=//p' | tail -1)
  r11b=$(jq -r '.reason // ""' "$d9/wi-state.json" 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$rc9" -eq 0 && "$r11b" == *"marker-stderr-cause"* ]]; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-11b with no FAIL-shaped stdout the reason falls back to docker's first stderr line"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-11b reason must carry the stderr fallback line (reason=$r11b)"
  fi

  # CWI-12: the host-side `timeout` cap wraps the exec in SOURCE — it cannot be
  # exercised through the mock (timeout wraps `docker`, never enters the
  # recorded argv), so it is pinned statically like the suite's other
  # real-tree greps. Dropping the wrapper is the exact regression it exists to
  # prevent (a wedged in-container vitest hanging the deploy).
  TOTAL=$((TOTAL + 1))
  if grep -qF 'timeout "$WORKSPACE_ISOLATION_TIMEOUT" docker exec -w /app' "$DEPLOY_SCRIPT"; then
    PASS=$((PASS + 1)); echo "  PASS: CWI-12 the host-side timeout wraps the probe's docker exec (static source pin)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: CWI-12 timeout wrapper absent from the probe's docker exec"
  fi

  # No rm -rf on the parsed artifact dirs: they are sed-parsed paths (a
  # call-unresolved root the fixture-relative ratchet cannot prove), and each is
  # a mktemp dir under the runner's /tmp lifecycle anyway. $d5 is provable.
  rm -rf "$d5"
}

assert_cross_workspace_isolation

echo ""
