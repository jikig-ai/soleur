#!/usr/bin/env bash
#
# MUTATION BATTERY for Guard 1 (#7902 AC12).
#
# Guard 1 (plugins/soleur/test/scripts-shard-totality.test.sh) asserts that every scripts-group
# registration is assigned to exactly one matrix leg. A guard that cannot be driven RED is
# vacuous, so this battery breaks the partition across forty-two gated row sites
# (DECLARED_TOTAL below; several sites also carry independently scored approval-matrix
# extra mutations) and requires the guard to notice each one.
#
# HOW THIS BATTERY AVOIDS THE FAILURES ITS OWN CLASS IS KNOWN FOR:
#
#   * It restores from a PRISTINE COPY taken before row 1, never `git checkout`. A battery that
#     restores to HEAD reverts an UNCOMMITTED fix and then scores the defect against itself.
#   * It runs the UNMUTATED CONTROL FIRST. A battery whose control is not green is VOID, not
#     passing, and every row below it is then arbitrary.
#   * It asserts each mutation LANDED (`cmp` against the pristine copy) before reading a
#     verdict. A mutation that did not land reports the BASELINE, which is indistinguishable
#     from a survivor.
#   * It anchors on exact unique strings and refuses an ambiguous anchor, rather than a
#     file-wide `sed`. scripts/test-all.sh is ~4700 lines with ~200 near-identical run_suite
#     lines, so an unanchored substitution silently rewrites a different registration and the
#     guard then reports a baseline that looks like a pass.
#   * It restores and RE-VERIFIES after every row, and fails loudly if a restore did not take.
#
# DELIBERATELY NOT NAMED `*.test.sh`, and that is a correctness constraint, not a style choice.
# `plugins/soleur/test/*.test.sh` is glob-discovered into the scripts group, so under that name
# this battery would be registered as a suite and run INSIDE a `scripts/test-all.sh` run — while
# mutating `scripts/test-all.sh` itself. Bash reads a script incrementally by byte offset, so an
# in-place edit can change what the ALREADY-RUNNING parent goes on to execute, and the resulting
# failures look like plausible test results rather than corruption. The repo's other mutation
# batteries (`tests/scripts/registry-gate-mutation-battery`,
# `scripts/cf-tunnel-liveness-gate-mutations`) drop the suffix for the same family of reasons.
#
# It runs instead from its own dedicated `shard-totality-mutations` job in ci.yml, whose checkout
# is exclusive to it. That job is also what satisfies AC14 unambiguously: a NON-SHARDED job that
# drives the enumerate mode K times and can therefore observe a cross-leg union.
#
# set -u, not -e: accumulate-then-exit.
# repo-write-boundary-sandbox: not-needed
#
# This battery relocates scripts/test-all.sh (it snapshots the pristine runner and restores it
# around each mutation), which is what makes scripts/lib/repo-write-boundary.test.sh enumerate it.
# It does NOT need the boundary lib, because it never drives the runner down a path that can write
# to the repo: every invocation goes through Guard 1, which calls `test-all.sh --enumerate`, and
# that mode returns at the enumerate terminator BEFORE the repo-write-boundary epilogue and starts
# no suite at all. The only writes this file performs are its own `cp` snapshot/restore of the
# mutation targets and `erow`'s short-lived inert fixtures (created, read once by the guard,
# deleted in-row, and swept by the EXIT trap) — all reversed on every exit path and made
# visible by the dirty-tree refusal at the top.
#
# If a future row ever runs the runner in EXECUTING mode, this declaration is wrong: copy
# scripts/lib/repo-write-boundary.sh into the sandbox instead of carrying this marker.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
RUNNER="$REPO_ROOT/scripts/test-all.sh"
GUARD="$REPO_ROOT/plugins/soleur/test/scripts-shard-totality.test.sh"
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"
MONITOR_YML="$REPO_ROOT/.github/workflows/main-health-monitor.yml"
APPROVAL_BATTERY="$REPO_ROOT/apps/web-platform/test/approval-guard1-mutation.test.sh"

PASS=0
FAIL=0
pass() { PASS=$(( PASS + 1 )); echo "  PASS: $1"; }
fail() { FAIL=$(( FAIL + 1 )); echo "  FAIL: $1"; }

# --- --rows A-B: CI splits this battery across matrix legs ------------------------------------
#
# ci.yml runs this file three times, once per third of the declared row space,
# because the serial battery is the longest job in the workflow. `--rows A-B`
# selects the inclusive range of DECLARED row sites this invocation executes;
# unset means all. The shared preamble/gate lives in scripts/lib/rows-range.sh —
# rows_parse_args refuses a repeated/malformed/unknown/out-of-bounds flag and
# in_range sequences every row site through _site_seq/EXECUTED.
# The CONTROL row and instrument self-test are unconditional — they are not
# numbered row sites and run in every leg.
#
# DECLARED_TOTAL is a CONSTANT, pinned here and asserted against the counted row
# sites at the bottom: a row added without bumping it reds the battery everywhere,
# which is what keeps the per-leg floors honest (each leg must see the full
# declared space, not just the sites inside its own range).
DECLARED_TOTAL=42
ROWS_UNIT=rows
# shellcheck source=scripts/lib/rows-range.sh
source "$REPO_ROOT/scripts/lib/rows-range.sh"
rows_parse_args "$@"

WORK="$(mktemp -d -t shard-mut.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
[[ "$WORK" == /* ]] || { echo "FATAL: WORK is not absolute (TMPDIR was relative?): $WORK" >&2; exit 2; }

PRISTINE_RUNNER="$WORK/test-all.sh.pristine"
PRISTINE_GUARD="$WORK/guard.pristine"
PRISTINE_CI="$WORK/ci.yml.pristine"
PRISTINE_MONITOR="$WORK/main-health-monitor.yml.pristine"
PRISTINE_APPROVAL="$WORK/approval-guard1-mutation.test.sh.pristine"
PRISTINE_TSV="$WORK/suite-shard-legs.tsv.pristine"
PRISTINE_ORPHAN="$WORK/lint-orphan.pristine"
cp "$RUNNER" "$PRISTINE_RUNNER" || { echo "FATAL: pristine copy failed" >&2; exit 2; }
cp "$GUARD"  "$PRISTINE_GUARD"  || { echo "FATAL: pristine copy failed" >&2; exit 2; }
cp "$CI_YML" "$PRISTINE_CI"     || { echo "FATAL: pristine copy failed" >&2; exit 2; }
cp "$MONITOR_YML" "$PRISTINE_MONITOR" || { echo "FATAL: pristine copy failed" >&2; exit 2; }
cp "$APPROVAL_BATTERY" "$PRISTINE_APPROVAL" || { echo "FATAL: pristine copy failed" >&2; exit 2; }
cp "$REPO_ROOT/scripts/suite-shard-legs.tsv" "$PRISTINE_TSV" \
  || { echo "FATAL: pristine copy failed" >&2; exit 2; }
cp "$REPO_ROOT/scripts/lint-orphan-test-suites.test.sh" "$PRISTINE_ORPHAN" \
  || { echo "FATAL: pristine copy failed" >&2; exit 2; }

restore_all() {
  cp "$PRISTINE_RUNNER" "$RUNNER"
  cp "$PRISTINE_GUARD"  "$GUARD"
  cp "$PRISTINE_CI"     "$CI_YML"
  cp "$PRISTINE_MONITOR" "$MONITOR_YML"
  cp "$PRISTINE_APPROVAL" "$APPROVAL_BATTERY"
  cp "$PRISTINE_TSV"  "$REPO_ROOT/scripts/suite-shard-legs.tsv"
  cp "$PRISTINE_ORPHAN" "$REPO_ROOT/scripts/lint-orphan-test-suites.test.sh"
}
# Restore on ANY exit path, including an abort mid-row. Leaving a mutated runner on disk would
# poison every later suite in the same run. EPHEMERAL_FILES are census-tree fixtures an
# `erow` may not have removed before an abort — the next run's census would report a
# leftover as an unregistered declarer, so the trap sweeps them (a leak is loud, never
# silent, and the trap is what keeps it absent).
# Single-line form is load-bearing: the trap-ownership census predicate is
# LINE-scoped (TRAP_EXIT), so a multi-line `trap '…' EXIT` reads as UNTRAPPED
# and the file stays a class-b member despite owning its allocations (#10017).
trap 'restore_all; for _f in "${EPHEMERAL_FILES[@]:-}"; do [[ -n "$_f" ]] && rm -f "$_f" && rmdir "$(dirname "$_f")" 2>/dev/null; done; rm -rf "$WORK"' EXIT

# REFUSE TO RUN ON A DIRTY TARGET (#7902 review). This battery mutates tracked files in place and
# restores them from a pristine copy taken at ITS start — so a concurrent edit to any target is
# silently REVERTED when it exits, with no error and no diff. That is not hypothetical: it ate a
# set of guard fixtures during this PR's own review, and the loss is invisible until something
# downstream reports a stale row count.
#
# In CI the checkout is exclusive and clean, so this never fires. Locally it is the difference
# between a safe run and silent data loss. Override deliberately with SHARD_BATTERY_ALLOW_DIRTY=1
# if you are certain the pending changes are yours and disposable.
if [[ "${SHARD_BATTERY_ALLOW_DIRTY:-}" != "1" ]]; then
  _dirty=$(cd "$REPO_ROOT" && git status --porcelain -- \
    scripts/test-all.sh \
    .github/workflows/ci.yml \
    .github/workflows/main-health-monitor.yml \
    apps/web-platform/test/approval-guard1-mutation.test.sh \
    plugins/soleur/test/scripts-shard-totality.test.sh \
    scripts/suite-shard-legs.tsv \
    scripts/lint-orphan-test-suites.test.sh 2>/dev/null || true)
  if [[ -n "${_dirty//[[:space:]]/}" ]]; then
    echo "REFUSING: this battery mutates and then RESTORES its targets, which would discard the" >&2
    echo "          uncommitted changes below. Commit or stash them first, or set" >&2
    echo "          SHARD_BATTERY_ALLOW_DIRTY=1 if they are disposable." >&2
    printf '%s\n' "$_dirty" >&2
    exit 2
  fi
fi

echo "=== Guard 1 mutation battery (#7902 AC12) ==="

# --- Instrument self-test (ADR-193) ---------------------------------------------------------
_p0=$PASS; _f0=$FAIL
pass "instrument self-test (expected)"
fail "instrument self-test (expected — subtracted)"
if (( PASS != _p0 + 1 || FAIL != _f0 + 1 )); then
  echo "FATAL: instrument self-test did not move both counters." >&2
  exit 2
fi
PASS=$_p0; FAIL=$_f0
echo "  (instrument self-test OK — both counters move; counters reset)"

# --- Mechanics -------------------------------------------------------------------------------

# Apply one exact-anchor substitution to a file. Refuses a missing or ambiguous anchor, and
# refuses a substitution that did not change the file.
mutate() {
  local file="$1" old="$2" new="$3"
  python3 - "$file" "$old" "$new" <<'PY'
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(path).read()
n = s.count(old)
if n == 0:
    sys.stderr.write("ANCHOR MISSING\n"); sys.exit(3)
if n > 1:
    sys.stderr.write("ANCHOR AMBIGUOUS (%d occurrences)\n" % n); sys.exit(4)
open(path, "w").write(s.replace(old, new, 1))
PY
}

# A `git` that reports an EMPTY diff, and delegates everything else to the real one.
#
# WHY THIS EXISTS, and why `env -u CI` alone was not enough. `skip_suite` is reached only when the
# relevance gate DECLINES a suite, and `_diff_touches` declines only when the ambient
# `origin/main...HEAD` diff misses that suite's paths. So the row's reachability depends on the
# BRANCH THE BATTERY HAPPENS TO RUN ON: on a branch whose diff touches `apps/web-platform/infra/`
# every relevance-gated suite is RELEVANT, no decline occurs, `skip_suite` is never invoked, and
# ROW7 edits a function nobody calls — SURVIVOR. Measured on #6894: 13/13 on a detached origin/main
# worktree, 12/13 on the feature branch, failing on ROW7 alone. That is the same signature the
# `env -u CI` note below records, one cause further out: there the unreachability came from the
# environment, here from the diff.
#
# Neutralising the diff (rather than adding a force-decline seam to the production runner) keeps
# the fix inside the harness and makes every row score against the same population on every branch.
# Only `diff` is intercepted; `rev-parse`, `ls-files` and the rest reach the real git, so the
# guard's own enumeration is untouched.
GIT_STUB_DIR="$WORK/bin"
mkdir -p "$GIT_STUB_DIR" || { echo "FATAL: could not create the git-stub dir" >&2; exit 2; }
REAL_GIT="$(command -v git)" || { echo "FATAL: git not found" >&2; exit 2; }
# %q-escape before interpolating into the generated script — a quote-bearing
# path under a hostile PATH would otherwise break the stub's exec line.
printf -v _real_git_q '%q' "$REAL_GIT" || { echo "FATAL: git path escape failed" >&2; exit 2; }
cat > "$GIT_STUB_DIR/git" <<EOF
#!/usr/bin/env bash
# Find the SUBCOMMAND: skip global options, and note that \`-c\` and \`-C\` each consume the NEXT
# argument. A first version treated every option as valueless, so \`git -c core.quotePath=false diff\`
# stopped at the config VALUE and never saw \`diff\` — the stub's own precondition caught it.
args=("\$@")
i=0
while (( i < \${#args[@]} )); do
  case "\${args[i]}" in
    -c|-C|--git-dir|--work-tree|--namespace|--exec-path) i=\$(( i + 2 )) ;;
    -*) i=\$(( i + 1 )) ;;
    diff) exit 0 ;;
    *) break ;;
  esac
done
exec $_real_git_q "\$@"
EOF
chmod +x "$GIT_STUB_DIR/git" || { echo "FATAL: chmod on the git stub failed" >&2; exit 2; }
# The stub must be BOTH inert for non-diff verbs and silent for diff, or the guard it wraps is
# measuring the stub rather than the runner. Checked here, before any row runs.
"$GIT_STUB_DIR/git" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || { echo "FATAL: git stub broke a non-diff verb (rev-parse)" >&2; exit 2; }
"$GIT_STUB_DIR/git" -C "$REPO_ROOT" ls-files --cached >/dev/null 2>&1 \
  || { echo "FATAL: git stub broke a non-diff verb (ls-files — the guard's census enumeration rides this path)" >&2; exit 2; }
[[ -z "$("$GIT_STUB_DIR/git" -c core.quotePath=false diff --name-only origin/main...HEAD 2>/dev/null)" ]] \
  || { echo "FATAL: git stub did not blank the diff it exists to blank" >&2; exit 2; }

# Run the guard and report its exit code. The guard is the SUT here.
guard_rc() {
  # `env -u CI` IS LOAD-BEARING (#7902 review round 2, found by CI itself).
  #
  # Under CI the relevance gate's bypass is an UNCONDITIONAL early return, so a decline is
  # unreachable and `skip_suite` is never invoked — the runner takes the `run_suite` arm at every
  # relevance-gated site. ROW7's mutation removes the shard filter from `skip_suite`, so in that
  # environment it edits a function nobody calls: the guard stays GREEN and the row reports
  # SURVIVOR. Measured — the battery was 13/13 locally and 12/13 on the runner, failing on ROW7
  # alone, which is the signature of a fixture that cannot reach the code it mutates.
  #
  # Clearing CI here makes declines reachable, so both registration arms are exercised and every
  # row scores against the richer population. It does not weaken the other rows: they mutate the
  # partition itself, which is arm-independent.
  env -u CI PATH="$GIT_STUB_DIR:$PATH" bash "$GUARD" > "$WORK/guard_out" 2>&1
  echo $?
}

# Shared verdict scoring for row()/erow()/frow()/hfrow(): want is RED|GREEN,
# want_sig (optional) is a fixed string the guard's output MUST contain for a RED
# verdict to count — it binds the verdict to the named arm, so a red raised by an
# unrelated arm (or an incidental second failure) can never satisfy the row.
_score_row_rc() {
  local id="$1" rc="$2" want="$3" desc="$4" want_sig="${5:-}"
  if [[ "$want" == "RED" ]]; then
    if (( rc != 0 )); then
      if [[ -n "$want_sig" ]] && ! grep -qF "$want_sig" "$WORK/guard_out"; then
        fail "$id — guard went RED but NOT via the named arm ('$want_sig' absent from guard output): $(tail -3 "$WORK/guard_out" | tr '\n' ' ')"
      else
        pass "$id — guard went RED as required ($desc)"
      fi
    else
      fail "$id — SURVIVOR: guard stayed GREEN under '$desc'. Either the fixtures do not exercise the property, or the mutant is equivalent — decide which; do not leave it unlabelled."
    fi
  else
    if (( rc == 0 )); then
      pass "$id — guard stayed GREEN as required ($desc)"
    else
      fail "$id — guard went RED on a must-PASS input ($desc); it is over-tight: $(tail -3 "$WORK/guard_out" | tr '\n' ' ')"
    fi
  fi
}

# One mutation row, end to end: apply -> assert landed -> read verdict -> restore -> re-verify.
# Optional 7th arg `want_sig`: a fixed string the guard's output MUST contain for a RED
# verdict to count — binds the verdict to the named arm, so a red raised by an unrelated
# arm (or an incidental second failure) can never satisfy the row.
row() {
  local id="$1" file="$2" old="$3" new="$4" want="$5" desc="$6" want_sig="${7:-}"
  local pristine
  case "$file" in
    "$RUNNER") pristine="$PRISTINE_RUNNER" ;;
    "$GUARD")  pristine="$PRISTINE_GUARD" ;;
    "$CI_YML") pristine="$PRISTINE_CI" ;;
    "$MONITOR_YML") pristine="$PRISTINE_MONITOR" ;;
    "$APPROVAL_BATTERY") pristine="$PRISTINE_APPROVAL" ;;
    "$REPO_ROOT/scripts/suite-shard-legs.tsv") pristine="$PRISTINE_TSV" ;;
    "$REPO_ROOT/scripts/lint-orphan-test-suites.test.sh") pristine="$PRISTINE_ORPHAN" ;;
    *) fail "$id — unknown file $file"; return ;;
  esac

  if ! mutate "$file" "$old" "$new" 2>"$WORK/muterr"; then
    fail "$id — mutation could not be applied: $(cat "$WORK/muterr"). The anchor no longer matches the source, so this row measured NOTHING."
    cp "$pristine" "$file"
    return
  fi
  if cmp -s "$pristine" "$file"; then
    fail "$id — mutation DID NOT LAND (file byte-identical to pristine). A verdict read now would be the baseline, not the mutant."
    cp "$pristine" "$file"
    return
  fi

  local rc; rc=$(guard_rc)
  cp "$pristine" "$file"
  if ! cmp -s "$pristine" "$file"; then
    echo "FATAL: restore of $file did not take — later rows would score against a mutated tree." >&2
    exit 2
  fi

  _score_row_rc "$id" "$rc" "$want" "$desc" "$want_sig"
}

# A second independently scored mutation inside an already gated row site.
# The ci.yml shard-totality matrix is itself a mutation target of this battery,
# so adding row sites here cannot silently require a workflow re-split as a
# side effect of the guard work: DECLARED_TOTAL stays pinned at 42 unless the
# matrix is deliberately re-split in the same end-to-end change. The approval
# matrix rows below therefore ride existing thematic sites as EXTRA verdicts,
# while remaining one-mutation-at-a-time, restore-verified row() invocations.
# This helper is not a loophole in verdict conservation: it requires row() to
# emit exactly one verdict and then records that verdict in EXTRA_VERDICTS,
# which the EOF accounting adds to the expected total.
EXTRA_VERDICTS=0
extra_row() {
  local _before _after
  _before=$(( PASS + FAIL ))
  row "$@"
  _after=$(( PASS + FAIL ))
  if (( _after != _before + 1 )); then
    printf 'FATAL: extra row %s emitted %d verdict(s), expected exactly one — verdict conservation is broken.\n' "$1" "$(( _after - _before ))" >&2
    exit 2
  fi
  EXTRA_VERDICTS=$(( EXTRA_VERDICTS + 1 ))
}

# An ephemeral-fixture row: writes a file INSIDE the census tree that must never
# be committed (a permanent fixture would red every run — the census reads
# untracked files too), reads the verdict, removes the file, and asserts the
# removal. Every created path lands in EPHEMERAL_FILES so the EXIT trap sweeps
# an abort mid-row (the trap's comment explains why a leak is loud but absent).
# Fixture content is inert by construction — a declaration line or an uncalled
# function body; nothing here is sourced or executed.
EPHEMERAL_FILES=()
erow() {
  local id="$1" relpath="$2" content="$3" want="$4" desc="$5" want_sig="${6:-}"
  local full="$REPO_ROOT/$relpath"
  # Fixture paths stay inside the census tree — no absolute paths, no `..`
  # (mirroring the guard's own rejection on extracted command tokens).
  case "$relpath" in
    /*|*..*) fail "$id — fixture path '$relpath' escapes the repo root (absolute or '..') — erow fixtures stay inside the census tree"; return ;;
  esac
  # Refuse to clobber anything real: printf > would silently truncate a tracked
  # file or a developer's scratch file and rm -f would then delete it — neither
  # the pristine set nor the dirty-check watches fixture paths. `-L` catches a
  # dangling symlink too (it fails -e but printf would follow it).
  if [[ -e "$full" || -L "$full" ]]; then
    fail "$id — fixture path $relpath already exists — refusing to clobber a real file"
    return
  fi
  mkdir -p "$(dirname "$full")" || { fail "$id — could not create fixture dir for $relpath"; return; }
  # Register BEFORE the write: a failed printf can still leave a partial file
  # behind, and the trap sweep covers every path the row ever created.
  EPHEMERAL_FILES+=("$full")
  if ! printf '%s\n' "$content" > "$full"; then
    # Remove NOW as well as on the trap — a leftover fixture sits inside the
    # census tree and would contaminate every guard invocation after this one.
    rm -f "$full"; rmdir "$(dirname "$full")" 2>/dev/null || true
    fail "$id — fixture write failed for $relpath"
    return
  fi

  local rc; rc=$(guard_rc)

  rm -f "$full"
  # rmdir removes the directory ONLY when this row's file was its last occupant —
  # a dir holding real content survives silently.
  rmdir "$(dirname "$full")" 2>/dev/null || true
  if [[ -e "$full" ]]; then
    echo "FATAL: ephemeral fixture $relpath did not remove — it would poison the next run's census." >&2
    exit 2
  fi

  _score_row_rc "$id" "$rc" "$want" "$desc" "$want_sig"
}

# A fixture-manifest row: point SOLEUR_SHARD_MANIFEST at a synthesized manifest for
# exactly one guard invocation. The env prefix on `guard_rc` scopes the override to
# that call — it cannot leak into neighbouring rows. Used for rows whose mutation is
# in the ASSIGNMENT TABLE rather than in tracked source, so no pristine restore is
# needed (the committed manifest is never touched).
frow() {
  local id="$1" fixture="$2" want="$3" desc="$4"
  local rc
  rc=$(SOLEUR_SHARD_MANIFEST="$fixture" guard_rc)
  _score_row_rc "$id" "$rc" "$want" "$desc"
}

# The heavy sibling: same contract through SOLEUR_SHARD_MANIFEST_HEAVY, so the
# heavy group's manifest-mode fallback gets scored the way the light group's is.
# Optional 5th arg `want_sig`: see _score_row_rc.
hfrow() {
  local id="$1" fixture="$2" want="$3" desc="$4" want_sig="${5:-}"
  local rc
  rc=$(SOLEUR_SHARD_MANIFEST_HEAVY="$fixture" guard_rc)
  _score_row_rc "$id" "$rc" "$want" "$desc" "$want_sig"
}

# --- CONTROL: the unmutated tree must be GREEN ----------------------------------------------
#
# Read FIRST. If the control is not green the whole battery is VOID rather than passing, and
# every row below would be scored against a broken baseline.
_control_rc=$(guard_rc)
if (( _control_rc == 0 )); then
  pass "CONTROL — the unmutated tree is GREEN, so every row below scores a real mutation"
else
  echo "FATAL: CONTROL IS RED (exit $_control_rc). This battery is VOID, not failing." >&2
  tail -20 "$WORK/guard_out" >&2
  exit 2
fi

# --- Row 1: off-by-one in the partition -------------------------------------------------------
# Residue class 0 is then matched by no k, so ~1/N of all registrations run on no leg while
# every declared leg reports green.
# `SOLEUR_SHARD_MANIFEST=off` scopes this row (and ROW4 below) to POSITIONAL mode: the
# committed manifest makes the mod-expression dead code under the default path, and a
# mutation nobody executes reports a survivor. The env prefix binds to this `row` call
# alone — it cannot leak into later rows' guard invocations.
in_range && SOLEUR_SHARD_MANIFEST=off row "ROW1" "$RUNNER" \
  '(( (_shard_ordinal - 1) % _SHARD_N != _SHARD_K - 1 ))' \
  '(( (_shard_ordinal - 1) % _SHARD_N != _SHARD_K ))' \
  RED "off-by-one: residue class 0 assigned to no leg"

# --- Row 2: enumerate mode returns nothing ----------------------------------------------------
# A guard reporting "0 checked" and exiting 0 is vacuous; this proves it does not.
in_range && row "ROW2" "$RUNNER" \
  "  printf 'SUITE_REGISTRATION\\t%s\\n' \"\$1\"" \
  "  : # mutated: emit nothing" \
  RED "enumerate mode emits no registrations at all"

# --- Row 3: a registration assigned to no leg -------------------------------------------------
# The reference (static extraction) sees this registration; the runtime never reaches it, so it
# is assigned to no leg. This is the exact shape of a suite that silently stops running.
in_range && row "ROW3" "$RUNNER" \
  '  run_suite "scripts/test-all-runtime-ceiling" bash scripts/test-all-runtime-ceiling.test.sh' \
  '  if false; then
    run_suite "MUTANT_ROW3_UNREACHABLE" bash /dev/null
  fi
  run_suite "scripts/test-all-runtime-ceiling" bash scripts/test-all-runtime-ceiling.test.sh' \
  RED "a registration visible to the reference but reachable by no leg"

# --- Row 4: two legs claim the same label -----------------------------------------------------
# Union is correct; the MULTISET is wrong. A totality-only check passes here.
in_range && SOLEUR_SHARD_MANIFEST=off row "ROW4" "$RUNNER" \
  '  if (( _SHARD_N > 0 )) && (( (_shard_ordinal - 1) % _SHARD_N != _SHARD_K - 1 )); then
    return 1
  fi' \
  '  if false; then
    return 1
  fi' \
  RED "every leg claims every registration (union right, multiset wrong)"

# --- Row 5: ci.yml leg count disagrees with N -------------------------------------------------
# One leg short while the values still say /N: leg N's suites run nowhere and all surviving legs are
# green. A count-based read of the matrix cannot see this.
if in_range; then
  row "ROW5" "$CI_YML" \
    '        shard: ["1/13", "2/13", "3/13", "4/13", "5/13", "6/13", "7/13", "8/13", "9/13", "10/13", "11/13", "12/13", "13/13"]' \
    '        shard: ["1/13", "2/13", "3/13", "4/13", "5/13", "6/13", "7/13", "8/13", "9/13", "10/13", "11/13", "12/13"]' \
    RED "ci.yml declares 12 legs while the partition computes mod 13"
  # Approval declared-total drift is the same class one matrix over: bump the
  # battery's declaration without re-splitting its three CI arms, leaving row
  # 375 assigned nowhere. The battery file is restored before the next mutation.
  extra_row "ROWS-APPROVAL-DECL-DRIFT" "$APPROVAL_BATTERY" \
    'DECLARED_TOTAL=571' \
    'DECLARED_TOTAL=375' \
    RED "approval DECLARED_TOTAL drifts without a rows-matrix re-split" \
    'approval rows entries do not tile'
  # The TAIL gap, the opposite direction (escalated review of #13848, test-design F3): a battery row added without
  # growing the last arm. The overshoot row above and the gap rows below never reach the tile check's tail branch,
  # so this row pins that branch by its own words.
  extra_row "ROWS-APPROVAL-TAIL-GAP" "$APPROVAL_BATTERY" \
    'DECLARED_TOTAL=571' \
    'DECLARED_TOTAL=572' \
    RED "approval DECLARED_TOTAL grows past the last arm" \
    'execute in no leg'
fi

# --- Row 5b: the HEAVY job's leg count disagrees with N ----------------------------------------
# Same defect shape one job down: the test-scripts-heavy matrix is its own literal, and the
# scripts-group mutation above cannot reach it. The anchor carries the comment line below the
# matrix because `test-webplat` declares the same two values: the shard line alone matches twice.
in_range && row "ROW5B" "$CI_YML" \
  '        shard: ["1/2", "2/2"]
    # Same silent-bound reasoning as test-scripts' \
  '        shard: ["1/2"]
    # Same silent-bound reasoning as test-scripts' \
  RED "the heavy job declares 1 leg while its partition computes mod 2"

# --- Row 5c: a heavy registration re-gated to the light group -----------------------------------
# Moving the want_* gate back puts the heavy suites under `scripts`: the heavy reference set is
# then EMPTY, and a guard that cannot see that is guarding nothing. This is also the coverage-
# loss shape: the heavy suites leaving their dedicated job while `test` stays green.
in_range && row "ROW5C" "$RUNNER" \
  'if want_scripts_heavy; then
  # The mutation battery for the registry-pull-path-health and registry-replace-preflight suites.' \
  'if want_scripts; then
  # The mutation battery for the registry-pull-path-health and registry-replace-preflight suites.' \
  RED "the heavy group is emptied by a re-gate (reference extraction must notice)"

# --- Row 5d: the heavy matrix->env wire ---------------------------------------------------------
# The declared leg VALUES are not what the leg RECEIVES; only the interpolation inside the
# test-scripts-heavy job block carries k/N. Replacing it with a literal leaves every declared
# value untouched while all heavy legs run leg 1's suite.
if in_range; then
  row "ROW5D" "$CI_YML" \
    '# (`bash scripts/test-all.sh scripts-heavy`), the shard through the env.
      SCRIPTS_SHARD: ${{ matrix.shard }}' \
    '# (`bash scripts/test-all.sh scripts-heavy`), the shard through the env.
      SCRIPTS_SHARD: "1/2"' \
    RED "the heavy job's SCRIPTS_SHARD binding is a literal, not the matrix interpolation"
  # Same declared-vs-received class at the approval rows wire: a literal env
  # makes every approval arm execute the same slice while the matrix still
  # displays three distinct rows values.
  extra_row "ROWS-APPROVAL-WIRE-LITERAL" "$CI_YML" \
    '          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          MATRIX_BATTERY: ${{ matrix.battery }}
          MATRIX_ROWS: ${{ matrix.rows }}' \
    '          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          MATRIX_BATTERY: ${{ matrix.battery }}
          MATRIX_ROWS: "1-202"' \
    RED "approval MATRIX_ROWS is a literal shared range rather than the matrix interpolation" \
    'approval invocation wiring is invalid'
  # The pre-skip validation step is the only copy of the matrix-shape guard
  # that runs on a markdown-only PR. Deleting it must red the structural guard
  # even though the run step keeps a defense-in-depth copy of the same checks.
  extra_row "ROWS-APPROVAL-VALIDATE-STEP-DROPPED" "$CI_YML" \
    '      - name: Validate mutation matrix shape
        env:
          MATRIX_BATTERY: ${{ matrix.battery }}
          MATRIX_ROWS: ${{ matrix.rows }}
        run: |
          set -euo pipefail
          if [ "$MATRIX_BATTERY" = approval-guard1-mutation ] && [ -z "$MATRIX_ROWS" ]; then
            echo "::error::approval-guard1-mutation matrix child carries no --rows arm; refusing an unflagged authoritative battery"
            exit 2
          fi
          if [ "$MATRIX_BATTERY" != approval-guard1-mutation ] && [ -n "$MATRIX_ROWS" ]; then
            echo "::error::unsplit mutation battery $MATRIX_BATTERY carries rows=$MATRIX_ROWS; refusing partial coverage"
            exit 2
          fi

' \
    '' \
    RED "the pre-skip Validate mutation matrix shape step is deleted" \
    'pre-skip Validate mutation matrix shape step is invalid'
fi

# --- Row 7: filter in run_suite but not skip_suite ---------------------------------------------
# Both increment `suites`. Filtering only one makes every leg emit the skip_suite registrations,
# so per-leg denominators and the epilogue's decline accounting disagree.
in_range && row "ROW7" "$RUNNER" \
  '  _shard_selects "$label" || return 0
  if (( _ENUMERATE == 1 )); then _shard_enumerate_declined_dispatch "$label" "$rerun"; return 0; fi
  suites=$((suites + 1))
  skipped=$((skipped + 1))' \
  '  if (( _ENUMERATE == 1 )); then _shard_enumerate_declined_dispatch "$label" "$rerun"; return 0; fi
  suites=$((suites + 1))
  skipped=$((skipped + 1))' \
  RED "skip_suite bypasses the shard filter (its registrations land on every leg)"

# --- Row 8: malformed SCRIPTS_SHARD falls back to running nothing ------------------------------
# The green-on-zero-coverage catastrophe: a broken matrix interpolation would make a leg assign
# itself no suites and report success.
if in_range; then
  row "ROW8" "$RUNNER" \
  '    echo "ERROR: SCRIPTS_SHARD must be k/N with 1 <= k <= N (got: '"'"'${SCRIPTS_SHARD}'"'"')." >&2
    echo "       Unset it to run the full group. A malformed value is never inferred: it fails" >&2
    echo "       closed rather than silently running everything or nothing." >&2
    exit 2
  fi
  _SHARD_K=$(( 10#${BASH_REMATCH[1]} ))' \
  '    _SHARD_K=1; _SHARD_N=1000000; return 0 2>/dev/null || true
  fi
  _SHARD_K=$(( 10#${BASH_REMATCH[1]} ))' \
  RED "a malformed shard spec falls back to assigning (almost) nothing instead of exiting 2"
  # The approval include parser must not normalize a garbage suffix into a
  # valid arm either; it validates the whole rows token before tiling.
  extra_row "ROWS-APPROVAL-MALFORMED" "$CI_YML" \
    '            rows: "1-202"' \
    '            rows: "1-202x"' \
    RED "a garbage-suffixed approval rows range reaches the matrix shape validator" \
    'malformed rows value'
fi

# --- HARNESS ROW: delete the totality comparison ----------------------------------------------
# Deleting the union comparison while leaving the guard's iteration intact must still drive the
# suite RED — here via the assertion floor, which is why the floor is reported with printf and
# an explicit exit rather than through fail().
in_range && row "HARNESS" "$GUARD" \
  '  diff -q "$1" "$2" >/dev/null 2>&1' \
  '  return 0  # mutated: report every pair of sets as identical' \
  RED "totality_holds is neutered to always succeed (must be caught by its positive control)"

# --- Row 6 (META): the reference must NOT be derived from the partition ------------------------
#
# The plan's row 6 is "derive the reference by calling the partition with K=1 — rows 1/3/5 must
# not silently pass". That is a claim about the guard's DERIVATION being load-bearing, so it is
# measured as a pair rather than as a single verdict:
#
#   (a) with the REAL, independently derived reference, ROW3 is RED   — established above;
#   (b) with a K=1 TAUTOLOGY reference, the same ROW3 mutation goes GREEN.
#
# (b) going green is the FINDING, not a failure: it is what proves the independent derivation
# is doing the work. If (b) were also RED, the derivation would be interchangeable and the
# guard's central design claim would be unsupported.
if in_range; then
_taut_old='cat "$WORK/ref_static" "$WORK/ref_glob" | sort -u > "$WORK/reference"'
_taut_new='enumerate_leg "1/1" "$WORK/reference"; sort -u "$WORK/reference" -o "$WORK/reference"'
if mutate "$GUARD" "$_taut_old" "$_taut_new" 2>"$WORK/muterr"; then
  if cmp -s "$PRISTINE_GUARD" "$GUARD"; then
    fail "ROW6 — tautology stub did not land; this row measured nothing."
    cp "$PRISTINE_GUARD" "$GUARD"
  else
    # ROW6 is the ONLY row that calls `mutate` directly instead of through row(), so it must
    # re-do row()'s two safety checks by hand (#7902 review, P2). Without them: a drifted anchor
    # makes `mutate` exit non-zero, its stderr is swallowed, the runner is left UNMUTATED, the
    # tautology reference trivially returns 0, and the row prints PASS for "the mutation did not
    # apply" — the exact false-green this file's own header (`A mutation that did not land reports
    # the BASELINE, which is indistinguishable from a survivor`) exists to forbid. The anchor is
    # byte-identical to ROW3's, so drift breaks both: ROW3 loudly, ROW6 silently.
    _row6_ok=1
    if ! mutate "$RUNNER" \
      '  run_suite "scripts/test-all-runtime-ceiling" bash scripts/test-all-runtime-ceiling.test.sh' \
      '  if false; then
    run_suite "MUTANT_ROW6_UNREACHABLE" bash /dev/null
  fi
  run_suite "scripts/test-all-runtime-ceiling" bash scripts/test-all-runtime-ceiling.test.sh'; then
      _row6_ok=0
    fi
    if cmp -s "$PRISTINE_RUNNER" "$RUNNER"; then _row6_ok=0; fi
    if (( _row6_ok == 0 )); then
      fail "ROW6 — the tautology mutation did not land (anchor drifted?); this row measured nothing."
      cp "$PRISTINE_GUARD" "$GUARD"; cp "$PRISTINE_RUNNER" "$RUNNER"
    else
    _taut_rc=$(guard_rc)
    cp "$PRISTINE_GUARD" "$GUARD"
    cp "$PRISTINE_RUNNER" "$RUNNER"
    if (( _taut_rc == 0 )); then
      pass "ROW6 — a K=1 tautology reference is BLIND to the ROW3 dropped registration (exit 0) while the real reference catches it. The independent derivation is load-bearing, not decorative."
    else
      fail "ROW6 — the tautology reference ALSO caught the dropped registration. Either the stub did not take effect, or the reference derivation is not what makes this guard work — in which case the guard's central design claim is unsupported and must be re-argued."
    fi
    fi
  fi
else
  fail "ROW6 — could not apply the tautology stub: $(cat "$WORK/muterr")"
fi
fi  # in_range (ROW6)

# --- Row 9: a syntactically VALID spec that owns nothing -----------------------------------
# k beyond the registration count passes every syntactic check and matches no ordinal. Without
# the post-registration refusal the executing path prints "0/0 suites passed" and exits 0, i.e.
# the required check is green over zero coverage.
in_range && row "ROW9" "$RUNNER" \
  'if (( _SHARD_N > 0 && _shard_assigned == 0 )); then' \
  'if false; then' \
  RED "a leg assigned 0 registrations is accepted instead of refused"

# --- Row 10: collation widens the digit class -------------------------------------------------
# `[0-9]` in `[[ =~ ]]` matches fullwidth digits under a UTF-8 collation; `10#` then throws a
# fatal arithmetic error that ABORTS the if-compound and resumes after `fi` with status 0, so
# k/N keep their initial 0 and the leg silently runs the FULL group.
in_range && row "ROW10" "$RUNNER" \
  '^([0123456789]{1,9})/([0123456789]{1,9})$' \
  '^([0-9]+)/([0-9]+)$' \
  RED "the digit class is ranged rather than enumerated (collation-widened, unbounded)"

# --- Manifest-mode rows (#8006) ---------------------------------------------------------------
#
# The committed manifest makes assignment a label LOOKUP, so the battery must prove the
# fallback contract around it, not just the positional path above. Fixture manifests are
# synthesized in $WORK and bound per-call through SOLEUR_SHARD_MANIFEST — the committed
# table is never mutated (the ⊆ lint in scripts-shard-manifest.test.sh is what guards
# table hygiene; these rows score the TOTALITY guard only).
MANIFEST_FILE="$REPO_ROOT/scripts/suite-shard-legs.tsv"
# Fixtures materialise UNCONDITIONALLY, before any range gate — a half that skips
# M1..M3 still needs a battery that fails closed if the committed table is absent,
# and a conditional fixture build would shift the row-site count between halves.
[[ -f "$MANIFEST_FILE" ]] \
  || { echo "FATAL: scripts/suite-shard-legs.tsv is absent; the manifest rows cannot be scored" >&2; exit 2; }
# M-fixture set: minus-one, plus-phantom, header-only (all-synthesized per the
# fixture rule — each derives from the committed table + one mechanical edit).
awk '!/^#/ && !done {done=1; next} 1' "$MANIFEST_FILE" > "$WORK/manifest-minus-one.tsv"
cp "$MANIFEST_FILE" "$WORK/manifest-phantom.tsv"
printf 'phantom/never-registered-suite\t1\n' >> "$WORK/manifest-phantom.tsv"
grep '^#' "$MANIFEST_FILE" > "$WORK/manifest-empty.tsv"
[[ -s "$WORK/manifest-minus-one.tsv" && -s "$WORK/manifest-phantom.tsv" && -s "$WORK/manifest-empty.tsv" ]] \
  || { echo "FATAL: fixture manifests did not materialise" >&2; exit 2; }

# M1: a registered label the table does NOT know still lands on exactly one leg —
# the hash fallback keeps totality while the manifest is one label stale.
in_range && frow "M1" "$WORK/manifest-minus-one.tsv" GREEN \
  "a label absent from the manifest is still assigned to exactly one leg (hash fallback)"

# M2: a table row naming nothing registered consumes no leg weight and no coverage —
# the runner ignores it (the ⊆ lint, not this guard, is what flags phantoms).
in_range && frow "M2" "$WORK/manifest-phantom.tsv" GREEN \
  "a phantom manifest row is inert for coverage"

# M3: an empty table degrades the whole group to hash fallback — still total.
in_range && frow "M3" "$WORK/manifest-empty.tsv" GREEN \
  "an empty manifest assigns every label by hash with totality intact"

# M4: two untabled labels must not silently collide onto one leg — under the all-hash
# path every label spreads deterministically. Bespoke (not row()/frow()): it reads leg
# membership directly rather than the guard verdict. The pair is derived, not guessed —
# its cksum residues mod N are verified to differ first, or the row is void.
if in_range; then
  # N is derived from the manifest header, not hardcoded — the battery must follow
  # the committed K wherever ci.yml takes it.
  _m4_n=$(grep -m1 '^# n=' "$MANIFEST_FILE" | sed 's/^# n=//')
  if [[ ! "$_m4_n" =~ ^[0123456789]+$ ]] || (( 10#${_m4_n:-0} < 1 )); then
    fail "M4 — could not derive the leg count from the manifest '# n=' header (got: '${_m4_n:-<none>}')"
  else
  _reg=$(env -u SCRIPTS_SHARD TEST_GROUP=scripts SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$RUNNER" --enumerate scripts 2>/dev/null | grep '^SUITE_REGISTRATION' | cut -f2 | sort)
  _a="" _b=""
  while IFS= read -r _cand && [[ -z "$_b" ]]; do
    _r=$(( ($(printf '%s' "$_cand" | cksum | cut -d' ' -f1) % _m4_n) + 1 ))
    if [[ -z "$_a" ]]; then _a="$_cand"; _ra=$_r
    elif (( _r != _ra )); then _b="$_cand"; _rb=$_r; fi
  done <<< "$_reg"
  if [[ -z "$_b" ]]; then
    fail "M4 — could not find two registered labels with distinct cksum residues mod $_m4_n"
  else
    _la=$(SOLEUR_SHARD_MANIFEST="$WORK/manifest-empty.tsv" \
          env SCRIPTS_SHARD="$_ra/$_m4_n" TEST_GROUP=scripts SOLEUR_DISABLE_SESSION_STATE=1 \
          bash "$RUNNER" --enumerate scripts 2>/dev/null | grep -cFx "SUITE_REGISTRATION	${_a}")
    _lb=$(SOLEUR_SHARD_MANIFEST="$WORK/manifest-empty.tsv" \
          env SCRIPTS_SHARD="$_rb/$_m4_n" TEST_GROUP=scripts SOLEUR_DISABLE_SESSION_STATE=1 \
          bash "$RUNNER" --enumerate scripts 2>/dev/null | grep -cFx "SUITE_REGISTRATION	${_b}")
    if [[ "$_la" == "1" && "$_lb" == "1" ]]; then
      pass "M4 — two untabled labels hash to distinct legs ($_a→leg$_ra, $_b→leg$_rb)"
    else
      fail "M4 — untabled labels did not land on their hashed legs ($_a on leg$_ra: $_la, $_b on leg$_rb: $_lb)"
    fi
  fi
  fi
fi  # in_range (M4)

# M5: dropping the label argument at a call site must not silently degrade — the
# arity check makes it a refusal, so a leg that cannot place registrations exits 2
# and the guard sees missing coverage. Anchor is multi-line because both call sites
# read `_shard_selects "$label" || return 0` identically.
in_range && row "M5" "$RUNNER" \
  '  _shard_selects "$label" || return 0
  if (( _ENUMERATE == 1 )); then _shard_enumerate_declined_dispatch "$label" "$rerun"; return 0; fi' \
  '  _shard_selects || return 0
  if (( _ENUMERATE == 1 )); then _shard_enumerate_declined_dispatch "$label" "$rerun"; return 0; fi' \
  RED "skip_suite drops the label argument (lookup is unkeyed; arity check must refuse)"

# M6: the skip_suite label is LOAD-BEARING under the lookup — it must be the label the
# suite would run under, or the declined arm emits a phantom the run arm never claimed.
# The reference keeps the run_suite literal, so a renamed skip label both orphans the
# real suite and emits one nobody registered.
in_range && row "M6" "$RUNNER" \
  '    skip_suite "scripts/cf-tunnel-liveness-gate-mutations" "relevance" \' \
  '    skip_suite "scripts/cf-tunnel-liveness-gate-mutations-MUT6" "relevance" \' \
  RED "a skip_suite label that is not the run_suite label"

# --- Heavy-manifest rows (#8006 phase 2) -------------------------------------------------------
#
# Same contract as M1..M3 against the HEAVY group's own table. The heavy
# fixtures materialise unconditionally alongside the light ones — a --rows
# half that skips these rows still fails closed if the committed table is
# absent, and the row-site count cannot shift between halves.
HMANIFEST_FILE="$REPO_ROOT/scripts/suite-shard-legs-heavy.tsv"
[[ -f "$HMANIFEST_FILE" ]] \
  || { echo "FATAL: scripts/suite-shard-legs-heavy.tsv is absent; the heavy-manifest rows cannot be scored" >&2; exit 2; }
# The minus-one fixture drops `battery-tag-authorship-mutations` deliberately:
# the leg it leaves still holds another tabled suite, so wherever its cksum hash
# lands, every leg keeps at least one label and the guard stays GREEN. This is
# the POSITIVE hash-fallback case. (A table that leaves a leg without a suite
# drives the guard RED through the zero-assignment refusal — that case is M9.)
grep -v 'battery-tag-authorship-mutations' "$HMANIFEST_FILE" > "$WORK/hmanifest-minus-one.tsv"
cp "$HMANIFEST_FILE" "$WORK/hmanifest-phantom.tsv"
printf 'phantom/never-registered-heavy-suite\t1\n' >> "$WORK/hmanifest-phantom.tsv"
awk -F'\t' -v OFS='\t' '/^#/ { print; next } { $2 = 1; print }' "$HMANIFEST_FILE" > "$WORK/hmanifest-all-leg1.tsv"
[[ -s "$WORK/hmanifest-minus-one.tsv" && -s "$WORK/hmanifest-phantom.tsv" && -s "$WORK/hmanifest-all-leg1.tsv" ]] \
  || { echo "FATAL: heavy fixture manifests did not materialise" >&2; exit 2; }

# M7: a heavy label absent from the heavy table still lands on exactly one
# heavy leg — the hash fallback keeps totality while the table is one label stale.
in_range && hfrow "M7" "$WORK/hmanifest-minus-one.tsv" GREEN \
  "a heavy label absent from the heavy manifest is still assigned to exactly one leg (hash fallback)"

# M8: a heavy phantom row names nothing registered — inert for coverage.
in_range && hfrow "M8" "$WORK/hmanifest-phantom.tsv" GREEN \
  "a phantom heavy manifest row is inert for coverage"

# M9: a heavy table that puts EVERY label on leg 1 engages manifest mode (n
# matches) and leaves every other leg without a suite. The union is still total,
# so only the zero-assignment refusal can see it: a starved leg must fail closed
# rather than report zero-work green. That refusal is the property this row pins,
# and the signature binds the RED to it. The fixture does not depend on the leg
# count or on where a label hashes (an EMPTY table does: at two legs the hashes
# fill both, and the row tested nothing).
in_range && hfrow "M9" "$WORK/hmanifest-all-leg1.tsv" RED \
  "a heavy table with every label on leg 1 starves the other legs — the zero-assignment refusal fails them closed" \
  'enumerate child exited 2'

# --- MUST-PASS non-canonical input ------------------------------------------------------------
# Raising a leg's ceiling AND keeping the partition intact must NOT red the guard: it is a
# totality guard, not a performance guard. The anchor carries the preceding justification line
# AND the `# No setup-node` follower because that three-line shape is unique to the LIGHT job —
# `timeout-minutes: 60` alone also exists in test-scripts-heavy, so the longer anchor is what
# makes the row refuse ambiguous rather than mutating the wrong job.
in_range && row "MUSTPASS" "$CI_YML" \
  '    # capping a hung leg at 1 hour instead of GitHub'"'"'s 6-hour default.
    timeout-minutes: 60
    # No setup-node' \
  '    # capping a hung leg at 1 hour instead of GitHub'"'"'s 6-hour default.
    timeout-minutes: 59
    # No setup-node' \
  GREEN "an unrelated ceiling edit that changes no assignment"

# --- run_suite --rows tiling arm: committed extractor mutations (#8990) ------------------
#
# The guard's run_suite-argv tiling arm (awk extractor + _rows_tile_check over the
# `--rows A-B` flags on the lint-orphan-test-suites-mutations -a/-b registrations) shipped
# with a committed POSITIVE control but no committed row mutating a --rows registration
# end-to-end. These rows drive the extraction chain red through scripts/test-all.sh.

# ROWS-GAP: shrink the -b range so battery rows 19-20 execute in no leg. The tile check
# reports "range '21-40' starts at 21, expected 19 (gap or overlap)".
if in_range; then
  row "ROWS-GAP" "$RUNNER" \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40' \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 21-40' \
  RED "a gapped --rows range leaves battery rows 19-20 unexecuted in every leg" \
  'scripts/lint-orphan-test-suites.test.sh: --rows ranges do not tile'
  # The approval-matrix instance of the same coverage hole: row 364 falls
  # between the second and third arms while every arm's own accounting can
  # still be internally consistent.
  extra_row "ROWS-APPROVAL-GAP" "$CI_YML" \
    '            rows: "364-571"' \
    '            rows: "365-571"' \
    RED "a gapped approval rows matrix leaves battery row 364 unexecuted in every arm" \
    'approval rows entries do not tile'
fi

# ROWS-DROP: remove the flag so -b registers UNFLAGGED beside flagged -a — the
# MIXED-contract arm must fire (a dropped flag double-executes rather than loses coverage).
if in_range; then
  row "ROWS-DROP" "$RUNNER" \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40' \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh' \
  RED "a dropped --rows flag yields a MIXED flagged/unflagged contract" \
  'MIXED --rows contract'
  # The matrix-child version of a dropped flag: one approval include entry
  # remains present but loses its rows key, so it would run the full battery
  # beside the two partial arms rather than owning a disjoint slice.
  extra_row "ROWS-APPROVAL-UNFLAGGED" "$CI_YML" \
    '          - battery: approval-guard1-mutation
            rows: "203-363"' \
    '          - battery: approval-guard1-mutation' \
    RED "an approval include entry without rows becomes an unflagged full-battery child" \
    'unflagged approval children'
fi

# ROWS-SWAP (must-PASS): registration order is not tiling order — the extractor sorts
# ranges by lo-bound, so swapping the -a/-b lines is a permitted non-canonical input.
# A guard that reds on this is over-tight; a RED-only matrix cannot see that.
# The two-line anchor also pins the -a/-b ADJACENCY: a comment inserted between the
# registration lines misses this anchor (ANCHOR MISSING) while GAP/DROP still land. The second line
# carries FOUR spaces since ADR-262: both registrations sit inside the --pr-gated `if` block.
if in_range; then
  row "ROWS-SWAP" "$RUNNER" \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-a" bash scripts/lint-orphan-test-suites.test.sh --rows 1-18
    run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40' \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40
    run_suite "scripts/lint-orphan-test-suites-mutations-a" bash scripts/lint-orphan-test-suites.test.sh --rows 1-18' \
  GREEN "swapped registration order tiles identically (ranges sort before the tile check)"
  # Approval matrix-child order is likewise presentation-only: every child
  # receives its own --rows value, so the coverage question is the sorted
  # tiling rather than YAML order. A guard that reds on this harmless
  # permutation would be over-tight and would false-fire on reorder-only PRs.
  extra_row "ROWS-APPROVAL-ORDER" "$CI_YML" \
    '          - battery: approval-guard1-mutation
            rows: "1-202"
          - battery: approval-guard1-mutation
            rows: "203-363"' \
    '          - battery: approval-guard1-mutation
            rows: "203-363"
          - battery: approval-guard1-mutation
            rows: "1-202"' \
    GREEN "approval rows arms permuted in matrix order tile identically after lo-sort"
fi

# --- Hardening residual rows (#9035) -------------------------------------------------------------
#
# The #9027 review mapped the tiling arms' residual windows: Arm A had no
# committed driver, the `rows:` census and DECLARED_TOTAL readers each knew
# one spelling, the extractor normalized garbage suffixes silently, and both
# census scopes were allowlist-narrow. The guard side of every row below is
# the widening shipped in the same PR — drivers are meaningless without the
# arms, arms unverifiable without the drivers.

# ROWS-CI-GAP: Arm A's committed driver — widen the last leg's lo-bound so
# battery row 29 executes in no CI leg (the run_suite ROWS-GAP sibling for
# the ci.yml matrix). The shard-totality registry count stays 1, so the verdict
# must arrive through the tile check.
if in_range; then
  row "ROWS-CI-GAP" "$CI_YML" \
  '        rows: ["1-14", "15-28", "29-42"]' \
  '        rows: ["1-14", "15-28", "30-42"]' \
  RED "a gapped ci.yml rows: matrix leaves battery row 29 unexecuted in every leg" \
  'mutation row ranges do not tile'
  # Duplicating the first approval range in place of the third leaves three
  # include entries and a rows-key count that still looks structurally plausible;
  # only the distinct-range/tiling reads can see that 364-571 disappeared.
  extra_row "ROWS-APPROVAL-DUPLICATE" "$CI_YML" \
    '            rows: "364-571"' \
    '            rows: "1-202"' \
    RED "duplicating one approval rows range while dropping another arm" \
    'approval rows ranges are not distinct'
fi

# ROWS-CI-ORDER (must-PASS): matrix literal order is not tiling order — the
# extraction sorts ranges by lo-bound, so a reordered list is a permitted
# non-canonical input. A guard that reds on this is over-tight.
in_range && row "ROWS-CI-ORDER" "$CI_YML" \
  '        rows: ["1-14", "15-28", "29-42"]' \
  '        rows: ["29-42", "1-14", "15-28"]' \
  GREEN "reordered matrix literals tile identically (ranges sort before the tile check)"

# ROWS-CI-KEY2: a `rows:`-shaped key outside the per-job registry must fail
# the registry census — the phantom job lands between shard-totality-mutations
# and grok-fidelity, INSIDE jobs: but outside both registered rows-carrying
# blocks (its `^  zz-…:` boundary flips the extractor's inj flag off before
# its own rows line, so the census — not either extractor — carries the verdict).
in_range && row "ROWS-CI-KEY2" "$CI_YML" \
  '        run: bash plugins/soleur/test/scripts-shard-totality-mutations.sh --rows "${{ matrix.rows }}"

  # Phase F #6325' \
  '        run: bash plugins/soleur/test/scripts-shard-totality-mutations.sh --rows "${{ matrix.rows }}"

  zz-phantom-rows-job:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        rows: ["1-2"]
    steps:
      - run: "true"

  # Phase F #6325' \
  RED "a canonical rows: key in an unregistered job block evades the per-job registry" \
  'outside the per-job registry'

# ROWS-CI-KEY2-SPACE: the same second key spelled `rows :` — the canonical
# spelling was already caught; the space-tolerant spelling evaded the old
# `^[[:space:]]+rows:` census regex entirely.
in_range && row "ROWS-CI-KEY2-SPACE" "$CI_YML" \
  '        run: bash plugins/soleur/test/scripts-shard-totality-mutations.sh --rows "${{ matrix.rows }}"

  # Phase F #6325' \
  '        run: bash plugins/soleur/test/scripts-shard-totality-mutations.sh --rows "${{ matrix.rows }}"

  zz-phantom-rows-job:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        rows : ["1-2"]
    steps:
      - run: "true"

  # Phase F #6325' \
  RED "an unregistered rows: key spelled 'rows :' evades spelling-sensitive census readers" \
  'outside the per-job registry'

# ROWS-CI-KEY2-QUOTE: the same second key spelled `"rows":` — the quoted
# spelling YAML accepts but the old census could not see.
in_range && row "ROWS-CI-KEY2-QUOTE" "$CI_YML" \
  '        run: bash plugins/soleur/test/scripts-shard-totality-mutations.sh --rows "${{ matrix.rows }}"

  # Phase F #6325' \
  '        run: bash plugins/soleur/test/scripts-shard-totality-mutations.sh --rows "${{ matrix.rows }}"

  zz-phantom-rows-job:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        "rows": ["1-2"]
    steps:
      - run: "true"

  # Phase F #6325' \
  RED 'an unregistered rows: key spelled "rows": evades spelling-sensitive census readers' \
  'outside the per-job registry'

# ROWS-MALFORMED-SUFFIX: the old extractor matched the `[0-9]+-[0-9]+`
# PREFIX of the flag argument, so `14-27x` extracted as a clean `14-27` and
# the malformed spec only failed at the battery's own runtime validator —
# a failure deferred to the surface it was meant to guard. Whole-token
# capture emits the verbatim token and the malformed-spec arm names it.
in_range && row "ROWS-MALFORMED-SUFFIX" "$RUNNER" \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40' \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40x' \
  RED "a garbage-suffixed --rows spec normalizes to a clean range instead of failing" \
  'malformed --rows spec'

# ROWS-MALFORMED-TRISEG: same class, three-segment spec — the prefix match
# extracted `14-27` and discarded `-24`.
in_range && row "ROWS-MALFORMED-TRISEG" "$RUNNER" \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40' \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40-24' \
  RED "a three-segment --rows spec normalizes to a clean range instead of failing" \
  'malformed --rows spec'

# ROWS-UNRESOLVED: `bash` → `sh` drops the registration's resolvable command
# token, so the extractor emits `<unresolved>` and the DECLARED_TOTAL arm
# fails it — the resolvable-command requirement is the extraction boundary.
if in_range; then
  row "ROWS-UNRESOLVED" "$RUNNER" \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-a" bash scripts/lint-orphan-test-suites.test.sh --rows 1-18' \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-a" sh scripts/lint-orphan-test-suites.test.sh --rows 1-18' \
  RED "a non-bash command token leaves the --rows contract unresolvable" \
  'for <unresolved>'
  # Include-collapse: the matrix still has an approval child and the two
  # unsplit batteries, but only the last approval rows value survives. This is
  # the YAML-shape regression the include-only design exists to make visible.
  extra_row "ROWS-APPROVAL-INCLUDE-COLLAPSE" "$CI_YML" \
    '        include:
          - battery: approval-guard1-mutation
            rows: "1-202"
          - battery: approval-guard1-mutation
            rows: "203-363"
          - battery: approval-guard1-mutation
            rows: "364-571"' \
    '        include:
          - battery: approval-guard1-mutation
            rows: "364-571"' \
    RED "the include-only approval matrix collapses so only the last rows value survives" \
    'approval-guard1-mutation include entries'
fi

# ROWS-ALL-UNFLAGGED: drop BOTH --rows flags — every registration unflagged
# beside a DECLARED_TOTAL declaration is the declared-split-ignored arm
# (distinct from ROWS-DROP's mixed contract). The two-line anchor pins the
# -a/-b adjacency the same way ROWS-SWAP's does.
if in_range; then
  row "ROWS-ALL-UNFLAGGED" "$RUNNER" \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-a" bash scripts/lint-orphan-test-suites.test.sh --rows 1-18
    run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh --rows 19-40' \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-a" bash scripts/lint-orphan-test-suites.test.sh
    run_suite "scripts/lint-orphan-test-suites-mutations-b" bash scripts/lint-orphan-test-suites.test.sh' \
  RED "every registration unflagged beside a DECLARED_TOTAL declaration" \
  'carry no --rows'
  # A single missing approval arm is distinct from include-collapse: two
  # entries remain in the right shape, but 364-571 executes nowhere.
  extra_row "ROWS-APPROVAL-MISSING-ARM" "$CI_YML" \
    '          - battery: approval-guard1-mutation
            rows: "364-571"
          - battery: destroy-ask-mutation' \
    '          - battery: destroy-ask-mutation' \
    RED "one approval rows arm is absent from the include matrix" \
    'missing approval arm'
fi

# DIR1-MIDLINE: `true && run_suite` moves the call off line-start — the
# extractor cannot see it, but the literal `--rows` remains, so Direction-1
# reports emit < lit. (The tile arm also fires on the surviving -b range;
# the want_sig binds the verdict to the census — it names a substring the
# census arm's FAIL line carries and its PASS line does not.)
if in_range; then
  row "DIR1-MIDLINE" "$RUNNER" \
  '  run_suite "scripts/lint-orphan-test-suites-mutations-a" bash scripts/lint-orphan-test-suites.test.sh --rows 1-18' \
  '  true && run_suite "scripts/lint-orphan-test-suites-mutations-a" bash scripts/lint-orphan-test-suites.test.sh --rows 1-18' \
  RED "a mid-line run_suite call hides a --rows literal from the extractor" \
  'test-all.sh/scripts/lib but'
  # Rows are an approval-only contract in this matrix. Putting a range on the
  # destroy-ask child would silently convert its full-battery semantics into
  # partial coverage; both the matrix shape and the shell logic refuse it.
  extra_row "ROWS-APPROVAL-UNSPLIT-WITH-ROWS" "$CI_YML" \
    '          - battery: destroy-ask-mutation' \
    '          - battery: destroy-ask-mutation
            rows: "1-2"' \
    RED "an unsplit mutation battery include entry carries rows" \
    'rows on:'
fi

# DIR1-LIBSUBDIR: an ephemeral lib-subdirectory file holding a --rows
# literal — the old depth-1 `scripts/lib/*.sh` glob never reached it; the
# recursive enumeration counts it against the extractor. The uncalled
# function body keeps the fixture inert (nothing sources or executes it).
if in_range; then
  erow "DIR1-LIBSUBDIR" "scripts/lib/zz/x.sh" \
    '_zz_never_called() {
  bash scripts/never-registered.test.sh --rows 1-2
}' \
    RED "a --rows literal under a lib subdirectory evades the literal census" \
    'test-all.sh/scripts/lib but'
  # The monitor must measure the same approval partition as merge gating.
  # Drift in only the scheduled workflow is invisible to ci.yml-local tiling,
  # so the cross-workflow set comparison carries this verdict.
  extra_row "ROWS-APPROVAL-MONITOR-MISMATCH" "$MONITOR_YML" \
    '            rows: "203-363"' \
    '            rows: "149-240"' \
    RED "main-health-monitor approval rows arms drift from ci.yml" \
    'approval rows-arm sets differ'
fi

# LEGS-COLOCATE: pin -b onto -a's leg — the committed-TSV read must report
# both halves on the SAME leg (distinct-legs arm; with no manifest override
# bound the realized-legs read runs too and co-fails — either signature would
# do, and `pin to legs` names the committed-pin arm directly). The pin reads
# -a's CURRENT leg from the TSV: a regen may move either half (#9232's
# duration-aware regen put -a on leg 1 where the hardcoded 3 landed nothing,
# and the mutant measured GREEN). Anchors verified up front so a renamed
# label fails loudly instead of producing a no-op mutant.
_co_a_leg=$(awk -F'\t' '$1=="scripts/lint-orphan-test-suites-mutations-a"{print $2; exit}' \
  "$REPO_ROOT/scripts/suite-shard-legs.tsv")
_co_b_row=$(grep -F $'scripts/lint-orphan-test-suites-mutations-b\t' \
  "$REPO_ROOT/scripts/suite-shard-legs.tsv" || true)
if [[ -n "$_co_a_leg" && -n "$_co_b_row" ]]; then
  in_range && row "LEGS-COLOCATE" "$REPO_ROOT/scripts/suite-shard-legs.tsv" \
    "$_co_b_row" \
    "$(printf 'scripts/lint-orphan-test-suites-mutations-b\t%s' "$_co_a_leg")" \
    RED "both --rows halves pinned to the same leg defeats the split while coverage stays total" \
    'pin to legs'
else
  in_range && fail "LEGS-COLOCATE — manifest anchors missing (-a leg='${_co_a_leg:-none}', -b row='${_co_b_row:-none}')"
fi

# DECL-SCOPE-FOREIGN: an ephemeral battery under apps/ — outside the old
# two-tree census — declaring DECLARED_TOTAL while no arm reaches it. The
# repo-wide enumeration puts it inside the property by construction.
in_range && erow "DECL-SCOPE-FOREIGN" "apps/zz-decl-scope-battery.sh" \
  '#!/usr/bin/env bash
# Unregistered battery fixture — declares the contract where no tiling arm reaches.
DECLARED_TOTAL=3' \
  RED "a DECLARED_TOTAL battery outside the census trees evades Direction-2" \
  'NEITHER run_suite argv nor a ci.yml'

# DECL-PREFIX-CENSUS: an ephemeral battery whose declaration carries an
# `export` prefix — invisible to every bare-spelling reader — sitting
# unregistered inside a census tree.
in_range && erow "DECL-PREFIX-CENSUS" "scripts/zz-decl-prefix-fixture.sh" \
  '#!/usr/bin/env bash
# Unregistered battery fixture — prefixed declaration spelling.
export DECLARED_TOTAL=2' \
  RED "an export-prefixed DECLARED_TOTAL declaration evades the census" \
  'NEITHER run_suite argv nor a ci.yml'

# DECL-PREFIX-READER (must-PASS): the same `export` prefix on the
# REGISTERED battery — census, per-token reader, and decl-line counter all
# resolve the declared total, so the guard must stay GREEN end-to-end. A
# RED-only matrix cannot see over-tightness; this is the tolerance proof.
in_range && row "DECL-PREFIX-READER" "$REPO_ROOT/scripts/lint-orphan-test-suites.test.sh" \
  'DECLARED_TOTAL=40   # the gated mutation rows M1..M40; C0/R1/R1b are unconditional' \
  'export DECLARED_TOTAL=40   # the gated mutation rows M1..M40; C0/R1/R1b are unconditional' \
  GREEN "an export-prefixed DECLARED_TOTAL resolves identically on the registered battery"

# --- RANGE ACCOUNTING + ASSERTION FLOOR ----------------------------------------------------------
#
# Three independent checks, replacing the old verdict-count floor (which false-
# positives on a --rows half by construction — a half legitimately produces fewer
# verdicts than the full battery):
#
#   1. DECLARED: every row site reached the gate, so the declared space is complete.
#      The pin is the CONSTANT at the top, not the verdict count — a row added
#      without bumping DECLARED_TOTAL reds the battery on EVERY range.
#   2. EXECUTED == the requested in-range count: every selected site ran. A site
#      that drifted out of the gate's reach (conditional, early exit) shows up here.
#   3. IN_RANGE >= 1: a range covering no declared row is vacuous — it would
#      report "all rows green" having run only the control.
rows_gate_floor   # shared: _site_seq == declared total, EXECUTED == in-range count, >= 1
TOTAL=$(( PASS + FAIL ))
# Each executed row site emits one verdict, plus one verdict for every
# extra_row mutation dispatched inside a selected site, plus the unconditional CONTROL.
if (( TOTAL != EXECUTED + EXTRA_VERDICTS + 1 )); then
  printf 'FATAL: verdict accounting — %d verdict(s) for %d executed row(s), %d extra verdict(s) + control. A row site emitted no verdict, or emitted two.\n' "$TOTAL" "$EXECUTED" "$EXTRA_VERDICTS" >&2
  exit 2
fi

echo ""
_range_desc="${ROWS_LO}-${ROWS_HI}"; (( ROWS_HI == 0 )) && _range_desc="1-$DECLARED_TOTAL (all)"
echo "scripts-shard-totality-mutations.sh: range $_range_desc of $DECLARED_TOTAL declared; $EXECUTED executed; $TOTAL verdicts, $PASS passed, $FAIL failed"
if (( FAIL > 0 )); then
  exit 1
fi
echo "All tests passed"
