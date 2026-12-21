---
title: "fix(repo-connect): detect-installation checks solo workspace instead of active workspace"
type: fix
date: 2026-12-21
slug: fix-detect-installation-active-workspace
branch: feat-one-shot-14515-detect-installation-active-workspace
issue: 14515
closes: 14515
lane: cross-domain
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(repo-connect): detect-installation checks solo workspace instead of active workspace

## Enhancement Summary

**Deepened on:** 2026-12-21
**Sections enhanced:** Overview, Research Insights, Proposed Solution, Technical Considerations, Observability, Acceptance Criteria, Test Scenarios, Dependencies & Risks
**Review & research agents used:** `soleur:engineering:cto` (Rule interface, T1–T3), `soleur:product:cpo` (domain review + `single-user incident` sign-off), Sibling Repo-Connect Auditor (`research`), `soleur:engineering:review:typescript-reviewer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:product:spec-flow-analyzer`, Deepen-Plan Tri-Lens Verifier (`security-sentinel` + `data-integrity-guardian` + `observability-coverage-reviewer`)

### Key Improvements
1. **Closed both halves of #14515 plus sibling `GET /api/repo/status` leak:** Keyed both the read (`resolveInstallationIdForWorkspace`) and the G1/write path (`decideInstallationWriteForWorkspace`, `writeRepoColsToWorkspace`) in `detect-installation/route.ts` on `activeWorkspaceId` behind an upfront `is_workspace_owner` gate (CTO T1/T3), and upgraded `status/route.ts` to membership-verified `resolveActiveWorkspace` with `activeWorkspaceId` threaded into `resolveActiveWorkspacePath` (CTO T2).
2. **Prevented `#8629` Sentry double-log / dedup collision on `ownerRes.error`:** Verified `reportSilentFallback` (`server/observability.ts:242`) emits `logger.error` internally with `userIdHash` pseudonymization and `pg_code` extraction; dropped the redundant preceding `logger.error` call.
3. **Corrected observability & negative-claim precision (`AP-021`, `hr-observability-layer-citation`):** Fixed vacuous `discoverability_test.expected_output` (`"configured"` matched `"not-configured"` -> `'"sentry":"configured"'`), fixed `liveness_signal.configured_in` (`apps/web-platform/server/index.ts` -> `apps/web-platform/server/health.ts`), removed inapplicable Layer 6 citations (Layers 2/3/5 cover server routes), replaced phantom `issue-alerts.tf` rule citation with honest Sentry project inbox routing, accurately qualified `resolveActiveWorkspace`'s `user_session_state` solo fallback vs `workspace_members` 503 behavior, fixed route count (8 routes under `app/api/repo/*`), and classified `app/(auth)/callback/route.ts` honestly as a deferred low-severity residual.
4. **Hardened test suite against vacuous mocks & added 6 SpecFlow edge-case scenarios:** Required workspace-ID-keyed `.eq("id", ...)` filtering in `detect-installation-fallback.test.ts` (`setupTableRoutes`), default mocks across all 3 `describe` blocks' `beforeEach` hooks, hoisted `wsChain.eq`/`mockFrom` spies in `repo-status-health-snapshot.test.ts`, and Scenarios 12–17 covering active-bound-vs-solo-unbound, concurrent setup races, `authenticated` vs `service_role` RPC boundary, and `x-soleur-auth-user-id` 429 ordering.

### New Considerations Discovered
- `public.is_workspace_owner(uuid, uuid)` (`migrations/098_workspace_logos.sql:91-94`) is `REVOKE`d from `service_role` and `GRANT EXECUTE`d strictly to `authenticated`; invoking it on `serviceClient` fails in production.
- `test/detect-installation-fallback.test.ts` has three independent `describe` blocks each calling `vi.resetAllMocks()`, and its `setupTableRoutes` currently ignores `.eq()` arguments on `workspaces` — both must be updated so active-workspace G1 tests cannot pass vacuously.
- Deferred follow-ups documented in Non-Goals: bound-personal + bound-org `other-installation` refusal on active team workspace reconnect (SpecFlow Gap 1.1, pinned by existing PR #14324 test), `ReconnectNotice -> /connect-repo -> /dashboard` bounce loop (Gap 2.1), and `/connect-repo` client handling of 403/429/5xx & `bound: false` (Gaps 2.2/2.3).

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Fix `POST /api/repo/detect-installation` (`apps/web-platform/app/api/repo/detect-installation/route.ts`) so it resolves the caller's active workspace via `resolveActiveWorkspace(userId, supabase)` (failing closed with HTTP 503 on `workspace_members` probe `db-error`), enforces an upfront workspace-owner gate via `supabase.rpc("is_workspace_owner", { p_workspace_id: activeWorkspaceId, p_user_id: userId })` (HTTP 500 + `reportSilentFallback` on RPC error, HTTP 403 for non-owners) before any `serviceClient` workspace read, GitHub API call, or write, and keys BOTH the `resolveInstallationIdForWorkspace` read AND the `decideInstallationWriteForWorkspace` + `writeRepoColsToWorkspace` write path strictly on `activeWorkspaceId` instead of `userId` (the solo workspace).

During the sibling repo-connect read/write audit requested by #14515, we confirmed that `detect-installation/route.ts` is the sole remaining repo-connect route keying directly on `userId` as `workspaces.id`, AND surfaced one confirmed cross-tenant read defect in sibling `GET /api/repo/status` (`apps/web-platform/app/api/repo/status/route.ts:32`): it resolves `activeWorkspaceId` via `resolveCurrentWorkspaceId(userId, serviceClient)` (which skips the `workspace_members` probe) before querying `workspaces` with RLS-bypassing `serviceClient`, while line 68 independently calls `resolveActiveWorkspacePath` (which checks membership). Per CTO binding ruling (Item T2), this PR also upgrades `status/route.ts` to `resolveActiveWorkspace(userId, serviceClient)` (fail-closed HTTP 503 on `db-error`) and threads the single resolved `activeWorkspaceId` into `resolveActiveWorkspacePath(userId, serviceClient, activeWorkspaceId)`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Problem Statement / Motivation

Observed during post-deploy verification of PR #14324 (Wave 3B Customer GitHub App runtime split, Ref #13980):

1. **Multi-workspace owner false Beta Tester refusal on `/connect-repo` (`detect-installation` read bug):** When a multi-workspace owner disconnects a non-solo active workspace (`DELETE /api/repo/disconnect` clears `workspaces.github_installation_id` on `activeWorkspaceId`) and opens `/connect-repo`, `POST /api/repo/detect-installation` runs on mount and calls `resolveInstallationIdForWorkspace(userId, serviceClient)` (`apps/web-platform/app/api/repo/detect-installation/route.ts:100`). Because `userId` is always the caller's solo workspace (`workspaces.id == users.id`, ADR-038 N2), if the solo workspace still holds an unbound `github_installation_id`, `customerBindingErrorCode(storedInstallationId)` immediately returns `{ installed: false, reason: "installation_not_bound" }`, rendering the Beta Tester refusal screen (`"Repo connection isn't available for your account yet"`) even though the active workspace is disconnected and a bound customer installation exists for the user's GitHub org.
2. **Wrong-workspace G1 check & write target (`detect-installation` write bug):** Even after fixing the read at line 100, lines 208–252 of `detect-installation/route.ts` pass `workspaceId: userId` to `decideInstallationWriteForWorkspace` and `writeRepoColsToWorkspace`. For an owner on a disconnected non-solo active workspace whose solo workspace already holds a `repo_url` under another/unbound installation, `decideInstallationWriteForWorkspace` inspects the solo workspace's `repo_url`, returns `refuse`, and STILL renders the Beta Tester refusal screen. If the solo workspace has `repo_url = null`, the write lands on the solo workspace instead of the active workspace, breaking the Start Fresh retry loop (`POST /api/repo/create` 400 -> `detect-installation` -> retry `POST /api/repo/create` reading `resolveInstallationIdForWorkspace(activeWorkspaceId)`).
3. **Missing upfront owner gate on a mutating `/api/repo/*` route:** All four sibling mutating `/api/repo/*` routes (`create`, `install`, `setup`, `disconnect`) resolve `activeWorkspaceId` via `resolveActiveWorkspace(userId, supabase)` and enforce `is_workspace_owner(activeWorkspaceId, userId)` upfront. Without this gate, switching `detect-installation` to `activeWorkspaceId` would allow a non-owner team member to trigger a `serviceClient` read of the team workspace's credential column and overwrite `workspaces.github_installation_id` with their own personal installation.
4. **Sibling `GET /api/repo/status` unverified `serviceClient` read:** `apps/web-platform/app/api/repo/status/route.ts:32` calls `resolveCurrentWorkspaceId(userId, serviceClient)` (no `workspace_members` verification) before querying `workspaces` (`repo_url, repo_status, repo_last_synced_at, repo_error`) via `serviceClient`, leaking former team metadata to a removed member retaining a stale `current_workspace_id` claim and diverging from line 68's `resolveActiveWorkspacePath` (which verifies membership and resets to solo).

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue #14515:** Verified OPEN via `gh issue view 14515 --json state,title,closedByPullRequestsReferences` (`type/bug`, milestone `Phase 4: Validate + Scale`, zero closed-by PRs).
- **Collision pre-check:** `collision-precheck.sh 14515` returned PR #14516 (`headRefName: feat-one-shot-14515-detect-installation-active-workspace`, `isDraft: true`) — this branch's own draft PR created by `one-shot`; no foreign collision.
- **PR #14324:** Verified MERGED (`feat(github-app): Wave 3B PR 2 — fail-closed customer App runtime split and webhook ingress`), which added `customerBindingErrorCode` + `filterBoundInstallationIds` to `detect-installation/route.ts`.
- **Cited files on `origin/main`:** Confirmed `apps/web-platform/app/api/repo/detect-installation/route.ts:100` calls `resolveInstallationIdForWorkspace(userId, serviceClient)` and lines 208–252 pass `userId` to `decideInstallationWriteForWorkspace` and `writeRepoColsToWorkspace`.
- **ADR corpus alignment:** Read `knowledge-base/engineering/architecture/decisions/ADR-044-workspace-repo-ownership.md` and checked `ADR-350-dual-github-app-ops-vs-customer-repos.md`. Neither rejects active-workspace scoping for `detect-installation`; ADR-044 explicitly establishes workspace-keyed repo ownership, fail-closed `resolveActiveWorkspace`, and owner-gated connect/install/disconnect writes. No new ADR or C4 model change is needed (`knowledge-base/engineering/architecture/diagrams/model.c4:1008-1010` already models `detect` alongside `setup`, `create`, and `install`).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. `POST /api/repo/detect-installation` resolves the caller's active workspace (`activeWorkspaceId`) via membership-verified `resolveActiveWorkspace` and fails closed with HTTP 503 on `workspace_members` probe `db-error`.
2. `POST /api/repo/detect-installation` enforces an upfront `is_workspace_owner(activeWorkspaceId, userId)` gate (HTTP 500 + `reportSilentFallback` on RPC error, HTTP 403 for non-owners) before any `serviceClient` workspace read, GitHub API call, or write.
3. `POST /api/repo/detect-installation` reads `storedInstallationId`, runs `decideInstallationWriteForWorkspace`, and executes `writeRepoColsToWorkspace` strictly against `activeWorkspaceId` (never hardcoded `userId`).
4. Every sibling repo-connect read/write site is audited; `GET /api/repo/status` verifies membership via `resolveActiveWorkspace` (fail-closed HTTP 503 on `db-error`) and threads the single resolved `activeWorkspaceId` into both the `workspaces` query and `resolveActiveWorkspacePath`.

**Cut List:**
- New workspace-resolution helper / new SQL RPC / new migration -> Properties 1–4 -> Already covered by `resolveActiveWorkspace` (`apps/web-platform/server/workspace-resolver.ts:365`), `public.is_workspace_owner` (`apps/web-platform/supabase/migrations/098_workspace_logos.sql:67`), `resolveInstallationIdForWorkspace`, `decideInstallationWriteForWorkspace`, and `writeRepoColsToWorkspace`. Cut entirely.
- Client UI changes in `connect-repo/page.tsx` or `failed-state.tsx` -> Properties 1–3 -> Existing response contract (`{ installed, repos, reason, bound }` and `!res.ok` handling) already handles every outcome cleanly (confirmed by CPO). Cut entirely.

### Exhaustive Sibling Repo-Connect Audit

Audited all **8** routes under `apps/web-platform/app/api/repo/` plus `app/api/workspace/active-repo/`, `app/(auth)/callback/`, `app/(dashboard)/dashboard/settings/`, `app/api/kb/tree/`, `lib/repo-status.ts`, and `apps/web-platform/server/*`:

| File | Current Workspace Keying | Audit Verdict |
|---|---|---|
| `app/api/repo/detect-installation/route.ts` | Hardcodes `userId` at `:100` (read), `:210` (G1 check), `:220` & `:247` (writes); no `is_workspace_owner` gate | **FIX IN THIS PR (primary target, CTO T1 + T3)** |
| `app/api/repo/status/route.ts` | Calls `resolveCurrentWorkspaceId(userId, serviceClient)` at `:32` (no membership check before `serviceClient` `workspaces` SELECT) while `:68` calls `resolveActiveWorkspacePath` (membership-checked) | **FIX IN THIS PR (sibling cross-tenant read leak, CTO T2)** |
| `app/api/repo/create/route.ts` | `resolveActiveWorkspace(userId, supabase)` (503) -> `is_workspace_owner` (500/403) -> `resolveInstallationIdForWorkspace(activeWorkspaceId, service)` | Clean |
| `app/api/repo/install/route.ts` | `resolveActiveWorkspace(userId, supabase)` (503) -> `is_workspace_owner` (500/403) -> `decideInstallationWriteForWorkspace` + `writeRepoColsToWorkspace` on `activeWorkspaceId` | Clean |
| `app/api/repo/setup/route.ts` | `resolveActiveWorkspace(user.id, supabase)` (503) -> `is_workspace_owner` (500/403) -> `evaluateRepoConnect` + `writeRepoColsToWorkspace` + `provisionWorkspaceWithRepo` on `activeWorkspaceId` | Clean |
| `app/api/repo/disconnect/route.ts` | `resolveActiveWorkspace(userId, supabase)` (503) -> `is_workspace_owner` (500/403) -> reads/clears `workspaces` on `activeWorkspaceId` | Clean |
| `app/api/repo/repos/route.ts` | User-scoped `resolveReachableInstallationIds` (login + all `workspace_members` installs); read-only, no workspace row lookup by `userId` | Clean |
| `app/api/repo/app-info/route.ts` | Auth gate + customer app slug only | Clean |
| `app/api/workspace/active-repo/route.ts` | Reads `user_session_state.current_workspace_id`, verifies `workspace_members` with J5 self-heal, queries `workspaces` by `activeWorkspaceId` (note: transient membership probe error falls back to solo reset; cross-tenant safe, out of scope) | Clean (cross-tenant safe) |
| `app/(auth)/callback/route.ts` | Reads `resolveCurrentWorkspaceId(user.id, serviceClient)` -> `workspaces.repo_status` (onboarding redirect only, does not key on `userId` directly) | Deferred low-severity residual (unprobed `resolveCurrentWorkspaceId` yields 1-bit `repo_status` redirect oracle only; out of scope for #14515) |
| `app/(dashboard)/dashboard/settings/page.tsx` | `resolveActiveWorkspace(user.id, service)` -> `workspaces` by `active.workspaceId` | Clean |
| `app/api/kb/tree/route.ts` | `resolveActiveWorkspaceKbRoot`; solo guard `if (access.activeWorkspaceId === user.id)` intentionally gates `users.kb_sync_history` only | Clean |
| `server/inngest/functions/agent-on-spawn-requested.ts` & `cron-workspace-sync-health.ts` | Background Inngest jobs (non-repo-connect); solo-keying explicitly pinned by ADR-044 Amendment 2026-06-17 and `test/server/inngest/installation-id-source-of-truth.test.ts:102` | Out of scope (intentional) |

### Key Institutional Learnings Applied

- `knowledge-base/project/learnings/best-practices/2026-06-05-adr-resolver-migration-must-sweep-write-routes-not-just-read-routes.md`: When moving a route to `resolveActiveWorkspace`, thread the SINGLE resolved `activeWorkspaceId` through every read and write in the handler — never re-resolve a second time (`status/route.ts:68` threading `activeWorkspaceId` into `resolveActiveWorkspacePath`).
- `knowledge-base/project/learnings/2026-06-04-partial-convergence-sibling-gate-mismatch-is-pr-introduced.md`: Moving `detect-installation`'s read to `activeWorkspaceId` while leaving its write/G1 check on `userId` would create a PR-introduced grain mismatch; both move together.
- `apps/web-platform/supabase/migrations/098_workspace_logos.sql:91-94`: `public.is_workspace_owner(uuid, uuid)` is `REVOKE ALL FROM PUBLIC, anon, authenticated, service_role; GRANT EXECUTE TO authenticated`. It MUST be invoked on `await createClient()` (`supabase`), NEVER `serviceClient`.
- `apps/web-platform/server/observability.ts:242`: `reportSilentFallback` already emits `logger.error({ err, feature, op, ...transformedExtra }, safeMessage)` with pseudonymized `userIdHash` and extracted `pg_code` tag — do NOT pair it with a redundant preceding `logger.error` (avoids double-logging and the `#8629` `pino-mirror` Sentry dedup collision).
- `apps/web-platform/test/server/route-getuser-census.test.ts`: Never introduce bare `supabase.auth.getUser(` in `app/**/route.ts`; retain `verifiedUserId(request)`.
- `apps/web-platform/test/workspace-repo-writer-census.test.ts:23` & `test/github-app-kind-isolation.test.ts:258`: Both pin `app/api/repo/detect-installation/route.ts`; keeping `writeRepoColsToWorkspace` as the sole credential writer and preserving literal `"customer"` kind arguments keeps both census suites green.
- Next.js / React stack metadata (`soleur:nextjs-react`): `apps/web-platform/package.json` pins `next: "~16.4.6"` and `react: "^19.1.0"`. Both edited routes live in the App Router (`app/api/**/route.ts`), are dynamic HTTP handlers (`POST` / `GET`) with zero static caching, zero new Client Components, and zero Server Functions. Route-export validation (`cq-nextjs-route-files-http-only-exports`) is verified via `npx next typegen && npx tsc --noEmit`, `npm run lint`, and `npm run build` in `apps/web-platform`.

### Binding CTO Technical Rulings (2026-12-21)

Persisted in `knowledge-base/project/specs/feat-one-shot-14515-detect-installation-active-workspace/decision-challenges.md`:

- **Item T1 (detect-installation authorization & write target):** Ruled by CTO agent, 2026-12-21: Option C — Resolve `activeWorkspaceId` via `resolveActiveWorkspace(userId, supabase)` (fail-closed HTTP 503 on `!activeResolution.ok`) and enforce an upfront owner gate via `supabase.rpc("is_workspace_owner", { p_workspace_id: activeWorkspaceId, p_user_id: userId })` (fail-closed HTTP 500 on `ownerRes.error`, HTTP 403 when `ownerRes.data !== true`) after auth + rate-limit and before any `serviceClient` workspace read, GitHub API call, or write; then key both `resolveInstallationIdForWorkspace` and `decideInstallationWriteForWorkspace` + `writeRepoColsToWorkspace` strictly on `activeWorkspaceId`. Dissent: a non-owner manually visiting `/connect-repo` and clicking Connect Existing either sees their own reachable repos via `GET /api/repo/repos` (blocked 403 at `setup`) or falls through to `github_redirect` (blocked 403 at `install`), which is strictly safer than exposing workspace credential state.
- **Item T2 (sibling `GET /api/repo/status` stale-claim leak):** Ruled by CTO agent, 2026-12-21: Option 2 — Upgrade `apps/web-platform/app/api/repo/status/route.ts:32` from `resolveCurrentWorkspaceId(userId, serviceClient)` to `resolveActiveWorkspace(userId, serviceClient)` (fail-closed HTTP 503 on `!activeResolution.ok`) in this PR, and thread `activeWorkspaceId` as the 3rd argument (`preResolvedActiveWorkspaceId`) into `resolveActiveWorkspacePath(userId, serviceClient, activeWorkspaceId)` at line 68. Dissent: widens diff slightly beyond `detect-installation`, justified by confirmed single-user-incident cross-tenant read leak on a sibling `/api/repo/*` route audited under #14515.
- **Item T3 (`createClient()` placement & `ownerRes.error` reporting):** Ruled by CTO agent, 2026-12-21: Option 1 — Instantiate `const supabase = await createClient()` after `verifiedUserId(request)` and `repoBindRateLimited("detect", userId)` (before `createServiceClient()`), pass `supabase` to both `resolveActiveWorkspace(userId, supabase)` (HTTP 503 on `db-error`) and `supabase.rpc("is_workspace_owner", ...)` (HTTP 500 + `reportSilentFallback` — which emits `logger.error` internally — on `ownerRes.error`).

### GDPR / Compliance Gate (Phase 2.7)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- Regulated-data surface trigger: `apps/web-platform/app/api/repo/detect-installation/route.ts` and `apps/web-platform/app/api/repo/status/route.ts` match `^apps/web-platform/app/api/.*\.(ts|tsx)$` (`hr-gdpr-gate-on-regulated-data-surfaces`), and plan declares `brand_survival_threshold: single-user incident`.
- Mandatory v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`): **0 findings** (no new tables, columns, FKs, non-EEA vendors, or Art. 9 fields).
- Art. 32(1)(b) confidentiality / tenant isolation: **Strictly improved** (closes solo-vs-active credential mis-routing, adds upfront `is_workspace_owner` check on `detect-installation`, and adds `workspace_members` verification before `serviceClient` read on `status`).
- `cq-test-fixtures-synthesized-only`: All added unit tests use synthesized identifiers (`"00000000-0000-4000-8000-000000000123"`, `"00000000-0000-4000-8000-000000000456"`, `"synthetic-caller"`, `"synthetic-org/synthetic-repo"`).

## Proposed Solution

### 1. `apps/web-platform/app/api/repo/detect-installation/route.ts`

1. Import `createClient` alongside `createServiceClient` from `@/lib/supabase/server`, `resolveActiveWorkspace` from `@/server/workspace-resolver`, and `reportSilentFallback` from `@/server/observability`.
2. Keep CSRF (`validateOrigin`/`rejectCsrf`), auth (`verifiedUserId(request)` -> 401), and rate-limit (`repoBindRateLimited("detect", userId)` -> 429) in exact existing order so post-limiter rate-limited calls perform zero additional Supabase client creation, DB queries, or GitHub calls.
3. Immediately after the rate-limit check and BEFORE `createServiceClient()`:
   - Instantiate `const supabase = await createClient();`.
   - Resolve the active workspace:
     ```ts
     const activeResolution = await resolveActiveWorkspace(userId, supabase);
     if (!activeResolution.ok) {
       return NextResponse.json(
         { error: "Could not resolve your active workspace. Please retry." },
         { status: 503 },
       );
     }
     const activeWorkspaceId = activeResolution.workspaceId;
     if (activeResolution.resetFromClaim) {
       logger.info(
         { userId, staleClaim: activeResolution.resetFromClaim },
         "repo detect: stale team claim reset to caller's solo workspace",
       );
     }
     ```
   - Enforce the upfront owner gate (matching `create`/`install`/`setup`/`disconnect`, using `reportSilentFallback` alone on `ownerRes.error` because `reportSilentFallback` emits `logger.error` internally with `userIdHash` and `pg_code` and avoids `#8629` dedup collision):
     ```ts
     const ownerRes = await supabase.rpc("is_workspace_owner", {
       p_workspace_id: activeWorkspaceId,
       p_user_id: userId,
     });
     if (ownerRes.error) {
       reportSilentFallback(ownerRes.error, {
         feature: "repo-detect",
         op: "is-workspace-owner",
         extra: { userId, workspaceId: activeWorkspaceId },
         message: "is_workspace_owner check failed during detect-installation",
       });
       return NextResponse.json(
         { error: "Failed to detect repository installation" },
         { status: 500 },
       );
     }
     if (ownerRes.data !== true) {
       return NextResponse.json(
         { error: "Only the workspace owner can connect a repository." },
         { status: 403 },
       );
     }
     ```
4. Instantiate `const serviceClient = createServiceClient();` and replace all four solo-workspace `userId` arguments with `activeWorkspaceId`:
   - Stored installation read: `resolveInstallationIdForWorkspace(activeWorkspaceId, serviceClient)` (was `userId`).
   - G1 write decision: `decideInstallationWriteForWorkspace({ service: serviceClient, workspaceId: activeWorkspaceId, userId, candidateInstallationId: personalInstallationId, feature: "repo-detect" })` (was `workspaceId: userId`).
   - Conditional write (`no-repo` arm): `writeRepoColsToWorkspace(serviceClient, activeWorkspaceId, { github_installation_id: personalInstallationId }, { match: { repo_url: null } })` (was `userId`).
   - Conditional write (`write` arm): `writeRepoColsToWorkspace(serviceClient, activeWorkspaceId, { github_installation_id: personalInstallationId }, { match: { repo_url: decision.repoUrl } })` (was `userId`).
   - Include `workspaceId: activeWorkspaceId` in the `logger.info` on auto-detect registration.
5. Update JSDoc and inline comments (`:74-78`, `:95-99`, `:150-151`, `:185-204`) to accurately document active-workspace resolution, upfront owner gating, and the invariant that if a multi-workspace owner persists a login-matched installation on a disconnected non-solo workspace and later chooses an org repo under another installation, `POST /api/repo/setup` overwrites `workspaces.github_installation_id` with the repo's owning installation.
6. Keep all legitimately user-scoped reads/calls keyed on `userId` (`users.github_username`, `resolveGithubLogin`, `resolveReachableInstallationIds`, `aggregateReposForInstalls`, `logRepoConnectRefusal`). Keep the pre-existing `switch (decision.kind)` structure untouched aside from the `userId -> activeWorkspaceId` substitution.

### 2. `apps/web-platform/app/api/repo/status/route.ts`

1. Replace the `resolveCurrentWorkspaceId` import from `@/server/workspace-resolver` with `resolveActiveWorkspace`, and import `logger` from `@/server/logger`.
2. Replace `const activeWorkspaceId = await resolveCurrentWorkspaceId(userId, serviceClient);` with:
   ```ts
   const activeResolution = await resolveActiveWorkspace(userId, serviceClient);
   if (!activeResolution.ok) {
     return NextResponse.json(
       { error: "Could not resolve your active workspace. Please retry." },
       { status: 503 },
     );
   }
   const activeWorkspaceId = activeResolution.workspaceId;
   if (activeResolution.resetFromClaim) {
     logger.info(
       { userId, staleClaim: activeResolution.resetFromClaim },
       "repo status: stale team claim reset to caller's solo workspace",
     );
   }
   ```
3. Thread `activeWorkspaceId` into `resolveActiveWorkspacePath(userId, serviceClient, activeWorkspaceId)` (3rd arg `preResolvedActiveWorkspaceId`), eliminating the redundant DB round-trip and guaranteeing zero split-brain between the DB status read and the disk `knowledge-base` check.
4. Refresh the inline comment above line 32 to document membership-verified `resolveActiveWorkspace` with HTTP 503 on `workspace_members` probe `db-error`.

### 3. Tests

- Update `apps/web-platform/test/detect-installation-fallback.test.ts`:
  - Mock `@/server/workspace-resolver` (`resolveActiveWorkspace`), add `rpc: mockRpc` to the `createClient` mock (keeping `createServiceClient()` WITHOUT `.rpc` so calling `is_workspace_owner` on `serviceClient` fails structurally), and configure default mocks (`resolveActiveWorkspace` -> solo `{ ok: true, workspaceId: userId }`, `mockRpc` -> `{ data: true, error: null }`) in **all three `describe` blocks' `beforeEach`** hooks (`github_username fallback`, `installation verification refusals`, and `already has a repository (G1)`) via a shared reset helper.
  - Upgrade `setupTableRoutes` so `workspaces.select().eq(col, val).maybeSingle()` records the queried `workspaceId` and looks up per-workspace `repo_url` from a map (instead of ignoring `.eq()` arguments), ensuring G1 active-workspace tests cannot pass vacuously.
  - Add unit tests for Scenarios 1–8 and 12–16 below.
- Update `apps/web-platform/test/repo-status-health-snapshot.test.ts`:
  - Mock `resolveActiveWorkspace` (replacing `resolveCurrentWorkspaceId`) and hoist `mockWsEq` and `mockFrom` into `vi.hoisted(...)` so tests can assert `.eq("id", ...)` and zero queries on 503.
  - Mock `@/server/logger` for `resetFromClaim` info logging.
  - Update existing line 213 assertion to verify the 3rd arg (`"user-123"`) passed to `resolveActiveWorkspacePath`.
  - Add unit tests for Scenarios 9–11 and 17 below using synthetic UUID-format workspace IDs.

### Non-Goals / Deferred Follow-Ups (Documented In-Place)

- **Bound personal + bound org `other-installation` refusal on active team workspace reconnect (SpecFlow Gap 1.1):** Currently pinned by `test/detect-installation-fallback.test.ts` (`test.each` `"owned by another installation"` case, PR #14324 Wave 3B contract); changing `other-installation -> installation_not_bound` mapping is outside #14515's scope.
- **Client UI follow-ups on `/connect-repo` and `use-reconnect.ts` (SpecFlow Gaps 2.1, 2.2, 2.3):** `ReconnectNotice -> /connect-repo -> /dashboard` bounce when `repo_status === "ready"` and `needsReconnect === true`, and `/connect-repo` treating 403/429/5xx or `bound: false` from `detect-installation` as `github_redirect` / retry. Backend-only scope confirmed by CPO.
- **`app/(auth)/callback/route.ts` unprobed `resolveCurrentWorkspaceId` (1-bit `repo_status` redirect oracle):** Low-severity residual (no `repo_url`/`repo_error` disclosure); out of scope for #14515.

## Files to Edit

- `apps/web-platform/app/api/repo/detect-installation/route.ts` — resolve active workspace via `resolveActiveWorkspace(userId, supabase)` (503 on `db-error`), enforce upfront `is_workspace_owner` gate (500 + `reportSilentFallback` on error, 403 for non-owner), key `resolveInstallationIdForWorkspace`, `decideInstallationWriteForWorkspace`, and `writeRepoColsToWorkspace` on `activeWorkspaceId`, update comments/JSDoc.
- `apps/web-platform/app/api/repo/status/route.ts` — upgrade `resolveCurrentWorkspaceId(userId, serviceClient)` to `resolveActiveWorkspace(userId, serviceClient)` (503 on `db-error`), log `resetFromClaim`, and thread `activeWorkspaceId` into `resolveActiveWorkspacePath(userId, serviceClient, activeWorkspaceId)`.
- `apps/web-platform/test/detect-installation-fallback.test.ts` — update mocks across all three `describe` blocks for `resolveActiveWorkspace` + `createClient().rpc("is_workspace_owner")`, make `setupTableRoutes` key `workspaces` by `.eq("id", val)`, and add Scenarios 1–8 and 12–16.
- `apps/web-platform/test/repo-status-health-snapshot.test.ts` — update mock to `resolveActiveWorkspace`, hoist `mockWsEq`/`mockFrom`, assert `preResolvedActiveWorkspaceId` threading into `resolveActiveWorkspacePath`, and add Scenarios 9–11 and 17.

## Files to Create

None.

## Technical Considerations

- **Architecture impacts:** Completes ADR-044 active-workspace parity across all 8 `/api/repo/*` routes. Zero schema changes, zero new helpers, zero new RPCs, zero new dependencies, zero UI surface changes.
- **Performance implications:** On `POST /api/repo/detect-installation`, `createClient()` is React `cache()`-memoized over request `cookies()`, `resolveActiveWorkspace` skips the `workspace_members` probe entirely for solo callers (`claim === userId`), and `is_workspace_owner` is a single indexed `EXISTS` check matching `create`/`install`/`setup`/`disconnect`. On `GET /api/repo/status`, threading `activeWorkspaceId` into `resolveActiveWorkspacePath` REMOVES a duplicate `user_session_state` + `workspace_members` round-trip when `status === "ready"`.
- **Security considerations & Attack Surface Enumeration:**
  - *Entry points audited:* All **8** routes under `apps/web-platform/app/api/repo/*` (`app-info`, `create`, `detect-installation`, `disconnect`, `install`, `repos`, `setup`, `status`) plus `app/api/workspace/active-repo`, `app/(auth)/callback`, `app/(dashboard)/dashboard/settings`, `app/api/kb/tree`, `lib/repo-status.ts`, and `server/*` repo/workspace resolvers.
  - *Cross-tenant / confused-deputy vectors closed:*
    1. `detect-installation` reading solo `workspaces.github_installation_id` while caller acts on a non-solo active workspace (closed by `resolveActiveWorkspace`).
    2. `detect-installation` writing `github_installation_id` or checking G1 `repo_url` against solo workspace instead of active workspace (closed by keying both on `activeWorkspaceId`).
    3. Non-owner team member invoking `POST /api/repo/detect-installation` to read team `github_installation_id` via `serviceClient` or overwrite team credentials with their own personal installation (closed by upfront `supabase.rpc("is_workspace_owner", ...)` returning 403).
    4. Removed team member with stale `current_workspace_id` reading former team's `repo_url`/`repo_status`/`repo_last_synced_at`/`repo_error` via `GET /api/repo/status`'s RLS-bypassing `serviceClient` (closed by `resolveActiveWorkspace`).
  - *Honest error-behavior nuance (`AP-021`):* `resolveActiveWorkspace` (`server/workspace-resolver.ts:365`) fails closed with HTTP 503 on `workspace_members` probe DB errors (`{ ok: false, reason: "db-error" }`). If the upstream `user_session_state` read itself fails transiently, `resolveCurrentWorkspaceId` (`server/current-workspace-id.ts:57-64`) mirrors to Sentry (`op: "resolveCurrentWorkspaceId"`) and returns the caller's own solo workspace `userId` — TR1 cross-tenant safe (never a sibling tenant) and identical to `create`/`install`/`setup`/`disconnect`.
  - *Unchecked paths justified:* `server/inngest/functions/agent-on-spawn-requested.ts` and `cron-workspace-sync-health.ts` are signed background jobs intentionally solo-keyed per ADR-044 Amendment 2026-06-17 (`test/server/inngest/installation-id-source-of-truth.test.ts:102`). `app/api/repo/repos/route.ts` uses user-scoped `resolveReachableInstallationIds` filtered by `filterBoundInstallationIds` and writes nothing. `app/(auth)/callback/route.ts` is a deferred low-severity 1-bit redirect residual.
- **Precedent-Diff (Phase 4.4 — side-by-side vs sibling routes):**

  | Aspect | Precedent (`create/route.ts:85-122`, `install/route.ts:119-166`) | Planned (`detect-installation/route.ts`) | Delta & Rationale |
  |---|---|---|---|
  | Supabase client | `const supabase = await createClient()` | `const supabase = await createClient()` after `repoBindRateLimited` | Identical client (`authenticated` role for `is_workspace_owner` grant); placed post-limiter to preserve 429 zero-work invariant |
  | Active workspace | `resolveActiveWorkspace(userId, supabase)` -> 503 on `!ok` | `resolveActiveWorkspace(userId, supabase)` -> 503 on `!ok` + `resetFromClaim` info log | Identical fail-closed 503; log matches `setup`/`disconnect` |
  | Owner gate | `supabase.rpc("is_workspace_owner", { p_workspace_id: activeWorkspaceId, p_user_id: userId })` -> 500 / 403 | Same RPC + 500 (`reportSilentFallback`) / 403 | Adds `reportSilentFallback` (which also emits `logger.error`) per `cq-silent-fallback-must-mirror-to-sentry` |
  | Credential read/write | `resolveInstallationIdForWorkspace(activeWorkspaceId, service)` / `decideInstallationWriteForWorkspace` + `writeRepoColsToWorkspace` on `activeWorkspaceId` | Same helpers keyed on `activeWorkspaceId` | Exact parity |

- **NFR impacts (`knowledge-base/engineering/architecture/nfr-register.md`):** Strengthens tenant isolation & data confidentiality on API Routes (`api` -> `supabase` link); no NFR tier regresses.

## Open Code-Review Overlap

None. (Queried `gh issue list --label code-review --state open --limit 200` and searched all issue bodies for `detect-installation`, `resolve-installation-id-for-workspace`, `repo-connect-responses`, `workspace-resolver`, `api/repo/status`, and `repo-status-health-snapshot`: zero matches.)

## User-Brand Impact

- **If this lands broken, the user experiences:** An authorized multi-workspace owner or Segment B design partner who disconnects their active workspace and opens `/connect-repo` is falsely locked out on the Beta Tester refusal screen (`"Repo connection isn't available for your account yet"`, prompting them to apply or uninstall the GitHub App) instead of seeing their bound org repositories — or has an auto-detected personal installation written to or read from the wrong workspace, stranding reconnect and Start Fresh.
- **If this leaks, the user's data/workflow is exposed via:** Cross-tenant or confused-deputy credential/metadata mis-attribution across the user-to-workspace boundary: reading a workspace's `github_installation_id` or `repo_url`/`repo_error` via `serviceClient` without verified active-workspace membership, or allowing a non-owner member of a shared workspace to overwrite that workspace's `github_installation_id` grant with their own personal installation.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Touches `workspaces.github_installation_id` (a GitHub App repository write-access token grant) and cross-tenant workspace resolution (`resolveActiveWorkspace` + `serviceClient` queries), matching ADR-044's declared `single-user incident` threshold; a single mis-routed credential write or cross-tenant metadata leak is a brand-survival incident.

## Observability

```yaml
liveness_signal:
  what: "web-platform HTTP /health endpoint returning status=ok with supabase=connected and sentry=configured"
  cadence: "60s (Better Stack uptime monitor) and per-deploy canary"
  alert_target: "operator email + Sentry web-platform project issue inbox"
  configured_in: "apps/web-platform/server/index.ts (delegating to apps/web-platform/server/health.ts)"

error_reporting:
  destination: "Sentry project web-platform via SENTRY_DSN (EU ingest)"
  fail_loud: "HTTP 503 on resolveActiveWorkspace membership-probe db-error (mirrored via feature=workspace-resolver op=resolveActiveWorkspace.membership-probe); HTTP 500 on is_workspace_owner RPC error (mirrored via reportSilentFallback feature=repo-detect op=is-workspace-owner with pg_code tag); HTTP 403 on non-owner; HTTP 200 installed:false reason:installation_not_bound on unbound active-workspace install; indeterminate binding check mirrored via feature=repo-detect op=caller-write-indeterminate"

failure_modes:
  - mode: "resolveActiveWorkspace membership probe fails transiently (DB error) on detect-installation or status"
    detection: "Layer 2 (Pino -> Sentry mirror via reportSilentFallback feature=workspace-resolver op=resolveActiveWorkspace.membership-probe) + Layer 3 (Vector journald warn+ shipper, infra/vector.toml) + Layer 5 (Sentry release context)"
    alert_route: "Sentry web-platform project issue inbox (feature=workspace-resolver; no dedicated Terraform sentry_alert rule in issue-alerts.tf)"
  - mode: "is_workspace_owner RPC fails (DB outage or grant drift, e.g. wrong client lacking authenticated EXECUTE grant)"
    detection: "Layer 2 (reportSilentFallback feature=repo-detect op=is-workspace-owner, which emits pino logger.error internally with userIdHash and pg_code tag) + Layer 3 (Vector journald warn+ shipper, infra/vector.toml) + Layer 5 (Sentry release context)"
    alert_route: "Sentry web-platform project issue inbox (feature=repo-detect op=is-workspace-owner; no dedicated Terraform sentry_alert rule in issue-alerts.tf)"
  - mode: "G1 installation-write binding refusal on active workspace (unbound, no-write, not-visible, or other-installation)"
    detection: "Layer 2 (logRepoConnectRefusal warn carrying route/outcome/userIdHash) + Layer 3 (Vector journald warn+ shipper, infra/vector.toml); stored-unbound short-circuit returns clean fail-closed JSON without emitting an error event"
    alert_route: "Expected fail-closed refusal (non-paging); operator queryable via Sentry breadcrumbs and Vector-shipped pino warn logs"
  - mode: "Auto-detect write to active workspace fails or races with concurrent setup"
    detection: "Layer 2 (writeRepoColsToWorkspace reportSilentFallback feature=workspace-repo-write op=write-to-workspace on DB error; debug log on expected conditional match race returning bound:false) + Layer 3 (Vector journald warn+ shipper on DB error) + Layer 5 (Sentry release context)"
    alert_route: "Sentry web-platform project issue inbox (feature=workspace-repo-write; no dedicated Terraform sentry_alert rule in issue-alerts.tf)"

logs:
  where: "Docker container stdout (pino JSON) shipped via Vector journald shipper (Layer 3, infra/vector.toml, level >= warn) and mirrored to Sentry breadcrumbs on warn/error (Layer 2)"
  retention: "Sentry 90d event retention; container/journald local ring buffer"

discoverability_test:
  command: curl -sS --max-time 10 https://app.soleur.ai/health
  expected_output: '"sentry":"configured"'
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14515] POST /api/repo/detect-installation ... should inspect the caller's active workspace rather than unconditionally reading the solo workspace's github_installation_id." | Proposed Solution §1 (`apps/web-platform/app/api/repo/detect-installation/route.ts` active-workspace read + write + tests) | mapped |
| 2 | "[issue #14515] (and any sibling repo-connect read/write site still keying on userId as workspace id)" | Research Insights §Exhaustive Sibling Repo-Connect Audit + Proposed Solution §2 (`apps/web-platform/app/api/repo/status/route.ts` membership-verified active workspace + tests) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/app/api/repo/detect-installation/route.ts` — resolve `activeWorkspaceId` via `resolveActiveWorkspace` and key `resolveInstallationIdForWorkspace` on `activeWorkspaceId` | "POST /api/repo/detect-installation ... should inspect the caller's active workspace rather than unconditionally reading the solo workspace's github_installation_id" (ask 1) | asked |
| `apps/web-platform/app/api/repo/detect-installation/route.ts` — key `decideInstallationWriteForWorkspace` and `writeRepoColsToWorkspace` on `activeWorkspaceId` | "any sibling repo-connect read/write site still keying on userId as workspace id" (ask 2) | asked |
| `apps/web-platform/app/api/repo/detect-installation/route.ts` — upfront `is_workspace_owner` gate (500/403) + fail-closed 503 on `resolveActiveWorkspace` `db-error` | — | inferred — justification: safety requirement (CTO ruling T1/T3, CPO condition C1): without upfront `is_workspace_owner`, switching `detect-installation` to `activeWorkspaceId` lets a non-owner team member read/overwrite the team workspace's `github_installation_id` grant (single-user incident); matches `create`/`install`/`setup`/`disconnect` parity. |
| `apps/web-platform/app/api/repo/status/route.ts` — upgrade `resolveCurrentWorkspaceId` to `resolveActiveWorkspace` (503 on `db-error`) and thread `activeWorkspaceId` into `resolveActiveWorkspacePath` | — | inferred — justification: safety requirement (CTO ruling T2): sibling `/api/repo/*` audit confirmed a live cross-tenant read leak where `status/route.ts:32` reads `workspaces` via RLS-bypassing `serviceClient` without verifying `workspace_members`, and splits brain with line 68's `resolveActiveWorkspacePath`. |
| `apps/web-platform/test/detect-installation-fallback.test.ts` & `apps/web-platform/test/repo-status-health-snapshot.test.ts` | — | inferred — justification: TDD contract (`cq-write-failing-tests-before`) required to cover asks 1–2 and the security boundaries above. |

### Split Assessment

- Subsystems touched: 1 — `apps/web-platform`
- Planned files: 4 | Estimated changed lines: ~280
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] `POST /api/repo/detect-installation` (`apps/web-platform/app/api/repo/detect-installation/route.ts`) instantiates cookie-scoped `supabase = await createClient()` after auth (`verifiedUserId`) and rate-limit (`repoBindRateLimited`), resolves `activeWorkspaceId` via `resolveActiveWorkspace(userId, supabase)` (returning HTTP 503 on `!activeResolution.ok`), and enforces `supabase.rpc("is_workspace_owner", { p_workspace_id: activeWorkspaceId, p_user_id: userId })` (returning HTTP 500 + `reportSilentFallback` with `feature: "repo-detect", op: "is-workspace-owner"` — without a duplicate `logger.error` — on `ownerRes.error`, and HTTP 403 when `ownerRes.data !== true`) BEFORE calling `createServiceClient()`, reading `workspaces`, calling GitHub, or writing.
- [ ] `POST /api/repo/detect-installation` passes `activeWorkspaceId` (never hardcoded `userId`) to `resolveInstallationIdForWorkspace`, `decideInstallationWriteForWorkspace` (`workspaceId: activeWorkspaceId`, keeping `userId` as caller identity), and both `writeRepoColsToWorkspace` calls (`no-repo` and `write` arms).
- [ ] A multi-workspace owner whose non-solo active workspace is disconnected (`github_installation_id: null, repo_url: null`) and whose solo workspace still holds an unbound `github_installation_id` (and/or another `repo_url`) receives `{ installed: true, repos: [...] }` (and writes the bound detected installation to `activeWorkspaceId`) instead of `{ installed: false, reason: "installation_not_bound" }`.
- [ ] An active workspace (solo or non-solo) that itself holds an unbound `github_installation_id`, or has zero bound reachable installations, still returns `{ installed: false, reason: "installation_not_bound" }` with zero writes (preserving ADR-350 fail-closed binding enforcement).
- [ ] `GET /api/repo/status` (`apps/web-platform/app/api/repo/status/route.ts`) resolves `activeWorkspaceId` via `resolveActiveWorkspace(userId, serviceClient)` (returning HTTP 503 on `!activeResolution.ok`, logging `resetFromClaim` when set) and passes `activeWorkspaceId` as the 3rd argument (`preResolvedActiveWorkspaceId`) to `resolveActiveWorkspacePath(userId, serviceClient, activeWorkspaceId)`.
- [ ] All unit tests in `apps/web-platform/test/detect-installation-fallback.test.ts` (including workspace-ID-keyed `.eq("id", ...)` mocks across all 3 `describe` blocks) and `apps/web-platform/test/repo-status-health-snapshot.test.ts` pass, plus existing census and client tests (`test/workspace-repo-writer-census.test.ts`, `test/github-app-kind-isolation.test.ts`, `test/server/route-getuser-census.test.ts`, `test/connect-repo-not-bound-state.test.tsx`, `test/connect-repo-page.test.tsx`, `test/components/repo/use-reconnect.test.tsx`).
- [ ] TypeScript type-check, lint, and Next.js route validation pass in `apps/web-platform` (`npx next typegen && npx tsc --noEmit`, `npm run lint`, and `npm run build` verifying `cq-nextjs-route-files-http-only-exports`).

## Domain Review

**Domains relevant:** Engineering, Product, Legal

### Engineering (CTO)

**Status:** reviewed (binding rulings recorded in `decision-challenges.md`)
**Assessment:** Ruled Option C for T1 (upfront `resolveActiveWorkspace` 503 + `is_workspace_owner` 500/403 + active-workspace read/write parity with `create`/`install`/`setup`/`disconnect`), Option 2 for T2 (fix confirmed `GET /api/repo/status` cross-tenant `serviceClient` stale-claim read leak + thread `activeWorkspaceId`), and Option 1 for T3 (`createClient()` after rate-limit + `reportSilentFallback` on `ownerRes.error`).

### Product (CPO)

**Status:** reviewed (plan-time `single-user incident` sign-off APPROVED with conditions C1 & C2, both satisfied in Proposed Solution)
**Assessment:** Direct prerequisite fix for Phase 4: Validate + Scale (#13980 Wave 3B / ADR-350 Customer GitHub App cutover). Soft-freeze compliant (bug fix on existing multi-workspace ownership/auth flow). Signed off on `Brand-survival threshold: single-user incident` and worst-case user impact framing. Confirmed backend-only fix — no copy, layout, or `.pen` wireframe changes needed.

### Legal (GDPR Gate)

**Status:** reviewed (Phase 2.7 advisory `soleur:gdpr-gate`)
**Assessment:** Zero GDPR v1 findings (no schema/vendor/Art. 9 changes); Art. 32(1)(b) tenant-isolation posture strictly strengthened. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` if scope expands to schema or legal copy.

### Product/UX Gate

Product/UX Gate tier: **NONE** (backend-only API bug fix; zero files matching `plugins/soleur/skills/brainstorm/references/ui-surface-terms.md` globs; CPO confirmed existing UI states in `connect-repo/page.tsx` and `failed-state.tsx` match the response contract unchanged; no `.pen` wireframe required).

## Test Scenarios

All scenarios are `unit` layer (lowest layer exercising the exact route contracts deterministically with mocked Supabase/GitHub boundaries; synthetic UUIDs used for new multi-workspace fixtures):

1. **Regression — multi-workspace owner on disconnected non-solo active workspace (`unit`, `detect-installation-fallback.test.ts`):**
   - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "00000000-0000-4000-8000-000000000456" }`, `is_workspace_owner` returns `true`, `resolveInstallationIdForWorkspace("00000000-0000-4000-8000-000000000456", svc)` returns `null` (while solo `"user-123"` holds an unbound install ID and a `repo_url`), `00000000-0000-4000-8000-000000000456` has `repo_url: null`, and `findInstallationForLogin` returns a bound installation `5555` whose ownership verifies,
   - When `POST /api/repo/detect-installation` runs,
   - Then it calls `resolveInstallationIdForWorkspace("00000000-0000-4000-8000-000000000456", ...)`, queries `workspaces.eq("id", "00000000-0000-4000-8000-000000000456")`, calls `writeRepoColsToWorkspace(svc, "00000000-0000-4000-8000-000000000456", { github_installation_id: 5555 }, { match: { repo_url: null } })`, never passes `"user-123"` as `workspaceId`, and returns HTTP 200 `{ installed: true, repos: [...] }`.
2. **Regression — active non-solo workspace with unbound stored installation still refuses (`unit`, `detect-installation-fallback.test.ts`):**
   - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "00000000-0000-4000-8000-000000000456" }`, `is_workspace_owner` returns `true`, `resolveInstallationIdForWorkspace("00000000-0000-4000-8000-000000000456", svc)` returns `9001`, and `assertCustomerInstallationBound(9001)` rejects with `InstallationNotBoundError`,
   - When `POST /api/repo/detect-installation` runs,
   - Then it returns HTTP 200 `{ installed: false, reason: "installation_not_bound" }` with zero writes and zero repo listings.
3. **Regression — G1 existing-repo check & write target active non-solo workspace (`unit`, `detect-installation-fallback.test.ts`):**
   - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "00000000-0000-4000-8000-000000000456" }`, `is_workspace_owner` returns `true`, `00000000-0000-4000-8000-000000000456` has `repo_url: "https://github.com/synthetic-org/team-repo"` while solo `"user-123"` has `repo_url: "https://github.com/other/solo-repo"`, and `resolveOwningInstallationForRepoDetailed` returns `{ outcome: "owned", installId: 5555 }`,
   - When `POST /api/repo/detect-installation` runs,
   - Then `workspaces.select("repo_url").eq("id", ...)` filters strictly on `"00000000-0000-4000-8000-000000000456"` (returning `"https://github.com/synthetic-org/team-repo"`), `resolveOwningInstallationForRepoDetailed` checks `synthetic-org/team-repo`, and `writeRepoColsToWorkspace` writes `{ github_installation_id: 5555 }` to `"00000000-0000-4000-8000-000000000456"` with `{ match: { repo_url: "https://github.com/synthetic-org/team-repo" } }`.
4. **Security — non-owner member rejected upfront with 403 (`unit`, `detect-installation-fallback.test.ts`):**
   - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "00000000-0000-4000-8000-000000000456" }` and `is_workspace_owner` returns `{ data: false, error: null }`,
   - When `POST /api/repo/detect-installation` runs,
   - Then it returns HTTP 403 `{ error: "Only the workspace owner can connect a repository." }` and never calls `createServiceClient`, `resolveInstallationIdForWorkspace`, `findInstallationForLogin`, or `writeRepoColsToWorkspace`.
5. **Fail-closed — `resolveActiveWorkspace` `db-error` returns 503 (`unit`, `detect-installation-fallback.test.ts`):**
   - Given `resolveActiveWorkspace` returns `{ ok: false, reason: "db-error" }`,
   - When `POST /api/repo/detect-installation` runs,
   - Then it returns HTTP 503 `{ error: "Could not resolve your active workspace. Please retry." }` and never calls `is_workspace_owner`, `createServiceClient`, `resolveInstallationIdForWorkspace`, or `writeRepoColsToWorkspace`.
6. **Fail-closed — `is_workspace_owner` RPC error returns 500 + Sentry mirror (`unit`, `detect-installation-fallback.test.ts`):**
   - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "00000000-0000-4000-8000-000000000456" }` and `is_workspace_owner` returns `{ data: null, error: { code: "42501", message: "permission denied" } }`,
   - When `POST /api/repo/detect-installation` runs,
   - Then it returns HTTP 500, calls `reportSilentFallback` once with `{ feature: "repo-detect", op: "is-workspace-owner", extra: { userId: "user-123", workspaceId: "00000000-0000-4000-8000-000000000456" } }`, and never calls `createServiceClient`, `resolveInstallationIdForWorkspace`, or `writeRepoColsToWorkspace`.
7. **Edge case — stale team claim reset to solo (`unit`, `detect-installation-fallback.test.ts`):**
   - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "user-123", resetFromClaim: "00000000-0000-4000-8000-000000000999" }` and `is_workspace_owner("user-123", "user-123")` returns `true`,
   - When `POST /api/repo/detect-installation` runs,
   - Then it logs the stale-claim reset and operates strictly on `"user-123"`, never `"00000000-0000-4000-8000-000000000999"`.
8. **Rate-limit ordering invariant (`unit`, `detect-installation-fallback.test.ts`):**
   - Given the caller has exhausted the 5-request rate limit,
   - When a 6th `POST /api/repo/detect-installation` arrives,
   - Then it returns HTTP 429 and never calls `resolveActiveWorkspace`, `is_workspace_owner`, `createServiceClient`, or `resolveInstallationIdForWorkspace`.
9. **Sibling regression — `GET /api/repo/status` uses membership-verified `resolveActiveWorkspace` and threads `activeWorkspaceId` (`unit`, `repo-status-health-snapshot.test.ts`):**
   - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "00000000-0000-4000-8000-000000000456" }`,
   - When `GET /api/repo/status` runs for a `ready` workspace,
   - Then it queries `workspaces` with `.eq("id", "00000000-0000-4000-8000-000000000456")` AND invokes `resolveActiveWorkspacePath("user-123", expect.anything(), "00000000-0000-4000-8000-000000000456")`.
10. **Sibling fail-closed — `GET /api/repo/status` returns 503 on `resolveActiveWorkspace` `db-error` (`unit`, `repo-status-health-snapshot.test.ts`):**
    - Given `resolveActiveWorkspace` returns `{ ok: false, reason: "db-error" }`,
    - When `GET /api/repo/status` runs,
    - Then it returns HTTP 503 and never queries `workspaces` or `users`.
11. **Sibling security — `GET /api/repo/status` stale team claim resets to solo (`unit`, `repo-status-health-snapshot.test.ts`):**
    - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "user-123", resetFromClaim: "00000000-0000-4000-8000-000000000999" }`,
    - When `GET /api/repo/status` runs,
    - Then it queries `workspaces` with `.eq("id", "user-123")` (never `"00000000-0000-4000-8000-000000000999"`) and threads `"user-123"` into `resolveActiveWorkspacePath`.
12. **Regression — active non-solo workspace holds a BOUND stored installation while solo holds an UNBOUND installation (`unit`, `detect-installation-fallback.test.ts`):**
    - Given `resolveActiveWorkspace` returns `{ ok: true, workspaceId: "00000000-0000-4000-8000-000000000456" }`, `resolveInstallationIdForWorkspace("00000000-0000-4000-8000-000000000456", svc)` returns `5555` (bound), `resolveReachableInstallationIds` returns `[9001, 5555]`, and `filterBoundInstallationIds` returns `[5555]`,
    - When `POST /api/repo/detect-installation` runs,
    - Then it returns HTTP 200 `{ installed: true, repos: [...] }` (NOT `installation_not_bound`), and never calls `resolveInstallationIdForWorkspace("user-123", ...)`.
13. **Edge case — concurrent setup race on non-solo active workspace (`unit`, `detect-installation-fallback.test.ts`):**
    - Given `resolveActiveWorkspace` returns `"00000000-0000-4000-8000-000000000456"` and `writeRepoColsToWorkspace` returns `{ written: false }` (tested for both `no-repo` `{ match: { repo_url: null } }` and `write` `{ match: { repo_url } }` arms),
    - When `POST /api/repo/detect-installation` runs,
    - Then it returns HTTP 200 `{ installed: true, repos: [...], bound: false }` targeting `"00000000-0000-4000-8000-000000000456"`.
14. **Edge case — G1 refusal & `InstallationNotBoundError` on write target active non-solo workspace (`unit`, `detect-installation-fallback.test.ts`):**
    - Given `resolveActiveWorkspace` returns `"00000000-0000-4000-8000-000000000456"` and `writeRepoColsToWorkspace` throws `InstallationNotBoundError`,
    - When `POST /api/repo/detect-installation` runs,
    - Then it returns HTTP 200 `{ installed: false, reason: "installation_not_bound" }` having targeted `"00000000-0000-4000-8000-000000000456"`.
15. **Security — explicit `authenticated` vs `service_role` client boundary (`unit`, `detect-installation-fallback.test.ts`):**
    - Given `createServiceClient()` mock omits `.rpc` and `createClient()` mock exposes `rpc: mockRpc`,
    - When `POST /api/repo/detect-installation` runs for `"00000000-0000-4000-8000-000000000456"`,
    - Then `mockRpc` is invoked with `("is_workspace_owner", { p_workspace_id: "00000000-0000-4000-8000-000000000456", p_user_id: "user-123" })`.
16. **Rate-limit 429 ordering with `x-soleur-auth-user-id` header (`unit`, `detect-installation-fallback.test.ts`):**
    - Given requests carry `x-soleur-auth-user-id: "user-123"` and the 5-request limit is exhausted,
    - When the 6th request arrives,
    - Then it returns HTTP 429 with `Retry-After: 60` and calls `createClient`, `resolveActiveWorkspace`, `is_workspace_owner`, `createServiceClient`, and `resolveInstallationIdForWorkspace` zero times.
17. **Sibling edge case — `GET /api/repo/status` non-`ready` (`error`) on non-solo active workspace (`unit`, `repo-status-health-snapshot.test.ts`):**
    - Given `resolveActiveWorkspace` returns `"00000000-0000-4000-8000-000000000456"` and `workspaces` returns `{ repo_status: "error", repo_error: JSON.stringify({ code: "CLONE_FAILED", message: "clone failed" }) }`,
    - When `GET /api/repo/status` runs,
    - Then it queries `.eq("id", "00000000-0000-4000-8000-000000000456")`, returns parsed `{ errorMessage: "clone failed", errorCode: "CLONE_FAILED", hasKnowledgeBase: false }`, and never calls `resolveActiveWorkspacePath`.

## Success Metrics

- Multi-workspace owners who disconnect a non-solo active workspace and open `/connect-repo` reach `select_project` with their bound org repositories instead of the Beta Tester refusal screen.
- Zero `workspaces.github_installation_id` reads or writes keyed on bare `userId` remain across all 8 routes under `apps/web-platform/app/api/repo/**`.
- Zero unverified `serviceClient` `workspaces` reads remain in `apps/web-platform/app/api/repo/status/route.ts`.
- All targeted unit, census, typecheck, lint, and build checks pass.

## Dependencies & Risks

- **Risk: `is_workspace_owner` invoked on `serviceClient` instead of `createClient()`.** `098_workspace_logos.sql:91-94` explicitly revokes `EXECUTE` from `service_role`. Mitigation: instantiate `const supabase = await createClient()` and call `supabase.rpc("is_workspace_owner", ...)` directly (matching `create`/`install`/`setup`/`disconnect`), structurally enforced by Scenario 15 (`createServiceClient()` mock has no `.rpc`).
- **Risk: Rate-limit test regression.** Existing rate-limit test in `detect-installation-fallback.test.ts` asserts zero post-limiter service/DB calls on 429. Mitigation: place `await createClient()`, `resolveActiveWorkspace`, and `is_workspace_owner` strictly AFTER `if (repoBindRateLimited("detect", userId))` (verified by Scenarios 8 & 16).
- **Risk: Existing `detect-installation-fallback.test.ts` tests break on new unmocked calls or pass vacuously on `.eq()`.** Mitigation: mock `@/server/workspace-resolver` and `createClient().rpc` across all three `describe` blocks' `beforeEach` hooks via a shared helper, and key `setupTableRoutes`'s `workspaces` mock on `.eq("id", val)` rather than ignoring the argument.
- **Risk: `ownerRes.error` double-logging / `#8629` Sentry dedup collision.** Mitigation: call `reportSilentFallback(ownerRes.error, ...)` alone (it calls `logger.error` internally with `userIdHash` and `pg_code`).
- **Accepted residuals (verified P2 in deepen-plan tri-lens review):**
  - *TOCTOU window across external GitHub awaits (`S1`):* Upfront `is_workspace_owner` runs before external GitHub API calls (`<=20s`), matching `setup/route.ts` precedent; narrow window if a co-owner revokes ownership mid-request.
  - *Concurrent `POST /api/repo/install` vs `detect-installation` `no-repo` write (`D1`):* Retaining `{ match: { repo_url: null } }` preserves existing test assertions; any subsequent `POST /api/repo/setup` authoritatively writes the chosen repo's owning installation ID onto `workspaces.github_installation_id`.

## References & Research

- Issue: #14515 (Ref #13980, PR #14324)
- ADRs: `knowledge-base/engineering/architecture/decisions/ADR-044-workspace-repo-ownership.md`, `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`
- Precedent routes: `apps/web-platform/app/api/repo/create/route.ts:85-122`, `apps/web-platform/app/api/repo/install/route.ts:119-166`, `apps/web-platform/app/api/repo/setup/route.ts:85-126`, `apps/web-platform/app/api/repo/disconnect/route.ts:59-99`
- Ownership RPC grant: `apps/web-platform/supabase/migrations/098_workspace_logos.sql:67-94`
- Observability helper: `apps/web-platform/server/observability.ts:215-260`
- Decision challenges: `knowledge-base/project/specs/feat-one-shot-14515-detect-installation-active-workspace/decision-challenges.md`
