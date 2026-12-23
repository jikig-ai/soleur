---
title: "Fail-Closed Freeze Hardening: Dual-Bundle Globals, Migration 116 Tombstones, and CLO M6 PII Boundaries"
date: 2026-12-22
category: architecture-patterns
module: apps/web-platform
tags:
  - quiet-window
  - dual-bundle
  - fail-closed
  - worktree-write-lease
  - gdpr-pseudonymisation
  - web-platform
related_pr: 14565
related_issue: 14081
---

# Learning: Fail-Closed Freeze Hardening — Dual-Bundle Globals, Migration 116 Tombstones, and CLO M6 PII Boundaries

## Problem

While implementing Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref `#14081`) to make the `web-platform` quiet-window freeze, session admission, peer routing, and `worktree_write_lease` census fail-closed before immutable `web-1` host replacement, multi-seat code review and CLO M6 review surfaced three subtle cross-boundary failure modes that unit tests alone did not catch:

1. **Dual-bundle counter split (`dist/server/index.cjs` vs `.next/server/**`):** The custom Node server (`dist/server/index.cjs`) runs `startQuietWindowReporter`, `ws-handler.ts`, and `cc-dispatcher.ts`, while App Router route handlers (`app/api/repo/setup/route.ts`, `app/api/repo/create/route.ts`) are bundled into `.next/server/**` and loaded in the same Node process. Plain module-level counters (`let inFlightStarts`, `Map` registries) create separate module instances per bundle, causing `inFlightStartCount()` / `agent_sessions_live` reported by `server/index.ts` to miss in-flight HTTP route starts and active sessions.
2. **Migration 116 `'-infinity'::timestamptz` tombstones:** `release_worktree_lease` writes `heartbeat_at = '-infinity'::timestamptz` (serialized by PostgREST as `"-infinity"`). A strict ISO-8601 timestamp validator that rejects every non-ISO string misclassifies released tombstones as `malformed-row` (`status: "error"`), breaking fail-closed lease holder reads and polluting `worktree_lease_census` with false `unknown` verdicts.
3. **Structured-log PII pseudonymisation boundary (`workspaceId` / `worktreeId` vs `userId`):** `renameUserIdToHash()` in `server/observability.ts` and Vector's `pii_scrub_structured` rewrite `userId`/`user_id`, not `workspaceId` or `worktreeId` — even though solo `workspaceId === userId` and `worktreeId === userId`. Passing raw `workspaceId`, `worktreeId`, or unrecognized `host_id` strings in `reportSilentFallback` / `mirrorWithDebounce` `extra` payloads leaks raw personal identifiers into Better Stack and Sentry.

## Solution

1. **Anchor cross-bundle state on `globalThis[Symbol.for(...)]`:**
   - Stored `quiet-window` state (`Symbol.for("soleur.quietWindow.state")`), `agent-session-registry` maps (`Symbol.for("soleur.agentSessionRegistry.state")`), and `cc-dispatcher` `activeCcQueryCount` (`Symbol.for("soleur.ccDispatcher.state")`) on `globalThis`, so both `dist/server/index.cjs` and `.next/server/**` observe identical live counts within the Node process.
   - Kept `server/quiet-window.ts` free of runtime imports from `server/worktree-write-lease.ts` (`import type` only, with `formatLeaseCensusLine` injected from `server/index.ts`) so Next.js route bundles do not pull server-only lease DB code.
2. **Distinguish Migration 116 tombstones from malformed timestamps:**
   - Treated `heartbeat_at === "-infinity"` explicitly as `{ status: "cold" }` in `readWorktreeLeaseHolder` and excluded it as non-live in `readWorktreeLeaseCensus`, while rejecting `"+infinity"`, `"infinity"`, and non-ISO strings via `ISO_TIMESTAMP_PREFIX_RE`, and validating `lease_generation` as a positive safe integer.
   - Added `{ count: "exact" }` truncation detection (`reason: "truncated"`) and `abortSignal` timeouts (`5s` holder read, `10s` census) so PostgREST row caps or hung DB queries fail closed instead of silently under-counting live leases.
3. **Pseudonymise all UUID-bearing fields and classify `hostId` before telemetry emission:**
   - Swept all `reportSilentFallback` / `mirrorWithDebounce` `extra` payloads in `worktree-write-lease.ts`, `session-router.ts`, and `ws-handler.ts` to emit `workspaceIdHash` / `worktreeIdHash` / `userIdHash` (via `hashUserId`) and `classifyHostIdForLog(hostId)` (returning only verified host tokens or `"unrecognized"`).
   - Closed WS placement fail-open gaps (`workspaceBindFailed || !boundWorkspaceId` under `isGitDataStoreEnabled()`), mid-bind disconnect timer leaks (`teardownPlacement()` hoisted before `idleTimer`/`pingInterval`), and `cc-dispatcher.ts:onStaleResume` (`await runner.dispatch(...)` inside `try/finally` so `inFlightStartCount()` holds across the full retry boot window).

## Key Insight

In Next.js custom-server deployments (`dist/server/index.cjs` + `.next/server/**`), any counter or coordination state shared between App Router route handlers and long-lived server loops must be anchored on `globalThis[Symbol.for(...)]`. Similarly, when tightening fail-closed validators over Supabase tables or promoting operational logs to `WARN+`, always check historical migrations for sentinel values (like `'-infinity'::timestamptz`) and audit every UUID-shaped field (`workspaceId`, `worktreeId`, `hostId`) against the actual PII scrub allowlist rather than assuming `userId` rewriting covers aliases.

## Session Errors

1. **Partial `vi.mock("@/server/observability")` broke `test/create-route-error.test.ts` and 5 review-round suites** — Adding `trackSessionStart` / `hashUserId` / `mirrorWarnWithDebounce` imports to production modules broke tests whose partial `@/server/observability` mocks omitted those exports.
   - **Prevention:** Prefer `vi.mock("@/server/observability", async (importOriginal) => ({ ...(await importOriginal<typeof import("@/server/observability")>()), ... }))` in unit tests, and grep for partial mocks of any observability module when adding new exports.
2. **3 TypeScript errors in newly authored test files (`setup-route-quiet-window.test.ts`, `ws-handler-freeze-admission.test.ts`)** — `TS2556` spread on `unknown[]` and extraneous `activeLeader` property on `ClientSession`.
   - **Prevention:** Run `cd apps/web-platform && npx tsc --noEmit` immediately after adding or refactoring test harnesses.
3. **Turbopack whole-project tracing warning on `readFileSync(bootIdPath, "utf8")` in `server/host-identity.ts`** — Dynamic path argument in `readFileSync` triggered a Turbopack build warning.
   - **Prevention:** Annotate server-only dynamic filesystem reads like `/proc/sys/kernel/random/boot_id` with `/*turbopackIgnore: true*/` and run `npm run build` before finishing implementation.
4. **Dual-bundle state split, Migration 116 `"-infinity"` tombstone misclassification, and CLO M6 `workspaceId`/`worktreeId` raw UUIDs in `extra` payloads** — Caught during the 15-seat review panel and CLO M6 diff review.
   - **Prevention:** Check dual-bundle `globalThis[Symbol.for(...)]` anchoring for any server/route shared counter, inspect table migrations for sentinel timestamps before writing strict timestamp validators, and hash every `workspaceId`/`worktreeId` alias before emitting to Sentry/Better Stack.
5. **Round-1 fix left `getDefaultWorkspaceForUser` catch fail-open under `isGitDataStoreEnabled()`, mid-bind disconnect timer leak, `resumeByContextPath` freeze fall-through, and unawaited `runner.dispatch` in `onStaleResume`** — Caught during Round-1 targeted verification and closed in Round-2 (`46673cf423`).
   - **Prevention:** Trace every early-return and inner `catch` branch in async auth/placement handlers for fail-open fall-through and timer cleanup before committing fix rounds.
6. **Stray untracked file `24` in worktree root and concurrent local Vitest timeout noise** — An accidental file `24` appeared in the worktree root (deleted before commit), and running all 1357 Vitest files concurrently with `tsc`/`eslint`/`next build` triggered 16s timeout noise on unrelated scanner tests.
   - **Prevention:** Always check `git status --short` before committing, and avoid running heavy full-suite Vitest concurrently with `tsc`/`next build` locally.

## Tags

category: architecture-patterns
module: apps/web-platform
