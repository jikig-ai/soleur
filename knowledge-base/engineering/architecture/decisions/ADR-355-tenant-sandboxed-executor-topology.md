---
title: "Tenant sandboxed executor topology (gVisor per session, supervisor, portable host contract)"
status: proposed
date: 2026-12-26
related:
  - ADR-030-inngest-as-durable-trigger-layer.md
  - ADR-030-multi-tenant-deploy-substrate.md
  - ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md
  - ADR-075-agent-sandbox-tenant-read-isolation.md
  - ADR-100-inngest-dedicated-single-host-singleton-control-plane.md
  - ADR-113-support-persona-scoped-concierge.md
  - ADR-118-proxy-cert-sans-track-the-cluster-roster.md
  - ADR-119-luks-at-rest-for-the-live-workspaces-volume.md
  - ADR-122-boot-time-delivery-and-enforcement-for-container-sandbox-security-controls.md
  - ADR-143-active-active-web-ingress-drain-gated-host-lifecycle.md
  - ADR-161-memory-backstop-via-systemd-transient-scopes.md
  - ADR-243-inngest-steps-cross-the-cloudflare-proxy-and-must-stream.md
  - ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md
  - ADR-278-opt-in-open-web-egress-via-dedicated-connect-gateway.md
  - ADR-309-durable-action-bound-approval-requests.md
  - ADR-311-credential-broker-mechanism-measured-before-built.md
  - ADR-325-egress-credential-injection-is-a-property-of-the-hop.md
  - ADR-354-agent-model-traffic-goes-through-a-loopback-relay.md
---

# ADR-355: Tenant sandboxed executor topology (gVisor per session, supervisor, portable host contract)

> **Stage-0 Pre-Run Draft (Epic `#9842`, Tracking Issue `#9854`):** This ADR is published with `status: proposed` **before** Stage-0 spikes S0–S6 execute so that numeric pass/fail thresholds are fixed prior to measurement. Issue `#9854` remains **OPEN** until S0–S6 report; this record flips to `adopting` or `accepted` (or records the TR5/NG10 fallback rung) only when `#9854` finalizes. No live production runtime topology changes in this PR.

## Context

Every hosted Concierge `/soleur:go` session currently runs the Claude Agent SDK `query()` loop, BYOK credential lease, `canUseTool`, hooks, and in-process `soleur_platform` MCP server inside the shared multi-tenant `apps/web-platform` Node process (`apps/web-platform/server/cc-dispatcher.ts:2516-4680`, currently 2,165 LOC; runner in `apps/web-platform/server/soleur-go-runner.ts`), spawning the `claude` CLI as a child process. Cron/eval jobs spawn `claude --print` in the same container, and `agent-on-spawn-requested` runs an in-process Messages-API loop.

Arm F (`#5863`, merged 2026-10-09) attempted a mount-namespace outer `bwrap` wrap (`ADR-075`), but its file-capability elevation was **reverted (`#9873`/`#9874`) and dropped**; `AGENT_OUTER_WRAP` stays flag-off in production. Live interim controls on `main` are inner `bwrap` `denyRead` + realpath hook (`#5862`, hiding sibling *content* but not filesystem existence/mount-table presence), inner-Bash tmpfs `/proc` masking (`#10032`, leaving outer CLI/file-tools on shared container `/proc`), and the no-egress `AF_UNIX` seccomp variant (`#10455`). Consequently, production still does **not** eliminate:

- Shared parent Node heap holding active session state and BYOK leases across tenants (`#9773`);
- Sibling filesystem existence/mount-table presence and shared-`$HOME` CLI metadata reads (`#10455` documented residual);
- Shared container network/IPC/PID visibility, outer-CLI `/proc/<pid>/environ`, and abstract sockets (single container user; `bwrap --uid` requires `--unshare-user`, which the shim denies).

Meanwhile, cluster-scale placement (`ADR-068`) is designed-but-dark (lease + session-router + session-proxy are fail-closed inert; tenant workspaces live on one LUKS volume attached to `web-1` per `ADR-119`), and `ADR-325` decoupled **egress credential injection** from the isolation substrate by treating injection as a property of the egress hop (measured first on Approach A self-run `iron-proxy` under `#11637`, with Cloudflare Sandbox evaluated and retired as `#9859` Arm D on 2026-12-25 with no flip fact holding).

### Amendments & Prior-Deferral Accounting

1. **Explicit Amendments:**
   - **Amends `ADR-068` Section 8 (`ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`, Phase 4a placement/trigger wording):** Replaces the deferred multi-host executor placement trigger prose with explicit Stage-0/1/2/3 delivery gates and a unified executor = placement atom (`RemoteQuery` + portable executor-host contract) so isolation delivery (Stage 1) never blocks on capacity/placement (Stage 3, gated on `ADR-068` Phase 3 GA).
   - **Amends `ADR-075` Option B (`ADR-075-agent-sandbox-tenant-read-isolation.md`):** Supersedes the live interim `bwrap` inner-sandbox posture (`#5862`/`#10032`/`#10455`, after outer-wrap Arm F was reverted/dropped under `#9873`/`#9874`) as the target multi-tenant execution boundary with one per-session isolated executor sandbox (`gVisor` `runsc`/`systrap` primary, Kata Cloud Hypervisor under S1b comparison, or hardened shared-kernel TR5 fallback if S1 fails), while retaining the existing `bwrap` controls as the live interim mechanism until Stage 1 ships.
2. **`#9773` Deferral Accounting (Satisfied vs. Overridden):**
   Every re-evaluation criterion originally recorded on `#9773` was **unmet** at Epic `#9842` kickoff (2026-10-08) and explicitly **overridden by the operator** to decouple security isolation from scale:

| `#9773` Criterion | Status at Kickoff | Disposition |
|---|---|---|
| Sustained multi-tenant concurrency (`>= 5` concurrent users / roadmap row 4.6) | Unmet (0 external hosted tenants) | Overridden by operator — isolation ships ahead of concurrency |
| Dedicated executor-host capacity trigger (`#5417` residue / `active_sessions >= 4`) | Unmet | Decoupled into Stage 2 gate (cron/eval + dedicated hosts wait for evidence) |
| `ADR-068` Phase 3 GA (git-data multi-host cutover) | Unmet | Decoupled into Stage 3 gate (cross-host placement waits for Phase 3 GA) |
| Cross-tenant isolation incident or `bwrap` CVE (Flip Fact F4) | Unmet | Proactive architectural build; F4 remains a live managed-platform flip trigger |

3. **Orchestrator & Sustained-Concurrency Triggers (Recorded Directly in This ADR):**
   - **Per-host concurrency alert:** `active_sessions >= 4` on a single tenant-serving host (observability tripwire triggering Stage-2 dedicated executor host evaluation).
   - **Fleet sizing baseline:** `~30` concurrent sandboxes per dedicated executor host (verified by S1a/S1b RAM-per-sandbox measurements).
   - **Kubernetes / Nomad (`kubernetes-sigs/agent-sandbox`) adoption trigger:** Previously recorded only in brainstorm prose as `> 100` sustained concurrent sessions (`AX` reference architecture). Under Pass 2 (2026-10-09, operator-relaxed constraints permitting k3s and a second EU provider), `k3s + agent-sandbox` (`SandboxClaim`, `WarmPool`, `Template`, `shutdownTime` TTL, `Suspended` mode) is adopted **either** when sustained concurrency exceeds `> 100` sessions **or** when S0 (`#9859`) demonstrates lower total cost of ownership than hand-building claim/pool/TTL/snapshot lifecycle in a bespoke supervisor.

### Alignment with `ADR-325` and `ADR-354`

- **`ADR-325` (`ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`):**
  - **Flip Fact F2:** Managed sandbox platform contingency becomes primary only if **S4 (`#9846`) passes** (loop + tools prove remotable) **AND S1a (`#9843`) fails** its file-I/O gate — AND the managed-platform trial + CLO gates are satisfied. (Arm D Cloudflare Sandbox completed 2026-12-25 with Decision 3's gate undischarged due to missing RFC 5280 Name Constraints and unmeasured C3/EU/unit-cost items; Approach A under `#11637` remains primary.)
  - **Widened S3 (`#9845`):** Credential brokering is widened to generic per-host egress credential injection at the hop (`#11637` Approach A interface carries into `#9842`), while Anthropic-key custody, JWT-refresh, and gVisor carrier re-measurement (criteria 1, 5, and 6 of `ADR-325` Decision 1) remain owed in `#9845`.
  - **Pass-2 Stage-0 Scope:** S0 (`#9859`) compares Arm A (bespoke supervisor + `runsc`), Arm B (`k3s + agent-sandbox + gVisor`), Arm C (`k3s + agent-sandbox + Kata/Cloud Hypervisor` on KVM bare metal), and completed Arm D (Cloudflare contingency), plus conditional Arm E (`#10536` SPACE evidence-only), paired with S1a (`#9843`), S1b (`#9863`), S9 (`#9864`), S10 (`#9865`), S11 (`#9866`), and S12 (`#9867`).
  - **EU / Managed Posture:** EU-only hosting on Hetzner remains default; negotiable only when an `ADR-325` flip fact holds, the managed-platform gate passes, and all CLO gates (`#9853` DPIA trigger `t3`, EEA contracting entity / transfer mechanism, signed DPA, sub-processor list, TIA, T-1 successor, published copy updates) are met.
- **`ADR-354` (`ADR-354-agent-model-traffic-goes-through-a-loopback-relay.md`):**
  - `apps/web-platform/server/model-relay.ts` currently binds `127.0.0.1` inside the web process and passes caller credentials through in HTTP headers (holding no credential itself), setting `CLAUDE_CODE_ENABLE_FINE_GRAINED_TOOL_STREAMING=1` and `CLAUDE_BYTE_STREAM_IDLE_TIMEOUT_MS=180000`.
  - A sandboxed executor running in its own network namespace **cannot** dial the web container's `127.0.0.1` loopback listener, and forwarding raw caller credentials through the sandbox violates G5 (Anthropic key never enters the sandbox). Stage 1 therefore requires S3 (`#9845`) to bridge the sandbox network namespace to a hop-side relay that swaps an opaque `credentialHandle` for the real `api_key` or `oauth_token` outside the sandbox. S4 prototypes the opaque `credentialHandle` control-plane boundary against a stubbed relay and carries the `ADR-354` custom-base-URL env invariants in `executor-query.ts`.

## Considered Options

| Option | Isolation Boundary | Runtime Portability | Control-Plane Complexity | Stage-0 Gate |
|---|---|---|---|---|
| **Option 1 (Primary): Per-session gVisor (`runsc`, `systrap`) behind runtime-neutral `RemoteQuery` + host supervisor (Arm A or B)** | Separate userspace kernel, procfs, netns, IPC per session; works on Hetzner Cloud (no nested KVM) | High — `RemoteQuery` protocol is transport- and runtime-neutral | Moderate — split `realSdkQueryFactory` + thin supervisor or `agent-sandbox` | S4 (`#9846`) + S1a (`#9843`) + S0 (`#9859`) |
| **Option 2 (Hardware-Isolated Contender): Per-session Kata Containers (Cloud Hypervisor) + `k3s + agent-sandbox` (Arm C)** | Hardware microVM boundary (KVM bare metal, e.g., Hetzner Robot AX42) | High — identical `RemoteQuery` protocol over framed TLS 1.3 mTLS | Higher ops surface (KVM bare-metal provisioning S11, warm-pool vs LUKS S9) | S4 (`#9846`) + S1b (`#9863`) + S9–S12 |
| **Option 3 (Conditional Fallback — TR5/NG10): Hardened shared-kernel per-session subprocess launcher** | Dedicated OS process + namespaces + seccomp + UID isolation; shared host kernel | High — identical `RemoteQuery` protocol over inherited fd-3 socketpair | Lowest infra complexity; carries documented shared-kernel residual | Invoked **only** if S1a and S1b both fail their file-I/O or ops gates |
| **Option 4 (Contingency — `ADR-325` Decision 3): Managed sandbox platform (e.g., Cloudflare Sandbox)** | Vendor Firecracker microVM | Low — vendor-specific runtime & egress bindings | Adds loop/tool remoting, additive spend, US-importer CLO gates | Currently **blocked** despite Flip Fact F2 firing (S4 PASS + S1a `S1a-2` FAIL): Arm D failed C9 Name Constraints and left C3/EU/cost unmeasured, and CLO gates remain unmet |

## Decision

1. **Unified Executor = Placement Atom behind a Runtime-Neutral `RemoteQuery` Contract:** Each hosted tenant session executes its entire Agent SDK `query()` loop, hooks, and `claude` CLI inside a per-session isolated executor process/sandbox behind `RemoteQuery` (`satisfies Query`, plugged into `soleur-go-runner.ts` via `QueryFactoryArgs`). The control plane retains routing, WebSocket fan-out, DB state, cost/audit persistence, BYOK lease custody, and approval UI/notification orchestration.
2. **Dual-Transport Protocol Architecture (CTO Ruling T2, 2026-12-26):** Wire framing is 4-byte `uint32BE` length-prefixed UTF-8 JSON with a hard `4 MiB` pre-allocation cap and `z.strictObject` schemas (`protocolVersion: 1`) over one transport-neutral duplex interface implemented by:
   - **`SocketpairTransport`:** Kernel-inherited anonymous `AF_UNIX` socketpair on fd 3 (`stdio[3] = "pipe"`, zero filesystem socket path, honoring Spec G2) for single-host supervisor launches;
   - **`FramedMtlsTransport`:** TLS 1.3 mutual-TLS (`minVersion/maxVersion: "TLSv1.3"`, separate ephemeral ECDSA P-256 `serverRoot` and `clientRoot`, `requestCert: true`, `rejectUnauthorized: true`, peer fingerprint check) for k3s/remote-host topologies.
   Protocol-layer credit flow control (`credit` frame) bounds `sdk_message` buffering without pausing the duplex socket so control frames (`approval_request`, `approval_cancel`, `fatal`, `exit`) never suffer head-of-line deadlock.
3. **Strict Two-Phase `realSdkQueryFactory` Split (CTO Ruling T3, 2026-12-26):** `realSdkQueryFactory` (`apps/web-platform/server/cc-dispatcher.ts:2516-4680`) splits into control-plane prep (`prepareRemoteQueryControlPlane`) vs pure executor query construction (`constructExecutorQuery`). Control-plane prep resolves `(mode, activeWorkspaceId)` **once** before opening the prep-only BYOK lease (closing `#4767` + `byok-resolver` concurrent-switch divergence), publishes `QueryFactoryArgs` sinks (`setDelegationContext`, `setAuthScheme`, `setBashAutonomous`, `setReplayContext`, `onResumeDropped`), binds an opaque `credentialHandle`, zeroizes plaintext key buffers before the iterator starts, and passes an immutable `RemoteQueryInitPayload`. Executor query construction imports zero Supabase/BYOK/cc-dispatcher modules.
4. **Decoupled Delivery Stages & Fallback Rung (TR5 / NG10):**
   - **Stage 0 (this draft):** Execute spikes S0–S13 against pre-run criteria below, close independent legal records (`#9851`, `#9852`, `#9853`), and finalize `#9854`.
   - **Stage 1:** Local sandboxed executor for the Concierge `/soleur:go` (`cc`) path behind a canary feature flag (gated on S1–S6 green, including two-tenant red-team harness S6 `#9848`).
   - **Stage 2:** Dedicated executor hosts + cron/eval fleet migration (gated on `#5417` residue / `active_sessions >= 4` concurrency evidence and `ADR-243` reconciliation).
   - **Stage 3:** Legacy-runner tool triage + cross-host tenant placement (gated on `ADR-068` Phase 3 GA).
   - **TR5 / NG10 Conditional Fallback Rung:** If S1a (`gVisor`) and S1b (`Kata`) fail their numeric canary gates, fall back to a hardened shared-kernel per-session subprocess launcher (separate UID/PID/mount/net namespaces + seccomp + `ADR-161` transient cgroup scope), document it honestly as **shared-kernel** across all legal/product disclosures, and open a tracked residual kernel-boundary issue linked from `#9773`.

### Pre-Run Numeric Pass/Fail Criteria (Stage 0)

#### Spike S4 (`#9846`) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-26, Item T1)

These criteria are fixed prior to running S4. All five rows must pass on **both** `SocketpairTransport` and `FramedMtlsTransport` for S4 to record `PASS`:

| # | Dimension | Pass Threshold | Fail Trigger / Fallback |
|---|---|---|---|
| **S4-1** | Multi-turn emitted-frame parity vs. in-process `Query` oracle (`createSoleurGoRunner`) | **100% exact structural equality** of `DispatchEvents` (`onText`, `onToolUse`, `onToolResult`, `onToolProgress`, `onResult`, `onTextTurnEnd`, `onSessionIdCaptured`, `onWorkflowDetected`, `onWorkflowEnded`, `onAgentAuthFailure`) across Turn 1 (`queryReused: false`), Turn 2 (`queryReused: true`), `respondToToolUse`, and `system:init`; 0 dropped, 0 reordered, 0 mutated frames | Any structural mismatch -> FAIL (fix protocol serialization or re-scope runner boundary) |
| **S4-2** | Collapsed approval round-trip latency (`>= 100` `canUseTool` + review-gate round trips per transport) | **Socketpair:** `p95 <= 15 ms`, `max <= 50 ms`; **Framed TLS 1.3 mTLS (loopback):** `p95 <= 30 ms`, `max <= 100 ms`; 100% cache/ref-count/kind/ack invariants green | Latency breach or gate invariant failure -> FAIL |
| **S4-3** | Bounded backpressure under slow WebSocket client (`>= 2,000` large `SDKMessage` frames / `>= 16 MiB` total + large-frame `4 MiB` byte-cap exercise) | In-flight parent `recvQueue` depth **`<= 64 frames` and `<= 4 MiB`**; post-GC parent **`heapUsed + external` delta `<= 32 MiB`** *(post-review CTO clarification T1-r2, 2026-12-26: `external` already includes `arrayBuffers` in Node v26; `rss` reported observationally with shared-process caveat)*; **0 silent drops**; concurrent `approval_request` round trip **`< 30 ms`** while `recvQueue` is saturated; hostile credit-ignoring peer rejected fail-closed (`ProtocolBackpressureViolationError`) | Unbounded growth, silent drop, or control-plane head-of-line deadlock -> FAIL |
| **S4-4** | Crash equivalence, error fidelity, & pending gate cancellation (`SIGKILL`, abrupt/half-closed EOF, unsolicited `SIGTERM`) | Iterator rejects with CLI-exit-equivalent error (`onWorkflowEnded({ status: "internal_error" })`, never `{ done: true }`); **100% of pending approval gates cancelled in `<= 500 ms` (`p95 <= 100 ms`)** with 0 leaked timers/resolvers (`activeTimersCount === 0`); orderly `close()` resolves `{ done: true }`; `SDK_STALE_RESUME_SESSION_ID` + `RuntimeAuthError("denied_jti", msg)` fidelity preserved | Clean EOF hang, leaked gate/timer, or lost error class -> FAIL |
| **S4-5** | `realSdkQueryFactory` split feasibility & refined Stage-1 cc-path size estimate | **`<= 30 prod files`** and **`<= 5.5k net prod LOC`** *(post-review CTO clarification T1-r1, 2026-12-26: ceiling governs production code scaled from Oct-2026 `realSdkQueryFactory` `1,360 -> 2,165 LOC`, with Vitest test/fixture suites reported as a separate subtotal)*, with **0 unsplitable coupling blockers**, `#4767` workspace non-divergence, and prep-only BYOK lease zeroization verified | Exceeds production ceiling or unsplitable blocker -> FAIL (re-estimate Stage 1 & re-scope control plane) |

#### Spike S1a (`#9843`) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-26, Items T1–T4)

These criteria are fixed and committed **prior to running S1a** (`status: proposed`, `#9854` remains OPEN). Primary pass/fail gates govern `runsc` `release-20261226.0` (`--platform=systrap --directfs=true`) over a real block-backed host bind-mount (`/workspace`, fail-closed `statfs` check rejecting `TMPFS_MAGIC`/`RAMFS_MAGIC`) vs. bare native baseline; `--directfs=false` (gofer-only) is measured side-by-side on `S1a-2..S1a-4` per CTO T3 (if `--directfs=false` clears `S1a-2..S1a-4`, Stage 1/S2 defaults to `--directfs=false`; adopting `--directfs=true` records the elevated sentry-privilege residual under Threats T3/T5). Per CTO T2, synthetic local execution reports relative slowdown ratios alongside absolute timings with explicit local-vs-Hetzner-`cpx32` caveats and requires a Stage-1/S2 `cpx32` conformance re-run (mandatory pre-Stage-1 gate if any `S1a-1..S1a-8` metric passes within `< 20%` margin).

| # | Dimension | Pass Threshold (`runsc --platform=systrap --directfs=true` vs. bare) | Fail Trigger / Fallback |
|---|---|---|---|
| **S1a-1** | Cold-start latency (`N >= 10`: `node` ready + `claude --version`) | **`p95 <= 1,500 ms`**, `max <= 3,000 ms`, incremental delta vs. bare **`<= 1,200 ms`** | Breaching budget -> FAIL (route to Kata S1b `#9863` / TR5 evaluation; non-F2) |
| **S1a-2** | `git clone` of representative local bare repo (`>= 1,000` files, nested dirs, `N >= 5`) on block-backed `/workspace` | **Slowdown ratio `<= 4.0x`** vs. bare AND **`p95 <= 8,000 ms`** *(also publish `--directfs=false` ratio)* | **File-I/O gate breach -> FAIL + fires `ADR-325` Flip Fact F2** |
| **S1a-3** | `npm install --offline --prefer-offline` (`>= 20` local `.tgz` packages / `>= 500` extracted files, `N >= 5`; optional `bun install` informational arm) on block-backed `/workspace` | **Slowdown ratio `<= 5.0x`** vs. bare AND **`p95 <= 15,000 ms`** *(also publish `--directfs=false` ratio)* | **File-I/O gate breach -> FAIL + fires `ADR-325` Flip Fact F2** |
| **S1a-4** | Open/close-heavy file-I/O microbenchmark (`2,000` small-file `open/write/stat/read/close` + recursive walk, `N >= 5`) on block-backed `/workspace` | **Slowdown ratio `<= 10.0x`** vs. bare AND **`p95 <= 5,000 ms`** *(also publish `--directfs=false` ratio)* | **File-I/O gate breach -> FAIL + fires `ADR-325` Flip Fact F2** |
| **S1a-5** | Tool-call round-trip latency (real `claude` CLI / Agent SDK -> local synthetic mock SSE `tool_use` -> real Bash/file execution in `/workspace` -> `tool_result`, `N >= 10`) | **Incremental `p95` overhead `<= 250 ms`** over bare AND **slowdown ratio `<= 2.5x`** | Latency breach -> FAIL (route to Kata S1b `#9863` / TR5; non-F2) |
| **S1a-6** | Streaming-delta latency (`>= 50` paced `content_block_delta` SSE chunks × `>= 5` turns through real `claude` CLI / Agent SDK) | **Incremental `p95` overhead `<= 25 ms`** over bare (total local mock **`p95 <= 50 ms`**) | Latency breach -> FAIL (route to Kata S1b `#9863` / TR5; non-F2) |
| **S1a-7** | Steady-state and peak memory per sandbox (`runsc` sentry + gofer + Node + `claude` CLI via `/proc/<pid>/status` `VmRSS`/`VmHWM`) | **Incremental `runsc` overhead `<= 128 MiB` steady-state / `<= 256 MiB` peak**; **total sandbox peak `<= 512 MiB`** (supports `~30` sandboxes/host baseline) | Memory breach -> FAIL (re-size fleet / evaluate Kata S1b `#9863` or TR5; non-F2) |
| **S1a-8** | N-concurrent-sandbox run (`N = 4` simultaneous `runsc` sandboxes running Node + `git` + file I/O + SSE CLI turns) | **100% completion (`0` crashes, `0` OOMs, `0` cross-sandbox leaks)**; concurrent `p95` wall-clock **`<= 2.5x`** single-sandbox wall-clock | Crash, leak, or `> 2.5x` contention collapse -> FAIL (non-F2) |
| **S1a-9** | Syscall & real-workload compatibility | **100% pass:** `uname -r` confirms `gvisor` sentry, Node + `git` + `npm` + real `claude` CLI complete with **zero unhandled `ENOSYS`** errors | **Unhandled `ENOSYS` / workload failure -> FAIL + fires `ADR-325` Flip Fact F2** *(provisional if single non-I/O syscall with trivial workaround per CTO T1 dissent)* |
| **S1a-10** | Supply-chain pin & CVE-2026-96812 device-node rejection | `runsc` SHA-256 verified to `release-20261226.0` (verified ancestor past `573a9e73cf844f9196cbdf776d6a98836b5c0f5c`); OCI config strips/rejects all image-supplied device nodes; live inside-sandbox `/dev/cuse` open & `mknod` fail closed | **Hard security FAIL** (pin/config blocker; not an F2 file-I/O breach) |

- **Exact `ADR-325` Flip Fact F2 Trigger (CTO T1, 2026-12-26):** Because S4 (`#9846`) already recorded `PASS` (`PR #14728`, merged `2026-12-26`), **Flip Fact F2 holds if and only if S1a fails `S1a-2`, `S1a-3`, `S1a-4`, or `S1a-9`** on the primary `--directfs=true` block-backed host-bind configuration. (Even if F2 holds, `ADR-325` Decision 3 still requires a passing managed-platform trial and all CLO gates before adopting a managed platform.)

#### Spike S1b (`#9863`) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-26, Items T1–T4)

These criteria are fixed and committed **prior to running S1b** (`status: proposed`, `#9854` remains OPEN). Primary pass/fail gates govern official Kata Containers `4.5.0` (`cloud-hypervisor v54.1` + `virtiofsd 1.15.0` + guest kernel `vmlinux-6.18.62-216`) using **`virtiofs`** (`--sandbox=namespace --seccomp=kill --cache=auto --announce-submounts`, `queue_size=1024`, matching `configuration-clh-runtime-rs.toml`) over verified dm-crypt `ext4` block storage (`/data`, fail-closed `statfs` check rejecting `TMPFS_MAGIC`/`RAMFS_MAGIC`) vs. bare native baseline. Per CTO T3, a **`virtio-blk`** comparison arm (per-session `ext4` image on `/data`) is measured and published side-by-side on `S1b-2..S1b-4`; if `virtiofs` fails while `virtio-blk` passes, S1b records `virtiofs` as **FAIL** honestly (never silently promoting `virtio-blk` into a `virtiofs` PASS) and reports `virtio-blk` separately as a conditional option gated on S9 (`#9864`) block-volume lifecycle and LUKS sync design. Per CTO T2, synthetic local KVM execution at `$0.00` spend discloses three parity caveats (local i7-1360P vs. Hetzner Robot AX42 Ryzen 7 PRO 8700GE, direct CLH vs. `containerd-shim-kata-v2`, `virtio-vsock` vs. `tap`/netns) and requires mandatory AX42 conformance verification in S11 (`#9866`) / S0 Arm C (`#9859`) before Stage-1 adoption if Kata advances (flagging any `< 20%` tight-margin pass as provisional).

| # | Dimension | Pass Threshold (`Kata 4.5.0` Cloud Hypervisor `virtiofs` vs. bare) | Fail Trigger / Fallback |
|---|---|---|---|
| **S1b-1a** | Cold-start latency (`N >= 10`: full KVM microVM spawn + `virtiofsd` + `vmlinux-6.18.62-216` boot + guest ready + `node` ready + `claude --version`) | **`p95 <= 10,000 ms`**, `max <= 15,000 ms` | Breaching budget -> FAIL (cold boot exceeds `#9863` warm-pool-refill envelope) |
| **S1b-1b** | Warm-pool claim latency (`N >= 10`: pre-booted idle microVM claim + `node` ready + `claude --version`) | **`p95 <= 1,500 ms`**, `max <= 3,000 ms`, incremental delta vs. bare **`<= 1,200 ms`** *(identical to `S1a-1`; excludes late-bound LUKS workspace attach latency owed to S9 `#9864` per CTO T1 dissent)* | Breaching budget -> FAIL (warm pool fails to hide Kata cold start within S1a budget) |
| **S1b-2** | `git clone --no-hardlinks` of representative local bare repo (`1,050` files, nested dirs, `N >= 5`, pure in-guest `timed-exec.cjs`) on block-backed `/workspace` | **Slowdown ratio `<= 4.0x`** vs. bare AND **`p95 <= 8,000 ms`** *(identical to `S1a-2`; also publish `virtio-blk` arm)* | File-I/O gate breach -> FAIL on `virtiofs` *(report `virtio-blk` arm separately per CTO T3)* |
| **S1b-3** | `npm install --offline --prefer-offline` (`24` local `.tgz` packages / `576` extracted files, `N >= 5`, pure in-guest) on block-backed `/workspace` | **Slowdown ratio `<= 5.0x`** vs. bare AND **`p95 <= 15,000 ms`** *(identical to `S1a-3`; also publish `virtio-blk` arm)* | File-I/O gate breach -> FAIL on `virtiofs` |
| **S1b-4** | Open/close-heavy file-I/O microbenchmark (`2,000` small-file `open/write/stat/read/close` + recursive walk, `N >= 5`) on block-backed `/workspace` | **Slowdown ratio `<= 10.0x`** vs. bare AND **`p95 <= 5,000 ms`** *(identical to `S1a-4`; also publish `virtio-blk` arm)* | File-I/O gate breach -> FAIL on `virtiofs` |
| **S1b-5** | Tool-call round-trip latency (real `claude` CLI `2.1.321` -> `virtio-vsock` -> local synthetic mock SSE `tool_use` -> real Bash/file execution in `/workspace` -> `tool_result`, `N >= 10`) | **Incremental `p95` overhead `<= 250 ms`** over bare AND **slowdown ratio `<= 2.5x`** *(identical to `S1a-5`)* | Latency breach -> FAIL |
| **S1b-6** | Streaming-delta latency (`5 x 50 = 250` paced `stream_event` / `content_block_delta` SSE chunks through real `claude` CLI over `virtio-vsock`, `sampleMemory: false`) | **Incremental `p95` overhead `<= 25 ms`** over bare AND **total local `p95 <= 50 ms`** *(identical to `S1a-6`)* | Latency breach -> FAIL |
| **S1b-7** | Per-sandbox microVM memory overhead ceiling (`cloud-hypervisor` + `virtiofsd` non-double-counted `sum(RssAnon) + deduped(RssFile) + max(RssShmem)`, 3 active turns; raw `VmHWM` + guest `--memory`/`--cpus` observational) | **Incremental microVM overhead `<= 256 MiB` steady-state / `<= 384 MiB` peak** over bare; **total host RSS peak per sandbox `<= 768 MiB`** *(sizes `>= 30` sandboxes on 64 GiB AX42)* | Memory breach -> FAIL (breaks bare-metal density economics) |
| **S1b-8** | N-concurrent microVM run (`N = 4` simultaneous Cloud Hypervisor microVMs running Node + `git` + file I/O + SSE CLI turns + disjoint sentinel isolation) | **100% completion (`0` crashes, `0` OOMs, `0` cross-VM leaks)**; concurrent `p95` wall-clock **`<= 2.5x`** single-VM wall-clock *(identical to `S1a-8`)* | Crash, leak, or `> 2.5x` contention collapse -> FAIL |
| **S1b-9** | Guest-kernel isolation & real-workload compatibility | **100% pass:** guest `uname -r` confirms `6.18.62` *(post-run clarification, 2026-12-26: pinned binary `vmlinux-6.18.62-216` carries `-216` as a Kata packaging filename suffix not compiled into `UTS_RELEASE`; distinct from host `7.3.10-6-omarchy`)*, Node + `git` + `npm` + real `claude` CLI `2.1.321` complete with **`0` unhandled `ENOSYS` or guest-kernel faults** | Workload or guest-kernel failure -> FAIL |
| **S1b-10** | Supply-chain pin, `virtiofsd` confinement, & host-device rejection | Official Kata `4.5.0` archive & binaries SHA-256 verified pre-exec (`ahead_by: 2519` past commit `555b7738fe2f699af6d57712cf75330f012b4e3b`); `virtiofsd` runs strictly with `--sandbox=namespace --seccomp=kill --announce-submounts`; zero host PCI/VFIO/block/char passthrough; inside-guest `/dev/cuse`, `/dev/kvm`, host storage, and `/workspace` traversal escapes fail closed | **Hard security FAIL** |

- **Post-Run Routing Rule (CTO T4, 2026-12-26):** `ADR-355` stays `status: proposed` and `#9854`/`#9842` stay OPEN regardless of outcome until Stage-0 completes:
  1. **If S1b PASSES on `virtiofs` (all 11 gates across 10 dimensions green):** Kata Containers / Cloud Hypervisor wins the runtime gate -> proceed to S11 (`#9866`) + S9 (`#9864`) + S10 (`#9865`) + S12 (`#9867`) + S0 Arm C (`#9859`) + S3 (`#9845`) + S5 (`#9847`) + S6 (`#9848`).
  2. **If S1b FAILS on `virtiofs` (dual S1a + S1b FAIL):** Record honestly with zero goalpost-moving, **immediately open the conditional TR5 hardened shared-kernel fallback design issue** under Epic `#9842` (`ADR-355` Decision 4), and present the 4-way fork on Epic `#9842`: (i) TR5 hardened shared-kernel fallback, (ii) Kata `virtio-blk` arm (if `virtio-blk` passed `S1b-2..S1b-4`, gated on S9 `#9864` block-volume lifecycle), (iii) explicit CTO ratio amendment for gVisor `--directfs=true` (`0.98 s` / `5.34x` `git clone`), or (iv) compliant managed-platform re-evaluation under `ADR-325` Decision 3 + `soleur:legal:clo` gates (`#9853`).

#### CTO Ratio Amendment & Stage-0 OpenCode `v2.5.1` Exact-Image-in-`runsc` Gate (Ruled by CTO Agent, 2026-12-27, Items R1–R2)

Following the dual S1a (`8/10` FAIL) and S1b (`8/11` FAIL on `virtiofs`) measurements on identical dm-crypt `ext4` storage, the CTO agent issued binding technical rulings **R1** and **R2** (`2026-12-27`) selecting **gVisor `runsc` `systrap --directfs=true` on Hetzner Cloud** as the sole primary Stage-1 runtime substrate via an explicit Stage-0 threshold amendment — **held behind one mandatory `$0.00` Stage-0 binary gate (`S0-OC`) verifying exact-image `/usr/local/bin/opencode` `v2.5.1` (Bun `v1.4.4`) inside pinned `runsc` `release-20261226.0` before S3/S5 proceed**:

- **Explicit CTO R1 Stage-0 Threshold Amendment (preserving historical 2026-12-26 S1a/S1b FAIL rows verbatim):**
  - **`S1a-2` (`git clone --no-hardlinks`, 1,050 files):** Amended from `ratio <= 4.0x AND p95 <= 8,000 ms` to **`ratio <= 6.0x AND p95 <= 2,000 ms`** (S1a measured `5.34x` / `976.2 ms`, 5.3x faster than Kata `virtiofs` `5,135.1 ms`).
  - **`S1a-6` (streaming-delta latency, 250 samples):** Amended from `delta p95 <= 25 ms AND total p95 <= 50 ms` to **`p50 <= 5 ms AND total local p95 <= 50 ms AND delta p95 <= 40 ms`** (S1a measured `p50 = 2.0 ms`, `p95 = 39.0 ms`, delta `+34.0 ms`).
  - **`--directfs=false` (gofer-only):** Permanently ineligible as default (`28.50x` / `16.29x` FAIL). `ADR-355` Threats `T3`/`T5` continue to document the `--directfs=true` sentry host-FD blast-radius residual and pinned `runsc` patch cadence; `soleur:legal:clo` owns any downstream DPA Schedule 4 TOM 19 / `ADR-311` Decision 6 wording review before Stage-1 rollout.
  - **`S1a-1`, `S1a-3`–`S1a-5`, `S1a-7`–`S1a-10`:** Unchanged. `ADR-355` remains `status: proposed` and `#9854`/`#9842`/`#9773`/`#14404` remain OPEN until `S0-OC`, `S3` (`#9845`), `S5` (`#9847`), `S0` (`#9859` Arm A vs. Arm B), `S2` (`#9844` target-host `cpx32` 4-vCPU/8-GiB parity & `ADR-161` cgroups), and `S6` (`#9848`) close.

- **Pre-Run Numeric Pass/Fail Criteria Locked for `S0-OC` (`OpenCode v2.5.1` Exact-Image-in-`runsc` Gate, `$0.00`):**

| Criterion | Metric / Probe | Locked Pre-Run Pass Threshold (`runsc release-20261226.0 --platform=systrap --directfs=true`) | Fail Trigger / Routing |
|---|---|---|---|
| **OC-1** | Exact-image & `runsc` supply-chain pin integrity | `runsc` SHA-256 matches `06e29aac...` (`release-20261226.0`) pre-exec; cached `ghcr.io/jikig-ai/soleur-web-platform:v0.478.7` matches `sha256:b50a800b...`; extracted `/usr/local/bin/opencode` matches `68a16c6e...` and `/usr/local/share/soleur/opencode-broker-plugin.mjs` matches `6c8483ed...` pre-exec; OCI bundle passes `validateOciConfigNoDevices`; workspace & `XDG_DATA_HOME` pass `assertBlockBackedFilesystem` (non-`tmpfs`/`ramfs`) | Hard supply-chain / harness FAIL |
| **OC-2** | Bun `v1.4.4` `/proc/self/exe` & CLI startup under `runsc` virtual `/proc` (`N >= 5`) | `/usr/local/bin/opencode --version`, `opencode run --help`, and `opencode debug paths` exit `0` (`N >= 5`, `--network=none`); stdout confirms `opencode v2.5.1` and `--standalone`; `uname -r` confirms `gvisor`; `0` `SIGABRT` / Bun crashes; `0` unhandled `ENOSYS`; cold-start `p95 <= 1,500 ms` | **Existential Bun-in-`runsc` FAIL -> flips primary substrate to Kata `virtio-blk` (CTO R1)** |
| **OC-3** | Live OpenAI-compatible SSE streaming turn & block-backed SQLite `opencode.db` (`N >= 3`) | `3/3` turns (`opencode run --standalone --format json`) exit `0` against local synthetic `mock-openai-sse.ts` (`127.0.0.1:0`, decoy Bearer key); NDJSON parses `step_start` + `text` + `step_finish`; SQLite `opencode.db` created cleanly (`> 0` bytes) on block-backed `XDG_DATA_HOME`; `0` SQLite WAL/locking errors or unhandled `ENOSYS` | **Runtime / SQLite-in-`runsc` FAIL -> flips primary substrate to Kata `virtio-blk` (CTO R1)** |
| **OC-4** | Real `shell` tool-call round-trip inside `runsc` (`N >= 3`) | `3/3` turns (`--standalone --auto --format json`, spike-only `--auto`) invoke OpenCode's real `shell` tool, write `OPENCODE_RUNSC_TOOL_OK:<uname -r>` to `/workspace`, return `role: "tool"` containing `gvisor` to mock server, and exit `0`; `0` subprocess/PTY `ENOSYS`; `p95 <= 2,000 ms` or incremental delta `<= 250 ms` | **Tool / subprocess-in-`runsc` FAIL -> flips primary substrate to Kata `virtio-blk` (CTO R1)** |
| **OC-5** | Baked `opencode-broker-plugin.mjs` integrity & hook execution inside `runsc` | Inside `runsc --network=none`, `.sha256` matches (`6c8483ed...`), dynamic ESM import succeeds, and all 8 `createOpencodeBrokerPlugin` positive/negative hook assertions pass (`session.model.request`, `session.http.request`, `session.retry`); `0` `ENOSYS` | **Plugin-in-`runsc` FAIL -> diagnose / flip substrate (CTO R1)** |
| **OC-6** | Host RAM, `N = 2` concurrent OpenCode isolation, & device-node rejection | Non-double-counted host RAM (`sum(RssAnon) + deduped(RssFile) + max(RssShmem)`) peak `<= 512 MiB` and incremental peak `<= 256 MiB`; `2/2` concurrent OpenCode sandboxes exit `0` with `0` crashes, `0` OOMs, and `0` cross-sandbox sentinel leaks; `/dev/cuse` open & `mknod` fail closed (`0` forbidden devices) | **Memory or isolation FAIL** |
| **OC-7** | CTO R1 amendment & historical preservation | `ADR-355` records CTO R1 while preserving 2026-12-26 S1a/S1b FAIL rows verbatim (`status: proposed`); `evaluateS1aAmendedResults` evaluates recorded S1a numbers as `PASS (10/10)` while `evaluateS1aResults` retains `FAIL (8/10)` | **Governance / amendment integrity FAIL** |

- **Post-Run Routing Rule (CTO R1/R2, 2026-12-27):**
  1. **If `S0-OC` PASSES (`7/7`):** Dual-engine (`claude` CLI + `opencode` `v2.5.1`) `runsc --platform=systrap --directfs=true` viability is empirically proven at `$0.00` -> proceed directly to `S3` (`#9845`), `S5` (`#9847`), `S0` (`#9859` Arm A vs. B), `S2` (`#9844` `cpx32` hardware parity), and `S6` (`#9848`).
  2. **If `S0-OC` FAILS (any existential `OC-2`–`OC-5` incompatibility):** Flip the primary Stage-1 runtime substrate to **Kata Containers `virtio-blk`** (gated on `S9` `#9864` + `S11` `#9866` + `virtio-mem`/balloon + operator bare-metal spend & Robot AVV `D7-G1-AVV`), keeping `#14774` (TR5) as last-resort fallback.

#### Spike S3 (`#9845`) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-27, Items T1–T4)

These criteria are fixed and committed **prior to running S3** (`status: proposed`, `#9854` remains OPEN). All eight gates (`S3-1` through `S3-8`) must pass for S3 to record `GO`. Execution runs at `$0.00` incremental spend inside pinned rootless gVisor `runsc` `release-20261226.0` (`--platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open`, never `create`/`all`) over per-session bind-mounted Unix domain sockets (`model.sock` and `egress.sock`, mode `0600`, inside `/run/soleur-broker`) bridged to sandbox-private `127.0.0.1` ports (CTO T2), with a self-contained pure-Node TLS-terminating hop-side injector + real P-256 ECDSA X.509 v3 CAs carrying CRITICAL RFC 5280 Name Constraints behind a per-session CONNECT router matching `egress-forwarder.mjs` wire semantics (CTO T3), and a self-contained `JwtRefreshFrameSchema` (`z.strictObject`) preserving S4's archived `test/remote-query-spike/` baseline (CTO T4). Stage-0 synthetic decoys terminate zero tenant traffic (`ADR-325` DPIA trigger `t3` `#9853` and `ADR-311` Decision 6 stay intact and untouched).

| # | Dimension | Pass Threshold | Fail Trigger / Fallback |
|---|---|---|---|
| **S3-1** | Anthropic credential-swapping broker (`api_key` + `oauth_token`) & XOR env hygiene | 100% of real `claude` CLI turns inside pinned `runsc --network=none --host-uds=open` succeed via placeholder-only env (`ANTHROPIC_API_KEY` XOR `CLAUDE_CODE_OAUTH_TOKEN`, matching `agent-env.ts:138-139`); upstream mock receives real decoy `x-api-key` (for `api_key`) or `Authorization: Bearer` (for `oauth_token`) with the other scheme stripped; timing-safe SHA-256 placeholder verification rejects wrong/forged/cross-session placeholders (`401`/`403`); non-`POST` or non-allowlisted paths outside `MODEL_RELAY_PATHS` (`/v1/messages`, `/v1/messages/count_tokens`) refused `404` & `101` upgrade refused `502` (matching `model-relay.ts`) | Any scheme swap failure, XOR breach, or allowlist bypass -> FAIL |
| **S3-2** | Anthropic streaming-delta latency & error/retry fidelity through UDS-bridged broker in `runsc` | `>= 5` turns × `>= 50` paced `content_block_delta` SSE chunks (`>= 250` deltas, `sampleMemory: false`) through real `claude` CLI inside `runsc --network=none --host-uds=open` via `model.sock` with `0` dropped/corrupted deltas; incremental broker `p95` overhead **`<= 15 ms`** over direct `runsc` baseline AND **total local `p95 <= 50 ms`**, **`p50 <= 5 ms`**; upstream `429` (`Retry-After`) + `529` pass through cleanly; upstream mid-stream truncation (`CUT_SHORT`) destroys client socket (never clean EOF) | Delta drop, latency breach, or clean-EOF truncation mask -> FAIL (record raw percentiles honestly per CTO T1 dissent) |
| **S3-3** | Usage & cost accounting parity with `soleur-go-runner.ts` / `cost-writer.ts` | 100% exact field-level parity for `input_tokens`, `output_tokens`, `cache_read_input_tokens`, `cache_creation_input_tokens` (`?? 0` coercion) across real `claude` CLI `result` events parsed through the `soleur-go-runner.ts` / `cost-writer.ts` extraction shape; finite `total_cost_usd > 0` for priced turns; fail-closed `NaN` unpriced sentinel refuses `$0` WORM ledger row (`capture_status: "unpriced"`, `cost_usd: null`, token deltas preserved) | Any usage field drift or `$0` WORM ledger write on `NaN` -> FAIL |
| **S3-4** | Offline `600 s` tenant JWT refresh (`TTL/4`) & `denied_jti` fail-closed revocation | 100% pass: control-plane broker mints `600 s` JWT (`aud="soleur-runtime"`, UUID `jti`, `exp - iat === 600`) with zero online user session/WS; proactively pushes `jwt_refresh` (`z.strictObject`) at **`TTL/4` (`150 s` elapsed / `450 s` remaining, matching `tenant.ts:957`)** under injected clock; coalesces concurrent refreshes (1 mint per burst); propagates confirmed `denied_jti` fail-closed in **`<= 100 ms`** (`RuntimeAuthError("denied_jti")` / fatal `runtime_auth_denied_jti`); maps rate-limit ceiling to `RuntimeAuthError("rotation")`; delivers zero service-role/signing/OTP material to sandbox | Online-user coupling, wrong refresh boundary, stale/revoked JWT reuse, or service-role leak -> FAIL |
| **S3-5** | gVisor `--network=none --host-uds=open` carrier re-measure (`curl`, `git`, Node `fetch`) | 100% pass inside pinned `runsc` over `egress.sock` -> per-session CONNECT router -> pure-Node TLS-terminating hop-side injector with RFC 5280 Name-Constrained per-session CA (`SSL_CERT_FILE`, `GIT_SSL_CAINFO`, `NODE_EXTRA_CA_CERTS`, `NODE_USE_ENV_PROXY=1`): `curl`, `git` (`ls-remote`/`clone`/`push`), and Node `fetch` carry the hop-injected real decoy to the hermetic HTTPS stub; all clients reject non-inject host leaves and IP-literal certs signed by the session CA | Any client transport failure or Name Constraints bypass -> FAIL |
| **S3-6** | `ADR-325` Criterion 1 under gVisor — zero secret observability & positive controls | `0` secret hits across live inside-`runsc` scan of `env`, `/proc` (`environ`/`cmdline`), `$HOME`, `/workspace`, `/tmp`, `/run/soleur-broker`, CLI stdout/stderr, and attempted reads of host secret/CA-key/broker `/proc` paths (all `ENOENT`/blocked), across all 5 decoy classes (Anthropic `api_key`, Anthropic `oauth_token`, GitHub token, CA private key, router credential), WITH both an in-sandbox planted positive control (found = 100%) and an outside-host positive control proving secrets exist on the host side | Any decoy leak inside sandbox or vacuous scanner (missed positive control) -> FAIL |
| **S3-7** | `ADR-325` Criterion 5 under gVisor — concurrent two-tenant isolation | `N = 2` concurrent `runsc` sandboxes (Tenant A & Tenant B) each receive ONLY their own hop-injected Anthropic + GitHub credentials; Tenant A presenting Tenant B's Anthropic placeholder (`401`/`403`), Tenant B's proxy credential (`407`), Tenant B's CA cert (TLS verify fail), or attempting to read Tenant B's workspace/socket (`ENOENT`) all fail closed `100%` | Any cross-tenant credential bleed or accepted foreign cert/placeholder -> FAIL |
| **S3-8** | `ADR-325` Criterion 6 under gVisor — `ADR-278` egress controls & zero secret/body logging | Inside `runsc --network=none`, direct dials to host loopback (`127.0.0.1`, `::1`), `169.254.169.254`, and `10.0.1.1` fail closed; proxied CONNECTs to deny-CIDRs (`127.0.0.1`, `::1`, `localhost`, `169.254.169.254`, `10.0.1.1`), port `80`, non-allowlisted hosts, multi-trailing-dot inject spellings, ClientHello SNI inject-host mismatches on non-inject tunnels, bad/missing/duplicate `Proxy-Authorization`, non-CONNECT methods (`405`), malformed targets (`400`), and plain HTTP inside a 443 tunnel are all refused; structured broker/proxy logs contain `0` decoy secrets and `0` request/response bodies (verified with planted positive control) | Any egress bypass, SNI/spelling escape, or logged secret/body -> FAIL |

- **Post-Run Disposition (Ruled by CTO Agent, 2026-12-27, Item T5):** Across consecutive live `runsc` `release-20261226.0` runs (`--network=none --host-uds=open`, `/run/soleur-broker` mounted `ro,nodev,nosuid,noexec` empirically verified `ok=true`), S3 passed `7/8` gates deterministically (`S3-1`, `S3-3`–`S3-8`, confirmed on the hardened harness with file-backed live active-container secret scanning across all 3 containers / `83` surfaces incl. `/tmp` and real `git clone` in `S3-5`) and breached `S3-2`'s locked streaming-tail ceilings (initial Runs 1–2: `p50 = 4.0–5.0 ms <= 5 ms`, total local `p95` `54.0 ms` Run 1 / `71.0 ms` Run 2 `> 50 ms`, `direct.sock` baseline `51.0 ms` -> `incP95 = +3.0 ms <= 15 ms` Run 1, `28.0 ms` -> `incP95 = +43.0 ms > 15 ms` Run 2; hardened Runs 1v3–2v3: `p50 = 3.0–4.0 ms <= 5 ms`, `250/250` deltas, `0` drops, Run 1v3 `directP95 = 23.0 ms` -> `brokeredP95 = 43.0 ms <= 50 ms` / `incP95 = +20.0 ms > 15 ms`, Run 2v3 `directP95 = 44.0 ms` -> `brokeredP95 = 59.0 ms > 50 ms` / `incP95 = +15.0 ms <= 15 ms`). Keeping the pre-run `NO-GO (7/8)` evaluation verbatim (zero retroactive threshold changes), CTO Ruling T5 accepts S3 as **Conditional GO** closing `#9845` (`ADR-355` remains `status: proposed`, `#9854`/`#9842` remain OPEN), gated on (a) mandatory Hetzner `cpx32` streaming-tail re-measurement in S2 (`#9844`: `p50 <= 5 ms`, `0` drops, broker-hop incremental `p95 <= 15 ms`), (b) Stage-1 `executor-query.ts` omitting `--bare` on `oauth_token` sessions (CLI `2.1.358` disables `CLAUDE_CODE_OAUTH_TOKEN` under `--bare`), (c) Stage-1 `iron-proxy` integration parity check behind `egress.sock` (CTO T3), and (d) Stage-1 `RemoteQuery` v1.1 `jwt_refresh` schema unification (CTO T4). Full verbatim scoreboard & design note: [s3-credential-broker-spike-results.md](../../../project/s3-credential-broker-spike-results.md).

#### Reserved Stage-0 Criteria Tables (S0, S2, S5, S6 — Pre-Run Placeholders)

Numeric thresholds for S0, S2, S5, and S6 must be filled in and committed **before** each respective spike executes:

| Spike | Issue | Required Pre-Run Numeric Metrics (Unmeasured Prior to Run) | Status |
|---|---|---|---|
| **S0** | `#9859` | Cold start (cold & warm pool), `git clone`, streaming latency, RAM/session, TCO & ops surface across Arm A (bespoke + `runsc`), Arm B (`k3s + agent-sandbox + gVisor`), Arm C (`k3s + agent-sandbox + Kata`); Arm D (Cloudflare) complete 2026-12-25 (`0.00` retired, gate undischarged) | Arms A/B pending (Arm C parked under CTO R1 unless `S3`/`S5`/`S2` disqualifies gVisor) |
| **S1a** | `#9843` | Locked above (`S1a-1..S1a-10`, CTO T1–T4, 2026-12-26) | **FAIL** (8/10 pass; `S1a-2` `git clone` `5.34x > 4.0x` [abs `976 ms`] & `S1a-6` stream tail `+34 ms > 25 ms`; **`ADR-325` Flip Fact F2 FIRES**; `--directfs=false` gofer `28.5x`/`16.3x` ineligible; see [s1a-gvisor-canary-spike-results.md](../../../project/s1a-gvisor-canary-spike-results.md) -> proceed to S1b `#9863` Kata comparison; *post-S1b 2026-12-27 CTO R1 ratio amendment above selects `--directfs=true` contingent on `S0-OC`*) |
| **S1b** | `#9863` | Locked above (`S1b-1a`/`S1b-1b`..`S1b-10`, CTO T1–T4, 2026-12-26) | **FAIL** (8/11 pass, 3/11 fail on `virtiofs` primary: `S1b-2` `git clone` `5,135 ms` / `18.64x > 4.0x`, `S1b-4` 2,000-file I/O `2,030 ms` / `10.61x > 10.0x`, `S1b-7` steady inc. host RSS `+369.0 MiB > 256 MiB` [`537.1 MiB` total peak]; `S1b-6` stream tail passed `3.0 ms` / `+1.0 ms`; **`virtio-blk` comparison arm passed 3/3 I/O gates** [`1.71x` git clone, `1.23x` npm, `0.76x` open/close]; conditional TR5 fallback issue `#14774` opened per CTO T4; see [s1b-kata-canary-spike-results.md](../../../project/s1b-kata-canary-spike-results.md)) |
| **S0-OC** | `#9773` / `#9842` | Locked above (`OC-1..OC-7`, CTO R1–R2, 2026-12-27): exact-image `/usr/local/bin/opencode` `v2.5.1` (Bun `v1.4.4`) + baked broker plugin + streaming/SQLite/`shell` tool + RAM/`N=2` inside pinned `runsc` `release-20261226.0 --platform=systrap --directfs=true` | **PASS** (7/7 pass on `ext4` at `$0.00`: `OC-2` cold `p95=782.2 ms` [`0` `SIGABRT`, `0` `ENOSYS`, `4.19.0-gvisor`], `OC-3` `3/3` streaming + `417,792 B` SQLite `opencode.db` [`0` errs], `OC-4` `3/3` `shell` tool `p95=489.0 ms` [`+215.0 ms`], `OC-5` baked broker plugin `8/8` hooks, `OC-6` peak `460.2 MiB` [`+64.6 MiB` inc., steady `309.4 MiB`, `2/2` concurrent `0` leaks, `/dev/cuse`+`mknod` blocked], `OC-7` historical/amended integrity; see [s0-opencode-runsc-verification-gate-results.md](../../../project/s0-opencode-runsc-verification-gate-results.md) -> proceed to `S3` `#9845` / `S5` `#9847`) |
| **S2** | `#9844` | `runsc` host supervisor launch/reap latency, `ADR-161` transient cgroup enforcement, parent-death reap time, workspace bind I/O overhead | Unmeasured |
| **S3** | `#9845` | Locked above (`S3-1..S3-8`, CTO T1–T5, 2026-12-27) | **CONDITIONAL GO** (pre-run `NO-GO` `7/8` preserved verbatim: `S3-1`/`S3-3`–`S3-8` PASS across live `runsc --network=none --host-uds=open` `ro`-mount runs — `api_key`+`oauth_token` swap, `cost-writer` parity, `600 s` `TTL/4` offline `jwt_refresh` + `0.78–1.19 ms` `denied_jti`, `curl`/`git` (`ls-remote`/`clone`/`push`)/`fetch` over `egress.sock` + RFC 5280 Name-Constrained CA, `0` secret/log hits across all 3 live active containers / `83` surfaces incl. `/tmp`, 2-tenant isolation; `S3-2` `p50=3–5 ms`, `0/250` drops, initial `p95=54–71 ms` / `incP95=+3/+43 ms`, hardened v3 `p95=43–59 ms` / `incP95=+20/+15 ms`; accepted via CTO T5 gated on S2 `#9844` `cpx32` tail conformance; see [s3-credential-broker-spike-results.md](../../../project/s3-credential-broker-spike-results.md)) |
| **S5** | `#9847` | Per-sandbox netns egress policy blocking loopback `/internal/metrics`, abstract sockets, private `10.0.1.0/24`, metadata `169.254.169.254`, Inngest, and `git-data` | Unmeasured |
| **S6** | `#9848` | Two-tenant red-team isolation harness (heap, `/proc`, FS, netns, abstract sockets, virtiofs/gofer, replay/stream keying); Stage-1 merge gate | Unmeasured |

### Threat Model (`T1–T13`) & Accepted Residuals

Adversaries: **(A1)** malicious tenant or prompt-injected agent with full tool use inside its sandbox; **(A2)** compromised dependency or MCP tool; **(A3)** curious tenant probing neighbors; **(A4)** network attacker on private net; **(A5)** compromised control plane or supervisor.

| ID | Threat | Target Control | Residual |
|---|---|---|---|
| **T1** | Read another tenant's heap or session state | Separate sandbox (own userspace kernel/microVM + process space) per session; no shared parent heap holds tenant plaintext | `runsc`/hypervisor escape; shared host kernel under gVisor |
| **T2** | `/proc/<pid>/environ` or `/proc` enumeration | Sandbox-private procfs; supervisor-owned env; claim secret delivered via one-line `stdin` pipe (never `argv`/`env`) | — |
| **T3** | Cross-tenant filesystem access | Sandbox mounts only own workspace; supervisor verifies signed tenant claim per launch | Gofer/virtiofs/overlay bugs; if gVisor uses `--directfs=true` (required because `--directfs=false` failed S1a-2/S1a-4 at `28.5x`/`16.3x`), the sentry runs with direct host-FD access (higher sentry privilege per `runsc flags` & CTO T3) |
| **T4** | Network lateral movement (`127.0.0.1`, abstract sockets, `10.0.1.0/24`, `169.254.169.254`, Inngest, `git-data`) | Per-sandbox netns/netstack + per-session egress allowlist (`cron-egress-nftables.sh` pattern); explicit private-net/metadata blocks | Allowlisted egress exfiltration of tenant's own data |
| **T5** | Sandbox escape / host kernel LPE | Pinned + checksummed `runsc` (or Kata Cloud Hypervisor); patch cadence; per-host tenancy cap | Unpatched LPE window; `--directfs=true` widens sentry blast radius on sentry RCE (CTO T3); TR5 fallback is shared-kernel |
| **T6** | Supervisor compromise | Minimal host systemd unit; peer-credential + mTLS/signed-claim authN; no tenant data stored; every launch audited | Privileged host component — requires focused security review |
| **T7** | Credential exposure | Every tenant credential injected at egress/model hop (`ADR-325` + `#9845`), never inside sandbox; opaque `credentialHandle`; 600 s tenant JWT; service-role tools excluded by AST CI gate | Tenant data readable inside its own sandbox by design |
| **T8** | Control-plane compromise affecting all tenants | Control plane holds routing + master secrets (service role, BYOK master key); no tenant plaintext at rest in heap | **Accepted residual:** control plane holds master secrets |
| **T9** | Resource exhaustion / noisy neighbor | `ADR-161` systemd transient scopes per sandbox + `pids.max` + memory/CPU ceilings + fleet cap | Host-level DoS |
| **T10** | Placement defect lands session in wrong tenant workspace | Lease-keyed placement + single pre-lease `(mode, activeWorkspaceId)` snapshot + per-launch workspace bind + negative tests | — |
| **T11** | Control-plane stream/replay cross-tenant mix-up | Per-conversation/tenant keying + instance-identity registry guard + two-tenant isolation tests (S6) | — |
| **T12** | Supply chain (`runsc`, executor bundle) | Pinned version + digest/checksum; second-bundle AST import-boundary gate (prototyped by S4 Guard 1); SBOM | — |
| **T13** | Executor crash/hang mid-turn leaks or corrupts state | Crash/SIGKILL/EOF maps to CLI-exit iterator throw; 100% pending gate cancellation `<= 500 ms`; parent-death reap; executor quiesce barrier before worktree replication | Resume fidelity depends on transcript persistence (S8 `#9850`, S10 `#9865`) |

**Accepted Residuals (Explicitly Recorded):**

1. Control plane continues to hold master secrets (Supabase service-role key, BYOK envelope master key) — mitigated by minimizing control-plane exposure and keeping untrusted agent execution outside the web process.
2. Under gVisor (`runsc`), a `runsc` or host-kernel escape remains a non-zero residual (shared host kernel beneath userspace kernel); S1b evaluates hardware-virtualized Kata Containers (Cloud Hypervisor) as the stronger boundary if required.

### Related ADRs (Verified by Filename)

| ADR Filename | Relationship |
|---|---|
| `ADR-030-inngest-as-durable-trigger-layer.md` | Durable trigger plane stays in control plane; Stage-2 cron/eval triggers route through executor contract |
| `ADR-030-multi-tenant-deploy-substrate.md` | Per-tenant GH Actions OIDC + tenant-owned cloud accounts (deploying tenant projects under a credential-aggregation ceiling — orthogonal to Soleur's own executor-host deploys, shared single-tenant credential-custody philosophy) |
| `ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md` | **Amended (§8 Phase 4a):** Stage-3 cross-host placement rides `ADR-068` after Phase 3 GA |
| `ADR-075-agent-sandbox-tenant-read-isolation.md` | **Amended (Option B):** `bwrap` remains interim mechanism until Stage 1 ships per-session sandboxed executor |
| `ADR-100-inngest-dedicated-single-host-singleton-control-plane.md` | Inngest remains a dedicated singleton control-plane host (NG8) |
| `ADR-113-support-persona-scoped-concierge.md` | `WorkspaceMode` (`support` vs `command_center`) resolved once in control-plane prep before executor launch |
| `ADR-118-proxy-cert-sans-track-the-cluster-roster.md` | Executor hosts joining the internal proxy mesh must register SANs via the cluster roster contract (FR7) |
| `ADR-119-luks-at-rest-for-the-live-workspaces-volume.md` | Shared LUKS workspaces volume retained (NG6); S9 (`#9864`) evaluates warm-pool vs late-bound attach |
| `ADR-122-boot-time-delivery-and-enforcement-for-container-sandbox-security-controls.md` | Boot-time immutable delivery & enforcement model carried to executor host `cloud-init` / `runsc` pin |
| `ADR-143-active-active-web-ingress-drain-gated-host-lifecycle.md` | Drain-gated host lifecycle maps onto `RemoteQuery` `drain(graceMs)` + `SIGTERM` executor teardown |
| `ADR-161-memory-backstop-via-systemd-transient-scopes.md` | Per-sandbox transient systemd cgroup scopes enforce memory/PID isolation (S2 `#9844`, T9) |
| `ADR-243-inngest-steps-cross-the-cloudflare-proxy-and-must-stream.md` | Reconciled as a Stage-2 gate before moving cron/eval workloads onto executor hosts |
| `ADR-272-agent-credential-isolation-via-sandbox-credentials-deny.md` | Anthropic credential withholding invariant carried into `executor-query.ts` SDK hygiene |
| `ADR-278-opt-in-open-web-egress-via-dedicated-connect-gateway.md` | Session-to-tenant CONNECT egress hop preserved; `egress_state` pushes live revocation into executor |
| `ADR-309-durable-action-bound-approval-requests.md` | Durable approvals remain parent-owned; executor triggers them via collapsed `approval_request` |
| `ADR-311-credential-broker-mechanism-measured-before-built.md` | Broker mechanism & public-copy CLO gate (`Decision 6`) unchanged |
| `ADR-325-egress-credential-injection-is-a-property-of-the-hop.md` | Governs egress injection independence, Flip Fact F2, widened S3 (`#9845`), and managed-platform contingency |
| `ADR-354-agent-model-traffic-goes-through-a-loopback-relay.md` | Loopback model relay sets custom-base-URL env invariants; Stage 1 needs sandbox-netns bridge + S3 hop-side credential swap |
| Epic `#6641` | Cross-linked architecture/platform foundation epic |

## Consequences

- **Positive:**
  - Locking S4 numeric pass/fail thresholds in `ADR-355` before measurement eliminates post-hoc threshold drift.
  - A transport-neutral `RemoteQuery` protocol isolates Stage-1 control-plane refactoring from S0/S1 runtime selection (gVisor vs. Kata vs. TR5 fallback) and from single-host vs. k3s transport evolution.
  - Separating control-plane prep from pure executor query construction closes the `#4767` + `byok-resolver` concurrent workspace-switch race and enforces zero DB/BYOK imports in executor code via AST CI guards.
- **Negative / Trade-offs:**
  - `realSdkQueryFactory` has grown to 2,165 LOC (up from ~1,360 LOC in Oct 2026), with 979 LOC of bridge/shared state (`ExecutionGrants`, `soleur_platform` MCP server, `toolAttemptCollector`, `egressChainNoticeHook`, `ccDeps`, and autonomous-ack posture). Stage 1 must proxy `soleur_platform` write/grant checks back to the control plane (`tool_rpc`) so an untrusted executor cannot forge `ExecutionGrants`.
  - `ADR-354` `model-relay.ts` currently passes credentials through on `127.0.0.1`; Stage 1 cannot claim "Anthropic key never enters the sandbox" until S3 (`#9845`) lands hop-side credential swap for both `api_key` and `oauth_token` schemes.
  - `handleCcCloseQuery` workspace replication requires an explicit executor quiesce/exit barrier after `RemoteQuery.close()` so a dying executor cannot mutate files mid-replication.
- **Neutral:**
  - Zero production files, container images, Terraform roots, or C4 diagrams change in Stage-0 Spikes S4 (`#9846`), S1a (`#9843`), S1b (`#9863`), S0-OC (`#9773`/`#9842`), and S3 (`#9845`).

## Cost Impacts

- **Stage-0 Spikes S4 (`#9846`), S1a (`#9843`), S1b (`#9863`), S0-OC (`#9773`/`#9842`), and S3 (`#9845`):** **$0.00** incremental cloud or vendor spend. All S4, S1a, S1b, S0-OC, and S3 prototype/canary/broker harness code, offline unit/guard tests, live `runsc` `systrap` runs (Claude Code & exact-image OpenCode `v2.5.1`), and live local `/dev/kvm` Kata `4.5.0` / Cloud Hypervisor `v54.1` measurements executed locally and on existing GitHub Actions CI runners using synthetic fixtures (per CTO Rulings T2 `2026-12-26`, R1/R2 `2026-12-27`, and T1–T5 `2026-12-27`).
- **Downstream Stage-0 / Stage-1 Cost Preview (Uncommitted, Gated Separately):**
  - Under CTO R1 (`2026-12-27`, `S0-OC` PASS `7/7`), gVisor `runsc --directfs=true` on Hetzner Cloud is the active primary substrate; S2 (`#9844`) requires a short-lived throwaway Hetzner Cloud EU `cpx32` for target-host conformance verification (separate operator spend authorization before provisioning).
  - Kata `virtio-blk` remains parked as the pre-designated escalation fallback only if `S3`/`S5`/`S2` trips a CTO R1 disqualifier; advancing it via S9 (`#9864`) + S11 (`#9866`) + S0 Arm C (`#9859`) would require one KVM-capable EU node (e.g., Hetzner Robot AX42 at EUR 97.30/month + EUR 49 setup) only if explicitly authorized (plus CLO Robot AVV gate `D7-G1-AVV` before any personal data).
  - No new paid vendor or sub-processor is introduced by this ADR.

## NFR Impacts

Assessed against the NFR register (`knowledge-base/engineering/architecture/nfr-register.md`) for Stage-0 Spikes S4 (`#9846`) / S1a (`#9843`) / S1b (`#9863`) / S0-OC (`#9773`/`#9842`) / S3 (`#9845`) and projected Stage-1 adoption. **No production NFR changes status in Stage 0** (quarantined test/spike code and `status: proposed` ADR only):

- **`NFR-001` (Logging) & `NFR-033` (Unified Logging Format):** Stage 1 will emit structured executor lifecycle, crash-classification, and approval-latency telemetry (`SOLEUR_EXECUTOR_*`) to Sentry/Better Stack without logging secrets or message bodies. S4 verifies zero plaintext secret leakage across wire logs and `init` payloads.
- **`NFR-007` (Circuit Breaker):** `RemoteQuery` enforces bounded credit flow control (`64 frames / 4 MiB`), fail-closed `ProtocolBackpressureViolationError` fuse, `handshakeTimeoutMs`, `exitFlushGraceMs`, and immediate pending-gate cancellation (`<= 500 ms`) on executor death.
- **`NFR-024` (Attack Prevention) & `NFR-038` (Least Privilege Container Images / Custody):** Stage 1 moves the untrusted SDK loop and CLI out of the shared multi-tenant web heap into per-session sandboxes with zero Supabase/BYOK dependencies and `stdin`-only SHA-256 claim secret verification. S4 AST Guard 1 pins this boundary structurally.
- **`NFR-026` (Encryption In-Transit):** `FramedMtlsTransport` enforces TLS 1.3 mutual-TLS (`minVersion/maxVersion: "TLSv1.3"`, separate ephemeral ECDSA P-256 roots, `requestCert: true`, `rejectUnauthorized: true`, peer fingerprint check); `SocketpairTransport` uses kernel-private inherited fd-3 anonymous IPC with zero network or filesystem exposure.

## Principle Alignment

Verified against `knowledge-base/engineering/architecture/principles-register.md`:

| Principle (Verified Register Title) | Alignment in ADR-355 / S4 |
|---|---|
| **`AP-011` (ADRs for architecture decisions)** | Records the executor topology, pre-run Stage-0 pass/fail thresholds, and amendments to `ADR-068` §8 / `ADR-075` Option B in rich 8-section ADR form before Stage-1 build. |
| **`AP-012` (New vendor checklist)** | No new vendor or sub-processor added in Stage 0; any non-Hetzner or managed-platform adoption stays gated behind `ADR-325` Decision 3, CLO gates (`#9853`), and `AP-012`. |
| **`AP-013` (Process-local state for runner sessions — superseded by `ADR-068`)** | Explicitly advances past `AP-013`'s single-process assumption by moving the untrusted SDK loop out of the shared web process behind `RemoteQuery` while keeping runner state control-plane-owned. |
| **`AP-015` (Always-enforce-workspace)** | Control-plane prep resolves `(mode, activeWorkspaceId)` once before opening the BYOK lease and passes an immutable `workspaceId`/`resolvedCwd` snapshot across the boundary (closing `#4767` + `byok-resolver.ts:185` divergence). |
| **`AP-020` (Untrusted input at the agent boundary)** | Treats every executor-to-parent frame as untrusted input validated via `z.strictObject` (`zod/v4`), pre-allocation `4 MiB` framing caps, latched failed decoder state, and fail-closed `ackPostureMs`/`selectedOption`/`credit` checks. |
| **`AP-021` (Diagnostic honesty in operator-facing messages)** | Explicitly records reverted Arm F (`#9873`/`#9874`), the `ADR-354` pass-through credential gap (owed to S3 `#9845`), `ExecutionGrants` control-plane residency, post-review T1 clarifications (`T1-r1`/`T1-r2`), and keeps `ADR-355` `status: proposed` / `#9854` OPEN until S1–S6 report. |

## Diagram

```mermaid
flowchart LR
  subgraph CP["Control Plane (apps/web-platform)"]
    Runner["soleur-go-runner (createSoleurGoRunner)"]
    Prep["control-plane-prep (pre-lease workspace snapshot + BYOK lease zeroize)"]
    RQ["RemoteQuery (satisfies Query, credit flow control, pendingApprovals)"]
    Relay["Model / Egress Hop (ADR-325 + ADR-354 -> S3 #9845)"]
    Runner --> Prep
    Prep --> RQ
    Prep -. "opaque credentialHandle" .-> Relay
  end

  subgraph Transport["RemoteQueryTransport (4B uint32BE + strict JSON <= 4 MiB)"]
    SP["SocketpairTransport (inherited fd-3 AF_UNIX)"]
    MTLS["FramedMtlsTransport (TLS 1.3 mTLS, dual roots)"]
  end

  subgraph Exec["Isolated Per-Session Executor (gVisor / Kata / TR5)"]
    Worker["executor-worker (PARKED -> CLAIMED -> READY -> DRAINING -> EXITED)"]
    EQ["executor-query (pure SDK options + hygiene, zero DB/BYOK imports)"]
    CLI["Agent SDK query() + claude CLI"]
    Worker --> EQ
    EQ --> CLI
  end

  RQ <--> SP
  RQ <--> MTLS
  SP <--> Worker
  MTLS <--> Worker
  CLI -. "HTTPS / model traffic" .-> Relay
```
