# Live DSH Runtime Measurements (Slice 0 — AP-021)

- **Measured target:** `@deepseek-ai/dsh@0.3.0-rc.5` (`deepseek-ai/deepseek-harness`, MIT)
- **Runtime:** `Node.js v26.15.1` (`linux`), isolated temporary `DSH_HOME` (`mktemp -d`)
- **Date:** `2026-12-27`
- **Hard Go/No-Go verdict:** **GO** — external Cordis bundles/plugins load natively via `dsh --patch` (`.ts` and `.mjs` both execute with `import.meta.dirname`), and both `tools/pre-execute` (`{ kind: "deny" | "ask" }`) and monotonic post-approval `ctx.tools.guard(fn)` (`{ reason }`) deterministically block tool execution (`isError: true`).

## Anchor Summary

| # | Anchor | Observed Result on `@deepseek-ai/dsh@0.3.0-rc.5` | Design Binding |
|---|---|---|---|
| 1 | Node.js `.ts` vs `.js` loader & Cordis export shape | `dsh headless --patch` loads raw `.ts` directly under Node v26 type-stripping (`erasableSyntaxOnly`) and `.mjs` directly. Cordis plugins export named `export const name`, `export const inject = { <svc>: { required: true \| false } }`, `export async function apply(ctx)` (or `default` class/plugin). Note: Cordis v4 `inject` object uses `{ <serviceName>: { required: boolean } }`, NOT `{ required: [...], optional: [...] }`. Accessing any undeclared `ctx.<svc>` throws `Error: cannot get property "<svc>" without inject`. | `plugins/soleur/dsh/cordis-host.ts` exports `name`, Cordis v4 `inject` map, and `apply(ctx)` using `erasableSyntaxOnly` Node ESM; `packages/dsh-plugin/` points `dsh.bundle.patch` at `cordis.patch.yml`. |
| 2 | `dsh plugin add`/`remove` vs `--patch` & `import.meta.dirname` | `dsh plugin --profile <name> ...` spawns `pnpm` (`EXIT_127: spawn pnpm ENOENT` when `pnpm` is absent from `PATH`). `dsh --profile <name> --patch <path>` (and bundle manifest `dsh: { manifestVersion: 1, bundle: { patch: "./cordis.patch.yml" } }` in `package.json`) resolves paths without `pnpm`. `import.meta.dirname` resolves to the real directory of the loaded plugin module. | Document both `dsh --patch` (zero `pnpm` dependency) and `dsh plugin --profile <name> add <path>` (requires `pnpm`). Resolve `PLUGIN_ROOT` from `import.meta.dirname` verified by `.claude-plugin/plugin.json` (`"name": "soleur"`), anchored at `/` if unresolved. |
| 3 | Child-shell env propagation (`ctx.shellEnv`) | DSH strips ambient `DSH_*` and injects trusted built-in variables into every `bash` tool call: `DSH_HOME`, `DSH_INSTALL_DIR`, `DSH_NODE_EXECUTABLE`, `DSH_PROFILE`, `DSH_PROFILE_DIR`, `DSH_SESSION_ID`, `DSH_SHELL=1`. `ctx.shellEnv.register(...)` **strictly rejects** non-`DSH_` prefixes (`SOLEUR_DSH_RUNTIME` threw `ShellEnvError`), and accepts `DSH_*` keys: registering `DSH_SOLEUR_RUNTIME=1` and `DSH_SOLEUR_PLUGIN_ROOT=<root>` propagated both verbatim into child `bash` `env` output. | Register `DSH_SOLEUR_RUNTIME=1` and `DSH_SOLEUR_PLUGIN_ROOT` via `ctx.shellEnv.register`. `detectHarness()` and `operator-script.sh` recognize `DSH_SOLEUR_RUNTIME`, `DSH_SESSION_ID`, `DSH_SHELL`, and `SOLEUR_DSH_RUNTIME` (manual override), never `DSH_HOME` alone. |
| 4 | `tools/pre-execute`, `ctx.tools.guard`, wire tool names & `workdir` | `ctx.tools.getAll()` exposes 29 built-in tools: `bash`, `read`, `write`, `edit`, `apply_patch`, `read_image`, `glob`, `grep`, `skill`, `subagent`, `subagent_fork`, `send_message`, `wait_agent`, `list_agents`, `todo_write`, `web_search`, `web_fetch`, `job_output`, `job_list`, `job_kill`, `exit_plan_mode`, `get_goal`, `create_goal`, `update_goal`, `workflow`, `team_task_{create,list,get,update}`. `tools/pre-execute` receives `exec` with `{ name: "bash", arguments: { description, command, workdir }, agent? }`. Returning `{ kind: "deny", reason }` fails the call (`results[0].result.isError === true`, `"Error: SOLEUR_PRE_DENY"`). Monotonic post-approval guard API is `ctx.tools.guard(fn)` (NOT `addGuard`), returning `{ reason }` -> `isError: true`, `"Error: SOLEUR_ADD_GUARD_DENY"`. | Intercept `bash` (and shell variants) in `tools/pre-execute` AND backstop with `ctx.tools.guard`; normalize wire tool name to `"Bash"` in canonical bash guard stdin JSON, pass `arguments` whole (`AP-020`), correlate `arguments.workdir`. |
| 5 | `agent_preset` IDs, built-ins & `allowedAgentPresets` | `ctx.agentPresets.register({ id, name, plugins })` accepts **both** colon-delimited (`"soleur:engineering:cto"`) and kebab-case (`"soleur-engineering-cto"`) IDs with zero errors. Built-in presets in `dsh --profile web --dump-default-config`: `standard` (order 1), `chat` (order 2), `ptc` (order 3), `minimal` (order 4), `cordis` (order 5); `headless` registers `0` presets (`presetForSession(sess) === null`, `composedPreset(agent.ctx) === undefined`). `dsh-tool-subagent` (`PresetSelectionConfig`) gates model preset selection on non-empty `allowedAgentPresets`. | Classify built-in DSH presets (`standard`, `chat`, `ptc`, `minimal`, `cordis`) plus `null`/`undefined` (headless main session) in `DSH_BUILT_IN_CLASSIFICATIONS` as non-review main agents; register all 70 Soleur presets using canonical `soleur:<domain>:<name>` IDs; fail closed (`UNCLASSIFIED_AGENT`) on unknown preset IDs. |
| 6 | `@deepseek-ai/dsh-user-approval` live `approvalPolicy` | `ctx.approval.overrideOf(session)` returns live session override (`"ask"` \| `"never"` \| `undefined`); `ctx.approval.setPolicy(agent, "never" \| "ask")` updates it mid-session (observed `"ask"` -> `"never"` -> `"ask"`). Deployment default is on `ctx.approval.config?.policy` (`"ask"`). `tools/pre-execute` `{ kind: "ask", reason }` routes to `ctx.approval.request(...)`, which requires an active agent/turn and fails closed when no interactive answerer exists or under `"never"`. | Read live `ctx.approval.overrideOf(session) ?? ctx.approval.config?.policy` on every call; degrade any guard `ask` verdict to `{ kind: "deny", code: "APPROVAL_POLICY_NEVER_DENIED" }` whenever policy is `"never"` or unknown/missing. |
| 7 | `agent/turn-stopping` lifecycle semantics | `agent/turn-stopping` (`@mode serial`, signature `(payload: { agent, turn, signal }) => Promise<void> \| void`) is a void observer — it does not return a `{ block }` decision; extending a turn requires mutating `agent.inbox` (steering), which risks re-entry loops without a DSH-native single-block cap. | Mark Claude `Stop` hooks (`hooks/stop-hook.sh` and `hooks/unkept-promise-hook.sh`) as `absent-with-reason` in `.claude/hooks/dsh-dispositions.tsv` rather than risking infinite inbox steering loops. |
| 8 | `ctx.systemPrompt` stateless sections & compaction persistence | `ctx.systemPrompt.section({ name, order, interpolate: false, text: (context) => ... })` registers a stateless prompt section evaluated on every `assemble()` (and re-admitted across compaction automatically by `dsh-system-prompt`). Per-agent variables such as `model` live on `agent.ctx`. | Register Soleur's `AGENTS.rules.md` + DSH instructions via `ctx.systemPrompt.section({ name: "soleur:rules", interpolate: false, text })` so Hard Rules persist across `/compact` without needing a separate compaction hook. |
| 9 | Linked git worktree writes under `workspace-write` | Live reproduction on a temp linked worktree (`git worktree add`): BEFORE `registerWritableRoot`, `git commit` inside `bash` failed with `exit code: 128` (`fatal: gitfile does not point to a valid repository: /tmp/.../wt-linked/.git`). AFTER `ctx.sandboxPolicy.registerWritableRoot(session, gitCommonDir)`, `ctx.sandboxPolicy.resolve({ session }).additionalWritableRoots` included `gitCommonDir` and the identical `git commit` succeeded (`[feat-probe ...] probe2`). | On session creation/activation for non-review agents, call `resolveValidatedGitCommonDir(sessionDir, agentClass)` (bidirectional `gitdir:`/`commondir` validation + `O_NOFOLLOW`) and register `gitCommonDir` via `ctx.sandboxPolicy.registerWritableRoot(session, gitCommonDir)`. |
| 10 | Canonical skills mount, `/plan` collision, `ctx.commands` & session-log privacy config | Inserting a dedicated `@deepseek-ai/dsh-skill-filesystem` entry (`providerName: "soleur-skills"`, `includeDefaultRoots: false`, `customSkillDirs: ["<repo>/plugins/soleur/skills"]`) discovered `121` skills (`114` Soleur + `7` DSH built-ins). `plan` loaded with `{ modelInvocable: true, userInvocable: true }`; `go` loaded with `{ modelInvocable: true, userInvocable: false }`. `ctx.commands.list(agent)` showed built-ins `compact`, `feedback`, `goal`, `permission`, `plan` plus registered `soleur-plan`. `ctx.commands.execute(agent, "/soleur-plan add auth flow", ...)` passed `rawInput: " add auth flow"` (note leading space — must `.trim()`). `ctx.sessionLogDeepSeek` is present, but its `config.enabled` is private (not readable on the service instance). | Register canonical `plugins/soleur/skills/` via `ctx.skills.registerProvider` in `cordis-host.ts` (avoiding profile-relative `baseUrl` drift in YAML patches, with strict `skills/<name>/SKILL.md` path containment). Register `/go`, `/sync`, `/help`, `/soleur-plan` overlays via `ctx.commands.register` (trimming `rawInput`; omitting `/version`). Emit a one-time per-profile stderr privacy warning on first plugin load unconditionally (since `sessionLogDeepSeek.config.enabled` is private). |

## Raw Evidence Excerpts

### Anchor 1 & 2 (`dsh headless --patch` with `.ts` and `dsh plugin list`)

```json
{
  "dshVersion": "0.3.0-rc.5",
  "nodeVersion": "v26.15.1",
  "platform": "linux",
  "tsLoadResult": {
    "ok": true,
    "data": { "loaded": true, "dirname": "/tmp/dsh-slice0-..." }
  },
  "pluginCliResult": "EXIT_127: Command failed with ENOENT: pnpm list"
}
```

### Anchor 3 (Child `bash` `env | grep ^DSH_`)

```text
DSH_HOME=/tmp/dsh-a3-.../h
DSH_INSTALL_DIR=.../node_modules/@deepseek-ai/dsh
DSH_NODE_EXECUTABLE=.../node
DSH_PROFILE_DIR=.../profiles/headless
DSH_PROFILE=headless
DSH_SESSION_ID=session-a3
DSH_SHELL=1
DSH_SOLEUR_PLUGIN_ROOT=/data/git-repositories/jikig-ai/soleur/.worktrees/feat-dsh-harness/plugins/soleur
DSH_SOLEUR_RUNTIME=1
```

### Anchor 4 (`tools/pre-execute` & `ctx.tools.guard`)

```json
{
  "capturedExecSample": {
    "name": "bash",
    "argType": "object",
    "argKeys": ["description", "command", "workdir"],
    "workdir": "/tmp/dsh-slice0-.../wt-linked"
  },
  "preExecuteDeny": { "isError": true, "text": "Error: SOLEUR_PRE_DENY" },
  "addGuardDeny": { "isError": true, "text": "Error: SOLEUR_ADD_GUARD_DENY" }
}
```

### Anchor 9 (Linked Git Worktree Before vs After `registerWritableRoot`)

```json
{
  "commitBefore": {
    "text": "[stderr]\nfatal: gitfile does not point to a valid repository: /tmp/dsh-slice0-.../wt-linked/.git\n[exit code: 128]"
  },
  "commitAfter": {
    "text": "[feat-probe 45c989f] probe2\n 1 file changed, 1 insertion(+)\n create mode 100644 probe2.txt\n"
  }
}
```
