# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9846-s4-remote-query-spike/knowledge-base/project/plans/2026-12-26-feat-s4-remote-query-protocol-prototype-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-9846-s4-remote-query-spike-20261226T091059Z
- Plan artifact: complete (selector=branch)
- cto_spawns: 2

### Errors
None

### Decisions
- CTO Ruling T1 (Pre-Run S4 Pass/Fail Bar in ADR-355): 100% DispatchEvents parity; approval round-trip p95 <= 15 ms / max <= 50 ms (socketpair) and p95 <= 30 ms / max <= 100 ms (mTLS) over >= 100 round trips; slow-WS backpressure (2,000 frames / >= 16 MiB + 4 MiB byte-cap) <= 64 frames / 4 MiB queued, <= 32 MiB post-GC (heapUsed + external) delta (T1-r2), 0 drops; SIGKILL/EOF CLI-exit throw + 100% gate cancel <= 500 ms (p95 <= 100 ms); Stage-1 production cut <= 30 prod files / <= 5.5k net prod LOC with tests reported separately (T1-r1).
- CTO Ruling T2 (Transport & Framing): 4-byte uint32BE length-prefixed JSON (<= 4 MiB pre-alloc cap) over inherited fd-3 anonymous socketpair and TLS 1.3 mTLS (separate serverRoot/clientRoot via x509.ts), protocol-layer credit flow control for sdk_message only, stdin SHA-256 claim secret, zero as-any casts (satisfies Query).
- CTO Ruling T3 (realSdkQueryFactory Cut): two-phase control-plane-prep.ts vs pure executor-query.ts; single pre-lease (mode, activeWorkspaceId) snapshot; BYOK lease zeroized before .next(); opaque credentialHandle noting ADR-354 pass-through gap for S3 #9845.
- CTO Rulings T4 & T5: spike quarantined under apps/web-platform/test/remote-query-spike/ (zero production file edits); provisional ADR-355 with status proposed and no adr frontmatter key, keeping #9854 open until S1-S6 report.

### Components Invoked
- soleur:plan
- soleur:plan-review
- soleur:deepen-plan
- soleur:typescript-node
- soleur:nextjs-react
- soleur:spec-templates
- research
- soleur:engineering:cto
- soleur:engineering:review:typescript-reviewer
- soleur:engineering:review:code-simplicity-reviewer
- soleur:engineering:review:architecture-strategist
- soleur:engineering:review:security-sentinel
- soleur:product:spec-flow-analyzer

## Operator Constraints

- constraint: Work from a fresh origin/main worktree in /data/git-repositories/jikig-ai/soleur and never edit the detached root checkout.
- constraint: Follow soleur:review, soleur:compound, soleur:ship, and soleur:postmerge.
- constraint: Never expose real credentials, operator emails/IPs, or tenant data in synthetic spikes.
- constraint: Never alter dated text in ADR-325 (append-only amendments) and never change public/legal wording without CLO review.
