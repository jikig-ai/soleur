---
lane: single-domain
plan: knowledge-base/project/plans/2026-11-29-chore-bastion-not-ready-alert-target-plan.md
---

# Tasks: feat-one-shot-13127-bastion-alert-target

## Phase 1: Tests first

- [x] 1.1 `tests/scripts/test-bastion-boot-verify.sh`: derive the title, positional `gh` stub, re-anchored rows with `CR == posted`, mutations 1 to 5 and 9, `MIN_CASES`
- [x] 1.2 `tests/scripts/test-bastion-host-replace-workflow.sh`: stub, audit keys, `STEP_ENV`, `BASE_CTX`, summary rows, raw-byte `9421` row, mutations 6 to 8, `verify`-step harness rows, `MIN_CHECKS` and `MIN_MUT`
- [x] 1.3 Confirm RED on both suites

## Phase 2: Implementation

- [x] 2.1 `scripts/lib/bastion-boot-verify.sh`: constant, two-line `_bbv_record_comment`, `gh issue create`, three best-effort edits, by-hand messages, header
- [x] 2.2 Both bastion workflows: `COMMENT_TARGET`, `cm=` arms, permission comment
- [x] 2.3 Runbook (three lines) and the ADR-327 parenthetical

## Phase 3: Verification and ship

- [x] 3.1 Run the suites and greps in the Acceptance Criteria
- [x] 3.2 Read-only merge-tree check against the head of PR 13154
- [x] 3.3 PR body: `Closes #13127`, `Ref #9421`, the `test-affected-paths.sh` note
- [ ] 3.4 After merge, an agent ticks the 13127 line in the 9421 body (9421 stays open)
