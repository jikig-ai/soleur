---
feature: feat-d7-9773-per-tenant-executor-wbs
work_package: D7-06
issues: [9773, 9842, 9846]
related_epic: 14404
date: 2026-12-26
protocol_version: executor.remote-query.v1
contract_module: apps/web-platform/server/executor-remote-query-contract.ts
---

# D7-06 `S4` `RemoteQuery` Split Blueprint (`realSdkQueryFactory` & Control-Plane / Executor Boundary)

This blueprint specifies the exact Wave-1 decomposition required to split `apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` and `apps/web-platform/server/soleur-go-runner.ts` across the **Control Plane** (`web-1` / `web-2`) and the **Per-Tenant Executor** (dedicated Hetzner EU `hel1` `cpx32` cattle host running per-tenant `runsc` containers for both Claude Code and OpenCode).

All wire types and Guard 1 fail-closed serialization/parsing invariants referenced below are implemented and unit-tested in `apps/web-platform/server/executor-remote-query-contract.ts` (`EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION = "executor.remote-query.v1"`) and `apps/web-platform/test/executor-remote-query-contract.test.ts`.

---

## 1. Architectural Trust Boundary (Control Plane vs. Per-Tenant Executor)

| Concern | Control Plane (`web-1` / `web-2`, Trusted) | Executor Host / Trusted Sidecar (`hel1` `cpx32`, Outside `runsc`) | Per-Tenant `runsc` Container (Untrusted Tenant Sandbox) |
|---|---|---|---|
| **Supabase DB / RLS / `service_role`** | Owns `getFreshTenantClient`, `resolveActiveWorkspace`, `messages` writes, `worktree_write_lease`, `tool_attempts`, `conversations.session_id`, `pending_prompts` | **NONE** — zero Supabase keys or DB access | **NONE** — zero Supabase keys, zero DB reachability |
| **BYOK & Managed LLM Credentials** | Owns `resolveKeyOwnerThenLease`, AES-256-GCM decrypt, `lease.getAgentCredential()` | Receives per-session opaque relay token / broker socket (`ANTHROPIC_BASE_URL` hop or `soleur-opencode-broker` `UID 1002` + `SO_PEERCRED`); injects real provider key ONLY at outbound TLS hop | **NONE** — never receives plaintext Anthropic/OpenRouter/service keys; Guard 1 rejects any secret-named key or secret value prefix on the wire |
| **GitHub App Private Key & Installation Tokens** | Resolves `installationId`, `repoUrl`, `repoReadinessRow`, `effectiveInstallationId`; executes `github_push_branch` & read-only GitHub MCP tools via `tool_rpc_request` / `tool_rpc_result` | `#11637` egress credential injector (`startBrokerChain`, `spawnEgressForwarder`, `armEgressForwarder`) injects short-lived GitHub token at MITM TLS hop for admitted `git fetch`/`pull`/`gh` | Receives only fixed-body `GIT_ASKPASS` placeholder (`brokerPlaceholder`) + per-session CA bundle (`brokerCaBundlePath`); zero raw GitHub App PEM or live tokens |
| **Agent Process & Repo-Local Bash** | Drives `soleur-go-runner.ts` state machine (`ActiveQuery`, cost/runaway breakers, `PendingPromptRegistry`, WS emission) | Manages container lifecycle (`runsc`), workspace bind mount, `nftables` egress policy, `jwt_refresh` relay | Runs `/usr/local/bin/opencode` (`v2.5.1`) or Claude Agent SDK CLI inside per-tenant `runsc` container with isolated `/proc`, `/workspace`, and repo-local Bash |
| **User Approvals (`canUseTool`, `_ccBashGates`, `PA-38`)** | Owns `createCanUseTool`, `_ccBashGates`, `resolveCcBashGate`, `drainAutonomousDisclosureGates`, `PendingPromptRegistry`, WS `review_gate` UI | Relays `permission_request` / `permission_decision` frames over mTLS/UDS control channel | Blocks tool execution awaiting `permission_decision` (`allow` / `deny`) with bounded deadline (`deadlineMs`); never self-approves |
| **Git-Data Replication & Worktree Lease** | Owns `acquireAndHoldWorktreeLease`, `CLOSE_LEASE_POLICY`, `replicateAndReleaseCcWorktreeLease`, `checkpointInflightWorkForConversation` | Exposes workspace snapshot/sync endpoint to control plane or executes fenced push on lease token handoff after container freeze | Never holds `worktree_write_lease` DB credentials or direct `git-data` SSH/push credentials |

---

## 2. Symbol-Anchored Decomposition of `realSdkQueryFactory`

`apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` currently blends control-plane resolution, lease acquisition, MCP tool registration, egress-chain spawning, and local `sdkQuery(...)` invocation in one monolithic factory. Wave-1 (`D7-07`–`D7-09`) splits it into three explicit phases without changing `soleur-go-runner.ts` › `QueryFactory` (`(args: QueryFactoryArgs) => Promise<Query>`):

### Phase A — Control-Plane Pre-Flight & Resolution (Remains on `web-1` / `web-2`)

Executed strictly before opening an executor session:

1. **Runtime readiness guards:** `assertShimEnforced()`, `requireModelRelay()`.
2. **Credential provenance & lease:** `resolveKeyOwnerThenLease(args.userId, args.userId, ...)` -> `lease.getAgentCredential()`. **Plaintext credentials never leave the control plane (or are handed exclusively to the trusted host-side relay/broker out-of-band, never over `RemoteQueryInitPayload`).**
3. **Workspace & mode invariants (`#4767` / `ADR-044` / `ADR-113`):**
   - `resolveWorkspaceMode(args.persona)` (fails closed on invalid persona; `"support"` sets `runRepoLifecycle: false`, `sandboxWrite: "none"`, `cwd = pluginPath`).
   - `getFreshTenantClient(args.userId)` -> `resolveActiveWorkspace(args.userId, dispatchTenant)` -> fail-closed `WorkspaceNotReadyError` on DB error; emit `reportRepoResolverDivergence` on `resetFromClaim`.
4. **Parallel control-plane reads:** `fetchUserWorkspacePath`, `getUserServiceTokens` (used only to configure trusted broker allowlist, NEVER forwarded to executor), `resolveInstallationId`, `resolveBashAutonomous`, `resolveAutonomousAck`, `resolveIsWorkspaceOwner`, `readCurrentRepoUrlResult`, `getCurrentRepoStatus`, `resolveWebEgress`, `readStoredKbSyncHeld`, `loadConversationHistory`, and broker flag read.
5. **Control-plane MCP tool registration:** `soleurPlatformToolsForTests` composition (`buildNarrationTools`, `c4Tools`, `approvalTools`, `readTools`, `kbSemanticTools`, `buildCrmTools`) stays on the control plane; the executor advertises only tool schemas and proxies calls back via `tool_rpc_request` -> `tool_rpc_result`.
6. **Write-lease & telemetry registration:** `acquireAndHoldWorktreeLease` -> `registerCcWorktreeLease` (for `mode.runRepoLifecycle && isGitDataStoreEnabled()`), plus `createToolAttemptCollector` -> `registerCcToolAttemptCollector`.
7. **Sanitized `RemoteQueryInitPayload` assembly:** Built via `toRemoteQueryInitPayload(...)` in `apps/web-platform/server/executor-remote-query-contract.ts`, which strips all 5 closure sinks and passes through Guard 1 (`serializeControlToExecutorMessage`) rejecting any secret key name or secret value prefix before leaving the control plane.

### Phase B — Trusted Executor Host Sidecar (`hel1` `cpx32`, Outside `runsc`)

1. **Workspace mount preparation:** Mounts/syncs tenant workspace directory into the per-tenant `runsc` rootfs strictly matching the control-plane-resolved `workspaceId` (`#4767` invariant — executor NEVER re-resolves workspace membership or active workspace).
2. **`ADR-325` Egress-Chain & Broker Custody (Moved to Trusted Host Sidecar):**
   - For entitled `command_center` sessions (`webEgressEntitled && mode.runRepoLifecycle`): runs `startBrokerChain` / `spawnEgressForwarder` / `armEgressForwarder` on the executor host sidecar (NOT inside the `runsc` container).
   - Writes only the zero-secret `GIT_ASKPASS` fixed-body helper and per-session CA bundle (`prepareBrokerSessionFiles`) into the tenant mount; tracks `brokerChain.generation` so `disposeEgressChain` and `releaseBrokerSessionCa` execute deterministically on `close_query` or container exit.
   - For OpenCode (`D7-11`): binds a per-tenant `soleur-opencode-broker` UDS (`UID 1002`, `0660`, verified via `SO_PEERCRED` + per-container socket path) into that tenant's `runsc` container only.
   - For Claude Code: terminates the `ANTHROPIC_BASE_URL` relay on the trusted sidecar so the container holds only an opaque per-session relay token (never the real Anthropic key).
3. **`runsc` Container Launch:** Starts the tenant-scoped `runsc` container with `--network=none` (or single sidecar proxy veth governed by host `nftables` `SOLEUR-EGRESS-GW`), isolated `/proc`, `--cap-drop=ALL`, memory/PID/CPU cgroups, and `/workspace` bind mount.

### Phase C — Remote `Query` Adapter (`RemoteQuery` implementing `Query` on Control Plane)

`realSdkQueryFactory` returns a `RemoteQuery` object implementing the `@anthropic-ai/claude-agent-sdk` `Query` `AsyncGenerator` interface:

- **Outbound (`ControlToExecutorMessage`, 8 variants):**
  - `init` — sanitized `RemoteQueryInitPayload` (required `persona`, `workspaceId`, `conversationId`, `engine`, `systemPrompt`, tool declarations, optional `resumeSessionId`, `hasReplayContext`).
  - `user_turn` — wrapped user message / follow-up turn pushed from `inputQueue`.
  - `permission_decision` — control-plane answer (`allow` / `deny` + optional `updatedInput` / `reason`) correlated by `requestId` to `permission_request`.
  - `tool_rpc_result` — control-plane execution output for `soleur_platform` MCP tools (`narrate`, `summarize`, `edit_c4_diagram`, `github_push_branch`, read-only GitHub tools, `kb_semantic_search`, `crm_*`), keeping DB/GitHub credentials strictly off the executor.
  - `jwt_refresh` — opaque short-lived relay/broker refresh token (never a raw Supabase/Anthropic/GitHub secret; subject to Guard 1 validation).
  - `abort` — propagates `controller.abort(...)` (user stop, worktree lease loss, runaway breaker).
  - `close_query` — explicit graceful teardown carrying `CloseQueryReason`.
  - `ping` — control-channel liveness heartbeat.
- **Inbound (`ExecutorToControlMessage`, 7 variants):**
  - `ready` — container + agent runtime initialized (`sessionId` if resumed, `runtimeVersion`).
  - `sdk_message` — streamed `SDKMessage` frames consumed by `soleur-go-runner.ts` (`onText`, `onToolUse`, `onToolResult`, `onToolProgress`, `onResult`, `onSessionIdCaptured`, `onTextTurnEnd`).
  - `permission_request` — triggers control-plane `createCanUseTool` (`gateKind`: `"review"` | `"autonomous_disclosure"` | `"approval_tool"`, `requestId`, `deadlineMs`, sanitized tool input); blocks executor until `permission_decision`.
  - `tool_rpc_request` — invokes control-plane `soleur_platform` MCP handler (`callId`, `toolName`, `input`).
  - `auth_failure` — forwards structured CLI auth-failure signal so control-plane `onAgentAuthFailure` / `tapAgentAuthFailure` remains authoritative.
  - `error` — fatal executor/sandbox error (classified via `classifySandboxStartupError` or `SDK_STALE_RESUME_SESSION_ID` -> `onStaleResume`).
  - `pong` — liveness reply.

---

## 3. Mapping All 5 `QueryFactoryArgs` Closure Sinks

`apps/web-platform/server/soleur-go-runner.ts` › `QueryFactoryArgs` defines 5 closure sinks that `realSdkQueryFactory` invokes synchronously/inside its lease body. Because closures cannot cross a network boundary, `toRemoteQueryInitPayload()` strips all 5 and every sink stays strictly on the control plane:

| Closure Sink (`QueryFactoryArgs`) | Current Producer in `realSdkQueryFactory` | Control-Plane Ownership in `RemoteQuery` Split | Wire Exposure |
|---|---|---|---|
| `setDelegationContext` | Inside `resolveKeyOwnerThenLease` (`lease.delegationId`, `lease.workspaceContextUserId`) | Invoked immediately on Control Plane inside `resolveKeyOwnerThenLease` BEFORE `init` is sent | **NONE** — never sent to executor |
| `setAuthScheme` | Immediately after `await lease.getAgentCredential()` (`"api_key"` \| `"oauth_token"`) | Invoked immediately on Control Plane after credential lease; runner enforces BYOK vs managed cap locally | **NONE** — never sent to executor |
| `setBashAutonomous` | After `resolveBashAutonomous(args.userId)` in Phase-A `Promise.all` | Invoked immediately on Control Plane after DB read; warm turns continue using existing control-plane re-resolution | **NONE** — executor only asks `permission_request` when gated |
| `setReplayContext` | After `loadConversationHistory` cold-start rebuild | Invoked on Control Plane before pushing first `user_turn` frame (which carries the formatted `<prior-conversation>` text block) | Only rendered conversation text in `user_turn` (no DB handle) |
| `onResumeDropped` | When prefill guard or empty-history rebuild clears `resumeSessionId` | Invoked on Control Plane in Phase A before `init` is serialized (`resumeSessionId` omitted from `init`) | **NONE** — executor simply receives `resumeSessionId: undefined` |

---

## 4. Approval Timeout, Disconnect, Lease Ordering & Rollback Matrix

### 4.1 `CLOSE_LEASE_POLICY` & `handleCcCloseQuery` Teardown Ordering

`apps/web-platform/server/cc-dispatcher.ts` › `handleCcCloseQuery` is the single close chokepoint across `emitWorkflowEnded`, `reapIdle`, and `closeConversation`. In the split architecture, teardown MUST preserve this exact sequence:

1. **Send `close_query` (`reason`) to executor** and wait up to a bounded grace window (e.g., `3s`, or `0ms` fire-and-forget on transport already broken) for the `runsc` container to quiesce file writes before replication/checkpointing.
2. **Drain control-plane gates:** `cleanupCcBashGatesForConversation` aborts all pending `_ccBashGates` resolvers, revokes `getBashApprovalCache`, and clears `_ccAutonomousAckPosture`, `_ccSeccompArtifact`, `_ccRegisteredApprovalTools`, `_ccRegisteredReadTools`, `_ccRegisteredKbSemanticTools`, and `_ccHeldRefreshContext`.
3. **Teardown egress chain & session CA:** Executor host executes `teardownEgressForwarder` / `disposeEgressChain` and `releaseBrokerSessionCa` on `close_query` AND independently via host-side control-channel disconnect watchdog (so a control-plane crash never leaks an active credential injector).
4. **Flush telemetry:** `flushCcToolAttemptCollector` flushes the anonymous `tool_attempts` row on the control plane.
5. **Apply `CLOSE_LEASE_POLICY[reason]` (exhaustive over all 5 `CloseQueryReason` arms):**
   - `"disconnected"` -> `{ skipRelease: false, skipReplicate: false }`: checkpoint uncommitted working tree (`checkpointInflightWorkForConversation`), replicate to `git-data`, release lease.
   - `"stale-resume"` -> `{ skipRelease: true, skipReplicate: false }`: replicate delta, `detach()` lease heartbeat (keep map record so immediate cold retry re-acquires same-host keep-gen).
   - `"auth-failed"` -> `{ skipRelease: true, skipReplicate: false }`: replicate delta, `detach()` lease heartbeat for recovery retry.
   - `"workspace-recloned"` -> `{ skipRelease: true, skipReplicate: true }`: skip replication (fresh clone), `detach()` lease heartbeat.
   - `"installation-not-bound"` -> `{ skipRelease: false, skipReplicate: true }`: skip replication, release lease.
6. **Refresh held-files count:** `refreshHeldCount` runs fire-and-forget after user-visible completion.

### 4.2 Approval Timeout, Disconnect, and Factory-Throw Symmetry

- **Approval Timeout (`permission_request.deadlineMs`):** Control plane enforces the existing TTL on `_ccBashGates` / `PendingPromptRegistry`; on expiry it sends `permission_decision` (`decision: "deny"`, `reason: "approval_timeout"`). Executor enforces its own independent `deadlineMs` timer so a lost control-plane response fails closed (`deny`) rather than wedging the container indefinitely.
- **Control-Channel / WebSocket Disconnect:**
  - Browser WS disconnect -> `soleur-go-runner.ts` grace timer -> `closeConversation(reason: "disconnected")` -> `handleCcCloseQuery` sends `close_query` and drains `_ccBashGates`.
  - Control-plane <-> Executor transport drop -> executor host watchdog aborts in-flight `runsc` container after `10s` grace, disposes `ADR-325` egress chain + CA bundle, and frees container resources; control plane receives transport-close error, closes `ActiveQuery`, and releases `worktree_write_lease`.
- **Factory-Throw Rollback:** Any error between `acquireAndHoldWorktreeLease` and `RemoteQuery` registration in `activeQueries` MUST mirror the exact catch-block cleanup currently in `realSdkQueryFactory` (`releaseCcWorktreeLease`, executor `abort`/`teardownEgressForwarder`, `releaseBrokerSessionCa`, `flushCcToolAttemptCollector`, and deletion of all 6 `_cc*` module maps).

---

## 5. `#4767` CWD Invariants & Persona Containment

- **Single authoritative workspace resolution:** `resolveActiveWorkspace(args.userId, dispatchTenant)` runs ONCE on the control plane. The resolved `workspaceId` is a required non-empty field on `RemoteQueryInitPayload`.
- **Support persona (`persona === "support"`):** `mode.runRepoLifecycle === false` and `mode.sandboxWrite === "none"`. If routed to an executor, the container mounts ONLY the read-only baked plugin corpus (`pluginPath`), receives zero egress chain, zero installation ID, zero worktree lease, and pins `SUPPORT_EXTRA_DISALLOWED_TOOLS` + `SUPPORT_SKILLS_OPTION` (`["kb-search"]`). (Wave-1 may alternatively keep read-only `support` persona on local read-only execution and route all `command_center` repo-lifecycle sessions to the per-tenant executor — decision finalized in `D7-07` once `S1a` latency is measured.)
- **Command Center persona (`persona === "command_center"`):** `cwd` inside the `runsc` container maps deterministically to the bound workspace directory for `workspaceId`; `buildPdfGatedDirective` and `isPathInWorkspace` translate between control-plane logical workspace paths and container-local `/workspace` paths at the `RemoteQuery` boundary so `#3376` absolute-path Read contracts hold identically.

---

## 6. `.service-role-allowlist` Second-Bundle Import-Boundary Plan

`apps/web-platform/scripts/service-role-allowlist-gate.sh` raw-greps `apps/web-platform/server/**` for service-role client constructors (`\b(createServiceClient|getServiceClient)\b`). To guarantee the future executor daemon bundle (`apps/executor-daemon` or `packages/executor-contract`) can NEVER import control-plane DB/Supabase/Sentry/encryption code:

1. **Zero-dependency contract leaf (Done in Wave 0):** `apps/web-platform/server/executor-remote-query-contract.ts` uses strictly erasable TypeScript, named exports only, zero `@/` path aliases, zero relative runtime imports, zero Supabase/Sentry/encryption imports, and zero service-role constructor tokens (even in comments). Verified directly under stripped-env `/usr/bin/node`.
2. **Wave-1 package extraction (`D7-07`):** When the executor daemon is introduced, either:
   - Keep `executor-remote-query-contract.ts` as the single shared wire-contract module imported by both `apps/web-platform/server/remote-query-client.ts` and the executor daemon, enforced by a dedicated Vitest import-containment test (mirroring `test/docker-context-import-containment.test.ts` and `test/repo-wide-containment.test.ts`), AND
   - Extend CI's `dependency-cruiser` / containment gate so no file under the executor entrypoint may transitively reach `lib/supabase/*`, `server/byok-*`, `server/encryption*`, or `.service-role-allowlist` entries.

---

## 7. `D7-01` Empirical Findings Feeding `D7-03` (`S1a`) & `D7-07`–`D7-11`

The Wave-0 live `D7-01` probe (`evidence/d7-01-exact-image-probe-report.md`, image `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`) directly shapes Wave-1 executor implementation:

1. **`G1` (Bun v1.4.4 `--tmpfs /proc` crash):** `/usr/local/bin/opencode` v2.5.1 aborts under `bwrap --tmpfs /proc` because Bun single-file binaries require `/proc/self/exe`. `D7-03` (`S1a` `runsc` canary) MUST verify `/usr/local/bin/opencode --version` and `opencode run --help` inside gVisor `runsc`'s isolated virtual `/proc` before approving `S1a` (`K1` kill-switch gate).
2. **`G3` (Missing `SO_PEERCRED` & shared `UID 1001`):** `D7-11` MUST bind one dedicated broker UDS per tenant container (with host-side `SO_PEERCRED` + socket-path-to-tenant binding) so two tenants can never share a broker socket.
3. **`G6` & `G7` (`roots.dataDir` writable + `ptrace` allowed in `seccomp-bwrap.json`):** Per-tenant `runsc` containers isolate both filesystem (`roots.dataDir` belongs strictly to that tenant's container) and kernel/process boundary (`ptrace` cannot cross `runsc` sentry instances into host or sibling tenants), satisfying founder `G7` repo-local Bash isolation.
