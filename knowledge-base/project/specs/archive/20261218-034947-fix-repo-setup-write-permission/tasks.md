---
branch: fix-repo-setup-write-permission
plan: knowledge-base/project/plans/2026-12-17-fix-repo-setup-authorization-hardening-plan.md
lane: cross-domain
---

# Tasks: authorization hardening on the repo-setup path

`lane: cross-domain` is the fail-closed default; this branch has no `spec.md`. Each task names the plan
section or acceptance criterion it implements. Every phase writes its failing tests first.

## Phase 0: Live reads (read-only, R15)

- [ ] 0.1 Using the dev App (`soleur/dev`), look up one covered repository and one repository the App was not given. Record whether the response includes `account`.
- [ ] 0.2 Call the permission endpoint for three logins: the operator's own, an unrelated login that exists, and a login that does not exist.
- [ ] 0.3 Using the prd App, read the org membership on the operator's own org installation. GET requests only.
- [ ] 0.4 Save the shapes as the 7 synthetic JSON fixtures under `test/fixtures/github/`. Add them to the `GithubFixtureName` union with the capture comment (AC-P1). If a stop condition fires, re-consult the CTO.

## Phase 1: GitHub helpers and ownership check (`server/github-app.ts`)

- [ ] 1.1 Add a `githubFetch` `signal` option, combined with the existing timeout via `AbortSignal.any` (G10).
- [ ] 1.2 Add `fetchWithTransientRetry` with `redirect: "manual"`, plus `HELPER_LOGIN_RE` and the zod schemas (G6, G7).
- [ ] 1.3 Add `findRepoInstallation`: retry on 404, 3xx returns not-found, returns `account` (R4, G6).
- [ ] 1.4 Add `checkCallerRepoWriteAccess`.
- [ ] 1.5 Add `checkCallerCanCreateRepoUnder`, returning `reasonClass` (R13).
- [ ] 1.6 Add `getInstallationDetails`, `findInstallationForLoginDetailed` and `checkAppAuth`.
- [ ] 1.7 Change `VerifyResult` to a union. Log the reason internally. Add a `null`-first `reportSilentFallback` on faults. Drop `expectedLogin` and `org` from logs (R6).
- [ ] 1.8 Tests in `test/github-app-repo-authz.test.ts` and `test/github-app-verify-installation-ownership.test.ts`, covering AC-P2 to AC-P4 and AC-P10:
  - mock at the fetch level;
  - use async fake timers and an injected `AbortController`;
  - pair every check with a positive control.

## Phase 2: Parser, mirror option, reachable set, resolver

- [ ] 2.1 Add `parseGithubOwnerRepoStrict` in `server/github-repo-parse.ts`, tested in `test/github-repo-parse-strict.test.ts` (G5).
- [ ] 2.2 Add `writeRepoColsToWorkspace` `opts.match`, so a 0-row write is quiet. Test in `test/workspace-repo-mirror.test.ts` (G10).
- [ ] 2.3 Add `resolveReachableInstallationIdsDetailed(service, userId, login, signal)`, returning `ReachableSet`.
- [ ] 2.4 Resolver:
  - object args, with `callerLogin` required;
  - degraded membership returns indeterminate before any lookup;
  - check direct reachability of the found installation (G3);
  - the indeterminate outcome carries a `stage`.
- [ ] 2.5 Delete the wrapper and update the comment in `resolve-founder-for-installation.ts`.
- [ ] 2.6 Tests in `test/reachable-installations.test.ts`: the divergent-id row and the `@ts-expect-error` row (AC-P5).

## Phase 3: Routes, builders, codes

- [ ] 3.1 Run the two census greps (plan Phase 3) and update every hit. This includes `setup-route-health-scanner.test.ts` and `create-route-error.test.ts`.
- [ ] 3.2 Add `REPO_ACCESS_DENIED_CODE`, and `server/repo-connect-responses.ts` with the literal op strings.
- [ ] 3.3 Setup route (AC-P6, AC-P7):
  - strict parse;
  - `resolveGithubLoginForUser`;
  - deadline shared with the reachable-set read and the resolver;
  - empty set returns 400 or 503;
  - `switch` on the resolver result;
  - remove the fallback;
  - warn lines.
- [ ] 3.4 Create route, in order (AC-P8):
  - quiet window;
  - owner gate (G4);
  - `resolveInstallationIdForWorkspace`, returning 400 when absent;
  - identity;
  - create check.
- [ ] 3.5 Detect and install: apply the G1 predicate when `repo_url` is set. Detect returns `bound:false`. Install returns 200 without a write, or 503 (AC-P11). Remove install's dead `status ?? 403`.
- [ ] 3.6 Add `test/create-route-caller-check.test.ts`, and update the setup, detect and install suites.

## Phase 4: Cron arm-1 (R5, G5, G10)

- [ ] 4.1 Strict parse, then the login resolver, the Detailed set, the resolver mapping and the conditional write.
- [ ] 4.2 Move the skip arm to the message path, with a `reason` tag and a per-reason fingerprint. Emit `arm1-indeterminate` inside `step.run`.
- [ ] 4.3 Update `cron-workspace-sync-health.test.ts` and `sentry-workspace-sync-health-alert-op-contract.test.ts` (AC-P9).

## Phase 5: Identity reporting

- [ ] 5.1 Move the `read-github-identity` branch in `server/github-login.ts` to the message path.

## Phase 6: Client (F11, R7, R8, G2a)

- [ ] 6.1 Add the `failed-state.tsx` entry.
- [ ] 6.2 `page.tsx`:
  - `passThroughCreateCode` on all three create calls, including `retryRes`;
  - identity code goes to `github_resolve` and clears the keys;
  - install-callback key clearing;
  - `handleRetry`.
- [ ] 6.3 `use-reconnect.ts`:
  - tri-state `resetupError`;
  - identity redirect;
  - redirect when detect returns `bound:false`.
- [ ] 6.4 Add the `project-setup-card.tsx` refusal state.
- [ ] 6.5 Client tests, including `reconnect-notice.test.tsx` (AC-P12).

## Phase 7: Re-check script and Guard 1

- [ ] 7.1 `scripts/recheck-repo-bindings.ts`, using bun and an exported `main()`:
  - preconditions: silent logs, empty DSN, pepper set, crash handlers, `checkAppAuth` preflight;
  - every-owner PASS rule;
  - FAIL classes and INDETERMINATE stage;
  - `--limit`;
  - `--detail-out` under tmpdir, opened `wx` with mode 0600.
- [ ] 7.2 Add `test/recheck-repo-bindings.test.ts`, run in-process. Cover the Guard 1 rows (including 13-15 and the module scan) and the AC-P16 rows.
- [ ] 7.3 Do a dev run with `--limit 5`. Record its exit code and stdout line in `session-state.md` as verification notes.

## Phase 8: ADR and C4

- [ ] 8.1 Amend ADR-044 with:
  - the decision, covering detect and install;
  - the behaviour changes;
  - updates to the oracle residual (timing and case) and the backstop;
  - the C4 notes it supersedes;
  - the limitation line;
  - the alternatives considered.
- [ ] 8.2 Add the `model.c4` repo-connect edge, then run the C4 tests (AC-P14).

## Phase 9: Verification

- [ ] 9.1 Run `NODE_OPTIONS=--max-old-space-size=8192 npx tsc --noEmit`, `vitest related`, and the pin suites (AC-P15).
- [ ] 9.2 Run the wording check over the diff, the commit bodies and the PR body (AC-P13).

## Ship

- [ ] S.1 Use the PR body summary from the plan Overview.
- [ ] S.2 File FU-2, FU-3 and FU-5 (AC-P17).
- [ ] S.3 Post neutral comments on #14324 (the rebase contract) and #14333.
- [ ] S.4 For the ship rendering, list these operator rows in `decision-challenges.md`: F5a, F12a, F13a, R7s, R8a, R8d, R16s, G1s, G2s, G4s, U1, M1, H1, H2.

## Post-merge

- [ ] M.1 Run the prd re-check, read-only. Re-run once if any result is INDETERMINATE.
- [ ] M.2 Record the counts privately and post the neutral public line.
- [ ] M.3 Send the outcome to the CLO.
- [ ] M.4 File the review issue. No counts in it, and never apply a bare null as remediation.
- [ ] M.5 Run the 24 h Better Stack count.
- [ ] M.6 Delete the detail file.
