---
title: "S4 RemoteQuery Protocol Prototype & realSdkQueryFactory Split — Measured Results (#9846)"
status: complete
date: 2026-12-26
epic: 9842
issue: 9846
adr: ADR-355-tenant-sandboxed-executor-topology.md
---

# Stage 0 Spike S4 Results: RemoteQuery Protocol Prototype + `realSdkQueryFactory` Split Feasibility (`#9846`)

## Verdict: PASS

All five pre-run numeric pass/fail criteria locked in [ADR-355](../engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md) (CTO ruling T1, 2026-12-26) **passed on both `SocketpairTransport` and `FramedMtlsTransport`** with substantial margin, zero production file mutations, and zero unsplitable coupling blockers in `realSdkQueryFactory`.

**Epic `#9842` / `ADR-325` Flip Fact F2 impact:** The remotability half of Flip Fact F2 (`S4 #9846 passes`) is now **proven**. Next runtime gate is **S1a (`#9843`, gVisor `runsc` systrap canary)** after fixing S1a pre-run numeric criteria in `ADR-355`.

---

## 1. Measured Scoreboard vs. Pre-Run `ADR-355` Criteria (T1)

Captured from live Vitest execution (`./node_modules/.bin/vitest run test/remote-query-spike/ test/repo-wide-containment.test.ts` — 5 test files, 42/42 tests passed, `VITEST_RC=0`, `TSC_RC=0`, `ESLINT_RC=0`, Node `v26.15.1`, Vitest `4.1.12`, Linux x86_64):

| Criterion | Metric | `ADR-355` T1 Gate | Measured — `SocketpairTransport` (fd-3) | Measured — `FramedMtlsTransport` (TLS 1.3 mTLS) | Status |
|---|---|---|---|---|---|
| **S4-1** | Multi-turn `DispatchEvents` parity vs. in-process oracle (`createSoleurGoRunner`, Turn 1 + warm Turn 2 `queryReused: true`, `respondToToolUse`, auth-failure rewrite, `system:init` + `tapAgentAuthFailure`) | 100% exact structural equality; 0 dropped / reordered / mutated | **100% exact match** (`0` diffs across all callbacks) | **100% exact match** (`0` diffs across all callbacks) | **PASS** |
| **S4-2** | Collapsed approval round-trip latency (`100` sequential `canUseTool` / review-gate RPCs per transport) | Socketpair: `p95 <= 15 ms`, `max <= 50 ms`; mTLS: `p95 <= 30 ms`, `max <= 100 ms` | `samples=100`, `p50=2.394 ms`, **`p95=6.011 ms`**, **`max=33.756 ms`** | `samples=100`, `p50=0.954 ms`, **`p95=2.844 ms`**, **`max=45.627 ms`** | **PASS** |
| **S4-2 (sem)** | Approval invariants (`bashApprovalCache` hit, 2-gate DB ref-count, single-flight `autonomous_disclosure` + `verifyAutonomousAck` + `ack_posture`, `approval_cancel`, `egress_state`, forbidden executor `ack_posture`, duplicate `requestId`) | 100% green | **100% green** (`1` disclosure RPC for 2 concurrent calls; `0` parent RPCs on cache hit) | **100% green** (`1` disclosure RPC for 2 concurrent calls; `0` parent RPCs on cache hit) | **PASS** |
| **S4-3** | Slow-WS bounded backpressure (`2,000` large frames / `16.78 MiB` total, 3 × 150 ms consumer stalls) | Queue `<= 64 frames` & `<= 4 MiB`; post-GC `heapUsed` delta `<= 32 MiB`; `0` silent drops | `2,000/2,000` delivered (`0` drops); max queue **`64 frames / 574,848 B (0.55 MiB)`**; `616` credits; post-GC `heapUsed` delta **`1.12 MiB`** (`rss` delta `12.63 MiB`) | `2,000/2,000` delivered (`0` drops); max queue **`64 frames / 575,040 B (0.55 MiB)`**; `1,820` credits; post-GC `heapUsed` delta **`0.73 MiB`** (`rss` delta `0.50 MiB`) | **PASS** |
| **S4-3 (HoL)** | Live `approval_request` while `recvQueue` is 100% saturated (`queueFramesAtApproval=64`, `consumedAtApproval=0`) + rogue credit-ignoring peer fuse | Approval `< 30 ms`; rogue peer trips `ProtocolBackpressureViolationError` | **`8.808 ms`** (saturated `64/64`, `0` consumed); rogue fuse tripped | **`17.593 ms`** (saturated `64/64`, `0` consumed); rogue fuse tripped | **PASS** |
| **S4-4** | Crash equivalence (`SIGKILL`, unsolicited `SIGTERM`, half-closed `EOF` × 3 pending gates = 9 gates/transport) + Dual-Signal Precedence (`stale_resume`, `denied_jti`) + orderly `close()` | CLI-exit throw (`internal_error`); 100% gates cancelled `<= 500 ms` (`p95 <= 100 ms`); 0 leaked timers; orderly `close()` -> `{ done: true }` | `9/9` cancelled, **`p95=25 ms`**, **`max=25 ms`**; `stale_resume` cold re-dispatch + `denied_jti` (`session_revoked`) + orderly `close()` green | `9/9` cancelled, **`p95=15 ms`**, **`max=15 ms`**; `stale_resume` cold re-dispatch + `denied_jti` (`session_revoked`) + orderly `close()` green | **PASS** |
| **S4-5** | `realSdkQueryFactory` split feasibility & refined Stage-1 cc-path sizing | `<= 45 files`, `<= 5.5k LOC`, `0` unsplitable blockers, `#4767` + BYOK lease zeroization verified | **34 files / ~4,350 net LOC**, `0` unsplitable blockers; `factory-split.test.ts` (3/3) + `boundary-guard.test.ts` (6/6, 5-row mutation matrix) green | *(transport-independent)* | **PASS** |

Additional negative security & containment verifications passed:
- **Framing edge cases (`T-U1`):** byte-by-byte header splits, coalesced multi-frame chunks, zero-length reject, `> 4 MiB` pre-allocation reject, `encodeFrame` cap, latched `failed` state, fatal UTF-8 decode, `assertCleanEof()` on truncated EOF, `z.strictObject` unknown-key reject.
- **Claim auth & mTLS negative controls (`T-U2`, `T-I4`):** wrong secret (different length without `RangeError`), pre-claim `init`, wrong `protocolVersion`, missing client cert, wrong-CA client cert, `serverAuth` leaf presented as client cert, wrong `servername`, plus clean `drain(graceMs)` exit.
- **Boundary & repo guards:** `boundary-guard.test.ts` (Guard 1 Scans 1–3 + all 5 mutation rows), `test/repo-wide-containment.test.ts` (10/10), `test/eslint-config.test.ts` (15/15), `scripts/check-adr-ordinals.sh`, `plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts` (2/2), `plugins/soleur/test/c4-count-parity.test.sh` (13/13).

---

## 2. 14-Block `realSdkQueryFactory` Audit (`cc-dispatcher.ts:2516-4680`, 2,165 LOC)

Verified line-by-line against `apps/web-platform/server/cc-dispatcher.ts` on `2026-12-26` (total function span: lines `2516..4680`, **2,165 LOC**, up +805 LOC from the ~1,360 LOC figure estimated in Oct 2026):

| # | Block (Verified Line Range) | LOC | Target Owner | Cut Feasibility & Stage-1 Mechanism |
|---|---|---:|---|---|
| 1 | Shim enforcement & `requireModelRelay()` (`2516-2539`) | 24 | Control-Plane Prep | Stays in parent before any lease or executor launch. |
| 2 | `resolveKeyOwnerThenLease()` + `setDelegationContext` / `setAuthScheme` (`2540-2579`) | 40 | Control-Plane Prep | Prep-only lease window; binds opaque `credentialHandle` and zeroizes key buffer before `.next()`. Requires adding optional `preResolvedWorkspaceId?: string` to `server/byok-resolver.ts:190-196` (see Caveat 3). |
| 3 | `resolveWorkspaceMode(args.persona)` + `resolveActiveWorkspace()` + `egressEpochAtGrant` (`2580-2627`) | 48 | Control-Plane Prep | **Hoisted BEFORE Block 2** so `(mode, activeWorkspaceId)` is resolved once before opening the BYOK lease (closes `#4767` + `byok-resolver.ts:192` race; proven by `T-U3`). |
| 4 | Parallel workspace/token/ack/cold-start-history `Promise.all` (`2628-2747`) | 120 | Control-Plane Prep | Stays in parent; feeds immutable fields into `RemoteQueryInitPayload` and `setReplayContext` / `onResumeDropped`. |
| 5 | `evaluateRepoReadiness()` + member reset-to-empty guard (`2748-2780`) | 33 | Control-Plane Prep | Stays in parent; throws `RepoNotReadyError` / `WorkspaceNotReadyError` before spawning executor. |
| 6 | `autonomousAckAt` parsing (`NaN` fail-closed) + `autonomousAckPosture` cell + `setBashAutonomous` (`2781-2855`) | 75 | Bridge / Shared | Initial posture sent in `init.autonomousAckAtMs`; live updates pushed via parent-only `ack_posture` frame after `verifyAutonomousAck()`. |
| 7 | Worktree lease, self-heal, `ensureWorkspaceRepoCloned()`, & storage markers (`2856-3289`) | 434 | Control-Plane Prep (Stage 1) | Runs in parent before executor spawn on shared single-host LUKS mount; Stage 3 moves workspace bind into executor host supervisor (`S9 #9864`). |
| 8 | Approval grants (`ExecutionGrants`), `soleur_platform` MCP server (`createSdkMcpServer`), & tool registrars (`3290-3749`) | 460 | Bridge / Shared | `ExecutionGrants` **must stay in control plane**; Stage 1 exposes a thin `soleur_platform` MCP proxy inside executor forwarding write/grant-checked tool calls over `tool_rpc` (see Caveat 2). |
| 9 | `effectiveSystemPrompt` assembly (context reset, directives, held/merge-blocked lines, connected repo, KB semantic addendum) (`3750-3905`) | 156 | Control-Plane Prep | Assembled in parent; final immutable `systemPrompt` string shipped in `init`. |
| 10 | Askpass / env-cleanup prep + `ccDeps: CanUseToolDeps` (`canUseTool` + review-gate + autonomous disclosure + DB/WS/notify hooks) (`3906-4142`) | 237 | Bridge / Shared | Decision logic + `bashApprovalCache` + single-flight `autonomous_disclosure` run in executor; DB status (`waiting_for_user`/`active`), WS emit, offline notify, and `verifyAutonomousAck` stay in parent behind `approval_request` / `approval_decision` (proven by `T-I2`). |
| 11 | `buildAgentQueryOptions()` assembly + SDK hygiene (`4143-4210`) | 68 | Executor Query | Pure Phase-2 `constructExecutorQuery(init)` with zero DB/BYOK imports (proven by Guard 1 Scan 2). |
| 12 | `createToolAttemptCollector()` (`4211-4236`) | 26 | Bridge / Shared | Splits into pure executor counter + parent Supabase flush via reserved Stage-1 `telemetry` frame. |
| 13 | Egress chain / broker lifecycle (`brokerChain`, `egressChainNoticeHook`, `isEgressChainLive`) (`4237-4417`) | 181 | Bridge / Shared | Chain lifecycle stays in parent; live revocation/generation state pushed to executor via `egress_state` frame (proven by `T-I2`). |
| 14 | `tapAgentAuthFailure(sdkQuery(...))` + sandbox startup error classification + rollback (`4418-4680`) | 263 | Executor Query + Parent Wrapper | `sdkQuery()` runs inside executor; `ready` returns `authContext`; parent wraps `RemoteQuery` in-place with `tapAgentAuthFailure` (proven by `T-I1`) and maps startup/crash errors cleanly. |

**Partition summary across 2,165 LOC:**
- Pure Control-Plane Prep (blocks 1–5, 7, 9; noting block 7 stays parent-side in Stage 1): **855 LOC** (507 LOC core prep + 348 LOC repo self-heal/markers)
- Pure Executor Query Construction (blocks 11, 14 executor half): **~330–543 LOC** (zero Supabase/BYOK/cc-dispatcher imports)
- Bridge / Shared (blocks 6, 8, 10, 12, 13): **~980–1,115 LOC** (cleanly decomposed across `approval_request`, `ack_posture`, `egress_state`, and Stage-1 `tool_rpc` + `telemetry`)
- **Unsplitable coupling blockers:** **0**

---

## 3. Honest Caveats & Stage-1 Dependencies

1. **`ADR-354` Loopback Relay Pass-Through & Netns Gap (`#9845` S3 dependency):** Live `apps/web-platform/server/model-relay.ts` listens on `127.0.0.1` inside the web process and passes caller credentials through in HTTP headers. A gVisor/Kata sandbox in its own network namespace cannot reach `127.0.0.1`, and placing raw credentials inside the sandbox violates G5. S4 prototypes the opaque `credentialHandle` control-plane boundary with a zeroizable `StubControlPlaneRelay`, but Stage 1 requires **S3 (`#9845`)** to implement hop-side `credentialHandle -> api_key / oauth_token` swap reachable from the sandbox netns before claiming "Anthropic key never enters the sandbox."
2. **`ExecutionGrants` & `soleur_platform` MCP Proxy (`tool_rpc`) + Stage-3 Remote-FS Caveat:** Because `server/approval/grants.ts` (`ExecutionGrants`) is shared in-memory between `runApprovalGate` (writer) and `soleur_platform` handlers like `github_push_branch` (reader), `ExecutionGrants` must remain in the control plane behind a Stage-1 `tool_rpc` proxy so a compromised executor cannot forge grants. In Stage 1 (single-host shared LUKS mount), control-plane `soleur_platform` tools can still read the local workspace; in Stage 3 (remote executor hosts), workspace-reading tools (`github_push_branch`, `edit_c4_diagram`) must either run via remote git-data/executor-side verified helpers or read through the ADR-068 git-data plane.
3. **`byok-resolver.ts:190-196` Signature Addition:** Closing `#4767` in production requires adding an optional `preResolvedWorkspaceId?: string` argument to `resolveKeyOwnerThenLease` (`apps/web-platform/server/byok-resolver.ts:190-196`) so it reuses the single pre-lease `activeWorkspaceId` snapshot instead of calling `resolveCurrentWorkspaceId` a second time.
4. **`handleCcCloseQuery` Executor Quiesce Barrier:** Closing `RemoteQuery` sends `close` and returns synchronously from `query.close()`. Before `handleCcCloseQuery` invokes `replicateAndReleaseCcWorktreeLease` or `checkpointInflightWorkForConversation`, Stage 1 must await an explicit executor exit/quiesce barrier (with bounded `SIGKILL` escalation) so a still-exiting executor cannot race worktree replication.
5. **Latency Benchmark Environment Caveat:** S4 approval latency (`p95 = 6.011 ms` socketpair, `2.844 ms` mTLS) was measured over local Linux IPC / loopback without gVisor `runsc` syscall interception or cross-host RTT. S1a (`#9843`) and S2 (`#9844`) will measure the incremental gVisor/netns overhead against this baseline.

---

## 4. Refined Stage-1 cc-Path Size Estimate (vs. `ADR-355` S4-5 Gate)

| Area | Est. Files | Est. Net LOC | Notes |
|---|---:|---:|---|
| Protocol core (`protocol.ts`, `framing.ts`, `remote-query.ts`, `credit` + `approval` state machines) | 5 | ~1,150 | Direct production promotion of S4 core + `interrupt`/`jwt_refresh`/`tool_rpc`/`telemetry` |
| Dual transports (`socketpair` + `framed-mtls` + quiesce barrier) | 3 | ~550 | Reuses `server/egress-chain/x509.ts` and inherited fd-3 socketpair |
| Control-plane prep split (`cc-dispatcher.ts` refactor + `byok-resolver.ts` `preResolvedWorkspaceId` + `soleur_platform` `tool_rpc` proxy + `handleCcCloseQuery` barrier) | 7 | ~950 | Includes `toolAttemptCollector` split and `egress_state` hook |
| Executor entry + `executor-query.ts` + executor-side `canUseTool` / `bashApprovalCache` / `soleur_platform` client stub | 6 | ~800 | Strictly zero Supabase/BYOK imports (AST Guard 1 promoted to CI) |
| Unit, parity, backpressure, crash, & boundary-guard test suites + canary flag wiring | 13 | ~900 | Promotes S4 differential oracle + mutation-tested Guard 1 |
| **Total Refined Stage-1 cc-Path Estimate** | **34 files** | **~4,350 LOC** | **PASS** vs. `ADR-355` S4-5 ceiling (`<= 45 files`, `<= 5.5k LOC`) |
