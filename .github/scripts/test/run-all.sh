#!/usr/bin/env bash
# Run all .github/scripts/ fixture tests sequentially. EVERY suite runs; the exit code is
# decided once, after the loop. Run from repo root via `bash .github/scripts/test/run-all.sh`.
#
# CONTRACT (#6454): the `test-*.sh` glob below feeds `guard-script-fixture-tests`,
# which is a REQUIRED check, runs on `merge_group`, and has NO path filter — so it
# gates every PR in the repo. Suites here must therefore be BASH-ONLY: no terraform,
# no cloud-init, no apt. A suite needing external tooling would either red every PR
# (the tool is absent on that bare runner) or put a package-mirror dependency on the
# merge-queue critical path for docs-only PRs.
#
# That is why `fixtures-validate-infra-templates.sh` sits in this directory but is
# deliberately NOT named `test-*`: it needs terraform + cloud-init, so it runs from
# the `deploy-script-tests-fixed` job in infra-validation.yml, which installs both.
# Do not rename it back into this glob.
#
# EXIT CONTRACT (#7429, ADR-187) — this is a NESTED runner. scripts/test-all.sh registers it
# via `run_suite`, so whatever rc leaves this file is what `run_suite` classifies:
#
#   0       every suite passed
#   1       at least one suite FAILED an assertion, or the MIN_SUITES floor fired
#   128+N   nothing failed, and at least one suite died signal-shaped (rc 128+N carrying a
#           decodable signal name) — `run_suite` then renders `[KILLED]` and test-all.sh
#           exits 3
#
# The body used to be `if ! bash "$t"; then FAIL=1; fi` — a BOOLEAN test, which collapsed 143
# (SIGTERM) and 1 (one failed assertion) into the same flat 1. A terminated fixture suite then
# rendered `[FAIL]` at the top level: the most alarming available reading, and a false one.
# ADR-177 is the taxonomy; ADR-187 adds that a nested runner signals UNRESOLVED by exit SHAPE,
# and only from an rc it DIRECTLY OBSERVED. This runner invokes each suite as `bash "$t"` with
# nothing in between, so the child's rc IS the observation — it never has to infer one, and it
# must never synthesize one from a wall-clock guess or a log scrape.
#
# The value 3 is deliberately never emitted from this file: 3 is a
# TOP-LEVEL contract owned by scripts/test-all.sh (ADR-177 §Consequences), and a nested runner
# emitting it would be indistinguishable from a suite that legitimately returned 3.
#
# PRECEDENCE IS FIXED, AND FAILURE DOMINATES: floor > failed > killed > ok. The MIN_SUITES
# floor is evaluated FIRST and stays dominant — a run that is both short and signal-shaped is
# reported as a short run, because the floor says the SET was wrong while the shape says only
# that one member died.
set -uo pipefail

# Entry-point git-location scrub (#7833 / #7849). This runner is an ENTRY POINT: it invokes fixture
# suites that create git repositories, and under lefthook git exports GIT_DIR and GIT_INDEX_FILE as
# ABSOLUTE paths that override both a subprocess working directory and `git -C`. A suite reached
# from here would then initialise nothing and commit onto the caller live branch.
#
# The scrub belongs at the entry point rather than in each suite: the tripwire in
# plugins/soleur/test/lib/git-fixture-env.sh deliberately ABORTS instead of scrubbing, so that a
# missing scrub names the runner that lacked it rather than being silently absorbed.
#
# Kept in lockstep with the tripwire refuse-set by plugins/soleur/test/git-env-list-parity.test.sh,
# which asserts that every entry point unsets everything the tripwire refuses.
# ONE physical line, matching the other three entry points. The parity test extracts this with a
# line-oriented grep, so a backslash continuation would hide every name after the break and the
# guard would report a scrub gap that does not exist.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_TEMPLATE_DIR GIT_EXEC_PATH

# Incident-telemetry sandbox belt (#7853). The five chokepoints already export this; a runner is
# the outer boundary, so it sets a default for anything they do not reach -- a suite invoked from a
# third cwd, or one whose runtime loads no preload.
#
# Fail-loud, and both conditions matter. An UNSET root is not a degraded sandbox: `_incidents_repo_root()`
# walks up to the operator real .claude/.rule-incidents.jsonl. An EMPTY value reads as unset to that
# same function while still looking "set" to any static check for the variable name, which is the
# shape that let two previous per-call-site sweeps report clean while they leaked.
# Validate an INHERITED root too, not only one we mint. `[ -z ]` alone lets a NON-ABSOLUTE value
# through, and `_incidents_repo_root()` returns any non-empty value verbatim -- so
# `INCIDENTS_REPO_ROOT=.` resolves against the HOOK's cwd, i.e. the operator's real ledger for any
# hook spawned at the checkout root, while every static check for the variable's name reports it
# set. The TS and Python siblings both require an absolute path; these shell arms did not.
case "${INCIDENTS_REPO_ROOT:-}" in
  /?*) : ;;
  "")  _soleur_sb="$(mktemp -d -t soleur-inc-XXXXXX 2>&1)" || {
         printf "FATAL: could not create an incident-telemetry sandbox: %s\n" "${_soleur_sb}" >&2
         printf "  Refusing to run: an unset INCIDENTS_REPO_ROOT points test telemetry at the\n" >&2
         printf "  operator real .claude/.rule-incidents.jsonl.\n" >&2
         exit 1
       }
       case "${_soleur_sb:-}" in
         /?*) : ;;
         *)   printf "FATAL: mktemp produced a non-absolute sandbox path: %s\n" \
                "${_soleur_sb:-<empty>}" >&2; exit 1 ;;
       esac
       # FAIL LOUD, not `|| true`: emit_incident drops a row WITHOUT a sentinel when its parent dir
       # is missing, so on a full tmpfs every emit is silently discarded.
       mkdir -p "$_soleur_sb/.claude" || {
         printf "FATAL: could not create %s/.claude\n" "$_soleur_sb" >&2; exit 1
       }
       export INCIDENTS_REPO_ROOT="$_soleur_sb"
       export SOLEUR_TEST_INCIDENT_ROOT="$_soleur_sb"
       # Own it (ADR-129 rule (c)), COMPOSED with any EXIT trap already installed.
       #
       # Unescaped with PARAMETER EXPANSION, never `eval`. `trap -p` emits the body single-quoted
       # with a literal quote as the four-character sequence '\'' ; stripping the outer quotes and
       # re-wrapping in double quotes leaves those unbalanced and makes the composed trap a SYNTAX
       # ERROR, which then never runs and leaks the sandbox. `eval` would round-trip it, but
       # ADR-156 forbids eval under .claude/hooks and the sibling copy of this block lives there —
       # one pattern across all three sites beats two spellings of the same fix.
       #
       # Cleanup runs FIRST (#8659 defect B): under the caller's `set -e` a FAILING prior
       # command aborts the trap mid-list, so `<prior>; _soleur_sb_cleanup` skipped cleanup
       # whenever the prior failed. With cleanup first it is unconditional (its own
       # `return 0` can never trip errexit) and the prior body stays verbatim in tail
       # position, preserving its exit semantics exactly. Same fix as the two sibling copies
       # (plugins/soleur/test/test-helpers.sh, .claude/hooks/lib/test-incident-sandbox.sh).
       _soleur_prior_body=""
       _soleur_prior_raw="$(trap -p EXIT)"
       if [ -n "$_soleur_prior_raw" ]; then
         _soleur_s="${_soleur_prior_raw#trap -- }"
         _soleur_s="${_soleur_s% EXIT}"
         _soleur_s="${_soleur_s#\'}"
         _soleur_s="${_soleur_s%\'}"
         _soleur_prior_body="${_soleur_s//\'\\\'\'/\'}"
       fi
       _SOLEUR_SB_OWNED="$_soleur_sb"
       _soleur_sb_cleanup() { [ -n "${_SOLEUR_SB_OWNED:-}" ] && rm -rf "$_SOLEUR_SB_OWNED"; return 0; }
       # shellcheck disable=SC2064
       trap "_soleur_sb_cleanup${_soleur_prior_body:+; $_soleur_prior_body}" EXIT
       unset _soleur_prior_raw _soleur_s _soleur_prior_body _soleur_sb ;;
  *)   printf "FATAL: inherited INCIDENTS_REPO_ROOT is not absolute: %s\n" \
         "$INCIDENTS_REPO_ROOT" >&2
       printf "  A relative root resolves against each hook's cwd.\n" >&2
       exit 1 ;;
esac

DIR=$(cd "$(dirname "$0")" && pwd)
FAIL=0
RAN=0
KILLED=0
# One "<basename>|<rc>" record per signal-shaped suite. An array, not a single slot, because
# the loop must not stop at the first kill and the SELECTION RULE below needs the whole set.
KILLED_RECORD=()

# INLINED VERBATIM from scripts/test-all.sh, byte-for-byte, and pinned as such by
# test-run-all-signal-propagation.sh — the three copies of this classifier cannot drift
# silently. It is NOT sourced from a shared lib: ADR-177 §A3 makes this fatal to SHARE, but not for the reason first recorded: the binding
# constraint is that run-registered-suites.test.sh drives a python SINGLE-FILE mutator over the
# copy, so the two rows that mutate the classifier BODY (drop-rc128-guard, drop-name-guard)
# could not be applied at all if it lived elsewhere. (The original reason — "a sourced lib
# would be absent from the copy" — does not follow: the runner cd's to $ROOT first, so a
# $ROOT-anchored source resolves fine. Corrected in ADR-187 at review; this copy is the
# propagation of that correction.)
# The independent argument for THIS file is stronger still — `guard-script-fixture-tests` runs this file on a
# bare runner with nothing but `actions/checkout`. Do not "improve" one copy.
suite_exit_class() {
  local rc="${1-}" name
  [[ "$rc" =~ ^[0-9]+$ ]] || { printf 'failed\n'; return 0; }   # fail CLOSED on a malformed rc
  (( rc == 0 )) && { printf 'ok\n'; return 0; }
  # `<= 192` is a legibility bound and is NOT load-bearing: the call passes
  # `kill -l $(( rc - 128 ))`, so for every rc in 193..255 the operand is 65..127,
  # which kill -l rejects — the `-n "$name"` guard already excludes it. Mutating
  # this to `rc > 128` leaves every table row byte-identical, so no test pins it.
  # It is kept to state the intended domain, not because a row proves it.
  if (( rc > 128 && rc <= 192 )); then
    name=$(kill -l $(( rc - 128 )) 2>/dev/null) || name=""
    [[ -n "$name" ]] && { printf 'killed\n'; return 0; }
  fi
  printf 'failed\n'
}

# Minimum-suite floor (#7068). Without it the glob is silently de-existable: delete or rename
# a suite out of `test-*.sh` and this script prints "ALL FIXTURE TESTS PASS" over a smaller
# set, with nothing anywhere asserting the membership. That is the same silent-and-green shape
# the suites here exist to catch, applied to their own runner -- and
# test-infra-suite-registration.sh already carries this exact discipline for ITS input while
# this runner carried none for its own.
#
# A FLOOR, not equality: the count is developer-incremented, so `-eq` would turn every added
# suite into a spurious failure. Derived from a green run (15 suites, 2026-10-14, with
# test-check-inngest-bootstrap-build.sh, #8781; 14 on 2026-09-27 with
# test-mint-inngest-bootstrap-tag.sh, #4326; 13 on 2026-09-24 with
# test-cancel-superseded-pr-runs.sh; 12 on 2026-09-19; was 11 until
# test-bump-inngest-bootstrap-pin.sh landed with #8359; 15 with
# test-vinngest-digest-freshness.sh, #10272). Raise it when suites are added; lower
# it deliberately, with a reason. 17 with test-rls-fuzz-ghcr-resilience.sh
# (#10868) — the floor also lagged the real count by one before this suite
# landed (16 suites vs floor 15). 18 with test-check-workflow-duplicate-keys.sh
# (2026-11-07, #12283) — the strict duplicate-key guard's own battery. 19 with
# test-tf-init-retry.sh (2026-12-01, Ref #12742). 20 with test-apt-install-retry.sh
# (2026-12-05, #13512).
MIN_SUITES=20

for t in "$DIR"/test-*.sh; do
  [[ -e "$t" ]] || continue
  RAN=$((RAN + 1))
  echo "=== $(basename "$t") ==="
  # CAPTURE the rc, never `if ! bash "$t"`. The boolean form discards WHICH non-zero came
  # back, which is precisely the bit that separates a terminated suite from a failed one.
  rc=0
  bash "$t" || rc=$?
  _suite_class="$(suite_exit_class "$rc")"
  case "$_suite_class" in
    ok) ;;
    killed)
      KILLED=$((KILLED + 1))
      KILLED_RECORD+=("$(basename "$t")|$rc")
      # Deliberately NOT test-all.sh's `[KILLED]` byte-shape: that line carries a trailing
      # `, <N>ms)` field and main-health-monitor.yml anchors on it exactly, precisely so a
      # nested runner's stdout cannot forge the top-level marker. This line is for the human
      # reading this runner's own log; the top-level marker is minted by run_suite from the rc
      # this file exits with.
      echo "[KILLED] $(basename "$t") (exit=$rc, signal-shaped 128+$(( rc - 128 )) = SIG$(kill -l $(( rc - 128 )) 2>/dev/null)) — UNRESOLVED, not a failure: this runner did not measure what terminated it, and exit $rc is also what a suite calling exit($rc) reports." >&2
      ;;
    failed) FAIL=1 ;;
    # Fail CLOSED, and say so out loud. An unrecognized class must never fall through as a
    # pass -- that is the same false green the rc capture exists to remove.
    *) echo "WARNING: suite_exit_class returned unrecognized class for rc=$rc; counting as FAILED." >&2
       FAIL=1 ;;
  esac
  # COMPLETION DISCRIMINATOR (#10921 fix round): the `=== <basename> ===` banner
  # above proves only that the glob enumerated the suite; this `done` line
  # proves the suite's process returned a directly-observed rc — the standing
  # skip-persistence probe keys its per-suite "observed" positive control on
  # it. A signal-KILLED suite gets NO done-line: a suite that never ran to
  # completion must read unobserved (TRANSIENT) there, never clean. Residual:
  # a suite that exits non-zero before reaching its late rows still earns the
  # line — bounded, because that run is already red.
  [[ "$_suite_class" == killed ]] || echo "=== $(basename "$t") done ==="
  echo ""
done

if (( RAN < MIN_SUITES )); then
  echo "::error::run-all: ran only $RAN fixture suite(s), expected >= $MIN_SUITES."
  echo "         A suite was deleted or renamed out of the test-*.sh glob. If that was"
  echo "         deliberate, lower MIN_SUITES in the same commit and say why."
  FAIL=1
fi

# Precedence, in order. The floor is folded into FAIL above and is therefore evaluated BEFORE
# the killed arm -- it stays dominant.
if (( FAIL != 0 )); then
  echo "ONE OR MORE FIXTURE TESTS FAILED"
  exit 1
fi

if (( KILLED > 0 )); then
  # SELECTION RULE (deterministic, and stated so two runs of the same failure cannot report
  # different numbers): the signal-shaped rc of the LEXICOGRAPHICALLY-FIRST killed suite
  # basename, byte-ordered. `LC_ALL=C` is a prefix on `sort` alone -- pinning it here rather
  # than in the environment keeps the fixture suites running under the ambient locale.
  # Read in the current shell via `< <(...)`, never `$(...)` around the counter, so nothing
  # that must escape the loop is computed in a subshell.
  KILLED_RC=""
  KILLED_NAME=""
  while IFS='|' read -r _kname _krc; do
    if [[ -z "$KILLED_RC" ]]; then
      KILLED_NAME="$_kname"
      KILLED_RC="$_krc"
    fi
  done < <(printf '%s\n' "${KILLED_RECORD[@]}" | LC_ALL=C sort)
  if [[ ! "$KILLED_RC" =~ ^[0-9]+$ ]]; then
    # Fail CLOSED: KILLED>0 with no usable rc means the record went missing, which is a bug in
    # this file, not a passing run.
    echo "::error::run-all: $KILLED suite(s) classified killed but no rc was recoverable — treating as failure."
    echo "ONE OR MORE FIXTURE TESTS FAILED"
    exit 1
  fi
  echo "$KILLED FIXTURE SUITE(S) TERMINATED SIGNAL-SHAPED, NONE FAILED — exiting $KILLED_RC (from $KILLED_NAME)"
  exit "$KILLED_RC"
fi

echo "ALL FIXTURE TESTS PASS"
