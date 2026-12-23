# Research Insights — `feat-one-shot-14081-web1-freeze-admission-prerequisite`

Date: 2026-12-22
Branch: `feat-one-shot-14081-web1-freeze-admission-prerequisite`
Issue: Ref `#14081` (parent planning PR `#14414`, draft branch PR `#14565`)

## Premise Validation

- `#14081` is `OPEN` with zero closing PRs; draft PR `#14414` (`WIP: plan immutable web-1 replacement prerequisite (Ref #14081)`) is `OPEN` and carries the 2026-12-22 operator authorization to build the non-destructive prerequisite vehicles first while keeping live cloud/production mutations on HOLD.
- `collision-precheck.sh 14081` returned exit 10 naming open PRs `#14408` (later listener/records vehicle, semantic-rebase HOLD), `#14414` (Vehicle #2 planning draft), `#14397` (separate jump-holder vehicle touching `tunnel.tf`), and `#14565` (this branch's own empty draft PR). No open PR collides with Vehicle #3's application TypeScript files.
- Stack detection: `soleur:typescript-node` + `soleur:nextjs-react` (`stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present`, `next ~16.4.6`, `react ^19.1.0`; Mastra `stack=none`).
- C4 parity check: read `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` and ran `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13 passed). Zero new external actors, external systems, containers, data stores, or access relationships.

## Key Codebase Findings

1. **Global unit-test Flagsmith scrub (`apps/web-platform/test/setup-node.ts`):**
   - Deletes `FLAGSMITH_ENVIRONMENT_KEY`, `FLAG_NEW_SESSIONS_PAUSED`, and `QUIET_WINDOW_EXEMPT_USER_ID` globally for all node unit suites (`89` test files invoke `dispatchSoleurGo`, `startAgentSession`, `sendUserMessage`, or `/api/repo/{setup,create}`).
   - Precedent in the same file: `vi.mock("@/server/host-git", async (importOriginal) => ({ ...(await importOriginal()), agentGitConfigReadable: () => true, xdgGitResidualPresent: () => false }))`. Mirroring this for `readNewAgentSessionsPausedDetailed` lets runtime code remain 100% pure fail-closed with zero `NODE_ENV` bypass while dedicated quiet-window/flag suites use `vi.unmock` / `vi.importActual` or suite-local `vi.mock`.
2. **Complete `isNewAgentSessionsPaused` / `QUIET_WINDOW_EXEMPT_USER_ID` / `formatLiveSessionsLine` consumer census:**
   - Only 1 production caller of `isNewAgentSessionsPaused()` exists (`apps/web-platform/server/quiet-window.ts`), making complete deletion clean.
   - 6 non-app scripts/workflows/infra tests pin the exact `formatLiveSessionsLine` regex (`REPORTER_RE='agent_sessions_live=[0-9]+ cc_queries=[0-9]+ legacy_sessions=[0-9]+ starting=[0-9]+ new_sessions_paused=[01] refused_since_last=[0-9]+'`):
     - `scripts/followthroughs/git-data-replication-signal.sh` + `.test.sh`
     - `.github/workflows/git-data-cutover.yml`
     - `apps/web-platform/infra/git-data-cutover-access.test.sh`
     - `scripts/jump-flip-preflight.sh` + `scripts/lint-betterstack-emitter-read.sh`
   - Keeping `REPORTER_RE` unchanged while emitting literal `unknown` tokens for invalid/thrown counts or `status: "unknown"` flag reads causes `git-data-replication-signal.sh` to classify degraded hosts as `READ_UNCLEAN` (exit 2) automatically.
3. **All 7 quiet-window `info`-level refusal/skip log sites (dropped by Vector `app_container_warn_filter` `level >= 40`):**
   - `apps/web-platform/server/quiet-window-http.ts:quietWindowRefusal` (`mockLogInfo` asserted in `test/quiet-window-http.test.ts`)
   - `apps/web-platform/server/auto-sync-trigger.ts:triggerHeadlessSync`
   - `apps/web-platform/server/ws-handler.ts:abortActiveSessionUnlessPaused` and `handleMessage` (`case "chat"`, pending first-message)
   - `apps/web-platform/server/agent-runner.ts:startAgentSessionInner` and `sendUserMessageInner`
   - `apps/web-platform/server/cc-dispatcher.ts:dispatchSoleurGoInner` (`mockLogInfo` asserted in `test/cc-dispatcher-quiet-window.test.ts`)
4. **Wiring & baseline pins to preserve or update atomically:**
   - `apps/web-platform/test/quiet-window-wiring.test.ts`: pins exact per-file `newAgentSessionsRefused(` counts, argument shapes, reporter payload keys, and zero raw `userId`/`conversationId` across all 5 files (`seen >= 7`).
   - `apps/web-platform/test/host-identity-boot-wiring.test.ts`: pins exact zero-arg `const boot = hostIdentityBootReport()` and `if (boot.reportFallback)` Sentry block in `server/index.ts`.
   - `apps/web-platform/test/repo-wide-suites.ts` + `repo-wide-containment.test.ts`: `git-data-reporter-line-parity.test.ts` is already registered; any new test reading outside `apps/web-platform/` must be registered.
   - `plugins/soleur/test/preflight-discoverability-test.test.ts`: `BASELINE_DECLARED_PROBES = 125` must move to `126` in the implementation PR because this plan declares a credentialed Better Stack `discoverability_test`.
5. **Attack-surface audit of secondary workspace/session routes:**
   - `POST /api/support` routes through `dispatchSoleurGo` (gated downstream, no `/workspaces` write).
   - `workspace-reconcile-on-push.ts`, `POST /api/workspace`, `(auth)/callback`, `POST /api/kb/{sync,upload}`, and `cron-*` Inngest functions are outside quiet-window's new-agent-session scope and are independently covered by PR #14414's Q1/Q2/B1 zero-unflushed & writer-drain gates.
6. **Open code-review overlap (Phase 1.7.5):**
   - `#3374`, `#2191` (`ws-handler.ts`), `#3242` (`agent-runner.ts`, `cc-dispatcher.ts`), `#3243` (`cc-dispatcher.ts`) — all unrelated backlog items, explicitly acknowledged in the plan.
7. **GDPR & CLO M6 compliance:**
   - `app/api/repo/{setup,create}/route.ts` match the canonical `gdpr-gate` regex. Zero new schema/PII/processors; `worktree_write_lease` Art. 17 DSAR exclusion preserved by selecting only `host_id, heartbeat_at` and emitting counts + closed enums only; promoted `WARN` logs use `hashUserId`/`hashUserIdValue` only. Mandatory CLO M6 diff re-review required before merge.

## Institutional Learnings Consulted

- `knowledge-base/project/learnings/2026-10-30-the-plan-said-the-audit-line-reaches-better-stack-and-the-shipper-drops-info.md`
- `knowledge-base/project/learnings/2026-10-31-a-log-level-that-never-ships-and-a-guard-keyed-on-the-narrower-predicate.md`
- `knowledge-base/project/learnings/best-practices/2026-12-08-in-flight-startup-barrier-and-tool-orphan-latch-lifecycle.md`
- `knowledge-base/project/learnings/integration-issues/2026-06-02-docker-journald-driver-maps-stdout-to-priority-6-filter-by-pino-level.md`
