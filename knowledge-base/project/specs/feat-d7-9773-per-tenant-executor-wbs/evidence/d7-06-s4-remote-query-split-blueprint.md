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

This blueprint specifies the exact Wave-1 decomposition (`D7-09` host supervisor + Art. 17 erasure, `D7-12` `RemoteQuery` + `realSdkQueryFactory` split + `.service-role-allowlist` CI gate, `D7-13` Anthropic + `#11637` egress hops, `D7-14` `S6` 2-tenant red-team) required to split `apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` and `apps/web-platform/server/soleur-go-runner.ts` across the **Control Plane** (`web-1` / `web-2`) and the **Per-Tenant Executor** (dedicated Hetzner EU `hel1` `cpx32` cattle host running per-tenant `runsc` containers for both Claude Code and OpenCode).

All wire types and Guard 1 fail-closed serialization/parsing invariants referenced below match 1:1 with the implemented and unit-tested module `apps/web-platform/server/executor-remote-query-contract.ts` (`EXECUTOR_REMOTE_QUERY_PROTOCOL_VERSION = "executor.remote-query.v1"`) and `apps/web-platform/test/executor-remote-query-contract.test.ts`.

---

## 1. Architectural Trust Boundary (Control Plane vs. Per-Tenant Executor)

| Concern | Control Plane (`web-1` / `web-2`, Trusted) | Executor Host / Trusted Sidecar (`hel1` `cpx32`, Outside `runsc`) | Per-Tenant `runsc` Container (Untrusted Tenant Sandbox) |
|---|---|---|---|
| **Supabase DB / RLS / `service_role`** | Owns `getFreshTenantClient`, `resolveActiveWorkspace`, `messages` writes, `worktree_write_lease`, `tool_attempts`, `conversations.session_id`, `pending_prompts` | **NONE** — zero Supabase keys or DB access | **NONE** — zero Supabase keys, zero DB reachability |
| **BYOK & Managed LLM Credentials** | Owns `resolveKeyOwnerThenLease`, AES-256-GCM decrypt, `lease.getAgentCredential()` | Receives per-session relay/broker binding out-of-band (`ANTHROPIC_BASE_URL` hop in `D7-13` or `soleur-opencode-broker` `UID 1002` + `SO_PEERCRED` in `D7-11`); injects real provider key ONLY at outbound TLS hop | **NONE** — never receives plaintext Anthropic/OpenRouter/service keys; Guard 1 rejects any secret-named key, `.toJSON()` hook, or secret value prefix on the wire |
| **GitHub App Private Key & Installation Tokens** | Resolves `installationId`, `repoUrl`, `repoReadinessRow`, `effectiveInstallationId`; executes `github_push_branch` & read-only GitHub MCP tools via `tool_rpc` / `tool_rpc_result` | `#11637` egress credential injector (`startBrokerChain`, `spawnEgressForwarder`, `armEgressForwarder` co-located on executor host per `(r9)` in `D7-13`) injects short-lived GitHub token at MITM TLS hop for admitted `git`/`gh` | Receives only fixed-body `GIT_ASKPASS` placeholder (`brokerPlaceholder`) + per-session CA bundle (`brokerCaBundlePath`); zero raw GitHub App PEM or live tokens |
| **Agent Process & Repo-Local Bash** | Drives `soleur-go-runner.ts` state machine (`ActiveQuery`, cost/runaway breakers, `PendingPromptRegistry`, WS emission) | Manages container lifecycle (`runsc`), workspace bind mount, `nftables` egress policy, `jwt_refresh` lease-epoch/revocation control frames | Runs `/usr/local/bin/opencode` (`v2.5.1`) or Claude Agent SDK CLI inside per-tenant `runsc` container with isolated `/proc`, `/workspace`, and repo-local Bash |
| **User Approvals (`canUseTool`, `_ccBashGates`, `PA-38`)** | Owns `createCanUseTool`, `_ccBashGates`, `resolveCcBashGate`, `drainAutonomousDisclosureGates`, `PendingPromptRegistry`, WS `review_gate` UI | Relays `approval_request` / `approval_decision` frames over authenticated control channel | Blocks tool execution awaiting `approval_decision` (`allow` \| `deny` \| `timeout` \| `cancelled`) with bounded deadline (`deadlineMs`); never self-approves |
| **Git-Data Replication & Worktree Lease** | Owns `acquireAndHoldWorktreeLease`, `CLOSE_LEASE_POLICY`, `replicateAndReleaseCcWorktreeLease`, `checkpointInflightWorkForConversation` | Exposes workspace quiesce/sync hook to control plane (`D7-09`) and handles multi-host Art. 17 erasure | Never holds `worktree_write_lease` DB credentials or direct `git-data` push credentials |

---

## 2. Symbol-Anchored Decomposition of `realSdkQueryFactory`

`apps/web-platform/server/cc-dispatcher.ts` › `realSdkQueryFactory` currently blends control-plane resolution, lease acquisition, MCP tool registration, egress-chain spawning, and local `sdkQuery(...)` invocation in one monolithic factory. Wave-1 (`D7-12`, building on `D7-09` and `D7-13`) splits it into three explicit phases without changing `soleur-go-runner.ts` › `QueryFactory` (`(args: QueryFactoryArgs) => Promise<Query>`):

### Phase A — Control-Plane Pre-Flight & Resolution (Remains on `web-1` / `web-2`)

Executed strictly before opening an executor session:

1. **Runtime readiness guards:** `assertShimEnforced()`, `requireModelRelay()`.
2. **Credential provenance & lease:** `resolveKeyOwnerThenLease(args.userId, args.userId, ...)` -> `lease.getAgentCredential()`. **Plaintext credentials never leave the control plane over `RemoteQueryInitMessage` (provider keys stay on the control plane or cross only to the trusted host-side relay/broker out-of-band).**
3. **Workspace & mode invariants (`#4767` / `ADR-044` / `ADR-113`):**
   - `resolveWorkspaceMode(args.persona)` (fails closed on invalid persona; `"support"` sets `runRepoLifecycle: false`, `sandboxWrite: "none"`, `cwd = pluginPath`).
   - `getFreshTenantClient(args.userId)` -> `resolveActiveWorkspace(args.userId, dispatchTenant)` -> fail-closed `WorkspaceNotReadyError` on DB error; emit `reportRepoResolverDivergence` on `resetFromClaim`.
4. **Parallel control-plane reads:** `fetchUserWorkspacePath`, `getUserServiceTokens` (used only to configure trusted broker allowlist, NEVER forwarded to executor), `resolveInstallationId`, `resolveBashAutonomous`, `resolveAutonomousAck`, `resolveIsWorkspaceOwner`, `readCurrentRepoUrlResult`, `getCurrentRepoStatus`, `resolveWebEgress`, `readStoredKbSyncHeld`, `loadConversationHistory`, and broker flag read.
5. **Control-plane MCP tool registration:** `soleurPlatformToolsForTests` composition (`buildNarrationTools`, `c4Tools`, `approvalTools`, `readTools`, `kbSemanticTools`, `buildCrmTools`) stays on the control plane; the executor proxies tool calls back via `tool_rpc` -> `tool_rpc_result`.
6. **Write-lease & telemetry registration:** `acquireAndHoldWorktreeLease` -> `registerCcWorktreeLease` (for `mode.runRepoLifecycle && isGitDataStoreEnabled()`), plus `createToolAttemptCollector` -> `registerCcToolAttemptCollector`.
7. **Sanitized `RemoteQueryInitMessage` assembly:** Built via `toRemoteQueryInitPayload(...)` in `apps/web-platform/server/executor-remote-query-contract.ts`, which drops all 5 closure sinks and validates/clones through Guard 1 (`serializeControlToExecutorMessage`) rejecting secret key names, secret value prefixes, non-plain prototypes, `.toJSON()` hooks, accessors, cycles, and unknown fields before leaving the control plane.

### Phase B — Trusted Executor Host Sidecar (`hel1` `cpx32`, Outside `runsc`)

1. **Workspace mount preparation (`D7-09`):** Mounts/syncs tenant workspace directory into the per-tenant `runsc` rootfs strictly matching the control-plane-resolved `workspaceId` (`#4767` invariant — executor NEVER re-resolves workspace membership or active workspace).
2. **`ADR-325` Egress-Chain & Broker Custody (`D7-11` / `D7-13`, Co-Located on Executor Host per `(r9)`):**
   - For entitled `command_center` sessions (`webEgressEntitled && mode.runRepoLifecycle`): runs the full `#11637` chain (`startBrokerChain` / `spawnEgressForwarder` / `armEgressForwarder` / per-session `iron-proxy` + per-session hook + per-session CA) co-located on the executor host sidecar outside `runsc`.
   - Writes only the zero-secret `GIT_ASKPASS` fixed-body helper and per-session CA bundle (`prepareBrokerSessionFiles`) into the tenant mount; tracks `brokerChain.generation` so `disposeEgressChain` and `releaseBrokerSessionCa` execute deterministically on `close` or container exit.
   - For OpenCode (`D7-11`): binds a per-tenant `soleur-opencode-broker` UDS (`UID 1002`, `0660`, verified via `SO_PEERCRED` + per-container socket path) into that tenant's `runsc` container only.
   - For Claude Code (`D7-13`): terminates the `ANTHROPIC_BASE_URL` relay on the trusted sidecar so the container holds zero real Anthropic keys.
3. **`runsc` Container Launch (`D7-09`):** Starts the tenant-scoped `runsc` container with `--network=none` (or single sidecar proxy veth governed by host `nftables` `SOLEUR-EGRESS-GW`), isolated `/proc`, `--cap-drop=ALL`, memory/PID/CPU cgroups, and `/workspace` bind mount.

### Phase C — Remote `Query` Adapter (`RemoteQuery` implementing `Query` on Control Plane)

`realSdkQueryFactory` returns a `RemoteQuery` object implementing the `@anthropic-ai/claude-agent-sdk` `Query` `AsyncGenerator` interface over the exact 15 wire frames implemented in `apps/web-platform/server/executor-remote-query-contract.ts`:

- **Outbound (`CONTROL_TO_EXECUTOR_TYPES`, 8 variants — `ControlToExecutorMessage`):**
  1. `init` (`RemoteQueryInitMessage`) — `attemptId`, required `persona` (`"command_center"` \| `"support"`), `workspaceId`, `userId`, `conversationId`, `cwd`, `pluginPath`, `systemPrompt`, optional `resumeSessionId`, `sessionId`, `routineAuthoring`, `crmLead`.
  2. `user_message` (`RemoteQueryUserMessage`) — `turnId`, `seq`, `text` (wrapped user message / leading `<prior-conversation>` replay block pushed from `inputQueue`).
  3. `approval_decision` (`RemoteQueryApprovalDecisionMessage`) — `requestId`, `gateKind` (`"review_gate"` \| `"disclosure"` \| `"cost_cap"` \| `"credential_vend"`), `decision` (`"allow"` \| `"deny"` \| `"timeout"` \| `"cancelled"`), optional `reason`, optional plain-record `metadata`.
  4. `tool_rpc_result` (`RemoteQueryToolRpcResultMessage`) — `requestId`, `ok`, optional `result`, optional `errorCode`, optional `errorMessage`, optional `isError` (control-plane result for `soleur_platform` MCP tools: `narrate`, `summarize`, `edit_c4_diagram`, `github_push_branch`, read-only GitHub tools, `kb_semantic_search`, `crm_*`).
  5. `ack_posture` (`RemoteQueryAckPostureMessage`) — `bashAutonomous` (`boolean`), `networkMode` (`"offline"` \| `"broker_hop"`), propagating mid-session autonomous-disclosure ack or web-egress revocation updates to the executor.
  6. `jwt_refresh` (`RemoteQueryJwtRefreshMessage`) — **strictly tokenless** lease-epoch/revocation signal `{ leaseEpoch, refreshNonce, expiresAt, revoked }` (carries ZERO JWTs or bearer tokens; Guard 1 rejects any JWT or `Bearer ` value on the wire).
  7. `interrupt` (`RemoteQueryInterruptMessage`) — `turnId`, `seq`, `reason` (propagates user stop, runaway breaker, or worktree lease loss `controller.abort(...)`).
  8. `close` (`RemoteQueryCloseMessage`) — `reason` (`RemoteQueryCloseReason` = `CloseQueryReason`), `graceMs` (explicit graceful teardown).
- **Inbound (`EXECUTOR_TO_CONTROL_TYPES`, 7 variants — `ExecutorToControlMessage`):**
  1. `sdk_message` (`RemoteQuerySdkMessage`) — `turnId`, plain-record `payload` (streamed `SDKMessage` frames consumed by `soleur-go-runner.ts`: `onText`, `onToolUse`, `onToolResult`, `onToolProgress`, `onResult`, `onTextTurnEnd`, and CLI auth-failure detection via `tapAgentAuthFailure`).
  2. `approval_request` (`RemoteQueryApprovalRequestMessage`) — `requestId`, `gateKind` (`REMOTE_QUERY_GATE_KINDS`), `toolName`, `summary`, `deadlineMs` (triggers control-plane `createCanUseTool` / `_ccBashGates` / `PendingPromptRegistry`).
  3. `tool_rpc` (`RemoteQueryToolRpcMessage`) — `requestId`, `toolName`, plain-record `args` (invokes control-plane `soleur_platform` MCP handler without exposing DB or GitHub credentials to the executor).
  4. `telemetry` (`RemoteQueryTelemetryMessage`) — `event`, plain-record `metrics` (e.g., `input_tokens`, `output_tokens`, `cache_read_input_tokens`, `tokenUsage`, runtime startup/liveness metrics).
  5. `session_id` (`RemoteQuerySessionIdMessage`) — `sdkSessionId` (feeds control-plane `onSessionIdCaptured`).
  6. `fatal` (`RemoteQueryFatalMessage`) — `code`, `message` (classified via `classifySandboxStartupError` or `SDK_STALE_RESUME_SESSION_ID` -> `onStaleResume`).
  7. `exit` (`RemoteQueryExitMessage`) — `exitCode`, `signal` (`string | null`) (terminal container/process exit frame).

*(Note: Transport-level keepalive/liveness framing, if needed below the JSON message layer, stays at the mTLS/WebSocket transport layer in `D7-09` rather than widening `executor.remote-query.v1`.)*

---

## 3. Mapping All 5 `QueryFactoryArgs` Closure Sinks

`apps/web-platform/server/soleur-go-runner.ts` › `QueryFactoryArgs` defines 5 closure sinks that `realSdkQueryFactory` invokes synchronously/inside its lease body. Because closures cannot cross a network boundary, `toRemoteQueryInitPayload()` strips all 5 and every sink stays strictly on the control plane:

| Closure Sink (`QueryFactoryArgs`) | Current Producer in `realSdkQueryFactory` | Control-Plane Ownership in `RemoteQuery` Split | Wire Exposure |
|---|---|---|---|
| `setDelegationContext` | Inside `resolveKeyOwnerThenLease` (`{ delegationId: lease.delegationId, callerUserId: lease.workspaceContextUserId }` per `DelegationContextSink`) | Invoked immediately on Control Plane inside `resolveKeyOwnerThenLease` BEFORE `init` is sent | **NONE** — never sent to executor |
| `setAuthScheme` | Immediately after `await lease.getAgentCredential()` (`"api_key"` \| `"oauth_token"`) | Invoked immediately on Control Plane after credential lease; runner enforces BYOK vs managed cap locally | **NONE** — never sent to executor |
| `setBashAutonomous` | After `resolveBashAutonomous(args.userId)` in Phase-A `Promise.all` | Invoked immediately on Control Plane after DB read; updates pushed via `ack_posture` (`bashAutonomous`, `networkMode`) | Boolean posture only (`ack_posture`) |
| `setReplayContext` | After `loadConversationHistory` cold-start rebuild | Invoked on Control Plane before pushing first `user_message` frame (which carries the formatted `<prior-conversation>` text block) | Only rendered conversation text in `user_message` (no DB handle) |
| `onResumeDropped` | When prefill guard or empty-history rebuild clears `resumeSessionId` | Invoked on Control Plane in Phase A before `init` is serialized (`resumeSessionId` omitted from `init`) | **NONE** — executor receives `resumeSessionId: undefined` |

---

## 4. Approval Timeout, Disconnect, Lease Ordering & Rollback Matrix

### 4.1 `CLOSE_LEASE_POLICY` & `handleCcCloseQuery` Teardown Ordering

`apps/web-platform/server/cc-dispatcher.ts` › `handleCcCloseQuery` is the single close chokepoint across `emitWorkflowEnded`, `reapIdle`, and `closeConversation`. Note that in `HEAD`, `handleCcCloseQuery` currently triggers `void replicateAndReleaseCcWorktreeLease(...)` and `void checkpointInflightWorkForConversation(...)` concurrently (fire-and-forget). In Wave-1 (`D7-12`), the split close hook MUST serialize container quiesce + checkpoint BEFORE git-data replication:

1. **Send `close` (`{ reason, graceMs }`) to executor** and await container write-quiesce up to `graceMs` (e.g., `3000ms`, or `0ms` if transport is already closed).
2. **Drain control-plane gates:** `cleanupCcBashGatesForConversation` aborts all pending `_ccBashGates` resolvers, revokes `getBashApprovalCache`, and clears `_ccAutonomousAckPosture`, `_ccSeccompArtifact`, `_ccRegisteredApprovalTools`, `_ccRegisteredReadTools`, `_ccRegisteredKbSemanticTools`, and `_ccHeldRefreshContext`.
3. **Teardown egress chain & session CA:** Executor host executes `teardownEgressForwarder` / `disposeEgressChain` and `releaseBrokerSessionCa` on `close` AND independently via host-side control-channel disconnect watchdog (so a control-plane crash never leaks an active credential injector).
4. **Flush telemetry:** `flushCcToolAttemptCollector` flushes the anonymous `tool_attempts` row on the control plane.
5. **Apply `CLOSE_LEASE_POLICY[reason]` (exhaustive over all 5 `CloseQueryReason` / `REMOTE_QUERY_CLOSE_REASONS` arms):**
   - `"disconnected"` -> `{ skipRelease: false, skipReplicate: false }`: quiesce container -> checkpoint uncommitted working tree (`checkpointInflightWorkForConversation`) -> replicate to `git-data` -> release lease.
   - `"stale-resume"` -> `{ skipRelease: true, skipReplicate: false }`: replicate delta, `detach()` lease heartbeat (keep map record so immediate cold retry re-acquires same-host keep-gen).
   - `"auth-failed"` -> `{ skipRelease: true, skipReplicate: false }`: replicate delta, `detach()` lease heartbeat for recovery retry.
   - `"workspace-recloned"` -> `{ skipRelease: true, skipReplicate: true }`: skip replication (fresh clone), `detach()` lease heartbeat.
   - `"installation-not-bound"` -> `{ skipRelease: false, skipReplicate: true }`: skip replication, release lease.
6. **Refresh held-files count:** `refreshHeldCount` runs fire-and-forget after user-visible completion.

### 4.2 Approval Timeout, Disconnect, and Factory-Throw Symmetry

- **Approval Timeout (`approval_request.deadlineMs`):** Control plane enforces the existing TTL on `_ccBashGates` / `PendingPromptRegistry`; on expiry it sends `approval_decision` (`decision: "timeout"`, `reason: "approval_timeout"`). Executor enforces its own independent `deadlineMs` timer so a lost control-plane response fails closed (`timeout` / deny) rather than wedging the container indefinitely.
- **Control-Channel / WebSocket Disconnect:**
  - Browser WS disconnect -> `soleur-go-runner.ts` grace timer -> `closeConversation(reason: "disconnected")` -> `handleCcCloseQuery` sends `close` and drains `_ccBashGates`.
  - Control-plane <-> Executor transport drop -> executor host watchdog stops in-flight `runsc` container after `10s` grace, disposes `ADR-325` egress chain + CA bundle, and frees container resources; control plane emits `fatal` / closes `ActiveQuery`, and releases `worktree_write_lease`.
- **Factory-Throw Rollback:** Any error between `acquireAndHoldWorktreeLease` and `RemoteQuery` registration in `activeQueries` MUST mirror the exact catch-block cleanup currently in `realSdkQueryFactory` (`releaseCcWorktreeLease`, executor `interrupt`/`close`, `teardownEgressForwarder`, `releaseBrokerSessionCa`, `flushCcToolAttemptCollector`, and deletion of all 6 `_cc*` module maps).

---

## 5. `#4767` CWD Invariants & Persona Containment

- **Single authoritative workspace resolution:** `resolveActiveWorkspace(args.userId, dispatchTenant)` runs ONCE on the control plane. The resolved `workspaceId` is a required non-empty field on `RemoteQueryInitMessage`.
- **Support persona (`persona === "support"`):** `mode.runRepoLifecycle === false` and `mode.sandboxWrite === "none"`. If routed to an executor, the container mounts ONLY the read-only baked plugin corpus (`pluginPath`), receives zero egress chain, zero installation ID, zero worktree lease, and pins `SUPPORT_EXTRA_DISALLOWED_TOOLS` + `SUPPORT_SKILLS_OPTION` (`["kb-search"]`). (Whether read-only `support` stays local or uses a read-only executor container is finalized in `D7-07` ADR `#9854` once `D7-03` `S1a` latency is measured.)
- **Command Center persona (`persona === "command_center"`):** `cwd` inside the `runsc` container maps deterministically to the bound workspace directory for `workspaceId`; `buildPdfGatedDirective` and `isPathInWorkspace` translate between control-plane logical workspace paths and container-local `/workspace` paths at the `RemoteQuery` boundary so `#3376` absolute-path Read contracts hold identically.

---

## 6. `.service-role-allowlist` Second-Bundle Import-Boundary Plan

`apps/web-platform/scripts/service-role-allowlist-gate.sh` raw-greps `apps/web-platform/server/**` for service-role client constructors. To guarantee the future executor daemon bundle can NEVER import control-plane DB/Supabase/Sentry/encryption code:

1. **Zero-dependency contract leaf (Done in Wave 0):** `apps/web-platform/server/executor-remote-query-contract.ts` uses strictly erasable TypeScript, named exports only, zero imports, zero Supabase/Sentry/encryption imports, and zero service-role constructor tokens (pinned by unit test in `test/executor-remote-query-contract.test.ts` and verified under stripped-env `/usr/bin/node`).
2. **Wave-1 package extraction & containment CI (`D7-09` & `D7-12`):** When the executor daemon lands:
   - Keep `executor-remote-query-contract.ts` as the single shared wire-contract module imported by both control-plane `RemoteQuery` (`D7-12`) and the executor supervisor (`D7-09`), enforced by a dedicated Vitest import-containment test mirroring `test/docker-context-import-containment.test.ts` and `test/repo-wide-containment.test.ts`, AND
   - Extend CI's containment gate in `D7-12` so no file reachable from the executor entrypoint may transitively import `lib/supabase/*`, `server/byok-*`, `server/encryption*`, or `.service-role-allowlist` entries.

---

## 7. `D7-01` Empirical Findings Feeding `D7-03` (`S1a`), `D7-07`–`D7-14`

The Wave-0 live `D7-01` probe (`evidence/d7-01-exact-image-probe-report.md`, image `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7`) directly shapes Wave-1 executor implementation:

1. **`G1` (Bun v1.4.4 `--tmpfs /proc` crash):** `/usr/local/bin/opencode` v2.5.1 aborts under `bwrap --tmpfs /proc` because Bun single-file binaries require `/proc/self/exe`. `D7-03` (`S1a` `runsc` canary) MUST verify `/usr/local/bin/opencode --version` and `opencode run --help` inside gVisor `runsc`'s isolated virtual `/proc` before approving `S1a` (`K1` kill-switch gate).
2. **`G3` (Missing `SO_PEERCRED` & shared `UID 1001`):** `D7-11` MUST bind one dedicated broker UDS per tenant container (with host-side `SO_PEERCRED` + socket-path-to-tenant binding) so two tenants can never share a broker socket.
3. **`G6` & `G7` (`roots.dataDir` writable + `seccomp-bwrap.json` allows `ptrace`/`process_vm_readv`):** Per-tenant `runsc` containers isolate both filesystem (`roots.dataDir` belongs strictly to that tenant's container) and kernel/process boundary (`ptrace` cannot cross `runsc` sentry instances into host or sibling tenants), verified end-to-end by the `D7-14` (`S6`) 2-tenant red-team gate.
