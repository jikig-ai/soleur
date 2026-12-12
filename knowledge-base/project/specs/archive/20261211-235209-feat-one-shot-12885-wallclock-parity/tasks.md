# Tasks — ci: parity test binding required-checks.txt to wallclock bounds TSV

Plan: `knowledge-base/project/plans/2026-12-10-ci-parity-test-required-checks-wallclock-bounds-plan.md`
Branch: `feat-one-shot-12885-wallclock-parity`
Issue: #12885
PR: #13920

## Phase 1 — red fixtures first

- [x] 1.1 Record the current green baselines for
      `bash plugins/soleur/test/required-checks-canonical-parity.test.sh` and
      `bash scripts/watch-wallclock-p90-11774.test.sh`.
- [x] 1.2 Add Test 13 harness/fixture expectations to
      `plugins/soleur/test/required-checks-canonical-parity.test.sh` before the comparator,
      insofar as the suite structure permits, and factor the existing shell parser so
      `parse_ci_required` applies canonical quote/CLA post-processing to a raw
      watch-compatible logical-population helper.
- [x] 1.3 Add hostile-byte expectations to `scripts/watch-wallclock-p90-11774.test.sh`
      before editing the watch script: U+2028/U+2029, bidi/format bytes, ESC/CR,
      invalid non-UTF-8 bytes, `%0A`/`%0D`, raw-tab ingestion, and ordinary
      visible-text positive controls.
- [x] 1.4 Run both targeted suites and record that the new rows fail for the intended
      reason while existing rows remain green.

## Phase 2 — parity comparator

- [x] 2.1 Add `BOUNDS_FILE="scripts/required-check-wallclock-bounds.tsv"` as the simple
      repo-relative operand spelling and run the terminal comparison from the repository
      root; do not spell the real operand as `$REPO_ROOT/...`.
- [x] 2.2 Write the Python comparator once into the suite scratch directory. For fixture
      calls, normalize the required population with the shell logical-population helper before
      invoking it; for the real committed-file assertion, normalize `$CONFIG_FILE` to a
      scratch file, keep `cd "$REPO_ROOT"` off the `python3` line, and invoke
      `python3 "$PARITY_COMPARATOR" "$REAL_REQUIRED_NORMALIZED" "$BOUNDS_FILE"`,
      so the simple relative operand is both runtime-correct and derivation-visible.
- [x] 2.3 Parse the populations with watch-compatible semantics: trim outer POSIX
      `[[:space:]]` whitespace (not Unicode `.strip()`), skip blank and leading-`#` rows,
      preserve inline `#` and interior spaces, include CLA rows, split records only on
      ASCII LF, strip the established simple surrounding-quote spelling aid,
      pin byte-oriented locale semantics, and reject NUL/unterminated input.
- [x] 2.4 Validate bounds rows structurally: exactly four tab-separated fields, numeric
      positive PR/MQ bounds, numeric `margin_frac < 2`, no empty key, no duplicates.
- [x] 2.5 Compare both directions as sets; report every required-only and bounds-only
      offender in one diagnostic; fail closed on empty populations and unmodeled input.
- [x] 2.6 Wire real-file assertions plus mutations for required-only, bounds-only,
      two simultaneous offenders, malformed arity/numbers/margin/duplicates, empty
      populations, duplicate required rows, tab-bearing required names, and positive
      controls for row order, blank lines, comments, inline `#`, interior spaces,
      CLA inclusion, quote-as-syntax normalization, malformed empty-key/comment-shaped
      rows, NUL/unterminated input, hostile comparator diagnostics, and
      byte-constructed Unicode-whitespace trim parity.

## Phase 3 — wallclock-watch output hardening

- [x] 3.1 Add a Python/`unicodedata` sanitizing helper to
      `scripts/watch-wallclock-p90-11774.sh` mapping `Cc`, `Cf`, `Zl`, and `Zp` to spaces;
      use explicit UTF-8 binary input/output streams with replacement decoding so
      invalid non-UTF-8 bytes cannot round-trip through surrogateescape.
- [x] 3.2 Provide distinct workflow-command and stream forms; the workflow-command
      form flattens CR/LF with other control bytes and additionally percent-encodes `%`.
- [x] 3.3 Reject tab-bearing required-check names at ingestion before tab-separated
      samples/findings state is built; sanitize the cannot-establish diagnostic itself.
- [x] 3.4 Sweep every enumerated emit site: malformed-row whole-line/key/number
      diagnostics, duplicate/stale/breach diagnostics, standing report body, drift
      comment, `--print-report` population, aggregate rows, and flagged set.
- [x] 3.5 Keep raw names as associative-array keys and sentinel-hash inputs; sanitize
      display/output copies only.

## Phase 4 — wiring and anti-vacuity

- [x] 4.1 Verify `TEST_GROUP=all bash scripts/test-all.sh --print-selection \
      --paths=scripts/required-check-wallclock-bounds.tsv` emits the
      `plugins/soleur/test/required-checks-canonical-parity.test.sh` receipt with
      selected bit `1` without editing `scripts/lib/test-affected-paths.sh`; if it
      cannot, reassess the collision-sensitive index edit before proceeding.
- [x] 4.2 Measure the green canonical-parity assertion count and update
      `print_results` to the measured new floor (`200`).
- [x] 4.3 Run `bash -n` on both edited shell files.
- [x] 4.4 Run both targeted suites green and quote exact pass/fail counts.
- [x] 4.5 Run the affected-test verification command and record the selection receipt.

## Acceptance criteria

See the plan's `## Acceptance Criteria`. The load-bearing end-state is:

- committed real files pass bidirectional parity with non-empty populations;
- fixture drift in either direction turns the required pre-merge suite red and names
  every offender;
- hostile Unicode/control/format bytes, invalid non-UTF-8 bytes, and workflow-command
  percent digraphs cannot survive covered watch output;
- raw-tab input fails closed before corrupting TSV internal state;
- targeted suites and `bash -n` are green.

## QA before merge

- Inspect the final diff for parser drift, vacuous assertions, and unsanitized emit sites.
- Re-run both targeted suites after the final rebase.
- Confirm no workflow, required-context, shard-table, or population-file edit crept in.
