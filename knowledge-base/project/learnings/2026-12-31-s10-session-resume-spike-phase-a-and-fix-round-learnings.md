---
title: "Stage-0 Spike S10 Phase-A Live Harness, Crash-Tail Prefill Guard, and Review Fix-Round Traps"
date: 2026-12-31
category: integration-issues
tags:
  - s10-session-resume
  - adr-355
  - claude-agent-sdk
  - runsc
  - node-http
  - vitest
  - security-p0-1
module: apps/web-platform/test/s10-session-resume-spike
---

# Learning: Stage-0 Spike S10 Phase-A Live Harness, Crash-Tail Prefill Guard, and Review Fix-Round Traps

## Problem

While building and reviewing Stage-0 Spike S10 (`#9865`, `ADR-355`) to empirically test real `@anthropic-ai/claude-agent-sdk` `0.3.354` `SessionStore`, native `claude` ELF binaries (`2.1.354` and `2.1.358`), and dm-crypt `ext4` `CLAUDE_CONFIG_DIR` inside pinned rootless `runsc`, six subtle runtime, security, and review-fix traps surfaced:

1. **Claude CLI auto-allowed `Read` and read-only `Bash("echo ...")`, leaving Scenario 4 `SIGKILL` at `0/5` parked callbacks:** When testing mid-turn `SIGKILL` while parked inside `canUseTool`, using `Read` or `Bash("echo ...")` caused the native `claude` binary to execute the tool without ever invoking `canUseTool` (`sigkill=0/5`).
2. **Fail-open `checkUpperTight` masked outright `S10-3` breaches on `requires_cpx32_verification`:** Checking `if (ok && measured > ceiling * 0.8)` only flagged passing metrics within `20%` of the ceiling — an outright breach (`ok === false`) emitted `requires_cpx32_verification: false` instead of fail-closed `true`.
3. **Node 16+ `req.on("close")` prematurely destroyed upstream bridge requests:** In `startLoopbackModelBridge`, wiring `req.on("close", () => upReq.destroy())` fired immediately after `req.on("end")` due to Node 16+ `IncomingMessage` `autoDestroy: true`, aborting in-flight upstream UDS SSE requests before response bytes arrived.
4. **`git diff origin/main` in `run-s10-live.ts` blamed unrelated upstream `origin/main` commits:** Running `git diff --name-only origin/main` compared the working tree against `origin/main` tip rather than the branch merge-base, causing `S10-7` quarantine classification to report false violations whenever `origin/main` advanced.
5. **Node `EventTarget` (`AbortSignal`) listener exceptions bypass synchronous `try/catch`:** Throwing inside an `AbortSignal` listener emits an asynchronous `uncaughtException` in Vitest rather than throwing synchronously from `controller.abort()`.
6. **Unmemoized `diskReader` in `boundary-guard.test.ts` caused 5x slowdown (`9.09 s` -> `1.79 s`), and real sibling spike paths in mutation strings tripped sibling boundary guards:** Mutation fixtures containing literal `../s9-warm-pool-luks-spike/runsc-pin` triggered `s9-warm-pool-luks-spike/boundary-guard.test.ts` Scan 1.

## Solution

1. **Deterministic parked-`canUseTool` `SIGKILL` trigger:** In `session-resume-bench.ts`, drive Scenario 4 with a mutating `Bash("touch /workspace/s10-park.flag")` tool call plus `settingsDelivery: "initialize"` and an explicit `S10_SESSION_ID:` marker. This consistently parks inside `canUseTool` after the complete `stop_reason: "tool_use"` SSE frame (`sigkill=5/5`, `cancelled=15/15`, `p95=0.14 ms`).
2. **Fail-closed `checkUpperTight` across both `p95Ms` and `maxMs`:** Evaluate `if (measured > ceiling * 0.8)` regardless of `ok`, and check both `p95Ms` and `maxMs` ceilings so both tight passes and outright breaches set `requires_cpx32_verification: true`.
3. **Use `res.on("close")` with `!res.writableEnded` guard in Node HTTP proxies:** Replace `req.on("close")` with `res.on("close", () => { if (!res.writableEnded) upReq.destroy(); })` plus safe `upReq.on("error")` handling and `connection: "close"` on non-streaming mock responses.
4. **Resolve `git merge-base origin/main HEAD` before diffing:** Compute `mergeBase` via `git merge-base origin/main HEAD` and run `git diff --name-only --no-renames <mergeBase>` so upstream `origin/main` commits never pollute branch quarantine checks.
5. **Clean `_toolOrphanResetPending` reset and `ADR-309` terminal-state ordering:** Check `_toolOrphanResetPending` ahead of `mirror_error` and `!sessionId` and drop `--resume` cleanly (`replayedPrompt: null`); check terminal states (`consumed` / `rejected` / `expired`) before TTL expiration in `ApprovalGateLifecycleManager`.
6. **Memoize `diskReader` and use synthetic sibling paths in mutation fixtures:** Wrap `diskReader` in a `Map`-backed `memoizedDiskReader` (cutting `boundary-guard.test.ts` from `9.09 s` to `1.79 s`) and use synthetic `../other-spike/runsc-pin` with `overlay` instead of naming real sibling spike directories.

## Key Insight

- **Node 16+ `IncomingMessage` `'close'` is NOT client disconnect:** `req.on("close")` fires as soon as the request body finishes reading (`autoDestroy: true`). Always listen on `res.on("close")` guarded by `!res.writableEnded` to detect aborted client connections in HTTP bridges/proxies.
- **Branch-scoped diff probes must anchor on `merge-base`, never `origin/main` tip:** Diffing against `origin/main` without `merge-base` turns every upstream merge on `main` into a false-positive violation in local quarantine scripts.
- **Tight-margin parity gates must be fail-closed on breaches too:** A helper guarded by `if (ok && ...)` silently flips a breached ceiling into "no parity verification needed."

## Session Errors

1. **`pr-overlap-preflight.sh --mode start` exited 2 twice at kickoff** — Recovery: Re-probed after kickoff (`exit=13 prs=15062`, shared `ADR-355`, zero textual conflict). — **Prevention:** Treat exit 2 on `pr-overlap-preflight.sh` as transient GitHub query noise and re-probe once before deciding overlap state.
2. **`worktree-manager.sh` root `npm install` timed out at 300s under high host load** — Recovery: Verified `apps/web-platform/node_modules` installed cleanly and proceeded without root reinstall. — **Prevention:** Check whether `apps/web-platform/node_modules` is already populated before waiting on or retrying root `npm install` on contended hosts.
3. **`eslint-config.test.ts` timed out at 300s and `tsc` OOM'd (exit 137) under `loadavg 103.8`** — Recovery: Ran `NODE_OPTIONS="--max-old-space-size=4096" ./node_modules/.bin/tsc --noEmit --incremental false` and re-ran ESLint cleanly (`0` errors). — **Prevention:** Pass `NODE_OPTIONS="--max-old-space-size=4096"` and `--incremental false` when invoking `tsc --noEmit` on loaded shared hosts.
4. **Live runs `v1`/`v2` recorded `sigkill=0/5` because Claude CLI auto-allowed `Read` and `Bash("echo ...")`** — Recovery: Switched Scenario 4 to mutating `Bash("touch /workspace/s10-park.flag")` with `settingsDelivery: "initialize"`, achieving `sigkill=5/5` and `cancelled=15/15` in `v3`. — **Prevention:** Any live SDK test asserting a parked `canUseTool` callback must request a state-mutating tool call (never read-only `Read` or `Bash("echo ...")`) and explicitly pass `settingsDelivery: "initialize"`.
5. **`s9-warm-pool-luks-spike/boundary-guard.test.ts` failed Scan 1 on `s10/boundary-guard.test.ts` Mutation Row 2** — Recovery: Replaced literal `../s9-warm-pool-luks-spike/runsc-pin` with synthetic `../other-spike/runsc-pin` via `overlay`. — **Prevention:** Never reference real sibling spike directory names inside test mutation strings; use synthetic `../other-spike/...` paths so sibling `boundary-guard.test.ts` suites stay green.
6. **`tsc` failed with `TS2349` on `releaseQuiesce?.()` in `resume-contract.test.ts`** — Recovery: Wrapped the mutable callback in a `{ release: () => void }` holder object so TypeScript narrowing preserves callability. — **Prevention:** Store reassigned async barrier resolvers in a typed holder object rather than a reassigned nullable local variable.
7. **CTO Ruling `T6` identified fail-open `checkUpperTight` (`if (ok && ...)`) emitting `requires_cpx32_verification: false` on outright `S10-3` breaches** — Recovery: Removed the `ok &&` guard, covered both `p95Ms` and `maxMs`, and added unit regression tests in `s10-evaluator.test.ts`. — **Prevention:** Always evaluate hardware-parity / tight-margin flags unconditionally on `measured > ceiling * 0.8` (covering both tight passes and breaches) and assert the breach arm in unit tests.
8. **`c4-count-parity.test.sh` failed when invoked from `$CLAUDE_PLUGIN_ROOT/test/`** — Recovery: Invoked the worktree-relative `plugins/soleur/test/c4-count-parity.test.sh` (`13/13 PASS`). — **Prevention:** Run repo-root-dependent test suites via `$(git rev-parse --show-toplevel)/plugins/soleur/test/...` rather than the cached plugin snapshot directory.
9. **Runtime server restart at `11:54:37Z` interrupted background `task-159`** — Recovery: Resumed cleanly after checking git state and re-running the interrupted verification command. — **Prevention:** Keep background verification commands idempotent so a server restart can be recovered with a single clean re-run.
10. **`seat-liveness.sh` failed twice (unset `CLAUDE_PLUGIN_ROOT` and `--stop-class completed` passed to `decide` instead of `sweep`)** — Recovery: Exported `CLAUDE_PLUGIN_ROOT` explicitly in each shell call and passed `--stop-class completed` to `sweep` prior to `decide`. — **Prevention:** Export `CLAUDE_PLUGIN_ROOT=/home/jean/.gemini/config/plugins/soleur` at the top of every Bash call and pass `--stop-class` only to `seat-liveness.sh sweep`.
11. **`resume-contract.test.ts` emitted a Vitest `Uncaught Exception` from a synthetic throwing `AbortSignal` listener** — Recovery: Removed the throwing `EventTarget` listener fixture (Node `EventTarget` dispatches listener errors asynchronously as `uncaughtException`) -> `63/63` green. — **Prevention:** Do not test synchronous `AbortController.abort()` resilience by throwing inside a native `AbortSignal` listener; model throwing cleanup callbacks directly instead.
12. **Invoked nonexistent paths `tests/scripts/fixture-env-adoption.test.sh` and `./apps/web-platform/node_modules/.bin/markdownlint-cli2` (exit 127)** — Recovery: Used `plugins/soleur/test/fixture-env-adoption.test.sh` and hook/standard linters. — **Prevention:** Verify script paths with `ls` or `git ls-files` before chaining them in a multi-command shell invocation.
13. **Fix Round 1 (`19df9acc1b`) introduced 2 P1s (`req.on("close")` premature abort in `startLoopbackModelBridge`, `git diff origin/main` upstream blame in `run-s10-live.ts`) and 1 P2 (unawaited `void forceKillAndDeleteContainerAsync` teardown race)** — Recovery: Caught by Fix-Round-1 review seats, fixed in Round 2 (`774fe4c016`), and verified clean by 11/11 Round-2 seats plus Fresh-Eyes Verification Pass. — **Prevention:** In Node 16+ HTTP bridges always listen on `res.on("close")` with `!res.writableEnded`, always anchor branch diff probes on `git merge-base origin/main HEAD`, and always memoize and `await` container teardown promises in `finally` blocks.
14. **Stray untracked file `24` left in worktree root** — Recovery: Identified by Fresh-Eyes Verifier and removed via `rm -f 24`. — **Prevention:** Always check `git status --short` before final commit and review verification to catch stray redirection artifacts.
15. **Background `task-402` (`gate-or-skip.sh`) blocked >4 min on host-wide `tc_acquire` lock held by unrelated worktrees** — Recovery: Cancelled stale `task-402` before committing final review trailer and compound docs so the ready-time ratchet lane runs once on the final pushed tree. — **Prevention:** Do not launch local test-battery runs before final trailer/compound/main-sync commits; run the local gate once on the final tree per `soleur:ship` Phase 4.

## Tags
category: integration-issues
module: apps/web-platform/test/s10-session-resume-spike
