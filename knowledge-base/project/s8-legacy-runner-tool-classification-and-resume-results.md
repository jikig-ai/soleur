---
title: "S8 Legacy-Runner Tool-Family Classification & Resume Persistence — Measured Results (#9850)"
status: complete
date: 2026-12-28
epic: 9842
issue: 9850
adr: ADR-355-tenant-sandboxed-executor-topology.md
---

# Stage-0 Spike S8 Results: Legacy-Runner Tool-Family Classification & Resume Persistence (`#9850`)

## Verdict: PASS (`6/6` Pre-Run Criteria, `$0.00` Incremental Spend)

All six deterministic, executable pre-run pass/fail criteria (`S8-1` through `S8-6`) locked in [ADR-355](../engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md) via CTO Rulings **T1–T4** (`2026-12-28`, commit `d13d5265e7`) **passed (`6/6`)** at **`$0.00`** incremental spend on `origin/main` (`467387cfd0`) with zero production runtime file mutations and zero legal-file edits (`ADR-355` stays `status: proposed`; `#9842`, `#9854`, and `#9851` remain OPEN).

**Headline architectural findings:**

1. **Tool-family classification (100% AST-verified across `55` SDK `tool(...)` definitions & `52` `TOOL_TIER_MAP` entries):**
   - **`in-executor` (`1` family, `2` tools):** ONLY `narrate-tool.ts` (`narrate`, `summarize`) is a pure 1-file leaf (`0` DB/secret/fs/network imports); its real DB write (`insertTurnSummary`) and WS emit already execute on the control plane in `cc-dispatcher.ts:1417-1484` via `onToolUse`.
   - **`rpc-proxy` (`15` families, `46` active tools):** Every other active MCP tool family across both `cc-dispatcher.ts` and `agent-runner.ts` closes over privileged control-plane secrets/clients (`service_role`, `tenant_jwt`, `github_app`, `approval_grants`, `inngest`, `outbound_email`, `dsar_or_delete`) or the shared `~211 MiB` ONNX embedder + Art. 17 reap barrier (`kb-semantic-service.ts`). Four workspace-reading RPC families (`github_push_branch`, `edit_c4_diagram`, `kb_share_*`, `kb_semantic_search`) carry explicit Stage-1 shared-LUKS vs. Stage-3 remote-FS dispositions.
   - **`left-out` (`4` surfaces, `7` defined tools + `1` blocked sentinel + `4` external HTTP MCPs):** `plausible-tools.ts` (`3` tools closing over raw BYOK `PLAUSIBLE_API_KEY`, already in `CC_ROUTER_TIER3_DENYLIST` at `server/tool-tiers.ts:233-237`), `credential_vend` (`"blocked"` at `server/tool-tiers.ts:208`), the `4` external HTTP MCP servers in `plugins/soleur/.claude-plugin/plugin.json:21-38` (`context7`, `cloudflare`, `vercel`, `stripe`), and the `4` defined-but-unwired `conversations-tools.ts` siblings (`conversations_list`, `conversation_archive`, `conversation_unarchive`, `conversation_update_status` — spread into `agent-runner.ts:1934` `platformTools` while absent from `platformToolNames` and `TOOL_TIER_MAP`, flagged for Stage-3 dead-registration cleanup).
2. **Direct-grep `.service-role-allowlist` blind spot closed by the second-bundle gate (`S8-3`):**
   - `apps/web-platform/scripts/service-role-allowlist-gate.sh` (`59` allowlisted paths) only flags direct `createServiceClient|getServiceClient` references. Live AST closure proves `6` legacy/cc families (`crm`, `email-triage`, `inbox`, `auth-status`, `workspace-settings`, `conversations-lookup`) are **not** directly listed in `.service-role-allowlist` yet transitively reach `lib/supabase/service.ts` through `lib/supabase/tenant.ts`.
   - The quarantined `second-bundle-gate.ts` prototype enforces a closed runtime package allowlist, zero transitive edges into control-plane/secret prefixes or `.service-role-allowlist`, evasive-loader scanning, and fail-closed `unresolved.length === 0` (CTO T1 dissent), passing both positive controls and `8/8` negative mutation rows (`>= 6` floor).
3. **Resume & transcript persistence (`S8-4`, CTO T3):**
   - Control-plane `applyPrefillGuard` (`server/agent-prefill-guard.ts:235`) probes host-local `$HOME/.claude/projects`, which deterministically returns `[]` once Claude CLI writes transcripts inside a sandbox-local `$HOME` (proven by negative control).
   - **Stage-1 default (Option A):** Ephemeral per-session sandbox-local `$HOME` (warm multi-turn SDK `--resume` continuity preserved while sandbox lives; `#10455` shared-`$HOME` transcript leak eliminated structurally; zero new `ADR-338` erasure paths) + moving/scoping `applyPrefillGuard` inside the executor for warm turns + existing `#9538`/`#13389` DB history replay (`MAX_REPLAY_MESSAGES = 20`, `MAX_REPLAY_TOTAL_CHARS = 32_000` characters, Security P0-1 `_toolOrphanResetPending` latch retained on control plane) across crash/redeploy/node move. Persistent per-tenant `CLAUDE_CONFIG_DIR` (Option B) is deferred to empirical evaluation in **S10 (`#9865`)**.
4. **Complete in-process residual inventory (`S8-5`, engineering input to `#9851` CLO Art. 32 TOM):**
   - Live AST scan enumerated **`24`** remaining in-process `@anthropic-ai/claude-agent-sdk` / `@anthropic-ai/sdk` / host-process Claude CLI callers outside the Stage-1 `cc-dispatcher.ts` main turn (`agent-runner.ts:1`, `pdf-chapter-router.ts:36`, `agent-prefill-guard.ts:33`, `email-triage/summarize.ts:21`, `inngest/functions/agent-on-spawn-requested.ts:36`, and `19` Inngest functions importing `_cron-claude-eval-substrate.ts`).

---

## 1. Measured Scoreboard vs. Locked Pre-Run `ADR-355` Criteria (`S8-1`–`S8-6`)

Captured from live offline execution (`npx vitest run test/s8-legacy-runner-classification-spike/` — **5/5 test files, 25/25 tests passed in `7.70 s`**, plus standalone evaluator execution in **`5,435 ms`**, `schemaVersion: "s8.classification.v1"`, `$0.00` spend, zero network, zero root):

| Criterion | Locked `ADR-355` Gate (CTO T1–T4) | Verbatim Measured Result (`467387cfd0`) | Status |
|---|---|---|---|
| **S8-1** | 100% AST discovery of SDK `tool(...)` calls + `TOOL_TIER_MAP` + runner wiring + `plugin.json` HTTP MCPs; `0` unclassified/phantom/unmapped; explicit 4-tool `conversations-tools.ts` accounting | `discovered=55` tools, `tierMap=52` (`51` active + `credential_vend` blocked), `unclassified=0`, `phantom=0`, `unmappedTier=0`, `convUnwired=4`, `agentRunnerPluginMcpLine=1285`, `ccDispatcherEmptyPluginMcpLine=4568`, `pluginHttpMcpServers=4` | **PASS** |
| **S8-2** | `in-executor` families strictly pure (`0` privileged imports); every `rpc-proxy` family has verified privileged closure + Stage-1/Stage-3 remote-FS disposition; every `left-out` surface evidenced | `inExecutor=1` (`narrate`, `1` file, `0` privileged caps, `0` unresolved), `rpcProxy=15` (`100%` evidenced; `4` workspace-reading families carry Stage-1/Stage-3 FS disposition), `leftOut=4` (`plausible` `3/3` in `CC_ROUTER_TIER3_DENYLIST`, `credential_vend` blocked, `plugin.json` HTTP MCPs, `4` unwired `conversations` siblings) | **PASS** |
| **S8-3** | Transitive second-bundle gate extending `.service-role-allowlist` (`59` entries) with `unresolved.length === 0`; compliant positive control passes; `>= 6` negative mutation rows fail closed | `positiveOk=true` (`executor-remote-query-contract.ts` + `narrate-tool.ts` `0` violations), `unresolved=0`, **`8/8`** negative mutation rows caught (`>= 6` floor) + `7/7` real production tool-family negative controls rejected | **PASS** |
| **S8-4** | Executable resume & transcript persistence simulation across both `cc-dispatcher` (`caller-rebuild`, `#9538` `onStaleResume`, P0-1 `_toolOrphanResetPending`) and legacy `agent-runner` (`passthrough` + `.catch()` replay) | `allPassed=true` (`6/6` scenarios + negative host-`$HOME` control proving break), `crossTenantLeakCount=0`, `wedgedLoopCount=0`, `prefill400Count=0`, `legacyWastedSpawnsOnRestart=1` (documented for Stage 3), `20` msg / `32,000` char cap verified | **PASS** |
| **S8-5** | AST-verified `file:line` inventory of every remaining in-process SDK/CLI caller outside Stage-1 `cc-dispatcher` main turn; strict `#9851` CLO handoff (`0` legal-file edits) | **`24`** in-process residuals discovered (`agent-runner.ts:1`, `pdf-chapter-router.ts:36`, `agent-prefill-guard.ts:33`, `email-triage/summarize.ts:21`, `agent-on-spawn-requested.ts:36`, `19` Inngest `_cron-claude-eval-substrate.ts` functions), `legalMutated=0` | **PASS** |
| **S8-6** | `0` production runtime mutations (`real-sdk-files.ts` data-only rows disclosed); Scan 1 + Scan 2 + mutation matrix pass; offline suite `< 10 s` at `$0.00`; `ADR-355` stays `status: proposed` | `quarantine=true` (`6/6` Scan 1/2 + 5-row mutation matrix), Vitest `7.70 s` (`< 10 s`), standalone evaluator `5,435 ms`, `prodMutated=0`, `legalMutated=0`, `ADR-355` `status: proposed` | **PASS** |

---

## 2. Exhaustive MCP Tool-Family Classification Table (Legacy `agent-runner.ts` + `cc-dispatcher.ts`)

Every file path is relative to `apps/web-platform/` (except `plugins/soleur/.claude-plugin/plugin.json`). Transitive runtime file counts and capability sets are computed by live TypeScript AST runtime closure (`test/s8-legacy-runner-classification-spike/tool-inventory.ts`).

| # | Family | Surface | Classification | Direct `.service-role-allowlist` | Transitive Runtime Files | Verified Privileged Closures / Signals | Stage-1 vs. Stage-3 Remote-FS Disposition | Tools (`file:line`) |
|---|---|---|---|---|---:|---|---|---|
| 1 | `narrate` | `cc` | **`in-executor`** | No | 1 | None (`0` DB/secret/fs/net imports; control plane executes `emitNarration` at `server/cc-dispatcher.ts:1417-1484` via `onToolUse`) | `none` | `narrate` (`server/narrate-tool.ts:70`), `summarize` (`server/narrate-tool.ts:94`) |
| 2 | `github-cc-push` | `both` | **`rpc-proxy`** | No (transitive) | 70 | `approval_grants`, `github_app`, `node_fs_or_exec`, `service_role`, `tenant_jwt`, `workspace_resolver` | `shared-luks-stage1-gitdata-stage3` (long-term superseded by S3/`ADR-325` broker) | `github_push_branch` (`server/github-tools.ts:204`; cc wrapper `server/cc-github-push.ts:288`) |
| 3 | `github-read` | `both` | **`rpc-proxy`** | No | 59 | `approval_grants`, `github_app`, `node_fs_or_exec` (+ per-call tenant revalidation in `cc-dispatcher.ts:3548`) | `none` | `github_list_pull_requests` (`server/github-tools.ts:455`), `github_read_ci_status` (`:472`), `github_read_issue` (`:487`), `github_read_issue_comments` (`:502`), `github_read_pr` (`:517`), `github_list_pr_comments` (`:538`) |
| 4 | `github-legacy-extra` | `legacy` | **`rpc-proxy`** | No | 58 | `approval_grants`, `github_app`, `node_fs_or_exec` (+ `workflowRateLimiter`) | `none` | `create_pull_request` (`server/github-tools.ts:677`), `create_issue` (`:702`), `github_read_workflow_logs` (`:716`), `github_trigger_workflow` (`:729`) |
| 5 | `c4-concierge` | `cc` | **`rpc-proxy`** | No (transitive) | 82 | `github_app`, `node_fs_or_exec`, `service_role`, `shared_embedder`, `tenant_jwt`, `workspace_resolver`, WS `onDiagramSaved` | `shared-luks-stage1-gitdata-stage3` | `edit_c4_diagram` (`server/c4-concierge-tools.ts:163`) |
| 6 | `kb-semantic` | `cc` | **`rpc-proxy`** | No | 20 | `shared_embedder` (`~211 MiB` `globalThis` ONNX singleton + Art. 17 `isWorkspaceBeingReaped` barrier at `server/kb-semantic-service.ts:4-26`), `node_fs_or_exec` | `shared-luks-stage1-host-daemon-stage3` (avoids `+211 MiB/sandbox` RAM blowup) | `kb_semantic_search` (`server/cc-dispatcher.ts:1823`) |
| 7 | `crm` | `both` | **`rpc-proxy`** | No (transitive!) | 16 | `service_role`, `tenant_jwt`, `node_fs_or_exec` | `none` | `crm_contact_list` (`server/crm/crm-tools.ts:159`), `crm_contact_get` (`:186`), `crm_note_list` (`:214`), `crm_stage_transitions_list` (`:251`), `crm_contact_upsert` (`:280`), `crm_note_append` (`:318`), `crm_contact_set_stage` (`:353`) |
| 8 | `kb-share` | `legacy` | **`rpc-proxy`** | No (receives `supabase()` from `agent-runner.ts:1901`) | 43 | `approval_grants`, `node_fs_or_exec`, `service_role`, `tenant_jwt`, `workspace_resolver`, `kbRoot` | `shared-luks-stage1-gitdata-stage3` | `kb_share_create` (`server/kb-share-tools.ts:126`), `kb_share_list` (`:158`), `kb_share_revoke` (`:172`), `kb_share_preview` (`:180`) |
| 9 | `conversations-lookup` | `legacy` | **`rpc-proxy`** | No (transitive!) | 21 | `service_role`, `tenant_jwt`, `workspace_resolver`, `node_fs_or_exec` | `none` | `conversations_lookup` (`server/conversations-tools.ts:62`) |
| 10 | `conversations-unwired-siblings` | `legacy` | **`left-out`** | No (transitive!) | 21 | Defined in `buildConversationsTools` and spread into `agent-runner.ts:1934` `platformTools`, but omitted from `platformToolNames` (`:1935`) and `TOOL_TIER_MAP` (`server/tool-tiers.ts:196`) — blocked by `canUseTool` deny-default | `none` (remove dead registrations in Stage 3 unless explicitly promoted) | `conversations_list` (`server/conversations-tools.ts:113`), `conversation_archive` (`:220`), `conversation_unarchive` (`:268`), `conversation_update_status` (`:310`) |
| 11 | `email-triage` | `legacy` | **`rpc-proxy`** | No (transitive!) | 27 | `outbound_email` (`server/email-triage/outbound.ts` compliance chokepoint & mail credentials), `service_role`, `tenant_jwt`, `node_fs_or_exec` | `none` | `email_triage_list` (`server/email-triage-tools.ts:108`), `email_triage_get` (`:211`), `email_send` (`:296`), `email_reply` (`:356`), `email_suppress` (`:439`) |
| 12 | `inbox` | `legacy` | **`rpc-proxy`** | No (transitive!) | 17 | `service_role`, `tenant_jwt`, `node_fs_or_exec` | `none` | `inbox_list` (`server/inbox-tools.ts:34`) |
| 13 | `routines` | `legacy` | **`rpc-proxy`** | **Yes** (`routines-tools.ts:10`) | 30 | `inngest` (`INNGEST_EVENT_KEY`), `service_role` (direct `getServiceClient()`), `tenant_jwt`, `workspace_resolver`, `node_fs_or_exec` | `none` | `routines_list` (`server/routines-tools.ts:49`), `routine_runs_list` (`:73`), `routine_run` (`:140`) |
| 14 | `workstream` | `legacy` | **`rpc-proxy`** | No (transitive via `mutate-workstream-issue.ts:52`) | 47 | `github_app`, `service_role`, `tenant_jwt`, `workspace_resolver`, `node_fs_or_exec` | `none` | `workstream_issues_list` (`server/workstream/workstream-tools.ts:93`), `workstream_issue_options` (`:129`), `workstream_issue_create` (`:152`), `workstream_issue_set_status` (`:175`), `workstream_issue_update_title` (`:198`), `workstream_issue_update_fields` (`:210`), `workstream_issue_close` (`:251`) |
| 15 | `auth-status` | `legacy` | **`rpc-proxy`** | No (transitive!) | 11 | `service_role`, `tenant_jwt` (`getMyRevocationStatus`) | `none` | `auth_revocation_status` (`server/auth-status-tools.ts:44`) |
| 16 | `account` | `legacy` | **`rpc-proxy`** | No (transitive via `dsar-export.ts:60`, `account-delete.ts:2`) | 388 | `dsar_or_delete`, `service_role`, `tenant_jwt`, `byok`, `inngest`, `github_app`, `approval_grants`, `outbound_email`, `workspace_resolver`, `shared_embedder`, `node_fs_or_exec` | `none` (Art. 15/17/20 — strictly control-plane-only) | `account_export_enqueue` (`server/account-tools.ts:35`), `account_delete_initiate` (`:64`) |
| 17 | `workspace-settings` | `legacy` | **`rpc-proxy`** | No (transitive!) | 24 | `approval_grants`, `service_role`, `tenant_jwt`, `workspace_resolver`, `node_fs_or_exec` | `none` | `workspace_get_autonomous` (`server/workspace-settings-tools.ts:79`), `workspace_set_autonomous` (`:104`) |
| 18 | `plausible` | `legacy` | **`left-out`** | No | 2 | `plausible_byok` (raw decrypted user BYOK `PLAUSIBLE_API_KEY` at `server/agent-runner.ts:1877-1882`); permanently excluded from cc-router via `CC_ROUTER_TIER3_DENYLIST` (`server/tool-tiers.ts:233-237`) | `none` (never inject key into sandbox; if retained in Stage 3, proxy via control-plane `tool_rpc` or S3 egress hop) | `plausible_create_site` (`server/plausible-tools.ts:52`), `plausible_add_goal` (`:62`), `plausible_get_stats` (`:73`) |
| 19 | `credential-vend-sentinel` | `blocked` | **`left-out`** | No | 1 | Permanently `"blocked"` in `TOOL_TIER_MAP` (`server/tool-tiers.ts:208`); superseded by `ADR-325` / S3 `#9845` | `n/a` | `credential_vend` (`server/tool-tiers.ts:208` sentinel) |
| 20 | `plugin-http-mcp-servers` | `plugin-http` | **`left-out`** | N/A | 1 | Read in `server/agent-runner.ts:1285` (`pluginJson.mcpServers`); pinned empty in `server/cc-dispatcher.ts:4568` (`pluginMcpServerNames: []`); blocked by `--network=none` (S5 `#9847`) | `n/a` (requires explicit S5 egress allowlist if ever re-enabled) | `context7`, `cloudflare`, `vercel`, `stripe` (`plugins/soleur/.claude-plugin/plugin.json:21-38`) |

**Accounting check:** `2` (`in-executor`) + `46` (`rpc-proxy`) + `7` (`left-out` defined: `4` unwired `conversations` + `3` `plausible`) = **`55` AST-discovered `tool(...)` definitions** (`0` unclassified, `0` phantom). Active `TOOL_TIER_MAP` entries: `55 - 4 unwired + 1 credential_vend blocked sentinel` = **`52`** (`0` unmapped).

---

## 3. Second-Bundle Import-Boundary Gate (Extending `.service-role-allowlist`)

### Why `.service-role-allowlist` Alone Cannot Protect the Executor Bundle

`apps/web-platform/scripts/service-role-allowlist-gate.sh` (`59` entries in `apps/web-platform/.service-role-allowlist`) performs a direct per-file grep for `\b(createServiceClient|getServiceClient)\b`. As Section 2 demonstrates empirically, **`6` active MCP tool families (`crm`, `email-triage`, `inbox`, `auth-status`, `workspace-settings`, `conversations-lookup`) are NOT on `.service-role-allowlist`**, yet every one of them transitively imports `lib/supabase/service.ts` through `lib/supabase/tenant.ts` (`precheck_jwt_mint` + `SUPABASE_JWT_SECRET`).

### Prototyped Second-Bundle Boundary Contract (`second-bundle-gate.ts`)

Extending `.service-role-allowlist` to the Stage-1 executor bundle requires a **transitive, fail-closed AST closure gate** (`auditExecutorBundleBoundary` in `apps/web-platform/test/s8-legacy-runner-classification-spike/second-bundle-gate.ts`, reusing `test/approval/source-scan.ts`):

1. **Closed runtime package allowlist:** Permits only pure Node built-ins (`node:buffer`, `node:crypto`, `node:events`, `node:net`, `node:path`, `node:readline`, `node:stream`, `node:tls`, `node:url` — explicitly excluding `node:module`, `node:vm`, `@supabase/supabase-js`, `@anthropic-ai/sdk`, `inngest`, `@sentry/nextjs`) plus `zod` / `zod/v4`.
2. **Type-only SDK enforcement:** `@anthropic-ai/claude-agent-sdk` is type-only by default; runtime imports are allowed ONLY for explicitly registered executor entry/tool files (e.g. `server/narrate-tool.ts` and the Stage-1 executor worker entry).
3. **Zero `.service-role-allowlist` or control-plane secret-prefix reachability:** Rejects any transitive edge (runtime OR type) reaching any path in `apps/web-platform/.service-role-allowlist` or any forbidden prefix (`lib/supabase/`, `server/byok*`, `server/github-app*`, `server/github-api*`, `server/approval/grants*`, `server/dsar-export*`, `server/account-delete*`, `server/email-triage/`, `server/inngest/`, `server/cc-dispatcher*`, `server/agent-runner.ts`, `server/model-relay*`, `server/workspace-resolver*`, `server/kb-semantic-service*`, `server/service-tools*`, `server/routines/`, `server/workstream/`, `server/crm/`, `server/c4-writer*`, `server/push-branch*`).
4. **Fail-closed `unresolved.length === 0` (CTO T1 dissent):** Any computed dynamic `import(expr)`, wildcard `import.meta.glob`, or unresolvable relative import fails the gate loudly.
5. **Evasive-loader scan:** Comment-stripped source (`stripComments`) is checked for `getBuiltinModule`, `createRequire`, `process.dlopen`, `module.require`, `globalThis.require`, `(require)`, `new Function`, `eval(`, and `import.meta["glob"]`.

**Stage-1 promotion gate (CTO T4 dissent):** Promoting `auditExecutorBundleBoundary` into production CI alongside `apps/web-platform/scripts/service-role-allowlist-gate.sh` (pointing at the Stage-1 executor bundle entrypoints) is a mandatory Stage-1 merge gate in `ADR-355`.

---

## 4. Resume & Transcript Persistence Comparison & Simulation (`S8-4`, CTO T3)

### Production Gap Identified on `origin/main`

`applyPrefillGuard` (`apps/web-platform/server/agent-prefill-guard.ts:235`) calls `getSessionMessages(args.resumeSessionId)` on the **control plane**, reading host-local `$HOME/.claude/projects`. Once the Claude CLI runs inside a per-session sandbox with a sandbox-local `$HOME`, control-plane `getSessionMessages` deterministically returns `[]`:

- On **`cc-dispatcher.ts:3588-3651`** (`emptyHistoryMode: "caller-rebuild"`), this would falsely drop even healthy warm-sandbox sessions and force DB replay on every turn unless the probe runs inside the executor.
- On **legacy `agent-runner.ts:2315-2323`** (`emptyHistoryMode: "passthrough"`), this forwards assistant-terminated sessions through unchecked (risking HTTP 400 assistant prefill errors on warm turns, and incurring 1 wasted spawn + `.catch()` retry on sandbox restart).

### Persistence Option Comparison Matrix

| Dimension | Option A: Ephemeral Sandbox `$HOME` + DB History Replay (Stage-1 Default, CTO T3) | Option B: Persistent Per-Tenant `CLAUDE_CONFIG_DIR` on LUKS/PVC (Deferred to S10 `#9865`) |
|---|---|---|
| **Warm multi-turn continuity** | Full SDK `--resume` while sandbox stays live (via in-sandbox `applyPrefillGuard` returning typed verdict to control plane) | Full SDK `--resume` across warm turns and same-host/PVC sandbox restarts |
| **Crash / redeploy / node move recovery** | Drop-resume + existing `#9538`/`#13389` `loadConversationHistory` (`20` msgs / `32,000` chars, `<prior-conversation>` framing); `_toolOrphanResetPending` latch retained on control plane (Security P0-1) | SDK `--resume` on same host/PVC; still requires `#9538`/`#13389` DB replay across node moves without shared PVC or CLI transcript upgrades |
| **Cross-tenant transcript risk** | Eliminated structurally (fresh private `$HOME` per sandbox; closes `#10455` shared-`$HOME` transcript leak) | Per-tenant `0700` dir isolates tenants, but transcripts capture `Bash` stdout so S3 placeholder-only env is a hard prerequisite |
| **Art. 17 erasure surface (`ADR-338`)** | Zero new persistent host path (sandbox scratch deleted on exit; `workspace-tree-erasure-reconciler.ts:250` unchanged) | Expands `ADR-338` `proveReapRoots` beyond `$HOME/.claude/projects` (requires CLO review if adopted in S10) |
| **Git-data replication coupling** | None | Must reside outside workspace git tree and be explicitly excluded from `git-data-replication.ts` |
| **Prompt-cache & detail trade-off** | Sacrifices Anthropic prompt-cache prefix and raw tool-result detail beyond `20` msgs / `32,000` chars across restarts | Preserves prompt-cache prefix and full tool-use transcript across same-host restarts |

### Executable Simulation Scoreboard (`resume-simulator.test.ts` — `3/3` PASS)

- **Negative control (`control-plane-host-home` probe vs sandbox-local `$HOME`):** Confirmed break (`prefill400Error=true`, `ok=false`).
- **Scenario 1 (Warm multi-turn inside live sandbox):** `usedSdkResume=true`, `usedDbHistoryReplay=false`, same `sessionId` preserved.
- **Scenario 2 (Warm assistant-terminated tail):** In-sandbox probe drops resume cleanly (`prefill400Error=false`, `contextResetReason="prefill-guard"`).
- **Scenario 3 (Warm `tool_use_orphan` + stale second-tab reconnect):** Control-plane `_toolOrphanResetPending` latch drops resume AND skips DB replay on both turns (`usedDbHistoryReplay=false`, Security P0-1 intact).
- **Scenario 4 (Crash/redeploy/node move on `cc-dispatcher`):** Fresh ephemeral `$HOME` triggers `caller-rebuild` DB replay bounded to `<= 20` msgs and `<= 32,000` chars (`wastedSpawns=0`, `wedgedRetryLoop=false`).
- **Scenario 5 (Mid-stream `#9538` `No conversation found with session ID`):** `onStaleResume` clears `session_id`, rebuilds DB history, recovers on 1 retry (`wedgedRetryLoop=false`).
- **Scenario 6 (Crash/redeploy on legacy `agent-runner.ts`):** `passthrough` incurs `1` wasted spawn before `.catch()` clears `session_id` and replays DB history (`wedgedRetryLoop=false`; Stage-3 migration should align legacy `agent-runner.ts:2315-2323` with `emptyHistoryMode: "caller-rebuild"` or retire it).
- **Two-tenant isolation:** `crossTenantLeakCount=0` across Tenant A and Tenant B concurrent ephemeral `$HOME` instances.

---

## 5. Complete In-Process Residual Exposure Register (`ADR-355` & `#9851` CLO Art. 32 TOM Input)

> **Governance boundary (CTO T1/T4):** This register records **engineering facts only** (`file:line` verified on `467387cfd0`). All legal posture, GDPR Art. 32 TOM wording, and `knowledge-base/legal/article-30-register.md` edits belong exclusively to `soleur:legal:clo` under **`#9851`** (`0` legal files modified in S8).

Even after Stage 1 moves `cc-dispatcher.ts`'s main conversation turn into per-session `runsc` sandboxes, **`24`** in-process SDK/CLI call sites remain outside that path until their respective remediation stages land:

| # | File (`apps/web-platform/...`) | Line | Mechanism | Stage-1 Status | Remediation Stage | Engineering Exposure Note |
|---|---|---:|---|---|---|---|
| 1 | `server/agent-runner.ts` | 1 | `claude-agent-sdk-query` | **In-process residual** | **Stage 3** | Legacy domain-leader runner still receives `active_workflow IS NULL` rows from `server/ws-handler.ts:2838-2937`; shares web-process heap with service-role & BYOK leases until migrated to `RemoteQuery` or retired. |
| 2 | `server/pdf-chapter-router.ts` | 36 | `claude-agent-sdk-query` | **In-process residual** | **Stage 1** | Invokes `query()` inside `runWithByokLease` from both `agent-runner.ts` and `cc-dispatcher.ts`; small routing turn (no shell tools) should move to direct model-relay HTTP or executor RPC in Stage 1 so cc-path has zero in-process SDK `query()` sites. |
| 3 | `server/agent-prefill-guard.ts` | 33 | `claude-agent-sdk-session-messages` | **In-process residual** | **Stage 1** | Calls `getSessionMessages()` on host-local `$HOME/.claude/projects`; must move/scope inside executor for warm-sandbox turns (CTO T3). |
| 4 | `server/email-triage/summarize.ts` | 21 | `anthropic-sdk-direct` | **In-process residual** | **Stage 2** | Direct `@anthropic-ai/sdk` API call (no shell/CLI execution; processes tenant email text in control-plane memory). |
| 5 | `server/inngest/functions/agent-on-spawn-requested.ts` | 36 | `anthropic-sdk-direct` | **In-process residual** | **Stage 2** | Direct `@anthropic-ai/sdk` leader-prompt call inside Inngest worker with BYOK lease (no shell/CLI execution). |
| 6–24 | `server/inngest/functions/*.ts` (`19` files importing `_cron-claude-eval-substrate.ts`) | see list below | `cron-claude-cli-spawn` | **In-process / host-process residual** | **Stage 2** | Spawns host-process `claude` CLI on the Inngest/web worker host (`cron-agent-native-audit.ts:64`, `cron-architecture-diagram-sync.ts:41`, `cron-bug-fixer.ts:63`, `cron-campaign-calendar.ts:36`, `cron-community-monitor.ts:107`, `cron-competitive-analysis.ts:76`, `cron-content-generator.ts:38`, `cron-daily-triage.ts:47`, `cron-follow-through-monitor.ts:86`, `cron-growth-audit.ts:36`, `cron-growth-execution.ts:69`, `cron-legal-audit.ts:68`, `cron-roadmap-review.ts:67`, `cron-seo-aeo-audit.ts:70`, `cron-skill-freshness.ts:37`, `cron-ux-audit.ts:45`, `event-ship-merge.ts:27`, `oneshot-f2-defer-gate-review.ts:26`, `oneshot-recheck-4217-calibration.ts:21`); moves onto executor hosts in Stage 2 after `ADR-243` reconciliation. |

---

## 6. Stage-3 Sizing & Implementation Follow-Ups

- **Dead registration cleanup (`conversations-tools.ts`):** `agent-runner.ts:1934` currently spreads all `5` tools from `buildConversationsTools` into `platformTools` while only `conversations_lookup` is in `platformToolNames` (`:1935`) and `TOOL_TIER_MAP` (`server/tool-tiers.ts:196`). Stage 3 should remove the `4` unwired definitions from `agent-runner.ts` registration unless explicitly promoted with tier + tests.
- **Legacy `agent-runner.ts` migration vs. retirement:** Only `1` of `20` tool surfaces (`narrate`) belongs inside the executor; migrating `agent-runner.ts` (`3,675` LOC) in Stage 3 requires proxying `12` legacy-only/shared tool families over `RemoteQuery` `tool_rpc` (plus aligning `applyPrefillGuard` to `emptyHistoryMode: "caller-rebuild"` or retiring legacy `active_workflow IS NULL` rows).
- **Stage-3 remote-FS disposition:** Only `4` of `15` `rpc-proxy` families touch the tenant workspace filesystem (`github_push_branch`, `edit_c4_diagram`, `kb_share_*`, `kb_semantic_search`). All other `11` `rpc-proxy` families are pure DB/HTTPS/Inngest calls and work unchanged across remote executor hosts once `tool_rpc` is wired.
- **Quarantine disclosure (CTO T4):** Zero production runtime files were mutated by S8. All spike code resides in `apps/web-platform/test/s8-legacy-runner-classification-spike/` (`9` files), with `2` data-only `"no session"` registration rows added to `apps/web-platform/test/helpers/real-sdk-files.ts` for `test/bwrap-test-wrapper.test.ts` parity.
