---
title: "Mistral Vibe v3.2.9 Adapter: fnmatch Hook Matcher Trap, Materialized Layout, and Provenance Trust Boundaries"
date: 2026-12-27
category: integration-issues
tags: [mistral-vibe, harness, hooks, security, agent-plugins]
related_adrs: [ADR-165, ADR-223, ADR-274, ADR-291, ADR-357]
related_issues: ["#14819", "#14821", "#14815"]
---

# Mistral Vibe v3.2.9 Adapter: fnmatch Hook Matcher Trap, Materialized Layout, and Provenance Trust Boundaries

## Problem

When adding native Mistral Vibe (`v3.2.9`, Agent Plugins 1.0) support to Soleur (`ADR-357`, PR `#14815`), static schema validation (`NativePluginResolver` + `Bun.TOML.parse`) and unit tests initially passed while a 6-seat code review panel uncovered four runtime/security failure classes:

1. **Silently dead `pre_tool` Bash matcher:** `ai.mistral.vibe/hooks.toml` emitted `match = "bash|file_system\\.bash"`. Vibe's `vibe.app_server._hook_matcher.match_predicate()` defaults to `fnmatch` glob syntax unless prefixed with `re:`. Both `selects_tool(..., "file_system.bash")` and `selects_tool(..., "bash")` returned `False`, leaving both Bash safety guards dark at runtime even though `NativePluginResolver` registered the hook with zero issues.
2. **Provenance-file RCE & symlink TOCTOU:** Executing `${source_root}/scripts/install-vibe-adapter.ts` from a `.soleur-vibe-source.json` marker inside `session-start` allowed a tampered project-local `.vibe/plugins/soleur/` bundle to execute arbitrary code; `install-vibe-adapter.ts` also needed symlink/home/root/overlap target refusal and `O_NOFOLLOW` fd reads.
3. **Materialized layout & UX drift:** Promoting `vibe/INSTRUCTIONS.md` to `<target>/INSTRUCTIONS.md` broke `../vibe/INSTRUCTIONS.md` links in `commands/go.md`/`help.md` and `harness.ts`; downgrading `ask`→`deny` without prepending a Vibe-specific notice left users looking for an approval prompt that does not exist; and Vibe re-discovers plugins via `/reload-plugins`, not `/reload`.
4. **False-positive `argv` harness heuristic:** `/\bvibe\b/.test(process.argv.join(" "))` misclassified any Bun invocation in a `*vibe*` worktree or test file as `"vibe"` when `CLAUDECODE`/`OPENCODE` were unset.

## Solution

- **Live matcher predicate verification:** Emit `match = "re:bash|file_system\\\\.bash"` in `plugins/soleur/scripts/sync-vibe-adapter.ts`, and execute `selects_tool(match_predicate(h.config.match), "file_system.bash")` inside `plugins/soleur/scripts/harness-discovery-smoke.ts` (`VIBE_INTROSPECT_PY`) so CI proves live matcher selection rather than only TOML syntax.
- **Zero-trust hook bridge & installer:** In `plugins/soleur/vibe/vibe-hook-bridge.sh`, derive `RESOLVED_PLUGIN_ROOT` canonically from `SCRIPT_DIR` (`cd -P`), transform `pre_tool` JSON via stdin `jq -c` (no `--arg` `E2BIG`/NUL-byte strip), prepend an explicit Vibe no-prompt explanation on `ask)`→`deny`, inject `RESOLVED_PLUGIN_ROOT` into `session_start` context, and run freshness checks exclusively via the already-installed `${RESOLVED_PLUGIN_ROOT}/scripts/install-vibe-adapter.ts` under `timeout 10` (never executing code from `sourceRoot`). In `plugins/soleur/scripts/install-vibe-adapter.ts`, preserve `vibe/INSTRUCTIONS.md` at `vibe/INSTRUCTIONS.md`, validate `targetDir`, use separator-aware `pathContains`, and use `O_CREAT | O_EXCL | O_NOFOLLOW` + `fchmodSync` + `O_NOFOLLOW` reads with executable-bit drift checks.
- **Env-only detection:** Remove the `argv`/`title` `vibe` heuristic from `plugins/soleur/lib/harness.ts` so detection keys strictly on Vibe's runtime-injected `VIBE_SESSION=1` (matching `OPENCODE`).

## Session Errors

1. **JS regex `\b` (word boundary) used instead of `\u0008` (backspace) in `sync-vibe-adapter.ts` `tomlBasicString()`.**
   - **Prevention:** Always write control characters using `\uXXXX` hex escapes (`cq-regex-unicode-separators-escape-only`) and parse every generated TOML/JSON file with the real parser (`Bun.TOML.parse()`).
2. **Dead `hooks.toml` matcher (`bash|file_system\\.bash` missing `re:` prefix) passed `NativePluginResolver` and static regex tests.**
   - **Prevention:** Never trust manifest registration alone as proof that a matcher fires; always run the host harness's own matcher evaluator (`selects_tool(match_predicate(...), target)`) in the live discovery smoke test.
3. **Initial `VIBE_INTROSPECT_PY` guessed Vibe dataclass/Pydantic attribute names (`agent_type` on `PluginAgentDefinition`, `event`/`blocking` on `RuntimeHookDefinition`) before inspecting live models.**
   - **Prevention:** Inspect `dataclasses.fields(...)` / `Model.model_fields` on the pinned installed CLI package before authoring introspection snippets, and run the live smoke script locally before committing.
4. **Added `process.argv` heuristic (`/\bvibe\b/`) in `detectHarness()` despite Vibe injecting `VIBE_SESSION=1`, causing false positives inside `*vibe*` worktrees.**
   - **Prevention:** Never add `process.argv`/`process.title` heuristics for a harness that injects a dedicated subprocess env marker (`OPENCODE`, `VIBE_SESSION`); add a clean-env `detectHarness() === "unknown"` test in the harness's own test file.
5. **Promoted `vibe/INSTRUCTIONS.md` to `<target>/INSTRUCTIONS.md`, used `/reload` instead of `/reload-plugins`, omitted `--target` in staleness notices, and let `ask`→`deny` forward Claude's "asking you" text verbatim.**
   - **Prevention:** Keep relative paths identical between repo checkout and materialized installs; verify CLI slash commands against the installed CLI's built-in docs; always assert the actual user-visible deny message on downgraded `ask` hooks.
6. **Ran `${source_root}/scripts/install-vibe-adapter.ts` from `.soleur-vibe-source.json`, used `existsSync`+`readFileSync` in `validateInstallTarget`, and interpolated raw `input.issues` into `resolveExit().reason`.**
   - **Prevention:** Never execute scripts from a data-carried provenance path (execute the already-installed script reading the source strictly as data); use `openSync(..., O_NOFOLLOW)` helpers uniformly; keep CI stderr status lines strictly numeric/trusted while routing all repo-derived strings through `writeUntrusted()`.

## Prevention Checklist

- When adding a new harness hook registry, test live tool-name matching using the harness's own matcher function (not just manifest parsing).
- When widening `detectHarness()`, scrub the new harness env var in all sibling harness test suites (`codex-*`, `devin-*`, `antigravity-*`, `operator-script.test.sh`) and register new disposition TSVs in `scripts/lib/test-affected-paths.sh`.
