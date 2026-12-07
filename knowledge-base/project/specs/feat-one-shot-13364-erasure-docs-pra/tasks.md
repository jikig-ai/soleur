# Tasks: docs PR-A — revert DPD §10.3(b) per-host erasure qualification (#13364)

- **Plan:** `knowledge-base/project/plans/2026-12-07-docs-revert-dpd-erasure-qualification-plan.md`
- **Verbatim CLO texts:** `knowledge-base/project/specs/feat-one-shot-13364-erasure-docs-pra/clo-drafted-texts.md`
- **Decision record:** `knowledge-base/project/specs/feat-one-shot-13364-erasure-docs-pra/decision-challenges.md`
- **Branch:** `feat-one-shot-13364-erasure-docs-pra`
- **PR:** `#13664` (`Closes #13364` in PR body, never title; label `semver:patch`)
- **Lane:** `cross-domain` (`brand_survival_threshold: single-user incident`)

## Phase 1: Legal Disclosures, Eleventy Mirrors & SHA Re-Pins

- [x] **1.1** Edit `docs/legal/data-protection-disclosure.md` and `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` in byte-identical lockstep: keep §10.3(b) Sentence 1 unchanged, apply Block 1 (§10.3(b) L2 replacement), Block 2 (§10.3(b) S3 `#13311` update), Block 3 (§2.3(ak) `#13311` update), Block 8 DPD `**Last Updated:**` prepend, and mirror hero `<p>Effective February 20, 2026 | Last Updated December 7, 2026</p>`. Leave historical `**Amended:** December 3, 2026` and `Previous:` chains untouched.
- [x] **1.2** Edit `docs/legal/privacy-policy.md` and `plugins/soleur/docs/pages/legal/privacy-policy.md` in byte-identical lockstep: apply Block 4 (§4.7 semicolon join `#13311` update), Block 5 (§7 `#13311` update), Block 8 Privacy Policy `**Last Updated:**` prepend, and mirror hero `<p>Effective February 20, 2026 | Last Updated December 7, 2026</p>`. Leave historical `**Amended:** December 3, 2026` and `Previous:` chains untouched.
- [x] **1.3** Edit `docs/legal/gdpr-policy.md` and `plugins/soleur/docs/pages/legal/gdpr-policy.md` in byte-identical lockstep: apply Block 6 (§3.7 `#13311` update), Block 7 (§8.4 `#13311` update), Block 8 GDPR Policy `**Last Updated:**` prepend, and mirror hero `<p>Effective February 20, 2026 | Last Updated December 7, 2026</p>`. Leave historical `**Amended:** December 3, 2026` and `Previous:` chains untouched.
- [x] **1.4** Compute `sha256sum docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` and re-pin the three entries in `apps/web-platform/lib/legal/legal-doc-shas.ts`. Do NOT touch `apps/web-platform/lib/legal/tc-version.ts` (`TC_VERSION` stays `2.6.1`).

## Phase 2: Article 30 Register, Counsel Review Addendum & Compliance Posture

- [x] **2.1** Edit `knowledge-base/legal/article-30-register.md`: insert Block 9 (`> **Superseded 2026-12-07 ...**`) immediately below PA-2's untouched Dec 3 `#13311` amendment paragraph (before `---` above `## Processing Activity 3`). Verify even `**` parity and zero MD028 adjacent blockquotes.
- [x] **2.2** Edit `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` strictly append-only: add Block 10's `addendum_2026_12_07:` frontmatter key immediately before closing `---` and append Block 10's `## Addendum — 2026-12-07` at bottom. Make zero edits to any existing line.
- [x] **2.3** Edit `knowledge-base/legal/compliance-posture.md` per Block 11: set `last_updated: 2026-12-07`, prepend top HTML audit comment above `2026-12-02: #12983`, update `#13364` row in-cell (`CLOSED — fires on the merge of PR #13664 (docs PR-A; Finding B discharged)` + Notes append), and update `#13352` row in-cell (Status stays `OPEN` + Notes append for `#13364` limb). Verify 5-column GFM pipe count on both rows.

## Phase 3: Verification, Legal CI Gates & Ship-Time CLO Attestation

- [x] **3.1** Run all AC-6 verification commands and confirm every one exits 0:
  - `bash apps/web-platform/scripts/check-tc-document-sha.sh`
  - `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`
  - `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`
  - `bash scripts/lint-legal-registers.sh`
  - `bash scripts/probe-legal-corpus-truth.sh`
  - `(cd apps/web-platform && ./node_modules/.bin/vitest run test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts)`
  - `npm run docs:build`
  - `bash scripts/markdown-lint.sh --repo-sweep`
- [x] **3.2** Run the ad-hoc (uncommitted) `TS-6` claim-absence & non-overclaim check across `docs/legal/` and `plugins/soleur/docs/pages/legal/` (stripping paren-depth-aware `*(...)*` spans and skipping `^(\*\*Amended:\*\*|\*\*Corrected )` lines) and confirm zero stale live single-host account-deletion claims remain while all 6 `#13311` surfaces retain `does not overwrite|without overwriting` and host-local non-account `whole-workspace deletion outside account` language.
- [x] **3.3** Run diff-scope and strict-additivity checks (against `$(git merge-base origin/main HEAD)` before commit AND against `origin/main...HEAD` after commit): confirm changed paths outside `knowledge-base/project/(plans|specs)/` and `knowledge-base/INDEX.md` equal the exact 10 files in `## Files to Edit`, and confirm `2026-12-counsel-review-13173.md` has zero `-` lines.
- [ ] **3.4** At `soleur:ship` Phase 5.5 Counsel-Review CLO-Attestation Gate (overriding `counsel-review-clo-attestation.md` Steps 1 & 2 bullet 3 — no new audit file, no edit to existing `status:` line): obtain `soleur:legal:clo` attestation appended as `### Ship-time attestation — <merge_date>` under `## Addendum — <merge_date>` in `2026-12-counsel-review-13173.md`; if UTC merge date moved past `2026-12-07`, apply Merge-Date Condition (1) across all 3 date formats (`<Month D, YYYY>`, `<YYYY-MM-DD>`, `addendum_<YYYY_MM_DD>`) plus PA-2's `Authority:` cross-ref and re-pin `LEGAL_DOC_SHAS`; re-run all 3.1 gates post-mutation; set PR `#13664` label `semver:patch`, include `Closes #13364` in PR body (not title) with all non-diff paths backtick-quoted, and verify all 3 post-merge workflows (`web-platform-release.yml`, `version-bump-and-release.yml`, `deploy-docs.yml`) go green.
