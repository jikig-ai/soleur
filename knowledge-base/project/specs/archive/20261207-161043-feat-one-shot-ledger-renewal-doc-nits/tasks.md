# Tasks — feat-one-shot-ledger-renewal-doc-nits

Plan: `knowledge-base/project/plans/2026-12-07-docs-ledger-renewal-review-wording-nits-plan.md`

## 1. Core edits

- [x] 1.1 In the archived `knowledge-base/project/specs/archive/20261207-070021-feat-one-shot-encryption-ledger-renewal-2026-12/decision-challenges.md`, add "T1, " to the trailing `Note (2026-12-07):` line. Touch nothing else.
- [x] 1.2 In `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`, apply the wording for (b) in the rename-guard merge bullet, which replaces "renamed or copied".
- [x] 1.3 In the same bullet, apply the wording for (c): the `<merge>^1..<merge>^2 -- <path>` check, the `<merge>^2 <merge> -- <path>` content check, `git rebase <merge>^2` with the newest-merge clause, and `ORIG_HEAD HEAD`.
  - Superseded at review (ad1199509c, cb829f6846, e49f24501c and the full-panel fix), 2026-12-07: the shipped bullet is the five-step procedure that the plan's AC2 and AC3 pin.

## 2. Verification

- [x] 2.1 Run AC1 to AC5 from the plan.
- [x] 2.2 Run markdownlint on `ci-run-diagnosis.md`.
