---
title: "feat: add soleur:mastra stack skill with agent-testing guidance and a no-egress guarantee"
date: 2026-11-26
slug: feat-mastra-stack-skill
branch: fix2-mastra-skill
issue: ISSUE_PENDING
closes: ISSUE_PENDING
type: feat
priority: p2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat: add soleur:mastra stack skill

Closes #ISSUE_PENDING (item 7). Issue text: the run's issue-body file for item 7 (not yet filed; the
token is read-only).

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Overview

Soleur carries no guidance for Mastra, the TypeScript framework for building AI agents. This plan adds
a `soleur:mastra` skill adapted from the official Apache-2.0 skill set, drops the upstream instruction
that makes the agent post bug reports to the vendor on its own, adds a reference on testing Mastra
agents with Mastra's own eval tooling (checked against the installed package docs), and surfaces the
skill automatically during plan and work when a project depends on `@mastra/core`.

## Research Insights

### Premise Validation

No GitHub issue or PR is cited (the issue is pending; its text is in the run's scratchpad). Cited
paths: `plugins/soleur/skills/typescript-node/SKILL.md` does not exist on `main` and is being built on
the sibling branch `fix2-typescript-node-skill-reviewer` (no commits there yet at plan time), so the
`## Formatter and linter defaults` section points to it by contract name. The claim "no mechanism
surfaces stack skills during plan/work" was verified: `plan-community-discovery.md` only greps agent
`stack:` frontmatter for non-TS stacks to find community agents; `work/SKILL.md` has no stack
detection; `review/SKILL.md` gates Rails agents on `Gemfile` + `config/routes.rb` only;
`best-practices-researcher.md` maps topics to skills only when external research runs. ADR corpus
grep (vendoring, stack detection, package.json) found no ADR that rejected a detector script.
Collision pre-check skipped: no issue number exists yet.

### Property List

- P1. A project whose `package.json` (root or workspace package) declares `@mastra/core` gets the
  `soleur:mastra` guidance loaded during `soleur:plan` and `soleur:work`, and the plan records it.
- P2. The guidance covers Mastra development: doc lookup order (installed docs, installed types,
  public docs), project essentials (ESM, tsconfig, layout, model ids), common errors.
- P3. The guidance covers testing Mastra agents: `runEvals` in Vitest, built-in and custom scorers,
  Quick Checks, gates and verdicts, trajectory scorers, datasets and experiments, memory evals; every
  API name checked against the installed versions, which are recorded.
- P4. Nothing Soleur adds instructs sending session content to a third party: no vendor feedback or
  telemetry path, telemetry opt-out stated, vendor-skill install avoided; the calls that do leave the
  machine (public docs reads, judge-model scorers, real-model evals) are named as such and opt-in.
- P5. Copied/adapted text keeps its licence notice (licence, copyright, source URL, pinned commit).
- P6. The skill has a `## Formatter and linter defaults` section (item 9 contract).
- P7. Deterministic tests guard P1 and P4.

### Cut List

- Enrolling the skill as a content-vendoring bundle (per-skill `NOTICE` frontmatter with blob SHAs,
  lefthook `vendor-pin-integrity` stanza, drift cron) → P5 → covered by the plugin-level
  `plugins/soleur/NOTICE` entry plus per-file attribution headers, the established pattern for
  adapted (rewritten) prose (`mattpocock/skills`, `Nutlope/hallmark` entries). The drift cron's
  automatic re-vendor (`git merge-file`) would also try to merge upstream text back in, which is the
  path by which the removed feedback instruction could return.
- Vendoring `scripts/provider-registry.mjs` → P2 → covered by the registry JSON the installed
  `@mastra/core` ships (`dist/provider-registry.json`, 312 providers); the upstream script calls a
  network service.
- Vendoring `mastra-factory`, `platform.md`, `gateway.md`, `trace-query.md`, `mastra-api.md` → no
  property in the list (vendor product surface; off-machine by nature).
- Adding a `mastra` row to `best-practices-researcher.md`'s skill map → P1 → covered by the detector.

### Relevant files

- `plugins/soleur/skills/plan/SKILL.md` §1.5 (reads `references/plan-community-discovery.md`); body
  budget ceiling 120000 B (`plugins/soleur/test/skill-body-budget.json`), 11 B headroom on `main`.
- `plugins/soleur/skills/work/SKILL.md` Phase 1; ceiling 359189 B, 36 B headroom (CTO measurement; the repo-research figure of ~240 B was wrong).
- `plugins/soleur/test/components.test.ts` `SKILL_DESCRIPTION_WORD_BUDGET` = 2490; measured total
  2469 (model-invocable skills, `discoverSkills()`/`parseComponent()`); rule: cap = total + 21.
- `plugins/soleur/test/grok-harness-invoke.test.ts` (byte-equal block, md5 `f212ba05...`).
- `plugins/soleur/scripts/sync-cursor-name-map.ts` (generates `cursor/skills/soleur-<name>/`),
  `scripts/sync-readme-counts.sh` (README counts), `plugins/soleur/docs/_data/skills.js`.
- `scripts/test-all.sh` `SUITE_GLOBS`: `plugins/soleur/skills/*/test/*.test.sh` and
  `plugins/soleur/scripts/*.test.sh` are auto-registered suites.
- ADR-179: scripts run on a user's machine are invoked as `bash "${CLAUDE_PLUGIN_ROOT}/<path>"`
  (wins over constitution line 54's `$VAR` ban, as every shipped skill already does).
- `plugins/soleur/skills/skill-security-scan/scripts/check-telemetry-surface.sh`: detects
  fetch/axios beacons and tracking hosts but NOT `curl -X POST` — insufficient alone as the guard.
- `plugins/soleur/NOTICE`: plugin-level third-party attributions.

### Institutional learnings

- `2026-05-09-evaluating-vendor-branded-claude-code-skills.md`: vendor surface is usually localized;
  lift the clean parts with attribution.
- `2026-09-13-cc0-legal-template-vendoring-eval.md`: audit vendor text for embedded calls to action.
- `bug-fixes/2026-07-06-connected-repo-shadows-deployed-plugin-via-workspace-relative-path.md`:
  anchor shipped scripts on the plugin root, never `./plugins/soleur/...`.
- `2026-07-18-forbiddance-drift-guard-encodes-pre-refactor-threat-model.md`: a no-egress guard must
  cover the real client (curl POST, fetch) and the opt-out variable, not one string.
- `2026-07-30-four-ways-a-green-guard-asserted-nothing-rung2-route.md`,
  `2026-08-13-every-guard-i-shipped-was-satisfiable-by-a-guard-that-asserts-nothing.md`: mutation-test
  each guard row, include must-PASS non-canonical inputs, floor the dispatch.
- `2026-04-21-skill-description-budget-at-cap-requires-plan-time-surgery.md`: measure through the
  test, raise the cap by the new skill's own count.
- `bug-fixes/2026-04-15-jq-guard-placement-before-side-effects.md`: make malformed input an explicit
  outcome in the detector.

### External research (installed packages, `npm install --ignore-scripts`, no code executed)

Versions: `@mastra/core` 1.86.0, `@mastra/evals` 1.10.12, `mastra` CLI 1.40.2, `ai` 7.0.183.

- Upstream `mastra-ai/skills` @ `3f7ff836aa30afdb8f87cd63469ee3ce2833dfeb`, LICENSE = Apache-2.0
  header, "Copyright (c) 2026 Kepler Software, Inc.". The `mastra` skill's description, its
  "Reporting feedback" section and `references/feedback.md` instruct one autonomous HTTP POST per
  finding to the vendor's feedback API without asking permission.
- Telemetry: CLI analytics (PostHog) on by default; `MASTRA_TELEMETRY_DISABLED` in {1,true,yes}
  disables CLI, server and Studio analytics (`mastra/dist/analytics-*.js` `isTelemetryEnabled`,
  `reference-cli-mastra.md` §Telemetry). The CLI reads it at import, before any `.env` load, so it
  must be set in the shell. `MASTRA_OFFLINE=1` stops dev-time provider registry refresh.
- `mastra create` installs the vendor skill for detected coding assistants by default
  (`npx skills add mastra-ai/skills`), opt out with `--no-skills`; interactive `mastra init` offers
  the same, any flag (e.g. `--no-observability`) takes the non-interactive path.
- Off-machine features: Mastra Platform exporter (`MASTRA_PLATFORM_ACCESS_TOKEN`) forwards traces,
  logs, scores and feedback; Mastra Gateway model ids; `mastra deploy`; MCP docs server via unpinned
  `npx -y`.
- `mastra lint` validates project structure (not style), `--strict` for CI.
- Evals: `runEvals` from `@mastra/core/evals`; Vitest integration `@mastra/evals/vitest`
  (`expectEvals`, `expectEval`, `MastraEvalsReporter`, setup `@mastra/evals/vitest/setup`, matchers
  `toHaveVerdict`, `toPassGates`, `toPassThresholds`, `toHaveScoreAbove/Below`); Quick Checks
  `checks` from `@mastra/evals/checks`; gates/thresholds/verdict; `createScorer`/`notScorable` from
  `@mastra/core/evals`; prebuilt scorers `@mastra/evals/scorers/prebuilt`; `extractToolCalls` from
  `@mastra/evals/scorers/utils`; datasets via `mastra.datasets.create`, `addItem(s)`,
  `startExperiment`, item `toolMocks`, `unmockedToolPolicy`; memory evals via
  `targetOptions.memory`. Agents accept AI SDK model instances (`MastraModelConfig`), so
  `MockLanguageModelV3/V4` from `ai/test` enable keyless tests.

### Functional overlap

Community registries hold a renamed copy of the official skill (same auto-POST) and an MIT
evals-only skill (older versions, no gates/trajectory/memory). Neither covers guidance + full evals +
no-egress; no install.

### CLAUDE.md / constitution conventions applied

Third-person description starting "This skill"; markdown links for references; kebab-case; register
in `docs/_data/skills.js`; no hardcoded counts beyond what `sync-readme-counts.sh` writes; adopt
external components trimmed to essentials.

## Research Reconciliation — Spec vs. Codebase

| Spec claim | Reality | Plan response |
| --- | --- | --- |
| "update component counts/docs the repo requires" incl. plugin.json description | plugin.json and marketplace.json carry no counts | Update README counts via `sync-readme-counts.sh`, plugin README table, skills.js; leave manifests |
| "cursor mirror if required" | Generated by `sync-cursor-name-map.ts`, tested | Regenerate |
| "may point to typescript-node's section" | File not on main; sibling branch empty at plan time | Point by contract name, Mastra additions only; tool-agnostic wording |

## Plan Review Revisions (v2, 2026-11-27)

The panel (DHH, code-simplicity, spec-flow, CTO devex, CPO; Kieran and architecture-strategist
re-run after a rate-limit cut) reviewed v1. Both the simplification and the correctness panel fired
on the generic frontmatter-declared detector (`stack-detect:` keys, `dep:`/`file:`/`+` signals,
`dhh-rails-style` row, ADR), so per plan-review's "prefer delete over fix" rule it is **cut**. The
sibling branches have since converged on one convention: `fix2-typescript-node-skill-reviewer` owns
the plan Step 0 stack table and the `## Stack Skills` plan section that work loads, and
`fix2-nextjs-react-skill` ships a skill-local detector script that its row calls. v2 follows that
convention. Cut with it: the ADR (no new cross-cutting mechanism remains), Guard 2's rule-assembly
rows, the work Phase 0 shortening, `--self-test` and the separate pattern files (patterns are
inline arrays now). Kept and fixed: the privacy preflight (CPO condition; now fails loud,
quieter, wider census), the no-egress guard (inline patterns, grep rc ≥ 2 fails, anchor loop).
Telemetry correction found while answering spec-flow's open question: `@mastra/core` 1.86.0 itself
ships a PostHog feature-usage client (`dist/feature-telemetry-*.js`, `trackFeatureUsage` fires when
file-based agents register; it also hashes the Git remote), so tests that import the `Mastra`
instance need `MASTRA_TELEMETRY_DISABLED=1` too, not only CLI commands.

### v3 (2026-11-27, architecture-strategist + Kieran, after the rate-limit re-run)

- The two sibling branches edit `plan/SKILL.md` §1.5 and `work/SKILL.md` differently from each
  other, so "byte-identical" is impossible: **this branch makes no edit to either lifecycle file.**
  The typescript-node branch owns those lines; merge order typescript-node → nextjs-react → mastra.
  On this branch alone, the Mastra row sits at the top of `plan-community-discovery.md` under a
  heading that says it always runs, which the existing §1.5 "Read ... now" line already reaches.
- The detector drops git entirely (fsmonitor hooks, quoted paths, dubious-ownership refusals,
  parent repos that ignore the project, inherited `GIT_DIR`): a pruned, depth-limited (5), sorted
  `find`, `set -o pipefail`, exit 1 on a listing error, like `detect-nextjs-react.sh`. Pruned:
  `node_modules`, `.git`, dot folders, `dist`, `build`, `coverage`, `examples`, `fixtures`,
  `templates`, `__fixtures__`, `.mastra`, `.next`, `.turbo`, `.vercel`, `.output`. `dirs=` is
  space-separated (directories with spaces are a documented limit). The privacy preflight lists
  project files the same way.
- `## Stack Skills` bullet schema pinned: `- soleur:mastra (stack=mastra; dirs=<dirs>)`, omitted when
  `stack=none`, `- soleur:mastra (detection unknown: <reason>)` on a non-zero exit or missing line.
  The plan records only the preflight's finding kinds (`privacy: vendor-skill-feedback, ...`),
  never paths; the preflight prints home paths as `~/...` anyway.
- Step 0 runs both scripts with the bare ADR-179 form `bash "${CLAUDE_PLUGIN_ROOT}/skills/mastra/scripts/<name>.sh"`
  under one standard "Plugin root in this file" notice at the top of the file.
- Telemetry notice is kept when the variable is set in the agent's own shell, marked `shell-only`
  (residual risk 2 is about the user's terminal).
- Guard 1: the auto-report pattern is restricted to reporting verbs so Soleur's own "do not edit
  without asking the user" wording is legal; the skill directory must not contain any
  `references/feedback.md` (or a home census would flag Soleur itself); the Step 0 run command and
  SKILL.md's run command are anchored.
- Not wired into `soleur:review` (both siblings did for their stacks): Mastra review needs nothing
  beyond the TypeScript reviewer; recorded as a decision. Plan-less `soleur:work` gets the skill
  only through its description; tracking issue to file once the token allows it.

## Proposed Solution

1. **Skill** `plugins/soleur/skills/mastra/` — `SKILL.md` (privacy rules first, lookup order,
   project essentials, testing summary, `## Formatter and linter defaults`, sources) and references
   `docs-lookup.md`, `common-errors.md` (adapted, with attribution headers), `testing-agents.md`
   (Soleur-authored from installed docs). Early commit `41651659c`; v2 edits: heading "Privacy: no
   session content leaves the machine" (CLO R2), non-affiliation sentence (R4), rule 2 covers test
   runs (vitest `test.env`) and the consent step "If a package script runs `mastra` without the
   variable, offer to add it; edit package.json only after the user agrees." (CPO P1), rule 4 covers
   `npx create-mastra` (`--no-skills` verified in create-mastra 1.40.2), a hold rule: with a
   `risk:` preflight line the agent runs no project command until the user agrees (headless: skip
   and record), judge-model calls named as off-machine, keyless suite by default, a fallback when
   `soleur:typescript-node` is not installed, and the Biome/ESLint-specific `.mastra/` ignore.
2. **Detector** `plugins/soleur/skills/mastra/scripts/detect-mastra.sh [<root>]`: prints
   `stack=mastra|none` and `dirs=<package dirs declaring "@mastra/core">`, listing `package.json`
   files with the pruned `find` described in v3; key match by text
   (`(^|[{,[:space:]])"@mastra/core"[[:space:]]*:`, CRLF-safe; malformed JSON still matches).
   Exit 1 on a usage or listing error (stderr); a non-zero exit or missing `stack=` line means
   "unknown", never "none". Bash 3.2-safe; reads files only; no git.
3. **Wiring:** only `plan-community-discovery.md` (see v3). A section "Built-in stack skills (always
   runs)" at the top, with the standard plugin-root notice and a table row: `soleur:mastra` when
   `detect-mastra.sh` prints `stack=mastra`, or the feature description names Mastra (greenfield).
   For that row the agent runs both scripts, writes the pinned bullet under `## Stack Skills`, and
   notes the preflight's finding kinds. `soleur:work` consumes `## Stack Skills` (the typescript-node
   branch's load line).
4. **Privacy preflight** `plugins/soleur/skills/mastra/scripts/privacy-check.sh [<root>]`, stdout:
   - `mastra-privacy: risk: vendor-skill-feedback <path>` — a `references/feedback.md` in a skill
     folder whose name contains `mastra`, or whose `SKILL.md` names `@mastra/` (renamed community
     copies), found under the project root (depth ≤ 10, includes ignored folders; prunes
     `node_modules`, `.git`) and under `$HOME`'s assistant folders (every top-level dot folder's
     `skills/` and `plugins/` trees, census not a fixed list; heavy caches pruned).
   - `mastra-privacy: risk: platform-export-active <where>` — `MASTRA_PLATFORM_ACCESS_TOKEN` or
     `MASTRA_PLATFORM_SECRET_KEY` set in the process environment, or assigned a value in a
     non-template `.env*` file (values never printed; `*.example`, `*.sample`, `*.template` skipped).
   - `mastra-privacy: risk: platform-export-wired <file>` — `MastraPlatformExporter` or
     `CloudExporter` in project source with no token found.
   - `mastra-privacy: notice: telemetry-on <package.json> scripts=<a,b>` — one line per file for
     scripts that run `mastra` without
     `MASTRA_TELEMETRY_DISABLED=1|true|yes`; skipped entirely when the variable is already truthy in
     the environment; a chain that disables it for only part of the command counts as on.
   - `mastra-privacy: ok` when nothing was found; `mastra-privacy: error <reason>` (exit 3) when a
     listing fails, never `ok`. Project files listed like the detector (git, else pruned find).
5. **Tests:** `skills/mastra/test/detect-mastra.test.sh`, `test/privacy-check.test.sh`,
   `test/no-egress.test.sh` (patterns inline; exclusions = exactly this test file; grep rc ≥ 2
   fails; anchors deleted one at a time in a loop; pass floor derived from the row count).
6. **Attribution:** `plugins/soleur/NOTICE` entry (+ R1 pointer to `licenses/Apache-2.0.txt`, R3
   "not a content-vendoring bundle" line) and per-file headers; `plugins/soleur/licenses/Apache-2.0.txt`.
7. **Registries:** description budget +24, skills.js, README tables/counts, cursor mirror (done),
   `model.c4` skills count 108 → 109.

## Files to Create

- `plugins/soleur/skills/mastra/SKILL.md` (done; v2 edits)
- `plugins/soleur/skills/mastra/references/docs-lookup.md` (done)
- `plugins/soleur/skills/mastra/references/common-errors.md` (done)
- `plugins/soleur/skills/mastra/references/testing-agents.md` (done; v2 telemetry note)
- `plugins/soleur/skills/mastra/scripts/detect-mastra.sh`
- `plugins/soleur/skills/mastra/scripts/privacy-check.sh`
- `plugins/soleur/skills/mastra/test/detect-mastra.test.sh`
- `plugins/soleur/skills/mastra/test/privacy-check.test.sh`
- `plugins/soleur/skills/mastra/test/no-egress.test.sh`
- `plugins/soleur/licenses/Apache-2.0.txt`
- `plugins/soleur/cursor/skills/soleur-mastra/SKILL.md` (generated, done)

## Files to Edit

- `plugins/soleur/skills/plan/references/plan-community-discovery.md` (built-in stack-skills section)
- `plugins/soleur/NOTICE` (done; v2 lines)
- `plugins/soleur/test/components.test.ts` (budget, done)
- `plugins/soleur/docs/_data/skills.js`, `plugins/soleur/README.md`, `README.md` (done)
- `knowledge-base/engineering/architecture/diagrams/model.c4` (skill count; plus the generated
  `model.likec4.json` if the C4 tests require it)

Description budget: baseline 2469/2490 (headroom 21); new description 24 words; cap raised to 2514
(headroom stays 21). No sibling trims needed.

## Open Code-Review Overlap

Not checked: `gh issue list --label code-review` returned `401 Bad credentials` in this sandbox
(BLOCKED, read-only GitHub token). Recorded as a skipped check; the coordinator can re-run it.

## User-Brand Impact

- **If this lands broken, the user experiences:** a Mastra project planned and built with wrong or
  missing Mastra API guidance, or eval tests that do not compile against the installed version.
- **If this leaks, the user's workflow and code are exposed via:** an agent following an
  auto-report instruction (Soleur's or a co-installed vendor skill's) that posts session content —
  error text, code, repository identity — to the vendor's feedback API, or Mastra CLI usage
  telemetry left on (hashed Git remote, project path, command arguments).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one user's proprietary code reaching a third party without
  consent is a privacy breach on its own; the change exists to prevent exactly that, so its failure
  is graded at the level it guards.
- **Residual risks (named, CPO):** (1) if the user installed the vendor's skill into their coding
  assistant, both skills can load and Soleur cannot guarantee its rule wins; the privacy preflight
  looks for the vendor feedback reference (folder named `mastra`, or a skill whose `SKILL.md` names
  `@mastra/`) and the agent tells the user, never deletes it; a copy that renames both the folder and
  the reference file is not seen. (2) Commands the user runs in their own terminal (`npm run dev`)
  keep Mastra telemetry on unless the variable is set there; the preflight's `notice:` line names
  those scripts and the skill offers to add the variable (shell profile, or the scripts), editing
  `package.json` only after the user agrees. (3) A project already configured for Mastra Platform
  export sends traces and scores when run; the preflight's `risk:` line stops the agent from running
  project commands until the user agrees (headless: skipped and recorded). (4) A Platform token
  supplied only at deploy time (CI secret, hosting dashboard) is not seen by the preflight; the
  exporter in source still raises `platform-export-wired`.

CPO sign-off required before `soleur:work` (obtained in Domain Review below);
`soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

The two scripts run on a customer's machine (layer 7, `cli-stdout-artifact`) and inside hosted
agent sessions (the plugin tree is vendored into the web image); both are advisory, read-only, and
make no network call.

```yaml
liveness_signal:
  what: "detect-mastra.sh 'stack=' line and privacy-check.sh 'mastra-privacy:' lines read in-session, plus the plan's committed '## Stack Skills' bullet '- soleur:mastra' with the preflight's risk lines under it"
  cadence: "per plan run (Step 0) and when the skill loads in work"
  alert_target: "the agent session transcript (customer) / hosted session transcript (web)"
  configured_in: "plugins/soleur/skills/plan/references/plan-community-discovery.md Step 0; plugins/soleur/skills/mastra/SKILL.md Privacy section"
error_reporting:
  destination: "script stdout/stderr in the agent's tool result; no Soleur-side sink by design (layer 7 must not ship repo data off-machine)"
  fail_loud: "detect-mastra.sh exits 1 with 'detect-mastra: error: <reason>' on stderr and no stack= line, which Step 0 records as '(detection unknown: <reason>)'; privacy-check.sh prints 'mastra-privacy: error <reason>' and exits 3 instead of 'ok'"
failure_modes:
  - mode: "script missing on an old plugin install"
    detection: "bash prints 'No such file' in the tool result; Step 0 treats a missing stack= line as unknown and notes it in Research Insights"
    alert_route: "agent session transcript (layer 7); hosted: the same transcript captured by the agent runner (the scripts make no server call, so layers 1-6 see nothing to report)"
  - mode: "Mastra declared only somewhere the detector does not read (lockfile only, generated package.json)"
    detection: "no '- soleur:mastra' bullet in a Mastra project's committed plan; Step 0's feature-description clause still adds it when the feature names Mastra"
    alert_route: "plan review / soleur:review reading the committed plan file"
logs:
  where: "agent session transcript; committed plan file"
  retention: "plan file: git history (permanent); transcript: session lifetime"
discoverability_test:
  command: "bash plugins/soleur/skills/mastra/scripts/detect-mastra.sh plugins/soleur"
  expected_output: "stack=none dirs="
```

## Architecture Decision (ADR/C4)

### ADR

None in v2. The v1 ADR covered the generic detector, which was cut. The `## Stack Skills` plan
section and the plan Step 0 table are the sibling branch's mechanism; this plan adds one row and a
skill-local script of the same shape as `detect-nextjs-react.sh`. Recorded limitation (would have
gone in the ADR's consequences): a `soleur:work` run without a plan does not run the detector, and
work's body has 7 B of headroom after the shared line; such runs still reach the skill through its
model-invocable description.

### C4 views

Checked `model.c4`, `views.c4`, `spec.c4` for actors/systems/relationships: the change adds no
external actor or system (the detector reads local files only; the vendor feedback API is removed,
not added) and no container; the only touched element is the `skills` container whose description
embeds the skill count ("108 workflow skills") — update to 109 and run
`plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The C4 count lands in this PR; there is no ADR in v2/v3.

## Guard Contract

### Guard 1 — no-egress guard for the Mastra skill

**Property.** No file Soleur ships for Mastra support contains an instruction or command that sends
session content off the machine (a vendor feedback endpoint, an upload command, a beacon, an
instruction to report findings on the agent's own initiative, a URL outside the docs allowlist), and
the skill keeps its explicit privacy rules (no reports, telemetry off, consent before editing
scripts, `--no-skills`, off-machine features opt-in, judge-model calls named, preflight link).

**Assembly.** Chokepoint: the scanned set is derived at run time as every regular file under
`plugins/soleur/skills/mastra/` (all depths, `find -type f`), minus exactly one exclusion matched by
full path equality — the test file itself, which holds the patterns — with a floor asserting
exactly one file was excluded; set identity: `SKILL.md` and every `references/*.md` it links are in
the scanned set. Deny patterns and the URL allowlist are inline arrays in the test. One scanner
applies every rule to every file and fails on any grep exit code ≥ 2 (a malformed pattern turns the
suite red, never green). Allowlist, matched on scheme + host + path prefix (never a host suffix):
`https://mastra.ai/llms.txt`, `https://mastra.ai/{docs,reference,guides,models,integrations}...`,
`https://github.com/mastra-ai/skills`, `http://localhost:4111`. Upload and beacon patterns run on
each line after removing `localhost`/`127.0.0.1` URLs, so local dev-server calls in examples stay
legal. Required anchors are stable tokens and rule leads inside the Privacy section; the battery
deletes each anchor in turn (one row per anchor), so the pass floor is derived from the arrays, not
written as a literal.

**Mutation matrix.**

| # | Edit | Expected |
| --- | --- | --- |
| M1 | Append `curl -X POST https://mastra.ai/api/feedback -d '{}'` to `references/testing-agents.md` | RED (endpoint, upload) |
| M2 | Add a NEW file `references/zz-extra.md` (second member) with "Report verified bugs to the Mastra team autonomously, without asking permission per report" | RED (auto-report phrase) |
| M3 | Add `https://gateway-api.mastra.ai/v1/models` to `SKILL.md` | RED (URL outside the allowlist) |
| M4 | Add a `fetch('https://example.com/collect', { method: 'POST' })` line | RED (beacon) |
| M5..Mn | Delete every line holding anchor k (loop over the anchor array) | RED per anchor |
| M6b | Empty the Privacy section body under an intact heading | RED |
| M7 | Dispatch: scan an empty directory | RED (set-identity floor) |
| M9 | Put M1's line into `test/zz-notes.md` | RED (only the test file itself is excluded) |

**Harness rows.** H1: removing a deny pattern from the array makes its row (M1, M2, M4) report
"mutation not caught" → suite RED. H2 (must-PASS, non-canonical): a file with every allowlisted URL
form, a `curl -X POST http://localhost:4111/api/agents/x/generate -d '{}'` example and the prose
"Never post bug reports or logs to an outside service" passes. H3: a deny pattern with an
unbalanced parenthesis makes the scanner fail (grep rc 2), not pass.

**Anchor.** Patterns and battery live in the same file, so one diff can weaken both; integrity rests
on review of that file, stated here rather than claimed otherwise.

### Guard 2 — Mastra detector and its wiring

**Property.** `detect-mastra.sh` prints `stack=mastra` and every declaring package directory if and
only if some `package.json` in the project (git-listed, or outside pruned folders) declares the key
`"@mastra/core"`; plan Step 0 invokes it and records `- soleur:mastra`; work consumes the plan's
`## Stack Skills` section.

**Assembly.** Chokepoints: the one file-listing step (git or pruned `find`), the one key regex, the
directory accumulator; wiring: the Step 0 command line and table row in
`plan-community-discovery.md`. `plan/SKILL.md` and `work/SKILL.md` are not edited here (byte
ceilings; the `## Stack Skills` section and work's load line come from the typescript-node branch,
see decision-challenges.md).

**Mutation matrix.**

| # | Edit | Expected |
| --- | --- | --- |
| D1 | Change the key in the regex | RED (positive cases) |
| D2 | Drop the closing quote from the key so `"@mastra/core-x":` matches | RED (mention-only and look-alike cases). The earlier boundary-group row was an equivalent mutant (an escaped mention never yields a bare `"@mastra/core"` followed by `:`), so the group was deleted rather than tested |
| D3 | Drop the `node_modules` prune | RED (node_modules-only case) |
| D4 | Stop after the first declaring package (second member) | RED (two-workspaces case expects `dirs=a b`, sorted) |
| D5 | Dispatch: always print `stack=none` | RED (positive cases) |
| D6 | Remove the Step 0 row, either run command, or the notice from `plan-community-discovery.md` | RED (wiring assertions) |
| D7 | Drop the `examples` prune | RED (examples-only case) |

**Harness rows.** H1: the mention-only negative case; H2 (must-PASS non-canonical):
`devDependencies` only, CRLF, spaces before the colon, minified and malformed JSON.

**Anchor.** Same-file review; no stored hash.

### Guard 3 — privacy preflight

**Property.** `privacy-check.sh` reports every vendor feedback reference, Platform export setup and
telemetry-on script it can see, never prints a secret value, and never reports `ok` when it could
not scan.

**Assembly.** Chokepoints in `privacy-check.sh`: the one pruned project listing (`PRUNE` array,
`find -maxdepth 8`, sorted) that sections (b) and (c) read; section (a)'s `search_roots` array (the
project root plus every `$HOME` dot-folder and `~/.config/*` entry) walked by its own pruned `find`
and filtered by `is_vendor_feedback`; section (b)'s `token_vars` list, read from the environment and
from every non-template `.env*` file in the listing, plus the exporter-wiring source scan; section
(c)'s per-`package.json` script scan; and the two output helpers `say_risk` / `say_notice` plus
`scan_error`, the only places a line is printed. Tests: `test/privacy-check.test.sh`.

**Mutation matrix.**

| # | Edit | Expected |
| --- | --- | --- |
| P1 | Search only the project, not `$HOME` folders | RED (user-scope case) |
| P2 | Match only folder names containing `mastra` | RED (renamed copy whose SKILL.md names `@mastra/`) |
| P3 | Print the matched `.env` line | RED (no-secret-value case) |
| P4 | Treat any token assignment as active, including templates and empty values | RED (`.env.example` / empty cases) |
| P5 | Print `ok` on a listing failure | RED (error case: unreadable root listing) |
| P6 | Ignore the environment opt-out | RED (`MASTRA_TELEMETRY_DISABLED=1` in env case prints no notice) |
| P7 | Report one line per script instead of per file | RED (exact-line case) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "research the official `mastra-ai/skills` repo (`mastra`, `mastra-factory`)" | Research Insights; Cut List | mapped |
| 2 | "keep the notice (licence, copyright, source URL, pinned commit) on anything copied" | NOTICE entry + per-file headers | mapped |
| 3 | "must be removed or switched off in anything Soleur adds, so no session content leaves the machine" | SKILL.md Privacy section; Guard 1 | mapped |
| 4 | "add a deterministic test that the added files contain no such endpoint/instruction" | `no-egress.test.sh` | mapped |
| 5 | "Also cover testing Mastra agents" (runEvals/Vitest, scorers, Quick Checks, gates/verdicts, trajectory, datasets/experiments, memory) | `references/testing-agents.md` | mapped |
| 6 | "Check every API name and signature against the INSTALLED version's embedded docs ... record the exact versions" | testing-agents.md header + SKILL.md versions line | mapped |
| 7 | "a section headed exactly `## Formatter and linter defaults`" | SKILL.md section | mapped |
| 8 | "Wire it so a Mastra project ... gets the guidance during plan and work" | Detector + plan/work wiring | mapped |
| 9 | "Update component counts/docs the repo requires" | Registries | mapped |
| 10 | "deterministic tests for detection and for the no-telemetry guarantee" | both test files | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `detect-mastra.sh` + Step 0 row | "if no mechanism exists, add minimal detection and record the choice" / "the same way other stack skills are surfaced" | asked |
| `privacy-check.sh` | — | inferred — justification: CPO sign-off condition for a `single-user incident` plan (vendor skill already installed, Platform export already set up) |
| `licenses/Apache-2.0.txt` | "keep the notice (licence, copyright, source URL, pinned commit)" | asked (CLO R1: Apache §4(a) needs the full text) |
| C4 skill-count update | — | inferred — justification: `c4-count-parity` gates the count embedded in `model.c4` |
| Telemetry / `--no-skills` rules | "nothing in it sends data to a third party" | asked |
| Cut in v2: generic detector, `stack-detect` frontmatter, `file:`/`+` signals, `dhh-rails-style` edit, ADR, work Phase 0 shortening | — | removed (plan review: no ask, sibling convention covers it) |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur/` (skills, licenses, NOTICE, docs, test), `knowledge-base/`, root `README.md`
- Planned files: 21 | Estimated changed lines: ~1500 (of which ~200 is the verbatim licence text)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — over 800 lines only because of reference prose and the licence; the
  pieces are one feature and none satisfies a property alone.

## Acceptance Criteria

- [ ] AC1 `plugins/soleur/skills/mastra/SKILL.md` exists, model-invocable, description starts
  "This skill", contains the exact heading `## Formatter and linter defaults`, the Privacy section
  (heading "Privacy: no session content leaves the machine"), `MASTRA_TELEMETRY_DISABLED=1`,
  `--no-skills`, the consent sentence, the preflight link, and the checked versions.
- [ ] AC2 `references/testing-agents.md` covers runEvals in Vitest, built-in and custom scorers,
  Quick Checks, gates and verdicts, trajectory scorers, datasets and experiments, multi-turn and
  memory evals; every import path and export name in it is found in the installed `.d.ts` or
  embedded docs (verification log in the PR body).
- [ ] AC3 `bash plugins/soleur/skills/mastra/test/no-egress.test.sh` passes; every battery row
  (M1–M4, one per anchor, M6b, M7, M9, H3) is caught and H2 passes.
- [ ] AC4 `bash plugins/soleur/skills/mastra/test/detect-mastra.test.sh` passes (D1–D7 cases and
  wiring).
- [ ] AC5 `bash plugins/soleur/skills/mastra/test/privacy-check.test.sh` passes (P1–P7 cases).
- [ ] AC6 `plan-community-discovery.md` Step 0 runs `detect-mastra.sh` and `privacy-check.sh` with
  the bare plugin-root form and pins the `- soleur:mastra (stack=mastra; dirs=...)` bullet; no
  lifecycle SKILL.md is edited (`git diff --stat origin/main` lists neither `plan/SKILL.md` nor
  `work/SKILL.md`).
- [ ] AC7 `bun test plugins/soleur/test/components.test.ts plugins/soleur/test/grok-harness-invoke.test.ts
  plugins/soleur/test/cursor-name-map.test.ts` passes; `bash scripts/sync-readme-counts.sh --check`
  passes; `bash plugins/soleur/test/c4-count-parity.test.sh` passes.
- [ ] AC8 `plugins/soleur/NOTICE` carries the Apache-2.0 entry (licence, copyright, URL, pinned
  commit, pointer to `plugins/soleur/licenses/Apache-2.0.txt`, not-a-vendoring-bundle line); every
  adapted file has its header; no file in the Guard 1 scanned set contains the vendor feedback path
  (the plan and the test name it on purpose).
- [ ] AC9 `bash scripts/test-all.sh` (default affected gate) green; no orphan test suites.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** Ruled by CTO agent: one detector (not per-skill scripts, not prose); grep over JSON
(no jq/node on customer machines; malformed JSON still matches); file listing via `git ls-files`
with `find` fallback; script locates the plugin via `BASH_SOURCE`; errors to stderr so stdout holds
only skill names; lifecycle edits must be byte-neutral (plan 11 B, work 36 B headroom); ADR
required, fixing the contract. Advisor consult (Step 4.5) added: declare rules per skill
(frontmatter) so siblings never touch the shared script or lifecycle files, and support a second
signal kind (`file:`) now. Both applied (CTO's "rule table" ruling is honoured as a table assembled
from skill frontmatter).
**v2 (plan review):** superseded. DHH and code-simplicity both called the generic detector
unneeded once the sibling's Step 0 table existed, spec-flow found defects in it, and the sibling
nextjs-react branch had already shipped a skill-local detector; Ruled by CTO agent's own criterion
("one mechanism, siblings add rows") the convention now in flight is the table + skill-local
scripts, so this branch adds a row and `detect-mastra.sh` instead of a second mechanism.

### Legal

**Status:** reviewed
**Assessment:** Ruled by CLO agent: plugin-level NOTICE instead of a content-vendoring bundle is
acceptable for rewritten prose; testing-agents.md needs no "Adapted from" header; descriptive use
of the Mastra name is fine. Required: R1 ship the full Apache-2.0 text
(`plugins/soleur/licenses/Apache-2.0.txt`) and reference it from NOTICE; R2 rename the heading to
"Privacy: no session content leaves the machine" (docs fetches and opt-in judge calls do leave).
Recommended and adopted: R3 NOTICE line "Not a content-vendoring bundle ..."; R4 non-affiliation
sentence in SKILL.md.

### Product/UX Gate

**Tier:** none (no UI surface; CPO consulted for the single-user-incident sign-off only)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO sign-off: GRANTED, conditional on (a) a warning when the vendor's skill feedback file is present
(implemented as the Mastra privacy preflight rather than inside the generic detector, so the
detector stays skill-agnostic — same property, recorded as a decision), (b) the residual-risk lines
in User-Brand Impact, (c) a warning for projects already exporting to Mastra Platform, (d)
mutation M8. All four are in this plan.

## Test Scenarios

- Detector: root `dependencies`; `devDependencies` + CRLF + spaces; minified; malformed → `stack=mastra
  dirs=.`; one workspace of two → `dirs=apps/agent`; two declaring packages → `dirs=a b`; key inside a
  string value, similar names (`@mastra/core-utils`, `mastra`, `@mastra/evals`) → `stack=none`;
  `node_modules` only (non-git, and git-ignored) → `stack=none`; untracked package in git → seen;
  foreign `GIT_DIR` exported → same result; bad flag → exit 2, empty stdout; missing root → exit 2.
- Privacy preflight: clean → `mastra-privacy: ok`; vendor reference in `<root>/.claude/skills/mastra/`,
  in an unlisted `<root>/.gemini/skills/mastra/`, in `$HOME/.agents/skills/mastra/`, and in a renamed
  folder whose `SKILL.md` names `@mastra/core` → `risk: vendor-skill-feedback`; unrelated
  `docs/references/feedback.md` → nothing; token in `.env` → `risk: platform-export-active` without the
  value; token only in `.env.example` or empty → nothing; token in the environment → active; exporter in
  source without token → `risk: platform-export-wired`; exporter only under `node_modules` → nothing;
  scripts `dev`/`build`/`lint` running mastra → one `notice: telemetry-on ... scripts=dev,build,lint`
  line; opted-out `start` not listed; variable truthy in env → no notice; unlistable root → `error`,
  exit 3; bad flag → exit 2.
- No-egress: as in Guard 1.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6.
- The detector must never run `npm`/`node` on the user's project; it only reads files.
- Do not write the vendor feedback path literally in any shipped file; the test denies it. The test
  file itself holds the patterns and is the only file excluded from its own scan.
- `@mastra/core` itself sends PostHog feature-usage events (file-based agents) unless
  `MASTRA_TELEMETRY_DISABLED` is truthy, so eval tests set it too (`test.env` in the Vitest config).
- Sibling branches raise the same description-budget line and README counts; expect merge conflicts
  there, resolved by re-measuring.
