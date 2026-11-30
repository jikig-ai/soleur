# Tasks — fix2-plan-review-stack-panel

Plan: `knowledge-base/project/plans/2026-11-26-fix-plan-review-stack-gated-panel-plan.md`

## 1. Setup

- 1.1 Check `fix2-typescript-node-skill-reviewer` for a committed
  `plugins/soleur/agents/engineering/review/typescript-reviewer.md`; merge it (`git merge --no-edit`)
  once present, else continue against the contract id and re-check before ship.

## 2. Tests first (RED)

- 2.1 `plugins/soleur/test/detect-stack.test.ts` — AC1–AC4 cases with synthesized fixtures
  (Rails plan, TS plan, TS plan in Rails repo, gem without routes, Python, plain JS, fenced import,
  no Files section, Files to Read vs Files to Edit, `### files to create/modify`, no `--plan`,
  unreadable plan, unknown flag). Every spawn passes `--root`.
- 2.2 `plugins/soleur/test/plan-review-eng-panel.test.ts` — `computeEngPanel` table, `parseStackProbe`
  accept/reject table, workflow parity + no `BASELINE_PANEL` + REVIEWERS coverage, SKILL.md and
  review/SKILL.md pins (AC5–AC7).
- 2.3 Run both; confirm RED for the right reason.

## 3. Implementation (GREEN)

- 3.1 `plugins/soleur/scripts/detect-stack.sh` (Bash 3.2, POSIX awk).
- 3.2 `plugins/soleur/skills/plan-review/lib/eng-panel.mjs`.
- 3.3 `plan-review.workflow.js`: inline copies, `REVIEWERS.typescript`, `DETECT_SCHEMA.stackProbe`,
  detect prompt, `args.pluginRoot`, `engPanel`, consolidation labels, meta/comment counts, `report.stack`.
- 3.4 `plan-review/SKILL.md`: description, `## Stack-gated engineering panel`, consolidation/threshold
  paragraphs, Workflow pointer + Known-divergence note.
- 3.5 Regenerate the Cursor stub: `bun plugins/soleur/scripts/sync-cursor-name-map.ts`.
- 3.6 `plan/SKILL.md` eng-panel bullet (net-negative bytes); `plan/references/plan-sharp-edges.md` sweep;
  `review/SKILL.md` pointer line.

## 4. Verification

- 4.1 AC8 commands; AC9 grep; `python3 scripts/lint-skill-body-budget.py --base origin/main`.
- 4.2 `bash scripts/lint-orphan-test-suites.sh` registers the two new suites.
- 4.3 `bash plugins/soleur/scripts/detect-stack.sh --root .` prints `rails=no` (discoverability test).
- 4.4 Mutation checks from the Guard Contract (scratch copies only).
- 4.5 After the sibling merge: agent-file resolution assertion (AC10).
