---
title: "ADR-352 — Factory runner: execution engine and runner-side wire contract (Gate 3 runner design)"
status: accepted
date: 2026-12-18
plan: knowledge-base/project/plans/archive/20261218-160504-2026-12-18-docs-factory-runner-adr-execution-engine-plan.md
spec: knowledge-base/project/specs/archive/20261218-160504-feat-factory-runner-adr-14326/spec.md
brainstorm: knowledge-base/project/brainstorms/archive/20261218-160504-2026-12-18-factory-runner-execution-engine-brainstorm.md
issue: 14326
related: [ADR-344, ADR-349, ADR-331, ADR-235]
---

# ADR-352 — Factory runner: execution engine and runner-side wire contract

> [Superseded 2026-12-20 — the status is `accepted` (frontmatter), built and not provisioned; see the 2026-12-20
> line below and the Addendum Status. The 2026-12-18 text is kept as the design-time record.]
>
> **Status: `proposed` (2026-12-18). Design only.** Nothing in this ADR is built. Every runner, Worker and
> infrastructure item below is PLANNED for the build PR under #14326, and this ADR moves to `accepted` only when that
> build PR merges. The only present-tense description of the system is the "On `main` today:" list in Context.
>
> **2026-12-20 (#14326):** status `accepted`, built and not provisioned. See
> [Addendum — 2026-12-20 (#14326): Status](#status-2026-12-20), which reads every "will" and "PLANNED" below.

## Context

ADR-344 qualifies the Factory Orchestrator in three gates. Gate 3 is NOT PASSED (PARTIAL)
(`knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`), and PA-42 is NOT LIVE for
customer personal data. The missing piece is the dedicated Hetzner stage runner that the Worker is to reach in
`FACTORY_DISPATCH_MODE=hetzner_tunnel`. ADR-344 `#### 2.3.1 Gate 3 runner topology and runner wire contract` holds
the Worker-side contract v0 (proposed) and lists the runner items it leaves open: response signing, reconcile reply
binding, `opKey` dedupe, replay across restarts, purge ordering and log shipping. The cutover from the Gate 2
staging sink to the runner is #14327, which stays blocked until the runner exists. The operator chose "design now,
build later" on 2026-12-18 (D15), so this ADR records the runner design and the build is a later PR.

On `main` today:

- The Worker-side contract v0 (proposed) is ADR-344 §2.3.1 in
  `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`.
- The dispatch envelope carries IDs and counters only: `interface MinimalOrchestratorEnvelope` and
  `ALLOWED_ENVELOPE_KEYS` in `apps/factory-orchestrator/worker/src/contracts.ts`.
- The canonical HMAC builder and verifier (`buildCanonicalHmacInput`, `verifyCanonicalHmacHeader`) and the four
  `HMAC_DIRECTIONS` live in `apps/factory-orchestrator/worker/src/workflow.ts`. The golden-vector fixture
  `apps/factory-orchestrator/worker/test/fixtures/canonical-hmac-golden-vectors.json` holds 8 vectors covering those
  4 directions; every `hmacMaterial` is 20 ASCII bytes, so the fixture tests the primitive, not credential-grade keys.
- `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts` refuses runner credentials shorter than
  `MIN_RUNNER_CREDENTIAL_BYTES = 32` and holds the reconcile client `reconcileByOpKey`, which binds a reply on
  `opKey` only.
- The Worker bounds a stage budget by refusal, not by clamp: `MAX_STAGE_TIMEOUT_MS = 86_400_000` in
  `apps/factory-orchestrator/worker/src/contracts.ts` is enforced with `"timeoutMs out of bounds"`, and again by the
  `FactoryRunWorkflow requires bounded positive timeoutMs` check in `apps/factory-orchestrator/worker/src/workflow.ts`.
- The Worker's Art. 17 tombstone is `installTenantTombstone` in
  `apps/factory-orchestrator/worker/src/compounding-pipeline.ts`, read through the `isTenantErased` binding in
  `apps/factory-orchestrator/worker/src/cf-runtime.ts`.
- `dispatchStageOverTunnel` in `apps/factory-orchestrator/worker/src/workflow.ts` reads the `409` and `410` error
  bodies with `readDispatchErrorCode` (key `code`) and maps `case 503` (and 429, 502) to `retryable_upstream`, which the
  workflow then treats as terminal `dispatch_failed`.
- `apps/web-platform/server/agent-runner.ts` imports `createServiceClient`, `./byok`, `./ws-handler` and
  `@sentry/nextjs`. `apps/web-platform/infra/cloud-init-git-data.yml` carries the guest-side LUKS pattern
  ("cryptsetup runs HERE"). `apps/web-platform/infra/vector.toml` carries the journald allowlist
  `[sources.host_scripts_journald]`. `apps/web-platform/infra/ci-deploy.sh` already exercises `node:sqlite` in
  production.

## Decision

The factory runner will be a thin, separate TypeScript service on its own Hetzner project, host, tunnel, Access app
and Doppler project. In v1 it will run only a `synthetic` engine and will implement the runner side of the ADR-344
§2.3.1 contract with response signing, durable replay protection, a fail-closed encrypted state store, a hashed
erasure record and a bounded workspace lifetime. Each decision below is PLANNED for the #14326 build PR.
[**Superseded 2026-12-20 (#14326):** each decision is built by PR #14442, not provisioned. The Addendum records, per
decision, where the build departs from the text below.]

### D1 — Engine

The runner will be a thin service at `apps/factory-runner/` (PLANNED) that executes stages through a `StageEngine`
interface. The v1 build will ship one engine, `synthetic`: per `opKey` it will create a fixture git repository in the
stage workspace, make one deterministic commit whose SHA becomes `headSha`, and send a signed callback. It will make no
model call and no network call other than the callback.

Rejected engines (details in Alternatives Considered): repackaging `apps/web-platform/server/agent-runner.ts`, whose
imports would put web-platform's Supabase service-role client, BYOK key decryption, WebSocket handler and Sentry SDK on
the runner; a standalone runtime that re-implements the bwrap sandbox, which is host-coupled to web-platform
(`/usr/bin/bwrap`, seccomp BPF, an AppArmor profile, Docker seccomp applied by web-platform Terraform); and
`apps/web-platform/server/opencode-launcher.ts` as a library today, which pulls in web-platform observability and the
`@/` alias. ADR-349 keeps opencode synthetic-only with its flag off, which matches this deferral.

The real engine will come later, by extracting the launcher, route-config and sandbox-config modules into a package
free of those dependencies. That extraction is a web-platform refactor and a production-authorization gate.

### D2 — Isolation

The runner will have its own Hetzner project and host, its own Cloudflare Tunnel and Access app, no `hcloud_network`
shared with web hosts, and no credential shared with web hosts.

Doppler: the runner will read the **root** config `stg` of its **own Doppler project** (provisionally
`soleur-factory-runner`), through a config-scoped read token. It will not read a branch of `soleur/dev`. Measured on
2026-12-18 by secret names only: the existing branch config `soleur/dev_factory_staging` (77 names) shares 62
non-`DOPPLER_*` names with its root `soleur/dev` (65 names), because a branch config inherits its root's secrets. A
runner config branched from `soleur/dev` would therefore hand the runner's token web-platform secrets, which breaks
"no credential shared with web hosts". This paragraph supersedes the brainstorm's `dev_factory_runner` wording and CTO
ruling T3 of #14323, which placed the runner's staging config in `soleur/dev_factory_staging`; the never-`prd`
invariant of that ruling stands.

- The Doppler project will be shaped like `apps/web-platform/infra/infra-app-project.tf` (`doppler_project` plus
  `doppler_environment`, both `prevent_destroy`).
- The Worker-side copies of the dispatch and callback secrets will stay in `soleur/dev_factory_staging`, which only
  Terraform reads and for which no machine token is minted. The Worker-side and runner-side copies of each secret will
  read one shared `random_password`, so a rotation is one apply.
- The runner root's Terraform will hold no `doppler_service_token` and no `data "doppler_secret"` or
  `data "doppler_secrets"` read, so the runner's Doppler read token never sits in Terraform state. Other secret
  values will: the `random_password` HMAC secrets and their `doppler_secret` copies, the tunnel token, the Access
  service token's secret and the LUKS key if Terraform generates it (D8), as the Worker-side secrets in `apps/factory-orchestrator/infra/` already do; the state
  backend's access control is what protects them. The build PR will decide how the read token is minted with no
  hand-mint step; the minting path will record the token's non-secret slug and revoke any earlier token on the
  config, so exactly one read token exists, and will check that its Terraform Doppler token can create a project before the first apply.
- The runner's outbound fetch agent will set `minVersion: "TLSv1.3"` (Node's default floor is TLS 1.2).

[**Amended 2026-12-20 (#14326, CTO T1, T10, F7, F8):** the read-token minting path, the Worker-side Doppler wording,
the DNS-edit alias and the hcloud placeholder token are in Addendum A2. The 2026-12-18 measurement above (77, 65 and
62 names) stands as measured.]

[**Amended 2026-12-20 (#14326, CTO F25):** a second enforcer of "no read token in Terraform": the
encryption-posture lint's count-gated, wrapper-minted key-chain arm (`scripts/lib/encryption_posture/luks.py`, check
C6) fails the `hcloud_volume.factory_runner_state` row on any `doppler_service_token` resource or `doppler_secret(s)`
data source in the runner root, beside the `terraform graph` Guard 3, which stays; D2's substance is unchanged.]

### D3 — Runtime

TypeScript on Node 24, built on web-platform's pinned base image, using `node:sqlite` for state, with tests under
`bun test` and a digest-pinned image. Changing the image will mean replacing the host (see Volume lifecycle for why
the state volume survives that replace).

[**Amended 2026-12-20 (#14326, CTO T2, F13, F20):** there is no image build and no registry. The host runs the
digest-pinned `node:24-trixie-slim` base with the source of a pinned, main-ancestor commit mounted read-only
("integrity plus main ancestry"); see Addendum A3.]

### D4 — HMAC module

The canonical HMAC builder and verifier will move out of `apps/factory-orchestrator/worker/src/workflow.ts` into one
shared module, `apps/factory-orchestrator/contract/canonical-hmac.ts` (PLANNED), using Web Crypto only. The Worker and
the runner will both import it and both run the shared golden vectors. Because the existing vectors' material is 20
bytes, credential-path tests will use new synthesized vectors whose material is at least 32 bytes, flagged
`credentialGrade: true`. The existing vectors stay as primitive tests.

### D5 — Response signing

Response signing will ship in v1, not later. A new HMAC direction, `runner-to-worker-response`, will sign runner
responses with `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`.

- The canonical input will reuse the 9-field layout with the **request's** method and path, the **request's** nonce
  echoed back, and a fresh `timestampSec`. The HTTP status and the `opKey` (for purge, `purge:<tenantIdHash>`, the same
  value as the request's) will be bound inside the signed body, so a signed body cannot be replayed under another status or another op.
- Which responses are signed is the `Signed` column of each wire table below. Every response that moves a run to a
  terminal state is signed; the unsigned ones only cause a retry.
- The Worker will require a valid signature on each signed response. A missing or invalid signature on reconcile will
  map to `probe_error`; on dispatch it will map to `failed`. An unsigned purge `200` will not count as an
  acknowledgement: the cascade keeps retrying, and records `runner-unacknowledged` only when its retry window ends.
- New golden vectors will pin the direction, including one for a signed purge `200`.

[**Amended 2026-12-20 (#14326, CTO T5, T8):** the response wire shape (`x-soleur-signature` plus a fresh
`x-soleur-timestamp`, the canonical input rebuilt from the Worker's own request, numeric `status` and `opKey` bound in
the JSON body), the signed sink `202` and the hashed reconcile tenant field are in Addendum A5. Unsigned refusals can
force a terminal failure but never a forged success.]

#### Wire contract: `/v1/dispatch`

`POST /v1/dispatch`, Worker to runner, Access service token plus 9-field HMAC direction `worker-to-runner` (unchanged
from ADR-344 §2.3.1). Every runner error body will be `{"code":"<reason>"}`: the key is `code`, which
`readDispatchErrorCode` reads, not `reason`.

| Status | Body `code` | Runner meaning | Signed |
|---|---|---|---|
| `202` | none | the `ops` row and the request nonce committed in one transaction; stage started | yes |
| `409` | `stale_execution_epoch` | a row for this `opKey` carries a higher `executionEpoch`, or the same `executionEpoch` and a higher `stageAttempt` (the code keeps its ADR-344 name for both cases) | yes |
| `409` | `duplicate_in_flight` | a row for this `(opKey, executionEpoch, stageAttempt)` is running or completed; for a completed row the stored terminal callback is re-sent | yes |
| `409` | `attempt_in_flight` | an earlier attempt of this `opKey` is still running; no row is written for this one | yes |
| `410` | `tenant_erased` | an `erased_tenants` row exists for the hash of the envelope's `tenantId` | yes |
| `422` | `tenant_not_admitted` | the envelope's `tenantId` is not a synthetic `tenant-staging-*` tenant (D13) | yes |
| `429` | `runner_busy` | admission is full; a `Retry-After` header gives the wait | no |
| `503` | `nonce_store_fresh` | the state store is younger than 300 s (D6) | no |
| `503` | `state_store_unavailable` | the LUKS volume is not mounted or SQLite cannot open (D8) | no |
| `400` | `stage_timeout_exceeds_runner_cap` | `timeoutMs` is above 23 h (D11) | yes |

#### Wire contract: `/v1/reconcile`

`POST /v1/reconcile`, same authentication as dispatch.

| Status | Body | Signed |
|---|---|---|
| `200` | `{kind: found_running \| not_found \| found_completed, opKey, runId, executionEpoch, stageAttempt, outcome?, headSha?, workspace: present \| absent}` | yes |
| `410` | `{"code":"tenant_erased"}`, answered only when an `erased_tenants` row exists | yes |
| `503` | `{"code":"state_store_unavailable"}` or `{"code":"nonce_store_fresh"}` | no |

The `workspace` field will serve runbook tooling precondition (iii) (runner workspace status) without a new endpoint.
Reconcile will check `erased_tenants` before `ops`, keyed on the tenant hash of the request (a PLANNED Worker change
adds the tenant to the reconcile request if it is absent). An `erased_tenants` row therefore wins: reconcile answers
`410` for every `opKey` of an erased tenant, including after purge has deleted the tenant's `ops` rows.

#### Wire contract: `/v1/purge`

`POST /v1/purge`, same authentication, direction `worker-to-runner`, body `{"tenantIdHash":"<hex>"}`. The Worker
sends only the hash, so no raw tenant ID crosses the tunnel or reaches any log on the purge path. In the 9-field
canonical input the `opKey` field will be `purge:<tenantIdHash>` and `executionEpoch` will be `0`; one new golden
vector will pin that request shape.

| Status | Body | Signed |
|---|---|---|
| `200` | `{tenantIdHash, erasedOps, workspacesDeleted}` | yes |
| `503` | `{"code":"state_store_unavailable"}` | no |

Purge will be exempt from `nonce_store_fresh`, because replaying a purge is harmless.

#### Wire contract: callbacks

`POST /v1/callbacks/stage`, runner to Worker, 9-field HMAC direction `runner-to-worker` with `CALLBACK_HMAC_SECRET`
(unchanged from ADR-344 §2.3.1). The runner will track `ops.callback_state` as `pending`, `delivered` or `abandoned`.
Every callback will carry `stageAttempt`. In `hetzner_tunnel` mode the Worker will refuse, with 409, a callback that
lacks it or whose `(executionEpoch, stageAttempt)` is below the run's current one, and will not apply it (the existing
stale-attempt refusal in `apps/factory-orchestrator/worker/src/index.ts` runs only when the field is present).

| Worker answer | Runner action |
|---|---|
| `202` / `200` | mark `delivered` |
| `409`, `404`, `410` | abort that callback's own attempt if it is still running, delete that attempt's workspace, mark `abandoned`, never retry |
| `400`, `413` | abort, mark `abandoned`, never retry, log `callback_rejected` |
| `401`, `503`, transport error | retry with a fresh nonce and jittered backoff, bounded by the stage deadline plus 15 min, then `abandoned` |

[**Amended 2026-12-20 (#14326, CTO T6, F1):** callbacks carry an optional closed-enum `reason`, and in
`hetzner_tunnel` mode `tenantIdHash` and `projectIdHash` instead of raw identifiers; see Addendum A5.]

### D6 — Nonces

Nonces will persist in SQLite (WAL, `synchronous=FULL`) and commit in the same transaction as the `opKey` row, before
any 2xx is sent. Nonce rows will be pruned after 600 s (the ADR-344 replay window). A brand-new database will refuse
requests timestamped before its `created_at + 300 s` with 503 `nonce_store_fresh`, so a request accepted by a lost
store cannot be replayed into a new one inside the ±300 s skew window. Host stage A2 will destroy the old host before
creating the new one.

After volume loss, the expected behaviour is about 300 s of 503 `nonce_store_fresh`. That window is named here as
expected recovery, not an incident, and the Worker change in the Obligation matrix (D6 row) will retry through it.

### D7 — State and restart

One SQLite file will hold three tables: `ops` (keyed by `(opKey, executionEpoch, stageAttempt)`, with `runId`,
`tenantIdHash`, state, outcome, `headSha`, stored terminal callback and `callback_state`), `nonces` and
`erased_tenants`.

- Dispatch will insert its row before answering `202`, which closes ADR-344's "dispatch dedupe by `opKey`" item: a
  step retry or a reconcile that sees the row cannot start a second stage.
- A dispatch matching a completed `(opKey, executionEpoch, stageAttempt)` row will get 409 `duplicate_in_flight`, and
  the runner will re-send the stored terminal callback. A new attempt must carry a higher `stageAttempt` or
  `executionEpoch`.
- One `opKey` never has two running stages. A dispatch for an `opKey` whose earlier attempt is still `running` will
  get 409 `attempt_in_flight` and write no row; the runner never aborts a running stage for a newer attempt. The
  Worker retries that dispatch with backoff until the earlier attempt ends (its terminal callback, or the D11 kill),
  bounded by the newer attempt's own deadline; each retry is a new request with a fresh nonce and timestamp, and on
  exhaustion the Worker records terminal `failed` with reason `attempt_in_flight`. Reconcile reads the row with the
  highest `(executionEpoch, stageAttempt)` for the `opKey`, so in this window it returns the earlier attempt's row; a
  `stageAttempt` that does not match the newer attempt means "not yet admitted, keep retrying the dispatch".
- Every refusal (400, 409, 410, 422, 429, 503) will be decided before any row or nonce is written, and the `202` path
  writes the nonce and the new row in one transaction. The one write a refusal makes is the `duplicate_in_flight`
  re-send, which may set the completed row's `callback_state` back to `pending`.
- At startup, every row still `running` will become completed with reason `runner_restart_aborted`, its workspace
  will be deleted, and the runner will send a signed failure callback for it. Reconcile will then answer
  `found_completed`.
- At startup, every row with `callback_state = pending` will resume delivery under the callback retry rules.
- Every move to `abandoned` will log `callback_abandoned` with `opKey` and `reason`. The stored outcome stays readable
  through reconcile (`found_completed` with `outcome` and `headSha`), so an abandoned callback delays a stage result
  rather than dropping it.
- Every reconcile reply will echo `opKey`, `runId`, `executionEpoch` and `stageAttempt`, so the Worker can bind on all
  four (ADR-344's "reconcile reply binding" item).

[**Amended 2026-12-20 (#14326, CTO T6, F1, F2, F4):** the reconcile reply binding rules (`earlier_attempt_active`,
`stale_epoch_rejected`), the reconcile-before-`timed_out` step and the `ops` columns `project_id_hash` and `stage` are
in Addendum A7.]

### D8 — Storage

- The workspace root will be a 2 GiB tmpfs mounted `noexec,nosuid,nodev`. The host will run with no swap.
  [**Amended 2026-12-31 (#14503):** see the addendum of that date.]
- SQLite will live on a 10 GB `hcloud_volume` encrypted with LUKS inside the guest, following the
  `apps/web-platform/infra/cloud-init-git-data.yml` pattern. In staging the LUKS key will come from the runner's own
  Doppler config; keyward key release is a production gate.
- SQLite will open only on the mounted LUKS mapper path, and the runner will check the mount before it listens. If the
  mount or unlock fails, every endpoint will answer 503 `state_store_unavailable` and `/health` will fail. The runner
  will never create a database on the root filesystem.

### D9 — Tenant identifiers

`ops` and `erased_tenants` will store only the unsalted SHA-256 `tenantIdHash`, the same derivation the Worker uses.
That hash is pseudonymous personal data under Art. 4(5), not anonymous data. The raw tenant ID will exist only in
process memory during a stage; purge carries only the hash.

[**Amended 2026-12-20 (#14326, CTO F21):** `project_id` is also stored only as `project_id_hash`, and one shared
identifier validator refuses an `opKey`, `runId`, `projectId` or `stage` that embeds the raw tenant id; see Addendum
A9.]

### D10 — Purge

`POST /v1/purge` will be idempotent. In one transaction it will insert or refresh the `erased_tenants`
row (`expires_at = max(existing, now + 30 d)`, so a retry refreshes it without resetting it), abort the tenant's
running stages, delete their workspaces and delete the tenant's `ops` rows, then sign the `200`. A tenant with no ops
will still get a `200` and a row.

- Order: the erase cascade will write the Worker's R2 tombstone first, then call purge. The Worker tombstone
  (`isTenantErased`) is the authority: the Worker will refuse dispatch for an erased tenant before the runner is
  reached, on every dispatch attempt including step retries.
- The cascade will retry purge for up to 23 h 30 min, durably across Worker restarts, and record either
  `runner-acknowledged` or `runner-unacknowledged`. It will never record "verified": a signed `200` is the runner's
  acknowledgement, not an independent check.
- If purge is never acknowledged, D11 still ends retention: the tenant's workspaces within 23 h 30 min of their
  creation, its `ops` rows 30 days after completion. Those two bounds, not 23 h 30 min alone, are what
  `runner-unacknowledged` means.
- Reconcile `410` will be answered only when an `erased_tenants` row exists, and the Worker will map it to the cancel
  path only when its own tombstone confirms the erasure, otherwise `probe_error`.

[**Amended 2026-12-20 (#14326, CTO T7, F6, F19):** the purge order, the first-expiry rule for `erased_tenants` (it
supersedes `expires_at = max(existing, now + 30 d)`), the `RunnerPurgeWorkflow` and its hash-only params and receipt
are in Addendum A10.]

### D11 — Lifetime

- The runner will refuse a `timeoutMs` above 23 h with 400 `stage_timeout_exceeds_runner_cap`. The Worker bound
  stays a refusal: a PLANNED Worker change will lower the accepted bound to 23 h in `hetzner_tunnel` mode, keeping the
  existing refusal semantics rather than clamping, and will land in or before the PR that enables `hetzner_tunnel`
  against the runner. A silent clamp would change a stage's requested budget without telling the caller.
- The runner will kill a stage at `timeoutMs − 60 s`, send a `timeout` failure callback and delete the workspace.
- A workspace will live at most 23 h 30 min.
- A sweeper will run at startup and every 15 minutes. It will delete workspaces past the bound, `ops` rows 30 days
  after completion whether or not a purge was acknowledged, nonce rows older than 600 s (D6) and `erased_tenants`
  rows past `expires_at`. Those are the retention bounds for rows on the LUKS volume.
- The sweeper runs only on a live host. When a teardown or rollback leaves the volume with no host, the D14
  decommission step (or a host that runs the sweeper again) must follow within 30 days of the host's removal, so no
  `ops` row outlives its 30-day bound on a detached volume.

### D12 — Logs

- Fields will be limited to `event`, `reason`, `opKey`, `runId`, `tenantIdHash` and the route template.
- Logs will never carry request bodies, headers, IP addresses, raw tenant IDs, URL paths, repository or author data,
  prompts, model output, child-process output or credentials.
- journald will run with `Storage=volatile`, `RuntimeMaxUse=64M`, `MaxRetentionSec=7day`. Purge does not reach
  journald or Better Stack: log lines carrying `tenantIdHash` age out on their own retention (7 days on the host, the
  Better Stack source's retention off it).
- Better Stack will be the durable copy, shipped by Vector through a `SyslogIdentifier` allowlist with its drift
  fixture, following the `[sources.host_scripts_journald]` pattern in `apps/web-platform/infra/vector.toml`, at a log
  level the shipper keeps. Runner-host cloudflared will ship the same way. This closes runbook tooling precondition
  (vii).

### D13 — Admission

The runner will admit only synthetic `tenant-staging-*` tenants until PA-42 is LIVE and a production-authorization PR
merges (prior CLO ruling, #14323). Any other tenant gets a signed 422 `tenant_not_admitted` on dispatch, which the Worker records as the stage's
terminal failure reason. The Worker-side refusal of non-synthetic tenants in `hetzner_tunnel` mode is
#14327's runbook precondition (ix).

[**Amended 2026-12-20 (#14326, CTO T6):** the Worker records the refusal as `failed` with terminal reason
`dispatch_tenant_not_admitted` (dispatch-side terminal reasons are `dispatch_<code>`).]

### D14 — Infra shape for the build PR

- Extend `apps/factory-orchestrator/infra/` with three apply stages gated by `var.runner_stage`, never `-target`:
  A1 (`access`: Access app, policy, service token, and the dispatch HMAC `random_password` with its Worker-side
  copy), A2 (`host`: server, firewall, volume attachment, tunnel and its config, DNS) and A3 (`tunnel_up`: the
  per-connection secrets in the runner's Doppler config, meaning the tunnel token and the runner-side HMAC secret
  copies; the config's read token is not a Terraform resource, D2). The cutover runbook names each stage's expected
  set.
- Unstaged: the LUKS volume (Volume lifecycle), the runner Doppler project and its `stg` config (D2), and the
  host-lifetime secrets in that config (the LUKS key, the Better Stack source token and the GHCR pull token,
  Credential inventory rows 5 to 7). The first apply creates them, and no stage change plans their deletion, since
  they are `prevent_destroy`. Their removal is a separate attended decommission step the build PR writes, due within 30 days of the
  host's removal when no host replaces it (D11).
- One `hcloud_server` of the smallest shared-vCPU x86 type in a dedicated Hetzner project, EU location pinned to
  `hel1`, `fsn1` or `nbg1` (default `hel1`, no fallback), an `hcloud_firewall` with zero inbound rules, cloud-init
  only, one host.
- The LUKS `hcloud_volume` (D8, Volume lifecycle).
- `cloudflare_zero_trust_tunnel_cloudflared` plus its config, DNS, the Access app, policy and service token, placed
  per ADR-331.
- `random_password` for the HMAC secrets (D2).
- Origin-side Access validation (TR1): each ingress rule will set
  `origin_request.access { required = true, team_name = ..., aud_tag = [...] }` on
  `cloudflare_zero_trust_tunnel_cloudflared_config` (Terraform provider v5; `team_name` and `aud_tag` are required
  whenever the block is set). Cloudflare documents the option as requiring cloudflared "to validate the Cloudflare
  Access JWT prior to proxying traffic to your origin":
  <https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/configure-tunnels/origin-parameters/>.
  In cloudflared's source (ingress/middleware/jwtvalidator.go) a missing token gets 403
  `no access token in request` and an `aud` mismatch gets 403.

Build-PR verification items for origin Access validation:

- (a) Service-token JWT probe: confirm against the staging hostname that an Access call made with the Worker's
  service token carries `Cf-Access-Jwt-Assertion` to the origin. If it does not, `required = true` would 403 the
  Worker; the fallback is application-level validation against `https://<team>.cloudflareaccess.com/cdn-cgi/access/certs`
  with `aud`, `exp` and `nbf` checks (Cloudflare's "Validate JWTs" page). The probe will hit a route where a bypassed
  origin answers differently, because a bare 401 or 403 does not prove origin validation works.
- (b) Use the per-ingress-rule block, not the top-level default; cloudflared issue #784 reports the default-level
  `access` as ignored.
- (c) Pin the cloudflared version, and give the cloudflared unit a start timeout that survives a post-quantum
  handshake fallback (the vendor unit's `TimeoutStartSec=15` has timed out on one before).

Either way, the 9-field HMAC will stay the authenticator the runner trusts; the Access check is defence in depth.

[**Amended 2026-12-20 (#14326, CTO T11, T12, T15, T17, F7, F8, F11, F14, F15, F22, F23, F24):** the unstaged gating
variable, the A1 Better Stack script, the A3 secret wait, the container hardening, the network shape (corrected T17(b)
wording), the committed stage file and the `runner-apply.sh steady` chokepoint are in Addendum A14. The GHCR pull
token named in the unstaged list above does not exist (T2).]

### D15 — Sequencing

ADR and spec now, build later. The staging dispatch sink's PQC exception (`expires_on` 2027-03-06 in
`scripts/encryption-posture-ledger.json`, sink zone still allows TLS 1.2, zero customer data) will be renewed once
before 2027-03-06, tracked on #14327.

### D16 — PLANNED marking

Everything in this ADR outside the "On `main` today:" list is PLANNED (status banner); the Obligation matrix is the
build list. ADR-344 §2.3.1 stays "Worker-side contract v0 (proposed)" until the build PR merges.

[**Superseded 2026-12-20 (#14326):** from the merge of PR #14442, the #14326 build PR, ADR-344 §2.3.1 points here
as the ratified contract.]

### Volume lifecycle

- The LUKS `hcloud_volume` will be a separate resource with `delete_protection = true` and `prevent_destroy`. It will
  survive every host replace, including the D3 image-change replace, by detach and re-attach.
- cloud-init will guard `luksFormat` with `cryptsetup isLuks`. An unlock failure will fail closed (D8) and alert; it
  will never reformat.
  [**Amended 2026-12-20 (#14326, CTO T9):** stricter than `isLuks` alone. `luksFormat` runs only when
  `cryptsetup isLuks` returns 1 and `blkid` on the raw device returns 2 (no signature at all); any other signature,
  return code, size-0 node or failed attach wait fails closed (`apps/factory-runner/host/luks-open.sh`).]
- If the volume is lost anyway, the D6 fresh-store refusal covers replay and the Worker tombstone covers erasure.

## Obligation matrix

The single owner of the build items. Every row is PLANNED for the #14326 build PR unless it names another owner.
[**2026-12-20 (#14326):** the rows below keep their 2026-12-18 text; the as-built status of each row is in
[Addendum — 2026-12-20 (#14326): Obligation matrix status](#a-matrix--obligation-matrix-status-2026-12-20).]

| Decision | Side | Status | Closes (ADR-344 §2.3.1 item) | Obligation |
|---|---|---|---|---|
| D1 Engine | runner | PLANNED | execution engine | `apps/factory-runner/` service with `StageEngine` and the `synthetic` engine |
| D3 Runtime | runner | PLANNED | — | Node 24, `node:sqlite`, `bun test`, digest-pinned image |
| D4 HMAC module | Worker | PLANNED | — | extract the builder and verifier out of `apps/factory-orchestrator/worker/src/workflow.ts` into the shared module; add `credentialGrade` vectors |
| D4 HMAC module | runner | PLANNED | golden-vector conformance (runbook precondition 3) | import the shared module and pass every golden vector in CI |
| D5 Response signing | runner | PLANNED | reconcile response signing; response authenticity row | sign every response the wire tables mark signed |
| D5 Response signing | Worker | PLANNED | reconcile response signing | verify signatures on every signed response; missing or invalid maps to `probe_error` (reconcile) or `failed` (dispatch) |
| D6 Nonces | runner | PLANNED | replay across restarts | durable nonces in the `ops` transaction; 503 `nonce_store_fresh` for a store younger than 300 s |
| D6 Nonces | Worker | PLANNED | replay across restarts | replace the terminal `retryable_upstream` handling of 503 with bounded retry plus backoff covering the 300 s window (the 503 mapping itself already exists) |
| D7 State | runner | PLANNED | dispatch dedupe by `opKey` | rows keyed by `(opKey, executionEpoch, stageAttempt)`; refusals decided before any write; insert before 202; 409 `duplicate_in_flight` with terminal-callback re-send; 409 `attempt_in_flight` while an earlier attempt runs; reconcile reads the highest attempt; restart abort with `runner_restart_aborted` callbacks; resume `pending` callbacks; log `callback_abandoned` |
| D7 State | Worker | PLANNED | reconcile reply binding | bind reconcile replies on `runId`, `executionEpoch`, `stageAttempt` and `opKey`; add `stageAttempt` to the callback dedup key (`runId:opKey:executionEpoch:stageAttempt`); require `stageAttempt` on callbacks and refuse stale-attempt callbacks (D5 callbacks); retry and record `attempt_in_flight` per D7; accept the `runner_restart_aborted` failure reason |
| D8 Storage | runner | PLANNED | — | tmpfs workspace root; SQLite only on the LUKS mapper path; 503 `state_store_unavailable` |
| D10 Purge | runner | PLANNED | runner-side erasure source of truth | idempotent signed purge on `/v1/purge` (hash only); `erased_tenants`; reconcile checks `erased_tenants` first and answers 410 only with a row; purge golden vector |
| D10 Purge | Worker | PLANNED | reconcile `410` mapping (table row) | map reconcile 410 `tenant_erased` to cancel only when `isTenantErased` confirms, else `probe_error`; tombstone check on every dispatch attempt; call purge after the R2 tombstone with durable retry for 23 h 30 min; add the tenant to the reconcile request if absent; record `runner-acknowledged` or `runner-unacknowledged` |
| D11 Lifetime | runner | PLANNED | — | 400 above 23 h; kill at `timeoutMs − 60 s`; 23 h 30 min workspace bound; 15-minute sweeper deleting workspaces, `ops` rows at 30 days, nonces at 600 s and `erased_tenants` at `expires_at` |
| D11 Lifetime | Worker | PLANNED | — | lower the accepted `timeoutMs` bound to 23 h in `hetzner_tunnel` mode, as a refusal, in or before the enabling PR |
| Dispatch mapping | Worker | PLANNED | — | retry 429 honouring `Retry-After`; 400 `stage_timeout_exceeds_runner_cap` and 422 `tenant_not_admitted` (D13) are terminal `failed`, the code recorded as the reason; 409 `duplicate_in_flight` waits for the callback; 409 `attempt_in_flight` per D7 |
| `dispatchMode` on `/health` | Worker | PLANNED (#14327, CTO F4b, or the #14326 build PR if it lands first) | — | observable dispatch mode |
| D12 Logs | infra | PLANNED | log shipping (runbook precondition vii) | journald settings, Vector allowlist rows and drift fixture, Better Stack test marker |
| D14 Infra | infra | PLANNED | topology | Terraform stages A1/A2/A3 and the unstaged resources (D14), firewall, volume, tunnel, Access app and service token, `random_password`, runner Doppler project, decommission step |
| D14 Access | infra | PLANNED | — | per-ingress `origin_request.access`, with the service-token JWT probe (a) |
| D2 Worker Doppler wording | infra | PLANNED | — | `apps/factory-orchestrator/infra/access.tf`, `apps/factory-orchestrator/infra/variables.tf` and `apps/factory-orchestrator/infra/outputs.tf` call `soleur/dev_factory_staging` "isolated", but it is a branch of `soleur/dev` sharing 62 inherited secret names (measured 2026-12-18, names only); correct the wording and decide whether that config should stop inheriting from `soleur/dev` |
| Posture | infra | PLANNED | — | encryption-posture ledger rows for the new connections and volume; Access service-token expiry notification coverage |
| Legal | infra | PLANNED | — | Hetzner posture row and Article 30 PA-42 recipient entry, worded "on the merge of PR #N"; Privacy Policy §5.14 disclosure of the runner as a further Better Stack log emitter (`tenantIdHash`, Better Stack retention) |

## PLANNED, not built

Build items: see Obligation matrix.

Production-authorization gates, none of which the #14326 build PR clears:

- the real (non-synthetic) engine (D1), including model and repository credentials;
- tenant-to-tenant isolation on the runner host (per-stage sandboxing of workspaces on the shared tmpfs and process),
  which v1 does not need because the synthetic engine runs no tenant code;
- response-signing enforcement in production;
- keyward key release in place of Doppler-delivered keys (D8);
- L1a EC-1..EC-5 (#14053) extended to the runner;
- an Art. 35 DPIA screening reconsidered before the real engine processes tenant repositories;
- the production hostname `factory-runner.soleur.ai` and any high availability.

## Credential inventory and first-revoke order

In first-revoke order for the compromise runbook. Every credential is PLANNED.
[**Amended 2026-12-20 (#14326):** built in PR #14442 and created only by the attended applies. Rows 2, 6 and 7 carry
in-cell amendments; the rows added by the build are in Addendum A-Cred.]

| # | Credential | Held by | Read by | Rotation and revoke path |
|---|---|---|---|---|
| 1 | cloudflared tunnel token | runner Doppler project | runner host cloudflared | rotate the tunnel secret through the Cloudflare API (`PATCH` on the tunnel, cutover runbook §7.2 step 1), then replace the host; revoking it disconnects the origin first, so a stolen connector cannot impersonate the runner |
| 2 | config-scoped Doppler read token | runner host | runner service at boot | revoke every service token on the runner config in Doppler, then re-issue through the build PR's minting path; it unlocks every secret below, which is why it is second |
| 3 | dispatch HMAC secret (`FACTORY_RUNNER_DISPATCH_HMAC_SECRET`) | one `random_password`, copied to the Worker and the runner | Worker (sign requests, verify responses), runner (verify requests, sign responses) | one Terraform apply regenerates both copies |
| 4 | callback HMAC secret (`CALLBACK_HMAC_SECRET`) | one `random_password`, copied to the Worker and the runner | runner (sign callbacks), Worker (verify) | one Terraform apply regenerates both copies |
| 5 | LUKS volume key | runner Doppler project | cloud-init at unlock | add a new keyslot, re-key, remove the old slot; keyward release is a production gate |
| 6 | Better Stack source token | runner Doppler project | Vector on the runner host | rotate the source token in Better Stack and update the config |
| 7 | GHCR pull token (only if the image is private) | runner Doppler project | container runtime at pull | revoke in GitHub and re-issue |

The Access service token (`FACTORY_RUNNER_ACCESS_CLIENT_ID`, `FACTORY_RUNNER_ACCESS_CLIENT_SECRET`) is Worker-held,
not runner-held; it rotates per `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md`.

## Legal posture

- The runner host will sit in the same Hetzner account, in a dedicated project owned by the signing account.
- Location will be EU-only: `hel1`, `fsn1` or `nbg1`.
- The project will have no foreign members.
- No new sub-processor: Hetzner and Cloudflare are existing processors, and Better Stack is an existing recipient
  under its existing DPA. Runner logs will carry `tenantIdHash`, which is pseudonymous personal data covered by that
  existing transfer basis.
- The runner will state, in this ADR and in the build: workspace lifetime at most 23 h 30 min on tmpfs; state on an
  encrypted volume with `ops` rows kept 30 days after completion; the hashed erased-tenant record kept 30 days for the
  refusal purpose; the log exclusions in D12; and log lines carrying `tenantIdHash` kept 7 days in journald and for
  the Better Stack retention, out of purge's reach.
- The runner will be a further Better Stack log emitter; the build PR adds it to Privacy Policy §5.14 (Obligation
  matrix, Legal row).
  [**Superseded 2026-12-20 (#14326, CLO ruling):** the build PR does not edit §5.14. No personal data reaches Better
  Stack from the runner before production authorization (admission is synthetic-only), and a lone §5.14 edit would
  break CLO Ruling L1 (PA-42 lockstep publication). The §5.14, §5.7 and `docs/legal/sub-processors.md` runner
  disclosure moves into the PA-42 lockstep publication at production authorization, tracked by a deferral issue
  filed with PR #14442.]
- The Hetzner posture row and the Article 30 PA-42 recipient entry will be edited by the build PR, worded "on the
  merge of PR #N". This PR edits no `docs/legal/*` file.
  [**Amended 2026-12-20 (#14326):** done in PR #14442 as dated brackets on PA-42 (scope note, (d), (f), (g)) and one
  Notes sentence on the Hetzner row of `knowledge-base/legal/compliance-posture.md`, each worded "on the merge of PR
  #14442". PR #14442 edits no `docs/legal/*` file either.]
- The EC-4 runner limb is added to the unsent L1a counsel brief
  `knowledge-base/legal/drafts/2026-12-15-counsel-brief-14053-ec1-ec5.md`.

## Alternatives Considered

| Option | Rejected because |
|---|---|
| Repackage `apps/web-platform/server/agent-runner.ts` | its imports (`createServiceClient`, `./byok`, `./ws-handler`, `@sentry/nextjs`) would put web-platform's service-role and key-management credentials on the runner |
| A standalone runtime that re-implements the bwrap hardening | duplicates a host-coupled sandbox (bwrap, seccomp BPF, AppArmor, Docker seccomp) that only web-platform Terraform applies; two copies would drift |
| `apps/web-platform/server/opencode-launcher.ts` as a library today | drags in web-platform observability and the `@/` alias; ADR-349 keeps opencode synthetic-only |
| A runner config branched from `soleur/dev` | a branch inherits its root's secrets (62 shared names measured), breaking D2 |
| Unsigned runner responses (ADR-344 v0) | a forged `found_completed` or `410` could end a run; signing costs one direction and two vectors |
| In-memory nonces | a restart would reopen the replay window |
| Workspace on a persistent volume | leaves residue after a stage, an erasure or a host replace |
| Raw tenant IDs in runner state | needless personal data; the Worker already keys on the hash |
| A 25 h cap matching the Worker's 24 h plus slack | exceeds the Worker bound; 23 h leaves room for the kill margin and the 23 h 30 min workspace bound |
| Build the runner now instead of renewing the sink exception | the sink carries zero customer data and its exception is a ledger date change; the runner is a new host plus attended steps for an orchestrator off the Segment B Partner #1-5 path |

## Consequences

- D8's 2 GiB tmpfs and D14's single small host are sized for the synthetic engine. They will be re-decided at the
  real-engine production gate. [**Amended 2026-12-31 (#14503):** see the addendum of that date.]
- Host isolation from web-platform (D2), the wire contract, replay handling and erasure handling do not depend on
  the engine, so the real engine will not reopen them. Tenant-to-tenant isolation on the runner does depend on it and
  is a production-authorization gate.
- The Worker takes on the PLANNED rows in the Obligation matrix; ADR-344 §2.3.1 points here instead of copying them.

## Addendum — 2026-12-20 (#14326): as built

Dated record, appended by the #14326 build PR (PR #14442). Plan:
`knowledge-base/project/plans/archive/20261221-170000-2026-12-20-feat-factory-runner-build-adr-352-plan.md`. Rulings (CTO T1-T17, F1-F24,
CLO): `knowledge-base/project/specs/archive/20261221-170000-feat-one-shot-14326-factory-runner-build/decision-challenges.md`. This addendum
supersedes the 2026-12-18 design text only where an item says so; every 2026-12-18 measurement above stands as
measured. Nothing in it is provisioned: each live resource appears only through the attended applies of
`knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` §3, under the two standing
operator holds.

### Status (2026-12-20)

**Status: `accepted` (2026-12-20, effective on the merge of PR #14442, the #14326 build PR). Built, not
provisioned.** The runner, the Worker obligations and the Terraform stages are on `main` from that merge. No runner
host, tunnel, Access app or runner Doppler project exists until the attended applies of the cutover runbook §3 run
under the two standing operator holds (Hetzner project and token; the attended apply). The present-tense
description of the system is "On `main` today (from the merge of PR #14442)" in the
[Addendum — 2026-12-20 (#14326)](#addendum--2026-12-20-14326-as-built), which also records every place the build
departs from the design text.

The 2026-12-18 banner, the "On `main` today" list, the Obligation-matrix Status cells and credential rows 2, 6 and 7
keep their design-time text as the dated record (append-only). The frontmatter `status:` flips in place, per the
repository ADR convention. Read each "will" and "PLANNED" in the design text through this addendum.

### On `main` today (from the merge of PR #14442)

- **Shared contract**, `apps/factory-orchestrator/contract/`: `canonical-hmac.ts` (Web Crypto and `TextEncoder`
  only: the 9-field builder and verifier, `signCanonicalHmacResponse` and `verifyCanonicalHmacResponse`,
  `tenantIdHash` and `projectIdHash`), `runner-wire.ts` (wire tables, error codes, callback reasons, the identifier
  validator and every numeric bound) and `bytes.ts`. The golden fixture moved to
  `apps/factory-orchestrator/contract/fixtures/canonical-hmac-golden-vectors.json`: the 8 primitive vectors
  (`credentialGrade: false`) plus 9 synthesized credential-grade vectors (48-byte material): one per direction for
  all five directions, the signed `202` and `409` responses, the purge request and the signed purge `200`. The Worker
  and the runner both import the module by relative `.ts` path (T4); neither keeps a copy.
- **Worker obligations**, `apps/factory-orchestrator/worker/src/`: response verification on dispatch and reconcile;
  `dispatchWithRetries`, one shared attempt budget per call (`DISPATCH_RETRY_ATTEMPT_BUDGET = 120` `step.do`
  attempts) for 429, `attempt_in_flight` and the unsigned 503 codes; the reconcile binding rules; the hashed callback
  envelope in `hetzner_tunnel` mode; the 23 h `timeoutMs` refusal in `hetzner_tunnel` mode; `RunnerPurgeWorkflow`
  (`runner-purge-workflow.ts`); `dispatchMode` on `/health`; `RUNNER_TELEMETRY_EVENTS` in `telemetry.ts`. The staging
  dispatch sink signs its `202`, so response verification also runs in `staging_sink` mode.
  `WORKFLOW_STEP_BUDGET = 1_024` in `runner-wire.ts` is the Workers Free figure from the Cloudflare Workflows limits
  page (read 2026-12-20: 1,024 steps on Free, 10,000 by default on Paid; `step.sleep` does not count), the smallest
  documented value, so the retry budget holds on either plan.
- **Runner**, `apps/factory-runner/`: a zero-dependency Node 24 service (`node:http`, `node:sqlite`, Web Crypto), run
  from source with type stripping. `src/` holds the routes, the store, the stage runner, the synthetic engine
  (`engine/synthetic.ts`, a pure-JS git object writer, T3), signed callbacks, the sweeper and restart recovery. The
  package has no `dependencies` key and no lockfile. `apps/factory-runner/README.md` is the layout reference.
- **Host**, `apps/factory-runner/host/`: `bootstrap.sh`, `luks-open.sh`, `secrets-fetch.sh`, `heartbeat.sh`,
  `vector.toml`, `factory-runner.nft`, `journald-factory-runner.conf`, `docker-daemon.json` and ten systemd unit
  files (see A14).
- **Terraform** in the existing root `apps/factory-orchestrator/infra/`: `runner-variables.tf`, `runner-guards.tf`,
  `runner-access.tf`, `runner-doppler.tf`, `runner-volume.tf`, `runner-host.tf`, `runner-tunnel.tf`,
  `runner-tunnel-up.tf`, `runner-cloud-init.yml`; `cloudflare_workflow.runner_purge` and the `RUNNER_PURGE_WORKFLOW`
  binding in `worker.tf`; the committed `runner.auto.tfvars` (`runner_stage = "none"`, `runner_enabled = false`);
  the Guard 1 table `runner-expected-sets.json`; and the scripts in `apps/factory-orchestrator/infra/scripts/`
  (`runner-apply.sh`, `runner-plan-shape.sh`, `mint-runner-read-token.sh`, `create-betterstack-source.sh`,
  `runner-access-jwt-probe.sh`, `runner-observability-probe.sh`, `runner-decommission-offtf.sh`).
- **Not on `main` and not live:** no runner host, tunnel, Access app, runner Doppler project, Better Stack source or
  runner heartbeat exists. The Worker has no `FACTORY_DISPATCH_MODE` and no `FACTORY_RUNNER_*` binding (#14327, Apply
  B), so it still dispatches to the staging sink, and no runner purge config resolves.

### A2 — D2 Isolation (CTO T1 and its order refinement, T10, F7, F8, F10, F12)

- The runner Doppler project is `soleur-factory-runner` with one environment, `stg` (`doppler_project.factory_runner`,
  `doppler_environment.factory_runner_stg`, both `prevent_destroy`). This fixes the name D2 called provisional.
- **Read token (T1).** Minted outside Terraform by `mint-runner-read-token.sh mint`, which `runner-apply.sh` runs inside
  the attended host-stage apply. The owner reviews a plan made with the sentinel `UNMINTED`, which holds no
  credential. At `--apply` the wrapper mints one token named `factory-runner-host-<utc>`, checks it against the Doppler
  download API for the A1 secret names, re-plans, refuses unless the change set equals the reviewed one, and applies.
  The value goes to Terraform as a sensitive variable templated into `user_data`; the server carries
  `ignore_changes = [user_data]`, so state holds only the provider's hash. An `EXIT` trap revokes the new slug on any
  failure before the apply succeeds. **Order (T1 refinement):** the new token is minted first, and the other tokens are
  revoked with `--revoke-others <slug>` only after a `runner_heartbeat` line timestamped after the apply's start
  arrives, so an abandoned apply never strands the running host. The wrapper prints the token count after every host
  or `tunnel_up` run.
- **Recorded exceptions.** The out-of-Terraform mint departs from AP-001 (Terraform-only provisioning) and from
  `hr-tf-variable-no-operator-mint-default`. Both are accepted here because D2 forbids the read token in Terraform
  state, and the mint is a committed script, not a human step. The same AP-001 departure covers the
  script-created Better Stack log source (A14, T12).
- **Worker-side Doppler (T10).** The Worker-side copies stay in `soleur/dev_factory_staging`. The word "isolated" is
  removed from `access.tf`, `variables.tf` and `outputs.tf`. Its inheritance from `soleur/dev` is accepted, because no
  machine token is minted for it and only Terraform reads it. `main.test.sh` asserts the root declares no
  `doppler_service_token`. This answers the Obligation matrix's "decide whether that config should stop inheriting":
  it keeps inheriting.
- **Secret distinctness (F10).** The runner dispatch secret is `random_password.runner_dispatch_hmac_secret` (48
  characters), distinct from the sink's `FACTORY_DISPATCH_HMAC_SECRET`. No runner secret is shared with web-platform
  or the sink. `CALLBACK_HMAC_SECRET` (`random_password.callback_hmac_secret`) is the one named shared secret, pinned by
  address in `main.test.sh`.
- **DNS credential (F7).** `cloudflare_dns_record.factory_runner` is the only resource of a second provider alias,
  `cloudflare.dns`, whose token is `soleur/prd_terraform` `CF_API_TOKEN_DNS_EDIT` (Zone.DNS:Edit on soleur.ai), read
  at apply time. The factory root therefore holds a production-zone DNS token during an apply; `main.test.sh` asserts
  exactly one resource uses the alias. Measured at plan time: `CF_FACTORY_API_TOKEN` 403 and `CF_API_TOKEN_DNS_EDIT`
  200 on the zone's DNS records.
- **hcloud provider (F8, F12).** Pinned `~> 1.63.0`, lock 1.63.0. The token is
  `coalesce(var.hcloud_token_factory, format("%064d", 0))`, because the provider refuses a null or short token at
  configure time even with zero hcloud resources; `terraform_data.runner_guard` requires a 64-character token
  whenever `runner_enabled`. Raising the pin needs a fresh `userDataHashSum` measurement (the hash-only state claim
  was measured on 1.63.0 and 1.70.0 only).
- **D2 amendment (F25).** D2 carries an inline `[Amended 2026-12-20 (#14326, CTO F25)]` note: the encryption-posture
  lint's count-gated, wrapper-minted key-chain arm (`scripts/lib/encryption_posture/luks.py`, check C6) is a second
  enforcer of "no read token in Terraform", beside Guard 3, which stays. The ruling is the F25 row of
  `knowledge-base/project/specs/archive/20261221-170000-feat-one-shot-14326-factory-runner-build/decision-challenges.md`.

### A3 — D3 Runtime (CTO T2, F13, F20)

- **No registry, no image build (T2).** Cloud-init clones the public repository at a pinned 40-character commit and
  runs the runner with `docker run` of the digest-pinned base `mirror.gcr.io/library/node:24-trixie-slim`, with the
  checkout bind-mounted read-only and `node apps/factory-runner/src/main.ts` as the command. The default of
  `runner_base_image_digest` equals web-platform's Dockerfile digest (`sha256:83079001…2143`, Node v24.23.0), with a
  parity test. Either pin changing replaces the host (`terraform_data.runner_host_inputs`, `replace_triggered_by`).
- **Provenance (F20, amends T2): "integrity plus main ancestry".** Cloud-init fetches only `refs/heads/main`
  (`--filter=blob:none`, never a by-SHA fetch, which can return pull-request and fork objects) and fails closed
  unless the pin is an ancestor of the fetched main tip, `git rev-parse HEAD` equals the pin and the checkout is
  unmodified (`bootstrap.sh` `verify_provenance`). `runner-apply.sh` repeats the ancestry check, and a
  `runner-closed-sets.sh` row checks the committed `runner_commit_sha` in CI.
- **Measured on the pinned base, 2026-12-20:** `await import("node:sqlite")` prints no `ExperimentalWarning`, so the
  unit runs plain `node` with no `--disable-warning` flag.
- **Type-check toolchain (F13).** The runner borrows web-platform's locked TypeScript 5.9.3 and `@types/node` 22.19.15.
  The types lag the Node 24 runtime by one major; the runner `typecheck` script is a developer aid outside the
  required check, and the authority is `apps/factory-runner/test/node-runtime.test.sh`, which runs the service in
  the pinned image. The Worker type-check is a CI step.

### A5 — D5 Response signing and callbacks (CTO T5, T6, T8, F1, F9)

- **Response wire shape (T5).** A signed response carries only `x-soleur-signature` and a fresh `x-soleur-timestamp`.
  The Worker rebuilds the canonical input from its own request (method, path, nonce, `opKey`, `executionEpoch`) with
  direction `runner-to-worker-response`. Every signed body is JSON with a numeric `status` and the `opKey` (error
  bodies add `code`). `verifyCanonicalHmacResponse` checks the skew, the signature, `body.status` equal to the HTTP
  status and `body.opKey` equal to the request's, with no nonce store. A response signed for request A fails against
  request B.
- **Sink signing (T5).** The staging dispatch sink signs its `202`, so verification runs in `staging_sink` mode too.
- **Reconcile tenant field (T8).** The reconcile body carries `tenantIdHash`, never `tenantId`.
- **What an unsigned answer can do.** A missing or invalid signature on a signed dispatch status commits `failed` with
  `dispatch_response_signature_invalid`; on reconcile it is `probe_error`. An unsigned refusal (429, 503) can at most
  exhaust the retry budget into a terminal failure (`dispatch_runner_busy_exhausted`, `dispatch_retryable_upstream`),
  never a forged success. An unsigned 400 or 401 never yields `response_signature_invalid`.
- **Callback reason channel (T6).** An optional closed-enum `reason` (`timeout`, `runner_restart_aborted`,
  `stage_error`); `outcome` stays `succeeded` or `failed`, and `reason` with `succeeded` is a 400. `reason=timeout`
  maps to `timed_out` with terminal reason `stage_timeout`; the others map to `failed` with
  `stage_failed_<reason>`. Reconcile `found_completed` carries the same optional `reason`. Dispatch-side terminal
  reasons are `dispatch_<code>`. There is no `purge_aborted` callback.
- **Hashed callback identity (F1).** In `hetzner_tunnel` mode a callback carries `tenantIdHash` and `projectIdHash`,
  never the raw ids (a raw `tenantId` is refused 400). The Worker compares the hash with `sha256(run.tenantId)` and
  reads the tombstone by hash.
- **Dispatch mapping.** 429 honours `Retry-After`; the unsigned 503 codes retry at 15, 30, 60, 120 and 120 s; an edge
  502 maps to `reconcile_by_op_key` (F9: the origin may have committed the row and lost the `202`), and 530 stays
  terminal.

### A6 — D6 Nonces

- As designed. D6's "Host stage A2 will destroy the old host before creating the new one" is built as the
  delete-then-create replace sets of `runner-expected-sets.json` (`host-replace`, `generation-rotation`,
  `callback-rotation`). Before any plan that deletes or replaces the server or its volume attachment,
  `runner-apply.sh` requests a Hetzner shutdown and polls, with a bound, until the server is `off`, so the LUKS mapper
  and SQLite close before the volume moves.

### A7 — D7 State and restart (CTO F1, F2, F3, F4)

- `ops` also stores `project_id_hash` and `stage` (F1), so a restart callback can be signed and sent without a raw id.
- **Reconcile binding (F2).** `opKey` and `runId` bind exactly. A lower `(executionEpoch, stageAttempt)` in the reply
  gives `earlier_attempt_active`, which is retried in the `attempt_in_flight` loop and never committed; a higher one
  gives the terminal `reconcile_stale_epoch_rejected`; `not_found` echoes the request.
- **Fresh store (F3).** Reconcile keeps the `nonce_store_fresh` refusal; the Worker retries both unsigned 503 codes in
  its 15/30/60/120/120 s step loop before `probe_error`.
- **Wait timeout (F4).** In `hetzner_tunnel` mode a `waitForEvent` timeout runs one reconcile step before committing
  `timed_out`. A bound `found_completed` commits that outcome.
- The callback dedup key includes `stageAttempt`.
- **Reconcile `workspace` field (review fix DI-1).** Workspaces are per attempt: `workspaceDirFor` names the directory
  from `(opKey, executionEpoch, stageAttempt)`. So the reconcile `200` `workspace: present | absent` answers for the
  attempt the reply binds (the bound row, else the request's attempt), not for "any workspace of this opKey" as D5
  and its runbook precondition (iii) read. No Worker or runbook consumes the field today.

### A8 — D8 Storage

- The workspace root is a container tmpfs, `--tmpfs /workspaces:rw,noexec,nosuid,nodev,size=2g`. The container runs
  with `--memory 3g --memory-swap 3g`, and cloud-init disables swap on the host.
  [**Amended 2026-12-31 (#14503):** see the addendum of that date.]
- SQLite opens only when the `.luks-mapper` sentinel on the mount is a regular file, with `journal_mode=WAL`,
  `synchronous=FULL` and `secure_delete=ON`.

### A9 — D9 Tenant identifiers (CTO F21)

- `project_id` is stored only as `project_id_hash`, checked against the callback's `projectIdHash`.
- One shared validator in `contract/runner-wire.ts` refuses an `opKey`, `runId`, `projectId` or `stage` that fails the
  segment rule or the length cap, or that embeds the raw tenant id. The Worker and the runner both enforce it.

### A10 — D10 Purge (CTO T7, F6, F19)

- **Runner order.** (1) One transaction deletes the tenant's `ops` rows and writes `erased_tenants` with
  `INSERT ... ON CONFLICT(tenant_id_hash) DO UPDATE SET expires_ms = excluded.expires_ms WHERE
  erased_tenants.expires_ms <= :now`. (2) The tenant's running stages are aborted in the same tick. (3) Their
  workspaces are removed after the engines settle. (4) The signed `200` reports the real counts. **Supersedes**
  "`expires_at = max(existing, now + 30 d)`, so a retry refreshes it without resetting it": the first expiry stands
  and only an expired, unswept row is renewed (F19), so a retry can never extend the record past its 30-day purpose.
- **Worker (T7, as amended by F6 and F19).** `RunnerPurgeWorkflow`, deployed as Cloudflare workflow
  `soleur-factory-runner-purge-staging` (`cloudflare_workflow.runner_purge`, `jurisdiction = "eu"`, binding
  `RUNNER_PURGE_WORKFLOW`). The erase handler creates instance `purge-<tenantIdHash>` right after
  `installTenantTombstone`, whenever a runner purge config resolves, **regardless of dispatch mode** (F6 supersedes
  T7's "started only in `hetzner_tunnel` mode": a mode rollback leaves tenant hashes on the runner). An
  already-existing errored, terminated or unacknowledged instance is followed by `purge-<hash>-r<n>`, up to `-r5`.
  Instance params are exactly `{tenantIdHash, deadlineMs}` and every step result carries the hash only (F19). It
  retries from 30 s, doubling to a 30 min cap, inside the 23 h 30 min deadline, and stops once the tombstone is absent
  or expired. It writes the receipt `v1/erased-tenants/<tenantIdHash>.runner-receipt.json` under the existing
  `erased-tenants-30d` lifecycle rule (F19 supersedes T7's `erasure-receipts/<hash>/runner.json`), recording
  `runner-acknowledged` or `runner-unacknowledged`, and emits `runner_purge_acknowledged` or
  `runner_purge_unacknowledged` (also from its final catch).
- The path cannot run before #14327 binds the runner purge URL; its alert belongs to #14327's precondition (viii).
- **[Amended 2026-12-25 (#14460):** when a receipt may replace another one is in the
  [2026-12-25 addendum](#addendum--2026-12-25-14460-receipt-callback-cap-and-canonical-fields).**]**

### A11 — D11 Lifetime (CTO T14)

- The Worker refuses, never clamps, a `timeoutMs` above `MAX_HETZNER_TUNNEL_STAGE_TIMEOUT_MS = 82_800_000` in
  `hetzner_tunnel` mode, at ingress and again in the Workflow, with reason `timeout_ms_exceeds_hetzner_tunnel_cap`.
  `staging_sink` keeps the 24 h bound. This lands in the build PR, before the enabling PR.
- The runner also refuses a `timeoutMs` below its 120 s floor. A `running` row older than 23 h 30 min is completed
  `failed` with reason `timeout` and loses its workspace. Nonce rows are deleted once `max(seen, ts) + 600 s` is
  strictly past.

### A12 — D12 Logs

- The runner host emits exactly six `SyslogIdentifier` values, the same set as Vector's allowlist, checked both ways in
  `host.test.sh`: `factory-runner` (the container, through the journald log driver tag), `cloudflared`,
  `factory-runner-luks`, `factory-runner-secrets`, `factory-runner-boot` and `factory-runner-heartbeat`.
- Vector 0.43.1 is installed by `bootstrap.sh` from the upstream musl tarball, pinned by version and sha256 (not a
  `.deb`), and runs as `factory-runner-vector.service` under its own user. It ships to the per-source ingest host of
  the dedicated source `soleur-factory-runner-stg` with `BETTERSTACK_INGEST_TOKEN`. `vector.toml` passed `vector
  validate` on 0.43.1, and its scrub program was run against the credential-shape fixtures (2026-12-20).
- journald: `Storage=volatile`, `RuntimeMaxUse=64M`, `MaxRetentionSec=7day`, as designed.
- **PID-1 rows (review fix PR-01, PR-06).** Besides the six identifiers, Vector's journald source has a second
  include arm, `include_matches.UNIT`, equal to every `.service` file under `apps/factory-runner/host/`. It admits rows
  PID 1 writes about those units under the `systemd` identifier ("Dependency failed", "Failed to start", "Failed
  with result"), which no runner identifier carries. A filter transform then drops `systemd`-identifier rows at
  PRIORITY 6 or above (the routine Starting, Started, Deactivated and Consumed rows), so the failure rows (PRIORITY
  3-4) ship and the 60 s heartbeat oneshot's lifecycle noise does not. The allowlist carries the unit as the field
  `unit`. Query shape for these rows: `syslog_identifier = 'systemd' AND unit LIKE 'factory-runner%'`. The filter
  transform was added after the `vector validate` run above and has not been run under Vector; `host.test.sh` pins
  its wiring and threshold.
- **Correction (2026-12-20, review fix PR-10) to the bullet above.** "The failure rows (PRIORITY 3-4)" understates
  what ships. The filter keeps every `systemd`-identifier row at PRIORITY 0-5. Within that, "Failed to start" is 3
  (err), "Dependency failed" and "Failed with result" are 4 (warning), and "Main process exited ... FAILURE" is 5
  (NOTICE). That is wider than `apps/web-platform/infra/vector.toml`, which admits PID-1 rows at 3-4 (Source 1) plus
  0-2 (Source 2) and drops NOTICE. It is not "the same window". Narrowing the runner filter to `>= 5` to match would
  lose the "Main process exited" row. The `vector.toml` comment above the filter now says this.

### A14 — D14 Infra shape (CTO T11, T12, T15, T17, F5, F5r, F11, F14, F15, F17, F18, F22, F23, F24)

- **Variables (T15).** `runner_stage` (`none`, `access`, `host`, `tunnel_up`; default `none`) gates the staged
  resources; `runner_enabled` (default `false`) alone gates the unstaged ones, so lowering the stage to `none` never
  meets `prevent_destroy`. `runner_location` (`hel1`, `fsn1`, `nbg1`; default `hel1`), `runner_server_type` (`cx23`,
  with `cpx12` allowed), `runner_commit_sha`, `runner_base_image_digest`, `runner_betterstack_ingest_host` and
  `runner_secret_generation` complete the set.
  [**Amended 2026-12-31 (#14503):** see the addendum of that date.]
  **`factory_dispatch_mode` is not added**: #14327 owns Apply B.
- **Committed stage (F11, F24).** `runner.auto.tfvars` assigns exactly eight non-secret names. `runner-apply.sh`
  fetches `origin/main` and refuses unless the file equals main's, so every stage transition, rollback step and pin
  bump lands through a reviewed PR before its apply.
- **One apply path (F24).** From A1 on, every apply of the root runs through `runner-apply.sh <set>`, and every apply
  that is not a runner stage step uses the `steady` set, which admits no change to any runner-owned address. Bare
  `factory_tf apply` is retired. `runner-plan-shape.sh` compares each saved plan with one committed set of
  `runner-expected-sets.json` (Guard 1): `none` (Apply 0), `access` (A1), `host` (A2), `tunnel_up` (A3), `steady`,
  `host-replace`, `generation-rotation`, `callback-rotation` and the three rollback steps. [**Added 2026-12-26
  (#14450):** `token-rotation`, see the 2026-12-26 addendum.]
- **Stage contents as built.** Apply 0 updates both Worker bundles and creates `cloudflare_workflow.runner_purge` and
  `terraform_data.runner_guard[0]`. A1 creates the Access application, policy and service token,
  `random_password.runner_dispatch_hmac_secret` and its three Worker-side copies, plus the unstaged Doppler project and
  `stg` environment, `random_password.runner_luks_key` with `RUNNER_LUKS_KEY`, and `hcloud_volume.factory_runner_state`;
  `create-betterstack-source.sh` then runs. A2 creates the server, the zero-rule firewall, the volume attachment, the
  tunnel secret, the tunnel and its config, the DNS record and `terraform_data.runner_host_inputs`. A3 writes three
  secrets into `soleur-factory-runner/stg`: `TUNNEL_TOKEN`, `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` and
  `CALLBACK_HMAC_SECRET`.
- **Worker origin (T17(d), F22).** `WORKER_ORIGIN` is not a secret: it is templated into `runner-cloud-init.yml`
  inside the keyless-render hash, and `config.ts` accepts only the host
  `soleur-factory-orchestrator-staging.soleur.workers.dev`. A Doppler writer therefore cannot redirect signed
  callbacks.
- **A3 secret wait (T17(a)).** Two root fetch units poll the Doppler download API every 60 s with curl (TLS 1.3 only):
  `factory-runner-secrets-base.service` for `BETTERSTACK_INGEST_TOKEN` and `BETTERSTACK_HEARTBEAT_URL`, then
  `factory-runner-secrets.service` for the three A3 secrets. Each round ships a wait marker; only a complete, healthy
  set latches.
- **Container and network (T17(b) wording corrected by F14).** Supersedes T17(b)'s "listener on `127.0.0.1`": the
  listener is on `0.0.0.0` inside the container's own network namespace on a dedicated bridge network
  (`factory-runner`), published only on host `127.0.0.1:8787`, which cloudflared dials; never `--network host`. Flags:
  `--read-only --cap-drop ALL --security-opt no-new-privileges --user 10001:10001 --pids-limit 256 --memory 3g`.
  [**Amended 2026-12-31 (#14503):** see the addendum of that date.] A
  dedicated nftables `table inet factory_runner`, loaded `Before=docker.service`, accepts metadata-endpoint
  (`169.254.169.254`) output for uid 0 only and drops the rest, and drops forwarded traffic to it; it never uses
  `flush ruleset`. Docker releases before 28.0 let L2 neighbours reach ports published on `127.0.0.1` (moby #45610);
  the zero-rule `hcloud_firewall` and Hetzner's routed /32 networking mitigate that. The host installs the Ubuntu
  24.04 archive `docker.io`, not version-pinned; its installed version is not yet measured (no host exists) and is
  read at the first attended boot.
- **Secrets (T17(c)).** HMAC secrets are 48-character `random_password` values; the runner refuses any under 32 bytes
  and refuses equal secrets.
- **Origin Access (T11).** Per-ingress `origin_request = { access = { required = true, team_name, aud_tag } }` in
  attribute form (the block form fails validate on provider v5.30.0). `runner-access-jwt-probe.sh` is verification
  item (a) after A3; a failed probe rolls back A3 and files application-level validation as a tracked issue.
  cloudflared 2026.10.4 is pinned by version and sha256, runs as the unprivileged `cloudflared` user with
  `TimeoutStartSec=60` and `TUNNEL_POST_QUANTUM=true`, and serves `/ready` on `--metrics 127.0.0.1:20241`.
- **Host units.** Ten unit files: `factory-runner-nftables.service`, `factory-runner-secrets-base.service`,
  `factory-runner-secrets.service`, `factory-runner-luks.service`, `factory-runner.service`,
  `factory-runner-cloudflared.service`, `factory-runner-vector.service`, `factory-runner-heartbeat.service`,
  `factory-runner-heartbeat.timer` and `factory-runner-start.service`. Three were added during the build beyond the
  plan's list: the nftables loader (F14), the Vector unit, and `factory-runner-start.service`, which drives every boot
  after the first (cloud-init runs `bootstrap.sh` once). Six units run as root (nftables, the two secret fetchers,
  LUKS, the container launcher, which needs the Docker socket, and the start unit); cloudflared, Vector and the
  heartbeat run as their own non-root users.
- **Heartbeat (F17, F18, F23).** `factory-runner-heartbeat.timer` (`OnUnitActiveSec=60`) pings
  `BETTERSTACK_HEARTBEAT_URL` only when the runner `/health` is ok and cloudflared `/ready` answers 200; the Better
  Stack heartbeat uses a 60 s period and 180 s grace. The heartbeat `soleur-factory-runner-stg` is Terraform-owned in
  `apps/web-platform/infra` (`betteruptime_heartbeat.factory_runner_stg`, created paused with its
  `heartbeat-manifest.ts` row by a separate PR that lands before A1); `create-betterstack-source.sh` only finds it.
  cloudflared's `/ready` answer before its first edge connection was not measured (no binary in the build
  environment); it is recorded at the first attended boot.
- **Better Stack source (T12).** The log source is found or created by `create-betterstack-source.sh` after A1, not by
  Terraform (the `logtail_source` resource does not mark the ingest token sensitive; ADR-198 addendum, #13341). It
  writes `BETTERSTACK_INGEST_TOKEN` and `BETTERSTACK_HEARTBEAT_URL` into `soleur-factory-runner/stg` over stdin and
  prints only the source id, ingest host, table identifier and heartbeat id.
- **Alerts (F15, F16).** This PR creates no alert. A post-A1 PR adds both log alerts (`callback_abandoned` count >= 1;
  fewer than 1 `runner_heartbeat` row in 15 min) to `apps/web-platform/infra/betterstack-logs-alerts.tf`, keyed by a
  committed source-id local, and commits the runner table constant in `runner-observability-probe.sh`. This
  supersedes the E11 script-created alert, so no ADR-218 departure remains.
- **Rotation (F5, F5r).** Secret rotation is a host replace driven by `runner_secret_generation`, which feeds only
  `random_password.runner_dispatch_hmac_secret` and `terraform_data.runner_host_inputs`. The callback secret rotates
  with `-replace=random_password.callback_hmac_secret` in the same attended host-stage apply as a generation bump,
  under the `callback-rotation` set, so the Worker binding, both Doppler copies and the host move in one plan.
- **Decommission.** `runner-decommission-offtf.sh` pauses the heartbeat, deletes the Better Stack source and revokes
  every read token; the Terraform half is two applies of committed diffs (first `delete_protection = false` on the
  volume, then `prevent_destroy` removed and `runner_enabled = false`). It is due within 30 days of a host removal
  that no host replaces (D11).
- **Root closure (review fix, `infra/tests/runner-closed-sets.sh`).** The guard closes the whole ADR-344 orchestrator
  root `apps/factory-orchestrator/infra/`, not only the runner files: it refuses any `module` block (runner-related or
  not), any `*.tf.json` file, any `hcloud_*` resource or data source outside `runner-*.tf`, and any reference to a
  runner-owned address or the `"soleur-factory-runner"` literal outside `runner-*.tf`. At run time,
  `runner-plan-shape.sh` judges a `steady` plan by value, not by HCL spelling: it refuses a row with no `.type`, any
  module-scoped row, any `hcloud_*` row, any `doppler_*` row whose project is the runner project, and any `doppler_*`
  row outside the runner-owned set whose project is unknown at plan time.
- **Correction (2026-12-20, review fix PR-10) to the Root closure bullet.** The list above leaves out three things
  `runner-closed-sets.sh` does (its `scan_root` docstring lists them):
  - **One allowed literal line.** The `"soleur-factory-runner"` literal refusal has one exception, the line
    `runner_purge_workflow_name = "soleur-factory-runner-purge-staging"` (`PROJECT_PREFIX_ALLOW`). The guard also
    checks that this line exists exactly once, so a stale allowlist fails.
  - **Heredocs.** Any heredoc anywhere in the root is refused. The comment stripper works line by line and cannot see
    inside one (SB-5).
  - **Override files.** Any `override.tf` or `*_override.tf` in the root is refused, as `*.tf.json` is. Terraform
    merges an override file into the root, and the guard does not model the merge.
- **Addendum (2026-12-21, review rounds 3-4 class fix) to the Root closure bullet.** The run-time sentence of the Root
  closure bullet ("At run time, `runner-plan-shape.sh` judges a `steady` plan by value ...") is **superseded**. It
  describes the round-2 set only. The guard model is now:
  - **`steady` is bound to the plan.** Each rule below applies to `steady` only. The exact-compare sets do not use
    them.
    - **Type allowlist.** A row outside `runner_owned` is admitted only when its `.type` is in `NONRUNNER_TYPES`.
      That list is exactly the resource types the non-runner root files declare. `runner-scripts.test.sh` derives it
      from the tree and fails on drift. `terraform_data`, `null_resource`, `doppler_service_account*` and any new
      type are refused. This is an evolution constraint on the whole ADR-344 root: a new non-runner resource type
      means a co-edit of `runner-plan-shape.sh` in the same PR.
    - **Deep-value refusal.** Every string leaf of `.change.before` and `.change.after` of a row outside
      `runner_owned` is walked. A leaf matching `factory[-_.]?runner` (any case) is refused unless its exact
      `(address, path, value)` triple is in `DEEP_ALLOW`. An object key that matches is always refused. A value
      that is unknown at plan time is left to the type allowlist and the static window.
    - **Provisioners.** The plan must carry `configuration.root_module`. No resource in it, and none in any module
      call, may carry provisioners.
    - **Forget.** A `runner_owned` row is refused for every action, `forget` included. The obligation
      `cloudflare_workflow.runner_purge` admits only `update` or `create`. Its delete, replace and `forget` are
      refused.
  - **The static window confines the non-runner root files to an allowlisted subset.** This is
    `infra/tests/runner-closed-sets.sh`, and it covers what the plan cannot attribute. It allows:
    - data-source types from an allowlist, and `required_providers` from an allowlist, each with a drift row against
      the real tree;
    - provider blocks that reference only their pinned variables;
    - no reference to any address or name that a `runner-*.tf` file defines (resource, data, local, var, module);
    - no `factory[-_.]?runner` substring (any case) outside the exact allowlisted lines.

    Plan-time execution is refused in every root `*.tf`: `provisioner` and `connection` blocks, `local-exec` and
    `remote-exec` text, and `data "external"` and `data "http"`.
  - **Census threat model.** The `runner-scripts.test.sh` request census (static leg, recorder and coverage) is
    scoped to accidental regression: a well-meant edit that adds a request outside `lib/runner-http.sh`. Residual
    R-census: a deliberate bypass (python sockets, `/dev/tcp`, `openssl s_client`, `nc`/`socat`, a client name built
    by string assembly) is outside that model. Only the cheap `/dev/tcp`, `/dev/udp` and `openssl s_client` text
    refusals are kept for it.
  - **Outputs residual.** `outputs.tf` stays exempt from the runner-name confinement, through exact
    `RUNNER_SUBSTR_ALLOW` lines. No root reads these outputs (ESC-3).
  - **Hand-off to Apply B (#14327) (ARE-2).** Apply B adds `FACTORY_RUNNER_*` bindings and the runner tunnel URL to
    `cloudflare_workers_script.factory_orchestrator`. Those binding names and the runner hostname match the
    deep-value rule. So Apply B, and every later Worker deploy that carries those values in `.change.before` or
    `.change.after`, is refused under `steady` unless the same PR extends `DEEP_ALLOW` with the exact triples. The
    same PR must also lift the runner-name confinement for `worker.tf` in `runner-closed-sets.sh` for those lines.
    This fails closed by design. A rename of `local.runner_purge_workflow_name` likewise needs its `DEEP_ALLOW`
    triple updated in the same PR.

### A-Legal — Legal row and Legal posture (CLO ruling)

- No `docs/legal/*` or `plugins/soleur/docs/pages/legal/*` file changes in PR #14442. The Privacy Policy §5.14, §5.7
  and `docs/legal/sub-processors.md` runner disclosure is deferred into the PA-42 lockstep publication at production
  authorization (CLO Ruling L1), tracked by a deferral issue filed with PR #14442.
- `knowledge-base/legal/article-30-register.md` PA-42 carries dated brackets on the scope note and limbs (d), (f) and
  (g), and `knowledge-base/legal/compliance-posture.md` carries one Notes sentence on the Hetzner row, each worded "on
  the merge of PR #14442". The Better Stack entity is corrected inside PA-42 (d) only; the other `Better Stack s.r.o.`
  leftovers in the register go to one deferral issue.

### A-Matrix — Obligation matrix status (2026-12-20)

The as-built status of each Obligation-matrix row. The 2026-12-18 column repeats the design-time cell.

| Decision | Side | 2026-12-18 | 2026-12-20 (PR #14442) |
|---|---|---|---|
| D1 Engine | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D3 Runtime | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D4 HMAC module | Worker | PLANNED | built 2026-12-20 (PR #14442) |
| D4 HMAC module | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D5 Response signing | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D5 Response signing | Worker | PLANNED | built 2026-12-20 (PR #14442) |
| D6 Nonces | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D6 Nonces | Worker | PLANNED | built 2026-12-20 (PR #14442) |
| D7 State | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D7 State | Worker | PLANNED | built 2026-12-20 (PR #14442) |
| D8 Storage | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D10 Purge | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D10 Purge | Worker | PLANNED | built 2026-12-20 (PR #14442) |
| D11 Lifetime | runner | PLANNED | built 2026-12-20 (PR #14442) |
| D11 Lifetime | Worker | PLANNED | built 2026-12-20 (PR #14442) |
| Dispatch mapping | Worker | PLANNED | built 2026-12-20 (PR #14442) |
| `dispatchMode` on `/health` | Worker | PLANNED (#14327, CTO F4b, or the #14326 build PR if it lands first) | PLANNED (#14327, CTO F4b, or the #14326 build PR if it lands first); built 2026-12-20 in PR #14442 (CTO T13) |
| D12 Logs | infra | PLANNED | built 2026-12-20 (PR #14442) |
| D14 Infra | infra | PLANNED | built 2026-12-20 (PR #14442) |
| D14 Access | infra | PLANNED | built 2026-12-20 (PR #14442) |
| D2 Worker Doppler wording | infra | PLANNED | built 2026-12-20 in PR #14442: wording corrected, the branch config kept (CTO T10) |
| Posture | infra | PLANNED | built 2026-12-20 (PR #14442) |
| Legal | infra | PLANNED | superseded 2026-12-20: the Article 30 PA-42 and compliance-posture edits are built in PR #14442, the Privacy Policy §5.14 disclosure is deferred (CLO, Addendum A-Legal) |

§"PLANNED, not built", "Build items: see Obligation matrix." [**Superseded 2026-12-20 (#14326):** the build items are built by PR #14442 and not provisioned. The production-authorization gates listed in that section stay open: PR #14442 clears none of them.]

### A-Cred — Credential inventory additions

| Credential | Held by | Read by | Rotation and revoke path |
|---|---|---|---|
| `BETTERSTACK_HEARTBEAT_URL` | runner Doppler project | `heartbeat.sh` | rotate the heartbeat URL in Better Stack (web-root Terraform), then re-run `create-betterstack-source.sh` |
| `HCLOUD_TOKEN_FACTORY` (project-scoped Hetzner token) | Doppler `soleur-infra-privileged/prd` (operator hold 1) | Terraform and `runner-apply.sh` at apply time | rotate in the Hetzner console project (no API); a holder can boot the host into rescue mode and read the metadata `user_data`, which carries the read token |
| `CF_API_TOKEN_DNS_EDIT` (second consumer) | Doppler `soleur/prd_terraform` | the `cloudflare.dns` alias at apply time | per `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md` |
| Hetzner emailed root password | Hetzner account email | nobody | inert: password SSH is off, root login is disabled and `ssh.service` is masked by cloud-init |

Row 5 (LUKS key) is a Terraform `random_password.runner_luks_key` with its `doppler_secret.runner_luks_key`
(`RUNNER_LUKS_KEY`), both `prevent_destroy`, so the key is also in Terraform state.

Amendments to the 2026-12-18 credential rows (the rows above keep their design-time text):

- Row 2 (config-scoped Doppler read token): [**Amended 2026-12-20 (CTO T1 and its order refinement):** minted outside Terraform by `apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh mint` inside the attended `runner-apply.sh` host-stage apply, templated into `user_data` (a hash in state on the pinned hcloud 1.63.0 provider), read by `secrets-fetch.sh` (root) from the metadata endpoint; the old tokens are revoked with `--revoke-others` only after the new host's first `runner_heartbeat` line; the R-compromise revoke is `--revoke-all`.]
- Row 6 (Better Stack source token): [**Amended 2026-12-20 (CTO T12):** stored as `BETTERSTACK_INGEST_TOKEN` in `soleur-factory-runner/stg` by `create-betterstack-source.sh` (value on stdin, never argv), beside `BETTERSTACK_HEARTBEAT_URL`; not a Terraform resource]
- Row 7 (GHCR pull token (only if the image is private)): [**Superseded 2026-12-20 (CTO T2): this credential does not exist.** No image is built or pulled from GHCR; the host pulls the public digest-pinned base from `mirror.gcr.io` with no credential. The row stays only as the record of the 2026-12-18 design.]

### Measurements recorded by the build (2026-12-20)

- TLS 1.3-only handshakes from a workstation (curl 8.23.0, OpenSSL 4.1.1) to `api.doppler.com`,
  `uptime.betterstack.com`, a `*.eu-fsn-3.betterstackdata.com` ingest host and `mirror.gcr.io` all succeeded, each
  negotiating `X25519MLKEM768`. The host's own curl (Ubuntu 24.04, OpenSSL 3.0) offers no ML-KEM group, so the
  host-egress ledger rows stay `classical-exception` until the post-A3 probe.
- Not measured: cloudflared `/ready` before connection (A14); the installed `docker.io` version (A14); the negotiated
  group of the first live callback (ledger exception, #14327).

## Addendum — 2026-12-21b (#14442): round 5 guard model

The CTO ruled on 2026-12-21: option 2, amended. This addendum records that ruling. It supersedes the parts of the
"Addendum (2026-12-21, review rounds 3-4 class fix)" bullet under A14 that it names. The rest of that bullet stands.

- **The load-bearing control is `steady`'s binding to the plan** (`scripts/runner-plan-shape.sh`).
  - It walks the configuration `.references[]` of every non-runner resource, `count`, `for_each`, nested block,
    output, module call and `provider_config`. It refuses any reference to a name that a `runner-*.tf` file defines.
  - On a non-runner resource type that carries a hostname or domain, it refuses a hostname or domain attribute that is
    unknown at plan time (`after_unknown`). An exact-address allowlist is added only if a fixture needs one.
  - The round-3 rules stay: the type allowlist, the deep-value refusal, the provisioner refusal and the `forget` rule.
- **Outputs rule changed.** `steady` now refuses an output that references a runner-defined name. This replaces the
  "Outputs residual" sub-bullet of the round 3-4 addendum for references. The static window's `RUNNER_SUBSTR_ALLOW`
  lines for `outputs.tf` are unchanged.
- **The static window is defense in depth** (`infra/tests/runner-closed-sets.sh`). It is not the boundary.
  - The reference check and the runner-substring check run on text with comments stripped and whitespace collapsed
    around `.` and `[`. A reference split by a comment or by whitespace is still seen.
  - File-reading functions and `/proc` text are refused in every root `*.tf`. Four measured calls are allowed by exact
    canonical text and count in `FILE_CALL_ALLOW` (`filesha256` in worker.tf and dispatch-sink.tf, `templatefile` in
    runner-host.tf), and the two path locals they read are pinned in `FILE_PATH_LOCAL_ALLOW`. A provider attribute that
    reads a file (for example `content_file`) is not a function call; a non-literal path there is inside R-confinement.
  - The full comment-stripped bodies of the `provider`, `terraform`, `backend` and `required_providers` blocks are
    pinned. A new attribute in any of them is a visible edit to the guard.
  - The round-4 rules stay: `.terraform.lock.hcl` must hold exactly the providers in `REQUIRED_PROVIDERS_ALLOW`; data
    types come from `NONRUNNER_DATA_TYPES` (empty); resource providers come from `NONRUNNER_RESOURCE_PROVIDERS`;
    `provider =` meta-arguments are refused (`NONRUNNER_PROVIDER_META` is empty); `module`, heredoc, `*override.tf`
    and `*.tf.json` are refused root-wide; block kinds in non-runner files come from `NON_RUNNER_KINDS` (`check` and
    `ephemeral` are refused).
  - **Co-edit points (ARC-3).** Every allowlist in R1r is a co-edit point for a future Worker PR. One new provider means
    editing `REQUIRED_PROVIDERS_ALLOW`, the lock file, `NONRUNNER_RESOURCE_PROVIDERS`, `PINNED_BLOCKS` and the
    plan-shape `NONRUNNER_TYPES` in the same PR. An inline script or policy JSON written as a heredoc is refused.
- **Threat model: accidental regression**, as for R-census. The guards catch a well-meant edit that widens what the
  non-runner root can reach. They do not claim to stop a deliberate, obfuscated edit.
- **Residual R-confinement.** A deliberate, obfuscated `.tf` edit can read any credential the terraform process
  holds: the AWS state keys, the Supabase service-role key, and the Cloudflare and Doppler tokens. The boundary is a
  reviewed PR plus an attended credentialed plan through `runner-apply.sh`. CI does not run a credentialed plan of this
  root: `.pr-plan-skip` keeps it out of the `infra-validation.yml` plan matrix, and that workflow runs only
  `terraform init -backend=false` and `terraform validate`, with no credentials.
- **Deferred: root split and stage-scoped `TF_VAR` exports.** Filed as #14500. Trigger: before any automated
  (non-attended) credentialed plan or apply of this root.
- **Dissent condition.** Flip to a separate root (option 3) before A1 if a well-meant edit passes the guards above, or
  if an unattended credentialed plan of this root exists.
- **Apply B (#14327) (ARC-2).** Apply B, and any later PR, that adds a `worker.tf` reference to a runner-defined value
  must add it to BOTH guards' allowlists in the same PR: the `steady` configuration-reference check in
  `runner-plan-shape.sh` and the static reference check in `runner-closed-sets.sh`. This is in addition to the
  `DEEP_ALLOW` and runner-name lines the round 3-4 hand-off already requires.
- **Other residuals.** The remaining round 5 P2 and P3 findings are filed as #14501. That includes ARC-1, the DNS
  preflight for the runbook's revert-worker step.

## Addendum — 2026-12-22 (#14501): guard corrections and the apply wrapper

This addendum corrects two claims of the 2026-12-21b addendum and records what the apply wrapper now enforces. The CTO
rulings D1 to D10 are in
`knowledge-base/project/specs/archive/20261223-150712-feat-one-shot-14501-runner-guards-apply-wrapper/decision-challenges.md`. The threat model
stays accidental regression.

- **Properties that rest on the static window alone (CV-P2-2).** The 2026-12-21b addendum calls the static window
  "defense in depth" and "not the boundary". That overstates `steady` for four constructs. `steady` reads the plan's
  `.references[]`, and a runner name reached through one of these does not appear there:
  - a `locals` body;
  - a variable `validation` block;
  - an `import` block;
  - a `dynamic` block. Terraform 1.10.5 lists none of its references in `show -json`.

  For these four, `infra/tests/runner-closed-sets.sh` and the nested-block rule of `infra/main.test.sh` are the only
  automated control. The nested-block rule already refused `dynamic` in a non-runner file; a test row now pins that.
- **Namespaced calls (CV-P2-1).** The 2026-12-21b addendum says that file-reading functions are refused in every root
  `*.tf`. That was false for the `core::` spellings until this PR: Terraform evaluates `core::file(...)` and
  `core::templatefile(...)`, and the window did not see them. The call rule now refuses every namespaced spelling. The
  four allowed calls are unchanged.
- **The confinement list (ARC-3).** The round-4 rules of the 2026-12-21b addendum stand: the lock file, `provider =`,
  `module`, heredoc and override files. The list also holds the `dynamic` refusal in non-runner files and the namespaced
  calls above. The window also refuses `ephemeral` variables and write-only (`*_wo`) arguments, because the credential
  check below reads the saved plan and a plan does not store those values.
- **Two more window rules (D9).** In the runner file, the window refuses the `dynamic` forms of the blocks it already
  refuses as plain blocks: the firewall's `rule` and `apply_to`, and the server's `network`. In `runner-cloud-init.yml` it
  refuses every interpolation except the six known names: `runner_commit_sha`, `runner_base_image_digest`,
  `worker_origin`, `betterstack_ingest_host`, `state_volume_id` and `runner_doppler_read_token`. Comments are included,
  because `templatefile` evaluates them.
- **The wrapper's gates.** `infra/scripts/runner-apply.sh` refuses unless `apps/factory-orchestrator` is byte for byte
  what `origin/main` holds, with no untracked or ignored file except `infra/.terraform/`. It runs the static window
  before it plans or applies. A saved plan is bound to the app tree it was made from. These are the two conditions under
  which the root split of #14500 was deferred.
- **The state backend and the CLI configuration (D9).** The tree check lets `infra/.terraform/` through, and Terraform
  uses the backend saved there. The check therefore compares the saved type, bucket, key and endpoint with the backend
  block in `main.tf`, and refuses a difference. Terraform ignores `~/.terraformrc`, which could replace a locked provider.
- **The credential rule.** One function, `set_creds` in `runner-apply.sh`, decides which credential each set hands to
  `terraform plan`. Read the matrix there. A set gets only what its committed stage needs, with one exception:
  `rollback-host-to-access` gets the DNS token at stage `access`, because it still deletes the DNS record that is in
  state. `apply`, `show` and `output` get the AWS state keys only. Before the host is touched, the wrapper checks that
  the saved plan holds the current credential values. The two Supabase values are only checked for presence, because
  `apply` does not read them again. After a rotation of the `soleur/dev` key, re-plan.
- **Token revoke after a failed apply (D8).** This replaces the sentence in "A2 — D2 Isolation" that an `EXIT` trap
  revokes the new slug on any failure before the apply succeeds. The wrapper revokes the minted read token by itself only
  while the apply has not started. After that, a server may exist that was created with this token, and the token may be
  the host's only key to its secrets. An unused staging read token costs less than a dead host. The wrapper then keeps
  the token, says to stop, and names the revoke command for the case that no server from this run exists. After a
  signal, the wrapper waits for the running command before it cleans up; Ctrl-C also reaches Terraform, which then stops
  early. HUP is ignored during the apply. A plan that a killed run already used is refused, because
  that run may have left a server that holds its token.
- **Rotation sets (D10).** `generation-rotation` and `callback-rotation` are refused unless the committed stage is
  `tunnel_up`, because they update secrets that exist only there. `host-replace` runs at `host` and `tunnel_up`.
  [**Added 2026-12-26 (#14450):** `token-rotation` is a further set, see the 2026-12-26 addendum.]
- **#14500.** The stage-scoped exports half is done. The root split keeps its trigger and its dissent condition.
- **`revert-worker` (ARC-1)** is now a committed set, so the runbook's post-A1 Worker revert has a Guard 1 row and a DNS
  preflight rule. The plan-shape allowlist edits (`OBLIGATIONS`, `DEEP_ALLOW`) stay in the revert PR.

**Known limits.**

- `show`, `output` and `apply` with only the AWS keys are untested against the s3 backend until Apply 0. If one of them
  fails on credentials, it gets the credentials of `plan` (dissents of D3 and D5).
- That `apply` needs no provider variable was measured on 2026-12-22 with Terraform 1.10.5 and 1.17.3 and the hcloud
  provider 1.63.0 against a loopback server. Applying a saved plan with the variable unset sends the planned token.
- The security gain on `apply` is small, because the plan file holds the same values in the 0700 tmpfs directory.
- An edit between the last tree check and Terraform's read of the file is not caught.

## Addendum — 2026-12-25 (#14460): receipt, callback cap and canonical fields

- **Amends A10 (D10 Purge): the receipt.** `lastAt` is the start of the last purge attempt. An acknowledged receipt
  stands within its erasure cycle, that is, while the tombstone's `erasedAtIso <= lastAt`. An acknowledgement of a purge
  that started before the erase that the receipt write reads is not stored as an acknowledgement. Unless the receipt of
  the current cycle is already acknowledged, the instance purges again within its deadline. The event has reason
  `acknowledged_before_erase` if the instance reaches the deadline directly after such an attempt; later failures give
  their own reason. An erase that lands after the tombstone read is not covered: compare `lastAt` with `erasedAtIso`.
  [**Corrected 2026-12-26 (#14460):** this sentence said that such an acknowledgement is always stored as
  `runner-unacknowledged`; the retry is new, see the 2026-12-26 addendum.] Without a readable tombstone or receipt the new write wins, because losing an
  acknowledgement is safe and hiding an unacknowledged erase is not. Receipt writes are conditional on the etag that was
  read. A refused one emits `runner_purge_receipt_conflict`, and the Workflow step retries and reads again.
  `runner_purge_unacknowledged` can therefore fire while the receipt reads `runner-acknowledged`; its `storedResult`,
  when present, says what the receipt reads. A purge that started before the current erase never replaces a receipt of the
  current cycle. The condition covers the receipt, not the tombstone, so an erase that lands during the write can leave an
  older acknowledgement: a reader counts a receipt only if its `lastAt` is not before the tombstone's `erasedAtIso`.
- **Amends A5 (D5 callbacks): the send cap.** At most 8 callback sends run at once (`CALLBACK_MAX_IN_FLIGHT`, twice the
  admission cap), shared by all tenants, in arrival order. A backoff wait and a terminal cleanup hold no slot. The
  escalation of the backoff past 60 s counts from stage completion, so a restart does not start a new 15-minute window
  of fast retries. `callback_abandoned` with reason `deadline_passed_unsent` means that this delivery sent nothing; one
  before a restart may have. `deadline_passed` also covers a deadline that a restart found already passed.
- **Amends D4 (HMAC module): canonical fields and vectors.** The verifier refuses control characters and separators in
  method, path and domain, as it already did in nonce, op key and epoch. `direction` is a literal of the caller and is
  not checked. The shared fixture has 18 vectors, 10 with `credentialGrade: false` and 8 with `true`. This corrects "8
  primitive vectors plus 9 credential-grade vectors" in the 2026-12-20 addendum: the file held 10 and 7 before this
  change. web-platform's test is a third consumer of the file. It reads the vectors only and imports no contract code.

**Known limit.** The conditional R2 write is untested against live R2 until the first erase after #14327 binds the
runner purge URL; Apply 0 does not exercise it. The cutover runbook (§6 item 6) then erases one staging tenant
twice: one write creates the receipt, one replaces it. That R2 refuses a condition that does not hold stays untested.

## Addendum — 2026-12-26 (#14450, #14460, #14501): token rotation, purge retry and result file

Built, not applied. The CTO rulings D1 to D15 are in the spec's `decision-challenges.md`, the offline evidence in its
`item-3-evidence.md` (`knowledge-base/project/specs/feat-one-shot-14450-runner-access-token-rotation/`, later archived).

- **Amends A14 (D14 Infra shape): the set `token-rotation`.** It holds exactly two updates:
  `cloudflare_zero_trust_access_service_token.factory_runner[0]` and
  `doppler_secret.runner_worker_access_client_secret[0]`. It runs at the stages `access`, `host` and `tunnel_up`.
  `runner-plan-shape.sh` admits it only when `client_secret_version` rises, because removing the attributes plans the
  same two rows, and only when no other attribute of the two rows changes, because the change list shows addresses and
  actions only. No other set may update the token: only this one checks the secret after its apply. From #14327 on the
  Worker script joins the set, because its new binding reads the secret.
- **No version attribute at A1.** `runner-access.tf` sets neither `client_secret_version` nor
  `previous_client_secret_expires_at`: the provider refuses one without the other, and a first token has no previous
  secret. The first bump adds both as literals. This departs from the text of #14450, which asked for a literal 1.
- **What was measured offline** (Cloudflare provider 5.30.0, Doppler provider 1.24.0, Terraform 1.10.5 and 1.17.3, a
  local stand-in of both APIs): a bump makes `client_secret` unknown at plan time, so one plan holds both rows and one
  apply writes both.
- **Success of the apply is no evidence.** If the API answers without the new secret, Terraform keeps the old one in the
  state and in Doppler, reports success, and the next plan is clean. `runner-apply.sh` therefore compares the state with
  the reviewed plan after the apply, and also refuses a token that is disabled or expired.
- **Rejected for now: a set that replaces the token.** A replacement changes the client id as well and has no overlap for
  the holders. Trigger: the rehearsal, or a later first clean apply, ends with `secret=unchanged` or `secret=absent`.
- **Result file and dispatch mode check (#14501).** Cutover runbook §3.0. `-lock-timeout=5m` is set, but does nothing
  while `main.tf` sets `use_lockfile = false`: this backend has no lock.
- **Amends A10 (D10 Purge): a new attempt after an early acknowledgement,** as the corrected sentence of the 2026-12-25
  addendum says. An acknowledged event for a receipt that the instance did not write carries `tenantIdHash`, the stored
  `attempts` and `receipt: "earlier"`, and no counts.

**Known limits.** The rotation is unproven live until the rehearsal between A1 and A2 (cutover runbook §3.2). Not provable
offline: the real answer to the update, whether a rotation moves `expires_at`, whether the API accepts a past expiry in
the same request, and whether the token of the root may do it. The procedure and its repair table are in
`knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md`.

## Addendum — 2026-12-31 (#14503): server type cpx12 and limits that fit it

Committed, not applied: no runner host exists. The CTO rulings are in the spec's `decision-challenges.md`
(`knowledge-base/project/specs/feat-one-shot-14503-runner-cpx12/`, later archived).

- **Amends D14 and A14 (type).** The committed `runner_server_type` is `cpx12` (1 AMD vCPU, 2 GB RAM, 40 GB disk). On
  2026-12-31 the preflight reported `cx23` unavailable at `hel1`, and a read-only API check reported it unavailable in
  all three EU locations. The location stays `hel1`, and `cx23` stays an allowed value.
- **Amends D8, A8 and A14 (limits).** The container runs with `--memory 1g --memory-swap 1g` and a 512 MiB `/workspaces`
  tmpfs. The earlier 3g cap could not bind on 2 GB, so a runaway would have become a host-wide out-of-memory instead of
  one container restart. The new limits are valid on both allowed types. `ADMISSION_CAP` stays 4: stages share one Node
  event loop, so the bound is memory, not vCPUs.
- **Bootstrap.** `bootstrap.sh` unpacks its downloads in `/var/tmp`, on disk. `/run` is a RAM filesystem of about a
  tenth of the host's RAM, too small to rely on for that on a 2 GB host.
- **Commit pin.** `runner_commit_sha` must contain PR #15077, at A2 and at every later pin change including a rollback;
  an older commit would put the 3g unit on a 2 GB host. The check is in the cutover runbook §3.3.
- **Revisit when** an engine is not synthetic or starts child processes, `ADMISSION_CAP` rises, a type under 2 GB is
  allowed, or the runner container exits 137. This extends the Consequences line on the real-engine gate.

**Not measured.** The runner's real memory use and the size of `/run` on a cpx12. Both are read at the attended A2 boot.

## References

- Brainstorm: knowledge-base/project/brainstorms/archive/20261218-160504-2026-12-18-factory-runner-execution-engine-brainstorm.md
- Spec: knowledge-base/project/specs/archive/20261218-160504-feat-factory-runner-adr-14326/spec.md
- Plan: knowledge-base/project/plans/archive/20261218-160504-2026-12-18-docs-factory-runner-adr-execution-engine-plan.md
- Gate 3 report: `knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`
- Cutover runbook: `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`
- ADR-344 §2.3.1 and §2.4; ADR-349 (opencode engine); ADR-331 (tunnel and Access placement); ADR-235 (no committed
  ADR index; this file is the registration).
- Cloudflare origin parameters:
  <https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/configure-tunnels/origin-parameters/>
- Terraform provider v5, resource zero_trust_tunnel_cloudflared_config (`config.ingress[].origin_request.access`).
- Issues: #14326 (build), #14327 (cutover), #14053 (L1a counsel), #14038 (epic).
