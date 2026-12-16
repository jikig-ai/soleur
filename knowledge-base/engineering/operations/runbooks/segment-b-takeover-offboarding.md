---
title: "Segment B Design Partner Takeover, Support & Offboarding Runbook"
type: runbook
date: 2026-12-16
plan: knowledge-base/project/plans/2026-12-16-feat-wave-3b-pr1-ops-runbook-customer-github-app-infra-plan.md
issues: [13980, 14006]
adr: knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md
related: [tenant-offboarding, alpha-tester-onboarding, github-app-provisioning, github-app-drift]
status: active
audience: Soleur operator (Jean, sole custodian until Paid Partner #2)
---

# Segment B Design Partner Takeover, Support & Offboarding Runbook

This runbook governs the complete operational lifecycle for **Segment B Design Partners** (solo B2B SaaS founders on 100% direct founder-owned third-party infrastructure accounts, contracting under `knowledge-base/legal/segment-b-design-partner-agreement-draft.md` and `knowledge-base/legal/data-processing-agreement-template.md`) and closes `#14006` (Beta Tester application triage ownership).

## Scope — Separation from Legacy Runbooks

- **Not `#3723` deploy-substrate tenants:** Partners under this runbook hold **100% direct founder-owned 3P infrastructure accounts** (hosting, database, DNS/CDN, payments, email, analytics, monitoring) in their own legal entity and billing profile. Do **not** use [`tenant-offboarding.md`](./tenant-offboarding.md) or `knowledge-base/legal/tenant-dpa-register.md` (which remain dedicated to `#3723`). Every Segment B DPA record lives in `knowledge-base/legal/customer-dpa-register.md` and GDPR Article 30(2) record `P-4` (`knowledge-base/legal/article-30-2-register.md`).
- **Not self-hosted CLI alpha testers:** Non-tenant self-hosted CLI alpha testers remain governed by [`alpha-tester-onboarding.md`](./alpha-tester-onboarding.md).
- **Zero-SSH primary diagnostic policy (`hr-no-ssh-fallback-in-runbooks`):** Every verification and triage step below runs via web consoles, Sentry, Better Stack, GitHub UI/API, Supabase Studio, or CI workflows — never interactive host shells.

---

## 1. Gate A Pre-Takeover Verification (Hard Preconditions)

Do **not** install the Customer GitHub App on a Design Partner repository or ingest customer code under Jikigai's Anthropic key until **all** six checks pass:

1. **B2B Legal Entity Verified:** Customer's Order Block carries legal company name, jurisdiction, and registration number (SIREN/SIRET/RCS, EIN, or Company No.) — B2B only, no consumers.
2. **Prohibited Data Boundary Confirmed:** Partner confirms zero GDPR Art. 9 special-category personal data, health/HDS/HIPAA records, PCI-DSS cardholder data, or regulated financial-institution production data.
3. **Anthropic Commercial Terms & ZDR Verified:** Jikigai's Anthropic PBC organization is confirmed on Commercial Terms with the Zero Data Retention (ZDR) amendment executed (no training on customer code, `$0` fixed annual minimum commit / prompt-caching preservation verified; see `knowledge-base/legal/data-processing-agreements/anthropic.md`), OR the partner elects BYOK in the Order Block.
4. **Sub-Processor DPA Posture Checked:** Confirm GitHub Inc and Doppler Inc Art. 28(3) DPA verification status in `knowledge-base/legal/compliance-posture.md` (`PENDING` items verified or explicitly recorded under founder Partner #1 risk acceptance prior to opening `P-4`).
5. **Bilateral Instruments Counter-Signed:** Both the Design Partner Agreement (`segment-b-design-partner-agreement-draft.md`) and GDPR Art. 28 Customer DPA (`data-processing-agreement-template.md`) are signed by both parties; external French counsel review remains triggered at **Paid Customer #2 or first enterprise DPA request** (whichever comes first).
6. **Registers Opened (Append-Only):**
   - Append Row 1 (and subsequent partners) to `knowledge-base/legal/customer-dpa-register.md` (`status: active`).
   - Activate `P-4` in `knowledge-base/legal/article-30-2-register.md` (`RESERVED` → active effective date; never back-date retroactively).
   - Add the partner's formal notice email to the 30-day sub-processor advance-notice list (`legal@jikigai.com`) and record annual SOC 2 / audit diary dates per DPA §10.3.

---

## 2. Post-Gate-A Readiness Assessment & Scoped Onboarding

Once Gate A is complete, run the Readiness Assessment and onboarding on a single guided call with the founder:

1. **Install Least-Privilege Customer GitHub App (`ADR-350`):**
   - Install **only** the dedicated Customer GitHub App (`CUSTOMER_GITHUB_APP_*`, defined in `apps/web-platform/infra/github-app-customer-manifest.json`) strictly on the designated partner repository(ies) — **never** install Soleur's privileged internal ops App (`soleur-ai`, which holds `administration:write`, `secrets:write`, `pages:write`).
   - Confirm granted permissions match the committed least-privilege manifest (`contents`, `pull_requests`, `issues`, `checks`, `actions` write for dispatch only; `administration` and `metadata` read).
2. **Guided Branch-Protection & Environment Walkthrough (CLO Condition C3 / `ADR-030` Approach A):**
   - Walk the founder through enabling branch protection / repository ruleset on `main` requiring founder PR approval before merge and requiring manual approval on the partner's production GitHub Environment (`production`) holding deployment secrets.
   - Verify Soleur holds zero GitHub org/repo admin rights and cannot modify rulesets, secrets, or Environment reviewers.
3. **Verify 100% Direct Founder-Owned 3P Infrastructure:**
   - Confirm cloud hosting, database, DNS/CDN, payment processor, transactional email, analytics, and uptime monitoring accounts are billed directly to the partner's own entity. Zero pass-through billing or Soleur-owned monitoring slots (`10/10` Better Stack cap preserved).
4. **Deliver Readiness Assessment Report:**
   - Run the read-only repository, CI, test, security, and deployment readiness audit and deliver the written Production Readiness Checklist before starting feature delivery.

---

## 3. Mon–Fri CET Business-Hours Support & Escalation Boundaries

Matches Gate A Design Partner Agreement §2.1, §2.3, and Schedule A verbatim:

- **Operating window:** **Monday–Friday, 09:00–18:00 CET/CEST (Paris business hours)**, excluding French statutory public holidays.
- **Legal standard (*obligation de moyens*):** Best-efforts engineering access and maintenance only. This is **not** a 24/7 on-call SRE service and carries **no guaranteed uptime SLA, no MTTR commitment, and no service credits**.
- **Single-custodian ownership (Design Partner #1):** Jean is the sole escalation owner during business hours until Paid Partner #2. Messages or alerts arriving outside Mon–Fri 09:00–18:00 CET queue to the next Paris business day at 09:00 CET.
- **Channels:** Designated async workspace / GitHub PR threads for engineering work; `legal@jikigai.com` for formal notices, termination notices, and GDPR requests.

---

## 4. 30-Day Offboarding & GDPR Art. 17 Deletion Proof

Trigger on (a) 30-day written termination notice for convenience (Agreement §9.2), (b) material breach notice (§9.3), or (c) immediate partner revocation of the Customer GitHub App. Every step below is **idempotent** so a mid-offboarding interruption can resume cleanly from the last uncompleted item:

1. **Mark Register Pending:** Update the partner's row in `knowledge-base/legal/customer-dpa-register.md` to `terminated-deletion-pending` with termination date and 30-day deletion deadline (DPA §13.4).
2. **Revoke & Confirm GitHub App Access (Premature-Revocation Tolerant):**
   - Have the partner uninstall the Customer GitHub App from their GitHub organization/repository (if the partner already uninstalled it before notifying Soleur, treat `404`/`401` installation probes as confirmed revocation and proceed directly to the ruleset sweep).
   - **Mandatory `bypass_actors` UI sweep:** Because GitHub does **not** auto-prune uninstalled Apps from repository rulesets (`2026-03-19-github-ruleset-stale-bypass-actors.md`), walk the founder through GitHub Settings → Rules → Rulesets to remove any lingering Customer App `bypass_actors` entry and record the UI timestamp attestation.
3. **Erase Soleur-Side Workspace Data & Audit PII (Strict FK Ordering):**
   - Revoke any active scoped installation tokens and workspace sessions.
   - Run the Art. 17 anonymise cascade (`anonymise_tenant_deploy_audit`, where applicable), enqueue fail-closed cross-host workspace tree erasure via `workspace_tree_erasure_requests` (`ADR-338`), and trigger `ADR-344` EC-4 Factory Orchestrator privacy erasure **before** deleting the partner's `auth.users` record via `account-delete.ts` (`auth.admin.deleteUser()`).
   - Preserve anonymized 12-month audit trail records strictly as required by DPA §13.5 (zero surviving personal data).
4. **Close Register & Send Written Confirmation:**
   - Flip the partner's row in `knowledge-base/legal/customer-dpa-register.md` from `terminated-deletion-pending` to `terminated-deleted` with completion date and evidence references.
   - Send written deletion confirmation to the partner's notice email within **30 days** of termination (DPA §13.4).

---

## 5. Beta Tester Application Triage SOP (Closes `#14006`)

Owns the `"We reply within 2 business days (Mon–Fri, CET)"` commitment on `soleur.ai/apply/received/` and the GDPR `PA-41` / Privacy Policy §4.18 duties for `public.beta_applications`:

- **Named owner:** **Jean** is the sole triage owner until Paid Partner #2 (single-custodian posture; backup owner deferred to Paid Partner #2).
- **Alert channel (zero-PII):** `apps/web-platform/server/ops-notice.ts` (`sendBetaApplicationOpsNotice`) sends a fixed-text, zero-PII Resend email (`ops@soleur.ai` → `ops@jikigai.com`) on each accepted application, matching Privacy Policy §4.18 and `PA-41`. Never mirror applicant PII into Discord, git commits, or GitHub issues.
- **Daily triage cadence:** Check `ops@jikigai.com` and Supabase Studio (`public.beta_applications`, deny-all RLS) every business day at **09:30 CET**; evaluate against `knowledge-base/product/segment-b-qualification-scorecard.md`; reply within **2 business days (Mon–Fri, CET)**.
- **Planned leave / French holidays:** Before any planned vacation or multi-day absence, enable an out-of-office auto-responder on `hello@soleur.ai` stating the return date so applicants receive transparent timing expectations.
- **Retention & quarterly purge (Privacy Policy §4.18 / Art. 5(1)(e)):** Delete rejected or inactive rows from `public.beta_applications` within **12 months** of `created_at` (or upon onboarding as a Design Partner). Run a manual Supabase Studio purge **at least quarterly** (first Monday of Jan/Apr/Jul/Oct), and automate via scheduled cron before the 12-month mark or once volume exceeds **50 applications/month**.
- **Art. 17 DSAR deletion (1-month statutory clock):** Route applicant deletion/access requests via `legal@jikigai.com`. On erasure, delete **both** the applicant's `public.beta_applications` row **and** any opted-in Buttondown subscriber record (`pricing-waitlist` / `homepage-waitlist`) within 1 month.

---

## 6. Paid Partner #2 Trigger Checklist (Deferred 4-Seat Ops/JIT Upgrades)

Under the single-custodian posture for Design Partner #1, added vendor-seat burn stays at **`$0`** (and `#12827`'s Better Stack 2→1 Responder reduction remains unblocked). **Before** onboarding Paid Partner #2 or granting any second human access to production secrets, `public.beta_applications` PII, or partner repositories, complete all five gates:

1. **Signed Confidentiality & IP Agreements (GDPR Art. 28(3)(b) / DPA §5.2):** Written confidentiality and IP assignment agreements on file for every team member granted prod, PII, or customer-repo access.
2. **Named Primary + Backup CET Rotation:** Assign a named Backup engineer for Mon–Fri 09:00–18:00 CET escalations and `#14006` `/apply` triage.
3. **GitHub Team Seats (1 → 4):** Provision individual named GitHub Team seats (`+$12/mo`) for logged repository access and Tier-B environment review approvals.
4. **Doppler Team Audit Logs:** Upgrade Doppler to a tier supporting per-seat RBAC and audit logs before issuing any non-Jean production or `soleur-github-app` access; eliminate any shared `ops@` login across Supabase, Sentry, Better Stack, and Doppler.
5. **Better Stack Backup Responder Seat:** Provision/retain a 2nd Responder license so escalation policies page Primary → Backup during Mon–Fri CET hours.
