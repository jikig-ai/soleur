#!/usr/bin/env bash
# pre-push-ratchet-lane.sh — the fast "affected-ratchets" pre-push lane (#9400).
#
# WHAT IT IS. A deliberately narrow pre-push net: fetch origin/main, materialize
# the merged branch+main tree in a scratch git worktree (the operator's branch is
# never mutated), and run only the cheap ratchet/lint members a diff can trip —
# the highwater family, plugin-root anchor-debt, the fixture-scan suites, the
# merge-base byte/body lints, the corpus-weight budget and the context-sanitize
# drift sentinel (repo-wide ratchets the ci-is-the-gate token never waives; both
# first went red at ready on #13467 and #13216) — plus two condition-triggered
# members and a branch-touched suite
# tier run in the deps-free, disk-backed-TMPDIR scratch (the vitest-absent +
# non-tmpfs CI shape), gated to the runner's `scripts` TEST_GROUP so deps-requiring suites
# SKIP rather than false-RED. ~1–2 min for the common case. The
# required `test` context remains the merge gate (ADR-183) — this lane is the
# cheap local net, not a claimed equivalent.
#
# CONDITIONAL MEMBERS (conditional_reason takes the member name; each name has its
# own trigger and the two never fire each other):
#   test-affected-kb-consumers — fires only when a registered suite in the diff
#     GAINS a knowledge-base/ read or a declared input moved.
#   grep-q-pipe-guard (proposal 13751-02) — fires when the branch ADDS a suite
#     file (a new *.test.sh can mint a producer-join pair the guard must judge),
#     DELETES a suite-shaped path (`deleted-suite:<path>`: a join row naming it
#     goes stale, a guaranteed guard red), or a MODIFIED suite gains a line that
#     DEFINES a doppler/ssh/gh/terraform stub (function opener, a
#     heredoc/redirect writing a path ending /<verb>, or a `*stub <verb>` or
#     `stub_cmd <verb>` helper call at any position). Comment lines and removed lines never fire. Every
#     added-line read is `--text --no-ext-diff --no-textconv` (a NUL byte or a
#     `-diff` attribute must not blind it) and literal-pathspec.
#     Blind spots, by design (the lane does not claim the sweep verdict; CI runs
#     the guard and owns it): a shim built in a loop over verb names carries no
#     literal definition line; a producer-side edit (a `| gh ...` line added to a
#     non-suite file) mints no added suite or stub line; a stub defined in a
#     sourced NON-suite helper (G1-2) and a deleted producer are not read; a bare
#     `| grep -q` added anywhere (G1-5) changes the sweep verdict without minting
#     a producer-join pair; `ci-deploy-test-NN-*.sh` fragments and one-hop sourced
#     libs (the guard's own second split-suite layout) are not admitted; neither are
#     `lib/test-*.sh` (the guard's TESTSHAPE, hyphen `test-` only, reads them as test
#     files; suite_shaped rejects them under lib/), a stub defined in a `/test/` or
#     `/tests/` helper whose name is not suite-shaped (`gh-stub.sh`), and an owner token
#     added to a suite that already stubs the verb. The
#     trigger scope is settled by CTO ruling (#13916 plan, review-panel rows);
#     CI selects the guard suite by its own edge selection (a tracked-code path
#     moved), not by this trigger, so the lane is a subset of what CI can catch.
#   workflow-consumers (#13762 retro, Guard 2) — fires `workflow-moved:<path>` when
#     a branch-side path (added, edited, deleted, either side of a rename) is under
#     .github/workflows/; no merge base SKIPs reason=no-merge-base. It runs
#     scripts/workflow-consumer-suites.sh over the branch list: every census row of
#     scripts/workflow-consumer-census.tsv first (never capped), then up to 12 suites
#     naming a changed workflow. It has no budget of its own; COND_TIMEOUT kills it
#     and F3 scores that kill. Blind spots: a workflow moved only on main; consumers
#     outside the `scripts` group (needs-deps SKIP); a suite reading a workflow
#     through a composed path (neither the name match nor the idiom sees it); census
#     rows moved to `exclude` for cost (CI runs them). Since #14136 the selector runs its selection in a bounded
#     pool (width 4, lane tokens from scripts/lib/test-suite-lanes.sh) and prints `dropped ... reason=cost` for a
#     named suite its static cost admission cuts (CI runs it); its log is retained on PASS too (R8, tally_member).
#   Any OTHER conditional name is not silently skipped: it fires with
#   `trigger=unknown-member-trigger:<name>` (fail toward coverage).
# KB-CONSUMERS TRIGGER COVERS DECLARED INPUTS ONLY. The runner's `--affected`
# selection also follows the suite's traced source closure (every file under
# scripts/lib/, the libs test-all.sh sources), its runner-changed substring
# fallback, and its no-merge-base fallback; the lane matches none of those, and
# skips `knowledge-base/` by name. CI selects the member by the runner's own
# `--affected` selection, which the lane trigger only approximates. With no merge
# base this member SKIPs (reason=no-merge-base, by ruling) where grep-q-pipe-guard
# fires; the receipt names the cause rather than a bare no-trigger.
#
# RECEIPT. One `RATCHET_LANE member=<name> tier=<t> verdict=<v> seconds=<n>` line
# per member, a `RATCHET_LANE merge=<state>` line, and a terminal
# `RATCHET_LANE verdict=PASS|RED|UNMEASURED|MERGE_CONFLICT|ABORT` line.
# Exit: 0 pass · 1 member red · 2 infra abort / merge conflict · 3 unmeasured.
# A member killed at its bound (rc 124/137) is `verdict=TIMEOUT` with
# `load=<1m>/<cores> overloaded=yes|no` appended: overloaded means peak load1
# across the member's execution window (start, periodic samples, and kill time)
# strictly above the core count; an unreadable load or core
# count reads `unknown` and is not overloaded. Its log is retained, never tailed
# (a killed run's output is not a verdict).
# MAIN COMPARISON (#14462). A branch-tier member with a measured bound (see
# BRANCH-TIER BOUND) killed at `overloaded=no` runs once more, the same suite path
# from a detached worktree of origin/main's commit (resolved once per run, right
# before the merge, which merges that same commit; $PARENT/main-baseline, created lazily once per run, removed on
# every exit) under the same bound and env. Its
# TIMEOUT line then ends `main=<class>` AFTER `overloaded=no`, as the line's last
# field; an `overloaded=yes` line, an unmeasured (flat-bound) branch member and
# every fast/conditional member never get one. Classes: `timeout` (main also
# timed out: host-slow, soft), `unchecked` (the remaining LANE_BUDGET is below the
# bound, before or after the first worktree add, or the add's allowance is under
# 1 s or the add was killed at that budget-derived allowance: soft, and dispatch
# stops with a budget ABORT), `pass` (main finishes: a branch defect), `red` (main
# exits non-zero itself), `absent` (no such file on origin/main), `unavailable`
# (origin/main unresolved or the comparison's worktree add failed; a
# `RATCHET_LANE main-baseline=degraded reason=<r>` line says which). Only timeout
# and unchecked are soft; when the comparison ran and main did
# not pass, its log is retained (never tailed) under `<member>.main-baseline`.
# When every non-PASS member is an overloaded TIMEOUT or a host-slow
# (`main=timeout`) TIMEOUT, the lane ends `verdict=UNMEASURED` (exit 3, still not
# a PASS): the host, not the branch, decided it; a `host_slow=<n>` field (only
# when n > 0) counts the host-slow members. At default bounds its hint names
# the one retry with raised bounds, and with any bound raised it names no
# PREPUSH_LANE_ assignment (the READY_LANE verdict block in ready-run-wait.md
# decides). Any RED member, or any other TIMEOUT at load <= cores, ends RED.
# A budget ABORT after an overloaded TIMEOUT or a host-slow / `main=unchecked`
# TIMEOUT, with no hard-RED member, carries `retry=load` (that retry and
# UNMEASURED's are the same single retry; ready-run-wait.md owns the text).
# BRANCH-TIER BOUND (#14319, #14399, #14462; deliberately no suite-durations.tsv affected
# edge: the tables are read at runtime from the merged scratch, and the suite uses
# fixture tables). A branch-tier member with a `measured` row in any table of
# SUITE_DURATION_TABLES (scripts, infra, heavy, in that order) in the MERGED tree
# runs under min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s))) when all three bounds
# are default, and under min(COND_TIMEOUT, max(B, 3 x measured_s)) when any of
# MEMBER_TIMEOUT, COND_TIMEOUT or LANE_BUDGET is non-default (the ready path's one
# retry and its load-gated run: 466 s -> 1398 at COND 1800); measured_s = ms/1000
# truncated (509421 ms -> 509 s -> 764 at default bounds). An exact repo-path row in ANY table wins
# over every label row; otherwise the first run_suite label row in declared order
# (the label comes from the lane's own --enumerate-commands probe; a degraded probe
# drops only the label key). A duplicate key resolves in declared order; a missing
# table is skipped without hiding the others; `floor` and `estimate` rows are
# ignored; no row or no readable table leaves MEMBER_TIMEOUT. When the bound differs
# from MEMBER_TIMEOUT the lane prints its own
# `RATCHET_LANE bound member=<name> measured_s=<n> bound_s=<b>` line before the
# member runs; the bound is never a member_line field. The only field a member
# line gains is the trailing `main=<class>` above (the ready verdict block reads
# member_line's $2, $4, $NF and any `load=` field, and `$NF == "overloaded=yes"` is unchanged
# because that line never carries it). Fast and conditional members and
# LANE_BUDGET are unchanged.
#
# `--print-members` prints the member table and exits BEFORE any fetch, worktree
# or suite runs — safe for preflight probes.
#
# TEST SEAMS (documented, read by scripts/pre-push-ratchet-lane.test.sh). They
# are ambient env vars, so they are also reachable in hook context — env
# control of the hook already implies code execution, but treat them as
# operator/test-facing, never as untrusted input:
#   PREPUSH_LANE_MEMBERS_FILE  — substitute member table (name|tier|argv rows)
#   PREPUSH_LANE_WORKTREE_DIR  — pin the scratch worktree path (a pre-existing
#                                non-empty dir exercises the add-failure arm)
#   PREPUSH_LANE_MEMBER_TIMEOUT / PREPUSH_LANE_FETCH_TIMEOUT /
#   PREPUSH_LANE_CONDITIONAL_TIMEOUT / PREPUSH_LANE_BUDGET — bound overrides.
#                                An explicit (non-empty) MEMBER_TIMEOUT below
#                                the default 300 runs every branch member
#                                verbatim; at or above it, it is the floor B
#                                of the derived branch-tier bound above. Any
#                                of the three set to a non-default value
#                                selects the 3x arm of that bound (1.5x when
#                                all three are default; an explicit 300 is
#                                default).
#   PREPUSH_LANE_LOADAVG_FILE  — the load source sampled across a member's run
#                                window (default /proc/loadavg; first field = load1)
#   PREPUSH_LANE_LOAD_SAMPLE_INTERVAL — seconds between background load samples
#                                during a member run (positive ASCII integer, default 5)
#   PREPUSH_LANE_CORES         — the core count compared against it (default
#                                getconf _NPROCESSORS_ONLN, then nproc)
#   SOLEUR_SCRATCH_ROOT — honoured by scripts/lib/scratch-root.sh
#
# PUSHED REFS. The hook's stdin ref list is deliberately not read: the lane
# always gates HEAD vs origin/main, so `git push origin <other>:main` or a tag
# push evaluates HEAD's diff, not the pushed ref's. The receipt's base=/merge=
# lines certify the HEAD tree only. That is the right scope for a cheap local
# net — the required `test` context remains the merge gate (ADR-183).
set -euo pipefail

# The scrub below names credential variables (GH_TOKEN & family), which puts
# this file in scope for lint-shell-trace-credential-refusal (#7797): under -x
# the trace would print the names — and any _TOKEN/_SECRET expansion the file
# ever gains — verbatim. Refuse tracing unconditionally.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Git-hook env scrub — lefthook/git export the git-location family, and every git
# call below (and every member's) must target THIS repo's worktree, never the
# exporting parent's. The unset list is the canonical GIT_LOCATION_VARS
# (plugins/soleur/test/lib/git-fixture-env.ts) plus SSH_ASKPASS — the one
# execution vector with no GIT_ prefix — pinned by the suite against the source
# of truth. One `unset` line so the parity arm can read it.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_TEMPLATE_DIR GIT_EXEC_PATH SSH_ASKPASS
# Ambient CI/GITHUB_*/LEFTHOOK* inheritance has produced false-local-green
# (learnings 2026-10-01): scrub by prefix so no member reads a runner's
# environment as the tree's truth. Trace vars are presence-checked — a `=0`
# export would ENABLE them (#8474) — so they are removed, never zeroed.
for _v in ${!CI@} ${!GITHUB_@} ${!LEFTHOOK@} ${!GIT_TRACE@} GIT_CURL_VERBOSE; do
  unset "$_v"
done
unset _v

# Explicitness is read before the default assigns: an exported EMPTY value is not explicit (it falls to the default,
# as `:-` does). branch_bound reads both.
MEMBER_TIMEOUT_DEFAULT=300
MEMBER_TIMEOUT_EXPLICIT="${PREPUSH_LANE_MEMBER_TIMEOUT:+1}"
MEMBER_TIMEOUT="${PREPUSH_LANE_MEMBER_TIMEOUT:-$MEMBER_TIMEOUT_DEFAULT}"
FETCH_TIMEOUT="${PREPUSH_LANE_FETCH_TIMEOUT:-90}"
COND_TIMEOUT_DEFAULT=900
# The committed duration tables branch_bound reads, in declared order: scripts (group=light), infra (group=infra),
# heavy (group=heavy). Order resolves a key present in two tables. Keep this one line: pre-push-ratchet-lane.test.sh
# Arm 30 (f) parses it and requires it to equal the tracked *suite-durations*.tsv set (#14399).
SUITE_DURATION_TABLES=(scripts/suite-durations.tsv apps/web-platform/infra/suite-durations.tsv scripts/suite-durations-heavy.tsv)
COND_TIMEOUT="${PREPUSH_LANE_CONDITIONAL_TIMEOUT:-$COND_TIMEOUT_DEFAULT}"
BRANCH_TIER_CAP=12
# Whole-lane bound: per-member caps still permit a pathological tail (every
# member timing out serially). Past this, dispatch stops and the lane ABORTs —
# a lane that could not evaluate cannot certify (same fail-closed shape as
# exit 2 elsewhere in this file).
LANE_BUDGET_DEFAULT=1800
LANE_BUDGET="${PREPUSH_LANE_BUDGET:-$LANE_BUDGET_DEFAULT}"
# BOUNDS_DEFAULT: 1 when all three bounds equal their defaults (string compare, so an explicit 300 is default), else 0.
# The one non-default predicate: branch_bound picks 1.5x or 3x from it and the UNMEASURED hint split reads it, so the two
# can never disagree (#14462).
BOUNDS_DEFAULT=0
if [[ "$MEMBER_TIMEOUT" == "$MEMBER_TIMEOUT_DEFAULT" && "$COND_TIMEOUT" == "$COND_TIMEOUT_DEFAULT" \
      && "$LANE_BUDGET" == "$LANE_BUDGET_DEFAULT" ]]; then
  BOUNDS_DEFAULT=1
fi

# --- Member table ---------------------------------------------------------------
# Rows: name|tier|argv. tier ∈ fast|conditional. __BASE__ expands to the
# branch/origin-main merge base at dispatch. __BRANCH_ALL__ expands, in the same
# step, to the `printf %q`-quoted path of $BRANCH_ALL: the branch's own change
# list (newline-delimited, computed BEFORE the in-scratch merge), because members
# run in the merged scratch, where a HEAD diff would also carry main's changes.
# A member whose argv names either placeholder SKIPs reason=no-merge-base when
# there is no merge base. Parity with the registrations these
# members come from is asserted by the suite — a member row whose argv is not the
# argv CI/test-all runs is drift, and drift is what this lane exists to catch.
# One sanctioned exception: workflow-consumers is a lane-only argv (no CI or
# test-all registration runs the selector with --run); the suite checks it
# against a `probe:scripts/workflow-consumer-suites.sh` source instead, so its
# drift is the probe's argv, not a CI registration's.
# __LANE_MEMBERS_BEGIN__
LANE_MEMBERS=(
  "lint-trap-tempfile-ownership|fast|python3 scripts/lint-trap-tempfile-ownership.py --check-highwater"
  "lint-supabase-deprecated-endpoints|fast|bash scripts/lint-supabase-deprecated-endpoints.sh --check-highwater"
  "lint-diagnosis-claims|fast|bash scripts/lint-diagnosis-claims.test.sh"
  "lint-cve-safe-status-live|fast|python3 -I scripts/lint-cve-safe-status.py"
  "alarm-issue-filing-guard|fast|bash scripts/alarm-issue-filing-guard.test.sh"
  "lint-workflow-step-env-refs|fast|python3 scripts/lint-workflow-step-env-refs.py"
  "plugin-root-anchor-debt|fast|bash scripts/plugin-root-anchor-debt.sh"
  "fixture-relative-assert|fast|bash plugins/soleur/test/fixture-relative-assert.test.sh"
  "fixture-dir-operand-assert|fast|bash plugins/soleur/test/fixture-dir-operand-assert.test.sh"
  "fixture-cd-containment|fast|bash plugins/soleur/test/fixture-cd-containment.test.sh"
  "skill-body-budget|fast|python3 scripts/lint-skill-body-budget.py --base __BASE__"
  "rule-bodies|fast|python3 scripts/lint-rule-bodies.py --check --base __BASE__"
  "test-all-corpus-weight-budget|fast|bash scripts/test-all-corpus-weight-budget.test.sh"
  "context-sanitize|fast|bash .claude/hooks/lib/context-sanitize.test.sh"
  "test-affected-kb-consumers|conditional|bash scripts/test-affected-kb-consumers.test.sh"
  "grep-q-pipe-guard|conditional|bash .claude/hooks/grep-q-pipe-guard.test.sh"
  "workflow-consumers|conditional|bash scripts/workflow-consumer-suites.sh --changed-from __BRANCH_ALL__ --run --cap 12"
  "check10-manifest|conditional|bash plugins/soleur/test/preflight-check10-suite-integrity.test.sh --manifest-only"
)
# __LANE_MEMBERS_END__

# Conditional-tier trigger inputs: when any of these moved on EITHER side of the
# merge delta, the kb-consumers ratchet can newly fail and its member runs.
KB_CONSUMERS_INPUTS=(
  "apps/web-platform/infra/cloud-init.yml"
  "apps/web-platform/infra/doppler-config-inventory.txt"
  "apps/web-platform/infra/webhook-tls.tf"
  "apps/web-platform/package-lock.json"
  "apps/web-platform/scripts/vitest-related.sh"
  "apps/web-platform/test/global-setup-git-tripwire.ts"
  "apps/web-platform/test/repo-wide-containment.test.ts"
  "apps/web-platform/vitest.config.ts"
  ".github/actions/cf-tunnel-ssh-bridge/action.yml"
  ".github/scripts/test/run-all.sh"
  ".github/workflows/apply-deploy-pipeline-fix.yml"
  ".github/workflows/apply-web-platform-infra.yml"
  ".github/workflows/ci.yml"
  ".github/workflows/scheduled-terraform-drift.yml"
  ".github/workflows/workspaces-luks-recut.yml"
  ".gitignore"
  "glob:apps/web-platform/infra/*run-registered-suites*.sh"
  "glob:scripts/*battery-tag-authorship-mutations.test*.sh"
  "glob:scripts/*battery-tag-authorship.test*.sh"
  "glob:scripts/*guard-vacuity-floor.test*.sh"
  "glob:scripts/*lint-orphan-test-suites*.sh"
  "glob:scripts/*lint-orphan-test-suites.test*.sh"
  "glob:scripts/*test-all-affected.test*.sh"
  "knowledge-base/"
  "plugins/soleur/scripts/generate-c4-from-components.ts"
  "plugins/soleur/test/c4-from-components.test.sh"
  "plugins/soleur/test/test-helpers.sh"
  "scripts/cf-tunnel-liveness-gate-mutations.test.sh"
  "scripts/check-cloudflare-token-drift.sh"
  "scripts/check-cloudflare-token-drift.test.sh"
  "scripts/lib/test-affected-paths.sh"
  "scripts/lib/test-selection-cache.sh"
  "scripts/registry-pull-path-health.sh"
  "scripts/registry-restore-from-ghcr.sh"
  "scripts/suite-exit-class-parity.test.sh"
  "scripts/suite-shard-legs.tsv"
  "scripts/test-affected-kb-consumers.baseline.txt"
  "scripts/test-affected-kb-consumers.test.sh"
  "scripts/test-all.sh"
  "scripts/zot-mirror-diagnosis.sh"
  "tests/scripts/lib/restore-engine-header.sh"
  "tests/scripts/test-plan-gate-preamble.sh"
  "tests/scripts/test-registry-gate-mutation-battery.sh"
  "tests/scripts/test-registry-pull-path-health.sh"
  "tests/scripts/test-registry-restore-from-ghcr.sh"
)

MEMBERS=()
if [[ -n "${PREPUSH_LANE_MEMBERS_FILE:-}" ]]; then
  while IFS= read -r _line; do
    [[ -z "${_line// }" || "$_line" == \#* ]] && continue
    MEMBERS+=("$_line")
  done < "$PREPUSH_LANE_MEMBERS_FILE"
else
  MEMBERS=("${LANE_MEMBERS[@]}")
fi

if [[ "${1:-}" == "--print-members" ]]; then
  # Pure print arm — runs before any repo, fetch or worktree dependency.
  for _row in ${MEMBERS[@]+"${MEMBERS[@]}"}; do
    printf '%s\n' "$_row"
  done
  exit 0
fi

say() { printf 'RATCHET_LANE %s\n' "$@"; }
# san — strip control chars from anything a member/receipt field interpolated
# into a receipt line (branch file names are pushed-branch-controlled bytes;
# a raw control char could overprint or forge receipt lines for a human
# reader — the exit code stays authoritative regardless).
san() { printf '%s' "$1" | LC_ALL=C tr -d '[:cntrl:]'; }
# member_line <name> <tier> <verdict> <seconds> [extra] — the 5th arg is a
# raw `key=value` field (reason=no-trigger, trigger=input-moved:x, …), not a
# bare reason string.
member_line() {
  printf 'RATCHET_LANE member=%s tier=%s verdict=%s seconds=%s%s\n' \
    "$(san "$1")" "$2" "$3" "$4" "${5:+ $(san "$5")}"
}

VERDICT_EMITTED=0
# verdict_out <fields> — the single terminal-line emitter so the EXIT trap can
# tell a scored exit from an unguarded one (set -e abort, assert_fixture_dir
# FATAL). Every exit path must either route through this or abort().
verdict_out() { VERDICT_EMITTED=1; say "verdict=$*"; }
# abort <merge-field-or-dash> <reason> — infra aborts always carry a receipt
# line and exit 2. "-" suppresses the merge= field for mid-dispatch aborts.
abort() {
  [[ "${1:-}" == "-" ]] || say "merge=$1"
  verdict_out "ABORT members=${members_run:-0} red=${members_red:-0} seconds=$(( $(date +%s) - T0 )) reason=${2:-abort} hint='members: bash scripts/pre-push-ratchet-lane.sh --print-members'"
  exit 2
}

# BYTE-IDENTICAL to plugins/soleur/test/test-helpers.sh's assert_fixture_dir() —
# the operand-provenance ratchets recognise ONLY this executed statement. The
# lane is not a fixture builder, but every `git -C "$REPO_ROOT"` below is a dir
# operand the corpus scanner insists on seeing guarded; REPO_ROOT is bound from
# `git rev-parse` output, so the guard is also the honest empty/relative check.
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

T0="$(date +%s)"

REPO_ROOT=""
if ! REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"; then
  abort "skipped:not-a-repo" "not-a-repo"
fi
assert_fixture_dir "$REPO_ROOT"

# A bound is optional on hosts without coreutils `timeout` — stock macOS ships
# neither `timeout` nor `gtimeout`, and a missing bound must never read as a
# member failure. The bare fallback is the documented portability arm; it is
# disclosed on the receipt (`bounds=unbounded`) rather than silent.
TO_BIN=""
if command -v timeout >/dev/null 2>&1; then TO_BIN="timeout"
elif command -v gtimeout >/dev/null 2>&1; then TO_BIN="gtimeout"
fi

# Members are dispatched by argv; a missing interpreter must not read as a
# ratchet RED — it is a SKIP (reason=no-python3), not a violation.
HAVE_PY3=1
command -v python3 >/dev/null 2>&1 || HAVE_PY3=0

# run_bounded <secs> <cmd...> — run under the timeout binary when one exists.
# `-k 10` escalates to SIGKILL 10s after SIGTERM expiry so a TERM-ignoring child
# or open grandchild cannot hang the lane (both GNU timeout and Homebrew
# gtimeout support `-k`; rc 137 is already scored as TIMEOUT at dispatch).
run_bounded() {
  local _secs="$1"; shift
  local _rc=0
  if [[ -n "$TO_BIN" ]]; then
    "$TO_BIN" -k 10 "$_secs" "$@" || _rc=$?
  else
    "$@" || _rc=$?
  fi
  return "$_rc"
}

# --- Fetch (bounded) -------------------------------------------------------------
fetch_rc=0
run_bounded "$FETCH_TIMEOUT" git -C "$REPO_ROOT" fetch --no-tags --quiet origin main || fetch_rc=$?

# --- Base + branch diff -----------------------------------------------------------
BASE=""
if ! BASE="$(git -C "$REPO_ROOT" merge-base origin/main HEAD 2>/dev/null)"; then
  BASE=""
fi

# Nothing to gate: the branch carries no diff vs origin/main — same early exit
# as scripts/hooks/pre-push. Measured post-fetch so a stale remote-tracking ref
# cannot green a branch that only LOOKED empty.
if [[ -n "$BASE" ]] && git -C "$REPO_ROOT" diff --quiet --ignore-submodules=none "$BASE" HEAD; then
  say "merge=skipped:no-diff base=$BASE"
  verdict_out "PASS members=0 red=0 seconds=$(( $(date +%s) - T0 )) merge=skipped:no-diff"
  exit 0
fi

# --- Scratch worktree --------------------------------------------------------------
if [[ ! -f "$SCRIPT_DIR/lib/scratch-root.sh" ]]; then
  abort "skipped:no-scratch-lib" "no-scratch-lib"
fi
# shellcheck source=/dev/null
source "$SCRIPT_DIR/lib/scratch-root.sh"
# The runner's `glob:` classifier, so the trigger reads KB_CONSUMERS_INPUTS with
# the grammar the runner declared them in. Absent or unsourceable, kb_input_hit
# fails WIDE (a glob entry matches) and the receipt says so. `|| true` as the
# runner does: a source failure here would exit before the EXIT trap is armed,
# with no verdict line.
if [[ -f "$SCRIPT_DIR/lib/affected-glob.sh" ]]; then
  # shellcheck source=/dev/null
  source "$SCRIPT_DIR/lib/affected-glob.sh" || true
fi
LANE_BASE=""
if ! LANE_BASE="$(soleur_scratch_root)"; then
  abort "skipped:no-scratch-root" "no-scratch-root"
fi
PARENT=""
if ! PARENT="$(mktemp -d "$LANE_BASE/prepush-lane.XXXXXXXX")"; then
  abort "skipped:mktemp-failed" "mktemp"
fi
# --- Window-peak load sampling (Guard 3, #13762 retro; #14437) --------------------
# Defined ABOVE cleanup(), pipe_guard_reason(), and the marked splice blocks so
# early-abort exits can always call stop_load_sampler() and Arm 26/Arm 3 anchors
# stay untouched. Read-only, the review-scan-gate `_read_load1` shape.
LOAD_PEAK_FILE=""
LOAD_SAMPLER_PID=""
TL_FIELD=""
TL_OVER=0

lane_load1() {
  local v="" f="${PREPUSH_LANE_LOADAVG_FILE:-/proc/loadavg}"
  if [[ -f "$f" && -r "$f" ]]; then
    { read -r -n 64 v _ <"$f"; } 2>/dev/null || true
  fi
  if [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then printf '%s' "$v"; else printf 'unknown'; fi
}
lane_cores() {
  local n=""
  if [[ -n "${PREPUSH_LANE_CORES+x}" ]]; then
    n="$PREPUSH_LANE_CORES"
  else
    n="$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)"
    [[ "$n" =~ ^[1-9][0-9]*$ ]] || n="$(nproc 2>/dev/null || true)"
  fi
  if [[ "$n" =~ ^[1-9][0-9]*$ ]]; then printf '%s' "$n"; else printf 'unknown'; fi
}
stop_load_sampler() {
  if [[ -n "${LOAD_SAMPLER_PID:-}" ]]; then
    local _sp="$LOAD_SAMPLER_PID"
    kill -TERM "$_sp" 2>/dev/null || true
    local _d=0
    while (( _d < 20 )) \
      && kill -0 "$_sp" 2>/dev/null \
      && [[ "$(ps -o stat= -p "$_sp" 2>/dev/null)" != Z* ]]; do
      sleep 0.05; _d=$(( _d + 1 ))
    done
    if (( _d >= 20 )) \
      && kill -0 "$_sp" 2>/dev/null \
      && [[ "$(ps -o stat= -p "$_sp" 2>/dev/null)" != Z* ]]; then
      local _sp_kids _sp_kid
      _sp_kids="$(pgrep -P "$_sp" 2>/dev/null || true)"
      for _sp_kid in $_sp_kids; do
        kill -KILL "$_sp_kid" 2>/dev/null || true
      done
      kill -KILL "$_sp" 2>/dev/null || true
    fi
    wait "$_sp" 2>/dev/null || true
    LOAD_SAMPLER_PID=""
  fi
  return 0
}
start_load_sampler() { # [member_bound_s]
  stop_load_sampler
  LOAD_PEAK_FILE="$PARENT/member-load-peak.txt"
  assert_fixture_dir "$LOAD_PEAK_FILE"
  printf '%s\n' "$(lane_load1)" > "$LOAD_PEAK_FILE"
  local _interval=5
  if [[ "${PREPUSH_LANE_LOAD_SAMPLE_INTERVAL:-}" =~ ^[0123456789]{1,6}$ ]] \
    && (( 10#$PREPUSH_LANE_LOAD_SAMPLE_INTERVAL > 0 )); then
    _interval=$(( 10#$PREPUSH_LANE_LOAD_SAMPLE_INTERVAL ))
  fi
  local _bound_s="${1:-0}" _cap_s=0
  [[ "${LANE_BUDGET:-}" =~ ^[0123456789]{1,6}$ ]] && _cap_s=$(( 10#$LANE_BUDGET ))
  if [[ "$_bound_s" =~ ^[0123456789]{1,6}$ ]] && (( 10#$_bound_s > _cap_s )); then
    _cap_s=$(( 10#$_bound_s ))
  fi
  (( _cap_s > 0 )) || _cap_s="$LANE_BUDGET_DEFAULT"
  local _lane_pid=$$
  local _sp_cap=$(( SECONDS + _cap_s + 60 ))
  (
    set +e
    _sp_sleep=""
    trap '[[ -n "$_sp_sleep" ]] && kill -TERM "$_sp_sleep" 2>/dev/null; exit 0' TERM
    trap '' PIPE
    while kill -0 "$_lane_pid" 2>/dev/null \
      && [[ "$(ps -o stat= -p "$_lane_pid" 2>/dev/null)" != Z* ]] \
      && [[ -f "$LOAD_PEAK_FILE" ]] \
      && (( SECONDS < _sp_cap )); do
      _t=0
      while (( _t < _interval )) && (( SECONDS < _sp_cap )); do
        sleep 1 & _sp_sleep=$!
        wait "$_sp_sleep" 2>/dev/null || true
        _sp_sleep=""
        _t=$(( _t + 1 ))
        kill -0 "$_lane_pid" 2>/dev/null || exit 0
        [[ "$(ps -o stat= -p "$_lane_pid" 2>/dev/null)" != Z* ]] || exit 0
        [[ -f "$LOAD_PEAK_FILE" ]] || exit 0
      done
      [[ -f "$LOAD_PEAK_FILE" ]] || exit 0
      printf '%s\n' "$(lane_load1)" >> "$LOAD_PEAK_FILE" 2>/dev/null || exit 0
    done
  ) </dev/null >/dev/null 2>&1 &
  LOAD_SAMPLER_PID=$!
  return 0
}
# timeout_load — compute window peak across start, periodic samples, and kill time:
# sets TL_FIELD (`load=<peak>/<cores> overloaded=yes|no`) and TL_OVER (1 when peak > cores
# as decimals, else 0). Preserves exact raw decimal strings (e.g. 32.00) in one awk pass.
# Not a capture subshell: the caller reads both globals.
timeout_load() {
  stop_load_sampler
  local l c res peak over
  l="$(lane_load1)"; c="$(lane_cores)"; TL_OVER=0
  res="$( { [[ -n "${LOAD_PEAK_FILE:-}" && -f "$LOAD_PEAK_FILE" ]] && cat "$LOAD_PEAK_FILE" 2>/dev/null || true; printf '%s\n' "$l"; } \
    | LC_ALL=C awk -v c="$c" '
      $1 ~ /^[0-9]+(\.[0-9]+)?$/ { v = $1 + 0; if (!seen || v > max_v) { max_v = v; max_s = $1; seen = 1 } }
      END {
        p = seen ? max_s : "unknown"
        o = (seen && c ~ /^[1-9][0-9]*$/ && max_v > c + 0) ? 1 : 0
        print p, o
      }
    ' )"
  read -r peak over <<<"${res:-unknown 0}"
  [[ -n "$peak" ]] || peak="unknown"
  TL_OVER="${over:-0}"
  TL_FIELD="load=$peak/$c overloaded=$( (( TL_OVER == 1 )) && echo yes || echo no)"
}

SCRATCH=""
SCRATCH_OWNED=0
# The main comparison's worktree (#14462): always under $PARENT, so the rm -rf below removes its tree. MAIN_WT_STATE is
# "" (never tried) -> attempted (set BEFORE the add) -> ok | failed; `unresolved` when origin/main does not resolve
# (no add is ever tried, so the degraded line prints once). Cleanup removes the registration only after an add was
# attempted (attempted|ok|failed): `unresolved` and "" registered nothing, so they trigger no remove and no prune.
# MAIN_SHA is origin/main's commit, resolved once right before the merge (empty: unresolved).
MAIN_WT="$PARENT/main-baseline"
MAIN_WT_STATE=""
MAIN_SHA=""
cleanup() {
  stop_load_sampler
  # The main comparison's registration goes first, while $MAIN_WT still exists: a targeted remove (--force twice also
  # removes a registration an interrupted add left locked). Only when that fails does the prune after the rm -rf run,
  # and git offers no narrower prune than the whole repository's.
  local _mwt_left=0
  case "${MAIN_WT_STATE:-}" in
    attempted|ok|failed)
      git -C "$REPO_ROOT" worktree remove --force --force "$MAIN_WT" >/dev/null 2>&1 || _mwt_left=1 ;;
  esac
  # Only ever remove a worktree the lane itself created — an env-pinned
  # PREPUSH_LANE_WORKTREE_DIR that add failed on may be a pre-existing
  # registered worktree of this repo; removing it would destroy that state.
  if [[ "${SCRATCH_OWNED:-0}" == 1 && -n "${SCRATCH:-}" ]]; then
    git -C "$REPO_ROOT" worktree remove --force "$SCRATCH" >/dev/null 2>&1 || true
    # --expire=now: default prune expiry (~3mo) never reaps a fresh orphaned
    # registration — the crash-left case this line exists for.
    git -C "$REPO_ROOT" worktree prune --expire now >/dev/null 2>&1 || true
  fi
  if [[ -n "${PARENT:-}" && -d "${PARENT:-}" ]]; then
    assert_fixture_dir "$PARENT"
    rm -rf "$PARENT"
  fi
  # A registration the targeted remove could not take is pruned AFTER the rm -rf: the scratch arm's prune above runs
  # while $MAIN_WT still exists, so it cannot reap it.
  if (( _mwt_left == 1 )); then
    git -C "$REPO_ROOT" worktree prune --expire now >/dev/null 2>&1 || true
  fi
  # Any exit that reached the trap without a verdict (set -e abort, an
  # assert_fixture_dir FATAL) still owes the caller a terminal line —
  # exit 2 is the documented "infra abort" and must be readable as one.
  if [[ "${VERDICT_EMITTED:-0}" != 1 ]]; then
    say "verdict=ABORT members=0 red=0 seconds=$(( $(date +%s) - T0 )) reason=unguarded-exit"
  fi
}
# Signal traps EXIT rather than merely cleaning: a trapped INT/TERM/HUP must not
# resume dispatch — cleanup already deleted $PARENT, so every later member log
# write would fail into a deleted dir and read as cascading false-REDs.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
trap cleanup EXIT
# Guard the scratch parent for every write below — the operand-provenance
# ratchet reads only executed statements, and $PARENT chains to a sourced
# helper the corpus cannot resolve.
assert_fixture_dir "$PARENT"

if [[ -n "${PREPUSH_LANE_WORKTREE_DIR:-}" ]]; then
  SCRATCH="$PREPUSH_LANE_WORKTREE_DIR"
else
  SCRATCH="$PARENT/scratch"
fi
# The seam is the one filesystem operand that bypasses assert_fixture_dir by
# construction — an env value could be relative/`..`/synthetic; assert it like
# every other chained dir.
assert_fixture_dir "$SCRATCH"
add_rc=0
run_bounded "$MEMBER_TIMEOUT" \
  git -C "$REPO_ROOT" -c core.hooksPath=/dev/null worktree add --detach "$SCRATCH" HEAD \
  >/dev/null 2>&1 || add_rc=$?
if (( add_rc != 0 )); then
  abort "skipped:worktree-add-failed" "worktree-add"
fi
SCRATCH_OWNED=1
# TMPDIR pin — disk-backed (the non-tmpfs CI shape) but OUTSIDE the scratch
# worktree: a member's mktemp dir must not resolve `git rev-parse` against the
# lane's scratch repo — the first dogfood run showed fixture-dir-operand-assert
# losing its non-repository control exactly that way.
LANE_TMP="$PARENT/lane-tmp"
mkdir -p "$LANE_TMP" || abort "skipped:lane-tmp-failed" "lane-tmp"

# Shared env -i allowlist for EVERY spawned process — member dispatch, the
# branch tier, and the enumerate probes. Ambient vars must not reach a suite:
# GIT_SSH_COMMAND/GIT_ASKPASS/GIT_EXTERNAL_DIFF/GIT_CONFIG_* are exec vectors,
# BASH_ENV/LD_* preload code, GH_TOKEN/*_TOKEN/*_SECRET/*_API_KEY and *_proxy
# leak credentials into member environments, and runner-control vars
# (TEST_GROUP, SCRIPTS_SHARD, SOLEUR_SUBAGENT, SOLEUR_TEST_FORCE_ALL,
# SOLEUR_INCIDENT_SKIP, SOLEUR_ALLOW_FULL_GATE) stay scrubbed for member
# executions (TEST_GROUP env OVERRIDES the positional group arg in test-all.sh;
# the --enumerate-commands probe explicitly sets SOLEUR_TEST_FORCE_ALL=1 inline
# so --pr-gated registrations emit SUITE_COMMAND instead of DECLINED).
# The workflow-consumers selector's per-probe bound is derived here, not forwarded (env -i would strip it): a tenth of
# the conditional bound, so 90 s by default and 180 s on the ready block's one retry (FR1-F2).
PROBE_TIMEOUT_S=90
[[ "$COND_TIMEOUT" =~ ^[0-9]+$ ]] && (( COND_TIMEOUT / 10 > 0 )) && PROBE_TIMEOUT_S=$(( COND_TIMEOUT / 10 ))
LANE_ENV=(env -i
  PATH="${PATH:-/usr/local/bin:/usr/bin:/bin}" HOME="${HOME:-/tmp}"
  TMPDIR="$LANE_TMP" LANG="${LANG:-C.UTF-8}" USER="${USER:-lane}"
  LOGNAME="${LOGNAME:-lane}" SHELL="${SHELL:-/bin/sh}" TERM="${TERM:-dumb}"
  GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null WORKFLOW_CONSUMERS_PROBE_TIMEOUT="$PROBE_TIMEOUT_S")

# Diff manifests (computed BEFORE the in-scratch merge, so they describe the
# branch as pushed — the merged scratch is only where members execute). Guard
# each manifest var: the operand ratchet reads the chain's END var (LANE_BASE
# resolves through a sourced call), so guarding $PARENT alone misses them.
BRANCH_ALL="$PARENT/branch-all.txt"     # all changes incl. deletions (triggers)
MAIN_CHANGES="$PARENT/main-changes.txt" # what arrived on main since the fork
assert_fixture_dir "$BRANCH_ALL"
assert_fixture_dir "$MAIN_CHANGES"
if [[ -n "$BASE" ]]; then
  # NUL-delimited, rename-free, submodule-honest (the converted-reader form):
  # a renamed-away path stays visible by its OLD name, a non-ASCII/tab name
  # reaches the suite loop as raw bytes, and a hidden gitlink is listed. The
  # pipeline status (set -o pipefail) reaches the abort arm. A path containing a
  # newline splits into two lines here, so the trigger can miss it; CI covers it.
  git -C "$REPO_ROOT" diff -z --no-renames --ignore-submodules=none --name-only "$BASE" HEAD \
    | tr '\0' '\n' > "$BRANCH_ALL" || abort - "branch-diff-failed"
  git -C "$REPO_ROOT" diff -z --no-renames --ignore-submodules=none --name-only "$BASE" origin/main \
    | tr '\0' '\n' > "$MAIN_CHANGES" || abort - "main-diff-failed"
else
  : > "$BRANCH_ALL"; : > "$MAIN_CHANGES"
fi

is_suite_file() {
  # Basename conventions for registered suites. Exclusions: the test-all RUNNER
  # itself (basename test-all.sh matches test-*.sh but is not a suite — running
  # it bare is the rc=4 refusal the arm-13 dogfood caught) and anything under a
  # lib/ dir (test-affected-paths.sh et al. are sourced libraries, not suites).
  case "$1" in
    */lib/*|scripts/test-all.sh) return 1 ;;
  esac
  case "${1##*/}" in
    *.test.sh|test_*.sh|test-*.sh) return 0 ;;
    *) return 1 ;;
  esac
}

# kb_input_hit <entry> <path-list-file> — rc 0 when a listed path matches the
# entry as the runner reads a DECLARED entry: `_affected_add_declared_edge`
# mints the edge, `_diff_edge_hit` matches it (scripts/test-all.sh; grammar in
# the scripts/lib/test-affected-paths.sh header). A trailing `/` is a directory
# prefix; a `glob:` is classified by `_affected_glob_split` (`*` crosses `/`; a
# root-anchored pattern matches only dir-less paths), a metachar-free one being
# re-read as a plain path, as the mint does; anything else is an exact path. A
# malformed or unclassifiable glob matches (widen-only). Not mirrored, so the
# lane is NARROWER there: a slash-less entry naming a directory (the mint makes
# it a prefix) and a dir glob whose head is absent (the mint falls back to
# `^head/`). The suite's differential rows pin parity on the live inputs.
kb_input_hit() {
  local e="$1" list="$2" g line
  case "$e" in
    glob:*)
      g="${e#glob:}"
      declare -F _affected_glob_split >/dev/null || return 0
      _affected_glob_split "$g"
      case "$_AGS_CLASS" in
        literal) kb_input_hit "$g" "$list" ;;
        dir)
          while IFS= read -r line; do
            # shellcheck disable=SC2053 # $g is the pattern, unquoted on purpose
            [[ -n "$line" && "$line" == "$_AGS_HEAD"* && "$line" == $g ]] && return 0
          done < "$list"
          return 1
          ;;
        root)
          while IFS= read -r line; do
            # shellcheck disable=SC2053 # $g is the pattern, unquoted on purpose
            [[ -n "$line" && "$line" != */* && "$line" == $g ]] && return 0
          done < "$list"
          return 1
          ;;
        malformed|*) return 0 ;;
      esac
      ;;
    */)
      while IFS= read -r line; do
        [[ "$line" == "$e"* ]] && return 0
      done < "$list"
      return 1
      ;;
    *) grep -qxF -- "$e" "$list" ;;
  esac
}

# suite_shaped <path> [plain] — rc 0 when <path> is suite text a trigger reads: a
# sourced fragment of a split suite (#13099), or is_suite_file. With a second
# argument, a plain *.test.sh basename also counts, which is_suite_file rejects
# under a lib/ dir: the pipe-guard member (a new or edited lib/*.test.sh can mint
# a producer-join pair) passes it; the kb arm does not (a lib/ suite is a sourced
# helper there). One predicate for the added, deleted and modified loops, so a
# widening cannot reach one loop and miss another.
suite_shaped() {
  [[ "$1" == tests/scripts/argv-bearer-sweep/*.sh ]] && return 0
  [[ -n "${2:-}" && "${1##*/}" == *.test.sh ]] && return 0
  is_suite_file "$1"
}

# pipe_guard_reason — the grep-q-pipe-guard member's trigger (proposal 13751-02).
# Prints WHY and returns 0 when the branch ADDS a suite file, DELETES a
# suite-shaped path, or a modified suite gains a line defining a
# doppler/ssh/gh/terraform stub; rc 1 = no trigger. Every read is a FILE
# operand, never `producer | grep -q` (SIGPIPE under pipefail, the class the member
# itself guards). A diff that cannot be read, or a missing merge base, fires the
# member (fail toward coverage). Per-file diffs are --text (a NUL byte or a `-diff`
# attribute makes git print `Binary files differ` with no `+` lines),
# --no-ext-diff/--no-textconv (no configured driver rewrites the text), and
# --literal-pathspecs (a branch-controlled name is a path, never pathspec magic);
# every grep over a diff is `-a` for the same NUL reason, and every pattern grep is
# `LC_ALL=C` (an invalid byte on a stub line must not defeat a `[^...]` class). A read
# that fails (the write of the added-lines file, or a grep that exits 2) fires
# `stub-diff-error:<path>`, never "no trigger".
pipe_guard_reason() {
  if [[ -z "$BASE" ]]; then printf 'no-merge-base'; return 0; fi
  local bf V pat_fn pat_fn2 pat_path pat_help pat_unhelp pg_rc
  assert_fixture_dir "$PARENT"
  # (1) every ADDED path, NUL-safe and rename-free. A new suite can mint a
  # producer-join pair; the shape condition is suite_shaped with the plain
  # *.test.sh term.
  if ! git -C "$REPO_ROOT" diff -z --no-renames --ignore-submodules=none --diff-filter=A --name-only "$BASE" HEAD \
      > "$PARENT/branch-added.nul"; then
    printf 'added-diff-error'; return 0
  fi
  if ! tr '\0' '\n' < "$PARENT/branch-added.nul" > "$PARENT/branch-added.txt"; then
    printf 'added-diff-error'; return 0
  fi
  while IFS= read -r bf; do
    [[ -n "$bf" ]] || continue
    suite_shaped "$bf" plain || continue
    [[ -f "$SCRATCH/$bf" ]] || continue
    printf 'new-test-suite:%s' "$bf"; return 0
  done < "$PARENT/branch-added.txt"
  # (1b) every DELETED path: a join row naming a deleted suite goes stale, a
  # guaranteed guard red the author who forgot the row would not see locally. The
  # same shape predicate as (1); the file is gone from the scratch tree, so no -f.
  if ! git -C "$REPO_ROOT" diff -z --no-renames --ignore-submodules=none --diff-filter=D --name-only "$BASE" HEAD \
      > "$PARENT/branch-deleted.nul"; then
    printf 'deleted-diff-error'; return 0
  fi
  if ! tr '\0' '\n' < "$PARENT/branch-deleted.nul" > "$PARENT/branch-deleted.txt"; then
    printf 'deleted-diff-error'; return 0
  fi
  while IFS= read -r bf; do
    [[ -n "$bf" ]] || continue
    suite_shaped "$bf" plain || continue
    printf 'deleted-suite:%s' "$bf"; return 0
  done < "$PARENT/branch-deleted.txt"
  # (2) EVERY modified suite (not only the first): an added line that DEFINES a
  # stub of one of the four verbs ruled in scope. The guard's producer-join table
  # is keyed on more verbs (jq, git, curl, ...); a stub of one of those mints a
  # pair the guard judges and this trigger does not see.
  V='(doppler|ssh|gh|terraform)'
  pat_fn="^\+[[:space:]]*(function[[:space:]]+)?${V}[[:space:]]*\(\)[[:space:]]*\{"
  # pat_fn2 also fires on `function V {` (no parentheses), a shape the guard does not
  # derive; that over-fires harmlessly. pat_help's helper list mirrors HELPCALL in
  # .claude/hooks/grep-q-pipe-guard.test.sh — the lane suite pins the two together.
  pat_fn2="^\+[[:space:]]*function[[:space:]]+${V}([[:space:]{(]|$)"
  pat_path="(cat|printf)[^|]*>[[:space:]]*\"?[^ \"]*/${V}\"?([[:space:];]|$)"
  pat_help="^\+[[:space:]]*(make_stub|write_stub|stub_cmd|mkstub|stub)[[:space:]]+([^<>;|&)]*[[:space:]])?\"?([^[:space:]\"<>;|&)]*/)?${V}\"?([^A-Za-z0-9_.-]|\$)"
  # pat_unhelp: the guard's HELPRE is unanchored and takes any identifier ending in
  # `stub` (mk_stub, my_stub) at any position in the line (`cond && stub V`); the
  # anchored pat_help above does not. Over-firing is the safe direction: it also fires on prose
  # (`echo "no stub gh needed"`, a trailing comment, `unstub gh`); that is accepted, fail toward coverage.
  pat_unhelp="(^|[^A-Za-z0-9_])([A-Za-z0-9_]*stub|stub_cmd)[[:space:]]+\"?${V}\"?([^A-Za-z0-9_.-]|\$)"
  while IFS= read -r bf; do
    [[ -n "$bf" ]] || continue
    suite_shaped "$bf" plain || continue
    [[ -f "$SCRATCH/$bf" ]] || continue
    if ! git --literal-pathspecs -C "$REPO_ROOT" diff -U0 --text --no-ext-diff --no-textconv "$BASE" HEAD -- "$bf" > "$PARENT/pdiff.txt"; then
      printf 'stub-diff-error:%s' "$bf"; return 0
    fi
    # grep rc 1 is "no match"; rc >= 2 (unreadable file, bad write) is an error, never "no trigger".
    if ! { { LC_ALL=C grep -a '^+' "$PARENT/pdiff.txt" || [[ $? -eq 1 ]]; } \
      | { LC_ALL=C grep -aE -v '^\+[[:space:]]*#' || [[ $? -eq 1 ]]; } > "$PARENT/pg-added-lines.txt"; }; then
      printf 'stub-diff-error:%s' "$bf"; return 0
    fi
    pg_rc=0
    LC_ALL=C grep -aqE -e "$pat_fn" -e "$pat_fn2" -e "$pat_path" -e "$pat_help" -e "$pat_unhelp" "$PARENT/pg-added-lines.txt" || pg_rc=$?
    case "$pg_rc" in
      0) printf 'stubbed-verb:%s' "$bf"; return 0 ;;
      1) ;;
      *) printf 'stub-diff-error:%s' "$bf"; return 0 ;;
    esac
  done < "$BRANCH_ALL"
  return 1
}

# kb_trigger_member <name> — rc 0 when the name uses the kb-consumers trigger
# (the member by its production name; the suite's seam rows use that same name);
# the dispatch block also reads it to print the kb-trigger=degraded receipt only
# for that member.
kb_trigger_member() {
  case "${1:-}" in
    test-affected-kb-consumers) return 0 ;;
    *) return 1 ;;
  esac
}

# workflow_reason — the workflow-consumers member's trigger (#13762 retro). rc 0
# prints `workflow-moved:<first branch path under .github/workflows/>`; rc 1 = no
# trigger (stdout `no-merge-base` when there is no base). An unreadable branch list
# fires `workflow-list-error` (fail toward coverage).
workflow_reason() {
  if [[ -z "$BASE" ]]; then printf 'no-merge-base'; return 1; fi
  local p
  [[ -f "$BRANCH_ALL" && -r "$BRANCH_ALL" ]] || { printf 'workflow-list-error'; return 0; }
  while IFS= read -r p; do
    if [[ "$p" == .github/workflows/?* ]]; then printf 'workflow-moved:%s' "$p"; return 0; fi
  done < "$BRANCH_ALL"
  return 1
}

# check10_manifest_reason — the check10-manifest member's trigger (proposal 14990-03).
# rc 0 prints `check10-moved:<first matching branch path>`; rc 1 = no trigger
# (stdout `no-merge-base` when there is no base). Uses pure bash case (zero grep calls)
# to preserve the Arm 26 L27 diff-grep count pin.
check10_manifest_reason() {
  if [[ -z "$BASE" ]]; then printf 'no-merge-base'; return 1; fi
  local p
  [[ -f "$BRANCH_ALL" && -r "$BRANCH_ALL" ]] || { printf 'check10-list-error'; return 0; }
  while IFS= read -r p; do
    case "$p" in
      plugins/soleur/test/preflight-discoverability-test.test.ts | \
      plugins/soleur/test/observability-schema-parity.test.ts | \
      plugins/soleur/test/fullsuite-merge-gate.test.ts | \
      plugins/soleur/test/preflight-founder-check.test.ts | \
      plugins/soleur/test/fixtures/check10-test-manifest.txt | \
      plugins/soleur/test/preflight-check10-suite-integrity.test.sh)
        printf 'check10-moved:%s' "$p"; return 0 ;;
    esac
  done < "$BRANCH_ALL"
  return 1
}

# conditional_reason <member-name> — rc 0 prints WHY the conditional member fires;
# rc 1 = skip, and stdout, if any, is the skip reason (a fixed token such as
# `no-merge-base`; empty prints `no-trigger`); rc 2 is an internal abort. The
# name keys the trigger: grep-q-pipe-guard has its own predicate; the kb trigger
# serves test-affected-kb-consumers only; any other name fires as
# unknown-member-trigger (a new member added without a trigger runs rather than
# silently skipping). Defined ahead of the marked blocks because
# the suite's reorder arm splices those two regions — everything the dispatch
# block calls must already exist above them.
conditional_reason() {
  case "${1:-}" in
    grep-q-pipe-guard) pipe_guard_reason; return $? ;;
    workflow-consumers) workflow_reason; return $? ;;
    check10-manifest) check10_manifest_reason; return $? ;;
    *)
      if ! kb_trigger_member "${1:-}"; then
        printf 'unknown-member-trigger:%s' "${1:-}"; return 0
      fi ;;
  esac
  # No merge base: this trigger stays narrower than pipe-guard's (ruling), but the
  # skip carries its cause: rc 1 with `no-merge-base` on stdout, which the dispatch block prints.
  if [[ -z "$BASE" ]]; then printf 'no-merge-base'; return 1; fi
  local f bf kb_rc
  assert_fixture_dir "$PARENT"
  for f in "${KB_CONSUMERS_INPUTS[@]}"; do
    # `knowledge-base/` moved in 102 of 109 main commits (UTC days
    # 2026-11-26..12-02, origin/main 9c4d5188f6): matching it would run the 4-11 min member on nearly
    # every push. CI still selects on it (CTO ruling, #13336 follow-up).
    [[ "$f" == "knowledge-base/" ]] && continue
    if kb_input_hit "$f" "$BRANCH_ALL" || kb_input_hit "$f" "$MAIN_CHANGES"; then
      printf 'input-moved:%s' "$f"; return 0
    fi
  done
  # (b) a branch-touched suite gaining a knowledge-base/ read — the F2 shape.
  # Narrowed on BOTH axes (design-review P1): is_suite_file only — a markdown or
  # data file cannot register a consumer, and grepping every touched file's
  # content fired on ~73% of commits, collapsing the 1-2 min budget into the
  # 4-11 min member's cadence — and ADDED lines only, since a kb/ read that
  # already existed at the merge base is already in the consumer baseline.
  # The added-lines filter must grep a FILE, never `producer | grep -q`: under
  # pipefail, `grep -q` exits on first match and SIGPIPE kills the upstream
  # greps (rc 141), so an early match on a large diff reads as no-match —
  # the F2 trigger would silently miss on exactly the diffs it exists to catch.
  while IFS= read -r bf; do
    # a sourced fragment of a split suite (#13099) is suite text too
    suite_shaped "$bf" || continue
    [[ -f "$SCRATCH/$bf" ]] || continue
    # --text/--no-ext-diff/--no-textconv/--literal-pathspecs and `grep -a`: see
    # pipe_guard_reason (a NUL byte or `-diff` attribute must not blind the read).
    if ! git --literal-pathspecs -C "$REPO_ROOT" diff -U0 --text --no-ext-diff --no-textconv "$BASE" HEAD -- "$bf" > "$PARENT/bdiff.txt"; then
      printf 'kb-diff-error:%s' "$bf"; return 0
    fi
    if ! { { LC_ALL=C grep -a '^+' "$PARENT/bdiff.txt" || [[ $? -eq 1 ]]; } \
      | { LC_ALL=C grep -a -v '^+++' || [[ $? -eq 1 ]]; } > "$PARENT/added-lines.txt"; }; then
      printf 'kb-diff-error:%s' "$bf"; return 0
    fi
    kb_rc=0
    LC_ALL=C grep -aqF 'knowledge-base/' "$PARENT/added-lines.txt" || kb_rc=$?
    case "$kb_rc" in
      0) printf 'kb-reading-suite:%s' "$bf"; return 0 ;;
      1) ;;
      *) printf 'kb-diff-error:%s' "$bf"; return 0 ;;
    esac
  done < "$BRANCH_ALL"
  # (c) a new scripts/*.baseline.txt in the merge delta (either side). A diff
  # failure cannot certify "no new baseline" — fail TOWARD coverage and fire.
  if ! git -C "$REPO_ROOT" diff --no-renames --name-status "$BASE" origin/main \
      -- 'scripts/*.baseline.txt' > "$PARENT/main-baselines.txt"; then
    printf 'baseline-diff-error:main'; return 0
  fi
  if ! git -C "$REPO_ROOT" diff --no-renames --name-status "$BASE" HEAD \
      -- 'scripts/*.baseline.txt' > "$PARENT/branch-baselines.txt"; then
    printf 'baseline-diff-error:branch'; return 0
  fi
  if grep -q '^A' "$PARENT/main-baselines.txt" || grep -q '^A' "$PARENT/branch-baselines.txt"; then
    printf 'new-baseline-in-delta'; return 0
  fi
  return 1
}

# The main comparison's commit (#14462): origin/main resolved ONCE, by its full ref name (a local branch or tag named
# origin/main cannot shadow it), right before the merge; the merge takes this same commit, so the merged tree and the
# comparison see one origin/main even if another session fetches in between. Unresolved (empty), the merge keeps the
# short name, as before, and the comparison is unavailable.
MAIN_SHA="$(git -C "$REPO_ROOT" rev-parse --verify -q 'refs/remotes/origin/main^{commit}' 2>/dev/null)" || MAIN_SHA=""
# __MERGE_BLOCK_BEGIN__
MERGE_STATE="ok"
if (( fetch_rc != 0 )); then
  MERGE_STATE="skipped:fetch-failed"
elif [[ -z "$BASE" ]]; then
  MERGE_STATE="skipped:no-merge-base"
else
  merge_rc=0
  run_bounded "$MEMBER_TIMEOUT" \
    git -C "$SCRATCH" -c user.name=ratchet-lane -c user.email=ratchet-lane@localhost \
      -c commit.gpgsign=false -c core.hooksPath=/dev/null \
      merge --no-edit --quiet "${MAIN_SHA:-origin/main}" || merge_rc=$?
  if (( merge_rc != 0 )); then
    say "merge=conflict"
    verdict_out "MERGE_CONFLICT members=0 red=0 seconds=$(( $(date +%s) - T0 )) hint='merge origin/main into the branch first'"
    exit 2
  fi
fi
# __MERGE_BLOCK_END__
say "merge=$MERGE_STATE base=${BASE:-none}"

# retain_log <name> <log> — non-PASS member logs (plus PASS workflow-consumers
# logs, per #14136 R8) survive the scratch cleanup under the repo's shared
# gitdir so blocked pushes and per-suite timings can be diagnosed post-hoc;
# best-effort (never aborts the lane under set -e, AP-026).
LOG_RETAIN=""
retain_log() {
  if [[ -z "$LOG_RETAIN" ]]; then
    # --path-format=absolute: outside a linked worktree a bare --git-common-dir
    # prints a relative `.git`, which the absolute-path check below refused, so
    # a plain checkout retained nothing (found by arm 27 U1, #13762 retro).
    LOG_RETAIN="$(git -C "$REPO_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/ratchet-lane"
    if [[ -z "$LOG_RETAIN" || "$LOG_RETAIN" == "/ratchet-lane" || "$LOG_RETAIN" != /* ]]; then
      LOG_RETAIN=""; return 0
    fi
    # Guard before mkdir/cp — the operand ratchet reads the chain's end var.
    assert_fixture_dir "$LOG_RETAIN"
  fi
  mkdir -p "$LOG_RETAIN" 2>/dev/null || return 0
  local _dest
  _dest="$LOG_RETAIN/$(date +%Y%m%d-%H%M%S)-$(san "$1").log"
  if cp "$2" "$_dest" 2>/dev/null; then
    say "member=$(san "$1") retained-log=$_dest"
  fi
  return 0
}

# __DISPATCH_BLOCK_BEGIN__
# Members that actually ran: the branch tier dedups only against these, so a
# conditional member that SKIPs does not hide its own suite file from the tier.
declare -A DISPATCHED=()
members_run=0; members_red=0; budget_stop=0
# members_hard_red: RED members plus TIMEOUTs NOT sampled overloaded and not host-slow. members_timeout_over:
# TIMEOUTs sampled at load1 > cores. members_host_slow (#14462): TIMEOUTs at load1 <= cores whose main comparison
# read main=timeout or main=unchecked. UNMEASURED needs red>0 with hard_red==0.
members_hard_red=0; members_timeout_over=0; members_host_slow=0
# tally_member <name> <log> <verdict> <timeout-s> [main-class]: both dispatch loops count a
# member here (retained log on non-PASS and PASS workflow-consumers per R8,
# tail on non-PASS, then the red / hard-red / overloaded-TIMEOUT / host-slow tallies) so
# the two loops cannot drift. Reads TL_OVER. The 5th argument is the branch loop's
# loop-local main comparison class (empty, or absent from the fast/conditional loop);
# it never reads the MB_CLASS global, so no member is classified by another's comparison.
tally_member() {
  local tn="$1" tlog="$2" tv="$3" tto="$4" tmc="${5:-}"
  # R8 (#14136): the workflow-consumers member's log also survives a PASS, so its per-suite `done:` lines (the
  # measured local slowdown its pooled-wall limit is derived from) outlive the scratch cleanup
  [[ "$tv" == PASS && "$tn" == workflow-consumers ]] && retain_log "$tn" "$tlog"
  if [[ "$tv" != "PASS" ]]; then
    retain_log "$tn" "$tlog"
    local pb; pb="$(sed -n 's/^WORKFLOW_CONSUMERS blocked reason=probe-timeout .* bound=\([0-9]*\)s$/\1/p' "$tlog" 2>/dev/null | head -1)"
    if [[ "$tv" == TIMEOUT && -n "$pb" ]]; then printf '    (stopped itself: its enumerate probe hit the %ss bound inside its %ss timeout; its output is not a verdict — log retained)\n' "$pb" "$tto"
    elif [[ "$tv" == TIMEOUT && "$tmc" == timeout ]]; then printf '    (killed at its %ss timeout; main also timed out under it — logs retained)\n' "$tto"
    elif [[ "$tv" == TIMEOUT && "$tmc" == unchecked ]]; then printf '    (killed at its %ss timeout; main comparison not run: budget — log retained)\n' "$tto"
    elif [[ "$tv" == TIMEOUT ]]; then printf '    (killed at its %ss timeout; its output is not a verdict — log retained)\n' "$tto"
    else tail -5 "$tlog" | LC_ALL=C sed 's/[^[:print:]]/?/g; s/^/    /'; fi
  fi
  members_run=$((members_run + 1))
  if [[ "$tv" != "PASS" ]]; then
    members_red=$((members_red + 1))
    if [[ "$tv" == TIMEOUT ]] && (( TL_OVER == 1 )); then members_timeout_over=$((members_timeout_over + 1))
    elif [[ "$tv" == TIMEOUT && ( "$tmc" == timeout || "$tmc" == unchecked ) ]]; then members_host_slow=$((members_host_slow + 1))
    else members_hard_red=$((members_hard_red + 1)); fi
  fi
}
[[ -n "$TO_BIN" ]] || say "bounds=unbounded reason=no-timeout-binary"
for row in ${MEMBERS[@]+"${MEMBERS[@]}"}; do
  IFS='|' read -r name tier argv <<<"$row"
  [[ -z "$name" ]] && continue
  if (( $(date +%s) - T0 >= LANE_BUDGET )); then
    say "budget=exceeded cap=${LANE_BUDGET}s — remaining members not dispatched"
    budget_stop=1
    break
  fi
  timeout_n="$MEMBER_TIMEOUT"; _reason=""
  case "$tier" in
    conditional)
      # conditional_reason runs in a capture subshell — an internal
      # assert_fixture_dir FATAL exits it with rc 2, which must NOT launder
      # into a benign no-trigger skip. Distinguish the codes.
      _crc=0
      _reason="$(conditional_reason "$name")" || _crc=$?
      if kb_trigger_member "$name" && ! declare -F _affected_glob_split >/dev/null; then
        say "kb-trigger=degraded reason=no-glob-classifier"
      fi
      if (( _crc == 2 )); then
        abort - "trigger-guard"
      elif (( _crc != 0 )); then
        # a trigger that skips may name why (kb with no merge base); else no-trigger
        member_line "$name" "$tier" SKIP 0 "reason=${_reason:-no-trigger}"
        continue
      fi
      timeout_n="$COND_TIMEOUT"
      ;;
    fast) ;;
    *) member_line "$name" "$tier" SKIP 0 "reason=unknown-tier"; continue ;;
  esac
  if [[ "$argv" == *__BASE__* && -z "$BASE" ]]; then
    member_line "$name" "$tier" SKIP 0 "reason=no-merge-base"
    continue
  fi
  if [[ "$argv" == *__BRANCH_ALL__* && -z "$BASE" ]]; then
    member_line "$name" "$tier" SKIP 0 "reason=no-merge-base"
    continue
  fi
  argv="${argv//__BASE__/$BASE}"
  # the replacement is QUOTED: bash 5.2+ patsub_replacement reads an unquoted `&` as the matched text, which strips
  # the backslash %q put before a `&` in the path and splits the member's bash -c (SEC-E1)
  _ba_q="$(printf %q "$BRANCH_ALL")"
  argv="${argv//__BRANCH_ALL__/"$_ba_q"}"
  if [[ "$argv" == python3\ * ]] && (( HAVE_PY3 == 0 )); then
    member_line "$name" "$tier" SKIP 0 "reason=no-python3"
    continue
  fi
  DISPATCHED["$name"]=1
  mlog="$PARENT/member-${name}.log"
  assert_fixture_dir "$mlog"
  mrc=0; TL_OVER=0; TL_FIELD=""
  _s="$(date +%s)"
  start_load_sampler "$timeout_n"
  ( cd "$SCRATCH" && run_bounded "$timeout_n" "${LANE_ENV[@]}" bash -c "$argv" ) \
    >"$mlog" 2>&1 || mrc=$?
  stop_load_sampler
  _e="$(date +%s)"
  case "$mrc" in
    0) mv=PASS ;;
    124|137) mv=TIMEOUT ;;
    *) mv=RED ;;
  esac
  _extra="${_reason:+trigger=$_reason}"
  if [[ "$mv" == TIMEOUT ]]; then timeout_load; _extra="${_extra:+$_extra }$TL_FIELD"; fi
  member_line "$name" "$tier" "$mv" "$((_e - _s))" "$_extra"
  tally_member "$name" "$mlog" "$mv" "$timeout_n"
done

# --- Branch-touched suite tier ------------------------------------------------------
# Suite files the branch diff touched run inside the deps-free scratch under an
# env -i allowlist and a disk-backed TMPDIR — the vitest-absent, non-tmpfs CI
# shape (F4/F5). Four gates keep this tier honest (design-pass findings):
#   * dedup — a file already evaluated as a member (one that actually dispatched,
#     not a SKIPped conditional row) does not run twice;
#   * group — only the `scripts` TEST_GROUP is deps-free. Suites registered
#     under bun/webplat/infra would false-RED on missing node_modules (measured:
#     apps/cla-evidence/test/ccla-add.test.sh exits 2 without them),
#     scripts-heavy members would die on their own timeout, and --rows-split
#     scripts batteries (detected via --enumerate-commands scripts carrying
#     <TAB>--rows<TAB> in argv) would run unsplit past MEMBER_TIMEOUT — all
#     three classes are a blocked push for a non-defect, so they SKIP with a
#     reason. Membership comes from the runner's own --enumerate-commands
#     against the MERGED scratch, so a suite's group and --rows split are read
#     where the system's own matcher keeps them — never restated here; an
#     enumerate failure disables skipping entirely (fail toward coverage,
#     receipt noted);
#   * ci-step-only (#14096) — a suite in no group that a pull_request or
#     merge_group workflow executes from a steps: run: value SKIPs, judged only
#     over workflow files written in the YAML subset ci_step_workflow reads (a
#     structure line outside it refuses that file; well-formedness is not
#     checked, so the skip assumes a workflow GitHub accepts): a PR-time workflow
#     check judges it, usually NOT a required one (the `test` context never runs
#     a group-less suite). A failed scan or degraded membership runs it, and
#     run-all.sh's direct children stay exempt while run-all.sh is registered.
#     Accepted gaps (they can still SKIP): job/step `if:`, continue-on-error,
#     working-directory, on.pull_request paths/types/branches filters, and shell
#     control flow inside a run block (set +e, an earlier exit, if/case, a
#     function never called, a group, subshell or loop closed by `|| true`, a
#     pipe or `&`, a left `&&` guard, heredoc bodies, a custom `shell:`), an
#     invalid workflow GitHub rejects (duplicate keys, bad indentation or block
#     headers; it fails visibly on the PR), and the valid-YAML shapes filed in
#     #14112 (a quoted `}` in a flow on:, `true || x | bash <p>`, `cd d && bash
#     <p>`). Rationale: the #14096 plan and its rulings; the gaps are tracked in
#     #14107 and #14112.
#   * cap + per-member bound + the whole-lane budget — the tier's cost stays
#     bounded even on a refactor-sized diff.
declare -A MEMBER_FILES=()
for row in ${MEMBERS[@]+"${MEMBERS[@]}"}; do
  IFS='|' read -r _mname _mtier _margv <<<"$row"
  [[ -n "$_mname" && -n "${DISPATCHED[$_mname]:-}" ]] || continue
  # check10-manifest runs only --manifest-only; editing the full integrity suite
  # must still dispatch it in the branch tier rather than skipping in-member-table.
  [[ "$_mname" == check10-manifest ]] && continue
  for tok in $_margv; do
    case "$tok" in
      */*.test.sh|*/test_*.sh|*/test-*.sh) MEMBER_FILES["$tok"]=1 ;;
    esac
  done
done

# The enumerate probes run in the merged scratch under the same env -i
# allowlist — an ambient TEST_GROUP would override the positional group arg in
# test-all.sh and silently enumerate the wrong group.
declare -A NONSCRIPTS_FILES=() SCRIPTS_FILES=() ROWS_SPLIT_FILES=()
# SUITE_LABEL[<suite path>] = the run_suite label of the first SUITE_COMMAND record naming it: the key
# scripts/suite-durations.tsv uses for most suites (branch_bound's second lookup key).
declare -A SUITE_LABEL=()
MEMBERSHIP_OK=1
RUNALL_REGISTERED=0
if [[ -f "$SCRATCH/scripts/test-all.sh" ]]; then
  # `scripts` builds the runnable-lib set (SUITE_GLOBS registers real suites
  # under lib/ dirs — is_suite_file's */lib/* rejection cannot tell them from
  # sourced helpers) plus ROWS_SPLIT_FILES for --rows-split batteries; the
  # deps/heavy groups build the skip set. SOLEUR_TEST_FORCE_ALL=1 is scoped
  # solely to this probe so --pr-gated registrations emit SUITE_COMMAND.
  for _grp in scripts bun webplat infra scripts-heavy; do
    _enum=""
    if ! _enum="$(cd "$SCRATCH" && run_bounded 90 \
        "${LANE_ENV[@]}" SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands "$_grp" 2>/dev/null)"; then
      MEMBERSHIP_OK=0
      break
    fi
    while IFS= read -r _eline; do
      # Exact SUITE_COMMAND<TAB> records only — SUITE_COMMAND_DECLINED rows
      # carry a free-text rerun string, not a suite path.
      [[ "$_eline" == "SUITE_COMMAND"$'\t'* ]] || continue
      _erest="${_eline#SUITE_COMMAND$'\t'}"
      [[ "$_erest" == *$'\t'* ]] || continue
      _elabel="${_erest%%$'\t'*}"
      _eargv="${_erest#*$'\t'}"
      _is_rows_split=0
      if [[ "$_grp" == "scripts" ]]; then
        [[ $'\t'"$_eargv" == *$'\t--rows\t'* ]] && _is_rows_split=1
      fi
      IFS=$'\t' read -r -a _etoks <<< "$_eargv"
      for tok in "${_etoks[@]}"; do
        case "$tok" in
          .github/scripts/test/run-all.sh) RUNALL_REGISTERED=1 ;;
          */*.test.sh|*/test_*.sh|*/test-*.sh)
            [[ -n "${SUITE_LABEL[$tok]+x}" ]] || SUITE_LABEL["$tok"]="$_elabel"
            case "$_grp" in
              scripts)
                if (( _is_rows_split == 1 )); then
                  ROWS_SPLIT_FILES["$tok"]=1
                else
                  SCRIPTS_FILES["$tok"]=1
                fi
                ;;
              *) NONSCRIPTS_FILES["$tok"]=1 ;;
            esac
            ;;
        esac
      done
    done <<< "$_enum"
  done
else
  MEMBERSHIP_OK=0
fi
[[ "$MEMBERSHIP_OK" == 1 ]] || say "membership-probe=degraded reason=enumerate-failed skips=disabled"

# ci_step_workflow <repo-path> — rc 0 prints the first merged-tree workflow whose
# top-level `on:` names pull_request or merge_group (push runs only after merge),
# that is written entirely in the YAML subset the scan reads (plain keys, `- `
# items, values closed on their line, block scalars; a quoted key, an anchor,
# alias or tag, an open quote or flow, a plain value holding ": ", a tab indent or
# a more-indented continuation of a scalar refuses the file; duplicate keys and
# indentation are not checked), and whose job steps:
# item has a run: value executing <repo-path> in command position (after the value
# start, &&, ; or a single |, then `[exec ][sudo ]bash|sh ` or a leading `./`)
# followed only by plain arguments (no pipe, &, ;, redirect). A run value holding
# a quote, backslash or backtick is refused (in a run: | block, the whole block),
# and a block line after one ending in && or | is not a command start;
# rc 1 none (incl. no workflows); rc 2 the scan failed (a non-regular or
# unreadable *.yml, or an awk that exits >= 2 on error).
ci_step_workflow() {
  local _wfs=() _w _ng=0 _rc=0 _hit=""
  shopt -q nullglob && _ng=1
  shopt -s nullglob
  _wfs=("$SCRATCH"/.github/workflows/*.yml)
  (( _ng == 1 )) || shopt -u nullglob
  (( ${#_wfs[@]} > 0 )) || return 1
  for _w in "${_wfs[@]}"; do
    [[ -f "$_w" && -r "$_w" ]] || return 2
  done
  _hit="$(P="$1" LC_ALL=C awk '
    function istrig(w) { return w == "pull_request" || w == "merge_group" }
    function toplevel(s,   o) {
      sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); o = substr(s, 1, 1)
      if ((o == "{" && substr(s, length(s)) == "}") || (o == "[" && substr(s, length(s)) == "]")) {
        s = substr(s, 2, length(s) - 2)
        while (gsub(/\{[^{}]*\}|\[[^][]*\]/, " ", s)) ;
      }
      return s
    }
    function hasword(s,   n, a, i) {
      n = split(toplevel(s), a, /[^A-Za-z0-9_]+/)
      for (i = 1; i <= n; i++) if (istrig(a[i])) return 1
      return 0
    }
    function anchor(r) { return (r ~ /^[ \t]*$/ || r ~ /(&&|;|[^|&]\|)[ \t]*$/) }
    function execpos(b,   ds) {
      ds = 0
      if (length(b) >= 2 && substr(b, length(b) - 1) == "./") { b = substr(b, 1, length(b) - 2); ds = 1 }
      if (match(b, /(exec[ \t]+)?(sudo[ \t]+)?(bash|sh)[ \t]+$/)) return anchor(substr(b, 1, RSTART - 1))
      return ds && anchor(b)
    }
    # The text after the path must be plain arguments: a pipe, list operator,
    # redirect, background & or separator can hide a red exit (`2>&1 || true`,
    # `| tee`, `|| echo`), so such a hit runs the suite instead.
    function cleantail(t) { return t !~ /[|&;<>]/ }
    # The YAML value of one structure line: e empty, b literal block, f folded
    # block, s a scalar closed on this line, x anything outside the subset the
    # scan reads (an open quote or flow, an anchor, alias or tag, a
    # nested sequence, a plain scalar holding ": ").
    function vtype(v,   c, i, n, d, ch, t) {
      sub(/^[ \t]+/, "", v)
      if (v == "" || v ~ /^#/) return "e"
      if (v ~ /^[|][-+0-9]*[ \t]*(#.*)?$/) return "b"
      if (v ~ /^>[-+0-9]*[ \t]*(#.*)?$/) return "f"
      c = substr(v, 1, 1); n = length(v)
      if (c == dq) {
        for (i = 2; i <= n; i++) {
          ch = substr(v, i, 1)
          if (ch == "\\") { i++; continue }
          if (ch == dq) return (substr(v, i + 1) ~ /^[ \t]*(#.*)?$/) ? "s" : "x"
        }
        return "x"
      }
      if (c == sq) {
        for (i = 2; i <= n; i++) if (substr(v, i, 1) == sq) {
          if (substr(v, i + 1, 1) == sq) { i++; continue }
          return (substr(v, i + 1) ~ /^[ \t]*(#.*)?$/) ? "s" : "x"
        }
        return "x"
      }
      sub(/[ \t]+#.*$/, "", v); sub(/[ \t]+$/, "", v)
      if (c == "[" || c == "{") {
        t = v; gsub(qre, "Q", t)
        if (index(t, dq) || index(t, sq)) return "x"
        n = length(t); d = 0
        for (i = 1; i <= n; i++) {
          ch = substr(t, i, 1)
          if (ch == "[" || ch == "{") d++
          else if (ch == "]" || ch == "}") { if (--d < 0) return "x" }
        }
        ch = substr(t, n, 1)
        return (d == 0 && ((c == "[" && ch == "]") || (c == "{" && ch == "}"))) ? "s" : "x"
      }
      if (index("&*!%@`?,]}", c) || v ~ /^-([ \t]|$)/ || v ~ /:([ \t]|$)/) return "x"
      return "s"
    }
    # A command line of a steps: run: value. Any quote, backslash or backtick
    # refuses it (inside a run: | block, the whole block); a line after one ending
    # in &&, || or | continues that command and is never a command start.
    function scan(v, inblk,   c0, off, s, i, pos, post) {
      sub(/(^|[ \t])#.*$/, "", v)
      if (v ~ /^[ \t]*$/) return
      if (v ~ /["`\\]/ || index(v, sq)) { if (inblk) bpoison = 1; return }
      c0 = cont; cont = (v ~ /(&&|\|)[ \t]*$/)
      if (c0) return
      off = 0; s = v
      while ((i = index(s, p)) > 0) {
        pos = off + i; post = substr(v, pos + length(p), 1)
        if (post !~ /[A-Za-z0-9_.\/-]/ && execpos(substr(v, 1, pos - 1)) \
            && cleantail(substr(v, pos + length(p)))) { if (inblk) bhit = 1; else hit = 1; return }
        s = substr(s, i + 1); off = pos
      }
    }
    function endblk() { if (isrun && bhit && !bpoison) hit = 1; blk = 0; isrun = 0; bhit = 0; bpoison = 0; cont = 0 }
    function decide() {
      endblk()
      if (cur != "" && hit && trig && !fpoison) { print cur; found = 1; return 1 }
      return 0
    }
    BEGIN { p = ENVIRON["P"]; sq = sprintf("%c", 39); dq = "\""; qre = dq "[^" dq "]*" dq "|" sq "[^" sq "]*" sq }
    FNR == 1 {
      if (decide()) exit
      cur = FILENAME; hit = 0; trig = 0; fpoison = 0; inon = 0; cind = -1; injobs = 0
      jid = -1; jk = -1; insteps = 0; sdash = -1; stepcol = -1; lastv = -1
    }
    # Every non-blank line outside a block scalar must be a structure line of the
    # subset (a plain key or a `- ` item, with a value vtype accepts, never a
    # more-indented continuation of a scalar): any other line refuses the file.
    # A run: key counts only on an item of the steps: list of a job, at its key column.
    {
      l = $0
      if (l ~ /^[ \t]*$/) next
      match(l, /^ */); ind0 = RLENGTH
      if (blk) {
        if (ind0 > bind) { if (isrun) scan(substr(l, ind0 + 1), 1); next }
        endblk()
      }
      c = substr(l, ind0 + 1, 1)
      if (c == "#") next
      if (c == "\t" || (lastv >= 0 && ind0 > lastv)) { fpoison = 1; next }
      lastv = -1
      match(l, /^ *(- +)?/); kc = RLENGTH; isdash = (kc > ind0); body = substr(l, kc + 1); key = ""; val = body
      if (match(body, /^[A-Za-z_][A-Za-z0-9_.-]*:([ \t]|$)/)) {
        key = substr(body, 1, index(body, ":") - 1); val = substr(body, index(body, ":") + 1)
      } else if (ind0 == 0 && (body ~ /^"on":([ \t]|$)/ || body ~ ("^" sq "on" sq ":([ \\t]|$)"))) {
        key = "on"; val = substr(body, 6)
      } else if (!isdash) { fpoison = 1; next }
      t = vtype(val)
      if (t == "x" || (isdash && key == "" && t == "e")) { fpoison = 1; next }
      if (t == "s") lastv = (key != "" ? kc : ind0)
      if (ind0 == 0 && !isdash) {
        inon = 0; injobs = 0; insteps = 0
        if (key == "on") {
          if (t == "s") { v = val; sub(/[ \t]+#.*$/, "", v); if (hasword(v)) trig = 1 }
          else if (t == "e") { inon = 1; cind = -1 }
        } else if (key == "jobs" && t == "e") { injobs = 1; jid = -1 }
      } else if (inon) {
        if (cind < 0) cind = ind0
        if (ind0 == cind) {
          w = key
          if (w == "" && t == "s") { w = val; sub(/[ \t]+#.*$/, "", w); gsub(/^[ \t]+|[ \t]+$/, "", w) }
          if (istrig(w)) trig = 1
        }
      } else if (injobs) {
        if (jid < 0) jid = ind0
        if (ind0 < jid || (ind0 == jid && isdash)) { fpoison = 1; next }
        if (ind0 == jid) { jk = -1; insteps = 0 }
        else {
          if (jk < 0) jk = ind0
          if (ind0 == jk && !isdash) { insteps = (key == "steps" && t == "e"); sdash = -1; stepcol = -1 }
          else if (insteps) {
            if (sdash < 0 && isdash && ind0 >= jk) sdash = ind0
            if (isdash && ind0 == sdash) stepcol = kc
            else if (ind0 <= sdash) insteps = 0
          }
        }
      }
      if (key == "run" && insteps && stepcol >= 0 && kc == stepcol \
          && ((isdash && ind0 == sdash) || (!isdash && ind0 == stepcol))) {
        if (t == "s") scan(val, 0)
        else if (t == "b") { blk = 1; bind = kc; isrun = 1; bhit = 0; bpoison = 0; cont = 0 }
        else if (t == "f") { blk = 1; bind = kc; isrun = 0 }
        next
      }
      if (t == "b" || t == "f") { blk = 1; bind = (key != "" ? kc : ind0); isrun = 0 }
    }
    END { if (!found) decide(); exit found ? 0 : 1 }
  ' "${_wfs[@]}" 2>/dev/null)" || _rc=$?
  case "$_rc" in
    0) printf '%s\n' "$_hit" ;;
    1) return 1 ;;
    *) return 2 ;;
  esac
}

# branch_bound <repo-path> — sets BB_BOUND (the member's timeout) and BB_MEASURED (its measured seconds, empty when
# no row was used). Not a capture subshell: the caller reads both globals. A branch member with a `measured` row in
# any readable table of SUITE_DURATION_TABLES in the MERGED tree ($SCRATCH, never the operator's tree) runs under
# min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s))) when BOUNDS_DEFAULT is 1, and under
# min(COND_TIMEOUT, max(B, 3 x measured_s)) when any bound is non-default (#14462: the ready path's retry and load-gated
# run give a host slower than CI 3x its CI time); measured_s = the row's ms / 1000, truncated. B is MEMBER_TIMEOUT
# (the default, or an explicit PREPUSH_LANE_MEMBER_TIMEOUT at or above it, which is then a floor). An explicit value
# below the default runs verbatim (the suite's seams). The readable tables are passed to ONE awk in declared order:
# it exits on the first exact repo-path row in any of them and otherwise uses the first row keyed by the member's
# run_suite label (SUITE_LABEL, only while the membership probe is whole), so a path row wins across tables and a
# duplicate key resolves in declared order. Only readable tables are passed (awk aborts on a missing operand, which
# would hide its siblings). No readable table, no matching row, or a non-numeric bound gives the flat MEMBER_TIMEOUT.
branch_bound() {
  local _bf="$1" _t _lbl="" _ms="" _b
  local -a _tbls=()
  BB_BOUND="$MEMBER_TIMEOUT"; BB_MEASURED=""
  [[ "$MEMBER_TIMEOUT" =~ ^[0-9]{1,9}$ && "$COND_TIMEOUT" =~ ^[0-9]{1,9}$ ]] || return 0
  if [[ "$MEMBER_TIMEOUT_EXPLICIT" == 1 ]] && (( 10#$MEMBER_TIMEOUT < MEMBER_TIMEOUT_DEFAULT )); then return 0; fi
  for _t in "${SUITE_DURATION_TABLES[@]}"; do
    if [[ -f "$SCRATCH/$_t" && -r "$SCRATCH/$_t" ]]; then _tbls+=("$SCRATCH/$_t"); fi
  done
  (( ${#_tbls[@]} > 0 )) || return 0  # awk with no operand would read stdin: the member list
  [[ "$MEMBERSHIP_OK" == 1 ]] && _lbl="${SUITE_LABEL[$_bf]:-}"
  _ms="$(LC_ALL=C awk -F'\t' -v p="$_bf" -v l="$_lbl" '
    $3 != "measured" || $2 !~ /^[0-9]+$/ { next }
    $1 == p { print $2; hit = 1; exit }
    l != "" && $1 == l && lv == "" { lv = $2 }
    END { if (!hit && lv != "") print lv }' "${_tbls[@]}" 2>/dev/null)" || _ms=""
  [[ "$_ms" =~ ^[0-9]{1,12}$ ]] || return 0
  BB_MEASURED=$(( 10#$_ms / 1000 ))
  if (( BOUNDS_DEFAULT == 1 )); then _b=$(( (BB_MEASURED * 3 + 1) / 2 )); else _b=$(( BB_MEASURED * 3 )); fi
  (( _b > 10#$MEMBER_TIMEOUT )) || _b=$(( 10#$MEMBER_TIMEOUT ))
  (( _b < 10#$COND_TIMEOUT )) || _b=$(( 10#$COND_TIMEOUT ))
  BB_BOUND="$_b"
}

# main_baseline <repo-path> <bound> <member-name> — the main comparison (#14462) for a measured branch-tier member
# killed at overloaded=no. Sets MB_CLASS to timeout|pass|red|absent|unchecked|unavailable; not a capture subshell, the
# caller reads the global (and copies it into its loop-local _mc at once). Checks run cheapest and non-soft first, so
# an impossible comparison is never laundered into the soft `unchecked`: a worktree add that already failed this run
# (unavailable, never retried), origin/main unresolved (unavailable; MAIN_WT_STATE=unresolved, so the degraded line
# prints once per run and cleanup, with no add to undo, removes and prunes nothing), no such blob on origin/main
# (absent: a missing path or a directory), then the budget
# (ruling T3: unchecked when the remaining LANE_BUDGET is below the bound; the caller stops dispatch). Then a lazy,
# hooks-off detached add of MAIN_SHA at $MAIN_WT (once per run; MAIN_WT_STATE is `attempted` before it, so cleanup
# removes even a killed add), bounded by min(MEMBER_TIMEOUT, remaining - bound), so it starts no work the remaining
# budget cannot hold (a bounded call may still end up to run_bounded's 10 s kill grace past it): an allowance below
# 1 s (`timeout 0` would mean no limit), or an add killed at an allowance below MEMBER_TIMEOUT (the budget ran out), is
# unchecked; any other add failure is unavailable. After the add the budget is checked again. Then the same suite path
# under the same bound and LANE_ENV: rc 0 pass, 124/137 timeout, anything else red. A non-pass comparison log is
# retained under `<member>.main-baseline` (its own name: retain_log's per-second file name would let the branch log
# overwrite it); it is never tailed. It is not a member: no member_line, no members_run, no DISPATCHED entry.
MB_CLASS=""
main_baseline() {
  local _bf="$1" _bound="$2" _bn="$3" _why="" _rc=0 _rem _allow _slug _mlog
  MB_CLASS=unavailable
  if [[ "$MAIN_WT_STATE" == failed || "$MAIN_WT_STATE" == unresolved ]]; then return 0; fi
  if [[ -z "$MAIN_SHA" ]]; then
    _why=no-origin-main; MAIN_WT_STATE=unresolved
  elif [[ "$(git -C "$REPO_ROOT" cat-file -t "$MAIN_SHA:$_bf" 2>/dev/null)" != blob ]]; then
    MB_CLASS=absent; return 0
  else
    _rem=$(( LANE_BUDGET - ($(date +%s) - T0) ))
    if (( _rem < 10#$_bound )); then MB_CLASS=unchecked; return 0; fi
    if [[ "$MAIN_WT_STATE" != ok ]]; then
      _allow=$(( _rem - 10#$_bound ))
      (( _allow < 10#$MEMBER_TIMEOUT )) || _allow=$(( 10#$MEMBER_TIMEOUT ))
      if (( _allow < 1 )); then MB_CLASS=unchecked; return 0; fi
      assert_fixture_dir "$MAIN_WT"
      MAIN_WT_STATE=attempted
      run_bounded "$_allow" \
        git -C "$REPO_ROOT" -c core.hooksPath=/dev/null worktree add --detach "$MAIN_WT" "$MAIN_SHA" \
        >/dev/null 2>&1 || _rc=$?
      if (( _rc == 0 )); then MAIN_WT_STATE=ok
      else
        MAIN_WT_STATE=failed
        if (( (_rc == 124 || _rc == 137) && _allow < 10#$MEMBER_TIMEOUT )); then MB_CLASS=unchecked; return 0; fi
        _why=worktree-add
      fi
      # The re-check: with a `timeout` binary a successful add took under the allowance, so it fires only on a host
      # without one (run_bounded then runs the add unbounded) or at the 1 s rounding of `date +%s`.
      if [[ -z "$_why" ]] && (( LANE_BUDGET - ($(date +%s) - T0) < 10#$_bound )); then MB_CLASS=unchecked; return 0; fi
    fi
  fi
  if [[ -n "$_why" ]]; then
    say "main-baseline=degraded reason=$_why"
    return 0
  fi
  _slug="${_bf//\//_}"; _slug="${_slug//./_}"
  _mlog="$PARENT/member-main-${_slug}.log"
  assert_fixture_dir "$_mlog"
  ( cd "$MAIN_WT" && run_bounded "$_bound" "${LANE_ENV[@]}" bash -- "$_bf" ) >"$_mlog" 2>&1 || _rc=$?
  case "$_rc" in
    0) MB_CLASS="pass" ;;
    124|137) MB_CLASS="timeout" ;;
    *) MB_CLASS="red" ;;
  esac
  [[ "$MB_CLASS" == pass ]] || retain_log "${_bn}.main-baseline" "$_mlog"
  return 0
}

_br_count=0
# A sourced fragment of a split suite (#13099) is an edit of its driver: the loop reads the driver, once.
while IFS= read -r bf; do
  # Loop-local main comparison class, reset on EVERY iteration so a member can never inherit another's (#14462).
  _mc=""
  if ! is_suite_file "$bf"; then
    # Suite-shaped but rejected by is_suite_file. The runner (scripts/
    # test-all.sh) is never a suite. A lib/ file is only dispatchable when the
    # runner itself enumerates it under the deps-free `scripts` group —
    # unenumerated lib paths are likely sourced helpers, not suites; either
    # way the exclusion gets a receipt rather than a silent drop.
    case "${bf##*/}" in
      *.test.sh|test_*.sh|test-*.sh)
        _bname0="${bf##*/}"; _bname0="${_bname0%.sh}"
        if [[ "$MEMBERSHIP_OK" == 1 && "$bf" == */lib/* ]]; then
          if [[ -n "${SCRIPTS_FILES[$bf]:-}" || -n "${ROWS_SPLIT_FILES[$bf]:-}" ]]; then
            : # registered lib suite — apply unified existence/member/rows-split ladder below
          elif [[ -n "${NONSCRIPTS_FILES[$bf]:-}" ]]; then
            member_line "$_bname0" "branch" SKIP 0 "reason=needs-deps"; continue
          else
            member_line "$_bname0" "branch" SKIP 0 "reason=lib-not-registered"; continue
          fi
        else
          member_line "$_bname0" "branch" SKIP 0 "reason=not-a-suite"; continue
        fi
        ;;
      *) continue ;;
    esac
  fi
  [[ -f "$SCRATCH/$bf" ]] || continue
  bname="${bf##*/}"; bname="${bname%.sh}"
  bslug="${bf//\//_}"; bslug="${bslug//./_}"
  if [[ -n "${MEMBER_FILES[$bf]:-}" ]]; then
    member_line "$bname" "branch" SKIP 0 "reason=in-member-table"
    continue
  fi
  if [[ "$MEMBERSHIP_OK" == 1 && -n "${NONSCRIPTS_FILES[$bf]:-}" ]]; then
    member_line "$bname" "branch" SKIP 0 "reason=needs-deps"
    continue
  fi
  if [[ "$MEMBERSHIP_OK" == 1 && -n "${ROWS_SPLIT_FILES[$bf]:-}" ]]; then
    member_line "$bname" "branch" SKIP 0 "reason=rows-split"
    continue
  fi
  # NONSCRIPTS_FILES / ROWS_SPLIT_FILES members already `continue`d above.
  if [[ "$MEMBERSHIP_OK" == 1 && -z "${SCRIPTS_FILES[$bf]:-}" ]] \
     && ! [[ "$RUNALL_REGISTERED" == 1 && "$bf" == .github/scripts/test/test-*.sh \
             && "${bf#.github/scripts/test/}" != */* ]]; then
    _wrc=0; _wfhit="$(ci_step_workflow "$bf")" || _wrc=$?
    case "$_wrc" in
      0) member_line "$bname" "branch" SKIP 0 "reason=ci-step-only workflow=${_wfhit##*/}"; continue ;;
      1) : ;;   # no workflow runs it — dispatch bare
      *) say "ci-step-scan=degraded member=$(san "$bname") reason=scan-failed skip=disabled" ;;
    esac
  fi
  if (( _br_count >= BRANCH_TIER_CAP )); then
    say "branch-tier truncated at cap=$BRANCH_TIER_CAP"
    break
  fi
  if (( $(date +%s) - T0 >= LANE_BUDGET )); then
    say "budget=exceeded cap=${LANE_BUDGET}s — remaining branch members not dispatched"
    budget_stop=1
    break
  fi
  _br_count=$((_br_count + 1))
  mlog="$PARENT/member-branch-${bslug}.log"
  assert_fixture_dir "$mlog"
  # The bound is its own line, never a member_line field: the ready verdict block's awk reads member_line's $2, $4,
  # $NF and any `load=` field, and the only trailing field a branch TIMEOUT line may gain is `main=<class>` (below).
  branch_bound "$bf"
  [[ "$BB_BOUND" == "$MEMBER_TIMEOUT" ]] || say "bound member=$(san "$bname") measured_s=$BB_MEASURED bound_s=$BB_BOUND"
  mrc=0; TL_OVER=0; TL_FIELD=""
  _s="$(date +%s)"
  start_load_sampler "$BB_BOUND"
  ( cd "$SCRATCH" && run_bounded "$BB_BOUND" "${LANE_ENV[@]}" bash -- "$bf" ) \
    >"$mlog" 2>&1 || mrc=$?
  stop_load_sampler
  _e="$(date +%s)"
  case "$mrc" in
    0) mv=PASS ;;
    124|137) mv=TIMEOUT ;;
    *) mv=RED ;;
  esac
  _extra=""
  if [[ "$mv" == TIMEOUT ]]; then
    timeout_load; _extra="$TL_FIELD"
    # A measured member killed at load1 <= cores: does main also time out here under the same bound? `main=` goes
    # after `overloaded=no` as the line's LAST field ($NF, read by the ready verdict block); never on overloaded=yes.
    if (( TL_OVER == 0 )) && [[ -n "$BB_MEASURED" ]]; then
      main_baseline "$bf" "$BB_BOUND" "$bname"
      _mc="$MB_CLASS"
      _extra="$_extra main=$_mc"
    fi
  fi
  member_line "$bname" "branch" "$mv" "$((_e - _s))" "$_extra"
  tally_member "$bname" "$mlog" "$mv" "$BB_BOUND" "$_mc"
  if [[ "$_mc" == unchecked ]]; then
    # The budget could not hold the comparison: stop here. The top-of-loop budget line never prints after this break.
    say "budget=exceeded cap=${LANE_BUDGET}s — main comparison not run; remaining branch members not dispatched"
    budget_stop=1
    break
  fi
done < <(sed 's#^tests/scripts/argv-bearer-sweep/.*\.sh$#tests/scripts/test-argv-bearer-sweep.sh#' "$BRANCH_ALL" | awk '!seen[$0]++')
# __DISPATCH_BLOCK_END__

# Dispatch vacuity: a lane that measured nothing cannot pass — an empty table
# and an all-SKIP table are the same non-coverage shape. A budget-stopped lane
# likewise evaluated only a prefix — ABORT, not PASS on what ran.
if (( budget_stop == 1 )); then
  # retry=load: a member killed on an overloaded host, or a host-slow member (main=timeout, or main=unchecked when the
  # budget could not hold the comparison), spent the budget, and no member is hard-RED (a hard-RED member is a branch
  # defect: fix it, no retry); the field sits ahead of any hint= (the ready block strips from ` hint=` on).
  verdict_out "ABORT members=$members_run red=$members_red seconds=$(( $(date +%s) - T0 )) reason=budget-exceeded$( (( (members_timeout_over + members_host_slow) > 0 && members_hard_red == 0 )) && echo ' retry=load')"
  exit 2
fi
if (( members_run == 0 )); then
  verdict_out "RED members=0 red=0 seconds=$(( $(date +%s) - T0 )) dispatch=nothing-ran merge=$MERGE_STATE"
  exit 1
fi
if (( members_red > 0 && members_hard_red == 0 )); then
  # The relaunch hint is for a default-bounds run only (its text is byte-pinned by the ready fence's R35). With any
  # bound raised, the one retry is already spent or owned by the ready path: name no PREPUSH_LANE_ assignment.
  # host_slow=<n> (#14462, only when n > 0) counts members whose suite also timed out on origin/main; the hint text
  # is the same either way (the ready block strips hint= and reads host_slow=).
  if (( BOUNDS_DEFAULT == 1 )); then
    verdict_out "UNMEASURED members=$members_run timeout=$members_timeout_over$( (( members_host_slow > 0 )) && echo " host_slow=$members_host_slow") seconds=$(( $(date +%s) - T0 )) merge=$MERGE_STATE hint='host overloaded at the timeout: re-launch once with PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600'"
  else
    verdict_out "UNMEASURED members=$members_run timeout=$members_timeout_over$( (( members_host_slow > 0 )) && echo " host_slow=$members_host_slow") seconds=$(( $(date +%s) - T0 )) merge=$MERGE_STATE hint='bounds already non-default: no lane-side retry; the READY_LANE verdict block decides'"
  fi
  exit 3
fi
if (( members_red > 0 )); then
  verdict_out "RED members=$members_run red=$members_red seconds=$(( $(date +%s) - T0 )) merge=$MERGE_STATE hint='logs: retained under .git/ratchet-lane/ · members: bash scripts/pre-push-ratchet-lane.sh --print-members · bypass: git push --no-verify'"
  exit 1
fi
verdict_out "PASS members=$members_run red=0 seconds=$(( $(date +%s) - T0 )) merge=$MERGE_STATE"
exit 0
