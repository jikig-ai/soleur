#!/usr/bin/env bash
# Behavioral + contract + mutation suite for #13365 PR-3a:
# disjoint sibling per-container-generation LUKS worktrees & .claude bind mounts
# (R-PR3-CLAUDE-MOUNT), fail-closed host-side findmnt refusal (including stacked
# mounts under webhook.service), pre-stop & pre-run TOCTOU guards, shape & symlink
# guards, canary /internal/readyz enforcement (including web-2 503/workspaces_populated=false
# compatibility and pre-PR-3b probe_absent fail-closed workspaces_writable check),
# rollback-safe idempotent reaping (preserving non-generation dirs and refusing -u 0
# when LUKS is unmounted), cross-artifact Sentry op-contract check against
# sentry_alert.workspaces_luks_drift, Dockerfile .claude 0700 ownership, and
# cloud-init.yml fresh-boot ordering.
#
# Run: bash apps/web-platform/infra/worktrees-luks-deploy.test.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
DOCKERFILE="$REPO_ROOT/apps/web-platform/Dockerfile"
CLOUD_INIT="$SCRIPT_DIR/cloud-init.yml"
ISSUE_ALERTS_TF="$SCRIPT_DIR/sentry/issue-alerts.tf"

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
# Sets WT_RC, WT_REASON, WT_LOG, WT_SENTRY, WT_STOPRM, WT_PREP_LOG, WT_REAP_LOG,
# WT_FINDMNT_LOG, WT_READYZ_LOG, WT_OUT, WT_ROOT.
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

echo "=== worktrees-luks-deploy.test.sh (#13365 PR-3a) ==="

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
assert_ok "2a. findmnt refusal during prod prep aborts with worktrees_luks_not_mounted, preserves old prod (never stopped), and reaps unused canary/prod gens" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "worktrees_luks_not_mounted" ]] \
    && [[ "$3" == *"DEPLOY_ABORT: worktrees_luks_not_mounted phase=prod"* ]] \
    && [[ "$4" != *"stop --time=12 soleur-web-platform"* ]] \
    && [[ "$5" == *"REAP_MODE=single"* ]] \
    && [[ -z "$(ls -A "$6" 2>/dev/null | grep -E "^(canary|prod)-" || true)" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_STOPRM" "$WT_REAP_LOG" "$WT_ROOT"

# Mid-drain unmount: fail on findmnt call #7 (prod_pre_stop) right after cron drain and BEFORE docker stop!
wt_deploy "refuse-pre-stop" MOCK_FINDMNT_FAIL_AFTER=7 MOCK_FINDMNT_FAIL_SOURCE="/dev/sda1"
assert_ok "2b. prod_pre_stop catches mid-drain LUKS unmount BEFORE docker stop, preserving old prod and skipping -u 0 reap on unmounted rootfs" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "worktrees_luks_not_mounted" ]] \
    && [[ "$3" == *"DEPLOY_ABORT: worktrees_luks_not_mounted phase=prod_pre_stop"* ]] \
    && [[ "$4" != *"stop --time=12 soleur-web-platform"* ]] \
    && [[ -z "$5" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_STOPRM" "$WT_REAP_LOG"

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
# 4. Stacked-mount findmnt (webhook.service ProtectSystem=strict + ReadWritePaths=/mnt/data)
# ---------------------------------------------------------------------------
wt_deploy "stacked-mount-pass" MOCK_FINDMNT_STACKED=1 MOCK_FINDMNT_STACKED_BASE="/dev/mapper/workspaces" MOCK_FINDMNT_SOURCE="/dev/mapper/workspaces"
assert_ok "4a. stacked-mount findmnt (two /dev/mapper/workspaces lines) passes via tail -n 1" \
  bash -c '[[ "$1" -eq 0 && "$2" == "ok" && "$3" == *"WORKTREES_LUKS_CHECK: ok"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

wt_deploy "stacked-mount-top-wrong" MOCK_FINDMNT_STACKED=1 MOCK_FINDMNT_STACKED_BASE="/dev/mapper/workspaces" MOCK_FINDMNT_SOURCE="/dev/sda1"
assert_ok "4b. stacked-mount findmnt whose top kernel-served layer is /dev/sda1 fails closed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "worktrees_luks_not_mounted" && "$3" == *"source=/dev/sda1"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

# ---------------------------------------------------------------------------
# 5. WORKTREE_HOST_ROOT shape guard & symlink refusal
# ---------------------------------------------------------------------------
WT_ROOT_OVERRIDE="$WT_WORK/unsafe-shape/worktrees" wt_deploy "shape-guard-refuse" WORKTREE_HOST_ROOT_ALLOW_UNSAFE=0
unset WT_ROOT_OVERRIDE
assert_ok "5a. unsafe WORKTREE_HOST_ROOT without ALLOW_UNSAFE=1 aborts with worktrees_mount_unsafe and zero prep calls" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "worktrees_mount_unsafe" ]] \
    && [[ "$3" == *"WORKTREES_MOUNT_UNSAFE"* ]] \
    && [[ -z "$4" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_OUT" "$WT_PREP_LOG"

d_sym="$WT_WORK/symlink-root"
mkdir -p "$d_sym/real"
ln -s "$d_sym/real" "$d_sym/worktrees"
WT_ROOT_OVERRIDE="$d_sym/worktrees" WT_PRECREATE_ROOT=0 wt_deploy "symlink-root-refuse"
unset WT_ROOT_OVERRIDE
assert_ok "5b. symlink WORKTREE_HOST_ROOT is refused with worktrees_mount_unsafe and zero prep calls" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "worktrees_mount_unsafe" ]] \
    && [[ "$3" == *"symlink detected"* ]] \
    && [[ -z "$4" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_OUT" "$WT_PREP_LOG"

# ---------------------------------------------------------------------------
# 6. Canary /internal/readyz refusal + web-2 + probe_absent checks
# ---------------------------------------------------------------------------
d_c6="$WT_WORK/canary-readyz-wt-false"
mkdir -p "$d_c6/mnt/worktrees/prod-20261201T000000Z-1/worktrees" "$d_c6/mnt/worktrees/prod-20261201T000000Z-1/claude/projects"
printf 'keep-me-prod\n' > "$d_c6/mnt/worktrees/prod-20261201T000000Z-1/marker.txt"
WT_ROOT_OVERRIDE="$d_c6/mnt/worktrees"
wt_deploy "canary-readyz-wt-false-run" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":false,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}\n503'
unset WT_ROOT_OVERRIDE
assert_ok "6a. canary worktrees_on_luks=false rolls back (canary_worktrees_luks_failed), emits Sentry, reaps ONLY canary-*, preserves prior prod-*" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" ]] \
    && [[ "$3" == *"DEPLOY_ROLLBACK: worktrees_luks_canary_failed"* ]] \
    && printf "%s\n" "$4" | jq -e ".tags.feature == \"workspaces-luks\" and .tags.op == \"workspaces-luks-drift\" and .tags.reason == \"worktrees_luks_canary_failed\"" >/dev/null \
    && [[ -f "$5/prod-20261201T000000Z-1/marker.txt" ]] \
    && [[ -z "$(ls -A "$5" | grep "^canary-" || true)" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_SENTRY" "$d_c6/mnt/worktrees"

wt_deploy "canary-readyz-tr-false" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":false,"transcripts_writable":true}}\n503'
assert_ok "6b. canary transcripts_on_luks=false aborts promotion with canary_worktrees_luks_failed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" ]]' _ "$WT_RC" "$WT_REASON"

wt_deploy "canary-readyz-malformed" MOCK_WORKTREES_READYZ_OUT="not-json"
assert_ok "6c. malformed /internal/readyz body (no newline/http status) aborts promotion fail-closed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"reason=readyz_malformed"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

wt_deploy "canary-readyz-http-500" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":true}}\n500'
assert_ok "6d. unexpected HTTP 500 on /internal/readyz aborts promotion fail-closed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"reason=readyz_unexpected_http http=500"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

wt_deploy "web2-503-populated-false-pass" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":false,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}\n503'
assert_ok "6e. web-2 shape (HTTP 503, workspaces_populated=false, workspaces_writable=true, all 4 LUKS checks true) passes canary and promotes to prod" \
  bash -c '[[ "$1" -eq 0 && "$2" == "ok" && "$3" == *"WORKTREES_LUKS_CANARY: ok http=503 workspaces_writable=true"* && "$4" == *"soleur-web-platform-canary"*"/internal/readyz"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_READYZ_LOG"

wt_deploy "pre-pr3b-probe-absent-pass" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true}}\n200'
assert_ok "6f. pre-PR-3b image without worktrees_on_luks and workspaces_writable=true logs probe_absent warning and allows deploy" \
  bash -c '[[ "$1" -eq 0 && "$2" == "ok" && "$3" == *"WORKTREES_LUKS_CANARY: probe_absent http=200 workspaces_writable=true"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

wt_deploy "pre-pr3b-probe-absent-fail-closed" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":false,"workspaces_populated":false}}\n503'
assert_ok "6g. probe_absent with workspaces_writable=false FAILS closed with canary_worktrees_luks_failed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"reason=probe_absent_workspaces_unwritable"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

# (#13702) has_check == true with workspaces_writable=false MUST roll back even when all 4 worktree/transcript LUKS booleans are true
d_c6h="$WT_WORK/canary-readyz-ws-wr-false"
mkdir -p "$d_c6h/mnt/worktrees/prod-20261201T000000Z-1/worktrees" "$d_c6h/mnt/worktrees/prod-20261201T000000Z-1/claude/projects"
printf 'keep-me-prod-6h\n' > "$d_c6h/mnt/worktrees/prod-20261201T000000Z-1/marker.txt"
WT_ROOT_OVERRIDE="$d_c6h/mnt/worktrees"
wt_deploy "canary-readyz-ws-wr-false-run" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":false,"checks":{"workspaces_writable":false,"workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}\n503'
unset WT_ROOT_OVERRIDE
assert_ok "6h. canary workspaces_writable=false with all 4 LUKS checks true rolls back (canary_worktrees_luks_failed), logs workspaces_writable=false, emits Sentry, reaps ONLY canary-*, preserves prior prod-*" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" ]] \
    && [[ "$3" == *"DEPLOY_ROLLBACK: worktrees_luks_canary_failed"* && "$3" == *"workspaces_writable=false"* ]] \
    && printf "%s\n" "$4" | jq -e ".tags.feature == \"workspaces-luks\" and .tags.op == \"workspaces-luks-drift\" and .tags.reason == \"worktrees_luks_canary_failed\"" >/dev/null \
    && [[ -f "$5/prod-20261201T000000Z-1/marker.txt" ]] \
    && [[ -z "$(ls -A "$5" | grep "^canary-" || true)" ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$WT_SENTRY" "$d_c6h/mnt/worktrees"

# (#13702) Strict boolean jq: string "true" must NOT coerce truthy for workspaces_writable or worktrees_on_luks
wt_deploy "canary-readyz-ws-wr-string-true" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":true,"checks":{"workspaces_writable":"true","workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}\n200'
assert_ok "6i-1. strict boolean jq rejects string \"workspaces_writable\":\"true\" fail-closed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"workspaces_writable=false"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

wt_deploy "canary-readyz-wt-luks-string-true" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":"true","worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}\n200'
assert_ok "6i-2. strict boolean jq rejects string \"worktrees_on_luks\":\"true\" fail-closed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"worktrees_on_luks=false"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

wt_deploy "canary-readyz-wt-wr-string-true" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":"true","transcripts_on_luks":true,"transcripts_writable":true}}\n200'
assert_ok "6i-3. strict boolean jq rejects string \"worktrees_writable\":\"true\" fail-closed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"worktrees_writable=false"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

wt_deploy "canary-readyz-tr-luks-string-true" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":"true","transcripts_writable":true}}\n200'
assert_ok "6i-4. strict boolean jq rejects string \"transcripts_on_luks\":\"true\" fail-closed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"transcripts_on_luks=false"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

wt_deploy "canary-readyz-tr-wr-string-true" \
  MOCK_WORKTREES_READYZ_OUT=$'{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":"true"}}\n200'
assert_ok "6i-5. strict boolean jq rejects string \"transcripts_writable\":\"true\" fail-closed" \
  bash -c '[[ "$1" -ne 0 && "$2" == "canary_worktrees_luks_failed" && "$3" == *"transcripts_writable=false"* ]]' \
  _ "$WT_RC" "$WT_REASON" "$WT_LOG"

# ---------------------------------------------------------------------------
# 7. Post-swap idempotent reap: deletes first-boot + old prod-* + canary-*,
#    preserves active prod-* AND non-generation dirs, logs reaped_count & freed_bytes,
#    verifies 0700 perms on disjoint sibling dirs; second reap is 0-count no-op;
#    reap refuses -u 0 docker run when LUKS is unmounted.
# ---------------------------------------------------------------------------
d_c7="$WT_WORK/post-swap-reap"
mkdir -p "$d_c7/mnt/worktrees/first-boot/worktrees" \
         "$d_c7/mnt/worktrees/prod-20261201T000000Z-1/claude/projects" \
         "$d_c7/mnt/worktrees/unrelated-dir"
dd if=/dev/urandom of="$d_c7/mnt/worktrees/first-boot/blob.bin" bs=1024 count=256 2>/dev/null
dd if=/dev/urandom of="$d_c7/mnt/worktrees/prod-20261201T000000Z-1/blob.bin" bs=1024 count=256 2>/dev/null
printf 'keep-non-gen\n' > "$d_c7/mnt/worktrees/unrelated-dir/keep.txt"
WT_ROOT_OVERRIDE="$d_c7/mnt/worktrees"
wt_deploy "post-swap-reap-run"
unset WT_ROOT_OVERRIDE
active_prod_gen=""
for _p in "$d_c7/mnt/worktrees"/prod-*; do
  if [[ -d "$_p" ]]; then active_prod_gen="$(basename "$_p")"; break; fi
done
assert_ok "7a. post-swap reap deletes first-boot + old prod-* + canary-*, preserves active prod-* AND unrelated-dir, logs reaped_count=3 and numeric freed_bytes" \
  bash -c '
    [[ "$1" -eq 0 && "$2" == "ok" ]] \
    && [[ ! -e "$4/first-boot" && ! -e "$4/prod-20261201T000000Z-1" ]] \
    && [[ -f "$4/unrelated-dir/keep.txt" ]] \
    && [[ "$5" =~ ^prod-[0-9]{8}T[0-9]{6}Z-[0-9]+$ ]] \
    && [[ "$3" =~ WORKTREES_REAP:\ mode=except\ target=prod-[0-9]{8}T[0-9]{6}Z-[0-9]+\ reaped_count=3\ freed_bytes=[0-9]+ ]]
  ' _ "$WT_RC" "$WT_REASON" "$WT_LOG" "$d_c7/mnt/worktrees" "$active_prod_gen"

assert_ok "7b. active prod generation has disjoint sibling dirs (<gen>/worktrees, <gen>/claude/projects) all chmod 0700" \
  bash -c '
    g="$1/$2"
    [[ -d "$g/worktrees" && -d "$g/claude/projects" ]] \
    && [[ "$(stat -c %a "$g")" == "700" ]] \
    && [[ "$(stat -c %a "$g/worktrees")" == "700" ]] \
    && [[ "$(stat -c %a "$g/claude")" == "700" ]] \
    && [[ "$(stat -c %a "$g/claude/projects")" == "700" ]]
  ' _ "$d_c7/mnt/worktrees" "$active_prod_gen"

# Second reap against the exact same active prod gen must be a 0-count idempotent no-op.
reap2_log="$d_c7/reap2.log"
reap2_rc=0
(
  MOCK_DIR="$(mktemp -d)"
  trap 'rm -rf "$MOCK_DIR"' EXIT
  create_base_mocks "$MOCK_DIR"
  export PATH="$MOCK_DIR:$TEST_PATH_BASE"
  export WORKTREE_HOST_ROOT="$d_c7/mnt/worktrees"
  export WORKTREE_HOST_ROOT_ALLOW_UNSAFE=1
  export WORKTREES_LUKS_EXPECTED_SOURCE="/dev/mapper/workspaces"
  export FINDMNT_BIN="findmnt"
  export MOCK_LOGGER_CAPTURE_FILE="$reap2_log"
  export LOG_TAG="ci-deploy"
  export VERIFIED_REF="ghcr.io/jikig-ai/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  eval "$(awk '/^validate_worktree_host_root\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  eval "$(awk '/^reap_worktrees_generations\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  reap_worktrees_generations except "$active_prod_gen"
) || reap2_rc=$?
reap2_txt="$(cat "$reap2_log" 2>/dev/null || true)"
assert_ok "7c. second except-mode reap is an idempotent 0-count no-op preserving active prod-* and unrelated-dir" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ "$2" == *"WORKTREES_REAP: mode=except target=${3} reaped_count=0 freed_bytes=0"* ]] \
    && [[ -d "$4/$3" && -f "$4/unrelated-dir/keep.txt" ]]
  ' _ "$reap2_rc" "$reap2_txt" "$active_prod_gen" "$d_c7/mnt/worktrees"

# Reap refuses -u 0 docker run when LUKS is unmounted!
reap_unm_log="$d_c7/reap-unmounted.log"
reap_unm_docker="$d_c7/reap-unmounted-docker.log"
mkdir -p "$d_c7/mnt/worktrees/canary-20261201T000000Z-99"
reap_unm_rc=0
(
  MOCK_DIR="$(mktemp -d)"
  trap 'rm -rf "$MOCK_DIR"' EXIT
  create_base_mocks "$MOCK_DIR"
  export PATH="$MOCK_DIR:$TEST_PATH_BASE"
  export WORKTREE_HOST_ROOT="$d_c7/mnt/worktrees"
  export WORKTREE_HOST_ROOT_ALLOW_UNSAFE=1
  export WORKTREES_LUKS_EXPECTED_SOURCE="/dev/mapper/workspaces"
  export FINDMNT_BIN="findmnt"
  export MOCK_FINDMNT_SOURCE="/dev/sda1"
  export MOCK_LOGGER_CAPTURE_FILE="$reap_unm_log"
  export MOCK_WORKTREES_REAP_LOG="$reap_unm_docker"
  export LOG_TAG="ci-deploy"
  export VERIFIED_REF="ghcr.io/jikig-ai/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  eval "$(awk '/^validate_worktree_host_root\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  eval "$(awk '/^reap_worktrees_generations\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
  reap_worktrees_generations single "canary-20261201T000000Z-99"
) || reap_unm_rc=$?
reap_unm_txt="$(cat "$reap_unm_log" 2>/dev/null || true)"
reap_unm_dkr="$(cat "$reap_unm_docker" 2>/dev/null || true)"
assert_ok "7d. reap_worktrees_generations refuses -u 0 docker run when LUKS is unmounted" \
  bash -c '
    [[ "$1" -ne 0 ]] \
    && [[ "$2" == *"WORKTREES_REAP_WARN: refusing reap — LUKS not mounted"* ]] \
    && [[ -z "$3" ]] \
    && [[ -d "$4/canary-20261201T000000Z-99" ]]
  ' _ "$reap_unm_rc" "$reap_unm_txt" "$reap_unm_dkr" "$d_c7/mnt/worktrees"

# ---------------------------------------------------------------------------
# 7e-7h. (#13975 D1) except-mode reap RETAINS a generation holding a backup-pending
#    marker at <gen>/worktrees/.soleur-markers/<ws>/backup-pending-<hash> (the app
#    container mounts <gen>/worktrees as WORKTREE_ROOT), retains on a probe error
#    (fail closed), still reaps unmarked generations, logs retained_count, and emits
#    generation_retained_backup_pending at warning (error at >= 3 retained).
# ---------------------------------------------------------------------------
REAPX_ACTIVE="prod-20261210T000000Z-5"
# reap_except_fixture <dir> [KEY=VAL...]: runs except-mode reap against <dir>/mnt/worktrees.
# Sets REAPX_RC, REAPX_LOG, REAPX_SENTRY, REAPX_ROOT.
reap_except_fixture() {
  local d="$1"; shift
  REAPX_ROOT="$d/mnt/worktrees"
  REAPX_RC=0
  mkdir -p "$REAPX_ROOT/$REAPX_ACTIVE/worktrees"
  (
    MOCK_DIR="$(mktemp -d)"
    trap 'rm -rf "$MOCK_DIR"' EXIT
    create_base_mocks "$MOCK_DIR"
    export PATH="$MOCK_DIR:$TEST_PATH_BASE"
    export WORKTREE_HOST_ROOT="$REAPX_ROOT"
    export WORKTREE_HOST_ROOT_ALLOW_UNSAFE=1
    export WORKTREES_LUKS_EXPECTED_SOURCE="/dev/mapper/workspaces"
    export FINDMNT_BIN="findmnt"
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"
    export MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"
    export SENTRY_INGEST_DOMAIN="sentry.invalid" SENTRY_PROJECT_ID="1" SENTRY_PUBLIC_KEY="test-key"
    export LOG_TAG="ci-deploy" HOST_ID="web-test"
    export VERIFIED_REF="ghcr.io/jikig-ai/soleur-web-platform@sha256:0000000000000000000000000000000000000000000000000000000000000000"
    # shellcheck disable=SC2163
    for kv in "$@"; do export "$kv"; done
    eval "$(awk '/^validate_worktree_host_root\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
    eval "$(awk '/^worktrees_luks_emit\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
    eval "$(awk '/^reap_worktrees_generations\(\) \{/,/^\}/' "$DEPLOY_SCRIPT")"
    reap_worktrees_generations except "$REAPX_ACTIVE"
  ) || REAPX_RC=$?
  REAPX_LOG="$(cat "$d/logger.txt" 2>/dev/null || true)"
  REAPX_SENTRY="$(cat "$d/sentry.txt" 2>/dev/null || true)"
}

# Generation names carry a RECENT timestamp so the 30-day review bound (CLO M3) does not fire on them.
RECENT_TS="$(date -u +%Y%m%dT%H%M%SZ)"

# Fixture: one marked generation (CLO M1 KEEP list), one carrying only an overlay-pending marker, one with no marker dir.
d_c7e="$WT_WORK/reap-backup-pending"
g7e="$d_c7e/mnt/worktrees/prod-${RECENT_TS}-1"
mkdir -p "$g7e/worktrees/.soleur-markers/ws-a" "$g7e/worktrees/.soleur-markers/ws-b" \
         "$g7e/worktrees/ws-a" "$g7e/worktrees/ws-b" "$g7e/worktrees/ws-c" \
         "$g7e/worktrees/.dsar-export-ws-a-0001" "$g7e/worktrees/.soleur-push/run-a-b/push.git" "$g7e/claude/projects/-var-lib-soleur-worktrees-ws-b" \
         "$d_c7e/mnt/worktrees/canary-${RECENT_TS}-2/worktrees/.soleur-markers/ws-b" \
         "$d_c7e/mnt/worktrees/first-boot/worktrees/ws-c"
printf 'm\n' > "$g7e/worktrees/.soleur-markers/ws-a/backup-pending-0a1b"
printf 'm\n' > "$g7e/worktrees/.soleur-markers/ws-b/overlay-pending-0b1c"
printf 'w\n' > "$g7e/worktrees/ws-a/unsaved.txt"
printf 'm\n' > "$d_c7e/mnt/worktrees/canary-${RECENT_TS}-2/worktrees/.soleur-markers/ws-b/overlay-pending-0c2d"
reap_except_fixture "$d_c7e"
assert_ok "7e. except-mode reap RETAINS a generation with <gen>/worktrees/.soleur-markers/<ws>/backup-pending-*, logs retained_count=1, emits generation_retained_backup_pending at warning" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -f "$4/prod-$5-1/worktrees/.soleur-markers/ws-a/backup-pending-0a1b" ]] \
    && [[ -d "$4/prod-20261210T000000Z-5" ]] \
    && [[ "$2" == *"retained_count=1 pruned_count=6 retained=prod-$5-1:marked"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=warning"*"pruned_count=6 stale_count=0"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"warning\" and .tags.op == \"workspaces-luks-drift\"" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$REAPX_ROOT" "$RECENT_TS"

assert_ok "7e2. (CLO M1) the retained generation keeps ONLY the marked ws and its marker dir: no claude dir, no unmarked ws (ws-b, ws-c), no marker dir of ws-b, no .dsar-export-*, no .soleur-push (#14597)" \
  bash -c '
    g="$1"
    [[ -f "$g/worktrees/ws-a/unsaved.txt" && -d "$g/worktrees/.soleur-markers/ws-a" ]] \
    && [[ ! -e "$g/claude" ]] \
    && [[ ! -e "$g/worktrees/ws-b" && ! -e "$g/worktrees/ws-c" && ! -e "$g/worktrees/.soleur-markers/ws-b" ]] \
    && [[ -z "$(find "$g" -name ".dsar-export-*")" ]] \
    && [[ "$(ls -A "$g")" == "worktrees" ]] \
    && [[ "$(ls -A "$g/worktrees" | tr "\n" " ")" == ".soleur-markers ws-a " ]] \
    && [[ "$(ls -A "$g/worktrees/.soleur-markers")" == "ws-a" ]]
  ' _ "$g7e"

assert_ok "7f. except-mode reap still deletes unmarked generations (no marker dir; overlay-pending only) and counts them: reaped_count=2 retained_count=1" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ ! -e "$3/canary-$4-2" && ! -e "$3/first-boot" ]] \
    && [[ "$2" =~ WORKTREES_REAP:\ mode=except\ target=prod-20261210T000000Z-5\ reaped_count=2\ freed_bytes=[0-9]+\ retained_count=1\ pruned_count=6 ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_ROOT" "$RECENT_TS"

# Probe failure. Per ws: a `find` that errors (shadowed in the reap container's PATH) keeps THAT ws and its marker
# dir (fail closed) while the generation's other content is still pruned. Per generation: a .soleur-markers that
# is a regular file is probe_failed and keeps every working copy (CLO G1: its claude dir still goes). A generation with NO marker dir is still reaped
# (the marker probe never runs there), so fail-closed is scoped to generations that carry markers.
d_c7g="$WT_WORK/reap-probe-failure"
g7g_ws="$d_c7g/mnt/worktrees/prod-${RECENT_TS}-3"
g7g_pf="$d_c7g/mnt/worktrees/canary-${RECENT_TS}-4"
mkdir -p "$g7g_ws/worktrees/.soleur-markers/ws-d" "$g7g_ws/worktrees/ws-d" "$g7g_ws/worktrees/ws-x" "$g7g_ws/claude/projects" \
         "$g7g_pf/worktrees/ws-y" "$g7g_pf/claude/projects" \
         "$d_c7g/mnt/worktrees/first-boot/worktrees" \
         "$d_c7g/failbin"
printf 'm\n' > "$g7g_ws/worktrees/.soleur-markers/ws-d/backup-pending-0d4e"
printf 'not-a-dir\n' > "$g7g_pf/worktrees/.soleur-markers"
printf '#!/bin/sh\necho "find: Input/output error (mock)" >&2\nexit 1\n' > "$d_c7g/failbin/find"
chmod +x "$d_c7g/failbin/find"
reap_except_fixture "$d_c7g" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7g/failbin"
assert_ok "7g. a marker probe that errors keeps that ws (ws_probe_failed: ws-d + its marker dir kept, ws-x and claude pruned); .soleur-markers not a directory keeps that generation's working copies, claude pruned (probe_failed); an unmarked generation is still reaped; level=error" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$3/worktrees/ws-d" && -f "$3/worktrees/.soleur-markers/ws-d/backup-pending-0d4e" ]] \
    && [[ ! -e "$3/worktrees/ws-x" && ! -e "$3/claude" ]] \
    && [[ -f "$4/worktrees/.soleur-markers" && -d "$4/worktrees/ws-y" && ! -e "$4/claude" ]] \
    && [[ ! -e "$5/first-boot" ]] \
    && [[ "$2" == *"reaped_count=1 "* ]] \
    && [[ "$2" == *"retained_count=2 pruned_count=3 "* ]] \
    && [[ "$2" == *"$(basename "$4"):probe_failed"* && "$2" == *"$(basename "$3"):ws_probe_failed"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7g_ws" "$g7g_pf" "$REAPX_ROOT"

# probe_failed (CLO G1, 2026-12-13): the reap keeps every working copy and .soleur-markers whole (fail closed) but
# deletes every other top-level entry of the generation (all of <gen>/claude) and every .dsar-export-* it can list.
# g7i: .soleur-markers is a regular file, worktrees is listable. g7i_wf: worktrees itself is a regular file (kept;
# claude still goes). Both page at error level although fewer than 3 generations are retained (CLO M1).
d_c7i="$WT_WORK/reap-probe-failed-alone"
g7i="$d_c7i/mnt/worktrees/prod-${RECENT_TS}-8"
g7i_wf="$d_c7i/mnt/worktrees/canary-${RECENT_TS}-9"
mkdir -p "$g7i/claude/projects/-var-lib-soleur-worktrees-ws-p" "$g7i/worktrees/ws-p" "$g7i/worktrees/ws-q" \
         "$g7i/worktrees/.dsar-export-ws-p-0001" "$g7i/worktrees/.soleur-push/run-a-b/push.git" "$g7i_wf/claude/projects"
printf 'w\n' > "$g7i/worktrees/ws-p/unsaved.txt"
printf 'r\n' > "$g7i/claude/projects/-var-lib-soleur-worktrees-ws-p/s.jsonl"
printf 'x\n' > "$g7i/stray"
printf 'not-a-dir\n' > "$g7i/worktrees/.soleur-markers"
printf 'not-a-dir\n' > "$g7i_wf/worktrees"
reap_except_fixture "$d_c7i"
assert_ok "7i. (CLO G1) a probe_failed generation has no claude, no other top-level entry, no .dsar-export-* and no .soleur-push (#14597); its working copies and .soleur-markers are intact; a non-directory worktrees is kept; pruned_count=5; generation_retained_backup_pending at level=error (journald + Sentry)" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -f "$4/worktrees/ws-p/unsaved.txt" && -d "$4/worktrees/ws-q" && -f "$4/worktrees/.soleur-markers" ]] \
    && [[ ! -e "$4/claude" && ! -e "$4/stray" && ! -e "$4/worktrees/.soleur-push" && -z "$(find "$4" -name ".dsar-export-*")" ]] \
    && [[ "$(ls -A "$4")" == "worktrees" ]] \
    && [[ "$(ls -A "$5")" == "worktrees" && -f "$5/worktrees" ]] \
    && [[ "$2" == *"reaped_count=0 freed_bytes="*" retained_count=2 pruned_count=5 "* ]] \
    && [[ "$2" == *"$(basename "$4"):probe_failed"* && "$2" == *"$(basename "$5"):probe_failed"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"error\"" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$g7i" "$g7i_wf"

# A failed delete in one probe_failed generation removes nothing more from it and does not stop the pass: the
# shadowed rm fails only on the canary generation's claude dir, so its later "stray" entry stays, while the prod
# generation (listed after it) still loses its claude dir. The reap exits 0 and pages.
d_c7i2="$WT_WORK/reap-probe-failed-rm-fails"
g7i2_a="$d_c7i2/mnt/worktrees/canary-${RECENT_TS}-14"
g7i2_b="$d_c7i2/mnt/worktrees/prod-${RECENT_TS}-15"
mkdir -p "$g7i2_a/claude/projects" "$g7i2_a/worktrees/ws-r" "$g7i2_b/claude/projects" "$g7i2_b/worktrees/ws-r" "$d_c7i2/failbin"
printf 'x\n' > "$g7i2_a/stray"
for _g in "$g7i2_a" "$g7i2_b"; do printf 'not-a-dir\n' > "$_g/worktrees/.soleur-markers"; done
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */canary-*/claude) echo "rm: Input/output error (mock)" >&2; exit 1;; esac; done\nexec /bin/rm "$@"\n' > "$d_c7i2/failbin/rm"
chmod +x "$d_c7i2/failbin/rm"
reap_except_fixture "$d_c7i2" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7i2/failbin"
assert_ok "7i2. (CLO G1) a failed delete in a probe_failed generation removes nothing more from it (stray kept), keeps it as delete_failed, and the pass continues (the next generation's claude deleted); rc=0, delete_failed_count=1, level=error" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$3/claude" && -f "$3/stray" && -d "$3/worktrees/ws-r" ]] \
    && [[ ! -e "$4/claude" && -d "$4/worktrees/ws-r" ]] \
    && [[ "$2" == *"retained_count=2 pruned_count=1 "* ]] \
    && [[ "$2" == *"$(basename "$3"):delete_failed"* && "$2" == *"$(basename "$4"):probe_failed"* ]] \
    && [[ "$2" =~ WORKTREES_REAP:\ [^$'"'"'\n'"'"']*\ delete_failed_count=1 ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"delete_failed_count=1"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7i2_a" "$g7i2_b"

# A failed delete in the worktrees stage of a probe_failed generation (its .dsar-export-* copy) stops that
# generation BEFORE the top-level stage: its claude dir and stray entry stay. The prod generation listed after it is
# still pruned (its .dsar-export-* and claude go). Removing `st=1` from that stage's loop reds this row.
d_c7i3="$WT_WORK/reap-probe-failed-dsar-rm-fails"
g7i3_a="$d_c7i3/mnt/worktrees/canary-${RECENT_TS}-18"
g7i3_b="$d_c7i3/mnt/worktrees/prod-${RECENT_TS}-19"
mkdir -p "$g7i3_a/claude/projects" "$g7i3_a/worktrees/ws-w" "$g7i3_a/worktrees/.dsar-export-ws-w-0001" \
         "$g7i3_b/claude/projects" "$g7i3_b/worktrees/ws-w" "$g7i3_b/worktrees/.dsar-export-ws-w-0002" "$d_c7i3/failbin"
printf 'x\n' > "$g7i3_a/stray"
for _g in "$g7i3_a" "$g7i3_b"; do printf 'not-a-dir\n' > "$_g/worktrees/.soleur-markers"; done
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */canary-*/worktrees/.dsar-export-*) echo "rm: Input/output error (mock)" >&2; exit 1;; esac; done\nexec /bin/rm "$@"\n' > "$d_c7i3/failbin/rm"
chmod +x "$d_c7i3/failbin/rm"
reap_except_fixture "$d_c7i3" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7i3/failbin"
assert_ok "7i3. (CLO G1) a failed .dsar-export-* delete in a probe_failed generation keeps its claude dir and stray entry (nothing more removed), retained as delete_failed; the next generation loses its .dsar-export-* and claude; rc=0, delete_failed_count=1, level=error (journald + Sentry)" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$4/claude" && -f "$4/stray" && -d "$4/worktrees/ws-w" && -d "$4/worktrees/.dsar-export-ws-w-0001" ]] \
    && [[ ! -e "$5/claude" && ! -e "$5/worktrees/.dsar-export-ws-w-0002" && -d "$5/worktrees/ws-w" ]] \
    && [[ "$2" == *"retained_count=2 pruned_count=2 "* ]] \
    && [[ "$2" == *"$(basename "$4"):delete_failed"* && "$2" == *"$(basename "$5"):probe_failed"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"delete_failed_count=1"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"error\" and (.extra.detail | contains(\"delete_failed_count=1\"))" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$g7i3_a" "$g7i3_b"

# A failed delete in a MARKED generation (its claude dir, the first top-level entry) used to run bare under the
# container's `set -eu` and abort the whole reap: later generations skipped, no summary, no page. Now it stops that
# generation only (its unmarked ws-n and .dsar-export-* stay: nothing more removed), keeps it as delete_failed, and
# the unmarked prod generation listed after it is still reaped whole.
d_c7l="$WT_WORK/reap-marked-rm-fails"
g7l_m="$d_c7l/mnt/worktrees/canary-${RECENT_TS}-16"
g7l_u="$d_c7l/mnt/worktrees/prod-${RECENT_TS}-17"
mkdir -p "$g7l_m/claude/projects" "$g7l_m/worktrees/.soleur-markers/ws-m" "$g7l_m/worktrees/ws-m" "$g7l_m/worktrees/ws-n" \
         "$g7l_m/worktrees/.dsar-export-ws-m-0001" "$g7l_u/claude/projects" "$g7l_u/worktrees/ws-u" "$d_c7l/failbin"
printf 'm\n' > "$g7l_m/worktrees/.soleur-markers/ws-m/backup-pending-0a7c"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */canary-*/claude) echo "rm: Input/output error (mock)" >&2; exit 1;; esac; done\nexec /bin/rm "$@"\n' > "$d_c7l/failbin/rm"
chmod +x "$d_c7l/failbin/rm"
reap_except_fixture "$d_c7l" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7l/failbin"
assert_ok "7l. a failed delete in a MARKED generation keeps it (reason delete_failed, nothing more removed) and the pass continues: the later unmarked generation is reaped; rc=0, delete_failed_count=1, level=error (journald + Sentry)" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$4/claude" && -f "$4/worktrees/.soleur-markers/ws-m/backup-pending-0a7c" && -d "$4/worktrees/ws-m" ]] \
    && [[ -d "$4/worktrees/ws-n" && -d "$4/worktrees/.dsar-export-ws-m-0001" ]] \
    && [[ ! -e "$5" ]] \
    && [[ "$2" == *"reaped_count=1 freed_bytes="*" retained_count=1 pruned_count=0 retained=$(basename "$4"):delete_failed delete_failed_count=1"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"delete_failed_count=1"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"error\" and (.extra.detail | contains(\"delete_failed_count=1\"))" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$g7l_m" "$g7l_u"

# A MARKED generation the reap cannot list (CLO ruling H2 C2): the `"$d"/*` loop would silently match nothing and
# skip <gen>/claude. The arm now lists the generation first; on failure nothing is removed from it, it counts in
# delete_failed_count, and the page is at error. The later unmarked generation is still reaped.
d_c7o="$WT_WORK/reap-marked-unlistable"
g7o_m="$d_c7o/mnt/worktrees/canary-${RECENT_TS}-23"
g7o_u="$d_c7o/mnt/worktrees/prod-${RECENT_TS}-24"
mkdir -p "$g7o_m/claude/projects" "$g7o_m/worktrees/.soleur-markers/ws-m" "$g7o_m/worktrees/ws-m" "$g7o_m/worktrees/ws-n" \
         "$g7o_u/claude/projects" "$d_c7o/failbin"
printf 'm\n' > "$g7o_m/worktrees/.soleur-markers/ws-m/backup-pending-0c9e"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */canary-*-23) echo "ls: Input/output error (mock)" >&2; exit 2;; esac; done\nexec /bin/ls "$@"\n' > "$d_c7o/failbin/ls"
chmod +x "$d_c7o/failbin/ls"
reap_except_fixture "$d_c7o" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7o/failbin"
assert_ok "7o. (CLO H2 C2) a marked generation that cannot be listed loses nothing (claude, unmarked ws-n stay), counts in delete_failed_count=1 and pages at level=error; the later unmarked generation is reaped" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$4/claude" && -d "$4/worktrees/ws-n" && -f "$4/worktrees/.soleur-markers/ws-m/backup-pending-0c9e" ]] \
    && [[ ! -e "$5" ]] \
    && [[ "$2" == *"reaped_count=1 freed_bytes="*" retained_count=1 pruned_count=0 retained=$(basename "$4"):marked delete_failed_count=1"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"delete_failed_count=1"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"error\"" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$g7o_m" "$g7o_u"

# An except-mode reap container that exits non-zero did not finish its pass: which generations were kept is
# unknown, so it pages at error (not only the journald WORKTREES_REAP_WARN line).
d_c7m="$WT_WORK/reap-container-fails"
mkdir -p "$d_c7m/mnt/worktrees/canary-${RECENT_TS}-20/worktrees"
reap_except_fixture "$d_c7m" "MOCK_WORKTREES_REAP_FAIL=1"
assert_ok "7m. an except-mode reap container exiting non-zero pages generation_retained_backup_pending at level=error (reap_rc=, retained=unknown) besides WORKTREES_REAP_WARN; the function returns 1" \
  bash -c '
    [[ "$1" -eq 1 ]] \
    && [[ "$2" == *"WORKTREES_REAP_WARN: reap exited non-zero mode=except"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error mode=except target=prod-20261210T000000Z-5 reap_rc=1 retained=unknown"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"error\"" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY"

# Erasure (CLO M2): a tombstone in the ACTIVE generation's .soleur-markers/.erased deletes every retained copy of
# that ws, marker or not: in a marked generation (another marked ws stays), in a generation where it was the only
# marked ws (the whole generation goes), and in a probe_failed generation (that ws goes, with its claude dir: CLO G1).
d_c7j="$WT_WORK/reap-tombstone"
tomb_t="$(printf '%s' ws-t | sha256sum | cut -c1-64)"
g7j_mix="$d_c7j/mnt/worktrees/prod-${RECENT_TS}-10"
g7j_only="$d_c7j/mnt/worktrees/prod-${RECENT_TS}-11"
g7j_pf="$d_c7j/mnt/worktrees/canary-${RECENT_TS}-12"
mkdir -p "$d_c7j/mnt/worktrees/$REAPX_ACTIVE/worktrees/.soleur-markers/.erased" \
         "$g7j_mix/worktrees/.soleur-markers/ws-t" "$g7j_mix/worktrees/.soleur-markers/ws-u" "$g7j_mix/worktrees/ws-t" "$g7j_mix/worktrees/ws-u" \
         "$g7j_only/worktrees/.soleur-markers/ws-t" "$g7j_only/worktrees/ws-t" \
         "$g7j_pf/worktrees/ws-t" "$g7j_pf/worktrees/ws-v" "$g7j_pf/claude/projects"
: > "$d_c7j/mnt/worktrees/$REAPX_ACTIVE/worktrees/.soleur-markers/.erased/$tomb_t"
for _g in "$g7j_mix" "$g7j_only"; do printf 'm\n' > "$_g/worktrees/.soleur-markers/ws-t/backup-pending-0f5a"; done
printf 'm\n' > "$g7j_mix/worktrees/.soleur-markers/ws-u/backup-pending-0f5b"
printf 'not-a-dir\n' > "$g7j_pf/worktrees/.soleur-markers"
reap_except_fixture "$d_c7j"
assert_ok "7j. (CLO M2) a tombstoned ws is deleted from every retained generation, marked or probe_failed; a generation left with no marked ws is reaped whole; the active generation's tombstone stays" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ ! -e "$3/worktrees/ws-t" && ! -e "$3/worktrees/.soleur-markers/ws-t" ]] \
    && [[ -d "$3/worktrees/ws-u" && -f "$3/worktrees/.soleur-markers/ws-u/backup-pending-0f5b" ]] \
    && [[ ! -e "$4" ]] \
    && [[ ! -e "$5/worktrees/ws-t" && -d "$5/worktrees/ws-v" && ! -e "$5/claude" && -f "$5/worktrees/.soleur-markers" ]] \
    && [[ -f "$6/$7" ]] \
    && [[ "$2" == *"reaped_count=1 "* && "$2" == *"retained_count=2 pruned_count=4 "* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7j_mix" "$g7j_only" "$g7j_pf" "$d_c7j/mnt/worktrees/$REAPX_ACTIVE/worktrees/.soleur-markers/.erased" "$tomb_t"

# Tombstone carry-forward (CLO ruling H2 C1), two passes. Pass 1: the tombstone for ws-z lives in an unmarked canary
# generation (T, reaped whole) and ws-z's copy lives in a marked prod generation (R) whose delete of it fails. T and its
# tombstone are gone, so the pass writes the hash into the ACTIVE generation's .erased (as 1001:1001). Pass 2, rm
# working: the carried tombstone still reaches R's ws-z. Dropping the carry-forward reds both rows.
d_c7n="$WT_WORK/reap-tombstone-carry"
tomb_z="$(printf '%s' ws-z | sha256sum | cut -c1-64)"
g7n_t="$d_c7n/mnt/worktrees/canary-${RECENT_TS}-21"
g7n_r="$d_c7n/mnt/worktrees/prod-${RECENT_TS}-22"
a7n_e="$d_c7n/mnt/worktrees/$REAPX_ACTIVE/worktrees/.soleur-markers/.erased"
mkdir -p "$g7n_t/worktrees/.soleur-markers/.erased" "$g7n_r/worktrees/.soleur-markers/ws-z" "$g7n_r/worktrees/.soleur-markers/ws-y" \
         "$g7n_r/worktrees/ws-z" "$g7n_r/worktrees/ws-y" "$d_c7n/failbin"
: > "$g7n_t/worktrees/.soleur-markers/.erased/$tomb_z"
for _w in ws-z ws-y; do printf 'm\n' > "$g7n_r/worktrees/.soleur-markers/$_w/backup-pending-0b8d"; done
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */prod-*/worktrees/ws-z) echo "rm: Input/output error (mock)" >&2; exit 1;; esac; done\nexec /bin/rm "$@"\n' > "$d_c7n/failbin/rm"
# The runner is not root: record the in-container chown instead of running it.
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$d_c7n/chown.log" > "$d_c7n/failbin/chown"
chmod +x "$d_c7n/failbin/rm" "$d_c7n/failbin/chown"
reap_except_fixture "$d_c7n" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7n/failbin"
assert_ok "7n. (CLO H2 C1) pass 1: T (holding the tombstone) is reaped, R's tombstoned ws-z stays after its delete fails, and the hash is carried to the active generation's .erased (created .soleur-markers and .erased 0700, file 0600, chown -h 1001:1001); delete_failed_count=1, level=error" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ ! -e "$3" && -d "$4/worktrees/ws-z" && -d "$4/worktrees/ws-y" ]] \
    && [[ -f "$5/$6" && "$(stat -c %a "$5/$6")" == 600 ]] \
    && [[ "$(stat -c %a "$5")" == 700 && "$(stat -c %a "$(dirname "$5")")" == 700 ]] \
    && grep -qxF -- "-h 1001:1001 $5/$6" "$7" \
    && [[ "$2" == *"$(basename "$4"):delete_failed delete_failed_count=1"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"delete_failed_count=1"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7n_t" "$g7n_r" "$a7n_e" "$tomb_z" "$d_c7n/chown.log"
: > "$d_c7n/logger.txt"; : > "$d_c7n/sentry.txt"
reap_except_fixture "$d_c7n"
assert_ok "7n2. (CLO H2 C1) pass 2 with a working rm: the carried tombstone deletes R's ws-z and its marker dir; ws-y (marked) stays; delete_failed_count=0" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ ! -e "$3/worktrees/ws-z" && ! -e "$3/worktrees/.soleur-markers/ws-z" ]] \
    && [[ -d "$3/worktrees/ws-y" && -f "$3/worktrees/.soleur-markers/ws-y/backup-pending-0b8d" ]] \
    && [[ "$2" == *"retained=$(basename "$3"):marked delete_failed_count=0"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7n_r"

# J1 (CTO esc2), two passes: R's worktrees cannot be listed (an `ls` shim failing only on R's worktrees, end-anchored
# so it misses the active generation and every .erased), so R is probe_failed and its tombstone stage is skipped. The
# skip now counts in delete_failed_count, so the hash written ahead of the loop to the active .erased is not dropped.
# Pass 2, ls working: the carried tombstone reaches R's ws-z. Removing the probe_failed arm's unlistable-worktrees
# count reds pass 1 (the failure-free drop removes the hash).
d_c7n3="$WT_WORK/reap-tombstone-unlistable-wt"
g7n3_t="$d_c7n3/mnt/worktrees/canary-${RECENT_TS}-25"
g7n3_r="$d_c7n3/mnt/worktrees/prod-${RECENT_TS}-26"
a7n3_e="$d_c7n3/mnt/worktrees/$REAPX_ACTIVE/worktrees/.soleur-markers/.erased"
mkdir -p "$g7n3_t/worktrees/.soleur-markers/.erased" "$g7n3_r/worktrees/.soleur-markers/ws-z" "$g7n3_r/worktrees/.soleur-markers/ws-y" \
         "$g7n3_r/worktrees/ws-z" "$g7n3_r/worktrees/ws-y" "$g7n3_r/claude/projects" "$d_c7n3/failbin"
: > "$g7n3_t/worktrees/.soleur-markers/.erased/$tomb_z"
for _w in ws-z ws-y; do printf 'm\n' > "$g7n3_r/worktrees/.soleur-markers/$_w/backup-pending-0b9d"; done
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */%s/worktrees) echo "ls: Input/output error (mock)" >&2; exit 2;; esac; done\nexec /bin/ls "$@"\n' "$(basename "$g7n3_r")" > "$d_c7n3/failbin/ls"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$d_c7n3/chown.log" > "$d_c7n3/failbin/chown"
chmod +x "$d_c7n3/failbin/ls" "$d_c7n3/failbin/chown"
reap_except_fixture "$d_c7n3" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7n3/failbin"
assert_ok "7n3. (J1) pass 1: R's worktrees cannot be listed: T is reaped, R's ws-z stays, R's claude goes, the hash is in the active .erased; delete_failed_count=1, level=error" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ ! -e "$3" && -d "$4/worktrees/ws-z" && -d "$4/worktrees/ws-y" && ! -e "$4/claude" ]] \
    && [[ -f "$5/$6" ]] \
    && [[ "$2" == *"retained=$(basename "$4"):probe_failed delete_failed_count=1"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"delete_failed_count=1"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7n3_t" "$g7n3_r" "$a7n3_e" "$tomb_z"
: > "$d_c7n3/logger.txt"; : > "$d_c7n3/sentry.txt"
reap_except_fixture "$d_c7n3"
assert_ok "7n3b. (J1) pass 2 with a working ls: the carried tombstone deletes R's ws-z and its marker dir; delete_failed_count=0" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ ! -e "$3/worktrees/ws-z" && ! -e "$3/worktrees/.soleur-markers/ws-z" ]] \
    && [[ -d "$3/worktrees/ws-y" ]] \
    && [[ "$2" == *"retained=$(basename "$3"):marked delete_failed_count=0"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7n3_r"

# J1 (CTO esc2), container death: the 7n layout, but deleting R's ws-z kills the reap shell (the shim's parent) after
# T and its tombstone are gone. The hash was written to the active .erased before the loop, so it survives. Moving the
# write-ahead after the loop reds this row.
d_c7n4="$WT_WORK/reap-tombstone-container-death"
g7n4_t="$d_c7n4/mnt/worktrees/canary-${RECENT_TS}-27"
g7n4_r="$d_c7n4/mnt/worktrees/prod-${RECENT_TS}-28"
a7n4_e="$d_c7n4/mnt/worktrees/$REAPX_ACTIVE/worktrees/.soleur-markers/.erased"
mkdir -p "$g7n4_t/worktrees/.soleur-markers/.erased" "$g7n4_r/worktrees/.soleur-markers/ws-z" "$g7n4_r/worktrees/.soleur-markers/ws-y" \
         "$g7n4_r/worktrees/ws-z" "$g7n4_r/worktrees/ws-y" "$d_c7n4/failbin"
: > "$g7n4_t/worktrees/.soleur-markers/.erased/$tomb_z"
for _w in ws-z ws-y; do printf 'm\n' > "$g7n4_r/worktrees/.soleur-markers/$_w/backup-pending-0b9e"; done
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */%s/worktrees/ws-z) kill -KILL "$PPID"; exit 1;; esac; done\nexec /bin/rm "$@"\n' "$(basename "$g7n4_r")" > "$d_c7n4/failbin/rm"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$d_c7n4/chown.log" > "$d_c7n4/failbin/chown"
chmod +x "$d_c7n4/failbin/rm" "$d_c7n4/failbin/chown"
reap_except_fixture "$d_c7n4" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7n4/failbin"
assert_ok "7n4. (J1) a reap shell killed mid-pass after T is reaped: rc!=0, reap_rc=/retained=unknown page at error, and the hash is already in the active .erased" \
  bash -c '
    [[ "$1" -ne 0 ]] \
    && [[ ! -e "$3" && -d "$4/worktrees/ws-z" ]] \
    && [[ -f "$5/$6" ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error mode=except target=$7 reap_rc="*" retained=unknown"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7n4_t" "$g7n4_r" "$a7n4_e" "$tomb_z" "$REAPX_ACTIVE"

# J2 (CTO esc2), under dash as in the image: the active .erased exists but cannot be written (0500). A failed create
# used to abort dash's set -eu script (rc=2, no summary). Now the subshell create fails alone, the write-ahead failure
# counts, and T (whose tombstone could not be carried) is kept as probe_failed with its .erased intact.
DASH_BIN="$(command -v dash 2>/dev/null || true)"
tomb_q="$(printf '%s' ws-q | sha256sum | cut -c1-64)"
d_c7n5="$WT_WORK/reap-tombstone-write-fails-dash"
g7n5_t="$d_c7n5/mnt/worktrees/canary-${RECENT_TS}-29"
a7n5_e="$d_c7n5/mnt/worktrees/$REAPX_ACTIVE/worktrees/.soleur-markers/.erased"
mkdir -p "$g7n5_t/worktrees/.soleur-markers/.erased" "$g7n5_t/worktrees/ws-k" "$g7n5_t/claude/projects" "$a7n5_e" "$d_c7n5/failbin"
: > "$g7n5_t/worktrees/.soleur-markers/.erased/$tomb_q"
chmod 0500 "$a7n5_e"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$d_c7n5/chown.log" > "$d_c7n5/failbin/chown"
chmod +x "$d_c7n5/failbin/chown"
reap_except_fixture "$d_c7n5" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7n5/failbin" "MOCK_WORKTREES_REAP_SHELL=${DASH_BIN:-/nonexistent/dash}"
chmod 0700 "$a7n5_e"
assert_ok "7n5. (J2, dash) a write-ahead create that fails does not abort the script: rc=0, summary present, delete_failed_count>=1, level=error; T kept as probe_failed with its .erased/<hash> and ws-k, claude gone" \
  bash -c '
    [[ -x "$6" ]] \
    && [[ "$1" -eq 0 ]] \
    && [[ "$2" =~ WORKTREES_REAP:\ [^$'"'"'\n'"'"']*retained=$(basename "$3"):probe_failed\ delete_failed_count=[1-9] ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"* ]] \
    && [[ -f "$3/worktrees/.soleur-markers/.erased/$5" && -d "$3/worktrees/ws-k" && ! -e "$3/claude" ]] \
    && [[ -z "$(ls -A "$4")" ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7n5_t" "$a7n5_e" "$tomb_q" "${DASH_BIN:-/nonexistent/dash}"

# J3 (CTO esc2): the active .soleur-markers is a symlink to a directory under the root. The write-ahead refuses it
# (nothing is written through the link), counts the refusal, and keeps T as probe_failed.
d_c7n6="$WT_WORK/reap-tombstone-symlinked-markers"
g7n6_t="$d_c7n6/mnt/worktrees/canary-${RECENT_TS}-30"
lt7n6="$d_c7n6/mnt/worktrees/linktarget"
mkdir -p "$g7n6_t/worktrees/.soleur-markers/.erased" "$g7n6_t/worktrees/ws-k" "$g7n6_t/claude/projects" "$lt7n6/.erased" \
         "$d_c7n6/mnt/worktrees/$REAPX_ACTIVE/worktrees" "$d_c7n6/failbin"
: > "$g7n6_t/worktrees/.soleur-markers/.erased/$tomb_q"
ln -s "$lt7n6" "$d_c7n6/mnt/worktrees/$REAPX_ACTIVE/worktrees/.soleur-markers"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$d_c7n6/chown.log" > "$d_c7n6/failbin/chown"
chmod +x "$d_c7n6/failbin/chown"
reap_except_fixture "$d_c7n6" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7n6/failbin"
assert_ok "7n6. (J3) a symlinked active .soleur-markers refuses the write-ahead: no file in the link target, delete_failed_count>=1, T kept as probe_failed with its tombstone" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -z "$(find "$4" -type f)" ]] \
    && [[ "$2" =~ WORKTREES_REAP:\ [^$'"'"'\n'"'"']*retained=$(basename "$3"):probe_failed\ delete_failed_count=[1-9] ]] \
    && [[ -f "$3/worktrees/.soleur-markers/.erased/$5" && -d "$3/worktrees/ws-k" ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7n6_t" "$lt7n6" "$tomb_q"

# K5 iii (CTO esc2): T's .erased cannot be listed (an `ls` shim failing only there). Its tombstones cannot be
# collected, so T is kept as probe_failed (working copies and .erased stay, claude goes) and the failure counts.
d_c7n7="$WT_WORK/reap-tombstone-unlistable-erased"
g7n7_t="$d_c7n7/mnt/worktrees/canary-${RECENT_TS}-31"
mkdir -p "$g7n7_t/worktrees/.soleur-markers/.erased" "$g7n7_t/worktrees/ws-k" "$g7n7_t/worktrees/ws-q" "$g7n7_t/claude/projects" "$d_c7n7/failbin"
: > "$g7n7_t/worktrees/.soleur-markers/.erased/$tomb_q"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in */%s/worktrees/.soleur-markers/.erased) echo "ls: Input/output error (mock)" >&2; exit 2;; esac; done\nexec /bin/ls "$@"\n' "$(basename "$g7n7_t")" > "$d_c7n7/failbin/ls"
chmod +x "$d_c7n7/failbin/ls"
reap_except_fixture "$d_c7n7" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7n7/failbin"
assert_ok "7n7. (K5 iii) an unlistable .erased keeps its generation as probe_failed (.erased/<hash>, ws-k, ws-q stay; claude goes); delete_failed_count=1, level=error" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -f "$3/worktrees/.soleur-markers/.erased/$4" && -d "$3/worktrees/ws-k" && -d "$3/worktrees/ws-q" && ! -e "$3/claude" ]] \
    && [[ "$2" == *"retained=$(basename "$3"):probe_failed delete_failed_count=1"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"delete_failed_count=1"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$g7n7_t" "$tomb_q"

# Review bound (CLO M3): one retained generation older than 30 days by its name's timestamp emits at error level.
d_c7k="$WT_WORK/reap-retained-stale"
g7k="$d_c7k/mnt/worktrees/prod-20200101T000000Z-13"
mkdir -p "$g7k/worktrees/.soleur-markers/ws-s" "$g7k/worktrees/ws-s"
printf 'm\n' > "$g7k/worktrees/.soleur-markers/ws-s/backup-pending-0a6b"
reap_except_fixture "$d_c7k"
assert_ok "7k. (CLO M3) a single retained generation older than 30 days emits generation_retained_backup_pending at level=error with stale_count=1" \
  bash -c '
    [[ "$1" -eq 0 && -d "$4/worktrees/ws-s" ]] \
    && [[ "$2" == *"retained_count=1 pruned_count=0 retained=prod-20200101T000000Z-13:marked"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"stale_count=1"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"error\"" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$g7k"

# Escalation: three retained generations raise the emit from warning to error. All three are RECENT and none is
# first-boot (first-boot always counts as stale, CLO M3), so stale_count=0 and ONLY the >= 3 clause can raise the
# level: deleting that clause reds this row (fix round 2, test-design).
d_c7h="$WT_WORK/reap-retained-escalation"
g7h=("canary-${RECENT_TS}-6" "prod-${RECENT_TS}-7" "canary-${RECENT_TS}-8")
for _g in "${g7h[@]}"; do
  mkdir -p "$d_c7h/mnt/worktrees/$_g/worktrees/.soleur-markers/ws-e"
  printf 'm\n' > "$d_c7h/mnt/worktrees/$_g/worktrees/.soleur-markers/ws-e/backup-pending-0e3f"
done
reap_except_fixture "$d_c7h"
assert_ok "7h. >= 3 recent retained generations (stale_count=0) escalate generation_retained_backup_pending to level=error, all three kept" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$4/$5" && -d "$4/$6" && -d "$4/$7" ]] \
    && [[ "$2" == *"reaped_count=0 freed_bytes=0 retained_count=3 pruned_count=0 "* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"stale_count=0"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"error\"" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$REAPX_ROOT" "${g7h[@]}"

# A lone marked first-boot generation is stale (CLO M3): error with stale_count=1. ci-deploy.sh has no first-boot
# clause: an unparseable generation name (first-boot has no timestamp) leaves the epoch empty, and the
# non-numeric-epoch test counts it stale (fail closed; no age arithmetic runs). This row reds only if such a name is
# made non-stale.
d_c7h2="$WT_WORK/reap-retained-first-boot"
mkdir -p "$d_c7h2/mnt/worktrees/first-boot/worktrees/.soleur-markers/ws-f"
printf 'm\n' > "$d_c7h2/mnt/worktrees/first-boot/worktrees/.soleur-markers/ws-f/backup-pending-0e3f"
reap_except_fixture "$d_c7h2"
assert_ok "7h2. a lone retained first-boot generation counts as stale: level=error with stale_count=1" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$4/first-boot" ]] \
    && [[ "$2" == *"retained_count=1 "* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"*"stale_count=1"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"error\"" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$REAPX_ROOT"

# ---------------------------------------------------------------------------
# 8. production_start_failed preserves earlier prod-* generation
# ---------------------------------------------------------------------------
d_c8="$WT_WORK/prod-start-fail"
mkdir -p "$d_c8/mnt/worktrees/prod-20261201T000000Z-1/worktrees"
printf 'prior-prod\n' > "$d_c8/mnt/worktrees/prod-20261201T000000Z-1/keep.txt"
WT_ROOT_OVERRIDE="$d_c8/mnt/worktrees"
wt_deploy "prod-start-fail-run" MOCK_DOCKER_RUN_FAIL_PROD=1
unset WT_ROOT_OVERRIDE
rem_c8="$(ls -A "$d_c8/mnt/worktrees" | tr '\n' ' ' | sed 's/ $//')"
assert_ok "8. production_start_failed preserves prior prod-* generation while reaping only failed new canary/prod gens" \
  bash -c '
    [[ "$1" -ne 0 && "$2" == "production_start_failed" ]] \
    && [[ "$3" == "prod-20261201T000000Z-1" ]] \
    && [[ -f "$4/prod-20261201T000000Z-1/keep.txt" ]]
  ' _ "$WT_RC" "$WT_REASON" "$rem_c8" "$d_c8/mnt/worktrees"

# ---------------------------------------------------------------------------
# 9. Cross-artifact Sentry op-contract check: ci-deploy.sh worktrees_luks_emit
#    tags pinned directly against sentry_alert.workspaces_luks_drift in issue-alerts.tf
# ---------------------------------------------------------------------------
assert_ok "9. cross-artifact Sentry contract: ci-deploy.sh worktrees_luks_emit tags match sentry_alert.workspaces_luks_drift in issue-alerts.tf" \
  bash -c '
    emit_body="$(awk "/^worktrees_luks_emit\(\) \{/,/^\}/" "$1")"
    tf_block="$(awk "/resource \"sentry_alert\" \"workspaces_luks_drift\"/,/^\}/" "$2")"
    tf_feat="$(printf "%s\n" "$tf_block" | sed -nE "s/.*key = \"feature\", match = \"eq\", value = \"([^\"]+)\".*/\1/p" | head -n 1)"
    tf_op="$(printf "%s\n" "$tf_block" | sed -nE "s/.*key = \"op\", match = \"eq\", value = \"([^\"]+)\".*/\1/p" | head -n 1)"
    [[ -n "$tf_feat" && -n "$tf_op" ]] \
    && [[ "$emit_body" == *"feature: \"${tf_feat}\""* ]] \
    && [[ "$emit_body" == *"op: \"${tf_op}\""* ]]
  ' _ "$DEPLOY_SCRIPT" "$ISSUE_ALERTS_TF"

# ---------------------------------------------------------------------------
# 10. Dockerfile static contract (.claude/projects pre-created, chowned 1001:1001, chmod 0700 before USER soleur)
# ---------------------------------------------------------------------------
assert_ok "10. Dockerfile pre-creates /home/soleur/.claude/projects, chowns 1001:1001, and chmod 0700 before USER soleur" \
  awk '
    /mkdir -p \/var\/lib\/soleur\/worktrees/ { mk_wt = NR }
    /chown 1001:1001 \/var\/lib\/soleur\/worktrees/ { ch_wt = NR }
    /mkdir -p \/home\/soleur\/\.claude\/projects/ { mk_cl = NR }
    /chown -R 1001:1001 \/home\/soleur\/\.claude/ { ch_cl = NR }
    /chmod 0700 \/home\/soleur\/\.claude \/home\/soleur\/\.claude\/projects/ { cm_cl = NR }
    /^USER soleur$/ { u = NR }
    END { exit !(mk_wt && ch_wt && mk_cl && ch_cl && cm_cl && u && mk_wt < u && ch_wt < u && mk_cl < u && ch_cl < u && cm_cl < u && mk_cl < ch_cl && ch_cl < cm_cl) }
  ' "$DOCKERFILE"

# ---------------------------------------------------------------------------
# 11. cloud-init.yml & ci-deploy.sh sibling mounts + 0700 static contracts
# ---------------------------------------------------------------------------
assert_ok "11a. cloud-init.yml prepares disjoint sibling first-boot/worktrees + first-boot/claude/projects with symlink guard + 0700 and binds AFTER workspaces_luks_not_mounted" \
  awk '
    /workspaces_luks_not_mounted/ { gate = NR }
    /b=\/mnt\/data\/worktrees\/first-boot.*\[ ! -L "\$p" \].*mkdir -p "\$b\/worktrees" "\$b\/claude\/projects".*chown -R 1001:1001 "\$b".*chmod 0700 "\$b" "\$b\/worktrees" "\$b\/claude" "\$b\/claude\/projects"/ { prep = NR }
    /-v \/mnt\/data\/worktrees\/first-boot\/worktrees:\/var\/lib\/soleur\/worktrees/ { v_wt = NR }
    /-v \/mnt\/data\/worktrees\/first-boot\/claude:\/home\/soleur\/\.claude/ { v_cl = NR }
    END { exit !(gate && prep && v_wt && v_cl && gate < prep && prep < v_wt && v_wt < v_cl) }
  ' "$CLOUD_INIT"

assert_ok "11b. ci-deploy.sh binds disjoint sibling mounts (<gen>/worktrees + <gen>/claude) on both canary and prod" \
  awk '
    /-v "\$\{CANARY_WORKTREE_DIR\}\/worktrees:\/var\/lib\/soleur\/worktrees"/ { c_wt = NR }
    /-v "\$\{CANARY_WORKTREE_DIR\}\/claude:\/home\/soleur\/\.claude"/ { c_cl = NR }
    /-v "\$\{PROD_WORKTREE_DIR\}\/worktrees:\/var\/lib\/soleur\/worktrees"/ { p_wt = NR }
    /-v "\$\{PROD_WORKTREE_DIR\}\/claude:\/home\/soleur\/\.claude"/ { p_cl = NR }
    END { exit !(c_wt && c_cl && p_wt && p_cl && c_wt < c_cl && c_cl < p_wt && p_wt < p_cl) }
  ' "$DEPLOY_SCRIPT"

echo ""
echo "=== worktrees-luks-deploy: ${PASS} passed, ${FAIL} failed (${TOTAL} total) ==="
if (( PASS + FAIL != TOTAL )); then
  printf '[FATAL] accounting identity violated: PASS(%d) + FAIL(%d) != TOTAL(%d)\n' "$PASS" "$FAIL" "$TOTAL" >&2
  exit 1
fi
MIN_PASS=40
if (( PASS < MIN_PASS )); then
  printf '[FATAL] anti-vacuity assertion floor violated: PASS(%d) < MIN_PASS(%d)\n' "$PASS" "$MIN_PASS" >&2
  exit 1
fi
if (( FAIL > 0 )); then
  exit 1
fi
