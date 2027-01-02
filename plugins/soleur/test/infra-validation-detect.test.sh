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

# --- TS9-TS18: which roots are planned (#10715, #14331 Guard 4) ---
# PROPERTY. The plan matrix holds every changed root except a root with a `.pr-plan-skip` sentinel and a root that
# exists on neither side. `directories` (offline `validate`) keeps the excluded roots and drops a deleted one. The rows
# run the SHIPPED lines of the `dirs` step, cut out of the workflow, in a scratch repository; there is no mirror that
# could drift from them.
root_block() { # <workflow> -> the lines from `CHANGED_ROOTS=` to the first column-10 `fi`, dedented
  awk '/^          CHANGED_ROOTS="\$DIRS"$/{f=1} f{print} f&&/^          fi$/{exit}' "$1" | sed -E 's/^          //'
}
WORKFLOW="$REPO_ROOT/.github/workflows/infra-validation.yml"

FIX_PLAN="$(mktemp -d -t soleur-run.$$.XXXXXXXX)"
assert_fixture_dir "$FIX_PLAN"
trap 'rm -rf "$FIX_PLAN"; declare -F _soleur_sb_cleanup >/dev/null && _soleur_sb_cleanup' EXIT
# A repository whose origin/main holds apps/deleted/infra, which the checkout no longer has.
(
  git_fixture_env "$FIX_PLAN" || exit 2
  cd "$FIX_PLAN" || exit 2
  git init -q -b main . && git config user.name fixture && git config user.email fixture@example.invalid && git config commit.gpgsign false
  for d in apps/cla-evidence apps/fake-root apps/web-platform apps/deleted apps/empty-sentinel apps/dir-sentinel; do mkdir -p "$FIX_PLAN/$d/infra" && echo x > "$FIX_PLAN/$d/infra/main.tf"; done
  for d in github rundevoo-run rundevoo-run-2; do mkdir -p "infra/$d" && echo x > "infra/$d/main.tf"; done
  # Sentinels must be non-empty regular files: a directory or empty file does not exclude.
  echo "fixture sentinel" > apps/cla-evidence/infra/.pr-plan-skip
  echo "fixture sentinel" > apps/fake-root/infra/.pr-plan-skip
  echo "fixture sentinel" > infra/rundevoo-run/.pr-plan-skip
  : > apps/empty-sentinel/infra/.pr-plan-skip
  mkdir -p apps/dir-sentinel/infra/.pr-plan-skip
  # Populate the directory so [ -s ] is true even on filesystems where empty dirs have st_size=0 (e.g., btrfs).
  echo "entry" > apps/dir-sentinel/infra/.pr-plan-skip/entry
  git add -A . && git commit -q -m base && git update-ref refs/remotes/origin/main HEAD
  git rm -rq apps/deleted && git commit -q -m head
) || { echo "FATAL: the fixture repository could not be built" >&2; exit 2; }

# run_roots <workflow> <directories JSON> [DIFF_FAILED]: runs the shipped lines under `bash -e`; sets ROOTS_RC, ROOTS_OUT,
# PLAN_ROOTS and VALIDATE_ROOTS
run_roots() {
  local script="$FIX_PLAN/block.sh" output="$FIX_PLAN/output"
  root_block "$1" > "$script"
  : > "$output"
  ROOTS_RC=0
  ROOTS_OUT=$(git_fixture_env "$FIX_PLAN"; cd "$FIX_PLAN" && DIRS="$2" DIFF_FAILED="${3:-0}" EVENT_NAME=pull_request BASE_REF=main \
    GITHUB_OUTPUT="$output" bash -e "$script" 2>&1) || ROOTS_RC=$?
  PLAN_ROOTS=$(sed -n 's/^plan_directories=//p' "$output")
  VALIDATE_ROOTS=$(sed -n 's/^directories=//p' "$output")
}

echo "TS9: the shipped lines are found and run (an empty extraction must not read as a pass)"
assert_contains "$(root_block "$WORKFLOW")" 'plan_directories=%s' "the extracted block writes plan_directories"
assert_contains "$(root_block "$WORKFLOW")" 'EVENT_NAME" = "pull_request"' "the extracted block includes the warning loop"
printf 'jobs: {}\n' > "$FIX_PLAN/empty.yml"
assert_eq "" "$(root_block "$FIX_PLAN/empty.yml")" "a workflow without the lines extracts nothing"
run_roots "$FIX_PLAN/empty.yml" '["apps/web-platform/infra"]'
assert_eq "" "$PLAN_ROOTS" "and an empty extraction gives no matrix, which every row below refuses"
echo ""

echo "TS10: sentinel roots are dropped, ordinary roots stay, and the step exits 0 with an ordinary root last"
run_roots "$WORKFLOW" '["apps/cla-evidence/infra","apps/fake-root/infra","apps/web-platform/infra"]'
assert_eq "0" "$ROOTS_RC" "exit 0 under bash -e (the last root has no sentinel)"
assert_eq '["apps/web-platform/infra"]' "$PLAN_ROOTS" "sentinel roots dropped, the ordinary root kept"
assert_eq '["apps/cla-evidence/infra","apps/fake-root/infra","apps/web-platform/infra"]' "$VALIDATE_ROOTS" "validate keeps sentinel roots"
assert_contains "$ROOTS_OUT" '::warning::excluding apps/cla-evidence/infra from the terraform-plan matrix (.pr-plan-skip present)' \
  "a sentinel root gets its annotation"
run_roots "$WORKFLOW" '["apps/web-platform/infra","infra/github"]'
assert_eq "0" "$ROOTS_RC" "ordinary roots exit successfully under bash -e"
assert_eq "" "$ROOTS_OUT" "ordinary roots emit no exclusion warnings"
assert_eq '["apps/web-platform/infra","infra/github"]' "$PLAN_ROOTS" "no exclusion → the same list (must-PASS)"
run_roots "$WORKFLOW" '["apps/cla-evidence/infra"]'
assert_eq '[]' "$PLAN_ROOTS" "sentinel-only → []"
run_roots "$WORKFLOW" '[]'
assert_eq '[]' "$PLAN_ROOTS" "empty input → []"
echo ""

echo "TS11: infra/rundevoo-run is dropped via .pr-plan-skip, next to an ordinary root"
run_roots "$WORKFLOW" '["infra/github","infra/rundevoo-run","infra/rundevoo-run-2"]'
assert_eq '["infra/github","infra/rundevoo-run-2"]' "$PLAN_ROOTS" "the sentinel root is dropped, a sibling root stays"
assert_eq '["infra/github","infra/rundevoo-run","infra/rundevoo-run-2"]' "$VALIDATE_ROOTS" "validate keeps the sentinel root"
assert_contains "$ROOTS_OUT" '::warning::excluding infra/rundevoo-run from the terraform-plan matrix (.pr-plan-skip present)' \
  "the sentinel root gets its annotation"
assert_contains "$(cat "$REPO_ROOT/scripts/required-checks.txt")" 'rundevoo-destroy-required' "the check that plans it is a required check"
assert_eq "0" "$(grep -c 'is_planned_elsewhere' "$WORKFLOW" || true)" "hardcoded is_planned_elsewhere exclusion is removed from infra-validation.yml"
echo ""

echo "TS11b: a deleted root is planned but not validated; a root on neither side is dropped from both"
run_roots "$WORKFLOW" '["apps/deleted/infra","apps/never/infra","infra/github"]'
assert_eq '["apps/deleted/infra","infra/github"]' "$PLAN_ROOTS" "the deleted root stays in the plan matrix, the absent one goes"
assert_eq '["infra/github"]' "$VALIDATE_ROOTS" "validate gets existing roots only"
run_roots "$WORKFLOW" '["apps/deleted/infra","infra/github"]' 1
assert_eq '[]' "$PLAN_ROOTS" "a failed diff leaves the plan matrix empty"
echo ""

echo "TS11c: mutants of the shipped lines change a result above"
# roots_mutant <name> <old> <new> <directories> <the matrix the shipped lines give>
roots_mutant() {
  python3 - "$WORKFLOW" "$FIX_PLAN/mutant.yml" "$2" "$3" <<'PY'
import sys
src, out, old, new = sys.argv[1:5]
text = open(src, encoding="utf-8").read()
open(out, "w", encoding="utf-8").write(text.replace(old, new) if text.count(old) == 1 else "")
PY
  run_roots "$FIX_PLAN/mutant.yml" "$4"
  if [ -s "$FIX_PLAN/mutant.yml" ] && [ "$PLAN_ROOTS $VALIDATE_ROOTS" != "$5" ]; then
    echo "  PASS: $1 RED"; PASS=$((PASS + 1))
  else
    echo "  FAIL: $1 did not land or stayed green ($PLAN_ROOTS $VALIDATE_ROOTS)"; FAIL=$((FAIL + 1))
  fi
}
SENTINEL_PRED='is_plan_skipped() { [ -f "$1/.pr-plan-skip" ] && [ -s "$1/.pr-plan-skip" ]; }'
NAMED='["infra/github","infra/rundevoo-run","infra/rundevoo-run-2"]'
EMPTY_SENT='["apps/empty-sentinel/infra","infra/github"]'
DIR_SENT='["apps/dir-sentinel/infra","infra/github"]'
SIDES='["apps/deleted/infra","apps/never/infra","infra/github"]'
roots_mutant "is_plan_skipped is disabled" "$SENTINEL_PRED" 'is_plan_skipped() { false; }' "$NAMED" '["infra/github","infra/rundevoo-run-2"] '"$NAMED"
roots_mutant "is_plan_skipped drops the non-empty (-s) check" "$SENTINEL_PRED" 'is_plan_skipped() { [ -f "$1/.pr-plan-skip" ]; }' "$EMPTY_SENT" "$EMPTY_SENT $EMPTY_SENT"
roots_mutant "is_plan_skipped drops the regular-file (-f) check" "$SENTINEL_PRED" 'is_plan_skipped() { [ -s "$1/.pr-plan-skip" ]; }' "$DIR_SENT" "$DIR_SENT $DIR_SENT"
roots_mutant "PLAN_DIRS drops the is_plan_skipped filter" 'if is_plan_skipped "$d" || ! is_on_a_side "$d"; then' 'if ! is_on_a_side "$d"; then' "$NAMED" '["infra/github","infra/rundevoo-run-2"] '"$NAMED"
roots_mutant "a deleted root is not planned" 'is_on_a_side() { [ -d "$1" ] ||' 'is_on_a_side() { [ -d "$1" ] && true ||  false &&' \
  "$SIDES" '["apps/deleted/infra","infra/github"] ["infra/github"]'
roots_mutant "a root on neither side is planned" '|| ! is_on_a_side "$d"; then' '; then' "$SIDES" '["apps/deleted/infra","infra/github"] ["infra/github"]'
roots_mutant "a deleted root is validated" 'if [ -d "$d" ]; then printf' 'if true; then printf' "$SIDES" '["apps/deleted/infra","infra/github"] ["infra/github"]'
echo ""

echo "TS12: directories is NOT filtered — validate keeps sentinel roots"
OUT=$(printf '%s\n' "apps/cla-evidence/infra/main.tf" | detect_infra_dirs)
assert_eq '["apps/cla-evidence/infra"]' "$OUT" "diff on sentinel root → still in directories"
echo ""

echo "TS13: committed sentinels exist and are non-empty (self-justifying)"
for sentinel in apps/cla-evidence/infra/.pr-plan-skip infra/rundevoo-run/.pr-plan-skip; do
  if [ -s "$REPO_ROOT/$sentinel" ]; then
    echo "  PASS: $sentinel exists and is non-empty"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $sentinel missing or empty"
    FAIL=$((FAIL + 1))
  fi
done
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
# infra/rundevoo-run: planned against its own state by required check rundevoo-destroy-required
# (.github/workflows/apply-rundevoo-infra.yml, ruleset 14145388); moved from hardcoded workflow
# exclusion to .pr-plan-skip sentinel (Ref #14331).
# infra/stage0-cpx32-conformance: granted by CTO Ruling T1 2026-12-29 (Ref #9844, #9859, #14941) —
# manual-only Stage-0 bundled S2/S0 disposable cpx32 conformance root (never auto-planned on PRs).
# infra/web1-luks-rehearsal: granted by CTO Ruling 2026-12-28 Item 2 (Ref #14081) —
# manual-only Gate G1 Layer 2 disposable LUKS rehearsal root (never auto-planned on PRs).
assert_eq "apps/cla-evidence/infra/.pr-plan-skip
apps/factory-orchestrator/infra/.pr-plan-skip
apps/keyward/infra/.pr-plan-skip
infra/rundevoo-run/.pr-plan-skip
infra/stage0-cpx32-conformance/.pr-plan-skip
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

echo "TS17: a directory-shaped .pr-plan-skip, or an empty one, does NOT exclude (both arms of the predicate)"
run_roots "$WORKFLOW" '["apps/dir-sentinel/infra","apps/empty-sentinel/infra"]'
assert_eq '["apps/dir-sentinel/infra","apps/empty-sentinel/infra"]' "$PLAN_ROOTS" "both roots kept"
echo ""

# --- TS18: the plan job's credentials and permissions (#14331 Guard 4) ---
# PROPERTY. The job has exactly one way to a secret: one Doppler call that fetches HCLOUD_TOKEN_READONLY. The check allows
# that and refuses every other form, instead of looking for forbidden names: `doppler run --name-transformer tf-var` or the
# infra-credentials action would bring the Terraform state pair back without naming it. Every `${{ }}` in the job and in the
# workflow's own top-level keys must be on a closed list, so no spelling of a secret or of the job token can pass. Comments in a
# run block count too, because GitHub evaluates them. Code that the credentials step starts would hold the token unseen, so that
# step is pinned by a digest, the step `env:` blocks as they stand, and the top-level `env:` by its names: after an intended edit,
# read the step, then update the digest below. The digest covers the credentials step's `run` only.
# A new `continue-on-error` on that step is not seen.
# THREAT MODEL. Accidental drift, not evasion. Not seen: `runs-on`, the refs of the listed actions, the implicit token that a
# listed action reads by itself, and what an earlier step writes to `$GITHUB_ENV` or `$GITHUB_PATH`.
echo "TS18: the plan job has one way to a secret, two permissions and a pull-request-only condition"
plan_job_violations() { # <workflow>
  python3 - "$1" <<'PY' || echo "the check did not run"
import hashlib, re, sys, yaml
TOP = {"github.workflow", "github.event_name == 'pull_request' && github.ref || github.sha", "github.event_name == 'pull_request'"}
JOB = {"github.event.number || github.run_id", "matrix.directory", "env.TERRAFORM_VERSION", "secrets.DOPPLER_TOKEN", "runner.temp",
       "fromJSON(needs.detect-changes.outputs.plan_directories)"}
CREDENTIALS = {"DOPPLER_TOKEN": "${{ secrets.DOPPLER_TOKEN }}", "DOPPLER_PROJECT": "soleur", "DOPPLER_CONFIG": "prd_terraform"}
DIGEST = "5253023f1fcfeb473cd328cab14233fa46384aa806baeac4ac500ed3a0d3072a"
def expressions(value):
    """Every expression in the raw strings of a YAML value. An opening without an end is returned as it stands."""
    if isinstance(value, dict):
        return [e for k, v in value.items() for e in expressions(k) + expressions(v)]
    if isinstance(value, list):
        return [e for v in value for e in expressions(v)]
    return [e.strip() for e in re.findall(r"\$\{\{(.*?)(?:\}\}|\Z)", str(value), re.S)]
try:
    workflow = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
    job = workflow["jobs"]["plan"]
    steps = job["steps"]
except Exception as exc:  # noqa: BLE001 - a shape failure is the violation
    print("parse: %s" % type(exc).__name__)
    sys.exit(0)
if job.get("permissions") != {"contents": "read", "pull-requests": "write"}:
    print("permissions: %s" % job.get("permissions"))
condition = str(job.get("if", ""))
if condition.split("\n", 1)[0].strip() != "github.event_name == 'pull_request' &&":
    print("if: the first line is not the pull_request conjunct")
if "||" in condition:
    print("if: holds ||")
for need in ("!cancelled()", "needs.detect-changes.result == 'success'", "needs.validate.result != 'failure'", "needs.validate.result != 'cancelled'"):
    if need not in condition:
        print("if: lacks %s" % need)
for key in job:
    if key not in {"needs", "if", "runs-on", "timeout-minutes", "permissions", "strategy", "concurrency", "steps"}:
        print("job key: %s" % key)
for key, value in workflow.items():
    if key not in {"name", True, "permissions", "concurrency", "env", "jobs"}:
        print("workflow key: %s" % key)
    for expression in expressions(value) if key != "jobs" else []:
        if expression not in TOP:
            print("workflow %s: unlisted expression %s" % (key, expression))
found = expressions(job)
for expression in found:
    if expression not in JOB:
        print("unlisted expression: %s" % expression)
if found.count("secrets.DOPPLER_TOKEN") != 1:
    print("secrets.DOPPLER_TOKEN is used %d times" % found.count("secrets.DOPPLER_TOKEN"))
if [s["env"] for s in steps if "env" in s] != [CREDENTIALS, {"ROOT": "${{ matrix.directory }}"}]:
    print("step env: not the two listed blocks")
if set(workflow.get("env", {})) != {"TERRAFORM_VERSION", "TF_VAR_terraform_version"}:
    print("workflow env: names %s" % ", ".join(sorted(workflow.get("env", {}))))
if [hashlib.sha256(str(s.get("run", "")).encode()).hexdigest() for s in steps if "DOPPLER_TOKEN" in s.get("env", {})] != [DIGEST]:
    print("the credentials step changed: read it, then update the digest")
calls, scripts = [], 0
for index, step in enumerate(steps):
    for key in step:
        if key not in {"name", "id", "if", "uses", "with", "env", "run", "continue-on-error"}:
            print("step key: %s" % key)
    uses = str(step.get("uses", "")).split("@")[0]
    if uses and uses not in {"actions/checkout", "hashicorp/setup-terraform", "DopplerHQ/cli-action", "marocchino/sticky-pull-request-comment"}:
        print("uses: %s" % uses)
    if uses == "actions/checkout":
        if step.get("with") != {"fetch-depth": 2, "persist-credentials": False}:
            print("checkout: %s" % step.get("with"))
    code = "\n".join(l for l in str(step.get("run", "")).split("\n") if not l.strip().startswith("#"))
    code = re.sub(r'echo "::error[^"$`\n]*"', "", code)
    calls += re.findall(r"\bdoppler\b[^)\n]*", code)
    scripts += code.count("bash scripts/pr-stateless-plan.sh --root ")
    if re.search(r"\bterraform\b", code):
        print("run %d: calls terraform outside the script" % index)
if [c.strip() for c in calls] != ["doppler secrets get HCLOUD_TOKEN_READONLY --plain 2>/dev/null"]:
    print("doppler calls: %s" % calls)
if scripts != 1:
    print("the comparison script is called %d times" % scripts)
PY
}
assert_eq "" "$(plan_job_violations "$WORKFLOW")" "the plan job is compliant"
job_mutant() { # <name> <old> <new>
  python3 - "$WORKFLOW" "$FIX_PLAN/mutant.yml" "$2" "$3" <<'PY'
import sys
src, out, old, new = sys.argv[1:5]
text = open(src, encoding="utf-8").read()
cut = text.index("\n  plan:\n")
open(out, "w", encoding="utf-8").write(text[:cut] + text[cut:].replace(old, new, 1) if old in text[cut:] else "")
PY
  local seen; seen="$(plan_job_violations "$FIX_PLAN/mutant.yml")"
  if [ -s "$FIX_PLAN/mutant.yml" ] && [ -n "$seen" ] && [[ "$seen" != parse:* ]]; then
    echo "  PASS: $1 RED (${seen%%$'\n'*})"; PASS=$((PASS + 1))
  else
    echo "  FAIL: $1 did not land or stayed green ([$seen])"; FAIL=$((FAIL + 1))
  fi
}
STEP='      - name: Compare base and head without state'
job_mutant "a second doppler secrets get" "$STEP" $'      - run: KEY_ID=$(doppler secrets get AWS_ACCESS_KEY_ID --plain)\n'"$STEP"
job_mutant "doppler run with the tf-var transformer" "$STEP" $'      - run: doppler run --name-transformer tf-var -- true\n'"$STEP"
job_mutant "the infra-credentials action" "$STEP" $'      - uses: ./.github/actions/infra-credentials\n'"$STEP"
job_mutant "a second step with the Doppler token" "$STEP" $'      - run: "true"\n        env:\n          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}\n'"$STEP"
for form in 'toJSON(secrets)' "github['token']" 'toJSON(github)' "secrets['ANY']" 'github.token' 'secrets.DOPPLER_TOKEN || secrets.ANY' \
  "format('{0}', secrets.ANY)" "format('}}', secrets.ANY)" 'toJSON(github.*)' 'github[env.K]'; do
  job_mutant "a step env with $form" "$STEP" $'      - run: "true"\n        env:\n          X: ${{ '"$form"$' }}\n'"$STEP"
done
job_mutant "a secret on an error line" "$STEP" $'      - run: echo "::error::${{ secrets.ANY }}"\n'"$STEP"
job_mutant "a second fetch on an error line" "$STEP" $'      - run: echo "::error::$(doppler secrets get ANY --plain)"\n'"$STEP"
CONFIG='          DOPPLER_CONFIG: prd_terraform'
job_mutant "a script started by the credentials step" "$CONFIG"$'\n        run: |\n' "$CONFIG"$'\n        run: |\n          bash scripts/fetch.sh\n'
job_mutant "BASH_ENV in the credentials step" "$CONFIG" "$CONFIG"$'\n          BASH_ENV: scripts/fetch.sh'
job_mutant "a step shell that wraps the run in doppler" "$STEP" $'      - run: "true"\n        shell: doppler run -- bash {0}\n'"$STEP"
workflow_env_mutant() { # <value> <first violation>: the workflow's top-level env reaches every step of the job
  python3 - "$WORKFLOW" "$FIX_PLAN/mutant.yml" "$1" <<'PY2'
import sys
src, out, value = sys.argv[1:4]
text = open(src, encoding="utf-8").read()
open(out, "w", encoding="utf-8").write(text.replace("\nenv:\n", "\nenv:\n  BASH_ENV: %s\n" % value, 1) if text.count("\nenv:\n") == 1 else "")
PY2
  local seen; seen="$(plan_job_violations "$FIX_PLAN/mutant.yml")"
  assert_eq "$2" "${seen%%$'\n'*}" "top-level env with $1 RED"
}
for form in 'secrets.ANY' 'github.token' "format('{0}', secrets.ANY)"; do
  workflow_env_mutant "\${{ $form }}" "workflow env: unlisted expression $form"
done
workflow_env_mutant scripts/fetch.sh 'workflow env: names BASH_ENV, TERRAFORM_VERSION, TF_VAR_terraform_version'
{ printf 'defaults:\n  run:\n    shell: doppler run -- bash {0}\n'; cat "$WORKFLOW"; } > "$FIX_PLAN/mutant.yml"
assert_eq "workflow key: defaults" "$(plan_job_violations "$FIX_PLAN/mutant.yml")" "a workflow-level default shell RED"
job_mutant "a Terraform call next to the script" "$STEP" $'      - run: terraform init\n'"$STEP"
job_mutant "actions: read comes back" '      pull-requests: write' $'      pull-requests: write\n      actions: read'
job_mutant "a second write scope" '      contents: read' '      contents: write'
job_mutant "persist-credentials goes" '          persist-credentials: false' '          persist-credentials: true'
job_mutant "the pull-request condition goes" "      github.event_name == 'pull_request' &&"$'\n' ''
job_mutant "the condition gains ||" "github.event_name == 'pull_request' &&" "github.event_name == 'pull_request' || github.event_name == 'push' &&"
job_mutant "a failed validate no longer stops the job" "      needs.validate.result != 'failure' &&"$'\n' ''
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
