# Tasks: fix(repo-connect): detect-installation checks solo workspace instead of active workspace

Source plan: `knowledge-base/project/plans/2026-12-21-fix-detect-installation-active-workspace-plan.md`
Issue: #14515 | Branch: `feat-one-shot-14515-detect-installation-active-workspace`

## Phase 1: Setup & Failing Tests (RED)

- [ ] 1.1 Update test harnesses and write failing tests in `apps/web-platform/test/detect-installation-fallback.test.ts`
  - [ ] 1.1.1 Mock `@/server/workspace-resolver` (`resolveActiveWorkspace`), add `rpc: mockRpc` to the `createClient` mock (keeping `createServiceClient()` without `.rpc`), and configure default mocks (`resolveActiveWorkspace` -> solo `{ ok: true, workspaceId: userId }`, `mockRpc` -> `{ data: true, error: null }`) across all three `describe` blocks' `beforeEach` hooks via a shared helper
  - [ ] 1.1.2 Update `setupTableRoutes` so `workspaces.select().eq(col, val).maybeSingle()` records the queried `workspaceId` and looks up per-workspace `repo_url` from a map (preventing vacuous active-workspace assertions)
  - [ ] 1.1.3 Add failing unit tests for Scenarios 1–8 and 12–16 (multi-workspace owner on disconnected non-solo workspace with solo unbound install; active unbound still refusing; active bound vs solo unbound; G1 existing-repo check & write targeting `activeWorkspaceId`; non-owner 403 before `serviceClient`; `resolveActiveWorkspace` `db-error` 503; `is_workspace_owner` RPC error 500 + single `reportSilentFallback`; stale claim reset to solo; concurrent setup race on `activeWorkspaceId` for both `no-repo` and `write` arms; G1 refusal and `InstallationNotBoundError` on write targeting `activeWorkspaceId`; `authenticated` vs `service_role` RPC boundary; rate-limit 429 ordering with and without `x-soleur-auth-user-id`)
- [ ] 1.2 Update test harness and write failing tests in `apps/web-platform/test/repo-status-health-snapshot.test.ts`
  - [ ] 1.2.1 Replace `resolveCurrentWorkspaceId` mock with `resolveActiveWorkspace`, mock `@/server/logger`, and hoist `mockWsEq` + `mockFrom` into `vi.hoisted(...)`
  - [ ] 1.2.2 Update existing `resolveActiveWorkspacePath` expectation to verify the 3rd argument (`preResolvedActiveWorkspaceId`)
  - [ ] 1.2.3 Add failing unit tests for Scenarios 9–11 and 17 (active non-solo workspace `ready` status + `activeWorkspaceId` threaded into `resolveActiveWorkspacePath`; `resolveActiveWorkspace` `db-error` 503 with zero `workspaces`/`users` queries; stale team claim reset to solo; non-`ready` `error` status on non-solo workspace parsing `repo_error` without calling `resolveActiveWorkspacePath`)
- [ ] 1.3 Run `cd apps/web-platform && npx vitest run test/detect-installation-fallback.test.ts test/repo-status-health-snapshot.test.ts` and confirm new tests fail (RED) before editing production routes

## Phase 2: Core Implementation (GREEN)

- [ ] 2.1 Fix `apps/web-platform/app/api/repo/detect-installation/route.ts`
  - [ ] 2.1.1 Import `createClient` from `@/lib/supabase/server`, `resolveActiveWorkspace` from `@/server/workspace-resolver`, and `reportSilentFallback` from `@/server/observability`
  - [ ] 2.1.2 After `verifiedUserId(request)` and `repoBindRateLimited("detect", userId)` (and before `createServiceClient()`), instantiate `const supabase = await createClient()`, resolve `activeResolution = await resolveActiveWorkspace(userId, supabase)` (HTTP 503 on `!activeResolution.ok`, `logger.info` on `resetFromClaim`), and run `supabase.rpc("is_workspace_owner", { p_workspace_id: activeWorkspaceId, p_user_id: userId })` (HTTP 500 + `reportSilentFallback` alone — no duplicate `logger.error` — on `ownerRes.error`, HTTP 403 when `ownerRes.data !== true`)
  - [ ] 2.1.3 Replace all four solo-workspace `userId` arguments with `activeWorkspaceId` (`resolveInstallationIdForWorkspace`, `decideInstallationWriteForWorkspace` `workspaceId`, and both `writeRepoColsToWorkspace` arms), add `workspaceId: activeWorkspaceId` to the registration `logger.info`, and update stale JSDoc/comments (keeping all user-scoped reads/calls on `userId` and preserving literal `"customer"` kind arguments)
- [ ] 2.2 Fix sibling `apps/web-platform/app/api/repo/status/route.ts`
  - [ ] 2.2.1 Replace `resolveCurrentWorkspaceId` with `resolveActiveWorkspace(userId, serviceClient)` (HTTP 503 on `!activeResolution.ok`, `logger.info` on `resetFromClaim`), thread `activeWorkspaceId` as the 3rd arg into `resolveActiveWorkspacePath(userId, serviceClient, activeWorkspaceId)`, and refresh the inline comment

## Phase 3: Verification & Quality Gates

- [ ] 3.1 Run affected unit, census, and client tests in `apps/web-platform`:
  - `npx vitest run test/detect-installation-fallback.test.ts test/repo-status-health-snapshot.test.ts test/workspace-repo-writer-census.test.ts test/github-app-kind-isolation.test.ts test/server/route-getuser-census.test.ts test/connect-repo-not-bound-state.test.tsx test/connect-repo-page.test.tsx test/components/repo/use-reconnect.test.tsx`
- [ ] 3.2 Run typecheck, lint, and Next.js route validation in `apps/web-platform`:
  - `npx next typegen && npx tsc --noEmit && npm run lint && npm run build`
- [ ] 3.3 Run `soleur:gdpr-gate` at `soleur:work` Phase 2 exit (`hr-gdpr-gate-on-regulated-data-surfaces`) and confirm CI's required `test` check passes on the pushed head
