# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13389-session-resume-rebuild/knowledge-base/project/plans/2026-12-08-feat-session-resume-context-rebuild-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13389-session-resume-rebuild-20261208T190250Z

### Errors
None (fixed backtick-wrapped Class cells in decision-challenges.md before work)

### Decisions
- User-tier one-shot SDKUserMessage delivery via QueryFactoryArgs.setReplayContext / DispatchArgs.replayContext -> ActiveQuery.pendingReplayContext (CTO T1)
- Shared Next-free leaf module apps/web-platform/server/messages/conversation-history.ts with bounded query, sanitization, caps, and metadata-only error result (CTO T4, Security P1-1..P1-4/P2-1, CPO C-P1/C-P2)
- Named warn+ Sentry/Better Stack telemetry via REBUILD_TELEMETRY_OPS (11 pairwise-distinct static literals, rawErr: null) and applyPrefillGuard emptyHistoryMode handoff (CTO T2, Observability P1-1/P1-2)
- tool_use_orphan safety + 30-min _toolOrphanResetPending latch + session_id=null cold-start rebuild in first Promise.all (CTO T3/T6, Security P0-1)
- Single-flight startingQueries barrier held through initial push/park, runner-internal onResumeDropped, FIFO-capped dispatchGeneration after ownership+writeScope, and persona !== "support" context_reset gate (CTO T7, Simplicity F1-F4)

### Components Invoked
- soleur:plan, soleur:gdpr-gate, soleur:plan-review, soleur:deepen-plan, soleur:spec-templates

## Operator Constraints

- constraint: Target issues 13389 and 9544; no ci-is-the-gate token written.

## Review Dedup-Before-Fixing Ledger (PANEL_SHA=dd0131e702)

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| `_toolOrphanResetPending` bypassed on `emptyHistory===true` + not latched on `applyPrefillGuard` `tool_use_orphan` + double-read + eager clear before lazy `sdkQuery` stream | `tool-orphan-latch-lifecycle` (P1) | `user-impact-reviewer`, `security-sentinel`, `pattern-recognition-specialist`, `architecture-strategist`, `git-history-analyzer`, `data-integrity-guardian`, `agent-native-reviewer`, `code-quality-analyst`, `code-simplicity-reviewer` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| `O(n^2)` ReDoS in `DELIMITER_TAG_RE` & `FAKE_SPEAKER_LINE_RE` on untruncated DB content | `history-regex-redos` (P1) | `performance-oracle`, `security-sentinel` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| Cold-start `consumeStream` launched before `startingQueries` barrier releases during `await dispatchChapterRouted` | `runner-cold-start-consume-stream-self-supersede` (P1) | `architecture-strategist`, `code-quality-analyst` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| Legacy `agent-runner` passes 244-char `HISTORY_PREAMBLE` prefix into 256-char `selectChapter` | `agent-runner-chapter-router-replay-truncation` (P1) | `agent-native-reviewer` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| `startingQueries` in-flight cancel on Stop/SIGTERM + `hasActiveQuery` warm-only semantic drift (`ws-handler.ts`, `cc-dispatcher.ts`) | `starting-queries-cancel-and-warm-semantics` (P1, coverage consult) | `coverage-consult` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| Missing behavioral tests for 5 telemetry/fallback arms, vacuous 8KB budget test, missing `log.selectArg` / `CONTEXT_RESET_NOTICE_GENERIC` / non-timeout catch / `sdkQuery` throw assertions | `test-coverage-telemetry-and-fallback-arms` (P1) | `test-design-reviewer` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| `recordDispatchGeneration` called before throwable setup steps | `dispatch-generation-before-throwable-setup` (P2) | `code-quality-analyst` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| `emptyHistory===true` rebuild missing `setReplayContext` & `!contextResetNotice` guards | `empty-history-missing-setReplayContext-and-reset-notice-guard` (P2) | `code-quality-analyst`, `agent-native-reviewer` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| `formatSingleEntry` truncates `[Attached files: ...]` and duplicates `normalizeAttachments` | `format-single-entry-attachment-truncation-and-dup` (P2) | `agent-native-reviewer`, `code-simplicity-reviewer` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| `onStaleResume` duplicates async IIFE/supersede/catch across Branch A & B | `on-stale-resume-iife-duplication` (P2) | `code-simplicity-reviewer` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| `pushUserMessage` duplicates `pushStructuredUserMessage` string branch | `push-user-message-duplication` (P2) | `code-simplicity-reviewer`, `pattern-recognition-specialist` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| `applyHistoryRebuildResult` 3x ternary ladder & duplicated `agent-runner` op literals | `rebuild-telemetry-ops-and-exhaustive-surface-map` (P2) | `pattern-recognition-specialist`, `code-simplicity-reviewer` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| Unconditional `clearCcSessionId` lost-update race + un-mirrored `.catch(() => {})` | `clear-cc-session-id-cas-and-catch-mirror` (P2) | `data-integrity-guardian`, `architecture-strategist`, `pattern-recognition-specialist` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
| Helpers inserted mid-imports in `cc-dispatcher.ts` + `conversation-history.ts` polish (`Date.parse`, `Number.isFinite`, `.abortSignal`, `deriveSafeErrorName`, `MAX_REPLAY_ATTACHMENTS_PER_MESSAGE`) + minor cleanups | `polish-and-hygiene` (P3) | `code-quality-analyst`, `architecture-strategist`, `data-integrity-guardian`, `performance-oracle`, `code-simplicity-reviewer`, `pattern-recognition-specialist`, `agent-native-reviewer` | `review: fix P1/P2/P3 findings from 11-seat panel and coverage consult` |
