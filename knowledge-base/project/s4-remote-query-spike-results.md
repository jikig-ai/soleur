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

All five pre-run numeric pass/fail criteria locked in [ADR-355](../engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md) (CTO ruling T1, 2026-12-26; post-review clarifications T1-r1 & T1-r2, 2026-12-26) **passed on both `SocketpairTransport` and `FramedMtlsTransport`** with substantial margin, zero production file mutations, and zero unsplitable coupling blockers in `realSdkQueryFactory`.

**Epic `#9842` / `ADR-325` Flip Fact F2 impact:** The remotability half of Flip Fact F2 (`S4 #9846 passes`) is now **proven**. Next runtime gate is **S1a (`#9843`, gVisor `runsc` systrap canary)** after fixing S1a pre-run numeric criteria in `ADR-355`.

---

## 1. Measured Scoreboard vs. Pre-Run `ADR-355` Criteria (T1, T1-r1, T1-r2)

Captured from live Vitest execution (`S4_BENCHMARK_LOG=1 ./node_modules/.bin/vitest run test/remote-query-spike/ test/repo-wide-containment.test.ts` — 5 test files, **63/63 tests passed**, `VITEST_RC=0`, `TSC_RC=0`, `ESLINT_RC=0`, Node `v26.15.1`, Vitest `4.1.12`, Linux x86_64):

| Criterion | Metric | `ADR-355` T1 / T1-r1 / T1-r2 Gate | Measured — `SocketpairTransport` (fd-3) | Measured — `FramedMtlsTransport` (TLS 1.3 mTLS) | Status |
|---|---|---|---|---|---|
| **S4-1** | Multi-turn `DispatchEvents` parity vs. in-process oracle (`createSoleurGoRunner`, Turn 1 + warm Turn 2 `queryReused: true`, `respondToToolUse`, `<synthetic>` `invalid_api_key` auth-failure rewrite firing `onAgentAuthFailure`, `system:init` + `tapAgentAuthFailure`) | 100% exact structural equality; 0 dropped / reordered / mutated | **100% exact match** (`0` diffs; `authFailures.length === 1`) | **100% exact match** (`0` diffs; `authFailures.length === 1`) | **PASS** |
| **S4-2** | Collapsed approval round-trip latency (`warmup=15` discarded + `100` sequential `canUseTool` / review-gate RPCs per transport) | Socketpair: `p95 <= 15 ms`, `max <= 50 ms`; mTLS: `p95 <= 30 ms`, `max <= 100 ms` | `samples=100`, `p50=0.841 ms`, **`p95=1.700 ms`**, **`max=3.180 ms`** | `samples=100`, `p50=1.033 ms`, **`p95=2.567 ms`**, **`max=3.727 ms`** | **PASS** |
| **S4-2 (sem)** | Approval invariants (`bashApprovalCache` hit, deterministic 2->1 DB ref-count proof `pendingApprovalsCount === 1`, single-flight `autonomous_disclosure` + 3rd-call cache hit + `verifyAutonomousAck` + `ack_posture` before `approval_decision`, `approval_cancel`, `egress_state`, forbidden executor `ack_posture`, duplicate `requestId`) | 100% green | **100% green** (`1` disclosure RPC for 3 calls; `0` parent RPCs on cache hit; exact `[T,F,T,F,T,F,T,F]`) | **100% green** (`1` disclosure RPC for 3 calls; `0` parent RPCs on cache hit; exact `[T,F,T,F,T,F,T,F]`) | **PASS** |
| **S4-3** | Slow-WS bounded backpressure (`2,000` large frames / `16.78 MiB` total, 3 × 150 ms consumer stalls) + `4 MiB` byte-cap (`32 × 320 KiB`) | Queue `<= 64 frames` & `<= 4 MiB`; post-GC `heapUsed + external` delta `<= 32 MiB` (T1-r2; `external` includes `arrayBuffers` in Node v26; `rss` observational); `0` silent drops | `2,000/2,000` (`0` drops); max queue **`64 frames / 575,040 B (0.55 MiB)`**; **`126`** batched credits; post-GC **`heapUsed + external` delta `3.02 MiB`** (`heapUsed` `1.12 MiB`, `arrayBuffers` `0.06 MiB`, obs. `rss` `17.25 MiB`); byte-cap: `32/32`, max **`13 frames / 4,166,197 B (3.97 MiB)`**, `8` credits | `2,000/2,000` (`0` drops); max queue **`64 frames / 575,040 B (0.55 MiB)`**; **`126`** batched credits; post-GC **`heapUsed + external` delta `1.52 MiB`** (`heapUsed` `0.70 MiB`, `arrayBuffers` `0.40 MiB`, obs. `rss` `0.00 MiB`); byte-cap: `32/32`, max **`13 frames / 4,166,197 B (3.97 MiB)`**, `8` credits | **PASS** |
| **S4-3 (HoL)** | Live `approval_request` while `recvQueue` is deterministically saturated (`queueFramesAtApproval=64`, `consumedAtApproval=0`) + rogue frame-cap & byte-cap peer fuses | Approval `< 30 ms`; both rogue peers trip `ProtocolBackpressureViolationError` | **`3.787 ms`** (saturated `64/64`, `0` consumed); both rogue fuses tripped | **`1.554 ms`** (saturated `64/64`, `0` consumed); both rogue fuses tripped | **PASS** |
| **S4-4** | Crash equivalence (`SIGKILL`, unsolicited `SIGTERM`, half-closed `EOF` × 3 pending gates = 9 gates/transport) + Dual-Signal Precedence (`stale_resume`, `denied_jti`) + orderly `close()` & genuine `drain()` | CLI-exit throw (`internal_error`); 100% gates cancelled `<= 500 ms` (`p95 <= 100 ms`); `activeTimersCount === 0`; orderly `close()` / `drain()` -> `{ done: true }` | `9/9` cancelled, **`p95=9 ms`**, **`max=9 ms`**, `0` leaked timers; `stale_resume` + `denied_jti` + `close()` + `drain()` green | `9/9` cancelled, **`p95=8 ms`**, **`max=8 ms`**, `0` leaked timers; `stale_resume` + `denied_jti` + `close()` + `drain()` green | **PASS** |
| **S4-5** | `realSdkQueryFactory` split feasibility & refined Stage-1 cc-path sizing | Production scope `<= 30 prod files`, `<= 5.5k net prod LOC` (T1-r1; test/fixture subtotal reported separately), `0` unsplitable blockers, `#4767` + BYOK lease zeroization verified | **21 prod files / ~3,850 net prod LOC** (test/fixture subtotal: 13 files / ~2,450 LOC; all-in: 34 files / ~6,300 LOC); `0` unsplitable blockers; `factory-split.test.ts` (4/4) + `boundary-guard.test.ts` (6/6, 5-row mutation matrix) green | *(transport-independent)* | **PASS** |

Additional negative security & containment verifications passed:
- **Framing edge cases (`T-U1`):** byte-by-byte header splits, coalesced multi-frame chunks, zero-length reject, `> 4 MiB` pre-allocation reject, single-allocation pre-cap `encodeFrame`, `MAX_QUEUED_CHUNKS` bound, latched `failed` state, fatal UTF-8 decode, `assertCleanEof()` on truncated EOF, `z.strictObject` unknown-key reject.
- **Claim auth & real `createFramedMtlsServer` negative controls (`T-U2`, `T-I4`):** wrong secret (different length without `RangeError`), pipelined brute-force `claim` rejected synchronously via `failFatal()` + `socket.pause()`, pre-claim non-`claim` frames rejected fail-closed, wrong `protocolVersion`, plus all 5 mTLS negative controls against the real `FramedMtlsTransport` server factory (missing client cert, wrong-CA client cert, `serverAuth` leaf presented as client cert, wrong `servername`, and valid `clientRoot`-signed leaf with a mismatched SHA-256 fingerprint), plus genuine `drain(graceMs)` clean exit (`exitCode === 0`, `activeTimersCount === 0`).
- **Boundary & repo guards:** `boundary-guard.test.ts` (Guard 1 Scans 1–3 with closed allowlists, `@/` normalization, type-only SDK check, evasive loader regex, non-spike `test/` barrel scan, and all 5 mutation rows), `test/repo-wide-containment.test.ts` (10/10), `test/eslint-config.test.ts` (15/15), `scripts/check-adr-ordinals.sh`, and `plugins/soleur/test/c4-count-parity.test.sh` (13/13).

---

## 2. 14-Block `realSdkQueryFactory` Audit (`cc-dispatcher.ts:2516-4680`, 2,165 LOC)

Verified line-by-line against `apps/web-platform/server/cc-dispatcher.ts` on `2026-12-26` (total function span: lines `2516..4680`, **2,165 LOC**, up +805 LOC from the ~1,360 LOC figure estimated in Oct 2026):

| # | Block (Verified Line Range) | LOC | Target Owner | Cut Feasibility & Stage-1 Mechanism |
|---|---|---:|---|---|
| 1 | Shim enforcement & `requireModelRelay()` (`2516-2539`) | 24 | Control-Plane Prep | Stays in parent before any lease or executor launch. |
| 2 | `resolveKeyOwnerThenLease()` + `setDelegationContext` / `setAuthScheme` (`2540-2579`) | 40 | Control-Plane Prep | Prep-only lease window wrapped in rollback `try/catch`; binds opaque `credentialHandle` and zeroizes key buffer on both normal exit and throw before `.next()`. Requires adding optional `preResolvedWorkspaceId?: string` to `server/byok-resolver.ts:154-196` (call site at `:185`; see Caveat 3). |
| 3 | `resolveWorkspaceMode(args.persona)` + `resolveActiveWorkspace()` + `egressEpochAtGrant` (`2580-2627`) | 48 | Control-Plane Prep | **Hoisted BEFORE Block 2** so `(mode, activeWorkspaceId)` is resolved once before opening the BYOK lease (closes `#4767` + `byok-resolver.ts:185` race; proven by `T-U3`). |
| 4 | Parallel workspace/token/ack/cold-start-history `Promise.all` (`2628-2747`) | 120 | Control-Plane Prep | Stays in parent; feeds immutable fields into `RemoteQueryInitPayload` and `setReplayContext` / `onResumeDropped` (and sets cold-start `<prior-conversation>` prompt reinforcement whenever `replayDelivered || hasReplayContext`). |
| 5 | `evaluateRepoReadiness()` + member reset-to-empty guard (`2748-2780`) | 33 | Control-Plane Prep | Stays in parent; throws `RepoNotReadyError` / `WorkspaceNotReadyError` before spawning executor. |
| 6 | `autonomousAckAt` parsing (`NaN` fail-closed) + `autonomousAckPosture` cell + `setBashAutonomous` (`2781-2855`) | 75 | Bridge / Shared | Raw `bashPolicy.bashAutonomous` passed to `setBashAutonomous`; initial posture sent in `init.autonomousAckAtMs`; live updates pushed via parent-only `ack_posture` frame BEFORE `approval_decision` after `verifyAutonomousAck()`. |
| 7 | Worktree self-heal / `ensureWorkspaceRepoCloned()` / storage markers (`2856-3254`, 399 LOC) + `resolveBrokerPosture()` & `generateInstallationToken()` (`3255-3289`, 35 LOC) | 434 | Control-Plane Prep (Stage 1) | Runs in parent before executor spawn on shared single-host LUKS mount; Stage 3 moves workspace bind into executor host supervisor (`S9 #9864`). |
| 8 | Approval grants (`ExecutionGrants`), `soleur_platform` MCP server (`createSdkMcpServer`), & tool registrars (`3290-3749`) | 460 | Bridge / Shared | `ExecutionGrants` **must stay in control plane**; Stage 1 exposes a thin `soleur_platform` MCP proxy inside executor forwarding write/grant-checked tool calls over `tool_rpc` (see Caveat 2). |
| 9 | `effectiveSystemPrompt` assembly (context reset, directives, held/merge-blocked lines, connected repo, KB semantic addendum) (`3750-3905`) | 156 | Control-Plane Prep | Assembled in parent; final immutable `systemPrompt` string shipped in `init`. |
| 10 | Askpass / env-cleanup prep + `ccDeps: CanUseToolDeps` (`canUseTool` + review-gate + autonomous disclosure + DB/WS/notify hooks) (`3906-4142`) | 237 | Bridge / Shared | Decision logic + `bashApprovalCache` + single-flight `autonomous_disclosure` run in executor; DB status (`waiting_for_user`/`active`), WS emit, offline notify, and `verifyAutonomousAck` stay in parent behind `approval_request` / `approval_decision` (proven by `T-I2`). |
| 11 | `acquireAndHoldWorktreeLease()` + `registerCcWorktreeLease()` (`4143-4210`) | 68 | Control-Plane Prep | Acquires and holds the parent-side worktree lease before invoking `sdkQuery` (paired with `handleCcCloseQuery` quiesce barrier on close; see Caveat 4). |
| 12 | `createToolAttemptCollector()` (`4211-4236`) | 26 | Bridge / Shared | Splits into pure executor counter + parent Supabase flush via reserved Stage-1 `telemetry` frame. |
| 13 | Egress chain / broker lifecycle (`brokerChain`, `egressChainNoticeHook`, `isEgressChainLive`) (`4237-4417`) | 181 | Bridge / Shared | Chain lifecycle stays in parent; live revocation/generation state pushed to executor via `egress_state` frame (proven by `T-I2`). |
| 14 | `tapAgentAuthFailure(sdkQuery(buildAgentQueryOptions(...)))` (`4418-4602`, 185 LOC) + `catch` startup error classification & rollback (`4603-4680`, 78 LOC) | 263 | Executor Query (185 LOC) + Control-Plane Prep (78 LOC) | `buildAgentQueryOptions(...)` + `sdkQuery()` run inside executor with zero DB/BYOK imports (proven by Guard 1 Scan 2); `ready` returns `authContext`; parent wraps `RemoteQuery` in-place with `tapAgentAuthFailure` (proven by `T-I1`) and executes rollback/startup error mapping on throw. |

**Exact partition sum across all 2,165 LOC (`1,001 + 979 + 185 = 2,165 LOC`):**
- **Control-Plane Prep** (Blocks 1–5, 7, 9, 11, and Block 14 rollback `4603-4680`): `24 + 40 + 48 + 120 + 33 + 434 + 156 + 68 + 78` = **1,001 LOC**
- **Bridge / Shared** (Blocks 6, 8, 10, 12, 13): `75 + 460 + 237 + 26 + 181` = **979 LOC** (cleanly decomposed across `approval_request`, `ack_posture`, `egress_state`, and Stage-1 `tool_rpc` + `telemetry`)
- **Executor Query Construction** (Block 14 `4418-4602` `buildAgentQueryOptions` + `sdkQuery` half): **185 LOC** (zero Supabase/BYOK/cc-dispatcher imports)
- **Unsplitable coupling blockers:** **0**

---

## 3. Honest Caveats & Stage-1 Dependencies

1. **`ADR-354` Loopback Relay Pass-Through & Netns Gap (`#9845` S3 dependency):** Live `apps/web-platform/server/model-relay.ts` listens on `127.0.0.1` inside the web process and passes caller credentials through in HTTP headers. A gVisor/Kata sandbox in its own network namespace cannot reach `127.0.0.1`, and placing raw credentials inside the sandbox violates G5. S4 prototypes the opaque `credentialHandle` control-plane boundary with a zeroizable `StubControlPlaneRelay`, but Stage 1 requires **S3 (`#9845`)** to implement hop-side `credentialHandle -> api_key / oauth_token` swap reachable from the sandbox netns before claiming "Anthropic key never enters the sandbox."
2. **`ExecutionGrants` & `soleur_platform` MCP Proxy (`tool_rpc`) + Stage-3 Remote-FS Caveat:** Because `server/approval/grants.ts` (`ExecutionGrants`) is shared in-memory between `runApprovalGate` (writer) and `soleur_platform` handlers like `github_push_branch` (reader), `ExecutionGrants` must remain in the control plane behind a Stage-1 `tool_rpc` proxy so a compromised executor cannot forge grants. In Stage 1 (single-host shared LUKS mount), control-plane `soleur_platform` tools can still read the local workspace; in Stage 3 (remote executor hosts), workspace-reading tools (`github_push_branch`, `edit_c4_diagram`) must either run via remote git-data/executor-side verified helpers or read through the ADR-068 git-data plane.
3. **`byok-resolver.ts:154-196` Signature Addition:** Closing `#4767` in production requires adding an optional `preResolvedWorkspaceId?: string` argument to `resolveKeyOwnerThenLease` (`apps/web-platform/server/byok-resolver.ts:154-196`, which currently calls `resolveCurrentWorkspaceId` at `:185`) so it reuses the single pre-lease `activeWorkspaceId` snapshot instead of re-reading the DB a second time.
4. **`handleCcCloseQuery` Executor Quiesce Barrier:** Closing `RemoteQuery` sends `close` and returns synchronously from `query.close()`. Before `handleCcCloseQuery` invokes `replicateAndReleaseCcWorktreeLease` or `checkpointInflightWorkForConversation`, Stage 1 must await an explicit executor exit/quiesce barrier (with bounded `SIGKILL` escalation) so a still-exiting executor cannot race worktree replication.
5. **Latency & RSS Benchmark Environment Caveats:** S4 approval latency (`p95 = 1.700 ms` socketpair, `2.567 ms` mTLS) was measured over local Linux IPC / loopback without gVisor `runsc` syscall interception or cross-host RTT; S1a (`#9843`) and S2 (`#9844`) will measure the incremental gVisor/netns overhead against this baseline. Observational `rss` deltas (`17.25 MiB` socketpair, `0.00 MiB` mTLS) are measured inside the shared Vitest worker process alongside V8 allocator page retention and are not an isolated parent-process RSS bound; per CTO T1-r2, S4-3 gates on post-GC `heapUsed + external <= 32 MiB`.

---

## 4. Refined Stage-1 cc-Path Size Estimate (vs. `ADR-355` S4-5 Gate & CTO T1-r1)

Per CTO clarification `T1-r1` (`2026-12-26`), S4-5 gates on **production code scope (`<= 30 prod files`, `<= 5.5k net prod LOC`, `0` unsplitable blockers)**, with test & fixture suites reported as a separate subtotal so honest test coverage is never penalized:

| Area | Scope | Est. Files | Est. Net LOC | Notes |
|---|---|---:|---:|---|
| Protocol core (`protocol.ts`, `framing.ts`, `remote-query.ts`, `credit` + `approval` state machines) | Production | 5 | ~1,300 | Direct production promotion of S4 core + `interrupt` / `jwt_refresh` / `tool_rpc` / `telemetry` |
| Dual transports (`socketpair` + `framed-mtls` + quiesce barrier) | Production | 3 | ~650 | Reuses `server/egress-chain/x509.ts` and inherited fd-3 socketpair |
| Control-plane prep split (`cc-dispatcher.ts` refactor + `byok-resolver.ts` `preResolvedWorkspaceId` + `soleur_platform` `tool_rpc` proxy + `handleCcCloseQuery` barrier) | Production | 7 | ~1,050 | Includes `toolAttemptCollector` split and `egress_state` hook |
| Executor entry + `executor-query.ts` + executor-side `canUseTool` / `bashApprovalCache` / `soleur_platform` client stub | Production | 6 | ~850 | Strictly zero Supabase/BYOK imports (AST Guard 1 promoted to CI) |
| **Production Code Subtotal (S4-5 Gate)** | **Production** | **21 files** | **~3,850 LOC** | **PASS** vs. `ADR-355` S4-5 ceiling (`<= 30 prod files`, `<= 5.5k net prod LOC`) |
| Unit, parity, backpressure, crash, factory-split, & boundary-guard test suites + fixtures + canary flag wiring tests | Test / Fixture | 13 | ~2,450 | Promotes S4 differential oracle + mutation-tested Guard 1 (reported separately per T1-r1) |
| **All-In Stage-1 cc-Path Estimate** | **Prod + Tests** | **34 files** | **~6,300 LOC** | Production cut well under cap; full test parity preserved |
