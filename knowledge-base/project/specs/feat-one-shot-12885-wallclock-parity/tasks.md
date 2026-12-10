# Tasks — ci: parity test binding required-checks.txt to wallclock bounds TSV

Plan: `knowledge-base/project/plans/2026-12-10-ci-parity-test-required-checks-wallclock-bounds-plan.md`
Branch: `feat-one-shot-12885-wallclock-parity`
Issue: #12885
PR: #13920

## Phase 1 — red fixtures first

- [ ] 1.1 Record the current green baselines for
      `bash plugins/soleur/test/required-checks-canonical-parity.test.sh` and
      `bash scripts/watch-wallclock-p90-11774.test.sh`.
- [ ] 1.2 Add Test 13 harness/fixture expectations to
      `plugins/soleur/test/required-checks-canonical-parity.test.sh` before the comparator,
      insofar as the suite structure permits.
- [ ] 1.3 Add hostile-byte expectations to `scripts/watch-wallclock-p90-11774.test.sh`
      before editing the watch script: U+2028/U+2029, bidi/format bytes, ESC/CR,
      `%0A`/`%0D`, raw-tab ingestion, and ordinary visible-text positive controls.
- [ ] 1.4 Run both targeted suites and record that the new rows fail for the intended
      reason while existing rows remain green.

## Phase 2 — parity comparator

- [ ] 2.1 Add `BOUNDS_FILE="$REPO_ROOT/scripts/required-check-wallclock-bounds.tsv"`.
- [ ] 2.2 Implement the Python comparator as a heredoc invoked with both input files as
      visible `python3` argv operands (`python3 - "$CONFIG_FILE" "$BOUNDS_FILE"`).
- [ ] 2.3 Parse the populations with watch-compatible semantics: trim outer whitespace,
      skip blank and leading-`#` rows, preserve inline `#` and interior spaces, include
      CLA rows, and do not strip quotes.
- [ ] 2.4 Validate bounds rows structurally: exactly four tab-separated fields, numeric
      positive PR/MQ bounds, numeric `margin_frac < 2`, no empty key, no duplicates.
- [ ] 2.5 Compare both directions as sets; report every required-only and bounds-only
      offender in one diagnostic; fail closed on empty populations and unmodeled input.
- [ ] 2.6 Wire real-file assertions plus mutations for required-only, bounds-only,
      two simultaneous offenders, malformed arity/numbers/margin/duplicates, empty
      populations, and positive controls for row order, blank lines, comments,
      inline `#`, and interior spaces.

## Phase 3 — wallclock-watch output hardening

- [ ] 3.1 Add a Python/`unicodedata` sanitizing helper to
      `scripts/watch-wallclock-p90-11774.sh` mapping `Cc`, `Cf`, `Zl`, and `Zp` to spaces.
- [ ] 3.2 Provide distinct workflow-command, single-value, and stream forms; the
      workflow-command form additionally percent-encodes `%`, CR, and LF.
- [ ] 3.3 Reject tab-bearing required-check names at ingestion before tab-separated
      samples/findings state is built; sanitize the cannot-establish diagnostic itself.
- [ ] 3.4 Sweep every enumerated emit site: malformed-row whole-line/key/number
      diagnostics, duplicate/stale/breach diagnostics, standing report body, drift
      comment, `--print-report` population, aggregate rows, and flagged set.
- [ ] 3.5 Keep raw names as associative-array keys and sentinel-hash inputs; sanitize
      display/output copies only.

## Phase 4 — wiring and anti-vacuity

- [ ] 4.1 Verify `TEST_GROUP=all bash scripts/test-all.sh --print-selection \
      --paths=scripts/required-check-wallclock-bounds.tsv` selects
      `plugins/soleur/test/required-checks-canonical-parity.test.sh` without editing
      `scripts/lib/test-affected-paths.sh`; if it cannot, reassess the collision-sensitive
      index edit before proceeding.
- [ ] 4.2 Measure the green canonical-parity assertion count and update
      `print_results 152` to the measured new floor.
- [ ] 4.3 Run `bash -n` on both edited shell files.
- [ ] 4.4 Run both targeted suites green and quote exact pass/fail counts.
- [ ] 4.5 Run the affected-test verification command and record the selection receipt.

## Acceptance criteria

See the plan's `## Acceptance Criteria`. The load-bearing end-state is:

- committed real files pass bidirectional parity with non-empty populations;
- fixture drift in either direction turns the required pre-merge suite red and names
  every offender;
- hostile Unicode/control/format bytes and workflow-command percent digraphs cannot
  survive covered watch output;
- raw-tab input fails closed before corrupting TSV internal state;
- targeted suites and `bash -n` are green.

## QA before merge

- Inspect the final diff for parser drift, vacuous assertions, and unsanitized emit sites.
- Re-run both targeted suites after the final rebase.
- Confirm no workflow, required-context, shard-table, or population-file edit crept in.
