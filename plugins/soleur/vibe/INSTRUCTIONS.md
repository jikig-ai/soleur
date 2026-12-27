# Soleur on Mistral Vibe — routing and conventions

Hand-authored source file in `plugins/soleur/vibe/` (verified present by `scripts/sync-vibe-adapter.ts`).

## Skills

Mistral Vibe (`v3.2.9+`) loads Soleur as a native **Agent Plugins 1.0** package (`plugin.json` + `ai.mistral.vibe/`).
Plugin skills are automatically namespaced by Vibe as `soleur:<skill>`:

- **User-invocable slash commands:** `/soleur:go`, `/soleur:help`, `/soleur:sync`, `/soleur:plan`, `/soleur:work`, `/soleur:review`, `/soleur:ship`, etc. Because Vibe prefixes plugin skills with `soleur:`, `/soleur:help` does not collide with Vibe's built-in `/help`.
- **Model-invocable skills:** Load any Soleur skill via the `skill` tool using its qualified id (`soleur:<skill>`).
- **Operator-only skills:** Skills marked `disable-model-invocation: true` remain visible in the user slash menu and are hidden from the `skill` tool, matching Claude Code.

## Agents

All 70 Soleur agents are generated as native Vibe subagent TOML definitions under `ai.mistral.vibe/agents/<slug>.toml` (`schema_version = 1`, `agent_type = "subagent"`, `disabled_tools = ["task"]`).

- **Subagent IDs:** Vibe prefixes plugin subagents with `soleur:<stem>`, so `soleur:engineering:cto` maps to `soleur:engineering-cto` (file `ai.mistral.vibe/agents/engineering-cto.toml`).
- **Spawning:** Spawn subagents through Vibe's built-in **`task`** tool with the Vibe subagent id (`soleur:engineering-cto`) and a complete, self-contained prompt.
- **Depth-1 constraint:** Vibe enforces single-level subagents (`_session_api_subagents.py`). Every generated subagent sets `disabled_tools = ["task"]`. When a skill prescribes nested fan-out (for example `plan` / `deepen-plan` spawning research or review seats), the root session owns all spawns directly; if sequential inline execution is used instead, disclose `Reviewed-Coverage: sequential-fallback`.

## Adapter Freshness

`scripts/install-vibe-adapter.ts` materializes a self-contained plugin copy under `~/.vibe/plugins/soleur/` (or `.vibe/plugins/soleur/` with `--project`) so every file satisfies Vibe's `resolved_target.is_relative_to(root.resolve())` containment rule with zero escaping symlinks, and records the source checkout in `.soleur-vibe-source.json`.

- Check freshness: `bun "<source-root>/scripts/install-vibe-adapter.ts" --check --target "<install-dir>"`
- Refresh install: `bun "<source-root>/scripts/install-vibe-adapter.ts" --target "<install-dir>"` (then run `/reload-plugins` or restart Vibe)

## Paths and Entry Points

Plugin hooks and MCP processes receive `PLUGIN_ROOT` and `PLUGIN_DATA` automatically, while `bash` tool calls receive `VIBE_SESSION=1` (`vibe/core/utils/shell.py`) and do **not** export `CLAUDE_PLUGIN_ROOT` or substitute `${CLAUDE_PLUGIN_ROOT}` in markdown. The `session_start` hook injects the resolved materialized plugin root into session context; substitute that path (typically `~/.vibe/plugins/soleur` or `./.vibe/plugins/soleur` for `--project`) for `${CLAUDE_PLUGIN_ROOT}` before running canonical scripts.

## Telemetry Disclosure

Mistral Vibe enables usage telemetry and crash reporting by default (`enable_telemetry = true` in `~/.vibe/config.toml`), subject to Mistral's Privacy Policy. Soleur does not claim zero telemetry on Mistral Vibe; to opt out, set `enable_telemetry = false` in `~/.vibe/config.toml`.

## Tools

Canonical Soleur prose names Claude Code tools. Every tool referenced in Soleur's agent-read corpus maps below (`test/harness-tool-map.test.ts`).

| Soleur instruction | Mistral Vibe execution |
| --- | --- |
| Read / Glob / Grep | `read_file`, `grep`, and `bash` (`find` / `rg --files`) for file discovery |
| Write / Edit / MultiEdit | `write_file` for new files, `edit` for targeted replacements (run sequential `edit` calls for multi-hunk edits) |
| Bash / Shell | `bash` (Vibe injects `VIBE_SESSION=1` into session shell calls) |
| Skill `soleur:<name>` | The `skill` tool with the plugin-qualified id `soleur:<name>` (or user slash `/soleur:<name>`) |
| Task / Agent / spawn_subagent | The `task` tool with the generated Vibe subagent id (`soleur:<domain>-<name>`, e.g. `soleur:engineering-cto`). Depth-1 only (`disabled_tools = ["task"]`) |
| AskUserQuestion | `ask_user_question` — blocking user prompt with structured options and free-text fallback |
| TodoWrite / TodoRead | `todo` built-in tool for session task tracking |
| Monitor / AwaitShell / TaskOutput | No dedicated Monitor or AwaitShell tool exists. Use bounded `bash` checks (keeping stdout concise) or Vibe's background process tool where enabled |
| WebSearch / WebFetch / ToolSearch | `web_search` and `web_fetch`. No `ToolSearch` tool exists — built-in and plugin MCP tools are advertised directly |
| SendMessage / ListAgents | No inter-agent messaging or live subagent enumeration tool exists. Collect `task` results in the root session and re-spawn with updated context when needed |
| TaskCreate / TaskGet / TaskList / TaskUpdate / TaskStop | Use the built-in `todo` tool for step lists; no separate background-task CRUD API exists |
| RemoteTrigger / PushNotification / ScheduleWakeup / CronCreate / CronDelete / CronList | No equivalent in Mistral Vibe CLI. Report the unsupported gate explicitly rather than simulating it |
| EnterWorktree / ExitWorktree | No equivalent, and normally not needed: `worktree-manager.sh` creates the worktree itself. Only its exit code 75 asks for them, when a sandbox keeps `.git/worktrees` read-only. If that exit appears here, rerun the same command outside the sandbox, with approval where that is needed. Report the unsupported gate only if that is refused or not possible; do not commit on the main checkout |
| NotebookEdit | No dedicated notebook tool; inspect and edit `.ipynb` JSON with `read_file` and `edit` |
| Workflow scripts | Execute orchestration steps from the root session via `task` fan-outs (depth-1); never run Claude tool calls as shell JavaScript |

## Hooks and Completion

Mistral Vibe loads plugin hooks from `ai.mistral.vibe/hooks.toml`, dispatching through `vibe-hook-bridge.sh`. Every canonical hook in `plugins/soleur/hooks/hooks.json` and `.claude/hooks/session-rules-loader.sh` is accounted for in `.claude/hooks/vibe-dispositions.tsv` (ADR-223):

- **`session_start` (`vibe-hook-bridge.sh session-start`):** Fails soft, invokes `<cwd>/.claude/hooks/session-rules-loader.sh` (reuse-first) or reads `AGENTS.rules.md` with frontmatter stripped, delegates bare-root warnings to `bare-root-cwd-guard.sh`, injects the resolved plugin root path into `hook_specific_output.additional_context`, and reports stale-bundle notices on `system_message`.
- **`pre_tool` (`vibe-hook-bridge.sh pre-tool`, `strict = true`, `match = "re:bash|file_system\\.bash"`):** Runs inside `payload.cwd` (never `plugin_root`), exports `CLAUDE_PLUGIN_ROOT`, normalizes `bash`/`file_system.bash` to `"Bash"`, runs `browser-snapshot-credential-guard.sh` and `destructive-command-guard.sh`, and fails closed with `{"decision":"deny","reason":"..."}` on any deny, `ask` (promoted to `deny` with an explicit Vibe no-prompt explanation because Vibe `pre_tool` is 2-state), missing/relative `cwd`, malformed JSON, missing `jq`, or runtime error (ADR-165).
- **`review-seat-guard.sh` & `operator-stage-approval.sh`:** Recorded `absent-with-reason` in `.claude/hooks/vibe-dispositions.tsv` — Vibe `pre_tool` stdin omits verified subagent identity (`agent_name`) and lacks an atomic `ask` + command-rewrite state.
- **No blocking Stop hook:** Vibe's `session_end` hook runs asynchronously and ignores stdout, so `stop-hook.sh` and `unkept-promise-hook.sh` are `absent-with-reason`. `<promise>DONE</promise>` is **advisory** on Mistral Vibe (matching OpenCode ADR-291).
