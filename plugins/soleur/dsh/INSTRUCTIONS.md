# Soleur on DSH — Developer Preview Compatibility Instructions

> **Developer Preview & Safety Notice:** This local adapter is compatible with DeepSeek Harness (`@deepseek-ai/dsh`, MIT; tested on `0.3.0-rc.5`). Upstream `deepseek-ai/deepseek-harness` (`SAFETY.md`) is an experimental, unaudited developer preview where breaking API changes are expected. Soleur's DSH adapter is local-only (CLI/web) and licensed under BSL 1.1 (`LICENSE`), distinct from upstream's MIT license.
>
> **Privacy & Session-Log Egress Notice:** DeepSeek Harness ships with `"Upload session log when using the official model API"` enabled by default (`@deepseek-ai/dsh-session-log-deepseek`), plus OpenTelemetry telemetry (`@deepseek-ai/dsh-session-telemetry-otel`) and auxiliary background tasks (titles, Timeline, Auto review) that may send repository/session context to DeepSeek endpoints even when using third-party or local models. DeepSeek is an independent third-party local tool you choose and operate, not a Soleur/Jikigai processor or sub-processor. Review and disable those settings in DSH before running on proprietary, EU/regulated, or confidential repositories.
>
> **Trademark & Independence Notice:** DeepSeek Harness is a registered trademark of DeepSeek. Soleur is an independent project and is not affiliated with or endorsed by DeepSeek.

## Skills

Soleur mounts its canonical `plugins/soleur/skills/` directory directly via `ctx.skills.registerProvider` in `plugins/soleur/dsh/cordis-host.ts` (`provider: "soleur-skills"`, zero duplicated skill files, strict `skills/<name>/SKILL.md` path containment; measured 114 Soleur skills discovered cleanly in `knowledge-base/project/specs/archive/20261227-153011-feat-dsh-harness/measurements.md` Anchor 10).

- **Model tool invocation:** Use the built-in **`skill`** tool with the bare kebab-case name (`plan`, `one-shot`, `brainstorm`, `work`, `review`, `ship`). Canonical Soleur prose writes `soleur:<name>`; strip the `soleur:` prefix when calling the `skill` tool.
- **Human entry commands:** Use `/go`, `/sync`, `/help`, and `/soleur-plan`.
- **Resolving the `/plan` collision:** DSH ships a built-in `/plan` slash command (`@deepseek-ai/dsh-plan-mode`). To run Soleur's planning skill from the prompt bar, type **`/soleur-plan <feature>`** or **`/go plan <feature>`** (from inside a model turn, call `skill("plan")`). If you typed `/plan` accidentally and entered DSH's built-in plan mode, call `exit_plan_mode` (or switch the session mode back) and invoke `/soleur-plan <feature>`.
- **`/version` omitted:** Soleur's `/version` command is Claude-Code-only and performs outbound GitHub checks; it is intentionally omitted on DSH so Soleur scripts make zero outbound network fetches.

## Agents

All 70 canonical Soleur domain agents register dynamically from `plugins/soleur/.claude-plugin/agents.manifest.json` as DSH `agent_preset`s under their canonical IDs (`soleur:engineering:cto`, `soleur:legal:clo`, `soleur:engineering:review:security-sentinel`, etc.) with Claude `model:` aliases stripped so children inherit the active session model (measured Anchor 5).

- Spawn subagents via the **`subagent`** tool passing `agent_preset: "soleur:<domain>:<name>"` and a complete prompt naming the canonical agent file and this `dsh/INSTRUCTIONS.md`.
- Coordinate active children via **`send_message`**, **`wait_agent`**, and **`list_agents`**.
- **Review-seat isolation:** Review presets (`soleur:engineering:review:*` and `soleur:engineering:research:git-history-analyzer`) are enforced fail-closed in `tools/pre-execute` and `ctx.tools.guard`: a closed read-only tool allowlist denies `write`, `edit`, `apply_patch`, `subagent`, `subagent_fork`, `workflow`, `web_fetch`, and `web_search`; shell calls are guarded by `review-seat-guard.sh`; and linked-worktree writable root grants are refused (and revoked if a session switches to a review preset). Note: DSH's `sandboxPolicy` is a host-level singleton, so DSH does not enforce a per-preset OS `read-only` sandbox on arbitrary non-git shell writes — treat DSH review seats as tool-guard isolated, not OS-sandboxed.

## Paths and Environment Variables

DSH strips ambient `DSH_*` variables before every `bash` tool call and injects trusted per-call variables via `ctx.shellEnv` (`DSH_HOME`, `DSH_INSTALL_DIR`, `DSH_NODE_EXECUTABLE`, `DSH_PROFILE`, `DSH_PROFILE_DIR`, `DSH_SESSION_ID`, `DSH_SHELL=1`; measured Anchor 3). The Soleur DSH plugin additionally registers:

- `DSH_SOLEUR_RUNTIME=1` — active Soleur DSH runtime marker
- `DSH_SOLEUR_PLUGIN_ROOT` — verified absolute path to `plugins/soleur` (anchored on `.claude-plugin/plugin.json` `"name": "soleur"`, never a checkout-relative path)

When canonical Soleur prose runs `bash "${CLAUDE_PLUGIN_ROOT}/<path>"`, substitute `${DSH_SOLEUR_PLUGIN_ROOT}` (or the resolved plugin root path) if `CLAUDE_PLUGIN_ROOT` is unset. Never fall back to a repo-relative `plugins/soleur/...` path in a customer repository.

## Tools

Canonical Soleur prose names Claude Code tools. Every tool referenced across Soleur's agent-read corpus has a DSH translation below (`test/harness-tool-map.test.ts`; measured against `@deepseek-ai/dsh@0.3.0-rc.5` Anchor 4).

| Soleur instruction | DSH execution |
| --- | --- |
| Read / Glob / Grep | `read`, `glob`, `grep` (and `read_image` for image files) |
| Write / Edit / MultiEdit | `write` for new files, `edit` for targeted edits, `apply_patch` for multi-file patches |
| Bash / Shell / PowerShell | `bash` (`command`, `description`, `workdir`, `timeoutMs`, `run_in_background`). Never use `cd` when `workdir` can be passed explicitly |
| Skill `soleur:<name>` | `skill` tool with the bare kebab-case name (`plan`, `one-shot`, `work`). For human slash commands use `/go`, `/sync`, `/help`, `/soleur-plan` |
| Task / Agent / spawn_subagent | `subagent` tool with canonical `agent_preset` (`soleur:<domain>:<name>`), or `subagent_fork` when forking context |
| AskUserQuestion | `ask_user_question` (interactive blocking question prompt) |
| TodoWrite | `todo_write` (and `get_goal` / `create_goal` / `update_goal` for goal tracking) |
| Monitor / AwaitShell / TaskOutput | `bash` with `run_in_background: true` + `job_output` / `job_list` / `job_kill`, or a background `subagent` watched via `wait_agent`. Run bounded `gh` poll loops with deadline and probe-error exits |
| WebSearch / WebFetch | `web_search`, `web_fetch` |
| SendMessage / ListAgents | `send_message`, `list_agents` (plus `wait_agent` for completion waits) |
| TaskCreate / TaskGet / TaskList / TaskUpdate | `team_task_create`, `team_task_get`, `team_task_list`, `team_task_update` |
| TaskStop | `job_kill` for background shell jobs; no dedicated subagent stop tool in headless default toolset — report the unsupported gate if an active subagent cannot be stopped |
| EnterPlanMode / ExitPlanMode | `exit_plan_mode` (DSH built-in plan mode via `/plan`; use `/soleur-plan` or `skill("plan")` for Soleur planning) |
| ListMcpResourcesTool / ReadMcpResourceTool / WaitForMcpServers | Use DSH's `@deepseek-ai/dsh-mcp-resources` tools when MCP servers are configured; otherwise report the unsupported gate |
| ToolSearch | No equivalent; DSH advertises registered tools directly in the active tool catalog |
| NotebookEdit | No equivalent; edit `.ipynb` JSON with `edit` or `apply_patch` |
| Workflow / Workflow scripts | Translate workflow orchestration into `subagent` / `wait_agent` calls or DSH's `workflow` tool; do not execute Claude `.workflow.js` tool calls as shell JavaScript |
| Artifact / SendUserFile / ReportFindings / SubagentHandback / EndConversation / SendFeedback / ShareOnboardingGuide | No dedicated tool equivalent; write files with `write`, report results in assistant output, or use `/feedback` for DSH feedback |
| EnterWorktree / ExitWorktree | Use `bash` with `plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh`; the Soleur DSH plugin registers validated linked-worktree git common dirs via `ctx.sandboxPolicy.registerWritableRoot` |
| LSP | No built-in LSP tool; use `grep`, `glob`, and `bash` typecheck/lint commands |
| RemoteTrigger / PushNotification / ScheduleWakeup / CronCreate / CronDelete / CronList | No equivalent in DSH headless default profile (use DSH's `tool-schedule` when loaded in web/tui, otherwise report the unsupported gate rather than simulating a schedule) |

## Hooks, Guards, and Limitations

`.claude/hooks/dsh-dispositions.tsv` records the exact disposition of every registration in `plugins/soleur/hooks/hooks.json` plus `.claude/hooks/session-rules-loader.sh` (ADR-223, ADR-357).

- **Fail-closed Bash & Review Guards:** `plugins/soleur/dsh/cordis-host.ts` intercepts `bash` calls in `tools/pre-execute` and backstops them with monotonic `ctx.tools.guard(...)`, delegating to `plugins/soleur/dsh/plugin.ts`. Canonical `hooks/hooks.json` and `.claude-plugin/agents.manifest.json` are read with `O_NOFOLLOW | O_NONBLOCK`; missing/malformed manifests, unclassified presets, or Cordis hook exceptions fail closed (`deny`). Review seats run all guards with `deny > ask > allow` aggregation. Under `approvalPolicy: "never"` (or unknown policy), any `ask` verdict degrades to `deny` (`APPROVAL_POLICY_NEVER_DENIED`).
- **Rule Injection (`AGENTS.rules.md`):** Registered as a stateless `ctx.systemPrompt.section` (`interpolate: false`) so Soleur Hard Rules persist across `/compact` automatically. In non-Soleur repositories without `AGENTS.rules.md`, this is a silent no-op; symlinked `AGENTS.rules.md` files are refused.
- **Linked Git Worktrees:** Under `workspace-write`, DSH initially blocks git commits in linked worktrees (`exit 128: gitfile does not point to a valid repository`). For non-review sessions, `dsh/plugin.ts` validates bidirectional `<session>/.git` <-> `<worktreeGitDir>/gitdir` linkage (`O_NOFOLLOW`) before calling `ctx.sandboxPolicy.registerWritableRoot(session, gitCommonDir)`. Review presets and cross-repo `.git` redirects are always denied (`SOLEUR_DSH_WORKTREE_GRANT_DENIED`).
- **Absent `operator-stage-approval.sh` (Exit 75):** DSH cannot rewrite a shell command and prompt for approval in one atomic decision (ADR-264). `plugins/soleur/scripts/lib/operator-script.sh` recognizes `DSH_SOLEUR_RUNTIME`, `SOLEUR_DSH_RUNTIME`, `DSH_SESSION_ID`, and `DSH_SHELL` in `soleur_op_in_agent_harness()`, so staged `--apply` scripts exit **75** (`SOLEUR_BOOTSTRAP_APPROVAL_REQUIRED`) rather than accepting a pty typed `yes`.
- **Advisory Completion Markers (`Stop`):** DSH's `agent/turn-stopping` is a void observer (`measurements.md` Anchor 7). `<promise>DONE</promise>` is advisory; rely on structural verification gates.

## Local Installation & Verification

- **Without `pnpm` (`--patch`, active today for local checkouts):** `dsh --profile web --patch <repo>/plugins/soleur/dsh/cordis.patch.yml` (or `--profile headless`).
- **Local workspace bundle (`packages/dsh-plugin/`):** `dsh --profile web --patch <repo>/packages/dsh-plugin/cordis.patch.yml`.
- **npm & DSH plugin-market install (gated on `@deepseek-ai/dsh >= 1.0.0`):** Once upstream `@deepseek-ai/dsh` reaches stable `>= 1.0.0` and `@soleur/dsh` is published via OIDC (`ADR-357`, `ADR-310`), install via `dsh plugin --profile web add @soleur/dsh` (requires `pnpm` on `PATH`) or subscribe to the zero-redirect Format 1 market index at `https://soleur.ai/dsh/index.json`.
- **Offline verification & local tarball staging:** `bun plugins/soleur/scripts/dsh-check.ts` (prints `dsh-adapter: ok` on exit 0; zero outbound network calls), `node plugins/soleur/scripts/dsh-release-gate.ts --check-version 0.4.0-rc.1`, and `node plugins/soleur/scripts/sync-dsh-package.ts --clean` to clean locally staged `packages/dsh-plugin/dist/`.
