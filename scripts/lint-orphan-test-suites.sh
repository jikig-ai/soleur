#!/usr/bin/env bash
# lint-orphan-test-suites.sh -- fail when a tracked *.test.sh ANYWHERE in the repo is run by
# no runner, or when a required nested RUNNER is de-registered from test-all.sh.
#
# WHY (#6734, widened by #7402): a test added to a file nothing executes gates nothing while
# looking exactly like coverage -- strictly worse than having no test at all, because the
# green summary is read as evidence. #6734 found three such suites under scripts/; #7402
# found that the same check, scoped to `scripts/*.test.sh`, was blind to the other ~270
# tracked suites and that 9 of them ran in ZERO runners.
#
# THE PRODUCER IS `git ls-files '*.test.sh'` -- the whole repo, not a directory list. A walk
# scoped to any directory answers a question about that directory; the property this file
# asserts is about the REPOSITORY, and every directory-scoped version of it has eventually
# been outgrown by a suite added one directory over. Scope note (deliberate, not an
# oversight): the producer is keyed on the `*.test.sh` SUFFIX, so the `test-<name>.sh`
# convention used under tests/scripts/ and tests/commands/ is outside it. Each directory has
# its own dedicated loop below: tests/commands/ since #7442, tests/scripts/ since #7718 --
# a second producer keyed on the `test-*.sh`/`test_*.py` conventions, checking every
# suite-named basename against the explicit `run_suite` lines that are that directory's ONLY
# registration mechanism. (An earlier revision of this note claimed tests/scripts/ was
# "floored by .github/scripts/test/run-all.sh's own MIN_SUITES" -- false: that runner globs
# `$DIR/test-*.sh` with DIR=.github/scripts/test and never looks at tests/scripts/.)
#
# THE COVERED SET IS A UNION OF SIX REGISTRATION SURFACES, enumerated below at their point of
# use. Six, not one: a linter that only knew test-all.sh would report all 98 infra suites as
# orphans, and one that only knew the single-line `run: bash …` workflow shape would report
# workspaces-luks-loopback.test.sh as an orphan when it demonstrably runs in CI under
# `sudo bash` inside a multi-line `run: |` block.
#
# THIS FILE HAS A COMPANION SUITE (scripts/lint-orphan-test-suites.test.sh) and needs one.
# The earlier header claimed the opposite -- "deliberately ~20 lines with NO companion
# .test.sh" -- and that stopped being true long before it was corrected: the file was 396
# lines with four independent checks, and scripts/lint-workflows.sh cited it as precedent for
# going untested. A guard whose failure mode is "silently stops detecting" cannot be proved by
# reading it; the companion suite mutates each of the six surfaces individually and asserts
# this file reddens.
#
# Exclusions carry a REASON and a tracking issue, and are keyed on the REPO-RELATIVE PATH.
# The point is that skipping is a recorded decision, not a silent absorption.

set -euo pipefail

# LC_ALL=C, EXPORTED, and pinned again on every sort/comm below.
#
# `comm` requires both inputs sorted in the SAME collation it uses to compare them. Under a
# UTF-8 locale glibc's sort ignores punctuation at the primary level, so `a-b/c.test.sh` and
# `a/b-c.test.sh` order differently than byte order -- and `comm` then reads its own input as
# unsorted and emits an undefined diff. Measured on this repo: the default locale produced 48
# phantom orphans, every one of them a registered suite. The export covers the whole script
# (including the child processes it invokes); the per-command pins survive someone deleting
# the export, which is the edit most likely to happen.
export LC_ALL=C

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNNER="$REPO_ROOT/scripts/test-all.sh"
WORKFLOW_DIR="$REPO_ROOT/.github/workflows"
INFRA_VALIDATION_WF="$WORKFLOW_DIR/infra-validation.yml"
INFRA_RUNNER="$REPO_ROOT/apps/web-platform/infra/run-registered-suites.sh"

# repo-relative path | reason (must cite a tracking issue)
#
# KEYED ON THE PATH, NOT THE BASENAME (#7402). A basename key was safe while this file walked
# one flat directory and is unsafe repo-wide: measured, `argv-ceiling.test.sh` exists under
# both drain-prs/test/ and skill-security-scan/test/, and `parity.test.sh` under both
# constraint-scaffold/test/ and linear-fetch/test/. A basename exclusion would silently
# absorb a suite nobody decided to skip -- the exact silent absorption this mechanism exists
# to prevent, introduced by the mechanism itself.
#
# EMPTY IS THE GOAL STATE. lint-agents-enforcement-tags.test.sh was excluded
# here as a pre-existing failure (7/9) tracked in #6751; #7172 fixed the
# defect, registered both suites in test-all.sh, and removed the exclusion.
# Leaving a stale exclusion behind would re-hide the next regression in the
# very suite that was just repaired.
#
# CROSS-CHECKED historically against the registration gate's old EXCLUSIONS array
# (#7402 step 8). That array is gone: since #8736 the runner's PRIVILEGED_WHY map
# is the only exclusion list over this domain — the three root-requiring loopback
# suites are derived-but-not-executed (the surface-3/--enumerate arm already
# excludes them) and covered by surface 6's explicit `sudo bash` steps. A
# privileged pin here would still be wrong for the same reason: this file asks
# "does anything run it?", and the sudo surface answers yes.
EXCLUSIONS=()

fails=0

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- The producer -----------------------------------------------------------------------
# One line, deliberately: it is the single point where this guard could silently start
# certifying a subset. Its companion suite mutates exactly this line two ways -- to enumerate
# zero (the vacuity direction) and to enumerate the pre-#7402 `scripts/*.test.sh` subset (the
# plausible-subset direction, which clears a zero-check and prints a clean report).
git -C "$REPO_ROOT" ls-files '*.test.sh' | LC_ALL=C sort -u > "$WORK/tracked"
tracked_n=$(wc -l < "$WORK/tracked" | tr -d ' ')

# The full index, once. The declared-edge and relevance arms below membership-test
# every declared path element; doing that as a per-element `git ls-files
# --error-unmatch` exec costs ~0.1-0.3s × ~600 elements per invocation — measured
# as the dominant term in the mutation battery's per-row spend (#8322 CI: the
# test-scripts shard hit its 60m ceiling). One ls-files + an in-memory string
# scan answers the same question at ~µs per element.
#
# SEMANTIC PARITY with --error-unmatch on a single arg: the pathspec matches when
# the path is an index member OR a directory prefix under which index entries
# live — arrays here carry both shapes (`apps/web-platform/` and
# `plugins/soleur` style bare dirs), so the helper checks both. The one residual
# difference is glob metacharacters in the declared path itself (pathspec vs
# [[ == ]] pattern semantics) — `glob:` members carry `*` in their tails, but the
# declared-member census's `glob:*` arm handles them before this helper sees them.
_TRACKED_SET=$'\n'"$(git -C "$REPO_ROOT" ls-files)"$'\n'
_tracked_member() {
  [[ "$1" == "." ]] && { [[ "$_TRACKED_SET" != $'\n'$'\n' ]]; return; }
  [[ "$_TRACKED_SET" == *$'\n'"$1"$'\n'* ]] && return 0
  local d="${1%/}"
  d="${d%/.}"
  [[ "$_TRACKED_SET" == *$'\n'"$d/"* ]]
}

# PRODUCER FLOOR. A zero-check alone cannot see the failure that matters most here: narrowing
# the producer back to one directory leaves it enumerating 70 real files, passes every
# per-surface zero-check, finds no orphans among them, and prints `orphan test suites: none`
# -- byte-identical to a healthy repo. Only a count floor separates "certified the repo" from
# "certified a corner of it".
#
# ABSOLUTE and hand-ratcheted, like REQUIRED_RUNNERS' floor below and for the same stated
# reason: there is no second producer in the tree to derive it from, and deriving it from
# `git ls-files` would be deriving the floor from its own subject.
#
# 320 against 342 measured 2026-08-13. It was 250, and that was too loose: measured at review,
# narrowing the producer to `-- apps plugins scripts` drops all 43 `.claude/**` suites, still
# enumerates 299, clears a 250 floor, leaves every per-surface zero-check non-zero (s3/s4/s6
# all live under `apps/`), and prints `0 orphaned` over a repo it stopped walking. Slack in a
# floor is not safety margin, it is narrowing budget. Keep just enough for a real cleanup.
MIN_TRACKED_SUITES=320
if (( tracked_n < MIN_TRACKED_SUITES )); then
  echo "ERROR: the *.test.sh walk enumerated ${tracked_n} tracked suites, below the floor of ${MIN_TRACKED_SUITES} -- the producer is narrowed or broken, so every check below certified a SUBSET of the repo while reporting on all of it." >&2
  fails=$((fails + 1))
fi

# A COUNT cannot see a narrowing that stays above the floor, and it cannot see a SUBSTITUTION
# at all -- the defect class this very PR exists to close, one level up. So assert the SET of
# top-level roots the producer reached, not how many files it returned. A narrowing that drops
# an entire root reds here even when the count survives, and it names the root.
#
# Derived from the producer's own output and compared against an explicit expected set: the
# expected side is the decision point, so adding a root is a deliberate edit rather than a
# silent widening.
# Measured, not guessed: the first cut of this line listed `tests` from memory and the check
# reddened on its own first run -- `tests/` uses a `test-*.sh` convention this producer does
# not match. Re-derive with:
#   git ls-files '*.test.sh' | awk -F/ 'NF{print $1}' | LC_ALL=C sort -u
EXPECTED_SUITE_ROOTS=".claude .github apps plugins scripts"
actual_roots="$(awk -F/ 'NF{print $1}' "$WORK/tracked" | LC_ALL=C sort -u | tr '\n' ' ')"
actual_roots="${actual_roots% }"
# Non-vacuity: an empty derivation must never be compared as a legitimate set. (It was, on the
# first cut of this check -- the producer's output is a FILE, not an array, so `${tracked[@]}`
# expanded to nothing. It reddened rather than passing, which is the only reason it was cheap.)
if [[ -z "$actual_roots" ]]; then
  echo "ERROR: the root derivation produced an EMPTY set from ${WORK}/tracked -- the extraction broke, so the comparison below would be meaningless." >&2
  fails=$((fails + 1))
fi
# SUPERSET, not equality — and the asymmetry is the whole point.
#
# The hazard this closes is a root DISAPPEARING: the producer silently stops walking it and
# every "covered" verdict below excludes it while the report still says 0 orphaned. So every
# expected root must be PRESENT.
#
# A root APPEARING is a different and much weaker concern, and it is already covered: a suite
# under a brand-new root matches no surface, so the orphan walk itself reports it by name (rows
# M2 and M16 in the companion suite create suites under `tools/` and `docs/deep/nested/` and
# assert exactly that). Demanding equality here would therefore red on a legitimate new
# directory AND break those two fixtures — which is precisely what it did on its first run,
# caught by M16 rather than by review.
_missing_roots=""
for _r in $EXPECTED_SUITE_ROOTS; do
  case " $actual_roots " in
    *" $_r "*) ;;
    *) _missing_roots="${_missing_roots}${_r} " ;;
  esac
done
if [[ -n "$_missing_roots" ]]; then
  echo "ERROR: the *.test.sh walk reached roots [${actual_roots}] but did NOT reach [${_missing_roots% }] -- the producer stopped walking a root it is expected to cover, so every 'covered' verdict below silently excludes it. A count floor cannot see this: dropping .claude/** leaves 299 suites, above any floor loose enough not to red on a real cleanup." >&2
  fails=$((fails + 1))
fi

# --- Surface 1: explicit `run_suite … bash <path>` lines in test-all.sh --------------------
# Extracted from COMMAND position -- the token after `bash` -- never from anywhere on the
# line. run_suite's first argument is a free-form display LABEL, so a pattern that accepts the
# path anywhere after `run_suite ` is satisfied by the label alone. Measured at #7103:
# `run_suite "…/run-registered-suites.sh" bash -c true` left this linter reporting
# `orphan test suites: none` while the runner it named executed nothing.
sed -nE 's/^[[:space:]]*run_suite[[:space:]].*[[:space:]]bash[[:space:]]+"?([A-Za-z0-9._\/-]+\.test\.sh)"?([[:space:]].*)?$/\1/p' \
  "$RUNNER" | LC_ALL=C sort -u > "$WORK/raw1"

# --- Surface 2: the auto-discovery globs, ASKED OF THE RUNNER ------------------------------
# `test-all.sh --print-suite-globs` is a contract, not a parse. This file must NEVER carry its
# own copy of the patterns: with a copy, deleting a pattern from the runner stops those suites
# running while this linter, reading its stale duplicate, still reports them covered and exits
# 0. The guard would be blind to the one mutation it exists to catch, by construction.
#
# Fail CLOSED if the flag is gone: a runner that does not answer prints nothing on stdout and
# exits 2 (the flag reads as an unknown TEST_GROUP), so an unchecked capture would silently
# yield an empty pattern set and turn every glob-registered suite into a phantom orphan.
# SOLEUR_DISABLE_SESSION_STATE=1 is LOAD-BEARING, not hygiene. This is a read-only metadata
# query and must never serialize on anything — but the handler it targets sits before
# `tc_acquire` by placement alone, and placement is exactly what a future edit can change.
#
# Measured 2026-08-13: with the handler moved (or mutated) past `tc_acquire`, this invocation
# falls through into the advisory lock. When the linter runs as a registered suite INSIDE
# `test-all.sh`, the lock is held by its own parent, so the child can never acquire it — it
# waits the full `TC_LOCK_TIMEOUT` (900 s) and only then proceeds. Observed with four such
# children parked in `do_wait` at once, adding tens of minutes to a local shard.
#
# CI never sees it (`tc_acquire` returns early when `CI` is set), so this can only ever punish
# the local gate — which is the gate people stop running when it gets slow.
#
# With the kill switch set, a moved handler still fails CLOSED and fast: the flag reads as an
# unknown TEST_GROUP, the runner exits 2, and the `globs_rc != 0` branch below fires. The switch
# removes the 900 s wait, never the detection.
# `env -u TEST_GROUP` is the OTHER half, and it is the one that matters most.
#
# The fallback this whole block relies on is "an unhandled `--print-suite-globs` reads as an
# unknown TEST_GROUP, so the runner exits 2 and we fail closed". That sentence is only true when
# TEST_GROUP is UNSET. This linter runs as a registered suite inside `test-all.sh`; whenever the
# caller exported `TEST_GROUP=<shard>` (the monitor's step env, or a developer's shell) the child
# inherited a *valid* group — until #11939 the runner kept it exported — so the unknown-group branch is never
# reached, and instead of exiting 2 the mutant RUNS THE ENTIRE SHARD. That shard contains this
# suite, which mutates and re-invokes again: unbounded recursion.
#
# Measured 2026-08-13, before the runner dropped the export attribute (#11939), and it is not subtle:
#   TEST_GROUP unset    -> 17 rows, 65 passed, 10 s
#   TEST_GROUP=scripts  -> still running at 120 s, three nested copies of the suite alive at once
# It reproduced under a caller that exported the group (the monitor's step env, the documented local
# exit gate `TEST_GROUP=scripts bash scripts/test-all.sh`). The runner now drops the attribute, so the
# scrub below is defence in depth for direct runs and for any caller that exports it, and must stay.
# It did NOT reproduce standalone, which is exactly why it survived: the suite's own green run
# leaves TEST_GROUP unset.
#
# Clearing it makes the fail-closed path unconditional — independent of whatever the caller's
# environment happens to hold, which is the only form of "fail closed" worth the name.
# `-u SCRIPTS_SHARD` (#7902) is the same argument one variable further out. CI now sets
# SCRIPTS_SHARD=k/N as a JOB-level env on the sharded scripts leg, so it is in the environment
# of every step and every child — this linter included, and its runner invocation with it.
#
# Stated honestly: this is defence in depth TODAY, not a live bug. The `--print-suite-globs`
# handler returns before the runner's SCRIPTS_SHARD block is reached, so a malformed inherited
# value cannot currently reach the exit-2 path and a valid one changes nothing. What the clear
# buys is that the guarantee stops depending on the ORDER of two blocks in a 2400-line file —
# the same reason `-u TEST_GROUP` is here rather than trusting the caller.
globs_rc=0
env -u TEST_GROUP -u SCRIPTS_SHARD -u SOLEUR_ENUM_DEADLINE_S SOLEUR_DISABLE_SESSION_STATE=1 bash "$RUNNER" --print-suite-globs > "$WORK/globs" 2>/dev/null || globs_rc=$?
globs_n=$(wc -l < "$WORK/globs" | tr -d ' ')
if (( globs_rc != 0 )) || (( globs_n < 1 )); then
  echo "ERROR: 'bash scripts/test-all.sh --print-suite-globs' exited ${globs_rc} and printed ${globs_n} pattern(s) -- this linter derives the auto-discovery surface from that flag, so without it every glob-registered suite would be reported as an orphan. Restore the flag rather than re-copying the patterns here." >&2
  fails=$((fails + 1))
fi
: > "$WORK/raw2"
while IFS= read -r pattern; do
  [[ -n "$pattern" ]] || continue
  # Expanded from REPO_ROOT so the patterns mean what they mean in the runner, which `cd`s
  # nowhere and expands them against the repo root it is invoked from.
  ( cd "$REPO_ROOT" && for f in $pattern; do [[ -f "$f" ]] && printf '%s\n' "$f"; done ) >> "$WORK/raw2" || true
done < "$WORK/globs"
LC_ALL=C sort -u -o "$WORK/raw2" "$WORK/raw2"

# Glob members the loop special-cases AND diverts to literal `run_suite … bash <file>` argv
# land in BOTH surfaces — subtract only those, or the double-coverage check reds on a
# legitimate diversion (#11562's retired replay-split shape). A special case that emits
# skip_suite only (c4-from-components) stays glob-covered; surface 1 never saw it anyway.
grep -oE '"\$f" == "[^"]+"' "$RUNNER" | sed 's/.*== "//; s/"$//' | LC_ALL=C sort -u > "$WORK/glob_special"
comm -12 "$WORK/glob_special" "$WORK/raw1" > "$WORK/glob_diverted"
comm -23 "$WORK/raw2" "$WORK/glob_diverted" > "$WORK/raw2.f" && mv "$WORK/raw2.f" "$WORK/raw2"

# --- Surface 3: the infra suites, DELEGATED to run-registered-suites.sh --------------------
# Three authorities already derive over this one domain (this file, run-registered-suites.sh's
# own untracked-file report, and .github/scripts/test/test-infra-suite-registration.sh) and
# they disagreed on method. Re-grepping infra-validation.yml here would make a fourth.
# `--enumerate` prints the runner's OWN EXECUTE set (the derived set minus the privileged
# sudo suites, which are covered by surface 6's `run: |` multi-line arm instead) — a change
# to that derivation cannot silently desynchronise from what this file believes runs
# (#7402 step 8).
#
# INFRA_ORPHAN_LIST=/dev/null suppresses the runner's own untracked-file section, for two
# reasons. (1) It prints its members with the same two-space indent as the derived list —
# consuming it would double-count. (2) It costs per-candidate `git` calls against 0.03 s
# without it.
infra_rc=0
( cd "$REPO_ROOT" && INFRA_ORPHAN_LIST=/dev/null bash "$INFRA_RUNNER" --list ) > "$WORK/infra_list" 2>/dev/null || infra_rc=$?
( cd "$REPO_ROOT" && bash "$INFRA_RUNNER" --enumerate ) > "$WORK/infra_enum" 2>/dev/null || infra_rc=$?
# The --list header states the count the runner DERIVED (on disk = registered). The
# SUITE_REGISTRATION rows state the count it EXECUTES. Their difference is the
# privileged set, printed as `  SKIP privileged:` lines — assert all three agree:
# a header saying 146 over an execute set this file read as 3 is a broken parse, and
# a broken parse here manufactures phantom orphans a reader would rightly ignore.
infra_declared=$(sed -nE 's/^Derived ([0-9]+) registered infra suite.*/\1/p' "$WORK/infra_list" | head -1)
infra_priv=$(grep -c '^  SKIP privileged: ' "$WORK/infra_list" || true)
# DEDICATED suites (#12941) are derived, never executed by the runner (Q25), and --enumerate omits
# them (no leg times them); their CI coverage is a `run: bash` step, which surfaces 5/6 already read.
infra_ded=$(grep -c '^  SKIP dedicated: ' "$WORK/infra_list" || true)
sed -nE 's/^SUITE_REGISTRATION\t(.*\.test\.sh)$/\1/p' "$WORK/infra_enum" | LC_ALL=C sort -u > "$WORK/raw3"
infra_parsed=$(wc -l < "$WORK/raw3" | tr -d ' ')
# SURFACE-3 FLOOR. The declared-vs-parsed check below compares two numbers that move TOGETHER:
# narrow run-registered-suites.sh's derivation and both shrink, they still agree, and surface 5
# (defined as "all workflow bash matches MINUS surface 3's output") grows by exactly the paths
# surface 3 dropped -- so s3+s5 is unchanged, covered is unchanged, orphans stay 0. Surface 3 is
# the only surface backed by a runner that actually EXECUTES its list, so its silent shrinkage is
# the most consequential blind spot in the union. Absolute, hand-ratcheted, and deliberately not
# derived from raw3 (that would be the floor deriving itself from its own subject).
MIN_INFRA_DERIVED=135
if (( infra_parsed < MIN_INFRA_DERIVED )); then
  echo "ERROR: surface 3 derived only ${infra_parsed} infra suites, below the floor of ${MIN_INFRA_DERIVED} -- run-registered-suites.sh's derivation has narrowed. This is invisible to the declared-vs-parsed check (both numbers shrink together) and to the totals (surface 5's subtraction absorbs exactly the dropped paths), so nothing else in this file can see it." >&2
  fails=$((fails + 1))
fi
if (( infra_rc != 0 )) || [[ -z "$infra_declared" ]] || (( infra_parsed + infra_priv + infra_ded != infra_declared )); then
  echo "ERROR: 'run-registered-suites.sh' exited ${infra_rc}; --list declared '${infra_declared:-<no header>}' derived suites (${infra_priv} privileged, ${infra_ded} dedicated) while --enumerate recovered ${infra_parsed} executable -- the infra registration surface is not readable, so every infra suite would be judged against an incomplete covered set." >&2
  fails=$((fails + 1))
fi

# --- Surface 4: the per-app `main.test.sh` hook in infra-validation.yml ---------------------
# One workflow step (`if [[ -f main.test.sh ]]; then bash main.test.sh; fi`, run with
# `working-directory: ${{ matrix.directory }}`) registers a suite in EVERY infra root at once,
# without naming any of them. Nothing else in this file can see that: the path on the step is
# relative, so surfaces 5 and 6 extract `main.test.sh`, which matches no tracked path.
#
# The matrix directories are computed at run time from the diff, so they cannot be read out of
# the YAML. What CAN be read is the producer's two infra-root families, stated in the
# `Find changed infra directories` step: `apps/*/infra` and `infra/<name>`. Presence of the
# hook step is the condition; the two families are the domain.
: > "$WORK/raw4"
if grep -qE '^[[:space:]]*bash[[:space:]]+main\.test\.sh[[:space:]]*$' "$INFRA_VALIDATION_WF"; then
  git -C "$REPO_ROOT" ls-files 'apps/*/infra/main.test.sh' 'infra/*/main.test.sh' \
    | LC_ALL=C sort -u > "$WORK/raw4"
fi

# --- Surface 5: single-line `run: … bash <path>.test.sh` in any workflow --------------------
# Every workflow, INCLUDING infra-validation.yml, minus whatever surface 3 already derived.
# Subtracting surface 3's actual output (rather than excluding the file, or excluding a path
# prefix) is what keeps the two surfaces disjoint AND complete — since #8736 the infra
# suites are glob-registered (presence is registration) rather than step-registered, so
# surface 5's infra membership is now ordinarily EMPTY and it exists for the other
# workflows' explicit `run: bash …test.sh` steps.
#
# Disjointness is DESIRABLE but NOT achieved, and the difference is asserted rather than
# claimed. Measured 2026-08-13: five suites were legitimately covered twice; the array holds nine as of #13445 (eight as of #12396, seven as of #9927, six before that) -- registered both
# locally (test-all.sh) and in a CI workflow, which is belt-and-braces, not a defect. They are
# listed in DOUBLE_COVERED_ACK below and the check fails on any suite not in that array.
#
# An earlier revision of this comment asserted disjointness flatly while the live tree carried
# violations of it, and enforced the invariant only inside the companion suite's synthetic
# battery -- so the guarantee existed in prose and nowhere else. That matters because the next
# author reads it when deciding whether a mutation row proves anything. The residual hazard is
# real and now visible: the covered set is a UNION, so two surfaces matching one suite
# make a single-surface de-registration a silent no-op, and any mutation row aimed at it
# passes green while the suite stops running.
# An optional `exec` prefix is the same registration: `exec bash <suite>` replaces the step shell with the
# suite so the runner's TERM reaches the suite's own trap (added for #12517). Both workflow
# surfaces accept it; the sed below strips everything up to `bash`, so the derived path is unchanged.
grep -hEo 'run:[[:space:]]+(exec[[:space:]]+)?(sudo[[:space:]]+)?bash[[:space:]]+[A-Za-z0-9._/-]+\.test\.sh' \
  "$WORKFLOW_DIR"/*.yml 2>/dev/null | sed -E 's/.*bash[[:space:]]+//' \
  | LC_ALL=C sort -u > "$WORK/raw5all" || true
LC_ALL=C comm -23 "$WORK/raw5all" "$WORK/raw3" > "$WORK/raw5"

# --- Surface 6: `bash <path>.test.sh` inside a multi-line `run: |` block ---------------------
# The line carries no `run:` -- it is a body line of a block scalar -- and it may carry a
# prefix. Its members today are the three privileged `sudo bash` loopback suites in
# infra-validation.yml's deploy-script-tests-fixed job (#8736) — suites that need root
# for losetup/luksFormat/dmsetup and so are derived-but-not-executed by surface 3's
# runner (#7076).
#
# THIS SURFACE IS WHY ZERO ORPHANS IS SATISFIABLE. Without it that suite is reported as an
# orphan while it demonstrably runs in CI, and the only ways to make the report green would
# have been to excuse it with an exclusion (a false statement about a suite that runs) or to
# stop believing the report. Disjoint from 3 and 5 by construction: both of those require
# `run:` on the same line.
grep -hEo '^[[:space:]]*(exec[[:space:]]+)?(sudo[[:space:]]+)?bash[[:space:]]+[A-Za-z0-9._/-]+\.test\.sh' \
  "$WORKFLOW_DIR"/*.yml 2>/dev/null | sed -E 's/.*bash[[:space:]]+//' \
  | LC_ALL=C sort -u > "$WORK/raw6" || true

# --- Consumed-workflows enumeration completeness (#9340, ADR-262 addendum) ---------------------
# LINT_ORPHAN_BATTERY_PATHS narrowed its .github/workflows edge from the whole directory to the
# committed enumeration in scripts/lint-orphan-consumed-workflows.txt: only a workflow whose text
# can feed surfaces 5/6 — one that names `.test.sh` — can change the covered set, so only those
# workflows arm the battery. That is sound ONLY while the enumeration stays COMPLETE in the one
# direction that matters: every workflow matching `grep -lE '\.test\.sh'` must be listed, else a
# new workflow carrying suite registrations changes surfaces 5/6 while the battery stays declined
# on its own diff. (The reverse — a listed workflow that stops consuming — over-arms, never
# under-arms, so it is allowed rather than flagged. The enumeration file is itself an element of
# LINT_ORPHAN_BATTERY_PATHS, which is what re-arms the battery on the same diff that updates it.)
#
# This arm lives in the UNGATED leg on purpose: it runs on every diff, so it cannot be declined
# out of existence by the gate it protects.
ENUM_FILE="$REPO_ROOT/scripts/lint-orphan-consumed-workflows.txt"
# *.yml AND *.yaml — Actions accepts both spellings, so globbing only one would silently stop
# seeing a consumed workflow the day somebody commits the other form. nullglob keeps an absent
# *.yaml glob from reaching grep as a literal pattern (today the directory carries zero).
shopt -s nullglob
_consumed_workflows=( "$WORKFLOW_DIR"/*.yml "$WORKFLOW_DIR"/*.yaml )
shopt -u nullglob
_consumed_rc=0
if (( ${#_consumed_workflows[@]} > 0 )); then
  grep -lE '\.test\.sh' "${_consumed_workflows[@]}" 2>/dev/null \
    | sed "s|^${REPO_ROOT}/||" | LC_ALL=C sort -u > "$WORK/consumed_live" || _consumed_rc=$?
else
  : > "$WORK/consumed_live"
  _consumed_rc=1
fi
# AN EMPTY OR BROKEN DERIVATION IS A NAMED ERROR, never a bare `set -e` abort: under pipefail a
# grep exit 1 ("no matches") or >= 2 (unreadable operand) would kill the script mid-pipeline
# with nothing attributable, and an empty live set makes `live ⊆ enumeration` below pass
# VACUOUSLY — the worst shape, the guard certifying a subset while reporting completeness.
if (( _consumed_rc >= 2 )); then
  echo "ERROR: the consumed-workflow derivation FAILED — grep exited ${_consumed_rc} over the .github/workflows glob (an unreadable operand), so the comparisons below measured an unreadable input rather than the consumed set." >&2
  fails=$((fails + 1))
fi
_consumed_n=$(wc -l < "$WORK/consumed_live" | tr -d ' ')
# VACUITY FLOOR. The floor is a tripwire for a NARROWING derivation, not a target — live is
# ~60 members today; a glob or pattern that stops seeing workflows leaves a shorter set that
# the comm arms compare "successfully" against the enumeration.
if (( _consumed_n < 20 )); then
  echo "ERROR: the consumed-workflow derivation enumerated ${_consumed_n} workflow(s) naming .test.sh, below the tripwire of 20 (live is ~60) -- the glob or pattern narrowed, so the completeness comparison below would pass vacuously while a consumed workflow arms nothing." >&2
  fails=$((fails + 1))
fi
if [[ ! -s "$ENUM_FILE" ]]; then
  echo "ERROR: scripts/lint-orphan-consumed-workflows.txt is missing or empty -- LINT_ORPHAN_BATTERY_PATHS gates on it, so its absence would let a consumed-workflow addition arm nothing. Every workflow matching 'grep -lE \"\\\\.test\\\\.sh\" .github/workflows/*.yml' must be listed." >&2
  fails=$((fails + 1))
else
  _enum_sorted=1
  if ! LC_ALL=C sort -c "$ENUM_FILE" 2>/dev/null; then
    _enum_sorted=0
    echo "ERROR: scripts/lint-orphan-consumed-workflows.txt is not sorted -- it is a committed sorted enumeration; unsorted members churn diffs and desynchronise it from the live computation. Run 'LC_ALL=C sort -o scripts/lint-orphan-consumed-workflows.txt scripts/lint-orphan-consumed-workflows.txt' on it." >&2
    fails=$((fails + 1))
  fi
  # comm READS AN UNSORTED INPUT AS A DIFF IT INVENTED: running it on a file sort -c just
  # rejected emits spurious "missing member" errors beneath the real one, so every comparison
  # below is gated on the sort check.
  if (( _enum_sorted )); then
    while IFS= read -r _missing_wf; do
      [[ -n "$_missing_wf" ]] || continue
      echo "ERROR: ${_missing_wf} names .test.sh (it can feed surfaces 5/6) but is missing from scripts/lint-orphan-consumed-workflows.txt -- the lint-orphan battery would stay declined on the diff that adds it. Add the member (sorted) to BOTH the .txt and the LINT_ORPHAN_BATTERY_PATHS enumeration block in scripts/lib/test-relevance-paths.sh, or stop it referencing .test.sh." >&2
      fails=$((fails + 1))
    done < <(LC_ALL=C comm -23 "$WORK/consumed_live" "$ENUM_FILE")

    # STRICT EQUALITY with the array-side copy. The .txt and the .github/workflows/* block of
    # LINT_ORPHAN_BATTERY_PATHS are TWO COPIES of one set, bound until now only by a prose
    # "byte-identical" comment — nothing enforced it. The lib is DECLARATIONS-ONLY (inert) and
    # is sourced again below for the relevance arrays; if it is absent the REL_LIB arm below
    # names that, so this arm just has nothing to compare against.
    if [[ -f "$REPO_ROOT/scripts/lib/test-relevance-paths.sh" ]]; then
      # shellcheck source=scripts/lib/test-relevance-paths.sh
      source "$REPO_ROOT/scripts/lib/test-relevance-paths.sh"
      printf '%s\n' ${LINT_ORPHAN_BATTERY_PATHS[@]+"${LINT_ORPHAN_BATTERY_PATHS[@]}"} \
        | grep '^\.github/workflows/' | LC_ALL=C sort -u > "$WORK/consumed_declared"
      if [[ ! -s "$WORK/consumed_declared" ]]; then
        echo "ERROR: LINT_ORPHAN_BATTERY_PATHS in scripts/lib/test-relevance-paths.sh yielded ZERO .github/workflows/* elements -- the array-side copy of the consumed enumeration is gone, so the strict-equality comparison cannot run and the .txt is again the only copy." >&2
        fails=$((fails + 1))
      else
        while IFS= read -r _txt_only; do
          [[ -n "$_txt_only" ]] || continue
          echo "ERROR: ${_txt_only} is listed in scripts/lint-orphan-consumed-workflows.txt but is NOT an element of LINT_ORPHAN_BATTERY_PATHS in scripts/lib/test-relevance-paths.sh -- the two copies of the consumed enumeration drifted. Update BOTH (the .txt and the array's enumeration block) so the committed enumeration and the gated edge set agree." >&2
          fails=$((fails + 1))
        done < <(LC_ALL=C comm -23 "$ENUM_FILE" "$WORK/consumed_declared")
        while IFS= read -r _arr_only; do
          [[ -n "$_arr_only" ]] || continue
          echo "ERROR: ${_arr_only} is an element of LINT_ORPHAN_BATTERY_PATHS in scripts/lib/test-relevance-paths.sh but is missing from scripts/lint-orphan-consumed-workflows.txt -- the two copies of the consumed enumeration drifted. Update BOTH (the .txt and the array's enumeration block) so the committed enumeration and the gated edge set agree." >&2
          fails=$((fails + 1))
        done < <(LC_ALL=C comm -13 "$ENUM_FILE" "$WORK/consumed_declared")
      fi
    fi
  fi
fi

# --- Assembly ------------------------------------------------------------------------------
# Each surface is intersected with the producer before it counts. A surface entry that matches
# no tracked file (`main.test.sh` from surface 4's own hook body, a path deleted but still
# referenced) is not coverage of anything, and letting it inflate a surface's count would let
# a dead reference satisfy that surface's zero-check.
: > "$WORK/covered"
surface_summary=""
for i in 1 2 3 4 5 6; do
  LC_ALL=C comm -12 "$WORK/raw${i}" "$WORK/tracked" > "$WORK/s${i}"
  n=$(wc -l < "$WORK/s${i}" | tr -d ' ')
  surface_summary="${surface_summary}s${i}=${n} "
  cat "$WORK/s${i}" >> "$WORK/covered"
  # PER-SURFACE ZERO-CHECK, not a ratcheting per-surface count. A count floor per surface has
  # to be hand-maintained on every commit that adds a suite, and -- the reason it is refused
  # here -- a count is structurally blind to a RENAME, which holds the total constant while
  # the covered set changes underneath it. This repo has shipped that exact defect. What a
  # zero-check catches is the one failure the producer floor cannot: a single surface silently
  # going dark (a renamed workflow, a changed step shape) while the other five keep the total
  # plausible and the report clean.
  if (( n < 1 )); then
    # A surface with exactly ONE member (surface 6 today: workspaces-luks-loopback.test.sh)
    # makes this check double as a tripwire on that single suite, and the two causes need
    # opposite remedies -- re-derive a broken extractor, versus drop a surface whose last
    # member legitimately went away. Naming both is the difference between a 30-second fix and
    # an investigation into an extractor that was never broken.
    echo "ERROR: registration surface ${i} matched ZERO tracked suites. Either it silently stopped matching (so every suite that depended on it is now judged against a covered set that no longer contains it -- re-derive the extractor), OR its last remaining member was legitimately deleted or relocated (in which case retire the surface deliberately, in the same commit). Check which before fixing: a surface that had exactly one member cannot tell these apart on its own." >&2
    fails=$((fails + 1))
  fi
done
LC_ALL=C sort -u -o "$WORK/covered" "$WORK/covered"
LC_ALL=C comm -23 "$WORK/tracked" "$WORK/covered" > "$WORK/orphans"

# TEST SEAM. The companion suite's single-surface precondition needs to know WHICH surfaces
# cover a given suite before it mutates one of them away: on a union, de-registering a
# double-covered suite is a no-op and the row it belongs to proves nothing while passing.
if [[ "${SOLEUR_LINT_ORPHAN_DUMP_SURFACES:-}" == "1" ]]; then
  for i in 1 2 3 4 5 6; do
    while IFS= read -r p; do [[ -n "$p" ]] && echo "SURFACE${i} ${p}"; done < "$WORK/s${i}"
  done
  # Exit here: the seam's only consumer is the companion suite's single-surface
  # precondition, which greps SURFACE<i> lines and ignores the exit code. Every
  # remaining arm (disjointness, relevance, declared edges, classification
  # receipts) re-derives nothing the dump needs — running them made each
  # precondition row pay a second full linter invocation for output nobody
  # reads (#8322 CI: precondition rows were the battery's second-biggest spend).
  exit 0
fi

# --- Disjointness, asserted against the LIVE repo ---------------------------------------------
#
# The comment at the surface-5 subtraction states that disjointness "is not cosmetic": the
# covered set is a UNION, so two surfaces matching one suite make a single-surface
# de-registration a silent no-op. That was asserted in prose and enforced ONLY inside the
# companion suite's synthetic battery (`require_single_surface`), which cannot see the real
# repo -- so the live tree carried three violations while the file claimed the invariant.
# A written guarantee the code does not provide is worse than no guarantee: it is the thing a
# future author will rely on when deciding a mutation row proves something.
#
# ACK list, not a threshold. Double coverage is occasionally legitimate (a suite genuinely
# registered two ways), and a count bound would silently absorb the next one. Each entry is a
# recorded decision in the same shape as EXCLUSIONS: path | reason citing an issue.
DOUBLE_COVERED_ACK=(
  "scripts/lib/frontmatter-strip.test.sh|explicit run_suite AND the scripts/lib glob -- belt-and-braces local registration, #7402"
  "scripts/marketplace-manifest-validate.test.sh|explicit run_suite AND a ci.yml step -- registered locally and in CI on purpose, #7402"
  "scripts/verify-marketplace-ruleset.test.sh|explicit run_suite AND a ci.yml step -- registered locally and in CI on purpose, #7402"
  "plugins/soleur/test/gdpr-gate-self-test.test.sh|test-all glob AND its own gdpr-gate-self-test.yml workflow, #7402"
  "apps/web-platform/scripts/sandbox-canary-regression.test.sh|test-all glob AND an infra-validation.yml step, #7402"
  "plugins/soleur/test/gdpr-gate-glob-liveness.test.sh|test-all glob AND its own gdpr-gate-self-test.yml job -- the two surfaces do DIFFERENT things and both are load-bearing: under the glob lefthook is absent so the suite loud-skips, while the workflow installs lefthook and sets SOLEUR_REQUIRE_LEFTHOOK=1 so the skip becomes a hard failure. De-registering either is NOT a no-op. #7710"
  "apps/web-platform/infra/inngest-luks-sole-copy.test.sh|infra runner glob (deploy-script-tests) AND an explicit test-all.sh run_suite in the required test-scripts leg; the second is what makes a red Guard 1 block merge and the G2f pin in terraform-target-parity.test.ts guards it, #9927"
  "apps/web-platform/infra/pr-stateless-plan.test.sh|infra runner glob (deploy-script-tests, full mode with Terraform) AND an explicit test-all.sh run_suite as --projection-only in the required test-scripts leg; the second is what makes a value reaching the PR plan comment block merge, #14331"
  "scripts/ci-parked-hold.test.sh|explicit test-all.sh run_suite AND the parked-hold-selftest member step of the secret-guards umbrella in secret-scan.yml -- the workflow step is what puts the guard's own selftest into the REQUIRED check set (a red selftest blocks merge) while the run_suite keeps it in the local gate; de-registering either is not a no-op, #12396"
  "scripts/actions-event-policy.test.sh|explicit run_suite AND the actions-event-policy-selftest member step of guards-ruleset in ci.yml -- the step puts the static guard's own selftest into the REQUIRED check set while the run_suite keeps it in the local gate, #13445"
  "apps/keyward/infra/main.test.sh|infra-validation.yml's per-app main.test.sh hook (full mode: terraform fmt/validate + Guard 3) AND an explicit test-all.sh run_suite as --guard3-only in the scripts shard -- the run_suite is what runs Guard 3's JS half on a worker-only PR in the required test-scripts leg (no terraform there); the two run different modes, so de-registering either is not a no-op, #13620"
  "infra/web1-luks-rehearsal/main.test.sh|infra-validation.yml's per-root main.test.sh hook (PR-time gate) AND web1-luks-rehearsal.yml's manual preview job (dispatch-time offline preflight before operator rehearsal authorization); both are load-bearing, Ref #14081"
  "infra/stage0-cpx32-conformance/main.test.sh|infra-validation.yml's per-root main.test.sh hook (PR-time gate) AND stage0-cpx32-conformance.yml's manual preview job (dispatch-time offline preflight before operator run authorization); both are load-bearing, Ref #9844 #9859"
  "scripts/pqc-public-claim-guard.test.sh|explicit test-all.sh run_suite AND the pqc-public-claim-guard member step of guards-ruleset in ci.yml -- the guards-ruleset step keeps ADR-343 C5/C1 enforcing on docs_only / CI_ORACLE_LANE=on PRs when test-scripts skips, while the run_suite keeps it in the local --affected gate; de-registering either is not a no-op, #13779"
)
: > "$WORK/dupes"
cat "$WORK"/s1 "$WORK"/s2 "$WORK"/s3 "$WORK"/s4 "$WORK"/s5 "$WORK"/s6 2>/dev/null \
  | grep -v '^$' | LC_ALL=C sort | LC_ALL=C uniq -d > "$WORK/dupes" || true
while IFS= read -r dup; do
  [[ -n "$dup" ]] || continue
  acked=0
  for a in ${DOUBLE_COVERED_ACK[@]+"${DOUBLE_COVERED_ACK[@]}"}; do
    [[ "${a%%|*}" == "$dup" ]] && { acked=1; break; }
  done
  if (( acked == 0 )); then
    surfaces=""
    for i in 1 2 3 4 5 6; do grep -qxF "$dup" "$WORK/s${i}" 2>/dev/null && surfaces="${surfaces}${i} "; done
    echo "ERROR: '${dup}' is covered by MORE THAN ONE registration surface (${surfaces% }). The covered set is a union, so de-registering it from any single surface is a silent no-op -- it keeps reporting as covered while one of the things that ran it has stopped. Either narrow a surface so they are disjoint, or add it to DOUBLE_COVERED_ACK with a reason and a tracking issue." >&2
    fails=$((fails + 1))
  fi
done < "$WORK/dupes"

# --- Exclusions -----------------------------------------------------------------------------
# Validated BEFORE they are applied, and fail-closed in three independent directions. Each is
# a way for an exclusion to look disciplined while masking something nobody decided to mask.
: > "$WORK/excluded"
for e in ${EXCLUSIONS[@]+"${EXCLUSIONS[@]}"}; do
  key="${e%%|*}"
  reason="${e#*|}"

  # (a) No reason, or no tracking issue.
  if [[ -z "${reason// /}" ]] || ! grep -qE '#[0-9]+' <<< "$reason"; then
    echo "ERROR: exclusion for '${key}' has no reason or no tracking issue -- an exclusion is a recorded decision with an owner, not a silent absorption." >&2
    fails=$((fails + 1))
    continue
  fi

  # (b) The key matches zero, or two or more, tracked files. Zero is a STALE key: it masks
  # nothing, reads as discipline, and survives the deletion or rename of the suite it was
  # written for. Two or more is an AMBIGUOUS key -- the basename-collision failure this
  # mechanism was re-keyed to prevent, which would excuse a suite nobody named.
  # rc captured, never bare: under this file's `set -euo pipefail` a git failure (a key git
  # rejects as a pathspec -- `../x`, a bad magic prefix) makes the pipeline non-zero and the
  # BARE assignment aborts the whole linter with git's fatal on stderr and no message of our
  # own -- before REQUIRED_RUNNERS, the relevance-array block and the tests/commands loop ever
  # run. A malformed exclusion key must fail THIS key loudly, not silently truncate the run.
  _ls_rc=0
  match_n=$(git -C "$REPO_ROOT" ls-files -- "$key" 2>/dev/null | wc -l | tr -d ' ') || _ls_rc=$?
  if (( _ls_rc != 0 )); then
    echo "ERROR: exclusion key '${key}' was rejected by git as a pathspec (rc ${_ls_rc}) -- fix the key; the walk below is otherwise unaffected." >&2
    fails=$((fails + 1))
    continue
  fi
  if [[ "$match_n" != "1" ]]; then
    echo "ERROR: exclusion key '${key}' matches ${match_n} tracked files, expected exactly 1 -- a key matching none is stale and masks nothing while looking deliberate; a key matching several excuses suites nobody named. Use the repo-relative path." >&2
    fails=$((fails + 1))
    continue
  fi

  # (c) The excluded suite is actually covered. An exclusion for a suite that RUNS is a false
  # statement in the file that exists to make coverage claims true, and it survives the fix
  # that made it unnecessary. (Caught while writing this: an intermediate revision carried
  # workspaces-luks-loopback.test.sh as an exclusion when surface 6 covers it.)
  if LC_ALL=C grep -qxF -- "$key" "$WORK/covered"; then
    echo "ERROR: exclusion for '${key}' is stale -- that suite IS covered by a registration surface, so the exclusion states something false and would mask a future regression in a suite that runs. Delete the entry." >&2
    fails=$((fails + 1))
    continue
  fi

  echo "note: ${key} excluded -- ${reason}"
  printf '%s\n' "$key" >> "$WORK/excluded"
done
LC_ALL=C sort -u -o "$WORK/excluded" "$WORK/excluded"

LC_ALL=C comm -23 "$WORK/orphans" "$WORK/excluded" > "$WORK/orphans_final"
orphan_n=$(wc -l < "$WORK/orphans_final" | tr -d ' ')
while IFS= read -r p; do
  [[ -n "$p" ]] || continue
  echo "ERROR: ${p} is never run by any runner -- it is registered in no test-all.sh line, no auto-discovery glob and no workflow step, so every assertion in it gates nothing. Add a run_suite line (or a workflow step), or add a reasoned exclusion citing a tracking issue." >&2
  fails=$((fails + 1))
done < "$WORK/orphans_final"

# Printed on every run, pass or fail. The counts are the evidence that the walk happened: a
# report with no numbers cannot be distinguished from a report over nothing, which is the
# failure the floors above exist to make impossible.
echo "walked ${tracked_n} tracked *.test.sh against 6 registration surfaces (${surface_summary}) -- $(wc -l < "$WORK/covered" | tr -d ' ') covered, ${orphan_n} orphaned"

# --- Required nested runners (#7103 R5(a)) ---------------------------------------------
# The walk above answers "is every tracked *.test.sh registered?". This answers the inverse
# question one level up: "is every nested RUNNER still registered?"
#
# The two failures are not symmetric. An unregistered suite leaves an orphan FILE that the
# walk above can find. A de-registered runner leaves NOTHING to find -- the runner still
# exists, still passes when invoked by hand, and still gates in CI; it has simply stopped
# being reachable from the local gate, taking its entire suite set with it. That is the
# #6730/#6969 shape exactly: a green summary read as evidence for suites the run never
# invoked. So the registration needs its own tombstone.
#
# Anchored on the run_suite CALL SHAPE, never the bare path. Both paths ALREADY appear in
# test-all.sh comments and echo strings (measured: 5 sites for the infra runner alone,
# including the skip messages that print the re-run command), so a bare-path grep would
# false-pass on the prose describing the registration it just lost -- the failure mode is
# not hypothetical, it is the default. cq-assert-anchor-not-bare-token.
# #7387 extends this beyond nested RUNNERS to the two legal-corpus gates' LIVE lines. The
# glob above already forces each gate's *.test.sh to be registered, but a unit suite and a
# live run answer different questions: the unit suite proves the gate can detect a planted
# defect in a sandbox, the live line is the only thing that ever points the gate at the real
# corpus. Dropping the live line leaves the unit suite green and the corpus ungated -- the
# same "named but not run" shape this file's tombstone exists to catch, one level down.
REQUIRED_RUNNERS=(
  # THIS FILE. Without the entry, deleting its run_suite line from test-all.sh silently
  # removes every check below from the blocking gate -- the exact "named but not run" shape
  # this list exists to catch, applied to the catcher.
  "scripts/lint-orphan-test-suites.sh"
  "apps/web-platform/infra/run-registered-suites.sh"
  ".github/scripts/test/run-all.sh"
  "scripts/lint-legal-scope-block-placement.sh"
  "scripts/lint-legal-mirror-drift-baseline.sh"
  # Added #7717. Both its nearest siblings above were already here and it was not, so deleting
  # its `run_suite ... --advisory` line from test-all.sh was the cheapest single-line disarm on
  # the guard: the unit suite stays green, the MIN_CHECKS floor never runs, and the legal
  # registers are ungated with no signal anywhere. That is precisely the shape this list's own
  # header describes, applied to a guard whose subject is silent omission.
  "scripts/lint-legal-registers.sh"
  # Added #7786, for the identical reason one entry up. The corpus-truth probe is what
  # stops a retired false claim returning to the published legal corpus after merge, and
  # it is the ONLY gate that can see that class: every other legal gate asserts AGREEMENT
  # between a document and its mirror, so a claim that is consistently wrong on both sides
  # clears all of them. Without this entry, deleting its `run_suite` line from test-all.sh
  # un-gates the corpus with no signal anywhere -- a one-line disarm on a guard whose
  # subject is a silently-false published statement.
  "scripts/probe-legal-corpus-truth.sh"
  # Added #4350 (Wave 3A-1): live public sub-processors parity gate against compliance-posture.md.
  "scripts/lint-subprocessors-parity.py"
  # Added #14422 (ADR-350): live Gate-A customer DPA register parity gate against gate-a-binding-records.json.
  "scripts/customer-dpa-register-guard.sh"
)
# FLOOR. `RELEVANCE_ARRAYS` got a derived floor and this list, the same shape, got none --
# `REQUIRED_RUNNERS=()` exited 0 printing `orphan test suites: none` over zero checks. Absolute and
# hand-ratcheted: unlike the gate count there is nothing in the runner to derive it from, and the
# set only ever grows.
if (( ${#REQUIRED_RUNNERS[@]} < 9 )); then
  echo "ERROR: REQUIRED_RUNNERS has ${#REQUIRED_RUNNERS[@]} entries, expected >= 9 -- an emptied or trimmed list makes every runner-registration check below pass over nothing." >&2
  fails=$((fails + 1))
fi
for r in ${REQUIRED_RUNNERS[@]+"${REQUIRED_RUNNERS[@]}"}; do
  # Escape regex metacharacters in the path (`.` in particular) so the anchor matches the
  # literal path and not an any-character wildcard.
  r_re="${r//./\\.}"
  # ANCHOR ON THE COMMAND, NOT THE LABEL. run_suite's first argument is a display label and the
  # rest is the command it executes, so a pattern that accepts the path anywhere after
  # `run_suite ` is satisfied by the LABEL alone. Measured: replacing the command while keeping
  # the label — `run_suite "apps/web-platform/infra/run-registered-suites.sh" bash -c true` —
  # left this linter reporting `orphan test suites: none`. That is the same class the tombstone
  # exists to catch, one level up: a runner that is NAMED but not RUN.
  if ! grep -qE "^[[:space:]]*run_suite .*[[:space:]](bash|python3)[[:space:]]+[\"']?${r_re}[\"']?([[:space:]]|\$)" "$RUNNER"; then
    echo "ERROR: required runner ${r} has no run_suite call in test-all.sh -- it is registered nowhere in the local gate, so its whole suite set is silently uncovered. Restore the run_suite line." >&2
    fails=$((fails + 1))
  fi
done
# Pin the subcommand for customer-dpa-register-guard.sh so mutating `assert-parity` to `--help`
# cannot leave the live parity gate vacuously green (#14422).
if ! grep -qE "^[[:space:]]*run_suite .*[[:space:]]bash[[:space:]]+[\"']?scripts/customer-dpa-register-guard\.sh[\"']?[[:space:]]+assert-parity([[:space:]]|\$)" "$RUNNER"; then
  echo "ERROR: scripts/customer-dpa-register-guard.sh must be invoked with 'assert-parity' in test-all.sh." >&2
  fails=$((fails + 1))
fi

# --- Relevance-predicate anti-rot (ADR-181) --------------------------------------------
# The two checks above answer "is this suite registered?". This answers the question ADR-181
# created: "is the predicate that decides whether a REGISTERED suite actually executes still
# pointing at real files?"
#
# THE FAILURE THIS CATCHES. A declared path is renamed. The predicate stops matching, the suite
# is declined locally forever, and no later edit re-arms it — because the edit that broke the
# predicate is the edit that would have fixed it. Nothing else in the tree notices: the suite is
# still registered, still passes when invoked by hand, still gates in CI. Locally it has simply
# stopped running, behind a summary that now says "1 skipped" and is read as intentional.
#
# WHY THE ARRAYS LIVE IN A DATA FILE. Parsing them back out of test-all.sh was measured to match
# ZERO lines — both call sites are indented two spaces inside `if want_scripts`, so a column-0
# anchor extracts nothing and every check below would pass over an empty list. Sourcing
# test-all.sh instead is worse: it exports TMPDIR/TC_TMPDIR into this process, can `exit` this
# script from its bare-repo guard or its TEST_GROUP `case`, and calls tc_acquire — which would
# block for up to 900 s on the advisory flock this linter is ALREADY running inside, held by its
# own parent. A shared declaration source needs no derivation at all.
#
# Precedent: tests/scripts/test-zot-inventory.sh derives key lists from the producer's own arrays
# and carries the same fail-closed vacuity guard, for the same stated reason — a hand-copied list
# has gone green in this repo while the producer silently dropped two keys.
REL_LIB="$REPO_ROOT/scripts/lib/test-relevance-paths.sh"
if [[ ! -f "$REL_LIB" ]]; then
  echo "ERROR: $REL_LIB is missing -- test-all.sh sources it fail-closed, so the local gate cannot run at all." >&2
  fails=$((fails + 1))
else
  # shellcheck source=scripts/lib/test-relevance-paths.sh
  source "$REL_LIB"

  # array name | the battery file that array gates. bash 3.2 has no associative arrays and no
  # `declare -n` (macOS ships 3.2 and lefthook runs this locally), so the mapping is a
  # pipe-delimited list and the arrays are expanded by name via eval.
  #
  # The mapped value is the array's own SUITE FILE, which the self-inclusion check requires to be
  # an element of the array. It is NOT the skip_suite display label, and in this repo the two
  # differ for both batteries (`tests/scripts/test-registry-gate-mutation-battery.sh` vs the label
  # `tests/scripts/registry-gate-mutation-battery`). Anything anchoring on this field as a label
  # would red two correctly-wired suites.
  # array name | the battery file it gates | MINIMUM element count
  #
  # THE THIRD FIELD IS LOAD-BEARING. Every other check here tolerates a SHORTER array: declared,
  # non-empty, resolves, self-includes, de-referenced and prefix-covered all still pass after an
  # element is deleted, and the harness cannot help because its floor derives ELEM_TOTAL from the
  # same arrays. Measured: dropping `scripts/zot-mirror-diagnosis.sh` from the registry predicate
  # left the linter green and the harness green at one assertion fewer. The floor makes a deliberate
  # removal an explicit, reviewable edit to this number instead of a silent narrowing.
  RELEVANCE_ARRAYS=(
    "REGISTRY_BATTERY_PATHS|tests/scripts/test-registry-gate-mutation-battery.sh|15"
    "CF_TUNNEL_BATTERY_PATHS|scripts/cf-tunnel-liveness-gate-mutations.test.sh|17"
    # #9340: the .github/workflows member narrowed from one directory element to the
    # committed consumed-workflows enumeration, so the floor carries the enumeration.
    "LINT_ORPHAN_BATTERY_PATHS|scripts/lint-orphan-test-suites.test.sh|74"
    "TAG_AUTHORSHIP_BATTERY_PATHS|scripts/battery-tag-authorship-mutations.test.sh|15"
    "TEST_ALL_AFFECTED_BATTERY_PATHS|scripts/test-all-affected.test.sh|10"
    "AFFECTED_SCRIPTS_ORPHAN_PROCESS_REAPER_MUTATIONS_PATHS|scripts/orphan-process-reaper-mutation.test.sh|12"
    # #9340 next-tier admits (ADR-262 2026-11-12 addendum). The first three gained
    # PR_GATE_MACHINERY_PATHS when they were admitted, so their floors moved.
    "C4_PRODUCER_PATHS|plugins/soleur/test/c4-from-components.test.sh|12"
    "GITHUB_SCRIPTS_SUITE_PATHS|.github/scripts/test/run-all.sh|15"
    "WEBPLAT_APP_PATHS|apps/web-platform/test/repo-wide-containment.test.ts|9"
    "MONITOR_PR_CHECKS_PATHS|plugins/soleur/test/monitor-pr-checks.test.sh|9"
    "PLAYWRIGHT_MCP_REDACT_PROXY_PATHS|plugins/soleur/skills/agent-browser/test/playwright-mcp-redact-proxy.test.sh|14"
    "BETTERSTACK_ROUNDTRIP_LATENCY_PATHS|tests/scripts/test-betterstack-roundtrip-latency.sh|12"
    "GIT_DATA_BIRTH_READINESS_GATE_PATHS|tests/scripts/test-git-data-birth-readiness-gate.sh|15"
    "TEST_CONTENTION_PATHS|scripts/test-contention.test.sh|10"
    "SENTRY_ALERT_LIVE_FIDELITY_PATHS|tests/scripts/test-sentry-alert-live-fidelity.sh|12"
  )

  # TEST_RELEVANCE_PREFIXES VACUITY. It is the one array with no fail-closed guard of its own,
  # yet the untracked arm expands it BARE. Emptied, that arm silently scopes to nothing (or aborts
  # cryptically on bash 3.2), and the prefix-coverage check below would red for every declared path
  # with a misleading message. Check the cause, not the symptom.
  if [[ "${#TEST_RELEVANCE_PREFIXES[@]}" -eq 0 ]]; then
    echo "ERROR: TEST_RELEVANCE_PREFIXES is EMPTY -- test-all.sh's untracked-file arm is scoped to nothing, so every predicate goes blind to uncommitted work." >&2
    fails=$((fails + 1))
  fi

  # PR-GATED SET AND SUBJECT-SET CLOSURE (ADR-262, Guard 2). A battery whose call site carries
  # `_diff_touches --pr-gated` DECLINES on a pull_request CI run when the diff misses its array, so
  # the array is the ONLY thing standing between a stale declaration and a silently skipped battery.
  # The set is DERIVED from the runner — a hand list of "which arrays are gated" is exactly the
  # declaration that falls behind. The closure check below compares each such array with what the
  # battery file ITSELF names (`$REPO_ROOT/<path>` operands), which a commit that edits only the
  # array cannot change. `grep -o` exits 1 on zero matches (a legitimate "none gated"); >= 2 is a
  # real read error — the same split the dispatch floor below keeps, for the same reason.
  pr_gated_set=""
  pr_gated_out=$(sed 's/[[:space:]]*#.*$//' "$RUNNER" \
                 | grep -oE '_diff_touches --pr-gated +"\$\{[A-Z0-9_]+' \
                 | sed 's/.*{//' | LC_ALL=C sort -u | tr '\n' ' ') || {
    grep_rc=$?
    if (( grep_rc > 1 )); then
      echo "ERROR: could not read ${RUNNER} to derive the --pr-gated arrays (exit ${grep_rc}) -- the closure check could not run, so it is not evidence about anything." >&2
      fails=$((fails + 1))
    fi
    pr_gated_out=""
  }
  pr_gated_set=" ${pr_gated_out} "
  g2_checked=0
  # Directory and corpus operands a battery names that NO array element contains. Each needs a
  # written reason: the battery copies or hardlinks a whole tree, so declaring the tree would arm it
  # on nearly every diff (ADR-181: dependencies, not copy sets). They are ADR-262 residual R3 and
  # an edit to an undeclared member of one is caught on the push run, not on the PR.
  # Format: "<ARRAY>|<operand relative to the repo root>|<reason>".
  PR_GATE_CORPUS_ALLOWLIST=(
    "CF_TUNNEL_BATTERY_PATHS|.github|cp -a of the whole .github tree into the sandbox; its dependencies are the W7 workflows and the bridge action, declared individually"
    "CF_TUNNEL_BATTERY_PATHS|scripts|cp -a of the whole scripts/ tree into the sandbox; its dependencies are the oracle and its SUT, declared individually"
    "TEST_ALL_AFFECTED_BATTERY_PATHS|scripts|cp -al hardlinks all of scripts/ into the census sandbox; declared by dependency (runner, libs, linter, itself)"
    "AFFECTED_SCRIPTS_ORPHAN_PROCESS_REAPER_MUTATIONS_PATHS|scripts/lib|walks $REPO_ROOT/scripts/lib as a tree; the operand names the traversal root and the 'scripts/lib/' edge already arms the battery on every diff beneath it"
    # #9340 entries — the operand names a directory the battery sweeps as a corpus; the
    # members that can change the verdict are what the array declares.
    "LINT_ORPHAN_BATTERY_PATHS|.github/workflows|the battery copies every workflow into its pristine sandbox (surfaces 5/6 read them all); only consumed members can change the verdict, so the consumed subset is enumerated individually in scripts/lint-orphan-consumed-workflows.txt and the directory itself is the allowlisted corpus read"
    "GIT_DATA_BIRTH_READINESS_GATE_PATHS|.github/workflows|W1 sweeps the workflow dir as a corpus for the SOLEUR_TEST_MODE/SOLEUR_RUNG2_ seam — a whole-tree operand by design (a workflow introducing the seam must be seen), declared by dependency like cf-tunnel's .github entry; ADR-262 residual R3, caught on the push run"
    "PLAYWRIGHT_MCP_REDACT_PROXY_PATHS|.github/workflows|the operand is an interpolated for-loop over .github/workflows/{\$wf}.yml; the two members it reads are declared individually (ci.yml rides PR_GATE_MACHINERY_PATHS, reusable-release.yml is an element) — the directory is the operand's surface, not the dependency"
  )
  # GATED ARRAYS WHOSE BATTERY NAMES ZERO $REPO_ROOT/${ROOT} OPERANDS. The closure check below
  # extracts operands by that literal token shape; these batteries anchor on a different root
  # variable or language, so extraction legitimately finds nothing — but only because the
  # reasoning is RECORDED here. Each entry: <ARRAY>|<reason the extraction cannot see the
  # operands>. An entry on an array whose battery starts naming operands goes stale and reds.
  PR_GATE_NO_OPERAND_ALLOWLIST=(
    "MONITOR_PR_CHECKS_PATHS|the battery roots at \$DIR (=plugins/) — its SUT operand is \$DIR/soleur/scripts/monitor-pr-checks.sh, a plugins-relative anchor the \$REPO_ROOT/\${ROOT} extraction cannot see; the plugins/soleur/scripts element covers the SUT and its probe siblings"
    "GITHUB_SCRIPTS_SUITE_PATHS|a nested runner: the subject set is the \$DIR/test-*.sh glob over .github/scripts/test/ plus its suites' corpus reads — a glob operand carries no literal anchored path for the extraction to see; the .github element covers the tree"
    "WEBPLAT_APP_PATHS|a TypeScript battery (repo-wide-containment.test.ts): its operands are join(APP_ROOT, rel) reads the bash-shaped \$REPO_ROOT/ extraction cannot see; the apps/web-platform/ element covers the tree"
  )
  # An allowlist entry is a CLAIM that an operand is uncovered on purpose. It must carry a reason, and
  # it must still be needed: an entry no operand uses any more silently licenses the next edit.
  g2_used=" "
  for g2_a in "${PR_GATE_CORPUS_ALLOWLIST[@]}"; do
    g2_reason="${g2_a#*|}"; g2_reason="${g2_reason#*|}"
    if [[ -z "${g2_reason// /}" ]]; then
      echo "ERROR: PR_GATE_CORPUS_ALLOWLIST entry '${g2_a%%|*}|...' has no written reason -- an unexplained exemption is exactly what ADR-262 Guard 2 exists to refuse." >&2
      fails=$((fails + 1))
    fi
  done

  # DISPATCH FLOOR, DERIVED FROM THE RUNNER — not a hand-typed literal.
  #
  # Today RELEVANCE_ARRAYS=() makes the ENTIRE anti-rot block below iterate zero times while this
  # script still prints `orphan test suites: none`. That is the same vacuity the two guards below
  # exist to catch, reproduced inside the guard itself.
  #
  # Derived rather than literal for the reason the neighbouring MIN_ASSERTIONS comment in
  # scripts/test-all-infra-coverage-notice.test.sh gives: "a fixed literal acquires slack every
  # time a list grows". It also catches strictly MORE — a literal floor can only see the list
  # SHRINK, while deriving `want` from the runner catches a gate ADDED to test-all.sh and never
  # registered here, which a literal cannot see at all. Verified: this pattern matches only the
  # the real `_diff_touches "${ARRAY[@]}"` call sites and no comment in test-all.sh.
  #
  # `[A-Z0-9_]+`, NOT `[A-Z_]+`. Measured: the first form counted 3 of 4 gates, because
  # C4_PRODUCER_PATHS carries a DIGIT and a digit-free class silently skips it. The failure is the
  # worst possible shape for a floor -- it under-counts `want`, so the floor is satisfied by a
  # SHORTER list and the guard passes over exactly the gate it could not see. Any future array
  # whose name contains a digit depends on this class.
  #
  # `grep -c` EXITS 1 ON A ZERO COUNT, and this script runs under `set -e`. A bare
  # `want=$(grep -c …)` therefore ABORTS here -- and it aborts in precisely the catastrophic case
  # this floor exists to catch: every `_diff_touches` gate removed from test-all.sh. The script
  # would die at this line with no message, and every check below it (the whole per-array block,
  # the tests/commands loop, its cardinality guard) would never run, while the non-zero exit read
  # as "the linter found something". Caught by scripts/lint-shell-capture-exit.py, which is
  # registered in this same runner.
  #
  # NOT `|| true`: that collapses grep's two distinct non-zero meanings into one. Exit 1 is "zero
  # matches", a legitimate answer; exit >= 2 is a real error (an unreadable or missing runner), and
  # silently reading that as a count of 0 would make the floor pass VACUOUSLY on a file it could
  # not open -- the same fail-open shape the floor is here to close.
  # STRIPPED, and BOTH expansion shapes. `grep -c` counts LINES over unstripped source, so a future
  # doc comment quoting a gate inflates `want` into a false red -- in the very file this PR adds
  # comment blocks to. And the pattern must accept `${NAME[@]+"${NAME[@]}"}`, the set-u-safe form
  # this repo mandates elsewhere: matching only the bare shape re-creates the digit bug one idiom
  # over, under-counting `want` so a SHORTER registry satisfies the floor.
  # Match ANY dereference of a name, not an enumeration of spellings. Two earlier forms each
  # under-counted: `[A-Z_]+` missed the array whose name carries a digit, and an explicit two-shape
  # alternation still missed `"${NAME[@]:-}"`. Every miss is the same failure -- `want` drops, so a
  # SHORTER registry satisfies the floor and the unseen gate is the one that rots.
  # `_AC_EDGES` is excluded by NAME, not by shape (#8322): the affected-mode
  # classifier resolves each registration's edges into that scratch array and
  # calls `_diff_touches` on it — a SELECTION test, not a relevance gate, and
  # not a declaration site. Counting it would inflate `want` past
  # RELEVANCE_ARRAYS and red the floor on a gate that does not exist.
  want=$(sed 's/[[:space:]]*#.*$//' "$RUNNER" \
         | grep -E '_diff_touches +[^#]*\$\{[A-Z0-9_]+\[@\]' \
         | grep -cvF '${_AC_EDGES[@') || {
    grep_rc=$?
    if (( grep_rc > 1 )); then
      echo "ERROR: could not read ${RUNNER} to count _diff_touches gates (grep exit ${grep_rc}) -- the dispatch floor could not be derived, so it is not evidence about anything." >&2
      fails=$((fails + 1))
    fi
    want=0
  }
  # A zero `want` needs no floor error of its own: if the runner truly has no gates while arrays
  # are registered here, the DE-REFERENCE ANCHOR check below fires once per array, which is the
  # more specific message.
  if (( ${#RELEVANCE_ARRAYS[@]} < want )); then
    echo "ERROR: RELEVANCE_ARRAYS has ${#RELEVANCE_ARRAYS[@]} entries but test-all.sh has ${want} _diff_touches gates -- an unregistered gate rots unchecked, and an emptied list makes every check below pass over nothing." >&2
    fails=$((fails + 1))
  fi

  # `${a[@]+"${a[@]}"}` for the SAME reason the EXCLUSIONS loop above already carries it: under
  # `set -u` on bash 3.2 an EMPTY array under `[@]` aborts the script. Without it the floor's
  # message above would be followed two lines later by an `unbound variable` crash, so the
  # RELEVANCE_ARRAYS=() mutation would exit non-zero for a reason unrelated to the check under
  # test -- a guard that appears to fire while actually crashing.
  for entry in ${RELEVANCE_ARRAYS[@]+"${RELEVANCE_ARRAYS[@]}"}; do
    arr_name="${entry%%|*}"
    _rest="${entry#*|}"
    battery="${_rest%%|*}"
    min_elems="${_rest#*|}"

    # `declare -p` rather than `${#arr[@]}`: on bash 3.2 an UNSET array under `set -u` aborts the
    # script instead of reporting, which would turn a renamed array into a crash with no message.
    if ! declare -p "$arr_name" >/dev/null 2>&1; then
      echo "ERROR: relevance predicate array ${arr_name} is not declared in ${REL_LIB} -- test-all.sh references it by name, so the gated suite would abort or decline." >&2
      fails=$((fails + 1))
      continue
    fi

    # CROSS-FILE SHADOW GUARD (#9340 review): the same array name defined in
    # scripts/lib/test-affected-paths.sh would silently SHADOW this edge set — both consumers
    # source REL_LIB first and AFF_LIB second, so the later definition wins for --pr-gated and
    # --affected alike. A merge or revert that revives the pre-#9340 definition must red, not
    # quietly restore the narrower edge set.
    if grep -qE "^${arr_name}=\(" "$REPO_ROOT/scripts/lib/test-affected-paths.sh" 2>/dev/null; then
      echo "ERROR: ${arr_name} is defined in scripts/lib/test-affected-paths.sh AND ${REL_LIB} -- the affected-lib definition shadows the gated edge set for both consumers. Keep exactly one definition (in ${REL_LIB})." >&2
      fails=$((fails + 1))
    fi

    # `${a[@]+"${a[@]}"}` so an EMPTY array does not trip `set -u` on bash < 4.4.
    eval "rel_elems=( \${${arr_name}[@]+\"\${${arr_name}[@]}\"} )"

    # FAIL-CLOSED VACUITY GUARD. This is the load-bearing half. Without it, emptying an array
    # makes every check below pass over nothing and this linter reports success while both
    # batteries decline on every diff forever.
    # shellcheck disable=SC2154  # rel_elems is assigned by the eval above; bash 3.2 has no
    #   declare -n, so the array must be expanded by name and shellcheck cannot follow it.
    if [[ "${#rel_elems[@]}" -eq 0 ]]; then
      echo "ERROR: relevance predicate array ${arr_name} is EMPTY -- every check over it would pass vacuously while its suite declined on every diff." >&2
      fails=$((fails + 1))
      continue
    fi

    if [[ "${#rel_elems[@]}" -lt "$min_elems" ]]; then
      echo "ERROR: ${arr_name} has ${#rel_elems[@]} elements but declares a floor of ${min_elems} -- a predicate path was removed, which every other check here tolerates. Restore it, or lower the floor deliberately in RELEVANCE_ARRAYS." >&2
      fails=$((fails + 1))
    fi

    # Each declared path must still exist in the tree. `_tracked_member` reads the
    # whole-index set captured at the top (see _TRACKED_SET) rather than a
    # per-element `git ls-files --error-unmatch` exec.
    for p in "${rel_elems[@]}"; do
      if ! _tracked_member "$p"; then
        echo "ERROR: ${arr_name} declares '${p}', which is not a tracked file -- the predicate can never match it, so its suite is declined locally forever." >&2
        fails=$((fails + 1))
      fi
    done

    # PREFIX COVERAGE. scripts/lib/test-relevance-paths.sh states this invariant in its own prose
    # -- TEST_RELEVANCE_PREFIXES is "the union of the top-level prefixes every declared path lives
    # under" -- and until now NOTHING enforced it. Measured: `grep -c TEST_RELEVANCE_PREFIXES` in
    # this file was 0.
    #
    # WHY IT MATTERS. test-all.sh's untracked-file arm is `git ls-files --others -- "${PREFIXES}"`,
    # so a declared path outside every prefix is invisible to the predicate WHILE UNTRACKED. The
    # failure is precisely inverted from useful: a session that ADDS a new fixture or mutation
    # target under that path and runs the gate before committing gets the suite DECLINED on the
    # one diff that needed it, and the decline reads as intentional in the summary.
    #
    # Prefix match, not equality: the prefixes are directory roots and the declared paths are
    # files or subdirectories beneath them.
    for p in "${rel_elems[@]}"; do
      covered=""
      # `$pre` OR `$pre/` -- never a bare `$pre*`. git's pathspec is path-component scoped, so
      # `scripts` matches `scripts` and `scripts/**` but NOT `scriptsx/thing.sh`. The looser form
      # certified coverage the untracked arm does not actually have.
      for pre in "${TEST_RELEVANCE_PREFIXES[@]}"; do
        [[ "$p" == "$pre" || "$p" == "$pre"/* ]] && covered=1
      done
      if [[ -z "$covered" ]]; then
        echo "ERROR: ${arr_name} declares '${p}', which lives under no TEST_RELEVANCE_PREFIXES entry -- an UNTRACKED file there is invisible to the predicate, so the suite declines on the diff that adds it." >&2
        fails=$((fails + 1))
      fi
    done

    # SELF-INCLUSION. The one element that makes new-target drift self-correcting: a commit that
    # teaches a battery to mutate something new necessarily edits the battery, so it necessarily
    # matches the predicate and necessarily runs the suite with the stale list.
    self_ok=""
    for p in "${rel_elems[@]}"; do
      [[ "$p" == "$battery" ]] && self_ok=1
    done
    # THE DATA FILE ITSELF. The HOW-TO block's site 1 says "self-including the suite's own file AND
    # this file"; only the first half was checked. Deleting the scripts/lib/test-relevance-paths.sh
    # element left every check green while a PR editing ONLY the predicate data stopped arming the
    # suite -- which is the property AC5's demonstration rests on.
    lib_ok=""
    for p in "${rel_elems[@]}"; do
      [[ "$p" == "scripts/lib/test-relevance-paths.sh" ]] && lib_ok=1
    done
    if [[ -z "$lib_ok" ]]; then
      echo "ERROR: ${arr_name} does not contain 'scripts/lib/test-relevance-paths.sh' -- a commit editing only the predicate data would not re-arm the suite, so a narrowed predicate ships unexercised." >&2
      fails=$((fails + 1))
    fi

    if [[ -z "$self_ok" ]]; then
      echo "ERROR: ${arr_name} does not contain its own battery '${battery}' -- without it, a commit adding a mutation target does not re-arm the predicate and the new target is never exercised locally." >&2
      fails=$((fails + 1))
    fi

    # DE-REFERENCE ANCHOR. Mirrors what REQUIRED_RUNNERS does for de-registered runners, one
    # level up: an array can be correct, fully resolvable, and consumed by NOTHING. Anchored on
    # the call shape, never the bare name -- the name also appears in this script and in
    # test-all.sh's comments, either of which would satisfy a bare-token grep.
    ref_re='_diff_touches( --pr-gated)? "\$\{'"$arr_name"'\[@\]\}"'
    if ! grep -qE "$ref_re" "$RUNNER"; then
      echo "ERROR: test-all.sh no longer references \${${arr_name}[@]} in a _diff_touches call -- the predicate is declared but consumes nothing, so its suite is ungated or unreachable." >&2
      fails=$((fails + 1))
    fi

    # SUBJECT-SET CLOSURE (ADR-262 Guard 2), for --pr-gated arrays only. Every repo path the battery
    # file names as `$REPO_ROOT/<path>` or `${REPO_ROOT}/<path>` (comment lines dropped) must be an
    # element of the array, sit under a directory element, or carry an allowlist reason above.
    # Operands that are not repo paths (a `$TMPDIR` path, a variable suffix) are not tracked and are
    # ignored, never guessed at. The scope is the battery file's explicit operands — the copy set and
    # corpus reads are the allowlist's business, stated once.
    if [[ "$pr_gated_set" == *" ${arr_name} "* ]]; then
      g2_checked=$((g2_checked + 1))
      g2_ops=$(grep -vE '^[[:space:]]*#' "$REPO_ROOT/$battery" \
               | grep -oE '\$\{?(REPO_ROOT|ROOT)\}?"?/[A-Za-z0-9_./-]+' \
               | sed -E 's/^\$\{?(REPO_ROOT|ROOT)\}?"?\///' | LC_ALL=C sort -u) || g2_ops=""
      # A battery that yields ZERO operands is not "closed", it is UNREAD: the registry battery names
      # its inputs through `${ROOT}`-rooted loop variables, which this extraction could not see until
      # `ROOT` was added above. Counting such a battery toward the floor would certify nothing —
      # UNLESS the reason the extraction cannot see them is recorded in
      # PR_GATE_NO_OPERAND_ALLOWLIST (#9340: three batteries root at \$DIR or are not bash at all).
      g2_noop_ok=""
      for g2_a in ${PR_GATE_NO_OPERAND_ALLOWLIST[@]+"${PR_GATE_NO_OPERAND_ALLOWLIST[@]}"}; do
        if [[ "$g2_a" == "${arr_name}|"?* ]]; then g2_noop_ok=1; fi
      done
      if [[ -z "$g2_ops" && -z "$g2_noop_ok" ]]; then
        echo "ERROR: ${battery} names no \$REPO_ROOT/ or \${ROOT}/ operand, so the ADR-262 closure check examined nothing for ${arr_name}. Extend the operand extraction to this battery's root variable, or record a PR_GATE_NO_OPERAND_ALLOWLIST entry with a written reason." >&2
        fails=$((fails + 1))
      fi
      if [[ -n "$g2_ops" && -n "$g2_noop_ok" ]]; then
        echo "ERROR: ${arr_name} carries a PR_GATE_NO_OPERAND_ALLOWLIST entry but ${battery} DOES name operands now -- the exemption licenses nothing and would silently absorb the next real gap. Delete the entry." >&2
        fails=$((fails + 1))
      fi
      while IFS= read -r g2_op; do
        g2_op="${g2_op%/.}"; g2_op="${g2_op%/}"
        [[ -n "$g2_op" && "$g2_op" != "." ]] || continue
        _tracked_member "$g2_op" || continue
        g2_cov=""
        for p in "${rel_elems[@]}"; do
          [[ "$g2_op" == "$p" || "$g2_op" == "$p"/* ]] && g2_cov=1
        done
        if [[ -z "$g2_cov" ]]; then
          g2_ok=""
          for g2_a in "${PR_GATE_CORPUS_ALLOWLIST[@]}"; do
            if [[ "$g2_a" == "${arr_name}|${g2_op}|"* ]]; then g2_ok=1; g2_used="${g2_used}${arr_name}|${g2_op} "; fi
          done
          if [[ -z "$g2_ok" ]]; then
            echo "ERROR: ${battery} names '${g2_op}', which ${arr_name} does not contain -- on a pull_request run a diff touching it would DECLINE this battery. Add it to the array, or list it in PR_GATE_CORPUS_ALLOWLIST with a written reason (ADR-262 Guard 2)." >&2
            fails=$((fails + 1))
          fi
        fi
      done <<<"$g2_ops"
    fi
  done

  # FLOOR ON THE CLOSURE CHECK. A derivation that finds no --pr-gated arrays would make Guard 2
  # iterate nothing while this script still printed `orphan test suites: none` — the vacuity the
  # dispatch floor above exists to catch, one layer up. Fifteen arrays are gated today (six
  # machinery batteries plus the nine #9340 admits); the floor is the count, not a margin below
  # it, and rises in the edit that gates a sixteenth.
  # Two floors on purpose: the LITERAL catches an emptied derivation (a call site lost its flag, or the
  # sed/grep that derives the set went blind); the DERIVED equality catches a gated array nothing
  # examined. Raise the literal in the same edit that gates the next array.
  pr_gated_n=$(printf '%s\n' "$pr_gated_set" | tr -s ' ' '\n' | grep -c . || true)
  if (( g2_checked < 15 || g2_checked != pr_gated_n )); then
    echo "ERROR: the ADR-262 closure check examined ${g2_checked} --pr-gated array(s) of ${pr_gated_n} derived from the runner (expected >= 15, and equal) -- a gated battery was un-gated, its call site lost the --pr-gated flag, is missing from RELEVANCE_ARRAYS, or the derivation broke; raise the literal 15 when another array is gated." >&2
    fails=$((fails + 1))
  fi
  for g2_a in "${PR_GATE_CORPUS_ALLOWLIST[@]}"; do
    g2_key="${g2_a%%|*}|$(printf '%s' "$g2_a" | cut -d'|' -f2)"
    if [[ "$g2_used" != *" ${g2_key} "* ]]; then
      echo "ERROR: PR_GATE_CORPUS_ALLOWLIST entry '${g2_key}' matched no uncovered operand -- it is stale (the battery no longer names it, or its array now contains it). Delete it." >&2
      fails=$((fails + 1))
    fi
  done
fi

# --- tests/commands/*.sh (#7442) -------------------------------------------------------
# test-all.sh registers this directory by explicit run_suite lines with NO glob, and the walk
# above cannot see it, so the tombstone did not cover it. A suite added here without a
# run_suite line gates nothing while looking like coverage — the same class this file exists
# to catch, in a directory it could not reach.
#
# STILL NEEDED AFTER THE WHOLE-REPO WIDENING (#7402), and this is the reason: the naming
# convention here is `test-<name>.sh`, not `<name>.test.sh`, so the producer's suffix does not
# match it. Widening the walk to every directory does not widen it to every naming convention.
# The same gap covered tests/scripts/ until #7718 added the dedicated walk immediately
# below.
cmd_seen=0
for f in "$REPO_ROOT"/tests/commands/*.sh; do
  [[ -e "$f" ]] || continue
  base=$(basename "$f")
  cmd_seen=$((cmd_seen + 1))

  # Anchored on the run_suite CALL SHAPE, and on the COMMAND rather than the label: the
  # label is free-form text, so a pattern accepting the path anywhere after `run_suite ` is
  # satisfied by the label alone while the command runs something else entirely.
  if ! grep -qE "^[[:space:]]*run_suite .*[[:space:]]bash[[:space:]]+[\"']?tests/commands/${base}[\"']?([[:space:]]|\$)" "$RUNNER"; then
    echo "ERROR: tests/commands/${base} is never run by test-all.sh -- add a run_suite line" >&2
    fails=$((fails + 1))
  fi
done

# Minimum-cardinality guard: a glob that matches nothing would report a clean pass and
# certify zero coverage. The directory is non-empty today; if it ever is not, that is a
# finding, not a silent green.
if (( cmd_seen < 1 )); then
  echo "ERROR: tests/commands/ matched zero suites -- the glob is broken, so this check certified nothing" >&2
  fails=$((fails + 1))
fi

# --- tests/scripts/ suite-named files (#7718) --------------------------------------------
# The same defect class as tests/commands/ above, one directory over, with ONE more naming
# convention. Every suite under tests/scripts/ is registered by an explicit `run_suite`
# line and NOTHING auto-discovers the directory: the producer's `*.test.sh` suffix cannot
# match `test-<name>.sh`, and no SUITE_GLOBS entry reaches it — deliberately, because the
# glob loop executes every match unconditionally under one group, which would strip the
# per-suite relevance gating, shard legs and conditional registration these explicit lines
# carry (and double-register all of them, which the disjointness check above would red).
# Until #7718 the only thing between a suite here and silently gating nothing was nobody
# forgetting the line — the same shape as #3366, and it was invisible to every check above.
#
# TWO suite conventions live in the directory: `test-*.sh` (anchored on
# `run_suite … bash tests/scripts/<file>`, same command-anchored shape as tests/commands/)
# and `test_*.py` (anchored on `run_suite … python3 -m unittest tests.scripts.<module>` —
# the registration names the dotted MODULE, not the file path). Everything else —
# `_git_fixture_env.py`, `trio-baseline.tsv`, `lib/` helpers, `fixtures/` data — is outside
# both shapes on purpose and is never flagged.
#
# The producer is `git ls-files 'tests/scripts/'` filtered on the BASENAME, not a top-level
# glob: a suite-shaped name placed under lib/ or fixtures/ is still checked, because those
# subtrees hold helpers and data and a `test-*` basename there is either a misplaced suite
# or a convention violation. Index-bound like every other producer in this file, which also
# means a staged-but-uncommitted suite is inside the domain — the pre-commit shape of the
# exact omission this exists to catch.
ts_sh=0
ts_py=0
git -C "$REPO_ROOT" ls-files 'tests/scripts/' | LC_ALL=C sort -u > "$WORK/ts_all"
while IFS= read -r ts_f; do
  [[ -n "$ts_f" ]] || continue
  ts_base="${ts_f##*/}"
  case "$ts_base" in
    test-*.sh)
      ts_sh=$((ts_sh + 1))
      ts_re="^[[:space:]]*run_suite .*[[:space:]]bash[[:space:]]+[\"']?${ts_f}[\"']?([[:space:]]|\$)"
      ;;
    test_*.py)
      ts_py=$((ts_py + 1))
      ts_mod="tests\\.scripts\\.${ts_base%.py}"
      ts_re="^[[:space:]]*run_suite .*python3[[:space:]]+-m[[:space:]]+unittest[[:space:]]+${ts_mod}([[:space:]]|\$)"
      ;;
    *)
      continue
      ;;
  esac
  if ! grep -qE "$ts_re" "$RUNNER"; then
    echo "ERROR: ${ts_f} is never run by test-all.sh -- tests/scripts/ is registered ONLY by explicit run_suite lines (no glob reaches the directory and no workflow step substitutes), so without one this suite gates nothing while reading as coverage. Add a run_suite line, or relocate the suite under a directory the *.test.sh walk reaches." >&2
    fails=$((fails + 1))
  fi
done < "$WORK/ts_all"

# PER-CONVENTION FLOORS, hand-ratcheted like MIN_TRACKED_SUITES and for the same stated
# reason: there is no second producer to derive them from. A single combined count cannot
# see one convention's arm going dark while the other keeps the total plausible — the
# companion suite's M34 pair mutates each direction separately. 80 against 88 test-*.sh
# measured 2026-10-25: slack for a real cleanup, not narrowing budget. The test_*.py arm
# carries the tests/commands/ non-empty doctrine — four members today; zero is a finding to
# record deliberately, never a silent green.
if (( ts_sh < 80 )); then
  echo "ERROR: the tests/scripts/ walk enumerated ${ts_sh} test-*.sh suite files, below the floor of 80 -- the producer or the basename filter narrowed, so every registration check above certified a SUBSET of the directory while reporting on all of it." >&2
  fails=$((fails + 1))
fi
if (( ts_py < 1 )); then
  echo "ERROR: the tests/scripts/ walk enumerated ZERO test_*.py suite files -- the basename filter dropped the second convention, or the suites were all deleted (a finding to record here, not absorb silently)." >&2
  fails=$((fails + 1))
fi
# Printed on every run, pass or fail — same every-run evidence discipline as the main
# `walked …` line above: a report with no numbers cannot be told from a report over nothing.
echo "tests/scripts/: walked $((ts_sh + ts_py)) suite-named files (${ts_sh} test-*.sh, ${ts_py} test_*.py) -- each checked for a run_suite registration"

# --- Affected-set census (#8322) ------------------------------------------------
# test-all.sh's affected gate (the local default) classifies every registration
# as ALWAYS_ON (verdict is a property of the whole tree), EDGE (verdict is a
# property of declared/derived paths), or UNCLASSIFIED -- which runs anyway,
# fail-safe, but means the edge index failed to see a suite. This block makes
# unclassified a RED, because the silent version of it is the false-green this
# file exists to prevent: a suite that never selects on the diffs that matter
# is a suite that gates nothing.
#
# Same discipline as the rest of this file: ask the producer, never re-parse it.
# The classification is read from `test-all.sh --print-affected-set` receipts,
# NOT recomputed here -- a second classifier would certify its own drift.
AFF_LIB="$REPO_ROOT/scripts/lib/test-affected-paths.sh"
GLOB_LIB="$REPO_ROOT/scripts/lib/affected-glob.sh"
if [[ ! -f "$AFF_LIB" ]]; then
  echo "ERROR: $AFF_LIB is missing -- test-all.sh degrades to full without it, so no classification is trustworthy." >&2
  fails=$((fails + 1))
elif [[ ! -f "$GLOB_LIB" ]]; then
  # Fail CLOSED (the REL_LIB class): without the shared glob: classifier the
  # census arm below cannot classify, and a skipped check reads as green.
  echo "ERROR: $GLOB_LIB is missing -- the glob: declared-member census cannot run, so every glob: check below would certify nothing." >&2
  fails=$((fails + 1))
else
  # shellcheck source=scripts/lib/test-affected-paths.sh
  source "$AFF_LIB"
  # shellcheck source=scripts/lib/affected-glob.sh
  source "$GLOB_LIB"

  # WEBPLAT BUNDLE PREFIX (#12514). AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS opens with
  # WEBPLAT_APP_PATHS copied by hand, so the [repo-wide+component] bundle is selected by every diff
  # that makes [unit] relevant. A WEBPLAT_APP_PATHS entry added without the copy would leave the
  # bundle blind to it, so the relevance array must be an element-wise prefix of the bundle array.
  if ! declare -p WEBPLAT_APP_PATHS >/dev/null 2>&1 || ! declare -p AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS >/dev/null 2>&1; then
    echo "ERROR: WEBPLAT_APP_PATHS or AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS is not declared -- the bundle-prefix check cannot run." >&2
    fails=$((fails + 1))
  elif (( ${#WEBPLAT_APP_PATHS[@]} == 0 || ${#WEBPLAT_APP_PATHS[@]} > ${#AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS[@]} )); then
    echo "ERROR: WEBPLAT_APP_PATHS (${#WEBPLAT_APP_PATHS[@]} entries) cannot be a prefix of AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS (${#AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS[@]} entries) -- copy every WEBPLAT_APP_PATHS entry, in order, to the head of the bundle array." >&2
    fails=$((fails + 1))
  else
    for ((wb_i = 0; wb_i < ${#WEBPLAT_APP_PATHS[@]}; wb_i++)); do
      if [[ "${WEBPLAT_APP_PATHS[wb_i]}" != "${AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS[wb_i]}" ]]; then
        echo "ERROR: AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS[${wb_i}] is '${AFFECTED_WEBPLAT_REPO_WIDE_BUNDLE_PATHS[wb_i]}' but WEBPLAT_APP_PATHS[${wb_i}] is '${WEBPLAT_APP_PATHS[wb_i]}' -- the bundle array must open with WEBPLAT_APP_PATHS verbatim, so a diff that makes [unit] relevant also selects [repo-wide+component]." >&2
        fails=$((fails + 1))
        break
      fi
    done
  fi

  # The live registration stream. Same env-scrubbing as the --print-suite-globs
  # call above and for the same reasons: this runs INSIDE test-all.sh as a
  # registered suite, so an inherited TEST_GROUP/SCRIPTS_SHARD would change what
  # the child enumerates, and the session-state handler must never serialize on
  # the advisory lock this process's own parent holds.
  aff_enum_rc=0
  env -u TEST_GROUP -u SCRIPTS_SHARD -u SOLEUR_ENUM_DEADLINE_S SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$RUNNER" --enumerate-commands > "$WORK/aff_enum" 2>/dev/null || aff_enum_rc=$?
  awk -F'\t' '$1=="SUITE_COMMAND"{print $2}' "$WORK/aff_enum" \
    | LC_ALL=C sort -u > "$WORK/aff_runnable"
  # ALL registrations — runnable AND declined. Relevance-declined suites emit
  # SUITE_COMMAND_DECLINED on this diff; a staleness check that only read the
  # runnable stream would report every relevance-gated suite as de-registered
  # on exactly the diffs that decline it.
  awk -F'\t' '$1=="SUITE_COMMAND" || $1=="SUITE_COMMAND_DECLINED"{print $2}' "$WORK/aff_enum" \
    | LC_ALL=C sort -u > "$WORK/aff_labels"
  aff_label_n=$(wc -l < "$WORK/aff_labels" | tr -d ' ')
  if (( aff_enum_rc != 0 )) || (( aff_label_n < 1 )); then
    echo "ERROR: 'bash scripts/test-all.sh --enumerate-commands' exited ${aff_enum_rc} and emitted ${aff_label_n} registrations -- the census cannot derive the live floor, so every check below would certify a subset." >&2
    # `|| true` is load-bearing: a child that died by signal (SIGKILL, OOM)
    # emits no ERROR/FATAL line — grep's rc=1 under set -o pipefail would
    # abort the linter before fails++ and truncate every check below.
    grep -E '^(ERROR|FATAL):' "$WORK/aff_enum" | sed 's/^/    child: /' >&2 || true
    fails=$((fails + 1))
  fi

  # ALWAYS_ON VACUITY. An emptied list makes every membership check below pass
  # vacuously while every suite falls through to edge-derivation — including the
  # corpus scanners that derivation can never reach.
  if [[ "${#ALWAYS_ON_SUITES[@]}" -eq 0 ]]; then
    echo "ERROR: ALWAYS_ON_SUITES is EMPTY -- every always-on check passes vacuously while the repo-global scanners silently become edge-derived." >&2
    fails=$((fails + 1))
  fi

  # THE *-live FLOOR, DERIVED LIVE. The live-scanner class is the irreducible
  # core of always-on; its size is read from the registration stream, not
  # hand-ratcheted, because the estimate in the plan (~24) already drifted to 30
  # before this file existed. A label carrying a hyphenated `live` or `liveness`
  # is a live-corpus scanner by the repo's naming convention and MUST
  # be always-on: its verdict is a property of the live corpus, and any
  # file-based edge will eventually decline it on a diff that changed the code
  # it scans. `live` is matched as a hyphenated/standalone word — a bare
  # substring match flags `deLIVEry`, `redeLIVEr`, and `fideLITy`-adjacent
  # names that have nothing to do with live infrastructure. `liveness` stands
  # alone because it carries no `live` word boundary (`-liveness-`).
  live_floor=$(LC_ALL=C grep -cE '(^|[^a-zA-Z])live([^a-zA-Z]|$)|liveness' "$WORK/aff_labels") || live_floor=0
  if (( ${#ALWAYS_ON_SUITES[@]} < live_floor )); then
    echo "ERROR: ALWAYS_ON_SUITES has ${#ALWAYS_ON_SUITES[@]} entries but the live registration stream carries ${live_floor} live-scanner labels -- the always-on set is smaller than the class it must contain." >&2
    fails=$((fails + 1))
  fi
  while IFS= read -r live_label; do
    [[ -n "$live_label" ]] || continue
    found=""
    for a in ${ALWAYS_ON_SUITES[@]+"${ALWAYS_ON_SUITES[@]}"}; do
      [[ "$a" == "$live_label" ]] && { found=1; break; }
    done
    if [[ -z "$found" ]]; then
      # A live-named suite may also carry a DECLARED edge — the liveness
      # mutation batteries name the gate they mutate but their verdict is
      # scoped to the battery paths, and (#9307) a live scanner whose OBSERVED
      # reads an audit confined to the declared paths
      # (knowledge-base/project/specs/archive/20261013-062704-feat-affected-parallel-test-gate/
      # always-on-audit.md) may leave the always-on set the same way. This
      # check does NOT verify that evidence; it only demands a declaration.
      # What this check refuses is a live-named
      # suite with ONLY a derived edge: derivation attaches a self-edge to a
      # corpus scanner, which then declines on the diffs that drift the corpus.
      for entry in ${AFFECTED_CONSUMED_EDGES[@]+"${AFFECTED_CONSUMED_EDGES[@]}"}; do
        [[ "${entry%%|*}" == "$live_label" ]] && { found=1; break; }
      done
    fi
    if [[ -z "$found" ]]; then
      live_arr="AFFECTED_$(printf '%s' "$live_label" | tr 'a-z' 'A-Z' | tr -c 'A-Z0-9' '_' | sed 's/^_//')_PATHS"
      declare -p "$live_arr" >/dev/null 2>&1 && found=1
    fi
    if [[ -z "$found" ]]; then
      echo "ERROR: live-scanner registration '${live_label}' has no declared classification -- add it to ALWAYS_ON_SUITES (corpus scanner) or declare an AFFECTED_*_PATHS edge (a battery named for the live gate it mutates). A derived self-edge is not enough: it declines on the corpus-drift diffs the name says it guards." >&2
      fails=$((fails + 1))
    fi
  done < <(LC_ALL=C grep -E '(^|[^a-zA-Z])live([^a-zA-Z]|$)|liveness' "$WORK/aff_labels")

  # ALWAYS_ON STALENESS. Every entry must still be a live registration — the
  # same check EXCLUSIONS runs on its keys, for the same reason: a stale entry
  # masks nothing while reading as a deliberate classification, and survives
  # the rename it was written for.
  for a in ${ALWAYS_ON_SUITES[@]+"${ALWAYS_ON_SUITES[@]}"}; do
    if ! LC_ALL=C grep -qxF -- "$a" "$WORK/aff_labels"; then
      echo "ERROR: ALWAYS_ON_SUITES entry '${a}' is not a live registration -- either the label was renamed (update the entry) or the suite is gone (delete it). A stale entry is a false statement in the classification index." >&2
      fails=$((fails + 1))
    fi
  done

  # CONSUMED EDGE SETS. Each entry maps a label to an edge array owned by
  # test-relevance-paths.sh — the diff that makes the suite relevant IS the diff
  # that selects it. The label must be a live registration and the array must
  # exist and be non-empty (the relevance block above already checks element
  # floors and path resolution; this checks the wiring).
  for entry in ${AFFECTED_CONSUMED_EDGES[@]+"${AFFECTED_CONSUMED_EDGES[@]}"}; do
    c_label="${entry%%|*}"
    c_arr="${entry#*|}"
    if ! LC_ALL=C grep -qxF -- "$c_label" "$WORK/aff_labels"; then
      echo "ERROR: AFFECTED_CONSUMED_EDGES names label '${c_label}', which is not a live registration -- the mapping is stale or the suite was de-registered without updating the edge index." >&2
      fails=$((fails + 1))
    fi
    if ! declare -p "$c_arr" >/dev/null 2>&1; then
      echo "ERROR: AFFECTED_CONSUMED_EDGES maps '${c_label}' to array ${c_arr}, which is not declared -- the suite's edge set silently vanished." >&2
      fails=$((fails + 1))
      continue
    fi
    eval "c_elems=( \${${c_arr}[@]+\"\${${c_arr}[@]}\"} )"
    # shellcheck disable=SC2154  # c_elems assigned by the eval above
    if [[ "${#c_elems[@]}" -eq 0 ]]; then
      echo "ERROR: consumed edge array ${c_arr} (label '${c_label}') is EMPTY -- the suite has no declared diff and can never be selected." >&2
      fails=$((fails + 1))
    fi
  done

  # DECLARED EDGE ARRAYS. Every AFFECTED_*_PATHS array in the lib must be
  # non-empty and resolve: a trailing-"/" entry is a directory prefix and must
  # exist as a directory; anything else must be a tracked file — same doctrine
  # as the relevance arrays' "each declared path must still exist in the tree".
  while IFS= read -r aff_arr; do
    [[ "$aff_arr" == "AFFECTED_CONSUMED_EDGES" ]] && continue
    eval "aff_elems=( \${${aff_arr}[@]+\"\${${aff_arr}[@]}\"} )"
    # shellcheck disable=SC2154  # aff_elems assigned by the eval above
    if [[ "${#aff_elems[@]}" -eq 0 ]]; then
      echo "ERROR: declared edge array ${aff_arr} is EMPTY -- an empty edge set can never select its suite." >&2
      fails=$((fails + 1))
      continue
    fi
    for p in "${aff_elems[@]}"; do
      case "$p" in
        glob:*)
          # Third declared kind (#9813): glob:<literal-head>/<glob-tail>.
          # malformed-shape invariant — ONE doctrine, ONE classifier: the mint arms
          # in _affected_add_edge/_affected_add_declared_edge, the in-flight revalidation in _diff_edge_hit,
          # this census arm, and the covers() oracle in
          # scripts/test-affected-kb-consumers.test.sh must classify a shape
          # identically; GLOBENT (registration-only classifier) is a deliberate
          # superset — admission can only widen, never narrow (the census is
          # where a bad shape becomes loud). Here a malformed or dead declared
          # glob is a static RED, not a
          # runtime narrow: a bad entry degrades WIDER than declared — and a
          # `..`/`/`-headed glob can pass the -d probe while matching no
          # repo-relative diff line ever (a dead edge that narrows).
          _cg="${p#glob:}"
          _cg_why=""
          _affected_glob_split "$_cg"
          case "$_AGS_CLASS" in
            literal)
              # No metachar: the mint recurses it as a literal path entry —
              # the census checks it as one. A miss here mints NOTHING — the
              # entry is dead, which narrows (the opposite direction from the
              # malformed branch's degrade-wider).
              if [[ "$_cg" == */ ]]; then
                [[ -d "$REPO_ROOT/$_cg" ]] || _cg_why="a literal dir entry that does not exist -- a dead edge that can never match a diff"
              elif ! _tracked_member "$_cg"; then
                _cg_why="a literal entry that is not a tracked file -- a dead edge that can never match a diff"
              fi
              ;;
            dir)
              [[ -d "$REPO_ROOT/${_AGS_HEAD%/}" ]] || _cg_why="its head dir ${_AGS_HEAD} does not exist" ;;
            root)
              # Root-anchored (#10198): valid — no -d probe; the repo root is
              # always present and the tail is already `*`-carrying and /-free.
              # Decline a pattern that matches a --name-status token: the hit
              # arm's blob carries `M`/`R100`-shaped phantom lines after the TAB
              # split, so e.g. `glob:*`/`glob:R*` would be a disguised
              # always-match (safe direction, but defeats the narrowing).
              # Every --name-status letter (M A D T U X B) plus every emitted
              # score token (R000-R100 today; C mirrored so a future -C flag
              # can't re-open the class) — a sample leaks digit-position shapes
              # like R*6 or *7, so the check iterates the full emitted set; all
              # [[ == ]] are builtin, ~210 evaluations.
              for _st in M A D T U X B R{000..100} C{000..100}; do
                [[ "$_st" == $_cg ]] && { _cg_why="its pattern matches the name-status token $_st — a disguised always-match over the diff blob"; break; }
              done ;;
            malformed)
              # The _AGS_WHY → message map is the single reason vocabulary.
              case "$_AGS_WHY" in
                qbracket) _cg_why="contains ? or [ (outside the grammar)" ;;
                charset) _cg_why="contains a byte outside the grammar charset" ;;
                head-not-reporel) _cg_why="its head is not a repo-relative prefix" ;;
                head-mid-slash) _cg_why="its head does not end in /" ;;
                tail-trailing-slash) _cg_why="its tail ends in / — no path can match it" ;;
                tail-no-star) _cg_why="its tail carries no *" ;;
                root-tail-slash) _cg_why="its tail carries a / under a root-anchored head — no dir-less diff line can match it" ;;
                *) _cg_why="its shape is malformed" ;;
              esac
              ;;
          esac
          if [[ -n "$_cg_why" ]]; then
            if [[ "$_cg_why" == *"dead edge"* ]]; then
              echo "ERROR: ${aff_arr} declares glob: edge '${p}', ${_cg_why}." >&2
            else
              echo "ERROR: ${aff_arr} declares glob: edge '${p}', ${_cg_why} -- it degrades wider than declared and would silently widen every diff's selection." >&2
            fi
            fails=$((fails + 1))
          fi
          ;;
        */)
          [[ -d "$REPO_ROOT/$p" ]] || {
            echo "ERROR: ${aff_arr} declares directory prefix '${p}', which does not exist -- a dead edge can never match a diff." >&2
            fails=$((fails + 1))
          }
          ;;
        *)
          # #9441: a slash-less entry that IS an existing directory must be
          # written '<p>/'. Since #9441 declared/consumed edges mint through
          # _affected_add_declared_edge, which carries no `-e` filter, the
          # declared SPELLING is what carries dir-ness to a deleted subject:
          # `dir/` mints the `^dir/` prefix on the deleting diff; `dir` mints
          # `^dir` — an exact line a diff can never produce. `_tracked_member`
          # cannot see the defect (its dir-prefix arm passes on any tracked
          # member beneath the dir), so `-d` runs first. `.` is exempt: it is
          # the whole-tree member, not a directory prefix.
          if [[ "$p" != "." && -d "$REPO_ROOT/$p" ]]; then
            echo "ERROR: ${aff_arr} declares '${p}', an existing directory written without a trailing '/' -- a deleted subject mints '^${p}' (an exact line no diff can produce): write it '${p}/'." >&2
            fails=$((fails + 1))
          elif ! _tracked_member "$p"; then
            echo "ERROR: ${aff_arr} declares '${p}', which is not a tracked file -- a dead edge can never match a diff." >&2
            fails=$((fails + 1))
          fi
          ;;
      esac
    done
    # Self-inclusion: an array that cannot see edits to the edge index itself
    # ships a narrowed selection unexercised — same argument as the relevance
    # arrays' scripts/lib/test-relevance-paths.sh check.
    lib_ok=""
    for p in "${aff_elems[@]}"; do
      [[ "$p" == "scripts/lib/test-affected-paths.sh" ]] && lib_ok=1
    done
    if [[ -z "$lib_ok" ]]; then
      echo "ERROR: ${aff_arr} does not contain 'scripts/lib/test-affected-paths.sh' -- a commit editing only the edge data would not select the suite it could blind." >&2
      fails=$((fails + 1))
    fi
  done < <(declare -p | LC_ALL=C grep -oE 'declare -[a-zA-Z]* AFFECTED_[A-Z0-9_]+' | awk '{print $3}')

  # REPO-WIDE-IDIOM ARM. A suite whose own source walks a corpus — unscoped
  # `git ls-files`, `find .`, a repo-root find, or a recursive grep — has a
  # verdict that is not localizable to a hand of files. Such a suite must be
  # ALWAYS_ON, carry a DECLARED edge set (an explicit statement that its scan
  # is scoped to those paths), or be consumed-edge mapped. Derivation alone is
  # not enough: it can attach a narrow self-edge to a whole-tree scanner and
  # the suite declines on exactly the diffs it guards.
  while IFS= read -r line; do
    i_label="${line%%$'\t'*}"
    i_rest="${line#*$'\t'}"
    i_file=""
    IFS=$'\t' read -ra i_argv <<< "$i_rest"
    for tok in "${i_argv[@]}"; do
      tok="${tok%\"}"; tok="${tok#\"}"; tok="${tok%\'}"; tok="${tok#\'}"
      case "$tok" in
        *.test.sh|*.test.ts|test-*.sh|test_*.sh)
          [[ -f "$REPO_ROOT/$tok" ]] && { i_file="$tok"; break; } ;;
      esac
    done
    [[ -z "$i_file" ]] && continue
    if grep -qE 'git[[:space:]]+(-C[[:space:]]+[^[:space:]"]+[[:space:]]+)?ls-files|find[[:space:]]+["'"'"']?\.([[:space:]]|$)|find[[:space:]]+"?\$\{?REPO_ROOT|grep[[:space:]]+(-[[:alnum:]]*[rR][[:alnum:]]*[[:space:]]|--recursive)' "$REPO_ROOT/$i_file" 2>/dev/null; then
      i_class=""
      for a in ${ALWAYS_ON_SUITES[@]+"${ALWAYS_ON_SUITES[@]}"}; do
        [[ "$a" == "$i_label" ]] && { i_class="always-on"; break; }
      done
      if [[ -z "$i_class" ]]; then
        for entry in ${AFFECTED_CONSUMED_EDGES[@]+"${AFFECTED_CONSUMED_EDGES[@]}"}; do
          [[ "${entry%%|*}" == "$i_label" ]] && { i_class="consumed"; break; }
        done
      fi
      if [[ -z "$i_class" ]]; then
        i_arr="AFFECTED_$(printf '%s' "$i_label" | tr 'a-z' 'A-Z' | tr -c 'A-Z0-9' '_' | sed 's/^_//')_PATHS"
        declare -p "$i_arr" >/dev/null 2>&1 && i_class="declared"
      fi
      if [[ -z "$i_class" ]]; then
        echo "ERROR: '${i_label}' (${i_file}) walks a corpus (unscoped git ls-files / find . / recursive grep) but has NO declared classification -- if its scan is the whole tree it belongs in ALWAYS_ON_SUITES; if scoped, declare AFFECTED_*_PATHS naming that scope." >&2
        fails=$((fails + 1))
      fi
    fi
  done < <(awk -F'\t' '$1=="SUITE_COMMAND"{print $2"\t"$0}' "$WORK/aff_enum")

  # CLASSIFICATION RECEIPTS. `--print-affected-set` is enumerate-shaped: it
  # walks every registration and prints AFFECTED_CLASS<TAB>label<TAB>class.
  # Fail-closed if the flag is gone (same contract as --print-suite-globs); RED
  # on any runnable registration the runner could not classify.
  aff_set_rc=0
  env -u TEST_GROUP -u SCRIPTS_SHARD -u SOLEUR_ENUM_DEADLINE_S SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$RUNNER" --affected --print-affected-set > "$WORK/aff_set" 2>/dev/null || aff_set_rc=$?
  if (( aff_set_rc != 0 )); then
    echo "ERROR: 'bash scripts/test-all.sh --affected --print-affected-set' exited ${aff_set_rc} -- the census derives classification from that flag's receipts; without them every check below is vacuous. Restore the flag rather than re-deriving here." >&2
    grep -E '^(ERROR|FATAL):' "$WORK/aff_set" | sed 's/^/    child: /' >&2 || true
    fails=$((fails + 1))
  else
    awk -F'\t' '$1=="AFFECTED_CLASS"{print $2"\t"$3}' "$WORK/aff_set" \
      | LC_ALL=C sort -u > "$WORK/aff_receipts"
    while IFS= read -r r_label; do
      [[ -n "$r_label" ]] || continue
      r_class=$(awk -F'\t' -v l="$r_label" '$1==l{print $2}' "$WORK/aff_receipts" | head -1)
      if [[ -z "$r_class" ]]; then
        echo "ERROR: registration '${r_label}' has no AFFECTED_CLASS receipt -- the print-affected-set walk stopped reaching it, so its classification is unknown." >&2
        fails=$((fails + 1))
      elif [[ "$r_class" == "unclassified" ]]; then
        echo "ERROR: registration '${r_label}' is UNCLASSIFIED -- it runs fail-safe today, but no edge, always-on, or group rule names it. Add it to ALWAYS_ON_SUITES, declare an AFFECTED_*_PATHS edge, or accept the derivation channel that should have reached it." >&2
        fails=$((fails + 1))
      fi
    # Runnable only: a relevance-declined suite never reaches the chokepoint, so
    # it emits no receipt by design — its classification lives in
    # AFFECTED_CONSUMED_EDGES and is checked there.
    done < "$WORK/aff_runnable"
  fi
fi

# --- SURFACE 7: registration -> file (dead run_suite targets) -----------------
# The reverse direction of surfaces 1-6: every SUITE_COMMAND's resolved argv
# target must exist (tracked or on disk) — a dead registration fails statically
# here, not at rc 127 runtime (#11662 G4). SUITE_COMMAND_DECLINED field 3 is a
# rerun string, not argv — excluded by the record filter. A call shape the
# resolver cannot classify reds (unknown argv0), never silently skips; inline
# `bash -c`/`sh -c` bodies carry no file operand and are counted. Directory
# operands are legitimate only under interpreter-class argv0 (`bun test`,
# `node --test`). Totality is asserted against the stream's own record count,
# and a synthetic dead registration must flag in each arm — a floor alone
# cannot see a deleted detection path.
_s7_scan() { # <stream-file> — prints "checked inline dead"; ERROR lines on stderr
  local checked=0 inline=0 dead=0 tgt="" dir_ok=0 skip=0 i a0
  while IFS=$'\t' read -r -a s7f; do
    [[ "${s7f[0]:-}" == "SUITE_COMMAND" ]] || continue
    local label="${s7f[1]:-<missing-label>}"
    local -a av=("${s7f[@]:2}")
    # Strip env wrappers and VAR=val prefixes to reach the real argv0.
    while ((${#av[@]})); do
      case "${av[0]}" in
        env)  av=("${av[@]:1}") ;;
        *=*)  av=("${av[@]:1}") ;;
        *)    break ;;
      esac
    done
    a0="${av[0]:-}"; tgt=""; dir_ok=0; skip=0
    case "$a0" in
      bash|sh)
        for ((i = 1; i < ${#av[@]}; i++)); do
          case "${av[$i]}" in
            -c) skip=1; break ;;
            -*) continue ;;
            *)  tgt="${av[$i]}"; break ;;
          esac
        done ;;
      python3)
        if [[ "${av[1]:-}" == "-m" ]]; then
          case "${av[2]:-}" in
            unittest)
              tgt="${av[3]:-}"; tgt="${tgt//.//}.py" ;;
            pytest)
              for ((i = 3; i < ${#av[@]}; i++)); do
                case "${av[$i]}" in -*) continue ;; *) tgt="${av[$i]}"; dir_ok=1; break ;; esac
              done ;;
            *)
              echo "ERROR: registration '${label}' runs unhandled 'python3 -m ${av[2]:-}' — extend the surface-7 resolver." >&2
              dead=$((dead + 1)); skip=1 ;;
          esac
        else
          for ((i = 1; i < ${#av[@]}; i++)); do
            case "${av[$i]}" in -*) continue ;; *) tgt="${av[$i]}"; break ;; esac
          done
        fi ;;
      bun|node)
        for ((i = 1; i < ${#av[@]}; i++)); do
          case "${av[$i]}" in
            test|--test|-*) continue ;;
            *)  tgt="${av[$i]}"; dir_ok=1; break ;;
          esac
        done ;;
      *)
        echo "ERROR: registration '${label}' has unknown argv0 '${a0}' — the surface-7 resolver cannot classify it, so its target existence is unchecked." >&2
        dead=$((dead + 1)); skip=1 ;;
    esac
    if (( skip )) || [[ -z "$tgt" ]]; then
      inline=$((inline + 1)); continue
    fi
    checked=$((checked + 1))
    if [[ -d "$REPO_ROOT/$tgt" ]]; then
      if (( ! dir_ok )); then
        echo "ERROR: registration '${label}' targets directory '${tgt}' under non-interpreter argv0 '${a0}' — a directory is not a runnable file target." >&2
        dead=$((dead + 1))
      fi
    elif ! _tracked_member "$tgt" && [[ ! -e "$REPO_ROOT/$tgt" ]]; then
      echo "ERROR: registration '${label}' targets '${tgt}' which does not exist — dead registration, red statically not at rc 127." >&2
      dead=$((dead + 1))
    fi
  done < "$1"
  printf '%d %d %d\n' "$checked" "$inline" "$dead"
}

if [[ ! -s "$WORK/aff_enum" ]]; then
  echo "ERROR: '\$WORK/aff_enum' is absent or empty — surface 7 cannot enumerate registrations, so the dead-target census would certify nothing." >&2
  fails=$((fails + 1))
else
  # Instrument self-check: a synthetic dead registration MUST flag — without it
  # the whole scan arm can be deleted and stay green.
  printf 'SUITE_COMMAND\ts7-synthetic-dead\tbash\tsynthetic-no-such-file.test.sh\n' > "$WORK/s7_fixture"
  read -r _ _ s7_self < <(_s7_scan "$WORK/s7_fixture" 2>/dev/null)
  if (( s7_self != 1 )); then
    echo "ERROR: surface 7 self-check failed — a synthetic dead registration did not flag (dead=${s7_self:-<no parse>})." >&2
    fails=$((fails + 1))
  fi
  read -r s7_checked s7_inline s7_dead < <(_s7_scan "$WORK/aff_enum")
  # Field-1 exact match: SUITE_COMMAND_DECLINED rows share the prefix and are
  # rerun strings, not argv — they must not inflate the totality denominator.
  s7_total=$(awk -F'\t' '$1=="SUITE_COMMAND"' "$WORK/aff_enum" | wc -l | tr -d ' ')
  if (( s7_checked + s7_inline != s7_total )); then
    echo "ERROR: surface 7 accounted for $((s7_checked + s7_inline)) of ${s7_total} SUITE_COMMAND records — the resolver silently dropped records." >&2
    fails=$((fails + 1))
  fi
  (( s7_dead > 0 )) && fails=$((fails + 1))
fi

# Infra arm: every `run-registered-suites.sh --enumerate` path must exist on
# disk — same totality shape (checked == enumerated) and a planted-dead-path
# self-check.
s7_infra=0 s7_dead2=0
while IFS= read -r s7_ip; do
  [[ -n "$s7_ip" ]] || continue
  s7_infra=$((s7_infra + 1))
  [[ -e "$REPO_ROOT/$s7_ip" ]] || { echo "ERROR: infra registration '${s7_ip}' does not exist on disk — dead registration." >&2; s7_dead2=$((s7_dead2 + 1)); }
done < "$WORK/raw3"
s7_infra_total=$(wc -l < "$WORK/raw3" | tr -d ' ')
if (( s7_infra != s7_infra_total )); then
  echo "ERROR: surface 7 checked ${s7_infra} of ${s7_infra_total} infra paths — the infra enumerate producer narrowed." >&2
  fails=$((fails + 1))
fi
(( s7_dead2 > 0 )) && fails=$((fails + 1))
cp "$WORK/raw3" "$WORK/raw3s"
printf 'synthetic-no-such-dir/x.test.sh\n' >> "$WORK/raw3s"
s7_infra_d=0
while IFS= read -r s7_ip; do
  [[ -n "$s7_ip" && ! -e "$REPO_ROOT/$s7_ip" ]] && s7_infra_d=$((s7_infra_d + 1))
done < "$WORK/raw3s"
if (( s7_infra_d != 1 )); then
  echo "ERROR: surface 7 infra self-check failed — a synthetic dead path did not flag (flagged ${s7_infra_d}, expected 1)." >&2
  fails=$((fails + 1))
fi

if (( fails > 0 )); then
  echo "orphan test suites: $fails" >&2
  exit 1
fi
echo "orphan test suites: none"
