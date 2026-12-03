# Tasks — fix2-mastra-skill (soleur:mastra stack skill)

Plan: `knowledge-base/project/plans/2026-11-26-feat-mastra-stack-skill-plan.md` (v3).

## 1. Setup

- [x] 1.1 Worktree `fix2-mastra-skill` from `main`; upstream `mastra-ai/skills` cloned at `3f7ff836`.
- [x] 1.2 Install `@mastra/core` 1.86.0, `@mastra/evals` 1.10.12, `mastra` 1.40.2, `create-mastra` 1.40.2, `ai` 7.0.183 in scratch with `--ignore-scripts`.
- [x] 1.3 Early commit of the skill with `## Formatter and linter defaults` (41651659c).

## 2. Core implementation

- [ ] 2.1 Tests first: `skills/mastra/test/detect-mastra.test.sh`, `test/privacy-check.test.sh`, `test/no-egress.test.sh` (RED).
- [ ] 2.2 `skills/mastra/scripts/detect-mastra.sh` (pruned find, no git, exit 1 on error).
- [ ] 2.3 `skills/mastra/scripts/privacy-check.sh` (risk/notice/ok/error lines, `~/` paths, no values).
- [ ] 2.4 SKILL.md v2/v3 edits: heading rename (CLO R2), consent sentence, hold rule, run command, test-run telemetry (`test.env`), `create-mastra --no-skills`, judge-model disclosure, keyless default, non-affiliation (R4), typescript-node fallback, Biome/ESLint `.mastra/` ignore.
- [ ] 2.5 testing-agents.md: telemetry note for in-process `@mastra/core`; vitest `test.env`.
- [ ] 2.6 `plan-community-discovery.md`: "Built-in stack skills (always runs)" section, plugin-root notice, Mastra row, pinned bullet schema.
- [ ] 2.7 `plugins/soleur/licenses/Apache-2.0.txt`; NOTICE lines (R1 pointer, R3 not-a-bundle).
- [ ] 2.8 `model.c4` skills count 108 → 109 (+ generated JSON if required).

## 3. Testing

- [ ] 3.1 Run the three new suites (GREEN) and mutation-check each guard row.
- [ ] 3.2 `bun test` components, grok-harness-invoke, cursor-name-map; `sync-readme-counts.sh --check`; `c4-count-parity.test.sh`; skill-body-budget lint.
- [ ] 3.3 `bash scripts/test-all.sh` (default affected gate).
