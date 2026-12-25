---
title: "Segment B Design Partner Agreement (Pre-Execution Gate A Template)"
type: design-partner-agreement-draft
status: draft-gate-a-operator-risk-accepted-dp1
not_yet_executed: true
pre_execution_blockers: [anthropic-commercial-zdr]
counsel_review_trigger: paid-customer-2-or-enterprise-dpa
custodian: clo
date: 2026-12-25
epic: 13980
related_issues: [13980, 4330, 7670, 7529, 7825, 14514]
governing_law: "France (Paris Commercial Court)"
entity: "Jikigai SARL, 25 rue de Ponthieu, 75008 Paris, France — RCS Paris 927 585 729"
---

> **DRAFT — PRE-EXECUTION WORKING AGREEMENT (OPERATOR RISK-ACCEPTED FOR DESIGN PARTNER #1; PAID EXTERNAL FRENCH COUNSEL DEFERRED TO PAID CUSTOMER #2 / FIRST ENTERPRISE DPA REQUEST).**
> This document was drafted internally using French statutory principles (Code civil Art. 1170 / 1231-3, CPI Art. L.131-3, CMF Art. L.521-3 / ACPR Position `2022-P-01`, CGI Art. 259-1° / 267-II-2°) and peer French B2B SaaS contract benchmarks; it does not constitute formal legal advice from an admitted *avocat*. **Pre-Partner-#1 Gate A conditions (mandatory before any non-Jikigai production repository access or Jikigai-keyed AI inference):** (1) Anthropic Commercial Terms + Zero Data Retention (ZDR) verified; (2) Better Stack `#7529` / `#7825` verified (**CLOSED `2026-12-16`:** `Better Stack, Inc.`, `AUTO` DPA, EU log storage `eu-central-1a`, EU-US DPF + EU SCCs); (3) both parties execute this Agreement and the accompanying Data Processing Agreement (`knowledge-base/legal/data-processing-agreement-template.md`) with Customer's verified company registration number, opening `P-4` in `article-30-2-register.md` and Row 1 in `customer-dpa-register.md`. External French *avocat* review triggers before **Paid Customer #2 or first enterprise DPA request** (whichever comes first).

---

# Part 1 — 1-Page Plain-Language Founder Summary

*(Accompanies the bilateral Agreement below so a solo SaaS founder can understand every key term in two minutes before legal review. In case of conflict, the executed Agreement in Part 2 governs.)*

- **Who this is for:** A solo SaaS founder operating through a registered business entity (B2B only — company registration number required; not a consumer) engaging Jikigai SARL to provide access to an AI Engineering Department (an AI CTO and AI engineering team that help you ship, operate, and maintain your SaaS) with founder-directed human oversight.
- **You own 100% of your code, data, domain, and cloud accounts:** Every line of custom code, migration, test, and documentation produced specifically for your product is assigned to you as created and paid for under French copyright law (CPI Art. L.131-3; noting AI-generated output copyrightability varies by jurisdiction under §5.2, and any generic Jikigai CI/config helper embedded in deliverables carries a perpetual, royalty-free license under §5.3). You hold 100% of your own third-party infrastructure accounts (cloud hosting, database, domain/DNS, payment processor, email, analytics) directly in your own company's name and pay those vendors directly — Jikigai never resells or passes through your hosting bills.
- **How work gets shipped:** You describe what you need; Jikigai's AI engineering system plans, writes, tests, and opens pull requests on your GitHub repository through a scoped GitHub App installation. Plans, reports, and AI-generated outputs are engineering aids — you review and approve every production release and hold final authority over your product, repository permissions, and deployments.
- **Best-efforts engineering (*obligation de moyens*), not an uptime guarantee:** Jikigai provides ongoing engineering capacity and maintenance during **Monday–Friday, 09:00–18:00 CET (Paris business hours, excluding French public holidays)**. This is **not** a 24/7 on-call SRE contract and carries no guaranteed uptime SLA or guaranteed commercial outcome.
- **How pricing and monthly usage quotas work:**
  1. **Readiness Assessment** (optional fixed-fee onboarding audit of your repository, tests, CI, and deployment setup — invoiced as a standalone engineering audit deliverable, earned on delivery and non-refundable once delivered).
  2. **Monthly Subscription & Execution Mode:**
     - **Jikigai-keyed execution (Soleur-managed plan):** recurring engineering access plus a **monthly technical usage quota (*quota d'utilisation technique*)** that resets each billing cycle, has zero monetary or cash value, and pauses dispatch of new automated runs at 100% rather than generating Jikigai-billed automatic overage fees; automated retries caused solely by Jikigai tooling faults do not consume your quota (§4.2(a)–(c)).
     - **Customer-keyed execution (Bring Your Own Key — BYOK, if elected in the Order Block):** any monthly, hourly, or per-run spending threshold configured in Soleur is a **best-effort "stop new requests" safeguard only**, **not** a hard billing cap. Your AI provider bills you directly for all API usage on your key — including already-dispatched requests, in-flight turns, late-reported provider usage, and any resulting overage (§4.2(d)).
- **Data protection & AI models:** Covered by the attached GDPR Article 28 Data Processing Agreement (DPA). Under Jikigai-keyed plans, AI inference runs on Anthropic PBC under Commercial Terms with Zero Data Retention (no training on your code) — verified prior to launch. You may revoke GitHub App access at any time.
- **Strict data boundary:** Do not submit healthcare records, regulated financial/payment-card data, or GDPR Article 9 special-category personal data during the Design Partner phase.
- **Liability & disputes:** Indirect and consequential damages are mutually excluded (§8.1), and each party's aggregate liability is capped at the greater of EUR 1,000 or 12 months' fees (with mandatory French-law carve-outs for wilful misconduct, gross negligence, confidentiality breach, payment obligations, and GDPR Art. 82 under §8). Governed by French law; exclusive jurisdiction of the Paris Commercial Court (*Tribunal des activités économiques de Paris*, §10).
- **Clean exit:** Month-to-month (or optional `[3]`-month initial cohort); either party may terminate for convenience on 30 days' written notice effective at the end of the then-current billing cycle (§9.2), or immediately for material breach uncured after 15 days' written notice (§9.3). Upon termination, you keep your repository, your cloud accounts, and all deliverables paid for, and Jikigai deletes or returns your workspace data within 30 days per the DPA.

---

# Part 2 — Segment B Design Partner Agreement (B2B)

**BETWEEN:**

1. **Jikigai SARL**, a French *société à responsabilité limitée* registered with the *Registre du Commerce et des Sociétés de Paris* under number **927 585 729**, with registered office at 25 rue de Ponthieu, 75008 Paris, France, represented by its *gérant* ("**Provider**" or "**Jikigai**"); and
2. **[PARTNER LEGAL ENTITY NAME]**, a [legal form] registered under number [registration number], with registered office at [address], acting exclusively in a professional business capacity ("**Design Partner**" or "**Customer**").

*(Each a "**Party**" and together the "**Parties**".)*

## 1. Purpose, B2B Qualification & Order of Precedence

1.1 **B2B-only engagement & business registration.** Customer represents and warrants that it is entering into this Agreement exclusively for professional business purposes as a registered commercial entity (*professionnel*) — confirmed by the company legal name and official business registration number (e.g., SIREN/SIRET, RCS, EIN, or Companies House number) recorded in the Order Block — and not as a consumer (*consommateur*) or non-professional (*non-professionnel*) under the French *Code de la consommation*.

1.2 **Scope.** Jikigai provides Customer with access to its agentic software factory and AI-assisted engineering service (an AI CTO and AI engineering team that help Customer ship, operate, and maintain Customer's SaaS through automated planning, code generation, verification, pull-request delivery, and founder-directed maintenance workflows) as further specified in **Schedule A (Access & Service Boundaries)** (the "**Services**").

1.3 **Order of precedence.** In the event of conflict between documents forming the contractual envelope, the following order applies: (1) Standard Contractual Clauses incorporated in the DPA; (2) the executed Data Processing Agreement ("**DPA**"); (3) this Design Partner Agreement and Schedule A; (4) any published Acceptable Use Policy (`https://soleur.ai/legal/acceptable-use-policy/`). During the Term, this Agreement supersedes the published Soleur Terms & Conditions (`https://soleur.ai/legal/terms-and-conditions/`, v2.6.2) for the Services covered herein.

## 2. Nature of Obligation (*Obligation de Moyens*) & Service Boundaries

2.1 ***Obligation de moyens* & informational AI outputs.** Jikigai performs the Services under a best-efforts professional obligation (*obligation de moyens*) in accordance with reasonable software-engineering practices. All plans, Readiness Assessment reports, code reviews, security diagnostics, recommendations, and AI-generated outputs are provided on an **"AS IS"** basis as informational engineering aids and do **not** constitute legal, regulatory, security-certification, or professional advice. Jikigai does not warrant that AI-generated code will be error-free, uninterrupted, free of third-party vulnerabilities, or achieve any particular commercial, revenue, or uptime result.

2.2 **Customer operational authority & release approval.** Customer remains at all times the sole operator and decision-maker for its SaaS business, end-user relationships, production infrastructure, regulatory compliance, and deployment approvals. Customer independently reviews, tests, and approves every pull request and production release before deployment into Customer's repositories or environments.

2.3 **Business-hours support; no 24/7 SRE or uptime SLA.** Engineering oversight, incident triage, and support operate exclusively during **Monday–Friday, 09:00–18:00 CET/CEST (Paris time), excluding French statutory public holidays**, as detailed in Schedule A. No 24/7 on-call paging, guaranteed response-time SLA, or availability credit applies under this Design Partner Agreement.

2.4 **Regulated-sector and special-category exclusion.** The Services under this Design Partner Agreement are not designed for, and Customer shall not use the Services to process, GDPR Article 9 special-category personal data, payment cardholder data (PCI-DSS), health data (*données de santé* / HDS / HIPAA), or regulated financial-institution production environments.

## 3. 100% Direct Founder-Owned Third-Party Infrastructure Accounts

3.1 **Direct ownership mandate (no pass-through billing / no *débours*).** Customer shall procure, hold in its own legal name, administer, and pay directly for **100% of Customer's third-party production and staging infrastructure accounts** (including cloud compute, managed databases, domain registrars, DNS/CDN, payment processors, transactional email providers, analytics, and error/log monitoring).

3.2 **Zero resale or pass-through.** Jikigai does not resell, bundle, advance, or pass through third-party infrastructure charges to Customer. Any operational access granted by Customer to Jikigai personnel or scoped automation tokens is strictly revocable by Customer at any time and governed by Schedule A.

3.3 **No liability for Customer third-party vendors.** Jikigai is not responsible for outages, billing changes, suspension, or data loss caused by Customer's third-party infrastructure providers.

## 4. Fees, Readiness Assessment & Monthly Technical Usage Quota

4.1 **Readiness Assessment (where selected).** Prior to recurring production work, Jikigai may perform a fixed-fee **Readiness Assessment** delivering a written technical audit report covering repository structure, test coverage, CI/CD pipelines, and security/deployment readiness. The Readiness Assessment is an independent audit deliverable (*prestation d'audit*), invoiced and earned upon delivery of the written report, and is not a refundable deposit (*acompte*) against future subscription fees.

4.2 **Monthly Subscription Fee & Monthly Technical Usage Quota (*quota d'utilisation technique*).** Customer pays the recurring monthly fee specified in the Order Block below (invoiced monthly in advance via Stripe, payable within [15 / 30] days — or charged automatically on renewal). The monthly subscription includes a non-transferable **monthly technical usage quota (*quota d'utilisation technique*)** metering automated AI engineering execution performed solely within Jikigai's Services during the active billing cycle:

- (a) **Strict service-usage meter (not e-money or payment instrument — CMF Art. L.521-3 / ACPR Position `2022-P-01`):** The monthly technical usage quota is an internal technical capacity limit usable exclusively within Jikigai's Services. It is not a currency, stored value, electronic money, or payment instrument, carries zero monetary or redemption value outside the Services, is non-refundable and non-transferable, and resets at the end of each monthly billing cycle with no rollover unless expressly agreed in writing.
- (b) **Pause on new automated runs; no Jikigai-billed automatic overage fees (Jikigai-keyed plans only):** Under a Jikigai-keyed plan (Model 1), when the monthly technical usage quota reaches 100%, Jikigai pauses dispatch of new automated runs until the next billing cycle or until Customer affirmatively approves a written quota extension or plan upgrade. Jikigai does not automatically bill overage fees to Customer and absorbs any minor in-flight turn overshoot incurred on Jikigai's own provider account rather than invoicing Customer an overage charge (without warranting instantaneous mid-turn cancellation on third-party AI APIs).
- (c) **Tooling-fault retry exclusion (Jikigai-keyed plans only):** Under a Jikigai-keyed plan, automated retries caused solely by Jikigai platform or infrastructure defects (rather than Customer repository test failures or Customer-requested iterations) do not count against Customer's monthly technical usage quota. This exclusion governs Jikigai's internal quota meter only and does not constitute a warranty or reimbursement of third-party provider billing under a Customer BYOK arrangement.
- (d) **Customer-Keyed Execution (BYOK — stop-new-requests safeguard only):** Where Customer elects **Customer BYOK** in the Order Block (presently Anthropic BYOK only; no other third-party BYOK provider is offered or enabled unless separately agreed in writing after compliance clearance), any monthly, hourly, or per-run spending threshold configured in the Services operates solely as a **best-effort "stop new requests" safeguard** that pauses dispatch of new automated requests once recorded spend reaches the threshold. It is **not a hard billing cap, spending guarantee, or provider-side limit**. Customer's AI provider bills Customer directly for all API consumption on Customer's key — **including already-dispatched requests, in-flight turns, concurrent activity, provider-side late-reported usage, and any resulting overage above a configured threshold**. Jikigai does not bill, proxy, cap at the provider billing plane, or reimburse third-party BYOK charges; Customer is solely responsible for configuring provider-side spend limits in its AI provider's billing console and for all charges incurred on Customer's API key (subject to Section 8).

4.3 **Taxes & VAT.** All fees are stated exclusive of applicable taxes. Where Customer is established in France, French VAT applies at the statutory rate. Where Customer is established in another EU Member State and supplies a valid intra-community VAT number, the B2B reverse-charge mechanism (*autoliquidation*, EU VAT Directive Art. 44 / 196) applies. Where Customer is established outside the EU (e.g., United States), services are invoiced exclusive of French VAT (*hors champ TVA française*, CGI Art. 259-1°), and Customer remains responsible for any local use or sales tax unless Jikigai is legally required to collect and remit it.

## 5. Intellectual Property

5.1 **Customer Pre-Existing IP & Customer Deliverables (French CPI Art. L.131-3 explicit assignment).** Customer retains all right, title, and interest in Customer's pre-existing codebases, data, trademarks, and documentation ("**Customer Pre-Existing IP**"). Subject to full payment of applicable fees, Jikigai hereby assigns to Customer on an exclusive basis, as and when created and delivered (*au fur et à mesure de leur création et livraison*, in accordance with Article L.131-1 of the French *Code de la propriété intellectuelle*), all assignable economic intellectual-property rights (*droits patrimoniaux*) in custom source code, migrations, tests, and documentation authored specifically for Customer under the Services ("**Customer Deliverables**"), specified in accordance with Article L.131-3 of the French *Code de la propriété intellectuelle* as follows:

- (a) **Assigned rights (*droits cédés*):** the rights of reproduction (on any current or future digital, cloud, or physical medium, in source or object code form), representation and public communication (by any electronic network or SaaS delivery channel), adaptation, modification, correction, integration, translation (including into any programming or natural language), and commercial exploitation or sublicensing;
- (b) **Scope & purpose (*étendue et destination*):** full unrestricted use, operation, hosting, distribution, commercialization, and further development of Customer's software products and business;
- (c) **Territory (*lieu*):** worldwide (*monde entier*);
- (d) **Duration (*durée*):** the entire legal duration of intellectual-property protection under French and foreign laws and international conventions, including any statutory extensions; and
- (e) **Consideration (*rémunération*):** fully included in the fees paid by Customer under Section 4.

5.2 **AI-generated output disclosure.** Customer acknowledges that Customer Deliverables incorporate AI-assisted code generation and that copyrightability of purely AI-generated output varies by jurisdiction. Jikigai assigns whatever rights it holds and warrants that Jikigai will not assert any claim over Customer Deliverables, without warranting third-party patent non-infringement or statutory copyright registrability of raw AI output.

5.3 **Jikigai Background IP & Tooling.** Jikigai retains exclusive ownership of all pre-existing and independently developed agent harnesses, prompts, skills, workflow scripts, orchestration software, templates, and general engineering know-how ("**Jikigai Background IP**"). Nothing in this Agreement transfers Jikigai Background IP to Customer. Where any Jikigai Background IP snippet (such as a generic CI helper or configuration template) is embedded in Customer Deliverables, Jikigai grants Customer a perpetual, worldwide, royalty-free, non-exclusive license to use, modify, and maintain it solely as part of Customer's product.

5.4 **Design Partner Feedback.** Customer may voluntarily provide product feedback, bug reports, or workflow suggestions. Customer grants Jikigai a perpetual, royalty-free license to use such feedback to improve Jikigai's products, provided Jikigai never discloses Customer's identity or Confidential Information without Customer's separate written consent.

## 6. Confidentiality

6.1 **Obligation.** Each Party shall hold the other Party's non-public technical, commercial, source-code, credential, and business information ("**Confidential Information**") in strict confidence using at least reasonable care, use it solely to perform or receive the Services, and not disclose it to third parties except to personnel, advisors, and Authorized Sub-processors bound by confidentiality obligations at least as protective.

6.2 **Standard exclusions & survival.** Confidentiality obligations exclude information that is or becomes public without breach, was lawfully known prior to disclosure, is independently developed without use of Confidential Information, or is legally required to be disclosed (with prompt prior notice where permitted). Confidentiality survives termination for **five (5) years** (and indefinitely for trade secrets and credentials).

## 7. Data Protection

7.1 **Attached DPA.** To the extent Jikigai processes Personal Data on Customer's behalf in performing the Services, the Parties execute and incorporate the attached GDPR Article 28 Data Processing Agreement.

7.2 **Sub-processors.** Jikigai's current sub-processor register is published at `https://soleur.ai/legal/sub-processors/`. Any addition or replacement of an Authorized Sub-processor requires 30 days' prior written notice under the DPA.

## 8. Limitation of Liability

*(Structured under French Code civil Art. 1170 essential-obligation validity — credible EUR 1,000 floor + 12 months' fees — and Art. 1231-3 mandatory dol / faute lourde carve-outs; subject to external French-counsel validation prior to Paid Customer #2 / first enterprise DPA request.)*

8.1 **Exclusion of indirect damages.** To the fullest extent permitted by French law, neither Party shall be liable for indirect or consequential damages (*dommages indirects*), including loss of revenue, loss of profits, loss of business opportunity, reputational damage, or cost of substitute services.

8.2 **Aggregate financial cap.** Subject to Section 8.3, each Party's total aggregate liability arising out of or relating to this Agreement and the DPA (whether in contract, tort, or otherwise) shall not exceed the **greater of (a) EUR 1,000 or (b) the total fees paid or payable by Customer to Jikigai under this Agreement during the twelve (12) months immediately preceding the event giving rise to liability**.

8.3 **Mandatory French-law carve-outs.** Nothing in this Agreement limits or excludes either Party's liability for: (a) wilful misconduct (*dol*) or gross negligence (*faute lourde*); (b) death or personal injury; (c) breach of confidentiality obligations (Section 6); (d) Customer's payment obligations; or (e) any liability that cannot lawfully be limited or excluded under mandatory French law or GDPR Article 82.

## 9. Term, Termination & Offboarding

9.1 **Term.** This Agreement commences on the Effective Date and continues on a month-to-month basis (or for an initial Design Partner cohort period of [3] months, renewing monthly thereafter) unless terminated under this Section 9.

9.2 **Termination for convenience.** Either Party may terminate this Agreement for convenience upon **thirty (30) days' prior written notice** to the other Party (effective at the end of the then-current monthly billing cycle).

9.3 **Termination for material breach.** Either Party may terminate immediately by written notice if the other Party commits a material breach that remains uncured fifteen (15) days after written notice specifying the breach.

9.4 **Offboarding & data deletion.** Upon termination or expiry: (a) Customer may immediately revoke Jikigai's GitHub App installation and any scoped access tokens; (b) Jikigai shall delete or return Customer Data held in Jikigai's workspace infrastructure within **30 days** in accordance with DPA §13.4; and (c) Customer retains full ownership of Customer's repositories, third-party accounts, and paid Customer Deliverables.

## 10. Governing Law & Jurisdiction

10.1 **French law.** This Agreement is governed by and construed in accordance with the laws of **France**, excluding conflict-of-laws rules and the UN Convention on Contracts for the International Sale of Goods (CISG).

10.2 **Exclusive jurisdiction.** Any dispute arising out of or in connection with this Agreement that the Parties cannot resolve amicably within thirty (30) days of written notice shall be submitted to the **exclusive jurisdiction of the *Tribunal des activités économiques de Paris* (Paris Commercial Court)**, notwithstanding multiple defendants or third-party claims.

---

# Part 3 — Schedule A: Access & Service Boundaries

| Dimension | Agreed Boundary |
|---|---|
| **Codebase Access** | Scoped GitHub App installation granted by Customer strictly to designated repository(ies). Customer retains sole GitHub org/repo admin ownership and may revoke access at any instant. |
| **Third-Party Infrastructure Accounts** | **100% direct founder-owned.** Hosting, database, DNS/CDN, payments, email, analytics, and monitoring accounts remain in Customer's own legal entity and billing profile. Zero pass-through billing by Jikigai. |
| **Deployment & Production Control** | Jikigai opens pull requests with automated verification checks. Customer controls final merge/release approval rules and production credentials (least-privilege scoped CI/staging tokens only where explicitly authorized by Customer). |
| **Operating Hours & Support** | Monday–Friday, 09:00–18:00 CET/CEST (Paris business hours), excluding French statutory public holidays. No 24/7 on-call rotation; no uptime SLA. |
| **AI Inference Mode** | **Model 1 — Jikigai-keyed execution:** Jikigai-keyed Anthropic PBC Commercial API with Zero Data Retention (verified prior to launch), governed by the monthly technical usage quota and no-Jikigai-billed-overage terms in §4.2(a)–(c); **OR** **Model 2 — Customer-keyed execution (BYOK):** Customer-supplied Anthropic BYOK key if elected in the Order Block, governed strictly by the best-effort stop-new-requests safeguard and direct Customer billing allocation in §4.2(d) (no hard billing cap). Zero model training on Customer code under Anthropic Commercial Terms. |
| **Prohibited Data Classes** | No GDPR Art. 9 special-category data, health/HDS/HIPAA data, PCI-DSS cardholder data, or regulated financial-institution production data. |
| **Communication Channels** | Designated async workspace / GitHub PR threads + email (`legal@jikigai.com` for formal notices). |

## Order Block *(mandatory company registration fields before execution)*

- **Effective Date:** `[YYYY-MM-DD]`
- **Design Partner Legal Entity Name (B2B only):** `[COMPANY LEGAL NAME & FORM — e.g., SAS / SARL / LLC / Inc. / Ltd]`
- **Official Company Registration Number (required):** `[SIREN / SIRET / RCS / EIN / COMPANY NO.]`
- **VAT ID (required for EU B2B reverse-charge):** `[EU VAT NUMBER or N/A (non-EU)]`
- **Registered Office Address:** `[FULL REGISTERED BUSINESS ADDRESS]`
- **Designated Repository(ies):** `[ORG/REPO]`
- **Readiness Assessment Fee (optional):** `[EUR / USD AMOUNT or N/A]`
- **Monthly Subscription Fee & Monthly Technical Usage Quota Tier:** `[TIER & AMOUNT / MONTH]`
- **AI Inference Mode:** `[ ] Jikigai-keyed Anthropic (Commercial + ZDR — §4.2(a)–(c) monthly technical usage quota)   [ ] Customer Anthropic BYOK (§4.2(d) best-effort stop-new-requests safeguard only; direct provider billing)`
- **Notice Emails:** Provider: `legal@jikigai.com` | Customer: `[CUSTOMER LEGAL EMAIL]`

*(Signature blocks intentionally omitted in draft template state; added on final per-partner execution copy once Anthropic Commercial + ZDR is verified.)*
