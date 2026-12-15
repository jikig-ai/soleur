---
title: "ADR-344 Gate 2 Qualification Report — Cloudflare Strangler Conformance, Live Staging Receipt & EC-4 Privacy Contract"
date: 2026-12-15
issue: 14038
related: [13980, 14038, 14050, 14053, 14119, 14213]
adr: ADR-344
verdict: PASS (Gate 2 staging-qualified; ADR-344 proposed -> adopting; Gate 3 production gated on #14053 L1a + live Postgres/Hetzner/DR)
brand_survival_threshold: single-user incident
---

# ADR-344 Gate 2 Qualification Report

> **Tracking scope (`Ref #14038`, `Ref #14053` — NOT `Closes #14038`, NOT `Closes #14053`):** This report formally closes **Gate 2** of `#14038` and documents the two-step ADR-344 status transition **`proposed` -> `adopting`** (CTO Ruling T2). Both `#14038` and `#14053` remain **OPEN** for pre-Gate-3 `L1a` external-counsel sign-off (`EC-1..EC-5`, `DPIA-1`), lockstep `docs/legal/*` publication, and Gate 3 live production runtime wiring.

## Executive Verdict

- **Gate 2 Qualification Status:** **PASS (staging-qualified on synthetic data only; `PA-42` remains `NOT LIVE` for personal data)**
- **ADR-344 Status Transition (`CTO Ruling T2`):** `status: proposed` -> `status: adopting` (matching `ADR-030`, `ADR-044`, and `ADR-349` semantics and `ADR-166` honesty boundaries). Promotion from `adopting` -> `accepted` waits for Gate 3 live Supabase Postgres `RunStateRepository`, live Hetzner runner Tunnel bridge, a live DR drill (not offline-only `no-network.ts`), and `#14053` `L1a` closure.
- **Provider Selection:** **Cloudflare Workflows (EU) + Durable Objects (EU) + Cloudflare Queues (EU) + R2 (EU)** behind pure provider-agnostic ports in `apps/factory-orchestrator/worker/src/contracts.ts`. Zero hard Restate-pivot triggers fired during Gate 1 or Gate 2; the 3-node Hetzner EU Restate fallback remains swappable behind `OrchestratorFactory`.

## Gate 2 Qualification Evidence Matrix

| Gate 2 Deliverable (`#14038` / `ADR-344`) | Verification Surface | Measured Outcome | Honesty Scope (`ADR-166`) |
|---|---|---|---|
| **Machine-readable reference workflow validator** | `apps/factory-orchestrator/worker/src/workflow-validator.ts` + `test/adr-344-conformance.test.ts` | Reachability, deterministic mutually exclusive predicates, exhaustive external events, and terminal-status closure verified | Offline deterministic verification (`./no-network.ts`) |
| **`ADR-344 §4` 51-scenario conformance suite** | `apps/factory-orchestrator/worker/src/conformance-engine.ts` + `test/adr-344-conformance.test.ts` | **`51/51` scenarios PASS** (Durability 10/10, State-Machine 4/4, Security/Isolation 16/16, Async Compounding 2/2, Concurrency/Merge 12/12, Context/Budget 2/2, Portability 5/5) | Offline contract harness (live Postgres/Hetzner verification belongs to Gate 3) |
| **`ADR-344 §2.3` provisional pilot DR verification** | `apps/factory-orchestrator/worker/test/dr-verification.test.ts` | **`7/7` DR drills PASS** (zero logical data loss RPO for approvals/ledger/RunState, `<=15 min` workflow RTO, `<=60 min` full substrate RTO, zero duplicate deploys/charges) | Offline deterministic fault injection (live staging DR drill belongs to Gate 3) |
| **Live Cloudflare staging IaC & Access smoke (`T1a` + `T1b`, PR `#14213`)** | `apps/factory-orchestrator/infra/` applied on `Soleur` account `66d4f93f7397f196544e9fe84c3557c2` (`soleur.ai` zone `951ce525552201ec6c696b24251abed7`), merge commit `62b339c2169f1fc774e65dacb7047785709a61d5` | **28 staging resources live** in R2 backend `soleur-terraform-state/factory-orchestrator/terraform.tfstate`; post-apply `terraform plan -detailed-exitcode` exited `0` (0 drift); unauthenticated `GET /` & `POST /v1/dispatch` on `dispatch-staging.soleur.ai` returned HTTP `401` (Cloudflare Access); `live-staging-smoke.ts --live` returned `{"verifiedAccount":"66d4f93f7397f196544e9fe84c3557c2","outcome":{"kind":"accepted","status":202}}`; live `/health` returned HTTP `200`; `$0` incremental spend (Workers Paid & R2 Paid already active) | Live staging synthetic-only receipt (`tenant-staging-synthetic`; zero customer traffic; `Soleur Keyward` `ef4cdddb9aae42cb52055c99a4e8b912` and retiring legacy account untouched) |
| **Live PQC TLS 1.3 verification & ledger activation (`CTO T4`)** | `scripts/probe-pqc-compliance.sh --host dispatch-staging.soleur.ai` + `scripts/encryption-posture-ledger.json` | Live `X25519MLKEM768` handshake clean (`verdict: clean`, `regressions=0`, `errors=0`, 2026-12-15); `dispatch-staging.soleur.ai` promoted from `not-yet-deployed` to `probe_status: "active"` in `scripts/encryption-posture-ledger.json` | Live edge TLS probe; `connections[]` retains `classical-exception` until `soleur.ai` `min_tls_version` rises to `1.3` or staging sink retires at Gate 3 |
| **`EC-4` Art. 17/15 Worker privacy contract & 30-day pseudonymous tombstones (`CTO T3/T5/T6/T7` + `CLO L2`)** | `worker/src/compounding-pipeline.ts`, `worker/src/index.ts`, `worker/src/cf-adapters.ts`, `worker/src/cf-entrypoint.ts`, `worker/src/workflow.ts`, `worker/src/telemetry.ts`, `worker/test/{privacy-endpoints,compounding-r2,gate2-hardening}.test.ts`, `infra/storage.tf`, `infra/main.test.sh` | `POST /v1/privacy/tenants/:tenantId/erase` & `POST /v1/privacy/tenants/:tenantId/export-manifest` (dedicated `PRIVACY_HMAC_SECRET` fail-closed `503` when unset, `PRIVACY_HMAC_DOMAIN`, 64-way hash-sharded per-scope `"privacy"` DO nonce isolation, `cache-control: no-store`, bounded `maxPages` resumable purge, stateless `v1:<classIdx>[:<r2Cursor>]` cursor pagination over live & surviving R2 objects); SHA-256 `tenantIdHash` 30-day tombstones dual-enforced via fail-closed `isTenantErased` (including `/v1/callbacks/stage` `410` & `FactoryRunWorkflow` cancellation) + alphabetically first `erased-tenants-30d` in `storage.tf` (`M1..M35` PASS) | Offline unit/integration + HCL/bundle parity verified (`139/139` Worker tests, `41/41` `main.test.sh`); live staging IaC sync of `erased-tenants-30d` + rebuilt bundles deferred to explicit per-command authorization (`G3-op1`) or Gate 3 cutover |
| **Pre-Gate-3 `L1a` counsel-ready legal package (`CLO L1–L4`)** | `knowledge-base/legal/data-processing-agreements/cloudflare.md`, `audits/2026-12-15-cloudflare-factory-tia-controller-memo.md`, `audits/2026-12-15-dpia-1-screening-factory-orchestrator-pa42.md`, `drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md`, `drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md`, `article-30-register.md`, `compliance-posture.md` | All 5 `EC-1..EC-5` / `DPIA-1` drafts committed with `DRAFT — requires external counsel review` banners; `lint-legal-registers.sh` PASS; `docs/legal/*`, Eleventy mirrors, `LEGAL_DOC_SHAS`, and `TC_VERSION` (`2.6.2`) completely untouched | Counsel-ready draft package only — does **not** constitute legal advice or external counsel clearance |

## Gate 3 Prerequisites Remaining Open (`#14038` & `#14053`)

Before authorizing any live customer personal data or production execution on `PA-42`, and before flipping `ADR-344` from `adopting` to `accepted`:

1. **`#14053` `L1a` — External Counsel & Active-Account Verification (`operator: legal-risk`):**
   - Complete active-account Cloudflare Service-Specific Terms GA/Beta verification on `Soleur` account `66d4f93f7397f196544e9fe84c3557c2` (`EC-1`).
   - Engage external EU/French privacy counsel using `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md` covering `EC-1..EC-5` (including DPIA-1 full-DPIA trigger for multi-tenant Segment B partners, Art. 6(1)(c) vs Art. 6(1)(f) tombstone basis, non-R2 residual windows, and Art. 15(3)/20 scope).
   - Publish lockstep updates from `knowledge-base/legal/drafts/2026-12-15-pa42-docs-legal-lockstep-draft.md` across `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, Eleventy mirrors, and `LEGAL_DOC_SHAS` (`EC-5`) at Gate 3 activation.
2. **`#14038` Gate 3 — Production Runtime & Cutover (`operator: production-mutating` + engineering PR):**
   - Replace the Gate 2 stub `runRepo` in `cf-entrypoint.ts` with a live Supabase EU Postgres `RunStateRepository` + `ADR-309` approval/intent persistence, wire `apps/web-platform` `account-delete.ts` / `dsar-export.ts` to `/v1/privacy/tenants/:tenantId/{erase,export-manifest}` plus `orchestrator.cancelRun()` for active tenant runs, and provision the dedicated `PRIVACY_HMAC_SECRET` in Cloudflare + Doppler (`CTO Ruling T5` / `T6`).
   - Replace disposable `dispatch-sink.tf` (`dispatch-staging.soleur.ai`) with the live Hetzner runner Cloudflare Tunnel bridge (`apps/web-platform/infra/tunnel.tf`) and retire the staging sink + its `scripts/encryption-posture-ledger.json` entry.
   - Add Factory Orchestrator containers/edges to `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4}` (`CTO T4`).
   - Execute a live staging DR drill validating `ADR-344 §2.3` RPO/RTO targets against real Cloudflare Workflows/DO/R2/Postgres state, while keeping the `~74` legacy internal Inngest crons untouched (`ADR-344 §2.4`).
