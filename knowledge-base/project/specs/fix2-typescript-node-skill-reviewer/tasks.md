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
- [x] 4.3 Affected gate via `gate-or-skip.sh`: rc 1, `272/792` (selected 301 of 774; queued behind
  a sibling worktree's run). One failure was this branch's — `harness-parity-tree` flagged a bare
  agent leaf in review block 14 — fixed in `ecb7d9d22` and re-verified (515 pass). The other 28
  failing suites fail identically on a detached `origin/main` checkout (`6baae0968`) in this
  sandbox: guards disabled by the session environment (`SOLEUR_DISABLE_DESTRUCTIVE_GUARD=1`,
  `SOLEUR_DISABLE_HOOK_INPUT_ASK=1`), missing `script(1)`, missing PyYAML/gitleaks at gate time
  (installed; 19 suites then passed), and cloud-detect/opencode live arms (bun: 21 fail on the
  branch; 3 + 18 fail on main). None reads a file this branch changes. Tracking issues could not
  be filed (read-only token).
