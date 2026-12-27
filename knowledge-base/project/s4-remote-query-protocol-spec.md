---
title: "S4 RemoteQuery Protocol Specification (Stage 0 Spike #9846)"
status: spike-verified
date: 2026-12-26
epic: 9842
issue: 9846
adr: ADR-355-tenant-sandboxed-executor-topology.md
---

# S4 RemoteQuery Protocol Specification

Normative wire-protocol, lifecycle, flow-control, approval-channel, and error-semantics specification produced by Stage 0 Spike S4 (`#9846`) under Epic `#9842`. Reference implementation and verification suites live under `apps/web-platform/test/remote-query-spike/` (quarantined outside `PRODUCTION_TREES`, verified by Guard 1).

## 1. Design Principles & Boundary Contract

1. **Drop-in `Query` Compatibility:** `RemoteQuery` implements the exact `Query` surface consumed by `apps/web-platform/server/soleur-go-runner.ts` (`AsyncGenerator<SDKMessage, void>` + `close()`, structurally `satisfies Query` with zero `as any` casts, non-frozen with configurable `[Symbol.asyncIterator]` so `tapAgentAuthFailure` can wrap it in place). The 29 unused SDK control methods throw `RemoteQueryUnsupportedMethodError` via shared `attachUnsupportedQueryMethods()` (Stage-1 extensions opt in explicitly).
2. **Transport Neutrality:** Core modules (`protocol.ts`, `framing.ts`, `remote-query.ts`) import zero transport, process, or control-plane database modules (enforced by Guard 1 closed package allowlist: runtime `node:crypto`, `zod`, `zod/v4`, and strictly type-only `@anthropic-ai/claude-agent-sdk`). One `RemoteQueryTransport` duplex contract binds both single-host and cluster transports unchanged.
3. **Strict Schema Validation (`AP-020`):** Every frame in both directions is validated with `z.strictObject(...)` (`zod/v4`). Executor-to-parent frames can **never** carry or assert control-plane identity or posture fields (`userId`, `workspaceId`, `conversationId`, `ack_posture`).
4. **Fail-Closed Framing & Security:** Zero-length headers, oversized headers (`> 4 MiB`), invalid UTF-8 sequences, truncated EOF streams, small-chunk floods (`MAX_QUEUED_CHUNKS = 8_192`), duplicate `requestId`s, per-session approval-request floods (`MAX_TOTAL_APPROVAL_REQUESTS = 1_024`), cross-kind approval responses, non-finite `ackPostureMs`, and credit-window violations all fail closed immediately.

## 2. Wire Framing

Every message on the duplex byte stream uses a 4-byte unsigned big-endian length prefix followed by a strict UTF-8 JSON object:

```text
+-------------------+---------------------------------------------+
| length (uint32BE) | UTF-8 JSON payload (1 .. 4,194,304 bytes)   |
+-------------------+---------------------------------------------+
```

- **Header parsing:** `Buffer.readUInt32BE(0)`. Reject `length === 0` (`ProtocolFrameError("zero_length")`) and `length > 4,194,304` (`ProtocolFrameError("frame_too_large")`) **before** allocating payload memory.
- **Outbound bound:** `encodeFrame()` enforces `0 < body.byteLength <= 4,194,304`.
- **Decoder hardening (`framing.ts`):** Uses a chunk queue bounded at `2 * (MAX_FRAME_BYTES + 4)` bytes (avoiding O(N^2) `Buffer.concat` copy storms), decodes UTF-8 with `new TextDecoder("utf-8", { fatal: true })`, permanently latches `failed = true` (discarding buffered bytes) on any framing error, and enforces `assertCleanEof()` on transport `end`/`close` (rejecting trailing partial bytes as `ProtocolFrameError("truncated_eof")`).

## 3. Protocol Messages (`protocolVersion: 1`)

### 3.1 Parent -> Executor Frames (`ParentToExecutorFrameSchema`)

| `type` | Fields (`z.strictObject`) | Semantics |
|---|---|---|
| `claim` | `protocolVersion` (positive int; worker verifies `=== 1` and returns `version_mismatch` otherwise), `sessionId`, `secret` (1..512 chars) | First frame after connect; authenticates session against `stdin`-delivered SHA-256 verifier using `crypto.timingSafeEqual` (32 bytes vs 32 bytes — no length oracle or `RangeError`). Failure latches `CLOSING` synchronously before awaiting I/O to block pipelined brute-force. |
| `init` | `payload: RemoteQueryInitPayload` | Sent once after `claim_ack`. Carries immutable `sessionId` (must match `claim.sessionId`), `conversationId`, `persona`, `workspaceId`, `resolvedCwd`, `systemPrompt`, optional `resumeSessionId`, opaque `credentialHandle`, `authScheme`, `bashAutonomous`, `autonomousAckAtMs`, `sdkHygiene`, `initialCreditFrames` (`1..64`), `initialCreditBytes` (`1024..4 MiB`). *(Spike-only optional `scenario`/`scenarioConfig` fields are stripped in Stage 1.)* **Never carries plaintext Anthropic or GitHub keys.** |
| `user_message` | `seq`, `message` | Streams each `SDKUserMessage` from `QueryFactoryArgs.prompt` (Turn 1, warm Turn 2+, and `respondToToolUse` `tool_result` frames). |
| `input_eof` | *(none)* | Signals clean end of `prompt` `AsyncIterable`. |
| `approval_decision` | `requestId`, `kind`, `decision ("allow" \| "deny")`, optional `selectedOption`, `grantPrefix`, `ackPostureMs`, `reason` | Single-use decision matching `approval_request.requestId` and `kind`. Late decisions for already-cancelled/settled requests are idempotent no-ops. |
| `ack_posture` | `ackPostureMs` (finite positive) | Parent-authoritative live update of autonomous-Bash acknowledgment posture after `verifyAutonomousAck()` passes. |
| `egress_state` | `epoch`, `chainLive`, `revoked`, optional `reason` | Pushes live `ADR-325` forwarder/broker revocation and chain-status updates to executor `SandboxNetworkAccess` / notice hooks. |
| `credit` | `addFrames` (`1..64`), `addBytes` (`1..4 MiB`) | Replenishes executor `sdk_message` send credits (protocol-layer flow control). |
| `drain` | `graceMs` (`10..60000`) | Requests graceful session drain: executor rejects new `user_message`s, finishes in-flight work up to `graceMs`, emits `exit(0, "drained")`, and exits. |
| `close` | optional `reason` | Orderly parent abort; parent flushes `close` (up to 100 ms grace before destroying transport and escalating `SIGTERM -> SIGKILL`) and executor flushes `exit(0, "closed")` within 150 ms cap. |

### 3.2 Executor -> Parent Frames (`ExecutorToParentFrameSchema`)

| `type` | Fields (`z.strictObject`) | Semantics |
|---|---|---|
| `claim_ack` | `protocolVersion: 1`, `workerPid` | Confirms `claim` accepted; transitions worker `PARKED -> CLAIMED` and parent `CLAIMING -> INITIALIZING`. |
| `ready` | `authContext` (`runner: "legacy" \| "cc-soleur-go"`, ...), `hygieneVerified` | Confirms `constructExecutorQuery(init)` succeeded; parent resolves `createRemoteQuery` (`READY`) and can wrap `RemoteQuery` with `tapAgentAuthFailure`. |
| `sdk_message` | `seq` (strictly monotonic from `0`), `message` (`{ type: string, ... }`) | Credit-gated stream of raw `SDKMessage` objects (`system:init`, `assistant`, `user` with `tool_use_result`, `tool_progress`, `result`). Worker fails closed (`protocol_error`) if a single frame exceeds `init.initialCreditBytes`. |
| `approval_request` | `requestId`, `kind ("review" \| "autonomous_disclosure" \| "durable_approval")`, `toolName`, optional `command`, `summary`, `options` (`1..16`, `<= 256` chars), `timeoutMs` | Unblocked control frame requesting parent-mediated user approval / DB `waiting_for_user` transition / offline notification. |
| `approval_cancel` | `requestId`, `reason` | Executor-initiated cancellation (e.g., local timeout or SDK abort) releasing parent pending card and ref-count. |
| `fatal` | `code`, `message` | Structured terminal failure (`auth_failed`, `version_mismatch`, `protocol_error`, `stale_resume`, `runtime_auth_denied_jti`, `sdk_error`, `internal_error`). |
| `exit` | `code`, `reason ("completed" \| "closed" \| "drained" \| "sigterm" \| "fatal")` | Final worker exit notification. |

### 3.3 Reserved Stage-1 Extensions (Not Emitted in S4 Runtime Schemas)

The following message types are reserved for Stage 1 / Stage 2 (`ADR-355`) and deliberately excluded from S4 `z.strictObject` schemas so zero unexercised runtime surface ships in Stage 0:

- `jwt_refresh` (`Parent -> Executor`): Out-of-band tenant JWT rotation for long-running sessions when the user is offline (`#9845`).
- `interrupt` (`Parent -> Executor`): Cooperative turn interruption mapping `Query.interrupt()`.
- `tool_rpc` / `tool_rpc_result` (`Executor <-> Parent`): Thin proxy for control-plane-owned `soleur_platform` MCP tools (`github_push_branch`, `ExecutionGrants` lookup/consume, `edit_c4_diagram`) so an untrusted executor never holds or forges approval grants.
- `telemetry` (`Executor -> Parent`): Structured executor-side `toolAttemptCollector` counts flushed by the parent into Supabase.

## 4. State Machines & Managed Agents Worker Lifecycle

### 4.1 Parent (`remote-query.ts`)

```text
CONNECTING -> CLAIMING -> INITIALIZING -> READY -> (DRAINING | CLOSING) -> (CLOSED | FAILED)
```

- Handshake (`CONNECTING -> CLAIMING -> INITIALIZING -> READY`) is awaited **inside `QueryFactory`** (`handshakeTimeoutMs = 10_000 ms`, `.unref()`'d) so auth, version, or spawn failures stay attributed to `op: "queryFactory"` and tear down child + transport + relay handle before throwing.
- Once `READY`, a supervised background `pumpPrompt(args.prompt)` loop forwards `user_message`s (Turn 1, warm Turn 2+, `respondToToolUse`) and emits `input_eof` on clean prompt completion, absorbing post-close write errors cleanly.
- Single idempotent `terminate(outcome)` chokepoint cancels 100% of `pendingApprovals`, clears all `.unref()`'d timers, detaches parent registries synchronously with an **instance-identity guard** (`registry.get(id) === thisHandle`), destroys the transport, and runs a `.unref()`'d `SIGTERM -> 500 ms SIGKILL` child reaper.

### 4.2 Executor Worker (`executor-worker.ts`)

```text
PARKED (5s idle timeout) -> CLAIMED -> READY -> (DRAINING | CLOSING) -> EXITED
```

- Bootstrap configuration (`expectedSecretSha256`, `transportMode`, optional `mtls` PEMs) arrives as **one JSON line on inherited `stdin`**, followed by `stdin` EOF — **never** via `argv` or environment variables (protecting `/proc/<pid>/cmdline` and `/proc/<pid>/environ`, Threat T2).
- Any non-`claim` frame while `PARKED`, any duplicate `claim` after `CLAIMED`, any `protocolVersion !== 1`, or any secret mismatch emits `fatal` and exits non-zero.
- `SIGTERM` triggers a 150 ms flush-capped `exit(143, "sigterm")` before terminating.

## 5. Dual-Transport Bindings (`transports.ts`)

Both adapters share one `createDuplexTransport(socket)` wrapper (`allowHalfOpen: false`, non-async `'data'` listener, `drain` raced against `close`/`error`, `assertCleanEof()` on `'end'`):

1. **`SocketpairTransport` (Single-Host / Supervisor):** Spawns the executor with `stdio: ["pipe", "ignore", "pipe", "pipe"]` (`fd 3` is a kernel-inherited anonymous `AF_UNIX` `socketpair(2)`). Zero temp directories, zero filesystem socket paths (honoring Spec G2), zero orphan socket files after `SIGKILL`.
2. **`FramedMtlsTransport` (k3s / Remote Executor Host):** Mints **two separate** ephemeral ECDSA P-256 roots per session (`@/server/egress-chain/x509` `mintRoot`/`mintLeaf`): `serverRoot` signing `serverLeaf` (`dnsNames: ["localhost"]`, EKU `serverAuth`) and `clientRoot` signing `clientLeaf` (EKU `clientAuth`). Server enforces `minVersion/maxVersion: "TLSv1.3"`, `requestCert: true`, `rejectUnauthorized: true`, peer `X509Certificate.fingerprint256 === expectedClientFingerprint256`, single-shot `server.close()` on first valid peer, and silent destruction of stray `tlsClientError` sockets. Client enforces TLS 1.3 + `servername: "localhost"` + `rejectUnauthorized: true`.

## 6. Credit-Based Backpressure (Zero Control-Plane Deadlock)

Raw `socket.pause()` on a single duplex stream causes head-of-line deadlock between slow-WebSocket `sdk_message` buffering and live `approval_request` / `fatal` / `exit` frames. Instead:

- `init` grants `initialCreditFrames = 64` and `initialCreditBytes = 4 MiB` for **`sdk_message` frames only**.
- Executor decrements credits before sending each `sdk_message` and awaits `{ type: "credit", addFrames, addBytes }` when `creditFrames < 1 || creditBytes < encodedBodyBytes`, keeping socket reads and outbound control frames (`approval_request`, `approval_cancel`, `fatal`, `exit`) 100% unblocked.
- Parent buffers unread `sdk_message` frames in `recvQueue` without pausing the socket, replenishing credits in batches once consumed frames reach `>= 16` or consumed bytes reach `>= 1 MiB` (plus a single coalesced 15 ms `.unref()`'d idle flush timer for small bursts so steady-state credit traffic stays batched without stalling single large frames).
- **Fail-closed fuse:** If a rogue or buggy peer ignores credits and pushes `recvQueue` past `64 frames` or `4 MiB`, parent immediately terminates with `ProtocolBackpressureViolationError` and destroys the transport.

## 7. Collapsed Approvals & Live Posture

- `pendingApprovals` (`MAX_PENDING_APPROVALS = 16`, `seenRequestIds` duplicate guard capped at `MAX_TOTAL_APPROVAL_REQUESTS = 1_024` per session) ref-counts active gates: `0 -> 1` transitions conversation status to `"waiting_for_user"` + `notifyAwaitingUser(true)`; `1 -> 0` (while `READY`) restores `"active"` under `StatusGuard { onlyIfStatusIn: ["waiting_for_user"] }` + `notifyAwaitingUser(false)`.
- `bashApprovalCache` runs in the executor (matching prefix hits require 0 parent RPCs).
- Concurrent un-acked autonomous Bash calls coalesce onto one single-flight `inFlightDisclosurePromise` in the executor; parent runs `verifyAutonomousAck()`, enforces `Number.isFinite(ackPostureMs) && ackPostureMs > 0`, and emits `ack_posture` **before** `approval_decision("allow", ackPostureMs)` (and the worker also applies `ackPostureMs` from `approval_decision` directly, eliminating cross-frame ordering races).
- Every approval timeout is clamped to `[1_000, 300_000]` ms with a `.unref()`'d fallback timer (`clamped + 5_000 ms`).

## 8. Crash Equivalence, Error Fidelity, & Quiesce Barrier

| Event | `RemoteQuery` Iterator Outcome | Pending Gates |
|---|---|---|
| Orderly `close()` (incl. `startEntry.cancelled` before `.next()` or `for await` `break`) | Resolves `{ value: undefined, done: true }` (never throws, avoiding spurious Sentry errors at `soleur-go-runner.ts:3248`) | Cancelled cleanly |
| Caller `drain(graceMs)` | Drains in-flight turn -> resolves `{ done: true }` | Cancelled on exit |
| `SIGKILL`, abrupt/half-closed EOF, unsolicited `exit(sigterm)` | Rejects with `RemoteQueryCliExitError` (`onWorkflowEnded({ status: "internal_error" })`) | 100% cancelled `<= 500 ms` |
| `fatal("stale_resume")` (with `init.resumeSessionId`) + `exit(1)` | Dual-Signal Precedence (`exitFlushGraceMs = 75 ms` `.unref()`'d): buffered `fatal` wins -> throws `SDK_STALE_RESUME_SESSION_ID` -> `onStaleResume` cold re-dispatch | Cancelled cleanly; instance-identity guard prevents Executor #1 from clobbering Executor #2 |
| `fatal("runtime_auth_denied_jti")` + `exit(1)` | Buffered `fatal` wins -> caller's `mapFatalError` returns `RuntimeAuthError("denied_jti", msg)` -> `onWorkflowEnded({ status: "session_revoked" })` | Cancelled cleanly |

**Stage-1 Quiesce Barrier (`handleCcCloseQuery`):** In Stage 1, `handleCcCloseQuery` must await an explicit executor exit/quiesce barrier (bounded by `sigkillGraceMs` escalation) **before** calling `replicateAndReleaseCcWorktreeLease` or `checkpointInflightWorkForConversation`, ensuring a terminating executor cannot mutate workspace files mid-replication.

## 9. Multi-Tenant SDK Hygiene & `ADR-354` Invariants

`executor-query.ts::constructExecutorQuery(init)` enforces:
- `settingSources: []` (blocks project `.claude/settings.json` pre-approvals);
- Per-tenant `CLAUDE_CONFIG_DIR` isolated under workspace/session scope;
- `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`;
- `CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING=1` and `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000` (`ADR-354` custom-base-URL invariants);
- Immutable `cwd === init.resolvedCwd` (never re-resolved inside executor);
- Explicit `allowedTools` / `disallowedTools` driven by `WorkspaceMode` (`support` vs `command_center`);
- Opaque `SOLEUR_EXECUTOR_CREDENTIAL_HANDLE` only (zero plaintext `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN`).
