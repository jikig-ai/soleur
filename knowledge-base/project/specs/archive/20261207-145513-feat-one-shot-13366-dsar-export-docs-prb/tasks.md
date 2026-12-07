# Tasks: docs PR-B — revert DSAR export qualification, mirror failed export emails to Sentry, and close `#13366` / `#13390`

- **Plan:** `knowledge-base/project/plans/2026-12-07-docs-revert-dsar-export-qualification-prb-plan.md`
- **Verbatim CLO texts:** `knowledge-base/project/specs/feat-one-shot-13366-dsar-export-docs-prb/clo-drafted-texts.md`
- **Decision record:** `knowledge-base/project/specs/feat-one-shot-13366-dsar-export-docs-prb/decision-challenges.md`
- **Branch:** `feat-one-shot-13366-dsar-export-docs-prb`
- **PR:** `#13678` (`Closes #13366` and `Closes #13390` in PR body, never title; label `semver:patch`)
- **Lane:** `cross-domain` (`brand_survival_threshold: single-user incident`)

## Phase 1: CTO Engineering Fix (TDD) & Runbook Lockstep

- [x] **1.1** Write failing unit tests in `apps/web-platform/test/dsar-notifications.test.ts` (missing email address -> `dsar-export-failed-email-missing-address`; Resend error -> `dsar-export-failed-email-send-error`; zero email address in Sentry payload) and `apps/web-platform/test/dsar-export-workspace-source.test.ts` (`sendJobEmailBounded` throw -> `dsar-export-email-throw` for both `ready` and `failed` kinds). Verify tests fail (RED).
- [x] **1.2** Implement Sentry mirroring in `apps/web-platform/server/notifications.ts` (`sendDsarExportFailedEmail`) and `apps/web-platform/server/dsar-export.ts` (`sendJobEmailBounded`). Verify unit tests pass (GREEN).
- [x] **1.3** Update `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md` in lockstep (`workspace_source_unavailable` row and Sentry ops table for the 3 new `dsar-export-*` ops, keeping `"do not assume the user was told"`). Verify `dsar-export-runbook-vocabulary.test.ts` and `sentry-dsar-workspace-source-alert-op-contract.test.ts` pass.

## Phase 2: Legal Disclosures, Eleventy Mirrors & SHA Re-Pins

- [x] **2.1** Edit `docs/legal/data-protection-disclosure.md` and `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` in byte-identical lockstep per CLO Deliverable 1A (`**Last Updated:**`, §2.3(l), §2.3(ak), §5.3(a) parent + two sub-bullets + excluded paragraph). Leave the 5 L7 export-temp-copy sentences untouched.
- [x] **2.2** Edit `docs/legal/privacy-policy.md` and `plugins/soleur/docs/pages/legal/privacy-policy.md` in byte-identical lockstep per CLO Deliverable 1B (`**Last Updated:**`, §4.7 hosted KB semantic search + Right of access / portability, §8.1 two sub-bullets).
- [x] **2.3** Edit `docs/legal/gdpr-policy.md` and `plugins/soleur/docs/pages/legal/gdpr-policy.md` in byte-identical lockstep per CLO Deliverable 1C (`**Last Updated:**`, §3.7 Data-subject-rights fulfilment + hosted KB semantic search, §5.3 parent + two sub-bullets).
- [x] **2.4** Compute `sha256sum docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` and re-pin the three entries in `apps/web-platform/lib/legal/legal-doc-shas.ts`. Do NOT touch `apps/web-platform/lib/legal/tc-version.ts` (`TC_VERSION` stays `2.6.1`).

## Phase 3: Append-Only Article 30 Register, Compliance Posture & Counsel Review Addendum

- [x] **3.1** Edit `knowledge-base/legal/article-30-register.md` per CLO Deliverable 3A (PA-2 `#13311` `Superseded` blockquote after L101 + PA-36 `(h)` in-cell `Superseded` append before trailing ` |` on L794).
- [x] **3.2** Edit `knowledge-base/legal/compliance-posture.md` per CLO Deliverable 3B (prepend top HTML comment above L5, update `#13366` row Status & Notes append, append `#13366`-limb `Superseded` marker on `#13352` row while keeping `#13352` OPEN).
- [x] **3.3** Edit `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` strictly append-only per CLO Deliverable 3C (add `addendum_2026_12_07_pr_b:` frontmatter key + append `## Addendum — 2026-12-07 (PR #13678; docs PR-B — #13366 & #13390 discharge)` with `### 5. Ship-time attestation` placeholder; 0 deleted lines, 0 edits above L585). Do NOT edit `2026-12-counsel-review-13311.md` or `2026-12-counsel-review-13559.md`.

## Phase 4: Verification Suite, Commit & Push

- [x] **4.1** Run all legal CI gates, Vitest suites, `tsc --noEmit`, `npm run docs:build`, `markdown-lint.sh --repo-sweep`, `technical-ruling-gate.sh --branch`, `completion-floor.sh --phase work`, and strict additivity check (`0` deleted lines on `2026-12-counsel-review-13173.md`).
- [x] **4.2** Commit cleanly, push to `origin/feat-one-shot-13366-dsar-export-docs-prb` (draft PR `#13678`), increment `ci_cycles`, and emit run-health phase `3`.
