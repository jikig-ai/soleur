---
title: "feat: Next.js and React stack skill wired into plan, work and review"
date: 2026-11-26
slug: feat-nextjs-react-stack-skill
branch: fix2-nextjs-react-skill
issue: ISSUE_PENDING
closes: ISSUE_PENDING
type: feat
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# feat: Next.js and React stack skill wired into plan, work and review

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). Issue text: item-6 issue file (GitHub issue pending; PR body uses `Closes #ISSUE_PENDING (item 6)`).

Soleur ships no framework guidance for projects built on Next.js or React, so planning,
implementation and review of such a project proceed without any framework-specific checks.
This plan adds a `soleur:nextjs-react` skill and wires a deterministic project detector so the
skill is loaded during plan and work and applied during review.

## Research Insights

### Premise Validation

No GitHub issue or PR is cited (the issue is pending; its text is the item-6 issue file). Checked
on `origin/main` (1ae2e00ca): no `plugins/soleur/skills/nextjs-react/` exists; no skill or script
detects Next.js for plan/work/review (`plan-community-discovery.md` Step 1 table covers flutter,
rust, elixir, go, swift, kotlin, php and excludes TypeScript as covered; `review.workflow.js`
`conditionalDimensions()` has Rails, migration, tests, semgrep/shellcheck, gdpr, anti-slop,
user-impact only). The premise "no guidance for Next.js or React projects" holds. Two partial
Next.js detectors exist and are embedded in larger scripts: `code-to-prd.sh` (next.config only)
and `constraint-scaffold.sh` `detect_nextjs()` (next.config AND a `"next"` key). Neither is
callable as a stack detector and both miss a Next.js app with no `next.config.*` (Next.js does not
require one).

### Property List (Phase 0.6b)

- P1. In a Next.js or React project, `soleur:plan` loads Next.js/React guidance.
- P2. In a Next.js or React project, `soleur:work` loads the guidance before implementing.
- P3. `soleur:review` applies Next.js/React checks to a Next.js/React diff, and not to other diffs.
- P4. The guidance coexists with the rules Next.js itself writes (`next dev` managed `AGENTS.md`
  block, bundled version-matched docs) and never contradicts or edits them.
- P5. Third-party text appears only where its licence clearly allows it, with its notice.
- P6. The skill carries `## Formatter and linter defaults` per the cross-item contract.
- P7. Selection is decided by a deterministic check that a shell test proves (Next.js fixture
  selects; non-Next fixture does not).

### Cut List (Phase 0.6b)

- Vendoring the 70 `react-best-practices` rules → P5/content → cut: no copyright line exists to
  keep, and a short own-words section plus the pinned link covers the property.
- Vendoring the six `vercel/next.js` workflow skills → content → cut: version-coupled, installed
  per project with `npx skills add`; referencing them covers it.
- A new reviewer agent file for Next.js → P3 → cut: a lens-only review dimension (no `agentType`)
  plus the checklist reference covers it, and avoids `SEAT_REGISTRY`/`dim_to_leaf()` edits.
- Reusing `constraint-scaffold.sh` `detect_nextjs()` → P7 → not reusable as-is (AND logic,
  embedded in a generator); a dedicated detector is the minimum.

### Upstream facts (fetched 2026-11-26 via `gh api`, not memory)

- `vercel-labs/agent-skills` @ `5a37a6329fbad3666c3207392a6a7c0110e92efb`: no LICENSE file;
  README `## License` says "MIT"; `react-best-practices` and `composition-patterns` frontmatter
  `license: MIT`; `web-design-guidelines` has no licence field and bundles `command.md` from
  `vercel-labs/web-interface-guidelines` @ `434b7f91364665f2f733b310ec54809bf8f37937` (MIT,
  "Copyright (c) 2025 Vercel Labs"). No copyright line anywhere in `agent-skills`.
- `vercel/next.js` canary @ `cf73f8ca1b6b27a29acf064d401b177f7aa875bb`: MIT, `license.md`
  "Copyright (c) 2025 Vercel, Inc."; `skills/`: `next-dev-loop`, `next-bundle-optimizer`,
  `next-cache-components-adoption`, `next-cache-components-optimizer`,
  `next-partial-prefetching-adoption`, `next-partial-prefetching-optimizer` (all workflow skills;
  install `npx skills add vercel/next.js --skill <name>`).
- Next.js agent rules (docs `01-app/02-guides/ai-agents.mdx`, `.../next-config-js/agentRules.mdx`,
  source `packages/next/src/server/lib/generate-agent-files.ts`): 16.2+ bundles version-matched
  docs at `node_modules/next/dist/docs/`; 16.3 added `agentRules` (default on) and `next dev`
  writes a managed block into project-root `AGENTS.md` between `<!-- BEGIN:nextjs-agent-rules -->`
  and `<!-- END:nextjs-agent-rules -->` telling agents to read the bundled docs first; 16.4 removes
  the block when `agentRules: false`; 16.5 re-syncs it on every start. Separate optional blocks:
  `nextjs-agent-feedback`, `nextjs-agent-upgrade`. Legacy codemod markers
  `<!-- NEXT-AGENTS-MD-START -->`/`<!-- NEXT-AGENTS-MD-END -->` (`npx @next/codemod@canary
  agents-md`, 16.1 and earlier). The guide states framework knowledge should come from the bundled
  docs and Skills are for multi-step workflows.
- Config files Next.js loads: `next.config.{js,mjs,ts}` plus `.mts` (`CONFIG_FILES`,
  `packages/next/src/shared/lib/constants.ts`).
- Lint (framework-docs-researcher, sources `docs/01-app/02-guides/upgrading/version-16.mdx`,
  `docs/01-app/03-api-reference/05-config/03-eslint.mdx`): `next lint` removed in 16 and
  `next build` no longer lints; codemod `next-lint-to-eslint-cli`; install
  `npm i -D eslint eslint-config-next`; flat config `eslint.config.mjs` spreading
  `eslint-config-next/core-web-vitals` and `eslint-config-next/typescript` with `globalIgnores`
  for `.next/**`, `out/**`, `build/**`, `next-env.d.ts`; lint `npx eslint .`; with Prettier add
  `eslint-config-prettier/flat`. `eslint-config-next` bundles `@next/eslint-plugin-next`,
  `eslint-plugin-react`, `eslint-plugin-react-hooks` (^7.1, includes React Compiler rules),
  `eslint-plugin-jsx-a11y`, `eslint-plugin-import`, `typescript-eslint`. `create-next-app` offers
  `--biome`. Latest stable: next 16.4.6, react 19.3.1.
- Route-export validation: generated types in `.next/types/validator.ts`, written by `next dev`,
  `next build` and `next typegen`; `tsc --noEmit` alone (no generated types) does not see it.
- Next.js 16 conventions: async-only `cookies()`, `headers()`, `draftMode()`, `params`,
  `searchParams`; `middleware` renamed `proxy`; `fetch` uncached by default since 15; Cache
  Components (`cacheComponents`, `"use cache"`); Turbopack default; `server-only` package.

### Repo facts (repo-research-analyst)

- New-skill touch points: SKILL.md with the canonical grok block (md5-pinned,
  `plugins/soleur/test/grok-harness-invoke.test.ts`; scaffold
  `plugins/soleur/skills/skill-creator/scripts/init_skill.py`); `plugins/soleur/docs/_data/skills.js`
  `SKILL_CATEGORIES` "Development"; Cursor mirror via `bun plugins/soleur/scripts/sync-cursor-name-map.ts`
  (`cursor-name-map.test.ts`); counts via `bash scripts/sync-readme-counts.sh` (root `README.md`,
  `plugins/soleur/README.md`, CI `--check`); `plugins/soleur/README.md` Development table row;
  optional `knowledge-base/project/components/skills.md`.
- Description budget (`components.test.ts` `SKILL_DESCRIPTION_WORD_BUDGET` = 2490; total 2469;
  headroom 21). Convention: raise the cap by the new description's word count so headroom stays 21
  (`compound-promote-create-dry-render.test.ts` needs `cap - total >= 20`).
- **Byte ceilings** (`plugins/soleur/test/skill-body-budget.json`, merge-base anchored by
  `scripts/lint-skill-body-budget.py`, lefthook pre-commit + CI): plan 120000 (now 119989,
  headroom 11 B), work 359189 (now 359153, 36 B), review 475921 (now 475033, 888 B). Raising a
  ceiling cannot happen in the same diff. So the wiring text must live in a reference file, and
  the plan/work/review SKILL.md edits must be byte-neutral or near it.
- `review.workflow.js`: a dimension without `agentType` spawns the default agent with
  `reviewPrompt(dim)` built from its `lens`; its findings go through skeptic verification. The
  workflow has no filesystem access, so the classify agent computes the trigger by running the
  detector. Tests reading the workflow: `review-tier-parity.test.ts` (agent seats vs
  `SEAT_REGISTRY` — untouched by a lens-only dim), `fix-round-seats.test.sh`,
  `workflow-model-pins.test.ts` (no new `model:` key), `test-pyramid-fixtures.test.sh`.
  `review/workflows/README.md` lists conditional dims in prose.
- Tests: `plugins/soleur/skills/*/test/*.test.sh` is auto-registered by `scripts/test-all.sh`.
- Existing Next.js guidance to link, not restate: `cq-nextjs-route-files-http-only-exports`
  (AGENTS.rules.md), `soleur:frontend-anti-slop`, `soleur:constraint-scaffold`,
  `soleur:frontend-design`.

### Institutional learnings applied

- `implementation-patterns/2026-02-22-new-skill-creation-lifecycle.md` — the multi-file
  registration list above.
- `2026-04-21-skill-description-budget-at-cap-requires-plan-time-surgery.md` — measured headroom
  (21) recorded; a ~16-word description and a matching cap raise.
- `2026-10-08-a-review-guard-that-cannot-be-spawned-on-its-own-target-class-fails-open.md` — the
  new trigger must reach every surface: schema `required`, schema description, classify prompt,
  `conditionalDimensions`, and the SKILL.md block.
- `2026-07-22-a-drift-guard-pr-fails-open-in-the-guard-not-the-guarded-code.md`,
  `2026-07-01-existence-grep-must-not-be-head-truncated.md` — the detector test asserts exact
  `key=value` lines, never a bare token, and includes negative fixtures.
- `best-practices/2026-10-24-gate-detection-substrate-map-before-glob-and-notice-unmerged-pin.md`
  — pins cite verified SHAs fetched with `gh api ...?ref=<sha>`.
- `build-errors/2026-06-18-usesearchparams-on-static-route-needs-suspense-and-next-build-gate.md`
  — feeds a review-checklist item.

### Research decisions

- 1.5 Community Discovery: Next.js/React is not in the Step 1 signature table and TypeScript is
  excluded as covered → no uncovered stack → skipped per the reference's skip condition.
- 1.5b Functional Overlap: ran. Overlaps found: the Vercel upstream skills themselves and several
  third-party repackagings (licences mixed or unclear). Nothing installed (unattended run). The
  Soleur value is the routing into plan/work/review plus an own-words review checklist.
- 1.6 External research: framework-docs-researcher ran (lint/format and Next.js 16 conventions);
  upstream skill and licence facts were fetched directly with `gh api`. best-practices-researcher
  not spawned: the upstream skills ARE the best-practice sources and were read at pinned SHAs.

## Decision: vendor, wrap or reference each upstream source

| Upstream | Licence as published (verified 2026-11-26) | Decision | Why |
|---|---|---|---|
| `vercel-labs/agent-skills` `skills/react-best-practices` @ `5a37a63` | README says "MIT"; SKILL.md frontmatter `license: MIT`; **no LICENSE file and no copyright line in the repo** | **Reference + write own text** | The common brief allows copying only with licence + copyright line + source URL kept. With no copyright line there is no notice to keep, so the licence is not *clearly* satisfiable; Soleur writes its own short guidance and links the pinned source. 70 rules is also more than an agent needs inline; the review checklist keeps the high-impact ones. |
| `vercel-labs/agent-skills` `skills/composition-patterns` @ `5a37a63` | Same as above | **Reference + write own text** | Same reason. Five rules; Soleur states them in its own words in one short section. |
| `vercel-labs/agent-skills` `skills/web-design-guidelines` @ `5a37a63` (bundles `vercel-labs/web-interface-guidelines` `command.md` @ `434b7f9`) | Skill dir: no licence field; bundled guidelines repo: MIT, `Copyright (c) 2025 Vercel Labs` | **Reference + write own text** | Copying would be allowed for the guidelines file, but Soleur already has `soleur:frontend-design`, `soleur:frontend-anti-slop` and `soleur:ux-audit` for UI quality. Only the handful of accessibility basics that belong in a code review are restated in own words; the full list is linked at the pinned commit. Avoids a second vendored copy that must be re-synced. |
| `vercel/next.js` `skills/*` (canary @ `cf73f8c`): `next-dev-loop`, `next-bundle-optimizer`, `next-cache-components-adoption`, `next-cache-components-optimizer`, `next-partial-prefetching-adoption`, `next-partial-prefetching-optimizer` | MIT, `Copyright (c) 2025 Vercel, Inc.` | **Reference (point to install command)** | Copying is allowed, but these are version-coupled workflow skills (Next.js 16.3+, `/_next/mcp`, `instant()` tests) that change with each release. Next.js's own guide says framework knowledge should come from the version-matched bundled docs, and the skills are installed per project with `npx skills add vercel/next.js --skill <name>`. Vendoring would pin a stale copy. Soleur names when each one applies. |
| Next.js managed `AGENTS.md` block (`next dev`, 16.3+; `agentRules` option) | Generated in the user's project | **Defer to it** | It points agents at `node_modules/next/dist/docs/` for the installed version. Soleur's skill defers to those docs for API facts, never edits the managed block, and only adds process guidance (plan items, review checklist, lint defaults, verification). The detector reports whether the block and the bundled docs are present. |

Wrap is rejected for all upstream skills: Soleur cannot assume they are installed in a user's
project, and a wrapper that fails when the dependency is absent adds a failure mode for no gain.

## Design

> **Superseded in part.** The two review revision sections below ("Review design-pass revisions"
> and "Review panel revisions") change the detector's output (no `next_agent_rules=`), the bullet
> grammar (bare `- soleur:<name>`; section omitted on no match), the trigger plumbing
> (`nextjsReactOutput` decided in code) and the relevance list. Where this section, the SpecFlow
> rows, User-Brand Impact or Test Scenarios disagree with them, the revision sections win.

### Detector

`plugins/soleur/skills/nextjs-react/scripts/detect-nextjs-react.sh [project-dir]` (bash, no
network, no package manager, no jq). Prints four `key=value` lines (five with `--changed-files`) on stdout and exits 0;
exits 1 on bad usage or a missing directory (one stderr line).

- `stack=nextjs` when any candidate directory (the root, depth 1, depth 2; `node_modules` and dot
  directories pruned) has a `package.json` declaring a `"next"` key with a string value, or a
  `next.config.{js,mjs,ts,mts}` file (the set Next.js loads).
- `stack=react` when no Next.js app is found but a `package.json` declares a `"react"` key.
- `stack=none` otherwise.
- `app_dirs=` the matching directories relative to the project dir (`.` for the root),
  space-separated, sorted.
- `next_agent_rules=present` when an `AGENTS.md` in the root or a Next.js app directory carries
  `<!-- BEGIN:nextjs-agent-rules -->` or the legacy `<!-- NEXT-AGENTS-MD-START -->`.
- `next_bundled_docs=present` when `node_modules/next/dist/docs` exists in the root or an app dir.

**Review-trigger mode (advisor consult, applied).** `--changed-files <file>|-` adds a fifth line,
`review_trigger=true|false`: true when `stack` is `nextjs` or `react` AND some changed path is a
source file (`.js .jsx .ts .tsx .mjs .cjs .mts .cts .css .scss`), a `package.json` or a
`next.config.*` inside one of `app_dirs` (`.` = anywhere; `apps/web-old/x` is not inside
`apps/web`). The review classify agent and the review SKILL.md block both run this mode and
transcribe the line, so the predicate lives in one tested place instead of in model judgement or
two prose copies. `stack=react` fires it too (the checklist skips the Next.js items).

Depth 2 covers the usual monorepo layouts (`apps/web`, `packages/site`). Known limits, documented
in the skill: deeper layouts (pass the app directory as the argument), and a `"next"`/`"react"`
key outside dependency blocks (e.g. a script named `next`) is read as a dependency. The grep is
anchored on the quoted key followed by `:` and a quoted value, so `"react-dom"`, `"next-auth"` and
`"@next/font"` do not match.

### Wiring: one hand-off contract shared with the sibling stack skills (CTO ruling)

`plan`, `work` and `review` are byte-capped (`skill-body-budget.json`, merge-base anchored): plan
has 11 bytes of headroom, work 36, review 888, and a ceiling cannot be raised in the same diff.
The TypeScript/Node branch (`fix2-typescript-node-skill-reviewer`, plan read 2026-11-26) is
adding the same kind of wiring to the same lines. The CTO domain assessment ruled (risk 1-2):
adopt ONE hand-off contract so the two branches merge by taking one copy of each pointer line,
and put stack-specific detection only where bytes are not capped. Adopted contract (the
sibling's, re-read at its commit `d607812a9` after its v2 plan review cut its shared
`stack-detect.sh` selector in favour of a signature table):

- `plan-community-discovery.md` (read at plan §1.5, not byte-capped) gets a **Built-in stack
  skills** step, placed FIRST, written as a detector-agnostic table (skill | detect command | match)
  so each stack branch merges as a one-row add. It runs each row's detector, loads every matching
  skill, applies its planning section, and writes a `## Stack Skills` section into the plan: the
  heading plus one `- soleur:<name>` bullet per skill (this row appends its key facts on the same
  line in parentheses: `- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web)`).
  The file's closing "skip this phase entirely" condition is scoped to Steps 1-4 (agent-finder),
  because a pure Next.js repo has no uncovered stack and would otherwise skip the new step.
- `plan/SKILL.md` §1.5: rewrite the pointer sentence (net zero or fewer bytes) so the built-in
  stack-skills step always runs; only agent-finder is skipped when no uncovered stack exists.
- `work/SKILL.md` Phase 1 step 1: the bullet "Review any references or links provided in the plan"
  gains `; load its ## Stack Skills` (the sibling's committed clause) — byte-identical to the sibling's planned clause, so
  the two branches make the same change to that line.
- Detection lives in this skill's own detector: the signature row for `soleur:nextjs-react` is the
  detector command (a Glob row cannot compute `app_dirs`, the workspace-tooling drop or the
  React Native/examples exclusions). On merge, the coordinator keeps one copy of the step and both
  rows (PR-body merge note).

| Surface | Change | Byte delta target |
|---|---|---|
| `plan/SKILL.md` §1.5 | Pointer sentence rewrite (stack-skills step always runs). | <= 0 |
| `plan/references/plan-community-discovery.md` | New "Built-in stack skills" step (Step 0) + `## Stack Skills` format; skip condition scoped to Steps 1-4. | not capped |
| `work/SKILL.md` Phase 1 step 1 | Clause loading the plan's `## Stack Skills`. | <= +26 |
| `review/SKILL.md` Conditional Agents | One unnumbered block: run the detector; when it matches AND a changed file sits under an `app_dirs` entry (or is a `next.config.*`), spawn one reviewer with the checklist. | <= +450 |
| `review/workflows/review.workflow.js` | Trigger `nextjsReact` in `CLASSIFY_SCHEMA` (`required` + description) and the classify prompt (the classify agent runs the detector's `--changed-files` mode on the diff's file list and transcribes `review_trigger=`); dimension `nextjs-react` (lens only, default agent, lens names the checklist path); one line in `conditionalDimensions()`. | not capped |
| `review/workflows/README.md` | Add the conditional dim to the prose list. | not capped |

The trigger is scoped to changed files under `app_dirs` (CTO risk 3): this repository has a
Next.js app at `apps/web-platform`, and a repo-wide match would put the Next.js seat on every
plugin-only TypeScript diff. The review dimension has no `agentType`, so `review-tier-parity.test.ts`
and `fix-round-seats.sh` `SEAT_REGISTRY` are unaffected, it gets no fix-round re-check (accepted:
advisory seat), and it adds no `model:` key (`workflow-model-pins.test.ts`). Prose paths use
`${CLAUDE_PLUGIN_ROOT}/skills/nextjs-react/...` so they resolve in user projects (CTO risk 5).

### Skill content

`SKILL.md` (Soleur's own words): detect; precedence (installed Next.js docs and the managed
`AGENTS.md` block first); "When planning"; "When implementing" (boundaries, data fetching, bundle,
rendering, composition, accessibility basics); one line pointing to `soleur:ai-elements` for AI
chat or agent screens; `## Formatter and linter defaults` (points to `soleur:typescript-node`'s
section and states only the Next.js/React additions: `eslint-config-next` flat config, the
`next lint` removal, Prettier interop, the commands); when to install the upstream Next.js
workflow skills. References: `review-checklist.md` (severity-tagged checks), `upstream-sources.md`
(each upstream source, licence as published, decision and reason, pinned commit, URL).

## Files to Create

- `plugins/soleur/skills/nextjs-react/SKILL.md`
- `plugins/soleur/skills/nextjs-react/references/review-checklist.md`
- `plugins/soleur/skills/nextjs-react/references/upstream-sources.md`
- `plugins/soleur/skills/nextjs-react/scripts/detect-nextjs-react.sh`
- `plugins/soleur/skills/nextjs-react/test/detect-nextjs-react.test.sh`
- `plugins/soleur/cursor/skills/soleur-nextjs-react/SKILL.md` (generated by `sync-cursor-name-map.ts`)

## Files to Edit

- `plugins/soleur/skills/plan/SKILL.md` (§1.5 pointer sentence, byte-neutral)
- `plugins/soleur/skills/plan/references/plan-community-discovery.md` (Built-in stack skills step)
- `plugins/soleur/skills/work/SKILL.md` (Phase 1 step 1 clause, <= 26 bytes)
- `plugins/soleur/skills/review/SKILL.md` (Conditional Agents block)
- `plugins/soleur/skills/review/workflows/review.workflow.js` (trigger + dimension)
- `plugins/soleur/skills/review/workflows/README.md` (conditional dims prose)
- `plugins/soleur/docs/_data/skills.js` (`SKILL_CATEGORIES`: Development)
- `plugins/soleur/README.md` (Development table row; Skills count via `sync-readme-counts.sh`)
- `README.md` (skills count via `sync-readme-counts.sh`)
- `plugins/soleur/test/components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET` + the new description's measured word count, headroom stays 21)
- `knowledge-base/project/components/skills.md` (Development Style row)
- `knowledge-base/engineering/architecture/diagrams/model.c4` and `model.likec4.json` (skills 108 -> 109, three occurrences)
- `plugins/soleur/agents/engineering/research/best-practices-researcher.md` (skill mapping: replace the dead `TypeScript/React → react-best-practices` row with `Next.js/React → nextjs-react`; the sibling replaces the same row with its TypeScript row — merge keeps both)

## Implementation Phases

1. **RED: detector test.** Write `test/detect-nextjs-react.test.sh` against synthesized fixtures
   built in a temp dir (see Test Scenarios). Run it: it fails (script absent).
2. **GREEN: detector.** Write `scripts/detect-nextjs-react.sh`; the suite passes. Run the
   mutation rows in the Guard Contract on a sandbox copy and confirm each reddens.
3. **Skill.** Scaffold with `init_skill.py` (grok block), write `SKILL.md`, `review-checklist.md`,
   `upstream-sources.md`. Commit early: items 9 and 10 consume the names.
4. **Registration.** `skills.js`, plugin README row, `sync-readme-counts.sh`,
   `sync-cursor-name-map.ts`, budget raise in `components.test.ts`, `components/skills.md`.
5. **Wiring.** plan §1.5 + `plan-community-discovery.md` Built-in stack skills step; work Phase 1
   clause; review block; `review.workflow.js` trigger + dimension + README. Measure byte deltas
   with `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`.
6. **Verify.** Detector suite, `bun test plugins/soleur/test/components.test.ts`,
   `grok-harness-invoke.test.ts`, `cursor-name-map.test.ts`, `review-tier-parity.test.ts`,
   `workflow-model-pins.test.ts`, `fix-round-seats.test.sh`, markdownlint on new/changed md, then
   the affected gate `bash scripts/test-all.sh` (never `--full`).

## Non-Goals

- Vendoring any upstream rule text (see the decision table).
- A dedicated Next.js reviewer agent file (lens-only dimension instead).
- Detection deeper than two directory levels.
- Raising `plan`/`work`/`review` byte ceilings (separate reviewed PR per the ratchet; not needed).
- A shared stack selector script (the sibling cut its own); a `plugins/soleur/NOTICE` entry (CLO:
  not required; DHH/simplicity: ceremony — the record lives in `upstream-sources.md`).

## Advisor consult and SpecFlow (applied)

**Advisor consult (Phase 4.5, `fable` tier, curated payload):** (1) write the Built-in stack skills
step once as a detector-agnostic table placed first, and scope the file's closing skip condition to
the agent-finder steps — applied (Wiring). Stacking on the sibling's contract commit is not possible
(nothing committed there yet; this item may not wait on it per the brief) — recorded as a merge
note instead. (2) Move the review-trigger predicate into the detector so the classify agent only
transcribes — applied (`--changed-files`, `review_trigger=`).

**SpecFlow (soleur:product:spec-flow-analyzer) dispositions:**

| # | Gap | Disposition |
|---|---|---|
| P1-1 | Workflow cannot find the detector outside the Soleur repo | Classify prompt names the repo path and the installed-plugin fallback; an unreachable detector sets the trigger false and says "nextjs-react detection unavailable" in the rationale. The prose review path uses `${CLAUDE_PLUGIN_ROOT}`. |
| P1-2 | Trigger was model-judged | The detector computes it; the classify agent transcribes `review_trigger=`. A JS mirror is not possible (the workflow has no file access to compute `app_dirs`). |
| P1-3 | "Under app_dirs" undefined; `apps/web` vs `apps/web-admin` | Defined in the detector (source/config extensions incl. `.mdx`; `dir/` prefix); tests for README-only and prefix-collision diffs. |
| P2-4 | No `## Stack Skills` (work without a plan) | Step always writes the section (`- none` when nothing matches). Work without a plan relies on the skill description (model-invocable) — Non-Goal. |
| P2-5 | Detector lines clash across skills | One bullet line per skill: `- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web)`. |
| P2-6 | Soleur repo: every plan would load Next.js guidance | Step: when the feature clearly touches no `app_dirs` path, write the bullet with `(detected, not in scope)` and do not apply the planning section. |
| P2-7 | React app beside a Next.js app gets no seat | `app_dirs` lists Next.js and React app dirs; test added. |
| P2-8 | App 3+ levels deep is a silent miss | Documented limit + pass the app dir; `git ls-files` scan is a Non-Goal (keeps the detector simple and git-independent). |
| P2-9 | Root `overrides`/`resolutions` naming `next` | `.` dropped when a nested Next.js app exists and the root has no `next.config.*`; test added. |
| P2-10 | React Native / Expo get web advice | `react-native` or `expo` → not a web React app; tests added. The review block passes `stack` to the reviewer. |
| P2-11 | Non-zero exit / missing `stack=` line | Treated as "unknown": print it, load nothing, never read it as `none`. |
| P3-12 | `examples/`, `fixtures/`, `templates/` false positives | Pruned; test added. |
| P3-13 | Observability vs Design disagreed on where `stack=` is recorded | Both say `## Stack Skills`. |
| P3-14 | Nothing acts on `next_agent_rules` | Skill precedence section: when absent on 16.3+, `next dev` will add it; commit it. |
| P3-15 | Dangling `soleur:typescript-node` / `soleur:ai-elements` if merged first | Formatter section already carries the full Biome and ESLint commands inline; merge note asks for dependency order. |
| P3-16 | Reviewer agent type unnamed | Prose block names a general-purpose agent and the checklist's full path. |
| P3-17 | deepen-plan dropping `## Stack Skills` | Non-Goal (deepen-plan preserves sections; no gate added). |

## Open Code-Review Overlap

1 open scope-out touches these files: #4133 (schema parity test for the `## Observability` block,
names `plugins/soleur/skills/plan/SKILL.md`). **Acknowledge:** different concern (an Observability
schema parity test); this plan only rewrites one pointer sentence in §1.5 of that file. Checked
via `gh api -X GET repos/jikig-ai/soleur/issues -f labels=code-review` (96 open) because
`gh issue list` returned 401 through the proxy.

## User-Brand Impact

- **If this lands broken, the user experiences:** a Next.js founder's `soleur:plan`/`soleur:work`
  run either skips the framework guidance (detector false negative: same as today) or loads it in
  a non-Next project (false positive: an irrelevant checklist and one extra review seat). Worst
  case is wrong advice that contradicts the installed Next.js version; the precedence rule (the
  project's bundled docs win) bounds that.
- **If this leaks, the user's data is exposed via:** nothing new. The detector reads
  `package.json`, `next.config.*` names and `AGENTS.md` markers locally and prints four lines; no
  network, no credentials, no file contents leave the machine.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** guidance-only tooling with a read-only local detector;
  no credentials, data, payments or user-owned resources are touched, so no single-user incident
  is reachable.

## Observability

```yaml
liveness_signal:
  what: presence of the "- soleur:nextjs-react" bullet in the plan's ## Stack Skills section (plan/work), and the detector stdout the review classify agent copies into nextjsReactOutput (workflow) or the review_trigger= line the prose review prints
  cadence: per plan/work/review run in a project
  alert_target: the running agent session (no paging; developer tooling, not a service)
  configured_in: plugins/soleur/skills/plan/references/plan-community-discovery.md (Built-in stack skills step)
error_reporting:
  destination: stderr of the detector, surfaced by the calling skill per plan-community-discovery.md ("report its stderr line and continue")
  fail_loud: "detect-nextjs-react: not a directory: <path>" with exit 1
failure_modes:
  - mode: detector false negative on a Next.js app deeper than two levels
    detection: the plan's Research Insights shows stack=none for a repo the author knows is Next.js; the skill documents passing the app dir explicitly
    alert_route: the operator reading the plan; no runtime component
  - mode: detector exits non-zero (missing dir, bad usage)
    detection: stderr line and exit 1, asserted by the detector test suite
    alert_route: calling skill prints the line and continues without the stack skill
logs:
  where: the agent session transcript
  retention: session lifetime
discoverability_test:
  command: bash plugins/soleur/skills/nextjs-react/scripts/detect-nextjs-react.sh .
  expected_output: "stack=nextjs"
```

This repository itself carries a Next.js app at `apps/web-platform`, so the detector run from the
repo root prints `stack=nextjs` and `app_dirs=apps/web-platform`.

## Guard Contract

### Guard 1 — Next.js/React stack detector

**Property.** (Trigger) with `--changed-files`, `review_trigger=true` iff `stack` is not `none`
and a changed source/style/`package.json`/`next.config.*` path sits inside an `app_dirs` entry.
(Stack) The detector prints `stack=nextjs` if and only if some directory at depth 0-2 under
the project dir (outside `node_modules` and dot directories) declares `next` in a `package.json`
or holds a `next.config.{js,mjs,ts,mts}`; otherwise `stack=react` iff such a directory declares
`react`; otherwise `stack=none`.

**Assembly.** One chokepoint: the candidate-directory enumeration feeding two predicates
(`declares_dep`, `has_next_config`) inside `detect-nextjs-react.sh`. Every consumer (plan Step 0,
work Phase 1, review SKILL.md block, review.workflow.js classify prompt) reads the same `stack=`
line from the same script; none re-implements detection.

**Mutation matrix:**

| # | Mutation (applied to a sandbox copy) | Expected |
|---|---|---|
| 1 | `declares_dep` always returns 1 | RED (Next fixture by package.json reports none) |
| 2 | `has_next_config` checks only `.js` | RED (`next.config.mts`-only fixture reports none) |
| 3 | Enumeration stops at the root (`-maxdepth 0` / root only) | RED (`apps/web` monorepo fixture reports none) |
| 4 | Enumeration stops after the first matching directory | RED (two-app fixture: `app_dirs` lists one dir) |
| 5 | Prune of `node_modules` removed | RED (fixture with `node_modules/next/package.json` only reports nextjs) |
| 6 | Key regex loosened to `next` (unquoted / unanchored) | RED (`next-auth`/`@next/font`-only fixture reports nextjs) |
| 7 | Next.js precedence inverted (react checked first) | RED (fixture with both keys reports react) |
| 8 | The final `printf 'stack=%s'` hardcoded to `nextjs` | RED (non-Next fixtures) |
| 9 | `in_app_dir` drops the trailing `/` (prefix match) | RED (`apps/web-old/page.tsx` triggers against `apps/web`) |
| 10 | `.tsx` removed from the review extension list | RED (root-app page change no longer triggers) |
| 11 | `is_web_react` ignores `react-native`/`expo` | RED (React Native / Expo fixtures report react) |
| 12 | Prune of `examples` removed | RED (`examples/with-next` fixture reports nextjs) |
| 13 | Workspace-tooling drop removes `.` even when the root has `app/` | RED (root app with `app/` beside `apps/docs` loses `.`) |
| 14 | `tr -d` newline flattening removed from `declares_dep` | RED (value-on-next-line fixture reports none) |

**Harness rows.** (a) The verdict is `FAIL == 0 AND PASS == EXPECTED_CASES`; deleting the
`FAIL` check alone, or a case, must still red (measured in work). (b) Must-PASS non-canonical inputs:
a Next.js app with no `next.config.*`, `"next"` under `devDependencies` with spacing before the
colon, and a value on the line after its key.

**Anchor.** Assertions compare the detector's full stdout line by line (`stack=…`, `app_dirs=…`),
not a substring; nothing in the diff stores a hash or count the guard compares against.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Research Vercel's published skills" [issue] | Research Insights › Upstream facts; `references/upstream-sources.md` | mapped |
| 2 | "Note that Next.js 16.3+ generates its own agent rules through `next dev`." [issue] | SKILL.md precedence section; detector keys `next_agent_rules`, `next_bundled_docs` | mapped |
| 3 | "Decide whether to vendor, wrap or reference them, record why, and add the result." [issue] | Decision table; `upstream-sources.md`; the skill | mapped |
| 4 | "Copy text only where the licence clearly allows it, and keep the notice." [issue] | Decision table (no text copied); `upstream-sources.md` | mapped |
| 5 | "A Next.js project gets the guidance during plan and work, and review uses it." [issue] | Wiring table; Built-in stack skills step; review block + workflow dimension | mapped |
| 6 | "It must include a section headed exactly `## Formatter and linter defaults`" [brief] | SKILL.md section | mapped |
| 7 | "Add one line pointing to `soleur:ai-elements` (built in parallel by item 10) for AI chat or agent screens." [brief] | SKILL.md line | mapped |
| 8 | "with a deterministic test (e.g. detection on a fixture Next.js package.json selects the skill; a non-Next project does not)." [brief] | `test/detect-nextjs-react.test.sh` | mapped |
| 9 | "Update component counts/docs the repo requires when adding a skill." [brief] | Registration phase | mapped |
| 10 | "decide how Soleur's guidance coexists with them (e.g. defer to generated rules when present)" [brief] | SKILL.md precedence section | mapped |
| 11 | "keep edits to review SKILL.md small and in a clearly headed block" [brief] | Review block (~400 B, one heading) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `nextjs-react/SKILL.md` | asks 2, 3, 6, 7, 10 | asked |
| `references/review-checklist.md` | ask 5 ("review uses it") | asked |
| `references/upstream-sources.md` | asks 1, 3, 4 | asked |
| `scripts/detect-nextjs-react.sh` | ask 5; brief "add a minimal detection, e.g. `next` in package.json dependencies or next.config.*" | asked |
| `test/detect-nextjs-react.test.sh` | ask 8 | asked |
| `plan-community-discovery.md` Built-in stack skills step | — | inferred — justification: plan/work byte ceilings (11/36 B, merge-base anchored) leave no room for inline wiring; this reference is read at §1.5 and is not capped |
| `best-practices-researcher.md` mapping row | — | inferred — justification: the existing row points at a skill that does not exist (`react-best-practices`); the researcher would otherwise never route Next.js/React topics to this skill |
| plan/work/review SKILL.md pointer edits | ask 5 | asked |
| `review.workflow.js` trigger + dimension | ask 5; brief "a review step/agent prompt that applies the skill" | asked |
| `review/workflows/README.md` | — | inferred — justification: the README lists conditional dims; leaving it stale contradicts the code |
| `cursor/skills/soleur-nextjs-react/SKILL.md` | — | inferred — justification: `cursor-name-map.test.ts` fails without the generated mirror |
| `components.test.ts` budget raise | ask 9 | asked |
| `skills.js`, READMEs, `components/skills.md` | ask 9 | asked |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `README.md`, `knowledge-base`
- Planned files: 20 | Estimated changed lines: ~750 (counts derived at the last rebase from `sync-readme-counts.sh`, `c4-count-parity.test.sh` and `components.test.ts`, never hand-written)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Plan Review (consolidated, headless)

Panel: soleur:engineering:review:dhh-rails-reviewer, soleur:engineering:review:kieran-rails-reviewer,
soleur:engineering:review:code-simplicity-reviewer, and the named devex seat soleur:engineering:cto
(the only named-panel lens the content activates: tooling files, no UI surface, no product/market
language). Threshold `none`, so no architecture-strategist/spec-flow escalation (SpecFlow already
ran at Phase 3). Phase 6.5 sharp-edges pass also folded in here.

**Mechanical (auto-applied):**

- Suite verdict is `FAIL == 0 AND PASS == EXPECTED_CASES` (Kieran 1, sharp-edges 4).
- Workspace-tooling root drop generalised: a root naming `next` OR `react` beside a nested app is
  dropped unless it looks like an app (`next.config.*`, `index.html`, `app/`, `pages/`, `src/`);
  a real root app without a config is kept (Kieran 2, simplicity hidden-assumption 1). Tests added.
- Trigger also covers `tsconfig*.json` and lint configs inside an app; stdin (`-`) case tested
  (Kieran 3, 10). Mutation rows 9-14 added to the Guard Contract.
- Unreachable or failing detector in review = unknown → run the seat (fail open toward the
  advisory seat), never read as "no Next.js" (Kieran 4). The trigger has no `MECHANICAL_SURFACE_RE`
  path arm: `app_dirs` needs filesystem access the workflow lacks, and a repo-specific arm would be
  wrong for user projects — recorded as an exemption beside `bashOnly`.
- AC5 uses the wrapped syntax check (`new Function`) and a committed bun test that extracts and
  runs `conditionalDimensions` from the workflow source (Kieran 5, sharp-edges 1).
- One `## Stack Skills` format: `- soleur:nextjs-react (stack=…; app_dirs=…)`; an out-of-scope
  detection is written as a plain line `Detected, not in scope: soleur:nextjs-react (…)`, not a
  `- soleur:` bullet, so work does not load it (Kieran 6). "(detected, not in scope)" is the
  planner's judgement and is labelled as such (simplicity).
- Work clause byte-identical to the sibling's: `; load its ## Stack Skills` (Kieran 7). Review block
  kept to one short paragraph; joint headroom re-measured after the coordinator's merges.
- ACs carry grep targets; the verbatim-overlap check is an AC; mutation and overlap evidence goes to
  `knowledge-base/project/specs/fix2-nextjs-react-skill/verification.md`, which ship folds into the
  PR body (Kieran 8, sharp-edges 6-7).
- Usage errors exit 1 per the constitution (Kieran 10); `${CLAUDE_PLUGIN_ROOT}` in SKILL.md bash
  blocks follows the existing exception (33 skills, substituted by the loader).
- Checklist prose matches the detector predicate (simplicity); text drift fixed (four vs five lines,
  `.mdx`, Engineering note) (Kieran 9, CTO 5).
- Formatter section: pointer to `soleur:typescript-node` plus only the Next.js additions, with the
  three role commands listed so item 9's gate can read them without the sibling (CTO 4,
  sharp-edges 12, DHH 7 — resolved toward the pointer form with a minimal command table).
- Managed `AGENTS.md` block: do not tell users to commit it; leave it in place (CTO 3).
- No NOTICE entry (DHH 8; CLO: not required).

**Taste / User-Challenge (persisted to `specs/fix2-nextjs-react-skill/decision-challenges.md`,
headless):**

- DHH 2 (User-Challenge): drop this branch's plan/work wiring and rely on the sibling. Not applied:
  the issue's done-when requires plan and work to load the guidance on this branch; the wiring is
  made byte-identical to the sibling's instead.
- DHH 3 / simplicity (Taste): drop `--changed-files`. Not applied: the advisor and SpecFlow want the
  predicate deterministic and tested.
- DHH 4 / simplicity (Taste): drop `next_agent_rules`/`next_bundled_docs`. Not applied: they answer
  the brief's "defer to generated rules when present" deterministically.
- DHH 5 / simplicity (Taste): drop the React Native/Expo exclusion. Not applied: prevents web-only
  review advice on native apps; 5 lines, tested.
- DHH 6 (Taste): drop the Guard Contract matrix. Not applied: plan Phase 2.12 requires it.
- CTO 3 (Taste): add `next_version=` and tag checklist items `[16+]`. Partly applied: version-bound
  items carry their version in the text (Next.js 15+, 16); no new detector key.
- CTO 6 (Taste): pin Next.js facts to the `v16.4.6` tag instead of a canary SHA. Not applied: the
  skills and agent-rules docs live on canary; the record carries `checked 2026-11-26`.

## Review design-pass revisions (applied before the full panel)

- Adopted the sibling branch's committed contract byte-for-byte where it touches capped files:
  plan/SKILL.md §1.5 heading and pointer, and the work clause `; load its ## Stack Skills`;
  `plan-community-discovery.md` now uses the sibling's "Built-in stack skills" structure with this
  branch's `soleur:nextjs-react` row (bullets are bare `- soleur:<name>`; the section is omitted when
  nothing matches; an unknown detection counts as a match). (architecture-strategist)
- `next_agent_rules=` removed: after the "do not tell users to commit the block" change nothing
  consumed it. (code-simplicity-reviewer, new evidence against the earlier taste ruling)
- The review trigger decision moved into workflow code: `nextjsReactLine` (copied detector line) +
  `nextjsReactTrigger()`; a missing/failed detector falls back to a source-extension check instead of
  running the seat on every review in a non-JS project. (architecture-strategist)
- Prose restatements of the trigger predicate replaced by a pointer to the script header.
  (code-simplicity-reviewer)
- Rejected: "Step 1.5 runs before the plan file exists" — Phase 0.7 writes the skeleton first, so
  the `## Stack Skills` section has a file to land in.

## Review panel revisions (full panel, 7 seats + scan receipt)

Fixed inline:

- Review prose: the detector runs on every review (no model-judged "if the project is Next.js"
  gate), on the repo root, with the changed-files path inlined (`$REVIEW_TMP` does not survive a
  new shell); the Task gets the `stack=` and `app_dirs=` lines. (structural P1, agent-native P2)
- `plan/SKILL.md` §1.5 reads `plan-community-discovery.md` through `${CLAUDE_PLUGIN_ROOT}` so Step 0
  is reachable from an installed plugin; Step 0 passes the repo root, says `<plugin-root>` must be
  absolute, and separates exit 127 (wrong path) from exit 1 (unknown). (structural P1, security P3)
- Workflow: the classify agent copies the detector's WHOLE stdout (`nextjsReactOutput`); code parses
  it (first occurrence of each key), honours a verdict only next to its `stack=` line, ignores a
  `false` on a PR-number target (the detector read the local tree), runs the seat on
  `detector-error`, falls back to the file predicate on `detector-missing`, and appends the
  detector's `stack=`/`app_dirs=` (charset-filtered) to the lens. (structural P2, security P2,
  git-history P2, code-quality P2, agent-native P2/P3)
- Detector: relevance list adds lockfiles, `.env*`, `jsconfig.json`, `vercel.json`, `.sass`, `.less`;
  changed paths tolerate CR and git quoting; candidate dirs are NUL-split and names with whitespace
  or control characters are skipped (a newline name could point the scan outside the project);
  `declares_dep` no longer pipes into `grep -q`. (structural P2, security P3, test-design P2,
  code-quality P3)
- Licence: the ESLint snippet is "adapted from"; the full MIT text ships in
  `references/nextjs-license.txt`; `plugins/soleur/NOTICE` lists it. (security P2 — the CLO ruling
  covered paraphrase, not this snippet)
- Unpinned remote code: the `next-lint-to-eslint-cli` codemod is pinned to the installed `next`
  version; the `@canary` `agents-md` form (the only one the docs give) and `npx skills add` carry
  an operator-visibility instruction. (security P2)
- Facts: P1/P2 split for un-awaited request APIs (16 fails, 15 warns), version tags (Next.js
  15.5 `typegen`, Biome 2 domains, `eslint-config-next` 16 compiler rules), the react-hooks flat
  config name, the managed block's agent-detection condition and app-dir location, "docs win" scoped
  to API-shape facts and never cancelling a security finding. (code-quality P3, security P3)
- Fallbacks for unmerged siblings (`soleur:typescript-node`, `soleur:ai-elements`); monorepo type
  check per `app_dirs` entry; description describes content; checklist drops a Soleur-only rule
  cite; templates keep `## Stack Skills`; Step 0 example uses `- soleur:<name>`. (agent-native,
  pattern P3s)
- Tests: detector suite 38 → 68 cases (every surviving D-mutant from the test-design seat now has a
  killing row); dimension suite rewritten to run the shipped wiring span, pin one binding site per
  extracted name, assert the lens entry's exact key set, derive the fallback list from the shipped
  regex, and pin first-occurrence parsing. Suite registered in the shard tables; mode 100755.
- ADR-267 addendum records the lens-only seat's fix-round exception. (git-history P2)

Fix round (inline, LIGHT MODE; agent-native and security re-checks):

- Codemod pin is the target release (15.5+), a plain `x.y.z`; `@canary agents-md` and
  `npx skills add` need explicit operator approval and are skipped unattended.
- Workflow parse is strict: exactly four detector lines, each value from its vocabulary, app dirs
  allowlisted; anything else is unknown (runs the seat). A diff that edits the detector cannot shed
  its own seat. Lens names how to find the plugin root; classify prompt fills the real range/PR.
- Detector scans only `[A-Za-z0-9._@-]` directory names under `LC_ALL=C` (closes U+2028 forgery and
  shell metacharacters), refuses a symlinked `package.json`, reads at most 1 MiB.
- Checklist and Step 0 say what "unknown" means; typegen runs only in Next.js app dirs.

Accepted, not changed (with reason):

- A copied `review_trigger=false` (next to `stack=`) sheds the seat on a branch review, an
  exception to ADR-267's "a model report can only add a surface": the detector IS the mechanical
  predicate, and an extension override would run the seat on every non-Next TypeScript diff
  (including this repo's plugin code). Recorded in the workflow comment and README. (git-history P2)
- `soleur:work` does not run the detector itself when a plan has no `## Stack Skills`: the work
  clause is byte-identical to the sibling branch and capped; plans written before this change
  get the skill on their next `soleur:plan`. (structural P2)
- Detector reach limits stay documented, not widened: apps deeper than two levels, name-based
  prunes at any depth (`apps/templates`), symlinked app dirs, hoisted `next` with no app-level
  declaration, key-anywhere matching in `package.json`. Each is in the script header. (structural P3)
- Every plan in this repo now lists `soleur:nextjs-react` (it has `apps/web-platform`); the skill
  scopes itself to the reported `app_dirs`. This reverses SpecFlow P2-6 deliberately. (code-quality P3)

## Acceptance Criteria

- [ ] AC1 `plugins/soleur/skills/nextjs-react/SKILL.md` passes `components.test.ts` and
      `grok-harness-invoke.test.ts`; `grep -c '^## Formatter and linter defaults$'` = 1 and
      `grep -c 'soleur:ai-elements'` >= 1 on it.
- [ ] AC2 `bash plugins/soleur/skills/nextjs-react/test/detect-nextjs-react.test.sh` prints
      `68 passed, 0 failed (68/68 cases ran)`; every Guard Contract mutation row, applied to a
      sandbox copy, makes it exit non-zero (results in `specs/fix2-nextjs-react-skill/verification.md`).
- [ ] AC3 From this repo root the detector prints `stack=nextjs` and `app_dirs=apps/web-platform`.
- [ ] AC4 Wiring greps: `plan-community-discovery.md` contains `detect-nextjs-react.sh` and
      `## Stack Skills`; `plan/SKILL.md` §1.5 line contains `stack skills`; `work/SKILL.md` contains
      `load its ## Stack Skills`; `review/SKILL.md` contains `review-checklist.md` and
      `--changed-files`; `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"`
      exits 0.
- [ ] AC5 `review.workflow.js`: wrapped syntax check passes; the committed bun test shows
      `conditionalDimensions({ nextjsReact: true })` includes `nextjs-react`, `conditionalDimensions({})`
      does not, `nextjsReactTrigger()` honours the detector line with an extension fallback,
      `nextjsReactLine` is in the classify schema `required` list, and the `nextjs-react` lens
      names `review-checklist.md`.
- [ ] AC6 These pass: `review-tier-parity.test.ts`, `workflow-model-pins.test.ts`,
      `fix-round-seats.test.sh`, `review-scan-gate.test.sh`, `cto-interface-selector.test.sh`,
      `harness-model-map.test.ts`, `saturation-fallback.test.ts`, `plan-scope-check.test.ts`,
      `plan-review-named-panel.test.ts`, `cursor-name-map.test.ts`, `c4-count-parity.test.sh`;
      `bash scripts/sync-readme-counts.sh --check` and `bash scripts/lint-orphan-test-suites.sh` pass.
- [ ] AC7 A verbatim-overlap check of `plugins/soleur/skills/nextjs-react/**` against the upstream
      files at the pinned commits finds no shared run of 8+ words except the ESLint config snippet
      copied from the Next.js docs under MIT with its notice beside it (result in `verification.md`).
- [ ] AC8 `bash scripts/test-all.sh` (affected gate) passes, or every failure is shown pre-existing
      on `main`.

## Domain Review

**Domains relevant:** Engineering, Legal, Marketing

### Engineering

**Status:** reviewed
**Assessment:** (soleur:engineering:cto) HIGH: three sibling branches were defining the stack-skill
registry three ways, and the plan/work byte headroom (11/36 B) cannot absorb two branches' pointer
edits. Ruled: adopt one hand-off contract (the TypeScript/Node branch's `## Stack Skills` section and
Built-in stack skills step), keep stack-specific detection in uncapped files, write identical
pointer intent so the merge keeps one copy. MEDIUM: scope the review trigger to changed files under
`app_dirs` (this repo's `apps/web-platform` would otherwise trigger on every plugin TS diff);
the trigger is model-judged by the classify agent (superseded: the detector now computes
`review_trigger=` and the classify agent transcribes it — advisor consult); use
`${CLAUDE_PLUGIN_ROOT}` paths in prose; the lens must name the checklist path. LOW: two styles of
stack review seat (agent file vs lens-only) — state it in the workflow README. All applied in the
Wiring section. Optional ADR suggested for the shared registry contract — see Architecture note
below.

### Legal

**Status:** reviewed
**Assessment:** (soleur:legal:clo) No blocking issue. Own-words paraphrase of short technical
practices plus pinned links is sound (ideas are not protected); avoid copying the upstream
structure (category order, impact tags, code examples). `agent-skills` is "licence declared, not
filed". No NOTICE entry is legally required; for consistency with the NOTICE header (which lists
projects whose ideas informed Soleur) add one ideas-only entry for `vercel-labs/agent-skills`.
Add a non-affiliation/trademark line to `upstream-sources.md`. Before PR-ready, run a verbatim
overlap check of `nextjs-react/**` against the upstream files at the pinned commits
(`hr-third-party-content-grep-on-undertaking`) and record the result in the PR body. All adopted.

### Marketing

**Status:** reviewed
**Assessment:** (soleur:marketing:cmo) Developer tooling, almost no marketing surface: a one-line
changelog entry leading with the outcome, general wording about the gap (no external project
named), no "official/endorsed" wording, docs listing via `skills.js` (update the hand-kept
"Development (N)" comment). References to `soleur:typescript-node` and `soleur:ai-elements`
resolve only once their branches merge: merge in dependency order (recorded as a merge note). No
blog/X post; announce together with the other stack skills.

### GDPR gate (Phase 2.7)

Invoked because trigger (d) fires (a plugin update ships the skill). Result: no planned path matches
the canonical regulated-data regex; no schema, PII field, vendor, SDK or cross-border transfer; no
findings on the five v1 checks. Advisory only.

### Product/UX Gate

Not run: no file in Files to Create/Edit matches the UI-surface glob superset
(`brainstorm/references/ui-surface-terms.md`), and the change adds no user-facing page or flow.

### Architecture note (Phase 2.10)

The hand-off contract (`## Stack Skills` section, Built-in stack skills step) is introduced by the
TypeScript/Node branch, which owns the shared selector; this branch adds one stack to it. No ADR is
written here to avoid a second, competing ADR for the same contract; the PR body asks the
coordinator to keep the single ADR (if any) on the owning branch. C4: no element, actor or external
system changes (plugin content and a local read-only script, inside the already-modelled Skills
container; no new actor, vendor or data store). One derived count moves: the Skills container
description says "108 workflow skills" in `model.c4` and twice in `model.likec4.json`; the same
same-length swap to 109 is an in-scope task, verified by `plugins/soleur/test/c4-count-parity.test.sh`.

## Test Scenarios

All `unit` layer (shell, synthesized fixtures in a temp dir; no network).

- Given a root `package.json` with `"dependencies": { "next": "16.4.6", "react": "19.3.1" }`,
  when the detector runs, then stdout is `stack=nextjs` / `app_dirs=.`.
- Given only `next.config.mts` (no package.json), then `stack=nextjs`.
- Given `apps/web/package.json` declaring `next` (root has none), then `stack=nextjs`,
  `app_dirs=apps/web`.
- Given `apps/a` and `apps/b` both Next.js, then `app_dirs=apps/a apps/b`.
- Given a Vite app declaring only `react`, then `stack=react`.
- Given a Node service declaring `express` only, then `stack=none`, `app_dirs=` (empty).
- Given `"next-auth"` and `"@next/font"` keys only, then `stack=none`.
- Given `node_modules/next/package.json` only, then `stack=none`.
- Given `a/b/c/package.json` declaring `next` (depth 3), then `stack=none` (documented limit).
- Given a Next.js root with `AGENTS.md` containing `<!-- BEGIN:nextjs-agent-rules -->`, then
  `next_agent_rules=present`; with the legacy marker also `present`; without, `absent`.
- Given `node_modules/next/dist/docs/` in the app dir, then `next_bundled_docs=present`.
- Given React Native or Expo, then stack=none; given root overrides naming next beside apps/web, then app_dirs=apps/web; given examples/with-next only, then none.
- Given --changed-files: a page in a root app triggers; README-only does not; apps/web-old is not inside apps/web; a React app beside a Next.js app triggers; a non-Next project never triggers.
- Given a non-existent directory, then exit 1 and a `not a directory` stderr line; given two
  arguments, exit 1 and a usage line.
- Run from this repo root: `stack=nextjs` (QA smoke, integration layer).
