# Tasks — fix migration-184 deadlock and name an empty F2 gateway capture

Plan: `knowledge-base/project/plans/2026-12-17-fix-migration-184-deadlock-f2-gateway-plan.md`

Lane: cross-domain (spec has no `lane:`; fail-closed default).

Pull request 14351 stays a draft. Close only 13831 and 12978.

## Phase 1: Replay helper

- [x] 1.1 Add a helper in `apps/web-platform/test/server/legal-acceptance.tenant-isolation.test.ts` that accepts `() => Promise<void>`.
- [x] 1.2 Replay only when the escaped error's SQLSTATE is exactly `40P01`. Attempt 1 is the first call. Success on attempt 1, 2, or 3 passes. Log `legal-acceptance scenario replay` and `40P01` when a replay starts. Attempt 3 with `40P01` fails with no further replay. A missing code, `23505`, and `55P03` fail on that attempt.
- [x] 1.3 Put the synthetic tests outside `describe.skipIf(!ENABLED)`. They must not call `scenario()` and must not open the shared dev database.
- [x] 1.4 Route every production `scenario()` call through `() => scenario(fn)`. Do not import `withTransientRetry`. Do not pass the inner transaction handle.

## Phase 2: Distinct empty-list failure

- [x] 2.1 Do not edit `apps/web-platform/test/helpers/netns-egress-harness.mts`. F2 teardown timing stays.
- [x] 2.2 In `apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts`, fail an empty F2 gateway list as `f2-gateway-never-delivered` before the teardown precondition. The check is F2-only. A non-empty F2 line list that is not the single teardown CONNECT line stays `candidate:teardown`. Neither result exits 0.
- [x] 2.3 In `apps/web-platform/test/sandbox-network-access-runtime.test.ts`, fail an empty F2 gateway list as `f2-gateway-never-delivered`. Do not skip the assertion.
- [x] 2.4 Extend `apps/web-platform/test/sandbox-network-cache-verdict.test.ts` so F2 gateway `[]` is `f2-gateway-never-delivered` and non-zero, and a second CONNECT line stays `candidate:teardown`.
- [x] 2.5 Do not edit ADR-278. Do not edit `apps/web-platform/server/sandbox-network-access.ts`. Do not mark pull request 14351 ready. Do not close 12914.

## Verification

- Unit tests for the replay helper and for `sandbox-network-cache-verdict.ts` (the affected gate for this change).
- CI's required `test` check on the pushed head.
- The tenant-integration workflow remains the required gate for the legal-acceptance file. Do not run `test-all.sh` or `run-registered-suites.sh` as the verification step.
