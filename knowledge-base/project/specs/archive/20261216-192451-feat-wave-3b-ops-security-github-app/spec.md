---
feature: wave-3b-ops-security-github-app
date: 2026-12-16
lane: cross-domain
brand_survival_threshold: single-user incident
issues: [13980, 14006]
brainstorm: knowledge-base/project/brainstorms/2026-12-16-wave-3b-ops-security-github-app-brainstorm.md
pr: 14274
status: draft
---

# Feature: Wave 3B — Pre-Partner-#1 Ops & Security (Least-Privilege Customer GitHub App, Segment B Takeover & Offboarding Runbook, and `#14006` Triage SOP)

## Problem Statement

Soleur has merged Segment B Waves 1, 2a, 2b, 3A-1 (`#14226`), and 3A-2 (`#14267`), leaving three operational and security blockers before Design Partner #1 can be safely onboarded:

1. **Over-privileged shared GitHub App:** The live `soleur-ai` GitHub App (`apps/web-platform/infra/github-app-manifest.json`) is used for both Soleur's internal ops crons and customer repository flows, and holds `administration: write`, `secrets: write`, and `pages: write`. Installing it on a Design Partner's repository lets compromised credentials bypass the GitHub Environment protections required by `ADR-030` Approach A and CLO condition C3 (`single-user incident` threshold).
2. **Missing Segment B operational runbook:** Existing `tenant-offboarding.md` assumes `#3723` Soleur-provisioned 3P accounts and `tenant-dpa-register.md`, whereas Segment B partners hold 100% direct founder-owned 3P infrastructure, execute Gate A bilateral agreements recorded in `customer-dpa-register.md` / `article-30-2-register.md` `P-4`, and operate under Mon–Fri 09:00–18:00 CET *obligation de moyens* boundaries.
3. **Unresolved `#14006` triage ownership:** Issue `#14006` requires a named owner and SOP for reviewing `public.beta_applications` rows and fulfilling the `/apply/received/` 2-business-day CET reply promise before Design Partner #1.

## Goals

- Deliver Wave 3B via **Approach A (Sequenced 2-PR Split)**:
  - **PR 1 (Wave 3B-1):** Dual-App ADR, least-privilege customer GitHub App manifest + parity tests, Terraform `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` + Tier-B `soleur-github-app/prd` overlay (`ci-deploy.sh` / Guard 6), staged manifest-conversion `bootstrap.sh`, dual-App `cron-github-app-drift-guard.ts`, and net-new Segment B Takeover & Offboarding Runbook (closing `#14006` with Jean as sole custodian until Paid Partner #2 and documenting the Paid Partner #2 4-seat/JIT upgrade trigger).
  - **PR 2 (Wave 3B-2, after operator runs PR 1's 1-click App creation + bootstrap):** Fail-closed `appKind: "ops" | "customer"` runtime split in `server/github-app.ts` + customer callers, dedicated `/api/webhooks/github-customer` ingress, and `soleur:gdpr-gate` sign-off.
- Keep Design Partner #1 vendor-seat burn at **`$0` delta** (deferring 4-seat ops/JIT upgrades and Art. 28(3)(b) confidentiality-roster onboarding to Paid Partner #2).
- Preserve all existing security/detection invariants (`github-app-manifest-parity.test.ts`, `test-infra-privileged-tier-census.sh` Guards 4 & 6, `cron-github-app-drift-guard.ts` offline-expected invariant, `ops-notice.ts` zero-PII Resend boundary, `lint-infra-no-human-steps.py`).

## Non-Goals

- **No 3rd read-only GitHub App:** Readiness Assessment runs immediately post-Gate-A using the single least-privilege Customer GitHub App.
- **No 4-seat ops/JIT provisioning or paid seat upgrades now:** GitHub Team 1→4, Doppler Team audit logs, 2nd Better Stack Responder (`#12827` 2→1 cut stays unblocked), and signed confidentiality/IP roster are deferred to Paid Partner #2 and documented as a trigger checklist in the runbook.
- **No UI surfaces:** Zero new/edited web UI pages, modals, banners, or email templates (Wave 4 Figma V1 owns self-serve onboarding/offboarding UX).
- **No Wave 3C runtime P0s:** MFA AAL2, real-time credit/cap ledger + kill switch, pre-LLM redaction, off-hot-path WORM audit log, and `approval-queue` promotion remain in Wave 3C.
- **No activation of `P-4` or Row 1 in `customer-dpa-register.md`:** `P-4` stays `RESERVED` until Anthropic Commercial+ZDR (2026-12-28 gate) and Design Partner #1 DPA counter-signature complete.

## Functional Requirements

### FR1: Least-Privilege Customer GitHub App Manifest & Parity Guard (PR 1)
- Commit `apps/web-platform/infra/github-app-customer-manifest.json` (`public: true` so external Design Partner orgs can install it — not Marketplace-listed; templated `${app_domain}`, webhook pointing to `https://${app_domain}/api/webhooks/github-customer`) granting only `contents: write`, `pull_requests: write`, `issues: write`, `checks: write`, `actions: write` (workflow dispatch), `administration: read`, and `metadata: read`.
- Add parity tests pinning exact allowed keys/values and explicitly asserting absence/non-write for `administration: write`, `secrets: write`, `workflows: write`, `pages: write`, and `organization_projects: write`, while preserving existing `soleur-ai` ops manifest tests untouched.

### FR2: Tier-B Key Isolation, Terraform Webhook Secret & Staged Bootstrap (PR 1)
- Terraform-manage **only** `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` (`random_id`) in `apps/web-platform/infra/github-app.tf` (zero PEM or App ID in Terraform state or `soleur/prd`).
- Isolate `CUSTOMER_GITHUB_APP_PRIVATE_KEY` (and `CUSTOMER_GITHUB_APP_ID`) inside the existing Tier-B Doppler project `soleur-github-app/prd` (`ADR-241` D10), extending `ci-deploy.sh` overlay and `tests/scripts/test-infra-privileged-tier-census.sh` Guard 6 (`G6*`/`G7k`) to assert isolation.
- Provide a staged `bootstrap.sh` (using `soleur:operator-bootstrap` conventions, zero online Doppler write callback in the web app) that opens/guides the 1-click manifest creation and exchanges GitHub's `?code` via `POST /app-manifests/<code>/conversions`, writing the returned PEM to a `0600` tmpfs file with zero stdout leakage and guiding Doppler `soleur-github-app/prd` ingestion.

### FR3: Dual-App Drift Guard & Architectural Decision Record (PR 1)
- Extend `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` to audit both `ops` (`soleur-ai`) and `customer` (`CUSTOMER_GITHUB_APP_*`) against their respective committed manifests with distinct GitHub issue title prefixes (preventing dedup/auto-close collision), skipping the `customer` pass cleanly with a structured diagnostic only while `CUSTOMER_GITHUB_APP_ID` is not yet provisioned (prior to PR 2).
- Author an ADR (`Dual GitHub App separation for ops vs least-privilege customer repos`) documenting the two-App boundary, Tier-B secret isolation, and webhook split.

### FR4: Segment B Takeover & Offboarding Runbook + `#14006` Triage SOP (PR 1)
- Create `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` (and add a clear scope cross-link in `tenant-offboarding.md`) covering:
  1. **Gate A Pre-Takeover Verification:** B2B company registration number verified, Anthropic Commercial Terms + ZDR verified, bilateral Design Partner Agreement + Customer DPA counter-signed, Row 1 appended to `customer-dpa-register.md`, and `P-4` activated in `article-30-2-register.md`.
  2. **Post-Gate-A Readiness Assessment & Scoped Onboarding:** Single least-privilege Customer GitHub App installed on designated partner repo(s) only, guided C3 branch-protection & GitHub Environments walkthrough (`ADR-030` Approach A), confirmation of 100% direct founder-owned 3P accounts.
  3. **Mon–Fri 09:00–18:00 CET/CEST Support Boundaries:** Explicit French *obligation de moyens* phrasing matching Gate A §2.1/§2.3 (excl. French public holidays; no 24/7 SRE; no uptime/MTTR guarantees or SLA credits); Jean as sole escalation owner until Paid Partner #2.
  4. **30-Day Offboarding & Art. 17 Deletion Proof:** Customer App uninstall + UI ruleset `bypass_actors` sweep attestation, `anonymise_tenant_deploy_audit` + `ADR-338` `workspace_tree_erasure_requests` + `ADR-344` EC-4 Worker privacy erase before `auth.admin.deleteUser()`, token revocation, 12-month §13.5 audit-record survival, and `customer-dpa-register.md` status flip (`terminated-deletion-pending` → `terminated-deleted`).
  5. **Beta Tester Application Triage SOP (Closes `#14006`):** Jean designated as sole triage owner until Paid Partner #2; daily Mon–Fri 09:30 CET review of `public.beta_applications` in Supabase Studio triggered by the shipped zero-PII Resend email (`ops-notice.ts`, `ops@soleur.ai` → `ops@jikigai.com`, matching Privacy Policy §4.18 & PA-41); 2-business-day CET reply commitment; ≤12-month / post-onboarding deletion; DSAR routing to `legal@jikigai.com`; zero PII in git/Discord.
  6. **Paid Partner #2 Trigger Checklist (Deferred 4-Seat Ops/JIT):** Explicit trigger gate before adding any 2nd human custodian — signed GDPR Art. 28(3)(b) / DPA §5.2 confidentiality & IP agreements, GitHub Team 1→4 seats, Doppler Team audit logs, backup Better Stack Responder seat, and elimination of any shared `ops@` login.

### FR5: Fail-Closed Dual-App Runtime Split & Customer Webhook (PR 2)
- Refactor `apps/web-platform/server/github-app.ts` to require an explicit `appKind: "ops" | "customer"` parameter folded into `tokenCache` and `cachedSlug`, reading `CUSTOMER_GITHUB_APP_*` fail-closed with **zero** fallback to `GITHUB_APP_*`.
- Bind `apps/web-platform/server/github/app-client.ts` and all verified customer callers (`app/api/repo/*`, `cc-dispatcher.ts`, `cc-effective-installation.ts`, `egress-chain.ts`, `git-auth.ts`, `github-api.ts`, `github-tools.ts`, `workspace.ts`, `reachable-installations.ts`, `cron-workspace-sync-health.ts`) to `appKind: "customer"`, keeping all internal ops crons (`probe-octokit.ts`, `cron-bug-fixer.ts`, `cron-community-monitor.ts`, `cron-content-generator.ts`, `cron-kb-template-health.ts`, `cron-oauth-probe.ts`, `cron-stale-deferred-scope-outs.ts`, `_cron-shared.ts`, `watchdog-dispatch-clock.ts`) on `appKind: "ops"`.
- Add `apps/web-platform/app/api/webhooks/github-customer/route.ts` reusing the shared HMAC `timingSafeEqual` (1 MiB cap) and `ADR-036` drop-before-dedup helpers against `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` (never trial-HMACing both secrets on `/api/webhooks/github`).
- Remove `"customer_github_webhook_secret"` from `KR_OUT_OF_SCOPE_RANDOM_IDS` in `plugins/soleur/test/terraform-target-parity.test.ts` and enroll `random_id.customer_github_webhook_secret` in `scripts/key-rotate.sh` and `.github/workflows/key-rotate.yml`.

## Technical Requirements

### TR1: Security & Detection Invariants
- Preserve `apps/web-platform/test/github-app-manifest-parity.test.ts` and `tests/scripts/test-infra-privileged-tier-census.sh` (Guards 4 & 6) with zero weakening.
- Maintain `assertNoLeak`/`redactedError` tripwires in `cron-github-app-drift-guard.ts` and `audit_github_token_use` logging on `createGitHubAppClient`.
- Zero online Doppler write callbacks for GitHub App credentials (`#4115` detection-invariant rule).
- All new/updated runbooks must pass `scripts/lint-infra-no-human-steps.py` (`hr-no-ssh-fallback-in-runbooks`; no SSH primary paths or human-run infra imperatives).

### TR2: Compliance & Privacy Gates
- Invoke `soleur:gdpr-gate` at plan Phase 2.7 and work Phase 2 exit for PR 2 (`hr-gdpr-gate-on-regulated-data-surfaces` — touches auth/webhook/repo API routes).
- Keep `knowledge-base/legal/article-30-2-register.md` `P-4` in `RESERVED` state and `customer-dpa-register.md` at `0` signed rows until Design Partner #1 executes Gate A after Anthropic ZDR verification.
- Keep `TC_VERSION` (`2.6.2`) unchanged — no public T&C or Privacy Policy edit is required because GitHub Inc is already disclosed in `docs/legal/sub-processors.md` and `#14006` retains the existing Resend notice channel (`PA-41` / Privacy Policy §4.18).

### TR3: Observability (Carry-Forward to Plan)
- PR 1 & PR 2 plans must declare a full 5-field `## Observability` block (`hr-observability-as-plan-quality-gate` & `hr-observability-layer-citation`) covering dual-App drift-guard Sentry check-ins, fail-closed missing-customer-credential Sentry errors (`reportSilentFallback`), and `/api/webhooks/github-customer` invalid-signature/dedup metrics with no-SSH discoverability probes.
