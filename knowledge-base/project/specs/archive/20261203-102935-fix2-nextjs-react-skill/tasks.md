# Tasks: fix2-nextjs-react-skill

Plan: [2026-11-26-feat-nextjs-react-stack-skill-plan.md](../../../plans/2026-11-26-feat-nextjs-react-stack-skill-plan.md)

## Phase 1: Setup and detector

- [x] 1.1 Scaffold `plugins/soleur/skills/nextjs-react/` with `init_skill.py` (grok block); commit early so sibling items can reference the name.
- [x] 1.2 Write `test/detect-nextjs-react.test.sh` (synthesized fixtures, full-stdout compare, `PASS == EXPECTED_CASES` verdict).
- [x] 1.3 Write `scripts/detect-nextjs-react.sh` (stack, app_dirs, next_agent_rules, next_bundled_docs, `--changed-files` review trigger, exit 1 on usage).
- [x] 1.4 Run the Guard Contract mutation rows 1-14 and harness row (a) on a sandbox copy; record results in `verification.md`.

## Phase 2: Skill content

- [x] 2.1 `SKILL.md`: detect, precedence, planning, implementing, `soleur:ai-elements` line, `## Formatter and linter defaults`, upstream pointer.
- [x] 2.2 `references/review-checklist.md` (framework items, severity-tagged, own wording).
- [x] 2.3 `references/upstream-sources.md` (licence as published, pinned commits, decisions, non-affiliation line).
- [x] 2.4 Verbatim-overlap check against the upstream files at the pinned commits; record in `verification.md`.

## Phase 3: Registration

- [x] 3.1 `docs/_data/skills.js` (Development), plugin README row, `sync-readme-counts.sh`, cursor mirror, `components.test.ts` budget (+17), C4 count, `components/skills.md` row.
- [x] 3.2 `best-practices-researcher.md`: replace the dead `TypeScript/React → react-best-practices` mapping with `Next.js/React → nextjs-react`.

## Phase 4: Wiring

- [x] 4.1 `plan/references/plan-community-discovery.md`: always-run Built-in stack skills step (signature table row = detector), `## Stack Skills` format, plugin-root note, skip condition scoped to the community steps.
- [x] 4.2 `plan/SKILL.md` §1.5 pointer sentence (sibling-identical wording; reads the reference via `${CLAUDE_PLUGIN_ROOT}` after review).
- [x] 4.3 `work/SKILL.md` Phase 1 step 1: append `; load its ## Stack Skills` (sibling-identical).
- [x] 4.4 `review/SKILL.md` Conditional Agents: one Next.js/React paragraph (`--changed-files`, checklist, general-purpose seat, unknown = run).
- [x] 4.5 `review/workflows/review.workflow.js`: `nextjsReactOutput` classify field (decided in code) + prompt bullet, `nextjs-react` lens-only dimension, `conditionalDimensions` line; `workflows/README.md` prose.
- [x] 4.6 Bun test `plugins/soleur/test/review-nextjs-react-dimension.test.ts` (extract and run `conditionalDimensions`; schema `required`; lens names the checklist).

## Phase 5: Verify

- [x] 5.1 Byte budget lint, components/grok/cursor/C4/review suites listed in AC6, markdownlint on changed markdown, `lint-orphan-test-suites.sh`.
- [ ] 5.2 `bash scripts/test-all.sh` (affected gate, never `--full`).
