---
title: "Tasks: arm-token consumer PR (#12158, step 1 of 3)"
branch: feat-one-shot-12158-arm-token-consumer
issue: 12158
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-25-chore-inngest-arm-token-consumer-removal-plan.md
---

# Tasks: arm-token consumer PR (Ref #12158, Ref #10390)

File numbers, final wording and constraints are in the plan. Read its "Operator Holds" first: no relay stage, dispatch, host replace,
rollback, resume or revoke. `export PU_TIERB=0` before every local test run. Run single suites, not the whole test run. Never write a
destroy-ack or apply-skip marker in a commit message or the PR body.

## Phase 1: tests first

- [x] 1.1 File 2, Guard 1: zero rows for the arm name in the workflow and in `scripts/cutover-inngest.sh`, through one count function; delete
  the arm copies and the ungated loop; parity row reads the write token with an anchored key; three suite rows of the matrix
- [x] 1.2 File 2, Guard 3: run the check's body under `bash -e` and `env -i` with a stub `doppler`; eight cases
- [x] 1.3 File 3, Guard 2: one shared reader function, three names, widened patterns, a mutant for each
- [x] 1.4 File 4: remove the arm name from `MIXED_OK`, correct both comments, keep `REPO_SCOPED_PRIV`
- [x] 1.5 File 5: `PRODUCER_JOIN` row for the `doppler` stub
- [x] 1.6 Run the five suites and record which rows fail against the unchanged workflow

## Phase 2: workflow

- [x] 2.1 File 1: delete the export step and its comment block; correct the three comments
- [x] 2.2 File 1: rewrite the body of "Write-token freshness check"
- [x] 2.3 The five suites pass; set `_EXACT_FLOOR`, the preflight floors and `PJ_TRIPLES` from measured runs
- [x] 2.4 Run the matrix rows that are not suite rows on a scratch copy; record each result for the PR

## Phase 3: scripts and `.tf` comments

- [x] 3.1 Files 6 to 9: comments only, then criterion 5
- [x] 3.2 Files 10 and 11: relay clause without backticks, and row w.19
- [x] 3.3 Files 12 to 15: replace messages; `confirm` stays directly after `apply_target`
- [x] 3.4 File 16: key-rotate message
- [x] 3.5 Run their suites from "Test Scenarios"

## Phase 4: runbooks and records

- [x] 4.1 Files 17 to 22 and 24: runbook text, hold sentence once, pointer line at each route
- [x] 4.2 Files 23, 25 and 26: wording from comments 8037621314, 8037786223 and 8038157523
- [x] 4.3 Files 27 to 29: ADR-241 entry, C4 edge, regenerated JSON
- [x] 4.4 `python3 scripts/lint-infra-no-human-steps.py` on the edited runbooks
- [x] 4.5 Sweep by claim with the phrases in the plan; settle each hit

## Phase 5: evidence and merge

- [ ] 5.1 Pre-merge criteria 1 to 4 and 11
- [ ] 5.2 Merge conditions, criteria 5 to 10, read just before arming; if one is false, the merge needs the owner's go
- [ ] 5.3 Merge with `--match-head-commit`

## Phase 6: after the merge

- [ ] 6.1 Criteria 12 to 14: the merge apply reads 0/0/0, the repo secret is still listed, the release runs ended well
- [ ] 6.2 Criterion 15: comment on #12158 with the settled items, the revoke PR, and the `hold` check PR as a precondition for the next
  replace or rehearsal; #12158 and #12229 stay open
