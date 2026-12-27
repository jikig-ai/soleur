# Tasks: docs — CI SSH key target moves with the jump flip (#12867)

Plan: knowledge-base/project/plans/2026-12-10-docs-ci-key-moves-with-jump-flip-plan.md

## 1. Edits

- [x] 1.1 ADR-327: dated amendment inside the "CI dial change" bullet (CTO ruling A/B wording; reworded in review).
- [x] 1.2 model.c4: `github -> tunnel` count 28 -> 29, name `disk_monitor_install_web2`; append a dated
      resolution line to the 2026-12-06 DRIFT note.

## 2. Checks

- [x] 2.1 c4-count-parity and c4-model-freshness suites pass locally.
- [ ] 2.1b vitest C4 syntax/render suites: deferred locally (host load 52.7 > 2x16 cores; worktree has
      no vitest binary); they run in CI.
- [x] 2.2 Diff scope: the two files, the regenerated model.likec4.json, the plan and this file.

## 3. Out-of-branch acts (owner chose "Drop it, docs PR")

- [x] 3.1 (issuecomment-7598767054) Comment on #12867: ruling A and the PR list (J-a, J-b1, J-b2, J-c, C-a, C-b).
- [x] 3.2 (issuecomment-7598767863) Comment on #12871: the four web-1 literals and the parity-check extension.
- [x] 3.2b (issuecomment-7629183986) Correction on #12871: direct CI SSH destinations; the singular-literal parity pin.
- [x] 3.2c (issuecomment-7629185505) Note on #12867: J-b2 must re-pin the singular-literal parity check.
- [x] 3.3 (8c72568543) C-a plan row "CI key target" on feat-12867-connector-registry-pr: discharged by J-b2.

## 4. Ship

- [ ] 4.1 review, compound, ship (draft PR, Ref never Closes).
