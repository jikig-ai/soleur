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
3. **Anthropic Commercial Terms & ZDR Verified:** Jikigai's Anthropic PBC organization is confirmed on Commercial Terms with the Zero Data Retention (ZDR) amendment executed (no training on customer code, `$0` fixed annual minimum commit / prompt-caching preservation verified; see `knowledge-base/legal/data-processing-agreements/anthropic.md` — update `zero_retention_amendment: signed` in `anthropic.md` and PA-22(f) upon execution so the legal corpus stays in sync), OR the partner elects BYOK in the Order Block.
4. **Sub-Processor DPA Posture Checked:** Confirm open Art. 28(3) DPA items in `knowledge-base/legal/compliance-posture.md` and `docs/legal/sub-processors.md` — specifically **GitHub Inc** (`PENDING`), **Doppler Inc** (`AUTO` — verification pending), and **Proton AG** (`NOT EXECUTED`, `#7845`, mailbox custodian for `legal@jikigai.com` and `ops@soleur.ai`) — are verified/executed or explicitly recorded under founder Partner #1 risk acceptance prior to opening `P-4` (Better Stack `#7529`/`#7825` verified and closed `2026-12-16` as `Better Stack, Inc.`, `AUTO`, `eu-central-1a`, EU-US DPF + EU SCCs).
5. **Bilateral Instruments Counter-Signed:** Both the Design Partner Agreement (`segment-b-design-partner-agreement-draft.md`) and GDPR Art. 28 Customer DPA (`data-processing-agreement-template.md`) are signed by both parties; external French counsel review remains triggered at **Paid Customer #2 or first enterprise DPA request** (whichever comes first).
6. **Registers Opened (Append-Only — zero personal names in public git):**
   - Append Row 1 (and subsequent partners) to `knowledge-base/legal/customer-dpa-register.md` matching all 11 columns (`Record ID`, `Customer Slug (no personal name)`, `Legal Entity & Jurisdiction`, `DPA Version / SHA-256`, `Principal Agreement Ref`, `AI Inference Mode`, `Signed Date`, `Counter-Signed Date`, `Art. 30(2) Record` = `P-4`, `Status` = `dpa-signed` on counter-signature → `active` once Gate A passes and production processing begins, `Notes`).
   - Activate `P-4` in `knowledge-base/legal/article-30-2-register.md` (`RESERVED` → open fresh naming the Customer controller on counter-signature; never back-date retroactively).
   - Add the partner's formal notice email to the 30-day sub-processor advance-notice list (`legal@jikigai.com`, DPA §6.1) and diarise the **12-month SOC 2 Type II evaluation status update** under DPA §10.3 (reasonable-best-efforts evaluation only, not a date-certain certification warranty; annual Customer audit requests remain governed by DPA §10.1).

---

## 2. Post-Gate-A Readiness Assessment & Scoped Onboarding

Once Gate A is complete, run the Readiness Assessment and onboarding on a single guided call with the founder.

**Open governance boundary (`#14380`):** The separate owner decision in [#14380](https://github.com/jikig-ai/soleur/issues/14380) on historical repository-binding verification remains open; do not assume its outcome. Never widen `DOGFOOD_ACCOUNT_IDS` (`[145963795]`) for Design Partners, and never commit partner `account_id`, `installation_id`, logins, or non-public repository names into the public repository (keep private operational IDs in Doppler and private ops evidence only).

**Account-type posture (CLO Ruling L2):** `Organization` is the default GitHub account type. `account.type === "User"` is conditionally permitted for a verified contracting B2B solo founder **only** when all four preconditions hold before writing any `User` `account_id` into Doppler `CUSTOMER_GITHUB_APP_BINDINGS`: (a) the partner's B2B legal-entity Order Block (legal entity name, jurisdiction, registration number) is verified; (b) `Doppler Inc` Art. 28(3) DPA, Chapter V transfer mechanism, and secret-version-history retention/purge mechanics are verified and aligned with `docs/legal/sub-processors.md` and DPA Schedule 2 (non-waivable for `User` accounts because a personal `User` `account_id` is GDPR Art. 4(1) personal data); (c) the installation is scoped to **Selected repositories**; and (d) branch-protection / GitHub Environment manual-approval feasibility is confirmed.

**Gate-A binding activation order (CPO C1–C2, COO E1–E4):**

1. **Open the Reviewed Register & Committed Record PR (Zero Partner IDs in Git):**
   - Append the partner's row to `knowledge-base/legal/customer-dpa-register.md` (`Status` = `dpa-signed`, updating frontmatter `executed_rows` and setting `not_yet_executed: false` on Row 1) and add only the opaque `Record ID` to `apps/web-platform/server/github/gate-a-binding-records.json` in the same reviewed PR. CI enforces parity via `scripts/customer-dpa-register-guard.sh assert-parity` and `apps/web-platform/test/customer-dpa-register-parity.test.ts`.
   - Do **not** merge or deploy this PR until the compact single-line Doppler entry below is staged and verified (otherwise runtime emits `op: "customer-bindings-config"` `reason: "invalid_or_missing_entries"` until Doppler is updated).
2. **Stage Compact Single-Line Binding in Doppler `soleur/prd` (Unpinned Default):**
   - Default to the **unpinned** shape `{"<RECORD_ID>":{"account_id":<ID>}}` so a partner reinstall survives without a dead-end `"Disconnect → Connect"` → `"Apply as a Beta Tester"` loop (CPO C2). Only add `"installation_id":<ID>` when strict installation pinning is explicitly required, and record that a pinned reinstall requires updating `installation_id` in Doppler plus a fleet redeploy before reconnecting.
   - Always format `CUSTOMER_GITHUB_APP_BINDINGS` with `jq -c` (compact single-line JSON with zero `\n`/`\r` bytes) so `doppler secrets download --no-file --format docker` never injects escaped newlines into container env files (COO Trap E2).
   - **Pre-seeding before Install (recommended, CPO C1):** When the partner's `account_id` is known before installation, pre-seed `CUSTOMER_GITHUB_APP_BINDINGS` (`jq -c`), verify with `bash scripts/bootstrap-customer-github-app.sh --stage verify-binding --record-id <RECORD_ID> --pre-install`, merge the PR (triggering `.github/workflows/web-platform-release.yml` to deploy the updated `gate-a-binding-records.json` + container env), and then guide the founder through installing `soleur-customer` so `/connect-repo` binds on the first pass without a transient refusal.
3. **Install Least-Privilege Customer GitHub App (`ADR-350`) & Verify Live Binding:**
   - Install **only** the dedicated Customer GitHub App (`CUSTOMER_GITHUB_APP_*`, defined in `apps/web-platform/infra/github-app-customer-manifest.json`) strictly on the designated partner repository(ies) — **never** install Soleur's privileged internal ops App (`soleur-ai`, which holds `administration:write`, `secrets:write`, `pages:write`).
   - Confirm granted permissions match the committed least-privilege manifest (`contents`, `pull_requests`, `issues`, `checks` write; `actions` write for dispatch only; `administration: read`, `members: read`, and `metadata: read`). Read back Organization `members: read` with `gh api apps/soleur-customer --jq .permissions.members` and read the live App Setup URL as `/connect-repo` (`https://app.soleur.ai/connect-repo`) in GitHub App settings, matching the committed manifest's `setup_url`; any mismatch stops onboarding.
   - Run `bash scripts/bootstrap-customer-github-app.sh --stage verify-binding --record-id <RECORD_ID> --installation-id <INSTALLATION_ID> --require-committed` (checking the DPA register, whole-map compact Doppler JSON across all committed partners without collisions, and live customer-JWT `GET /app/installations/{id}` with `suspended_at == null` and `account.type` verification; stdout/stderr stay strictly neutral). If the binding was seeded in Doppler *after* the PR merged (Doppler-only change), run the same-version fleet redeploy via `.github/actions/dispatch-web-redeploy/track.sh` after `--stage verify-binding` passes; if `gate-a-binding-records.json` changed in git, `.github/workflows/web-platform-release.yml` performs the image build and rollout.
   - Store private operational identifiers (`account_id`, `installation_id`) strictly in private ops evidence, never in public issues, PRs, or committed files.
4. **Guided Branch-Protection & Environment Walkthrough (CLO Condition C3 / `ADR-030` Approach A):**
   - Walk the founder through enabling branch protection / repository ruleset on `main` requiring founder PR approval before merge and requiring manual approval on the partner's production GitHub Environment (`production`) holding deployment secrets.
   - Verify Soleur holds zero GitHub org/repo admin rights and cannot modify rulesets, secrets, or Environment reviewers.
5. **Verify 100% Direct Founder-Owned 3P Infrastructure:**
   - Confirm cloud hosting, database, DNS/CDN, payment processor, transactional email, analytics, and uptime monitoring accounts are billed directly to the partner's own entity. Zero pass-through billing or Soleur-owned monitoring slots (`10/10` Better Stack cap preserved).
6. **Deliver Readiness Assessment Report:**
   - Run the read-only repository, CI, test, security, and deployment readiness audit and deliver the written Production Readiness Checklist before starting feature delivery. Once Gate A and onboarding pass, transition the partner's `customer-dpa-register.md` row from `dpa-signed` to `active`.

---

## 3. Mon–Fri CET Business-Hours Support & Escalation Boundaries

Consistent with Gate A Design Partner Agreement §2.1 ("AS IS" informational engineering aids), §2.3, and Schedule A:

- **Operating window:** **Monday–Friday, 09:00–18:00 CET/CEST (Paris business hours)**, excluding French statutory public holidays.
- **Legal standard (*obligation de moyens*):** Best-efforts engineering access and maintenance only. This is **not** a 24/7 on-call SRE service and carries **no guaranteed uptime SLA, no MTTR commitment, and no service credits**.
- **Single-custodian ownership (Design Partner #1):** Jean is the sole escalation owner during business hours until Paid Partner #2. Messages or alerts arriving outside Mon–Fri 09:00–18:00 CET queue to the next Paris business day at 09:00 CET.
- **Channels:** Designated async workspace / GitHub PR threads for engineering work; `legal@jikigai.com` for formal notices, termination notices, and GDPR requests.

---

## 4. 30-Day Offboarding, GDPR Art. 28(3)(g) Deletion-or-Return & Art. 17 Erasure Proof

Trigger on (a) 30-day written termination notice for convenience (Agreement §9.2), (b) material breach notice uncured after 15 days (§9.3), or (c) immediate partner revocation of the Customer GitHub App. Under **GDPR Art. 28(3)(g)** and **DPA §5.7 / §13.4**, confirm whether Customer elects **return** or **deletion** (deletion is the default; Customer may extend the return window by up to 60 additional days on written request). Every step below is **idempotent** so a mid-offboarding interruption can resume cleanly from the last uncompleted item:

1. **Suspend First, Prune Doppler Binding & Open Lockstep Register/Binding PR (CPO C3, CLO L2, COO O3):**
   - **Suspend first (D3):** Before any partner uninstall, token revocation, or PR merge, suspend the installation via `PUT /app/installations/{id}/suspended` authenticated only with the Customer App JWT. Missing Customer App credentials stop the step; never fall back to the ops App's credentials or tokens. If the partner already uninstalled the App before notifying Soleur, treat `404`/`401` installation probes as confirmed revocation, record that suspension was impossible, and continue without attempting credential fallback.
   - **Prune Doppler `CUSTOMER_GITHUB_APP_BINDINGS` before redeploy / release rollout:** Remove the partner's `<RECORD_ID>` key from `CUSTOMER_GITHUB_APP_BINDINGS` in Doppler `soleur/prd` (`jq -c` compact single-line JSON for remaining partners; when pruning the last partner `1 -> 0`, set `{}` or delete `CUSTOMER_GITHUB_APP_BINDINGS` so runtime emits zero `uncommitted_doppler_keys` drift alerts). Note under GDPR Art. 17 / Art. 28(3)(g) (`gdpr-gate` `DL-01`): deleting or overwriting a secret in Doppler removes the active secret value but does not by itself guarantee immediate destruction of vendor secret version history — verify Doppler secret-version-history retention/purge behavior and never overclaim instant vendor-history erasure in DPA §13.4 confirmations.
   - **Lockstep PR (`customer-dpa-register.md` + `gate-a-binding-records.json`):** In the **same** PR, transition the partner's row in `knowledge-base/legal/customer-dpa-register.md` to `Status` = `terminated-deletion-pending` (recording termination date, return/deletion election, and 30-day deadline in `Notes`) AND remove the partner's `<RECORD_ID>` from `apps/web-platform/server/github/gate-a-binding-records.json` (required by `scripts/customer-dpa-register-guard.sh assert-parity` — leaving `<RECORD_ID>` in `gate-a-binding-records.json` after moving the row to `terminated-deletion-pending` fails CI). Merging this PR triggers `.github/workflows/web-platform-release.yml` to roll out the updated binding list and pruned container env.
2. **Verify Refusal & Confirm GitHub App Access Removal (Premature-Revocation Tolerant):**
   - **Drop every process cache:** Wait for the lockstep PR's `.github/workflows/web-platform-release.yml` deploy to complete across both web hosts (or, if immediate cache drop is needed before the PR merges after suspension, complete the standard same-version fleet redeploy through `.github/actions/dispatch-web-redeploy/track.sh` with the full peer set on the operator's per-command go). Binding refusal takes effect within **10 minutes per process** (the bound-cache TTL, **not** the ≤60-second unbound-cache TTL) or at this deploy/redeploy, whichever comes first, through both the `suspended_at` → `unbound` rule and the pruned Gate-A binding set. There is no cross-App credential fallback.
   - **Verify read-only:** Run `bash scripts/bootstrap-customer-github-app.sh --stage resolve-binding <installation_id>`; record only non-identifying suspension state in committed evidence and keep `account.id` and other installation identifiers in private ops evidence, never in public text. When GitHub returns the installation, require `suspended_at` to be non-null. Corroborate with the typed session and KB-sync refusal (`installation_not_bound`, naming Settings → Disconnect → Connect). A non-2xx resolve response alone does not prove `suspended_at`; use the session/KB refusal plus Sentry or Better Stack evidence rather than trying another App's credentials. The premature-uninstall tolerance above still applies.
   - **Complete the deploy/redeploy health check before reaping:** Require the release workflow or redeploy tracker to exit `0`, `GET https://app.soleur.ai/health` to succeed, and Better Stack health to be green for both web hosts. Only after all three pass may step 3 reap the workspace clone, because the deploy/redeploy has dropped every per-process binding cache and warm query. Every primary diagnostic here is a GitHub API, product, Sentry, Better Stack, or CI read — never SSH or an interactive in-host shell.
   - **Uninstall only after suspension:** If the App is still installed, have the partner uninstall the Customer GitHub App from their GitHub organization/repository now. Do not revoke any token before the suspension above.
   - **Mandatory `bypass_actors` UI sweep:** Because GitHub does **not** auto-prune uninstalled Apps from repository rulesets (`2026-03-19-github-ruleset-stale-bypass-actors.md`), walk the founder through GitHub Settings → Rules → Rulesets to remove any lingering Customer App `bypass_actors` entry and record the UI timestamp attestation.
3. **Return or Erase Soleur-Side Workspace Data & Audit PII (Art. 28(3)(g) / DPA §13.4, Strict FK Ordering):**
   - Revoke any active scoped installation tokens and workspace sessions.
   - If Customer elected return within the DPA §13.4 window, deliver the export before executing erasure.
   - Invoke the full `deleteAccount(userId)` cascade in `apps/web-platform/server/account-delete.ts` (via `/dashboard/settings/privacy` or service-role invocation), which in strict FK order records fail-closed cross-host workspace tree erasure (`workspace_tree_erasure_requests`, `ADR-338`), purges Storage buckets (`chat-attachments`, `dsar-exports`) and `git-data` bare repos (`removeGitDataRepo`), runs the `anonymise_*` WORM RPC chain (`anonymise_dsar_export_audit_pii`, `anonymise_tc_acceptances`, `anonymise_workspace_*`, `anonymise_byok_*`, `anonymise_approval_request`, etc.), invokes `ADR-344` EC-4 Factory Orchestrator erasure (`eraseFactoryTenant` / `factory_erase_tenant_state`, disabled no-op while `PA-42` remains NOT LIVE), and only then deletes `auth.users` via `auth.admin.deleteUser()`. Verify `gitDataErasurePending !== true` before sending written confirmation. (`anonymise_tenant_deploy_audit` is N/A unless `#3723` deploy-substrate rows exist; EU/Member State statutory retention carve-outs remain intact per DPA §13.4, e.g., 10-year billing/tax records under French *Code de commerce* Art. L123-22; anonymized WORM accountability rows carry zero surviving personal data.)
   - **DPA §13.5 12-month survival window:** DPA §5.7 (deletion-or-return) and §10 (audit cooperation) survive termination for **12 months** to allow Customer to verify deletion and complete a final audit (§5.2 confidentiality, §8 breach notification for pre-termination data, §12 liability, and §13.5 survive indefinitely). Retain offboarding completion evidence in `customer-dpa-register.md` `Notes` to answer any §10 verification request during that 12-month window.
4. **Close Register & Send Written Confirmation:**
   - Update the partner's row in `knowledge-base/legal/customer-dpa-register.md` (`Status`: `terminated-deletion-pending` → `terminated-deleted`), recording completion date, UI `bypass_actors` attestation timestamp, evidence references, and the 12-month DPA §13.5 audit-verification survival end date in `Notes` (append-only — never delete rows or commit personal names).
   - Send written deletion/return confirmation to the partner's notice email within **30 days** of termination (DPA §13.4).

---

## 5. Beta Tester Application Triage SOP (Closes `#14006`)

Owns the `"We reply within 2 business days (Mon–Fri, CET)"` commitment on `soleur.ai/apply/received/` and the GDPR `PA-41` / Privacy Policy §4.18 duties for `public.beta_applications`:

- **Named owner:** **Jean** is the sole triage owner until Paid Partner #2 (single-custodian posture; backup owner deferred to Paid Partner #2).
- **Alert channel (zero-PII):** `apps/web-platform/server/ops-notice.ts` (`sendBetaApplicationOpsNotice`) sends a fixed-text, zero-PII Resend email (`ops@soleur.ai` → `ops@jikigai.com`) on each accepted application, matching Privacy Policy §4.18 and `PA-41`. Never mirror applicant PII into Discord, git commits, or GitHub issues.
- **Daily triage cadence:** Check `ops@jikigai.com` and Supabase Studio (`public.beta_applications`, deny-all RLS) every business day at **09:30 CET**; evaluate against `knowledge-base/sales/segment-b-qualification-scorecard.md`; reply within **2 business days (Mon–Fri, CET)**.
- **Planned leave / French holidays:** Before any planned vacation or multi-day absence, enable an out-of-office auto-responder on `hello@soleur.ai` stating the return date (note: `/api/apply` sends no auto-email to applicants, so `hello@soleur.ai` OOO only catches follow-up emails; for multi-day leave, post a temporary return-date notice on `soleur.ai/apply/received/` if needed).
- **Retention & quarterly purge (Privacy Policy §4.18 / Art. 5(1)(e)):** Delete rejected or inactive rows from `public.beta_applications` within **12 months** of `created_at` (or upon onboarding as a Design Partner). Run a manual Supabase Studio purge **at least quarterly** (first Monday of Jan/Apr/Jul/Oct), and automate via scheduled cron before the earliest row reaches 12 months or once volume exceeds **50 applications/month**.
- **Art. 17 DSAR deletion (1-month statutory clock, Art. 12(3)):** Route applicant rights requests (Articles 15–21) and Art. 7(3) consent withdrawals via `legal@jikigai.com`. On erasure, delete **every** `public.beta_applications` row matching the applicant's lower-cased email address **and** remove any opted-in Buttondown subscriber record (active `/api/apply` tags: `beta-applicant`, `regulated-waitlist`; plus `beta-updates` / `newsletter` if subscribed — retired `pricing-waitlist` and `homepage-waitlist` tags were permanently purged 2026-12-14 per Privacy Policy §4.6/§7) within 1 month (note: regulated-data "Yes" applicants have zero `public.beta_applications` rows and may still hold a `regulated-waitlist` Buttondown opt-in).

---

## 6. Paid Partner #2 Trigger Checklist (Deferred 4-Seat Ops/JIT Upgrades)

Under the single-custodian posture for Design Partner #1, added vendor-seat burn stays at **`$0`** (and `#12827`'s Better Stack 2→1 Responder reduction remains unblocked). **Before** onboarding Paid Partner #2 or granting any second human access to production secrets, `public.beta_applications` PII, or partner repositories, complete all five gates:

1. **Signed Confidentiality & IP Agreements (GDPR Art. 28(3)(b) / DPA §5.2):** Written confidentiality and IP assignment agreements on file for every team member granted prod, PII, or customer-repo access.
2. **Named Primary + Backup CET Rotation:** Assign a named Backup engineer for Mon–Fri 09:00–18:00 CET escalations and `#14006` `/apply` triage.
3. **GitHub Team Seats (1 → 4):** Provision individual named GitHub Team seats (`+$12/mo`) for logged repository access and Tier-B environment review approvals.
4. **Doppler Team Audit Logs:** Upgrade Doppler to a tier supporting per-seat RBAC and audit logs before issuing any non-Jean production or `soleur-github-app` access; eliminate any shared `ops@` login across Supabase, Sentry, Better Stack, and Doppler.
5. **Better Stack Backup Responder Seat:** Provision/retain a 2nd Responder license so escalation policies page Primary → Backup during Mon–Fri CET hours.
