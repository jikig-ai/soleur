# Mistral Vibe `v3.2.9` — Live Contract Measurements (`#14819`)

- **Date:** 2026-12-27
- **Target CLI:** `mistral-vibe==3.2.9` (`vibe 3.2.9`, installed via `uv tool install --python 3.14 mistral-vibe==3.2.9`, Python 3.14)
- **Credentials used:** None (zero-key local runtime inspection + hermetic `NativePluginResolver` probes; zero Jikigai-billed Mistral credentials per `#14491` D10; `enable_telemetry = false`).

## §1.0 Environment Detection Marker & Process Environment

- **Verified source:** `vibe/core/utils/shell.py` (`VIBE_SESSION_ENV`) and `vibe/app_server/_runtime.py` (`spawn_shell_command` / runtime shell env).
- **Exact marker:**
  ```python
  # Lets a command or script tell it was started by Vibe.
  VIBE_SESSION_ENV = {"VIBE_SESSION": "1"}
  ```
- **Additional session env vars set by `_shell_environment()`:** `NONINTERACTIVE=1`, `NO_TTY=1`, `VIBE_SESSION=1`.
- **Non-marker (rejected):** `VIBE_HOME` is a user-configurable home-directory override (defaults to `~/.vibe`) that a shell profile can export globally; `detectHarness()` MUST NOT key on `VIBE_HOME`.
- **Precedence decision:** Check `env.VIBE_SESSION` right after `CLAUDECODE` and `OPENCODE` (runtime-injected session markers ahead of profile-path `*_HOME` markers like `GROK_HOME`/`DEVIN_HOME`).

## §2.0 Native Agent Plugins 1.0 Discovery & Coexistence

- **Discovery roots:** `~/.vibe/plugins/<dir>/` (user scope) and `.vibe/plugins/<dir>/` (project scope, requires trusted folder).
- **Format preference (`vibe/core/plugins/_compatibility.py` `detect_plugin_source_format`):**
  - Checks `root/plugin.json` with `"$schema": "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json"` **first** (`DetectedPluginFormat.AGENT_PLUGINS_1_0`).
  - Verified live on `v3.2.9`: when BOTH `plugin.json` (Agent Plugins 1.0) AND `.claude-plugin/plugin.json` (needed by `go.md`'s 3 ADR-179 manifest-identity resolvers) coexist in the same plugin root, `detect_plugin_source_format(root)` returns:
    ```text
    PluginFormatDetection(source_format=<DetectedPluginFormat.AGENT_PLUGINS_1_0: 'agent_plugins_1_0'>, marker_paths=(PosixPath('.../soleur/plugin.json'),), unsupported_schema=None, found_formats=())
    ```
  - `NativePluginResolver(user_roots=(...,), data_root_base=...).resolve()` returns `issues=[]`, `unsupported_components=()`.
- **Containment (`vibe/core/plugins/_paths.py`):** Every resolved file inside a plugin must satisfy `resolved_target.is_relative_to(root.resolve())`. Escaping symlinks raise `PluginPathOutsideRootError`. Therefore `install-vibe-adapter.ts` materializes real files (zero symlinks).
- **Skill namespacing & slash menu:**
  - Verified live: `skills/go/SKILL.md` with `user-invocable: true` resolves as `res.skills['soleur:go']` (`user_invocable=True, model_invocable=True`).
  - Plugin skills are invoked by the user as `/soleur:<skill>` (avoiding collision with Vibe's built-in `/help`) and by the model via the `skill` tool (`soleur:<skill>`).
  - Native Agent Plugins 1.0 ignores `commands/` and honors `user-invocable: false` and `disable-model-invocation: true`. Because canonical `plugins/soleur/skills/{go,help,sync}/SKILL.md` keep `user-invocable: false` (Claude Code contract) and carry Devin CLI shims, `install-vibe-adapter.ts` writes Vibe-native entry shims at `<target>/skills/{go,help,sync}/SKILL.md` with `user-invocable: true`.

## §3.0 Plugin-Bundled Subagents (`ai.mistral.vibe/agents/*.toml`)

- **Limits (`vibe/core/plugins/_native.py`):** `_MAX_PLUGIN_AGENTS = 128`, `_MAX_PLUGIN_AGENT_BYTES = 64 * 1024` (64 KiB). Soleur has 70 agents (`<= 128`).
- **Strict Pydantic schema (`_PluginAgentDocument`, `extra="forbid"`, `strict=True`):**
  - `schema_version = 1` (required)
  - `agent_type = "subagent"` (required)
  - `display_name`: optional, `1..100` chars
  - `description`: required, `1..300` chars (41/70 Soleur agents exceed 300 chars up to 813 chars → deterministic compaction required)
  - `safety`: `"safe" | "neutral" | "destructive" | "yolo"` (default `"neutral"`)
  - `active_model`: omitted so any configured provider/model inherits cleanly
  - `instructions`: optional, `<= 65_536` chars
  - `enabled_tools` / `disabled_tools`: list of unique non-blank strings
- **Resolved agent ID:** Verified live on `v3.2.9`: `ai.mistral.vibe/agents/engineering-cto.toml` resolves to `name='soleur:engineering-cto'` (`source_name='engineering-cto'`, `plugin_name='soleur'`).
- **Spawn tool & depth-1 limit:** Built-in `task` tool spawns subagents. `vibe/app_server/_session_api_subagents.py` enforces single-level subagents only ("Vibe keeps one level of subagents"), so every generated agent sets `disabled_tools = ["task"]`.
- **Instructions embedding:** Because subagents run in the user's project workspace where `outside_workdir = "ask"` by default (and `~/.vibe/plugins/soleur/` is outside the workspace), inline TOML `instructions` (all 70 Soleur agent bodies are `<= 33_985` bytes, well under Vibe's `65_536`-char cap) avoid prompting the user for outside-workdir file reads on every subagent spawn.

## §4.0 Plugin-Bundled Hooks (`ai.mistral.vibe/hooks.toml`)

- **Limits (`vibe/core/plugins/_native.py`):** `_MAX_PLUGIN_HOOKS = 128`, `_MAX_PLUGIN_HOOKS_BYTES = 64 * 1024`.
- **Format (`vibe/core/hooks/config.py`):** `[[hooks]]` TOML array with strict keys (`name`, `type`, `command`, optional `match`, `timeout`, `strict`, `description`).
- **Hook naming:** Verified live: hook `name = "session-start"` in plugin `soleur` resolves to `soleur:session-start`; `name = "pre-tool-bash"` resolves to `soleur:pre-tool-bash` (`strict = true`, `match = "bash|file_system\\.bash"`).
- **Execution environment (`vibe/app_server/_hook_process.py` & `vibe/core/plugins/_native.py`):**
  - Plugin hooks run with `cwd = plugin_root` and receive `PLUGIN_ROOT` and `PLUGIN_DATA` env vars automatically.
  - Stdin receives JSON including `session_id`, `transcript_path`, `cwd` (the session workspace!), `parent_session_id`, `hook_event_name`.
- **`session_start` output contract (`vibe/app_server/_host_hooks.py`):**
  - Reads **snake_case** JSON on stdout: `{"hook_specific_output":{"additional_context":"..."},"system_message":"..."}` (distinct from Claude Code's camelCase `hookSpecificOutput.additionalContext`).
- **`pre_tool` contract (`vibe/app_server/_hook_runner.py`):**
  - Stdin fields: `session_id`, `transcript_path`, `cwd`, `parent_session_id`, `hook_event_name: "pre_tool"`, `tool_name` (`file_system.bash`), `tool_call_id`, `tool_input` (`{"command": "...", ...}`).
  - **No verified `agent_name` field on `pre_tool` stdin:** `run_pre_tool_hook` only emits `_base_payload(context)` (`session_id`, `transcript_path`, `cwd`, `parent_session_id`) + tool fields, NOT `agent_name`. Therefore `review-seat-guard.sh` cannot verify subagent identity without violating AP-020 and is arbitrated `absent-with-reason` in `.claude/hooks/vibe-dispositions.tsv`.
  - **2-state decision model (`_interpret_pre_tool`):** supports `continue` (empty stdout or optional `system_message` / rewritten `hook_specific_output.tool_input`) and `deny` (`{"decision":"deny","reason":"..."}`); **no `ask` decision state exists**. With `strict = true`, non-zero exit or malformed stdout fails closed to `PreToolDecision(kind="skip")`. Therefore `destructive-command-guard.sh` promotes `ask` → `deny` and is recorded as `downgraded` in `.claude/hooks/vibe-dispositions.tsv`, and `operator-stage-approval.sh` (which requires atomic `ask` + command rewrite) is `absent-with-reason`.
- **`session_end` is non-blocking (`_host_hooks.py`):** runs in background and its output is ignored → `stop-hook.sh` and `unkept-promise-hook.sh` are `absent-with-reason`, and `<promise>DONE</promise>` is advisory (matching OpenCode ADR-291).

## §5.0 Keyless CI Discovery Surface

- Installed `vibe` Python environment (`head -1 "$(which vibe-app-server)"`) exposes `vibe.core.plugins._native.NativePluginResolver` directly with zero network calls, zero API keys, and `enable_telemetry = false`, validating the materialized `~/.vibe/plugins/soleur/` plugin end-to-end against `mistral-vibe==3.2.9`'s exact production parser and Pydantic schemas.
