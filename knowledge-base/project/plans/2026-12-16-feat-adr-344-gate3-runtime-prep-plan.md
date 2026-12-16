---
title: "feat(factory-orchestrator): ADR-344 Gate 3 offline runtime prep (Supabase RunState, DSAR/erasure wiring, tunnel bridge, DR drill, C4)"
type: feat
date: 2026-12-16
slug: feat-adr-344-gate3-runtime-prep
branch: feat-one-shot-14038-gate3-runtime-prep
issue: 14038
closes: []
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat(factory-orchestrator): ADR-344 Gate 3 offline runtime prep

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** Technical Approach (Phases 1–4), Files to Create/Edit, Scope Check, Acceptance Criteria, Quality Gates, Sharp Edges
**Research & verification passes used:** Factory Worker & Supabase Researcher, Web Privacy & Terraform Infra Researcher, C4/Governance/Learnings Researcher, CTO Technical Ruling Agent, CLO Legal & `soleur:gdpr-gate` Agent, CPO User-Brand Impact Agent, Terraform Architect & SpecFlow Agent, Deepen-Plan Verify-the-Negative (§4.45) + Precedent-Diff (§4.4) Verifier, Deepen-Plan TS/Worker/TF/C4 Verifier

### Key Improvements
1. **Caught P0 `account-delete.ts` ordering bug:** Reversed Steps `3.9995` and `3.9996` so solo-workspace `eraseFactoryTenant(userId)` runs **before** `factory_erase_tenant_state`, ensuring `runRepo.listActiveRunsByTenant` still sees Postgres `factory_runs` rows and cancels active Cloudflare Workflows before DB erasure.
2. **Closed 5 Worker/TS/SQL implementation-realism gaps:** Extracted pure `cf-runtime.ts` (zero `"cloudflare:workers"` import) for hermetic Bun tests; added `compounding-pipeline.ts` (`installTenantTombstone`), `main-guard-do.ts` (`ALLOWED_GUARD_REFUSAL_REASONS` lockstep), `workflow.ts` `cancelRun` idempotent `not_found`/`already_terminated` handling, and `requireRunRepoForErase` gating so existing `privacy-endpoints.test.ts` T5/T7 stay green.
3. **Aligned SQL/DR/lint contracts:** Unified non-UUID synthetic tenant allowlist (`^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$`) across migration `204` and `live-staging-dr-drill.ts`; added table-level pairing CHECKs, `to_regprocedure` preconditions, regex-guarded `::uuid` casts, `FOR UPDATE`/`STABLE`, `'pending'`+`'approved'` expiry on user scrub, explicit non-use of `import "server-only"` (crashes Vitest/esbuild), and full `migration-rpc-grants`/`verify-sql-string-literals`/`check-tom4-rls-posture.test.sh` quality gates.

### New Considerations Discovered
- Required CI check `quality-guards` (`enforce-legal-lockstep` in `.github/workflows/pr-quality-guards.yml:170-184`) unconditionally fails if `apps/web-platform/server/dsar-export.ts` or `dsar-export-allowlist.ts` is edited without modifying all four `docs/legal/*` + `compliance-posture.md` files (CTO T2, CLO `L-G3P-1`).
- `apps/web-platform/test/rls-fuzz/rpc-cases.ts` MUST NOT list `service_role`-only RPCs (`rls-rpc.integration.test.ts` AC8 fails on stale entries); `pg_cron` retention scheduling stays deferred to Gate 3 activation so zero new autonomous tasks are created in this dark prep slice.

## Overview

Prepare the offline engineering slice for **ADR-344 Gate 3** runtime readiness under tracking issue `#14038` and operator authorization tracker `#14053`. Both `#14038` and `#14053` remain **OPEN** (`closes: []`). This slice executes **zero live cloud mutations**, touches **zero customer personal data**, makes **zero edits to `docs/legal/*`** (or Eleventy legal mirrors / `LEGAL_DOC_SHAS` / `TC_VERSION`), and makes **zero edits to `apps/web-platform/server/inngest/`**.

Four concrete deliverables land in this PR:

1. **Supabase EU Postgres `RunStateRepository` + ADR-309 approval/intent persistence:** Migration `204_factory_orchestrator_state.sql` (+ `.down.sql` + `supabase/verify/204_factory_orchestrator_state.sql`) creating three dark, zero-row, strict-RLS RPC-only tables (`public.factory_runs`, `public.factory_approvals`, `public.factory_action_intents`), paired with a zero-dependency PostgREST HTTPS `fetch()` adapter (`apps/factory-orchestrator/worker/src/supabase-run-repo.ts`) that completely replaces the Gate 2 stub `runRepo` in `apps/factory-orchestrator/worker/src/cf-entrypoint.ts` (and wires `runRepo` into `toWorkerEnv` + `CloudflareOrchestratorAdapter`), backed by hermetic offline unit/contract tests.
2. **Art. 17/15 privacy wiring + `PRIVACY_HMAC_SECRET` IaC:** Atomic active-run cancellation + Postgres purge + R2 purge/tombstone inside `POST /v1/privacy/tenants/:tenantId/erase`, a new shared `apps/web-platform/server/factory-orchestrator-privacy.ts` client implementing BOTH Art. 17 erasure and paginated Art. 15 `export-manifest` collection (with 3-state fail-closed config gating: disabled no-op when both env vars are unset while `PA-42` is `NOT LIVE`, fail-closed when half-configured or configured), direct wiring into `apps/web-platform/server/account-delete.ts` (solo-only `!membersRemain` for tenant erase + unconditional `requested_by`/`approved_by` scrub via `factory_erase_tenant_state`), and Terraform HCL provisioning of `PRIVACY_HMAC_SECRET` in `apps/factory-orchestrator/infra/` (`random_password` + Worker `secret_text` + Doppler `dev_factory_staging` secret + `main.test.sh` `M36`–`M38` guards; zero live apply). Per CTO T2 & CLO `L-G3P-1`, the 5-line call-site edit to `apps/web-platform/server/dsar-export.ts` itself is deferred to the `#14053` `EC-5` legal-lockstep PR because the required CI check `quality-guards` (`enforce-legal-lockstep`) unconditionally rejects touching `dsar-export.ts` without editing all four `docs/legal/*` + `compliance-posture.md` files.
3. **Gate 3 Hetzner runner Cloudflare Tunnel bridge config seam + opt-in DR drill harness:** Pure zero-dep `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts` implementing `mode: "staging_sink" | "hetzner_tunnel"` + `ExternalReconcilePort` (`/v1/reconcile`) with strict positive hostname allowlists while leaving `dispatch-sink.tf` and `apps/web-platform/infra/tunnel.tf` untouched, paired with an offline-tested `--live` opt-in `apps/factory-orchestrator/worker/scripts/live-staging-dr-drill.ts` validating all 7 `ADR-344 §2.3` RPO/RTO checks.
4. **C4 architecture diagrams (CTO T4 follow-through):** Add `platform.infra.factoryOrchestrator`, `platform.infra.factoryArtifactStore`, and `platform.infra.factoryStateStore` with connected edges and honest Gate 3 prep / `PA-42 NOT LIVE` descriptions to `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4}` and regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.

## Stack Skills

- `soleur:typescript-node`
- `soleur:nextjs-react` (`stack=nextjs`; `app_dirs=apps/web-platform`; `next_bundled_docs=present`; `next: ~16.4.6`, `react: ^19.1.0`; App Router `app/`, no UI routes or React components modified in this plan)

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues verified live (`gh issue view`):**
  - `#14038` (`OPEN`, `closedByPullRequestsReferences: []`, labels `priority/p1-high, type/feature, domain/engineering, tracking`): ADR-344 Factory Loop Orchestrator tracking issue.
  - `#14053` (`OPEN`, `closedByPullRequestsReferences: []`, labels `priority/p2-medium, type/question, domain/engineering, action-required, decision-challenge`): Gate 2/3 operator authorization tracker (`T1a`, `T1b`, `L1a` `EC-1..EC-5`).
  - Both issues remain OPEN (`closes: []`).
- **Collision pre-check (`collision-precheck.sh 14038`):** Returned two open PRs:
  - `PR #14260` (`feat-one-shot-14038-gate3-runtime-prep`): this branch's own WIP draft PR.
  - `PR #14210` (`feat-13199-p5-luks-header-r2-move`): unrelated LUKS header escrow R2 move (`#13199 P5`) that only cross-references `#14038` in compliance prose; **not a duplicate**, though note `PR #14210` also edits `knowledge-base/engineering/architecture/diagrams/{model.c4,model.likec4.json}` (expect a trivial rebase + `regenerate-c4-model.sh` if `#14210` merges first).
- **Cited files & symbols verified on HEAD (`52af4b3439`, branched off `3c09ba5bfb` Gate 2 closeout PR `#14236`):**
  - `apps/factory-orchestrator/worker/src/cf-entrypoint.ts` (`FactoryRunWorkflowEntrypoint` stub `runRepo` at `L130-L170`; `toWorkerEnv` at `L177-L202` omits `runRepo` completely).
  - `apps/factory-orchestrator/worker/src/index.ts` (`handlePrivacyRequest` at `L227-L411`, `PRIVACY_HMAC_DOMAIN = "soleur-factory/v1/privacy"`, dedicated `PRIVACY_HMAC_SECRET` fail-closed `503 privacy_not_configured`).
  - `apps/factory-orchestrator/worker/src/workflow.ts` (`CloudflareOrchestratorAdapter.cancelRun` at `L1119-L1146`; `dispatchStageOverTunnel` at `L367-L481`; `commitTerminalOutcome` at `L629-L686` checks `isTenantErased` only when `current === null` — gap fixed in this plan).
  - `apps/web-platform/supabase/migrations/` (latest migration is `203_credential_broker_b1_admission_stable_cte.sql`; next free number is `204`). Note: migrations live under `apps/web-platform/supabase/migrations/`, not repo-root `supabase/migrations/`.
  - `apps/web-platform/server/account-delete.ts` (`deleteAccount`, `membersRemain`, `reportSilentFallback(null, ...)` pattern) and `apps/web-platform/server/dsar-export.ts` (guarded by `.github/workflows/pr-quality-guards.yml` `enforce-legal-lockstep`).
  - `apps/factory-orchestrator/infra/{main.tf,variables.tf,worker.tf,access.tf,storage.tf,dispatch-sink.tf,outputs.tf,main.test.sh}` (CF provider locked `5.30.0`, Doppler `1.24.0`, random `3.9.1`; `main.test.sh` enforces closed sets and 35 negative mutations `M1..M35`).
  - `apps/web-platform/infra/tunnel.tf` (CF provider `~> 4.0`, origin-relative private-net ingress + CF Access + TLS 1.3 `ca_pool`; untouched in this PR).
  - `knowledge-base/engineering/architecture/diagrams/{spec.c4,model.c4,views.c4,model.likec4.json}` (read in full; zero Factory Orchestrator containers currently modeled).
- **ADR corpus alignment:** Aligns strictly with `ADR-344` (`status: adopting`, §1.5 state ownership, §1.7 typed approvals + `AuthorizedActionIntent`, §2.3 7 DR targets, §2.4 zero legacy Inngest rewrite), `ADR-309` (action-bound approvals, live `is_workspace_owner`/`is_workspace_member`, Art. 17 anonymisation), `ADR-331` (same-account Tunnel + Access gate on `Soleur` `66d4f93f`), `ADR-303` (zero Data API grants + `-- soleur:no-data-api:` sentinels), and `ADR-140` (encryption posture ledger).
- **Stack detector findings:** `detect-nextjs-react.sh` → `stack=nextjs`, `app_dirs=apps/web-platform`, `next_bundled_docs=present`; `detect-mastra.sh` → `stack=none`; `detect-ai-chat.mjs` → `AI_CHAT_SCREEN=no reason=no-ai-sdk` (no chat UI changes).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List (observable outcomes required):**
1. Factory run lifecycle state (`RunState`) and ADR-309 typed approvals + `AuthorizedActionIntent` records persist durably in EU Postgres behind strict RLS and atomic OCC/consume transactions, replacing the no-op stub in `cf-entrypoint.ts`.
2. Account deletion (`account-delete.ts`) scrubs departing user IDs from Factory Postgres tables unconditionally and, on solo-workspace deletion (`!membersRemain`), cancels active Factory runs, purges Postgres + R2 artifacts, and installs a 30-day SHA-256 tombstone — safely disabled while `PA-42` is `NOT LIVE`, and fail-closed when configured or half-configured.
3. Paginated Art. 15 `export-manifest` collection and Postgres state export are fully implemented and tested offline without triggering `enforce-legal-lockstep` CI failure under the zero-`docs/legal/*` constraint.
4. `PRIVACY_HMAC_SECRET` is provisioned purely via Terraform (`random_password`, Worker `secret_text`, Doppler `dev_factory_staging`) with negative mutation guards preventing aliasing to `MAIN_GUARD_INTERNAL_SECRET` or misrouting to `prd`.
5. Stage dispatch and `reconcileByOpKey` can target either `dispatch-staging.soleur.ai` or a future Gate 3 Hetzner Cloudflare Tunnel runner via a strict positive-allowlist config seam without modifying `dispatch-sink.tf` or `apps/web-platform/infra/tunnel.tf`.
6. All 7 `ADR-344 §2.3` DR objectives are executable via an opt-in `--live` staging DR drill script whose core runner and safety guards are 100% unit-tested offline under `no-network.ts`.
7. C4 diagrams (`model.c4`, `views.c4`, `model.likec4.json`) accurately model Factory Orchestrator containers, stores, and edges with honest Gate 3 prep / `PA-42 NOT LIVE` annotations.

**Cut List (mechanisms cut before implementation):**
- *Hyperdrive + Node TCP `pg` driver* → Property 1 → Cut; zero-dep Web `fetch()` over Supabase PostgREST `service_role`-only `SECURITY DEFINER` RPCs already satisfies `Bun.build({ target: "browser" })` and `tsconfig.json` (`lib: ["es2024", "webworker"]`) without `nodejs_compat` or new TF resource types (CTO T1).
- *Separate `POST /v1/privacy/tenants/:tenantId/cancel-runs` Worker route* → Property 2 → Cut; active-run cancellation executes atomically inside `POST /v1/privacy/tenants/:tenantId/erase` after tombstone write and before Postgres/R2 purge (CTO T2).
- *Altering `public.approval_request` (`180`/`189`/`198`/`199`)* → Property 1 → Cut; dedicated `factory_runs` / `factory_approvals` / `factory_action_intents` tables avoid breaking `conversation_id NOT NULL` and `tool_name` sentinel tests (CTO T1).
- *Adding `FACTORY_SUPABASE_*` TF variables to `apps/factory-orchestrator/infra/`* → Property 4 → Cut; omits unprovisioned required TF vars and Cloudflare empty-secret 400s while keeping `VARIABLES` closed at 3 vars (CTO T3).
- *Editing `apps/web-platform/server/dsar-export.ts` in this PR* → Property 3 → Cut to Gate 3 `#14053` `EC-5` legal-lockstep PR; `.github/workflows/pr-quality-guards.yml` `enforce-legal-lockstep` hard-fails CI if `dsar-export.ts` changes without editing `docs/legal/*` (CTO T2, CLO `L-G3P-1`).

### Institutional Learnings Applied

- **`2026-05-06-supabase-default-privileges-defeat-revoke-from-public.md`:** Always explicitly `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon, authenticated, service_role;` then `GRANT EXECUTE ... TO service_role;`.
- **`2026-05-25-migration-body-no-top-level-begin-commit.md` & `2026-04-18-supabase-migration-concurrently-forbidden.md`:** Zero top-level `BEGIN`/`COMMIT` and zero `CREATE INDEX CONCURRENTLY` in forward migration `204`; `.down.sql` wraps in `BEGIN; ... COMMIT;` with `LOCK TABLE ... IN ACCESS EXCLUSIVE MODE` non-empty table refusal guard.
- **`2026-07-09-security-definer-rpc-bypasses-jti-rls-and-new-user-fk-table-trips-two-dsar-gates.md` & `2026-07-05-new-user-fk-table-dsar-disposition-and-sql-comment-regex-traps.md`:** Avoid `);` inside SQL comments in `CREATE TABLE` bodies; use `tenant_id text` with zero FKs to `users`/`workspaces` in this dark-prep slice so `dsar-allowlist-completeness.test.ts` and `enforce-legal-lockstep` do not deadlock.
- **`2026-05-16-migration-mandates-must-have-wired-call-sites-in-same-pr`:** Wire `factory_erase_tenant_state` in `apps/web-platform/server/account-delete.ts` in this same PR.
- **`2026-12-15-ec4-erasure-export-honesty-and-legal-section-heading-grounding.md`:** Never short-circuit Art. 15 export on tombstone; preserve unexpired tombstone TTL on retry; bound multi-line HCL regexes and add negative mutation controls.
- **`2026-12-15-cloudflare-access-custom-domain-probe-aliasing-and-r2-lifecycle-order.md`:** Keep `dist/dispatch-sink.js` zero-coupled to `index.ts`; keep R2 lifecycle rules alphabetically sorted.
- **`2026-06-29-c4-source-edit-requires-regenerate-model-json-orphan-suite.md` & `2026-06-18-c4-impact-requires-reading-all-diagrams-and-enumerating-external-actors.md`:** Always run `bash scripts/regenerate-c4-model.sh` after editing `.c4` files and verify both `c4-model-freshness.test.sh` and `c4-count-parity.test.sh`.
- **`#8629` Sentry pino-mirror dedup:** Pass `null` as first argument to `reportSilentFallback(null, { feature, op, ... })` in `account-delete.ts` and `factory-orchestrator-privacy.ts` so tagged alerts are not deduplicated by pino-mirror.

### Binding Technical & Legal Rulings Summary

Full decision log persisted in `knowledge-base/project/specs/feat-one-shot-14038-gate3-runtime-prep/decision-challenges.md`:

- **CTO T1:** Zero-dep Supabase PostgREST HTTPS `fetch()` over `service_role`-only `SECURITY DEFINER` RPCs (`/rest/v1/rpc/factory_*`) backed by dedicated migration-204 tables (`public.factory_runs`, `public.factory_approvals`, `public.factory_action_intents`) keyed on `tenant_id text` (`SEGMENT_ID_RE`), enforcing live `is_workspace_owner`/`is_workspace_member` for UUID tenants and admitting only `'tenant-staging-synthetic'` for non-UUID staging tenants; delete Gate 2 stub `runRepo` completely from `cf-entrypoint.ts` (fail-closed `503 run_repo_not_configured` when Supabase bindings are unset).
- **CTO T2:** Single atomic `POST /v1/privacy/tenants/:tenantId/erase` (tombstone first → bounded active-run cancellation via `runRepo.listActiveRunsByTenant` + `orchestrator.cancelRun` → `runRepo.eraseTenantState` → R2 purge & verify); shared `apps/web-platform/server/factory-orchestrator-privacy.ts` client for Art. 17 erase and paginated Art. 15 `export-manifest`; wire `account-delete.ts` solo-only (`!membersRemain`); defer the 5-line `dsar-export.ts` call-site edit to the `#14053` `EC-5` legal-lockstep PR.
- **CTO T3:** Provision `PRIVACY_HMAC_SECRET` in Terraform (`random_password.privacy_hmac_secret`, `worker.tf` `secret_text`, `access.tf` `doppler_secret` in `dev_factory_staging`), omit `FACTORY_SUPABASE_*` from TF until live Gate 3 staging cutover, and add `M36`–`M38` mutation guards in `main.test.sh`.
- **CTO T4:** Pure zero-dep `runner-tunnel-bridge.ts` (`staging_sink` | `hetzner_tunnel` + `ExternalReconcilePort` `/v1/reconcile`, zero edits to `dispatch-sink.tf` or `tunnel.tf`) + offline-tested `--live` opt-in `live-staging-dr-drill.ts` validating all 7 `ADR-344 §2.3` checks.
- **CTO T5:** Add `platform.infra.factoryOrchestrator`, `platform.infra.factoryArtifactStore`, and `platform.infra.factoryStateStore` to `model.c4` + `view containers of platform` in `views.c4`, regenerate `model.likec4.json`, and add both new `connections[]` rows to `scripts/encryption-posture-ledger.json` in this PR.
- **CLO `L-G3P-1`..`L-G3P-4`:** Zero `docs/legal/*` edits compliant while `PA-42` is `NOT LIVE` (confirms deferring `dsar-export.ts` edit due to `enforce-legal-lockstep`); co-member preservation (`!membersRemain` for tenant erase/cancel + unconditional `requested_by`/`approved_by` scrub across all workspaces); `-- LAWFUL_BASIS:` per column + 90-day retention purge RPC `purge_expired_factory_orchestrator_state()` + Art. 15 read RPC `factory_export_user_state()` + zero Art. 9 columns; classify all three tables in `SHAPE_IV` in `scripts/check-tom4-rls-posture.sh` with a dark/zero-row entry in unpublished `knowledge-base/legal/data-processing-agreement-template.md` Schedule 4 TOM 4 shape (iv) (prevails over CTO T1's `NOT_CUSTOMER_DATA` suggestion as legal Customer Data classification belongs to CLO, matching migration `162` `workspace_egress_audit_rollup` precedent).
- **CPO Sign-Off (C1–C6):** Conditionally approved at `brand_survival_threshold: single-user incident`, Product/UX Gate Tier `NONE`.

## Research Reconciliation — Spec vs. Codebase

| Brief / Spec Claim | Verified Codebase Reality | Plan Response |
|---|---|---|
| Migrations path cited as `supabase/migrations/` | Migrations live under `apps/web-platform/supabase/migrations/` (latest `203_credential_broker_b1_admission_stable_cte.sql`; no repo-root `supabase/` directory exists). | Author `apps/web-platform/supabase/migrations/204_factory_orchestrator_state.{sql,down.sql}`, `apps/web-platform/supabase/verify/204_factory_orchestrator_state.sql`, and `apps/web-platform/test/supabase-migrations/204-factory-orchestrator-state.test.ts`. |
| "Wire `apps/web-platform` `account-delete.ts` and `dsar-export.ts` … zero `docs/legal/*` edits" | `.github/workflows/pr-quality-guards.yml` › `enforce-legal-lockstep` (required check `quality-guards`) unconditionally fails CI (`exit 1`, zero override) if `apps/web-platform/server/dsar-export.ts` or `dsar-export-allowlist.ts` is modified without editing all four `docs/legal/*` + `compliance-posture.md` files. | Wire `account-delete.ts` directly in this PR; implement and unit-test the full Art. 15 `export-manifest` paginated client (`exportFactoryTenantManifest` + `buildFactoryOrchestratorDsarArtifact`) in `apps/web-platform/server/factory-orchestrator-privacy.ts` + Postgres `factory_export_user_state` RPC; defer the 5-line `dsar-export.ts` call-site hook to the `#14053` `EC-5` legal-lockstep PR (CTO T2, CLO `L-G3P-1`). |
| "Postgres/PostgREST adapter" for `RunStateRepository` + `ADR-309` approvals | `apps/factory-orchestrator/worker/` is zero-dependency ESM compiled by `Bun.build({ target: "browser" })` (`lib: ["es2024", "webworker"]`, no `nodejs_compat`, no Hyperdrive). `public.approval_request` requires `conversation_id uuid NOT NULL` and a closed 8-tool `tool_name` CHECK pinned by migration 198/199 tests. | Use zero-dep Web `fetch()` against Supabase PostgREST `service_role`-only `SECURITY DEFINER` RPCs (`/rest/v1/rpc/factory_*`) on dedicated tables (`factory_runs`, `factory_approvals`, `factory_action_intents`) implementing full ADR-309 invariants without mutating `public.approval_request` (CTO T1). |
| Replace stub `runRepo` in `cf-entrypoint.ts` | `cf-entrypoint.ts` has TWO gaps: `FactoryRunWorkflowEntrypoint.run()` constructs a no-op stub `runRepo` (`L130-L170`), AND `toWorkerEnv()` (`L177-L202`) omits `runRepo` completely (and fails to pass `runRepo` to `CloudflareOrchestratorAdapter`). Additionally, `workflow.ts:629-686` `commitTerminalOutcome` only checks `isTenantErased` when `current === null`. | Remove stub `runRepo` completely; wire `SupabasePostgrestRunStateRepository` into BOTH `FactoryRunWorkflowEntrypoint` and `toWorkerEnv()` (and `CloudflareOrchestratorAdapter`); add `isTenantErased` check in `commitTerminalOutcome` even when `current !== null`. |
| Update `model.c4` and `views.c4` | `plugins/soleur/test/c4-model-freshness.test.sh` requires `model.likec4.json` to be byte-identical to `bash scripts/regenerate-c4-model.sh` (`likec4@1.60.0`), and `views.c4` enforces the `#7332` zero-disconnected-box rule. | Update `model.c4` + `views.c4`, run `bash scripts/regenerate-c4-model.sh` to commit `model.likec4.json`, and run `c4-model-freshness.test.sh` + `c4-count-parity.test.sh`. |

## Open Code-Review Overlap

None — verified via two-stage `gh issue list --label code-review --state open --json number,title,body --limit 200` + standalone `jq --arg` across all planned file paths on 2026-12-16 (zero matches).

## Problem Statement

Gate 2 closeout (`PR #14236`, `ADR-344` `status: adopting`) verified the Cloudflare Workers / Workflows / Durable Objects / EU R2 / EU Queues contracts offline and ran synthetic staging smoke tests against `dispatch-staging.soleur.ai`. Four engineering gaps still block Gate 3 runtime readiness once `#14053` clears external counsel sign-off and operator authorization:

1. **No live persistence:** `cf-entrypoint.ts` still uses an in-memory no-op stub `runRepo` inside `FactoryRunWorkflowEntrypoint` and omits `runRepo` in `toWorkerEnv()`, so stage transitions, `executionEpoch` fencing, and ADR-309 typed approvals + `AuthorizedActionIntent` records do not persist across isolate restarts or crashes.
2. **Incomplete privacy & cancellation wiring:** `POST /v1/privacy/tenants/:tenantId/erase` currently purges R2 and installs a tombstone but does not cancel active workflows or purge Postgres rows; `apps/web-platform/server/account-delete.ts` does not call Factory erasure; no `apps/web-platform` client exists for signed 9-field HMAC privacy calls; and `PRIVACY_HMAC_SECRET` is not yet provisioned in `apps/factory-orchestrator/infra/`.
3. **No Gate 3 Hetzner runner bridge seam or live-ready DR drill harness:** Dispatch is hardcoded to the Gate 2 staging sink with no `ExternalReconcilePort` transport adapter for `hetzner_tunnel` cutover, and `dr-verification.test.ts` has no `--live` opt-in staging DR drill harness validating the 7 `ADR-344 §2.3` RPO/RTO checks.
4. **Architecture diagram lag (CTO T4):** `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4}` do not yet model the Factory Orchestrator Worker, R2 EU store, or Postgres state store.

## Proposed Solution

Deliver all four Gate 3 offline engineering components cleanly without live cloud mutations, customer PII exposure, `docs/legal/*` edits, or legacy Inngest changes:

1. **Migration `204_factory_orchestrator_state.sql` + `SupabasePostgrestRunStateRepository`:** Three strict-RLS, zero-Data-API-grant tables (`factory_runs`, `factory_approvals`, `factory_action_intents`) accessed solely through `service_role`-only `SECURITY DEFINER` RPCs (`SET search_path = public, pg_temp`), registered in `SHAPE_IV` (`scripts/check-tom4-rls-posture.sh` + dark note in `knowledge-base/legal/data-processing-agreement-template.md`) and `INTERNAL` (`apps/web-platform/test/rls-fuzz/table-grants.ts`), wired into `cf-entrypoint.ts` with fail-closed `503` when unbound.
2. **Atomic Worker erase + `apps/web-platform/server/factory-orchestrator-privacy.ts` + `account-delete.ts` + `PRIVACY_HMAC_SECRET` TF:** Upgrade `POST /v1/privacy/tenants/:tenantId/erase` to write tombstone → cancel active runs → erase Postgres state → purge R2; ship the shared 3-state fail-closed privacy client (Art. 17 erase + paginated Art. 15 `export-manifest`); wire `account-delete.ts` (`factory_erase_tenant_state` RPC + solo-only `!membersRemain` Worker erase); provision `PRIVACY_HMAC_SECRET` via `random_password` + `worker.tf` `secret_text` + `access.tf` `doppler_secret` + `main.test.sh` `M36`–`M38`.
3. **`runner-tunnel-bridge.ts` + `live-staging-dr-drill.ts`:** Mode-switched (`staging_sink` | `hetzner_tunnel`) dispatch + `reconcileByOpKey` transport seam with positive host allowlists and redirect blocking; opt-in `--live` staging DR drill script with 100% offline-testable injectable runner validating all 7 `ADR-344 §2.3` objectives.
4. **C4 + Encryption Posture Ledger:** Add the 3 Factory containers/stores and 5 edges to `model.c4` + `views.c4`, regenerate `model.likec4.json`, and add the 2 new `connections[]` rows to `scripts/encryption-posture-ledger.json`.

## Technical Approach

### Architecture

```mermaid
erDiagram
    factory_runs {
        text run_id PK
        text tenant_id
        text project_id
        text repo_id
        text status
        text stage
        int stage_attempt
        int execution_epoch
        text ship_substate
        int retry_count
        int version
        text termination_reason
        timestamptz created_at
        timestamptz updated_at
        timestamptz terminal_at
    }
    factory_approvals {
        text approval_id PK
        text tenant_id
        text project_id
        text run_id FK
        text approval_type
        text status
        text artifact_digest
        text head_sha
        text policy_version
        text requested_by
        text approved_by
        timestamptz approved_at
        timestamptz consumed_at
        timestamptz expires_at
        timestamptz revoked_at
        timestamptz created_at
        timestamptz updated_at
    }
    factory_action_intents {
        text operation_id PK
        text approval_id FK
        text tenant_id
        text project_id
        text run_id FK
        text action_type
        text artifact_digest
        text head_sha
        text policy_version
        text status
        bigint fencing_seq
        bigint guard_epoch
        timestamptz created_at
        timestamptz updated_at
        timestamptz terminal_at
    }
    factory_runs ||--o{ factory_approvals : "has"
    factory_runs ||--o{ factory_action_intents : "has"
    factory_approvals ||--o{ factory_action_intents : "authorizes"
```

### Implementation Phases

#### Phase 1: Supabase Migration `204` & Strict-RLS RPC Persistence Layer

1. **Create `apps/web-platform/supabase/migrations/204_factory_orchestrator_state.sql`:**
   - No top-level `BEGIN;`/`COMMIT;`; starts with `SET LOCAL lock_timeout = '5s';` and preconditions using `to_regclass('public.workspaces')`, `to_regclass('public.workspace_members')`, `to_regprocedure('public.is_workspace_owner(uuid, uuid)')`, and `to_regprocedure('public.is_workspace_member(uuid, uuid)')` (never `to_regclass` for functions).
   - Header comments citing `PA-42` (`NOT LIVE for personal data`), `LAWFUL_BASIS`, `RETENTION: 90 days post-terminal`, and `Access control (Art. 32)`.
   - Tables (`ENABLE ROW LEVEL SECURITY`, **NEVER** `FORCE ROW LEVEL SECURITY`, zero policies, `REVOKE ALL ON TABLE ... FROM PUBLIC, anon, authenticated, service_role`, top-level `-- soleur:no-data-api: public.factory_<name> — <reason>` sentinel on each, inline `-- LAWFUL_BASIS:` on every column, zero Art. 9 columns — never name a column `condition`, avoid `token` in column names by using `fencing_seq`/`guard_epoch`, avoid `);` inside SQL comments inside `CREATE TABLE`):
     - `public.factory_runs`: `run_id`, `tenant_id` (`CHECK ~ '^[a-z0-9][a-z0-9_-]{0,63}$'`), `project_id`, `repo_id`, `status` (9-value CHECK matching `contracts.ts` `RunStatus`), `stage` (8-value CHECK matching `Stage`), `stage_attempt >= 1`, `execution_epoch >= 1`, `ship_substate` (7-value CHECK matching `ShipSubstate`), `retry_count >= 0`, `version >= 1`, `termination_reason text NULL`, `created_at`, `updated_at`, `terminal_at timestamptz NULL`, plus table-level pairing CHECK `((status IN ('succeeded','failed','timed_out','cancelled')) = (terminal_at IS NOT NULL))`. Indexes: `(tenant_id, status)` for active-run lookup, `(terminal_at) WHERE terminal_at IS NOT NULL` for 90-day retention purge.
     - `public.factory_approvals`: `approval_id`, `tenant_id`, `project_id`, `run_id REFERENCES public.factory_runs(run_id) ON DELETE CASCADE`, `approval_type` (`spec|implementation|deployment|spend_cap`), `status` (`pending|approved|consumed|rejected|expired`), `artifact_digest` (`CHECK ~ '^[0-9a-f]{64}$'`), `head_sha text NULL` (`CHECK (head_sha IS NULL OR head_sha ~ '^[0-9a-f]{7,64}$')`), `policy_version`, `requested_by text NULL`, `approved_by text NULL`, `approved_at`, `consumed_at`, `expires_at`, `revoked_at`, `created_at`, `updated_at`, plus table-level pairing CHECKs matching `180_approval_request.sql` (`expires_at > created_at`, `(status = 'consumed') = (consumed_at IS NOT NULL)`, `(revoked_at IS NULL OR status = 'rejected')`, `(approval_type NOT IN ('implementation','deployment') OR head_sha IS NOT NULL)`). Indexes: `(run_id, approval_type, status)`, `(tenant_id)`, `(requested_by) WHERE requested_by IS NOT NULL`, `(approved_by) WHERE approved_by IS NOT NULL`.
     - `public.factory_action_intents`: `operation_id`, `approval_id REFERENCES public.factory_approvals(approval_id) ON DELETE CASCADE`, `tenant_id`, `project_id`, `run_id REFERENCES public.factory_runs(run_id) ON DELETE CASCADE`, `action_type` (`merge_pr|deploy_release|raise_spend_cap`), `artifact_digest`, `head_sha text NULL`, `policy_version`, `status` (`pending|dispatched|reconciled|cancelled`), `fencing_seq bigint NULL`, `guard_epoch bigint NULL`, `created_at`, `updated_at`, `terminal_at timestamptz NULL`, plus pairing CHECK `((status IN ('reconciled','cancelled')) = (terminal_at IS NOT NULL))`. Indexes: `(run_id, status)`, `(tenant_id)`, `(terminal_at) WHERE terminal_at IS NOT NULL`.
   - `SECURITY DEFINER` RPCs (every single one pins `SET search_path = public, pg_temp`, begins with `IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'service_role_only' USING ERRCODE = '42501'; END IF;`, `REVOKE ALL ON FUNCTION public.<fn>(<exact-canonical-arg-types-including-defaults>) FROM PUBLIC, anon, authenticated, service_role`, and `GRANT EXECUTE ... TO service_role`; `purge_expired_factory_orchestrator_state` also grants `EXECUTE` to `postgres`; every `::uuid` cast is guarded by `~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'` to avoid unhandled `22P02`; do **NOT** register these `service_role`-only RPCs in `apps/web-platform/test/rls-fuzz/rpc-cases.ts` because `rls-rpc.integration.test.ts` AC8 rejects non-`authenticated`/`anon` entries):
     - `factory_get_run(p_run_id text) RETURNS jsonb` (`STABLE`)
     - `factory_create_run(p_run jsonb) RETURNS jsonb` (validates `tenant_id`, inserts with `version = 1`, idempotent duplicate-key returns structured `{ ok: false, reason: "run_already_exists" }`)
     - `factory_transition_run(p_run_id text, p_expected_version integer, p_patch jsonb) RETURNS jsonb` (atomic `UPDATE ... WHERE run_id = p_run_id AND version = p_expected_version` incrementing `version = version + 1`, enforcing monotonic `execution_epoch`, setting `terminal_at` on terminal status; returns `{ ok: true, state }` or `{ ok: false, reason: "run_not_found" | "version_conflict" | "stale_execution_epoch" }`)
     - `factory_list_active_runs_by_tenant(p_tenant_id text, p_limit integer DEFAULT 100) RETURNS jsonb` (`STABLE`; returns runs with `status NOT IN ('succeeded','failed','timed_out','cancelled')`, capped `1..500`)
     - `factory_create_approval(p_approval jsonb) RETURNS jsonb`
     - `factory_decide_approval(p_approval_id text, p_decision text, p_decided_by text, p_now timestamptz DEFAULT now()) RETURNS jsonb` (locks row `FOR UPDATE`; enforces regex-guarded UUID check + live `is_workspace_owner(tenant_id::uuid, p_decided_by::uuid)` for UUID tenants; admits ONLY synthetic staging pattern `^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$` for non-UUID staging tenants — aligned with `live-staging-dr-drill.ts`; refuses all other non-UUID values with `invalid_tenant_scope`; supports `approved`/`rejected` and owner revoke `approved -> rejected` returning `already_consumed_reconcile` if consumed)
     - `factory_invalidate_approvals_on_head_sha_change(p_run_id text, p_new_head_sha text, p_now timestamptz DEFAULT now()) RETURNS jsonb` (invalidates `implementation`/`deployment` approvals with differing `head_sha`; preserves `spec`/`spend_cap`)
     - `factory_consume_approval_and_create_intent(p_input jsonb) RETURNS jsonb` (single Postgres transaction closing ADR-344 R34 crash window: locks approval row `FOR UPDATE`, verifies `tenant_id`/`project_id`/`run_id`/`approval_type`/`artifact_digest`/`head_sha`/`policy_version`, `status = 'approved'`, `revoked_at IS NULL`, `expires_at > now`, fails closed if `requested_by IS NULL` or `approved_by IS NULL`, enforces regex-guarded UUID live `is_workspace_owner` + `is_workspace_member` for UUID tenants or `^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$` for synthetic staging, transitions `approved -> consumed` except `spec` which stays `approved`, and inserts immutable `factory_action_intents` row with `status = 'pending'`)
     - `factory_transition_action_intent(p_operation_id text, p_next_status text, p_fencing_seq bigint DEFAULT NULL, p_guard_epoch bigint DEFAULT NULL) RETURNS jsonb` (idempotent replay on `reconciled`, sets `terminal_at` on `'reconciled'`/`'cancelled'`)
     - `factory_erase_tenant_state(p_user_id text DEFAULT NULL, p_tenant_id text DEFAULT NULL, p_erase_tenant boolean DEFAULT false) RETURNS jsonb` (when `p_user_id IS NOT NULL`, unconditionally nulls `requested_by`/`approved_by` matching `p_user_id` across ALL tenants and expires `status IN ('pending', 'approved')` approvals requested solely by `p_user_id` matching migration `199:56`; deletes `factory_action_intents`, `factory_approvals`, `factory_runs` for `tenant_id = p_tenant_id` ONLY when `p_erase_tenant = true AND p_tenant_id IS NOT NULL` AND either `p_tenant_id ~ '^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$'` or (`p_tenant_id` is a valid UUID AND `NOT EXISTS (SELECT 1 FROM public.workspace_members WHERE workspace_id = p_tenant_id::uuid)`); returns `{ scrubbedApprovals, expiredApprovals, deletedRuns, deletedApprovals, deletedIntents, tenantErased }`)
     - `factory_export_user_state(p_user_id text) RETURNS jsonb` (`STABLE`; Art. 15 export RPC for Gate 3 lockstep activation: returns solo-workspace rows when `tenant_id = p_user_id` AND approvals where `requested_by = p_user_id OR approved_by = p_user_id`, pseudonymising any other co-member UUID via SHA-256 hex prefix for Art. 15(4))
     - `purge_expired_factory_orchestrator_state(p_retention_days integer DEFAULT 90) RETURNS jsonb` (deletes terminal rows older than `p_retention_days` days across all 3 tables; clamps `p_retention_days >= 1`; `pg_cron` scheduling is intentionally deferred to the Gate 3 live activation PR `#14038` while tables remain dark/zero-row)
2. **Create `apps/web-platform/supabase/migrations/204_factory_orchestrator_state.down.sql`:**
   - Wrapped in `BEGIN; ... COMMIT;`, `SET LOCAL lock_timeout = '5s';`, fast pre-check + `LOCK TABLE ... IN ACCESS EXCLUSIVE MODE` non-empty table refusal guard on all 3 tables before `DROP FUNCTION` / `DROP TABLE` in reverse FK order, plus header note `NOTIFY pgrst, 'reload schema';`.
3. **Create `apps/web-platform/supabase/verify/204_factory_orchestrator_state.sql`:**
   - Single `SELECT ... UNION ALL ...` verification sentinel (zero double-quotes in code, ASCII-only — no em-dashes in code, no `E'...'` strings, no unquoted backslashes, passing `verify-sql-string-literals.test.ts`) asserting table existence, `relrowsecurity = true AND relforcerowsecurity = false`, zero policies, `has_table_privilege` denied for `anon`/`authenticated`/`service_role`, `convalidated = true`, and every `factory_*` / `purge_expired_factory_orchestrator_state` RPC having `prosecdef = true`, `search_path=public, pg_temp`, `auth.uid()` guard, zero `PUBLIC`/`anon`/`authenticated` EXECUTE grants, and `service_role` EXECUTE grant.
4. **Register tables in repository governance files:**
   - `scripts/check-tom4-rls-posture.sh`: add `factory_runs`, `factory_approvals`, `factory_action_intents` to `SHAPE_IV` with dark `PA-42 NOT LIVE` comments (CLO `L-G3P-4`).
   - `knowledge-base/legal/data-processing-agreement-template.md`: add dark-annotated clause under Schedule 4 TOM 4 shape (iv) citing exact basename `` `204_factory_orchestrator_state` `` (unpublished internal template outside `docs/legal/*`; zero `docs/legal/*` edits; obey Assertions 18/19/21 of `check-tom4-rls-posture.sh` — avoid unscoped `every|all|each ... table(s)` within 120 chars of `RLS` and never backtick non-live policy/trigger identifiers).
   - `apps/web-platform/test/rls-fuzz/table-grants.ts`: register `factory_runs`, `factory_approvals`, `factory_action_intents` in `INTERNAL` with matching reasons.
5. **Create offline shape test `apps/web-platform/test/supabase-migrations/204-factory-orchestrator-state.test.ts`:** Mirrors `202-credential-broker-b1-b11-stores.test.ts` validating all DDL, RLS, grant, sentinel, RPC, down-guard, and verify-script invariants.

#### Phase 2: Worker PostgREST Adapter, Stub Removal, Atomic Erase & Runner Tunnel Bridge

1. **Extend `apps/factory-orchestrator/worker/src/contracts.ts` and `apps/factory-orchestrator/worker/src/main-guard-do.ts`:**
   - Add `"run_repo_not_configured"` (and `"invalid_dispatch_mode"` if emitted by `runner-tunnel-bridge.ts`) to BOTH `GuardRefusalReason` in `contracts.ts` AND `ALLOWED_GUARD_REFUSAL_REASONS` in `main-guard-do.ts` (`L1023-1071`, lockstep per `hr-type-widening-cross-consumer-grep`). Always construct `new GuardRefusalError(reason, statusCode, message)` with all 3 required arguments.
   - Add optional methods to `RunStateRepository`: `listActiveRunsByTenant?(tenantId: string, limit?: number): Promise<readonly RunState[]>` and `eraseTenantState?(tenantId: string): Promise<{ readonly deletedRuns: number; readonly deletedApprovals: number; readonly deletedIntents: number }>` (optional so existing Gate 1/2 in-memory fakes stay compatible).
   - Add optional fields to `PrivacyEraseResponse`: `readonly cancelledRunCount?: number` and `readonly postgresRowsDeleted?: number` (omitted when `env.runRepo === undefined` so existing `privacy-endpoints.test.ts` T5/T7 `toEqual(...)` assertions stay green).
   - Export `FactoryApprovalPersistencePort` interface (`createApproval`, `decideApproval`, `invalidateOnHeadShaChange`, `consumeApprovalAndCreateIntent`, `transitionActionIntent`).
2. **Extract `installTenantTombstone` in `apps/factory-orchestrator/worker/src/compounding-pipeline.ts`:**
   - Extract `async installTenantTombstone(tenantId: string): Promise<{ readonly tombstoneExpiresAtIso: string; readonly tenantIdHash: string }>` on `CloudflareR2ArtifactStore` (preserving unexpired tombstones on retry + best-effort legacy raw-tenantId key cleanup) and have `purgeTenantArtifacts()` delegate to `this.installTenantTombstone(tenantId)`.
3. **Create `apps/factory-orchestrator/worker/src/supabase-run-repo.ts`:**
   - Zero-dependency Web `fetch()` PostgREST RPC adapter implementing BOTH `RunStateRepository` (with required `listActiveRunsByTenant` + `eraseTenantState`) and `FactoryApprovalPersistencePort`.
   - Validates `supabaseUrl` (`https://` only unless explicit `allowLoopbackHttpForTest: true`), strips trailing slash, pins `redirect: "error"`, enforces bounded timeout via caller-injectable `AbortSignal` / timeout helper, sends `apikey`, `Authorization: Bearer <serviceRoleKey>`, `Content-Type: application/json`, and `Accept: application/json`.
   - Strict response parsing: `getRun` returns `null` only on explicit JSON `null`/empty result and throws on `5xx`/`429`/network error (so CF Workflows `step.do` retries); `transitionRun` maps `version_conflict`/`run_not_found`/`stale_execution_epoch` to `{ ok: false, reason }`; `eraseTenantState(tenantId)` calls `factory_erase_tenant_state({ p_user_id: null, p_tenant_id: tenantId, p_erase_tenant: true })`; omits `terminationReason` when SQL returns `null` (`exactOptionalPropertyTypes: true`); validates `RunState` fields before returning; never logs keys or raw tenant IDs.
4. **Fix Art. 17 tombstone race and idempotent `cancelRun` in `apps/factory-orchestrator/worker/src/workflow.ts`:**
   - In `commitTerminalOutcome()` (`workflow.ts:629-686`), check `await this.isTenantErased(params.tenantId)` BEFORE committing `succeeded`/`timed_out` even when `current !== null` — if erased, transition to `status: "cancelled", terminationReason: "tenant_erased"`.
   - In `CloudflareOrchestratorAdapter.cancelRun(runId)` (`workflow.ts:1119-1146`), catch narrow missing/already-terminated Workflow instance errors (`/not[_ ]found|already[_ ]terminated|cannot terminate/i`) around `this.binding.get(runId)` + `instance.terminate()`, emit warning telemetry, and return cleanly (idempotent cancellation so expired Workflow instances never trap `/erase` in permanent `503`), while rethrowing all other errors.
5. **Upgrade `POST /v1/privacy/tenants/:tenantId/erase` in `apps/factory-orchestrator/worker/src/index.ts`:**
   - Add optional `readonly requireRunRepoForErase?: boolean` to `FactoryWorkerEnv`.
   - Inside `handlePrivacyRequest` `case "erase"` (strictly **after** HMAC verification to preserve auth-before-lookup):
     1. If `env.requireRunRepoForErase === true` and (`env.runRepo === undefined` or `listActiveRunsByTenant`/`eraseTenantState` missing), return `503 { status: "error", reason: "run_repo_not_configured" }`.
     2. Call `await store.installTenantTombstone(tenantId)` FIRST (preserving unexpired TTL on retry) so no concurrent dispatch or callback can advance the tenant during teardown.
     3. If `env.runRepo?.listActiveRunsByTenant` is present: loop bounded batches (`maxBatches = 20`, `batchSize = 100`), call `env.orchestrator.cancelRun(run.runId)` on each active run (failing closed `503 art17_purge_incomplete` if `env.orchestrator === undefined` when active runs exist or if any `cancelRun` throws or if active runs remain after cap), then call `env.runRepo.eraseTenantState(tenantId)` (failing closed `503` on error).
     4. Call `await store.purgeTenantArtifacts(tenantId)` (preserves the tombstone TTL and sweeps/verifies empty; `!verifiedEmpty` → `503 art17_purge_incomplete`).
     5. Return `200` `PrivacyEraseResponse`, including `cancelledRunCount` and `postgresRowsDeleted` ONLY when `env.runRepo !== undefined` (preserving exact `toEqual(...)` parity on existing R2-only `privacy-endpoints.test.ts` T5/T7).
6. **Create `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts`:**
   - Pure zero-dep adapter implementing `dispatchStage()` and `ExternalReconcilePort` (`reconcileByOpKey()`).
   - Discriminated config union:
     - `mode: "staging_sink"` — positive allowlist `dispatch-staging.soleur.ai` only; `reconciler` intentionally `undefined` (stateless sink never synthesizes `not_found`, preventing duplicate re-dispatch on 504/524).
     - `mode: "hetzner_tunnel"` — positive allowlist `^factory-runner(-staging)?\.soleur\.ai$` only; attaches `ExternalReconcilePort` signing `POST <origin>/v1/reconcile` with `CF-Access-Client-Id` / `CF-Access-Client-Secret` + 9-field directional `worker-to-runner` HMAC-SHA256 + `redirect: "error"` + strict `opKey === params.opKey` + closed `kind` validation.
   - Both modes normalize hostnames (`.toLowerCase().replace(/\.+$/, "")`), enforce `https://`, reject credentials/query/fragment/non-443 ports/dot-segments, reject loopback/RFC1918/link-local/metadata/internal hosts, and unconditionally refuse the 5 production hosts (`deploy.soleur.ai`, `ssh.soleur.ai`, `registry.soleur.ai`, `app.soleur.ai`, `deploy-bridge.soleur.ai`).
   - Export `resolveRunnerBridgeConfig(env)` parsing `FACTORY_DISPATCH_MODE` (defaults to `"staging_sink"` when unset so existing staging dispatch sink works identically).
7. **Extract pure `apps/factory-orchestrator/worker/src/cf-runtime.ts` and thin `apps/factory-orchestrator/worker/src/cf-entrypoint.ts`:**
   - Move `CfRuntimeEnv`, `resolveSupabaseRunRepo`, `toWorkerEnv` (setting `requireRunRepoForErase: true` and wiring `runRepo` into BOTH `FactoryWorkerEnv` AND `new CloudflareOrchestratorAdapter(env.FACTORY_WORKFLOW, "eu", telemetry, runRepo)`), `createCfRuntimeHandler`, and `runFactoryWorkflowEntrypoint` into `apps/factory-orchestrator/worker/src/cf-runtime.ts` (ZERO `"cloudflare:workers"` imports — 100% unit-testable in Bun under `no-network.ts` without mocking `"cloudflare:workers"`).
   - Delete inline stub `runRepo` (`L130-L170`) completely from `cf-entrypoint.ts`; keep `cf-entrypoint.ts` as a thin `workerd` shell exporting ONLY `MainGuardDOEntrypoint`, `CallbackInboxDOEntrypoint`, `FactoryRunWorkflowEntrypoint`, and `export default { fetch, queue }`.
   - Extend `CfRuntimeEnv` with optional `FACTORY_SUPABASE_URL?: string`, `FACTORY_SUPABASE_SERVICE_ROLE_KEY?: string`, `FACTORY_DISPATCH_MODE?: string`, `FACTORY_RUNNER_TUNNEL_URL?: string`, `FACTORY_RUNNER_RECONCILE_URL?: string`.
   - When `FACTORY_SUPABASE_URL` or `FACTORY_SUPABASE_SERVICE_ROLE_KEY` is absent/empty: `runFactoryWorkflowEntrypoint` throws `new GuardRefusalError("run_repo_not_configured", 503, ...)`, `/v1/callbacks/stage` returns `503 orchestrator_not_configured`, `/v1/privacy/tenants/:tenantId/erase` returns `503 run_repo_not_configured`, while `GET /health` continues returning `200`.
   - Rebuild `apps/factory-orchestrator/worker/dist/{index,dispatch-sink}.js` via `bun apps/factory-orchestrator/worker/scripts/build-worker.ts` and verify `--check` passes (and `dispatch-sink.js` stays zero-coupled to `index.ts`).

#### Phase 3: Web Platform Privacy Client, `account-delete.ts` Wiring & Terraform `PRIVACY_HMAC_SECRET`

1. **Create `apps/web-platform/server/factory-orchestrator-privacy.ts`:**
   - Pure server module — **DO NOT** add `import "server-only"` (breaks Vitest and esbuild server bundles; zero files in `apps/web-platform/server/` import `"server-only"`, per `c4-writer.ts:8-11`). Uses `node:crypto` (`createHmac`, `createHash`, `randomUUID`). Contains **ZERO** `"dsar-export-*"` quoted literals (`dsar-export-runbook-vocabulary.test.ts`).
   - Reads `process.env.FACTORY_ORCHESTRATOR_URL` and `process.env.PRIVACY_HMAC_SECRET` lazily per call (never cached at module load).
   - 3-state config resolver `resolveFactoryPrivacyConfig()`:
     - Both unset/empty → `{ state: "disabled" }`.
     - Exactly one set, or invalid non-`https://` URL (unless explicit test loopback option), or trailing-dot/prod-forbidden mismatch → `{ state: "misconfigured", reason: "factory_privacy_half_configured" | "factory_privacy_invalid_url" }` (fail-closed!).
     - Both valid → `{ state: "enabled", origin, secret }`.
   - Implements 9-field canonical HMAC-SHA256 signing matching `apps/factory-orchestrator/worker/src/workflow.ts` (`domain: "soleur-factory/v1/privacy"`, `direction: "control-plane-to-worker"`, `method: "POST"`, `path`, `timestampSec`, `nonce`, `opKey`, `executionEpoch: 0`, `sha256(body)`) with `redirect: "error"` and bounded timeout (`15_000 ms`).
   - Exports:
     - `eraseFactoryTenant(tenantId, opts?)`: handles `disabled` → `{ status: "skipped" }`, `misconfigured` → `{ status: "error", reason }`, `enabled` → calls `POST /v1/privacy/tenants/:tenantId/erase` with up to 3 bounded retries on `503 art17_purge_incomplete` (idempotent tombstone TTL preserved); validates response schema (`status === "erased" && verifiedEmpty === true`); never logs raw `tenantId` or secret.
     - `exportFactoryTenantManifest(tenantId, opts?)` and `buildFactoryOrchestratorDsarArtifact(tenantId, opts?)`: handles `disabled` → `{ status: "skipped" }`, `misconfigured` → throws fail-closed error, `enabled` → loops `POST /v1/privacy/tenants/:tenantId/export-manifest` while `page.truncated === true` with stalled/missing-cursor guard, `MAX_PAGES = 200` cap, `AbortSignal` propagation, strict cross-tenant ownership verification (`page.tenantId === expectedUserId` and every `artifact.key` matches `^v1/[^/]+/${expectedUserId}/`, else throws cross-tenant error), returning deterministic payload for archive path `factory-orchestrator/manifest.json` (ready for 5-line `dsar-export.ts` wiring in the `#14053` `EC-5` legal-lockstep PR).
2. **Wire `apps/web-platform/server/account-delete.ts` (CRITICAL ORDERING: Worker erase BEFORE Postgres DB backstop!):**
   - **Step 3.9995 (strictly inside `if (!membersRemain)`, after step 3.999 `erase_credential_broker_b1_b11_user` and AFTER step 3.91 `anonymise_workspace_members` has already removed the user's membership row):**
     - Call `eraseFactoryTenant(userId)` FIRST so the Worker installs the 30d tombstone, enumerates active `factory_runs` while they are still present in Postgres, cancels every active Cloudflare Workflow, calls `runRepo.eraseTenantState`, and purges/verifies R2.
     - If `{ status: "skipped" }` (both env vars unset, `PA-42 NOT LIVE`): zero side effects, zero logs, zero return-shape change (`expect(result).toEqual({ success: true })` preserved!).
     - If `{ status: "error", reason }` (half-configured, network error, `503 art17_purge_incomplete` after retries, non-200): emit `reportSilentFallback(null, { feature: "account-delete", op: "factory-orchestrator-erasure", tags: { erasure_outcome: reason }, extra: { workspaceIdHashPrefix, reason }, message: "Factory Orchestrator Art. 17 erasure failed" })` and return `{ success: false, error: "Account deletion failed at factory-orchestrator-erasure. Please try again." }` BEFORE deleting Postgres rows or calling `auth.admin.deleteUser` (so retries can still cancel active Workflows!).
   - **Step 3.9996 (unconditional, after Step 3.9995 and before step 4 `auth.admin.deleteUser`):**
     - Call `service.rpc("factory_erase_tenant_state", { p_user_id: userId, p_tenant_id: userId, p_erase_tenant: !membersRemain })` unconditionally on every account deletion (scrubs `requested_by`/`approved_by` and expires `'pending'`/`'approved'` requests by `userId` across all co-member workspaces, and serves as an idempotent DB backstop for solo workspaces when the Worker is disabled). Always fail closed on RPC error (matching step 3.999): emit `reportSilentFallback(null, { feature: "account-delete", op: "factory-orchestrator-db-erasure", extra: { workspaceIdHashPrefix, errorCode } })` and return `{ success: false, error: "Account deletion failed at factory-orchestrator-db-erasure. Please try again." }`.
     - **Sentinel hygiene verified:** ZERO `tags: { kind: ... }` literals, ZERO `cause:` property names in `account-delete.ts` (`sentry-workspace-tree-erasure-kinds-op-contract.test.ts`), ZERO `"dsar-export-*"` literals (`dsar-export-runbook-vocabulary.test.ts`), and `gitDataErasurePending` remains omitted on happy path (`expect(result).toEqual({ success: true })`).
   - Document commented-out `# FACTORY_ORCHESTRATOR_URL=` and `# PRIVACY_HMAC_SECRET=` (with `PA-42 NOT LIVE` fail-closed note) in `apps/web-platform/.env.example`. Do **not** add to `verify-required-secrets.sh` and append the 4 Factory secret names (`PRIVACY_HMAC_SECRET`, `FACTORY_ORCHESTRATOR_URL`, `FACTORY_DISPATCH_HMAC_SECRET`, `FACTORY_SUPABASE_SERVICE_ROLE_KEY`) to `SERVER_SECRETS` + set-level checks in `apps/web-platform/test/agent-env.test.ts`.
3. **Provision `PRIVACY_HMAC_SECRET` in `apps/factory-orchestrator/infra/`:**
   - `variables.tf`: add `resource "random_password" "privacy_hmac_secret" { length = 48; special = false }`.
   - `worker.tf`: add `{ type = "secret_text", name = "PRIVACY_HMAC_SECRET", text = random_password.privacy_hmac_secret.result }` to `cloudflare_workers_script.factory_orchestrator.bindings` (never on `factory_dispatch_sink`).
   - `access.tf`: add `resource "doppler_secret" "privacy_hmac_secret"` (`project = "soleur"`, `config = doppler_config.factory_staging.name`, `name = "PRIVACY_HMAC_SECRET"`, `value = random_password.privacy_hmac_secret.result`).
   - `main.test.sh`: pin exact-1 `("secret_text", "PRIVACY_HMAC_SECRET")` -> `random_password.privacy_hmac_secret.result` on `factory_orchestrator`, exact-1 `random_password.privacy_hmac_secret`, and exact-1 `doppler_secret.privacy_hmac_secret` (`project = "soleur"`, `config = doppler_config.factory_staging.name`, `name = "PRIVACY_HMAC_SECRET"`, `value = random_password.privacy_hmac_secret.result`, also included in the resource-count floor); add negative mutation self-tests `M36_drop_privacy_hmac_binding`, `M37_alias_privacy_hmac_to_main_guard`, `M38_privacy_hmac_doppler_misroute` with unique `old` anchors (`txt.count(old) == 1`).
   - Zero edits to `outputs.tf`, `dispatch-sink.tf`, `storage.tf`, or `apps/web-platform/infra/tunnel.tf`. Zero live `terraform apply`.

#### Phase 4: Opt-In Gate 3 Live Staging DR Drill Harness

1. **Create `apps/factory-orchestrator/worker/scripts/live-staging-dr-drill.ts`:**
   - Guard CLI entry with `if (import.meta.main)`. Import `ALLOWED_STAGING_ACCOUNT_ID`, `FORBIDDEN_KEYWARD_ACCOUNT_ID`, `FORBIDDEN_LEGACY_ACCOUNT_ID`, and `ALLOWED_STAGING_HOST` from `./live-staging-smoke.ts` (single source of truth; no duplicated account/host constants).
   - Export `assertStagingDrDrillSafe(argv, env)` enforcing:
     - Explicit `--live` flag required (`live_flag_required`).
     - `CF_ACCOUNT_ID === ALLOWED_STAGING_ACCOUNT_ID` (`66d4f93f7397f196544e9fe84c3557c2`; explicitly refuses Keyward & legacy account IDs).
     - Positive staging URL allowlists: `FACTORY_WORKER_URL` on `^https://soleur-factory-orchestrator-staging\.[a-z0-9-]+\.workers\.dev$`, `FACTORY_STAGING_DISPATCH_URL` on `ALLOWED_STAGING_HOST` (`dispatch-staging.soleur.ai`), `FACTORY_SUPABASE_URL` on `^https://[a-z0-9-]+\.supabase\.co$` (refusing prod Supabase ref if provided via `PROD_SUPABASE_PROJECT_REF` / rejecting all 5 prod hosts `deploy/ssh/registry/app/deploy-bridge.soleur.ai`, `http://`, non-443 ports, trailing-dot hostnames, embedded creds).
     - Synthetic tenant ID allowlist: `^tenant-staging-(synthetic|dr-[a-z0-9-]{1,32})$` (exact match with migration `204` allowlist!).
   - Export pure DI runner `runStagingDrDrill(deps)` accepting injectable `fetch`, `SupabasePostgrestRunStateRepository`, `nowMs` clock, and `tenantId` — deterministically checking all 7 `ADR-344 §2.3` objectives:
     - `DR-1`: Committed approvals & `AuthorizedActionIntent` RPO = 0 (create → approve → atomic consume → re-read after simulated restart).
     - `DR-2`: Committed `RunState` RPO = 0 (create → OCC transition → re-read; verify version monotonic).
     - `DR-3`: Diagnostic telemetry RPO <= 5 min (`<= 300_000 ms` queue/log delivery ceiling verified via structured event timestamps + `/health` check).
     - `DR-4`: Workflow recovery RTO <= 15 min (`<= 900_000 ms` elapsed via injected `nowMs` clock) + `executionEpoch` increment rejecting stale epoch (`409` / `stale_execution_epoch`).
     - `DR-5`: Substrate recovery RTO <= 60 min (`<= 3_600_000 ms`) + privacy erase/tombstone verification (`200 verifiedEmpty: true`).
     - `DR-6`: Zero duplicate deploy/charge on `AuthorizedActionIntent` replay (`reconciled` idempotent replay).
     - `DR-7`: Zero unauthorized side effects (bad HMAC → `401`; erased tenant callback → `410 tenant_erased`).
   - Mandatory `finally` cleanup deleting synthetic DR Postgres rows (`eraseTenantState`) and calling privacy erase on synthetic tenant; outputs allowlisted non-secret JSON verdict (`{ ok, checks: [...] }`).
2. **Add `apps/factory-orchestrator/worker/test/live-staging-dr-drill.test.ts`:** Runs under `bun test --preload ./test/no-network.ts`, testing `assertStagingDrDrillSafe` refusal matrix (missing `--live`, Keyward/legacy account, prod hosts, trailing dot, non-synthetic tenant) AND `runStagingDrDrill` positive + negative RTO-exceeded (`> 900_000 ms` / `> 3_600_000 ms`) + `DR-7` failure cases with injected clock and mock transports.

#### Phase 5: C4 Architecture Diagrams & Encryption Posture Ledger

1. **Edit `knowledge-base/engineering/architecture/diagrams/model.c4`:**
   - Under `platform.infra`, add `factoryOrchestrator` (container), `factoryArtifactStore` (database), and `factoryStateStore` (database) with accurate Gate 3 runtime prep / `PA-42 NOT LIVE` descriptions (preserving all 9 `c4-count-parity.test.sh` clause strings byte-for-byte!).
   - Add 5 edges: `platform.webapp.api -> platform.infra.factoryOrchestrator`, `platform.infra.factoryOrchestrator -> platform.infra.factoryArtifactStore`, `platform.infra.factoryOrchestrator -> platform.infra.factoryStateStore`, `platform.infra.factoryOrchestrator -> platform.infra.tunnel`, `platform.infra.factoryOrchestrator -> sentry`.
2. **Edit `knowledge-base/engineering/architecture/diagrams/views.c4`:**
   - Include `platform.infra.factoryOrchestrator`, `platform.infra.factoryArtifactStore`, and `platform.infra.factoryStateStore` inside `view containers of platform` (zero disconnected boxes per `#7332`).
3. **Regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json`:**
   - Run `bash scripts/regenerate-c4-model.sh` and verify `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` pass.
4. **Update `scripts/encryption-posture-ledger.json`:**
   - Add two new `connections[]` rows (preserving strict `additionalProperties: false`, Guard 3a non-test file resolution, `disclosed_as: "not-publicly-claimed"`, and MB-P2 polarity):
     1. `"web-platform server -> factory-orchestrator Worker (privacy API)"` (`min_tls_version: "1.2"`, `cert_verification: "on"`, `pqc_kex: "classical-exception"`, `pqc_exception` with `tracking_issue: "#14038"`, `expires_on: "2027-03-06"`).
     2. `"factory-orchestrator Worker -> Supabase PostgREST (factory_* RPCs)"` (`min_tls_version: "1.2"`, `cert_verification: "on"`, `pqc_kex: "vendor-blocked"`, `pqc_evidence` >= 8 chars, **no** `pqc_exception`).
   - Verify `python3 scripts/lint-encryption-posture.py` exits 0.

## Files to Create

- `apps/web-platform/supabase/migrations/204_factory_orchestrator_state.sql`
- `apps/web-platform/supabase/migrations/204_factory_orchestrator_state.down.sql`
- `apps/web-platform/supabase/verify/204_factory_orchestrator_state.sql`
- `apps/web-platform/test/supabase-migrations/204-factory-orchestrator-state.test.ts`
- `apps/factory-orchestrator/worker/src/supabase-run-repo.ts`
- `apps/factory-orchestrator/worker/src/cf-runtime.ts`
- `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts`
- `apps/factory-orchestrator/worker/scripts/live-staging-dr-drill.ts`
- `apps/factory-orchestrator/worker/test/supabase-run-repo.test.ts`
- `apps/factory-orchestrator/worker/test/runner-tunnel-bridge.test.ts`
- `apps/factory-orchestrator/worker/test/live-staging-dr-drill.test.ts`
- `apps/web-platform/server/factory-orchestrator-privacy.ts`
- `apps/web-platform/test/server/factory-orchestrator-privacy.test.ts`

## Files to Edit

- `apps/factory-orchestrator/worker/src/contracts.ts`
- `apps/factory-orchestrator/worker/src/main-guard-do.ts`
- `apps/factory-orchestrator/worker/src/compounding-pipeline.ts`
- `apps/factory-orchestrator/worker/src/workflow.ts`
- `apps/factory-orchestrator/worker/src/index.ts`
- `apps/factory-orchestrator/worker/src/cf-entrypoint.ts`
- `apps/factory-orchestrator/worker/dist/index.js` (rebuilt via `build-worker.ts`)
- `apps/factory-orchestrator/worker/dist/dispatch-sink.js` (verified parity via `build-worker.ts`)
- `apps/factory-orchestrator/worker/test/privacy-endpoints.test.ts`
- `apps/factory-orchestrator/infra/variables.tf`
- `apps/factory-orchestrator/infra/worker.tf`
- `apps/factory-orchestrator/infra/access.tf`
- `apps/factory-orchestrator/infra/main.test.sh`
- `apps/web-platform/server/account-delete.ts`
- `apps/web-platform/.env.example`
- `apps/web-platform/test/account-delete.test.ts`
- `apps/web-platform/test/agent-env.test.ts`
- `apps/web-platform/test/rls-fuzz/table-grants.ts`
- `scripts/check-tom4-rls-posture.sh`
- `scripts/encryption-posture-ledger.json`
- `knowledge-base/legal/data-processing-agreement-template.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`
- `knowledge-base/engineering/architecture/diagrams/views.c4`
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated via `scripts/regenerate-c4-model.sh`)

## Alternative Approaches Considered

| Alternative | Why Rejected | Tracking Issue (if Deferred) |
|---|---|---|
| Cloudflare Hyperdrive + Node TCP `pg` driver in Worker | Requires `nodejs_compat`, external npm deps (breaking zero-dep `Bun.build({ target: "browser" })`), and new TF resource types outside `main.test.sh` closed sets (CTO T1). | Not deferred (rejected permanently in favor of PostgREST `SECURITY DEFINER` RPCs). |
| Altering `public.approval_request` (`180`/`189`/`198`/`199`) | Tightly coupled to `public.conversations` (`conversation_id NOT NULL`) and 8-tool `tool_name` CHECK pinned by migration 198/199 tests (CTO T1). | Not deferred (dedicated `factory_approvals` + `factory_action_intents` tables implement ADR-309 cleanly). |
| Editing `apps/web-platform/server/dsar-export.ts` and `dsar-export-allowlist.ts` in this PR | Hard-fails required CI check `quality-guards` (`enforce-legal-lockstep`) unless all four `docs/legal/*` + `compliance-posture.md` files are modified in lockstep, which violates the zero-`docs/legal/*` constraint while `PA-42` is `NOT LIVE` (CTO T2, CLO `L-G3P-1`). | Tracked under `#14053` (`EC-4`/`EC-5` Gate 3 legal-lockstep activation PR) and `#14038` (both OPEN). |
| Provisioning `FACTORY_SUPABASE_*` TF variables now | Required TF vars without defaults violate `hr-tf-variable-no-operator-mint-default` and break `terraform plan` before Doppler provisioning; optional empty strings cause Cloudflare API 400s on `secret_text` (CTO T3). | Tracked under `#14038` / `#14053` (Gate 3 live staging cutover PR). |
| Modifying `apps/web-platform/infra/tunnel.tf` or retiring `dispatch-sink.tf` now | Out of scope for offline prep; live Hetzner runner receiver service and Cloudflare Tunnel ingress cutover require operator-authorized staging/prod apply (CTO T4). | Tracked under `#14038` / `#14053`. |

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - *Live account deletion breakage (while `PA-42` is disabled):* An env-unset regression in `account-delete.ts` blocks 100% of existing solo and co-member users from deleting their accounts today (`deleteAccount` returns `{ success: false }`).
  - *Co-member workspace destruction (when armed):* Firing tenant-wide `POST /v1/privacy/tenants/:tenantId/erase` or active-run cancellation when `membersRemain === true` wipes surviving co-members' workspace artifacts and installs a 30-day workspace tombstone blocking all their Factory runs.
  - *Zombie post-deletion runs or silent Art. 17 skip:* Half-configured env vars failing open, or a waking `step.waitForEvent` committing after tombstone install, lets an autonomous Factory run keep mutating a deleted founder's repository or leaves orphaned personal data while claiming deletion succeeded.
  - *Stale/replayed ADR-309 approval execution:* An OCC `version`/`executionEpoch` defect in `factory_transition_run` or `factory_consume_approval_and_create_intent` executes a superseded or revoked approval, violating Soleur's *"You approve every change before it ships"* covenant.
- **If this leaks, the user's data / workflow / credentials are exposed via:**
  - *Agent sandbox env leak:* `PRIVACY_HMAC_SECRET` or `FACTORY_SUPABASE_SERVICE_ROLE_KEY` leaking into `AGENT_ENV_ALLOWLIST` (`apps/web-platform/server/agent-env.ts`), `outputs.tf`, `plain_text` Worker bindings, or Worker `invocation_logs` would let a prompt-injected agent forge cross-tenant `/v1/privacy/tenants/:id/{erase,export-manifest}` calls or bypass RLS across all tenants.
  - *Cross-tenant Postgres / manifest leakage:* Permissive RLS or missing `tenant_id` ownership check in `SupabasePostgrestRunStateRepository` or `exportFactoryTenantManifest` would expose Tenant A's project/repo/approval metadata to Tenant B.
  - *Raw subject-ID PII in telemetry/DR logs:* Emitting raw `userId`/`tenantId` instead of 8-hex `idHashPrefix` / SHA-256 hash in Sentry or DR drill logs de-pseudonymizes erased subjects (ADR-029).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A single broken account deletion, single co-member workspace wipe, single unapproved/post-deletion repository mutation, or single cross-tenant secret/data leak is trust- and GDPR-fatal for a 3–5 design-partner cohort; `requires_cpo_signoff: true` is set, CPO sign-off (C1–C6) was obtained at plan time, and `soleur:engineering:review:user-impact-reviewer` will run at review time.

## Observability

```yaml
liveness_signal:
  what: "Factory Orchestrator Worker /health endpoint (HTTP 200 status=ok, surface=factory-orchestrator-gate2) + Cloudflare Workers Logs + account-delete Sentry capture surface (steps 3.9995 & 3.9996)"
  cadence: "per-request (health probe on demand; account-delete and privacy endpoints emit per invocation)"
  alert_target: "Layer 2 (pino -> Sentry mirror via reportSilentFallback) on web-platform (feature=account-delete, op=factory-orchestrator-erasure / factory-orchestrator-db-erasure) and Cloudflare Workers Logs (not yet alert-routed while PA-42 remains NOT LIVE; Sentry/Better Stack alert routing tracked under #14038 Gate 3 live activation)"
  configured_in: "apps/factory-orchestrator/worker/src/index.ts (GET /health), apps/factory-orchestrator/infra/worker.tf (observability.enabled=true, invocation_logs=false), apps/web-platform/server/account-delete.ts (reportSilentFallback)"

error_reporting:
  destination: "Layer 2 (pino -> Sentry mirror via reportSilentFallback(null, ...)) on web-platform and structured JSON telemetry via apps/factory-orchestrator/worker/src/telemetry.ts to Cloudflare Workers Logs"
  fail_loud: "HTTP 503 { reason: run_repo_not_configured | privacy_not_configured | art17_purge_incomplete } or 409 { reason: tenant_erase_refused } on Factory Worker; { success: false, error: 'Account deletion failed. Please try again.' } + Layer 2 reportSilentFallback Sentry capture on web-platform"

failure_modes:
  - mode: "Supabase PostgREST unreachable or FACTORY_SUPABASE_* unbound on Factory Worker"
    detection: "In-worker structured telemetry event (code=run_repo_not_configured / supabase_rpc_error, hashed tenantId) + HTTP 503 response on /v1/callbacks/stage and /v1/privacy/tenants/:id/erase"
    alert_route: "un-routed (PA-42 NOT LIVE; Cloudflare Workers Logs + Layer 2 web-platform Sentry capture; Gate 3 live alert routing tracked under #14038)"
  - mode: "Half-configured FACTORY_ORCHESTRATOR_URL / PRIVACY_HMAC_SECRET on web-platform"
    detection: "reportSilentFallback(null, { feature: 'account-delete', op: 'factory-orchestrator-erasure', tags: { erasure_outcome: 'factory_privacy_half_configured' } }) at step 3.9995"
    alert_route: "un-routed (PA-42 NOT LIVE; captured in Layer 2 Sentry web-platform project; dedicated Sentry alert rule tracked under #14038)"
  - mode: "Factory Art. 17 erasure returns 503 art17_purge_incomplete or Postgres erase/scrub fails (steps 3.9995 / 3.9996)"
    detection: "In-worker art17_purge_incomplete event (phase, cause, errName, deletedCount, pagesScanned, tenantIdHash) + web-platform Layer 2 reportSilentFallback(null, { feature: 'account-delete', op: 'factory-orchestrator-erasure' | 'factory-orchestrator-db-erasure' })"
    alert_route: "un-routed (PA-42 NOT LIVE; fail-closed abort before auth.admin.deleteUser + Layer 2 Sentry capture; dedicated Sentry alert rule tracked under #14038)"
  - mode: "Stale executionEpoch or erased-tenant callback races parked Workflow"
    detection: "In-worker structured refusal (409 stale_execution_epoch / 410 tenant_erased) + commitTerminalOutcome isTenantErased guard"
    alert_route: "un-routed (PA-42 NOT LIVE; Cloudflare Workers Logs; Gate 3 live alert routing tracked under #14038)"

logs:
  where: "Cloudflare Workers Logs (apps/factory-orchestrator/infra/worker.tf observability.enabled=true, invocation_logs=false — zero raw bodies/headers) and Layer 1/Layer 2 web-platform pino JSON stdout mirrored to Better Stack / Sentry (zero SSH required)"
  retention: "Cloudflare Workers Logs retention per Workers Paid plan; web-platform Sentry 90d / Better Stack per DPD §2.3(m)"

discoverability_test:
  command: node apps/factory-orchestrator/worker/scripts/probe-health.ts
  expected_output: '"status":"ok"'
```

## Encryption Posture

```yaml
at_rest:
  - store: supabase.prd (public.factory_runs, public.factory_approvals, public.factory_action_intents — dark zero-row tables, migration 204)
    mechanism: "provider-managed:supabase-postgres-aes256"
    evidence: "Supabase SOC 2 Type II & EU eu-west-1 AES-256 volume encryption attestation (https://supabase.com/security, retrieved_on 2026-07-24; scripts/encryption-posture-ledger.json non_iac_stores[supabase.prd])"
    defends_against: "Physical storage media compromise or raw EBS snapshot theft at the Supabase EU host layer"
    does_not_defend: "A leaked SUPABASE_SERVICE_ROLE_KEY or FACTORY_SUPABASE_SERVICE_ROLE_KEY, a SQL injection/logic flaw inside a SECURITY DEFINER RPC, or unauthorized access to Supabase backups"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:Supabase manages underlying AWS EBS volume encryption without customer-accessible block-device inspection; RLS/grant posture verified via apps/web-platform/supabase/verify/204_factory_orchestrator_state.sql"
  - store: cloudflare_r2_bucket.factory_artifact_store_eu (soleur-factory-artifacts-staging-eu)
    mechanism: "provider-managed:cloudflare-r2-aes256-gcm-eu"
    evidence: "Cloudflare Trust Hub SOC 2 Type II attestation (https://www.cloudflare.com/trust-hub/compliance-resources/soc-2/, retrieved_on 2026-07-24; apps/factory-orchestrator/infra/storage.tf jurisdiction=eu)"
    defends_against: "Physical disk seizure at EU R2 edge facilities and non-EU bucket placement drift"
    does_not_defend: "A leaked Cloudflare R2 API token or Worker binding compromise; provider-managed keys are not customer-held; R2 keeps no object versions"
    disclosed_as: not-publicly-claimed
    live_verification: "available"

in_transit:
  - connection: "web-platform server -> factory-orchestrator Worker (POST /v1/privacy/tenants/:tenantId/{erase,export-manifest})"
    enforced_at: "apps/web-platform/server/factory-orchestrator-privacy.ts; apps/web-platform/server/account-delete.ts; apps/factory-orchestrator/worker/src/index.ts; apps/factory-orchestrator/infra/worker.tf"
    tls: "HTTPS / TLS 1.2+ (Cloudflare edge tls_1_3=on) + 9-field directional HMAC-SHA256 (soleur-factory/v1/privacy) + redirect: error"
    cert_verification: on
    does_not_defend: "Cloudflare edge TLS termination, a leaked PRIVACY_HMAC_SECRET, or classical TLS 1.2 fallback on workers.dev edge"
    disclosed_as: not-publicly-claimed
  - connection: "factory-orchestrator Worker -> Supabase EU PostgREST (/rest/v1/rpc/factory_*)"
    enforced_at: "apps/factory-orchestrator/worker/src/supabase-run-repo.ts; apps/factory-orchestrator/worker/src/cf-entrypoint.ts; apps/web-platform/supabase/migrations/204_factory_orchestrator_state.sql"
    tls: "HTTPS / TLS 1.2+ (Supabase PostgREST edge) + Bearer service_role auth + redirect: error"
    cert_verification: on
    does_not_defend: "A leaked FACTORY_SUPABASE_SERVICE_ROLE_KEY, Supabase edge TLS termination, or classical TLS KEX while Supabase edge lacks ML-KEM (vendor-blocked)"
    disclosed_as: not-publicly-claimed
  - connection: "factory-orchestrator Worker -> staging sink / future Hetzner runner bridge (runner-tunnel-bridge.ts)"
    enforced_at: "apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts; apps/factory-orchestrator/worker/src/workflow.ts; apps/factory-orchestrator/infra/dispatch-sink.tf; apps/factory-orchestrator/infra/access.tf"
    tls: "HTTPS / TLS 1.2+ (soleur.ai tls_1_3=on, zero_rtt=off) + Cloudflare Access service token + 9-field directional HMAC-SHA256 + redirect: error"
    cert_verification: on
    does_not_defend: "Cloudflare edge TLS termination, a leaked Access service token + FACTORY_DISPATCH_HMAC_SECRET pair, or classical TLS 1.2 fallback on soleur.ai"
    disclosed_as: not-publicly-claimed
```

*(Ledger parity note: In `scripts/encryption-posture-ledger.json`, the first connection carries `pqc_kex: "classical-exception"` with `pqc_exception` `expires_on: "2027-03-06"` matching the `workers.dev` precedent; the second carries `pqc_kex: "vendor-blocked"` with `pqc_evidence` and NO `pqc_exception` matching the Supabase precedent; the third is already ledgered under `factory-orchestrator / staging-smoke -> dispatch-staging.soleur.ai` with `runner-tunnel-bridge.ts` added to `enforced_at`.)*

## Infrastructure (IaC)

### Terraform changes

- **Root:** Existing `apps/factory-orchestrator/infra/` (R2 remote state backend `soleur-terraform-state`, key `factory-orchestrator/terraform.tfstate`, main `Soleur` account `66d4f93f7397f196544e9fe84c3557c2` per `hr-every-new-terraform-root-must-include-an`).
- **Providers & locked versions (`.terraform.lock.hcl` — zero new providers):** `cloudflare/cloudflare ~> 5.30` (`5.30.0`), `DopplerHQ/doppler ~> 1.21` (`1.24.0`), `hashicorp/random ~> 3.6` (`3.9.1`).
- **Resources added:**
  - `apps/factory-orchestrator/infra/variables.tf`: `resource "random_password" "privacy_hmac_secret" { length = 48; special = false }` (provider-minted per `hr-tf-variable-no-operator-mint-default`; zero new input variables; `VARIABLES` remains closed at `{cf_factory_api_token, doppler_token_tf, worker_origin}`).
  - `apps/factory-orchestrator/infra/worker.tf`: `{ type = "secret_text", name = "PRIVACY_HMAC_SECRET", text = random_password.privacy_hmac_secret.result }` in `cloudflare_workers_script.factory_orchestrator.bindings` (never bound on `factory_dispatch_sink`).
  - `apps/factory-orchestrator/infra/access.tf`: `resource "doppler_secret" "privacy_hmac_secret"` pinning literal `project = "soleur"`, `config = doppler_config.factory_staging.name` (`dev_factory_staging`), `name = "PRIVACY_HMAC_SECRET"`, `value = random_password.privacy_hmac_secret.result` (zero `doppler secrets set` CLI steps per `hr-all-infrastructure-provisioning-servers`).
- **Zero GitHub PATs:** Compliant with `hr-github-app-auth-not-pat`.
- **Sensitive variables:** Unchanged (`cf_factory_api_token`, `doppler_token_tf` sourced from Doppler service token; zero new `TF_VAR_*`).

### Apply path

- **Zero live cloud mutations in this PR.** All HCL changes are validated offline via `bash apps/factory-orchestrator/infra/main.test.sh` (`terraform fmt -check -recursive`, `terraform init -backend=false`, `terraform validate`, `build-worker.ts --check`, and 38 negative HCL mutation controls `M1`–`M38`).
- `.pr-plan-skip` keeps automated PR plans off this staging root. Future live staging apply is cloud-API-only (no host replace, no SSH, zero production downtime) and gated behind explicit per-command authorization (`hr-menu-option-ack-not-prod-write-auth`) and `#14053`.

### Host fan-out

- **None.** Zero Hetzner hosts, zero `terraform_data` SSH provisioners, and zero `apps/web-platform/infra/tunnel.tf` resources are modified.

### Distinctness / drift safeguards

- `local.cf_account_id = "66d4f93f7397f196544e9fe84c3557c2"` is non-overridable (`Soleur` account only; `main.test.sh` bans Keyward `ef4cdddb9aae42cb52055c99a4e8b912` and legacy `4d5ba6f096b2686fbdd404167dd4e125`).
- `doppler_config.factory_staging` (`soleur` / `dev` / `dev_factory_staging`) is a non-inheriting dev config, strictly isolated from `prd` (pinned by `M12` + new `M38`).
- `lifecycle { prevent_destroy = true }` remains on `cloudflare_workers_script.factory_orchestrator` and `cloudflare_r2_bucket.factory_artifact_store_eu`.
- Secret values (`random_password.privacy_hmac_secret.result`) are stored in the R2-encrypted Terraform state (`soleur-terraform-state`) and excluded from `outputs.tf` (`OUTPUTS_PINNED` + `SECRET_OUTPUT_RE`).

### Vendor-tier reality check

- Cloudflare Workers Paid ($5/month) is already active on main `Soleur` account `66d4f93f...` (confirmed in Gate 2 PR `#14213`), supporting Workflows, SQLite Durable Objects, Queues, and R2. No paid-tier feature gate (`count = ...`) or vendor upgrade is required.

## Architecture Decision (ADR/C4)

### ADR

- **No new ADR needed.** All architectural decisions in this slice implement already-recorded ADRs: `ADR-344` (`status: adopting` — stays `adopting` until live Gate 3 DR drill and `#14053` `L1a` clear), `ADR-309` (durable action-bound approval semantics), `ADR-331` (same-account Tunnel + Access gate), `ADR-303` (zero Data API grants), and `ADR-140` (encryption posture ledger).

### C4 views

All three model files (`knowledge-base/engineering/architecture/diagrams/{spec.c4,model.c4,views.c4}`) were read in full prior to planning:

- **External actors checked:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — no new external human actor introduced (Factory Orchestrator is triggered by `platform.webapp.api` on behalf of `founder`, already modeled).
- **External systems checked:** `cloudflare` (already modeled at `model.c4:582`), `sentry` (already modeled), `doppler` (already modeled), `github` (already modeled) — no new external vendor introduced.
- **Containers / data stores added under `platform.infra` (`model.c4`):**
  1. `factoryOrchestrator = container "Factory Orchestrator Worker (Staging)"` — Cloudflare Workers + Workflows (EU) + `MainGuardDO`/`CallbackInboxDO` + Queues (EU); explicitly notes Gate 3 runtime prep, `PA-42 NOT LIVE` for customer personal data pending `#14053`, and legacy `~74` Inngest crons untouched.
  2. `factoryArtifactStore = database "Factory Artifact Store (R2 EU)"` — `soleur-factory-artifacts-staging-eu`, `jurisdiction: eu`, 30d/90d lifecycle + `erased-tenants-30d` SHA-256 tombstones, synthetic staging only.
  3. `factoryStateStore = database "Factory State Store"` — Supabase EU Postgres `factory_runs`, `factory_approvals`, `factory_action_intents` (migration `204`), dark zero-row `SHAPE_IV` RPC-only tables.
- **Edges added (`model.c4`, all endpoints included in `view containers of platform` in `views.c4`):**
  1. `platform.webapp.api -> platform.infra.factoryOrchestrator` — Art. 17 solo-workspace erasure & active-run cancel via `PRIVACY_HMAC_SECRET` (disabled no-op while `PA-42 NOT LIVE`; Art. 15 manifest client staged in `factory-orchestrator-privacy.ts`).
  2. `platform.infra.factoryOrchestrator -> platform.infra.factoryArtifactStore` — R2 EU binding (pre-redacted evidence & 30d erasure tombstones).
  3. `platform.infra.factoryOrchestrator -> platform.infra.factoryStateStore` — HTTPS PostgREST `service_role`-only `SECURITY DEFINER` RPCs (fail-closed `503` when unbound).
  4. `platform.infra.factoryOrchestrator -> platform.infra.tunnel` — Gate 3 `runner-tunnel-bridge.ts` seam prepared; live staging still uses disposable `dispatch-staging.soleur.ai`.
  5. `platform.infra.factoryOrchestrator -> sentry` — Allowlisted structured error telemetry (zero secrets, hashed tenant IDs).
- **Views updated (`views.c4`):** Add `platform.infra.factoryOrchestrator`, `platform.infra.factoryArtifactStore`, and `platform.infra.factoryStateStore` to `view containers of platform` (L1 `view context` unchanged; `#7332` zero-disconnected-box rule satisfied).
- **Artifact regeneration & gates:** Run `bash scripts/regenerate-c4-model.sh` to update `model.likec4.json`, then verify `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` pass green (preserving all 9 `C1..C9` prose counts untouched).

### Sequencing

- `ADR-344` remains `status: adopting` in this PR and transitions `adopting -> accepted` only after `#14053` clears external counsel sign-off, live staging DR drill passes, and Gate 3 cutover lands.

## Guard Contract

### Guard 1 — `PRIVACY_HMAC_SECRET` Terraform Binding & Doppler Isolation Guard (`apps/factory-orchestrator/infra/main.test.sh`)

**Property.** The Factory Orchestrator Worker binds `PRIVACY_HMAC_SECRET` exclusively as a `secret_text` pointing to its own dedicated `random_password.privacy_hmac_secret.result` (never aliasing another HMAC secret and never bound to `factory_dispatch_sink`), and mirrors that same value strictly into Doppler `soleur` / `dev_factory_staging`.

**Assembly.** The structural chokepoint is the HCL AST scanner `scan_files()` in `apps/factory-orchestrator/infra/main.test.sh`, which parses EVERY `*.tf` file under `apps/factory-orchestrator/infra/`, walks every `cloudflare_workers_script` `bindings` object list (via `parse_object_list`), every `random_password` resource, and every `doppler_secret` resource, and runs an inline mutation harness verifying each invariant fails closed against mutated copies of the real HCL tree.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the `PRIVACY_HMAC_SECRET` entry from `cloudflare_workers_script.factory_orchestrator.bindings` in `worker.tf` (`M36_drop_privacy_hmac_binding`) | RED |
| 2 | Replace `random_password.privacy_hmac_secret.result` with `random_password.main_guard_internal_secret.result` on `PRIVACY_HMAC_SECRET` in `worker.tf` (`M37_alias_privacy_hmac_to_main_guard`) | RED |
| 3 | Change `doppler_secret.privacy_hmac_secret.config` from `doppler_config.factory_staging.name` to `"prd"` in `access.tf` (`M38_privacy_hmac_doppler_misroute`) | RED |
| 4 | Run `scan_files()` against an empty temp directory with zero `.tf` files (`M23_empty_dir_floor` — guards against vacuous "0 checked, exit 0" dispatch) | RED |
| 5 | Append a second unauthorized `PRIVACY_HMAC_SECRET` binding onto `factory_dispatch_sink` after the compliant `factory_orchestrator` binding (`M21_sink_unauthorized_binding`) | RED |

### Guard 2 — Migration `204` Strict-RLS, Zero-Data-API & `SECURITY DEFINER` Shape Guard (`204-factory-orchestrator-state.test.ts` + `check-tom4-rls-posture.sh`)

**Property.** Every table created by migration `204_factory_orchestrator_state.sql` has RLS enabled (never forced), zero policies, zero API-role table privileges with `-- soleur:no-data-api:` sentinels, `-- LAWFUL_BASIS:` column annotations, and every `SECURITY DEFINER` RPC pins `SET search_path = public, pg_temp`, blocks JWT callers (`auth.uid() IS NOT NULL`), and grants `EXECUTE` strictly to `service_role` (plus `postgres` for retention purge).

**Assembly.** Three structural chokepoints quantify over EVERY table and function in the migration corpus: (1) `scripts/check-tom4-rls-posture.sh` replaying all `apps/web-platform/supabase/migrations/*.sql` in order, (2) `apps/web-platform/test/migration-lint/{api-grants-scan.test.ts,definer-grants.ts}` + `apps/web-platform/test/rls-fuzz/table-grants.ts` walking the full catalog, and (3) `apps/web-platform/test/supabase-migrations/204-factory-orchestrator-state.test.ts` parsing all `CREATE TABLE` and `CREATE FUNCTION` blocks in `204_factory_orchestrator_state.{sql,down.sql}` and `verify/204_factory_orchestrator_state.sql`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `ALTER TABLE public.factory_runs FORCE ROW LEVEL SECURITY;` to migration `204` | RED |
| 2 | Omit `SET search_path = public, pg_temp` or `REVOKE ALL ... FROM PUBLIC` on a second `SECURITY DEFINER` RPC after a compliant first RPC | RED |
| 3 | Drop `-- soleur:no-data-api:` sentinel or add `GRANT SELECT ON public.factory_approvals TO authenticated` | RED |
| 4 | Leave `CREATE TABLE` count at 0 or truncate `204_factory_orchestrator_state.sql` so the migration shape test checks zero objects (vacuity dispatch guard) | RED |

### Guard 3 — Runner Tunnel Bridge Positive Hostname Allowlist & Agent Sandbox Secret Isolation (`runner-tunnel-bridge.test.ts` + `agent-env.test.ts`)

**Property.** No Factory dispatch or reconcile URL can target non-HTTPS, loopback/private/metadata, or production Soleur web/SSH/registry/deploy hosts, and no Factory secret (`PRIVACY_HMAC_SECRET`, `FACTORY_ORCHESTRATOR_URL`, `FACTORY_DISPATCH_HMAC_SECRET`, `FACTORY_SUPABASE_SERVICE_ROLE_KEY`) can enter a spawned agent subprocess environment.

**Assembly.** Structural chokepoints: (1) `resolveRunnerBridgeConfig()` / `assertRunnerEndpointAllowed()` in `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts` through which every `dispatchStage()` and `reconcileByOpKey()` URL passes before calling `fetch()`, and (2) `buildAgentEnv()` / `AGENT_ENV_ALLOWLIST` in `apps/web-platform/server/agent-env.ts` through which every agent subprocess environment is constructed.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Pass `https://deploy.soleur.ai./v1/dispatch` (trailing-dot bypass of production host denylist) to `resolveRunnerBridgeConfig` | RED |
| 2 | Pass a second valid-looking URL `https://169.254.169.254/v1/reconcile` in `reconcileUrl` alongside a compliant `dispatchUrl` (`https://factory-runner-staging.soleur.ai/v1/dispatch`) | RED |
| 3 | Add `PRIVACY_HMAC_SECRET` or `FACTORY_SUPABASE_SERVICE_ROLE_KEY` to `AGENT_ENV_ALLOWLIST` while `buildAgentEnv` runs with those keys set in `process.env` | RED |
| 4 | Pass empty/zero URLs or an unknown `mode` string to `resolveRunnerBridgeConfig` (ensuring fail-closed dispatch, never vacuous pass) | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Replace the Gate 2 stub runRepo in apps/factory-orchestrator/worker/src/cf-entrypoint.ts with a live Supabase EU Postgres RunStateRepository + ADR-309 approval/intent persistence adapter (Supabase migration with strict RLS/least-privilege + Worker Postgres/PostgREST adapter + hermetic unit/contract tests)." | Phase 1 (`204_factory_orchestrator_state.{sql,down.sql}`, `verify/204_*.sql`, `204-factory-orchestrator-state.test.ts`) + Phase 2 (`supabase-run-repo.ts`, `cf-entrypoint.ts`, `supabase-run-repo.test.ts`) | mapped |
| 2 | "[brief] Wire apps/web-platform account-delete.ts and dsar-export.ts to POST /v1/privacy/tenants/:tenantId/{erase,export-manifest} plus active-run cancellation (with fail-closed behavior when FACTORY_ORCHESTRATOR_URL/PRIVACY_HMAC_SECRET are configured, and safe disabled/not-live behavior while PA-42 remains NOT LIVE for personal data)" | Phase 2 (`index.ts` atomic erase + active-run cancel) + Phase 3 (`factory-orchestrator-privacy.ts` full Art. 17 + paginated Art. 15 client + `account-delete.ts` wiring + tests); direct 5-line edit to `apps/web-platform/server/dsar-export.ts` deferred | descoped — justification: Required CI gate `.github/workflows/pr-quality-guards.yml` › `enforce-legal-lockstep` unconditionally fails (`exit 1`) if `dsar-export.ts` is edited without modifying all four `docs/legal/*` + `compliance-posture.md` files, which conflicts with the brief's hard "zero `docs/legal/*` edits" constraint while `PA-42` is `NOT LIVE` (CTO T2, CLO `L-G3P-1`); full Art. 15 client (`factory-orchestrator-privacy.ts`) and Postgres export RPC (`factory_export_user_state`) ship tested in this PR, leaving only the 5-line `dsar-export.ts` call-site hook for the `#14053` `EC-5` legal-lockstep PR. |
| 3 | "[brief] provision PRIVACY_HMAC_SECRET in apps/factory-orchestrator/infra/ (provider-side random_password + Worker secret_text binding + Doppler dev_factory_staging secret; update main.test.sh HCL/bundle guards; zero live terraform apply)." | Phase 3 (`infra/{variables.tf,worker.tf,access.tf,main.test.sh}` + `M36`–`M38`) | mapped |
| 4 | "[brief] Prepare the Gate 3 Hetzner runner Cloudflare Tunnel bridge adapter/configuration (clean config seam keeping existing staging dispatch sink intact until live cutover)" | Phase 2 (`runner-tunnel-bridge.ts`, `cf-entrypoint.ts`, `runner-tunnel-bridge.test.ts`) | mapped |
| 5 | "[brief] an opt-in Gate 3 live staging DR drill harness script (offline-tested, validating ADR-344 §2.3 RPO/RTO checks)." | Phase 4 (`scripts/live-staging-dr-drill.ts`, `test/live-staging-dr-drill.test.ts`) | mapped |
| 6 | "[brief] Add Factory Orchestrator containers and edges to knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4} (CTO T4 follow-through)." | Phase 5 (`diagrams/{model.c4,views.c4,model.likec4.json}`) | mapped |
| 7 | "[brief] Ref #14038, Ref #14053 — keep BOTH #14038 and #14053 OPEN; zero live cloud mutations, zero customer personal data, zero docs/legal/* edits, zero apps/web-platform/server/inngest/ edits" | Frontmatter `closes: []`; Phase 1–5 hard boundaries; Acceptance Criteria & Quality Gates | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/supabase/migrations/204_factory_orchestrator_state.{sql,down.sql}`, `verify/204_*.sql`, `test/supabase-migrations/204-*.test.ts` | Ask 1 ("Supabase migration with strict RLS/least-privilege") | asked |
| `apps/factory-orchestrator/worker/src/{supabase-run-repo.ts,cf-runtime.ts,cf-entrypoint.ts,contracts.ts,main-guard-do.ts}`, `test/supabase-run-repo.test.ts`, `dist/{index,dispatch-sink}.js` | Ask 1 ("Replace the Gate 2 stub runRepo in apps/factory-orchestrator/worker/src/cf-entrypoint.ts with a live Supabase EU Postgres RunStateRepository + ADR-309 approval/intent persistence adapter ... + Worker Postgres/PostgREST adapter + hermetic unit/contract tests") | asked |
| `apps/factory-orchestrator/worker/src/{index.ts,workflow.ts,compounding-pipeline.ts}` (`installTenantTombstone`, `commitTerminalOutcome` `isTenantErased` fix, idempotent `cancelRun`, atomic cancel/purge in `/v1/privacy/tenants/:tenantId/erase`) | Ask 2 ("POST /v1/privacy/tenants/:tenantId/{erase,export-manifest} plus active-run cancellation") | asked |
| `apps/web-platform/server/{factory-orchestrator-privacy.ts,account-delete.ts}`, `.env.example`, `test/server/factory-orchestrator-privacy.test.ts`, `test/account-delete.test.ts` | Ask 2 ("Wire apps/web-platform account-delete.ts and dsar-export.ts to POST /v1/privacy/tenants/:tenantId/{erase,export-manifest} plus active-run cancellation") | asked |
| `apps/factory-orchestrator/infra/{variables.tf,worker.tf,access.tf,main.test.sh}` | Ask 3 ("provision PRIVACY_HMAC_SECRET in apps/factory-orchestrator/infra/ (provider-side random_password + Worker secret_text binding + Doppler dev_factory_staging secret; update main.test.sh HCL/bundle guards; zero live terraform apply)") | asked |
| `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts`, `test/runner-tunnel-bridge.test.ts` | Ask 4 ("Prepare the Gate 3 Hetzner runner Cloudflare Tunnel bridge adapter/configuration (clean config seam keeping existing staging dispatch sink intact until live cutover)") | asked |
| `apps/factory-orchestrator/worker/scripts/live-staging-dr-drill.ts`, `test/live-staging-dr-drill.test.ts` | Ask 5 ("an opt-in Gate 3 live staging DR drill harness script (offline-tested, validating ADR-344 §2.3 RPO/RTO checks)") | asked |
| `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}` | Ask 6 ("Add Factory Orchestrator containers and edges to knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4} (CTO T4 follow-through)") | asked |
| `scripts/check-tom4-rls-posture.sh`, `knowledge-base/legal/data-processing-agreement-template.md`, `apps/web-platform/test/rls-fuzz/table-grants.ts` | — | inferred — justification: Required CI gates (`check-tom4-rls-posture.sh` Assertion 4 and `table-grants.ts` `INTERNAL` census) hard-fail any PR adding zero-policy RLS tables unless registered; CLO `L-G3P-4` requires matching dark TOM 4 shape (iv) note in unpublished DPA template outside `docs/legal/*`. |
| `scripts/encryption-posture-ledger.json` | — | inferred — justification: ADR-140 / `scripts/lint-encryption-posture.py` requires every new cross-component production connection (`web-platform -> factory-orchestrator` and `factory-orchestrator -> supabase.prd`) to be ledgered with `pqc_kex` and verified `enforced_at` paths (CTO T5). |
| `apps/web-platform/test/agent-env.test.ts` | — | inferred — justification: CPO C5 & SpecFlow security invariant proving `PRIVACY_HMAC_SECRET` / `FACTORY_ORCHESTRATOR_URL` / `FACTORY_SUPABASE_SERVICE_ROLE_KEY` never leak into spawned agent sandbox environments. |

### Split Assessment

- Subsystems touched: 4 — `apps/factory-orchestrator`, `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 37 (13 created, 24 edited — including 2 rebuilt Worker dist bundles and 1 regenerated `model.likec4.json`) | Estimated changed lines: ~2,600 (excluding generated `dist/` and `model.likec4.json`)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — *(Advisory note: exceeds subsystem/file/line thresholds because the user explicitly bundled all 4 Gate 3 offline prep deliverables into a single `#14038` branch `feat-one-shot-14038-gate3-runtime-prep` / PR `#14260`; proceeding as a single cohesive PR to honor the explicit 4-item brief while keeping each phase independently verifiable, and noting natural split seams as PR-A: Migration `204` + Worker persistence/erase/bridge/DR, PR-B: Web-platform `account-delete.ts` + `factory-orchestrator-privacy.ts` + TF `PRIVACY_HMAC_SECRET`, PR-C: C4 diagrams + ledger if a split is later desired.)*

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Migration `204` & strict RLS/RPCs):** `apps/web-platform/supabase/migrations/204_factory_orchestrator_state.{sql,down.sql}` and `verify/204_factory_orchestrator_state.sql` create `public.factory_runs`, `public.factory_approvals`, and `public.factory_action_intents` with `ENABLE ROW LEVEL SECURITY` (never `FORCE`), zero policies, `REVOKE ALL` from `PUBLIC, anon, authenticated, service_role`, `-- soleur:no-data-api:` sentinels, inline `-- LAWFUL_BASIS:` on every column, zero Art. 9 columns, all `factory_*` + `purge_expired_factory_orchestrator_state` `SECURITY DEFINER` RPCs (`SET search_path = public, pg_temp`, `auth.uid() IS NOT NULL` refusal, `service_role`-only grants), live `is_workspace_owner`/`is_workspace_member` enforcement for UUID tenants, `SHAPE_IV` + `INTERNAL` + unpublished DPA TOM 4 registration, and passing `204-factory-orchestrator-state.test.ts` + `bash scripts/check-tom4-rls-posture.sh --verbose`.
- [ ] **AC-2 (Worker PostgREST adapter & stub removal):** `apps/factory-orchestrator/worker/src/cf-entrypoint.ts` contains zero stub `runRepo` logic, wires `SupabasePostgrestRunStateRepository` (`src/supabase-run-repo.ts`) into BOTH `FactoryRunWorkflowEntrypoint` and `toWorkerEnv()` (and `CloudflareOrchestratorAdapter`), fails closed with `503` when `FACTORY_SUPABASE_URL`/`FACTORY_SUPABASE_SERVICE_ROLE_KEY` are unset while `GET /health` remains `200`, fixes the `workflow.ts` `commitTerminalOutcome` `isTenantErased` race when `current !== null`, and passes rebuilt `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` + `bun test` under `no-network.ts`.
- [ ] **AC-3 (Atomic Worker erase + `account-delete.ts` & `factory-orchestrator-privacy.ts`):** `POST /v1/privacy/tenants/:tenantId/erase` installs the 30d tombstone first, cancels all active runs for `tenantId` via `listActiveRunsByTenant` + `orchestrator.cancelRun`, purges Postgres via `eraseTenantState`, purges R2 and verifies empty (`503 art17_purge_incomplete` on any incomplete step). `apps/web-platform/server/factory-orchestrator-privacy.ts` implements both Art. 17 erase and paginated Art. 15 `export-manifest` (`factory-orchestrator/manifest.json`) with 3-state config gating (disabled no-op when both env vars unset; fail-closed when half-configured or on error/503/cross-tenant mismatch). `apps/web-platform/server/account-delete.ts` calls `factory_erase_tenant_state` unconditionally (scrubbing `requested_by`/`approved_by` across all workspaces, deleting tenant rows only when `!membersRemain` and memberless in SQL) and calls `eraseFactoryTenant(userId)` strictly when `!membersRemain`, preserving exact `{ success: true }` when disabled and failing closed with `reportSilentFallback(null, ...)` when armed/misconfigured.
- [ ] **AC-4 (`PRIVACY_HMAC_SECRET` Terraform + `main.test.sh`):** `apps/factory-orchestrator/infra/{variables.tf,worker.tf,access.tf}` provisions `random_password.privacy_hmac_secret`, binds `PRIVACY_HMAC_SECRET` as `secret_text` on `factory_orchestrator` (never `factory_dispatch_sink`), mirrors it to Doppler `soleur` / `dev_factory_staging`, keeps `VARIABLES`/`OUTPUTS_PINNED` unchanged, and passes `bash apps/factory-orchestrator/infra/main.test.sh` including new negative mutation controls `M36`–`M38` with zero live `terraform apply`.
- [ ] **AC-5 (Runner Tunnel bridge config seam):** `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts` supports `mode: "staging_sink" | "hetzner_tunnel"`, preserves existing `dispatch-staging.soleur.ai` behavior by default without editing `dispatch-sink.tf` or `apps/web-platform/infra/tunnel.tf`, wires `ExternalReconcilePort` (`/v1/reconcile`) for `hetzner_tunnel` mode, enforces positive hostname allowlists + `https://` + `redirect: "error"`, and rejects trailing-dot/loopback/RFC1918/metadata/prod hosts.
- [ ] **AC-6 (Opt-in Gate 3 DR drill harness):** `apps/factory-orchestrator/worker/scripts/live-staging-dr-drill.ts` refuses bare execution without `--live`, enforces positive `Soleur` account + staging host + synthetic-tenant allowlists, validates all 7 `ADR-344 §2.3` RPO/RTO checks via injectable `runStagingDrDrill(deps)` with mandatory `finally` cleanup, and passes deterministic offline positive and negative unit tests under `no-network.ts`.
- [ ] **AC-7 (C4 diagrams & encryption posture ledger):** `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4}` model `factoryOrchestrator`, `factoryArtifactStore`, and `factoryStateStore` + 5 edges; `model.likec4.json` is regenerated via `bash scripts/regenerate-c4-model.sh`; `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` pass; and `scripts/encryption-posture-ledger.json` passes `python3 scripts/lint-encryption-posture.py`.
- [ ] **AC-8 (Hard scope boundaries):** Zero edits to `docs/legal/**`, `plugins/soleur/docs/pages/legal/**`, `apps/web-platform/server/inngest/**`, `apps/web-platform/server/dsar-export.ts`, `apps/web-platform/server/dsar-export-allowlist.ts`, `apps/web-platform/infra/tunnel.tf`, or `apps/factory-orchestrator/infra/dispatch-sink.tf`; zero live cloud mutations; `#14038` and `#14053` remain OPEN (`closes: []`).

### Non-Functional Requirements

- [ ] **NFR-023 / NFR-024 / NFR-041 (Security & Access Control):** Zero `PRIVACY_HMAC_SECRET` / `FACTORY_SUPABASE_SERVICE_ROLE_KEY` exposure in `agent-env.ts` (`AGENT_ENV_ALLOWLIST`), Terraform `outputs.tf`, Worker `plain_text` bindings, or logs; dedicated `PRIVACY_HMAC_DOMAIN` + durable 64-way sharded nonce replay protection; `redirect: "error"` on every outbound `fetch()`.
- [ ] **NFR-026 / NFR-027 (Encryption Posture):** Verified green by `python3 scripts/lint-encryption-posture.py`.
- [ ] **NFR-030 / NFR-031 (Data Accuracy & DR):** Atomic Postgres OCC (`version` + monotonic `execution_epoch`) and single-transaction ADR-309 consume + intent creation; all 7 `ADR-344 §2.3` RPO/RTO checks covered by offline-tested `live-staging-dr-drill.ts`.
- [ ] **NFR-011 / NFR-014 (Testability & Config):** Zero network calls in all test suites (`no-network.ts`); zero unprovisioned required TF vars or `verify-required-secrets.sh` additions.

### Quality Gates

- [ ] `cd apps/factory-orchestrator/worker && bun test && bun scripts/build-worker.ts --check && npx --no-install tsc --noEmit && node scripts/probe-health.ts` passes cleanly.
- [ ] `bash apps/factory-orchestrator/infra/main.test.sh` passes cleanly (including `M1`–`M38`).
- [ ] Affected `apps/web-platform` Vitest suites & migration linters pass: `test/supabase-migrations/204-factory-orchestrator-state.test.ts`, `test/supabase-migrations/verify-sql-string-literals.test.ts`, `test/migration-rpc-grants.test.ts`, `test/migration-lint/api-grants-scan.test.ts`, `test/server/factory-orchestrator-privacy.test.ts`, `test/account-delete.test.ts`, `test/server/account-delete-sentry-mirror.test.ts`, `test/account-delete-workspace-tree-erasure-request.test.ts`, `test/account-delete-git-data-ledger.test.ts`, `test/server/account-delete-workspace-member-actions-cascade.test.ts`, `test/server/teardown-anonymise-parity.test.ts`, `test/sentry-workspace-tree-erasure-kinds-op-contract.test.ts`, `test/dsar-export-runbook-vocabulary.test.ts`, `test/dsar-allowlist-completeness.test.ts`, `test/dsar-export-read-error-sites.test.ts`, `test/agent-env.test.ts`, `bash apps/web-platform/scripts/lint-migration-api-grants.sh apps/web-platform/supabase/migrations/204_factory_orchestrator_state.sql`, `bash apps/web-platform/scripts/lint-migration-fk-preconditions.sh apps/web-platform/supabase/migrations/204_factory_orchestrator_state.sql`, plus `npx next typegen && npx tsc --noEmit`.
- [ ] Governance & diagram gates pass: `bash scripts/check-tom4-rls-posture.sh --verbose`, `bash scripts/check-tom4-rls-posture.test.sh`, `python3 scripts/lint-encryption-posture.py`, `bash plugins/soleur/test/c4-model-freshness.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`, `python3 scripts/lint-guard-contract.py`, `python3 scripts/lint-infra-no-human-steps.py`.

## Domain Review

**Domains relevant:** engineering, legal, product, operations

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Issued binding technical rulings T1–T5 (PostgREST `SECURITY DEFINER` RPCs over zero-dep `fetch()`, dedicated dark migration-204 tables with live `is_workspace_owner`/`is_workspace_member` enforcement for UUID tenants, single atomic `/v1/privacy/tenants/:tenantId/erase` cancelling active runs + purging Postgres + R2, `dsar-export.ts` call-site deferred to `#14053` `EC-5` legal-lockstep PR due to `enforce-legal-lockstep`, `PRIVACY_HMAC_SECRET` minted via `random_password` with `M36`–`M38`, `runner-tunnel-bridge.ts` + offline-tested `live-staging-dr-drill.ts`, and C4 + `encryption-posture-ledger.json` updates). Blast radius assessed Low across DB/web/IaC/C4 and Medium on live staging Worker (`503 run_repo_not_configured` until Gate 3 cutover binds staging Supabase credentials).

### Legal (CLO + `soleur:gdpr-gate`)

**Status:** reviewed
**Assessment:** Issued binding legal rulings `L-G3P-1`..`L-G3P-4`:
- `L-G3P-1`: Zero `docs/legal/*` edits compliant while `PA-42` remains `NOT LIVE`; independently caught `.github/workflows/pr-quality-guards.yml` › `enforce-legal-lockstep` requiring `dsar-export.ts` & `dsar-export-allowlist.ts` to remain untouched in this PR.
- `L-G3P-2`: Enforced CLO co-member preservation (`!membersRemain` for tenant-wide erase/cancel + unconditional `requested_by`/`approved_by` scrubbing across all workspaces).
- `L-G3P-3`: Required per-column `-- LAWFUL_BASIS:`, 90-day terminal retention + `purge_expired_factory_orchestrator_state()`, zero Art. 9 columns, and `factory_export_user_state()` Art. 15 RPC (with Art. 15(4) co-member UUID pseudonymisation).
- `L-G3P-4`: Classified `factory_runs`, `factory_approvals`, and `factory_action_intents` in `SHAPE_IV` (not `NOT_CUSTOMER_DATA`) in `scripts/check-tom4-rls-posture.sh` with a dark/zero-row entry in unpublished `knowledge-base/legal/data-processing-agreement-template.md` Schedule 4 TOM 4 shape (iv).

**`soleur:gdpr-gate` heuristic summary (advisory):**

> **This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**
>
> - `GDPR-Art-9`: **CLEAN** (0 Critical findings; zero special-category columns; avoid naming any column `condition` or free-text `notes`/`payload`).
> - `GDPR-Art-6` (`Important`): Add inline `-- LAWFUL_BASIS:` per column (`Art. 6(1)(b)` / `Art. 6(1)(f)`); written LIA remains a pre-Gate-3 blocker under `#14053` `EC-4`.
> - `GDPR-Art-5e` (`Important`): Add 90-day retention metadata + `purge_expired_factory_orchestrator_state()` RPC in migration `204`.
> - `GDPR-Art-17` & `GDPR-Art-17-caller` (`Important`): Wire `factory_erase_tenant_state` + `!membersRemain` Worker erase into `account-delete.ts` in this same PR.
> - `GDPR-Chapter-V` (`Important`): Keep `FACTORY_ORCHESTRATOR_URL` & `PRIVACY_HMAC_SECRET` unset in `soleur/dev` and `soleur/prd` until `#14053` `EC-1..EC-5` closes.

### Operations / Infrastructure (Terraform Architect)

**Status:** reviewed
**Assessment:** Verified `PRIVACY_HMAC_SECRET` provisioning via `random_password` + `worker.tf` `secret_text` + `access.tf` `doppler_secret` (`dev_factory_staging`) satisfies `hr-all-infrastructure-provisioning-servers`, `hr-tf-variable-no-operator-mint-default`, `hr-every-new-terraform-root-must-include-an`, and `hr-github-app-auth-not-pat`, with zero live applies, zero prod host fan-out, and exact `encryption-posture-ledger.json` PQC polarity (`classical-exception` vs `vendor-blocked`).

### Product (CPO Sign-Off — Product/UX Gate Tier: `NONE`)

**Status:** reviewed — **CONDITIONALLY APPROVED** (Conditions C1–C6 incorporated into ACs and Test Scenarios)
**Assessment:** Confirmed `brand_survival_threshold: single-user incident` and Product/UX Gate Tier `NONE` (zero user-facing pages, React components, or UI copy touched; `renderDsarExportReadme()` unchanged while `PA-42` is `NOT LIVE`). Conditions C1 (disabled-by-default vs fail-closed env boundary), C2 (co-member preservation), C3 (honest erasure & complete-or-fail DSAR), C4 (zero internal infra jargon in future README/failure copy), C5 (secret & tenant isolation), and C6 (offline-only boundary) are encoded in Phases 1–4 and ACs 1–8.

## Test Scenarios

### Acceptance Tests (RED phase targets)

1. **`[unit]` Migration `204` DDL, RLS, Grant & RPC Shape (`204-factory-orchestrator-state.test.ts`):**
   - Given `204_factory_orchestrator_state.{sql,down.sql}` and `verify/204_factory_orchestrator_state.sql`, when parsed by the offline shape suite, then all 3 tables enable RLS without `FORCE ROW LEVEL SECURITY`, revoke all API roles, carry `-- soleur:no-data-api:` and per-column `-- LAWFUL_BASIS:` annotations, have zero seed rows and zero top-level `BEGIN`/`COMMIT`, every RPC pins `SECURITY DEFINER` + `SET search_path = public, pg_temp` + `auth.uid() IS NOT NULL` refusal + `REVOKE ALL FROM PUBLIC, anon, authenticated` + `GRANT EXECUTE TO service_role`, and `.down.sql` locks and refuses non-empty tables before dropping.
2. **`[unit]` `SupabasePostgrestRunStateRepository` OCC, Approval Consume & Error Mapping (`supabase-run-repo.test.ts`):**
   - Given an injected mock `Fetcher` under `no-network.ts`, when `createRun`, `getRun`, `transitionRun` (happy path + `version_conflict` + `stale_execution_epoch`), `listActiveRunsByTenant`, `eraseTenantState`, `decideApproval` (`is_workspace_owner` pass/fail + `tenant-staging-synthetic` allow + unknown non-UUID reject), `invalidateOnHeadShaChange` (invalidating `implementation`/`deployment` while preserving `spec`/`spend_cap`), and `consumeApprovalAndCreateIntent` execute, then all PostgREST RPC requests enforce `https://`, `redirect: "error"`, exact `Bearer` + `apikey` headers, omit `terminationReason` on SQL `null`, return `null` on missing run, and throw on HTTP `5xx`/`429` so Workflows retry.
3. **`[unit]` `cf-entrypoint.ts` Stub Removal & Fail-Closed Wiring (`supabase-run-repo.test.ts` + `privacy-endpoints.test.ts`):**
   - Given `CfRuntimeEnv` without `FACTORY_SUPABASE_URL` or `FACTORY_SUPABASE_SERVICE_ROLE_KEY`, when `GET /health`, `POST /v1/callbacks/stage`, `POST /v1/privacy/tenants/:id/erase`, and `FactoryRunWorkflowEntrypoint.run()` are invoked, then `/health` returns `200`, callbacks and erase fail closed with `503`, and workflow run throws `run_repo_not_configured`.
4. **`[unit]` Atomic Erase with Active-Run Cancellation & `commitTerminalOutcome` Tombstone Race (`privacy-endpoints.test.ts`):**
   - Given a tenant with 2 active runs, Postgres rows, and R2 objects, when signed `POST /v1/privacy/tenants/:tenantId/erase` executes, then tombstone is written first, both active runs are cancelled via `orchestrator.cancelRun`, Postgres rows are erased via `eraseTenantState`, R2 objects are purged and verified empty (`200`, `cancelledRunCount: 2`), and if a parked workflow wakes after tombstone install while `current !== null`, `commitTerminalOutcome` transitions to `status: "cancelled", terminationReason: "tenant_erased"`.
5. **`[unit]` `factory-orchestrator-privacy.ts` 3-State Gating & Paginated Art. 15 Export (`factory-orchestrator-privacy.test.ts`):**
   - Given env vars both unset → returns `{ status: "skipped" }` with zero `fetch()` calls.
   - Given half-configured env (only `FACTORY_ORCHESTRATOR_URL` OR only `PRIVACY_HMAC_SECRET`, or `http://` URL) → fails closed (`factory_privacy_half_configured` / `factory_privacy_invalid_url`).
   - Given both env vars set:
     - Erase signs 9-field HMAC (`soleur-factory/v1/privacy`, `control-plane-to-worker`), retries `503 art17_purge_incomplete` up to 3 times, succeeds on `200 verifiedEmpty: true`, and fails closed if still `503` after retries.
     - Export-manifest loops across 3 pages until `truncated: false`, fails closed on stalled/missing cursor, page-cap exhaustion, or any cross-tenant `tenantId`/`artifact.key` mismatch, and produces `factory-orchestrator/manifest.json`.
6. **`[unit]` `account-delete.ts` Co-Member & Fail-Closed Integration (`account-delete.test.ts`):**
   - Given `FACTORY_ORCHESTRATOR_URL` & `PRIVACY_HMAC_SECRET` unset, when solo `deleteAccount` runs, then `factory_erase_tenant_state` is called with `{ p_user_id, p_tenant_id, p_erase_tenant: true }`, zero HTTP calls fire, and result equals exact `{ success: true }`.
   - Given `membersRemain === true` and Factory env armed, when `deleteAccount` runs, then `factory_erase_tenant_state` runs with `p_erase_tenant: false` (scrubbing `requested_by`/`approved_by`), Worker `POST /v1/privacy/tenants/:tenantId/erase` is **NOT** called, and co-members' runs/artifacts survive.
   - Given `!membersRemain` and Factory env armed (or half-configured), when Worker erase fails (`503` / network / half-configured), then `reportSilentFallback(null, { feature: "account-delete", op: "factory-orchestrator-erasure", ... })` fires with hashed prefix only and `deleteAccount` aborts before `auth.admin.deleteUser()`.
7. **`[unit]` `runner-tunnel-bridge.ts` Allowlist & Reconcile Transport (`runner-tunnel-bridge.test.ts`):**
   - Given `staging_sink` mode, accepts `https://dispatch-staging.soleur.ai/v1/dispatch`, omits `reconciler`, and rejects any other host.
   - Given `hetzner_tunnel` mode, accepts `https://factory-runner-staging.soleur.ai/v1/dispatch` + `/v1/reconcile`, signs `reconcileByOpKey` with CF Access + 9-field HMAC + `redirect: "error"`, verifies `opKey` match, and rejects `http://`, trailing-dot `deploy.soleur.ai.`, `127.0.0.1`, `169.254.169.254`, RFC1918 IPs, and all 5 prod hosts.
8. **`[unit]` `live-staging-dr-drill.ts` Offline Safety & 7-Check §2.3 Matrix (`live-staging-dr-drill.test.ts`):**
   - Given missing `--live`, Keyward/legacy account ID, prod host, or non-synthetic tenant, `assertStagingDrDrillSafe` refuses with structured error and zero network calls.
   - Given injected mock transport + deterministic clock, `runStagingDrDrill` passes all 7 `DR-1..DR-7` checks and runs `finally` cleanup; when simulated elapsed time exceeds `900_000 ms` (`DR-4`) or `3_600_000 ms` (`DR-5`) or stale epoch returns `202` (`DR-7`), the drill fails loudly (`ok: false`) while still running `finally` cleanup.
9. **`[integration]` Terraform, TOM 4, Ledger, Agent-Env & C4 Gates:**
   - `bash apps/factory-orchestrator/infra/main.test.sh` passes all `M1`–`M38` mutation controls + `terraform validate` + `build-worker.ts --check`.
   - `bash scripts/check-tom4-rls-posture.sh --verbose` passes 22/22 assertions.
   - `python3 scripts/lint-encryption-posture.py` exits 0.
   - `bash plugins/soleur/test/c4-model-freshness.test.sh` and `bash plugins/soleur/test/c4-count-parity.test.sh` exit 0.
   - `apps/web-platform/test/agent-env.test.ts` proves `buildAgentEnv()` strips `PRIVACY_HMAC_SECRET`, `FACTORY_ORCHESTRATOR_URL`, `FACTORY_DISPATCH_HMAC_SECRET`, and `FACTORY_SUPABASE_SERVICE_ROLE_KEY`.

### Offline Verification Commands (for `soleur:qa`)

- **Worker suite + typecheck + bundle parity + health probe:** `cd apps/factory-orchestrator/worker && bun test && bun scripts/build-worker.ts --check && npx --no-install tsc --noEmit && node scripts/probe-health.ts`
- **Infra HCL + 38 mutation guards:** `bash apps/factory-orchestrator/infra/main.test.sh`
- **TOM 4 RLS posture:** `bash scripts/check-tom4-rls-posture.sh --verbose`
- **Encryption posture ledger:** `python3 scripts/lint-encryption-posture.py`
- **C4 freshness & count parity:** `bash plugins/soleur/test/c4-model-freshness.test.sh && bash plugins/soleur/test/c4-count-parity.test.sh`

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting `deepen-plan` or `soleur:work`.
- **`enforce-legal-lockstep` CI hard fail:** Never edit `apps/web-platform/server/dsar-export.ts` or `apps/web-platform/server/dsar-export-allowlist.ts` without simultaneously updating all four `docs/legal/*` + `compliance-posture.md` files (gated on `#14053` `EC-5`).
- **`sentry-workspace-tree-erasure-kinds-op-contract.test.ts`:** Never add `tags: { kind: ... }` or a property named `cause:` in `apps/web-platform/server/account-delete.ts`.
- **`dsar-export-runbook-vocabulary.test.ts`:** Never put any quoted `"dsar-export-*"` string literal in `apps/web-platform/server/factory-orchestrator-privacy.ts` (or any `server/*.ts`) unless backticked in `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md`.
- **`check-tom4-rls-posture.sh`:** Never add `FORCE ROW LEVEL SECURITY` anywhere in migration `204`, and never name a trigger function `*_no_mutate` / `*_no_update` / `*_no_delete` on mutable state tables.
- **`encryption-posture-ledger.json` MB-P2 polarity:** `pqc_kex: "vendor-blocked"` (Supabase connection) **FORBIDS** `pqc_exception` and **REQUIRES** `pqc_evidence`; `pqc_kex: "classical-exception"` (`workers.dev` privacy connection) **REQUIRES** `pqc_exception` with `expires_on <= today + 90 days` (`2027-03-06`).
- **`account-delete.ts` ordering (`Step 3.9995` BEFORE `Step 3.9996`):** Never delete Postgres `factory_runs` before calling `eraseFactoryTenant(userId)`, or Worker `listActiveRunsByTenant` sees zero rows and fails to cancel active Cloudflare Workflows.
- **Zero `import "server-only"` in `apps/web-platform/server/`:** `import "server-only"` breaks Vitest and esbuild server bundles (`c4-writer.ts:8-11`).
- **`rls-fuzz/rpc-cases.ts`:** Never register `service_role`-only RPCs in `rpc-cases.ts` (`rls-rpc.integration.test.ts` AC8 fails on stale entries).
- **`tsc --noEmit` on `worker/test/`:** `apps/factory-orchestrator/worker/tsconfig.json` has `include: ["src"]`; also typecheck new scripts/tests explicitly during `soleur:work`.

## References

- Tracking issues: `#14038` (`OPEN`), `#14053` (`OPEN`)
- ADRs: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`, `ADR-309-durable-action-bound-approval-requests.md`, `ADR-331-tunnel-and-access-gate-live-in-the-zone-owning-account.md`
- Gate 2 qualification & closeout: `knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md`, `PR #14236`, `PR #14213`, `PR #14119`, `PR #14050`
- Decision log: `knowledge-base/project/specs/feat-one-shot-14038-gate3-runtime-prep/decision-challenges.md`
- Tasks breakdown: `knowledge-base/project/specs/feat-one-shot-14038-gate3-runtime-prep/tasks.md`
