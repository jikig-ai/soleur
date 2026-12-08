# Tasks: feat-one-shot-13389-session-resume-rebuild

Plan: `knowledge-base/project/plans/2026-12-08-feat-session-resume-context-rebuild-plan.md`
Issues: Ref `#13389`, Ref `#9544`

## Phase 1: Shared History-Rebuild Leaf Module

- [ ] 1.1 Move `sanitizePromptIdentifier` and add `safeSliceUtf16` in `apps/web-platform/server/prompt-injection-wrap.ts`, and re-export `sanitizePromptIdentifier` from `apps/web-platform/server/soleur-go-runner.ts`.
- [ ] 1.2 Write failing unit tests in `apps/web-platform/test/conversation-history.test.ts` covering:
  - [ ] 1.2.1 Bounded query (`ORDER BY created_at DESC, id DESC LIMIT 25`), `.is("message_kind", null)`, `.in("status", ["complete", "aborted"])`, `.in("role", ["user", "assistant"])`, conditional `.neq("id", excludeMessageId)`, deterministic same-timestamp tie-breaker (`user` before `assistant`).
  - [ ] 1.2.2 Attachment-only user rows (`content: ""` + attachments preserved, safe defaults for empty filename/content_type and non-finite `size_bytes`), `status === "aborted"` labeled `[Assistant (interrupted)]:`, `stripStopGateMarkup` on assistant rows.
  - [ ] 1.2.3 Prompt-injection sanitization: control+`\u2028\u2029` escape-only strip, linear O(n) `DELIMITER_TAG_RE` (`<prior-conversation>`, `<user-input>`, `<document>` including attributes/self-closing), `FAKE_SPEAKER_LINE_RE` (`[User]:` / `[Assistant]:` / `[Assistant (interrupted)]:`), `safeSliceUtf16` surrogate-pair safety, exact 4,000-char/msg + 32,000-char total budget, omission guidance header (`truncated: true`).
  - [ ] 1.2.4 5s timeout (`clearTimeout` cleanup, no unhandled rejection) and sanitized `LoadConversationHistoryResult` error arm (`errName`, `sqlStateFromError`, `timedOut`, `elapsedMs` — never raw PostgREST `details`/`hint`).
- [ ] 1.3 Implement Next-free, tenant-scoped `apps/web-platform/server/messages/conversation-history.ts` (`loadConversationHistory`, `formatConversationHistoryBlock`, `buildReplayPrompt`, mig 068 `#4318` AC13 metadata-only boundary comment, caller ownership JSDoc precondition) and make `conversation-history.test.ts` pass.

## Phase 2: Prefill Guard Contract & Runner Delivery Seam

- [ ] 2.1 Update `apps/web-platform/test/agent-prefill-guard.test.ts` (RED) for `emptyHistoryMode: "passthrough" | "caller-rebuild"` and `emptyHistory?: boolean`.
- [ ] 2.2 Implement `apps/web-platform/server/agent-prefill-guard.ts` changes (preserving `last.type === "assistant"` and `prefill-guard-probe-failed` unchanged) and verify `agent-prefill-guard.test.ts` passes.
- [ ] 2.3 Add failing unit tests in `apps/web-platform/test/soleur-go-runner-stale-resume.test.ts` for:
  - [ ] 2.3.1 `ActiveQuery.pendingReplayContext` one-shot consumption in `pushUserMessage` (post-`wrapUserInput`, preserving 8,192-char live-turn budget), `pushStructuredUserMessage` (leading `{ type: "text", text }` ahead of `cache_control` chapter block, `selectChapter` receives live `userMessage` only), survival across synthetic chapter-router turns and `parkedUserMessage` cost-cap holds, and clearing in `closeQuery`.
  - [ ] 2.3.2 Runner-internal `QueryFactoryArgs.onResumeDropped` seeding `state.sessionId = null`, and `setReplayContext` wired only when `!args.replayContext`.
  - [ ] 2.3.3 `startingQueries = new Map<string, Promise<void>>()` single-flight barrier included in `hasActiveQuery`, held through initial push/park on success, and released before rethrow on `queryFactory` error.
- [ ] 2.4 Implement `apps/web-platform/server/soleur-go-runner.ts` changes and verify `soleur-go-runner-stale-resume.test.ts` passes.

## Phase 3: Dispatcher Wiring, Legacy Parity & Verification

- [ ] 3.1 Update test mocks for chainable `messages` queries (`.is/.in/.neq/.order/.limit`) and `agent-prefill-guard` `vi.importActual`:
  - [ ] 3.1.1 `apps/web-platform/test/helpers/agent-runner-mocks.ts` and the 5 `agent-runner` test files (`agent-runner-leader-active-workspace-parity.test.ts`, `agent-runner-quiet-window.test.ts`, `agent-runner-repo-readiness-gate.test.ts`, `agent-runner-reprovision.test.ts`, `conversation-turn-start-status.test.ts`).
  - [ ] 3.1.2 `apps/web-platform/test/helpers/cc-dispatcher-harness.ts`, `cc-dispatcher-real-factory.test.ts`, `cc-dispatcher-held-line.test.ts` (plus stale comments), `cc-dispatcher-warm-presandbox-mkdir.test.ts`, and `credential-broker/a1-env-parity.test.ts` (plus `importActual`).
- [ ] 3.2 Write failing integration & op-contract tests in `apps/web-platform/test/cc-dispatcher-prefill-guard.test.ts` (`importActual` on `agent-prefill-guard`), `apps/web-platform/test/cc-dispatcher-stale-resume.test.ts` (including updating superseded `!isToolOrphan` assertion at line 393), and `apps/web-platform/test/cc-session-resume-cross-host.test.ts`:
  - [ ] 3.2.1 Host A (`"sess-A"`) → Host B (missing local transcript) rebuilds context from `messages` excluding `currentMessageId`, emits `prefill-guard-history-rebuilt`, emits zero `context_reset`, resets `state.sessionId` until Host B captures `"sess-B"`, and Turn 5 continues without double-prefixing.
  - [ ] 3.2.2 Empty DB and failed/timed-out DB fallbacks on both `realSdkQueryFactory` and `onStaleResume` emit exact named ops (`rawErr: null`), `CONTEXT_RESET_NOTICE_GENERIC`, and WS `context_reset` (`reason: "prefill-guard"`), and `clearCcSessionId` rejection still retries.
  - [ ] 3.2.3 `session_id = null` cold-start rebuild (both `command_center` and `support`, Turn-1 empty no-op, DB failure non-blocking).
  - [ ] 3.2.4 `onStaleResume` `isToolOrphan === true` skips DB load, latches `_toolOrphanResetPending`, emits `tool_use_orphan` + `CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN`, and blocks cold-start replay on superseding Turn 5 or retry failure until `sdkQuery` succeeds; assistant-terminated `applyPrefillGuard` remains unchanged.
  - [ ] 3.2.5 Concurrent Turn-5 race aborts Turn 4's `onStaleResume` with `stale-resume-recovery-superseded` and `0` `context_reset`; `persona === "support"` never invokes `defaultSendToClient` for `context_reset`.
  - [ ] 3.2.6 Op-contract test asserts all 11 static op messages are pairwise distinct (`#11115`), `rawErr === null` (`#8629`), and top-level `userId` only with zero message content/filenames/PostgREST details in `extra`.
- [ ] 3.3 Implement `apps/web-platform/server/cc-dispatcher.ts` (`REBUILD_TELEMETRY_OPS`, `applyHistoryRebuildResult`, parallel cold-start query in first `Promise.all` outside `mode.runRepoLifecycle`, `_toolOrphanResetPending`, FIFO-capped `dispatchGeneration` after `ownership.ok` + `assertWriteScope`, `__resetDispatcherForTests()` cleanup, synchronous `onSessionIdPersisted?.(null)` in `onStaleResume`, `.catch(() => {})`-guarded `clearCcSessionId`, `args.persona !== "support"` `context_reset` gate, `safeResumeSessionId` into `buildAgentQueryOptions`).
- [ ] 3.4 Implement `apps/web-platform/server/agent-runner.ts` migration to shared `./messages/conversation-history` with `excludeMessageId: messageId` and `reportSilentFallback(null, ...)` error mirroring, and append the 3 `mirrorWithDebounce` keys to `apps/web-platform/server/observability.ts` JSDoc registry.
- [ ] 3.5 Run verification gates: targeted Vitest suites, `tsc --noEmit` in `apps/web-platform`, `bash scripts/constraint-gates.sh` (from `apps/web-platform`), `service-role-allowlist` check, and `soleur:gdpr-gate` advisory check at Phase 2 exit.
