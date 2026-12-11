---
plan: knowledge-base/project/plans/2026-11-26-fix-research-briefs-coverage-goals-not-word-counts-plan.md
branch: fix2-research-coverage-not-word-count
lane: cross-domain
---

# Tasks: research briefs carry coverage questions, never word-count targets

## Phase 1 — Setup

- [x] 1.1 Record byte headroom for plan / work / deepen-plan SKILL.md against `plugins/soleur/test/skill-body-budget.json`.

## Phase 2 — Core implementation (test first)

- [x] 2.1 RED: write `plugins/soleur/test/research-brief-coverage.test.ts` (linter fixture table, template lints, wiring pins, workflow render/eval); confirm it fails.
- [x] 2.2 GREEN: `plugins/soleur/skills/plan/lib/research-brief-lint.mjs` (`lintBrief`).
- [x] 2.3 GREEN: `plugins/soleur/skills/plan/references/research-brief-coverage.md` (rules, template, writing questions, coverage check, anti-example).
- [x] 2.4 GREEN: plan SKILL.md — `### 0.8. Research Briefs: Coverage Questions, Not Word Counts` before `## Main Tasks`; trim §1.6 `Examples:` and §5 `**Code & Examples:**`; ≥ 50 B free.
- [x] 2.5 GREEN: work SKILL.md — `### Research Briefs: Coverage Questions, Not Word Counts` before `### Phase 2.5`; shorten the "Research without cascade-validate loop" pitfall; ≥ 50 B free.
- [x] 2.6 GREEN: `work-subagent-fanout.md` — Step B2 research-task instruction line; Step B3 coverage-check line.
- [x] 2.7 GREEN: deepen-plan SKILL.md — replace §4 lead-in + `Task Explore` fence (lines 268–278) with the coverage template, link and §6 forward note; remove the `<thinking>` block and its blank line; ≥ 50 B free.
- [x] 2.8 GREEN: `deepen-plan.workflow.js` — optional `coverageQuestions` (parse schema + STEP 3 extraction), `researchPrompt()` coverage block + fallback question + `openQuestions` instruction, optional `openQuestions` in `ENRICHMENT_SCHEMA`, `mergePrompt()` prints open questions; syntax-check.

## Phase 3 — Testing and verification

- [x] 3.1 Mutation pass: apply each Guard Contract row, record observed result for the PR body.
- [x] 3.2 `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`; markdownlint on changed `.md`.
- [x] 3.3 Stage files; run the AC8 bun suites and `bash plugins/soleur/test/schedule-task-design.test.sh`.
- [x] 3.4 `bash scripts/test-all.sh` (default affected mode) as a verification step.
