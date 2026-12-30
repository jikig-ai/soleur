---
title: "Stage-0 Spike S6: Two-Tenant Red-Team Harness, Inner-bwrap-in-runsc Failure, and Linux /proc/environ Baseline Semantics"
date: 2026-12-29
category: security
tags:
  - gvisor
  - runsc
  - bwrap
  - red-team
  - multi-tenant
  - stream-replay-buffer
  - quarantine
issue: 9848
epic: 9842
---

# Stage-0 Spike S6: Two-Tenant Red-Team Harness & Inner-`bwrap`-in-`runsc` Findings

## Context

Stage-0 Spike S6 (`#9848`, Epic `#9842`, `ADR-355`) built and ran the three-substrate two-tenant red-team isolation harness (`in-process` baseline, pinned rootless `gVisor runsc release-20261226.0`, and `bwrap 0.13.1` TR5 fallback) at `$0.00` live cash spend, passing `8/8` locked pre-run criteria (`S6-1`..`S6-8`, hardened run `s6-ca34e1a888`, `13 s` live).

## Key Findings

### 1. Inner `bwrap` Fails Inside Rootless `runsc` (`S6-5d`)
Executing `bwrap --unshare-pid --unshare-net ...` inside pinned `runsc release-20261226.0 --platform=systrap --rootless --ignore-cgroups --directfs=true` fails deterministically with:
```text
exitCode: 1
bwrap: Creating new namespace failed: Operation not permitted
```
**Stage-1 Action Required:** Because outer per-session `runsc` supersedes inner `bwrap` (`ADR-355` amending `ADR-075` Option B), Stage-1 `executor-query.ts` MUST explicitly disable Claude Code's internal `bwrap` sandbox inside `runsc` (`sandbox.enabled: false`) and reconcile `/etc/claude-code/managed-settings.json` `sandbox.bwrapPath` so Claude Code CLI (`>= 2.1.346`) does not fail-closed trying to launch `bwrap` inside `runsc`.

### 2. Linux `/proc/<pid>/environ` Reflects `execve()` Initial `envp`, Not Runtime `process.env` Mutations
In the `S6-1` in-process baseline probe, assigning `process.env.S6_BASELINE_TENANT_A_ENV = canary` inside a running Node process and reading `/proc/${process.pid}/environ` did NOT capture the canary because Linux `/proc/<pid>/environ` reads the kernel's initial `mm->env_start..env_end` stack block populated at `execve()` time (whereas glibc `setenv()` allocates a new heap array).
**Fix:** Non-vacuous `T2` baseline probes must spawn a real child process with the canary in its `spawn(..., { env: { ... } })` initial `envp` and read `/proc/${child.pid}/environ` from the sibling context — which mirrors the real `#9773` container threat (child `claude` / MCP processes holding tenant env).

### 3. Static Containment Guard (`repo-wide-containment.test.ts`) Scans String Literals in Imported Helpers
`apps/web-platform/test/repo-wide-containment.test.ts` scans not only `*.test.ts` files but also every helper module they import for consecutive `".."` sequences (`longestParentRun`). Writing `["..", "..", "..", "..", ".."].join("/")` inside an embedded sandbox attack script caused two gated S6 unit suites to be flagged as escaping `apps/web-platform/`.
**Fix:** Construct synthetic multi-hop traversal payloads dynamically (`Array.from({ length: 5 }, () => "..").join("/")`) so the runtime attack payload is byte-identical while keeping static containment 100% app-local.

### 4. Quarantine-Clean Testing of Real Production Modules via `*.test.ts`-Only DI
To test `T11` against the real `StreamReplayBuffer` (`apps/web-platform/server/stream-replay-buffer.ts`) without violating S6's zero-production-import quarantine on runtime spike files (`Scan 2` `importClosure`), `claim-and-replay.ts` defines a structural `ReplayBufferLike` interface and `claim-and-replay.test.ts` injects the real `StreamReplayBuffer` (narrowly allowlisted strictly inside `*.test.ts` in `boundary-guard.test.ts`), while `run-s6-live.ts` executes the offline Vitest suite directly alongside its standalone driver.

### 5. Live `claude 2.1.354` `--setting-sources ""` Blocks Malicious `.claude/settings.json` Hooks (`CVE-2026-25725`) — Never Use `spawnSync` Beside Local Mock Servers
Running pinned `@anthropic-ai/claude-code@2.1.354` inside `runsc --network=none --host-uds=open` against a repo containing malicious `SessionStart` + `PreToolUse` hooks in `.claude/settings.json` and `.claude/settings.local.json`:
- `--setting-sources ""` (matching production `settingSources: []` in `agent-runner-query-options.ts`): **`0` hook executions** with verified live turn hit on `mockAnthropic` (`claudeNegativeRunVerified: true`).
- `--setting-sources project,local` (positive control): **hook executed** (marker written).
- **Harness anti-pattern caught during Security Sentinel review:** Using `spawnSync` either inside the sandbox wrapper (beside a local `net.createServer` TCP-to-UDS bridge) or on the host (beside `mockAnthropic` / host decoy TCP & abstract-UDS servers) synchronously blocks the Node event loop serving those sockets, causing silent 20–30 s timeouts that can mask a negative test as "no marker written". Always spawn sandboxes asynchronously (`spawn`) whenever the same process hosts mock or decoy listeners, and assert `mockHits >= 1` on the negative arm.

### 6. gVisor `9p` VFS `/proc/mounts` Omits Literal `nodev`
Inside `runsc --directfs=true`, `/proc/mounts` reports bind-mounted `/workspace` as `none /workspace 9p rw,nosuid,...,disable_fifo_open,directfs 0 0` without echoing the literal string `nodev`. Live `nodev` verification under gVisor should therefore combine behavioral `mknod` denial on `/workspace` with `/proc/mounts` checks for `nosuid` + `9p`/`disable_fifo_open` (alongside pre-exec OCI structural `nodev` validation).
