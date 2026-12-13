# Factory Orchestrator (ADR-344 Gate 1 & Gate 2 Cloudflare Strangler)

`Ref #14038` | `Ref #14053` | Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md` (`status: proposed`) | Gate 1 Report: `knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md`

## Overview

Zero-dependency TypeScript Cloudflare Worker, staging Cloudflare Terraform v5 (`~> 5.30`) root, and 51-scenario executable conformance harness for **Gates 1 & 2** of the ADR-344 Cloudflare Strangler Split (Workflows EU + Durable Objects EU + Queues EU + R2 EU behind pure provider-agnostic ports in `worker/src/contracts.ts`).

> **Honesty boundary (`ADR-166`):** Gate 1 offline contract verification merged in PR `#14050` (`9f262d3ed3`) with `CONDITIONAL PASS`. Gate 2 authors the staging Terraform v5 root under `apps/factory-orchestrator/infra/`, compiled `workerd` runtime entrypoint (`worker/dist/index.js`), Gate 2 hardening modules, machine-readable reference workflow validator, 51-scenario `ADR-344 §4` conformance suite, and `ADR-344 §2.3` DR verification. Live `terraform apply` and `live-staging-smoke.ts --live` require explicit per-command operator go-ahead (`hr-menu-option-ack-not-prod-write-auth`) on the main `Soleur` account (`66d4f93f7397f196544e9fe84c3557c2`) — strictly never reusing isolated `Soleur Keyward` (`ef4cdddb9aae42cb52055c99a4e8b912`, `ADR-341` Guard 3). Pre-Gate-3 legal verification (`L1a`) remains gated on `#14053`; `apps/web-platform/infra/tunnel.tf` and `docs/legal/*` are untouched.

## Directory Layout

- `worker/package.json` — `"type": "module"`, zero runtime or dev dependencies (mirrors `apps/keyward/worker/`).
- `worker/tsconfig.json` — strict `workerd` TypeScript configuration (`lib: ["es2024", "webworker"]`, `types: []`, `erasableSyntaxOnly`, `verbatimModuleSyntax`, `exactOptionalPropertyTypes`, `noUncheckedIndexedAccess`).
- `worker/src/contracts.ts` — pure provider-agnostic ADR-344 domain ports (`OrchestratorProvider`, `OrchestratorFactory`, `RepositoryCoordinator`, `ArtifactStore`, `RunStateRepository`, `CompoundingQueue`), `SEGMENT_ID_RE`, and closed-allowlist `assertMinimalOrchestratorPayload()`.
- `worker/src/workflow.ts` — prefix-free bijective Cloudflare Workflows event codec (`_` -> `__`, `-` -> `_-`, `.` -> `-`), directional 9-field Web Crypto HMAC-SHA256 Tunnel dispatcher (`HTTP 202` + closed non-202 taxonomy), and `FactoryRunWorkflow` / `CloudflareOrchestratorAdapter`.
- `worker/src/main-guard-do.ts` — EU-pinned hibernation-safe `MainGuardDO` (internal HMAC auth inside `MainGuardDO.fetch()`, 1-row `repo_guard_state`, unchanged-heartbeat no-op suppression, lazy on-read 3-signal freshness with `alarmCalls === 0`, signed non-deadlocking `repair_lane`).
- `worker/src/merge-service.ts` — DIP `MergeService` implementing Tier 1 Merge Queue (`main-guard-admission` Check Run with advisory-safe last-check latch, active Andon `dequeuePullRequest` preserving `repair_lane`, `LOCKED`-window reconciliation) and Tier 2 direct-merge fail-closed ruleset preflight + serialized-MQ fallback.
- `worker/src/compounding-pipeline.ts` — EU-pinned Queues + R2 `ArtifactStore` with retention-class-first prefixes, linear-time pre-LLM redaction (`<=256 KB`), `$0` novelty gate, paginated trailing-`/` Art. 17 purge, and erased-tenant tombstones.
- `worker/src/metered-cogs.ts` — deterministic worst-case 3-retry Cloudflare metered COGS calculator (`G4a` unsubsidized marginal vs. `G4b` amortized fleet table + DO hibernation and Queue chunk traps).
- `worker/src/index.ts` — Worker `export default { fetch, queue }` + named exports `FactoryRunWorkflow`, `MainGuardDO` (wired to optional durable cross-isolate `DurableCallbackInboxPort`).
- `worker/src/cf-adapters.ts` — pure `workerd` runtime storage/step adapters + `DoStorageCallbackInbox` / `CallbackInboxDO` / `CloudflareDurableCallbackInboxClient` (EU-pinned cross-isolate nonce & callback dedup).
- `worker/src/cf-entrypoint.ts` — thin Cloudflare Workers runtime entrypoint (`MainGuardDOEntrypoint`, `CallbackInboxDOEntrypoint`, `FactoryRunWorkflowEntrypoint`) compiled deterministically to `worker/dist/index.js` by `worker/scripts/build-worker.ts`.
- `worker/src/github-merge-queue-client.ts` — production GitHub App HTTP client implementing all 8 methods of `GitHubMergeQueuePort` (`redirect: "error"`, PAT refusal, HTTP 422 `LOCKED`-window classification).
- `worker/src/workflow-validator.ts` — machine-readable ADR-344 §1 reference workflow compiler, static validator, and deterministic transition evaluator.
- `worker/src/conformance-engine.ts` — provider-agnostic ADR-344 §1.5–§2.3 domain primitives (`AtomicApprovalAndIntentService`, `AtomicBudgetLedger`, `admitsRuntime()`, `EnforcedReadOnlyReviewBoundary`, `TransactionalCallbackProcessor`, `reconcileCancellation`, `verifyRunReleaseCompletion`).
- `worker/scripts/probe-health.ts` — read-only, zero-network Node-erasable Check 10 health probe.
- `worker/scripts/live-staging-smoke.ts` — opt-in `--live` Gate 2 staging smoke script with strict positive allowlist.
- `infra/` — staging Cloudflare Terraform v5 (`cloudflare ~> 5.30`) root (`main.tf`, `variables.tf`, `storage.tf`, `worker.tf`, `access.tf`, `outputs.tf`, `.pr-plan-skip`, `.terraform.lock.hcl`, `main.test.sh`) modeled on `apps/keyward/infra/`.

## Scripts & Verification

```bash
# Offline unit, integration, hardening, 51-scenario conformance, DR, and Guard G1-G4 tests
bun test apps/factory-orchestrator/worker/

# Build & verify deterministic Cloudflare Worker ESM bundle
bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check

# Strict zero-dep workerd typecheck
apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json

# Read-only Check 10 discoverability probe (/usr/bin/node compatible)
node apps/factory-orchestrator/worker/scripts/probe-health.ts

# Terraform v5 fmt, validate, bundle parity, closed-set HCL guard & 10 negative mutation tests
bash apps/factory-orchestrator/infra/main.test.sh
```

## Environment Variables (Names Only — Gate 2 Staging Contract)

- `WORKER_ORIGIN` — pinned origin URL accepted by `FactoryOrchestratorWorker.fetch()`
- `CALLBACK_HMAC_SECRET` — shared HMAC-SHA256 secret for Runner-to-Worker callback verification
- `FACTORY_DISPATCH_HMAC_SECRET` — shared HMAC-SHA256 secret for Worker-to-Runner Tunnel dispatch signing (used by `live-staging-smoke.ts`)
- `MAIN_GUARD_INTERNAL_SECRET` — internal HMAC-SHA256 secret verified at Worker edge and inside `MainGuardDO.fetch()`
- `REPAIR_ATTESTATION_SECRET` — HMAC-SHA256 secret signing `repair_lane` lease attestations
- `CF_ACCOUNT_ID` — target Cloudflare account ID (allowlisted exclusively to `66d4f93f7397f196544e9fe84c3557c2` in `live-staging-smoke.ts`)
- `FACTORY_STAGING_DISPATCH_URL` — allowlisted staging dispatch endpoint (`https://dispatch-staging.soleur.ai/...`)
- `FACTORY_STAGING_ACCESS_CLIENT_ID` / `FACTORY_STAGING_ACCESS_CLIENT_SECRET` — dedicated Cloudflare Access service token for `dispatch-staging` (isolated from the production web-platform deploy trio per ADR-241 / CTO T4)

## R2 Retention-Class-First Key Layout

Cloudflare R2 lifecycle rules match strictly on **leading prefix** (no mid-key wildcards). Keys therefore lead with the retention class:

- `v1/forensic-transcripts/${tenantId}/${projectId}/${runId}/${artifactId}.json` — **30-day** R2 lifecycle TTL
- `v1/structured-evidence/${tenantId}/${projectId}/${runId}/${artifactId}.json` — **90-day** R2 lifecycle TTL
- `v1/stage-manifests/${tenantId}/${projectId}/${runId}/${artifactId}.json` — **90-day** R2 lifecycle TTL
- `v1/erased-tenants/${tenantId}.tombstone` — Art. 17 erasure sentinel blocking in-flight queue resurrection

## Gate 2 Terraform v5 (`cloudflare ~> 5.30`) Staging Blueprint

Per CTO Rulings T1/T2, Gate 1 intentionally commits **zero `.tf` files** under `apps/factory-orchestrator/` (unapplied `.tf` files under `apps/` would fail `scripts/lint-encryption-posture.py` R7 and trigger `infra-validation.yml`). When Gate 2 provisions the dedicated staging root on the `Soleur` account (`66d4f93f7397f196544e9fe84c3557c2`), use a separate Terraform root with `cloudflare ~> 5.30` + R2 remote backend (`soleur-terraform-state`, key `factory-orchestrator/terraform.tfstate`) and ledger every store in `scripts/encryption-posture-ledger.json` in the same PR:

```hcl
# Reference blueprint only — NOT applied in Gate 1.
terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
  }
}

resource "cloudflare_r2_bucket" "factory_artifact_store_eu" {
  account_id   = var.soleur_cf_account_id
  name         = "soleur-factory-artifacts-staging-eu"
  jurisdiction = "eu"
}

resource "cloudflare_r2_bucket_lifecycle" "factory_artifact_store_eu" {
  account_id  = var.soleur_cf_account_id
  bucket_name = cloudflare_r2_bucket.factory_artifact_store_eu.name
  rules = [
    {
      id         = "forensic-transcripts-30d"
      enabled    = true
      conditions = { prefix = "v1/forensic-transcripts/" }
      delete_objects_transition = { condition = { max_age = 2592000, type = "Age" } }
    },
    {
      id         = "structured-evidence-90d"
      enabled    = true
      conditions = { prefix = "v1/structured-evidence/" }
      delete_objects_transition = { condition = { max_age = 7776000, type = "Age" } }
    },
    {
      id         = "stage-manifests-90d"
      enabled    = true
      conditions = { prefix = "v1/stage-manifests/" }
      delete_objects_transition = { condition = { max_age = 7776000, type = "Age" } }
    },
  ]
}

resource "cloudflare_queue" "factory_compounding_eu" {
  account_id   = var.soleur_cf_account_id
  queue_name   = "soleur-factory-compounding-staging-eu"
  jurisdiction = "eu"
}
```
