---
title: "ADR-350 — Dual GitHub App separation: privileged internal ops vs least-privilege customer repositories"
status: adopting
date: 2026-12-16
plan: knowledge-base/project/plans/2026-12-16-feat-wave-3b-pr1-ops-runbook-customer-github-app-infra-plan.md
spec: knowledge-base/project/specs/feat-wave-3b-ops-security-github-app/spec.md
issue: 13980
supersedes: none
related: [ADR-030-multi-tenant-deploy-substrate, ADR-036-github-app-webhook-as-second-multi-source-ingress, ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets]
---

# ADR-350 — Dual GitHub App separation: privileged internal ops vs least-privilege customer repositories

> **Ordinal note:** 350 is the next free ordinal at authoring time (provisional; highest on `origin/main` is ADR-349). The ship-time ordinal gate re-verifies against `origin/main`; any renumber sweeps the plan, spec, tasks, and runbooks in the same edit.
>
> **Status `adopting`:** PR 1 (Wave 3B-1) ships the committed customer manifest, parity guards, Terraform webhook secret, Tier-B `soleur-github-app/prd` host overlay, staged manifest-conversion bootstrap, and dual-App drift guard. Status flips to `accepted` in PR 2 (Wave 3B-2) once the fail-closed `appKind: "ops" | "customer"` runtime split and `/api/webhooks/github-customer` ingress merge.

## Context

Soleur's existing `soleur-ai` GitHub App (`apps/web-platform/infra/github-app-manifest.json`) serves both Soleur's internal engineering/operations crons on `jikig-ai/soleur` and connected workspace repositories. To support internal automation (`cron-gh-pages-cert-reissue`, repo provisioning, drift/security triage), `soleur-ai` holds `administration: write`, `secrets: write`, and `pages: write` (separate Tier-A `soleur-board` holds `organization_projects: write` per `ADR-241` D5).

Under Segment B (`#13980`), Design Partners retain sole repository admin ownership and enforce production release approvals via GitHub Branch Protection and GitHub Environments (`ADR-030` Approach A; CLO condition C3). Installing `soleur-ai` on a Design Partner's repository gives Soleur — or any compromised token minted for that App — permission to modify Environment protections and repository secrets, directly violating the `single-user incident` brand-survival threshold and Gate A Schedule A.

## Decision

1. **Two strictly separated GitHub Apps (`ops` vs `customer`).**
   - **`ops` (`soleur-ai`, `GITHUB_APP_*`):** Retained exclusively for Soleur's internal operations, crons, watchdogs, and CI probes (`probe-octokit.ts`, `cron-bug-fixer.ts`, `cron-community-monitor.ts`, `cron-content-generator.ts`, `cron-kb-template-health.ts`, `cron-oauth-probe.ts`, `cron-stale-deferred-scope-outs.ts`, `_cron-shared.ts`, `watchdog-dispatch-clock.ts`). Never installed on customer repositories.
   - **`customer` (`CUSTOMER_GITHUB_APP_*`):** Dedicated GitHub App owned by `jikig-ai` and defined by `apps/web-platform/infra/github-app-customer-manifest.json` (`public: true` so external Design Partner organizations can install it — not GitHub Marketplace-listed; PR 2's installation-binding/allowlist controls workspace binding), granting **only** `actions: write` (workflow dispatch), `administration: read`, `checks: write`, `contents: write`, `issues: write`, `metadata: read`, and `pull_requests: write`. Parity tests in `apps/web-platform/test/github-app-manifest-parity.test.ts` explicitly forbid `administration: write`, `secrets: write`, `workflows: write`, `pages: write`, and `organization_projects: write`.
2. **Tier-B signing-key custody (`ADR-241` D10).**
   - `CUSTOMER_GITHUB_APP_PRIVATE_KEY` is stored exclusively in the existing isolated Tier-B Doppler project `soleur-github-app/prd` (zero Terraform `doppler_secret` or data resources, keeping customer signing keys out of branch-reachable `terraform.tfstate`, enforced by `tests/scripts/test-infra-privileged-tier-census.sh` Guard 6).
   - Non-secret `CUSTOMER_GITHUB_APP_ID` resides in `soleur/prd` (matching `GITHUB_APP_ID`).
   - `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` (`ghwh-<32-byte-hex>`, `visibility = "masked"`) is Terraform-managed via `random_id.customer_github_webhook_secret` in `apps/web-platform/infra/github-app.tf`. In PR 1 (before `/api/webhooks/github-customer` is active), it is listed in `KR_OUT_OF_SCOPE_RANDOM_IDS` (`plugins/soleur/test/terraform-target-parity.test.ts`); PR 2 removes that exemption and enrolls it in `scripts/key-rotate.sh` and `.github/workflows/key-rotate.yml`. Like `GITHUB_APP_WEBHOOK_SECRET`, this secret inherits `ADR-241` Residual R8 (`#9277`: webhook HMAC secret in Tier-A-readable web-platform Terraform state and `soleur/prd`, unable to mint App JWTs or installation tokens) and migrates out under `#9277` / `#8610`.
   - `apps/web-platform/infra/ci-deploy.sh` and its byte-identical mirror `apps/web-platform/infra/soleur-host-bootstrap.sh` (`# >>> github-app-key-overlay >>>`) overlay optional `CUSTOMER_GITHUB_APP_PRIVATE_KEY` from `soleur-github-app/prd` with bounded retries alongside `GITHUB_APP_PRIVATE_KEY`, unconditionally stripping any `soleur/prd`-resident `CUSTOMER_GITHUB_APP_PRIVATE_KEY` when unprovisioned/unverified/failed without degrading `ops` deploys.
3. **Offline staged manifest conversion (preserving `#4115` detection invariant).**
   - Provisioning uses `scripts/bootstrap-customer-github-app.sh`: Stage 1 renders a local HTML manifest form targeting `https://github.com/organizations/<org>/settings/apps/new` (default `jikig-ai`) for the single interactive GitHub App creation click; Stage 2 preflights Doppler + webhook secret, atomically exchanges `?code` via `POST /app-manifests/<code>/conversions` into `0600` tmpfs (zero stdout/argv secrets), persists `CUSTOMER_GITHUB_APP_PRIVATE_KEY` to `soleur-github-app/prd`, aligns the App's webhook secret via `PATCH /app/hook/config` (with bounded 401 retry) to Terraform's `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET`, verifies `GET /app` permissions and events, writes `CUSTOMER_GITHUB_APP_ID` to `soleur/prd` last, and shreds tmpfs. No online Doppler write callback is added to the web app.
4. **Independent drift monitoring and dedicated customer webhook ingress.**
   - `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` audits both `ops` and `customer` (inside `step.run("drift-check-customer", ...)`) against separate committed manifests (`github-app-customer-manifest.json` explicitly un-ignored in `.dockerignore` and copied into `Dockerfile` `runner`), using exact `item.title === title` issue matching so green `ops` runs never auto-close open `customer` drift issues, failing loud on half-provisioned state, and enforcing `LEAK_TRIPWIRE_*` on all emission sites.
   - PR 2 binds customer callers in `server/github-app.ts` / `app-client.ts` to explicit `appKind: "customer"` with keyed caches and zero `ops` fallback, routes customer webhooks to dedicated `/api/webhooks/github-customer` (never trial-HMACing both secrets on `/api/webhooks/github`), removes `"customer_github_webhook_secret"` from `KR_OUT_OF_SCOPE_RANDOM_IDS`, and enrolls it in `scripts/key-rotate.sh` and `.github/workflows/key-rotate.yml`.

## Alternatives Considered

- **Downgrade `soleur-ai` permissions in place:** Rejected. Internal ops routines (`cron-gh-pages-cert-reissue`, repo provisioning, Pages TLS) empirically require `administration: write` and `pages: write` (`ADR-125`), and sharing one App identity merges internal-ops and customer-tenant blast radii.
- **Add a 3rd read-only GitHub App for pre-Gate-A Readiness Assessments:** Rejected (YAGNI). Running the Readiness Assessment immediately post-Gate-A on the single least-privilege Customer App avoids maintaining a third App/secret lifecycle while ensuring GDPR Art. 28 and Anthropic ZDR cover every line of customer code read.
- **Big-bang single PR behind `FLAG_CUSTOMER_GITHUB_APP`:** Rejected. Retains fallback to the privileged `soleur-ai` App until flag retirement and mixes infra provisioning with runtime auth before the live GitHub App exists.
- **Online Doppler write callback inside `/internal/github-app-init`:** Rejected. Violates `#4115` (`2026-05-20-online-write-on-source-of-truth-breaks-detection-invariant.md`) by making the drift-guard's expected source writable online, and `/internal/github-app-init` discards `?code` (`#10058`).

## Consequences

- **Positive:** Customer repos are structurally protected against Environment/secret/Pages tampering; customer PEM shares `ADR-241` D10 Tier-B state isolation; drift guard covers both Apps without cross-closing issues.
- **Negative / Accepted:** Requires one interactive GitHub App creation click between PR 1 and PR 2 and maintains two manifests in `apps/web-platform/infra/`.

## References

- Brainstorm: `knowledge-base/project/brainstorms/2026-12-16-wave-3b-ops-security-github-app-brainstorm.md`
- Spec: `knowledge-base/project/specs/feat-wave-3b-ops-security-github-app/spec.md`
- Plan: `knowledge-base/project/plans/2026-12-16-feat-wave-3b-pr1-ops-runbook-customer-github-app-infra-plan.md`
- Runbook: `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md`
