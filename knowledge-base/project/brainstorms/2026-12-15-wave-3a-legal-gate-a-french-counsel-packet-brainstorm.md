---
title: "Wave 3A: Legal Gate A & External French-Counsel Review Packet"
date: 2026-12-15
status: active
epic: 13980
related_issues: [13980, 7529, 7825, 4350, 14130, 4330, 7670, 7845, 14090]
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Wave 3A: Legal Gate A & External French-Counsel Review Packet

## What We're Building

Wave 3A executes the first track of **Segment B Epic Wave 3 (`Ref #13980`)**: clearing **Legal Gate A** (the hard legal, public-transparency, and French-counsel prerequisites before Design Partner #1 touches production, paid or unpaid) and bundling the **Gate B** commercial/tax/ToS v3 counsel questions into a single external French counsel + French *expert-comptable* engagement (target deadline `2027-01-15`).

Wave 3A delivers in **two clean sequential PRs**:

1. **Wave 3A-1 (Public `/legal/` Trust Fixes & Sub-Processor SSOT):**
   - Add the missing **Sentry (`Functional Software GmbH`)** row to `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`) in lockstep with `scripts/encryption-posture-ledger.json` (`scripts/lint-encryption-posture.py`).
   - Fix the broken **Better Stack DPA URL** (`https://betterstack.com/legal/dpa` -> `https://betterstack.com/dpa`, verified HTTP 404 vs live DPA) across canonical and Eleventy mirror `privacy-policy.md` and `data-protection-disclosure.md` (with `LEGAL_DOC_SHAS` repins; keeping Better Stack's `NOT EXECUTED` / `#7529` status honest until Jikigai's invoice entity `Better Stack, Inc.` vs `Better Stack s.r.o.` is verified).
   - Publish the 10th canonical legal document **`docs/legal/sub-processors.md`** + Eleventy mirror **`plugins/soleur/docs/pages/legal/sub-processors.md`** served at `https://soleur.ai/legal/sub-processors/` (`Closes #4350` for canonical public URL; `security.soleur.ai` subdomain alias deferred per CTO ruling because Cloudflare Free `seo-rulesets.tf` is 10/10 slots full). Project only clean, founder-readable fields (zero internal hostnames, PR/issue numbers, or IaC telemetry).
   - Add **`scripts/lint-subprocessors-parity.py`** (+ `.test.sh`, registered in `scripts/test-all.sh`) enforcing bidirectional vendor coverage against `compliance-posture.md`, no status overclaim on `NOT EXECUTED`/`PENDING` rows, zero internal-artifact leakage, and non-vacuity floors.
   - Update all lockstep legal gates: `apps/web-platform/lib/legal/legal-doc-shas.ts`, `EXPECTED_COUNT=10` + `"sub-processors"` in `BODY_EQUIVALENCE_DOCS` (`check-tc-document-sha.sh`), `scripts/lib/legal-normalise.sh` `collapse()` rules for `sub-processors`, and `apps/web-platform/test/legal-doc-shas-guard.test.ts`.
   - Rewrite stale plugin-only card summaries and intro copy on **`plugins/soleur/docs/pages/legal.njk`** (`Closes #14130`), restructuring `/legal/` into **Platform & Data Protection (8 cards)** + **Open-Source Contributors (2 cards)** with a committed `.pen` wireframe (`knowledge-base/product/design/legal/wave-3a-legal-hub-and-sub-processors.pen`, desktop + `390px` mobile) satisfying `wg-ui-feature-requires-pen-wireframe`.
   - Pass `soleur:gdpr-gate`, Guard 1 (`segment-b-positioning-guard.test.ts`), `legal-doc-consistency.test.ts`, `lint-legal-mirror-drift-baseline.sh`, and CLO v1 attestation.

2. **Wave 3A-2 (Gate A Counsel Packet, Drafts & Outbound Expert Questionnaires):**
   - Clean up all 6 factual defects in `knowledge-base/legal/data-processing-agreement-template.md` (Segment B dual-mode Anthropic primary + BYOK exception; Buttondown US + EU SCCs Module 2 only; Hetzner `hel1` LUKS + `#8624` qualification; Better Stack alignment; remove inline draft/superseded markers; align §12 liability cap and preserve `scripts/check-tom4-rls-posture.sh`), keeping `status: draft-pending-counsel-review` and `not_yet_executed: true`.
   - Author internal AI-drafted **Segment B Design Partner Agreement + Access & Service Boundaries Schedule + 1-Page Founder Summary** (`knowledge-base/legal/segment-b-design-partner-agreement-draft.md`, prominently marked `DRAFT — DO NOT SEND`, enforcing 100% direct founder-owned 3P infra accounts and Mon–Fri CET business-hours boundaries; keeping `TC_VERSION = "2.6.2"` untouched until counsel-approved Gate B ToS v3.0.0).
   - Author internal **Wave 3A Counsel Brief** (`knowledge-base/legal/audits/2026-12-wave-3a-counsel-brief.md`) capturing CTO-verified data flows, CMO's 3-choice `"operates"` wording matrix (`#14090` O1 Option B `"ships, operates and maintains"` vs 29-char exact-length Fallback A `"ships, monitors and maintains"` vs Fallback B `"ships, fixes and maintains"`, plus `"We operate the agentic software factory"` H2 and 11-file + 2-banner sync blast radius), CFO's 5 commercial/tax blocks, and CLO's standing arms-length triggers (`#7670`, `kb-semantic-search`, `web-2`/git-data D31, `approval-queue` PA-38, `legal_acceptance` PA-40).
   - Append-only updates to `knowledge-base/legal/article-30-register.md` and `knowledge-base/legal/article-30-2-register.md` (reserving Design Partner processing record `P-4`, controller identity empty until execution) + DPA execution register readiness (`tenant-dpa-register.md` dual-purpose or `customer-dpa-register.md`, 0 signed rows).
   - Emit **2 outbound expert questionnaires** under `knowledge-base/project/questionnaires/` (`status: draft`, `needed_by: 2027-01-15`, strict `soleur:questionnaire-generate` allowlist, stop-list, `lint-questionnaire-identity.sh`, and `redact-sentinel.sh`):
     1. `2026-12-15-french-commercial-data-protection-counsel-wave-3a-legal-gate-a.md`
     2. `2026-12-15-french-accountant-segment-b-vat-tax-billing.md`

## Why This Approach

- **Two sequential PRs (Wave 3A-1 then Wave 3A-2):** Wave 3A-1 ships immediate public trust wins on `soleur.ai/legal/` and `/legal/sub-processors/` with tight mechanical parity checks (SHA pins, mirror drift, encryption-posture ledger, Guard 1, `.pen` wireframe), while Wave 3A-2 focuses cleanly on Gate A legal drafts, Art. 30 registers, and the two outbound expert questionnaires without mixing Eleventy/UI surface changes with contract drafts.
- **Two targeted outbound questionnaires (Counsel vs *Expert-Comptable*):** Keeps French commercial/GDPR legal questions separate from French bookkeeping/VAT/tax questions (avoiding counsel hourly rates for accounting decisions while bundling Gate A + Gate B into one legal engagement).
- **100% direct founder-owned 3P infra accounts:** Eliminates the `"passed through transparently at cost"` fallback from the Segment B MSA/Design Partner Agreement, avoiding French CGI Art. 267-II-2° (*débours*) VAT and margin distortion on Jikigai SARL.
- **Canonical `soleur.ai/legal/sub-processors/` now, `security.soleur.ai` deferred:** Cloudflare Free `seo-rulesets.tf` is at 10/10 slots; shipping `/legal/sub-processors/` satisfies GDPR Art. 28(2) and DPA §6.1 immediately with zero Terraform apply coupling.

## Key Decisions

1. **Delivery sequencing (Operator confirmed 2026-12-15):** 2 sequential PRs — Wave 3A-1 (public `/legal/` trust fixes + `#4350` + `#14130` + Sentry/Better Stack fixes) followed immediately by Wave 3A-2 (Gate A counsel packet, cleaned DPA template, Design Partner Agreement draft, Art. 30 updates, and 2 outbound questionnaires).
2. **Outbound questionnaires (Operator confirmed 2026-12-15):** 2 separate role-only questionnaires (`french-commercial-data-protection-counsel` and `french-accountant`), both `status: draft` with `needed_by: 2027-01-15`.
3. **3P infra billing stance (Operator confirmed 2026-12-15; CFO aligned):** Mandate 100% direct founder-owned third-party infrastructure accounts (drop `"passed through transparently at cost"`).
4. **Canonical sub-processor URL & parity guard (Ruled by CTO agent, 2026-12-15):** Publish `docs/legal/sub-processors.md` + mirror at `https://soleur.ai/legal/sub-processors/` enrolled in `BODY_EQUIVALENCE_DOCS`, add `scripts/lint-subprocessors-parity.py`, extend `scripts/lib/legal-normalise.sh` `collapse()`, bump `EXPECTED_COUNT=10`, add Sentry to `compliance-posture.md` + `encryption-posture-ledger.json`, and defer `security.soleur.ai` subdomain redirect.
5. **Two-instrument Gate A / Gate B staging & `TC_VERSION` (Ruled by CLO agent, 2026-12-15):** Use a bilateral counsel-reviewed Design Partner Agreement + Art. 28 DPA for Design Partner #1 (Gate A); reserve `TC_VERSION = "3.0.0"` (`2.6.2 -> 3.0.0`) for counsel-approved Segment B MSA/ToS v3 (Gate B, including retiring the defunct EU ODR link under Reg. (EU) 2024/3228). Keep `TC_VERSION = "2.6.2"` untouched in Wave 3A.
6. **Hero `"operates"` wording in counsel packet (CMO + CLO aligned):** Keep live Option B (`"ships, operates and maintains your SaaS"`) unchanged pending counsel verdict; present a clean 3-choice matrix in the counsel packet with 29-char exact-length Fallback A (`"ships, monitors and maintains"`) and conservative Fallback B (`"ships, fixes and maintains"`), plus the secondary `"We operate the agentic software factory"` H2.
7. **`/legal/` IA & `.pen` wireframe (CPO + CMO aligned):** Split `/legal/` into **Platform & Data Protection (8 cards)** and **Open-Source Contributors (2 cards)**, retiring `"local-only tool"` / plugin-only card text (`#14130`), backed by a committed desktop + `390px` mobile `.pen` wireframe (`wg-ui-feature-requires-pen-wireframe`).

## User-Brand Impact

- **Artifact:** Wave 3A Legal Gate A surfaces — `soleur.ai/legal/` (`#14130`), `soleur.ai/legal/sub-processors/` (`#4350`), canonical legal notices (`privacy-policy.md`, `data-protection-disclosure.md`), Gate A Design Partner Agreement & Customer DPA drafts, Art. 30 registers, and external French-counsel / *expert-comptable* questionnaires.
- **Vector:** Onboarding Design Partner #1 onto production with stale `"local-only tool"` disclosures, a broken 404 Better Stack DPA link, an omitted Sentry sub-processor, unsigned Anthropic ZDR / unverified Better Stack entity, or unvalidated French-law `"operates"` / Art. 1170 wording exposes Jikigai SARL to uncapped liability, Art. 28 GDPR violations, or immediate founder trust collapse.
- **Threshold:** `single-user incident`.

## Domain Assessments

**Assessed:** Legal (CLO), Product (CPO), Engineering (CTO), Finance (CFO), Marketing (CMO), plus Phase 1.1 `repo-research-analyst` and `learnings-researcher`. `ROADMAP_DRIFT=none`.

- **CLO:** Discovered live `https://betterstack.com/terms` auto-incorporates `https://betterstack.com/dpa` under `Better Stack, Inc.` (Delaware, US; DPF + SCCs), contradicting our docs' 404 `/legal/dpa` URL and `Better Stack s.r.o.` intra-EU assumption (`#7529`/`#7825`); flagged missing Sentry row in `compliance-posture.md`; audited 6 defects in `data-processing-agreement-template.md`; defined Gate A vs Gate B split, 11 external-counsel questions, and binding `soleur:gdpr-gate` / SHA / Art. 30 guardrails.
- **CPO:** Confirmed `/legal/` `"local-only tool"` text causes immediate credibility loss for Segment B founders; required clean founder-readable projection on `/legal/sub-processors/` (zero raw telemetry/PR numbers), Platform vs Contributor 2-section `/legal/` split, `.pen` wireframe (desktop + `390px`), and a 1-page plain-language Founder Summary in the Gate A signing pack.
- **CTO:** Ruled canonical `soleur.ai/legal/sub-processors/` over `security.soleur.ai` (`seo-rulesets.tf` 10/10 full); mapped every CI lockstep (`check-tc-document-sha.sh` `EXPECTED_COUNT=10`, `BODY_EQUIVALENCE_DOCS`, `legal-normalise.sh` `collapse()`, `lint-encryption-posture.py` Sentry lockstep, `segment-b-positioning-guard.test.ts` banned-claims scan); verified exact technical data-flow facts for Anthropic, Better Stack (`eu-central-1a`, 90d, Vector 0.43.1 VRL), Hetzner (`hel1` LUKS), Supabase (`eu-west-1`), Cloudflare (2 accounts, `WEUR`), and GitHub App permissions.
- **CFO:** Defined 5 mandatory tax/billing question blocks (EU B2B VAT reverse-charge / B2B-only entity gate, US sales-tax economic nexus & itemized invoicing, CGI Art. 267-II-2° *débours* elimination, monthly credit allowance non-e-money / hard-cap overrun absorption / retry separation, Readiness Assessment *prestation d'audit* vs *acompte*); flagged pre-sign vendor cost gates (Anthropic ZDR minimum commit & prompt-caching preservation; Better Stack `#7529`/`#7825` Enterprise upsell check; single-retainer counsel budget).
- **CMO:** Drafted Guard-1-clean Segment B copy for all 4 stale `legal.njk` surfaces (`#14130`); supplied 3-choice `"operates"` counsel decision matrix (Option B vs 29-char Fallback A `"ships, monitors and maintains"` vs Fallback B `"ships, fixes and maintains"`) and full 11-file + 2-banner sync blast radius.

## Open Operator Vendor-Execution Gates (Parallel to Wave 3A PRs — Hard Gate Before Partner #1 Prod)

1. **Better Stack invoice & locality verification (`#7529`, `#7825`):** Inspect Jikigai's Better Stack invoice/ordering document to verify contracting entity (`Better Stack, Inc.` US vs `Better Stack s.r.o.` CZ) and email `hello@betterstack.com` for written `eu-central-1a` locality + EEA-only support attestation (confirming $0 upsell) before flipping `#7529` to `AUTO`/executed.
2. **Anthropic Commercial Terms + ZDR:** Verify Commercial (not Consumer) account status in Anthropic Console, confirm $0 fixed commit & prompt-caching preservation, and execute Zero Data Retention (ZDR) amendment.
3. **Pending vendor DPA verifications:** Confirm GitHub Customer DPA acceptance (`PENDING -> AUTO`), Doppler DPA verification, Proton AG DPA (`#7845`), and Cloudflare `Soleur Keyward` account (`ef4cdddb`) DPA acceptance.
4. **External counsel & accountant send:** Send both Wave 3A-2 outbound questionnaires (`needed_by: 2027-01-15`), flip `status: draft -> sent`, and execute Gate A instruments with Design Partner #1 only after counsel sign-off.
