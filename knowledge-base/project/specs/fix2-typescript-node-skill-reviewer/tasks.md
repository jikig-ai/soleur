# Tasks: TypeScript / Node.js skill and reviewer

Plan: `knowledge-base/project/plans/2026-11-26-feat-typescript-node-skill-and-reviewer-plan.md`
Lane: cross-domain (no spec.md — defaulted, fail-closed).

## 1. Setup / early commit

- [x] 1.1 Write `plugins/soleur/skills/typescript-node/SKILL.md` (grok block, style, layout,
  strictness, docs, `## Formatter and linter defaults`, review checklist, sources).
- [x] 1.2 Write `plugins/soleur/agents/engineering/review/typescript-reviewer.md`.
- [x] 1.3 Probe the ESLint fallback (typescript-eslint peer range, config) in a scratch dir; fix the
  skill if a command is wrong.
- [x] 1.4 Commit skill + reviewer (items 8/9 depend on them).

## 2. Core implementation

- [x] 2.1 RED: TypeScript rows in `review/test/fix-round-seats.test.sh`; `hasTypeScript` rows in
  `test/review-tier-parity.test.ts`.
- [x] 2.2 GREEN: `TS_RE` arm (no `area=1`), `SEAT_REGISTRY`, `dim_to_leaf` in `fix-round-seats.sh`.
- [x] 2.3 `review.workflow.js`: `typescript` dimension, `hasTypeScript`, `conditionalDimensions`.
- [x] 2.4 `review/SKILL.md` block 14; `workflows/README.md`; `risk-tier-and-fix-rounds.md`.
- [x] 2.5 `plan-community-discovery.md` always-run stack-skills step; plan §1.5 line; work clause;
  `best-practices-researcher.md` mapping.

## 3. Registries and docs

- [x] 3.1 `docs/_data/skills.js`; `SKILL_DESCRIPTION_WORD_BUDGET`; `EXPECTED_SOLEUR_AGENT_COUNT`.
- [x] 3.2 Regenerate cursor / grok / opencode mirrors.
- [x] 3.3 `model.c4` counts + `regenerate-c4-model.sh`; README counts (`sync-readme-counts.sh`) and
  plugin README rows.

## 4. Testing

- [x] 4.1 Run touched suites (fix-round-seats, review-tier-parity, components, agent-registry,
  cursor, grok, opencode, docs-agents, harness-parity, c4-count-parity).
- [x] 4.2 Mutation rows 1–7 by hand; record results in this spec dir.
- [ ] 4.3 Affected gate via `gate-or-skip.sh`.
