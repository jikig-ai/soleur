---
title: "feat(factory-orchestrator): ADR-344 Gate 2 Staging Dispatch Origin, R2 Rule Order Fix & Live Smoke Completion"
type: feat
date: 2026-12-15
slug: feat-adr-344-gate2-staging-dispatch-smoke
branch: feat-one-shot-14038-gate2-staging-smoke
issue: 14038
related: [13980, 14038, 14050, 14053, 14119, 14213]
adr: ADR-344
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# ADR-344 Gate 2 Staging Dispatch Origin, R2 Rule Order Fix & Live Smoke Completion

> **Tracking scope (`Ref #14038`, `Ref #14053` — NOT `Closes #14038` / NOT `Closes #14053`, per `wg-use-closes-n-in-pr-body-not-title-to`):** Gate 1 merged in PR `#14050` (`9f262d3ed3`); Gate 2 staging IaC, Worker hardening, and 51-scenario conformance merged in PR `#14119` (`2a77299742`) and was live-applied on `2026-12-15` (25 resources active on `Soleur` account `66d4f93f7397f196544e9fe84c3557c2`, live `GET /health` 200, EU R2/Workflow/Queues/DOs/Access + Doppler `soleur/dev_factory_staging` live). This plan completes Gate 2 live staging smoke verification on `dispatch-staging.soleur.ai` and fixes the cosmetic R2 lifecycle rule drift. Pre-Gate-3 legal verification (`L1a`) remains gated on `#14053`; `apps/web-platform/infra/tunnel.tf`, `docs/legal/*`, `Soleur Keyward` (`ef4cdddb9aae42cb52055c99a4e8b912`), and the retiring legacy account (`4d5ba6f096b2686fbdd404167dd4e125`) remain strictly untouched.

## Enhancement Summary

**Deepened on:** 2026-12-15
**Sections enhanced:** Architecture & Technical Approach, Infrastructure (IaC), Encryption Posture, Guard Contract, Observability, SpecFlow Edge Cases, Test Scenarios, Risks & Mitigations
**Research & review agents used:** `soleur:engineering:cto` (Rule interface — binding rulings T1, T2, T3), `soleur:product:cpo` (Phase 2.5/2.6 advisory & `single-user incident` sign-off), combined SpecFlow Analyzer + `soleur:engineering:infra:terraform-architect` + `soleur:gdpr-gate` researcher, plus live `cloudflare v5.30.0` provider binary schema inspection (`terraform providers schema -json`).

### Key Improvements

1. **Binding CTO Ruling T1 (Isolated Dispatch Sink Worker):** Selected a dedicated, stateless Worker (`soleur-factory-dispatch-sink-staging` in `apps/factory-orchestrator/infra/dispatch-sink.tf`) over reusing `soleur-factory-orchestrator-staging` (eliminates trust-boundary collapse, avoids same-Worker self-fetch loopback, keeps `workers.dev` disabled via `cloudflare_workers_script_subdomain` `enabled = false, previews_enabled = false`, holds zero DO/R2/Queue/Workflow/unrelated-secret bindings, and deletes cleanly at Gate 3).
2. **Binding CTO Ruling T2 (Defense-in-Depth Auth Sequence):** Specified exact fail-closed verification order in `src/dispatch-sink.ts` — origin/path/method pinning, `Cf-Access-Jwt-Assertion` structural + `aud`/`exp` validation against `cloudflare_zero_trust_access_application.factory_staging_dispatch.aud`, streaming `readCapped(64 KiB)`, 9-field directional `worker-to-runner` HMAC-SHA256 via `verifyCanonicalHmacHeader` with module-scoped `BoundedNonceStore(10_000)`, `assertMinimalOrchestratorPayload`, and header/body `opKey` + `executionEpoch` parity before returning HTTP 202.
3. **Binding CTO Ruling T3 & `PQC-PARITY` CI Catch:** Verified exact `scripts/lint-encryption-posture.py` and `scripts/lint-encryption-posture.test.sh` (`PQC-PARITY`) requirements — `connections[]` entry requires `pqc_kex: "classical-exception"` + `pqc_exception` (because `soleur.ai` pins `min_tls_version = "1.2"`), `soleur_endpoints[]` entry starts as `probe_status: "not-yet-deployed"` with `tracking_issue: "#14038"`, AND `scripts/lib/test-affected-paths.sh` (`AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS`) must include every cited `apps/factory-orchestrator/worker/...` path so `PQC-PARITY` stays green.
4. **Live Provider Schema Pin Verification:** Extracted `cloudflare_workers_custom_domain`, `cloudflare_workers_script_subdomain`, and `cloudflare_zero_trust_access_application.aud` directly from the pinned `cloudflare v5.30.0` binary (`apps/factory-orchestrator/infra/.terraform.lock.hcl`), confirming `enabled`, `previews_enabled`, `zone_id`, and `aud` exist in `5.30.0` (while `environment` is deprecated and omitted).

### New Considerations Discovered

- Adding `cloudflare_workers_custom_domain.factory_dispatch_sink` in a dedicated `dispatch-sink.tf` prevents anchor ambiguity in `apps/factory-orchestrator/infra/main.test.sh`'s existing `M4`/`M5`/`M8`/`M13`/`M14` `replace(..., 1)` mutations on `worker.tf`.
- `cloudflare_workers_custom_domain.factory_dispatch_sink` must pin `depends_on = [cloudflare_zero_trust_access_application.factory_staging_dispatch, cloudflare_zero_trust_access_policy.factory_staging_dispatch]` so `dispatch-staging.soleur.ai` is never routable before Cloudflare Access exists.
- Live negative probe (unauthenticated `POST https://dispatch-staging.soleur.ai/v1/dispatch` without Access headers returning HTTP 401) is required after live apply to prove Cloudflare Access enforces the `non_identity` policy in front of the Workers Custom Domain.

## Overview

Complete ADR-344 Gate 2 live staging smoke verification on the main `Soleur` Cloudflare account (`66d4f93f7397f196544e9fe84c3557c2`, `soleur.ai` zone `951ce525552201ec6c696b24251abed7`):

1. **Fix cosmetic R2 lifecycle drift (`apps/factory-orchestrator/infra/storage.tf`):** Reorder `stage-manifests-90d` before `structured-evidence-90d` in `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu` to match Cloudflare R2 API alphabetical `id` ordering so `terraform plan` converges to 0 changes; lock the alphabetical ordering invariant in `apps/factory-orchestrator/infra/main.test.sh` (`M16`).
2. **Wire isolated staging dispatch origin (`dispatch-staging.soleur.ai`):** Add a minimal, stateless, zero-dependency Worker (`apps/factory-orchestrator/worker/src/dispatch-sink.ts` -> deterministic bundle `worker/dist/dispatch-sink.js`) deployed by `apps/factory-orchestrator/infra/dispatch-sink.tf` behind the live `cloudflare_zero_trust_access_application.factory_staging_dispatch` via `cloudflare_workers_custom_domain.factory_dispatch_sink`, with `workers.dev` disabled (`enabled = false`, `previews_enabled = false`), least-privilege bindings only, and strict fail-closed Access JWT + 9-field directional HMAC-SHA256 + minimal-envelope validation returning HTTP 202 Accepted.
3. **Update guards, build parity, and encryption posture ledger:** Extend `apps/factory-orchestrator/infra/main.test.sh` (closed-set HCL allowlist, per-script invariants, `M16..M22` negative mutations), `apps/factory-orchestrator/worker/scripts/build-worker.ts` (multi-target build & `--check`), `scripts/encryption-posture-ledger.json` (`connections[]` + `soleur_endpoints[]`), and `scripts/lib/test-affected-paths.sh` (`PQC-PARITY`), plus unit tests for `dispatch-sink.ts`.
4. **Stage Gate 2 live apply, smoke, and receipt commands:** Prepare the exact agent-run `terraform plan`/`terraform apply`, negative Access 401 probe, `live-staging-smoke.ts --live` HTTP 202 check, and `#14038`/`#14053` Gate 2 receipt commands behind explicit per-command go-ahead (`hr-menu-option-ack-not-prod-write-auth`).

## Stack Skills

- `soleur:typescript-node` (matched by `apps/factory-orchestrator/worker/tsconfig.json`; zero-dep strict `workerd` ESM TypeScript)

## Research Insights

### Premise Validation (Phase 0.6)

- **`#14038`:** Verified `OPEN` (`gh issue view 14038`, milestone `Phase 4: Validate + Scale`, Gate 1 merged via PR `#14050`, Gate 2 IaC/conformance merged via PR `#14119` commit `2a77299742`).
- **`#14053`:** Verified `OPEN` (`gh issue view 14053`, milestone `Post-MVP / Later`; `T1a` Workers Paid + R2 Paid verified active 2026-12-13; `T1b` approved subject to per-command go-ahead before live mutations; `L1a` pre-Gate-3 legal verification remains open and out of scope for Gate 2 staging smoke).
- **Collision pre-check (`collision-precheck.sh`):** Only hit is draft PR `#14213` (`headRefName: "feat-one-shot-14038-gate2-staging-smoke"`), which is this branch's own pipeline draft PR — zero foreign collisions.
- **Cited files on `origin/main`:** Verified `apps/factory-orchestrator/infra/{main.tf,variables.tf,storage.tf,worker.tf,access.tf,outputs.tf,main.test.sh,.terraform.lock.hcl}`, `apps/factory-orchestrator/worker/{scripts/live-staging-smoke.ts,scripts/build-worker.ts,scripts/probe-health.ts,src/cf-entrypoint.ts,src/index.ts,src/workflow.ts,src/contracts.ts}`, `scripts/encryption-posture-ledger.json` (line 91 already classifies `"cloudflare_workers_custom_domain"` in `non_store_types`), and `scripts/lib/test-affected-paths.sh`.
- **ADR corpus check:** `ADR-344` (`status: proposed`) governs the Factory Loop Orchestrator & Gate 2 qualification; `ADR-140` / `ADR-343` govern encryption posture ledgering; `ADR-241` isolates staging Access from `deploy.soleur.ai`; `ADR-341` Guard 3 isolates `Soleur Keyward`. No proposed mechanism conflicts with any rejected ADR alternative.

### Mechanism Minimality (Phase 0.6b)

**Property List:**
1. `terraform plan` on `apps/factory-orchestrator/infra/` reports zero drift on `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu`.
2. `https://dispatch-staging.soleur.ai/v1/dispatch` resolves over HTTPS behind the existing `soleur-factory-staging-dispatch` Cloudflare Access application and rejects unauthenticated requests fail-closed (HTTP 401).
3. Authenticated requests carrying a valid 9-field directional `worker-to-runner` HMAC-SHA256 signature and allowlisted `MinimalOrchestratorEnvelope` return HTTP 202 Accepted, while invalid signatures, replayed nonces, wrong methods/paths/origins, >64 KiB bodies, and unredacted/non-allowlisted payloads are rejected fail-closed.
4. `live-staging-smoke.ts --live` succeeds end-to-end (`outcome.kind === "accepted"`, `status: 202`) with `$0` incremental spend and zero edits to production `tunnel.tf`, `docs/legal/*`, `Soleur Keyward`, or the retiring legacy account.
5. Gate 2 completion evidence is recorded cleanly on `#14038` and `#14053` while keeping `L1a` gated pre-Gate-3.

**Cut List:**
- **Hetzner staging VM + `cloudflared` tunnel + `cloudflare_dns_record`** → Property 2–4 → Cut before design (CTO T1): blocked by missing `Zone:DNS:Edit` scope (`403/10000`), incurs recurring VM spend, and adds unnecessary host surface when Cloudflare Workers Custom Domains on the active Workers Paid plan covers Property 2–4 at `$0` incremental cost.
- **Live JWKS RS256 remote fetch + dedicated EU SQLite DO on the staging sink** → Property 3 → Cut (CTO T2): `workers.dev` disabled + edge Access enforcement + structural `Cf-Access-Jwt-Assertion` `aud`/`exp` check + cryptographic 9-field HMAC-SHA256 + module-scoped `BoundedNonceStore(10_000)` covers Property 3 for a synthetic, stateless, Gate-2-only sink without adding outbound JWKS egress or stateful DO migrations.

### Verified Provider Schema (`cloudflare v5.30.0`, extracted via `terraform providers schema -json`)

- `cloudflare_workers_custom_domain`: required `account_id`, `hostname`, `service`; optional/computed `zone_id`, `zone_name`, `enabled`, `previews_enabled`; deprecated `environment` (omitted); computed `id`, `cert_id`.
- `cloudflare_workers_script_subdomain`: required `account_id`, `script_name`, `enabled`; optional/computed `previews_enabled`; computed `id`.
- `cloudflare_zero_trust_access_application`: computed `aud` (Audience tag string).

### Relevant Institutional Learnings Applied

- `knowledge-base/project/learnings/2026-12-12-cloudflare-worker-redaction-isolation-and-review-fixes.md`: Hoist `DEFAULT_SINK_NONCE_STORE` at module scope in `dispatch-sink.ts` so `export default.fetch` never resets replay protection across requests; keep synthetic test secrets low-entropy (`cq-test-fixtures-synthesized-only`); typecheck non-`bun:test` helpers cleanly under strict `workerd` `tsconfig.json`.
- `knowledge-base/project/learnings/workflow-patterns/2026-07-07-agent-runs-terraform-apply-never-route-to-operator.md`: Live staging IaC provisioning and `live-staging-smoke.ts --live` are agent-executed commands gated on explicit per-command go-ahead (`hr-menu-option-ack-not-prod-write-auth`), never handed off as shell errands.
- `knowledge-base/project/learnings/integration-issues/2026-04-10-context7-terraform-provider-version-mismatch.md`: Verified every Terraform attribute directly against the installed `5.30.0` provider binary schema rather than latest docs.

## Proposed Solution & Technical Approach

### Architecture (Binding CTO Rulings T1, T2, T3)

1. **R2 Lifecycle Rule Ordering (`apps/factory-orchestrator/infra/storage.tf`):**
   - Move the `stage-manifests-90d` rule (`v1/stage-manifests/`, `max_age = 7776000`) immediately before `structured-evidence-90d` (`v1/structured-evidence/`, `max_age = 7776000`) so the HCL list order matches Cloudflare API alphabetical `id` order: `["forensic-transcripts-30d", "stage-manifests-90d", "structured-evidence-90d"]`.
   - Enforce `ids == sorted(ids)` in `apps/factory-orchestrator/infra/main.test.sh` with mutation `M16_r2_lifecycle_order_drift`.

2. **Isolated Staging Dispatch Sink Worker (`apps/factory-orchestrator/worker/src/dispatch-sink.ts`):**
   - Pure Web Standard / `workerd` TypeScript (zero `cloudflare:workers` imports, zero `node:*` imports, zero dependencies, compliant with `apps/factory-orchestrator/worker/tsconfig.json`).
   - Exports `createDispatchSinkHandler(env)` (isolated nonce store for deterministic unit tests) and `export default { fetch }` (bound to module-scoped `DEFAULT_SINK_NONCE_STORE = new BoundedNonceStore(10_000)` so replay protection persists within an isolate).
   - **Fail-closed request pipeline (exact order per CTO T2):**
     1. Parse `url = new URL(request.url)`. If `url.origin !== env.DISPATCH_ORIGIN`, return `404` `{ reason: "origin_not_found" }`.
     2. If `url.pathname !== "/v1/dispatch"`, return `404` `{ reason: "not_found" }`.
     3. If `request.method !== "POST"`, return `405` `{ reason: "method_not_allowed" }`.
     4. Verify configured secrets/config (`env.FACTORY_DISPATCH_HMAC_SECRET.length > 0 && env.ACCESS_AUD.length > 0`); if missing, return `503` `{ reason: "sink_not_configured" }`.
     5. Verify Cloudflare Access assertion header `cf-access-jwt-assertion` (non-empty, 3 base64url segments, valid UTF-8 JSON payload, `aud` equals `env.ACCESS_AUD` or is an array containing `env.ACCESS_AUD`, numeric finite `exp` with `exp * 1000 > currentNowMs`); on any failure emit allowlisted warning telemetry and return `401` `{ reason: "access_assertion_invalid" }` (never echoing the JWT).
     6. Stream-read body with `readCapped(request, MAX_ORCHESTRATOR_ENVELOPE_BYTES)` (64 KiB); on overflow return `413` `{ reason: "payload_too_large" }`.
     7. Verify 9-field directional HMAC-SHA256 via `verifyCanonicalHmacHeader({ secret: env.FACTORY_DISPATCH_HMAC_SECRET, direction: "worker-to-runner", method: "POST", path: url.pathname, timestampSec, nonce, opKey, executionEpoch, bodyBytes: read.bytes, signatureHex, nowMs: currentNowMs, nonceStore })`; on failure emit allowlisted error telemetry and return `401` `{ reason: auth.reason }`.
     8. Require non-empty `soleur-op-key`, parse JSON, validate via `assertMinimalOrchestratorPayload(parsed, "workflow", sink)` (returns `400` on unknown keys / `__proto__` / invalid segments, `413` on oversized envelope, `422` on secret/PII pattern detection), and verify header↔body parity (`cleanPayload.opKey !== undefined && cleanPayload.opKey !== opKey` -> `400`; `String(cleanPayload.executionEpoch ?? 0) !== headerEpoch` -> `400`).
     9. Return `202 Accepted` (`content-type: application/json`, `cache-control: no-store`) with `{ accepted: true, surface: "factory-dispatch-sink-staging", runId: cleanPayload.runId, opKey }`.

3. **Deterministic Multi-Target Bundle Build (`apps/factory-orchestrator/worker/scripts/build-worker.ts`):**
   - Build and `--check` both `src/cf-entrypoint.ts -> dist/index.js` and `src/dispatch-sink.ts -> dist/dispatch-sink.js` from `WORKER_ROOT` CWD so headers are byte-identical regardless of caller CWD.
   - Commit the deterministic `apps/factory-orchestrator/worker/dist/dispatch-sink.js` artifact (mirroring `dist/index.js`) so `terraform validate` and `main.test.sh` run hermetic offline checks.

4. **Staging Terraform Resources (`apps/factory-orchestrator/infra/dispatch-sink.tf`, `variables.tf`, `outputs.tf`):**
   - Pin `soleur_zone_id = "951ce525552201ec6c696b24251abed7"`, `dispatch_sink_script_name = "soleur-factory-dispatch-sink-staging"`, and `dispatch_sink_dist_file = "${path.module}/../worker/dist/dispatch-sink.js"` in `variables.tf` `locals`.
   - Create `apps/factory-orchestrator/infra/dispatch-sink.tf` containing:
     - `cloudflare_workers_script.factory_dispatch_sink` (`main_module = "dispatch-sink.js"`, `content_file = local.dispatch_sink_dist_file`, `content_sha256 = filesha256(local.dispatch_sink_dist_file)`, `compatibility_date = "2026-11-01"`, ONLY 3 bindings: `DISPATCH_ORIGIN`, `ACCESS_AUD = cloudflare_zero_trust_access_application.factory_staging_dispatch.aud`, `FACTORY_DISPATCH_HMAC_SECRET = random_password.dispatch_hmac_secret.result`; `observability = { enabled = true, logs = { enabled = true, invocation_logs = false } }`; no `migrations`, no `prevent_destroy`).
     - `cloudflare_workers_script_subdomain.factory_dispatch_sink` (`enabled = false`, `previews_enabled = false`).
     - `cloudflare_workers_custom_domain.factory_dispatch_sink` (`account_id = local.cf_account_id`, `zone_id = local.soleur_zone_id`, `hostname = local.dispatch_hostname`, `service = cloudflare_workers_script.factory_dispatch_sink.script_name`, `enabled = true`, `previews_enabled = false`, `depends_on = [cloudflare_zero_trust_access_application.factory_staging_dispatch, cloudflare_zero_trust_access_policy.factory_staging_dispatch]`).
   - Add non-secret outputs `dispatch_sink_script_name` and `dispatch_custom_domain_hostname` in `outputs.tf`.

5. **Encryption Posture Ledger & `PQC-PARITY` Wiring (`scripts/encryption-posture-ledger.json`, `scripts/lib/test-affected-paths.sh`):**
   - Add `connections[]` entry for `factory-orchestrator / staging-smoke -> dispatch-staging.soleur.ai` (`min_tls_version: "1.2"`, `cert_verification: "on"`, `disclosed_as: "not-publicly-claimed"`, `pqc_kex: "classical-exception"`, `pqc_exception` with `tracking_issue: "#14038"` and `expires_on: "2027-03-06"`).
   - Add `soleur_endpoints[]` entry for `dispatch-staging.soleur.ai` (`port: 443`, `protocol: "tls"`, `expected_kex_group: "X25519MLKEM768"`, `probe_status: "not-yet-deployed"`, `tracking_issue: "#14038"`).
   - Add `"apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts"`, `"apps/factory-orchestrator/worker/src/dispatch-sink.ts"`, and `"apps/factory-orchestrator/worker/src/workflow.ts"` to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` in `scripts/lib/test-affected-paths.sh` so `scripts/lint-encryption-posture.test.sh` `PQC-PARITY` passes cleanly.

### Implementation Phases

- **Phase 1 — Worker Dispatch Sink & Multi-Target Build (TDD RED→GREEN):**
  - Write unit & regression tests in `apps/factory-orchestrator/worker/test/dispatch-sink.test.ts` covering all 10 SpecFlow scenarios (origin/path/method refusal, missing/malformed/wrong-`aud`/expired `Cf-Access-Jwt-Assertion`, 64 KiB streaming cap, invalid HMAC / wrong direction / skew / replay across sequential `export default.fetch` calls, `__proto__` / unknown key / header-body mismatch, PII/secret 422 refusal, valid HTTP 202 acceptance).
  - Implement `apps/factory-orchestrator/worker/src/dispatch-sink.ts`.
  - Update `apps/factory-orchestrator/worker/scripts/build-worker.ts` for dual targets (`dist/index.js`, `dist/dispatch-sink.js`), generate `worker/dist/dispatch-sink.js`, and extend `apps/factory-orchestrator/worker/test/gate2-hardening.test.ts:979-990` to verify both bundles.
- **Phase 2 — Staging Terraform v5 Root & Closed-Set HCL Guard:**
  - Reorder `stage-manifests-90d` before `structured-evidence-90d` in `apps/factory-orchestrator/infra/storage.tf`.
  - Add pinned locals in `variables.tf`, create `apps/factory-orchestrator/infra/dispatch-sink.tf`, and add non-secret outputs in `outputs.tf`.
  - Refactor `apps/factory-orchestrator/infra/main.test.sh` to enforce per-script closed-set invariants (`factory_orchestrator` vs `factory_dispatch_sink`), `cloudflare_workers_custom_domain` pinning, R2 alphabetical `id` ordering, and negative mutations `M16..M22`.
- **Phase 3 — Encryption Posture Ledger, Affected-Paths & Docs:**
  - Add the `connections[]` and `soleur_endpoints[]` entries in `scripts/encryption-posture-ledger.json`.
  - Add the three cited worker paths to `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` in `scripts/lib/test-affected-paths.sh`.
  - Update `apps/factory-orchestrator/README.md` to document `dispatch-sink.ts`, `dist/dispatch-sink.js`, `dispatch-sink.tf`, and the R2 rule order invariant.
- **Phase 4 — Offline Verification Suite:**
  - Run `bun test apps/factory-orchestrator/worker/`, `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check`, `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json`, `node apps/factory-orchestrator/worker/scripts/probe-health.ts`, `bash apps/factory-orchestrator/infra/main.test.sh`, `python3 scripts/lint-encryption-posture.py`, `bash scripts/lint-encryption-posture.test.sh`, `plugins/soleur/test/infra-validation-detect.test.sh`, and `plugins/soleur/test/c4-count-parity.test.sh`.
- **Phase 5 — Live Apply, Smoke Verification & Gate 2 Receipt (Gated on Explicit Per-Command Go-Ahead):**
  - Present exact agent-run `terraform plan` / `terraform apply` command, negative unauthenticated 401 probe, `live-staging-smoke.ts --live` HTTP 202 check, and `#14038`/`#14053` receipt comment commands for explicit per-command go-ahead (`hr-menu-option-ack-not-prod-write-auth`) — never executed autonomously without that go-ahead.

## Infrastructure (IaC)

### Terraform changes

- **Root:** `apps/factory-orchestrator/infra/` (existing staging Terraform v5 root, R2 backend `soleur-terraform-state`, key `factory-orchestrator/terraform.tfstate`).
- **Providers & pins (unchanged):** `cloudflare/cloudflare ~> 5.30` (locked `5.30.0`), `DopplerHQ/doppler ~> 1.21` (locked `1.24.0`), `hashicorp/random ~> 3.6` (locked `3.9.1`).
- **Modified/new files:**
  - `apps/factory-orchestrator/infra/storage.tf` — reorder `stage-manifests-90d` before `structured-evidence-90d` in `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu`.
  - `apps/factory-orchestrator/infra/variables.tf` — pin `local.soleur_zone_id`, `local.dispatch_sink_script_name`, `local.dispatch_sink_dist_file`.
  - `apps/factory-orchestrator/infra/dispatch-sink.tf` — add `cloudflare_workers_script.factory_dispatch_sink`, `cloudflare_workers_script_subdomain.factory_dispatch_sink` (`enabled = false`, `previews_enabled = false`), `cloudflare_workers_custom_domain.factory_dispatch_sink` (`hostname = local.dispatch_hostname`, `zone_id = local.soleur_zone_id`, `enabled = true`, `previews_enabled = false`, `depends_on` on Access app & policy).
  - `apps/factory-orchestrator/infra/outputs.tf` — add non-secret `dispatch_sink_script_name` and `dispatch_custom_domain_hostname`.
- **Sensitive variables (unchanged):** `cf_factory_api_token` (loaded from `/run/user/1000/factory-orchestrator/cf-factory-api-token`) and `doppler_token_tf` (Doppler service token). No new Terraform variables or operator-minted secrets added (`hr-tf-variable-no-operator-mint-default`).

### Apply path

- **Path:** Additive serverless Terraform apply in `apps/factory-orchestrator/infra/` (`+3` new resources: sink script, disabled subdomain, custom domain; `0` replacements; `0` downtime; `0` changes on existing R2 bucket/lifecycle, Queues, Workflows, DOs, Access app, or Doppler config).
- **Blast radius:** Strictly scoped to staging hostname `dispatch-staging.soleur.ai` and new Worker `soleur-factory-dispatch-sink-staging` on account `66d4f93f7397f196544e9fe84c3557c2`. Zero changes to `apps/web-platform/infra/tunnel.tf`, `soleur.ai`, `app.soleur.ai`, `deploy.soleur.ai`, `Soleur Keyward`, or legacy account.
- **Rollback:** `terraform apply` reverting `dispatch-sink.tf` cleanly removes the stateless sink script, subdomain, and custom domain without touching `soleur-factory-orchestrator-staging` (`prevent_destroy = true`) or any EU data store.
- **Exact agent-run live commands (gated on explicit per-command go-ahead):**

```bash
# 1. Plan & apply staging root (agent-executed after explicit go-ahead)
cd apps/factory-orchestrator/infra && terraform plan -out=tfplan
cd apps/factory-orchestrator/infra && terraform apply tfplan

# 2. Post-apply idempotency check (must show 0 to add, 0 to change, 0 to destroy)
cd apps/factory-orchestrator/infra && terraform plan -detailed-exitcode

# 3. Negative Access check (proves Cloudflare Access rejected BEFORE the Worker ran:
#    GET / returns 401 from Access rather than 404 from dispatch-sink.ts, and
#    unauthenticated POST /v1/dispatch returns 401 whose body does NOT contain access_assertion_invalid)
curl -sS -o /dev/null -w 'GET_ROOT_HTTP=%{http_code}\n' https://dispatch-staging.soleur.ai/
curl -sS -w '\nPOST_DISPATCH_HTTP=%{http_code}\n' -X POST https://dispatch-staging.soleur.ai/v1/dispatch

# 4. Positive Gate 2 live staging smoke (must return outcome.kind=accepted, status=202)
doppler run -p soleur -c dev_factory_staging -- \
  bun apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts --live
```

### Host fan-out

- Not applicable: zero Hetzner hosts, zero `terraform_data` SSH provisioners, zero `apps/web-platform/infra/` edits.

### Distinctness / drift safeguards

- `local.cf_account_id` stays pinned to `66d4f93f7397f196544e9fe84c3557c2` and `local.soleur_zone_id` pinned to `951ce525552201ec6c696b24251abed7`; `main.test.sh` blocks any forbidden production hostname (`deploy.soleur.ai`, `app.soleur.ai`, etc.) and any Keyward/legacy account ID.
- `storage.tf` alphabetical `id` ordering is enforced by `main.test.sh` (`M16`) to prevent recurring cosmetic lifecycle plan drift.
- `cloudflare_workers_script.factory_dispatch_sink` omits `prevent_destroy` intentionally (zero persistent state) while `cloudflare_workers_script.factory_orchestrator` and `cloudflare_r2_bucket.factory_artifact_store_eu` retain `lifecycle { prevent_destroy = true }`.
- State remains encrypted at rest in `soleur-terraform-state` R2 (`factory-orchestrator/terraform.tfstate`).

### Vendor-tier reality check

- `Workers Paid` ($5/mo) and `R2 Paid` are already **ACTIVE** on `Soleur` account `66d4f93f7397f196544e9fe84c3557c2` (verified `2026-12-13` on `#14053` `T1a`). Workers Custom Domains carry `$0` additional subscription fee.
- **Apply-time token scope caveat (CTO T3):** `CF_FACTORY_API_TOKEN` returned `200` on `GET /accounts/.../workers/domains` and `GET /zones/951ce525552201ec6c696b24251abed7/workers/routes`, and `403/10000` on `GET /zones/.../dns_records`. Cloudflare API docs list `Workers Scripts: Write` for `PUT /accounts/.../workers/domains`, but if live apply returns `403/10000`, apply stops fail-closed (sink unreachable on both `workers.dev` and custom domain) and surfaces a single narrow scope addition (`Zone: DNS: Edit` strictly scoped to zone `soleur.ai` `951ce525552201ec6c696b24251abed7`) before retrying idempotent apply.

## User-Brand Impact

- **If this lands broken, the user experiences:**
  1. *Primary-domain or production tunnel disruption:* A misconfigured `cloudflare_workers_custom_domain` or DNS mutation on `soleur.ai` colliding with `soleur.ai`, `app.soleur.ai`, or `deploy.soleur.ai` would disrupt Segment B beta intake or live founder approval/deploy flows.
  2. *Cross-product account contamination:* Targeting `Soleur Keyward` (`ef4cdddb9aae42cb52055c99a4e8b912`) or the retiring legacy account (`4d5ba6f096b2686fbdd404167dd4e125`) would breach `ADR-341` Guard 3 isolation.
  3. *False-positive Gate 2 certification:* A staging sink returning unconditional `202` without enforcing Access assertion, 9-field HMAC-SHA256, and minimal-envelope validation would certify a defective dispatch boundary ahead of Gate 3.
- **If this leaks, the user's [data / workflow / money] is exposed via:**
  1. *Unauthenticated `*.soleur.ai` endpoint / metered-billing abuse:* Leaving `workers.dev` enabled or bypassing Access + HMAC on `dispatch-staging.soleur.ai` would expose a `soleur.ai` subdomain to external probing or Cloudflare Workers billing abuse (zero customer data exists on this staging sink — zero DO/R2/Queue/prod bindings and synthetic smoke envelopes only; live customer workloads stay blocked on `L1a` / `#14053`).
  2. *Staging credential leak or token reuse:* Echoing `FACTORY_DISPATCH_HMAC_SECRET` or `FACTORY_STAGING_ACCESS_CLIENT_SECRET` in logs/responses/outputs, or reusing production `deploy.soleur.ai` Access credentials (`ADR-241`), would create a lateral-movement vector toward founder deployment workflows.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Inherited from `ADR-344` and the Gate 2 infra plan (`apps/factory-orchestrator/infra/` touches Cloudflare credentials and binds a live subdomain on `soleur.ai`); CPO sign-off obtained (`APPROVED WITH CONDITIONS CPO-1..CPO-6`), and review will invoke `soleur:engineering:review:user-impact-reviewer`.

## Observability

```yaml
liveness_signal:
  what: "Factory Orchestrator Worker GET /health JSON probe (status=ok) + offline closed-set HCL guard & dual-bundle parity + post-apply dispatch-staging.soleur.ai HTTP 401/202 smoke receipt"
  cadence: "per-PR CI (infra-validation.yml & worker bun test) + on-demand Gate 2 live smoke"
  alert_target: "CI required checks on jikig-ai/soleur + #14038/#14053 Gate 2 receipt + scheduled-terraform-drift.yml PQC probe (soleur_endpoints[])"
  configured_in: "apps/factory-orchestrator/worker/scripts/probe-health.ts, apps/factory-orchestrator/infra/main.test.sh, scripts/encryption-posture-ledger.json"

error_reporting:
  destination: "Cloudflare Workers Logs structured JSON (buildSentryCompatibleEvent allowlist; invocation_logs=false on both Workers; zero secret/PII echo)"
  fail_loud: "HTTP 401 (access_assertion_invalid / invalid_signature / timestamp_out_of_window / nonce_replay), 400 (invalid_envelope_value / unknown_envelope_field_refused / prototype_pollution_refused), 404 (origin_not_found / not_found), 405 (method_not_allowed), 413 (payload_too_large), 422 (unredacted_payload_refused); live-staging-smoke.ts exits 1 on any non-202 outcome"

failure_modes:
  - mode: "R2 lifecycle rule order drift causes recurring non-zero terraform plan"
    detection: "apps/factory-orchestrator/infra/main.test.sh alphabetical id assertion (M16) + post-apply terraform plan -detailed-exitcode"
    alert_route: "CI infra-validation.yml failure on PR"
  - mode: "Staging dispatch sink exposed on workers.dev or missing Cloudflare Access depends_on"
    detection: "apps/factory-orchestrator/infra/main.test.sh closed-set HCL guard (M17, M18, M22) + post-apply unauthenticated GET / HTTP 401 & POST /v1/dispatch non-worker-body HTTP 401 negative probes"
    alert_route: "CI infra-validation.yml failure + live smoke abort"
  - mode: "Unauthorized secret/store binding or invocation_logs=true added to staging dispatch sink"
    detection: "apps/factory-orchestrator/infra/main.test.sh per-script least-privilege guard (M19, M21)"
    alert_route: "CI infra-validation.yml failure on PR"
  - mode: "CF_FACTORY_API_TOKEN returns 403/10000 on PUT /accounts/.../workers/domains during live apply"
    detection: "terraform apply fails closed before routing dispatch-staging.soleur.ai; sink remains unreachable on workers.dev and custom domain"
    alert_route: "Immediate agent stop + narrow Zone:DNS:Edit (soleur.ai only) token update request"
  - mode: "Encryption ledger enforced_at paths drift from test-affected-paths.sh coverage"
    detection: "scripts/lint-encryption-posture.py + scripts/lint-encryption-posture.test.sh PQC-PARITY check"
    alert_route: "CI required test check failure on PR"

logs:
  where: "Cloudflare Workers Logs for soleur-factory-orchestrator-staging and soleur-factory-dispatch-sink-staging (invocation_logs=false; allowlisted JSON events only)"
  retention: "Cloudflare Workers Logs default retention (ephemeral staging telemetry; zero customer PII or secrets emitted)"

discoverability_test:
  command: node apps/factory-orchestrator/worker/scripts/probe-health.ts
  expected_output: '"status":"ok"'
```

## Encryption Posture

```yaml
at_rest:
  - store: cloudflare_r2_bucket.factory_artifact_store_eu
    mechanism: provider-managed:Cloudflare-R2-SOC2-Type-II
    evidence: "apps/factory-orchestrator/infra/storage.tf resource \"cloudflare_r2_bucket\" \"factory_artifact_store_eu\" (jurisdiction=\"eu\", location=\"weur\") + 30d/90d lifecycle rules; Cloudflare Trust Hub SOC 2 Type II (https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved_on 2026-12-13); unchanged store, lifecycle rules reordered alphabetically only"
    defends_against: "physical-media compromise of retired or seized Cloudflare disks holding EU R2 staging artifacts"
    does_not_defend: "a leaked R2/Workers API token, an application-layer read via the bound Worker, or Cloudflare US corporate importer Chapter V posture (pre-Gate-3 L1a tracked on #14053)"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:provider-managed at-rest encryption; SOC 2 Type II report is NDA-gated"
  - store: factory_orchestrator.durable_objects
    mechanism: provider-managed:Cloudflare-Durable-Objects-LUKS-AES-256
    evidence: "apps/factory-orchestrator/infra/worker.tf new_sqlite_classes (MainGuardDOEntrypoint, CallbackInboxDOEntrypoint) pinned to EU jurisdiction; https://developers.cloudflare.com/durable-objects/reference/data-security/ (retrieved_on 2026-12-13); unchanged store, zero DO bindings on new staging dispatch sink"
    defends_against: "physical-media compromise of retired or seized Cloudflare disks holding Durable Object SQLite storage"
    does_not_defend: "a compromised Worker deployment, a leaked Workers Scripts Write API token, or Cloudflare as edge operator"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:Cloudflare exposes no at-rest attestation API for Durable Object storage"

in_transit:
  - connection: "factory-orchestrator / staging-smoke -> dispatch-staging.soleur.ai"
    enforced_at: "apps/factory-orchestrator/infra/dispatch-sink.tf, apps/factory-orchestrator/infra/access.tf, apps/web-platform/infra/cloudflare-settings.tf, apps/factory-orchestrator/worker/src/workflow.ts, apps/factory-orchestrator/worker/src/dispatch-sink.ts, apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts"
    tls: "https / TLS 1.2+ at Cloudflare edge (soleur.ai zone min_tls_version=1.2, tls_1_3=on, zero_rtt=off); Bun/workerd fetch negotiates TLS 1.3 with X25519MLKEM768 by default; Cloudflare Access service-token + 9-field directional HMAC-SHA256"
    cert_verification: on
    does_not_defend: "Cloudflare edge TLS termination (Cloudflare inspects plaintext before Access and Worker execution), a leaked FACTORY_STAGING_ACCESS_CLIENT_SECRET + FACTORY_DISPATCH_HMAC_SECRET pair, classical TLS 1.2 fallback on soleur.ai, or cross-isolate nonce replay within the 300s window on the stateless Gate 2 staging sink"
    disclosed_as: not-publicly-claimed
```

*(Note: `scripts/encryption-posture-ledger.json` carries the corresponding `pqc_kex: "classical-exception"` + `pqc_exception` (`tracking_issue: "#14038"`, `expires_on: "2027-03-06"`) required by `scripts/lint-encryption-posture.py` ADR-343 Guard 1 for `min_tls_version: "1.2"`.)*

## Architecture Decision (ADR/C4)

### ADR

- **No new ADR or ADR amendment required:** This plan implements the Gate 2 staging smoke verification already authorized under `ADR-344` (`status: proposed`, `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`) without altering `ADR-344`'s architecture, five-layer authority model, or Gate 3 Hetzner runner target. The temporary `soleur-factory-dispatch-sink-staging` Worker is a Gate 2 test harness fixture replaced by the real Hetzner runner tunnel at Gate 3.

### C4 views

- **No C4 impact (verified against all three C4 model files + parity gate):**
  - Read `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, and `spec.c4` in full.
  - **External human actors checked:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — none change; no end user or new external human actor interacts with `dispatch-staging.soleur.ai` (strictly internal Gate 2 synthetic smoke).
  - **External systems / vendors checked:** `cloudflare` and `doppler` are already modeled in `model.c4` and included in `views.c4` (`context` and `containers`); no new vendor is introduced.
  - **Containers / data stores checked:** `ADR-344` (`status: proposed`) Gate 1/2 staging spike resources under `apps/factory-orchestrator/` are intentionally not modeled in production C4 diagrams yet (verified zero `factory-orchestrator` / `dispatch-staging` elements in `model.c4` across PR `#14050` and PR `#14119`), and this plan adds only a disposable Gate 2 staging smoke Worker retired at Gate 3.
  - **Actor↔surface access relationships checked:** Zero changes to existing production access relationships (`apps/web-platform/` and `tunnel.tf` untouched).
  - **Derived-cardinality gate verified green:** `bash plugins/soleur/test/c4-count-parity.test.sh` ran cleanly (`Passed: 13, Failed: 0`).

## Guard Contract

### Guard 1 — Factory Orchestrator Closed-Set HCL, Dual-Script Isolation & R2 Rule-Order Guard (`apps/factory-orchestrator/infra/main.test.sh`)

**Property.** No Terraform file under `apps/factory-orchestrator/infra/` may declare an unallowlisted resource/local/output, enable `workers.dev` or preview routing on the staging dispatch sink, omit Cloudflare Access `depends_on` or `invocation_logs = false`, bind unauthorized secrets/stores to the dispatch sink, or emit out-of-order R2 lifecycle rules.

**Assembly.** Every `*.tf` file under `apps/factory-orchestrator/infra/` (excluding `.terraform/`) flows through the single Python AST scanner `guard_hcl()` in `apps/factory-orchestrator/infra/main.test.sh`, which parses all top-level blocks into `local_defs`, `backends`, and `resources`, enforces the closed sets (`RESOURCE_TYPES`, `LOCALS_PINNED`, `OUTPUTS`, `VARIABLES`, `PROVIDERS`, `DATA_TYPES`), dispatches per-script invariants over the closed set `{"factory_orchestrator", "factory_dispatch_sink"}` for both `cloudflare_workers_script` and `cloudflare_workers_script_subdomain`, validates `cloudflare_workers_custom_domain.factory_dispatch_sink`, checks alphabetical `id` order on `cloudflare_r2_bucket_lifecycle`, and asserts exact resource-count floors (`seen_scripts == 2`, `seen_subdomains == 2`, `seen_custom_domains == 1`, `seen_buckets == 1`, `seen_lifecycles == 1`, `seen_queues == 2`, `seen_workflows == 1`, `seen_access_apps == 1`). Additionally, step 2 of `main.test.sh` runs `build-worker.ts --check` over all entries in the closed `TARGETS` array (`dist/index.js` and `dist/dispatch-sink.js`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reorder `structured-evidence-90d` before `stage-manifests-90d` in `apps/factory-orchestrator/infra/storage.tf` (`M16_r2_lifecycle_order_drift`) | RED |
| 2 | Delete all `.tf` files in sandbox copy so scanner encounters 0 files (guard self-dispatch / anti-vacuity floor `floor: scanned 0 .tf files`) | RED |
| 3 | Add a second compliant-looking `cloudflare_workers_script` or `cloudflare_workers_custom_domain` after the valid first one (floor mismatch + closed-set resource name check) | RED |
| 4 | Flip `enabled = false` to `enabled = true` on `cloudflare_workers_script_subdomain.factory_dispatch_sink` (`M17_sink_workers_dev_enabled`) | RED |
| 5 | Flip `previews_enabled = false` to `previews_enabled = true` on `cloudflare_workers_custom_domain.factory_dispatch_sink` (`M18_sink_custom_domain_previews_enabled`) | RED |
| 6 | Flip `invocation_logs = false` to `invocation_logs = true` on `cloudflare_workers_script.factory_dispatch_sink` (`M19_sink_invocation_logs_on`) | RED |
| 7 | Mutate `soleur_zone_id` in `apps/factory-orchestrator/infra/variables.tf` (`M20_sink_wrong_zone_id`) | RED |
| 8 | Inject an unauthorized binding (`ARTIFACT_BUCKET` or `CALLBACK_HMAC_SECRET`) into `cloudflare_workers_script.factory_dispatch_sink` (`M21_sink_unauthorized_binding`) | RED |
| 9 | Remove `depends_on` referencing `cloudflare_zero_trust_access_application.factory_staging_dispatch` from `cloudflare_workers_custom_domain.factory_dispatch_sink` (`M22_sink_custom_domain_missing_access_depends_on`) | RED |

### Guard 2 — Staging Dispatch Sink Fail-Closed Request & Auth Guard (`apps/factory-orchestrator/worker/src/dispatch-sink.ts`)

**Property.** Every request reaching `soleur-factory-dispatch-sink-staging` MUST fail closed (non-2xx) unless it targets the exact pinned `DISPATCH_ORIGIN` + `POST /v1/dispatch`, carries a well-formed unexpired `Cf-Access-Jwt-Assertion` matching `ACCESS_AUD`, fits within 64 KiB, passes 9-field directional `worker-to-runner` HMAC-SHA256 verification with an unseen nonce, and passes `assertMinimalOrchestratorPayload` plus header/body `opKey` and `executionEpoch` parity.

**Assembly.** All HTTP requests enter through the single chokepoint `buildDispatchSinkHandler(env, nonceStore).fetch(request)` in `apps/factory-orchestrator/worker/src/dispatch-sink.ts` (invoked by both `export default.fetch` with module-scoped `DEFAULT_SINK_NONCE_STORE` and `createDispatchSinkHandler` in tests). No alternate route or bypass branch exists.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Omit or tamper `Cf-Access-Jwt-Assertion` (missing header, wrong `aud`, or expired `exp`) on an otherwise valid signed request | RED (HTTP 401 `access_assertion_invalid`) |
| 2 | Bypass or no-op the guard by sending a request with a valid Access JWT and an invalid HMAC signature or `runner-to-worker` direction | RED (HTTP 401 `invalid_signature`) |
| 3 | Send a second valid request reusing the first request's nonce against `export default.fetch` (verifies cross-call state persistence, not per-request store reset) | RED (HTTP 401 `nonce_replay`) |
| 4 | Send a signed envelope containing an unknown field, own `"__proto__"` key, or synthetic secret/email value | RED (HTTP 400 / 422) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "(1) fix the cosmetic R2 lifecycle rule order in apps/factory-orchestrator/infra/storage.tf (stage-manifests-90d before structured-evidence-90d) so terraform plan is 0 changes" | Phase 2 (`storage.tf` reorder + `main.test.sh` `M16`) | mapped |
| 2 | "(2) plan and wire an isolated staging dispatch origin/DNS route for dispatch-staging.soleur.ai so live-staging-smoke.ts --live returns HTTP 202 accepted" | Phase 1 (`dispatch-sink.ts`, `build-worker.ts`, `dist/dispatch-sink.js`, `dispatch-sink.test.ts`), Phase 2 (`dispatch-sink.tf`, `variables.tf`, `outputs.tf`, `main.test.sh`), Phase 3 (`encryption-posture-ledger.json`, `test-affected-paths.sh`, `README.md`) | mapped |
| 3 | "(3) record the Gate 2 receipt on #14038 and #14053" | Phase 5 (staged Gate 2 live apply, smoke verification, and `#14038`/`#14053` receipt commands gated on per-command go-ahead) | mapped |
| 4 | "Do NOT touch apps/web-platform/infra/tunnel.tf, docs/legal/*, Soleur Keyward (ef4cdddb9aae42cb52055c99a4e8b912), or the retiring legacy account (4d5ba6f096b2686fbdd404167dd4e125)" | Guard 1 (`main.test.sh` forbidden-string & closed-set scanner) + AC5 | mapped |
| 5 | "Check whether ... main.test.sh, scripts/encryption-posture-ledger.json, scripts/lint-encryption-posture.py, plugins/soleur/test/infra-validation-detect.test.sh, or any other repo guards need updating" | Phase 2 (`main.test.sh`) + Phase 3 (`encryption-posture-ledger.json`, `test-affected-paths.sh`) + Phase 4 verification | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/factory-orchestrator/infra/storage.tf` | "(1) fix the cosmetic R2 lifecycle rule order in apps/factory-orchestrator/infra/storage.tf (stage-manifests-90d before structured-evidence-90d) so terraform plan is 0 changes" | asked |
| `apps/factory-orchestrator/worker/src/dispatch-sink.ts` + `worker/dist/dispatch-sink.js` + `worker/test/dispatch-sink.test.ts` | "(2) plan and wire an isolated staging dispatch origin/DNS route for dispatch-staging.soleur.ai so live-staging-smoke.ts --live returns HTTP 202 accepted" | asked |
| `apps/factory-orchestrator/worker/scripts/build-worker.ts` + `worker/test/gate2-hardening.test.ts` | ask 2 ("isolated staging dispatch origin/DNS route") | inferred — justification: deterministic bundle compilation and `--check` parity in `main.test.sh` and `gate2-hardening.test.ts` must cover both Worker entrypoints (`dist/index.js` and `dist/dispatch-sink.js`) or Terraform `filesha256()` and CI drift checks fail |
| `apps/factory-orchestrator/infra/dispatch-sink.tf` + `variables.tf` + `outputs.tf` | ask 2 ("isolated staging dispatch origin/DNS route for dispatch-staging.soleur.ai") | asked |
| `apps/factory-orchestrator/infra/main.test.sh` | "check if apps/factory-orchestrator/infra/main.test.sh ... or any other repo guards need updating" | asked |
| `scripts/encryption-posture-ledger.json` | "check if ... scripts/encryption-posture-ledger.json, scripts/lint-encryption-posture.py ... need updating" | asked |
| `scripts/lib/test-affected-paths.sh` | ask 5 ("or any other repo guards need updating") | inferred — justification: `scripts/lint-encryption-posture.test.sh:4031-4062` (`PQC-PARITY`) mechanically fails CI if any path cited in `connections[].enforced_at` is absent from `AFFECTED_SCRIPTS_LINT_ENCRYPTION_POSTURE_PATHS` |
| `apps/factory-orchestrator/README.md` | ask 2 & ask 5 | inferred — justification: keeps subsystem layout and verification commands accurate alongside the new `dispatch-sink.ts`/`dispatch-sink.tf` files |

### Split Assessment

- Subsystems touched: 2 — `apps/factory-orchestrator`, `scripts`
- Planned files: 12 | Estimated changed lines: ~480
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 — R2 lifecycle rule order converged & locked:** `apps/factory-orchestrator/infra/storage.tf` declares `cloudflare_r2_bucket_lifecycle.factory_artifact_store_eu` rules in alphabetical `id` order (`forensic-transcripts-30d`, `stage-manifests-90d`, `structured-evidence-90d`), and `apps/factory-orchestrator/infra/main.test.sh` enforces alphabetical `id` order with negative mutation `M16_r2_lifecycle_order_drift`.
- [ ] **AC2 — Isolated staging dispatch sink Worker (`dispatch-sink.ts`):** `apps/factory-orchestrator/worker/src/dispatch-sink.ts` enforces origin/path/method pinning, `Cf-Access-Jwt-Assertion` structural + `aud`/`exp` validation, 64 KiB streaming body cap, 9-field directional `worker-to-runner` HMAC-SHA256 verification with module-scoped `BoundedNonceStore(10_000)`, `assertMinimalOrchestratorPayload`, and header/body `opKey` + `executionEpoch` parity, returning HTTP 202 Accepted (`cache-control: no-store`) on valid dispatches and fail-closed `400`/`401`/`404`/`405`/`413`/`422`/`503` otherwise; passes strict `workerd` `tsc --noEmit` and deterministic `build-worker.ts --check` for both `dist/index.js` and `dist/dispatch-sink.js`.
- [ ] **AC3 — Staging Terraform v5 dispatch-sink resources & closed-set HCL guard:** `apps/factory-orchestrator/infra/dispatch-sink.tf`, `variables.tf`, and `outputs.tf` declare `cloudflare_workers_script.factory_dispatch_sink` (least-privilege 3 bindings only, `invocation_logs = false`, zero DO/R2/Queue/Workflow bindings), `cloudflare_workers_script_subdomain.factory_dispatch_sink` (`enabled = false`, `previews_enabled = false`), and `cloudflare_workers_custom_domain.factory_dispatch_sink` (`hostname = local.dispatch_hostname`, `zone_id = local.soleur_zone_id`, `enabled = true`, `previews_enabled = false`, `depends_on` on Access app & policy); `bash apps/factory-orchestrator/infra/main.test.sh` passes all fmt/validate/bundle/HCL/mutation checks (`M1..M22`) with `0 failed`.
- [ ] **AC4 — Encryption posture ledger & `PQC-PARITY` green:** `scripts/encryption-posture-ledger.json` adds the `factory-orchestrator / staging-smoke -> dispatch-staging.soleur.ai` `connections[]` row (`pqc_kex: "classical-exception"`, `min_tls_version: "1.2"`, `cert_verification: "on"`, `disclosed_as: "not-publicly-claimed"`, `pqc_exception` with `#14038` and `expires_on: "2027-03-06"`) and `soleur_endpoints[]` row (`probe_status: "not-yet-deployed"`, `tracking_issue: "#14038"`); `scripts/lib/test-affected-paths.sh` covers every cited `enforced_at` path; `python3 scripts/lint-encryption-posture.py` and `bash scripts/lint-encryption-posture.test.sh` exit `0`.
- [ ] **AC5 — Strict blast-radius isolation:** Zero edits to `apps/web-platform/infra/tunnel.tf`, `docs/legal/*`, `plugins/soleur/docs/pages/legal/*`, `Soleur Keyward` (`ef4cdddb9aae42cb52055c99a4e8b912`), or the retiring legacy account (`4d5ba6f096b2686fbdd404167dd4e125`); `plugins/soleur/test/infra-validation-detect.test.sh` and `plugins/soleur/test/c4-count-parity.test.sh` pass cleanly.
- [ ] **AC6 — Live apply, smoke, and receipt staged behind per-command go-ahead:** Zero live Cloudflare mutations run autonomously before explicit per-command go-ahead (`hr-menu-option-ack-not-prod-write-auth`); once authorized, live `terraform apply` converges with 0 drift on re-plan, unauthenticated `GET https://dispatch-staging.soleur.ai/` returns HTTP 401 (not Worker 404) and unauthenticated `POST https://dispatch-staging.soleur.ai/v1/dispatch` returns HTTP 401 without `"access_assertion_invalid"` in the response body (proving edge Access enforcement), `live-staging-smoke.ts --live` returns `{ outcome: { kind: "accepted", status: 202 } }`, and Gate 2 receipt comments are posted to `#14038` and `#14053` (keeping both issues open for Gate 3 / `L1a`).

### Quality Gates

- [ ] `bun test apps/factory-orchestrator/worker/` exits 0 (all existing + new `dispatch-sink.test.ts` tests green under `no-network.ts`).
- [ ] `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json` exits 0.
- [ ] `node apps/factory-orchestrator/worker/scripts/probe-health.ts` prints `{"status":"ok",...}` and exits 0.
- [ ] `bash apps/factory-orchestrator/infra/main.test.sh` reports `0 failed`.
- [ ] `python3 scripts/lint-encryption-posture.py` and `bash scripts/lint-encryption-posture.test.sh` exit 0.

## Domain Review

**Domains relevant:** Engineering (`soleur:engineering:cto`), Product (`soleur:product:cpo`), Legal (`soleur:gdpr-gate` advisory)

### Engineering (`soleur:engineering:cto`)

**Status:** reviewed (binding Rule interface — T1, T2, T3)
**Assessment:** Ruled Option A (dedicated isolated `soleur-factory-dispatch-sink-staging` Worker with `workers.dev` disabled + `cloudflare_workers_custom_domain`), Option 2A (defense-in-depth `Cf-Access-Jwt-Assertion` `aud`/`exp` check + 64 KiB cap + 9-field directional HMAC-SHA256 + module-scoped `BoundedNonceStore` + minimal envelope check -> HTTP 202), and Option 3A (`connections[]` `classical-exception` + `soleur_endpoints[]` `not-yet-deployed` + fail-closed `403/10000` token scope remediation). Full rulings recorded in `knowledge-base/project/specs/feat-one-shot-14038-gate2-staging-smoke/decision-challenges.md`.

### Product (`soleur:product:cpo`)

**Status:** reviewed — **APPROVED WITH CONDITIONS (`CPO-1`..`CPO-6`)**
**Assessment:** Confirmed alignment with Segment B soft-freeze (finishing in-flight `#14038` Gate 2 work cleanly with zero customer-surface leakage), confirmed `brand_survival_threshold: single-user incident` and `requires_cpo_signoff: true`, verified all six conditions (`CPO-1`..`CPO-6`) are encoded in the plan and ACs, and confirmed Product/UX Gate tier is `NONE` (zero user-facing pages, components, or copy touched).

### GDPR / Compliance Gate (Phase 2.7 Advisory)

> *This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.*

**Status:** Advisory PASS — 0 Critical findings, 0 Important findings.
**Assessment:** Triggered by `brand_survival_threshold: single-user incident` (Phase 2.7(b)). Zero planned files match the canonical regulated-data path regex. All 5 mandatory checks (`GDPR-Art-9`, `GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Chapter-V`) pass: strictly synthetic smoke payloads, zero customer data, EU R2 TTLs unchanged, `invocation_logs = false`, `docs/legal/*` untouched, and `L1a` remains gated pre-Gate-3 on `#14053`.

## Test Scenarios

### Unit Tests (`apps/factory-orchestrator/worker/test/dispatch-sink.test.ts` — `unit`)

- **T1 (`unit`):** Given a valid `Cf-Access-Jwt-Assertion` (matching `ACCESS_AUD`, future `exp`), valid 9-field directional `worker-to-runner` HMAC-SHA256, and valid `MinimalOrchestratorEnvelope` on `POST https://dispatch-staging.soleur.ai/v1/dispatch`, when `fetch()` runs, then it returns HTTP `202` with `cache-control: no-store` and `{ accepted: true, surface: "factory-dispatch-sink-staging", runId, opKey }`.
- **T2 (`unit`):** Given an unauthenticated request missing `Cf-Access-Jwt-Assertion`, or carrying a malformed JWT, wrong `aud`, or expired `exp`, when `fetch()` runs, then it returns HTTP `401` `{ reason: "access_assertion_invalid" }` without echoing the token.
- **T3 (`unit`):** Given a request with wrong origin (`https://evil.invalid`), wrong path (`/v1/other`), or wrong method (`GET /v1/dispatch`), when `fetch()` runs, then it returns HTTP `404` or `405` before reading the body or running crypto.
- **T4 (`unit`):** Given a request exceeding 64 KiB (either via `Content-Length` or chunked stream), when `fetch()` runs, then `readCapped` aborts and returns HTTP `413` `{ reason: "payload_too_large" }`.
- **T5 (`unit`):** Given a bad HMAC signature, wrong HMAC direction (`runner-to-worker`), expired timestamp (`|skew| > 300s`), or replayed nonce sent sequentially to `export default.fetch`, when `fetch()` runs, then it returns HTTP `401` (`invalid_signature` / `timestamp_out_of_window` / `nonce_replay`), and an invalid signature never pollutes the nonce store.
- **T6 (`unit`):** Given a validly signed request with an unknown envelope key, own `"__proto__"` key, header↔body `opKey`/`executionEpoch` mismatch, or synthetic secret/email value (`synthSecret(...)`), when `fetch()` runs, then it returns HTTP `400` or `422` (`unknown_envelope_field_refused` / `prototype_pollution_refused` / `invalid_envelope_value` / `unredacted_payload_refused`).
- **T7 (`unit`):** Given `dispatchStageOverTunnel()` wired to `createDispatchSinkHandler()` as its `fetcher`, when called with the exact `live-staging-smoke.ts` payload, then `dispatchStageOverTunnel()` returns `{ kind: "accepted", status: 202 }`.

### Integration / Guard Tests (`integration`)

- **T8 (`integration`):** `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` verifies both `dist/index.js` and `dist/dispatch-sink.js` are byte-identical to `src/cf-entrypoint.ts` and `src/dispatch-sink.ts` (asserted in `gate2-hardening.test.ts` and `main.test.sh`).
- **T9 (`integration`):** `bash apps/factory-orchestrator/infra/main.test.sh` runs `terraform fmt -check`, `terraform validate`, bundle parity, closed-set HCL scanner, and all 22 negative mutations (`M1..M22`) with `0 failed`.
- **T10 (`integration`):** `python3 scripts/lint-encryption-posture.py` and `bash scripts/lint-encryption-posture.test.sh` pass with the new `connections[]` row, `soleur_endpoints[]` row, and `test-affected-paths.sh` `PQC-PARITY` coverage.
- **T11 (`integration`):** `node apps/factory-orchestrator/worker/scripts/probe-health.ts` exits `0` with `{"status":"ok",...}` in `<1s` with zero network access.

### Live Verification (Post-Authorization `e2e` — `pyramid-justified: verifies real Cloudflare Access + Workers Custom Domain TLS/DNS/edge behavior impossible to emulate locally`)

- **T12 (`e2e`):** After explicit per-command go-ahead and live `terraform apply`, `terraform plan -detailed-exitcode` exits `0` (0 changes), unauthenticated `GET https://dispatch-staging.soleur.ai/` returns HTTP `401` (distinguishing Access from Worker `404`) and unauthenticated `POST https://dispatch-staging.soleur.ai/v1/dispatch` returns HTTP `401` without `"access_assertion_invalid"` in the response body, and `doppler run -p soleur -c dev_factory_staging -- bun apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts --live` prints `{"verifiedAccount":"66d4f93f7397f196544e9fe84c3557c2","outcome":{"kind":"accepted","status":202}}` and exits `0`.

## Files to Create & Edit

### Files to Create

- `apps/factory-orchestrator/worker/src/dispatch-sink.ts`
- `apps/factory-orchestrator/worker/dist/dispatch-sink.js` (generated via `build-worker.ts`)
- `apps/factory-orchestrator/worker/test/dispatch-sink.test.ts`
- `apps/factory-orchestrator/infra/dispatch-sink.tf`

### Files to Edit

- `apps/factory-orchestrator/infra/storage.tf`
- `apps/factory-orchestrator/infra/variables.tf`
- `apps/factory-orchestrator/infra/outputs.tf`
- `apps/factory-orchestrator/infra/main.test.sh`
- `apps/factory-orchestrator/worker/scripts/build-worker.ts`
- `apps/factory-orchestrator/worker/test/gate2-hardening.test.ts`
- `apps/factory-orchestrator/README.md`
- `scripts/encryption-posture-ledger.json`
- `scripts/lib/test-affected-paths.sh`

## Open Code-Review Overlap

None — queried `gh issue list --label code-review --state open --limit 200` and matched zero open code-review issues referencing `factory-orchestrator` or `encryption-posture-ledger`.

## Risks & Mitigations

1. **Cloudflare API token scope on `PUT /accounts/.../workers/domains`:** `CF_FACTORY_API_TOKEN` returned `200` on `GET /accounts/.../workers/domains` and `GET /zones/.../workers/routes`, and `403/10000` on `GET /zones/.../dns_records`. *Mitigation:* Fail closed if live apply returns `403/10000` (sink stays unreachable on both `workers.dev` and custom domain), add `Zone: DNS: Edit` scoped strictly to zone `soleur.ai` (`951ce525552201ec6c696b24251abed7`), and re-run idempotent apply.
2. **Cloudflare Access enforcement on Workers Custom Domains:** Verified in Cloudflare docs, `unverified` live until post-apply. *Mitigation:* Post-apply live verification includes mandatory negative probes (`GET https://dispatch-staging.soleur.ai/` -> HTTP `401` vs bypassed Worker `404`, and unauthenticated `POST https://dispatch-staging.soleur.ai/v1/dispatch` -> HTTP `401` with body excluding `"access_assertion_invalid"`) proving edge Access rejected before the Worker executed, prior to certifying Gate 2.
3. **Gate 3 cleanup:** Removing `cloudflare_workers_custom_domain.factory_dispatch_sink` at Gate 3 detaches DNS but may leave an edge certificate entry in Cloudflare SSL/TLS inventory and requires updating/removing the `dispatch-staging.soleur.ai` row in `scripts/encryption-posture-ledger.json` so `pqc-provider-probe` does not page on an intentionally removed hostname.
4. **Precedent diff:** `apps/keyward/infra/` deliberately forbids `cloudflare_workers_custom_domain` (`main.test.sh` mutation 66) because Keyward serves `workers.dev` only; `apps/factory-orchestrator/infra/` intentionally differs for the Access-gated staging dispatch sink while keeping `workers.dev` disabled on the sink and pinning `soleur_zone_id` + `depends_on` on Access (mirroring `#12937` in `apps/web-platform/infra/dns.tf:42-43`).

## Operator Holds

- Hold: Operator-authorizes: Agent execution of the staged IaC plan and apply commands listed in `## Infrastructure (IaC)` against `apps/factory-orchestrator/infra/` to converge R2 lifecycle rule ordering and provision `soleur-factory-dispatch-sink-staging` + `dispatch-staging.soleur.ai` custom domain (per `hr-menu-option-ack-not-prod-write-auth`).
- Hold: Operator-authorizes: Agent execution of the unauthenticated HTTP 401 negative probe and `doppler run -p soleur -c dev_factory_staging -- bun apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts --live`, followed by posting Gate 2 completion receipts to `#14038` and `#14053` (keeping both issues open for Gate 3 / `L1a`).
- Hold: Operator-reserved: Complete pre-Gate-3 `L1a` legal verification (Cloudflare DPA / Service-Specific Terms, DPIA-1, external counsel `EC-1..EC-5`, lockstep `docs/legal/*`) tracked on `#14053` prior to any Gate 3 live customer data execution (out of scope for Gate 2 staging smoke).

## References

- Tracking issues: `#14038` (ADR-344 Factory Loop Orchestrator), `#14053` (Gate 2/3 authorizations), draft PR `#14213`
- Prior Gate 1/2 PRs: `#14050` (`9f262d3ed3`), `#14119` (`2a77299742`)
- Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`
- Decision challenges & binding CTO rulings: `knowledge-base/project/specs/feat-one-shot-14038-gate2-staging-smoke/decision-challenges.md`
- Task breakdown: `knowledge-base/project/specs/feat-one-shot-14038-gate2-staging-smoke/tasks.md`
