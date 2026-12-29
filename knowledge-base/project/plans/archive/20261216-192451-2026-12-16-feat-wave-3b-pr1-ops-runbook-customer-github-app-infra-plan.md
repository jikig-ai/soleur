---
title: "feat: Wave 3B PR 1 — Segment B Takeover/Offboarding Runbook (#14006), Dual-App ADR, Least-Privilege Customer GitHub App Manifest, Tier-B Overlay, Staged Bootstrap & Dual-App Drift Guard"
date: 2026-12-16
slug: feat-wave-3b-pr1-ops-runbook-customer-github-app-infra
branch: feat-wave-3b-ops-security-github-app
lane: cross-domain
type: feat
issue: 13980
closes: [14006]
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
spec: knowledge-base/project/specs/feat-wave-3b-ops-security-github-app/spec.md
brainstorm: knowledge-base/project/brainstorms/2026-12-16-wave-3b-ops-security-github-app-brainstorm.md
pr: 14274
---

# Plan: Wave 3B PR 1 — Segment B Takeover & Offboarding Runbook (`#14006`), Dual-App ADR, Customer GitHub App Manifest/IaC/Bootstrap & Dual-App Drift Guard

## Overview

This plan executes **PR 1 (Wave 3B-1)** of Approach A from the [Wave 3B Brainstorm](../../brainstorms/2026-12-16-wave-3b-ops-security-github-app-brainstorm.md) and [Wave 3B Spec](../../specs/feat-wave-3b-ops-security-github-app/spec.md) under Segment B epic `#13980`, and closes `#14006`.

PR 1 delivers everything required **before** the operator's single 1-click GitHub App manifest creation:
1. Net-new **Segment B Takeover & Offboarding Runbook** (`knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md`) cross-linked from `tenant-offboarding.md`, codifying Gate A pre-checks, post-Gate-A Readiness Assessment & scoped customer App onboarding, guided C3 branch-protection walkthrough, Mon–Fri 09:00–18:00 CET *obligation de moyens* support boundaries, 30-day Art. 17 offboarding & deletion proof (`customer-dpa-register.md` + `P-4`), Jean's sole-custodian Beta Application triage SOP (closing `#14006` while preserving zero-PII Resend alerts per Privacy Policy §4.18 / PA-41), and the Paid Partner #2 trigger checklist for deferred 4-seat ops/JIT upgrades (`$0` added seat burn now).
2. Provisional **ADR-350** (`Dual GitHub App separation for internal ops vs least-privilege customer repos`, `status: adopting` until PR 2 completes the runtime split) + C4 `model.c4` edge-description update and `model.likec4.json` regeneration.
3. **Least-privilege Customer GitHub App manifest** (`apps/web-platform/infra/github-app-customer-manifest.json`) + parity tests strictly forbidding `administration:write`, `secrets:write`, `workflows:write`, `pages:write`, and `organization_projects:write`.
4. **Terraform webhook secret & Tier-B key isolation**: `random_id.customer_github_webhook_secret` + `doppler_secret.customer_github_app_webhook_secret` (`ghwh-<hex>`, `visibility = "masked"`) in `apps/web-platform/infra/github-app.tf` (wired into `.github/workflows/apply-web-platform-infra.yml`'s `-target=` allow-list and registered in `scripts/key-rotate.sh` per `terraform-target-parity.test.ts` Guard 5); `ci-deploy.sh` and its byte-pinned mirror `soleur-host-bootstrap.sh` (`# >>> github-app-key-overlay >>>`, `ci-deploy-test-06` Guard 7.6) extended to overlay optional `CUSTOMER_GITHUB_APP_PRIVATE_KEY` from `soleur-github-app/prd` (non-secret `CUSTOMER_GITHUB_APP_ID` lives in `soleur/prd` matching `GITHUB_APP_ID`; zero customer PEM in `soleur/prd` or Terraform state), pinned by `tests/scripts/test-infra-privileged-tier-census.sh` Guard 6 (`APP_PEM_READ` extended).
5. **Staged manifest-conversion bootstrap** (`scripts/bootstrap-customer-github-app.sh`) guiding the 1-click GitHub manifest creation and running an atomic conversion-to-verify flow (`POST /app-manifests/<code>/conversions` into `0600` tmpfs, zero stdout leakage, aligning GitHub's webhook secret via `PATCH /app/hook/config` to Terraform's `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`, uploading `CUSTOMER_GITHUB_APP_PRIVATE_KEY` to `soleur-github-app/prd` and non-secret `CUSTOMER_GITHUB_APP_ID` to `soleur/prd`, verifying `GET /app`, then shredding tmpfs; zero online Doppler write callback in the web app).
6. **Dual-App drift guard**: `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` + `apps/web-platform/server/github/probe-octokit.ts` (`createAppJwtOctokit` parameterized with optional env-var names) extended to audit both `ops` (`soleur-ai`) and `customer` (`apps/web-platform/infra/github-app-customer-manifest.json`, explicitly un-ignored in `.dockerignore` and copied into `Dockerfile` `runner`) inside separate Inngest steps with exact-title dedup/auto-close matching (`item.title === title`, preventing cross-App issue auto-close) and half-provisioned fail-loud checks (skipping `customer` ONLY when *both* `CUSTOMER_GITHUB_APP_ID` and `CUSTOMER_GITHUB_APP_PRIVATE_KEY` are unset).

**Sequencing boundary:** After PR 1 merges and CI's `apply-web-platform-infra.yml` provisions `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` (plus `apply-deploy-pipeline-fix.yml` delivers the updated `ci-deploy.sh` overlay to live hosts), the 1-click GitHub App creation + staged bootstrap populates `CUSTOMER_GITHUB_APP_PRIVATE_KEY` in `soleur-github-app/prd` and `CUSTOMER_GITHUB_APP_ID` in `soleur/prd`. **PR 2 (Wave 3B-2)** then lands the fail-closed `appKind: "ops" | "customer"` runtime split in `server/github-app.ts`, customer callers, and `/api/webhooks/github-customer` with `soleur:gdpr-gate`.

## User-Brand Impact

- **If this lands broken, the user experiences:** Installing the over-privileged `soleur-ai` ops App on Design Partner #1's repo exposes the partner to Environment-protection/secrets bypass (`ADR-030` Approach A / CLO C3 violation); broken `ci-deploy.sh` key overlay degrades live `soleur-ai` auth for all existing workspaces; broken drift-guard silencing masks permission creep; stale offboarding procedures risk breaching Gate A DPA §13.4 (30-day Art. 17 deletion) or missing `/apply/received/` 2-business-day CET replies.
- **If this leaks, the user's data / workflow is exposed via:** Storing `CUSTOMER_GITHUB_APP_PRIVATE_KEY` in `soleur/prd` or Terraform state exposes every connected partner repository to branch-reachable `prd_terraform` keys (`ADR-241` D10); echoing PEM material during manifest conversion leaks raw signing keys to terminal/transcript logs; routing `/apply` PII into git/Discord violates PA-41 and Privacy Policy §4.18.
- **Brand-survival threshold:** `single-user incident`
- **Sign-off & review gates:** `requires_cpo_signoff: true` (CPO assessed and signed off at brainstorm Phase 0.5, carried forward in `## Domain Review`); `soleur:engineering:review:user-impact-reviewer` + `soleur:engineering:review:security-sentinel` mandatory at PR review (`review/SKILL.md`).

## Research Insights

### Premise Validation (Phase 0.6)
- `#13980` (OPEN) and `#14006` (OPEN) verified via `gh issue view`; Wave 3A-1 (`#14226`) and Wave 3A-2 (`#14267`) verified MERGED; `#12827` (OPEN, Better Stack 2→1 Responder cut) remains unblocked under single-custodian posture.
- Collision pre-check (`collision-precheck.sh 13980` and `14006`): `prs=none` (zero conflicting PRs; one unrelated `test-all.sh` process in another scratch worktree).
- Highest ADR ordinal on `origin/main` is `ADR-349` → provisional ordinal **`ADR-350`** (re-verified at ship Phase 5.5).
- Codebase truth reconciliation: `#14006`'s body cites a "Discord notice", whereas shipped `apps/web-platform/server/ops-notice.ts` (`sendBetaApplicationOpsNotice`) emits a zero-PII Resend email (`ops@soleur.ai` → `ops@jikigai.com`) matching Privacy Policy §4.18 & PA-41. The runbook aligns with shipped code and Privacy Policy §4.18.
- C4 count parity (`plugins/soleur/test/c4-count-parity.test.sh`): verified **13/13 PASS** on branch base.

### Property List & Cut List (Phase 0.6b)
**Property List:**
1. Customer repository operations use a dedicated least-privilege GitHub App that can never mutate Environment protections, repo secrets, Pages, or org projects.
2. Customer GitHub App signing material never enters `soleur/prd` or Terraform state and is overlaid into the web container only via the Tier-B `soleur-github-app` read token.
3. Both GitHub Apps (`ops` and `customer`) are continuously diffed against separate committed manifests with non-colliding issue titles and zero log-leak regressions.
4. Customer App creation converts GitHub's `?code` cleanly without adding an online Doppler write surface to the web app.
5. Segment B onboarding, CET support boundaries, 30-day Art. 17 offboarding, `#14006` `/apply` triage, and the Paid Partner #2 4-seat trigger are documented in one non-SSH runbook aligned with Gate A templates and `customer-dpa-register.md`.

**Cut List (mechanisms cut before implementation):**
- *Separate read-only GitHub App for Readiness Assessment* → Property 1 → Cut: single post-Gate-A customer App satisfies both Readiness Assessment and delivery with cleaner Art. 28 boundary.
- *4-seat ops/JIT vendor upgrades (GitHub Team 1→4, Doppler Team, 2nd Better Stack Responder)* → Property 5 → Cut for Partner #1: Jean single-custodian posture holds `$0` burn delta; documented as a Paid Partner #2 trigger.
- *Editing `/internal/github-app-init/page.tsx` to exchange `?code` and write Doppler online* → Property 4 → Cut: violates `#4115` detection-invariant rule (online Doppler write collapses drift-guard expected-side independence); replaced by staged local `scripts/bootstrap-customer-github-app.sh`.
- *Feature flag `FLAG_CUSTOMER_GITHUB_APP` big-bang runtime split* → Property 1 → Cut: retains fallback to privileged `soleur-ai` App; sequenced PR 2 lands fail-closed after live customer App exists.

### Key Repo Paths & Institutional Learnings
- `apps/web-platform/infra/github-app.tf` (lines 1–120): manages `random_id.github_webhook_secret` + `doppler_secret.github_app_webhook_secret` and retains `removed { destroy = false }` blocks for `github_app_id` / `github_app_private_key`.
- `apps/web-platform/infra/github-app-runtime-project.tf`: owns `doppler_project.github_app_runtime` (`soleur-github-app`, `prd`, `prd_retired`, all `prevent_destroy = true`, zero secret/token resources in tfstate).
- `.github/workflows/apply-web-platform-infra.yml` (lines 429–432, 536–538): explicit `-target=` allow-list required for every Terraform resource applied on push.
- `apps/web-platform/infra/ci-deploy.sh` (`overlay_github_app_key`, lines 4000–4140): single-key `--raw` fetch from `soleur-github-app/prd` with control-byte sentinel + python3 newline escape + atomic `mktemp`/`mv` merge.
- `apps/web-platform/test/github-app-manifest-parity.test.ts`: pins exact 13 ops permissions, `TF_SECRET_MODE`, and `TF_FORGOTTEN_ADDRESS` using shared `stripHclComments`/`escapeRegExp`.
- `tests/scripts/test-infra-privileged-tier-census.sh` (Guard 6, lines 2001+): enforces Tier-B containment of `soleur-github-app` and `G6_NAME`/`G6_PROJECT_LIT`.
- `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts`: hourly Inngest cron (`0 * * * *`, Sentry slug `scheduled-github-app-drift-guard`), `LEAK_TRIPWIRE_*` constants, `diffGithubAppManifest`.
- Load-bearing learnings: `2026-05-20-online-write-on-source-of-truth-breaks-detection-invariant.md` (`#4115`), `2026-05-20-manifest-as-iac-with-shared-diff-script-contract.md`, `2026-03-19-github-ruleset-stale-bypass-actors.md`, `2026-05-25-art17-cascade-deadlock-and-worm-trigger-carveout.md`, `ADR-241`, `ADR-132`, `ADR-338`, `ADR-344`.

## Open Code-Review Overlap

Checked open `code-review` issues against all planned files (`github-app*`, `ci-deploy*`, `tenant-offboarding*`, `apply-web-platform-infra*`, `privileged-tier-census*`):
- `#13854` (*Pin every graded apply line and workflow-level keys for host-creating jobs*): **Acknowledge** — targets host-creating workflow jobs, not the targeted `doppler_secret` allow-list lines in `apply-web-platform-infra.yml`.
- `#7098` (*audit 56 `run:` bodies omitting `set -e`*): **Acknowledge** — repo-wide CI audit; our edit only adds two `-target=` lines inside an existing apply command.
- `#3053` (*empty-mount window during ci-deploy seed*): **Acknowledge** — targets container volume seed path, orthogonal to `overlay_github_app_key`.
- `#3414` (*Playwright E2E smoke for `/api/repo/create`*): **Acknowledge** — runtime route smoke belongs to PR 2 or its own E2E PR, not PR 1.
- `#2246` (*low-severity polish from PR #2235*): **Acknowledge** — unrelated KB UI polish.

## Files to Create

1. `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` — Segment B Takeover & Offboarding Runbook, Mon–Fri CET *obligation de moyens* boundaries, `#14006` Beta Application Triage SOP, and Paid Partner #2 4-seat/JIT trigger checklist.
2. `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` — Provisional ADR-350 (`status: adopting`) codifying ops vs least-privilege customer GitHub App separation, Tier-B key custody, and dedicated customer webhook ingress.
3. `apps/web-platform/infra/github-app-customer-manifest.json` — Committed least-privilege customer GitHub App manifest.
4. `scripts/bootstrap-customer-github-app.sh` — Staged operator-bootstrap script (`--stage 1|2`) guiding 1-click GitHub manifest submission and running atomic conversion (`POST /app-manifests/<code>/conversions` into `0600` tmpfs, webhook-secret alignment, `soleur-github-app/prd` PEM + `soleur/prd` App ID upload, `GET /app` verify, tmpfs shred; zero stdout PEM, zero online Doppler callback).
5. `scripts/bootstrap-customer-github-app.test.sh` — Hermetic shell test suite for `scripts/bootstrap-customer-github-app.sh` (registered in `scripts/test-all.sh`).

## Files to Edit

1. `knowledge-base/engineering/operations/runbooks/tenant-offboarding.md` — Add explicit scope boundary cross-link directing Segment B Design Partners (100% founder-owned 3P infra, `customer-dpa-register.md`) to `segment-b-takeover-offboarding.md`.
2. `knowledge-base/engineering/architecture/diagrams/model.c4` + regenerated `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — Document dual-App separation (`ADR-350`) on existing `webapp`/`inngest` ↔ `github` & `doppler` edges (no disconnected boxes; `c4-count-parity.test.sh` stays 13/13).
3. `apps/web-platform/infra/github-app.tf` — Add `random_id.customer_github_webhook_secret` (`byte_length = 32`) and `doppler_secret.customer_github_app_webhook_secret` (`CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`, value `"ghwh-${random_id.customer_github_webhook_secret.hex}"`, `visibility = "masked"` in `soleur/prd`). Zero customer App ID or PEM resources.
4. `.github/workflows/apply-web-platform-infra.yml` — Add `-target=random_id.customer_github_webhook_secret` and `-target=doppler_secret.customer_github_app_webhook_secret` to the targeted apply allow-list alongside lines 431–432.
5. `scripts/key-rotate.sh` + `scripts/key-rotate-workflow.test.sh` (or `KR_OUT_OF_SCOPE_RANDOM_IDS` parity update per `terraform-target-parity.test.ts` Guard 5) — Register `random_id.customer_github_webhook_secret` so `keyRotateViolations` stays green.
6. `apps/web-platform/infra/ci-deploy.sh` + `apps/web-platform/infra/soleur-host-bootstrap.sh` (byte-identical `# >>> github-app-key-overlay >>>` mirror pinned by `ci-deploy-test-06` Guard 7.6) + `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` — Extend `overlay_github_app_key` to optionally overlay `CUSTOMER_GITHUB_APP_PRIVATE_KEY` from `soleur-github-app/prd` (non-secret `CUSTOMER_GITHUB_APP_ID` stays in `soleur/prd`, keeping overlay minimal), disambiguating `customer_unprovisioned` (absent in `soleur-github-app/prd`, info) vs `customer_fetch_failed` (transient Doppler error, error), without disturbing `ops` key overlay or `_gak_chk_iso`/`_gak_env_intact` invariants.
7. `apps/web-platform/.dockerignore` + `apps/web-platform/Dockerfile` — Un-ignore `!infra/github-app-customer-manifest.json` and `COPY` it into `runner` so `cron-github-app-drift-guard.ts` reads it in production containers.
8. `apps/web-platform/test/github-app-manifest-parity.test.ts` — Widen `namedSecrets` regex to `((?:CUSTOMER_)?GITHUB_APP_[A-Z0-9_]+)`, register `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET: "managed"` in `EXPECTED_TF_SECRETS`/`TF_SECRET_MODE`, and add a second `describe("customer GitHub App manifest parity")` block asserting least-privilege scopes, forbidden write permissions, `/api/webhooks/github-customer`, `public: false`, and zero TF `doppler_secret` blocks for `CUSTOMER_GITHUB_APP_PRIVATE_KEY`/`CUSTOMER_GITHUB_APP_ID` (reusing shared `stripHclComments`/helpers).
9. `tests/scripts/test-infra-privileged-tier-census.sh` — Extend Guard 6 (`APP_PEM_READ` and `*.tf` scan) to assert zero `CUSTOMER_GITHUB_APP_PRIVATE_KEY` or `CUSTOMER_GITHUB_APP_ID` `doppler_secret` resources in `apps/web-platform/infra/*.tf`.
10. `apps/web-platform/server/github/probe-octokit.ts` + `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` + `apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts` — Parameterize `createAppJwtOctokit({ appIdEnv?, privateKeyEnv? })`; parameterize `probeDriftGuard` via `DriftTarget` (`expectedClientIdEnv?: string`) inside dedicated `step.run("drift-check-customer", ...)`; match exact `item.title === title` (`per_page > 1`) in `handleFailureIssue` to eliminate ops/customer issue auto-close collision; skip `customer` ONLY when *both* `CUSTOMER_GITHUB_APP_ID` and `CUSTOMER_GITHUB_APP_PRIVATE_KEY` are unset (fail loud `ci/guard-broken` on half-provisioned state).
11. `scripts/test-all.sh` — Register `scripts/bootstrap-customer-github-app.test.sh` (per orphan-test linter).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Wave 3B — Pre-Partner-#1 Ops & Security (least-privilege customer GitHub App, Takeover/Offboarding runbook, Mon-Fri CET SLA, 4-seat ops upgrades, and #14006 triage owner)" | FR1–FR4 / Phases 1–4 (PR 1); FR5 deferred to sequenced PR 2 per Approach A; 4-seat upgrades documented as Paid Partner #2 trigger | mapped |
| 2 | "[founder answer] Approach A — Sequenced 2-PR Split (PR 1: Runbook, #14006 SOP, ADR, customer manifest/IaC/bootstrap/drift-guard; PR 2: fail-closed runtime split + /api/webhooks/github-customer)" | Phases 1–5 (PR 1); PR 2 sequenced post-bootstrap | mapped |
| 3 | "[issue #14006] name the person who reviews Beta Tester applications (stored in Supabase `beta_applications`...) and owns the \"We reply within 2 business days (Mon-Fri, CET)\" promise" | Phase 1 (`segment-b-takeover-offboarding.md` §5, `Closes #14006`) | mapped |
| 4 | "[founder answer] Jean as sole owner for both /apply triage and CET escalations until Paid Partner #2 (single-custodian posture; backup deferred)" | Phase 1 (`segment-b-takeover-offboarding.md` §3 & §5) | mapped |
| 5 | "[founder answer] Defer 4-seat ops/JIT upgrades and added seat spend to Paid Partner #2 ($0 delta now... document the 4-seat upgrade checklist as a Paid Partner #2 trigger)" | Phase 1 (`segment-b-takeover-offboarding.md` §6) | mapped |
| 6 | "[founder answer] Single least-privilege Customer GitHub App installed only after Gate A (DPA + Agreement + Anthropic ZDR); run the Readiness Assessment immediately post-Gate-A" | Phase 1 (§2) + Phase 2 (`github-app-customer-manifest.json`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `segment-b-takeover-offboarding.md` + `tenant-offboarding.md` cross-link | Asks 1, 3, 4, 5, 6 | asked |
| `ADR-350-dual-github-app-ops-vs-customer-repos.md` + `model.c4`/`model.likec4.json` | Ask 2 ("ADR") + `wg-architecture-decision-is-a-plan-deliverable` | asked |
| `github-app-customer-manifest.json` + `github-app-manifest-parity.test.ts` (dual `describe` block) | Asks 1, 2 ("customer manifest") | asked |
| `github-app.tf` + `apply-web-platform-infra.yml` + `ci-deploy.sh` + `test-infra-privileged-tier-census.sh` | Ask 2 ("IaC") | asked |
| `scripts/bootstrap-customer-github-app.sh` + `.test.sh` + `scripts/test-all.sh` registration | Ask 2 ("bootstrap") | asked |
| `cron-github-app-drift-guard.ts` + `.test.ts` | Ask 2 ("drift-guard") | asked |
| `apps/web-platform/infra/soleur-host-bootstrap.sh`, `scripts/key-rotate.sh`, `.dockerignore`, `Dockerfile`, `probe-octokit.ts` | — | inferred — justification: mechanical plan-review catches (`ci-deploy-test-06` Guard 7.6 byte-mirror, `terraform-target-parity.test.ts` Guard 5 `keyRotateViolations`, prod container missing `infra/` manifest, zero-arg `createAppJwtOctokit`). |
| `ci-deploy-test-06-ghcr-retirement-key-overlay.sh` (test update for customer key overlay) | — | inferred — justification: TDD gate (`cq-write-failing-tests-before`) and Guard 6 require covering the `overlay_github_app_key` extension without regressing existing ops key tests. |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `knowledge-base`, `scripts` (plus `.github` 2-line `-target=` allow-list and `tests/scripts` Guard 6 extension).
- Planned files: 19 (5 create, 14 edit) | Estimated changed lines: ~730.
- Thresholds: `>= 4` subsystem roots OR `> 25` planned files OR `> 800` estimated lines.
- Recommendation: **single PR for Wave 3B-1** (already split from Wave 3B-2 runtime/webhook changes per Approach A).

## Implementation Phases

### Phase 1: Segment B Takeover & Offboarding Runbook (`Closes #14006`) + ADR-350 + C4 Update
1. Author `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` (zero SSH primary steps; passes `scripts/lint-infra-no-human-steps.py`) covering:
   - §1 Gate A pre-takeover verification (B2B reg #, Anthropic Commercial+ZDR verified, GitHub Inc / Doppler Inc DPA verification status checked against `compliance-posture.md` or explicit Partner #1 risk acceptance recorded, bilateral Agreement + DPA counter-signed, `customer-dpa-register.md` Row 1 + `article-30-2-register.md` `P-4` activation).
   - §2 Post-Gate-A Readiness Assessment & scoped Customer GitHub App installation + guided C3 branch-protection / GitHub Environments walkthrough (`ADR-030` Approach A) + 100% direct founder-owned 3P infrastructure verification.
   - §3 Mon–Fri 09:00–18:00 CET/CEST support boundaries (excl. French holidays; French *obligation de moyens*; no 24/7 SRE; no uptime/MTTR guarantees; Jean sole escalation owner until Paid Partner #2).
   - §4 30-day Art. 17 offboarding & deletion proof (`customer-dpa-register.md` `terminated-deletion-pending` → `terminated-deleted`, customer App uninstall + UI ruleset `bypass_actors` sweep attestation, `anonymise_tenant_deploy_audit` + `ADR-338` `workspace_tree_erasure_requests` + `ADR-344` EC-4 Worker privacy erase before `auth.admin.deleteUser()`, token revocation, 12-month §13.5 audit-record survival; premature partner App revocation tolerated on 404/401 while still collecting `bypass_actors` sweep proof + completing 30-day erasure, with idempotent resume on mid-offboarding failure).
   - §5 Beta Tester Application Triage SOP (**Closes `#14006`**): Jean sole triage owner until Paid Partner #2; Mon–Fri 09:30 CET daily check of `public.beta_applications` in Supabase Studio triggered by shipped zero-PII Resend alerts (`ops-notice.ts`, `ops@soleur.ai` → `ops@jikigai.com`, Privacy Policy §4.18 & PA-41); 2-business-day CET reply promise (with out-of-office / French-holiday auto-responder configured on `hello@soleur.ai` during planned leave); ≤12-month / post-onboarding deletion with at-least-quarterly manual purge (+ automation trigger before 12 months or >50 applications/month); 1-month Art. 17 DSAR routing to `legal@jikigai.com` removing both `public.beta_applications` and Buttondown subscriber records; zero PII in git/Discord.
   - §6 Paid Partner #2 trigger checklist for deferred 4-seat ops/JIT upgrades (signed GDPR Art. 28(3)(b) confidentiality & IP agreements on file, GitHub Team 1→4, Doppler Team audit logs, 2nd Better Stack Responder seat, zero shared `ops@` logins).
2. Add a scope-boundary cross-link in `knowledge-base/engineering/operations/runbooks/tenant-offboarding.md` pointing Segment B partners to `segment-b-takeover-offboarding.md`.
3. Author provisional `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` (`status: adopting`, re-verifying next free ordinal before merge).
4. Update `knowledge-base/engineering/architecture/diagrams/model.c4` edge descriptions for dual-App separation (`ADR-350`), run `bash scripts/regenerate-c4-model.sh`, and verify `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS).

### Phase 2: Failing Tests First (TDD Gate)
1. Add failing customer parity `describe` block in `apps/web-platform/test/github-app-manifest-parity.test.ts` (asserting exact allowed customer permissions, forbidding `administration:write`, `secrets:write`, `workflows:write`, `pages:write`, `organization_projects:write`, checking webhook URL `/api/webhooks/github-customer`, `public: false`, and asserting `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` is TF-managed while `CUSTOMER_GITHUB_APP_ID`/`CUSTOMER_GITHUB_APP_PRIVATE_KEY` have zero `doppler_secret` blocks in `apps/web-platform/infra/*.tf`).
2. Add failing Guard 6 assertions to `tests/scripts/test-infra-privileged-tier-census.sh` verifying customer App signing key (`CUSTOMER_GITHUB_APP_PRIVATE_KEY` / `CUSTOMER_GITHUB_APP_ID`) never enters `apps/web-platform/infra/*.tf` `doppler_secret` blocks and extending `APP_PEM_READ`.
3. Add failing unit tests in `apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts` for dual-App (`ops` + `customer`) execution: (a) both `CUSTOMER_GITHUB_APP_ID` and `CUSTOMER_GITHUB_APP_PRIVATE_KEY` unset skips cleanly with structured diagnostic and keeps `ops` green; (b) half-provisioned fails loud (`ci/guard-broken`); (c) `customer` provisioned and matching manifest passes both; (d) `customer` permission drift opens `[ci/auth-broken] Customer GitHub App drift-guard fired` and green `ops` run does NOT auto-close it; (e) leak tripwire fires on customer PEM/JWT leak.
4. Write failing `scripts/bootstrap-customer-github-app.test.sh` covering dry-run/stage validation, `POST /app-manifests/<code>/conversions` mock response parsing into `0600` tmpfs with zero PEM on stdout, `PATCH /app/hook/config` webhook-secret alignment, and non-zero exit on invalid JSON/HTTP error.
5. Add failing test case in `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh` covering optional `CUSTOMER_GITHUB_APP_PRIVATE_KEY` overlay from `soleur-github-app/prd` (absent = `customer_unprovisioned` non-blocking skip; transient Doppler failure = `customer_fetch_failed`; present = written to env-file cleanly without disturbing `GITHUB_APP_PRIVATE_KEY`).

### Phase 3: Customer Manifest, Terraform Webhook Secret, Tier-B Overlay & Staged Bootstrap
1. Create `apps/web-platform/infra/github-app-customer-manifest.json` (`public: false`, `hook_attributes.url: "https://${app_domain}/api/webhooks/github-customer"`, least-privilege permissions: `actions: "write"`, `administration: "read"`, `checks: "write"`, `contents: "write"`, `issues: "write"`, `metadata: "read"`, `pull_requests: "write"`; events: `["issues", "pull_request", "push", "workflow_run"]`).
2. Add `random_id.customer_github_webhook_secret` (`byte_length = 32`) and `doppler_secret.customer_github_app_webhook_secret` (`CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`, value `"ghwh-${random_id.customer_github_webhook_secret.hex}"`, `visibility = "masked"` in `soleur/prd`) to `apps/web-platform/infra/github-app.tf`; widen `apps/web-platform/test/github-app-manifest-parity.test.ts` `namedSecrets` regex to `((?:CUSTOMER_)?GITHUB_APP_[A-Z0-9_]+)` and register `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET: "managed"`; register `random_id.customer_github_webhook_secret` in `scripts/key-rotate.sh` (+ `scripts/key-rotate-workflow.test.sh`) so `terraform-target-parity.test.ts` Guard 5 stays green.
3. Add `-target=random_id.customer_github_webhook_secret` and `-target=doppler_secret.customer_github_app_webhook_secret` to `.github/workflows/apply-web-platform-infra.yml`; un-ignore `!infra/github-app-customer-manifest.json` in `apps/web-platform/.dockerignore` and `COPY` it into `apps/web-platform/Dockerfile` `runner`.
4. Extend `overlay_github_app_key` in **both** `apps/web-platform/infra/ci-deploy.sh` and its byte-identical mirror `apps/web-platform/infra/soleur-host-bootstrap.sh` (`# >>> github-app-key-overlay >>>`, `ci-deploy-test-06` Guard 7.6) to fetch optional `CUSTOMER_GITHUB_APP_PRIVATE_KEY` from `soleur-github-app/prd` using `GITHUB_APP_DOPPLER_TOKEN` (non-secret `CUSTOMER_GITHUB_APP_ID` stays in `soleur/prd`, matching `GITHUB_APP_ID`), distinguishing `customer_unprovisioned` (absent in `soleur-github-app/prd`, info) vs `customer_fetch_failed` (transient Doppler outage, error), while updating `ci-deploy-test-06-ghcr-retirement-key-overlay.sh` and `test-infra-privileged-tier-census.sh` Guard 6 (`APP_PEM_READ`).
5. Implement `scripts/bootstrap-customer-github-app.sh` (staged `--stage 1|2`, `set -euo pipefail`, `trap` cleanup on `EXIT`/`SIGINT`/`ERR`):
   - Stage 1: render `github-app-customer-manifest.json` with `app_domain=app.soleur.ai` and output a local HTML manifest-submit form pointing at `https://github.com/settings/apps/new` for the single 1-click GitHub App creation.
   - Stage 2 (atomic conversion → align → store → verify, preventing single-use `?code` PEM loss): exchange `?code` via `POST https://api.github.com/app-manifests/<code>/conversions`, write PEM to `0600` tmpfs (`mktemp` inside `/dev/shm` or `$XDG_RUNTIME_DIR`), print ONLY non-sensitive metadata (`id`, `slug`, `client_id`, PEM byte-length & fingerprint — zero PEM bytes to stdout), align the GitHub App's webhook secret via `PATCH /app/hook/config` to match Terraform's `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` read from `soleur/prd`, upload `CUSTOMER_GITHUB_APP_PRIVATE_KEY` strictly into `soleur-github-app/prd` (zero customer PEM ever written to `soleur/prd`) and non-secret `CUSTOMER_GITHUB_APP_ID` into `soleur/prd`, run read-only `GET /app` permission verification against `github-app-customer-manifest.json`, and shred/unlink tmpfs PEM only after verification succeeds (retaining idempotent retry path if interrupted before verification).
6. Register `scripts/bootstrap-customer-github-app.test.sh` in `scripts/test-all.sh`.

### Phase 4: Dual-App Drift Guard
1. Parameterize `createAppJwtOctokit` in `apps/web-platform/server/github/probe-octokit.ts` with optional `{ appIdEnv?, privateKeyEnv? }` (defaulting to `GITHUB_APP_ID` / `GITHUB_APP_PRIVATE_KEY` so existing callers/mocks stay untouched).
2. Refactor `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` to run `ops` (unchanged) plus an isolated `step.run("drift-check-customer", ...)` via a parameterized `DriftTarget` (`expectedClientIdEnv?: string`, manifest path, issue titles):
   - `ops`: unchanged (`GITHUB_APP_*` / `GH_APP_DRIFTGUARD_*`, `apps/web-platform/infra/github-app-manifest.json`, existing issue titles verbatim).
   - `customer`: reads `CUSTOMER_GITHUB_APP_ID` + `CUSTOMER_GITHUB_APP_PRIVATE_KEY` (normalized via `normalizeAppPrivateKey`, overlaid from `soleur-github-app/prd`), diffs against `apps/web-platform/infra/github-app-customer-manifest.json`, skips cleanly with `{ target: "customer", status: "unprovisioned" }` ONLY when **both** `CUSTOMER_GITHUB_APP_ID` and `CUSTOMER_GITHUB_APP_PRIVATE_KEY` are unset (half-provisioned fails loud as `ci/guard-broken`), and files non-colliding issue titles (`[ci/auth-broken] Customer GitHub App drift-guard fired`, `[ci/guard-broken] Customer GitHub App drift-guard malfunctioned`).
   - Update `handleFailureIssue` to fetch `per_page > 1` and match exact `item.title === title` per target so green `ops` runs never auto-close open `customer` drift issues (and vice versa).
3. Verify `LEAK_TRIPWIRE_*` scans every customer emission site (Sentry breadcrumb, issue body, Resend body, logs).

### Phase 5: Local Verification, Review & Ship
1. Run targeted suites locally:
   - `npx vitest run apps/web-platform/test/github-app-manifest-parity.test.ts apps/web-platform/test/terraform-target-parity.test.ts apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts`
   - `bash scripts/key-rotate-workflow.test.sh`
   - `bash apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh`
   - `bash scripts/bootstrap-customer-github-app.test.sh`
   - `bash tests/scripts/test-infra-privileged-tier-census.sh`
   - `bash plugins/soleur/test/c4-count-parity.test.sh`
   - `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md knowledge-base/engineering/operations/runbooks/tenant-offboarding.md knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`
   - `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-16-feat-wave-3b-pr1-ops-runbook-customer-github-app-infra-plan.md`
2. Run `soleur:review` (including `user-impact-reviewer` and `security-sentinel`), verify CI's required `test` check on the pushed head, archive KB artifacts in-PR (`wg-kb-artifacts-archived-in-pr`), merge, and verify post-merge `apply-web-platform-infra.yml` + `Web Platform Release` green.

## Infrastructure (IaC)

### Terraform changes
- **Files:** `apps/web-platform/infra/github-app.tf` (existing R2-backed root `soleur-terraform-state`, key `web-platform/terraform.tfstate`), `.github/workflows/apply-web-platform-infra.yml` (`-target=` allow-list).
- **New resources:**
  - `random_id.customer_github_webhook_secret` (`byte_length = 32`, `hashicorp/random` already pinned in `versions.tf`).
  - `doppler_secret.customer_github_app_webhook_secret` (`project = "soleur"`, `config = "prd"`, `name = "CUSTOMER_GITHUB_APP_WEBHOOK_SECRET"`, `value = "ghwh-${random_id.customer_github_webhook_secret.hex}"`, `visibility = "masked"`, `DopplerHQ/doppler` already pinned in `versions.tf`).
- **Sensitive variables:** None added — `random_id` generates the webhook secret provider-side (`hr-tf-variable-no-operator-mint-default`). `CUSTOMER_GITHUB_APP_PRIVATE_KEY` and `CUSTOMER_GITHUB_APP_ID` are intentionally excluded from Terraform state and placed in existing `doppler_project.github_app_runtime` (`soleur-github-app/prd`) per `ADR-241` D10.

### Apply path
- **Chosen path:** Targeted automated Terraform apply via `.github/workflows/apply-web-platform-infra.yml` on merge to `main` (adding `-target=random_id.customer_github_webhook_secret` and `-target=doppler_secret.customer_github_app_webhook_secret`), followed by `.github/workflows/apply-deploy-pipeline-fix.yml` to roll the updated `ci-deploy.sh` key overlay onto live web hosts (`soleur-host-bootstrap.sh` covers cold-booted hosts). Zero host replacement, zero downtime.
<!-- lint-infra-ignore start: vendor-limit OAuth/GitHub App creation consent click per operator-only-step-canonical-list.md case b; no human infra/terraform/SSH step -->
- **Single vendor-limit consent gate:** Creating a GitHub App via manifest conversion requires one interactive GitHub session confirmation (documented vendor limit in `operator-only-step-canonical-list.md` case b), driven end-to-end by staged `scripts/bootstrap-customer-github-app.sh`.
<!-- lint-infra-ignore end -->

### Host fan-out
- No `terraform_data` SSH provisioner or host-creating resource is added or modified (`web-1`, `web-2`, `git-data`, `bastion`, `registry` untouched). Only the container-boot script `apps/web-platform/infra/ci-deploy.sh` and its byte-pinned `soleur-host-bootstrap.sh` mirror are updated.

### Distinctness / drift safeguards
- `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` has NO `ignore_changes` (rotation routed via `scripts/key-rotate.sh` / CI workflow `-replace=random_id.customer_github_webhook_secret`, matching `github_app_webhook_secret`).
- `CUSTOMER_GITHUB_APP_PRIVATE_KEY` and `CUSTOMER_GITHUB_APP_ID` have ZERO Terraform `doppler_secret` blocks, preventing `terraform.tfstate` leakage to branch-reachable `prd_terraform` keys (`tests/scripts/test-infra-privileged-tier-census.sh` Guard 6).
- `dev` vs `prd` Supabase distinctness unaffected.

### Vendor-tier reality check
- `random_id` + `doppler_secret` in `soleur/prd` and secret storage in existing `soleur-github-app/prd` fit existing Doppler Developer plan limits (`$0` cost delta). No Better Stack monitors or paid seats are added (`10/10` monitor cap respected).

## Encryption Posture

- **Class A (Symmetric / MAC — pin ≥256-bit, no churn):** `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` generated via `random_id` (`byte_length = 32` = 256-bit entropy) for GitHub HMAC-SHA256 webhook verification; `scripts/bootstrap-customer-github-app.sh` writes converted RSA PEM to `0600` tmpfs only and shreds/unlinks on `EXIT` trap; at-rest storage in Doppler `soleur-github-app/prd` (AES-256-GCM vendor-managed, existing ledger entry).
- **Class B (KEX / Transit — hybrid PQC default with classical fallback):** All outbound calls (`bootstrap-customer-github-app.sh` → `api.github.com`, `ci-deploy.sh` → `api.doppler.com`, `cron-github-app-drift-guard.ts` → `api.github.com`) negotiate TLS 1.3 with system OpenSSL/Node hybrid PQC KEX where supported by upstream (`api.github.com` / `api.doppler.com`, classical ECDHE fallback preserved); zero SSH tunnels or custom crypto introduced.
- **Class C (Signatures / Auth):** GitHub App JWT signing uses GitHub-mandated RS256 (vendor-dictated algorithm; exception tracked as vendor-controlled).
- **HNDL horizon & claimability:** Webhook secrets and ephemeral installation tokens are short-lived/rotatable (no long-horizon HNDL exposure); `disclosed_as: "not-publicly-claimed"`. No edit to `scripts/encryption-posture-ledger.json` required (GitHub and Doppler entries already tracked).

## Observability

```yaml
liveness_signal:
  what: "Hourly Inngest dual-App drift-guard run checking both ops (soleur-ai) and customer (CUSTOMER_GITHUB_APP_*) manifests"
  cadence: "0 * * * * (hourly)"
  alert_target: "Sentry cron monitor scheduled-github-app-drift-guard + GitHub issues ([ci/auth-broken] Customer GitHub App drift-guard fired / [ci/guard-broken] Customer GitHub App drift-guard malfunctioned)"
  configured_in: "apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts"
error_reporting:
  destination: "Sentry (reportSilentFallback + captureException on leak/drift/fetch faults) and GitHub Issues (non-colliding Customer prefix)"
  fail_loud: true
failure_modes:
  - mode: "Customer GitHub App permission widened or manifest drifts from live GitHub state"
    detection: "cron-github-app-drift-guard.ts customer pass diffs GET /app + GET /app/installations against github-app-customer-manifest.json (Inngest cron layer)"
    alert_route: "Opens GitHub issue [ci/auth-broken] Customer GitHub App drift-guard fired + Sentry error"
  - mode: "Customer PEM/JWT accidentally logged by drift guard"
    detection: "LEAK_TRIPWIRE_RE in assertNoLeak() inside cron-github-app-drift-guard.ts (in-handler security tripwire layer)"
    alert_route: "Opens [security/leak-suspected] issue + Sentry critical error, halting emission"
  - mode: "ci-deploy.sh fails to overlay CUSTOMER_GITHUB_APP_PRIVATE_KEY from soleur-github-app/prd"
    detection: "overlay_github_app_key emits structured customer_fetch_failed / customer_unprovisioned state into deploy log (deploy-pipeline layer)"
    alert_route: "Better Stack deploy log + Web Platform Release workflow log (ops key overlay unaffected)"
  - mode: "Terraform accidentally adds customer PEM to soleur/prd or customer manifest adds forbidden write permission"
    detection: "github-app-customer-manifest-parity.test.ts + test-infra-privileged-tier-census.sh Guard 6 (CI required test layer)"
    alert_route: "Blocks PR merge in GitHub Actions CI"
logs:
  where: "Better Stack Logs (vector -> source 2457081 eu-central-1a) for webapp/Inngest; GitHub Actions logs for CI/deploy"
  retention: "90 days (Better Stack) / 90 days (GitHub Actions)"
discoverability_test:
  command: "bash -c 'grep -q \"github-app-customer-manifest.json\" apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts && grep -q \"CUSTOMER_GITHUB_APP_WEBHOOK_SECRET\" apps/web-platform/infra/github-app.tf && echo DUAL_APP_WIRED'"
  expected_output: "DUAL_APP_WIRED"
```

## Architecture Decision (ADR/C4)

### ADR
- Create provisional **`ADR-350`** (`knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`) via `soleur:architecture` conventions: *Separate Soleur's privileged internal ops GitHub App (`soleur-ai`) from a dedicated least-privilege customer-facing GitHub App (`CUSTOMER_GITHUB_APP_*`), isolating customer PEM material in Tier-B `soleur-github-app/prd` (`ADR-241` D10) and routing customer webhooks to `/api/webhooks/github-customer`.*

### C4 views
- All three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) were read in full and `plugins/soleur/test/c4-count-parity.test.sh` ran green (**13/13 PASS**).
- **Enumerated actors, external systems, containers & relationships:**
  - External actors: `founder`, `betaContact`, `publicReader` — all already modeled in `model.c4` and included in `views.c4`.
  - External systems: `github`, `doppler`, `resend`, `sentry`, `betterstack`, `anthropic` — all already modeled and included.
  - Containers/stores: `platform.webapp`, `platform.webapp.api`, `platform.infra.inngest`, `platform.infra.betaApplicationsStore` — all already modeled and included.
  - Access relationships: no new actor or external box is added; update the existing `platform.webapp` ↔ `github` and `platform.infra.inngest` → `github` edge descriptions in `model.c4` to record the dual-App split (`ADR-350`, `status: adopting`) without altering any `c4-count-parity` cardinality phrase, then regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh` and verify `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `c4-count-parity.test.sh`.

### Sequencing
- `ADR-350` ships in PR 1 with `status: adopting` (manifest, IaC, Tier-B overlay, bootstrap, and dual-App drift guard live) and flips to `status: accepted` in PR 2 once fail-closed `appKind` runtime routing and `/api/webhooks/github-customer` merge.

## Guard Contract

### Guard 1 — Customer GitHub App Manifest Least-Privilege Parity

**Property.** `apps/web-platform/infra/github-app-customer-manifest.json` grants only the approved least-privilege permission set (`actions:write`, `administration:read`, `checks:write`, `contents:write`, `issues:write`, `metadata:read`, `pull_requests:write`), forbids all dangerous write scopes (`administration:write`, `secrets:write`, `workflows:write`, `pages:write`, `organization_projects:write`), targets `/api/webhooks/github-customer`, and stays non-public.

**Assembly.** Chokepoint: `apps/web-platform/test/github-app-manifest-parity.test.ts` (customer `describe` block) parses `apps/web-platform/infra/github-app-customer-manifest.json` and `apps/web-platform/infra/github-app.tf` directly (using shared `stripHclComments` from `test/lib/terraform-hcl-blocks.ts`) and runs under Vitest in CI's required `test` check.

**Mutation matrix:**

| # | Mutation | Expected Result |
|---|---|---|
| 1 | Add `"secrets": "write"` or flip `"administration": "write"` in `github-app-customer-manifest.json` | RED — forbidden-write assertion fails |
| 2 | Add a second unapproved permission key (e.g., `"pages": "write"`) after valid keys | RED — exact-key-set equality fails |
| 3 | Change `hook_attributes.url` from `/api/webhooks/github-customer` to `/api/webhooks/github` | RED — customer webhook path assertion fails |
| 4 | Delete all `default_permissions` keys (empty object) or break manifest dispatch path | RED — non-empty exact-set assertion fails |
| 5 | Harness mutation: invert forbidden-list assertion in test file | RED — Vitest catches failing self-check |
| 6 | Must-PASS non-canonical input: reorder keys in `default_permissions` or change `description` prose | GREEN — structural equality ignores key order and description wording |

**Anchor.** The manifest permission set is pinned independently in Vitest parity tests AND verified hourly against live `GET /app` by `cron-github-app-drift-guard.ts`; weakening requires changing both committed code and live GitHub App settings.

### Guard 2 — Tier-B Customer App Key Isolation (Census Guard 6 Extension)

**Property.** Neither `CUSTOMER_GITHUB_APP_PRIVATE_KEY` nor `CUSTOMER_GITHUB_APP_ID` is declared as a `doppler_secret` or Terraform-managed data source in `apps/web-platform/infra/*.tf`, keeping customer signing keys out of branch-reachable `terraform.tfstate`.

**Assembly.** Chokepoint: `tests/scripts/test-infra-privileged-tier-census.sh` (Guard 6 + `APP_PEM_READ`) scans all `apps/web-platform/infra/*.tf` files via HCL/regex inspection in CI's required `test` suite, paired with `github-app-manifest-parity.test.ts` checking `github-app.tf`.

**Mutation matrix:**

| # | Mutation | Expected Result |
|---|---|---|
| 1 | Add `resource "doppler_secret" "customer_github_app_private_key"` to `apps/web-platform/infra/github-app.tf` | RED — Guard 6 customer-key state-isolation row fails |
| 2 | Add a second `doppler_secret` for `CUSTOMER_GITHUB_APP_ID` in a sibling file `apps/web-platform/infra/extra.tf` after compliant `github-app.tf` | RED — directory-wide `*.tf` scan catches sibling file |
| 3 | Add `data "doppler_secret" "customer_key"` reading `soleur-github-app` | RED — existing `G6_PROJECT_LIT` + customer-key check fails |
| 4 | Dispatch mutation: zero `*.tf` files scanned | RED — file-count floor `>= 1` fails |
| 5 | Harness mutation: drop customer-key regex alternation from Guard 6 check | RED — census self-check / mutation verification catches missing row |
| 6 | Must-PASS non-canonical input: `doppler_secret.customer_github_app_webhook_secret` (`CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`) in `github-app.tf` | GREEN — webhook secret is explicitly permitted in `soleur/prd` |

**Anchor.** `tests/scripts/test-infra-privileged-tier-census.sh` is an independently reviewed security-tier census (66+ rows) outside `apps/web-platform/infra/`.

### Guard 3 — Dual-App Drift-Guard Non-Collision & Leak Tripwire

**Property.** `cron-github-app-drift-guard.ts` audits both `ops` and `customer` Apps independently with exact-title dedup/auto-close matching, fails loud on half-provisioned customer config, never leaks customer PEM/JWT material, and skips the `customer` pass only when both `CUSTOMER_GITHUB_APP_ID` and `CUSTOMER_GITHUB_APP_PRIVATE_KEY` are unset.

**Assembly.** Chokepoint: `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` (`probeDriftGuard` + `handleFailureIssue` called for `ops` and `step.run("drift-check-customer", ...)`), tested by `apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts`.

**Mutation matrix:**

| # | Mutation | Expected Result |
|---|---|---|
| 1 | Remove `step.run("drift-check-customer", ...)` (so handler checks only `ops`) | RED — unit test asserting both targets are dispatched fails |
| 2 | Let `handleFailureIssue` auto-close on substring `in:title "GitHub App drift-guard"` without exact `item.title === title` | RED — cross-App auto-close regression test fails |
| 3 | Skip `customer` pass when `CUSTOMER_GITHUB_APP_ID` is set but `CUSTOMER_GITHUB_APP_PRIVATE_KEY` is missing (half-provisioned) | RED — half-provisioned `ci/guard-broken` test fails |
| 4 | Bypass `assertNoLeak()` on customer error/issue emission with a `BEGIN RSA PRIVATE KEY` payload | RED — leak-tripwire test fails |
| 5 | Harness mutation: stub `diffGithubAppManifest` to always return clean | RED — drift-detection test case fails |
| 6 | Must-PASS non-canonical input: both `CUSTOMER_GITHUB_APP_ID` and `CUSTOMER_GITHUB_APP_PRIVATE_KEY` unset while `ops` matches manifest | GREEN — handler succeeds with `customer: unprovisioned` and `ops: ok` |

**Anchor.** CODEOWNERS-protected `LEAK_TRIPWIRE_*` constants and separate committed manifest files (`github-app-manifest.json` vs `github-app-customer-manifest.json`).

## Acceptance Criteria

- [ ] `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` exists, passes `scripts/lint-infra-no-human-steps.py`, covers Gate A pre-check, post-Gate-A Readiness Assessment & scoped customer App onboarding, Mon–Fri CET *obligation de moyens* boundaries, 30-day Art. 17 offboarding (`customer-dpa-register.md` + `P-4` + `bypass_actors` sweep + `ADR-338`/`ADR-344` EC-4 erasure), Jean's `#14006` Beta Application triage SOP (zero-PII Resend alerts matching Privacy Policy §4.18 & PA-41), and Paid Partner #2 4-seat/JIT trigger checklist; `tenant-offboarding.md` cross-links it.
- [ ] Provisional `ADR-350-dual-github-app-ops-vs-customer-repos.md` (`status: adopting`) committed; `model.c4` + `model.likec4.json` updated; `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `c4-count-parity.test.sh` (13/13) pass.
- [ ] `apps/web-platform/infra/github-app-customer-manifest.json` committed with least-privilege scopes only (un-ignored in `.dockerignore` and copied into `Dockerfile` `runner`); `github-app-manifest-parity.test.ts` (ops + customer blocks) and `terraform-target-parity.test.ts` pass.
- [ ] `apps/web-platform/infra/github-app.tf` adds `random_id.customer_github_webhook_secret` + `doppler_secret.customer_github_app_webhook_secret` (`ghwh-<hex>`, `visibility = "masked"`, zero customer PEM/ID in TF); `.github/workflows/apply-web-platform-infra.yml` targets both resources; `scripts/key-rotate.sh` registers `random_id.customer_github_webhook_secret`; `tests/scripts/test-infra-privileged-tier-census.sh` Guard 6 (`APP_PEM_READ` extended) passes.
- [ ] `apps/web-platform/infra/ci-deploy.sh` and byte-identical mirror `apps/web-platform/infra/soleur-host-bootstrap.sh` (`# >>> github-app-key-overlay >>>`) overlay optional `CUSTOMER_GITHUB_APP_PRIVATE_KEY` from `soleur-github-app/prd` cleanly without disturbing `ops` key overlay; `ci-deploy-test-06-ghcr-retirement-key-overlay.sh` passes.
- [ ] `scripts/bootstrap-customer-github-app.sh` and `scripts/bootstrap-customer-github-app.test.sh` (registered in `scripts/test-all.sh`) pass; zero PEM stdout leakage; zero online Doppler write callback in web app.
- [ ] `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` audits both `ops` and `customer` with distinct titles and passes all unit + leak-tripwire tests.
- [ ] `knowledge-base/legal/article-30-2-register.md` keeps `P-4` `RESERVED`, `customer-dpa-register.md` stays at `0` signed rows, and `TC_VERSION` (`2.6.2`) stays unchanged.
- [ ] PR body includes `Closes #14006` and `Ref #13980`, passes CI's required `test` check, and passes `soleur:review` (`user-impact-reviewer` + `security-sentinel`).

## Domain Review

**Domains relevant:** Product, Legal, Engineering, Operations *(carried forward from brainstorm `2026-12-16-wave-3b-ops-security-github-app-brainstorm.md`)*

### Product
**Status:** reviewed
**Assessment:** Confirms `single-user incident` threshold (`requires_cpo_signoff: true` satisfied via brainstorm CPO review). Approves procedural/white-glove Wave 3B with single post-Gate-A customer GitHub App, guided C3 branch-protection walkthrough, Mon–Fri CET boundaries, `#14006` triage SOP, and self-serve UI deferred to Wave 4 Figma V1.

### Legal
**Status:** reviewed
**Assessment:** Confirms dedicated least-privilege customer App satisfies GDPR Art. 32 without adding a new sub-processor (GitHub Inc already disclosed). Requires targeting `customer-dpa-register.md` (not `#3723` `tenant-dpa-register.md`), keeping `P-4` RESERVED until Partner #1 signs post-Anthropic ZDR, French *obligation de moyens* phrasing, 30-day Art. 17 erasure + `bypass_actors` proof with 12-month §13.5 survival, and keeping `#14006` alerts on zero-PII Resend (`PA-41` / Privacy Policy §4.18). `soleur:gdpr-gate` runs on PR 1 plan (triggered by `single-user incident` threshold) and is mandatory at plan Phase 2.7 + work Phase 2 exit for PR 2 (regulated-data auth/webhook routes).

### Engineering
**Status:** reviewed
**Assessment:** Mandates Tier-B isolation of `CUSTOMER_GITHUB_APP_PRIVATE_KEY` in `soleur-github-app/prd` (`ADR-241` D10, Guard 6), TF-managed webhook secret only, staged `bootstrap.sh` using `POST /app-manifests/<code>/conversions` (`0600` tmpfs, zero online Doppler callback), dual-App `cron-github-app-drift-guard.ts` with distinct prefixes, and provisional `ADR-350`.

### Operations
**Status:** reviewed
**Assessment:** Confirms `$0` added vendor seat burn under Jean's single-custodian posture for Partner #1 (`#12827` Better Stack 2→1 cut stays unblocked), with 4-seat ops/JIT upgrades and Art. 28(3)(b) confidentiality-agreement verification gated as a Paid Partner #2 trigger checklist in the runbook.

### Product/UX Gate
**Tier:** none (zero UI surfaces in `## Files to Create` / `## Files to Edit`; `Pencil available: N/A (no UI surface)`).

## Test Scenarios

1. **Customer manifest least-privilege parity:** `github-app-customer-manifest-parity.test.ts` fails before manifest creation, passes once manifest + TF webhook secret exist, and reds on every mutation in Guard 1's matrix.
2. **Tier-B key isolation:** `test-infra-privileged-tier-census.sh` fails if any `*.tf` declares `CUSTOMER_GITHUB_APP_PRIVATE_KEY` or `CUSTOMER_GITHUB_APP_ID` as a `doppler_secret`, and passes on `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` alone.
3. **Host key overlay resilience:** `ci-deploy-test-06-ghcr-retirement-key-overlay.sh` verifies (a) absent customer secrets in `soleur-github-app/prd` leave `ops` key intact with `customer_unprovisioned`, and (b) present customer secrets overlay cleanly with exact newline escaping.
4. **Bootstrap safety:** `bootstrap-customer-github-app.test.sh` mocks `POST /app-manifests/<code>/conversions`, asserts PEM lands only in `0600` tmpfs, asserts stdout contains zero `BEGIN.*PRIVATE KEY` bytes, and asserts tmpfs file is deleted on exit/error.
5. **Dual-App drift guard:** `cron-github-app-drift-guard.test.ts` tests unprovisioned customer skip, clean dual-App run, customer permission drift filing `[ci/auth-broken] Customer GitHub App drift-guard fired`, and leak-tripwire abort on customer PEM/JWT.
6. **Runbook & C4 gates:** `lint-infra-no-human-steps.py` passes on all new/edited runbooks/ADR/plan; `lint-guard-contract.py` passes on this plan; `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `c4-count-parity.test.sh` (13/13) pass.

## Sharp Edges

- **User-Brand Impact gate:** A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6 — kept fully populated above.
- **ADR ordinal collision:** `ADR-350` is provisional; re-check highest ordinal against `origin/main` before shipping and sweep the plan/tasks/ACs if renumbered.
- **No customer PEM in `soleur/prd`:** Do NOT mirror `CUSTOMER_GITHUB_APP_PRIVATE_KEY` into `soleur/prd` for `cron-github-app-drift-guard.ts` — the Inngest worker runs on the web host where `ci-deploy.sh` overlays `soleur-github-app/prd` directly into the container env, keeping Tier-B isolation intact.
- **No premature `P-4` activation:** `article-30-2-register.md` `P-4` and `customer-dpa-register.md` stay at `RESERVED` / `0` signed rows until Anthropic Commercial+ZDR and Partner #1 DPA counter-signature complete.
