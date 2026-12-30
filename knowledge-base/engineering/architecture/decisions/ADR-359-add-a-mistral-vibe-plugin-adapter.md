---
title: Add a Mistral Vibe plugin adapter
status: accepted
date: 2026-12-27
supersedes: none
related_adrs: [ADR-179, ADR-215, ADR-223, ADR-226, ADR-245, ADR-274, ADR-291, ADR-332]
tags: [harness, mistral-vibe, plugin]
brand_survival_threshold: single-user incident
---

# ADR-359: Add a Mistral Vibe plugin adapter

## Status

**Accepted — 2026-12-29** (PR `#14815`, issue `#14819`; live capture recorded in `SHAPE-NOTE.md` §7.1.6). The native Mistral Vibe (`v3.2.9+`, Agent Plugins 1.0) adapter, fail-closed `pre_tool` / fail-soft `session_start` hook bridge, materializing installer, `Harness` union wiring, keyless CI discovery smoke, and C4 model entries landed dark in PR 1 with **zero public support claims**.

This record was promoted from **`adopting`** to **`accepted`** on 2026-12-29 after an operator-keyed (non-Jikigai-billed, per `#14491` D10) live Mistral Vibe session reproduced the two substituted ADR-274 points (`SHAPE-NOTE.md` §7.1.2 live pipeline skill gates and §7.1.3 live `task` subagent spawn) and recorded them in the dated `SHAPE-NOTE.md` §7.1.6 section. Public install documentation and measured capability-gap disclosure proceed in `#14821` and require `soleur:legal:clo` review of the public copy.

This decision **supersedes `#9650`** (October 2026 skills-only deferral when Vibe lacked plugin hooks and subagents) and stays **strictly decoupled from `#9648`** (Mistral Large 4 API dogfood / BYOK web-platform provider / self-hosting).

Ordinal census on 2026-12-28 across `origin/main` and `refs/remotes/origin/*`: highest on `origin/main` is `ADR-357` (DSH plugin adapter, `#14816`), `ADR-358` is claimed on a remote branch, so `ADR-359` is reserved cleanly with zero collisions.

Every Mistral Vibe `v3.2.9` runtime fact below was measured locally against `mistral-vibe==3.2.9` and is recorded in `knowledge-base/project/specs/archive/20261227-151412-feat-mistral-vibe-harness/measurements.md`.

## Context

Mistral Vibe `v3.2.9` ships native **Agent Plugins 1.0** (`vibe/core/plugins/_native.py`) with root `plugin.json` (`"$schema": "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json"`), plugin skills namespaced as `soleur:<skill>`, plugin subagent TOMLs under `ai.mistral.vibe/agents/*.toml` (up to 128 agents, spawned via built-in `task`), and plugin hooks under `ai.mistral.vibe/hooks.toml` (`session_start`, `pre_tool`, `post_tool`, `session_end`).

Before this adapter, `Harness` had no `vibe` member, so a Mistral Vibe session fell through to `unknown` (Claude conventions) and could not enforce Soleur's Bash safety guards or spawn Soleur's 70 specialist agents.

Five live-measured properties of Mistral Vibe `v3.2.9` shape the adapter:

1. **Runtime detection (`vibe/core/utils/shell.py`):** Vibe injects `VIBE_SESSION=1` into tool and hook subprocesses (`VIBE_SESSION_ENV = {"VIBE_SESSION": "1"}`). `VIBE_HOME` is a user config-path variable that may live in shell profiles and must never classify a session on its own.
2. **Format coexistence (`detect_plugin_source_format`):** When both root `plugin.json` (Agent Plugins 1.0) and `.claude-plugin/plugin.json` exist in a materialized plugin directory, Vibe selects `agent_plugins_1_0` cleanly with zero issues. Keeping `.claude-plugin/plugin.json` in the materialized bundle lets `commands/go.md`'s three ADR-179 resolvers verify `CLAUDE_PLUGIN_ROOT` without changing canonical files.
3. **Self-contained materialization:** Vibe rejects symlinks escaping the plugin root during discovery, and canonical `plugins/soleur/skills/{go,help,sync}/SKILL.md` carry `user-invocable: false` (pinned for Claude Code) plus Devin-oriented bodies. Copying the full payload as real files at install time and emitting Vibe-native `go`/`help`/`sync` shims (`user-invocable: true`) keeps zero skill copies in git (ADR-245) while delivering a complete standalone `~/.vibe/plugins/soleur/` bundle.
4. **2-state blocking `pre_tool` hooks & non-blocking `session_end`:** Vibe's `pre_tool` hook protocol supports `continue` vs `{"decision":"deny","reason":"..."}` (no `ask` state) and omits `agent_name` from stdin. `session_start` reads snake_case `{"hook_specific_output":{"additional_context":"..."}}`. `session_end` cannot veto a stop.
5. **Depth-1 subagents & default telemetry:** Vibe restricts subagents to depth 1 (`_session_api_subagents.py`), so generated agent TOMLs set `disabled_tools = ["task"]` and omit `active_model` to inherit the session model. Vibe ships with `enable_telemetry = true` by default; `vibe/INSTRUCTIONS.md` discloses this and documents `enable_telemetry = false`.

## Considered Options

- **Native Agent Plugins 1.0 generator + materializing installer + fail-closed `pre_tool` hook bridge.** Pros: zero skill copies in git (ADR-245); deterministic drift-checked TOMLs (`sync-vibe-adapter.ts --check`); live blocking Bash guards; keyless CI discovery via Vibe's own `NativePluginResolver`. Chosen.
- **Skills-only symlinks (`#9650` posture).** Cons: leaves 70 specialist agents and all blocking guards dark even though Vibe `v3.2.9` supports both natively; symlinks escaping the plugin root fail Vibe's containment check. Rejected.
- **Commit copies of all 114 skills under `plugins/soleur/vibe/skills/`.** Cons: violates ADR-245 zero-skill-copy invariant and doubles skill diff noise. Rejected.
- **Simulate a blocking Stop hook or `ask` prompt.** Cons: Vibe `v3.2.9` has neither a blocking `session_end` contract nor a `pre_tool` `ask` state; simulating unsupported gates violates AP-020 / ADR-291. Rejected — `ask` fails closed to `deny`, `review-seat-guard.sh` and `operator-stage-approval.sh` are recorded `absent-with-reason`, and `<promise>DONE</promise>` is explicitly advisory.
- **Add a public "supports Mistral Vibe" claim in PR 1.** Cons: violates ADR-274 / ADR-291 two-PR discipline before live operator-keyed LLM capture and CLO copy review. Rejected — deferred to `#14821`.

## Decision

1. **`Harness` union & detection:** Add `"vibe"` to `Harness` and `"task"` to `AgentSpawn["tool"]` in `plugins/soleur/lib/harness.ts`. Check `env.VIBE_SESSION` immediately after `CLAUDECODE` and `OPENCODE` (before config-path markers `GROK_HOME`/`DEVIN_HOME`). Mirror `VIBE_SESSION` detection in `scripts/emit-decision.sh`, `scripts/seat-liveness.sh`, and `scripts/lib/operator-script.sh` (`soleur_op_in_agent_harness`).
2. **Generated adapter tree (`plugins/soleur/vibe/`):** `scripts/sync-vibe-adapter.ts` owns `vibe/plugin.json` (omitting `version` per `wg-never-bump-version-files-in-feature`), `vibe/ai.mistral.vibe/hooks.toml`, and all 70 `vibe/ai.mistral.vibe/agents/<stem>.toml` files (compacted descriptions `<= 300` chars, `disabled_tools = ["task"]`, omitted `active_model`). Committed agent TOMLs carry thin pointer stubs (keeping git free of duplicated canonical agent prose) while `sync-vibe-adapter.ts` validates the full inlined TOML (`<= 64 KiB`, `Bun.TOML.parse()`) on every check. Hand-authored source files inside `vibe/` are `INSTRUCTIONS.md` (pinned in `test/harness-tool-map.test.ts`) and `vibe-hook-bridge.sh`. Zero skills are committed under `vibe/`.
3. **Materializing installer (`scripts/install-vibe-adapter.ts`):** Copies canonical `skills/`, `agents/`, `commands/`, `hooks/`, `scripts/`, `lib/`, `.claude-plugin/`, `providers.lock.json`, and `vibe/` as regular files (zero symlinks) to `~/.vibe/plugins/soleur/` (or `./.vibe/plugins/soleur/` with `--project`, or custom `--target`), materializes the 70 `ai.mistral.vibe/agents/*.toml` files with full inlined canonical instructions (`inlineBodies: true`) so subagents run without `outside_workdir` reads, emits Vibe-native `skills/{go,help,sync}/SKILL.md` shims with `user-invocable: true` without touching canonical files, and stamps `.soleur-vibe-source.json` for freshness checks.
4. **Hooks & disposition ledger (ADR-223):** `vibe-hook-bridge.sh` handles `pre-tool` (`match = "re:bash|file_system\\.bash"`, fail-closed `deny` on guard `deny`/`ask`, malformed JSON, missing `jq`, or guard crash; `ask` verdicts prepend an explicit Vibe no-prompt explanation) and `session-start` (fail-soft snake_case `hook_specific_output.additional_context` loading `AGENTS.rules.md` + bare-root CWD guard + resolved plugin root hint, with stale-bundle freshness notices on `system_message` checked strictly via the already-installed `scripts/install-vibe-adapter.ts`). Every hook script is accounted for in `.claude/hooks/vibe-dispositions.tsv`.
5. **Keyless CI discovery (`guards-advisory`):** `scripts/harness-discovery-smoke.ts --harness vibe --pin 3.2.9` materializes the bundle via `install-vibe-adapter.ts` into a hermetic `VIBE_HOME` (`enable_telemetry = false`) and runs Vibe `3.2.9`'s own `NativePluginResolver` with zero network calls and zero API keys (`#14491` D10), verifying all skills, all 70 subagents, both hooks, and zero issues.
6. **Two-PR rollout & legal boundary:** PR 1 (`#14815`) makes zero public claims and zero Jikigai-billed Mistral API calls (`#14491` D10). PR 2 (`#14821`) owns public docs, telemetry opt-out visibility, capability-gap disclosure, and CLO copy review once live operator-keyed LLM evidence lands and this ADR flips to `accepted`.

## Consequences

- `plugins/soleur/test/vibe-adapter-drift.test.ts` fails CI whenever canonical agents change without re-running `bun plugins/soleur/scripts/sync-vibe-adapter.ts`.
- `plugins/soleur/test/harness-tool-map.test.ts` fails CI whenever a new Claude Code tool enters the Soleur doc corpus without a translation row in `plugins/soleur/vibe/INSTRUCTIONS.md`.
- `plugins/soleur/test/vibe-hooks.test.ts` and `vibe-harness.test.ts` enforce fail-closed Bash guard translation, snake_case `session_start` output, and `VIBE_SESSION` detection precedence.
- `guards-advisory` in `.github/workflows/ci.yml` exercises keyless `mistral-vibe==3.2.9` discovery on every PR without spending any Mistral API budget or holding any Mistral credential.

## Cost Impacts

None. Zero Jikigai subscription, zero Jikigai API key, and zero CI LLM spend (`#14491` D10). Operators bring their own Mistral Vibe CLI installation and model configuration.

## NFR Impacts

None. No hosted runtime change, no new Sentry monitor, and no production data-processing surface (Mistral Vibe runs locally on the operator's machine; default Vibe telemetry is disclosed with opt-out instructions in `plugins/soleur/vibe/INSTRUCTIONS.md`).

## Principle Alignment

- **AP-004 (Agent-native parity):** Aligned — skills, 70 subagents, and fail-closed Bash guards are wired natively; unsupported gates are reported honestly rather than simulated.
- **AP-006 (All knowledge in committed repo files):** Aligned — generated TOMLs, manifest, hooks config, and disposition ledger are committed and drift-checked.
- **AP-007 (Exhaust automation before manual steps):** Aligned — generator (`--check`), materializing installer (`--check`), and keyless CI discovery automate sync and verification.
- **AP-008 (Doppler for secrets):** N/A — zero secrets added; `#14491` D10 prohibits Jikigai Mistral credentials.
- **AP-011 (ADRs for architecture decisions):** Aligned — this record captures the architectural decision and promotion criteria.
- **AP-012 (New vendor checklist):** N/A — Mistral Vibe is an operator-installed local CLI harness, not a Jikigai processor or billed vendor.
