#!/usr/bin/env bash
# Guard 1's mutation battery for scripts/lint-orphan-test-suites.sh (#7402).
#
# WHY THIS FILE EXISTS. That linter's failure mode is SILENT: if its walk narrows, a surface
# stops matching, or its glob list desynchronises from the runner's, it keeps printing
# `orphan test suites: none` and exits 0 — byte-identical to a healthy repo. Reading it cannot
# distinguish those states. So every row below breaks the linter in one specific way and
# asserts it goes RED, naming the specific suite that stopped being covered.
#
# THE SANDBOX IS SYNTHETIC, AND IT IS A REAL GIT REPO. Both halves are load-bearing.
#
#   Real git repo: the linter's producer is `git ls-files`, which returns NOTHING outside a
#   repository. A plain `cp -r` sandbox would make every row pass against an empty walk —
#   reproducing, inside this harness, the exact vacuity row M6 exists to catch. The
#   enumeration is asserted non-empty before any row runs.
#
#   Synthetic: measured, this worktree is 13,630 tracked files / 258 MB, so seventeen tree
#   copies would be ~4.4 GB of I/O plus seventeen `git add` of 13.6k files. The sandbox instead
#   holds path-shaped EMPTY files at every tracked `*.test.sh` path (they are never executed —
#   the linter only ever asks whether something is registered) plus the four real inputs the
#   linter reads: scripts/test-all.sh, .github/workflows/, apps/web-platform/infra/run-registered-suites.sh
#   and scripts/lib/test-relevance-paths.sh. That is also what cq-test-fixtures-synthesized-only
#   asks for, and it makes M2's "two files under directories no glob covers" and M8's
#   producer-narrowing directly controllable rather than incidental.
#
# THE SINGLE-SURFACE PRECONDITION. The covered set is a UNION of six surfaces, so
# de-registering a suite on one surface is a NO-OP if another surface also matches it — the
# row would pass green while proving nothing. Every row that de-registers (M1, M3, M5, M9,
# M10, and the surface-6 removal) first asserts its target is covered by EXACTLY ONE surface,
# via the linter's SOLEUR_LINT_ORPHAN_DUMP_SURFACES seam, and aborts loudly if not. This is the
# semantic analogue of the syntactic DID-NOT-LAND check in `mutate` below.
#
# MUTATORS FAIL CLOSED. `mutate` requires its literal to occur EXACTLY ONCE and exits 3
# otherwise, so a mutator whose anchor drifted aborts the harness instead of scoring a phantom
# kill against an unmutated file. That failure — a battery that stops mutating and keeps
# reporting kills — is the same class as the one the battery guards.
#
# ROWS-SPLIT. This battery was the worst leg of the test-scripts shard as one ~10-minute
# indivisible suite (#8864), and no matrix leg count can subdivide an atomic registration.
# scripts/test-all.sh therefore registers it TWICE — the `-a`/`-b` halves of
# scripts/lint-orphan-test-suites-mutations — each carrying a `--rows A-B` range over the
# DECLARED_TOTAL mutation rows below. C0, R1 and R1b are unconditional: every leg needs its
# own control, and the R-rows are cheap greps. The same-commit rule: a DECLARED_TOTAL bump
# and the registered-range re-split land together, because the B > DECLARED_TOTAL bound
# refuses a range this file cannot execute; the union of registered ranges tiling
# 1..DECLARED_TOTAL is asserted by the tiling block in
# plugins/soleur/test/scripts-shard-totality.test.sh. No flag runs every row — and
# `--rows N-N` is the cheap way to iterate on a single row locally.
#
# KNOWN SURVIVOR (parity with the precedent): an edit that accepts --rows but drops the value
# (ROWS_HI left 0) runs all rows on both registrations — coverage stays total and every floor
# stays green; the shape reddens only as wasted leg time, not as a gap.
set -uo pipefail
# repo-write-boundary-sandbox: not-needed this sandbox only ever drives `--print-suite-globs`, which exits above the lib source (#7652)

# git exports these when this runs as a lefthook hook, and they would repoint every sandbox
# `git` call at the parent repo — the sandbox would then enumerate 13,630 files and every row
# would measure the wrong tree.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The shared glob: shape classifier — materialise() classifies declared glob:
# members through it (the same function the SUT's census arm calls).
# shellcheck source=scripts/lib/affected-glob.sh
source "$REPO_ROOT/scripts/lib/affected-glob.sh"
# Overridable so this battery can be pointed at an older or already-broken copy and PROVED to
# red against it. A guard that has never been shown to fail is not evidence.
SUT="${LINT_ORPHAN_TARGET_OVERRIDE:-$REPO_ROOT/scripts/lint-orphan-test-suites.sh}"

# /tmp on this machine class is a shared ~4 GiB tmpfs and this file builds one sandbox per row.
# `mktemp -d` respects TMPDIR, so defaulting it here keeps the verdicts independent of another
# worktree's disk usage.
export TMPDIR="${TMPDIR:-/var/tmp}"
# Same reason the SUT pins it: `comm` and `sort` must agree on collation, and the harness sorts
# too.
export LC_ALL=C

# --- Row-range selection (--rows A-B) --------------------------------------------------------
# Ported from plugins/soleur/test/scripts-shard-totality-mutations.sh's DECLARED_TOTAL
# contract, with the split site adapted: that battery is split by a ci.yml matrix, this one by
# the two `run_suite … --rows A-B` registrations in scripts/test-all.sh (see ROWS-SPLIT above).
# The shared preamble/gate now lives in scripts/lib/rows-range.sh, which keeps this battery's
# two deliberate hardenings: a REPEATED --rows exits 2 rather than letting the last flag win —
# the tiling extractor would then assert a coverage the battery ignores — and in_range takes an
# optional ordinal argument that FATALs when it drifts from _site_seq.
DECLARED_TOTAL=40   # the gated mutation rows M1..M40; C0/R1/R1b are unconditional
ROWS_UNIT=rows
# shellcheck source=scripts/lib/rows-range.sh
source "$REPO_ROOT/scripts/lib/rows-range.sh"
rows_parse_args "$@"

PASS=0; FAIL=0; ROWS=0
TMP="$(mktemp -d)" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }
harness_die() {
  echo "FATAL(harness): $1" >&2
  echo "The battery could not set up or could not land a mutation. That is NOT a verdict about" >&2
  echo "the linter — treat it as a broken harness and fix it before reading any row above." >&2
  exit 2
}

# --- Sandbox construction -------------------------------------------------------------------
PRISTINE="$TMP/pristine"

materialise() {
  # Path-shaped empty file, parents included. `git ls-files` is index-bound, so these only have
  # to exist and be added — never to be runnable.
  #
  # DIRECTORY-SHAPED declarations get a tracked `.keep` instead. The relevance-predicate arrays
  # legitimately declare directories (`.claude/hooks`), and the SUT checks them with
  # `git ls-files --error-unmatch`, which is satisfied by any tracked file BENEATH the path.
  # Writing a file AT that path instead fails with "Is a directory" the moment a sibling entry
  # has already created it — order-dependently, which is the worst way for a fixture to break.
  local p _mp
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    case "$p" in
      glob:*)
        # Third declared kind (#9813): materialise the head dir only — the census
        # arm probes [[ -d ]] on it; the pattern tail is not a path. Classified
        # through the shared helper: a /-terminated head (dir or literal) gets a
        # dir; every other class materialises nothing.
        _mp="${p#glob:}"
        _affected_glob_split "$_mp"
        # Repo-relative confinement (P2, review): a `..`-headed or absolute head
        # must never reach mkdir — it would escape $PRISTINE.
        case "$_AGS_CLASS" in dir|literal) ;; *) continue ;; esac
        [[ "$_AGS_HEAD" == */ && "$_AGS_HEAD" != /* && "$_AGS_HEAD" != ../* && "$_AGS_HEAD" != */../* ]] || continue
        mkdir -p "$PRISTINE/${_AGS_HEAD%/}" || return 1
        : > "$PRISTINE/${_AGS_HEAD%/}/.keep" || return 1
        continue
        ;;
    esac
    if [[ -d "$REPO_ROOT/$p" ]]; then
      mkdir -p "$PRISTINE/$p" || return 1
      : > "$PRISTINE/$p/.keep" || return 1
      continue
    fi
    mkdir -p "$PRISTINE/$(dirname "$p")" || return 1
    [[ -e "$PRISTINE/$p" ]] || : > "$PRISTINE/$p" || return 1
  done
}

build_pristine() {
  mkdir -p "$PRISTINE" || return 1

  # (1) Every tracked *.test.sh, as an empty file. This is the producer's domain, and building
  #     it from the real index rather than a hand-list is what keeps the sandbox honest as
  #     suites are added and removed.
  git -C "$REPO_ROOT" ls-files '*.test.sh' | materialise || return 1
  # (2) tests/commands/*.sh — the SUT's dedicated non-suffix loop walks this directory and
  #     reds on a zero count.
  git -C "$REPO_ROOT" ls-files 'tests/commands/*.sh' | materialise || return 1
  # (2b) tests/scripts/ — the SUT's second dedicated loop (#7718) walks this directory's
  #     suite-named files against the sandbox runner's run_suite lines and reds on a
  #     per-convention floor. Materialise the WHOLE tree — suites AND non-suite members
  #     (_git_fixture_env.py, trio-baseline.tsv, lib/, fixtures/) — so the basename filter
  #     has the real mixture to select from and the floors measure the real counts.
  git -C "$REPO_ROOT" ls-files 'tests/scripts/' | materialise || return 1
  # (3) Every path declared in the relevance-predicate arrays: the SUT asserts each is a
  #     tracked file, so a sandbox missing them would red for a reason unrelated to any row.
  ( set +u
    # shellcheck source=scripts/lib/test-relevance-paths.sh
    source "$REPO_ROOT/scripts/lib/test-relevance-paths.sh"
    # EVERY `*_PATHS` array the relevance lib declares, derived rather than listed: the SUT asserts all
    # of them tracked, so a hand list of five went stale the day ADR-262 added three more arrays
    # (and made any new array's non-*.test.sh member red this battery's own control).
    while IFS= read -r _rarr; do
      eval "printf '%s\n' \${${_rarr}[@]+\"\${${_rarr}[@]}\"}"
    done < <(declare -p | LC_ALL=C grep -oE 'declare -[a-zA-Z]* [A-Z0-9_]+_PATHS' | awk '{print $3}')
    # #8322: the SUT's affected-census arm asserts every declared AFFECTED_*_PATHS
    # element resolves — a tracked file, or a directory prefix (trailing /). Same
    # doctrine as the relevance arrays above: missing them reds every row for a
    # reason unrelated to any mutation.
    # shellcheck source=scripts/lib/test-affected-paths.sh
    source "$REPO_ROOT/scripts/lib/test-affected-paths.sh"
    while IFS= read -r _aarr; do
      [[ "$_aarr" == "AFFECTED_CONSUMED_EDGES" || "$_aarr" == "ALWAYS_ON_SUITES" ]] && continue
      eval "printf '%s\n' \${${_aarr}[@]+\"\${${_aarr}[@]}\"}"
    done < <(declare -p | LC_ALL=C grep -oE 'declare -[a-zA-Z]* AFFECTED_[A-Z0-9_]+' | awk '{print $3}')
  ) | LC_ALL=C sort -u | materialise || return 1

  # (4) The real inputs, copied verbatim. These are what the rows mutate.
  mkdir -p "$PRISTINE/scripts/lib" "$PRISTINE/apps/web-platform/infra" "$PRISTINE/.github/workflows" || return 1
  cp "$SUT" "$PRISTINE/scripts/lint-orphan-test-suites.sh" || return 1
  cp "$REPO_ROOT/scripts/test-all.sh" "$PRISTINE/scripts/test-all.sh" || return 1
  cp "$REPO_ROOT/scripts/lib/test-relevance-paths.sh" "$PRISTINE/scripts/lib/" || return 1
  # #8322: the linter's census arm drives the sandbox runner's
  # `--print-affected-set`, which sits BELOW the runner's repo-write-boundary
  # requirement and reads the affected-declarations lib for `edge:declared`
  # receipts — without both copies that call exits 2 and every census row
  # reds for a reason unrelated to the row under test.
  cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$PRISTINE/scripts/lib/" || return 1
  # The shared glob: classifier — the SUT sources it fail-closed beside AFF_LIB.
  cp "$REPO_ROOT/scripts/lib/affected-glob.sh" "$PRISTINE/scripts/lib/" || return 1
  cp "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" "$PRISTINE/scripts/lib/" || return 1
  cp "$REPO_ROOT/scripts/lib/infra-triggers.sh" "$PRISTINE/scripts/lib/" || return 1
  cp "$REPO_ROOT/apps/web-platform/infra/run-registered-suites.sh" "$PRISTINE/apps/web-platform/infra/" || return 1
  cp "$REPO_ROOT"/.github/workflows/*.yml "$PRISTINE/.github/workflows/" || return 1
  # ADR-262 Guard 2 reads each --pr-gated battery's OWN text for `$REPO_ROOT/<path>` operands, so the
  # battery files must be the real bytes, not the empty placeholders materialised above. The set is
  # DERIVED from the SUT's own RELEVANCE_ARRAYS table (the battery column of each row) — the
  # previous hand list covered six batteries and silently stopped covering the rest the day #9340
  # widened admission, which surfaced here as no-operand closures and stale-allowlist errors that
  # the real tree never had.
  local _bf
  while IFS= read -r _bf; do
    [[ -n "$_bf" && -f "$REPO_ROOT/$_bf" ]] || continue
    cp "$REPO_ROOT/$_bf" "$PRISTINE/$_bf" || return 1
  done < <(sed -nE 's/^[[:space:]]*"[A-Z0-9_]+_PATHS\|([^"|]+)\|[0-9]+".*/\1/p' "$SUT")

  # The committed consumed-workflows enumeration is a linter INPUT (#9340), same class as the
  # workflow copies above: materialise() created it empty via the relevance-array walk, and an
  # empty file trips the completeness arm's `! -s` guard for a reason unrelated to any row.
  if [[ -f "$REPO_ROOT/scripts/lint-orphan-consumed-workflows.txt" ]]; then
    cp "$REPO_ROOT/scripts/lint-orphan-consumed-workflows.txt" "$PRISTINE/scripts/" || return 1
  fi

  # (4b) Every path-shaped operand of a SUITE_COMMAND record that exists in the
  #     real tree. Surface 7's dead-target arm resolves each registration's file
  #     operand and requires it to exist, so a sandbox missing the non-*.test.sh
  #     targets (lint-*.sh, *.py, .mjs) reds every row for a reason unrelated to
  #     any mutation — the C0/row-REJECTED class this battery measured red on
  #     #11665. A token that is not a real repo path fails `-e` and is skipped,
  #     so no argv0 resolver is duplicated here; a live-dead registration stays
  #     dead in the sandbox (the live suite reports it).
  while IFS= read -r _t; do
    if [[ -n "$_t" && "$_t" != /* && "$_t" != ../* && "$_t" != */../* && -e "$REPO_ROOT/$_t" ]]; then
      printf '%s\n' "$_t"
    fi
  done < <(bash "$REPO_ROOT/scripts/test-all.sh" --enumerate-commands 2>/dev/null \
           | awk -F'\t' '$1=="SUITE_COMMAND"{for(i=3;i<=NF;i++) print $i}' \
           | LC_ALL=C sort -u) | materialise || return 1

  git -C "$PRISTINE" init -q -b main >/dev/null 2>&1 || return 1
  git -C "$PRISTINE" add -A >/dev/null 2>&1 || return 1
  # A COMMIT, not just a stage: since #8736 the sandbox runner derives its
  # suite set from `git ls-tree HEAD`, so a staged-but-uncommitted file is
  # invisible to surface 3 — the fixture that only `git add`ed measured a
  # tree where every infra suite read as orphaned (the 144-orphan abort).
  git -C "$PRISTINE" -c user.email=t@t -c user.name=t commit -qm init >/dev/null 2>&1 || return 1
}

# NORMALISE THE FIXTURE TO A FULLY-REGISTERED BASELINE.
#
# The subject of this battery is the LINTER, not the repository's current registration state.
# Those are different questions with different owners: whether the live tree has an orphan is
# answered by the `run_suite "scripts/lint-orphan-test-suites"` line in test-all.sh, which runs
# the real thing against the real tree. Asserting it a second time HERE would make every row
# below red whenever any concurrent session has `git add`ed an unregistered suite — a verdict
# about somebody else's in-flight work, arriving as a failure of this file
# (cq-ac-must-not-depend-on-concurrent-sessions). Measured: that happened during development,
# when a sibling session staged scripts/suite-exit-class-parity.test.sh.
#
# So any orphan the pristine fixture inherits from the live index gets a synthetic run_suite
# line appended to the SANDBOX's test-all.sh — announced, never silent. Appending at EOF is
# sufficient and safe: the linter only ever GREPS this file for the call shape, and the one
# code path that executes it (`--print-suite-globs`) exits at the top.
#
# CAPPED. Normalising a handful of inherited orphans keeps the fixture stable; normalising
# dozens would mean a surface in the SUT is broken, and papering over that is precisely the
# failure this battery exists to catch. Above the cap it is a harness abort, not a fixup.
MAX_NORMALISED=25
normalise_pristine() {
  local out="$TMP/pristine-baseline.txt" n=0 p
  bash "$PRISTINE/scripts/lint-orphan-test-suites.sh" > "$out" 2>&1
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    printf '  run_suite "%s" bash %s\n' "$p" "$p" >> "$PRISTINE/scripts/test-all.sh"
    echo "  note(harness): fixture-normalised — registered inherited orphan ${p} in the sandbox runner"
    n=$((n + 1))
  done < <(sed -nE 's/^ERROR: ([A-Za-z0-9._\/-]+\.test\.sh) is never run by any runner.*/\1/p' "$out")
  if (( n > MAX_NORMALISED )); then
    harness_die "the pristine fixture inherited ${n} orphans (cap ${MAX_NORMALISED}) — that is a broken surface in the SUT, not fixture noise"
  fi
  NORMALISED=$n
}

build_pristine || harness_die "could not build the synthetic repo"

# ANTI-VACUITY, ASSERTED BEFORE ANY ROW RUNS. If `git ls-files` returns nothing here — not a
# repo, `git add` failed, an env var repointed it — every row below would pass over an empty
# walk and this battery would certify the guard while testing nothing.
sandbox_tracked=$(git -C "$PRISTINE" ls-files '*.test.sh' | wc -l | tr -d ' ')
real_tracked=$(git -C "$REPO_ROOT" ls-files '*.test.sh' | wc -l | tr -d ' ')
if (( sandbox_tracked < 1 )); then
  harness_die "the synthetic repo enumerates ZERO *.test.sh files — every row would be vacuous"
fi
if [[ "$sandbox_tracked" != "$real_tracked" ]]; then
  harness_die "synthetic repo enumerates ${sandbox_tracked} suites but the real repo has ${real_tracked} — the fixture is not a faithful stand-in"
fi
pass "harness: synthetic git repo enumerates ${sandbox_tracked} *.test.sh files (non-empty, matches the real index)"

NORMALISED=0
normalise_pristine
pass "harness: fixture normalised to a fully-registered baseline (${NORMALISED} inherited orphan(s) registered in the sandbox)"

# --- Row plumbing ----------------------------------------------------------------------------
OUT=""

# Sets the global $SB rather than PRINTING the path. Capturing it as `sb=$(new_sandbox …)`
# would run this in a COMMAND SUBSTITUTION, where harness_die's `exit 2` kills only the
# subshell — the caller would carry on with an empty path and every row after it would
# silently measure nothing.
new_sandbox() {
  SB="$TMP/$1"
  cp -a "$PRISTINE" "$SB" || harness_die "could not copy the pristine sandbox for $1"
}

# EXACT-LITERAL mutator with a built-in DID-NOT-LAND check. Stronger than a post-hoc `diff`:
# it also rejects an AMBIGUOUS anchor (two matches), where a diff would happily report "it
# changed" after mutating a site the row never meant to touch.
mutate() {
  local file="$1" old="$2" new="$3"
  python3 - "$file" "$old" "$new" <<'PY' || return $?
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(path).read()
n = s.count(old)
if n != 1:
    sys.stderr.write("MUTATOR-DID-NOT-LAND: anchor occurs %d time(s), expected exactly 1, in %s\n" % (n, path))
    sys.exit(3)
open(path, "w").write(s.replace(old, new, 1))
PY
}

mutate_or_die() {
  mutate "$@" || harness_die "mutator did not land on $1 (anchor drifted — the row would have scored a phantom kill)"
}

# Run the SUT inside a sandbox. rc is captured from the command itself, never from a pipeline,
# because `$?` after a pipe is the LAST element's status — which is how a crash reads as a pass.
run_lint() {
  local sb="$1"
  OUT="$sb/.lint-out"
  bash "$sb/scripts/lint-orphan-test-suites.sh" > "$OUT" 2>&1
  return $?
}

assert_red() {
  local label="$1" rc="$2"
  if (( rc != 0 )); then pass "$label — linter exited ${rc}"; else fail "$label — linter exited 0 (MUTANT SURVIVED)"; fi
}
assert_has() {
  local label="$1" needle="$2"
  if grep -qF -- "$needle" "$OUT"; then pass "$label"; else
    fail "$label — output did not contain: ${needle}"
    echo "    ---- linter output ----"; sed 's/^/    /' "$OUT" | head -20
  fi
}
assert_lacks() {
  local label="$1" needle="$2"
  if grep -qF -- "$needle" "$OUT"; then fail "$label — output unexpectedly contained: ${needle}"; else pass "$label"; fi
}

# The single-surface precondition. Asserts $2 is covered by EXACTLY ONE surface in the
# UNMUTATED sandbox; without it, a union match makes the row's mutation a silent no-op.
require_single_surface() {
  local sb="$1" path="$2" row="$3"
  local dump="$sb/.surfaces" n=0 i found=""
  SOLEUR_LINT_ORPHAN_DUMP_SURFACES=1 bash "$sb/scripts/lint-orphan-test-suites.sh" > "$dump" 2>&1
  for i in 1 2 3 4 5 6; do
    if grep -qxF "SURFACE${i} ${path}" "$dump"; then n=$((n + 1)); found="${found}${i} "; fi
  done
  if (( n != 1 )); then
    harness_die "${row}: '${path}' is covered by ${n} surface(s) [${found:-none}], expected exactly 1 — the mutation would be a no-op and the row would prove nothing"
  fi
  pass "${row} precondition: ${path} is covered by exactly one surface (surface ${found% })"
}

# row() only runs inside worker subshells now — the parent's ROWS counter is rebuilt at
# aggregation, so it carries no counter side-effect (a worker-local increment would be
# discarded anyway).
row() { echo ""; echo "[$1] $2"; }

# Literals the rows anchor on, hoisted so a drift breaks ALL of them at once (loudly, via
# mutate's DID-NOT-LAND) rather than silently weakening one row.
BOARD_LINE='  run_suite "scripts/board/set-board-status" bash scripts/board/set-board-status.test.sh'
BOARD_SUITE='scripts/board/set-board-status.test.sh'
GLOB_LINE="  'apps/cla-evidence/scripts/*.test.sh'"
INFRA_SUITE='apps/web-platform/infra/zot-log-shipper.test.sh'
HOOK_LINE='            bash main.test.sh'
HOOK_SUITE='apps/cla-evidence/infra/main.test.sh'
S5_STEP='        run: bash apps/web-platform/test/infra/vector-pii-scrub.test.sh'
S5_SUITE='apps/web-platform/test/infra/vector-pii-scrub.test.sh'
LOOPBACK_SUITE='apps/web-platform/infra/workspaces-luks-loopback.test.sh'
PRODUCER_LINE="git -C \"\$REPO_ROOT\" ls-files '*.test.sh' | LC_ALL=C sort -u > \"\$WORK/tracked\""
ORPHAN_MSG='is never run by any runner'

# =============================================================================================
# C0 — NOOP CONTROL. The positive control every mutation battery needs: if the unmutated
# sandbox is already RED, every row below "kills" a mutant that was dead on arrival.
# =============================================================================================
run_C0() {
EXPECTED_ASSERTIONS=4   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row C0 "noop control — the unmutated synthetic repo is GREEN"
new_sandbox c0
run_lint "$SB"; rc=$?
if (( rc == 0 )); then pass "C0 — unmutated sandbox exits 0"; else
  fail "C0 — unmutated sandbox exited ${rc}; every row below is meaningless"
  sed 's/^/    /' "$OUT" | head -30
fi
assert_has "C0 — reports no orphans" "orphan test suites: none"
assert_has "C0 — reports a non-empty walk over six surfaces" "walked ${real_tracked} tracked *.test.sh against 6 registration surfaces"
# The #7718 walk's every-run evidence line. Derived from PRISTINE's index — the tree the
# sandbox SUT actually walked — NOT the live repo's: the live index moves under this run
# (a sibling session staging a tests/scripts/ file flips the count mid-row, which is
# exactly the cq-ac-must-not-depend-on-concurrent-sessions failure this assert produced on
# its first run). PRISTINE is frozen at build time and IS the reference by construction.
_ts_sh=$(git -C "$PRISTINE" ls-files 'tests/scripts/' | grep -cE '(^|/)test-[^/]*\.sh$' || true)
_ts_py=$(git -C "$PRISTINE" ls-files 'tests/scripts/' | grep -cE '(^|/)test_[^/]*\.py$' || true)
assert_has "C0 — the tests/scripts/ walk ran over the suite-named set" \
  "tests/scripts/: walked $((_ts_sh + _ts_py)) suite-named files (${_ts_sh} test-*.sh, ${_ts_py} test_*.py)"
}

# =============================================================================================
# M1 — delete a registered suite's run_suite line (surface 1). Verify-the-verifier: this
# re-introduces a REAL orphan, the #6734/#7402 defect itself.
# =============================================================================================
run_M1() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M1 "delete a run_suite line from test-all.sh (surface 1)"
new_sandbox m1
require_single_surface "$SB" "$BOARD_SUITE" "M1"
mutate_or_die "$SB/scripts/test-all.sh" "$BOARD_LINE"$'\n' ""
run_lint "$SB"; rc=$?
assert_red "M1" "$rc"
assert_has "M1 — names the de-registered suite" "${BOARD_SUITE} ${ORPHAN_MSG}"
}

# =============================================================================================
# M2 — two new unregistered suites under directories no glob covers, BOTH named. Two in one
# row is strictly stronger than a separate "reports the second member" row, and unlike that
# row it stays meaningful under a set-difference implementation.
# =============================================================================================
run_M2() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M2 "two unregistered suites under uncovered directories, both reported"
new_sandbox m2
mkdir -p "$SB/tools/nowhere" "$SB/docs/deep/nested" || harness_die "M2 mkdir"
: > "$SB/tools/nowhere/alpha.test.sh"; : > "$SB/docs/deep/nested/beta.test.sh"
git -C "$SB" add -A >/dev/null 2>&1 || harness_die "M2 git add"
git -C "$SB" -c user.email=t@t -c user.name=t commit -qm m2 >/dev/null 2>&1 || harness_die "M2 git commit"
run_lint "$SB"; rc=$?
assert_red "M2" "$rc"
assert_has "M2 — names the first new orphan" "tools/nowhere/alpha.test.sh ${ORPHAN_MSG}"
assert_has "M2 — names the second new orphan" "docs/deep/nested/beta.test.sh ${ORPHAN_MSG}"
}

# =============================================================================================
# M3 — delete a `run: bash …` step from infra-validation.yml (surface 3). Surface 3 carries 98
# of the ~340 tracked suites, an order of magnitude more than any other, and it is delegated to
# a second script's derivation — the likeliest surface to silently under-match.
# =============================================================================================
run_M3() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M3 "git mv an infra suite out of the glob (surface 3 de-registration)"
new_sandbox m3
require_single_surface "$SB" "$INFRA_SUITE" "M3"
# #8736 replaced the per-suite `run:` step with presence-is-registration, so
# the de-registration hazard moved with it: a suite moved OUT of
# apps/web-platform/infra/ stays a tracked *.test.sh but leaves the runner's
# glob — uncovered, silently, unless a surface catches it.
mkdir -p "$SB/tools/nowhere" || harness_die "M3 mkdir"
git -C "$SB" mv "$INFRA_SUITE" tools/nowhere/ >/dev/null 2>&1 || harness_die "M3 git mv"
git -C "$SB" -c user.email=t@t -c user.name=t commit -qm m3 >/dev/null 2>&1 || harness_die "M3 git commit"
run_lint "$SB"; rc=$?
assert_red "M3" "$rc"
assert_has "M3 — names the de-registered infra suite" "tools/nowhere/zot-log-shipper.test.sh ${ORPHAN_MSG}"
}

# =============================================================================================
# M4 — keep the run_suite LABEL, swap the COMMAND. Closes the silent direction: a parser
# degrading toward a bare-path grep inflates the covered set and hides real orphans behind a
# green "none", which no floor can detect. Measured escape at test-all.sh's REQUIRED_RUNNERS
# comment: `run_suite "<path>" bash -c true` once left this linter reporting no orphans.
# =============================================================================================
run_M4() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M4 "keep the run_suite label, swap its command (registration must be command-anchored)"
new_sandbox m4
mutate_or_die "$SB/scripts/test-all.sh" "$BOARD_LINE" \
  '  run_suite "scripts/board/set-board-status.test.sh" bash -c true'
run_lint "$SB"; rc=$?
assert_red "M4" "$rc"
assert_has "M4 — a label-only mention does not count as registration" "${BOARD_SUITE} ${ORPHAN_MSG}"
}

# =============================================================================================
# M5 — delete one glob pattern from test-all.sh's SUITE_GLOBS. This row ONLY reds if the linter
# ASKS the runner for its patterns. Carry a duplicate copy in the linter and the runner stops
# running eight suites while the linter, reading its stale copy, reports them covered.
# =============================================================================================
run_M5() {
# declared floor is dynamic: assert_red(1) + require_single_surface + assert_has per glob member
EXPECTED_ASSERTIONS=1
row M5 "delete a glob pattern from the runner (surface 2 must be derived, never duplicated)"
new_sandbox m5
glob_members=$(git -C "$SB" ls-files 'apps/cla-evidence/scripts/*.test.sh')
[[ -n "$glob_members" ]] || harness_die "M5: the target glob matches no tracked file — nothing to lose"
GLOB_MEMBER_N=$(wc -l <<< "$glob_members" | tr -d ' ')
while IFS= read -r m; do require_single_surface "$SB" "$m" "M5"; done <<< "$glob_members"
mutate_or_die "$SB/scripts/test-all.sh" "$GLOB_LINE"$'\n' ""
run_lint "$SB"; rc=$?
assert_red "M5" "$rc"
while IFS= read -r m; do assert_has "M5 — names ${m}" "${m} ${ORPHAN_MSG}"; done <<< "$glob_members"
EXPECTED_ASSERTIONS=$(( EXPECTED_ASSERTIONS + 2 * GLOB_MEMBER_N ))
}

# =============================================================================================
# M6 — OWN DISPATCH. Neuter the walk so it enumerates zero files. The single most valuable row
# here: it is the only one covering the direction where failure is byte-identical to success.
# =============================================================================================
run_M6() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M6 "neuter the producer to enumerate zero files (anti-vacuity floor)"
new_sandbox m6
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" "$PRODUCER_LINE" \
  "git -C \"\$REPO_ROOT\" ls-files 'no-such-directory-anywhere/*.test.sh' | LC_ALL=C sort -u > \"\$WORK/tracked\""
run_lint "$SB"; rc=$?
assert_red "M6" "$rc"
assert_has "M6 — the producer floor fires on a zero walk" "enumerated 0 tracked suites"
assert_lacks "M6 — does not report a clean repo" "orphan test suites: none"
}

# =============================================================================================
# M7 — an exclusion with a reason but no tracking issue.
# =============================================================================================
run_M7() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M7 "exclusion with a reason but no #NNNN"
new_sandbox m7
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" 'EXCLUSIONS=()' \
  "EXCLUSIONS=( \"${BOARD_SUITE}|flaky on this machine\" )"
run_lint "$SB"; rc=$?
assert_red "M7" "$rc"
assert_has "M7 — fail-closed on a missing tracking issue" "has no reason or no tracking issue"
}

# =============================================================================================
# M8 — PRODUCER PARTIAL-NARROWING. The highest-value row, and the one this guard is most likely
# to fail silently against: reverting to the pre-#7402 `scripts/*.test.sh` producer still
# enumerates 70 real files, clears every per-surface zero-check, finds no orphans among them
# and prints `orphan test suites: none`. M6 covers "enumerates zero"; only a count floor covers
# "enumerates a plausible SUBSET".
# =============================================================================================
run_M8() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M8 "narrow the producer back to scripts/*.test.sh (plausible-subset)"
new_sandbox m8
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" "$PRODUCER_LINE" \
  "git -C \"\$REPO_ROOT\" ls-files 'scripts/*.test.sh' | LC_ALL=C sort -u > \"\$WORK/tracked\""
run_lint "$SB"; rc=$?
narrowed=$(git -C "$SB" ls-files 'scripts/*.test.sh' | wc -l | tr -d ' ')
(( narrowed > 0 )) || harness_die "M8: the narrowed producer matches nothing, so this row degenerates into M6"
assert_red "M8" "$rc"
assert_has "M8 — the producer floor fires on a plausible subset (${narrowed} of ${real_tracked})" "enumerated ${narrowed} tracked suites"
assert_lacks "M8 — does not read as a clean repo" "orphan test suites: none"
}

# =============================================================================================
# M9 — delete the per-app main.test.sh hook step (surface 4). One workflow step registers a
# suite in every infra root at once without naming any of them; nothing else in the linter can
# see it, because the path on that step is relative.
# =============================================================================================
run_M9() {
EXPECTED_ASSERTIONS=4   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M9 "delete the per-app main.test.sh hook step (surface 4)"
new_sandbox m9
require_single_surface "$SB" "$HOOK_SUITE" "M9"
mutate_or_die "$SB/.github/workflows/infra-validation.yml" "$HOOK_LINE"$'\n' ""
run_lint "$SB"; rc=$?
assert_red "M9" "$rc"
assert_has "M9 — names the suite the hook covered" "${HOOK_SUITE} ${ORPHAN_MSG}"
assert_has "M9 — surface 4 is reported dark" "registration surface 4 matched ZERO tracked suites"
}

# =============================================================================================
# M10 — delete a `run: bash …` step from a workflow OTHER than infra-validation.yml (surface 5).
# =============================================================================================
run_M10() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M10 "delete a run: bash step from another workflow (surface 5)"
new_sandbox m10
require_single_surface "$SB" "$S5_SUITE" "M10"
mutate_or_die "$SB/.github/workflows/validate-vector-config.yml" "$S5_STEP"$'\n' ""
run_lint "$SB"; rc=$?
assert_red "M10" "$rc"
assert_has "M10 — names the de-registered suite" "${S5_SUITE} ${ORPHAN_MSG}"
}

# =============================================================================================
# M11 — an exclusion key matching ZERO tracked files. M7 covers the missing issue-ref and the
# ambiguous row below covers the >=2 direction; a STALE key that masks nothing while looking
# disciplined is a third, distinct failure — and the one that survives longest, because
# deleting or renaming the suite an exclusion was written for leaves no trace.
# =============================================================================================
run_M11() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M11 "exclusion key matching zero tracked files"
new_sandbox m11
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" 'EXCLUSIONS=()' \
  'EXCLUSIONS=( "scripts/deleted-long-ago.test.sh|pre-existing failure, tracked in #9999" )'
run_lint "$SB"; rc=$?
assert_red "M11" "$rc"
assert_has "M11 — fail-closed on a stale key" "matches 0 tracked files, expected exactly 1"
}

# =============================================================================================
# M12 (AC26) — an exclusion key matching TWO tracked files. This is the basename-collision the
# re-key to repo-relative paths exists to prevent: measured, `parity.test.sh` exists under both
# constraint-scaffold/test/ and linear-fetch/test/, and linear-fetch's is one of the suites
# #7402 exists to keep honest — so the collision lands exactly on the work.
# =============================================================================================
run_M12() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M12 "exclusion key matching two tracked files (basename collision)"
new_sandbox m12
collide=$(git -C "$SB" ls-files 'plugins/soleur/skills/*/test/parity.test.sh' | wc -l | tr -d ' ')
(( collide >= 2 )) || harness_die "M12: the ambiguous key matches ${collide} files, so this row cannot test ambiguity"
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" 'EXCLUSIONS=()' \
  'EXCLUSIONS=( "plugins/soleur/skills/*/test/parity.test.sh|ambiguous, tracked in #9999" )'
run_lint "$SB"; rc=$?
assert_red "M12" "$rc"
assert_has "M12 — fail-closed on an ambiguous key" "matches ${collide} tracked files, expected exactly 1"
}

# =============================================================================================
# M13 (AC25) — REMOVE SURFACE 6 and assert the loopback suite becomes an orphan. Surface 6 is
# verified BY ITS ABSENCE, not by being present in the source: it is what makes zero orphans
# satisfiable at all, and without this row a later "simplify the two greps into one" edit could
# delete it and leave the battery green.
# =============================================================================================
run_M13() {
EXPECTED_ASSERTIONS=4   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M13 "remove surface 6 (multi-line \`run: |\` block) — the loopback suite must become an orphan"
new_sandbox m13
require_single_surface "$SB" "$LOOPBACK_SUITE" "M13"
# The anchor is surface 6's REGEX BODY, not the whole pipeline: an ERE that can never match a
# line empties the surface exactly as deleting the block would, and a single-line anchor cannot
# be broken by a reflow of the continuation lines around it.
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" \
  '^[[:space:]]*(exec[[:space:]]+)?(sudo[[:space:]]+)?bash[[:space:]]+[A-Za-z0-9._/-]+\.test\.sh' \
  'ZZZ_SURFACE_6_REMOVED_NEVER_MATCHES'
run_lint "$SB"; rc=$?
assert_red "M13" "$rc"
assert_has "M13 — the loopback suite is reported as an orphan without surface 6" "${LOOPBACK_SUITE} ${ORPHAN_MSG}"
assert_has "M13 — surface 6 is reported dark" "registration surface 6 matched ZERO tracked suites"
}

# =============================================================================================
# M14 — surface 4 goes dark on the LINTER side rather than the workflow side. M9 removes the
# workflow step (the real-world failure); this removes the linter's ability to SEE that step
# (the guard-rot failure). They are different subjects with the same symptom, and only one of
# them is a change anybody would notice while reviewing a workflow diff.
# =============================================================================================
run_M14() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M14 "the surface-4 detector stops matching (guard-side rot)"
new_sandbox m14
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" \
  '^[[:space:]]*bash[[:space:]]+main\.test\.sh[[:space:]]*$' \
  'ZZZ_SURFACE_4_DETECTOR_NEVER_MATCHES'
run_lint "$SB"; rc=$?
assert_red "M14" "$rc"
assert_has "M14 — the per-surface zero-check names the dark surface" "registration surface 4 matched ZERO tracked suites"
assert_has "M14 — and the suite that surface covered is named" "${HOOK_SUITE} ${ORPHAN_MSG}"
}

# =============================================================================================
# M15 — the runner stops answering `--print-suite-globs`. M5 proves the linter notices a pattern
# being DELETED; this proves it notices the whole contract disappearing. Without the rc check,
# an unanswered flag yields an empty pattern set, and all 167 glob-registered suites are
# reported as orphans at once — a report so obviously wrong it gets ignored, taking the real
# findings with it. Fail-closed means saying WHY.
# =============================================================================================
run_M15() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M15 "the runner no longer answers --print-suite-globs (the derivation contract itself)"
new_sandbox m15
mutate_or_die "$SB/scripts/test-all.sh" \
  '--print-suite-globs) _query_globs=1 ;;' \
  '--this-flag-was-removed) _query_globs=1 ;;'
run_lint "$SB"; rc=$?
assert_red "M15" "$rc"
assert_has "M15 — names the broken contract rather than reporting 167 phantom orphans" \
  "--print-suite-globs' exited 2 and printed 0 pattern(s)"
assert_has "M15 — and says not to re-copy the patterns into the linter" "rather than re-copying the patterns here"
}

# =============================================================================================
# M16 — POSITIVE CONTROL for the exclusion mechanism. M7, M11 and M12 each prove a malformed
# exclusion is REJECTED; none of them proves a well-formed one is ACCEPTED. Without this row,
# an exclusion mechanism that rejected everything — including correct entries — would score
# three kills and look healthy, and the next person with a legitimate suite to skip would find
# the escape hatch welded shut.
# =============================================================================================
run_M16() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M16 "a well-formed exclusion suppresses its orphan and says so"
new_sandbox m16
mkdir -p "$SB/tools/nowhere" || harness_die "M16 mkdir"
: > "$SB/tools/nowhere/gamma.test.sh"
git -C "$SB" add -A >/dev/null 2>&1 || harness_die "M16 git add"
git -C "$SB" -c user.email=t@t -c user.name=t commit -qm m16 >/dev/null 2>&1 || harness_die "M16 git commit"
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" 'EXCLUSIONS=()' \
  'EXCLUSIONS=( "tools/nowhere/gamma.test.sh|blocked on a fixture rewrite, tracked in #9999" )'
run_lint "$SB"; rc=$?
if (( rc == 0 )); then pass "M16 — a correctly-formed exclusion is accepted (exit 0)"; else
  fail "M16 — a correctly-formed exclusion was REJECTED (exit ${rc}); the escape hatch is welded shut"
  sed 's/^/    /' "$OUT" | head -10
fi
assert_has "M16 — the exclusion is announced with its reason" "note: tools/nowhere/gamma.test.sh excluded -- blocked on a fixture rewrite, tracked in #9999"
assert_lacks "M16 — and the suite is not also reported as an orphan" "tools/nowhere/gamma.test.sh ${ORPHAN_MSG}"
}

# =============================================================================================
# M17-M20 — ADR-262 Guard 2 (the --pr-gated subject-set closure check). A battery that is declined on a
# pull_request run is only as covered as its declared array, and this check is what stops the array
# falling behind what the battery itself names. It had no row of its own: every other row here is about
# registration, so the closure check could be deleted, narrowed or blinded with the whole battery green.
# =============================================================================================
run_M17() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M17 "Guard 2: a gated battery names a tracked file its array does not contain"
new_sandbox m17
# The mutation text is composed from ${_RR} rather than spelled `$REPO_ROOT/...`, because Guard 2 reads THIS
# file for operands too and these strings are fixtures, not reads (it flagged them on the first run).
_RR='$REPO_ROOT'
# scratch-root.sh is tracked in the sandbox already (the runner sources it); assert rather than create it
git -C "$SB" ls-files --error-unmatch scripts/lib/scratch-root.sh >/dev/null 2>&1 \
  || harness_die "M17: scripts/lib/scratch-root.sh is not tracked in the sandbox"
mutate_or_die "$SB/scripts/battery-tag-authorship-mutations.test.sh" \
  "SUBJECT=\"${_RR}/scripts/battery-tag-authorship.test.sh\"" \
  "SUBJECT=\"${_RR}/scripts/battery-tag-authorship.test.sh\"
UNDECLARED_OPERAND=\"${_RR}/scripts/lib/scratch-root.sh\""
run_lint "$SB"; rc=$?
assert_red "M17" "$rc"
assert_has "M17 — names the battery, the operand and the array" \
  "scripts/battery-tag-authorship-mutations.test.sh names 'scripts/lib/scratch-root.sh', which TAG_AUTHORSHIP_BATTERY_PATHS does not contain"
}

run_M18() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M18 "Guard 2: a declared path the battery still names is removed from its array"
new_sandbox m18
_before=$(grep -c '^  "scripts/battery-tag-authorship.test.sh"' "$SB/scripts/lib/test-relevance-paths.sh")
sed -i '/^  "scripts\/battery-tag-authorship.test.sh"/d' "$SB/scripts/lib/test-relevance-paths.sh" || harness_die "M18 sed"
_after=$(grep -c '^  "scripts/battery-tag-authorship.test.sh"' "$SB/scripts/lib/test-relevance-paths.sh")
[[ "$_before" == 1 && "$_after" == 0 ]] || harness_die "M18: the mutation did not land (before=${_before} after=${_after})"
pass "M18 precondition: the element was present exactly once and is gone"
run_lint "$SB"; rc=$?
assert_red "M18" "$rc"
assert_has "M18 — names the removed operand and its array" \
  "names 'scripts/battery-tag-authorship.test.sh', which TAG_AUTHORSHIP_BATTERY_PATHS does not contain"
}

run_M19() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M19 "Guard 2: the --pr-gated derivation goes dark (every call site loses its flag)"
new_sandbox m19
sed -i 's/_diff_touches --pr-gated/_diff_touches/g' "$SB/scripts/test-all.sh" || harness_die "M19 sed"
if grep -qE '_diff_touches --pr-gated +"' "$SB/scripts/test-all.sh"; then harness_die "M19: a --pr-gated call site survived the mutation"; fi
pass "M19 precondition: no --pr-gated call site remains in the sandbox runner"
run_lint "$SB"; rc=$?
assert_red "M19" "$rc"
assert_has "M19 — the floor names the empty derivation instead of passing over nothing" "examined 0 --pr-gated array(s)"
}

run_M20() {
EXPECTED_ASSERTIONS=4   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M20 "Guard 2: the corpus allowlist rejects a stale entry and an entry with no written reason"
new_sandbox m20a
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" 'PR_GATE_CORPUS_ALLOWLIST=(' \
  'PR_GATE_CORPUS_ALLOWLIST=(
    "CF_TUNNEL_BATTERY_PATHS|nowhere/stale|a reason that is no longer true"'
run_lint "$SB"; rc=$?
assert_red "M20 (stale entry)" "$rc"
assert_has "M20 — the stale entry is named" "'CF_TUNNEL_BATTERY_PATHS|nowhere/stale' matched no uncovered operand"
new_sandbox m20b
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" 'PR_GATE_CORPUS_ALLOWLIST=(' \
  'PR_GATE_CORPUS_ALLOWLIST=(
    "CF_TUNNEL_BATTERY_PATHS|nowhere/silent| "'
run_lint "$SB"; rc=$?
assert_red "M20 (empty reason)" "$rc"
assert_has "M20 — the unexplained entry is refused" "has no written reason"
}

# =============================================================================================
# M21-M27 — Guard 3 (#9813): the declared-member census admits `glob:<head>/<tail>` entries, and
# a malformed or dead declared glob is a static RED — the mint degrades bad shapes to
# always-match edges, so a bad DECLARED glob is a silent widening of every diff's selection.
# =============================================================================================
# Replace the N-th glob: member of declared array $2 in file $1 with glob:$4...$3 — anchored at
# the array name, so the six `glob:knowledge-base/**.sh` siblings don't collide the anchor.
# (Five carriers plus scripts/lib/repo-write-boundary.test.sh's array, added under #9969.)
mutate_glob_entry() {
  python3 - "$1" "$2" "$3" "${4:-1}" <<'PY' || harness_die "glob-entry mutator did not land"
import sys
path, arr, new, n = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
s = open(path).read()
i = s.index(arr + "=(")
pos = i
for _ in range(n):
    pos = s.index('"glob:', pos) + 1
j = pos - 1
k = s.index('"', j + 1) + 1
s = s[:j] + '"glob:' + new + '"' + s[k:]
open(path, "w").write(s)
PY
}

# kb literals below are COMPOSED (`${_KB}`), never spelled out: the kb-consumers
# oracle scans this file for `knowledge-base/<path>` tokens and would charge the
# fixture strings as real reads. The mutated values land in the sandbox lib
# byte-identical — composition only changes how the SOURCE spells them.
_KB='knowledge-base'
run_M21() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M21 "Guard 3: a declared glob: carrying ? or [ is malformed — static RED"
new_sandbox m21
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' "${_KB}/x?[y].sh"
run_lint "$SB"; rc=$?
assert_red "M21" "$rc"
assert_has "M21 — names the malformed entry and the grammar reason" \
  "declares glob: edge 'glob:${_KB}/x?[y].sh', contains ? or ["
}

run_M22() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M22 "Guard 3: a declared glob: whose head does not end in / is malformed — static RED"
new_sandbox m22
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' 'a/b*c'
run_lint "$SB"; rc=$?
assert_red "M22" "$rc"
assert_has "M22 — names the malformed entry and the grammar reason" \
  "declares glob: edge 'glob:a/b*c', its head does not end in /"
}

run_M28() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M28 "Guard 3: a root-anchored glob: member is VALID — the census accepts it (#10198)"
new_sandbox m28
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' '*.test.sh'
run_lint "$SB"; rc=$?
if (( rc == 0 )); then pass "M28 — glob:*.test.sh accepted (exit 0)"; else
  fail "M28 — a root-anchored member was REJECTED (exit ${rc})"; sed 's/^/    /' "$OUT" | head -10
fi
new_sandbox m28b
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' 'x*.sh'
run_lint "$SB"; rc=$?
if (( rc == 0 )); then pass "M28b — glob:x*.sh (non-empty root head) accepted"; else
  fail "M28b — a non-empty root head was REJECTED (exit ${rc})"; sed 's/^/    /' "$OUT" | head -10
fi
}

run_M29() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M29 "Guard 3: a /-bearing tail under a root-anchored head is malformed — static RED (#10198)"
new_sandbox m29
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' 'x*/y'
run_lint "$SB"; rc=$?
assert_red "M29" "$rc"
assert_has "M29 — names the entry and the root-tail-slash reason" \
  "declares glob: edge 'glob:x*/y', its tail carries a / under a root-anchored head"
}

run_M30() {
EXPECTED_ASSERTIONS=4   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M30 "Guard 3: a root glob matching a --name-status token is declined — a disguised always-match (#10198)"
new_sandbox m30
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' 'M*'
run_lint "$SB"; rc=$?
assert_red "M30" "$rc"
assert_has "M30 — names the disguised always-match reason" \
  "declares glob: edge 'glob:M*', its pattern matches the name-status token M"
new_sandbox m30b
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' 'R0*'
run_lint "$SB"; rc=$?
assert_red "M30b" "$rc"
assert_has "M30b — names the disguised always-match reason" \
  "declares glob: edge 'glob:R0*', its pattern matches the name-status token R000"
}

run_M23() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M23 "Guard 3: a declared glob: with a dead head dir is a dead edge — static RED"
new_sandbox m23
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' 'nowhere-xyz/**.sh'
run_lint "$SB"; rc=$?
assert_red "M23" "$rc"
assert_has "M23 — names the entry and the dead head" \
  "declares glob: edge 'glob:nowhere-xyz/**.sh', its head dir nowhere-xyz/ does not exist"
}

run_M24() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M24 "Guard 3: a declared glob: with no metachar recurses literal — an untracked target REDs"
new_sandbox m24
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' "${_KB}/no-such-file.md"
run_lint "$SB"; rc=$?
assert_red "M24" "$rc"
assert_has "M24 — names the entry and the literal-miss reason" \
  "declares glob: edge 'glob:${_KB}/no-such-file.md', a literal entry that is not a tracked file"
}

run_M25() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M25 "Guard 3: a bad glob: entry AFTER a compliant first still reds (the walk reaches it)"
new_sandbox m25
# lint-trap-tempfile-ownership is the one array carrying several glob: members —
# mutate its SECOND, leaving the first compliant.
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_SCRIPTS_LINT_TRAP_TEMPFILE_OWNERSHIP_PATHS' 'nowhere-xyz/**.sh' 2
run_lint "$SB"; rc=$?
assert_red "M25" "$rc"
assert_has "M25 — the second (bad) member is named" \
  "declares glob: edge 'glob:nowhere-xyz/**.sh', its head dir nowhere-xyz/ does not exist"
}

run_M26() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M26 "Guard 3: the real glob: declarations pass — and the walk demonstrably reached them"
new_sandbox m26
_n=$(grep -c "\"glob:${_KB}/" "$SB/scripts/lib/test-affected-paths.sh")
(( _n >= 11 )) || harness_die "M26: sandbox lib carries ${_n} glob: kb entries (want >=11 — the walk would be vacuous)"
pass "M26 precondition: ${_n} declared glob: kb entries are in the walk's domain"
run_lint "$SB"; rc=$?
if (( rc == 0 )); then pass "M26 — every declared glob: edge validates (exit 0)"; else
  fail "M26 — a valid glob: declaration was REJECTED (exit ${rc})"
  sed 's/^/    /' "$OUT" | head -10
fi
}

run_M27() {
EXPECTED_ASSERTIONS=6   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M27 "Guard 3: a glob: head that is not repo-relative, or a tail that can never match, is malformed — static RED"
# The head classes the -d probe can resolve while no repo-relative diff line can
# ever match: a dead edge that narrows while every static guard reads green (B1).
new_sandbox m27a
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' '../x/*.sh'
run_lint "$SB"; rc=$?
assert_red "M27a" "$rc"
assert_has "M27a — names the non-repo-relative head" \
  "declares glob: edge 'glob:../x/*.sh', its head is not a repo-relative prefix"
new_sandbox m27b
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' '/x/*.sh'
run_lint "$SB"; rc=$?
assert_red "M27b" "$rc"
assert_has "M27b — a leading-/ head reds identically" \
  "declares glob: edge 'glob:/x/*.sh', its head is not a repo-relative prefix"
new_sandbox m27c
mutate_glob_entry "$SB/scripts/lib/test-affected-paths.sh" \
  'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS' 'x/*/'
run_lint "$SB"; rc=$?
assert_red "M27c" "$rc"
assert_has "M27c — a /-terminated tail is well-formed but unmatchable" \
  "declares glob: edge 'glob:x/*/', its tail ends in /"
}

# =============================================================================================
# M31-M35 — the tests/scripts/ dedicated walk (#7718). The directory registers ONLY through
# explicit run_suite lines and the *.test.sh producer cannot see it, so before #7718 an
# unregistered suite there gated nothing while printing green — the #3366 shape the issue
# cites. M31 is the issue's prey (both at top level and under a subdirectory, which only the
# basename filter reaches); M32/M33 are the de-registration directions for the two suite
# conventions; M34 is the anti-vacuity pair; M35 is the non-suite positive control. These
# rows need no require_single_surface: a test-*.sh/test_*.py path is visible to exactly ONE
# check — this one — so a named error is attributable by construction.
# =============================================================================================
run_M31() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M31 "an unregistered tests/scripts/ test-*.sh is named — at top level AND under a subdir"
new_sandbox m31
mkdir -p "$SB/tests/scripts/lib" || harness_die "M31 mkdir"
: > "$SB/tests/scripts/test-m31-orphan.sh"
: > "$SB/tests/scripts/lib/test-m31-misplaced.sh"
git -C "$SB" add -A >/dev/null 2>&1 || harness_die "M31 git add"
git -C "$SB" -c user.email=t@t -c user.name=t commit -qm m31 >/dev/null 2>&1 || harness_die "M31 git commit"
run_lint "$SB"; rc=$?
assert_red "M31" "$rc"
assert_has "M31 — names the unregistered top-level suite" "tests/scripts/test-m31-orphan.sh is never run by test-all.sh"
assert_has "M31 — and the suite-shaped name under lib/ (basename reach, not top-level glob)" "tests/scripts/lib/test-m31-misplaced.sh is never run by test-all.sh"
}

run_M32() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M32 "delete a tests/scripts/ run_suite line — the de-registration direction (bash arm)"
new_sandbox m32
# tests/scripts/tmp-purge's label sits in neither ALWAYS_ON_SUITES nor
# AFFECTED_CONSUMED_EDGES, so this line is the suite's ONLY coverage anywhere — removing it
# reds for exactly one reason, and that reason is the check under test.
mutate_or_die "$SB/scripts/test-all.sh" \
  '  run_suite "tests/scripts/tmp-purge" bash tests/scripts/test-tmp-purge.sh'$'\n' ""
run_lint "$SB"; rc=$?
assert_red "M32" "$rc"
assert_has "M32 — names the de-registered suite" "tests/scripts/test-tmp-purge.sh is never run by test-all.sh"
}

run_M33() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M33 "delete a tests/scripts/ unittest registration — the test_*.py arm"
new_sandbox m33
# The .py arm anchors on the dotted MODULE the run_suite line invokes, not the file path —
# deleting the line is the only way the suite stops running, and tests/scripts/lint-rule-ids
# is absent from both classification indexes, so the kill is attributable to this check.
mutate_or_die "$SB/scripts/test-all.sh" \
  '  run_suite "tests/scripts/lint-rule-ids" python3 -m unittest tests.scripts.test_lint_rule_ids'$'\n' ""
run_lint "$SB"; rc=$?
assert_red "M33" "$rc"
assert_has "M33 — names the de-registered unittest suite" "tests/scripts/test_lint_rule_ids.py is never run by test-all.sh"
}

run_M34() {
EXPECTED_ASSERTIONS=4   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M34 "the tests/scripts/ producer cannot silently narrow — per-convention floors"
new_sandbox m34a
# Producer pointed at a directory that does not exist: a single combined count could not
# tell this from a healthy walk of a smaller directory; the per-convention floor can.
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" \
  "git -C \"\$REPO_ROOT\" ls-files 'tests/scripts/'" \
  "git -C \"\$REPO_ROOT\" ls-files 'tests/scripts-nonexistent-dir/'"
run_lint "$SB"; rc=$?
assert_red "M34a" "$rc"
assert_has "M34a — the test-*.sh floor fires on an emptied producer" "enumerated 0 test-*.sh suite files, below the floor of 80"
new_sandbox m34b
# The OTHER direction: the .sh arm stays at 88 and only the test_*.py case arm goes dark —
# exactly the narrowing a combined floor would absorb.
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" \
  '    test_*.py)
      ts_py=$((ts_py + 1))' \
  '    zzz_no_match_*.py)
      ts_py=$((ts_py + 1))'
run_lint "$SB"; rc=$?
assert_red "M34b" "$rc"
assert_has "M34b — the test_*.py floor fires when its case arm goes dark" "enumerated ZERO test_*.py suite files"
}

run_M35() {
EXPECTED_ASSERTIONS=6   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M35 "non-suite files under tests/scripts/ are never flagged"
new_sandbox m35
mkdir -p "$SB/tests/scripts/lib" "$SB/tests/scripts/fixtures" || harness_die "M35 mkdir"
: > "$SB/tests/scripts/helper-util.sh"
: > "$SB/tests/scripts/_helper_data.py"
: > "$SB/tests/scripts/notes.tsv"
: > "$SB/tests/scripts/lib/helper-gate.sh"
: > "$SB/tests/scripts/fixtures/testdata.sh"
git -C "$SB" add -A >/dev/null 2>&1 || harness_die "M35 git add"
git -C "$SB" -c user.email=t@t -c user.name=t commit -qm m35 >/dev/null 2>&1 || harness_die "M35 git commit"
run_lint "$SB"; rc=$?
if (( rc == 0 )); then pass "M35 — non-suite files are not flagged (exit 0)"; else
  fail "M35 — non-suite files were flagged (exit ${rc}); the walk over-reached"
  sed 's/^/    /' "$OUT" | head -10
fi
assert_lacks "M35 — top-level helper .sh not named" "tests/scripts/helper-util.sh is never run"
assert_lacks "M35 — underscore-prefixed .py helper not named" "tests/scripts/_helper_data.py is never run"
assert_lacks "M35 — .tsv data not named" "tests/scripts/notes.tsv is never run"
assert_lacks "M35 — lib/ helper not named" "tests/scripts/lib/helper-gate.sh is never run"
assert_lacks "M35 — fixture .sh (no test- basename) not named" "tests/scripts/fixtures/testdata.sh is never run"
}

# =============================================================================================
# M36-M40 — the consumed-workflows completeness arm (#9340, ADR-262 addendum; strict-equality
# direction added 2026-11-13). The arm binds THREE copies — the live `grep -lE '\.test\.sh'`
# derivation, the committed .txt, and the LINT_ORPHAN_BATTERY_PATHS enumeration block — and each
# copy can drift in a direction no other check sees. M36/M37 cover live ⊆ .txt; M38/M39 cover
# .txt == array in both directions; M40 covers the derivation going vacuous.
# =============================================================================================
run_M36() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M36 "completeness arm: a new workflow naming .test.sh missing from the .txt reds"
new_sandbox m36
# The derivation greps the workflow DIRECTORY (never the index), so an on-disk file is the
# honest fixture — same convention as the M9/M10 workflow edits.
cat > "$SB/.github/workflows/m36-added.yml" <<'YML' || harness_die "M36 workflow write"
name: m36-added
on: [push]
jobs:
  t:
    runs-on: ubuntu-latest
    steps:
      - run: bash scripts/m36-added.test.sh
YML
run_lint "$SB"; rc=$?
assert_red "M36" "$rc"
assert_has "M36 — the missing-member ERROR names the new workflow" \
  ".github/workflows/m36-added.yml names .test.sh (it can feed surfaces 5/6) but is missing from scripts/lint-orphan-consumed-workflows.txt"
}

run_M37() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M37 "completeness arm: dropping a live member from the .txt reds"
new_sandbox m37
# validate-vector-config.yml is live (it carries the S5 `run: bash …` step M10 mutates), so
# dropping it exercises the live ⊆ .txt direction — and the strict-equality direction too, since
# the array still lists it; the asserted kill is attributable to the named ERROR either way.
_before=$(grep -c '^\.github/workflows/validate-vector-config\.yml$' "$SB/scripts/lint-orphan-consumed-workflows.txt")
sed -i '/^\.github\/workflows\/validate-vector-config\.yml$/d' "$SB/scripts/lint-orphan-consumed-workflows.txt" || harness_die "M37 sed"
_after=$(grep -c '^\.github/workflows/validate-vector-config\.yml$' "$SB/scripts/lint-orphan-consumed-workflows.txt")
[[ "$_before" == 1 && "$_after" == 0 ]] || harness_die "M37: the mutation did not land (before=${_before} after=${_after})"
pass "M37 precondition: the member was present exactly once and is gone"
run_lint "$SB"; rc=$?
assert_red "M37" "$rc"
assert_has "M37 — the missing-member ERROR names the dropped member" \
  ".github/workflows/validate-vector-config.yml names .test.sh (it can feed surfaces 5/6) but is missing from scripts/lint-orphan-consumed-workflows.txt"
}

run_M38() {
EXPECTED_ASSERTIONS=3   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M38 "strict equality: a .github/workflows/* element dropped from LINT_ORPHAN_BATTERY_PATHS reds"
new_sandbox m38
# The .txt still lists the member, so only the array→.txt direction of the strict-equality arm
# can name this — ci.yml would NOT work here (it also arrives via PR_GATE_MACHINERY_PATHS).
_before=$(grep -c '^  "\.github/workflows/validate-vector-config\.yml"$' "$SB/scripts/lib/test-relevance-paths.sh")
sed -i '/^  "\.github\/workflows\/validate-vector-config\.yml"$/d' "$SB/scripts/lib/test-relevance-paths.sh" || harness_die "M38 sed"
_after=$(grep -c '^  "\.github/workflows/validate-vector-config\.yml"$' "$SB/scripts/lib/test-relevance-paths.sh")
[[ "$_before" == 1 && "$_after" == 0 ]] || harness_die "M38: the mutation did not land (before=${_before} after=${_after})"
pass "M38 precondition: the array element was present exactly once and is gone"
run_lint "$SB"; rc=$?
assert_red "M38" "$rc"
assert_has "M38 — the strict-equality ERROR names the .txt-only member and both files" \
  ".github/workflows/validate-vector-config.yml is listed in scripts/lint-orphan-consumed-workflows.txt but is NOT an element of LINT_ORPHAN_BATTERY_PATHS"
}

run_M39() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M39 "strict equality: a .txt member no array element matches reds"
new_sandbox m39
# 'zzzz-' sorts after every real member (last is workspaces-luks-verify.yml), so the append
# keeps the file sorted — the red is attributable to strict equality, not the sort guard.
printf '%s\n' '.github/workflows/zzzz-m39-only-in-txt.yml' >> "$SB/scripts/lint-orphan-consumed-workflows.txt" || harness_die "M39 append"
LC_ALL=C sort -c "$SB/scripts/lint-orphan-consumed-workflows.txt" \
  || harness_die "M39: the appended member left the enumeration unsorted — the kill would be attributable to the sort guard, not strict equality"
run_lint "$SB"; rc=$?
assert_red "M39" "$rc"
assert_has "M39 — the strict-equality ERROR names the .txt-only member and both files" \
  ".github/workflows/zzzz-m39-only-in-txt.yml is listed in scripts/lint-orphan-consumed-workflows.txt but is NOT an element of LINT_ORPHAN_BATTERY_PATHS"
}

run_M40() {
EXPECTED_ASSERTIONS=2   # declared floor — aggregated per-row at .rc replay; a hollowed row FATALs
row M40 "completeness arm: the derivation narrowed to empty is a named vacuity ERROR"
new_sandbox m40
# Narrow the glob to a directory that does not exist — nullglob leaves an empty operand list,
# the derivation writes an empty live set, and only the floor separates that from a clean pass.
mutate_or_die "$SB/scripts/lint-orphan-test-suites.sh" \
  '_consumed_workflows=( "$WORKFLOW_DIR"/*.yml "$WORKFLOW_DIR"/*.yaml )' \
  '_consumed_workflows=( "$WORKFLOW_DIR"/zzz-no-such-dir/*.yml )'
run_lint "$SB"; rc=$?
assert_red "M40" "$rc"
assert_has "M40 — the vacuity floor names the narrowed derivation" \
  "enumerated 0 workflow(s) naming .test.sh, below the tripwire of 20"
}

# --- Row dispatch: bounded-parallel -----------------------------------------------------------
# Every row builds its own sandbox from PRISTINE (read-only once the harness is built) and
# asserts against its own .lint-out — the matrix is order-free by construction. Serial cost was
# ~28 min on CI and put the test-scripts (3/3) leg over its 60-minute ceiling twice (#8322);
# a bounded pool divides the wall time by the pool width. SOLEUR_ORPHAN_MUT_JOBS overrides it.
#
# Mechanics, and the three traps they dodge:
#   * workers are SUBSHELLS — bash subshells inherit the parent's EXIT trap, and ours rm -rf's
#     $TMP, so the first worker to finish would delete every sibling's sandbox mid-row. Each
#     worker clears the trap before anything else.
#   * harness_die inside a worker kills only that subshell. The parent detects the missing
#     counters file after the pool drains, replays the row's captured log (which carries the
#     FATAL line), then dies the same death — the verdict stays "broken harness", never a
#     phantom pass or a phantom kill.
#   * PASS/FAIL/ROWS live in the worker's subshell; each row writes its counters
#     to $TMP/rows/<id>.rc (PASS FAIL DECLARED ELAPSED) and the parent aggregates them during
#     the ordered replay below, so the floors and the summary see exactly the serial numbers.
ROW_IDS="C0 M1 M2 M3 M4 M5 M6 M7 M8 M9 M10 M11 M12 M13 M14 M15 M16 M17 M18 M19 M20 M21 M22 M23 M24 M25 M26 M27 M28 M29 M30 M31 M32 M33 M34 M35 M36 M37 M38 M39 M40"
JOBS="${SOLEUR_ORPHAN_MUT_JOBS:-8}"
# JOBS feeds arithmetic in the pool gate — an unsettable-to-0 or non-numeric value would spin
# the `running >= JOBS` wait forever, and the arithmetic context must never see a non-digit
# string (same discipline as SCRIPTS_SHARD's validator in test-all.sh).
if [[ ! "$JOBS" =~ ^[0123456789]{1,3}$ ]] || (( 10#$JOBS < 1 )); then
  echo "ERROR: SOLEUR_ORPHAN_MUT_JOBS must be a positive integer (got '$JOBS')" >&2
  exit 2
fi
# Parity: every run_M<ordinal> FUNCTION defined in this file must be listed in ROW_IDS, and
# vice versa — _site_seq counts list entries, so a defined-but-unlisted row would be a green
# battery that never runs its mutation.
_defined="$(grep -oE '^run_M[0123456789]+' "$0" | sed 's/^run_//' | sort -t M -k2 -n | tr '\n' ' ')"
_listed="$(echo "$ROW_IDS" | tr ' ' '\n' | grep -E '^M' | tr '\n' ' ')"
if [[ "${_defined% }" != "${_listed% }" ]]; then
  echo "FATAL(harness): run_M* function definitions [${_defined% }] do not match ROW_IDS M-entries [${_listed% }] — a defined-but-undispatched row is a mutation that runs nowhere" >&2
  exit 2
fi
mkdir -p "$TMP/rows" || harness_die "row-dispatch mkdir"
# EXEC_IDS is the dispatched set, recorded PARENT-SIDE (worker subshells cannot tick parent
# state) at the moment each worker spawns. Replay and aggregation iterate it — never
# re-derived, because `in_range` is stateful (a second pass doubles _site_seq) and a substring
# membership test is wrong (M1 is a prefix of M10..M35). C0 dispatches ahead of the range
# gate: it is the unconditional control, not a gated site. `in_range` stays a standalone
# statement — as the left operand of `&&` before `&`, bash binds the AND-list into the
# backgrounded subshell and the parent's counters would read zero.
EXEC_IDS=()
for _id in $ROW_IDS; do
  if [[ "$_id" != "C0" ]]; then
    in_range "${_id#M}" || continue
  fi
  EXEC_IDS+=("$_id")
  while (( $(jobs -rp | wc -l) >= JOBS )); do sleep 0.2; done
  (
    trap - EXIT
    PASS=0; FAIL=0; EXPECTED_ASSERTIONS=
    _t0=$SECONDS
    "run_${_id}"
    # fields: PASS FAIL DECLARED_ASSERTIONS ELAPSED_S. An unset declared field must not
    # collapse — an empty middle field would shift ELAPSED into _d's slot and report the
    # WRONG failure ("hollowed" instead of "undeclared"). UNSET is non-numeric, so the
    # aggregation's numeric check FATALs with the true reason.
    echo "$PASS $FAIL ${EXPECTED_ASSERTIONS:-UNSET} $((SECONDS - _t0))" > "$TMP/rows/$_id.rc"
  ) > "$TMP/rows/$_id.log" 2>&1 &
done
wait

# Two passes, not one: replay EVERY dispatched log first so a dead row cannot hide the logs of
# the rows after it, then aggregate — where a missing counters file dies as a broken harness.
for _id in "${EXEC_IDS[@]}"; do cat "$TMP/rows/$_id.log"; done

# Directory-side audit BEFORE aggregation: the executed-set loops cannot see a rogue .rc — a
# worker that wrote counters for an undispatched id (a range-gate leak) is invisible to them.
# Membership, not a count check: every .rc must belong to a dispatched id — a count-equal
# swap still dies here on the rogue name, and a missing dispatched file dies at the per-row
# harness_die below.
_rc_files=( "$TMP/rows/"*.rc )
if [[ -e "${_rc_files[0]}" ]]; then
  for _f in "${_rc_files[@]}"; do
    _rc_id="${_f##*/}"; _rc_id="${_rc_id%.rc}"
    _known=0
    for _e in "${EXEC_IDS[@]}"; do [[ "$_e" == "$_rc_id" ]] && { _known=1; break; }; done
    (( _known == 1 )) || harness_die "a counters file exists for undispatched row ${_rc_id} — the range gate leaked"
  done
else
  (( ${#EXEC_IDS[@]} == 0 )) || harness_die "dispatched ${#EXEC_IDS[@]} rows but $TMP/rows is empty — every worker died before writing counters"
fi

WORKER_ASSERTS=0
for _id in "${EXEC_IDS[@]}"; do
  if [[ ! -f "$TMP/rows/$_id.rc" ]]; then
    harness_die "row $_id's worker exited without writing counters — its log above carries the FATAL line; the verdict is a broken harness, not a mutation result"
  fi
  read -r _p _f _d _t < "$TMP/rows/$_id.rc"
  # _p/_f/_d all enter arithmetic below — every field must be digits-only before any (( ))
  # sees it (an unvalidated numeric field is an arithmetic-evaluation surface).
  if [[ ! "$_p" =~ ^[0123456789]+$ || ! "$_f" =~ ^[0123456789]+$ ]]; then
    harness_die "row $_id wrote non-numeric counters ('$_p $_f') — the .rc contract is four whitespace-separated fields"
  fi
  if [[ ! "${_d:-}" =~ ^[0123456789]+$ ]]; then
    echo "FATAL: row $_id wrote no declared assertion count (3rd .rc field) — a row without an expectation is a floor this battery refuses to estimate" >&2
    exit 2
  fi
  if (( _d < 1 )); then
    echo "FATAL: row $_id declared a ZERO assertion floor — under-declaring is the silent direction; every mutation row must assert something" >&2
    exit 2
  fi
  if (( _p + _f < _d )); then
    echo "FATAL: row $_id ran $((_p + _f)) assertions, expected >= ${_d} — the row was hollowed out; an over-delivering sibling cannot subsidize it" >&2
    exit 2
  fi
  echo "    row $_id: $((_p + _f))/${_d} assertions, ${_t:-?}s"
  PASS=$((PASS + _p)); FAIL=$((FAIL + _f)); ROWS=$((ROWS + 1))
  WORKER_ASSERTS=$((WORKER_ASSERTS + _p + _f))
done

# --- R1: the linter must not inherit the caller's TEST_GROUP ------------------------------
#
# WHY THIS IS A ROW AND NOT A COMMENT. The linter's fail-closed path for an unanswered
# `--print-suite-globs` is "the flag reads as an unknown TEST_GROUP, so the runner exits 2".
# That holds ONLY when TEST_GROUP is unset. This suite runs as a registered suite inside
# `test-all.sh`; whenever the caller exported `TEST_GROUP=<shard>` the child inherits a VALID group, never
# reaches the unknown-group branch, and runs the whole shard instead. The shard contains this
# suite. It mutates and re-invokes. Unbounded recursion. (Since #11939 the runner drops the
# export attribute of TEST_GROUP, so a runner-spawned copy no longer inherits it; the scrub stays as defence for
# direct runs and for callers that export it, which is what this row pins.)
#
# Measured 2026-08-13: TEST_GROUP unset -> 65 passed in 10 s; TEST_GROUP=scripts -> still running
# at 120 s with three nested copies alive. It reproduced under a caller that exported the group (the
# monitor's step env) and in the documented local exit gate, and it did NOT reproduce standalone — which is precisely
# why a green run of this very suite could not see it.
#
# Asserted structurally, on the invocation construct rather than a bare token: a comment
# mentioning TEST_GROUP must not satisfy it. cq-assert-anchor-not-bare-token.
_r1_line=$(grep -nE '^[[:space:]]*env -u TEST_GROUP .*bash "\$RUNNER" --print-suite-globs' \
             "$REPO_ROOT/scripts/lint-orphan-test-suites.sh" || true)
if [[ -n "$_r1_line" ]]; then
  pass "R1 — the runner query clears TEST_GROUP (no shard inheritance, no recursion)"
else
  fail "R1 — scripts/lint-orphan-test-suites.sh queries the runner WITHOUT 'env -u TEST_GROUP'. Whenever the caller exported TEST_GROUP the child inherits a valid shard name, the unknown-group fail-closed branch is unreachable, and an unanswered --print-suite-globs runs the whole shard recursively."
fi
ROWS=$(( ROWS + 1 ))

# R1b (#7902) — the SAME invocation must also clear SCRIPTS_SHARD.
#
# A SEPARATE row, not a widened R1 pattern, and that is deliberate. R1's regex is
# `env -u TEST_GROUP .*bash "$RUNNER"`, whose `.*` already matches the `-u SCRIPTS_SHARD`
# spelling — so R1 goes green either way and pins nothing about the new clear. Asserting it
# here is what makes removing `-u SCRIPTS_SHARD` red something.
#
# Anchored on the `-u SCRIPTS_SHARD` construct inside the runner-query line itself, not on a
# bare `SCRIPTS_SHARD` token that this file's own prose also contains.
_r1b_line=$(grep -nE '^[[:space:]]*env( -u [A-Z_]+)* -u SCRIPTS_SHARD( -u [A-Z_]+)* .*bash "\$RUNNER" --print-suite-globs' \
              "$REPO_ROOT/scripts/lint-orphan-test-suites.sh" || true)
if [[ -n "$_r1b_line" ]]; then
  pass "R1b — the runner query also clears SCRIPTS_SHARD (#7902 matrix legs export it job-wide)"
else
  fail "R1b — scripts/lint-orphan-test-suites.sh queries the runner WITHOUT 'env -u SCRIPTS_SHARD'. CI sets SCRIPTS_SHARD=k/N as a job-level env on the sharded scripts leg, so this linter and its runner invocation both inherit it; the fail-closed guarantee must not depend on where the runner happens to place its shard-validation block."
fi
ROWS=$(( ROWS + 1 ))

# R2 (#9441) — a slash-less declared DIRECTORY is a static RED. Since #9441
# declared/consumed edges mint through _affected_add_declared_edge (no `-e`
# filter), the declared SPELLING is the only thing carrying dir-ness to a
# deleted subject: `scripts/` mints `^scripts/` on the deleting diff, `scripts`
# mints `^scripts` — an exact line a diff can never produce. `_tracked_member`
# cannot see it (its dir-prefix arm passes on any tracked member beneath).
#
# A UNIT ROW, deliberately not an M row: it mutates DECLARATIONS in the
# sandbox's edge-index copy, never the SUT — the mutation matrix is for
# breaking the linter, and DECLARED_TOTAL plus the two registered --rows
# ranges would have to re-tile for a fixture this small. `scripts` is a real
# directory in PRISTINE (materialise() -d branch + the copied real inputs).
new_sandbox r2
python3 - "$SB/scripts/lib/test-affected-paths.sh" <<'PY' || harness_die "R2 fixture edit did not land"
import sys
p = sys.argv[1]; s = open(p).read()
anchor = 'AFFECTED_SCRIPTS_GUARD_VACUITY_FLOOR_PATHS=(\n'
assert s.count(anchor) == 1, s.count(anchor)
i = s.index(anchor) + len(anchor)
s = s[:i] + '  "scripts"\n' + s[i:]
open(p, 'w').write(s)
PY
run_lint "$SB"; rc=$?
assert_red "R2" "$rc"
assert_has "R2 — the slash-less-directory arm names the entry" \
  "AFFECTED_SCRIPTS_GUARD_VACUITY_FLOOR_PATHS declares 'scripts', an existing directory written without a trailing '/'"
assert_lacks "R2 — the correctly-slashed twin stays unflagged" \
  "declares 'scripts/'"
ROWS=$(( ROWS + 1 ))


# POSITIVE CONTROL on the dispatch. Measured at review: rewriting `fail()` to increment PASS
# left this suite fully green (rc 0) while a real regression was live in the SUT. Every
# assertion here is observed THROUGH these two helpers, so nothing above can see them go
# silent -- and an assertion-count floor cannot either, because a rewritten fail() still
# counts. Ported from run-registered-suites.test.sh, the only suite that already had it.
_ctl_p=$PASS; _ctl_f=$FAIL
pass "positive control: pass() increments the pass counter"
fail "positive control: fail() increments the fail counter (this FAIL line is expected)"
if (( PASS == _ctl_p + 1 && FAIL == _ctl_f + 1 )); then
  PASS=$_ctl_p; FAIL=$_ctl_f
  pass "positive control: pass()/fail() both move their own counters"
else
  PASS=$_ctl_p; FAIL=$((_ctl_f + 1))
  echo "FAIL: positive control -- pass()/fail() do NOT move their counters; every verdict in this file is unreliable" >&2
fi

# FLOORS — equality, not thresholds, so a deleted site can never read as a smaller green.
# _site_seq counts every gated call site (M1..M40): a removed row FATALs here even when the
# range it fell in still produces a green half. (The old MIN_ROWS=18 was a floor over 19 sites
# — deleting R1 or R1b stayed green. Equality removes that slack; conservation below pins the
# unconditional sites.)
echo ""
rows_gate_floor   # shared lib: _site_seq == declared total, EXECUTED == in-range count, >= 1
# Conservation over UNCONDITIONAL sites: ROWS counts C0 + executed gated rows + R1 + R1b + R2. A
# deleted R1/R1b/R2/C0 drops ROWS below EXECUTED+4 — the check that makes removing an
# unconditional row loud.
_UNCONDITIONAL_SITES=4
if (( ROWS != EXECUTED + _UNCONDITIONAL_SITES )); then
  echo "FATAL: ${ROWS} rows ran but EXECUTED+${_UNCONDITIONAL_SITES} = $((EXECUTED + _UNCONDITIONAL_SITES)) — an unconditional site (C0, R1, R1b, R2) was deleted or double-counted." >&2
  exit 2
fi
# Parent-side assertion floor: assertions that live OUTSIDE workers — the enumeration pass,
# the normalisation pass, R1, R1b, and the positive control's net +1 — so a hollowed
# unconditional site cannot hide inside the workers' sum. (Worker assertions are floored
# per-row at aggregation: each row's actual >= its declared count.)
MIN_PARENT_ASSERTIONS=5
if (( PASS + FAIL - WORKER_ASSERTS < MIN_PARENT_ASSERTIONS )); then
  echo "FATAL: only $((PASS + FAIL - WORKER_ASSERTS)) unconditional assertions ran, expected >= ${MIN_PARENT_ASSERTIONS} — an unconditional site (harness enumeration/normalise, R1, R1b, positive control) was hollowed or deleted." >&2
  exit 2
fi

echo "lint-orphan-test-suites.test.sh: ${ROWS} rows (${EXECUTED} gated of ${DECLARED_TOTAL}), $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]] || exit 1
