---
title: "feat(factory-runner): build the ADR-352 factory runner, its staged Terraform and the Worker-side obligations"
type: feat
date: 2026-12-20
slug: feat-factory-runner-build-adr-352
branch: feat-one-shot-14326-factory-runner-build
issue: 14326
closes: 14326
priority: p3-low
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# feat(factory-runner): build the ADR-352 factory runner

## Overview

This plan builds every row of the ADR-352 Obligation matrix that the ADR assigns to the #14326 build PR: the
`apps/factory-runner/` service (synthetic engine, signed wire contract, durable nonces, encrypted state store,
purge, lifetime sweeper), the shared canonical HMAC module, the Worker-side contract changes in
`apps/factory-orchestrator/worker/`, and the staged Terraform (A1/A2/A3 plus the unstaged resources and the
decommission step) in `apps/factory-orchestrator/infra/`. The code and Terraform ship in this PR; applying the
Terraform is held for the operator.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). No `spec.md` exists for this branch; ADR-352 is
the design input.

## Stack Skills

- soleur:typescript-node

(`detect-nextjs-react.sh` printed `stack=nextjs` with `app_dirs=apps/web-platform`; this plan writes no file under
`apps/web-platform/`, so `soleur:nextjs-react` does not apply to any planned file. `detect-mastra.sh` printed
`stack=none`.)

## Research Insights

### Premise Validation (Phase 0.6)

- #14326 is OPEN (the build issue). #14360 (ADR-352) and #14323 (Gate 3 report, runbook) are MERGED. #14327
  (cutover), #14053 (L1a counsel) and #14038 (epic) are OPEN, as the brief says.
- Collision pre-check: the only open change naming #14326 is draft PR #14442, which is this branch's own PR. No
  foreign run rows.
- Every "On `main` today:" anchor in ADR-352 resolves, with four corrections (see Research Reconciliation):
  the reconcile request already carries the raw `tenantId`; the dispatch envelope carries more than IDs and
  counters; `ci-deploy.sh` exercises `node:sqlite` only through a deploy-gate canary
  (`apps/web-platform/lib/kb-semantic/store.mjs` is the production user); and the repo's LUKS precedent forbids
  the `cryptsetup isLuks` guard that ADR-352 D8 names.
- bun 1.5.0 (the repo's test runner) supports `node:sqlite`: `bun -e 'await import("node:sqlite")'` constructed a
  `DatabaseSync` and ran DDL (probed 2026-12-20). D3's "`node:sqlite` under `bun test`" holds.
- Every jikig-ai GHCR container package is private (`curl -s "https://ghcr.io/token?scope=repository:jikig-ai/<pkg>:pull"`
  returns `UNAUTHORIZED` for `soleur-inngest-bootstrap` and `soleur-web-platform`), and the org's GHCR read PAT is
  revoked (header of `apps/web-platform/infra/cloud-init-ghcr-seed-login.test.sh`). A host outside web-platform
  infra therefore has no working pull path for a private image.

### Property List (Phase 0.6b)

- P1. The Worker can dispatch a stage to the runner over the tunnel and receive a signed terminal callback whose
  `headSha` is deterministic for the `opKey` (synthetic engine).
- P2. No forged or replayed runner response can move a run to a terminal state.
- P3. A request the runner accepted cannot be replayed into it, across restarts and across loss of its state store.
- P4. One `opKey` never runs two stages at once, and a step retry or reconcile cannot start a second stage.
- P5. After erasure, the runner starts no stage for the tenant and deletes or time-bounds every runner-side record
  of it; the Worker records the runner's acknowledgement honestly.
- P6. Runner state is unreadable from a seized volume and is never written to the root filesystem.
- P7. No workspace, `ops` row, nonce or erased-tenant row outlives its declared bound.
- P8. Runner logs carry no raw tenant ID, body, header, IP or credential, and they reach Better Stack.
- P9. The runner shares no network and no credential with web-platform hosts.
- P10. Runner infrastructure is created only by staged Terraform applies whose per-stage change set is fixed and
  deletion-free, and it is removed only by a written decommission step.
- P11. The Worker's dispatch mode is observable without host access.
- P12. Only synthetic `tenant-staging-*` tenants are admitted.
- P13. The legal records describe the runner accurately, conditioned on this PR's merge.

### Cut List (Phase 0.6b)

- "A PLANNED Worker change adds the tenant to the reconcile request if absent" (D7/D10 row) -> P5 -> already
  present: `reconcileByOpKey` in `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts` sends the raw
  `tenantId`. Cut as an addition; replaced by the hash swap ruled in T8.
- "Access service-token expiry notification coverage" as a new policy in this root -> P10 -> already covered:
  `cloudflare_notification_policy.service_token_expiry` (`alert_type = "expiring_service_token_alert"`) in
  `apps/web-platform/infra/tunnel.tf` is account-wide on the Soleur account, which is where the runner token will
  live. Runbook §2.2 item 5 adds a policy only "if the read below finds none". Cut; the plan keeps the runbook
  read as the gate and names the runner token in the rotation runbook. No file under `apps/web-platform/` changes.
- "Article 30 PA-42 recipient entry" as a new Hetzner recipient -> P13 -> already present:
  `knowledge-base/legal/article-30-register.md` PA-42 `(d) Recipients` names "Hetzner Online GmbH (processor — EU
  stage-runner execution host hel1)". Reduced to the conditional wording edit the CLO rules on.
- A runner image build workflow and GHCR package -> P1 -> cut by T2 (the host runs the public repo's pinned commit
  on the already-pinned base image; no registry and no pull credential).

### Relevant files (from repo research, anchors verified)

- HMAC: `buildCanonicalHmacInput` (private), `createCanonicalHmacHeader`, `verifyCanonicalHmacHeader`,
  `HMAC_DIRECTIONS`, `BoundedNonceStore`, `TIMESTAMP_SKEW_MS = 300_000` in
  `apps/factory-orchestrator/worker/src/workflow.ts`. Nine fields joined by LF: domain (default
  `soleur-factory/v1`), direction, METHOD, path, timestampSec, nonce, opKey, executionEpoch, bodySha256Hex. Headers:
  `x-soleur-signature`, `x-soleur-timestamp`, `x-soleur-nonce`, `x-soleur-execution-epoch`, `soleur-op-key`.
- Importers of the HMAC symbols that the D4 extraction must repoint: `src/index.ts`, `src/main-guard-do.ts`,
  `src/dispatch-sink.ts` (also imports `BoundedNonceStore`), `src/runner-tunnel-bridge.ts`,
  `scripts/live-staging-dr-drill.ts`, `scripts/live-staging-smoke.ts`, and the tests
  `canonical-hmac-golden.test.ts` (namespace import of `HMAC_DIRECTIONS`), `live-staging-dr-drill.test.ts`,
  `runner-tunnel-bridge.test.ts` (reads `workflow.ts` as text in `srcFiles()`), `cf-runtime-runner-credentials.test.ts`,
  `privacy-endpoints.test.ts`, `compounding-r2.test.ts`, `gate2-hardening.test.ts`, `main-guard-merge.test.ts`,
  `dispatch-sink.test.ts`, `workflow-tunnel.test.ts`.
- Dispatch mapping: the `switch (res.status)` in `dispatchStageOverTunnel` (`workflow.ts`). Every non-stale 409 maps
  to `duplicate_in_flight`; 400 and 422 fall to `unexpected_status`; 503 maps to `retryable_upstream`, which `run()`
  commits as terminal `dispatch_failed`.
- Reconcile: `resolveRunnerBridgeConfig` (single chokepoint, called once from `cf-runtime.ts`) and
  `createRunnerTunnelBridge` / `reconcileByOpKey` in `runner-tunnel-bridge.ts`; binds on `opKey` only; any non-200
  is `probe_error` `reconcile_http_<status>`.
- Callback: `case "/v1/callbacks/stage"` in `apps/factory-orchestrator/worker/src/index.ts`; dedup key
  `${run.runId}:${opKey}:${cleanPayload.executionEpoch}`; stale-attempt check only when `stageAttempt` is present.
  `ALLOWED_ENVELOPE_KEYS` in `contracts.ts` has no `reason` key, and the Workflow maps only `outcome`/`status ===
  "failed"` to failed, so a runner `timeout` outcome would be recorded as succeeded today.
- Erase: `case "erase"` in `index.ts` (tombstone, cancel runs, Postgres erase, R2 purge); `installTenantTombstone`
  and `isTenantErased` in `compounding-pipeline.ts`; hash is `sha256HexString` (unsalted lowercase hex). No runner
  purge step and no DO alarm exist; one Workflow (`FACTORY_WORKFLOW`) and one Queue (`COMPOUNDING_QUEUE`) exist.
- Timeout: `MAX_STAGE_TIMEOUT_MS = 86_400_000` in `contracts.ts` (shared parser) and the `FactoryRunWorkflow requires
  bounded positive timeoutMs` check in `workflow.ts`.
- `/health`: `index.ts` returns `{status, surface: "factory-orchestrator-gate2", mode: "staging-qualified"}`.
- Infra: `apps/factory-orchestrator/infra/` holds `main.tf` (R2 `s3` backend, providers cloudflare `~> 5.30`,
  doppler `~> 1.21`, random `~> 3.6`, no hcloud), `access.tf`, `worker.tf`, `dispatch-sink.tf`, `storage.tf`,
  `variables.tf`, `outputs.tf`, `tests/supabase-pin.tftest.hcl` and `main.test.sh` (1783 lines; closed-set Python
  HCL guard with `PROVIDER_ATTRS`, `RESOURCE_TYPES`, `VARIABLES`, `ORCH_BINDINGS_PINNED`, `DOPPLER_SECRETS_PINNED`,
  `OUTPUTS_PINNED`, `LOCALS_PINNED`, ~86 `M<n>_*` mutation self-tests, and the `service_auth_401_redirect must be
  true` pin). CI runs it from `.github/workflows/infra-validation.yml` for every `apps/*/infra` root.
- Web-platform patterns to mirror (copy the shape, never the file): `infra-app-project.tf` (`doppler_project` +
  `doppler_environment`, `prevent_destroy`); `git-data.tf` (`hcloud_server` with
  `user_data = base64gzip(...)`, zero-rule `hcloud_firewall` + attachment); `workspaces-luks.tf` (volume
  `delete_protection = true` + `prevent_destroy`, attachment `prevent_destroy`); `cloud-init-git-data.yml` (guest
  LUKS with the `blkid` discriminator); `vector.toml` `[sources.host_scripts_journald]` and its drift fixture
  `apps/web-platform/test/infra/vector-admission.test.sh`; `tunnel.tf` (tunnel + config + Access).
- CI: `scripts/test-all.sh` `run_suite "apps/factory-orchestrator/worker" ...` (bun lane of `.github/workflows/ci.yml`
  `test-bun`); `scripts/lib/test-affected-paths.sh` `AFFECTED_APPS_FACTORY_ORCHESTRATOR_WORKER_PATHS`. A new
  `apps/factory-runner/` needs its own `run_suite` line and `AFFECTED_*` block.
- Ledger: `scripts/encryption-posture-ledger.json` (`stores`, `connections`, `non_iac_stores`; schema
  `scripts/encryption-posture-ledger.schema.json`; lint `scripts/lint-encryption-posture.py`, guard k resolves
  `enforced_at` paths).
- C4: `knowledge-base/engineering/architecture/diagrams/model.c4` already has `factoryRunner` as a PLANNED container
  with PLANNED dispatch/reconcile/purge/callback/Doppler/Better Stack edges; `views.c4` includes it.

### Institutional learnings applied

- The 32 KiB `user_data` cap is measured on the base64-of-gzip render
  (`knowledge-base/project/learnings/best-practices/2026-07-07-cloud-init-user-data-cap-is-measured-on-the-gzipped-render.md`);
  measure the rendered runner cloud-init in a test.
- Each cloud-init `runcmd` entry fails independently; the consumer must gate itself on the mount and the guard must
  pin `exit 1` (`.../2026-07-24-guest-luks-store-must-gate-consumer-on-mount-and-guard-suite-must-pin-fail-loud-semantics.md`).
  The runner's own startup mount check (D8) is that consumer gate.
- cloudflared under post-quantum needs `TimeoutStartSec=60`
  (`.../2026-12-10-cloudflared-pq-timeout-and-followthrough-api-filters.md`) — D14 item (c).
- Create-only attributes (tunnel secret, `user_data`) plan replacement unless ignored
  (`.../2026-03-21-cloudflare-tunnel-server-provisioning.md`).
- Identifiers go in the signed body, not the route path (`.../security-issues/2026-12-18-design-adr-put-a-raw-identifier-in-a-route-path-the-transport-logs.md`).
- A negative Access probe must expect 401; a 404 means Access was bypassed
  (`.../2026-12-15-cloudflare-access-custom-domain-probe-aliasing-and-r2-lifecycle-order.md`).
- A plan gate is only as good as the plan JSON it was tested against; use a real `terraform show -json` shape
  (`.../2026-11-20-the-plan-gate-fixture-was-a-shape-the-provider-never-emits-and-a-per-shape-guard-lost-to-five-siblings.md`).
- `-target` is transitive; staging is by `var.runner_stage` `count` gates only
  (`.../2026-07-03-for-each-over-target-excluded-map-forces-premature-provisioning.md`).
- Key custody is every copy: root disk, `user_data`, state, the secret store
  (`.../security-issues/2026-12-06-key-custody-is-every-copy-not-the-disk.md`); the Encryption Posture section lists
  each copy of the LUKS key and the read token.
- `node:sqlite` `data_version` is per connection; the runner uses one connection
  (`.../engineering/2026-12-01-kb-semantic-stage1-isolated-package-sqlite-coherency-and-readline-race.md`).
- The shipper drops below WARN on the web path; the runner's Vector config must ship the levels D12 names
  (`.../2026-10-30-the-plan-said-the-audit-line-reaches-better-stack-and-the-shipper-drops-info.md`).
- In a sequenced rollout, disclosures use temporal qualifiers naming the PR
  (`.../2026-05-25-pr1-of-sequenced-legal-disclosures-needs-temporal-qualifiers.md`); `Ref`, not `Closes`, when
  verification happens after an apply (`.../2026-05-11-plan-r6-closes-after-apply-deferral-pattern.md`).

### Conventions

- Hard rules in scope: `hr-all-infrastructure-provisioning-servers`, `hr-every-new-terraform-root-must-include-an`
  (no new root here: D14 extends the existing root), `hr-tf-variable-no-operator-mint-default`,
  `hr-fresh-host-provisioning-reachable-from-terraform-apply`, `hr-no-ssh-fallback-in-runbooks`,
  `hr-observability-as-plan-quality-gate`, `hr-gdpr-gate-on-regulated-data-surfaces`,
  `hr-menu-option-ack-not-prod-write-auth`, `cq-test-fixtures-synthesized-only`, `cq-write-failing-tests-before`.
- The Worker package is zero-dependency and `workerd`-strict; the runner follows the same zero-runtime-dependency
  rule, so the runner itself needs no `npm install`. The host's system packages are installed by cloud-init (Phase 4
  lists them).

## Research Reconciliation — ADR-352 vs. Codebase

| ADR-352 claim | Reality on `main` | Plan response |
|---|---|---|
| D7/D10 row: "add the tenant to the reconcile request if it is absent" | `reconcileByOpKey` already sends the raw `tenantId` | Replace it with `tenantIdHash` (T8); amend the D5 reconcile paragraph |
| D8 / Volume lifecycle: "guard `luksFormat` with `cryptsetup isLuks`" | Repo precedent (`cloud-init-git-data.yml`, `workspaces-luks.tf`) names `isLuks` alone the data-destroyer; `blkid` discriminates | `isLuks` returns 1 AND `blkid` returns 2, else fail closed (T9); amend Volume lifecycle |
| D2: the read token never sits in Terraform state; minting path left to the build PR | The repo's host-token pattern (`workspaces-luks-fresh-boot.tf`) keeps a `doppler_service_token` in state | Wrapper-minted token, hash-only in state via `user_data` (T1); amend D2 and Credential row 2 |
| D3: "digest-pinned image built on web-platform's pinned base image"; Credential row 7 GHCR pull token | Every org GHCR package is private and the read PAT is revoked; no host outside web-platform can pull a private image | Pinned public-repo commit on the digest-pinned base image, no registry (T2); amend D3, D14, delete row 7 |
| D5: status and `opKey` "bound inside the signed body"; Worker rejects unsigned responses | No response header or body envelope exists; the 202 has no body; the staging sink is unsigned | Header pair + JSON body `{status, opKey, ...}` + sink signs its 202 (T5); amend D5 |
| D11: runner sends a `timeout` failure callback | The callback envelope has no `reason` key; any outcome other than `failed` is recorded as succeeded | Closed-enum `reason`, `timeout` maps to `timed_out` (T6) |
| Dispatch-mapping row: 400/422 codes recorded as the reason; 409 `attempt_in_flight` retried | Every non-stale 409 is `duplicate_in_flight`; 400/422 are `unexpected_status` | Explicit cases, `dispatch_<code>` reasons (T6) |
| D12: journald `Storage=volatile` "following" the web pattern | The web drop-in `journald-soleur.conf` is `Storage=persistent`, pinned by `journald-config.test.sh` | The runner gets its own drop-in and test; the web file is not reused |
| D14: tunnel token reaches the host in A3; runbook §3.3 mints the read token in A3 | The host is created in A2 with zero inbound and no SSH; nothing can deliver a token to it after boot | Token minted by the A2 wrapper; the host's secret-fetch unit polls until the A3 secrets exist (T1, T17a) |
| D14: Better Stack source token is an unstaged Terraform resource | `logtail_source` is declined for ingest tokens (ADR-198 addendum, #13341 open) | Created by an A1 wrapper script (T12); amend D14 and row 6 |
| D14 unstaged resources are "created by the first apply" | Tying them to `runner_stage` makes a rollback to `none` hit `prevent_destroy` | Gated by a separate `runner_enabled` variable (T15) |
| Runbook passes `-var factory_dispatch_mode=...` to every stage | No such variable exists; the Worker resolves `staging_sink` when the binding is absent | Not added here (#14327 owns the flip); runbook §3 commands drop the flag |
| Runbook §3.1: "Nothing on `factory_orchestrator` ... changes" at A1 | This PR changes both Worker bundles, so the first apply after merge updates `cloudflare_workers_script.factory_orchestrator` and the sink | Runbook gains an "Apply 0" Worker bundle refresh at `runner_stage=none`, run before A1 in the same attended session |
| ADR Legal row: edit Privacy Policy §5.14 in the build PR | CLO Ruling L1 keeps `docs/legal/*` untouched until the PA-42 lockstep publication | No `docs/legal/*` edit; ADR row superseded; deferral issue filed (CLO) |

## Problem Statement

ADR-344 Gate 3 is NOT PASSED (PARTIAL) because no stage runner exists: nothing implements `POST /v1/dispatch`,
`/v1/reconcile` or `/v1/purge`, and the Worker's `hetzner_tunnel` path has never had a peer. ADR-352 records the
runner design and an Obligation matrix of 23 rows split across the runner, the Worker and the infrastructure. The
cutover (#14327) is blocked until those rows are built. Several rows also expose live Worker gaps that would make a
correct runner behave wrongly (a runner `timeout` recorded as success, a 409 `attempt_in_flight` waited on forever,
an unsigned `found_completed` able to end a run).

## Proposed Solution

One PR, six ordered commits (CTO T16; commit 4 is split into 4a and 4b for review). The PR is squash-merged, the
house default, so the commits exist for review only. The PR body gives per-commit file and line counts excluding
`worker/dist/*`; the bundles are verified by `build-worker.ts --check` and need no line review.

1. **Shared contract.** Move the canonical HMAC builder and verifier into
   `apps/factory-orchestrator/contract/canonical-hmac.ts`, add the `runner-to-worker-response` direction, the
   response verifier, `tenantIdHash()`, and a sibling `runner-wire.ts` holding the wire constants both sides must
   agree on (error codes, reason enum, header names, signed-body builders). Worker behaviour is unchanged by this
   commit; the existing 8 golden vectors stay green, and new `credentialGrade: true` vectors are added.
2. **Worker obligations.** Signed-response verification (dispatch, reconcile, purge, sink 202), the full dispatch
   status mapping, reconcile 4-field binding and the 410 path, the callback `stageAttempt` and `reason` rules,
   `RunnerPurgeWorkflow`, the 23 h bound in `hetzner_tunnel` mode, `dispatchMode` on `/health`, and the
   `hetzner_tunnel` smoke and DR-drill script variants.
3. **`apps/factory-runner/`.** A zero-dependency Node 24 service: `node:http` server on `127.0.0.1`, `node:sqlite`
   store on the LUKS mount, durable nonces with the 300 s fresh-store refusal, attempt-keyed `ops`, signed
   responses, the synthetic engine with a pure-JS git object writer, callback delivery with the D5 retry table,
   startup recovery, purge, the 15-minute sweeper, and the D12 log allowlist.
4. **Host (4a) and Terraform (4b).** 4a: host files in `apps/factory-runner/host/` (cloud-init bootstrap, LUKS open with the
   strict format rule, secret-fetch unit, runner container unit, cloudflared unit with `TimeoutStartSec=60`,
   journald volatile drop-in, Vector config, heartbeat timer) with `host.test.sh`. 4b: the staged Terraform in
   `apps/factory-orchestrator/infra/` (A1/A2/A3 by `runner_stage`, unstaged resources by `runner_enabled`), plus the
   attended-apply wrapper scripts (mint, Better Stack source, Access JWT probe, observability probe, decommission).
5. **Records.** ADR-352 amended and set `accepted` (effective on merge), the ADR-344 §2.3.1 pointer, the C4 model,
   the cutover runbook §3 and §7.3, the service-token rotation runbook, the encryption-posture ledger, the expense
   ledger, the Article 30 PA-42 brackets and `compliance-posture.md`, and the READMEs.

## Technical Approach

### Architecture

```text
FactoryRunWorkflow (Worker)                         factory-runner host (dedicated Hetzner project, hel1)
  dispatch / reconcile / purge  ──Access + HMAC──>  cloudflared (own tunnel, origin_request.access required)
  verifies signed responses     <─signed JSON────     -> 127.0.0.1:8787 runner container (node:24 @sha256, ro src)
  /v1/callbacks/stage           <─HMAC (callback)──      node:sqlite on /var/lib/factory-runner (LUKS mapper)
  RunnerPurgeWorkflow (23h30m)                           workspaces on 2 GiB tmpfs (noexec,nosuid,nodev)
                                                       Vector -> Better Stack source soleur-factory-runner-stg
                                                       heartbeat timer -> Better Stack heartbeat (local /health)
```

**Runner request pipeline (every POST).** Order is fixed so that every refusal is decided before any write (D7):

1. State store open and mount sentinel present, else `503 state_store_unavailable` (unsigned).
2. Route and method pinned (`POST` on the three paths), body cap 64 KiB, `content-type: application/json`.
3. Signature and ±300 s skew through `verifyCanonicalHmacSignature` (shared, nonce-free), else `401 invalid_signature`
   (unsigned).
4. Fresh-store refusal: request timestamp before `meta.created_at + 300 s` gives `503 nonce_store_fresh` (unsigned);
   `/v1/purge` is exempt (D6).
5. Nonce already in `nonces` gives `401 nonce_replay` (unsigned). The Worker treats every 401 as terminal
   `auth_rejected`, and each step re-run already mints a fresh nonce, so this response gets no retry.
6. Route handler decides the signed refusal or acceptance; the accept path commits the nonce and the new row in one
   transaction before the signed `2xx` is written. After the last `await` (HMAC verification), the decision reads
   (`erased_tenants`, admission, `ops`) and the accept transaction run in one synchronous `BEGIN IMMEDIATE` block, so
   a purge cannot commit between the check and the insert.

**Request invariants (all routes).**

- `opKey` is the same for every `stageAttempt` and `executionEpoch` of one `(runId, stage)`. In `hetzner_tunnel` mode
  the Worker refuses a dispatch envelope without an explicit `opKey`, so the per-attempt fallback derivation in
  `dispatchStageOverTunnel` cannot be reached. The runner refuses a dispatch when a `running` row has the same
  `(run_id, stage)` under a different `op_key`.
- `timeoutMs` has a floor of 120,000 at both the Worker ingress and the runner, so the kill time `timeoutMs - 60 s`
  is always positive.
- Startup recovery and the resumption of pending callbacks finish before `listen()`. A pending row whose deadline
  has passed moves to `abandoned` at once. `deadline_ms` is accept time plus `timeoutMs`.
- Stage completion is `UPDATE ... WHERE state = 'running'` and writes nothing when 0 rows change. Purge aborts each
  running stage's `AbortController`, cancels in-memory deliveries for the hash, and deletes workspaces after the
  engine settles. The sweeper deletes any workspace directory with no `running` row.
- A callback answer the D5 table does not list (429, 5xx, a WAF 403, a 3xx under `redirect: error`) is retried with
  a fresh nonce under the same deadline, and logged as `callback_retry` with its status class.
- The Worker maps an unsigned 400 `invalid_envelope` to `dispatch_unexpected_status`, and an unsigned 401 to
  `auth_rejected`. Neither maps to `response_signature_invalid`, so that alert fires only on a status the wire table
  marks signed. A reconcile `found_completed` carrying `reason: timeout` commits `timed_out` / `stage_timeout`,
  which matches the callback mapping. In `hetzner_tunnel` mode, a callback `outcome` outside `{succeeded, failed}` is
  refused with 400.
- Both dispatch sites in `run()` (the first dispatch and `redispatch-stage-after-reconcile`) call one helper,
  `dispatchWithRetries(stepPrefix)`, which owns every retry loop. Step names are
  `<base>-<code>-retry-<i>[-attempt-N]`.

**Dispatch decision order.** Envelope parse (closed key set mirrored from `ALLOWED_ENVELOPE_KEYS`; malformed gives
unsigned `400 invalid_envelope`), then `410 tenant_erased`, `422 tenant_not_admitted`,
`400 stage_timeout_exceeds_runner_cap`, then the `ops` checks (`409 stale_execution_epoch`,
`409 duplicate_in_flight` with stored-callback re-send, `409 attempt_in_flight`), then `429 runner_busy` with
`Retry-After` (admission cap 4 concurrent stages), then the `202` transaction and the async stage start.

**Signed response (T5).** Headers `x-soleur-signature` and `x-soleur-timestamp` only. Canonical input: domain
`soleur-factory/v1`, direction `runner-to-worker-response`, the request's method and path, the fresh timestamp, the
request's nonce, `opKey` (purge: `purge:<tenantIdHash>`), `executionEpoch` (purge: `0`), SHA-256 of the response
body. Body always JSON with numeric `status` and `opKey`.

**State (D7).** One SQLite file, `journal_mode=WAL`, `synchronous=FULL`, one connection:

```sql
CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT NOT NULL);            -- created_at (ms)
CREATE TABLE ops (
  op_key TEXT NOT NULL, execution_epoch INTEGER NOT NULL, stage_attempt INTEGER NOT NULL,
  run_id TEXT NOT NULL, tenant_id_hash TEXT NOT NULL, project_id TEXT NOT NULL, stage TEXT NOT NULL, state TEXT NOT NULL CHECK (state IN ('running','completed')),
  outcome TEXT, reason TEXT, head_sha TEXT, terminal_callback TEXT,
  callback_state TEXT NOT NULL DEFAULT 'pending' CHECK (callback_state IN ('pending','delivered','abandoned')),
  deadline_ms INTEGER NOT NULL, created_ms INTEGER NOT NULL, completed_ms INTEGER,
  PRIMARY KEY (op_key, execution_epoch, stage_attempt));
CREATE TABLE nonces (nonce TEXT PRIMARY KEY, seen_ms INTEGER NOT NULL);
CREATE TABLE erased_tenants (tenant_id_hash TEXT PRIMARY KEY, expires_ms INTEGER NOT NULL);
```

**Synthetic engine (D1, T3).** Per `opKey`: create `<workspaceRoot>/<sha256(opKey)>/repo/.git`, write one blob
(`README.synthetic` containing the `opKey`), one tree and one commit with fixed author/committer
`Soleur Synthetic <synthetic@invalid>` at epoch `0 +0000`, then `refs/heads/main` and `HEAD`. `headSha` is the commit
id. No child process, no network call.

**Worker dispatch retry (inside steps).** Workflows re-run `run()` from the top on resume, so every retry lives in a
`step.do`/`step.sleep` pair: 503 retries with backoff 15/30/60/120/120 s (covers the 300 s fresh window, total cap
360 s) then terminal `dispatch_retryable_upstream`; 429 honours `Retry-After` (clamped 1-300 s) within the stage
deadline; `attempt_in_flight` retries with backoff until the newer attempt's deadline, then terminal
`dispatch_attempt_in_flight`. The 429 and `attempt_in_flight` retries also have a backoff floor of 15 s, and they share one attempt budget
of 120 per `dispatchWithRetries` call with the 503 retries. The cap gives at least 30 minutes of waiting and stays far below the per-instance step limit
of Cloudflare Workflows. Phase 0 reads that limit from the Workflows limits page and records the cited figure in the
PR body. Running out of attempts records `dispatch_runner_busy_exhausted` or `dispatch_attempt_in_flight`. No loop
can create an unbounded number of `step.do`/`step.sleep` pairs inside a 23-hour deadline.

### Implementation Phases

#### Phase 0: Baseline

- Run `bun test apps/factory-orchestrator/worker/`, `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check`
  and `bash apps/factory-orchestrator/infra/main.test.sh`; record pass counts in the PR body as the baseline.
- Write the failing tests first for each phase below (`cq-write-failing-tests-before`).
- **Node 24 first RED case.** Write case 1 of `apps/factory-runner/test/node-runtime.test.sh` first. Inside the
  pinned base image (`mirror.gcr.io/library/node:24-trixie-slim@<runner_base_image_digest>`), with the repo root mounted read-only exactly
  as `factory-runner.service` mounts it, the case:
  - opens a `node:sqlite` database in WAL mode with `synchronous=FULL`, and reads both pragmas back;
  - imports `apps/factory-orchestrator/contract/canonical-hmac.ts` through Node type stripping;
  - verifies one golden vector.

  The case also records the stderr of `node -e 'await import("node:sqlite")'`. If the pinned build still prints an
  `ExperimentalWarning`, the unit's `node` command gains `--disable-warning=ExperimentalWarning`, and `host.test.sh`
  pins it. Production runs Node and Bun only runs the tests, so this case proves the contract module loads in both
  places. Its output goes in the PR body.
- **Type-check baseline.** Run `apps/web-platform/node_modules/.bin/tsc -p apps/factory-orchestrator/worker/tsconfig.json`
  and record the result; nothing type-checks the Worker today. Fix pre-existing errors in scope, or file them per
  `wg-when-an-audit-identifies-pre-existing`.
- Read the Cloudflare Workflows per-instance step limit from the platform limits page. Cite it in the PR body and in
  `runner-wire.ts` as `WORKFLOW_STEP_BUDGET`; the retry budget depends on it.

#### Phase 1: Shared contract (commit 1)

- `git mv apps/factory-orchestrator/worker/test/fixtures/canonical-hmac-golden-vectors.json apps/factory-orchestrator/contract/fixtures/`.
- Create `contract/canonical-hmac.ts`: `HmacDirection` (adds `runner-to-worker-response`), `HMAC_DIRECTIONS`,
  `buildCanonicalHmacInput` (exported), `createCanonicalHmacHeader`, `verifyCanonicalHmacSignature` (skew +
  signature, no nonce), `verifyCanonicalHmacHeader` (wraps it with the nonce store, signature unchanged),
  `verifyCanonicalHmacResponse` (T5), `BoundedNonceStore`, `NonceReplayStore`, `TIMESTAMP_SKEW_MS`, `tenantIdHash`.
  Web Crypto and `TextEncoder` only. `compounding-pipeline.ts` takes its tenant hash from `tenantIdHash`, so the
  tombstone key and the callback ownership check share one implementation.
- Create `contract/bytes.ts`: `UTF8_ENCODER`, `bytesToHex`, `hexToBytes`, `isRecord`, `CONTROL_OR_SEP_RE`, moved out
  of `worker/src/contracts.ts`, which imports them back. The contract therefore never imports Worker code. A test
  asserts that every import in `contract/*.ts` is a relative `./*.ts` specifier, with no `node:` import and nothing
  under `../worker`. Every export of the three contract files carries TSDoc, with `@throws` on the verifiers.
- Create `contract/runner-wire.ts`: header-name constants, `RUNNER_ERROR_CODES`, `CALLBACK_REASONS`
  (`timeout`, `runner_restart_aborted`, `stage_error`), `SIGNED_STATUSES` per route, `buildSignedBody()`,
  `SYNTHETIC_TENANT_RE`, `RUNNER_MAX_TIMEOUT_MS = 82_800_000`, `MIN_RUNNER_SECRET_BYTES = 32`,
  `ADMISSION_CAP = 4` (cx23 has 2 vCPU, and the 2 GiB tmpfs divided by a worst-case synthetic workspace leaves
  margin), `LOG_KEYS`, `WORKFLOW_STEP_BUDGET`, and the dispatch envelope key set, which `contracts.ts` imports so both
  sides share one copy. The closed sets are `as const` arrays with derived union types, never `enum`.
- Boundary parsers in `runner-wire.ts`: `parseRunnerResponse(bytes, expected: { status, opKey })`,
  `parseDispatchRequest(json, headers)` and `parseReconcileReply(json, request)`. Each returns
  `{ ok: true; value } | { ok: false; code }`, with no `as` on parse results.
  - Signatures are verified over the raw bounded `Uint8Array`, which is then parsed as `unknown`.
  - Each parser binds the HTTP status to `body.status` and the request's `opKey` to `body.opKey`. The runner side
    also binds the `soleur-op-key` and `x-soleur-execution-epoch` headers to the body.
  - Integers parse strictly: `/^(0|[1-9]\d{0,15})$/` plus `Number.isSafeInteger`.
  - A `Retry-After` that is not numeric is treated as the 15 s floor.
- `workflow.ts` re-exports nothing new; every importer listed in Research Insights repoints to `../../contract/...`
  (tests: `../../contract/...`). `canonical-hmac-golden.test.ts` reads the moved fixture and asserts the direction set
  equals `HMAC_DIRECTIONS` (now 5 keys).
- Fixture additions (synthesized, `cq-test-fixtures-synthesized-only`): `credentialGrade: true` vectors with 48-byte
  material for every direction, two `runner-to-worker-response` vectors (signed 202, signed 409), one purge request
  vector (`opKey = purge:<hash>`, `executionEpoch = 0`), one signed purge `200` vector.
- `worker/tsconfig.json` `include` becomes `["src", "../contract"]` (`allowImportingTsExtensions` is already on).
  Rebuild both bundles. `build-worker.ts --check` must pass; widen `root` if Bun refuses an
  import outside it.
- Success means:
  - all existing worker tests pass with only their import paths changed;
  - bundle parity is green;
  - `tsc -p apps/factory-orchestrator/worker/tsconfig.json` is clean.

#### Phase 2: Worker obligations (commit 2)

- `workflow.ts` `dispatchStageOverTunnel`: read and verify the signed body on 202/409/410/400/422 (missing or invalid
  signature gives new kind `response_signature_invalid`, terminal `dispatch_response_signature_invalid`); new
  `DispatchOutcome` kinds `attempt_in_flight`, `tenant_not_admitted`, `stage_timeout_exceeds_runner_cap`,
  `runner_busy` (429 with `retryAfterSec`), `store_unavailable` (503 with
  `code: "nonce_store_fresh" | "state_store_unavailable"`); terminal reasons `dispatch_<code>`. `retryable_upstream`
  stays in the union. It is the exhausted-503-loop result, and it also decodes step results that Workflows replay
  from pre-deploy `staging_sink` runs. The consumers of every changed union are found with the three greps of
  `cq-union-widening-grep-three-patterns`, and each is listed in the PR body. Reasons are typed
  `(typeof CALLBACK_REASONS)[number]`.
- Every new switch ends with `const _exhaustive: never = x; throw new Error(...)`, as `workflow.ts` already does.
  That covers `DispatchOutcome` inside `dispatchWithRetries`, the reconcile kinds (including `earlier_attempt_active`
  and `runner_claimed_tenant_erased`), the `CALLBACK_REASONS` mapping, the runner's D5 callback-answer
  classification, and the runner's dispatch decision.
- `FactoryRunWorkflow.run()`: step-wrapped retry loops per Technical Approach; `duplicate_in_flight` keeps waiting
  for the callback; tombstone pre-check (`isTenantErased`) re-read inside every dispatch attempt step (test pins it).
- `runner-tunnel-bridge.ts`: `reconcileByOpKey` sends `tenantIdHash`, verifies the signed reply (missing/invalid gives
  `probe_error` `reconcile_response_signature_invalid`), binds `opKey`, `runId`, `executionEpoch`, `stageAttempt`,
  parses `workspace` and optional `reason`. The binding follows CTO ruling F2:
  - `opKey` and `runId` must match exactly.
  - A lower `(executionEpoch, stageAttempt)`, whether that attempt is running or completed, gives the new kind
    `earlier_attempt_active`. The Workflow routes it to the `attempt_in_flight` retry loop and never commits its
    outcome as this attempt's result.
  - A higher tuple gives `stale_epoch_rejected`, which is terminal.
  - `not_found` echoes the request's fields.

  Both unsigned 503 codes, `nonce_store_fresh` and `state_store_unavailable`, are retried inside the 15/30/60/120/120
  s step loop before falling back to `probe_error` (F3). An edge 502 on dispatch maps to `reconcile_by_op_key`, and
  530 stays terminal (F9). 410 `tenant_erased` returns a new kind `runner_claimed_tenant_erased`
  that the Workflow maps to cancel only when `isTenantErased` confirms, else `probe_error`. `resolveRunnerBridgeConfig`
  derives `purgeUrl` (`/v1/purge`, same origin, override `FACTORY_RUNNER_PURGE_URL`).
- `contracts.ts`: `reason` joins `ALLOWED_ENVELOPE_KEYS` as a closed enum from `runner-wire.ts`; `reason` with
  `outcome: succeeded` refused 400; `MAX_HETZNER_TUNNEL_STAGE_TIMEOUT_MS = 82_800_000` exported.
- `index.ts` callback handler: in `hetzner_tunnel` mode refuse 409 a callback without `stageAttempt` or whose
  `(executionEpoch, stageAttempt)` is below the run's; dedup key becomes `${runId}:${opKey}:${executionEpoch}:${stageAttempt}`.
  In `hetzner_tunnel` mode the callback carries `tenantIdHash` and never `tenantId` (exactly one of the two; the raw
  field is a 400 in that mode; `staging_sink` is unchanged). The ownership check compares it with
  `sha256(run.tenantId)`, and the run-not-found branch reads the tombstone by hash, which the existing key shape in
  `compounding-pipeline.ts` already allows (F1). `FactoryRunWorkflow` makes the same comparison after
  `waitForEvent`. In `hetzner_tunnel` mode, a `waitForEvent` timeout first runs one reconcile step,
  `reconcile-after-wait-timeout[-attempt-N]`. A bound `found_completed` for this exact attempt commits that outcome;
  every other result commits `timed_out` (F4).
  Workflow callback mapping: `reason=timeout` gives `timed_out` / `stage_timeout`; other reasons give `failed` /
  `stage_failed_<reason>`; no reason keeps `stage_failed`.
- `index.ts` `/health`: add `dispatchMode` (resolved mode). `cf-runtime.ts`: `maxStageTimeoutMs` dependency from the
  resolved mode; ingress refusal `timeout_ms_exceeds_hetzner_tunnel_cap`.
- New `runner-purge-workflow.ts`: `RunnerPurgeWorkflow` (instance `purge-<tenantIdHash>`), signed purge client,
  verified signed `200` only counts as acknowledgement, deadline 23 h 30 min from the erase request, R2 receipt
  `erasure-receipts/<tenantIdHash>/runner.json` via `compounding-pipeline.ts` (`result`, `attempts`, `firstAt`,
  `lastAt`, hash only), telemetry `runner_purge_acknowledged` / `runner_purge_unacknowledged`. `index.ts` erase
  handler creates the instance after the R2 tombstone write whenever a runner purge config resolves, regardless of
  dispatch mode (F6). Today that is a no-op, because this PR adds no `FACTORY_RUNNER_*` binding.
  - On "already exists", it reads the instance status. If the instance is errored or terminated, or the receipt
    says `runner-unacknowledged`, it creates `purge-<hash>-r<n>`, with n capped at 5. Once the cap is used up, it
    emits `runner_purge_unacknowledged` and leaves the receipt `runner-unacknowledged`.
  - Any other create failure returns the existing `art17_purge_incomplete` 503, with phase `runner_purge_schedule`.
  - The purge Workflow retries from 30 s, doubling up to a 30-minute cap, within its 23 h 30 min deadline.
  - The receipt expires with the tombstone.

  `cf-entrypoint.ts` exports the entrypoint; binding name `RUNNER_PURGE_WORKFLOW`.
- `dispatch-sink.ts`: sign the 202 (`{status: 202, opKey}`) with the sink secret (T5).
- `telemetry.ts`: allowlist the new events and reasons.
- `worker/scripts/live-staging-smoke.ts` gains `--target runner`, with a two-entry allowlist
  `{ sink: dispatch-staging.soleur.ai, runner: factory-runner-staging.soleur.ai }` that refuses cross-use. The new
  `live-runner-dr-drill.ts` (`--live` gated) targets only `factory-runner-staging.soleur.ai`; it seeds a synthetic tombstone on
  the runner through the signed purge call (runbook tooling (ii)) and reads `workspace` through reconcile (iii).
- Rebuild both bundles.

#### Phase 3: Runner service (commit 3)

- `apps/factory-runner/package.json` (`"type": "module"`, private, no dependencies, scripts `test`
  = `bun test --preload ./test/no-network.ts`, `test:node` = `bash test/node-runtime.test.sh`, `typecheck` via
  `apps/web-platform/node_modules/.bin/tsc`). Bun runs the full suite. The Node 24 leg runs under the production
  engine inside the pinned base image. It covers the WAL store open, durable commit across a process kill, every
  golden vector, one signed dispatch-to-202 round trip, and the TLS 1.3 agent refusing a TLS 1.2-only local server.
  It also runs a `node --test` script against `store.ts`. That script asserts the conditional `UPDATE` reports 0
  changes on a completed row, that a fault between the `ops` insert and the nonce insert rolls back both, and that
  the missing-row value matches what `store.ts` checks. The case takes its `docker run` mount arguments from
  `factory-runner.service`'s `ExecStart`, not a hand-written copy. It pulls the pinned
  image from `mirror.gcr.io`. When neither Docker nor a v24 `node` is present, it fails under `CI=true`; locally it
  is a loud `skip_suite` with the reason. It is registered as a heavy suite in `scripts/lib/test-suite-lanes.sh`.
  `tsconfig.json` (the `soleur:typescript-node` Node-runs-directly block, `types: ["node"]` with `typeRoots` pointing
  at web-platform's `@types`), `README.md`. Per CTO F13 the runner borrows web-platform's locked TypeScript 5.9.3 and
  `@types/node` 22.19.15. The ADR-352 amendment records that toolchain and the gap between the 22 types and the
  Node 24 runtime. The ruling flips to the runner's own devDependencies if it uses a Node-24-only API missing from
  `@types/node` 22, or if `typecheck` must become a required gate.
- Every relative import under `apps/factory-runner/src` carries its `.ts` extension. The runner reaches the contract
  through `../../factory-orchestrator/contract/*.ts`. `tsconfig.json` sets `"lib": ["es2024"]` and
  `include: ["src"]`, because the tests use `bun:test` types.
- Promise handling. Node 24 exits on an unhandled rejection, so every fire-and-forget point is handled explicitly:
  - The request listener is `server.on("request", (req, res) => { void handle(req, res).catch((err) => failRequest(res, err)); })`.
  - Stage start is `void runStage(...).catch(markFailedAndLog)`.
  - Deliveries live in a `Map<deliveryKey, { controller: AbortController; done: Promise<void> }>`. Purge aborts them
    and shutdown awaits them. Backoff uses `setTimeout` from `node:timers/promises` with `{ signal }`, and the
    `AbortError` is narrowed by `name`.
  - Shutdown clears the sweeper interval, then awaits any in-flight sweep and every delivery, and only then calls
    `db.close()`.
  - `main.ts` installs `unhandledRejection` and `uncaughtException` handlers. They log through `log()` with only
    `event` and `reason` (the error's `name`), then exit 1, so a crash never writes a raw stack to stderr.
- `store.ts` details:
  - Rows decode through one `decodeOpsRow(row: unknown): OpsRow` guard, never `as`.
  - `changes` is normalised with `Number(...)`, and a miss is tested as `row === undefined || row === null`.
  - Pragmas are read back after they are set. If the journal mode is not `wal` or `synchronous` is not FULL (2), the
    runner answers `state_store_unavailable`.
  - The transaction helper is synchronous and throws if its callback returns a thenable; a unit test passes it an
    `async` function and expects a throw.
- `log()` is typed `log(fields: { event: LogEvent } & Partial<Record<Exclude<LogKey, "event">, string>>)`, so an
  extra key fails `typecheck`; `log-allowlist.test.ts` enforces the same set at runtime. Whether a stray key throws or is dropped is set by an injected `strict` option, never an
  environment variable.
- `src/` modules as listed in Files to Create. Config refuses secrets under 32 bytes, equal secrets, a non-HTTPS
  `WORKER_ORIGIN`, and a state dir without the mount sentinel `/var/lib/factory-runner/.luks-mapper`. Outbound
  callbacks go through `postCallback()` in `callbacks.ts` (D2):
  - It sends with `https.request` on an `Agent({ minVersion: "TLSv1.3" })`, with
    `signal: AbortSignal.any([purgeSignal, AbortSignal.timeout(30_000)])`.
  - It rejects on a `req` error and on a `res` error or abort.
  - It reads the answer up to a 4 KiB cap, then calls `res.resume()` or `destroy()`, and returns `{ status }`.
  - `node:https` does not follow redirects, so any 3xx is classified as an unlisted answer.
- Kill at `timeoutMs - 60 s`, failure callback `reason: timeout`, workspace deleted; workspace hard bound 23 h 30 min.
- Callback delivery per the D5 table; deadline = stage deadline + 15 min; jittered backoff 2-60 s; every move to
  `abandoned` logs `callback_abandoned` with `opKey` and `reason`.
- Startup: running rows become completed `failed`/`runner_restart_aborted`, workspaces deleted, callbacks queued;
  `pending` callbacks resume. Sweeper at startup and every 15 minutes (`setInterval` with `unref()`; cleared on
  shutdown so `bun test` leaks no timer).
- Logger: JSON lines to stdout, keys limited to `level`, `event`, `reason`, `opKey`, `runId`, `tenantIdHash`, `route`;
  any other key throws in tests and is dropped in production with a `log_field_dropped` event.
- CI wiring: `scripts/test-all.sh` gains `run_suite "apps/factory-runner" bun test apps/factory-runner/`, and three
  `run_suite` entries run `bash apps/factory-runner/host/host.test.sh`,
  `bash apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh` and
  `bash apps/factory-runner/test/node-runtime.test.sh`. All three run inside the required `test` check;
  `infra-validation.yml` runs only `main.test.sh`. `ci.yml` gains `tsc -p apps/factory-orchestrator/worker/tsconfig.json`
  next to "Type-check web-platform", in the job that already runs `npm ci` in `apps/web-platform`. The runner's
  `typecheck` script stays a developer aid outside the required check (CTO F13): the Node 24 runtime leg is the
  authority for Node 24 API correctness;
  `scripts/lib/test-affected-paths.sh` gains `AFFECTED_APPS_FACTORY_RUNNER_PATHS` (`apps/factory-runner/` and
  `apps/factory-orchestrator/contract/`), and the factory-runner suite also runs when the worker suite's paths change.

#### Phase 4: Host files (commit 4a) and Terraform (commit 4b)

- Host runtime dependencies are installed by cloud-init: `docker.io`, `cryptsetup`, `git`, `curl`, `nftables`, and
  `cloudflared` and `vector` from their vendor apt repos at pinned versions. Each `runcmd` entry that touches a secret
  runs under `env -i` with an explicit allowlist. No entry sources an env file with `set -a`, because cloud-init
  joins every `runcmd` entry into one `sh` script.
- Hetzner serves `user_data`, which carries the read token, to any process on the host. A host nftables output rule
  closes that path to everything except root: `meta skuid 0 ip daddr 169.254.169.254 accept`, then
  `ip daddr 169.254.169.254 drop`. A forward rule also drops the Docker bridge's traffic to that address. This is the
  `bastion-cloud-init.yml` shape.
- On every boot, after its fetch succeeds, `factory-runner-secrets-base.service` shreds every cloud-init copy of
  `user_data` on the root disk. The Hetzner datasource re-crawls metadata at each boot, so a first-boot-only shred
  would not hold. The paths are `/var/lib/cloud/instance/user-data.txt*`, `obj.pkl`, `cloud-config.txt` and
  `scripts/runcmd`, plus the matching lines in `/var/log/cloud-init.log` and `/var/log/cloud-init-output.log`.
- `host.test.sh` asserts all three: the rules, the shred step, and the `env -i` shape of each secret-touching
  entry.
- `factory-runner.service` mounts the pinned checkout's repo root read-only, so the relative contract imports and the
  root `package.json` resolve exactly as in tests. `host.test.sh` asserts the `-v` arguments.
- `apps/factory-runner/host/`: `bootstrap.sh` (installs units and drop-ins from the verified clone), `luks-open.sh`
  (T9 rule, attach wait and size-0 guards copied from the git-data precedent, mapper `factory-runner-state`, writes the
  sentinel only right after a fresh `mkfs.ext4`), `secrets-fetch.sh` (T17a), `heartbeat.sh` (pings only when
  `curl -fsS http://127.0.0.1:8787/health` is `ok`, and emits one info-level `runner_heartbeat` journald line per
beat, which Vector ships because the runner's own `vector.toml` has no level floor below info). `secrets-fetch.sh`
latches only on full health: all four A3 secrets present, both HMAC secrets at least 32 bytes and different from
each other, and `WORKER_ORIGIN` an https origin. Exit 0 with a partial set is not a latch. Then the units, `journald-factory-runner.conf`
  (`Storage=volatile`, `RuntimeMaxUse=64M`, `MaxRetentionSec=7day`), `vector.toml` (journald source with
  `include_matches.SYSLOG_IDENTIFIER` = `factory-runner`, `cloudflared`, `factory-runner-luks`,
  `factory-runner-secrets`, `factory-runner-boot`, `factory-runner-heartbeat`; credential-shape scrub; shipped levels
  include `info`), `host.test.sh`.
- Terraform files per `## Infrastructure (IaC)`. The runner closed sets and mutation rows live in
  `tests/runner-closed-sets.sh`, which `main.test.sh` sources, keeping the single entry point `infra-validation.yml`
  calls. `main.test.sh` exports one `TF_PLUGIN_CACHE_DIR` for the root init and the F8 fixture init.
- Runbook §3 notes that a base-digest bump in `apps/web-platform/Dockerfile` means a host replace at the next
  attended session, under the committed host-replace set.
- Scripts in `apps/factory-orchestrator/infra/scripts/` per `## Infrastructure (IaC)`, with `runner-scripts.test.sh`
  (stubbed `doppler`, `curl`, `terraform`). The stubs replay the real tools' output shapes. The shape is captured once at work time
  with read-only calls (Doppler `me` and token-list JSON, a `terraform show -json` plan from a mocked root). Every
  value is then replaced with a synthesized one (token slugs, workplace ids, emails, timestamps), and only the
  synthesized file is committed, with a header recording the capture command and date
  (`cq-test-fixtures-synthesized-only`). The two
  credential-bearing scripts, `mint-runner-read-token.sh` and `create-betterstack-source.sh`, re-exec into a closed
  environment. They follow the CLOSED ENVIRONMENT block in `plugins/soleur/scripts/cloudflare-readonly.sh` and never
  put a token on argv.
- `runner-cloud-init.yml` is tested at both rendered arms, the `UNMINTED` sentinel arm and a synthetic-token arm,
  each rendered once at `hel1`; the location does not move the byte count. Each render is parsed with `python3 -I` and `yaml.safe_load`, its top-level keys are pinned
  to a closed set, and its `runcmd` lines are split on newlines only. The `base64gzip` render of each arm is
  measured against the 32 KiB cap.
- **Rollback recipe (runbook §3), rehearsed in a scratch detached worktree.** The PR lands as one squash commit,
  `<squash>`. There are two arms:
  - Before A1: `git revert <squash>`, then Apply 0. Expected plan: `cloudflare_workflow.runner_purge` and
    `terraform_data.runner_guard[0]` are deleted, and both bundles update.
  - After A1: restore `apps/factory-orchestrator/worker/` from `<squash>^` on top of HEAD, keeping `contract/`.
    Then rebuild both bundles, run the worker suite and `build-worker.ts --check`, and adjust
    `apps/factory-runner/test/worker-runner.integration.test.ts`, which imports the Worker. A full revert after A1
    would drop `prevent_destroy` resources from the configuration, and the apply would stop on them.

#### Phase 5: Records (commit 5)

- ADR-352 amendments (see `## Architecture Decision (ADR/C4)`), status `accepted`, "On `main` today:" list rewritten.
- Status-flip sweep: grep `knowledge-base/legal/`, `knowledge-base/engineering/operations/runbooks/` and the C4
  files for the runner nouns (`factory-runner`, `stage runner`, `Gate 3`, `ADR-352`). Look for future-tense claims
  ("will", "PLANNED", "not built") and for negative claims this build falsifies ("no stage runner exists"). Route
  each legal-register hit to the CLO's append-only wording, and record every hit with its row or cell anchor in the
  PR body.
- `plugins/soleur/test/preflight-discoverability-test.test.ts`: raise `BASELINE_DECLARED_PROBES` from 122 to 123,
  with a PLACEMENT, TRUTH and NO SUBSTITUTE comment for this plan's `credentials_required`. The plan is committed at
  planning time, so the G1 ratchet is red on this branch until that bump lands in commit 5.
- ADR-344 §2.3.1: the "Worker-side contract v0 (proposed)" banner points at ADR-352 as the ratified contract.
- C4 edits and regenerated `model.likec4.json`.
- Runbook `adr-344-factory-runner-tunnel-cutover.md` §3 (Apply 0, A1 Better Stack source, A2 mint, A3 secret wait and
  JWT probe, commands without `factory_dispatch_mode`, `RUNNER_DOPPLER_PROJECT=soleur-factory-runner` fixed) and
  §7.3 decommission step; `cloudflare-service-token-rotation.md` runner section; `betterstack-log-query.md` runner
  source.
- `scripts/encryption-posture-ledger.json` rows; `knowledge-base/operations/expenses.md` rows (COO);
  `knowledge-base/legal/article-30-register.md` PA-42 brackets and `compliance-posture.md` Hetzner note (CLO);
  `apps/factory-orchestrator/README.md`.

## Files to Create

- `apps/factory-orchestrator/contract/canonical-hmac.ts`
- `apps/factory-orchestrator/contract/runner-wire.ts`
- `apps/factory-orchestrator/contract/bytes.ts`
- `apps/factory-orchestrator/contract/fixtures/canonical-hmac-golden-vectors.json` (moved, then extended)
- `apps/factory-orchestrator/worker/src/runner-purge-workflow.ts`
- `apps/factory-orchestrator/worker/scripts/live-runner-dr-drill.ts`
- `apps/factory-orchestrator/worker/test/runner-response-signing.test.ts`
- `apps/factory-orchestrator/worker/test/dispatch-runner-mapping.test.ts`
- `apps/factory-orchestrator/worker/test/runner-purge-workflow.test.ts`
- `apps/factory-orchestrator/worker/test/callback-attempt-reason.test.ts`
- `apps/factory-runner/package.json`, `apps/factory-runner/tsconfig.json`, `apps/factory-runner/README.md`
- `apps/factory-runner/src/main.ts`, `config.ts`, `log.ts`, `state-mount.ts`, `store.ts`, `server.ts`,
  `request-auth.ts`, `dispatch.ts`, `reconcile.ts`, `purge.ts`, `admission.ts`, `stage-runner.ts`, `callbacks.ts`,
  `sweeper.ts`, `startup-recovery.ts`, `engine/stage-engine.ts`, `engine/synthetic.ts`,
  `engine/git-objects.ts`
- `apps/factory-runner/test/no-network.ts`, `helpers.ts`, `golden-vectors.test.ts`, `dispatch.test.ts`,
  `reconcile.test.ts`, `purge.test.ts`, `store.test.ts`, `nonce-fresh.test.ts`, `startup-recovery.test.ts`,
  `callbacks.test.ts`, `sweeper.test.ts`, `git-objects.test.ts`, `log-allowlist.test.ts`, `state-mount.test.ts`,
  `config.test.ts`, `worker-runner.integration.test.ts`, `node-runtime.test.sh`
- `apps/factory-runner/host/bootstrap.sh`, `luks-open.sh`, `secrets-fetch.sh`, `heartbeat.sh`,
  `factory-runner-luks.service`, `factory-runner-secrets-base.service`, `factory-runner-secrets.service`, `factory-runner.service`,
  `factory-runner-cloudflared.service`, `factory-runner-heartbeat.service`, `factory-runner-heartbeat.timer`,
  `journald-factory-runner.conf`, `vector.toml`, `host.test.sh`
- `apps/factory-orchestrator/infra/runner-variables.tf`, `runner-guards.tf`, `runner-access.tf`, `runner-doppler.tf`,
  `runner-volume.tf`, `runner-host.tf`, `runner-tunnel.tf`, `runner-tunnel-up.tf`, `runner-cloud-init.yml`
- `apps/factory-orchestrator/infra/tests/runner-stages.tftest.hcl`
- `apps/factory-orchestrator/infra/tests/fixtures/hcloud-null-token/main.tf` (F8 real-provider plans at `none` and `access`)
- `apps/factory-orchestrator/infra/runner.auto.tfvars` (`runner_stage = "none"`, `runner_enabled = false`, the other
  five inputs at their defaults; F11)
- `apps/factory-orchestrator/infra/scripts/runner-apply.sh`, `mint-runner-read-token.sh`,
  `create-betterstack-source.sh`, `runner-access-jwt-probe.sh`, `runner-observability-probe.sh`,
  `runner-decommission-offtf.sh`, `runner-plan-shape.sh`, `runner-scripts.test.sh`
- `apps/factory-orchestrator/infra/runner-expected-sets.json` (Guard 1 sets: Apply 0, A1, A2, A3, host-replace,
  callback-rotation, each rollback step)
- `apps/factory-orchestrator/infra/tests/runner-closed-sets.sh` (runner closed sets and mutation rows, sourced by
  `main.test.sh`)

## Files to Edit

- `apps/factory-orchestrator/worker/src/workflow.ts`, `runner-tunnel-bridge.ts`, `index.ts`, `contracts.ts`,
  `cf-runtime.ts`, `cf-entrypoint.ts`, `dispatch-sink.ts`, `main-guard-do.ts` (import path), `telemetry.ts`,
  `compounding-pipeline.ts` (receipt writer)
- `apps/factory-orchestrator/worker/scripts/build-worker.ts` (only if `root` must widen), `live-staging-smoke.ts`,
  `live-staging-dr-drill.ts` (import paths; sink 202 verification)
- `apps/factory-orchestrator/worker/tsconfig.json`, `worker/dist/index.js`, `worker/dist/dispatch-sink.js`
- Worker tests repointed or extended: `canonical-hmac-golden.test.ts`, `workflow-tunnel.test.ts`,
  `runner-tunnel-bridge.test.ts` (`srcFiles()` also scans `contract/`), `cf-runtime-runner-credentials.test.ts`,
  `privacy-endpoints.test.ts`, `dispatch-sink.test.ts`, `live-staging-dr-drill.test.ts`, `compounding-r2.test.ts`,
  `gate2-hardening.test.ts`, `main-guard-merge.test.ts`, `helpers.ts`
- `apps/factory-orchestrator/infra/.gitignore` (negation for `runner.auto.tfvars`, F11)
- `apps/factory-orchestrator/infra/main.tf` (hcloud provider pinned `~> 1.63.0`, `cloudflare.dns` alias), `access.tf`, `variables.tf`, `outputs.tf` (T10
  wording; runner outputs `runner_tunnel_id`, `runner_access_aud`, `runner_server_id`), `worker.tf`
  (`RUNNER_PURGE_WORKFLOW` binding + `cloudflare_workflow.runner_purge`), `main.test.sh`, `.terraform.lock.hcl`
- `apps/factory-orchestrator/README.md`
- `scripts/test-all.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/encryption-posture-ledger.json`
- `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` 122 to 123, with the
  PLACEMENT, TRUTH and NO SUBSTITUTE entry)
- `plugins/soleur/lib/heartbeat-manifest.ts` (runner heartbeat row, ADR-117); whatever row
  `heartbeat-live-reconcile.ts` needs for the script-created heartbeat and `callback_abandoned` log alert, read at
  work time so `scheduled-terraform-drift.yml` stays green
- `.github/workflows/infra-validation.yml` and `plugins/soleur/test/infra-validation-detect.test.sh` (a change to
  `apps/web-platform/Dockerfile` also selects `apps/factory-orchestrator/infra`, as #13620 did for keyward)
- `.github/workflows/ci.yml` (Worker `tsc` step)
- `scripts/lib/test-suite-lanes.sh` (`node-runtime.test.sh` registered as a heavy suite)
- `tests/scripts/test-infra-privileged-tier-census.sh` (only if the new `doppler_project` trips a census row; the
  census run decides)
- `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`
- `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `model.likec4.json`
- `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`,
  `cloudflare-service-token-rotation.md`, `betterstack-log-query.md`
- `knowledge-base/operations/expenses.md`
- `knowledge-base/legal/article-30-register.md`, `knowledge-base/legal/compliance-posture.md`

## Open Code-Review Overlap

None. 112 open `code-review` issues were checked against `apps/factory-orchestrator`, `apps/factory-runner`, the
cutover runbook, the posture ledger, `article-30-register`, `privacy-policy.md`, `tunnel.tf`, `test-affected-paths`,
`ADR-352` and `ADR-344`; no body names any of them.

## Alternative Approaches Considered

| Option | Rejected because |
|---|---|
| Split into two PRs (shared HMAC + Worker, then runner + infra) | A window where the Worker enforces signed responses no runner produces; nothing deploys at merge anyway (CTO T16) |
| Private GHCR image + pull credential | No allowed credential (read PAT revoked, App tokens cannot pull) (T2) |
| Public GHCR package | Visibility flip has no API; adds a registry for code that is already public (T2) |
| `doppler_service_token` in this root or a sibling root | Puts the read token in Terraform state, breaking D2 (T1) |
| Shelling out to `git` for the synthetic commit | Needs a binary in the slim image and a child process on a `noexec` tmpfs (T3) |
| Queue self-re-enqueue or DO alarm for purge retry | Mixes message kinds into the compounding consumer, or binds purge to an unrelated object (T7) |
| App-level Access JWT validation now | Second outbound call; HMAC stays the authenticator; built only if probe (a) fails (T11) |
| Copying the HMAC module into the runner with a parity test | A second source that can drift (T4) |
| `logtail_source` Terraform resource for the runner ingest token | The token is not marked Sensitive; declined repo-wide (ADR-198 addendum, #13341) (T12) |

## Operator Holds

<!-- lint-infra-ignore start: names the two standing operator authorization holds from the brief verbatim; this PR performs neither -->
- Hold: Operator-authorizes: creating the dedicated Hetzner project and its project-scoped hcloud token (Hetzner offers no project-create API; the token is staged in Doppler `soleur-infra-privileged/prd` as `HCLOUD_TOKEN_FACTORY`, runbook §2.1).
- Hold: Operator-authorizes: the attended terraform apply that creates the runner host, tunnel and Access app/policy (the Apply 0 bundle refresh, A1, A2 and A3 stages of runbook §3, each named per command in-session; the ADR-331 gated Access family halts routine apply).
<!-- lint-infra-ignore end -->

Both holds stand after merge. This PR ships code and Terraform only; nothing is provisioned by the merge. At ship
time the work phase files one `action-required` issue carrying both holds verbatim, and `#14327` is marked
blocked by it (`gh issue edit 14327 --add-blocked-by <N>`), so closing #14326 leaves the holds tracked
(`wg-block-pr-ready-on-undeferred-operator-steps`).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly. The Worker is the staging
  `soleur-factory-orchestrator-staging`, the runner is not provisioned at merge, and only synthetic
  `tenant-staging-*` tenants can reach either. The first visible artifact would be a red staging drill in #14327.
- **If this leaks, the user's data is exposed via:** no user data path exists today: PA-42 is NOT LIVE, admission is
  synthetic-only (signed 422 otherwise), and runner state holds only SHA-256 tenant hashes. A leaked runner HMAC or
  tunnel credential would let an attacker drive synthetic stages on the staging runner until the R-compromise
  revoke order (Credential inventory) runs.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** staging-only surfaces with synthetic tenants and no customer data; the
  production-authorization gates (real engine, non-synthetic admission, PA-42 LIVE) are explicitly out of this PR.
- `threshold: none, reason: the touched Art. 17 erase path and runner state belong to the staging factory orchestrator, which admits only synthetic tenant-staging-* tenants while PA-42 is NOT LIVE, so no customer data or user-facing surface is reachable.`

## Infrastructure (IaC)

### Terraform changes

All in the existing root `apps/factory-orchestrator/infra/` (R2 backend unchanged, D14 forbids a new root):

- `main.tf`: add `hcloud = { source = "hetznercloud/hcloud", version = "~> 1.63" }` and
  `version = "~> 1.63.0"`, with the lock at 1.63.0 to match web-platform. Raising the pin requires a fresh
  `userDataHashSum` measurement, recorded with the bump (F12).
  `provider "hcloud" { token = coalesce(var.hcloud_token_factory, format("%064d", 0)) }`. This is measured, not
  assumed: with the 1.63.0 provider, a null token fails every plan of the root (`Missing Hetzner Cloud API token`),
  even with zero hcloud resources. A token that is not 64 characters fails with `must be exactly 64 characters`. A
  64-character placeholder with zero resources plans `No changes`. `coalesce` also catches the `""` that runbook
  §3.0's export passes when the Doppler key is absent, so Apply 0 and every Gate 2 apply keep working before hold 1
  is discharged (T15 is resolved by this measurement). Lock file updated with `terraform providers lock` for
  `linux_amd64` and `darwin_arm64`.
- `runner-variables.tf`: `runner_stage` (`none`/`access`/`host`/`tunnel_up`, default `none`), `runner_enabled`
  (default `false`), `runner_location` (`hel1`/`fsn1`/`nbg1`, default `hel1`), `runner_server_type` (default `cx23`,
  validated to `cx23`/`cpx12`), `hcloud_token_factory` (sensitive, default `null`), `runner_commit_sha`
  (`^[0-9a-f]{40}$`, default `null`), `runner_base_image_digest` (default web-platform's
  `sha256:83079001d4ca6bf276035aa1c7b819b9542fc87a858a4fdc52ccc014bbf92143`),
  `runner_doppler_read_token` (sensitive, default `"UNMINTED"`), `runner_betterstack_ingest_host` (default `null`),
  `runner_secret_generation` (number, default `1`; F5), `cf_api_token_dns_edit` (sensitive, default `null`; F7).
  Locals: `runner_hostname = "factory-runner-staging.soleur.ai"`, `runner_doppler_project = "soleur-factory-runner"`,
  stage ordinals.
- `runner-guards.tf`: `terraform_data.runner_guard` (count 1) with preconditions: stage not `none` requires
  `runner_enabled`; `runner_enabled` requires `length(coalesce(var.hcloud_token_factory, "")) == 64`; `host`/`tunnel_up` require the commit SHA and
  the Better Stack ingest host.
- `runner-access.tf` (A1, `runner_stage >= access`): `cloudflare_zero_trust_access_service_token.factory_runner`
  (`duration = "8760h"`, `create_before_destroy`), `cloudflare_zero_trust_access_policy.factory_runner`
  (`non_identity`), `cloudflare_zero_trust_access_application.factory_runner` (`domain = local.runner_hostname`,
  `service_auth_401_redirect = true`, `session_duration = "15m"`), `random_password.runner_dispatch_hmac_secret`
  (48, no specials), Worker-side copies in `soleur/dev_factory_staging`: `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`,
  `FACTORY_RUNNER_ACCESS_CLIENT_ID`, `FACTORY_RUNNER_ACCESS_CLIENT_SECRET`.
- `runner-doppler.tf` (unstaged, `runner_enabled`): `doppler_project.factory_runner` and
  `doppler_environment.factory_runner_stg` (`slug = "stg"`), both `prevent_destroy`; `random_password.runner_luks_key`
  (64) and `doppler_secret.runner_luks_key` (`RUNNER_LUKS_KEY`) in that config, both `prevent_destroy` (D14
  host-lifetime secrets: a replaced key would rotate the Doppler copy while the volume stays keyed to the old value,
  and the next boot would fail closed on unreadable data). Each `doppler_secret` names
  `project = doppler_project.factory_runner[0].name` and `config = doppler_environment.factory_runner_stg[0].slug`,
  so the cold A1 apply cannot race with `Could not find requested config`. If the privileged-tier census requires
  literals, keep them and add `depends_on = [doppler_environment.factory_runner_stg]` instead. No
  `doppler_service_token`, no `data "doppler_secret(s)"`.
- `runner-volume.tf` (unstaged, `runner_enabled`): `hcloud_volume.factory_runner_state` (10 GB, `location =
  var.runner_location`, no `format`, `delete_protection = true`, `prevent_destroy`).
- `runner-host.tf` (A2, `runner_stage >= host`): `terraform_data.runner_host_inputs` (input = SHA-256 of the keyless
  cloud-init render + commit SHA + base digest), `hcloud_server.factory_runner` (`image = "ubuntu-24.04"`,
  `server_type = var.runner_server_type`, `location = var.runner_location`, `user_data = base64gzip(render)`,
  public IPv4 for egress only, `firewall_ids = [hcloud_firewall.factory_runner[0].id]` at create time so the host
  never boots without its firewall, `shutdown_before_deletion = true`, `lifecycle { ignore_changes = [user_data];
  replace_triggered_by = [terraform_data.runner_host_inputs[count.index]] }`,
  `depends_on = [cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner, cloudflare_dns_record.factory_runner]`,
  no `network` block), `hcloud_firewall.factory_runner` (zero `rule` blocks),
  `hcloud_volume_attachment.factory_runner_state` (`automount = false`, no `prevent_destroy`, so rollback and replace
  can detach it).
  - The `depends_on` matters both ways. A Cloudflare write failure aborts A2 before the billable host exists and
    before the minted token is used. On rollback, the server is destroyed before the tunnel.
  - A plan-time precondition holds the `base64gzip` render under Hetzner's 32,768-byte cap, following the
    `bastion.tf` precedent.
  - The template receives `hcloud_volume.factory_runner_state[0].id`. `luks-open.sh` opens
    `/dev/disk/by-id/scsi-0HC_Volume_<id>`, as `cloud-init-git-data.yml` `GIT_DATA_LUKS_DEV` does. The id is stable
    because the volume is unstaged, and it is part of the keyless-render hash.
  - The attachment is created after the server, so the attach-wait in `luks-open.sh` is longer than that gap.
  - With no `ssh_keys`, Hetzner emails a root password. Cloud-init sets `ssh_pwauth: false` and `disable_root: true`
    and masks `ssh.service`. The Credential inventory lists that emailed password as inert.
- `runner-tunnel.tf` (A2). This root pins cloudflare v5.30.0, and `apps/web-platform/infra/tunnel.tf` is on v4, so
  that file is not a template. Each shape below passed `terraform validate` against the cached 5.30.0 provider in a
  scratch root:
  - `random_id.runner_tunnel_secret` (`byte_length = 32`, `.b64_std`).
  - `cloudflare_zero_trust_tunnel_cloudflared.factory_runner`, with `config_src = "cloudflare"` and
    `ignore_changes = [tunnel_secret, config_src]`. The v4 name `secret` fails validate.
  - `cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner`, with ingress from `local.runner_hostname` to
    `http://127.0.0.1:8787` and `origin_request = { access = { required = true, team_name =
    local.cf_access_team_name, aud_tag = [cloudflare_zero_trust_access_application.factory_runner[0].aud] } }`. The
    block form `access { }` fails validate. `local.cf_access_team_name` is the subdomain prefix of
    `data "cloudflare_zero_trust_organization"` `.auth_domain`. Catch-all `http_status:404`.
  - `cloudflare_dns_record.factory_runner`, a proxied CNAME to `<tunnel_id>.cfargotunnel.com`, managed through a
    second provider alias, `cloudflare.dns` (F7). The record is the alias's only resource.
    - The alias's token is `var.cf_api_token_dns_edit`: sensitive, default null, and required by the guard at
      `runner_stage >= host`.
    - The wrapper reads it at apply time from the existing Doppler secret `soleur/prd_terraform`
      `CF_API_TOKEN_DNS_EDIT` into process memory. That secret is scoped to Zone.DNS:Edit on soleur.ai only, and
      this adds no new Doppler write.
    - It reuses a credential, as `hr-tf-variable-no-operator-mint-default` prefers.
    - The rotation runbook names the factory root as its second consumer.
- `runner-tunnel-up.tf` (A3, `runner_stage >= tunnel_up`): `data "cloudflare_zero_trust_tunnel_cloudflared_token"
  "factory_runner"` (v5 has no token attribute on the tunnel resource) and `doppler_secret` in
  `soleur-factory-runner/stg`: `TUNNEL_TOKEN` (from that data source), `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`, `CALLBACK_HMAC_SECRET` (both from the existing
  `random_password` resources, so a rotation is one apply), `WORKER_ORIGIN`.
- `worker.tf`: `cloudflare_workflow.runner_purge` (`jurisdiction = "eu"`) and the `RUNNER_PURGE_WORKFLOW` binding
  (ungated; an instance starts whenever a runner purge config resolves, regardless of dispatch mode, per F6). No `FACTORY_RUNNER_*` Worker binding and no
  `FACTORY_DISPATCH_MODE` binding in this PR (#14327, Apply B).
- Sensitive variables and their source: `TF_VAR_hcloud_token_factory` from `soleur-infra-privileged/prd`
  `HCLOUD_TOKEN_FACTORY`; `TF_VAR_runner_doppler_read_token` from `mint-runner-read-token.sh` (process memory only);
  existing `TF_VAR_cf_factory_api_token` and `TF_VAR_doppler_token_tf` from `soleur-infra-privileged/prd`.

Scripts (`apps/factory-orchestrator/infra/scripts/`):

- `runner-apply.sh <stage>`: wraps the runbook §3.0 `factory_tf` command.
  - **`--preflight`** probes each credential against the API surface it must write, with a known-granted control
    probe. A clean `terraform plan` cannot show a missing permission, so these probes are the only early signal:
    - `CF_FACTORY_API_TOKEN` against Access apps, tunnels, Workflows and DNS on the `soleur.ai` zone. The control is
      the Workers scripts list.
    - The TF Doppler token's type, through the Doppler `me` endpoint. It must be workplace-scoped.
    - `HCLOUD_TOKEN_FACTORY` against the project's server count, and the capacity of the chosen type at the chosen
      location: `GET /v1/server_types?name=<type>` read as `locations[] | select(.name == <loc>) | .available`.
      Runbook §2.2 item 2 currently probes `/v1/datacenters`, which is removed, and is rewritten in Phase 5. This
      probe runs before A1 because the volume fixes `runner_location` from A1 on (`prevent_destroy` blocks a
      replace). Relocating after A1 is a decommission, done as a committed diff.

    Measured at plan time on 2026-12-20, read-only:
    - Workers scripts 200, Access apps 200, tunnels 200 (read only, so Tunnel Edit is still unproven), Workflows 200.
    - DNS records on `soleur.ai`: **403**.
    - The TF Doppler token is `personal` (workplace `Soleur`).
    - `HCLOUD_TOKEN_FACTORY` is absent, consistent with the first hold.

    - `CF_API_TOKEN_DNS_EDIT` (`soleur/prd_terraform`) on DNS records for `soleur.ai`: **200**.

    The DNS record therefore goes through the `cloudflare.dns` alias (CTO ruling F7). The preflight hard-stops
    unless that token answers 200. The tunnel-write probe uses a disposable `factory-runner-preflight-<utc>` tunnel,
    created and then deleted, to prove Tunnel Edit before A2. If either probe answers 403, the run stops before any
    write, and the scope change is named as an `Operator-authorizes:` step inside hold 2's attended session.
  - **Plan.** It plans to a saved file inside a `0700` directory under `$XDG_RUNTIME_DIR` (tmpfs), never the repo or
    `/tmp`. It prints `plan_changes`/`plan_deletes`, calls `runner-plan-shape.sh <plan.json> <stage>`, which compares the plan with the
    stage's `(address, actions)` pairs in the committed `runner-expected-sets.json`. It exits non-zero on any
    difference (Guard 1).
  - **Quiesce.** For any plan that deletes or replaces `hcloud_server.factory_runner` or the volume attachment, it
    first calls the Hetzner shutdown action and polls, with a bound, until the server's `status` is `off`. Only then
    does it apply, so an open LUKS mapper under SQLite is never hot-unplugged.
  - **`host` stage.** The owner reviews the plan made with the `UNMINTED` sentinel; that plan holds no credential.
    At `--apply`, the script:
    1. Mints a new read token, without revoking the old one.
    2. Re-plans into the tmpfs directory and asserts the change set is identical to the reviewed one.
    3. Applies that saved plan at once, then deletes it. A saved plan holds the rendered `user_data` in cleartext.

    It refuses to apply any plan that creates the server with the sentinel. It never applies without the
    `--apply <planfile>` argument the owner names.
- `mint-runner-read-token.sh`:
  - **`mint`** creates one read token named `factory-runner-host-<utc>` on `soleur-factory-runner/stg`. It prints
    only the slug to stderr and hands the value to the caller's process environment only.
  - **`--revoke-others <slug>`** runs after the new host's heartbeat is `ok`. It revokes every other token on the
    config and asserts that exactly one remains.

  Every `runner-apply.sh host|tunnel_up` run ends by printing the token count on `soleur-factory-runner/stg`. When
  the count is above one and the heartbeat is `ok`, it runs `--revoke-others`; otherwise it prints the pending
  revoke. The order matters. If an apply is abandoned or fails, the running host keeps its working token. A revoke done
  before the new host exists would leave the old host unable to fetch secrets. The script mints a token outside
  Terraform, which `hr-tf-variable-no-operator-mint-default` would otherwise flag. ADR-352 D2 forbids the token in
  state, and the mint is automated (no human mint), so this exception is recorded in the ADR-352 D2 amendment.
- `create-betterstack-source.sh`: find-or-create `soleur-factory-runner-stg` (Telemetry API, `betterstack_api_token`
  from `prd_terraform`) and a paused heartbeat `soleur-factory-runner-stg` (5 min period, 10 min grace); writes the
  ingest token and heartbeat URL into `soleur-factory-runner/stg` through the Doppler API with the value on stdin;
  prints only the source id, ingest host and heartbeat id.
- `runner-access-jwt-probe.sh`: verification item (a): one request with the Worker service token to a runner route
  where a bypassed origin answers differently (`/v1/reconcile` with an unsigned body must reach the runner and get
  `401 invalid_signature`; without service-token headers it must get the Access 401/403).
- `runner-observability-probe.sh`: a thin wrapper over `scripts/betterstack-query.sh --table <runner table> --grep
  runner_heartbeat` (also `sweeper_run`), printing the event names found. The Telemetry API token reads source
  metadata only, not log rows, so the probe uses the ClickHouse connection. `create-betterstack-source.sh` also
  prints the table identifier (`t<team>_<table>_logs`).
- `runner-decommission-offtf.sh`: deletes the Better Stack source and heartbeat, revokes every token on the runner
  config. The Terraform half of decommission, in runbook §7.3, is two applies of committed diffs: first
  `delete_protection = false`; then `prevent_destroy` removed and `runner_enabled = false`.

### Apply path

(a) cloud-init only: the host does not exist yet. Sequence (all attended, all under the second hold): Apply 0
(`runner_stage=none`, refreshes both Worker bundles and adds `cloudflare_workflow.runner_purge`), A1
(`runner_stage=access runner_enabled=true`: Access trio, dispatch HMAC secret and its Worker copies, plus the unstaged
Doppler project, `stg` environment, LUKS key and volume; then `create-betterstack-source.sh`), A2
(`runner_stage=host`: mint, then server, firewall, volume attachment, tunnel, tunnel config, DNS), A3
(`runner_stage=tunnel_up`: the four runner-config secrets; the host's secret-fetch unit picks them up within 60 s).
Blast radius: a new isolated project and host; the existing Gate 2 Worker gets a bundle refresh at Apply 0. Expected
downtime: none (staging, no traffic in `staging_sink` beyond drills). Rollback lowers `runner_stage` one step in a
full-plan apply; `runner_enabled` stays `true` so the unstaged resources survive. Under F11, a rollback first needs
the lowered `runner.auto.tfvars` to land on `main` through a reviewed PR, so incident lead time includes one PR.

### Host fan-out

No `terraform_data` SSH provisioner exists or is added; the root is not under `apps/web-platform/infra/`; the runner is
a single host with no fleet siblings.

### Distinctness / drift safeguards

- Doppler: the runner project has exactly one environment `stg`; no resource has slug or name `prd` (runbook §2.2 item
  6; `main.test.sh` asserts it).
- No `hcloud_network`, one named shared secret. `main.test.sh` asserts there is no `network` block on the server.
  It also asserts that the runner's dispatch secret is a `random_password` distinct from the sink's
  `FACTORY_DISPATCH_HMAC_SECRET`, and that no runner secret is shared with web-platform or the sink.
  `CALLBACK_HMAC_SECRET` (`random_password.callback_hmac_secret`) is the one named shared secret, held by the
  Worker, the runner, and the operator drill through `soleur/dev_factory_staging`. `main.test.sh` pins it by address
  (F10). The sink binds only `FACTORY_DISPATCH_HMAC_SECRET`, so it cannot forge callbacks.
- The live stage is committed. `apps/factory-orchestrator/infra/runner.auto.tfvars` holds every non-secret runner input:
  `runner_stage`, `runner_enabled`, `runner_commit_sha`, `runner_betterstack_ingest_host`, `runner_secret_generation`,
  `runner_server_type` and `runner_location`. A negation is added to that root's `.gitignore`, which ignores
  `*.tfvars`. `main.test.sh` asserts the file assigns exactly those seven declared names and no secret. Without the
  commit SHA and ingest host on `main`, any routine apply after A2 would fail the guard or plan a host replace.
  `runner-apply.sh` runs `git fetch origin main` itself, then asserts that all seven values match `origin/main`, and
  that its optional stage argument, when given, equals the committed stage. Each stage transition therefore lands
  by a reviewed merge before its apply, and an ad hoc `factory_tf plan` never proposes destroying the live host
  (F11). From A1 on, every factory apply needs `HCLOUD_TOKEN_FACTORY`, because the hcloud resources in state must
  refresh.
- Secret rotation is a host replace (F5, refined by F5r). A non-secret variable, `runner_secret_generation`, feeds
  the keepers of `random_password.runner_dispatch_hmac_secret` and `terraform_data.runner_host_inputs` only. No
  secret value is hashed into the trigger.
  - `random_password.callback_hmac_secret` gets no `keepers`. Adding them would force a replace at Apply 0 and rotate
    the live Gate 2 callback secret, a delete/create that Guard 1 forbids in the Apply 0 set.
  - `random_id.runner_tunnel_secret` gets no `keepers` either, because the tunnel ignores `tunnel_secret`. Rotating
    the tunnel credential means replacing the tunnel (new id and CNAME), a separate committed step.
  - The callback secret keeps its existing `-replace=random_password.callback_hmac_secret` procedure, but it runs in
    the same attended host-stage apply as the committed generation bump. One plan then moves the Worker binding, the
    Doppler copy and the host together. Two sequential applies would leave a window where the old host signs with
    the old secret, and every callback in it would get 401. `runner-expected-sets.json` carries a committed
    "callback-rotation" set: replace `callback_hmac_secret`, update the `doppler_secret` and the Worker binding in
    place, and replace the host. The runbook command drops the stale `-var runner_stage=host -var
    factory_dispatch_mode=...`, because the stage comes from the committed tfvars. It runs through the
  attended host-stage wrapper: mint the read token, re-probe capacity, drain in-flight runs (F5).
- `lifecycle.ignore_changes = [user_data]` on the server is paired with `replace_triggered_by` so cloud-init edits
  still replace the host; tunnel `ignore_changes = [tunnel_secret, config_src]` (v5 attribute names).
- State holds: the HMAC `random_password` values and their `doppler_secret` copies, the tunnel secret and token, the
  Access client secret, the LUKS key. It holds only a hash of `user_data`, so the read token is not in state. The R2
  backend's access control protects the rest.
- `-target` is never used; staging is `count` on `runner_stage`/`runner_enabled` only.

### Vendor-tier reality check

- Hetzner: `cx23` may be unorderable at apply time (bastion fell back to `cpx12`); `runner_server_type` allows
  `cpx12`, and runbook §2.2 item 2 re-probes `server_types.available`. The server count limit is account-wide.
- Better Stack: one more source (no per-source charge) and an 18th heartbeat (inside the current 20-pack); `vector.toml`
  has only the journald source (no host metrics, no network collector).
- Doppler: a 13th project on the free plan; the TF Doppler token's project-create scope is checked by the wrapper.
- Cloudflare: tunnel, Access app and service token on the existing account; no tier gate.

## Encryption Posture

```yaml
at_rest:
  - store: hcloud_volume.factory_runner_state
    mechanism: luks
    symmetric_key_bits: 256  # LUKS2 aes-xts-plain64 --key-size 512 (two 256-bit AES keys)
    pqc_status: symmetric-256-grover-safe
    evidence: apps/factory-runner/host/luks-open.sh (luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 512); device binding hcloud_volume_attachment.factory_runner_state
    defends_against: a seized or decommissioned Hetzner volume, a raw volume snapshot, a detached volume after host removal
    does_not_defend: root on the live host (the volume is unlocked); a leaked runner Doppler read token plus volume access (it reads RUNNER_LUKS_KEY); the Hetzner metadata service, which serves user_data (carrying that read token) to any host process (the container and non-root host services are cut off by nftables drops, host root is not; the on-disk cloud-init copies are shredded after first fetch); a Terraform state reader (random_password.runner_luks_key is in state)
    disclosed_as: not-publicly-claimed
    live_verification: unavailable:host not provisioned until the attended A2 apply; the luks-open unit logs a factory-runner-luks event shipped to Better Stack once it runs
  - store: Terraform state copy of runner secrets (R2 soleur-terraform-state, key factory-orchestrator/terraform.tfstate)
    mechanism: provider-managed:Cloudflare R2 encryption at rest (existing ledger store row for the state bucket)
    pqc_status: unverified
    evidence: existing scripts/encryption-posture-ledger.json store row for soleur-terraform-state
    defends_against: a seized R2 disk
    does_not_defend: any holder of the R2 backend keys (reads the HMAC secrets, tunnel token, Access secret and LUKS key)
    disclosed_as: not-publicly-claimed
    live_verification: available
  - store: R2 erasure receipt erasure-receipts/<tenantIdHash>/runner.json (existing bucket cloudflare_r2_bucket.factory_artifact_store_eu)
    mechanism: provider-managed:Cloudflare R2 encryption at rest (existing ledger row for the factory artifact store)
    pqc_status: unverified
    evidence: existing scripts/encryption-posture-ledger.json store row for soleur-factory-artifacts-staging-eu
    defends_against: a seized R2 disk
    does_not_defend: a Worker or R2 credential holder; the receipt holds only the tenant hash and timestamps
    disclosed_as: not-publicly-claimed
    live_verification: available
in_transit:
  - connection: factory-orchestrator Worker -> factory-runner-staging.soleur.ai (Access edge -> dedicated tunnel -> cloudflared)
    enforced_at: apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts (assertRunnerEndpointAllowed https-only); apps/factory-orchestrator/infra/runner-tunnel.tf (origin_request.access)
    tls: TLS 1.3 at the Cloudflare edge; tunnel QUIC with post-quantum key agreement (TUNNEL_POST_QUANTUM=true)
    min_tls_version: "1.3"
    cert_verification: on
    pqc_kex: hybrid-mlkem
    pqc_evidence: cloudflared TUNNEL_POST_QUANTUM=true set in apps/factory-runner/host/factory-runner-cloudflared.service; measured from the cloudflared connection log line after A3
    does_not_defend: a compromised Cloudflare edge or a stolen Access service token plus the dispatch HMAC secret
    disclosed_as: not-publicly-claimed
  - connection: cloudflared -> runner 127.0.0.1:8787 (loopback, same host)
    enforced_at: apps/factory-runner/src/server.ts (listen host 127.0.0.1); apps/factory-orchestrator/infra/runner-tunnel.tf (ingress service http://127.0.0.1:8787)
    tls: none (loopback inside one host; same shape as the existing web tunnel loopback ingress rows)
    min_tls_version: "none"
    cert_verification: off
    pqc_kex: n/a-plaintext-exception
    does_not_defend: root on the runner host
    disclosed_as: not-publicly-claimed
  - connection: factory-runner -> Worker /v1/callbacks/stage (WORKER_ORIGIN, *.soleur.workers.dev)
    enforced_at: apps/factory-runner/src/callbacks.ts (postCallback Agent minVersion TLSv1.3); apps/factory-runner/src/config.ts (https-only WORKER_ORIGIN)
    tls: TLS 1.3, Node 24 OpenSSL default groups
    min_tls_version: "1.3"
    cert_verification: on
    pqc_kex: classical-exception
    pqc_exception:
      justification: the negotiated group is unmeasured until the first live callback after A3; Node 24 OpenSSL may already offer X25519MLKEM768
      tracking_issue: "#14327"
      reevaluate_when: the runner logs its first callback_tls_negotiated event in staging
      expires_on: 2027-03-06
    does_not_defend: a stolen CALLBACK_HMAC_SECRET (forges callbacks)
    disclosed_as: not-publicly-claimed
  - connection: factory-runner host -> api.doppler.com, in.logs.betterstack.com / uptime.betterstack.com, github.com (pinned-commit clone)
    enforced_at: apps/factory-runner/host/secrets-fetch.sh (curl --tlsv1.3 --proto =https); apps/factory-runner/host/vector.toml (tls.verify_certificate = true); apps/factory-orchestrator/infra/runner-cloud-init.yml (git clone https, rev-parse pin check)
    tls: TLS 1.3 for Doppler and Better Stack; TLS 1.2+ for github.com
    min_tls_version: "1.2"
    cert_verification: on
    pqc_kex: classical-exception
    pqc_exception:
      justification: vendor endpoints' hybrid-KEX support is unmeasured from this host; the clone integrity rests on the pinned commit id, not the transport
      tracking_issue: "#14327"
      reevaluate_when: a post-A3 probe records the negotiated groups for each endpoint
      expires_on: 2027-03-06
    does_not_defend: a compromised vendor endpoint; a stolen read token
    disclosed_as: not-publicly-claimed
exception:
  justification: loopback plaintext between cloudflared and the runner on one host carries already-authenticated, HMAC-signed requests and never leaves the host
  tracking_issue: "#14327"
  reevaluate_when: the real engine production-authorization gate (tenant data on the host)
  expires_on: 2027-03-06
```

The 2 GiB workspace tmpfs is RAM on a host with no swap and is not a persistent store; it is recorded in the ledger
`non_iac_stores` notes only if the lint requires it. The work phase adds one ledger `stores` row (the volume) and the
four `connections` rows above, and runs `python3 scripts/lint-encryption-posture.py`.

## Observability

```yaml
liveness_signal:
  what: Better Stack heartbeat soleur-factory-runner-stg, pinged by factory-runner-heartbeat.timer only when the local runner /health returns ok (state store mounted, secrets loaded, server listening)
  cadence: every 5 minutes, 10 minute grace
  alert_target: Better Stack default escalation (owner email) on missed heartbeat
  configured_in: apps/factory-runner/host/factory-runner-heartbeat.timer; apps/factory-runner/host/heartbeat.sh; apps/factory-orchestrator/infra/scripts/create-betterstack-source.sh (heartbeat created paused); armed after A3 verification by `apps/web-platform/infra/arm-heartbeats.sh --arm-one <runner heartbeat id>` (runbook §3.3); `plugins/soleur/lib/heartbeat-manifest.ts` row with feeder `{kind: "timer", evidence: {file: "apps/factory-runner/host/bootstrap.sh", pattern: "systemctl enable --now factory-runner-heartbeat.timer"}}` (ADR-117)

error_reporting:
  destination: Better Stack source soleur-factory-runner-stg (runner error-level JSON lines and cloudflared via Vector); Worker side keeps the existing Sentry-compatible telemetry sink (telemetry.ts)
  fail_loud: every runner endpoint answers 503 state_store_unavailable and /health fails when the LUKS mount or SQLite open fails, which stops the heartbeat; the Worker emits runner_purge_unacknowledged and dispatch_response_signature_invalid through telemetry.ts

failure_modes:
  - mode: LUKS unlock or mount fails at boot
    detection: factory-runner-luks event at error level in Better Stack; runner /health fails so the heartbeat stops
    alert_route: Better Stack missed-heartbeat alert to the owner
  - mode: A3 secrets never appear (secret-fetch unit keeps polling)
    detection: factory-runner-secrets waiting marker every 60 s in Better Stack; heartbeat never starts
    alert_route: Better Stack missed-heartbeat alert (heartbeat unpaused only after A3 verification)
  - mode: callbacks abandoned
    detection: callback_abandoned event with opKey and reason in Better Stack; outcome still readable via reconcile found_completed
    alert_route: Better Stack log alert on callback_abandoned created by create-betterstack-source.sh
  - mode: runner purge never acknowledged within 23 h 30 min
    detection: runner_purge_unacknowledged telemetry event and the R2 receipt result=runner-unacknowledged
    alert_route: Worker telemetry sink (Sentry-compatible), alert routing owned by #14327 tooling (viii)
  - mode: forged or unsigned runner response
    detection: dispatch_response_signature_invalid / reconcile_response_signature_invalid telemetry
    alert_route: Worker telemetry sink
  - mode: cloudflared down or tunnel disconnected
    detection: Cloudflare API tunnel connections count 0 (runbook §3.3 query); cloudflared journald lines in Better Stack; Worker dispatch 502/530 telemetry
    alert_route: Better Stack heartbeat keeps beating (local health), so the Worker-side dispatch_failed telemetry is the route

logs:
  where: journald (volatile) on the host, shipped by Vector to Better Stack source soleur-factory-runner-stg; SyslogIdentifiers factory-runner, cloudflared, factory-runner-luks, factory-runner-secrets, factory-runner-boot, factory-runner-heartbeat
  retention: 7 days in journald (RuntimeMaxUse=64M, MaxRetentionSec=7day); Better Stack source retention as read back at source creation

discoverability_test:
  command: bash apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh
  expected_output: runner_heartbeat
  credentials_required: "BETTERSTACK_QUERY_HOST, BETTERSTACK_QUERY_USERNAME, BETTERSTACK_QUERY_PASSWORD (ClickHouse query connection) from soleur/prd_terraform — the runner is zero-inbound and Access-gated by design (ADR-352 D2/D14), so no unauthenticated request can reach any runner-emitted signal"
```

Affected-surface note (Phase 2.9.2): the runner container is a blind surface. Its in-surface probe is `/health`, whose
JSON discriminates `store` (`mounted|unmounted|open_failed`), `secrets` (`loaded|missing`), `fresh_store`
(`true|false`) and `admission` (`n/4`) in one response; the heartbeat script logs that body's field values (no
identifiers) on a failed beat, so one shipped event tells the mount, secret and fresh-store hypotheses apart.

## Task Design

```yaml
tasks:
  - task: RunnerPurgeWorkflow (Worker, one instance per erased tenant)
    trigger: the Art. 17 erase handler after the R2 tombstone write, whenever a runner purge config resolves (F6)
    services: reads isTenantErased (R2); writes POST /v1/purge (runner) and erasure-receipts/<hash>/runner.json (R2); emits telemetry
    next: nothing
    human_reentry: Cloudflare Workflows instance terminate/inspect by id purge-<tenantIdHash>; the receipt records the final result
    dedupe: instance id purge-<tenantIdHash> (create refuses a duplicate id; already-exists counts as scheduled); the runner purge is idempotent
    source_dedupe: not a ticket source
  - task: runner sweeper (in-process setInterval, 15 minutes, plus startup)
    trigger: runner process start and a 15-minute interval
    services: reads and deletes ops/nonces/erased_tenants rows (SQLite) and workspaces (tmpfs)
    next: nothing
    human_reentry: stopping factory-runner.service stops it; the next start resumes it; bounds are constants in runner-wire.ts
    dedupe: single process, a re-entrancy flag skips a tick while one is running; deletes are predicate-based and idempotent
    source_dedupe: not a ticket source
  - task: runner callback deliverer (in-process retry loop per pending row)
    trigger: a stage reaching a terminal state, a duplicate_in_flight re-send, or startup resume of callback_state=pending
    services: reads ops rows; POSTs /v1/callbacks/stage to the Worker; updates callback_state
    next: the Worker workflow resumes on the callback
    human_reentry: reconcile found_completed exposes the stored outcome; abandoned rows are logged with opKey
    dedupe: one in-memory delivery per (opKey, executionEpoch, stageAttempt); the Worker dedup key includes stageAttempt
    source_dedupe: not a ticket source
  - task: factory-runner-secrets-base.service (host oneshot poll, phase 1)
    trigger: boot, until the A1 secrets exist (RUNNER_LUKS_KEY, Better Stack ingest token, heartbeat URL)
    services: reads the Doppler download API for soleur-factory-runner/stg; passes the LUKS key on stdin to factory-runner-luks.service; writes Vector's ingest env file on tmpfs
    next: factory-runner-luks.service and vector.service start, so boot failures before A3 already reach Better Stack
    human_reentry: the A1 apply supplies these secrets
    dedupe: oneshot with RemainAfterExit and TimeoutStartSec=infinity; logs token_rejected and secrets_missing as distinct reasons
    source_dedupe: not a ticket source
  - task: factory-runner-secrets.service (host oneshot poll, phase 2)
    trigger: after phase 1, until the A3 secrets exist
    services: reads the Doppler download API for soleur-factory-runner/stg; writes a tmpfs env file
    next: factory-runner.service and factory-runner-cloudflared.service start (runner uses Wants=/After= on the LUKS unit, not Requires=, so the 503 state_store_unavailable path is reachable)
    human_reentry: the A3 apply supplies the secrets. After an A3-to-A2 rollback the running runner keeps the secrets it already loaded until the host reboots or is replaced
    dedupe: oneshot with RemainAfterExit and TimeoutStartSec=infinity; the env file is written atomically once; the latch is the full health predicate in Phase 4
    source_dedupe: not a ticket source
  - task: factory-runner-heartbeat.timer (host timer)
    trigger: every 5 minutes
    services: reads local /health; pings the Better Stack heartbeat URL
    next: nothing
    human_reentry: pausing the heartbeat in Better Stack via create-betterstack-source.sh --pause
    dedupe: systemd timer with a oneshot service (no overlap)
    source_dedupe: not a ticket source
```

## Guard Contract

### Guard 1 — Stage expected-set gate

**Property.** For each `runner_stage` transition, the saved plan's changed `(address, actions)` pairs equal that
stage's committed expected set, and contain zero deletes, unless the transition is a rollback or host-replace whose
expected set names them. Three shapes count as a delete: `["delete","create"]`, `["create","delete"]`, and `forget`
(a `removed` block). Data-source rows (`mode == "data"`, `["read"]`) are compared like any other row; the
tunnel-token data source appears as a deferred read in A2 and A3. The Apply 0 set includes
`terraform_data.runner_guard[0]` and `cloudflare_workflow.runner_purge`. A committed "host-replace" set covers a
change to the base digest or the commit SHA.

**Assembly.** One chokepoint: `apps/factory-orchestrator/infra/scripts/runner-plan-shape.sh <plan.json> <stage>`,
which follows the `scripts/git-data-rung2-plan-shape.sh` pattern. `runner-apply.sh` calls it with `terraform show
-json <planfile>`. It compares `resource_changes[]` with `apps/factory-orchestrator/infra/runner-expected-sets.json`.
The mutation matrix runs against the shape script directly, with no credential stubs; the offline twin is
`tests/runner-stages.tftest.hcl` (mock providers, one `run` per stage asserting resource counts) and the
`main.test.sh` closed-set scanner (resource types, variables, outputs, Doppler secret names). The tftest reads the
same committed expected-set table through `jsondecode(file(...))`, so there is one copy of each stage set.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move `hcloud_firewall.factory_runner` from the `host` gate to the `access` gate | RED (A1 set differs) |
| 2 | Make the comparison read an empty `resource_changes` (dispatch vacuity: zero addresses compared) | RED (wrapper refuses a plan with zero compared addresses for a non-`none` stage) |
| 3 | Add a second unexpected resource after a compliant first in the A2 set | RED |
| 4 | Gate `hcloud_volume.factory_runner_state` on `runner_stage` instead of `runner_enabled` | RED (rollback plan to `none` contains a delete) |
| 5 | Harness: replace the plan fixture with one produced by real `terraform show -json` of a mocked plan that renames one address | RED |
| 6 | Must-PASS: an A2 plan whose actions list includes `["create"]` for the volume attachment and `["no-op"]` rows | PASS |
| 7 | Same addresses as the expected set, but one row's actions changed from `["create"]` to `["delete","create"]` | RED (pairs differ; counted as a delete) |
| 8 | A `removed` block yields a `forget` action on an expected address | RED |

**Anchor.** The expected-set table is committed and reviewed in the PR; the plan JSON is produced at run time from the
real root, so one diff cannot edit both the table and the plan.

### Guard 2 — D12 log field allowlist

**Property.** No runner log line carries a key outside `level`, `event`, `reason`, `opKey`, `runId`, `tenantIdHash`,
`route`, and no value is a raw tenant ID, body, header or credential.

**Assembly.** Every log call flows through `apps/factory-runner/src/log.ts` `log()`; `log-allowlist.test.ts` drives
every route, the sweeper, startup recovery and callback delivery with a capturing sink and a synthetic raw tenant ID
and secret, and also scans `src/` for any `console.` or `process.stdout.write` outside `log.ts`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Log `tenantId` (raw) in `dispatch.ts` | RED |
| 2 | Replace the capturing sink with one that records nothing (vacuity: zero lines captured) | RED (test requires >= 1 line per driven path) |
| 3 | Add a second offending key after a compliant first line in `callbacks.ts` | RED |
| 4 | Add `console.log` in `sweeper.ts` bypassing `log.ts` | RED |
| 5 | Harness: drop the synthetic secret from the inputs | RED (the test asserts the secret was present in inputs) |
| 6 | Must-PASS: a line with only `event` and `route` | PASS |

**Anchor.** The allowlist constant lives in `contract/runner-wire.ts`, reviewed with the ADR's D12 text.

### Guard 3 — No runner read token in Terraform (D2)

**Property.** No `.tf` file in `apps/factory-orchestrator/infra/` declares a `doppler_service_token` resource or a
`doppler_secret(s)` data source, and the runner read token reaches the server only through `user_data`.

**Assembly.** The authority is Terraform's own parse, not a hand-written lexer. `main.test.sh` runs
`terraform init -backend=false` and then `terraform graph` over the root. Both run with no provider credentials
(`init` fetches the locked providers). The test asserts that no node address has type `doppler_service_token` or `data.doppler_secret` /
`data.doppler_secrets`. A regex HCL reader is not used here: `graph` and the tftest plan need no credentials, so
the oracle is cheaper than a lexer and cannot be beaten by a spelling the lexer misses. `runner-stages.tftest.hcl` asserts that
`hcloud_server.factory_runner` has `ignore_changes` containing `user_data`. After A2, the runbook reads
`terraform state show hcloud_server.factory_runner` and asserts the `user_data` attribute is a 40-hex digest, not the
rendered document. The hash-in-state behaviour is a provider property, measured once on the real state.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `resource "doppler_service_token" "x"` to `runner-doppler.tf` | RED |
| 2 | The graph emits zero `resource` nodes (vacuity) | RED |
| 3 | Add a `data "doppler_secrets"` block in a second file after a compliant first | RED |
| 4 | Spell it in `.tf.json` | RED |
| 5 | Declare it inside a `/* */` block that spans a heredoc opener, a layout that defeats line scanners | RED, because the graph sees the resource; the line scanner may miss it, which is why it is not the authority |
| 6 | Must-PASS: a comment line mentioning `doppler_service_token` | PASS |

**Anchor.** Terraform's own `graph` output decides; the test reads no hand-listed file set.

### Guard 4 — LUKS format rule (T9)

**Property.** `luks-open.sh` runs `luksFormat` only when `cryptsetup isLuks` returns 1 and `blkid` returns 2, and
exits non-zero for every other combination, a size-0 device or a failed attach wait.

**Assembly.** `apps/factory-runner/host/host.test.sh` runs `luks-open.sh` against stub `cryptsetup`, `blkid`,
`blockdev`, `mkfs.ext4` and `mount` on `PATH`, recording invocations.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop the `blkid` check (format on `isLuks` 1 alone) with `blkid` returning 0 TYPE=ext4 | RED |
| 2 | Stubs that record nothing (vacuity: zero recorded calls) | RED (each case asserts its call log) |
| 3 | A second device read error after a compliant first probe (`blkid` returns 4) | RED |
| 4 | Order: move the sentinel write before `mkfs.ext4` | RED (case observes the sentinel absent when mkfs fails) |
| 5 | Must-PASS: `isLuks` 0 (already LUKS) opens without formatting | PASS |

**Anchor.** The rule is quoted in the amended ADR-352 Volume lifecycle; the test cites it by anchor.

### Guard 5 — Golden-vector conformance on both sides

**Property.** The Worker and the runner each produce and verify every vector in
`contract/fixtures/canonical-hmac-golden-vectors.json`, for every direction in `HMAC_DIRECTIONS`.

**Assembly.** Two suites read the one fixture: `worker/test/canonical-hmac-golden.test.ts` and
`apps/factory-runner/test/golden-vectors.test.ts`; both assert the fixture's direction set equals `HMAC_DIRECTIONS`
and that `credentialGrade` vectors exist for each direction.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change one `expectedHex` in the fixture | RED in both suites |
| 2 | Empty `vectors[]` (vacuity) | RED (count floor equals the committed count) |
| 3 | Add a sixth direction to `HMAC_DIRECTIONS` without a vector | RED |
| 4 | Runner suite imports a local copy instead of the contract module | RED (test asserts the import specifier resolves into `apps/factory-orchestrator/contract/`) |
| 5 | Must-PASS: a new vector with a different nonce | PASS |

**Anchor.** The vector count floor is committed in both tests and the fixture is reviewed in the same diff; adding a
vector requires both.

## Architecture Decision (ADR/C4)

### ADR

- Amend `ADR-352` (no new ordinal): status `proposed` to `accepted` (effective on merge, banner updated), "On `main`
  today:" rewritten to the built state, and in-cell amendments with dated superseded markers for D2 + Credential row 2
  (T1), D3 + D14 + delete Credential row 7 (T2), D5 response shape + sink signing + reconcile hash (T5, T8), D5
  callbacks + D7 + D13 + Dispatch-mapping row (T6), D10 (T7), Volume lifecycle (T9), D2 Worker Doppler row (T10), D14
  unstaged gating + Better Stack script + A3 secret wait + container hardening (T12, T15, T17), `dispatchMode` row
  owner (T13), Legal row and Legal posture (CLO: no `docs/legal/*` edit, deferral issue).
- Amend `ADR-344` §2.3.1: "Worker-side contract v0 (proposed)" becomes a pointer to ADR-352 as the ratified contract;
  no other text changes.

### C4 views

All three files were read (`model.c4` ADR-344 block and edges, `views.c4` containers view line including
`factoryRunner` and `gcrMirror`, `spec.c4` element kinds). Elements and edges checked:

- External human actor: none new (the owner who authorizes applies is outside the runtime model, as for every other
  attended apply).
- External systems: `doppler`, `betterstack`, `cloudflare`, `github`, `gcrMirror` are already modeled. New edges:
  `factoryRunner -> github` (rewritten: host bootstrap clones the public repo at a pinned commit; the synthetic engine
  makes no GitHub call), `factoryRunner -> gcrMirror` (pulls the digest-pinned `node:24-trixie-slim` base),
  `factoryRunner -> cloudflare` (cloudflared outbound to its own tunnel; Access validates at the edge and at the
  origin).
- Containers/data stores: `factoryRunner` relabelled from "PLANNED - not built" to built-not-provisioned with the
  real technology string; new database `factoryRunnerStateStore` (SQLite on a LUKS `hcloud_volume`, hash-only
  tenant identifiers, 30-day `ops` retention) with edge `factoryRunner -> factoryRunnerStateStore`; added to the
  `views.c4` containers include line.
- Access relationships: `factoryOrchestrator -> factoryRunner` text updated (signed responses, hash-only reconcile
  and purge); `factoryRunner -> doppler` and `-> betterstack` drop "PLANNED" and name the dedicated project and
  source; the sink edge notes the signed 202.
- Validation: `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts` and
  `bash plugins/soleur/test/c4-count-parity.test.sh` green; `model.likec4.json` regenerated.

### Sequencing

ADR-352 is set `accepted` in this PR because its own banner ties acceptance to this merge; the system it describes is
built but not provisioned until the held applies, which the amended banner states.

## Deferrals (tracking issues filed in the work phase)

- Privacy Policy §5.14, §5.7 and `docs/legal/sub-processors.md` runner disclosure inside the PA-42 lockstep publication
  at production authorization (CLO). Milestone per `knowledge-base/product/roadmap.md`; blocked by #14053.
- Remaining `Better Stack s.r.o.` leftovers in `article-30-register.md` outside PA-42 (CLO).
- Application-level Access JWT validation, filed only if probe (a) fails after A3 (T11) — conditional, recorded in
  the runbook rather than filed now.
- The two operator holds (new `action-required` issue, see `## Operator Holds`).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "[brief] implement the ADR-352 factory-runner Obligation matrix" | Phases 1-5; Acceptance Criteria FR-1..FR-25 (FR-1..FR-23 one per matrix row; FR-24 and FR-25 plan-added) | mapped |
| 2 | "[brief] build apps/factory-runner/" | Phase 3; Files to Create `apps/factory-runner/**` | mapped |
| 3 | "[brief] the Terraform stages A1/A2/A3 plus the unstaged resources and the decommission step" | Phase 4; `## Infrastructure (IaC)`; runbook §7.3; `runner-decommission-offtf.sh` | mapped |
| 4 | "[brief] the Worker-side obligations in apps/factory-orchestrator" | Phase 1-2; Files to Edit `apps/factory-orchestrator/worker/**` | mapped |
| 5 | "[brief] Operator holds that stand and must not be discharged" | `## Operator Holds` (both, verbatim) | mapped |
| 6 | "[brief] Out of scope for this run: the downstream cutover issue that waits on this build, the counsel-blocked legal item, and the tenant-integration red caused by stale dev rows" | Non-goals in Acceptance Criteria NFR-6; no #14327, #14053 or tenant-integration work | descoped — justification: excluded by the brief |
| 7 | "[issue #14326] Runner service implementing the wire contract ... `/v1/dispatch` ... `/v1/reconcile` ... and signed `runner-to-worker` callbacks" | Phase 3 | mapped |
| 8 | "[issue #14326] The HMAC builder/verifier becomes one shared module tested against the golden vectors" | Phase 1; Guard 5 | mapped |
| 9 | "[issue #14326] Encryption-posture ledger rows for the new connections; Access service-token expiry notification coverage" | `## Encryption Posture`; Phase 5 ledger; Cut List (existing account-wide policy) + rotation runbook | mapped |
| 10 | "[issue #14326] Observable dispatch mode (for example a `dispatchMode` field on the Worker `/health` payload)" | Phase 2 `/health` | mapped |
| 11 | "[issue #14326] Legal follow-through ... amend the Hetzner posture row; amend the Article 30 PA-42 recipient entry, worded as conditional on this epic's merge" | Phase 5 legal edits (CLO scope) | mapped |
| 12 | "[issue #14326] Doppler `dev_factory_staging` mirrors" | `runner-access.tf` Worker-side copies; T10 wording | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `contract/canonical-hmac.ts`, fixture move and vectors | asks 1, 8 | asked |
| `contract/runner-wire.ts` | — | inferred — justification: both sides must share one copy of codes, reasons, header names and bounds or the wire contract drifts (Guard 5 / P2) |
| Worker `src/*` edits, `runner-purge-workflow.ts`, worker tests | asks 1, 4 | asked |
| `dispatch-sink.ts` signs its 202 | — | inferred — justification: CTO T5, Worker enforcement in both modes would otherwise break the Gate 2 path |
| `live-staging-smoke.ts --target runner`, `live-runner-dr-drill.ts` | ask 1 (runbook tooling (ii)-(iv) owned by #14326 per the matrix) | asked |
| `apps/factory-runner/**` (src, test, host) | asks 2, 7 | asked |
| Terraform `runner-*.tf`, `runner-cloud-init.yml`, `main.tf`, `worker.tf`, tftest, null-token fixture | ask 3 | asked |
| `runner-apply.sh`, `mint-runner-read-token.sh`, `create-betterstack-source.sh` | ask 3 (D2 minting path, D14) | asked |
| `runner-access-jwt-probe.sh` | ask 1 (D14 Access verification item (a)) | asked |
| `runner-observability-probe.sh`, heartbeat timer | — | inferred — justification: `hr-observability-as-plan-quality-gate` requires a liveness signal and a local discoverability command |
| `runner-decommission-offtf.sh`, runbook §7.3 | ask 3 | asked |
| `main.test.sh` extensions, `runner-scripts.test.sh`, `host.test.sh` | — | inferred — justification: the closed-set guard fails the existing CI check without them; Guard Contract enforcement |
| `scripts/test-all.sh`, `test-affected-paths.sh` | — | inferred — justification: a new suite not registered in CI never runs (runbook §2.2 item 3 needs the runner golden-vector job green) |
| `encryption-posture-ledger.json` | ask 9 | asked |
| ADR-352 / ADR-344 amendments, C4 | ask 1 (D16: ADR moves to accepted with the build PR) | asked |
| Runbook §3 and rotation / log-query runbooks | ask 3, 9 | asked |
| `expenses.md` rows | — | inferred — justification: COO ruling, the ledger's `approved-not-billing` convention prevents a phantom row at apply |
| `article-30-register.md`, `compliance-posture.md` | ask 11 | asked |
| `access.tf`, `variables.tf`, `outputs.tf` wording | ask 12 (matrix D2 Worker Doppler wording row) | asked |

### Split Assessment

- Subsystems touched: 6 — `apps/factory-runner`, `apps/factory-orchestrator`, `scripts`, `tests`, `knowledge-base`,
  and none under `docs/`
- Planned files: ~120 | Estimated changed lines: ~7,500
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — proposed boundary PR-A (shared contract + Worker obligations + sink signing) / PR-B (runner,
  host, Terraform, records). Overridden: single PR with five ordered commits, per the brief's single-run direction,
  ADR-352's singular "the #14326 build PR", and CTO T16 (a split opens a window where the Worker enforces signed
  responses no runner produces). Recorded in `decision-challenges.md` as `operator (scope)`.

## Acceptance Criteria

<!-- founder-stated check: see plan-founder-check.md -->

### Pre-merge (PR)

#### Functional Requirements (one per Obligation matrix row)

- [ ] FR-1 (D1 runner): `apps/factory-runner/src/engine/stage-engine.ts` defines `StageEngine`; `engine/synthetic.ts`
  produces a commit whose id equals `git hash-object`/`git cat-file` of the same objects and is identical across two
  runs for one `opKey` (`git-objects.test.ts`); no `node:child_process` import anywhere under `src/`.
- [ ] FR-2 (D3 runner): runner runs under Node 24 (`node-runtime.test.sh` starts `src/main.ts` under `node --version`
  `v24.*` against a temp state dir with the sentinel and gets `/health` ok) and under `bun test`; host runs the base
  digest from `runner_base_image_digest`, whose default equals the digest in `apps/web-platform/Dockerfile`
  (parity assertion in `main.test.sh`).
- [ ] FR-3 (D4 Worker): no HMAC builder or verifier remains in `worker/src/workflow.ts`; every importer resolves the
  contract module; `credentialGrade: true` vectors (>= 32-byte material) exist for all five directions, plus the
  signed purge request and purge `200` vectors.
- [ ] FR-4 (D4 runner): `apps/factory-runner/test/golden-vectors.test.ts` passes every vector, importing the contract
  module (Guard 5).
- [ ] FR-5 (D5 runner): every status the wire tables mark signed carries a valid `runner-to-worker-response`
  signature over `{status, opKey, ...}`; unsigned statuses carry none (`dispatch.test.ts`, `reconcile.test.ts`,
  `purge.test.ts` table-driven over the three wire tables).
- [ ] FR-6 (D5 Worker): a missing or invalid signature on a signed dispatch status commits `failed` /
  `dispatch_response_signature_invalid`; on reconcile returns `probe_error`; an unsigned purge `200` is not an
  acknowledgement (`runner-response-signing.test.ts`); the sink's 202 is signed and verified in `staging_sink` mode.
- [ ] FR-7 (D6 runner): a nonce is inserted in the same transaction as the `ops` row before the 202 bytes are
  written. A fault injected between the `ops` insert and the nonce insert rolls back both, and an ordered event log
  shows `COMMIT` before the first response byte. A request timestamped
  before `created_at + 300 s` gets `503 nonce_store_fresh`; purge is exempt (`nonce-fresh.test.ts`).
- [ ] FR-8 (D6 Worker): a 503 sequence lasting 300 s ends in `accepted` on the first non-503 (fake clock, step-wrapped
  sleeps); a 503 past 360 s commits `dispatch_retryable_upstream` (`dispatch-runner-mapping.test.ts`).
- [ ] FR-9 (D7 runner): refusals write nothing (row and nonce counts unchanged for every refusal code); completed
  duplicate re-sends the stored callback; `attempt_in_flight` writes no row; reconcile returns the highest attempt;
  restart converts `running` rows to `runner_restart_aborted` with callbacks; `pending` callbacks resume;
  `callback_abandoned` logged (`dispatch.test.ts`, `startup-recovery.test.ts`, `callbacks.test.ts`). The kill,
  abort and restart cases use `test/helpers.ts` `BlockingStageEngine`, which resolves on demand and honours its
  `AbortSignal`. The request invariants hold, each with a test: one `opKey` per `(runId, stage)`, the 120 s
  `timeoutMs` floor, recovery before `listen()`, and the conditional completion `UPDATE`. A table-driven case covers
  callback answers outside the D5 table.
- [ ] FR-10 (D7 Worker): reconcile binds `opKey` and `runId` exactly; a lower `(executionEpoch, stageAttempt)` gives
  `earlier_attempt_active` (retried, never committed), a higher one `stale_epoch_rejected`, and `not_found` echoes the
  request (one test per branch in `runner-tunnel-bridge.test.ts`); a `waitForEvent` timeout reconciles once before
  committing `timed_out`; a reconcile 503 is retried in the step loop; an edge 502 reconciles and 530 is terminal;
  in `hetzner_tunnel` mode the callback carries `tenantIdHash` only and a raw `tenantId` is refused 400; callback dedup key includes `stageAttempt`; in `hetzner_tunnel` mode a callback without
  `stageAttempt` or with a lower `(executionEpoch, stageAttempt)` gets 409 and is not applied; `attempt_in_flight` is
  retried and recorded `dispatch_attempt_in_flight` on exhaustion; `runner_restart_aborted` maps to
  `stage_failed_runner_restart_aborted`; `reason=timeout` maps to `timed_out` (`callback-attempt-reason.test.ts`);
  an `outcome` outside `{succeeded, failed}` is refused 400; an unsigned 400 or 401 never yields
  `response_signature_invalid`.
- [ ] FR-11 (D8 runner): no database is created when the sentinel is absent; every endpoint answers 503
  `state_store_unavailable` and `/health` fails (`state-mount.test.ts`); docker run args mount the workspace tmpfs with
  `noexec,nosuid,nodev,size=2g` (`host.test.sh` asserts the unit's `ExecStart`); Guard 4's LUKS rule holds;
  cloud-init disables swap; `host.test.sh` asserts the unit dependency graph (`Wants=`/`After=`) and both
  `TimeoutStartSec=infinity` settings.
- [ ] FR-12 (D10 runner): purge is idempotent (`expires_ms = max(existing, now + 30 d)`), aborts running stages,
  deletes workspaces and `ops` rows in one transaction, returns signed 200 for a tenant with no ops; reconcile answers
  410 only with an `erased_tenants` row, checked before `ops` (`purge.test.ts`, `reconcile.test.ts`). A
  `BlockingStageEngine` stage purged mid-run leaves zero rows, zero workspace directories and zero callbacks for that
  hash.
- [ ] FR-13 (D10 Worker): reconcile 410 maps to cancel only when `isTenantErased` confirms, else `probe_error`;
  `isTenantErased` is read inside every dispatch attempt step; the erase handler creates `RunnerPurgeWorkflow` after
  the R2 tombstone whenever a purge config resolves, regardless of mode; already-exists with an errored, terminated
  or unacknowledged instance creates `-r<n>` up to 5; a fake-clock test drives a durable retry to unacknowledged at
  23 h 30 min and to acknowledged on the first signed 200; the receipt records `runner-acknowledged` or
  `runner-unacknowledged` and never "verified"; reconcile body carries `tenantIdHash`, not `tenantId`
  (`runner-purge-workflow.test.ts`, `runner-tunnel-bridge.test.ts`).
- [ ] FR-14 (D11 runner): `timeoutMs` above 82,800,000 gets signed 400 `stage_timeout_exceeds_runner_cap`; a stage is
  killed at `timeoutMs - 60 s` with `reason: timeout`; the sweeper deletes workspaces past 23 h 30 min, `ops` rows 30 d
  after completion, nonces past 600 s and expired `erased_tenants` (`sweeper.test.ts`, fake clock).
- [ ] FR-15 (D11 Worker): in `hetzner_tunnel` mode a `timeoutMs` above 82,800,000 is refused with
  `timeout_ms_exceeds_hetzner_tunnel_cap` at ingress and in the Workflow; `staging_sink` keeps the 24 h bound.
- [ ] FR-16 (Dispatch mapping Worker): 429 honours `Retry-After`; 400 `stage_timeout_exceeds_runner_cap` and 422
  `tenant_not_admitted` commit `failed` with `dispatch_<code>`; 409 `duplicate_in_flight` waits for the callback.
  Every kind is tested through both dispatch sites via `dispatchWithRetries`. `dispatchWithRetries` draws all its
  retry codes from one shared attempt budget per call. A fake-clock test interleaves 429, `attempt_in_flight` and
  503 to exhaustion and asserts that the total steps of the whole `run()` stay under `WORKFLOW_STEP_BUDGET`, and
  that a terminal reason is committed.
- [ ] FR-17 (`dispatchMode` Worker): `/health` returns `dispatchMode` equal to the resolved bridge mode.
- [ ] FR-18 (D12 infra): journald drop-in values as D12; Vector allowlist covers the six SyslogIdentifiers with a drift
  fixture in `host.test.sh`; runner logs pass Guard 2; the boot test marker and the `runner_heartbeat` line are
  read back by `runner-observability-probe.sh`.
- [ ] FR-19 (D14 infra): `tests/runner-stages.tftest.hcl` proves each stage's resource set and zero deletes on every
  forward step; `runner-apply.sh` refuses a mismatching plan (`runner-scripts.test.sh`); two real-provider plans
  run with `TF_VAR_hcloud_token_factory` and `HCLOUD_TOKEN` unset: at `none` it plans clean, and at `access` it fails
  on the `runner_guard` precondition (F8). `mock_provider` never runs the configure step, so neither plan is a mock.
  `main.test.sh` pins the provider's `coalesce` placeholder.
- [ ] FR-20 (D14 Access): the tunnel config sets per-ingress `origin_request.access { required = true, team_name,
  aud_tag }` (scanner pin); `runner-access-jwt-probe.sh` exists with its expected outputs documented in runbook §3.3;
  `host.test.sh` pins the cloudflared version and `TimeoutStartSec=60` (D14 (c)).
- [ ] FR-21 (D2 Worker Doppler wording): "isolated" no longer describes `dev_factory_staging` in `access.tf`,
  `variables.tf`, `outputs.tf`; Guard 3 green.
- [ ] FR-22 (Posture): ledger has the volume store row and the four connection rows; `python3
  scripts/lint-encryption-posture.py` exits 0; rotation runbook names the runner token and the account-wide expiry
  policy.
- [ ] FR-23 (Legal): PA-42 brackets (scope, recipients, retention, TOMs) and the `compliance-posture.md` Notes
  sentence are worded "on the merge of PR #<this PR>"; no file under `docs/legal/` or
  `plugins/soleur/docs/pages/legal/` changes (`git diff --name-only origin/main...HEAD -- docs/legal plugins/soleur/docs/pages/legal` prints nothing).
- [ ] FR-24 (D13 runner, plan-added: the matrix has 23 rows and no D13 row): a non-`tenant-staging-*` tenant gets
  signed 422 `tenant_not_admitted` and no row.
- [ ] FR-25 (D2 and D9 runner, plan-added): outbound callbacks refuse a TLS 1.2-only server; config refuses secrets
  under 32 bytes, equal secrets and a non-HTTPS origin (`config.test.ts`); after dispatch, completion, restart
  recovery and re-send, `store.test.ts` finds no column in any table holding the synthetic raw tenant id.

#### Non-Functional Requirements

- [ ] NFR-1: `apps/factory-runner/package.json` has no `dependencies` key and no lockfile; the runner imports only
  `node:` built-ins and the contract modules.
- [ ] NFR-2: rendered `runner-cloud-init.yml` measured as `base64(gzip -9)` stays under 32,768 bytes (assertion in
  `main.test.sh`).
- [ ] NFR-3: runner `server.ts` listens on `127.0.0.1` only; container flags `--read-only --cap-drop ALL
  --security-opt no-new-privileges --user 10001:10001` (`host.test.sh`).
- [ ] NFR-4: no `-target` anywhere in the new scripts or runbook text (`grep -rn -- '-target' apps/factory-orchestrator/infra/scripts` prints nothing).
- [ ] NFR-5: NFR register assessment run (`soleur:architecture assess` against
  `knowledge-base/engineering/architecture/nfr-register.md`) and recorded in the PR body.
- [ ] NFR-6: no change under #14327's cutover scope (no `FACTORY_DISPATCH_MODE` or `FACTORY_RUNNER_*` Worker binding,
  sink not retired), no edit to #14053's counsel brief, no tenant-integration test change.

#### Quality Gates

- [ ] `bun test apps/factory-orchestrator/worker/` and `bun test apps/factory-runner/` green; pass counts >= Phase 0
  baseline plus the new tests.
- [ ] `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` green with regenerated bundles.
- [ ] `tsc -p apps/factory-orchestrator/worker/tsconfig.json` clean in CI; the runner `typecheck` script clean locally (developer aid, CTO F13).
- [ ] `bash apps/factory-orchestrator/infra/main.test.sh` green (fmt, validate, tftests, closed sets, all mutation rows
  RED as designed).
- [ ] `bash apps/factory-runner/host/host.test.sh`, `bash apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh`
  and `bash tests/scripts/test-infra-privileged-tier-census.sh` green.
- [ ] `python3 scripts/lint-guard-contract.py` and `python3 scripts/lint-encryption-posture.py` green.
- [ ] C4 tests and `plugins/soleur/test/c4-count-parity.test.sh` green.
- [ ] `soleur:gdpr-gate` run on the diff; findings recorded.
- [ ] `bash apps/factory-runner/test/node-runtime.test.sh` green under Node 24 in the pinned base image.
- [ ] `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` green with `BASELINE_DECLARED_PROBES = 123`.
- [ ] `npx markdownlint-cli2` clean on every changed `.md` file.
- [ ] The PR body's first line answers "does merging this alone change production?" with: no. Evidence: no
  push-triggered workflow's `paths:` matches `apps/factory-orchestrator/**` or `apps/factory-runner/**`.
  `infra-validation.yml` only validates, and nothing applies or deploys either app on merge. The one push-triggered
  side effect is `codex-marketplace.yml`, which matches `plugins/soleur/**` (the baseline bump) and republishes the
  plugin marketplace manifest, not infrastructure.
- [ ] CI's required `test` check green on the pushed head.

### Post-merge (operator)

Both items run under the second standing hold (`## Operator Holds`). Each step is a committed script or a runbook
§3 command. None is a dashboard step.

<!-- lint-infra-ignore start: lists the held attended-apply acceptance checks; this PR performs none of them -->
- [ ] Preflight (`runner-apply.sh --preflight`) passes before Apply 0. It covers the credential probes in
  `## Infrastructure (IaC)` and the Hetzner `server_types` availability and server-limit read.
- [ ] Apply 0, A1, A2 and A3 each print a change list equal to that stage's committed expected set, with zero
  deletes.
- [ ] After A2, `hcloud_server.factory_runner`'s `user_data` in state is a digest. Exactly one token remains on
  `soleur-factory-runner/stg` once the new host's heartbeat is `ok`.
- [ ] After A3, the runner heartbeat is armed with `arm-heartbeats.sh --arm-one`, and the post-A3 probes print
  their documented outputs: `runner-access-jwt-probe.sh`,
  `live-staging-smoke.ts --target runner --live`, `live-runner-dr-drill.ts --live` and `runner-observability-probe.sh`.
- [ ] The expense ledger rows flip from `approved-not-billing` to `active`.
<!-- lint-infra-ignore end -->

## Domain Review

**Domains relevant:** Engineering, Legal, Operations

### Engineering

**Status:** reviewed
**Assessment:** CTO agent ruled T1-T17 (see `decision-challenges.md`): wrapper-minted read token with hash-only state,
no registry, pure-JS git writer, shared contract via relative import, response shape with sink signing, closed
`reason` enum, `RunnerPurgeWorkflow`, hash-only reconcile, stricter LUKS rule, Worker Doppler wording only, cloudflared
origin Access only, Better Stack source by script, `dispatchMode` here, 23 h refusal, `runner_enabled` gating, one PR.

### Legal

**Status:** reviewed
**Assessment:** CLO agent: dischargeable with changes. No `docs/legal/*` edit (CLO Ruling L1 lockstep); PA-42 dated
brackets for scope, recipients (dedicated Better Stack source, widened EU set), retention and TOMs; Better Stack
entity fixed inside PA-42 (d) only; one Notes sentence on the Hetzner row; ADR-352 Legal row superseded; deferral
issue for §5.14/§5.7/sub-processors; no DPIA re-screen (no trigger tripped); the `tenant_not_admitted` control is
the merge precondition. Keep `hel1` the default (published §5.7 says Helsinki); keep cloudflared at info level.

### Operations

**Status:** reviewed
**Assessment:** COO agent: about $7.09/mo at apply (cx23 $5.93, volume $0.62, IPv4 $0.54), $11.41/mo on the cpx12
fallback; add `approved-not-billing` ledger rows now; re-read the account server limit before apply; Better Stack
cost is log volume only (ship with the 300 s scrape); write the decommission step and extend the service-token
rotation runbook.

Product/UX Gate: not relevant (no file under any UI-surface glob in Files to Create or Files to Edit).

### GDPR gate (plan Phase 2.7)

`soleur:gdpr-gate` ran on this plan, 2026-12-20. It is advisory, not legal review. No path matches the canonical
regulated-data regex: no migration, no `.sql`, no web-platform auth or API route. The gate still ran because the plan
touches the Art. 17 erase path and log shipping. Findings:

- `GDPR-Art-9`: none. Runner state holds no special-category column; tenant identifiers are SHA-256 hashes only.
- `GDPR-Art-5e`: satisfied. Every runner table has a stated bound: `ops` 30 d after completion, `erased_tenants`
  30 d, `nonces` 600 s, workspace 23 h 30 min, journald 7 d. FR-14 pins each bound.
- `GDPR-Art-17` (Suggestion): purge is hash-keyed and idempotent. The receipt records acknowledgement, never
  "verified" (FR-13). The 30-day `erased_tenants` hash row is a pseudonymous tombstone, and PA-42 (f) states why it
  exists.
- `GDPR-Chapter-V` (Important, already covered): runner logs go to Better Stack, Inc. (US). The existing Vendor DPA
  row covers it (AUTO DPA, DPF + SCCs, EU storage). The dedicated source adds no new sub-processor. PA-42 (d) records
  the source.
- `GDPR-Art-6` (Suggestion): no new lawful basis is needed while PA-42 is NOT LIVE and admission is synthetic-only.
  The basis is settled in the PA-42 lockstep at production authorization, which this PR does not include.

There is no Critical finding, so no escalation is needed. The work phase re-runs the gate on the diff at Phase 2
exit.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- unit: Given a fresh store created at T, when a valid dispatch timestamped T+10 s arrives, then `503
  nonce_store_fresh` and no row (FR-7).
- unit: Given a completed row for (k, 1, 1), when a dispatch for (k, 1, 1) arrives, then signed `409
  duplicate_in_flight` and the stored callback is re-queued with `callback_state = pending` (FR-9).
- unit: Given a running row for (k, 1, 1), when a dispatch for (k, 1, 2) arrives, then signed `409 attempt_in_flight`
  and the row count is unchanged (FR-9).
- unit: Given `erased_tenants` holds hash(t), when reconcile for any opKey of t arrives, then signed 410 even with no
  `ops` row (FR-12).
- integration (`worker-runner.integration.test.ts`): Given the Worker's `dispatchStageOverTunnel` pointed at an
  in-process runner on `127.0.0.1` (`allowLoopbackHttpForTest`), when a synthetic stage runs, then the Worker receives
  a signed 202, the runner posts a signed callback carrying `stageAttempt` and a deterministic `headSha`, and the
  Workflow commits `succeeded` (P1).
- integration: Given the same pair, when the runner is restarted mid-stage, then the Worker receives
  `failed`/`stage_failed_runner_restart_aborted` (P4).
- unit: Given a signed 202 whose body `status` is 200, when the Worker verifies it, then `response_signature_invalid`
  (FR-6).
- unit (Worker): Given `hetzner_tunnel`, when erase runs, then the R2 tombstone write precedes the
  `RunnerPurgeWorkflow` create (call-order assertion) (FR-13).

### Regression Tests

- unit: Given a runner callback `outcome: "failed", reason: "timeout"`, then the run is `timed_out`, never
  `succeeded` (gap: outcome strings other than `failed` were recorded as success).
- unit: Given a 409 `attempt_in_flight`, then the Workflow does not wait for a callback (gap: every non-stale 409 was
  `duplicate_in_flight`).

### Edge Cases

- unit: callback 413 marks `abandoned` and logs `callback_rejected`; 401 retries with a fresh nonce until the deadline.
- unit: `Retry-After: 99999` is clamped to 300 s.
- host: `blkid` returns 0 with `TYPE=ext4` on the volume: the LUKS unit exits non-zero and formats nothing.

### Integration Verification (for `soleur:qa`)

- No live verification is possible before the held applies. `soleur:qa` runs the offline suites above; the live
  probes (`runner-access-jwt-probe.sh`, `live-staging-smoke.ts --target runner --live`, `live-runner-dr-drill.ts --live`,
  `runner-observability-probe.sh`) are documented in runbook §3.3 for after A3.

## Dependencies & Risks

- **Bun `Bun.build` root**: importing `../contract` from `worker/src` may change module comments in `dist/`;
  `build-worker.ts --check` decides; widening `root` is the fallback (T4).
- **hcloud provider with a null token**: measured to fail at configure on 1.63.0; resolved by the `coalesce` placeholder (CTO F8). The real-provider `none`/`access` plans guard it.
- **Privileged-tier census**: a new `doppler_project` in this root may need a census row; run the census early.
- **Bundle refresh at Apply 0**: the first attended apply after merge updates the staging Worker; runbook §3 names it.
- **`cx23` stock**: fallback type allowed; probe before A2.
- **Workflows retry semantics**: every retry must be a step; a plain loop in `run()` replays from the top on resume.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will
  fail `deepen-plan` Phase 4.6. This one declares `none` with the preflight scope-out bullet.
- The Operator Holds lines pair an actor with an apply verb by necessity; they sit inside a `lint-infra-ignore`
  region. Do not paste them elsewhere in the plan or the runbook without the same region.
- ADR-352 amendments must be in-cell with dated superseded markers; do not rewrite the original decision text.
- `RUNNER_DOPPLER_PROJECT` in runbook §3.0 is "provisional"; this PR fixes it to `soleur-factory-runner` in both the
  runbook and `runner-variables.tf` in the same commit.
- The golden fixture moves directories: `canonical-hmac-golden.test.ts` reads it by path and `runner-tunnel-bridge.test.ts`
  scans source text; update both or the suite fails loudly.

## References

- ADR-352, ADR-344 §2.3.1, ADR-331, ADR-198 addendum, ADR-140 (encryption posture), ADR-176 (plan checkpoints).
- Runbook `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`.
- Gate 3 report `knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`.
- Cloudflare origin parameters:
  <https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/configure-tunnels/origin-parameters/>
- Issues: #14326 (this build), #14327 (cutover), #14053 (L1a counsel), #14038 (epic), #13341 (Better Stack token
  sensitivity). PRs: #14360 (ADR-352), #14323 (Gate 3 report), #14442 (this draft PR).
