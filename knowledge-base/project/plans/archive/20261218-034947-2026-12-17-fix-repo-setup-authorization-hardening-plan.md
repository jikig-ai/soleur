---
title: "fix(repo): authorization hardening on the repo-setup path"
date: 2026-12-17
slug: fix-repo-setup-authorization-hardening
branch: fix-repo-setup-write-permission
issue: 13980
closes: none
pr: 14353
type: fix
priority: p1
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# fix(repo): authorization hardening on the repo-setup path

## Enhancement Summary

**Deepened on:** 2026-12-17.

**Sections enhanced:** 14. They are Overview, Research Reconciliation, Research Insights, GitHub helpers, Installation ownership, Reachable set and resolver, Setup route, Create route, Detect and install writes (new), Cron backfill, Client, Re-check script, Attack Surface, Observability, Guard Contract, Acceptance Criteria and Test Scenarios.

**Agents used.**

- Plan review: typescript-reviewer, code-simplicity-reviewer, architecture-strategist, spec-flow-analyzer, cpo, cmo, ux-design-lead, and cto (devex).
- Deepen: security-sentinel, test-design-reviewer, observability-coverage-reviewer, user-impact-reviewer, and a verify-the-negative sweep (general-purpose).
- CTO rulings rounds 3 and 4: R1-R16 and G1-G10.

### Key Improvements

1. **Binding completed outside the resolver (G1).** The detect and install routes could fill in `github_installation_id` on a workspace that already had a `repo_url`, and that completed a binding with no write check. Both routes now write only when the resolver returns `owned` for the same id. P1 is widened to "every write that leaves both columns non-null".
2. **Installation reachability decided by direct check (G3).** The resolver now checks whether the installation it found is reachable on its own terms: workspace membership, a personal account, or org membership. It no longer relies on a set that the login lookup builds while silently dropping GitHub faults. That removes most false refusals during GitHub faults (a fault in the org-membership probe is still refused; see Reachable set and resolver, Resolver steps (G3), step 3) and the response difference that depended on which repository was asked about.
3. **Fail-closed paths now hold end to end:**
   - `githubFetch` honours a caller signal, so the 20-second deadline actually applies.
   - `writeRepoColsToWorkspace` takes a match condition, so the conditional writes can be expressed.
   - The create route gets the owner gate (G4).
   - Redirects and logins with underscores are handled (G6, G7).
   - One strict parser covers owner and repo (G5).
4. **Observability.** The new `reportSilentFallback` calls use the message path, so Sentry tags survive. The cron skip arm is retagged and fingerprinted per reason. The folded cron signal runs in a memoized step. Each inconclusive answer carries a `stage` tag. The re-check checks App authentication before it starts.
5. **Tests.**
   - The deadline is tested without relying on fake timers to fire `AbortSignal.timeout`.
   - Fixtures move to the `test/fixtures/github` loader.
   - Each "no mint" assertion gets a positive control.
   - Fixture ids differ, which proves the authorized id is the one written.
   - The guard deny-list now also catches dynamic imports, `.call`/`.apply` and `Reflect`.
   - The re-check runs in-process through `main()`.

### New Considerations Discovered

- Response latency can still tell "not covered" apart from "covered, no write". That is recorded as an accepted residual (G8). Detect and the repos route already list every repository name the caller can reach.
- A refusal shown on the settings card does not survive a reload. That is accepted (G2b), because one more request reproduces it.
- Login-rename false refusals on Start Fresh stay with #14333 (G9).
- No existing script combines `tsx` with `@/` imports under doppler. The re-check runs on `bun`, following `byok-grant.ts` (G10).

## Overview

This follows the identity hardening merged in #14329 (squash `3a4a372d00`) and extends it to the repo-connect surface of `apps/web-platform`. The CTO agent ruled D1, D2 and D3 before planning, then refined them in rulings F1-F14, R1-R16 and G1-G10. Every ruling is recorded in `knowledge-base/project/specs/fix-repo-setup-write-permission/decision-challenges.md`.

- **D1 (F1, F2, F3, F10, R2, R5, G1, G3).** A repository can be bound to a workspace only when all four conditions hold:
  - GitHub names the installation of the App that covers the repository.
  - That installation is not suspended.
  - The binding user can reach it: through workspace membership, because it is their personal account, or because they are a member of its org.
  - The binding user's GitHub account has `admin` or `write` permission on the repository.

  `resolveOwningInstallationForRepoDetailed` decides this, and its `callerLogin` argument is required. Every path that can leave `repo_url` and `github_installation_id` both non-null goes through it: the setup route, the workspace-sync-health backfill, and the detect and install routes. Logins are always read through `resolveGithubLoginForUser`. The setup route's stored-install fallback is removed.
- **D2 (F5, F6, R6).** `verifyInstallationOwnership` changes in four ways:
  - It rejects suspended installations.
  - The installation-token mint stays inside its error handling.
  - It reuses the retrying membership probe.
  - Every refusal returns one shared body, and every upstream fault returns one shared body. The reason goes only to the server log.

  The per-repo permission check from D2 is enforced where bindings are written (F5).
- **D3 (F4).** The setup route resolves the caller's GitHub login through `resolveGithubLoginForUser`, as the install route does. The create route does the same.
- **F12, R9, R13, G4.** Start Fresh's create route runs the workspace-owner gate first. It then checks that the caller will be able to connect what it creates: on a personal installation the caller must be the account, and on an organization installation the caller must be an active org admin.
- **F11, R7, R8, G2a.** The client changes stick to copy and to states that already exist:
  - One copy entry covers the new refusal code, worded for both connect and create.
  - The settings reconnect card shows that refusal.
  - A detect answer of `bound:false` sends the user from reconnect to `/connect-repo`.
  - The identity-required response routes to the existing GitHub sign-in state.
  - A failed install callback clears any stored create intent.
- **R3, G10.** Every GitHub check in a request shares one 20-second deadline, carried by a `signal` that `githubFetch` now honours.
- **Post-deploy (F8, F14, R1, R10, G10).** A committed read-only `bun` script runs the shipped resolver against every existing production repo binding. Nothing is written, whatever the outcome.

Ref #13980. This PR must merge before draft PR #14324 is marked ready. #14324 then rebases over it, following "#14324 rebase contract".

**Public-repo wording.** Everything this PR produces uses neutral wording ("authorization hardening on the repo-setup path") and never explains how the previous check behaved. That covers code comments, test names, commit messages, the PR body, issues, ADR text, learnings and this plan. No artifact prints the account ids, installation ids, logins or repository URLs of real users. AC-P13 checks this.

PR body summary (neutral, from the CMO review): "Authorization hardening on the repo-setup path.
Connecting or creating a repository now requires that your GitHub account can make changes to it, and
the connect page explains a refusal instead of suggesting a retry. Adds a read-only post-deploy
verification script. Ref #13980."

## Research Reconciliation — Brief vs. Codebase

| Brief claim | Reality | Plan response |
|---|---|---|
| D2: `verifyInstallationOwnership` should "check per-repo permission" | Neither caller has a repository at the point of verification. | F5: the per-repo check runs at the binding sites. Row F5a. |
| D1: change `reachable-installations.ts` | The resolver is shared by setup and by cron arm-1. Detect and install can also complete a binding (G1). | F2, R5 and G1: every path that completes a binding uses the resolver. |
| The resolver's read probe identifies the owning installation | A read probe cannot tell which installation covers a repository. | F10: ask GitHub for the covering installation, then run one write check. |
| The reachable set is complete | `findInstallationForLogin` swallows GitHub faults and reads only the first 100 installations and the first matching org. `resolveReachableInstallationIds` swallows DB faults. | G3: reachability of the found installation is checked directly. A DB fault means "inconclusive". The empty-set pre-check uses a Detailed login lookup that reports faults. |
| Setup resolves only through the reachable set | Setup has a stored-installation fallback. | F3: the fallback is removed. |
| `/api/repo/create` binds nothing itself | Start Fresh creates the repo and then calls setup. Create has no owner gate. | F12 and G4: create gets the pre-create check and the owner gate. |
| `getInstallationAccount` is used by `createRepo` | It is also used by `verifyInstallationOwnership` and `server/cc-effective-installation.ts`. | Its behaviour stays as it is. The new checks read `getInstallationDetails`. |
| The cron and setup read the login the same way, and parse owner/repo the same way | The cron reads `users.github_username` and strips any host. Setup uses a strict github.com regex. | R5 and G5: one login resolver, and one strict parser in `server/github-repo-parse.ts`. |
| `githubFetch` can take a caller deadline | `githubFetch` overwrites `signal` with its own timeout. | G10: an optional `signal` is combined with the timeout through `AbortSignal.any`. |
| The cron write can be made conditional | `writeRepoColsToWorkspace` has no condition and reports any 0-row write to Sentry. | G10: add `opts.match`. A 0-row write under a match counts as an expected race. |
| Only migration 081 writes these columns in SQL | One-shot backfills 080, 110 and 163 also write them. 081 only clears. | The Attack Surface section carries a migration census. |
| ADR-044's "Existence-oracle residual" relies on installation-level access | D1 changes that premise. | The ADR-044 amendment ships in this PR. |

## Research Insights

**Premise Validation.**

- #13980 (the Segment B epic) is open.
- #14324 is an open draft. Its branch holds only the plan and spec, and it lands after this PR.
- #14353 is this branch's draft PR.
- #14329 merged on 2026-12-17, and `3a4a372d00` is an ancestor of HEAD.
- Every cited path exists on `origin/main`.
- Collision pre-check: no open PR duplicates this work.
- #14333 (binding by numeric account id, p3) is the removal path for F13 and G9.

**Property List (Phase 0.6b).**

- P1. A repository is bound to a workspace only when the binding user's GitHub account can write to it, the covering installation is not suspended, and that installation is reachable by the binding user. "Bound" means any write that leaves `repo_url` and `github_installation_id` both non-null.
- P2. An inconclusive GitHub or DB answer never produces a binding and never reads as "no access". The caller gets a retryable 503 or a cron transient.
- P3. A setup or create refusal never reveals, through its body or status, whether a private repository exists inside an installation the caller can reach. Timing is an accepted residual (G8).
- P4. `verifyInstallationOwnership` refuses suspended installations, never throws out to its caller, and returns refusals that cannot be told apart.
- P5. A degraded identity read on the setup and create paths fails closed with a 5xx.
- P6. Start Fresh never creates a repository that the same flow then refuses to connect.
- P7. A refused user sees copy that says what to do on the connect-repo page and the settings card. No reconnect surface loops silently.
- P8. Existing production bindings are verified after deploy without any write. No per-binding detail reaches a public surface, a terminal, a log or Sentry.

**Cut List (Phase 0.6b, plan review, deepen).**

| Mechanism | Why it is cut | Outcome |
|---|---|---|
| Stored-install fallback | The installation is already in the probed set | removed (F3) |
| Per-repo permission check inside `verifyInstallationOwnership` | Its callers have no repository | cut (F5) |
| Per-installation read-probe sweep | It cannot identify the covering installation | replaced by the covering-installation lookup (F10) |
| Membership in a precomputed reachable set as the reachability test | The set silently drops GitHub faults | replaced by a direct reachability check (G3) |
| Returned `VerifyResult.reason` | No caller reads it | logged internally (R6) |
| Script-level re-runs per binding, and the `child_process` repo-toplevel check | No longer needed | replaced by one whole-script re-run and a check under `os.tmpdir()` (R1, R10) |
| Guard rooting analysis | The deny-by-name check covers it | replaced by deny-by-name (R11) |
| Separate `live-reads.md` | Fixtures go in the `test/fixtures/github` loader | dropped (R15) |
| Distinct create-refusal and 503 codes; FU-4, FU-6, FU-7 | Not needed | rejected (R8, R14, R16) |
| Persisted refusal code in `repo_error` | The clone pipeline reads that column | accepted reload limitation (G2b) |
| `provider_id` comparison on the personal create check | Deferred | stays with #14333 (G9) |
| Equalized refusal latency | Adds about 3 s to every refusal | residual recorded (G8) |
| Write check on the listing routes | Listing binds nothing | out of scope (F9) |
| App-granted write after Start Fresh | ADR-350 forbids it | rejected |

**Relevant files (all under `apps/web-platform/`).**

- `app/api/repo/setup/route.ts` contains:
  - the identity read (`resolveGithubLogin` today);
  - the URL regex, which already rejects malformed URLs with a 400, so `ownerRepoMatch` is not null after it;
  - the reachable set and the resolver;
  - the `// Degraded-probe fallback` block;
  - the `isWorkspaceBeingReaped` guard;
  - the cloning flip with `.neq("repo_status","cloning")`.
- `server/reachable-installations.ts` defines `resolveReachableInstallationIds`, which has three swallow paths, and `resolveOwningInstallationForRepoDetailed` with its wrapper.
- `server/github-app.ts` contains:
  - `createAppJwt` (private);
  - `generateInstallationToken`, which keeps a module cache and retries a 401;
  - `getInstallationAccount`, called by `verifyInstallationOwnership`, `createRepo` and `cc-effective-installation.ts`;
  - `verifyInstallationOwnership`, `findInstallationForLogin` and `findOrgInstallationForUser`, the latter reading `per_page=100` and taking the first member, with a mint `continue`;
  - `probeOrgMembership`, `checkRepoAccess`, `GITHUB_FETCH_TIMEOUT_MS = 15_000`, `GITHUB_LOGIN_RE` (no `_`, at most 39 chars), and `githubFetch`, which overwrites the caller `signal`;
  - `zod/v4`.
- `server/github-retry.ts` exports `isRetryable`, `delay`, `MAX_RETRIES = 2` and `BASE_DELAY_MS = 1_000`, which gives a 1 s then 2 s backoff.
- `server/github-api.ts` holds the `AbortSignal.any` precedent.
- `server/github/probe-octokit.ts` has the `GET /repos/{o}/{r}/installation` call and the 401 retry precedent.
- `server/github-repo-parse.ts` holds `parseConnectedRepo`, which has 21 consumers and a regex that accepts `..`.
- `server/workspace-repo-mirror.ts` holds `writeRepoColsToWorkspace`, which takes no condition and reports a 0-row write as `write-to-workspace.zero-rows`.
- `server/inngest/functions/cron-workspace-sync-health.ts` contains:
  - `decideArm1Reconcile` and `parseOwnerRepo`, which strips any host;
  - the skip arm, which passes `new Error(...)` to `reportSilentFallback`;
  - `scan-arm1-owners`, which reads `users.github_username`.
- `app/api/repo/create/route.ts` has no service client and no owner gate. `server/resolve-installation-id-for-workspace.ts` exports `resolveInstallationIdForWorkspace`, and `server/workspace-resolver.ts` exports `resolveActiveWorkspace`.
- `app/api/repo/install/route.ts` and `app/api/repo/detect-installation/route.ts` write `github_installation_id` without reading `repo_url`.
- `components/repo/reconnect-notice.tsx` calls `useReconnect` with no options, which goes to detect. `lib/repo-status.ts` holds `repoNeedsReconnect`.
- `lib/repo-connect-codes.ts`, `components/connect-repo/failed-state.tsx`, `app/(auth)/connect-repo/page.tsx` and `components/settings/project-setup-card.tsx` are the client side:
  - three create calls, including the `retryRes` branch;
  - `handleRetry`, which does not clear `soleur_create_flow`;
  - `github_resolve`;
  - `RepoErrorRecovery`.
- `server/github-login.ts` holds `resolveGithubLoginForUser`. Its `read-github-identity` branch passes `new Error(...)`.
- `server/userid-pseudonymize.ts` holds `hashUserIdValue`, which returns `"pepper_unset"` when no pepper is set.
- `test/fixtures/github/load.ts` holds `loadGithubFixture` and the `GithubFixtureName` union.
- The wireframe is `knowledge-base/product/design/onboarding/connect-repo.pen`. It contains GitHub Resolve and Redirect frames and no FailedState frame.

**GitHub API facts (docs read 2026-12-17).**

- `GET /repos/{owner}/{repo}/collaborators/{username}/permission` returns `permission` as the legacy base role (`admin|write|read|none`). It accounts for every source of grant, and a 404 is documented.
  <!-- verified: 2026-12-17 source: https://docs.github.com/en/rest/collaborators/collaborators#get-repository-permissions-for-a-user -->
- `GET /app/installations/{installation_id}` returns `suspended_at`. `GET /repos/{owner}/{repo}/installation` returns the installation, including `account` and `suspended_at`.
  <!-- verified: 2026-12-17 source: https://docs.github.com/en/rest/apps/apps#get-an-installation-for-the-authenticated-app -->
- The docs do not say what `POST /app/installations/{id}/access_tokens` returns on a suspended installation, so suspension is checked before any mint.
  <!-- verified: 2026-12-17 source: https://docs.github.com/en/rest/apps/apps#create-an-installation-access-token-for-an-app -->
- Not yet verified; Phase 0 reads them live:
  - the lookup answer for a repository the installation was not given, and the `account` field in that answer;
  - the shape of the permission endpoint;
  - the shape of the membership endpoint.

**Institutional learnings applied.**

- `2026-12-17-a-degraded-identity-read-must-not-read-as-no-identity.md`: fixture the production failure shape, and note that `??` is not `||`.
- `security-issues/2026-06-04-concierge-403-wrong-installation-and-owner-match-needs-entitlement-gate.md`.
- `best-practices/2026-07-02-membership-authz-bind-to-substrate-not-conflating-resolver.md`: write the id that was authorized.
- `2026-11-18-a-revocation-fix-closed-the-window-i-named-not-the-windows-between-grant-read-and-register.md`.
- `best-practices/2026-06-05-helper-datasource-migration-must-sweep-route-level-test-mocks.md`: the Phase 3 census.
- `2026-07-24-stubbed-uniform-fixture-hides-per-endpoint-response-shape.md`.
- `2026-09-23-a-correction-pr-carried-its-retired-wording-in-its-own-commit-body.md`.
- Tooling: `tsc` needs `NODE_OPTIONS=--max-old-space-size=8192`, and `vitest related` runs over the changed sources.

**Conventions.**

- `cq-write-failing-tests-before`
- `cq-silent-fallback-must-mirror-to-sentry`
- `cq-nextjs-route-files-http-only-exports`
- `hr-type-widening-cross-consumer-grep`
- `cq-test-fixtures-synthesized-only`
- `hr-github-app-auth-not-pat`
- typescript-node: exhaustive `switch`, zod at the boundary, `node:` built-ins.

**Observability facts.**

- `infra/vector.toml` `app_container_warn_filter` ships log level 40 and above to Better Stack.
- `server/logger.ts`:
  - mirrors warn and above as breadcrumbs;
  - honours `LOG_LEVEL`;
  - uses pino-pretty unless `NODE_ENV=production`.
- `reportSilentFallback(err, …)` with an `Error`:
  - the pino mirror captures it first, tagged only `feature=pino-mirror`;
  - the tagged capture is then deduplicated away (#8629);
  - so a call with `null` as its first argument (the message path) is the one that keeps the `feature` and `op` tags.
- `infra/sentry/issue-alerts.tf` has no `repo-setup` rule. The `workspace_sync_health` rule filters on feature only.

**Discovery.**

- Stack skills: `soleur:typescript-node`, `soleur:nextjs-react`.
- Community discovery was skipped. There is no plugin component, and the feature description is not sent to external registries.

## Problem Statement

The repo-connect surface gets a repository-permission check scoped to the caller, at the single resolver that every binding path uses. The create path gets the matching check before it creates anything. The installation-ownership check moves to the install route's fail-closed shape with a single refusal body.

## Proposed Solution

### GitHub helpers — `server/github-app.ts`

```ts
export type RepoInstallationLookup =
  | { status: "found"; installationId: number; suspended: boolean;
      account: { login: string; type: string } }
  | { status: "not-found" }
  | { status: "indeterminate" };
export async function findRepoInstallation(
  args: { owner: string; repo: string; signal?: AbortSignal },
): Promise<RepoInstallationLookup>;

export type CallerRepoWriteStatus = "write" | "no-write" | "indeterminate";
export async function checkCallerRepoWriteAccess(
  args: { installationId: number; owner: string; repo: string; login: string; signal?: AbortSignal },
): Promise<CallerRepoWriteStatus>;

export type CallerCreateStatus = "allowed" | "denied" | "indeterminate";
export async function checkCallerCanCreateRepoUnder(
  args: { installationId: number; callerLogin: string; signal?: AbortSignal },
): Promise<CallerCreateStatus>;

export async function findInstallationForLoginDetailed(
  login: string, signal?: AbortSignal,
): Promise<{ installationId: number | null; degraded: boolean }>;

export async function checkAppAuth(): Promise<boolean>; // one App-JWT GET /app; re-check preflight only
```

**Shared rules for the new helpers:**

- **Credentials.** The JWT comes only from `createAppJwt()` and the token only from `generateInstallationToken` (R14).
- **`githubFetch` gets an optional `signal`** (G10). It is combined inside `githubFetch` as `AbortSignal.any([signal, AbortSignal.timeout(timeoutMs ?? GITHUB_FETCH_TIMEOUT_MS)])`, and existing callers are unchanged. An abort counts as `indeterminate`.
- **One non-exported `fetchWithTransientRetry(url, init, { retryOn401?, retryOn404?, signal })`** returns `Response | "exhausted"`. It is built on `github-retry.ts` (`isRetryable`, `delay`, `MAX_RETRIES`, `BASE_DELAY_MS`, which gives backoff of 1 s then 2 s). It drains the body before it sleeps and stops early on an abort. Every call uses `redirect: "manual"` (G6).
- **Every body goes through zod `safeParse`.** A failed parse or a `.json()` throw counts as `indeterminate`. The schemas are:
  - lookup: `{ id: z.number().int().positive(), suspended_at: z.string().nullable().optional(), account: z.object({ login: z.string(), type: z.string() }) }`
  - permission: `{ permission: z.string() }`
  - membership: `{ role: z.string(), state: z.string() }`
- **Logins and path segments.**
  - Logins are checked against `HELPER_LOGIN_RE = /^[A-Za-z0-9][A-Za-z0-9_-]{0,99}$/` (G7). Managed-user logins contain `_`. The existing `GITHUB_LOGIN_RE` is unchanged.
  - Owner and repo come only from the strict parser (G5).
  - Every path segment is `encodeURIComponent`-ed.
- **Error handling.** A catch never maps #14324's typed not-bound error to `indeterminate` (R14).

**`findRepoInstallation`** calls `GET /repos/{owner}/{repo}/installation` with the App JWT.

| Response | Result |
|---|---|
| 200 | `found`, with `suspended` and `account` |
| 404 | retried twice (1 s, then 2 s), then `not-found` (R4, G8) |
| 3xx | `not-found`, not retried (G6) |
| 401 | retried, then `indeterminate` |
| 5xx or a network failure | retried, then `indeterminate` |
| 403 or any other status | `indeterminate` |

**`checkCallerRepoWriteAccess`** is called only with the id that `findRepoInstallation` found. It sends one `GET /repos/{owner}/{repo}/collaborators/{login}/permission` with that installation's token.

| Response | Result |
|---|---|
| 200 with `permission` exactly `admin` or `write` (`role_name` ignored) | `write` |
| 200 with any other `permission` | `no-write` |
| 404 | `no-write` |
| invalid login | `no-write`, with no fetch |
| mint failure | `indeterminate` |
| 3xx | `indeterminate` |
| 401, 403 or another 4xx | `indeterminate` |
| 5xx, network failure, abort, or a failed parse | `indeterminate` |

**`checkCallerCanCreateRepoUnder`** applies these checks in order:

1. An invalid login is `denied`, with no fetch.
2. `getInstallationDetails`: a suspended installation is `denied` before any mint (R13).
3. Account type `User`: `allowed` only when `account.login` equals `callerLogin`, compared case-insensitively.
4. Account type `Organization`: call `GET /orgs/{org}/memberships/{login}` with the installation token. Add the comment "uses /memberships because the role is needed".

   | Response | Result |
   |---|---|
   | 200 with `role === "admin"` and `state === "active"` | `allowed` |
   | 200 with any other role or state | `denied` |
   | 404 | `denied` |
   | mint failure | `indeterminate` |
   | 5xx, network failure, abort, or a failed parse | `indeterminate` |
   | any other status | `indeterminate` |

5. Any other account type is `denied`.

The function returns a `reasonClass` beside its result, for logs only.

**`getInstallationDetails(id)`** is non-exported and returns `{ account, suspendedAt }`.

- It parses `suspended_at` with `z.string().nullable().optional()`. If the value does not parse, the new checks treat it as suspended.
- `getInstallationAccount` becomes `(await getInstallationDetails(id)).account`. Its type and its behaviour for its three callers are unchanged.

**`findInstallationForLoginDetailed`** works like `findInstallationForLogin`, plus it sets `degraded` on every fault the old function swallows:

- a non-404 personal lookup;
- a failed list;
- a mint `continue` for an org;
- an inconclusive org probe.

`findInstallationForLogin` delegates to it and keeps its signature.

### Installation ownership (D2, F5, F6, R6) — `server/github-app.ts`

```ts
type VerifyResult =
  | { verified: true }
  | { verified: false; status: 403 | 502; error: string };
```

The personal-account arm returns two separate results. `verifyInstallationOwnership` reads `getInstallationDetails`.

**One body for all refusals:** 403 `{ error: "This GitHub installation can't be connected to your account." }`. It covers:

- not-found;
- no account or an invalid login;
- suspended (checked before any mint);
- org not-member;
- personal not-owner.

**One body for all faults:** 502 `{ error: "Couldn't verify the GitHub installation right now. Please retry." }`. It covers:

- a fetch failure other than 404;
- a network failure;
- a mint failure;
- an inconclusive membership answer.

**Logging.** Every return site logs a literal reason inside the function: `log.warn` for refusals and `log.error` for faults. The log fields leave out `expectedLogin` and `org`. On the three fault reasons it also calls `reportSilentFallback(null, { feature: "github-app", op: "verify-installation-ownership", tags: { reason } })`. The reason is never returned.

**Callers.**

- The org arm mints inside `try` and calls `probeOrgMembership`.
- The install route drops its now-dead `status ?? 403`.
- The not-bound variant in #14324 adds a `code` field (R6).

### Reachable set and resolver (F1, F10, R2, G3) — `server/reachable-installations.ts`

```ts
export type ReachableSet = {
  ids: number[];               // login-matched + workspace-membership installs
  membershipIds: number[];     // workspace_members installs (DB read)
  membershipDegraded: boolean; // the DB read failed
  loginLookupDegraded: boolean;// findInstallationForLoginDetailed reported a fault
};
export async function resolveReachableInstallationIdsDetailed(
  service: SupabaseClient, userId: string, login: string | null, signal?: AbortSignal,
): Promise<ReachableSet>;

export type IndeterminateStage = "membership-degraded" | "lookup" | "reachability" | "write-check" | "deadline";
export type OwningInstallationOutcome =
  | { outcome: "owned"; installId: number }
  | { outcome: "no-write" }
  | { outcome: "not-visible" }
  | { outcome: "indeterminate"; stage: IndeterminateStage };

export async function resolveOwningInstallationForRepoDetailed(args: {
  reachable: ReachableSet; owner: string; repo: string; callerLogin: string; signal?: AbortSignal;
}): Promise<OwningInstallationOutcome>;
```

`resolveReachableInstallationIds` keeps its `number[]` signature for the listing routes (F9).

**Resolver steps (G3):**

1. `membershipDegraded` → `indeterminate/membership-degraded`, before any fetch. Doing this first keeps the 503 independent of which repository was asked about (P3).
2. `findRepoInstallation`:
   - `not-found` → `not-visible`.
   - `indeterminate` → `indeterminate/lookup`.
   - `found` and `suspended` → `not-visible`.
3. Is the found installation reachable on its own terms? It is if any one of these holds:
   - its id is in `membershipIds`;
   - `account.type === "User"` and `account.login` equals `callerLogin` (case-insensitive);
   - `account.type === "Organization"` and `probeOrgMembership(account.login, callerLogin, token)` is `member`.

   `not-member`, or any other account type, → `not-visible`. A probe or mint fault, or a deadline abort during the probe → `indeterminate/covered-probe` (review amendment: refused like `not-visible` by setup, install and detect; transient for the cron and the re-check script).
4. `checkCallerRepoWriteAccess`:
   - `write` → `owned { installId }`.
   - `no-write` → `no-write`.
   - `indeterminate` → `indeterminate/write-check`.
5. An aborted signal at any step → `indeterminate/deadline`.

`checkRepoAccess` leaves the resolver. The wrapper and `OwningInstallationResult` are deleted, and the comment in `resolve-founder-for-installation.ts` is updated. Every mapping site uses an exhaustive `switch` with a `never` default.

### Strict owner/repo parser (G5) — `server/github-repo-parse.ts`

Add `parseGithubOwnerRepoStrict(url): { owner: string; repo: string } | null`:

- The host must be `github.com`.
- The path must be exactly `owner/repo`, with an optional `.git`.
- Each segment must match `/^[A-Za-z0-9._-]+$/` and must not be `.` or `..`.

Setup, arm-1, detect and install (G1), and the re-check all use it. `parseConnectedRepo` is unchanged.

### Conditional write (G10) — `server/workspace-repo-mirror.ts`

`writeRepoColsToWorkspace(service, workspaceId, cols, opts?)` gains `opts.match?: { repo_url?: string; github_installation_id?: number | null }`. Values are compared for equality, and `null` means `IS NULL`.

When `match` is given, a 0-row result is an expected race:

- it logs at debug and sends no Sentry event, unless `throwOnError` is set;
- it returns `{ written: false }`.

Existing callers are unchanged.

### Setup route (D3, F3, F4, R3) — `app/api/repo/setup/route.ts`

Authentication, the quiet window, workspace resolution and the owner gate are unchanged. After body validation:

1. Parse with `parseGithubOwnerRepoStrict`. A `null` result → 400 "Invalid GitHub repository URL", which matches today's message.
2. `resolveGithubLoginForUser(serviceClient, user.id, "repo-setup")`, before any GitHub call:
   - `{ok:false}` → 500 `{ error: "Failed to resolve GitHub identity" }`.
   - `login:null` → 403 `{ error: "Connect your GitHub account before connecting a repository.", code: GITHUB_IDENTITY_REQUIRED_CODE }`.
3. `const deadline = AbortSignal.timeout(20_000)`, then `resolveReachableInstallationIdsDetailed(serviceClient, user.id, login, deadline)`. If `ids` is empty:
   - with either degraded flag set → 503 (below);
   - otherwise → today's 400 "GitHub App not installed. Please install the app first."
4. Resolver with `signal: deadline`, then `switch`:
   - `owned` → `const installationId = owned.installId`, then `evaluateRepoConnect`, the reap guard and the cloning flip.
   - `no-write` | `not-visible` → `repoAccessDenied()`: 403 `{ error: "Soleur can't connect this repository with your GitHub account. Check that the Soleur GitHub App has access to it and that your account has GitHub's Write role or higher on it. If both are already true, GitHub may have been briefly unavailable: try again in a moment.", code: REPO_ACCESS_DENIED_CODE }`. (review amendment: the retry sentence and the kept Reconnect cover a transient GitHub fault, which gets the same uniform refusal).
   - `indeterminate` → `repoAccessCheckUnavailable("connect", stage)`: 503 `{ error: "We couldn't check your access to this repository with GitHub just now. Nothing was changed. Try again in a minute." }` with `Retry-After: 30`. It also calls `reportSilentFallback(null, { feature: "repo-setup", op: "caller-write-indeterminate", tags: { stage } })`.
5. Remove the fallback block. The `users` read keeps only `email`.
6. Each refusal emits one `logger.warn({ outcome, userIdHash })`. No login, URL or installation id goes into it.

The builders live in the new `server/repo-connect-responses.ts`, which holds the literal op strings. `lib/repo-connect-codes.ts` gains `REPO_ACCESS_DENIED_CODE = "repo_access_denied" as const`.

### Create route (F12, R9, R13, G4) — `app/api/repo/create/route.ts`

Checks run in this order:

1. Quiet window. Unchanged.
2. Owner gate (G4):
   - `resolveActiveWorkspace`; failure → 503.
   - `is_workspace_owner` RPC; RPC error → 500, `false` → 403 "Only the workspace owner can connect a repository.", which is setup's body.
3. Installation: `resolveInstallationIdForWorkspace(workspaceId)`, so the gate and the installation refer to the same workspace. No installation → 400, as today.
4. `const service = createServiceClient()`, then `resolveGithubLoginForUser(service, userId, "repo-create")`:
   - `{ok:false}` → 500, which includes the Supabase `{ data: null, error }` shape.
   - `login:null` → 403 `GITHUB_IDENTITY_REQUIRED_CODE`.
5. `checkCallerCanCreateRepoUnder({ installationId, callerLogin, signal: AbortSignal.timeout(20_000) })`, then `switch`:
   - `allowed` → `createRepo`.
   - `denied` → 403 `{ error: "Your GitHub account can't create a repository where the Soleur GitHub App is installed. Nothing was created. Connect an existing repository you can make changes to instead.", code: REPO_ACCESS_DENIED_CODE }`, plus `logger.warn({ outcome: "create-denied", reasonClass, userIdHash })`.
   - `indeterminate` → `repoAccessCheckUnavailable("create", stage)`: 503 `{ error: "We couldn't check with GitHub whether your account can create a repository here. Nothing was created. Try again in a minute." }` with `Retry-After: 30`. It also calls `reportSilentFallback(null, { feature: "repo-create", op: "caller-create-indeterminate", tags: { stage } })`.

### Detect and install writes (G1) — `app/api/repo/detect-installation/route.ts`, `app/api/repo/install/route.ts`

Both routes already verify installation ownership. The new rule applies only when the target workspace has a non-null `repo_url`. In that case the route writes `github_installation_id` only if both of these hold:

- `parseGithubOwnerRepoStrict(repo_url)` succeeds;
- `resolveOwningInstallationForRepoDetailed` (login read via `resolveGithubLoginForUser`) returns `owned` with `installId` equal to the candidate id.

The write uses `opts.match: { repo_url }`.

| Result | Detect | Install |
|---|---|---|
| `owned` with a matching id | writes | writes |
| `no-write`, `not-visible`, unparseable URL, or an identity read that is `{ok:false}` or `login:null` | no write; returns `installed:true`, `repos`, `bound:false` | 200 `{ ok: true }`, no write |
| `indeterminate` | no write; returns `installed:true`, `repos`, `bound:false` | 503 with `Retry-After: 30` |

The page then continues to setup, which is the binding authority and either binds or shows the refusal. A workspace whose `repo_url` is null keeps today's behaviour.

### Cron backfill (F2, R5, G5, G10) — `cron-workspace-sync-health.ts`

`decideArm1Reconcile` runs after `!isSolo`, so teams keep `team-workspace-never-auto-detect`. It parses with `parseGithubOwnerRepoStrict`; a failure → `malformed-repo-url`. The login comes from `resolveGithubLoginForUser(service, f.workspaceId, "workspace-sync-health")`, and the reachable set comes from the Detailed form.

| Input | Result |
|---|---|
| `{ok:false}` | `transient` |
| `login:null` | skip `owner-login-unresolved` |
| `owned` | `reconciled` |
| `no-write` | skip `owner-lacks-repo-write` |
| `indeterminate` | `transient` |
| `not-visible` | skip `needs-reauth` |

**The skip arm is changed** to `reportSilentFallback(null, { feature: "workspace-sync-health", op: "ready-null-installation", tags: { reason }, fingerprint: ["workspace-sync-health","ready-null-installation", reason], message: "workspace has a repository but no installation binding" })`. The new message reads correctly for every reason.

**Write.** The backfill uses `writeRepoColsToWorkspace(..., { match: { github_installation_id: null, repo_url: f.repoUrl } })`.

**Folded signal.** The transient count is emitted inside a memoized step, so Inngest replays do not repeat it:

```ts
await step.run("report-arm1-indeterminate", () => {
  if (transient > 0) reportSilentFallback(null, {
    feature: "workspace-sync-health", op: "arm1-indeterminate",
    tags: { stage }, extra: { count: transient },
  });
});
```

### Client (F11, R7, R8, G2a)

**`components/connect-repo/failed-state.tsx`** adds one `ERROR_COPY[REPO_ACCESS_DENIED_CODE]` entry:

- headline: "Soleur can't set up this project"
- body: "Soleur only connects or creates a repository where your GitHub account can make changes and the Soleur GitHub App has access. Nothing was connected."
- steps:
  - "Choose an existing repository your GitHub account can make changes to."
  - "Or ask the repository's owner to give your GitHub account the Write role on it, then choose it again."
  - "If the Soleur GitHub App should have access, update its repository access on GitHub, then try again."
  - "If your account already has that access, GitHub may have been briefly unavailable: wait a moment, then try again."
- `primaryCta: { label: "Choose a different repository", action: "choose" }`

**`app/(auth)/connect-repo/page.tsx`:**

- `passThroughCreateCode` uses a `ReadonlySet` of `{QUIET_WINDOW_CODE, REPO_ACCESS_DENIED_CODE}` on all three create calls, including the `retryRes` branch inside `handleCreateSubmit`.
- `GITHUB_IDENTITY_REQUIRED_CODE` from `startSetup` or from any create call clears both create keys and then runs `setState("github_resolve")`.
- A non-OK `retryRes` never falls through to `github_redirect`.
- Every non-OK install callback clears both create keys.
- `handleRetry` clears `soleur_create_flow`.

**`components/repo/use-reconnect.ts`:**

- `resetupError` becomes `false | "retryable" | "access_denied"`.
- `repo_access_denied` → `"access_denied"`, with no report.
- `GITHUB_IDENTITY_REQUIRED_CODE` → no report, then `redirectToConnectRepo()`.
- On the no-options path, a detect answer of `bound:false` → `redirectToConnectRepo()` (G2a), where setup decides.

**`components/settings/project-setup-card.tsx`** (`RepoErrorRecovery`) on `"access_denied"`:

- shows "Soleur couldn't confirm that your GitHub account can make changes to this repository. Choose a different repository, or ask the repository's owner to give your GitHub account the Write role. If your account already has that access, GitHub may have been briefly unavailable: try Reconnect again in a moment.";
- keeps Reconnect (review amendment: the retry sentence and the kept Reconnect cover a transient GitHub fault, which gets the same uniform refusal);
- relabels the re-select link "Choose a different repository".

Producers and consumers import the code constant.

### Post-deploy re-check (F8, F14, R1, R10, G10) — `apps/web-platform/scripts/recheck-repo-bindings.ts`

**Structure.** The script has a `#!/usr/bin/env bun` shebang and a thin entry that calls an exported `main({ argv, env, stdout, deps }): Promise<number>`. Tests call `main` in-process.

**Preconditions, before any read:**

- `LOG_LEVEL === "silent"`, `SENTRY_DSN` is empty, and `hashUserIdValue` does not yield `"pepper_unset"`. If any of these fails, exit 1.
- `process.on("uncaughtException" | "unhandledRejection")` prints a fixed string and exits 4.
- One App-JWT call to `GET /app`. If it fails, print `APP_AUTH=failed` and exit 2.

**Selection.**

- Workspaces where both columns are non-null. A select `error` → exit 2.
- Solo means a single member whose id equals the workspace id, the same rule arm-1 uses. A team means every owner row, in a fixed order.

**Per binding.** Wrapped in try/catch; any throw counts as INDETERMINATE. The steps run in order:

1. `parseGithubOwnerRepoStrict`. A failure → FAIL `malformed-repo-url`.
2. For each owner: `resolveGithubLoginForUser(service, ownerId, "repo-binding-recheck")`, then `resolveReachableInstallationIdsDetailed`, then `resolveOwningInstallationForRepoDetailed`.
3. PASS if any owner yields `owned` with `installId === stored id`.
4. Otherwise FAIL with class `no-owner | no-login | not-visible | no-write | installation-mismatch | malformed-repo-url`, or INDETERMINATE with its `stage` subclass.

**Output.**

- stdout is exactly `TOTAL=<n> PASS=<n> FAIL=<n> INDETERMINATE=<n>`. If `--limit` was given, the line ends with a space and `LIMIT=<n>`.
- stderr stays empty.
- Exit codes:

  | Code | Meaning |
  |---|---|
  | 0 | `TOTAL > 0`, no limit. FAIL > 0 still exits 0, because counts are data and the operator routes them. |
  | 1 | `TOTAL == 0`, or invalid arguments |
  | 3 | a limited run |

- Per-binding lines go only to `--detail-out <path>`: the hashed workspace id, the class, and the INDETERMINATE stage.
  - `realpath(dirname)` must sit under `realpath(os.tmpdir())`.
  - The file is opened with `fs.openSync(path, "wx", 0o600)`.
  - The first line is `delete by <date + 30d>`.

  There is no precedent for an exclusive 0600 file in scripts. The closest is `server/egress-chain.ts`, which uses `writeFileSync` with `{ mode: 0o600, flag: "wx" }`.
- If INDETERMINATE > 0, the operator re-runs the script once.
- The script makes no writes (Guard 1).

**Invocations.** These follow the `byok-grant.ts` bun precedent. The key is read with a timeout, checked to be non-empty, and never echoed.

```bash
cd apps/web-platform
DETAIL="$(mktemp -d)/recheck-detail.txt"
# work phase, dev (App credentials are in soleur/dev; soleur-github-app has no dev config):
doppler run -p soleur -c dev -- env LOG_LEVEL=silent NODE_ENV=production SENTRY_DSN= NODE_NO_WARNINGS=1 \
  bun scripts/recheck-repo-bindings.ts --limit 5 --detail-out "$DETAIL"
# post-merge, prd:
doppler run -p soleur -c prd -- env LOG_LEVEL=silent NODE_ENV=production SENTRY_DSN= NODE_NO_WARNINGS=1 \
  bash -c 'set -euo pipefail; k="$(timeout 20 doppler secrets get GITHUB_APP_PRIVATE_KEY --plain --raw -p soleur-github-app -c prd 2>/dev/null)"; [ -n "$k" ] || exit 1; GITHUB_APP_PRIVATE_KEY="$k" exec bun scripts/recheck-repo-bindings.ts --detail-out "$1"' _ "$DETAIL"
```

The re-check uses the App that minted the stored ids, which today is the only App (R14). Whether bun's `.env` autoload changes `LOG_LEVEL` or `SENTRY_DSN` is unverified. The precondition fails closed either way.

## Attack Surface Enumeration

These censuses are re-run at work time, and the unclassified count must be 0.

- TypeScript: `git grep -n "writeRepoColsToWorkspace(\|github_installation_id:\|repo_url:" -- apps/web-platform/app apps/web-platform/server apps/web-platform/lib apps/web-platform/scripts ':!*.test.ts'`
- SQL: `grep -lE "repo_url|github_installation_id" apps/web-platform/supabase/migrations/*.sql`
- Shell: `git grep -ln "repo_url" -- scripts apps/web-platform/scripts`

| Site | Bucket | Checked after this PR |
|---|---|---|
| `app/api/repo/setup/route.ts` cloning flip | binding | identity (D3), deadline (R3), resolver (D1, G3) |
| `app/api/repo/setup/route.ts` `.then` ready write, `.catch` reap clear and error write | non-binding stamp or clear | unchanged |
| `cron-workspace-sync-health.ts` arm-1 | binding (writes the installation id) | strict parser, login resolver, resolver, conditional write (R5, G5, G10) |
| `app/api/repo/detect-installation/route.ts` | writes the installation id: a binding when `repo_url` is set | `verifyInstallationOwnership`, plus the resolver predicate when `repo_url` is non-null (G1) |
| `app/api/repo/install/route.ts` | writes the installation id: a binding when `repo_url` is set | as above (G1) |
| `server/session-sync.ts` `writeRepoColsToWorkspace(service, workspaceId, …)` | non-binding stamp | not a grant; confirm the column set at work time |
| `app/api/repo/disconnect/route.ts` | clear | not a grant |
| `server/auto-sync-trigger.ts`, `server/support-conversation.ts`, `server/ws-handler.ts` | conversation `repo_url` insert | not a workspace binding |
| Read shapes: `server/reachable-installations.ts`, `server/resolve-installation-id-for-workspace.ts`, `server/workspace-resolver.ts`, `cron-workspace-sync-health.ts`, `app/api/kb/upload/route.ts`, `server/kb-route-helpers.ts` | type or read shape | not writes |
| `server/workspace-repo-mirror.ts` | write-helper definition | callers listed above |
| Migrations 080, 110, 163 | one-shot backfills (already run) | not runtime paths |
| Migration 081 `anonymise_organization_membership` | runtime clear only | not a grant |
| `scripts/seed-live-verify-user.sh` | synthetic non-binding write (no installation id) | arm-1 now skips it as `owner-login-unresolved` |
| `app/api/repo/create/route.ts` → `createRepo`, personal or org | creates a repository that setup then binds | owner gate (G4) plus F12 |

**Awaits between the authorization reads and the write (setup).** In order:

1. active workspace
2. owner gate
3. quiet window
4. strict parse
5. identity
6. reachable set
7. resolver
8. `evaluateRepoConnect`
9. reap guard
10. cloning flip

The 20-second deadline caps steps 6 and 7. An owner demoted within that window is an accepted residual (R3).

**Residuals recorded in ADR-044:**

- An exact-match `repo_url` comparison in `resolveSoloFounderForInstallation` and the push fan-out is case-sensitive, while GitHub is not. After this PR only users with write access can reach that path.
- Response latency differs between `not-visible` and `no-write` (G8).

The id written is `owned.installId`. FU-3 tracks permission changes made after a binding.

## Implementation Phases

Each phase writes failing tests first.

0. **Live reads (read-only, R15).** These are GET calls plus the token mint.
   - (a) Dev App (`soleur/dev`): run the lookup for a covered repository and for one the installation was not given. Record whether `account` is present.
   - (b) Permission endpoint: call it for the operator's login, an unrelated existing login and a nonexistent login. The read-collaborator case is built from the same schema.
   - (c) Prd App: read the operator's org membership on the operator's own org installation.

   Write the shapes as synthetic JSON fixtures under `apps/web-platform/test/fixtures/github/`:
   - `repo-installation-200.json`
   - `repo-installation-200-suspended.json`
   - `collaborator-permission-200-write.json`
   - `collaborator-permission-200-read.json`
   - `org-membership-200-admin-active.json`
   - `org-membership-200-member-active.json`
   - `org-membership-200-admin-pending.json`

   Add each name to the `GithubFixtureName` union with the comment `// shape captured <date>, <endpoint>, <status>; values synthetic`. Every `login` starts with `synthetic-`, and every id is below 10000.

   Stop and consult the CTO again if any of these hold:
   - (a) does not return 404 for the uncovered repository, or returns no `account`;
   - (b) returns 403;
   - (c) returns 403 from an installation that holds the permission.
1. **GitHub helpers and the ownership check** (`server/github-app.ts`). Covers the `githubFetch` signal, `fetchWithTransientRetry`, the four helpers, `getInstallationDetails` and `VerifyResult`.
   - Tests go in `test/github-app-repo-authz.test.ts` and `test/github-app-verify-installation-ownership.test.ts`.
   - Mock at the fetch level with a generated RSA key (`test/github-app-create-repo.test.ts` pattern) and give each test its own installation id.
   - Use `vi.useFakeTimers()` with `advanceTimersByTimeAsync` or `runAllTimersAsync`. Fake timers do not fire `AbortSignal.timeout`, so drive aborts with an injected `AbortController`.
2. **Parser, mirror option, reachable set and resolver.**
   - `server/github-repo-parse.ts` and its test.
   - `server/workspace-repo-mirror.ts` and `test/workspace-repo-mirror.test.ts`.
   - `server/reachable-installations.ts` and `test/reachable-installations.test.ts`. The resolver is mocked by module; include an `// @ts-expect-error callerLogin is required` row.
3. **Routes, builders and codes.** Run the census first:
   - `git grep -lnE "vi\.(do)?[mM]ock\([\"'][^\"']*(github-app|reachable-installations|github-login|workspace-repo-mirror)[\"']" -- apps/web-platform/test`
   - `git grep -lnE "api/repo/(setup|create|install|detect-installation)/route" -- apps/web-platform/test`

   Update every hit, including:
   - `test/setup-route-health-scanner.test.ts`: mock `@/server/reachable-installations` and `@/server/github-login`, and delete the fallback stub;
   - `test/create-route-error.test.ts`.

   Then do setup, create, detect and install (G1). Add `test/create-route-caller-check.test.ts`.
4. **Cron arm-1** (R5). Includes the skip-arm change, the memoized step, `test/server/inngest/cron-workspace-sync-health.test.ts` and `test/sentry-workspace-sync-health-alert-op-contract.test.ts` (message path and fingerprint).
5. **`server/github-login.ts`.** Switch the `read-github-identity` branch to the message path. Then update the install and detect tests (shared bodies and G1).
6. **Client.** Tests:
   - `test/failed-state-repo-access-denied.test.tsx`
   - `test/components/repo/use-reconnect.test.tsx`
   - `test/components/repo/reconnect-notice.test.tsx`
   - `test/project-setup-card.test.tsx`
   - `test/components/settings/project-setup-card.test.tsx`
   - `test/connect-repo-page.test.tsx`
7. **Re-check script and Guard 1**: `test/recheck-repo-bindings.test.ts`, run in-process. Then do one dev run with `--limit 5`. Record its exit code (3, or 1 when `TOTAL=0`) and its stdout line in `session-state.md` as verification notes, not as an acceptance criterion.
8. **ADR-044 amendment and C4 edge.**
9. **Verification.**
   - `cd apps/web-platform && NODE_OPTIONS=--max-old-space-size=8192 npx tsc --noEmit`
   - `npx vitest related --run <changed sources>`
   - the pin suites
   - the C4 tests
   - AC-P13

**Pin suites.** Edit these only if they go red:

- `test/census-git-push-sites.test.ts`
- `test/kb-sync-held-readers-census.test.ts`
- `test/quiet-window-wiring.test.ts`
- `test/github-app-manifest-parity.test.ts`
- `test/github-app-create-repo.test.ts`
- `test/repos-route-reachable.test.ts`
- `test/cc-effective-installation.test.ts`
- `test/components/kb/kb-reconnect-banner.test.tsx`

### #14324 rebase contract

This contract is posted as one neutral comment on #14324 at ship time.

- New helpers get JWTs only through `createAppJwt()` and tokens only through `generateInstallationToken`. #14324 adds one `kind` per helper.
- App usage by helper:
  - JWT: `findRepoInstallation`, `getInstallationDetails`, and the `GET /app` preflight.
  - Token: `checkCallerRepoWriteAccess`, the org arm of resolver reachability, and `checkCallerCanCreateRepoUnder`.
- The lookup and the reachable set use the same App. Today every stored id comes from the ops App.
- Catches re-throw the typed not-bound error. `VerifyResult` keeps its shared refusal body; not-bound adds a `code` (R6).
- Setup, create and the G1 predicate now use `resolveGithubLoginForUser`.
- #14324 G2 adds `members: read`. Until then, org Start Fresh on dev returns 503. This is accepted and covered by mocks.

### Post-merge (postmerge phase)

1. Confirm the deploy of the merge commit (`soleur:postmerge`).
2. Run the prd re-check. It is read-only. Run it once more if INDETERMINATE > 0. The detail file stays local.
3. Record the counts privately. The public trail is one PR comment: `Post-deploy verification completed <date>.`
4. Send the outcome to `soleur:legal:clo` for a determination, whatever the outcome. The triage stays private.
5. File one `action-required` issue, "Review the post-deploy repo-setup verification outcome".
   - Labels: `action-required`, `domain/engineering`, `priority/p1-high`. Milestone per row M1. No counts.
   - Body: "Decision on continuing while the hold stands is due within 24 hours of the determination (row H2)."
   - Nothing is written until the operator authorizes it (row H1). Remediation must never be a bare null of `github_installation_id` (see G1).
6. 24 hours after deploy, run these and record the counts privately (R16):
   - `doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep '"outcome":"no-write"'`, then the same for `not-visible` and `create-denied`;
   - `--grep caller-write-indeterminate` and `--grep caller-create-indeterminate`.
7. Delete the detail file once the determination is recorded, and within 30 days in any case.

## Files to Edit

- `apps/web-platform/server/github-app.ts`
- `apps/web-platform/server/reachable-installations.ts`
- `apps/web-platform/server/github-repo-parse.ts`
- `apps/web-platform/server/workspace-repo-mirror.ts`
- `apps/web-platform/server/github-login.ts` (message path on `read-github-identity`)
- `apps/web-platform/app/api/repo/setup/route.ts`
- `apps/web-platform/app/api/repo/create/route.ts`
- `apps/web-platform/app/api/repo/install/route.ts`
- `apps/web-platform/app/api/repo/detect-installation/route.ts`
- `apps/web-platform/lib/repo-connect-codes.ts`
- `apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts`
- `apps/web-platform/server/resolve-founder-for-installation.ts` (comment only)
- `apps/web-platform/components/connect-repo/failed-state.tsx` (one `ERROR_COPY` entry)
- `apps/web-platform/app/(auth)/connect-repo/page.tsx`
- `apps/web-platform/components/repo/use-reconnect.ts`
- `apps/web-platform/components/settings/project-setup-card.tsx`
- `apps/web-platform/test/fixtures/github/load.ts` (fixture names)
- `apps/web-platform/test/reachable-installations.test.ts`
- `apps/web-platform/test/workspace-repo-mirror.test.ts`
- `apps/web-platform/test/setup-route-install-resolution.test.ts`
- `apps/web-platform/test/setup-route-connect-block.test.ts`
- `apps/web-platform/test/setup-route-health-scanner.test.ts`
- `apps/web-platform/test/setup-route-quiet-window.test.ts`
- `apps/web-platform/test/create-route-error.test.ts`
- `apps/web-platform/test/server/inngest/cron-workspace-sync-health.test.ts`
- `apps/web-platform/test/sentry-workspace-sync-health-alert-op-contract.test.ts`
- `apps/web-platform/test/install-route.test.ts`
- `apps/web-platform/test/install-route-handler.test.ts`
- `apps/web-platform/test/detect-installation-fallback.test.ts`
- `apps/web-platform/test/components/repo/use-reconnect.test.tsx`
- `apps/web-platform/test/components/repo/reconnect-notice.test.tsx`
- `apps/web-platform/test/project-setup-card.test.tsx`
- `apps/web-platform/test/components/settings/project-setup-card.test.tsx`
- `apps/web-platform/test/connect-repo-page.test.tsx`
- `knowledge-base/engineering/architecture/decisions/ADR-044-workspace-repo-ownership.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`

## Files to Create

- `apps/web-platform/server/repo-connect-responses.ts`
- `apps/web-platform/scripts/recheck-repo-bindings.ts`
- `apps/web-platform/test/fixtures/github/repo-installation-200.json`
- `apps/web-platform/test/fixtures/github/repo-installation-200-suspended.json`
- `apps/web-platform/test/fixtures/github/collaborator-permission-200-write.json`
- `apps/web-platform/test/fixtures/github/collaborator-permission-200-read.json`
- `apps/web-platform/test/fixtures/github/org-membership-200-admin-active.json`
- `apps/web-platform/test/fixtures/github/org-membership-200-member-active.json`
- `apps/web-platform/test/fixtures/github/org-membership-200-admin-pending.json`
- `apps/web-platform/test/github-app-repo-authz.test.ts`
- `apps/web-platform/test/github-app-verify-installation-ownership.test.ts`
- `apps/web-platform/test/github-repo-parse-strict.test.ts`
- `apps/web-platform/test/create-route-caller-check.test.ts`
- `apps/web-platform/test/failed-state-repo-access-denied.test.tsx`
- `apps/web-platform/test/recheck-repo-bindings.test.ts`

## Open Code-Review Overlap

Two open scope-outs touch these files:

- #3739 (extract `reportSilentFallbackWithUser`; names the setup route). **Acknowledge.** It is an 11-site refactor across routes.
- #2246 (low-severity polish from PR #2235; names `github-app.ts`). **Acknowledge.** It covers an unrelated area of the file.

## Architecture Decision (ADR/C4)

### ADR

Amend **ADR-044** with `## Amendment 2026-12-17 — connect-path entitlement requires the binding user's
repository write permission`. The amendment covers:

- **Decision.** A write that leaves `repo_url` and `github_installation_id` both non-null requires all of these:
  - GitHub's covering installation for the repository;
  - that installation not suspended;
  - that installation reachable by the binding user on its own terms (workspace membership, personal account, or org membership);
  - the binding user's GitHub-computed permission is `admin` or `write`.

  This applies to setup, arm-1, detect and install. The check lives in `resolveOwningInstallationForRepoDetailed`, which requires `callerLogin`. Logins are read through `resolveGithubLoginForUser`, and owner/repo through `parseGithubOwnerRepoStrict`. An inconclusive answer, a DB-degraded membership read, or the 20-second deadline means no binding. The stored-install fallback is removed. Start Fresh runs the owner gate and checks the same predicate before it creates anything.
- **Behaviour changes, stated plainly:**
  - Owners with read-only permission are refused.
  - Start Fresh is refused for two groups: org members who are not admins, and team co-owners on the founder's personal installation. Connecting an existing repository they can push to stays open to both.
  - Detect and install on a bound workspace write the installation id only when the predicate passes.
- **Existence-oracle residual: updated.**
  - Every refusal gets one 403 body and status.
  - The 400 remains only for an empty, non-degraded reachable set.
  - Two residuals are accepted: latency differs between "not covered" and "covered, no write" (G8), and the exact-match `repo_url` comparisons are case-sensitive.
- **2026-06-29 periodic-backstop section: updated.** Arm-1's predicate, login source, parser and conditional write all changed.
- **Earlier "No C4 impact" notes: superseded.**
- **Accepted limitation:** "The permission check matches on the GitHub login; moving it to the stable numeric account id is tracked in #14333."
- **`## Alternatives Considered`** adds:
  - a read-probe sweep;
  - set membership as the reachability test (it drops GitHub faults);
  - a separate route-level check;
  - the user token's `permissions.push`;
  - App-granted write;
  - a write check on listing routes;
  - persisting a refusal in `repo_error`.

### C4 views

At work time, read `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`.

- (a) Actor: the existing `founder` Owner.
- (b) Add one `api -> github` edge, separate from the Workstream edge that #14324 edits:

  "Repo connect (setup, create, install and detect routes; workspace-sync-health backfill): covering-installation lookup, installation details, the connecting user's repository permission and org membership, via the repository-connect GitHub App (App JWT + installation token; ADR-350)" `{ technology "HTTPS/REST" }` (R12).

  Confirm that a view renders the new edge.
- (c) Containers: unchanged.
- (d) Ownership: unchanged.

Validate with `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts` and `bash plugins/soleur/test/c4-count-parity.test.sh`.

## User-Brand Impact

- **If this lands broken, the user experiences:** a failure on one of these surfaces:
  - the "Connect repository" step on `/connect-repo`;
  - the settings Reconnect action;
  - the KB reconnect banner;
  - Start Fresh.

  The failure takes one of three shapes:
  - a 403 or 503 for a user who does have write access, such as a founder who cannot connect their own repository;
  - a refusal that reads as "try again", or a reconnect that silently loops (amended at review: the uniform refusal carries one fixed retry sentence for the masked transient fault; it never loops silently);
  - Start Fresh creating a repository and then refusing it.

  These guards cover those failures:
  - G3: direct reachability, so a GitHub fault is not read as a missing permission (amended at review: a fault or deadline abort while probing a covering installation the caller is not known to reach refuses with the same 403, so the status cannot show the repository exists; the fault goes to Sentry with `stage: covered-probe`, and the refusal copy plus the kept Reconnect button tell a caller who has access to try again);
  - R2: a DB fault returns 503;
  - R3 and G10: the deadline;
  - R4: the 404 retry;
  - G6: redirects;
  - G7: logins with underscores;
  - F11, R8 and G2a: copy and routing;
  - F12 and G4: the pre-create check and the owner gate.
- **If this leaks, the user's workflow and repository contents are exposed via:** repository content
  becoming reachable from a workspace not authorized to hold it.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one wrongly bound repository is brand-ending on its own; it
  does not need to aggregate.
- **Accepted limitations:**
  - **After a reload,** the settings card shows the generic error again until the next Reconnect reproduces the refusal (G2b).
  - **A user who renamed their GitHub login** after their last sign-in can be refused falsely until they sign in again. #14333 tracks the fix (F13, G9).
  - **An org member choosing from the repository list** cannot see which repositories they can write to (F9).
  - **Identity is the GitHub login, not the numeric account id.** If a login freed by a rename is later claimed by another account, a check could run against that account. Reaching it needs someone else to take the old name. #14333 tracks numeric-id binding.
  - **Start Fresh is stricter (U1):** the pre-create check refuses some callers the earlier flow let through. The operator accepted this; see Risks.
  - **Response timing** still differs between refusal paths. #14373 tracks this (G8).

CPO sign-off: **yes-with-conditions** (2026-12-17). The conditions map to the plan as follows:

| Condition | Where the plan meets it |
|---|---|
| C1 | F11, the reconnect card, identity routing, and G2a (R8b supersedes CPO finding 2) |
| C2 | F12 and G4 |
| C3 | Observability `failure_modes` and the 24 h count |
| C4 | ADR-044, F13, F13a |
| C5 | Post-merge step 5, H1, H2 |

Review adds `soleur:engineering:review:user-impact-reviewer`.

## Observability

```yaml
liveness_signal:
  what: "warn-level repo-connect outcome line per refusal (pino, fields outcome + userIdHash, plus reasonClass on create) on the setup and create routes; tagged Sentry message events for every inconclusive answer (stage tag); arm-1 run of cron-workspace-sync-health with per-reason fingerprinted skip events and a memoized arm1-indeterminate signal"
  cadence: "per refused or inconclusive setup/create request; cron cadence unchanged"
  alert_target: "Sentry web-platform issue stream for feature=repo-setup / repo-create / github-app; existing workspace_sync_health issue-alert rule for the cron (feature filter); FU-5 adds a repo-setup/repo-create rule"
  configured_in: "apps/web-platform/server/repo-connect-responses.ts; apps/web-platform/app/api/repo/create/route.ts; apps/web-platform/server/github-app.ts; apps/web-platform/server/inngest/functions/cron-workspace-sync-health.ts; apps/web-platform/infra/sentry/issue-alerts.tf"

error_reporting:
  destination: "Sentry web-platform project via reportSilentFallback(null, …) message path, so feature/op/stage tags survive (an Error first argument is captured untagged by the pino mirror, #8629); layer 2 pino mirror to Better Stack"
  fail_loud: "setup and create answer 503 with Retry-After 30 on an inconclusive answer, DB-degraded membership read or deadline expiry, and 500 on a degraded identity read; verifyInstallationOwnership answers 502 on upstream faults; install answers 503 on an inconclusive G1 predicate"

failure_modes:
  - mode: "setup: lookup, reachability, membership read or write check inconclusive, or the 20 s deadline"
    detection: "layer 2 tagged captureMessage feature=repo-setup op=caller-write-indeterminate tag stage=membership-degraded|lookup|reachability|write-check|deadline; layer 3 pino error line to Better Stack; layer 6 503 body"
    alert_route: "Sentry issue stream feature=repo-setup"
  - mode: "covered-probe: a fault or deadline abort while probing a covering installation, answered to the caller as the uniform 403 (setup, install, detect)"
    detection: "layer 2 tagged captureMessage tag stage=covered-probe: feature=repo-setup op=caller-write-indeterminate (setup); feature=repo-install|repo-detect op=caller-write-indeterminate (install, detect); the cron and the re-check script report it as transient/INDETERMINATE"
    alert_route: "Sentry issue stream, filter tag stage=covered-probe; counted with the other refusals 24 h after deploy"
  - mode: "create: caller-create check inconclusive"
    detection: "layer 2 tagged captureMessage feature=repo-create op=caller-create-indeterminate tag stage; layer 6 503 body"
    alert_route: "Sentry issue stream feature=repo-create"
  - mode: "degraded identity read on setup, create, detect or install"
    detection: "layer 2 tagged captureMessage from resolveGithubLoginForUser (read-github-identity switched to the message path; read-github-username already tagged) under feature repo-setup|repo-create|repo-install|repo-detect; layer 6 500 body"
    alert_route: "Sentry issue stream"
  - mode: "legitimate user refused (false no-write or not-visible), or Start Fresh refused"
    detection: "layer 3 logger.warn outcome=no-write|not-visible|create-denied with userIdHash (and reasonClass on create), level 40 passes vector app_container_warn_filter to Better Stack; layer 6 403 code repo_access_denied"
    alert_route: "Better Stack query on outcome, counted 24 h after deploy (Post-merge step 6)"
  - mode: "cron: solo owner skipped (no write, no login, not visible, malformed URL) or inconclusive"
    detection: "layer 1 Inngest middleware + layer 2 tagged captureMessage feature=workspace-sync-health op=ready-null-installation tag reason, fingerprint per reason; op=arm1-indeterminate tag stage extra count, emitted once per run inside step.run"
    alert_route: "existing workspace_sync_health Sentry issue-alert rule (feature filter)"
  - mode: "installation-ownership verification upstream fault or token mint failure"
    detection: "layer 2 tagged captureMessage feature=github-app op=verify-installation-ownership tag reason=upstream-error|token-mint-failed|membership-indeterminate; layer 3 log.error; layer 6 502 body"
    alert_route: "Sentry issue stream feature=github-app"
  - mode: "post-deploy re-check finds a binding that does not pass, or cannot authenticate"
    detection: "no runtime layer: one-shot operator-run probe; summary line TOTAL/PASS/FAIL/INDETERMINATE, APP_AUTH=failed with exit 2 on a failed App-JWT preflight, exit 1 on an empty selection, 3 on a limited run; runtime coverage of new bindings is the setup and cron modes above"
    alert_route: "action-required review issue (no counts) and CLO determination, Post-merge steps 3-5"

logs:
  where: "pino stdout on the web hosts, warn+ shipped to Better Stack by vector and mirrored to Sentry breadcrumbs"
  retention: "Better Stack retention of the web-platform source; Sentry 90 days"

discoverability_test:
  command: rg -o -m1 caller-write-indeterminate apps/web-platform/server/repo-connect-responses.ts
  expected_output: "caller-write-indeterminate"
```

## Encryption Posture

Not triggered. The change touches no `.tf`, migration, cloud-init or compose file and adds no persistent store. The new GitHub reads use the existing egress-pinned connection (`githubFetch`). The re-check's detail file is a local temporary file, deleted within 30 days.

## Guard Contract

### Guard 1 — re-check script performs zero writes

**Property.** No statement in `apps/web-platform/scripts/recheck-repo-bindings.ts`, or in the two allowlisted server modules it reaches, can mutate the database, a repository or an installation. Installation-token mints (POST) inside the allowlisted helpers are the accepted exception.

**Assembly.** `test/recheck-repo-bindings.test.ts` parses each file with `ts.createSourceFile` and checks it against these committed constants:

1. **Import allowlist (the script only).**
   - `node:fs`: `openSync`, `writeSync`, `closeSync`, `realpathSync`
   - `node:path`
   - `node:os`: `tmpdir`
   - `@/server/github-login`: `resolveGithubLoginForUser`
   - `@/server/reachable-installations`: `resolveReachableInstallationIdsDetailed`, `resolveOwningInstallationForRepoDetailed`
   - `@/server/github-repo-parse`: `parseGithubOwnerRepoStrict`
   - `@/server/github-app`: `checkAppAuth`, the JWT `GET /app` preflight, which is read-only
   - `@/server/userid-pseudonymize`: `hashUserIdValue`
   - `@/lib/supabase/service`: `createServiceClient`

   Any other import, named import, or bare built-in fails the guard.
2. **Deny-list, matched as any identifier or property name, whether or not it is called.** In the script, and in `server/github-login.ts` and `server/reachable-installations.ts`, these fail the guard:
   - `insert`, `update`, `upsert`, `delete`, `rpc`;
   - any element-access call;
   - any `ImportCall`, `require`, `.call`, `.apply` or `Reflect`;
   - in the script only, any `fetch` or `githubFetch`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `service.from("workspaces").update({ repo_status: "error" }).eq("id", id)` | RED |
| 5 | After a compliant `.select(`, add `service.rpc("is_workspace_owner", …)` | RED |
| 6 | Import `writeRepoColsToWorkspace` from `@/server/workspace-repo-mirror` without calling it | RED |
| 9 | Add `fetch(url, { method: m })` with `m` a variable | RED |
| 10 | Point the guard at an empty or missing file | RED (asserts that it parses and calls `resolveOwningInstallationForRepoDetailed`) |
| 11 | Replace `node:fs` with a bare `fs` import | RED |
| 12 | Add `service.from("workspaces")["upd" + "ate"](../{})` | RED |
| 13 | Add `await import("@/server/workspace-repo-mirror")` | RED |
| 14 | Add `const { update } = q; update.call(q, {})` | RED |
| 15 | Add `.update(` to a copy of `server/reachable-installations.ts` that is fed to the module scan | RED |

**Harness rows.**

| # | Edit | Expected |
|---|---|---|
| H1 | Replace either constant with `[]` | RED (asserts each equals its committed literal and is non-empty) |
| H2 | Must-PASS: the committed script plus a comment containing `update` and a string literal `"delete by …"` | PASS (the scan reads AST identifiers only, not comments or string contents) |

**Anchor.** The guard and the script land in one diff. Residual: a single diff can weaken both.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "D1: In apps/web-platform/app/api/repo/setup/route.ts and apps/web-platform/server/reachable-installations.ts, require the CALLER's own GitHub write permission on the target repo (not just the installation's access)." [brief] | GitHub helpers, Reachable set and resolver, Setup route, Detect and install writes; Phases 0-3 | mapped |
| 2 | "D2: Harden verifyInstallationOwnership in apps/web-platform/server/github-app.ts: check per-repo permission, reject suspended installations, move/wrap generateInstallationToken inside the error handling, and return a single uniform 403 body for every refusal reason [wording redacted]." [brief] | Installation ownership; Phases 1, 5 | mapped (per-repo permission enforced at the binding sites, F5; row F5a) |
| 3 | "D3: Migrate the setup route to resolveGithubLoginForUser (same resolver the install route uses after the identity hotfix)." [brief] | Setup route step 2; Phase 3 | mapped |
| 4 | "Post-deploy: read-only re-check of the [count redacted] existing production repo bindings against the new predicate; if any fail, do NOT write — record an operator-authorizes hold." [brief] | Re-check script; Phase 7; Post-merge; rows H1, H2 | mapped |
| 5 | "Full pipeline (plan → work → review → qa → compound → ship → postmerge)." [brief] | Phases + Post-merge | mapped |
| 6 | "Every PR title/body, commit message, issue, plan, learning and test name must use neutral wording" [brief] | Overview; AC-P13 | mapped |
| 7 | "Record D1/D2/D3 there as `Ruled by CTO agent, 2026-12-17: ...` rows (neutral wording)." [brief] | `decision-challenges.md` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `server/github-app.ts` | asks 1-2 | asked |
| `server/reachable-installations.ts` | ask 1 | asked |
| `app/api/repo/setup/route.ts` | asks 1, 3 | asked |
| `app/api/repo/detect-installation/route.ts`, `app/api/repo/install/route.ts` (G1) | ask 1 ("require the CALLER's own GitHub write permission") | inferred. Justification: both routes can complete a binding on a workspace whose `repo_url` is set. Without the predicate, ask 1 is not met on those paths. Row G1s. |
| `server/github-repo-parse.ts`, `server/workspace-repo-mirror.ts` | — | inferred. Justification: one strict parser across the binding paths (G5), and the conditional write that R5 and G1 require (G10). |
| `server/github-login.ts` | — | inferred. Justification: its `read-github-identity` report must keep the route's feature tag (observability gate). |
| `server/repo-connect-responses.ts` | — | inferred. Justification: two routes return the same responses, and a `route.ts` file may export only HTTP handlers. |
| `app/api/repo/create/route.ts` + tests | — | inferred. Justification: F12, G4 and CPO C2 (P6). Rows F12a, G4s. |
| `lib/repo-connect-codes.ts` | — | inferred. Justification: a shared refusal code. |
| `cron-workspace-sync-health.ts` | — | inferred. Justification: it shares the resolver, and both binding paths need one predicate (F2, R5). |
| `resolve-founder-for-installation.ts` comment | — | inferred. Justification: the comment names a wrapper that is deleted. |
| `failed-state.tsx`, `page.tsx`, `use-reconnect.ts`, `project-setup-card.tsx` + client tests | — | inferred. Justification: F11, R8, G2a and CPO C1 (P7). Rows R8a, R8d, R7s, G2s. |
| Fixture JSON files and `test/fixtures/github/load.ts` | — | inferred. Justification: the repo's fixture convention and `cq-test-fixtures-synthesized-only`. |
| Other test files | — | inferred. Justification: `cq-write-failing-tests-before`; mocks follow the helpers. |
| `scripts/recheck-repo-bindings.ts` + test, Guard 1 | ask 4 ("read-only re-check") | asked |
| ADR-044 amendment + `model.c4` edge | — | inferred. Justification: `wg-architecture-decision-is-a-plan-deliverable`. |
| Follow-up issues FU-2, FU-3, FU-5 | — | inferred. Justification: `wg-when-deferring-a-capability-create-a`. |
| Post-merge 24 h count | ask 4 (post-deploy check) | inferred. Justification: R16. Row R16s. |

### Split Assessment

- Subsystems touched: 2 (`apps/web-platform`, `knowledge-base`).
- Planned files: 51. Estimated changed lines: about 1,750 (about 750 source, script and client; about 900 tests and fixtures; about 100 ADR, C4 and spec).
- Thresholds: 4 or more subsystem roots, more than 25 planned files, or more than 800 estimated lines.
- Recommendation: a single PR. Files and lines exceed the thresholds mostly because of tests and fixtures. Every split point would ship a user-visible regression or leave binding paths on different predicates between merges:
  - setup without create: create-then-refuse;
  - setup without client: a retry loop;
  - setup without detect and install: a binding path without the check.

  Commits are ordered by phase.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

### Pre-merge (PR)

- [ ] AC-P1 The Phase 0 shapes are committed as JSON fixtures under `test/fixtures/github/`, listed in `GithubFixtureName` with the capture comment. Every `login` matches `^synthetic-` and every id is below 10000. Phase 0 behaviour matches the design, or the CTO re-ruled and this plan was updated.
- [x] AC-P2 `findRepoInstallation`:
  - 200 → `found`, with `suspended` and `account`.
  - 404 ×3 → `not-found` after 3 calls (backoff 1 s, then 2 s).
  - 404 then 200 → `found`.
  - 301 → `not-found` with one call.
  - 401 then 200 → `found`. 401 ×3 → `indeterminate`.
  - 5xx ×3 → `indeterminate`.
  - 403 → `indeterminate` with one call.
  - A body that fails to parse, or one without `account` → `indeterminate`.
  - Aborted → `indeterminate`.
- [x] AC-P3 `checkCallerRepoWriteAccess`:
  - `write` only for `permission` of exactly `admin` or `write`.
  - `{permission:"read", role_name:"admin"}` → `no-write`. `{permission:"write", role_name:"read"}` → `write`. `"maintain"` and `"WRITE"` → `no-write`.
  - 404 → `no-write` with one call.
  - A login like `synthetic_user` (with `_`) is accepted and fetched. `"bad login!"` → `no-write` with zero fetches.
  - `indeterminate` for each of: `/access_tokens` failing on every retry, a 3xx, a 401, a 403, 5xx ×3, a body that fails to parse, an abort.
- [x] AC-P4 `checkCallerCanCreateRepoUnder`:
  - An invalid login → `denied` with zero fetches.
  - Suspended → `denied`, with no `/access_tokens` URL fetched. The paired control with `suspended_at: null` does fetch `/access_tokens`.
  - Personal account: case-insensitive match → `allowed`; mismatch → `denied`.
  - Org: admin and active → `allowed`. A member, a pending state, or a 404 → `denied`. A body missing `state` → `indeterminate`.
  - Any other account type → `denied`.
  - A mint failure or 5xx ×3 → `indeterminate`.
- [x] AC-P5 Reachable set and resolver:
  - Object args are required (`@ts-expect-error` row).
  - `membershipDegraded` → `indeterminate/membership-degraded`, with zero GitHub fetches.
  - A found installation in `membershipIds`, with write → `owned`.
  - A personal account whose login matches (case-insensitive) → reachable. The mint URL uses the found id.
  - Org: `member` → reachable; `not-member` → `not-visible`; probe fault → `indeterminate/covered-probe`.
  - `findInstallationForLoginDetailed` swallowing a personal 5xx never produces `not-visible` for a repository whose found installation is reachable directly.
  - Reachable `[42, 77]` with the lookup returning 77 → mint `/app/installations/77/access_tokens` (never 42) and `{ outcome:"owned", installId:77 }`.
  - Zero permission calls on not-reachable, 404 or suspended.
  - `checkRepoAccess` is never called.
  - `git grep -n "resolveOwningInstallationForRepo\b" -- apps/web-platform ':!*.md'` exits 1.
- [x] AC-P6 Setup route:
  - Strict-parse failure → 400.
  - `{ok:false}` → 500. `login:null` → 403 `github_identity_required`. Neither makes a GitHub call.
  - Empty set, not degraded → 400. Empty set, degraded → 503.
  - `no-write` and `not-visible` → byte-identical 403 bodies and status, with `code: "repo_access_denied"`.
  - `indeterminate` → 503 with `Retry-After: 30`, plus one `reportSilentFallback` whose first argument is `null`, with `op: caller-write-indeterminate` and the `stage` tag.
  - Deadline: the reachable-set read and the resolver receive the *same* signal instance (`toBe`), and `AbortSignal.timeout` is called once with `20_000`. A resolver mock that resolves `indeterminate/deadline` when that signal aborts (spied `AbortSignal.timeout` backed by a faked `setTimeout`, `advanceTimersByTimeAsync(20_000)`) produces the 503.
  - No refusal updates a workspace or calls `provisionWorkspaceWithRepo`.
  - Each refusal emits one `logger.warn` with no login, URL or installation id.
  - `Owner/Repo` and `owner/repo` produce identical helper calls and outcomes.
- [x] AC-P7 Setup route, fallback removed: with stored id 42 and resolver `installId` 77, the flip writes 77. With a stored id and `indeterminate` → 503 and no write.
- [x] AC-P8 Create route:
  - Order: quiet window → owner gate → no installation (400) → identity → create check.
  - A non-owner org admin → setup's 403, and `createRepo` is not called.
  - An email-only user with no installation → 400.
  - `allowed` → `createRepo`.
  - `denied` → 403 `repo_access_denied`, a warn line with `reasonClass`, and no `createRepo`.
  - `indeterminate` → 503 with `Retry-After: 30` and a `null`-first `reportSilentFallback`.
  - The `users` read returning `{ data: null, error }` → 500. `login:null` → 403.
- [x] AC-P9 Cron arm-1 (solo):
  - A strict-parse failure → `malformed-repo-url`.
  - The login comes from `resolveGithubLoginForUser`. `{ok:false}` → transient. `login:null` → `owner-login-unresolved` with zero fetches.
  - `no-write` → `owner-lacks-repo-write`. `not-visible` → `needs-reauth`. `indeterminate` → transient with no write.
  - `owned` → conditional write. A 0-row result under `match` → no Sentry event.
  - The skip arm emits through the message path with the `reason` tag and a fingerprint per reason (contract test).
  - `arm1-indeterminate` is emitted exactly once even when later steps replay.
  - A team workspace keeps `team-workspace-never-auto-detect`.
- [x] AC-P10 `verifyInstallationOwnership`:
  - The five refusal cases return deep-equal `{ verified:false, status:403, error }`.
  - The three fault cases return deep-equal 502 bodies, and each makes one `null`-first `reportSilentFallback` with `feature: github-app` and a `reason` tag.
  - One `{ verified:true }` happy path for the org arm and one for the personal arm, in the same file.
  - No return value has a `reason` key. Nothing throws.
  - Suspended → no `/access_tokens` URL fetched. The paired control does fetch it.
  - No log line contains `expectedLogin` or `org`.
  - `getInstallationAccount` keeps its exported type. `test/github-app-create-repo.test.ts` and `test/cc-effective-installation.test.ts` stay green.
- [x] AC-P11 Detect and install (G1):
  - A workspace with `repo_url` set and the resolver returning `no-write` → no write. Detect returns `installed:true, bound:false`. Install returns 200 `{ok:true}`.
  - `indeterminate` → no write. Install returns 503.
  - `owned` with an equal id → a conditional write with `match: { repo_url }`.
  - A null `repo_url` → today's behaviour.
- [x] AC-P12 Client:
  - `FailedState` with `errorCode="repo_access_denied"` renders the entry and the "Choose a different repository" call to action.
  - All three create calls keep `repo_access_denied`. A 400, then detect `installed:true`, then a retried create returning 403 `repo_access_denied` → `failed` with that code, never `github_redirect`.
  - `github_identity_required` from setup or any create call → `github_resolve`, with both create keys cleared.
  - A non-OK install callback clears both create keys. `handleRetry` clears `soleur_create_flow`.
  - `useReconnect`:
    - a 403 `repo_access_denied` → `"access_denied"`, with no report;
    - an identity code → no report, plus a redirect;
    - on the no-options path, detect `bound:false` → `redirectToConnectRepo()`.
  - `ProjectSetupCard` on `"access_denied"` shows the refusal, keeps Reconnect, and shows "Choose a different repository".
- [ ] AC-P13 Wording: `git diff origin/main...HEAD -U0 -- . | grep -E '^\+' | grep -v NEUTRAL-WORDING-PATTERN | grep -ciE 'GHSA-|security advisory|exploit|attacker|vulnerab|bypass|breach|privilege escalation|CVE-|no oracle|renamed or reused'` → `0`. The same pattern over `git log origin/main..HEAD --format=%B` and over the PR body → `0`. The PR body uses the Overview summary. <!-- NEUTRAL-WORDING-PATTERN -->
- [x] AC-P14 The ADR-044 amendment is present with every part listed in the ADR section. The `model.c4` edge is added. The C4 tests are green.
- [ ] AC-P15 `NODE_OPTIONS=--max-old-space-size=8192 npx tsc --noEmit` is clean, including the `@ts-expect-error` row. `vitest related` and the pin suites are green. CI `test` is green on the pushed head.
- [x] AC-P16 Re-check script, run in-process through `main()`:
  - Guard 1 is green, with every mutation and harness row exercised.
  - PASS when any owner yields `owned` with an equal id. With two owners where only the second passes → PASS.
  - Each FAIL class is covered, including `no-owner`, `malformed-repo-url`, and `installation-mismatch` (stored 42, owned 77).
  - INDETERMINATE carries its stage.
  - A select `{error}` → exit 2. A failed `GET /app` preflight → `APP_AUTH=failed` and exit 2.
  - An empty selection → exit 1. `--limit 0` or `--limit x` → exit 1. `--limit 2` → exit 3 with `LIMIT=2`.
  - Exit 1 before any read in each case: a missing `LOG_LEVEL=silent`, a set `SENTRY_DSN`, or a `pepper_unset` hash.
  - stdout equals the summary line, and stderr is empty, even when a mocked helper calls `reportSilentFallback` or throws with a synthetic URL in its message.
  - `--detail-out` outside `os.tmpdir()`, or pointing at an existing path → exit 1. The detail file is mode 0600 and starts with the delete-by line.
- [ ] AC-P17 (ship) FU-2, FU-3 and FU-5 are filed with neutral titles, labels `domain/engineering` and `type/feature`, and milestone `Post-MVP / Later`. The #14324 rebase-contract comment and the #14333 comment are posted.

### Post-merge (operator)

- [ ] AC-M1 The re-check ran read-only after deploy, and again if INDETERMINATE > 0. The public trail carries only the neutral line. Counts are kept privately.
- [ ] AC-M2 The CLO determination is recorded privately.
- [ ] AC-M3 The review issue is filed with no counts. No binding was written before authorization. The 24 h count is recorded privately. The detail file is deleted.

## Domain Review

**Domains relevant:** Engineering, Legal, Product, Marketing

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled D1-D3, F1-F14, R1-R16 and G1-G10. Every path that completes a binding goes through one resolver. That resolver:

- requires the caller login;
- asks GitHub which installation covers the repository;
- decides reachability directly;
- fails closed within a 20-second deadline.

Refusals are uniform. Start Fresh is gated by ownership and a pre-check. The #14324 rebase contract is explicit.

### Legal

**Status:** reviewed (CLO, 2026-12-17)
**Assessment:** No new processing activity, data category, recipient or retention.

- The permission and membership reads are transient Art. 32 measures inside PA-17(c), on the Art. 6(1)(b) basis.
- The re-check is a one-off Art. 32(1)(d) evaluation on the Art. 6(1)(f) basis. It is read-only and stores nothing.
- Per-binding detail is pseudonymous. It sits in an operator-local temp file and is deleted within 30 days.
- The CLO reviews the outcome. Counts and holds stay off public surfaces.

### Marketing

**Status:** reviewed (CMO, plan review)
**Assessment:** The copy follows the brand guide's "honest, actionable" error tone and uses GitHub's "Write role" term. The public-trail lines are written so they do not suggest an incident. Copy choices are recorded as taste rows.

### Product/UX Gate

**Tier:** advisory. The mechanical UI-surface override matched `failed-state.tsx`, `page.tsx` and `project-setup-card.tsx`, but the change is limited to copy and to routing between existing states:

- copy inside the existing FailedState and RepoErrorRecovery components (`connect-repo.pen` has a frame for neither, and the FailedState layout predates it);
- one conditional that relabels the escape hatch (Reconnect stays);
- routing to the existing `github_resolve` state and to `/connect-repo`, both drawn in `connect-repo.pen`.

So `wg-ui-feature-requires-pen-wireframe` does not apply.
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer, soleur:product:design:ux-design-lead, soleur:marketing:cmo
**Skipped specialists:** none
**Pencil available:** N/A (no layout change)

## Test Scenarios

All scenarios are `unit` unless marked otherwise. Fixtures load through `loadGithubFixture` with synthetic values (`cq-test-fixtures-synthesized-only`).

- **Helpers:** every row of AC-P2 to AC-P4. Mock at the fetch level, give each test its own installation id, and use async fake timers.
- **Reachable set and resolver:** every row of AC-P5, including the divergent-id row.
- **Strict parser:**
  - accept `https://github.com/o/r` and `https://github.com/o/r.git`;
  - reject another host, three segments, and `.` or `..`.
- **Conditional write:**
  - a 0-row result under `match` → no Sentry event, `{ written:false }`;
  - without `match` → today's report.
- **Setup route** (route test with mocked helpers, `integration`-style): every row of AC-P6 and AC-P7.
- **Create route:** every row of AC-P8.
- **Detect and install:** every row of AC-P11.
- **Cron:** every row of AC-P9, including step-replay counting.
- **`verifyInstallationOwnership`:** every row of AC-P10.
- **Client** (React Testing Library): every row of AC-P12.
- **Re-check script:** every row of AC-P16, plus the Guard 1 rows.
- **Regression:**
  - An owner with write access on a personal repository connects end to end (200 `{ status: "cloning" }`).
  - An org admin's Start Fresh creates the repository, and the setup that follows is `owned` after one lookup 404 and then a 200.

## Operator Holds

None at plan time. The post-merge flow keeps holds out of this file. The operator-visible surface is the `action-required` review issue (Post-merge step 5), which carries no counts, together with decision rows H1, H2 and M1.

## Follow-up Issues (filed at ship, neutral wording)

- FU-2 "detect-installation and repos routes: resolve the GitHub login with resolveGithubLoginForUser". It should also surface a detect verification fault as retryable (F9, R7, R16).
- FU-3 "Periodic re-verification of repo-binding authorization". It schedules the re-check and notifies solo owners whose binding arm-1 skips (F9).
- FU-5 "Sentry issue-alert rule for repo-setup and repo-create indeterminate outcomes", in `apps/web-platform/infra/sentry/issue-alerts.tf`.

FU-1 is folded in (R8d). FU-4 is covered by #14324 G2 (R14).

At ship, post one neutral comment on #14333: "Follow-up from #14353: this issue tracks moving repo-setup identity matching to the stable account id."

## Dependencies & Risks

- **#14324:** see "#14324 rebase contract".
- **Login keying:** an accepted limitation, removed by #14333 (rows F13a, G9).
- **Stricter Start Fresh:**
  - org members who are not admins, and team co-owners on the founder's personal installation, are refused (row U1);
  - non-owners are refused by the owner gate (G4).
- **Latency:** setup adds a lookup, a possible org-membership probe and a permission call. All are capped by the 20-second deadline. A genuine `not-visible` adds about 3 s from the 404 retry.
- **Rate limits:** a 403 on any read counts as `indeterminate` (503), never `no-write`.
- **Re-check credentials:** the `soleur/prd` service role, plus the App key from `soleur-github-app/prd`, read with a timeout and checked to be non-empty. The script is read-only by construction (Guard 1), and its logging and Sentry are silenced.

## Sharp Edges

- `deepen-plan` Phase 4.6 fails a plan whose `## User-Brand Impact` section is empty or lacks a threshold.
- Any new path that leaves both binding columns non-null must go through `resolveOwningInstallationForRepoDetailed`, with a login read by `resolveGithubLoginForUser` and owner/repo from `parseGithubOwnerRepoStrict`. Never add a fallback outside it.
- Remediating a binding must never be a bare null of `github_installation_id` (G1).
- `role_name` stays out of the write decision.
- Pass `null` as the first argument to every new `reportSilentFallback`. An `Error` there loses the tags (#8629).
- The settings-card refusal state is client-only; after a reload the next Reconnect reproduces it (G2b).
- `.single()` on the `users` read is deliberate (mig 112).
- Test names describe behaviour, never mechanics or real identifiers.
- Never print the re-check's per-binding lines. Always run it with `LOG_LEVEL=silent`, an empty `SENTRY_DSN` and `NODE_NO_WARNINGS=1`.

## References

- ADR-044 (workspace repo ownership), ADR-350 (dual GitHub App)
- PR #14329; learning `2026-12-17-a-degraded-identity-read-must-not-read-as-no-identity.md`
- `decision-challenges.md` in this branch's spec dir (D1-D3, F1-F14, R1-R16, G1-G10)
