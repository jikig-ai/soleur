#!/usr/bin/env bash
#
# Guard 1 (#7902) — SHARD TOTALITY.
#
# PROPERTY. Every suite registered for the scripts group is assigned to EXACTLY ONE matrix leg,
# so the union of the legs' assigned sets equals the full registration set with no gaps and no
# duplicates.
#
# WHY THIS IS THE HIGHEST-PRIORITY DELIVERABLE OF ITS PR. Sharding `test-scripts` makes the
# required `test` check green off the declared matrix legs (Guard 1b below covers the
# `test-scripts-heavy` matrix under the identical contract). If the partition drops a
# registration, that check reports green while running a strict subset — a regression
# reaching production behind a green pipeline. That is strictly WORSE than the blocked
# deploy #7902 is about, so the partition is made total BY CONSTRUCTION (round-robin at
# the run_suite/skip_suite chokepoint) and asserted here on top.
#
# THE REFERENCE SET IS DERIVED INDEPENDENTLY OF THE PARTITION, and that is the whole design.
# Deriving it by invoking the partition with K=1 would make the union comparison true by
# construction for any partition that is a function of the enumeration: the guard would degrade
# into a checksum, green on exactly the dropped-suite case it exists to catch. It is derived
# instead by STATIC extraction of run_suite/skip_suite registrations inside the runner's own
# `if want_scripts` regions, plus `--print-suite-globs` expansion — mirroring the extractor
# scripts/lint-orphan-test-suites.sh already implements. Mutation row 6 pins that.
#
# RELATIONSHIP TO lint-orphan-test-suites.sh: that lint proves a suite is REGISTERED WITH SOME
# RUNNER. This proves a REGISTERED suite is ASSIGNED TO EXACTLY ONE LEG. Adjacent; neither
# subsumes the other.
#
# ASSIGNED, NEVER EXECUTED. ADR-181 relevance gating means executed ⊊ registered even in an
# unsharded run, so an executed-set comparison would red on nearly every commit. The enumerate
# mode reports what each leg was ASSIGNED.
#
# NO RECURSION. Every child invocation here is `--enumerate`, which returns from run_suite
# before executing anything and takes no advisory lock. This suite is itself glob-discovered
# into the scripts group, so an executing child would be unbounded recursion — the failure
# lint-orphan-test-suites.sh documents at length.
#
# set -u, NOT set -e: accumulate-then-exit, the convention this repo's .test.sh files use.
set -uo pipefail

# A self-invoked .test.sh builds sandboxes in TMPDIR, and /tmp on this machine class is a
# ~4 GiB tmpfs shared by parallel worktrees. test-all.sh and run-registered-suites.sh both
# default this; a DIRECT invocation (the inner loop while editing this file) does not.
export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
RUNNER="$REPO_ROOT/scripts/test-all.sh"
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"
MONITOR_YML="$REPO_ROOT/.github/workflows/main-health-monitor.yml"

PASS=0
FAIL=0
pass() { PASS=$(( PASS + 1 )); echo "  PASS: $1"; }
fail() { FAIL=$(( FAIL + 1 )); echo "  FAIL: $1"; }

WORK="$(mktemp -d -t shard-totality.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT

echo "=== Guard 1: scripts-group shard totality (#7902) ==="

# --- INSTRUMENT SELF-TEST -------------------------------------------------------------------
#
# Drive both accounting helpers once each and refuse to continue unless BOTH counters moved.
# A suite whose only gate is a failure counter can have that counter neutered, and every row
# then reports green having asserted nothing (ADR-193). This runs FIRST, upstream of every
# assertion, and its own effect is subtracted before the real rows begin.
_p0=$PASS; _f0=$FAIL
pass "instrument self-test (this row is expected)"
fail "instrument self-test (this row is expected — it is subtracted below)"
if (( PASS != _p0 + 1 || FAIL != _f0 + 1 )); then
  echo "FATAL: instrument self-test did not move both counters — assertions here prove nothing." >&2
  exit 2
fi
PASS=$_p0
FAIL=$_f0
echo "  (instrument self-test OK — both counters move; counters reset)"

# --- Preconditions --------------------------------------------------------------------------
for f in "$RUNNER" "$CI_YML" "$MONITOR_YML"; do
  if [[ ! -f "$f" ]]; then
    echo "FATAL: required file missing: $f" >&2
    exit 2
  fi
done

# --- Helper: enumerate one leg --------------------------------------------------------------
#
# TEST_GROUP is pinned explicitly rather than inherited: the runner resolves
# `TEST_GROUP="${TEST_GROUP:-${1:-all}}"`, so an inherited TEST_GROUP=all would silently widen
# the child past the group under test while the positional argument said `scripts`.
enumerate_leg() {
  local spec="$1" out="$2" group="${3:-scripts}"
  env SCRIPTS_SHARD="$spec" TEST_GROUP="$group" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$RUNNER" --enumerate "$group" 2>/dev/null \
    | grep '^SUITE_REGISTRATION' | cut -f2 > "$out"
  # The runner's own status comes first. A refused leg prints no registration, so under pipefail
  # grep's 1 would replace the refusal's 2, and a refusal would look the same as an empty listing.
  local _ps=("${PIPESTATUS[@]}") _st
  for _st in "${_ps[@]}"; do (( _st == 0 )) || return "$_st"; done
}

# --- The totality comparison, as a FUNCTION so it can be positive-controlled ------------------
#
# Extracted deliberately. Written inline as `if diff -q ...; then pass; else fail; fi`, the
# assertion is neuterable by a ONE-TOKEN edit (`if true; then`) that leaves the row count
# unchanged — so neither the assertion floor nor any sibling row notices, and the guard reports
# a clean totality over a comparison that never ran. MEASURED: that exact mutation survived
# this battery's first run.
#
# As a function it has a positive control below: the same comparison is fed two sets that are
# KNOWN to differ and must report the difference. Neutering the body to satisfy the real row
# then fails the control.
totality_holds() {
  diff -q "$1" "$2" >/dev/null 2>&1
}

# --- The INDEPENDENT reference set ----------------------------------------------------------
#
# PARALLEL CHILDREN. The two derivations below are independent, and every enumerate
# child in this file is independent of every other — each is backgrounded and its
# per-pid rc is captured by `wait`, then verdicts are evaluated serially in declared
# order so PASS/FAIL output stays deterministic. Enumerate children take no advisory
# lock (test-all.sh's _ENUMERATE exemption), so concurrency is safe by design. Fan-out
# is bounded per batch: no batch exceeds ~10 concurrent children.
#
# (b) Glob expansion child — launched FIRST so it overlaps (a). Cleared of TEST_GROUP
#     and SCRIPTS_SHARD for the reasons lint-orphan-test-suites.sh documents.
env -u TEST_GROUP -u SCRIPTS_SHARD SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --print-suite-globs > "$WORK/globs" 2>/dev/null &
_globs_pid=$!

# (a) Static extraction, scoped to the runner's column-0 `if want_scripts; then` .. `fi`
#     regions so registrations belonging to the webplat/bun/infra groups are excluded.
#     Labels containing `$` are skipped: those are the glob loop's `run_suite "$f"`, whose
#     members arrive via (b).
awk '
  /^if want_scripts; then$/ { inb=1; next }
  inb && /^fi$/             { inb=0; next }
  inb && /^[[:space:]]*(run_suite|skip_suite) "/ {
    line=$0
    sub(/^[[:space:]]*(run_suite|skip_suite) "/, "", line)
    idx=index(line, "\"")
    if (idx > 0) { lbl=substr(line, 1, idx-1); if (lbl !~ /\$/) print lbl }
  }
' "$RUNNER" | sort -u > "$WORK/ref_static"

globs_rc=0; wait "$_globs_pid" || globs_rc=$?
: > "$WORK/ref_glob"
if (( globs_rc == 0 )); then
  while IFS= read -r g; do
    [[ -n "$g" ]] || continue
    # shellcheck disable=SC2086
    for f in $( cd "$REPO_ROOT" && eval echo $g ); do
      [[ -e "$REPO_ROOT/$f" ]] && echo "$f" >> "$WORK/ref_glob"
    done
  done < "$WORK/globs"
fi
sort -u "$WORK/ref_glob" -o "$WORK/ref_glob"

# Glob members the loop special-cases (`[[ "$f" == "…" ]]` inside the loop) register
# as literal arm labels instead of `run_suite "$f"` — their coverage already lands
# in ref_static, so keeping the file path here would double-count it as unassigned
# (the shape #11562's replay split used, retired with S4). Subtract them.
grep -oE '"\$f" == "[^"]+"' "$RUNNER" | sed 's/.*== "//; s/"$//' | sort -u > "$WORK/glob_special"
comm -23 "$WORK/ref_glob" "$WORK/glob_special" > "$WORK/ref_glob.f" && mv "$WORK/ref_glob.f" "$WORK/ref_glob"

cat "$WORK/ref_static" "$WORK/ref_glob" | sort -u > "$WORK/reference"
REF_N=$(wc -l < "$WORK/reference" | tr -d ' ')

# ROW: the reference itself must be non-empty. A guard reporting "0 checked" and exiting 0 is
# vacuous, and both halves of the derivation can fail independently (a renamed want_scripts
# gate; a --print-suite-globs that stopped answering). Mutation row 2.
if (( REF_N >= 100 )); then
  pass "reference set derived independently: $REF_N registrations ($(wc -l < "$WORK/ref_static" | tr -d ' ') static + $(wc -l < "$WORK/ref_glob" | tr -d ' ') glob, deduped)"
else
  fail "reference set is implausibly small ($REF_N) — the static extraction or the glob expansion returned nothing, so every comparison below would be vacuous"
fi

# --- The matrix leg list, read from ci.yml ---------------------------------------------------
#
# Read as VALUES, not as a count. Mutation row 5 is a matrix listing one leg short of
# ["1/N".."N/N"] — N-1 legs whose values still say /N — where leg N's suites run nowhere and
# all surviving legs are green. A count-based read cannot see that; the value list can.
awk '
  /^  test-scripts:$/ { inj=1; next }
  inj && /^  [a-z0-9_-]+:$/ { inj=0 }
  inj && /shard:/ {
    line=$0
    while (match(line, /"[0-9]+\/[0-9]+"/)) {
      print substr(line, RSTART+1, RLENGTH-2)
      line = substr(line, RSTART+RLENGTH)
    }
  }
' "$CI_YML" > "$WORK/legs"
LEGS_N=$(wc -l < "$WORK/legs" | tr -d ' ')

if (( LEGS_N >= 1 )); then
  pass "ci.yml declares $LEGS_N test-scripts matrix leg(s): $(tr '\n' ' ' < "$WORK/legs")"
else
  fail "ci.yml's test-scripts job declares no strategy.matrix.shard values — the sharded contract this guard exists for is not wired, so no union can be checked"
fi

if (( LEGS_N >= 1 )); then
  # ROW: the matrix VALUES must actually be WIRED to the runner (#7902 review, P1).
  #
  # Every other row here reads ci.yml's `strategy.matrix.shard` literals. That is a claim about what
  # the matrix DECLARES, and says nothing about what the leg RECEIVES. The wire is one line —
  # `SCRIPTS_SHARD: ${{ matrix.shard }}` — and replacing it with a literal (`SCRIPTS_SHARD: "1/3"`)
  # leaves every declared value untouched: measured, all 15 rows stayed green while all three legs
  # ran leg 1's registrations and 250 of 376 ran NOWHERE, behind a green required `test`. That is
  # verbatim the catastrophe this file's header says it prevents.
  #
  # The extractor above cannot see it either: its awk matches lowercase /shard:/, and the binding
  # reads SCRIPTS_SHARD: — a near-miss anchor collision. So this row greps the job block directly,
  # anchored on the interpolation rather than the key, because only the interpolation carries the
  # per-leg value.
  _wire=$(awk '
    /^  test-scripts:$/ { inj=1; next }
    inj && /^  [A-Za-z0-9_-]+:$/ { exit }
    inj { print }
  ' "$CI_YML" | grep -cE '^[[:space:]]*SCRIPTS_SHARD:[[:space:]]*\$\{\{[[:space:]]*matrix\.shard[[:space:]]*\}\}[[:space:]]*$' || true)
  if [[ "$_wire" == "1" ]]; then
    pass "the matrix is WIRED: test-scripts binds SCRIPTS_SHARD to \${{ matrix.shard }} exactly once"
  else
    fail "the matrix->env wire is missing or not an interpolation ($_wire matches). A literal or absent SCRIPTS_SHARD makes every leg run the same (or the full) set while all leg values stay declared and every other row here stays green."
  fi

  # ROW: every declared leg must resolve to a distinct k, and all must share one N.
  # This is what detects a leg that lost its env or a hand-edited duplicate.
  declare -a _ks=() _ns=()
  while IFS= read -r spec; do
    _ks+=( "${spec%%/*}" )
    _ns+=( "${spec##*/}" )
  done < "$WORK/legs"
  _distinct_k=$(printf '%s\n' "${_ks[@]}" | sort -u | wc -l | tr -d ' ')
  _distinct_n=$(printf '%s\n' "${_ns[@]}" | sort -u | wc -l | tr -d ' ')
  if (( _distinct_k == LEGS_N && _distinct_n == 1 && ${_ns[0]} == LEGS_N )); then
    pass "the $LEGS_N legs carry $LEGS_N distinct k values over a single N=${_ns[0]}"
  else
    fail "leg specs are inconsistent: $_distinct_k distinct k over $_distinct_n distinct N (values: $(tr '\n' ' ' < "$WORK/legs")). A leg count that disagrees with N leaves the missing residue class assigned to no leg while every declared leg reports green."
  fi

  # --- The union ----------------------------------------------------------------------------
  # Fan out one child per declared leg (this batch is the matrix leg count itself —
  # bounded by ci.yml, ~a dozen at most), then collect rc per-pid and evaluate in order.
  declare -a _leg_pids=()
  _leg_i=0
  while IFS= read -r spec; do
    _leg_i=$(( _leg_i + 1 ))
    # `< /dev/null`: the child inherits this loop's stdin (the legs file) — pin it so
    # nothing in the enumerate path can ever consume the remaining leg specs.
    enumerate_leg "$spec" "$WORK/leg_$_leg_i" < /dev/null &
    _leg_pids[$(( _leg_i - 1 ))]=$!
  done < "$WORK/legs"

  : > "$WORK/union"
  _leg_i=0
  while IFS= read -r spec; do
    _leg_i=$(( _leg_i + 1 ))
    _rc=0; wait "${_leg_pids[$(( _leg_i - 1 ))]}" || _rc=$?
    if (( _rc != 0 )); then
      fail "leg $spec enumerate child exited $_rc — a dead child OR a leg the runner refused (zero-assignment) cannot prove its assigned set, so its green would mean nothing"
    else
      # pipefail: rc==0 means grep matched, so the output file is provably non-empty.
      _n=$(wc -l < "$WORK/leg_$_leg_i" | tr -d ' ')
      pass "leg $spec enumerated $_n assigned registration(s)"
    fi
    cat "$WORK/leg_$_leg_i" >> "$WORK/union"
  done < "$WORK/legs"

  UNION_N=$(wc -l < "$WORK/union" | tr -d ' ')
  UNION_U=$(sort -u "$WORK/union" | wc -l | tr -d ' ')

  # ROW: no duplicates — union correct but MULTISET wrong (two legs claiming one label).
  # Mutation rows 4 and 7 both land here: filtering run_suite but not skip_suite makes every
  # leg emit the skip_suite registrations, so they appear N times.
  if (( UNION_N == UNION_U )); then
    pass "no registration is assigned to more than one leg ($UNION_N assignments, $UNION_U distinct)"
  else
    _dupes=$(sort "$WORK/union" | uniq -d | head -5 | tr '\n' ' ')
    fail "$(( UNION_N - UNION_U )) duplicate assignment(s): a registration claimed by two legs runs twice and its cost is paid twice; first few: $_dupes"
  fi

  # ROW: totality — the union equals the independently derived reference, exactly.
  sort -u "$WORK/union" > "$WORK/union_sorted"
  if totality_holds "$WORK/reference" "$WORK/union_sorted"; then
    pass "TOTALITY: the union of all legs equals the independently derived reference set ($REF_N registrations)"
  else
    _missing=$(comm -23 "$WORK/reference" "$WORK/union_sorted" | head -10 | tr '\n' ' ')
    _extra=$(comm -13 "$WORK/reference" "$WORK/union_sorted" | head -10 | tr '\n' ' ')
    fail "TOTALITY VIOLATED. Assigned to NO leg (these run nowhere while the required 'test' check reports green): ${_missing:-none}. Assigned but absent from the reference (the reference derivation is stale or the partition invented a label): ${_extra:-none}."
  fi
fi

# --- POSITIVE CONTROL on the totality comparison ---------------------------------------------
#
# Feed the SAME comparison two sets that differ by exactly one registration — the smallest
# discrepancy it must catch, and the shape of a suite that silently stops running — and require
# it to report the difference. Without this row, `totality_holds` can be neutered to always
# succeed and every totality claim above becomes decorative while the suite stays green.
if [[ -s "$WORK/reference" ]]; then
  head -n -1 "$WORK/reference" > "$WORK/control_dropped_one"
  if totality_holds "$WORK/reference" "$WORK/control_dropped_one"; then
    fail "POSITIVE CONTROL: the totality comparison reports two sets differing by one registration as IDENTICAL. It is neutered, so every totality verdict above is decorative."
  else
    pass "positive control: the totality comparison detects a single dropped registration"
  fi
else
  fail "POSITIVE CONTROL could not run — the reference set is empty"
fi

# --- MUST-PASS non-canonical inputs ----------------------------------------------------------
#
# Totality is required for ANY K, not only the configured one. If these fail while the
# configured K passes, the partition is tuned to one value rather than correct.
for altK in 2 5; do
  # Fan out the altK leg children (<= altK concurrent, <= 5), one output file each.
  declare -a _alt_pids=()
  _alt_i=0
  for k in $(seq 1 "$altK"); do
    enumerate_leg "$k/$altK" "$WORK/alt_leg_${altK}_${k}" &
    _alt_pids[$_alt_i]=$!
    _alt_i=$(( _alt_i + 1 ))
  done
  : > "$WORK/alt_union"
  _alt_i=0
  for k in $(seq 1 "$altK"); do
    _rc=0; wait "${_alt_pids[$_alt_i]}" || _rc=$?
    _alt_i=$(( _alt_i + 1 ))
    if (( _rc != 0 )); then
      fail "non-canonical K=$altK leg $k enumerate child exited $_rc — the union below is built from a lost leg"
    fi
    cat "$WORK/alt_leg_${altK}_${k}" >> "$WORK/alt_union"
  done
  _an=$(wc -l < "$WORK/alt_union" | tr -d ' ')
  sort -u "$WORK/alt_union" > "$WORK/alt_sorted"
  _au=$(wc -l < "$WORK/alt_sorted" | tr -d ' ')
  if (( _an == _au )) && diff -q "$WORK/reference" "$WORK/alt_sorted" >/dev/null 2>&1; then
    pass "non-canonical K=$altK is also total and duplicate-free"
  else
    fail "K=$altK is not total/duplicate-free ($_an assignments, $_au distinct, reference $REF_N) — the partition is correct only for the configured K"
  fi
done

# --- Fail-closed on a malformed shard spec ---------------------------------------------------
#
# A silent full-group fallback would make a broken matrix interpolation run everything and
# report green; a silent empty fallback would report green over zero coverage. Both are worse
# than refusing. `''` is included deliberately: `SCRIPTS_SHARD: ${{ matrix.shard }}` resolving
# empty is the realistic CI shape of "the env broke".
_mal_ok=1
# `１/３` is FULLWIDTH digits (U+FF11 / U+FF13), deliberately. `[0-9]` inside `[[ =~ ]]` is
# collation-dependent and matches them under a UTF-8 locale; `10#` then throws a fatal
# arithmetic error that aborts the enclosing if-compound and resumes AFTER it at status 0, so
# k/N keep their initial 0 and the leg silently runs the FULL group. An all-ASCII fixture list
# cannot see that class, which is why this row exists.
# Fan-out bound: 10 children, the largest batch in this file.
declare -a _mal_specs=() _mal_pids=()
_mal_n=0
for bad in "0/3" "4/3" "1/0" "abc" "" "   " "3/" "/3" "1/3/2" "１/３"; do
  _mal_specs[$_mal_n]="$bad"
  env SCRIPTS_SHARD="$bad" TEST_GROUP=scripts SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$RUNNER" --enumerate scripts >/dev/null 2>&1 &
  _mal_pids[$_mal_n]=$!
  _mal_n=$(( _mal_n + 1 ))
done
for (( _mi = 0; _mi < _mal_n; _mi++ )); do
  _rc=0; wait "${_mal_pids[$_mi]}" || _rc=$?
  if (( _rc != 2 )); then
    _mal_ok=0
    fail "malformed SCRIPTS_SHARD='${_mal_specs[$_mi]}' exited $_rc, expected 2 (fail closed)"
  fi
done
if (( _mal_ok == 1 )); then
  pass "every malformed SCRIPTS_SHARD spec fails closed with exit 2"
fi

# --- A syntactically VALID spec that owns nothing must also fail closed -----------------------
#
# The malformed list above covers SYNTAX. This covers SEMANTICS: any k beyond the registration
# count passes every syntactic check and matches no ordinal, so the leg runs nothing and the
# executing path exits 0 having reported "0/0 suites passed" — a green required check over zero
# coverage, reachable through the environment rather than the matrix literal.
#
# DERIVED from REF_N, never a literal: a hardcoded bound stops being out-of-range the moment
# anyone registers another suite, and the fixture would rot silently into a no-op.
# ASSERT THE MESSAGE, NOT THE EXIT CODE. Both refusals exit 2, so rc cannot say WHICH fired —
# and they are not independent: with the validator's length bound reverted, an over-long spec
# clears the validator and is caught by the zero-assignment refusal instead, at the same rc.
# Only the message separates them, so only the message can pin each one.
# Three independent children — the two stderr probes below and the unset-spec
# enumeration after them — fanned out together, each writing its own $WORK file.
_over=$(( REF_N + 1 ))
env SCRIPTS_SHARD="${_over}/${_over}" TEST_GROUP=scripts SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --enumerate scripts >/dev/null 2>"$WORK/over_err" &
_over_pid=$!
_long="1234567890/1234567890"
env SCRIPTS_SHARD="$_long" TEST_GROUP=scripts SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --enumerate scripts >/dev/null 2>"$WORK/long_err" &
_long_pid=$!
env -u SCRIPTS_SHARD TEST_GROUP=scripts SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --enumerate scripts 2>/dev/null \
  | grep '^SUITE_REGISTRATION' | cut -f2 | sort -u > "$WORK/unset" &
_unset_pid=$!

wait "$_over_pid" || true
_over_err=$(cat "$WORK/over_err")
if grep -qF 'assigned 0 of' <<<"$_over_err"; then
  pass "a valid-but-empty assignment (${_over}/${_over}, beyond ${REF_N} registrations) is refused by the zero-assignment check"
else
  fail "SCRIPTS_SHARD=${_over}/${_over} was not refused by the zero-assignment check (got: ${_over_err:-<no output>}). It is syntactically valid and matches NO ordinal, so the leg owns nothing — on the executing path that reports '0/0 suites passed' and exits 0, making the required 'test' check green over ZERO coverage."
fi

# The validator's length bound, pinned LOCALE-INDEPENDENTLY. A fullwidth-digit fixture cannot do
# this job on CI: `[0-9]` matches U+FF11 only under en_US.UTF-8 and REJECTS it under C and
# C.UTF-8, and GitHub runners set LANG=C.UTF-8 — so such a fixture would pass there under BOTH
# the correct and the reverted implementation, i.e. for the wrong reason, with every fixture on
# one side of the property. An over-long ASCII run discriminates everywhere.
wait "$_long_pid" || true
_long_err=$(cat "$WORK/long_err")
if grep -qF 'must be k/N' <<<"$_long_err"; then
  pass "an over-long digit run is refused by the VALIDATOR (its length bound is load-bearing)"
else
  fail "SCRIPTS_SHARD=$_long was not refused by the validator (got: ${_long_err:-<no output>}). An unbounded digit class overflows 64-bit arithmetic, so a wrapped k/N pair passes the range check and matches no ordinal."
fi

# --- Unset runs the full group ---------------------------------------------------------------
wait "$_unset_pid" || fail "unset-SCRIPTS_SHARD enumerate pipeline exited nonzero — its output file cannot be trusted"
_un=$(sort -u "$WORK/unset" | wc -l | tr -d ' ')
if (( _un == REF_N )); then
  pass "SCRIPTS_SHARD unset enumerates the full group ($_un) — local runs, lefthook and TEST_GROUP=all are unaffected"
else
  fail "SCRIPTS_SHARD unset enumerated $_un registrations, expected the full $REF_N"
fi

# === Guard 1b — scripts-heavy group totality =================================================
#
# The heavy registrations (four since #12867 PR 2) live under `want_scripts_heavy` and are
# partitioned by the dedicated `test-scripts-heavy` matrix job (manifest-placed; one leg may
# carry several). EVERY property asserted for the scripts group above must hold here too — a mis-wired
# heavy matrix makes every leg run every heavy suite (or none) while staying green, and the required `test` check rolls the result
# up the same way.
#
# Deliberate differences from the scripts pass, all derived from the group's shape:
#   - the reference is STATIC-ONLY: the heavy registrations are literal `run_suite`/`skip_suite`
#     lines, no glob expansion exists under `want_scripts_heavy`;
#   - the non-vacuity floor is >= 1, not >= 100 — a handful of registrations is the whole point;
#   - the fixed K rows are bounded by the registration count (see the comment on that loop);
#   - the malformed-spec list probes 4 classes (zero numerator, non-numeric, empty, fullwidth)
#     not the light arm's 10 — the validator is a shared code path, so the heavy list samples
#     each distinct class rather than re-running the full matrix; the over-long-digit-run
#     probe is likewise light-only (the digit bound is already proven).
echo ""
echo "=== Guard 1b: scripts-heavy group totality ==="

# --- Heavy reference set: static extraction over `if want_scripts_heavy; then` .. `fi` --------
awk '
  /^if want_scripts_heavy; then$/ { inb=1; next }
  inb && /^fi$/                   { inb=0; next }
  inb && /^[[:space:]]*(run_suite|skip_suite) "/ {
    line=$0
    sub(/^[[:space:]]*(run_suite|skip_suite) "/, "", line)
    idx=index(line, "\"")
    if (idx > 0) { lbl=substr(line, 1, idx-1); if (lbl !~ /\$/) print lbl }
  }
' "$RUNNER" | sort -u > "$WORK/ref_heavy"
REF_H=$(wc -l < "$WORK/ref_heavy" | tr -d ' ')

if (( REF_H >= 1 )); then
  pass "heavy reference set derived independently: $REF_H registration(s) under want_scripts_heavy"
else
  fail "heavy reference set is EMPTY — the want_scripts_heavy extraction returned nothing (group renamed? gate removed?), so every comparison below would be vacuous"
fi

# --- Heavy matrix leg list, read from the test-scripts-heavy job block -------------------------
awk '
  /^  test-scripts-heavy:$/ { inj=1; next }
  inj && /^  [a-z0-9_-]+:$/ { inj=0 }
  inj && /shard:/ {
    line=$0
    while (match(line, /"[0-9]+\/[0-9]+"/)) {
      print substr(line, RSTART+1, RLENGTH-2)
      line = substr(line, RSTART+RLENGTH)
    }
  }
' "$CI_YML" > "$WORK/legs_heavy"
LEGS_H=$(wc -l < "$WORK/legs_heavy" | tr -d ' ')

if (( LEGS_H >= 1 )); then
  pass "ci.yml declares $LEGS_H test-scripts-heavy matrix leg(s): $(tr '\n' ' ' < "$WORK/legs_heavy")"
else
  fail "ci.yml's test-scripts-heavy job declares no strategy.matrix.shard values — the heavy partition is not wired, so no union can be checked"
fi

if (( LEGS_H >= 1 )); then
  # Same wire hazard as the scripts group: declared values say nothing about what the leg
  # RECEIVES. Only the `SCRIPTS_SHARD: ${{ matrix.shard }}` interpolation inside the
  # test-scripts-heavy job block carries the per-leg value.
  _wire_h=$(awk '
    /^  test-scripts-heavy:$/ { inj=1; next }
    inj && /^  [A-Za-z0-9_-]+:$/ { exit }
    inj { print }
  ' "$CI_YML" | grep -cE '^[[:space:]]*SCRIPTS_SHARD:[[:space:]]*\$\{\{[[:space:]]*matrix\.shard[[:space:]]*\}\}[[:space:]]*$' || true)
  if [[ "$_wire_h" == "1" ]]; then
    pass "the heavy matrix is WIRED: test-scripts-heavy binds SCRIPTS_SHARD to \${{ matrix.shard }} exactly once"
  else
    fail "the heavy matrix->env wire is missing or not an interpolation ($_wire_h matches). A literal or absent SCRIPTS_SHARD makes every heavy leg run the same (or the full) set while all leg values stay declared and every other row here stays green."
  fi

  declare -a _hks=() _hns=()
  while IFS= read -r spec; do
    _hks+=( "${spec%%/*}" )
    _hns+=( "${spec##*/}" )
  done < "$WORK/legs_heavy"
  _distinct_hk=$(printf '%s\n' "${_hks[@]}" | sort -u | wc -l | tr -d ' ')
  _distinct_hn=$(printf '%s\n' "${_hns[@]}" | sort -u | wc -l | tr -d ' ')
  if (( _distinct_hk == LEGS_H && _distinct_hn == 1 && ${_hns[0]} == LEGS_H )); then
    pass "the $LEGS_H heavy legs carry $LEGS_H distinct k values over a single N=${_hns[0]}"
  else
    fail "heavy leg specs are inconsistent: $_distinct_hk distinct k over $_distinct_hn distinct N (values: $(tr '\n' ' ' < "$WORK/legs_heavy")). A leg count that disagrees with N leaves the missing residue class assigned to no leg while every declared leg reports green."
  fi

  # --- The heavy union ----------------------------------------------------------------------
  declare -a _hleg_pids=()
  _leg_i=0
  while IFS= read -r spec; do
    _leg_i=$(( _leg_i + 1 ))
    enumerate_leg "$spec" "$WORK/hleg_$_leg_i" scripts-heavy < /dev/null &
    _hleg_pids[$(( _leg_i - 1 ))]=$!
  done < "$WORK/legs_heavy"

  : > "$WORK/union_heavy"
  _leg_i=0
  while IFS= read -r spec; do
    _leg_i=$(( _leg_i + 1 ))
    _rc=0; wait "${_hleg_pids[$(( _leg_i - 1 ))]}" || _rc=$?
    if (( _rc != 0 )); then
      fail "heavy leg $spec enumerate child exited $_rc — a dead child OR a leg the runner refused (zero-assignment) cannot prove its assigned set, so its green would mean nothing"
    else
      _n=$(wc -l < "$WORK/hleg_$_leg_i" | tr -d ' ')
      pass "heavy leg $spec enumerated $_n assigned registration(s)"
    fi
    cat "$WORK/hleg_$_leg_i" >> "$WORK/union_heavy"
  done < "$WORK/legs_heavy"

  UNION_HN=$(wc -l < "$WORK/union_heavy" | tr -d ' ')
  UNION_HU=$(sort -u "$WORK/union_heavy" | wc -l | tr -d ' ')
  if (( UNION_HN == UNION_HU )); then
    pass "no heavy registration is assigned to more than one leg ($UNION_HN assignments, $UNION_HU distinct)"
  else
    _dupes=$(sort "$WORK/union_heavy" | uniq -d | head -5 | tr '\n' ' ')
    fail "$(( UNION_HN - UNION_HU )) duplicate heavy assignment(s): first few: $_dupes"
  fi

  sort -u "$WORK/union_heavy" > "$WORK/union_heavy_sorted"
  if totality_holds "$WORK/ref_heavy" "$WORK/union_heavy_sorted"; then
    pass "TOTALITY: the union of all heavy legs equals the independently derived heavy reference set ($REF_H registrations)"
  else
    _missing=$(comm -23 "$WORK/ref_heavy" "$WORK/union_heavy_sorted" | head -10 | tr '\n' ' ')
    _extra=$(comm -13 "$WORK/ref_heavy" "$WORK/union_heavy_sorted" | head -10 | tr '\n' ' ')
    fail "HEAVY TOTALITY VIOLATED. Assigned to NO leg: ${_missing:-none}. Assigned but absent from the reference: ${_extra:-none}."
  fi
fi

# --- POSITIVE CONTROL on the heavy comparison -------------------------------------------------
if [[ -s "$WORK/ref_heavy" ]]; then
  head -n -1 "$WORK/ref_heavy" > "$WORK/control_heavy_dropped_one"
  if totality_holds "$WORK/ref_heavy" "$WORK/control_heavy_dropped_one"; then
    fail "POSITIVE CONTROL (heavy): the totality comparison reports two sets differing by one registration as IDENTICAL."
  else
    pass "positive control (heavy): the totality comparison detects a single dropped registration"
  fi
else
  fail "POSITIVE CONTROL (heavy) could not run — the heavy reference set is empty"
fi

# --- Fixed K rows, bounded by the group's registration count ------------------------------------
#
# One of these may equal the committed leg count (then the manifest places the labels); the
# other is non-canonical and takes the positional path. K must stay <= REF_H: a leg index beyond
# the registration count is syntactically valid but owns nothing and must REFUSE (pinned
# separately below), so it cannot be traversed as a totality case.
for altK in 2 3; do
  if (( altK > REF_H )); then continue; fi
  declare -a _alth_pids=()
  _alt_i=0
  for k in $(seq 1 "$altK"); do
    enumerate_leg "$k/$altK" "$WORK/alt_hleg_${altK}_${k}" scripts-heavy &
    _alth_pids[$_alt_i]=$!
    _alt_i=$(( _alt_i + 1 ))
  done
  : > "$WORK/alt_hunion"
  _alt_i=0
  for k in $(seq 1 "$altK"); do
    _rc=0; wait "${_alth_pids[$_alt_i]}" || _rc=$?
    _alt_i=$(( _alt_i + 1 ))
    if (( _rc != 0 )); then
      fail "fixed heavy K=$altK leg $k enumerate child exited $_rc — the union below is built from a lost leg"
    fi
    cat "$WORK/alt_hleg_${altK}_${k}" >> "$WORK/alt_hunion"
  done
  _an=$(wc -l < "$WORK/alt_hunion" | tr -d ' ')
  sort -u "$WORK/alt_hunion" > "$WORK/alt_hsorted"
  _au=$(wc -l < "$WORK/alt_hsorted" | tr -d ' ')
  if (( _an == _au )) && diff -q "$WORK/ref_heavy" "$WORK/alt_hsorted" >/dev/null 2>&1; then
    pass "fixed heavy K=$altK is also total and duplicate-free"
  else
    fail "heavy K=$altK is not total/duplicate-free ($_an assignments, $_au distinct, reference $REF_H) — the heavy partition is correct only for the configured K"
  fi
done

# --- A valid spec BEYOND the heavy registration count is refused, not traversed ----------------
#
# SCRIPTS_SHARD=4/5 over a 3-registration group passes every syntactic check and matches no
# ordinal — the leg must hit the zero-assignment refusal (exit 2) rather than report green over
# zero coverage. Assert the message, not just the rc.
# The remaining heavy probes are all independent children — fanned out together
# (1 over-spec + 4 malformed + 1 webplat + 1 unset + 1 TEST_GROUP=all = 8),
# each writing its own $WORK file, evaluated serially below in declared order.
_over_h=$(( REF_H + 1 ))
# `${_over_h}/${_over_h}` (not a literal denominator): the spec must stay VALID-but-
# unassignable at any REF_H — a hardcoded N breaks the row the day the group grows past it.
env SCRIPTS_SHARD="${_over_h}/${_over_h}" TEST_GROUP=scripts-heavy SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --enumerate scripts-heavy >/dev/null 2>"$WORK/over_h_err" &
_over_h_pid=$!

declare -a _malh_specs=() _malh_pids=()
_malh_n=0
for bad in "0/3" "abc" "" "１/３"; do
  _malh_specs[$_malh_n]="$bad"
  env SCRIPTS_SHARD="$bad" TEST_GROUP=scripts-heavy SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$RUNNER" --enumerate scripts-heavy >/dev/null 2>&1 &
  _malh_pids[$_malh_n]=$!
  _malh_n=$(( _malh_n + 1 ))
done

env SCRIPTS_SHARD="1/3" TEST_GROUP=webplat SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --enumerate webplat >/dev/null 2>&1 &
_webplat_pid=$!

env -u SCRIPTS_SHARD TEST_GROUP=scripts-heavy SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --enumerate scripts-heavy 2>/dev/null \
  | grep '^SUITE_REGISTRATION' | cut -f2 | sort -u > "$WORK/unset_heavy" &
_unset_h_pid=$!

env -u SCRIPTS_SHARD TEST_GROUP=all SOLEUR_DISABLE_SESSION_STATE=1 \
  bash "$RUNNER" --enumerate all 2>/dev/null \
  | grep '^SUITE_REGISTRATION' | cut -f2 | sort -u > "$WORK/enum_all" &
_enum_all_pid=$!

wait "$_over_h_pid" || true
_over_h_err=$(cat "$WORK/over_h_err")
if grep -qF 'assigned 0 of' <<<"$_over_h_err"; then
  pass "a valid-but-empty heavy assignment (${_over_h}/5, beyond $REF_H registrations) is refused by the zero-assignment check"
else
  fail "SCRIPTS_SHARD=${_over_h}/5 under scripts-heavy was not refused (got: ${_over_h_err:-<no output>}) — the leg would report green over zero coverage"
fi

# --- The heavy group obeys the SAME malformed-spec refusal -------------------------------------
_mal_h_ok=1
for (( _mi = 0; _mi < _malh_n; _mi++ )); do
  _rc=0; wait "${_malh_pids[$_mi]}" || _rc=$?
  if (( _rc != 2 )); then
    _mal_h_ok=0
    fail "malformed SCRIPTS_SHARD='${_malh_specs[$_mi]}' under scripts-heavy exited $_rc, expected 2 (fail closed)"
  fi
done
if (( _mal_h_ok == 1 )); then
  pass "every malformed SCRIPTS_SHARD spec fails closed with exit 2 under scripts-heavy"
fi

# --- The scope widening did NOT open other groups -----------------------------------------------
#
# The runner's group-scope refusal was widened to {scripts, scripts-heavy}; this row pins the
# boundary it must NOT have crossed: SCRIPTS_SHARD on an unrelated group still refuses.
_rc=0; wait "$_webplat_pid" || _rc=$?
if (( _rc == 2 )); then
  pass "SCRIPTS_SHARD on an unrelated group (webplat) is still refused — the scope widening stayed scoped"
else
  fail "SCRIPTS_SHARD under TEST_GROUP=webplat exited $_rc, expected 2 — the widened group-scope check admits groups it must refuse"
fi

# --- Unset runs the full heavy group -----------------------------------------------------------
wait "$_unset_h_pid" || fail "unset-SCRIPTS_SHARD heavy enumerate pipeline exited nonzero — its output file cannot be trusted"
_un_h=$(sort -u "$WORK/unset_heavy" | wc -l | tr -d ' ')
if (( _un_h == REF_H )); then
  pass "SCRIPTS_SHARD unset enumerates the full heavy group ($_un_h) — local runs are unaffected"
else
  fail "SCRIPTS_SHARD unset enumerated $_un_h heavy registrations, expected the full $REF_H"
fi

# --- TEST_GROUP=all still covers the heavy group ------------------------------------------------
#
# `want_scripts_heavy` includes `all` so the ship gate, lefthook and main-health-monitor keep
# running the heavy suites. If the want_* helper drops `all`, the three most expensive suites
# silently leave every full-gate run — and nothing else here notices (this file scopes its
# other rows to per-group enumeration).
wait "$_enum_all_pid" || fail "TEST_GROUP=all enumerate pipeline exited nonzero — its output file cannot be trusted"
_missing_all=$(comm -23 "$WORK/ref_heavy" "$WORK/enum_all" | tr '\n' ' ')
if [[ -z "$_missing_all" ]]; then
  pass "TEST_GROUP=all covers every heavy registration — the full gate cannot silently lose them"
else
  fail "TEST_GROUP=all is missing heavy registration(s): $_missing_all — want_scripts_heavy dropped the 'all' arm, so the ship gate and monitor silently lost the most expensive suites"
fi

# Shared DECLARED_TOTAL readers — ONE spelling for all five read sites (battery
# ground-read sed, per-token grep -lE, per-token sed reader, _decl_lines
# counter, Direction-2 census grep), so a keyworded declaration lands inside
# every reader's population rather than satisfying a subset of them (#9035 —
# `export`/`readonly`/`local`-prefixed declarations evaded all four readers,
# each of which knew only the bare spelling). The keyword whitelist is a closed
# set — export|readonly|local|typeset|declare — followed by whitespace, with
# zero-or-more flag/assignment arguments for `declare -x` or
# `export FOO=1 DECLARED_TOTAL=` shapes; anchored to line-start
# so `xDECLARED_TOTAL` and `local xDECLARED_TOTAL` cannot false-match. Bare
# `DECLARED_TOTAL=` still matches (the prefix group is optional).
# Detection sites use _DECL_COUNT_RE (any RHS — a non-numeric declaration is
# still the contract; the per-token arm then fails it loudly on the unreadable
# value). Extraction sites use _DECL_READ_RE, whose captured group is the
# digit value.
_DECL_PREFIX_RE='(export|readonly|local|typeset|declare)([[:space:]]+(-[a-zA-Z]+|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*))*[[:space:]]+'
_DECL_COUNT_RE="^[[:space:]]*(${_DECL_PREFIX_RE})?DECLARED_TOTAL="
_DECL_READ_RE="s/^[[:space:]]*(${_DECL_PREFIX_RE})?DECLARED_TOTAL=([0123456789]+)([[:space:]].*)?\$/\\5/p"

# Shell-file census predicate, shared by both enumeration loops — `*.sh`/`*.bash`
# basename, or extensionless file whose first line is a shell shebang. Deliberately
# over-inclusive (dash/zsh/fish also match): a foreign-shell declarer belongs in
# the census population — the loud direction.
_SH_SHEBANG_RE='^#!.*(ba)?sh\b'

# Shared contiguous-tiling comparator — walks a file of `A-B` ranges and returns whether they
# tile 1..DECLARED with no gaps or overlaps. NOTE for future callers: ranges must be sorted by
# lo-bound BEFORE this call, the input must be newline-terminated (a `read` loop drops an
# unterminated last line), and the caller must not sort a file that could contain malformed
# entries (a sort key of "-" would reorder them silently).
_rows_tile_check() {
  # args: <ranges-file (one A-B per line)> <declared-total>
  # rc 0 = tiles; rc 1 = _tile_why carries the reason.
  local _rf="$1" _decl="$2" _expect=1 _rr _ra _rb
  _tile_why=""
  while IFS= read -r _rr; do
    [[ -n "$_rr" ]] || continue
    if [[ ! "$_rr" =~ ^([0123456789]+)-([0123456789]+)$ ]]; then
      _tile_why="malformed range '$_rr'"; return 1
    fi
    _ra=$((10#${BASH_REMATCH[1]})); _rb=$((10#${BASH_REMATCH[2]}))
    if (( _ra != _expect )); then
      _tile_why="range '$_rr' starts at $_ra, expected $_expect (gap or overlap)"; return 1
    fi
    _expect=$(( _rb + 1 ))
  done < "$_rf"
  if (( _expect == 1 )); then
    _tile_why="no --rows ranges extracted — a DECLARED_TOTAL-declaring battery must carry at least one"; return 1
  fi
  if (( _expect != _decl + 1 )); then
    if (( _expect > _decl + 1 )); then
      _tile_why="ranges overshoot DECLARED_TOTAL=$_decl (reached $((_expect - 1))) — a range selects rows the battery refuses to execute"
    else
      _tile_why="ranges end at $((_expect - 1)), DECLARED_TOTAL is $_decl — rows ${_expect}..${_decl} execute in no leg"
    fi
    return 1
  fi
  return 0
}

# --- The mutation battery's CI row ranges must TILE 1..DECLARED_TOTAL --------------------------
#
# The battery's own accounting is per-leg: every matrix leg asserts _site_seq reached
# DECLARED_TOTAL and EXECUTED == its in-range count. What per-leg accounting cannot see is a
# GAP between the legs' ranges — a new mutation row plus a bumped DECLARED_TOTAL without a
# matrix re-split executes in NO CI leg while every leg's own checks stay green (shrink
# fails closed: B > DECLARED_TOTAL exits 2 in the flag validator; growth is silent).
# Assert the disjoint contiguous tiling here, where the drift shows up.
_decl_total="$(sed -nE "$_DECL_READ_RE" "$REPO_ROOT/plugins/soleur/test/scripts-shard-totality-mutations.sh" | head -1)"

# Spelling-tolerant canonicalization: every `rows:`-shaped key — canonical
# `rows:`, space-tolerant `rows :`, quoted `"rows":`/`'rows':`, column-0, and
# the include-item `- rows:` spelling — is rewritten to the canonical key
# BEFORE the job-block awk extracts and the per-job registry census counts.
# The leading whitespace/list-marker prefix is preserved so include entries
# remain attributable to their item. ONE regex feeds both readers, so a
# second key spelled differently cannot satisfy one arm while evading the
# other (#9035).
_canonicalize_rows_keys() {
  sed -E 's/^([[:space:]]*(-[[:space:]]+)?)["'"'"']?rows["'"'"']?[[:space:]]*:/\1rows:/' "$1"
}

# Print <index>\t<battery>\t<has-rows>\t<rows> for each include entry in the
# test-webplat-mutations job of a rows-canonicalized workflow. The parser is
# deliberately structural rather than a file-wide rows grep: approval arms,
# the two unsplit batteries, and their table order are all part of the
# contract below.
_extract_webplat_include_entries() {
  awk '
    function ind(s) { match(s,/^ */); return RLENGTH }
    function clean(v) {
      sub(/^[^:]*:[[:space:]]*/, "", v)
      sub(/[[:space:]]*#.*/, "", v)
      gsub(/^[[:space:]"]+|[[:space:]"]+$/, "", v)
      return v
    }
    /^  test-webplat-mutations:[[:space:]]*$/ { inj=1; ininc=0; next }
    inj && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { inj=0 }
    inj && /^[[:space:]]+include:[[:space:]]*$/ { ininc=1; next }
    inj && ininc && ind($0) <= 8 && $0 !~ /^[[:space:]]*($|#)/ { ininc=0 }
    inj && ininc && /^[[:space:]]*-[[:space:]]+/ {
      if (seen) print idx "\t" battery "\t" hasrows "\t" rows
      idx++; seen=1; battery=""; rows=""; hasrows=0
      item=$0; sub(/^[[:space:]]*-[[:space:]]+/, "", item)
      if (item ~ /^battery:/) battery=clean(item)
      if (item ~ /^rows:/) { rows=clean(item); hasrows=1 }
      next
    }
    inj && ininc && seen && /^[[:space:]]+battery:/ { battery=clean($0); next }
    inj && ininc && seen && /^[[:space:]]+rows:/ { rows=clean($0); hasrows=1; next }
    END { if (seen) print idx "\t" battery "\t" hasrows "\t" rows }
  ' "$1"
}

# Print one named job block. The boundary is the next two-space job key; the
# caller validates counts, so a missing block naturally reads as zero matches.
_extract_job_block() {
  awk -v want="  $1:" '
    $0 == want { inj=1; next }
    inj && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { exit }
    inj { print }
  ' "$2"
}

# Print the `Run mutation battery` step from an already extracted job block.
# The monitor carries MATRIX_ROWS in two steps (leg identity and invocation);
# invocation wiring must be read from the invocation step rather than by a
# whole-job count that would bake in that incidental duplication.
_extract_run_mutation_step() {
  awk '
    function ind(s) { match(s,/^ */); return RLENGTH }
    /^[[:space:]]*- name: Run mutation battery[[:space:]]*$/ { instep=1; next }
    instep && ind($0) == 6 && /^[[:space:]]*-/ { exit }
    instep { print }
  ' "$1"
}

# Print one exact-named step from an already extracted job block. Used where a
# whole-job grep would let a duplicated skippable-step check satisfy a guard
# whose fail-closed copy must run before the skip classifier.
_extract_named_step() {
  awk -v step="$1" '
    function ind(s) { match(s,/^ */); return RLENGTH }
    $0 == "      - name: " step { instep=1; next }
    instep && ind($0) == 6 && /^[[:space:]]*-/ { exit }
    instep { print }
  ' "$2"
}

_canonicalize_rows_keys "$CI_YML" > "$WORK/ci_rows_canon" \
  || { echo "FATAL: ci.yml rows-key canonicalization failed" >&2; exit 2; }
_canonicalize_rows_keys "$MONITOR_YML" > "$WORK/monitor_rows_canon" \
  || { echo "FATAL: main-health-monitor.yml rows-key canonicalization failed" >&2; exit 2; }

# Per-job rows registry. In ci.yml, `shard-totality-mutations` owns exactly
# one canonical rows key (its inline matrix list), and `test-webplat-mutations`
# owns exactly three (the three approval include entries). The monitor owns
# only the same three test-webplat rows keys. No other job in either workflow
# may carry a rows key in any spelling: an unregistered split would arrive
# outside the tiling property entirely.
_extract_rows_key_jobs() {
  awk '
    /^jobs:[[:space:]]*$/ { injobs=1; next }
    injobs && /^[^[:space:]]/ { injobs=0; job="" }
    injobs && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ {
      job=$0; sub(/^  /, "", job); sub(/:[[:space:]]*$/, "", job); next
    }
    injobs && job != "" && /^[[:space:]]*(-[[:space:]]+)?rows:/ { print job }
  ' "$1"
}
_extract_rows_key_jobs "$WORK/ci_rows_canon" > "$WORK/rows_key_jobs_ci"
_extract_rows_key_jobs "$WORK/monitor_rows_canon" > "$WORK/rows_key_jobs_monitor"
_shard_rows_keys_ci=$(grep -cFx 'shard-totality-mutations' "$WORK/rows_key_jobs_ci" || true)
_approval_rows_keys_ci=$(grep -cFx 'test-webplat-mutations' "$WORK/rows_key_jobs_ci" || true)
_outside_rows_keys_ci=$(awk '$1 != "shard-totality-mutations" && $1 != "test-webplat-mutations"' "$WORK/rows_key_jobs_ci" | sort -u | tr '\n' ' ')
_shard_rows_keys_mon=$(grep -cFx 'shard-totality-mutations' "$WORK/rows_key_jobs_monitor" || true)
_approval_rows_keys_mon=$(grep -cFx 'test-webplat-mutations' "$WORK/rows_key_jobs_monitor" || true)
_outside_rows_keys_mon=$(awk '$1 != "shard-totality-mutations" && $1 != "test-webplat-mutations"' "$WORK/rows_key_jobs_monitor" | sort -u | tr '\n' ' ')
if [[ "$_shard_rows_keys_ci" == "1" && "$_approval_rows_keys_ci" == "3" && -z "${_outside_rows_keys_ci//[[:space:]]/}" \
  && "$_shard_rows_keys_mon" == "0" && "$_approval_rows_keys_mon" == "3" && -z "${_outside_rows_keys_mon//[[:space:]]/}" ]]; then
  pass "ci.yml and main-health-monitor.yml rows: matrix keys match the per-job registry exactly (ci shard=1/webplat=3, monitor shard=0/webplat=3, outside=0)"
else
  fail "rows: matrix keys are outside the per-job registry (ci shard-totality-mutations=$_shard_rows_keys_ci/1, ci test-webplat-mutations=$_approval_rows_keys_ci/3, ci outside jobs: ${_outside_rows_keys_ci:-none}; monitor shard-totality-mutations=$_shard_rows_keys_mon/0, monitor test-webplat-mutations=$_approval_rows_keys_mon/3, monitor outside jobs: ${_outside_rows_keys_mon:-none}) — a rows split outside the registry is unclassified and unguarded"
fi

# shard-totality-mutations keeps the pre-registry contract unchanged: extract
# the inline matrix list from its own job block, sort by lo-bound, and require
# contiguous disjoint tiling of its battery's DECLARED_TOTAL.
awk '
  /^  shard-totality-mutations:$/ { inj=1; next }
  inj && /^  [a-z0-9_-]+:$/ { inj=0 }
  inj && /rows:/ {
    line=$0
    gsub(/.*rows:[[:space:]]*\[/, "", line); gsub(/\].*/, "", line)
    n=split(line, a, ",")
    for (i=1; i<=n; i++) { gsub(/[" \t]/, "", a[i]); if (a[i] != "") print a[i] }
  }
' "$WORK/ci_rows_canon" | sort -t- -k1,1n > "$WORK/row_ranges"
if [[ -z "$_decl_total" || ! "$_decl_total" =~ ^[0123456789]+$ ]]; then
  fail "could not read DECLARED_TOTAL from the mutation battery — the tiling check is ungrounded"
elif [[ ! -s "$WORK/row_ranges" ]]; then
  fail "ci.yml's shard-totality-mutations declares no rows: ranges — the battery is not split as declared (an unsplit job must not ship a --rows contract it ignores)"
elif _rows_tile_check "$WORK/row_ranges" "$_decl_total"; then
  pass "ci.yml mutation row ranges tile 1..$_decl_total contiguously ($(tr '\n' ' ' < "$WORK/row_ranges"))"
else
  fail "mutation row ranges do not tile 1..$_decl_total: $_tile_why — rows outside the union execute nowhere while every leg's own accounting stays green"
fi

# Wire check on the SAME job block: the `rows:` key must reach the run step as an
# interpolation. A literal `run: bash … --rows "1-14"` would execute one slice on EVERY leg
# while the declared matrix stays green — same "declared ≠ received" class the SCRIPTS_SHARD
# wire pin upstream exists for.
_rows_wire=$(awk '
  /^  shard-totality-mutations:$/ { inj=1; next }
  inj && /^  [A-Za-z0-9_-]+:$/ { exit }
  inj && /--rows[[:space:]]/ && /matrix\.rows/ { n++ }
  END { print n+0 }
' "$CI_YML")
if [[ "$_rows_wire" == "1" ]]; then
  pass "shard-totality-mutations run step consumes \${{ matrix.rows }} — declared legs cannot run one shared literal range"
else
  fail "shard-totality-mutations job has ${_rows_wire} run-step lines pairing --rows with \${{ matrix.rows }} — a literal range on the run step would execute the same slice on every leg while the matrix stays declared"
fi

# --- approval-guard1 rows arms inside test-webplat-mutations -----------------
#
# This job is an include-only matrix, not the inline-list shape used by
# shard-totality-mutations. The rows-bearing battery is approval-guard1; the
# other two include entries are deliberately unsplit. Order is semantic here:
# the three approval rows values must be the table-order contiguous partition
# of DECLARED_TOTAL, not merely a sortable set.
_extract_webplat_include_entries "$WORK/ci_rows_canon" > "$WORK/webplat_entries_ci"
_extract_webplat_include_entries "$WORK/monitor_rows_canon" > "$WORK/webplat_entries_monitor"

# This file doubles as the run_suite-arm exemption roster below and feeds the
# Direction-2 reachability census. It is derived from rows-carrying approval
# entries rather than hardcoded as reachable, so a matrix that loses every
# approval rows entry also loses the ci-matrix exemption.
awk -F'\t' '$2 == "approval-guard1-mutation" && $3 == 1 { print "apps/web-platform/test/" $2 ".test.sh" }' \
  "$WORK/webplat_entries_ci" | sort -u > "$WORK/ci_matrix_rows_tokens"

_approval_battery_relpath="apps/web-platform/test/approval-guard1-mutation.test.sh"
_approval_decl="$(sed -nE "$_DECL_READ_RE" "$REPO_ROOT/$_approval_battery_relpath" | head -1)"
_approval_entries_n=$(awk -F'\t' '$2 == "approval-guard1-mutation"' "$WORK/webplat_entries_ci" | wc -l | tr -d ' ')
_destroy_entries_n=$(awk -F'\t' '$2 == "destroy-ask-mutation"' "$WORK/webplat_entries_ci" | wc -l | tr -d ' ')
_home_entries_n=$(awk -F'\t' '$2 == "home-census-mutations"' "$WORK/webplat_entries_ci" | wc -l | tr -d ' ')
_approval_unflagged_n=$(awk -F'\t' '$2 == "approval-guard1-mutation" && $3 != 1' "$WORK/webplat_entries_ci" | wc -l | tr -d ' ')
_approval_malformed=$(awk -F'\t' '$2 == "approval-guard1-mutation" && $3 == 1 && $4 !~ /^[0123456789]+-[0123456789]+$/ { print $4 }' "$WORK/webplat_entries_ci" | head -1)
_unsplit_with_rows=$(awk -F'\t' '$2 != "approval-guard1-mutation" && $3 == 1 { print $2 }' "$WORK/webplat_entries_ci" | sort -u | tr '\n' ' ')

if [[ "$_approval_entries_n" == "3" ]]; then
  pass "test-webplat-mutations carries exactly three approval-guard1-mutation include entries"
else
  fail "test-webplat-mutations carries ${_approval_entries_n} approval-guard1-mutation include entries, expected exactly three — a collapsed include matrix or a missing approval arm silently removes authoritative rows coverage"
fi

if [[ "$_approval_unflagged_n" == "0" && -z "$_approval_malformed" ]]; then
  pass "every approval include entry carries a syntactically valid rows range"
else
  fail "approval rows entry shape is invalid (unflagged approval children=$_approval_unflagged_n, malformed rows value='${_approval_malformed:-none}') — an approval child without rows runs the full battery, and a malformed range cannot prove its arm"
fi

if [[ "$_destroy_entries_n" == "1" && "$_home_entries_n" == "1" && -z "${_unsplit_with_rows//[[:space:]]/}" ]]; then
  pass "destroy-ask-mutation and home-census-mutations each appear once and carry no rows"
else
  fail "unsplit mutation matrix entries are invalid (destroy=$_destroy_entries_n/1, home-census=$_home_entries_n/1, rows on: ${_unsplit_with_rows:-none}) — rows on an unsplit battery would execute partial coverage while its full-coverage contract says otherwise"
fi

awk -F'\t' '$2 == "approval-guard1-mutation" { print $4 }' "$WORK/webplat_entries_ci" | sort -t- -k1,1n > "$WORK/approval_ranges_ci"
_approval_range_n=$(wc -l < "$WORK/approval_ranges_ci" | tr -d ' ')
_approval_range_u=$(sort -u "$WORK/approval_ranges_ci" | wc -l | tr -d ' ')
if (( _approval_range_n == 3 && _approval_range_u == 3 )); then
  pass "the three approval rows ranges are distinct"
else
  fail "approval rows ranges are not distinct (${_approval_range_u} distinct across ${_approval_range_n} entries) — a duplicated arm cannot substitute for the missing range it displaced"
fi

if [[ -z "$_approval_decl" || ! "$_approval_decl" =~ ^[0123456789]+$ ]]; then
  fail "could not read DECLARED_TOTAL from $_approval_battery_relpath — the approval rows tiling check is ungrounded"
elif _rows_tile_check "$WORK/approval_ranges_ci" "$_approval_decl"; then
  pass "approval rows entries tile 1..$_approval_decl contiguously after lo-sort ($(tr '\n' ' ' < "$WORK/approval_ranges_ci"))"
else
  fail "approval rows entries do not tile 1..$_approval_decl after lo-sort: $_tile_why — rows outside the union execute nowhere while every approval arm's own accounting can stay green"
fi

# The test aggregator's no-match-false jq cardinality is tied to the same
# five-child shape counted above: three approval rows arms plus the two unsplit
# batteries. Pin the exact expression so a future matrix re-split cannot leave
# a stale literal or a jq-empty truthiness bug undetected.
if grep -qF '(((map(select(.b == "test-webplat-mutations") | .n)) + [0])[0] == 5)' "$CI_YML"; then
  pass "test aggregator pins the five-child webplat-mutations cardinality with no-match-false jq"
else
  fail "test aggregator lost the exact five-child webplat-mutations cardinality expression — elision could silently disable or count a partial matrix"
fi

# Invocation wiring: matrix.rows must pass through MATRIX_ROWS, the shell must
# append exactly one quoted argv pair, and the battery invocation must consume
# the array. The fail-closed matrix-shape checks are pinned too: approval with
# no rows must not degrade into an unflagged authoritative run, and rows on an
# unsplit battery must refuse partial coverage.
_extract_job_block test-webplat-mutations "$CI_YML" > "$WORK/webplat_mut_job_ci"
_extract_run_mutation_step "$WORK/webplat_mut_job_ci" > "$WORK/webplat_mut_run_ci"
_extract_named_step "Validate mutation matrix shape" "$WORK/webplat_mut_job_ci" > "$WORK/webplat_mut_validate_ci"
_extract_job_block test-webplat-mutations "$MONITOR_YML" > "$WORK/webplat_mut_job_monitor"
_extract_run_mutation_step "$WORK/webplat_mut_job_monitor" > "$WORK/webplat_mut_run_monitor"

_matrix_rows_env_ci=$(grep -cE '^[[:space:]]*MATRIX_ROWS:[[:space:]]*\$\{\{[[:space:]]*matrix\.rows[[:space:]]*\}\}[[:space:]]*$' "$WORK/webplat_mut_run_ci" || true)
_rows_append_ci=$(grep -cF 'args+=(--rows "$MATRIX_ROWS")' "$WORK/webplat_mut_run_ci" || true)
_args_consumed_ci=$(grep -cF '"${args[@]}"' "$WORK/webplat_mut_run_ci" || true)
_unquoted_battery_ci=$(grep -cE 'bash[[:space:]]+apps/web-platform/test/' "$WORK/webplat_mut_run_ci" || true)
_matrix_rows_env_mon=$(grep -cE '^[[:space:]]*MATRIX_ROWS:[[:space:]]*\$\{\{[[:space:]]*matrix\.rows[[:space:]]*\}\}[[:space:]]*$' "$WORK/webplat_mut_run_monitor" || true)
_rows_append_mon=$(grep -cF 'args+=(--rows "$MATRIX_ROWS")' "$WORK/webplat_mut_run_monitor" || true)
_args_consumed_mon=$(grep -cF '"${args[@]}"' "$WORK/webplat_mut_run_monitor" || true)
_unquoted_battery_mon=$(grep -cE 'bash[[:space:]]+apps/web-platform/test/' "$WORK/webplat_mut_run_monitor" || true)
if [[ "$_matrix_rows_env_ci" == "1" && "$_rows_append_ci" == "1" && "$_args_consumed_ci" == "1" && "$_unquoted_battery_ci" == "0" \
  && "$_matrix_rows_env_mon" == "1" && "$_rows_append_mon" == "1" && "$_args_consumed_mon" == "1" && "$_unquoted_battery_mon" == "0" ]]; then
  pass "approval invocation wiring in ci.yml and main-health-monitor.yml passes \${{ matrix.rows }} through MATRIX_ROWS, appends the quoted rows pair, and consumes \"\${args[@]}\""
else
  fail "approval invocation wiring is invalid (ci: MATRIX_ROWS env=$_matrix_rows_env_ci/1, rows array append=$_rows_append_ci/1, args consumed=$_args_consumed_ci/1, unquoted direct battery invocations=$_unquoted_battery_ci/0; monitor: MATRIX_ROWS env=$_matrix_rows_env_mon/1, rows array append=$_rows_append_mon/1, args consumed=$_args_consumed_mon/1, unquoted direct battery invocations=$_unquoted_battery_mon/0) — a literal or dropped rows wire makes every approval arm run the same slice while the matrix stays declared"
fi

_validate_name_n=$(grep -cFx '      - name: Validate mutation matrix shape' "$WORK/webplat_mut_job_ci" || true)
_validate_line=$(grep -nF '      - name: Validate mutation matrix shape' "$WORK/webplat_mut_job_ci" | head -1 | cut -d: -f1)
_detect_line=$(grep -nF '      - name: Classify webplat-mutations applicability' "$WORK/webplat_mut_job_ci" | head -1 | cut -d: -f1)
_validate_unconditional=0
if [ -s "$WORK/webplat_mut_validate_ci" ] && ! grep -qE '^[[:space:]]+if:' "$WORK/webplat_mut_validate_ci"; then
  _validate_unconditional=1
fi
_validate_checks=0
grep -qF 'if [ "$MATRIX_BATTERY" = approval-guard1-mutation ] && [ -z "$MATRIX_ROWS" ]; then' "$WORK/webplat_mut_validate_ci" \
  && grep -qF 'approval-guard1-mutation matrix child carries no --rows arm' "$WORK/webplat_mut_validate_ci" \
  && grep -qF 'if [ "$MATRIX_BATTERY" != approval-guard1-mutation ] && [ -n "$MATRIX_ROWS" ]; then' "$WORK/webplat_mut_validate_ci" \
  && grep -qF 'refusing partial coverage' "$WORK/webplat_mut_validate_ci" \
  && grep -qF 'if [ "$MATRIX_BATTERY" = approval-guard1-mutation ] && [ -z "$MATRIX_ROWS" ]; then' "$WORK/webplat_mut_run_ci" \
  && grep -qF 'if [ "$MATRIX_BATTERY" != approval-guard1-mutation ] && [ -n "$MATRIX_ROWS" ]; then' "$WORK/webplat_mut_run_ci" \
  && _validate_checks=1
_validate_ordered=0
if [ -n "$_validate_line" ] && [ -n "$_detect_line" ] && [ "$_validate_line" -lt "$_detect_line" ]; then
  _validate_ordered=1
fi
if [ "$_validate_name_n" = 1 ] && [ "$_validate_unconditional" = 1 ] && [ "$_validate_checks" = 1 ] && [ "$_validate_ordered" = 1 ]; then
  pass "pre-skip Validate mutation matrix shape step is unique, unconditional, ordered before detection, and fail-closed in both validation and run steps"
else
  fail "pre-skip Validate mutation matrix shape step is invalid (name-count=$_validate_name_n/1, unconditional=$_validate_unconditional/1, checks=$_validate_checks/1, ordered-before-detect=$_validate_ordered/1) — deleting or gating it would let a markdown-only PR skip a broken matrix green"
fi

_fc_approval_missing=0
_fc_unsplit_rows=0
grep -qF 'if [ "$MATRIX_BATTERY" = approval-guard1-mutation ] && [ -z "$MATRIX_ROWS" ]; then' "$WORK/webplat_mut_job_ci" \
  && grep -qF 'approval-guard1-mutation matrix child carries no --rows arm' "$WORK/webplat_mut_job_ci" \
  && grep -qF 'if [ "$MATRIX_BATTERY" = approval-guard1-mutation ] && [ -z "$MATRIX_ROWS" ]; then' "$WORK/webplat_mut_job_monitor" \
  && grep -qF 'approval-guard1-mutation matrix child carries no --rows arm' "$WORK/webplat_mut_job_monitor" \
  && _fc_approval_missing=1
grep -qF 'if [ "$MATRIX_BATTERY" != approval-guard1-mutation ] && [ -n "$MATRIX_ROWS" ]; then' "$WORK/webplat_mut_job_ci" \
  && grep -qF 'refusing partial coverage' "$WORK/webplat_mut_job_ci" \
  && grep -qF 'if [ "$MATRIX_BATTERY" != approval-guard1-mutation ] && [ -n "$MATRIX_ROWS" ]; then' "$WORK/webplat_mut_job_monitor" \
  && grep -qF 'refusing partial coverage' "$WORK/webplat_mut_job_monitor" \
  && _fc_unsplit_rows=1
if (( _fc_approval_missing == 1 && _fc_unsplit_rows == 1 )); then
  pass "approval fail-closed shell logic in ci.yml and main-health-monitor.yml pins approval-missing-rows and unsplit-with-rows"
else
  fail "approval fail-closed shell logic is incomplete in ci.yml or main-health-monitor.yml (approval-missing-rows=$_fc_approval_missing/1, unsplit-with-rows=$_fc_unsplit_rows/1) — a matrix-shape regression must refuse the battery instead of silently changing coverage"
fi

awk -F'\t' '$2 == "approval-guard1-mutation" { print $2 "\t" $4 }' "$WORK/webplat_entries_ci" | sort > "$WORK/approval_rows_set_ci"
awk -F'\t' '$2 == "approval-guard1-mutation" { print $2 "\t" $4 }' "$WORK/webplat_entries_monitor" | sort > "$WORK/approval_rows_set_monitor"
if [[ -s "$WORK/approval_rows_set_ci" && -s "$WORK/approval_rows_set_monitor" ]] \
  && diff -q "$WORK/approval_rows_set_ci" "$WORK/approval_rows_set_monitor" >/dev/null 2>&1; then
  pass "ci.yml and main-health-monitor.yml approval rows-arm sets are equal"
else
  fail "ci.yml and main-health-monitor.yml approval rows-arm sets differ — the scheduled monitor would measure a different approval coverage partition than merge gating (ci: $(tr '\n' ' ' < "$WORK/approval_rows_set_ci"); monitor: $(tr '\n' ' ' < "$WORK/approval_rows_set_monitor"))"
fi

# --- run_suite-carried --rows ranges must TILE their battery's DECLARED_TOTAL -----------------
#
# The same hole as the ci.yml-matrix check above, at the OTHER split site: a suite split via
# `run_suite "…-a" bash <file>.test.sh --rows A-B` distributes through the shard manifest —
# there is no ci.yml `rows:` key to read (#8864). The battery's per-leg equality floors
# (_site_seq == DECLARED_TOTAL, EXECUTED == range size) cannot see a gap BETWEEN the
# registered ranges: a DECLARED_TOTAL bump without a re-split runs the new rows in NO leg
# while every leg's own accounting stays green.
#
# EXTRACTION anchors on the run_suite CALL SHAPE and the flag argument — never the label
# (#7103). `#`-onward is stripped PER PHYSICAL LINE before backslash-continuation joining, so
# comment text can neither fabricate nor hide a range — and a comment (full-line or trailing)
# ending in \ cannot swallow a following registration because its backslash is inside the
# stripped span. skip_suite lines are declines — never counted. Quantified PER COMMAND TOKEN:
# a future second --rows suite is checked the day it registers — on ANY command shape, not
# just `bash *.test.sh` (the precedent battery itself is `bash foo-mutations.sh`; an
# unresolvable command token is emitted as <unresolved> and dies at the DECLARED_TOTAL arm).

# Extract: <label>\t<command-token>\t<A-B|UNFLAGGED>, one row per run_suite registration.
# UNFLAGGED rows are emitted only for resolvable `bash <file>.sh` commands — an unflagged
# registration of an unresolvable command carries no checkable DECLARED_TOTAL anyway.
# Command tokens containing `..` are rejected — the token later indexes $REPO_ROOT/… file
# reads, and path traversal has no legitimate spelling here.
awk -v "tokre=--rows[[:space:]]+[^[:space:]\"']+" '
  { line=$0; sub(/#.*/, "", line)
    while (line ~ /\\[[:space:]]*$/) {
      sub(/\\[[:space:]]*$/, "", line)
      if (getline nl) { sub(/#.*/, "", nl); line = line nl } else break
    }
    if (line !~ /^[[:space:]]*run_suite[[:space:]]/) next
    cmd=""
    if (match(line, /bash[[:space:]]+"?[A-Za-z0-9._\/-]+\.sh"?/)) {
      cmd=substr(line, RSTART, RLENGTH); sub(/^bash[[:space:]]+"?/, "", cmd); sub(/"$/, "", cmd)
      if (cmd ~ /\.\./) cmd=""
    }
    label=line; sub(/^[[:space:]]*run_suite[[:space:]]+"?/, "", label); sub(/".*/, "", label)
    if (match(line, tokre)) {
      r=substr(line, RSTART, RLENGTH); sub(/--rows[[:space:]]+/, "", r)
      print label "\t" (cmd != "" ? cmd : "<unresolved>") "\t" r
    } else if (cmd != "") {
      print label "\t" cmd "\tUNFLAGGED"
    }
  }
' "$RUNNER" > "$WORK/run_suite_rows"

# A glob special-cased file must still EMIT coverage — subtracting it from
# ref_glob above trusts exactly that; a dropped-registration special case leaves
# the file absent from BOTH the reference and the union, silently uncovered.
# Two covering shapes exist: a literal label in ref_static (run_suite/skip_suite —
# c4-from-components' gated decline) or a run_suite command token carrying the
# file path (the arm registrations, whose labels are `<stem>-<letter>` instead).
_missing_special="$(comm -23 "$WORK/glob_special" \
  <(cat "$WORK/ref_static" \
        <(awk -F'\t' '$2 != "<unresolved>" { print $2 }' "$WORK/run_suite_rows") \
      | sort -u) \
  | head -5 | tr '\n' ' ')"
if [[ -n "$_missing_special" ]]; then
  fail "glob special-cased file(s) emit no registration: ${_missing_special% } — subtracted from the reference but covering nothing"
fi

# Tokens of interest, in two passes (one each), not a per-token rescan:
#  a) every token with at least one --rows registration
#  b) every resolvable token whose battery file declares DECLARED_TOTAL — the non-vacuity arm:
#     declaring the contract while registering unflagged (or registering a ci.yml-split
#     battery without ranges) is exactly the drift this block exists to redden.
awk -F'\t' '$3 != "UNFLAGGED" { print $2 }' "$WORK/run_suite_rows" | sort -u > "$WORK/rs_flagged_tokens"
awk -F'\t' -v root="$REPO_ROOT" '$2 != "<unresolved>" && $2 != "" { print root "/" $2 }' "$WORK/run_suite_rows" | sort -u > "$WORK/rs_token_files"
_token_files=()
while IFS= read -r _f; do _token_files+=("$_f"); done < "$WORK/rs_token_files"
: > "$WORK/rs_decl_tokens"
if (( ${#_token_files[@]} > 0 )); then
  grep -lE "$_DECL_COUNT_RE" "${_token_files[@]}" 2>/dev/null | sed -e "s|^${REPO_ROOT}/||" | sort -u > "$WORK/rs_decl_tokens" || true
fi
# A DECLARED_TOTAL battery whose authoritative split is carried by a ci.yml
# matrix rows contract is not required to repeat that split in run_suite argv.
# Approval deliberately keeps an UNFLAGGED run_suite registration for local
# full-battery runs; its authoritative CI arms are validated in the
# test-webplat-mutations block above. Flagged run_suite registrations stay in
# the population regardless — only the unflagged declaration is exempted.
comm -23 "$WORK/rs_decl_tokens" "$WORK/ci_matrix_rows_tokens" > "$WORK/rs_decl_tokens_runsuite_scope"
sort -u "$WORK/rs_flagged_tokens" "$WORK/rs_decl_tokens_runsuite_scope" > "$WORK/rs_interesting"

while IFS= read -r _tok; do
  # Per-token state
  awk -F'\t' -v t="$_tok" '$2==t && $3!="UNFLAGGED" {print $1 "\t" $3}' "$WORK/run_suite_rows" > "$WORK/rs_flagged"
  _unflagged_n=$(awk -F'\t' -v t="$_tok" '$2==t && $3=="UNFLAGGED"' "$WORK/run_suite_rows" | wc -l | tr -d ' ')
  _decl="$( [[ -f "$REPO_ROOT/$_tok" ]] && sed -nE "$_DECL_READ_RE" "$REPO_ROOT/$_tok" | head -1 )"
  _ranges_n=$(wc -l < "$WORK/rs_flagged" | tr -d ' ')

  # grep -c prints 0 AND exits 1 on no match — `|| echo 0` would append a second
  # line, so count explicitly instead of chaining (a "0\n0" here misroutes to
  # the multi-assignment arm).
  if [[ -f "$REPO_ROOT/$_tok" ]]; then
    _decl_lines="$(grep -cE "$_DECL_COUNT_RE" "$REPO_ROOT/$_tok" || true)"
  else
    _decl_lines=0
  fi
  if [[ "$_decl_lines" != "0" && "$_decl_lines" != "1" ]]; then
    fail "${_tok} assigns DECLARED_TOTAL ${_decl_lines} times — bash honors the LAST assignment but this guard reads the first; reconcile to exactly one file-scope declaration"
    continue
  fi
  if [[ -z "$_decl" ]]; then
    _labels="$(cut -f1 "$WORK/rs_flagged" | tr '\n' ' ')"
    fail "run_suite carries --rows for ${_tok} (labels: ${_labels% }) but that battery declares no DECLARED_TOTAL — an unsplit job must not ship a --rows contract it ignores"
    continue
  fi
  if (( _ranges_n == 0 )); then
    fail "${_tok} declares DECLARED_TOTAL=${_decl} but its ${_unflagged_n} run_suite registration(s) carry no --rows — the declared split is ignored and every row executes on every registration"
    continue
  fi
  if (( _unflagged_n > 0 )); then
    fail "${_tok} has a MIXED --rows contract: ${_unflagged_n} registration(s) unflagged beside ${_ranges_n} flagged — a dropped flag double-executes rather than loses coverage; state the flag on every registration"
    continue
  fi

  # The -<letter> arm convention is stated where it is load-bearing:
  # regenerate-shard-manifest.py groups same-stem `-<letter>` siblings and pins
  # them to DISTINCT legs. A non-conforming --rows label bypasses that grouping —
  # LPT co-location would then emit a manifest this very check refuses, with no
  # in-generator remedy. Reject the label shape here, naming the contract.
  _bad_lbl="$(cut -f1 "$WORK/rs_flagged" | grep -vE -- '-[a-z]$' | head -1)"
  if [[ -n "$_bad_lbl" ]]; then
    fail "${_tok}: --rows label '${_bad_lbl}' does not end in -<letter> — the arm convention the generator's distinct-legs grouping keys on; rename to <stem>-a/-b/… or the next regen can co-locate the arms"
    continue
  fi

  # Whole-token capture emits the VERBATIM flag argument, so a garbage suffix or
  # triseg spec (`9-16x`, `9-16-24`) reaches here instead of normalizing to a
  # clean range inside the extractor. Fail it by name BEFORE sorting — the
  # comparator's header forbids sorting a file that can hold malformed entries.
  _bad_spec="$(cut -f2 "$WORK/rs_flagged" | grep -vE '^[0123456789]+-[0123456789]+$' | head -1)"
  if [[ -n "$_bad_spec" ]]; then
    fail "${_tok}: malformed --rows spec '${_bad_spec}' — the flag argument must be a bare A-B range; a malformed spec would have normalized silently under the prefix-matching extractor this replaces"
    continue
  fi

  # Sort by lo-bound — registration order in test-all.sh is not the tiling order. The
  # malformed-spec arm directly above is what keeps non-`^[0-9]+-[0-9]+$` entries out of
  # this file — sorting a malformed set is the hazard the comparator's header warns about.
  cut -f2 "$WORK/rs_flagged" | sort -t- -k1,1n > "$WORK/rs_ranges_sorted"
  if _rows_tile_check "$WORK/rs_ranges_sorted" "$_decl"; then
    pass "${_tok}: --rows ranges tile 1..${_decl} contiguously ($(tr '\n' ' ' < "$WORK/rs_ranges_sorted"))"
  else
    fail "${_tok}: --rows ranges do not tile 1..${_decl}: ${_tile_why} — rows outside the union execute nowhere while every leg's own accounting stays green"
    continue
  fi

  # Distinct-legs pin, two reads:
  #  (a) the COMMITTED manifests — a --rows label must be pinned on a leg distinct from its
  #      siblings; an unpinned label leaves placement to the cksum fallback, which can put
  #      both halves on one leg while coverage stays total. Read against the committed TSVs
  #      regardless of SOLEUR_SHARD_MANIFEST[_HEAVY] overrides — those are fixture seams, and
  #      a fixture's own manifest says nothing about the committed pins.
  #  (b) the REALIZED legs (enumerated leg_*/hleg_* files) — only when no manifest override
  #      is bound: under a fixture manifest the halves legitimately hash-fall wherever the
  #      fixture sends them (an empty manifest keeping coverage total is a GREEN contract —
  #      co-location under fallback is wasted leg time, not lost coverage).
  if (( _ranges_n >= 2 )); then
    _legs_ok=1; : > "$WORK/rs_legs"; : > "$WORK/rs_rlegs"
    while IFS=$'\t' read -r _lbl _rr; do
      _leg="$(awk -F'\t' -v l="$_lbl" '$1 == l { print $2; exit }' "$REPO_ROOT/scripts/suite-shard-legs.tsv" "$REPO_ROOT/scripts/suite-shard-legs-heavy.tsv" 2>/dev/null | head -1)"
      if [[ -z "$_leg" ]]; then
        fail "${_tok}: --rows registration '${_lbl}' is not pinned in either shard manifest — its leg is unverifiable (hash-fallback could co-locate the halves). Regenerate: python3 scripts/regenerate-shard-manifest.py --incremental --write"
        _legs_ok=0; break
      fi
      echo "$_leg" >> "$WORK/rs_legs"
      if [[ -z "${SOLEUR_SHARD_MANIFEST:-}" && -z "${SOLEUR_SHARD_MANIFEST_HEAVY:-}" ]]; then
        _hit="$(grep -lxF "$_lbl" "$WORK"/leg_* "$WORK"/hleg_* 2>/dev/null | head -1)"
        [[ -n "$_hit" ]] && basename "$_hit" >> "$WORK/rs_rlegs"
      fi
    done < "$WORK/rs_flagged"
    if (( _legs_ok == 1 )); then
      _uniq=$(sort -u "$WORK/rs_legs" | wc -l | tr -d ' ')
      if (( _uniq != _ranges_n )); then
        fail "${_tok}: --rows halves pin to legs $(tr '\n' ' ' < "$WORK/rs_legs" | sed 's/ /,/g;s/,$//') — two halves on the same leg defeats the split while coverage stays total. Regenerate: python3 scripts/regenerate-shard-manifest.py --incremental --write"
      else
        pass "${_tok}: ${_ranges_n} --rows registrations pin to distinct legs ($(tr '\n' ' ' < "$WORK/rs_legs"))"
      fi
      if [[ -s "$WORK/rs_rlegs" ]]; then
        _runiq=$(sort -u "$WORK/rs_rlegs" | wc -l | tr -d ' ')
        if (( _runiq != _ranges_n )); then
          fail "${_tok}: --rows halves REALIZE onto $(tr '\n' ' ' < "$WORK/rs_rlegs" | sed 's/ /,/g;s/,$//') — the committed pins are distinct but the runner's enumerated assignment co-locates them (fallback or manifest disengagement)"
        fi
      fi
    fi
  fi
done < "$WORK/rs_interesting"

# --- Population completeness, both directions -------------------------------------------------
#
# Direction 1: every literal `--rows A-B` in the runner (and the sourced libs it could hide
# inside) must have been extracted as a flagged row. A range inside a non-line-start
# `x && run_suite …`, an `eval`, a doubled `--rows` on one line, or a heredoc would leave the
# checked population silently while the extractor stays green.
# The lib side of the literal census is RECURSIVE — the old `scripts/lib/*.sh`
# glob reached only depth-1 .sh basenames, so a lib subdirectory file or an
# extensionless shell file held `--rows` literals outside the count (#9035).
# Enumeration contract mirrors Direction-2 below: git's tracked +
# untracked-non-ignored set (the pre-commit drift surface), `*.sh`/`*.bash`
# basenames or extensionless files with a shell shebang, `**/fixtures/**`
# data dirs excluded. An enumeration FAILURE is a verdict, never a silent
# shrink of the literal side.
: > "$WORK/dir1_libs"
git -C "$REPO_ROOT" ls-files -z --cached --others --exclude-standard -- 'scripts/lib' > "$WORK/dir1_enum_raw" 2>"$WORK/dir1_enum_err"
_d1rc=$?
if (( _d1rc != 0 )); then
  fail "Direction-1 lib enumeration failed (git ls-files rc=$_d1rc): $(head -3 "$WORK/dir1_enum_err" | tr '\n' ' ') — the literal-census population is unknown"
else
  while IFS= read -r -d '' _lf; do
    case "/$_lf" in */fixtures/*) continue ;; esac
    # Regular files only — a FIFO/device under --others would block the readers below.
    [[ -f "$REPO_ROOT/$_lf" ]] || continue
    case "$_lf" in
      *.sh|*.bash) printf '%s\0' "$REPO_ROOT/$_lf" >> "$WORK/dir1_libs" ;;
      *) if [[ "${_lf##*/}" != *.* ]] && head -1 "$REPO_ROOT/$_lf" 2>/dev/null | grep -cE >/dev/null "$_SH_SHEBANG_RE"; then
           printf '%s\0' "$REPO_ROOT/$_lf" >> "$WORK/dir1_libs"
         fi ;;
    esac
  done < "$WORK/dir1_enum_raw"
  if [[ ! -s "$WORK/dir1_libs" ]]; then
    fail "Direction-1 lib enumeration returned ZERO shell-bearing files — scripts/lib is empty, renamed, or the pathspec drifted; the literal census would cover only the runner"
  fi
fi
# The runner side drops a skip_suite call's QUOTED re-run line (`skip_suite "<label>" "relevance" \` then
# `"bash <file> --rows A-B"`): it is the printed command that re-runs a declined half (ADR-181 / ADR-262), an
# echo and not an executable registration, so counting it would make every --pr-gated --rows battery red.
_lit_n=$( { sed 's/#.*//' "$RUNNER" | awk 'p ~ /^[[:space:]]*skip_suite / && /^[[:space:]]*"bash / { p=$0; next } { p=$0; print }'; while IFS= read -r -d '' _lf; do sed 's/#.*//' "$_lf"; done < "$WORK/dir1_libs"; } | grep -oE -- '--rows[[:space:]]+[0123456789]+-[0123456789]+' | wc -l | tr -d ' ')
_emit_n=$(awk -F'\t' '$3 != "UNFLAGGED"' "$WORK/run_suite_rows" | wc -l | tr -d ' ')
if (( _lit_n == _emit_n )); then
  pass "literal census: ${_lit_n} '--rows A-B' occurrences in test-all.sh+scripts/lib, all ${_emit_n} extracted"
else
  fail "literal census: ${_lit_n} '--rows A-B' occurrences in test-all.sh/scripts/lib but ${_emit_n} extracted — a range lives outside the line-start run_suite shape (eval, sourced lib, mid-line call, or a doubled flag on one line)"
fi

# Direction 2: every file-scope DECLARED_TOTAL declaration in the suite-bearing trees must be
# reachable by one of the two tiling arms — a --rows battery glob-registered via
# `run_suite "$f"`, registered via a non-bash command shape, or invoked from a sourced lib is
# invisible to the extractor and lands HERE.
# The declaration census is REPO-WIDE, not a two-directory allowlist — a battery
# under tests/, apps/, infra/, or a future tree is inside the property by
# construction (#9035: the old `grep -rlE` over `scripts` + `plugins/soleur/test`
# let a foreign-tree declarer evade entirely). The declaration is the contract.
# Enumeration is `git ls-files --cached --others --exclude-standard` (precedent:
# apps/web-platform/infra/web-host-provisioner-parity.test.sh enumerates its
# `*.tf` universe with the identical form and fails loudly on nonzero rc) ∩
# shell predicate — `*.sh`/`*.bash` basename, or extensionless file with a
# shell shebang — minus `**/fixtures/**` data dirs. NOTE the `--others` arm:
# an unregistered fixture file is untracked, and an untracked file inside the
# enumeration tree is exactly the pre-commit drift this census exists to see —
# a scratch `.sh` declaring DECLARED_TOTAL under a developer's tree reds the
# guard locally, which is intended (the declaration is the contract), and
# ignored paths (node_modules, .worktrees, build output) stay outside by
# `--exclude-standard`. This is the guard's first `git` call: an enumeration
# failure fails loudly and an EMPTY census fails closed — a blind census
# reporting green is the worst outcome here.
_census_ok=1
: > "$WORK/decl_census"
git -C "$REPO_ROOT" ls-files -z --cached --others --exclude-standard > "$WORK/decl_enum_raw" 2>"$WORK/decl_enum_err"
_d2rc=$?
if (( _d2rc != 0 )); then
  fail "Direction-2 census enumeration failed (git ls-files rc=$_d2rc): $(head -3 "$WORK/decl_enum_err" | tr '\n' ' ') — the census population is unknown, so every reachability verdict below is ungrounded"
  _census_ok=0
else
  : > "$WORK/decl_shell_files"
  while IFS= read -r -d '' _cand; do
    case "/$_cand" in */fixtures/*) continue ;; esac
    # Regular files only — a FIFO/device under --others would block the readers below.
    [[ -f "$REPO_ROOT/$_cand" ]] || continue
    case "$_cand" in
      *.sh|*.bash) printf '%s\0' "$REPO_ROOT/$_cand" >> "$WORK/decl_shell_files" ;;
      *) if [[ "${_cand##*/}" != *.* ]] && head -1 "$REPO_ROOT/$_cand" 2>/dev/null | grep -cE >/dev/null "$_SH_SHEBANG_RE"; then
           printf '%s\0' "$REPO_ROOT/$_cand" >> "$WORK/decl_shell_files"
         fi ;;
    esac
  done < "$WORK/decl_enum_raw"
  if [[ ! -s "$WORK/decl_shell_files" ]]; then
    fail "Direction-2 census enumerated ZERO shell-bearing files — the enumeration is blind and every reachability verdict below is vacuous"
    _census_ok=0
  else
    pass "Direction-2 census enumerated $(tr -cd '\0' < "$WORK/decl_shell_files" | wc -c | tr -d ' ') shell-bearing files repo-wide (tracked + untracked, minus fixtures/)"
    if xargs -0 grep -lE "$_DECL_COUNT_RE" < "$WORK/decl_shell_files" 2>"$WORK/decl_grep_err" | sort -u > "$WORK/decl_census"; then
      : # matches found — census populated
    elif [[ -s "$WORK/decl_grep_err" ]]; then
      fail "Direction-2 declaration grep reported errors: $(head -3 "$WORK/decl_grep_err" | tr '\n' ' ') — the census may be partially enumerated, so every reachability verdict below is ungrounded"
      _census_ok=0
    elif [[ ! -s "$WORK/decl_census" ]]; then
      # The repo ALWAYS declares ≥2 contracts (this battery's sibling battery and
      # the lint-orphan battery), so an empty census is not a legal state — it means
      # the declaration regex drifted blind or the grep step failed silently.
      fail "DECLARED_TOTAL census is empty — enumeration ran but matched no declarers; the repo always declares at least two --rows contracts, so the declaration regex drifted blind"
      _census_ok=0
    fi
  fi
fi
grep -oE 'bash[[:space:]]+[A-Za-z0-9._/-]+\.sh[[:space:]]+--rows[[:space:]]+"?\$\{\{[[:space:]]*matrix\.rows' "$CI_YML" | awk '{print $2}' | sort -u > "$WORK/ciyml_rows_files.direct"
cat "$WORK/ciyml_rows_files.direct" "$WORK/ci_matrix_rows_tokens" | sort -u > "$WORK/ciyml_rows_files"
while IFS= read -r _df; do
  _rel="${_df#$REPO_ROOT/}"
  if awk -F'\t' -v t="$_rel" '$2==t {f=1} END{exit !f}' "$WORK/run_suite_rows"; then
    continue
  elif grep -qxF "$_rel" "$WORK/ciyml_rows_files"; then
    continue
  else
    fail "DECLARED_TOTAL-declaring file '${_rel}' is registered in NEITHER run_suite argv nor a ci.yml rows: run step — a range contract this guard cannot tile (glob-loop registration? sourced-lib battery?)"
    _census_ok=0
  fi
done < "$WORK/decl_census"
if (( _census_ok == 1 )); then
  pass "DECLARED_TOTAL census: every declaring file is reachable by a tiling arm ($(wc -l < "$WORK/decl_census" | tr -d ' ') files)"
fi

if [[ ! -s "$WORK/rs_interesting" ]]; then
  fail "extracted ZERO --rows-carrying or DECLARED_TOTAL-declaring registrations — the extractor drifted blind, so every verdict above is vacuous"
fi

# POSITIVE CONTROL on the range-tiling comparator — feed it a gapped union (1-8 + 10-16 vs
# DECLARED_TOTAL=16) and require the gap to be reported. Without this row, the comparator can
# be neutered to always-succeed and every tiling verdict above is decorative (mirrors the
# totality_holds positive control upstream).
printf '1-8\n10-16\n' > "$WORK/rs_control_ranges"
if _rows_tile_check "$WORK/rs_control_ranges" 16; then
  fail "POSITIVE CONTROL: the --rows tiling comparator reports a gapped union (1-8 + 10-16 vs DECLARED_TOTAL=16) as TILED. It is neutered, so every run_suite --rows verdict above is decorative."
else
  pass "positive control: the --rows tiling comparator detects the gap (${_tile_why})"
fi

# --- ASSERTION FLOOR --------------------------------------------------------------------------
#
# Reported with printf + exit 1, NEVER through fail() — the helper this floor exists to
# backstop is exactly the thing one edit disarms (ADR-193).
MIN_ROWS=61
TOTAL=$(( PASS + FAIL ))
if (( TOTAL < MIN_ROWS )); then
  printf 'FAIL: assertion floor — %d rows executed, expected at least %d. The suite did not run to completion, so its verdict is not evidence.\n' "$TOTAL" "$MIN_ROWS" >&2
  exit 1
fi

echo ""
echo "scripts-shard-totality.test.sh: $TOTAL rows, $PASS passed, $FAIL failed"
# VERDICT IS REPORTED THE WAY THE FLOOR IS (#7902 review, P2).
if (( FAIL > 0 )); then
  printf 'VERDICT: %d of %d rows FAILED — this suite is RED.\n' "$FAIL" "$TOTAL" >&2
  exit 1
fi
echo "All tests passed"
