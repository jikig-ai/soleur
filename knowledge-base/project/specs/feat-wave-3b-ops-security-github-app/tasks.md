# Tasks: Wave 3B PR 1 — Segment B Takeover/Offboarding Runbook (`#14006`), Dual-App ADR, Customer GitHub App Manifest/IaC/Bootstrap & Dual-App Drift Guard

Plan: `knowledge-base/project/plans/2026-12-16-feat-wave-3b-pr1-ops-runbook-customer-github-app-infra-plan.md`
Spec: `knowledge-base/project/specs/feat-wave-3b-ops-security-github-app/spec.md`
Branch: `feat-wave-3b-ops-security-github-app` | PR: `#14274` | Issues: `Ref #13980`, `Closes #14006`

## Phase 1: Segment B Runbook (`#14006`), Dual-App ADR-350 & C4 Update

- [ ] 1.1 Create `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` covering Gate A pre-check (B2B reg #, Anthropic ZDR, GitHub/Doppler DPA `PENDING` check or risk acceptance, `customer-dpa-register.md` Row 1 + `P-4`), post-Gate-A Readiness Assessment & scoped customer App + C3 branch-protection walkthrough, Mon–Fri 09:00–18:00 CET *obligation de moyens* boundaries, 30-day Art. 17 offboarding (premature revocation tolerance, `bypass_actors` sweep, `anonymise_*` + `ADR-338`/`ADR-344` EC-4 erasure, 12-mo §13.5 survival, idempotent resume), Jean's `#14006` `/apply` triage SOP (zero-PII Resend per §4.18/PA-41, OOO auto-responder, quarterly purge, Buttondown Art. 17 deletion), and Paid Partner #2 4-seat/JIT + confidentiality-agreement trigger checklist.
- [ ] 1.2 Add Segment B scope-boundary cross-link in `knowledge-base/engineering/operations/runbooks/tenant-offboarding.md`.
- [ ] 1.3 Re-verify next free ADR ordinal against `origin/main` and author provisional `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` (`status: adopting`).
- [ ] 1.4 Update `knowledge-base/engineering/architecture/diagrams/model.c4` edge descriptions for dual-App separation (`ADR-350`), regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`, and verify `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS).

## Phase 2: Failing Tests First (TDD Gate)

- [ ] 2.1 Add failing customer manifest parity `describe` block and widened `namedSecrets` regex in `apps/web-platform/test/github-app-manifest-parity.test.ts` (pinning least-privilege scopes, forbidding `administration:write`, `secrets:write`, `workflows:write`, `pages:write`, `organization_projects:write`, checking `/api/webhooks/github-customer`, `public: false`, and `CUSTOMER_GITHUB_APP_WEBHOOK_SECRET` TF parity).
- [ ] 2.2 Add failing Guard 6 customer-key state-isolation & `APP_PEM_READ` checks in `tests/scripts/test-infra-privileged-tier-census.sh`.
- [ ] 2.3 Add failing dual-App drift-guard tests in `apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts` (unprovisioned skip when both unset, half-provisioned `ci/guard-broken`, provisioned clean, customer drift non-collision so green `ops` never auto-closes customer issue, and customer PEM/JWT leak tripwire).
- [ ] 2.4 Write failing `scripts/bootstrap-customer-github-app.test.sh` (manifest render, `POST /app-manifests/<code>/conversions` mock into `0600` tmpfs, zero stdout PEM, `PATCH /app/hook/config` alignment, cleanup on exit/error).
- [ ] 2.5 Add failing optional `CUSTOMER_GITHUB_APP_PRIVATE_KEY` overlay cases (`customer_unprovisioned`, `customer_fetch_failed`, present clean overlay) to `apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh`.

## Phase 3: Customer Manifest, Terraform Webhook Secret, Tier-B Overlay & Staged Bootstrap

- [ ] 3.1 Create `apps/web-platform/infra/github-app-customer-manifest.json` (`public: false`, `/api/webhooks/github-customer`, least-privilege permissions only).
- [ ] 3.2 Add `random_id.customer_github_webhook_secret` (`byte_length = 32`) and `doppler_secret.customer_github_app_webhook_secret` (`"ghwh-${...hex}"`, `visibility = "masked"`) in `apps/web-platform/infra/github-app.tf`; add both `-target=` entries to `.github/workflows/apply-web-platform-infra.yml`; register `random_id.customer_github_webhook_secret` in `scripts/key-rotate.sh` (+ `scripts/key-rotate-workflow.test.sh`).
- [ ] 3.3 Un-ignore `!infra/github-app-customer-manifest.json` in `apps/web-platform/.dockerignore` and `COPY` it into `apps/web-platform/Dockerfile` `runner`.
- [ ] 3.4 Extend `# >>> github-app-key-overlay >>>` identically in `apps/web-platform/infra/ci-deploy.sh` and `apps/web-platform/infra/soleur-host-bootstrap.sh` to overlay optional `CUSTOMER_GITHUB_APP_PRIVATE_KEY` from `soleur-github-app/prd` cleanly without disturbing `ops` key overlay.
- [ ] 3.5 Implement `scripts/bootstrap-customer-github-app.sh` (Stage 1 manifest form; Stage 2 atomic `?code` conversion → `0600` tmpfs → `PATCH /app/hook/config` webhook-secret sync → `soleur-github-app/prd` PEM + `soleur/prd` App ID upload → `GET /app` verification → tmpfs shred) and register `scripts/bootstrap-customer-github-app.test.sh` in `scripts/test-all.sh`.

## Phase 4: Dual-App Drift Guard

- [ ] 4.1 Parameterize `createAppJwtOctokit({ appIdEnv?, privateKeyEnv? })` in `apps/web-platform/server/github/probe-octokit.ts`.
- [ ] 4.2 Refactor `apps/web-platform/server/inngest/functions/cron-github-app-drift-guard.ts` to add parameterized `DriftTarget` + `step.run("drift-check-customer", ...)`, exact-title matching (`item.title === title`, `per_page > 1`) in `handleFailureIssue`, half-provisioned fail-loud check, and full `LEAK_TRIPWIRE_*` coverage.

## Phase 5: Verification, Review & Ship

- [ ] 5.1 Run affected gates locally:
  - `npx vitest run apps/web-platform/test/github-app-manifest-parity.test.ts apps/web-platform/test/terraform-target-parity.test.ts apps/web-platform/test/server/inngest/cron-github-app-drift-guard.test.ts apps/web-platform/test/c4-code-syntax.test.ts apps/web-platform/test/c4-render.test.ts`
  - `bash apps/web-platform/infra/ci-deploy-test-06-ghcr-retirement-key-overlay.sh`
  - `bash scripts/bootstrap-customer-github-app.test.sh`
  - `bash scripts/key-rotate-workflow.test.sh`
  - `bash tests/scripts/test-infra-privileged-tier-census.sh`
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `python3 scripts/lint-infra-no-human-steps.py knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md knowledge-base/engineering/operations/runbooks/tenant-offboarding.md knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md`
- [ ] 5.2 Run `soleur:review` (including `user-impact-reviewer` and `security-sentinel`), resolve findings, archive KB artifacts in-PR (`wg-kb-artifacts-archived-in-pr`), verify CI's required `test` check on the pushed head, merge PR `#14274` (`Closes #14006`, `Ref #13980`), and verify post-merge `apply-web-platform-infra.yml` + `apply-deploy-pipeline-fix.yml` + `Web Platform Release` green.
