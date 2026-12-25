---
title: "fix(web): a failed sign-in token at session end leaves the user's work unsaved to git-data (otp_expired)"
type: fix
date: 2026-12-25
slug: fix-session-end-otp-expired-unsaved-git-data
branch: feat-one-shot-14696-session-end-otp-expired
issue: 14696
closes: 14696
pr: 14705
priority: p2
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

## Overview

Two of four short sessions on 2026-12-25 ended without their commits reaching the shared git-data store, because the
tenant token for the membership check could not be minted (`otp_expired`).

The cause is reproduced. Supabase Auth keeps one sign-in link token per user, so a second `generateLink` deletes the
first one's token. Our own server does this to itself: when a user's cached token is older than 150 s, every request
that arrives at the same moment starts its own mint. Session end is such a moment.

The fix has three parts, plus tests:

1. Requests on one server share one remint when the cached token is stale (the same-server cause).
2. `mintFounderJwt` retries once with a fresh link on `otp_expired` (covers the other server and user sign-ins).
3. The session-end save retries a failed mint before giving up. Three small guards keep the wait safe: a shutdown marks
   every unfinished save, an erased user or workspace is never saved again, and a late lease release no longer ends a newer
   chat's lease.

Spec lacks valid `lane:` (no spec.md) — defaulted to cross-domain (TR2 fail-closed).

## Reproduction (run 2026-12-25)

Run on the dev Supabase project only, with synthesized `tenant-isolation-<16 hex>@soleur.test` users. All were torn
down with `tearDownTenantUser`, which reported ok.

| # | Steps | Result |
|---|---|---|
| E1 | `generateLink` A, `generateLink` B, `verifyOtp` A, `verifyOtp` B | A: 403 `otp_expired`. B: ok |
| E2 | `verifyOtp` B again (token already used) | 403 `otp_expired` |
| E3 | `mint_rate_window.mints_count` around E1 | 0 after A failed, 1 after B succeeded |
| E4 | C, D generated; C fails; fresh E generated and verified; then verify D | E: ok. D: 403 `otp_expired`, killed by E |
| R1 | Real `getFreshTenantClient`, cold cache, 3 callers at once | 3 ok, one mint |
| R2 | Real `getFreshTenantClient`, cache aged 200 s, 3 callers at once | 1 ok, 2 rejected `jwt_mint` |
| P1 | 2 raw minters at once, no retry, 6 trials | 9 of 12 ok, 3 `otp_expired` |
| P2 | 2 raw minters at once, one immediate retry, 7 trials | 13 of 14 ok, 0 `otp_expired`, 1 `over_request_rate_limit` |
| P3 | 2 raw minters at once, one retry after 250 to 750 ms, 7 trials | 14 of 14 ok; all 7 trials had one `otp_expired`, and the retry recovered each; slowest 1,053 ms; `mints_count` 14 |

P3 is the planned design. It covers two overlapping minters; three or more were not measured, because the first attempt at that
(and at P3) was rejected by the per-IP verify limit.

**R2 is the bug.** It uses production code with no change and needs only one server.

### The production failures match

Read-only from Better Stack (`scripts/betterstack-query.sh`, 13:45 to 14:10 UTC):

- web-2, 14:05:18.246 and 14:05:18.263: two failed mints in the same process (pid 7), 17 ms apart. One stack comes from
  `getCurrentRepoUrl`, the other from `replicateToGitData`. In both, the frame below `getFreshTenantClient` is the caller
  that **started** a mint, not one that joined another. So the overlap on web-2 was inside one server.
- web-1, 14:01:27.519: one failed mint from `replicateToGitData`. Its rival is not in the logs, because the mint error is
  reported at most once per user per 5 minutes and a successful mint logs nothing.
- The pattern fits cache age. Session 3 ended about 60 s after its last chat but used a token cached during session 2, and
  session 1 ran 11 minutes. Sessions 2 and 4 ended within about 100 s of starting. Mint times are not logged, so this is
  an inference, not a measurement.

`handleCcCloseQuery` starts two token users itself: the git-data save, and `refreshHeldCount`, which reads the repo URL.
`close_conversation` adds a third, `updateConversationFor`.

### The two callers PRs are ruled out

| PR | What it changed | Verdict |
|---|---|---|
| #14654 | The argument passed to `assertLegacyEngineBinding` in `ws-handler.ts` and `run-routine.ts`, plus one error report | Not the cause: no token call added, moved or removed |
| #14640 | Model traffic relay. No added or removed line mentions the tenant client, a mint, `verifyOtp`, `generateLink`, the save or the close path | Not the cause |

The stale-cache race dates from 2026-05-06 (#3395). The second token user at close dates from 2026-11-18 (#12704), and the
membership check's present form from 2026-12-14 (#13975). #14654 did make new chats work again after migration 210, which
is why sessions ran on 2026-12-25 at all.

## Research Insights

**Supabase Auth source** (`supabase/auth` master, read 2026-12-25):

- `internal/models/one_time_token.go`: `CreateOneTimeToken` calls `ClearOneTimeTokenForUser` first. The migration
  `20240427152123` adds a unique index on `(user_id, token_type)`.
- `internal/api/verify.go`: `verifyTokenHash` returns `otp_expired` when the hash is not found, so "expired" here means
  "replaced or used".
- `internal/api/mail.go`: the user's emailed sign-in code uses the same `RecoveryToken`. A sign-in email requested between
  our two calls also kills our token, and our mint kills an unused emailed code.

**Rate limits:**

- Per founder, 60 mints per hour (`precheck_jwt_mint`). Only a successful `verifyOtp` counts (E3), because the hook runs
  after the token is accepted. The retry adds nothing to the count that a first-time success would not have added.
- Per server IP, GoTrue limits `verifyOtp`, and failed calls count. `supabase/scripts/configure-auth.sh` sets
  `rate_limit_verify: 150` for production (its comment says per hour); `config.toml` sets 30 locally. Dev hit its limit in P2
  and in the first P3 attempt. This is why the mint retries once, 429s are not retried by the save, and mints are shared.

**The precheck row (`runtime_mint_intent`):** the mint writes it before `generateLink`. Migration 050 made the hook require
and consume a row at most 10 s old; migrations 060 and 079 replaced the hook without that check, so the live hook ignores the
row (E1 worked without one). Two facts matter here:

- The row references `auth.users`, so for an erased user the upsert fails with `23503` and no link is made. The retry repeats
  the upsert, which keeps that guard.
- The upsert sends only `user_id`, so `created_at` is not refreshed when the row exists. Restoring migration 050's check as
  written would break minting for every existing user. That belongs to #14619 (open); task 5.3 records it there.

**Code facts:**

- `getFreshTenantClient` (`apps/web-platform/lib/supabase/tenant.ts`): a cold cache shares the pending mint. After a stale
  or denied entry, each caller falls through to its own mint. The doc comment "Concurrent-callers note" accepts this as
  "bounded waste"; E1 shows it is not only waste.
- `replicateToGitData` calls `checkGitDataMembership` once. `indeterminate` writes the backup-pending marker, pages, and
  throws. Both runners (cc and legacy) go through this one function.
- The marker stops a redeploy from deleting the only copy of unsaved work (CTO D1, #13891). `ci-deploy.sh` deletes old copies
  only after the old container has stopped.
- The SIGTERM handler in `server/index.ts` never waits for saves, and its session drain starts new ones. A save killed during
  its first mint leaves no marker today.
- 389 test files mock `@/server/observability`. A new helper imported there is only reached when `otp_expired` occurs.

**Learnings applied** (`knowledge-base/project/learnings/`):

- `2026-06-05-report-error-on-final-recoverability-not-first-failure.md`: report an error only on the final outcome.
- `2026-05-29-mirror-warn-debounce-gates-both-pino-and-sentry.md`: the debounce also hides the log line, so a debounced
  count is a lower bound, and the retry needs its own debounce class.
- `bug-fixes/2026-06-08-handled-error-sentry-event-from-fail-closed-mirror-is-severity-not-crash.md`: a passing
  `jwt_mint` is a warning; `denied_jti` and `rotation` stay errors.
- `bug-fixes/2026-06-04-tenant-mint-failure-needs-self-row-service-role-fallback.md`: no service-role fallback on a path that
  writes. The membership check stays fail-closed.
- `2026-06-03-shared-hook-fetch-coalescing-and-e2e-flake-isolation.md`: wait for callers to settle, not for a call count.
- `test-failures/2026-06-29-wholesale-module-mock-drops-named-exports-needed-by-transitive-siblings.md`: spread
  `importOriginal` in new mocks.

**Premise validation:** #14696 is open; #14654, #14640 and #14397 are merged; `collision-precheck.sh` found only this
branch's own PR #14705. No open PR touches the three source files. No ADR rejects a mint retry.

**Property List**

- P1. Requests for one user on one server never invalidate each other's token.
- P2. A mint whose token was replaced from outside the process still succeeds.
- P3. One failed mint at session end does not lose the save.
- P4. Work stays protected from a redeploy from the start of a save until it settles.
- P5. A page is sent only when the save finally fails.
- P6. A save never re-creates the store or the marker of an erased user or workspace.
- P7. The longer save does not end a newer chat's lease.

**Cut List**

- Cross-server lock or shared token store → P2 → the single retry covers it.
- New retry-delay setting → P2 → the existing `VerifyOtpRetryConfig.baseDelayMs` covers it.
- Backup-pending marker written before the wait → P4 → shutdown marking covers it, without a card, prompt line or marker that
  is wrong while the save is still being retried (four reviewers; CTO replaced D3 and D6).
- Uncached email re-read before the second link → account safety → the foreign key on `runtime_mint_intent.user_id` already
  fails the upsert for an erased user, before any link is made (CTO withdrew D2(b)).
- Background save queue after the final failure → P3 → the marker, the user's card and the next session's save cover it.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## User-Brand Impact

- **If this lands broken, the user experiences:** a session that ends with "Not backed up yet", and a next session on the
  other server that opens without their latest commits. A wrong change to the token cache would block all of a user's
  data reads.
- **If this leaks, the user's data is exposed via:** a cached tenant client returned to the wrong user, or a revoked token
  accepted after the deny check is reordered. The cache stays keyed by user id and the deny check stays before every
  return.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one user losing sight of committed work is enough to lose that user.

`soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases

### Phase 1 — Failing tests first

1.1 Add `apps/web-platform/test/helpers/fake-gotrue-one-token.ts`: a synthesized GoTrue that holds one live token per user.
`generateLink` replaces it. `verifyOtp` succeeds only for the live token, consumes it, and otherwise returns
`{ code: "otp_expired", status: 403 }`. Both yield with `await Promise.resolve()`, so callers interleave and fake timers do not
stall. It counts calls and can replace the token before a chosen `verifyOtp` (the "other server").

1.2 Add `apps/web-platform/test/server/tenant-jwt-overlap.test.ts` with the real `tenant.ts` on that fake (scenarios 1 to 6).

1.3 Add `apps/web-platform/test/git-data-session-end-mint-retry.test.ts` with the real `replicateToGitData`,
`checkGitDataMembership` and `tenant.ts` on that fake (scenarios 7 to 15). Mock only the git and SSH transports. Use real markers
under a temporary `WORKTREE_ROOT`, as `workspace-storage-notice-dispatch.test.ts` does. Set `baseDelayMs: 0` through
`_setVerifyOtpRetryConfigForTest`, and reset the tenant cache and the mirror debounce between tests.

1.4 Extend `worktree-write-lease-lifecycle.test.ts` (scenario 16).

1.5 Run them on the unchanged source and confirm that scenarios 1, 2, 3, 7, 8, 11, 13, 14 and 16 fail for the stated reason.
These runs are the control that the fake can fail.

### Phase 2 — Share one remint per server (`tenant.ts`)

In `getFreshTenantClient`, replace the single `if (inflight)` with a loop:

```ts
let inflight = cache.get(userId);
while (inflight) {
  const entry = await inflight;
  if (await denyProbe(entry.jti, userId)) {
    evictIf(userId, inflight);
  } else if (Date.now() - entry.mintedAt < (entry.ttlSec * 1000) / 4) {
    return entry.client;
  }
  // Another caller may have started the remint while this one awaited: join it.
  const current = cache.get(userId);
  if (!current || current === inflight) break;
  inflight = current;
}
// No await between the break and cache.set, so exactly one caller starts the mint.
```

`now` moves inside the loop because it was read before the awaits. Rewrite the "Concurrent-callers note" and the `cache`
doc comment.

### Phase 3 — Retry the mint once (`tenant.ts`)

In `mintFounderJwt`, put the intent upsert, `generateLink` and the existing 429-retrying `verifyOtp` in one attempt. When the
error `code` is `otp_expired` and this is the first attempt:

- report it with `mirrorWarnWithDebounce`, op and debounce class `mint.otp_expired_retry`;
- wait `baseDelayMs * (0.5 + Math.random())`, which is 250 to 750 ms;
- run a full second attempt: new intent row, new link, new throw-away client.

The wait lets the rival finish first: a fresh link kills the rival's token too (E4).

Declare `rateLimitRetries` outside the attempt. It is both the 429 budget (`maxRetries`) and the backoff exponent, and it never
resets, so one mint makes at most 5 `verifyOtp` calls. The `otp_expired` check runs after the 429 loop, because a backoff leaves
time for a rival to replace the token.

Keep the upsert before every link and say why in a code comment: for an erased user it fails, while `generateLink` would create
a new account for an unknown email.

Add an optional `code?: string` to `RuntimeAuthError`, set from the GoTrue or Postgres error code. Do not widen `cause`, which
`mapRuntimeAuthCauseToErrorCode` switches over exhaustively. Any other error, and a second `otp_expired`, behave as today. Add
`attempts` to the existing `mint.verify_otp_error` extra.

### Phase 4 — Retry the save

4.1 **Retry** (`git-data-client.ts`). `checkGitDataMembership` takes an optional
`mintRetry: { delaysMs: readonly number[]; shouldStop: () => boolean }`. When `getFreshTenantClient` throws a `RuntimeAuthError`
with cause `jwt_mint`, a delay is left and `shouldStop()` is false, log one `warn` with op `git-data-mint-retry`, the attempt
number and the hashed user id, wait, and try again. Never retry:

- `rotation` (the hourly limit will not clear in seconds) or `denied_jti` (a revoked session);
- code `over_request_rate_limit` (more calls spend the limit that other users on the server share);
- code `23503` (the user no longer exists): return `non-member`, with no report, marker or page;
- a membership RPC error or a missing user id.

Send the existing `write-deny` report on every final `indeterminate` outcome, also when a retry ends in a different error, and
never for an attempt that will be retried.

4.2 **Delays** (`git-data-replication.ts`). `replicateToGitData` passes 1 s and 4 s, each with 25% jitter either way so that two
servers do not retry in step. The final failure is unchanged: marker, one page, `GitDataAuthorizationError`. No marker is
written while the save is still being retried, so the storage card and the prompt line never show an unfinished state.

The retry runs before the worktree chain and the replication slot, so a waiting save holds neither. The lease stays held and
keeps its heartbeat, as during a slow push. `authorizeGitDataAccess` (session-start fetch) and `markBackupPending` pass no retry
and do not change.

4.3 **Shutdown marking** (`git-data-replication.ts`, `server/index.ts`). Keep a registry of running saves: an entry from the start
of `replicateToGitData` until it settles (`finally`). Export `markUnfinishedSavesForShutdown()`, which sets a shutdown flag,
writes the backup-pending marker synchronously for every entry, and returns the count. The SIGTERM handler calls it before
`abortAllSessions()` and logs one `warn` with op `git-data-shutdown-unfinished-saves` and the count. A save that starts after the
flag writes its marker first. After the flag, `shouldStop()` is true, so nothing waits. Nothing is awaited and nothing pages: a
deploy with open sessions is normal, and the kept copy is the safety. A save that still finishes clears its marker through the
existing epoch comparison, or keeps it if it had already listed its refs; that is the safe direction.

4.4 **Erased workspace** (`git-data-markers.ts`, `git-data-replication.ts`). Add a reader for the existing tombstone
(`.soleur-markers/.erased/<workspaceErasureTombstoneName(id)>`). Check it inside `writeBackupPending`, which then writes nothing,
and immediately before `provisionGitDataRepo`, where the save stops quietly. The second check must sit inside
`replicateUnderChain`, after the queue waits (120 s each by default), not next to the membership check (CLO condition). A tombstone that cannot be read counts as absent.

4.5 **Late lease release** (`worktree-write-lease.ts`). A chat reopened on the same server during the wait keeps the same lease
generation, and the old handle's release would end it. In the handle's `release()`, after dropping its own entry, skip the
database release while `heldLeases` still has an entry with the same workspace, worktree, host and generation.
`releaseAllHeldLeases` does not change. If this grows beyond `release()`, move it to its own issue (CTO ruling).

4.6 Correct the comments that say every marker write pages: "Every backup-pending write except a pin fault pages"
(`git-data-replication.ts`), "Called on EVERY marker write" (`git-data-availability.ts`), and the comment above
`git_data_unavailable` in `infra/sentry/issue-alerts.tf` (comment only; no resource change).

### Phase 5 — Records and checks

5.1 Amend ADR-033, ADR-348 and ADR-068 (see below).

5.2 Run the checks listed in Acceptance Criteria.

5.3 Open three follow-up issues, each naming #14696 (the first two in milestone "Post-MVP / Later"), and comment on #14619:

- a token mint and an emailed sign-in code void each other, with "a mint that does not use the shared link token" as the
  structural option;
- save again in the background after a final failure, including when the next session runs on the other server;
- **P1, due 2027-01-25 (CLO condition, so not "Post-MVP / Later")**, with this text: "A save authorised before account deletion
  can re-create a solo workspace's erased git-data repo from the other web server. No sweep detects it, and the user was told
  deletion completed. Done when: a store-side or shared-database refusal, or a re-erasure after the owner is gone, covers all
  hosts; existing ownerless repos are counted (count only) and erased. Due 2027-01-25; if missed, the CLO re-rules. If every
  deletion writes a ledger row, update DPD §2.3(ai) first. Ref #14696 #13364 #9066."
- On #14619: the intent upsert is also an erasure guard to keep, and restoring the 10 s check needs `created_at = now()` set by a
  database trigger on insert and update, or every existing user's mint fails.

## Files to Edit

- `apps/web-platform/lib/supabase/tenant.ts`
- `apps/web-platform/server/git-data-client.ts`
- `apps/web-platform/server/git-data-replication.ts`
- `apps/web-platform/server/git-data-markers.ts`
- `apps/web-platform/server/index.ts`
- `apps/web-platform/server/worktree-write-lease.ts`
- `apps/web-platform/server/git-data-availability.ts` (comment)
- `apps/web-platform/infra/sentry/issue-alerts.tf` (comment)
- `apps/web-platform/test/worktree-write-lease-lifecycle.test.ts`
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` 128 to 129 for this plan's
  `credentials_required` line, with the PLACEMENT, TRUTH and NO SUBSTITUTE comment; re-read the value on main before merge)
- `knowledge-base/engineering/architecture/decisions/ADR-033-runtime-jwt-signing-substrate.md`
- `knowledge-base/engineering/architecture/decisions/ADR-348-ws-workspace-state-notice-server-state-frame-re-sent-on-session-start.md`
- `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`

## Files to Create

- `apps/web-platform/test/helpers/fake-gotrue-one-token.ts`
- `apps/web-platform/test/server/tenant-jwt-overlap.test.ts`
- `apps/web-platform/test/git-data-session-end-mint-retry.test.ts`

No migration, workflow, Terraform resource or UI file changes.

## Open Code-Review Overlap

None for the planned source files. Open `code-review` issues #3454, #3242 and #3243 name the two runner files, which this plan no
longer edits.

## Observability

```yaml
liveness_signal:
  what: "git_data_replication_success=1 log marker on every successful save (existing, at most one per minute per process)"
  cadence: "per session-end save"
  alert_target: "Sentry alert git-data-unavailable, email to issue owners, on a save that finally fails"
  configured_in: "apps/web-platform/infra/sentry/issue-alerts.tf, resource sentry_alert.git_data_unavailable"
error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN, and pino to Better Stack (WARN and above)"
  fail_loud: "op=git-data-unavailable phase=session_end, op=write-deny, op=mint.verify_otp_error"
failure_modes:
  - mode: "Token replaced from outside the process, first attempt"
    detection: "warning op=mint.otp_expired_retry, sent from the web process; its rate shows cross-server and sign-in overlap"
    alert_route: "none by design: the mint recovers"
  - mode: "Mint fails twice"
    detection: "error op=mint.verify_otp_error with the GoTrue code and attempts=2"
    alert_route: "Sentry issue"
  - mode: "Save waits for a mint retry"
    detection: "warn log op=git-data-mint-retry with the attempt number, in Better Stack"
    alert_route: "none by design"
  - mode: "Shutdown while saves are unfinished"
    detection: "warn log op=git-data-shutdown-unfinished-saves with the count, in Better Stack; also a marker per save"
    alert_route: "none by design: the old copy is kept, and a page would fire on ordinary deploys"
  - mode: "Save fails after all retries"
    detection: "op=git-data-unavailable phase=session_end"
    alert_route: "email through sentry_alert.git_data_unavailable"
logs:
  where: "Better Stack source soleur-inngest-vector-prd (web host container logs)"
  retention: "Better Stack plan retention, hot window plus archive"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 24h --grep mint.otp_expired_retry --grep mint.verify_otp_error --limit 20"
  expected_output: "mint."
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_* (read-only) — production log rows have no unauthenticated reader"
```

The web server process emits every signal itself. The `op` separates the possible causes: replaced token and recovered,
replaced twice, hourly limit (`rotation`), and revoked (`denied_jti`); `code` separates a per-IP limit from the rest. Debounced
ops give lower-bound counts.

## Architecture Decision (ADR/C4)

### ADR

Amend `ADR-033` with a dated section, "One live link token per user" (task 5.1). It records: Supabase holds one link token per
user across all servers; mints for one user are shared within a process; an `otp_expired` mint is retried once with a new link;
no lock is held across servers; the E1 to E4 and R2 results; and that only accepted tokens count against the 60 per hour.
Rejected: a cross-server lock (a new dependency on every tenant read) and more retries (they spend the per-IP limit).

Amend `ADR-348`, which owns `backup-pending`: a marker written at shutdown is not paged, the one exception to "every marker write
pages", and no marker is written while a save is still being retried.

Amend `ADR-068` with one dated line: only the last handle in a process for a lease generation releases the row.

### C4 views

No change. Read `spec.c4` and `views.c4`, and searched `model.c4` for every actor and system this fix touches: the founder
actor, the web app, API and engine to Supabase edges, the Supabase Auth element, and the shared git-data store. All are already
modeled, no edge describes how a tenant token is minted, and no access relationship changes.
`plugins/soleur/test/c4-count-parity.test.sh` passes.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings of 2026-12-25 are recorded in
`knowledge-base/project/specs/feat-one-shot-14696-session-end-otp-expired/decision-challenges.md`. The shared remint, the single
mint retry and the save retry were confirmed. After plan review the CTO replaced the early marker with shutdown marking, and added
the erased-user and erased-workspace guards. Dissent on record: the single retry narrows the cross-server collision without
removing it; only a mint that does not use the shared link token would.

### Product

**Status:** reviewed
**Assessment:** Signed off by the CPO agent on 2026-12-25 on conditions this plan meets. No stale card: no marker exists while a
save is being retried, so the card shows only a final state. Page on final failure (4.2). Retry only temporary failures (4.1). The
deferred work is tracked (5.3), and User-Brand Impact is filled in.

No UI file is created or edited, so there is no Product/UX gate and no wireframe. Legal: the CLO's ruling on the erasure gap is in
the GDPR gate section. Marketing, operations, sales, finance and support: no implication.

### GDPR gate

**This is not legal review. Findings are heuristic.** Run on this plan 2026-12-25: no findings. It adds no column, table, foreign
key, vendor or cross-border transfer. New log lines carry only the hashed user id.

A save that runs during an erasure could re-create the store or the marker. The race exists today and the wait widens it by about
5 s. Guards 4.1 (user gone) and 4.4 (workspace tombstone) stop it on the same server for solo workspaces. On
the other server it stays possible, and no sweep would find the re-created store. The CLO agent ruled on 2026-12-25 to ship with
that residual, on two conditions: the check sits immediately before provisioning (4.4), and the follow-up is P1 with a due date
(5.3). Shared workspaces are not part of the gap, because their store is kept for the remaining members.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Reproduce with two overlapping mints for one user." [issue #14696] | Reproduction section; Phase 1.1, 1.2 | mapped |
| 2 | "In `mintFounderJwt`, retry once with a fresh `generateLink` when `verifyOtp` returns `otp_expired`." [issue #14696] | Phase 3 | mapped |
| 3 | "At session end, retry the save after a failed mint instead of giving up on the first error." [issue #14696] | Phase 4 | mapped |
| 4 | "Test: a session-end save survives one `otp_expired`." [issue #14696] | Phase 1.3, scenarios 7 and 8 | mapped |
| 5 | "checking the interaction with the per-founder mint rate limit and the precheck row" [brief] | Research Insights; Phase 3; scenarios 3 and 5 | mapped |
| 6 | "Rule in or out the session and sign-in caller changes merged to main on 2026-12-24" [brief] | "The two callers PRs are ruled out" | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1 and the three test files | asks 1, 4 | asked |
| Phase 2 (shared remint) | — | inferred — justification: it is the cause that ask 1 found; without it, several callers on one server each retry and still kill each other's tokens (E4) |
| Phase 3, `tenant.ts` | asks 2, 5 | asked |
| Phase 4.1, 4.2, `git-data-client.ts`, `git-data-replication.ts` | ask 3 | asked |
| Phase 4.3 (shutdown marking), `index.ts` | — | inferred — justification: safety; deploys start and kill saves, and the longer mint and the waits widen the time in which the only copy has no marker |
| Phase 4.4 (tombstone), `git-data-markers.ts` | — | inferred — justification: safety; the wait widens the time in which a save can re-create an erased store |
| Phase 4.5 (lease release) | — | inferred — justification: safety; the retry wait makes an existing race more likely, and that race makes a newer chat's save fail |
| Phase 4.6, two comment-only edits | — | inferred — justification: 4.3 makes those comments false |
| Phase 5.1, three ADRs | — | inferred — justification: plan rule `wg-architecture-decision-is-a-plan-deliverable`; each records behavior that this plan changes |
| Phase 5.3, `preflight-discoverability-test.test.ts` | — | inferred — justification: rule `wg-when-deferring-a-capability-create-a`, and a repo test counts plans that declare a credentialed probe |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `knowledge-base`, `plugins/soleur`
- Planned files: 16 | Estimated changed lines: 750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Non-Goals

- Restoring the hook's intent check (#14619, open).
- A user's emailed sign-in code being killed by a mint, and the reverse. This exists today; Phase 2 makes it rarer. Tracked by
  a follow-up issue (task 5.3).
- Closing the erasure gap on the other server. Tracked with a due date (task 5.3).
- Saving again in the background after the final failure. The next session's save covers it only on the same server; on the
  other server the commits stay behind and the copies can diverge. Tracked by a follow-up issue (task 5.3).
- Retrying a failed membership RPC.
- Repairing the stores of the two affected sessions. Session 4's save kept the newer history on a rescue branch, and the runbook
  path for rescue branches applies.
- The standby pull request for the SSH jump role, the held web-1 replacement pull request, any production infrastructure
  dispatch, and the Codex draft's leftover dev rows.

## Acceptance Criteria

### Pre-merge (PR)

- [ ] AC1. With a stale cache, N concurrent `getFreshTenantClient` calls for one user make exactly one `generateLink` call and
      all resolve; the same holds when the cached token is denied (`tenant.ts`, `getFreshTenantClient`).
- [ ] AC2. `mintFounderJwt` succeeds when its first token was replaced, with 2 `generateLink`, 2 `verifyOtp` and 2 intent
      upserts, and fails with cause `jwt_mint` when both were replaced, with no third attempt (`tenant.ts`, `mintFounderJwt`).
- [ ] AC3. A session-end save whose first token returns `otp_expired` resolves `{ status: "replicated" }`, pushes once, sends no
      page and never writes a backup-pending marker (`git-data-session-end-mint-retry.test.ts`).
- [ ] AC4. A save whose whole first mint fails, and whose next one works, also resolves `replicated`, with no marker written.
- [ ] AC5. A save whose mint always fails stops after 3 checks, writes the marker, sends exactly one page and one `write-deny`
      report, and throws `GitDataAuthorizationError` with reason `indeterminate`. `rotation`, `denied_jti` and
      `over_request_rate_limit` get one check.
- [ ] AC6. `markUnfinishedSavesForShutdown()` writes a marker for every unfinished save before it returns, and after it no save
      waits. A test asserts that `server/index.ts` calls it before `abortAllSessions()`.
- [ ] AC7. For an erased user or a workspace with a tombstone, a running save provisions nothing and writes no marker.
- [ ] AC8. A late release with a live sibling lease makes no database call; the last release makes one.
- [ ] AC9. Scenarios 1, 2, 3, 7, 8, 11, 13, 14 and 16 fail when run against `origin/main` source (evidence in the PR body).
- [ ] AC10. From `apps/web-platform`: `npm run typecheck` and `npm run lint` pass, and
      `npx vitest run --project unit --project repo-wide` passes on these 9 files, with 9 test files listed in the output:
      `test/server/tenant-jwt-overlap.test.ts`, `test/server/tenant-jwt-refresh.test.ts`,
      `test/server/tenant-jwt-asymmetric.test.ts`, `test/git-data-session-end-mint-retry.test.ts`,
      `test/git-data-replication.test.ts`, `test/git-data-replication-prepush-check.test.ts`, `test/git-data-client.test.ts`,
      `test/workspace-storage-notice-dispatch.test.ts`, `test/worktree-write-lease-lifecycle.test.ts`. No existing assertion is
      weakened.
- [ ] AC11. `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` passes, and CI's required `test` check is green
      on the pushed head.
- [ ] AC12. ADR-033, ADR-348 and ADR-068 carry their amendments, the three follow-up issues and the #14619 comment exist, and
      the PR body says `Closes #14696` and `Ref #12867`.

### Post-merge (agent-run, prose steps)

- [ ] AC13. After the release that carries this change, run by hand
      `bash scripts/betterstack-query.sh --since '<deploy time, UTC>' --grep mint.otp_expired_retry --grep mint.verify_otp_error --grep git-data-unavailable --limit 1000`
      and record the count per op on #14696 as a lower bound (debounced). Zero rows is a valid result. A `git-data-unavailable`
      row with `phase=session_end` that follows an `otp_expired` reopens the issue.

## Test Scenarios

All use the one-token fake. No live-dev test is added (CTO ruling D4).

Token (`tenant-jwt-overlap.test.ts`):

1. Given a stale cache, when 3 callers ask at once, then one link is generated and all 3 resolve.
2. Given a denied cached token, when 3 callers ask at once, then one link is generated and no caller gets the denied client.
3. Given another server replaces the token once, then `mintFounderJwt` resolves on the second attempt, with the intent row
   written before each link and one accepted token.
4. Given the token is replaced on both attempts, then it rejects `jwt_mint` with code `otp_expired` after exactly 2 links.
5. Given a 429 and then `otp_expired`, then a new link is generated and the 429 budget is not reset. Given the second intent
   upsert fails, then no second link is generated. Given any other error, then there is one link.
6. Given a shared remint that fails, then every waiting caller rejects and the next call starts a new mint.

Save (`git-data-session-end-mint-retry.test.ts`):

7. Given one `otp_expired` at session end and a rival caller (`getCurrentRepoUrl`) with a stale cache, then both succeed and the
   store is pushed once.
8. Given both attempts of the first mint fail, then there is no second check just before the jittered delay, one after it, the
   save completes, and no marker was ever written.
9. Given the mint always fails, then there are 3 checks, one page, one `write-deny` report, and the marker stays.
10. Given `rotation`, `denied_jti` or `over_request_rate_limit`, then there is one check and no wait. Given a `jwt_mint` and then
    an RPC error, then there is no further wait, one page and one report.
11. Given a save that is waiting and one still in its first mint, when `markUnfinishedSavesForShutdown()` runs, then both markers
    exist when it returns, the count is 2, no page is sent and no further wait starts.
12. Given a save that starts after the flag, then its marker exists before its first check, and a successful push clears it.
13. Given the user is gone (`23503`), then the save ends as a non-member with no retry, marker or page.
14. Given a workspace tombstone that appears during the mint wait or the queue wait and a check that answers `member`, then nothing is provisioned and no
    marker is written.
15. Given a retried check that says non-member, then nothing is pushed and no marker is written.

Lease (`worktree-write-lease-lifecycle.test.ts`):

16. Given two handles for the same lease and generation, when the older one releases, then no database release runs; the last one
    runs it; a different generation still releases.

Scenarios 8 to 11 use fake timers with a pinned `Math.random`, attach the rejection handler before advancing, and use
`advanceTimersByTimeAsync`.

## Risks

- **Two servers can still collide twice.** Each server now makes at most one mint per user at a time, so a double failure needs
  two unlucky overlaps in a row. The save retry then covers session end; other callers behave as today.
- **More sign-in calls when mints keep failing.** One save makes at most 15 `verifyOtp` calls (3 checks of 5), and 429s end it.
- **Longer legacy turn.** The legacy runner awaits the save before `stream_end`, so a mint that keeps failing delays the end of
  the turn by about 5 s plus three mints, up to roughly 20 s with 429 backoff.
- **Reopening on the other server.** The lease stays held during the wait, so a chat opened on the other server in that time gets
  "Workspace is being written by another host", as it does today during a slow push.
- **Shutdown.** A SIGKILL or out-of-memory kill still leaves no marker, as today. A restart that keeps the same copy can show the
  card without a page.
- **Lease residual.** A release that lands between a new acquire's commit and its registration still ends the lease until the
  next heartbeat, about 50 s.
- **A hung mint blocks more callers.** `createServiceClient` sets no fetch timeout. Callers with a cold cache already share this
  risk; callers with a stale cache now share it too.
- **Concurrent edits.** Open pull requests #14681 and #14582 edit the two runner files, which this plan does not touch.

## Sharp Edges

- `git-data-replication.test.ts` runs only in the `repo-wide` vitest project; `--project unit` drops it without an error.
- A plan whose `## User-Brand Impact` section is empty or lacks the threshold fails `deepen-plan` Phase 4.6.
- `vi.mock("@/server/observability")` factories must include `mirrorWarnWithDebounce` in any test that reaches the retry.
- The tenant mocks in `git-data-replication.test.ts`, `git-data-replication-prepush-check.test.ts` and
  `git-data-client.test.ts` define `RuntimeAuthError` without `cause`. Do not make the retry fire on a
  missing cause, or those tests will wait on real timers.
