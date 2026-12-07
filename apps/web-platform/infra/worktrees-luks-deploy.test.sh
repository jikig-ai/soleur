#!/usr/bin/env bash
# Behavioral + contract + mutation suite for #13365 PR-3:
# per-container-generation LUKS worktrees & session transcripts bind mounts,
# fail-closed host-side findmnt refusal, shape guard, canary /internal/readyz
# enforcement (including web-2 503/workspaces_populated=false compatibility and
# pre-PR-3 probe_absent rollback compatibility), rollback-safe idempotent
# reaping, Dockerfile .claude ownership, and cloud-init.yml fresh-boot ordering.
#
# Run: bash apps/web-platform/infra/worktrees-luks-deploy.test.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
DOCKERFILE="$REPO_ROOT/apps/web-platform/Dockerfile"
CLOUD_INIT="$SCRIPT_DIR/cloud-init.yml"

# Reuse the production-faithful mock scaffold from ci-deploy-test-01-bootstrap-and-mocks.sh.
# shellcheck source=apps/web-platform/infra/ci-deploy-test-01-bootstrap-and-mocks.sh
source "$SCRIPT_DIR/ci-deploy-test-01-bootstrap-and-mocks.sh" >/dev/null

# Reset counters after sourcing bootstrap.
PASS=0
FAIL=0
TOTAL=0

WT_WORK="$(mktemp -d -t worktrees-luks-deploy.XXXXXX)"
cleanup_wt() {
  rm -rf "$WT_WORK" "$DEPLOY_DOCKER_CONFIG_DIR" "$INNGEST_LINK_TEST_DIR" "${CANARY_PROBE_TMPDIR:?}" "$MOCK_SLEEP_CAP_MARKER" 2>/dev/null || true
}
trap cleanup_wt EXIT

assert_ok() {
  local desc="$1"
  shift
  TOTAL=$((TOTAL + 1))
  if "$@"; then
    PASS=$((PASS + 1))
    echo "  PASS: $desc"
  else
    FAIL=$((FAIL + 1))
    echo "  FAIL: $desc"
  fi
}

# Helper: run a web-platform deploy with isolated worktree dir + captures.
# Sets WT_RC, WT_REASON, WT_LOG, WT_SENTRY, WT_STOPRM, WT_PREP_LOG, WT_REAP_LOG, WT_FINDMNT_LOG, WT_OUT, WT_ROOT.
wt_deploy() {
  local name="$1"; shift
  local d="$WT_WORK/$name"
  rm -rf "$d"
  mkdir -p "$d"
  WT_ROOT="${WT_ROOT_OVERRIDE:-$d/mnt/worktrees}"
  mkdir -p "$(dirname "$WT_ROOT")"
  if [[ "${WT_PRECREATE_ROOT:-1}" == "1" ]]; then
    mkdir -p "$WT_ROOT"
  fi
  WT_OUT="$(
    export WORKTREE_HOST_ROOT="$WT_ROOT"
    export CI_DEPLOY_STATE="$d/state"
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"
    export MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"
    export MOCK_DOCKER_STOPRM_LOG="$d/stoprm.log"
    export MOCK_WORKTREES_PREP_LOG="$d/prep.log"
    export MOCK_WORKTREES_REAP_LOG="$d/reap.log"
    export MOCK_FINDMNT_LOG="$d/findmnt.log"
    export MOCK_WORKTREES_READYZ_LOG="$d/readyz.log"
    # shellcheck disable=SC2163
    for kv in "$@"; do export "$kv"; done
    run_deploy_traced "deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0" 2>&1
  )" && WT_RC=0 || WT_RC=$?
  WT_REASON="$(jq -r '.reason // ""' "$d/state" 2>/dev/null || true)"
  WT_LOG="$(cat "$d/logger.txt" 2>/dev/null || true)"
  WT_SENTRY="$(cat "$d/sentry.txt" 2>/dev/null || true)"
  WT_STOPRM="$(cat "$d/stoprm.log" 2>/dev/null || true)"
  WT_PREP_LOG="$(cat "$d/prep.log" 2>/dev/null || true)"
  WT_REAP_LOG="$(cat "$d/reap.log" 2>/dev/null || true)"
  WT_FINDMNT_LOG="$(cat "$d/findmnt.log" 2>/dev/null || true)"
  WT_READYZ_LOG="$(cat "$d/readyz.log" 2>/dev/null || true)"
}

echo "=== worktrees-luks-deploy.test.sh (#13365 PR-3) ==="

# ---------------------------------------------------------------------------
# 1. Host-side findmnt refusal before canary (wrong source + empty source)
# ---------------------------------------------------------------------------
wt_deploy "refuse-canary-sda1" MOCK_FINDMNT_SOURCE="/dev/sda1"
assert_ok "1a. findmnt != /dev/mapper/workspaces before canary aborts with worktrees_luks_not_mounted, emits journald + Sentry, leaves old prod untouched" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "worktrees_luks_not_mounted" ]] \
    && [[ "$3" == *"DEPLOY_ABORT: worktrees_luks_not_mounted"* ]] \
    && printf "%s\n" "$4" | jq -e ".tags.feature == \"workspaces-luks\" and .tags.op == \"workspaces-luks-drift\" and .tags.reason == \"worktrees_luks_not_mounted\"" >/dev/null \
    && [[ "$5" != *"stop --time=12 soleur-web-platform"* ]] \
    && [[ -z "$6" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_SENTRY" "$WT_STOPRM" "$WT_PREP_LOG"

wt_deploy "refuse-canary-empty" MOCK_FINDMNT_SOURCE=""
assert_ok "1b. empty findmnt output before canary fails closed with worktrees_luks_not_mounted" \
  bash -c '[[ "$1" -ne 0 && "$2" == "worktrees_luks_not_mounted" && "$3" == *"source=<empty>"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

# ---------------------------------------------------------------------------
# 2. Host-side findmnt refusal before prod (mid-deploy LUKS unmount)
# ---------------------------------------------------------------------------
wt_deploy "refuse-before-swap" MOCK_FINDMNT_FAIL_ON_MATCH="/prod-" MOCK_FINDMNT_FAIL_SOURCE="/dev/sda1"
assert_ok "2. findmnt refusal before prod aborts with worktrees_luks_not_mounted, preserves old prod (never stopped), and reaps unused canary gen" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "worktrees_luks_not_mounted" ]] \
    && [[ "$3" == *"DEPLOY_ABORT: worktrees_luks_not_mounted phase=prod"* ]] \
    && [[ "$4" != *"stop --time=12 soleur-web-platform"* ]] \
    && [[ "$5" == *"REAP_MODE=single"* ]] \
    && [[ -z "$(ls -A "$6" 2>/dev/null | grep "^canary-" || true)" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_STOPRM" "$WT_REAP_LOG" "$WT_ROOT"

# ---------------------------------------------------------------------------
# 3. First-deploy missing /mnt/data/worktrees: parent checked BEFORE mkdir -p
# ---------------------------------------------------------------------------
WT_PRECREATE_ROOT=0 wt_deploy "first-deploy-missing-root-ok"
assert_ok "3a. first deploy with absent WORKTREE_HOST_ROOT checks parent dir first, creates root, and succeeds" \
  bash -c '
    first_call="$(printf "%s\n" "$3" | head -n 1)"
    [[ "$1" -eq 0 && "$2" == "ok" ]] \
    && [[ "$first_call" == *"--target $(dirname "$4")"* ]] \
    && [[ -d "$4" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_FINDMNT_LOG" "$WT_ROOT"

WT_PRECREATE_ROOT=0 wt_deploy "first-deploy-missing-root-refuse" MOCK_FINDMNT_SOURCE="/dev/sda1"
assert_ok "3b. first deploy with unmounted parent aborts BEFORE creating WORKTREE_HOST_ROOT" \
  bash -c '[[ "$1" -ne 0 && "$2" == "worktrees_luks_not_mounted" && ! -d "$3" ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_ROOT"

# ---------------------------------------------------------------------------
# 4. WORKTREE_HOST_ROOT shape guard refusal
# ---------------------------------------------------------------------------
WT_ROOT_OVERRIDE="$WT_WORK/unsafe-shape/worktrees" wt_deploy "shape-guard-refuse" WORKTREE_HOST_ROOT_ALLOW_UNSAFE=0
unset WT_ROOT_OVERRIDE
assert_ok "4. unsafe WORKTREE_HOST_ROOT without ALLOW_UNSAFE=1 aborts with worktrees_mount_unsafe and zero prep calls" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "worktrees_mount_unsafe" ]] \
    && [[ "$3" == *"WORKTREES_MOUNT_UNSAFE"* ]] \
    && [[ -z "$4" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_OUT" "$WT_PREP_LOG"

# ---------------------------------------------------------------------------
# 5. Canary /internal/readyz refusal (worktrees_on_luks:false, transcripts_on_luks:false, malformed)
#    Must roll back, preserve pre-existing prod-* dir, reap ONLY canary-* dir
# ---------------------------------------------------------------------------
d_c5="$WT_WORK/canary-readyz-wt-false"
mkdir -p "$d_c5/mnt/worktrees/prod-20261201T000000Z-1/claude-projects"
printf 'keep-me-prod\n' > "$d_c5/mnt/worktrees/prod-20261201T000000Z-1/marker.txt"
WT_ROOT_OVERRIDE="$d_c5/mnt/worktrees"
wt_deploy "canary-readyz-wt-false-run" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":false,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}\n503'
unset WT_ROOT_OVERRIDE
assert_ok "5a. canary worktrees_on_luks=false rolls back (canary_worktrees_luks_failed), emits Sentry, reaps ONLY canary-*, preserves prior prod-*" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" ]] \
    && [[ "$3" == *"DEPLOY_ROLLBACK: worktrees_luks_canary_failed"* ]] \
    && printf "%s\n" "$4" | jq -e ".tags.feature == \"workspaces-luks\" and .tags.op == \"workspaces-luks-drift\" and .tags.reason == \"worktrees_luks_canary_failed\"" >/dev/null \
    && [[ -f "$5/prod-20261201T000000Z-1/marker.txt" ]] \
    && [[ -z "$(ls -A "$5" | grep "^canary-" || true)" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_SENTRY" "$d_c5/mnt/worktrees"

wt_deploy "canary-readyz-tr-false" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":false,"transcripts_writable":true}}\n503'
assert_ok "5b. canary transcripts_on_luks=false aborts promotion with canary_worktrees_luks_failed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" ]]' _ "$WT_RC" "$WT_REASON"

wt_deploy "canary-readyz-malformed" MOCK_WORKTREES_READYZ_OUT="not-json"
assert_ok "5c. malformed /internal/readyz body aborts promotion fail-closed with canary_worktrees_luks_failed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"reason=readyz_malformed"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

# ---------------------------------------------------------------------------
# 6. web-2 simulation: HTTP 503 with workspaces_populated:false, all 4 LUKS checks true -> PASS
# ---------------------------------------------------------------------------
wt_deploy "web2-503-populated-false-pass" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":false,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}\n503'
assert_ok "6. web-2 shape (HTTP 503, workspaces_populated=false, all 4 LUKS checks true) passes canary and promotes to prod" \
  bash -c '[[ "$1" -eq 0 && "$2" == "ok" && "$3" == *"WORKTREES_LUKS_CANARY: ok http=503"* && "$4" == *"soleur-web-platform-canary"*"/internal/readyz"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_READYZ_LOG"

# ---------------------------------------------------------------------------
# 7. Pre-PR-3 rollback image: valid readyz JSON without worktrees_on_luks -> probe_absent PASS
# ---------------------------------------------------------------------------
wt_deploy "pre-pr3-rollback-probe-absent" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true}}\n200'
assert_ok "7. pre-PR-3 image without worktrees_on_luks logs probe_absent and allows rollback deploy" \
  bash -c '[[ "$1" -eq 0 && "$2" == "ok" && "$3" == *"WORKTREES_LUKS_CANARY: probe_absent"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

# ---------------------------------------------------------------------------
# 8. Post-swap idempotent reap: deletes first-boot + old prod-* + canary-*, preserves active prod-*,
#    logs reaped_count and freed_bytes > 0; second reap is 0-count idempotent no-op
# ---------------------------------------------------------------------------
d_c8="$WT_WORK/post-swap-reap"
mkdir -p "$d_c8/mnt/worktrees/first-boot/claude-projects" \
         "$d_c8/mnt/worktrees/prod-20261201T000000Z-1/claude-projects"
dd if=/dev/zero of="$d_c8/mnt/worktrees/first-boot/blob.bin" bs=1024 count=4 2>/dev/null
dd if=/dev/zero of="$d_c8/mnt/worktrees/prod-20261201T000000Z-1/blob.bin" bs=1024 count=8 2>/dev/null
WT_ROOT_OVERRIDE="$d_c8/mnt/worktrees"
wt_deploy "post-swap-reap-run"
unset WT_ROOT_OVERRIDE
remaining_dirs="$(ls -A "$d_c8/mnt/worktrees" | tr '\n' ' ' | sed 's/ $//')"
assert_ok "8a. post-swap reap deletes first-boot, old prod-*, and canary-*, preserves active prod-*, logs reaped_count=3 and freed_bytes>0" \
  bash -c '
    [[ "$1" -eq 0 && "$2" == "ok" ]] \
    && [[ ! -e "$4/first-boot" && ! -e "$4/prod-20261201T000000Z-1" ]] \
    && [[ "$5" =~ ^prod-[0-9]{8}T[0-9]{6}Z-[0-9]+$ ]] \
    && [[ "$3" =~ WORKTREES_REAP:\ mode=except\ target=prod-[0-9]{8}T[0-9]{6}Z-[0-9]+\ reaped_count=3\ freed_bytes=([1-9][0-9]*) ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$d_c8/mnt/worktrees" "$remaining_dirs"

# Second reap against the exact same active prod gen must be a 0-count idempotent no-op.
reap2_log="$d_c8/reap2.log"
reap2_rc=0
(
  MOCK_DIR="$(mktemp -d)"
  trap 'rm -rf "$MOCK_DIR"' EXIT
  create_base_mocks "$MOCK_DIR"
  export PATH="$MOCK_DIR:$TEST_PATH_BASE"
  export WORKTREE_HOST_ROOT="$d_c8/mnt/worktrees"
  export WORKTREE_HOST_ROOT_ALLOW_UNSAFE=1
  export MOCK_LOGGER_CAPTURE_FILE="$reap2_log"
  export LOG_TAG="ci-deploy"
  export VERIFIED_REF="ghcr.io/jikig-ai/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  # Source only the function definitions up to the main case dispatch by extracting validate_worktree_host_root + reap_worktrees_generations
  eval "$(awk '/^validate_worktree_host_root\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  eval "$(awk '/^reap_worktrees_generations\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  reap_worktrees_generations except "$remaining_dirs"
) || reap2_rc=$?
reap2_txt="$(cat "$reap2_log" 2>/dev/null || true)"
assert_ok "8b. second except-mode reap is an idempotent 0-count no-op preserving active prod-*" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ "$2" == *"WORKTREES_REAP: mode=except target=${3} reaped_count=0 freed_bytes=0"* ]] \
    && [[ -d "$4/$3" ]]
  ' _ "$reap2_rc" "$reap2_txt" "$remaining_dirs" "$d_c8/mnt/worktrees"

# ---------------------------------------------------------------------------
# 9. production_start_failed preserves earlier prod-* generation
# ---------------------------------------------------------------------------
d_c9="$WT_WORK/prod-start-fail"
mkdir -p "$d_c9/mnt/worktrees/prod-20261201T000000Z-1/claude-projects"
printf 'prior-prod\n' > "$d_c9/mnt/worktrees/prod-20261201T000000Z-1/keep.txt"
WT_ROOT_OVERRIDE="$d_c9/mnt/worktrees"
wt_deploy "prod-start-fail-run" MOCK_DOCKER_RUN_FAIL_PROD=1
unset WT_ROOT_OVERRIDE
rem_c9="$(ls -A "$d_c9/mnt/worktrees" | tr '\n' ' ' | sed 's/ $//')"
assert_ok "9. production_start_failed preserves prior prod-* generation while reaping only failed new canary/prod gens" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "production_start_failed" ]] \
    && [[ "$3" == "prod-20261201T000000Z-1" ]] \
    && [[ -f "$4/prod-20261201T000000Z-1/keep.txt" ]]
  ' _ "$WT_RC" "$WT_REASON" "$rem_c9" "$d_c9/mnt/worktrees"

# ---------------------------------------------------------------------------
# 10. Dockerfile static contract (.claude/projects pre-created + chowned 1001:1001 before USER soleur)
# ---------------------------------------------------------------------------
assert_ok "10. Dockerfile pre-creates /home/soleur/.claude/projects and chowns /home/soleur/.claude to 1001:1001 before USER soleur" \
  awk '
    /mkdir -p \/var\/lib\/soleur\/worktrees/ { mk_wt = NR }
    /chown 1001:1001 \/var\/lib\/soleur\/worktrees/ { ch_wt = NR }
    /mkdir -p \/home\/soleur\/\.claude\/projects/ { mk_cl = NR }
    /chown -R 1001:1001 \/home\/soleur\/\.claude/ { ch_cl = NR }
    /^USER soleur$/ { u = NR }
    END { exit !(mk_wt && ch_wt && mk_cl && ch_cl && u && mk_wt < u && ch_wt < u && mk_cl < u && ch_cl < u && mk_cl < ch_cl) }
  ' "$DOCKERFILE"

# ---------------------------------------------------------------------------
# 11. cloud-init.yml static contract (first-boot dir prep + binds strictly AFTER workspaces_luks_not_mounted gate)
# ---------------------------------------------------------------------------
assert_ok "11. cloud-init.yml creates + chowns 1001:1001 /mnt/data/worktrees/first-boot/claude-projects and binds both mounts AFTER workspaces_luks_not_mounted gate" \
  awk '
    /workspaces_luks_not_mounted/ { gate = NR }
    /mkdir -p.*\/mnt\/data\/worktrees\/first-boot\/claude-projects/ { mk = NR }
    /chown -R deploy:deploy \/mnt\/data/ { ch_dep = NR }
    /chown -R 1001:1001 \/mnt\/data\/worktrees\/first-boot/ { ch_1001 = NR }
    /chmod 0700 \/mnt\/data\/worktrees\/first-boot \/mnt\/data\/worktrees\/first-boot\/claude-projects/ { cm = NR }
    /-v \/mnt\/data\/worktrees\/first-boot:\/var\/lib\/soleur\/worktrees/ { v_wt = NR }
    /-v \/mnt\/data\/worktrees\/first-boot\/claude-projects:\/home\/soleur\/\.claude\/projects/ { v_tr = NR }
    END { exit !(gate && mk && ch_dep && ch_1001 && cm && v_wt && v_tr && gate < mk && mk < ch_dep && ch_dep < ch_1001 && ch_1001 < cm && cm < v_wt && v_wt < v_tr) }
  ' "$CLOUD_INIT"

echo ""
echo "=== worktrees-luks-deploy: ${PASS} passed, ${FAIL} failed (${TOTAL} total) ==="
if (( FAIL > 0 )); then
  exit 1
fi
