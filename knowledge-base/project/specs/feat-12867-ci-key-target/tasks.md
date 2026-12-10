# Tasks: docs — CI SSH key target moves with the jump flip (#12867)

Plan: knowledge-base/project/plans/2026-12-10-docs-ci-key-moves-with-jump-flip-plan.md

## 1. Edits

- [x] 1.1 ADR-327: one sentence after the "CI dial change" bullet (CTO ruling A/B wording).
- [x] 1.2 model.c4: `github -> tunnel` count 28 -> 29, name `disk_monitor_install_web2`; append a dated
      resolution line to the 2026-12-06 DRIFT note.

## 2. Checks

- [ ] 2.1 C4 syntax + render suites; c4-count-parity suite.
- [ ] 2.2 Diff scope: only the two files, the plan and this file.

## 3. Out-of-branch acts (owner chose "Drop it, docs PR")

- [ ] 3.1 Comment on #12867: ruling A and the PR list (J-a, J-b1, J-b2, J-c, C-a, C-b).
- [ ] 3.2 Comment on #12871: the four web-1 literals and the parity-check extension.
- [ ] 3.3 C-a plan row "CI key target" on feat-12867-connector-registry-pr: discharged by J-b2.

## 4. Ship

- [ ] 4.1 review, compound, ship (draft PR, Ref never Closes).
