---
title: "Docs PR-B — revert DSAR export qualification, mirror failed export emails to Sentry, and close #13366 / #13390"
date: 2026-12-07
issues: [13366, 13390]
pr: 13678
branch: feat-one-shot-13366-dsar-export-docs-prb
brand_survival_threshold: single-user incident
status: implemented
---

# Plan: Docs PR-B — Revert DSAR Export Qualification, Mirror Failed Export Emails to Sentry, and Close `#13366` / `#13390`

## Context & Preconditions Verified

All preconditions for discharging `#13366` (PA-36 `(h)` / D33 / D37 DSAR export completeness) and `#13390` (Nov 5–Dec 4 re-offer tracker) are verified:

1. **PR `#13387` deployed on both serving web hosts:** `8301f2a57f364ca0f2d6193f0532bffe673a146c` merged `2026-12-04T14:57:05Z` and deployed to `soleur-web-platform` and `soleur-web-2` (release run `47359980662`; migrations 195–197 applied).
2. **Post-deploy count-only export read (`0` rows):** `#13366` `issuecomment-7480822635` (`2026-12-07T11:36Z`, count-only PostgREST `Prefer: count=exact`, `Range: 0-0`, no SSH) verified `public.dsar_export_jobs = 0`, WORM 24-month `public.dsar_export_audit_pii = 0` (neither table deletes rows on account erasure per migration `041_dsar_export_jobs.sql`), positive control `public.users = 23`. Conclusive `0`-account affected population across active and deleted accounts (`0` emails owed; `#13390` closes alongside `#13366`).
3. **AC-P5 Sentry rule & gap count closed:** `#13559` (`dsar_workspace_source_unavailable`) closed via PR `#13561` (live `2026-12-06T04:41:53Z`); `#13601` closed `2026-12-06` (`issuecomment-7451720641`: `0` failed jobs, `0` Sentry events in the unpaged window).
4. **Binding CLO rulings obtained:** `R-L4-EXPORT`, `R-L4-SIBLING-SWEEP`, `R-L4-13390`, `R-L4-AUDIT-CLOSE`, and Merge-Date Condition (1) recorded verbatim in `knowledge-base/project/specs/feat-one-shot-13366-dsar-export-docs-prb/clo-drafted-texts.md`.
5. **CTO engineering requirement (`#13366` `issuecomment-7447920494`):** Mirror failed `sendDsarExportFailedEmail` (missing user email address or Resend error) and thrown errors in `sendJobEmailBounded` to Sentry with zero email-address interpolation, and update `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md` in lockstep.

## Guard Contract

| Invariant | Guard / Gate | Verification Command |
|---|---|---|
| Canonical ↔ Eleventy mirror parity + SHA pins (`LEGAL_DOC_SHAS` x3; `TC_VERSION` stays `2.6.1`, `TC_DOCUMENT_SHA` untouched) | `check-tc-document-sha.sh`, `legal-doc-shas-guard.test.ts`, `legal-doc-consistency.test.ts` | `bash apps/web-platform/scripts/check-tc-document-sha.sh` |
| Legal scope-block placement | `lint-legal-scope-block-placement.sh` | `bash scripts/lint-legal-scope-block-placement.sh --base origin/main` |
| Zero new canonical ↔ mirror drift | `lint-legal-mirror-drift-baseline.sh` | `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main` |
| Legal registers integrity (no unresolved markers, breach-register parity) | `lint-legal-registers.sh` | `bash scripts/lint-legal-registers.sh` |
| Legal corpus truth probe | `probe-legal-corpus-truth.sh` | `bash scripts/probe-legal-corpus-truth.sh` |
| Strict additivity on `2026-12-counsel-review-13173.md` (0 deleted lines, 0 edits above L585) | `git diff --numstat origin/main` | `git diff --numstat origin/main -- knowledge-base/legal/audits/2026-12-counsel-review-13173.md` |
| Five L7 export-temp-copy sentences untouched (`DPD §4.2/§6.4`, `PP §5.7/§11`, `GP §2.2`) | Diff audit | `git diff origin/main -- docs/legal/` confirms none of the 5 L7 lines changed |
| Signed historical audits `2026-12-counsel-review-13311.md` and `2026-12-counsel-review-13559.md` untouched | Diff audit | `git diff --name-only origin/main` |
| DSAR failed-email Sentry mirroring + zero email PII leakage | Unit tests (`dsar-notifications.test.ts`, `dsar-export-workspace-source.test.ts`) + `observability.ts` redaction | `(cd apps/web-platform && ./node_modules/.bin/vitest run test/dsar-notifications.test.ts test/dsar-export-workspace-source.test.ts)` |
| Runbook vocabulary lockstep (every `dsar-export-*` Sentry op backticked in `dsar-export-failed-job.md`, zero stale ops) | `dsar-export-runbook-vocabulary.test.ts` | `(cd apps/web-platform && ./node_modules/.bin/vitest run test/dsar-export-runbook-vocabulary.test.ts)` |
| Existing paging rule op contract (`dsar-workspace-source-unavailable`) intact | `sentry-dsar-workspace-source-alert-op-contract.test.ts` | `(cd apps/web-platform && ./node_modules/.bin/vitest run test/sentry-dsar-workspace-source-alert-op-contract.test.ts)` |
| Type safety across `apps/web-platform` | TypeScript compiler | `(cd apps/web-platform && npx tsc --noEmit)` |
| Eleventy documentation site builds cleanly | Eleventy build | `npm run docs:build` |
| Markdown lint repo sweep | `markdown-lint.sh` | `bash scripts/markdown-lint.sh --repo-sweep` |
| Technical ruling gate (zero `pending - assumed`, all technical rows ruled) | `technical-ruling-gate.sh` | `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` |

## Files to Edit

### Legal Disclosures, Mirrors & SHA Pins (7 files)
1. `docs/legal/data-protection-disclosure.md` (`**Last Updated:**`, §2.3(l), §2.3(ak), §5.3(a) parent + 2 sub-bullets, §5.3(a) excluded paragraph)
2. `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` (byte-identical lockstep; hero `<p>` stays `Effective February 20, 2026 | Last Updated December 7, 2026`)
3. `docs/legal/privacy-policy.md` (`**Last Updated:**`, §4.7 hosted KB semantic search + Right of access / portability, §8.1 two sub-bullets)
4. `plugins/soleur/docs/pages/legal/privacy-policy.md` (byte-identical lockstep; hero `<p>` unchanged)
5. `docs/legal/gdpr-policy.md` (`**Last Updated:**`, §3.7 Data-subject-rights fulfilment + hosted KB semantic search, §5.3 parent + two sub-bullets)
6. `plugins/soleur/docs/pages/legal/gdpr-policy.md` (byte-identical lockstep; hero `<p>` unchanged)
7. `apps/web-platform/lib/legal/legal-doc-shas.ts` (re-pin `data-protection-disclosure`, `gdpr-policy`, `privacy-policy`)

### Append-Only Legal Register, Posture & Audit (3 files)
8. `knowledge-base/legal/article-30-register.md` (PA-2 `#13311` `Superseded` blockquote after L101 + PA-36 `(h)` in-cell `Superseded` append at L794)
9. `knowledge-base/legal/compliance-posture.md` (top HTML comment above L5 + `#13366` row Status & Notes append + `#13352` row `#13366`-limb `Superseded` append)
10. `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (strictly append-only: 1 frontmatter key `addendum_2026_12_07_pr_b:` + bottom `## Addendum — 2026-12-07 (PR #13678; docs PR-B — #13366 & #13390 discharge)` with `### 5. Ship-time attestation` placeholder for Phase 5.5)

### CTO Sentry Failed-Email Mirror, Runbook & Tests (5 files)
11. `apps/web-platform/server/notifications.ts` (`sendDsarExportFailedEmail`: mirror missing-address and Resend error via `reportSilentFallback` with `feature: "dsar-export"`, `extra: { userId, jobId, reason }`, zero email interpolation)
12. `apps/web-platform/server/dsar-export.ts` (`sendJobEmailBounded`: mirror thrown errors via `warnSilentFallback` with `feature: "dsar-export"`, `op: "dsar-export-email-throw"`, `extra: { jobId, kind }`)
13. `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md` (update `workspace_source_unavailable` row and Sentry ops table for the 3 new `dsar-export-*` ops; keep `"do not assume the user was told"`)
14. `apps/web-platform/test/dsar-notifications.test.ts` (TDD tests for missing address, Resend error, and zero email PII in Sentry payloads)
15. `apps/web-platform/test/dsar-export-workspace-source.test.ts` (TDD tests for `sendJobEmailBounded` throw mirroring for both `"ready"` and `"failed"` kinds)

### Planning & Spec Artifacts (5 files, archived at ship)
16. `knowledge-base/project/plans/2026-12-07-docs-revert-dsar-export-qualification-prb-plan.md`
17. `knowledge-base/project/specs/feat-one-shot-13366-dsar-export-docs-prb/clo-drafted-texts.md`
18. `knowledge-base/project/specs/feat-one-shot-13366-dsar-export-docs-prb/decision-challenges.md`
19. `knowledge-base/project/specs/feat-one-shot-13366-dsar-export-docs-prb/tasks.md`
20. `knowledge-base/project/specs/feat-one-shot-13366-dsar-export-docs-prb/session-state.md`

## Test Scenarios

- **TS-1 (TDD RED → GREEN — missing address):** When `lookupUserEmail` fails or returns `null` inside `sendDsarExportFailedEmail(USER_ID, JOB_ID, "workspace_source_unavailable")`, it returns `false`, does not call Resend, and calls `Sentry.captureMessage` with `level: "error"`, `tags: { feature: "dsar-export", op: "dsar-export-failed-email-missing-address" }`, `extra.jobId === JOB_ID`, `extra.reason === "workspace_source_unavailable"`, pseudonymized `extra.userIdHash` (no raw `userId`), and zero email address anywhere in the serialized Sentry arguments.
- **TS-2 (TDD RED → GREEN — Resend error + PII redaction):** When `resend.emails.send` returns `{ error: { name: "validation_error", message: "Invalid recipient alice@example.com", statusCode: 422 } }` inside `sendDsarExportFailedEmail`, it returns `false`, calls `Sentry.captureMessage` with `level: "error"`, `tags: { feature: "dsar-export", op: "dsar-export-failed-email-send-error" }`, `extra.jobId === JOB_ID`, `extra.reason === "workspace_source_unavailable"`, pseudonymized `extra.userIdHash`, and ZERO occurrence of `alice@example.com` anywhere in the Sentry message, tags, or extra payload (verified via `JSON.stringify` check).
- **TS-3 (TDD RED → GREEN — thrown error in `sendJobEmailBounded`):** When `sendReady` or `sendFailed` throws inside `runExport`, the job outcome (`completed` or `failed`) is preserved AND `warnSilentFallback` is called with the thrown error and `{ feature: "dsar-export", op: "dsar-export-email-throw", extra: { jobId, kind } }`.
- **TS-4 (Runbook vocabulary lockstep):** `dsar-export-runbook-vocabulary.test.ts` passes with all 7 `dsar-export-*` ops present backticked in `dsar-export-failed-job.md` and zero stale ops.
- **TS-5 (Legal lockstep, SHA pins, strict additivity, and negative-claim sweep):** All 5 legal CI scripts, `legal-doc-consistency.test.ts`, `legal-doc-shas-guard.test.ts`, `npm run docs:build`, and `markdown-lint.sh --repo-sweep` pass; `2026-12-counsel-review-13173.md` has 0 deleted lines; zero live present-tense `"working-copy export qualification"` or `"since November 5, 2026 as qualified"` pointers remain across the 6 published legal copies; all 5 L7 export-temp-copy sentences remain untouched.
