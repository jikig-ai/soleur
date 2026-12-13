---
title: "ADR-344 Gate 2: Staging Cloudflare Factory Terraform v5 Root, Worker Runtime Hardening & 51-Scenario Conformance Qualification"
date: 2026-12-13
branch: feat-one-shot-14038-gate2-cf-factory-infra
issue: 14038
related: [13980, 14038, 14050, 14053]
adr: ADR-344
brand_survival_threshold: single-user incident
---

# ADR-344 Gate 2 Plan — Staging Cloudflare Factory Terraform v5 Root, Hardening & Conformance Qualification

> **Tracking scope (`Ref #14038`, `Ref #14053` — NOT `Closes #14038` / NOT `Closes #14053`):** Gate 1 merged in PR `#14050` (`9f262d3ed3`) with `CONDITIONAL PASS`. On `#14053`, `T1a` (Workers Paid + R2 Paid on `Soleur` account `66d4f93f7397f196544e9fe84c3557c2`) is verified active and `T1b` (authoring the staging Terraform v5 root and preparing live staging smoke) is approved, subject to explicit per-command go-ahead before any live `terraform apply` (`hr-menu-option-ack-not-prod-write-auth`). `L1a` (pre-Gate-3 Cloudflare DPA/DPIA-1/counsel `EC-1..EC-5`/lockstep `docs/legal/*`) remains gated before any live customer data execution; `docs/legal/*` stays untouched in this PR.

## Overview

Author the complete **Gate 2** infrastructure, worker runtime hardening, machine-readable reference workflow validator, 51-scenario executable conformance suite, and provisional DR target verification for **ADR-344**:

1. **Staging Cloudflare Terraform v5 (`~> 5.30`) root under `apps/factory-orchestrator/infra/`** modeled on `apps/keyward/infra/`:
   - `main.tf` — R2 remote backend on the Soleur account's literal endpoint (`https://66d4f93f7397f196544e9fe84c3557c2.r2.cloudflarestorage.com`, bucket `soleur-terraform-state`, key `factory-orchestrator/terraform.tfstate`, passing `r2-legacy-endpoint-shrink.test.ts` with zero legacy growth), `cloudflare ~> 5.30`, `doppler ~> 1.21`, `random ~> 3.6`.
   - `variables.tf` — `local.cf_account_id = "66d4f93f7397f196544e9fe84c3557c2"` pinned as a local (strictly refusing `Soleur Keyward` `ef4cdddb9aae42cb52055c99a4e8b912` and retiring legacy `4d5ba6f096b2686fbdd404167dd4e125`), provider-side `random_password` HMAC secret minting (`hr-tf-variable-no-operator-mint-default`).
   - `storage.tf` — EU-pinned `cloudflare_r2_bucket.factory_artifact_store_eu` (`jurisdiction = "eu"`, `location = "WEUR"`), `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu` (30d `v1/forensic-transcripts/`, 90d `v1/structured-evidence/`, 90d `v1/stage-manifests/`), EU-pinned `cloudflare_queue.factory_compounding_eu` + `cloudflare_queue.factory_compounding_dlq_eu` + `cloudflare_queue_consumer.factory_compounding_eu`.
   - `worker.tf` — `cloudflare_workers_script.factory_orchestrator` deploying compiled ESM JS from `apps/factory-orchestrator/worker/dist/index.js` with `MAIN_GUARD_DO` (SQLite DO migration `v1`), `FACTORY_WORKFLOW` (`cloudflare_workflow.factory_run`, `jurisdiction = "eu"`), `ARTIFACT_BUCKET` (EU R2), `COMPOUNDING_QUEUE` (EU Queue), `invocation_logs = false`, `lifecycle { prevent_destroy = true }`, plus `cloudflare_workers_script_subdomain` (`previews_enabled = false`).
   - `access.tf` — Dedicated staging `cloudflare_zero_trust_access_service_token`, reusable `cloudflare_zero_trust_access_policy` (`decision = "non_identity"`), `cloudflare_zero_trust_access_application` (`dispatch-staging.soleur.ai`, `session_duration = "15m"`, `service_auth_401_redirect = true`), and staging `doppler_secret` exports (strictly isolated from production `deploy.soleur.ai` trio per `ADR-241` / CTO T4; zero edits to `apps/web-platform/infra/tunnel.tf`).
   - `outputs.tf`, `.gitignore`, `.pr-plan-skip` (with `plugins/soleur/test/infra-validation-detect.test.sh` TS13b updated), `.terraform.lock.hcl` (real lockfile from `terraform init -backend=false`), and `main.test.sh` (closed-set HCL + worker-bundle guard scanner with negative mutation self-tests).
2. **Worker `workerd` runtime build & Gate 2 hardening (`apps/factory-orchestrator/worker/`)**:
   - `src/cf-entrypoint.ts` + zero-dep build script (`scripts/build-worker.ts`, producing deterministic `dist/index.js`) providing real Cloudflare `WorkflowEntrypoint` and `DurableObject` runtime adapters over our pure domain DI classes.
   - **Durable cross-isolate nonce & callback-dedup inbox** (`DurableInboxPort` + DO SQLite-backed implementation wired into `index.ts` and `MainGuardDO`, eliminating Gate 1's isolate-memory caveat).
   - **External `reconcile-by-opKey` probe on `504`/`524`/dispatch ambiguity** (`ExternalReconcilePort` wired into `FactoryRunWorkflow`, resolving `found_running | found_completed | not_found | probe_error` before waiting/retrying).
   - **Production GitHub App HTTP client** (`src/github-merge-queue-client.ts`) implementing all 8 methods of `GitHubMergeQueuePort` via GitHub App installation tokens (`hr-github-app-auth-not-pat`, zero PATs, `redirect: "error"`, HTTP 422 `LOCKED`-window classification).
   - **Empirical G4 run-profile telemetry calibration** (`calibrateRunProfileFromTelemetry()` in `src/metered-cogs.ts`) calibrating p95/worst-case run profiles from real stage telemetry samples and verifying G4a `<= 2.0%` COGS headroom.
3. **ADR-344 Gate 2 Conformance & DR Qualification**:
   - **Machine-readable reference workflow validator** (`src/workflow-validator.ts`) compiling all ADR-344 §1 wildcard `WorkflowFromMatcher` rules to concrete `(stage, status) -> (stage, status)` edges and verifying serialization, reachability, mutually exclusive predicates, exhaustive external-event handling, typed approval matching, and strict terminal closure.
   - **Executable conformance & failure-injection engine + 51-scenario suite** (`src/conformance-engine.ts` + `test/adr-344-conformance.test.ts`) implementing and verifying every single one of the **51 scenarios** in `ADR-344 §4` (Durability & Recovery 10, State-Machine & Transition Integrity 4, Security/Isolation Admission & Authorization 16, Async Compounding/Forensics/Privacy 2, Concurrency/Merge/Production Safety 12, Context & Financial Consistency 2, Portability & Continuity 5).
   - **Provisional pilot DR target verification** (`test/dr-verification.test.ts`) verifying all 7 DR targets in `ADR-344 §2.3`.
4. **Encryption Posture Ledger & CI Wiring**:
   - Register new Cloudflare v5 resource types and EU stores (`cloudflare_r2_bucket.factory_artifact_store_eu`, `factory_orchestrator.durable_objects`) in `scripts/encryption-posture-ledger.json` so `scripts/lint-encryption-posture.py` passes cleanly.
   - Update `plugins/soleur/test/infra-validation-detect.test.sh` TS13b for `apps/factory-orchestrator/infra/.pr-plan-skip`.

## Target User Impact (`hr-weigh-every-decision-against-target-user-impact`)

- **Worst the target user experiences if this fails silently or loudly:**
  - *Account misconfiguration*: provisioning onto `Soleur Keyward` (`ef4cdd...`) breaks `ADR-341` Guard 3 isolation; mitigated by hard-pinning `local.cf_account_id = "66d4f93f7397f196544e9fe84c3557c2"` and enforcing closed-set HCL guard `main.test.sh` (with negative mutations).
  - *Unverified state-machine / approval / budget / fencing bugs*: could cause duplicate deploys, double credit charges, unauthorized merges, or cross-tenant reads; mitigated by the machine-readable workflow validator, 51-scenario conformance suite, durable cross-isolate nonce/inbox dedup, and external `reconcile-by-opKey` probe.
  - *Live mutation without authorization*: avoided completely — this PR authors & validates IaC offline only and stops before any live `terraform apply` for explicit per-command operator go-ahead (`hr-menu-option-ack-not-prod-write-auth`).

## Observability (`hr-observability-as-plan-quality-gate`, `hr-observability-layer-citation`)

- **telemetry_surface**: Structured JSON allowlisted Sentry-compatible telemetry (`buildSentryCompatibleEvent` in `apps/factory-orchestrator/worker/src/index.ts`), Cloudflare Workers Logs (`observability.enabled = true`, `invocation_logs = false` in `apps/factory-orchestrator/infra/worker.tf`), and deterministic stdout health probe (`apps/factory-orchestrator/worker/scripts/probe-health.ts`).
- **failure_modes_and_layers**:
  - Terraform schema/policy drift or forbidden account ID -> caught pre-merge by CI layer (`infra-validation.yml` running `terraform fmt`, `terraform validate`, `apps/factory-orchestrator/infra/main.test.sh`) and `scripts/lint-encryption-posture.py`.
  - Worker callback auth/epoch/replay failure, `reconcile-by-opKey` probe failure, or queue/R2 refusal -> emitted to Sentry-compatible structured error/warning telemetry (`TelemetrySink` -> Cloudflare Workers Logs / Sentry layer) with zero secret/PII echo.
  - Workflow transition, approval replay, budget overage, or fencing violation -> prevented deterministically at the domain boundary and verified continuously by CI test layer (`bun test apps/factory-orchestrator/worker/`).
- **discoverability_test.command**: `node apps/factory-orchestrator/worker/scripts/probe-health.ts && bash apps/factory-orchestrator/infra/main.test.sh && python3 scripts/lint-encryption-posture.py`
- **discoverability_test.expected_signal**: `probe-health.ts` prints `{"status":"ok",...}` (exit 0); `main.test.sh` reports `0 failed` across fmt/validate/guard/mutation checks; `lint-encryption-posture.py` exits 0 (`PASS`).
- **no_ssh_guarantee**: 100% of validation, health probing, conformance testing, and staging telemetry runs without SSH or interactive host access.

## Acceptance Criteria

- [ ] **AC1 — Terraform v5 root complete & validated:** `apps/factory-orchestrator/infra/` (`main.tf`, `variables.tf`, `storage.tf`, `worker.tf`, `access.tf`, `outputs.tf`, `.gitignore`, `.pr-plan-skip`, `.terraform.lock.hcl`, `main.test.sh`) passes `terraform fmt -check -recursive`, `terraform init -backend=false && terraform validate`, and `bash apps/factory-orchestrator/infra/main.test.sh` (including negative mutation tests).
- [ ] **AC2 — Strict account, backend & encryption-posture compliance:** `r2-legacy-endpoint-shrink.test.ts` passes with zero legacy growth; `scripts/lint-encryption-posture.py` passes with every new resource type & EU store ledgered; `plugins/soleur/test/infra-validation-detect.test.sh` passes; zero edits to `apps/web-platform/infra/tunnel.tf` or `docs/legal/*`.
- [ ] **AC3 — Worker `workerd` runtime build & 4 Gate 2 hardening items:** Deterministic `dist/index.js` builds cleanly from `src/cf-entrypoint.ts`; durable cross-isolate nonce/callback-dedup inbox, external `reconcile-by-opKey` probe, GitHub App `GitHubMergeQueuePort` HTTP client, and empirical G4 telemetry calibration all implemented and unit/mutation-tested under `no-network.ts` and strict `workerd` `tsc --noEmit`.
- [ ] **AC4 — Machine-readable reference workflow validator:** `src/workflow-validator.ts` compiles and validates ADR-344 §1's full normative transition table (reachability, mutually exclusive predicates, exhaustive external events, typed approvals, terminal closure, wrong-status rejection) with negative mutation tests.
- [ ] **AC5 — 51-scenario ADR-344 §4 conformance suite & §2.3 DR verification:** `test/adr-344-conformance.test.ts` executes and passes all 51 scenarios across all 7 categories; `test/dr-verification.test.ts` executes and passes all 7 provisional pilot DR targets.
- [ ] **AC6 — No live mutation without explicit go-ahead:** Zero `terraform apply` or live Cloudflare mutations executed; exact live apply/smoke commands presented to the operator for explicit per-command go-ahead.
