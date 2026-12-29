# Tasks: destructive-command guard denies retryably when only the clock tripped

Plan: `knowledge-base/project/plans/2026-12-06-fix-guard-deadline-bound-retryable-deny-plan.md`.
Rulings: `decision-challenges.md` in this directory. Do not close #13233.

## Phase 0: Baseline

- [x] 0.1 Time one full run of `bash plugins/soleur/test/destructive-command-guard-hook.test.sh` on the unchanged hook; record wall time and load for the PR body.

## Phase 1: RED (suite only; commit before any hook edit)

- [x] 1.1 `hook_run` strips `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S` and `SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD` (row extras still win).
- [x] 1.2 New rows (fixtures and self-tested row arguments defined once, before the self-test block): R1, R1-control, R1-misspelled, R1b, R1-text, R1-seam-named, R2, R2-reorder, R2-control, R2-zero, R2-ask, R3, R4 loop (bad value paired with the other seam's forcing value; acceptance read from `SEAM_NOTE`), R4-five (DL5 + TR1), R4-inject (with instrument check), R4-lower-only, R5-strip (subshell), R6 (body check copy), R7 (extension-clamp copy).
- [x] 1.3 Flip existing rows to deny `bound-deadline`.
  - [x] 1.3.1 The 9 `deadline_row` calls: label, decision, prefix plus per-site phrase `jqchk`, `_DL_*` anchors moved to `clock_tripped`; keep `HE_OK`.
  - [x] 1.3.2 `slow-none` and `slow-rec-empty` rows and their `reason_has` rows.
  - [x] 1.3.3 Lexer seam alarm row, its `reason_has` and tail `jqchk` (pins `hard to parse`).
  - [x] 1.3.3a Existing degraded-clock rows stay `ask bound` (must-PASS); lexer-empty row's second `jqchk` folds into the per-site check.
  - [x] 1.3.4 `_RID_EXPECT` gains `bound-deadline`.
  - [x] 1.3.5 `# catches M-x` comments on catching rows.
- [x] 1.4 Census: closed lists of reviewed lines for `\bSECONDS\b` and `BOUND_SOFT=`, call floors for the three helpers, failure message prints the fix; self-test fixtures: compliant, other clock spellings, direct cap, comment-only calls, moved raw read, empty.
- [x] 1.5 Stub self-test: `ask-bound.sh`, `ask-destroy.sh`, `deny-deadline.sh`, `deny-home.sh`, `ask-destroy-nonote.sh`, `ask-bound-clock.sh`; drive R1, R1b, R2, R2-control, R2-reorder, R2-zero, R2-ask, R3 (one ok, the rest bad).
- [x] 1.6 Raise `MIN_CASES` by the counted number of new `chk` calls.
- [x] 1.7 Run; confirm the AC RED list fails for the right reason and the characterization rows (R1-control, R1-misspelled, R2, R2-control, R3, R5-strip, R7) pass; commit the RED commit.

## Phase 2: GREEN (hook, verifier)

- [x] 2.1 Seam block (value copied to `SEAM_DL` after the `case` match), `SEAM_NOTE` (names the variable and the unset-and-restart fix), CLOCK AND CAPS header block, `clock_tripped` / `record_trip` / `cap_bound`; `DEADLINE_S=6` stays one line.
- [x] 2.2 Per-record read check uses `clock_tripped || record_trip`.
- [x] 2.3 Every other clock read through `clock_tripped` (frame loop mask first); five lexer-path caps through `cap_bound`.
- [x] 2.4 Read-time extension clamp (`DL_PRE`), 9 s cap kept.
- [x] 2.5 `DEADLINE_TAIL` next to `PERSON_TAIL`; `deny_deadline` with optional likely-cause argument, run-time body check (`emit_fixed`, else `emit`); `SEAM_NOTE` appended in `ask_bound` and `BOUND_NOTE`.
- [x] 2.6 `ask_parse` lexer-alarm arm denies `bound-deadline` ("busy or the command is hard to parse"); remove `"lexer alarm"` from the shared arm.
- [x] 2.7 Lexer-empty caller denies on `LE_CLOCK`.
- [x] 2.8 §6 decision inside `BEST_RANK == 0`; ask names `${CAP_WHY:-$BOUND_WHY}`.
- [x] 2.9 Hook header sections updated; confirm the `head -n 200` header pins still hold.
- [x] 2.10 `scripts/verify-agent-security-slice1.sh` `guard_says` unsets both seam variables; run its test.
- [x] 2.11 Full suite, mutation suite, `shell-argv-parity.test.sh`, `shellcheck` on three files; compare wall time to Phase 0. Deferred to CI per the operator (ci-is-the-gate); Phase 2 GREEN 1324/1324 ran locally before review.

## Phase 3: Docs, decision record, matrix

- [x] 3.1 `.claude/hooks/README.md` roster row and two tests-only env-table rows.
- [x] 3.2 ADR-277 addendum amending D3 and D6 (inline notes, CPO sign-off, seam, residuals incl. 10 s kill and still-stalling shapes, server-side sentence, matrix table).
- [x] 3.3 Run the mutation matrix on landing-checked copies; table into PR body and ADR.
- [x] 3.3a PR body: seam design, matrix, wall times, #13233 stays open, `## Changelog`, `semver:patch`; no `.mcp.json` in the diff.
- [x] 3.4 Ship phase: comment on #13233 naming the three still-stalling shapes. Posted: https://github.com/jikig-ai/soleur/issues/13233#issuecomment-7486173688
