---
title: "feat: TypeScript / Node.js language skill and reviewer"
type: feat
date: 2026-11-26
slug: feat-typescript-node-skill-and-reviewer
branch: fix2-typescript-node-skill-reviewer
issue: ISSUE_PENDING
closes: ISSUE_PENDING
priority: p2
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# feat: TypeScript / Node.js language skill and reviewer

## Overview

Soleur ships language guidance only for Ruby (three Ruby/Rails skills and two Rails reviewers). A
TypeScript / Node.js project therefore gets no language guidance while planning or implementing, and
the review command spawns no language-specific reviewer for TypeScript changes. This plan adds a
`typescript-node` skill (style, module layout, strictness settings, documentation, and a default
formatter and linter chosen on evidence), a `typescript-reviewer` review agent that checks changes
against it, deterministic selection of that reviewer by the review command for TypeScript diffs, and
a way for plan and work to load the skill in TypeScript projects.

Issue: `Closes #ISSUE_PENDING (item 5)` (body: scratchpad `issues/5.md`; filed by the coordinator).

[Updated 2026-11-26] v2 after plan review: the separate `stack-detect.sh` selector and its
`skills`/`toolchain` modes are cut. Reviewer selection uses a `TS_RE` path arm in the existing
path→seat map `fix-round-seats.sh` (ADR-267's "single committed path→seat map"); project detection
and the "existing tooling wins" rule are prose.

## Problem Statement / Motivation

- `plugins/soleur/skills/` holds `dhh-rails-style`, `andrew-kane-gem-writer`, `dspy-ruby` and no
  TypeScript or Node.js skill.
- `plugins/soleur/agents/engineering/review/` has `kieran-rails-reviewer` and `dhh-rails-reviewer`
  (`stack: rails`) and no TypeScript reviewer.
- `review/SKILL.md` §Conditional Agents gates only the Rails pair; a TypeScript diff gets the generic
  panel only.
- `best-practices-researcher` maps "TypeScript/React → `react-best-practices`", a skill that does not
  exist in this repo, and `plan/references/plan-community-discovery.md` says TypeScript is "already
  covered by built-in agents" — false today.

## Proposed Solution

1. **Skill** `plugins/soleur/skills/typescript-node/SKILL.md` (single file): code style, module
   layout (ESM, `type`, `exports`, `imports`), tsconfig strictness flags with a reason for each, docs
   (README, ADR, TSDoc), a review checklist, and `## Formatter and linter defaults` (exact heading;
   the contract items 8 and 9 read) with commands keyed by toolchain under the fixed role labels
   `install`, `config files`, `format-check`, `format-write`, `lint`, `typecheck`, `ci`.
2. **Reviewer** `plugins/soleur/agents/engineering/review/typescript-reviewer.md`
   (`soleur:engineering:review:typescript-reviewer`, `stack: typescript`, `model: inherit`) that reads
   the skill and reviews the diff against it, P1/P2/P3 findings.
3. **Deterministic selection** in `plugins/soleur/skills/review/scripts/fix-round-seats.sh`:
   `TS_RE='(\.(ts|tsx|mts|cts)$|(^|/)tsconfig(\.[^/]+)?\.json$)'` arm that adds `typescript-reviewer`
   **without** setting `area=1` (so `.ts` files keep the `code-quality-analyst` floor), plus the
   seat in `SEAT_REGISTRY` and `typescript) echo typescript-reviewer` in `dim_to_leaf`. Test rows in
   the existing `plugins/soleur/skills/review/test/fix-round-seats.test.sh`: TypeScript diff →
   selected; Ruby diff → not; JS-only → not; tsx/mts/cts/d.ts/tsconfig.build.json → selected;
   `src/a.ts` still emits `code-quality-analyst`; `--finding-seats typescript` →
   `typescript-reviewer`.
4. **Review wiring** (small, clearly headed blocks):
   - `review/SKILL.md` — conditional block **14** `**If the diff touches TypeScript**`: run
     `fix-round-seats.sh --files "$(cat "$REVIEW_TMP/review-changed.txt")"`; spawn the reviewer when
     the output has a `typescript-reviewer` line, or when the changed-file list is unavailable (the
     classification helper failed — same fail-toward-more-review rule as the class gate).
   - `review/workflows/review.workflow.js` — `typescript` dimension, `hasTypeScript` in
     `MECHANICAL_SURFACE_RE` (same literal as `TS_RE`, JS-escaped), `conditionalDimensions` arm.
   - `review/workflows/README.md` — list the new conditional dimension.
   - `review/references/risk-tier-and-fix-rounds.md` — add `typescript` to the trigger-gated list.
   - `plugins/soleur/test/review-tier-parity.test.ts` — `expect(wf("hasTypeScript")).toBe(shellVar("TS_RE"))`
     plus a must-match / must-not-match row like the `hasTests` one.
5. **Plan/work loading** (minimal mechanism, recorded in Decisions):
   - `plan/references/plan-community-discovery.md`: a first, always-run **Built-in stack skills**
     step with a signature table (TypeScript: a `tsconfig*.json` anywhere outside `node_modules`, or a
     `"typescript":` key in a `package.json`) → read `soleur:typescript-node`, apply it, and list it
     in the plan under `## Stack Skills` (one `- soleur:<name>` bullet per skill). The community
     step's skip wording is scoped to the community steps only.
   - `plan/SKILL.md` §1.5 line reworded (net fewer bytes) so its "skip" clause cannot skip the
     always-run step.
   - `work/SKILL.md` Phase 1 step 1 bullet "Review any references or links provided in the plan"
     gains `; load any listed skills` (≤26 bytes; 36 spare).
   - `best-practices-researcher.md`: replace the dead `TypeScript/React → react-best-practices` row
     with `TypeScript/Node.js → typescript-node`.
6. **Registries/docs** (inventory below): `skills.js`, cursor/grok/opencode mirrors,
   `agents.manifest.json`, `EXPECTED_SOLEUR_AGENT_COUNT`, `model.c4` counts + `model.likec4.json`,
   READMEs, skill-description budget cap.

## Technical Considerations

- **Byte ceilings** (measured 2026-11-26, `wc -c` vs `plugins/soleur/test/skill-body-budget.json`):
  plan 119989/120000, work 359153/359189, deepen-plan 79934/80000, review 475033/475921. This item:
  plan net ≤ 0, work ≤ +26, deepen-plan 0, review ≤ +450. Sibling items 9/10 also edit review and
  work; the coordinator merges and re-measures.
- **Skill description budget:** measured total 2469/2490; the cap rises by the new description's
  exact word count so headroom stays 21 (compound-promote's 20-word dry-render offer).
- **Fix-round cost:** with a path arm, a fix round touching TypeScript re-spawns the TypeScript
  reviewer — the same accepted cost as `test-design-reviewer`'s `TEST_RE` arm.
- **No runtime surface:** plugin markdown + one regex in an existing POSIX script.

## Research Insights

**Premise Validation.** No GitHub issue is cited (issue pending; text in scratchpad `issues/5.md`).
Cited paths verified on this branch (base `1ae2e00ca`). ADR grep (`biome|eslint|stack skill|typescript`)
hit ADR-021/276/290/291, none deciding this mechanism; the sharp-edges pass found ADR-267 (decision 3:
`fix-round-seats.sh` is the single path→seat map), which v2 follows instead of adding a second map.
Collision pre-check and code-review overlap: `gh issue list` returned `401 Bad credentials`
(BLOCKED, token); sibling items 6–10 edit `review`/`plan`/`work`; the coordinator merges.

**Property List.**

- P1 A TypeScript/Node.js project's planner and implementer get one curated guidance skill: style,
  module layout, strictness flags with reasons, docs, and a default formatter+linter with its reason.
- P2 The review command spawns a TypeScript reviewer when a diff changes TypeScript sources or a
  tsconfig, and not otherwise.
- P3 P2 is decided by code and shown by a deterministic test (TypeScript diff → selected; Ruby diff →
  not selected).
- P4 Plan and work load the skill in a TypeScript project without the operator naming it.
- P5 Inventory surfaces (counts, docs site, harness mirrors, budgets, parity tests) stay consistent.

**Cut List.**

- `stack-detect.sh` (reviewers mode) → P2/P3 → covered by a `TS_RE` arm in `fix-round-seats.sh`, the
  existing path→seat map with the parity test already wired (ADR-267).
- `stack-detect.sh skills` mode → P4 → covered by a signature row in `plan-community-discovery.md`'s
  existing file-signature approach (Glob), read at plan Phase 1.5.
- `stack-detect.sh toolchain` mode → no ask → a prose rule table in the skill ("nearest config wins;
  keep ESLint/Prettier; never add Biome next to ESLint").
- Work fallback to a detection script → no script left; the skill's description lets the model invoke
  it when a plan has no `## Stack Skills`.
- `references/tsconfig-and-modules.md` → P1 is met by one SKILL.md.
- A classify-agent `hasTypeScript` schema field → `mechanicalSurfaces()` already ORs path predicates.

**External research (fetched 2026-11-26):**

- TypeScript 7.0.2 is `typescript@latest` (Go port) and still installs `tsc` (probed: `npx tsc
  --version` → `Version 7.0.2`); default `types: []`. typescript-eslint 8.74 peer range is
  `typescript <6.1` (to re-probe in work with `npm view`).
- Node 26 Active LTS; type stripping on by default and stable; no enums/namespaces/parameter
  properties; `import type` and file extensions required; tsconfig `paths` ignored → `#imports`.
- Probed (scratch dir, TS 7.0.2, Node 24.22): a strict `nodenext` + `noEmit` +
  `allowImportingTsExtensions` + `erasableSyntaxOnly` + `verbatimModuleSyntax` tsconfig type-checks a
  `#lib/*.ts` import and `node src/index.ts` runs; `rewriteRelativeImportExtensions` rejects a
  non-relative `#…​.ts` import (TS2877), so it is not in the type-stripping profile;
  `noUncheckedIndexedAccess` and `erasableSyntaxOnly` fire as expected.
- Next.js 16 removed `next lint`; upgrade guide: "use Biome or ESLint directly"; `create-next-app`
  offers ESLint / Biome / None.
- Biome 2.6.9 (MIT OR Apache-2.0), probed: `format .` exits 1 when unformatted, 0 after
  `format --write .`; `lint .` exits 1 on errors, 0 on warnings only; `--error-on-warnings` fails
  on warnings; `ci .` read-only and exits 0 with warn-level typed rules; `init` writes
  `"rules": {"preset": "recommended"}`; `noFloatingPromises`, `noMisusedPromises` are nursery
  (types domain, default severity info) and are configured as `warn`.
- ESLint 10 (flat only), Prettier 3.10, oxlint 1.95 / oxfmt 0.80 (pre-1.0).
- Licences: @tsconfig/bases MIT; Google TS style guide CC-BY 3.0; tsdoc.org prose unverified → all
  wording is original, sources linked.
- Functional overlap: an MIT `typescript-reviewer` and several TS skills exist in community
  collections; none combines ESM/exports layout, strict tsconfig, TSDoc and a formatter default.
  Nothing installed or copied.

**Repo inventory (repo-research-analyst):**

| Surface | How |
|---|---|
| cursor shims (skill + agent) | `bun plugins/soleur/scripts/sync-cursor-name-map.ts` |
| `agents.manifest.json`, `.grok/agents/…typescript-reviewer.md` | `bun plugins/soleur/scripts/sync-grok-agent-compat.ts` |
| `opencode/agents/engineering/review/typescript-reviewer.md` | `bun plugins/soleur/scripts/sync-opencode-adapter.ts` |
| root README counts, plugin README Components table | `bash scripts/sync-readme-counts.sh`; plugin README rows by hand |
| `plugins/soleur/lib/agent-registry.ts` `EXPECTED_SOLEUR_AGENT_COUNT` 69→70 | hand |
| `model.c4` "108 workflow skills"→109, "69 domain agents"→70; `model.likec4.json` | hand + `bash scripts/regenerate-c4-model.sh` |
| `docs/_data/skills.js` `"typescript-node": "Development"` | hand |
| `grok-harness-invoke` block, byte-identical to plan's (md5 `f212ba05…`) | hand |
| agent body's first prose paragraph has no `soleur:`; originality < 50% Jaccard | hand |

**SpecFlow (Phase 3) dispositions:** (1) plan §1.5 skip clause → line reworded, step marked
always-run; (2) selector cannot answer → block spawns the reviewer when the change list is
unavailable; (3) `dim_to_leaf` typescript arm + test row → added; (4) non-git detection → prose uses
Glob, no git dependency; (5)/(6) parity → one regex, pinned by the parity test with the existing JS
unescape; (7) work fallback → cut (description invocation), pinned `## Stack Skills` format kept;
(8) user-repo paths → review block uses `${CLAUDE_PLUGIN_ROOT}`; the reference file calls no script;
n2 JS-only Node → not selected; n3 mixed Rails+TS → both groups run.

**Plan review (DHH, Kieran, code-simplicity, CTO named panel) — applied:** cut `stack-detect.sh`
and its three modes, Guards 2–3, the reference file and the work fallback (DHH + simplicity +
sharp-edges converged; correctness findings on the cut modes dissolve). Kept: no `area=1` on the
TS arm, with a floor test row (simplicity). CTO ruling on Decision 1 recorded below with its
amendments (nearest config per package, package.json scripts first, ESLint-only vs ESLint+Prettier,
one TypeScript version on the ESLint path, package-manager runner, `tsc -b`). Kieran: conditional
block numbered 14 (the "9-14" range already covers it); fix-round fallback spawn documented as
"unavailable list → spawn". Kieran P3 #8 (no test requires every `MECHANICAL_SURFACE_RE` key to be
pinned) is pre-existing and out of scope; recorded in Non-Goals.

**Institutional learnings:**

- `knowledge-base/project/learnings/2026-02-22-skill-count-propagation-locations.md` — grep the old
  count; five+ files.
- `knowledge-base/project/learnings/integration-issues/adding-new-agent-domain-checklist.md` — skills
  need manual `skills.js` registration.
- `knowledge-base/project/learnings/2026-10-15-lint-wiring-issue-premises-were-half-shipped-and-misscoped.md`
  — check byte ceilings and existing gates at plan time.
- `knowledge-base/project/learnings/2026-04-21-skill-description-budget-at-cap-requires-plan-time-surgery.md`
  — measure description headroom.

## Decisions

1. **Default formatter + linter: Biome** (exact-pinned) + `tsc --noEmit` for types. Why: one tool and
   one config for format, lint and import sorting; no `typescript` dependency, so it works with
   TypeScript 7 today while typescript-eslint needs TypeScript < 6.1; Next.js 16 points to Biome or
   ESLint and Biome's Next/React domains switch on from dependencies. Cost: partial, nursery typed
   rules — set to `warn`; enforced promise safety is the ESLint path. **Ruled by CTO agent
   (2026-11-26): upheld**, amended: decide per package (nearest config wins); a matching
   `package.json` script runs before the skill's command; ESLint-only projects add Prettier, never
   Biome; the ESLint path keeps one TypeScript version typescript-eslint supports; run commands
   through the lockfile's package manager; `tsc -b --noEmit` with project references.
2. **Reviewer selection lives in `fix-round-seats.sh`** (ADR-267's single path→seat map); no new
   script.
3. **TypeScript diff predicate** `(\.(ts|tsx|mts|cts)$|(^|/)tsconfig(\.[^/]+)?\.json$)` — includes
   `.d.ts` and `tsconfig.build.json`; excludes `.js/.mjs/.cjs`. No `node_modules/` exclusion (diffs
   carry vendored files rarely; a second predicate would need its own parity pin).
4. **Rails gating unchanged.**
5. **Plan writes `## Stack Skills`; work loads skills listed in the plan** (+≤26 bytes).

## User-Brand Impact

- **If this lands broken, the user experiences:** a TypeScript project's review panel omits the
  TypeScript reviewer (or spawns it on a Ruby-only diff), or plan/work give formatter commands that
  fail in the user's repo.
- **If this leaks, the user's data / workflow / money is exposed via:** no new exposure vector — the
  map reads only a path list; the skill and agent are static guidance.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** guidance and reviewer selection only; no credentials, data,
  payments or user-owned resources are touched, and a wrong default is caught by the user's own CI.

## Observability

```yaml
liveness_signal:
  what: fix-round-seats.sh prints typescript-reviewer for a TypeScript path list
  cadence: per review invocation
  alert_target: the review announcement line listing spawned seats
  configured_in: plugins/soleur/skills/review/scripts/fix-round-seats.sh; plugins/soleur/skills/review/SKILL.md conditional block 14
error_reporting:
  destination: stderr of fix-round-seats.sh (usage errors exit 2) in the session transcript
  fail_loud: true
failure_modes:
  - mode: workflow regex drifts from TS_RE
    detection: plugins/soleur/test/review-tier-parity.test.ts hasTypeScript row
    alert_route: required CI test context
  - mode: TS paths stop selecting the reviewer, or Ruby paths start selecting it
    detection: plugins/soleur/skills/review/test/fix-round-seats.test.sh TypeScript rows
    alert_route: required CI test context
logs:
  where: session transcript
  retention: per session
discoverability_test:
  command: bash plugins/soleur/skills/review/scripts/fix-round-seats.sh --files src/index.ts
  expected_output: "typescript-reviewer"
```

## Guard Contract

### Guard 1 — TypeScript reviewer selection

**Property.** The review panel includes `typescript-reviewer` iff the diff's path list contains a
TypeScript source or tsconfig file, or the path list is unavailable (fail toward more review).

**Assembly.** One predicate, `TS_RE` in `fix-round-seats.sh`, reached by: (a) review SKILL.md block
14 (prose path); (b) fix rounds (same script); (c) `review.workflow.js` via
`MECHANICAL_SURFACE_RE.hasTypeScript`, pinned to `TS_RE` by `review-tier-parity.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change `TS_RE` so `.tsx` no longer matches | RED (tsx row) |
| 2 | Delete the `add typescript-reviewer` call (arm present, adds nothing) | RED (TS-diff selected row) |
| 3 | List `a.rb` then `b.ts` and stop the loop after the first path | RED (mixed-diff row) |
| 4 | Widen `TS_RE` to also match `\.rb$` | RED (Ruby-only not-selected row) |
| 5 | Edit only the workflow `hasTypeScript` regex | RED (parity row) |
| 6 | Set `area=1` in the TS arm | RED (`src/a.ts` still emits `code-quality-analyst` row) |
| 7 | Drop the `typescript)` arm from `dim_to_leaf` | RED (`--finding-seats typescript` row) |

**Harness rows.** Suite edit: make the TS assertion compare against the script's own output →
the Ruby row and TS row cannot both pass. Must-PASS non-canonical inputs: comma list, CRLF, quoted
path, `tsconfig.build.json`, `types/x.d.ts`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "a skill covering code style, module layout, strictness settings, docs (README, ADR, inline), and the default formatter and linter for the stack, with the reason for the choice" [issue] | Proposed Solution 1; Decision 1 | mapped |
| 2 | "a matching review agent that reviews TypeScript changes against it" [issue] | Proposed Solution 2 | mapped |
| 3 | "`review` selects the reviewer for TypeScript changes" [issue] | Proposed Solution 3–4 | mapped |
| 4 | "a test shows it selected for a TypeScript diff and not for a Ruby one" [issue] | fix-round-seats.test.sh rows | mapped |
| 5 | "Make plan and work load the skill for TypeScript projects" [brief] | Proposed Solution 5 | mapped |
| 6 | "Update any component counts/docs the repo requires" [brief] | Proposed Solution 6 | mapped |
| 7 | "commit the skill and reviewer files early" [brief] | Implementation Phase 1 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| typescript-node skill | "skill `plugins/soleur/skills/typescript-node/SKILL.md`" | asked |
| typescript-reviewer agent | "reviewer agent `plugins/soleur/agents/engineering/review/typescript-reviewer.md`" | asked |
| `TS_RE` arm + test rows | "a deterministic test shows it selected for a TypeScript diff and not for a Ruby one" | asked |
| workflow / parity / reference / workflows README edits | — | inferred — justification: the workflow port mirrors SKILL.md §Conditional Agents and the parity test requires every dimension in `SEAT_REGISTRY` |
| plan-community-discovery step + plan line + work clause + researcher mapping | "Make plan and work load the skill for TypeScript projects" | asked |
| description-budget cap bump | "Update any component counts/docs the repo requires" | asked |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur/skills/`, `plugins/soleur/agents/`, `plugins/soleur/lib/` (+ generated mirrors, READMEs, C4)
- Planned files: ~20 | Estimated changed lines: ~550
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Files to Create

- `plugins/soleur/skills/typescript-node/SKILL.md`
- `plugins/soleur/agents/engineering/review/typescript-reviewer.md`
- generated: cursor skill + agent shims, `.grok/agents/soleur-engineering-review-typescript-reviewer.md`,
  `plugins/soleur/opencode/agents/engineering/review/typescript-reviewer.md`

## Files to Edit

- `plugins/soleur/skills/review/SKILL.md` (block 14, ≤450 bytes)
- `plugins/soleur/skills/review/scripts/fix-round-seats.sh`
- `plugins/soleur/skills/review/test/fix-round-seats.test.sh`
- `plugins/soleur/skills/review/workflows/review.workflow.js`
- `plugins/soleur/skills/review/workflows/README.md`
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`
- `plugins/soleur/test/review-tier-parity.test.ts`
- `plugins/soleur/skills/plan/references/plan-community-discovery.md`
- `plugins/soleur/skills/plan/SKILL.md` (§1.5 line, net ≤ 0 bytes)
- `plugins/soleur/skills/work/SKILL.md` (≤ +26 bytes)
- `plugins/soleur/agents/engineering/research/best-practices-researcher.md`
- `plugins/soleur/docs/_data/skills.js`
- `plugins/soleur/test/components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET`)
- `plugins/soleur/lib/agent-registry.ts` (`EXPECTED_SOLEUR_AGENT_COUNT` 70)
- `plugins/soleur/.claude-plugin/agents.manifest.json` (generated)
- `knowledge-base/engineering/architecture/diagrams/model.c4` (+ regenerated `model.likec4.json`)
- `README.md`, `plugins/soleur/README.md` (+ `plugin.json` if it carries counts)

## Non-Goals

- Moving Rails reviewer gating into the path map.
- A test requiring every `MECHANICAL_SURFACE_RE` key to have a pinned source (pre-existing gap).
- A machine-readable toolchain detector for the formatter gate (item 9 owns its gate).
- Extending `work/SKILL.md`'s reviewer example list (no byte headroom).

## Open Code-Review Overlap

BLOCKED (token): `gh issue list --label code-review --state open --json number,title,body` returned
`401 Bad credentials` on 2026-11-26; the overlap could not be computed (not "None").

## Implementation Phases

1. **Skill + reviewer first commit** (items 8/9 depend on names and the formatter section).
2. **RED:** add the TypeScript rows to `fix-round-seats.test.sh` and the parity row → fail.
3. **GREEN:** `TS_RE` arm, registry, `dim_to_leaf`; workflow dimension; review SKILL.md block 14;
   reference + workflows README.
4. **Plan/work loading:** discovery reference step, plan line, work clause, researcher mapping.
5. **Registries:** skills.js, mirrors, agent count, C4, READMEs, budget cap.
6. **Verify:** the touched suites, then the affected gate (`gate-or-skip.sh`); mutation rows 1–7
   run once by hand, results recorded in `knowledge-base/project/specs/fix2-typescript-node-skill-reviewer/`.

## Acceptance Criteria

- [x] AC1 `plugins/soleur/skills/typescript-node/SKILL.md` exists with sections for code style,
  module layout, strictness settings (each flag with a reason), docs (README, ADR, TSDoc), and
  exactly one line `## Formatter and linter defaults` that names tools, reason, install command,
  config files, and the `format-check`, `format-write`, `lint` commands
  (`grep -c '^## Formatter and linter defaults$' plugins/soleur/skills/typescript-node/SKILL.md` = 1).
- [x] AC2 `plugins/soleur/agents/engineering/review/typescript-reviewer.md` has `name:
  typescript-reviewer`, `model: inherit`, `stack: typescript`, a routing description with a
  disambiguation sentence, and a body that loads the skill.
- [x] AC3 `bash plugins/soleur/skills/review/scripts/fix-round-seats.sh --files src/a.ts` prints a
  `typescript-reviewer` line; `--files app/models/user.rb` prints none; both exit 0.
- [x] AC4 `bash plugins/soleur/skills/review/test/fix-round-seats.test.sh` passes with the TypeScript
  rows; each Guard 1 mutation drives a row RED (recorded in the spec dir).
- [x] AC5 `review/SKILL.md` carries block 14 `**If the diff touches TypeScript**` and stays under its
  ceiling.
- [x] AC6 `bun test plugins/soleur/test/review-tier-parity.test.ts` passes with the `hasTypeScript`
  rows; the workflow pushes `typescript` when `hasTypeScript` holds.
- [x] AC7 `plan-community-discovery.md` has the always-run stack-skills step; plan §1.5 line no
  longer skips it; work's Phase 1 bullet loads listed skills; `best-practices-researcher.md` maps
  TypeScript/Node.js → `typescript-node`; plan/work/deepen-plan under their ceilings.
- [x] AC8 `bun test plugins/soleur/test/components.test.ts` and the agent-registry, cursor, grok,
  opencode, docs-agents, harness-parity suites pass; `bash plugins/soleur/test/c4-count-parity.test.sh`
  passes; README counts match.
- [ ] AC9 Affected gate green (`bash plugins/soleur/scripts/gate-or-skip.sh`). NOT MET in this sandbox: rc 1; the branch-caused failure was fixed, the remaining 28 fail identically on `origin/main` here (tasks.md 4.3). CI is the backstop.

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** Plugin content and review orchestration inside the engineering domain; CTO ruled on
the formatter default (above). No product, marketing, legal, finance, sales, operations or support
implications; no UI surface in Files to Create/Edit.

## Test Scenarios

- `src/a.ts` → `typescript-reviewer`; `.tsx`, `.mts`, `.cts`, `types/x.d.ts`, `tsconfig.json`,
  `apps/web/tsconfig.build.json` → selected.
- `app/models/user.rb`, `Gemfile` → not selected; `src/a.js` → not selected.
- `a.rb,b.ts` (comma) and CRLF/quoted forms → selected.
- `src/a.ts` → still emits `code-quality-analyst` (floor unchanged).
- `--finding-seats typescript` and `--finding-seats soleur:engineering:review:typescript-reviewer`
  → `typescript-reviewer`.
- Parity: workflow `hasTypeScript` literal equals `TS_RE`; the JS regex matches
  `src/a.ts`/`tsconfig.json` and not `src/a.js`/`app/x.rb`.

## Success Metrics

A TypeScript PR reviewed with `soleur:review` lists the TypeScript reviewer in its panel; a plan for
a TypeScript project carries `## Stack Skills` with `- soleur:typescript-node`.

## Dependencies & Risks

- Sibling items edit `review`, `work`, `plan`: self-contained blocks; coordinator merges and
  re-measures byte ceilings.
- Tool facts age fast: the skill dates each fact and links its source.

## References & Research

- <https://www.typescriptlang.org/tsconfig/>
- <https://www.typescriptlang.org/docs/handbook/modules/guides/choosing-compiler-options.html>
- <https://nodejs.org/api/packages.html>
- <https://nodejs.org/api/typescript.html>
- <https://biomejs.dev/reference/cli/>
- <https://typescript-eslint.io/getting-started/typed-linting>
- <https://nextjs.org/docs/app/guides/upgrading/version-16>
- <https://google.github.io/styleguide/tsguide.html>

## Review Round (2026-11-27) — supersedes the plan text above where they differ

- The reviewer runs no project tooling (security P1: configs and committed `node_modules/.bin` are
  code from the change); it reads conventions from the base branch and CI results for item 9.
- The `dhh-rails-style` Step 0 row was dropped (no ask); Step 0 uses Glob for files and Grep for the
  `package.json` key; only Step 0 skills may appear in `## Stack Skills`, and work passes them to
  fan-out subagents (`work-subagent-fanout.md` brief line).
- Skill commands use `npx --no-install`; the Biome install adds `typescript @types/node`; the sample
  `package.json` is one coherent layout; library recipe sets `rootDir`; ESLint config sets
  `tsconfigRootDir`; the dead `soleur:nextjs-react` pointer was removed.
- `SOURCE_RE` gains `mts|cts` (review/SKILL.md, fix-round-seats.sh, workflow classify prompt).
- Review block 14 sets `REVIEW_TMP` itself and spawns on a non-zero exit or a missing/empty list.
- Tests: the parity test executes the workflow's `conditionalDimensions(mechanicalSurfaces(...))`;
  ARM 15 gained anchor negatives, RC checks, a `.ts` golden and an `.mts` row (floor 61);
  new `stack-skills-handoff.test.ts`. ADR-267 got a dated addendum.
- Byte deltas measured on the final tree: work/SKILL.md +28, plan/SKILL.md −51, review/SKILL.md
  stays under its ceiling (`lint-skill-body-budget.py --base origin/main` OK).
