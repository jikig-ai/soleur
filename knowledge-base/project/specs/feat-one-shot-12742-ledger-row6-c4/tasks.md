# Tasks: feat-one-shot-12742-ledger-row6-c4

Plan: `knowledge-base/project/plans/2026-12-03-chore-convert-ledger-row6-leg2-tls-c4-plan.md` (#12742 items 5 and 6; PR body `Ref #12742`).
Hard constraint: no `inngest-host-replace`, `inngest-host` or `cutover-inngest.yml` dispatch. Merge before 2026-12-10.

## Phase 1: Setup

- [x] 1.1 `cd apps/web-platform && npm ci` if `node_modules/.bin/vitest` is absent
- [x] 1.2 Baselines: `python3 scripts/lint-encryption-posture.py --repo-sweep` (PASS, 1 warning); `bash plugins/soleur/test/c4-count-parity.test.sh` (13/13)

## Phase 2: Core Implementation

- [x] 2.1 Guard 1 in `apps/web-platform/test/seo-config-rules.test.ts` (RED first)
  - [x] 2.1.1 `SDK_POLL_ROW_PREFIX` constant and `selectSdkPollRow(connections)` that throws on 0 or 2+ matches
  - [x] 2.1.2 Pure `sdkPollRowViolations({ rowCert, rowLabel, sdkUrl })`, separate from `rollbackCouplingViolations()`; when `on`, violation if sdk_url is interpolated, unparseable, not `https:`, or not `sdkUrlIsPublic`; always, violation if the label does not contain the declared sdk_url
  - [x] 2.1.2b Real-tree case via `selectSdkPollRow` with no violations; `test.each` rows for matrix 1, 1b, 1c, 1d, 2, 3, 4 and the must-PASS rows
  - [x] 2.1.3 Extend the `ROLLBACK COUPLING` header comment (row 6 must go off on a rollback; no new acceptance possible)
  - [x] 2.1.4 Run: real-tree case RED with the label violation (any other failure reason is not the RED)
- [x] 2.2 Convert row 6 in `scripts/encryption-posture-ledger.json` per plan Phase 2 (label, enforced_at with four paths, seven-part tls, cert_verification on, does_not_defend list, disclosed_as unchanged, exception deleted)
- [x] 2.3 Correct row 7's two hop-1 sentences (tls and does_not_defend); nothing else in row 7
- [x] 2.4 Guard 1 GREEN; lint PASS with zero `::warning::` lines
- [x] 2.5 Closure addendum on `knowledge-base/legal/audits/2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md` (frontmatter `addenda:` + section parts (a) to (e)); no determination-shaped text
- [x] 2.6 `model.c4`: `inngest -> api` edge sentence and `github -> sentry` edge phrase; `bash scripts/regenerate-c4-model.sh`; commit `model.likec4.json` with it

## Phase 3: Testing and pre-merge gates

- [x] 3.1 `npx vitest run test/seo-config-rules.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts` (in apps/web-platform)
- [x] 3.2 `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` from the repo root
- [x] 3.3 `bash scripts/lint-encryption-posture.test.sh`; `bash scripts/lint-legal-registers.sh`
- [x] 3.4 Acceptance Criteria 1 to 11 checked by their commands
- [x] 3.5 Read-only re-read of the newest dedicated probe row (cli_version 1.45.1, sdk_sync ok, single sdk_app_url entry) within 24 h of merge; post on #12742
- [x] 3.6 Read-only Better Stack re-read: 0 Rejected-origin rows naming 10.0.1.10:3000 since 2026-12-03T14:51:14Z, with a live-read control; post on #12742
- [x] 3.7 Comment on #13203: hop-1 re-take for v1.53.0 amd64 (both clients) with a CLO read, plus post-replace sdk_app_url and Rejected-origin reads; comment only
- [x] 3.8 Spawn `soleur:legal:clo` for the narrow read; merge only on DISCHARGED — BLOCKED on two wording fixes (B1 cadence version scope, B2 addendum attribution), both applied as written; CLO: "Once both fixes land as written below, this read is DISCHARGED"
