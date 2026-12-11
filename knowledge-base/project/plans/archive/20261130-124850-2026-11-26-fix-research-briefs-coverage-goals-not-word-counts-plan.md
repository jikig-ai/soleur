---
title: "fix: research subagent briefs carry coverage questions, never word-count targets"
type: fix
date: 2026-11-26
slug: fix-research-briefs-coverage-goals-not-word-counts
branch: fix2-research-coverage-not-word-count
issue: ISSUE_PENDING
closes: ISSUE_PENDING
lane: cross-domain
brand_survival_threshold: none
---

# fix: research subagent briefs carry coverage questions, never word-count targets

## Overview

A plan handed each research subagent a document length target ("1,500–3,500 words per
document") instead of the questions the document had to answer. The documents hit their
length and dropped facts that comparable runs without the target kept. No skill told the
model to set a length; nothing told it not to, and nothing checked the output against what
it was for.

This plan adds one briefing contract to the skills that compose research briefs in the
plan → work pipeline (`plan`, `work`, `deepen-plan`, including deepen-plan's workflow port):

1. A research brief lists the **coverage questions** the output must answer.
2. A research brief sets **no length target** on the output.
3. The output reports coverage (a `## Coverage` list, or the `openQuestions` field for the
   workflow's structured output), and the spawning skill **checks the output against the
   questions** before accepting it; an unanswered question is re-briefed once, then carried
   as an open question — never dropped.

The contract lives in one reference file. Each skill carries a short pointer placed where
its briefs are written, and the templates agents copy are rewritten to the contract. A small
importable linter (`lintBrief`) and one bun test pin the templates, the wiring and the
workflow's rendered research prompt.

This is v2 of the plan, after plan review (see `## Plan Review Revisions`).

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality | Plan response |
|---|---|---|
| "No skill says to do this" (set a length target) | Confirmed: no skill under `plan`/`work`/`deepen-plan` sets a length target on a research OUTPUT. `brainstorm` caps refresh *prompts* at 250–350 words (a prompt cap, not an output target) | No change to brainstorm (Non-Goals) |
| Briefs are composed in plan and work | plan §1/§1.6b pass only `feature_description`; work composes briefs through the Tier B template (`work-subagent-fanout.md`, whose INSTRUCTIONS block every hand-written brief "still owes verbatim") and runs research deliverables through Phase 2.5; deepen-plan §4 has a generic category template agents copy; its workflow port builds a free-text `researchBrief` per section | All four carriers get the contract |
| SKILL.md bodies can take a new section | `plan` 119,989 / 120,000 B, `work` 359,153 / 359,189 B, `deepen-plan` 79,934 / 80,000 B (`skill-body-budget.json`, ratchet-down only) | Contract in a reference file; each SKILL.md edit pays for itself with a same-file trim of boilerplate/duplicate text and leaves ≥ 50 B free |

## Research Insights

**Premise Validation.** No GitHub issue is cited (the issue is pending filing: the token is
read-only), so there is no issue/PR state to verify. The mechanism ("a plan gave research
subagents a length target") was checked against the skills: no skill prescribes it (grep for
word-count/length patterns across `plugins/soleur/skills` and `plugins/soleur/agents` found
only prompt caps, description budgets, slug-length guidance, copy limits, and two
report-format lines outside plan → work: `agents/product/competitive-intelligence.md`,
`skill-creator/references/be-clear-and-direct.md`). ADR corpus grep for
`research brief|coverage question` found no ADR on research-brief shape. Premise holds.

**Property List (Phase 0.6b).**

- P1. Every research brief that `plan`, `work` or `deepen-plan` sends lists the questions its
  output must answer.
- P2. No such brief sets a length target on the output.
- P3. Before a research output is accepted, it is checked against the brief's questions; an
  unanswered question is re-briefed once or recorded as an open question — never silently
  dropped.
- P4. A plan that prescribes research subagents as tasks (run later by `work`) writes the
  questions into the task, not a length.
- P5. P1–P3 are pinned by a deterministic test, so an edit that reintroduces a length target,
  drops the questions, or drops the coverage request in a wired template goes red.

**Cut List.**

- Editing the five `agents/engineering/research/*.md` bodies → cut: the brief carries the
  instruction; five more copies would be five more carriers to keep in sync.
- An AGENTS.md rule → cut: domain-scoped to three skills (`cq-agents-md-tier-gate`).
- A coverage-checking CLI (`coverage <brief> <output>`), stdin mode, `.md` lint mode → cut
  at plan review: writing briefs and outputs to files for a CLI is friction agents skip;
  reading a numbered Coverage list against N questions is a read the orchestrator does anyway.
- A spawn-site census over all SKILL.md files → cut at plan review: keyed on a bare agent-id
  token it misclassifies citations (work's only hit is a "Why:" note) and misses the real
  spawns (`Task general-purpose`, `Task Explore`); the four carriers are pinned directly.
- `coverageGaps()`, `failedResearch`, `fallbackSections`, a 6-question cap, script-stamped
  `sectionId` in the workflow → cut at plan review: the workflow is opt-in, its output is
  already field-structured, and `droppedResearch` plus `sections.identified/researched`
  already expose dropped sections. One optional `openQuestions` field carries P3.

**Relevant files.**

- `plugins/soleur/skills/plan/SKILL.md` — §1 (lines ~268–273) and §1.6b (~325–332) spawn
  `soleur:engineering:research:*` agents with only `feature_description`; tasks.md
  generation (~965–979) is where a plan writes research tasks for `work`.
- `plugins/soleur/skills/work/SKILL.md` — §Phase 2.5 Research Validation Loop (heading
  anchor `#phase-25` is the breadcrumb for retired rule `wg-when-a-research-sprint-produces`;
  must not change); Common Pitfalls bullet restating Phase 2.5 (~1461).
- `plugins/soleur/skills/work/references/work-subagent-fanout.md` — Step B2 template
  (INSTRUCTIONS block) and Step B3 integration.
- `plugins/soleur/skills/deepen-plan/SKILL.md` — §4 (`### 4. Launch Per-Section Research
  Agents`): `<thinking>` block (lines 264–267, 165 B with its blank line) and the lead-in +
  `Task Explore` fence (lines 268–278, 352 B); line 280 ("Also use Context7 MCP…") stays.
- `plugins/soleur/skills/deepen-plan/workflows/deepen-plan.workflow.js` — `PARSE_SCHEMA`
  (`researchBrief`, `additionalProperties: false`), parse STEP 3, `ENRICHMENT_SCHEMA`
  (`additionalProperties: false`), `researchPrompt()` (reads top-level `planPath`),
  `mergePrompt()` (reads `planPath`, `outPath`, `inPlace`); the `harness-model-map` fence
  (~355–436) is not touched; the parse call is pinned `standard` as a mechanical step.
- Gates: `plugins/soleur/test/skill-body-budget.json` + `scripts/lint-skill-body-budget.py`
  (CI and lefthook use `--base "$(git merge-base origin/main HEAD)"`);
  `components.test.ts` (no backtick `references/`/`scripts/` paths in skill bodies; every
  `references/*.md` reachable); `workflow-model-pins.test.ts` (counts every raw
  model-colon token in a workflow file — new prompt text must not contain one);
  `harness-parity*.test.ts` (registry ids only; built from `git ls-files`, so run after
  staging); `harness-tool-map.test.ts` (tool names used in docs need adapter rows).
- Test models: `mandatory-wireframes-hardening.test.ts`, `plan-scope-check.test.ts` (text
  pins), `saturation-fallback.test.ts` (`loadFence`: slice a workflow span and run it with
  `new Function`), `plan-review/lib/named-panel.mjs` (importable skill lib). New bun tests
  under `plugins/soleur/test/` are discovered by directory.

**Institutional learnings applied.**

- `test-failures/2026-10-06-verify-every-research-subagent-claim-at-file-line-before-it-enters-a-plan.md`
  — a subagent summary is a claim; the coverage check spot-checks "answered — where".
- `2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md`,
  `2026-05-29-agents-byte-budget-trim-from-rationale-not-directive.md` — trims take
  boilerplate/duplicate text, never directives; the byte budget is measured before writing.
- `best-practices/2026-06-03-grep-over-markdown-marker-tests-line-wrap-and-vacuous-alternation.md`,
  `cq-assert-anchor-not-bare-token` — pins anchor on headings/fences and on tokens unique to
  the new text (baseline 0 on main); every assertion is mutation-tested.
- `2026-10-20-docs-edits-regressed-a-guarded-prose-gate.md` — run every suite that reads the
  edited SKILL.md files.
- `workflow-patterns/2026-10-14-a-briefs-own-wording-was-the-fourth-carrier-of-the-technical-fork-rule.md`
  — enumerate every carrier of the rule; pin each.

**External / community prior art.** Functional-discovery found no installable skill that
briefs with caller-supplied questions and checks coverage. Similar ideas (MIT): a research
gate on unresolved open questions (open-gsd/gsd-core) and a per-task spec-compliance reviewer
(obra/superpowers). No text copied. Side finding for the coordinator: the claudepluginhub API
now returns results under `items`, not `plugins`, which the functional-discovery agent spec
still parses.

**Community discovery (1.5):** no uncovered stack; skipped. **External research (1.6):**
skipped — strong local context, no external API or data surface. **Skill description budget
(1.8):** no `description:` edited.

**Scoped advisor consult (Step 4.5), SpecFlow (Phase 3), sharp-edges pass (Phase 6.5):** ran
against v1; their findings shaped v1 and most of them targeted machinery that plan review
then cut (see `## Plan Review Revisions`). Carried into v2: schema-optional fields so a
non-compliant agent never drops a section; ≥ 50 B margins; exact byte regions; `${CLAUDE_PLUGIN_ROOT}`
for any runtime path; questions derived from the Property List at plan Phase 1; one
re-brief cap; coverage judged over a parallel fan-out; named destinations for open
questions; question lines exempt from the length scan; numeric limits flagged regardless of
negation; `asksCoverageList`; `schedule-task-design.test.sh` and `harness-tool-map.test.ts`
in the suite list.

## Proposed Solution

### The contract — `plugins/soleur/skills/plan/references/research-brief-coverage.md`

- **When it applies:** any brief asking a subagent to research, investigate, survey or write
  a research document — including research tasks a plan writes into tasks.md for `work`,
  and research the orchestrator does itself (its output also ends with a Coverage list).
- **Brief template** (fenced; the test lints it):

  ```text
  RESEARCH GOAL: <the decision or deliverable this research feeds>
  COVERAGE QUESTIONS (answer every one; if you cannot, write "not found" and where you looked):
  1. <a question the decision depends on>
  2. <another question>
  OUTPUT: <where to put it and in what shape>. No length target: as long as the answers need, no longer.
  BEFORE YOU FINISH: end with a "## Coverage" section, one line per question: "<n>. answered — <where in the output>" or "<n>. not found — <where you looked>".
  ```

- **Writing the questions:** from what the consumer must decide or produce, not a category
  list; one fact per question where possible; include the questions a comparable earlier
  document answered. Plan Phase 1 derives them from the Phase 0.6b Property List and the 0.6
  premise note.
- **No length targets:** no word/page/token/character/paragraph/sentence count, range, floor
  or cap, and no "keep it short / be concise / TL;DR / one-pager". An item count ("the top 5
  risks") is not a length target. A cap on the prompt itself, or on user-facing copy, is out
  of scope.
- **The coverage check** (prose; the orchestrator reads the output anyway): read the last
  `## Coverage` heading; every question number appears once, `answered` or `not found`, with
  a "where"; spot-check that each "answered — where" holds the answer. Re-brief once for a
  missing line, an empty "where", or an answer that is not there (resume the same agent, or a
  fresh agent with only the unanswered questions). An honest `not found` is terminal. After
  the one re-brief, every gap becomes `not found — agent did not answer`. With parallel
  agents, a question counts as answered if any agent answered it. Not-found questions go into
  the consumer's open questions (plan: an `**Open questions (research not found):**` line in
  the §1.7 Research Insights write; deepen-plan: `**Open Questions:**` under the section's
  Research Insights; work: an `## Open Questions` section in the research document). Never
  blocks, headless included.
- **Anti-example** (labelled, outside any fence): "Research the payment provider options.
  Write 1,500–3,500 words per document." — a topic and a length, no question.

### The linter — `plugins/soleur/skills/plan/lib/research-brief-lint.mjs`

Importable ESM, no dependencies, no CLI (precedent: `plan-review/lib/named-panel.mjs`).
`lintBrief(text) → { questions, lengthTargets, asksCoverageList, problems }`:

- **Questions:** the numbered lines after a line starting `COVERAGE QUESTIONS`, blank lines
  allowed, an indented non-numbered line continuing the previous question; the list ends at
  the first other line.
- **Length targets** — scanned on all text EXCEPT the question lines (questions describe the
  subject and may name sizes: "Does X truncate at 280 characters?"):
  - R1 number + unit: `(\d[\d,.]*k?|one|two|…|ten)` then `[\s-]*` then
    `words?|pages?|tokens?|char(acter)?s?|paragraphs?|sentences?|lines?`, case-insensitive,
    `\s` spanning a line wrap. Catches `1,500–3,500 words` (its tail), "Do not exceed 2,000
    words", "a 2,000-word report", "about 2k words", "two pages".
  - R2 phrases: `(keep (it|this|answers?|each answer)|be) (short|brief|concise|terse)`,
    `TL;DR`, `one-pager`, `(word|page|token) (count|limit|target|budget|cap)`, `wordcount`.
  - On question lines only: a quantifier directly before number + unit
    (`in|about|around|roughly|approximately|~|under|at most|no more than|up to`) — catches
    "3. Cover this in about 2,000 words" without flagging "truncate at 280 characters".
  - No negation logic: the template's "No length target" matches neither R1 nor R2.
- **`asksCoverageList`:** the text asks for a `## Coverage` list, or (structured output) names
  the `openQuestions` field.
- **`problems`:** non-empty when there are zero questions, any length target, or
  `asksCoverageList` is false.

### Wiring

| Carrier | Edit | Bytes |
|---|---|---|
| plan SKILL.md | New `### 0.8. Research Briefs: Coverage Questions, Not Word Counts` after Phase 0.7 and before `## Main Tasks` (so it is read before the §1 spawns): every research brief this skill writes — §1, §1.6b, and any research task it writes into tasks.md — follows the reference link; Coverage lists are checked before the §1.7 write. Trims: the two-bullet `Examples:` block closing §1.6 (182 B) and the generic `**Code & Examples:**` ruby/`<details>` boilerplate in §5 (315 B) | headroom 11 → ≥ 50; section ≤ 458 B |
| work SKILL.md | New `### Research Briefs: Coverage Questions, Not Word Counts` immediately before `### Phase 2.5` (heading untouched): Tier B tasks, task-loop delegates and Phase 2.5 validation runs follow the reference link; before accepting research output, check its Coverage list and carry gaps as open questions. Trim: shorten the Common Pitfalls bullet "Research without cascade-validate loop" (412 B, restates Phase 2.5) to a pointer | headroom 36 → ≥ 50; section ≤ 36 + (412 − pointer) − 50 |
| work-subagent-fanout.md | Step B2 INSTRUCTIONS: one line — a research task carries its numbered coverage questions and no length target; end the report with a `## Coverage` list per research deliverable; the lead writes questions for a task that has none. Step B3: one line — check each research deliverable's Coverage list before committing the batch | unbudgeted |
| deepen-plan SKILL.md | Replace the §4 lead-in + `Task Explore` fence (352 B) with the coverage-question template (keeps `Task Explore:`), a reference link, and a forward note: Coverage lists are checked at §6 before §7 writes; not-found answers go under `**Open Questions:**`. Trim: the `<thinking>` block + its blank line (165 B) | headroom 66 → ≥ 50; new region ≤ 533 B |
| deepen-plan.workflow.js | `PARSE_SCHEMA` section items gain optional `coverageQuestions` (string array), declared under `properties`, not in `required`; STEP 3 asks the parse step to extract the 2–6 questions the section's own decisions, unknowns and acceptance criteria leave open (extraction — the `standard` pin and its allowlist are unchanged). `researchPrompt()` renders a `COVERAGE QUESTIONS` block (numbered; one fallback question built from the heading when none were extracted), "answer every one", "No length target", and "put any question you could not answer in `openQuestions`, with where you looked". `ENRICHMENT_SCHEMA` gains optional `openQuestions` (string array), declared, not required. `mergePrompt()` prints each enrichment's `openQuestions` and writes them under `**Open Questions:**` in that section's Research Insights. No other workflow change; no new text contains a model-colon token | n/a |

## Files to Create

- `plugins/soleur/skills/plan/references/research-brief-coverage.md`
- `plugins/soleur/skills/plan/lib/research-brief-lint.mjs`
- `plugins/soleur/test/research-brief-coverage.test.ts`

## Files to Edit

- `plugins/soleur/skills/plan/SKILL.md`
- `plugins/soleur/skills/work/SKILL.md`
- `plugins/soleur/skills/work/references/work-subagent-fanout.md`
- `plugins/soleur/skills/deepen-plan/SKILL.md`
- `plugins/soleur/skills/deepen-plan/workflows/deepen-plan.workflow.js`

## Open Code-Review Overlap

`gh issue list` returned 401 through the proxy; the search API worked
(`search/issues` `label:code-review is:open`, 96 open, body grep for
`skills/(plan|work|deepen-plan)/|work-subagent-fanout|deepen-plan.workflow`). One match:

- #4133 (follow-through: schema parity test for `## Observability`) — **Acknowledge.** It
  names deepen-plan's Observability halt, a different concern; this plan does not touch §4.7.

## Non-Goals

- `brainstorm` (also spawns research agents with only the feature description): outside the
  plan → work path the issue names, and at 140,739 / 141,000 B. Documented here, not filed.
  `compound` (lists optional enhancement agents; composes no brief) and `review`
  (git-history-analyzer is a review seat on PR content) are not research-brief carriers.
- deepen-plan §5's "also run research agents for relevant sections" and its §7 format: the
  §4 template and forward note cover them; no further bytes spent there.
- Semantic grading of answers; item caps as length targets; runtime linting of the workflow
  parse step's free-text `researchBrief`.

## Implementation Phases

1. RED: `plugins/soleur/test/research-brief-coverage.test.ts` — linter fixture table, wiring
   pins, workflow render/eval — fails (files absent).
2. GREEN: `research-brief-lint.mjs` + reference file.
3. GREEN: plan, work, work-subagent-fanout, deepen-plan edits, each with its trim; measure
   bytes after each edit.
4. GREEN: workflow schema/prompt/merge edits; syntax-check by wrapping the body in an async
   `new Function`.
5. Mutation pass (Guard Contract); stage files; run the AC8 suites; then
   `bash scripts/test-all.sh` (default affected mode) as a verification step.

## User-Brand Impact

- **If this lands broken, the user experiences:** research documents and deepened plans that
  still drop key facts (the status quo). The workflow's new fields are optional, so a
  non-compliant research agent degrades to an empty `openQuestions`, never to a dropped
  section.
- **If this leaks, the user's workflow is exposed via:** nothing new — prompt text, a
  test-only linter, two optional schema fields; no data, credentials or network surface.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** prompt guidance and a test; the worst case is a
  degraded research document the operator can re-run.

## Observability

Phase 2.9 skip: no Files-to-Edit under `apps/*/server/`, `apps/*/src/`, `apps/*/infra/` or
`plugins/*/scripts/`, and no new infrastructure surface. The deepen-plan workflow already
logs and reports dropped sections; `openQuestions` adds the per-section unanswered questions
to the merged plan itself.

## Guard Contract

### Guard 1 — research-brief contract test

**Property.** Every research-brief template wired into plan, work and deepen-plan (prose and
workflow) lists at least one coverage question, sets no output length target, and asks for a
coverage report; and each of those skills tells its orchestrator to check that report before
accepting the output.

**Assembly.** The carriers are the places agents copy a brief from: (a) the reference's
fenced template; (b) deepen-plan §4's fenced template (extracted by its heading, not by a
content filter, so deleting the questions line leaves an extracted block with zero
questions); (c) the rendered `researchPrompt()` (sliced from `function researchPrompt(` to
`function mergePrompt(`, run with `new Function` and `planPath` injected) for a two-question
and a zero-question section; (d) the Step B2 fenced block in `work-subagent-fanout.md`
(token check: the block deliberately has no questions of its own). (a)–(c) are judged by the
same `lintBrief()`. The check clauses are pinned by tokens unique to the new text: plan
§0.8 body (sits before `### 1. Local Research`; links the reference; names tasks.md), work
section body, deepen-plan §4 forward note, fan-out Step B3 line. Workflow schemas are sliced
and evaluated: `openQuestions` and `coverageQuestions` exist under `properties` and are in
no `required` array; `mergePrompt()` rendered with an enrichment carrying an open question
contains that question under `Open Questions`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add "Write 1,500–3,500 words per document." to the reference template | RED (length target) |
| 2 | Delete the `COVERAGE QUESTIONS` line from the deepen-plan §4 template | RED (zero questions) |
| 3 | Remove the question rendering from `researchPrompt()` | RED (rendered prompt has zero questions) |
| 4 | Make `lintBrief` return no length targets, unconditionally (the guard's own dispatch) | RED (must-RED fixtures not flagged) |
| 5 | Keep plan's section, delete work's section (second member after a compliant first) | RED |
| 6 | Delete the `## Coverage` request line from the reference template | RED (`asksCoverageList` false) |
| 7 | Gut the work section body to the link only | RED (check-clause token) |
| 8 | Delete the fan-out Step B3 coverage line | RED |
| 9 | Move plan's §0.8 section below `### 1. Local Research` | RED (placement) |
| 10 | Delete `openQuestions` from `ENRICHMENT_SCHEMA.properties`, or add it to `required` | RED |
| 11 | Drop the `openQuestions` printing from `mergePrompt()` | RED |

**Harness rows.** Must-RED on the suite: an extractor returning an empty template or empty
function span fails a non-empty-extraction assertion first. Must-PASS non-canonical inputs:
"No length target"; question lines "Which files exceed 500 lines?", "Does X truncate at 280
characters?", "What token budget does merge reserve?"; an item cap "return the top 5
risks". Must-RED fixtures: "1,500–3,500 words per document", "Do not exceed 2,000 words",
"no fewer than 1,500 words", "a 2,000-word report", "about 2k words", "two pages", a range
wrapped across two lines, "keep it short", "TL;DR", and question line "3. Cover this in
about 2,000 words"; a zero-question brief; a brief without a coverage request.

**Anchor.** No stored value; the test reads live files. A weakening edit must change the test
file, which review sees.

**Evidence.** Each mutation row is applied once during work; the observed result is recorded
in the PR body's mutation table.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "wherever `plan` or `work` (and any skill they delegate research briefs to, e.g. `deepen-plan`, research agents' briefing guidance) briefs research subagents, require coverage goals — the questions the document must answer — never length targets" | reference file + plan/work/fan-out/deepen-plan/workflow wiring | mapped |
| 2 | "Before writing ends, check the result against those questions (a coverage check step)" | coverage check in the reference; plan §0.8, work section, fan-out B3, deepen-plan §6 note; workflow `openQuestions` → merge | mapped |
| 3 | "Find every place that composes research-agent prompts; grep for how briefs are written" | Research Insights carrier list + Non-Goals classification | mapped |
| 4 | "a deterministic test shows a research brief written under it lists the questions to answer and sets no word count" | `research-brief-coverage.test.ts` | mapped |
| 5 | "a fixture brief checker if you add one" | `research-brief-lint.mjs` + fixture table | mapped |
| 6 | "Keep edits to `plan`/`work` SKILL.md small and in a clearly headed section" | headed sections + same-file trims | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| reference file | "require coverage goals — the questions the document must answer" | asked |
| linter lib | "a fixture brief checker if you add one" | asked |
| deepen-plan template + workflow edit | "any skill they delegate research briefs to, e.g. `deepen-plan`" | asked |
| fan-out B2/B3 lines | "wherever `plan` or `work` … briefs research subagents" | asked |
| byte trims | "Keep edits to `plan`/`work` SKILL.md small" | inferred — forced by `skill-body-budget.json` (11 / 36 / 66 B headroom); trims take boilerplate/duplicate text only |

### Split Assessment

- Subsystems touched: 1 — `plugins/soleur` (skills + test)
- Planned files: 8 | Estimated changed lines: ~300
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1. `lintBrief` on the reference template returns ≥ 1 question, 0 length targets, `asksCoverageList` true, no problems; on the reference's anti-example sentence it reports the `1,500–3,500 words` target.
- [x] AC2. Every must-RED fixture in the Guard Contract harness rows yields a problem; every must-PASS fixture yields none.
- [x] AC3. plan SKILL.md has `### 0.8. Research Briefs: Coverage Questions, Not Word Counts` between `### 0.7.` and `### 1. Local Research`, whose body links `research-brief-coverage.md`, names tasks.md, and names the check before §1.7; work SKILL.md has `### Research Briefs: Coverage Questions, Not Word Counts` immediately before `### Phase 2.5`, whose body links the reference and carries its check clause.
- [x] AC4. The deepen-plan §4 template passes `lintBrief` and keeps `Task Explore:`; §4 links the reference and carries the §6 forward note; the fan-out Step B2 block carries the research-task instruction and Step B3 the check line.
- [x] AC5. The rendered `researchPrompt()` passes `lintBrief` with 2 questions for a two-question section and exactly 1 for a zero-question section; `coverageQuestions` and `openQuestions` are declared under `properties` and in no `required` array; the rendered `mergePrompt()` carries a fixture open question under `Open Questions`.
- [x] AC6. `python3 scripts/lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` passes, and `ceiling − wc -c` ≥ 50 for plan, work and deepen-plan SKILL.md.
- [x] AC7. `npx markdownlint-cli2` passes on every changed `.md` file.
- [x] AC8. Green after staging: `bun test` on `research-brief-coverage`, `components`, `plan-scope-check`, `plan-skeleton-checkpoint`, `observability-schema-parity`, `mandatory-wireframes-hardening`, `workflow-fidelity`, `harness-model-map`, `workflow-model-pins`, `harness-parity`, `harness-parity-tree`, `harness-tool-map`, `saturation-fallback` (all under `plugins/soleur/test/`), and `bash plugins/soleur/test/schedule-task-design.test.sh`. The PR body carries the mutation table. (`bash scripts/test-all.sh` runs as a Phase 5 verification step, not an AC: on a shared machine its outcome also depends on sibling runs holding the runner lock — `cq-ac-must-not-depend-on-concurrent-sessions`.)

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — plugin tooling change (skill prompt guidance and a
test-only linter). No UI surface, no user data, no infrastructure.

## Test Scenarios

- Given the reference template, when `lintBrief` runs, then ≥ 1 question, 0 length targets, `asksCoverageList` true (unit).
- Given each must-RED / must-PASS fixture, when `lintBrief` runs, then flagged / not flagged (unit, table-driven).
- Given plan, work and deepen-plan SKILL.md and the fan-out reference, when the wiring tests run, then each pinned section, placement and check-clause token holds (unit, file-read).
- Given `researchPrompt` evaluated from the workflow source with `planPath` injected, when linted, then 2 questions for a two-question section and 1 for a zero-question section (unit).
- Given the schema literals evaluated from the workflow source, then the two optional fields are declared and not required; given `mergePrompt` rendered with one open question, then it appears under `Open Questions` (unit).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or
  omits the threshold will fail `deepen-plan` Phase 4.6.
- plan, work and deepen-plan SKILL.md sit 11–66 B under their ceilings and sibling branches
  in this run also edit plan/work. Leave ≥ 50 B free, measure after each edit, never raise a
  ceiling here.
- deepen-plan §4: replace lines 268–278 (352 B) only; line 280 ("Also use Context7 MCP…")
  stays. Removing the `<thinking>` block must also remove its blank line (MD012).
- `researchPrompt()` reads top-level `planPath`; `mergePrompt()` reads `planPath`, `outPath`,
  `inPlace` — the `new Function` wrappers inject them.
- `workflow-model-pins.test.ts` counts every raw model-colon token in the workflow file; new
  prompt text must not contain one.
- harness-parity suites enumerate with `git ls-files`: stage new files before running them.
- `work` §Phase 2.5 heading is a retired-rule breadcrumb (`#phase-25`); the new section goes
  before it, never renaming it.

## Plan Review Revisions

Panel: `soleur:engineering:review:dhh-rails-reviewer`,
`soleur:engineering:review:kieran-rails-reviewer`,
`soleur:engineering:review:code-simplicity-reviewer`, and `soleur:engineering:cto` (named
panel, devex lens). Threshold `none`, so no architecture-strategist / spec-flow escalation.
The simplification axis (DHH, simplicity, CTO) and the correctness axis (Kieran) fired on the
same machinery (coverage CLI, census, `coverageGaps` and its bookkeeping), so per the
plan-review rule the machinery was deleted rather than fixed; most of Kieran's must-fix
findings (two output formats for a JSON agent, question-list drift between prompt and
checker, vacuous `.md` mode, type-union schema risk, failure-mapping, merge gaps for
unresearched sections, not-found projection, fan-out CLI) lived in that machinery and
dissolved with it. All decisions are eng-panel Mechanical (simplify/correctness, no operator
scope dropped), auto-applied; nothing persisted to `decision-challenges.md`.

| Finding | Source | Disposition |
|---|---|---|
| Cut coverage CLI, stdin, `.md` mode; prose coverage check | DHH, simplicity, CTO ruling | Applied |
| Cut spawn-site census (bare-token key; misses real spawns) | DHH, simplicity, CTO ruling | Applied |
| Minimal workflow change: optional fields + `openQuestions` to merge; cut `coverageGaps`, `failedResearch`, `fallbackSections`, cap, stamping | DHH, CTO ruling; simplicity (partial) | Applied |
| Linter: two regex families + structural checks; skip question lines except quantifier+unit | DHH, simplicity, CTO condition, Kieran hole | Applied |
| Linter as importable lib, not a skill-called CLI | CTO, DHH | Applied |
| plan pointer must precede the §1 spawns and cover tasks.md | CTO, Kieran F5 | Applied (§0.8 placement + mutation row 9) |
| deepen-plan byte region is 352 B, keep the Context7 line, MD012 on the trim | Kieran F3 | Applied |
| Parse step writing questions is judgment under a `standard` pin | Kieran F10 | Applied: STEP 3 extracts open questions from the section's own text; pin unchanged |
| `asksCoverageList` must accept the structured-output wording | Kieran F1 | Applied |
| Avoid model-colon tokens; stage before harness-parity; add harness-tool-map | Kieran | Applied (Sharp Edges, AC8) |
| `test-all.sh` result depends on sibling lock holders | standing check `cq-ac-must-not-depend-on-concurrent-sessions` | Applied (verification step, not AC) |
| Drop the ≥ 50 B margin | simplicity | Not applied: the sharp-edges catalogue requires it and sibling branches edit the same files |

## Work Notes

- **Pre-existing defect fixed inline:** `deepen-plan.workflow.js` did not parse on `main` —
  the parse prompt's template literal carried unescaped backticks around `timeout 15s`
  (introduced by #8412), so the workflow port threw at load. Escaped, and pinned by a
  whole-file parse test in `research-brief-coverage.test.ts`.
- **Byte trims as measured:** plan 174 B free, work 80 B free, deepen-plan 58 B free
  (`lint-skill-body-budget.py --base "$(git merge-base origin/main HEAD)"` OK). To fit work,
  its pointer line carries "questions, no length target" and the check; "carry gaps as open
  questions" lives in the reference it links.
- **Mutation battery:** 14 rows (the 11 Guard Contract rows, split where a row had two
  mutations, plus the parse-defect reintroduction and the "Keep it under 800 words." row),
  14/14 RED, control and final GREEN, every restore verified with `cmp`.
- **Affected gate:** 282/292 selected suites passed. The 10 failures were re-run in isolation
  on HEAD and on a pristine `origin/main` worktree with identical results (sandbox lacks
  `hostname`; pty/`timeout` and gitleaks-message environment differences); none touch this
  diff.

## References

- Issue (number pending, filed by the coordinator): "Research agents get word-count targets"
  — a plan gave each research subagent a length target; the result missed key facts; fix by
  requiring coverage goals and a coverage check where plan/work brief research subagents.
- `plugins/soleur/AGENTS.md` §Workflow scripts; precedent for evaluating a workflow span in a
  test: `plugins/soleur/test/saturation-fallback.test.ts`.
- ADR-229 (skill body byte ratchet).
