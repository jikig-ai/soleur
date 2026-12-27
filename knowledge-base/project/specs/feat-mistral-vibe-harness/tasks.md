# Tasks: Native Mistral Vibe (`v3.2+`) CLI Plugin Adapter (`#14819`)

Plan: `knowledge-base/project/plans/2026-12-27-feat-native-mistral-vibe-cli-adapter-plan.md`
Spec: `knowledge-base/project/specs/feat-mistral-vibe-harness/spec.md`
Branch: `feat-mistral-vibe-harness` | Draft PR: `#14815` | Deferred PR 2 docs: `#14821`

## Phase 1: Live Measurement Probe & Contract Lock

- [ ] 1.1 Install `mistral-vibe==3.2.9` locally (`uv tool install --python 3.14 mistral-vibe==3.2.9`) and configure scratch `VIBE_HOME/config.toml` with `enable_telemetry = false` (zero Jikigai-billed Mistral credentials per `#14491` D10)
- [ ] 1.2 Probe keyless CLI introspection command, plugin discovery when root `plugin.json` and `.claude-plugin/plugin.json` coexist, and strict TOML validation of `ai.mistral.vibe/agents/*.toml` + `hooks.toml`
- [ ] 1.3 Probe live `bash` subprocess env vars (identifying CLI-only detection marker, never `VIBE_HOME`), `/soleur:go` vs `/go` and `/soleur:help` slash behavior, `session_start` output schema, `pre_tool` `ask` vs 2-state `deny`, verified subagent identity on `pre_tool` (`agent_name`), and whether subagents can `read_file` inside `PLUGIN_ROOT`
- [ ] 1.4 Record all measurements in `knowledge-base/project/specs/feat-mistral-vibe-harness/measurements.md` (`§1.0`–`§4.0`)

## Phase 2: Adapter Generator, Hook Bridge & Materializing Installer (TDD)

- [ ] 2.1 Write failing tests in `plugins/soleur/test/vibe-adapter-drift.test.ts` and `plugins/soleur/test/vibe-hooks.test.ts` covering all Guard 1, Guard 2, and Guard 3 mutation-matrix rows
- [ ] 2.2 Author `plugins/soleur/vibe/INSTRUCTIONS.md` (`## Tools` table `>= 30` rows covering all used `CLAUDE_CODE_TOOLS`, routing contract, depth-1 subagent flattening, advisory `<promise>DONE</promise>`, default `enable_telemetry = true` opt-out notice)
- [ ] 2.3 Implement `plugins/soleur/vibe/vibe-hook-bridge.sh` (`pre-tool` fail-closed Bash-only mode with `cd payload.cwd`, `CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT"`, `file_system.bash`/`bash` → `"Bash"`, ADR-165 deny JSON; `session-start` fail-soft rules-loader + `bare-root-cwd-guard.sh` + freshness check)
- [ ] 2.4 Implement `plugins/soleur/scripts/sync-vibe-adapter.ts` (`--root`, `--check`, `--help`, exit 2 on unknown flags, `node:` imports + `import type`, reusing `walkAgents(root)`, `<= 300`-char description compaction, `disabled_tools = ["task"]`, no `active_model`, `Bun.TOML.parse()` validation, `ADAPTER_SOURCE_FILES` `MISSING-SOURCE:` check)
- [ ] 2.5 Run `bun plugins/soleur/scripts/sync-vibe-adapter.ts` to commit generated `plugins/soleur/vibe/{plugin.json,ai.mistral.vibe/hooks.toml,ai.mistral.vibe/agents/*.toml}` and verify `--check` exits 0 (`vibe-adapter ok`)
- [ ] 2.6 Implement `plugins/soleur/scripts/install-vibe-adapter.ts` (`--target`, boolean `--project`, `--plugin-root`, `--check`, `--help`; reusing `walkPayloadFiles()`; materializing `PAYLOAD_DIRS`, Vibe entry shims for `go`/`help`/`sync` with `user-invocable: true`, and `.soleur-vibe-source.json` provenance; zero escaping symlinks; atomic writes; `0o755` exec bits)
- [ ] 2.7 Commit `.claude/hooks/vibe-dispositions.tsv` accounting for every hook in `plugins/soleur/hooks/hooks.json` + `.claude/hooks/session-rules-loader.sh` and verify `vibe-hooks.test.ts` + `vibe-adapter-drift.test.ts` pass

## Phase 3: Core Harness Union, Routing, Scripts & Parity Tests (TDD)

- [ ] 3.1 Write failing unit tests in `plugins/soleur/test/vibe-harness.test.ts` and extend `harness.test.ts`, `harness-tool-map.test.ts`, `workflow-fidelity.test.ts`, `agent-liveness.test.ts`, `pr-merge-poll.test.ts`
- [ ] 3.2 Extend `plugins/soleur/lib/harness.ts` (`Harness` + `"vibe"`, `AgentSpawn["tool"]` + `"task"`, `LIVENESS_CAPABILITIES.vibe`, measured `detectHarness()` arm, `formatSkillInvocation`, `invokeSkill`, `formatAgentSpawn`, `spawnAgent`, `pollInstructions` with `GH_STDOUT_ONLY_READ`, `routingInstructions`), `harness-tool-map.ts` (`VIBE_INSTRUCTIONS`), and `workflow-fidelity.ts`
- [ ] 3.3 Update `plugins/soleur/scripts/emit-decision.sh`, `plugins/soleur/scripts/seat-liveness.sh`, and `plugins/soleur/scripts/lib/operator-script.sh` with `"vibe"` arms
- [ ] 3.4 Update `plugins/soleur/commands/go.md` (3 existing `<!-- harness-forms -->` regions + Step 0 Vibe freshness gate + unknown-harness install hint; keep `<!-- eval-gate:block:go-routing -->` untouched) and `plugins/soleur/commands/help.md`, and update pinned `EXEMPT` count in `plugins/soleur/test/harness-parity-tree.test.ts`

## Phase 4: Advisory CI Discovery, Live 4-Point Bar, ADR-357 & C4

- [ ] 4.1 Extend `plugins/soleur/scripts/harness-discovery-smoke.ts` with keyless `"vibe"` arm (exhaustive `switch` with `never` in `isStructurallyParseable`, scratch `VIBE_HOME` with `enable_telemetry = false`, ADR-177 exit 3 on `UNRESOLVED`) and add tests in `plugins/soleur/test/harness-discovery-smoke.test.ts`
- [ ] 4.2 Wire `astral-sh/setup-uv` + `harness-discovery-install-vibe` + `harness-discovery-vibe` + `aggregate` into `.github/workflows/ci.yml` `guards-advisory` pinned to `VIBE_PIN: "3.2.9"`
- [ ] 4.3 Run `install-vibe-adapter.ts` locally and capture all 4 ADR-274 points into `knowledge-base/project/specs/feat-mistral-vibe-harness/SHAPE-NOTE.md` (zero Jikigai-billed Mistral credentials per `#14491` D10)
- [ ] 4.4 Write `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-mistral-vibe-plugin-adapter.md` (re-verifying free ordinal vs `origin/main`; `accepted` if all 4 live points captured, else `adopting`)
- [ ] 4.5 Update `knowledge-base/engineering/architecture/diagrams/model.c4` and `views.c4` (`mistralVibe` `#external` system + `founder -> mistralVibe` + `mistralVibe -> platform.plugin` in `context` and `containers` views), run `scripts/regenerate-c4-model.sh`, and verify `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `c4-count-parity.test.sh`
- [ ] 4.6 Run affected test suites (`bun test` across all touched harness/vibe/components suites, `c4-count-parity.test.sh`, and the affected test gate), verify zero public-surface edits (`README.md`, `plugins/soleur/docs/`, `docs/legal/`, `roadmap.md`), and verify CI's required `test` check passes on the pushed head
