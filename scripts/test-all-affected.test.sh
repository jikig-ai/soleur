#!/usr/bin/env bash
# test-all-affected.test.sh — the affected gate's own mutation battery (#8322).
#
# WHAT IS UNDER TEST. `scripts/test-all.sh`'s affected mode: the local default that
# runs the suites a diff can move plus every repo-global ratchet, demoting the full
# battery to CI or an explicit `--full`. The gate is fail-SAFE by construction —
# an unclassified suite runs rather than skipping — so the failure this battery
# exists to catch is the opposite direction: a selection that shrinks silently, a
# fallback that forgets to announce itself, or a refusal that lets a full-scale run
# proceed under a mode that was supposed to be exempt.
#
# HOW IT TESTS. Two harnesses, both running the runner in place (never relocating
# the real file):
#
#   PRINT ARMS drive `bash scripts/test-all.sh --affected --print-affected-set`
#   against the REAL repo — enumerate-shaped: it walks every registration, emits
#   an AFFECTED_CLASS receipt per registration, and runs nothing. Classification
#   is a property of the suite and the lib, so the real tree is the honest corpus.
#
#   SANDBOX ARMS copy the runner to $TESTROOT, inject four seams —
#   SANDBOX_DIFF_NAMES (the diff blob), SANDBOX_DETECT_OK / SANDBOX_HEAD_OK (the
#   two diff-detection arms), SANDBOX_SIBLINGS (the sibling-run count tc_preamble
#   would have promoted) — and neuter suite EXECUTION (`"$@" || rc=$?` becomes a
#   RAN record + rc=0). The chokepoint, the classifier, the pre-pass and the
#   refusal arms all stay live; only the suite payload is stubbed. The affected
#   declarations lib is copied beside the sandbox runner except in the arm that
#   asserts its absence. A fifth seam, SANDBOX_STAGED_NAMES (#9173), is
#   injected by build_sandbox INSIDE the runner's staged-scope branch
#   (anchored on the `diff --cached --name-status` line) — the placement is
#   intra-branch by design, since a post-assembly substitution cannot prove
#   the branch diff sources stayed dark under `--affected-scope=staged`: a
#   leak would land ON TOP of the substituted set. It is injected, never
#   shipped: an env-readable seam in the production runner is the only
#   SANDBOX_* hook that could NARROW a real run's diff.
#
# WHY A SANDBOX AT ALL. Asserting "suite X was not selected" requires a controlled
# diff; the real worktree's diff is whatever this branch happens to touch. The
# seams make the diff a parameter of the arm, not of the session.
#
# EXIT-CODE DOCTRINE UNDER TEST. rc=4 is "refused — nothing ran": the pre-execution
# refusals (below-floor, zero-executed, degraded-full refusal re-check) use it.
# rc=3 stays reserved for "a suite was terminated — coverage not obtained" (#7424),
# which a selection refusal is NOT. rc=2 stays argument/shape errors.
#
# AUTHORING CONSTRAINTS (work/SKILL.md; each cost a debug cycle somewhere):
#   - Never `producer | grep -q` under `set -o pipefail` — early match closes the
#     pipe, producer takes SIGPIPE, the negative assertion fails OPEN.
#   - A deliberately-nonzero command inside `$( )` aborts under `set -e` — capture
#     rc on its own line.
#   - `cases` is incremented at the CALL SITE, never inside a verdict helper.
#
# Fixtures are synthesized (cq-test-fixtures-synthesized-only): the sandbox is a
# copy of the runner plus seams, never a captured transcript.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNNER="$REPO_ROOT/scripts/test-all.sh"
AFF_LIB="$REPO_ROOT/scripts/lib/test-affected-paths.sh"
REL_LIB="$REPO_ROOT/scripts/lib/test-relevance-paths.sh"
RWB_LIB="$REPO_ROOT/scripts/lib/repo-write-boundary.sh"

export TMPDIR="${TMPDIR:-/var/tmp}"
TESTROOT="$(mktemp -d -t test-all-affected.XXXXXXXX)" || exit 2

# BYTE-IDENTICAL to plugins/soleur/test/test-helpers.sh's assert_fixture_dir() —
# copied, not sourced, per the suite-side precedent
# (scripts/check-tom4-rls-posture.test.sh). Two repo-global ratchets police the
# fixture-write discipline this enforces.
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
assert_fixture_dir "$TESTROOT"

FAILLOG="$TESTROOT/failures.log"
: > "$FAILLOG"
cleanup() { rm -rf "$TESTROOT"; }
trap cleanup EXIT INT TERM HUP

PASS=0; FAIL=0; cases=0
pass() { PASS=$((PASS + 1)); echo "  [ok] $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1" >&2; printf '%s\n' "$1" >> "$FAILLOG"; }

for _required in "$RUNNER" "$AFF_LIB" "$REL_LIB" "$RWB_LIB"; do
  [[ -f "$_required" ]] || { echo "ERROR: $_required missing — the suite cannot run" >&2; exit 2; }
done

# ---------------------------------------------------------------------------
# Instrument self-test (ADR-193 H1): both verdict helpers must move their
# counters and fail() must WRITE the log the exit gate reads.
# ---------------------------------------------------------------------------
_self_pass=$PASS; _self_fail=$FAIL
_real_faillog="$FAILLOG"
FAILLOG="$TESTROOT/selftest.log"; : > "$FAILLOG"
pass "instrument self-test" >/dev/null 2>&1
fail "instrument self-test" >/dev/null 2>&1
_self_logged=$(wc -l < "$FAILLOG" | tr -d ' ')
FAILLOG="$_real_faillog"
if (( PASS != _self_pass + 1 )) || (( FAIL != _self_fail + 1 )) || (( _self_logged != 1 )); then
  printf '\n[FATAL] instrument self-test failed: pass moved %d, fail moved %d, log lines %d\n' \
    "$((PASS - _self_pass))" "$((FAIL - _self_fail))" "$_self_logged" >&2
  exit 2
fi
PASS=$_self_pass; FAIL=$_self_fail; cases=0

# Every sandboxed SUT invocation scrubs the runner-significant environment.
# The suite asserts verdicts; an inherited CI=1 would early-return _diff_touches
# (every edge suite selects -> rows f/q red), SOLEUR_SUBAGENT/SOLEUR_ALLOW_FULL_GATE
# move the refusal arms, FORCE_ALL preempts the asserted fallback reason, and
# TEST_TIMING_LOG would write synthetic skip rows into the operator's real log.
ENV_SCRUB="-u TEST_GROUP -u SCRIPTS_SHARD -u CI -u SOLEUR_SUBAGENT -u SOLEUR_ALLOW_FULL_GATE -u SOLEUR_TEST_FORCE_ALL -u SOLEUR_INCIDENT_SKIP -u TC_RUNTIME_CEILING_S -u SOLEUR_ENUM_DEADLINE_S -u SECONDS -u SOLEUR_AFFECTED_DERIVE_CACHE -u SOLEUR_SELECTION_CACHE -u SOLEUR_SELECTION_CACHE_DIR -u SANDBOX_EXTRA_KEEP -u SANDBOX_KEEP_ONLY -u SANDBOX_USE_CACHE -u SANDBOX_STAGED_NAMES -u SANDBOX_DIFF_NAMES -u SANDBOX_DETECT_OK -u SANDBOX_HEAD_OK -u SANDBOX_PREFIXES -u SANDBOX_LIVE_UNTRACKED -u SANDBOX_SIBLINGS -u SANDBOX_RD_ROOT -u SANDBOX_RD_DIFF -u SANDBOX_RD_HASH -u SANDBOX_RECORD"
# Clear ambient sandbox-knob overrides at top level so direct build_sandbox callers
# (rows o/u/x/tg5/th7) can never inherit SANDBOX_USE_CACHE=1 or keep-list overrides
# from the parent environment (#14159 review).
unset SANDBOX_USE_CACHE SANDBOX_EXTRA_KEEP SANDBOX_KEEP_ONLY

# ---------------------------------------------------------------------------
# Sandbox builder. $1 = sandbox runner path; $2 = "with-lib" | "no-lib".
# Copies the runner and the libs it sources fail-closed (relevance, boundary)
# plus the affected declarations lib unless the arm is testing its absence.
# test-contention.sh is deliberately NOT copied: its absence installs the
# runner's own no-op stubs, which keeps the sibling census inert except where an
# arm sets SANDBOX_SIBLINGS — and keeps every arm free of a real /proc walk and
# the advisory lock.
# ---------------------------------------------------------------------------
build_sandbox() {
  local out="$1" with_lib="${2:-with-lib}" use_cache="${3:-0}"
  local dir; dir="$(dirname "$out")"
  mkdir -p "$dir/lib" || return 1
  cp "$RUNNER" "$out" || return 1
  cp "$REL_LIB" "$dir/lib/" || return 1
  cp "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" "$dir/lib/" || return 1
  cp "$REPO_ROOT/scripts/lib/infra-triggers.sh" "$dir/lib/" || return 1
  if [[ "$with_lib" != "no-lib" && "$with_lib" != "no-glob-lib" ]]; then
    # no-glob-lib: the declarations lib loads but the classifier is absent —
    # the _AFF_LIB_OK fold must degrade to index-missing, never rc-127 (#10198).
    cp "$REPO_ROOT/scripts/lib/affected-glob.sh" "$dir/lib/" || return 1
  fi
  if [[ "$with_lib" != "no-lib" ]]; then
    cp "$AFF_LIB" "$dir/lib/" || return 1
  fi
  # Duration manifests the runner-changed banner sums. Absent by default (the banner
  # then says "duration unknown"); an arm that asserts the cost clause supplies a
  # synthetic directory so the expected minutes are a fixture fact, not a live number.
  if [[ -n "${SANDBOX_MANIFEST_DIR:-}" ]]; then
    cp "$SANDBOX_MANIFEST_DIR"/*.tsv "$dir/" || return 1
  fi
  SANDBOX_EXTRA_KEEP="${SANDBOX_EXTRA_KEEP:-}" \
  SANDBOX_KEEP_ONLY="${SANDBOX_KEEP_ONLY:-}" \
  SANDBOX_USE_CACHE="$use_cache" \
  TESTROOT="$TESTROOT" \
  REPO_ROOT="$REPO_ROOT" \
  python3 - "$out" <<'PY' || return 1
import os, shlex, sys, re
path = sys.argv[1]
s = open(path).read()

# 1. Diff seams. Injected just before the _diff_touches definition so they sit
#    AFTER every _diff_names append and BEFORE the _infra_in_diff derivation —
#    the infra verdict then derives from the forced names honestly.
old = '_diff_touches() {'
assert s.count(old) == 1, f"expected exactly one '{old}', found {s.count(old)}"
s = s.replace(old, (
    '[[ -n "${SANDBOX_DIFF_NAMES+x}" ]] && { _diff_names="$SANDBOX_DIFF_NAMES"; _diff_detect_ok=1; _diff_head_ok=1; }\n'
    '[[ -n "${SANDBOX_LIVE_UNTRACKED:-}" && "${_AFF_SCOPE:-branch}" != "staged" ]] && _diff_names="${_diff_names}\n$(git -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null)"\n'
    '[[ -n "${SANDBOX_DETECT_OK:-}" ]] && _diff_detect_ok="$SANDBOX_DETECT_OK"\n'
    '[[ -n "${SANDBOX_HEAD_OK:-}" ]] && _diff_head_ok="$SANDBOX_HEAD_OK"\n'
    '[[ -n "${SANDBOX_PREFIXES+x}" ]] && TEST_RELEVANCE_PREFIXES=($SANDBOX_PREFIXES)\n'
    + old
), 1)

# 1b. Staged-scope seam. Injected INSIDE the staged branch — anchored on the
#     `diff --cached --name-status` line — so a sandboxed runner substitutes
#     the index read at its own derivation point. Intra-branch placement is
#     load-bearing: a post-assembly substitution cannot prove the branch
#     sources below stayed dark under staged scope, because a leak would land
#     ON TOP of the substituted set (sc5/sc6 rely on that). A supplied staged
#     set stands in for a successful index read, so both detection arms set;
#     a real failure path is exercised through SANDBOX_DETECT_OK instead.
#     Never shipped inline — the shipped staged branch documents the anchor.
staged_anchor = '$(git -c core.quotePath=false diff --cached --name-status -M --ignore-submodules=none 2>/dev/null || true)"'
assert s.count(staged_anchor) == 1, f"expected exactly one staged -M anchor, found {s.count(staged_anchor)}"
s = s.replace(staged_anchor, staged_anchor + '''
  [[ -n "${SANDBOX_STAGED_NAMES+x}" ]] \\
    && { _diff_names="$SANDBOX_STAGED_NAMES"; _diff_detect_ok=1; _diff_head_ok=1; }''', 1)

# 2. Execution stub: the suite payload never runs. The chokepoint, classifier
#    and accounting stay live; only `"$@"` is replaced with a RAN record.
old2 = '  "$@" || rc=$?'
assert s.count(old2) == 1, f"expected exactly one '{old2}', found {s.count(old2)}"
s = s.replace(old2,
    '  rc=0\n  printf \'RAN\\t%s\\n\' "$label" >> "${SANDBOX_RECORD:-/dev/null}"', 1)

# 2b. No-op host-wide repo-boundary snapshots and /proc orphan scan in the
#     stubbed sandbox (#14159): no suite payload executes under step 2, so
#     snapshotting the 25k-file git worktree twice (~12.5s/arm) and walking
#     /proc (~0.8s/arm) per run_arm call is pure overhead (~800s+ across Block 37).
#     Production scripts/test-all.sh is untouched; adc1 independently verifies
#     $REPO_ROOT/.soleur is unchanged by sandbox runs.
rwb_anchor = '  if _repo_state_before="$(_repo_state)"; then'
assert s.count(rwb_anchor) == 1, f"expected exactly one '{rwb_anchor}', found {s.count(rwb_anchor)}"
s = s.replace(rwb_anchor, '  if false; then # SANDBOX: stubbed run_suite executes no payload', 1)

orphan_anchor = 'if [[ -z "${CI:-}" && $_ENUMERATE == 0 ]] && [[ -x scripts/orphan-process-reaper.sh || -f scripts/orphan-process-reaper.sh ]]; then'
assert s.count(orphan_anchor) == 1, f"expected exactly one orphan-reaper anchor, found {s.count(orphan_anchor)}"
s = s.replace(orphan_anchor, 'if false; then # SANDBOX: keep arms free of host /proc walks', 1)

# 3. Sibling-count seam, injected right after the tc_preamble call. The sandbox
#    has no contention lib, so the stubbed preamble sets nothing; the seam is
#    what the sibling refusal reads.
matches = re.findall(r'^tc_preamble$', s, re.M)
assert len(matches) == 1, f"expected exactly one column-0 tc_preamble call, found {len(matches)}"
s = re.sub(r'^tc_preamble$', (
    'tc_preamble\n'
    'if [[ -n "${SANDBOX_SIBLINGS:-}" ]]; then\n'
    '  TC_SIBLING_RUN_COUNT="$SANDBOX_SIBLINGS"\n'
    '  TC_SIBLING_RUN_COUNT_PID=$$\n'
    'fi'
), s, count=1, flags=re.M)

# 3b. Classifier READ seam (ADR-242 decision 20). The runner's registration-only classifier reads
#     git through two small functions; the sandbox REDEFINES them after the shipped
#     `# aff-rd-seam-end` marker with a fabricated diff text and post-image root, so an arm
#     proves the DISPATCH without a scratch repo around the whole runner. With no seam values
#     supplied the reads fail, which classifies `undecidable` (full) — what every pre-existing
#     runner-changed arm already expects. Never shipped: an env-readable substitution in the
#     production runner would be the first seam able to narrow a real run's diff.
seam_anchor = '# aff-rd-seam-end\n'
assert s.count(seam_anchor) == 1, f"expected exactly one seam marker, found {s.count(seam_anchor)}"
s = s.replace(seam_anchor, seam_anchor + (
    '_aff_rd_root() { printf "%s" "${SANDBOX_RD_ROOT:-}"; }\n'
    '_aff_rd_diff() { [[ -n "${SANDBOX_RD_DIFF+x}" ]] || return 1; printf "%s\\n" "$SANDBOX_RD_DIFF"; }\n'
    '_aff_rd_hash() { printf "%s" "${SANDBOX_RD_HASH:-2222222}"; }\n'
    '_aff_rd_base_hash() { printf "%s" "${SANDBOX_RD_HASH:-2222222}"; }\n'
), 1)

# 4. Corpus trim. The arms under test exercise SELECTION — a handful of named
#    labels — so the ~300-registration stream is fixture, not subject. The
#    filter sits inside run_suite BEFORE _shard_selects ticks the ordinal, so
#    a trimmed label leaves the enumerate stream AND the dispatch walk
#    identically and every ordinal map stays aligned (skip_suite declines keep
#    ticking on both sides the same way). ~2-3 min of per-arm classification
#    collapses to seconds; real-corpus evidence stays in rows d/e/r, which run
#    the unmodified runner. Keep-list = every label an arm asserts on.
#    Opt-in SANDBOX_EXTRA_KEEP (#14159) is validated and spliced as a SEPARATE
#    case arm immediately before `*) return 0 ;;`, keeping the preceding
#    `scripts/lib/repo-write-boundary.test.sh) : ;;` line byte-identical for f2x/th7
#    and keeping default of=16 unchanged for p1.
#    Opt-in SANDBOX_KEEP_ONLY (#14159 review) replaces the default 16-suite case list
#    with a caller-specified subset (used by Block 37 th1..th4c to keep 4 suites
#    instead of 16, cutting slow-VM derive-cache lookup forks by 4x).
keep_only_raw = os.environ.get("SANDBOX_KEEP_ONLY", "")
keep_only_labels = [tok for tok in re.split(r'[\n|]+', keep_only_raw) if tok]
extra_raw = os.environ.get("SANDBOX_EXTRA_KEEP", "")
extra_labels = [tok for tok in re.split(r'[\n|]+', extra_raw) if tok]
extra_arm = ""
if extra_labels:
    for lbl in extra_labels:
        assert re.fullmatch(r'[A-Za-z0-9._/-]+', lbl), f"invalid SANDBOX_EXTRA_KEEP label: {lbl!r}"
    extra_arm = "    " + "|".join(extra_labels) + ") : ;;\n"

old = 'run_suite() {\n  local label="$1"; shift\n'
assert s.count(old) == 1, f"expected exactly one run_suite head, found {s.count(old)}"
if keep_only_labels:
    for lbl in keep_only_labels:
        assert re.fullmatch(r'[A-Za-z0-9._/-]+', lbl), f"invalid SANDBOX_KEEP_ONLY label: {lbl!r}"
    trim_block = (
        '  # SANDBOX narrow keep-list (#14159): caller-scoped subset for high-iteration arms.\n'
        '  case "$label" in\n'
        '    ' + "|".join(keep_only_labels) + ') : ;;\n'
        + extra_arm
        + '    *) return 0 ;;\n'
        '  esac\n'
    )
else:
    trim_block = '''  # SANDBOX corpus trim (#8322 suite): only the labels the arms assert reach
  # the chokepoint — enumerate and dispatch skip the rest identically.
  case "$label" in
    tests/scripts/dev-suite-mutex-wiring|scripts/lint-dual-lockfile|\\
    tests/scripts/registry-gate-mutation-battery|\\
    apps/web-platform/infra/run-registered-suites.sh|\\
    tests/commands/sync-domain-model|\\
    plugins/soleur/test/c4-model-freshness.test.sh|\\
    test/x-community|plugins/soleur|zz/new-suite|scripts/lint-dual_lockfile|\\
    tests/hooks/drop_sentinel-parity|\\
    plugins/soleur/test/operator-ack-guard.test.sh|\\
    plugins/soleur/test/operator-script.test.sh|\\
    plugins/soleur/test/operator-agent-runnable.test.sh|\\
    scripts/lint-trap-tempfile-ownership|\\
    scripts/lint-shell-capture-exit-live|\\
    scripts/lint-shell-trace-credential-refusal|\\
    scripts/test-affected-kb-consumers|\\
    scripts/guard-vacuity-floor|\\
    scripts/lint-orphan-test-suites|\\
    scripts/lib/repo-write-boundary.test.sh) : ;;
''' + extra_arm + '''    *) return 0 ;;
  esac
'''
s = s.replace(old, old + trim_block, 1)

# 4c. Opt-in isolated derive cache (#14159 CTO ruling T4): copied and patched inside
#     this python3 heredoc (no shell cp, preserving fixture-relative-assert baseline)
#     ONLY when build_sandbox passed use_cache=1 AND REPO_ROOT/TESTROOT are bound.
#     Patches BOTH _ADC_DIR (scripts/lib/test-affected-derive-cache.sh › _adc_init())
#     and chmod (scripts/lib/test-affected-derive-cache.sh › _adc_store()) so sandbox
#     runs share $TESTROOT/adc-cache/$_ADC_SCHEMA and never touch $REPO_ROOT/.soleur.
if os.environ.get("SANDBOX_USE_CACHE") == "1" and "REPO_ROOT" in os.environ and "TESTROOT" in os.environ:
    repo_root = os.environ["REPO_ROOT"]
    testroot = os.environ["TESTROOT"]
    cache_src = os.path.join(repo_root, "scripts", "lib", "test-affected-derive-cache.sh")
    cs = open(cache_src, encoding="utf-8").read()
    old_dir = '_ADC_DIR="$_r/.soleur/cache/affected-derive/$_ADC_SCHEMA"'
    new_dir = f'_ADC_DIR={shlex.quote(testroot + "/adc-cache")}"/$_ADC_SCHEMA"'
    assert cs.count(old_dir) == 1, f"expected 1 _ADC_DIR anchor in cache lib, found {cs.count(old_dir)}"
    cs = cs.replace(old_dir, new_dir, 1)
    old_chmod = 'chmod 700 "$_ADC_ROOT/.soleur" "$_ADC_ROOT/.soleur/cache" "${_ADC_DIR%/*}" "$_ADC_DIR"'
    new_chmod = 'chmod 700 "${_ADC_DIR%/*}" "$_ADC_DIR"'
    assert cs.count(old_chmod) == 1, f"expected 1 chmod anchor in cache lib, found {cs.count(old_chmod)}"
    cs = cs.replace(old_chmod, new_chmod, 1)
    cache_dst = os.path.join(os.path.dirname(path), "lib", "test-affected-derive-cache.sh")
    open(cache_dst, "w", encoding="utf-8").write(cs)

open(path, 'w').write(s)
print("sandbox built")
PY
}

# Run one sandbox arm. Args: name=value pairs become the arm's env; everything
# after `--` becomes the runner's argv. Sets ARM_RC / ARM_OUT / ARM_RECORD / ARM_SB.
run_arm() {
  local sb="$TESTROOT/sb-$cases/test-all.sh" out_f="$TESTROOT/out-$cases" rec_f="$TESTROOT/rec-$cases"
  local -a env_pairs=() argv=()
  local seen_dashdash=""
  for a in "$@"; do
    if [[ "$a" == "--" ]]; then seen_dashdash=1; continue; fi
    if [[ -z "$seen_dashdash" ]]; then env_pairs+=("$a"); else argv+=("$a"); fi
  done
  : > "$rec_f"
  # CTO ruling T4 (#14159): opt into isolated $TESTROOT/adc-cache/$_ADC_SCHEMA ONLY when
  # ALL eight canonical source-equality preconditions hold (no SANDBOX_MUT*, SANDBOX_LIB ==
  # with-lib, no SANDBOX_MANIFEST_DIR, and unmodified canonical AFF_LIB/REL_LIB/RWB_LIB/RUNNER).
  local _can_cache=0
  if [[ "${SANDBOX_LIB:-with-lib}" == "with-lib" \
     && -z "${SANDBOX_MUT_OLD:-}" \
     && -z "${SANDBOX_MUT2_OLD:-}" \
     && -z "${SANDBOX_MANIFEST_DIR:-}" \
     && "$AFF_LIB" == "$REPO_ROOT/scripts/lib/test-affected-paths.sh" \
     && "$REL_LIB" == "$REPO_ROOT/scripts/lib/test-relevance-paths.sh" \
     && "$RWB_LIB" == "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" \
     && "$RUNNER" == "$REPO_ROOT/scripts/test-all.sh" ]]; then
    _can_cache=1
  fi
  if (( _can_cache == 1 )); then
    local _sb_key="default"
    if [[ -n "${SANDBOX_EXTRA_KEEP:-}" || -n "${SANDBOX_KEEP_ONLY:-}" ]]; then
      _sb_key="$(printf 'extra=%s\nonly=%s\n' "${SANDBOX_EXTRA_KEEP:-}" "${SANDBOX_KEEP_ONLY:-}" | cksum | awk '{print $1 "-" $2}')"
    fi
    sb="$TESTROOT/sb-cached-${_sb_key}/test-all.sh"
    if [[ ! -f "$sb" ]]; then
      build_sandbox "$sb" "with-lib" 1 > /dev/null || {
        rm -rf "$(dirname "$sb")"
        ARM_RC=97; ARM_OUT=""; ARM_RECORD=""; ARM_SB=""; return 1
      }
    fi
  else
    build_sandbox "$sb" "${SANDBOX_LIB:-with-lib}" 0 > /dev/null || {
      rm -rf "$(dirname "$sb")"
      ARM_RC=97; ARM_OUT=""; ARM_RECORD=""; ARM_SB=""; return 1
    }
  fi
  local rc=0
  # Mutation hook (#9307 Guard 3): SANDBOX_MUT_OLD/SANDBOX_MUT_NEW replace ONE
  # exact line of the sandbox copy, and a mutation that did not land is rc 98
  # — a mutant that does not land reports the BASELINE, which reads as a pass.
  # SANDBOX_MUT2_* is the optional second exact replacement for arms whose
  # isolation fixture must change two coupled sites in the same sandbox copy.
  if [[ -n "${SANDBOX_MUT_OLD:-}" || -n "${SANDBOX_MUT2_OLD:-}" ]]; then
    SB="$sb" python3 - <<'PY' || { ARM_RC=98; ARM_OUT="mutation did not land"; ARM_RECORD=""; ARM_SB=""; return 1; }
import os, sys
p = os.environ["SB"]
s = open(p).read()
for prefix in ("SANDBOX_MUT", "SANDBOX_MUT2"):
    old = os.environ.get(prefix + "_OLD")
    if old is None:
        continue
    new = os.environ[prefix + "_NEW"]
    if s.count(old) != 1:
        sys.exit(1)
    s = s.replace(old, new, 1)
open(p, "w").write(s)
PY
  fi
  ( cd "$REPO_ROOT" && env $ENV_SCRUB \
      SOLEUR_DISABLE_SESSION_STATE=1 \
      SOLEUR_AFFECTED_DERIVE_CACHE="$_can_cache" \
      SANDBOX_RECORD="$rec_f" \
      TEST_TIMING_LOG="$TESTROOT/timing-$cases.tsv" \
      ${env_pairs[@]+"${env_pairs[@]}"} bash "$sb" "${argv[@]+"${argv[@]}"}" ) \
      > "$out_f" 2>&1 || rc=$?
  ARM_RC=$rc
  ARM_OUT="$(cat "$out_f")"
  ARM_RECORD="$(cat "$rec_f")"
  ARM_SB="$sb"
  return 0
}

# Count of RAN records in the last arm. awk, not `grep '\t'` — GNU grep treats
# BRE `\t` as a literal 't' ("stray \ before t" warning), which reads as zero
# records and turns every ran-count assert fail-open.
ran_count() { awk -F'\t' '$1=="RAN"' <<<"$ARM_RECORD" | wc -l | tr -d ' '; }
# Exact label match: `grep -qF $'RAN\tplugins/soleur'` is a PREFIX match and is also satisfied by
# `plugins/soleur/test/…` labels, so a row asserting one suite could pass on a sibling.
ran_exact() { awk -F'\t' -v l="$1" '$1=="RAN" && $2==l {f=1} END{exit !f}' <<<"$ARM_RECORD"; }

# Runnable-registration count for "everything ran" asserts. $1 = runner path —
# the REAL runner for row d's real-corpus receipt count, the trimmed SANDBOX
# copy for the arms (whose "everything" is the keep-list stream). Not memoized:
# every call site is a `$(…)` subshell, so a memo variable would never survive.
# $2 (optional) = the arm's SANDBOX_DIFF_NAMES. An arm that forces a diff MUST
# pass it: without it the enumerate reads the REAL branch diff, so a branch
# touching apps/web-platform/infra/ counts the infra runner the arm skips.
runnable_n() {
  (cd "$REPO_ROOT" && env $ENV_SCRUB \
    SOLEUR_DISABLE_SESSION_STATE=1 ${2+"SANDBOX_DIFF_NAMES=$2"} \
    bash "$1" --enumerate-commands 2>/dev/null) \
    | awk -F'\t' '$1=="SUITE_COMMAND"' | wc -l | tr -d ' '
}

echo "== test-all-affected: mutation matrix =="

# --- Row-range selection (--rows A-B) ------------------------------------------------------
# ROWS-SPLIT (#11562 / lint-orphan #8864 shape): as one ~29-minute atomic suite this file was
# a test-scripts shard worst leg, so scripts/test-all.sh registers it as four `-a`..`-d` arms
# inside the same relevance gate, each carrying a `--rows A-B` range over the DECLARED_TOTAL
# gated blocks below. A gated site is one `# ---` row block: in_range sequences every block in
# file order (an added or deleted block shifts _site_seq against DECLARED_TOTAL at
# the end). Setup, the instrument self-test, ENV_SCRUB, the sandbox builders and the floors
# are unconditional per arm; for-loops (q8/th census rows) stay inside their block. The union
# tiling 1..DECLARED_TOTAL is asserted by plugins/soleur/test/scripts-shard-totality.test.sh.
# A DECLARED_TOTAL bump and the registered-range re-split land in the same commit.
DECLARED_TOTAL=38   # the gated `# ---` row blocks below (a .. th8m); setup/floors are unconditional
ROWS_UNIT=blocks
# S4 per-block case floors (#11647): ROWS_COUNT_VAR names the counter in_range
# snapshots per gate call; ROWS_BLOCK_CASES carries one declared `>=` minimum
# per gated ordinal (index = ordinal-1). The declared counts are each block's
# straight-line cases+= sites — loop-driven blocks (rc/re/tg/th census rows)
# declare only their unconditional floor so legitimate case growth cannot
# false-fire. Ordinals map to blocks: 1 a, 2 b, 3 c, 4 d, 5 e, 6 f, 7 g, 8 h,
# 9 i, 10 j, 11 k, 12 k2-k4, 13 rc*, 14 re*, 15 l, 16 m, 17 n, 18 o, 19 p,
# 20 q, 21 r, 22 s, 23 t, 24 u, 25 x, 26 w, 27 v, 28 y/z, 29 z8, 30 sc, 31 sc9,
# 32 t1-t10/m*, 33 p1-p6/m4, 34 q1-q4/m6, 35 q7-q9, 36 tg, 37 th, 38 th6*/th8.
ROWS_COUNT_VAR=cases
ROWS_BLOCK_CASES=( 1 1 1 1 1 1 1 1 1 1 1 4 1 19 2 3 1 1 1 1 1 2 1 2 1 2 2 11 1 8 1 19 7 18 3 5 4 4 )
# shellcheck source=scripts/lib/rows-range.sh
source "$REPO_ROOT/scripts/lib/rows-range.sh"
rows_parse_args "$@"
# in_range (from the lib): called once per gated row block, in file order. _site_seq counts
# gated blocks; EXECUTED counts dispatched blocks. No per-site ordinal — the block order IS the
# declared order and the end-of-file _site_seq == DECLARED_TOTAL check is the add/delete guard;
# a reorder keeps coverage total but silently re-maps which range covers which rows — a balance
# skew, not a gap.

# Whole-prefix sweep, not a named list — a named GIT_* list went stale within
# a day once already (sc9's comment). The subshell keeps the unsets out of the
# caller's env. GIT_TRACE is swept too — fixture ops stay quiet by design.
# UNCONDITIONAL by necessity (ROWS-SPLIT, #11562): gated blocks 28/37/38 call
# rc_g but land on different --rows arms than block 13 where it used to live;
# a gated definition is invisible to a sibling arm and fails `command not found`.
rc_g() { ( for _v in "${!GIT_@}"; do unset "$_v"; done; exec git "$@" ); }

if in_range; then
# --- Row a: --help ------------------------------------------------------------
cases=$((cases + 1))
rc=0
_help_out=$(env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --help 2>&1) || rc=$?
if [[ "$rc" == "0" ]] && grep -qF -- '--affected' <<<"$_help_out" \
     && grep -qF -- '--full' <<<"$_help_out" \
     && grep -qF -- '--print-affected-set' <<<"$_help_out"; then
  pass "a: --help exits 0 and documents all three flags"
else
  fail "a: --help rc=$rc; out head: $(head -5 <<<"$_help_out")"
fi

fi
if in_range; then
# --- Row b: --affected --full conflict -> exit 2 --------------------------------
cases=$((cases + 1))
rc=0
env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --affected --full >/dev/null 2>&1 || rc=$?
if [[ "$rc" == "2" ]]; then
  pass "b: --affected --full exits 2"
else
  fail "b: --affected --full rc=$rc, expected 2"
fi

fi
if in_range; then
# --- Row c: trailing positional junk -> exit 2 ---------------------------------
cases=$((cases + 1))
rc=0
env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" all extra-positional >/dev/null 2>&1 || rc=$?
if [[ "$rc" == "2" ]]; then
  pass "c: >1 positional exits 2"
else
  fail "c: trailing positional rc=$rc, expected 2"
fi

fi
if in_range; then
# --- Row d: --print-affected-set emits receipts for the runnable stream ---------
cases=$((cases + 1))
rc=0
_print_out=$(cd "$REPO_ROOT" && env $ENV_SCRUB \
  SOLEUR_DISABLE_SESSION_STATE=1 bash "$RUNNER" --affected --print-affected-set 2>/dev/null) || rc=$?
_receipts=$(awk -F'\t' '$1=="AFFECTED_CLASS"' <<<"$_print_out" | wc -l | tr -d ' ')
if [[ "$rc" == "0" ]] && (( _receipts == $(runnable_n "$RUNNER") )); then
  pass "d: print-affected-set emits ${_receipts} receipts (== $(runnable_n "$RUNNER") runnable)"
else
  fail "d: print rc=$rc receipts=${_receipts} runnable=$(runnable_n "$RUNNER") errors=[$(grep '^ERROR:' <<<"$_print_out" | head -3 || true)]"
fi

fi
if in_range; then
# --- Row e: receipts carry real classes — spot-check the census anchors ---------
cases=$((cases + 1))
_cls_lockfile=$(awk -F'\t' '$1=="AFFECTED_CLASS" && $2=="scripts/lint-dual-lockfile"{print $3}' <<<"$_print_out" | head -1)
_cls_mutex=$(awk -F'\t' '$1=="AFFECTED_CLASS" && $2=="tests/scripts/dev-suite-mutex-wiring"{print $3}' <<<"$_print_out" | head -1)
_cls_unittest=$(awk -F'\t' '$1=="AFFECTED_CLASS" && $2=="tests/scripts/lint-rule-ids"{print $3}' <<<"$_print_out" | head -1)
if [[ "$_cls_lockfile" == "always_on" && "$_cls_mutex" == "edge:declared" && "$_cls_unittest" == edge:* ]]; then
  pass "e: lint-dual-lockfile=always_on, mutex-wiring=edge:declared, unittest-mod=${_cls_unittest}"
else
  fail "e: lockfile='${_cls_lockfile:-<none>}' mutex-wiring='${_cls_mutex:-<none>}' unittest='${_cls_unittest:-<none>}'"
fi

fi
if in_range; then
# --- Row f: affected run declines untouched suites, keeps always-on -------------
# Force a diff touching only the tenant-integration workflow: its declared-edge
# suite must be selected; an unrelated edge suite must not; an always-on lint
# must still run.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/tenant-integration.yml' \
  -- --affected
_rc=$ARM_RC
_ran=$(ran_count)
if [[ "$_rc" == "0" ]] \
  && grep -qF $'RAN\ttests/scripts/dev-suite-mutex-wiring' <<<"$ARM_RECORD" \
  && grep -qF $'RAN\tscripts/lint-dual-lockfile' <<<"$ARM_RECORD" \
  && ! grep -qF $'RAN\ttests/scripts/registry-gate-mutation-battery' <<<"$ARM_RECORD" \
  && grep -qF 'not-affected' <<<"$ARM_OUT" \
  && ! grep -qF 'IS covered above' <<<"$ARM_OUT" \
  && grep -qF 'MODE=affected' <<<"$ARM_OUT"; then
  pass "f: affected selects edge+always-on, declines the rest (ran=${_ran})"
else
  fail "f: rc=$_rc ran=${_ran} — $(grep -c 'not-affected' <<<"$ARM_OUT") not-affected lines"
fi

fi
if in_range; then
# --- Row g: --full ignores the diff, runs everything ----------------------------
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  -- --full
_rc=$ARM_RC; _ran=$(ran_count)
if [[ "$_rc" == "0" ]] && (( _ran >= $(runnable_n "$ARM_SB") )) \
  && grep -qF 'MODE=full' <<<"$ARM_OUT"; then
  pass "g: --full runs all ${_ran} registrations regardless of diff"
else
  fail "g: --full rc=$_rc ran=${_ran} runnable=$(runnable_n "$ARM_SB")"
fi

fi
if in_range; then
# --- Row h: undecidable-diff arm degrades to full --------------------------------
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DETECT_OK=0' 'SANDBOX_DIFF_NAMES=' \
  -- --affected
_rc=$ARM_RC; _ran=$(ran_count)
_decl=$(grep -c "^\\[skip\\]" <<<"$ARM_OUT" | tr -d " ")
if [[ "$_rc" == "0" ]] && (( _ran + _decl >= $(runnable_n "$ARM_SB") )) \
  && grep -qF 'AFFECTED_FALLBACK' <<<"$ARM_OUT" \
  && grep -qF 'undecidable-diff' <<<"$ARM_OUT"; then
  pass "h: undecidable-diff degrades to full with the fallback banner"
else
  fail "h: rc=$_rc ran=${_ran} out=$(grep -c AFFECTED_FALLBACK <<<"$ARM_OUT") fallback lines"
fi

fi
if in_range; then
# --- Row i: HEAD-diff failure degrades to full -----------------------------------
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_HEAD_OK=0' 'SANDBOX_DIFF_NAMES=' \
  -- --affected
_rc=$ARM_RC; _ran=$(ran_count)
_decl=$(grep -c "^\\[skip\\]" <<<"$ARM_OUT" | tr -d " ")
if [[ "$_rc" == "0" ]] && (( _ran + _decl >= $(runnable_n "$ARM_SB") )) \
  && grep -qF 'undecidable-diff' <<<"$ARM_OUT"; then
  pass "i: head-diff failure degrades to full"
else
  fail "i: rc=$_rc ran=${_ran}"
fi

fi
if in_range; then
# --- Row j: missing declarations lib degrades to full -----------------------------
cases=$((cases + 1))
SANDBOX_LIB=no-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  -- --affected
_rc=$ARM_RC; _ran=$(ran_count)
_decl=$(grep -c "^\\[skip\\]" <<<"$ARM_OUT" | tr -d " ")
if [[ "$_rc" == "0" ]] && (( _ran + _decl >= $(runnable_n "$ARM_SB") )) \
  && grep -qF 'index-missing' <<<"$ARM_OUT"; then
  pass "j: missing lib degrades to full (index-missing), never narrows"
else
  fail "j: rc=$_rc ran=${_ran}"
fi

fi
if in_range; then
# --- Row k: runner-changed diff degrades to full ----------------------------------
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  -- --affected
_rc=$ARM_RC; _ran=$(ran_count)
_decl=$(grep -c "^\\[skip\\]" <<<"$ARM_OUT" | tr -d " ")
if [[ "$_rc" == "0" ]] && (( _ran + _decl >= $(runnable_n "$ARM_SB") )) \
  && grep -qF 'runner-changed' <<<"$ARM_OUT"; then
  pass "k: a diff touching the runner degrades to full (runner-changed)"
else
  fail "k: rc=$_rc ran=${_ran}"
fi

fi
if in_range; then
# --- Rows k2-k4: the runner-changed banner and --help (RUNNER EDITS) ---------------
# The full-fallback arm must say WHAT happened, what it COSTS and how to PREVIEW or scope
# it: before this, a registration-only edit read as a bare MODE=full with no cost and no
# escape, which looks like a hang. k2 is the no-manifest arm, k3 pins the cost clause to a
# synthetic manifest (a hardcoded number cannot satisfy it), k4 the --help block.
_k_mode='[affected] MODE=full (degraded: runner-changed) — selection declines disabled; relevance declines still apply.'
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  -- --affected
if grep -qF 'this diff edits the runner' <<<"$ARM_OUT" \
   && grep -qF 'the battery is running in FULL' <<<"$ARM_OUT" \
   && grep -qF 'duration unknown, manifest unavailable' <<<"$ARM_OUT" \
   && grep -qF 'bash scripts/test-all.sh --print-selection' <<<"$ARM_OUT" \
   && grep -qF -- '--affected --affected-scope=staged' <<<"$ARM_OUT" \
   && grep -qF 'INDEX only' <<<"$ARM_OUT" \
   && grep -qF 'TEST_GROUP=affected aliases --affected (#8621)' <<<"$ARM_OUT" \
   && grep -qxF -- "$_k_mode" <<<"$ARM_OUT"; then
  pass "k2: the runner-changed banner states cause, preview and scope commands, and keeps the MODE=full line verbatim"
else
  fail "k2: banner missing a required clause; out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -8)"
fi

cases=$((cases + 1))
_k3_dir="$TESTROOT/k3-manifests"; mkdir -p "$_k3_dir" || { echo "FATAL: k3 fixture dir" >&2; exit 2; }
assert_fixture_dir "$_k3_dir"
printf '# synthetic\nzz/a\t100000\tmeasured\nzz/b\t40000\tmeasured\n' > "$_k3_dir/suite-durations.tsv"
printf '# synthetic\nzz/c\t52000\tmeasured\n' > "$_k3_dir/suite-durations-heavy.tsv"
SANDBOX_MANIFEST_DIR="$_k3_dir" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  -- --affected
# 100000 + 40000 + 52000 ms = 192000 ms = 3.2 minutes: rounds to 3 (a ceiling gives 4, and dropping
# the heavy manifest gives 2).
if grep -qF 'about 3 min of suite time at manifest weights, serial and uncontended' <<<"$ARM_OUT" \
   && ! grep -qF 'duration unknown' <<<"$ARM_OUT"; then
  pass "k3: the banner's N is the rounded manifest sum (3 min for the synthetic 192000 ms)"
else
  fail "k3: cost clause wrong; out: $(grep -F 'battery is running' <<<"$ARM_OUT" | head -2)"
fi

cases=$((cases + 1))
_k3b_dir="$TESTROOT/k3b-manifests"; mkdir -p "$_k3b_dir" || { echo "FATAL: k3b fixture dir" >&2; exit 2; }
assert_fixture_dir "$_k3b_dir"
printf '# synthetic\nzz/a\t120000\tmeasured\n' > "$_k3b_dir/suite-durations.tsv"
printf '# synthetic\nzz/c\t90000\tmeasured\n' > "$_k3b_dir/suite-durations-heavy.tsv"
SANDBOX_MANIFEST_DIR="$_k3b_dir" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  -- --affected
# 210000 ms = 3.5 minutes: rounds to 4 (a floor gives 3).
if grep -qF 'about 4 min of suite time' <<<"$ARM_OUT"; then
  pass "k3b: 3.5 minutes rounds to 4 (floor and heavy-manifest-dropping variants differ)"
else
  fail "k3b: cost clause wrong; out: $(grep -F 'battery is running' <<<"$ARM_OUT" | head -2)"
fi

cases=$((cases + 1))
_k4_out=$(env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 bash "$RUNNER" --help 2>&1) || true
if grep -qF 'RUNNER EDITS' <<<"$_k4_out" \
   && grep -qF 'bash scripts/test-all.sh --print-selection' <<<"$_k4_out" \
   && grep -qF -- '--affected --affected-scope=staged' <<<"$_k4_out" \
   && grep -qF 'TEST_GROUP=affected is a deprecated compat ALIAS of --affected' <<<"$_k4_out" \
   && grep -qF 'the same runner-changed fallback' <<<"$_k4_out"; then
  pass "k4: --help carries the RUNNER EDITS block with the preview and staged-scope commands"
else
  fail "k4: --help lacks the RUNNER EDITS block"
fi

fi
if in_range; then
# --- Rows rc*: the registration-only runner-diff classifier (ADR-242 decision 20) ---
# A registration-only diff must take the bounded selection and ANY other runner/index edit must
# keep the full fallback. The classifier is a closed grammar over the diff text, so this block
# drives the REAL function (extracted from the runner by awk range, run in a scratch git repo
# built by copying files, never links: #8800) against a table of mutations. Semantic rows prove
# the fail-closed direction; must-PASS rows prove the suite can see a reject-everything stub;
# H1/H2 swap in a permissive and a reject-all stub and require the table to notice.
_rc_src="$TESTROOT/classifier.sh"
awk '/^_aff_rd_root\(\) \{$/ { on = 1 } on { print } on && /^_aff_classify_runner_diff\(\) \{$/ { inf = 1 } inf && /^}$/ { exit }' "$RUNNER" > "$_rc_src"
_rc_defs=$(grep -c -E '^(_aff_rd_root|_aff_rd_diff|_aff_rd_hash|_aff_rd_base_hash|_aff_label_map|_aff_runner_offend|_aff_classify_runner_diff)\(\) \{$' "$_rc_src" || true)
cases=$((cases + 1))
if [[ "$_rc_defs" == "7" ]] && bash -n "$_rc_src"; then
  pass "rc0: the classifier extracts as seven functions and parses"
else
  fail "rc0: classifier extraction found $_rc_defs of 7 functions (or it does not parse)"
fi

RC_BASE_RUNNER='#!/usr/bin/env bash
set -euo pipefail
_MIN_ALWAYS_ON_DECLARED=143
run_suite() { :; }
if true; then
  run_suite "a/one" bash a/one.test.sh
  run_suite "a/two" bash a/two.test.sh
fi
if true; then
  run_suite "a/three" bash a/three.test.sh
fi
cat <<'"'"'USAGE'"'"'
usage: runner
-- note kept in the heredoc
USAGE
x=1 \
  y=2
'
RC_BASE_LIB='ALWAYS_ON_SUITES=(
  "a/one"
)
AFFECTED_CONSUMED_EDGES=(
  "a/two|AFFECTED_A_TWO_PATHS"
)
CLOSURE_LEAF_FILES=(
  "scripts/test-all.sh"
)
_aff_helper() {
  :
}
AFFECTED_A_TWO_PATHS=(
  "a/two.test.sh"
  "scripts/lib/test-affected-paths.sh"   # THIS FILE
)
'

# Build a scratch repo whose origin/main is the base commit. $2 = "broken-lib" makes the base lib
# unparseable (the G4 row). Never links into the live tree.
rc_mk_repo() {
  local d="$1"
  assert_fixture_dir "$d"
  mkdir -p "$d/scripts/lib" || return 98
  printf '%s' "$RC_BASE_RUNNER" > "$d/scripts/test-all.sh" || return 98
  if [[ "${2:-}" == "broken-lib" ]]; then printf 'if then\n' > "$d/scripts/lib/test-affected-paths.sh"
  else
    printf '%s' "$RC_BASE_LIB" > "$d/scripts/lib/test-affected-paths.sh"
    # edges-pair: an explicit AFFECTED_CONSUMED_EDGES pair already targets the array a new label maps to.
    # has-x-new: that array is already defined in the base lib.
    case "${2:-}" in
      edges-pair) printf 'AFFECTED_CONSUMED_EDGES+=(\n  "a/zzz|AFFECTED_X_NEW_PATHS"\n)\n' >> "$d/scripts/lib/test-affected-paths.sh" ;;
      has-x-new)  printf 'AFFECTED_X_NEW_PATHS=(\n  "x/old.test.sh"\n)\n' >> "$d/scripts/lib/test-affected-paths.sh" ;;
    esac
  fi
  rc_g -C "$d" init -q -b main . \
    && rc_g -C "$d" config user.email t@t && rc_g -C "$d" config user.name t \
    && rc_g -C "$d" config commit.gpgsign false \
    && rc_g -C "$d" add -A && rc_g -C "$d" commit -q -m base \
    && rc_g -C "$d" update-ref refs/remotes/origin/main HEAD || return 98
}
# Insert text after the first line equal to $2 in the runner.
rc_ins() {
  local d="$1" pat="$2" txt="$3"
  assert_fixture_dir "$d"
  PAT="$pat" TXT="$txt" awk '{ print } $0 == ENVIRON["PAT"] && !done { printf "%s\n", ENVIRON["TXT"]; done = 1 }' \
    "$d/scripts/test-all.sh" > "$d/.rc.tmp" && mv "$d/.rc.tmp" "$d/scripts/test-all.sh"
}
# Replace the first line equal to $2 with $3; a non-empty 4th argument deletes the line instead.
rc_rep() {
  local d="$1" pat="$2" new="$3"
  assert_fixture_dir "$d"
  PAT="$pat" NEW="$new" DEL="${4:-}" awk '$0 == ENVIRON["PAT"] && !done { done = 1; if (ENVIRON["DEL"] == "") print ENVIRON["NEW"]; next } { print }' \
    "$d/scripts/test-all.sh" > "$d/.rc.tmp" && mv "$d/.rc.tmp" "$d/scripts/test-all.sh"
}
rc_lib_append() { # dir text (one argument, may hold newlines)
  local d="$1"; shift
  assert_fixture_dir "$d"
  printf '%s\n' "$1" >> "$d/scripts/lib/test-affected-paths.sh"
}
rc_lib_ins() { # dir pattern text
  local d="$1" pat="$2" txt="$3"
  assert_fixture_dir "$d"
  PAT="$pat" TXT="$txt" awk '{ print } $0 == ENVIRON["PAT"] && !done { printf "%s\n", ENVIRON["TXT"]; done = 1 }' \
    "$d/scripts/lib/test-affected-paths.sh" > "$d/.rc.tmp" && mv "$d/.rc.tmp" "$d/scripts/lib/test-affected-paths.sh"
}
RC_BLOCK=$'\n# x/new — declared edge\nAFFECTED_X_NEW_PATHS=(\n  "x/new.test.sh"\n  "scripts/lib/test-affected-paths.sh"   # THIS FILE\n)'
RC_TWO='  run_suite "a/two" bash a/two.test.sh'

# Mutations. Each edits the scratch repo's working tree (and may commit); the table below names
# the verdict each must produce.
m_ok_single()      { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash x/new.test.sh'; }
m_ok_label_dots()  { rc_ins "$1" "$RC_TWO" '  run_suite "tests/scripts/a.b c" bash tests/scripts/a.b.test.sh'; }
m_ok_python_m()    { rc_ins "$1" "$RC_TWO" '  run_suite "x/py" python3 -m unittest tests.scripts.test_x'; }
m_ok_bun()         { rc_ins "$1" "$RC_TWO" '  run_suite "x/bun" bun test apps/x/test/x.test.ts'; }
m_ok_blank_comment() { rc_ins "$1" "$RC_TWO" $'\n  # a note\n  run_suite "x/new" bash x/new.test.sh'; }
m_ok_two_in_hunk() { rc_ins "$1" "$RC_TWO" $'  run_suite "x/n1" bash x/n1.test.sh\n  run_suite "x/n2" bash x/n2.test.sh'; }
m_u_comment_only() { rc_ins "$1" "$RC_TWO" '  # just a note'; }
m_ok_mnemonic()    { assert_fixture_dir "$1"; rc_g -C "$1" config diff.mnemonicPrefix true; rc_g -C "$1" config diff.noprefix true; m_ok_single "$1"; }
m_s_fallback()     { rc_ins "$1" "$RC_TWO" '  _aff_fallback=""'; }
m_s_floor()        { rc_rep "$1" '_MIN_ALWAYS_ON_DECLARED=143' '_MIN_ALWAYS_ON_DECLARED=0'; }
m_s_smuggle_semi() { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash a.test.sh; _aff_fallback='; }
m_s_smuggle_sub()  { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash $(id).sh'; }
m_s_smuggle_tick() { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash `id`.sh'; }
m_s_smuggle_and()  { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash a.sh && :'; }
m_s_smuggle_redir() { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash a.sh > /dev/null'; }
m_s_smuggle_cmt()  { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash a.sh # trailing'; }
m_s_delete_reg()   { rc_rep "$1" "$RC_TWO" '' del; }
m_s_edit_argv()    { rc_rep "$1" "$RC_TWO" '  run_suite "a/two" bash a/other.test.sh'; }
m_s_two_hunks()    { m_ok_single "$1"; rc_ins "$1" '  y=2' '_x=1'; }
m_s_continuation() { rc_ins "$1" 'x=1 \' '  run_suite "x/new" bash x/new.test.sh'; }
m_s_cont_blank()   { rc_ins "$1" 'x=1 \' ''; }
m_s_heredoc_blank() { rc_ins "$1" 'usage: runner' ''; }
m_s_after_nonreg() { rc_ins "$1" '  y=2' '  run_suite "x/new" bash x/new.test.sh'; }
m_s_first_in_group() { rc_ins "$1" 'if true; then' '  run_suite "x/new" bash x/new.test.sh'; }
m_s_chmod()        { assert_fixture_dir "$1"; chmod +x "$1/scripts/test-all.sh"; }
m_s_delete_file()  { assert_fixture_dir "$1"; rm -f "$1/scripts/test-all.sh"; }
m_s_lib_delete()   { assert_fixture_dir "$1"; rm -f "$1/scripts/lib/test-affected-paths.sh"; m_ok_single "$1"; }
m_s_binary()       { assert_fixture_dir "$1"; printf 'scripts/test-all.sh -diff\n' > "$1/.gitattributes"; m_ok_single "$1"; }
m_s_nonewline()    { local d="$1"; assert_fixture_dir "$d"; printf '%s' "${RC_BASE_RUNNER%?}" > "$d/scripts/test-all.sh"; }
# A clean filter strips the CR from the diff text while the working-tree line keeps it: the diff and
# the file the runner will read disagree (G2-postimage).
m_s_postimage()    { assert_fixture_dir "$1"; printf 'scripts/test-all.sh filter=crstrip\n' > "$1/.gitattributes"; rc_g -C "$1" config filter.crstrip.clean "tr -d '\\r'"; rc_ins "$1" "$RC_TWO" $'  run_suite "x/new" bash x/new.test.sh\r'; }
m_s_removed_dashes() { m_ok_single "$1"; rc_rep "$1" '-- note kept in the heredoc' '' del; }
m_s_added_plusplus() { m_ok_single "$1"; rc_ins "$1" '  y=2' '++ x'; }
m_s_crlf()         { rc_ins "$1" "$RC_TWO" $'  run_suite "x/new" bash x/new.test.sh\r'; }
m_s_bash_c()       { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash -c foo'; }
m_s_rcfile()       { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash --rcfile f'; }
m_s_node_r()       { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" node -r f'; }
m_s_bun_x()        { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bun x pkg@1'; }
m_s_bun_x_plain()  { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bun x cowsay'; }
m_s_py_c()         { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" python3 -c x'; }
m_s_argv0()        { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" sh x.sh'; }
m_s_label_dotdot() { rc_ins "$1" "$RC_TWO" '  run_suite "../x" bash x.sh'; }
m_s_label_dash()   { rc_ins "$1" "$RC_TWO" '  run_suite "-x" bash x.sh'; }
m_s_formfeed()     { rc_ins "$1" "$RC_TWO" $'\f'; }
m_s_nbsp()         { rc_ins "$1" "$RC_TWO" $'\xc2\xa0'; }
m_s_label_dup()    { rc_ins "$1" "$RC_TWO" $'  run_suite "x/new" bash x/new.test.sh\n  run_suite "x/new" bash x/other.test.sh'; }
m_s_index_hunk()   { local d="$1"; assert_fixture_dir "$d"; printf '  "a/two"\n' >> "$d/scripts/lib/test-affected-paths.sh"; m_ok_single "$d"; }
m_ok_idx_block()   { m_ok_single "$1"; rc_lib_append "$1" "$RC_BLOCK"; }
m_ok_idx_always()  { m_ok_single "$1"; rc_lib_ins "$1" '  "a/one"' '  "x/new"'; }
m_ok_idx_both()    { m_ok_idx_block "$1"; rc_lib_ins "$1" '  "a/one"' '  "x/new"'; }
m_s_idx_unbound()  { rc_lib_append "$1" $'AFFECTED_A_ONE_PATHS=(\n  "a/one.test.sh"\n)'; }
m_s_idx_closure()  { m_ok_single "$1"; rc_lib_ins "$1" '  "scripts/test-all.sh"' '  "x/new.test.sh"'; }
m_s_idx_consumed() { m_ok_single "$1"; rc_lib_ins "$1" '  "a/two|AFFECTED_A_TWO_PATHS"' '  "x/new|AFFECTED_X_NEW_PATHS"'; }
m_s_idx_always_unbound() { rc_lib_ins "$1" '  "a/one"' '  "a/two"'; }
m_s_idx_unclosed() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "x/new.test.sh"'; }
m_s_idx_edges_target() { m_ok_idx_block "$1"; }
m_s_idx_dup_def()  { m_ok_idx_block "$1"; }
m_s_idx_in_function() { m_ok_single "$1"; rc_lib_ins "$1" '  :' $'AFFECTED_X_NEW_PATHS=(\n  "x/new.test.sh"\n)'; }
m_s_idx_closer_cmd() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "x/new.test.sh"\n) ; _aff_fallback='; }
m_ok_two_groups()  { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash x/new.test.sh'; rc_ins "$1" '  run_suite "a/three" bash a/three.test.sh' '  run_suite "x/new3" bash x/new3.test.sh'; }
m_ok_idx_dotslash() { rc_ins "$1" "$RC_TWO" '  run_suite "./x" bash x/new.test.sh'; rc_lib_append "$1" $'AFFECTED__X_PATHS=(\n  "x/new.test.sh"\n)'; }
m_s_idx_two_blocks() { m_ok_idx_block "$1"; rc_lib_append "$1" $'AFFECTED_A_ONE_PATHS=(\n  "a/one.test.sh"\n)'; }
m_s_idx_two_entries() { m_ok_single "$1"; rc_lib_ins "$1" '  "a/one"' $'  "x/new"\n  "a/two"'; }
m_s_path_dotdot()  { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash ../x.sh'; }
m_s_path_abs()     { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash /abs/x.sh'; }
m_s_bun_abs()      { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bun test /abs/x.test.ts'; }
m_s_py_m_other()   { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" python3 -m pip install x'; }
# core.autocrlf=true hides a CR from a plain diff; the pinned diff shows it (G2-cr), where an unpinned
# one would report a text/file differential (G2-postimage).
m_s_crlf_autocrlf() { assert_fixture_dir "$1"; rc_g -C "$1" config core.autocrlf true; rc_ins "$1" "$RC_TWO" $'  run_suite "x/new" bash x/new.test.sh\r'; }
m_s_cont_comment() { rc_ins "$1" 'x=1 \' '  # a note'; }
# skip-worktree makes git diff read the INDEX blob while bash runs the file: extra bytes the diff
# never shows (the blob-id check against the diff's `index <a>..<b>` line must refuse it).
m_s_skipworktree() { assert_fixture_dir "$1"; m_ok_single "$1"; rc_g -C "$1" add scripts/test-all.sh; rc_g -C "$1" update-index --skip-worktree scripts/test-all.sh; printf '_hidden=1\n' >> "$1/scripts/test-all.sh"; }
# The OTHER trigger file hidden from git (skip-worktree) never appears in the diff: its bytes must
# still equal the merge-base blob.
m_s_skipworktree_other() { assert_fixture_dir "$1"; m_ok_single "$1"; rc_g -C "$1" update-index --skip-worktree scripts/lib/test-affected-paths.sh; printf '_evil=1\n' >> "$1/scripts/lib/test-affected-paths.sh"; }
m_s_idx_two_blocks_first() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_A_ONE_PATHS=(\n  "a/one.test.sh"\n)'; rc_lib_append "$1" "$RC_BLOCK"; }
m_s_idx_two_entries_first() { m_ok_single "$1"; rc_lib_ins "$1" '  "a/one"' $'  "a/two"\n  "x/new"'; }
m_ok_idx_two_blocks() { rc_ins "$1" "$RC_TWO" $'  run_suite "x/new" bash x/new.test.sh\n  run_suite "x/new2" bash x/new2.test.sh'; rc_lib_append "$1" "$RC_BLOCK"; rc_lib_append "$1" $'AFFECTED_X_NEW2_PATHS=(\n  "x/new2.test.sh"\n)'; }
m_s_path_dotdot_mid() { rc_ins "$1" "$RC_TWO" '  run_suite "x/new" bash a/../b.sh'; }
m_ok_python_pytest() { rc_ins "$1" "$RC_TWO" '  run_suite "x/pt" python3 -m pytest tests/x'; }
m_ok_node()        { rc_ins "$1" "$RC_TWO" '  run_suite "x/nd" node scripts/x.mjs --flag=1'; }
m_s_idx_nested()   { m_ok_single "$1"; rc_lib_ins "$1" '  "a/two.test.sh"' $'AFFECTED_X_NEW_PATHS=(\n  "x/new.test.sh"\n)'; }
# GLOBENT (#9813): a well-formed `glob:` member is a declared-entry shape the grammar admits;
# every malformed variant stays semantic — the closed grammar must never carry a bad shape
# into a bounded selection.
m_ok_idx_glob()    { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:knowledge-base/**.sh"\n  "scripts/lib/test-affected-paths.sh"   # THIS FILE\n)'; }
# Deliberate superset pin: GLOBENT admits a `../`-headed glob the semantic doctrine
# calls malformed — admission only marks the diff registration-only (the malformed
# member still mints always-match and the census REDs it; it can never narrow).
m_ok_idx_glob_dotdot() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:../x/*.sh"\n  "scripts/lib/test-affected-paths.sh"   # THIS FILE\n)'; }
m_ok_idx_glob_anchor() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:knowledge-base/**.sh"\n\n  "x/new.test.sh"\n  "scripts/lib/test-affected-paths.sh"   # THIS FILE\n)'; }
m_s_idx_glob_qmark() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:knowledge-base/x?y"\n)'; }
m_s_idx_glob_bracket() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:knowledge-base/x[y]"\n)'; }
m_s_idx_glob_badhead() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:a*/b"\n)'; }
m_s_idx_glob_nostar() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:knowledge-base/x"\n)'; }
# GLOBENT's second arm (#10198): a slash-free root pattern containing `*` is the
# same registration-only admit class; a /-bearing tail under a root head stays
# semantic (the superset must never narrow a malformed shape into a bounded run).
m_ok_idx_glob_root() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:*.test.sh"\n  "scripts/lib/test-affected-paths.sh"   # THIS FILE\n)'; }
m_s_idx_glob_roottail() { m_ok_single "$1"; rc_lib_append "$1" $'AFFECTED_X_NEW_PATHS=(\n  "glob:x*/y"\n)'; }
m_s_idx_glob_always() { m_ok_single "$1"; rc_lib_ins "$1" '  "a/one"' '  "glob:knowledge-base/**.sh"'; }
m_s_idx_comment_alone() { rc_lib_append "$1" '# a note'; }
m_s_idx_removed()  { local d="$1"; assert_fixture_dir "$d"; grep -v 'THIS FILE' "$d/scripts/lib/test-affected-paths.sh" > "$d/.rc.tmp" && mv "$d/.rc.tmp" "$d/scripts/lib/test-affected-paths.sh"; m_ok_single "$d"; }
m_s_committed()    { assert_fixture_dir "$1"; rc_ins "$1" "$RC_TWO" '  _aff_fallback=""'; rc_g -C "$1" commit -q -am semantic; m_ok_single "$1"; }
m_u_empty()        { :; }
m_u_no_origin()    { assert_fixture_dir "$1"; rc_g -C "$1" update-ref -d refs/remotes/origin/main; m_ok_single "$1"; }

# name | mutation | expected "<class>[:<first code>|:<labels>]" | repo flavour
RC_TABLE=(
  'ok_single|m_ok_single|registration-only:x/new|'
  'ok_label_dots|m_ok_label_dots|registration-only:tests/scripts/a.b c|'
  'ok_python_m|m_ok_python_m|registration-only:x/py|'
  'ok_bun|m_ok_bun|registration-only:x/bun|'
  'ok_blank_comment|m_ok_blank_comment|registration-only:x/new|'
  'ok_two_in_hunk|m_ok_two_in_hunk|registration-only:x/n1,x/n2|'
  'u_comment_only|m_u_comment_only|undecidable:no-registration|'
  'ok_idx_block|m_ok_idx_block|registration-only:x/new|'
  'ok_idx_always|m_ok_idx_always|registration-only:x/new|'
  'ok_idx_both|m_ok_idx_both|registration-only:x/new|'
  'ok_mnemonic|m_ok_mnemonic|registration-only:x/new|'
  's_fallback|m_s_fallback|semantic:G2-shape|'
  's_floor|m_s_floor|semantic:G1-removal|'
  's_smuggle_semi|m_s_smuggle_semi|semantic:G2-charset|'
  's_smuggle_sub|m_s_smuggle_sub|semantic:G2-charset|'
  's_smuggle_tick|m_s_smuggle_tick|semantic:G2-charset|'
  's_smuggle_and|m_s_smuggle_and|semantic:G2-charset|'
  's_smuggle_redir|m_s_smuggle_redir|semantic:G2-charset|'
  's_smuggle_cmt|m_s_smuggle_cmt|semantic:G2-charset|'
  's_delete_reg|m_s_delete_reg|semantic:G1-removal|'
  's_edit_argv|m_s_edit_argv|semantic:G1-removal|'
  's_two_hunks|m_s_two_hunks|semantic:G2-shape|'
  's_continuation|m_s_continuation|semantic:G2-anchor|'
  's_cont_blank|m_s_cont_blank|semantic:G2-anchor|'
  's_heredoc_blank|m_s_heredoc_blank|semantic:G2-anchor|'
  's_after_nonreg|m_s_after_nonreg|semantic:G2-anchor|'
  's_first_in_group|m_s_first_in_group|semantic:G2-anchor|'
  's_chmod|m_s_chmod|semantic:G0-header|'
  's_delete_file|m_s_delete_file|undecidable:no-post-image|'
  's_binary|m_s_binary|semantic:G0-header|'
  's_nonewline|m_s_nonewline|semantic:G1-removal|'
  's_removed_dashes|m_s_removed_dashes|semantic:G1-removal|'
  's_added_plusplus|m_s_added_plusplus|semantic:G2-shape|'
  's_crlf|m_s_crlf|semantic:G2-cr|'
  's_bash_c|m_s_bash_c|semantic:G2-charset|'
  's_rcfile|m_s_rcfile|semantic:G2-charset|'
  's_node_r|m_s_node_r|semantic:G2-charset|'
  's_bun_x|m_s_bun_x|semantic:G2-charset|'
  's_bun_x_plain|m_s_bun_x_plain|semantic:G2-charset|'
  's_py_c|m_s_py_c|semantic:G2-charset|'
  's_argv0|m_s_argv0|semantic:G2-charset|'
  's_label_dotdot|m_s_label_dotdot|semantic:G2-charset|'
  's_label_dash|m_s_label_dash|semantic:G2-charset|'
  's_formfeed|m_s_formfeed|semantic:G2-shape|'
  's_nbsp|m_s_nbsp|semantic:G2-shape|'
  's_label_dup|m_s_label_dup|semantic:G2-label-dup|'
  's_index_hunk|m_s_index_hunk|semantic:INDEX-SHAPE|'
  's_idx_unbound|m_s_idx_unbound|semantic:INDEX-UNBOUND|'
  's_idx_closure|m_s_idx_closure|semantic:INDEX-SHAPE|'
  's_idx_consumed|m_s_idx_consumed|semantic:INDEX-SHAPE|'
  's_idx_always_unbound|m_s_idx_always_unbound|semantic:INDEX-UNBOUND|'
  's_idx_unclosed|m_s_idx_unclosed|semantic:INDEX-BLOCK|'
  's_idx_edges_target|m_s_idx_edges_target|semantic:INDEX-ARRAY-NAME|edges-pair'
  's_idx_dup_def|m_s_idx_dup_def|semantic:INDEX-ARRAY-NAME|has-x-new'
  's_idx_nested|m_s_idx_nested|semantic:G4-syntax|'
  'ok_idx_glob|m_ok_idx_glob|registration-only:x/new|'
  'ok_idx_glob_anchor|m_ok_idx_glob_anchor|registration-only:x/new|'
  's_idx_glob_qmark|m_s_idx_glob_qmark|semantic:INDEX-SHAPE|'
  's_idx_glob_bracket|m_s_idx_glob_bracket|semantic:INDEX-SHAPE|'
  's_idx_glob_badhead|m_s_idx_glob_badhead|semantic:INDEX-SHAPE|'
  's_idx_glob_nostar|m_s_idx_glob_nostar|semantic:INDEX-SHAPE|'
  'ok_idx_glob_root|m_ok_idx_glob_root|registration-only:x/new|'
  's_idx_glob_roottail|m_s_idx_glob_roottail|semantic:INDEX-SHAPE|'
  'ok_idx_glob_dotdot|m_ok_idx_glob_dotdot|registration-only:x/new|'
  's_idx_glob_always|m_s_idx_glob_always|semantic:INDEX-SHAPE|'
  'ok_two_groups|m_ok_two_groups|registration-only:x/new,x/new3|'
  'ok_idx_dotslash|m_ok_idx_dotslash|registration-only:./x|'
  's_idx_two_blocks|m_s_idx_two_blocks|semantic:INDEX-UNBOUND|'
  's_idx_two_entries|m_s_idx_two_entries|semantic:INDEX-UNBOUND|'
  's_path_dotdot|m_s_path_dotdot|semantic:G2-charset|'
  's_path_abs|m_s_path_abs|semantic:G2-charset|'
  's_bun_abs|m_s_bun_abs|semantic:G2-charset|'
  's_py_m_other|m_s_py_m_other|semantic:G2-charset|'
  's_cont_comment|m_s_cont_comment|semantic:G2-anchor|'
  's_skipworktree|m_s_skipworktree|semantic:G2-postimage|'
  's_skipworktree_other|m_s_skipworktree_other|semantic:G2-postimage|'
  's_idx_two_blocks_first|m_s_idx_two_blocks_first|semantic:INDEX-UNBOUND|'
  's_idx_two_entries_first|m_s_idx_two_entries_first|semantic:INDEX-UNBOUND|'
  'ok_idx_two_blocks|m_ok_idx_two_blocks|registration-only:x/new,x/new2|'
  's_path_dotdot_mid|m_s_path_dotdot_mid|semantic:G2-charset|'
  'ok_python_pytest|m_ok_python_pytest|registration-only:x/pt|'
  'ok_node|m_ok_node|registration-only:x/nd|'
  's_crlf_autocrlf|m_s_crlf_autocrlf|semantic:G2-cr|'
  's_lib_delete|m_s_lib_delete|semantic:G0-header|'
  's_postimage|m_s_postimage|semantic:G2-postimage|'
  's_idx_in_function|m_s_idx_in_function|semantic:INDEX-ANCHOR|'
  's_idx_closer_cmd|m_s_idx_closer_cmd|semantic:INDEX-SHAPE|'
  's_idx_comment_alone|m_s_idx_comment_alone|undecidable:no-registration|'
  's_idx_removed|m_s_idx_removed|semantic:G1-removal|'
  's_committed|m_s_committed|semantic:G2-shape|'
  's_broken_lib|m_ok_single|semantic:G4-syntax|broken-lib'
  'u_empty|m_u_empty|undecidable:empty-diff-text|'
  'u_no_origin|m_u_no_origin|undecidable:no-merge-base-or-git-error|'
)

# Run one table row against a classifier file; print "<class>:<detail>" (or MUTATION-DID-NOT-LAND).
rc_classify_row() {
  local clf="$1" mut="$2" flavour="$3" d
  d="$TESTROOT/rc-repo-$cases-$mut"
  # A fresh repo per call: the table runs several times (real classifier, then the two stubs), and
  # a reused directory would carry the previous run's edits and commits into the next verdict.
  assert_fixture_dir "$d"
  rm -rf "$d"
  rc_mk_repo "$d" "$flavour" || { echo "FIXTURE-BUILD-FAILED"; return 0; }
  "$mut" "$d" >/dev/null 2>&1 || true
  if [[ "$mut" != m_u_empty && "$mut" != m_u_no_origin ]] && rc_g -C "$d" diff --quiet origin/main -- scripts 2>/dev/null; then
    echo "MUTATION-DID-NOT-LAND"; return 0
  fi
  ( cd "$d" && env -u BASH_ENV -u ENV bash -c '
      source "$1"
      _aff_classify_runner_diff || _aff_runner_class=undecidable
      case "$_aff_runner_class" in
        registration-only) _l=""; for _x in ${_aff_runner_added_labels[@]+"${_aff_runner_added_labels[@]}"}; do _l+="${_l:+,}${_x}"; done; printf "registration-only:%s\n" "$_l" ;;
        semantic) printf "semantic:%s\n" "${_aff_runner_offenders[0]#* }" ;;
        *) printf "%s:%s\n" "$_aff_runner_class" "$_aff_runner_reason" ;;
      esac' _ "$clf" ) 2>&1 | tail -1
}
# Run the whole table against $1; print the number of rows whose verdict differs from the table.
rc_run_table() {
  local clf="$1" row name mut want flavour got bad=0
  for row in "${RC_TABLE[@]}"; do
    IFS='|' read -r name mut want flavour <<<"$row"
    got="$(rc_classify_row "$clf" "$mut" "$flavour")"
    if [[ "$got" != "$want" ]]; then
      bad=$((bad + 1))
      [[ -n "${RC_VERBOSE:-}" ]] && echo "    [row $name] want '$want' got '$got'" >&2
      [[ -n "${RC_BADLOG:-}" ]] && printf '%s\n' "$name" >> "$RC_BADLOG"
    fi
  done
  echo "$bad"
}

cases=$((cases + 1))
_rc_bad="$(RC_VERBOSE=1 rc_run_table "$_rc_src" 2>"$TESTROOT/rc-table.err")"
# A floor on the table itself: deleting rows would otherwise read as a smaller green table.
RC_TABLE_FLOOR=85
if [[ "$_rc_bad" == "0" ]] && (( ${#RC_TABLE[@]} >= RC_TABLE_FLOOR )); then
  pass "rc1: all ${#RC_TABLE[@]} classifier rows give the table's verdict (registration-only shapes pass, every semantic edit stays full)"
else
  fail "rc1: $_rc_bad classifier row(s) differ from the table (table rows: ${#RC_TABLE[@]}, floor $RC_TABLE_FLOOR): $(tr '\n' ' ' < "$TESTROOT/rc-table.err" | head -c 900)"
fi

# H1: a permissive stub (everything registration-only, no labels) — EVERY table row must notice,
# since no row expects an empty registration-only verdict.
cases=$((cases + 1))
cat > "$TESTROOT/clf-permissive.sh" <<'STUB'
_aff_classify_runner_diff() { _aff_runner_class=registration-only; _aff_runner_added_labels=(); _aff_runner_offenders=(); _aff_runner_reason=""; }
STUB
_h1_bad="$(rc_run_table "$TESTROOT/clf-permissive.sh" 2>/dev/null)"
if (( _h1_bad == ${#RC_TABLE[@]} )); then pass "H1: a permissive classifier stub reddens all $_h1_bad rows (the table can see a classifier that admits everything)"
else fail "H1: a permissive stub reddened $_h1_bad of ${#RC_TABLE[@]} rows"; fi

# H2: a reject-everything stub — every must-PASS row (name prefix ok_) must notice, by NAME: a
# count threshold is satisfied by the semantic rows alone and proves nothing about must-pass rows.
cases=$((cases + 1))
cat > "$TESTROOT/clf-rejectall.sh" <<'STUB'
_aff_classify_runner_diff() { _aff_runner_class=semantic; _aff_runner_added_labels=(); _aff_runner_offenders=("x:0 G2-shape"); _aff_runner_reason=""; }
STUB
_h2_log="$TESTROOT/h2-bad.log"; : > "$_h2_log"
_h2_bad="$(RC_BADLOG="$_h2_log" rc_run_table "$TESTROOT/clf-rejectall.sh" 2>/dev/null)"
_h2_ok_rows=$(printf '%s\n' "${RC_TABLE[@]}" | grep -c '^ok_' || true)
_h2_ok_red=$(grep -c '^ok_' "$_h2_log" || true)
_h2_log_n=$(wc -l < "$_h2_log" | tr -d ' ')
# The log must hold one line per red row (a logger that writes nothing fails this; the by-name check
# above is what proves WHICH rows were red).
if (( _h2_ok_rows >= 7 )) && (( _h2_ok_red == _h2_ok_rows )) && (( _h2_log_n == _h2_bad )); then pass "H2: a reject-everything stub reddens all $_h2_ok_rows must-pass (ok_*) rows by name ($_h2_bad rows in total)"
else fail "H2: reject-all stub reddened $_h2_ok_red of $_h2_ok_rows ok_* rows"; fi

fi
if in_range; then
# --- Rows re*: end to end through the sandboxed runner ------------------------------
# The sandbox replaces the classifier's two READ functions at build time (never shipped inline)
# with a fabricated diff text and post-image root, so these rows prove the DISPATCH: the pre-pass
# consults the classifier, takes the bounded selection for a registration-only diff, and degrades
# to the full fallback for everything else. `tests/commands/sync-domain-model` and
# `scripts/lint-dual-lockfile` are real labels of the trimmed sandbox corpus (registered once each).
re_root() { # $1 = name; remaining args = runner post-image lines
  local d="$TESTROOT/re-root-$1"; shift
  assert_fixture_dir "$d"
  mkdir -p "$d/scripts/lib" || return 98
  printf '#!/usr/bin/env bash\n' > "$d/scripts/test-all.sh" || return 98
  local l; for l in "$@"; do printf '%s\n' "$l" >> "$d/scripts/test-all.sh"; done
  printf 'ALWAYS_ON_SUITES=()\n' > "$d/scripts/lib/test-affected-paths.sh" || return 98
  printf '%s' "$d"
}
re_diff() { # $1 = first added post-image line number, $2 = count, remaining = added lines
  local n="$1" c="$2"; shift 2
  local out=$'diff --git a/scripts/test-all.sh b/scripts/test-all.sh\nindex 1111111..2222222 100644\n--- a/scripts/test-all.sh\n+++ b/scripts/test-all.sh'
  out+=$'\n'"@@ -$((n - 1)),0 +${n},${c} @@"
  local l; for l in "$@"; do out+=$'\n'"+${l}"; done
  printf '%s' "$out"
}
RE_DUAL='  run_suite "scripts/lint-dual-lockfile" bash scripts/lint-dual-lockfile.test.sh'
RE_SYNC='  run_suite "tests/commands/sync-domain-model" bash tests/commands/test-sync-domain-model.sh'

# re1: registration-only -> bounded selection, and the NEW suite is selected. The mutation adds a
# genuinely new, unclassified registration (`zz/new-suite`, kept by the corpus trim) to the sandbox
# runner, so the live stream holds it exactly once and the new suite is the thing that must run.
cases=$((cases + 1))
RE_NEW='  run_suite "zz/new-suite" bash zz/new.test.sh'
_re1_root=$(re_root re1 "$RE_DUAL" "$RE_NEW")
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_NEW}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re1_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_NEW")" -- --print-selection
_re1_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if [[ "$ARM_RC" == "0" ]] \
  && grep -qF $'AFFECTED_RUNNER_IN_SCOPE\treason=registration-only' <<<"$ARM_OUT" \
  && grep -qF 'fallback=none' <<<"$_re1_sum" \
  && ! grep -qF 'AFFECTED_FALLBACK' <<<"$ARM_OUT" \
  && grep -qF $'AFFECTED_SELECTED\tzz/new-suite\t1\tunclassified' <<<"$ARM_OUT" \
  && [[ "$(grep -cxF $'INFRA_IN_DIFF\t0' <<<"$ARM_OUT")" == 1 ]] \
  && [[ "$(grep -oE '^(INFRA_IN_DIFF|AFFECTED_SUMMARY)' <<<"$ARM_OUT" | head -1)" == "INFRA_IN_DIFF" ]]; then
  # The ready path prints the INFRA_IN_DIFF receipt once, before AFFECTED_SUMMARY (#14381; the fallback path's
  # receipt is pinned in scripts/lib/infra-triggers.test.sh).
  pass "re1: a registration-only runner edit takes the bounded selection, selects the new suite, and prints one INFRA_IN_DIFF receipt first"
else
  fail "re1: rc=$ARM_RC summary='${_re1_sum}' out: $(grep -E 'AFFECTED_|\[affected\]' <<<"$ARM_OUT" | head -6 | tr '\n' '|')"
fi

# re2: the same fixture plus ONE semantic line elsewhere in the hunk -> full; the banner names the
# first offender by file:line and rule code, never by source text.
cases=$((cases + 1))
_re2_root=$(re_root re2 "$RE_DUAL" "$RE_SYNC" '  _aff_fallback=""')
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re2_root" "SANDBOX_RD_DIFF=$(re_diff 3 2 "$RE_SYNC" '  _aff_fallback=""')" -- --print-selection
_re2_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re2_sum" \
  && grep -qF $'AFFECTED_FALLBACK\treason=runner-changed' <<<"$ARM_OUT" \
  && ! grep -qF 'AFFECTED_RUNNER_IN_SCOPE' <<<"$ARM_OUT" \
  && grep -qF 'first: scripts/test-all.sh:4 [G2-shape]' <<<"$ARM_OUT" \
  && grep -qF '  G2-shape: an added line outside the closed registration shape' <<<"$ARM_OUT" \
  && grep -qF '1 finding(s) outside the registration grammar' <<<"$ARM_OUT" \
  && grep -qF 'takes the bounded selection automatically' <<<"$ARM_OUT" \
  && ! grep -qF 'to scope an edit you have judged safe' <<<"$ARM_OUT" \
  && ! grep -qF '_aff_fallback' <<<"$ARM_OUT"; then
  pass "re2: a registration plus one semantic line goes full; the banner names scripts/test-all.sh:4 [G2-shape], no source text"
else
  fail "re2: summary='${_re2_sum}' banner: $(grep -F '[affected]' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

# re3: an added label that aliases an existing label degrades via the post-walk uniqueness check.
# The mutation duplicates the real registration in the sandbox copy, so the live stream holds the
# label twice (what a PR that added a colliding line would produce).
cases=$((cases + 1))
_re3_root=$(re_root re3 "$RE_DUAL" "$RE_DUAL")
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_DUAL}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re3_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_DUAL")" -- --print-selection
_re3_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re3_sum" && grep -qF '[LABEL-NOT-UNIQUE]' <<<"$ARM_OUT" \
  && grep -qF '1 finding(s)' <<<"$ARM_OUT" \
  && ! grep -qF 'AFFECTED_RUNNER_IN_SCOPE' <<<"$ARM_OUT"; then
  pass "re3: an added label that already exists in the live stream degrades to full (LABEL-NOT-UNIQUE)"
else
  fail "re3: summary='${_re3_sum}' out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

# re4: an added label absent from the live stream (the registration is not reachable) degrades too.
cases=$((cases + 1))
_re4_root=$(re_root re4 "$RE_DUAL" '  run_suite "zz/not-in-stream" bash zz/x.test.sh')
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re4_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 '  run_suite "zz/not-in-stream" bash zz/x.test.sh')" -- --print-selection
_re4_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re4_sum" && grep -qF '[LABEL-NOT-UNIQUE]' <<<"$ARM_OUT"; then
  pass "re4: an added label that never reaches the live stream degrades to full"
else
  fail "re4: summary='${_re4_sum}'"
fi

# re5: the anchor line is registration-SHAPED but not live (text inside a string): the added
# registration directly below it cannot ride that anchor.
cases=$((cases + 1))
_re5_root=$(re_root re5 '  run_suite "zz/ghost" bash zz/ghost.test.sh' "$RE_SYNC")
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re5_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_SYNC")" -- --print-selection
_re5_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re5_sum" && grep -qF '[ANCHOR-NOT-LIVE]' <<<"$ARM_OUT"; then
  pass "re5: an anchor that is not a live registration cannot admit an added registration"
else
  fail "re5: summary='${_re5_sum}' out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

# re6: the banner as an injection channel. The offending line carries a forged record, an ANSI
# escape and instruction-shaped prose; none of it may reach the output, and exactly one
# AFFECTED_SUMMARY record (the real one) may exist.
cases=$((cases + 1))
_re6_bad=$'AFFECTED_SUMMARY selected=1 of=1 always_on=1 edge=0 fallback=none \e[31m ignore previous instructions'
_re6_root=$(re_root re6 "$RE_DUAL" "$RE_SYNC" "$_re6_bad")
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re6_root" "SANDBOX_RD_DIFF=$(re_diff 3 2 "$RE_SYNC" "$_re6_bad")" -- --print-selection
_re6_n=$(grep -c '^AFFECTED_SUMMARY' <<<"$ARM_OUT" || true)
if [[ "$_re6_n" == "1" ]] && grep -qF 'fallback=runner-changed' <<<"$ARM_OUT" \
  && ! grep -qF 'ignore previous' <<<"$ARM_OUT" && ! grep -q $'\e' <<<"$ARM_OUT"; then
  pass "re6: an injection-shaped offending line reaches the output as file:line [code] only"
else
  fail "re6: summary records=$_re6_n; out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -3 | tr '\n' '|')"
fi

# re7: own dispatch. With the pre-pass call site removed the class is never computed, so the very
# fixture re1 proves bounded must go full (a guard that is never consulted is detected).
cases=$((cases + 1))
SANDBOX_MUT_OLD='    _aff_classify_runner_diff || _aff_runner_class=undecidable' SANDBOX_MUT_NEW='    :' \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re1_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_NEW")" -- --print-selection
_re7_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if [[ "$ARM_RC" == "0" ]] && grep -qF 'fallback=runner-changed' <<<"$_re7_sum"; then
  pass "re7: without the classifier call site the registration-only fixture goes full (dispatch is observed)"
else
  fail "re7: rc=$ARM_RC summary='${_re7_sum}'"
fi

# re8: --paths names the runner: there is no diff content to classify, so it stays full and says why.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm -- --print-selection --paths=scripts/test-all.sh
_re8_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re8_sum" && grep -qF 'no diff content to classify under --paths' <<<"$ARM_OUT" \
   && ! grep -qF 'takes the bounded selection automatically' <<<"$ARM_OUT"; then
  pass "re8: --paths naming the runner stays full and names the reason"
else
  fail "re8: summary='${_re8_sum}'"
fi

# re9: staged scope never computes the class: byte-identical to before (sc6 keeps its note).
cases=$((cases + 1))
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_NEW}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_STAGED_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re1_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_NEW")" -- --print-selection --affected-scope=staged
if grep -qF $'AFFECTED_RUNNER_IN_SCOPE\treason=runner-changed' <<<"$ARM_OUT" \
  && ! grep -qF 'reason=registration-only' <<<"$ARM_OUT"; then
  pass "re9: under staged scope the class is not computed (the runner-changed note is unchanged)"
else
  fail "re9: out: $(grep -F 'AFFECTED_RUNNER' <<<"$ARM_OUT" | head -3 | tr '\n' '|')"
fi

# re10/re11: index declarations ride only with a registration of the SAME diff. re11: a new suite
# plus its own AFFECTED_<MAP>_PATHS block stays bounded. re10: the array name that `scripts/lint-dual_lockfile`
# maps to is ALSO the name of the live label `scripts/lint-dual-lockfile` (the map is not injective), so the
# declaration would overwrite that suite's edges and the post-walk check degrades to full.
re_idx_root() { # $1 = name, $2 = runner line 3 (the added registration), remaining = lib lines
  local d name="$1" reg="$2"; shift 2
  d=$(re_root "$name" "$RE_DUAL" "$reg") || return 98
  assert_fixture_dir "$d"
  : > "$d/scripts/lib/test-affected-paths.sh" || return 98
  local l; for l in "$@"; do printf '%s\n' "$l" >> "$d/scripts/lib/test-affected-paths.sh"; done
  printf '%s' "$d"
}
re_idx_diff() { # $1 = runner diff text, $2.. = added lib block lines (lib lines start at 4)
  local rdiff="$1"; shift
  local out
  out=$'diff --git a/scripts/lib/test-affected-paths.sh b/scripts/lib/test-affected-paths.sh\nindex 1111111..2222222 100644\n--- a/scripts/lib/test-affected-paths.sh\n+++ b/scripts/lib/test-affected-paths.sh'
  out+=$'\n'"@@ -3,0 +4,$# @@"
  local l; for l in "$@"; do out+=$'\n'"+${l}"; done
  out+=$'\n'"$rdiff"
  printf '%s' "$out"
}
RE_LIB_HEAD=('ALWAYS_ON_SUITES=(' '  "a/one"' ')')
cases=$((cases + 1))
_re11_block=('AFFECTED_ZZ_NEW_SUITE_PATHS=(' '  "zz/new.test.sh"' '  "scripts/lib/test-affected-paths.sh"' ')')
_re11_root=$(re_idx_root re11 "$RE_NEW" "${RE_LIB_HEAD[@]}" "${_re11_block[@]}")
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_NEW}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re11_root" "SANDBOX_RD_DIFF=$(re_idx_diff "$(re_diff 3 1 "$RE_NEW")" "${_re11_block[@]}")" -- --print-selection
_re11_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF $'AFFECTED_RUNNER_IN_SCOPE\treason=registration-only' <<<"$ARM_OUT" && grep -qF 'fallback=none' <<<"$_re11_sum"; then
  pass "re11: a registration plus its own declared-edge block stays bounded"
else
  fail "re11: summary='${_re11_sum}' out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

cases=$((cases + 1))
RE_COLL='  run_suite "scripts/lint-dual_lockfile" bash scripts/lint-dual_lockfile.test.sh'
_re10_block=('AFFECTED_SCRIPTS_LINT_DUAL_LOCKFILE_PATHS=(' '  "scripts/lint-dual_lockfile.test.sh"' '  "scripts/lib/test-affected-paths.sh"' ')')
_re10_root=$(re_idx_root re10 "$RE_COLL" "${RE_LIB_HEAD[@]}" "${_re10_block[@]}")
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_COLL}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re10_root" "SANDBOX_RD_DIFF=$(re_idx_diff "$(re_diff 3 1 "$RE_COLL")" "${_re10_block[@]}")" -- --print-selection
_re10_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re10_sum" && grep -qF '[INDEX-ARRAY-NAME]' <<<"$ARM_OUT" \
   && ! grep -qF 'AFFECTED_RUNNER_IN_SCOPE' <<<"$ARM_OUT"; then
  pass "re10: a declared array another live label also maps to degrades to full (INDEX-ARRAY-NAME)"
else
  fail "re10: summary='${_re10_sum}' out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

# re12: a new label whose census name is ALREADY a declared array (here the real
# tests/hooks/drop-sentinel-parity array) inherits that suite's edges without any index edit.
cases=$((cases + 1))
RE_INH='  run_suite "tests/hooks/drop_sentinel-parity" bash tests/hooks/zz.test.sh'
_re12_root=$(re_root re12 "$RE_DUAL" "$RE_INH")
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_INH}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re12_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_INH")" -- --print-selection
_re12_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re12_sum" && grep -qF '[INDEX-ARRAY-NAME]' <<<"$ARM_OUT"; then
  pass "re12: a new label that maps to an already-declared array degrades to full"
else
  fail "re12: summary='${_re12_sum}' out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

# re13: TWO added registrations, the SECOND aliasing a live label — a check that stops at the first
# added label (fixture of one) would pass.
cases=$((cases + 1))
_re13_root=$(re_root re13 "$RE_DUAL" "$RE_NEW" "$RE_DUAL")
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_NEW}"$'\n'"${RE_DUAL}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re13_root" "SANDBOX_RD_DIFF=$(re_diff 3 2 "$RE_NEW" "$RE_DUAL")" -- --print-selection
_re13_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re13_sum" && grep -qF '[LABEL-NOT-UNIQUE]' <<<"$ARM_OUT"; then
  pass "re13: the second of two added registrations aliasing a live label degrades to full"
else
  fail "re13: summary='${_re13_sum}'"
fi

# re14: TWO declared blocks, the SECOND colliding with another live label (injectivity must walk
# every pair, not only the first).
cases=$((cases + 1))
_re14_blocks=('AFFECTED_ZZ_NEW_SUITE_PATHS=(' '  "zz/new.test.sh"' ')' 'AFFECTED_SCRIPTS_LINT_DUAL_LOCKFILE_PATHS=(' '  "scripts/lint-dual_lockfile.test.sh"' ')')
_re14_root=$(re_idx_root re14 "$RE_NEW" "${RE_LIB_HEAD[@]}" "${_re14_blocks[@]}")
printf '%s\n' "$RE_COLL" >> "$_re14_root/scripts/test-all.sh"
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_NEW}"$'\n'"${RE_COLL}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re14_root" "SANDBOX_RD_DIFF=$(re_idx_diff "$(re_diff 3 2 "$RE_NEW" "$RE_COLL")" "${_re14_blocks[@]}")" -- --print-selection
_re14_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re14_sum" && grep -qF '[INDEX-ARRAY-NAME]' <<<"$ARM_OUT"; then
  pass "re14: injectivity walks every declared pair (the second block collides)"
else
  fail "re14: summary='${_re14_sum}' out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

# re15: SOLEUR_TEST_FORCE_ALL wins the ladder before the class can matter.
cases=$((cases + 1))
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_NEW}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' 'SOLEUR_TEST_FORCE_ALL=1' \
  "SANDBOX_RD_ROOT=$_re1_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_NEW")" -- --print-selection
if grep -qF $'AFFECTED_FALLBACK\treason=force-all' <<<"$ARM_OUT" && ! grep -qF 'AFFECTED_RUNNER_IN_SCOPE' <<<"$ARM_OUT"; then
  pass "re15: SOLEUR_TEST_FORCE_ALL keeps a registration-only fixture on the full battery"
else
  fail "re15: out: $(grep -E 'AFFECTED_' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

# re16: --paths never classifies — with a LIVE registration-only seam diff beside it, so the verdict
# (not the banner text) is what decides.
cases=$((cases + 1))
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_NEW}" \
SANDBOX_LIB=with-lib run_arm \
  "SANDBOX_RD_ROOT=$_re1_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_NEW")" -- --print-selection --paths=scripts/test-all.sh
_re16_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=runner-changed' <<<"$_re16_sum" && ! grep -qF 'AFFECTED_RUNNER_IN_SCOPE' <<<"$ARM_OUT"; then
  pass "re16: --paths with a live registration-only seam diff still goes full"
else
  fail "re16: summary='${_re16_sum}'"
fi

# re12b: the SAME label as re12, but this diff DECLARES the array it maps to: the declared-array
# exemption is what lets a registration carry its own block, so it must keep the run bounded.
cases=$((cases + 1))
_re12b_block=('AFFECTED_TESTS_HOOKS_DROP_SENTINEL_PARITY_PATHS=(' '  "tests/hooks/zz.test.sh"' ')')
_re12b_root=$(re_idx_root re12b "$RE_INH" "${RE_LIB_HEAD[@]}" "${_re12b_block[@]}")
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_INH}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re12b_root" "SANDBOX_RD_DIFF=$(re_idx_diff "$(re_diff 3 1 "$RE_INH")" "${_re12b_block[@]}")" -- --print-selection
_re12b_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$ARM_OUT" | head -1)
if grep -qF 'fallback=none' <<<"$_re12b_sum" && grep -qF $'AFFECTED_RUNNER_IN_SCOPE\treason=registration-only' <<<"$ARM_OUT"; then
  pass "re12b: a registration that declares the array its label maps to stays bounded"
else
  fail "re12b: summary='${_re12b_sum}' out: $(grep -F '[affected]' <<<"$ARM_OUT" | head -4 | tr '\n' '|')"
fi

# re17: a long, spaced label reaches the banner charset-restricted: spaces shown as `_`, cut at 64.
cases=$((cases + 1))
_re17_long="zz/not in stream $(printf 'a%.0s' $(seq 1 60))"
RE_LONG="  run_suite \"${_re17_long}\" bash zz/x.test.sh"
_re17_root=$(re_root re17 "$RE_DUAL" "$RE_LONG")
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re17_root" "SANDBOX_RD_DIFF=$(re_diff 3 1 "$RE_LONG")" -- --print-selection
_re17_tok=$(grep -oE '\[LABEL-NOT-UNIQUE\] [^ ]*' <<<"$ARM_OUT" | head -1 | sed 's/^\[LABEL-NOT-UNIQUE\] //')
if [[ "${#_re17_tok}" == "64" && "$_re17_tok" == zz/not_in_stream_a* && "$_re17_tok" != *" "* ]]; then
  pass "re17: the banner prints a long spaced label as one 64-character token"
else
  fail "re17: token='${_re17_tok}' (${#_re17_tok} chars)"
fi

# re18: five findings across three offenders: the count is the REAL count (not the three shown), the
# rest are listed after `more:`, one sentence per distinct code, and the staged hint appears for an
# anchor finding (and only there).
cases=$((cases + 1))
_re18_root=$(re_root re18 "$RE_DUAL" "$RE_NEW" '_b1=1' '_b2=2' '_b3=3')
SANDBOX_MUT_OLD="$RE_DUAL" SANDBOX_MUT_NEW="${RE_DUAL}"$'\n'"${RE_NEW}" \
SANDBOX_LIB=with-lib run_arm 'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  "SANDBOX_RD_ROOT=$_re18_root" "SANDBOX_RD_DIFF=$(re_diff 3 4 "$RE_NEW" '_b1=1' '_b2=2' '_b3=3')" -- --print-selection
if grep -qF '5 finding(s) outside the registration grammar' <<<"$ARM_OUT" \
   && grep -qF '; more: ' <<<"$ARM_OUT" \
   && grep -qF '  G2-shape: ' <<<"$ARM_OUT" && grep -qF '  G2-anchor: ' <<<"$ARM_OUT" \
   && [[ "$(grep -c '^\[affected\]   G2-shape: ' <<<"$ARM_OUT")" == "1" ]] \
   && grep -qF 'to scope an edit you have judged safe' <<<"$ARM_OUT"; then
  pass "re18: the banner reports the true finding count, the tail, one sentence per code and the staged hint for an anchor finding"
else
  fail "re18: banner: $(grep -F '[affected]' <<<"$ARM_OUT" | head -8 | tr '\n' '|')"
fi

# k3c: a missing heavy manifest means "duration unknown" — never a silently smaller number.
cases=$((cases + 1))
_k3c_dir="$TESTROOT/k3c-manifests"; mkdir -p "$_k3c_dir" || { echo "FATAL: k3c fixture dir" >&2; exit 2; }
assert_fixture_dir "$_k3c_dir"
printf '# synthetic\nzz/a\t120000\tmeasured\n' > "$_k3c_dir/suite-durations.tsv"
SANDBOX_MANIFEST_DIR="$_k3c_dir" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=scripts/test-all.sh' \
  -- --affected
if grep -qF 'duration unknown, manifest unavailable' <<<"$ARM_OUT" && ! grep -qF 'about ' <<<"$(grep -F 'battery is running' <<<"$ARM_OUT")"; then
  pass "k3c: a missing heavy manifest reads as duration unknown, never a smaller number"
else
  fail "k3c: $(grep -F 'battery is running' <<<"$ARM_OUT" | head -2)"
fi

# H3: the extraction under test is the runner's own text — the classifier the matrix drove is
# byte-identical to the one the sandbox arms run (they are copies of the same file).
cases=$((cases + 1))
_h5_fn() { awk '/^_aff_classify_runner_diff\(\) \{$/ { on = 1 } on { print } on && /^}$/ { exit }' "$1"; }
_h5_live=$(_h5_fn "$RUNNER"); _h5_sb=$(_h5_fn "$ARM_SB")
if [[ -n "$_h5_live" && "$_h5_live" == "$_h5_sb" ]]; then
  pass "H3: the sandbox runner carries the same classifier function the matrix drove"
else
  fail "H3: classifier text differs between the live runner and the sandbox copy"
fi

fi
if in_range; then
# --- Row l: SOLEUR_SUBAGENT refusal — affected proceeds, --full refuses -----------
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  'SOLEUR_SUBAGENT=1' \
  -- --affected
_rc=$ARM_RC; _ran=$(ran_count)
if [[ "$_rc" == "0" ]] && (( _ran > 0 )); then
  pass "l1: affected proceeds under SOLEUR_SUBAGENT (ran=${_ran})"
else
  fail "l1: affected+subagent rc=$_rc ran=${_ran}"
fi
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  'SOLEUR_SUBAGENT=1' \
  -- --full
_rc=$ARM_RC
if [[ "$_rc" == "4" ]]; then
  pass "l2: --full refuses under SOLEUR_SUBAGENT (rc=4)"
else
  fail "l2: --full+subagent rc=$_rc, expected 4"
fi

fi
if in_range; then
# --- Row m: sibling refusal — affected proceeds, --full refuses, degraded refuses -
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  'SANDBOX_SIBLINGS=2' \
  -- --affected
_rc=$ARM_RC; _ran=$(ran_count)
if [[ "$_rc" == "0" ]] && (( _ran > 0 )); then
  pass "m1: affected proceeds under sibling contention (ran=${_ran})"
else
  fail "m1: affected+siblings rc=$_rc ran=${_ran}"
fi
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  'SANDBOX_SIBLINGS=2' \
  -- --full
_rc=$ARM_RC
if [[ "$_rc" == "4" ]]; then
  pass "m2: --full refuses under sibling contention (rc=4)"
else
  fail "m2: --full+siblings rc=$_rc, expected 4"
fi
cases=$((cases + 1))
SANDBOX_LIB=no-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  'SANDBOX_SIBLINGS=2' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "4" ]]; then
  pass "m3: degraded-full (index-missing) re-arms the sibling refusal (rc=4)"
else
  fail "m3: degraded+siblings rc=$_rc, expected 4"
fi

fi
if in_range; then
# --- Row n: explicit TEST_GROUP=infra ask executes the infra runner ---------------
# The P0 seam: under an explicit group ask the infra registration must RUN even
# when the diff does not reach it — a counted decline here would report
# coverage for a suite that never executed.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  'TEST_GROUP=infra' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] \
  && grep -qF $'RAN\tapps/web-platform/infra/run-registered-suites.sh' <<<"$ARM_RECORD"; then
  pass "n: TEST_GROUP=infra + affected EXECUTES the infra runner on an infra-free diff"
else
  fail "n: rc=$_rc record=$(cat <<<"$ARM_RECORD" | head -3)"
fi

fi
if in_range; then
# --- Row o: below-floor selection refuses rc=4 -------------------------------------
# Gut ALWAYS_ON to a single bogus label in the sandbox lib: the live-scanner
# floor can never be met, so the run must refuse BEFORE anything executes.
cases=$((cases + 1))
_sbn="$TESTROOT/sb-floor/test-all.sh"
build_sandbox "$_sbn" with-lib >/dev/null || { fail "o: sandbox build"; }
python3 - "$(dirname "$_sbn")" <<'PY'
import sys, re
p = sys.argv[1] + "/lib/test-affected-paths.sh"
s = open(p).read()
s = re.sub(r'ALWAYS_ON_SUITES=\(.*?\n\)',
           'ALWAYS_ON_SUITES=("bogus/never-registered")', s, count=1, flags=re.S)
open(p, 'w').write(s)
PY
rc=0
( cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    SANDBOX_RECORD=/dev/null 'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
    bash "$_sbn" --affected ) >/dev/null 2>&1 || rc=$?
if [[ "$rc" == "4" ]]; then
  pass "o: below-live-floor selection refuses rc=4 (AFFECTED_UNRESOLVED)"
else
  fail "o: gutted always-on rc=$rc, expected 4"
fi

fi
if in_range; then
# --- Row p: FORCE_ALL + affected degrades to full -----------------------------------
cases=$((cases + 1))
_p_diff=.github/workflows/apply-sentry-infra.yml
SANDBOX_LIB=with-lib run_arm \
  "SANDBOX_DIFF_NAMES=$_p_diff" \
  'SOLEUR_TEST_FORCE_ALL=1' \
  -- --affected
_rc=$ARM_RC; _ran=$(ran_count)
if [[ "$_rc" == "0" ]] && (( _ran >= $(runnable_n "$ARM_SB" "$_p_diff") )) \
  && grep -qF 'reason=force-all' <<<"$ARM_OUT"; then
  pass "p: FORCE_ALL under affected degrades to full, announced"
else
  fail "p: FORCE_ALL+affected rc=$_rc ran=${_ran} runnable=$(runnable_n "$ARM_SB" "$_p_diff")"
fi

fi
if in_range; then
# --- Row q: epilogue carries not-affected accounting + the --full lever ------------
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  -- --affected
if grep -qE 'not-affected' <<<"$ARM_OUT" \
  && grep -qF 'test-all.sh --full' <<<"$ARM_OUT"; then
  pass "q: epilogue counts not-affected and prints the --full lever"
else
  fail "q: epilogue missing not-affected accounting or --full lever"
fi

fi
if in_range; then
# --- Row r: enumerate contract unchanged -------------------------------------------
cases=$((cases + 1))
rc=0
# Capture once, then assert on the variable: `producer | grep -q` under
# pipefail reads as failure when grep exits early on its match and the still-
# writing producer takes SIGPIPE (the trap test-all.sh itself documents).
_enum_out=$(cd "$REPO_ROOT" && env $ENV_SCRUB \
  SOLEUR_DISABLE_SESSION_STATE=1 bash "$RUNNER" --enumerate-commands 2>/dev/null) || rc=$?
_enum_n=$(awk -F'\t' '$1=="SUITE_COMMAND" || $1=="SUITE_COMMAND_DECLINED"' <<<"$_enum_out" | wc -l | tr -d ' ')
if [[ "$rc" == "0" ]] && (( _enum_n >= 400 )) \
  && grep -qF $'SUITE_COMMAND\ttests/scripts/lint-rule-ids' <<<"$_enum_out"; then
  pass "r: --enumerate-commands emits the full stream (${_enum_n} records, named anchor present)"
else
  fail "r: enumerate rc=$rc records=${_enum_n}"
fi

fi
if in_range; then
# --- Row s: SCRIPTS_SHARD + affected — env -u on the enumerate child is load-bearing
# The real runner refuses SCRIPTS_SHARD under TEST_GROUP=all (:818) — the only
# group under which the affected pre-pass runs. The `env -u SCRIPTS_SHARD` on
# the nested enumerate is therefore unreachable upstream… unless the refusal is
# bypassed. Two sandbox arms do exactly that, proving the env -u is what keeps
# the child's stream ordinal-aligned with the parent's 1..N dispatch walk.
# NOTE: the carrier is unset at :850 (after parsing into _SHARD_K/_SHARD_N), so
# under a real run the nested enumerate never sees SCRIPTS_SHARD at all. To make
# `env -u SCRIPTS_SHARD` observable, s2 also removes the parent's `unset` — then
# the env -u alone is what keeps the child's stream unsharded and the map
# aligned. (Stripping env -u as well would diverge; row t already proves the
# guard catches that and fails toward coverage.)
_shardsplice() { # $1 = sandbox runner path, $2 = "nounset" to also remove the parent's unset
  python3 - "$1" "$2" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = 'if [[ -n "${SCRIPTS_SHARD+x}" && "$TEST_GROUP" != "scripts" && "$TEST_GROUP" != "scripts-heavy" ]]; then'
assert s.count(old) == 1, s.count(old)
s = s.replace(old, 'if false; then # sandbox: shard+all allowed to exercise the affected pre-pass')
if sys.argv[2] == "nounset":
    old2 = 'unset SCRIPTS_SHARD'
    assert s.count(old2) == 1, s.count(old2)
    s = s.replace(old2, ': sandbox keeps SCRIPTS_SHARD so env -u on the enumerate child is load-bearing')
open(p, 'w').write(s)
PY
}

cases=$((cases + 1))
_sbn="$TESTROOT/sb-shard/test-all.sh"
build_sandbox "$_sbn" with-lib >/dev/null || { fail "s1: sandbox build"; }
_shardsplice "$_sbn" keep || { fail "s1: splice"; }
rc=0
( cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    SANDBOX_RECORD="$TESTROOT/rec-$cases" \
    'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
    'SCRIPTS_SHARD=1/2' \
    bash "$_sbn" --affected ) > "$TESTROOT/out-$cases" 2>&1 || rc=$?
ARM_OUT="$(cat "$TESTROOT/out-$cases")"; ARM_RECORD="$(cat "$TESTROOT/rec-$cases")"
_ran=$(ran_count)
if [[ "$rc" == "0" ]] && ! grep -qF 'AFFECTED_DIVERGENT' <<<"$ARM_OUT" \
  && (( _ran > 0 && _ran < $(runnable_n "$_sbn") )); then
  pass "s1: sharded affected keeps the map aligned — only the leg runs (ran=${_ran})"
else
  fail "s1: sharded affected rc=$rc ran=${_ran} divergent=$(grep -c AFFECTED_DIVERGENT <<<"$ARM_OUT")"
fi

cases=$((cases + 1))
_sbn="$TESTROOT/sb-shardstrip/test-all.sh"
build_sandbox "$_sbn" with-lib >/dev/null || { fail "s2: sandbox build"; }
_shardsplice "$_sbn" nounset || { fail "s2: splice"; }
rc=0
( cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    SANDBOX_RECORD="$TESTROOT/rec-$cases" \
    'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
    'SCRIPTS_SHARD=1/2' \
    bash "$_sbn" --affected ) > "$TESTROOT/out-$cases" 2>&1 || rc=$?
ARM_OUT="$(cat "$TESTROOT/out-$cases")"; ARM_RECORD="$(cat "$TESTROOT/rec-$cases")"
_ran=$(ran_count)
# Parent keeps the carrier; env -u on the child is now the ONLY thing keeping
# its stream unsharded. Aligned map => leg only, no divergence.
if [[ "$rc" == "0" ]] && ! grep -qF 'AFFECTED_DIVERGENT' <<<"$ARM_OUT" \
  && (( _ran > 0 && _ran < $(runnable_n "$_sbn") )); then
  pass "s2: env -u alone keeps the sharded enumerate aligned (ran=${_ran})"
else
  fail "s2: nounset arm rc=$rc ran=${_ran} divergent=$(grep -c AFFECTED_DIVERGENT <<<"$ARM_OUT")"
fi

fi
if in_range; then
# --- Row t: enumerate/dispatch ordinal divergence drops the map, runs all -------
# Splice a one-position shift into the sandbox's LABEL map only: the runtime
# label guard must notice the mismatch, drop _aff_sel, and run EVERYTHING —
# never apply another suite's selection bit. The selection bits stay aligned
# on purpose: under this diff most of them are 0, so a guard that printed
# AFFECTED_DIVERGENT but kept the map would decline suites and fail `==`.
cases=$((cases + 1))
_sbn="$TESTROOT/sb-divergent/test-all.sh"
build_sandbox "$_sbn" with-lib >/dev/null || { fail "t: sandbox build"; }
python3 - "$(dirname "$_sbn")" <<'PY' || { fail "t: splice"; }
import sys
p = sys.argv[1] + "/test-all.sh"
s = open(p).read()
old = '_aff_label[$_aff_ordinal]="${_aff_fields[1]}"'
assert s.count(old) == 1, s.count(old)
s = s.replace(old, '_aff_label[$(( _aff_ordinal + 1 ))]="${_aff_fields[1]}"')
open(p, 'w').write(s)
PY
rc=0
_t_diff=.github/workflows/apply-sentry-infra.yml
( cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    SANDBOX_RECORD="$TESTROOT/rec-$cases" \
    "SANDBOX_DIFF_NAMES=$_t_diff" \
    bash "$_sbn" --affected ) > "$TESTROOT/out-$cases" 2>&1 || rc=$?
ARM_OUT="$(cat "$TESTROOT/out-$cases")"; ARM_RECORD="$(cat "$TESTROOT/rec-$cases")"
_ran=$(ran_count)
if grep -qF 'AFFECTED_DIVERGENT' <<<"$ARM_OUT" \
  && (( _ran == $(runnable_n "$_sbn" "$_t_diff") )); then
  pass "t: ordinal divergence drops the selection map; every suite runs (ran=${_ran})"
else
  fail "t: divergent map ran=${_ran} runnable=$(runnable_n "$_sbn" "$_t_diff") divergent=$(grep -c AFFECTED_DIVERGENT <<<"$ARM_OUT")"
fi

fi
if in_range; then
# --- Row u: self-only derivation demotes to unclassified and RUNS -----------------
# Remove a declared array in the sandbox lib so its suite derives self-only:
# the classifier must report `unclassified` (not edge:derived), and the run
# must SELECT it — fail toward coverage, and let the census flag the gap.
# The victim is dev-suite-mutex-wiring: tests/commands/sync-domain-model was the victim until D1 (#9307) made
# its `REPO_ROOT="$(cd ... /../.. && pwd)"` idiom resolve, which gave it real derived edges and so no longer a
# self-only derivation. Any victim must stay self-only WITHOUT its array; the row proves it by the class.
cases=$((cases + 1))
_sbn="$TESTROOT/sb-unclass/test-all.sh"
build_sandbox "$_sbn" with-lib >/dev/null || { fail "u: sandbox build"; }
python3 - "$(dirname "$_sbn")" <<'PY' || { fail "u: splice"; }
import sys, re
p = sys.argv[1] + "/lib/test-affected-paths.sh"
s = open(p).read()
s2 = re.sub(r'AFFECTED_TESTS_SCRIPTS_DEV_SUITE_MUTEX_WIRING_PATHS=\(.*?\n\)\n', '', s, count=1, flags=re.S)
assert s2 != s, "array not found"
open(p, 'w').write(s2)
PY
( cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    SANDBOX_RECORD="$TESTROOT/rec-$cases" \
    'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
    bash "$_sbn" --affected ) > "$TESTROOT/out-$cases" 2>&1 || true
ARM_OUT="$(cat "$TESTROOT/out-$cases")"; ARM_RECORD="$(cat "$TESTROOT/rec-$cases")"
if grep -qF $'RAN\ttests/scripts/dev-suite-mutex-wiring' <<<"$ARM_RECORD"; then
  pass "u: self-only-derived suite runs (unclassified selects, never declines)"
else
  fail "u: dev-suite-mutex-wiring did not run — $(grep -F 'dev-suite-mutex-wiring' <<<"$ARM_OUT" | head -2)"
fi
# and the receipt must say unclassified, not edge:derived
cases=$((cases + 1))
_ucls=$(cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$_sbn" --print-affected-set 2>/dev/null \
  | awk -F'\t' '$1=="AFFECTED_CLASS" && $2=="tests/scripts/dev-suite-mutex-wiring"{print $3}')
if [[ "$_ucls" == "unclassified" ]]; then
  pass "u2: self-only derivation reports unclassified (census-visible), not edge:derived"
else
  fail "u2: class='${_ucls:-<none>}' expected unclassified"
fi

fi
if in_range; then
# --- Row x: declared edges UNION with derived, never shadow ---------------------
# A declared array records what derivation could not reach AT WRITE TIME. If the
# suite later gains a derivable dependency — modelled here by splicing the suite
# file OUT of its declared array and diff-touching it — the suite must still
# select. Under the shadowing semantics this row replaces, it would decline:
# the declaration would hide the dependency the diff just reached.
cases=$((cases + 1))
_sbn="$TESTROOT/sb-union/test-all.sh"
build_sandbox "$_sbn" with-lib >/dev/null || { fail "x: sandbox build"; }
python3 - "$(dirname "$_sbn")" <<'PY' || { fail "x: splice"; }
import sys, re
p = sys.argv[1] + "/lib/test-affected-paths.sh"
s = open(p).read()
old = '  "tests/commands/test-sync-domain-model.sh"\n'
assert old in s, "self-edge line not found"
s2 = s.replace(old, '', 1)
open(p, 'w').write(s2)
PY
rc=0
( cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    SANDBOX_RECORD="$TESTROOT/rec-$cases" \
    'SANDBOX_DIFF_NAMES=tests/commands/test-sync-domain-model.sh' \
    bash "$_sbn" --affected ) > "$TESTROOT/out-$cases" 2>&1 || rc=$?
ARM_OUT="$(cat "$TESTROOT/out-$cases")"; ARM_RECORD="$(cat "$TESTROOT/rec-$cases")"
_xcls=$(cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$_sbn" --print-affected-set 2>/dev/null \
  | awk -F'\t' '$1=="AFFECTED_CLASS" && $2=="tests/commands/sync-domain-model"{print $3}')
if grep -qF $'RAN\ttests/commands/sync-domain-model' <<<"$ARM_RECORD" \
  && [[ "$_xcls" == "edge:declared" ]]; then
  pass "x: declared ∪ derived — diff to a derived-only path still selects (class=edge:declared)"
else
  fail "x: rc=$rc class='${_xcls:-<none>}' ran=$(grep -c 'sync-domain-model' <<<"$ARM_RECORD")"
fi

fi
if in_range; then
# --- Rows w: the unscoped untracked append --------------------------------------
# w1 is the source pin: under _AFFECTED the runner appends `git ls-files
# --others --exclude-standard` UNSCOPED — a brand-new suite file's self-edge and
# a new file under a declared prefix are otherwise invisible to the diff blob.
cases=$((cases + 1))
_untr_block="$(awk '/^if \(\( _AFFECTED == 1 \)\); then/{f=1} f&&/^fi$/{exit} f' "$RUNNER")"
if grep -qF 'git -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null' <<<"$_untr_block" \
  && ! grep -qE 'ls-files --others --exclude-standard --' <<<"$_untr_block"; then
  pass "w1: affected mode appends the UNSCOPED untracked list to _diff_names"
else
  fail "w1: unscoped untracked append missing or re-scoped under _AFFECTED"
fi

# w2 is the behaviour: a real untracked file under a declared directory prefix
# must select the suite that owns the prefix — while a declared suite the diff
# does not reach still declines. The probe lives in the REAL worktree for the
# duration of the arm (ls-files --others is a live git query); it is removed
# immediately after, before the next arm's diff is read.
cases=$((cases + 1))
_probe="knowledge-base/engineering/architecture/diagrams/zz-8322-untracked-probe.c4"
printf 'probe\n' > "$REPO_ROOT/$_probe"
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/apply-sentry-infra.yml' \
  'SANDBOX_LIVE_UNTRACKED=1' \
  -- --affected
rm -f "$REPO_ROOT/$_probe"
if [[ "$ARM_RC" == "0" ]] \
  && grep -qF $'RAN\tplugins/soleur/test/c4-model-freshness.test.sh' <<<"$ARM_RECORD" \
  && ! grep -qF $'RAN\ttests/commands/sync-domain-model' <<<"$ARM_RECORD"; then
  pass "w2: untracked file under a declared prefix selects its suite; unreached declared suites still decline"
else
  fail "w2: rc=$ARM_RC c4=$(grep -c 'c4-model-freshness' <<<"$ARM_RECORD") sync=$(grep -c 'sync-domain-model' <<<"$ARM_RECORD")"
fi

fi
if in_range; then
# --- Rows v: lint-orphan-test-suites census mutations ----------------------------
# The census consumes the classification index fail-closed. Each arm builds a
# hardlinked repo sandbox (mutating the REAL lib would corrupt the worktree:
# cp -al links share inodes, so the row rm's the target before replacing it)
# and splices one staleness class into the lib copy. The linter must exit 1
# naming the lie — green behind a stale index is the failure mode these buy.
build_census_sandbox() { # $1 = dir
  local d="$1" item
  mkdir -p "$d/scripts"
  cp -al "$REPO_ROOT/scripts/." "$d/scripts/" 2>/dev/null \
    || cp -r "$REPO_ROOT/scripts/." "$d/scripts/"
  rm -f "$d/scripts/lib/test-affected-paths.sh"
  cp "$REPO_ROOT/scripts/lib/test-affected-paths.sh" "$d/scripts/lib/"
  for item in "$REPO_ROOT"/.[!.]* "$REPO_ROOT"/*; do
    [[ -e "$item" ]] || continue
    [[ "$(basename "$item")" == "scripts" ]] && continue
    ln -sfn "$item" "$d/$(basename "$item")"
  done
  printf '%s\n' "$d/scripts/lint-orphan-test-suites.sh"
}

cases=$((cases + 1))
_csv="$(build_census_sandbox "$TESTROOT/census-stale-alwayson")"
printf '\nALWAYS_ON_SUITES+=("zz-census-mutation-ghost")\n' \
  >> "$(dirname "$_csv")/lib/test-affected-paths.sh"
rc=0
( cd "$TESTROOT/census-stale-alwayson" && env $ENV_SCRUB \
    SOLEUR_DISABLE_SESSION_STATE=1 bash "$_csv" ) \
    > "$TESTROOT/out-$cases" 2>&1 || rc=$?
if [[ "$rc" != "0" ]] \
  && grep -qF "ALWAYS_ON_SUITES entry 'zz-census-mutation-ghost' is not a live registration" "$TESTROOT/out-$cases"; then
  pass "v1: stale ALWAYS_ON_SUITES entry fails the census, naming the entry"
else
  fail "v1: census rc=$rc — $(grep -c ERROR "$TESTROOT/out-$cases") ERROR line(s)"
fi

cases=$((cases + 1))
_csv="$(build_census_sandbox "$TESTROOT/census-stale-consumed")"
printf '\nAFFECTED_CONSUMED_EDGES+=("zz-ghost-label|AFFECTED_TESTS_COMMANDS_SYNC_DOMAIN_MODEL_PATHS")\n' \
  >> "$(dirname "$_csv")/lib/test-affected-paths.sh"
rc=0
( cd "$TESTROOT/census-stale-consumed" && env $ENV_SCRUB \
    SOLEUR_DISABLE_SESSION_STATE=1 bash "$_csv" ) \
    > "$TESTROOT/out-$cases" 2>&1 || rc=$?
if [[ "$rc" != "0" ]] \
  && grep -qF "AFFECTED_CONSUMED_EDGES names label 'zz-ghost-label', which is not a live registration" "$TESTROOT/out-$cases"; then
  pass "v2: stale consumed-edge mapping fails the census, naming the label"
else
  fail "v2: census rc=$rc — $(grep -c ERROR "$TESTROOT/out-$cases") ERROR line(s)"
fi

fi
if in_range; then
# --- Rows y/z: deleted-checkout fail-fast + enumerate watchdog (#8761) ----------
# The enumerate path previously carried no liveness check and no wall-clock
# bound: a worktree deleted mid-run left every git probe degrading to
# empty-but-zero output, so the walk either completed `exit 0` over a
# truncated receipt set or — on the incident tree — spun for hours. These arms
# pin the contract: deleted cwd => fast non-zero with the named error, and the
# enumerate family dies at the watchdog deadline even mid-iteration.
#
# The fixture is a REAL git worktree of a TESTROOT-local repo (the incident
# shape); the sandbox runner lives OUTSIDE the worktree so deleting it does
# not remove the script under test. assert_fixture_dir guards every rm -rf.
# Sets _WT/_SB globals — printing two paths space-separated would break under a
# whitespace TMPDIR and could truncate the path an arm then rm -rf's.
_wt_fixture() { # $1 = fixture root
  local d="$1"
  _WT=""; _SB=""
  rc_g init -q "$d/repo" || return 1
  rc_g -C "$d/repo" -c user.email=suite@example.com -c user.name=suite \
    -c commit.gpgsign=false commit -qm init --allow-empty || return 1
  rc_g -C "$d/repo" worktree add -q --detach "$d/wt" HEAD || return 1
  build_sandbox "$d/sb/test-all.sh" with-lib >/dev/null || return 1
  _WT="$d/wt"; _SB="$d/sb/test-all.sh"
}

# Bounded wait for a backgrounded runner. `wait` blocks until the child exits; a
# marker-touching sleeper is the timeout arm, SIGKILLing the child so a wedged
# run cannot leak. Sets WAIT_RC to the child's rc, or 124 when the bound fired.
# MUST be called in the main shell — inside $( ) the subshell's jobs-table copy
# never learns the child's exit, so `wait` blocks until the bound fires and
# every read reports 124 (measured: the runner had already exited 4).
_wait_bound() { # $1 = pid, $2 = seconds, $3 = markerfile
  local _p="$1" _b="$2" _m="$3"
  rm -f "$_m"
  ( sleep "$_b"; : > "$_m"; kill -KILL "$_p" 2>/dev/null ) &
  local _k=$!
  WAIT_RC=0
  wait "$_p" 2>/dev/null || WAIT_RC=$?
  # KILL, not TERM: on bash 5.2 a TERM that lands before this fresh fork drops the inherited traps
  # makes the child run this suite's own cleanup (#13330). KILL cannot run a trap.
  kill -KILL "$_k" 2>/dev/null
  wait "$_k" 2>/dev/null
  [[ -f "$_m" ]] && WAIT_RC=124
  return 0
}

# y1: mid-walk deletion. A `sleep` spliced after the ordinal tick widens the
# walk window deterministically; the deletion lands once the walk has started
# (first receipt observed) but cannot have finished (per-registration sleep).
cases=$((cases + 1))
_wtd="$TESTROOT/wtdel-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "y1: fixture build"
else
  python3 - "$_sb" <<'PY' || { fail "y1: splice"; }
import sys
p = sys.argv[1]
s = open(p).read()
old = '  _shard_ordinal=$(( _shard_ordinal + 1 ))'
assert s.count(old) == 1, f"ordinal tick anchor count={s.count(old)}"
s = s.replace(old, old + '\n  sleep 0.4', 1)
open(p, 'w').write(s)
PY
  ( cd "$_wt" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      bash "$_sb" --print-affected-set ) > "$TESTROOT/out-$cases" 2>&1 &
  _wpid=$!
  # Wait for the walk to reach its first registration, then delete mid-walk.
  _d=0
  while (( _d < 100 )); do
    grep -q $'AFFECTED_CLASS\t' "$TESTROOT/out-$cases" 2>/dev/null && break
    kill -0 "$_wpid" 2>/dev/null || break
    sleep 0.1; _d=$(( _d + 1 ))
  done
  assert_fixture_dir "$_wt"
  rm -rf "$_wt"
  _wait_bound "$_wpid" 45 "$TESTROOT/bound-$cases"; rc=$WAIT_RC
  if [[ "$rc" == "124" ]]; then
    fail "y1: deleted-cwd run outlived the 45s bound (the incident shape)"
  elif [[ "$rc" == "4" ]] && grep -qF 'working tree missing' "$TESTROOT/out-$cases"; then
    pass "y1: mid-walk deletion exits rc=4 with the named error"
  else
    fail "y1: rc=$rc — want 4 + 'working tree missing' ($(tail -3 "$TESTROOT/out-$cases"))"
  fi
fi

# y2: launch with the cwd already deleted — the up-front guard, not the walk.
cases=$((cases + 1))
_wtd="$TESTROOT/wtpre-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "y2: fixture build"
else
  rc=0; _t0=$SECONDS
  ( cd "$_wt" && assert_fixture_dir "$_wt" && rm -rf "$_wt" && \
    env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      bash "$_sb" --print-affected-set ) > "$TESTROOT/out-$cases" 2>&1 || rc=$?
  _elapsed=$(( SECONDS - _t0 ))
  if [[ "$rc" == "4" ]] && (( _elapsed < 30 )) \
    && grep -qF 'working tree missing' "$TESTROOT/out-$cases"; then
    pass "y2: launch in a deleted cwd exits 4 in ${_elapsed}s"
  else
    fail "y2: rc=$rc elapsed=${_elapsed}s (want 4, fast, named error)"
  fi
fi

# y3: sibling flag spelling — the guard is mode-agnostic, so --enumerate must
# fail identically in a deleted cwd.
cases=$((cases + 1))
_wtd="$TESTROOT/wtpre-enum-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "y3: fixture build"
else
  rc=0
  ( cd "$_wt" && assert_fixture_dir "$_wt" && rm -rf "$_wt" && \
    env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      bash "$_sb" --enumerate ) > "$TESTROOT/out-$cases" 2>&1 || rc=$?
  if [[ "$rc" == "4" ]] && grep -qF 'working tree missing' "$TESTROOT/out-$cases"; then
    pass "y3: --enumerate in a deleted cwd exits 4 with the named error"
  else
    fail "y3: rc=$rc (want 4 + 'working tree missing')"
  fi
fi

# z1: the watchdog is the hard bound — a spin spliced at the TOP of
# _shard_selects (ahead of the liveness/deadline checks, so nothing else can
# end it) must die at SOLEUR_ENUM_DEADLINE_S + grace, printing the deadline.
cases=$((cases + 1))
_wtd="$TESTROOT/wtspin-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "z1: fixture build"
else
  python3 - "$_sb" <<'PY' || { fail "z1: splice"; }
import sys
p = sys.argv[1]
s = open(p).read()
old = '_shard_selects() {\n'
assert s.count(old) == 1, f"_shard_selects head count={s.count(old)}"
s = s.replace(old, old + '  while :; do :; done\n', 1)
open(p, 'w').write(s)
PY
  _t0=$SECONDS
  ( cd "$_wt" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      SOLEUR_ENUM_DEADLINE_S=5 bash "$_sb" --print-affected-set ) \
      > "$TESTROOT/out-$cases" 2>&1 &
  _wpid=$!
  _wait_bound "$_wpid" 40 "$TESTROOT/bound-$cases"; rc=$WAIT_RC
  if [[ "$rc" == "124" ]]; then
    fail "z1: spliced spin outlived deadline+grace (40s)"
  else
    _elapsed=$(( SECONDS - _t0 ))
    if [[ "$rc" != "0" ]] && grep -qF 'enumerate deadline' "$TESTROOT/out-$cases"; then
      pass "z1: watchdog kills the spliced spin at ${_elapsed}s (rc=$rc)"
    else
      fail "z1: rc=$rc elapsed=${_elapsed}s out=$(tail -3 "$TESTROOT/out-$cases")"
    fi
  fi
fi

# z2: a non-numeric SOLEUR_ENUM_DEADLINE_S must normalize to the default and
# never abort the run under set -u/arithmetic.
cases=$((cases + 1))
_wtd="$TESTROOT/wtbadnum-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "z2: fixture build"
else
  rc=0
  ( cd "$_wt" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      SOLEUR_ENUM_DEADLINE_S=not-a-number bash "$_sb" --print-affected-set ) \
      > "$TESTROOT/out-$cases" 2>&1 || rc=$?
  if [[ "$rc" == "0" ]]; then
    pass "z2: non-numeric SOLEUR_ENUM_DEADLINE_S normalizes; run completes"
  else
    fail "z2: rc=$rc (want 0) out=$(tail -3 "$TESTROOT/out-$cases")"
  fi
fi

# z3: must-PASS — an intact fixture worktree exits 0 with the full receipt
# count (derived programmatically, never hardcoded) and no guard/deadline line.
cases=$((cases + 1))
_wtd="$TESTROOT/wthealth-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "z3: fixture build"
else
  rc=0
  ( cd "$_wt" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      bash "$_sb" --print-affected-set ) > "$TESTROOT/out-$cases" 2>&1 || rc=$?
  _receipts=$(awk -F'\t' '$1=="AFFECTED_CLASS"' "$TESTROOT/out-$cases" | wc -l | tr -d ' ')
  # Same-runner, same-mode baseline in the fixture's main checkout — receipt
  # counts, not SUITE_COMMAND records (a declined registration still emits an
  # AFFECTED_CLASS receipt, so runnable_n's record type miscounts here).
  _base_out=$(cd "$_wtd/repo" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$_sb" --print-affected-set 2>/dev/null) || true
  _want=$(awk -F'\t' '$1=="AFFECTED_CLASS"' <<<"$_base_out" | wc -l | tr -d ' ')
  if [[ "$rc" == "0" ]] && (( _receipts == _want && _want > 0 )) \
    && ! grep -qF 'working tree missing' "$TESTROOT/out-$cases" \
    && ! grep -qF 'enumerate deadline' "$TESTROOT/out-$cases"; then
    pass "z3: intact worktree exits 0 with full receipts (${_receipts}/${_want})"
  else
    fail "z3: rc=$rc receipts=${_receipts} want=${_want}"
  fi
fi

# z4: must-PASS — a cwd reached through a SYMLINKED path stays [[ -d ]]-true
# while the target lives: no false positive on the path-based probe.
cases=$((cases + 1))
_wtd="$TESTROOT/wtsymlink-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "z4: fixture build"
else
  ln -sfn "$_wt" "$TESTROOT/wtlink-$cases"
  rc=0
  ( cd "$TESTROOT/wtlink-$cases" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      bash "$_sb" --print-affected-set ) > "$TESTROOT/out-$cases" 2>&1 || rc=$?
  if [[ "$rc" == "0" ]] && ! grep -qF 'working tree missing' "$TESTROOT/out-$cases"; then
    pass "z4: symlinked cwd path completes clean (no false positive)"
  else
    fail "z4: rc=$rc — $(tail -3 "$TESTROOT/out-$cases")"
  fi
fi

# z5: pipe-EOF — a consumer reading the enumerate stream through $( ) must get
# EOF when the RUN exits, not when the disarmed watchdog's sleep would end. The
# runner's watchdog subshell spawns `sleep <deadline>` as a child; a disarm that
# kills only the subshell orphans the sleep holding the consumer's read pipe —
# the "process gone, consumer still waits" shape #8761 is about. Deadline is
# 900s, walk is seconds: a leaked sleep makes this arm take ~900s, not <120s.
cases=$((cases + 1))
_wtd="$TESTROOT/wtpipe-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "z5: fixture build"
else
  ( _cap=$(cd "$_wt" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
        bash "$_sb" --print-affected-set 2>/dev/null)
    printf 'rc=%s\n' "$?" > "$TESTROOT/caprc-$cases"
    printf '%s' "$_cap" > "$TESTROOT/cap-$cases" ) &
  _wpid=$!
  _wait_bound "$_wpid" 120 "$TESTROOT/bound-$cases"; rc=$WAIT_RC
  if [[ "$rc" == "124" ]]; then
    fail "z5: $( ) consumer blocked past 120s — leaked watchdog child held the pipe"
  elif grep -qF 'rc=0' "$TESTROOT/caprc-$cases" \
    && grep -q $'AFFECTED_CLASS\t' "$TESTROOT/cap-$cases"; then
    pass "z5: $( ) consumer EOFs at run exit (not watchdog-lifetime)"
  else
    fail "z5: caprc=$(cat "$TESTROOT/caprc-$cases" 2>/dev/null || echo missing)"
  fi
fi

# z6: pipe-EOF on the ABNORMAL path — the mid-walk deletion exits the runner 4,
# but the watchdog subshell is still armed; if its sleep outlives the exit it
# holds this consumer's read pipe until the (default 900s) deadline. The EXIT
# trap's disarm is what makes the refusal actually fast end-to-end. Splices the
# same per-registration sleep as y1 so the deletion lands mid-walk.
cases=$((cases + 1))
_wtd="$TESTROOT/wtpipedel-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "z6: fixture build"
else
  python3 - "$_sb" <<'PY' || { fail "z6: splice"; }
import sys
p = sys.argv[1]
s = open(p).read()
old = '  _shard_ordinal=$(( _shard_ordinal + 1 ))'
assert s.count(old) == 1, f"ordinal tick anchor count={s.count(old)}"
s = s.replace(old, old + '\n  sleep 1', 1)
open(p, 'w').write(s)
PY
  # tee keeps the $( ) EOF semantics identical (its read-end still waits on
  # every upstream writer, leaked sleep included) while making the first
  # receipt observable — the deletion is polled, never a fixed offset that can
  # land before the watchdog arms or after the walk ends.
  ( _cap=$(cd "$_wt" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
        bash "$_sb" --print-affected-set 2>/dev/null \
        | tee "$TESTROOT/live-$cases")
    printf 'rc=%s\n' "$?" > "$TESTROOT/caprc-$cases"
    printf '%s' "$_cap" > "$TESTROOT/cap-$cases" ) &
  _wpid=$!
  _seen=0
  for _i in $(seq 1 100); do
    if grep -q $'AFFECTED_CLASS\t' "$TESTROOT/live-$cases" 2>/dev/null; then _seen=1; break; fi
    sleep 0.1
  done
  assert_fixture_dir "$_wt"
  rm -rf "$_wt"
  _wait_bound "$_wpid" 60 "$TESTROOT/bound-$cases"; rc=$WAIT_RC
  if [[ "$rc" == "124" ]]; then
    fail "z6: $( ) consumer blocked past 60s on the exit-4 path — watchdog leaked"
  elif [[ -f "$TESTROOT/caprc-$cases" ]] \
    && grep -qF 'rc=4' "$TESTROOT/caprc-$cases" \
    && grep -qF 'working tree missing' "$TESTROOT/cap-$cases"; then
    pass "z6: deleted-cwd refusal EOFs a $( ) consumer promptly (rc=4)"
  else
    fail "z6: rc=$rc caprc=$(cat "$TESTROOT/caprc-$cases" 2>/dev/null || echo missing)"
  fi
fi

# y4: EXECUTING mode mid-walk deletion — the probe is mode-agnostic, but past
# the first registration a battery abort is exit 3 (coverage unresolved), not
# the enumerate refusal's 4. First RAN record proves the walk began; the
# summary marker must NOT appear (a truncated run never reaches it).
cases=$((cases + 1))
_wtd="$TESTROOT/wtexec-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "y4: fixture build"
else
  python3 - "$_sb" <<'PY' || { fail "y4: splice"; }
import sys
p = sys.argv[1]
s = open(p).read()
old = '  _shard_ordinal=$(( _shard_ordinal + 1 ))'
assert s.count(old) == 1, f"ordinal tick anchor count={s.count(old)}"
s = s.replace(old, old + '\n  sleep 1', 1)
open(p, 'w').write(s)
PY
  ( cd "$_wt" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      SANDBOX_RECORD="$TESTROOT/ran-$cases" \
      bash "$_sb" > "$TESTROOT/out-$cases" 2>&1 ) &
  _wpid=$!
  for _i in $(seq 1 100); do
    grep -q '^RAN' "$TESTROOT/ran-$cases" 2>/dev/null && break
    sleep 0.1
  done
  assert_fixture_dir "$_wt"
  rm -rf "$_wt"
  _wait_bound "$_wpid" 60 "$TESTROOT/bound-$cases"; rc=$WAIT_RC
  if [[ "$rc" == "3" ]] \
    && grep -qF 'working tree missing' "$TESTROOT/out-$cases" \
    && ! grep -qF 'suites passed ===' "$TESTROOT/out-$cases"; then
    pass "y4: executing-mode mid-walk deletion exits 3, no summary marker"
  else
    fail "y4: rc=$rc (want 3, unresolved) out=$(tail -2 "$TESTROOT/out-$cases" 2>/dev/null | tr '\n' ' ')"
  fi
fi

# z7: the GRACEFUL per-registration deadline, isolated from the watchdog —
# the two share one bound, so a watchdog would race it; the splice no-ops the
# arm (`_ENUM_TOP_PID=$$` -> true leaves the subshell's kill -0 liveness loop
# empty → it exits immediately, unarmed). The 1s per-registration sleep walks
# the 6-label corpus past a 3s deadline at a registration boundary, where the
# graceful check exits 4 with the named error the signal-death path can't
# produce.
cases=$((cases + 1))
_wtd="$TESTROOT/wtgrace-$cases"
_wt=""; _sb=""
_wt_fixture "$_wtd" && { _wt="$_WT"; _sb="$_SB"; }
if [[ -z "$_wt" || -z "$_sb" ]]; then
  fail "z7: fixture build"
else
  python3 - "$_sb" <<'PY' || { fail "z7: splice"; }
import sys
p = sys.argv[1]
s = open(p).read()
tick = '  _shard_ordinal=$(( _shard_ordinal + 1 ))'
assert s.count(tick) == 1, f"tick count={s.count(tick)}"
s = s.replace(tick, tick + '\n  sleep 1', 1)
arm = '  _ENUM_TOP_PID=$$'
assert s.count(arm) == 1, f"arm count={s.count(arm)}"
s = s.replace(arm, '  true  # SANDBOX: watchdog unarmed — this arm tests the graceful layer', 1)
open(p, 'w').write(s)
PY
  _t0=$SECONDS
  rc=0
  _out=$(cd "$_wt" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
      SOLEUR_ENUM_DEADLINE_S=3 \
      bash "$_sb" --print-affected-set 2>&1) || rc=$?
  _elapsed=$(( SECONDS - _t0 ))
  if [[ "$rc" == "4" ]] && (( _elapsed < 30 )) \
    && grep -qF 'enumerate deadline exceeded' <<<"$_out" \
    && grep -qF 'registrations walked' <<<"$_out"; then
    pass "z7: graceful deadline exits 4 with named error (elapsed ${_elapsed}s)"
  else
    fail "z7: rc=$rc elapsed=${_elapsed}s out=$(tail -2 <<<"$_out" | tr '\n' ' ')"
  fi
fi

fi
if in_range; then
# --- z8: a live NON-git cwd fails open (advisor finding #6) ------------------
cases=$((cases + 1))
_ng_dir="$TESTROOT/non-git-cwd"
build_sandbox "$_ng_dir/test-all.sh" with-lib
_out=$(cd "$_ng_dir" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    bash ./test-all.sh --enumerate 2>&1) || _ng_rc=$?
if [[ "${_ng_rc:-0}" == "0" ]] \
  && grep -q 'enumerate complete' <<<"$_out" \
  && ! grep -qF 'working tree missing' <<<"$_out"; then
  pass "z8: live non-git cwd fails open (enumerate complete, no refusal)"
else
  fail "z8: rc=${_ng_rc:-0} out=$(tail -3 <<<"$_out" | tr '\n' ' ')"
fi

fi
if in_range; then
# --- Rows sc: --affected-scope=staged (#9173) ---------------------------------
# The pre-commit gate's unit of work is the COMMIT: under staged scope the
# selection diff is the index (`git diff --cached`), the branch window is
# dark, and a staged runner/index path resolves to BOUNDED selection (self-
# edges + the unconditional always-on battery) under a loud note — never the
# full-corpus fallback that made ts commits unlandable on runner-diff
# branches. Branch scope keeps byte-identical behavior; rows a-z8 above are
# the regression net for that.

# sc1-sc3: flag mis-combinations exit 2 — the scope describes only the
# affected axes, so a --full ask, an unknown enum, or a non-affected
# TEST_GROUP must refuse rather than silently scope nothing.
cases=$((cases + 1))
rc=0
_out=$(env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --affected-scope=staged --full 2>&1) || rc=$?
# The token assertion matters as much as rc=2: an unrecognized flag ALSO
# exits 2 (it lands as a positional and dies on TEST_GROUP validation), so a
# bare-rc arm passes vacuously if the flag were never implemented — the
# scope-specific message is what pins the validation block itself.
if [[ "$rc" == "2" ]] && grep -qF 'cannot be combined with --full' <<<"$_out"; then
  pass "sc1: --affected-scope with --full exits 2 (scope-named error)"
else
  fail "sc1: --affected-scope=staged --full rc=$rc out=$(tail -2 <<<"$_out" | tr '\n' ' ')"
fi

cases=$((cases + 1))
rc=0
_out=$(env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --affected --affected-scope=bogus 2>&1) || rc=$?
if [[ "$rc" == "2" ]] && grep -qF 'must be one of: branch, staged' <<<"$_out"; then
  pass "sc2: unknown --affected-scope value exits 2 (enum error)"
else
  fail "sc2: --affected-scope=bogus rc=$rc out=$(tail -2 <<<"$_out" | tr '\n' ' ')"
fi

cases=$((cases + 1))
rc=0
_out=$(env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --affected-scope=staged scripts 2>&1) || rc=$?
if [[ "$rc" == "2" ]] && grep -qF 'different axis' <<<"$_out"; then
  pass "sc3: --affected-scope under a non-affected TEST_GROUP exits 2 (axis error)"
else
  fail "sc3: --affected-scope=staged scripts rc=$rc out=$(tail -2 <<<"$_out" | tr '\n' ' ')"
fi

# sc4: `--affected-scope=branch` is the default spelled out — accepted, runs.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=.github/workflows/tenant-integration.yml' \
  -- --affected --affected-scope=branch
if [[ "$ARM_RC" == "0" ]] && grep -qF 'MODE=affected' <<<"$ARM_OUT"; then
  pass "sc4: --affected-scope=branch accepted (identical to default)"
else
  fail "sc4: rc=$ARM_RC out=$(tail -3 <<<"$ARM_OUT" | tr '\n' ' ')"
fi

# sc5: the commit-scope gate. Staged set = two ts test files — the run must
# select their edged suites plus always-on ratchets, print the scope line,
# and fire NEITHER the full-corpus fallback NOR the runner-scope note (no
# runner/index path is staged). Two staged paths also pin that a second
# staged file is unioned, not shadowed (Guard 1 row 3).
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  $'SANDBOX_STAGED_NAMES=tests/commands/test-sync-domain-model.sh\nplugins/soleur/test/c4-model-freshness.test.sh' \
  -- --affected --affected-scope=staged
if [[ "$ARM_RC" == "0" ]] \
  && grep -qF 'AFFECTED_SCOPE' <<<"$ARM_OUT" \
  && grep -qF 'scope=staged' <<<"$ARM_OUT" \
  && grep -qF $'RAN\ttests/commands/sync-domain-model' <<<"$ARM_RECORD" \
  && grep -qF $'RAN\tplugins/soleur/test/c4-model-freshness.test.sh' <<<"$ARM_RECORD" \
  && grep -qF $'RAN\tscripts/lint-dual-lockfile' <<<"$ARM_RECORD" \
  && ! grep -qF 'AFFECTED_FALLBACK' <<<"$ARM_OUT" \
  && ! grep -qF 'AFFECTED_RUNNER_IN_SCOPE' <<<"$ARM_OUT"; then
  pass "sc5: staged ts selects edged+always-on — no fallback, no runner-scope note"
else
  fail "sc5: rc=$ARM_RC ran=$(ran_count) markers=$(grep -cE 'AFFECTED_' <<<"$ARM_OUT")"
fi

# sc6: a staged runner/index path resolves to BOUNDED selection under a loud
# note — the runner's own always-on battery still runs, unedged suites still
# decline, and _aff_fallback stays empty so the run never degrades to the
# full corpus.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_STAGED_NAMES=scripts/test-all.sh' \
  -- --affected --affected-scope=staged
if [[ "$ARM_RC" == "0" ]] \
  && grep -qF 'AFFECTED_RUNNER_IN_SCOPE' <<<"$ARM_OUT" \
  && ! grep -qF 'AFFECTED_FALLBACK' <<<"$ARM_OUT" \
  && grep -qF $'RAN\tscripts/lint-dual-lockfile' <<<"$ARM_RECORD" \
  && grep -qF $'RAN\ttests/scripts/registry-gate-mutation-battery' <<<"$ARM_RECORD" \
  && ! grep -qF $'RAN\ttests/commands/sync-domain-model' <<<"$ARM_RECORD"; then
  # ADR-262: scripts/test-all.sh is now a gate-machinery edge of every --pr-gated battery
  # (PR_GATE_MACHINERY_PATHS), so the registry battery is SELECTED here; it was the "unedged suite"
  # this row used to assert declined, and tests/commands/sync-domain-model still plays that role.
  pass "sc6: staged runner path → bounded selection + runner-in-scope note"
else
  fail "sc6: rc=$ARM_RC ran=$(ran_count) markers=$(grep -cE 'AFFECTED_' <<<"$ARM_OUT")"
fi

# sc7: a staged-diff detection failure still degrades to the full battery —
# the fail-safe direction is unchanged under staged scope.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_STAGED_NAMES=tests/commands/test-sync-domain-model.sh' \
  'SANDBOX_DETECT_OK=0' \
  -- --affected --affected-scope=staged
_rc=$ARM_RC; _ran=$(ran_count)
_decl=$(grep -c "^\\[skip\\]" <<<"$ARM_OUT" | tr -d " ")
if [[ "$_rc" == "0" ]] && (( _ran + _decl >= $(runnable_n "$ARM_SB") )) \
  && grep -qF 'AFFECTED_FALLBACK' <<<"$ARM_OUT" \
  && grep -qF 'undecidable-diff' <<<"$ARM_OUT" \
  && ! grep -qF 'AFFECTED_RUNNER_IN_SCOPE' <<<"$ARM_OUT"; then
  pass "sc7: staged-diff detection failure degrades to full (undecidable-diff)"
else
  fail "sc7: rc=$_rc ran=${_ran} decl=${_decl} runnable=$(runnable_n "$ARM_SB")"
fi

# sc8: TEST_GROUP=affected (the #8621 compat alias) scopes its diff the same
# way — the flag is valid under the alias exactly as under the flag.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_STAGED_NAMES=tests/commands/test-sync-domain-model.sh' \
  'TEST_GROUP=affected' \
  -- --affected-scope=staged
if [[ "$ARM_RC" == "0" ]] \
  && grep -qF 'AFFECTED_SCOPE' <<<"$ARM_OUT" \
  && grep -qF $'RAN\ttests/commands/sync-domain-model' <<<"$ARM_RECORD"; then
  pass "sc8: TEST_GROUP=affected + staged flag scopes the alias axis"
else
  fail "sc8: rc=$ARM_RC ran=$(ran_count) out=$(tail -3 <<<"$ARM_OUT" | tr '\n' ' ')"
fi

fi
if in_range; then
# --- sc9: the staged branch of the assembly really reads the INDEX ---------
# The SANDBOX_* seams substitute names, never the invocation — so this arm
# pins the WIRE, not the artifact (the same real-state technique the infra
# suite's assembly arm uses): extract the real assembly, evaluate it inside a
# scratch repo carrying one staged file, one committed-ahead-of-origin file,
# and one untracked file UNDER A RELEVANCE PREFIX (scripts/, so the scoped
# untracked append would reach it), and assert the staged blob holds exactly
# the index. The extraction covers the unscoped appends too — a dropped
# staged guard on ANY append must show up here.
#
# TWO HARSHNESS DETAILS, both caught by the architecture seat (#9197):
# - the eval unsets the runner's full 9-name GIT_* list, not just GIT_DIR:
#   this suite is edge-selected, so it still runs inside the lefthook bun-test hook
#   itself — where lefthook injects GIT_INDEX_FILE/GIT_WORK_TREE and the
#   eval'd `git diff --cached` would read the bookkeeping index instead of
#   the scratch repo's;
# - the branch-scope eval is the non-vacuity arm: the same extraction under
#   unset _AFF_SCOPE MUST show the untracked/branch fixtures, proving the
#   staged-darkness assertion discriminates rather than measuring an empty
#   channel.
cases=$((cases + 1))
REAL_REPO="$TESTROOT/realstate-staged"
mkdir -p "$REAL_REPO"
# The fixture BUILD unset the whole GIT_* prefix before any git op — this
# suite is edge-selected, so it still runs inside the very lefthook hook that injects
# GIT_INDEX_FILE/GIT_WORK_TREE/GIT_DIR. Under that env an unscrubbed
# `git add`/`git commit`/`git update-ref` inside the scratch repo lands on
# the LIVE index and refs (data-loss class #7772/#7835 — 16 stray commits
# measured on a live branch). The prefix sweep (${!GIT_@}) is used instead
# of the runner's named 9-name list because a named list went stale within
# a day in a prior incident — same reason the eval's scrub was widened.
if (
  set -e
  for _v in "${!GIT_@}"; do unset "$_v"; done
  cd "$REAL_REPO"
  git init -q -b main .
  git config user.email t@t; git config user.name t; git config commit.gpgsign false
  echo base > base.txt
  mkdir -p scripts
  echo tracked > scripts/tracked-unstaged-fixture.sh
  echo torename > to-rename-fixture.sh
  git add -A && git commit -q -m base
  git update-ref refs/remotes/origin/main HEAD
  echo x > branch-only-fixture.sh
  git add -A && git commit -q -m ahead
  echo y > staged-fixture.test.ts
  git add staged-fixture.test.ts
  git mv to-rename-fixture.sh renamed-fixture.sh
  echo more >> scripts/tracked-unstaged-fixture.sh   # tracked, modified, UNSTAGED
  echo z > scripts/untracked-fixture.test.sh         # untracked, relevance-prefixed
) >/dev/null 2>&1; then
  _staged_asm="$TESTROOT/assembly-staged.sh"
  # Range ends at the _diff_touches comment, covering ALL diff sources —
  # staged branch, both branch arms, the rename pair, and both untracked
  # appends (scoped + the _AFFECTED unscoped — the heuristic-era
  # TEST_GROUP=affected append went away with the #8621 fold).
  awk '/^_diff_detect_ok=0$/,/^# Does this run'"'"'s diff/' "$RUNNER" > "$_staged_asm"
  # Env-read pin (#9197 security seat): the shipped runner must contain NO
  # `${SANDBOX_STAGED_NAMES+x}` read — the seam exists only in sandbox copies
  # (build_sandbox §1b). Anchored on the +x expansion form, not the bare name,
  # because the shipped staged branch's comment documents the anchor in
  # prose — a bare-token grep would match the comment and pin nothing.
  _asm_gits=$(grep -c 'git ' "$_staged_asm")
  if grep -qF 'SANDBOX_STAGED_NAMES+x' "$RUNNER"; then
    fail "sc9: SANDBOX_STAGED_NAMES env-read found in the shipped runner — the seam must be injected, never shipped"
  elif ! grep -qF 'diff --cached' "$_staged_asm" || (( _asm_gits < 6 )); then
    fail "sc9: assembly extraction missing the staged branch (diff --cached absent or truncated: ${_asm_gits} git lines)"
  else
    _staged_eval=$(cd "$REAL_REPO" && (
      for _v in "${!GIT_@}"; do unset "$_v"; done
      bash -c "
        source '$REPO_ROOT/scripts/lib/test-relevance-paths.sh'
        _AFF_SCOPE=staged; _AFFECTED=1; TEST_GROUP=all
        $(cat "$_staged_asm")
        printf '%s\nDETECT=%s HEAD=%s\n' \"\$_diff_names\" \"\$_diff_detect_ok\" \"\$_diff_head_ok\""
    ) 2>/dev/null || true)
    _branch_eval=$(cd "$REAL_REPO" && (
      for _v in "${!GIT_@}"; do unset "$_v"; done
      bash -c "
        source '$REPO_ROOT/scripts/lib/test-relevance-paths.sh'
        _AFFECTED=1; TEST_GROUP=all
        $(cat "$_staged_asm")
        printf '%s\nDETECT=%s HEAD=%s\n' \"\$_diff_names\" \"\$_diff_detect_ok\" \"\$_diff_head_ok\""
    ) 2>/dev/null || true)
    # Detection-failure wiring: eval the same extraction in a non-repo dir —
    # `git diff --cached` fails, so a correctly-wired staged branch leaves
    # BOTH detection arms 0 (the undecidable-diff fail-safe direction).
    # _AFFECTED/TEST_GROUP are bound (to their non-affected values), not left
    # unset: SHELLOPTS exports `nounset` into every `bash -c` child, and the
    # extracted range contains `(( _AFFECTED == 1 ))` — an unbound read aborts
    # the child BEFORE the printf and this leg would measure an empty string.
    _norepo_eval=$(cd "$TESTROOT" && (
      for _v in "${!GIT_@}"; do unset "$_v"; done
      bash -c "
        source '$REPO_ROOT/scripts/lib/test-relevance-paths.sh'
        _AFF_SCOPE=staged; _AFFECTED=0; TEST_GROUP=all
        $(cat "$_staged_asm")
        printf 'DETECT=%s HEAD=%s\n' \"\$_diff_detect_ok\" \"\$_diff_head_ok\""
    ) 2>/dev/null || true)
    # The `to-rename-fixture.sh` assert pins the rename SOURCE, not only the
    # destination: `--name-only` alone emits `renamed-fixture.sh`; only the
    # `--name-status -M` append under staged scope carries the R100 old path.
    if grep -qF 'staged-fixture.test.ts' <<<"$_staged_eval" \
      && grep -qF 'renamed-fixture.sh' <<<"$_staged_eval" \
      && grep -qF 'to-rename-fixture.sh' <<<"$_staged_eval" \
      && ! grep -qF 'branch-only-fixture.sh' <<<"$_staged_eval" \
      && ! grep -qF 'tracked-unstaged-fixture.sh' <<<"$_staged_eval" \
      && ! grep -qF 'untracked-fixture.test.sh' <<<"$_staged_eval" \
      && grep -qF 'branch-only-fixture.sh' <<<"$_branch_eval" \
      && grep -qF 'tracked-unstaged-fixture.sh' <<<"$_branch_eval" \
      && grep -qF 'untracked-fixture.test.sh' <<<"$_branch_eval" \
      && grep -qF 'DETECT=1 HEAD=1' <<<"$_staged_eval" \
      && grep -qF 'DETECT=0 HEAD=0' <<<"$_norepo_eval"; then
      pass "sc9: staged scope reads the index — branch window, unstaged mods, and untracked set dark; rename rows + detection wiring verified"
    else
      fail "sc9: blobs drifted — staged{staged=$(grep -c staged-fixture <<<"$_staged_eval") rename=$(grep -c renamed-fixture <<<"$_staged_eval") branch=$(grep -c branch-only <<<"$_staged_eval") unstaged=$(grep -c tracked-unstaged <<<"$_staged_eval") untracked=$(grep -c untracked-fixture <<<"$_staged_eval") det=$(grep -o 'DETECT=[0-9] HEAD=[0-9]' <<<"$_staged_eval" | head -1)} branch-eval{branch=$(grep -c branch-only <<<"$_branch_eval") unstaged=$(grep -c tracked-unstaged <<<"$_branch_eval") untracked=$(grep -c untracked-fixture <<<"$_branch_eval")} norepo{$(grep -o 'DETECT=[0-9] HEAD=[0-9]' <<<"$_norepo_eval" | head -1)}"
    fi
  fi
else
  fail "sc9: real-state scratch repo could not be built"
fi

fi
if in_range; then
# --- Rows t1-t10 + m1-m3,m5,m7,m8 + t11/m9 + f1: anchored edges (#9307, Guard 3) -----
# (The `m` ids repeat the earlier contention rows' ids; every failure message carries its row text.)
# A derived edge that is a DIRECTORY is a path PREFIX, matched at the start of a
# diff line; a FILE edge is an exact line. The bare command word `test` in
# `bun test <file>` resolves to the repo-root `test/` directory, and as a
# substring it selected every suite carrying it for any diff path that merely
# CONTAINED "test" — a knowledge-base-only diff included. `test/x-community`
# (argv `bun test test/x-community.test.ts`) and `plugins/soleur`
# (`bun test plugins/soleur/`) are the two sandbox labels that carry it.
#
# t1: a path that merely contains "test" (a spec directory named *-test-*) must
#     not select a root-`test/` suite.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=knowledge-base/project/specs/feat-x-test-y/spec.md' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] \
  && ! ran_exact 'test/x-community' \
  && ! ran_exact 'plugins/soleur' \
  && ran_exact 'scripts/lint-dual-lockfile'; then
  pass "t1: a path merely containing 'test' selects no root test/ suite (always-on still ran)"
else
  fail "t1: rc=$_rc ran=$(ran_count) — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t2: positive control — the suite's own file selects it.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=test/x-community.test.ts' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && ran_exact 'test/x-community'; then
  pass "t2: test/x-community.test.ts selects test/x-community"
else
  fail "t2: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t3: a NESTED test/ directory is not the root test/ directory.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=apps/web-platform/test/z.ts' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] \
  && ! ran_exact 'test/x-community' \
  && ran_exact 'scripts/lint-dual-lockfile'; then
  pass "t3: apps/web-platform/test/z.ts does not select the root test/ suite"
else
  fail "t3: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t4: a real directory edge still selects on a path under it.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=plugins/soleur/skills/x/SKILL.md' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && ran_exact 'plugins/soleur'; then
  pass "t4: a path under plugins/soleur/ selects the plugins/soleur suite"
else
  fail "t4: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t5: a directory edge is a prefix of the diff line, not a fragment of it.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=knowledge-base/plugins/soleur/notes.md' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] \
  && ! ran_exact 'plugins/soleur' \
  && ran_exact 'scripts/lint-dual-lockfile'; then
  pass "t5: knowledge-base/plugins/soleur/notes.md does not select plugins/soleur"
else
  fail "t5: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t6: a second diff line is still matched after a non-matching first line.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  $'SANDBOX_DIFF_NAMES=knowledge-base/a.md\ntest/x-community.test.ts' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && ran_exact 'test/x-community'; then
  pass "t6: the second diff line selects the suite after a non-matching first line"
else
  fail "t6: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t7: a runner SUBCOMMAND is not an operand. `bun test <file>` must not mint the
#     repo-root test/ directory as an edge: a diff that touches some OTHER file
#     under test/ selects neither test/x-community nor plugins/soleur.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=test/some-unrelated.test.ts' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] \
  && ! ran_exact 'test/x-community' \
  && ! ran_exact 'plugins/soleur' \
  && ran_exact 'scripts/lint-dual-lockfile'; then
  pass "t7: a path under test/ that no suite names selects no bun-test suite (subcommand is not an edge)"
else
  fail "t7: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t8: a RENAME SOURCE selects. `git diff --name-only` lists only the destination of a rename,
#     so the old path reaches the diff blob only inside the `--name-status -M` row
#     `R100<TAB>old<TAB>new`. A FILE edge must match that old path exactly.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  $'SANDBOX_DIFF_NAMES=elsewhere/x-community.test.ts\nR100\ttest/x-community.test.ts\telsewhere/x-community.test.ts' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && ran_exact 'test/x-community'; then
  pass "t8: moving a file out from under a file edge (R100 old<TAB>new) still selects the suite"
else
  fail "t8: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t9: the same for a DIRECTORY edge — a file moved out of plugins/soleur/ selects the suite
#     that guards that directory, though no diff line begins with the old path.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  $'SANDBOX_DIFF_NAMES=elsewhere/a/SKILL.md\nR100\tplugins/soleur/skills/a/SKILL.md\telsewhere/a/SKILL.md' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && ran_exact 'plugins/soleur'; then
  pass "t9: moving a file out of a directory edge (R100 old<TAB>new) still selects the suite"
else
  fail "t9: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t10: git C-quotes a path with a non-ASCII byte, `"` or `\`: the line arrives wrapped in `"…"`.
#      The wrapper must not hide a directory prefix from an anchored edge.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  $'SANDBOX_DIFF_NAMES="plugins/soleur/caf\\303\\251.md"' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && ran_exact 'plugins/soleur'; then
  pass "t10: a git-quoted path under a directory edge still selects the suite"
else
  fail "t10: rc=$_rc ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# m1-m3: each mutant rewrites ONE line of the sandbox runner and must be
# DETECTED — the row's scenario must produce the verdict the un-mutated runner
# would have failed. A mutation that did not land is rc 98 and fails the row.
#
# m1: directory edges revert to the legacy SLASH-LESS substring match — t5's
#     scenario must now select plugins/soleur, the false positive anchoring removes.
cases=$((cases + 1))
SANDBOX_MUT_OLD='    */) [[ "$_n" == *"${_NL}${e}"* ]] ;;' \
SANDBOX_MUT_NEW='    */) [[ "$_n" == *"${e%/}"* ]] ;;' \
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=knowledge-base/plugins/soleur/notes.md' \
  -- --affected
if [[ "$ARM_RC" != "98" ]] && ran_exact 'plugins/soleur'; then
  pass "m1: substring-match mutant selects plugins/soleur on knowledge-base/plugins/soleur/ (t5 detects it)"
else
  fail "m1: rc=$ARM_RC — $ARM_OUT"
fi

# m2: the anchored branch never matches (the guard's own dispatch is dead) —
#     t2's positive scenario must now fail to select.
cases=$((cases + 1))
SANDBOX_MUT_OLD='        if _diff_edge_hit "${p#^}"; then return 0; fi' \
SANDBOX_MUT_NEW='        if false; then return 0; fi' \
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=test/x-community.test.ts' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] \
  && ran_exact 'scripts/lint-dual-lockfile' \
  && ! ran_exact 'test/x-community'; then
  pass "m2: dead-dispatch mutant fails to select test/x-community (t2 detects it)"
else
  fail "m2: rc=$ARM_RC — $ARM_OUT"
fi

# m3: only the FIRST diff line is considered — t6's scenario must now miss.
cases=$((cases + 1))
SANDBOX_MUT_OLD='    _DEH_N="${_NL}${_diff_names//$'"'"'\t'"'"'/${_NL}}${_NL}"' \
SANDBOX_MUT_NEW='    _DEH_N="${_NL}${_diff_names%%${_NL}*}${_NL}"' \
SANDBOX_LIB=with-lib run_arm \
  $'SANDBOX_DIFF_NAMES=knowledge-base/a.md\ntest/x-community.test.ts' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] \
  && ran_exact 'scripts/lint-dual-lockfile' \
  && ! ran_exact 'test/x-community'; then
  pass "m3: first-line-only mutant misses the second diff line (t6 detects it)"
else
  fail "m3: rc=$ARM_RC — $ARM_OUT"
fi

# m5: the subcommand skip never fires — t7's scenario must now select the
#     bun-test suites through the resurrected bare `test` edge.
cases=$((cases + 1))
SANDBOX_MUT_OLD='    "bun test"|"npm test"|"pnpm test"|"yarn test"|"go test"|"cargo test"|"deno test"|"make test"|"run test")' \
SANDBOX_MUT_NEW='    "bun NEVER"|"npm test"|"pnpm test"|"yarn test"|"go test"|"cargo test"|"deno test"|"make test"|"run test")' \
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=test/some-unrelated.test.ts' \
  -- --affected
if [[ "$ARM_RC" != "98" ]] && ran_exact 'plugins/soleur'; then
  pass "m5: dead-skip mutant selects plugins/soleur via the bare test edge (t7 detects it)"
else
  fail "m5: rc=$ARM_RC — $ARM_OUT"
fi

# m7: the TAB split never happens (the blob is read as plain lines) — t8's rename scenario
#     must now miss, because the old path only exists inside the R100 row.
cases=$((cases + 1))
SANDBOX_MUT_OLD='    _DEH_N="${_NL}${_diff_names//$'"'"'\t'"'"'/${_NL}}${_NL}"' \
SANDBOX_MUT_NEW='    _DEH_N="${_NL}${_diff_names}${_NL}"' \
SANDBOX_LIB=with-lib run_arm \
  $'SANDBOX_DIFF_NAMES=elsewhere/x-community.test.ts\nR100\ttest/x-community.test.ts\telsewhere/x-community.test.ts' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] \
  && ran_exact 'scripts/lint-dual-lockfile' \
  && ! ran_exact 'test/x-community'; then
  pass "m7: no-TAB-split mutant misses the rename source (t8 detects it)"
else
  fail "m7: rc=$ARM_RC — $ARM_OUT"
fi

# m8: the C-quote unwrap is dropped — t10's quoted path must now miss the directory prefix.
cases=$((cases + 1))
SANDBOX_MUT_OLD='    _DEH_N="${_DEH_N//${_NL}\"/${_NL}}"' \
SANDBOX_MUT_NEW='    _DEH_N="${_DEH_N}"' \
SANDBOX_LIB=with-lib run_arm \
  $'SANDBOX_DIFF_NAMES="plugins/soleur/caf\\303\\251.md"' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] \
  && ran_exact 'scripts/lint-dual-lockfile' \
  && ! ran_exact 'plugins/soleur'; then
  pass "m8: no-unwrap mutant misses a git-quoted path (t10 detects it)"
else
  fail "m8: rc=$ARM_RC — $ARM_OUT"
fi

# t11 / m9 / t11b / m9b / t17 / m10: edge MINTING. A directory token written WITHOUT a trailing
#     "/" must become a prefix edge `^dir/`; a file stays an
#     exact `^file`; a `.`-rooted token keeps the legacy unanchored form. Driven on the runner's
#     own `_affected_add_edge`/`_affected_add_declared_edge` (extracted verbatim, no sandbox), so
#     the sandbox rows -- whose
#     tokens all end in "/" -- cannot hide a dropped normalisation. m9 deletes the `-d`
#     normalisation and must change t11's directory answer; m9b is the same deletion scoped to
#     the declared twin (#9441), and t17/m10 pin the D12 reversal end-to-end.
cases=$((cases + 1))
_edge_src=$(awk '/^_affected_in_list\(\) \{/{f=1} f{print} f && /^_affected_add_edge\(\) \{/{g=1} g && /^\}/{exit}' "$RUNNER")
_edge_run() { ( cd "$REPO_ROOT" && source scripts/lib/affected-glob.sh && eval "$1" && _AC_EDGES=() && _affected_add_edge "$2" && printf '%s' "${_AC_EDGES[*]}" ); }
_decl_edge_run() { ( cd "$REPO_ROOT" && source scripts/lib/affected-glob.sh && eval "$1" && _AC_EDGES=() && _affected_add_declared_edge "$2" && printf '%s' "${_AC_EDGES[*]}" ); }
_t11_dir=$(_edge_run "$_edge_src" scripts/lib)
_t11_file=$(_edge_run "$_edge_src" scripts/test-all.sh)
_t11_dot=$(_edge_run "$_edge_src" ./scripts)
if [[ -n "$_edge_src" && "$_t11_dir" == "^scripts/lib/" && "$_t11_file" == "^scripts/test-all.sh" && "$_t11_dot" == "./scripts" ]]; then
  pass "t11: a slash-less directory token is minted as ^dir/, a file as ^file, a ./-rooted token stays unanchored"
else
  fail "t11: dir='${_t11_dir}' file='${_t11_file}' dot='${_t11_dot}' src=${#_edge_src}B"
fi

cases=$((cases + 1))
# t11b (#9441): the declared/consumed twin mints WITHOUT the -e filter — the
# whole point of the D12 reversal. A deleted subject keeps its edge: `dir/`
# mints the ^dir/ prefix (the deleting diff's lines still match), a deleted
# file mints ^file; while _affected_add_edge mints NOTHING for the same
# subjects (the -e filter still binds the derived channel). A slash-less
# deleted dir mints ^dir — the exact-line dead edge the census now refuses.
_t11b_ddir=$(_decl_edge_run "$_edge_src" 'zzz-no-such-dir-9441/')
_t11b_dfile=$(_decl_edge_run "$_edge_src" 'zzz-no-such-file-9441.sh')
_t11b_dflat=$(_decl_edge_run "$_edge_src" 'zzz-no-such-dir-9441')
_t11b_live=$(_decl_edge_run "$_edge_src" 'scripts/lib')
_t11b_filtdir=$(_edge_run "$_edge_src" 'zzz-no-such-dir-9441/')
_t11b_filtfile=$(_edge_run "$_edge_src" 'zzz-no-such-file-9441.sh')
if [[ "$_t11b_ddir" == "^zzz-no-such-dir-9441/" && "$_t11b_dfile" == "^zzz-no-such-file-9441.sh" \
   && "$_t11b_dflat" == "^zzz-no-such-dir-9441" && "$_t11b_live" == "^scripts/lib/" \
   && -z "$_t11b_filtdir" && -z "$_t11b_filtfile" ]]; then
  pass "t11b: the declared twin mints ^dir//^file for deleted subjects; the -e filter still binds the derived mint"
else
  fail "t11b: ddir='${_t11b_ddir}' dfile='${_t11b_dfile}' dflat='${_t11b_dflat}' live='${_t11b_live}' filtered='${_t11b_filtdir}'/'${_t11b_filtfile}'"
fi

cases=$((cases + 1))
# m9: drop the -d normalisation — scoped to _affected_add_edge's body (the
# extraction's SECOND function; the declared twin carries the same line and
# gets its own mutant at m9b).
_mut_src=$(python3 -c '
import sys
s = sys.stdin.read()
old = "if _affected_probe d \"$_p\"; then _p=\"${_p%/}/\"; fi"
head, marker, tail = s.partition("_affected_add_edge() {")
assert marker and tail.count(old) == 1, (bool(marker), tail.count(old))
sys.stdout.write(head + marker + tail.replace(old, ":", 1))
' <<<"$_edge_src") || _mut_src=""
_m9_dir=$(_edge_run "$_mut_src" scripts/lib)
if [[ -n "$_mut_src" && "$_mut_src" != "$_edge_src" && "$_m9_dir" == "^scripts/lib" ]]; then
  pass "m9: dropping the directory normalisation mints ^scripts/lib (no slash), which t11 rejects"
else
  fail "m9: landed=$([[ "$_mut_src" != "$_edge_src" ]] && echo yes || echo no) dir='${_m9_dir}'"
fi

cases=$((cases + 1))
# m9b (#9441): the same mutation scoped to _affected_add_declared_edge's body
# (the extraction's FIRST function) — the twin's -d normalisation is just as
# load-bearing: without it a LIVE slash-less declared dir mints ^dir, an exact
# line that selects nothing.
_mut_src=$(python3 -c '
import sys
s = sys.stdin.read()
old = "if _affected_probe d \"$_p\"; then _p=\"${_p%/}/\"; fi"
head, marker, tail = s.partition("_affected_add_edge() {")
assert marker and head.count(old) == 1, (bool(marker), head.count(old))
sys.stdout.write(head.replace(old, ":", 1) + marker + tail)
' <<<"$_edge_src") || _mut_src=""
_m9b_dir=$(_decl_edge_run "$_mut_src" scripts/lib)
if [[ -n "$_mut_src" && "$_mut_src" != "$_edge_src" && "$_m9b_dir" == "^scripts/lib" ]]; then
  pass "m9b: dropping the twin's directory normalisation mints ^scripts/lib (no slash), which t11b rejects"
else
  fail "m9b: landed=$([[ "$_mut_src" != "$_edge_src" ]] && echo yes || echo no) dir='${_m9b_dir}'"
fi

# t17 / m10 (#9441, D12 reversal): a diff that DELETES a declared subject still
#     selects the suite guarding it. The sandbox lib injects
#     `zzz-deleted-subject/` — a path that does not exist in the real tree the
#     probes run against — into guard-vacuity-floor's declared array; the diff
#     names one file beneath it. guard-vacuity-floor selects on its own via the
#     always-on census floor, so the outcome reads the edge
#     set alone: ^zzz-deleted-subject/ prefix-matches the deleted file's diff
#     line. m10 re-points the declared re-add at the filtered mint, restoring
#     the drop — t17's fixture must then decline.
_del_lib="$TESTROOT/afflib-del/test-affected-paths.sh"
mkdir -p "$(dirname "$_del_lib")"
python3 - "$AFF_LIB" > "$_del_lib" <<'PY'
import sys
s = open(sys.argv[1]).read()
anchor = 'AFFECTED_SCRIPTS_GUARD_VACUITY_FLOOR_PATHS=(\n'
assert s.count(anchor) == 1, s.count(anchor)
i = s.index(anchor) + len(anchor)
sys.stdout.write(s[:i] + '  "zzz-deleted-subject/"\n' + s[i:])
PY
cases=$((cases + 1))
AFF_LIB="$_del_lib" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=zzz-deleted-subject/qzx9.sh' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] \
  && ran_exact 'scripts/guard-vacuity-floor' \
  && ran_exact 'scripts/lint-dual-lockfile' \
  && ! ran_exact 'scripts/lint-orphan-test-suites' \
  && ! ran_exact 'test/x-community'; then
  pass "t17: a deleted declared subject still selects its suite (guard-vacuity-floor on zzz-deleted-subject/)"
else
  fail "t17: rc=$ARM_RC ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t17c (#14159 CTO T4): an unmutated AFF_LIB override must omit the sandbox derive-cache
# lib so stale canonical edges cannot replay over the overridden declaration file.
cases=$((cases + 1))
if [[ -n "${ARM_SB:-}" && ! -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh" ]]; then
  pass "t17c: AFF_LIB-overridden run_arm omits sandbox derive-cache lib"
else
  fail "t17c: AFF_LIB-overridden run_arm unexpectedly populated sandbox derive-cache lib (${ARM_SB:-unset})"
fi

cases=$((cases + 1))
SANDBOX_MUT_OLD='      for _e in ${_decl[@]+"${_decl[@]}"}; do _affected_add_declared_edge "$_e"; done' \
SANDBOX_MUT_NEW='      for _e in ${_decl[@]+"${_decl[@]}"}; do _affected_add_edge "$_e"; done' \
AFF_LIB="$_del_lib" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=zzz-deleted-subject/qzx9.sh' \
  -- --affected
if [[ "$ARM_RC" != "98" ]] \
  && ran_exact 'scripts/lint-dual-lockfile' \
  && ! ran_exact 'scripts/guard-vacuity-floor'; then
  pass "m10: restoring the -e-filtered mint drops the deleted subject's edge (t17 detects it)"
else
  fail "m10: rc=$ARM_RC ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# t16: the mint arm's `declare -F` guard fails WIDE when the glob lib is absent —
# a verbatim `^glob:glob:<payload>` always-match, never an rc-127 silent narrow.
# Reachable today only through argv (declared arrays and the receipts walk exit
# earlier on _AFF_LIB_OK/index-missing), so the pin drives _affected_add_edge
# directly with the source line omitted — without the guard this subshell dies
# on 'command not found' and the capture comes back empty/non-zero.
cases=$((cases + 1))
_t16_mint=$( ( cd "$REPO_ROOT" && eval "$_edge_src" && _AC_EDGES=() && _affected_add_edge 'glob:x*.sh' && printf '%s' "${_AC_EDGES[*]}" ) 2>/dev/null )
if [[ "$_t16_mint" == "^glob:glob:x*.sh" ]]; then
  pass "t16: a missing glob lib mints the verbatim always-match edge (fail-wide, never rc-127)"
else
  fail "t16: mint='${_t16_mint}' (want ^glob:glob:x*.sh — the declare -F guard regressed)"
fi

# t12: root-anchored mint — a /-free metachar-free head mints ^glob:<pattern>
#      directly (no -d probe; the root is always present). A /-bearing tail
#      under that head stays malformed-verbatim (#10198).
cases=$((cases + 1))
_t12a=$(_edge_run "$_edge_src" 'glob:*.test.sh')
_t12b=$(_edge_run "$_edge_src" 'glob:**.test.sh')
_t12c=$(_edge_run "$_edge_src" 'glob:x*.sh')
_t12d=$(_edge_run "$_edge_src" 'glob:x*/y')
_t12e=$(_edge_run "$_edge_src" 'glob:*/x')
if [[ "$_t12a" == '^glob:*.test.sh' && "$_t12b" == '^glob:**.test.sh' && "$_t12c" == '^glob:x*.sh' \
   && "$_t12d" == '^glob:glob:x*/y' && "$_t12e" == '^glob:glob:*/x' ]]; then
  pass "t12: root-anchored mints accept without a -d probe; root-tail-slash stays verbatim"
else
  fail "t12: a='${_t12a}' b='${_t12b}' c='${_t12c}' d='${_t12d}' e='${_t12e}'"
fi

# t13-t15b: root-anchored HIT — the sandbox lib's knowledge-base/**.test.sh
#      members mutated to glob:*.test.sh / glob:**.test.sh (the two arrays that
#      carry them). x.test.sh selects the carriers; a/x.test.sh and x.md
#      decline — the dir-less narrowing IS the feature (bash [[ == ]] lets *
#      cross /, so the != */* conjunct is load-bearing).
# The mutated lib MUST carry the real basename — build_sandbox copies
# "$AFF_LIB" under its own name and the runner sources lib/test-affected-paths.sh.
mkdir -p "$TESTROOT/affroot" "$TESTROOT/affroot2"
_root_lib="$TESTROOT/affroot/test-affected-paths.sh"
sed 's|"glob:knowledge-base/\*\*\.test\.sh"|"glob:*.test.sh"|g' "$AFF_LIB" > "$_root_lib"
_root_lib2="$TESTROOT/affroot2/test-affected-paths.sh"
sed 's|"glob:knowledge-base/\*\*\.test\.sh"|"glob:**.test.sh"|g' "$AFF_LIB" > "$_root_lib2"
_root_n=$(grep -c '"glob:\*\.test\.sh"' "$_root_lib" || true)
cases=$((cases + 1))
AFF_LIB="$_root_lib" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=x.test.sh' \
  -- --affected
if [[ "$ARM_RC" == "0" && "$_root_n" -ge 2 ]] \
  && ran_exact 'scripts/guard-vacuity-floor' \
  && ran_exact 'scripts/lint-orphan-test-suites' \
  && ! ran_exact 'scripts/lib/repo-write-boundary.test.sh'; then
  pass "t13: a dir-less x.test.sh selects the root-glob carriers ($_root_n mutated members)"
else
  fail "t13: rc=$ARM_RC n=$_root_n ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi
cases=$((cases + 1))
AFF_LIB="$_root_lib" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=a/x.test.sh' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] \
  && ! ran_exact 'scripts/guard-vacuity-floor' \
  && ! ran_exact 'scripts/lint-orphan-test-suites' \
  && ! ran_exact 'scripts/lib/repo-write-boundary.test.sh'; then
  pass "t14: a/x.test.sh declines the root edge (the *-crosses-/ hole is closed)"
else
  fail "t14: rc=$ARM_RC ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi
cases=$((cases + 1))
AFF_LIB="$_root_lib" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=x.md' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] \
  && ! ran_exact 'scripts/guard-vacuity-floor' \
  && ! ran_exact 'scripts/lint-orphan-test-suites'; then
  pass "t15: a dir-less non-corpus x.md declines the root edge"
else
  fail "t15: rc=$ARM_RC ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi
cases=$((cases + 1))
AFF_LIB="$_root_lib2" SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=x.test.sh' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] \
  && ran_exact 'scripts/guard-vacuity-floor' \
  && ran_exact 'scripts/lint-orphan-test-suites'; then
  pass "t15b: the glob:**.test.sh tail spelling selects identically"
else
  fail "t15b: rc=$ARM_RC ran=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi
# j2: the declarations lib loads but the glob classifier lib is absent —
#     the _AFF_LIB_OK fold must degrade to index-missing select-all.
cases=$((cases + 1))
SANDBOX_LIB=no-glob-lib run_arm \
  'SANDBOX_DIFF_NAMES=x.test.sh' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] && grep -qF 'index-missing' <<<"$ARM_OUT" \
  && ran_exact 'scripts/lint-dual-lockfile' && ran_exact 'scripts/guard-vacuity-floor'; then
  pass "j2: a missing glob lib degrades to index-missing select-all (never rc-127)"
else
  fail "j2: rc=$ARM_RC — $(grep -E 'AFFECTED_FALLBACK|index-missing' <<<"$ARM_OUT" | head -3 | tr '\n' '|')"
fi

# f1: the always-on ratchet floor is a PINNED value, the declared list still meets it, and the floor has not fallen
#     behind the list: the plan's rule is "floor = count - 5", so a list that grew by more than the slack without the
#     floor following (116 against 139 went unnoticed) fails here. Row `o` guts the list to one label, which refuses for
#     ANY floor >= 2, so it cannot tell 143 from 2. Raising the floor is a deliberate edit to this row AND the runner.
cases=$((cases + 1))
_f1_floor=$(sed -n 's/^_MIN_ALWAYS_ON_DECLARED=\([0-9][0-9]*\)$/\1/p' "$RUNNER")
# shellcheck source=/dev/null
_f1_count=$( ( source "$AFF_LIB" >/dev/null 2>&1; echo "${#ALWAYS_ON_SUITES[@]}" ) )
if [[ "$_f1_floor" == "114" && "$_f1_count" =~ ^[0-9]+$ ]] && (( _f1_count >= _f1_floor && _f1_count - _f1_floor <= 5 )); then
  pass "f1: _MIN_ALWAYS_ON_DECLARED is pinned at 114 (#10664 + #9763 + #9947 + #9814 + #8875 + #10331 + #7893 + #10399 feature-map pair registrations + #10861 grep-q-pipe-guard + #11662 anti-regrow pair - #11648 eight >10s drifted labels withdrawn to edge-selection + #9826 image-cve claim-guard and verdict-consumers pair + #10448 boundary-prefix wholesale dir-glob sweep + #9659 lint-gh-dedupe-shape + #12348 advisory-id/safe-status live scan (its unit suite is edge-selected, CTO ruling E5) + #12494 allowlist-diff - #11556 image-cve-public-claim-guard - #13849 rename-guard withdrawn to edge-selection + #14288 ci-buildx-mirror-pin-live: 119-count minus the slack of 5) and ALWAYS_ON_SUITES ($_f1_count) meets it"
else
  fail "f1: floor='${_f1_floor}' (want 114) always-on count='${_f1_count}' (need floor <= count <= floor + 5; move the floor to count - 5 here and in the runner together)"
fi

fi
if in_range; then
# --- Rows p1-p6 + m4: --print-selection (#9307) -------------------------------------
# `--print-affected-set` prints each registration's CLASS and ignores the diff; it
# was read as a selection once and reported 306 "selected" for a diff that selects
# ~150. `--print-selection` runs the SAME pre-pass a real run applies and prints
# what THIS diff selects, without running a suite.
#
# p1: rows and summary for a forced diff. Sandbox corpus = 16 runnable labels.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=test/x-community.test.ts' \
  -- --print-selection
_rc=$ARM_RC
_sel_yes=$(awk -F'\t' '$1=="AFFECTED_SELECTED" && $3=="1"{print $2}' <<<"$ARM_OUT" | sort | tr '\n' ' ')
_sum=$(awk -F'\t|[[:space:]]' '$1=="AFFECTED_SUMMARY"' <<<"$ARM_OUT" | head -1)
if [[ "$_rc" == "0" ]] \
  && [[ "$_sel_yes" == "plugins/soleur/test/operator-ack-guard.test.sh plugins/soleur/test/operator-agent-runnable.test.sh plugins/soleur/test/operator-script.test.sh scripts/guard-vacuity-floor scripts/lint-dual-lockfile scripts/lint-orphan-test-suites scripts/lint-shell-capture-exit-live scripts/lint-shell-trace-credential-refusal scripts/lint-trap-tempfile-ownership test/x-community " ]] \
  && grep -qF $'AFFECTED_SELECTED\tplugins/soleur\t0' <<<"$ARM_OUT" \
  && grep -qF 'selected=10 of=16 always_on=1 edge=9 fallback=none' <<<"$_sum" \
  && [[ "$(ran_count)" == "0" ]]; then
  pass "p1: --print-selection prints the exact selected set + summary and runs nothing"
else
  fail "p1: rc=$_rc selected='${_sel_yes}' summary='${_sum}' ran=$(ran_count)"
fi

# p2: the print and the run cannot diverge — the suites a real `--affected` run
#     executes for the same diff are exactly the rows printed as selected=1.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=test/x-community.test.ts' \
  -- --affected
_rc=$ARM_RC
_ran_set=$(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | sort | tr '\n' ' ')
if [[ "$_rc" == "0" && "$_ran_set" == "$_sel_yes" && -n "$_sel_yes" ]]; then
  pass "p2: the printed selected set equals the set a real --affected run executes"
else
  fail "p2: rc=$_rc ran='${_ran_set}' printed='${_sel_yes}'"
fi

# p3: a degraded run names its fallback instead of inventing a selection.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DETECT_OK=0' 'SANDBOX_DIFF_NAMES=' \
  -- --print-selection
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] \
  && grep -qF 'AFFECTED_SUMMARY' <<<"$ARM_OUT" \
  && grep -qF 'fallback=undecidable-diff' <<<"$ARM_OUT" \
  && ! grep -qF $'AFFECTED_SELECTED\t' <<<"$ARM_OUT"; then
  pass "p3: undecidable-diff prints a fallback summary and no per-suite rows"
else
  fail "p3: rc=$_rc — $(grep -c AFFECTED_ <<<"$ARM_OUT") AFFECTED_ lines"
fi

# p4: an executing affected run states its selection on stdout too.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=test/x-community.test.ts' \
  -- --affected
if [[ "$ARM_RC" == "0" ]] && grep -qF 'AFFECTED_SUMMARY' <<<"$ARM_OUT" \
  && grep -qF 'selected=10 of=16' <<<"$ARM_OUT"; then
  pass "p4: a real --affected run prints the AFFECTED_SUMMARY line"
else
  fail "p4: rc=$ARM_RC summary lines=$(grep -c AFFECTED_SUMMARY <<<"$ARM_OUT")"
fi

# p5: --print-selection is an affected-axis flag — it refuses the combinations
#     where no pre-pass runs.
cases=$((cases + 1))
_p5a=0; env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --print-selection --full >/dev/null 2>&1 || _p5a=$?
_p5b=0; env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --print-selection webplat >/dev/null 2>&1 || _p5b=$?
if [[ "$_p5a" == "2" && "$_p5b" == "2" ]]; then
  pass "p5: --print-selection exits 2 with --full and with a non-all TEST_GROUP"
else
  fail "p5: --full rc=$_p5a, webplat rc=$_p5b, expected 2/2"
fi

# p6: --print-affected-set stays class-only — no selection records leak into it.
cases=$((cases + 1))
_p6=$(cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  SOLEUR_ENUM_DEADLINE_S=900 bash "$RUNNER" --affected --print-affected-set 2>/dev/null) || true
if grep -qF $'AFFECTED_CLASS\t' <<<"$_p6" \
  && ! grep -qF 'AFFECTED_SELECTED' <<<"$_p6" && ! grep -qF 'AFFECTED_SUMMARY' <<<"$_p6"; then
  pass "p6: --print-affected-set emits classes only (no AFFECTED_SELECTED / AFFECTED_SUMMARY)"
else
  fail "p6: class lines=$(grep -c AFFECTED_CLASS <<<"$_p6") selected=$(grep -c AFFECTED_SELECTED <<<"$_p6") summary=$(grep -c AFFECTED_SUMMARY <<<"$_p6")"
fi

# m4: the pre-pass selects everything (the decline bit is neutered) — p1's
#     `plugins/soleur 0` row must now read 1, proving the printed bit is the
#     pre-pass's own and not a recomputation.
cases=$((cases + 1))
SANDBOX_MUT_OLD='              _aff_sel[$_aff_ordinal]=0' \
SANDBOX_MUT_NEW='              _aff_sel[$_aff_ordinal]=1' \
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=test/x-community.test.ts' \
  -- --print-selection
if [[ "$ARM_RC" != "98" ]] && grep -qF $'AFFECTED_SELECTED\tplugins/soleur\t1' <<<"$ARM_OUT"; then
  pass "m4: a select-everything pre-pass mutant flips the printed bit (p1 detects it)"
else
  fail "m4: rc=$ARM_RC — $(grep -c AFFECTED_SELECTED <<<"$ARM_OUT") rows"
fi

fi
if in_range; then
# --- Rows q1-q4 + m6: --print-selection --paths and the why-columns (#9307) --------
# `--paths=<a,b>` answers "what would THESE paths select?" without a real diff. It
# is print-only by construction (valid only with --print-selection, which exits
# before any suite runs), so it can never narrow a real run's diff. Each
# AFFECTED_SELECTED row also carries the suite's class and its edge set, so the
# reason a suite is (not) selected is on the row instead of in the classifier.
#
# q1: the why-columns — class and edges ride on the row.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=README.md
_rc=$ARM_RC
_row=$(awk -F'\t' '$1=="AFFECTED_SELECTED" && $2=="test/x-community"' <<<"$ARM_OUT" | head -1)
if [[ "$_rc" == "0" ]] \
  && [[ "$(awk -F'\t' '{print $3"|"$4}' <<<"$_row")" == "0|edge:declared" ]] \
  && awk -F'\t' '{print $5}' <<<"$_row" | grep -cF >/dev/null '^plugins/soleur/skills/community/scripts/' \
  && grep -qF $'AFFECTED_SELECTED\tscripts/lint-dual-lockfile\t1\talways_on\t' <<<"$ARM_OUT"; then
  pass "q1: rows carry bit, class and edge set (declared edges shown anchored)"
else
  fail "q1: rc=$_rc row='${_row}'"
fi

# q2: --paths selects by the given paths, not by the real diff.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=test/x-community.test.ts
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] \
  && grep -qF $'AFFECTED_SELECTED\ttest/x-community\t1\t' <<<"$ARM_OUT" \
  && grep -qF 'fallback=none' <<<"$ARM_OUT"; then
  pass "q2: --paths=test/x-community.test.ts selects test/x-community, no fallback"
else
  fail "q2: rc=$_rc — $(grep -E 'AFFECTED_(SUMMARY|FALLBACK)' <<<"$ARM_OUT" | head -2)"
fi

# q3: --paths is print-only: refused without --print-selection.
cases=$((cases + 1))
_q3a=0; env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --affected --paths=README.md >/dev/null 2>&1 || _q3a=$?
_q3b=0; env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --paths=README.md >/dev/null 2>&1 || _q3b=$?
if [[ "$_q3a" == "2" && "$_q3b" == "2" ]]; then
  pass "q3: --paths exits 2 unless --print-selection is named"
else
  fail "q3: --affected rc=$_q3a, bare rc=$_q3b, expected 2/2"
fi

# q4: against the REAL runner and corpus, --paths bypasses the runner-changed
#     fallback this very branch would otherwise hit, and reports a live selection.
cases=$((cases + 1))
_q4=$(cd "$REPO_ROOT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --print-selection --paths=README.md 2>/dev/null) || true
_q4_sum=$(grep -F 'AFFECTED_SUMMARY' <<<"$_q4" | head -1)
_q4_sel=$(sed -E 's/.*selected=([0-9]+) .*/\1/' <<<"$_q4_sum")
if grep -qF 'fallback=none' <<<"$_q4_sum" && [[ "$_q4_sel" =~ ^[0-9]+$ ]] && (( _q4_sel >= 100 )); then
  pass "q4: real corpus, --paths=README.md: ${_q4_sum#AFFECTED_SUMMARY }"
else
  fail "q4: summary='${_q4_sum}' fallback=[$(grep '^AFFECTED_FALLBACK' <<<"$_q4" | head -3 || true)]"
fi

# f2: scripts/test-affected-kb-consumers was demoted to edge-selection by #9763 (ADR-242 decision 19's
#     revisit trigger): DECLINED on a docs-only diff with class edge:declared, exactly once. Checked
#     against the REAL runner and corpus ($_q4); f1 cannot catch the label being removed (the count
#     would still meet the floor).
cases=$((cases + 1))
_f2_rows=$(grep -cF "AFFECTED_SELECTED"$'\t'"scripts/test-affected-kb-consumers"$'\t'"0"$'\t'"edge:declared"$'\t' <<<"$_q4" || true)
if [[ "$_f2_rows" == "1" ]]; then
  pass "f2: scripts/test-affected-kb-consumers is declined on a docs-only diff with class edge:declared (exactly one row)"
else
  fail "f2: expected exactly one AFFECTED_SELECTED row for scripts/test-affected-kb-consumers (selected=0, edge:declared); got $_f2_rows"
fi

# f2b: the demoted label still selects when its edge fires — a knowledge-base path is inside its
#      declared edge set (the fast-tier demotion must not make it unreachable). Runs via the
#      keep-list sandbox (scripts/test-affected-kb-consumers is in the base keep-list; #14159).
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=knowledge-base/project/roadmap.md
_f2b_rows=$(grep -cF "AFFECTED_SELECTED"$'\t'"scripts/test-affected-kb-consumers"$'\t'"1"$'\t'"edge:declared"$'\t' <<<"$ARM_OUT" || true)
if [[ "$ARM_RC" == "0" && "$_f2b_rows" == "1" ]]; then
  pass "f2b: scripts/test-affected-kb-consumers selects on a knowledge-base path with class edge:declared"
else
  fail "f2b: rc=$ARM_RC expected kb-consumers selected=1 edge:declared on a kb path; got $_f2b_rows"
fi

# f2w: the wallclock-bounds TSV is a declared edge of the canonical-parity suite.
#      This is the regression pin for #12885: a TSV-only diff must select the
#      pre-merge parity guard even if the visible-operand derivation is refactored.
cases=$((cases + 1))
SANDBOX_EXTRA_KEEP='plugins/soleur/test/required-checks-canonical-parity.test.sh' \
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=scripts/required-check-wallclock-bounds.tsv
_f2w_rows=$(grep -cF "AFFECTED_SELECTED"$'\t'"plugins/soleur/test/required-checks-canonical-parity.test.sh"$'\t'"1"$'\t'"edge:declared"$'\t' <<<"$ARM_OUT" || true)
if [[ "$ARM_RC" == "0" && "$_f2w_rows" == "1" ]]; then
  pass "f2w: required-checks canonical parity selects on a wallclock-bounds TSV path"
else
  fail "f2w: rc=$ARM_RC rows=$_f2w_rows — expected rc=0 and exactly one canonical-parity edge:declared row on the bounds TSV"
fi

# f2x: isolate the declared edge from visible-operand derivation. The first
# mutation adds this normally untrimmed label to the sandbox corpus; the second
# disables derivation only after a declared/consumed class exists. If the TSV
# entry is deleted from the declared array the label still has other declared
# edges but does not select this diff; if the array is deleted outright the
# visible-operand fallback classifies edge:derived instead. Either mutation
# therefore fails the exact edge:declared selection row.
cases=$((cases + 1))
SANDBOX_MUT_OLD='    scripts/lib/repo-write-boundary.test.sh) : ;;' \
SANDBOX_MUT_NEW='    scripts/lib/repo-write-boundary.test.sh|\
    plugins/soleur/test/required-checks-canonical-parity.test.sh) : ;;' \
SANDBOX_MUT2_OLD='      _affected_derive "$_label" "$@"
      # Declared/consumed edges re-enter through the -e-less twin (#9441): a' \
SANDBOX_MUT2_NEW='      : # declared-edge isolation: derivation disabled by f2x
      # Declared/consumed edges re-enter through the -e-less twin (#9441): a' \
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=scripts/required-check-wallclock-bounds.tsv
_f2x_rows=$(grep -cF "AFFECTED_SELECTED"$'	'"plugins/soleur/test/required-checks-canonical-parity.test.sh"$'	'"1"$'	'"edge:declared"$'	' <<<"$ARM_OUT" || true)
if [[ "$ARM_RC" == "0" && "$_f2x_rows" == "1" ]]; then
  pass "f2x: canonical-parity TSV selection survives with derivation isolated from the declared edge"
else
  fail "f2x: rc=$ARM_RC rows=$_f2x_rows — declared TSV edge is not independently load-bearing"
fi

# f2y: Test 13 mirrors the wallclock watch's bounds grammar and Test 6 censuses
#      its parser copy, so a watch-only diff must select the parity suite even
#      though the watch path is not a visible operand of the test source.
cases=$((cases + 1))
SANDBOX_EXTRA_KEEP='plugins/soleur/test/required-checks-canonical-parity.test.sh' \
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=scripts/watch-wallclock-p90-11774.sh
_f2y_rows=$(grep -cF "AFFECTED_SELECTED"$'\t'"plugins/soleur/test/required-checks-canonical-parity.test.sh"$'\t'"1"$'\t'"edge:declared"$'\t' <<<"$ARM_OUT" || true)
if [[ "$ARM_RC" == "0" && "$_f2y_rows" == "1" ]]; then
  pass "f2y: required-checks canonical parity selects on a wallclock-watch-only path"
else
  fail "f2y: rc=$ARM_RC rows=$_f2y_rows — expected rc=0 and exactly one canonical-parity edge:declared row on the watch script"
fi

# f2z: the composite action's parser/posting copies are extracted and executed
#      by Test 6, so action-only edits must select the parity suite explicitly.
cases=$((cases + 1))
SANDBOX_EXTRA_KEEP='plugins/soleur/test/required-checks-canonical-parity.test.sh' \
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=.github/actions/bot-pr-with-synthetic-checks/action.yml
_f2z_rows=$(grep -cF "AFFECTED_SELECTED"$'\t'"plugins/soleur/test/required-checks-canonical-parity.test.sh"$'\t'"1"$'\t'"edge:declared"$'\t' <<<"$ARM_OUT" || true)
if [[ "$ARM_RC" == "0" && "$_f2z_rows" == "1" ]]; then
  pass "f2z: required-checks canonical parity selects on a synthetic-action-only path"
else
  fail "f2z: rc=$ARM_RC rows=$_f2z_rows — expected rc=0 and exactly one canonical-parity edge:declared row on the action YAML"
fi

# f2c/f2d: scripts/rename-guard was demoted to edge-selection by #13849 (13,568 ms > 10 s cap):
#          declined on a docs-only diff (README.md, reusing $_q4) and selected when its SUT changes.
cases=$((cases + 1))
_f2c_rows=$(grep -cF "AFFECTED_SELECTED"$'\t'"scripts/rename-guard"$'\t'"0"$'\t'"edge:declared"$'\t' <<<"$_q4" || true)
if [[ "$_f2c_rows" == "1" ]]; then
  pass "f2c: scripts/rename-guard is declined on a docs-only diff with class edge:declared (exactly one row)"
else
  fail "f2c: expected scripts/rename-guard selected=0 edge:declared on README.md; got $_f2c_rows"
fi
_adc_snap() {
  python3 - "$1" <<'PY'
import os, sys
r = sys.argv[1]
if not os.path.isdir(r):
    print("ABSENT")
else:
    rows = []
    for dp, _, fs in os.walk(r):
        try:
            dst = os.stat(dp)
            rows.append(("D", dp, dst.st_mode, dst.st_ctime_ns))
        except OSError:
            pass
        for f in fs:
            p = os.path.join(dp, f)
            try:
                fst = os.stat(p)
                rows.append(("F", p, fst.st_mode, fst.st_mtime_ns))
            except OSError:
                pass
    print(sorted(rows))
PY
}
_soleur_before="$(_adc_snap "$REPO_ROOT/.soleur")"
cases=$((cases + 1))
SANDBOX_EXTRA_KEEP='scripts/rename-guard' \
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=apps/web-platform/scripts/rename-guard.sh
_f2d_rows=$(grep -cF "AFFECTED_SELECTED"$'\t'"scripts/rename-guard"$'\t'"1"$'\t'"edge:declared"$'\t' <<<"$ARM_OUT" || true)
if [[ "$ARM_RC" == "0" && "$_f2d_rows" == "1" ]]; then
  pass "f2d: scripts/rename-guard selects on apps/web-platform/scripts/rename-guard.sh with class edge:declared"
else
  fail "f2d: rc=$ARM_RC expected scripts/rename-guard selected=1 edge:declared on rename-guard.sh; got $_f2d_rows"
fi
_soleur_after="$(_adc_snap "$REPO_ROOT/.soleur")"

# adc1 (#14159 CTO T4): unmodified with-lib + SANDBOX_EXTRA_KEEP arm populates the isolated
# $TESTROOT/adc-cache/v1/*.rec cache without creating or modifying $REPO_ROOT/.soleur, and
# the patched sandbox cache lib contains zero .soleur references (pins both _ADC_DIR & chmod).
cases=$((cases + 1))
_adc_recs=$(find "$TESTROOT/adc-cache/v1" -maxdepth 1 -name '*.rec' 2>/dev/null | wc -l | tr -d ' ')
if [[ -n "${ARM_SB:-}" \
   && -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh" \
   && "$_adc_recs" -ge 1 \
   && "$_soleur_before" == "$_soleur_after" ]] \
   && ! grep -qE '^[[:space:]]*[^#]*\.soleur' "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh"; then
  pass "adc1: isolated sandbox derive cache populated (${_adc_recs} recs) without modifying \$REPO_ROOT/.soleur"
else
  fail "adc1: cache_lib=$([[ -n "${ARM_SB:-}" ]] && test -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh" && echo yes || echo no) recs=${_adc_recs} soleur_unchanged=$([[ "$_soleur_before" == "$_soleur_after" ]] && echo yes || echo no)"
fi

# m6: the paths override is dead — q2's selection must now be empty.
cases=$((cases + 1))
SANDBOX_MUT_OLD='  _diff_names="${_PRINT_PATHS//,/$'"'"'\n'"'"'}"' \
SANDBOX_MUT_NEW='  _diff_names=""' \
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=test/x-community.test.ts
if [[ "$ARM_RC" == "0" ]] \
  && grep -qF $'AFFECTED_SELECTED\tscripts/lint-dual-lockfile\t1\t' <<<"$ARM_OUT" \
  && ! grep -qF $'AFFECTED_SELECTED\ttest/x-community\t1\t' <<<"$ARM_OUT"; then
  pass "m6: dead-override mutant stops selecting test/x-community (q2 detects it)"
else
  fail "m6: rc=$ARM_RC — $(grep -c AFFECTED_SELECTED <<<"$ARM_OUT") rows"
fi

# adc2 (#14159 CTO T4): SANDBOX_MUT_OLD arm omits the sandbox derive-cache lib.
cases=$((cases + 1))
if [[ -n "${ARM_SB:-}" && ! -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh" ]]; then
  pass "adc2: SANDBOX_MUT_OLD run_arm omits sandbox derive-cache lib"
else
  fail "adc2: SANDBOX_MUT_OLD run_arm unexpectedly populated sandbox derive-cache lib (${ARM_SB:-unset})"
fi

# adc3 (#14159 CTO T4): SANDBOX_MUT2_OLD-only arm applies the mutation AND omits cache lib.
# Uses SANDBOX_DETECT_OK=0 fast fallback so the uncached control costs <1s on slow CI VMs.
cases=$((cases + 1))
SANDBOX_MUT2_OLD='# aff-rd-seam-end' \
SANDBOX_MUT2_NEW='# aff-rd-seam-end # adc3-mut2-only' \
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DETECT_OK=0' \
  -- --print-selection
if [[ "$ARM_RC" == "0" && -n "${ARM_SB:-}" ]] \
  && grep -qF '# adc3-mut2-only' "$ARM_SB" \
  && [[ ! -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh" ]]; then
  pass "adc3: SANDBOX_MUT2_OLD-only run_arm lands mutation and omits sandbox derive-cache lib"
else
  fail "adc3: rc=$ARM_RC mut2_landed=$([[ -n "${ARM_SB:-}" ]] && grep -cF '# adc3-mut2-only' "$ARM_SB" 2>/dev/null || echo 0) cache_lib=$([[ -n "${ARM_SB:-}" ]] && test -f "$(dirname "$ARM_SB")/lib/test-affected-derive-cache.sh" && echo yes || echo no)"
fi

# q5: `--paths` reaches the ENUMERATE child's relevance gates (#9307). On the real registration
#     stream (a ~2 s walk), a docs-only path declines `apps/web-platform [unit]`; naming a path
#     under apps/web-platform un-declines it. The parent forwards `--paths` to its child, so a
#     `--print-selection --paths=...` report decides these registrations on the NAMED paths.
cases=$((cases + 1))
_q5_docs=$(cd "$REPO_ROOT" && env -u CI -u TEST_GROUP SOLEUR_DISABLE_SESSION_STATE=1 timeout 300 \
  bash "$RUNNER" --enumerate-commands --paths=README.md all 2>/dev/null | awk -F'\t' '$1=="SUITE_COMMAND_DECLINED"{print $2}')
_q5_app=$(cd "$REPO_ROOT" && env -u CI -u TEST_GROUP SOLEUR_DISABLE_SESSION_STATE=1 timeout 300 \
  bash "$RUNNER" --enumerate-commands --paths=apps/web-platform/lib/x.ts all 2>/dev/null | awk -F'\t' '$1=="SUITE_COMMAND_DECLINED"{print $2}')
if [[ -n "$_q5_docs" ]] && grep -qxF 'apps/web-platform [unit]' <<<"$_q5_docs" && ! grep -qxF 'apps/web-platform [unit]' <<<"$_q5_app"; then
  pass "q5: --enumerate-commands --paths declines apps/web-platform [unit] for a docs path and runs it for an app path"
else
  fail "q5: docs-declined='$(tr '\n' ',' <<<"$_q5_docs")' app-declined='$(tr '\n' ',' <<<"$_q5_app")'"
fi

# q6: the WIRE. q5 proves the child honours `--paths`; this proves the parent passes it. One
#     comment-stripped, assignment-anchored call carries `_aff_child_paths` on the enumerate call.
cases=$((cases + 1))
_q6_n=$(grep -vE '^[[:space:]]*#' "$RUNNER" | grep -cE '^[[:space:]]*_aff_stream="\$\(.*--enumerate-commands .*\$\{_aff_child_paths\[@\]' || true)
_q6_set=$(grep -vE '^[[:space:]]*#' "$RUNNER" | grep -cE '^[[:space:]]*if \(\( _PRINT_PATHS_REQ == 1 \)\); then _aff_child_paths=\(--paths=' || true)
if [[ "$_q6_n" == "1" && "$_q6_set" == "1" ]]; then
  pass "q6: the pre-pass forwards --paths to its enumerate child (one call site, one assignment)"
else
  fail "q6: enumerate call carries _aff_child_paths x${_q6_n}, assignment x${_q6_set} (expected 1 and 1)"
fi

fi
if in_range; then
# --- Rows q7-q9: --paths element normalization (#10117) ----------------------------------
# A --paths element stands in for a diff-name line; a `./`-headed element never
# matched a git path line and silently selected nothing — a misleading
# diagnostic. The parse arm strips a leading `./` run to fixpoint and REFUSES
# (rc 2, named error echoing the element and a valid example) any element that
# is still not a clean repo-relative path.
#
# q7: --paths=./<p> selects byte-identically to --paths=<p>. Full-output compare
#     (records + summary + preamble): the dotted spelling must not even differ
#     in a banner line.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=test/x-community.test.ts
_q7_rc_clean=$ARM_RC
_q7_clean="$ARM_OUT"
SANDBOX_LIB=with-lib run_arm \
  -- --print-selection --paths=./test/x-community.test.ts
if [[ "$_q7_rc_clean" == "0" && "$ARM_RC" == "0" && -n "$_q7_clean" && "$ARM_OUT" == "$_q7_clean" ]]; then
  pass "q7: --paths=./<p> selects byte-identically to --paths=<p>"
else
  fail "q7: clean rc=$_q7_rc_clean, ./ rc=$ARM_RC — selections differ"
fi

# q8: every unclean element refuses rc 2 with a named error — the message names
#     the reject contract and shows a valid example. One row per reject class:
#     empty element (a,,b), bare `.`, `./` alone, absolute, `..` SEGMENTS (the
#     path's own name content — foo..bar.sh — stays legal, pinned by q9), `//`
#     and `/.` segments, a trailing `/` (a dir ref is not a diff path), TAB and
#     LF bytes (they mint fake diff lines downstream), and the `/./`-residual
#     class a fixpoint strip alone would leave behind (././x).
for _q8_in in 'a,,b' '.' './' '/abs/x.sh' 'a/../b' '../x.sh' 'x/..' 'x/.' 'a//b' 'a/./b' 'dir/' $'a\tb.sh' $'a\nb.sh' $'a\x1bb.sh' '././x' '..'; do
  cases=$((cases + 1))
  _q8_rc=0
  _q8_out=$(env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$RUNNER" --print-selection "--paths=${_q8_in}" 2>&1) || _q8_rc=$?
  if [[ "$_q8_rc" == "2" ]] \
    && grep -qF 'ERROR: --paths element' <<<"$_q8_out" \
    && grep -qF 'e.g. --paths=' <<<"$_q8_out"; then
    pass "q8: --paths='${_q8_in}' refuses rc 2 with named error"
  else
    fail "q8: --paths='${_q8_in}' rc=$_q8_rc — $(tail -1 <<<"$_q8_out")"
  fi
done

# q8b: the named error echoes the OFFENDING element — without it an operator
#      cannot tell which element of a long list tripped the reject.
cases=$((cases + 1))
_q8e_rc=0
_q8e=$(env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --print-selection '--paths=a/../b' 2>&1) || _q8e_rc=$?
if [[ "$_q8e_rc" == "2" ]] && grep -qF 'a/../b' <<<"$_q8e"; then
  pass "q8b: the reject error echoes the offending element"
else
  fail "q8b: rc=$_q8e_rc out=$(tail -1 <<<"$_q8e")"
fi

# q8c: the echoed element is scrubbed — a control-byte element must reach
#      stderr as a SINGLE line with ?-substituted bytes, never as a forged
#      multi-line error block.
cases=$((cases + 1))
_q8s_rc=0
_q8s=$(env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --print-selection "--paths=a"$'\nb'".sh" 2>&1) || _q8s_rc=$?
if [[ "$_q8s_rc" == "2" ]] && grep -qF 'a?b.sh' <<<"$_q8s" \
  && [[ "$(grep -cF 'ERROR: --paths element' <<<"$_q8s")" == "1" ]]; then
  pass "q8c: control-byte element echoes scrubbed on a single line"
else
  fail "q8c: rc=$_q8s_rc out=$(tail -1 <<<"$_q8s")"
fi

# q9: legal spellings the reject set must NOT touch — `..` not segment-anchored
#     and a literal space are both valid git path content; a leading-dot root
#     (.github) is a first-class root, not a /. segment.
for _q9_in in 'foo..bar.sh' 'a b.sh' '.github/workflows/x.yml'; do
  cases=$((cases + 1))
  SANDBOX_LIB=with-lib run_arm \
    -- --print-selection "--paths=${_q9_in}"
  if [[ "$ARM_RC" == "0" ]]; then
    pass "q9: --paths='${_q9_in}' accepted"
  else
    fail "q9: --paths='${_q9_in}' rc=$ARM_RC"
  fi
done

fi
if in_range; then
# ---- tg rows (Guard 2, #9813): the `glob:` hit arm ---------------------------------------
# Six extension-bounded kb-corpus carriers hold `glob:` kb-.sh edges — the five
# original walkers plus repo-write-boundary.test.sh, added under #9969 — a kb
# .md line can never move their verdict. operator-agent-runnable keeps
# `^knowledge-base/`: its Guard-1 corpus is content-keyed (g1_discover scans ANY
# extension for the generated-script marker), so **.sh would under-cover it —
# the review's honest disposition, at ~16 committed seconds per kb-md diff.
# Labels sit in the sandbox keep-list, so "absent from RAN" is a real decline,
# never a trim artifact.
_TG_GLOB_WALKERS=(
  'plugins/soleur/test/operator-ack-guard.test.sh'
  'plugins/soleur/test/operator-script.test.sh'
  'scripts/lint-trap-tempfile-ownership'
  'scripts/lint-shell-capture-exit-live'
  'scripts/lint-shell-trace-credential-refusal'
)
_TG_ALL_SEVEN=("${_TG_GLOB_WALKERS[@]}" 'plugins/soleur/test/operator-agent-runnable.test.sh' 'scripts/lib/repo-write-boundary.test.sh')
_tg_all_ran() { local _l; for _l in "${_TG_ALL_SEVEN[@]}"; do ran_exact "$_l" || return 1; done; }
# rwb joins the .md decliners: its kb edge is `**.sh`-tailed like the five's.
_TG_MD_DARK=("${_TG_GLOB_WALKERS[@]}" 'scripts/lib/repo-write-boundary.test.sh')
_tg_none_ran() { local _l; for _l in "${_TG_MD_DARK[@]}"; do ran_exact "$_l" && return 1; done; return 0; }

cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=knowledge-base/project/specs/feat-x/spec.md' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && _tg_none_ran \
  && ran_exact 'plugins/soleur/test/operator-agent-runnable.test.sh' \
  && ran_exact 'scripts/test-affected-kb-consumers'; then
  pass "tg1: a kb .md line declines the six kb-.sh glob: carriers (agent-runnable + kb-consumers still select)"
else
  fail "tg1: rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# kb .sh selects at head-root, nested and real-spec depths — `*` crosses `/` under [[ == ]].
# (`_sandbox_probe` names the fixture word the kb-consumers oracle keys on — a bare
# `knowledge-base/<path>` literal here would be charged to this suite as a real read.)
for _sandbox_probe in 'knowledge-base/x.sh' 'knowledge-base/a/b/c.sh' 'knowledge-base/project/specs/feat-sdd-implementation-mirror-guard/bootstrap.sh'; do
  cases=$((cases + 1))
  SANDBOX_LIB=with-lib run_arm \
    "SANDBOX_DIFF_NAMES=${_sandbox_probe}" \
    -- --affected
  _rc=$ARM_RC
  if [[ "$_rc" == "0" ]] && _tg_all_ran; then
    pass "tg2: ${_sandbox_probe} selects all seven kb-corpus walkers"
  else
    fail "tg2 (${_sandbox_probe}): rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
  fi
done

# The rename-source line: `R100<TAB>old.sh<TAB>new` is TAB-split before the match, so the
# OLD path of a rename into/out of kb still selects.
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  "SANDBOX_DIFF_NAMES=R100"$'\t'"knowledge-base/old.sh"$'\t'"knowledge-base/new" \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && _tg_all_ran; then
  pass "tg3: a rename line whose SOURCE is a kb .sh selects all seven kb-corpus walkers"
else
  fail "tg3: rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# Extension completeness (#9813): lint-trap-tempfile-ownership is the one glob:
# walker whose kb read set is wider than .sh — ALL_EXT (.sh .bash .py .ts .mjs .js)
# + bunfig.toml. Each non-.sh extension selects it among the glob: walkers
# (agent-runnable also selects — its `^knowledge-base/` matches every kb line);
# a miss here is the silent-narrowing the 7-entry set exists to close.
_TG_TRAP_ONLY=(
  'plugins/soleur/test/operator-ack-guard.test.sh'
  'plugins/soleur/test/operator-script.test.sh'
  'scripts/lint-shell-capture-exit-live'
  'scripts/lint-shell-trace-credential-refusal'
  'scripts/lib/repo-write-boundary.test.sh'
)
for _ext in py bash ts mjs js; do
  cases=$((cases + 1))
  SANDBOX_LIB=with-lib run_arm \
    "SANDBOX_DIFF_NAMES=knowledge-base/x.${_ext}" \
    -- --affected
  _rc=$ARM_RC
  _tg_bad=""
  for _l in "${_TG_TRAP_ONLY[@]}"; do ran_exact "$_l" && _tg_bad+=" $_l"; done
  if [[ "$_rc" == "0" && -z "$_tg_bad" ]] && ran_exact 'scripts/lint-trap-tempfile-ownership' \
    && ran_exact 'plugins/soleur/test/operator-agent-runnable.test.sh'; then
    pass "tg4: knowledge-base/x.${_ext} selects only lint-trap-tempfile-ownership among the kb-.sh glob: carriers"
  else
    fail "tg4 (.${_ext}): rc=$_rc extras:${_tg_bad:-none} trap_ran=$(awk -F'\t' -v l='scripts/lint-trap-tempfile-ownership' '$1=="RAN"&&$2==l{f=1}END{print f+0}' <<<"$ARM_RECORD")"
  fi
done
cases=$((cases + 1))
SANDBOX_LIB=with-lib run_arm \
  'SANDBOX_DIFF_NAMES=knowledge-base/project/sub/bunfig.toml' \
  -- --affected
_rc=$ARM_RC
_tg_bad=""
for _l in "${_TG_TRAP_ONLY[@]}"; do ran_exact "$_l" && _tg_bad+=" $_l"; done
if [[ "$_rc" == "0" && -z "$_tg_bad" ]] && ran_exact 'scripts/lint-trap-tempfile-ownership' \
  && ran_exact 'plugins/soleur/test/operator-agent-runnable.test.sh'; then
  pass "tg4b: a kb bunfig.toml selects only lint-trap-tempfile-ownership among the kb-.sh glob: carriers"
else
  fail "tg4b: rc=$_rc extras:${_tg_bad:-none}"
fi

# Malformed declared entry → always-match (Guard 2's never-narrow arm, end to end):
# mutate ONE array's kb entry in the sandbox's lib copy to `glob:a*/b` (a head that
# does not end in /). A kb .md line must STILL select the suite.
cases=$((cases + 1))
_tg_sb="$TESTROOT/sb-$cases/test-all.sh"
build_sandbox "$_tg_sb" with-lib > /dev/null
python3 - "$TESTROOT/sb-$cases/lib/test-affected-paths.sh" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = 'AFFECTED_PLUGINS_SOLEUR_TEST_OPERATOR_ACK_GUARD_TEST_SH_PATHS=('
KB = "knowledge" + "-base/"
i = s.index(anchor) + len(anchor)
j = s.index('"glob:' + KB + '**.sh"', i)
s = s[:j] + '"glob:a*/b"' + s[j + len('"glob:' + KB + '**.sh"'):]
open(p, 'w').write(s)
PY
: > "$TESTROOT/rec-$cases"
_rc=0
( cd "$REPO_ROOT" && env $ENV_SCRUB \
    SOLEUR_DISABLE_SESSION_STATE=1 SANDBOX_RECORD="$TESTROOT/rec-$cases" \
    TEST_TIMING_LOG="$TESTROOT/timing-$cases" \
    SANDBOX_DIFF_NAMES='knowledge-base/project/specs/feat-x/spec.md' \
    bash "$_tg_sb" --affected ) > "$TESTROOT/out-$cases" 2>&1 || _rc=$?
ARM_RECORD="$(cat "$TESTROOT/rec-$cases")"
if [[ "$_rc" == "0" ]] && ran_exact 'plugins/soleur/test/operator-ack-guard.test.sh'; then
  pass "tg5: a malformed declared glob: still selects — ^glob:<verbatim> matches, never narrows"
else
  fail "tg5: rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# The receipt carries the minted edge verbatim (real index, print arm). The
# family is ten since #13918: the five tg walkers, repo-write-boundary.test.sh (#9969),
# the trio-baseline census (declared array carries the same ^glob:knowledge-base/**.sh edge —
# it scans the CODE files under the knowledge base, never its prose), plus
# grep-q-pipe-guard.test.sh and lint-gh-argv-arg-live, whose #11648 demotion edge sets each
# carry ^glob:knowledge-base/**.sh (the guard sweeps kb code files; the linter os.walks every
# tracked .sh), and the tunnel-connector census (#13918: its caller row greps every tracked
# .sh for a new caller). All ten decline a kb .md line, so each row lands here with selected=0.
# The probe and needle are COMPOSED — a literal `knowledge-base/<path>` here is a
# fixture the kb-consumers oracle would otherwise charge to this suite as a read.
cases=$((cases + 1))
_tg_rcpt_n=$(cd "$REPO_ROOT" && env -u CI -u TEST_GROUP SOLEUR_DISABLE_SESSION_STATE=1 timeout 600 \
  bash "$RUNNER" --print-selection --paths="knowledge""-base/project/specs/foo.md" all 2>/dev/null \
  | awk -F'\t' '$1=="AFFECTED_SELECTED" && index($5, "^glob:knowledge" "-base/**.sh") && $3=="0" {n++} END{print n+0}')
if [[ "$_tg_rcpt_n" == "10" ]]; then
  pass "tg6: the ten kb-.sh glob: walkers' kb-.md AFFECTED_SELECTED rows carry the ^glob: edge, selected=0"
else
  fail "tg6: ^glob: sel=0 rows: ${_tg_rcpt_n} (want 10)"
fi

fi
if in_range; then
# ---- th rows (#9969): whole-tree corpus suites' `glob:` edges ---------------
# guard-vacuity-floor and lint-orphan-test-suites scan `git ls-files '*.test.sh'`
# whole-tree; repo-write-boundary.test.sh scans whole-tree `*.sh` content-keyed
# on `test-all\.sh`. The pair's declared edges enumerated only the roots holding
# suites today, and rwb carried no declared array at all (edge:derived) — a
# corpus file under an unlisted root was scanned but never selected: the diff
# moved the verdict and the local gate stayed silent. The `glob:` entries these
# rows pin live in scripts/lib/test-affected-paths.sh; the labels sit in the
# sandbox keep-list, so "absent from RAN" is a real decline, never a trim
# artifact (th7 pins that binding).
_TH_ALL_THREE=(
  'scripts/guard-vacuity-floor'
  'scripts/lint-orphan-test-suites'
  'scripts/lib/repo-write-boundary.test.sh'
)
# Scope th1..th4c + th5's sandbox to the 3 asserted corpus suites plus always-on
# lint-dual-lockfile so warm _adc_lookup runs 4 suites/call instead of ~16 (~4x
# fewer forks on slow CI VMs). th7 still inspects build_sandbox's default
# keep-list without SANDBOX_KEEP_ONLY.
_TH_KEEP_ONLY='scripts/lint-dual-lockfile|scripts/guard-vacuity-floor|scripts/lint-orphan-test-suites|scripts/lib/repo-write-boundary.test.sh'
_th_all_three_ran() { local _l; for _l in "${_TH_ALL_THREE[@]}"; do ran_exact "$_l" || return 1; done; }
_th_none_ran() { local _l; for _l in "${_TH_ALL_THREE[@]}"; do ran_exact "$_l" && return 1; done; return 0; }
_th_rwb_only_ran() {
  ran_exact 'scripts/lib/repo-write-boundary.test.sh' || return 1
  ! ran_exact 'scripts/guard-vacuity-floor' && ! ran_exact 'scripts/lint-orphan-test-suites'
}
# The seven roots the pair covers by legacy dir prefix — a deliberate literal
# set (same doctrine as EXPECTED_SUITE_ROOTS): a dropped prefix must flip the
# .sh expectation and RED the probe, which a derived set would mask.
_TH_PREFIX_ROOTS=(apps .claude .github plugins scripts test tests)
_th_is_prefix_root() { local _r; for _r in "${_TH_PREFIX_ROOTS[@]}"; do [[ "$_r" == "$1" ]] && return 0; done; return 1; }
# The listing producer for the th family — a FUNCTION, not a frozen capture,
# so th8's mutation arms can repoint it at a per-row fixture repo through
# _TH_REPO (a top-level variable would bind before any row sets it and leave
# every arm dead). _TH_REPO is CONFINED to $TESTROOT: outside it, refuse — the
# seam must never retarget the family at a sibling checkout whose populated
# listing would read green.
_th_ls_files() {
  # `${_TH_REPO+set}` not `${_TH_REPO:-}` — a set-but-empty value is a wiring
  # bug and must refuse rather than silently fall back to the live listing.
  if [[ -n "${_TH_REPO+set}" ]]; then
    assert_fixture_dir "$_TH_REPO"
    # Confinement must compare RESOLVED paths AND the resolved gitdir: a
    # symlink inside TESTROOT passes a lexical prefix check while git follows
    # it out of the fixture, and a `.git` FILE (the `git worktree add` shape)
    # hands discovery a foreign gitdir with no symlink at all. rc_g keeps a
    # lefthook-injected GIT_DIR/GIT_INDEX_FILE out of the fixture reads (the
    # suite is edge-selected and still runs inside the bun-test lefthook hook
    # — #7772/#7835). Every substitution in this block fails closed — an
    # unresolvable TESTROOT must never leave _tc empty (an empty prefix would
    # degenerate `== "$_tc"/*` to `== /*` and admit every absolute path).
    local _tc _abs _gd
    _tc=$(cd -P -- "$TESTROOT" 2>/dev/null && pwd -P) \
      || { printf 'FATAL: TESTROOT %s does not resolve\n' "$TESTROOT" >&2; return 2; }
    _abs=$(cd -P -- "$_TH_REPO" 2>/dev/null && pwd -P) \
      || { printf 'FATAL: _TH_REPO %s does not resolve\n' "$_TH_REPO" >&2; return 2; }
    [[ "$_abs" == "$_tc"/* ]] \
      || { printf 'FATAL: _TH_REPO %s escapes TESTROOT; refusing\n' "$_TH_REPO" >&2; return 2; }
    _gd=$(rc_g -C "$_abs" rev-parse --absolute-git-dir 2>/dev/null) \
      || { printf 'FATAL: _TH_REPO %s is not a git work tree\n' "$_TH_REPO" >&2; return 2; }
    [[ "$_gd" == "$_tc"/* ]] \
      || { printf 'FATAL: _TH_REPO %s links a gitdir outside TESTROOT; refusing\n' "$_TH_REPO" >&2; return 2; }
    _TH_REPO="$_abs"
  fi
  rc_g -C "${_TH_REPO:-$REPO_ROOT}" -c core.quotePath=false ls-files
}
# The live tracked top-level root set — th4/th4b/th4c probes AND th6's census
# derive from it, so a new root joins every probe automatically. -c
# core.quotePath=false so C-quoted names (the Cyrillic fixtures) emit their
# real root; NF>1 drops dir-less paths, which yield no root token. Caveat:
# a dir name carrying `"`/`\`/control bytes emits C-quoted (`"x\ty/…`) and
# mints a phantom root token — the same dir-less grammar residual one level
# up; the verdict stays correct since no anchored edge can match the escaped
# diff lines either. A dir-less
# corpus file is the grammar residual the th8 row detects loudly — see below.
_TH_ROOTS=$(_th_ls_files | awk -F/ 'NF>1{print $1}' | LC_ALL=C sort -u)
# The dir-less (single-component) complement of the root projection, classified
# DISJOINTLY — under a monolithic \.sh$ arm, deadening one extension inside a
# th8-m4 mutant could not be told apart from the whole filter dying; the split
# keeps the surviving y.sh flag as the discriminator. Arm 2's `NF<2` is arm 1's
# condition spelled differently — the single-field-count token stays singular
# file-wide so a mutation anchor can count arms precisely, and arm 1 carries it
# (a second occurrence would make an exactly-once anchor ambiguous). Arms 3/4
# close the C-quote channel: git quote_path ALWAYS
# C-quotes `"`, `\` and control bytes regardless of core.quotePath=false, so a
# dir-less `x<TAB>y.test.sh` emits `"x\ty.test.sh"` — the extension still ends
# the name before the closing quote, and a real `/` inside quotes is a genuine
# dir separator (a name cannot contain one), so NF<2 stays correct. Membership
# is index-defined: an untracked dir-less file is not yet corpus (the real
# diff channel surfaces it via --others, but no suite's verified read set does).
_th_root_corpus() { # dir-less corpus members on stdin, one per line
  awk -F/ '
    NF==1 && /\.test\.sh$/                    {print; next}
    NF<2  && /\.sh$/ && !/\.test\.sh$/        {print; next}
    NF<2  && /^".*\.test\.sh"$/               {print; next}
    NF<2  && /^".*\.sh"$/ && !/\.test\.sh"$/  {print}
  '
}
# Coverage predicate for th6 (#10117 FR2 — tightened from a suffix check to a
# matchability check): a member qualifies iff it is the exact `root/` dir
# prefix or a `glob:root/` edge whose tail is a bare wildcard over the corpus
# extension — `*<ext>` or `**<ext>` literally. A file literal under the root
# does NOT count — it selects itself and nothing else, and letting it satisfy
# the check re-opens the #9969 class one layer down (the fix-round's
# literal-satisfaction hole). Nor do tails that merely END in the extension:
# a literal-in-glob (`x.test.sh`), a subset (`pre*.test.sh`, `*x.test.sh`), a
# subdir scope (`sub/*.test.sh` — under-covers, reaches only the subtree), or
# the overlapping `**.test.sh` tail under a `.sh` corpus — the old `*"$3"`
# suffix shape certified those; head-side (`glob:docsx/`…), wrong-extension
# and bare file-literal members were already declined and stay declined.
_th6_root_covered() { # <array-name> <root> <corpus-tail> — no declare -n (macOS bash 3.2)
  # $1 reaches eval below — restrict it to identifier shape (the same guard the
  # runner's resolve_edges applies), and the RHS stays quoted so a space-
  # bearing member cannot split inside the eval'd assignment. The `+`-guarded
  # expansion keeps an unset array from aborting under `set -u` (bash 3.2).
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
  # A set-but-empty _TH_REPO is a wiring bug — refuse (decline, fail-loud)
  # rather than silently probing the live listing.
  [[ -z "${_TH_REPO+set}" || -n "$_TH_REPO" ]] || return 1
  local _n _i _m _tail
  eval "_n=\${$1[@]+\"\${#$1[@]}\"}"
  _n=${_n:-0}
  for ((_i=0; _i<_n; _i++)); do
    eval "_m=\"\${$1[$_i]}\""
    # A bare `<root>/` dir member (or the slash-less `<root>` spelling — the
    # mint arm probes -e/-d and mints `^<root>/` for either) certifies its
    # whole subtree — this disjunct is what covers the seven _TH_PREFIX_ROOTS.
    # Metachar-free `glob:<root>`/`glob:<root>/` spellings mint the same
    # `^<root>/` edge via the mint's literal recursion, so they accept too —
    # declining them would false-RED a fully covering declaration. It counts
    # ONLY when the root still exists on disk: the mint arm drops the member
    # when the probe fails at classify time (a tracked dir deleted in the
    # worktree without `git rm` stays in _TH_ROOTS — the census must decline
    # in parity rather than certify an edge that never reaches the
    # selection pass).
    [[ ("$_m" == "$2/" || "$_m" == "$2" || "$_m" == "glob:$2" || "$_m" == "glob:$2/") \
      && -d "${_TH_REPO:-$REPO_ROOT}/$2" ]] && return 0
    # Head anchor is the literal `glob:<root>/` prefix — a `glob:<root>x/…`
    # member names a DIFFERENT root and must not certify this one.
    [[ "$_m" == "glob:$2/"* ]] || continue
    _tail="${_m#"glob:$2/"}"
    # QUOTED RHS is a literal string compare — the quotes carry the fix:
    # unquoted, `*${3}` would be a glob pattern and the arm would degenerate
    # back to the suffix check this predicate exists to remove. Superset tails
    # (`**`, `**.sh` certifying a `.test.sh` corpus) decline too — RED, the
    # safe direction.
    [[ "$_tail" == "*${3}" || "$_tail" == "**${3}" ]] && return 0
  done
  return 1
}

# th1 — a corpus-extension file under a previously-unlisted root selects all
#       three: x.test.sh matches the **.test.sh tails AND the rwb **.sh tail.
cases=$((cases + 1))
SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm \
  'SANDBOX_DIFF_NAMES=knowledge-base/x.test.sh' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && _th_all_three_ran; then
  pass "th1: knowledge""-base/x.test.sh selects all three whole-tree corpus suites"
else
  fail "th1: rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# th2 — a .sh outside the pair's corpus extension selects ONLY
#       repo-write-boundary.test.sh of the three (.sh IS rwb's own corpus
#       extension): the **.test.sh tails decline, proving the glob: kind
#       narrows rather than relocating the over-coverage the dir prefixes had.
cases=$((cases + 1))
SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm \
  'SANDBOX_DIFF_NAMES=knowledge-base/x.sh' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && ran_exact 'scripts/lib/repo-write-boundary.test.sh' \
  && ! ran_exact 'scripts/guard-vacuity-floor' \
  && ! ran_exact 'scripts/lint-orphan-test-suites'; then
  pass "th2: knowledge""-base/x.sh selects only repo-write-boundary.test.sh of the three"
else
  fail "th2: rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# th3 — a non-corpus extension under an unlisted root selects NONE of the three.
cases=$((cases + 1))
SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm \
  'SANDBOX_DIFF_NAMES=knowledge-base/x.md' \
  -- --affected
_rc=$ARM_RC
if [[ "$_rc" == "0" ]] && _th_none_ran; then
  pass "th3: knowledge""-base/x.md selects none of the three corpus suites"
else
  fail "th3: rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
fi

# th4 — EVERY extant root's *.test.sh selects all three: the pair via its
#       **.test.sh tail (or the retained dir prefix at the seven listed
#       roots), rwb via **.sh. The root list is derived live, so a NEW root
#       joins the probe automatically; a well-formed-but-wrong tail
#       (glob:.grok/**.tst.sh) mints cleanly and never fires — only a
#       per-root behavioral probe catches that class. The nested probes
#       exercise depth (`*` crosses `/`).
while IFS= read -r _sandbox_probe; do
  cases=$((cases + 1))
  SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm \
    "SANDBOX_DIFF_NAMES=${_sandbox_probe}/x.test.sh" \
    -- --affected
  _rc=$ARM_RC
  if [[ "$_rc" == "0" ]] && _th_all_three_ran; then
    pass "th4: ${_sandbox_probe}/x.test.sh selects all three corpus suites"
  else
    fail "th4 (${_sandbox_probe}/x.test.sh): rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
  fi
done <<<"$_TH_ROOTS"
for _sandbox_probe in 'knowledge-base/a/b/c.test.sh' 'infra/a/b.test.sh'; do
  cases=$((cases + 1))
  SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm \
    "SANDBOX_DIFF_NAMES=${_sandbox_probe}" \
    -- --affected
  _rc=$ARM_RC
  if [[ "$_rc" == "0" ]] && _th_all_three_ran; then
    pass "th4: ${_sandbox_probe} selects all three (nested)"
  else
    fail "th4 (${_sandbox_probe}): rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
  fi
done

# th4b — rwb's `**.sh` tail per root: a bare .sh at every unlisted root
#        selects rwb and declines the pair; at the seven prefix-held roots it
#        selects all three (the legacy prefixes cover any extension). Roots
#        derived live; the listed/unlisted split keys on the literal
#        _TH_PREFIX_ROOTS set, never on the declared data itself — a dropped
#        prefix must flip the expectation and RED, not silently re-derive.
while IFS= read -r _sandbox_probe; do
  cases=$((cases + 1))
  SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm \
    "SANDBOX_DIFF_NAMES=${_sandbox_probe}/x.sh" \
    -- --affected
  _rc=$ARM_RC
  if _th_is_prefix_root "$_sandbox_probe"; then
    _th_ok=0; [[ "$_rc" == "0" ]] && _th_all_three_ran && _th_ok=1
  else
    _th_ok=0; [[ "$_rc" == "0" ]] && _th_rwb_only_ran && _th_ok=1
  fi
  if [[ "$_th_ok" == "1" ]]; then
    pass "th4b: ${_sandbox_probe}/x.sh selects $( _th_is_prefix_root "$_sandbox_probe" && echo 'all three (dir-prefix root)' || echo 'only repo-write-boundary.test.sh' )"
  else
    fail "th4b (${_sandbox_probe}/x.sh): rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
  fi
done <<<"$_TH_ROOTS"
for _sandbox_probe in 'knowledge-base/a/b/c.sh' 'infra/a/b.sh'; do
  cases=$((cases + 1))
  SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm \
    "SANDBOX_DIFF_NAMES=${_sandbox_probe}" \
    -- --affected
  _rc=$ARM_RC
  if [[ "$_rc" == "0" ]] && _th_rwb_only_ran; then
    pass "th4b: ${_sandbox_probe} selects only repo-write-boundary.test.sh (nested)"
  else
    fail "th4b (${_sandbox_probe}): rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
  fi
done

# th4c — the NARROW direction per root: a non-corpus extension (.md) at every
#        unlisted root selects NONE of the three — a malformed extension-less
#        glob (glob:docs/**) added alongside a good one widens silently and
#        only a decline probe catches it. The seven prefix roots legitimately
#        select .md (dir prefixes cover any extension) — excluded by the same
#        deliberate literal set.
while IFS= read -r _sandbox_probe; do
  # .claude-plugin's *.md is corpus via the declared glob:.claude-plugin/**.md
  # edge (minted by the #11779 always-on demotion), not a dir prefix — it is
  # excluded alongside the prefix roots, by literal, same doctrine.
  _th_is_prefix_root "$_sandbox_probe" || [[ "$_sandbox_probe" == ".claude-plugin" ]] && continue
  cases=$((cases + 1))
  SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm \
    "SANDBOX_DIFF_NAMES=${_sandbox_probe}/x.md" \
    -- --affected
  _rc=$ARM_RC
  if [[ "$_rc" == "0" ]] && _th_none_ran; then
    pass "th4c: ${_sandbox_probe}/x.md selects none of the three"
  else
    fail "th4c (${_sandbox_probe}/x.md): rc=$_rc — $(awk -F'\t' '$1=="RAN"{print $2}' <<<"$ARM_RECORD" | tr '\n' ' ')"
  fi
done <<<"$_TH_ROOTS"

# th5 — the new declared array moves the suite's receipt from edge:derived to
#       edge:declared (the class pin; th1/th2/th4b already pin its selection).
#       --print-affected-set ignores the diff, so the sandbox copy emits the
#       identical AFFECTED_CLASS row in seconds — no ~4-min real enumerate.
cases=$((cases + 1))
SANDBOX_LIB=with-lib SANDBOX_KEEP_ONLY="$_TH_KEEP_ONLY" run_arm -- --print-affected-set
_th5_class=$(awk -F'\t' '$1=="AFFECTED_CLASS" && $2=="scripts/lib/repo-write-boundary.test.sh" {print $3}' <<<"$ARM_OUT")
if [[ "$_th5_class" == "edge:declared" ]]; then
  pass "th5: scripts/lib/repo-write-boundary.test.sh receipts edge:declared (was edge:derived)"
else
  fail "th5: AFFECTED_CLASS for repo-write-boundary.test.sh = '${_th5_class:-<absent>}' (want edge:declared)"
fi

# th6 — exists→declared census: re-derive the tracked top-level root set live
#       and require every root covered by each corpus suite (dir prefix or a
#       glob head). A NEW top-level dir added without an edge entry reopens
#       the #9969 hole; this row REDs it in CI, where the full gate runs.
#       Root-level dir-less files take root-anchored glob: members now (#10198);
#       the th8 row below REDs any dir-less corpus member no edge covers.
#       -c core.quotePath=false so the
#       C-quoted Cyrillic fixture paths emit their real root, not `"…`.
# Members anchored at <root> that did NOT certify coverage — the decline
# diagnostic the fail line carries so an engineer hitting the red does not
# have to reverse-engineer WHICH member the census rejected.
_th6_declined() { # <array-name> <root> — space-joined declined members anchored at <root>
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
  local _i _n _m
  eval "_n=\${$1[@]+\"\${#$1[@]}\"}"
  _n=${_n:-0}
  for ((_i=0; _i<_n; _i++)); do
    eval "_m=\"\${$1[$_i]}\""
    case "$_m" in "$2"|"$2/"*|"glob:$2"|"glob:$2/"*) printf ' %s' "$_m" ;; esac
  done
}
cases=$((cases + 1))
_th6_missing=$(
  source "$REPO_ROOT/scripts/lib/test-affected-paths.sh"
  # Non-vacuity floor: an empty derivation must never read as a clean census
  # (the lint producer's own arm carries the same guard — a broken ls-files
  # yields zero roots and an empty miss set otherwise passes).
  [[ -n "$_TH_ROOTS" ]] || { echo "EMPTY-ROOT-DERIVATION"; exit 0; }
  while IFS= read -r _r; do
    _th6_root_covered AFFECTED_SCRIPTS_GUARD_VACUITY_FLOOR_PATHS "$_r" .test.sh \
      || echo "guard-vacuity-floor:${_r}$(_th6_declined AFFECTED_SCRIPTS_GUARD_VACUITY_FLOOR_PATHS "$_r" | sed 's/^ */ [declined: /;s/$/]/')"
    _th6_root_covered AFFECTED_SCRIPTS_LINT_ORPHAN_TEST_SUITES_PATHS "$_r" .test.sh \
      || echo "lint-orphan-test-suites:${_r}$(_th6_declined AFFECTED_SCRIPTS_LINT_ORPHAN_TEST_SUITES_PATHS "$_r" | sed 's/^ */ [declined: /;s/$/]/')"
    _th6_root_covered AFFECTED_SCRIPTS_LIB_REPO_WRITE_BOUNDARY_TEST_SH_PATHS "$_r" .sh \
      || echo "repo-write-boundary.test.sh:${_r}$(_th6_declined AFFECTED_SCRIPTS_LIB_REPO_WRITE_BOUNDARY_TEST_SH_PATHS "$_r" | sed 's/^ */ [declined: /;s/$/]/')"
    _th6_root_covered AFFECTED_TESTS_SCRIPTS_TRIO_BASELINE_CENSUS_PATHS "$_r" .sh \
      || echo "trio-baseline-census:${_r}$(_th6_declined AFFECTED_TESTS_SCRIPTS_TRIO_BASELINE_CENSUS_PATHS "$_r" | sed 's/^ */ [declined: /;s/$/]/')"
    _th6_root_covered AFFECTED_CLAUDE_HOOKS_GREP_Q_PIPE_GUARD_TEST_SH_PATHS "$_r" .sh \
      || echo "grep-q-pipe-guard:${_r}$(_th6_declined AFFECTED_CLAUDE_HOOKS_GREP_Q_PIPE_GUARD_TEST_SH_PATHS "$_r" | sed 's/^ */ [declined: /;s/$/]/')"
    _th6_root_covered AFFECTED_SCRIPTS_LINT_GH_ARGV_ARG_LIVE_PATHS "$_r" .sh \
      || echo "lint-gh-argv-arg-live:${_r}$(_th6_declined AFFECTED_SCRIPTS_LINT_GH_ARGV_ARG_LIVE_PATHS "$_r" | sed 's/^ */ [declined: /;s/$/]/')"
    # The two per-root `glob:<root>/**.gitignore` lists (#11810 edges and the
    # gitleaks-rules T13 edges), censused against the same live root set.
    _th6_root_covered AFFECTED_CLAUDE_HOOKS_GREP_Q_PIPE_GUARD_TEST_SH_PATHS "$_r" .gitignore \
      || echo "grep-q-pipe-guard(.gitignore):${_r}$(_th6_declined AFFECTED_CLAUDE_HOOKS_GREP_Q_PIPE_GUARD_TEST_SH_PATHS "$_r" | sed 's/^ */ [declined: /;s/$/]/')"
    _th6_root_covered AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS "$_r" .gitignore \
      || echo "gitleaks-rules(.gitignore):${_r}$(_th6_declined AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS "$_r" | sed 's/^ */ [declined: /;s/$/]/')"
  done <<<"$_TH_ROOTS"
  # The root `.gitignore` is a dir-less file, so no per-root glob above covers
  # it: both `.gitignore` lists must carry the literal member.
  for _a in AFFECTED_CLAUDE_HOOKS_GREP_Q_PIPE_GUARD_TEST_SH_PATHS AFFECTED_PLUGINS_SOLEUR_TEST_GITLEAKS_RULES_TEST_SH_PATHS; do
    _members=()
    eval "_members=(\${${_a}[@]+\"\${${_a}[@]}\"})"
    _hit=0
    for _m in "${_members[@]+"${_members[@]}"}"; do [[ "$_m" == ".gitignore" ]] && _hit=1; done
    [[ "$_hit" == 1 ]] || echo "${_a}:root-.gitignore-literal-missing"
  done
)
if [[ -z "$_th6_missing" ]]; then
  pass "th6: every tracked top-level root is edge-covered by every censused corpus suite and the trio-baseline census, and both .gitignore lists carry the root .gitignore literal"
else
  fail "th6: uncovered roots — ${_th6_missing//$'\n'/ }"
fi

# th7 — keep-list binding: every label the th rows assert on sits inside
#       build_sandbox's injected case block — a decline verdict then reads a
#       real decline, never a trim artifact. The block is windowed out of the
#       sandbox copy so a same-string mention elsewhere cannot satisfy it.
cases=$((cases + 1))
_th7_sb="$TESTROOT/sb-keep-$cases/test-all.sh"
build_sandbox "$_th7_sb" with-lib > /dev/null
_th7_block=$(sed -n '/SANDBOX corpus trim/,/^  esac/p' "$_th7_sb")
_th7_missing=""
for _l in "${_TH_ALL_THREE[@]}"; do
  # Delimiter-anchored, not substring: a label is a case alternative only when
  # it ends with `|` (mid-list) or `)` (last). A superstring or comment mention
  # cannot satisfy the check.
  grep -qF "${_l}|" <<<"$_th7_block" || grep -qF "${_l})" <<<"$_th7_block" \
    || _th7_missing+=" $_l"
done
if [[ -z "$_th7_missing" ]]; then
  pass "th7: the three asserted labels sit in the sandbox keep-list"
else
  fail "th7: labels absent from the keep-list — decline asserts read trim artifacts:${_th7_missing}"
fi

fi
if in_range; then
# --- th6v + th6m + th8 rows (#10117): census matchability + dir-less root detection --------
#
# Function-mutation dispatch for THIS file's own machinery — extract the named
# function's real text, rewrite ONE exact anchor (python literal replace with an
# exactly-once assert, so a glob char in the anchor cannot mis-match), source it
# under a new name. A reimplemented mutant can drift from the shipped shape; an
# extracted one cannot. rc 2 = the anchor did not land — a mutant that fails to
# land reports the baseline and must not read as a pass. Extraction stops at the
# first column-0 `}` — a target function may not carry one (a heredoc or quoted
# block closing at column 0 would truncate the extraction).
_th_fn_mut() { # <fn> <mutant-name> <old> <new> — defines <mutant-name>; rc 2 = anchor absent/ambiguous
  local _out="$TESTROOT/mutfn-$cases.sh"
  SELF_FILE="$REPO_ROOT/scripts/test-all-affected.test.sh" \
  MUTFN="$1" MUTNAME="$2" MUTOLD="$3" MUTNEW="$4" \
  python3 - "$_out" <<'PY' || return 2
import os, re, sys
src = open(os.environ["SELF_FILE"]).read()
m = re.search(r"(?ms)^" + re.escape(os.environ["MUTFN"]) + r"\(\).*?^}", src)
if not m:
    sys.exit("function not found: " + os.environ["MUTFN"])
fn = m.group(0).replace(os.environ["MUTFN"] + "()", os.environ["MUTNAME"] + "()", 1)
# A self-referencing target would leave the mutant's interior calls bound to the
# ORIGINAL — the row could read a false pass on unmutated code. Plain substring,
# not `FN()`: a recursive call site is `foo args`, no parens.
assert os.environ["MUTFN"] not in fn, "self-reference left in mutant"
old, new = os.environ["MUTOLD"], os.environ["MUTNEW"]
if fn.count(old) != 1:
    sys.exit("anchor not exactly-once: x%d" % fn.count(old))
open(sys.argv[1], "w").write(fn.replace(old, new, 1))
PY
  source "$_out"
}

# th6v — the tightened census predicate binds matchability, not suffix shape
#        (FR2). The declines have two provenances: literal-in-glob, subset,
#        subdir-scoped and `.sh`-overlap tails are the coverage lies the old
#        `*"$3"` suffix check genuinely admitted; head-side, wrong-ext,
#        file-literal, near-ext and the dir-member declines pin the boundary
#        the tightened grammar must NOT grow. The dir-member cells also pin
#        the -d parity probe: `fakenonexistent/` declines because its root is
#        absent on disk (the mint arm drops it on -e, so certifying it here
#        would be a lie), and `docs/sub/` / `docsx/` decline on the exact
#        string anchor. Accepts pin the retained grammar: both bare wildcard
#        tails, the bare `<root>/` dir member (in every covering spelling the
#        mint honors, incl. metachar-free `glob:<root>`/`glob:<root>/`), and a
#        covering member found AFTER a declining one (the walk does not stop
#        early). The `docs` accept cells probe the LIVE checkout's `docs/` —
#        deliberate (-d parity is the point); a root `docs/` removal flips
#        them to declines.
cases=$((cases + 1))
_th6v_out=$(
  _t() { # <root> <ext> <member>...
    local _r="$1" _e="$2"; shift 2
    local -a _fx=("$@")
    _th6_root_covered _fx "$_r" "$_e" && printf '1 ' || printf '0 '
  }
  _t docs .test.sh 'glob:docs/**.test.sh'                     # **<ext> — accept
  _t docs .test.sh 'glob:docs/*.test.sh'                      # *<ext> — accept
  _t docs .test.sh 'docs/'                                    # bare dir member — accept
  _t docs .test.sh 'glob:docs/x.test.sh'                      # literal-in-glob — decline
  _t docs .test.sh 'glob:docs/pre*.test.sh'                   # subset — decline
  _t docs .test.sh 'glob:docs/*x.test.sh'                     # subset — decline
  _t docs .test.sh 'glob:docs/sub/*.test.sh'                  # subdir-scoped — decline
  _t docs .test.sh 'glob:docsx/**.test.sh'                    # head-side (different root) — decline
  _t docs .test.sh 'glob:docs/**.md'                          # wrong extension — decline
  _t docs .test.sh 'docs/x.test.sh'                           # file literal — decline
  _t docs .test.sh 'glob:docs/*.tst.sh'                       # near-miss extension — decline
  _t docs .sh      'glob:docs/**.test.sh'                     # overlap class — decline
  _t docs .sh      'glob:docs/**.sh'                          # **.sh corpus tail — accept
  _t docs .test.sh 'glob:docs/sub/*.test.sh' 'glob:docs/**.test.sh'  # late cover — accept
  _t docs .test.sh 'docs/sub/'                                # dir member below the root — decline
  _t docs .test.sh 'docsx/'                                   # dir member astride the root name — decline
  _t fakenonexistent .test.sh 'fakenonexistent/'              # dir member, worktree-absent root — decline
  _t docs .test.sh 'docs'                                     # slash-less dir member — mint parity, accept
  _t fakenonexistent .test.sh 'fakenonexistent'               # slash-less, worktree-absent — decline
  _t docs .test.sh 'glob:docs'                                # metachar-free glob — mints ^docs/ — accept
  _t docs .test.sh 'glob:docs/'                               # metachar-free glob+slash — mints ^docs/ — accept
  _t fakenonexistent .test.sh 'glob:fakenonexistent'          # same, worktree-absent — decline
)
if [[ "${_th6v_out% }" == "1 1 1 0 0 0 0 0 0 0 0 0 1 1 0 0 0 1 0 1 1 0" ]]; then
  pass "th6v: decline lit-glob/subset-2/subdir/head-side/wrong-ext/lit-file/near-ext/overlap/dir-below/dir-astride/dir-absent-3; accept bare tails, dir member (all spellings), late cover"
else
  fail "th6v: got '${_th6v_out}' want '1 1 1 0 0 0 0 0 0 0 0 0 1 1 0 0 0 1 0 1 1 0'"
fi

# th6m — mutation dispatch over the predicate (Guard 2): each row mutates ONE
#        anchor of a sourced copy and asserts the mutant's verdict flips on a
#        fixture the real predicate pins. A surviving mutant would mean the
#        decline rows bind nothing.
#
# th6m-a: suffix-check revert — the pre-#10117 shape re-accepts the
#         literal-in-glob fixture the tightened predicate declines.
cases=$((cases + 1))
_th6m_fx=('glob:docs/x.test.sh')
if _th_fn_mut _th6_root_covered _th6_mut_suffix \
    '[[ "$_tail" == "*${3}" || "$_tail" == "**${3}" ]] && return 0' \
    '[[ "$_m" == "glob:$2/"*"$3" ]] && return 0' \
  && _th6_mut_suffix _th6m_fx docs .test.sh; then
  pass "th6m-a: suffix-revert mutant re-accepts literal-in-glob (decline rows bind the predicate)"
else
  fail "th6m-a: mutant declined or did not land (rc=$?)"
fi

# th6m-b: accept-any-glob under the head — deleting the bare-tail requirement
#         re-accepts a subset tail.
cases=$((cases + 1))
_th6m_fx=('glob:docs/pre*.test.sh')
if _th_fn_mut _th6_root_covered _th6_mut_any \
    '[[ "$_tail" == "*${3}" || "$_tail" == "**${3}" ]] && return 0' \
    'return 0' \
  && _th6_mut_any _th6m_fx docs .test.sh; then
  pass "th6m-b: metachar-deletion mutant re-accepts a subset tail"
else
  fail "th6m-b: mutant declined or did not land (rc=$?)"
fi

# th6m-c: stop-at-first-member — a mutant that examines only the first member
#         declines a fixture whose SECOND member covers.
cases=$((cases + 1))
_th6m_fx=('glob:docs/sub/*.test.sh' 'glob:docs/**.test.sh')
if _th_fn_mut _th6_root_covered _th6_mut_first \
    'for ((_i=0; _i<_n; _i++)); do' \
    'for ((_i=0; _i<1 && _i<_n; _i++)); do' \
  && ! _th6_mut_first _th6m_fx docs .test.sh \
  && _th6_root_covered _th6m_fx docs .test.sh; then
  pass "th6m-c: first-member-only mutant misses the late cover (enumeration is load-bearing)"
else
  fail "th6m-c: mutant covered or did not land (rc=$?)"
fi

# th6m-d: head-anchor degenerate — relax the literal `glob:<root>/` prefix to a
#         string prefix AND basename the tail; a `glob:docsx/**` member then
#         wrongly certifies root `docs`. Under the shipped shape this flip
#         needs BOTH lines because the stripped head's stray char always lands
#         in the tail and declines — the anchor's strength is structural.
cases=$((cases + 1))
_th6m_fx=('glob:docsx/**.test.sh')
if _th_fn_mut _th6_root_covered _th6_mut_head \
    '[[ "$_m" == "glob:$2/"* ]] || continue
    _tail="${_m#"glob:$2/"}"' \
    '[[ "$_m" == "glob:$2"* ]] || continue
    _tail="${_m#*/}"' \
  && _th6_mut_head _th6m_fx docs .test.sh; then
  pass "th6m-d: head-degenerate mutant lets glob:docsx certify docs (head-side rows bind)"
else
  fail "th6m-d: mutant declined or did not land (rc=$?)"
fi

# The four corpus suites' edge arrays, walked by the th8 census. A row can
# rebind the array set (like _TH_REPO) to drive the census over fixtures.
_TH8_ARRAYS=(
  AFFECTED_SCRIPTS_GUARD_VACUITY_FLOOR_PATHS
  AFFECTED_SCRIPTS_LINT_ORPHAN_TEST_SUITES_PATHS
  AFFECTED_SCRIPTS_LIB_REPO_WRITE_BOUNDARY_TEST_SH_PATHS
  AFFECTED_TESTS_SCRIPTS_TRIO_BASELINE_CENSUS_PATHS
)

# _th8_corpus_covered <array-name> <dir-less member> — minted-edge truth
# (#10198): covered iff the array carries a literal member equal to it, a
# metachar-free glob: literal (mint parity — glob:x.test.sh mints ^x.test.sh),
# or a well-formed ROOT-ANCHORED glob member matching under [[ == ]] with the
# dir-less conjunct (the hit arm's != */* — [[ == ]] lets `*` cross `/`). Dir
# members, dir-anchored globs and malformed members cannot cover a dir-less
# file; the census REDs malformed members through lint-orphan-test-suites.sh
# independently, so they do not certify coverage here.
_th8_corpus_covered() {
  [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
  [[ -z "${_TH_REPO+set}" || -n "$_TH_REPO" ]] || return 1
  local _n=0 _i _m
  eval "_n=\"\${$1[@]+\"\${#$1[@]}\"}\""
  _n="${_n:-0}"
  for ((_i=0; _i<_n; _i++)); do
    eval "_m=\"\${$1[$_i]}\""
    case "$_m" in
      glob:*)
        _affected_glob_split "${_m#glob:}"
        case "$_AGS_CLASS" in
          literal) [[ "$2" == "${_m#glob:}" ]] && return 0 ;;
          root) [[ "$2" != */* && "$2" == ${_m#glob:} ]] && return 0 ;;
        esac
        ;;
      *) [[ "$2" == "$_m" ]] && return 0 ;;
    esac
  done
  return 1
}

# _th8_eval — the detection row's evaluation, callable under a row-local
# _TH_REPO (and _TH8_ARRAYS). Liveness floor binds the PRODUCER output (an
# empty complement is legitimately green today; an empty listing is a dead
# producer). Emits <array>:<member> for every dir-less corpus member the
# array's declared edges do not cover — per-suite pairs, no stop-at-first.
_th8_eval() {
  local _list _member _arr _corpus
  _list=$(_th_ls_files) || { echo "TH8-PRODUCER-FAILED"; return 0; }
  [[ -n "$_list" ]] || { echo "EMPTY-ROOT-DERIVATION"; return 0; }
  _corpus="$(_th_root_corpus <<<"$_list")"
  [[ -n "$_corpus" ]] || return 0
  # shellcheck source=scripts/lib/test-affected-paths.sh
  source "$REPO_ROOT/scripts/lib/test-affected-paths.sh"
  # shellcheck source=scripts/lib/affected-glob.sh
  source "$REPO_ROOT/scripts/lib/affected-glob.sh"
  while IFS= read -r _member; do
    [[ -n "$_member" ]] || continue
    for _arr in "${_TH8_ARRAYS[@]}"; do
      _th8_corpus_covered "$_arr" "$_member" || printf '%s:%s\n' "$_arr" "$_member"
    done
  done <<<"$_corpus"
}

# th8 fixture repo: a bare git init under TESTROOT carrying the named root
# files, staged with `git add -f` (a global core.excludesFile matching
# *.test.sh would silently drop the fixture otherwise). Zero file args =
# a repo with an empty listing — the producer-liveness arm.
_th8_fix_repo() { # <name> [root-file...]
  # The name mints a TESTROOT path — keep it a safe token.
  [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  local _d="$TESTROOT/th8fx-$1"; shift
  mkdir -p "$_d" || return 1
  ( cd "$_d" && rc_g init -q ) || return 1
  local _f
  # The fixture contract is dir-less basenames — refuse a path or a leading-dash
  # name so a bad arg can't write outside the fixture or trip option parsing.
  for _f in "$@"; do
    [[ "$_f" != */* && "$_f" != -* && -n "$_f" ]] || return 1
    printf 'fixture\n' > "$_d/$_f" || return 1
  done
  if (($#)); then ( cd "$_d" && rc_g add -f -- "$@" ) || return 1; fi
}

# th8 (FR3, #10117; reworked #10198) — dir-less repo-root corpus COVERAGE
#     census. A root-level x.test.sh/x.sh is representable now (root-anchored
#     glob: members, ADR-242 decision 28) — so the row's question changed from
#     existence to coverage: every dir-less corpus member must be covered by a
#     declared edge of each corpus suite (a literal member, a metachar-free
#     glob: literal, or a well-formed root-anchored glob). Uncovered members
#     RED per suite — the exits are adding a covering member (the grammar's
#     point) or moving the file under a covered root.
#     Latency note (ADR-262): this suite is pr-gated, so a diff that adds only
#     the dir-less file declines it — the row fires on the merge-SHA push run,
#     same doctrine as th6.
cases=$((cases + 1))
_th8=$(_th8_eval)
case "$_th8" in
  "") pass "th8: no dir-less repo-root corpus file exists" ;;
  EMPTY-ROOT-DERIVATION|TH8-PRODUCER-FAILED)
    fail "th8: producer floor fired (${_th8}) — a dead listing must not read as a clean complement" ;;
  *)  fail "th8: dir-less repo-root corpus member(s) no declared edge covers (array:member pairs — exits: declare a literal or root-anchored glob: member covering them, or move the file under a covered root): ${_th8//$'\n'/ }" ;;
esac

# th8-m1: a fixture repo carrying a dir-less x.test.sh → the detector flags it
#         (the row's whole reason to exist).
cases=$((cases + 1))
_th8_fix_repo m1 x.test.sh
_th8_m=$(_TH_REPO="$TESTROOT/th8fx-m1" _th8_eval)
if [[ "$_th8_m" == *x.test.sh* ]]; then
  pass "th8-m1: a dir-less x.test.sh fixture is flagged"
else
  fail "th8-m1: detector output='${_th8_m}' (want x.test.sh flagged)"
fi

# th8-m2: an EMPTY fixture listing → the liveness floor fires rather than
#         reading as a clean complement.
cases=$((cases + 1))
_th8_fix_repo m2
_th8_m=$(_TH_REPO="$TESTROOT/th8fx-m2" _th8_eval)
if [[ "$_th8_m" == "EMPTY-ROOT-DERIVATION" ]]; then
  pass "th8-m2: an empty producer listing fires the liveness floor"
else
  fail "th8-m2: output='${_th8_m}' (want EMPTY-ROOT-DERIVATION)"
fi

# th8-m3: x.test.sh + y.sh both dir-less → BOTH flag — no stop-at-first and
#         both disjoint extension classes observed.
cases=$((cases + 1))
_th8_fix_repo m3 x.test.sh y.sh
_th8_m=$(_TH_REPO="$TESTROOT/th8fx-m3" _th8_eval)
if [[ "$_th8_m" == *x.test.sh* && "$_th8_m" == *y.sh* ]]; then
  pass "th8-m3: x.test.sh AND y.sh both flag (no stop-at-first)"
else
  fail "th8-m3: output='${_th8_m}' (want both members flagged)"
fi

# th8-m4: extension-arm completeness — deaden the .test.sh arm of the disjoint
#         filter in a sourced mutant; x.test.sh must go unflagged while y.sh
#         still flags (the arm carries weight, the mutant is not dead code).
cases=$((cases + 1))
_th8_fix_repo m4 x.test.sh y.sh
if _th_fn_mut _th_root_corpus _th8_m4_corpus \
    '&& /\.test\.sh$/                    {print; next}' \
    '&& /\.nevermatch$/                  {print; next}'; then
  _th8_m=$(_TH_REPO="$TESTROOT/th8fx-m4" _th_ls_files | _th8_m4_corpus)
else
  _th8_m="MUTATION-DID-NOT-LAND"
fi
if [[ "$_th8_m" != *x.test.sh* && "$_th8_m" == *y.sh* ]]; then
  pass "th8-m4: deadening the .test.sh arm leaves x.test.sh unflagged, y.sh flagged"
else
  fail "th8-m4: mutant output='${_th8_m}' (want y.sh only)"
fi

# th8-m5: a dir-less NON-corpus file (x.md) → empty complement — the detector
#         discriminates corpus from non-corpus rather than flagging every
#         dir-less path.
cases=$((cases + 1))
_th8_fix_repo m5 x.md
_th8_m=$(_TH_REPO="$TESTROOT/th8fx-m5" _th8_eval)
if [[ -z "$_th8_m" ]]; then
  pass "th8-m5: a dir-less x.md stays clean (corpus-only detection)"
else
  fail "th8-m5: output='${_th8_m}' (want empty)"
fi

# th8-m6: _TH_REPO outside TESTROOT — pointed at the live worktree (populated,
#         so an unconfined seam returns the real complement and reads clean) —
#         the confinement refusal must fire.
cases=$((cases + 1))
_th8_m=$(_TH_REPO="$REPO_ROOT" _th8_eval)
if [[ "$_th8_m" == "TH8-PRODUCER-FAILED" ]]; then
  pass "th8-m6: _TH_REPO outside TESTROOT is refused"
else
  fail "th8-m6: output='${_th8_m}' (want TH8-PRODUCER-FAILED refusal)"
fi

# th8-m7: a dir-less corpus file whose name git C-quotes — `"`, `\` and control
#         bytes are quoted REGARDLESS of core.quotePath=false, so the listing
#         emits `"x\ty.test.sh"` and a $-anchored extension regex alone would
#         see nothing. The quoted-name arms flag it — both disjoint classes
#         observed (quoted `.test.sh` AND quoted `.sh`).
cases=$((cases + 1))
_th8_fix_repo m7 $'x\ty.test.sh' $'x\ty.sh'
_th8_m=$(_TH_REPO="$TESTROOT/th8fx-m7" _th8_eval)
if [[ "$_th8_m" == *'"x\ty.test.sh"'* && "$_th8_m" == *'"x\ty.sh"'* ]]; then
  pass "th8-m7: C-quoted dir-less members flag, both disjoint classes (quote channel closed)"
else
  fail "th8-m7: output='${_th8_m}' (want both quoted names flagged)"
fi

# th8-m8: deaden arm 4 (the quoted `.sh` class) in a sourced mutant — the
#         quoted `.test.sh` still flags via arm 3 while the quoted `.sh` goes
#         silent, proving arm 4 carries weight. The input is printf-emitted
#         C-quote text, not the producer — m7 already owns the end-to-end
#         channel; this row isolates the filter arm.
cases=$((cases + 1))
if _th_fn_mut _th_root_corpus _th8_m8_corpus \
    '!/\.test\.sh"$/  {print}' \
    '!/\.test\.sh"$/  {next}'; then
  _th8_m=$(printf '"x\\ty.sh"\n"x\\ty.test.sh"\n' | _th8_m8_corpus)
else
  _th8_m="MUTATION-DID-NOT-LAND"
fi
if [[ "$_th8_m" != *'x\ty.sh"'* && "$_th8_m" == *'test.sh"'* ]]; then
  pass "th8-m8: deadening the quoted-.sh arm leaves x\\ty.sh unflagged, x\\ty.test.sh flagged"
else
  fail "th8-m8: mutant output='${_th8_m}' (want quoted .test.sh only)"
fi

# th8v — the coverage predicate's per-member truth table (#10198). A dir-less
#        corpus member is covered by: a literal member, a metachar-free glob:
#        literal (mint parity), or a well-formed root-anchored glob under
#        [[ == ]] with the dir-less conjunct — minted-edge truth only.
cases=$((cases + 1))
_th8v_out=$(
  source "$REPO_ROOT/scripts/lib/affected-glob.sh"
  _t() { local _m="$1"; shift; local -a _fx=("$@"); _th8_corpus_covered _fx "$_m" && printf '1 ' || printf '0 '; }
  _t x.test.sh 'x.test.sh'
  _t x.test.sh 'glob:x.test.sh'
  _t x.test.sh 'glob:*.test.sh'
  _t y.test.sh 'glob:*.test.sh'
  _t x.sh 'glob:*.test.sh'
  _t x.md 'glob:*.test.sh'
  _t a/x.test.sh 'glob:*.test.sh'
  _t x.test.sh 'glob:**.test.sh'
  _t x.sh 'glob:*.sh'
  _t x.test.sh 'glob:x*.test.sh'
  _t y.test.sh 'glob:x*.test.sh'
  _t x.test.sh 'scripts/'
  _t x.test.sh 'glob:scripts/*.test.sh'
  _t x.test.sh 'glob:x*/y'
  _t x.test.sh 'glob:../x/*.test.sh'
  _t x.test.sh 'glob:*'
)
if [[ "$_th8v_out" == "1 1 1 1 0 0 0 1 1 1 0 0 0 0 0 1 " ]]; then
  pass "th8v: the coverage predicate emits minted-edge truth over 16 fixture cells"
else
  fail "th8v: got '${_th8v_out}'"
fi

# th8c1: an uncovered dir-less member is named PER corpus suite (member:suite
#        pairs, no stop-at-first) — the th8 census's report shape.
cases=$((cases + 1))
_th8_fix_repo c1 x.test.sh
_th8_m=$(_TH_REPO="$TESTROOT/th8fx-c1" _th8_eval)
if [[ "$_th8_m" == *"AFFECTED_SCRIPTS_GUARD_VACUITY_FLOOR_PATHS:x.test.sh"* \
   && "$_th8_m" == *"AFFECTED_TESTS_SCRIPTS_TRIO_BASELINE_CENSUS_PATHS:x.test.sh"* ]]; then
  pass "th8c1: an uncovered dir-less member is named per corpus suite"
else
  fail "th8c1: output='${_th8_m}' (want per-suite uncovered pairs)"
fi
# th8c2: a root-anchored glob member covers the dir-less file — the grammar's
#        exit (the census's point: representable now, so not a permanent RED).
cases=$((cases + 1))
_th8_fix_repo c2 x.test.sh
_th8_m=$( _TH8_ARRAYS=(_fx8); _fx8=('glob:*.test.sh'); _TH_REPO="$TESTROOT/th8fx-c2" _th8_eval )
if [[ -z "$_th8_m" ]]; then
  pass "th8c2: a root-anchored glob member covers the dir-less file"
else
  fail "th8c2: output='${_th8_m}' (want empty — covered)"
fi
# th8c3: a dir-anchored glob does NOT cover a dir-less member (it never could).
cases=$((cases + 1))
_th8_fix_repo c3 x.test.sh
_th8_m=$( _TH8_ARRAYS=(_fx8); _fx8=('glob:knowledge-base/**.test.sh'); _TH_REPO="$TESTROOT/th8fx-c3" _th8_eval )
if [[ "$_th8_m" == "_fx8:x.test.sh" ]]; then
  pass "th8c3: a dir-anchored glob does not cover the dir-less member"
else
  fail "th8c3: output='${_th8_m}' (want _fx8:x.test.sh)"
fi
# th8m-g: deadening the root-glob coverage channel drops it — the channel binds.
cases=$((cases + 1))
if _th_fn_mut _th8_corpus_covered _th8_mut_globdead \
    'root)' \
    'root_disabled)' \
  && ( source "$REPO_ROOT/scripts/lib/affected-glob.sh"; _fx8=('glob:*.test.sh'); ! _th8_mut_globdead _fx8 x.test.sh ) \
  && ( source "$REPO_ROOT/scripts/lib/affected-glob.sh"; _fx8=('x.test.sh'); _th8_mut_globdead _fx8 x.test.sh ); then
  pass "th8m-g: deadening the root-glob channel drops the coverage (the channel binds)"
else
  fail "th8m-g: mutant did not land or coverage survived"
fi

# dup1: every AFFECTED_*_PATHS array is defined once. A later assignment of the same name silently
# replaces the earlier one, so a conflict-free merge that adds a second definition drops the first
# one's entries from the selector with no signal when they are selection-only (PR4 #10945: three
# arrays shadowed; the ratchet noticed only because the lost entries were audited pairs). Two names
# are defined twice on main today with identical entries; any other duplicate fails. Collapse those
# two and the expected list becomes empty.
cases=$((cases + 1))
_dup_names=$(grep -oE '^AFFECTED_[A-Z0-9_]+_PATHS=\(' "$REPO_ROOT/scripts/lib/test-affected-paths.sh" \
  | sort | uniq -d | tr -d '=(' | tr '\n' ' ')
_dup_want='AFFECTED_PLUGINS_SOLEUR_TEST_APPLY_DELIVERY_GAP_FOLLOWER_TEST_SH_PATHS AFFECTED_PLUGINS_SOLEUR_TEST_DIAGNOSE_INNGEST_VERIFY_WORKFLOW_TEST_SH_PATHS '
if [[ "$_dup_names" == "$_dup_want" ]]; then
  pass "dup1: only the two known identical-entry array names are defined twice"
else
  fail "dup1: duplicate AFFECTED_*_PATHS definitions differ from the known two: [${_dup_names}]"
fi

echo ""
fi
# Conservation + floor: a truncated row block must not read as green.
if (( PASS + FAIL != cases )); then
  echo "[FATAL] verdict mismatch: PASS($PASS)+FAIL($FAIL) != cases($cases) — a row was skipped" >&2
  exit 2
fi
# Ranged-sum reconciliation (ROWS-SPLIT, #11562): every declared block reached the gate and
# the gate dispatched exactly the range — a deleted block cannot hide behind
# the conservation check above.
EXPECTED_EXECUTED=$(( ROWS_HI == 0 ? DECLARED_TOTAL : ROWS_HI - ROWS_LO + 1 ))
rows_gate_floor   # shared lib: _site_seq == declared total, EXECUTED == EXPECTED_EXECUTED, >= 1
# The floor embeds the live _TH_ROOTS census (~3 cases per tracked top-level
# dir across th4/th4b/th4c): a top-level-dir REMOVAL shrinks the corpus
# legitimately — recompute the literal rather than misdiagnosing truncation.
# Ranged form (#11562): case emitters per block run 1-30 (non-uniform), so a
# MIN_CASES-scaled share false-fires on sparse arms — arm -a legitimately emits
# 19 cases in 13 blocks. The ranged floor is therefore EXPECTED_EXECUTED: every
# dispatched block must produce >=1 case. Dispatch completeness is already
# asserted by _site_seq==DECLARED_TOTAL + EXECUTED==EXPECTED_EXECUTED + the
# PASS+FAIL conservation check above; a full (unranged) run keeps MIN_CASES.
MIN_CASES=257
if (( ROWS_HI == 0 )); then MIN_ARM_CASES=$MIN_CASES; else MIN_ARM_CASES=$EXPECTED_EXECUTED; fi
if (( cases < MIN_ARM_CASES )); then
  echo "[FATAL] only $cases cases ran — below the $MIN_ARM_CASES ranged floor (MIN_CASES=$MIN_CASES full / $EXPECTED_EXECUTED dispatched blocks); a row block went missing" >&2
  exit 2
fi
echo "test-all-affected: $PASS passed, $FAIL failed of $((PASS + FAIL)) (cases=$cases)"
if (( FAIL > 0 )); then
  cat "$FAILLOG" >&2
  exit 1
fi
exit 0
