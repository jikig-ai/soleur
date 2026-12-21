---
feature: feat-one-shot-wave-3b-pr2-customer-app-runtime
plan: knowledge-base/project/plans/2026-12-17-feat-wave-3b-pr2-customer-app-runtime-split-plan.md
issue: 13980
pr: 14324
---

# Tasks: Wave 3B PR 2 — customer App runtime split

Rulings are in `decision-challenges.md`. Where they conflict with an earlier row, the S-rows (plan review) win.

## Phase 0: Preconditions (read-only, plus operator holds)

- [x] 0.-1 Confirm the D1 identity hotfix PR (separate, off `main`, tracked in a private security advisory) is merged; rebase this branch onto it (AC18i). Do not describe the finding in this PR, its commits or any public issue.
- [x] 0.0 `git mv` the wireframe directory into `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/`. Re-export the PNGs. Update Frame A to the final C3b/C3d copy.
- [x] 0.1 Classify the unknown prod installation (C2). If it is the personal account, it gets Disconnect (S9).
- [x] 0.2 Re-verify the customer App events.
- [ ] 0.3 Confirm `soleur-customer` is installed on jikig-ai (F1b; blocks PR-ready).
- [ ] 0.4 G2a Playwright pass, before the install: set `members: read` and Setup URL `/connect-repo`, then read both back (S6).
- [ ] 0.5 Service-role read of the rows on ops installation `122213433`: confirm repository coverage, record shared `repo_url`s, and confirm there are no held files (S3).
- [x] 0.6 Confirm `soleur-customer[bot]` is user id 370316886 (G8).

Design artifact: `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/`, including `implementation-brief.md`.

## Phase 1: RED tests

- [x] 1.1 `app-credentials.test.ts`, including the ops-id refusal (S4)
- [x] 1.2 `github-app-kind-isolation.test.ts`: the merged census, `OPS_FILES` and cache partition (S5)
- [x] 1.3 `customer-bindings.test.ts`: the `DOGFOOD_ACCOUNT_IDS` pin and module source scan, the tri-state cache, the customer-JWT `iss` (T9), and 403 → `unknown` (S1, S10, D4-vii)
- [x] 1.4 `github-customer-route.test.ts`: the moved pipeline plus the gate; and the rewritten `github-route.test.ts` (S2)
- [x] 1.5 Install, setup and detect refusal tests: identity, then binding, then ownership; identical 403 bodies; rate limit (G3, G4, D1, D4-i, D4-ii; T40, T41, T46, T47)
- [x] 1.6 Session-gate table: `agent-runner` entry, `cc-dispatcher` warm and cold arms, `agent-on-spawn-requested`, null installation id, support persona; widened LLM-egress census; refusal copy (G5, S3, D2; T25, T38, T45)
- [x] 1.7 `writeRepoColsToWorkspace` sentinel (non-null only) and writer census including `disconnect` (Phase 4b item 10)
- [x] 1.7a `verify-signature.test.ts`: byte cap, `Content-Length`, equal-secrets refusal (T48); T43 middleware reachability; T44 cache-order; T49 Inngest consumer skips; T39 slug grep; T42 `OPS_FILES`/`CUSTOMER_FILES`
- [x] 1.8 `connect-repo-not-bound-state.test.tsx`: five sources; Start Fresh hidden (S8)
- [x] 1.9 Mock-assertion sweep over the 53 `github-app` mock suites (Phase 4b item 3)
- [x] 1.10 Key-rotate parity and workflow pins; bootstrap `webhook-align` and `resolve-binding` cases

## Phase 2: `appKind` split (commit 1)

- [x] 2.1 Add `appCredentials` and `createAppJwt(kind)` to `app-private-key.ts`. Rewire `github-app.ts` and `app-client.ts`.
- [x] 2.2 Add the required `kind` positional. Use `tsc` as the census, plus the three-pattern grep.
- [x] 2.3 Partition `tokenCache`. Make the customer slug a constant. Delete the build arg (Dockerfile, `reusable-release.yml`, `verify-required-secrets.sh`) (S4).
- [x] 2.4 Sweep the callers. Move bot attribution to `lib/workstream.ts` `isSoleurBotLogin(login)`.

## Phase 3: Binding gate and chokepoints (commit 2)

- [x] 3.1 `installation-errors.ts`; `customer-bindings.ts` with its own customer-JWT `GET /app/installations/{id}` lookup (zod, no `kind` param, D4-vii); customer listing filtered by dogfood ids (D4-iii).
- [x] 3.2 Mint gate on the census mint set, ahead of the `tokenCache` read (T44).
- [x] 3.3 Install and setup: identity (from the hotfix), then binding, then ownership; one 403 body; `SlidingWindowCounter`. `setup`'s direct write moves onto `writeRepoColsToWorkspace`. `VerifyResult.code`. `detect-installation` chokepoint. `repos` and `create` typed codes.
- [x] 3.4 Session gate at the three D2 anchors (`agent-runner` entry, `cc-dispatcher` `dispatchSoleurGoInner`, `agent-on-spawn-requested`), with the S3 message; close warm queries on refusal.
- [x] 3.5 `writeRepoColsToWorkspace` sentinel.
- [x] 3.6 Typed skips in `session-sync`, `cron-workspace-sync-health`, `workspace-reconcile-on-push` and `github-on-event` (D4-vi).
- [x] 3.7 Customer manifest: `members: read` and `setup_url` `/connect-repo`. `cla.yml` allowlist. Drift-probe slug assertion.

## Phase 4: Webhook routes (commit 3)

- [x] 4.0 Add the shared `verifyWebhookSignature` and byte-counted body read (D4-x).
- [x] 4.1 Move the pipeline to `/api/webhooks/github-customer`: event filter, owner-id pre-filter, then gate, before the DB; equal-secrets 500; Sentry `feature=github-webhook` + `appKind` tag and bad-signature fingerprint (D4-iv, v, ix, xi). Add the route to `csrf-coverage.test.ts` `EXEMPT_ROUTES`.
- [x] 4.2 Reduce the ops route to verify-and-drop.

## Phase 5: Rotation enrollment (commit 4)

- [x] 5.1 Parity test: drop the exemption; change `rows.length` to 18.
- [x] 5.2 `key-rotate.sh` rows, widened case arms, `key-rotate.yml`, workflow test pins.
- [x] 5.3 `--stage webhook-align` and `--stage resolve-binding`.
- [x] 5.4 Runbook `key-rotation.md`. `github-app.tf` comment.

## Phase 5b: Connect page (commit 5)

- [x] 5b.1 Typed code checked first for all five sources (including `github_identity_required` routed to `github-resolve`); refusal state with C3b/C3d copy; Start Fresh hidden.

## Phase 6: ADR, C4, runbook, legal (commit 6)

- [x] 6.1 ADR-350 `accepted`, plus an amendment that edits the permission list.
- [x] 6.2 C4: update the `api -> github` clause and add the inbound customer webhook edge; run the C4 suites.
- [x] 6.3 Offboarding runbook: suspend the installation; effective within 10 min per process or at the redeploy; reap the clone after the redeploy health check (D3). Note the deferred Gate-A path.
- [x] 6.4 Widen the scope of the `compliance-posture.md` GitHub Inc row (gdpr-gate Chapter V). Route through the CLO.
- [x] 6.5 Run `soleur:gdpr-gate` on the diff. Run `soleur:marketing:copywriter` on the refusal copy.
- [x] 6.6 File follow-ups (Ref #13980), each with a milestone:
  - the Gate-A binding path (S1)
  - lost ops routines (S2)
  - the not-eligible banner (G10)
  - a funnel event and pre-redirect eligibility (CPO-5)
  - redelivery automation
  - customer private-key rotation
  - restricting `soleur-ai` direct installs
  - ops webhook-align parity (F7)
- [x] 6.7 Full-diff GDPR adjudication: stored-binding promotion gate and regression test; synthesized ordinary fixtures with the production pin preserved; S14 residuals documented; cache/owner-drop canaries and detect/install/setup/create route-level 429 wiring.

## Phase 7: Verification

- [ ] 7.1 Derive the touched suites from `git diff --name-only origin/main -- 'apps/web-platform/test/**'`. Then run `tsc`, the key-rotate and bootstrap suites, `bun test` parity, the C4 suites and the infra lint.
- [ ] 7.2 Review must include `user-impact-reviewer`, `security-sentinel`, `observability-coverage-reviewer` and `test-design-reviewer`.
- [ ] 7.3 After merge: the probe returns 401; zero rows remain on `122213433` after Disconnect and Connect.
