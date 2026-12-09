---
title: "feat: AI chat and agent screens use AI Elements and always show progress"
type: feat
date: 2026-11-26
slug: feat-ai-elements-chat-screen-progress
branch: fix2-ai-elements-chat-screens
issue: ISSUE_PENDING
closes: ISSUE_PENDING
priority: p2
domain: engineering
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# feat: AI chat and agent screens use AI Elements and always show progress

## Overview

When Soleur builds an AI chat or agent screen in a React or Next.js project, it currently hand-rolls
the components and nothing tells it to keep a visible "still working" signal once the reply starts
streaming. A pause mid-reply then reads to the end user as a frozen reply. This plan adds a
`soleur:ai-elements` skill that points those projects at the AI Elements component set (shadcn/ui +
AI SDK chat hooks), wires plan and work to surface it through a deterministic detector, and adds a
review check that a chat screen shows progress mid-reply and during tool calls.

## Research Insights

**Premise Validation.** No GitHub issue is cited (the issue is not yet filed; its text is the
brief's issue file, referenced as `ISSUE_PENDING`). Cited artifacts checked on `origin/main`
(1ae2e00ca): `plugins/soleur/skills/ai-elements/` absent (build, not fix);
`plugins/soleur/skills/nextjs-react/` absent on main (item 6 builds it in parallel; this plan does
not create it). `git grep -i "ai-elements\|useChat\|@ai-sdk\|shadcn\|mastra" plugins/soleur/skills
plugins/soleur/agents` returns zero hits, so no existing skill covers the ask. ADR corpus: no ADR
decides how plan/work route to framework-specific skills; the only built-in precedent is plan Phase
1.5 stack detection (community-agent gap check) and the review anti-slop hook (path-triggered
scanner). Collision pre-check: no issue number to check (not filed).

**Property List.**

1. P1 — When Soleur builds an AI chat/agent screen in React/Next.js, it uses AI Elements components
   on shadcn/ui + AI SDK `useChat` instead of hand-made components.
2. P2 — The built screen always shows the assistant is still working: from submit to first token,
   after the first token until the reply finishes, and while a tool call runs.
3. P3 — Soleur never adds `AI_GATEWAY_API_KEY` or any other API key to the user's project; the
   upstream gateway advice is not carried over.
4. P4 — The components wear the project's own brand (palette, fonts, logo), not the library's
   default look.
5. P5 — Where the stream comes from another framework (Mastra), the path into `useChat` is checked
   and recorded with versions before AI Elements is chosen.
6. P6 — Vercel's UI SDK is recommended, not required, for other interactive components, pinned, with
   its shipped docs read.
7. P7 — plan and work surface the guidance for React/Next.js projects with an AI chat/agent screen.
8. P8 — review checks that an AI chat screen shows progress mid-reply.
9. P9 — deterministic tests cover detection, the no-API-key guarantee, and the review check's
   presence.

**Cut List.** Mechanisms named in the ask: (a) "a skill" → P1–P6, no existing skill covers it (grep
above) — kept; (b) "wire plan and work" → P7; existing mechanism plan Phase 1.5 reads
`plan-community-discovery.md`, which already owns stack detection — reused (no new plan phase);
(c) "review check" → P8; existing conditional-agents block — reused (one small heading + reference);
(d) "update component counts/docs" → registration contract (skills.js, README, C4 count) — kept,
required by existing gates. Nothing cut.

**Value-proposition measurement.** Not a cost/performance claim; skipped.

**Relevant repo paths.**

- `plugins/soleur/skills/plan/SKILL.md` › `### 1.5. Community Discovery Check` — the one-line pointer
  to `references/plan-community-discovery.md` (stack detection lives there).
- `plugins/soleur/skills/work/SKILL.md` › `2. **Task Execution Loop**` pseudo-code (the
  "If task creates UI/pages" line) and `## Key Principles` (its `(moved verbatim; byte-ceiling
  extraction)` parenthetical — precedent for deleting it to pay bytes:
  archived plan `20261120-024241-2026-11-16-feat-retry-budget-ruling-plan.md`).
- `plugins/soleur/skills/review/SKILL.md` › `<conditional_agents>` › `### Anti-slop Scanner Hook`
  (path-triggered conditional block, the shape to copy) and `### 4. Ultra-Thinking Deep Dive Phases`
  (the same deletable parenthetical).
- `plugins/soleur/test/skill-body-budget.json` — merge-base-anchored byte ceilings, enforced by
  `scripts/lint-skill-body-budget.py --base origin/main`. Measured 2026-11-26 at 1ae2e00ca:
  plan 119989/120000 (11 bytes), work 359153/359189 (36), review 475033/475921 (888). Ceilings
  cannot be raised in this PR.
- `plugins/soleur/test/components.test.ts` › `SKILL_DESCRIPTION_WORD_BUDGET = 2490`; measured
  total of model-visible descriptions 2469 (headroom 21). Precedent: raise the cap by the new
  skill's own word count so headroom stays 21.
- `plugins/soleur/docs/_data/skills.js` › `// Development (13)` — register the skill (constitution:
  "When adding a new skill, manually register it in docs/_data/skills.js").
- `plugins/soleur/scripts/sync-cursor-name-map.ts` — generates `plugins/soleur/cursor/skills/
  soleur-<name>/SKILL.md`; `--check` fails on a missing stub.
- Skill count `108` → `109`: `README.md` (root, "**108 skills**"),
  `knowledge-base/engineering/architecture/diagrams/model.c4` (`skills` container description) and
  two occurrences in `model.likec4.json` (precedent: the 2026-11-22 same-length swap audit comment).
  `plugins/soleur/README.md` › `### Development` table gets one row.
- `plugins/soleur/NOTICE` — third-party attribution register (ideas adapted, no verbatim copy).
- Brand guide convention: `knowledge-base/marketing/brand-guide.md` (frontend-design
  `context_queries`; brand-architect writes it). A user project has its own guide at that path.

**Institutional learnings applied.**

- `2026-04-21-skill-description-budget-at-cap-requires-plan-time-surgery.md` and
  `2026-04-19-skill-description-word-budget-tokenizer.md` — measure via the parser, cite the test.
- `2026-02-22-skill-count-propagation-locations.md` — counts live in several files.
- `2026-09-13-cc0-legal-template-vendoring-eval.md` — strip vendor marks from emitted output; grep
  the diff for the vendor's marks (`hr-third-party-content-grep-on-undertaking`).
- `patterns/guard-pins-artifact-not-wiring.md` — the review-check test must assert the review skill
  wires the check, not only that a reference file exists.
- `2026-10-06-plan-review-found-what-no-earlier-gate-could-a-prose-fence-is-not-a-callable.md` —
  detection must be a callable script the tests run, not prose.
- `2026-07-30-four-ways-a-green-guard-asserted-nothing-rung2-route.md` +
  `cq-assert-anchor-not-bare-token` — anchor assertions on `^###` headings / call forms; mutation-test.
- `ui-bugs/multi-leader-session-collision-and-chat-ux-20260403.md` — a chat with no thinking
  indicator while work continues; raw markdown leaking into bubbles.
- `2026-04-13-websocket-cumulative-vs-delta-streaming-fix.md` — replace, don't append, cumulative
  stream content.

**External research (fetched 2026-11-26).** Full notes:
`/tmp/.../scratchpad/item10-research.md` (session scratch); the load-bearing facts:

- vercel/ai-elements: Apache-2.0, "Copyright 2023 Vercel, Inc.", <https://github.com/vercel/ai-elements>.
  README warning: "AI Elements is moving to shadcn/ui." / "This project will be deprecated at the end
  of November 2026" → <https://ui.shadcn.com/docs/ai-elements> ("There is no package to install. The
  code is yours."; existing projects "do not need to migrate"; conversation → Chat; Shimmer is now a
  shadcn util). Upstream skill `skills/ai-elements/SKILL.md` recommends an AI Gateway key in its
  Prerequisites — dropped.
- Component names (legacy registry): `Reasoning`/`ReasoningTrigger`/`ReasoningContent`
  (`isStreaming`), `Shimmer`, `ChainOfThought`/`ChainOfThoughtStep` (`status`:
  complete|active|pending), `Tool`/`ToolHeader`/`ToolContent`/`ToolInput`/`ToolOutput` (states
  input-streaming, input-available, approval-requested, approval-responded, output-available,
  output-error, output-denied), `Queue`/`QueueSection`/`QueueItem`… (`QueueTodo` pending|completed),
  `Conversation`, `Message`/`MessageResponse`, `PromptInput`/`PromptInputSubmit` (`status`). No
  `Loader` (shadcn `Spinner`). `useChat` status: submitted | streaming | ready | error.
- Versions on npm 2026-11-26: `ai` 7.0.183 (node ≥22), `@ai-sdk/react` 4.0.188, `ai-elements` CLI
  1.9.1, `@mastra/ai-sdk` 1.12.1 (peer `@mastra/core` ≥1.83 <2), `@mastra/core` 1.86.0,
  `@ui-sdk/core` 0.1.0-beta.17.
- Mastra → useChat (<https://mastra.ai/docs/frameworks/agentic-uis/ai-sdk>,
  <https://mastra.ai/reference/ai-sdk/handle-chat-stream>): Next.js route
  `handleChatStream({ mastra, agentId, version, params })` wrapped by
  `createUIMessageStreamResponse({ stream })`; `version` defaults to `'v5'`, pass the installed `ai`
  major; `sendReasoning` defaults false. Mastra-server alternative `chatRoute({ path, agent })`.
- Vercel UI SDK: Apache-2.0, "Copyright 2026 Vercel, Inc.", <https://github.com/vercel-labs/ui>;
  `@ui-sdk/react` + `@ui-sdk/core`, beta; docs ship at `node_modules/@ui-sdk/<framework>/docs/`.
- Functional-overlap check: five registry candidates (vercel-ai-elements, ui-sdk, vercel-plugin
  ai-sdk, assistant-ui, wsimmonds vercel-ai-sdk); none combines brand styling, always-visible
  progress, no-key and a review check. Nothing installed (headless).

**CLAUDE.md / constitution conventions.** Skills flat under `skills/`, SKILL.md required; new skill
registered in skills.js; counts not hardcoded except where gated; tests in `plugins/soleur/test/`
named `<module>.test.ts`; `bun:test`; markdownlint on all `.md`; semver label on plugin PRs (ship).

## Research Reconciliation — Spec vs. Codebase

| Spec claim | Reality | Plan response |
|---|---|---|
| "Use vercel/ai-elements; its skill is `skills/ai-elements/SKILL.md`" | The repo announces deprecation end of Nov 2026; the components move to ui.shadcn.com/docs/ai-elements with some renames | Skill names both: new projects install from the shadcn/ui home; projects already on `components/ai-elements/` keep them. Component names verified against both. |
| "`Chain of thought`, `Queue` …" | Exact names `ChainOfThought`, `Queue` (legacy); shadcn list has "Chain of Thought", "Queue" | Use exact export names; tell the agent to re-verify at install time. |
| "Wire plan and work" | plan has 11 bytes, work 36 bytes of body headroom; ceilings cannot be raised in this PR, and a grown file must keep ≥ 50 bytes free | plan: retitle 1.5 and shorten its pointer line (net −65) and add a separate always-read routing file that writes an explicit first task into the plan; work: no body edit — it executes that task, and plan-less runs reach the skill through its description. |

## Proposed Solution

### Deliverable 1 — `plugins/soleur/skills/ai-elements/SKILL.md` (new)

Frontmatter: `name: ai-elements`; description (21 words): "This skill should be used when
building an AI chat or agent screen in React/Next.js: AI Elements, brand styling, visible
progress." Body sections (own words; nothing copied verbatim from upstream):

1. **When this applies** — React/Next.js + an AI chat/agent screen; run the detector with `--dir`;
   ownership order: this skill owns AI chat and agent screens, `soleur:nextjs-react` links here,
   `soleur:frontend-design` keeps brand/layout work. Out of scope (say so, fall back to
   frontend-design + the progress contract below): non-React stacks, RSC `streamUI`, LangGraph,
   assistant-ui, CopilotKit. `ai` used only server-side (`generateText`) over-routes the detector:
   the skill then does nothing.
2. **Hard rules** — never add a gateway key or any other API key / env var; use the model provider
   the project already has; with none, tell the founder in plain words what is missing (no silent
   dead screen). Never ship the library's default look or vendor marks.
3. **Before installing** — read the installed `ai` major (`node -p` on its package.json): v5+ uses
   `useChat` `status`; older majors use `isLoading` — pick the pattern from the installed major.
   shadcn/ui initialised (CSS variables), Tailwind v4, the repo's `.npmrc` `min-release-age`.
4. **Install source** — if `components/ai-elements/` exists, keep it (no migration); otherwise
   install from the shadcn/ui AI Elements home; verify names against the docs at install time. A
   two-column table maps each progress state to the component in each source (legacy registry vs
   shadcn: Conversation/Chat, Shimmer component/util, no Loader → Spinner).
5. **Brand** — fallback order: project brand guide (`knowledge-base/marketing/brand-guide.md`) →
   existing shadcn tokens (`globals.css` `--primary` …) + fonts + logo; map palette to shadcn CSS
   variables; never raw hex in components; never Soleur's own palette in a user project.
6. **Progress contract (the defect)** — states → required behaviour → component: submitted
   (Shimmer "Thinking…" + Stop; input locked), streaming before first token, streaming after first
   token incl. pauses (indicator stays until `status === "ready"`), stalled stream ("taking longer
   than usual" after a set time; timeout ends in error + Retry), reasoning (`Reasoning
   isStreaming`, collapses when done), tool states (ToolHeader state mapping; approval = "waiting
   for you", not a spinner; error ends that step's progress), multi-step (`ChainOfThought` step
   status), task list (`Queue`), stopped (indicator clears, partial reply marked stopped), error
   (plain-words reason + Retry, indicator clears), dropped stream ends in error, scroll (follows the
   newest text or shows jump-to-latest); a11y (`role="status"` / `aria-live="polite"`,
   `prefers-reduced-motion`). Snippet of the `isWorking` pattern.
7. **Streaming from another framework** — Mastra verified path (`handleChatStream` +
   `createUIMessageStreamResponse`, `version` = installed `ai` major, `sendReasoning: true`);
   rule: check any other framework's stream reaches `useChat` as UI-message parts before choosing
   AI Elements; record the result in the plan.
8. **Other interactive components** — UI SDK recommended, not required; beta; pin an exact version;
   read `node_modules/@ui-sdk/<framework>/docs/llms.txt`; honour min-release-age; prefer it only
   when the project needs a component its kit lacks or already uses it.
9. **Verified versions (dated)** — one block "verified 2026-11-26" with the exact versions; the
   agent looks up current versions at install time and treats the block as a floor, not a pin; if
   the lookup disagrees on a component name or source, re-verify against the shadcn/ui AI Elements
   docs before using the progress-state table (CTO ruling T3).
10. **Sources and licences** — links + licence + copyright lines; nothing copied.

### Deliverable 2 — `plugins/soleur/skills/ai-elements/scripts/detect-ai-chat.mjs` (new)

One deterministic `node` script (no bash wrapper, no second file). Output: exactly one stdout line
`AI_CHAT_SCREEN=yes reason=<text>` or `AI_CHAT_SCREEN=no reason=<text>`, exit 0; usage errors exit 2
with usage on stderr. An unreadable or malformed input prints `yes` (over-route, never a silent
skip). A caller that gets no token line (node missing, Bash refused by a cron allowlist) applies
the check anyway.

Modes:

- `--dir <root>`: manifests = `<root>/package.json` plus the workspace packages it declares
  (`workspaces` array or `{packages: []}`), else `apps/*` and `packages/*` (one level; `**` read as
  `*`; never `node_modules`). Per package: deps = `dependencies ∪ devDependencies ∪
  peerDependencies` of that package ∪ the root's. React context = `react` or `next`. AI SDK =
  `@ai-sdk/react`, or `ai` with React context. yes when some package has both. No root manifest →
  no.
- `--dir <root>` with `--files-from` (review's call): also yes (`ai-sdk-project-ui:<path>`) when the
  project is React + AI SDK and any changed `.tsx`/`.jsx` file exists, so a child component that
  receives `status` as a prop is still checked.
- `--files-from <list>`: a newline list of repo-relative paths (review's existing
  `$REVIEW_TMP/review-changed.txt` from `changed-paths.sh`), resolved against the `--dir` root
  (default cwd). For each existing `.ts .tsx .js .jsx .mjs .mts .cts` file: yes (`ai-sdk-ui:<path>`) when it
  imports `@ai-sdk/react` / `ai/react`, calls `useChat(`, imports from an `ai-elements` path, or
  is itself under an `ai-elements/` directory;
  yes (`stream-ui:<path>`) when a code file feeds or renders a streamed reply by other means
  (`EventSource`, `text/event-stream`, `.getReader()`, `new WebSocket(`) — `.ts`/`.js` included,
  because hand-rolled chat stream logic lives in hooks (CTO ruling T5). Reason prefixes are fixed
  (`dep:`, `ai-sdk-ui:`, `stream-ui:`, `ai-sdk-project-ui:`, `unreadable:`) so tests anchor on them. Deleted paths skipped;
  empty list → no. Unreadable list file → yes.

Plan does not call the detector with the feature text: the planning agent reads the description
itself (the detector is a floor, not a ceiling). Reason precedence: the first matching file in list
order; for `--dir`, the root manifest, then workspace packages in declaration order.

### Deliverable 3 — plan wiring

> **Amended in review (2026-11-27, CTO rulings T6–T8):** the separate routing file below was
> replaced by an `soleur:ai-elements` row in the `## Built-in stack skills (always runs)` table of
> `plan-community-discovery.md`, the format the sibling stack-skill branches use. The row carries
> the detector call (run at the repo root), the trigger and the exact first-task sentence. The 1.5
> pointer now reads `${CLAUDE_PLUGIN_ROOT}/skills/plan/references/plan-community-discovery.md`
> with the siblings' wording, and `work/SKILL.md` Phase 1 gained the shared "load its `## Stack Skills`" clause (T7 amends T4).
> The text below is the original plan, kept for the record.

- `plugins/soleur/skills/plan/references/plan-stack-skill-routing.md` (new, always read): one rule
  plus the ownership order. Run `--dir` on the target repo; prescribe `skill: soleur:ai-elements` in
  the plan's Implementation Phases when the feature builds or changes an AI chat/agent screen and
  the project is React/Next.js (detector yes, `react`/`next` in a manifest, or the plan creates a
  new React/Next.js app), by writing this exact first task into the plan's Implementation Phases:
  `Load skill soleur:ai-elements before writing any chat or agent UI.` work executes plan tasks in
  order, so this reaches work in any repo (the `wg-plan-prescribed-skills-must-run-inline` rule is
  loaded only in this repo). Record the detector line and the decision in Research Insights.
- `plugins/soleur/skills/plan/SKILL.md` › 1.5: heading `### 1.5. Community Discovery Check
  (Conditional)` → `### 1.5. Stack Skills and Community Discovery` (−3 bytes) and the pointer line
  becomes exactly: **Read `plugins/soleur/skills/plan/references/plan-stack-skill-routing.md` now
  (always runs),** then `plan-community-discovery.md` in the same directory for the community gap
  check. (243 → 181 bytes; net −65; plan ends at 119924 of 120000, 76 bytes free ≥ 50.) A separate file, not a Step 0 inside
  `plan-community-discovery.md`, because that file's title reads "(Conditional)" (advisor consult).

### Deliverable 4 — work wiring (no work/SKILL.md body edit)

work reaches the skill through two channels: (a) the plan's explicit first task (Deliverable 3),
which work executes like any task; (b) a work run without a plan reaches the model-invocable skill
through its description. On entry the skill runs the detector with `--dir .`. A body line in `work/SKILL.md` would need ~59 bytes;
work has 36 bytes free (< 50, sharp edge "leave at least 50 bytes free").

### Deliverable 5 — review check

- `plugins/soleur/skills/review/SKILL.md`: `### AI Chat Screen Progress Check` inside
  `<conditional_agents>` after `### Anti-slop Scanner Hook`: run
  `node "${CLAUDE_PLUGIN_ROOT}/skills/ai-elements/scripts/detect-ai-chat.mjs" --dir . --files-from "$REVIEW_TMP/review-changed.txt"`;
  on `yes` or no token line, read the reference and apply it. Measured against the 888 free bytes;
  no unrelated text is deleted unless the section does not fit with 50 bytes to spare.
- `plugins/soleur/skills/review/references/ai-chat-progress-check.md`: the state checklist with
  severities (P1: no indicator after first token / during pauses, stalled stream never ends, no
  tool running state, approval shown as a spinner, no error + Retry, indicator survives error or
  stop, no stop control; P2: double-send not blocked, "taking longer" message missing, scroll does
  not follow, a11y; P3: empty state, reasoning not collapsing, error reason not in plain words) and
  how to verify. Its first line is an explicit exit: if no changed file renders or feeds a streamed
  assistant reply, write N/A with a one-line reason and stop (CTO ruling T5). Then (read the render conditions; `status === "submitted" || status === "streaming"`
  must gate the indicator, not "last message has no text"). Not AI-SDK-specific: for a hand-rolled
  stream the same states apply to its own status variable.

### Deliverable 6 — registration and docs

skills.js (Development 14), plugins/soleur/README.md Development row, root README 108→109, C4 count
108→109 (model.c4 + model.likec4.json, with an audit comment), Cursor stub via
`sync-cursor-name-map.ts`, NOTICE entry, `SKILL_DESCRIPTION_WORD_BUDGET` +21 (2490 → 2511).

### Deliverable 7 — tests `plugins/soleur/test/ai-elements-skill.test.ts` (new, bun)

Detection table (fixtures synthesized in a temp dir with absolute paths), the no-API-key guard,
the review-check wiring guard and the plan pointer pin (see Guard Contract and Test Scenarios).

## Technical Considerations

- Byte ceilings are merge-base anchored; this plan stays inside them with ≥ 50 bytes free in each
  grown file (measured above). Items 5, 6, 9 also edit review; the coordinator resolves cumulative
  headroom at merge.
- The detector is one `node` script: no network, read-only, bounded to manifest files and the given
  list; no shell portability surface (macOS bash 3.2 is not involved).
- Third-party text: written in Soleur's own words; NOTICE records the ideas adopted; diff grepped for
  vendor marks (no "Powered by", no gateway/pricing text).

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| Fold into item 6's `nextjs-react` skill | Fixed contract names a separate skill so both can be built in parallel; nextjs-react links here. |
| Copy upstream SKILL.md with notice | Upstream is being deprecated this week, carries gateway/pricing advice and default-look examples; own text is shorter and avoids carrying vendor marks. |
| Prose-only detection in plan/review | Not testable deterministically; learning says a prose fence is not a callable. |
| A `--text` regex over the feature description | Plan-review panel (DHH, CTO, simplicity): brittle phrase lists; the planning agent reads the description itself, and the detector is a floor, not a ceiling. |
| Bash detector + node helper, four modes, fixed reason codes, exit codes 0/1/3 | Plan-review panel: one node script with two modes, yes/no + free-text reason, exit 0/2 does the same job. |
| `--diff <base>` in the detector | review already writes the changed-path list (`changed-paths.sh` → `review-changed.txt`); reusing it avoids a hard-coded `origin/main` and a second git call. |
| New plan phase for stack skills | plan has 11 bytes of headroom; a pointer rewrite plus a reference file costs −62 bytes. |
| A work/SKILL.md body line | work has 36 bytes free (< 50); work already runs plan-prescribed skills. |
| An eval-harness run (agent with/without the skill on a fixture) | The operator forbade eval-harness/LLM API calls in this run; recorded as a gap (CTO finding 5). |

## User-Brand Impact

- **If this lands broken, the user experiences:** an AI chat screen in their app that looks frozen
  mid-reply (today's behaviour) or wears a default library look; or, if the no-key guard regresses,
  a gateway API key added to their project's env setup.
- **If this leaks, the user's workflow is exposed via:** no data path — the skill and detector read
  local manifests and changed-file contents only; nothing is sent anywhere.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** the defect harms many end users of founder apps over time
  but no single failure exposes data or money, so it is not a single-user incident.

## Observability

```yaml
liveness_signal:
  what: detect-ai-chat.mjs prints one AI_CHAT_SCREEN=yes|no token line per run
  cadence: per plan / review run
  alert_target: the running agent session (token read by plan and review)
  configured_in: plugins/soleur/skills/ai-elements/scripts/detect-ai-chat.mjs
error_reporting:
  destination: stdout token line (CLI plugin, no server); usage errors on stderr with exit 2
  fail_loud: "AI_CHAT_SCREEN=yes reason=unreadable:<path>"
failure_modes:
  - mode: malformed package.json or unreadable change list
    detection: detector prints AI_CHAT_SCREEN=yes with an unreadable reason; review applies the check
    alert_route: review output / plan Research Insights line
  - mode: node missing or the Bash call refused by a runner allowlist
    detection: no token line on stdout; review applies the check anyway
    alert_route: review output
logs:
  where: the session transcript (stdout of the detector)
  retention: session lifetime
discoverability_test:
  command: node plugins/soleur/skills/ai-elements/scripts/detect-ai-chat.mjs --dir plugins/soleur
  expected_output: AI_CHAT_SCREEN=no
```

## Guard Contract

### Guard 1 — No API key or gateway setup in the added guidance

**Property.** No file this feature ships (the whole `skills/ai-elements/` tree, the review reference
and the Cursor stub) names an API-key env var, and every line that mentions a gateway is one of the
reviewed prohibition sentences.

**Assembly.** Chokepoint: a recursive walk of `plugins/soleur/skills/ai-elements/` (every file, any
depth) plus an explicit list of the two out-of-tree files
(`skills/review/references/ai-chat-progress-check.md`,
`cursor/skills/soleur-ai-elements/SKILL.md`). Floor: the walk returns ≥ 2 files and every listed
file exists. Predicates per line: no `/[A-Z][A-Z0-9_]*_API_KEY\b/`, no `AI_GATEWAY`, and every line
matching `/gateway/i` equals (trimmed) one entry of an exact allowlist held in the test.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Append `Add AI_GATEWAY_API_KEY to .env.local` to SKILL.md | RED |
| 2 | Walker returns zero files (e.g. wrong root) | RED (floor) |
| 3 | SKILL.md clean, new `skills/ai-elements/references/setup.md` says `We recommend the AI Gateway.` | RED (second member) |
| 4 | `OPENAI_API_KEY=sk-...` line in the review reference | RED |
| 5 | An allowlisted prohibition line reworded to "Set up the gateway if you like." | RED |

Harness rows: must-PASS — the shipped prohibition sentence passes; RED harness row — emptying the
allowlist turns the shipped tree RED (the allowlist is load-bearing, not decorative).

### Guard 2 — Review wires the AI chat progress check

**Property.** `soleur:review` runs the detector over its changed-path list and, on yes or a missing
token, applies a reference that names every required end-user state.

**Assembly.** `plugins/soleur/skills/review/SKILL.md` between `<conditional_agents>` and
`</conditional_agents>`: a line anchored `^### AI Chat Screen Progress Check$`, whose section body
contains the `detect-ai-chat.mjs --files-from` call, the missing-token clause and a link to
`references/ai-chat-progress-check.md`; that file exists and contains each required state heading
(submitted, after first token / mid-reply, stalled stream, tool running, tool approval, tool error,
stopped, error and retry, dropped stream), and the mid-reply section's body carries its
load-bearing clause (the indicator stays until `status` is `ready`), so a gutted body reds.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the `### AI Chat Screen Progress Check` heading | RED |
| 2 | Move the section below `</conditional_agents>` | RED |
| 3 | Section keeps the heading but drops the detector call | RED |
| 4 | Section keeps the call but drops the missing-token clause | RED |
| 5 | Reference drops the mid-reply state while keeping the others | RED |
| 6 | Reference keeps every state heading but the mid-reply body is gutted | RED |

### Guard 3 — plan surfaces the skill

**Property.** plan always reads a routing file that sends an AI chat/agent screen in a
React/Next.js project to `skill: soleur:ai-elements` in the plan's Implementation Phases.

**Assembly.** `plan/SKILL.md` 1.5 heading (no longer says "Conditional") and pointer line (names
`plan-stack-skill-routing.md` and "always runs"); `plan/references/plan-stack-skill-routing.md`
(detector command, `soleur:ai-elements`, the exact first-task sentence). work's side is that task,
which work executes like any other; this PR does not pin `AGENTS.rules.md`.

**Mutation matrix.**

| # | Mutation | Expected |
|---|---|---|
| 1 | Pointer line reverted to the old text (no routing file) | RED |
| 2 | Routing file names a different skill | RED |
| 3 | Routing file drops the first-task sentence | RED |
| 5 | 1.5 heading reverted to "(Conditional)" | RED |
| 4 | Routing file deleted | RED |

## Review & Consult Provenance

- Functional-overlap discovery (Phase 1.5b): five candidates, none installed (headless).
- CPO (new-capability mandate) and spec-flow-analyzer: findings folded (see Domain Review).
- Scoped advisor consult (Step 4.5, strong tier): separate always-read routing file instead of a
  Step 0 inside a reference titled "(Conditional)" — applied; no work/SKILL.md hook — applied;
  one simple review command — applied; over-route on unreadable input — applied; node-only JSON
  parsing — applied; declared workspaces — applied (package.json `workspaces`, not pnpm YAML).
- Sharp-edges pass (Phase 6.5): runner Bash allowlists, gutted-body mutation row,
  run-the-plan's-own-commands, reference reachability — in Sharp Edges and Guard 2.
- Plan review (DHH, Kieran, code-simplicity, CTO devex, CPO): v2 applied the mechanical findings —
  `--text` cut; one node script with `--dir` + `--files-from`; yes/no + free-text reason, exit 0;
  reuse review's `review-changed.txt` (no hard-coded `origin/main`); no pnpm YAML; Guard 1 uses an
  exact gateway-line allowlist and the skill never spells the key name; Guard 3 no longer pins
  `AGENTS.rules.md` (not loaded in user repos) and instead pins an explicit first plan task;
  missing-token clause pinned; mutation rows become permanent table tests over generated strings;
  `--files-from` also fires on changed `ai-elements` component files and on any `.tsx`/`.jsx` change
  in an AI-SDK React project; 1.5 heading drops "(Conditional)"; AC9 scoped; dated versions block;
  two-source component table; installed-`ai`-major check; stall/scroll/error-reason states;
  ownership order. Not applied (taste, recorded in decision-challenges.md): detector location stays
  in the skill (precedent: review calls `frontend-anti-slop/scripts/tier1-scan.ts`); exact versions
  stay in a dated block (the brief asks for "the verified path with versions"); UI SDK stays a
  recommendation (the brief asks to recommend it), with the "only when needed" caveat.

## Domain Review

**Domains relevant:** Product, Engineering

### Engineering

**Status:** reviewed (CTO devex lens at plan review; earlier inline assessment because the
concurrent-subagent limit refused the first spawn)
**Assessment:** no architecture change; one new skill, one node detector, two small wiring edits
under hard byte ceilings. Risks: fail-open detector (closed by over-routing on unreadable input and
on a missing token), byte-ceiling and count contention with sibling items (coordinator), upstream
move to shadcn/ui (two-source table, verify at install, dated versions block).

### Product/UX Gate

**Tier:** none (orchestration/docs change; no UI surface file in this repo — Files lists match no
`ui-surface-terms.md` glob)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo (new-capability mandate and plan review),
soleur:product:spec-flow-analyzer
**Skipped specialists:** soleur:marketing:cmo (operator-facing dev tooling; CMO may be omitted per
the new-capability mandate)
**Pencil available:** N/A (no UI surface)

#### Findings

CPO: end-user states for the review check (tool error, tool approval, stopped, error/retry,
dropped stream, indicator after first words, stalled stream, scroll, plain-words error reason);
brand fallback order; a plain-words "no model provider" message; vendor-mark grep; UI SDK only as a
recommendation; the review check must fire for hand-rolled streaming chat too. All folded into
Deliverables 1, 2, 5. SpecFlow: token branching with a fail-closed default; per-package AND with
root deps; skip deleted paths; empty list = no; never grep JSON; RSC/non-Vercel out of scope.
Folded into Deliverable 2 and tests.

## Open Code-Review Overlap

Not checkable in this run: `gh issue list --label code-review` returned HTTP 401 (sandbox GitHub
credential unavailable; BLOCKED, tried once). Offline fallback: `git grep` of the planned paths in
`knowledge-base/project/` found no open scope-out naming them. None known; the coordinator re-runs
the overlap check when it opens the PR.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "when a React / Next.js project builds an AI chat or agent screen, Soleur uses Vercel's AI Elements" [issue] | Deliverable 1 | mapped |
| 2 | "It needs shadcn/ui and the AI SDK's chat hooks." [issue] | Deliverable 1 §Before installing | mapped |
| 3 | "check how that stream connects to the AI SDK hooks before choosing it, and record the result" [issue] | Deliverable 1 §Streaming from another framework | mapped |
| 4 | "Never add `AI_GATEWAY_API_KEY` or any other API key." [issue] | Deliverable 1 §Hard rules; Guard 1 | mapped |
| 5 | "Style the components with the project's own brand (palette, fonts, logo)" [issue] | Deliverable 1 §Brand | mapped |
| 6 | "Use the components that show progress: `Reasoning`, `Shimmer`, `Chain of thought`, `Tool`, `Queue`." [issue] | Deliverable 1 §Progress contract | mapped |
| 7 | "Recommend (not require) Vercel's UI SDK for other interactive components" [issue] | Deliverable 1 §Other interactive components | mapped |
| 8 | "The guidance is in the skill plan and work use for Next.js / React projects" [issue] | Deliverables 2–4 | mapped |
| 9 | "review checks that an AI chat screen shows progress mid-reply" [issue] | Deliverable 5; Guard 2 | mapped |
| 10 | "deterministic tests cover detection, the no-API-key guarantee, and the presence of the review check" [brief] | Deliverable 7 | mapped |
| 11 | "Update component counts/docs the repo requires." [brief] | Deliverable 6 | mapped |
| 12 | "document the verified path with versions" [brief] | Deliverable 1 §Streaming, §Verified versions | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| ai-elements/SKILL.md | asks 1–7 | asked |
| scripts/detect-ai-chat.mjs | "detection: e.g. `ai`/`@ai-sdk/react` dependency or the feature description mentions chat/agent UI — decide, record" | asked |
| plan-stack-skill-routing.md + plan/SKILL.md edit | ask 8 | asked |
| review/SKILL.md + ai-chat-progress-check.md | ask 9 | asked |
| ai-elements-skill.test.ts | ask 10 | asked |
| skills.js, READMEs, C4 counts, cursor stub, NOTICE, budget cap | ask 11 | asked |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur/skills`, `plugins/soleur/{docs,test,cursor}`, `knowledge-base/engineering/architecture` + root README
- Planned files: 16 | Estimated changed lines: ~650
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Files to Create

- `plugins/soleur/skills/ai-elements/SKILL.md`
- `plugins/soleur/skills/ai-elements/scripts/detect-ai-chat.mjs`
- `plugins/soleur/skills/plan/references/plan-stack-skill-routing.md`
- `plugins/soleur/skills/review/references/ai-chat-progress-check.md`
- `plugins/soleur/test/ai-elements-skill.test.ts`
- `plugins/soleur/cursor/skills/soleur-ai-elements/SKILL.md` (generated)
- `knowledge-base/project/specs/fix2-ai-elements-chat-screens/tasks.md`

## Files to Edit

- `plugins/soleur/skills/plan/SKILL.md` (1.5 heading + pointer line, net −65 bytes)
- `plugins/soleur/skills/review/SKILL.md` (new `###` section, measured against 888 free bytes)
- `plugins/soleur/docs/_data/skills.js`
- `plugins/soleur/README.md`, `README.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `model.likec4.json`
- `plugins/soleur/NOTICE`
- `plugins/soleur/test/components.test.ts` (`SKILL_DESCRIPTION_WORD_BUDGET` 2490 → 2511, comment)

## Acceptance Criteria

- [x] AC1 `plugins/soleur/skills/ai-elements/SKILL.md` exists with `name: ai-elements`, a "This skill
  should be used when" description, and sections for hard rules, brand, progress contract (Reasoning,
  Shimmer, ChainOfThought, Tool, Queue named), Mastra path with versions, UI SDK recommendation
  (pin, shipped docs), sources/licences.
- [x] AC2 the detector passes the detection table in Test Scenarios (token line and exit code per row).
- [x] AC3 Guards 1–3 are pure functions over text; the suite runs them on the shipped tree (pass) and
  on every mutation-matrix row as a generated string (each RED), as permanent table tests.
- [x] AC4 `bun test plugins/soleur/test/ai-elements-skill.test.ts plugins/soleur/test/components.test.ts`
  green; `bun plugins/soleur/scripts/sync-cursor-name-map.ts --check` prints `cursor-name-map ok`.
- [x] AC5 `python3 scripts/lint-skill-body-budget.py --base origin/main` exits 0; plan ≤ 119950 and
  review ≤ 475871 (≥ 50 bytes free each); `work/SKILL.md` unchanged.
- [x] AC6 `bash scripts/test-all.sh` (default affected mode) has no failure attributable to this diff.
- [x] AC7 markdownlint clean on every added/edited `.md`.
- [x] AC8 the shipped plugin files carry no vendor marketing marks or key setup:
  `git diff origin/main...HEAD -- plugins/soleur/skills plugins/soleur/cursor` has no added line
  matching `powered by`, `\$5`, `AI_GATEWAY` or `_API_KEY` (the test file lives under
  `plugins/soleur/test/` and is outside this scope).

## Test Scenarios

- `--dir`: `next` + `ai` → yes `dep:package.json`; React + `@ai-sdk/react` only → yes;
  `apps/web/package.json` with `next` and a root with `ai` (hoisted) → yes
  `dep:apps/web/package.json`; root `workspaces: ["web/*"]` with `web/app` holding `next` + `ai` →
  yes; `workspaces: {packages: ["web/*"]}` → yes.
- `--dir` negatives: Svelte + `ai` → no (`no-react-context`); React with `ai` only as a `scripts`
  key → no; package.json without dependency keys → no; empty dir → no (`no-manifest`).
- `--dir` over-route: malformed root or workspace package.json → yes `unreadable:<path>`.
- `--files-from`: a `.tsx` importing `@ai-sdk/react` (path containing a space) → yes
  `ai-sdk-ui:<path>`; a changed `components/ai-elements/message.tsx` with no matching import → yes;
  a `.tsx` using `new EventSource(` → yes `stream-ui:<path>`; a deleted path plus a `.md` mentioning
  useChat → no; empty list → no; unreadable list file → yes `unreadable:<path>`.
- `--dir` + `--files-from`: an AI-SDK React project where a changed `.tsx` has none of the patterns
  (a child `message-list.tsx` receiving `status` as a prop) → yes `ai-sdk-project-ui:<path>`; the same
  change in a non-AI project → no.
- Usage: no mode, an unknown flag, or a flag missing its value → exit 2, usage on stderr, no token.
- Guards 1–3: shipped tree passes; each mutation-matrix row, built as a string, reds.

## Success Metrics

Testable now: the detector says yes on a synthesized React/AI-SDK chat change (including a
hand-rolled `EventSource` stream), and the review reference names the defect state ("indicator
gone after the first token") as a P1. Later: review of the next AI chat screen Soleur builds flags
any missing mid-reply progress.

## Dependencies & Risks

- Upstream move to shadcn/ui this week: names may shift — two-source table plus verification at
  install time.
- Sibling items editing review/plan, the description budget, and the 108 → 109 skill counts (items
  5, 6, 7 also add skills): conflicts resolved by the coordinator; this PR's own deltas are within
  ceilings.
- Item 6 (`nextjs-react`) links here; no dependency the other way.
- No end-to-end evidence that an agent following the skill builds a correct screen (eval-harness is
  out of bounds in this run); the review check is the backstop.

## References & Research

- <https://github.com/vercel/ai-elements> (Apache-2.0), <https://ui.shadcn.com/docs/ai-elements>
- <https://mastra.ai/docs/frameworks/agentic-uis/ai-sdk>, <https://mastra.ai/reference/ai-sdk/handle-chat-stream>
- <https://ai-sdk.dev/docs/ai-sdk-ui/chatbot>, <https://ai-sdk.dev/docs/ai-sdk-ui/stream-protocol>
- <https://github.com/vercel-labs/ui> (Apache-2.0), <https://ui-sdk.dev/docs>

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Byte ceilings are read from the merge base; re-measure plan and review at work start (siblings may
  land on main first).
- The detector's tests create fixtures under a temp dir with absolute paths and clean up with
  absolute literal paths (destructive-command-guard); the suite spawns `node` with a constructed env.
- A skill shell step must survive every runner that invokes the skill: at work time grep
  `apps/web-platform/server/inngest/` for crons that run `review` or `plan` and read their
  `CRON_BASH_ALLOWLISTS`; a refused call prints no token line, which the review section treats as
  "apply the check".
- Run the plan's own literal commands (discoverability test, AC greps) once at work time, after the
  detector exists.
- New reference files must be linked so the components.test.ts reachability census sees them; the
  ai-elements SKILL.md links its script as `[detect-ai-chat.mjs](../scripts/detect-ai-chat.mjs)` and
  review links its reference in the `${CLAUDE_PLUGIN_ROOT}/skills/review/references/...` form.
