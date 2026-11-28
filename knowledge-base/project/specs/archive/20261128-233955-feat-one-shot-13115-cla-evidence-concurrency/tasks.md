# Tasks: fix(ci) a comment run must not cancel the PR head's pending cla-evidence run

Plan: `knowledge-base/project/plans/archive/20261128-233955-2026-11-28-fix-cla-evidence-concurrency-group-plan.md`
Rulings: `knowledge-base/project/specs/archive/20261128-233955-feat-one-shot-13115-cla-evidence-concurrency/decision-challenges.md`

## 1. RED guard

- [x] 1.1 Create `apps/web-platform/test/cla-evidence/concurrency-group.test.ts` per the plan's Guard Contract (real file, 11 mutation rows as 24 mutants, swapped-order must-pass row).
- [x] 1.2 Add it to `REPO_WIDE_SUITES` in `apps/web-platform/test/repo-wide-suites.ts`.
- [x] 1.3 Run it against the unchanged workflow and record the failure (expected: head equals comment, two heads collide).

## 2. GREEN

- [x] 2.1 Replace the comment and `concurrency:` block in `.github/workflows/cla-evidence.yml` with the plan's block. Touch nothing else in the file.

## 3. Verify

- [x] 3.1 `cd apps/web-platform && npx vitest run test/cla-evidence test/repo-wide-containment.test.ts`
- [x] 3.2 `bash plugins/soleur/test/pr-fanout-ledger.test.sh` (takes over two minutes; run in the background)
- [x] 3.3 `actionlint -shellcheck=` (1.7.7) on the workflow
- [x] 3.4 Security review at 2153d675a1 and again on the fix range at 726bffd91f
- [x] 3.5 Review fixes: closed operand set, job-level `concurrency` refused, comment wording, local affected edge for a workflow-only edit

## 4. Follow-up

- [x] 4.1 Comment on #7816 (issuecomment-7246211410): dormant `license/cla` gate, cause and measurement, two acceptance conditions (names #7813). No new issue. Legal posture belongs to `soleur:legal:clo`.
- [ ] 4.2 After merge, run the plan's post-merge check on `cla-evidence.yml` `pull_request_target` runs.
