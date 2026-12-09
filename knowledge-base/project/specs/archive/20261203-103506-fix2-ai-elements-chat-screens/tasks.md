# Tasks: AI chat and agent screens use AI Elements and always show progress

Plan: `knowledge-base/project/plans/2026-11-26-feat-ai-elements-chat-screen-progress-plan.md`
Branch: `fix2-ai-elements-chat-screens`. Issue: not yet filed (`Closes #ISSUE_PENDING (item 10)`).

## Phase 1: Setup

- [x] 1.1 Re-measure byte headroom (`plan`, `review` SKILL.md vs `plugins/soleur/test/skill-body-budget.json`)
  and the skill description total vs `SKILL_DESCRIPTION_WORD_BUDGET`; record both.
- [x] 1.2 Grep `apps/web-platform/server/inngest/` for crons that run `review` or `plan` and read their
  Bash allowlists; note the outcome for the review section's missing-token clause.

## Phase 2: Tests first (RED)

- [x] 2.1 Write `plugins/soleur/test/ai-elements-skill.test.ts`:
  - [x] 2.1.1 Detection table for `detect-ai-chat.mjs` (`--dir`, `--files-from`, combined, usage),
    fixtures synthesized under a temp dir with absolute paths.
  - [x] 2.1.2 Guard 1 (no API key / gateway-line allowlist) as a pure function; shipped tree + mutation rows.
  - [x] 2.1.3 Guard 2 (review section wiring + reference states + mid-reply body) as a pure function;
    shipped tree + mutation rows.
  - [x] 2.1.4 Guard 3 (plan 1.5 heading + pointer + routing file first-task sentence); shipped tree +
    mutation rows.
- [x] 2.2 Run the suite; confirm it fails for the missing files.

## Phase 3: Core implementation (GREEN)

- [x] 3.1 `plugins/soleur/skills/ai-elements/scripts/detect-ai-chat.mjs`.
- [x] 3.2 `plugins/soleur/skills/ai-elements/SKILL.md` (sections 1–10 of Deliverable 1).
- [x] 3.3 `plugins/soleur/skills/plan/references/plan-stack-skill-routing.md`; plan SKILL.md 1.5
  heading + pointer line (exact text in the plan).
  Amended in review (T6–T8): replaced by an ai-elements row in `plan-community-discovery.md`'s
  built-in stack-skills table, the shared 1.5 pointer, and the shared work Phase 1 clause.
- [x] 3.4 `plugins/soleur/skills/review/references/ai-chat-progress-check.md`; review SKILL.md
  `### AI Chat Screen Progress Check` section.
- [x] 3.5 Registration: `docs/_data/skills.js`, `plugins/soleur/README.md`, root `README.md`,
  C4 counts (`model.c4`, `model.likec4.json`), `plugins/soleur/NOTICE`, budget cap in
  `components.test.ts`, Cursor stub via `bun plugins/soleur/scripts/sync-cursor-name-map.ts`.

## Phase 4: Verification

- [x] 4.1 `bun test plugins/soleur/test/ai-elements-skill.test.ts plugins/soleur/test/components.test.ts`.
- [x] 4.2 `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check`.
- [x] 4.3 `python3 scripts/lint-skill-body-budget.py --base origin/main`.
- [x] 4.4 markdownlint on added/edited `.md`; vendor-mark grep (AC8); discoverability command.
- [x] 4.5 `bash scripts/test-all.sh` (default affected mode): 283/294 selected passed; the 11 reds are environment-only (no `hostname`/`ruff` binaries, contention) and reproduce on `origin/main` or pass in isolation.
