---
issue: 14696
pr: 14705
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-25-fix-session-end-otp-expired-unsaved-git-data-plan.md
---

# Tasks: #14696, session-end save lost to `otp_expired`

The plan holds the design, the scenarios and the acceptance criteria. Task numbers match its phases.

## Phase 1: Failing tests

- [ ] 1.1 Add `apps/web-platform/test/helpers/fake-gotrue-one-token.ts` (one live token per user).
- [ ] 1.2 Add `apps/web-platform/test/server/tenant-jwt-overlap.test.ts` (scenarios 1 to 6).
- [ ] 1.3 Add `apps/web-platform/test/git-data-session-end-mint-retry.test.ts` (scenarios 7 to 15).
- [ ] 1.4 Extend `apps/web-platform/test/worktree-write-lease-lifecycle.test.ts` (scenario 16).
- [ ] 1.5 Run on the unchanged source; record that scenarios 1, 2, 3, 7, 8, 11, 13, 14 and 16 fail for the stated reason.

## Phase 2: Shared remint

- [ ] 2.1 Replace the single `if (inflight)` in `getFreshTenantClient` with the join loop; no await before `cache.set`.
- [ ] 2.2 Rewrite the "Concurrent-callers note" and the `cache` doc comment.

## Phase 3: One mint retry

- [ ] 3.1 Add optional `code` to `RuntimeAuthError`; leave `cause` unchanged.
- [ ] 3.2 Retry once on `otp_expired` with a new intent row, link and client; share `rateLimitRetries` across both attempts.
- [ ] 3.3 Report the retry with `mirrorWarnWithDebounce` (`mint.otp_expired_retry`); add `attempts` to `mint.verify_otp_error`.

## Phase 4: Save retry and guards

- [ ] 4.1 Add `mintRetry` to `checkGitDataMembership` with the never-retry list; `23503` returns `non-member`.
- [ ] 4.2 Pass 1 s and 4 s with 25% jitter from `replicateToGitData`.
- [ ] 4.3 Add the running-save registry and `markUnfinishedSavesForShutdown()`; call it in `server/index.ts` before `abortAllSessions()`.
- [ ] 4.4 Add the tombstone reader; check it in `writeBackupPending` and immediately before `provisionGitDataRepo`.
- [ ] 4.5 Skip the database release in `release()` while a sibling handle holds the same lease and generation.
- [ ] 4.6 Correct the three comments that say every marker write pages.

## Phase 5: Records and checks

- [ ] 5.1 Amend ADR-033 (runtime JWT), ADR-348 and ADR-068.
- [ ] 5.2 Set `BASELINE_DECLARED_PROBES` to main's value plus one, with its comment; run the commands in AC10 and AC11.
- [ ] 5.3 Open the three follow-up issues and comment on #14619, using the text in the plan.
- [ ] 5.4 After the release, run the AC13 query and record the counts on #14696.
