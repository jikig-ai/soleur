# Tasks: Wave 3A-1 — Public `/legal/` Hub Refresh, Sub-Processor SSOT & Parity Guard

Plan: `knowledge-base/project/plans/2026-12-15-wave-3a-1-legal-hub-and-sub-processors-plan.md`
Epic: #13980 | Closes: #4350, #14130 | PR: #14226 | Branch: `feat-wave-3a-legal-gate-a-french-counsel-packet`

## Phase 1: Wireframe & Failing Regression Tests (TDD RED)

- [ ] 1.1 Author desktop (`1440px`) + mobile (`390px`) `.pen` wireframe at `knowledge-base/product/design/legal/wave-3a-legal-hub-and-sub-processors.pen` covering `/legal/` (2-section IA: `Platform & Data Protection (8)` + `Open-Source Contributors (2)`) and `/legal/sub-processors/` (table + 30-day advance notice callout).
- [ ] 1.2 Create `scripts/lint-subprocessors-parity.test.sh` with >=12 synthesized mutation + live-repo assertions (clean baseline, live repo, missing vendor, extra unvetted vendor, `NOT EXECUTED` status overclaim, `PENDING` status overclaim, internal-artifact leakage on canonical & mirror, Buttondown DPF overclaim, non-vacuity floors, missing file rc=2, malformed table rc=2, duplicate vendor) and a direct-exit `cases == passes + fails` conservation floor compatible with `scripts/guard-vacuity-floor.test.sh`.
- [ ] 1.3 Extend `scripts/lib/legal-normalise.test.sh` with unit assertions verifying `(sub-processors.md)`, `(./sub-processors.md)`, and `(/legal/sub-processors/)` collapse identically to `(LINK_SUBPROCESSORS)` (keeping `FIXTURE_NORMALISED_SHA="a90acb1a46fdf6ed"` unchanged) and bump the live-smoke floor from `>= 9` to `>= 10`.
- [ ] 1.4 Extend `apps/web-platform/test/legal-doc-shas-guard.test.ts` (update `EXPECTED_COUNT=10` doc comment and add mirror-drift test case asserting `plugins/soleur/docs/pages/legal/sub-processors.md` mutation fails with `sub-processors body drift`).
- [ ] 1.5 Extend `apps/web-platform/test/legal-doc-consistency.test.ts` (bump `DOCS.length >= 10`, add `"sub-processors"` to `expect.arrayContaining`, and add a regression sentinel banning `https://betterstack.com/legal/dpa` and requiring `https://betterstack.com/dpa` on both canonical and mirror `privacy-policy` and `data-protection-disclosure`).
- [ ] 1.6 Update `plugins/soleur/test/segment-b-positioning-guard.test.ts` `derivedLegalPages.length` floor from `>= 10` to `>= 11` (`legal/index.html` + 10 legal pages).
- [ ] 1.7 Run targeted suites (`bash scripts/lint-subprocessors-parity.test.sh`, `bash scripts/lib/legal-normalise.test.sh`, `cd apps/web-platform && npx vitest run test/legal-doc-shas-guard.test.ts test/legal-doc-consistency.test.ts`) and verify expected RED failures before implementation.

## Phase 2: Sentry Parity & Better Stack 404 Fix (FR-1 & FR-2)

- [ ] 2.1 Add `Sentry (Functional Software GmbH)` row (`AUTO`, verified `2026-12-15`, DE Frankfurt `eu.sentry.io`, standard EU-region DPA + belt-and-suspenders SCCs) to `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`), keeping columns 1–5 of all 14 existing rows untouched.
- [ ] 2.2 Update `scripts/encryption-posture-ledger.json` `providers[]` `"provider": "Sentry"` row: set `"compliance_posture_key": "Sentry (Functional Software GmbH)"`, `"dpa_status": "auto"`, refresh `"retrieved_on": "2026-12-15"` / `"verify_by": "2027-06-13"` / `notes`, and refresh `"Google (osv.dev)"` `notes` stale `"13/13"` wording.
- [ ] 2.3 Verify `python3 scripts/lint-encryption-posture.py --repo-sweep` and `bash scripts/lint-encryption-posture.test.sh` exit 0.
- [ ] 2.4 Replace `https://betterstack.com/legal/dpa` with `https://betterstack.com/dpa` across all 4 live sites (`docs/legal/privacy-policy.md` §5.14, `plugins/soleur/docs/pages/legal/privacy-policy.md` §5.14, `docs/legal/data-protection-disclosure.md` §4.2, `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` §4.2), preserving Better Stack's honest `NOT EXECUTED` / `#7529` status.
- [ ] 2.5 Prepend byte-identical paraphrase-only `December 15, 2026` notes to `**Last Updated:**` in canonical & mirror `privacy-policy.md` and `data-protection-disclosure.md` (zero Guard 1 banned claims or `probe_legal_corpus_truth.py` forbidden literals), and update both mirror hero `<p>` dates to `Last Updated December 15, 2026`.

## Phase 3: Canonical & Mirror Sub-Processors + Lockstep Gates (FR-3 & FR-4)

- [ ] 3.1 Create canonical `docs/legal/sub-processors.md` with clean founder-readable tables covering all 15 `compliance-posture.md` vendors (10 Web Platform/Infra + 5 Operational/Docs/Comms), honest open-DPA labels (`DPA execution open` / `Verification pending`), Buttondown EU SCCs Module 2 only, FreeTSA non-processor note, 30-day advance notice (`legal@jikigai.com`), `.md` sibling links, zero internal artifacts, and zero Guard 1 banned tokens.
- [ ] 3.2 Create Eleventy mirror `plugins/soleur/docs/pages/legal/sub-processors.md` (`permalink: legal/sub-processors/`, `layout: base.njk`, hero `<p>Effective December 15, 2026 | Last Updated December 15, 2026</p>`, `/legal/<slug>/` sibling links, zero normalized body drift vs canonical).
- [ ] 3.3 Add the 3 `sub-processors` link rules (`(sub-processors.md)`, `(./sub-processors.md)`, `(/legal/sub-processors/)` -> `(LINK_SUBPROCESSORS)`) to `collapse()` in `scripts/lib/legal-normalise.sh`.
- [ ] 3.4 Compute `sha256sum docs/legal/{privacy-policy,data-protection-disclosure,sub-processors}.md`, update `apps/web-platform/lib/legal/legal-doc-shas.ts` (repinning `privacy-policy` & `data-protection-disclosure`, adding `sub-processors`), bump `EXPECTED_COUNT=10`, and enrol `"sub-processors"` in `BODY_EQUIVALENCE_DOCS` in `apps/web-platform/scripts/check-tc-document-sha.sh` (keeping `TC_VERSION = "2.6.2"` untouched).
- [ ] 3.5 Update `knowledge-base/legal/compliance-posture.md`: `last_updated: 2026-12-15`, top-of-file conditioned-on-merge HTML comment for PR `#14226`, `## Legal Documents` (add `Sub-processors` row, refresh `Privacy Policy` & `Data Protection Disclosure` to `2026-12-15`, keep `Terms & Conditions` at `2.6.2`), and update `#4350` in `## Active Compliance Items` + `## Completed Compliance Work`.

## Phase 4: Parity Linter, `/legal/` Hub Refresh & Runner Wiring (FR-5 & FR-6)

- [ ] 4.1 Implement `scripts/lint-subprocessors-parity.py` importing `scripts/lib/encryption_posture/guards_providers.py` helpers, enforcing all 5 invariants (non-vacuity floors, bidirectional vendor parity, no status overclaim on open DPAs, zero internal-artifact leakage on canonical + mirror, Buttondown SCC-only honesty) and printing `SUBPROCESSORS_PARITY_OK posture=<N> public=<M>`.
- [ ] 4.2 Register `scripts/lint-subprocessors-parity-unit` and `scripts/lint-subprocessors-parity-live` directly beneath `scripts/lint-legal-registers-live` in `scripts/test-all.sh` and add both labels to `ALWAYS_ON_SUITES` in `scripts/lib/test-affected-paths.sh`.
- [ ] 4.3 Update `plugins/soleur/docs/pages/legal.njk` to restructure `/legal/` into **Platform & Data Protection (`category-count`: `8`)** and **Open-Source Contributors (`category-count`: `2`)**, rewrite the stale intro + Privacy Policy + Cookie Policy + Data Protection Disclosure cards to Segment B General-register copy, and add the 10th `Sub-processors` card linking `/legal/sub-processors/`.

## Phase 5: Verification, Visual Check, GDPR Gate & CLO Attestation (FR-7)

- [ ] 5.1 Run all parity, SHA, drift, vacuity, orphan, Vitest, and Eleventy Guard 1 / SEO-AEO suites and confirm 0 failures:
  - `python3 scripts/lint-subprocessors-parity.py`
  - `bash scripts/lint-subprocessors-parity.test.sh`
  - `bash scripts/guard-vacuity-floor.test.sh`
  - `python3 scripts/lint-encryption-posture.py --repo-sweep && bash scripts/lint-encryption-posture.test.sh`
  - `bash apps/web-platform/scripts/check-tc-document-sha.sh`
  - `bash scripts/lib/legal-normalise.test.sh`
  - `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`
  - `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`
  - `bash scripts/probe-legal-corpus-truth.sh`
  - `bash scripts/lint-orphan-test-suites.sh`
  - `bash scripts/test-all.sh --print-selection`
  - `cd apps/web-platform && npx vitest run test/legal-doc-shas-guard.test.ts test/legal-doc-consistency.test.ts`
  - `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts plugins/soleur/test/seo-aeo-drift-guard.test.ts`
- [ ] 5.2 Build Eleventy site and verify desktop (`1440x900`) and mobile (`390x844`) Playwright screenshots of `/legal/` and `/legal/sub-processors/` (zero horizontal overflow, responsive layout matching `.pen` wireframe).
- [ ] 5.3 Run `soleur:gdpr-gate` (0 unresolved Critical) and commit internal v1 CLO attestation at `knowledge-base/legal/audits/2026-12-counsel-review-wave-3a-1-subprocessors-legal-hub.md`, then verify `bash scripts/lint-legal-registers.sh` exits 0.
- [ ] 5.4 Run `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` and confirm `[PASS]`.
