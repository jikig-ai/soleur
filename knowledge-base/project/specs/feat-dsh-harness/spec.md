---
title: Local DSH Plugin Adapter (Compatible with DeepSeek Harness)
status: specified
date: 2026-12-27
branch: feat-dsh-harness
issue: 14820
pr: 14816
lane: cross-domain
brand_survival_threshold: single-user incident
brainstorm: knowledge-base/project/brainstorms/2026-12-27-dsh-harness-adapter-brainstorm.md
measurements: knowledge-base/project/specs/feat-dsh-harness/measurements.md
---

# Feature: Local DSH Plugin Adapter (Compatible with DeepSeek Harness)

## Problem Statement

Soleur supports seven local agent harnesses (`claude`, `grok`, `codex`, `devin`, `cursor`, `opencode`, `antigravity`). Developers adopting **DSH** (`deepseek-ai/deepseek-harness`, MIT, Cordis plugin runtime) today cannot run Soleur's canonical workflow lifecycle, 70 domain agents, or fail-closed safety guards: `detectHarness()` classifies the session as `"unknown"`, routing instructions emit Claude-only tool names, `AGENTS.md` loads only the 5 kB ID index without `AGENTS.rules.md` (ADR-151), `skills/{go,sync,help}/SKILL.md` are hidden by `user-invocable: false` and carry Devin shims, linked git worktrees fail under `workspace-write` sandbox rules, and DSH's built-in `/plan` collides at byte 0 with Soleur's `plan` skill.

This spec defines a local-only **Developer Preview** DSH adapter at OpenCode/Codex parity (`Ref #14820`, explicit operator override of the `Ref #13980` off-ICP multi-harness soft freeze, tracked under `#6 Post-MVP / Later`).

> **Trademark & Independence Notice:** DeepSeek Harness is a registered trademark of DeepSeek. Soleur is an independent project and is not affiliated with or endorsed by DeepSeek.

## Goals

- Enable developers running DSH locally (CLI or local Web UI) to run Soleur's canonical skills, 70 domain agents, and full workflow lifecycle (`brainstorm → plan → work → review → qa → compound → ship`) with fail-closed safety guards.
- Reuse canonical `plugins/soleur/skills/` (0 skill copies; `0` words added to `SKILL_DESCRIPTION_WORD_BUDGET`) and canonical bash guard scripts via `spawnSync` (ADR-245 single hook code tree).
- Confine all breaking-preview `@deepseek-ai/dsh*` Cordis API calls inside one thin `plugins/soleur/dsh/cordis-host.ts` isolation seam (~150 LOC) with fail-closed behavior on hook/authority/guard errors.
- Satisfy all five CLO conditional-pass guardrails (trademark-safe `dsh` naming, prominent session-log upload + auxiliary-task egress + `SAFETY.md` warnings, zero outbound network fetches from Soleur scripts, clean-room code with zero MPL-2.0 dependency, and zero `apps/web-platform/**` or `docs/legal/*` edits).
- Gate every hook binding and wire schema on live empirical measurements captured in `knowledge-base/project/specs/feat-dsh-harness/measurements.md` (AP-021).

## Non-Goals

- **Hosted Concierge / `apps/web-platform/**` runtime:** Strictly out of scope; `OPENCODE_PRODUCTION_ROUTE_ROWS` (`opencode-deepseek-model1` `EXCLUDED` / `euEligible: false`) remains untouched, and zero Jikigai-keyed or operator-assisted runs use DeepSeek official API.
- **No `docs/legal/*` or `TC_VERSION` (`2.6.2`) edits:** Preserved by keeping scope strictly local and performing zero outbound network fetches from Soleur scripts.
- **No `@soleur/dsh` npm publication in this PR (Ref #14822):** Deferred to a tracked follow-up issue until upstream DSH exits breaking developer preview.
- **No external marketing campaign or Segment B founder-surface edits:** Zero edits to `index.njk`, `pricing.njk`, `ai-cto.njk`, `about.njk`, or `docs/blog/`; external developer-channel announcement decoupled until upstream preview stabilizes.
- **No `harness-model-map.ts` SKU mapping for DSH:** DSH inherits the active session model initially (matching Codex, Devin, and Antigravity).
- **No Antigravity doc-parity backfill (`Ref #11833`, `Ref #13021`):** Tracked separately; this PR ensures DSH itself satisfies all doc/claim parity checks.

## Functional Requirements

### FR1: Live Measurement Gate (Slice 0 — AP-021)

Before binding any Cordis hook, tool translation, or runtime env marker, execute a live probe against a pinned `deepseek-ai/deepseek-harness` release and commit the verified measurements to `knowledge-base/project/specs/feat-dsh-harness/measurements.md`. Required anchors:

- Child-shell env propagation (`SOLEUR_DSH_RUNTIME`, `CLAUDE_PLUGIN_ROOT`, `DSH_HOME`).
- Exact wire tool names and working-directory (`cwd`/`workdir`) fields on `tool/call`.
- `agent_preset` identity availability and non-forgeability on `tool/call`.
- `ask` vs `deny` behavior through `@deepseek-ai/dsh-user-approval` under both `policy: ask` and `policy: never`.
- `agent/turn-stopping` re-entry safety and single-block cap semantics.
- Linked git worktree writes under `workspace-write` after `registerWritableRoot(<git-common-dir>)`.
- `/plan` byte-0 UI collision vs model-invoked `skill("plan")` and higher-rank overlay precedence over `skills/{go,sync,help}/SKILL.md`.

Unmeasured surfaces remain unmeasured (`absent-with-reason`); never bind or claim an unmeasured hook.

### FR2: Core Harness Registration & Routing Parity (Slice 1)

- Add `"dsh"` to `Harness` in `plugins/soleur/lib/harness.ts` along with `LIVENESS_CAPABILITIES` (`inBandNudge: true`, `asyncWait: true`, `childDiskHeartbeat` per Slice 0, `subagentHooks` per Slice 0), `detectHarness()`, `formatSkillInvocation()`, `invokeSkill()` (`tool: "skill"`, bare kebab-case), `formatAgentSpawn()`, `spawnAgent()` (`tool: "subagent"`), `pollInstructions()`, and `routingInstructions()`.
- Export `DSH_INSTRUCTIONS` in `plugins/soleur/lib/harness-tool-map.ts` and register `{ harness: "dsh", table: dsh }` in `TABLES` in `plugins/soleur/test/harness-tool-map.test.ts` covering all 47 `CLAUDE_CODE_TOOLS` entries.
- Add `"dsh"` arms to `plugins/soleur/lib/workflow-fidelity.ts` (`formatSkillRef`, `workflowFidelityInstructions`) and verify `plugins/soleur/lib/pr-merge-poll.ts` passes `pr-merge-poll.test.ts` (`GH_STDOUT_ONLY_READ`, `[ship.phase7.queue_wait]`, `[ship.phase7.disarmed]`).
- Update `plugins/soleur/commands/go.md` (`<!-- harness-forms -->` blocks only — zero edits inside `<!-- eval-gate:block:go-routing -->`), `plugins/soleur/commands/help.md`, and the "Which harness this body is for" headers of `plugins/soleur/skills/{go,sync,help}/SKILL.md`.

### FR3: Canonical Skill Reuse, Entry Overlay & `/plan` Collision Resolution (Slice 2)

- Mount canonical `plugins/soleur/skills/` directly via DSH's skill filesystem/registry (zero duplication of the 114 skills; `0` words consumed from `SKILL_DESCRIPTION_WORD_BUDGET`).
- Provide a higher-rank DSH entry overlay for `go`, `sync`, and `help` reading canonical `commands/{go,sync,help}.md` so `/go`, `/sync`, `/help` are user-invocable and never surface Devin CLI shim prose. Omit `/version` (canonical `commands/version.md` is Claude-Code-only and queries `github.com`, which would violate CLO Guardrail #3's zero outbound network fetches).
- Keep canonical `plan` skill directory unchanged; register a DSH-only `/soleur-plan` command alias and document `/go plan <...>`, model `skill("plan")`, and accidental-`/plan` recovery in `dsh/INSTRUCTIONS.md`, `commands/help.md`, and `workflowFidelityInstructions("dsh")`.

### FR4: Dynamic 70-Agent Presets & Review-Seat Isolation (Slice 2)

- Dynamically register all 70 canonical Soleur agents (`walkAgents()` / `EXPECTED_SOLEUR_AGENT_COUNT = 70`) as DSH `agent_preset` entries at Cordis load time, omitting Claude `model:` aliases (`haiku`/`sonnet`/`opus`/`inherit`) so children inherit the active session model.
- Configure review/audit presets (`soleur:engineering:review:*` + `git-history-analyzer`) with `read-only` sandbox policy, write/edit/patch tools disallowed, and shell kept enabled under fail-closed `review-seat-guard.sh` enforcement (`deny > ask > allow`).

### FR5: Privacy, Safety & Trademark Disclosures (CLO & CMO Mandatory)

- `plugins/soleur/dsh/INSTRUCTIONS.md`, `packages/dsh-plugin/README.md`, `README.md`, `plugins/soleur/README.md`, `plugins/soleur/docs/pages/getting-started.njk`, and a one-time per-profile first-load runtime notice in `dsh/cordis-host.ts` MUST prominently state:
  1. **Developer Preview & Unaudited Notice:** DSH is an experimental, unaudited third-party developer preview (`SAFETY.md`) with breaking changes expected; Soleur offers best-effort compatibility on pinned versions with no security warranty.
  2. **Session-Log Upload & Auxiliary-Task Egress Warning:** DSH enables `"Upload session log when using the official model API"` by default, and auxiliary tasks (titles, Timeline, Auto review) may send session events/environment metadata to DeepSeek even when chatting with third-party or local models unless explicitly disabled; EU/EEA and confidentiality-sensitive users must disable both before use; DeepSeek is not a Jikigai processor or sub-processor.
  3. **Trademark & Non-Endorsement Notice:** Use `dsh` in all package, directory, script, command, and union identifiers; use `"compatible with DeepSeek Harness"` in prose only; include explicit non-endorsement notice (`BRAND_GUIDELINES.md`).
  4. **BSL-1.1 vs MIT Separation:** Never describe Soleur as MIT or open source; DSH is MIT, Soleur self-hosted plugin is source-available BSL 1.1.

### FR6: Local/Git Cordis Bundle & Clean Native Install / Verify / Remove (Slice 2)

- Package the adapter as a thin, clean-room `dsh.bundle` (`packages/dsh-plugin/` with `"type": "module"`, `"license": "BUSL-1.1"`, `"private": true`, zero `@deepseek-ai/*` runtime deps) installed/removed natively via `dsh plugin --profile <name> add <local-or-git-path>` / `remove` (or `--patch`), paired with offline read-only `plugins/soleur/scripts/dsh-check.ts`.
- Zero outbound network fetches from any Soleur-authored adapter or verification script.

## Technical Requirements

### TR1: Thin Cordis Host Seam & Fail-Closed Guard Execution

- Isolate all `@deepseek-ai/dsh*` Cordis API imports/calls inside `plugins/soleur/dsh/cordis-host.ts` (~150 LOC).
- `plugins/soleur/dsh/plugin.ts` loads generated authority manifest `dsh/dsh.json` (`bashGuards`, `agentClassifications`, `defaultPolicy: "deny-unclassified"`) and invokes canonical bash guards (`browser-snapshot-credential-guard.sh`, `destructive-command-guard.sh`, `review-seat-guard.sh`) via `spawnSync`.
- Fail closed (`GUARD_RUN_FAILURE` / `AUTHORITY_INVALID` / `UNCLASSIFIED_AGENT`) on missing/corrupt authority, guard timeout/non-zero exit, missing `tool/call` hook, or unclassified agent.
- Under `approvalPolicy: "never"`, any guard `ask` verdict MUST degrade to `deny` (never auto-approve).
- Keep `operator-stage-approval.sh` `absent-with-reason` unless Slice 0 proves atomic command rewrite + interactive approval; add `SOLEUR_DSH_RUNTIME` to `soleur_op_in_agent_harness()` in `plugins/soleur/scripts/lib/operator-script.sh` so pty fallback cannot bypass `--apply` exit 75 (ADR-264).

### TR2: `AGENTS.rules.md` Injection, Runtime Marker & Worktree Sandbox Safety

- Inject `AGENTS.rules.md` (via `.claude/hooks/session-rules-loader.sh` when present, else symlink-refusing frontmatter-stripped read) and `bare-root-cwd-guard.sh` on first `agent/request` (re-armed after `/compact`), closing the ADR-151 pointer-index gap.
- Inject `SOLEUR_DSH_RUNTIME=1` and verified `CLAUDE_PLUGIN_ROOT` into child tool env; rank `SOLEUR_DSH_RUNTIME` below `CLAUDECODE` and above `GROK_HOME`/`DEVIN_HOME` in `detectHarness()` (never let `DSH_HOME` alone shadow active runtimes).
- Before calling `ctx.sandboxPolicy.registerWritableRoot(session, gitCommonDir)` for linked git worktrees, open `.git` and `<worktreeGitDir>/commondir` with `O_NOFOLLOW`, verify `<gitCommonDir>` structure (`HEAD`, `objects/`, `worktrees/`), and require bidirectional linkage (`<worktreeGitDir>/gitdir` regular non-symlink file whose `realpathSync` equals `realpathSync(<sessionDir>/.git)`). Never call `registerWritableRoot` for review/read-only presets.

### TR3: Hook Disposition Ledger (ADR-223) & Wire-Name Lockstep

- Commit `.claude/hooks/dsh-dispositions.tsv` (7-column schema) accounting for every registration in `plugins/soleur/hooks/hooks.json` plus `.claude/hooks/session-rules-loader.sh`.
- If Slice 0 discovers new non-Claude wire tool names, update all three files in lockstep: `plugins/soleur/hooks/lib/hook-tool-kind.sh`, `.claude/hooks/lib/hook-tool-kind.sh`, and `.claude/hooks/security_reminder_hook.py` (pinned by `.claude/hooks/hook-tool-kind.test.sh`).
- Only bind `stop-hook.sh` / `unkept-promise-hook.sh` to `agent/turn-stopping` if Slice 0 proves safe 1-block-per-chain semantics (with the Claude-transcript arm downgraded/fail-open per ADR-334); otherwise record `absent-with-reason`.

### TR4: Architecture Decision Record & C4 Model

- Author a rich ADR (`soleur:architecture create`) with a freshly verified ordinal across `refs/remotes/origin/*` (`scripts/check-adr-ordinals.sh`).
- Update `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4}` and regenerate `model.likec4.json`.

### TR5: Drift, Parity, Security & CI Gates

- Unit & drift suites: `dsh-adapter-drift.test.ts`, `dsh-plugin.test.ts`, `dsh-dispositions.test.ts`, plus updates to `harness.test.ts` & `workflow-fidelity.test.ts` (clearing DSH env keys in `HARNESS_ENV_KEYS`), `harness-tool-map.test.ts`, `pr-merge-poll.test.ts`, `agent-liveness.test.ts`, `components.test.ts` (`harness documentation parity` + `manifestDirs` if a `.dsh-plugin` dir is added), `harness-parity.ts` & `harness-parity-tree.test.ts` (`POPULATION_GLOBS`, `OWN_DSH_*`, `totals.EXEMPT`), and `harness-claim-parity.test.ts`.
- Register any new `*.test.sh` in `scripts/test-all.sh`, `scripts/suite-shard-legs.tsv`, and `scripts/lib/test-affected-paths.sh` (`scripts/lint-orphan-test-suites.sh`).
- Clean-room compliance: zero dependency on MPL-2.0 `dsh-libreoffice-kit`; if any upstream MIT code is adapted, include verbatim MIT notice in `plugins/soleur/NOTICE`.
- Preserve green CI across `segment-b-positioning-guard.test.ts`, `blog-audience-contract.test.ts`, `marketing-content-drift.test.ts`, `seo-aeo-drift-guard.test.ts`, `plugin-root-anchoring.test.ts`, `go-session-gates.test.sh`, and `go-hold-routing.test.sh`.
- Ship a local `dsh-live-canary.sh` smoke script verifying bundle load, 70 presets, fail-closed guards, and linked-worktree git writes against pinned DSH releases.
