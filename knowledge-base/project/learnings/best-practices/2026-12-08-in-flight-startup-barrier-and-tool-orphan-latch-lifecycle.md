---
module: apps/web-platform/server
date: 2026-12-08
problem_type: best_practice
component: runtime_architecture
symptoms:
  - "widening hasActiveQuery(id) to include an in-flight startingQueries barrier caused warm-only callers (KB document skip, quiet-window admission, warm reprovision) to misclassify an unconstructed cold start as warm, and caused onStaleResume to self-supersede during async chapter routing"
  - "cancelling an in-flight cold start after queryFactory returned without calling deps.onCloseQuery leaked worktree write-lease heartbeats, egress forwarders, and per-conversation registries"
  - "checking a safety latch (_toolOrphanResetPending) only on the session_id === null branch allowed a stale-sessionId tab to enter the emptyHistory DB-rebuild branch and bypass the authorization-audit-trail floor"
  - "adjacent whitespace quantifiers around an optional slash (/\\s*\\/?\\s*/) and multiline /^(\\s*)/ caused O(n^2) V8 ReDoS backtracking on untrusted historical message bodies"
root_cause: lifecycle_boundary_omission
resolution_type: code_fix
severity: high
tags: [session-resume, starting-queries, tool-use-orphan, redos, cc-dispatcher, soleur-go-runner]
synced_to: [web-platform]
---

# Learning: In-flight startup barriers, safety-latch ordering, and linear history regexes

## Problem

While implementing cross-host / cold-start conversation context rebuild from Supabase `public.messages` for PR #13755 (Ref #13389, Ref #9544), multi-agent review and the `single-user incident` coverage consult uncovered four recurring runtime defect classes:

1. **In-flight startup barrier (`startingQueries`) lifecycle & caller parity:**
   - Widening `hasActiveQuery(id)` to `activeQueries.has(id) || startingQueries.has(id)` protected live-loop liveness probes, but silently broke warm-only callers (`ws-handler` KB document skip, quiet-window `newAgentSessionsRefused`, warm `reprovisionWorkspaceOnDispatch`) when a concurrent Turn 2 arrived mid-cold-start.
   - Launching `void consumeStream(...)` before releasing `startingQueries` caused a fast stale-resume failure during `await dispatchChapterRouted(...)` to observe its own barrier via `hasActiveCcQuery(id)` and self-supersede into a stranded `active` conversation.
   - Adding mid-startup cancellation (`startEntry.cancelled`) on Stop / WS disconnect / SIGTERM without invoking `deps.onCloseQuery(...)` leaked every resource registered inside `realSdkQueryFactory` (worktree write-lease heartbeat, open-web-egress forwarder + token file, and per-conversation maps).
2. **Safety-latch ordering and clear timing (`_toolOrphanResetPending`):**
   - Checking `hasToolOrphanPending` only on `!args.resumeSessionId` allowed a second tab or reconnecting client carrying a still-uncleared `resumeSessionId` to enter the `emptyHistory === true` DB-rebuild path and replay pre-orphan messages without `CONTEXT_RESET_NOTICE_TOOL_USE_ORPHAN`.
   - Clearing `_toolOrphanResetPending` right before `sdkQuery(...)` returned a lazy `AsyncGenerator` cleared the latch even when the reset turn later failed mid-stream or on CLI auth failure before capturing a new `session_id`.
3. **Regex backtracking on untrusted DB text (`CWE-1333`):**
   - `/<(\s*\/?\s*(?:prior-conversation|user-input|document))(?=[\s/>]|$)/gi` (`\s*\/?\s*`) and `/^(\s*)\[(User|Assistant...)\]:/gmi` (`\s*` crossing `\n` under `/m`) both backtracked quadratically (`O(n^2)`) in V8.
   - Pre-slicing input before regexes masked the quadratic behavior in a naive single-message ReDoS test until the test ran a full 20-message × 4 KB batch.
4. **Separate replay prefix vs. chapter-router question (`agent-runner.ts`):**
   - Passing a 244-character `<prior-conversation>` preamble inside `userMessage` into `selectChapter({ question })` (which sanitizes and caps at 256 UTF-16 code units) truncated 100% of the user's actual question on legacy chapter-routed turns.

## Solution

1. **Separate warm-only vs. liveness queries and mirror `closeQuery` on startup cancel:**
   - Keep `hasActiveQuery(id)` for liveness probes (`activeQueries.has(id) || startingQueries.has(id)`), expose `hasWarmQuery(id)` (`activeQueries.has(id)` only) / `hasWarmCcQuery(id)` for warm-only admission and skip gates, release `startingQueries` before launching `consumeStream`, and invoke `deps.onCloseQuery({ conversationId, userId, reason: startEntry.cancelReason })` inside `if (startEntry.cancelled)`.
2. **Evaluate safety latches first and clear only on real turn completion:**
   - Evaluate `hasToolOrphanPending` *before* `applyPrefillGuard` and `emptyHistory === true`, arm the latch on both `onStaleResume` Branch A and `applyPrefillGuard` `reason === "tool_use_orphan"`, and clear it only in `onSessionIdCaptured` and non-auth-failure `onTextTurnEnd` (`!turn?.authFailure`).
3. **Keep sanitization regexes strictly linear and test at full batch budget:**
   - Use `/<(\s*(?:\/\s*)?(?:prior-conversation|user-input|document))(?=[\s/>]|$)/gi` and `/^([^\S\r\n]*)\[(User|Assistant(?:[^\S\r\n]*\(interrupted\))?)\]:/gmi`, bound pre-regex text to `MAX_REPLAY_MESSAGE_CHARS + 64`, and assert linear runtime (`< 50ms`) across a full 20-message × 4 KB adversarial batch.
4. **Thread `replayPrefix` separately from `userMessage`:**
   - Pass `replayPrefix?: string` to `startAgentSessionInner` and prepend it only *after* `selectChapter` runs on the clean live question.

## Session Errors

1. **`technical-ruling-gate.sh --branch` failed (exit 1)** because `decision-challenges.md` wrapped `technical`/`taste` in backticks and omitted the `Ruled by CTO agent, 2026-12-08:` prefix on one row.
   **Prevention:** Run `technical-ruling-gate.sh --branch` immediately after writing `decision-challenges.md` and keep Class cells bare tokens (`technical` / `taste`).
2. **Non-unique `edit_file` target `"  try {"`** replaced 32 sites in `cc-dispatcher.ts` before immediate revert.
   **Prevention:** Include at least 3 unique surrounding anchor lines in `Target` whenever editing large server files (`>1,000` LOC).
3. **`test/cc-dispatcher-real-factory.test.ts` structural pin failed** when refactoring `return tapAgentAuthFailure(sdkQuery({` into an intermediate variable.
   **Prevention:** Grep `test/` for the exact call shape before refactoring `realSdkQueryFactory`'s return statement.
4. **Swapped `mirrorWithDebounce` argument order** `(userId, key, null, ctx)` instead of `(null, ctx, userId, key)` in `cc-dispatcher.ts` and mirrored in an aliased test spy (`mirrorWithDebounce: mockReportSilentFallback`).
   **Prevention:** Never alias `mirrorWithDebounce` to `mockReportSilentFallback` in new tests; use a dedicated spy and run `tsc --noEmit` early on touched server modules.
5. **Local `semgrep-core` exited with SIGSEGV (`-11`)** during `review-scan-gate.sh`.
   **Prevention:** Record the `refuse` receipt honestly, manually audit all custom rules in `semgrep-custom-rules.yaml` during `security-sentinel` review, and verify CI SAST/CodeQL passes before merge.
6. **Fix Round 1 omitted `deps.onCloseQuery` on cancelled `startingQueries`**, caught by the fresh-eyes verification pass.
   **Prevention:** Whenever adding a new early-exit path after an async factory that registers leases/forwarders/maps, verify the exact cleanup hook (`onCloseQuery`) fires on that path and pin it with a unit test.
