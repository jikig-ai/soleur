# Tasks: fix2-brainstorm-roadmap-report-only

Plan: `knowledge-base/project/plans/archive/20261126-224503-2026-11-26-fix-brainstorm-roadmap-freshness-report-only-plan.md`

## Phase 1: Setup

- [x] 1.1 Copy `origin/main`'s brainstorm skill into a scratch dir (`git show origin/main:<path>` per file) for the RED run (H5).

## Phase 2: Core Implementation

- [x] 2.1 RED: add `plugins/soleur/test/brainstorm-roadmap-report-only.test.ts` (Guard 1); run it with `BRAINSTORM_SKILL_DIR` at the `origin/main` copy and on the live tree; record the failures.
- [x] 2.2 GREEN: replace `### Phase 0.25` with the plan's block 1.
- [x] 2.3 GREEN: add the `**Roadmap drift.**` paragraph to `### Phase 0.5` › `#### Processing Instructions` (block 2).
- [x] 2.4 GREEN: add the `## Roadmap Drift` sentence to `### Phase 3.5` (block 3).
- [x] 2.5 Amend ADR-094 (`## Amendment — 2026-11-26 (brainstorm is no longer a roadmap writer)`; covers Context item 1 and Decision §2; corrects §2's re-grep, which missed `cron-roadmap-review.ts` / `cron-growth-audit.ts`).
- [x] 2.6 Learnings: superseded notes in `workflow-issues/stale-roadmap-incorrect-domain-assessment-BrainstormSkill-20260410.md`, `2026-05-09-…roadmap-skip-cmo-scope.md`, `2026-05-15-…umbrella-child-prs-before-leader-spawn.md`, `2026-05-10-content-vendoring-pin-policy-brainstorm.md`; resolved note in `2026-07-16-advisory-first-precedent-…md` item 5.

## Phase 3: Testing

- [x] 3.1 `bun test plugins/soleur/test/brainstorm-roadmap-report-only.test.ts` green on the branch.
- [x] 3.2 H4 by hand: `section()` returning the whole file turns the moved-paragraph row green; restore.
- [x] 3.3 Existing suites: `bun test` wireframe-feedback-pause, mandatory-wireframes-hardening, pencil-headless-prose, workflow-fidelity; `bash` lane-frontmatter, spec-kit-intake, cto-interface-selector, roadmap-reconcile, generate-kb-index.
- [x] 3.4 `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`; `wc -c` SKILL.md ≤ 141000.
- [x] 3.5 `bash scripts/markdown-lint.sh <edited .md files>`.
- [x] 3.6 Repo-wide grep (excluding `**/archive/**` and this plan/spec) finds no text presenting the brainstorm roadmap write as current.
