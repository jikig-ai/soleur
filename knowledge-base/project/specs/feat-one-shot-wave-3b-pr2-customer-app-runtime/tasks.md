---
feature: feat-one-shot-wave-3b-pr2-customer-app-runtime
plan: knowledge-base/project/plans/2026-12-17-feat-wave-3b-pr2-customer-app-runtime-split-plan.md
issue: 13980
pr: 14324
---

# Tasks: Wave 3B PR 2 — customer App runtime split

Rulings are in `decision-challenges.md`. Where they conflict with an earlier row, the S-rows (plan review) win.

## Phase 0: Preconditions (read-only, plus operator holds)

- [ ] 0.0 `git mv` the wireframe directory into `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/`. Re-export the PNGs. Update Frame A to the final C3b/C3d copy.
- [ ] 0.1 Classify the unknown prod installation (C2). If it is the personal account, it gets Disconnect (S9).
- [ ] 0.2 Re-verify the customer App events.
- [ ] 0.3 Confirm `soleur-customer` is installed on jikig-ai (F1b; blocks PR-ready).
- [ ] 0.4 G2a Playwright pass, before the install: set `members: read` and Setup URL `/connect-repo`, then read both back (S6).
- [ ] 0.5 Service-role read of the rows on ops installation `122213433`: confirm repository coverage, record shared `repo_url`s, and confirm there are no held files (S3).
- [ ] 0.6 Confirm `soleur-customer[bot]` is user id 370316886 (G8).

## Phase 1: RED tests

- [ ] 1.1 `app-credentials.test.ts`, including the ops-id refusal (S4)
- [ ] 1.2 `github-app-kind-isolation.test.ts`: the merged census, `OPS_FILES` and cache partition (S5)
- [ ] 1.3 `customer-bindings.test.ts`: the `DOGFOOD_ACCOUNT_IDS` pin and the tri-state cache (S1, S10)
- [ ] 1.4 `github-customer-route.test.ts`: the moved pipeline plus the gate; and the rewritten `github-route.test.ts` (S2)
- [ ] 1.5 Install, setup and detect refusal tests, binding checked first (G3, G4)
- [ ] 1.6 Session-gate table: `agent-runner`, `cc-dispatcher` arms, `query(` census, refusal copy (G5, S3)
- [ ] 1.7 `writeRepoColsToWorkspace` sentinel and writer census (Phase 4b item 10)
- [ ] 1.8 `connect-repo-not-bound-state.test.tsx`: five sources; Start Fresh hidden (S8)
- [ ] 1.9 Mock-assertion sweep over the 52 `github-app` mock suites (Phase 4b item 3)
- [ ] 1.10 Key-rotate parity and workflow pins; bootstrap `webhook-align` and `resolve-binding` cases

## Phase 2: `appKind` split (commit 1)

- [ ] 2.1 Add `appCredentials` and `createAppJwt(kind)` to `app-private-key.ts`. Rewire `github-app.ts` and `app-client.ts`.
- [ ] 2.2 Add the required `kind` positional. Use `tsc` as the census, plus the three-pattern grep.
- [ ] 2.3 Partition `tokenCache`. Make the customer slug a constant. Delete the build arg (Dockerfile, `reusable-release.yml`, `verify-required-secrets.sh`) (S4).
- [ ] 2.4 Sweep the callers. Move bot attribution to `lib/workstream.ts` `isSoleurBotLogin(login)`.

## Phase 3: Binding gate and chokepoints (commit 2)

- [ ] 3.1 `installation-errors.ts`, `customer-bindings.ts`, and `getInstallation(kind, id)` (zod).
- [ ] 3.2 Mint gate on the census mint set.
- [ ] 3.3 Install and setup check the binding first. `VerifyResult.code`. `detect-installation` chokepoint. `repos` and `create` typed codes.
- [ ] 3.4 Session gate at the workspace-path resolver, with the S3 message.
- [ ] 3.5 `writeRepoColsToWorkspace` sentinel.
- [ ] 3.6 Typed skips in `session-sync`, `cron-workspace-sync-health` and `workspace-reconcile-on-push`.
- [ ] 3.7 Customer manifest: `members: read` and `setup_url` `/connect-repo`. `cla.yml` allowlist. Drift-probe slug assertion.
- [ ] 3.8 Connect page: typed code checked first for all five sources; refusal state with C3b/C3d copy; Start Fresh hidden.

## Phase 4: Webhook routes (commit 3)

- [ ] 4.1 Move the pipeline to `/api/webhooks/github-customer`: event filter, then gate, before the DB.
- [ ] 4.2 Reduce the ops route to verify-and-drop.

## Phase 5: Rotation enrollment (commit 4)

- [ ] 5.1 Parity test: drop the exemption; change `rows.length` to 18.
- [ ] 5.2 `key-rotate.sh` rows, widened case arms, `key-rotate.yml`, workflow test pins.
- [ ] 5.3 `--stage webhook-align` and `--stage resolve-binding`.
- [ ] 5.4 Runbook `key-rotation.md`. `github-app.tf` comment.

## Phase 6: ADR, C4, runbook, legal (commit 5)

- [ ] 6.1 ADR-350 `accepted`, plus an amendment that edits the permission list.
- [ ] 6.2 C4: update the `api -> github` clause and add the inbound customer webhook edge; run the C4 suites.
- [ ] 6.3 Offboarding runbook: suspend the installation, then reap the clone. Note the deferred Gate-A path.
- [ ] 6.4 Widen the scope of the `compliance-posture.md` GitHub Inc row (gdpr-gate Chapter V). Route through the CLO.
- [ ] 6.5 Run `soleur:gdpr-gate` on the diff. Run `soleur:marketing:copywriter` on the refusal copy.
- [ ] 6.6 File follow-ups (Ref #13980), each with a milestone:
  - the Gate-A binding path (S1)
  - lost ops routines (S2)
  - the not-eligible banner (G10)
  - a funnel event and pre-redirect eligibility (CPO-5)
  - redelivery automation
  - customer private-key rotation
  - restricting `soleur-ai` direct installs
  - ops webhook-align parity (F7)

## Phase 7: Verification

- [ ] 7.1 Derive the touched suites from `git diff --name-only origin/main -- 'apps/web-platform/test/**'`. Then run `tsc`, the key-rotate and bootstrap suites, `bun test` parity, the C4 suites and the infra lint.
- [ ] 7.2 Review must include `user-impact-reviewer`, `security-sentinel`, `observability-coverage-reviewer` and `test-design-reviewer`.
- [ ] 7.3 After merge: the probe returns 401; zero rows remain on `122213433` after Disconnect and Connect.
