# Tasks — `feat-one-shot-14081-web1-freeze-admission-prerequisite`

Plan: `knowledge-base/project/plans/2026-12-22-feat-web1-freeze-admission-prerequisite-plan.md`
Issue: Ref `#14081` (NEVER auto-close `#14081`)

## Phase 1 — Discriminated Pause-Flag Reader & Quiet-Window Core

- [x] **T1.1 (RED):** Update `apps/web-platform/test/feature-flags-new-sessions-paused.test.ts` for `readNewAgentSessionsPausedDetailed()` (`authoritative`, `no-client`, `fallback`, `stale`, `error`, zero 10-minute stale hold, `isNewAgentSessionsPaused` deleted).
- [x] **T1.2 (RED):** Update `apps/web-platform/test/quiet-window.test.ts` and `apps/web-platform/test/git-data-reporter-line-parity.test.ts` for fail-closed `status: "unknown"`/throw, zero synthetic exemption (`exemptConfigured=false`), `emitOnce` emitting `unknown` at `warn` on `readCounts()` throw, and negative `REPORTER_RE` parity on invalid/NaN/negative/non-finite/non-integer counts and unknown flag reads.
- [x] **T1.3 (GREEN):** Implement `readNewAgentSessionsPausedDetailed()` in `apps/web-platform/lib/feature-flags/server.ts`, removing `isNewAgentSessionsPaused()`, `PAUSED_STALE_MAX_MS`, and `_pausedLastKnown`.
- [x] **T1.4 (GREEN):** Harden `apps/web-platform/server/quiet-window.ts` (fail-closed `newAgentSessionsRefused()`, disable/remove `QUIET_WINDOW_EXEMPT_USER_ID` bypass with length-only disabled warning, strict `validCount`, `unknown` line rendering, `emitOnce` non-skipping `warn` emit).
- [x] **T1.5 (GREEN):** Add partial `vi.mock("@/lib/feature-flags/server")` for `readNewAgentSessionsPausedDetailed` in `apps/web-platform/test/setup-node.ts` (mirroring `@/server/host-git`); add `vi.unmock("@/lib/feature-flags/server")` / explicit mocks in flag and quiet-window suites.

## Phase 2 — Entry-Route Tracking & Fail-Closed HTTP / Auto-Sync / Agent Admission

- [x] **T2.1 (RED):** Update `apps/web-platform/test/quiet-window-http.test.ts`, `apps/web-platform/test/setup-route-quiet-window.test.ts`, `apps/web-platform/test/server/auto-sync-trigger.test.ts`, `apps/web-platform/test/agent-runner-quiet-window.test.ts`, `apps/web-platform/test/cc-dispatcher-quiet-window.test.ts`, and create `apps/web-platform/test/create-route-quiet-window.test.ts` covering `warn` refusal logs, fail-closed catches, zero exemption, and `inFlightStartCount()` mid-window + background-handoff release checks.
- [x] **T2.2 (GREEN):** Harden `apps/web-platform/server/quiet-window-http.ts` (`warn` refusal log, fail-closed 503 on throw).
- [x] **T2.3 (GREEN):** Harden `apps/web-platform/server/auto-sync-trigger.ts` (`trackSessionStart()` before `refused()` + `finally` release; fail-closed catch -> `"skipped-quiet-window"` + `logger.warn` + `warnSilentFallback`; `warn` skip log).
- [x] **T2.4 (GREEN):** Harden `apps/web-platform/app/api/repo/setup/route.ts` (`trackSessionStart()` before `quietWindowRefusal`, `finally` release on early returns, `.finally(releaseStart)` handoff across background `provisionWorkspaceWithRepo` + `triggerHeadlessSync`) and `apps/web-platform/app/api/repo/create/route.ts` (`trackSessionStart()` before `quietWindowRefusal` + `finally` release).
- [x] **T2.5 (GREEN):** Promote quiet-window refusal logs to `warn` in `apps/web-platform/server/agent-runner.ts` (`startAgentSessionInner`, `sendUserMessageInner`) and `apps/web-platform/server/cc-dispatcher.ts` (`dispatchSoleurGoInner`), preserving `trackSessionStart()` + `finally` ordering.

## Phase 3 — Discriminated Lease Holder Read, Fail-Closed Session Router & WS Handler

- [x] **T3.1 (RED):** Update `apps/web-platform/test/worktree-lease-holder-read.test.ts`, `apps/web-platform/test/session-router.test.ts`, and create `apps/web-platform/test/ws-handler-freeze-admission.test.ts` covering `live`/`cold`/`db-error`/`malformed-row`, `routing-unavailable` (`lease-read-error`, `host-ip-unresolved`), `ws-handler` `catch (routeErr)` -> `WS_CLOSE_CODES.ROUTING_UNAVAILABLE`, pending first-message `trackSessionStart()` + `finally`, and `abortActiveSessionUnlessPaused` fail-closed throw + `warn` logs.
- [x] **T3.2 (GREEN):** Update `readWorktreeLeaseHolder()` in `apps/web-platform/server/worktree-write-lease.ts` to return `WorktreeLeaseHolderReadResult` (`live` | `cold` | `error`).
- [x] **T3.3 (GREEN):** Update `resolveSessionRoute()` and `SessionRouteDecision` in `apps/web-platform/server/session-router.ts` to fail closed on `error` and on `readHostPrivateIp() === null` in the peer-proxy branch.
- [x] **T3.4 (GREEN):** Harden `apps/web-platform/server/ws-handler.ts` (`catch (routeErr)` / `owner-unresolved` / `routing-unavailable` -> `WS_CLOSE_CODES.ROUTING_UNAVAILABLE` + `warn`; pending first-message `trackSessionStart()` + `finally`; fail-closed `abortActiveSessionUnlessPaused` + `warn` logs).

## Phase 4 — PII-Free Lease Census, `host_identity` Boot Join & Reporter Wiring

- [x] **T4.1 (RED):** Extend `apps/web-platform/test/host-identity.test.ts`, `apps/web-platform/test/worktree-lease-holder-read.test.ts`, `apps/web-platform/test/quiet-window.test.ts`, and `apps/web-platform/test/quiet-window-wiring.test.ts` for `readKernelBootId`, `parseNumericServerId`, extended `hostIdentityBootReport`, `readWorktreeLeaseCensus` / `formatWorktreeLeaseCensusLine` (verified `"web-1"`/`"web-2"`, `"hetzner-<id>"`, `"machine-<hex>"`, `unrecognized`, DB/malformed error, zero-PII), and `isProdHostRun()` wiring.
- [x] **T4.2 (GREEN):** Extend `apps/web-platform/server/host-identity.ts` (`readKernelBootId`, `parseNumericServerId`, `bootId`/`numericServerId` on `HostIdentityBootReport`, preserving 0-arg `hostIdentityBootReport()`).
- [x] **T4.3 (GREEN):** Implement `readWorktreeLeaseCensus()` and `formatWorktreeLeaseCensusLine()` in `apps/web-platform/server/worktree-write-lease.ts` (selecting only `host_id, heartbeat_at`).
- [x] **T4.4 (GREEN):** Wire optional `readLeaseCensus` + `readHostBootReport` emission into `startQuietWindowReporter` (`apps/web-platform/server/quiet-window.ts`) and `apps/web-platform/server/index.ts` (gated on `isProdHostRun()`).

## Phase 5 — Baseline Pin, Compliance Gate & Full Verification

- [x] **T5.1:** Update `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` `125 -> 126` with `PLACEMENT / TRUTH / NO SUBSTITUTE` provenance comment).
- [x] **T5.2:** Run `soleur:gdpr-gate` against the full diff at Phase 2 exit; confirm zero Critical findings and zero raw PII in promoted `WARN` logs and lease census.
- [x] **T5.3:** Run verification battery:
  - `cd apps/web-platform && npx next typegen && npx tsc --noEmit && npm run lint && npm run build`
  - `TEST_GROUP=webplat bash scripts/test-all.sh`
  - `bash scripts/followthroughs/git-data-replication-signal.test.sh`
  - `bash apps/web-platform/infra/git-data-cutover-access.test.sh`
  - `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`
- [ ] **T5.4:** Route PR through full `single-user incident` review panel including mandatory **CLO M6 diff re-review**, CPO sign-off, `user-impact-reviewer`, `typescript-reviewer`, and `observability-coverage-reviewer`.
