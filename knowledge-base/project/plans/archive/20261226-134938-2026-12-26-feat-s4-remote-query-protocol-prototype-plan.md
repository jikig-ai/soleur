---
title: "feat: Stage 0 Spike S4 — RemoteQuery protocol prototype + realSdkQueryFactory split feasibility"
type: feat
date: 2026-12-26
slug: feat-s4-remote-query-protocol-prototype
branch: feat-one-shot-9846-s4-remote-query-spike
issue: 9846
closes: 9846
lane: cross-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: none
---

# feat: Stage 0 Spike S4 — RemoteQuery protocol prototype + realSdkQueryFactory split feasibility

## Enhancement Summary

**Deepened on:** 2026-12-26
**Sections enhanced:** 11 (Overview, Research Reconciliation, Research Insights, Technical Approach, Files to Create, ADR/C4, Encryption Posture, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Risks & Mitigations)
**Review & research agents used:** `research` (Codebase & Learnings Analyst), `soleur:engineering:cto` (binding technical rulings T1–T5), `soleur:engineering:review:typescript-reviewer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:security-sentinel` (incl. §4.45 verify-the-negative pass), `soleur:product:spec-flow-analyzer`.

### Key Improvements

1. **Eliminated head-of-line backpressure deadlock (`credit` flow control):** Replaced raw `socket.pause()` on full `recvQueue` with protocol-layer credit-based flow control (`{ type: "credit", addFrames, addBytes }`) scoped strictly to `sdk_message` frames (`64 frames / 4 MiB` window). The duplex socket stays unpaused so `approval_request`, `approval_cancel`, `fatal`, and `exit` never stall or deadlock behind slow-WS data frames, while a fail-closed parent fuse (`ProtocolBackpressureViolationError`) still bounds memory against a credit-ignoring peer.
2. **Closed 6 mechanical compile/runtime/security defects before coding:**
   - Resolved Guard 1 vs `RuntimeAuthError` (`@/lib/supabase/tenant`) via injectable `mapFatalError` and fixed the reversed constructor order (`new RuntimeAuthError("denied_jti", message)` per `lib/supabase/tenant.ts:110-114`).
   - Made `RemoteQuery` structurally `satisfies Query` with zero `as any` casts using a real `async function*` + typed `Promise<never>` helper for the 28 unused SDK control methods, kept non-frozen so `tapAgentAuthFailure` can wrap `[Symbol.asyncIterator]`.
   - Switched worker spawn from bare `node` (breaks on extensionless TS imports vs `TS5097`) to already-installed `tsx` (`--import tsx`), with SHA-256 `claim` secret verifier delivered over inherited `stdin` (never `argv` or `env`).
   - Upgraded `SocketpairTransport` to Node's repo-proven inherited fd-3 anonymous socketpair (`stdio[3] = "pipe"`, `new net.Socket({ fd: 3 })` per `server/egress-chain.ts:1371`, honoring Spec G2's no-filesystem-socket rule) and hardened `FramedMtlsTransport` with separate ephemeral `serverRoot`/`clientRoot`, `requestCert: true`, `dnsNames: ["localhost"]` + `servername: "localhost"`, and peer fingerprint verification.
   - Split the factory-split prototype into `control-plane-prep.ts` and pure `executor-query.ts` (reused by `executor-worker.ts`) so Guard 1 AST-proves zero Supabase/BYOK imports in executor query construction, and fixed Guard 1 to check `moduleEdges` against a closed package allowlist (`importClosure` skips external packages at `source-scan.ts:582-583`).
   - Replaced `2,000 × 5 ms` (exceeds `vitest.config.ts:56` `testTimeout: 16_000`) with burst-stall backpressure (`< 2 s`/transport) and added `v8.setFlagsFromString("--expose_gc")` helper since `vitest.config.ts` does not pass `--expose-gc`.
3. **Hardened protocol state machines & ADR-355 accuracy:** Added Dual-Signal Precedence (`exitFlushGraceMs = 75 ms`) for child-exit vs buffered `fatal` races, orderly `close()` resolving `.next()` `{ done: true }` (avoiding spurious Sentry errors at `soleur-go-runner.ts:3227`), unsolicited `exit(sigterm)` throwing CLI-exit error, `pendingApprovals` ref-count + `approval_cancel` + single-flight `autonomous_disclosure` coalescing, warm 2-turn reuse + `onStaleResume` instance-identity guard, and full `ADR-325` Flip Fact F2 / Pass-2 / `ADR-354` alignment in `ADR-355`.

### New Considerations Discovered

- `eslint.config.mjs:108-111` has no `caughtErrorsIgnorePattern` (`catch (_err)` trips `@typescript-eslint/no-unused-vars` and fails `eslint-config.test.ts`); all spike files must use binding-less `catch { /* reason */ }` and avoid yield-less `async function*` (`require-yield` ratchet).
- `server/egress-chain/x509.ts:185-204` (`mintLeaf`) encodes `dNSName` SANs only (`0x82`), never `iPAddress` (`0x87`); loopback mTLS must mint `["localhost"]` and pass `servername: "localhost"`.
- `ADR-354` (`server/model-relay.ts`) binds `127.0.0.1` and passes caller credentials through in headers; Stage 1 needs both sandbox-netns bridging and S3 (`#9845`) hop-side swap for `api_key` and `oauth_token` schemes.
- `server/approval/grants.ts` (`ExecutionGrants`) must remain in the control plane behind a thin `soleur_platform` MCP proxy (`tool_rpc`) in Stage 1 so an untrusted executor cannot forge approval grants.

*(Note: branch `knowledge-base/project/specs/feat-one-shot-9846-s4-remote-query-spike/spec.md` is absent — Epic `#9842` spec is archived — so `lane: cross-domain` is carried forward from Epic `#9842` / TR2 fail-closed default.)*

---

## Overview

Execute Stage 0 Spike S4 (`#9846`) under Epic `#9842` (per-tenant sandboxed executor topology) without modifying any live production execution path:

1. **Pre-run ADR Draft (`#9854`, provisional `ADR-355`):** Author `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, no `adr:` frontmatter key, keeping `#9854` open until S1–S6 report) **before** running the S4 spike, fixing binding pre-run numeric pass/fail criteria for S4 (CTO ruling T1) and reserved Stage-0 criteria tables for S0–S6, `ADR-325` Flip Fact F2 / Pass-2 / `ADR-354` alignment, threat model T1–T13 + accepted residuals, `#9773` deferral accounting, Nomad/k8s & sustained-concurrency triggers, TR5/NG10 fallback rung spec, NFR/Principle alignment, and verified ADR cross-references amending ADR-068 §8 and ADR-075 Option B.
2. **Runtime-Neutral `RemoteQuery` Prototype:** Build a self-contained prototype under `apps/web-platform/test/remote-query-spike/` implementing the `Query` surface `apps/web-platform/server/soleur-go-runner.ts` consumes (`AsyncGenerator<SDKMessage, void>` + `close()`, `satisfies Query` with zero `as any`), plugged via `QueryFactoryArgs`, with approvals collapsed into one `approval_request` / `approval_decision` (+ `approval_cancel` / `ack_posture` / `egress_state`) channel, evaluated over **both** an inherited fd-3 anonymous socketpair (`SocketpairTransport`) and a framed TLS 1.3 mutual-TLS loopback transport (`FramedMtlsTransport`) modeling the Anthropic Managed Agents worker lifecycle (claim, SHA-256 verified per-session secret, drain/reclaim, SIGTERM teardown, multi-tenant SDK hygiene).
3. **Behavioral Parity, Round-Trip, Crash, & Backpressure Verification:** Replay a recorded multi-turn `SDKMessage` stream (including warm Turn 2 reuse & `respondToToolUse`) through the real `createSoleurGoRunner` (differential parity vs in-process `Query` oracle), execute `canUseTool` + review-gate round trips (including `bashApprovalCache` hit in executor, concurrent multi-gate ref-counting, `autonomous_disclosure` single-flight coalescing + `verifyAutonomousAck` + `ack_posture`), map executor SIGKILL/crash/unsolicited-SIGTERM to a CLI-exit-equivalent iterator throw with immediate cancellation of pending approval gates, and prove bounded credit-based backpressure under a slow WebSocket client without head-of-line blocking `approval_request`.
4. **`realSdkQueryFactory` Split Audit & Prototype:** Audit all 14 blocks (2,165 LOC at `apps/web-platform/server/cc-dispatcher.ts:2516-4680`) and prototype the two-phase cut (`control-plane-prep.ts` vs pure `executor-query.ts`), explicitly closing `#4767` + `byok-resolver` cwd/workspace divergence and verifying BYOK lease-closure ordering around `setDelegationContext` and `setAuthScheme`.
5. **Deliverables under `knowledge-base/project/`:** Publish the normative S4 protocol specification (`knowledge-base/project/s4-remote-query-protocol-spec.md`) and the measured benchmark/parity results + refined Stage-1 LOC/file estimate (`knowledge-base/project/s4-remote-query-spike-results.md`).

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue Claim | Codebase Reality (verified 2026-12-26) | Plan Response |
|---|---|---|
| Brief cited `apps/web-platform/lib/agent/agent-runner.ts` as the `realSdkQueryFactory` host. | `apps/web-platform/lib/agent/agent-runner.ts` does not exist. `realSdkQueryFactory` lives in `apps/web-platform/server/cc-dispatcher.ts:2516-4680`; `QueryFactoryArgs` / `QueryFactory` / `createSoleurGoRunner` live in `apps/web-platform/server/soleur-go-runner.ts:1199-1305`; `apps/web-platform/server/agent-runner.ts` is the legacy runner. | Target `server/cc-dispatcher.ts` and `server/soleur-go-runner.ts` accurately across `ADR-355`, the prototype, the split audit, and the protocol spec. |
| Issue `#9846` and spec FR5 cite `realSdkQueryFactory` as ~1,360 LOC (as of Oct 2026) and Stage-1 cc-path estimate as 25–35 files / 2.5–4k LOC. | `realSdkQueryFactory` (`apps/web-platform/server/cc-dispatcher.ts:2516-4680`) is now **2,165 LOC** (+805 LOC growth from credential-broker B-1/B-11, ADR-309 approval grants, stale-resume history rebuild, support persona, KB semantic search, and held-files lines). 51.5% (1,115 LOC) is bridge/shared state entangled across parent DB/WS and executor FS/MCP. | CTO ruling T1 scales the Stage-1 pass gate in `ADR-355` to `<= 45 files` and `<= 5.5k LOC` with zero unsplitable coupling blockers; Phase 4 audits all 14 blocks and derives the refined Stage-1 estimate from actual line counts. |
| Spec G5 / FR4 assumed a header-injecting `ANTHROPIC_BASE_URL` proxy; `ADR-354` landed 2026-12-23. | `ADR-354` (`apps/web-platform/server/model-relay.ts:1-6,163,220-232`) binds `127.0.0.1` inside the web process, passes caller credentials through in headers (holds no credential), and pins custom-base-URL env invariants (`CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING=1`, `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000`). | CTO ruling T3 + Arch §1.2: S4 prototypes an opaque `credentialHandle` bound to a stubbed control-plane relay (storing a zeroizable `Buffer`, never plaintext in `init`); `ADR-355` and the results note document honestly that Stage-1 sandbox-netns bridging + hop-side credential swap (for both `api_key` and `oauth_token`) depends on S3 (`#9845`), and `sdkHygiene` includes the `ADR-354` env invariants. |
| Spec FR5 focused `#4767` divergence on `activeWorkspaceId` inside `realSdkQueryFactory`. | `apps/web-platform/server/byok-resolver.ts:190-196` (`:192`) independently calls `resolveCurrentWorkspaceId` **before** `realSdkQueryFactory` calls `resolveActiveWorkspace` (`cc-dispatcher.ts:2592-2612`). A concurrent workspace switch can split `delegationWorkspaceId` from `activeWorkspaceId`. | Phase 4 `control-plane-prep.ts` resolves `mode` + `activeWorkspaceId` **once** before opening the BYOK lease and passes an immutable workspace snapshot in `RemoteQueryInitPayload`; Stage-1 audit explicitly budgets adding `preResolvedWorkspaceId?: string` to `resolveKeyOwnerThenLease`. |
| Issue `#9846` assumed clean iterator exit could represent crash; `soleur-go-runner.ts` was assumed to handle EOF. | `apps/web-platform/server/soleur-go-runner.ts:3021-3122` has **no post-loop handling** when `for await` ends cleanly (`{ done: true }`) without a `result` message — the conversation hangs silently in `active` until `reapIdle`. Conversely, `:3227` logs a spurious Sentry error if `consumeStream` catches while `wasClosed === true`. | `RemoteQuery` **must** throw `RemoteQueryCliExitError` on unexpected executor EOF/SIGKILL/unsolicited `exit`, **must** resolve `.next()` `{ done: true }` on orderly `close()`/`drain`, and injects `mapFatalError` so `RuntimeAuthError("denied_jti", msg)` (`lib/supabase/tenant.ts:110-114`) and `SDK_STALE_RESUME_SESSION_ID` work without leaking `lib/supabase/*` into core. |
| Spec FR3 puts `bashApprovalCache` + decision logic in executor and DB/WS/notify in parent. | `apps/web-platform/server/approval/grants.ts` (`ExecutionGrants`) is shared in-memory between `runApprovalGate` (writer inside `canUseTool`) and `soleur_platform` MCP handler `github_push_branch` (reader); `toolAttemptCollector` (`server/tool-attempt-telemetry.ts:30`) imports `createServiceClient`. | `ExecutionGrants` stays in the control plane behind a thin `soleur_platform` MCP proxy (`tool_rpc`) in Stage 1; `toolAttemptCollector` splits into pure executor counts + parent flush; `egress_state` carries live `ADR-325` revocation; all costed honestly in `s4-remote-query-spike-results.md`. |
| `scripts/spike/` is a historical spike directory (`apps/web-platform/scripts/spike/`). | `apps/web-platform/test/approval/source-scan.ts:601` includes `"scripts"` in `PRODUCTION_TREES`. | CTO ruling T4: place all S4 prototype code under `apps/web-platform/test/remote-query-spike/` (strictly outside `PRODUCTION_TREES`, automatically run by Vitest `unit`, type-checked by `tsc`, linted by ESLint). |
| Ephemeral mTLS cert generation might seem to require `openssl` and a single CA, and single-host socketpair might use a named Unix socket. | `apps/web-platform/server/egress-chain/x509.ts` (`mintRoot`, `mintLeaf`) provides pure-Node ECDSA P-256 certs (`dNSName` SANs only, tag `0x82`); `server/egress-chain.ts:1330-1334,1371` already uses separate server/client roots + inherited fd-3 anonymous socketpair (`stdio[3] = "pipe"`, `new net.Socket({ fd: 3 })`). | Reuse `mintRoot` + `mintLeaf` (separate `serverRoot`/`clientRoot`, `dnsNames: ["localhost"]`, `servername: "localhost"`, `requestCert: true`) and use real inherited fd-3 socketpair (zero filesystem path, honoring Spec G2). |

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues verified live:** `#9846` (`OPEN`, spike S4), `#9842` (`OPEN`, parent epic), `#9854` (`OPEN`, ADR for tenant sandboxed executor topology). None is closed by a merged PR.
- **Collision pre-check (`collision-precheck.sh 9846`):** Returned `PR #14728`, verified via `gh pr view 14728` to be **this branch's own draft PR** (`headRefName: feat-one-shot-9846-s4-remote-query-spike`, `isDraft: true`). Two background `test-all.sh` processes belong to an unrelated prepush lane worktree; no duplicate PR exists for `#9846`.
- **ADR corpus verified against freshly fetched `origin/main`:** Highest existing ADR ordinal is `ADR-354` (`ADR-354-agent-model-traffic-goes-through-a-loopback-relay.md`), so **`ADR-355`** is the provisional ordinal for `#9854`. Every ADR cited by `#9854` was verified by exact filename on disk (including both `ADR-030` files: `ADR-030-inngest-as-durable-trigger-layer.md` and `ADR-030-multi-tenant-deploy-substrate.md`, plus `ADR-068`, `ADR-075`, `ADR-100`, `ADR-113`, `ADR-118`, `ADR-119`, `ADR-122`, `ADR-143`, `ADR-161`, `ADR-243`, `ADR-272`, `ADR-278`, `ADR-309`, `ADR-311`, `ADR-325`, `ADR-354`).
- **Installed SDK verified verbatim (`apps/web-platform/package.json` & `sdk.d.ts`):** `@anthropic-ai/claude-agent-sdk@0.3.321` (`sdk.d.ts:2966`: `export declare interface Query extends AsyncGenerator<SDKMessage, void>`, `sdk.d.ts:3374`: `close(): void;`). `soleur-go-runner.ts` uses **only** `for await (const msg of state.query as AsyncIterable<SDKMessage>)` (`:3021`) and `query.close()` (`:2578`, `:3438`).
- **Node & toolchain verified:** Node `v26.15.1` (`package.json` requires `>=24.5.0`), TypeScript `5.7.0`, `tsx` `^4.22.4` (`package.json:111`), Vitest `4.1.11`, Zod `4.6.6`, Next.js `~16.4.6`, React `^19.1.0`.

### Mechanism Minimality Gate (Phase 0.6b)

#### Property List (Observable Outcomes Required by `#9846` & `#9854`)

1. **P1 (Pre-run ADR criteria):** Numeric pass/fail criteria for S4 (plus reserved Stage-0 criteria tables for S0–S6, `ADR-325` Flip Fact F2 & Pass-2 alignment, threat model T1–T13, `#9773` accounting, Nomad/k8s triggers, TR5/NG10 fallback rung, and verified ADR cross-references amending ADR-068 §8 / ADR-075 Option B) are committed on disk in a `status: proposed` ADR draft (`ADR-355`) before S4 executes, with `#9854` remaining open.
2. **P2 (Drop-in `Query` surface):** `RemoteQuery` satisfies `Query` (`AsyncGenerator<SDKMessage, void>` + `close()`, zero `as any` casts, non-frozen for `tapAgentAuthFailure`) and plugs cleanly into `createSoleurGoRunner({ queryFactory })` via `QueryFactoryArgs` without editing `soleur-go-runner.ts`.
3. **P3 (Runtime-neutral dual transport + Managed Agents lifecycle):** One transport-neutral protocol core runs unchanged over both an inherited fd-3 anonymous socketpair (`SocketpairTransport`) and a framed TLS 1.3 mTLS loopback transport (`FramedMtlsTransport`), enforcing versioned `claim` + constant-time SHA-256 per-session secret auth (delivered via inherited `stdin`, never `argv`/`env`), `drain`/reclaim, `SIGTERM` teardown, and multi-tenant SDK hygiene (`settingSources: []`, per-tenant `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, immutable `cwd`, explicit tool allowlist, `ADR-354` env invariants).
4. **P4 (100% multi-turn stream parity):** Replaying a recorded multi-turn `SDKMessage` corpus (including Turn 2 warm reuse `queryReused: true`, `respondToToolUse`, and `system:init` passthrough) through `RemoteQuery` produces 100% identical `soleur-go-runner` `DispatchEvents` compared to an in-process `Query` oracle across both transports.
5. **P5 (Collapsed approval round-trip):** `canUseTool` + review-gate flows (normal Bash/AskUserQuestion gate, `bashApprovalCache` hit in executor, concurrent multi-gate ref-counting, `autonomous_disclosure` single-flight coalescing + `verifyAutonomousAck` + `ack_posture`, `approval_cancel`, `egress_state`) complete end-to-end via one `approval_request` / `approval_decision` pair while keeping DB status, WS emit, and offline notify in the parent, meeting the p95/max latency gate on both transports.
6. **P6 (Crash equivalence + gate cancellation):** Executor SIGKILL, abrupt/half-closed EOF, or unsolicited `exit(sigterm)` throws a CLI-exit-equivalent error from the `RemoteQuery` iterator (`onWorkflowEnded({ status: "internal_error" })`), preserves `SDK_STALE_RESUME_SESSION_ID` (with full cold re-dispatch) and `RuntimeAuthError("denied_jti", msg)` fidelity via Dual-Signal Precedence (`exitFlushGraceMs`), resolves orderly `close()` cleanly as `{ done: true }`, and cancels 100% of pending approval/review gates within `<= 500 ms` with zero leaked timers/resolvers.
7. **P7 (Bounded backpressure without control-plane deadlock):** Under burst-stall slow WebSocket client simulation and `>= 2,000` large executor frames (`>= 16 MiB`), credit-based flow control (`credit` frame for `sdk_message` only) keeps parent in-flight queue depth `<= 64 frames / 4 MiB`, post-GC parent heap delta `<= 32 MiB`, 0 frames silently dropped, AND keeps `approval_request` round trips `< 30 ms` while `recvQueue` is completely saturated.
8. **P8 (`realSdkQueryFactory` split feasibility):** All 14 blocks (2,165 LOC) of `realSdkQueryFactory` are audited and prototyped across a strict two-module boundary (`control-plane-prep.ts` vs pure `executor-query.ts`), proving `#4767` + `byok-resolver` cwd/workspace non-divergence and prep-only BYOK lease zeroization around `setDelegationContext`/`setAuthScheme`.
9. **P9 (Zero production mutation + actionable Stage-1 sizing):** Zero files in `PRODUCTION_TREES` are modified or import from `test/remote-query-spike/`, Guard 1 proves AST boundary isolation (including closed package allowlist), and `knowledge-base/project/` carries the normative protocol spec, measured benchmark/parity results, and refined Stage-1 LOC/file estimate.

#### Cut List (Removed Before/During Design)

- **Custom `openssl` subprocess X.509 cert generator** → buys P3 (ephemeral mTLS CA + leaf certs) → **already covered by `apps/web-platform/server/egress-chain/x509.ts` (`mintRoot`, `mintLeaf`)** on `origin/main` (verified via `test/egress-chain/x509.test.ts`). Cut.
- **`mkdtempSync` named filesystem Unix socket for `SocketpairTransport`** → buys P3 (single-host socketpair) → **already covered by Node's inherited fd-3 anonymous socketpair (`stdio[3] = "pipe"` / `new net.Socket({ fd: 3 })`, precedent `server/egress-chain.ts:1371`)**, which also complies with Spec G2's no-filesystem-socket rule. Cut.
- **`@grpc/grpc-js` / `.proto` wire layer** → buys P3 (framed IPC) → **cut per CTO ruling T2**: `devDependencies`-only package, violates transport-neutral core precedent (`test/credential-broker/transport-boundary.test.ts:54`), and cannot wrap an inherited socketpair fd stream.
- **Unexercised S4 wire message Zod schemas (`jwt_refresh`, `interrupt`, `tool_rpc`, `telemetry`, `session_id`)** → buy zero S4 ACs (`session_id` already rides inside `sdk_message` frames) → **cut from S4 runtime schemas** (simplicity Finding #8) and documented as reserved Stage-1 extensions in `s4-remote-query-protocol-spec.md`.
- **Standalone benchmark CLI script under `apps/web-platform/scripts/spike/`** → buys P4–P7 measurements → **cut per CTO ruling T4**: `scripts/` is in `PRODUCTION_TREES` (`test/approval/source-scan.ts:601`); Vitest suites under `test/remote-query-spike/` keep 100% of spike code outside production trees.
- **Full `Query` control-method RPC plumbing (`setPermissionMode`, `setMaxThinkingTokens`, `rewindFiles`, etc.)** → buys P2 (`Query` compatibility) → **cut**: `soleur-go-runner.ts` invokes only `AsyncIterable<SDKMessage>` (`:3021`) and `close()` (`:2578`, `:3438`); unused methods use one typed `Promise<never>` helper (`RemoteQueryUnsupportedMethodError`).

### CTO Technical Rulings (2026-12-26)

Persisted in `knowledge-base/project/specs/feat-one-shot-9846-s4-remote-query-spike/decision-challenges.md`:

- **T1 (Pre-run numeric pass/fail criteria in ADR-355):** Ruled by CTO agent, 2026-12-26: adopt strict quantitative thresholds — (1) 100% exact structural parity of `soleur-go-runner` `DispatchEvents` vs in-process `Query` oracle; (2) approval round-trip latency p95 `<= 15 ms` (max `<= 50 ms`) on socketpair and p95 `<= 30 ms` (max `<= 100 ms`) on framed mTLS loopback over `>= 100` round trips; (3) slow-WS bounded backpressure (`>= 2,000` frames / `>= 16 MiB`) with in-flight queue `<= 64 frames / 4 MiB`, peak parent heap/RSS delta `<= 32 MiB` post-GC baseline, 0 silent drops; (4) SIGKILL/abrupt EOF maps to CLI-exit-equivalent iterator throw and 100% pending gate cancellation `<= 500 ms` (p95 `<= 100 ms`), 0 leaked timers/resolvers; (5) Stage-1 cc-path size gate PASS if `<= 45 files` and `<= 5.5k LOC` with 0 unsplitable coupling blockers, else FAIL triggering Stage-1 re-scope. *Dissent:* pair the `<= 32 MiB` memory bound with deterministic in-flight queue depth assertion and post-GC baseline to avoid V8 GC jitter flakes.
- **T2 (Wire framing & dual-transport contract):** Ruled by CTO agent, 2026-12-26: 4-byte `uint32BE` length-prefixed UTF-8 JSON frames with hard `4 MiB` max frame cap (fail-closed before allocation) over a single `RemoteQueryTransport` duplex abstraction implemented by `SocketpairTransport` and `FramedMtlsTransport` (TLS 1.3 mTLS, `rejectUnauthorized: true`, ephemeral per-session CA, versioned `claim` handshake with `crypto.timingSafeEqual` secret check). *Dissent:* test half-closed sockets, partial 4-byte header splits, zero-length frames, and `protocolVersion` mismatch on both adapters.
- **T3 (`realSdkQueryFactory` split seam & lease-closure ordering):** Ruled by CTO agent, 2026-12-26: strict two-phase boundary (`prepareRemoteQueryControlPlane` vs `constructExecutorQuery`) resolving `mode` + `activeWorkspaceId` ONCE before opening the prep-only BYOK lease, publishing `setDelegationContext`/`setAuthScheme`, minting an opaque `credentialHandle` (zero plaintext key on `init` wire; zeroized before iterator starts), and passing an immutable `RemoteQueryInitPayload` so the executor never re-resolves workspace/cwd and holds zero Supabase/BYOK deps. *Dissent:* document honestly that `ADR-354` `model-relay.ts` passes credentials through in headers today, so S4 stubs hop-side handle swap and Stage-1 production wiring depends on S3 (`#9845`).
- **T4 (Prototype code location):** Ruled by CTO agent, 2026-12-26: all S4 prototype modules, worker script, fixtures, and Vitest suites live under `apps/web-platform/test/remote-query-spike/` with zero edits to production trees. *Dissent:* use `.test.ts` suffix and invoke `./node_modules/.bin/vitest run`.
- **T5 (ADR-355 draft status):** Ruled by CTO agent, 2026-12-26: author `ADR-355-tenant-sandboxed-executor-topology.md` with `status: proposed` (omitting any `adr:` key per `#6800`), keeping `#9854` open until S1–S6 report. *Dissent:* include a scope banner noting status flips to `adopting`/`accepted` only when `#9854` finalizes after S1–S6.

### Institutional Learnings Applied

- **`2026-04-27-widen-async-contract-instead-of-deferred-construction-proxy.md`:** Await executor `claim` + `init` → `ready` inside the async `QueryFactory` (never defer startup to `.next()`), so startup/auth/version failures stay attributed to `op: "queryFactory"` and roll back spawned worker/transport on throw.
- **`2026-06-02-member-delegation-resolves-active-workspace-not-solo-default.md` (`#4767`):** Resolve `activeWorkspaceId` once before opening the BYOK lease and pass `(workspaceId, resolvedCwd, mode)` immutably across the boundary.
- **`2026-12-08-in-flight-startup-barrier-and-tool-orphan-latch-lifecycle.md` (`#13389`):** Handle `startEntry.cancelled` (`soleur-go-runner.ts:3430-3459`, where `query.close()` fires before `[Symbol.asyncIterator]()` is ever called) idempotently with zero leaked processes or unhandled rejections.
- **`2026-03-20-review-gate-promise-leak-abort-timeout.md`:** Every timer uses `setTimeout().unref()` + `clearTimeout` in `finally`/`terminate()` (never `AbortSignal.timeout()`/`AbortSignal.any()`).
- **`2026-06-04-consent-gate-sharing-untagged-resolver-registry-is-bypassable.md`:** Tag every approval gate by `kind` on both `approval_request` and `approval_decision`, enforce `verifyAutonomousAck()` before releasing `autonomous_disclosure`, guard `Number.isFinite(ackPostureMs) && ackPostureMs > 0`, and keep `ack_posture` live across turns.
- **`2026-12-24-a-node-relay-ends-in-more-ways-than-its-happy-path-and-each-way-needs-its-own-answer.md` (`ADR-354`):** Exercise the full teardown/crash matrix (orderly `close`, `drain`, unsolicited `SIGTERM`, `SIGKILL` pre-ready/mid-frame/mid-approval, half-closed EOF, child exit vs buffered `fatal` race) through one idempotent `terminate()` chokepoint.
- **`2026-05-06-sdk-forward-progress-tool-use-result-resets-per-block-idle.md` (`#3326`):** Preserve `user.tool_use_result`, `tool_progress`, and `system:init` verbatim through serialization.
- **`2026-07-05-adr-ordinal-collision-on-rebase-renumber-mine-not-mains.md` & `#6800`:** Re-verify `ADR-355` via `scripts/check-adr-ordinals.sh` before merge; omit `adr:` frontmatter key.

### CI & Repository Guard Constraints Discovered

- **`apps/web-platform/test/repo-wide-containment.test.ts:75-145`:** Raw-text scan (comments and string literals included!) across ALL `.ts` files under `test/` (depth 2 under `test/remote-query-spike/`). Must contain zero `../../../` hops and zero tokens matching `GIT_ROOT|findRepoRoot|repoRoot|REPO_ROOT|repo_root|--show-toplevel` (even in comments!). Resolve worker path via `new URL("./executor-worker.ts", import.meta.url)`.
- **`apps/web-platform/test/eslint-config.test.ts:84-96,326-399` & `eslint.config.mjs:108-111,165`:** Strict finding ratchet (`BASELINE_FINDINGS = 192` + per-rule caps) over `test/**/*.ts`. `eslint.config.mjs` has **no `caughtErrorsIgnorePattern`** — always write binding-less `catch { /* reason */ }` (never `catch (_err)` and never bare `catch {}` which trips `no-empty`), never write yield-less `async function*` (`require-yield`), and emit **0 ESLint errors and 0 warnings**.
- **`scripts/check-adr-ordinals.sh`:** Zero new ordinal collisions and zero `^adr:` frontmatter keys across `knowledge-base/engineering/architecture/decisions/ADR-*.md`.
- **`apps/web-platform/test/approval/source-scan.ts:601` & `.dockerignore:184`:** `test/` is excluded from `PRODUCTION_TREES` and Docker images.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform)

*(Note per `soleur:nextjs-react` §When planning: installed `next` is `~16.4.6`, `react` is `^19.1.0`; S4 touches zero App Router or Pages Router routes, zero Client Components `"use client"`, and zero Server Functions `"use server"` — all TypeScript code is Node.js test/prototype code under `apps/web-platform/test/remote-query-spike/`. Verification uses `npm run typecheck`, `npm run lint`, and `./node_modules/.bin/vitest run` inside `apps/web-platform`.)*

## Problem Statement

Today, every hosted Concierge `/soleur:go` session executes the Agent SDK `query()` loop, BYOK credential lease, `canUseTool`, hooks, and in-process `soleur_platform` MCP server inside the shared multi-tenant `apps/web-platform` Node process (`cc-dispatcher.ts:2516-4680`, now **2,165 LOC**). Epic `#9842` targets running the entire SDK loop + CLI inside a per-session isolated executor (gVisor/Kata sandbox) behind a narrow `RemoteQuery` seam so no tenant shares a heap, procfs, network namespace, or IPC with another tenant or with the control plane.

Before committing to Stage 1 implementation, Stage 0 Spike S4 (`#9846`) must prove with measured evidence — against numeric criteria fixed in advance in the `#9854` ADR draft — whether:

1. A runtime-neutral `RemoteQuery` implementing the `Query` surface `soleur-go-runner.ts` consumes (`AsyncGenerator<SDKMessage, void>` + `close()`) can drop in via `QueryFactoryArgs` with 100% multi-turn emitted-frame parity, low-latency collapsed approvals, clean crash/gate-cancellation semantics, and bounded credit-based backpressure under a slow WebSocket client over both inherited fd-3 socketpair and framed TLS 1.3 mTLS network transports.
2. The 2,165-LOC `realSdkQueryFactory` can be cleanly cut into control-plane prep vs executor query construction without regressing `#4767` workspace/cwd convergence or BYOK lease-closure ordering (`setDelegationContext`), and whether the refined Stage-1 size fits within the pre-run feasibility ceiling (`<= 45 files` / `<= 5.5k LOC`).

## Proposed Solution

Execute Spike S4 in five ordered phases:

1. **Fix Pre-Run Criteria First (`ADR-355`, `#9854` draft):** Write `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, no `adr:` frontmatter key, rich 8-section ADR shape) locking T1's five quantitative pass/fail criteria before running the prototype, alongside reserved pre-run criteria tables for S0–S6, `ADR-325` Flip Fact F2 / Pass-2 / `ADR-354` alignment, T1–T13 threat model, `#9773` deferral accounting, Nomad/k8s triggers, TR5/NG10 fallback rung, NFR & Principle alignment, and verified ADR cross-references amending ADR-068 §8 and ADR-075 Option B.
2. **Build the Transport-Neutral `RemoteQuery` Core, Dual Transports, & Worker:** Implement `z.strictObject`-validated protocol schemas (`protocol.ts`), a hardened 4-byte `uint32BE` length-prefixed frame codec with 4 MiB hard cap (`framing.ts`), one shared `Duplex` transport adapter wrapping `SocketpairTransport` (inherited fd-3 anonymous socketpair) and `FramedMtlsTransport` (TLS 1.3 mTLS with separate `serverRoot`/`clientRoot` via `@/server/egress-chain/x509`, `requestCert: true`, `dnsNames: ["localhost"]`, `servername: "localhost"`, peer fingerprint check), `RemoteQuery` (`remote-query.ts`), pure `executor-query.ts`, and `executor-worker.ts` (spawned via `tsx`, bootstrap SHA-256 secret verifier delivered over inherited `stdin`).
3. **Run Parity, Approval Latency, Crash/Gate-Cancel, & Backpressure Suites:** Plug `RemoteQuery` directly into the real `createSoleurGoRunner({ queryFactory })` (`server/soleur-go-runner.ts`), compare emitted `DispatchEvents` across 2-turn warm reuse + `respondToToolUse` against an in-process `Query` oracle, benchmark `>= 100` `canUseTool` + review-gate round trips on both transports, verify the full crash/teardown/error-fidelity matrix (including `onStaleResume` re-dispatch & `startEntry.cancelled`), and prove bounded credit-based backpressure (`64 frames / 4 MiB`, `<= 32 MiB` post-GC heap delta, 0 dropped frames, `< 30 ms` concurrent `approval_request` while `recvQueue` is full).
4. **Prototype & Verify the `realSdkQueryFactory` Split + Boundary Guards:** Implement `control-plane-prep.ts` + `executor-query.ts` + `factory-split.test.ts` demonstrating unified pre-lease `(mode, activeWorkspaceId)` snapshot, prep-only BYOK lease zeroization around `setDelegationContext`/`setAuthScheme`, opaque `credentialHandle` (stubbed relay storing a zeroizable `Buffer`), all `QueryFactoryArgs` sinks, and startup-throw rollback; enforce structural isolation via `boundary-guard.test.ts` (including closed package allowlist and `overlay()` + `extraProdFiles` mutation tests).
5. **Publish Protocol Spec & Measured Results Note:** Write `knowledge-base/project/s4-remote-query-protocol-spec.md` and `knowledge-base/project/s4-remote-query-spike-results.md` containing real measured benchmark numbers from the executed Vitest run, the 14-block / 2,165-LOC `realSdkQueryFactory` cut table, honest `ADR-354` / `ExecutionGrants` / `soleur_platform` / `byok-resolver` / `handleCcCloseQuery` quiesce-barrier caveats, refined Stage-1 file/LOC estimate, and explicit `## Verdict: PASS` (or `FAIL` + fallback re-scope).

## Technical Approach

### Architecture

```text
Control Plane (apps/web-platform parent)                Executor Process (isolated worker, tsx)
========================================                =======================================
createSoleurGoRunner({ queryFactory })                  executor-worker.ts
  |  (QueryFactoryArgs: prompt, sinks, persona, ...)      |  Bootstrap via stdin (1 JSON line, then EOF):
  v                                                       |  { expectedSecretSha256, transportMode, mtlsPem? }
control-plane-prep.ts::prepareRemoteQueryControlPlane()   |  (NEVER argv or env!)
  1. mode = resolveWorkspaceMode(persona)                 |
  2. activeWorkspaceId = resolveActiveWorkspace()         |  States: PARKED -> CLAIMED -> READY
  3. resolveKeyOwnerThenLease() [prep-only window]        |          -> DRAINING -> CLOSING -> EXITED
     -> setDelegationContext / setAuthScheme              |
     -> bind opaque credentialHandle (Buffer in relay)    |
     -> zeroize BYOK buffer in finally BEFORE return      |
  4. setBashAutonomous / setReplayContext / onResumeDropped
  5. build immutable RemoteQueryInitPayload               |
  |                                                       |
  +---> RemoteQuery (satisfies Query: AsyncGenerator + close(); non-frozen for tapAgentAuthFailure)
          |  States: CONNECTING -> CLAIMING -> INITIALIZING -> READY -> (DRAINING|CLOSING) -> (CLOSED|FAILED)
          |  Single idempotent terminate(outcome) chokepoint
          |  [Credit window for sdk_message ONLY: 64 frames / 4 MiB; socket stays UNPAUSED for control frames]
          |  [Fail-closed fuse: recvQueue > max -> ProtocolBackpressureViolationError]
          |  [pendingApprovals Map<requestId, Entry> + ref-count 0->1 / 1->0 with StatusGuard]
          |  [Injected mapFatalError -> RuntimeAuthError("denied_jti", msg) / SDK_STALE_RESUME_SESSION_ID]
          |                                               |
          +=== RemoteQueryTransport (4B uint32BE + strict UTF-8 JSON, <= 4 MiB, allowHalfOpen:false) ===+
          |    Shared createDuplexTransport(socket) wrapper:                                            |
          |    Adapter 1: SocketpairTransport (inherited fd-3 anonymous socketpair, stdio[3]="pipe")    |
          |    Adapter 2: FramedMtlsTransport (TLS 1.3 mTLS, serverRoot+clientRoot, requestCert:true,   |
          |               servername:"localhost", peerFingerprint256 verify)                            |
          |                                                                                             |
          |  --- Parent -> Executor --->                                                                |
          |    claim, init, user_message, input_eof, approval_decision,                                 |
          |    ack_posture, egress_state, credit, drain, close                                          |
          |                                                                                             |
          |  <-- Executor -> Parent ----                                                                |
          |    claim_ack, ready, sdk_message, approval_request, approval_cancel, fatal, exit            |
          |    (Reserved Stage-1 extensions documented in spec: jwt_refresh, interrupt, tool_rpc, telemetry)
          +=============================================================================================+
                                                                                                        |
                                                                                                        v
                                                          executor-query.ts::constructExecutorQuery(init)
                                                            - Zero Supabase / BYOK / service-role / cc-dispatcher
                                                            - Immutable cwd = init.resolvedCwd
                                                            - SDK hygiene: settingSources:[], per-tenant
                                                              CLAUDE_CONFIG_DIR, CLAUDE_CODE_DISABLE_AUTO_MEMORY=1,
                                                              ADR-354 env invariants, explicit tool allowlist
                                                            - bashApprovalCache + single-flight autonomous_disclosure
                                                            - Collapsed approval_request -> await approval_decision
                                                            - Credit-gated sdk_message emission (control frames unblocked)
```

### Wire Protocol & State-Machine Contract (`protocol.ts`, `framing.ts`, `transports.ts`, `remote-query.ts`)

1. **Hardened Framing (`framing.ts`):**
   - Header parsed exclusively with `header.readUInt32BE(0)`; rejects `len === 0` or `len > MAX_FRAME_BYTES` (`4 * 1024 * 1024`) **before** allocating payload buffer.
   - `encodeFrame` enforces `payload.byteLength > 0 && payload.byteLength <= MAX_FRAME_BYTES` before writing.
   - Chunk queue (`chunks: Buffer[]`, `totalBytes: number`) avoids per-chunk `Buffer.concat` O(N²) copy storms and bounds total queued bytes (`<= 2 * (MAX_FRAME_BYTES + 4)`).
   - Decoder permanently latches `this.failed`, clears internal buffers on error, decodes UTF-8 with `new TextDecoder("utf-8", { fatal: true })`, and exposes `assertCleanEof()` called on transport `end`/`close` (throwing `ProtocolFrameError("truncated frame at EOF")` if `totalBytes > 0`).
   - All wire envelopes validated with `z.strictObject(...)` (`zod/v4`, `AP-020`); executor frames can **never** carry or override `userId`, `workspaceId`, `conversationId`, or `ack_posture` (forbidden in `ExecutorMessageSchema`).
2. **Dual Transports (`transports.ts`):**
   - One shared `createDuplexTransport(socket)` helper wraps any Node `Duplex` (`allowHalfOpen: false`), wiring `'data'`, `'end'`, `'error'`, and `'close'`, racing `once(socket, "drain")` against `'close'`/`'error'` with listener cleanup in `finally` (never `async` listeners on `'data'`).
   - **`SocketpairTransport`:** Spawns `executor-worker.ts` via `spawn(process.execPath, ["--import", "tsx", workerPath], { cwd: APP_ROOT, stdio: ["pipe", "ignore", "pipe", "pipe"] })` — `stdio[0]` (`stdin`) delivers one bootstrap JSON line then closes (`stdin.end()`), `stdio[3]` is the kernel-inherited anonymous `AF_UNIX` `socketpair(2)` (`child.stdio[3]` in parent, `new net.Socket({ fd: 3, readable: true, writable: true })` in child). Zero temp directories, zero filesystem socket path, zero orphan socket files after `SIGKILL`.
   - **`FramedMtlsTransport`:** Mints **two separate** ephemeral ECDSA P-256 roots per session via `@/server/egress-chain/x509` (`mintRoot`, `mintLeaf`): `serverRoot` + `serverLeaf(dnsNames: ["localhost"], "serverAuth")` and `clientRoot` + `clientLeaf([], "clientAuth")`. Server uses `{ minVersion: "TLSv1.3", maxVersion: "TLSv1.3", cert, key, ca: clientRoot.certPem, requestCert: true, rejectUnauthorized: true }` on `127.0.0.1:0`, asserts `socket.authorized === true` and `socket.getPeerX509Certificate()?.fingerprint256 === expectedClientFingerprint256`, closes the single-shot listener immediately upon first authenticated worker connection, and destroys stray `tlsClientError` sockets without aborting startup. Client connects with `{ host: "127.0.0.1", port, servername: "localhost", minVersion: "TLSv1.3", maxVersion: "TLSv1.3", ca: serverRoot.certPem, cert, key, rejectUnauthorized: true }`. Client cert/key/serverRoot PEMs ride the one-line `stdin` bootstrap pipe (never `argv` or `env`).
3. **Managed Agents Worker Lifecycle & Handshake:**
   - Parent generates a 256-bit `secret = randomBytes(32).toString("base64url")` and passes **only** `expectedSecretSha256 = sha256Hex(secret)` in the `stdin` bootstrap line.
   - Worker enters `PARKED` (with a `5_000 ms` `.unref()`'d idle timeout). Any non-`claim` frame while `PARKED` or any duplicate `claim` after `CLAIMED` fails closed (`fatal` + exit non-zero). Worker verifies `protocolVersion === 1` and `crypto.timingSafeEqual(sha256(msg.secret), expectedSecretSha256Buf)` (always 32 bytes — zero `RangeError`, zero length oracle; secret never logged).
   - Parent races transport connect + `claim_ack` + `ready` against child `error`/`exit`, transport `error`/`close`, and `handshakeTimeoutMs` (`10_000 ms`, `.unref()`'d). Any failure kills the child and destroys transport before rejecting `queryFactory` (`op: "queryFactory"`).
   - `ready` carries `{ authContext, seccompArtifact }` so parent can wrap `RemoteQuery` with `tapAgentAuthFailure`; `sdk_message` forwards `system:init` verbatim alongside `assistant`, `user` (preserving `tool_use_result`), `tool_progress`, and `result`.
   - Once `ready`, parent starts a supervised background `pumpPrompt(args.prompt)` loop (never awaiting the first prompt item inside `queryFactory`, swallowing post-close write errors cleanly, emitting `input_eof` on clean prompt completion) so Turn 1 and warm Turn 2+ (`queryReused === true`) plus `respondToToolUse` flow seamlessly.
4. **Credit-Based Backpressure (Zero Control-Plane Deadlock):**
   - `init` grants `initialCreditFrames = 64` and `initialCreditBytes = 4 * 1024 * 1024` for **`sdk_message` frames only**.
   - Executor decrements credits before sending each `sdk_message` and pauses **only** its `sdk_message` emission coroutine when credits are exhausted, awaiting `{ type: "credit", addFrames, addBytes }`. Inbound reads and outbound control frames (`approval_request`, `approval_cancel`, `fatal`, `exit`) stay 100% live!
   - Parent keeps the socket unpaused, buffers `sdk_message` frames in `recvQueue`, and replenishes credits via `credit` once `consumedFrames >= 16 || consumedBytes >= 1 MiB` (or when `recvQueue` empties with unreturned credits > 0).
   - Fail-closed fuse: if a hostile/buggy executor ignores credits and pushes `recvQueue` beyond `64 frames` or `4 MiB`, parent immediately fires `ProtocolBackpressureViolationError` and destroys the transport.
5. **Collapsed Approvals (`approval_request` / `approval_decision` / `approval_cancel` / `ack_posture` / `egress_state`):**
   - Both `approval_request` and `approval_decision` carry `kind: "review" | "autonomous_disclosure" | "durable_approval"`.
   - Parent maintains `pendingApprovals: Map<string, PendingApproval>` + `seenRequestIds: Set<string>`, enforcing `MAX_PENDING_APPROVALS = 16`, duplicate-`requestId` rejection, `options` bounds (1..16 entries, `<= 256` chars), `timeoutMs` clamping to `[1_000, 300_000]` + `Number.isFinite`, single-use resolution with `expectedKind === entry.kind` + `options.includes(selection)`, and fallback safety timer (`timeoutMs + 5_000 ms`, `.unref()`'d).
   - Parent ref-counts `pendingApprovals`: `0 → 1` calls `updateConversationStatus(convId, "waiting_for_user")` + `notifyAwaitingUser(true)`; `1 → 0` (only while `READY`) restores `"active"` with `StatusGuard { onlyIfStatusIn: ["waiting_for_user"] }` + `notifyAwaitingUser(false)`.
   - For `kind === "autonomous_disclosure"`: executor coalesces concurrent un-acked Bash calls onto one single-flight `inFlightDisclosurePromise`; parent invokes `verifyAutonomousAck()` before sending `approval_decision("allow", ackPostureMs)` + `ack_posture`; both sides enforce `Number.isFinite(ackPostureMs) && ackPostureMs > 0` (fail-closed otherwise).
   - If executor's local gate times out or SDK aborts, executor sends `approval_cancel` so parent cleans up the card/ref-count; late `approval_decision` for an unknown/settled `requestId` is an idempotent no-op in executor.
   - `egress_state` (`Parent → Executor`) pushes live `ADR-325` forwarder/broker revocation and chain-status updates to `SandboxNetworkAccess` and `egressChainNoticeHook`.
6. **Teardown, Crash Equivalence, & Dual-Signal Precedence:**
   - Single idempotent `terminate(outcome)` chokepoint in `remote-query.ts` cancels 100% of `pendingApprovals`, clears every `.unref()`'d timer, stops `promptPump`, and synchronously detaches parent registry entries using an **instance-identity guard** (`registry.get(id) === thisRemoteQuery`) so dying Executor #1 cannot clobber Executor #2 during `onStaleResume` re-dispatch.
   - **Orderly `close()` (including `startEntry.cancelled` before `.next()` and `for await` `break` via `return()`):** transitions to `CLOSED`, resolves any awaiting `.next()` with `{ value: undefined, done: true }` (**never throws**, preventing spurious Sentry errors at `soleur-go-runner.ts:3227`), sends best-effort `close`, destroys transport, and runs a `.unref()`'d `SIGTERM` → `500 ms` `SIGKILL` reaper.
   - **Caller-initiated `drain(graceMs)`:** transitions to `DRAINING`, stops `promptPump`, sends `drain { graceMs }`, drains in-flight turn until `exit` → `{ done: true }` (or escalates on `drainTimer`).
   - **Unsolicited `exit` (e.g., external `SIGTERM`) while `READY`, `SIGKILL`, or half-closed EOF:** throws `RemoteQueryCliExitError` (NEVER `{ done: true }`) and cancels 100% of `pendingApprovals` immediately (`<= 500 ms`).
   - **Dual-Signal Precedence (`exitFlushGraceMs = 75 ms` `.unref()`'d):** on `child.exit` before transport EOF, record exit info and wait up to `75 ms` for any buffered `fatal` frame (`stale_resume` / `runtime_auth_denied_jti` / `auth_failed`) to decode; if EOF arrives without `fatal` or grace expires (grandchild fd leak), destroy transport and throw `RemoteQueryCliExitError`.
   - **Error fidelity via injected `mapFatalError`:** core stays 100% free of `lib/supabase/*` (Guard 1 GREEN); caller maps `runtime_auth_denied_jti` → `new RuntimeAuthError("denied_jti", fatal.message)` and `stale_resume` (gated on non-empty `init.resumeSessionId`) → `new Error(`${SDK_STALE_RESUME_SESSION_ID}: ${fatal.message}`)`.
   - **`Query` compatibility without `as any`:** iterator built via `async function*`, non-frozen with configurable `[Symbol.asyncIterator]`, and unused SDK control methods implemented via `const unsupported = (m: string) => async (): Promise<never> => { throw new RemoteQueryUnsupportedMethodError(m); }` (`satisfies Query`).

### Implementation Phases

#### Phase 1: Draft ADR-355 (`#9854`) with Pre-Run Numeric Pass/Fail Criteria

- **Deliverable:** `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`status: proposed`, no `adr:` frontmatter key, rich 8-section ADR shape: `Context`, `Considered Options`, `Decision`, `Consequences`, `Cost Impacts`, `NFR Impacts`, `Principle Alignment`, `Diagram`).
- **Required content (`#9854`, `#9846`, `ADR-325`, `ADR-354`, `spec.md`):**
  - Scope banner noting Stage-0 pre-run draft (`#9854` stays OPEN until S1–S6 report; flips to `adopting`/`accepted` on finalization).
  - Explicit amendment statements: **amends ADR-068 §8 (Phase 4a placement/trigger wording)** and **amends ADR-075 Option B**.
  - `ADR-325` alignment: Flip Fact **F2** (S4 PASS + S1a FAIL → managed-platform contingency subject to Cloudflare trial + CLO gates), widened S3 (`#9845`), carrier + criteria 1/5/6 re-measurement obligation, Pass-2 S0 4-arm / S1a-S1b / S9–S12 scope, and measured-contingency EU/managed posture.
  - `ADR-354` alignment: loopback `model-relay.ts` netns unreachability & pass-through credential gap (Stage-1 depends on S3 hop-side credential swap for `api_key` and `oauth_token`).
  - `#9773` deferral accounting table (all criteria unmet, operator-overridden).
  - Nomad/k8s & sustained-concurrency triggers (`>100` sustained concurrent, `active_sessions >= 4` alert, `~30/host` fleet, `agent-sandbox` claim/pool/TTL) recorded directly in the ADR.
  - Threat model `T1–T13` + accepted residuals (control plane holds master secrets; host-kernel / `runsc` escape) + TR5/NG10 shared-kernel fallback rung specification.
  - Verified ADR cross-reference table citing exact filenames (`ADR-030-inngest-as-durable-trigger-layer.md`, `ADR-030-multi-tenant-deploy-substrate.md`, `ADR-068`, `ADR-075`, `ADR-100`, `ADR-113`, `ADR-118`, `ADR-119`, `ADR-122`, `ADR-143`, `ADR-161`, `ADR-243`, `ADR-272`, `ADR-278`, `ADR-309`, `ADR-311`, `ADR-325`, `ADR-354`) plus Epic `#6641`.
  - **Pre-run numeric pass/fail criteria for S4 (CTO ruling T1)** locked before execution, plus reserved pre-run criteria tables for S0, S1a/S1b (explicitly carrying the 6 TR4 metrics: cold start, `git clone`, bun/npm install, tool-call latency, memory per sandbox, streaming-delta latency vs bare baseline, marked unmeasured prior to S1 run), S2, S3, S5, S6.
  - Explicit NFR register assessment (`NFR-001`, `NFR-007`, `NFR-024`, `NFR-026`, `NFR-033`, `NFR-038`) and Principle Alignment (`AP-011`, `AP-013`, `AP-015`, `AP-020`, `AP-021`).
- **Verification:** `bash scripts/check-adr-ordinals.sh` exits 0 and `bun test plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts` passes.

#### Phase 2: Transport-Neutral Protocol Core, Dual Transports, `RemoteQuery`, & Executor Worker

- **Deliverables (all under `apps/web-platform/test/remote-query-spike/`):**
  - `protocol.ts`: `z.strictObject` schemas for live S4 frames (`claim`, `init`, `user_message`, `input_eof`, `approval_decision`, `ack_posture`, `egress_state`, `credit`, `drain`, `close` ↔ `claim_ack`, `ready`, `sdk_message`, `approval_request`, `approval_cancel`, `fatal`, `exit`), `PROTOCOL_VERSION = 1`, `MAX_FRAME_BYTES = 4 * 1024 * 1024`, `RemoteQueryTransport` interface, typed errors (`RemoteQueryCliExitError`, `RemoteQueryUnsupportedMethodError`, `ProtocolFrameError`, `ProtocolBackpressureViolationError`).
  - `framing.ts`: Hardened `encodeFrame` + `FrameDecoder` (`readUInt32BE`, chunk queue, pre-alloc `4 MiB` cap, zero-length reject, latched `failed`, fatal UTF-8 decode, `assertCleanEof()`).
  - `transports.ts`: Shared `createDuplexTransport(socket)` helper + `SocketpairTransport` (inherited fd-3 anonymous socketpair via `stdio[3] = "pipe"`, `tsx` worker spawn, `stdin` bootstrap line) + `FramedMtlsTransport` (TLS 1.3 mTLS reusing `@/server/egress-chain/x509` `mintRoot`/`mintLeaf`, separate `serverRoot`/`clientRoot`, `requestCert: true`, `dnsNames: ["localhost"]`, `servername: "localhost"`, peer fingerprint check).
  - `remote-query.ts`: `createRemoteQuery` (`satisfies Query`, non-frozen, injectable `mapFatalError`, credit-based `sdk_message` flow control + fail-closed fuse, `pendingApprovals` Map + ref-count + `StatusGuard`, Dual-Signal Precedence `exitFlushGraceMs`, idempotent `terminate()` with instance-identity guard, supervised `pumpPrompt`).
  - `executor-query.ts`: Pure Phase-2 `constructExecutorQuery(init)` with zero Supabase/BYOK/cc-dispatcher imports, enforcing multi-tenant SDK hygiene (`settingSources: []`, per-tenant `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, immutable `cwd: init.resolvedCwd`, `ADR-354` env invariants, explicit `allowedTools`/`disallowedTools`).
  - `executor-worker.ts`: Standalone worker spawned via `tsx`, reading one-line `stdin` bootstrap JSON (`expectedSecretSha256`, transport/mTLS config), enforcing `PARKED → CLAIMED → READY → DRAINING → CLOSING → EXITED`, calling `constructExecutorQuery(init)`, running `bashApprovalCache` + single-flight `autonomous_disclosure` + credit-gated `sdk_message` emission + 150 ms flush-capped `SIGTERM`/`close` exit, plus deterministic scenario drivers.
  - `fixtures/recorded-sdk-stream.ts`: Multi-turn recorded `SDKMessage` corpus (`system:init`, `assistant` text + stop-gate markup + `tool_use`, `user` `tool_use_result`, `tool_progress`, `result`, auth-failure rewrite, Turn 2 messages, `respondToToolUse` payload, plus large-frame backpressure generator).

#### Phase 3: Parity, Approval Latency, Crash/Gate-Cancel, & Backpressure Verification Suites

- **Deliverables:**
  - `remote-query-parity.test.ts` (mocking `./revocation-emit` for `denied_jti`, seeding `sessionId` for `onStaleResume`, running over both `SocketpairTransport` and `FramedMtlsTransport`):
    - **T-I1 & T-I1b:** Multi-turn differential parity vs in-process `Query` oracle across Turn 1 (`queryReused: false`), Turn 2 (`queryReused: true` with distinct `events2`), `respondToToolUse`, and `system:init` + `tapAgentAuthFailure` compatibility.
    - **T-I2 & T-I2b:** Collapsed `canUseTool` + review-gate round trip (Bash review gate + `bashApprovalCache` hit on 2nd call; concurrent 2-gate DB `waiting_for_user` ref-count; single-flight `autonomous_disclosure` coalescing + `verifyAutonomousAck` + `ack_posture` + cross-kind rejection + `NaN` rejection; `approval_cancel` + late-decision no-op; `egress_state` live revocation; executor-sent `ack_posture` fail-closed reject) + `>= 100` approval round-trip latency benchmark asserting T1 (`socketpair` p95 `<= 15 ms` / max `<= 50 ms`; `framed mTLS` p95 `<= 30 ms` / max `<= 100 ms`).
    - **T-I3 & T-I3b:** Executor `SIGKILL` mid-turn/mid-frame/mid-approval + abrupt/half-closed EOF + unsolicited `SIGTERM` → CLI-exit-equivalent iterator throw + 100% pending gate cancellation `<= 500 ms` (p95 `<= 100 ms`) with 0 leaked timers/resolvers; full `onStaleResume` cold re-dispatch (Executor #1 async exit does not clobber Executor #2) + `RuntimeAuthError("denied_jti", msg)` (`session_revoked`) + `startEntry.cancelled` mid-cold-start + handshake timeout (`op: "queryFactory"`).
    - **T-I4:** `claim` auth rejections (wrong secret, wrong length, pre-claim `init`, duplicate `claim`, wrong `protocolVersion`), negative mTLS handshakes (missing client cert, wrong-CA client cert, `serverAuth` leaf as client, wrong `servername`), `drain` + `SIGTERM` clean exit, and multi-tenant SDK hygiene verification.
  - `remote-query-backpressure.test.ts` (one `it(...)` per transport, `< 2 s` each):
    - **T-I5:** Burst-stall slow WebSocket client (`3 × 150 ms` consumer pause windows while executor blasts `>= 2,000` large frames / `>= 16 MiB` total) asserting `maxObservedQueueFrames <= 64`, `maxObservedQueueBytes <= 4 MiB`, post-GC parent `heapUsed` delta `<= 32 MiB` (invoking V8 GC via `v8.setFlagsFromString("--expose_gc"); vm.runInNewContext("gc")()` helper and recording both `heapUsed` and `rss`), 0 dropped/reordered frames, and full delivery after unblock.
    - **T-I5b:** Saturate `recvQueue` to 64 frames / 4 MiB with slow WS paused, then trigger an `approval_request` from executor and assert round-trip completes in `< 30 ms` while `recvQueue` stays full (proving zero head-of-line deadlock) + hostile credit-ignoring peer triggers fail-closed `ProtocolBackpressureViolationError`.
    - **T-U1:** Framing edge-case unit tests (byte-by-byte header splits, coalesced multi-frame chunks, zero-length reject, `> 4 MiB` pre-alloc reject, `encodeFrame` cap, latched `failed`, `assertCleanEof` on truncated EOF, invalid UTF-8 fatal decode, unknown-key `z.strictObject` reject).

#### Phase 4: `realSdkQueryFactory` Split Prototype & Structural Boundary Guard

- **Deliverables:**
  - `control-plane-prep.ts` + `factory-split.test.ts`:
    - Prototypes Phase-1 `prepareRemoteQueryControlPlane` paired with Phase-2 `executor-query.ts::constructExecutorQuery`, covering all 6 `QueryFactoryArgs` sinks (`setDelegationContext`, `setAuthScheme`, `setBashAutonomous`, `setReplayContext`, `onResumeDropped`, `hasReplayContext`) and stubbed relay `credentialHandle → Buffer` zeroization on close/crash/rollback.
    - Proves `#4767` + `byok-resolver` concurrent-switch non-divergence (mutating mock active workspace mid-dispatch cannot split `delegationWorkspaceId`, `activeWorkspaceId`, or `init.resolvedCwd`).
    - Proves prep-only BYOK lease zeroization before iterator `.next()`, escaped-lease throw, zero plaintext key bytes in `JSON.stringify(initPayload)`, `WorkspaceMode` support vs `command_center` parity, and startup-throw rollback symmetry.
  - `boundary-guard.test.ts`:
    - Reuses `apps/web-platform/test/approval/source-scan.ts` (`importClosure`, `moduleEdges`, `codeTree`, `PRODUCTION_TREES`, `PRODUCTION_FILES`, `globPrefix`, `overlay`):
      1. Scan 1 (Core): transitive type+runtime closure of `test/remote-query-spike/{protocol,framing,remote-query}.ts` has `unresolved.length === 0`, zero in-repo edges outside `test/remote-query-spike/{protocol,framing,remote-query}.ts` (plus type-only `@anthropic-ai/claude-agent-sdk`), and `moduleEdges` on every closure file stays inside closed package allowlist `["node:crypto", "zod", "zod/v4", "@anthropic-ai/claude-agent-sdk"]` (denying `node:net`, `node:tls`, `node:child_process`, `@grpc/*`, `lib/supabase/*`, `server/*`).
      2. Scan 2 (Executor query construction): transitive runtime closure of `test/remote-query-spike/executor-query.ts` and `executor-worker.ts` has zero edges to `lib/supabase/*`, `server/byok*`, `server/cc-dispatcher*`, `control-plane-prep.ts`.
      3. Scan 3 (Zero production leakage): every code file across `PRODUCTION_TREES` + `PRODUCTION_FILES` (plus `extraProdFiles` seam for `overlay()` mutation tests, with `globPrefix` support) has zero edges resolving into `test/remote-query-spike/`.
    - Executes all 5 Mutation Matrix rows (4 RED + 1 non-canonical must-PASS).

#### Phase 5: Protocol Spec, Measured Results Note, & Full Local Gate Verification

- **Deliverables:**
  - `knowledge-base/project/s4-remote-query-protocol-spec.md`: Normative protocol specification (framing, strict Zod schemas, state machines, credit flow control, dual-transport bindings, Managed Agents worker lifecycle, collapsed approvals, `egress_state`, error/crash/Dual-Signal Precedence semantics, executor quiesce barrier before `handleCcCloseQuery` replication, multi-tenant SDK hygiene + `ADR-354` invariants, and reserved Stage-1 extensions: `jwt_refresh`, `interrupt`, `tool_rpc`, `telemetry`).
  - `knowledge-base/project/s4-remote-query-spike-results.md`: Real measured scoreboard against `ADR-355` T1 criteria (from actual Vitest run output, never synthetic numbers), 14-block / 2,165-LOC `realSdkQueryFactory` cut table, honest caveats (`ADR-354` pass-through credential & sandbox-netns gap → S3 `#9845`; `ExecutionGrants` + `soleur_platform` `tool_rpc` + Stage-3 remote-FS caveat; `byok-resolver.ts` `preResolvedWorkspaceId` signature addition; `handleCcCloseQuery` quiesce barrier), refined Stage-1 file/LOC estimate vs T1's `<= 45 files / <= 5.5k LOC` gate, and explicit `## Verdict: PASS` (or `FAIL` + fallback re-scope).
- **Verification commands:**
  - `bash scripts/check-adr-ordinals.sh`
  - `bun test plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts`
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/remote-query-spike/ test/repo-wide-containment.test.ts test/eslint-config.test.ts`
  - `cd apps/web-platform && npm run typecheck && npm run lint`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `git diff --name-only origin/main` confirms zero edits outside `knowledge-base/` and `apps/web-platform/test/remote-query-spike/`.

## Files to Create

1. `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (~300 LOC)
2. `knowledge-base/project/s4-remote-query-protocol-spec.md` (~260 LOC)
3. `knowledge-base/project/s4-remote-query-spike-results.md` (~260 LOC)
4. `apps/web-platform/test/remote-query-spike/protocol.ts` (~220 LOC)
5. `apps/web-platform/test/remote-query-spike/framing.ts` (~160 LOC)
6. `apps/web-platform/test/remote-query-spike/transports.ts` (~230 LOC)
7. `apps/web-platform/test/remote-query-spike/remote-query.ts` (~320 LOC)
8. `apps/web-platform/test/remote-query-spike/executor-query.ts` (~120 LOC)
9. `apps/web-platform/test/remote-query-spike/executor-worker.ts` (~260 LOC)
10. `apps/web-platform/test/remote-query-spike/control-plane-prep.ts` (~190 LOC)
11. `apps/web-platform/test/remote-query-spike/fixtures/recorded-sdk-stream.ts` (~160 LOC)
12. `apps/web-platform/test/remote-query-spike/remote-query-parity.test.ts` (~320 LOC)
13. `apps/web-platform/test/remote-query-spike/remote-query-backpressure.test.ts` (~210 LOC)
14. `apps/web-platform/test/remote-query-spike/factory-split.test.ts` (~190 LOC)
15. `apps/web-platform/test/remote-query-spike/boundary-guard.test.ts` (~150 LOC)

## Files to Edit

None. (Zero edits to live production files under `apps/web-platform/{server,lib,app,components,hooks,scripts,infra}` or existing ADRs.)

## Open Code-Review Overlap

2 open `code-review` issues reference `apps/web-platform/server/cc-dispatcher.ts` (queried via `gh issue list --label code-review --state open --limit 200`):

- **#3243 (`arch: decompose cc-dispatcher.ts into focused modules`):** **Acknowledge** — S4 deliberately keeps live `apps/web-platform/server/cc-dispatcher.ts` untouched and prototypes the control-plane vs executor cut strictly in `apps/web-platform/test/remote-query-spike/`; `#3243` remains open and will be directly informed by S4's 14-block split audit when Stage 1 lands.
- **#3242 (`review: tool_use WS event lacks raw name field for agent consumers`):** **Acknowledge** — Orthogonal WS event payload concern in live `cc-dispatcher.ts`; untouched by S4's test-only spike.

## Architecture Decision (ADR/C4)

### ADR

- **Create `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`** (provisional ordinal `ADR-355`, verified against freshly fetched `origin/main` where `ADR-354` is highest; re-verified before merge via `scripts/check-adr-ordinals.sh`).
- **One-line decision:** Rich-shape Stage-0 pre-run draft (`status: proposed`, no `adr:` frontmatter key) for `#9854` defining the per-session sandboxed executor topology, amending ADR-068 §8 and ADR-075 Option B, aligning with `ADR-325` Flip Fact F2 / Pass-2 / `ADR-354`, fixing pre-run numeric pass/fail criteria for S4 (CTO ruling T1), and holding reserved Stage-0 criteria tables for S0–S6.

### C4 views

No C4 `.c4` edits in this PR. All three C4 model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) were read in full and `bash plugins/soleur/test/c4-count-parity.test.sh` ran green (13 passed, 0 failed):

- **(a) External human actors checked:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — S4 introduces zero new human actors and changes no actor surface.
- **(b) External systems / vendors checked:** `anthropic`, `github`, `cloudflare`, `doppler`, `stripe`, `betterstack`, `sentry`, `flagsmith`, etc. — S4 introduces zero new external systems or vendors (all prototype execution runs locally in Vitest over inherited fd-3 socketpair / loopback mTLS with synthetic fixtures).
- **(c) Containers / data stores checked:** `platform.webapp.api`, `platform.engine.claude`, `platform.webapp.egressForwarder`, `platform.webapp.egressInjector`, `platform.webapp.egressHook`, `platform.infra.supabase`, `platform.infra.approvalStore` — S4 modifies zero live containers, zero production execution paths, and zero persistent stores.
- **(d) Actor↔surface access relationships checked:** Unchanged; no production routing or authorization boundary changes in Stage 0.
- **Sequencing:** Mirroring `ADR-325`'s precedent (no C4 element during the Stage-0 spike; components added when production topology lands), `executorSupervisor` and `tenantSandbox` C4 elements are sequenced with Stage 1 once Stage-0 spikes S1–S6 report and `#9854` flips out of `proposed`.

### Sequencing

`ADR-355` lands now with `status: proposed` so S4's numeric pass/fail criteria are committed before the spike runs. Issue `#9854` remains **OPEN** (PR body uses `Closes #9846` and `Ref #9842, #9854` — never `Closes #9854`) until S1–S6 complete and finalize the ADR to `adopting`/`accepted`.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| **Raw `socket.pause()` on full `recvQueue` instead of protocol `credit` frames** | Head-of-line blocks and deadlocks `approval_request`, `fatal`, and `exit` frames on a single duplex stream when the slow WS consumer pauses (SpecFlow F1). Credit window for `sdk_message` only + fail-closed parent fuse bounds memory with zero control-plane blocking. |
| **Named `mkdtempSync` Unix domain socket path for `SocketpairTransport`** | Violates Spec G2's no-filesystem-socket rule for the single-host stream form and introduces `0700` dir / `108-byte sun_path` / SIGKILL-cleanup hazards; Node's inherited fd-3 anonymous socketpair (`stdio[3] = "pipe"`, `server/egress-chain.ts:1371`) is simpler and strictly kernel-private. |
| **NDJSON (newline-delimited JSON) over raw stdio/socket** | Requires scanning unbounded byte streams for `\n` before bounding allocation (OOM hazard on hostile/malformed executor output); rejected by CTO ruling T2 in favor of 4-byte `uint32BE` length-prefixed framing with pre-allocation `4 MiB` cap. |
| **gRPC (`@grpc/grpc-js` + `.proto`) as the `RemoteQuery` core wire protocol** | `@grpc/grpc-js` is a `devDependency` only (`apps/web-platform/package.json:87`), violates the transport-neutral core precedent (`test/credential-broker/transport-boundary.test.ts:54`), and does not fit an inherited single-host socketpair fd stream (CTO ruling T2). |
| **Keep BYOK ALS lease open during streaming or pass plaintext API key in `init`** | Violates `byok-lease.ts` zeroize-before-stream and lease-escape invariants, leaks plaintext keys across the protocol wire into executor memory, and contradicts G5/FR4 (CTO ruling T3). |
| **Place spike code in `apps/web-platform/scripts/spike/`** | `scripts/` is inside `PRODUCTION_TREES` (`test/approval/source-scan.ts:601`); `apps/web-platform/test/remote-query-spike/` guarantees complete structural isolation from production trees while getting full Vitest/TypeScript/ESLint CI coverage (CTO ruling T4). |
| **Mark `ADR-355` `status: active` before S0–S6 report** | Falsely records an unmeasured Stage-0 topology as current production truth and violates Epic `#9842` / `#9854` sequencing (CTO ruling T5). |

## User-Brand Impact

- **If this lands broken, the user experiences:** No hosted user impact in Stage 0 — S4 modifies zero live production execution paths, routes, migrations, or container images; a broken S4 spike fails CI locally/in GitHub Actions only. (For Epic `#9842` Stage 1, which this protocol informs, a broken isolation or approval boundary would be a `single-user incident` cross-tenant exposure or dead Concierge session.)
- **If this leaks, the user's data / workflow / money is exposed via:** No live tenant credentials, PII, or production sessions touch S4's test/prototype paths (synthetic decoy credentials and recorded synthetic fixtures only). In Stage 1, leaking a plaintext BYOK key or session claim secret across the executor boundary would expose a tenant's workspace/API key (`single-user incident`), which S4's `credentialHandle` boundary, `stdin`-only SHA-256 verifier delivery, and `timingSafeEqual` claim auth explicitly prototype against.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Chosen `none` rather than `single-user incident` because this Stage-0 PR ships strictly test/prototype code under `apps/web-platform/test/remote-query-spike/` and `status: proposed` architecture/results documentation under `knowledge-base/`, with zero edits to live production execution paths; Stage 1 carries `single-user incident`.
- *Scope-out override:* `threshold: none, reason: Stage 0 Spike S4 ships only test/prototype code outside PRODUCTION_TREES and proposed-status documentation, with zero mutations to live production execution paths or sensitive paths.`

## Observability

```yaml
liveness_signal:
  what: "CI Vitest unit-project execution of apps/web-platform/test/remote-query-spike/*.test.ts + scripts/check-adr-ordinals.sh + recorded S4 verdict in knowledge-base/project/s4-remote-query-spike-results.md"
  cadence: "per-PR and per-push to main (GitHub Actions CI test job)"
  alert_target: "PR required checks (CI test job & guards-ruleset adr-ordinals check)"
  configured_in: "apps/web-platform/vitest.config.ts:86-88 and scripts/check-adr-ordinals.sh:1-110"

error_reporting:
  destination: "GitHub Actions CI job output and Vitest structured assertion diffs (no runtime Sentry emission — test/prototype paths only, zero production runtime surface)"
  fail_loud: "Non-zero exit from vitest run, tsc --noEmit, eslint, or check-adr-ordinals.sh, plus explicit FAIL verdict line in s4-remote-query-spike-results.md if any ADR-355 T1 threshold is breached"

failure_modes:
  - mode: "Protocol frame parity drift, approval latency breach, unbounded slow-WS buffering, crash gate-leak, or boundary-guard violation"
    detection: "Vitest assertions in remote-query-parity.test.ts, remote-query-backpressure.test.ts, factory-split.test.ts, and boundary-guard.test.ts run on every CI build"
    alert_route: "GitHub Actions CI required check failure on PR"
  - mode: "ADR-355 ordinal collision or forbidden frontmatter adr: key"
    detection: "scripts/check-adr-ordinals.sh in guards-ruleset CI check"
    alert_route: "GitHub Actions guards-ruleset failure on PR"
  - mode: "Production code accidentally imports spike prototype or spike escapes app-local containment"
    detection: "boundary-guard.test.ts (PRODUCTION_TREES scan) and test/repo-wide-containment.test.ts"
    alert_route: "GitHub Actions CI unit-test failure on PR"

logs:
  where: "GitHub Actions workflow run logs and committed benchmark summary in knowledge-base/project/s4-remote-query-spike-results.md"
  retention: "90 days (GitHub Actions default) and permanent in git history for s4-remote-query-spike-results.md"

discoverability_test:
  command: "grep -qE '^## Verdict: (PASS|FAIL)' knowledge-base/project/s4-remote-query-spike-results.md && grep -q '^status: proposed' knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md && printf 'S4_SPIKE_ARTIFACTS_OK\\n'"
  expected_output: "S4_SPIKE_ARTIFACTS_OK"
```

## Encryption Posture

```yaml
# Zero persistent data stores introduced in Stage 0 Spike S4.
# Note on SocketpairTransport: uses a kernel-inherited anonymous AF_UNIX socketpair on fd 3
# (spawn stdio[3] = "pipe", never traverses a network interface and has no filesystem path;
# authenticated by kernel fd inheritance + SHA-256 verified per-session claim secret). Because it is
# local non-network kernel IPC with no certificates, it is not an in_transit network connection.
at_rest: []
in_transit:
  - connection: "Control-plane RemoteQuery client -> Executor worker (FramedMtlsTransport, prototype loopback 127.0.0.1)"
    enforced_at: "apps/web-platform/test/remote-query-spike/transports.ts:createFramedMtlsTransport (tls.createServer with requestCert:true, rejectUnauthorized:true / tls.connect with servername:'localhost', rejectUnauthorized:true)"
    tls: "TLSv1.3 mutual TLS (minVersion/maxVersion: 'TLSv1.3', separate ephemeral ECDSA P-256 serverRoot and clientRoot via server/egress-chain/x509.ts, serverAuth DNS:localhost and clientAuth leaf certs, peer fingerprint256 verification) + SHA-256 verified per-session claim secret via crypto.timingSafeEqual"
    cert_verification: "on"
    does_not_defend: "Same-host root compromise inspecting process memory or loopback keys, compromised control plane, or unpatched OpenSSL/Node TLS bugs; prototype-only loopback transport carrying synthetic test data only"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — S4 Transport-Neutrality & Zero-Production-Leakage Boundary Guard

**Property.** Neither the `RemoteQuery` protocol core (`protocol.ts`, `framing.ts`, `remote-query.ts`) nor the executor query-construction path (`executor-query.ts`, `executor-worker.ts`) imports any forbidden transport/runtime/DB/BYOK module, and zero files across the entire production codebase (`PRODUCTION_TREES` + `PRODUCTION_FILES`) import any file under `apps/web-platform/test/remote-query-spike/`.

**Assembly.** Structural AST walk via `importClosure`, `moduleEdges`, `globPrefix`, and `codeTree` from `apps/web-platform/test/approval/source-scan.ts` over three chokepoints: (1) the transitive type-and-runtime `importClosure` of `test/remote-query-spike/{protocol,framing,remote-query}.ts` (asserting `unresolved.length === 0`) PLUS `moduleEdges` on every closure file checked against a closed package allowlist (`["node:crypto", "zod", "zod/v4", "@anthropic-ai/claude-agent-sdk"]`, catching `node:net`, `node:tls`, `node:child_process`, `@grpc/*`, `lib/supabase/*`, `server/*`), (2) the transitive runtime `importClosure` + `moduleEdges` of `test/remote-query-spike/{executor-query,executor-worker}.ts` checked against denied control-plane specifiers (`lib/supabase/*`, `server/byok*`, `server/cc-dispatcher*`, `control-plane-prep.ts`), and (3) every code file yielded by `PRODUCTION_TREES.flatMap(d => codeTree(APP_ROOT, d))` plus `PRODUCTION_FILES` (plus an injectable `extraProdFiles` seam for `overlay()` mutation tests) checked via `moduleEdges` (including `globPrefix` for `import.meta.glob`) for any edge resolving into `test/remote-query-spike/`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Plant `import tls from "node:tls"` into `test/remote-query-spike/remote-query.ts` via `overlay()` (transport package leaks into core — proves `moduleEdges` package check fires despite `importClosure` skipping packages) | RED |
| 2 | Plant `import { createServiceClient } from "@/lib/supabase/service"` into `test/remote-query-spike/executor-query.ts` via `overlay()` (DB/service-role leaks into executor query construction) | RED |
| 3 | Plant a second file `server/z-second-prod-file.ts` (passed via `extraProdFiles` + `overlay()`) after compliant files in `PRODUCTION_TREES` importing `"../test/remote-query-spike/protocol"` (second-member check after compliant first) | RED |
| 4 | Dispatch vacuity check: pass an empty file list / empty closure to the guard helper and assert the guard throws on zero-files-checked (anti-vacuity floor `checkedCoreFiles >= 3`, `checkedExecutorFiles >= 2`, `checkedProdFiles >= 50`) | RED |
| 5 | Harness mutation + non-canonical must-PASS input: plant a compliant helper `test/remote-query-spike/extra-helper.ts` importing only `"node:crypto"` and `"zod"` (not identical to canonical files) and assert the guard stays GREEN | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Draft ADR for #9854 with pre-run numeric pass/fail criteria for S4 (and placeholders for S0-S6)" `[brief]` / "Fixed in the ADR before the run: parity of emitted frames vs the in-process path, approval round-trip latency, no unbounded buffering under a slow WebSocket client, refined LOC/file estimate." `[issue #9846]` / "Must: State that it amends ADR-068 section 8 ... and ADR-075 Option B; carry the #9773 satisfied-vs-overridden accounting ... Record the Nomad/k8s and sustained-concurrency triggers ... threat model (spec T1-T13) ... Relate: ADR-068, ADR-075, ADR-122, ADR-143, ADR-161, ADR-243, ADR-100, ADR-119, ADR-272, both ADR-030 files (cite by filename), ADR-118" `[issue #9854]` | Phase 1 / `ADR-355-tenant-sandboxed-executor-topology.md` | mapped |
| 2 | "Prototype RemoteQuery implementing the Query surface the runner uses (iteration + close()), plugged via QueryFactoryArgs, with approvals collapsed into one approval_request / approval_decision pair, evaluated over both inherited socketpair stream and framed network/mTLS-ready transport (runtime-neutral, modeling Anthropic Managed Agents worker lifecycle: claim, per-session secret, drain/reclaim, SIGTERM teardown, SDK hygiene)" `[brief]` | Phase 2 / `protocol.ts`, `framing.ts`, `transports.ts`, `remote-query.ts`, `executor-query.ts`, `executor-worker.ts` | mapped |
| 3 | "Replay a recorded SDKMessage stream, run a canUseTool + review-gate round trip, map executor crash to CLI-exit-equivalent in the iterator, cancel pending gates on death, prove bounded backpressure under a slow WebSocket client" `[brief]` / `[issue #9846]` | Phase 3 / `fixtures/recorded-sdk-stream.ts`, `remote-query-parity.test.ts`, `remote-query-backpressure.test.ts` | mapped |
| 4 | "Audit and prototype the cut of realSdkQueryFactory into control-plane prep vs query construction, explicitly checking cwd/workspace divergence and lease-closure ordering around setDelegationContext" `[brief]` / `[issue #9846]` | Phase 4 / `control-plane-prep.ts`, `executor-query.ts`, `factory-split.test.ts`, and audit section in `s4-remote-query-spike-results.md` | mapped |
| 5 | "Produce the S4 protocol spec, measured benchmark/parity results note under knowledge-base/project/, and refined LOC/file estimate for Stage 1." `[brief]` / "Deliverable: Protocol spec + refined size estimate for the plan." `[issue #9846]` | Phase 5 / `s4-remote-query-protocol-spec.md`, `s4-remote-query-spike-results.md` | mapped |
| 6 | "Spike code lives cleanly in test/prototype paths without changing live production execution paths." `[brief]` | Phase 4 / `boundary-guard.test.ts` + zero entries in `## Files to Edit` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` | Ask 1 ("Draft ADR for #9854 with pre-run numeric pass/fail criteria for S4 (and placeholders for S0-S6)") | asked |
| `apps/web-platform/test/remote-query-spike/{protocol,framing,transports,remote-query,executor-worker}.ts` | Ask 2 ("Prototype RemoteQuery implementing the Query surface the runner uses (iteration + close()), plugged via QueryFactoryArgs, with approvals collapsed into one approval_request / approval_decision pair, evaluated over both inherited socketpair stream and framed network/mTLS-ready transport (runtime-neutral, modeling Anthropic Managed Agents worker lifecycle: claim, per-session secret, drain/reclaim, SIGTERM teardown, SDK hygiene)") | asked |
| `apps/web-platform/test/remote-query-spike/fixtures/recorded-sdk-stream.ts`, `remote-query-parity.test.ts`, `remote-query-backpressure.test.ts` | Ask 3 ("Replay a recorded SDKMessage stream, run a canUseTool + review-gate round trip, map executor crash to CLI-exit-equivalent in the iterator, cancel pending gates on death, prove bounded backpressure under a slow WebSocket client") | asked |
| `apps/web-platform/test/remote-query-spike/control-plane-prep.ts`, `executor-query.ts`, `factory-split.test.ts` | Ask 4 ("Audit and prototype the cut of realSdkQueryFactory into control-plane prep vs query construction, explicitly checking cwd/workspace divergence and lease-closure ordering around setDelegationContext") | asked |
| `knowledge-base/project/s4-remote-query-protocol-spec.md`, `knowledge-base/project/s4-remote-query-spike-results.md` | Ask 5 ("Produce the S4 protocol spec, measured benchmark/parity results note under knowledge-base/project/, and refined LOC/file estimate for Stage 1.") | asked |
| `apps/web-platform/test/remote-query-spike/boundary-guard.test.ts` | Ask 6 ("Spike code lives cleanly in test/prototype paths without changing live production execution paths.") & Ask 2 ("runtime-neutral") — also enforces transport-neutral core invariant per `test/credential-broker/transport-boundary.test.ts` precedent | asked |

### Split Assessment

- Subsystems touched: 2 — `knowledge-base`, `apps/web-platform` (test-only subtree)
- Planned files: 15 | Estimated changed lines: ~3,350 (all new test/prototype + docs files; 0 lines modified in production code)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — exceeds the 800-line advisory threshold because S4 combines the `#9854` draft ADR, dual-transport `RemoteQuery` prototype + worker + parity/backpressure/factory-split test suites, protocol spec, and measured results note in one cohesive Stage-0 spike (`#9846`); splitting the pre-run ADR from the spike results would fracture `#9846`'s single-PR deliverable contract, and zero production lines are touched.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Pre-run ADR-355 draft for `#9854`):** `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` exists with frontmatter `status: proposed`, no `adr:` key, and all 8 rich-ADR sections; explicitly amends ADR-068 §8 and ADR-075 Option B; aligns with `ADR-325` (Flip Fact F2, widened S3, carrier/criteria 1,5,6 re-measurement, Pass-2 S0–S12, measured-contingency EU/managed posture) and `ADR-354` (loopback netns & pass-through gap); records `#9773` deferral accounting, Nomad/k8s & sustained-concurrency triggers, threat model T1–T13 + accepted residuals, TR5/NG10 fallback rung, verified ADR cross-references (including both `ADR-030` filenames and Epic `#6641`), CTO-ruled S4 pre-run numeric pass/fail thresholds (T1), and reserved S0–S6 criteria tables (incl. 6 TR4 metrics for S1a/S1b). Issue `#9854` stays OPEN (not closed by this PR).
- [ ] **AC-2 (`RemoteQuery` plugged into real `soleur-go-runner`):** `RemoteQuery` (`satisfies Query`, zero `as any`, non-frozen for `tapAgentAuthFailure`) implements `AsyncGenerator<SDKMessage, void>` + `close()` and plugs into `createSoleurGoRunner({ queryFactory })` (`apps/web-platform/server/soleur-go-runner.ts`) via `QueryFactoryArgs` without modifying `soleur-go-runner.ts` or any production file.
- [ ] **AC-3 (Dual transport + Managed Agents lifecycle + SDK hygiene):** Both `SocketpairTransport` (inherited fd-3 anonymous socketpair via `stdio[3] = "pipe"`, zero filesystem socket) and `FramedMtlsTransport` (TLS 1.3 mTLS via `@/server/egress-chain/x509` with separate `serverRoot`/`clientRoot`, `requestCert: true`, `rejectUnauthorized: true`, `dnsNames: ["localhost"]`, `servername: "localhost"`, peer fingerprint verification) pass the full protocol test matrix: hardened 4-byte `uint32BE` framing (`<= 4 MiB`), versioned `claim` + `crypto.timingSafeEqual` SHA-256 verifier delivered over `stdin` (rejecting wrong secret, wrong length, pre-claim `init`, duplicate `claim`, wrong `protocolVersion`), negative mTLS handshakes, `drain`/reclaim, `SIGTERM` teardown, and multi-tenant SDK hygiene (`settingSources: []`, per-tenant `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, immutable `cwd`, `ADR-354` env invariants, explicit tool allowlist).
- [ ] **AC-4 (100% multi-turn stream replay parity):** Replaying the recorded multi-turn `SDKMessage` corpus (Turn 1 `queryReused: false`, Turn 2 `queryReused: true` on distinct `events2`, `respondToToolUse`, and `system:init` passthrough for `tapAgentAuthFailure`) through `createSoleurGoRunner` over both transports emits 100% structurally identical `DispatchEvents` vs the in-process `Query` oracle (0 dropped, 0 reordered, 0 mutated frames).
- [ ] **AC-5 (Collapsed approval round-trip + latency gate):** `canUseTool` + review-gate round trips (Bash review gate + `bashApprovalCache` hit on 2nd call; concurrent multi-gate `waiting_for_user` ref-count with `StatusGuard`; single-flight `autonomous_disclosure` coalescing + `verifyAutonomousAck` + `ack_posture` + cross-kind & `NaN` rejection; `approval_cancel` + late-decision no-op; `egress_state` live revocation; executor-sent `ack_posture` rejection) pass over both transports, and `>= 100` measured round trips satisfy T1 (`socketpair` p95 `<= 15 ms` / max `<= 50 ms`; `framed mTLS` p95 `<= 30 ms` / max `<= 100 ms`).
- [ ] **AC-6 (Crash equivalence, error fidelity, & pending gate cancellation):** Executor `SIGKILL` (pre-ready, mid-frame, mid-approval), abrupt/half-closed EOF, and unsolicited `SIGTERM` reject the `RemoteQuery` iterator with `RemoteQueryCliExitError` (`onWorkflowEnded({ status: "internal_error" })`), never ending cleanly (`{ done: true }`), cancel 100% of pending approval/review-gate promises within `<= 500 ms` (p95 `<= 100 ms`) with 0 leaked timers/resolvers; orderly `close()` (including `startEntry.cancelled` before `.next()`) resolves `.next()` `{ done: true }` cleanly with 0 unhandled rejections; Dual-Signal Precedence preserves `SDK_STALE_RESUME_SESSION_ID` (with full cold re-dispatch verifying Executor #1 exit does not clobber Executor #2) and `RuntimeAuthError("denied_jti", msg)` (`session_revoked`).
- [ ] **AC-7 (Bounded credit-based backpressure without deadlock):** Streaming `>= 2,000` large frames (`>= 16 MiB`) against a burst-stall slow WebSocket client simulator over both transports maintains in-flight queue depth `<= 64 frames / 4 MiB`, post-GC parent `heapUsed` delta `<= 32 MiB`, 0 dropped/reordered frames, full delivery after unblock, `< 30 ms` concurrent `approval_request` round trip while `recvQueue` stays full, and fail-closed `ProtocolBackpressureViolationError` against a credit-ignoring peer.
- [ ] **AC-8 (`realSdkQueryFactory` cut prototype & audit):** `control-plane-prep.ts` + `executor-query.ts` + `factory-split.test.ts` verify `#4767` + `byok-resolver` concurrent-switch non-divergence, prep-only BYOK lease zeroization before iterator `.next()` with all 6 `QueryFactoryArgs` sinks (`setDelegationContext`, `setAuthScheme`, `setBashAutonomous`, `setReplayContext`, `onResumeDropped`, `hasReplayContext`), zero plaintext key bytes in `RemoteQueryInitPayload`, stubbed relay `Buffer` zeroization on close/crash/rollback, support vs `command_center` `WorkspaceMode` parity, and startup-throw rollback symmetry.
- [ ] **AC-9 (Protocol spec & measured results deliverables):** `knowledge-base/project/s4-remote-query-protocol-spec.md` and `knowledge-base/project/s4-remote-query-spike-results.md` are committed with real measured benchmark numbers from the executed Vitest run, the 14-block / 2,165-LOC `realSdkQueryFactory` cut table, honest `ADR-354` / `ExecutionGrants` / `soleur_platform` / `byok-resolver` / `handleCcCloseQuery` quiesce-barrier caveats, refined Stage-1 file/LOC estimate vs T1's `<= 45 files / <= 5.5k LOC` gate, and an explicit `## Verdict: PASS` (or `FAIL` + fallback re-scope).

### Non-Functional Requirements

- [ ] **NFR-1 (Zero production mutation):** `git diff --name-only origin/main` touches ONLY files under `knowledge-base/` and `apps/web-platform/test/remote-query-spike/` (zero files in `PRODUCTION_TREES` or `PRODUCTION_FILES`); `boundary-guard.test.ts` passes all 5 mutation-matrix assertions.
- [ ] **NFR-2 (NFR register assessment):** `ADR-355` includes an explicit NFR register assessment (`NFR-001`, `NFR-007`, `NFR-024`, `NFR-026`, `NFR-033`, `NFR-038`) noting zero production NFR status change during Stage-0 spike S4 and naming which NFRs Stage 1 will move.
- [ ] **NFR-3 (App-local containment & lint ratchet):** `apps/web-platform/test/repo-wide-containment.test.ts` passes (zero `../../../` hops or repo-root tokens even in comments) and `apps/web-platform/test/eslint-config.test.ts` passes with 0 new ESLint warnings or errors (binding-less `catch { ... }`, no yield-less `async function*`).

### Quality Gates

- [ ] `bash scripts/check-adr-ordinals.sh` exits 0.
- [ ] `bun test plugins/soleur/test/adr-frontmatter-ordinal-guard.test.ts` exits 0.
- [ ] `cd apps/web-platform && ./node_modules/.bin/vitest run test/remote-query-spike/ test/repo-wide-containment.test.ts test/eslint-config.test.ts` passes 100%.
- [ ] `cd apps/web-platform && npm run typecheck && npm run lint` exits 0 with zero errors/warnings introduced.
- [ ] `bash plugins/soleur/test/c4-count-parity.test.sh` exits 0 (13/13 passed).

## Domain Review

**Domains relevant:** Engineering (CTO), Operations (COO), Product (CPO), Legal (CLO) — carried forward from Epic `#9842` brainstorm/spec (`knowledge-base/project/specs/archive/20261118-115528-feat-tenant-executor-topology/spec.md` §Domain Review) plus fresh CTO technical rulings T1–T5 (`2026-12-26`).

### Engineering (CTO)

**Status:** reviewed (binding rulings T1–T5 recorded 2026-12-26 in `decision-challenges.md`)
**Assessment:** Fixed pre-run quantitative pass/fail criteria (T1), length-prefixed 4 MiB binary framing + dual `SocketpairTransport`/`FramedMtlsTransport` adapters (T2), strict two-phase `realSdkQueryFactory` split with pre-lease workspace snapshot and opaque `credentialHandle` noting the `ADR-354` pass-through credential gap (T3), `apps/web-platform/test/remote-query-spike/` isolation outside `PRODUCTION_TREES` (T4), and `ADR-355` `status: proposed` keeping `#9854` open until S1–S6 report (T5).

### Legal (CLO) / Operations (COO) / Product (CPO)

**Status:** reviewed (carry-forward from Epic `#9842` spec; no net-new Stage-0 S4 legal/ops/product surface)
**Assessment:** S4 ships synthetic test/prototype code and a `status: proposed` ADR draft with zero new sub-processors, zero production data movement, zero paid vendor spend, and zero UI surfaces. All CLO/CPO/COO obligations for Epic `#9842` remain tracked on their dedicated Stage-0 issues (`#9851`, `#9852`, `#9853`) and Stage-1 gates. Product/UX Gate tier: **NONE** (mechanical UI-surface override checked: zero files match `ui-surface-terms.md`).

## Test Scenarios

*(Differential oracle methodology follows `plugins/soleur/skills/plan/references/differential-migration-testing.md`: the existing in-process `Query` passed into `createSoleurGoRunner` is the oracle; `RemoteQuery` over both transports is run side-by-side on the exact same recorded multi-turn `SDKMessage` corpus and asserted for 100% structural equality.)*

### Unit Tests (`unit`)

- **T-U1 (`unit` — framing edge cases):** Given `FrameDecoder` with `MAX_FRAME_BYTES = 4 MiB`, when fed byte-by-byte 4-byte `uint32BE` header splits, coalesced multi-frame chunks, a zero-length header (`0x00000000`), an oversized header (`4 MiB + 1`), an invalid UTF-8 payload, an unknown key (`z.strictObject`), and a truncated mid-frame EOF (`assertCleanEof()`), then split/coalesced frames decode identically in FIFO order, zero-length/oversized/invalid-UTF-8/unknown-key/truncated-EOF all fail closed (with latched `failed` state and pre-allocation rejection on `> 4 MiB`), and `encodeFrame` rejects `0` or `> 4 MiB`.
- **T-U2 (`unit` — claim auth, state machine, & mTLS negative controls):** Given `executor-worker` in `PARKED`, when sent an invalid secret, a wrong-length secret (must NOT throw `RangeError`), a pre-claim `init`, a second/replayed `claim` after valid claim, or `protocolVersion: 99`, then the worker fails closed (`fatal` + non-zero exit); given `FramedMtlsTransport`, missing client cert, wrong-CA client cert, `serverAuth` cert presented as client cert, and mismatched `servername` all fail the TLS 1.3 handshake.
- **T-U3 (`unit` — `#4767` & `byok-resolver` non-divergence):** Given `prepareRemoteQueryControlPlane` with a mock workspace resolver that flips active workspace mid-dispatch, when prep executes, then `delegationWorkspaceId`, `activeWorkspaceId`, and `init.resolvedCwd` all match the single pre-lease snapshot (`workspaceA`).
- **T-U4 (`unit` — BYOK lease closure, relay `Buffer` zeroization, & sinks):** Given `prepareRemoteQueryControlPlane` with tracked plaintext key buffers, when prep returns `RemoteQuery` before `.next()` is called, then all 6 `QueryFactoryArgs` sinks (`setDelegationContext`, `setAuthScheme`, `setBashAutonomous`, `setReplayContext`, `onResumeDropped`, `hasReplayContext`) have fired, the BYOK plaintext buffer is zeroized (`every(b => b === 0)`), accessing the escaped lease throws, `JSON.stringify(initPayload)` contains zero occurrences of the plaintext key, and closing/failing `RemoteQuery` zeroizes and deletes the stubbed relay's `credentialHandle → Buffer` entry.
- **T-U5 (`unit` — Guard 1 mutation matrix):** Given `boundary-guard.test.ts` using `overlay()` + `extraProdFiles`, when executing all 5 rows of the `## Guard Contract` Mutation Matrix (transport package leak into core, DB leak into `executor-query.ts`, second-member production file importing spike, zero-files dispatch vacuity, and compliant extra helper), then rows 1–4 fail RED and row 5 passes GREEN.

### Integration Tests (`integration`)

- **T-I1 & T-I1b (`integration` — multi-turn differential `SDKMessage` replay parity on both transports):** Given the recorded multi-turn `SDKMessage` corpus (`system:init`, `assistant` text + stop-gate markup + `tool_use`, `user` `tool_use_result`, `tool_progress`, `result`, auth-failure rewrite, Turn 2 messages, `respondToToolUse`), when replayed through `createSoleurGoRunner` across Turn 1 (`queryReused: false`) and Turn 2 (`queryReused: true` with distinct `events2`) with (a) in-process oracle, (b) `RemoteQuery` + `SocketpairTransport`, and (c) `RemoteQuery` + `FramedMtlsTransport`, then all emitted `DispatchEvents` are 100% structurally identical across all three runs and `tapAgentAuthFailure` wraps `RemoteQuery` cleanly.
- **T-I2 & T-I2b (`integration` — collapsed approvals, concurrent gates, `autonomous_disclosure`, & latency benchmark):** Given a live child `executor-worker` over both transports, when executing: (a) Bash review-gate call (parent DB `waiting_for_user` + `notifyAwaitingUser(true)` -> WS -> offline notify -> `approval_decision` with `grantPrefix` -> DB `active` with `StatusGuard` + `notifyAwaitingUser(false)`; 2nd matching call hits executor `bashApprovalCache` with 0 parent RPCs), (b) 2 concurrent `approval_request`s asserting DB stays `waiting_for_user` until BOTH settle, (c) 2 concurrent un-acked autonomous Bash calls coalescing to one `autonomous_disclosure` released by `verifyAutonomousAck` + finite `ackPostureMs` + `ack_posture` (with cross-kind response, `NaN` `ackPostureMs`, duplicate `requestId`, and executor-sent `ack_posture` rejected), (d) `approval_cancel` + late-decision no-op + `egress_state` live revocation, and (e) `>= 100` approval round trips, then p95/max latencies satisfy T1 (`<= 15/50 ms` socketpair; `<= 30/100 ms` framed mTLS).
- **T-I3 & T-I3b (`integration` — crash matrix, gate cancel, `onStaleResume` re-dispatch, & cold-start cancel):** Given a live child `executor-worker` mid-turn with 3 pending `approval_request` promises, when the worker receives `SIGKILL` (and separately abrupt/half-closed EOF and unsolicited `SIGTERM`), then `RemoteQuery`'s iterator throws `RemoteQueryCliExitError` (`onWorkflowEnded({ status: "internal_error" })`) and 100% of pending gate promises reject within `<= 500 ms` (p95 `<= 100 ms`) with 0 leaked timers/resolvers; separately: (a) `fatal("stale_resume")` + immediate `process.exit(1)` triggers `onStaleResume` cold re-dispatch where Executor #2 completes cleanly while Executor #1 exits asynchronously without clobbering Executor #2; (b) `fatal("runtime_auth_denied_jti")` + immediate `process.exit(1)` triggers `onWorkflowEnded({ status: "session_revoked" })`; (c) `closeConversation` mid-cold-start (`startEntry.cancelled`) and handshake timeout (`op: "queryFactory"`) tear down cleanly with 0 leaked processes or unhandled rejections.
- **T-I4 (`integration` — `drain` + `SIGTERM` teardown & SDK hygiene):** Given a live child `executor-worker`, when parent sends `drain(graceMs)` (and separately orderly `close()`), then the worker rejects new `user_message`s, finishes or aborts cleanly, emits `exit`, resolves `.next()` `{ done: true }` (never throwing), and exits 0; inspecting `constructExecutorQuery(init)` output confirms `settingSources: []`, per-tenant `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, immutable `cwd === init.resolvedCwd`, `ADR-354` env invariants, and explicit `allowedTools`/`disallowedTools`.
- **T-I5 & T-I5b (`integration` — credit-based bounded backpressure & non-deadlock control plane):** Given a child `executor-worker` blasting `>= 2,000` large `SDKMessage` frames (`>= 16 MiB` total) against a burst-stall slow WebSocket client (`3 × 150 ms` full pause windows, one `it(...)` per transport, `< 2 s` each) over both transports, then observed `recvQueue` depth never exceeds `64 frames` or `4 MiB`, post-GC parent `heapUsed` delta stays `<= 32 MiB`, 0 frames are dropped or reordered, and all `2,000` frames arrive once unblocked; furthermore (**T-I5b**), while `recvQueue` is saturated at `64 frames / 4 MiB` with the slow WS consumer paused, an executor-emitted `approval_request` round-trips in `< 30 ms` with zero deadlock, and a credit-ignoring rogue peer trips fail-closed `ProtocolBackpressureViolationError`.

## Risks & Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| **Head-of-line deadlock between slow-WS backpressure and `approval_request`/`close`** | High (if raw `socket.pause()` used) | High | Protocol-layer `credit` window for `sdk_message` ONLY (`64 frames / 4 MiB`), keeping the socket unpaused for control frames, backed by a fail-closed parent fuse (`ProtocolBackpressureViolationError`) and verified by T-I5b. |
| **Guard 1 vs `RuntimeAuthError` `instanceof` conflict & reversed constructor args** | High (if imported directly in core) | Medium | Inject `mapFatalError` into `createRemoteQuery` from caller/harness constructing `new RuntimeAuthError("denied_jti", msg)` (`lib/supabase/tenant.ts:110-114`) so `remote-query.ts` stays 100% free of `lib/supabase/*`. |
| **`x509.ts` `mintLeaf` DNS-only SAN (`0x82`) fails TLS verify on `127.0.0.1` or missing `requestCert: true`** | High (if omitted) | High | Mint separate `serverRoot` + `clientRoot`, server leaf `dnsNames: ["localhost"]`, client `servername: "localhost"`, server `requestCert: true` + `rejectUnauthorized: true`, peer fingerprint check, plus 4 negative mTLS tests. |
| **Bare `node executor-worker.ts` breaks on extensionless TS imports vs `TS5097`** | High (if run via bare `node`) | Medium | Spawn worker via already-installed `tsx` (`spawn(process.execPath, ["--import", "tsx", workerPath])`, `package.json:111`), keeping worker erasable-syntax-only and `@/`-free. |
| **V8 GC jitter or missing `--expose-gc` in Vitest** | Medium | Low | Invoke GC via `v8.setFlagsFromString("--expose_gc"); vm.runInNewContext("gc")()` helper inside T-I5, anchor primary assertions on deterministic `maxObservedQueueFrames <= 64` / `maxObservedQueueBytes <= 4 MiB` + post-GC `heapUsed` delta `<= 32 MiB`, and report both `heapUsed` and `rss`. |
| **Async Executor #1 exit clobbers Executor #2 on `onStaleResume` / `authFailedTerminal` re-dispatch** | Medium | High | Synchronously detach parent registries in idempotent `RemoteQuery.close()`, guard all async exit/close cleanups with instance identity (`registry.get(id) === thisInstance`), and verify with full `onStaleResume` re-dispatch in T-I3b. |
| **Workspace replication (`handleCcCloseQuery`) racing a still-running executor after `RemoteQuery.close()`** | Medium | High | Specify an executor quiesce/exit barrier (with bounded SIGKILL escalation) before `replicateAndReleaseCcWorktreeLease` / `checkpointInflightWorkForConversation` in `s4-remote-query-protocol-spec.md` and Stage-1 sizing; document the Stage-3 remote-FS impact on `github_push_branch` / `edit_c4_diagram`. |
| **`repo-wide-containment.test.ts` or `eslint-config.test.ts` ratchet regression** | Medium | Medium | Avoid `../../../` and repo-root tokens even in comments, use binding-less `catch { /* reason */ }` (no `catch (_err)`), avoid yield-less `async function*`, and run both guards explicitly in Phase 5. |
| **ADR-355 ordinal collision with parallel PRs on `main`** | Low | Low | Derived `ADR-355` from freshly fetched `origin/main` (`ADR-354` latest); re-run `bash scripts/check-adr-ordinals.sh` after any merge from `origin/main` and omit `adr:` frontmatter key (`#6800`). |

### Precedent-Diff (Deepen-Plan §4.4)

- **Transport-neutrality boundary guard precedent:** `apps/web-platform/test/credential-broker/transport-boundary.test.ts` uses `source-scan.ts` (`importClosure`, `moduleEdges`, `codeTree`, `PRODUCTION_TREES`, `globPrefix`, `overlay`, `extraProdFiles`). S4's `boundary-guard.test.ts` reuses the identical AST scanner and closed-package-allowlist pattern narrowed to `test/remote-query-spike/`.
- **Ephemeral mTLS & inherited fd-3 socketpair precedent:** `apps/web-platform/server/egress-chain/x509.ts` (`mintRoot`, `mintLeaf`), `apps/web-platform/server/egress-chain.ts:1330-1334,1371`, and `apps/web-platform/server/egress-chain/protocol.ts:8,302-334`. S4's `transports.ts` and `framing.ts` mirror separate server/client roots, `DNS:localhost` + `servername: "localhost"`, inherited fd-3 anonymous socketpair (`stdio[3] = "pipe"`), `stdin`-pipe SHA-256 verifier delivery, `z.strictObject`, and latched `failed` decoder state with zero divergence from repo precedent.

## References

- Epic `#9842`, Spike `#9846`, ADR issue `#9854`, Tracking issue `#9773`, Epic `#6641`
- Archived spec: `knowledge-base/project/specs/archive/20261118-115528-feat-tenant-executor-topology/spec.md`
- Archived brainstorm: `knowledge-base/project/brainstorms/archive/20261118-115528-2026-10-08-tenant-executor-topology-brainstorm.md`
- Core codebase files inspected:
  - `apps/web-platform/server/cc-dispatcher.ts:2150-2361`, `:2516-4680`, `:5650-6850`
  - `apps/web-platform/server/soleur-go-runner.ts:1199-1380`, `:2540-2630`, `:2990-3500`
  - `apps/web-platform/server/permission-callback.ts:1-2120`
  - `apps/web-platform/server/review-gate.ts:1-168`
  - `apps/web-platform/server/approval/{gate-flow.ts,gate-types.ts,gate.ts,grants.ts}`
  - `apps/web-platform/server/agent-runner-query-options.ts:1-794`
  - `apps/web-platform/server/agent-auth-failure.ts:95-125,380-570`
  - `apps/web-platform/server/tool-attempt-telemetry.ts:30,115-120`
  - `apps/web-platform/server/byok-resolver.ts:1-383` (`:190-196`), `apps/web-platform/server/byok-lease.ts:1-160,392-563`
  - `apps/web-platform/lib/supabase/tenant.ts:99-128`
  - `apps/web-platform/server/ws-handler.ts:785-860`, `apps/web-platform/server/stream-replay-buffer.ts:1-160`
  - `apps/web-platform/server/model-relay.ts:1-233`
  - `apps/web-platform/server/egress-chain/x509.ts`, `apps/web-platform/server/egress-chain.ts:1330-1371`, `apps/web-platform/server/egress-chain/protocol.ts:1-374`
  - `apps/web-platform/test/approval/source-scan.ts:1-619`, `apps/web-platform/test/credential-broker/transport-boundary.test.ts:1-160`
  - `apps/web-platform/node_modules/@anthropic-ai/claude-agent-sdk/sdk.d.ts:2966-3375`
- Related ADRs verified by filename: `ADR-030-inngest-as-durable-trigger-layer.md`, `ADR-030-multi-tenant-deploy-substrate.md`, `ADR-068`, `ADR-075`, `ADR-100`, `ADR-113`, `ADR-118`, `ADR-119`, `ADR-122`, `ADR-143`, `ADR-161`, `ADR-243`, `ADR-272`, `ADR-278`, `ADR-309`, `ADR-311`, `ADR-325`, `ADR-354`
- Decision record: `knowledge-base/project/specs/feat-one-shot-9846-s4-remote-query-spike/decision-challenges.md`
