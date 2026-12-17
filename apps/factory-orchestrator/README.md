# Factory Orchestrator (ADR-344 Gate 1, Gate 2 & Gate 3 Cloudflare Strangler)

`Ref #14038` | `Ref #14053` | Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md` (`status: adopting`) | Gate 1 Report: `knowledge-base/engineering/audits/2026-12-12-adr-344-gate1-cf-strangler-spike-report.md` | Gate 2 Qualification Report: `knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md`

## Overview

Zero-dependency TypeScript Cloudflare Worker, staging Cloudflare Terraform v5 (`~> 5.30`) root, and 51-scenario executable conformance harness for **Gates 1 & 2** of the ADR-344 Cloudflare Strangler Split (Workflows EU + Durable Objects EU + Queues EU + R2 EU behind pure provider-agnostic ports in `worker/src/contracts.ts`).

> **Honesty boundary (`ADR-166`):** Gate 1 offline contract verification merged in PR `#14050` (`9f262d3ed3`, `CONDITIONAL PASS`). Gate 2 live staging verification completed on `2026-12-15` (PR `#14213`, merge commit `62b339c2169f1fc774e65dacb7047785709a61d5`; `ADR-344` promoted `proposed` -> `adopting`). Gate 3 is `NOT PASSED (PARTIAL)` as of `2026-12-17` ([Gate 3 qualification report](../../knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md)): `G3-op1` is done (staging IaC applied, 32 resources, 0 drift at `847db5f7d979e083c70d20391205b9970ab3c947`) and the live staging DR + Art. 17 erasure drill (Art. 15 export not exercised) passed 7/7 against the staging dispatch sink, while the stage runner is not built (`#14326`), the `hetzner_tunnel` cutover and sink retirement are open (`#14327`), and `L1a` external-counsel clearance is open (`#14053`). The staging Worker still dispatches to the sink (`FACTORY_DISPATCH_MODE` unbound). Isolated `Soleur Keyward` (`ef4cdddb9aae42cb52055c99a4e8b912`, `ADR-341` Guard 3), `apps/web-platform/infra/tunnel.tf`, `apps/web-platform/server/inngest/`, and `docs/legal/*` remain untouched. `PA-42` remains `NOT LIVE` for customer personal data, and nothing here authorizes production customer runs.

## Directory Layout

- `worker/package.json` — `"type": "module"`, zero runtime or dev dependencies (mirrors `apps/keyward/worker/`).
- `worker/tsconfig.json` — strict `workerd` TypeScript configuration (`lib: ["es2024", "webworker"]`, `types: []`, `erasableSyntaxOnly`, `verbatimModuleSyntax`, `exactOptionalPropertyTypes`, `noUncheckedIndexedAccess`).
- `worker/src/contracts.ts` — pure provider-agnostic ADR-344 domain ports (`OrchestratorProvider`, `OrchestratorFactory`, `RepositoryCoordinator`, `ArtifactStore`, `RunStateRepository`, `CompoundingQueue`), `SEGMENT_ID_RE`, and closed-allowlist `assertMinimalOrchestratorPayload()`.
- `worker/src/workflow.ts` — prefix-free bijective Cloudflare Workflows event codec (`_` -> `__`, `-` -> `_-`, `.` -> `-`), directional 9-field Web Crypto HMAC-SHA256 Tunnel dispatcher (`HTTP 202` + closed non-202 taxonomy), and `FactoryRunWorkflow` / `CloudflareOrchestratorAdapter`.
- `worker/src/main-guard-do.ts` — EU-pinned hibernation-safe `MainGuardDO` (internal HMAC auth inside `MainGuardDO.fetch()`, 1-row `repo_guard_state`, unchanged-heartbeat no-op suppression, lazy on-read 3-signal freshness with `alarmCalls === 0`, signed non-deadlocking `repair_lane`).
- `worker/src/merge-service.ts` — DIP `MergeService` implementing Tier 1 Merge Queue (`main-guard-admission` Check Run with advisory-safe last-check latch, active Andon `dequeuePullRequest` preserving `repair_lane`, `LOCKED`-window reconciliation) and Tier 2 direct-merge fail-closed ruleset preflight + serialized-MQ fallback.
- `worker/src/compounding-pipeline.ts` — EU-pinned Queues + R2 `ArtifactStore` with retention-class-first prefixes, linear-time pre-LLM redaction (`<=256 KB`), `$0` novelty gate, paginated trailing-`/` Art. 17 purge, 30-day SHA-256 pseudonymous erased-tenant tombstones (`buildErasedTenantTombstoneKey`, fail-closed `isTenantErased`), and Art. 15 stateless cursor-paginated `exportTenantManifest()`.
- `worker/src/metered-cogs.ts` — deterministic worst-case 3-retry Cloudflare metered COGS calculator (`G4a` unsubsidized marginal vs. `G4b` amortized fleet table + DO hibernation and Queue chunk traps).
- `worker/src/index.ts` — Worker `export default { fetch, queue }` + named exports `FactoryRunWorkflow`, `MainGuardDO` (wired to optional durable cross-isolate `DurableCallbackInboxPort`), `cache-control: no-store`, Gate 2 `/health` metadata, and HMAC-authenticated `POST /v1/privacy/tenants/:tenantId/erase` & `POST /v1/privacy/tenants/:tenantId/export-manifest` endpoints (`PRIVACY_HMAC_DOMAIN`).
- `worker/src/cf-adapters.ts` — pure `workerd` runtime storage/step adapters + `DoStorageCallbackInbox` / `CallbackInboxDO` / `CloudflareDurableCallbackInboxClient` (EU-pinned cross-isolate nonce & callback dedup).
- `worker/src/telemetry.ts` — shared zero-side-effect allowlisted Sentry-compatible telemetry helpers (`buildSentryCompatibleEvent`, `createDefaultSentrySink`).
- `worker/src/cf-entrypoint.ts` — thin Cloudflare Workers runtime entrypoint (`MainGuardDOEntrypoint`, `CallbackInboxDOEntrypoint`, `FactoryRunWorkflowEntrypoint`) compiled deterministically to `worker/dist/index.js` by `worker/scripts/build-worker.ts`.
- `worker/src/dispatch-sink.ts` — isolated Gate 2 staging dispatch sink Worker (`soleur-factory-dispatch-sink-staging`, zero DO/R2/Queue bindings, compiled deterministically to `worker/dist/dispatch-sink.js`) enforcing pinned origin/path (no query)/method, `Cf-Access-Jwt-Assertion` `RS256`+`aud`/`exp`/`nbf`, 64 KiB streaming cap, 9-field directional `worker-to-runner` HMAC-SHA256 + nonce replay protection, `assertMinimalOrchestratorPayload()`, and `tenant-staging-synthetic` allowlist before returning HTTP 202.
- `worker/src/github-merge-queue-client.ts` — production GitHub App HTTP client implementing all 8 methods of `GitHubMergeQueuePort` (`redirect: "error"`, PAT refusal, HTTP 422 `LOCKED`-window classification).
- `worker/src/workflow-validator.ts` — machine-readable ADR-344 §1 reference workflow compiler, static validator, and deterministic transition evaluator.
- `worker/src/conformance-engine.ts` — provider-agnostic ADR-344 §1.5–§2.3 domain primitives (`AtomicApprovalAndIntentService`, `AtomicBudgetLedger`, `admitsRuntime()`, `EnforcedReadOnlyReviewBoundary`, `TransactionalCallbackProcessor`, `reconcileCancellation`, `verifyRunReleaseCompletion`).
- `worker/scripts/probe-health.ts` — read-only, zero-network Node-erasable Check 10 health probe.
- `worker/scripts/live-staging-smoke.ts` — opt-in `--live` Gate 2 staging smoke script with strict positive allowlist.
- `infra/` — staging Cloudflare Terraform v5 (`cloudflare ~> 5.30`) root (`main.tf`, `variables.tf`, `storage.tf`, `worker.tf`, `dispatch-sink.tf`, `access.tf`, `outputs.tf`, `tests/supabase-pin.tftest.hcl`, `.pr-plan-skip`, `.terraform.lock.hcl`, `main.test.sh`) modeled on `apps/keyward/infra/`.

## Scripts & Verification

```bash
# Offline unit, integration, hardening, 51-scenario conformance, DR, and Guard G1-G4 tests
bun test apps/factory-orchestrator/worker/

# Build & verify deterministic Cloudflare Worker ESM bundles (dist/index.js + dist/dispatch-sink.js)
bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check

# Strict zero-dep workerd typecheck
apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json

# Read-only Check 10 discoverability probe (/usr/bin/node compatible)
node apps/factory-orchestrator/worker/scripts/probe-health.ts

# Terraform v5 fmt, validate, offline mock-provider tests, bundle parity, closed-set HCL guard & negative mutation self-tests
bash apps/factory-orchestrator/infra/main.test.sh

# Gated live staging smoke (only after explicit per-command go-ahead)
# 1. Negative Access edge check: unauthenticated GET / must return 401 (bypassed sink returns 404),
#    and unauthenticated POST /v1/dispatch must return 401 without "access_assertion_invalid"
# 2. Positive smoke:
#    doppler run -p soleur -c dev_factory_staging -- bun apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts --live
# 3. Gate 3 live staging DR & privacy qualification drill:
#    doppler run -p soleur -c dev_factory_staging -- bun apps/factory-orchestrator/worker/scripts/live-staging-dr-drill.ts --live
```

## Environment Variables (Names Only — Gate 2 Staging Contract)

- `WORKER_ORIGIN` — pinned origin URL accepted by `FactoryOrchestratorWorker.fetch()`
- `DISPATCH_ORIGIN` — pinned origin URL (`https://dispatch-staging.soleur.ai`) accepted by `soleur-factory-dispatch-sink-staging` (`dispatch-sink.ts`)
- `ACCESS_AUD` — Cloudflare Access application audience tag verified against `Cf-Access-Jwt-Assertion` inside `dispatch-sink.ts`
- `CALLBACK_HMAC_SECRET` — shared HMAC-SHA256 secret for Runner-to-Worker callback verification
- `FACTORY_DISPATCH_HMAC_SECRET` — shared HMAC-SHA256 secret for Worker-to-Runner Tunnel dispatch signing (`live-staging-smoke.ts` / `workflow.ts`) and verification (`dispatch-sink.ts`)
- `MAIN_GUARD_INTERNAL_SECRET` — internal HMAC-SHA256 secret verified at Worker edge and inside `MainGuardDO.fetch()` and `CallbackInboxDO.fetch()` (never used to authenticate `/v1/privacy/*`)
- `PRIVACY_HMAC_SECRET` — dedicated optional HMAC-SHA256 secret required exclusively by `/v1/privacy/tenants/:tenantId/{erase,export-manifest}` (fails closed `503 privacy_not_configured` when unset/empty; bound on the live staging Worker by the `G3-op1` apply via `worker.tf`/`access.tf`)
- `FACTORY_SUPABASE_URL` — dev-only Supabase PostgREST origin pinned strictly to `soleur-dev` (`https://mlwiodleouzwniehynfz.supabase.co`), bound on `factory_orchestrator` (fails closed `503 run_repo_not_configured` when unbound)
- `FACTORY_SUPABASE_SERVICE_ROLE_KEY` — dev-only Supabase `service_role` credential bound as `secret_text` on `factory_orchestrator` for PostgREST RPCs
- `REPAIR_ATTESTATION_SECRET` — HMAC-SHA256 secret signing `repair_lane` lease attestations
- `CF_ACCOUNT_ID` — target Cloudflare account ID (allowlisted exclusively to `66d4f93f7397f196544e9fe84c3557c2` in `live-staging-smoke.ts`)
- `FACTORY_STAGING_DISPATCH_URL` — allowlisted staging dispatch endpoint (`https://dispatch-staging.soleur.ai/v1/dispatch`)
- `FACTORY_STAGING_ACCESS_CLIENT_ID` / `FACTORY_STAGING_ACCESS_CLIENT_SECRET` — dedicated Cloudflare Access service token for `dispatch-staging` (isolated from the production web-platform deploy trio per ADR-241 / CTO T4)
- `FACTORY_DISPATCH_MODE` — `staging_sink` (default, unbound) or `hetzner_tunnel`; no `.tf` binds it today
- `FACTORY_RUNNER_ACCESS_CLIENT_ID` / `FACTORY_RUNNER_ACCESS_CLIENT_SECRET` / `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` — dedicated runner credentials read only in `hetzner_tunnel` mode; `runner-tunnel-bridge.ts` refuses with `runner_credentials_not_configured` (503) when one is missing, empty, whitespace-padded or shorter than 32 bytes, and with `runner_credentials_reused` (503) when one equals another Worker secret; bound by `#14326`/`#14327`

## Gate 3 Runner Tunnel Cutover (Planned)

- [Gate 3 qualification report](../../knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md) — verdict `NOT PASSED (PARTIAL)`, evidence matrix, 51-row scenario applicability matrix, closeout prerequisites.
- [Runner tunnel cutover runbook](../../knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md) — not executable before `#14326` merges.
- Runner wire contract v0 (proposed): `ADR-344` §2.3.1. Golden HMAC vectors for every direction: `worker/test/fixtures/canonical-hmac-golden-vectors.json`.
- `hetzner_tunnel` mode accepts only `factory-runner-staging.soleur.ai`; `factory-runner.soleur.ai` is refused with `production_tunnel_forbidden` in every mode.

## EC-4 Privacy API Contract (`/v1/privacy/tenants/:tenantId/{erase,export-manifest}`)

- **Auth (`control-plane-to-worker`):** Signed with dedicated `PRIVACY_HMAC_SECRET` (zero fallback to `MAIN_GUARD_INTERNAL_SECRET`; returns `503 { reason: "privacy_not_configured" }` when unset) using `PRIVACY_HMAC_DOMAIN = "soleur-factory/v1/privacy"`, 9-field canonical HMAC headers (`x-soleur-timestamp`, `x-soleur-nonce`, `soleur-op-key`, `x-soleur-execution-epoch`, `x-soleur-signature`), `±300s` skew window, and isolated `"privacy"` nonce scope in `CallbackInboxDO`. Strict 16 KiB streaming cap (`413 payload_too_large`), `POST` only (`405`), no query string or dot-segment traversal (`404`), and `cache-control: no-store` on every response.
- **`POST /v1/privacy/tenants/:tenantId/erase`** (body `{}` or empty): Installs/preserves a 30-day SHA-256 pseudonymous tombstone (`v1/erased-tenants/<tenantIdHash>.tombstone`), sweeps all 3 R2 retention classes within a bounded per-call page budget (`PURGE_DEFAULT_MAX_PAGES = 200`), and returns `200 { status: "erased", tenantId, deletedCount, pagesScanned, verifiedEmpty: true, tombstoneInstalled: true, tombstoneExpiresAtIso }` or resumable `503 { status: "incomplete", reason: "art17_purge_incomplete", verifiedEmpty: false, ... }`. Installed tombstones also fail-closed block `/v1/callbacks/stage` (`410 tenant_erased`) and cancel in-flight `FactoryRunWorkflow` stage dispatches.
- **`POST /v1/privacy/tenants/:tenantId/export-manifest`** (body `{ maxItems?: 1..5000, cursor?: "v1:<classIdx>[:<r2Cursor>]" }`): Returns `200 TenantManifestExport` (`schemaVersion: "1.0"`, `tenantId`, `erased`, metadata-only `artifacts[]`, `truncated`, optional `nextCursor`). Always scans R2 even when `erased: true` so surviving objects after an incomplete `503` purge are truthfully reported.

## R2 Retention-Class-First Key Layout

Cloudflare R2 lifecycle rules match strictly on **leading prefix** (no mid-key wildcards). Keys therefore lead with the retention class:

- `v1/erased-tenants/${tenantIdHash}.tombstone` — **30-day** R2 lifecycle TTL (`erased-tenants-30d`) + runtime fail-closed `expiresAtIso` Art. 17 erasure sentinel storing SHA-256 `tenantIdHash` only (Art. 4(5) pseudonymous personal data; blocks in-flight queue resurrection)
- `v1/forensic-transcripts/${tenantId}/${projectId}/${runId}/${artifactId}.json` — **30-day** R2 lifecycle TTL (`forensic-transcripts-30d`)
- `v1/stage-manifests/${tenantId}/${projectId}/${runId}/${artifactId}.json` — **90-day** R2 lifecycle TTL (`stage-manifests-90d`)
- `v1/structured-evidence/${tenantId}/${projectId}/${runId}/${artifactId}.json` — **90-day** R2 lifecycle TTL (`structured-evidence-90d`)

## Gate 2 Staging Terraform v5 (`cloudflare ~> 5.30`) Root

The dedicated staging Terraform v5 root lives under `apps/factory-orchestrator/infra/` and targets **only** the main `Soleur` Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`) with its R2 remote state backend (`soleur-terraform-state`, key `factory-orchestrator/terraform.tfstate`, Soleur account literal endpoint). Every store is ledgered in `scripts/encryption-posture-ledger.json` and guarded by `apps/factory-orchestrator/infra/main.test.sh`:

- `main.tf` — R2 remote backend + `cloudflare ~> 5.30`, `doppler ~> 1.21`, `random ~> 3.6`.
- `variables.tf` — pinned `local.cf_account_id`, staging identifiers, provider-side `random_password` HMAC secret minting, and no-default `nullable = false` dev-only Supabase variables (`factory_supabase_url` strictly pinned to `https://mlwiodleouzwniehynfz.supabase.co` via canonical regex + positive equality `validation {}` blocks; `factory_supabase_service_role_key` `sensitive = true` with `>= 32`-char printable non-whitespace ASCII validation).
- `storage.tf` — EU-pinned `cloudflare_r2_bucket.factory_artifact_store_eu` (`jurisdiction = "eu"`, `location = "weur"`), alphabetically ordered 30d/90d `cloudflare_r2_bucket_lifecycle` (matching Cloudflare API response order for zero drift), EU-pinned `cloudflare_queue.factory_compounding_eu` + DLQ + `cloudflare_queue_consumer`.
- `worker.tf` — `cloudflare_workers_script.factory_orchestrator` deploying `worker/dist/index.js` (`compatibility_date = "2026-11-01"`, `compatibility_flags = ["fetch_redirect_error"]` required by `workerd` prior to `2026-12-22` so outbound `fetch({ redirect: "error" })` succeeds across Supabase PostgREST, tunnel dispatch, and GitHub App API calls; `MainGuardDOEntrypoint` + `CallbackInboxDOEntrypoint` SQLite DOs; `FACTORY_SUPABASE_URL` `plain_text` + `FACTORY_SUPABASE_SERVICE_ROLE_KEY` `secret_text` bindings; `invocation_logs = false`, `prevent_destroy = true`), EU-pinned `cloudflare_workflow.factory_run`, and `cloudflare_workers_script_subdomain` (`previews_enabled = false`).
- `dispatch-sink.tf` — isolated staging dispatch sink `cloudflare_workers_script.factory_dispatch_sink` deploying `worker/dist/dispatch-sink.js` (least-privilege 3 bindings only, `invocation_logs = false`, zero DO/R2/Queue/Supabase bindings), disabled `workers.dev` subdomain (`enabled = false`, `previews_enabled = false`), and `cloudflare_workers_custom_domain.factory_dispatch_sink` binding `dispatch-staging.soleur.ai` behind the Access app (`depends_on` Access app + policy).
- `access.tf` — isolated staging Access service token, policy, and application (`dispatch-staging.soleur.ai`) plus Doppler `dev_factory_staging` config/secrets (including `FACTORY_SUPABASE_URL` and `FACTORY_SUPABASE_SERVICE_ROLE_KEY` pinned to literal `project = "soleur"` without `visibility` or `ignore_changes`).
- `outputs.tf` — non-secret identifiers including `worker_script_name`, `dispatch_sink_script_name`, `dispatch_custom_domain_hostname`, `access_application_domain`, and `doppler_config` (zero `var.*` or secret-bearing outputs).
- `tests/supabase-pin.tftest.hcl` — offline `terraform test` suite (`mock_provider`, `command = plan`, synthesized gitleaks-clean fixtures) proving positive dev binding/mirror wiring, pinned `compatibility_flags = ["fetch_redirect_error"]` + `compatibility_date = "2026-11-01"` on `factory_orchestrator`, and negative rejection of production Supabase refs, `api.soleur.ai`, malformed URLs, and invalid keys.

### Staging Terraform Apply Credential Provenance & State Disclosure (Staging Only)

- **Tier-B `soleur-infra-privileged/prd` apply credentials (`ADR-241`, names only):**
  - `TF_STATE_AWS_ACCESS_KEY_ID` and `TF_STATE_AWS_SECRET_ACCESS_KEY` — read/write R2 Terraform state backend credentials mapped to `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` for `soleur-terraform-state/factory-orchestrator/terraform.tfstate` (avoids using `soleur/prd_terraform`'s read-only R2 state credentials).
  - `CF_FACTORY_API_TOKEN` — scoped main-`Soleur` (`66d4f93f7397f196544e9fe84c3557c2`) Cloudflare Account API token mapped to `TF_VAR_cf_factory_api_token` (`cf_factory_api_token`).
  - `DOPPLER_TOKEN_TF` — Doppler Terraform token mapped to `TF_VAR_doppler_token_tf` (`doppler_token_tf`) managing `soleur/dev_factory_staging`.
- **Read-only `soleur/dev` sourcing (never `soleur/prd`):** Derive `TF_VAR_factory_supabase_url` and `TF_VAR_factory_supabase_service_role_key` atomically in a single nested read-only `env -u DOPPLER_TOKEN doppler run -p soleur -c dev --preserve-env=AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY,TF_VAR_cf_factory_api_token,TF_VAR_doppler_token_tf -- ...` subshell (`TF_VAR_factory_supabase_url="$NEXT_PUBLIC_SUPABASE_URL" TF_VAR_factory_supabase_service_role_key="$SUPABASE_SERVICE_ROLE_KEY"`; zero net-new credential minting). Per `ADR-241` D6, `--preserve-env=...` ensures the outer Tier-B credentials from `soleur-infra-privileged/prd` cannot be shadowed by any same-named key in `soleur/dev`. Never source apply or Supabase inputs from `soleur/prd` or `soleur/prd_terraform`. Atomic single-config derivation binds the key to the URL pre-plan so an accidental `-c prd` flag fails the `soleur-dev` URL pin before apply even for opaque `sb_secret_...` keys (which carry no embedded project ref; for legacy JWT keys, confirm `ref == "mlwiodleouzwniehynfz"` and `role == "service_role"`). If a production `SUPABASE_SERVICE_ROLE_KEY` is ever accidentally supplied to a live apply, rotate the production key immediately rather than only re-applying Terraform (state and Doppler history retain prior values).
- **Doppler branch-config isolation & rotation:** `dev_factory_staging` is a branch config under `soleur` `environment = "dev"` — isolated from `soleur/prd` and `prd_terraform`, but inheriting from `soleur/dev` (branch configs do not isolate from their parent config). Omitting `lifecycle.ignore_changes` on `doppler_secret.factory_supabase_*` keeps `dev_factory_staging` and Worker bindings in lockstep on rotation. Production runner credentials live in a production-rooted Doppler config decided in the production-authorization PR (CTO Ruling T3), never in `dev_factory_staging`.
- **Terraform R2 state persistence:** Only the two scoped dev Supabase inputs (alongside Terraform-managed staging `random_password` secrets and the `factory_staging_dispatch` Access service token) enter `soleur-terraform-state/factory-orchestrator/terraform.tfstate` (Cloudflare R2 AES-256-GCM at rest, TLS in transit); bulk `data "doppler_secrets"` is statically disallowed (`DATA_TYPES = set()`).
- **Offline boundary (`ADR-166`):** The `compatibility_flags = ["fetch_redirect_error"]` fix (PR `#14309`) was applied to live staging and the `worker/scripts/live-staging-dr-drill.ts --live` re-run passed 7/7, including `DR-5` and `DR-7` ([receipt](https://github.com/jikig-ai/soleur/issues/14038#issuecomment-7807595409)). A later `src/` change rebuilds `dist/index.js`, so `terraform plan` shows an in-place script update on `factory_orchestrator` until a separately authorized staging apply (`hr-menu-option-ack-not-prod-write-auth`). `PA-42` remains `NOT LIVE` for customer personal data, `L1a` counsel clearance remains open under `#14053`, `docs/legal/*` remains untouched, and `#14038` and `#14053` remain **OPEN**.
