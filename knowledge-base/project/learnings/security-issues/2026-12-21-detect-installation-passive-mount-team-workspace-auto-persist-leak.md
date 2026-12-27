---
title: "Passive mount auto-persist on shared workspaces leaks personal repos and raw workspaceId breaks solo pseudonymization"
date: 2026-12-21
category: security-issues
module: apps/web-platform/app/api/repo
issue: 14515
pr: 14516
tags:
  - multi-workspace
  - tenant-isolation
  - github-app
  - pseudonymization
  - adr-044
  - adr-029
---

# Learning: Passive mount auto-persist on shared workspaces leaks personal repos and raw workspaceId breaks solo pseudonymization

## Problem

While fixing `#14515` (`POST /api/repo/detect-installation` reading the solo workspace's `github_installation_id` instead of the caller's active workspace, plus upgrading sibling `GET /api/repo/status` from unprobed `resolveCurrentWorkspaceId` to membership-verified `resolveActiveWorkspace`), post-implementation review and the `single-user incident` Coverage Consult surfaced two subtle multi-workspace security/privacy invariants:

1. **Passive-mount personal-install disclosure to shared team members:** `apps/web-platform/app/(auth)/connect-repo/page.tsx` invokes `POST /api/repo/detect-installation` automatically on page mount before the owner clicks any CTA or selects a repository. If `detect-installation` persists the owner's login-matched `personalInstallationId` onto a disconnected non-solo shared workspace (`activeWorkspaceId !== userId`), then `resolveReachableInstallationIdsDetailed` (`apps/web-platform/server/reachable-installations.ts`) — which unions `workspaces.github_installation_id` across every workspace in `workspace_members` — immediately exposes the owner's private personal repository list to every non-owner member of that team workspace via `GET /api/repo/repos`. In addition, running `customerBindingErrorCode(personalInstallationId)` before `resolveReachableInstallationIds` caused false `installation_not_bound` refusals on disconnected team workspaces whenever the owner's personal install was unbound while their org install was bound.
2. **Solo `workspaceId === userId` pseudonymization oracle (ADR-029 / ADR-038 N2):** Passing raw `workspaceId: activeWorkspaceId` in `reportSilentFallback` `extra` (or `logger.info`) alongside `userId` emits `userIdHash: "<HMAC>"` and `workspaceId: "<raw solo userId>"` in the same Sentry event and Vector-shipped log, because `renameUserIdToHash` and `sentry-scrub.ts` only rewrite `userId`/`user_id`/`founderId`. For every solo user (`workspaces.id === users.id`), that ships the exact pre-image of `userIdHash` to third-party observability sinks.

## Solution

1. **Read active workspace, persist auto-detect strictly to solo (CTO amended T1 Option A):**
   - `POST /api/repo/detect-installation` resolves `activeWorkspaceId` via membership-verified `resolveActiveWorkspace(userId, supabase)` (HTTP 503 on `db-error`), enforces upfront `supabase.rpc("is_workspace_owner", { p_workspace_id: activeWorkspaceId, p_user_id: userId })` on the cookie-scoped `authenticated` client (HTTP 500 via single `reportSilentFallback` on error, HTTP 403 when `data !== true`), and reads `resolveInstallationIdForWorkspace(activeWorkspaceId, serviceClient)`.
   - The `findInstallationForLogin` / `decideInstallationWriteForWorkspace` / `writeRepoColsToWorkspace` auto-persist block is strictly gated on `activeWorkspaceId === userId`. On disconnected non-solo workspaces (`activeWorkspaceId !== userId`), `detect-installation` performs zero writes and sets `bound = false` while still returning all bound reachable repositories via `resolveReachableInstallationIds` + `filterBoundInstallationIds` (so Connect Existing renders `Select a Project` and `POST /api/repo/setup` writes the chosen repo's owning installation).
   - `apps/web-platform/app/(auth)/connect-repo/page.tsx` (`handleCreateSubmit`) guards its `/api/repo/create` retry with `if (detectData.installed && detectData.bound !== false)` so Start Fresh on a disconnected non-solo workspace routes to `github_redirect` (`POST /api/repo/install`) for explicit account/org selection instead of retrying into `CREATE_FAILED`.
2. **Always emit `workspaceIdHash: hashUserId(activeWorkspaceId)` in observability payloads:**
   - Imported `hashUserId` from `@/server/observability` (matching `apps/web-platform/app/api/repo/disconnect/route.ts`) and replaced raw `workspaceId` with `workspaceIdHash: hashUserId(activeWorkspaceId)` in both `reportSilentFallback` `extra` and the auto-detect `logger.info` payload, pinned by unit assertions that `extra` carries `workspaceIdHash` and omits `workspaceId`.
3. **Sibling `GET /api/repo/status` parity (CTO T2):**
   - Upgraded `apps/web-platform/app/api/repo/status/route.ts` from `resolveCurrentWorkspaceId` to membership-verified `resolveActiveWorkspace(userId, serviceClient)` (HTTP 503 on `db-error`) and threaded `activeWorkspaceId` as the 3rd arg (`preResolvedActiveWorkspaceId`) into `resolveActiveWorkspacePath`.

## Key Insight

- **Separate read-scoping from passive write-scoping on multi-tenant endpoints:** Fixing a solo-vs-active read bug on a route invoked passively on page mount does not automatically justify persisting user-scoped credentials onto a shared workspace; check every downstream fan-out consumer (`resolveReachableInstallationIds` over `workspace_members`) before letting a passive mount write credentials to a shared row.
- **Any solo-capable `workspaceId` is a PII alias for `userId`:** Because ADR-038 N2 sets `workspaces.id === users.id` on solo workspaces, logging raw `workspaceId` beside `userId` (which `reportSilentFallback` hashes to `userIdHash`) leaks the HMAC pre-image; always log `workspaceIdHash: hashUserId(workspaceId)`.

## Session Errors

1. **Wrong issue number in initial `/soleur:go` URL (`#1451` vs `#14515`)** — Recovery: user supplied `#14515` immediately; switched to `#14515` before creating any worktree. — **Prevention:** One-off typo; `gh issue view` state check (`MERGED`) surfaced it on the first turn.
2. **Unit test Scenario 17 used non-allowlisted `GitErrorCode` `"CLONE_FAILED"`** — Recovery: inspected `apps/web-platform/server/git-auth.ts` (`GIT_ERROR_CODES`) and replaced with `"CLONE_TIMEOUT"`. — **Prevention:** Read runtime allowlist constants (`GIT_ERROR_CODES`) before authoring mock payloads rather than guessing error-code strings.
3. **Initial T1 implementation auto-persisted personal GitHub installation onto shared team workspaces on passive `/connect-repo` mount** — Recovery: `single-user incident` Coverage Consult surfaced the `GET /api/repo/repos` cross-member disclosure vector; escalated to `soleur:engineering:cto` who amended T1 to Option A (solo-only auto-persist + `bound: false` + `connect-repo/page.tsx` `bound !== false` guard), fixed inline, and verified across 10 fix-round seats + fresh verification pass. — **Prevention:** Always run the unconditional `single-user incident` Coverage Consult at review synthesis and trace every credential write against all `workspace_members` fan-out readers (`resolveReachableInstallationIds`).
4. **Raw `workspaceId: activeWorkspaceId` passed to `reportSilentFallback` and `logger.info` alongside `userId`** — Recovery: `data-integrity-guardian` flagged `DIG-1` (P2); switched both sites to `workspaceIdHash: hashUserId(activeWorkspaceId)` matching `disconnect/route.ts` and pinned negative assertion `not.toHaveProperty("workspaceId")`. — **Prevention:** Never pass raw `workspaceId` in `reportSilentFallback` `extra` or structured logs alongside `userId`; use `workspaceIdHash: hashUserId(workspaceId)` (null-guardrail note: no lint currently rejects raw `workspaceId` inside `reportSilentFallback` `extra`, so `data-integrity-guardian` and test assertions remain the active check).
5. **Amended T1 row in `decision-challenges.md` placed `(amended post-review)` before the colon** — Recovery: `technical-ruling-gate.sh --branch` rejected `bad-ruling-shape`; moved `(amended post-review)` into `<decision>` after `Ruled by CTO agent, 2026-12-21:`. — **Prevention:** Run `technical-ruling-gate.sh --branch` immediately after any edit to `decision-challenges.md`.
6. **`seat-liveness.sh sweep` invoked with nonexistent `--status` flag** — Recovery: read script header and re-ran with `--exited true --exit-code 0 --floor-passed true --stop-class completed`. — **Prevention:** Inspect a script's CLI header before invoking unfamiliar subcommand flags.
7. **Untracked scratch file `24` left in worktree root** — Recovery: caught by fresh-eyes verification pass (`VP-02`) and deleted before final trailer/ship. — **Prevention:** Run `git status --short` before every review attestation and ship phase.

## Tags

category: security-issues
module: apps/web-platform/app/api/repo
