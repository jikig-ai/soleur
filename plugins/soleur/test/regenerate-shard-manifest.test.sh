#!/usr/bin/env bash
# regenerate-shard-manifest.test.sh — the offline sticky-LPT generator must
# produce deterministic, filtered, provenance-stamped manifests (#8006, ADR-240).
#
# WHY THIS EXISTS. `scripts/regenerate-shard-manifest.py` is the ONLY place shard
# assignment is computed; the runner is a pure lookup. If the generator silently
# mis-parses timings (keeps a boundary row, a skipped suite, a partial FAIL
# timing, or a fixture-leak label), the committed manifest encodes that error and
# no runtime check notices — the table is still well-formed, just wrong. Every
# exclusion rule and the sticky guarantee therefore gets its own fixture here.
#
# Fixtures are synthesized under $WORK (cq-test-fixtures-synthesized-only); no
# gh calls, no network — --timings-dir + --registered-file + --manifest seams.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
GEN="$REPO_ROOT/scripts/regenerate-shard-manifest.py"
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/regen-shard-manifest.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# Fixture GA2 runs real `git` in a throwaway repo. Sourcing the shared shell
# builder arms the #7833 git-location tripwire (an inherited GIT_DIR/
# GIT_INDEX_FILE aborts rc 97 before anything is written) and provides
# `git_fixture_env`, which GA2 calls inside its own subshell.
# shellcheck source=plugins/soleur/test/lib/git-fixture-env.sh
source "$SCRIPT_DIR/lib/git-fixture-env.sh"

# Canonical fixture-dir refusal (byte-equal to test-helpers.sh — the
# fixture-relative-assert ratchet keys on this body). NOTE: it is NOT applied
# to $WORK itself — the pre-existing fixtures' unguarded sites are recorded in
# the relative-assert baseline, which is an exact-equality ratchet; new
# fixtures guard their OWN derived roots ($FQ/$FR/$FS/$FU) so this suite adds
# zero new findings without rewriting baseline history.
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

PASS=0
FAIL=0
cases=0
pass() { PASS=$(( PASS + 1 )); echo "  PASS: $1"; }
fail() { FAIL=$(( FAIL + 1 )); echo "  FAIL: $1"; }
# Every verdict routes through check(): the case counter moves at the CALL
# site (a wrapper is the sanctioned home), never inside a terminal verdict
# helper — so PASS+FAIL vs cases can diverge and conservation is a real
# constraint, not a tautology (ADR-193; guard-vacuity-floor ARM 10d).
check() { cases=$(( cases + 1 )); "$@"; }

echo "=== regenerate-shard-manifest unit test ==="
echo ""

# --- Instrument self-test (ADR-193) -------------------------------------------------------
_p0=$PASS; _f0=$FAIL
pass "instrument self-test (expected)"
fail "instrument self-test (expected — subtracted)"
if (( PASS != _p0 + 1 || FAIL != _f0 + 1 )); then
  echo "FATAL: instrument self-test did not move both counters." >&2
  exit 2
fi
PASS=$(( PASS - 1 )); FAIL=$(( FAIL - 1 ))
echo "  (instrument self-test OK — both counters move; counters reset)"
echo ""

[[ -f "$GEN" ]] || { echo "FATAL: generator missing: $GEN" >&2; exit 2; }

# The declared N — same job-block scoping as scripts-shard-manifest.test.sh.
CI_N="$(awk -v j='^  test-scripts:' '$0 ~ j {f=1} f&&/^  [a-z][a-z0-9-]*:$/&&$0 !~ j {exit} f' "$CI_YML" \
  | grep -oE 'shard: \["1/[0123456789]+' | grep -oE '[0123456789]+$' | head -1)" || true
if [[ "$CI_N" =~ ^[0123456789]+$ ]] && (( 10#$CI_N >= 2 )); then
  check pass "ci.yml test-scripts matrix declares N=$CI_N"
else
  check fail "could not derive the test-scripts matrix N — fixtures cannot be sized"
  echo "FATAL: cannot continue without N." >&2
  exit 2
fi
N=$(( 10#$CI_N ))

gen() { # gen <timings-dir> <registered-file> <manifest-path> [extra args...]
  local td=$1 rf=$2 mf=$3; shift 3
  python3 "$GEN" --timings-dir "$td" --registered-file "$rf" --manifest "$mf" "$@"
}

# === Fixture A: exclusion rules + balanced LPT =============================================
# N*2 registered labels at 100ms each → perfect balance is 2 rows/leg, 200ms/leg.
FA="$WORK/A"; mkdir -p "$FA"
: > "$FA/registered.txt"
for i in $(seq 1 $(( N * 2 ))); do
  printf 'suite-a%02d\n' "$i" >> "$FA/registered.txt"
  printf 'suite-a%02d\t100\n' "$i" >> "$FA/timings.tsv"
done
# Rows that must be excluded: boundary, skip, partial verdicts, unregistered.
{
  printf '__run_boundary_start__\t0\n'
  printf '__run_boundary_end__\t0\n'
  printf 'declined-suite\t0\tskip=not relevant\n'
  printf 'failed-suite\t5000\tFAIL\n'
  printf 'killed-suite\t5000\tKILLED\n'
  printf 'tripped-suite\t5000\tTRIPWIRE\n'
  printf 'ghost-unregistered\t99999\n'
} >> "$FA/timings.tsv"

if gen "$FA" "$FA/registered.txt" "$WORK/A-manifest.tsv" --write > "$WORK/A-out.txt" 2> "$WORK/A-err.txt"; then
  check pass "fixture A: generator exits 0 on valid input"
else
  check fail "fixture A: generator refused valid input: $(tail -2 "$WORK/A-err.txt")"
fi

ROWS="$(grep -cv '^#' "$WORK/A-manifest.tsv" || true)"
if (( ROWS == N * 2 )); then
  check pass "fixture A: exactly $(( N * 2 )) rows — exclusions left only registered timed labels"
else
  check fail "fixture A: manifest has $ROWS rows, expected $(( N * 2 )) — an exclusion rule leaked"
fi

for banned in __run_boundary declined-suite failed-suite killed-suite tripped-suite ghost-unregistered; do
  if grep -q "$banned" "$WORK/A-manifest.tsv"; then
    check fail "excluded row '$banned' landed in the manifest"
  fi
done
check pass "boundary/skip/FAIL/KILLED/TRIPWIRE/unregistered rows all excluded"

if grep -q 'dropping priced-but-unregistered' "$WORK/A-err.txt"; then
  check pass "unregistered label drop is warned, not silent"
else
  check fail "unregistered label was dropped WITHOUT a WARN — silent filtering hides fixture leaks"
fi

# Per-leg sums must be exactly 200ms — LPT on equal items deals evenly.
SUMS="$(awk -F'\t' '!/^#/ {s[$2]+=100} END {for (l in s) print s[l]}' "$WORK/A-manifest.tsv" | sort -u)"
if [[ "$SUMS" == "200" ]]; then
  check pass "fixture A: every leg sums to exactly 200ms (LPT deals equal items evenly)"
else
  check fail "fixture A: per-leg sums diverge: $(printf '%s ' $SUMS)"
fi

# Every leg 1..N present.
LEGS="$(awk -F'\t' '!/^#/ {print $2}' "$WORK/A-manifest.tsv" | sort -un | tr '\n' ' ')"
if [[ "$LEGS" == "$(seq -s' ' 1 "$N") " || "$LEGS" == "$(seq -s' ' 1 "$N")" ]]; then
  check pass "fixture A: legs 1..$N all populated"
else
  check fail "fixture A: legs present = '$LEGS', expected 1..$N"
fi

# Determinism: regenerate, compare data rows byte-for-byte.
cp "$WORK/A-manifest.tsv" "$WORK/A-manifest-1.tsv"
gen "$FA" "$FA/registered.txt" "$WORK/A-manifest-2.tsv" --write > /dev/null 2>&1
if diff <(grep -v '^#' "$WORK/A-manifest-1.tsv") <(grep -v '^#' "$WORK/A-manifest-2.tsv") > /dev/null; then
  check pass "fixture A: regeneration is deterministic (data rows byte-identical)"
else
  check fail "fixture A: regeneration is NON-deterministic — assignment must not depend on wall state"
fi

# Header provenance.
if grep -q "^# n=$N\$" "$WORK/A-manifest.tsv" && grep -q '^# generator=' "$WORK/A-manifest.tsv" \
   && grep -q '^# generated-at=' "$WORK/A-manifest.tsv"; then
  check pass "manifest header carries n + provenance"
else
  check fail "manifest header missing n=/generator=/generated-at="
fi

# === Fixture B: sticky-LPT bounds churn ====================================================
# Imbalanced incumbent (everything on leg 1) + skewed timings: LPT MUST move rows —
# but regenerating against its OWN output must move zero (fixpoint).
FB="$WORK/B"; mkdir -p "$FB"
cp "$FA/registered.txt" "$FB/registered.txt"
cp "$FA/timings.tsv" "$FB/timings.tsv"
# Incumbent: every label on leg 1.
awk -F'\t' '!/^#/ {print $1 "\t1"}' "$WORK/A-manifest.tsv" > "$WORK/B-incumbent.tsv"
gen "$FB" "$FB/registered.txt" "$WORK/B-incumbent.tsv" --write > "$WORK/B-out1.txt" 2>/dev/null
if grep -q 'moved' "$WORK/B-out1.txt"; then
  check pass "fixture B: rebalancing an all-leg-1 incumbent reports movement"
else
  check fail "fixture B: all-leg-1 incumbent produced no 'moved' report — LPT may not be running"
fi
# Fixpoint: incumbent == own output → 0 moved.
gen "$FB" "$FB/registered.txt" "$WORK/B-incumbent.tsv" --write > "$WORK/B-out2.txt" 2>/dev/null
if grep -q ' 0 moved' "$WORK/B-out2.txt"; then
  check pass "fixture B: regenerating against own output is a fixpoint (0 moved — sticky guarantee)"
else
  check fail "fixture B: self-regeneration moved rows — sticky-LPT is churning: $(grep 'moved' "$WORK/B-out2.txt")"
fi

# === Fixture C: cross-leg duplicate warns and keeps max =====================================
FC="$WORK/C"; mkdir -p "$FC/leg1" "$FC/leg2"
printf 'dup-suite\nsolo-suite\n' > "$FC/registered.txt"
printf 'dup-suite\t100\n' > "$FC/leg1/suite-timings.tsv"
printf 'dup-suite\t900\nsolo-suite\t50\n' > "$FC/leg2/suite-timings.tsv"
gen "$FC" "$FC/registered.txt" "$WORK/C-manifest.tsv" --write > /dev/null 2> "$WORK/C-err.txt"
if grep -q 'timed on multiple legs' "$WORK/C-err.txt"; then
  check pass "fixture C: cross-leg duplicate label warns"
else
  check fail "fixture C: duplicate label across timing files produced no WARN"
fi
# max kept: with only 2 labels the 900ms dominates its leg; a 100ms dup would not.
if grep -q 'keeping max' "$WORK/C-err.txt"; then
  check pass "fixture C: duplicate merge keeps max explicitly"
else
  check fail "fixture C: WARN does not document the max-merge policy"
fi

# === Fixture D: failure modes ==============================================================
# D1: bad ms field → exit 2.
FD="$WORK/D"; mkdir -p "$FD"
printf 'x\n' > "$FD/registered.txt"
printf 'x\tnotanumber\n' > "$FD/timings.tsv"
if gen "$FD" "$FD/registered.txt" "$WORK/D-m.tsv" > /dev/null 2>&1; then
  check fail "D1: non-numeric ms field accepted — corrupt timings must refuse"
else
  check pass "D1: non-numeric ms field refuses (exit 2)"
fi
# D2: no timings at all → exit 2.
FE="$WORK/E"; mkdir -p "$FE/empty"
printf 'x\n' > "$FE/registered.txt"
if gen "$FE/empty" "$FE/registered.txt" "$WORK/E-m.tsv" > /dev/null 2>&1; then
  check fail "D2: empty timings dir accepted"
else
  check pass "D2: empty timings dir refuses (exit 2)"
fi
# D3: all timed labels unregistered → the measured set empties, the registered
# label is tabled at the floor, and a count-balanced all-floor manifest is
# still written (WARN-degrade, not a die — #9232).
FF="$WORK/F"; mkdir -p "$FF"
printf 'real-suite\n' > "$FF/registered.txt"
printf 'fake-suite\t100\n' > "$FF/timings.tsv"
if gen "$FF" "$FF/registered.txt" "$FF/m.tsv" --durations-out "$WORK/F-dur.tsv" --write > /dev/null 2> "$WORK/F-err.txt"; then
  check pass "D3: zero-registered timings degrade to an all-floor manifest"
else
  check fail "D3: all-floor degrade refused: $(tail -2 "$WORK/F-err.txt")"
fi
if grep -qF $'real-suite\t60000\tfloor' "$WORK/F-dur.tsv" 2>/dev/null; then
  check pass "D3: the registered label is tabled at DEFAULT_SUITE_MS with src=floor"
else
  check fail "D3: registered label not floored: $(cat "$WORK/F-dur.tsv" 2>/dev/null)"
fi
# D4: dry-run must NOT write the manifest.
FG="$WORK/G"; mkdir -p "$FG"
cp "$FA/registered.txt" "$FG/registered.txt"; cp "$FA/timings.tsv" "$FG/timings.tsv"
gen "$FG" "$FG/registered.txt" "$WORK/G-m.tsv" > /dev/null 2>&1
if [[ ! -f "$WORK/G-m.tsv" ]]; then
  check pass "D4: dry-run writes nothing"
else
  check fail "D4: dry-run wrote the manifest — --write must gate all writes"
fi

# === Fixture H: --group heavy binds the heavy job's N and the heavy registered set ==========
#
# The two manifests share one generator but disjoint inputs: heavy N comes from
# the test-scripts-heavy job block, the registered set from --enumerate
# scripts-heavy, and light-group labels in a heavy timing stream must be DROPPED
# (warned) — a light label in the heavy table would red the ⊆ lint while
# consuming leg weight for nothing.
CI_N_H="$(awk -v j='^  test-scripts-heavy:' '$0 ~ j {f=1} f&&/^  [a-z][a-z0-9-]*:$/&&$0 !~ j {exit} f' "$CI_YML" \
  | grep -oE 'shard: \["1/[0123456789]+' | grep -oE '[0123456789]+$' | head -1)" || true
if [[ "$CI_N_H" =~ ^[0123456789]+$ ]] && (( 10#$CI_N_H >= 1 )); then
  check pass "ci.yml test-scripts-heavy matrix declares N=$CI_N_H"
else
  check fail "could not derive the test-scripts-heavy matrix N — heavy fixtures cannot be sized"
fi

FH="$WORK/H"; mkdir -p "$FH"
printf 'heavy-a\nheavy-b\nheavy-c\n' > "$FH/registered.txt"
{
  printf 'heavy-a\t800\nheavy-b\t600\nheavy-c\t400\n'
  printf 'light-suite-1\t100\nlight-suite-2\t100\n'
} > "$FH/timings.tsv"
if gen "$FH" "$FH/registered.txt" "$WORK/H-manifest.tsv" --group heavy --write \
     > "$WORK/H-out.txt" 2> "$WORK/H-err.txt"; then
  check pass "fixture H: --group heavy generator exits 0 on valid input"
else
  check fail "fixture H: --group heavy refused valid input: $(tail -2 "$WORK/H-err.txt")"
fi
if grep -q "^# n=$(( 10#${CI_N_H:-0} ))\$" "$WORK/H-manifest.tsv" 2>/dev/null; then
  check pass "fixture H: heavy manifest header carries the HEAVY job's n, not the light N"
else
  check fail "fixture H: heavy manifest n header missing or wrong (want n=${CI_N_H}): $(grep '^# n=' "$WORK/H-manifest.tsv" 2>/dev/null)"
fi
if [[ "$(grep -cv '^#' "$WORK/H-manifest.tsv" 2>/dev/null || true)" == "3" ]] \
   && ! grep -q 'light-suite' "$WORK/H-manifest.tsv" 2>/dev/null; then
  check pass "fixture H: exactly the 3 heavy labels — light-group timings dropped"
else
  check fail "fixture H: wrong-group labels leaked into the heavy manifest"
fi
if grep -q 'dropping priced-but-unregistered' "$WORK/H-err.txt"; then
  check pass "fixture H: wrong-group drop is warned, not silent"
else
  check fail "fixture H: light-group labels dropped WITHOUT a WARN"
fi

# === Fixture I: wrong-group registration set degrades to all-floor ==========================
# A registered file containing only LIGHT labels against HEAVY timings drops
# every measured row — but registered labels still carry weight: the labels
# floor-table and the manifest is produced with a WARN (the all-floor degrade
# replaced this die site in #9232 — a count-balanced table beats an abort).
FI="$WORK/I"; mkdir -p "$FI"
printf 'light-only-1\nlight-only-2\n' > "$FI/registered.txt"
printf 'heavy-a\t800\nheavy-b\t600\n' > "$FI/timings.tsv"
if gen "$FI" "$FI/registered.txt" "$WORK/I-m.tsv" --group heavy \
     --durations-out "$WORK/I-dur.tsv" --write > /dev/null 2> "$WORK/I-err.txt"; then
  check pass "fixture I: wrong-group registration degrades to all-floor, not a die"
else
  check fail "fixture I: all-floor degrade refused: $(tail -2 "$WORK/I-err.txt")"
fi
if grep -qF $'light-only-1\t60000\tfloor' "$WORK/I-dur.tsv" 2>/dev/null \
   && grep -q 'dropping priced-but-unregistered' "$WORK/I-err.txt"; then
  check pass "fixture I: untimed registered labels floor-table; dropped timings still warn"
else
  check fail "fixture I: floor tabling or the unregistered-drop WARN is missing"
fi

# === Fixture J: multi-run aggregation by MEDIAN =============================================
# Three timing dirs — each repeatable --timings-dir is one run's artifact set.
# suite-mid measures 100/300/900 across them: the weight must be the median
# (300) — a max-merge pins the 900 spike, a mean drags to ~433 (ADR-240 amd.).
FJ1="$WORK/J1"; FJ2="$WORK/J2"; FJ3="$WORK/J3"; mkdir -p "$FJ1" "$FJ2" "$FJ3"
printf 'suite-mid\nsuite-lo\n' > "$WORK/J-registered.txt"
printf 'suite-mid\t100\nsuite-lo\t10\n' > "$FJ1/timings.tsv"
printf 'suite-mid\t300\nsuite-lo\t10\n' > "$FJ2/timings.tsv"
printf 'suite-mid\t900\nsuite-lo\t10\n' > "$FJ3/timings.tsv"
if gen "$FJ1" "$WORK/J-registered.txt" "$WORK/J-manifest.tsv" \
     --timings-dir "$FJ2" --timings-dir "$FJ3" \
     --durations-out "$WORK/J-durations.tsv" --write \
     > "$WORK/J-out.txt" 2> "$WORK/J-err.txt"; then
  check pass "fixture J: repeated --timings-dir aggregates one run per dir"
else
  check fail "fixture J: multi-run input refused: $(tail -2 "$WORK/J-err.txt")"
fi
if grep -qF $'suite-mid\t300\tmeasured' "$WORK/J-durations.tsv" 2>/dev/null; then
  check pass "fixture J: suite-mid aggregates to the MEDIAN 300ms across runs"
else
  check fail "fixture J: suite-mid is not the median: $(grep 'suite-mid' "$WORK/J-durations.tsv" 2>/dev/null)"
fi

# === Fixture K: registered-but-untimed labels table at the floor ============================
FK="$WORK/K"; mkdir -p "$FK"
printf 'timed-a\nnever-timed-b\nnever-timed-c\n' > "$FK/registered.txt"
printf 'timed-a\t400\n' > "$FK/timings.tsv"
if gen "$FK" "$FK/registered.txt" "$WORK/K-manifest.tsv" \
     --durations-out "$WORK/K-durations.tsv" --write \
     > "$WORK/K-out.txt" 2> "$WORK/K-err.txt"; then
  check pass "fixture K: generator exits 0 with untimed registered labels"
else
  check fail "fixture K: refused untimed labels: $(tail -2 "$WORK/K-err.txt")"
fi
# floor_ms = median of the measured set (only timed-a at 400) → both untimed
# labels table at 400 with src=floor; the measured row keeps src=measured.
if grep -q '^never-timed-b' "$WORK/K-manifest.tsv" \
   && grep -qF $'never-timed-b\t400\tfloor' "$WORK/K-durations.tsv" 2>/dev/null; then
  check pass "fixture K: untimed label tables in the manifest at floor_ms with src=floor"
else
  check fail "fixture K: untimed label not floored into the manifest/durations table"
fi
if grep -qF $'timed-a\t400\tmeasured' "$WORK/K-durations.tsv" 2>/dev/null; then
  check pass "fixture K: measured rows carry src=measured"
else
  check fail "fixture K: measured row lost its src=measured provenance"
fi
if grep -qi 'floor' "$WORK/K-err.txt"; then
  check pass "fixture K: floor tabling is warned, not silent"
else
  check fail "fixture K: floor tabling produced no WARN"
fi
# Two untimed labels must flow through assign() — not collapse onto one leg by
# construction (equal weights over N>=2 legs deal to distinct least-loaded legs).
LEGS_K="$(awk -F'\t' '$1 ~ /^never-timed-/ {print $2}' "$WORK/K-manifest.tsv" 2>/dev/null | sort -u | wc -l || true)"
if [[ "$LEGS_K" == "2" ]]; then
  check pass "fixture K: floor labels flow through assign() (distinct legs)"
else
  check fail "fixture K: two floor labels collapsed onto $LEGS_K leg(s) — bypassed assign()"
fi

# === Fixture L: --write to the default manifest with K != workflow N refuses ================
# The refusal must fire BEFORE any write: snapshot the committed file, attempt
# the mismatched emission, verify the bytes are untouched. No --manifest arg —
# the default path is the group's committed table.
FL="$WORK/L"; mkdir -p "$FL"
printf 'l-a\nl-b\n' > "$FL/registered.txt"
printf 'l-a\t100\nl-b\t100\n' > "$FL/timings.tsv"
SUM_BEFORE="$(cksum "$REPO_ROOT/scripts/suite-shard-legs.tsv")"
if python3 "$GEN" --timings-dir "$FL" --registered-file "$FL/registered.txt" \
     --legs "$(( N + 1 ))" --write > /dev/null 2> "$WORK/L-err.txt"; then
  check fail "fixture L: --legs $(( N + 1 )) --write at the DEFAULT path succeeded — a committed n-mismatch must refuse"
else
  check pass "fixture L: default-path --write with K != workflow N exits non-zero"
fi
if [[ "$(cksum "$REPO_ROOT/scripts/suite-shard-legs.tsv")" == "$SUM_BEFORE" ]]; then
  check pass "fixture L: refusal fired before the write — committed manifest untouched"
else
  check fail "fixture L: the refusal left the committed manifest rewritten"
fi
if grep -qiE 'mismatch|--legs|declares' "$WORK/L-err.txt"; then
  check pass "fixture L: the refusal names the n-mismatch"
else
  check fail "fixture L: refusal stderr does not explain the mismatch: $(tail -2 "$WORK/L-err.txt")"
fi

# === Fixture M: --durations input wins over --timings-dir ===================================
# The durations file says m-a is heavy (1000); the timings dir says it is light
# (100). Precedence --durations > --timings-dir pins the emitted weight to the
# file's value — and the report's provenance names the source that fed.
FM="$WORK/M"; mkdir -p "$FM"
printf 'm-a\nm-b\n' > "$FM/registered.txt"
printf 'm-a\t100\nm-b\t1000\n' > "$FM/timings.tsv"
printf 'm-a\t1000\tmeasured\nm-b\t100\tmeasured\n' > "$FM/in-durations.tsv"
if gen "$FM" "$FM/registered.txt" "$WORK/M-manifest.tsv" \
     --durations "$FM/in-durations.tsv" --durations-out "$WORK/M-durations.tsv" --write \
     > "$WORK/M-out.txt" 2> "$WORK/M-err.txt"; then
  check pass "fixture M: --durations input exits 0"
else
  check fail "fixture M: --durations input refused: $(tail -2 "$WORK/M-err.txt")"
fi
if grep -qF $'m-a\t1000\tmeasured' "$WORK/M-durations.tsv" 2>/dev/null; then
  check pass "fixture M: the durations file's weights drive the packing, not the dir's"
else
  check fail "fixture M: --durations ignored — $(grep 'm-a' "$WORK/M-durations.tsv" 2>/dev/null)"
fi
if grep -q 'source: durations:' "$WORK/M-out.txt"; then
  check pass "fixture M: provenance names the durations source that actually fed"
else
  check fail "fixture M: report provenance does not name the --durations source"
fi

# === Fixture N: an all-floor durations file still packs (must-pass) ==========================
# src=floor rows in an input file are estimates, not measurements: they re-derive
# as floor on re-pack (floor never launders into measured) and a file of ONLY
# floor rows still produces a valid manifest.
FN="$WORK/N"; mkdir -p "$FN"
printf 'n-a\nn-b\n' > "$FN/registered.txt"
printf 'n-a\t60000\tfloor\nn-b\t60000\tfloor\n' > "$FN/in-durations.tsv"
if python3 "$GEN" --durations "$FN/in-durations.tsv" --registered-file "$FN/registered.txt" \
     --manifest "$WORK/N-manifest.tsv" --durations-out "$WORK/N-durations.tsv" --write \
     > "$WORK/N-out.txt" 2> "$WORK/N-err.txt"; then
  check pass "fixture N: all-floor durations input still packs (exit 0)"
else
  check fail "fixture N: all-floor durations input refused: $(tail -2 "$WORK/N-err.txt")"
fi
if grep -qF $'n-a\t60000\tfloor' "$WORK/N-durations.tsv" 2>/dev/null \
   && ! grep -qF $'\tmeasured' "$WORK/N-durations.tsv" 2>/dev/null; then
  check pass "fixture N: floor rows re-derive as floor — never re-read as measured"
else
  check fail "fixture N: a src=floor row laundered into measured: $(cat "$WORK/N-durations.tsv" 2>/dev/null)"
fi

# === Fixture EST: src=estimate provenance tier (#11647) =====================================
# An estimate is a DECLARED seeded price: it supplies weight to the packing like
# a measurement, but it must re-emit src=estimate (never launder to measured),
# and it must stay OUT of the floor median — a seeded arm price is not a
# measurement, so it can never anchor the median new labels floor at.
FE1="$WORK/EST1"; mkdir -p "$FE1"; assert_fixture_dir "$FE1"
printf 'e-a\ne-b\ne-c\n' > "$FE1/registered.txt"
printf 'e-a\t1000\tmeasured\ne-b\t90000\testimate\n' > "$FE1/in-durations.tsv"
if python3 "$GEN" --durations "$FE1/in-durations.tsv" \
     --registered-file "$FE1/registered.txt" --manifest "$FE1/manifest.tsv" \
     --durations-out "$FE1/durations.tsv" --write \
     > "$FE1/out.txt" 2> "$FE1/err.txt"; then
  check pass "fixture EST1: mixed measured+estimate --durations input exits 0"
else
  check fail "fixture EST1: refused: $(tail -2 "$FE1/err.txt")"
fi
# Weight supply: e-b's declared 90000ms prices its leg — if the estimate had
# been dropped or floored at 1000, no leg would sum to 90000.
if grep -qE 'leg [0-9]+/[0-9]+: 90000ms' "$FE1/out.txt"; then
  check pass "fixture EST1: the estimate row supplies its weight to the packing"
else
  check fail "fixture EST1: estimate weight did not reach the packing: $(grep 'leg ' "$FE1/out.txt")"
fi
if grep -qF $'e-b\t90000\testimate' "$FE1/durations.tsv" 2>/dev/null \
   && ! grep -qF $'e-b\t90000\tmeasured' "$FE1/durations.tsv" 2>/dev/null; then
  check pass "fixture EST1: estimate re-emits src=estimate — never launders to measured"
else
  check fail "fixture EST1: estimate provenance lost: $(grep 'e-b' "$FE1/durations.tsv" 2>/dev/null)"
fi
# Floor-median exclusion: the measured set is {e-a: 1000} — e-c must floor at
# 1000, NOT at median(1000, 90000) = 45500 (the blended median an
# est-anchored pool would produce).
if grep -qF $'e-c\t1000\tfloor' "$FE1/durations.tsv" 2>/dev/null; then
  check pass "fixture EST1: untimed label floors at the MEASURED-only median — estimate excluded"
else
  check fail "fixture EST1: the estimate anchored the floor median: $(grep 'e-c' "$FE1/durations.tsv" 2>/dev/null)"
fi

# EST2: an estimates-ONLY --durations input empties the measured pool — floor
# falls back to DEFAULT_SUITE_MS (60000) WITH a WARN, mirroring the
# incremental path's no-measured-rows degrade.
FE2="$WORK/EST2"; mkdir -p "$FE2"; assert_fixture_dir "$FE2"
printf 'f-a\nf-b\nf-c\n' > "$FE2/registered.txt"
printf 'f-a\t7000\testimate\nf-b\t8000\testimate\n' > "$FE2/in-durations.tsv"
if python3 "$GEN" --durations "$FE2/in-durations.tsv" \
     --registered-file "$FE2/registered.txt" --manifest "$FE2/manifest.tsv" \
     --durations-out "$FE2/durations.tsv" --write \
     > "$FE2/out.txt" 2> "$FE2/err.txt"; then
  check pass "fixture EST2: estimates-only --durations input still packs (exit 0)"
else
  check fail "fixture EST2: refused: $(tail -2 "$FE2/err.txt")"
fi
if grep -qF $'f-a\t7000\testimate' "$FE2/durations.tsv" 2>/dev/null \
   && grep -qF $'f-c\t60000\tfloor' "$FE2/durations.tsv" 2>/dev/null; then
  check pass "fixture EST2: est rows keep weight+provenance; untimed label floors at DEFAULT_SUITE_MS"
else
  check fail "fixture EST2: wrong rows: $(grep -v '^#' "$FE2/durations.tsv" 2>/dev/null)"
fi
if grep -q 'no measured rows' "$FE2/err.txt"; then
  check pass "fixture EST2: the empty measured pool warns (DEFAULT_SUITE_MS fallback is audible)"
else
  check fail "fixture EST2: est-only input produced no no-measured-rows WARN: $(cat "$FE2/err.txt")"
fi

# EST3: estimate→measured is a NAMED drift-gate note — an estimate that finally
# measures is the drift event the gate exists to name. Baseline: g-a estimate
# + a 100s measured anchor so the +5000 growth stays under the 10% total cap.
FE3="$WORK/EST3"; mkdir -p "$FE3"; assert_fixture_dir "$FE3"
printf 'g-a\ng-anchor\n' > "$FE3/registered.txt"
printf 'g-a\t3000\testimate\ng-anchor\t100000\tmeasured\n' > "$FE3/baseline.tsv"
printf 'g-a\t5000\ng-anchor\t100000\n' > "$FE3/timings.tsv"
if gen "$FE3" "$FE3/registered.txt" "$FE3/manifest.tsv" \
     --durations-out "$FE3/durations.tsv" \
     --baseline-durations "$FE3/baseline.tsv" --write \
     > "$FE3/out.txt" 2> "$FE3/err.txt"; then
  check pass "fixture EST3: estimate→measured write greens (exempt per-suite)"
else
  check fail "fixture EST3: refused: $(tail -2 "$FE3/err.txt")"
fi
if grep -q "estimate→measured 'g-a'" "$FE3/out.txt"; then
  check pass "fixture EST3: estimate→measured emits its named note"
else
  check fail "fixture EST3: est→measured went unnamed: $(grep 'drift gate' "$FE3/out.txt" "$FE3/err.txt" 2>/dev/null)"
fi

# EST4: measured→estimate is a NAMED downgrade note — the inverse laundering
# direction. Baseline h-a measured; the --durations input restamps it estimate.
FE4="$WORK/EST4"; mkdir -p "$FE4"; assert_fixture_dir "$FE4"
printf 'h-a\nh-anchor\n' > "$FE4/registered.txt"
printf 'h-a\t5000\tmeasured\nh-anchor\t100000\tmeasured\n' > "$FE4/baseline.tsv"
printf 'h-a\t3000\testimate\nh-anchor\t100000\tmeasured\n' > "$FE4/in-durations.tsv"
if python3 "$GEN" --durations "$FE4/in-durations.tsv" \
     --registered-file "$FE4/registered.txt" --manifest "$FE4/manifest.tsv" \
     --durations-out "$FE4/durations.tsv" \
     --baseline-durations "$FE4/baseline.tsv" --write \
     > "$FE4/out.txt" 2> "$FE4/err.txt"; then
  check pass "fixture EST4: measured→estimate write greens (a note, not a gate)"
else
  check fail "fixture EST4: refused: $(tail -2 "$FE4/err.txt")"
fi
if grep -q "measured→estimate 'h-a'" "$FE4/out.txt"; then
  check pass "fixture EST4: measured→estimate emits its named downgrade note"
else
  check fail "fixture EST4: measured→est went unnamed: $(grep 'drift gate' "$FE4/out.txt" "$FE4/err.txt" 2>/dev/null)"
fi

# === Fixture O: zero usable timing rows → all-floor WARN-degrade =============================
# Files exist but every row is excluded → the measured set is empty. The
# generator warns and still writes a count-balanced all-floor manifest at
# DEFAULT_SUITE_MS (the die this replaces is fixture D3's original contract).
FO="$WORK/O"; mkdir -p "$FO"
printf 'o-a\no-b\n' > "$FO/registered.txt"
printf '__run_boundary_start__\t0\n' > "$FO/timings.tsv"
if gen "$FO" "$FO/registered.txt" "$WORK/O-manifest.tsv" \
     --durations-out "$WORK/O-durations.tsv" --write \
     > /dev/null 2> "$WORK/O-err.txt"; then
  check pass "fixture O: timings-empty input produces an all-floor manifest"
else
  check fail "fixture O: all-floor degrade refused: $(tail -2 "$WORK/O-err.txt")"
fi
if grep -qi 'floor' "$WORK/O-err.txt" \
   && [[ "$(grep -c '^o-[ab]' "$WORK/O-manifest.tsv" 2>/dev/null)" == "2" ]]; then
  check pass "fixture O: all-floor degrade warns and tables every registered label"
else
  check fail "fixture O: all-floor manifest/WARN missing: $(tail -2 "$WORK/O-err.txt")"
fi
if grep -qF $'o-a\t60000\tfloor' "$WORK/O-durations.tsv" 2>/dev/null; then
  check pass "fixture O: nothing measured → floor falls back to DEFAULT_SUITE_MS"
else
  check fail "fixture O: DEFAULT_SUITE_MS fallback missing from durations table"
fi

# === Fixture P: --run paginates the artifacts listing =======================================
# A run with more than one page of artifacts must not silently drop the tail:
# page 1 carries 99 fillers + one timing artifact, page 2 carries the ONLY copy
# of page2-only-suite. A single-page fetch merges the page-1 leg and quietly
# loses page 2 — indistinguishable from a leg that died before its feed write.
# The stub also answers the unpaginated `?per_page=100` shape (returns page 1)
# so the mutation "revert to a single fetch" is expressible and goes RED.
FP="$WORK/P"; mkdir -p "$FP/bin"
printf 'page1-suite\npage2-only-suite\n' > "$FP/registered.txt"
: > "$FP/calls.log"
# Artifact zips: each matching artifact is a zip holding suite-timings.tsv.
python3 - "$FP" <<'PYEOF'
import sys, zipfile
fp = sys.argv[1]
zipfile.ZipFile(f"{fp}/art-9001.zip", "w").writestr(
    "suite-timings.tsv", "page1-suite\t111\n")
zipfile.ZipFile(f"{fp}/art-9002.zip", "w").writestr(
    "suite-timings.tsv", "page2-only-suite\t222\n")
PYEOF
{
  printf '{"total_count":101,"artifacts":['
  for i in $(seq 1 99); do printf '{"id":%d,"name":"filler-art-%d"},' "$i" "$i"; done
  printf '{"id":9001,"name":"suite-timings-scripts-1"}]}'
} > "$FP/arts-p1.json"
printf '{"total_count":101,"artifacts":[{"id":9002,"name":"suite-timings-scripts-2"}]}' \
  > "$FP/arts-p2.json"
cat > "$FP/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FIXTURE_DIR/calls.log"
url="${2:-}"   # argv shape: gh api <url>
# `&page=N` is anchored on the '&' (a bare 'page=N' substring matches the
# 'per_page=100' in EVERY request) AND end-anchored — '&page=1' as a non-final
# pattern would also match '&page=10'/'&page=100' and silently re-serve page 1.
case "$url" in
  *'/artifacts?'*'&page=2')
    cat "$FIXTURE_DIR/arts-p2.json" ;;
  *'/artifacts?'*'&page=1'|*'/artifacts?per_page=100')
    cat "$FIXTURE_DIR/arts-p1.json" ;;
  *'/artifacts/'*'/zip')
    aid="$(printf '%s' "$url" | sed -nE 's#.*/artifacts/([0-9]+)/zip#\1#p')"
    cat "$FIXTURE_DIR/art-$aid.zip" ;;
  *) echo "STUB-UNEXPECTED: $*" >> "$FIXTURE_DIR/calls.log"; exit 64 ;;
esac
STUB
chmod +x "$FP/bin/gh"

if FIXTURE_DIR="$FP" PATH="$FP/bin:$PATH" python3 "$GEN" --run 4242 --group light \
     --registered-file "$FP/registered.txt" --manifest "$WORK/P-manifest.tsv" \
     --durations-out "$WORK/P-durations.tsv" --write \
     > "$WORK/P-out.txt" 2> "$WORK/P-err.txt"; then
  check pass "fixture P: --run against a two-page artifact set exits 0"
else
  check fail "fixture P: --run fetch refused: $(tail -2 "$WORK/P-err.txt")"
fi
if grep -qF $'page1-suite\t111\tmeasured' "$WORK/P-durations.tsv" 2>/dev/null \
   && grep -qF $'page2-only-suite\t222\tmeasured' "$WORK/P-durations.tsv" 2>/dev/null; then
  check pass "fixture P: timing artifacts on BOTH pages merged (listing paginated)"
else
  check fail "fixture P: a page-2-only artifact was dropped — the artifacts listing truncated at page 1"
fi
if grep -qF '&page=2' "$FP/calls.log"; then
  check pass "fixture P: the artifacts call actually fetched page 2 (call-shape, not just output)"
else
  check fail "fixture P: no page=2 call in the stub's argv log — pagination never ran"
fi

# === Fixture Q: --incremental pins incumbents, tables only new labels =========
# The add/remove regen path (P3, #9402, ADR-240 amd.): incumbent rows pin
# byte-verbatim, unregistered rows drop, and registered-but-untabled labels
# deal onto least-loaded legs priced by the committed durations table — no
# timing fetch, and the durations table takes only the parity delta (dropped
# rows out, new labels in at floor; measured rows byte-identical).
# inc <registered-file> <manifest> <durations> [extra args...]
inc() {
  local rf=$1 mf=$2 df=$3; shift 3
  python3 "$GEN" --incremental --registered-file "$rf" \
    --manifest "$mf" --durations "$df" "$@"
}
FQ="$WORK/Q"; mkdir -p "$FQ"; assert_fixture_dir "$FQ"
: > "$FQ/registered.txt"
printf '# fixture incumbent\n# n=%s\n' "$N" > "$FQ/manifest.tsv"
# The durations fixture is written label-sorted (q-ghost sorts before
# q-inc-*) so the delta's kept-rows check is a pure byte/order comparison.
printf 'q-ghost\t50\tmeasured\n' > "$FQ/durations.tsv"
for i in $(seq 1 "$N"); do
  printf 'q-inc-%02d\n' "$i" >> "$FQ/registered.txt"
  printf 'q-inc-%02d\t%d\n' "$i" "$i" >> "$FQ/manifest.tsv"
  printf 'q-inc-%02d\t%d\tmeasured\n' "$i" "$(( i * 100 ))" >> "$FQ/durations.tsv"
done
printf 'q-ghost\t%d\n' "$N" >> "$FQ/manifest.tsv"   # unregistered — must drop
printf 'q-new-1\nq-new-2\n' >> "$FQ/registered.txt" # untabled — must place
# Snapshot the durations rows that must survive the delta byte-identical.
grep -v 'q-ghost' "$FQ/durations.tsv" > "$FQ/kept-durations.before"
if inc "$FQ/registered.txt" "$FQ/manifest.tsv" "$FQ/durations.tsv" --write \
     > "$FQ/out.txt" 2> "$FQ/err.txt"; then
  check pass "fixture Q: --incremental --write exits 0"
else
  check fail "fixture Q: --incremental refused: $(tail -2 "$FQ/err.txt")"
fi
# Every kept incumbent row pins byte-verbatim — legs identical, zero moved.
PIN_OK=1
for i in $(seq 1 "$N"); do
  grep -qxF "$(printf 'q-inc-%02d\t%d' "$i" "$i")" "$FQ/manifest.tsv" || PIN_OK=0
done
if (( PIN_OK )); then
  check pass "fixture Q: all $N incumbent rows pin verbatim"
else
  check fail "fixture Q: an incumbent row moved — incremental must never rebalance"
fi
if grep -q ' 0 moved' "$FQ/out.txt"; then
  check pass "fixture Q: the report confirms 0 moved"
else
  check fail "fixture Q: report does not confirm zero movement: $(grep 'moved' "$FQ/out.txt")"
fi
if grep -q 'q-ghost' "$FQ/manifest.tsv"; then
  check fail "fixture Q: unregistered incumbent row retained — stale rows must drop"
else
  check pass "fixture Q: unregistered incumbent row dropped"
fi
if grep -qi 'unregistered\|dropping' "$FQ/err.txt"; then
  check pass "fixture Q: the stale-row drop is warned, not silent"
else
  check fail "fixture Q: stale incumbent row dropped WITHOUT a WARN"
fi
# Load-aware placement: leg i is priced i*100 → leg 1 is the lightest.
NEW1="$(awk -F'\t' '$1=="q-new-1" {print $2}' "$FQ/manifest.tsv")"
if [[ "$NEW1" == "1" ]]; then
  check pass "fixture Q: new label lands on the least-loaded incumbent leg"
else
  check fail "fixture Q: q-new-1 landed on leg $NEW1 — expected leg 1 (lightest incumbent load)"
fi
# Dealt by load, not parked: once q-new-1 joins leg 1 at floor_ms the next
# least-loaded leg is leg 2 (200ms < 100ms+floor for N>=3) — q-new-2 must go
# there. Two new labels piling onto leg 1 is the Guard-2 mutation.
NEW2="$(awk -F'\t' '$1=="q-new-2" {print $2}' "$FQ/manifest.tsv")"
if (( N >= 3 )); then
  if [[ "$NEW2" == "2" ]]; then
    check pass "fixture Q: second new label deals to the NEXT least-loaded leg (load-aware)"
  else
    check fail "fixture Q: q-new-2 landed on leg $NEW2 — new labels must spread by load, not pile on one leg"
  fi
fi
# The durations table takes ONLY the parity delta: the dropped label's row
# leaves, each new label merges in at floor_ms (median of the measured set
# {50, 100, 200 .. 100*N}, derived from N below — a literal here encodes one
# K and breaks the suite on every matrix resize, as the 7 -> 8 bump showed)
# with src=floor, and every retained row is byte-identical — incremental
# never recomputes a measurement.
if diff "$FQ/kept-durations.before" <(grep -v 'q-new-' "$FQ/durations.tsv") > /dev/null; then
  check pass "fixture Q: every retained durations row is byte-identical after the delta"
else
  check fail "fixture Q: the delta recomputed a measured row: $(diff "$FQ/kept-durations.before" <(grep -v 'q-new-' "$FQ/durations.tsv") | head -4)"
fi
if ! grep -q 'q-ghost' "$FQ/durations.tsv"; then
  check pass "fixture Q: dropped label's durations row removed (manifest/durations parity)"
else
  check fail "fixture Q: durations still tables the dropped label — check_durations parity would red"
fi
FLOOR_Q="$(python3 -c 'import statistics,sys; n=int(sys.argv[1]); print(int(statistics.median([50]+[100*i for i in range(1,n+1)])))' "$N")"
[[ "$FLOOR_Q" =~ ^[0-9]+$ ]] || { echo "FATAL: fixture Q could not derive its expected floor from N=$N"; exit 1; }
if grep -qF "$(printf 'q-new-1\t%s\tfloor' "$FLOOR_Q")" "$FQ/durations.tsv" \
   && grep -qF "$(printf 'q-new-2\t%s\tfloor' "$FLOOR_Q")" "$FQ/durations.tsv"; then
  check pass "fixture Q: new labels merge into durations as floor rows (${FLOOR_Q}ms, src=floor)"
else
  check fail "fixture Q: new labels missing their floor durations rows"
fi
MLABELS_Q="$(grep -v '^#' "$FQ/manifest.tsv" | cut -f1 | sort -u || true)"
DLABELS_Q="$(grep -vE '^[[:space:]]*(#|$)' "$FQ/durations.tsv" | cut -f1 | sort -u || true)"
if [[ "$MLABELS_Q" == "$DLABELS_Q" ]]; then
  check pass "fixture Q: manifest and durations label sets stay equal after the delta"
else
  check fail "fixture Q: label sets diverge — manifest=[$(printf '%s ' $MLABELS_Q)] durations=[$(printf '%s ' $DLABELS_Q)]"
fi
if grep -vE '^[[:space:]]*(#|$)' "$FQ/durations.tsv" | cut -f1 | LC_ALL=C sort -c 2>/dev/null; then
  check pass "fixture Q: durations rows stay label-sorted after the delta"
else
  check fail "fixture Q: the delta left durations rows unsorted — the lint's sort check would red"
fi
# The emitted header's regen: hint must route operators to --incremental for
# add/remove regens — the plan's Dependencies & Risks flag.
if grep -q '^# regen:.*--incremental' "$FQ/manifest.tsv"; then
  check pass "fixture Q: emitted header's regen: hint names --incremental"
else
  check fail "fixture Q: regen: hint does not name --incremental: $(grep '^# regen:' "$FQ/manifest.tsv")"
fi

# === Fixture R: add-one-suite incremental diff is exactly +1 row ==============
FR="$WORK/R"; mkdir -p "$FR"; assert_fixture_dir "$FR"
printf 'r-a\nr-b\nr-new\n' > "$FR/registered.txt"
{ printf '# fixture incumbent\n# n=%s\n' "$N"
  printf 'r-a\t1\nr-b\t2\n'; } > "$FR/manifest.tsv"
printf 'r-a\t100\tmeasured\nr-b\t100\tmeasured\n' > "$FR/durations.tsv"
cp "$FR/manifest.tsv" "$FR/manifest.before"
cp "$FR/durations.tsv" "$FR/durations.before"
if inc "$FR/registered.txt" "$FR/manifest.tsv" "$FR/durations.tsv" --write \
     > /dev/null 2> "$FR/err.txt"; then
  check pass "fixture R: add-one --incremental --write exits 0"
else
  check fail "fixture R: add-one regen refused: $(tail -2 "$FR/err.txt")"
fi
# <(...) inside $(...) trips bash's paren matcher — extract rows to files first.
grep -v '^#' "$FR/manifest.before" > "$FR/before.rows"
grep -v '^#' "$FR/manifest.tsv" > "$FR/after.rows"
DIFF_R="$(diff "$FR/before.rows" "$FR/after.rows" || true)"
ADDED_R="$(printf '%s\n' "$DIFF_R" | grep -c '^> ' || true)"
REMOVED_R="$(printf '%s\n' "$DIFF_R" | grep -c '^< ' || true)"
if [[ "$ADDED_R" == "1" && "$REMOVED_R" == "0" ]] \
   && printf '%s\n' "$DIFF_R" | grep -cE >/dev/null $'^> r-new\t[0-9]+$'; then
  check pass "fixture R: add-one regen diffs exactly +1 row (r-new); zero moved/removed"
else
  check fail "fixture R: add-one diff is not the single new row: $DIFF_R"
fi
# The durations delta mirrors it: exactly +1 floor row (median of
# {100,100} = 100), the measured rows byte-identical.
grep -v '^#' "$FR/durations.before" > "$FR/dur-before.rows"
grep -v '^#' "$FR/durations.tsv" > "$FR/dur-after.rows"
DIFF_RD="$(diff "$FR/dur-before.rows" "$FR/dur-after.rows" || true)"
if [[ "$(printf '%s\n' "$DIFF_RD" | grep -c '^> ' || true)" == "1" \
   && "$(printf '%s\n' "$DIFF_RD" | grep -c '^< ' || true)" == "0" ]] \
   && printf '%s\n' "$DIFF_RD" | grep -cF >/dev/null $'> r-new\t100\tfloor'; then
  check pass "fixture R: durations delta is exactly +1 floor row (r-new at 100ms)"
else
  check fail "fixture R: durations delta is not the single floor row: $DIFF_RD"
fi

# === Fixture GA: incremental regen keeps both `# generated-at=` lines =========
# An incremental run measures nothing, so the last measured stamp is the honest
# one: --incremental --write must leave the manifest's AND the durations
# table's `# generated-at=` line byte-identical, while a full regen restamps.
# The stamp churn was the line every suite-adding PR rewrote — the only
# conflict in both tables on #13467 and #13216. The base pair comes from a
# FULL regen: write_durations_delta() only rewrites header lines that already
# exist, so only render_durations() can give the table its header. Each file
# then carries its OWN sentinel, so a mutant that copies one file's stamp into
# the other is caught. No row here depends on two runs stamping different
# seconds (the stamp has one-second resolution).
# Helpers first: the fixture scanners bound a guard's reach at the nearest
# function head above a write, so every write below sits after its guard.
ga_stamps() { grep '^# generated-at=' "$1" || true; }
# ga_sentinel <manifest> <durations>: stamp each file with its own sentinel.
ga_sentinel() {
  sed -i "s|^# generated-at=.*|$GA_M_SENT|" "$1"
  sed -i "s|^# generated-at=.*|$GA_D_SENT|" "$2"
}
# ga2_branch <branch> <new-label>: (GA2 subshell only) branch off main,
# register one label, run --incremental --write, commit.
ga2_branch() {
  assert_fixture_dir "$r"; assert_fixture_dir "$FGA2"
  git -C "$r" checkout -q -b "$1" main || exit 2
  { cat "$FGA/registered.base"; printf '%s\n' "$2"; } > "$FGA2/reg-$1.txt"
  inc "$FGA2/reg-$1.txt" "$r/manifest.tsv" "$r/manifest.tsv.durations.tsv" --write \
    > /dev/null 2>&1 || exit 2
  git -C "$r" commit -qam "add $2" || exit 2
}
# ga2_control <branch> <stamp>: (GA2 subshell only) a copy of <branch> with
# both tables' `# generated-at=` line set to <stamp>, committed.
ga2_control() {
  assert_fixture_dir "$r"; assert_fixture_dir "$FGA2"
  git -C "$r" checkout -q -b "$1-ctl" "$1" || exit 2
  sed -i "s|^# generated-at=.*|$2|" "$r/manifest.tsv" "$r/manifest.tsv.durations.tsv"
  git -C "$r" commit -qam "control stamp $2" || exit 2
  git -C "$r" show "$1-ctl:manifest.tsv" | grep '^# generated-at=' > "$FGA2/$1-ctl.stamp" || exit 2
}
FGA="$WORK/GA"; mkdir -p "$FGA/timings"; assert_fixture_dir "$FGA"
GA_M="$FGA/manifest.tsv"; GA_D="$FGA/manifest.tsv.durations.tsv"
GA_FM="$FGA/full-manifest.tsv"; GA_FD="$FGA/full-manifest.tsv.durations.tsv"
GA_NM="$FGA/nostamp-manifest.tsv"; GA_ND="$FGA/nostamp-durations.tsv"
assert_fixture_dir "$GA_M"; assert_fixture_dir "$GA_D"; assert_fixture_dir "$GA_FM"
assert_fixture_dir "$GA_FD"; assert_fixture_dir "$GA_NM"; assert_fixture_dir "$GA_ND"
GA_RE='^# generated-at=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
GA_M_SENT='# generated-at=2001-01-01T00:00:00Z'
GA_D_SENT='# generated-at=2002-02-02T00:00:00Z'
: > "$FGA/registered.base"
for l in ga-b ga-c ga-d ga-e ga-f ga-g; do
  printf '%s\n' "$l" >> "$FGA/registered.base"
  printf '%s\t1000\n' "$l" >> "$FGA/timings/timings.tsv"
done
if gen "$FGA/timings" "$FGA/registered.base" "$GA_M" --write \
     > "$FGA/base-out.txt" 2> "$FGA/base-err.txt" && [[ -f "$GA_D" ]]; then
  check pass "fixture GA: full regen builds the base manifest + durations pair"
else
  check fail "fixture GA: full regen base failed: $(tail -2 "$FGA/base-err.txt")"
fi
ga_sentinel "$GA_M" "$GA_D"

# T1a: one incremental add keeps each file's own sentinel byte for byte.
if [[ "$(ga_stamps "$GA_M")" == "$GA_M_SENT" && "$(ga_stamps "$GA_D")" == "$GA_D_SENT" ]]; then
  check pass "T1a precondition: each file carries exactly its own sentinel before the run"
else
  check fail "T1a precondition: sentinels missing — manifest=[$(ga_stamps "$GA_M")] durations=[$(ga_stamps "$GA_D")]"
fi
{ cat "$FGA/registered.base"; printf 'ga-m1\n'; } > "$FGA/registered.txt"
inc "$FGA/registered.txt" "$GA_M" "$GA_D" --write > "$FGA/t1a-out.txt" 2> "$FGA/t1a-err.txt" || true
if [[ "$(ga_stamps "$GA_M")" == "$GA_M_SENT" ]]; then
  check pass "T1a: --incremental --write keeps the manifest's # generated-at= line byte for byte"
else
  check fail "T1a: the manifest's stamp changed under --incremental: [$(ga_stamps "$GA_M")] (want $GA_M_SENT)"
fi
if [[ "$(ga_stamps "$GA_D")" == "$GA_D_SENT" ]]; then
  check pass "T1a: --incremental --write keeps the durations table's # generated-at= line byte for byte"
else
  check fail "T1a: the durations stamp changed under --incremental: [$(ga_stamps "$GA_D")] (want $GA_D_SENT)"
fi
if grep -qE $'^ga-m1\t[0-9]+$' "$GA_M" && grep -qE $'^ga-m1\t[0-9]+\tfloor$' "$GA_D"; then
  check pass "T1a: the run did write — ga-m1 is tabled in both files"
else
  check fail "T1a: ga-m1 missing from a table — the run wrote nothing: $(tail -2 "$FGA/t1a-err.txt")"
fi

# T1b: a SECOND incremental add still keeps both sentinels.
printf 'ga-m2\n' >> "$FGA/registered.txt"
inc "$FGA/registered.txt" "$GA_M" "$GA_D" --write > /dev/null 2> "$FGA/t1b-err.txt" || true
if [[ "$(ga_stamps "$GA_M")" == "$GA_M_SENT" && "$(ga_stamps "$GA_D")" == "$GA_D_SENT" ]] \
   && grep -qE $'^ga-m2\t' "$GA_M"; then
  check pass "T1b: a second incremental add still keeps both # generated-at= lines"
else
  check fail "T1b: second add restamped — manifest=[$(ga_stamps "$GA_M")] durations=[$(ga_stamps "$GA_D")]"
fi

# T1e: no delta → both files byte-identical. Re-sentinel first (a no-op when
# T1b held) so the verdict never rests on two runs landing in one second.
ga_sentinel "$GA_M" "$GA_D"
cp "$GA_M" "$FGA/t1e-manifest.before"; cp "$GA_D" "$FGA/t1e-durations.before"
inc "$FGA/registered.txt" "$GA_M" "$GA_D" --write > /dev/null 2> "$FGA/t1e-err.txt" || true
if cmp -s "$FGA/t1e-manifest.before" "$GA_M" && cmp -s "$FGA/t1e-durations.before" "$GA_D"; then
  check pass "T1e: a no-delta --incremental --write leaves both files byte-identical"
else
  check fail "T1e: a no-delta run changed bytes: $(diff "$FGA/t1e-manifest.before" "$GA_M" | head -4) $(diff "$FGA/t1e-durations.before" "$GA_D" | head -4)"
fi

# T1c: a FULL regen over a sentinel-stamped pair still restamps both files.
cp "$GA_M" "$GA_FM"; cp "$GA_D" "$GA_FD"; ga_sentinel "$GA_FM" "$GA_FD"
gen "$FGA/timings" "$FGA/registered.base" "$GA_FM" --write > /dev/null 2> "$FGA/t1c-err.txt" || true
GA_FM_S="$(ga_stamps "$GA_FM")"; GA_FD_S="$(ga_stamps "$GA_FD")"
if [[ "$GA_FM_S" != "$GA_M_SENT" && "$GA_FD_S" != "$GA_D_SENT" ]] \
   && grep -qE "$GA_RE" <<<"$GA_FM_S" && grep -qE "$GA_RE" <<<"$GA_FD_S" \
   && [[ "$(printf '%s\n' "$GA_FM_S" | wc -l)" -eq 1 && "$(printf '%s\n' "$GA_FD_S" | wc -l)" -eq 1 ]]; then
  check pass "T1c: a full --timings-dir regen restamps both # generated-at= lines"
else
  check fail "T1c: full regen kept a stale stamp — manifest=[$GA_FM_S] durations=[$GA_FD_S]: $(tail -2 "$FGA/t1c-err.txt")"
fi

# T1d (must-PASS, non-canonical): an incumbent with NO # generated-at= line
# gets exactly one well-formed stamp (a kept `None` would read
# `# generated-at=None` and fail the regex).
grep -v '^# generated-at=' "$GA_M" > "$GA_NM" || true
cp "$GA_D" "$GA_ND"
{ cat "$FGA/registered.txt"; printf 'ga-m3\n'; } > "$FGA/registered-nostamp.txt"
if inc "$FGA/registered-nostamp.txt" "$GA_NM" "$GA_ND" --write \
     > /dev/null 2> "$FGA/t1d-err.txt"; then
  check pass "T1d: --incremental --write over a stampless incumbent exits 0"
else
  check fail "T1d: a stampless incumbent was refused: $(tail -2 "$FGA/t1d-err.txt")"
fi
GA_NM_S="$(ga_stamps "$GA_NM")"
if [[ -n "$GA_NM_S" && "$(printf '%s\n' "$GA_NM_S" | wc -l)" -eq 1 ]] \
   && grep -qE "$GA_RE" <<<"$GA_NM_S"; then
  check pass "T1d: a stampless incumbent gets exactly one well-formed # generated-at= line"
else
  check fail "T1d: stampless incumbent's stamp is wrong: [$GA_NM_S]"
fi

# T1f (must-PASS, non-canonical): a damaged stamp (two values, as a hand-merged
# header leaves it) is replaced by one well-formed stamp, not kept forever.
GA_BM="$FGA/badstamp-manifest.tsv"; GA_BD="$FGA/badstamp-durations.tsv"
sed 's/^# generated-at=.*/# generated-at=2026-12-04T02:10:59Z 2026-12-05T00:00:00Z/' "$GA_M" > "$FGA/badstamp-manifest.tsv"
cp "$GA_D" "$FGA/badstamp-durations.tsv"
{ cat "$FGA/registered.txt"; printf 'ga-m4\n'; } > "$FGA/registered-badstamp.txt"
inc "$FGA/registered-badstamp.txt" "$GA_BM" "$GA_BD" --write > /dev/null 2> "$FGA/t1f-err.txt" || true
GA_BM_S="$(ga_stamps "$GA_BM")"
if [[ "$(printf '%s\n' "$GA_BM_S" | wc -l)" -eq 1 ]] \
   && grep -qE "$GA_RE" <<<"$GA_BM_S"; then
  check pass "T1f: a damaged # generated-at= value is restamped well-formed"
else
  check fail "T1f: damaged stamp kept or duplicated: [$GA_BM_S] $(tail -2 "$FGA/t1f-err.txt")"
fi

# === Fixture GA2: two incremental adds from one base merge clean ==============
# T2: a throwaway repo whose base commit holds a full-regen pair. Branch A
# registers ga-d5 (sorts after ga-b/ga-c/ga-d); branch B registers ga-z (sorts
# last), so the added rows are non-adjacent in both tables. Each runs
# --incremental --write and commits; `git merge-tree --write-tree A B` must
# exit 0 with no CONFLICT. The control proves the instrument sees header
# divergence: a ONE-sided stamp change merges clean, so both sides change it,
# to distinct literals, and the merge must exit 1 naming each table. Exit 2+
# is a broken instrument and fails the row. Verdicts leave the subshell as
# files — the counters do not survive it. Every git call runs under
# git_fixture_env (prefix sweep of inherited GIT_*, discovery ceiling, pinned
# identity, commit.gpgsign=false), so nothing can land in the real repository.
FGA2="$WORK/GA2"; mkdir -p "$FGA2"; assert_fixture_dir "$FGA2"
GA2_REPO="$FGA2/repo"
GA2_SETUP_RC=0
(
  git_fixture_env "$FGA2" || exit 2
  r="$GA2_REPO"
  assert_fixture_dir "$r"
  git init -q -b main "$r" || exit 2
  gen "$FGA/timings" "$FGA/registered.base" "$r/manifest.tsv" --write > /dev/null 2>&1 || exit 2
  git -C "$r" add manifest.tsv manifest.tsv.durations.tsv || exit 2
  git -C "$r" commit -qm base || exit 2
  git -C "$r" show main:manifest.tsv | grep '^# generated-at=' > "$FGA2/base.stamp" || exit 2
  ga2_branch A ga-d5
  ga2_branch B ga-z
  if git -C "$r" merge-tree --write-tree A B > "$FGA2/main.out" 2>&1; then
    echo 0 > "$FGA2/main.rc"
    git -C "$r" show "$(head -n 1 "$FGA2/main.out"):manifest.tsv" > "$FGA2/merged-manifest.tsv" || exit 2
    git -C "$r" show "$(head -n 1 "$FGA2/main.out"):manifest.tsv.durations.tsv" > "$FGA2/merged-durations.tsv" || exit 2
  else
    echo "$?" > "$FGA2/main.rc"
  fi
  ga2_control A '# generated-at=2004-04-04T00:00:00Z'
  ga2_control B '# generated-at=2005-05-05T00:00:00Z'
  if git -C "$r" merge-tree --write-tree A-ctl B-ctl > "$FGA2/ctl.out" 2>&1; then
    echo 0 > "$FGA2/ctl.rc"
  else
    echo "$?" > "$FGA2/ctl.rc"
  fi
) > "$FGA2/setup.log" 2>&1 || GA2_SETUP_RC=$?
if (( GA2_SETUP_RC == 0 )); then
  check pass "T2: throwaway repo built under git_fixture_env (base, A, B, both controls)"
else
  check fail "T2: fixture setup aborted rc=$GA2_SETUP_RC: $(tail -3 "$FGA2/setup.log")"
fi
GA2_MAIN_RC="$(cat "$FGA2/main.rc" 2>/dev/null || echo missing)"
if [[ "$GA2_MAIN_RC" == "0" ]] && ! grep -q 'CONFLICT' "$FGA2/main.out" \
   && grep -qE $'^ga-d5\t' "$FGA2/merged-manifest.tsv" && grep -qE $'^ga-z\t' "$FGA2/merged-manifest.tsv" \
   && grep -qE $'^ga-d5\t' "$FGA2/merged-durations.tsv" && grep -qE $'^ga-z\t' "$FGA2/merged-durations.tsv"; then
  check pass "T2: two incremental adds from one base merge clean (merge-tree rc 0, both rows in both tables)"
else
  check fail "T2: incremental adds do not merge clean (merge-tree rc=$GA2_MAIN_RC): $(grep 'CONFLICT' "$FGA2/main.out" 2>/dev/null | head -3)"
fi
GA2_BASE_S="$(cat "$FGA2/base.stamp" 2>/dev/null || true)"
GA2_A_S="$(cat "$FGA2/A-ctl.stamp" 2>/dev/null || true)"
GA2_B_S="$(cat "$FGA2/B-ctl.stamp" 2>/dev/null || true)"
if [[ -n "$GA2_BASE_S" && -n "$GA2_A_S" && -n "$GA2_B_S" \
      && "$GA2_A_S" != "$GA2_BASE_S" && "$GA2_B_S" != "$GA2_BASE_S" && "$GA2_A_S" != "$GA2_B_S" ]]; then
  check pass "T2 control precondition: both control stamps differ from the base and from each other"
else
  check fail "T2 control precondition: stamps not distinct — base=[$GA2_BASE_S] A=[$GA2_A_S] B=[$GA2_B_S]"
fi
GA2_CTL_RC="$(cat "$FGA2/ctl.rc" 2>/dev/null || echo missing)"
if [[ "$GA2_CTL_RC" == "1" ]] \
   && grep -qE 'CONFLICT .*Merge conflict in manifest\.tsv$' "$FGA2/ctl.out" \
   && grep -qE 'CONFLICT .*Merge conflict in manifest\.tsv\.durations\.tsv$' "$FGA2/ctl.out"; then
  check pass "T2 control: a two-sided stamp change conflicts in both tables (merge-tree rc 1)"
else
  check fail "T2 control: the merge fixture is blind to header divergence (merge-tree rc=$GA2_CTL_RC; rc>=2 is a broken instrument): $(head -5 "$FGA2/ctl.out" 2>/dev/null)"
fi

# === Fixture S: empty incumbent → WARN + full-assignment fallback =============
# The first-ever manifest has no incumbent rows — incremental degenerates to
# full floor assignment with a WARN rather than dying.
FS="$WORK/S"; mkdir -p "$FS"; assert_fixture_dir "$FS"
printf 's-a\ns-b\ns-c\n' > "$FS/registered.txt"
printf '# header only — no data rows\n' > "$FS/manifest.tsv"
printf 's-a\t100\tmeasured\n' > "$FS/durations.tsv"
if inc "$FS/registered.txt" "$FS/manifest.tsv" "$FS/durations.tsv" --write \
     > /dev/null 2> "$FS/err.txt"; then
  check pass "fixture S: empty incumbent exits 0 (first-ever-manifest fallback)"
else
  check fail "fixture S: empty incumbent refused: $(tail -2 "$FS/err.txt")"
fi
if grep -qiE 'incumbent|falling back|fallback' "$FS/err.txt"; then
  check pass "fixture S: the empty-incumbent fallback is warned, not silent"
else
  check fail "fixture S: empty-incumbent fallback produced no WARN"
fi
# The fallback tables every registered label as "new" — the durations delta
# adds the two unpriced labels at floor (median of measured {100} = 100) while
# the measured row keeps src=measured.
if grep -qF $'s-a\t100\tmeasured' "$FS/durations.tsv" \
   && grep -qF $'s-b\t100\tfloor' "$FS/durations.tsv" \
   && grep -qF $'s-c\t100\tfloor' "$FS/durations.tsv"; then
  check pass "fixture S: fallback's durations delta tables new labels at floor"
else
  check fail "fixture S: fallback durations delta wrong: $(cat "$FS/durations.tsv")"
fi
ROWS_S="$(grep -cv '^#' "$FS/manifest.tsv" || true)"
LEGS_BAD_S="$(awk -F'\t' -v n="$N" '!/^#/ && ($2 < 1 || $2 > n)' "$FS/manifest.tsv" | wc -l)"
if [[ "$ROWS_S" == "3" && "$LEGS_BAD_S" == "0" ]]; then
  check pass "fixture S: all 3 registered labels tabled on in-range legs"
else
  check fail "fixture S: fallback tabled $ROWS_S rows with $LEGS_BAD_S out-of-range leg(s)"
fi

# === Fixture T: --incremental refuses timing-source flags =====================
# --run/--runs/--timings-dir all request a timing fetch incremental mode never
# performs — accepting one silently re-enters the rebalance path.
for targs in "--run 4242" "--runs 3" "--runs 5" "--timings-dir $FQ"; do
  if python3 "$GEN" --incremental --registered-file "$FQ/registered.txt" \
       --manifest "$FQ/T-m.tsv" $targs > /dev/null 2> "$FQ/T-err.txt"; then
    check fail "fixture T: --incremental $targs accepted — contradictory inputs must refuse"
  elif grep -qi 'incremental' "$FQ/T-err.txt"; then
    check pass "fixture T: --incremental $targs refuses and names the mode"
  else
    check fail "fixture T: --incremental $targs refused but stderr does not explain: $(tail -1 "$FQ/T-err.txt")"
  fi
done

# === Fixture U: an out-of-range incumbent pin refuses ==========================
# Committing a leg > n exit-2s the runner at parse — incremental must not
# launder a corrupt incumbent row into a fresh manifest (Guard-2 harness row).
FU="$WORK/U"; mkdir -p "$FU"; assert_fixture_dir "$FU"
printf 'u-a\nu-b\n' > "$FU/registered.txt"
{ printf '# fixture incumbent\n# n=%s\n' "$N"
  printf 'u-a\t1\nu-b\t%d\n' "$(( N + 1 ))"; } > "$FU/manifest.tsv"
printf 'u-a\t100\tmeasured\nu-b\t100\tmeasured\n' > "$FU/durations.tsv"
if inc "$FU/registered.txt" "$FU/manifest.tsv" "$FU/durations.tsv" --write \
     > /dev/null 2> "$FU/err.txt"; then
  check fail "fixture U: incumbent leg $(( N + 1 )) with n=$N accepted — out-of-range pins must refuse"
elif grep -qiE 'out-of-range|range|leg' "$FU/err.txt"; then
  check pass "fixture U: out-of-range incumbent leg refuses and names it"
else
  check fail "fixture U: refused but stderr does not explain: $(tail -1 "$FU/err.txt")"
fi

# === Fixture V: --incremental keeps the committed-write K != N refusal ========
SUM_V_BEFORE="$(cksum "$REPO_ROOT/scripts/suite-shard-legs.tsv")"
if python3 "$GEN" --incremental --registered-file "$FQ/registered.txt" \
     --legs "$(( N + 1 ))" --write > /dev/null 2> "$FQ/V-err.txt"; then
  check fail "fixture V: --incremental --legs $(( N + 1 )) --write at the DEFAULT path succeeded — a committed n-mismatch must refuse"
else
  check pass "fixture V: incremental committed write with K != workflow N exits non-zero"
fi
if [[ "$(cksum "$REPO_ROOT/scripts/suite-shard-legs.tsv")" == "$SUM_V_BEFORE" ]]; then
  check pass "fixture V: refusal fired before the write — committed manifest untouched"
else
  check fail "fixture V: the refusal left the committed manifest rewritten"
fi

# === Fixture W: --durations-out alone is a WRITE redirect, not the read source ==
# Under the buggy wiring a sole --durations-out was read as the weight table:
# an absent out-path priced every leg at floor AND the delta write was skipped
# entirely. To make leg placement discriminate, EVERY leg carries an incumbent
# (no zero-load leg to absorb w-new either way): the paired table prices leg 1
# at 9000ms and legs 2+ at 100ms, so a genuinely-read source puts w-new on
# leg 2 — while floor-pricing all incumbents makes every load equal and min()
# picks leg 1.
FW="$WORK/W"; mkdir -p "$FW"; assert_fixture_dir "$FW"
printf 'w-new\n' > "$FW/registered.txt"
{ printf '# fixture incumbent\n# n=%s\n' "$N"; } > "$FW/manifest.tsv"
printf 'w-a1\t9000\tmeasured\n' > "$FW/manifest.tsv.durations.tsv"
for i in $(seq 1 "$N"); do
  printf 'w-a%d\n' "$i" >> "$FW/registered.txt"
  printf 'w-a%d\t%d\n' "$i" "$i" >> "$FW/manifest.tsv"
  (( i > 1 )) && printf 'w-a%d\t100\tmeasured\n' "$i" >> "$FW/manifest.tsv.durations.tsv"
done
if python3 "$GEN" --incremental --registered-file "$FW/registered.txt" \
     --manifest "$FW/manifest.tsv" --durations-out "$FW/delta.tsv" --write \
     > "$FW/out.txt" 2> "$FW/err.txt"; then
  check pass "fixture W: --incremental --durations-out alone exits 0"
else
  check fail "fixture W: refused: $(tail -2 "$FW/err.txt")"
fi
NEWW="$(awk -F'\t' '$1=="w-new" {print $2}' "$FW/manifest.tsv")"
if [[ "$NEWW" == "2" ]]; then
  check pass "fixture W: weights were READ from the manifest-paired table (w-new deals to the lightest leg)"
else
  check fail "fixture W: w-new landed on leg $NEWW — the out-path was read as the weight source (floor-pricing puts it on leg 1)"
fi
if grep -qF $'w-new\t100\tfloor' "$FW/delta.tsv" 2>/dev/null; then
  check pass "fixture W: the parity delta WROTE to the --durations-out path (floor 100 = median)"
else
  check fail "fixture W: delta.tsv missing or wrong: $(cat "$FW/delta.tsv" 2>/dev/null)"
fi
if ! grep -qi 'absent' "$FW/err.txt"; then
  check pass "fixture W: no 'durations table absent' WARN — the paired source exists"
else
  check fail "fixture W: paired table treated as absent: $(grep -i absent "$FW/err.txt")"
fi

# === Fixture X: a vacuous registered set REFUSES — never writes a zero-row =====
# manifest or empties the durations table. A broken --enumerate / mispathed
# --registered-file is exactly when a regen must refuse (Guard-2's totals row).
FX="$WORK/X"; mkdir -p "$FX"; assert_fixture_dir "$FX"
: > "$FX/registered.txt"
{ printf '# fixture incumbent\n# n=%s\n' "$N"
  printf 'x-a\t1\nx-b\t2\n'; } > "$FX/manifest.tsv"
printf 'x-a\t100\tmeasured\nx-b\t100\tmeasured\n' > "$FX/durations.tsv"
SUM_X_MAN="$(cksum "$FX/manifest.tsv")"; SUM_X_DUR="$(cksum "$FX/durations.tsv")"
if inc "$FX/registered.txt" "$FX/manifest.tsv" "$FX/durations.tsv" --write \
     > /dev/null 2> "$FX/err.txt"; then
  check fail "fixture X: empty registered set ACCEPTED — a zero-row manifest is a wipe"
elif grep -qi 'registered set is empty' "$FX/err.txt"; then
  check pass "fixture X: empty registered set refuses and names the cause"
else
  check fail "fixture X: refused but stderr does not explain: $(tail -1 "$FX/err.txt")"
fi
if [[ "$(cksum "$FX/manifest.tsv")" == "$SUM_X_MAN" && "$(cksum "$FX/durations.tsv")" == "$SUM_X_DUR" ]]; then
  check pass "fixture X: refusal fired before ANY write — both tables untouched"
else
  check fail "fixture X: the empty-registered refusal left a table rewritten"
fi

# === Fixture Y: a malformed incumbent row refuses under --incremental ==========
# A row read_incumbent cannot parse must not silently reroute through the
# new-label deal — that IS a rebalance. strict mode dies and names the row.
FY="$WORK/Y"; mkdir -p "$FY"; assert_fixture_dir "$FY"
printf 'y-a\ny-b\n' > "$FY/registered.txt"
{ printf '# fixture incumbent\n# n=%s\n' "$N"
  printf 'y-a\t1\ny-b\tnot-a-leg\n'; } > "$FY/manifest.tsv"
printf 'y-a\t100\tmeasured\ny-b\t100\tmeasured\n' > "$FY/durations.tsv"
if inc "$FY/registered.txt" "$FY/manifest.tsv" "$FY/durations.tsv" --write \
     > /dev/null 2> "$FY/err.txt"; then
  check fail "fixture Y: unparseable incumbent row accepted — corrupt pins must refuse"
elif grep -qiE 'unparseable manifest row' "$FY/err.txt"; then
  check pass "fixture Y: unparseable incumbent row refuses and names it"
else
  check fail "fixture Y: refused but stderr does not explain: $(tail -1 "$FY/err.txt")"
fi

# === Fixture Z1: --drift-report read-only drift probe (#11564) ==========# A second read-only reporting mode: given per-run --timings-dir dirs it compares
# fresh cross-run medians against the COMMITTED durations/manifest pricing and
# emits machine rows — DRIFT_ROW (a src=floor row that finally measured),
# LEG_PREDICTED / LEG_OBSERVED / BOUND_PERFECT (leg-balance, light only), and
# FLOOR_UNMEASURED (floor rows absent from every sample). It writes nothing and
# exits 0 on findings; 2 on bad input. The --durations/--manifest overrides are
# the comparison-base seam these fixtures feed.
FZ="$WORK/Z1"; mkdir -p "$FZ"; assert_fixture_dir "$FZ"
# Committed-base fixture: two floors, one measured, one never-timed floor.
printf 'z-floor-a\t1222\tfloor\nz-floor-b\t1222\tfloor\nz-meas-c\t5000\tmeasured\nz-unmeas-d\t1222\tfloor\n' \
  > "$FZ/durations.tsv"
{ printf '# fixture incumbent\n# n=2\n'
  printf 'z-floor-a\t1\nz-floor-b\t2\nz-meas-c\t1\nz-unmeas-d\t2\n'; } > "$FZ/manifest.tsv"
# Three sampled run dirs in ci-artifact layout. z-floor-a times 1500000/500000/
# 1000000 -> median 1000000 over 3/3; z-floor-b times once -> 1/3; z-unmeas-d's
# only row is skip-excluded -> never timed; a FAIL row on z-meas-c is excluded;
# a HEAVY-named artifact dir must not enter the light group.
mkdir -p "$FZ/run1/suite-timings-scripts-0" "$FZ/run2/suite-timings-scripts-1" \
         "$FZ/run3/suite-timings-scripts-0" "$FZ/run3/suite-timings-scripts-heavy-0"
assert_fixture_dir "$FZ/run1"; assert_fixture_dir "$FZ/run2"; assert_fixture_dir "$FZ/run3"
printf 'z-floor-a\t1500000\nz-meas-c\t5000\n' > "$FZ/run1/suite-timings-scripts-0/suite-timings.tsv"
printf 'z-floor-a\t500000\nz-floor-b\t90000\nz-meas-c\t9000000\tFAIL\n' \
  > "$FZ/run2/suite-timings-scripts-1/suite-timings.tsv"
printf 'z-floor-a\t1000000\nz-meas-c\t4000\nz-unmeas-d\t1234\tskip=not relevant\n' \
  > "$FZ/run3/suite-timings-scripts-0/suite-timings.tsv"
printf 'z-floor-a\t800000\n' > "$FZ/run3/suite-timings-scripts-heavy-0/suite-timings.tsv"
SUM_Z_MAN="$(cksum "$FZ/manifest.tsv")"; SUM_Z_DUR="$(cksum "$FZ/durations.tsv")"

if python3 "$GEN" --drift-report --group light --manifest "$FZ/manifest.tsv" \
     --durations "$FZ/durations.tsv" \
     --timings-dir "$FZ/run1" --timings-dir "$FZ/run2" --timings-dir "$FZ/run3" \
     > "$FZ/out.txt" 2> "$FZ/err.txt"; then
  check pass "Z: --drift-report exits 0 (findings are data, not a failure)"
else
  check fail "Z: --drift-report refused valid input: $(tail -2 "$FZ/err.txt")"
fi
if grep -qxF 'DRIFT_ROW light z-floor-a 1222 1000000 3/3' "$FZ/out.txt"; then
  check pass "Z: DRIFT_ROW carries group/label/committed_ms/fresh_median/timed/sampled"
else
  check fail "Z: DRIFT_ROW for z-floor-a missing or wrong: $(grep z-floor-a "$FZ/out.txt")"
fi
if grep -qxF 'DRIFT_ROW light z-floor-b 1222 90000 1/3' "$FZ/out.txt"; then
  check pass "Z: a floor row timed in one of three runs reports 1/3"
else
  check fail "Z: z-floor-b DRIFT_ROW missing or wrong: $(grep z-floor-b "$FZ/out.txt")"
fi
if ! grep -q 'DRIFT_ROW.*z-meas-c' "$FZ/out.txt" \
   && ! grep -q 'DRIFT_ROW.*z-unmeas-d' "$FZ/out.txt"; then
  check pass "Z: measured rows and never-timed floor rows emit no DRIFT_ROW"
else
  check fail "Z: floor-vs-measured discrimination failed: $(grep DRIFT_ROW "$FZ/out.txt")"
fi
if grep -qxF 'FLOOR_UNMEASURED light 1' "$FZ/out.txt"; then
  check pass "Z: the skip-excluded floor row counts as unmeasured (count=1)"
else
  check fail "Z: FLOOR_UNMEASURED wrong: $(grep FLOOR_UNMEASURED "$FZ/out.txt")"
fi
if grep -qxF 'LEG_PREDICTED light 1 6222' "$FZ/out.txt" \
   && grep -qxF 'LEG_PREDICTED light 2 2444' "$FZ/out.txt"; then
  check pass "Z: LEG_PREDICTED sums committed durations through the incumbent manifest"
else
  check fail "Z: LEG_PREDICTED wrong: $(grep LEG_PREDICTED "$FZ/out.txt")"
fi
if grep -qxF 'LEG_OBSERVED light 1 1004500' "$FZ/out.txt" \
   && grep -qxF 'LEG_OBSERVED light 2 90000' "$FZ/out.txt"; then
  check pass "Z: LEG_OBSERVED sums fresh medians through incumbent legs"
else
  check fail "Z: LEG_OBSERVED wrong: $(grep LEG_OBSERVED "$FZ/out.txt")"
fi
if grep -qxF 'BOUND_PERFECT light 547250' "$FZ/out.txt"; then
  check pass "Z: BOUND_PERFECT = observed total / legs"
else
  check fail "Z: BOUND_PERFECT wrong: $(grep BOUND_PERFECT "$FZ/out.txt")"
fi
if [[ "$(cksum "$FZ/manifest.tsv")" == "$SUM_Z_MAN" \
   && "$(cksum "$FZ/durations.tsv")" == "$SUM_Z_DUR" \
   && ! -f "$FZ/manifest.tsv.durations.tsv" ]]; then
  check pass "Z: report mode writes nothing — committed-base fixtures byte-identical"
else
  check fail "Z: report mode left a write — read-only contract broken"
fi

# === Fixture Z2: heavy-group drift rows; leg-balance is light-only (T7) =======
FZ2="$WORK/Z2"; mkdir -p "$FZ2/run1/suite-timings-scripts-heavy-0"; assert_fixture_dir "$FZ2"
printf 'h-floor-x\t379182\tfloor\nh-meas-y\t10000\tmeasured\n' > "$FZ2/durations.tsv"
{ printf '# fixture incumbent\n# n=2\n'
  printf 'h-floor-x\t1\nh-meas-y\t2\n'; } > "$FZ2/manifest.tsv"
printf 'h-floor-x\t800000\nh-meas-y\t9000\n' \
  > "$FZ2/run1/suite-timings-scripts-heavy-0/suite-timings.tsv"
if python3 "$GEN" --drift-report --group heavy --manifest "$FZ2/manifest.tsv" \
     --durations "$FZ2/durations.tsv" --timings-dir "$FZ2/run1" \
     > "$FZ2/out.txt" 2> "$FZ2/err.txt"; then
  check pass "Z2: --drift-report --group heavy exits 0"
else
  check fail "Z2: heavy drift-report refused: $(tail -2 "$FZ2/err.txt")"
fi
if grep -qxF 'DRIFT_ROW heavy h-floor-x 379182 800000 1/1' "$FZ2/out.txt" \
   && grep -qxF 'FLOOR_UNMEASURED heavy 0' "$FZ2/out.txt" \
   && grep -qxF 'LEG_PREDICTED heavy 1 379182' "$FZ2/out.txt" \
   && grep -qxF 'LEG_PREDICTED heavy 2 10000' "$FZ2/out.txt"; then
  check pass "Z2: heavy group emits DRIFT_ROW/FLOOR_UNMEASURED/LEG_PREDICTED"
else
  check fail "Z2: heavy rows wrong: $(cat "$FZ2/out.txt")"
fi
if ! grep -qE 'LEG_OBSERVED|BOUND_PERFECT' "$FZ2/out.txt"; then
  check pass "Z2: leg-balance rows are light-only (T7 — atomic heavy floors have no packing lever)"
else
  check fail "Z2: heavy emitted leg-balance rows: $(grep -E 'LEG_OBSERVED|BOUND_PERFECT' "$FZ2/out.txt")"
fi

# === Fixture Z3: default (no --group/--durations/--manifest) loops light+heavy ==
# against the COMMITTED tables — heavy comes free from the same artifact dirs.
FZ3="$WORK/Z3"; mkdir -p "$FZ3/run1/suite-timings-scripts-0"; assert_fixture_dir "$FZ3"
# Time one REAL committed floor label so a DRIFT_ROW lands on the default
# path. When the committed table is fully measured (a fresh complete reprice
# leaves zero floor rows — a legitimate state, not a broken precondition), the
# arm falls back to a committed measured label timed at its committed price:
# within every bound, so the pinned shape becomes "the default loop emits no
# row for it" plus FLOOR_UNMEASURED light 0.
Z3_LABEL="$(awk -F'\t' '$3=="floor" {print $1; exit}' "$REPO_ROOT/scripts/suite-durations.tsv")"
Z3_KIND=floor
if [[ -z "$Z3_LABEL" ]]; then
  Z3_LABEL="$(awk -F'\t' '$3=="measured" {print $1; exit}' "$REPO_ROOT/scripts/suite-durations.tsv")"
  Z3_KIND=measured
fi
[[ -n "$Z3_LABEL" ]] || { echo "FATAL: committed durations has no row to fixture" >&2; exit 2; }
Z3_MS="$(awk -F'\t' -v l="$Z3_LABEL" '$1==l {print $2; exit}' "$REPO_ROOT/scripts/suite-durations.tsv")"
[[ -n "$Z3_MS" ]] || { echo "FATAL: committed ms for $Z3_LABEL not found" >&2; exit 2; }
# FLOOR_UNMEASURED counts floor AND estimate rows (the generator's --drift-report contract).
Z3_FLOORS="$(awk -F'\t' '$3=="floor"||$3=="estimate"' "$REPO_ROOT/scripts/suite-durations.tsv" | wc -l)"
case "$Z3_KIND" in
  floor)    Z3_TIME=700000 ;;
  measured) Z3_TIME="$Z3_MS" ;;
esac
printf '%s\t%s\n' "$Z3_LABEL" "$Z3_TIME" > "$FZ3/run1/suite-timings-scripts-0/suite-timings.tsv"
if python3 "$GEN" --drift-report --timings-dir "$FZ3/run1" \
     > "$FZ3/out.txt" 2> "$FZ3/err.txt"; then
  check pass "Z3: default drift-report exits 0 on the committed tables"
else
  check fail "Z3: default drift-report refused: $(tail -2 "$FZ3/err.txt")"
fi
if [[ "$Z3_KIND" == floor ]]; then
  if grep -qxF "DRIFT_ROW light $Z3_LABEL $Z3_MS 700000 1/1" "$FZ3/out.txt"; then
    check pass "Z3: default loop reports committed floor rows that measured"
  else
    check fail "Z3: DRIFT_ROW for the committed floor label missing: $(grep DRIFT_ROW "$FZ3/out.txt")"
  fi
  Z3_EXPECT_UNMEASURED=$(( Z3_FLOORS - 1 ))
else
  if ! grep -q "DRIFT_ROW light $Z3_LABEL" "$FZ3/out.txt" \
     && ! grep -q "PRICE_DRIFT_ROW light $Z3_LABEL" "$FZ3/out.txt"; then
    check pass "Z3: fully-measured committed table — a within-bounds measured label emits no row"
  else
    check fail "Z3: a measured label timed at its committed price emitted a row: $(grep "$Z3_LABEL" "$FZ3/out.txt")"
  fi
  Z3_EXPECT_UNMEASURED=$Z3_FLOORS
fi
if grep -qxF "FLOOR_UNMEASURED light $Z3_EXPECT_UNMEASURED" "$FZ3/out.txt" \
   && grep -qxF 'FLOOR_UNMEASURED heavy 0' "$FZ3/out.txt" \
   && ! grep -q 'DRIFT_ROW heavy' "$FZ3/out.txt"; then
  check pass "Z3: group loop covers light + heavy (heavy floor set is empty by construction)"
else
  check fail "Z3: group coverage wrong: $(grep -E 'FLOOR_UNMEASURED|DRIFT_ROW' "$FZ3/out.txt")"
fi
if grep -qE '^LEG_PREDICTED heavy [0-9]+ [0-9]+$' "$FZ3/out.txt"; then
  check pass "Z3: LEG_PREDICTED emitted for the heavy group from committed tables"
else
  check fail "Z3: no heavy LEG_PREDICTED on the default path"
fi

# === Fixture Z4: --drift-report refusal arms ==================================
# Report mode never writes, fetches nothing, and requires --timings-dir.
if python3 "$GEN" --drift-report --group light --manifest "$FZ/manifest.tsv" \
     --durations "$FZ/durations.tsv" > /dev/null 2> "$FZ/e1.txt"; then
  check fail "Z4a: --drift-report without --timings-dir accepted"
elif grep -qi 'timings-dir' "$FZ/e1.txt"; then
  check pass "Z4a: missing --timings-dir refuses and names it"
else
  check fail "Z4a: refused but stderr does not explain: $(tail -1 "$FZ/e1.txt")"
fi
for targs in "--write" "--incremental" "--legs 3" "--run 4242" "--runs 2" \
             "--durations-out $WORK/z4-do.tsv" "--registered-file $WORK/z4-rf.txt"; do
  if python3 "$GEN" --drift-report --group light --manifest "$FZ/manifest.tsv" \
       --durations "$FZ/durations.tsv" --timings-dir "$FZ/run1" $targs \
       > /dev/null 2> "$FZ/e2.txt"; then
    check fail "Z4b: --drift-report $targs accepted — report mode must refuse it"
  elif grep -qi 'drift-report' "$FZ/e2.txt"; then
    check pass "Z4b: --drift-report $targs refuses and names the mode"
  else
    check fail "Z4b: --drift-report $targs refused but stderr does not explain: $(tail -1 "$FZ/e2.txt")"
  fi
done
if python3 "$GEN" --drift-report --timings-dir "$FZ/no-such-dir" \
     > /dev/null 2> "$FZ/e3.txt"; then
  check fail "Z4c: a missing timings dir accepted"
else
  check pass "Z4c: a timings dir with no suite-timings.tsv refuses (exit 2)"
fi

# === Fixture Z5: a foreign-group-only artifact dir is a zero-row sample =======
# The arbitrary-name fallback in fetch_timings_from_dir exists for local dirs
# (leg1/, leg2/) — a run dir that IS a CI-artifact layout but carries only
# OTHER groups' artifacts must NOT launder those rows into this group's sample
# (timed_n counts only matching dirs).
FZ5="$WORK/Z5"; mkdir -p "$FZ5/run1/suite-timings-scripts-heavy-0" \
  "$FZ5/run2/suite-timings-scripts-0" "$FZ5/run2/suite-timings-infra-0"
assert_fixture_dir "$FZ5"
printf 'z5-floor\t1222\tfloor\nz5-meas\t5000\tmeasured\n' > "$FZ5/durations.tsv"
{ printf '# fixture incumbent\n# n=1\n'
  printf 'z5-floor\t1\nz5-meas\t1\n'; } > "$FZ5/manifest.tsv"
# run1: heavy artifact only — its z5-floor row must not reach the light sample.
# run2: a matching light dir + a same-run infra dir — light counts run2 only.
printf 'z5-floor\t900000\nz5-meas\t6000\n' \
  > "$FZ5/run1/suite-timings-scripts-heavy-0/suite-timings.tsv"
printf 'z5-floor\t700000\nz5-meas\t4000\n' \
  > "$FZ5/run2/suite-timings-scripts-0/suite-timings.tsv"
printf 'z5-floor\t999999\n' \
  > "$FZ5/run2/suite-timings-infra-0/suite-timings.tsv"
if python3 "$GEN" --drift-report --group light --manifest "$FZ5/manifest.tsv" \
     --durations "$FZ5/durations.tsv" \
     --timings-dir "$FZ5/run1" --timings-dir "$FZ5/run2" \
     > "$FZ5/out.txt" 2> "$FZ5/err.txt"; then
  check pass "Z5: a foreign-group-only run dir still exits 0 (a legit zero-row sample)"
else
  check fail "Z5: drift-report refused a foreign-only artifact dir: $(tail -2 "$FZ5/err.txt")"
fi
if grep -qxF 'DRIFT_ROW light z5-floor 1222 700000 1/2' "$FZ5/out.txt"; then
  check pass "Z5: heavy/infra rows cannot inflate the light sample (timed 1/2, median 700000)"
else
  check fail "Z5: foreign-group rows leaked into the light sample: $(grep -E 'DRIFT_ROW|FLOOR_UNMEASURED' "$FZ5/out.txt")"
fi

# === Fixture Z6: a loose flat *timings*.tsv inside an artifact-layout dir =====
# is skipped WITH A WARN — never silently merged, never silently dropped. A
# mixed dir (nested CI-artifact layout + a stray flat file) merges only the
# artifacts; the flat file's rows must not reach the sample and the skip must
# be audible on stderr — a dropped input is indistinguishable from a
# measurement that never ran.
FZ6="$WORK/Z6"; mkdir -p "$FZ6/run1/suite-timings-scripts-0"; assert_fixture_dir "$FZ6"
printf 'z6-floor\t1222\tfloor\nz6-ghost\t1222\tfloor\n' > "$FZ6/durations.tsv"
{ printf '# fixture incumbent\n# n=1\n'
  printf 'z6-floor\t1\nz6-ghost\t1\n'; } > "$FZ6/manifest.tsv"
printf 'z6-floor\t700000\n' > "$FZ6/run1/suite-timings-scripts-0/suite-timings.tsv"
printf 'z6-ghost\t900000\n' > "$FZ6/run1/loose-suite-timings.tsv"
if python3 "$GEN" --drift-report --group light --manifest "$FZ6/manifest.tsv" \
     --durations "$FZ6/durations.tsv" --timings-dir "$FZ6/run1" \
     > "$FZ6/out.txt" 2> "$FZ6/err.txt"; then
  check pass "Z6: mixed artifact-layout + loose flat timings file exits 0"
else
  check fail "Z6: drift-report refused a mixed layout: $(tail -2 "$FZ6/err.txt")"
fi
if grep -qE 'WARN.*(loose|skipp)' "$FZ6/err.txt"; then
  check pass "Z6: the loose flat file inside an artifact-layout dir is skipped WITH a WARN"
else
  check fail "Z6: flat file inside an artifact-layout dir dropped SILENTLY: $(cat "$FZ6/err.txt")"
fi
if grep -q 'DRIFT_ROW light z6-ghost' "$FZ6/out.txt"; then
  check fail "Z6: the skipped flat file leaked z6-ghost into the sample"
elif grep -qxF 'DRIFT_ROW light z6-floor 1222 700000 1/1' "$FZ6/out.txt" \
     && grep -qxF 'FLOOR_UNMEASURED light 1' "$FZ6/out.txt"; then
  check pass "Z6: only the artifact dir's rows merge — the flat file contributes nothing"
else
  check fail "Z6: unexpected sample: $(grep -E 'DRIFT_ROW|FLOOR_UNMEASURED' "$FZ6/out.txt")"
fi

# === Fixture Z7: a foreign-only --timings-dir warns on the non-drift path ======
# The same dropped-input invisibility on the regen path: a dir carrying only
# OTHER groups' artifacts contributes an empty sample. The all-floor degrade
# is legitimate, but the zero contribution itself must be warned, not silent.
FZ7="$WORK/Z7"; mkdir -p "$FZ7/run/suite-timings-scripts-heavy-0"; assert_fixture_dir "$FZ7"
printf 'z7-a\n' > "$FZ7/registered.txt"
printf 'z7-a\t800\n' > "$FZ7/run/suite-timings-scripts-heavy-0/suite-timings.tsv"
if gen "$FZ7/run" "$FZ7/registered.txt" "$WORK/Z7-manifest.tsv" \
     --durations-out "$WORK/Z7-durations.tsv" --write \
     > "$WORK/Z7-out.txt" 2> "$WORK/Z7-err.txt"; then
  check pass "Z7: foreign-only --timings-dir exits 0 (all-floor degrade)"
else
  check fail "Z7: refused: $(tail -2 "$WORK/Z7-err.txt")"
fi
if grep -qF 'contributed no timings' "$WORK/Z7-err.txt"; then
  check pass "Z7: the foreign-only dir's zero contribution is warned, not silent"
else
  check fail "Z7: foreign-only dir contributed nothing SILENTLY: $(cat "$WORK/Z7-err.txt")"
fi
if grep -qF $'z7-a\t60000\tfloor' "$WORK/Z7-durations.tsv" 2>/dev/null \
   && ! grep -q 'measured' "$WORK/Z7-durations.tsv"; then
  check pass "Z7: foreign rows never merged — z7-a floored at DEFAULT_SUITE_MS, not 800"
else
  check fail "Z7: foreign rows leaked into the sample: $(cat "$WORK/Z7-durations.tsv" 2>/dev/null)"
fi
# === Fixture Z: committed-weight drift gate (#11662, G1) =====================
# The --write path refuses measured-weight drift vs a baseline durations table
# (--baseline-durations is the fixture seam for what the merge-base blob is in
# production). Thresholds: per-suite >1.5x AND >10000ms delta; total >10%.
FZ="$WORK/Z"; mkdir -p "$FZ"; assert_fixture_dir "$FZ"
# Shared registered/manifest pair — the drift arms vary only the durations
# tables, so one manifest/registered set serves all of them.
printf 'z-keep\n' > "$FZ/registered.txt"
for i in $(seq 1 20); do printf 'z-pad-%02d\n' "$i" >> "$FZ/registered.txt"; done
{ printf '# fixture incumbent\n# n=%s\n' "$N"
  awk -v n="$N" '{print $1 "\t" ((NR - 1) % n + 1)}' "$FZ/registered.txt"; } > "$FZ/manifest.tsv"
# Baseline: z-keep 10000ms + 20 pads at 10000ms — total 210000ms.
{ printf 'z-keep\t10000\tmeasured\n'
  for i in $(seq 1 20); do printf 'z-pad-%02d\t10000\tmeasured\n' "$i"; done
} > "$FZ/baseline.tsv"
# M1: z-keep doubled to 25000ms — per-suite conjunctive (>1.5x AND >10000ms
# delta) fires; total +15000ms < 10% of 210000ms isolates the per-suite arm.
cp "$FZ/baseline.tsv" "$FZ/dur-m1.tsv"
sed -i 's/^z-keep\t10000\tmeasured/z-keep\t25000\tmeasured/' "$FZ/dur-m1.tsv"
if inc "$FZ/registered.txt" "$FZ/manifest.tsv" "$FZ/dur-m1.tsv" \
     --baseline-durations "$FZ/baseline.tsv" --write > /dev/null 2> "$FZ/m1-err.txt"; then
  check fail "M1: a >1.5x+10s measured drift wrote the table — the drift gate did not refuse"
elif grep -q 'weight drift refusal' "$FZ/m1-err.txt"; then
  check pass "M1: per-suite drift refusal fires (exit 2, names the cause)"
else
  check fail "M1: refused but not by the drift gate: $(tail -1 "$FZ/m1-err.txt")"
fi
# M2: every row +15% — each delta <10000ms (no per-suite fire); total +15% > 10%.
{ for i in $(seq 1 20); do printf 'z-pad-%02d\t11500\tmeasured\n' "$i"; done
  printf 'z-keep\t11500\tmeasured\n'; } > "$FZ/dur-m2.tsv"
if inc "$FZ/registered.txt" "$FZ/manifest.tsv" "$FZ/dur-m2.tsv" \
     --baseline-durations "$FZ/baseline.tsv" --write > /dev/null 2> "$FZ/m2-err.txt"; then
  check fail "M2: +15% total measured growth wrote the table — total cap did not refuse"
elif grep -q 'total measured weight' "$FZ/m2-err.txt"; then
  check pass "M2: total-pct drift refusal fires and names the total predicate"
else
  check fail "M2: refused but stderr does not name the total: $(tail -1 "$FZ/m2-err.txt")"
fi
# M3: M1's drift WITH --allow-growth — writes, stamps # growth-acked=, and a
# repeat run without the flag does not re-fire (the recorded ack).
cp "$FZ/dur-m1.tsv" "$FZ/dur-m3.tsv"
if inc "$FZ/registered.txt" "$FZ/manifest.tsv" "$FZ/dur-m3.tsv" \
     --baseline-durations "$FZ/baseline.tsv" --allow-growth --write \
     > /dev/null 2> "$FZ/m3-err.txt"; then
  check pass "M3: --allow-growth writes despite the drift"
else
  check fail "M3: --allow-growth still refused: $(tail -1 "$FZ/m3-err.txt")"
fi
if grep -q '^# growth-acked=' "$FZ/dur-m3.tsv" 2>/dev/null; then
  check pass "M3: the ack is recorded as a # growth-acked= header stamp"
else
  check fail "M3: no growth-acked stamp in the emitted table"
fi
if inc "$FZ/registered.txt" "$FZ/manifest.tsv" "$FZ/dur-m3.tsv" \
     --baseline-durations "$FZ/baseline.tsv" --write > /dev/null 2> "$FZ/m3b-err.txt"; then
  check pass "M3: recorded ack suppresses the repeat-regen re-fire"
else
  check fail "M3: repeat regen re-fired despite the recorded ack: $(tail -1 "$FZ/m3b-err.txt")"
fi
# M4 (must-pass): floor rows grown 5x — floors are excluded from BOTH
# predicates, so the write greens.
printf 'z-f1\t1000\tfloor\nz-keep\t5000\tmeasured\n' > "$FZ/baseline-f.tsv"
printf 'z-f1\t5000\tfloor\nz-keep\t5000\tmeasured\n' > "$FZ/dur-m4.tsv"
printf 'z-f1\nz-keep\n' > "$FZ/reg-f.txt"
printf '# f\n# n=%s\nz-f1\t1\nz-keep\t1\n' "$N" > "$FZ/man-f.tsv"
if inc "$FZ/reg-f.txt" "$FZ/man-f.tsv" "$FZ/dur-m4.tsv" \
     --baseline-durations "$FZ/baseline-f.tsv" --write > /dev/null 2> "$FZ/m4-err.txt"; then
  check pass "M4 (must-pass): floor-row growth is not gated"
else
  check fail "M4: floor growth refused — floors must be excluded: $(tail -1 "$FZ/m4-err.txt")"
fi
# M5 (must-pass): 50 NEW registrations at floor — count growth is reported,
# never gated.
: > "$FZ/reg-m5.txt"
for i in $(seq 1 52); do printf 'z5-%02d\n' "$i" >> "$FZ/reg-m5.txt"; done
{ printf 'z5-01\t5000\tmeasured\nz5-02\t5000\tmeasured\n'; } > "$FZ/dur-m5.tsv"
cp "$FZ/dur-m5.tsv" "$FZ/baseline-m5.tsv"
{ printf '# m5\n# n=%s\nz5-01\t1\nz5-02\t2\n'; } > "$FZ/man-m5.tsv"
if inc "$FZ/reg-m5.txt" "$FZ/man-m5.tsv" "$FZ/dur-m5.tsv" \
     --baseline-durations "$FZ/baseline-m5.tsv" --write \
     > "$FZ/m5-out.txt" 2> "$FZ/m5-err.txt"; then
  check pass "M5 (must-pass): 50 new registrations do not gate"
else
  check fail "M5: count growth refused — it is a report, not a gate: $(tail -1 "$FZ/m5-err.txt")"
fi
if grep -q 'count growth' "$FZ/m5-out.txt" 2>/dev/null; then
  check pass "M5: count growth is reported in the drift-gate output"
else
  check fail "M5: count growth went unreported"
fi
# M6 (own-dispatch): neuter the per-suite comparison in a COPY of the
# generator — the M1 fixture must stop refusing. If the neuter cannot change
# the verdict, the arms exercise nothing (vacuity, the #7275 class). The copy
# runs from a sandbox mirroring scripts/ + .github/workflows/ because the
# generator resolves CI_YML relative to __file__.
SB="$FZ/sb"; mkdir -p "$SB/scripts" "$SB/.github/workflows"
cp "$REPO_ROOT/.github/workflows/ci.yml" "$SB/.github/workflows/ci.yml"
cp "$GEN" "$SB/scripts/gen-n.py"
sed -i 's/if n > DRIFT_SUITE_FACTOR \* b and n - b > DRIFT_ABS_MS:/if False:/' \
  "$SB/scripts/gen-n.py"
grep -q 'if False:' "$SB/scripts/gen-n.py" || check fail "M6: neuter sed did not land"
cp "$FZ/baseline.tsv" "$FZ/dur-m6.tsv"
sed -i 's/^z-keep\t10000\tmeasured/z-keep\t25000\tmeasured/' "$FZ/dur-m6.tsv"
cp "$FZ/manifest.tsv" "$FZ/man-m6.tsv"
if python3 "$SB/scripts/gen-n.py" --incremental --registered-file "$FZ/registered.txt" \
     --manifest "$FZ/man-m6.tsv" --durations "$FZ/dur-m6.tsv" \
     --baseline-durations "$FZ/baseline.tsv" --write > /dev/null 2> "$FZ/m6-err.txt"; then
  check pass "M6: neutered comparison greens the drift fixture — the arms exercise the real predicate"
else
  check fail "M6: drift fixture still refused under a neutered comparison — arms are vacuous: $(tail -2 "$FZ/m6-err.txt")"
fi
# Source pins: a stub-the-comparison or drop-the-threshold edit breaks the pin.
for tok in 'DRIFT_SUITE_FACTOR = 1.5' 'DRIFT_ABS_MS = 10000' 'DRIFT_TOTAL_PCT = 0.10' 'GROWTH_ACK_PREFIX'; do
  grep -qF "$tok" "$GEN" \
    && check pass "pin: $tok present in the generator" \
    || check fail "pin: $tok missing — a threshold or ack edit silently demoted the gate"
done

# === Fixture Z8: PRICE_DRIFT_ROW — stale src=measured rows (#12016) ===========
# The drift hole this arm closes: DRIFT_ROW reports floor/estimate rows that
# finally measured, but a committed `measured` price gone stale is invisible —
# a wrong-but-present price looks authoritative and corrupts the balance math.
# The arm emits PRICE_DRIFT_ROW for a measured row whose fresh median diverges
# past the bound: ratio >=4x in EITHER direction, |delta| >= 120000 ms, timed
# in >=3 sampled runs.
FZ8="$WORK/Z8"; mkdir -p "$FZ8"; assert_fixture_dir "$FZ8"
printf 'm-under-a\t3000\tmeasured\nm-over-b\t400000\tmeasured\nm-under-c\t7000\tmeasured\nm-band-d\t100000\tmeasured\nm-thin-e\t5000\tmeasured\nm-stable-f\t2000\tmeasured\nm-small-g\t30000\tmeasured\nm-zero-h\t297100\tmeasured\nm-bound-i\t40000\tmeasured\n' \
  > "$FZ8/durations.tsv"
{ printf '# fixture incumbent\n# n=2\n'
  printf 'm-under-a\t1\nm-over-b\t2\nm-under-c\t1\nm-band-d\t2\nm-thin-e\t1\nm-stable-f\t2\nm-small-g\t1\nm-zero-h\t2\nm-bound-i\t1\n'; } \
  > "$FZ8/manifest.tsv"
for i in 1 2 3 4 5; do
  mkdir -p "$FZ8/run$i/suite-timings-scripts-$i"; assert_fixture_dir "$FZ8/run$i"
done
# m-under-a drifts 3000->350000 (~117x, |d|=347000) — emits.
# m-small-g drifts exactly 4.0x (30000->120000) but |d|=90000 <120000 — the
# delta conjunct must suppress it. m-zero-h times 0 in every run (base==0,
# |d|=297100) — the unbounded-ratio case the divisor guard must emit, never
# crash on. m-bound-i sits exactly on both inclusive bounds (4.0x, |d|=120000)
# — must emit.
printf 'm-under-a\t350000\nm-over-b\t90000\nm-under-c\t350000\nm-band-d\t260000\nm-thin-e\t300000\nm-stable-f\t2000\nm-small-g\t120000\nm-zero-h\t0\nm-bound-i\t160000\n' \
  > "$FZ8/run1/suite-timings-scripts-1/suite-timings.tsv"
printf 'm-under-a\t340000\nm-over-b\t90000\nm-under-c\t350000\nm-band-d\t260000\nm-thin-e\t300000\nm-stable-f\t2000\nm-small-g\t120000\nm-zero-h\t0\nm-bound-i\t160000\n' \
  > "$FZ8/run2/suite-timings-scripts-2/suite-timings.tsv"
printf 'm-under-a\t360000\nm-over-b\t90000\nm-under-c\t350000\nm-band-d\t260000\nm-stable-f\t2000\nm-small-g\t120000\nm-zero-h\t0\nm-bound-i\t160000\n' \
  > "$FZ8/run3/suite-timings-scripts-3/suite-timings.tsv"
printf 'm-under-a\t350000\nm-over-b\t90000\nm-under-c\t350000\nm-band-d\t260000\nm-stable-f\t2000\nm-small-g\t120000\nm-zero-h\t0\nm-bound-i\t160000\n' \
  > "$FZ8/run4/suite-timings-scripts-4/suite-timings.tsv"
printf 'm-under-a\t355000\nm-over-b\t90000\nm-under-c\t350000\nm-band-d\t260000\nm-stable-f\t2000\nm-small-g\t120000\nm-zero-h\t0\nm-bound-i\t160000\n' \
  > "$FZ8/run5/suite-timings-scripts-5/suite-timings.tsv"
if python3 "$GEN" --drift-report --group light --manifest "$FZ8/manifest.tsv" \
     --durations "$FZ8/durations.tsv" \
     --timings-dir "$FZ8/run1" --timings-dir "$FZ8/run2" --timings-dir "$FZ8/run3" \
     --timings-dir "$FZ8/run4" --timings-dir "$FZ8/run5" \
     > "$FZ8/out.txt" 2> "$FZ8/err.txt"; then
  check pass "Z8: --drift-report exits 0 with measured-price fixtures"
else
  check fail "Z8: drift-report refused measured-price fixtures: $(tail -2 "$FZ8/err.txt")"
fi
if grep -qxF 'PRICE_DRIFT_ROW light m-under-a 3000 350000 5/5' "$FZ8/out.txt"; then
  check pass "Z8: under-priced measured row emits PRICE_DRIFT_ROW (~117x)"
else
  check fail "Z8: m-under-a PRICE_DRIFT_ROW missing or wrong: $(grep m-under-a "$FZ8/out.txt")"
fi
if grep -qxF 'PRICE_DRIFT_ROW light m-over-b 400000 90000 5/5' "$FZ8/out.txt"; then
  check pass "Z8: over-priced measured row emits PRICE_DRIFT_ROW (staleness is symmetric)"
else
  check fail "Z8: m-over-b PRICE_DRIFT_ROW missing or wrong: $(grep m-over-b "$FZ8/out.txt")"
fi
if grep -qxF 'PRICE_DRIFT_ROW light m-under-c 7000 350000 5/5' "$FZ8/out.txt"; then
  check pass "Z8: every qualifying member emits (no break-after-first)"
else
  check fail "Z8: m-under-c PRICE_DRIFT_ROW missing — a break-after-first emits only the first member: $(grep PRICE_DRIFT_ROW "$FZ8/out.txt")"
fi
if grep -qxF 'PRICE_DRIFT_ROW light m-zero-h 297100 0 5/5' "$FZ8/out.txt"; then
  check pass "Z8: zero fresh median emits (unbounded ratio, no div-by-zero)"
else
  check fail "Z8: m-zero-h PRICE_DRIFT_ROW missing — base==0 must emit, not crash: $(grep m-zero-h "$FZ8/out.txt")"
fi
if grep -qxF 'PRICE_DRIFT_ROW light m-bound-i 40000 160000 5/5' "$FZ8/out.txt"; then
  check pass "Z8: exactly 4.0x and exactly |d|=120000 emits (both bounds inclusive)"
else
  check fail "Z8: m-bound-i boundary case missing or wrong: $(grep m-bound-i "$FZ8/out.txt")"
fi
if ! grep -q 'PRICE_DRIFT_ROW.*m-small-g' "$FZ8/out.txt"; then
  check pass "Z8: 4.0x ratio with |d|=90s <120s emits nothing (delta conjunct binds)"
else
  check fail "Z8: m-small-g emitted — ratio-only pass must not fire without the delta"
fi
if ! grep -q 'PRICE_DRIFT_ROW.*m-band-d' "$FZ8/out.txt" \
   && ! grep -q 'PRICE_DRIFT_ROW.*m-thin-e' "$FZ8/out.txt" \
   && ! grep -q 'PRICE_DRIFT_ROW.*m-stable-f' "$FZ8/out.txt"; then
  check pass "Z8: under-bound (2.6x), under-sampled (2/5) and stable rows emit nothing"
else
  check fail "Z8: bound/timed discrimination failed: $(grep PRICE_DRIFT_ROW "$FZ8/out.txt")"
fi

# === Fixture EV: --event selects the gh run population --runs samples ========
# Push runs on main carry no suite-timings-* artifacts (the battery is
# selection-reduced there) — a --runs sample drawn from the legacy
# `--branch main` population re-prices off battery-less runs and the zero-
# measured rows collapse to an all-floor table. The ci.yml groups therefore
# sample merge_group by default; --event {auto,push,merge_group} exposes the
# choice explicitly. The stub gh logs argv so the call SHAPE is asserted, not
# just the output — a dropped --branch on the merge_group arm would filter
# queue runs to nothing while reading as a successful sample.
FEV="$WORK/EV"; mkdir -p "$FEV/bin"; assert_fixture_dir "$FEV"
printf 'ev-a\nev-b\n' > "$FEV/registered.txt"
: > "$FEV/calls.log"
python3 - "$FEV" <<'PYEOF'
import sys, zipfile
zipfile.ZipFile(f"{sys.argv[1]}/art-9001.zip", "w").writestr(
    "suite-timings.tsv", "ev-a\t100\nev-b\t200\n")
PYEOF
printf '{"total_count":1,"artifacts":[{"id":9001,"name":"suite-timings-scripts-0"}]}' \
  > "$FEV/arts.json"
cat > "$FEV/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FIXTURE_DIR/calls.log"
# `gh run list ...` — the population query; its argv shape is the assertion.
if [[ "$*" == 'run list'* ]]; then printf '4242\n4243\n'; exit 0; fi
url="${2:-}"   # argv shape: gh api <url>
case "$url" in
  *'/artifacts?'*) cat "$FIXTURE_DIR/arts.json" ;;
  *'/artifacts/'*'/zip') cat "$FIXTURE_DIR/art-9001.zip" ;;
  *) echo "STUB-UNEXPECTED: $*" >> "$FIXTURE_DIR/calls.log"; exit 64 ;;
esac
STUB
chmod +x "$FEV/bin/gh"
# ev_run <tag> [args...] — run under the stub, redirected emission, log reset.
ev_run() {
  local tag=$1; shift
  : > "$FEV/calls.log"
  FIXTURE_DIR="$FEV" PATH="$FEV/bin:$PATH" python3 "$GEN" "$@" \
    --registered-file "$FEV/registered.txt" \
    --manifest "$FEV/$tag-manifest.tsv" --durations-out "$FEV/$tag-durations.tsv" \
    --write > "$FEV/$tag-out.txt" 2> "$FEV/$tag-err.txt"
}
# A ci.yml group defaults --runs to merge_group — and must NOT pass --branch
# (queue runs carry headBranch gh-readonly-queue/..., a --branch main filter
# would empty the sample while still "succeeding").
if ev_run auto --runs 2; then
  check pass "EV: --runs against the stub exits 0"
else
  check fail "EV: --runs refused: $(tail -2 "$FEV/auto-err.txt")"
fi
if grep -q 'run list.*--event merge_group' "$FEV/calls.log" \
   && ! grep -q -- '--branch' < <(grep 'run list' "$FEV/calls.log"); then
  check pass "EV: a light group's default --runs samples merge_group (no --branch filter)"
else
  check fail "EV: default run-list argv did not select merge_group: $(grep 'run list' "$FEV/calls.log")"
fi
# --event push: main-branch push runs (the legacy population, narrowed to
# push events only).
ev_run push --event push --runs 2 || true
if grep -q -- '--event push' < <(grep 'run list' "$FEV/calls.log") \
   && grep -q -- '--branch main' < <(grep 'run list' "$FEV/calls.log"); then
  check pass "EV: --event push scopes the sample to main-branch push runs"
else
  check fail "EV: --event push argv wrong or the flag is missing: $(grep 'run list' "$FEV/calls.log")"
fi
ev_run mq --event merge_group --runs 2 || true
if grep -q -- '--event merge_group' < <(grep 'run list' "$FEV/calls.log") \
   && ! grep -q -- '--branch' < <(grep 'run list' "$FEV/calls.log"); then
  check pass "EV: --event merge_group samples queue runs without a branch filter"
else
  check fail "EV: --event merge_group argv wrong or the flag is missing: $(grep 'run list' "$FEV/calls.log")"
fi
# auto resolves per group: heavy also prices off merge_group; infra keeps the
# legacy all-events main-branch population (its workflow never runs queue).
ev_run heavy --group heavy --runs 2 || true
if grep -q -- '--event merge_group' < <(grep 'run list' "$FEV/calls.log") \
   && ! grep -q -- '--branch' < <(grep 'run list' "$FEV/calls.log"); then
  check pass "EV: heavy group auto-resolves to merge_group too"
else
  check fail "EV: heavy group did not auto-resolve to merge_group: $(grep 'run list' "$FEV/calls.log")"
fi
ev_run infra --group infra --runs 2 || true
if grep -q -- '--branch main' < <(grep 'run list' "$FEV/calls.log") \
   && ! grep -q -- '--event' < <(grep 'run list' "$FEV/calls.log"); then
  check pass "EV: infra group keeps the main-branch population under auto"
else
  check fail "EV: infra group auto-resolution wrong: $(grep 'run list' "$FEV/calls.log")"
fi
if ev_run bogus --event bogus --runs 2; then
  check fail "EV: an out-of-domain --event value was accepted"
elif grep -qi 'invalid choice\|bogus' "$FEV/bogus-err.txt"; then
  check pass "EV: --event bogus refuses at argument validation"
else
  check fail "EV: --event bogus refused but not by validation: $(tail -1 "$FEV/bogus-err.txt")"
fi
# --event is meaningless when the source is local — warn, never silently drop.
mkdir -p "$FEV/dir/suite-timings-scripts-0"; assert_fixture_dir "$FEV/dir"
printf 'ev-a\t100\nev-b\t200\n' > "$FEV/dir/suite-timings-scripts-0/suite-timings.tsv"
if ev_run warn --event merge_group --timings-dir "$FEV/dir"; then
  check pass "EV: --event + --timings-dir still emits (local source wins)"
else
  check fail "EV: --event + --timings-dir refused: $(tail -2 "$FEV/warn-err.txt")"
fi
if grep -qiE 'event.{0,60}(no effect|ignored)' "$FEV/warn-err.txt"; then
  check pass "EV: the ignored --event under a local source is warned, not silent"
else
  check fail "EV: --event silently ignored with --timings-dir: $(cat "$FEV/warn-err.txt")"
fi
# Same warn under --durations — the condition covers every local source, not
# just --timings-dir.
printf 'ev-a\t100\tmeasured\nev-b\t200\tmeasured\n' > "$FEV/d.tsv"
ev_run dwarn --event merge_group --durations "$FEV/d.tsv" || true
if grep -qiE 'event.{0,60}(no effect|ignored)' "$FEV/dwarn-err.txt"; then
  check pass "EV: the ignored --event under --durations is warned, not silent"
else
  check fail "EV: --event silently ignored with --durations: $(cat "$FEV/dwarn-err.txt")"
fi
# Mode refusals: --event only shapes a gh fetch — the no-fetch modes refuse it.
if python3 "$GEN" --incremental --event merge_group \
     --manifest "$FEV/inc-manifest.tsv" --durations "$FEV/inc-durations.tsv" \
     --registered-file "$FEV/registered.txt" > /dev/null 2> "$FEV/inc-err.txt"; then
  check fail "EV: --incremental accepted --event — a fetch-population flag on a no-fetch mode"
elif grep -qiE 'refus.{0,40}event|event.{0,40}refus' "$FEV/inc-err.txt"; then
  check pass "EV: --incremental --event refuses and names the flag"
else
  check fail "EV: --incremental --event refused but did not name it: $(tail -1 "$FEV/inc-err.txt")"
fi
if python3 "$GEN" --drift-report --group light --manifest "$FEV/dr-manifest.tsv" \
     --durations "$FEV/dr-durations.tsv" --timings-dir "$FEV/dir" \
     --event push > /dev/null 2> "$FEV/dr-err.txt"; then
  check fail "EV: --drift-report accepted --event"
elif grep -qiE 'refus.{0,40}event|event.{0,40}refus' "$FEV/dr-err.txt"; then
  check pass "EV: --drift-report --event refuses and names the flag"
else
  check fail "EV: --drift-report --event refused but did not name it: $(tail -1 "$FEV/dr-err.txt")"
fi

# === Fixture Z9: zero-measured committed --write refuses =====================
# The footgun the --event selector closes only half of: whatever the source,
# a committed --write whose sample contains ZERO measured rows replaces the
# committed prices with an all-floor count-balanced table — a WARN alone is
# invisible in an operator transcript. The committed paths resolve from the
# script's own directory, so a fixture-repo copy of the generator exercises a
# REAL committed write: scripts/ + .github/workflows/ci.yml under $FZ9/repo.
FZ9="$WORK/Z9"; mkdir -p "$FZ9/repo/scripts" "$FZ9/repo/.github/workflows" \
  "$FZ9/run/suite-timings-scripts-0" "$FZ9/run-meas/suite-timings-scripts-0"
assert_fixture_dir "$FZ9"
cp "$GEN" "$FZ9/repo/scripts/regenerate-shard-manifest.py"
cat > "$FZ9/repo/.github/workflows/ci.yml" <<'YML'
jobs:
  test-scripts:
    strategy:
      matrix:
        shard: ["1/1"]
YML
printf 'z9-a\t500\tmeasured\n' > "$FZ9/repo/scripts/suite-durations.tsv"
{ printf '# fixture incumbent\n# n=1\n'; printf 'z9-a\t1\n'; } \
  > "$FZ9/repo/scripts/suite-shard-legs.tsv"
printf 'z9-a\n' > "$FZ9/registered.txt"
# Foreign-only artifact dir: the only timed label is unregistered → the sample
# contributes zero measured rows after the unregistered drop.
printf 'z9-foreign\t800\n' > "$FZ9/run/suite-timings-scripts-0/suite-timings.tsv"
printf 'z9-a\t500\n' > "$FZ9/run-meas/suite-timings-scripts-0/suite-timings.tsv"
sha256sum "$FZ9/repo/scripts/suite-shard-legs.tsv" \
  "$FZ9/repo/scripts/suite-durations.tsv" > "$FZ9/before.sha"
if python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" \
     --timings-dir "$FZ9/run" --registered-file "$FZ9/registered.txt" \
     --write > "$FZ9/a-out.txt" 2> "$FZ9/a-err.txt"; then
  check fail "Z9a: a zero-measured committed --write was accepted — an all-floor table replaced the prices"
elif grep -qiE 'refus.{0,80}zero measured|zero measured.{0,80}refus' "$FZ9/a-err.txt"; then
  check pass "Z9a: zero-measured committed --write refuses (exit 2, names the cause)"
else
  check fail "Z9a: refused but not by the zero-measured guard: $(tail -1 "$FZ9/a-err.txt")"
fi
if sha256sum -c "$FZ9/before.sha" > /dev/null 2>&1; then
  check pass "Z9a: the refusal fires BEFORE the opens — both committed files untouched"
else
  check fail "Z9a: committed files were modified despite the refusal"
fi
# --allow-all-floor is the explicit acknowledgement: the same sample writes.
printf 'z9-a\t60000\tfloor\n' > "$FZ9/baseline.tsv"
if python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" \
     --timings-dir "$FZ9/run" --registered-file "$FZ9/registered.txt" \
     --baseline-durations "$FZ9/baseline.tsv" --allow-all-floor \
     --write > "$FZ9/b-out.txt" 2> "$FZ9/b-err.txt"; then
  check pass "Z9b: --allow-all-floor acknowledges and writes the all-floor table"
else
  check fail "Z9b: --allow-all-floor still refused: $(tail -2 "$FZ9/b-err.txt")"
fi
if grep -qF $'z9-a\t60000\tfloor' "$FZ9/repo/scripts/suite-durations.tsv"; then
  check pass "Z9b: the acknowledged write emits src=floor rows, not phantom measurements"
else
  check fail "Z9b: wrote but the floor row is wrong: $(cat "$FZ9/repo/scripts/suite-durations.tsv")"
fi
# The refusal is measured-count-scoped, not unconditional: a sample carrying a
# measured row still writes. Restore the measured committed table first.
printf 'z9-a\t500\tmeasured\n' > "$FZ9/repo/scripts/suite-durations.tsv"
printf 'z9-a\t500\tmeasured\n' > "$FZ9/baseline-meas.tsv"
if python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" \
     --timings-dir "$FZ9/run-meas" --registered-file "$FZ9/registered.txt" \
     --baseline-durations "$FZ9/baseline-meas.tsv" \
     --write > "$FZ9/c-out.txt" 2> "$FZ9/c-err.txt"; then
  check pass "Z9c: a measured sample still writes the committed table"
else
  check fail "Z9c: a measured committed --write refused: $(tail -2 "$FZ9/c-err.txt")"
fi
if grep -qF $'z9-a\t500\tmeasured' "$FZ9/repo/scripts/suite-durations.tsv"; then
  check pass "Z9c: the committed table carries the measured row content"
else
  check fail "Z9c: wrote but the measured row is wrong: $(cat "$FZ9/repo/scripts/suite-durations.tsv")"
fi
# --incremental fetches no timings — the zero-measured refusal must NOT arm
# its write path at all.
printf 'z9-a\t500\tmeasured\n' > "$FZ9/repo/scripts/suite-durations.tsv"
if python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" --incremental \
     --registered-file "$FZ9/registered.txt" \
     --baseline-durations "$FZ9/baseline-meas.tsv" \
     --write > "$FZ9/d-out.txt" 2> "$FZ9/d-err.txt"; then
  check pass "Z9d: --incremental --write is outside the refusal's scope"
else
  check fail "Z9d: --incremental --write refused: $(tail -2 "$FZ9/d-err.txt")"
fi
# The --durations input variant: an all-floor committed table re-fed as the
# repricing input is also zero measured rows.
printf 'z9-a\t60000\tfloor\n' > "$FZ9/allfloor.tsv"
if python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" \
     --durations "$FZ9/allfloor.tsv" --registered-file "$FZ9/registered.txt" \
     --write > "$FZ9/e-out.txt" 2> "$FZ9/e-err.txt"; then
  check fail "Z9e: an all-floor --durations input wrote the committed table"
elif grep -qiE 'refus.{0,80}zero measured|zero measured.{0,80}refus' "$FZ9/e-err.txt"; then
  check pass "Z9e: the refusal binds src=measured provenance, not row count"
else
  check fail "Z9e: refused but not by the zero-measured guard: $(tail -1 "$FZ9/e-err.txt")"
fi
# --durations-out redirects the prices while the committed MANIFEST still
# takes the same all-floor packing: the refusal covers either committed
# artifact, not just the durations target.
printf 'z9-a\t500\tmeasured\n' > "$FZ9/repo/scripts/suite-durations.tsv"
sha256sum "$FZ9/repo/scripts/suite-shard-legs.tsv" > "$FZ9/f-before.sha"
if python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" \
     --timings-dir "$FZ9/run" --registered-file "$FZ9/registered.txt" \
     --durations-out "$FZ9/redirected-durations.tsv" \
     --write > "$FZ9/f-out.txt" 2> "$FZ9/f-err.txt"; then
  check fail "Z9f: a zero-measured write with redirected --durations-out still touched the committed manifest"
elif grep -qiE 'refus.{0,80}zero measured|zero measured.{0,80}refus' "$FZ9/f-err.txt"; then
  check pass "Z9f: the refusal covers the committed manifest under --durations-out redirect"
else
  check fail "Z9f: refused but not by the zero-measured guard: $(tail -1 "$FZ9/f-err.txt")"
fi
if sha256sum -c "$FZ9/f-before.sha" > /dev/null 2>&1; then
  check pass "Z9f: the committed manifest stayed byte-identical"
else
  check fail "Z9f: committed manifest modified despite the refusal"
fi
# --event is inert under --run too (the explicit run id bypasses the
# population query): the ignored-event WARN must name that source as well.
# rc is ignored — the WARN precedes the gh fetch, which has no stub here.
python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" \
  --run 1 --event push --registered-file "$FZ9/registered.txt" \
  > "$FZ9/g-out.txt" 2> "$FZ9/g-err.txt" || true
if grep -qiE 'no effect.{0,60}--run' "$FZ9/g-err.txt"; then
  check pass "Z9g: --event under --run warns it has no effect"
else
  check fail "Z9g: no ignored-event warn under --run: $(tail -1 "$FZ9/g-err.txt")"
fi
# src=estimate rows carry weights but are not measurements: an est-only
# committed input is zero measured rows and refuses identically.
printf 'z9-a\t500\testimate\n' > "$FZ9/estonly.tsv"
if python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" \
     --durations "$FZ9/estonly.tsv" --registered-file "$FZ9/registered.txt" \
     --write > "$FZ9/h-out.txt" 2> "$FZ9/h-err.txt"; then
  check fail "Z9h: an est-only committed --write was accepted"
elif grep -qiE 'refus.{0,80}zero measured|zero measured.{0,80}refus' "$FZ9/h-err.txt"; then
  check pass "Z9h: the refusal counts only src=measured, not src=estimate"
else
  check fail "Z9h: refused but not by the zero-measured guard: $(tail -1 "$FZ9/h-err.txt")"
fi

# === Fixture Z10: artifact-bearing over-fetch, --runs validation, GROUP_SHAPE ===
# Docs-only merge_group runs (#13970) emit zero suite-timings artifacts. Under
# --runs N, the generator must over-fetch max(N*4, 20) candidate runs, skip
# leading and interleaved artifact-less runs with WARNs, stop as soon as N
# bearing runs are collected, and stamp only bearing run IDs. Under --drift-report,
# GROUP_SHAPE <group> <n_suites> <n_legs> exposes packability alongside LEG_PREDICTED.
FZ10="$WORK/Z10"; mkdir -p "$FZ10/bin" "$FZ10/dr1/suite-timings-scripts-0" \
  "$FZ10/drh/suite-timings-scripts-heavy-0"; assert_fixture_dir "$FZ10"
printf 'ov-a\nov-b\n' > "$FZ10/registered.txt"
python3 - "$FZ10" <<'PYEOF'
import sys, zipfile
root = sys.argv[1]
zipfile.ZipFile(f"{root}/art-9102.zip", "w").writestr(
    "suite-timings.tsv", "ov-a\t100\nov-b\t200\n")
zipfile.ZipFile(f"{root}/art-9104.zip", "w").writestr(
    "suite-timings.tsv", "ov-a\t300\nov-b\t400\n")
zipfile.ZipFile(f"{root}/art-9105.zip", "w").writestr(
    "suite-timings.tsv", "ov-a\t99999\nov-b\t99999\n")
zipfile.ZipFile(f"{root}/art-9106.zip", "w").writestr(
    "suite-timings.tsv", "__run_boundary\t0\nov-a\t0\tskip=relevance\nov-b\t12\tFAIL\n")
PYEOF
cat > "$FZ10/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FIXTURE_DIR/calls.log"
if [[ "$*" == 'run list'* ]]; then
  lim="" prev=""
  for a in "$@"; do
    [[ "$prev" == "-L" ]] && lim="$a"
    prev="$a"
  done
  if [[ "$lim" =~ ^[0-9]+$ ]]; then
    head -n "$lim" "$FIXTURE_DIR/run_ids"
  else
    cat "$FIXTURE_DIR/run_ids"
  fi
  exit 0
fi
url="${2:-}"
case "$url" in
  *'/runs/4241/artifacts?'*|*'/runs/4243/artifacts?'*)
    printf '{"total_count":0,"artifacts":[]}' ;;
  *'/runs/4242/artifacts?'*)
    printf '{"total_count":1,"artifacts":[{"id":9102,"name":"suite-timings-scripts-0"}]}' ;;
  *'/runs/4244/artifacts?'*)
    printf '{"total_count":1,"artifacts":[{"id":9104,"name":"suite-timings-scripts-0"}]}' ;;
  *'/runs/4245/artifacts?'*)
    printf '{"total_count":1,"artifacts":[{"id":9105,"name":"suite-timings-scripts-0"}]}' ;;
  *'/runs/4246/artifacts?'*)
    printf '{"total_count":1,"artifacts":[{"id":9106,"name":"suite-timings-scripts-0"}]}' ;;
  *'/runs/4247/artifacts?'*)
    printf '{"total_count":1,"artifacts":[{"id":9107,"name":"suite-timings-scripts-0","expired":true}]}' ;;
  *'/artifacts/9102/zip') cat "$FIXTURE_DIR/art-9102.zip" ;;
  *'/artifacts/9104/zip') cat "$FIXTURE_DIR/art-9104.zip" ;;
  *'/artifacts/9105/zip') cat "$FIXTURE_DIR/art-9105.zip" ;;
  *'/artifacts/9106/zip') cat "$FIXTURE_DIR/art-9106.zip" ;;
  *'/artifacts/9107/zip') echo "410 Gone" >&2; exit 1 ;;
  *) echo "STUB-UNEXPECTED: $*" >> "$FIXTURE_DIR/calls.log"; exit 64 ;;
esac
STUB
chmod +x "$FZ10/bin/gh"

# Z10a: interleaved [empty, bearing, empty, bearing, bearing] with --runs 2
printf '4241\n4242\n4243\n4244\n4245\n' > "$FZ10/run_ids"
: > "$FZ10/calls.log"
if FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --runs 2 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/ov-m.tsv" --durations-out "$FZ10/ov-d.tsv" \
     --write > "$FZ10/ov-out.txt" 2> "$FZ10/ov-err.txt"; then
  check pass "Z10a: --runs 2 over-fetches past leading and interleaved empty runs"
else
  check fail "Z10a: --runs 2 refused: $(tail -2 "$FZ10/ov-err.txt")"
fi
if grep -q -- '-L 20' < <(grep 'run list' "$FZ10/calls.log"); then
  check pass "Z10a: --runs 2 queries -L 20 (max(4*N, 20) candidate pool)"
else
  check fail "Z10a: run list did not query -L 20: $(grep 'run list' "$FZ10/calls.log")"
fi
if grep -q '4241' "$FZ10/ov-err.txt" && grep -q '4243' "$FZ10/ov-err.txt"; then
  check pass "Z10a: both leading (4241) and interleaved (4243) empty runs warned"
else
  check fail "Z10a: empty-run warnings missing: $(cat "$FZ10/ov-err.txt")"
fi
if grep -qxF '# generated-from-runs=4242,4244' "$FZ10/ov-m.tsv" \
   && grep -qxF '# generated-from-runs=4242,4244' "$FZ10/ov-d.tsv"; then
  check pass "Z10a: provenance stamps bearing run IDs only (4242,4244)"
else
  check fail "Z10a: provenance wrong: $(grep generated-from-runs "$FZ10/ov-m.tsv" "$FZ10/ov-d.tsv")"
fi
if grep -qF $'ov-a\t200\tmeasured' "$FZ10/ov-d.tsv" \
   && grep -qF $'ov-b\t300\tmeasured' "$FZ10/ov-d.tsv"; then
  check pass "Z10a: medians aggregate bearing runs 4242+4244 only (200/300)"
else
  check fail "Z10a: medians wrong: $(cat "$FZ10/ov-d.tsv")"
fi
if ! grep -q 'runs/4245' "$FZ10/calls.log"; then
  check pass "Z10a: early-break stops once 2 bearing runs collected (4245 never fetched)"
else
  check fail "Z10a: trailing run 4245 was fetched after target reached"
fi

# Z10b: all-empty candidate pool on redirected --manifest degrades cleanly (no IndexError)
printf '4241\n4243\n' > "$FZ10/run_ids"
: > "$FZ10/calls.log"
if FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --runs 2 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/empty-m.tsv" --durations-out "$FZ10/empty-d.tsv" \
     --write > "$FZ10/empty-out.txt" 2> "$FZ10/empty-err.txt"; then
  check pass "Z10b: all-empty redirected --runs 2 degrades cleanly (no IndexError)"
else
  check fail "Z10b: all-empty redirected --runs 2 crashed: $(tail -2 "$FZ10/empty-err.txt")"
fi
if grep -qF $'ov-a\t60000\tfloor' "$FZ10/empty-d.tsv"; then
  check pass "Z10b: all-empty degrade writes src=floor rows"
else
  check fail "Z10b: all-empty rows wrong: $(cat "$FZ10/empty-d.tsv")"
fi

# Z10c: --runs 0 and --run 0 are refused BEFORE any gh fetch (pinned to stub PATH)
: > "$FZ10/calls.log"
if FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --runs 0 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/zero-m.tsv" --durations-out "$FZ10/zero-d.tsv" \
     > /dev/null 2> "$FZ10/zero-err.txt"; then
  check fail "Z10c: --runs 0 was accepted"
elif grep -qi -- '--runs must be >= 1' "$FZ10/zero-err.txt" && [[ ! -s "$FZ10/calls.log" ]]; then
  check pass "Z10c: --runs 0 refuses with clear message and zero gh calls"
else
  check fail "Z10c: --runs 0 wrong msg or called gh: $(tail -1 "$FZ10/zero-err.txt") calls=$(wc -l < "$FZ10/calls.log")"
fi
: > "$FZ10/calls.log"
if FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --run 0 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/zero-m.tsv" --durations-out "$FZ10/zero-d.tsv" \
     > /dev/null 2> "$FZ10/zero-run-err.txt"; then
  check fail "Z10c: --run 0 was accepted"
elif grep -qi -- '--run must be >= 1' "$FZ10/zero-run-err.txt" && [[ ! -s "$FZ10/calls.log" ]]; then
  check pass "Z10c: --run 0 refuses with clear message and zero gh calls"
else
  check fail "Z10c: --run 0 wrong msg or called gh: $(tail -1 "$FZ10/zero-run-err.txt")"
fi

# Z10e: --runs 6 scales -L to 24 (4*N > 20) and warns on partial shortfall (2/6)
printf '4241\n4242\n4243\n4244\n' > "$FZ10/run_ids"
: > "$FZ10/calls.log"
if FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --runs 6 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/sf-m.tsv" --durations-out "$FZ10/sf-d.tsv" \
     --write > "$FZ10/sf-out.txt" 2> "$FZ10/sf-err.txt" \
   && grep -q -- '-L 24' < <(grep 'run list' "$FZ10/calls.log") \
   && grep -q 'only 2/6 requested artifact-bearing run(s)' "$FZ10/sf-err.txt"; then
  check pass "Z10e: --runs 6 queries -L 24 and warns on 2/6 partial shortfall"
else
  check fail "Z10e: --runs 6 scaling/shortfall failed: $(cat "$FZ10/sf-err.txt") calls=$(grep 'run list' "$FZ10/calls.log")"
fi

# Z10f: all-excluded zip (4246) + expired artifact (4247) skipped under --runs 2;
# explicit --run 4241 / --run 4246 / --run 4247 all fail closed (allow_empty=False).
printf '4246\n4247\n4242\n4244\n' > "$FZ10/run_ids"
: > "$FZ10/calls.log"
if FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --runs 2 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/ex-m.tsv" --durations-out "$FZ10/ex-d.tsv" \
     --write > "$FZ10/ex-out.txt" 2> "$FZ10/ex-err.txt" \
   && grep -q 'yielded zero usable timings' "$FZ10/ex-err.txt" \
   && grep -q 'are expired' "$FZ10/ex-err.txt" \
   && ! grep -q 'artifacts/9107/zip' "$FZ10/calls.log" \
   && grep -qxF '# generated-from-runs=4242,4244' "$FZ10/ex-d.tsv"; then
  check pass "Z10f: --runs 2 warns & skips all-excluded (4246) and expired (4247) runs without 410 download"
else
  check fail "Z10f: all-excluded/expired skip failed: $(cat "$FZ10/ex-err.txt")"
fi
: > "$FZ10/calls.log"
if ! FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --run 4241 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/sr-m.tsv" --durations-out "$FZ10/sr-d.tsv" \
     > /dev/null 2> "$FZ10/sr1-err.txt" \
   && grep -q 'has no .* artifacts' "$FZ10/sr1-err.txt" \
   && ! FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --run 4246 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/sr-m.tsv" --durations-out "$FZ10/sr-d.tsv" \
     > /dev/null 2> "$FZ10/sr2-err.txt" \
   && grep -q 'yielded zero usable timings' "$FZ10/sr2-err.txt" \
   && : > "$FZ10/calls.log" \
   && ! FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$GEN" --run 4247 \
     --registered-file "$FZ10/registered.txt" \
     --manifest "$FZ10/sr-m.tsv" --durations-out "$FZ10/sr-d.tsv" \
     > /dev/null 2> "$FZ10/sr3-err.txt" \
   && grep -q 'expired' "$FZ10/sr3-err.txt" \
   && ! grep -q 'artifacts/9107/zip' "$FZ10/calls.log"; then
  check pass "Z10f: explicit --run <id> fails closed with exact reason on artifact-less (4241), all-excluded (4246), and expired (4247)"
else
  check fail "Z10f: explicit --run <id> did not fail closed with exact reasons: $(cat "$FZ10/sr1-err.txt" "$FZ10/sr2-err.txt" "$FZ10/sr3-err.txt")"
fi

# Z10g: committed --runs 2 --write over an all-empty pool refuses (Guard 1 Mutation #3)
printf '4241\n4243\n' > "$FZ10/run_ids"
if FIXTURE_DIR="$FZ10" PATH="$FZ10/bin:$PATH" python3 "$FZ9/repo/scripts/regenerate-shard-manifest.py" \
     --runs 2 --registered-file "$FZ9/registered.txt" \
     --write > "$FZ10/cm-out.txt" 2> "$FZ10/cm-err.txt"; then
  check fail "Z10g: committed --runs 2 --write accepted zero-bearing pool"
elif grep -qiE 'refus.{0,80}zero measured|zero measured.{0,80}refus' "$FZ10/cm-err.txt"; then
  check pass "Z10g: committed --runs 2 --write refuses zero-bearing pool (exit 2)"
else
  check fail "Z10g: committed --runs 2 --write refused for wrong reason: $(tail -1 "$FZ10/cm-err.txt")"
fi

# Z10d: GROUP_SHAPE emitted in --drift-report for both n_suites==n_legs and n_suites>n_legs
printf 'gs-h1\t900000\tmeasured\ngs-h2\t100000\tmeasured\n' > "$FZ10/h-dur.tsv"
{ printf '# fixture\n# n=2\n'; printf 'gs-h1\t1\ngs-h2\t2\n'; } > "$FZ10/h-man.tsv"
printf 'gs-h1\t900000\ngs-h2\t100000\n' > "$FZ10/drh/suite-timings-scripts-heavy-0/suite-timings.tsv"
if python3 "$GEN" --drift-report --group heavy --manifest "$FZ10/h-man.tsv" \
     --durations "$FZ10/h-dur.tsv" --timings-dir "$FZ10/drh" \
     > "$FZ10/h-dr-out.txt" 2> "$FZ10/h-dr-err.txt" \
   && grep -qxF 'GROUP_SHAPE heavy 2 2' "$FZ10/h-dr-out.txt" \
   && grep -qxF 'LEG_PREDICTED heavy 1 900000' "$FZ10/h-dr-out.txt" \
   && grep -qxF 'LEG_PREDICTED heavy 2 100000' "$FZ10/h-dr-out.txt"; then
  check pass "Z10d: GROUP_SHAPE heavy 2 2 emitted alongside LEG_PREDICTED"
else
  check fail "Z10d: heavy GROUP_SHAPE missing or wrong: $(cat "$FZ10/h-dr-out.txt" "$FZ10/h-dr-err.txt")"
fi

printf 'gs-l1\t500000\tmeasured\ngs-l2\t500000\tmeasured\ngs-l3\t100000\tmeasured\n' > "$FZ10/l-dur.tsv"
{ printf '# fixture\n# n=2\n'; printf 'gs-l1\t1\ngs-l2\t1\ngs-l3\t2\n'; } > "$FZ10/l-man.tsv"
printf 'gs-l1\t500000\ngs-l2\t500000\ngs-l3\t100000\n' > "$FZ10/dr1/suite-timings-scripts-0/suite-timings.tsv"
if python3 "$GEN" --drift-report --group light --manifest "$FZ10/l-man.tsv" \
     --durations "$FZ10/l-dur.tsv" --timings-dir "$FZ10/dr1" \
     > "$FZ10/l-dr-out.txt" 2> "$FZ10/l-dr-err.txt" \
   && grep -qxF 'GROUP_SHAPE light 3 2' "$FZ10/l-dr-out.txt" \
   && grep -qxF 'LEG_PREDICTED light 1 1000000' "$FZ10/l-dr-out.txt" \
   && grep -qxF 'LEG_PREDICTED light 2 100000' "$FZ10/l-dr-out.txt"; then
  check pass "Z10d: GROUP_SHAPE light 3 2 emitted alongside LEG_PREDICTED"
else
  check fail "Z10d: light GROUP_SHAPE missing or wrong: $(cat "$FZ10/l-dr-out.txt" "$FZ10/l-dr-err.txt")"
fi

# === Fixture RM: run-mode stamp — no price from a parallel window (#14252, Guard 2) ===
# test-all.sh stamps `jobs=<effective width>` on the `__run_boundary_start__`
# row. Shard prices stay serial (ADR-240 amd.): --write and --durations-out must
# refuse before opening any output when ANY file of the window is not
# effectively jobs=1 (stamped jobs=1, or unstamped legacy); a malformed stamp
# is not serial. --drift-report reads such windows and annotates RUN_MODE. The
# serial source once ci.yml runs W>1 is main-health-monitor.yml, selected by
# its scripts-job conclusions and complete artifacts, never by whole-run
# conclusion (test-infra has kept the monitor red since 2026-12-10).
# Helpers come FIRST: the relative-operand ratchet bounds a guard's reach at the
# nearest function head above a site, so top-level sites below need the
# assert_fixture_dir after the last helper, and each helper guards its own root.
# rm_leg <dir> <artifact-name> <start-row-extra> [end-row-extra]
# One leg's suite-timings.tsv in today's shape (bytes probes on both boundary
# rows); <start-row-extra> is appended to the START row verbatim ('' = legacy).
rm_leg() {
  local d=$1 art=$2 sx=$3 ex=${4-}
  assert_fixture_dir "$d"
  mkdir -p "$d/$art"
  {
    printf '__run_boundary_start__\t0\tbytes_tmp=1\tbytes_tmpdir=2%s\n' "$sx"
    printf 'rm-a\t100\nrm-b\t200\n'
    printf '__run_boundary_end__\t0\tbytes_tmp=1\tbytes_tmpdir=2%s\n' "$ex"
  } > "$d/$art/suite-timings.tsv"
}
# rm_gen <tag> [args...] — redirected emission under the dir seam; output to files.
rm_gen() {
  local tag=$1; shift
  assert_fixture_dir "$FRM"
  python3 "$GEN" --registered-file "$FRM/registered.txt" \
    --manifest "$FRM/$tag-manifest.tsv" "$@" \
    > "$FRM/$tag-out.txt" 2> "$FRM/$tag-err.txt"
}
# rm_refuse <tag> -- <ERE the stderr must match> [args...]
rm_refuse() { # rm_refuse <tag> -- <ERE the stderr must match> [args...]
  # Refused, with the expected message, before any gh call.
  local tag=$1 ere=$3; shift 3
  assert_fixture_dir "$FRM"
  : > "$FRM/calls.log"
  if FIXTURE_DIR="$FRM" PATH="$FRM/bin:$PATH" python3 "$GEN" "$@" \
       > "$FRM/$tag-out.txt" 2> "$FRM/$tag-err.txt"; then
    return 1
  fi
  grep -qE -- "$ere" "$FRM/$tag-err.txt" && [[ ! -s "$FRM/calls.log" ]]
}
# rm_mon <tag> [args...] — the monitor path under the stub, redirected emission.
rm_mon() {
  local tag=$1; shift
  assert_fixture_dir "$FRM"
  : > "$FRM/calls.log"
  FIXTURE_DIR="$FRM" PATH="$FRM/bin:$PATH" python3 "$GEN" "$@" \
    --registered-file "$FRM/registered-mh.txt" \
    --manifest "$FRM/$tag-manifest.tsv" --durations-out "$FRM/$tag-durations.tsv" \
    > "$FRM/$tag-out.txt" 2> "$FRM/$tag-err.txt"
}
FRM="$WORK/RM"; mkdir -p "$FRM/bin"; assert_fixture_dir "$FRM"
REFUSE_PREFIX='ERROR: refusing to price from a non-serial window:'
# --- gh stub: run list (argv-asserted), paginated jobs API, artifacts list, zips ---
# expect_argv holds one ` <flag> <value> ` fragment per line; a run-list call
# missing any of them logs STUB-ARGV-MISMATCH and fails — a stub that ignored
# its argv would keep the population rows green on a wrong query.
cat > "$FRM/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FIXTURE_DIR/calls.log"
if [[ "${1:-} ${2:-}" == 'run list' ]]; then
  while IFS= read -r frag; do
    [[ -z "$frag" ]] && continue
    if [[ " $* " != *" $frag "* ]]; then
      echo "STUB-ARGV-MISMATCH: missing '$frag' in: $*" >> "$FIXTURE_DIR/calls.log"
      echo "stub: run list argv mismatch" >&2; exit 64
    fi
  done < "$FIXTURE_DIR/expect_argv"
  lim="" prev=""
  for a in "$@"; do [[ "$prev" == "-L" ]] && lim="$a"; prev="$a"; done
  if [[ "$lim" =~ ^[0-9]+$ ]]; then head -n "$lim" "$FIXTURE_DIR/run_ids"; else cat "$FIXTURE_DIR/run_ids"; fi
  exit 0
fi
url="${2:-}"
case "$url" in
  *'/runs/'*'/jobs?'*'&page='*)
    rid="$(printf '%s' "$url" | sed -nE 's#.*/runs/([0-9]+)/jobs\?.*#\1#p')"
    pg="$(printf '%s' "$url" | sed -nE 's#.*&page=([0-9]+)$#\1#p')"
    f="$FIXTURE_DIR/jobs-$rid-p$pg.json"
    if [[ -f "$f" ]]; then cat "$f"; else echo "STUB-UNEXPECTED: $*" >> "$FIXTURE_DIR/calls.log"; exit 64; fi ;;
  *'/runs/'*'/artifacts?'*)
    rid="$(printf '%s' "$url" | sed -nE 's#.*/runs/([0-9]+)/artifacts\?.*#\1#p')"
    cat "$FIXTURE_DIR/arts-$rid.json" ;;
  *'/artifacts/'*'/zip')
    aid="$(printf '%s' "$url" | sed -nE 's#.*/artifacts/([0-9]+)/zip#\1#p')"
    cat "$FIXTURE_DIR/art-$aid.zip" ;;
  *) echo "STUB-UNEXPECTED: $*" >> "$FIXTURE_DIR/calls.log"; exit 64 ;;
esac
STUB
chmod +x "$FRM/bin/gh"
# Until a row arms expect_argv, ANY run-list call is a mismatch: no row of this
# fixture may ever reach the real gh (the stub is on PATH before the first row).
printf -- '--no-run-list-expected\n' > "$FRM/expect_argv"
: > "$FRM/calls.log"
RUNBOOK_NAME='knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md'
printf 'rm-a\nrm-b\n' > "$FRM/registered.txt"
rm_leg "$FRM/serial" suite-timings-scripts-0 $'\tjobs=1'
rm_leg "$FRM/w2" suite-timings-scripts-0 $'\tjobs=2'

# RM1 (mutation 1: delete the refusal) — a jobs=2 --timings-dir window must not write.
if rm_gen w2 --timings-dir "$FRM/w2" --write; then
  check fail "RM1: a jobs=2 --timings-dir window was priced and written"
elif grep -q "^$REFUSE_PREFIX" "$FRM/w2-err.txt" && [[ ! -e "$FRM/w2-manifest.tsv" ]] \
     && [[ ! -e "$FRM/w2-manifest.tsv.durations.tsv" ]]; then
  check pass "RM1: a jobs=2 --timings-dir window refuses with the fixed prefix and writes nothing"
else
  check fail "RM1: refusal missing/wrong or an output was opened: $(cat "$FRM/w2-err.txt")"
fi
# C3 actionability: each offending dir with its jobs= value, the --timings-dir
# remedy, and the runbook path.
if grep -qF "$FRM/w2" "$FRM/w2-err.txt" && grep -qF 'jobs=2' "$FRM/w2-err.txt" \
   && grep -qF 'no --timings-dir dir is serial' "$FRM/w2-err.txt" \
   && grep -qF "$RUNBOOK_NAME" "$FRM/w2-err.txt"; then
  check pass "RM1: the refusal names the offending dir + jobs=2, the --timings-dir remedy and the runbook"
else
  check fail "RM1: refusal message not actionable: $(cat "$FRM/w2-err.txt")"
fi
# RM-R (AN1/AN2: a remedy that names a flag already passed loops) — every mode
# prints a full re-runnable `rerun:` command. All dirs non-serial: the rerun
# drops every --timings-dir and fetches the serial source.
_rm_rr="$(grep '^rerun: ' "$FRM/w2-err.txt" || true)"
if [[ "$_rm_rr" == *" --workflow main-health-monitor.yml"* && "$_rm_rr" != *"--timings-dir"* \
      && "$_rm_rr" == *" --write"* && "$_rm_rr" == "rerun: python3 "*"$GEN"* ]]; then
  check pass "RM-R1: all --timings-dir dirs non-serial — rerun drops them all and fetches --workflow main-health-monitor.yml"
else
  check fail "RM-R1: all-dirs-bad rerun wrong: (rerun line: ${_rm_rr:-<absent>}) $(cat "$FRM/w2-err.txt")"
fi

# RM2 (mutation 2: check only the first file) — two shapes, the jobs=2 file
# sorting LAST each time: two --timings-dir args (serial first), and one dir
# whose artifact subdirs sort -12 before -2.
if rm_gen two --timings-dir "$FRM/serial" --timings-dir "$FRM/w2" --write; then
  check fail "RM2: a window whose SECOND --timings-dir is jobs=2 was written"
elif grep -q "^$REFUSE_PREFIX" "$FRM/two-err.txt" && [[ ! -e "$FRM/two-manifest.tsv" ]]; then
  check pass "RM2: a jobs=2 second --timings-dir refuses (every file is checked, not the first)"
else
  check fail "RM2: two-dir window refused for the wrong reason: $(cat "$FRM/two-err.txt")"
fi
# RM-R2: one dir of two non-serial — the remedy names it and the rerun keeps the
# serial dir only (no --workflow: the serial dirs are the right source).
_rm_rr="$(grep '^rerun: ' "$FRM/two-err.txt" || true)"
if grep -qF "drop the non-serial --timings-dir dir(s) $FRM/w2;" "$FRM/two-err.txt" \
   && [[ "$_rm_rr" == *" --timings-dir $FRM/serial "* && "$_rm_rr" != *"$FRM/w2"* \
         && "$_rm_rr" != *"--workflow"* ]]; then
  check pass "RM-R2: a mixed --timings-dir window — remedy names the non-serial dir, rerun keeps only the serial one"
else
  check fail "RM-R2: partial --timings-dir remedy/rerun wrong: (rerun line: ${_rm_rr:-<absent>}) $(cat "$FRM/two-err.txt")"
fi
rm_leg "$FRM/mixed" suite-timings-scripts-12 $'\tjobs=1'
rm_leg "$FRM/mixed" suite-timings-scripts-2 $'\tjobs=2'
if rm_gen mixed --timings-dir "$FRM/mixed" --write; then
  check fail "RM2: a dir whose last-sorted artifact (-2) is jobs=2 was written"
elif grep -q "^$REFUSE_PREFIX" "$FRM/mixed-err.txt" \
     && grep -qF 'suite-timings-scripts-2/suite-timings.tsv' "$FRM/mixed-err.txt" \
     && [[ ! -e "$FRM/mixed-manifest.tsv" ]]; then
  check pass "RM2: one dir, -12 (jobs=1) sorted before -2 (jobs=2) — refuses and names the -2 file"
else
  check fail "RM2: mixed-artifact dir refused for the wrong reason: $(cat "$FRM/mixed-err.txt")"
fi

# RM3 (mutation 3: refuse on --write but not --durations-out, or open an output
# before refusing) — both outputs pre-seeded with sentinel bytes stay identical.
printf 'SENTINEL-MANIFEST\n' > "$FRM/do-manifest.tsv"
printf 'SENTINEL-DURATIONS\n' > "$FRM/do-durations.tsv"
cp "$FRM/do-manifest.tsv" "$FRM/do-manifest.orig"
cp "$FRM/do-durations.tsv" "$FRM/do-durations.orig"
if rm_gen "do" --timings-dir "$FRM/w2" --durations-out "$FRM/do-durations.tsv" --write; then
  check fail "RM3: --durations-out --write priced a jobs=2 window"
elif grep -q "^$REFUSE_PREFIX" "$FRM/do-err.txt" \
     && cmp -s "$FRM/do-manifest.tsv" "$FRM/do-manifest.orig" \
     && cmp -s "$FRM/do-durations.tsv" "$FRM/do-durations.orig"; then
  check pass "RM3: --durations-out --write refuses and both sentinel outputs are byte-identical"
else
  check fail "RM3: refusal missing or an output changed: $(cat "$FRM/do-err.txt")"
fi
if rm_gen do2 --timings-dir "$FRM/w2" --durations-out "$FRM/do-durations.tsv"; then
  check fail "RM3: --durations-out (no --write) accepted a jobs=2 window"
elif grep -q "^$REFUSE_PREFIX" "$FRM/do2-err.txt" \
     && cmp -s "$FRM/do-durations.tsv" "$FRM/do-durations.orig"; then
  check pass "RM3: --durations-out alone refuses a jobs=2 window too"
else
  check fail "RM3: --durations-out alone refused for the wrong reason: $(cat "$FRM/do2-err.txt")"
fi

# RM7 (mutation 7: a malformed stamp read as serial) — jobs=, jobs=x, jobs=0,
# and jobs=١ (ARABIC-INDIC DIGIT ONE: a str pattern's \d matches it and int()
# reads it as 1, so only an ASCII [0-9] check keeps it malformed).
for _rm_bad in '' x 0 '١'; do
  _rm_d="$FRM/bad-${_rm_bad:-empty}"
  rm_leg "$_rm_d" suite-timings-scripts-0 $'\tjobs='"$_rm_bad"
  if rm_gen "bad-${_rm_bad:-empty}" --timings-dir "$_rm_d" --write; then
    check fail "RM7: a malformed stamp 'jobs=$_rm_bad' was read as serial and written"
  elif grep -q "^$REFUSE_PREFIX" "$FRM/bad-${_rm_bad:-empty}-err.txt"; then
    check pass "RM7: malformed stamp 'jobs=$_rm_bad' is not serial — refused"
  else
    check fail "RM7: 'jobs=$_rm_bad' refused for the wrong reason: $(cat "$FRM/bad-${_rm_bad:-empty}-err.txt")"
  fi
done
if grep -qF 'jobs=١ (malformed stamp — not serial)' "$FRM/bad-١-err.txt"; then
  check pass "RM7: jobs=١ is labelled a malformed stamp, not a width"
else
  check fail "RM7: jobs=١ not labelled malformed: $(cat "$FRM/bad-١-err.txt")"
fi
if python3 - "$GEN" > "$FRM/re-out.txt" 2>&1 <<'PYEOF'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("regen_re", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
for rx in (m.LIGHT_ARTIFACT, m.HEAVY_ARTIFACT, m.INFRA_ARTIFACT, m.ANY_ARTIFACT):
    stem = rx.pattern.lstrip("^").split("[")[0].replace("(scripts|scripts-heavy|infra)", "scripts")
    assert rx.match(stem + "1"), (rx.pattern, "rejects a well-formed name")
    for bad in (stem + "1\n", stem + "\u0661"):
        assert not rx.match(bad), (rx.pattern, repr(bad))
assert m.is_serial_stamp("1") and not m.is_serial_stamp("\u0661") \
    and not m.is_serial_stamp("1\n")
PYEOF
then
  check pass "RM7: artifact-name regexes and is_serial_stamp reject a trailing newline and non-ASCII digits"
else
  check fail "RM7: a regex accepts a trailing newline or a Unicode digit: $(cat "$FRM/re-out.txt")"
fi

# H1: jobs=2 on the END row only must not count — the parse reads the START row.
rm_leg "$FRM/endonly" suite-timings-scripts-0 $'\tjobs=1' $'\tjobs=2'
if rm_gen endonly --timings-dir "$FRM/endonly" --write \
   && grep -qF $'rm-a\t100\tmeasured' "$FRM/endonly-manifest.tsv.durations.tsv"; then
  check pass "RM-H1: jobs=2 on the END boundary row only does not count — window writes"
else
  check fail "RM-H1: an end-row-only jobs=2 was read as the run mode: $(cat "$FRM/endonly-err.txt")"
fi
# H2 (must-PASS): a legacy unstamped serial window (today's artifact shape) still writes.
rm_leg "$FRM/legacy" suite-timings-scripts-0 ''
if rm_gen legacy --timings-dir "$FRM/legacy" --write \
   && grep -qF $'rm-b\t200\tmeasured' "$FRM/legacy-manifest.tsv.durations.tsv" \
   && grep -qxF 'RUN_MODE light jobs=1 source=timings-dir files=1' "$FRM/legacy-err.txt"; then
  check pass "RM-H2: a legacy unstamped window writes and reports RUN_MODE jobs=1 on stderr"
else
  check fail "RM-H2: legacy unstamped window refused or RUN_MODE missing: $(cat "$FRM/legacy-err.txt")"
fi

# RM6 (mutation 6: refuse on --drift-report too) — the W=2 report still runs,
# prints RUN_MODE on stdout, and emits its leg rows.
printf 'rm-a\t100\tmeasured\nrm-b\t200\tmeasured\n' > "$FRM/dr-dur.tsv"
{ printf '# fixture\n# n=2\n'; printf 'rm-a\t1\nrm-b\t2\n'; } > "$FRM/dr-man.tsv"
if python3 "$GEN" --drift-report --group light --manifest "$FRM/dr-man.tsv" \
     --durations "$FRM/dr-dur.tsv" --timings-dir "$FRM/w2" \
     > "$FRM/dr-out.txt" 2> "$FRM/dr-err.txt" \
   && grep -qxF 'RUN_MODE light jobs=2 source=timings-dir files=1' "$FRM/dr-out.txt" \
   && grep -qxF 'LEG_OBSERVED light 1 100' "$FRM/dr-out.txt" \
   && grep -qxF 'LEG_OBSERVED light 2 200' "$FRM/dr-out.txt"; then
  check pass "RM6: --drift-report over a jobs=2 window runs, prints RUN_MODE light jobs=2 and leg rows"
else
  check fail "RM6: --drift-report refused or mis-annotated a W=2 window: $(cat "$FRM/dr-out.txt" "$FRM/dr-err.txt")"
fi
if python3 "$GEN" --drift-report --group light --manifest "$FRM/dr-man.tsv" \
     --durations "$FRM/dr-dur.tsv" --timings-dir "$FRM/serial" --timings-dir "$FRM/w2" \
     > "$FRM/drm-out.txt" 2> "$FRM/drm-err.txt" \
   && grep -qxF 'RUN_MODE light jobs=1,2 source=timings-dir files=2' "$FRM/drm-out.txt"; then
  check pass "RM6: a mixed drift window reports the sorted distinct widths (jobs=1,2 files=2)"
else
  check fail "RM6: mixed drift window RUN_MODE wrong: $(cat "$FRM/drm-out.txt" "$FRM/drm-err.txt")"
fi

# RM10 (mutation 10: accept any --workflow) — closed allow-list; refused with
# --group infra, --incremental and --drift-report (D1).
: > "$FRM/calls.log"
if rm_refuse wf-deploy -- '--workflow deploy\.yml is not an allowed price source' --workflow deploy.yml --runs 1 \
     --registered-file "$FRM/registered.txt" --manifest "$FRM/x-manifest.tsv"; then
  check pass "RM10: --workflow deploy.yml is refused (closed allow-list)"
else
  check fail "RM10: --workflow deploy.yml not refused: $(cat "$FRM/wf-deploy-err.txt")"
fi
if rm_refuse wf-infra -- '--workflow cannot combine with --group infra' --group infra \
     --workflow main-health-monitor.yml --runs 1 --manifest "$FRM/x-manifest.tsv"; then
  check pass "RM10: --workflow with --group infra is refused"
else
  check fail "RM10: --workflow --group infra not refused: $(cat "$FRM/wf-infra-err.txt")"
fi
if rm_refuse wf-inc -- '--incremental fetches no timings .*refusing --workflow' --incremental \
     --workflow main-health-monitor.yml --registered-file "$FRM/registered.txt" \
     --manifest "$FRM/x-manifest.tsv"; then
  check pass "RM10: --workflow with --incremental is refused"
else
  check fail "RM10: --workflow --incremental not refused: $(cat "$FRM/wf-inc-err.txt")"
fi
if rm_refuse wf-dr -- 'refusing --workflow.*report mode fetches nothing' --drift-report \
     --workflow main-health-monitor.yml --timings-dir "$FRM/serial"; then
  check pass "RM10: --workflow with --drift-report is refused (report mode fetches nothing)"
else
  check fail "RM10: --workflow --drift-report not refused: $(cat "$FRM/wf-dr-err.txt")"
fi
# RM9 (C2): under the monitor workflow an explicit merge_group/push is refused
# before any gh call.
for _rm_ev in merge_group push; do
  if rm_refuse "wf-ev-$_rm_ev" -- "--event $_rm_ev cannot combine with --workflow main-health-monitor\\.yml" \
       --workflow main-health-monitor.yml --event "$_rm_ev" --runs 1 \
       --registered-file "$FRM/registered.txt" --manifest "$FRM/x-manifest.tsv"; then
    check pass "RM9: --workflow main-health-monitor.yml --event $_rm_ev is refused with zero gh calls"
  else
    check fail "RM9: --event $_rm_ev under the monitor not refused: $(cat "$FRM/wf-ev-$_rm_ev-err.txt")"
  fi
done

# Synthesized runs. Monitor (workflow_dispatch) candidates:
#   5001 red test-infra, green scripts legs, 12/12 artifacts      -> qualifies (C1)
#   6001 a red test-scripts leg                                   -> skip
#   6002 a cancelled test-scripts leg                             -> skip
#   6004 11/12 light artifacts                                    -> skip
#   6005 a red test-scripts leg on page 2 of the jobs API         -> skip
#   6007 one expired light artifact                               -> skip
#   6003 a red test-scripts-HEAVY leg, green light legs           -> qualifies (exact names, not a prefix)
#   6006 all green                                                -> qualifies
# ci.yml merge_group: 7001 one light artifact stamped jobs=2.
python3 - "$FRM" <<'PYEOF'
import json, sys, zipfile
root = sys.argv[1]
N_LIGHT, N_HEAVY = 12, 3

def leg_zip(aid, k, stamp="\tjobs=1"):
    body = (f"__run_boundary_start__\t0\tbytes_tmp=1\tbytes_tmpdir=2{stamp}\n"
            f"mh-l{k}\t{1000 + k}\n"
            "__run_boundary_end__\t0\tbytes_tmp=1\tbytes_tmpdir=2\n")
    with zipfile.ZipFile(f"{root}/art-{aid}.zip", "w") as z:
        z.writestr("suite-timings.tsv", body)

def jobs(rid, light_bad=None, heavy_bad=None, page2_bad=False):
    js = [{"name": f"test-scripts ({k}/{N_LIGHT})", "status": "completed",
           "conclusion": "success"} for k in range(1, N_LIGHT + 1)]
    js += [{"name": f"test-scripts-heavy ({k}/{N_HEAVY})", "status": "completed",
            "conclusion": "success"} for k in range(1, N_HEAVY + 1)]
    js += [{"name": "test-infra", "status": "completed", "conclusion": "failure"},
           {"name": "report", "status": "completed", "conclusion": "success"}]
    if light_bad:
        js[4]["conclusion"] = light_bad
    if heavy_bad:
        js[N_LIGHT + 1]["conclusion"] = heavy_bad
    if page2_bad:
        bad = [j for j in js if j["name"] == f"test-scripts ({N_LIGHT}/{N_LIGHT})"][0]
        js.remove(bad)
        bad = dict(bad, conclusion="failure")
        fill = [{"name": f"filler-job-{i}", "status": "completed",
                 "conclusion": "success"} for i in range(100 - len(js))]
        p1 = js + fill
        json.dump({"total_count": 101, "jobs": p1}, open(f"{root}/jobs-{rid}-p1.json", "w"))
        json.dump({"total_count": 101, "jobs": [bad]}, open(f"{root}/jobs-{rid}-p2.json", "w"))
        return
    json.dump({"total_count": len(js), "jobs": js}, open(f"{root}/jobs-{rid}-p1.json", "w"))

def arts(rid, n_light=N_LIGHT, expire_one=False, w2_leg=None):
    a = []
    for k in range(n_light):
        aid = rid * 100 + k
        a.append({"id": aid, "name": f"suite-timings-scripts-{k}",
                  "expired": bool(expire_one and k == 3)})
        leg_zip(aid, k, stamp=("\tjobs=2" if k == w2_leg else "\tjobs=1"))
    for k in range(N_HEAVY):
        a.append({"id": rid * 100 + 50 + k, "name": f"suite-timings-scripts-heavy-{k}"})
    a.append({"id": rid * 100 + 90, "name": "monitor-leg-scripts-0"})
    json.dump({"total_count": len(a), "artifacts": a}, open(f"{root}/arts-{rid}.json", "w"))

for rid in (5001, 6003, 6006):
    jobs(rid, heavy_bad=("failure" if rid == 6003 else None)); arts(rid)
jobs(6001, light_bad="failure"); arts(6001)
jobs(6002, light_bad="cancelled"); arts(6002)
jobs(6004); arts(6004, n_light=N_LIGHT - 1)
jobs(6005, page2_bad=True); arts(6005)
jobs(6007); arts(6007, expire_one=True)
# monitor run 5002: qualifies, but one light leg is stamped jobs=2.
jobs(5002); arts(5002, w2_leg=4)
# ci.yml merge_group run 7001: one light artifact stamped jobs=2.
json.dump({"total_count": 1, "artifacts": [{"id": 700100, "name": "suite-timings-scripts-0"}]},
          open(f"{root}/arts-7001.json", "w"))
leg_zip(700100, 0, stamp="\tjobs=2")
with open(f"{root}/registered-mh.txt", "w") as f:
    f.write("".join(f"mh-l{k}\n" for k in range(N_LIGHT)))
PYEOF
MON_ARGV=$'--workflow main-health-monitor.yml\n--branch main\n--event workflow_dispatch\n--status completed'

# RM8 (mutation 8: select monitor runs by whole-run success) + RM9 (argv) +
# RM12 (RUN_MODE on the fetch path): a run whose test-infra job is red and
# whose scripts legs are green prices.
printf '%s\n' "$MON_ARGV" > "$FRM/expect_argv"
printf '5001\n' > "$FRM/run_ids"
if rm_mon m1 --workflow main-health-monitor.yml --runs 1 --write \
   && grep -qxF '# generated-from-runs=5001' "$FRM/m1-durations.tsv" \
   && grep -qF $'mh-l0\t1000\tmeasured' "$FRM/m1-durations.tsv"; then
  check pass "RM8: a monitor run with a red test-infra job and green scripts legs prices (whole-run conclusion ignored)"
else
  check fail "RM8: the red-test-infra monitor run did not price: $(tail -3 "$FRM/m1-err.txt"; grep STUB "$FRM/calls.log")"
fi
if grep -q '^run list' "$FRM/calls.log" && ! grep -q 'STUB-ARGV-MISMATCH' "$FRM/calls.log"; then
  check pass "RM9: the monitor run-list argv carries --workflow main-health-monitor.yml --branch main --event workflow_dispatch --status completed"
else
  check fail "RM9: monitor run-list argv wrong: $(grep -E '^run list|STUB' "$FRM/calls.log")"
fi
if grep -qxF 'RUN_MODE light jobs=1 source=main-health-monitor.yml files=12' "$FRM/m1-err.txt" \
   && ! grep -q '^RUN_MODE' "$FRM/m1-out.txt"; then
  check pass "RM12: the fetch path prints RUN_MODE light jobs=1 source=main-health-monitor.yml files=12 on stderr"
else
  check fail "RM12: fetch-path RUN_MODE missing/wrong: $(grep RUN_MODE "$FRM/m1-out.txt" "$FRM/m1-err.txt")"
fi

# RM11 (mutation 11: qualify every completed monitor run) — the must-skip set.
printf '6001\n6002\n6004\n6005\n6007\n6003\n6006\n' > "$FRM/run_ids"
if rm_mon m2 --workflow main-health-monitor.yml --runs 2 --write \
   && grep -qxF '# generated-from-runs=6003,6006' "$FRM/m2-durations.tsv"; then
  check pass "RM11: red/cancelled light leg, 11/12 artifacts, page-2 red leg and expired artifact skipped; red-heavy-only run qualifies (6003,6006)"
else
  check fail "RM11: monitor qualification wrong: $(grep generated-from-runs "$FRM/m2-durations.tsv" 2>/dev/null; tail -4 "$FRM/m2-err.txt")"
fi
if grep -qE 'runs/6005/jobs\?.*&page=2$' "$FRM/calls.log"; then
  check pass "RM11: the jobs API was paginated (page 2 of run 6005 fetched)"
else
  check fail "RM11: no page=2 jobs call for run 6005 — the jobs listing truncated at page 1"
fi
if ! grep -qE '/artifacts/600(1|2|4|5|7)[0-9]{2}/zip' "$FRM/calls.log"; then
  check pass "RM11: no artifact of a non-qualifying run was downloaded (qualification is list-only)"
else
  check fail "RM11: a non-qualifying run's artifact was downloaded: $(grep -E '/artifacts/600(1|2|4|5|7)' "$FRM/calls.log" | head -3)"
fi

# RM4 (mutation 4: refuse only in fetch_timings_from_dir) — a jobs=2 artifact
# served by gh refuses on BOTH fetch branches of main(): --runs and --run.
printf -- '--workflow ci.yml\n--event merge_group\n--status success\n' > "$FRM/expect_argv"
printf '7001\n' > "$FRM/run_ids"
for _rm_mode in runs run; do
  if [[ "$_rm_mode" == runs ]]; then _rm_args=(--runs 1); else _rm_args=(--run 7001); fi
  printf 'SENTINEL\n' > "$FRM/f-$_rm_mode-durations.tsv"
  if rm_mon "f-$_rm_mode" "${_rm_args[@]}" --write; then
    check fail "RM4: --$_rm_mode --write priced a gh-fetched jobs=2 artifact"
  elif grep -q "^$REFUSE_PREFIX" "$FRM/f-$_rm_mode-err.txt" \
       && grep -qF 'run 7001' "$FRM/f-$_rm_mode-err.txt" \
       && grep -qF 'jobs=2' "$FRM/f-$_rm_mode-err.txt" \
       && grep -qF -- '--workflow main-health-monitor.yml' "$FRM/f-$_rm_mode-err.txt" \
       && grep -qF "$RUNBOOK_NAME" "$FRM/f-$_rm_mode-err.txt" \
       && [[ ! -e "$FRM/f-$_rm_mode-manifest.tsv" ]] \
       && [[ "$(cat "$FRM/f-$_rm_mode-durations.tsv")" == SENTINEL ]]; then
    check pass "RM4: --$_rm_mode --write refuses a gh-fetched jobs=2 window (run id, jobs=2, fetch remedy, runbook)"
  else
    check fail "RM4: --$_rm_mode refusal missing or not actionable: $(cat "$FRM/f-$_rm_mode-err.txt")"
  fi
done
# RM-R3: --run 7001 — --run wins over --workflow, so the rerun must DROP --run
# (adding --workflow alone would re-fetch run 7001 and loop).
_rm_rr="$(grep '^rerun: ' "$FRM/f-run-err.txt" || true)"
if grep -qF 'run(s) 7001 are not serial, and --run wins over --workflow' "$FRM/f-run-err.txt" \
   && [[ "$_rm_rr" != *"--run "* && "$_rm_rr" == *" --workflow main-health-monitor.yml"* \
         && "$_rm_rr" == *" --write"* ]]; then
  check pass "RM-R3: --run refusal names run 7001 and the rerun drops --run for --workflow main-health-monitor.yml"
else
  check fail "RM-R3: --run remedy loops or is not a command: (rerun line: ${_rm_rr:-<absent>}) $(cat "$FRM/f-run-err.txt")"
fi
# RM-R4: ci.yml --runs — the rerun keeps --runs 1 and points at the monitor.
_rm_rr="$(grep '^rerun: ' "$FRM/f-runs-err.txt" || true)"
if grep -qF 'the ci.yml window is not serial' "$FRM/f-runs-err.txt" \
   && [[ "$_rm_rr" == *" --runs 1 "* && "$_rm_rr" == *" --workflow main-health-monitor.yml"* ]]; then
  check pass "RM-R4: ci.yml --runs refusal reruns with --runs 1 --workflow main-health-monitor.yml"
else
  check fail "RM-R4: ci.yml --runs remedy/rerun wrong: (rerun line: ${_rm_rr:-<absent>}) $(cat "$FRM/f-runs-err.txt")"
fi
# RM-R5: the monitor window itself non-serial — no flag fix: the remedy says so,
# gives the exact dispatch command, and the rerun is the same argv.
printf '%s\n' "$MON_ARGV" > "$FRM/expect_argv"
printf '5002\n' > "$FRM/run_ids"
printf 'SENTINEL\n' > "$FRM/mb-durations.tsv"
if rm_mon mb --workflow main-health-monitor.yml --runs 1 --write; then
  check fail "RM-R5: a non-serial monitor window was priced"
else
  _rm_rr="$(grep '^rerun (once a fresh serial run completes): ' "$FRM/mb-err.txt" || true)"
  if grep -q "^$REFUSE_PREFIX" "$FRM/mb-err.txt" && grep -qF 'run 5002' "$FRM/mb-err.txt" \
     && grep -qF 'no flag fixes this' "$FRM/mb-err.txt" \
     && grep -qxF 'trigger: gh workflow run main-health-monitor.yml --ref main -f dry_run=true' "$FRM/mb-err.txt" \
     && [[ "$_rm_rr" == *" --workflow main-health-monitor.yml --runs 1 --write"* ]] \
     && [[ "$(cat "$FRM/mb-durations.tsv")" == SENTINEL && ! -e "$FRM/mb-manifest.tsv" ]]; then
    check pass "RM-R5: a non-serial monitor window refuses with no flag remedy, the dispatch command and an unchanged rerun"
  else
    check fail "RM-R5: monitor-source remedy wrong: (rerun line: ${_rm_rr:-<absent>}) $(cat "$FRM/mb-err.txt")"
  fi
fi

# RM-PIN: qualifying_runs(after=) — the pinned, never-sliding window (#14545, CTO ruling P1).
# Synthesized runs (list-only: no zips). Green = every light leg success + 12/12 artifacts.
#   8999 9000 9002-9005 9011 9012 green   9001 a red light leg
#   9006 green legs, 11/12 artifacts listed (expired artifacts vanish from the listing)
#   9007 green legs named (k/11), 11 artifacts (the matrix was resized since)
#   9008 docs-only: a bare skipped `test-scripts` job plus test-scripts-heavy (k/3)
pin_fixture() {
  assert_fixture_dir "$FRM"
  python3 - "$FRM" <<'PYEOF'
import json, sys
root = sys.argv[1]
def run(rid, legs=12, arts=12, red=False, docs=False):
    js = [{"name": f"test-scripts-heavy ({k}/3)", "status": "completed",
           "conclusion": "success"} for k in range(1, 4)]
    if docs:
        js.append({"name": "test-scripts", "status": "completed", "conclusion": "skipped"})
    else:
        js += [{"name": f"test-scripts ({k}/{legs})", "status": "completed",
                "conclusion": "failure" if red and k == 5 else "success"}
               for k in range(1, legs + 1)]
    json.dump({"total_count": len(js), "jobs": js}, open(f"{root}/jobs-{rid}-p1.json", "w"))
    a = [{"id": rid * 100 + k, "name": f"suite-timings-scripts-{k}"} for k in range(arts)]
    json.dump({"total_count": len(a), "artifacts": a}, open(f"{root}/arts-{rid}.json", "w"))
for rid in (8999, 9000, 9002, 9003, 9004, 9005, 9011, 9012):
    run(rid)
run(9001, red=True)
run(9006, arts=11)
run(9007, legs=11, arts=11)
run(9008, arts=0, docs=True)
PYEOF
}
# pin_list <id[:status[:conclusion]]>... — the pinned run list, tab-separated as gh's
# @tsv prints it (an uncompleted run ends in an EMPTY conclusion field).
pin_list() {
  local r id st co
  assert_fixture_dir "$FRM"
  for r in "$@"; do
    IFS=: read -r id st co <<< "$r"
    st="${st:-completed}"
    [[ "$st" == completed ]] && co="${co:-success}"
    printf '%s\t%s\t%s\n' "$id" "$st" "$co"
  done > "$FRM/run_ids"
}
# pin_row <label> <workflow> <n> <after|None> <ERE the one result line must fully match>
# The result line is `IDS <csv>` or `LOST <PinnedWindowError text>`.
pin_row() {
  local label=$1 wf=$2 n=$3 after=$4 want=$5
  assert_fixture_dir "$FRM"
  : > "$FRM/calls.log"
  printf -- '--workflow %s\n' "$wf" > "$FRM/expect_argv"
  FIXTURE_DIR="$FRM" PATH="$FRM/bin:$PATH" python3 -I -B - "$GEN" "$wf" "$n" "$after" \
    > "$FRM/pin-out.txt" 2> "$FRM/pin-err.txt" <<'PYEOF' || true
import importlib.util, sys
spec = importlib.util.spec_from_file_location("regen_pin", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
wf, n, after = sys.argv[2], int(sys.argv[3]), sys.argv[4]
kw = {} if after == "None" else {"after": int(after)}
try:
    print("IDS " + ",".join(map(str, m.qualifying_runs(wf, "light", n, **kw))))
except getattr(m, "PinnedWindowError", ()) as e:
    print(f"LOST {e}")
PYEOF
  cases=$((cases + 1))
  if grep -qxE -- "$want" "$FRM/pin-out.txt" && ! grep -q '^STUB-' "$FRM/calls.log"; then
    pass "RM-PIN: $label"
  else
    fail "RM-PIN: $label — got '$(cat "$FRM/pin-out.txt")', want '$want': $(tail -2 "$FRM/pin-err.txt" | tr '\n' '|') $(grep '^STUB-' "$FRM/calls.log" | head -2)"
  fi
}
# pin_argv <label> <exact run-list argv> — the whole line, not fragments of it.
pin_argv() {
  cases=$((cases + 1))
  if grep -qxF -- "$2" "$FRM/calls.log"; then pass "RM-PIN: $1"
  else fail "RM-PIN: $1 — run list was: $(grep '^run list' "$FRM/calls.log")"; fi
}
MONW=main-health-monitor.yml
pin_fixture
# after=None: byte-for-byte the query regen's pricing path issued before after= existed.
assert_fixture_dir "$FRM"
printf '9005\n9004\n9003\n' > "$FRM/run_ids"
pin_row "after=None (monitor) returns the newest N" "$MONW" 2 None 'IDS 9005,9004'
pin_argv "after=None (monitor) issues the unchanged argv" \
  'run list --workflow main-health-monitor.yml --branch main --event workflow_dispatch --status completed -L 20 --json databaseId --jq .[].databaseId'
pin_row "after=None (ci.yml) returns the newest N" ci.yml 2 None 'IDS 9005,9004'
pin_argv "after=None (ci.yml) issues the unchanged argv" \
  'run list --workflow ci.yml --event merge_group --status success -L 20 --json databaseId --jq .[].databaseId'
printf '9007\n9006\n9003\n' > "$FRM/run_ids"
pin_row "after=None still SKIPS a resized run and a run short of artifacts" "$MONW" 2 None 'IDS 9003'
pin_list 9005 9004 9003 9002 9001 9000 8999
pin_row "after=X ignores ids at or below X, skips a red leg, returns the oldest N newest first" \
  "$MONW" 2 9000 'IDS 9003,9002'
pin_list 9005 9004 9003 9002:completed:failure 9000
pin_row "after=X keeps a failed-conclusion monitor run" "$MONW" 2 9000 'IDS 9003,9002'
pin_row "after=X skips a failed-conclusion ci.yml run" ci.yml 2 9000 'IDS 9004,9003'
pin_list 9005 9004 9003 9006 9002
pin_row "the walk stops at the Nth qualifying run: a later run short of artifacts is never examined" \
  "$MONW" 2 9000 'IDS 9003,9002'
# Each unusable run below has N qualifying runs AFTER it, so skipping it would fill the window.
pin_list 9012 9011 9006
pin_row "green legs with an artifact gone from the listing lose the window, naming run and count" \
  "$MONW" 2 9000 'LOST .*9006.*11/12.*'
pin_list 9005 9004 9003:in_progress 9002
pin_row "an in-progress run stops the walk: a short window, never a later run" "$MONW" 2 9000 'IDS 9002'
pin_list 9012 9011 9007
pin_row "a run whose legs are (k/11) loses the window, naming run and both counts" \
  "$MONW" 2 9000 'LOST .*9007.*11.*12.*'
pin_list 9012 9011 9008
pin_row "a docs-only run (bare test-scripts, heavy (k/3)) is skipped, not read as resized" \
  "$MONW" 2 9000 'IDS 9012,9011'
pin_list 9012 9011 9007:completed:failure
pin_row "a failed ci.yml run with (k/11) legs is only skipped" ci.yml 2 9000 'IDS 9012,9011'
pin_list 9003 9002 9002
pin_row "an id listed twice counts once" "$MONW" 3 9000 'IDS 9003,9002'
mapfile -t _pin_ids < <(seq 9500 -1 9001)
pin_list "${_pin_ids[@]}"
pin_row "500 rows all above X: the list was cut off before the cutoff" "$MONW" 2 9000 'LOST .*500.*9000.*'
mapfile -t _pin_ids < <(seq 9499 -1 9000)
pin_list "${_pin_ids[@]}"
pin_row "500 rows whose last id is X reach the cutoff" "$MONW" 2 9000 'IDS 9003,9002'
assert_fixture_dir "$FRM"
printf -- '--no-run-list-expected\n' > "$FRM/expect_argv"

# Importable seam: the precondition probe (Guard 3) imports regen via
# importlib — the import must have no side effects and expose the one
# qualification function and drift_violations.
if python3 - "$GEN" > "$FRM/imp-out.txt" 2> "$FRM/imp-err.txt" <<'PYEOF'
import importlib.util, sys
sys.dont_write_bytecode = True  # never drop a __pycache__ into scripts/
spec = importlib.util.spec_from_file_location("regen_under_test", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
assert callable(getattr(m, "qualifying_runs", None)), "qualifying_runs missing"
assert callable(getattr(m, "drift_violations", None)), "drift_violations missing"
PYEOF
then
  if [[ ! -s "$FRM/imp-out.txt" && ! -s "$FRM/imp-err.txt" ]]; then
    check pass "RM: regen imports via importlib silently and exposes qualifying_runs + drift_violations"
  else
    check fail "RM: importing regen printed output (side effect): $(cat "$FRM/imp-out.txt" "$FRM/imp-err.txt")"
  fi
else
  check fail "RM: importlib seam broken: $(cat "$FRM/imp-err.txt")"
fi

# Workflow parity (real files): the monitor uploads timings under regen's own
# artifact patterns, sets TEST_TIMING_LOG on both scripts runner steps, pins
# ci.yml's upload-artifact SHA, matches ci.yml's leg counts, and stays serial
# (no SOLEUR_TEST_JOBS) — the committed regression check for the serial source.
MON_YML="$REPO_ROOT/.github/workflows/main-health-monitor.yml"
if python3 - "$GEN" "$CI_YML" "$MON_YML" > "$FRM/par-out.txt" 2>&1 <<'PYEOF'
import importlib.util, re, sys
sys.dont_write_bytecode = True  # never drop a __pycache__ into scripts/
gen, ci, mon = sys.argv[1:4]
spec = importlib.util.spec_from_file_location("regen_parity", gen)
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
probs = []
ci_t, mon_t = open(ci, encoding="utf-8").read(), open(mon, encoding="utf-8").read()

def block(txt, job):
    mm = re.search(r"^  %s:\n((?: {4}.*\n| *\n)*)" % re.escape(job), txt, re.M)
    return mm.group(1) if mm else ""

def steps(blk):
    return re.split(r"\n(?=      - )", blk)

def timing_upload(blk, name):
    return [s for s in steps(blk) if re.search(r"^\s+name: %s$" % re.escape(name), s, re.M)]

def sha_of(step):
    mm = re.search(r"uses: actions/upload-artifact@([0-9a-f]{40})", step)
    return mm.group(1) if mm else None

for job, name, pat in (
        ("test-scripts", "suite-timings-scripts-${{ strategy.job-index }}", m.LIGHT_ARTIFACT),
        ("test-scripts-heavy", "suite-timings-scripts-heavy-${{ strategy.job-index }}", m.HEAVY_ARTIFACT)):
    mb, cb = block(mon_t, job), block(ci_t, job)
    if not mb:
        probs.append(f"monitor job {job} not found"); continue
    ups = timing_upload(mb, name)
    if len(ups) != 1:
        probs.append(f"monitor {job}: expected 1 upload named {name}, found {len(ups)}"); continue
    up = ups[0]
    if not pat.match(name.replace("${{ strategy.job-index }}", "0")):
        probs.append(f"{name} does not match regen's {pat.pattern}")
    for want in ("if: always()", "path: ${{ runner.temp }}/suite-timings.tsv",
                 "if-no-files-found: warn", "retention-days: 14"):
        if want not in up:
            probs.append(f"monitor {job} upload lacks {want!r}")
    ci_ups = timing_upload(cb, name)
    if not ci_ups or sha_of(up) is None or sha_of(up) != sha_of(ci_ups[0]):
        probs.append(f"monitor {job} upload-artifact SHA {sha_of(up)} != ci.yml's "
                     f"{sha_of(ci_ups[0]) if ci_ups else None}")
    runner = [s for s in steps(mb) if "bash scripts/test-all.sh" in s]
    if len(runner) != 1 or "TEST_TIMING_LOG: ${{ runner.temp }}/suite-timings.tsv" not in runner[0]:
        probs.append(f"monitor {job}: runner step does not set TEST_TIMING_LOG")
    if m.read_ci_leg_count(job, mon) != m.read_ci_leg_count(job, ci):
        probs.append(f"{job}: monitor legs {m.read_ci_leg_count(job, mon)} != "
                     f"ci.yml legs {m.read_ci_leg_count(job, ci)}")
code = [l for l in mon_t.splitlines() if not l.lstrip().startswith("#")]
if any("SOLEUR_TEST_JOBS" in l for l in code):
    probs.append("monitor sets SOLEUR_TEST_JOBS — the serial price source must stay serial")
print("\n".join(probs) if probs else "ok")
sys.exit(1 if probs else 0)
PYEOF
then
  check pass "RM-parity: monitor timing uploads match regen's patterns, ci.yml's SHA and leg counts; TEST_TIMING_LOG set; no SOLEUR_TEST_JOBS"
else
  check fail "RM-parity: $(cat "$FRM/par-out.txt")"
fi

# --- Accounting conservation (ADR-193) -----------------------------------------------------
# Ordered BEFORE the floor — a neutered helper deflates the verdict counters, and this
# reports "a verdict was discarded" rather than the misleading "rows were deleted".
# Reported directly, never through fail(). The literal `[FATAL] accounting` is
# load-bearing: guard-vacuity-floor's ARM 10 builds its population by grepping it.
if [[ $((PASS + FAIL)) -ne "$cases" ]]; then
  printf '[FATAL] accounting: PASS+FAIL=%d but cases=%d — a verdict was counted or discarded without its pair.\n' "$((PASS + FAIL))" "$cases" >&2
  exit 1
fi

# --- ASSERTION FLOOR (ADR-193) -------------------------------------------------------------
# printf + exit, NEVER through fail(). MIN_CASES sits on the line directly above its
# `if` so guard-vacuity-floor's backward slice-widening binds it.
MIN_CASES=254
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity floor: only %d check(s) ran, expected >= %d. The suite did not run to completion.\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi

echo ""
echo "regenerate-shard-manifest.test.sh: $cases checks, $PASS passed, $FAIL failed"
if (( FAIL > 0 )); then
  printf 'VERDICT: %d of %d checks FAILED — this suite is RED.\n' "$FAIL" "$cases" >&2
  exit 1
fi
echo "All tests passed"
