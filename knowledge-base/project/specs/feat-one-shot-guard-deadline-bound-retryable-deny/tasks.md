# Tasks: destructive-command guard denies retryably when only the clock tripped

Plan: `knowledge-base/project/plans/2026-12-06-fix-guard-deadline-bound-retryable-deny-plan.md`.
Rulings: `decision-challenges.md` in this directory. Do not close #13233.

## Phase 0: Baseline

- [ ] 0.1 Time one full run of `bash plugins/soleur/test/destructive-command-guard-hook.test.sh` on the unchanged hook; record wall time and load for the PR body.

## Phase 1: RED (suite only; commit before any hook edit)

- [ ] 1.1 `hook_run` strips `SOLEUR_DESTRUCTIVE_GUARD_TEST_DEADLINE_S` and `SOLEUR_DESTRUCTIVE_GUARD_TEST_TRIP_AT_RECORD` (row extras still win).
- [ ] 1.2 New live-hook rows: R1, R1-control, R1b, R1-text, R1-seam-named, R2, R2-reorder, R2-control, R2-zero, R2-ask, R3, R3-degraded, R4 loop (one helper, one value list), R4-five, R4-inject, R4-lower-only, R5-strip.
- [ ] 1.3 Flip existing rows to deny `bound-deadline`.
  - [ ] 1.3.1 The 9 `deadline_row` calls: label, decision, prefix plus per-site phrase `jqchk`, `_DL_*` anchors moved to `clock_tripped`; keep `HE_OK`.
  - [ ] 1.3.2 `slow-none` and `slow-rec-empty` rows and their `reason_has` rows.
  - [ ] 1.3.3 Lexer seam alarm row, its `reason_has` and tail `jqchk`.
  - [ ] 1.3.4 `_RID_EXPECT` gains `bound-deadline`.
  - [ ] 1.3.5 `# catches M-x` comments on catching rows.
- [ ] 1.4 Census: one raw `SECONDS >= DEADLINE_S` (inside `clock_tripped`), call floors for the three helpers, failure message prints the fix; self-test with compliant, raw-read and empty fixtures.
- [ ] 1.5 Stub self-test: `ask-bound.sh`, `ask-destroy.sh`, `deny-deadline.sh`, `deny-home.sh`; drive R1, R1b, R2, R2-control, R2-reorder, R2-zero, R2-ask, R3 (one ok, the rest bad).
- [ ] 1.6 Raise `MIN_CASES` by the counted number of new `chk` calls.
- [ ] 1.7 Run; confirm the RED list fails for the right reason; commit the RED commit.

## Phase 2: GREEN (hook, verifier)

- [ ] 2.1 Seam block, `SEAM_NOTE` (names the variable and the unset-and-restart fix), CLOCK AND CAPS header block, `clock_tripped` / `record_trip` / `cap_bound`; `DEADLINE_S=6` stays one line.
- [ ] 2.2 Per-record read check uses `clock_tripped || record_trip`.
- [ ] 2.3 Every other clock read through `clock_tripped` (frame loop mask first); five lexer-path caps through `cap_bound`.
- [ ] 2.4 Read-time extension clamp (`DL_PRE`), 9 s cap kept.
- [ ] 2.5 `DEADLINE_TAIL` and `deny_deadline` via `emit_fixed`; `SEAM_NOTE` appended in `ask_bound` and `BOUND_NOTE`.
- [ ] 2.6 `ask_parse` lexer-alarm arm denies `bound-deadline`.
- [ ] 2.7 Lexer-empty caller denies on `LE_CLOCK`.
- [ ] 2.8 §6 decision inside `BEST_RANK == 0`; ask names `${CAP_WHY:-$BOUND_WHY}`.
- [ ] 2.9 Hook header sections updated.
- [ ] 2.10 `scripts/verify-agent-security-slice1.sh` `guard_says` unsets both seam variables; run its test.
- [ ] 2.11 Full suite, mutation suite, `shell-argv-parity.test.sh`, `shellcheck` on three files; compare wall time to Phase 0.

## Phase 3: Docs, decision record, matrix

- [ ] 3.1 `.claude/hooks/README.md` roster row and two tests-only env-table rows.
- [ ] 3.2 ADR-277 addendum amending D3 and D6 (inline notes, CPO sign-off, seam, residuals incl. 10 s kill and still-stalling shapes, server-side sentence, matrix table).
- [ ] 3.3 Run the mutation matrix on landing-checked copies; table into PR body and ADR.
- [ ] 3.4 PR body: seam design, matrix, wall times, #13233 stays open, `## Changelog`, `semver:patch`; no `.mcp.json` in the diff.
- [ ] 3.5 Ship phase: comment on #13233 naming the three still-stalling shapes.
