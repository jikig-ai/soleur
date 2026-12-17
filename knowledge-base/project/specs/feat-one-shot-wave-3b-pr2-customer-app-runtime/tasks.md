---
feature: feat-one-shot-wave-3b-pr2-customer-app-runtime
plan: knowledge-base/project/plans/2026-12-17-feat-wave-3b-pr2-customer-app-runtime-split-plan.md
issue: 13980
pr: 14324
---

# Tasks: Wave 3B PR 2 — customer App runtime split

## Phase 0: Preconditions (read-only)

- [ ] 0.0 `git mv` the wireframe directory `knowledge-base/project/specs/feat-one-shot-wave-3b-pr2-customer-app-runtime/design/` to `knowledge-base/product/design/onboarding/connect-repo-installation-not-bound/`. Re-export the PNGs as direct children of `screenshots/` so they are committable.
- [ ] 0.1 Classify the one unverified prod workspace installation (CPO C2). Mint an ops JWT read-only and call `GET /app/installations/<id>`. Record `account.type` and whether it is dogfood in the PR body, without logins.
- [ ] 0.2 Re-verify that the `soleur-customer` events equal `issues, pull_request, push, workflow_run`.
- [ ] 0.3 Confirm that `soleur-customer` is installed on jikig-ai with `jikig-ai/soleur` selected. If it is not, F1b blocks PR-ready (AC17).
- [ ] 0.4 Confirm the live customer App has `members: read`, saved before the install (G2a). Read the live Setup URL (G7).
- [ ] 0.5 Service-role read of the rows on installation `122213433`: confirm the customer installation's repository selection covers every `repo_url`, and list each owner's role (G1).
- [ ] 0.6 List the ops App installations; this is the input for the G11 allowlist.
- [ ] 0.7 Confirm `soleur-customer[bot]` is user id 370316886 (G8).

## Phase 1: RED tests (`cq-write-failing-tests-before`)

- [ ] 1.1 `app-credentials.test.ts` (T1–T3)
- [ ] 1.2 `github-app-kind-isolation.test.ts`: cache, slug, env-reader census, caller-kind census (T4–T6; Guard 1 rows 3–7)
- [ ] 1.3 `customer-bindings.test.ts` (T7–T11)
- [ ] 1.4 `customer-bindings-register-parity.test.ts` (T12–T13)
- [ ] 1.5 `github-customer-route.test.ts` (T14–T18)
- [ ] 1.6 install and setup route refusal tests (T20–T21)
- [ ] 1.7 `connect-repo-not-bound-state.test.tsx` (T22–T23)
- [ ] 1.8 `repo-status` `needsReconnect` case (T24)
- [ ] 1.9 `cc-dispatcher` refusal, session-sync typed skip (T25–T26)
- [ ] 1.10 `release-customer-app-slug-pin.test.ts` (T27)
- [ ] 1.11 key-rotate parity and workflow pins, bootstrap `webhook-align` cases (T28–T30)
- [ ] 1.12 G-round cases T31–T38: rebind, schema, redirect, bot attribution, create 403, ops allowlist, dispatcher arms

## Phase 2: `appKind` runtime split (ask 1)

- [ ] 2.1 Create `server/github/app-credentials.ts`. Rewire `github-app.ts` and `app-client.ts`.
- [ ] 2.2 Add the required leading `kind` to every exported credential reader. Take the call-site census from `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit`, plus the three-pattern grep (static imports, dynamic `import()`, `vi.mock`).
- [ ] 2.3 Partition `tokenCache` and `cachedSlug` by kind. Add the F6 slug fallbacks and the `reusable-release.yml` literal.
- [ ] 2.4 Sweep callers to `"customer"` or `"ops"`. Accept both bot logins in workstream attribution.

## Phase 3: Gate-A binding set and chokepoints (ask 2)

- [ ] 3.1 Create `customer-bindings.ts` and `.json` (dogfood `145963795`, empty `gate_a`).
- [ ] 3.2 Gate the three customer-kind mints, with a debounced Sentry mirror.
- [ ] 3.3 Install and setup routes return 403 `installation_not_bound` before the write. Connect-page refusal state per the wireframe (`secondaryCta`, a `link` action, server message in the body, apply target `https://soleur.ai/pricing/#apply`). Change the F6a literal to `"soleur-customer"`.
- [ ] 3.3a The binding check runs first in install and setup. Move the `verifyInstallationOwnership` mint inside its try (G3).
- [ ] 3.3b `detect-installation` becomes chokepoint 4, with the stored-id fall-through. `repos` and `create` return the typed codes, including `repo_create_unavailable` (G1, G4, G9).
- [ ] 3.3c `reconnect-notice` / `use-reconnect` rebind through re-setup (G1).
- [ ] 3.3d Bindings schema: `account_id` required, `installation_id` optional (G6). Neutral uninstall copy.
- [ ] 3.3e `next.config.ts` redirect (G7). Customer manifest `members: read` plus its parity pin (G2). `cla.yml` allowlist and the `lib/workstream.ts` slug set (G8).
- [ ] 3.4 Session-start chokepoint on the stored installation id, across every clone-mounting entry and all four dispatcher arms (G5). Record the census in the PR body.
- [ ] 3.5 `session-sync` and `cron-workspace-sync-health` treat it as a typed skip.
- [ ] 3.6 `resolveNeedsReconnect` flips for not-bound workspaces (C1).

## Phase 4: Customer webhook ingress (ask 2)

- [ ] 4.1 Extract the `github-webhook-handler.ts` factory. The existing `github-route.test.ts` must pass unmodified.
- [ ] 4.2 Add the `/api/webhooks/github-customer` route: the binding gate after HMAC and before `createServiceClient()`, and a minimal drop log.
- [ ] 4.3 Customer event table.
- [ ] 4.4 Ops-route installation-id allowlist (G11), as its own commit after the verbatim refactor commit (T37).

## Phase 5: Rotation enrollment (ask 3)

- [ ] 5.1 Parity test: drop the exemption; change `rows.length` to 18.
- [ ] 5.2 `key-rotate.sh` (`KR_GATE_TABLE`, `KK_*`, `KK_WEBHOOK_KEYS`, verdict text), `key-rotate.yml`, and the `key-rotate-workflow.test.sh` pins.
- [ ] 5.3 `bootstrap-customer-github-app.sh --stage webhook-align`, plus its tests.
- [ ] 5.4 Runbook `key-rotation.md`, and the `github-app.tf` comment.

## Phase 6: ADR, C4, runbook, legal, gates (ask 4)

- [ ] 6.1 ADR-350 `status: accepted`, plus Amendment 2026-12-17.
- [ ] 6.2 C4: update the `api -> github` clause and add the inbound `github -> api` webhook edge. Regenerate, then run the C4 suites.
- [ ] 6.3 Runbook `segment-b-takeover-offboarding.md`: bind and unbind steps, including the Doppler map entry, the JSON record id and the negative-cache note. Run `python3 scripts/lint-infra-no-human-steps.py`.
- [ ] 6.4 `compliance-posture.md` GitHub Inc row: widen its scope to customer-App installations (gdpr-gate Chapter V finding). Route through the CLO.
- [ ] 6.5 Run `soleur:gdpr-gate` on the diff. Put its output in the PR body.
- [ ] 6.6 Run `soleur:marketing:copywriter` on the refusal copy (decision row C3b).
- [ ] 6.7 File the follow-ups, each with a milestone and `Ref #13980`: F6b, F7 dissent, and the CPO follow-ups.

## Phase 7: Verification

- [ ] 7.1 Run the touched vitest suites, `tsc`, `key-rotate-workflow.test.sh`, `bootstrap-customer-github-app.test.sh`, `bun test plugins/soleur/test/terraform-target-parity.test.ts`, the C4 suites and the infra lint.
- [ ] 7.2 Review must include `user-impact-reviewer`, `security-sentinel`, `observability-coverage-reviewer` and `test-design-reviewer`.
