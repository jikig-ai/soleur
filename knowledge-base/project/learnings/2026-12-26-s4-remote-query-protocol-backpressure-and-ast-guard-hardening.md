---
title: "S4 RemoteQuery Protocol Hardening: Credit-Based Backpressure, Synchronous Fatal Latching, Node v26 Memory Accounting, & Fast Sound AST Boundary Guards"
date: 2026-12-26
category: engineering
tags:
  - remote-query
  - sandbox
  - backpressure
  - tls-mtls
  - ast-guard
  - vitest
epic: 9842
issue: 9846
pr: 14728
adr: ADR-355-tenant-sandboxed-executor-topology.md
---

# S4 RemoteQuery Protocol Hardening: Credit-Based Backpressure, Synchronous Fatal Latching, Node v26 Memory Accounting, & Fast Sound AST Boundary Guards

## Context

Stage 0 Spike S4 (`#9846`, PR `#14728`, provisional `ADR-355`) prototyped a runtime-neutral `RemoteQuery` (`satisfies Query`, zero `as any`) over dual transports (kernel-inherited fd-3 `SocketpairTransport` and ephemeral dual-root TLS 1.3 `FramedMtlsTransport`) plus a two-phase `realSdkQueryFactory` split (`control-plane-prep.ts` vs pure `executor-query.ts`), quarantined under `apps/web-platform/test/remote-query-spike/`. Multi-seat review (9 lenses + 4 fix-round seats + fresh-eyes verifier) surfaced several generalizable engineering patterns worth carrying straight into Stage 1 (`#9842`) and future AST guards.

## Key Engineering Solutions

### 1. Credit-Based Flow Control + Batched Replenishment (Never `socket.pause()` on a Multiplexed Stream)

- **Problem:** Pausing a single duplex socket on slow WebSocket consumers head-of-line deadlocks live control frames (`approval_request`, `approval_cancel`, `fatal`, `exit`). Conversely, emitting a `credit` frame per consumed `sdk_message` generated 1,820 control frames per 2,000 data frames over TLS 1.3.
- **Solution:** Keep the socket unpaused; gate `sdk_message` sends on explicit `{ type: "credit", addFrames, addBytes }` credits (`64 frames / 4 MiB` window) with a fail-closed parent fuse (`ProtocolBackpressureViolationError`). Replenish credits in batches once consumed frames reach `>= 16` or consumed bytes reach `>= 1 MiB`, backed by a single coalesced `15 ms` `.unref()`'d idle flush timer.
- **Measured effect:** Credit frames dropped from `1,820` to `126` (`93%` reduction) while keeping `approval_request` RTT under full `64/64` saturation at `1.55–3.79 ms` (`< 30 ms` gate) and `heapUsed + external` post-GC delta at `1.52–3.02 MiB` (`<= 32 MiB` gate).

### 2. Synchronous `failFatal()` Latch + `fatalExitCode` Guard Against Pipelined Brute-Force and Exit-Code Inversion

- **Problem:** Awaiting `sendRaw({ type: "fatal" })` before setting `state = "CLOSING"` allowed a pipelined second `claim` frame in the same TCP/socket burst to execute before the worker exited. Separately, `socket.on("close")` checking `if (state !== "EXITED") process.exit(0)` could invert a fatal exit code `1` to `0` if the parent tore down the socket right after reading `fatal`.
- **Solution:** Synchronously latch `fatalExitCode = 1`, `state = "CLOSING"`, and `socket.pause()` *before* awaiting any I/O in `failFatal()`, break out of the decoded-frame loop on `isClosingOrExited()`, and guard `socket.on("close")` with `if (!isClosingOrExited()) { state = "EXITED"; process.exit(fatalExitCode ?? 0); }`.

### 3. Node v26 `process.memoryUsage()`: `external` Already Includes `arrayBuffers`

- **Problem:** Checking `heapUsed` alone misses native `Buffer` allocations inside `recvQueue`; summing `heapUsed + external + arrayBuffers` double-counts `arrayBuffers` on Node v26 (`v26.15.1`). Meanwhile, `rss` inside a shared Vitest worker reflects V8 page retention from unrelated tests.
- **Solution (CTO ruling T1-r2):** Gate bounded-memory backpressure on post-GC `heapUsed + external <= 32 MiB`, while logging `arrayBuffers` and `rss` observationally with an explicit shared-process caveat. In `FrameDecoder`, release consumed chunk `Buffer` slots immediately (`this.chunks[this.headIndex] = EMPTY_BUFFER`) before advancing `headIndex` so consumed `ArrayBuffer`s are not pinned until compaction.

### 4. Childless/Remote Transports Still Owe an Orderly Wire `close` Frame

- **Problem:** Gating `transport.send({ type: "close" })` on `typeof transport.signalChild === "function"` silently dropped the orderly `close` frame for childless/remote transports (e.g., k3s/remote-host mTLS sockets), turning orderly closes into abrupt EOFs.
- **Solution:** Always emit `{ type: "close", reason: "parent_close" }` when `sendCloseFrame && childExitInfo === null`, using `sendPromise.finally(cleanupOnce)` + a bounded `.unref()`'d fallback timer (`cancelTimer` on settle) when no local child process exists.

### 5. Fast, Sound Repo-Wide AST Boundary Guards (`source-scan.ts`)

- **Problem:** Calling `stripComments()` (which recursively invokes TypeScript's `node.getChildren(sf)` on every AST token) across ~3,200 files or even ~60 large files (`cc-dispatcher.ts` is 347 KB) caused `boundary-guard.test.ts` to exceed Vitest's `16_000 ms` default timeout (`17.6–68.9 s`). Naively skipping `\` or `import.meta` introduced real soundness bypasses (`remote\-query-spike`, line-continuation `\<newline>`, comment-split `import/*x*/.meta.glob`, and root ancestor globs normalizing to `"."` / `"./"`).
- **Solution:**
  1. Memoize `diskReader` per file (`memoizedDiskReader`) so multi-row mutation tests read disk once instead of 6×.
  2. Run a linear-time `decodeJsEscapes(src)` (handling `\\\r?\n`, `\u{...}`, `\uXXXX`, `\xXX`, and identity backslash escapes `\-`/`\s`) + bounded `IMPORT_META_GLOB_RE` (`[\s\S]{0,80}`) before invoking `stripComments`/`moduleEdges`.
  3. Treat root-level glob prefixes (`"."`, `"./"`, `""`, `".."`, `"../..."`) as matching all subdirectories under `APP_ROOT`.
- **Measured effect:** Dropped baseline audit time from `68.9 s` -> `2.0 s` (`34×` faster) while proving all escape, optional-chaining `getBuiltinModule`, and root-glob bypasses fail RED in mutation rows.

### 6. Subprocess-Spawning Vitest Tests Need 1–2 Spawns per `it(...)` and Pre-Attached Exit Listeners

- **Problem:** Bundling 4 sequential `node --import tsx` worker spawns into one `it(...)` exceeded Vitest's `16_000 ms` timeout under parallel file contention. Attaching `once(child, "exit")` *after* awaiting a `fatal` frame risked hanging if the child exited before the listener registered.
- **Solution:** Keep subprocess integration tests at 1–2 worker spawns per `it(...)` (explicit `30_000 ms` timeout only for 3-mode crash loops), attach `const exitPromise = once(child, "exit")` *before* sending triggering frames, and guard with `child.exitCode !== null || child.signalCode !== null`.

## Session Errors

1. **Worktree CWD mismatch (`rg: apps/web-platform/server/soleur-go-runner.ts: No such file or directory`)** — Recovery: Explicitly `cd` into the feature worktree root before every shell command. — **Prevention:** Always prefix commands with `cd <worktree-root> &&` when the shell's default working directory differs from the active git worktree.
2. **Wrong `plugins/soleur` Vitest binary path (`./node_modules/.bin/vitest: No such file or directory`)** — Recovery: Run web-platform Vitest from `apps/web-platform` and plugin shell/runner scripts via `bash`. — **Prevention:** Check which package owns `node_modules/.bin/vitest` before chaining a multi-package command.
3. **`technical-ruling-gate.sh` wrong directory guess (`${CLAUDE_PLUGIN_ROOT}/scripts/`)** — Recovery: Locate script under `${CLAUDE_PLUGIN_ROOT}/skills/brainstorm-techniques/scripts/` (or repo `scripts/`). — **Prevention:** Never guess plugin helper paths; resolve them from the owning skill's `scripts/` directory or `find`.
4. **AST `stripComments` + loose prefilters caused `boundary-guard.test.ts` 16s timeout across 3 iterations** — Recovery: Added `memoizedDiskReader`, `decodeJsEscapes()`, and bounded `IMPORT_META_GLOB_RE` (2.0s baseline, 0 soundness bypasses). — **Prevention:** Never call `source-scan.ts`'s `stripComments` (recursive `node.getChildren(sf)`) unconditionally across thousands of files or loose substring hits like `glob` (`globalThis`) or `import`+`meta`+`glob`; pair a decoded-escape linear prefilter with mutation rows covering identity escapes, line continuations, and root globs.
5. **Cold-JIT single-sample HoL latency (`30.43 ms` vs `< 30 ms`) under concurrent `eslint-config.test.ts` CPU contention** — Recovery: Added 1 warmup approval RPC while saturated (`64/64`, `0` consumed) and awaited the measured RPC before encoding frame 64 (`1.55–3.79 ms`). — **Prevention:** Warm up JIT/Zod schemas with at least 1 discarded round trip before asserting tight sub-30 ms IPC latency ceilings in Vitest suites that run concurrently in CI.
6. **`buildAuthFailureMessages()` fixture omitted CLI `<synthetic>` model** — Recovery: Read `server/agent-auth-match.ts` and updated fixture to `model: "<synthetic>"`, `is_api_error_message: true`, `error: "authentication_failed"` so `onAgentAuthFailure` fires (`length === 1`). — **Prevention:** Derive protocol/matcher test fixtures directly from the production matcher's invariants rather than guessing message shape.
7. **`T-I2` microtask ordering race (`pendingCountAfterGate1` sampled `2` before `await` continuation decremented to `1`)** — Recovery: Replaced `queueMicrotask` snapshot with deterministic `vi.waitFor(() => expect(...).toBe(1))`. — **Prevention:** Never rely on `queueMicrotask` ordering relative to `async` `.then()` continuations across module boundaries; await the observable state transition with `vi.waitFor`.
8. **`untrackAndClearTimer` typo (`ReferenceError`) in childless `close` fix** — Recovery: Verified helper name (`cancelTimer`) in `remote-query.ts:190` and fixed immediately. — **Prevention:** Grep/read exact local helper names before editing cleanup blocks.
9. **Multi-`tsx`-spawn `T-I3b` (`mtls`) exceeded Vitest `16_000 ms` timeout** — Recovery: Split multi-scenario subprocess `it(...)` blocks into 1–2 spawn focused tests and added `30_000 ms` timeout on the 3-mode crash loop `T-I3`. — **Prevention:** Cap subprocess-spawning Vitest `it(...)` tests at 1–2 `tsx` child spawns so parallel CI suites maintain >3× timeout headroom.
10. **Stray untracked file `24` (390 KB) left in worktree root** — Recovery: Caught by fresh-eyes verification pass and removed with `rm -f ./24`. — **Prevention:** Check `git status --short` for stray untracked files before final commit and ship.
