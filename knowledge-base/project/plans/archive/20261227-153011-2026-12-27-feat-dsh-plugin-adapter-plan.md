---
title: "feat(harness): add local DSH plugin adapter (compatible with DeepSeek Harness)"
type: feat
date: 2026-12-27
slug: feat-dsh-plugin-adapter
branch: feat-dsh-harness
issue: 14820
closes: 14820
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(harness): add local DSH plugin adapter (compatible with DeepSeek Harness)

## Overview

Add a local developer-preview plugin adapter for **DSH** (compatible with DeepSeek Harness, `deepseek-ai/deepseek-harness`, MIT) at OpenCode/Codex parity across three sequenced slices (deliverable across two honest, reviewable PRs):

- **Slice 0 (Live Measurement Gate, AP-021):** Empirically measure a pinned `dsh` runtime into `knowledge-base/project/specs/feat-dsh-harness/measurements.md` before binding any hook, wire name, or env marker. **Hard Go/No-Go gate:** if Cordis external bundles or non-forgeable `tool/call` guard hooks fail Slice 0, stop and report to the operator rather than shipping an unguarded harness.
- **Slice 1 (PR 1 — Core Harness, Tool-Map, ADR/C4 & Honest Dispositions):** Widen `Harness` with `"dsh"`, wire `harness-tool-map.ts`, `workflow-fidelity.ts`, `operator-script.sh`, `dsh/INSTRUCTIONS.md`, `.claude/hooks/dsh-dispositions.tsv` (honestly marking plugin hooks `absent-with-reason` until Slice 2 lands), provisional `ADR-357` (`status: adopting`) + C4 views, and unit/parity tests.
- **Slice 2 (PR 2 — Thin Cordis Host Seam, Fail-Closed Plugin, 70 Dynamic Presets, Local/Git Bundle & Developer Docs):** Isolate Cordis hook wiring inside `plugins/soleur/dsh/cordis-host.ts` (~150 LOC, zero `@deepseek-ai/*` runtime imports), implement Node.js-compatible fail-closed `plugins/soleur/dsh/plugin.ts` reading canonical `hooks/hooks.json` and `.claude-plugin/agents.manifest.json` directly, inject `AGENTS.rules.md` + `SOLEUR_DSH_RUNTIME=1`, register 70 dynamic `agent_preset`s (`read-only` sandbox + write/edit/patch disallowed for review seats while keeping read-only shell guarded by `review-seat-guard.sh`), enforce bidirectional `gitdir:` linkage before `registerWritableRoot()`, expose `/go`/`/sync`/`/help` + `/soleur-plan`, ship thin `packages/dsh-plugin/` (`dsh.bundle`) + `dsh-check.ts` + `dsh-live-canary.sh`, upgrade `dsh-dispositions.tsv` to `bind`/`downgraded`, update Technical-register developer docs, and flip `ADR-357` to `accepted`.

Strictly local self-hosted CLI/web only (`plugins/soleur/**`, `packages/dsh-plugin/`, `.claude/hooks/`, developer docs, and tests). Zero changes to `apps/web-platform/**`, hosted Concierge sandboxes, or `docs/legal/*`.

> **Trademark & Independence Notice:** DeepSeek Harness is a registered trademark of DeepSeek. Soleur is an independent project and is not affiliated with or endorsed by DeepSeek.

## Problem Statement

Developers running DSH locally today receive `"unknown"` from `detectHarness()`, Claude-only tool names in routing prose, only the 5 kB `AGENTS.md` pointer index without `AGENTS.rules.md` (ADR-151), hidden/Devin-shimmed `skills/{go,sync,help}/SKILL.md` (`user-invocable: false`), broken linked-worktree git writes under `workspace-write`, a byte-0 `/plan` collision with DSH's built-in `@deepseek-ai/dsh-plan-mode`, and zero enforcement of Soleur's Bash/credential/review guards.

## Proposed Solution

Follow the OpenCode (`ADR-291`) and Codex (`ADR-215`) reuse-first architecture, simplified to exploit DSH's dynamic Cordis runtime (avoiding OpenCode's static stub generator and dual config-mutator boilerplate):

1. **Zero skill or manifest duplication:** Mount canonical `plugins/soleur/skills/` directly via `@deepseek-ai/dsh-skill-filesystem` (bare kebab-case `SKILL_NAME = /^[a-z0-9]+(?:-[a-z0-9]+)*$/`; `0` words consumed from `SKILL_DESCRIPTION_WORD_BUDGET`). `dsh/plugin.ts` reads canonical `.claude-plugin/agents.manifest.json` (70 pre-parsed agents) and `hooks/hooks.json` directly with `node:fs` (`O_NOFOLLOW | O_NONBLOCK`) — zero generated `dsh.json`, zero `sync-dsh-adapter.ts` generator, and zero `yaml` runtime dependency.
2. **Dynamic entry overlays & `/plan` collision resolution:** Register runtime overlays for `/go`, `/sync`, and `/help` reading canonical `commands/{go,sync,help}.md` directly, plus a DSH-only `/soleur-plan` command alias alongside `/go plan <...>` and model `skill("plan")`. Drop `/version` from DSH overlays (canonical `commands/version.md` is Claude-Code-only and queries `github.com`, which would violate CLO Guardrail #3's zero outbound network fetches).
3. **Thin Cordis isolation seam (Node.js ESM, zero `@deepseek-ai/*` runtime imports):** Confine all Cordis event/service calls to `plugins/soleur/dsh/cordis-host.ts` using local structural interfaces (`CordisHostContext`) with `unknown` boundary narrowing and `try/catch` fail-closed `deny` handling (`SOLEUR_DSH_GUARD_ERROR`). `plugins/soleur/dsh/plugin.ts` stays pure Node.js ESM (`node:` built-ins only, `import.meta.dirname`, explicit import extensions, `erasableSyntaxOnly`) and runs canonical bash guards via `spawnSync` (ADR-245), normalizing wire tool names to `"Bash"` in the JSON stdin envelope.
4. **Single native local/git install path:** Ship thin `packages/dsh-plugin/` (`package.json` with `"type": "module"`, `"license": "BUSL-1.1"`, `"exports"`, `"private": true`, `dsh.bundle` pointing to `cordis.patch.yml`, zero `@deepseek-ai/*` deps) installed/removed natively via `dsh plugin --profile <name> add <local-or-git-path>` / `remove` (or `--patch`), paired with read-only `plugins/soleur/scripts/dsh-check.ts` for offline verification. Resolve `PLUGIN_ROOT` dynamically from `import.meta.dirname` verified by `.claude-plugin/plugin.json` (anchored at `/` if unresolved). Defer `@soleur/dsh` npm publication (`Ref #14822`) and external marketing announcements until upstream preview stabilizes.

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react` (`stack=nextjs; dirs=apps/web-platform` — `apps/web-platform` is untouched by this local plugin plan)

## Research Insights

### Premise Validation (Phase 0.6)

- **Tracking issue `#14820`:** OPEN, milestone `Post-MVP / Later`, created 2026-12-27 from brainstorm `2026-12-27-dsh-harness-adapter-brainstorm.md`. Deferred npm issue `#14822` is OPEN under `Post-MVP / Later`.
- **Collision precheck (`collision-precheck.sh 14820`):** `prs=none` (no competing PRs). Foreign processes `3342920,3343218` belong to an unrelated `prepush-lane` scratch checkout in `/home/jean/.cache/soleur/tmp/prepush-lane.LWTE9ECW/scratch`.
- **Upstream DSH verification (`deepseek-ai/deepseek-harness`, pushed 2026-12-26, MIT):**
  - CLI subcommands verified from `docs/cli-help.md` (`<!-- verified: 2026-12-27 source: https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/cli-help.md -->`): `npx @deepseek-ai/dsh web`, `dsh headless`, `dsh plugin --profile <name> add <pkg>`, `dsh plugin --profile <name> remove <pkg>`, `dsh --profile <name> --patch <path>`, `dsh --dump-config`.
  - Skills (`packages/skill/skill/src/index.ts`, `packages/skill/skill-filesystem/README.md`): `SKILL_NAME = /^[a-z0-9]+(?:-[a-z0-9]+)*$/`; reads `<name>/SKILL.md` with `name`, `description`, `disable-model-invocation`, `user-invocable`; supports `customSkillDirs` and `bundledSkillDir` (rank 600).
  - Built-in slash commands (`packages/interaction/commands/src/builtin.ts`): `/goal`, `/plan`, `/feedback`, `/compact`, `/permission`, `/export`.
  - Subagents & control (`packages/subagent/tool-subagent/README.md`, `tool-subagent-control/README.md`): `subagent` tool (`agent_preset`, `allowedAgentPresets`), `send_message`, `interrupt_agent`, `wait_agent`, `list_agents`.
  - Approval & sandbox (`packages/interaction/user-approval/README.md`, `packages/sandbox/sandbox-policy/README.md`): `approval/request` waterfall (`policy: ask | never`), `ctx.sandboxPolicy.registerWritableRoot(session, directory)`.
  - Lifecycle (`docs/agent-lifecycle.md`): `agent/pre-step`, `agent/request`, `agent/turn-stopping`, `tool/call` pre/post.
  - Safety & brand (`SAFETY.md`, `BRAND_GUIDELINES.md`, `docs/user/guide/providers.md`): experimental unaudited preview, `"DeepSeek Harness"` trademark (`DSH` in names, `"compatible with DeepSeek Harness"` in prose), default-ON `"Upload session log when using the official model API"` + auxiliary-task egress to DeepSeek even on non-DeepSeek/local models.
- **ADR ordinal check across all `refs/remotes/origin/*`:** Highest ordinal is `ADR-356`; provisional ordinal for this feature is **`ADR-357`** (re-verified at `soleur:ship`).
- **Functional overlap (Phase 1.5b):** No existing `dsh-plugin` provides Soleur's git-backed workflow lifecycle, 70 domain agents, or fail-closed guardrails.
- **Skill description budget (Phase 1.8):** `0` new `plugins/soleur/skills/*/SKILL.md` files and `0` `description:` edits; `0` words consumed from `SKILL_DESCRIPTION_WORD_BUDGET` (`2605`).

### Mechanism Minimality Gate (Phase 0.6b)

#### Property List

- **P1 (Runtime Detection):** Detect an active DSH session without false positives on Claude/OpenCode/Codex/Devin/Grok/Antigravity (DSH-native runtime marker if measured in Slice 0 + `SOLEUR_DSH_RUNTIME=1`, never `DSH_HOME` alone outranking live runtime markers).
- **P2 (Routing & Tool Translation Parity):** Every Soleur workflow/routing/polling/tool-map surface accurately maps to DSH (`Harness` union, `harness-tool-map.ts`, `workflow-fidelity.ts`, `pr-merge-poll.test.ts`, `go.md`, `help.md`, `dsh/INSTRUCTIONS.md`).
- **P3 (Canonical Skill & Agent Reuse):** Expose all 114 canonical skills and 70 domain agents without duplicating skill files or manifests, hiding `/go`/`/sync`/`/help`, breaking on `/plan`, or dropping agents on Claude `model:` aliases.
- **P4 (Fail-Closed Guards & Rule Loading):** Enforce `browser-snapshot-credential-guard.sh`, `destructive-command-guard.sh`, and `review-seat-guard.sh` fail-closed via `spawnSync` over canonical `hooks.json` + `.claude-plugin/agents.manifest.json`, inject `AGENTS.rules.md`, keep review seats `read-only` (write/edit/patch disallowed, read-only shell guarded), block pty stage-approval bypass in `operator-script.sh`, and safely enable linked-worktree git writes via bidirectional `gitdir:` containment.
- **P5 (Brand, Trademark & Privacy Compliance):** Satisfy all 5 CLO guardrails and CMO Technical-register rules without editing `docs/legal/*` or `apps/web-platform/**`.
- **P6 (Measured Contracts & Drift Prevention):** Ground every hook/wire claim in `measurements.md` (AP-021), account for every hook in `.claude/hooks/dsh-dispositions.tsv` (ADR-223), and pin all adapter/doc/parity contracts in CI.

#### Cut List

- **Duplicated 114-skill DSH directory tree** → P3 → already satisfied by `@deepseek-ai/dsh-skill-filesystem` mounting canonical `plugins/soleur/skills/` directly.
- **`dsh.json` + `sync-dsh-adapter.ts` + `dsh-adapter-drift.test.ts`** → P3/P4 → cut after Plan Review: `plugins/soleur/.claude-plugin/agents.manifest.json` and `plugins/soleur/hooks/hooks.json` are already CI-pinned JSON authorities readable with `node:fs`, and `dsh/INSTRUCTIONS.md` is already drift-gated by `harness-tool-map.test.ts` (matching Codex/Devin/Antigravity).
- **`sync-dsh-package.ts` + materialized payload copies + `install-dsh-adapter.ts` config mutator** → P3/P6 → cut after Plan Review: DSH ships native `dsh plugin add`/`remove` and `--patch`, and `dsh/plugin.ts` resolves `PLUGIN_ROOT` from `import.meta.dirname` verified by `.claude-plugin/plugin.json`; thin `packages/dsh-plugin/` + read-only `dsh-check.ts` eliminates dual-install conflicts and ~600 LOC of boilerplate.
- **`/version` DSH entry overlay** → P5 → cut after Plan Review: `commands/version.md` is Claude-Code-only and performs outbound `github.com` fetches, conflicting with CLO Guardrail #3.
- **TypeScript port of Bash/credential/review guards & 3-way `hook-tool-kind.sh` edits** → P4 → `dsh/plugin.ts` invokes canonical `plugins/soleur/hooks/*.sh` via `spawnSync` (ADR-245) and normalizes wire tool names to `"Bash"` inside the stdin envelope.
- **`harness-model-map.ts` SKU mapping for DSH** → P3 → omitting `model:` inherits session model (same as Codex/Devin/Antigravity); DSH cannot execute Claude Code `*.workflow.js` files.
- **`@soleur/dsh` npm publish workflow** → P3/P5 → deferred to `#14822`; local/git `packages/dsh-plugin/` avoids preview release churn.
- **`docs/legal/*` edits & `TC_VERSION` bump** → P5 → unnecessary when scope is strictly local and Soleur scripts perform zero outbound network fetches (CLO conditional pass).

### Relevant Institutional Learnings Applied

- **ADR-291 / OpenCode (`opencode/plugin.ts`):** Pairwise authority snapshot validation (`O_NOFOLLOW | O_NONBLOCK`), `BUILT_IN_CLASSIFICATIONS` for main/internal agents, `resolveWorkdir` correlation (`#10819`), `deny > ask > allow` review-seat aggregation, `/` root anchoring on unresolved roots, and omitting Claude `model:` aliases.
- **ADR-223 / Devin & OpenCode (`opencode-dispositions.tsv`):** 7-column TSV hook disposition ledger accounting for every `hooks.json` entry + `session-rules-loader.sh`; avoid double-firing `bare-root-cwd-guard.sh` when `session-rules-loader.sh` already runs it.
- **ADR-264 (`operator-script.sh` `soleur_op_in_agent_harness`):** Recognize DSH runtime env marker(s) so a pty inside DSH cannot bypass `soleur_op_ack_or_die`.
- **Principles (`principles-register.md`):** `AP-012` (local MIT third-party CLI, non-processor), `AP-020` (pass `tool_input` whole, fail closed on malformed inputs), `AP-021` (diagnostic honesty — distinguish `UNVERIFIABLE`/missing binary/`EACCES` from `AUTHORITY_INVALID`/failed guard), `AP-023` (direct anti-vacuity floors), `AP-025` (closed-index allowlists).
- **Pinned test invariants:** `components.test.ts` (`harness documentation parity`), `harness-parity-tree.test.ts` (`result.totals.EXEMPT = 48`), `harness-claim-parity.test.ts`, `pr-merge-poll.test.ts` (dynamic `Harness` union + hardcoded harness arrays), `harness-tool-map.test.ts` (`TABLES`), `agent-liveness.test.ts` (`ALL_HARNESSES`), `go-hold-routing.test.sh`, `apps/web-platform/test/plugin-root-anchoring.test.ts`, and `c4-count-parity.test.sh` (C8 `[0-9]+ domain agents across` `hits == 1` pin).

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` against all planned edited harness files (`harness.ts`, `harness-tool-map.ts`, `workflow-fidelity.ts`, `go.md`, `help.md`, `operator-script.sh`, `components.test.ts`, `harness-parity-tree.test.ts`) with zero matches.

## Files to Create

### Slice 0 (Live Measurement — PR 1)

- `knowledge-base/project/specs/feat-dsh-harness/measurements.md` — live empirical probe output & anchors for the pinned DSH version (unindexed working spec artifact per ADR-174; cited by anchor from ADR-357 & `dsh/plugin.ts`).

### Slice 1 (Core Harness, Dispositions & ADR — PR 1)

- `plugins/soleur/dsh/INSTRUCTIONS.md` — hand-maintained DSH adapter instructions (drift-gated by `harness-tool-map.test.ts` across all 47 `CLAUDE_CODE_TOOLS`, `/go` + `/soleur-plan` usage + accidental-`/plan` recovery note, Developer Preview notice, default-ON session-log upload & auxiliary-task DeepSeek egress warning, trademark/non-endorsement notice).
- `.claude/hooks/dsh-dispositions.tsv` — 7-column ADR-223 hook disposition ledger covering every entry in `plugins/soleur/hooks/hooks.json` + `.claude/hooks/session-rules-loader.sh` (PR 1 marks runtime plugin hooks honestly as `absent-with-reason`; PR 2 upgrades implemented hooks to `bind`/`downgraded`).
- `plugins/soleur/test/dsh-dispositions.test.ts` — verifies 1:1 coverage of `hooks.json` + `session-rules-loader.sh` in `.claude/hooks/dsh-dispositions.tsv` and valid 7-column disposition rows.
- `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-dsh-plugin-adapter.md` — rich 8-section ADR (`status: adopting` in PR 1, `accepted` in PR 2; provisional ordinal `357` re-verified before merge).

### Slice 2 (Thin Cordis Host Seam, Fail-Closed Plugin, Local Bundle & Canary — PR 2)

- `plugins/soleur/dsh/cordis-host.ts` — thin Node.js ESM isolation seam (~150 LOC, zero `@deepseek-ai/*` runtime imports, local structural `CordisHostContext` interface, `unknown` boundary parsing, `try/catch` fail-closed `deny` + `SOLEUR_DSH_GUARD_ERROR`, first-load privacy notice).
- `plugins/soleur/dsh/plugin.ts` — pure Node.js ESM (`node:` built-ins only, `import.meta.dirname`, explicit relative extensions, `erasableSyntaxOnly`) fail-closed core: validates canonical `hooks/hooks.json` + `.claude-plugin/agents.manifest.json` + non-empty `hooks/*.sh` via bounded `O_NOFOLLOW | O_NONBLOCK` reads; classifies main/built-in agents via `DSH_BUILT_IN_CLASSIFICATIONS` + `defaultPolicy: "deny-unclassified"`; normalizes wire tool names to `"Bash"` and passes `tool_input` whole (`AP-020`); correlates per-call `workdir`; evaluates all guards on review seats with `deny > ask > allow`; reads live `approvalPolicy` per call (failing closed to `"never"` -> `APPROVAL_POLICY_NEVER_DENIED`); injects `AGENTS.rules.md` (no-op when absent in non-Soleur repos, warns/fails if symlink/unreadable, deduplicated `bare-root-cwd-guard.sh`); enforces bidirectional `gitdir:` linkage in `resolveValidatedGitCommonDir()`; builds 70 `model:`-stripped `agent_preset`s (`read-only` + write/edit/patch disallowed for review seats); exposes `/go`, `/sync`, `/help`, `/soleur-plan` overlays.
- `plugins/soleur/dsh/cordis.patch.yml` — Cordis overlay fragment mounting canonical `plugins/soleur/skills/` and the Soleur DSH plugin.
- `packages/dsh-plugin/package.json` — clean-room `dsh.bundle` manifest (`"name": "@soleur/dsh"`, `"private": true` until `#14822`, `"type": "module"`, `"license": "BUSL-1.1"`, explicit `"exports"`, `"files"`, `"dsh": { "bundle": ... }`, zero `@deepseek-ai/*` deps).
- `packages/dsh-plugin/tsconfig.json` — strict Node.js ESM typecheck config (`strict`, `noUncheckedIndexedAccess`, `exactOptionalPropertyTypes`, `noImplicitReturns`, `noFallthroughCasesInSwitch`, `verbatimModuleSyntax`, `erasableSyntaxOnly`, `noEmit: true`) covering `packages/dsh-plugin/` and `plugins/soleur/dsh/**`.
- `packages/dsh-plugin/README.md` — local/git `dsh plugin add`/`remove` & `--patch` guide with Developer Preview, session-log privacy warning, and trademark non-endorsement notice.
- `plugins/soleur/scripts/dsh-check.ts` — fast (<5s), offline, read-only verifier checking plugin root identity, canonical `hooks.json` + `agents.manifest.json` integrity, `dsh-dispositions.tsv` alignment, and `packages/dsh-plugin/` manifest validity (prints `dsh-adapter: ok` on exit 0; distinguishes `UNVERIFIABLE` vs `FAIL` per `AP-021`).
- `plugins/soleur/test/dsh-plugin.test.ts` — unit & integration tests covering every Guard 1–4 mutation row plus stub-Cordis-`ctx` fail-closed tests for `cordis-host.ts`.
- `plugins/soleur/scripts/dsh-live-canary.sh` — on-demand local smoke script (scrubs inherited `HARNESS_ENV_KEYS` at entry) verifying bundle load, 70 presets, fail-closed `rm -rf /` + review-seat denial, review-seat read-only `git log` pass, and linked-worktree git commit against a pinned `dsh` binary.

## Files to Edit

### Core Libraries & Scripts (PR 1)

- `plugins/soleur/lib/harness.ts` — add `"dsh"` to `Harness`, `DSH_RUNTIME_ENV_MARKERS` (Slice-0-measured native marker if any + `SOLEUR_DSH_RUNTIME`), `LIVENESS_CAPABILITIES`, `detectHarness()` (placed right after `OPENCODE`, never letting ambient `DSH_HOME` shadow live runtimes), `formatSkillInvocation()` (`plan` -> `"/soleur-plan"`, others bare `/<name>`), `invokeSkill()` (`tool: "skill"`, bare kebab-case `"plan"`), `formatAgentSpawn()`, `spawnAgent()` (`tool: "subagent"`), `pollInstructions()`, `routingInstructions()`, using exhaustive `never` switches.
- `plugins/soleur/lib/harness-tool-map.ts` — export `DSH_INSTRUCTIONS`.
- `plugins/soleur/lib/workflow-fidelity.ts` — add `"dsh"` arms in `formatSkillRef()` (bare kebab-case for model `skill` tool; `/soleur-plan` note for human UI) and `workflowFidelityInstructions()` (exhaustive `never` switch).
- `plugins/soleur/scripts/lib/operator-script.sh` — add `SOLEUR_DSH_RUNTIME` (plus any Slice-0 native DSH marker) to `soleur_op_in_agent_harness()`.

### Commands, Skills & Docs

- **PR 1:** `plugins/soleur/commands/go.md` (add DSH row/bullets/sharp-edge inside the 3 `<!-- harness-forms:start/end -->` blocks only — never edit `<!-- eval-gate:block:go-routing -->` or break the 3 byte-identical Step 0 resolver blocks), `plugins/soleur/commands/help.md` (add `### DSH (Developer Preview)` section carrying `operator-*` entries), `plugins/soleur/skills/{go,sync,help}/SKILL.md` (add DSH bullet to the "Which harness this body is for" header only; keep `user-invocable: false` and stay within `skill-body-budget.json`).
- **PR 2 (only after runtime plugin + guards land — AP-021):** `README.md`, `plugins/soleur/README.md`, `plugins/soleur/docs/pages/getting-started.njk`, `plugins/soleur/docs/llms.txt.njk`, `plugins/soleur/docs/pages/skills.njk`, `plugins/soleur/docs/pages/agents.njk` — add DSH (Developer Preview) in Technical register with trademark disclaimer, BSL-1.1 vs MIT separation, and session-log privacy warning (keep `getting-started.njk` visible FAQ & `FAQPage` JSON-LD identical).

### Architecture & Tests

- **PR 1:** `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}` (add `#external` `dsh` system + edges without repeating the C8 `[0-9]+ domain agents across` phrase; include in `context` & `containers`; regenerate via `scripts/regenerate-c4-model.sh`).
- **PR 1:** `plugins/soleur/test/harness.test.ts` (update `savedEnv` + add DSH cases), `plugins/soleur/test/workflow-fidelity.test.ts` (add DSH env keys to `HARNESS_ENV_KEYS` + DSH cases), `plugins/soleur/test/harness-tool-map.test.ts` (add `{ harness: "dsh", table: dsh }` to `TABLES`), `plugins/soleur/test/agent-liveness.test.ts` (add `"dsh"` to `ALL_HARNESSES`), `plugins/soleur/test/pr-merge-poll.test.ts` (add `"dsh"` to hardcoded harness arrays), `plugins/soleur/test/harness-parity-tree.test.ts` (update pinned `result.totals.EXEMPT` count for `go.md`).
- **PR 2:** `plugins/soleur/test/components.test.ts` (add DSH to `harness documentation parity` table covering `README.md` + `getting-started.njk`).

## Technical Approach

### Architecture

```mermaid
flowchart LR
  User["Developer (dsh web / headless / tui)"] --> DSH["DSH Cordis Runtime (#external)"]
  DSH --> Bundle["packages/dsh-plugin/ (thin dsh.bundle)"]
  Bundle --> HostSeam["dsh/cordis-host.ts (~150 LOC structural seam)"]
  HostSeam --> Plugin["dsh/plugin.ts (Node.js ESM fail-closed core)"]
  Plugin --> Manifests["canonical hooks.json + agents.manifest.json (O_NOFOLLOW)"]
  Plugin --> Guards["plugins/soleur/hooks/*.sh (spawnSync, wire->Bash)"]
  Plugin --> Rules["AGENTS.rules.md (no-op if absent) + dedup bare-root guard"]
  Plugin --> Worktree["Bidirectional gitdir/commondir -> registerWritableRoot"]
  DSH --> Skills["plugins/soleur/skills/ (canonical, zero copy)"]
  HostSeam --> Overlays["/go /sync /help + /soleur-plan"]
  HostSeam --> Presets["70 dynamic agent_presets (read-only reviews, shell guarded)"]
```

### Implementation Phases

#### Phase 0 (Slice 0 — PR 1): Live DSH Measurement Gate (AP-021)

- **Deliverable:** `knowledge-base/project/specs/feat-dsh-harness/measurements.md` pinned to the exact tested `@deepseek-ai/dsh` version/commit.
- **Required measurement anchors (10 anchors):**
  1. Node.js runtime loading: whether DSH's Cordis loader executes `.ts` directly (Node type stripping) or requires emitted `.js` (`dist/`), plus exact Cordis export shape (`export const name` + `export function apply` vs `export default`).
  2. Native `dsh plugin --profile <name> add <local-path>` / `remove` and `--patch` path resolution & `import.meta.dirname` behavior.
  3. Child-shell env propagation: any DSH-native runtime env vars + whether plugin-injected `SOLEUR_DSH_RUNTIME=1` and `CLAUDE_PLUGIN_ROOT` survive inside `workspace-write` shell calls (plus fallback if scrubbed).
  4. Exact `tool/call` wire tool names, `tool_input` shape, and working-directory (`cwd`/`workdir`) field.
  5. `agent_preset` values emitted for main session and DSH built-in agents (`DSH_BUILT_IN_CLASSIFICATIONS`), preset ID naming rules (`:` vs `-`), and `allowedAgentPresets` interaction with dynamically registered presets.
  6. `@deepseek-ai/dsh-user-approval` live `approvalPolicy` read API (including mid-session `/permission` toggles) and `ask`/`deny` behavior under `policy: ask` and `policy: never`.
  7. `agent/turn-stopping` re-entry safety and single-block cap semantics (kept `absent-with-reason` if unsafe).
  8. `/compact` lifecycle hook or stateless system-prompt assembly hook on `agent/request` (for `AGENTS.rules.md` persistence across compaction).
  9. Linked git worktree writes under `workspace-write` after `registerWritableRoot(<gitCommonDir>)` with bidirectional `gitdir:` validation.
  10. `/plan` byte-0 UI collision vs model `skill("plan")`, `ctx.commands` `$ARGUMENTS` forwarding for `/go`/`/sync`/`/help`/`/soleur-plan`, and whether DSH exposes session-log upload config to plugins at boot.
- **Hard Go/No-Go gate:** If Cordis external bundles or non-forgeable `tool/call` guard hooks fail Slice 0, STOP and report to the operator rather than shipping an unguarded static harness.

#### Phase 1 (Slice 1 — PR 1): Core Harness Registration, Honest Dispositions & ADR/C4

- **Tasks:**
  - Write failing tests first (`cq-write-failing-tests-before`) in `harness.test.ts`, `harness-tool-map.test.ts`, `workflow-fidelity.test.ts`, `agent-liveness.test.ts`, `pr-merge-poll.test.ts`, and `dsh-dispositions.test.ts`.
  - Widen `Harness` in `harness.ts` (exhaustive `never` switches, exact `"dsh"` formatters/spawn/poll/routing contracts), export `DSH_INSTRUCTIONS` in `harness-tool-map.ts`, wire `workflow-fidelity.ts`, and update `soleur_op_in_agent_harness()` in `plugins/soleur/scripts/lib/operator-script.sh`.
  - Author `plugins/soleur/dsh/INSTRUCTIONS.md` (all 47 `CLAUDE_CODE_TOOLS` rows, `/go` + `/soleur-plan` + accidental-`/plan` recovery note, Developer Preview + `SAFETY.md` + default-ON session-log upload & auxiliary-task egress warning + trademark non-endorsement notice).
  - Author `.claude/hooks/dsh-dispositions.tsv` (honestly marking runtime plugin hooks `absent-with-reason` in PR 1) and `ADR-357-add-a-dsh-plugin-adapter.md` (`status: adopting`, covering ADR-339 review-seat preflight status, `AP-012`/`AP-020`/`AP-021`/`AP-023`/`AP-025`, and Developer Preview graduation criteria).
  - Update `model.c4` and `views.c4`, run `scripts/regenerate-c4-model.sh`, and verify `plugins/soleur/test/c4-count-parity.test.sh` + `apps/web-platform/test/{c4-code-syntax.test.ts,c4-render.test.ts}`.
  - Update `commands/go.md` (`harness-forms` blocks only), `commands/help.md`, `skills/{go,sync,help}/SKILL.md` headers (verify `scripts/lint-skill-body-budget.py`), and `harness-parity-tree.test.ts` `result.totals.EXEMPT`.
- **Success criteria:** All affected unit/parity/C4/budget suites and CI's required `test` check pass on PR 1.

#### Phase 2 (Slice 2 — PR 2): Thin Cordis Host Seam, Fail-Closed Plugin, Local Bundle, Docs & Live Canary

- **Tasks:**
  - Write failing tests first in `plugins/soleur/test/dsh-plugin.test.ts` covering every Guard 1–4 mutation row, stub-Cordis-`ctx` fail-closed tests for `cordis-host.ts`, `WorktreeResolution` (`ok` / `absent` / `denied`), `ToolCallDecision` (`allow` / `ask` / `deny`), `DSH_BUILT_IN_CLASSIFICATIONS` main-session must-PASS, review-seat read-only `git log` must-PASS + `git commit` must-DENY, review-seat `deny > ask > allow` aggregation, live `approvalPolicy` (`/permission` toggle + fail-closed `"never"` on unknown), non-Soleur absent-`AGENTS.rules.md` no-op vs symlink refusal, deduplicated `bare-root-cwd-guard.sh`, and `dsh-check.ts` offline verification (`AP-021` `UNVERIFIABLE` vs `FAIL`).
  - Implement `plugins/soleur/dsh/plugin.ts` and `plugins/soleur/dsh/cordis-host.ts` (strict Node.js ESM, zero `@deepseek-ai/*` imports, `node:` built-ins, `import.meta.dirname`, `erasableSyntaxOnly`, `/` root anchor, TSDoc on exports).
  - Create `plugins/soleur/dsh/cordis.patch.yml`, `packages/dsh-plugin/{package.json,tsconfig.json,README.md}`, `plugins/soleur/scripts/dsh-check.ts`, and `plugins/soleur/scripts/dsh-live-canary.sh` (scrubbing `HARNESS_ENV_KEYS`).
  - Upgrade `.claude/hooks/dsh-dispositions.tsv` rows to `bind`/`downgraded`, flip `ADR-357` to `accepted`, update Technical-register developer docs (`README.md`, `plugins/soleur/README.md`, `getting-started.njk`, `llms.txt.njk`, `skills.njk`, `agents.njk`) + `components.test.ts` `harness documentation parity`.
  - Verify `npx --no-install tsc -p packages/dsh-plugin/tsconfig.json --noEmit`, `bun plugins/soleur/scripts/dsh-check.ts`, affected `bun test` suites, `dsh-live-canary.sh`, and CI's required `test` check on PR 2.

## Alternative Approaches Considered

- **Approach B (Immediate `@soleur/dsh` npm Publication):** Rejected for initial delivery due to upstream preview breaking-change churn during the `#13980` soft freeze; tracked as deferred issue `#14822`.
- **Approach C (Static Slice-1 Registration Only):** Rejected because it fails the `single-user incident` threshold (no runtime Bash/credential/review guards, no `AGENTS.rules.md` injection, broken linked worktrees, hidden `/go`). Not used as an automatic fallback — Slice 0 carries an explicit hard Go/No-Go stop instead.

## User-Brand Impact

- **If this lands broken, the user experiences:** Silent bypass of Soleur's destructive-command, credential-snapshot, or review-seat guards on DSH (`plugins/soleur/dsh/plugin.ts`), main-session lockout under `deny-unclassified`, missing Hard Rules (`AGENTS.rules.md`), broken linked-worktree commits, or misrouted `/plan` invocations into DSH's built-in plan mode. Note (residual): DSH's `sandboxPolicy` is a host-level singleton, so review presets enforce a closed read-only tool allowlist (`write`/`edit`/`apply_patch`/`subagent`/`subagent_fork`/`workflow`/`web_fetch`/`web_search` denied) plus `review-seat-guard.sh` rather than a per-preset OS `read-only` sandbox on non-git shell writes.
- **If this leaks, the user's code and repository context is exposed via:** DSH's default-ON `"Upload session log when using the official model API"` setting and auxiliary-task DeepSeek egress (even on third-party/local models) when installed without prominent privacy disclosure, or an unvalidated `.git` `gitdir:` redirect granting `registerWritableRoot` write access to an unrelated local repository's `.git/hooks/`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Set unconditionally per `#5175` and confirmed by CPO + CLO + CTO because a single guard fail-open, cross-repo `.git` escape, or undisclosed default session-log upload on a proprietary/EU repository is an immediate brand-trust breach.

*(CPO sign-off required before `soleur:work` begins — covered via brainstorm Phase 0.5 CPO assessment carry-forward; `soleur:engineering:review:user-impact-reviewer` will run automatically at `soleur:review`.)*

## Observability

```yaml
liveness_signal:
  what: "DSH adapter integrity, canonical manifest parity, and disposition alignment (`bun plugins/soleur/scripts/dsh-check.ts` + `dsh-dispositions.test.ts`)"
  cadence: "per-PR CI run and on-demand local `dsh-check.ts` check"
  alert_target: "GitHub Actions required `test` check on PRs and `main`"
  configured_in: ".github/workflows/ci.yml and plugins/soleur/test/dsh-dispositions.test.ts"

error_reporting:
  destination: "CLI stderr/stdout structured markers (`SOLEUR_DSH_GUARD_ERROR`, `GUARD_RUN_FAILURE`, `AUTHORITY_INVALID`, `UNCLASSIFIED_AGENT`, `APPROVAL_POLICY_NEVER_DENIED`, `SOLEUR_DSH_WORKTREE_GRANT_DENIED`) and CI job logs (local plugin — zero Soleur-hosted telemetry egress per ADR-254)"
  fail_loud: "Any missing/corrupt canonical manifest, unreadable `cordis-host.ts` hook surface, or non-zero guard spawn emits a structured error marker with the pinned DSH version + recovery hint and fails closed (`deny`), never silently allowing tool execution"

failure_modes:
  - mode: "Upstream DSH Cordis API changes break `dsh/cordis-host.ts` hook registration or payload shape"
    detection: "Runtime fail-closed `SOLEUR_DSH_GUARD_ERROR` marker on missing hook/payload + `plugins/soleur/scripts/dsh-live-canary.sh` on version pin bumps"
    alert_route: "Immediate tool refusal in developer session + red live canary on DSH pin updates"
  - mode: "New hook added to `plugins/soleur/hooks/hooks.json` without a DSH disposition"
    detection: "CI `test-bun` job running `plugins/soleur/test/dsh-dispositions.test.ts`"
    alert_route: "GitHub Actions required `test` check blocks PR merge"
  - mode: "Malicious or cross-repo `.git` `gitdir:` attempts `registerWritableRoot` escape into another repository or non-git path"
    detection: "`dsh/plugin.ts` `resolveValidatedGitCommonDir()` enforces bidirectional `gitdir`/`commondir` linkage and emits `SOLEUR_DSH_WORKTREE_GRANT_DENIED`"
    alert_route: "Immediate grant refusal logged to DSH stderr + pinned unit test in `dsh-plugin.test.ts`"
  - mode: "DSH adapter tool-map or bundle manifest drifts from canonical Soleur contracts"
    detection: "CI `test-bun` job running `harness-tool-map.test.ts`, `dsh-plugin.test.ts`, `tsc --noEmit`, and `dsh-check.ts`"
    alert_route: "GitHub Actions required `test` check blocks PR merge"

logs:
  where: "Local developer stderr/stdout and DSH append-only session log under `$DSH_HOME/profiles/<name>/` (no remote Soleur log sink)"
  retention: "Local operator disk; CI test logs retained 90 days in GitHub Actions"

discoverability_test:
  command: "bun plugins/soleur/scripts/dsh-check.ts"
  expected_output: "dsh-adapter: ok"
```

## Architecture Decision (ADR/C4)

### ADR

- **Create:** `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-dsh-plugin-adapter.md` (`shape: rich`, 8 sections; provisional ordinal `357` derived across `refs/remotes/origin/*` on 2026-12-27, re-verified against `origin/main` before merge per `scripts/check-adr-ordinals.sh`).
- **Decision:** Add local DSH plugin support as `"dsh"` in `Harness` via a thin Node.js ESM Cordis host seam (`dsh/cordis-host.ts`), canonical skill mounting (`plugins/soleur/skills/`), direct canonical manifest loading (`hooks.json` + `.claude-plugin/agents.manifest.json`), canonical bash guard reuse (`spawnSync`, ADR-245), ADR-223 hook disposition ledger, ADR-339 review-seat preflight posture, `AP-012`/`AP-020`/`AP-021`/`AP-023`/`AP-025` bindings, and AP-021 live measurement gate (`measurements.md`), badged Developer Preview with mandatory CLO privacy/trademark disclosures and explicit Developer Preview graduation criteria.

### C4 views

Read all three canonical C4 files (`knowledge-base/engineering/architecture/diagrams/{spec.c4,model.c4,views.c4}`):

- **External human actors checked:** `founder` (already modeled — invokes local DSH sessions).
- **External systems checked:** `codex`, `devin`, `cursorCli` (already modeled as `#external` systems); `dsh` is **absent** and must be added as `dsh = system "DSH (Developer Preview)" { #external ... }` with edges `founder -> dsh` and `dsh -> platform.plugin`. Description states local-only scope, fail-closed guards, absent `operator-stage-approval.sh` (exit 75), and default-ON DeepSeek session-log egress, while avoiding the C8 regex phrase `[0-9]+ domain agents across` (`c4-count-parity.test.sh` `hits == 1` pin).
- **Containers / data stores checked:** `platform.plugin` (already modeled); zero `platform.webapp` / `platform.engine.opencodeEngine` / `platform.infra` containers touched.
- **Views to update in `views.c4`:** Include `dsh` in **both** `view context` and `view containers of platform` (next to `cursorCli`, where both `founder` and `platform.plugin` endpoints are already listed so edges render per `#7332`).
- **Regeneration & verification:** Run `scripts/regenerate-c4-model.sh` to update `model.likec4.json`, then run `plugins/soleur/test/c4-count-parity.test.sh` and `apps/web-platform/test/{c4-code-syntax.test.ts,c4-render.test.ts}`.

### Sequencing

Author `ADR-357` as `status: adopting` in PR 1 (Slice 1) citing `measurements.md`, then flip to `status: accepted` in PR 2 (Slice 2) once `dsh-plugin.test.ts`, `dsh-check.ts`, `tsc --noEmit`, and `dsh-live-canary.sh` are green.

## Guard Contract

### Guard 1 — DSH Fail-Closed Bash & Review-Seat Guard Wrapper (`dsh/plugin.ts` + `dsh/cordis-host.ts`)

**Property.** Every DSH shell tool invocation passes whole `tool_input` (`AP-020`) and correlated `workdir` through the ordered canonical `bashGuards` read from `plugins/soleur/hooks/hooks.json` via `spawnSync`, aggregates `deny > ask > allow` across all guards on review presets, degrades `ask` to `deny` under `approvalPolicy: "never"` (or unknown policy), and fails closed on invalid canonical authority, unclassified agents, Cordis hook exceptions, or guard errors/timeouts.

**Assembly.** Single dispatch chokepoint `evaluateToolCall()` in `plugins/soleur/dsh/plugin.ts`, invoked exclusively from `plugins/soleur/dsh/cordis-host.ts`'s `try/catch`-wrapped `tool/call` pre-waterfall listener. Authority is read directly from canonical `plugins/soleur/hooks/hooks.json`, `plugins/soleur/.claude-plugin/agents.manifest.json`, and `plugins/soleur/hooks/*.sh` via bounded `O_NOFOLLOW | O_NONBLOCK` reads (root anchored at `/` if unresolved).

**Anchor.** Direct runtime reads of canonical `hooks.json` and `.claude-plugin/agents.manifest.json` (no secondary copy that can drift out of sync), paired with `dsh-dispositions.test.ts` cross-checking `hooks.json` against `.claude/hooks/dsh-dispositions.tsv`.

**Threat model.** Accidental drift, preview Cordis API exceptions, and model-controlled shell/workdir inputs (accepted residual: a hijacked process running outside DSH with runtime env vars unset, matching ADR-264's documented trust boundary).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Return `allow` when canonical `hooks.json` or `agents.manifest.json` is missing, malformed, symlinked, or references an empty guard script | RED (`dsh-plugin.test.ts` `AUTHORITY_INVALID` case) |
| 2 | Skip running guards when resolved `bashGuards` is empty (`0 checked` exits allow) | RED (`dsh-plugin.test.ts` empty-guard-set dispatch case) |
| 3 | Return early on an `ask` from guard #1 (`destructive-command-guard.sh`) on a review preset, skipping guard #2 (`review-seat-guard.sh`) `deny` | RED (`dsh-plugin.test.ts` `deny > ask > allow` review-seat aggregation case) |
| 4 | Resolve a guard `ask` verdict as `allow` when `approvalPolicy === "never"` or `approvalPolicy` is `undefined`/unknown | RED (`dsh-plugin.test.ts` `APPROVAL_POLICY_NEVER_DENIED` case) |
| 5 | Swallow a thrown exception inside `cordis-host.ts` `tool/call` listener and let tool execution proceed | RED (`dsh-plugin.test.ts` stub-Cordis-`ctx` exception fail-closed case) |
| 6 | **Harness row (RED):** Disable the `expect(result.kind).toBe("deny")` assertion inside the guard-timeout test helper | RED (assertion count / mutation verification) |
| 7 | **Must-PASS non-canonical:** Main-session (`DSH_BUILT_IN_CLASSIFICATIONS`) `git status` shell call AND review-preset read-only `git log -1` shell call with valid `cwd` | PASS (`kind === "allow"`) |

### Guard 2 — Bidirectional Linked-Worktree `registerWritableRoot` Containment (`dsh/plugin.ts`)

**Property.** `resolveValidatedGitCommonDir()` returns `{ kind: "ok", gitCommonDir }` only for non-review sessions whose `.git` file (opened `O_NOFOLLOW`) points to a worktree gitdir whose `commondir` resolves to a genuine regular git common directory (`HEAD`, `objects/`, `worktrees/`) AND whose `<worktreeGitDir>/gitdir` regular non-symlink file resolves via `realpathSync` back to `realpathSync(<sessionDir>/.git)`.

**Assembly.** Single helper `resolveValidatedGitCommonDir(sessionDir, agentClass)` in `plugins/soleur/dsh/plugin.ts`, the sole caller of `cordisHost.registerWritableRoot()`.

**Anchor.** Structural filesystem boundary enforced by `dsh-plugin.test.ts` synthetic temp-repo fixtures (including cross-repo hijack and OS ancestor-symlink fixtures).

**Threat model.** Deliberate evasion via crafted `.git` `gitdir:` file inside an untrusted checkout attempting to gain write access to another local repository's `.git/hooks/` (accepted residual: host-level git hooks executed outside DSH sandbox by the user's own terminal).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Omit the bidirectional `<worktreeGitDir>/gitdir` back-pointer check so `.git` pointing at a victim repo's `.git/worktrees/x` is accepted | RED (`dsh-plugin.test.ts` cross-repo hijack refusal) |
| 2 | Bypass `resolveValidatedGitCommonDir` (zero validation calls) and call `registerWritableRoot` unconditionally | RED (`dsh-plugin.test.ts` spy/dispatch verification) |
| 3 | Allow `registerWritableRoot` on a second call when `agentClass === "review"` after a compliant non-review session | RED (`dsh-plugin.test.ts` review-preset refusal) |
| 4 | Follow a symlinked `.git` or symlinked `commondir` entry without `O_NOFOLLOW` rejection | RED (`dsh-plugin.test.ts` symlink refusal) |
| 5 | **Harness row (RED):** Point the test fixture's `.git` at a valid real worktree while asserting `denied` | RED (must-PASS fixture catches overly broad refusal) |
| 6 | **Must-PASS non-canonical:** Real temporary linked worktree (`git worktree add`, invoked from a nested subdirectory and under an OS-symlinked parent like `/tmp`) for a non-review session | PASS (`kind === "ok"`) |

### Guard 3 — DSH Hook Disposition Ledger Completeness (`dsh-dispositions.test.ts`)

**Property.** Every hook registration in `plugins/soleur/hooks/hooks.json` plus `.claude/hooks/session-rules-loader.sh` appears once in `.claude/hooks/dsh-dispositions.tsv` with a valid 7-column row and disposition enum.

**Assembly.** `plugins/soleur/test/dsh-dispositions.test.ts` reading `plugins/soleur/hooks/hooks.json` and `.claude/hooks/dsh-dispositions.tsv` directly from disk.

**Anchor.** Cross-file set equality against independently owned `plugins/soleur/hooks/hooks.json` (adding a Claude hook without updating `dsh-dispositions.tsv` drives CI RED).

**Threat model.** Accidental drift when new hooks are added to `hooks.json` or renamed.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Append a new hook entry to a temp copy of `hooks.json` missing from `dsh-dispositions.tsv` | RED |
| 2 | Return `0` parsed entries from `hooks.json` parser (vacuous empty-set dispatch) | RED (explicit `>= 1` non-empty floor per `AP-023`) |
| 3 | Add a second malformed/unknown-disposition row after a compliant first row in `dsh-dispositions.tsv` | RED |
| 4 | **Harness row (RED):** Drop the disposition-enum validator check in the helper | RED (fixture mismatch test fails) |
| 5 | **Must-PASS non-canonical:** Fixture with an extra `hooks.json` entry validly declared `absent-with-reason` with rationale in all 7 columns | PASS |

### Guard 4 — Offline DSH Adapter Verifier (`plugins/soleur/scripts/dsh-check.ts`)

**Property.** `dsh-check.ts` verifies plugin root identity (`.claude-plugin/plugin.json` `"name": "soleur"`), canonical `hooks.json` + `agents.manifest.json` integrity, `dsh-dispositions.tsv` parity, `packages/dsh-plugin/package.json` (`"type": "module"`, `"license": "BUSL-1.1"`, zero `@deepseek-ai/*` deps), and zero hardcoded `/home/` or `/Users/` paths, emitting `dsh-adapter: ok` on pass and distinguishing `UNVERIFIABLE` vs `FAIL` (`AP-021`).

**Assembly.** `plugins/soleur/scripts/dsh-check.ts`, invoked by `plugins/soleur/test/dsh-plugin.test.ts` and `Observability.discoverability_test`.

**Anchor.** Reads canonical repo files directly from disk with zero stored self-hashes.

**Threat model.** Accidental drift across bundle manifests, `cordis.patch.yml`, or `hooks.json` edits.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Embed a literal `/home/` or `/Users/` path in `cordis.patch.yml` or add a `@deepseek-ai/*` dependency to `packages/dsh-plugin/package.json` | RED |
| 2 | Empty the verifier check list so `dsh-check.ts` runs `0` checks and prints `dsh-adapter: ok` | RED (explicit check-count floor per `AP-023`) |
| 3 | Break a second check (`agents.manifest.json` invalid JSON) while the first check (`plugin.json`) stays clean | RED |
| 4 | **Harness row (RED):** Point `dsh-check.ts` at an unreadable directory and assert `FAIL` instead of `UNVERIFIABLE` | RED (`AP-021` diagnostic honesty case) |
| 5 | **Must-PASS non-canonical:** Fresh temporary plugin tree copy with valid `plugin.json`, `hooks.json`, `agents.manifest.json`, and `packages/dsh-plugin/package.json` | PASS (`dsh-adapter: ok`) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] add support for the latest Deepseek Harness, the same way we added support for other harnesses in Soleur" | FR1–FR6 / Slices 0–2 / `lib/harness.ts` + `plugins/soleur/dsh/` | mapped |
| 2 | "[operator scope] Local DSH plugin adapter (full OpenCode/Codex parity) — Add dsh to Harness union, tool-map, workflow-fidelity, INSTRUCTIONS.md, installable Cordis bundle/adapter reusing canonical skills & agents, hook disposition ledger, privacy/residency docs, and CI drift/parity tests. Local CLI/web only; no hosted Concierge sandbox changes." | Phase 0 (`measurements.md`), Phase 1 (`harness.ts`, `harness-tool-map.ts`, `workflow-fidelity.ts`, `dsh/INSTRUCTIONS.md`, `dsh-dispositions.tsv`), Phase 2 (`cordis-host.ts`, `plugin.ts`, `packages/dsh-plugin/`, `dsh-check.ts`, `dsh-plugin.test.ts`, developer docs) | mapped |
| 3 | "[operator approach] Approach A — Thin Cordis bundle (local/git install first), 3 slices, Developer Preview under Post-MVP / Later, defer @soleur/dsh npm publish & marketing until preview stabilizes (confirms #13980 soft-freeze override)" | Phases 0–2 (PR 1 + PR 2), `packages/dsh-plugin/` (`private: true`), deferred `#14822`, Technical-register docs only | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `measurements.md` (Phase 0 / Slice 0) | "Approach A — Thin Cordis bundle (local/git install first), 3 slices" (asks 1–3) | asked |
| `plugins/soleur/lib/{harness.ts,harness-tool-map.ts,workflow-fidelity.ts}` | "Add dsh to Harness union, tool-map, workflow-fidelity" (ask 2) | asked |
| `plugins/soleur/scripts/lib/operator-script.sh` | — | inferred — justification: ADR-264 security invariant (`single-user incident` threshold); without DSH runtime env recognition in `soleur_op_in_agent_harness()`, a pty inside DSH bypasses staged `--apply` refusal. |
| `plugins/soleur/dsh/{INSTRUCTIONS.md,cordis-host.ts,plugin.ts,cordis.patch.yml}` | "INSTRUCTIONS.md, installable Cordis bundle/adapter reusing canonical skills & agents... privacy/residency docs" (ask 2) | asked |
| `packages/dsh-plugin/{package.json,tsconfig.json,README.md}` & `plugins/soleur/scripts/{dsh-check.ts,dsh-live-canary.sh}` | "installable Cordis bundle/adapter... CI drift/parity tests" (asks 2–3) | asked |
| `.claude/hooks/dsh-dispositions.tsv` & `plugins/soleur/test/{dsh-dispositions.test.ts,dsh-plugin.test.ts}` | "hook disposition ledger... CI drift/parity tests" (ask 2) | asked |
| `plugins/soleur/commands/{go.md,help.md}` & `skills/{go,sync,help}/SKILL.md` headers | "the same way we added support for other harnesses in Soleur" (asks 1–2) | asked |
| `README.md`, `plugins/soleur/README.md`, `docs/pages/{getting-started,skills,agents}.njk`, `docs/llms.txt.njk` | "privacy/residency docs... CI drift/parity tests" (ask 2; `components.test.ts` + `harness-claim-parity.test.ts` require parity across these exact developer docs) | asked |
| `ADR-357-add-a-dsh-plugin-adapter.md` & `diagrams/{model.c4,views.c4,model.likec4.json}` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) mandates shipping the ADR and C4 update in the same plan whenever a new harness integration / trust boundary is introduced. |
| `plugins/soleur/test/{harness,workflow-fidelity,harness-tool-map,agent-liveness,pr-merge-poll,harness-parity-tree,components}.test.ts` | — | inferred — justification: existing CI pins (`pr-merge-poll.test.ts`, `harness-tool-map.test.ts`, `harness-parity-tree.test.ts`, `components.test.ts`) break if `"dsh"` is added without updating them. |

### Split Assessment

- Subsystems touched: `4` — `plugins/soleur`, `packages`, `.claude`, `knowledge-base` (plus root `README.md`)
- Planned files: `~26` | Estimated changed lines: `~1250` (reduced ~550 lines after Plan Review cuts!)
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines
- Recommendation: `split` — execute cleanly across two honest PRs (zero unimplemented runtime claims on `main` per `AP-021`):
  1. **PR 1 (Slice 0 + Slice 1):** `measurements.md` + `Harness` union, `harness-tool-map.ts`, `workflow-fidelity.ts`, `operator-script.sh`, `dsh/INSTRUCTIONS.md`, `.claude/hooks/dsh-dispositions.tsv` (runtime hooks `absent-with-reason`), `ADR-357` (`adopting`) + C4 diagrams, `commands/{go,help}.md` + `skills/{go,sync,help}/SKILL.md` headers, and Slice-1 tests (~15 files, ~550 lines).
  2. **PR 2 (Slice 2):** `dsh/cordis-host.ts`, `dsh/plugin.ts`, `dsh/cordis.patch.yml`, `packages/dsh-plugin/{package.json,tsconfig.json,README.md}`, `dsh-check.ts`, `dsh-plugin.test.ts`, `dsh-live-canary.sh`, `dsh-dispositions.tsv` `bind`/`downgraded` upgrades, developer docs (`README.md`, `plugins/soleur/README.md`, `getting-started.njk`, `llms.txt.njk`, `skills.njk`, `agents.njk`) + `components.test.ts`, and `ADR-357` flip to `accepted` (~13 files, ~700 lines).

## Domain Review

**Domains relevant:** Product, Legal, Engineering, Marketing *(carried forward from `knowledge-base/project/brainstorms/2026-12-27-dsh-harness-adapter-brainstorm.md` `## Domain Assessments`; zero UI-surface files in `## Files to Create` / `## Files to Edit`, so Product/UX Gate tier is `NONE`)*

**Brainstorm-recommended specialists:** none

### Product

**Status:** reviewed (carry-forward from brainstorm)
**Assessment:** Confirmed `#13980` off-ICP soft-freeze override recorded under `#6 Post-MVP / Later`; requires explicit **Developer Preview** badging, prominent default-ON session-log upload warning, clean install/verify/remove UX, and zero leakage onto Segment B founder surfaces.

### Legal

**Status:** reviewed (carry-forward from brainstorm)
**Assessment:** **Conditional Pass** for strictly local-only scope with zero `docs/legal/*` or `TC_VERSION` edits, conditioned on all 5 guardrails: trademark-safe `dsh` naming + non-endorsement notice (`BRAND_GUIDELINES.md`), prominent session-log upload + auxiliary-task DeepSeek egress + `SAFETY.md` warnings, zero outbound network fetches from Soleur scripts, clean-room code with zero MPL-2.0 dependency, and zero `apps/web-platform/**` or Jikigai-keyed DeepSeek API runs. *(Advisory `soleur:gdpr-gate` also executed at Phase 2.7 for `single-user incident` + artifact distribution surface: 0 canonical regex matches, 0 Critical/Art. 9 findings, 1 Important Chapter V advisory already covered by CLO Guardrails #2 & #5.)*

### Engineering

**Status:** reviewed (carry-forward from brainstorm + Plan Review consolidation)
**Assessment:** Simplified Approach A across PR 1 (Slice 0 + Slice 1) and PR 2 (Slice 2): direct canonical manifest loading (`hooks.json` + `agents.manifest.json`), Node.js ESM `cordis-host.ts` structural seam with zero `@deepseek-ai/*` runtime imports, bidirectional `gitdir:`/`commondir` containment, review-seat `deny > ask > allow` aggregation, and `tsc --noEmit` strictness gate.

### Marketing

**Status:** reviewed (carry-forward from brainstorm)
**Assessment:** Technical-register developer docs only (`README.md`, `plugins/soleur/README.md`, `dsh/INSTRUCTIONS.md`, `getting-started.njk`, `llms.txt.njk`, `skills.njk`, `agents.njk`, landing in PR 2 after runtime enforcement exists); zero Segment B offer pages or founder blog edits; BSL-1.1 vs MIT separation; external developer-channel announcements decoupled from the build PR.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (Slice 0 Measurement & Go/No-Go Gate):** `knowledge-base/project/specs/feat-dsh-harness/measurements.md` records pinned DSH version/commit and observed results for all 10 measurement anchors before any hook binding lands; if Cordis external bundles or non-forgeable `tool/call` hooks fail, work halts and reports to the operator.
- [ ] **AC2 (Core Harness & Tool-Map):** `detectHarness({ SOLEUR_DSH_RUNTIME: "1" })` returns `"dsh"`, does not shadow `CLAUDECODE` or `OPENCODE`, and does not let ambient `DSH_HOME` outrank active runtimes; `harness-tool-map.test.ts` includes `dsh` in `TABLES` covering all 47 `CLAUDE_CODE_TOOLS`; `workflow-fidelity.ts`, `agent-liveness.ts`, and `pr-merge-poll.test.ts` pass for `"dsh"` with exhaustive `never` switches.
- [ ] **AC3 (Canonical Skill Reuse & Overlays):** Canonical `plugins/soleur/skills/` mounts directly (zero duplicated skill files, `0` words added to `SKILL_DESCRIPTION_WORD_BUDGET`); runtime DSH entry overlays expose `/go`, `/sync`, `/help` reading canonical `commands/*.md` and `/soleur-plan` resolving DSH's built-in `/plan` collision (with `/version` omitted to preserve zero outbound network fetches).
- [ ] **AC4a (Fail-Closed Guards & Rule Loading):** `dsh/plugin.ts` reads canonical `hooks.json` + `.claude-plugin/agents.manifest.json` (`O_NOFOLLOW | O_NONBLOCK`), enforces `browser-snapshot-credential-guard.sh`, `destructive-command-guard.sh`, and `review-seat-guard.sh` via `spawnSync` (wire tool normalized to `"Bash"`, `tool_input` passed whole, `workdir` correlated, review-seat `deny > ask > allow` aggregation), fails closed (`AUTHORITY_INVALID` / `GUARD_RUN_FAILURE` / `UNCLASSIFIED_AGENT`), allows classified main/built-in agents (`DSH_BUILT_IN_CLASSIFICATIONS`), degrades `ask` to `deny` under `approvalPolicy: "never"` or unknown policy (`APPROVAL_POLICY_NEVER_DENIED`), and injects `AGENTS.rules.md` (silent no-op when absent in non-Soleur repos, refuses symlinks, deduplicated `bare-root-cwd-guard.sh`).
- [ ] **AC4b (Stage-Approval Harness Check):** `soleur_op_in_agent_harness` in `plugins/soleur/scripts/lib/operator-script.sh` returns `0` when `SOLEUR_DSH_RUNTIME=1` (preventing pty bypass of `soleur_op_ack_or_die`).
- [ ] **AC5 (70 Presets & Bidirectional Worktree Safety):** All 70 canonical agents register dynamically from `.claude-plugin/agents.manifest.json` as DSH `agent_preset`s with Claude `model:` aliases stripped; review seats run `read-only` with write/edit/patch tools disallowed and shell guarded by `review-seat-guard.sh`; `resolveValidatedGitCommonDir()` enforces bidirectional `gitdir`/`commondir` linkage (`O_NOFOLLOW`) and rejects cross-repo hijacks, symlinks, non-git directories, and review presets before calling `registerWritableRoot()`.
- [ ] **AC6 (Dispositions, ADR & C4):** `.claude/hooks/dsh-dispositions.tsv` accounts for every registration in `plugins/soleur/hooks/hooks.json` + `session-rules-loader.sh` (honest `absent-with-reason` in PR 1, upgraded to `bind`/`downgraded` in PR 2); `ADR-357-add-a-dsh-plugin-adapter.md` is committed (`adopting` in PR 1, `accepted` in PR 2); `model.c4`, `views.c4`, and `model.likec4.json` (regenerated via `scripts/regenerate-c4-model.sh`) render `#external` `dsh` in both `context` and `containers` views with green `c4-count-parity.test.sh` + `c4-code-syntax.test.ts` + `c4-render.test.ts`.
- [ ] **AC7 (CLO & CMO Compliance):** Zero `"DeepSeek Harness"` identifiers in code/package/dir/script names; prominent Developer Preview, default-ON session-log upload + auxiliary-task DeepSeek egress, `SAFETY.md`, and trademark non-endorsement notices present in `dsh/INSTRUCTIONS.md`, `packages/dsh-plugin/README.md`, `README.md`, `plugins/soleur/README.md`, `getting-started.njk`, and first-load Cordis warning; `"license": "BUSL-1.1"` and zero `@deepseek-ai/*` deps in `packages/dsh-plugin/package.json`; zero outbound network fetches in Soleur scripts; zero diff under `apps/web-platform/**` or `docs/legal/**`.

### Non-Functional & Quality Gates

- [ ] **AC8 (Typecheck, Drift & Parity Tests):** `npx --no-install tsc -p packages/dsh-plugin/tsconfig.json --noEmit`, `bun plugins/soleur/scripts/dsh-check.ts`, `dsh-dispositions.test.ts`, `dsh-plugin.test.ts`, `harness.test.ts`, `harness-tool-map.test.ts`, `workflow-fidelity.test.ts`, `pr-merge-poll.test.ts`, `agent-liveness.test.ts`, `components.test.ts`, `harness-parity-tree.test.ts`, `harness-claim-parity.test.ts`, `go-session-gates.test.sh`, `go-hold-routing.test.sh`, `segment-b-positioning-guard.test.ts`, `marketing-content-drift.test.ts`, `seo-aeo-drift-guard.test.ts`, and `apps/web-platform/test/plugin-root-anchoring.test.ts` all pass deterministically with ambient harness env vars isolated.
- [ ] **AC9 (Live Canary & CI):** `plugins/soleur/scripts/dsh-live-canary.sh` (with inherited `HARNESS_ENV_KEYS` scrubbed) passes against the pinned DSH binary in an isolated temp `DSH_HOME`, and CI's required `test` check passes on the pushed head.

## Test Scenarios

- **`[unit]` Harness detection precedence (`harness.test.ts`):** Given clean `savedEnv` with `SOLEUR_DSH_RUNTIME=1`, when `detectHarness(env)` runs, then it returns `"dsh"`; given both `CLAUDECODE=1` and `DSH_HOME=/tmp/dsh`, then it returns `"claude"`.
- **`[unit]` Tool-map completeness (`harness-tool-map.test.ts`):** Given `DSH_INSTRUCTIONS`, when parsed against all 47 `CLAUDE_CODE_TOOLS` symbols, then every symbol referenced in plugin prose has a non-empty DSH translation (`>= 30` rows).
- **`[unit]` Fail-closed guard & Cordis exception containment (`dsh-plugin.test.ts`):** Given missing/malformed/symlinked canonical manifests, guard timeout/non-zero exit, unclassified agent id, or a thrown error in stub `cordis-host.ts`, when `evaluateToolCall()` handles a shell command, then it returns `{ kind: "deny" }` with structured reason code (`AUTHORITY_INVALID` / `GUARD_RUN_FAILURE` / `UNCLASSIFIED_AGENT` / `SOLEUR_DSH_GUARD_ERROR`).
- **`[unit]` Review-seat `deny > ask > allow` & read-only shell (`dsh-plugin.test.ts`):** Given a `review` preset running `git log -1`, then `evaluateToolCall()` returns `{ kind: "allow" }`; given a `review` preset running a command where guard #1 returns `ask` and `review-seat-guard.sh` returns `deny`, then `evaluateToolCall()` returns `{ kind: "deny" }`.
- **`[unit]` Headless `ask -> deny` & live `/permission` policy (`dsh-plugin.test.ts`):** Given a shell command whose guard returns `ask` and live `approvalPolicy` is `"never"` or `undefined`, when `evaluateToolCall()` runs, then it returns `{ kind: "deny", code: "APPROVAL_POLICY_NEVER_DENIED" }`; given `approvalPolicy: "ask"`, then it delegates to the approval seam and fails closed on rejection/timeout.
- **`[unit]` Bidirectional `gitdir:` containment (`dsh-plugin.test.ts`):** Given a real linked git worktree in a temp dir (including from a nested subdirectory and under a symlinked OS parent `/tmp`), when `resolveValidatedGitCommonDir()` runs for a non-review session, then it returns `{ kind: "ok", gitCommonDir }`; given an ordinary non-worktree repo, `{ kind: "absent" }`; given a cross-repo `.git` hijack, a symlinked `.git`/`commondir`, a non-git directory, or a `review` session, `{ kind: "denied" }` with `SOLEUR_DSH_WORKTREE_GRANT_DENIED`.
- **`[unit]` 70 dynamic agent presets & `AGENTS.rules.md` (`dsh-plugin.test.ts`):** Given canonical `.claude-plugin/agents.manifest.json`, when preset registration runs, then exactly `70` presets register with zero Claude `model:` aliases and `read-only` sandbox on all `soleur:engineering:review:*` + `git-history-analyzer` presets; absent `AGENTS.rules.md` in a non-Soleur temp repo is a silent no-op while a symlinked `AGENTS.rules.md` is refused.
- **`[unit]` `operator-script.sh` pty protection (`dsh-plugin.test.ts`):** Given `SOLEUR_DSH_RUNTIME=1`, when `soleur_op_in_agent_harness` runs, then it exits `0` so `soleur_op_ack_or_die` refuses typed pty approval.
- **`[integration]` Offline verifier & disposition gates (`dsh-check.ts`, `dsh-dispositions.test.ts`):** Given canonical repo files, when `bun plugins/soleur/scripts/dsh-check.ts` and `dsh-dispositions.test.ts` run, then both pass (`dsh-adapter: ok`) and every Guard 1–4 mutation drives its test RED.
- **`[e2e]` Live DSH canary (`dsh-live-canary.sh` — `pyramid-justified: verifies real Cordis bundle loading, 70 presets, guard denial, read-only review pass, and linked-worktree git commit against pinned external dsh binary`):** Given isolated temp `DSH_HOME`, scrubbed `HARNESS_ENV_KEYS`, and temp linked git worktree, when `dsh-live-canary.sh` boots `packages/dsh-plugin/` on the pinned `dsh` release, then all 70 presets load, destructive and review-seat write shell commands are denied, review-seat `git log` succeeds, and a benign commit in the linked worktree succeeds.

## References & Research

- Brainstorm: `knowledge-base/project/brainstorms/2026-12-27-dsh-harness-adapter-brainstorm.md`
- Spec: `knowledge-base/project/specs/feat-dsh-harness/spec.md`
- Tracking issue: `#14820` | Deferred npm issue: `#14822` | Draft PR: `#14816`
- Governing ADRs: `ADR-151`, `ADR-179`, `ADR-215`, `ADR-223`, `ADR-224`, `ADR-226`, `ADR-245`, `ADR-254`, `ADR-264`, `ADR-274`, `ADR-291`, `ADR-332`, `ADR-334`, `ADR-339`
- Upstream repository (MIT): `https://github.com/deepseek-ai/deepseek-harness` (`README.md`, `SAFETY.md`, `BRAND_GUIDELINES.md`, `docs/cli-help.md`, `docs/agent-lifecycle.md`, `docs/user/guide/providers.md`)
- Reference implementations in repo: `plugins/soleur/opencode/plugin.ts`, `plugins/soleur/antigravity/INSTRUCTIONS.md`, `plugins/soleur/scripts/lib/operator-script.sh`

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Never edit inside `<!-- eval-gate:block:go-routing:start/end -->` in `plugins/soleur/commands/go.md` — keep all DSH edits inside the 3 `<!-- harness-forms:start/end -->` blocks and update `result.totals.EXEMPT` in `plugins/soleur/test/harness-parity-tree.test.ts` in the same commit.
- Never flip `plugins/soleur/skills/{go,sync,help}/SKILL.md` to `user-invocable: true` (duplicates Claude Code's `/` menu) and check `scripts/lint-skill-body-budget.py` after any header edit.
- Provisional ordinal `ADR-357` MUST be re-verified against freshly fetched `origin/main` before merge (`scripts/check-adr-ordinals.sh`); if renumbered, sweep the plan, `tasks.md`, and ACs in the same edit.
- Never bind `agent/turn-stopping` or `agent_preset` hooks without a committed live measurement anchor in `measurements.md` (AP-021).
