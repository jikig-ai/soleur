---
title: "fix: plan review picks its engineering reviewers by the plan's stack"
date: 2026-11-26
slug: fix-plan-review-stack-gated-panel
branch: fix2-plan-review-stack-panel
issue: ISSUE_PENDING
type: bug
lane: cross-domain
brand_survival_threshold: none
---

# fix: plan review picks its engineering reviewers by the plan's stack

Closes #ISSUE_PENDING (item 8) — the issue could not be filed yet (read-only token); the coordinator
substitutes the number.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

The plan-review skill always spawns the two Rails reviewers (`soleur:engineering:review:dhh-rails-reviewer`,
`soleur:engineering:review:kieran-rails-reviewer`) plus `soleur:engineering:review:code-simplicity-reviewer`,
whatever language the plan is written for. Code review already limits the Rails reviewers to Rails
projects; plan review does not, so a Next.js + TypeScript plan received Rails critique and no
TypeScript review. This plan makes the plan-review engineering panel stack-gated:

| Plan targets | Engineering panel (before the single-user-incident additions) |
|---|---|
| a Rails app | DHH + Kieran + code-simplicity |
| TypeScript | `soleur:engineering:review:typescript-reviewer` + code-simplicity |
| both (a Rails app with TypeScript files in the change) | DHH + Kieran + typescript-reviewer + code-simplicity |
| anything else (Python, Go, docs-only, shell, plain JS) | `soleur:engineering:review:architecture-strategist` + code-simplicity (CTO ruling, see Plan Review Revisions) |

`soleur:engineering:review:typescript-reviewer` is created by the sibling branch
`fix2-typescript-node-skill-reviewer` (contract name in the parallel run). This branch merges that
branch once the agent file is committed there; until then it is written against the contract name.

## Research Reconciliation — Spec vs. Codebase

| Claim in the ask | Reality on `origin/main` | Plan response |
|---|---|---|
| "reuse review's Rails predicate" | The predicate exists only as prose — `review/SKILL.md` §Conditional Agents ("Gemfile AND config/routes.rb exist at repo root") and an LLM-judged schema field `isRailsApp` in `review/workflows/review.workflow.js` › `conditionalDimensions()`. There is no executable helper to call. | Implement the predicate once, executably, in `plugins/soleur/scripts/detect-stack.sh`; point `review/SKILL.md` at it (one line) so both skills use the same definition. |
| "if practical, share one detection helper" | No existing deterministic Rails / TypeScript detector: `plan/references/plan-community-discovery.md` lists signatures only for stacks *without* built-in agents; `plugins/soleur/scripts/affected-tests.sh` detects test runners, not languages of a change. | New shared script in `plugins/soleur/scripts/` (the shared-scripts directory skills already call via `${CLAUDE_PLUGIN_ROOT}/scripts/…`). |
| "the TypeScript reviewer" | Not on `main`; being created on `fix2-typescript-node-skill-reviewer`. | Reference the contract id; merge the sibling branch when its agent file is committed, else report NEEDS-MERGE. |

## Research Insights

**Premise Validation.** No GitHub issue is cited (the issue is pending; the issue text is the brief).
Cited paths verified on `origin/main` (HEAD `1ae2e00ca`): `plugins/soleur/skills/plan-review/SKILL.md`
(line "Have soleur:engineering:review:dhh-rails-reviewer soleur:engineering:review:kieran-rails-reviewer
soleur:engineering:review:code-simplicity-reviewer review this plan in parallel."),
`plugins/soleur/skills/plan-review/workflows/plan-review.workflow.js` (`BASELINE_PANEL = ['dhh-rails',
'kieran-rails', 'code-simplicity']`), `plugins/soleur/skills/review/SKILL.md` ("If project is a Rails
app (Gemfile AND config/routes.rb exist at repo root)"), `review.workflow.js` › `conditionalDimensions()`
(`t.isRailsApp && t.hasRubyChange`). The premise holds: plan review has no stack gate. ADR corpus
grep for the mechanism (stack detection / panel composition) found no decision covering plan review;
ADR-084 (decision classes) governs the surrounding skill and is not changed. ADR-267 (code review's
risk-tiered panel and fix-round seats) owns the TypeScript path set (`TS_RE` in
`review/scripts/fix-round-seats.sh`, "one map, two consumers"); this plan reuses that set and a parity
test pins it (added at review).
`typescript-reviewer.md` is absent on `main` (expected — sibling branch).

**Property List (Phase 0.6b).**

- P1. A plan that changes Ruby code of a Rails app gets the DHH and Kieran reviewers; no other plan does.
- P2. A plan that changes TypeScript gets the TypeScript reviewer.
- P3. Every plan gets the code-simplicity reviewer.
- P4. "Rails app" has one definition, shared with code review: `Gemfile` AND `config/routes.rb` at the app root.
- P5. When the plan's target stack differs from the repository's, the plan's own declared files decide.
- P6. The skill description and every doc that describes the panel say what actually runs.
- P7. A deterministic test shows the panel for a Rails plan and for a TypeScript plan.
- P8. The opt-in Workflow port of plan-review selects the same panel as the prose skill.

**Cut List (Phase 0.6b).**

- Parse a free-text "stack: …" declaration from the plan body → P5 → the plan's `## Files to …`
  sections already declare the stack in a machine-readable way; plan templates have no stack field.
- Detect TypeScript repos from `package.json` dependencies → P2/P5 → the change's own `.ts/.tsx`
  files decide; the repo-level fallback (`tsconfig.json` at root) is only for a plan that lists no files.
- A second, plan-review-only Rails predicate → P4 → the shared `detect-stack.sh` is the one definition.
- A language reviewer for other stacks (Python, Go, …) → out of scope; no built-in agent exists, and
  `plan` Phase 1.5 (community discovery) already offers community agents for uncovered stacks.
- (plan review, v2) A precise Markdown file-list parser — heading allowlist, one path per line, path
  normalisation, five `source` values → P2/P5 → a suffix scan of the "Files to …" sections (or the
  whole plan) gives the same answer except for over-inclusion, which costs one extra reviewer.
- (plan review, v2) A Rails ancestor walk for monorepo / newly planned Rails apps → P1/P4 → it was a
  second definition of "Rails app"; review's repo-root predicate is the one definition.

**Relevant files.**

- `plugins/soleur/skills/plan-review/SKILL.md` — prose skill (default path); frontmatter description.
- `plugins/soleur/skills/plan-review/workflows/plan-review.workflow.js` — opt-in Workflow port;
  `REVIEWERS`, `BASELINE_PANEL`, `DETECT_SCHEMA`, detect prompt, `consolidatePrompt()`, `meta`.
- `plugins/soleur/skills/plan-review/lib/named-panel.mjs` + `plugins/soleur/test/plan-review-named-panel.test.ts`
  — the lib + inlined duplicate + normalized drift-guard pattern to copy.
- `plugins/soleur/cursor/skills/soleur-plan-review/SKILL.md` — generated Cursor stub that mirrors the
  description; regenerate with `bun plugins/soleur/scripts/sync-cursor-name-map.ts` (`--check` verifies).
- `plugins/soleur/skills/plan/SKILL.md` §"Plan Review (Always Runs)" — eng-panel bullet names DHH/Kieran as always-on.
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md` — "Plan-review (DHH+Kieran+Simplicity)".
- `plugins/soleur/skills/review/SKILL.md` §Conditional Agents — the Rails predicate.
- `plugins/soleur/test/workflow-model-pins.test.ts` — pins the detect step label `detect-threshold` → `standard`; keep the label.
- `plugins/soleur/test/plan-scope-check.test.ts` — pins the code-simplicity feed sentence and lens tokens; keep them.

**Institutional learnings applied.**

- `best-practices/2026-07-04-testable-workflow-internal-logic-lib-plus-duplicate-plus-parity-guard.md` —
  the three-part pattern (importable lib, verbatim duplicate in the workflow, normalized parity guard).
- `2026-10-01-a-new-consumer-of-a-shared-format-rederives-it-and-the-copies-diverge-fail-open.md` —
  pin a shared definition in one place; here the Rails predicate.
- `2026-03-20-test-dependency-guard-pattern.md` — a bun test that spawns bash needs a dependency probe.
- `2026-07-16-a-gate-that-proves-it-cannot-fail-open-shipped-its-own-proof-unwired.md` — confirm the
  new test is picked up by the runner (`plugins/soleur/test/*.test.ts` is in the bun suite glob).
- `2026-04-19-skill-description-word-budget-tokenizer.md` — the authority is `components.test.ts`.

**Skill description budget (Phase 1.8).** Measured with the learning's Node one-liner (model-visible
skills only, ADR-236): total 2469 / `SKILL_DESCRIPTION_WORD_BUDGET` 2490 → 21 words headroom.
plan-review's description is 30 words today; the new one is shorter (see Files to Edit), so headroom grows.

**Tests that pin the touched files (repo research, must stay green).**

- `plugins/soleur/test/cto-interface-selector.test.sh` text-extracts from the workflow: the first `lens:`
  line after the `cto: {` registry entry, the "You are reviewing an IMPLEMENTATION PLAN (not code)" line,
  and the ternary / return template blocks of `reviewPrompt()`. Do not touch `reviewPrompt()`'s layout.
- `plugins/soleur/test/harness-model-map.test.ts` — the `harness-model-map` fence in the workflow; do not edit inside it.
- `plugins/soleur/test/components.test.ts` — plan-review/SKILL.md must keep its links to
  `decision-principles.md` and `technical-ruling-delegation.md`; the description budget.
- `plugins/soleur/test/devin-cloud-mode.test.ts` — the Cloud Mode block at the top of plan-review/SKILL.md stays byte-identical.
- `scripts/lint-migrated-rule-ids.sh` — sha256 of plan-review's "## Standing panel checks" body; do not edit that section.
- `plugins/soleur/test/cursor-name-map.test.ts` — runs `sync-cursor-name-map.ts --check` on the tree.

**Byte ceilings (`plugins/soleur/test/skill-body-budget.json`, enforced by `scripts/lint-skill-body-budget.py --base origin/main`).**
`plan/SKILL.md` is 119989 bytes against a 120000 ceiling (11 bytes free): the eng-panel bullet edit must
be net-negative, ideally freeing ≥ 50 bytes. `review/SKILL.md` is 475033 / 475921 (888 free): one
pointer line fits. `plan-review/SKILL.md` has no ceiling entry.

**Unmerged agent reference.** No test gates a skill or workflow reference to an agent id that does not
exist yet (`harness-parity` reports UNKNOWN-NS only for docs under `plugins/soleur/agents/`), so this
branch stays green before the sibling merges. The agent count / manifest regeneration belongs to the
sibling branch.

**Rejected reuse candidates.** `plugins/soleur/skills/launch-check/scripts/lib/safe-walk.sh` › `lc_stack`
reports `ruby` from a `Gemfile` alone (no routes check) and has no TypeScript arm;
`plugins/soleur/scripts/lib/affected-tests/js.sh` › `affected_js_detect` keys on package.json/bun
files. Neither implements review's predicate, so neither is reused.

**Functional overlap (Phase 1.5b).** Three community registries searched; nothing selects a review
panel from a plan's stack. Nothing installed.

**External research.** Skipped: strong local patterns, no security/payments/external API surface.

**Conventions.** Shell scripts in `plugins/soleur/scripts/` are `#!/usr/bin/env bash` + `set -euo pipefail`;
skills invoke them as `bash "${CLAUDE_PLUGIN_ROOT}/scripts/<name>.sh"`. Bun tests live in
`plugins/soleur/test/*.test.ts`. Fixtures are synthesized in temp dirs (`cq-test-fixtures-synthesized-only`).

**Design-time corpus check (advisor + spec-flow follow-up).** A prototype of the section parser (awk,
fence-aware, any "Files to …" heading level 2–6) was run over all 2,874 committed plans
(`knowledge-base/project/plans/**`): 2,187 yield ≥ 1 path, 5 have a Files section with no path, 682 have
no "Files to …" heading. The headings those 682 use instead, by frequency: "Files changed" (31),
"Changes" (12), "Affected files" (17), "Files modified" (17), "File changes" (4), bare "Files" (4) —
the parser accepts the file-list spellings among these (see Design). The check script lives in the
session scratchpad only; no committed fixture is derived from real plans.

## Plan Review Revisions (v2)

Panel: DHH, Kieran, code-simplicity (eng baseline; threshold `none`) + `soleur:engineering:cto`
(devex; the plan edits tooling), after a spec-flow pass and a scoped advisor consult. The
simplification side (DHH, code-simplicity, CTO) and the correctness side (Kieran, spec-flow) co-fired
on the plan-file parser and the Rails ancestor walk, so the delete-over-fix rule applied: both were cut
rather than patched. v1 → v2:

- **Cut** the corpus-derived heading allowlist, the first-token-per-line rule, path normalisation, the
  ancestor walk / planned-Rails-app case, the nested-tsconfig fallback, the five `source` values and the
  four-step root resolution. The script is now one predicate plus two suffix scans.
- **Rails** = review's predicate at the repository root AND a Ruby file in the plan — the same
  conjunction as review's `isRailsApp && hasRubyChange`, with a wider Ruby-file set. A Rails app the plan creates inside a non-Rails repo, or one living
  in a monorepo subdirectory, gets no Rails reviewers — the same answer code review gives.
- **Token scan:** every `.rb`/`.erb`/`.rake`/`Gemfile` and `.ts`/`.tsx`/`.mts`/`.cts`/`tsconfig*.json`
  token inside "Files to …" sections; if the plan has no such section, the whole plan. Code fences are
  skipped in both. Over-inclusion costs one extra reviewer; under-inclusion is the defect.
- **Probe parse** stays (raw stdout through the workflow's detect agent) but is lenient: it finds the
  `rails=` / `typescript=` lines anywhere and returns null only when one is missing.
- **Script location in the workflow port:** `args.pluginRoot` (the SKILL.md launch line passes
  `${CLAUDE_PLUGIN_ROOT}`), default `plugins/soleur`.
- **Prose-path failure:** if the script cannot run, apply the root predicate inline and say so.
- **Tests** split by stem so the affected-test gate links them: `plugins/soleur/test/detect-stack.test.ts`
  ↔ `plugins/soleur/scripts/detect-stack.sh`; `plugins/soleur/test/plan-review-eng-panel.test.ts` for the
  lib, the drift guard and the skill text. About ten script cases instead of thirty.
- **review/SKILL.md pointer** kept (the ask) and pinned by a test that also asserts review's predicate
  sentence, so neither can change alone.
- Factual fixes: the new description is 29 words (headroom 21 → 22); `plan-sharp-edges.md` line with
  "Plan-review (DHH/Kieran/Simplicity)" is swept too; the discoverability test now prints a value that
  depends on the stack lines.
- **Other stacks (CTO ruling, binding):** a plan that is neither Rails nor TypeScript gets
  `soleur:engineering:review:architecture-strategist` as its correctness seat (listed once when the
  single-user-incident threshold also adds it), so the correctness axis is never empty and the ~7 of 29
  current plans that are neither keep a correctness review.
- Taste and scope items are recorded in `knowledge-base/project/specs/fix2-plan-review-stack-panel/decision-challenges.md`.

## Design

### Stack signals — `plugins/soleur/scripts/detect-stack.sh`

```text
bash detect-stack.sh [--root <dir>] [--plan <plan.md>]
→ stdout, exactly three lines:
rails=yes|no
typescript=yes|no
source=plan|repo-root
```

- **Portability.** Bash 3.2-compatible, POSIX awk (`tolower()`; no `IGNORECASE`), no `readlink -f`,
  `sed -i`, `timeout`.
- **Root.** `--root` if given, else `git rev-parse --show-toplevel`, else the current directory. A
  missing `--root` directory or an unknown flag exits 2 with `detect-stack: …` on stderr.
- **Rails app predicate** (review's, verbatim): `<root>/Gemfile` AND `<root>/config/routes.rb` exist.
- **Plan scan** (`--plan` readable → `source=plan`): lines inside "Files to …" sections (a heading of
  level 2–6, outside code fences, whose lower-cased text starts with the words "files to" and does not continue with
  `delete`, `remove`, `read` or `not`; the section ends at the next heading of the same or higher
  level). If the plan has no such section, every line of the plan. Lines inside code fences are always
  skipped. From the scanned lines, collect tokens ending in a Ruby suffix (`.rb`, `.erb`, `.rake`, or the
  word `Gemfile`) and TypeScript suffix (`.ts`, `.tsx`, `.mts`, `.cts`, or `tsconfig*.json`).
  - `rails=yes` iff the Rails app predicate holds AND a Ruby token was collected.
  - `typescript=yes` iff a TypeScript token was collected.
- **Repo-root answer** (no `--plan`, or the plan is unreadable → `source=repo-root`, and for an
  unreadable plan a `detect-stack: …` warning on stderr): `rails` = the predicate; `typescript` =
  `<root>/tsconfig.json` exists.
- Exit 0 whenever the three lines are printed; exit 2 only for argument errors.

### Panel mapping and probe parsing — `plugins/soleur/skills/plan-review/lib/eng-panel.mjs`

```js
export function parseStackProbe(text) {
  // finds ^rails=(yes|no)$ and ^typescript=(yes|no)$ on any trimmed line (ignores fences, blank and
  // other lines); returns { rails, typescript, source } or null when either key is missing
}
export function computeEngPanel(signals) {
  const s = signals || {}
  const panel = []
  if (s.rails) panel.push('dhh-rails', 'kieran-rails')
  if (s.typescript) panel.push('typescript')
  if (!s.rails && !s.typescript) panel.push('architecture')
  panel.push('code-simplicity')
  return panel
}
```

Both functions are inlined verbatim into `plan-review.workflow.js` and pinned by a normalized parity
assertion (the repo's workflow convention: plugins/soleur/AGENTS.md "Workflow scripts").

### Mismatched stacks (plan vs. repository) — decision

TypeScript is decided by the plan's own files; Rails needs both the repository predicate and Ruby in
the plan. Consequences, all intended:

- A new TypeScript app planned inside a non-TypeScript repo → typescript-reviewer.
- A TypeScript plan inside a Rails repository → typescript-reviewer, no Rails reviewers.
- A docs-only or shell plan in a Rails repository → architecture-strategist + code-simplicity.
- A new Rails app planned inside a non-Rails repo → no Rails reviewers (code review would say the same);
  architecture-strategist + code-simplicity.
- Python, Go, shell, docs, plain JS → architecture-strategist + code-simplicity (CTO ruling). Measured
  on the 29 plans in `knowledge-base/project/plans/` (not archived): 22 name a `.ts`/`.tsx` path, so
  about a quarter of this repo's plans take this row.

### Prose skill (default path)

`plan-review/SKILL.md` gets a `## Stack-gated engineering panel` section that replaces the fixed
"Have … review this plan in parallel." line: run
`bash "${CLAUDE_PLUGIN_ROOT}/scripts/detect-stack.sh" --plan "<plan path>"` (without `--plan` when
the plan is not a file), spawn per the mapping table, and print one line naming the panel and the
`source`. If the script cannot run, check `Gemfile` + `config/routes.rb` at the repo root and the
plan's file list directly and say detection fell back. The consolidation and threshold paragraphs name
the axes by role, not by a fixed 3-agent / 5-agent count.

### Workflow port

- `REVIEWERS.typescript = { agentType: 'soleur:engineering:review:typescript-reviewer', panel: 'correctness', lens: … }`.
- `DETECT_SCHEMA` gains a required `stackProbe` string: the detect agent (existing, `standard`-pinned,
  label `detect-threshold`) runs `bash "<pluginRoot>/scripts/detect-stack.sh" --plan <plan>` and returns
  stdout verbatim, or `ERROR: <reason>`. `pluginRoot` = `args.pluginRoot`, default `plugins/soleur`
  (the Workflow runtime cannot run a command itself — it only spawns agents — so the agent carries it).
- `parseStackProbe()` → stack signals; null → `{ rails: false, typescript: false, source: 'failed' }`,
  logged and returned in `report.stack`.
- `BASELINE_PANEL` is removed; `engPanel` = `computeEngPanel(stack)` followed by the threshold additions,
  de-duplicated (architecture-strategist appears once).
- `consolidatePrompt()` names the reviewers present on each axis instead of fixed labels.
- `meta.description`, the phase detail and the API-budget comment say "stack-gated"; agents per run
  become 3–11 (2–4 stack-gated + 0–2 threshold additions after de-duplication, engineering 2–6, + 0–4
  named + 1 consolidator; plus the detect step).
- SKILL.md's Workflow pointer passes `{ plan, pluginRoot: "${CLAUDE_PLUGIN_ROOT}" }`; its "Known
  divergence" note is updated.
- `reviewPrompt()` and everything inside the `harness-model-map` fence stay byte-identical.

## Files to Create

- `plugins/soleur/scripts/detect-stack.sh` — shared stack-signal script.
- `plugins/soleur/skills/plan-review/lib/eng-panel.mjs` — `parseStackProbe`, `computeEngPanel` (`ENG_PANEL_KEYS` dropped at review: no runtime consumer).
- `plugins/soleur/test/detect-stack.test.ts` — script behaviour (synthesized fixtures in temp dirs).
- `plugins/soleur/test/plan-review-eng-panel.test.ts` — lib table tests, workflow parity, skill-text pins.

## Files to Edit

- `plugins/soleur/skills/plan-review/SKILL.md`
  - frontmatter `description:` — before: "This skill should be used when having multiple specialized
    agents review a plan in parallel. It spawns DHH, Kieran, and code simplicity reviewers to provide
    diverse feedback on implementation plans." (30 words) → after: "This skill should be used when
    having multiple specialized agents review a plan in parallel. It picks reviewers by the plan's
    stack (Rails, TypeScript) plus a code simplicity reviewer." (29 words; headroom 21 → 22).
  - the stack-gated section, the consolidation/threshold paragraphs, the Workflow pointer and its "Known divergence" note.
- `plugins/soleur/skills/plan-review/workflows/plan-review.workflow.js` — workflow port.
- `plugins/soleur/cursor/skills/soleur-plan-review/SKILL.md` — regenerated stub (description mirror).
- `plugins/soleur/skills/plan/SKILL.md` §"Plan Review (Always Runs)" — the eng-panel bullet becomes
  stack-gated and SHORTER (byte ceiling: 11 bytes free; target ≥ 50 bytes freed).
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md` — "Plan-review (DHH+Kieran+Simplicity)"
  and "Plan-review (DHH/Kieran/Simplicity)" → "Plan-review's engineering panel"; "When 5-agent
  plan-review (at single-user-incident threshold)" → "When the threshold-escalated plan-review panel".
  The other DHH/Kieran mentions in that file are dated anecdotes and stay.
- `plugins/soleur/skills/review/SKILL.md` §Conditional Agents — one line: `detect-stack.sh` without
  `--plan` prints `rails=yes` exactly when this check holds (the executable form plan-review uses).
  Review's own selection logic is unchanged.

## Open Code-Review Overlap

`gh issue list --label code-review` returned 401 (read-only sandbox token); the search API fallback
(`gh api search/issues`, per-path queries) found three open code-review issues whose bodies mention a
file this plan edits, none about the panel: #8881 (test-scripts shard rebalance; mentions
`review/SKILL.md` and `plan/SKILL.md`), #3150 (scheduled-audit composite action; matched a per-path
query, body names no file this plan edits), #4133 (Observability-block schema parity test; `plan/SKILL.md`). Disposition: **acknowledge** all
three — different concerns; this plan adds one line to `review/SKILL.md` and edits one bullet in `plan/SKILL.md`.

## User-Brand Impact

**If this lands broken, the user experiences:** a plan review that spawns the wrong reviewers (Rails
critique of a TypeScript plan, or no language reviewer at all), or a plan-review run whose stack
detection fails and falls back to the repository-root check.
**If this leaks, the user's data / workflow / money is exposed via:** nothing new — the script reads
file names inside the user's own repository and the plan file, prints three lines, and sends nothing anywhere.
**Brand-survival threshold:** none

threshold: none, reason: a reviewer-selection change inside a local planning skill; it touches no credentials, auth, data, payments or user-owned resources.

## Observability

```yaml
liveness_signal:
  what: "detect-stack.sh prints rails=, typescript= and source= lines on every plan-review run; plan-review prints the chosen panel and the source"
  cadence: "per plan-review run"
  alert_target: "the operator reading the plan-review output in the session transcript"
  configured_in: "plugins/soleur/scripts/detect-stack.sh"
error_reporting:
  destination: "stderr of detect-stack.sh plus the plan-review output line that names the fallback; report.stack.source in the workflow port"
  fail_loud: "detect-stack.sh exits 2 with 'detect-stack: ...' on stderr for argument errors; plan-review then states that detection fell back to the repo-root check"
failure_modes:
  - mode: "plan is unreadable, so the repository root decides"
    detection: "source=repo-root plus a detect-stack warning on stderr, echoed by plan-review"
    alert_route: "operator reading the plan-review output"
  - mode: "script not found or not runnable (old install; wrong pluginRoot in the workflow port)"
    detection: "non-zero exit or ERROR line; plan-review prints the fallback line; workflow report.stack.source=failed"
    alert_route: "operator reading the plan-review output"
logs:
  where: "session transcript (stdout/stderr of the Bash tool call)"
  retention: "as long as the session transcript"
discoverability_test:
  command: "bash plugins/soleur/scripts/detect-stack.sh --root ."
  expected_output: "rails=no"
```

## Guard Contract

### Guard 1 — eng-panel logic parity (lib vs. workflow copy)

**Property.** The probe parse and the panel the Workflow port computes are those of the tested lib.

**Assembly.** Two copies of `parseStackProbe` and `computeEngPanel`:
`plugins/soleur/skills/plan-review/lib/eng-panel.mjs` (tested) and
`plugins/soleur/skills/plan-review/workflows/plan-review.workflow.js` (runs). The chokepoint is the
workflow's single `engPanel` construction from `computeEngPanel(stack)`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Workflow copy pushes `'dhh-rails'` without the `s.rails` condition | RED (parity) |
| 2 | Rename the function in BOTH copies so the extractor finds nothing | RED (non-empty extraction floor) |
| 3 | Copies identical, but `engPanel` built from a restored `BASELINE_PANEL = ['dhh-rails', …]` | RED (no-literal-baseline assertion) |
| 4 | Drop the `!s.rails && !s.typescript` arm from the workflow copy only | RED (parity) |

**Harness rows:**

| # | Suite edit / input | Expected |
|---|---|---|
| H1 | Normalizer returns "" for both inputs | RED — non-empty floor |
| H2 | Must-PASS: the copies differ only in comments and whitespace | PASS |

### Guard 2 — detect-stack.sh behaviour

**Property.** `detect-stack.sh` reports `rails=yes` exactly when review's root predicate holds and the plan names a Ruby file, and `typescript=yes` exactly when the plan names a TypeScript file.

**Assembly.** One script, two callers (the prose skill's Bash call and the workflow detect agent's
Bash call). The suite drives it with `Bun.spawnSync` against synthesized fixture repos + plans and
asserts all three lines of every run.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the `config/routes.rb` half of the predicate | RED — Ruby gem fixture (Gemfile, no routes) |
| 2 | Ignore the plan and always answer for the repository root | RED — TS-plan-in-Rails-repo fixture |
| 3 | Treat `*.js` as TypeScript | RED — plain-JS fixture |
| 4 | Stop skipping code fences | RED — fenced `.ts` import in a Python plan |
| 5 | Script prints nothing and exits 0 | RED — every case asserts the three lines |

**Harness rows:**

| # | Suite edit / input | Expected |
|---|---|---|
| H1 | Fixture writer creates no files (empty temp dir) | RED — the Rails-repo fixture asserts rails=yes |
| H2 | Must-PASS: heading spelled `### files to create/modify` (lower case, level 3) | PASS |

## Scope Check

### Ask Mapping

| Ask (verbatim from the brief) | Plan item |
|---|---|
| "choose the plan-review panel by the detected stack" | `detect-stack.sh` + `computeEngPanel` + SKILL.md section + workflow |
| "Rails reviewers only for Rails (reuse review's Rails predicate — do not invent a second definition; if practical, share one detection helper)" | the script implements review's predicate verbatim; review/SKILL.md points at it |
| "for TypeScript, `soleur:engineering:review:typescript-reviewer`" | mapping + `REVIEWERS.typescript` |
| "`code-simplicity-reviewer` for all" | mapping always appends `code-simplicity` |
| "Decide and record what happens for other stacks and for a plan whose target stack differs from the repo's" | Design §Mismatched stacks; decisions log in the PR body |
| "update the skill's frontmatter description … (respect the skill-description word budget)" | description edit; budget measured |
| "every other skill/doc that invokes plan-review assuming that fixed panel (grep)" | plan/SKILL.md, plan-sharp-edges.md, cursor stub, workflow meta/prompt, SKILL.md divergence note |
| "a deterministic test shows the panel for a Rails plan and for a TypeScript plan" | `detect-stack.test.ts` + `plan-review-eng-panel.test.ts` |

### Plan-Item Provenance

| Plan item | Provenance |
|---|---|
| detect-stack.sh | asked (shared detection helper) |
| eng-panel.mjs + parity assertion | inferred — required by the repo's workflow convention so the copy that runs is the copy that is tested |
| `parseStackProbe` (raw stdout through the detect agent) | inferred — keeps the decision in the script for the workflow port; lenient after plan review |
| Workflow port edits | asked ("every other skill/doc … assuming that fixed panel") |
| review/SKILL.md one-line pointer + pin | asked ("share one detection helper") |
| Cursor stub regeneration | inferred — generated mirror of the description; `--check` fails CI otherwise |

### Split Assessment

One PR. The script, mapping, skill text and tests change together.

## Acceptance Criteria

- [x] AC1: Synthesized Rails repo (`Gemfile`, `config/routes.rb`) + plan whose `## Files to Edit` lists `app/models/user.rb` → `rails=yes`, `typescript=no`, `source=plan`; `computeEngPanel` → `['dhh-rails', 'kieran-rails', 'code-simplicity']`.
- [x] AC2: Synthesized repo with `tsconfig.json` + plan listing `app/page.tsx` → `rails=no`, `typescript=yes`; panel `['typescript', 'code-simplicity']`.
- [x] AC3: TS plan in a Rails repo → `rails=no typescript=yes`; Ruby gem (Gemfile, no routes) + `.rb` plan → `rails=no`; Python plan → `rails=no typescript=no`, panel `['architecture', 'code-simplicity']`; plain `.js` plan → `typescript=no`; a fenced `import "./x.ts"` in a Python plan → `typescript=no`; a plan with no "Files to" section whose prose names `src/a.ts` → `typescript=yes`; a "Files to Read" section listing `a.ts` beside a "Files to Edit" listing `a.py` → `typescript=no`.
- [x] AC4: No `--plan` in a Rails repo → `rails=yes`, `source=repo-root`; unreadable plan → `source=repo-root`, exit 0, `detect-stack:` on stderr; unknown flag → exit 2.
- [x] AC5: `parseStackProbe` returns signals for real script output, output wrapped in a code fence, and output with a trailing blank line; returns `null` for empty text, an `ERROR:` line, or a missing `typescript=` line.
- [x] AC6: The workflow's inlined copies normalize identical to the lib; the workflow has no literal `BASELINE_PANEL` array; run under a stub runtime, the workflow spawns the mapped reviewers for Rails, TypeScript, neither, a failed probe and the threshold, and every `agentType` it spawns resolves to an agent file (revised at review; `ENG_PANEL_KEYS` dropped).
- [x] AC7: `plugins/soleur/skills/plan-review/SKILL.md` no longer contains "Have soleur:engineering:review:dhh-rails-reviewer soleur:engineering:review:kieran-rails-reviewer soleur:engineering:review:code-simplicity-reviewer review this plan in parallel."; it contains a `## Stack-gated engineering panel` heading and the `detect-stack.sh` invocation; `review/SKILL.md` contains both "Gemfile AND config/routes.rb exist at repo root" and `detect-stack.sh`.
- [x] AC8: `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check` prints `cursor-name-map ok`; `bun test plugins/soleur/test/components.test.ts plugins/soleur/test/plan-review-named-panel.test.ts plugins/soleur/test/plan-scope-check.test.ts plugins/soleur/test/workflow-model-pins.test.ts plugins/soleur/test/harness-model-map.test.ts plugins/soleur/test/detect-stack.test.ts plugins/soleur/test/plan-review-eng-panel.test.ts` passes; `bash plugins/soleur/test/cto-interface-selector.test.sh` passes; `python3 scripts/lint-skill-body-budget.py --base origin/main` passes.
- [x] AC9: `git grep -n -e 'DHH+Kieran+Simplicity' -e 'DHH/Kieran/Simplicity' -e 'DHH Rails Reviewer (challenges' -e 'It spawns DHH, Kieran' -- plugins/soleur/skills plugins/soleur/cursor` prints nothing.
- [x] AC10: After merging `fix2-typescript-node-skill-reviewer`, a test asserts every eng-panel `agentType` resolves to a file under `plugins/soleur/agents/`; if the sibling has not committed the agent by the end of the run, the report says `NEEDS-MERGE: fix2-typescript-node-skill-reviewer` and that one assertion is added by the coordinator's stacking.

## Test Scenarios

Fixtures synthesized under a temp dir per case; every spawn passes `--root` (no git runs).

1. `detect-stack.test.ts`: AC1–AC4 cases plus the `### files to create/modify` heading.
2. `plan-review-eng-panel.test.ts`: `computeEngPanel` table (four inputs), `parseStackProbe` accept/reject table, workflow parity + no-literal-baseline + REVIEWERS coverage, SKILL.md and review/SKILL.md pins (AC7).

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change (reviewer selection inside a planning skill).

## Non-Goals

- A language reviewer for Python, Go, shell or other stacks (architecture-strategist is their correctness seat).
- Rails apps in monorepo subdirectories and new Rails apps inside non-Rails repos (code review has the same limit).
- TypeScript inside `.vue`/`.svelte` files and plain JavaScript (the reviewer contract is TypeScript).
- Changing code review's conditional-agent logic or its workflow classify schema (only a pointer line is added).
- Changing the named CEO/design/devex panel or the single-user-incident additions.
- `plugins/soleur/skills/eval-harness/tasks/tool-selection.jsonl` keeps its "(DHH, Kieran, simplicity)" input: a user-phrased eval prompt, not a description of the panel; evals are out of scope for this run.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- `typescript-reviewer` only exists after the sibling branch merges; if this branch shipped first, a TypeScript plan's review would try to spawn a missing agent. Merge the sibling (or the coordinator stacks it first).
- `plan/SKILL.md` has 11 bytes under its ceiling: measure with `scripts/lint-skill-body-budget.py --base origin/main` after the edit.
- Keep the detect step label `detect-threshold` and its `standard` pin (`workflow-model-pins.test.ts`), `reviewPrompt()`'s layout (`cto-interface-selector.test.sh`), the harness-model-map fence, the Cloud Mode block and the "## Standing panel checks" body.
- Keep the code-simplicity feed sentence ("feed it the `## Scope Check`") and lens tokens (`plan-scope-check.test.ts`).
- New bun test files: confirm `scripts/lint-orphan-test-suites.sh` registers them.
