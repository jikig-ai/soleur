#!/usr/bin/env bash

# Tests for the detect-changes pipeline in .github/workflows/infra-validation.yml.
# Run: bash plugins/soleur/test/infra-validation-detect.test.sh
#
# Defect class: git pathspec `*` does not cross `/` in default semantics, so
# `'apps/*/infra/'` (single `*`, trailing slash, no `**`) returns empty for
# every changed infra file. The pipeline silently emits `[]`, the gated
# `validate` matrix fans out to zero jobs, and GitHub Actions reports
# `success`. See #4012 and learning 2026-03-21-lefthook-gobwas-glob-double-star.md
# for the sibling class (Lefthook gobwas glob `**` semantics).
#
# Test isolation: detect_infra_dirs() reads stdin (synthetic `git diff
# --name-only` output) so the test is hermetic — no real git invocation,
# no version-of-git dependency.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$SCRIPT_DIR/../../.."
source "$SCRIPT_DIR/test-helpers.sh"

# The detect_infra_dirs() function under test is byte-identical to the shell
# pipeline body inside .github/workflows/infra-validation.yml's detect-changes
# job (modulo the `git diff` call, which the workflow pipes in upstream).
# Pathspec → regex translation per learning
# 2026-05-09-pathspec-regex-translation-and-classifier-piggyback.md.
detect_infra_dirs() {
  { grep -E '^(apps/[^/]+/infra|infra/[^/]+)/' || true; } \
    | sed -E 's|^(apps/[^/]+/infra)/.*|\1|; s|^(infra/[^/]+)/.*|\1|' \
    | sort -u \
    | jq -R -s -c 'split("\n") | map(select(. != ""))'
}

echo "=== infra-validation-detect tests ==="
echo ""

# --- TS1: apps/<x>/infra/ direct child ---
echo "TS1: apps/<x>/infra/ direct child collapses to single-ancestor dir"
OUT=$(printf '%s\n' "apps/web-platform/infra/uptime-alerts.tf" | detect_infra_dirs)
assert_eq '["apps/web-platform/infra"]' "$OUT" "direct child → [apps/web-platform/infra]"
echo ""

# --- TS2: apps/<x>/infra/ single-ancestor nested ---
echo "TS2: apps/<x>/infra/<sub>/file collapses to single-ancestor dir"
OUT=$(printf '%s\n' "apps/web-platform/infra/sentry/uptime-monitors.tf" | detect_infra_dirs)
assert_eq '["apps/web-platform/infra"]' "$OUT" "single-ancestor nested → [apps/web-platform/infra]"
echo ""

# --- TS2b: the nested git-data-root-key root (#8189) collapses to the parent ---
# Pinned because the PR `plan`/`validate` matrix therefore never initializes that root; its
# parse coverage is the dedicated validate step in infra-validation.yml. Moving the root to a
# top-level path would change this and put it in the PR plan matrix.
echo "TS2b: apps/web-platform/infra/git-data-root-key/key.tf collapses to the parent"
OUT=$(printf '%s\n' "apps/web-platform/infra/git-data-root-key/key.tf" | detect_infra_dirs)
assert_eq '["apps/web-platform/infra"]' "$OUT" "nested git-data-root-key root → [apps/web-platform/infra]"
echo ""

# --- TS3: apps/<x>/infra/ deep-nested ---
echo "TS3: apps/<x>/infra/a/b/c/file collapses to single-ancestor dir"
OUT=$(printf '%s\n' "apps/web-platform/infra/test-fixtures/audit-bwrap/foo.tf" | detect_infra_dirs)
assert_eq '["apps/web-platform/infra"]' "$OUT" "deep-nested → [apps/web-platform/infra]"
echo ""

# --- TS4: infra/<x>/ direct child ---
echo "TS4: infra/<x>/file collapses to single-ancestor dir"
OUT=$(printf '%s\n' "infra/github/main.tf" | detect_infra_dirs)
assert_eq '["infra/github"]' "$OUT" "direct child → [infra/github]"
echo ""

# --- TS5: infra/<x>/ deep-nested ---
echo "TS5: infra/<x>/a/b/file collapses to single-ancestor dir"
OUT=$(printf '%s\n' "infra/github/deeply/nested/foo.tf" | detect_infra_dirs)
assert_eq '["infra/github"]' "$OUT" "deep-nested → [infra/github]"
echo ""

# --- TS6: mixed + non-infra controls ---
echo "TS6: mixed infra paths and non-infra controls → sorted, deduped, non-infra filtered"
OUT=$(printf '%s\n' \
  "apps/web-platform/infra/uptime-alerts.tf" \
  "apps/cla-evidence/infra/main.tf" \
  "infra/github/main.tf" \
  "apps/web-platform/server/route.ts" \
  "knowledge-base/project/plans/foo.md" \
  | detect_infra_dirs)
assert_eq '["apps/cla-evidence/infra","apps/web-platform/infra","infra/github"]' "$OUT" \
  "mixed input → 3 sorted infra dirs, non-infra filtered"
echo ""

# --- TS7: empty / zero-match (non-infra only) ---
echo "TS7: non-infra-only input → empty matrix [] (no failure under bash -e)"
OUT=$(printf '%s\n' "apps/web-platform/server/route.ts" | detect_infra_dirs)
assert_eq '[]' "$OUT" "non-infra only → []"
echo ""

# --- TS8: real-commit baseline (pathspec→regex equivalence per learning 2026-05-09) ---
# Skip gracefully on shallow clones (commit absent); TS1-TS7 cover the shape matrix.
echo "TS8: real-commit baseline against 7e6f6726 (uptime-alerting motivating commit)"
if git -C "$REPO_ROOT" rev-parse --verify --quiet '7e6f6726^{commit}' >/dev/null; then
  EXPECTED='["apps/web-platform/infra"]'
  # The shipped construction (#12332): NUL-delimited, rename-free, submodule-honest, then the same chain the step runs.
  ACTUAL=$(git -C "$REPO_ROOT" diff -z --no-renames --ignore-submodules=none --name-only 7e6f6726^..7e6f6726 | tr '\0' '\n' | detect_infra_dirs)
  assert_eq "$EXPECTED" "$ACTUAL" "real-commit 7e6f6726 → [apps/web-platform/infra]"
else
  echo "  SKIP: commit 7e6f6726 not present (shallow clone) — TS1-TS7 cover the shape matrix"
  PASS=$((PASS + 1))
fi
echo ""

# --- TS9-TS14: plan_directories — the .pr-plan-skip exclusion (#10715) ---
# The `plan` job runs under the Tier-A bounded-substitute credential set
# (ADR-241); a root whose Terraform reads a data source outside that set's
# scope can never plan green and only reds every PR that touches it. The
# detect-changes `dirs` step derives `plan_directories` from `directories` by
# dropping every root carrying a `.pr-plan-skip` sentinel. `directories` is
# unchanged — `validate` still covers sentinel roots offline.
#
# detect_plan_dirs() mirrors the keep/drop decision of that derivation:
# stdin is the directories JSON array, $1 is the tree the sentinel paths
# resolve against (the checkout root in CI, a fixture root here). The CI copy
# additionally emits a ::warning:: per exclusion.
detect_plan_dirs() {
  local root="$1"
  jq -r '.[]' \
    | while IFS= read -r d; do
        { [ -f "${root}/${d}/.pr-plan-skip" ] && [ -s "${root}/${d}/.pr-plan-skip" ]; } || printf '%s\n' "$d"
      done \
    | jq -R -s -c 'split("\n") | map(select(. != ""))'
}

FIX_PLAN="$(mktemp -d -t soleur-run.$$.XXXXXXXX)"
assert_fixture_dir "$FIX_PLAN"
trap 'rm -rf "$FIX_PLAN"; declare -F _soleur_sb_cleanup >/dev/null && _soleur_sb_cleanup' EXIT
mkdir -p "$FIX_PLAN/apps/cla-evidence/infra" "$FIX_PLAN/apps/fake-root/infra"
# Sentinels must be non-empty: the derivation requires `-s`, an empty file does
# not exclude (the sentinel's content IS its justification).
echo "fixture sentinel" > "$FIX_PLAN/apps/cla-evidence/infra/.pr-plan-skip"
echo "fixture sentinel" > "$FIX_PLAN/apps/fake-root/infra/.pr-plan-skip"

echo "TS9: two sentinel roots filtered, sentinel-free root survives (both arms in one run)"
OUT=$(printf '%s' '["apps/cla-evidence/infra","apps/fake-root/infra","apps/web-platform/infra"]' | detect_plan_dirs "$FIX_PLAN")
assert_eq '["apps/web-platform/infra"]' "$OUT" "sentinel dirs dropped, free dir kept"
echo ""

echo "TS10: sentinel-free input → plan_directories == directories (must-PASS)"
OUT=$(printf '%s' '["apps/web-platform/infra","infra/github"]' | detect_plan_dirs "$FIX_PLAN")
assert_eq '["apps/web-platform/infra","infra/github"]' "$OUT" "no sentinels → identity filter"
echo ""

echo "TS11: sentinel-only input → empty plan matrix []"
OUT=$(printf '%s' '["apps/cla-evidence/infra"]' | detect_plan_dirs "$FIX_PLAN")
assert_eq '[]' "$OUT" "sentinel-only → []"
echo ""

echo "TS12: directories is NOT filtered — validate keeps sentinel roots"
OUT=$(printf '%s\n' "apps/cla-evidence/infra/main.tf" | detect_infra_dirs)
assert_eq '["apps/cla-evidence/infra"]' "$OUT" "diff on sentinel root → still in directories"
echo ""

echo "TS13: committed sentinel exists and is non-empty (self-justifying)"
if [ -s "$REPO_ROOT/apps/cla-evidence/infra/.pr-plan-skip" ]; then
  echo "  PASS: apps/cla-evidence/infra/.pr-plan-skip exists and is non-empty"
  PASS=$((PASS + 1))
else
  echo "  FAIL: apps/cla-evidence/infra/.pr-plan-skip missing or empty"
  FAIL=$((FAIL + 1))
fi
echo ""

echo "TS13b: sentinel census — the on-disk set is exactly the reviewed grant"
# A sentinel suppresses a plan leg for whoever carries it, so a NEW grant is a
# deliberate test-touching act: this row fails until the finder output below is
# extended to name the new root.
SENTINEL_SET=$(find "$REPO_ROOT/apps" "$REPO_ROOT/infra" -name .pr-plan-skip 2>/dev/null \
  | sed "s|^$REPO_ROOT/||" | sort)
# apps/factory-orchestrator/infra: ADR-344 Gate 2 staging root targeting the Soleur
# account R2 endpoint & Workers/Queues/Workflows/R2/Access scopes outside Tier-A prd_terraform (#14038).
# apps/keyward/infra: granted by ADR-341 (CTO D2) — applied only from the operator's
# machine with an attended deploy token that no CI credential holds (#13620).
# infra/web1-luks-rehearsal: granted by CTO Ruling 2026-12-28 Item 2 (Ref #14081) —
# manual-only Gate G1 Layer 2 disposable LUKS rehearsal root (never auto-planned on PRs).
assert_eq "apps/cla-evidence/infra/.pr-plan-skip
apps/factory-orchestrator/infra/.pr-plan-skip
apps/keyward/infra/.pr-plan-skip
infra/web1-luks-rehearsal/.pr-plan-skip" "$SENTINEL_SET" "sentinel census == reviewed grant"
echo ""

echo "TS14: plan job consumes plan_directories, never outputs.directories (consumer pinning)"
PLAN_BLOCK=$(awk '/^  plan:$/{f=1;next} f&&/^  [a-zA-Z0-9_-]+:$/{exit} f{print}' \
  "$REPO_ROOT/.github/workflows/infra-validation.yml")
assert_contains "$PLAN_BLOCK" 'fromJSON(needs.detect-changes.outputs.plan_directories)' \
  "plan matrix reads plan_directories"
assert_eq "0" "$(printf '%s' "$PLAN_BLOCK" | grep -cF 'outputs.directories' || true)" \
  "plan job no longer names outputs.directories"
echo ""

echo "TS15: the run-block derivation itself is pinned (not only its mirror and consumer)"
# The dirs step must contain the sentinel filter AND emit the output —
# otherwise detect_plan_dirs is testing a copy nothing runs.
DIRS_STEP=$(awk '/- name: Find changed infra directories/{f=1} f{print} f&&/GITHUB_OUTPUT/{c++} c>=2{exit}' \
  "$REPO_ROOT/.github/workflows/infra-validation.yml")
assert_contains "$DIRS_STEP" '.pr-plan-skip' "dirs step carries the sentinel filter"
assert_contains "$DIRS_STEP" 'plan_directories=' "dirs step emits plan_directories"
# Operand pinning: comments alone cannot satisfy these needles — an emission
# swap (directories ← $PLAN_DIRS) or a dropped predicate stays visible.
assert_contains "$DIRS_STEP" 'printf '"'"'directories=%s\n'"'"' "$DIRS"' "directories ← \$DIRS"
assert_contains "$DIRS_STEP" 'printf '"'"'plan_directories=%s\n'"'"' "$PLAN_DIRS"' "plan_directories ← \$PLAN_DIRS"
assert_contains "$DIRS_STEP" 'is_plan_skipped() { [ -f "$1/.pr-plan-skip" ] && [ -s "$1/.pr-plan-skip" ]; }' "predicate is -f && -s"
echo ""

echo "TS15b: the dirs step reads its diff through the NUL construction in BOTH arms, with the scoped pipefail (#12332)"
# Executed behaviour (C-quoted names, rename-away, gitlink, failing git) is pinned by changed-path-readers.test.sh; this row pins that the
# construction is present where THIS suite extracts the step, once per arm (the pull_request arm and the push arm).
NUL_READS=$(printf '%s\n' "$DIRS_STEP" | grep -cF 'CHANGED=$(set -o pipefail; git diff -z --no-renames --ignore-submodules=none --name-only' || true)
assert_eq "2" "$NUL_READS" "push arm and pull_request arm each capture the NUL-delimited diff first"
assert_eq "0" "$(printf '%s\n' "$DIRS_STEP" | grep -cE '^[[:space:]]*DIRS=\$\(git diff' || true)" "no arm pipes a bare git diff into the chain"
echo ""

echo "TS16: empty input → empty plan matrix [] (parity with TS7)"
OUT=$(printf '%s' '[]' | detect_plan_dirs "$FIX_PLAN")
assert_eq '[]' "$OUT" "empty directories → empty plan_directories"
echo ""

echo "TS17: a directory-shaped .pr-plan-skip does NOT exclude (the -f arm is load-bearing)"
mkdir -p "$FIX_PLAN/apps/dir-sentinel/infra/.pr-plan-skip"
OUT=$(printf '%s' '["apps/dir-sentinel/infra"]' | detect_plan_dirs "$FIX_PLAN")
assert_eq '["apps/dir-sentinel/infra"]' "$OUT" "directory sentinel → root kept"
echo ""

echo "TS18: non-sentinel roots do not fail the warning loop under errexit"
if OUT=$(bash -e -o pipefail -c '
  is_plan_skipped() { [ -f "$1/.pr-plan-skip" ] && [ -s "$1/.pr-plan-skip" ]; }
  DIRS="[\"apps/web-platform/infra\"]"
  printf "%s" "$DIRS" | jq -r ".[]" | while IFS= read -r d; do
    if is_plan_skipped "$d"; then
      echo "::warning::excluding ${d}"
    fi
  done
'); then
  assert_eq "" "$OUT" "non-sentinel root emits no warning and returns success"
else
  echo "  FAIL: non-sentinel root made the workflow warning loop exit non-zero"
  FAIL=$((FAIL + 1))
fi
echo ""

echo "TS19: warning loop remains pinned to the workflow's real guard"
WARN_STEP=$(awk '/# Emit the exclusion on real stdout/{f=1} f{print} f&&/^          fi$/{exit}' \
  "$REPO_ROOT/.github/workflows/infra-validation.yml")
assert_contains "$WARN_STEP" 'if is_plan_skipped "$d"; then' "workflow guards the expected false predicate"
echo ""

echo "TS20: the REAL derivation + warning block exits 0 under bash -e when the last root has no sentinel"
# The step runs under `bash -e`. A warning loop ending in `is_plan_skipped … && echo`
# returns 1 when its last iteration is a non-sentinel root, and the pipeline
# status of the `while` then fails the whole step (detect-changes red on every
# PR whose last changed root carries no sentinel). Run the shipped lines, not a
# mirror, with the sentinel root FIRST and a sentinel-free root LAST.
REAL_BLOCK=$(awk '/^          is_plan_skipped\(\) \{/{f=1} f{print} f&&/^          fi$/{exit}' \
  "$REPO_ROOT/.github/workflows/infra-validation.yml" | sed -E 's/^          //')
assert_contains "$REAL_BLOCK" 'EVENT_NAME" = "pull_request"' "extracted block includes the pull_request warning loop"
BLOCK_SCRIPT="$FIX_PLAN/ts20-block.sh"
printf '%s\n' "$REAL_BLOCK" > "$BLOCK_SCRIPT"
BLOCK_RC=0
BLOCK_OUT=$(cd "$FIX_PLAN" && DIRS='["apps/cla-evidence/infra","apps/web-platform/infra"]' EVENT_NAME=pull_request \
  GITHUB_OUTPUT="$FIX_PLAN/ts20-output" bash -e "$BLOCK_SCRIPT" 2>&1) || BLOCK_RC=$?
assert_eq "0" "$BLOCK_RC" "block exits 0 under bash -e (last root sentinel-free)"
assert_contains "$BLOCK_OUT" '::warning::excluding apps/cla-evidence/infra from the terraform-plan matrix' \
  "the sentinel root still gets its exclusion annotation"
assert_eq 'plan_directories=["apps/web-platform/infra"]' "$(cat "$FIX_PLAN/ts20-output")" \
  "plan_directories excludes only the sentinel root"
echo ""

# --- TS19-TS21: the keyward append (#13620) — a worker- or CLI-only diff still validates apps/keyward/infra ---
# Guard 3 (apps/keyward/infra/main.test.sh) scans apps/keyward/worker/src, but no .tf moves on a worker-only
# PR, so detect_infra_dirs alone yields []. The dirs step appends the root when the diff touches
# apps/keyward/(worker|bin)/. These rows run the SHIPPED append block (not a mirror) on that output.
KW_BLOCK=$(awk '/^          if grep -qE .\^apps\/keyward\/\(worker\|bin\)\//{f=1} f{print} f&&/^          fi$/{exit}' \
  "$REPO_ROOT/.github/workflows/infra-validation.yml" | sed -E 's/^          //')
assert_contains "$KW_BLOCK" 'DIRS=$(printf '"'"'%s'"'"' "$DIRS" | jq -c '"'"'. + ["apps/keyward/infra"] | unique'"'"')' \
  "extracted the shipped keyward append block"
KW_SCRIPT="$FIX_PLAN/kw-block.sh"
printf '%s\nprintf '"'"'%%s'"'"' "$DIRS"\n' "$KW_BLOCK" > "$KW_SCRIPT"
# Usage: kw_dirs <newline-separated changed paths> — the dirs step's DIRS after the append.
kw_dirs() {
  local changed="$1" dirs
  dirs=$(printf '%s\n' "$changed" | detect_infra_dirs)
  CHANGED="$changed" DIRS="$dirs" bash -e "$KW_SCRIPT"
}

echo "TS19: worker-only diff (apps/keyward/worker/src/x.js) → [apps/keyward/infra]"
assert_eq '[]' "$(printf '%s\n' "apps/keyward/worker/src/x.js" | detect_infra_dirs)" \
  "the generic infra filter alone yields [] (why the append exists)"
assert_eq '["apps/keyward/infra"]' "$(kw_dirs "apps/keyward/worker/src/x.js")" \
  "worker-only diff validates apps/keyward/infra"
echo ""

echo "TS20: bin-only diff (apps/keyward/bin/keyward-admin.ts) → [apps/keyward/infra]"
# bin/** runs `validate` for apps/keyward/infra (fmt, validate, and the Guard 3 suite), but Guard 3 itself
# scans apps/keyward/worker/src only — it proves nothing about the operator CLI. Pin that scan root so a
# future widening or narrowing is a visible edit here.
assert_eq '["apps/keyward/infra"]' "$(kw_dirs "apps/keyward/bin/keyward-admin.ts")" \
  "bin-only diff validates apps/keyward/infra"
assert_eq "1" "$(grep -cxF 'SRC_DIR="$(cd "$INFRA_DIR/../worker/src" && pwd)"' "$REPO_ROOT/apps/keyward/infra/main.test.sh" || true)" \
  "Guard 3's scan root is apps/keyward/worker/src (not bin/)"
echo ""

echo "TS21: keyward append controls — non-worker keyward path adds nothing; mixed diff dedups"
assert_eq '[]' "$(kw_dirs "apps/keyward/README.md")" "apps/keyward/README.md → []"
assert_eq '["apps/keyward/infra","apps/web-platform/infra"]' \
  "$(kw_dirs "$(printf '%s\n' "apps/keyward/infra/worker.tf" "apps/keyward/worker/src/index.js" "apps/web-platform/infra/a.tf")")" \
  "infra + worker diff → apps/keyward/infra once, sorted with the other root"
echo ""

# --- TS22-TS23: the factory-runner digest append (#14326) — a Dockerfile-only diff validates
# apps/factory-orchestrator/infra, whose main.test.sh pins runner_base_image_digest to the Dockerfile's node:24
# digest (T2 parity). These rows run the SHIPPED append block on detect_infra_dirs' output.
FO_BLOCK=$(awk '/^          if grep -qxF .apps\/web-platform\/Dockerfile./{f=1} f{print} f&&/^          fi$/{exit}' \
  "$REPO_ROOT/.github/workflows/infra-validation.yml" | sed -E 's/^          //')
assert_contains "$FO_BLOCK" 'DIRS=$(printf '"'"'%s'"'"' "$DIRS" | jq -c '"'"'. + ["apps/factory-orchestrator/infra"] | unique'"'"')' \
  "extracted the shipped factory-orchestrator append block"
FO_SCRIPT="$FIX_PLAN/fo-block.sh"
printf '%s\nprintf '"'"'%%s'"'"' "$DIRS"\n' "$FO_BLOCK" > "$FO_SCRIPT"
fo_dirs() {
  local changed="$1" dirs
  dirs=$(printf '%s\n' "$changed" | detect_infra_dirs)
  CHANGED="$changed" DIRS="$dirs" bash -e "$FO_SCRIPT"
}

echo "TS22: Dockerfile-only diff (apps/web-platform/Dockerfile) → [apps/factory-orchestrator/infra]"
assert_eq '[]' "$(printf '%s\n' "apps/web-platform/Dockerfile" | detect_infra_dirs)" \
  "the generic infra filter alone yields [] (why the append exists)"
assert_eq '["apps/factory-orchestrator/infra"]' "$(fo_dirs "apps/web-platform/Dockerfile")" \
  "Dockerfile-only diff validates apps/factory-orchestrator/infra"
assert_eq "1" "$(grep -cF '"$RCS_REPO_ROOT/apps/web-platform/Dockerfile"' "$REPO_ROOT/apps/factory-orchestrator/infra/tests/runner-closed-sets.sh" || true)" \
  "the parity check that justifies the append reads apps/web-platform/Dockerfile"
echo ""

echo "TS23: factory append controls — a look-alike path adds nothing; mixed diff dedups"
assert_eq '[]' "$(fo_dirs "apps/web-platform/Dockerfile.dev")" "apps/web-platform/Dockerfile.dev → []"
assert_eq '[]' "$(fo_dirs "apps/other/apps/web-platform/Dockerfile")" "a nested look-alike path → []"
assert_eq '["apps/factory-orchestrator/infra","apps/web-platform/infra"]' \
  "$(fo_dirs "$(printf '%s\n' "apps/factory-orchestrator/infra/main.tf" "apps/web-platform/Dockerfile" "apps/web-platform/infra/a.tf")")" \
  "infra + Dockerfile diff → apps/factory-orchestrator/infra once, sorted with the other root"
echo ""

print_results
