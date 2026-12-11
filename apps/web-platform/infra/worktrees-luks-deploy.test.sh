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

# Fixture: one marked generation, one carrying only an overlay-pending marker, one with no marker dir.
d_c7e="$WT_WORK/reap-backup-pending"
mkdir -p "$d_c7e/mnt/worktrees/prod-20261201T000000Z-1/worktrees/.soleur-markers/ws-a" \
         "$d_c7e/mnt/worktrees/canary-20261201T000000Z-2/worktrees/.soleur-markers/ws-b" \
         "$d_c7e/mnt/worktrees/first-boot/worktrees/ws-c"
printf 'm\n' > "$d_c7e/mnt/worktrees/prod-20261201T000000Z-1/worktrees/.soleur-markers/ws-a/backup-pending-0a1b"
printf 'm\n' > "$d_c7e/mnt/worktrees/canary-20261201T000000Z-2/worktrees/.soleur-markers/ws-b/overlay-pending-0c2d"
reap_except_fixture "$d_c7e"
assert_ok "7e. except-mode reap RETAINS a generation with <gen>/worktrees/.soleur-markers/<ws>/backup-pending-*, logs retained_count=1, emits generation_retained_backup_pending at warning" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -f "$4/prod-20261201T000000Z-1/worktrees/.soleur-markers/ws-a/backup-pending-0a1b" ]] \
    && [[ -d "$4/prod-20261210T000000Z-5" ]] \
    && [[ "$2" == *"retained_count=1 retained=prod-20261201T000000Z-1:marked"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=warning"* ]] \
    && printf "%s\n" "$3" | jq -e "select(.tags.reason == \"generation_retained_backup_pending\") | .level == \"warning\" and .tags.op == \"workspaces-luks-drift\"" >/dev/null
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_SENTRY" "$REAPX_ROOT"

assert_ok "7f. except-mode reap still deletes unmarked generations (no marker dir; overlay-pending only) and counts them: reaped_count=2 retained_count=1" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ ! -e "$3/canary-20261201T000000Z-2" && ! -e "$3/first-boot" ]] \
    && [[ "$2" =~ WORKTREES_REAP:\ mode=except\ target=prod-20261210T000000Z-5\ reaped_count=2\ freed_bytes=[0-9]+\ retained_count=1 ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_ROOT"

# Probe failure: a `find` that errors (shadowed in the reap container's PATH) and a .soleur-markers
# that is a regular file both fail closed; a generation with NO marker dir is still reaped (the probe
# never runs there), so fail-closed is scoped to generations that carry markers.
d_c7g="$WT_WORK/reap-probe-failure"
mkdir -p "$d_c7g/mnt/worktrees/prod-20261202T000000Z-3/worktrees/.soleur-markers/ws-d" \
         "$d_c7g/mnt/worktrees/canary-20261202T000000Z-4/worktrees" \
         "$d_c7g/mnt/worktrees/first-boot/worktrees" \
         "$d_c7g/failbin"
printf 'not-a-dir\n' > "$d_c7g/mnt/worktrees/canary-20261202T000000Z-4/worktrees/.soleur-markers"
printf '#!/bin/sh\necho "find: Input/output error (mock)" >&2\nexit 1\n' > "$d_c7g/failbin/find"
chmod +x "$d_c7g/failbin/find"
reap_except_fixture "$d_c7g" "MOCK_WORKTREES_REAP_PATH_PREPEND=$d_c7g/failbin"
assert_ok "7g. a marker probe that errors (find fails; .soleur-markers not a directory) RETAINS the generation (fail closed) while an unmarked generation is still reaped" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$3/prod-20261202T000000Z-3/worktrees/.soleur-markers/ws-d" ]] \
    && [[ -f "$3/canary-20261202T000000Z-4/worktrees/.soleur-markers" ]] \
    && [[ ! -e "$3/first-boot" ]] \
    && [[ "$2" == *"reaped_count=1 "* ]] \
    && [[ "$2" == *"retained_count=2 "* ]] \
    && [[ "$2" == *"canary-20261202T000000Z-4:probe_failed"* && "$2" == *"prod-20261202T000000Z-3:probe_failed"* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=warning"* ]]
  ' _ "$REAPX_RC" "$REAPX_LOG" "$REAPX_ROOT"

# Escalation: three retained generations raise the emit from warning to error.
d_c7h="$WT_WORK/reap-retained-escalation"
for _g in first-boot canary-20261203T000000Z-6 prod-20261203T000000Z-7; do
  mkdir -p "$d_c7h/mnt/worktrees/$_g/worktrees/.soleur-markers/ws-e"
  printf 'm\n' > "$d_c7h/mnt/worktrees/$_g/worktrees/.soleur-markers/ws-e/backup-pending-0e3f"
done
reap_except_fixture "$d_c7h"
assert_ok "7h. >= 3 retained generations escalate generation_retained_backup_pending to level=error (journald + Sentry), all three kept" \
  bash -c '
    [[ "$1" -eq 0 ]] \
    && [[ -d "$4/first-boot" && -d "$4/canary-20261203T000000Z-6" && -d "$4/prod-20261203T000000Z-7" ]] \
    && [[ "$2" == *"reaped_count=0 freed_bytes=0 retained_count=3 "* ]] \
    && [[ "$2" == *"WORKTREES_LUKS: reason=generation_retained_backup_pending level=error"* ]] \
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
MIN_PASS=36
if (( PASS < MIN_PASS )); then
  printf '[FATAL] anti-vacuity assertion floor violated: PASS(%d) < MIN_PASS(%d)\n' "$PASS" "$MIN_PASS" >&2
  exit 1
fi
if (( FAIL > 0 )); then
  exit 1
fi
