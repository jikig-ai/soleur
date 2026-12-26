---
issue: 14696
pr: 14705
lane: cross-domain
plan: knowledge-base/project/plans/archive/20261226-023925-2026-12-25-fix-session-end-otp-expired-unsaved-git-data-plan.md
---

# Tasks: #14696, session-end save lost to `otp_expired`

The plan holds the design, the scenarios and the acceptance criteria. Task numbers match its phases.

## Phase 1: Failing tests

- [x] 1.1 Add `apps/web-platform/test/helpers/fake-gotrue-one-token.ts` (one live token per user, scripted failures).
- [x] 1.2 Add `apps/web-platform/test/server/tenant-jwt-overlap.test.ts` (scenarios 1 to 7).
- [x] 1.3 Add `apps/web-platform/test/git-data-session-end-mint-retry.test.ts` (scenarios 8 to 16).
- [x] 1.4 Extend `worktree-write-lease-lifecycle.test.ts` (17) and `server-index-boot-pin-line.test.ts` (18).
- [x] 1.5 Run on `origin/main` source plus inert stubs; record that scenarios 1 to 11, 13, 15, 16a, 16b, 17 and 18 fail on an assertion.

## Phase 2: Shared remint

- [x] 2.1 Replace the single `if (inflight)` in `getFreshTenantClient` with the join loop; no await before `cache.set`.
- [x] 2.2 Rewrite the "Concurrent-callers note" and the `cache` doc comment.

## Phase 3: One mint retry

- [x] 3.1 Retry once on `otp_expired` with a new intent row, link and client; share `rateLimitRetries`; report `mint.otp_expired_retry`.
- [x] 3.2 Comment that the upsert before each link is also an erasure guard.
- [x] 3.3 Reject a token whose `sub` is not the requested user; evict the cached email; report `mint.sub_mismatch`.
- [x] 3.4 Add `mintFailure` to `RuntimeAuthError` (never `code`); add `code` and `attempts` to `mint.verify_otp_error`.

## Phase 4: Save retry and guards

- [x] 4.1 Add `mintRetry` to `checkGitDataMembership` with the never-retry list; a missing user returns `non-member`.
- [x] 4.2 Pass 1 s and 4 s with 25% jitter from `replicateToGitData`.
- [x] 4.3 Add the registry of saves with a failed mint and `failWaitingSavesForShutdown()`; call it in `server/index.ts` before `abortAllSessions()`.
- [x] 4.4 Add the tombstone reader; read the baseline once at the start; stop only if it appeared, before each marker write and before `provisionGitDataRepo`.
- [x] 4.6 Review rulings R1 to R5.10, R4b and L2 (`decision-challenges.md`): state shared by both bundles, 20 s mint deadline, shutdown and crash marking, failed tombstone reads.
- [x] 4.5 Skip the database release in `release()` while a sibling handle holds the same lease and generation.

## Phase 5: Records and checks

- [x] 5.1 Amend ADR-033 (runtime JWT) and ADR-068.
- [x] 5.2 Set `BASELINE_DECLARED_PROBES` to main's value plus one, with its comment; run the commands in AC10 and AC11.
- [x] 5.3 Open the five follow-up issues and comment on #14619, using the text in the plan.
- [ ] AC13. After the release, run the log query and record the counts on #14696.
