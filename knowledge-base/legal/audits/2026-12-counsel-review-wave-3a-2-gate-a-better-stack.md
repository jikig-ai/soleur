---
title: "CLO Counsel-Review Attestation — Wave 3A-2 Better Stack #7529/#7825 Closure, Tagline Refresh & French-Law Gate A Hardenings"
type: counsel-review
date: 2026-12-16
issue: 7529
epic: 13980
related_issues: [7529, 7825, 13980, 4330, 7670]
pr: 14267
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1 — conditioned on merge of PR #14267)"
signed_off_at: 2026-12-16
signed_off_by: "CLO agent function (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto; not external French counsel)"
disposition: "DISCHARGED for the merge of PR #14267 (void if unmerged). Not external counsel."
re_evaluation_triggers: "1. Design Partner #1 pre-execution gate (Anthropic Commercial Terms + ZDR verification and bilateral Design Partner Agreement + Customer DPA execution opening P-4 and Row 1 in customer-dpa-register.md) OR 2. Paid Customer #2 or first enterprise DPA request (whichever comes first — triggers external French avocat review of Gate A templates, Gate B ToS v3.0.0 retiring EU ODR link, and standing #7670 items) OR 3. Any change to Better Stack's contracting entity, auto-incorporated DPA terms, EU log storage region, or EU-US DPF / EU SCCs posture"
brand_survival_threshold: single-user-incident
---

> **INTERNAL V1 CLO ATTESTATION — DRAFT MATERIAL FOR FUTURE COUNSEL REVIEW, NOT LEGAL ADVICE.**
> Attested internally on `2026-12-16` under the Soleur-as-tenant-zero posture (zero external customers). By explicit founder decision (`2026-12-16`), paid external French *avocat* and *expert-comptable* review is deferred to **Paid Customer #2 / first enterprise DPA request** (Design Partner #1 proceeds under explicit operator risk acceptance once Anthropic Commercial + ZDR is verified and Gate A instruments are counter-signed).

# CLO Attestation — Wave 3A-2 (`Closes #7529`, `Closes #7825`, `Ref #13980`, `Ref #4330`)

## 1. Scope Verified

1. **Better Stack `#7529` & `#7825` Lockstep Closure (Public + Internal Corpus):**
   - Verified directly from Jikigai's paid Pay-as-you-go billing relationship and live `https://betterstack.com/terms` + `https://betterstack.com/dpa` (read `2026-12-16`; zero private invoice identifiers, payment details, amounts, or personal emails committed to git):
     - **Contracting legal entity:** `Better Stack, Inc.` (Delaware corporation, United States) — correcting the prior `Better Stack s.r.o.` (Czech Republic) assumption.
     - **GDPR Art. 28(3) DPA status:** **`AUTO`** — auto-incorporated via `https://betterstack.com/terms` (*"All data processing activities by the Service will be governed by the data processing agreement available at: betterstack.com/dpa"*); DPA preamble binds the Better Stack customer and Better Stack company identified on the ordering document.
     - **Storage region & retention:** Europe log storage (`eu-central-1a`, 90-day retention).
     - **GDPR Chapter V transfer mechanism:** Because `Better Stack, Inc.` is US-established and DPA §7.1 permits US and sub-processor transfers, GDPR Chapter V applies despite Europe log storage; DPA §7.2 governs transfers via **EU-US Data Privacy Framework (DPF)** (plus Swiss/UK DPF) with automatic fallback to **EU Standard Contractual Clauses (Commission Implementing Decision (EU) 2021/914, Schedule D)**.
   - Updated in strict lockstep across:
     - `knowledge-base/legal/compliance-posture.md` (`## Vendor DPA Status`, top comment, `#4330` row, Completed Compliance Work)
     - `scripts/encryption-posture-ledger.json` (`Better Stack` provider entry: `compliance_posture_key: "Better Stack, Inc."`, `dpa_status: "auto"`, `retrieved_on: "2026-12-16"`, `verify_by: "2027-06-14"`, `tracking_issue: "#6911"`)
     - `docs/legal/{sub-processors,privacy-policy,data-protection-disclosure,gdpr-policy}.md` and all four Eleventy mirrors (`plugins/soleur/docs/pages/legal/*`)
     - `apps/web-platform/lib/legal/legal-doc-shas.ts` (4 SHA-256 pins recomputed; `TC_VERSION` stays `2.6.2`, `docs/legal/terms-and-conditions.md` untouched)
     - `knowledge-base/legal/article-30-register.md` (append-only PA-8 §(d)/(e), Vendor Mapping Better Stack row, and Register Maintenance item 21)
2. **Hero Tagline, How-It-Works H2 & Social Banner Refresh (18 Files + 2 PNG Banners):**
   - Proactively replaced `"ships, operates and maintains"` and `"We operate the agentic software factory for you"` with `"an AI CTO and AI engineering team that help you ship, operate and maintain your SaaS"` and `"Get access to an agentic software factory"` to align public copy with French ***obligation de moyens*** and assign operational authority to the founder.
3. **French-Law & Peer-SaaS Hardenings on Unexecuted Gate A Templates & Registers:**
   - `knowledge-base/legal/segment-b-design-partner-agreement-draft.md`: renamed AI credit allowance -> **monthly technical usage quota (*quota d'utilisation technique*)** per CMF Art. L.521-3 / ACPR Position `2022-P-01`; raised paid cap floor from `EUR 100` to **`EUR 1,000`** per French Code civil Art. 1170; added full 5-limb **CPI Art. L.131-3** IP assignment; added AI informational disclaimer; required company legal name + commercial registration number (SIREN/SIRET/RCS/EIN/Company No.) in Order Block.
   - `knowledge-base/legal/data-processing-agreement-template.md`: fixed all 6 pre-execution factual defects + Better Stack (`Better Stack, Inc.`, `AUTO`, `EU-US DPF + EU SCCs`) + `EUR 1,000` cap floor alignment + live Buttondown DPA URL; preserved Schedule 4 TOM 4, TOM 7, and §9 access-control untouched (`scripts/check-tom4-rls-posture.sh` 22/22 PASS).
   - Created append-only `knowledge-base/legal/customer-dpa-register.md` (`0` signed rows, leaving `tenant-dpa-register.md` dedicated to `#3723`), reserved `P-4` in `knowledge-base/legal/article-30-2-register.md`, and updated internal `knowledge-base/legal/audits/2026-12-wave-3a-counsel-brief.md` (zero outbound questionnaires created under `knowledge-base/project/questionnaires/`).

## 2. `TC_VERSION` Tier Assessment

- **Tier 2 clarifying / accuracy correction — `TC_VERSION` (`2.6.2`) UNCHANGED.**
- `docs/legal/terms-and-conditions.md` is untouched. The four edited public legal notices (`sub-processors`, `privacy-policy`, `data-protection-disclosure`, `gdpr-policy`) correct the contracting legal entity, auto-incorporated DPA status, and Chapter V transfer safeguard for an already-disclosed operational-logging processor (`Better Stack, Inc.`), introducing zero new processing purposes, personal-data categories, or sub-processors and zero changes to customer contractual rights or fees.

## 3. Standing Pre-Execution Conditions & Re-Evaluation Triggers

1. **Before Design Partner #1 production access:** verify Anthropic Commercial Terms + execute Anthropic Zero Data Retention (ZDR) amendment; execute bilateral Design Partner Agreement + Customer DPA with Customer's verified company registration number; append Row 1 to `knowledge-base/legal/customer-dpa-register.md` and open `P-4` in `knowledge-base/legal/article-30-2-register.md`.
2. **Before Paid Customer #2 or first enterprise DPA request (whichever comes first):** engage external French commercial and data-protection *avocat* to review `segment-b-design-partner-agreement-draft.md`, `data-processing-agreement-template.md`, Gate B ToS v3.0.0 (`TC_VERSION: 2.6.2 -> 3.0.0`, retiring the repealed EU ODR link), and standing `#7670` items consolidated in `knowledge-base/legal/audits/2026-12-wave-3a-counsel-brief.md`.
3. **No regulated code paths modified:** this change modifies documentation, legal notices, internal legal drafts/registers, and `LEGAL_DOC_SHAS` / `encryption-posture-ledger.json` pins only; zero runtime database, auth, egress, or data-collection code paths change.
