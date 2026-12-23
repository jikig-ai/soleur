---
title: "feat(infra): Cloudflare Sandbox Arm D trial harness reusing cloudflare-soleur scaffolding (#9859)"
date: 2026-12-23
slug: cf-sandbox-trial-9859
branch: feat-cf-sandbox-trial-9859
issue: 9859
lane: cross-domain
type: feat
priority: P2
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: false
---

## Overview

Implement PR 1 (the offline-verified trial harness and Terraform root) for **#9859 Arm D** — the 14-day, USD 50-capped Cloudflare Sandbox contingency trial mandated by [ADR-325](../../engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md) and the 2026-11-18 CTO ruling on `#9859`.

This harness selectively lifts the proven Cloudflare Containers lifecycle, Containers Inventory v2 orphan verification, and offline test patterns from `soleur-ai/cloudflare-soleur` while dropping its mocked Next.js webapp (`SoleurWeb`/`webui/`), public Access routes, and tool-less fixture runner. In their place, it wires a synthetic-only Cloudflare Container + outbound HTTPS interception bridge against Soleur's transport-neutral credential-broker core (`apps/web-platform/server/credential-broker/intercept.ts`, shipped dark in PR `#13848`) so PR 2 can execute the live 14-day trial and record measured results in `cf-trial-results.md` and `ADR-325`.

PR 1 spends **$0**, provisions zero live cloud resources, touches zero customer data, and changes no public or legal text.

## User-Brand Impact

- **Artifact:** The `apps/web-platform/infra/cf-sandbox-trial/` Terraform root, trial Worker outbound HTTPS interception bridge, and trial agent container image.
- **Vector:** Uncapped metered Cloudflare Container spend, accidental exposure of a public route/Access surface on `soleur.ai`, leaked operator PII (emails/IPs) into Worker logs, or a state/workflow coupling that reaches production `apps/web-platform/infra/` resources.
- **Threshold:** `single-user incident`.

## Research Insights

**Premise Validation (Phase 0.6).**
- `#9859` is OPEN (verified 2026-12-23); CTO ruling `2026-11-18` explicitly directs authoring `apps/web-platform/infra/cf-sandbox-trial/` on the R2 backend with `wrangler deploy`/`delete` `local-exec`, `max_instances` spend cap `<= $50`, criteria 1/2/3/5/9 + brainstorm must-measure probes, automatic teardown at day 14, and an `approved-not-billing` expense row.
- `#14053` comments (`2026-12-13`, `2026-12-15`) confirm **Workers Paid ($5/mo)** and **R2 Paid** are already **ACTIVE** on the main `Soleur` Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`) at `$0` incremental base subscription spend, and `apps/factory-orchestrator/infra/` already established the R2 state backend (`soleur-terraform-state`) convention on this account.
- PR `#13848` (`2026-12-10`) landed `apps/web-platform/server/credential-broker/intercept.ts`, `intercept-contract.ts`, and `test/credential-broker/conformance/` on `main`, and ADR-325's 2026-12-10 amendment added an explicit `workerd` verification obligation for Node `zlib` (`{ info: true }`, `engine.bytesWritten`, `zlib.crc32`).
- `apps/web-platform/infra/cf-sandbox-trial/` is confirmed absent on `origin/main`.
- Collision check (`collision-precheck.sh 9859`): only PR `#10533` (`feat-space-sandbox-spike-candidate`, SPACE Arm E) references `#9859`; zero collision with Arm D.

**Property List (Phase 0.6b).**
1. The trial Terraform root has a disjoint R2 state key and a negated path glob in `apply-web-platform-infra.yml` so merges touching it can never trigger or reach production `apps/web-platform/infra/`.
2. Worst-case 14-day (336h) spend is deterministically bounded at `<= $50.00` by pinned `instance_type`, `max_instances <= 2`, short `sleepAfter`, and executable Terraform + JS checks.
3. The trial Worker exposes zero public routes (`workers_dev = false`, `preview_urls = false`, no `routes`, no `r2_buckets`, no `logpush`, `invocation_logs = false`) and logs zero secrets, headers, bodies, emails, or IPs.
4. Teardown verifies zero active Container instances via Cloudflare Containers Inventory v2 (lifted from `cloudflare-soleur/src/preview-inventory.js`) rather than trusting `wrangler delete` alone.
5. The outbound interception adapter conforms to `server/credential-broker/intercept-contract.ts` (bounded memoized body read, inject-only `Authorization` replacement, `stripHeaders` removal, fail-closed on approval store fault) and probes `workerd` `zlib` support (ADR-325 Amendment 2026-12-10).
6. All guardrails verify completely offline in CI (`terraform fmt/validate/test`, static HCL/Wrangler checks, Node/Bun unit tests) before any live spend or deploy.

**Cut List (Phase 0.6b).**
- `SoleurWeb` DO + `webui/` mocked Next.js container from `cloudflare-soleur` → buys no Arm D measurement (the webapp stays in `apps/web-platform`, never inside Cloudflare) → dropped.
- Public Cloudflare Access wildcard DNS + `PreviewRegistry` multi-operator lease server from `cloudflare-soleur` → violates `#9859` no-public-route and no-operator-email guardrails → replaced by internal token-authenticated trial control endpoints + inventory orphan verifier.
- Codex CLI & FD-3 browser PTY credential shell from `cloudflare-soleur` → Arm D measures `claude` CLI + `git` + `gh` + Node/Bun `fetch` + `curl` with secrets held strictly outside the sandbox (Criterion 1) → dropped.

## Research Reconciliation — Spec vs. Codebase

| Spec / Issue `#9859` claim | Reality on `origin/main` (2026-12-23) | Plan response |
|---|---|---|
| Account Workers Paid status unverified (`#9859` 2026-11-18 comment) | Verified ACTIVE on `66d4f93f7397f196544e9fe84c3557c2` (`#14053` 2026-12-13) | Remove base subscription change from prerequisites; keep Workers/Containers-scoped token and live deploy authorization as the only PR 2 holds |
| `#9859` cites `infra/rung2-rehearsal/rehearsal.tf` | Actual path is `apps/web-platform/infra/rung2-rehearsal/rehearsal.tf` | Mirror `apps/web-platform/infra/rung2-rehearsal/` disjoint R2 key and negated path in `apply-web-platform-infra.yml` |
| `cloudflare-soleur` uses `required_version = ">= 1.12"` and `cloudflare = 5.12.0` | `infra-validation.yml` runs Terraform `1.10.5`; `apps/factory-orchestrator/infra/` uses `required_version = ">= 1.7"` | Set `required_version = ">= 1.7"` and use built-in `terraform_data` so `terraform init/validate/test` works offline on Terraform `>= 1.10` |
| `cloudflare-soleur` uses `interceptOutboundHttp` on a single internal host | Arm D requires HTTPS interception (`interceptHttps` / outbound Worker) + `workerd` `zlib` check (ADR-325 2026-12-10) | Build a dedicated outbound HTTPS interception bridge + `probeWorkerdZlib()` harness in the trial Worker |

## Reuse Map from `soleur-ai/cloudflare-soleur`

| `cloudflare-soleur` file | Reused into | Adaptation |
|---|---|---|
| `src/index.js` (`SoleurSandbox` DO) | `apps/web-platform/infra/cf-sandbox-trial/worker/src/index.mjs` | Strip PTY/demo paths; add `jurisdiction: "eu"` DO addressing, `OutboundEgressBridge`, and C1/C2/C3/C5/C9/cold-start/zlib probes |
| `src/preview-inventory.js` | `apps/web-platform/infra/cf-sandbox-trial/worker/src/inventory.mjs` | Scope strictly to `soleur-cf-sandbox-trial` container application; retain paginated `instances-v2` loop-safe fail-closed orphan detection |
| `Dockerfile` | `apps/web-platform/infra/cf-sandbox-trial/worker/Dockerfile` | Keep digest-pinned `node:22-slim` + `claude` CLI; drop Codex/Atlas demo; add `git`, `gh`, `curl`, and synthetic multi-GB workspace generator |
| `tests/preview.workerd.mjs` | `apps/web-platform/infra/cf-sandbox-trial/worker/test/trial.test.mjs` | Offline contract tests for spend cap, inventory orphan verification, `OutboundEgressBridge` adapter obligations, C1/C3/C5, and `wrangler.jsonc` guardrails |

## Files to Create

- `apps/web-platform/infra/cf-sandbox-trial/.pr-plan-skip` — excludes this root from `infra-validation.yml`'s Tier-A `plan` matrix while keeping `validate` active.
- `apps/web-platform/infra/cf-sandbox-trial/main.tf` — separate R2 state key (`web-platform/cf-sandbox-trial/terraform.tfstate`), account pin (`66d4f93f7397f196544e9fe84c3557c2`), spend-ceiling precondition (`<= $50`), and `terraform_data.trial_worker` `wrangler deploy`/`delete` `local-exec` (gated behind `enable_live_deploy`).
- `apps/web-platform/infra/cf-sandbox-trial/variables.tf` — strictly validated variables (`account_id`, `instance_type`, `max_instances`, `sleep_after`, `trial_duration_hours`, `jurisdiction`, `enable_live_deploy`, sensitive tokens).
- `apps/web-platform/infra/cf-sandbox-trial/outputs.tf` — non-sensitive budget and configuration summary outputs.
- `apps/web-platform/infra/cf-sandbox-trial/tests/trial-guardrails.tftest.hcl` — offline `terraform test` suite proving account pin, instance/TTL bounds, and `$50` spend-ceiling rejection.
- `apps/web-platform/infra/cf-sandbox-trial/main.test.sh` — offline validation gate (`terraform fmt`, `validate`, `test`, static `wrangler.jsonc` / HCL CLO guards, and JS unit tests).
- `apps/web-platform/infra/cf-sandbox-trial/worker/wrangler.jsonc` — zero-public-route Worker + `TrialSandbox` Container config (`workers_dev: false`, `preview_urls: false`, `max_instances: 2`, `invocation_logs: false`).
- `apps/web-platform/infra/cf-sandbox-trial/worker/Dockerfile` — digest-pinned synthetic trial agent container image (`claude`, `git`, `gh`, `curl`, `node`).
- `apps/web-platform/infra/cf-sandbox-trial/worker/src/spend-guard.mjs` — worst-case 14-day spend calculator matching Terraform's formula.
- `apps/web-platform/infra/cf-sandbox-trial/worker/src/inventory.mjs` — Containers Inventory v2 active-instance orphan verifier.
- `apps/web-platform/infra/cf-sandbox-trial/worker/src/egress-adapter.mjs` — transport-neutral `InterceptedRequest` adapter + synchronous approval-store client + `probeWorkerdZlib()` check.
- `apps/web-platform/infra/cf-sandbox-trial/worker/src/index.mjs` — `TrialSandbox` DO + `OutboundEgressBridge` + token-gated internal probe routes.
- `apps/web-platform/infra/cf-sandbox-trial/worker/test/trial.test.mjs` — offline Node/Bun test suite verifying all guardrails and adapter invariants.
- `.github/workflows/cf-sandbox-trial.yml` — `workflow_dispatch`-only runner (`dry_run: true` default, `teardown_only`, `confirm: RUN-CF-SANDBOX-TRIAL`, `contents: read`, disjoint `cf-sandbox-trial-state` concurrency group).
- `apps/web-platform/server/egress-adapters/cloudflare/{types,translate,handler}.ts` — transport-neutral Cloudflare outbound HTTPS adapter over `@/server/credential-broker/intercept`.
- `apps/web-platform/test/egress-adapters/cloudflare/handler.test.ts` — adapter unit tests covering capabilities, bounded memoized body read, `Host` synthesis, header stripping, and CTO T3 git-protocol fault replies.
- `apps/web-platform/test/credential-broker/conformance/harness-cloudflare.ts` — shared credential-broker conformance harness for the Cloudflare WHATWG Fetch carrier (`connect: false, sni: true, duplicateHeaders: false`, plus `emptyHeaderKeys` table-only capability for row `12k`).

## Files to Edit

- `.github/workflows/apply-web-platform-infra.yml` — add `!apps/web-platform/infra/cf-sandbox-trial/**` to `on.push.paths` so merges touching the trial root never trigger a production web-platform apply.
- `knowledge-base/operations/expenses.md` — add the `#9859` Arm D trial row under `## One-Time` with `Status = approved-not-billing` and `Amount = 50.00` ceiling.

## Implementation Phases

### Phase 1 — Disjoint Terraform Root & Spend-Cap Guardrails (PR 1)
Author `apps/web-platform/infra/cf-sandbox-trial/` (`main.tf`, `variables.tf`, `outputs.tf`, `.pr-plan-skip`, `tests/trial-guardrails.tftest.hcl`, `main.test.sh`) and add the negated path glob to `.github/workflows/apply-web-platform-infra.yml`. Confirm `terraform fmt -check`, `terraform validate`, `terraform test`, and `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` all pass offline.

### Phase 2 — Trial Worker, Outbound HTTPS Adapter, Inventory Verifier & Dockerfile (PR 1)
Lift `SoleurSandbox` lifecycle and Containers Inventory v2 orphan checks from `cloudflare-soleur`, implement `egress-adapter.mjs` (conforming to `intercept-contract.ts` + `probeWorkerdZlib()`), add the synthetic agent `Dockerfile`, and cover every invariant in `worker/test/trial.test.mjs`. Record the `approved-not-billing` row in `knowledge-base/operations/expenses.md`.

### Phase 3 — Live 14-Day Trial Execution & Evidence Record (PR 2, gated on Holds)
After the Workers/Containers-scoped token exists in Doppler and live deploy authorization is granted, run the trial workflow on synthetic data, record all criteria (C1, C2, C3, C5, C9, `workerd` `zlib`, `eu` jurisdiction, cold-start/resume, billed spend, zero-orphan inventory proof) in `cf-trial-results.md`, append `## Measured outcome — Cloudflare trial` to `ADR-325`, tear down all trial resources, and flip the expense row to `retired` with actual spend.

## Operator Holds

- Hold: Operator-reserved: Configure three scoped environment secrets on `web-platform-infra-apply` before live dispatch (PR 2 prerequisite; not needed for PR 1): `CF_SANDBOX_TRIAL_TOKEN` (Cloudflare API token scoped strictly to Workers Scripts, Containers Write, and Containers Read on account `66d4f93f7397f196544e9fe84c3557c2`; zero DNS/Zones/R2/Pages permissions) plus `SOLEUR_R2_STATE_ACCESS_KEY_ID` and `SOLEUR_R2_STATE_SECRET_ACCESS_KEY` for the disjoint R2 state key `web-platform/cf-sandbox-trial/terraform.tfstate`.
- Hold: Operator-authorizes: Live deploy (`dry_run: false`, `confirm: RUN-CF-SANDBOX-TRIAL`) of `apps/web-platform/infra/cf-sandbox-trial/` starting the 14-day / USD 50 synthetic trial clock (PR 2 only).

## Acceptance Criteria

- [ ] `bash apps/web-platform/infra/cf-sandbox-trial/main.test.sh` passes completely offline (`terraform fmt -check`, `terraform validate`, `terraform test`, static CLO/budget guards, and `worker/test/trial.test.mjs`).
- [ ] `.github/workflows/apply-web-platform-infra.yml` excludes `!apps/web-platform/infra/cf-sandbox-trial/**` after `apps/web-platform/infra/**`.
- [ ] `apps/web-platform/infra/cf-sandbox-trial/.pr-plan-skip` is non-empty and explains the Tier-A credential exclusion.
- [ ] `knowledge-base/operations/expenses.md` carries the `#9859` Arm D row with status `approved-not-billing` and passes `scripts/expenses-verify-by-check.sh`.
- [ ] `python3 scripts/lint-infra-no-human-steps.py knowledge-base/project/plans/2026-12-23-feat-cf-sandbox-trial-9859-plan.md` exits `0`.
- [ ] `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` exits `0` (zero legacy R2 endpoint references introduced).
- [ ] Zero live Cloudflare resources provisioned and `$0.00` spent during PR 1.
