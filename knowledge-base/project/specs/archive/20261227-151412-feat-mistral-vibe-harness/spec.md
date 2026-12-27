---
date: 2026-12-27
issue: 14819
lane: cross-domain
brand_survival_threshold: single-user incident
draft_pr: 14815
brainstorm: knowledge-base/project/brainstorms/2026-12-27-mistral-vibe-harness-brainstorm.md
---

# Feature: Native Mistral Vibe (`v3.2+`) CLI Harness Adapter

## Problem Statement

Developers running **Mistral Vibe CLI** (`v3.2.9+`, Apache-2.0) cannot run Soleur natively today: `Harness` in `plugins/soleur/lib/harness.ts` has no `"vibe"` member (falling back to `"unknown"` with Claude-only `Skill`/`Task` instructions), and pointing Vibe directly at `plugins/soleur/` falls back to Vibe's foreign `.claude-plugin/plugin.json` adapter, which explicitly drops all 70 Soleur subagents as unsupported and fails to map Soleur's hook protocol cleanly. Meanwhile, the Oct 2026 issues (`#9648`, `#9650`) assumed Vibe was skills-only without `SessionStart` or blocking hooks — a premise superseded by Mistral Vibe `v3.2.9`'s native **Agent Plugins 1.0** format (`plugin.json`, `ai.mistral.vibe/agents/*.toml`, `ai.mistral.vibe/hooks.toml`).

## Goals

- Add `"vibe"` as a first-class local CLI member of Soleur's `Harness` union (`plugins/soleur/lib/harness.ts`) with full parity across skills, generated subagents, blocking PreToolUse safety guards, liveness capabilities, and routing instructions.
- Ship a drift-gated generated adapter (`plugins/soleur/vibe/`) and a one-command containment-clean installer (`plugins/soleur/scripts/install-vibe-adapter.ts`) with stale-install detection and refresh, zero hand-copied skill trees in git (ADR-245).
- Verify all four ADR-274 / ADR-291 live-evidence points on a real local Mistral Vibe `v3.2.9+` install (using zero Jikigai-billed Mistral credentials per `#14491` D10) and commit `SHAPE-NOTE.md` + `measurements.md` to promote `ADR-357` from `adopting` to `accepted`.
- Keep PR 1 strictly dark (zero public claims in `README.md`, `plugins/soleur/docs/`, or `docs/legal/`), sequencing public install docs and optional dev-channel announcement in deferred follow-up `#14821` after CLO copy sign-off.

## Non-Goals

- Mistral Large 4 API dogfood, hosted Concierge / web-platform `mistral` BYOK provider, or open-weight self-hosting (remains decoupled in `#9648` and `#9649`).
- Any Jikigai-held Mistral credentials, Jikigai-billed dev/CI Vibe runs, or hosted Vibe execution (`#14491` D10 prohibition).
- Any public `"supports Mistral Vibe"`, `"EU-sovereign"`, `"GDPR-certified"`, or `"zero telemetry"` claims in PR 1 (deferred to `#14821` under CLO copy gate).
- Editing canonical `docs/legal/*` files (non-exhaustive parenthetical already covers local BYOK CLIs per ADR-291 / `#10815`; batching OpenCode + Antigravity + Vibe into canonicals remains a separate non-blocking CLO follow-up).
- Editing `knowledge-base/product/roadmap.md` inside this PR (the `#13980` soft-freeze exception lands in its own small roadmap PR, mirroring `#14518`).
- Building a generic harness-adapter checklist/meta-generator (remains tracked in `#9609`).

## Functional Requirements

### FR1: Native Agent Plugins 1.0 Adapter (`plugins/soleur/vibe/`)

Generate and commit the Vibe adapter directory under `plugins/soleur/vibe/` via `plugins/soleur/scripts/sync-vibe-adapter.ts` (with `--check` drift verification):
- `plugin.json` declaring `"$schema": "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json"` and the `ai.mistral.vibe` extension (`schemaVersion: 1`), omitting any `version` key (`wg-never-bump-version-files-in-feature`).
- `INSTRUCTIONS.md` with a complete `## Tools` translation table covering every `CLAUDE_CODE_TOOLS` member (`bash`, `read_file`, `write_file`, `edit`, `grep`, `task`, `skill`, `todo`, `ask_user_question`, `web_fetch`, `web_search`), depth-1 subagent flattening instructions, advisory `<promise>DONE</promise>` disclosure, and Vibe's default `enable_telemetry = true` opt-out note.
- All 70 generated subagent TOML definitions under `ai.mistral.vibe/agents/*.toml` (`schema_version = 1`, `agent_type = "subagent"`, `disabled_tools = ["task"]`, deterministic `description <= 300` chars, `instructions <= 65_536` chars).
- `ai.mistral.vibe/hooks.toml` plus the `vibe-hook-bridge` dispatcher wiring `session_start` and fail-closed `strict = true` `pre_tool` guards.

### FR2: Containment-Clean Materializing Installer (`install-vibe-adapter.ts`)

Provide `plugins/soleur/scripts/install-vibe-adapter.ts` supporting user scope (`~/.vibe/plugins/soleur/`, default), project scope (`--project` → `.vibe/plugins/soleur/`), and drift check (`--check`):
- Materializes a self-contained plugin directory where every file resolves inside `root.resolve()` (satisfying Vibe's `_paths.py` containment with zero escaping symlinks).
- Copies canonical `plugins/soleur/skills/` (flipping `user-invocable: true` only on materialized `go`, `help`, and `sync` so `/soleur:go`, `/soleur:help`, `/soleur:sync` are user-invocable in Vibe without mutating canonical Claude `SKILL.md` files), `plugins/soleur/hooks/`, and generated `plugins/soleur/vibe/` files.
- Stamps a content digest and exposes a stale-install refresh check so outdated local installs self-detect and prompt restart (`#14189` pattern).

### FR3: Core Harness Adapter & Routing Integration

Extend `Harness` across Soleur's runtime libraries and scripts to include `"vibe"`:
- `plugins/soleur/lib/harness.ts`: `"vibe"` union member, live-measured `detectHarness()` arm (never keyed on `VIBE_HOME`), `LIVENESS_CAPABILITIES.vibe`, `formatSkillInvocation`, `invokeSkill`, `formatAgentSpawn`, `spawnAgent` (`task` tool), `pollInstructions`, `routingInstructions`.
- Sibling libs & scripts: `harness-tool-map.ts` (`VIBE_INSTRUCTIONS`), `harness-model-map.ts`, `harness-parity.ts`, `workflow-fidelity.ts`, `pr-merge-poll.ts`, `emit-decision.sh`, `seat-liveness.sh`, `lib/operator-script.sh`.
- Entry commands: update `plugins/soleur/commands/go.md` (`<!-- harness-forms -->` blocks and Step 0.0 / unknown-harness install hint only — do not mutate `<!-- eval-gate:block:go-routing -->` without eval-gate regen) and `plugins/soleur/commands/help.md`.

### FR4: Hook Bridge & ADR-223 Disposition Ledger

- Implement `vibe-hook-bridge` to: (a) parse Vibe's stdin JSON and `cd` into `payload.cwd` (never executing repo guards from `plugin_root`), (b) export `CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"`, (c) normalize Vibe tool names (`file_system.bash`/`bash` → `Bash`, `write_file` → `Write`, `edit` → `Edit`) before invoking canonical guards, and (d) translate Claude `permissionDecision` into Vibe's `{"decision":"deny","reason":"..."}` stdout JSON (applying ADR-165 fail-closed handling if Vibe `pre_tool` has no `ask` state).
- Commit `.claude/hooks/vibe-dispositions.tsv` accounting for every canonical `plugins/soleur/hooks/hooks.json` entry and `.claude/hooks/session-rules-loader.sh` (marking `stop-hook.sh` and `unkept-promise-hook.sh` `absent-with-reason` because Vibe `session_end` is non-blocking).

### FR5: Live-Evidence Support Bar & ADR-357

- Author `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-mistral-vibe-plugin-adapter.md` starting in `adopting` status.
- Measure live Vibe `v3.2.9+` behavior (env vars in `bash`, slash invocation syntax, `pre_tool` deny/`ask` behavior, subagent spawn, `session_start`) in `measurements.md`, and capture all four ADR-274 points in `SHAPE-NOTE.md`: (1) `/go` classifies, (2) one pipeline skill finishes its gates, (3) one subagent spawn runs or is refused in words, and (4) each guard fires and blocks.
- Promote `ADR-357` to `accepted` once all four live points are committed in `SHAPE-NOTE.md`.

### FR6: Automated Tests & Advisory CI Discovery

- Add `plugins/soleur/test/vibe-harness.test.ts` and `plugins/soleur/test/vibe-adapter-drift.test.ts`; update `harness.test.ts`, `harness-tool-map.test.ts`, `workflow-fidelity.test.ts`, `agent-liveness.test.ts`, and `harness-parity-tree.test.ts`.
- Extend `plugins/soleur/scripts/harness-discovery-smoke.ts` and `.github/workflows/ci.yml` with an advisory `vibe` discovery job pinned to `mistral-vibe==3.2.9` (ADR-245).

### FR7: Decoupled Public Rollout & Governance Follow-Ups

- Record the `#13980` soft-freeze exception in `knowledge-base/product/roadmap.md` via a separate small roadmap PR (mirroring `#14518`).
- Defer all public documentation (`README.md`, `getting-started.njk`, `llms.txt.njk`, comparison parentheticals) and optional dev-channel announcement copy to `#14821`, gated on PR 1 reaching `ADR-357` `accepted` + `soleur:legal:clo` copy sign-off.

## Technical Requirements

### TR1: Strict Schema & Cap Compliance

Generated `plugins/soleur/vibe/plugin.json`, `ai.mistral.vibe/hooks.toml`, and all 70 `ai.mistral.vibe/agents/*.toml` files MUST satisfy Mistral Vibe `v3.2.9` strict validation (`extra="forbid"`, agent count `<= 128`, hook count `<= 128`, hooks file `<= 64 KiB`, agent `description` `1..300` chars, `instructions <= 65_536` chars), enforced by `sync-vibe-adapter.ts --check` and `vibe-adapter-drift.test.ts`.

### TR2: Fail-Closed Guardrail Invariant

Every blocking PreToolUse guard in `ai.mistral.vibe/hooks.toml` MUST set `strict = true`, execute inside `payload.cwd` (failing closed if `payload.cwd` is absent or unreadable), and never silently pass on unrecognized tool names, malformed JSON, or missing `jq` (ADR-165).

### TR3: Zero Escaping Symlinks & Zero Copied Skills in Git

Git MUST NOT store a second copy of `plugins/soleur/skills/` (ADR-245). The materialized install directory produced by `install-vibe-adapter.ts` MUST contain zero symlinks resolving outside `root.resolve()` (`_paths.py` containment).

### TR4: Clean Harness Detection Precedence

`detectHarness()` MUST NOT key on `VIBE_HOME` or any user-profile-settable install path, MUST gate any `process.title`/`argv` heuristic behind `env === process.env`, and MUST preserve existing `CLAUDECODE` / `OPENCODE` precedence and `beforeEach` env-snapshot isolation in `test/harness.test.ts`.

### TR5: Depth-1 Subagent Safety & Liveness Honesty

Every generated subagent TOML MUST set `disabled_tools = ["task"]` (matching Vibe's single-level subagent architecture), `vibe/INSTRUCTIONS.md` MUST document parent-side fan-out hoisting (`Reviewed-Coverage: sequential-fallback` where nested spawns would occur), and `LIVENESS_CAPABILITIES.vibe` MUST record measured capabilities honestly (ADR-332).

### TR6: Legal & Telemetry Hygiene

Live verification and CI discovery MUST NOT use any Jikigai-billed Mistral credentials (`#14491` D10). `vibe/INSTRUCTIONS.md` MUST NOT claim "zero telemetry" or "EU-sovereign" and MUST document Vibe's default `enable_telemetry = true` with `enable_telemetry = false` opt-out. No vendored Apache-2.0 source code from `mistralai/mistral-vibe` is copied into Soleur.

### TR7: Non-Invasive Canonical Surface

PR 1 MUST NOT modify `plugins/soleur/skills/{go,help,sync}/SKILL.md` (`user-invocable: false` stays intact for Claude Code), `plugins/soleur/hooks/hooks.json`, `README.md`, `plugins/soleur/docs/`, `docs/legal/`, or `knowledge-base/product/roadmap.md`.
