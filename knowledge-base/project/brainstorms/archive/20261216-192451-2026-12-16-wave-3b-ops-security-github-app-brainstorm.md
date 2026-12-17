---
date: 2026-12-16
topic: wave-3b-ops-security-github-app
lane: cross-domain
brand_survival_threshold: single-user incident
issues: [13980, 14006]
pr: 14274
branch: feat-wave-3b-ops-security-github-app
status: complete
---

# Brainstorm: Wave 3B — Pre-Partner-#1 Ops & Security (Least-Privilege Customer GitHub App, Segment B Takeover & Offboarding Runbook, and `#14006` Triage SOP)

## What We're Building

Wave 3B clears the remaining operational and security pre-Design-Partner-#1 gates under Segment B epic `#13980` (following Wave 3A-1 `#14226` and Wave 3A-2 `#14267`) and closes `#14006`:

1. **Separate Least-Privilege Customer-Facing GitHub App (`CUSTOMER_GITHUB_APP_*`):** Isolate customer repository operations from Soleur's privileged internal ops App (`soleur-ai`, which holds `administration`, `secrets`, `pages`, and `organization_projects` write). Customer App permissions are strictly scoped (`contents`, `pull_requests`, `issues`, `checks`, and `actions` write for workflow dispatch only; `administration` and `metadata` read) and explicitly forbid `administration:write`, `secrets:write`, `workflows:write`, `pages:write`, and `organization_projects:write` so Soleur cannot weaken GitHub Environment protections (`ADR-030` Approach A / CLO condition C3).
2. **Dual-App Isolation, Tier-B Key Custody & Drift Parity:** Store `CUSTOMER_GITHUB_APP_PRIVATE_KEY` in the existing isolated Tier-B Doppler project `soleur-github-app/prd` (`ADR-241` D10, Guard 6) rather than `soleur/prd` or Terraform state; Terraform manages only `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`. Provision via a committed customer manifest + staged `bootstrap.sh` exchanging `?code` through `POST /app-manifests/<code>/conversions` (`0600` tmpfs, zero stdout, zero online Doppler write callback). Split `server/github-app.ts` with explicit `appKind: "ops" | "customer"` cache keys and fail-closed env reads (zero fallback to `ops`), route customer webhooks to dedicated `/api/webhooks/github-customer`, and extend `cron-github-app-drift-guard.ts` to audit both Apps with distinct issue prefixes.
3. **Segment B Takeover & Offboarding Runbook + Mon–Fri CET Support Boundaries + `#14006` Triage SOP:** Author a net-new Segment B runbook (cross-linked from `tenant-offboarding.md`, never conflated with `#3723` deploy-substrate `tenant-dpa-register.md`) covering Gate A pre-checks, post-Gate-A Readiness Assessment & scoped customer App onboarding, guided C3 branch-protection walkthrough, Mon–Fri 09:00–18:00 CET/CEST (excl. French holidays) *obligation de moyens* escalation boundaries, 30-day Art. 17 offboarding & deletion proof (`customer-dpa-register.md` + `P-4`, customer App uninstall + UI ruleset `bypass_actors` sweep, `anonymise_*` + `ADR-338`/`ADR-344` EC-4 erasure, 12-month §13.5 audit survival), Jean's sole-custodian SOP closing `#14006` (zero-PII Resend alerts to `ops@jikigai.com` per Privacy Policy §4.18 / PA-41; 2-business-day CET reply promise), and a Paid Partner #2 trigger checklist for 4-seat ops/JIT upgrades and GDPR Art. 28(3)(b) confidentiality agreements.

## User-Brand Impact

- **Artifact:** Customer-facing GitHub App (`CUSTOMER_GITHUB_APP_*`), customer webhook ingress (`/api/webhooks/github-customer`), Segment B Takeover & Offboarding Runbook, and Beta Tester application triage SOP (`#14006`).
- **Vector:** Installing Soleur's privileged ops App (`soleur-ai`) on a Design Partner's repository lets compromised credentials rewrite Environment protections/secrets (violating `ADR-030` Approach A and CLO condition C3); leaking `CUSTOMER_GITHUB_APP_PRIVATE_KEY` into branch-reachable Terraform state exposes all connected partner repos; missing offboarding erasure or stale `bypass_actors` breaches Gate A DPA §13.4 (30-day Art. 17 deletion); missed `/apply` triage breaches the `/apply/received/` 2-business-day CET commitment.
- **Threshold:** `single-user incident`.

## Why This Approach

**Chosen: Approach A — Sequenced 2-PR Split** (selected by founder over Approach B 3-PR split and Approach C single big-bang PR behind a feature flag):

- **PR 1 (Wave 3B-1 — Runbooks, `#14006` SOP, ADR, Customer Manifest, IaC, Bootstrap & Dual-App Drift Guard):** Ships the Segment B Takeover & Offboarding Runbook (closing `#14006`), the dual-App ADR, `apps/web-platform/infra/github-app-customer-manifest.json` + parity tests, `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` Terraform + Guard-6/Tier-B overlay (`ci-deploy.sh`), staged manifest-conversion `bootstrap.sh`, and dual-App `cron-github-app-drift-guard.ts`. Between PR 1 and PR 2, the operator completes the single 1-click GitHub App creation + staged bootstrap so `CUSTOMER_GITHUB_APP_ID` and `CUSTOMER_GITHUB_APP_PRIVATE_KEY` live in `soleur-github-app/prd`.
- **PR 2 (Wave 3B-2 — Fail-Closed Dual-App Runtime Split & Customer Webhook):** Refactors `server/github-app.ts` to require explicit `appKind: "ops" | "customer"` with keyed caches and zero fallback to `ops`, binds `app-client.ts` and all customer callers to `customer`, adds `/api/webhooks/github-customer` reusing HMAC + `ADR-036` drop-before-dedup helpers, and passes `soleur:gdpr-gate`.

**Why Approach A wins:** It respects the hard physical gate (creating the GitHub App once between PR 1 and PR 2), closes `#14006` and delivers the runbook + bootstrap immediately, avoids the extra review/deploy cycle of Approach B, and avoids Approach C's feature-flag fallback to the privileged `soleur-ai` ops App.

## Key Decisions

| Topic | Decision | Rationale |
|---|---|---|
| **Approach** | Sequenced 2-PR split (PR 1: Runbook/`#14006`/ADR/Manifest/IaC/Bootstrap/Drift-Guard; PR 2: fail-closed runtime split + `/api/webhooks/github-customer`) | Matches physical App-creation gate; zero fallback to privileged `soleur-ai` App; zero flag debt. |
| **Customer App permissions** | `contents`, `pull_requests`, `issues`, `checks`, `actions` write (dispatch only); `administration` and `metadata` read; parity test forbids `administration:write`, `secrets:write`, `workflows:write`, `pages:write`, `organization_projects:write` | Enforces 2026-12-11 CTO ruling, `ADR-030` Approach A Environment protections, and CLO condition C3. |
| **Readiness Assessment repo access** | Single least-privilege Customer GitHub App installed only **after** Gate A (bilateral Agreement + DPA + Anthropic Commercial/ZDR verified); Readiness Assessment runs immediately post-Gate-A | Avoids maintaining a 3rd GitHub App and guarantees clean GDPR Art. 28 + Anthropic ZDR coverage before any customer code egresses. |
| **Key custody & provisioning** | `CUSTOMER_GITHUB_APP_PRIVATE_KEY` in `soleur-github-app/prd` (`ADR-241` D10, Guard 6); TF manages only `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`; provisioned via staged `bootstrap.sh` (`POST /app-manifests/<code>/conversions`, `0600` tmpfs, zero stdout, zero online Doppler write callback) | Preserves Tier-B secret isolation (`test-infra-privileged-tier-census.sh` Guard 6), avoids `/internal/github-app-init` `?code` discard trap (`#10058`), and preserves `#4115` drift-guard invariant. |
| **Runtime & webhook isolation** | Explicit `appKind: "ops" \| "customer"` in `server/github-app.ts` folded into `tokenCache`/`cachedSlug` with fail-closed env reads (no `ops` fallback); dedicated `/api/webhooks/github-customer` reusing `ADR-036` drop-before-dedup | Prevents cross-App token/cache confusion and avoids trial-HMAC across both secrets. |
| **`#14006` & CET escalation owner** | Jean as sole owner for both `/apply` triage (`public.beta_applications`, 2-business-day Mon–Fri CET reply) and Mon–Fri 09:00–18:00 CET partner escalations until Paid Partner #2; alerts stay on shipped zero-PII Resend email (`ops@soleur.ai` → `ops@jikigai.com`) | Closes `#14006`; aligns with `ops-notice.ts`, Privacy Policy §4.18, and PA-41 without legal-doc drift (correcting `#14006`'s stale "Discord notice" prose). |
| **4-seat ops/JIT & vendor seats** | Defer 4-seat ops/JIT upgrades (GitHub Team 1→4, Doppler Team audit logs, Better Stack 2nd responder, Art. 28(3)(b) confidentiality-agreement roster) to **Paid Partner #2** (`$0` added burn now; `#12827` 2→1 Better Stack cut stays unblocked); document as a Paid Partner #2 trigger checklist in the runbook | YAGNI at 0 customers under Jean's single-custodian posture; preserves Art. 28(3)(b) gate before any 2nd human touches customer repos or PII. |
| **Runbook & register separation** | Net-new `segment-b-takeover-offboarding.md` cross-linked from `tenant-offboarding.md`; targets `customer-dpa-register.md` + `article-30-2-register.md` `P-4` (keeps `P-4` RESERVED until Partner #1 signs) | Eliminates `#3723` deploy-substrate conflation (Segment B has 100% direct founder-owned 3P infra); zero SSH primary steps (`hr-no-ssh-fallback-in-runbooks`). |
| **Visual design (Phase 3.55)** | No UI surface touched (pure infra, backend auth/webhook, runbook, ADR) | Phase 3.55 genuinely does not fire (`ui-surface-terms.md`). |
| **Productize Candidate (Phase 2.5)** | `soleur:design-partner-intake` (already tracked at open issue `#13983`) | Recurring partner eligibility screening and white-glove review packet automation; existing issue avoids duplicate backlog. |

## Open Questions

- **Anthropic Commercial Terms + ZDR verification (external pre-Partner-#1 gate):** Formal letter sent `2026-12-14` (`2026-12-28` 14-day gate; Console check auth-gated). External Customer GitHub App installs remain gated on ZDR confirmation + Partner #1 DPA counter-signature.
- **Customer GitHub App public display name / slug:** Default `Soleur Customer` / `soleur-customer` (non-blocking; operator confirms during PR 1's 1-click manifest creation).
- **Paid Partner #2 4-seat/JIT upgrade trigger (parked by founder decision):** Re-open when Paid Partner #2 is signed or a 2nd team member requires prod/PII/repo access — triggers GitHub Team 1→4, Doppler Team audit logs, backup Responder seat, and GDPR Art. 28(3)(b) signed confidentiality/IP agreements on file.
- **Wave 3C runtime P0s `(out of scope)`:** MFA AAL2, real-time credit/cap ledger + kill switch, pre-LLM redaction, off-hot-path WORM audit log, `approval-queue` promotion (`ADR-309`/`325`).
- **Wave 4 Figma V1 UI `(out of scope)`:** Self-serve onboarding/offboarding screens, in-app SLA indicators, automated intake CRM.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Product
**Summary:** High-risk control-promise gap today because internal `soleur-ai` holds `administration`/`secrets` write (violating CLO C3 and `ADR-030` Approach A) and `tenant-offboarding.md` assumes Soleur-owned 3P infra rather than Segment B's founder-owned accounts. Keeping Wave 3B procedural/white-glove (single post-Gate-A customer App, guided C3 branch-protection walkthrough, explicit CET boundaries, `#14006` SOP) closes all Partner #1 trust gaps while deferring self-serve UI to Figma V1 (Wave 4).

### Legal
**Summary:** Dedicated least-privilege customer App satisfies GDPR Art. 32 tenant isolation and Gate A Schedule A without adding a new sub-processor (GitHub Inc already disclosed). Offboarding runbook must target `customer-dpa-register.md` (not `#3723` `tenant-dpa-register.md`), keep `P-4` RESERVED until Partner #1 DPA + Anthropic ZDR close, enforce French *obligation de moyens* phrasing (no uptime/MTTR guarantees), capture 30-day Art. 17 erasure + `bypass_actors` proof with 12-month §13.5 audit survival, and keep `#14006` alerts on zero-PII Resend (`PA-41` / Privacy Policy §4.18). `soleur:gdpr-gate` is mandatory at plan Phase 2.7 and work Phase 2 exit for PR 2 (regulated-data auth/webhook paths).

### Engineering
**Summary:** Store `CUSTOMER_GITHUB_APP_PRIVATE_KEY` in `soleur-github-app/prd` (`ADR-241` D10, Guard 6) and TF-manage only `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`; provision via staged `bootstrap.sh` exchanging `?code` via `POST /app-manifests/<code>/conversions` (since `/internal/github-app-init` discards `?code` per `#10058`). Refactor `server/github-app.ts` to require explicit `appKind: "ops" | "customer"` with keyed caches and fail-closed env reads (zero `ops` fallback), add `/api/webhooks/github-customer`, extend `cron-github-app-drift-guard.ts` across both Apps with distinct prefixes, and commit a dual-App ADR.

### Operations
**Summary:** Verified live burn (`knowledge-base/operations/expenses.md`: `$380.74/mo` COGS + `>=$939.85/mo` R&D) and team roster (only Jean named in KB). Under Jean's single-custodian posture for Design Partner #1, zero new vendor seats are needed (`$0` delta; `#12827` 2→1 Better Stack cut stays unblocked); document the 4-seat ops/JIT upgrade + confidentiality-agreement gate as a Paid Partner #2 trigger in the net-new Segment B Takeover & Offboarding Runbook alongside Jean's `#14006` 2-business-day CET triage SOP.

## Capability Gaps

- **No customer-facing least-privilege GitHub App manifest or runtime split:** Verified via `git ls-tree` and reading `apps/web-platform/infra/github-app-manifest.json` (single `Soleur AI` manifest with `administration: write`, `secrets: write`, `pages: write`), `apps/web-platform/server/github-app.ts` (singleton `tokenCache` and `cachedSlug`, single `GITHUB_APP_ID`/`GITHUB_APP_PRIVATE_KEY` surface), and `apps/web-platform/app/api/webhooks/github/route.ts` (single `GITHUB_APP_WEBHOOK_SECRET`).
- **Manifest conversion gap in `/internal/github-app-init`:** Verified via `apps/web-platform/app/internal/github-app-init/page.tsx:14-16` (discards `?code` redirect parameter; GitHub requires `POST /app-manifests/<code>/conversions` per `#10058` learning) — addressed via staged `bootstrap.sh`.
- **No Segment B Takeover & Offboarding Runbook or `#14006` triage SOP:** Verified via listing `knowledge-base/engineering/operations/runbooks/` and reading `tenant-offboarding.md` (scoped to `#3723` Soleur-provisioned 3P accounts) and `alpha-tester-onboarding.md` (scoped to self-hosted CLI/BYOK).
- **`#14006` stale alert-channel wording:** Verified via reading `apps/web-platform/server/ops-notice.ts` (`sendBetaApplicationOpsNotice` sends zero-PII Resend email `ops@soleur.ai` → `ops@jikigai.com`, matching Privacy Policy §4.18 & PA-41; `#14006`'s issue body erroneously mentions a "Discord notice").

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
