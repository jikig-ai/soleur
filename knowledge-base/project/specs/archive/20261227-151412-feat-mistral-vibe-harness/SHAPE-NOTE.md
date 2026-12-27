# Mistral Vibe Adapter — Shape Note (ADR-274 Support Bar)

This shape note records the four-point ADR-274 support bar measurements for the native Mistral Vibe (`v3.2.9+`, Agent Plugins 1.0) CLI harness adapter (`ADR-357`, PR `#14815`, issue `#14819`).

> **No public claim disclaimer (ADR-274 / ADR-291 / `#14491` D10):** No public page (`README.md`, `plugins/soleur/docs/`, `docs/legal/`, or `knowledge-base/product/roadmap.md`) claims Mistral Vibe support in PR 1. Public install docs and capability-gap disclosure are tracked separately in `#14821` (blocked by `#14819`) and require live operator-keyed LLM capture plus CLO sign-off on copy. Zero Jikigai-billed Mistral keys or Jikigai-run Mistral sessions were used anywhere in this verification (`#14491` D10).

## 7.1.1 — `/soleur:go` classifies the session as `vibe` (not `unknown`)

Measured against live `mistral-vibe==3.2.9` (`vibe/core/utils/shell.py`: `VIBE_SESSION_ENV = {"VIBE_SESSION": "1"}`) and `plugins/soleur/lib/harness.ts`:

```json
{
  "detectHarness({ VIBE_SESSION: '1' })": "vibe",
  "detectHarness({ VIBE_HOME: '/home/user/.vibe' })": "unknown",
  "formatSkillInvocation('soleur:one-shot', 'fix auth')": "/soleur:one-shot fix auth",
  "invokeSkill('one-shot', 'fix auth')": {
    "harness": "vibe",
    "tool": "skill",
    "command": "soleur:one-shot",
    "args": "fix auth"
  },
  "emit-decision.sh (VIBE_SESSION=1)": {
    "event": "route_decision",
    "label": "brainstorm",
    "harness": "vibe"
  }
}
```

**Conclusion:** Classification succeeds on Vibe's runtime-injected `VIBE_SESSION=1` marker (never on the shell-profile config path `VIBE_HOME`), preserves `CLAUDECODE > OPENCODE > VIBE_SESSION > config-path` precedence, and emits Vibe-specific invocation forms (`skill` tool / `/soleur:<skill>` slash commands) instead of the `unknown` fallback.

## 7.1.2 — One pipeline skill completes its gates end to end

**Keyless / substituted evidence (disclosed per ADR-291 / `#14491` D10):**
- Materialized a complete self-contained Agent Plugins 1.0 bundle via `bun plugins/soleur/scripts/install-vibe-adapter.ts --target <scratch>/.vibe/plugins/soleur` (zero symlinks; Vibe-native `skills/{go,help,sync}/SKILL.md` shims with `user-invocable: true`; canonical files untouched; `.claude-plugin/plugin.json` coexisting cleanly with root `plugin.json`).
- Ran live `mistral-vibe==3.2.9` `NativePluginResolver(user_roots=(...,)).resolve()` via `bun plugins/soleur/scripts/harness-discovery-smoke.ts --harness vibe --pin 3.2.9`:
  - `harness-discovery[vibe]: exit=0 reason=ok (mode=single)`
  - `plugins`: `["soleur"]`
  - `skills`: **114/114** registered under `soleur:<skill>` (including `soleur:go`, `soleur:help`, `soleur:sync`, `soleur:brainstorm`, `soleur:plan`, `soleur:work`, `soleur:review`, `soleur:compound`, `soleur:ship`, `soleur:one-shot`, `soleur:postmerge`)
  - `issues`: `[]` (zero manifest/schema/format issues)
- Verified `vibe-hook-bridge.sh session-start` emits valid Vibe snake_case `{"hook_specific_output":{"additional_context":"..."}}` injecting `AGENTS.rules.md` + bare-root CWD guard + resolved plugin root hint, and emits `.soleur-vibe-source.json` staleness notices on `system_message`.

**What this does not demonstrate yet:** A live model-driven `vibe -p` session executing a full `/soleur:go` → `plan` → `work` → `review` → `ship` run against a Mistral API endpoint. Because `#14491` D10 prohibits Jikigai-billed Mistral runs (including dev/CI) and no operator personal Mistral API key was loaded on this host, live LLM-turn reproduction is deferred to an operator-keyed session before flipping `ADR-357` from `adopting` to `accepted` and before unblocking `#14821` (mirroring OpenCode PR `#10571` → `#10745`).

## 7.1.3 — One agent spawn runs, or is refused in words (never silently absent)

**Keyless / substituted evidence (disclosed per ADR-291 / `#14491` D10):**
- `spawnAgent("soleur:engineering:cto", "Audit the architecture")` under `VIBE_SESSION=1`:

```json
{
  "harness": "vibe",
  "tool": "task",
  "agent": "soleur:engineering-cto",
  "prompt": "Apply the Mistral Vibe compatibility instructions at .../plugins/soleur/vibe/INSTRUCTIONS.md.\n\nAudit the architecture"
}
```

- Live `mistral-vibe==3.2.9` `NativePluginResolver` validated and registered **70/70** generated subagent TOMLs under `ai.mistral.vibe/agents/*.toml` as `agent_type="subagent"` with `disabled_tools = ["task"]` (depth-1 constraint), omitted `active_model` (session-model inheritance), compacted descriptions `<= 300` chars, and `0` validation issues.
- **What this does not demonstrate yet:** A live wire-level `task` tool call in an API-backed `vibe` session (tracked alongside §7.1.2 for operator-keyed reproduction before `ADR-357` flips to `accepted`).

## 7.1.4 — Both guards fire (credential and destructive-command)

Measured via `plugins/soleur/vibe/vibe-hook-bridge.sh pre-tool` with Vibe's live `pre_tool` JSON envelope (`{"tool_name":"file_system.bash","tool_input":{"command":"..."},"cwd":"..."}`) and registered in `plugins/soleur/vibe/ai.mistral.vibe/hooks.toml` (`strict = true`, `match = "re:bash|file_system\\.bash"`, verified live in `NativePluginResolver` + `vibe.app_server._hook_matcher.selects_tool(..., "file_system.bash") == True`):

- **Browser-snapshot credential guard (`browser-snapshot-credential-guard.sh`):** `agent-browser snapshot` on a credential-bearing surface → returns `{"decision":"deny","reason":"..."}` (exit 0) and blocks execution.
- **Destructive-command guard (`destructive-command-guard.sh`):** `terraform destroy` / `git push --force origin main` → returns `{"decision":"deny","reason":"..."}` (exit 0). Because Vibe's `pre_tool` protocol is 2-state (`continue` vs `deny`, no `ask` state), `ask` verdicts fail closed to `deny` with an explicit Vibe no-prompt explanation (recorded as `downgraded` in `.claude/hooks/vibe-dispositions.tsv`).
- **Fail-closed contract:** Malformed JSON stdin, missing `jq`, missing/relative `cwd`, unrecognized/empty `permissionDecision` on non-empty stdout, or non-zero guard crashes return `{"decision":"deny","reason":"..."}` rather than allowing execution.
- **Disclosed non-equivalents (`.claude/hooks/vibe-dispositions.tsv`):** `review-seat-guard.sh` (`absent-with-reason`, Vibe `pre_tool` stdin omits `agent_name`), `operator-stage-approval.sh` (`absent-with-reason`, 2-state protocol has no `ask` + command rewrite), `stop-hook.sh` / `unkept-promise-hook.sh` (`absent-with-reason`, `session_end` is non-blocking so `<promise>DONE</promise>` is advisory).

## 7.1.5 — Evidence index

- Runtime probe & schema measurements: `knowledge-base/project/specs/feat-mistral-vibe-harness/measurements.md`
- Guard disposition ledger (ADR-223): `.claude/hooks/vibe-dispositions.tsv`
- Keyless live discovery smoke: `bun plugins/soleur/scripts/harness-discovery-smoke.ts --harness vibe --pin 3.2.9` → `exit=0 reason=ok (mode=single)` (114 skills, 70 agents, 2 hooks, 0 issues)
- Automated test suites:
  - `plugins/soleur/test/vibe-adapter-drift.test.ts` + `plugins/soleur/test/vibe-hooks.test.ts` (14 pass, 924 assertions)
  - `plugins/soleur/test/vibe-harness.test.ts` (14 pass)
  - `plugins/soleur/test/harness.test.ts`, `harness-tool-map.test.ts`, `workflow-fidelity.test.ts`, `agent-liveness.test.ts`, `pr-merge-poll.test.ts`, `harness-parity-tree.test.ts`, `harness-discovery-smoke.test.ts` (all green)
  - `plugins/soleur/test/seat-liveness.test.sh` (76/76 pass)

**Date:** 2026-12-27
