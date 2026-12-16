---
title: "Wave 3A Internal Counsel & Accounting Brief — Segment B Legal Gate A + Gate B"
type: counsel-brief-internal
status: internal-working-brief
date: 2026-12-16
epic: 13980
related_issues: [13980, 4330, 4350, 14130, 14090, 7529, 7825, 7670, 7845]
custodian: clo
audience: "Internal working brief for Jikigai SARL gérant — retained for Paid Customer #2 / first enterprise DPA external-counsel engagement (outbound questionnaires dropped at 0 customers by founder decision 2026-12-16)"
---

> **INTERNAL WORKING BRIEF — DO NOT SEND VERBATIM TO EXTERNAL PARTIES.**
> This internal record consolidates the verified technical, product, marketing, finance, and legal facts from the Wave 3A cross-domain review (`Ref #13980`, updated `2026-12-16`). By explicit founder decision at 0 customers, paid external French *avocat* and *expert-comptable* engagements are **deferred to Paid Customer #2 / first enterprise DPA request** (both outbound questionnaires dropped), while Design Partner #1 proceeds under explicit operator risk acceptance on the French-law-hardened Gate A instruments once Anthropic Commercial + ZDR is verified. Draft material for future professional review, not legal advice.

---

# Wave 3A Internal Counsel & Accounting Brief (`Ref #13980`)

## 1. Engagement Objective & Gate A / Gate B Staging

Jikigai SARL (`RCS Paris 927 585 729`) is repositioning Soleur from an open-source/BYOK developer plugin to **Segment B**: an **AI Engineering Department led by a persistent AI CTO for solo SaaS founders** (recurring subscription with included monthly technical usage quota (*quota d'utilisation technique*), optional Readiness Assessment, and 100% direct founder-owned third-party infrastructure accounts).

To avoid paying external legal fees at 0 customers while eliminating every known drafting ambiguity up front, Wave 3A (`2026-12-16` founder decision) hardens the Gate A instruments directly under French statutory rules and peer French B2B SaaS benchmarks (e.g., BWorlds SAS) and stages execution in two clear gates:

- **Gate A (Pre-Design Partner #1 — operator risk-accepted, zero paid external counsel required yet):**
  1. French-law-hardened bilateral **Segment B Design Partner Agreement** (`knowledge-base/legal/segment-b-design-partner-agreement-draft.md`) and cleaned **Customer GDPR Art. 28 DPA** (`knowledge-base/legal/data-processing-agreement-template.md`): `monthly technical usage quota (quota d'utilisation technique)` per CMF Art. L.521-3 / ACPR `2022-P-01`, `EUR 1,000` paid liability floor per Code civil Art. 1170, full 5-limb CPI Art. L.131-3 IP assignment, AI informational disclaimer, and mandatory company legal entity + registration number in the Order Block.
  2. Live marketing wording proactively mitigated across all 18 repository files and both social banners (`"an AI CTO and AI engineering team that help you ship, operate and maintain your SaaS"` + `"Get access to an agentic software factory"`).
  3. **Better Stack `#7529` / `#7825` CLOSED (`2026-12-16`):** verified `Better Stack, Inc.` (Delaware, US), `AUTO` DPA via `https://betterstack.com/terms` -> `https://betterstack.com/dpa`, Europe log storage (`eu-central-1a`, 90d), and EU-US DPF + EU SCCs (Decision (EU) 2021/914, Schedule D). Remaining pre-Partner-#1 vendor check: **Anthropic** Commercial Terms verification + Zero Data Retention (ZDR) amendment (plus secondary vendor checks on **GitHub**, **Doppler**, **Proton** `#7845`, **Cloudflare** secondary account as applicable).
  4. Bilateral execution of Design Partner #1 instruments and opening of `P-4` in `knowledge-base/legal/article-30-2-register.md` and Row 1 in `knowledge-base/legal/customer-dpa-register.md`.
- **Gate B (Paid Customer #2 / first enterprise DPA request / self-serve B2B scale — triggers paid external French *avocat* & *expert-comptable* review):**
  1. Commission bundled external French *avocat* review of this brief, Gate A templates, and **Segment B Master Subscription Agreement / Terms & Conditions v3.0.0** (`TC_VERSION: 2.6.2 -> 3.0.0`), retiring the defunct EU ODR platform link repealed by Regulation (EU) 2024/3228.
  2. Promote counsel-approved `data-processing-agreement-template.md` to `docs/legal/data-processing-agreement.md` + Eleventy mirror.
  3. Close standing pre-external-tenant GDPR triggers enumerated in Section 5 below.

*(Wave 3A-1 — PR `#14226`, merged `2026-12-15` — already shipped the public `/legal/sub-processors/` SSOT closing `#4350`, `/legal/` hub refresh closing `#14130`, Sentry Vendor DPA parity, Better Stack 404 URL fix, and `scripts/lint-subprocessors-parity.py` CI guard.)*

---

## 2. CTO-Verified Technical Data Flows & Sub-processor Architecture

All flows below were verified directly against code and IaC as of `2026-12-15`:

| Component / Vendor | Verified Technical Flow & Residency | Open Pre-Gate-A Condition |
|---|---|---|
| **Anthropic PBC (US)** | Primary LLM inference for Jikigai-keyed managed plans (receives repo code, specs, prompts, tool outputs); BYOK workspaces use Customer's own key. Auto-incorporated Commercial Terms §C DPA (EU SCCs M2+M3). | Verify Commercial (not Consumer) account status + execute Zero Data Retention (ZDR) amendment (confirming `$0` minimum commit & prompt-caching preservation). |
| **Hetzner Online GmbH (DE / `hel1` FI)** | Primary Web Platform compute and workspace bare-git / working-tree storage (`hel1`, Helsinki, Finland). Signed AVV (`2026-03-19`). LUKS encryption at rest with host-held passphrase for unattended reboots (Privacy Policy §5.7; `#8624`). | None for AVV; ensure counsel confirms Privacy Policy §5.7 / DPA TOM 2 LUKS qualification is clear for B2B customers. |
| **Supabase Inc (`eu-west-1` IE)** | Postgres database, Auth, and Storage (`chat-attachments/*`, `dsar-exports/*`). Signed DPA (`2026-03-19`). RLS enabled on all `public` tables (5 predicate shapes checked by `scripts/check-tom4-rls-posture.sh`). | Confirm `web-2` / multi-tenant RLS & PA-38/PA-40 standing counsel items before external multi-user workspaces. |
| **Cloudflare Inc (US, Global / `WEUR`)** | Edge TLS proxy (`app.soleur.ai`, Cloudflare Pages `soleur.ai`), R2 (`soleur-cla-evidence`, zero Customer Data; `WEUR` location hint). Primary platform account auto-incorporated DPA (DPF + SCCs + CBPR). | Verify secondary operational account DPA acceptance; note `seo-rulesets.tf` is at 10/10 Free-plan slots (`security.soleur.ai` redirect deferred). |
| **Better Stack, Inc. (US; Europe logs `eu-central-1a`)** | Structured operational logs via Vector `0.43.1` VRL scrubbing (`pii_scrub_drop_userdata` + `pii_scrub_structured` + `pii_scrub_string`, HMAC-SHA256 `userIdHash`), 90-day retention. Live `https://betterstack.com/terms` auto-incorporates `https://betterstack.com/dpa` under `Better Stack, Inc.` (Delaware, US; EU-US DPF + EU SCCs Decision (EU) 2021/914 fallback). | **CLOSED `2026-12-16` (`#7529` / `#7825`):** Verified from Jikigai's paid Pay-as-you-go billing relationship and live Terms/DPA; updated in lockstep across `compliance-posture.md`, `encryption-posture-ledger.json`, `docs/legal/{sub-processors,privacy-policy,data-protection-disclosure,gdpr-policy}.md`, Eleventy mirrors, `LEGAL_DOC_SHAS`, and `article-30-register.md`. |
| **Sentry (`Functional Software GmbH`, DE Frankfurt)** | Error telemetry & cron heartbeats (`eu.sentry.io`, org `jikigai-eu`), 90-day rolling retention, HMAC-SHA256 `userIdHash`, Sentry Logs disabled. Standard EU DPA auto-incorporated via ToS. | Backfilled in `compliance-posture.md` & `/legal/sub-processors/` in Wave 3A-1 (`PR #14226`). |
| **Resend Inc (US, `eu-west-1` transport)** | Transactional notifications, inbound operational mail custody, approved outbound email. Auto-incorporated DPA (DPF + SCCs). | Note 30-day inbound retention with no deletion API (PA-27). |
| **Stripe Inc (US)** | Subscription & Readiness Assessment billing (PCI SAQ-A). Auto-incorporated DPA (DPF + SCCs). | Confirm B2B tax/VAT invoice configuration with *expert-comptable*. |
| **Bullet Train Ltd (Flagsmith, UK / AWS)** | Feature-flag evaluation (`transient: true` mandatory; pseudonymised `identifier` + `{ role, orgId }`). Auto-incorporated DPA via ToS Data Processor Appendix (UK Adequacy + UK IDTA + EU SCCs). | None blocking Gate A. |
| **Buttondown LLC (US)** | Docs site newsletter & beta-update lists (`newsletter`, `beta-updates`, `beta-applicant`, `regulated-waitlist`). **EU SCCs Module 2 ONLY — never EU-US DPF.** Legacy waitlist tags purged `2026-12-14` (`#14091`). | None blocking Gate A. |
| **GitHub Inc (US)** | Scoped GitHub App installed by Design Partner on Customer's repository(ies) + Jikigai source/CI. | Confirm GitHub Customer DPA acceptance (`PENDING -> AUTO`). |
| **Doppler Inc (US) / Plausible (EE) / Proton AG (CH)** | Secrets management (ops), cookie-free web analytics (ops), legal/ops email (`#7845`). | Verify Doppler & Plausible DPA status; resolve Proton DPA (`#7845`). |

---

## 3. CMO 3-Choice `"operate"` Wording Matrix & Sync Blast Radius (`Ref #14090` O1)

During Wave 2b (`PR #14195`, merged `2026-12-14`), Soleur deployed hero copy `"an AI CTO and AI engineering team that ships, operates and maintains your SaaS"` alongside the H2 `"We operate the agentic software factory for you"`. On `2026-12-16` (Wave 3A-2), by founder decision, Soleur proactively mitigated French-law ***obligation de résultat*** risk across all 18 repository files and both social banners by shifting the active operator role back onto the founder:

- **New live hero sub-line:** `"The technical co-founder you never had to hire: an AI CTO and AI engineering team that help you ship, operate and maintain your SaaS. You approve every production release before it ships and keep everything you own."`
- **New live How it works H2:** `"Get access to an agentic software factory"` (completely retiring `"We operate the agentic software factory for you"`).

External French counsel is asked to confirm that this updated wording cleanly preserves ***obligation de moyens*** alongside Schedule A business-hours boundaries; two ready fallbacks remain available if counsel requires dropping `"operate"` altogether:

| Choice | Hero Subheader Phrasing | Secondary H2 Phrasing | Positioning / Legal Trade-off |
|---|---|---|---|
| **Keep Updated Live Copy (Founder Preferred)** | `help you ship, operate and maintain your SaaS` | `Get access to an agentic software factory` | Keeps the punchy `"operate"` verb while grammatically assigning operation to **the founder** (`"help you ... operate"`) and eliminating `"We operate ... for you"` entirely. |
| **Fallback A (Drop `"operate"` — Exact Length)** | `help you ship, monitor and maintain your SaaS` | `Get access to an agentic software factory` | Zero layout risk; removes `"operate"` completely if counsel flags any residual ambiguity. |
| **Fallback B (Conservative)** | `help you ship, fix and maintain your SaaS` | `Get access to an agentic software factory` | Narrowest engineering/remediation verb set. |

### Sync Blast Radius (if counsel requires swapping to Fallback A or Fallback B)

Updating the hero/tagline phrase requires a single coordinated PR touching the exact **18 repository files + 2 social banner PNGs** updated in Wave 3A-2:

- **Site & test (12 files):** `plugins/soleur/docs/index.njk`, `plugins/soleur/docs/pages/{about,ai-cto,claude-code-plugins,company-as-a-service,getting-started,vision}.njk`, `plugins/soleur/docs/_data/site.json`, `plugins/soleur/docs/_includes/page-freshness.njk`, `plugins/soleur/docs/llms.txt.njk`, `plugins/soleur/test/seo-aeo-drift-guard.test.ts`, `README.md`.
- **Brand & `.pen` wireframes (6 files):** `knowledge-base/marketing/brand-guide.md`, `knowledge-base/marketing/marketing-strategy.md`, `knowledge-base/product/design/icp-realignment/designer-alignment-pack.md`, `knowledge-base/product/design/icp-realignment/homepage-hero-ai-engineering-department.pen`, `knowledge-base/product/design/brand/brand-x-banner.pen`, `knowledge-base/product/design/brand/brand-linkedin-cover.pen`.
- **Social banners & live profiles:** `plugins/soleur/docs/images/x-banner-1500x500.png` and `plugins/soleur/docs/images/linkedin-cover-1128x191.png`, re-uploaded on X (`@soleur_ai`), Bluesky (`@soleur.bsky.social`), and LinkedIn Company Page (`129094054`).

---

## 4. CFO Commercial, Tax & Billing Question Blocks (for French *Expert-Comptable* & Counsel)

1. **EU B2B VAT Reverse-Charge & B2B-Only Gate:** Required mandatory invoice mentions (*autoliquidation* — CGI Art. 283-2 / Directive 2006/112/EC Art. 44 & 196), VAT ID validation (VIES) before invoicing, *État récapitulatif TVA* (DES) filing obligations for Jikigai SARL, and Stripe Tax vs. manual invoice validation.
2. **US Customer Billing & Sales-Tax Economic Nexus:** French VAT treatment (*hors champ TVA française*, CGI Art. 259-1°), US state SaaS sales-tax economic nexus monitoring thresholds (e.g., `$100k` / `200` transactions per state), and whether line-item separation (engineering services vs. SaaS access) affects US taxability.
3. **Third-Party Infrastructure Pass-Through Eliminated (CGI Art. 267-II-2° *débours*):** Operator decided **100% direct founder-owned third-party infrastructure accounts** (embedded in `segment-b-design-partner-agreement-draft.md` §3). Confirm zero *débours* accounting or VAT resale exposure remains under this model.
4. **Monthly Technical Usage Quota (*Quota d'Utilisation Technique* — Non-E-Money / Revenue Recognition):** Confirm that a monthly technical usage quota (*quota d'utilisation technique*) that expires monthly with no rollover, zero monetary or cash value, hard-cap pause (no silent overages), and tooling-fault retry exclusion is accounted for as bundled SaaS/service revenue (not e-money / ACPR payment instrument under CMF Art. L.521-3 / ACPR Position `2022-P-01` and not deferred liability across periods) and how any optional quota extension is recognized.
5. **Readiness Assessment Accounting (*Prestation d'Audit* vs. *Acompte*):** Confirm invoicing and revenue recognition for a standalone fixed-fee Readiness Assessment report (recognized upon delivery, non-refundable, distinct from the monthly subscription rather than a refundable *acompte*).
6. **Pre-Sign Vendor Cost Gates (Operator Internal Checklist):**
   - Anthropic ZDR: confirm `$0` fixed annual minimum commit and prompt-caching preservation before signing.
   - Better Stack `#7529` / `#7825`: **CLOSED `2026-12-16`** — Pay-as-you-go billing confirms `Better Stack, Inc.` (Delaware, US) with auto-incorporated DPA (`https://betterstack.com/terms` -> `https://betterstack.com/dpa`), Europe log storage (`eu-central-1a`, 90d), and EU-US DPF + EU SCCs fallback; no Enterprise upgrade required.
   - External French counsel engagement (deferred to Paid Customer #2 / first enterprise DPA request): request a single fixed-fee or capped quote covering Gate A + Gate B bundled together when that trigger fires.

---

## 5. CLO 11 Consolidated Future-Counsel Questions & Standing Arms-Length Triggers

### Gate B Legal Questions (hardened internally for Design Partner #1; retained for external *avocat* review at Paid Customer #2 / first enterprise DPA request)

1. **French *obligation de moyens* vs. `"operate"` wording** — **MITIGATED `2026-12-16`:** updated across all 18 files + 2 banners to `"help you ship, operate and maintain your SaaS"` + `"Get access to an agentic software factory"`; confirm at Paid Customer #2.
2. **French Code civil Art. 1170 (*obligation essentielle*) & Art. 1231-3 (*faute lourde / dol*)** — **HARDENED `2026-12-16`:** raised paid cap floor from `EUR 100` to **`EUR 1,000`** (greater of `EUR 1,000` or 12 months' fees) in Design Partner Agreement §8 and DPA §12; confirm whether a separate GDPR/confidentiality super-cap is advised at Paid Customer #2.
3. **French CPI Art. L.131-3 IP assignment clause** — **HARDENED `2026-12-16`:** full 5-limb assignment (*droits cédés*, *étendue/destination*, *lieu*, *durée*, *rémunération*) written into Design Partner Agreement §5.1; confirm at Paid Customer #2.
4. **B2B-only qualification & consumer-law carve-out** — **HARDENED `2026-12-16`:** Order Block now mandates company legal entity name + official company registration number (SIREN/SIRET/RCS/EIN/Company No.) + VAT ID; confirm sufficiency for solo founders at Paid Customer #2.
5. **Dual-mode Anthropic PBC (Jikigai-keyed Commercial + ZDR vs. BYOK)** — Art. 28(2)/(4) sub-processor flow-down and US Chapter V TIA; Anthropic Commercial + ZDR verification remains a pre-Partner-#1 operator check.
6. **Better Stack contracting entity & transfer mechanism (`#7529` / `#7825`)** — **CLOSED `2026-12-16`:** `Better Stack, Inc.` (Delaware, US), `AUTO` DPA via Terms, Europe log storage `eu-central-1a`, EU-US DPF + EU SCCs (Decision (EU) 2021/914, Schedule D).
7. **Hetzner `hel1` LUKS host-held passphrase qualification** (Privacy Policy §5.7 / DPA Schedule 4 TOM 2, `#8624`) — confirm Art. 32 disclosure sufficiency at Paid Customer #2.
8. **Monthly technical usage quota (*quota d'utilisation technique*)** — **HARDENED `2026-12-16`:** renamed from `"AI credit allowance"` to `"monthly technical usage quota"` with explicit non-e-money wording under CMF Art. L.521-3 / ACPR Position `2022-P-01`; confirm at Paid Customer #2.
9. **Readiness Assessment non-refundable audit deliverable** — explicitly structured as standalone *prestation d'audit* (not *acompte*); confirm at Paid Customer #2.
10. **Gate B ToS v3.0.0 (`TC_VERSION: 2.6.2 -> 3.0.0`) & EU ODR platform repeal** (Regulation (EU) 2024/3228 — remove defunct ODR link; validate B2B MSA structure replacing consumer-style T&C).
11. **Standing pre-external-tenant GDPR backlog (`#7670`):** Confirm which standing Art. 30(1) / 30(2) counsel items MUST close before multi-user / self-serve scale:
    - `approval-queue` (PA-38 — live in prod; 30-day action-text scrub + 5-year / Art. 17(3)(e) retention on founder acceptance records PA-40, `#12365` / `#12197`);
    - `git-data` bare-repo store (PA-36 / PA-39 — third-party commit-author personal data basis: Art. 6(1)(f) LIA vs. Customer-as-controller under Art. 30(2) `P-4`, plus `web-2` D31);
    - `kb-semantic-search` (enabled by default since `2026-12-08`, PA-2 amended; external-counsel Trigger #1 deferred under recorded founder risk-acceptance in `2026-12-counsel-review-13311.md`);
    - `workspace_egress_audit_rollup` (PA-37 / `P-3` — stays OFF for external workspaces);
    - `PA-32` community observation / republication DPIA & remediation status (`#7100`);
    - `PA-7` indefinite CLA archive retention vs. 10-year R2 Lock Rule floor (`#7668`).

---

## 6. Outbound Questionnaires — Explicitly Dropped at 0 Customers (`2026-12-16`)

By explicit founder decision on `2026-12-16` (`0` paying customers; paid *avocat* and *expert-comptable* retainers deferred to Paid Customer #2 / first enterprise DPA request), **no outbound questionnaires were emitted under `knowledge-base/project/questionnaires/` in Wave 3A-2**. This internal brief preserves the consolidated question inventory so clean, sanitized outbound questionnaires can be generated via `soleur:questionnaire-generate` when the Paid Customer #2 trigger fires.

*Recorded 2026-12-15 and updated 2026-12-16 as an internal Wave 3A-2 working brief (`Closes #7529/#7825`, `Ref #13980`). Not legal or tax advice.*
