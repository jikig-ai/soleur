---
branch: feat-one-shot-14038-gate2-staging-smoke
plan: knowledge-base/project/plans/2026-12-15-feat-adr-344-gate2-staging-dispatch-smoke-plan.md
issue: 14038
related: [13980, 14038, 14050, 14053, 14119, 14213]
lane: cross-domain
---

# Tasks: ADR-344 Gate 2 Staging Dispatch Origin, R2 Rule Order Fix & Live Smoke Completion

## Phase 1: Isolated Staging Dispatch Sink Worker & Multi-Target Build

- [x] **1.1** Write RED unit and integration tests in `apps/factory-orchestrator/worker/test/dispatch-sink.test.ts` covering:
  - [x] **1.1.1** Origin (`404`), path (`404`), method (`405`), and unconfigured env (`503`) fail-closed checks
  - [x] **1.1.2** `Cf-Access-Jwt-Assertion` missing / malformed / wrong `aud` / expired `exp` refusal (`401 access_assertion_invalid`, zero token echo)
  - [x] **1.1.3** Streaming 64 KiB body cap refusal (`413 payload_too_large`)
  - [x] **1.1.4** 9-field directional `worker-to-runner` HMAC-SHA256 verification (`401 invalid_signature`, `timestamp_out_of_window`, `nonce_replay` across sequential `export default.fetch` calls, no unauthenticated nonce-store pollution)
  - [x] **1.1.5** `assertMinimalOrchestratorPayload` refusal (`400` unknown key / own `"__proto__"` / header-body `opKey` & `executionEpoch` mismatch, `422` synthetic secret/PII pattern via `synthSecret`)
  - [x] **1.1.6** Valid end-to-end `dispatchStageOverTunnel()` -> `createDispatchSinkHandler()` returning HTTP `202` (`cache-control: no-store`, `outcome.kind === "accepted"`)
- [x] **1.2** Implement `apps/factory-orchestrator/worker/src/dispatch-sink.ts` (zero-dependency `workerd` TypeScript, module-scoped `DEFAULT_SINK_NONCE_STORE = new BoundedNonceStore(10_000)`, allowlisted zero-secret structured telemetry, strict fail-closed verification sequence per CTO T2).
- [x] **1.3** Update `apps/factory-orchestrator/worker/scripts/build-worker.ts` to build and `--check` both `src/cf-entrypoint.ts -> dist/index.js` and `src/dispatch-sink.ts -> dist/dispatch-sink.js`, generate `apps/factory-orchestrator/worker/dist/dispatch-sink.js`, and extend `apps/factory-orchestrator/worker/test/gate2-hardening.test.ts` to assert both bundles exist and pass `--check`.

## Phase 2: Staging Terraform v5 Root & Closed-Set HCL Guard

- [x] **2.1** Reorder `stage-manifests-90d` before `structured-evidence-90d` in `apps/factory-orchestrator/infra/storage.tf` (`cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu`) to match Cloudflare API alphabetical `id` ordering.
- [x] **2.2** Pin `soleur_zone_id = "951ce525552201ec6c696b24251abed7"`, `dispatch_sink_script_name = "soleur-factory-dispatch-sink-staging"`, and `dispatch_sink_dist_file = "${path.module}/../worker/dist/dispatch-sink.js"` in `apps/factory-orchestrator/infra/variables.tf`.
- [x] **2.3** Create `apps/factory-orchestrator/infra/dispatch-sink.tf` declaring:
  - [x] **2.3.1** `cloudflare_workers_script.factory_dispatch_sink` (3 bindings only: `DISPATCH_ORIGIN`, `ACCESS_AUD`, `FACTORY_DISPATCH_HMAC_SECRET`; `observability.logs.invocation_logs = false`; no `migrations`; no `prevent_destroy`)
  - [x] **2.3.2** `cloudflare_workers_script_subdomain.factory_dispatch_sink` (`enabled = false`, `previews_enabled = false`)
  - [x] **2.3.3** `cloudflare_workers_custom_domain.factory_dispatch_sink` (`zone_id = local.soleur_zone_id`, `hostname = local.dispatch_hostname`, `service = cloudflare_workers_script.factory_dispatch_sink.script_name`, `enabled = true`, `previews_enabled = false`, `depends_on` on Access application and policy)
- [x] **2.4** Add non-secret `dispatch_sink_script_name` and `dispatch_custom_domain_hostname` outputs to `apps/factory-orchestrator/infra/outputs.tf`.
- [x] **2.5** Update `apps/factory-orchestrator/infra/main.test.sh` closed-set HCL guard:
  - [x] **2.5.1** Check both `dist/index.js` and `dist/dispatch-sink.js` in bundle parity check
  - [x] **2.5.2** Add `cloudflare_workers_custom_domain` to `RESOURCE_TYPES`, new locals to `LOCALS_PINNED`, new outputs to `OUTPUTS`
  - [x] **2.5.3** Enforce alphabetical `id` ordering on `cloudflare_r2_bucket_lifecycle`
  - [x] **2.5.4** Enforce closed-set per-script invariants for `factory_orchestrator` and `factory_dispatch_sink` (least-privilege bindings, `invocation_logs = false`, `workers.dev` disabled on sink, `depends_on` on Access for custom domain, updated floor counters `seen_scripts == 2`, `seen_subdomains == 2`, `seen_custom_domains == 1`)
  - [x] **2.5.5** Add negative mutation self-tests `M16_r2_lifecycle_order_drift` through `M22_sink_custom_domain_missing_access_depends_on` (plus anti-vacuity 0-file floor verification)

## Phase 3: Encryption Posture Ledger, Affected-Paths & Documentation

- [x] **3.1** Add `connections[]` row (`factory-orchestrator / staging-smoke -> dispatch-staging.soleur.ai` with `min_tls_version: "1.2"`, `cert_verification: "on"`, `disclosed_as: "not-publicly-claimed"`, `pqc_kex: "classical-exception"`, and `pqc_exception` referencing `#14038`, `expires_on: "2027-03-06"`) and `soleur_endpoints[]` row (`dispatch-staging.soleur.ai`, `probe_status: "not-yet-deployed"`, `tracking_issue: "#14038"`) in `scripts/encryption-posture-ledger.json`.
- [x] **3.2** Add `apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts`, `apps/factory-orchestrator/worker/src/dispatch-sink.ts`, and `apps/factory-orchestrator/worker/src/workflow.ts` to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` in `scripts/lib/test-affected-paths.sh` so `scripts/lint-encryption-posture.test.sh` `PQC-PARITY` passes.
- [x] **3.3** Update `apps/factory-orchestrator/README.md` to document `dispatch-sink.ts`, `dist/dispatch-sink.js`, `dispatch-sink.tf`, and the alphabetical R2 lifecycle rule order invariant.

## Phase 4: Offline Verification & Affected Gates

- [x] **4.1** Run `bun test apps/factory-orchestrator/worker/` and verify all unit/integration/conformance tests pass under `no-network.ts`.
- [x] **4.2** Run `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` and `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json`.
- [x] **4.3** Run `node apps/factory-orchestrator/worker/scripts/probe-health.ts` and confirm `{"status":"ok",...}` exits 0.
- [x] **4.4** Run `bash apps/factory-orchestrator/infra/main.test.sh` and confirm `0 failed` (fmt, validate, bundle parity, HCL guard, `M1..M22`).
- [x] **4.5** Run `python3 scripts/lint-encryption-posture.py`, `bash scripts/lint-encryption-posture.test.sh`, `bash plugins/soleur/test/infra-validation-detect.test.sh`, and `bash plugins/soleur/test/c4-count-parity.test.sh`.
- [ ] **4.6** Verify CI's required checks pass on the pushed head and zero edits touch `apps/web-platform/infra/tunnel.tf`, `docs/legal/*`, `Soleur Keyward`, or the retiring legacy account.

## Phase 5: Live Apply, Smoke Verification & Gate 2 Receipt (Gated on Explicit Per-Command Go-Ahead)

- [ ] **5.1** Obtain explicit per-command go-ahead (`hr-menu-option-ack-not-prod-write-auth`) before running live `terraform plan` / `terraform apply` on `apps/factory-orchestrator/infra/`, then verify post-apply `terraform plan -detailed-exitcode` exits `0`.
- [ ] **5.2** Obtain explicit per-command go-ahead to run the negative unauthenticated edge Access probes (`GET https://dispatch-staging.soleur.ai/` -> HTTP `401` vs bypassed Worker `404`, and `POST https://dispatch-staging.soleur.ai/v1/dispatch` -> HTTP `401` with body excluding `"access_assertion_invalid"`) and `doppler run -p soleur -c dev_factory_staging -- bun apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts --live` (must return HTTP `202` `outcome.kind === "accepted"`).
- [ ] **5.3** Post Gate 2 live staging smoke receipt comments on `#14038` and `#14053` (keeping both issues OPEN for Gate 3 / `L1a`).
