---
title: "Null repo_url binding bypass, pre-gate persistence, and explicit git-add omission caught by 8-seat review and ADR-267 fix round"
date: 2026-12-21
category: security-issues
tags:
  - github-app
  - binding-gate
  - sentry-pino-mirror
  - review-panel
  - wave-3b
pr: 14324
issue: 13980
---

# Null `repo_url` binding bypass, pre-gate persistence, and explicit `git add` omission

## Context

During Wave 3B PR 2 (`#14324`, `Ref #13980`), an 8-seat parallel code review panel and an ADR-267 targeted fix-commit verification round audited the fail-closed `ops` vs `customer` GitHub App split, five binding chokepoints, customer webhook ingress, rotation enrollment, and census suites.

## Root Causes & Fixes

### 1. `assertWorkspaceBound` early-return on `repoUrl === null` bypassed `agent-on-spawn-requested`
- **Problem:** `assertWorkspaceBound(metadata)` returns early when `repoUrl === null` so repo-less workspaces stay usable for interactive non-repo chat. However, `agent-on-spawn-requested.ts` (`resolve-installation`) resolves `{ repo_url, github_installation_id }` and proceeds to `client.messages.create(...)` whenever `github_installation_id !== null` — even if `repo_url === null` (e.g., after `/api/repo/install` writes `github_installation_id` before `/api/repo/setup` runs).
- **Fix:** After verifying `install !== null` in `agent-on-spawn-requested.ts`, call `if (metadata.repo_url === null) await assertCustomerInstallationBound(install);` before returning `install` and pin the ordering in `test/server/session-binding-wiring.test.ts`.
- **Takeaway:** A shared guard whose no-op branch (`repoUrl === null`) is safe for interactive chat is NOT safe for a downstream caller that consumes `github_installation_id` independently of `repo_url`.

### 2. Pre-gate DB persistence in `cc-dispatcher.ts` and warm-turn status revert ordering
- **Problem:** `dispatchSoleurGoInner` inserted `messages` and ran `persistAndDownloadAttachments` before calling `assertActiveWorkspaceBound`, and called `reportDispatchSoleurGoError` before `closeCcConversation` (leaving `hasActiveCcQuery === true` during the status-revert check so warm conversations stayed `"active"`).
- **Fix:** Moved `assertActiveWorkspaceBound` immediately after `getFreshTenantClient(userId)` (ahead of `messages.insert` and `persistAndDownloadAttachments`) and moved `closeCcConversation(conversationId, "installation-not-bound")` ahead of `reportDispatchSoleurGoError`.

### 3. `#8629` `pino-mirror` dedupe swallows in moved webhook and GitHub helpers
- **Problem:** Passing a raw `Error` instance to `reportSilentFallback(err, ...)` (`getAppSlug`, `isDraftPrCiRun`) or calling `logger.error({ err })` immediately before `Sentry.captureException(err, { tags })` (`dispatchCustomerEvent` `inngest-send` / `inngest-send-push`) causes `logger.ts:mirrorToSentry` to capture the error first under `feature: "pino-mirror"` and `@sentry/core` to drop the tagged capture.
- **Fix:** Pass plain `{ name, message }` objects to `reportSilentFallback` with no preceding `logger.error({ err })`, and assert the plain-object shape in `github-customer-route.test.ts`.

### 4. Unbounded raw-text AST scans in census suites
- **Problem:** `github-app-kind-isolation.test.ts`, `session-llm-egress-census.test.ts`, and `workspace-repo-writer-census.test.ts` unconditionally ran TypeScript AST parsing / `stripComments` across 200–600 files (and re-parsed on mutation controls), pushing tests near Vitest's 16s timeout under parallel CPU load.
- **Fix:** Pre-check raw file text against the exact candidate token regex before invoking `stripComments` / `ts.createSourceFile` (comment stripping only blanks characters and cannot create matches) and cache parsed `SourceFile`s per `(file, code)`. Cut combined runtime from ~16s to ~2s while widening censuses to Guard 1 Row 4 mint paths, shorthand `{ cwd }`, `app/`/`lib/` roots, and `.upsert()`/`.insert()`.

## Session Errors

1. **Forwarded plan-phase errors (from `session-state.md`):** D1 live bind-route identity gap (resolved via prerequisite hotfix PR + private advisory), plan-time `.pen` wireframe location under `specs/` (moved in Work Phase 0), undocumented GitHub suspended-installation lookup semantics (fail-closed under both readings), and Context7 quota error (fetched docs directly).
   **Prevention:** Re-verify prerequisite hotfixes and artifact destinations during Work Phase 0 before writing implementation code.
2. **Vitest 16s timeouts on `github-app-kind-isolation.test.ts` and `email-triage-tools.test.ts` during 112-file parallel run:** Un-memoized full-tree `stripComments` calls pushed `github-app-kind-isolation.test.ts` near the 16s limit under parallel load.
   **Prevention:** Pre-filter raw source text for candidate tokens and memoize `stripComments` / AST parses per `(file, code)` in every repo-wide census test.
3. **Transient `NOT_FOUND (HTTP 404)` transport error on `Observability Coverage Reviewer` subagent:** One of eight parallel seats failed mid-execution on a transient transport 404.
   **Prevention:** Inspect `manage_subagents list` and apply 1x bounded respawn for the failed seat (ADR-332) without restarting healthy siblings.
4. **Initial `tsc` / Vitest mismatches after 8-seat review fix batch:** Imported `INSTALLATION_NOT_BOUND_SESSION_MESSAGE` from `workspace-binding-gate.ts` instead of `installation-errors.ts`, passed 2 args (then omitted `allowlist`) to `mintScopedInstallationToken`, and forgot to add `isAllowedCustomerAccountId` to 3 non-`importOriginal` `vi.mock("@/server/github/customer-bindings")` blocks.
   **Prevention:** When adding a new export to a mocked module, `git grep 'vi\.mock("<module>"'` and update every non-`importOriginal` mock in the same edit turn; read function signatures before writing new call sites.
5. **Unstaged `agent-on-spawn-requested.ts` omitted from explicit `git add` list in `6366f9576f` (caught by ADR-267 fix-round verifier):** Hand-enumerating 40 paths in `git add` skipped one modified file while committing its paired test (`session-binding-wiring.test.ts`).
   **Prevention:** Immediately after every explicit-path `git commit`, assert `git status --short` is empty (or accounts for every remaining path) before `git push`.
6. **Shell `edit_file` target mismatch on `ci-webplat-mutations-skip.test.sh`:** Attempted to edit lines already matching an older mental quote of the file.
   **Prevention:** Verify exact lines with `read_file` right before editing any file whose contents were inspected earlier via `git diff`.
