# Tasks — fix migration-184 deadlock and name an empty F2 gateway capture

Plan: `knowledge-base/project/plans/2026-12-17-fix-migration-184-deadlock-f2-gateway-plan.md`

Lane: cross-domain (spec has no `lane:`; fail-closed default).

Pull request 14351 stays a draft. Close only 13831 and 12978.

## Phase 1: Replay helper

1.1 Add a helper in `apps/web-platform/test/server/legal-acceptance.tenant-isolation.test.ts` that accepts `() => Promise<void>`.
1.2 Read SQLSTATE from a plain `{ code }` object. Replay only `40P01` and `55P03`. Attempt 1 is the first call. Success on attempt 1–4 passes. Log `legal-acceptance scenario replay` plus the SQLSTATE when a replay starts. Attempt 4 with those SQLSTATEs fails with no fourth log. Any other failure, including a missing code, fails on that attempt.
1.3 Put the synthetic tests outside `describe.skipIf(!ENABLED)`. They must not call `scenario()` and must not open the shared dev database.
1.4 Route every production `scenario()` call through `() => scenario(fn)`. Do not import `withTransientRetry`. Do not pass the inner transaction handle.

## Phase 2: F2 drain

2.1 In `apps/web-platform/test/helpers/netns-egress-harness.mts`, after `duringTurn`, snapshot sockets accepted on that arm, detach `data` listeners, append bytes already buffered, destroy sockets whose buffer never contained a full header, then slice. No await between drain and slice. Ignore a `data` event after detach.
2.2 Store one reason on the `NETNS_ARM` object: `line-mismatch` when the sliced list is non-empty and is not the existing decoy CONNECT line; `never-reached` when the list is empty and no socket was accepted; `incomplete-headers` when the list is empty and a socket was accepted.
2.3 If drain or destroy throws, fail the arm. Do not emit the decoy CONNECT line.
2.4 In `apps/web-platform/test/sandbox-network-access-runtime.test.ts`, fail on those three reasons. Do not skip the assertion.

## Phase 3: Classifier

3.1 In `apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts`, check `never-reached` and `incomplete-headers` before teardown, and only when that arm's gateway list is empty and the arm field is exactly that token.
3.2 Leave unmarked `gateway: []` and a present non-matching line list on `candidate:teardown`. Do not add a `line-mismatch` verdict word. Do not exit 0 for the named empty-list results or for teardown.
3.3 Extend `apps/web-platform/test/sandbox-network-cache-verdict.test.ts` with the new cases, including a `never-reached` fixture that is non-zero and is not `candidate:teardown`.
3.4 Do not edit ADR-278. Do not mark pull request 14351 ready. Do not close 12914.

## Verification

- Unit tests for the replay helper and for `sandbox-network-cache-verdict.ts` (the affected gate for this change).
- CI's required `test` check on the pushed head.
- The tenant-integration workflow remains the required gate for the legal-acceptance file. Do not run `test-all.sh` or `run-registered-suites.sh` as the verification step. A foreign `test-all.sh` was already running in another worktree during planning.
