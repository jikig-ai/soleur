# Tasks — #14399 ratchet lane reads every declared duration table

Plan: `knowledge-base/project/plans/2026-12-18-fix-ratchet-infra-duration-bound-plan.md`. PR #14407.

## Phase 1 — RED

- [x] RED(integration): `a30_table` takes a table path; `a30_suite` creates the parent directory.
- [x] RED(integration): fixtures (a)-(f) in Arm 30, each its own repo. Measured on the unfixed lane: (a) 300, (b) 600,
      (c) 300 and 300, (d) 545, (e) 545, (f) RED (no declaration).

## Phase 2 — GREEN

- [x] `SUITE_DURATION_TABLES` (scripts, infra, heavy) declared next to `COND_TIMEOUT_DEFAULT`; `branch_bound` passes the
      readable members to the unchanged awk program. Header and function comments updated.
- [x] Lane suite GREEN: 335 passed, 0 failed; ASSERTED 336 = `MIN_ASSERTED` (327 + 9).
- [x] Guard 1 mutation matrix, full suite per mutant from a pristine copy (2026-12-20): control 335/0; row 1 6 FAIL
      ((a) x2, (b) x2, (c) infra, (f)); row 2 2 FAIL ((c) heavy, (f)); row 3 (d) 900; row 4 (d) 900 + (e) 600; row 5
      (b) x2 + a30s row 11; row 6 (c) heavy 300; row 7 19 FAIL. Not re-run here: the harness row (shim off PATH, H1),
      which this diff does not touch.

## Phase 3 — Records and verification

- [x] ADR-242 amendment (2026-12-20, #14399).
- [x] R3 rationale correction recorded (decision-challenges.md, ADR, plan).
- [x] `bash -n` on changed shell files; affected-test gate; required CI `test` check on the pushed head.
      (post-merge 2026-12-20: `bash -n` rc=0 on scripts/pre-push-ratchet-lane{,.test}.sh at 91e308e3ce; affected gate
      owned by CI at 91e308e3ce; CI `test` success in run 50643037946:
      https://github.com/jikig-ai/soleur/actions/runs/50643037946/job/156278020716 (draft run 50642236552 failed only
      because it skipped its test legs; no test failed).)
- [x] Review (seat-guard preflight + canary first), compound, ship with Review-Evidence.
      (Review-Evidence https://github.com/jikig-ai/soleur/pull/14407#issuecomment-7889127493: seat-guard preflight
      SEAT_GUARD_ACTIVE + canary denied, coverage=full, unresolved-P1-P2=0; compound =
      knowledge-base/project/learnings/test-failures/2026-12-20-my-mutation-battery-mutated-the-code-and-never-moved-the-fixtures.md;
      shipped as merge 5c27b395cd.)
