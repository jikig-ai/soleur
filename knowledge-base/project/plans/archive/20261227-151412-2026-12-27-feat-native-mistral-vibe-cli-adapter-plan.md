---
title: "feat(harness): native Mistral Vibe v3.2+ CLI plugin adapter"
type: feat
date: 2026-12-27
slug: feat-native-mistral-vibe-cli-adapter
branch: feat-mistral-vibe-harness
issue: 14819
closes: 14819
priority: p3-low
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(harness): native Mistral Vibe v3.2+ CLI plugin adapter

## Overview

Implement a first-class local CLI harness adapter for **Mistral Vibe** (`mistralai/mistral-vibe`, `v3.2.9+`, Apache-2.0) in Soleur, matching the **OpenCode V2 (`ADR-291`)** hybrid generated-adapter architecture and **ADR-274** 4-point live-evidence support bar.

This plan delivers PR 1 (`#14819`, draft `#14815`) dark — zero public support claims (`README.md`, `plugins/soleur/docs/`, `docs/legal/` remain untouched). Public install documentation, measured capability disclosures, and optional developer-channel launch copy are deferred to `#14821` (blocked by `#14819`, gated on `ADR-357` reaching `accepted` and `soleur:legal:clo` copy sign-off). The `#13980` soft-freeze exception in `knowledge-base/product/roadmap.md` ships in its own small roadmap PR (mirroring `#14518`).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform — not touched by this PR)

## Problem Statement

Developers running Mistral Vibe CLI (`v3.2.9+`) cannot run Soleur natively today:

1. `Harness` in `plugins/soleur/lib/harness.ts` has no `"vibe"` member, causing sessions to fall back to `"unknown"` with Claude-only `Skill`/`Task` instructions.
2. Pointing Vibe directly at `plugins/soleur/` triggers Vibe's foreign `.claude-plugin/plugin.json` loader (`vibe/core/plugins/_claude.py`), which explicitly drops all 70 `agents/` definitions as unsupported and only adapts a subset of synchronous Claude command hooks.
3. Placing a native `plugin.json` directly at `plugins/soleur/plugin.json` fails because `plugins/soleur/skills/{go,help,sync}/SKILL.md` are Devin CLI shims with `user-invocable: false` for Claude Code (pinned by `plugins/soleur/test/components.test.ts`), while native Vibe Agent Plugins 1.0 ignores `commands/` and honors `user-invocable: false` — hiding `/soleur:go`, `/soleur:help`, and `/soleur:sync`.
4. The Oct 6, 2026 issues (`#9648`, `#9650`) assumed Vibe was skills-only without `SessionStart` or blocking hooks. Upstream `mistralai/mistral-vibe` `v3.2.9` (released 2026-12-23) now ships native **Agent Plugins 1.0** (`plugin.json` + `ai.mistral.vibe/agents/*.toml` up to 128 subagents + `ai.mistral.vibe/hooks.toml` with `session_start` and fail-closed `strict = true` `pre_tool` blocking).

## Research Insights

### Premise Validation (Phase 0.6)

- **Issues verified:** `#14819` (`OPEN`, target), `#14821` (`OPEN`, blocked by `#14819`, deferred PR 2 docs), `#9648` (`OPEN`, Stage A decoupled via comment), `#9650` (`OPEN`, Oct-2026 deferral premise superseded via comment), `#9608` (`OPEN`, Cursor CLI), `#9609` (`OPEN`, adapter checklist), `#13980` (Segment B soft freeze), `#14491` (`CLOSED` via `#14708`, D10 prohibits Jikigai-billed Mistral runs).
- **Collision pre-check (`collision-precheck.sh 14819`):** `prs=none` (zero competing PRs on `#14819`). Three unrelated background `test-all.sh` processes exist in sibling worktrees (`prepush-lane.LWTE9ECW/scratch` and `feat-dsh-harness`) — no overlap with `feat-mistral-vibe-harness`.
- **Upstream `mistralai/mistral-vibe` `v3.2.9` contract (verified directly from GitHub `main`):**
  - Native plugin discovery: `~/.vibe/plugins/<dir>/` (user scope) and `.vibe/plugins/<dir>/` (project scope, requires trusted folder). `detect_plugin_source_format()` checks `plugin.json` with `"$schema": "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json"` BEFORE `.claude-plugin/plugin.json`.
  - Containment (`vibe/core/plugins/_paths.py`): every resolved file path must satisfy `resolved_target.is_relative_to(root.resolve())` — escaping symlinks are rejected.
  - Agents (`ai.mistral.vibe/agents/*.toml`): max 128 agents, 64 KiB each, strict schema (`extra="forbid"`, `schema_version = 1`, `agent_type = "subagent"`, `description` `1..300` chars, `instructions <= 65_536` chars, `safety`, `enabled_tools`, `disabled_tools`, `tools`). Single-level subagents only (`_session_api_subagents.py`).
  - Hooks (`ai.mistral.vibe/hooks.toml`): max 128 hooks, 64 KiB. Events: `session_start`, `session_end` (non-blocking), `pre_tool`, `post_tool`, `pre_agent`, `post_agent`, `notification`, `pre_llm`, `post_llm`. `strict = true` fails closed and blocks on `pre_tool` via `{"decision":"deny","reason":"..."}` on stdout or non-zero exit. Plugin hooks execute with `cwd = plugin_root`, receive `PLUGIN_ROOT` and `PLUGIN_DATA`, and receive stdin JSON with `session_id`, `transcript_path`, `cwd`, `parent_session_id`, `hook_event_name`, `tool_name` (e.g. `file_system.bash`), `tool_call_id`, `tool_input`.
  - Built-in tools: `bash`, `read_file`, `write_file`, `edit`, `grep`, `task`, `skill`, `todo`, `ask_user_question`, `web_fetch`, `web_search`.
  - Programmatic CLI: `vibe -p` (`--output text|json|streaming`, `--auto-approve`, `--output-dir`); `enable_telemetry = true` by default.
- **Soleur repo baseline (`origin/main` `06f0974c78`):** 70 agents (`<= 128` cap; max body 33,985 B `< 64 KiB`; **41/70 exceed 300-char description limit**, max 813 chars), 114 skills (3 `user-invocable: false`, 8 `disable-model-invocation: true`), 4 commands. `c4-count-parity.test.sh` passes 13/13.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. Soleur detects Mistral Vibe CLI sessions accurately without shadowing other harnesses.
2. Users install a containment-clean Vibe native plugin in one command and stale installs self-detect against their source checkout.
3. All 114 canonical skills (including `/soleur:go`, `/soleur:help`, `/soleur:sync` with Vibe-native dispatch shims) are invocable in Vibe with zero duplicated skill trees in git.
4. All 70 Soleur subagents are discoverable and spawnable via Vibe's `task` tool under Vibe's strict TOML schema and depth-1 constraint.
5. Canonical PreToolUse Bash safety guards execute from `payload.cwd` and fail closed (`strict = true`) inside Vibe, with every canonical hook accounted for in an ADR-223 disposition ledger.
6. `AGENTS.rules.md` loads fail-soft at `session_start` via `.claude/hooks/session-rules-loader.sh` (reuse-first) or direct frontmatter-stripped read, with bare-root detection.
7. Keyless CI discovery validates pinned `mistral-vibe==3.2.9`, and live-measured evidence for all 4 ADR-274 points backs `ADR-357`.

**Cut List:**
- *Cut custom agent markdown walker* → Property 4 → reuse `walkAgents(root)` from `plugins/soleur/scripts/sync-opencode-adapter.ts` (supports `--root <tmp>` and refuses symlinks via `O_NOFOLLOW`, unlike zero-arg `discoverAgentEntries()`).
- *Cut custom payload file walker* → Property 2 → reuse `walkPayloadFiles()` from `plugins/soleur/scripts/install-opencode-adapter.ts`.
- *Cut `--force` flag in `install-vibe-adapter.ts`* → Vibe installs into an exclusive plugin dir (`~/.vibe/plugins/soleur/`), with no merged shared operator config to back up.
- *Cut `plugins/soleur/lib/pr-merge-poll.ts` edit* → `behindSyncInstructions()`'s `default:` arm already covers `"vibe"` (`pollInstructions("vibe")` embeds `GH_STDOUT_ONLY_READ` directly).
- *Cut unused `write_file`/`edit` normalization in `vibe-hook-bridge.sh`* → `hooks.toml` binds Bash-only matchers (`bash|file_system\.bash`), and `operator-stage-approval.sh` is arbitrated `absent-with-reason`.
- *Cut standalone parity/tool-map scanner* → Properties 3 & 4 → reuse `harness-parity.ts` and `harness-tool-map.ts`.
- *Cut explicit Mistral model tier map in `harness-model-map.ts`* → unmapped harnesses default to `"inherit"` and generated TOMLs omit `active_model` so any configured provider/model inherits cleanly.
- *Cut community plugin/skill install (Phase 1.5b functional-discovery)* → 0 overlapping adapters found across 3 registries.

### Institutional Learnings Applied

- **ADR-215 / ADR-245:** Zero hand-copied skill trees in git; drift-gated generator + pinned-CLI CI discovery smoke (`exit 3` on `UNRESOLVED`).
- **ADR-223 & `2026-09-15-devin-dual-hook-registries`:** Per-harness hook registry + `.claude/hooks/vibe-dispositions.tsv` + 3-way guard-registration triangle test.
- **ADR-165:** Explicit fail-closed handling on 2-state hooks (`nonstring`/`unparseable`/timeout → `deny`, never silent pass).
- **ADR-179:** Bare `${CLAUDE_PLUGIN_ROOT}` anchor with `.claude-plugin/plugin.json` manifest-identity check; never run repo guards from `plugin_root` (`2026-12-11-a-ready-guard-run-from-the-plugin-root`).
- **ADR-224:** Slash-name uniqueness; no `Bun.Glob` over dotfiles; verify spawnability, not just listing.
- **ADR-274 / ADR-291:** Live-measured env marker (never `VIBE_HOME`), 4-point `SHAPE-NOTE.md` before `accepted`, zero public claims in PR 1, `<promise>DONE</promise>` declared advisory because `session_end` is non-blocking.
- **`#14189` (`2026-12-16-opencode-stale-adapter-refresh.md`):** Freshness gate comparing source checkout → materialized target, requiring restart after auto-refresh.
- **`2026-10-28-one-shot-on-opencode-depth-1-harness-adaptations.md`:** Depth-1 subagent flattening (`disabled_tools = ["task"]`, parent owns fan-out and CTO rulings).

### Research Reconciliation — Spec vs. Codebase & Plan Review

| Assumption / Prior Draft | Verified Reality (`19952e6e93` + 4-Agent Plan Review) | Plan Response |
|---|---|---|
| `plugins/soleur/hooks/lib/hook-input.sh` exists for plugin hooks | `hook-input.sh` lives at `.claude/hooks/lib/hook-input.sh`; `plugins/soleur/hooks/lib/` holds `hook-tool-kind.sh`, `log-rotation.sh`, `shell-argv.pl`. `destructive-command-guard.sh` requires exact raw `.tool_name == "Bash"`. | `vibe-hook-bridge.sh` normalizes ONLY `bash`/`file_system.bash` → `"Bash"` directly in the stdin JSON piped to plugin guards, and fails closed on unexpected `tool_name`. |
| Flipping `user-invocable: true` on `skills/{go,help,sync}/SKILL.md` is enough | Those 3 files are Devin CLI shims invoking `run_subagent` and reading `${CLAUDE_PLUGIN_ROOT}/commands/*.md` + `.claude-plugin/plugin.json`. | `install-vibe-adapter.ts` copies `PAYLOAD_DIRS` (`commands/`, `lib/`, `.claude-plugin/`, `skills/`, `hooks/`, `scripts/`, `agents/`, plus `vibe/`), verifies `.claude-plugin/plugin.json` coexists with root `plugin.json` in Phase 1, and emits Vibe-native `go`/`help`/`sync` shims (`user-invocable: true`). |
| `go.md` Step 0 `--check` can compare `PLUGIN_ROOT` vs target | In Vibe, `PLUGIN_ROOT` IS `~/.vibe/plugins/soleur/`, so comparing `PLUGIN_ROOT` vs target would be a self-tautology. | `install-vibe-adapter.ts` persists `.soleur-vibe-source.json` (`{ "sourceRoot": "<abs-checkout-plugin-root>" }`); `--check` compares `sourceRoot` → `target` and warns cleanly if `sourceRoot` is unavailable. |
| `discoverAgentEntries()` supports `--root <tmp>` | `discoverAgentEntries()` hardcodes `PLUGIN_ROOT`. | Reuse `walkAgents(root)` from `sync-opencode-adapter.ts` (supports `--root` + `O_NOFOLLOW`) and validate every emitted TOML via `Bun.TOML.parse()`. |
| `AgentSpawn["tool"]` covers Vibe's `task` tool | Union currently lacks `"task"`. | Widen `AgentSpawn["tool"]` to include `"task"` and check all consumers (`lib/go-routing.ts`, tests). |
| `review-seat-guard.sh` & `destructive-command-guard.sh` bind identically | `review-seat-guard.sh` needs verified `.agent_type` (cannot infer from model text — AP-020); `destructive-command-guard.sh` emits `ask` on destructive ops. | Probe verified subagent identity & `ask` support in Phase 1; arbitrate `review-seat-guard.sh` `absent-with-reason` if absent, `destructive-command-guard.sh` `downgraded` if `ask`→`deny`, and `operator-stage-approval.sh` `absent-with-reason`. |

## Open Code-Review Overlap

Checked open `code-review` issues against planned file paths (`gh issue list --label code-review --state open --limit 200`):

- **`#7942`** (*Two mutation batteries in `plugins/soleur/test/` are named `*.mutation.sh` and run in no gate*): **Acknowledge** — unrelated legacy mutation-runner naming issue; new Vibe tests use standard `*.test.ts` discovered by `bun test` (`test-bun`).
- **`#13789`** (*infra: bastion/inngest HCL lexer*): **Acknowledge** — unrelated infra subsystem.
- No open `code-review` scope-outs touch `harness.ts`, `harness-tool-map.ts`, `harness-parity.ts`, `harness-discovery-smoke.ts`, `emit-decision.sh`, `seat-liveness.sh`, or `commands/go.md`.

## Proposed Solution & Technical Approach

### Architecture

Follow **Hybrid Option B** (CTO-resolved, refined by 4-agent plan review, matching OpenCode `ADR-291`):

1. **Committed generated adapter (`plugins/soleur/vibe/`):**
   - Generated deterministically by `plugins/soleur/scripts/sync-vibe-adapter.ts` (`--root DIR`, `--check`, `--help`; unknown flags exit 2; uses `node:` built-ins and `import type`; reuses `walkAgents(root)` from `sync-opencode-adapter.ts`; validates every emitted TOML with `Bun.TOML.parse()`).
   - Hand-written source files (`ADAPTER_SOURCE_FILES`, asserted present via `MISSING-SOURCE:`, never overwritten by sync):
     - `plugins/soleur/vibe/INSTRUCTIONS.md` — static hand-authored guide (like `codex/`/`devin/`/`antigravity/`) containing the `## Tools` translation table (`>= 30` rows covering every used `CLAUDE_CODE_TOOLS` member), routing contract, depth-1 subagent flattening rules, advisory `<promise>DONE</promise>` disclosure, and Vibe telemetry opt-out notice (`enable_telemetry = false`). Validated by `harness-tool-map.test.ts`.
     - `plugins/soleur/vibe/vibe-hook-bridge.sh` — executable hook bridge with two explicit modes:
       - `pre-tool`: parses stdin JSON with `jq`, fails closed (`{"decision":"deny","reason":"..."}`) on missing/bare `cwd`, malformed JSON, missing `jq`, unexpected `tool_name`, or non-zero guard exit (ADR-165); `cd "$PAYLOAD_CWD"`; exports `CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"`; normalizes `bash` / `file_system.bash` → `"Bash"`; executes bound canonical PreToolUse Bash guards (`browser-snapshot-credential-guard.sh`, `destructive-command-guard.sh`, plus `review-seat-guard.sh` only if Phase 1 proves verified host-supplied subagent identity); translates Claude `permissionDecision` (`deny` and, if 2-state, `ask`→`deny`) to Vibe stdout JSON.
       - `session-start`: fail-soft (never blacks out startup), delegates to `<cwd>/.claude/hooks/session-rules-loader.sh` (reuse-first, non-symlink check) + `bare-root-cwd-guard.sh` on bare roots, maps `additionalContext` to Vibe's Phase-1-measured `session_start` output schema, and checks `.soleur-vibe-source.json` freshness (emitting a restart notice if drifted).
   - Generated files:
     - `plugins/soleur/vibe/plugin.json` — Agent Plugins 1.0 manifest (`$schema: "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json"`, `name: "soleur"`, `extensions["ai.mistral.vibe"].schemaVersion = 1`, no `version` key).
     - `plugins/soleur/vibe/ai.mistral.vibe/agents/<slug>.toml` — 70 generated subagent TOML files (`schema_version = 1`, `agent_type = "subagent"`, `safety = "safe"` for read-only research/review agents else `"neutral"`, `disabled_tools = ["task"]`, **no `active_model`** so non-Mistral providers inherit cleanly, deterministic `description` compaction `<= 300` chars preserving routing keywords; if Phase 1 confirms Vibe subagents can `read_file` inside `PLUGIN_ROOT`, use thin pointer `instructions` referencing `agents/<rel>.md` like OpenCode, else properly TOML-escaped inline `instructions <= 65_536` chars).
     - `plugins/soleur/vibe/ai.mistral.vibe/hooks.toml` — declarative Vibe hooks (`session_start` → `vibe-hook-bridge.sh session-start`; `pre_tool` `strict = true` matched on `bash|file_system\.bash` → `vibe-hook-bridge.sh pre-tool`).
   - **Zero copied skills in git** (ADR-245).
2. **Materializing installer (`plugins/soleur/scripts/install-vibe-adapter.ts`):**
   - CLI flags: `--target DIR` (default `~/.vibe/plugins/soleur`), `--project` (plain boolean → `./.vibe/plugins/soleur`), `--plugin-root DIR`, `--check`, `--help` (unknown flags exit 2; no `--force`).
   - Reuses `walkPayloadFiles()` from `install-opencode-adapter.ts` to materialize `PAYLOAD_DIRS` (`commands/`, `lib/`, `.claude-plugin/`, `skills/`, `hooks/`, `scripts/`, `agents/`, plus generated `vibe/`) into `<target>` as real files (zero escaping symlinks — satisfies Vibe `_paths.py` containment `resolved_target.is_relative_to(root.resolve())`).
   - Emits Vibe-native entry shims at `<target>/skills/{go,help,sync}/SKILL.md` (`user-invocable: true`, reading `${PLUGIN_ROOT}/commands/{go,help,sync}.md` and `${PLUGIN_ROOT}/INSTRUCTIONS.md`) while leaving canonical `plugins/soleur/skills/{go,help,sync}/SKILL.md` untouched (`user-invocable: false`).
   - Writes `.soleur-vibe-source.json` recording `sourceRoot` (the checkout's `plugins/soleur` path) so `--check` and `go.md` Step 0 compare `sourceRoot` → `target` rather than `target` → `target` (printing `vibe-install ok` on exit 0; `MISSING:`/`STALE:`/`EXTRA:`/`INVALID:` on exit 1).
   - Preserves `0o755` executable bits, writes atomically via temp file + rename, and removes stale extras.
3. **Core harness & runtime integration:**
   - Widen `Harness` and `AgentSpawn["tool"]` (adding `"task"`) in `plugins/soleur/lib/harness.ts`; add `LIVENESS_CAPABILITIES.vibe` (`{ inBandNudge: false, asyncWait: true, childDiskHeartbeat: true, subagentHooks: true }`), live-measured `detectHarness()` arm (never `VIBE_HOME`; `process.title`/`argv` heuristic gated to `env === process.env` if no bash env var exists), `formatSkillInvocation`, `invokeSkill`, `formatAgentSpawn`, `spawnAgent`, `pollInstructions` (embedding `GH_STDOUT_ONLY_READ`), and `routingInstructions`.
   - Update `harness-tool-map.ts`, `workflow-fidelity.ts` (both `formatSkillRef` and `workflowFidelityInstructions`), `emit-decision.sh`, `seat-liveness.sh`, `lib/operator-script.sh`, `commands/go.md` (3 existing `<!-- harness-forms -->` regions + Step 0 Vibe freshness gate + unknown-harness install hint), and `commands/help.md`.
   - Commit `.claude/hooks/vibe-dispositions.tsv` (ADR-223) and enforce the 3-way guard-registration triangle in `plugins/soleur/test/vibe-hooks.test.ts`.
4. **Advisory CI discovery, Live 4-point bar, ADR-357 & C4:**
   - Extend `plugins/soleur/scripts/harness-discovery-smoke.ts` with `"vibe"` arm (exhaustive `switch` with `never` in `isStructurallyParseable`, hermetic scratch `VIBE_HOME` with `enable_telemetry = false`, zero-network/zero-credential local CLI introspection, ADR-177 exit 3 on `UNRESOLVED`) and wire into `.github/workflows/ci.yml` `guards-advisory` using `astral-sh/setup-uv` pinned to `VIBE_PIN: "3.2.9"`.
   - Capture live measurements on `mistral-vibe==3.2.9` into `measurements.md` and all 4 ADR-274 points into `SHAPE-NOTE.md` using the operator's personal/non-Jikigai key (zero Jikigai-billed Mistral credentials per `#14491` D10; if no personal key is supplied during PR 1 work, `ADR-357` lands as `adopting` with keyless probes recorded and `#14821` remains blocked until the live LLM capture lands — mirroring OpenCode `#10571` → `#10745`).
   - Author `ADR-357` and update C4 `model.c4` + `views.c4` + `model.likec4.json`.

### Files to Create

- `plugins/soleur/scripts/sync-vibe-adapter.ts`
- `plugins/soleur/scripts/install-vibe-adapter.ts`
- `plugins/soleur/vibe/INSTRUCTIONS.md` (hand-authored source)
- `plugins/soleur/vibe/vibe-hook-bridge.sh` (hand-authored source)
- `plugins/soleur/vibe/plugin.json` (generated)
- `plugins/soleur/vibe/ai.mistral.vibe/hooks.toml` (generated)
- `plugins/soleur/vibe/ai.mistral.vibe/agents/*.toml` (70 generated subagent files)
- `.claude/hooks/vibe-dispositions.tsv`
- `plugins/soleur/test/vibe-harness.test.ts`
- `plugins/soleur/test/vibe-adapter-drift.test.ts`
- `plugins/soleur/test/vibe-hooks.test.ts`
- `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-mistral-vibe-plugin-adapter.md`
- `knowledge-base/project/specs/feat-mistral-vibe-harness/measurements.md`
- `knowledge-base/project/specs/feat-mistral-vibe-harness/SHAPE-NOTE.md`

### Files to Edit

- `plugins/soleur/lib/harness.ts`
- `plugins/soleur/lib/harness-tool-map.ts`
- `plugins/soleur/lib/workflow-fidelity.ts`
- `plugins/soleur/scripts/emit-decision.sh`
- `plugins/soleur/scripts/seat-liveness.sh`
- `plugins/soleur/scripts/lib/operator-script.sh`
- `plugins/soleur/scripts/harness-discovery-smoke.ts`
- `plugins/soleur/commands/go.md`
- `plugins/soleur/commands/help.md`
- `plugins/soleur/test/harness.test.ts`
- `plugins/soleur/test/harness-tool-map.test.ts`
- `plugins/soleur/test/workflow-fidelity.test.ts`
- `plugins/soleur/test/agent-liveness.test.ts`
- `plugins/soleur/test/harness-parity-tree.test.ts`
- `plugins/soleur/test/harness-discovery-smoke.test.ts`
- `plugins/soleur/test/pr-merge-poll.test.ts`
- `.github/workflows/ci.yml`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (via `scripts/regenerate-c4-model.sh`)

### Implementation Phases

#### Phase 1: Live Measurement Probe & Contract Lock (`measurements.md`)
- Install `mistral-vibe==3.2.9` locally (`uv tool install --python 3.14 mistral-vibe==3.2.9` — verified 2026-12-27 source: `https://github.com/mistralai/mistral-vibe/blob/main/README.md`) with `enable_telemetry = false` in scratch `VIBE_HOME/config.toml`.
- Probe and record in `knowledge-base/project/specs/feat-mistral-vibe-harness/measurements.md` (zero Jikigai-billed Mistral credentials per `#14491` D10):
  - `§1.0` Keyless CLI introspection command (exact subcommand/flag for `harness-discovery-smoke.ts`), plus environment variables visible inside a Vibe `bash` tool subprocess (identifying CLI-only detection marker; never `VIBE_HOME`).
  - `§2.0` Native Agent Plugins 1.0 loading when BOTH root `plugin.json` and `.claude-plugin/plugin.json` coexist in the materialized bundle; confirm `/soleur:go` vs `/go` and `/soleur:help` vs built-in `/help` slash behavior and `disable-model-invocation: true` enforcement.
  - `§3.0` Generated `ai.mistral.vibe/agents/*.toml` discovery, strict schema validation, whether subagents can `read_file` inside `PLUGIN_ROOT` (decides thin pointer TOML vs inline TOML), and `task` spawn behavior.
  - `§4.0` `ai.mistral.vibe/hooks.toml` execution: `session_start` output schema, `pre_tool` `strict = true` deny JSON, whether `ask` is supported or 2-state only, and whether `pre_tool` stdin carries verified host-supplied subagent identity (`agent_name`) for `review-seat-guard.sh`.

#### Phase 2: Adapter Generator, Hook Bridge & Materializing Installer (TDD)
- Write failing tests first (`vibe-adapter-drift.test.ts`, `vibe-hooks.test.ts`) covering every Guard 1, Guard 2, and Guard 3 mutation-matrix row.
- Author `plugins/soleur/vibe/INSTRUCTIONS.md` (`## Tools` table `>= 30` rows covering every used `CLAUDE_CODE_TOOLS` member, routing contract, depth-1 flattening, advisory `<promise>DONE</promise>`, default `enable_telemetry = true` opt-out notice).
- Implement `plugins/soleur/vibe/vibe-hook-bridge.sh` (split `pre-tool` fail-closed Bash-only mode vs `session-start` fail-soft rules-loader + bare-root + freshness mode).
- Implement `plugins/soleur/scripts/sync-vibe-adapter.ts` (`--root`, `--check`, `--help`; unknown flags exit 2; `node:` imports + `import type`; reuses `walkAgents(root)`; compacts descriptions `<= 300` chars; omits `active_model`; validates every emitted TOML via `Bun.TOML.parse()`; emits `plugin.json`, `ai.mistral.vibe/hooks.toml`, 70 `ai.mistral.vibe/agents/*.toml`; checks `ADAPTER_SOURCE_FILES` via `MISSING-SOURCE:`).
- Run `bun plugins/soleur/scripts/sync-vibe-adapter.ts` to generate committed `plugins/soleur/vibe/`.
- Implement `plugins/soleur/scripts/install-vibe-adapter.ts` (`--target`, `--project`, `--plugin-root`, `--check`, `--help`; reuses `walkPayloadFiles()`; materializes `PAYLOAD_DIRS` + Vibe shims for `go`/`help`/`sync` + `.soleur-vibe-source.json`; zero escaping symlinks; atomic writes; `0o755` exec bits; orphan pruning).
- Commit `.claude/hooks/vibe-dispositions.tsv` accounting for every hook in `plugins/soleur/hooks/hooks.json` plus `.claude/hooks/session-rules-loader.sh` (with honest `downgraded` / `absent-with-reason` rows per Phase 1 measurements).

#### Phase 3: Core Harness Union, Routing, Scripts & Parity Tests (TDD)
- Write failing unit tests in `vibe-harness.test.ts`, `harness.test.ts`, `harness-tool-map.test.ts`, `workflow-fidelity.test.ts`, `agent-liveness.test.ts`, `pr-merge-poll.test.ts`.
- Extend `plugins/soleur/lib/harness.ts` (`Harness` union, `AgentSpawn["tool"]` + `"task"`, measured `detectHarness()` arm, `LIVENESS_CAPABILITIES.vibe`, `formatSkillInvocation`, `invokeSkill`, `formatAgentSpawn`, `spawnAgent`, `pollInstructions` with `GH_STDOUT_ONLY_READ`, `routingInstructions`), `harness-tool-map.ts`, and `workflow-fidelity.ts`.
- Update `emit-decision.sh`, `seat-liveness.sh`, and `lib/operator-script.sh`.
- Update `commands/go.md` (inside the 3 existing `<!-- harness-forms:start/end -->` regions + Step 0 Vibe freshness check + unknown-harness install hint; keep `<!-- eval-gate:block:go-routing -->` untouched) and `commands/help.md`, and update `EXEMPT` count in `harness-parity-tree.test.ts`.

#### Phase 4: Advisory CI Discovery, Live 4-Point Bar, ADR-357 & C4
- Extend `plugins/soleur/scripts/harness-discovery-smoke.ts` with `"vibe"` arm (exhaustive `switch` with `never`, hermetic scratch `VIBE_HOME` with `enable_telemetry = false`, keyless local introspection, ADR-177 exit 3 on `UNRESOLVED`), add unit tests in `test/harness-discovery-smoke.test.ts`, and wire `astral-sh/setup-uv` + `harness-discovery-install-vibe` + `harness-discovery-vibe` + `aggregate` into `.github/workflows/ci.yml` `guards-advisory` pinned to `VIBE_PIN: "3.2.9"`.
- Run `install-vibe-adapter.ts` locally and capture live evidence for all 4 ADR-274 points into `SHAPE-NOTE.md` using the operator's personal/non-Jikigai key (never a Jikigai-billed Mistral key; if no personal key is available in-session, record keyless probes + substituted notes clearly and keep `ADR-357` at `adopting` with `#14821` blocked until live LLM capture lands):
  - `7.1.1` `/go` classifies as `vibe` (not `unknown`)
  - `7.1.2` One pipeline skill finishes its gates
  - `7.1.3` One subagent spawn runs or is refused in words
  - `7.1.4` Both guards (`browser-snapshot-credential-guard` and `destructive-command-guard`) fire and block
- Write `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-mistral-vibe-plugin-adapter.md` (re-verify free ordinal vs `origin/main`; `accepted` when all 4 live points are quoted in `SHAPE-NOTE.md`, else `adopting`).
- Update `model.c4` + `views.c4` (`mistralVibe` `#external` system + `founder -> mistralVibe` + `mistralVibe -> platform.plugin` in `context` and `containers` views), run `scripts/regenerate-c4-model.sh`, and verify C4 tests (`c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-count-parity.test.sh`).
- Run affected test gate (`scripts/test-all.sh --affected` / targeted Bun suites) and verify zero public-surface edits (`README.md`, `plugins/soleur/docs/`, `docs/legal/`, `roadmap.md`).

## Alternative Approaches Considered

| Approach | Summary | Verdict |
|---|---|---|
| **Root `plugins/soleur/plugin.json` (Option A)** | Share `plugins/soleur/skills/` in place without an installer. | **Rejected** — canonical `skills/{go,help,sync}/SKILL.md` are Devin shims with `user-invocable: false` for Claude Code (`components.test.ts`), which hides them in native Vibe (Vibe ignores `commands/`). Also clashes with dot-dir manifest convention. |
| **Foreign `.claude-plugin/plugin.json` loader** | Rely on Vibe's built-in Claude plugin compatibility layer. | **Rejected** — `vibe/core/plugins/_claude.py` explicitly drops `agents/` as unsupported and lacks full native `hooks.toml` parity. |
| **Skills-only Vibe v1 (`#9648` Oct-2026 plan)** | Ship skills + sequential fallback only; keep `#9650` deferred. | **Rejected** — superseded by Vibe `v3.2.9` native Agent Plugins 1.0 subagents and fail-closed blocking hooks. |
| **Hybrid generated `plugins/soleur/vibe/` + `install-vibe-adapter.ts` (Option B)** | Commit generated manifest/TOMLs/hooks (zero copied skills in git); installer materializes containment-clean bundle with `PAYLOAD_DIRS`, Vibe entry shims (`user-invocable: true`), and `.soleur-vibe-source.json` provenance. | **Chosen** — mirrors proven OpenCode `ADR-291` pattern, satisfies ADR-245 and `_paths.py` containment. |

## User-Brand Impact

- **If this lands broken, the user experiences:** Silent guardrail bypass under Mistral Vibe (commit-on-main, secret-scan, browser-snapshot credential guard, or destructive-command guard failing open while the developer believes Soleur safety gates are active), hidden `/soleur:go` entrypoints, or broken plugin load exceeding Vibe's 300-char description / 128-agent / 64 KiB strict TOML caps.
- **If this leaks, the user's workflow and credentials are exposed via:** Unblocked shell/credential commands or undocumented default-on Vibe telemetry (`enable_telemetry = true`) contradicting user privacy expectations, or premature `"supports Mistral Vibe"` / `"EU-sovereign"` public claims ahead of live evidence and CLO clearance.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single developer hitting a silent destructive-guard bypass or misleading support/privacy claim in a security-sensitive coding CLI causes immediate trust loss; carried forward from the 2026-12-27 brainstorm (`USER_BRAND_CRITICAL=true`).

Individual artifact / exposure pairs for `soleur:engineering:review:user-impact-reviewer`:
- **`plugins/soleur/vibe/vibe-hook-bridge.sh` + `ai.mistral.vibe/hooks.toml`:** Guard runs in `plugin_root` instead of `payload.cwd`, misses `file_system.bash` tool name, or exits 0 on parse error → silent PreToolUse bypass.
- **`plugins/soleur/scripts/install-vibe-adapter.ts`:** Escaping symlink, missing `.claude-plugin/plugin.json` (causing `go.md` ADR-179 resolvers to fail), or stale materialized plugin → Vibe rejects plugin load or runs outdated guards silently.
- **`plugins/soleur/vibe/INSTRUCTIONS.md`:** Omitting Vibe's default `enable_telemetry = true` opt-out or overstating `session_end` Stop-hook enforcement → misleading safety/privacy posture.

*(Sharp Edge: A plan whose `## User-Brand Impact` section is empty, contains placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.)*

## Observability

```yaml
liveness_signal:
  what: "Vibe adapter drift check + advisory CI harness-discovery smoke for pinned mistral-vibe==3.2.9"
  cadence: "per-PR (test-bun + guards-advisory in .github/workflows/ci.yml)"
  alert_target: "PR check summary and GitHub Actions guards-advisory aggregate"
  configured_in: ".github/workflows/ci.yml"

error_reporting:
  destination: "GitHub Actions CI check annotations (::error::) and local CLI stdout/stderr exit codes (0 ok, 1 drift/mismatch, 2 usage, 3 UNRESOLVED)"
  fail_loud: "sync-vibe-adapter.ts --check prints DRIFT:/MISSING:/EXTRA: and exits 1; vibe-hook-bridge.sh pre-tool fails closed with strict=true deny JSON on parse/runtime failure; go.md Step 0 emits SOLEUR_VIBE_ADAPTER refreshed=0|1"

failure_modes:
  - mode: "Canonical agent/hook/tool edit drifts generated plugins/soleur/vibe/ tree or breaks Vibe strict 300-char/64KiB/128-cap TOML schema"
    detection: "plugins/soleur/test/vibe-adapter-drift.test.ts and sync-vibe-adapter.ts --check (CI test-bun)"
    alert_route: "Required test-bun CI check blocks PR merge"
  - mode: "Local installed ~/.vibe/plugins/soleur/ goes stale relative to sourceRoot after Soleur update"
    detection: "install-vibe-adapter.ts --check invoked in go.md Step 0 and vibe-hook-bridge.sh session-start, emitting SOLEUR_VIBE_ADAPTER refreshed=1 + restart notice"
    alert_route: "Operator-visible stdout notice in Vibe session"
  - mode: "Canonical hooks.json adds a PreToolUse guard not bound or arbitrated in Vibe"
    detection: "plugins/soleur/test/vibe-hooks.test.ts 3-way guard-registration triangle against .claude/hooks/vibe-dispositions.tsv"
    alert_route: "Required test-bun CI check blocks PR merge"
  - mode: "Upstream mistral-vibe==3.2.9 plugin discovery breaks or rejects generated plugin"
    detection: "harness-discovery-smoke.ts --harness vibe --pin 3.2.9 in guards-advisory CI job (ADR-177 exit 1 mismatch / exit 3 UNRESOLVED)"
    alert_route: "GitHub Actions guards-advisory job annotation"

logs:
  where: "CI job logs (GitHub Actions) and local Vibe session logs (~/.vibe/logs/vibe.log)"
  retention: "GitHub Actions default 90 days; local operator disk"

discoverability_test:
  command: "bun plugins/soleur/scripts/sync-vibe-adapter.ts --check"
  expected_output: "vibe-adapter ok"
```

## Architecture Decision (ADR/C4)

### ADR
- Create `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-mistral-vibe-plugin-adapter.md` via `soleur:architecture` (provisional ordinal `ADR-357` — `ADR-355` is highest on `origin/main` and `ADR-356` is taken on `origin/feat-14799-git-data-backup-adr`; re-verify free ordinal against `origin/main` before merge and sweep all feature artifacts if renumbered).
- Decision: Add `"vibe"` to `Harness` with hybrid generated adapter `plugins/soleur/vibe/` (Agent Plugins 1.0), materializing installer `install-vibe-adapter.ts`, `vibe-hook-bridge.sh` + `.claude/hooks/vibe-dispositions.tsv` (ADR-223), depth-1 subagent flattening, and ADR-274 4-point live-evidence support bar.

### C4 views
- Read all three `.c4` files (`spec.c4`, `views.c4`, `model.c4`) and verified `plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS).
- Actor/system/relationship enumeration:
  - External human actor: `founder` (already modeled).
  - External system: `mistralVibe = system "Mistral Vibe CLI" { #external ... }` (NOT yet modeled — mirrors `codex`, `devin`, `cursorCli`).
  - Container touched: `platform.plugin` (already modeled; skills/agents counts unchanged at 114/70).
  - Access relationships: `founder -> mistralVibe "Runs Soleur from the local Mistral Vibe CLI"` and `mistralVibe -> platform.plugin "Loads materialized Agent Plugins 1.0 bundle (skills, generated TOML subagents, and strict PreToolUse hook bridge)" { technology "File I/O" }`.
- Update `knowledge-base/engineering/architecture/diagrams/model.c4` and add `mistralVibe` to BOTH `view context` and `view containers` in `views.c4` (so both endpoints render without disconnected boxes per `#7332`), regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`, and run `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing
- Both `ADR-357` and the C4 `.c4`/`model.likec4.json` updates land inside PR 1 (`#14819`) — never deferred. `ADR-357` starts `adopting` and flips to `accepted` once `SHAPE-NOTE.md` quotes all 4 live points.

## Guard Contract

### Guard 1 — Vibe Adapter Drift & Schema Gate

**Property.** Every committed file under `plugins/soleur/vibe/` matches the deterministic output of `sync-vibe-adapter.ts` over all 70 canonical agents (via `walkAgents(root)`) and satisfies Mistral Vibe `v3.2.9` strict TOML schema limits (`Bun.TOML.parse()` valid, `description <= 300` chars, `instructions <= 65_536` chars, `<= 128` agents, `hooks.toml <= 64 KiB`, zero `active_model`, zero absolute machine paths).

**Assembly.** `plugins/soleur/scripts/sync-vibe-adapter.ts` (`expectedVibeAdapter`, `vibeAdapterProblems`, `--check`) is the sole generator chokepoint reading `walkAgents(root)` from `plugins/soleur/scripts/sync-opencode-adapter.ts`; `plugins/soleur/test/vibe-adapter-drift.test.ts` invokes it in `test-bun`.

**Threat model.** Accidental drift when agents, instructions, or hooks change; deliberate evasion is out of scope for a repo drift gate (accepted residual: operator hand-editing `~/.vibe/plugins/soleur/` after install, mitigated by Guard 3's `--check` freshness gate).

**Anchor.** `vibe-adapter-drift.test.ts` derives expected output live from canonical `plugins/soleur/agents/**/*.md` + `EXPECTED_SOLEUR_AGENT_COUNT` (70) and independently validates every generated TOML via `Bun.TOML.parse()` + schema caps, so editing `plugins/soleur/vibe/` alone cannot satisfy the guard.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Hand-edit a generated agent TOML in `plugins/soleur/vibe/ai.mistral.vibe/agents/engineering-cto.toml` | RED (`DRIFT:`) |
| 2 | Run `sync-vibe-adapter.ts --root <empty-agents-tmp> --check` (0 agents checked — dispatch vacuity) | RED (fails non-empty / count assertion) |
| 3 | Add a second canonical agent after a compliant first in a `--root <tmp>` fixture with a 350-char description and do not re-sync | RED (`MISSING:` + cap validation) |
| 4 | Delete hand-written `plugins/soleur/vibe/vibe-hook-bridge.sh` or `plugins/soleur/vibe/INSTRUCTIONS.md` | RED (`MISSING-SOURCE:`) |
| 5 | Suite-harness check: pass a non-canonical `--root <tmp>` fixture with a valid 2-agent registry (explicitly permitted input) | PASS (`vibe-adapter ok`) |

### Guard 2 — Vibe PreToolUse Hook Bridge & ADR-223 Disposition Parity

**Property.** Every canonical `PreToolUse` guard in `plugins/soleur/hooks/hooks.json` is either bound in `ai.mistral.vibe/hooks.toml` (executing fail-closed with `strict = true` from `payload.cwd` after normalizing Bash tool names) or explicitly arbitrated (`absent-with-reason` / `downgraded`) in `.claude/hooks/vibe-dispositions.tsv`.

**Assembly.** `plugins/soleur/vibe/ai.mistral.vibe/hooks.toml` dispatches all Vibe hook events through the single `plugins/soleur/vibe/vibe-hook-bridge.sh` chokepoint; `plugins/soleur/test/vibe-hooks.test.ts` verifies the 3-way triangle (`hooks.json` ↔ `hooks.toml`/`vibe-hook-bridge.sh` ↔ `.claude/hooks/vibe-dispositions.tsv`) plus live subprocess execution of both `pre-tool` and `session-start` modes.

**Threat model.** Accidental drift (new canonical hook added without Vibe binding/arbitration, or tool-name / `cwd` mismatch causing fires-then-no-ops) AND fail-open regressions on malformed hook input; deliberate evasion via non-Bash tools not guarded in Claude is an accepted residual shared with OpenCode ADR-291.

**Anchor.** `vibe-hooks.test.ts` parses canonical `plugins/soleur/hooks/hooks.json` directly as the external authority against `.claude/hooks/vibe-dispositions.tsv` and executes `vibe-hook-bridge.sh` with real JSON payloads on stdin.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add an unarbitrated `PreToolUse` hook entry to a fixture copy of `hooks.json` (precondition true: valid JSON, property false: missing from TSV) | RED (triangle check fails) |
| 2 | Remove all rows from `vibe-dispositions.tsv` or return 0 hooks parsed (dispatch vacuity) | RED (fails non-empty + hooks.json coverage) |
| 3 | Add a second `PreToolUse` hook after a compliant first in `hooks.json` without binding or arbitrating the second | RED (catches second-member gap) |
| 4 | Feed `vibe-hook-bridge.sh pre-tool` a `file_system.bash` payload running `agent-browser snapshot` with `cwd` pointing to a temp worktree while bridge CWD is `plugin_root` | RED/DENY (`{"decision":"deny",...}`) |
| 5 | Feed `vibe-hook-bridge.sh pre-tool` malformed JSON, unexpected `tool_name`, or missing `cwd` | RED/DENY (fail-closed per ADR-165) |
| 6 | Must-PASS non-canonical input: feed `vibe-hook-bridge.sh pre-tool` a benign `file_system.bash` `ls` payload in a valid temp `cwd` | PASS (exit 0, empty stdout) |

### Guard 3 — Vibe Materialized Containment, Freshness & CI Discovery Gate

**Property.** Every file installed by `install-vibe-adapter.ts` resolves strictly inside `root.resolve()` (zero escaping symlinks), carries `PAYLOAD_DIRS` + Vibe-native `go`/`help`/`sync` shims (`user-invocable: true`) without mutating canonical skills, detects drift against `sourceRoot` via `--check`, and passes pinned keyless `mistral-vibe==3.2.9` discovery in CI (`harness-discovery-smoke.ts --harness vibe`).

**Assembly.** `plugins/soleur/scripts/install-vibe-adapter.ts` (`installVibeAdapter`, `installProblems`, `--check`) is the sole install chokepoint; `plugins/soleur/scripts/harness-discovery-smoke.ts` (`arms.vibe`) is the CI discovery chokepoint.

**Threat model.** Accidental drift (stale `~/.vibe/plugins/soleur/` relative to `sourceRoot` after Soleur upgrade, accidental symlink escaping `root.resolve()`, or upstream Vibe schema break); deliberate tampering with local `$HOME` is out of scope.

**Anchor.** `install-vibe-adapter.ts --check` reads `.soleur-vibe-source.json` (or `--plugin-root`), recomputes expected materialized bytes from the source checkout, and compares byte-for-byte against `--target`; CI smoke pins `VIBE_PIN: "3.2.9"` with `enable_telemetry = false` and compares observed Vibe discovery against canonical `skills/` and `walkAgents()`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Modify a materialized file inside `<target>/skills/go/SKILL.md` after install and run `--check` | RED (`STALE:`) |
| 2 | Plant a symlink inside `<target>` resolving outside `<target>` and run `--check` | RED (`INVALID:` containment violation) |
| 3 | Run `install-vibe-adapter.ts --check` against an empty target directory (0 files installed — dispatch vacuity) | RED (`MISSING:`) |
| 4 | Add a second canonical skill in a temp `--plugin-root` after installing the first and run `--check` | RED (`MISSING:` on second skill) |
| 5 | Must-PASS non-canonical input: install to a fresh custom `--target /tmp/<scratch>` and verify `--check` exits 0 + prints `vibe-install ok` while canonical `plugins/soleur/skills/go/SKILL.md` retains `user-invocable: false` | PASS (`vibe-install ok`) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] can you please add support for the latest Mistral Vibe Harness, the same way we added support for other harnesses in Soleur?" | FR1–FR6 / Phases 1–4 (`plugins/soleur/vibe/`, `harness.ts`, installer, hook bridge, tests, ADR-357, C4, CI discovery) | mapped |
| 2 | "[issue #14819] Full native Mistral Vibe v3.2+ harness only — skills, generated subagents, blocking hooks, harness.ts, installer, ADR & live-verified support bar (decoupled from Mistral Large 4 BYOK/self-host in #9648; supersedes #9650)" | FR1–FR6 / Phases 1–4 (`sync-vibe-adapter.ts`, `install-vibe-adapter.ts`, `vibe-hook-bridge.sh`, `vibe-dispositions.tsv`, `harness.ts`, `ADR-357`, `SHAPE-NOTE.md`) | mapped |
| 3 | "[brainstorm Approach A] PR 1 dark native Vibe adapter + live 4-point ADR-274 verification (using your local Vibe + personal/non-Jikigai key); PR 2 CLO-reviewed public install docs + optional dev-channel announcement; plus a separate small roadmap PR logging the #13980 soft-freeze exception" | PR 1 = Phases 1–4 (`#14819`); PR 2 = `#14821` (deferred follow-up); roadmap PR = separate small PR (not edited here) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/scripts/sync-vibe-adapter.ts` + `plugins/soleur/vibe/{plugin.json,INSTRUCTIONS.md,ai.mistral.vibe/**}` | Asks 1–2 ("native Mistral Vibe v3.2+ harness", "generated subagents", "the same way we added support for other harnesses") | asked |
| `plugins/soleur/scripts/install-vibe-adapter.ts` | Ask 2 ("installer") | asked |
| `plugins/soleur/vibe/vibe-hook-bridge.sh` + `.claude/hooks/vibe-dispositions.tsv` | Ask 2 ("blocking hooks") + ADR-223 hook disposition contract | asked |
| `plugins/soleur/lib/{harness,harness-tool-map,workflow-fidelity}.ts` | Ask 2 ("harness.ts") | asked |
| `plugins/soleur/commands/{go,help}.md` | Asks 1–2 ("the same way we added support for other harnesses") | asked |
| `plugins/soleur/scripts/{emit-decision.sh,seat-liveness.sh,lib/operator-script.sh}` | — | inferred — justification: exhaustive `Harness` consumers in Soleur's scripts (`VALID_HARNESSES`, `soleur_op_in_agent_harness`, route telemetry) would treat Vibe as `unknown` or bypass operator-script TTY guard without `"vibe"` arms |
| `plugins/soleur/scripts/harness-discovery-smoke.ts` + `.github/workflows/ci.yml` | Ask 1 ("the same way we added support for other harnesses") + ADR-245 CI discovery mandate | asked |
| `plugins/soleur/test/{vibe-harness,vibe-adapter-drift,vibe-hooks}.test.ts` + existing harness test updates | Ask 2 ("live-verified support bar") + `cq-write-failing-tests-before` | asked |
| `ADR-357` + `measurements.md` + `SHAPE-NOTE.md` | Asks 2–3 ("ADR & live-verified support bar", "live 4-point ADR-274 verification") | asked |
| `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) mandates C4 updates in the same PR as a new `#external` harness ADR so architecture diagrams never lag `ADR-357` |

### Split Assessment

- Subsystems touched: 3 — `plugins/soleur`, `.claude`, `.github` (plus `knowledge-base` docs/ADRs/C4)
- Planned files: ~103 files (~33 hand-authored/edited files + 70 deterministic generated `plugins/soleur/vibe/ai.mistral.vibe/agents/*.toml` stubs) | Estimated changed lines: ~4,500–6,500 (comparable to OpenCode PR `#10571`: 6,555 lines / 120 files)
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines (file/line thresholds exceeded due to the 70 generated agent TOML stubs)
- Recommendation: **split already applied at the natural product seam (`#14819` dark adapter PR 1 vs `#14821` public docs/announcement PR 2 vs separate `#13980` roadmap exception PR); keep PR 1 as a single atomic PR** because `vibe-adapter-drift.test.ts` atomically pins the 70 generated TOML stubs to `sync-vibe-adapter.ts` and `ADR-357` + C4 belong in the same PR (matching OpenCode `#10571` precedent).

## Domain Review

**Domains relevant:** Product, Legal, Engineering, Marketing *(carried forward from 2026-12-27 brainstorm `## Domain Assessments`; all 8 domains assessed; zero brainstorm-recommended specialists omitted)*.

### Product
**Status:** reviewed (carry-forward from brainstorm; CPO sign-off required via `requires_cpo_signoff: true`)
**Assessment:** Secondary developer surface (`Post-MVP / Later` milestone, off Phase 4 Segment B critical path). Requires separate small roadmap PR logging `#13980` soft-freeze exception (like `#14518`), one-command `~/.vibe/plugins/soleur/` install with telemetry opt-out notice, and gating all public claims behind `#14821` (4-point live bar + CLO sign-off + `#11833`). Product/UX Gate tier: **NONE** (pure CLI harness adapter; zero UI-surface paths in Files to Create / Edit per `ui-surface-terms.md`).

### Legal
**Status:** reviewed (carry-forward from brainstorm; Phase 2.7 GDPR/Compliance attestation)
**Assessment:** Local CLI adapter with zero Jikigai-held Mistral credentials and zero Jikigai-run sessions adds no sub-processor, touches zero regulated-data regex surfaces (`apps/web-platform/{supabase/migrations,lib/auth,server/*auth*,app/api}`, `*.sql`), and requires no precondition edits to canonical `docs/legal/*` (ADR-291 / `#10815` precedent). Hard boundary (`#14491` D10): zero Jikigai-billed Mistral keys even for dev/CI verification. Zero `"EU-sovereign"` or `"zero telemetry"` claims; disclose Vibe's default `enable_telemetry = true` opt-out; zero vendored Apache-2.0 source code.

### Engineering
**Status:** reviewed (carry-forward from brainstorm + 4-agent plan review panel)
**Assessment:** Hybrid Option B (`plugins/soleur/vibe/` generated tree + `install-vibe-adapter.ts` materializer) avoids the Claude `user-invocable: false` conflict, copies `PAYLOAD_DIRS` with Vibe entry shims and `.soleur-vibe-source.json` freshness provenance, and satisfies Vibe `_paths.py` containment and ADR-245. Single `vibe-hook-bridge.sh` separates fail-closed Bash `pre-tool` from fail-soft `session-start`; 70 generated subagent TOMLs validate via `Bun.TOML.parse()` with `description <= 300` chars, `disabled_tools = ["task"]`, and no `active_model`; full `Harness` + `AgentSpawn["tool"]` sweep + `ADR-357` + C4 + keyless pinned `vibe==3.2.9` advisory CI discovery.

### Marketing
**Status:** reviewed (carry-forward from brainstorm)
**Assessment:** Zero public claims in PR 1 (`README.md`, `plugins/soleur/docs/`, `docs/legal/`, `blog/` untouched). PR 2 (`#14821`) adds install docs, measured capability gaps, and optional developer-channel launch copy after 4-point live bar + CLO copy sign-off.

**Brainstorm-recommended specialists:** `soleur:legal:clo` (copy sign-off deferred to PR 2 `#14821`), `soleur:engineering:review:user-impact-reviewer` (invoked at review time for `single-user incident`).

## Acceptance Criteria

### Functional Requirements
- [ ] `bun plugins/soleur/scripts/sync-vibe-adapter.ts --check` exits 0 printing `vibe-adapter ok`, with `plugins/soleur/vibe/` containing `plugin.json` (Agent Plugins 1.0 `$schema`, `ai.mistral.vibe` `schemaVersion: 1`, no `version` key), `INSTRUCTIONS.md` (`>= 30` tool-map rows), `vibe-hook-bridge.sh`, `ai.mistral.vibe/hooks.toml`, and all 70 generated `ai.mistral.vibe/agents/*.toml` (valid under `Bun.TOML.parse()`, `description <= 300` chars, `instructions <= 65_536` chars, `disabled_tools = ["task"]`, no `active_model`, zero absolute machine paths).
- [ ] `bun plugins/soleur/scripts/install-vibe-adapter.ts` materializes a containment-clean bundle at `~/.vibe/plugins/soleur/` (and `--project` / `--target`) containing `PAYLOAD_DIRS` (`commands/`, `lib/`, `.claude-plugin/`, `skills/`, `hooks/`, `scripts/`, `agents/`, `vibe/`), zero escaping symlinks, Vibe-native `skills/{go,help,sync}/SKILL.md` (`user-invocable: true`), and `.soleur-vibe-source.json` provenance without modifying canonical `plugins/soleur/skills/{go,help,sync}/SKILL.md`, exiting 0 printing `vibe-install ok` on `--check`.
- [ ] `plugins/soleur/vibe/vibe-hook-bridge.sh` runs in two modes: (a) `pre-tool` executes bound canonical Bash PreToolUse guards from `payload.cwd` with `CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"`, normalizes `bash`/`file_system.bash` → `"Bash"`, and fails closed (`{"decision":"deny",...}`) on guard denial (`ask` promoted to `deny` if 2-state), unexpected `tool_name`, malformed JSON, missing `cwd`, or non-zero error (ADR-165); (b) `session-start` fails soft, injects `AGENTS.rules.md` via `.claude/hooks/session-rules-loader.sh` + `bare-root-cwd-guard.sh`, and checks `.soleur-vibe-source.json` freshness.
- [ ] `.claude/hooks/vibe-dispositions.tsv` accounts for every hook in `plugins/soleur/hooks/hooks.json` plus `.claude/hooks/session-rules-loader.sh` (arbitrating `operator-stage-approval.sh`, `stop-hook.sh`, `unkept-promise-hook.sh`, and Phase-1-measured `review-seat-guard.sh` / `destructive-command-guard.sh` states honestly), passing the 3-way guard-registration triangle in `plugins/soleur/test/vibe-hooks.test.ts`.
- [ ] `Harness` in `plugins/soleur/lib/harness.ts` includes `"vibe"` and `AgentSpawn["tool"]` includes `"task"`, with `LIVENESS_CAPABILITIES.vibe = { inBandNudge: false, asyncWait: true, childDiskHeartbeat: true, subagentHooks: true }`, a Phase-1-measured `detectHarness()` arm (never `VIBE_HOME`; process heuristic gated to `env === process.env`), `GH_STDOUT_ONLY_READ` in `pollInstructions("vibe")`, and full parity across `harness-tool-map.ts`, `workflow-fidelity.ts`, `emit-decision.sh`, `seat-liveness.sh`, `lib/operator-script.sh`, `commands/go.md`, and `commands/help.md`.
- [ ] `measurements.md` records Phase 1 keyless & live probes on `mistral-vibe==3.2.9` (using zero Jikigai-billed Mistral credentials), and `SHAPE-NOTE.md` records all 4 ADR-274 points (`ADR-357` promoted to `accepted` if all 4 live LLM points pass with operator's personal/non-Jikigai key, or cleanly retained at `adopting` with `#14821` blocked if personal key is deferred).
- [ ] `model.c4`, `views.c4`, and regenerated `model.likec4.json` model `mistralVibe` (`#external`) connected to `founder` and `platform.plugin` in `context` and `containers` views, passing `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `c4-count-parity.test.sh`.
- [ ] `.github/workflows/ci.yml` `guards-advisory` includes keyless pinned `mistral-vibe==3.2.9` discovery smoke (`harness-discovery-smoke.ts --harness vibe`, `enable_telemetry = false`, ADR-177 exit 3 on `UNRESOLVED`).

### Non-Functional & Compliance Requirements
- [ ] Zero edits to `README.md`, `plugins/soleur/docs/`, `docs/legal/`, `knowledge-base/product/roadmap.md`, `plugins/soleur/hooks/hooks.json`, or canonical `plugins/soleur/skills/{go,help,sync}/SKILL.md` in PR 1.
- [ ] Zero `"EU-sovereign"`, `"GDPR-certified"`, or `"zero telemetry"` claims; `vibe/INSTRUCTIONS.md` explicitly documents Vibe's default `enable_telemetry = true` opt-out (`enable_telemetry = false`) and advisory `<promise>DONE</promise>`.
- [ ] NFR register (`knowledge-base/engineering/architecture/nfr-register.md`) unaffected (local CLI plugin adapter only; zero hosted latency/availability/cost-tier change).

### Quality Gates
- [ ] Targeted Bun test suites pass (`vibe-harness.test.ts`, `vibe-adapter-drift.test.ts`, `vibe-hooks.test.ts`, `harness.test.ts`, `harness-tool-map.test.ts`, `workflow-fidelity.test.ts`, `agent-liveness.test.ts`, `harness-parity-tree.test.ts`, `harness-discovery-smoke.test.ts`, `pr-merge-poll.test.ts`, `components.test.ts`), `c4-count-parity.test.sh` passes, and CI's required `test` check passes on the pushed head.
- [ ] `soleur:review` panel (including `soleur:engineering:review:user-impact-reviewer` and `soleur:engineering:review:typescript-reviewer`) findings resolved before PR-ready.

## Test Scenarios

- **Unit (`vibe-adapter-drift.test.ts`):** Given the canonical 70-agent registry via `walkAgents(root)`, when `sync-vibe-adapter.ts --check` runs, then it exits 0 printing `vibe-adapter ok` and every generated `.toml` parses cleanly via `Bun.TOML.parse()` with `description <= 300` chars and no `active_model`; when any generated TOML is mutated, a 350-char description is uncompacted, `vibe-hook-bridge.sh` or `INSTRUCTIONS.md` is deleted, or an absolute machine path leaks, then `--check` exits 1 with the exact diagnostic.
- **Unit (`vibe-harness.test.ts`, `harness.test.ts`, `agent-liveness.test.ts`, `workflow-fidelity.test.ts`, `pr-merge-poll.test.ts`, `harness-discovery-smoke.test.ts`):** Given the Phase-1-measured Vibe marker, when `detectHarness(env)` runs, then it returns `"vibe"` while `VIBE_HOME` alone returns `"unknown"` and `CLAUDECODE` / `OPENCODE` retain precedence; `formatSkillInvocation`, `invokeSkill`, `spawnAgent` (`tool: "task"`), `pollInstructions` (`GH_STDOUT_ONLY_READ`), `routingInstructions`, `getLivenessCapabilities("vibe")`, and `isStructurallyParseable("vibe", ...)` satisfy every contract.
- **Unit (`harness-tool-map.test.ts`, `harness-parity-tree.test.ts`):** Given `plugins/soleur/vibe/INSTRUCTIONS.md`, when `readToolsTable(VIBE_INSTRUCTIONS)` runs, then `table.size >= 30` and every `CLAUDE_CODE_TOOLS` member used in the corpus has a non-empty Vibe translation; `commands/go.md` keeps exactly 3 `harness-forms` regions matching the pinned `EXEMPT` count.
- **Integration (`vibe-hooks.test.ts`):** Given `vibe-hook-bridge.sh pre-tool` invoked from `plugin_root` with stdin JSON carrying `cwd` = temp worktree and `tool_name` = `"file_system.bash"`, when the command is `agent-browser snapshot` or `terraform destroy`, then stdout emits valid `{"decision":"deny","reason":"..."}`; when stdin JSON is malformed, `tool_name` is unexpected, or `cwd` is absent, it fails closed with deny; when the command is benign `ls`, it exits 0 with empty stdout; `session-start` fails soft and injects `AGENTS.rules.md`; and the 3-way triangle test asserts every `hooks.json` entry appears in `.claude/hooks/vibe-dispositions.tsv`.
- **Integration (`install-vibe-adapter.ts` in `vibe-adapter-drift.test.ts`):** Given a fresh temp target directory, when `install-vibe-adapter.ts --target <dir>` runs, then zero symlinks escape `realpath(<dir>)`, `PAYLOAD_DIRS` + `.soleur-vibe-source.json` exist, `<dir>/skills/{go,help,sync}/SKILL.md` are Vibe shims with `user-invocable: true`, canonical `plugins/soleur/skills/{go,help,sync}/SKILL.md` retain `user-invocable: false`, and `--check` exits 0 printing `vibe-install ok` (and exits 1 `STALE:` after mutating a materialized file).
- **E2E (`pyramid-justified: verifies real Mistral Vibe v3.2.9 plugin loader, hook runtime, and subagent spawn that unit fixtures cannot emulate`):** Given `mistral-vibe==3.2.9` installed locally with `install-vibe-adapter.ts` materialized to `~/.vibe/plugins/soleur/` and `enable_telemetry = false`, when live probes execute using the operator's personal/non-Jikigai key, then all 4 ADR-274 points pass and are quoted verbatim in `SHAPE-NOTE.md` + `measurements.md`.

## Dependencies & Risks

- **Local Vibe CLI availability & credentials:** `vibe` is not currently installed on this host (`which vibe` empty); Phase 1 installs `mistral-vibe==3.2.9` via `uv tool install --python 3.14 mistral-vibe==3.2.9`. Keyless CLI discovery probes run without any API key; live LLM turns for Phase 4 `SHAPE-NOTE.md` require the operator's personal Mistral account/API key or a non-Jikigai provider configured in Vibe (never a Jikigai-billed Mistral key per `#14491` D10). If no personal key is available during implementation, `ADR-357` lands as `adopting` and `#14821` stays blocked until live LLM capture lands.
- **Undocumented `bash` env var:** If live Phase 1 measurement shows Vibe `v3.2.9` does not inject a dedicated env var into `bash` tool subprocesses, `detectHarness()` uses a measured safe heuristic gated to `env === process.env` (never `VIBE_HOME`) and documents it in `measurements.md` §1.0 and `ADR-357`.
- **ADR ordinal collision:** `ADR-357` is provisional until merge; `soleur:ship` re-verifies against `origin/main`.
- **Roadmap soft-freeze exception (`#13980`):** Log in its own small `knowledge-base/product/roadmap.md` PR (mirroring `#14518`), strictly outside PR 1.

## References

- Brainstorm: `knowledge-base/project/brainstorms/2026-12-27-mistral-vibe-harness-brainstorm.md`
- Spec: `knowledge-base/project/specs/feat-mistral-vibe-harness/spec.md`
- Tracking issue: `#14819` | Draft PR: `#14815` | Deferred PR 2 docs: `#14821`
- Decoupled / superseded prior art: `#9648`, `#9650`, `#9640`, `#9608`, `#9609`, `#13980`, `#14491`
- Reference implementations: OpenCode V2 (`ADR-291`, PR `#10571` / `#10745` / `#10815`), Antigravity CLI (PR `#10362`), Cursor CLI (`ADR-274`), Hook Dispositions (`ADR-223`), Cross-Harness Liveness (`ADR-332`)
- Upstream Mistral Vibe `v3.2.9`: [mistralai/mistral-vibe](https://github.com/mistralai/mistral-vibe)
