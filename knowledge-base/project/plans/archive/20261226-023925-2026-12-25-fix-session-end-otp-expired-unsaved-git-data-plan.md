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

## Enhancement Summary

**Deepened on:** 2026-12-25. **Reviews:** four at plan review (simplicity, TypeScript, architecture, flow), an advisor consult and a
sharp-edges pass; five at deepen (user impact, security, test design, observability, consistency). They were aimed at the parts that
had changed, not at every agent in the catalogue. Conflicts went to the CTO and CLO agents.

What changed because of them:

1. No marker is written while a save is being retried. Shutdown handles waiting saves instead, on today's failure path.
2. A leftover deletion tombstone never blocks a live user's saves. Only one that appears during the save stops it.
3. The mint now checks that the token belongs to the requested user.
4. The error detail has its own field name, because a field called `code` would have reached an agent tool.
5. The test plan names the right vitest projects, an existing shutdown test that would break, and controls that can fail.

## Overview

Two of four short sessions on 2026-12-25 ended without their commits reaching the shared git-data store, because the
tenant token for the membership check could not be minted (`otp_expired`).

The cause is reproduced. Supabase Auth keeps one sign-in link token per user, so a second `generateLink` deletes the
first one's token. Our own server does this to itself: when a user's cached token is older than 150 s, every request
that arrives at the same moment starts its own mint. Session end is such a moment.

The fix has three parts, plus tests:

1. Requests on one server share one remint when the cached token is stale (the same-server cause).
2. `mintFounderJwt` retries once with a fresh link on `otp_expired` (covers the other server and user sign-ins).
3. The session-end save retries a failed mint before giving up. Small guards keep the wait safe: a shutdown fails waiting saves at
   once instead of losing them, a save stops if its user or workspace is erased meanwhile, and a late lease release no longer ends
   a newer chat's lease.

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

- The row references `auth.users`, so for a user erased before the upsert it fails with `23503` and no link is made. The retry
  repeats the upsert, which keeps that guard. With an uncached email, `resolveFounderEmail` fails first, with no such code.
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
  its first mint leaves no marker today. `reap_worktrees_generations` keeps every copy that holds a marker, and
  `sentry_alert.workspaces_luks_drift` emails for each one, so marking every open save would email on ordinary deploys.
- `mintFounderJwt` never compares the token's `sub` with the requested user, and `emailCache` lives as long as the process.
- `email_send` in `email-triage-tools.ts` returns `error.code` to the agent whenever an error has that field.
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
- P4. A save that is being retried is no less protected from a redeploy than it is today.
- P5. A page is sent only when the save finally fails.
- P6. The retry does not widen the time in which a save can re-create an erased store or marker.
- P7. The longer save does not end a newer chat's lease.

**Cut List**

- Cross-server lock or shared token store → P2 → the single retry covers it.
- New retry-delay setting → P2 → the existing `VerifyOtpRetryConfig.baseDelayMs` covers it.
- Marker written before the wait → P4 → failing waiting saves at shutdown covers it, without a wrong card, prompt line or marker
  while the save is still being retried (CTO replaced D3 and D6).
- Marking every running save at shutdown → P4 → more than today's protection, at the cost of a kept copy and an email on ordinary
  deploys; the older gap goes to a follow-up issue (CTO).
- Uncached email re-read before the second link → account safety → the foreign key on `runtime_mint_intent.user_id` covers a user
  erased before the upsert, and the `sub` check in Phase 3 covers a changed email (CTO withdrew D2(b)).
- Background save queue after the final failure → P3 → the marker, the user's card and the next session's save cover it.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## User-Brand Impact

- **If this lands broken, the user experiences:** a session that ends with "Not backed up yet", and a next session on the
  other server that opens without their latest commits. A wrong change to the token cache would block all of a user's
  data reads.
- **Failure modes of this design:** a deploy during a save can leave commits only in a kept copy that the app cannot reach, and the
  next session shows older work (today's behavior; task 5.3 tracks it). A save stopped by mistake as "erased" would go unsaved,
  so only a tombstone that appears during the save stops it, and each stop is logged.
- **If this leaks, the user's data is exposed via:** a cached tenant client returned to the wrong user, or a revoked token
  accepted after the deny check is reordered. The cache stays keyed by user id, the deny check stays before every
  return, and the token's `sub` must match the requested user.
- **Accepted costs a user can meet:** a chat turn that ends late (up to about 95 s of authorization, plus the queue waits a save
  already had, now also behind a save of the other bundle); one shared mint that holds the user's chats and pages for at most 20 s; a
  revoked token accepted for up to 150 s when the deny lookup does not answer within 10 s; an emailed sign-in code voided by the
  retry (#14714); a page for a save that a shutdown marked and that then completed, whose marker clears. SIGKILL and an
  out-of-memory kill run no handler, so a save they end leaves no marker or page, as today. While a save waits, a chat opened on
  the other server is refused. An erased user's store can be created again, and the marker of a removed or deleted member can
  come back (#14711).
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one user losing sight of committed work is enough to lose that user.

`soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases

### Phase 1 — Failing tests first

1.1 Add `apps/web-platform/test/helpers/fake-gotrue-one-token.ts`: a synthesized GoTrue that holds one live token per user.
`generateLink` replaces it. `verifyOtp` succeeds only for the live token, consumes it, and otherwise returns
`{ code: "otp_expired", status: 403 }`. Both yield with `await Promise.resolve()`, so callers interleave and fake timers do not
stall. It issues a unique `jti` and the right `sub`, counts calls, can hold a `verifyOtp`, can replace the token before a chosen
`verifyOtp` (the "other server"), and can return a scripted 429, `mint_rate_exceeded`, `23503` or `user_not_found`.

1.2 Add `apps/web-platform/test/server/tenant-jwt-overlap.test.ts` with the real `tenant.ts` on that fake (scenarios 1 to 7). Use a
new user id per test, because `emailCache` has no reset.

1.3 Add `apps/web-platform/test/git-data-session-end-mint-retry.test.ts` with the real `replicateToGitData`,
`checkGitDataMembership` and `tenant.ts` on that fake (scenarios 8 to 16):

- mock `@/lib/supabase/service`, `createClient` in `@supabase/supabase-js`, `git-auth`, `workspace-local-git` and `execFileSync`,
  combining the mocks of `tenant-jwt-refresh.test.ts` and `git-data-client.test.ts`; spy on `observability` and
  `git-data-availability` by spreading `importOriginal`;
- use real markers under a temporary `WORKTREE_ROOT`, and count calls of the real `writeGitDataMarker`, because a successful save
  clears its marker and the end state alone proves nothing;
- in `beforeEach`, reset the tenant cache, the mirror debounce and the shutdown state (`__resetSaveShutdownForTest()`).

1.4 Extend `worktree-write-lease-lifecycle.test.ts` (scenario 17) and `server-index-boot-pin-line.test.ts` (scenario 18). The second
file runs the real SIGTERM handler with a mock of `git-data-replication` that has one export, so it breaks without this edit.

1.5 Run them on `origin/main` source plus an inert stub of the new exports, so that a failure is an assertion and not a missing
symbol. Scenarios 1 to 11, 13, 15, 16a, 16b, 17 and 18 must fail for the stated reason. The controls, which pass on both, are 12, 14,
16c and the "any other error" case of 5.

### Phase 2 — Share one remint per server (`tenant.ts`)

In `getFreshTenantClient`, replace the single `if (inflight)` with a loop:

```ts
let inflight = cache.get(userId);
while (inflight) {
  const entry = await inflight;
  const denied = await denyProbe(entry.jti, userId);
  if (!denied && Date.now() - entry.mintedAt < (entry.ttlSec * 1000) / 4) return entry.client;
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

3.1 In `mintFounderJwt`, put the intent upsert, `generateLink` and the existing 429-retrying `verifyOtp` in one attempt. When the
error `code` is `otp_expired` and this is the first attempt:

- report it with `mirrorWarnWithDebounce(null, …)`, `feature: "tenant-jwt"`, op and debounce class `mint.otp_expired_retry`, and a
  message that no other op uses, so Sentry does not group it with the final failure;
- wait `baseDelayMs * (0.5 + Math.random())`, which is 250 to 750 ms;
- run a full second attempt: new intent row, new link, new throw-away client.

The wait lets the rival finish first: a fresh link kills the rival's token too (E4).

Declare `rateLimitRetries` outside the attempt. It is both the 429 budget (`maxRetries`) and the backoff exponent, and it never
resets, so one mint makes at most 5 `verifyOtp` calls. The `otp_expired` check runs after the 429 loop, because a backoff leaves
time for a rival to replace the token.

3.2 Keep the upsert before every link and say why in a code comment: for an erased user it fails, while `generateLink` would create
a new account for an unknown email.

3.3 Before returning, compare the token's `sub` with `userId`, ignoring case. On a mismatch, delete the `emailCache` entry, report
`mint.sub_mismatch` at error level without the other account's id, and throw `jwt_mint`.

3.4 Give `RuntimeAuthError` an optional field:
`readonly mintFailure?: "otp_expired" | "over_request_rate_limit" | "user_gone"`. `user_gone` means upsert code `23503`, or
`getUserById` answering `user_not_found` in `resolveFounderEmail`. Do not call the field `code` (`email_send` would pass it to the
agent), and do not widen `cause`, which `mapRuntimeAuthCauseToErrorCode` switches over exhaustively. Raw codes go only to the
server-side report: add `code` and `attempts` to the `mint.verify_otp_error` extra.

Any other error, and a second `otp_expired`, behave as today.

3.5 Callers wait at most 20 s for one mint (`callMint`), then get `jwt_mint` and one `mint.deadline_exceeded` report. No call in a
mint has a timeout of its own, and every caller of the user joins the same promise. A mint past its deadline sends no link. The deny
probe and the membership RPC get 10 s each (`lib/supabase/rpc-deadline.ts`).

3.6 `RuntimeAuthError` answers `instanceof` by a `Symbol.for` brand, because an error made in one bundle's copy of the module can
reach a caller in the other.

### Phase 4 — Retry the save

4.1 **Retry** (`git-data-client.ts`). `checkGitDataMembership` takes an optional
`mintRetryDelayMs: (check: number) => number | undefined`, the wait before the next check, or undefined when the failure is final.
When `getFreshTenantClient` throws a retryable `RuntimeAuthError` and a delay is returned, log one `warn` with op
`git-data-mint-retry`, the check number, `cause`, `mintFailure` and the hashed user id, wait, and try the mint again. Never retry:

- `rotation` (the hourly limit will not clear in seconds) or `denied_jti` (a revoked session);
- `mintFailure: "over_request_rate_limit"` (more calls spend the limit that other users on the server share);
- `mintFailure: "user_gone"`: return `non-member` for every caller, with no `write-deny` report, marker or page. The existing
  `mint.intent_upsert_error` report stays;
- a membership RPC error or a missing user id.

Send the existing `write-deny` report on every final `indeterminate` outcome, also when a retry ends in a different error, and
never for an attempt that will be retried. Add `cause`, `mintFailure` and the check number to it.

4.2 **Delays** (`git-data-replication.ts`). `replicateToGitData` passes 1 s and 4 s, each with 25% jitter either way so that two
servers do not retry in step. The final failure is unchanged: marker, one page, `GitDataAuthorizationError`. No marker is written
while the save is still being retried, so the storage card and the prompt line never show an unfinished state.

The retry runs before the worktree chain and the replication slot, so a waiting save holds neither. The lease stays held and
keeps its heartbeat, as during a slow push. `authorizeGitDataAccess` (session-start fetch) and `markBackupPending` pass no retry.

4.3 **Shutdown** (`git-data-replication.ts`, `server/index.ts`, `server/crash-handlers.ts`). A save that is being authorized, or is
queued for the worktree chain or a slot, has written nothing and still has its whole push ahead. Register each save at its start and
drop it in the tick in which the marker epoch is read, just before the store check; register it again while the membership re-check
after a failed push is pending. Export `failWaitingSavesForShutdown()`, which sets a shutdown flag, synchronously writes the marker and sends the
existing page for every registered save, and returns how many it marked (an erased workspace is skipped and not counted). A flag on
the save prevents a second page. SIGTERM (before `abortAllSessions()`) and a fatal crash (before the Sentry capture) call it and log
one `warn` with op `git-data-shutdown-waiting-saves` and the count, including 0. Nothing is awaited. After the flag, a failing mint
goes straight to the final failure. A save that still finishes clears its marker through the existing epoch comparison. A save that
has begun its store check or push, or that starts after the flag, is not marked (task 5.3).

The registry, the flag, the marker epochs and the worktree chains live on `globalThis` under `Symbol.for`, and so do the held leases
with their token counter and the token cache of Phase 2: the custom server bundle and the Next.js bundle each load their own copy
of these modules in one process.

4.4 **Erasure during the save** (`git-data-markers.ts`, `git-data-replication.ts`). Add a reader for the existing tombstone
(`.soleur-markers/.erased/<workspaceErasureTombstoneName(id)>`). Read it once at the start of `replicateToGitData`, before the first
membership check and never per retry. Stop the save only if the tombstone was absent then and is present now. Check that:

- immediately before each marker write in this save, which is then skipped;
- immediately before `provisionGitDataRepo`, inside `replicateUnderChain` and after the queue waits (120 s each by default).

A stop logs one `warn` with op `git-data-save-erased-workspace`, the hashed workspace id and where it stopped. A tombstone that was
there from the start does not stop anything: `deleteAccount` writes it long before the auth user is deleted, more than 20 later
steps can fail, and nothing removes it, so it can belong to a live user. A read error other than "not found" is reported; at the
start it counts as present and later as absent, so it never stops a save (CTO R5.7, CLO L2).

4.5 **Late lease release** (`worktree-write-lease.ts`). A chat reopened on the same server during the wait keeps the same lease
generation, and the old handle's release would end it. In the handle's `release()`, after dropping its own entry, skip the
database release while `heldLeases` still has an entry with the same workspace, worktree, host and generation.
`releaseAllHeldLeases` does not change. If this grows beyond `release()`, move it to its own issue (CTO ruling).

### Phase 5 — Records and checks

5.1 Amend ADR-033 and ADR-068 (see below).

5.2 Run the checks listed in Acceptance Criteria.

5.3 Open five follow-up issues, each naming #14696, and comment on #14619. The first is P1; the others go to milestone "Post-MVP /
Later":

- **P1, due 2027-01-25 (CLO condition)**, with this text: "A save authorised before account deletion can re-create a solo
  workspace's erased git-data repo from any web server. No sweep detects it, and the user was told deletion completed. Two cases
  stay open on the same server: a save that starts after the tombstone is written but before the auth user is gone, and a repeated
  deletion whose tombstone already exists. Done when: a store-side or shared-database refusal, or a re-erasure after the owner is
  gone, covers all hosts; existing ownerless repos are counted (count only) and erased. Due 2027-01-25; if missed, the CLO
  re-rules. If every deletion writes a ledger row, update DPD §2.3(ai) first. Ref #14696 #13364 #9066."
- After an aborted account deletion, the leftover tombstone makes the redeploy reap delete a live user's kept copy, marked or not. The
  reap also copies it into the new generation, where it can stop a save that is running then.
- A deploy loses work with no marker: a save killed in its push or started after SIGTERM, and a legacy turn aborted before it saves.
  Link it to #13997, which covers reaching kept copies.
- A token mint and an emailed sign-in code void each other, with "a mint that does not use the shared link token" as the
  structural option.
- Save again in the background after a final failure, including when the next session runs on the other server.

On #14619: the intent upsert is also an erasure guard to keep, and restoring the 10 s check needs `created_at = now()` set by a
database trigger on insert and update, or every existing user's mint fails.

## Files to Edit

- `apps/web-platform/lib/supabase/tenant.ts`
- `apps/web-platform/server/git-data-client.ts`
- `apps/web-platform/server/git-data-replication.ts`
- `apps/web-platform/server/git-data-markers.ts`
- `apps/web-platform/server/index.ts`
- `apps/web-platform/server/crash-handlers.ts`
- `apps/web-platform/server/worktree-write-lease.ts`
- `apps/web-platform/test/worktree-write-lease-lifecycle.test.ts`
- `apps/web-platform/test/server-index-boot-pin-line.test.ts`
- `apps/web-platform/test/crash-handlers.test.ts`
- `apps/web-platform/test/sentry-git-data-unavailable-alert-op-contract.test.ts` (the paging call-site census)
- `knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md`
- `apps/web-platform/test/server/tenant-jwt-refresh.test.ts` (its default `sub` must match the requested user where a mint is
  expected to succeed; no assertion is weakened)
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` 128 to 129 for this plan's
  `credentials_required` line, with the PLACEMENT, TRUTH and NO SUBSTITUTE comment; re-read the value on main before merge)
- `knowledge-base/engineering/architecture/decisions/ADR-033-runtime-jwt-signing-substrate.md`
- `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`

## Files to Create

- `apps/web-platform/lib/supabase/rpc-deadline.ts`
- `apps/web-platform/test/helpers/fake-gotrue-one-token.ts`
- `apps/web-platform/test/server/tenant-jwt-overlap.test.ts`
- `apps/web-platform/test/git-data-session-end-mint-retry.test.ts`

No migration, workflow, Terraform or UI file changes.

## Open Code-Review Overlap

None for the planned source files. Open `code-review` issues #3454, #3242 and #3243 name the two runner files, which this plan no
longer edits.

## Observability

```yaml
liveness_signal:
  what: "git_data_replication_success=1 log marker on successful saves (existing; at most one per minute per process and transient_retried value)"
  cadence: "per session-end save"
  alert_target: "Sentry alert git-data-unavailable, email to issue owners, on a save that finally fails"
  configured_in: "apps/web-platform/infra/sentry/issue-alerts.tf, resource sentry_alert.git_data_unavailable"
error_reporting:
  destination: "Better Stack (pino WARN and above) and Sentry web-platform via SENTRY_DSN"
  fail_loud: "op=git-data-unavailable phase=session_end, op=write-deny, op=mint.verify_otp_error, op=mint.sub_mismatch"
failure_modes:
  - mode: "Token replaced from outside the process, first attempt"
    detection: "warn op=mint.otp_expired_retry from the web process; debounced, so a lower bound of cross-server and sign-in overlap"
    alert_route: "none by design: the mint recovers"
  - mode: "Mint fails twice"
    detection: "Better Stack row op=mint.verify_otp_error with code and attempts=2, or attempts=1 with code=otp_expired when no time was left for the retry (the Sentry copy is tagged pino-mirror, see #8629)"
    alert_route: "none: a lost save pages through git-data-unavailable"
  - mode: "Save waits for a mint retry"
    detection: "warn op=git-data-mint-retry with cause, mintFailure and the check number"
    alert_route: "none by design"
  - mode: "Mint never answers"
    detection: "error op=mint.deadline_exceeded after 20 s"
    alert_route: "none: a lost save pages through git-data-unavailable"
  - mode: "Email lookup or link request fails, or the token has no jti"
    detection: "error op=mint.get_user_error, op=mint.generate_link_error (a Sentry copy can be tagged pino-mirror, see #8629) or op=mint.jti_missing"
    alert_route: "none: a lost save pages through git-data-unavailable"
  - mode: "Token belongs to another user"
    detection: "error op=mint.sub_mismatch"
    alert_route: "none dedicated; the row is in Better Stack and Sentry"
  - mode: "Save stopped because its workspace was erased meanwhile"
    detection: "warn op=git-data-save-erased-workspace with the hashed workspace id and where it stopped"
    alert_route: "none by design"
  - mode: "User no longer exists"
    detection: "warn op=git-data-user-gone; op=mint.intent_upsert_error as well when the intent row was refused"
    alert_route: "none by design"
  - mode: "Deny lookup fails or does not answer within 10 s"
    detection: "error op=is_jti_denied.error; the token is accepted"
    alert_route: "none dedicated; the row is in Better Stack and Sentry"
  - mode: "Erasure tombstone cannot be read"
    detection: "error op=workspace-erasure-tombstone-read"
    alert_route: "none dedicated; the row is in Better Stack and Sentry"
  - mode: "Shutdown or crash before a save is pushed"
    detection: "warn op=git-data-shutdown-waiting-saves with the count, on every SIGTERM and fatal crash; op=git-data-unavailable for each such save"
    alert_route: "email through sentry_alert.git_data_unavailable"
  - mode: "Save fails after all retries"
    detection: "op=git-data-unavailable phase=session_end; op=write-deny carries cause, mintFailure and the check number (Better Stack only: the Sentry copy is tagged pino-mirror, see #8629)"
    alert_route: "email through sentry_alert.git_data_unavailable"
logs:
  where: "Better Stack source soleur-inngest-vector-prd (web host container logs)"
  retention: "Better Stack plan retention, hot window plus archive"
discoverability_test:
  command: "bash scripts/betterstack-query.sh --since 24h --grep git_data_replication_success=1 --grep mint.otp_expired_retry --limit 20"
  expected_output: "git_data_replication_success=1"
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_* (read-only), run under doppler run -p soleur -c prd_terraform — production log rows have no unauthenticated reader"
```

The web server process emits every signal itself. `cause` and `mintFailure` separate a replaced token, the per-IP limit, the hourly
limit (`rotation`), a revoked session (`denied_jti`) and an erased user. The `mint.*` rows are debounced, so their counts are lower
bounds.

## Architecture Decision (ADR/C4)

### ADR

Amend `ADR-033` with a dated section, "One live link token per user" (task 5.1). It records: Supabase holds one link token per
user across all servers; mints for one user are shared within a process; an `otp_expired` mint is retried once with a new link;
no lock is held across servers; the E1 to E4 and R2 results; the `sub` check; and that only accepted tokens count against the 60 per hour.
Rejected: a cross-server lock (a new dependency on every tenant read) and more retries (they spend the per-IP limit).

ADR-348 needs no change: every marker write still pages, and no marker exists while a save is being retried.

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
**Assessment:** The CTO agent's rulings of 2026-12-25 are recorded in
`knowledge-base/project/specs/archive/20261226-023925-feat-one-shot-14696-session-end-otp-expired/decision-challenges.md`. The shared remint, the single
mint retry and the save retry were confirmed. Two first rulings were replaced after review found new code evidence: the early marker,
and stopping on any tombstone. Dissent on record: the single retry narrows the cross-server collision without removing it; only a
mint that does not use the shared link token would.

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

A save that runs during an erasure could re-create the store or the marker. The race exists today, and the wait widens it by about
5 s. Guards 4.1 (user gone) and 4.4 (tombstone appeared during the save) close the part that the wait adds on the same server for
solo workspaces. They do not close the whole race, on this server or the other, and no sweep would find a re-created store. The CLO
agent ruled on 2026-12-25 to ship with that residual, on these conditions: the tombstone baseline is read once before the first
membership check and re-checked immediately before provisioning (4.4), the follow-up is P1 with a due date and names both open cases
(5.3), and the pull request does not claim that the same server is fully covered. Shared workspaces are not part of the gap,
because their store is kept for the remaining members.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Reproduce with two overlapping mints for one user." [issue #14696] | Reproduction section; Phase 1.1, 1.2 | mapped |
| 2 | "In `mintFounderJwt`, retry once with a fresh `generateLink` when `verifyOtp` returns `otp_expired`." [issue #14696] | Phase 3 | mapped |
| 3 | "At session end, retry the save after a failed mint instead of giving up on the first error." [issue #14696] | Phase 4 | mapped |
| 4 | "Test: a session-end save survives one `otp_expired`." [issue #14696] | Phase 1.3, scenarios 8 and 10 | mapped |
| 5 | "checking the interaction with the per-founder mint rate limit and the precheck row" [brief] | Research Insights; Phase 3; scenarios 3 and 5 | mapped |
| 6 | "Rule in or out the session and sign-in caller changes merged to main on 2026-12-24" [brief] | "The two callers PRs are ruled out" | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1 and the three test files | asks 1, 4 | asked |
| Phase 2 (shared remint) | — | inferred — justification: it is the cause that ask 1 found; without it, several callers on one server each retry and still kill each other's tokens (E4) |
| Phase 3, `tenant.ts` | asks 2, 5 | asked |
| Phase 4.1, 4.2, `git-data-client.ts`, `git-data-replication.ts` | ask 3 | asked |
| Phase 3.3 (`sub` check) | — | inferred — justification: safety; the rewritten function could return another account's client after an email change, and nothing checks it |
| Phase 4.3 (shutdown), `index.ts`, `server-index-boot-pin-line.test.ts` | — | inferred — justification: safety; without it the wait would lose the marker and page that a first failure sends today |
| Phase 4.4 (tombstone), `git-data-markers.ts` | — | inferred — justification: safety; the wait widens the time in which a save can re-create an erased store |
| Phase 4.5 (lease release) | — | inferred — justification: safety; the retry wait makes an existing race more likely, and that race makes a newer chat's save fail |
| Phase 5.1, two ADRs | — | inferred — justification: plan rule `wg-architecture-decision-is-a-plan-deliverable`; each records behavior that this plan changes |
| Phase 5.3, `preflight-discoverability-test.test.ts` | — | inferred — justification: rule `wg-when-deferring-a-capability-create-a`, and a repo test counts plans that declare a credentialed probe |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `knowledge-base`, `plugins/soleur`
- Planned files: 15 | Estimated changed lines: 750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Non-Goals

- Restoring the hook's intent check (#14619, open).
- A user's emailed sign-in code being killed by a mint, and the reverse. This exists today. Phase 2 makes
  it rarer, but the retries of Phases 3 and 4 add a new way: when an emailed code voided the mint's token, the fresh link voids that
  code, which the user then types in vain (accepted, CTO R5.10). Tracked by a follow-up issue (task 5.3).
- Closing the rest of the erasure race. Tracked with a due date (task 5.3).
- Protecting saves that a deploy kills in their push or that start after SIGTERM, and legacy turns aborted before they save (task 5.3).
- Saving again in the background after the final failure. The next session's save covers it only on the same server; on the
  other server the commits stay behind and the copies can diverge. Tracked by a follow-up issue (task 5.3).
- Retrying a failed membership RPC.
- A default timeout for every Supabase call in `lib/supabase/service.ts`.
- Repairing the stores of the two affected sessions. Session 4's save kept the newer history on a rescue branch, and the runbook
  path for rescue branches applies.
- The standby pull request for the SSH jump role, the held web-1 replacement pull request, any production infrastructure
  dispatch, and the Codex draft's leftover dev rows.

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1. With a stale cache, N concurrent `getFreshTenantClient` calls for one user make exactly one `generateLink` call and
      all resolve; the same holds when the cached token is denied (`tenant.ts`, `getFreshTenantClient`).
- [x] AC2. `mintFounderJwt` succeeds when its first token was replaced, with 2 `generateLink`, 2 `verifyOtp` and 2 intent
      upserts, and fails with cause `jwt_mint` when both were replaced, with no third attempt (`tenant.ts`, `mintFounderJwt`).
- [x] AC3. A token whose `sub` is another user is never returned (`tenant.ts`, `mintFounderJwt`).
- [x] AC4. A session-end save whose first token returns `otp_expired` resolves `{ status: "replicated" }`, pushes once, sends no
      page and never writes a backup-pending marker. So does a save whose whole first mint fails and whose next one works
      (`git-data-session-end-mint-retry.test.ts`).
- [x] AC5. A save whose mint always fails stops after 3 checks, writes the marker, sends exactly one page and one `write-deny`
      report, and throws `GitDataAuthorizationError` with reason `indeterminate`. `rotation`, `denied_jti` and
      `over_request_rate_limit` get one check.
- [x] AC6. When `failWaitingSavesForShutdown()` returns, every save that is being authorized, is queued, or waits for the
      membership re-check after a failed push has its marker and exactly one page. A save that has begun its store check or push
      has neither. Saves of the other module copy are included.
      `server-index-boot-pin-line.test.ts` runs the captured SIGTERM handler and sees this call once, before `abortAllSessions()`.
- [x] AC7. A save whose user is gone, or whose workspace tombstone appears during the save, provisions nothing and writes no
      marker. A save whose tombstone existed at its start replicates normally.
- [x] AC8. A late release with a live sibling lease makes no database call; the last release makes one.
- [x] AC9. On `origin/main` source plus an inert stub of the new exports, scenarios 1 to 11, 13, 15, 16a, 16b, 17 and 18 fail on an
      assertion (evidence in the PR body).
- [x] AC10. From `apps/web-platform`: `npm run typecheck` and `npm run lint` pass, and
      `npx vitest run --project unit --project repo-wide` passes on these 10 files, with 10 test files listed in the output:
      `test/server/tenant-jwt-overlap.test.ts`, `test/server/tenant-jwt-refresh.test.ts`,
      `test/server/tenant-jwt-asymmetric.test.ts`, `test/git-data-session-end-mint-retry.test.ts`,
      `test/git-data-replication.test.ts`, `test/git-data-replication-prepush-check.test.ts`, `test/git-data-client.test.ts`,
      `test/workspace-storage-notice-dispatch.test.ts`, `test/worktree-write-lease-lifecycle.test.ts`,
      `test/server-index-boot-pin-line.test.ts`. No existing assertion is weakened.
- [ ] AC11. `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` passes, and CI's required `test` check is green
      on the pushed head.
- [x] AC12. ADR-033 and ADR-068 carry their amendments, the five follow-up issues and the #14619 comment exist, and the PR body
      says `Closes #14696` and `Ref #12867` and states the erasure residual (CLO condition).

### Post-merge (agent-run, prose steps)

- [ ] AC13. After the release that carries this change, the agent that leads the merge runs this by hand (`soleur:postmerge` does not
      run prose steps):
      `doppler run -p soleur -c prd_terraform -- bash scripts/betterstack-query.sh --since '<deploy time, UTC>' --grep mint.otp_expired_retry --grep mint.verify_otp_error --grep write-deny --grep git-data-mint-retry --grep git-data-shutdown-waiting-saves --grep git-data-save-erased-workspace --grep git-data-user-gone --grep mint.sub_mismatch --grep mint.deadline_exceeded --grep mint.get_user_error --grep mint.generate_link_error --grep mint.jti_missing --grep is_jti_denied.error --grep workspace-erasure-tombstone-read --grep git-data-unavailable --grep git_data_replication_success=1 --limit 1000`
      and records the count per op on #14696 as a lower bound (debounced). Zero rows is a valid result only when the
      same query returns at least one `git_data_replication_success=1` row (the query works and a save ran). A `write-deny` row with
      `mintFailure=otp_expired` reopens the issue; join it to the mint rows on `userIdHash`.

## Test Scenarios

All use the one-token fake. No live-dev test is added (CTO ruling D4).

Token (`tenant-jwt-overlap.test.ts`):

1. Given a stale cache, when 3 callers ask at once, then one link is generated and all 3 resolve.
2. Given a denied cached token, when 3 callers ask at once, then one link is generated and no caller gets the denied client.
3. Given another server replaces the token once, then `mintFounderJwt` resolves on the second attempt, with the intent row
   written before each link and one accepted token. With `baseDelayMs` 500 and `Math.random` pinned to 0, there is no second link at
   249 ms and one at 250 ms.
4. Given the token is replaced on both attempts, then it rejects `jwt_mint` with `mintFailure: "otp_expired"` after exactly 2 links.
5. Given a 429 and then `otp_expired`, then a new link is generated and the 429 budget is not reset. Given the second intent
   upsert fails, then no second link is generated. Control: given any other error, there is one link.
6. Given a shared remint that fails, then every waiting caller rejects after one link for the whole burst, and the next call starts a
   new mint.
7. Given a token whose `sub` is another user, then the mint rejects, the cached email is dropped, and the report has no other id.

Save (`git-data-session-end-mint-retry.test.ts`):

8. Given a cold cache and one replaced token, then one `otp_expired` is seen, there are 2 links and 1 membership check, and the store
   is pushed once.
9. Given a stale cache and a concurrent `getCurrentRepoUrl`, then there is 1 link, the URL is returned and the store is pushed once.
10. Given both attempts of the first mint fail, with `Math.random` pinned to 0, then there is no second check at 749 ms and one at
    750 ms, the save completes, and `writeGitDataMarker` was never called.
11. Given the mint always fails, then there are 3 checks, one page, one `write-deny` report, and the marker stays.
12. Control. Given `rotation`, `denied_jti` or `over_request_rate_limit`, then there is one check and no wait. Given a `jwt_mint` and
    then an RPC error, then there is no further wait, one page and one report.
13. Given a save in its first mint, in the mint's own retry wait, in the save's wait, queued behind a sibling, waiting for a slot, or
    in the re-check after a failed push, when `failWaitingSavesForShutdown()` runs, then it has its marker and one page when the call
    returns, and never pages again. A save that lists the store or is pushing, has settled, whose user is no longer a member, or
    whose workspace was erased gets neither. A marked save that completes clears its marker; a sibling's push that had already begun
    does not.
14. Control. Given the shutdown flag, when a mint fails, then there is one check, the marker and one page, with no wait.
15. Given a user deleted after a first successful mint (`23503`), or an uncached email and `user_not_found`, then the save ends as a
    non-member with no retry, marker or page.
16. Tombstones: (a) one appears while the save is queued behind another, then nothing is provisioned; (b) one appears during the wait
    and the mint keeps failing, then no marker is written, or the mint recovers, then nothing is provisioned; (c) control: one existed
    before the save started, then it replicates; (d) a read fails with a disk error, then the save goes on.

Lease and shutdown order:

17. Given two handles for the same lease and generation, when the older one releases, then no database release runs; the last one
    runs it; a different generation or a different worktree still releases.
18. Given SIGTERM, then the handler calls `failWaitingSavesForShutdown` once, before `abortAllSessions`. Given a fatal crash, then it
    is called once, before the capture.

Added in review:

19. Two copies of `tenant.ts`: callers share one mint, and an error from one copy is a `RuntimeAuthError` in the other.
20. Given a mint that never answers, then all callers reject at 20 s, the next call mints, the late answer changes nothing, and an
    abandoned mint sends no link, first or second, and sends no retry. A save spends one check on it. A deny lookup or a membership lookup that never answers ends after
    10 s.
21. Two copies of `git-data-replication.ts` and `worktree-write-lease.ts`: the shutdown, the marker epochs, the worktree chain and the
    leases are shared.
22. The per-IP limit on `getUserById` or `generateLink` is not retried; a JSON `null` payload is a `RuntimeAuthError`.

Timer scenarios attach the rejection handler before advancing and use `advanceTimersByTimeAsync`. Save scenarios set `baseDelayMs: 0`
through `_setVerifyOtpRetryConfigForTest`, so only the save's own delay is measured.

## Risks

- **Two servers can still collide twice.** Each server now makes at most one mint per user at a time, so a double failure needs
  two unlucky overlaps in a row. The save retry then covers session end; other callers behave as today.
- **More sign-in calls when mints keep failing.** One save makes at most 15 `verifyOtp` calls (3 checks of 5), and 429s end it.
- **Longer legacy turn.** The legacy runner awaits the save before `stream_end`, so a mint that keeps failing delays the end of
  the turn by about 5 s plus three mints, up to roughly 20 s with 429 backoff, about 75 s when no call ever answers, and at most
  about 95 s (the third mint answers just in time and both lookups after it hang).
- **Reopening on the other server.** The lease stays held during the wait, so a chat opened on the other server in that time gets
  "Workspace is being written by another host", as it does today during a slow push.
- **Shutdown.** A save killed in its push, or that starts after SIGTERM, leaves no marker, as today. A legacy turn that a deploy aborts
  before it saves is lost in the same way. Task 5.3 tracks them.
- **Lease residual.** A release that lands between a new acquire's commit and its registration still ends the lease until the
  next heartbeat, about 50 s.
- **A hung call.** The mint has a 20 s deadline, and the deny probe and the membership RPC 10 s each (3.5). The deny probe still fails
  open, now after 10 s instead of when the fetch gives up.
- **Concurrent edits.** Open pull requests #14681 and #14582 edit the two runner files, which this plan does not touch.

## Sharp Edges

- `git-data-replication.test.ts` runs only in the `repo-wide` vitest project; `--project unit` drops it without an error.
- A plan whose `## User-Brand Impact` section is empty or lacks the threshold fails `deepen-plan` Phase 4.6.
- Never name the new `RuntimeAuthError` field `code`: `email_send` returns any `error.code` to the agent.
- `vi.mock("@/server/observability")` factories must include `mirrorWarnWithDebounce` in any test that reaches the retry.
- The tenant mocks in `git-data-replication.test.ts`, `git-data-replication-prepush-check.test.ts` and
  `git-data-client.test.ts` define `RuntimeAuthError` without `cause`. Do not make the retry fire on a
  missing cause, or those tests will wait on real timers.
