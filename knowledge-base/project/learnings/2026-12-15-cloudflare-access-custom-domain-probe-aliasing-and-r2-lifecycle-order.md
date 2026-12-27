---
title: "Cloudflare Access Custom Domain Negative-Probe Aliasing, R2 Lifecycle Rule Sorting, and Worker Entrypoint Coupling"
date: 2026-12-15
category: infrastructure
tags: [cloudflare, cloudflare-access, cloudflare-r2, workers, terraform, bun-build, factory-orchestrator]
symptoms:
  - "terraform plan reports recurring cosmetic update on cloudflare_r2_bucket_lifecycle rules order"
  - "unauthenticated curl -o /dev/null -w '%{http_code}' returns 401 whether Cloudflare Access or the Worker rejected the request"
  - "isolated Worker bundle dist/dispatch-sink.js includes DEFAULT_ISOLATE_STATE and unrelated orchestrator modules"
module: Factory Orchestrator
component: apps/factory-orchestrator
problem_type: integration_issue
resolution_type: code_fix
root_cause: provider_behavior_mismatch
severity: medium
related_issues: [14038, 14053, 14213]
---

# Cloudflare Access Custom Domain Negative-Probe Aliasing, R2 Lifecycle Rule Sorting, and Worker Entrypoint Coupling

## Problem

While completing ADR-344 Gate 2 staging smoke verification for `apps/factory-orchestrator` (`#14038`, PR `#14213`), three subtle failure modes surfaced across Terraform v5, Cloudflare Access edge verification, and `Bun.build` bundling:

1. **R2 lifecycle rule order drift (`storage.tf`):** Cloudflare's R2 lifecycle API returns rules sorted alphabetically by `id` (`forensic-transcripts-30d`, `stage-manifests-90d`, `structured-evidence-90d`). Listing `structured-evidence-90d` before `stage-manifests-90d` in `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu` caused a permanent cosmetic plan diff on every `terraform plan`.
2. **Negative Access probe status-code aliasing:** An unauthenticated `curl -o /dev/null -w '%{http_code}' -X POST https://dispatch-staging.soleur.ai/v1/dispatch` probe cannot distinguish Cloudflare Access blocking at the edge (`401`) from Access being bypassed and `dispatch-sink.ts` rejecting the missing `Cf-Access-Jwt-Assertion` (`401 {"reason":"access_assertion_invalid"}`).
3. **Entrypoint-to-entrypoint bundle coupling:** Importing a pure helper (`buildSentryCompatibleEvent`) from sibling Worker entrypoint `worker/src/index.ts` pulled `cf-adapters.ts`, `compounding-pipeline.ts`, `main-guard-do.ts`, and `index.ts`'s top-level `DEFAULT_ISOLATE_STATE = createWorkerRuntimeState()` into `dist/dispatch-sink.js` because `Bun.build` cannot tree-shake top-level stateful container allocations.

## Solution

1. **Alphabetical R2 lifecycle rule ordering locked in HCL guard:** Reordered `stage-manifests-90d` before `structured-evidence-90d` in `apps/factory-orchestrator/infra/storage.tf` (verified 0 changes in live read-only `terraform plan`) and enforced exact rule IDs + alphabetical order (`rule_ids == sorted(rule_ids)`) in `apps/factory-orchestrator/infra/main.test.sh` with mutation `M16_r2_lifecycle_order_drift` swapping the two valid 90d rule blocks.
2. **Non-aliasing negative Access probe:** Pair two unauthenticated probes: `GET https://dispatch-staging.soleur.ai/` must return HTTP `401` (if Access were bypassed, `dispatch-sink.ts` returns HTTP `404 {"reason":"not_found"}`), and `POST https://dispatch-staging.soleur.ai/v1/dispatch` must return HTTP `401` with response body excluding `"access_assertion_invalid"`.
3. **Zero-side-effect leaf module for shared Worker helpers:** Extracted `buildSentryCompatibleEvent` and `createDefaultSentrySink` into `apps/factory-orchestrator/worker/src/telemetry.ts` (re-exported from `index.ts`), reducing `dist/dispatch-sink.js` to strictly `contracts.ts`, `telemetry.ts`, `workflow.ts`, and `dispatch-sink.ts`.

## Prevention

- Always sort `cloudflare_r2_bucket_lifecycle.rules` alphabetically by `id` and assert `rule_ids == sorted(rule_ids)` in the root's `main.test.sh`.
- Whenever an origin behind Cloudflare Access also returns HTTP `401`, never verify Access enforcement using only `-o /dev/null -w '%{http_code}'` on the `401`-emitting route — probe a route where the bypassed origin returns a distinct status (e.g., `GET /` -> `404`) and assert the `401` body is not the origin's error payload.
- Never import shared pure utilities from a sibling Worker entrypoint (`index.ts`); place shared helpers in a zero-side-effect leaf module (`telemetry.ts` or `contracts.ts`).
