# Factory Orchestrator (ADR-344 Gate 1 Cloudflare Strangler Spike)

`Ref #14038` | Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md` (`status: proposed`) | Gate 1 Report: `knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md`

## Overview

Zero-dependency TypeScript Cloudflare Worker + contract verification harness validating **Gate 1** of the ADR-344 Cloudflare Strangler Split (Workflows + Durable Objects EU + Queues EU + R2 EU behind pure provider-agnostic ports in `worker/src/contracts.ts`).

> **Honesty boundary (`ADR-166`):** Gate 1 is **contract-verified offline** on deterministic in-memory Cloudflare runtime fakes (`bun test apps/factory-orchestrator/worker/`). Zero live Cloudflare resources are provisioned in Gate 1, `apps/web-platform/infra/tunnel.tf` is untouched, and `Soleur Keyward` (`ef4cdddb9aae42cb52055c99a4e8b912`) is strictly prohibited by Guard 3 (`ADR-341`). Live Cloudflare edge verification runs via `worker/scripts/live-staging-smoke.ts --live` as a **Gate 2 entry precondition** once `$5/mo` Workers Paid is authorized on the main `Soleur` account (`66d4f93f7397f196544e9fe84c3557c2`).

## Directory Layout

- `worker/package.json` — `"type": "module"`, zero runtime or dev dependencies (mirrors `apps/keyward/worker/`).
- `worker/tsconfig.json` — strict `workerd` TypeScript configuration (`lib: ["es2024", "webworker"]`, `types: []`, `erasableSyntaxOnly`, `verbatimModuleSyntax`, `exactOptionalPropertyTypes`, `noUncheckedIndexedAccess`).
- `worker/src/contracts.ts` — pure provider-agnostic ADR-344 domain ports (`OrchestratorProvider`, `OrchestratorFactory`, `RepositoryCoordinator`, `ArtifactStore`, `RunStateRepository`, `CompoundingQueue`), `SEGMENT_ID_RE`, and closed-allowlist `assertMinimalOrchestratorPayload()`.
- `worker/src/workflow.ts` — prefix-free bijective Cloudflare Workflows event codec (`_` -> `__`, `-` -> `_-`, `.` -> `-`), directional 9-field Web Crypto HMAC-SHA256 Tunnel dispatcher (`HTTP 202` + closed non-202 taxonomy), and `FactoryRunWorkflow` / `CloudflareOrchestratorAdapter`.
- `worker/src/main-guard-do.ts` — EU-pinned hibernation-safe `MainGuardDO` (internal HMAC auth inside `MainGuardDO.fetch()`, 1-row `repo_guard_state`, unchanged-heartbeat no-op suppression, lazy on-read 3-signal freshness with `alarmCalls === 0`, signed non-deadlocking `repair_lane`).
- `worker/src/merge-service.ts` — DIP `MergeService` implementing Tier 1 Merge Queue (`main-guard-admission` Check Run with advisory-safe last-check latch, active Andon `dequeuePullRequest` preserving `repair_lane`, `LOCKED`-window reconciliation) and Tier 2 direct-merge fail-closed ruleset preflight + serialized-MQ fallback.
- `worker/src/compounding-pipeline.ts` — EU-pinned Queues + R2 `ArtifactStore` with retention-class-first prefixes, linear-time pre-LLM redaction (`<=256 KB`), `$0` novelty gate, paginated trailing-`/` Art. 17 purge, and erased-tenant tombstones.
- `worker/src/metered-cogs.ts` — deterministic worst-case 3-retry Cloudflare metered COGS calculator (`G4a` unsubsidized marginal vs. `G4b` amortized fleet table + DO hibernation and Queue chunk traps).
- `worker/src/index.ts` — Worker `export default { fetch, queue }` + named exports `FactoryRunWorkflow`, `MainGuardDO`.
- `worker/scripts/probe-health.ts` — read-only, zero-network Node-erasable Check 10 health probe.
- `worker/scripts/live-staging-smoke.ts` — opt-in `--live` Gate 2 staging smoke script with strict positive allowlist.

## Scripts & Verification

```bash
# Offline unit, integration, seeded property, and Guard G1-G4 mutation tests
bun test apps/factory-orchestrator/worker/

# Strict zero-dep workerd typecheck
apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json

# Read-only Check 10 discoverability probe (/usr/bin/node compatible)
node apps/factory-orchestrator/worker/scripts/probe-health.ts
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
