---
title: "ADR-352 — Factory runner: execution engine and runner-side wire contract (Gate 3 runner design)"
status: proposed
date: 2026-12-18
plan: knowledge-base/project/plans/archive/20261218-160504-2026-12-18-docs-factory-runner-adr-execution-engine-plan.md
spec: knowledge-base/project/specs/archive/20261218-160504-feat-factory-runner-adr-14326/spec.md
brainstorm: knowledge-base/project/brainstorms/archive/20261218-160504-2026-12-18-factory-runner-execution-engine-brainstorm.md
issue: 14326
related: [ADR-344, ADR-349, ADR-331, ADR-235]
---

# ADR-352 — Factory runner: execution engine and runner-side wire contract

> **Status: `proposed` (2026-12-18). Design only.** Nothing in this ADR is built. Every runner, Worker and
> infrastructure item below is PLANNED for the build PR under #14326, and this ADR moves to `accepted` only when that
> build PR merges. The only present-tense description of the system is the "On `main` today:" list in Context.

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

### D3 — Runtime

TypeScript on Node 24, built on web-platform's pinned base image, using `node:sqlite` for state, with tests under
`bun test` and a digest-pinned image. Changing the image will mean replacing the host (see Volume lifecycle for why
the state volume survives that replace).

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

### D8 — Storage

- The workspace root will be a 2 GiB tmpfs mounted `noexec,nosuid,nodev`. The host will run with no swap.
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

### D15 — Sequencing

ADR and spec now, build later. The staging dispatch sink's PQC exception (`expires_on` 2027-03-06 in
`scripts/encryption-posture-ledger.json`, sink zone still allows TLS 1.2, zero customer data) will be renewed once
before 2027-03-06, tracked on #14327.

### D16 — PLANNED marking

Everything in this ADR outside the "On `main` today:" list is PLANNED (status banner); the Obligation matrix is the
build list. ADR-344 §2.3.1 stays "Worker-side contract v0 (proposed)" until the build PR merges.

### Volume lifecycle

- The LUKS `hcloud_volume` will be a separate resource with `delete_protection = true` and `prevent_destroy`. It will
  survive every host replace, including the D3 image-change replace, by detach and re-attach.
- cloud-init will guard `luksFormat` with `cryptsetup isLuks`. An unlock failure will fail closed (D8) and alert; it
  will never reformat.
- If the volume is lost anyway, the D6 fresh-store refusal covers replay and the Worker tombstone covers erasure.

## Obligation matrix

The single owner of the build items. Every row is PLANNED for the #14326 build PR unless it names another owner.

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
- The Hetzner posture row and the Article 30 PA-42 recipient entry will be edited by the build PR, worded "on the
  merge of PR #N". This PR edits no `docs/legal/*` file.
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
  real-engine production gate.
- Host isolation from web-platform (D2), the wire contract, replay handling and erasure handling do not depend on
  the engine, so the real engine will not reopen them. Tenant-to-tenant isolation on the runner does depend on it and
  is a production-authorization gate.
- The Worker takes on the PLANNED rows in the Obligation matrix; ADR-344 §2.3.1 points here instead of copying them.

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
