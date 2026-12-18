---
title: "ADR-344 Gate 3: Factory runner tunnel cutover (staging_sink -> hetzner_tunnel)"
category: infrastructure
tags: [adr-344, factory-orchestrator, cloudflare-tunnel, cloudflare-access, hetzner, terraform, cutover, rollback]
date: 2026-12-17
related: [14038, 14326, 14327]
---

# ADR-344 Gate 3: Factory runner tunnel cutover

> **STOP. Do not execute this runbook yet.** The Factory runner is not built: no host implements `POST /v1/dispatch`,
> `POST /v1/reconcile` or calls `POST /v1/callbacks/stage`, and no runner host, tunnel or Access app exists. Nothing
> below may run before the runner-build epic **#14326** merges **and** every `Gate:` predicate in
> [§2.3 Tooling preconditions](#23-tooling-preconditions-gate-predicates) is true. Cutover execution and sink retirement
> are tracked on **#14327** (blocked by #14326). Until then this document is the target sequence, written so #14327 can
> execute it without re-deriving the design. Every sentence about the runner, its host or its tunnel describes PLANNED
> state.

**What this does.** Moves the Factory Orchestrator staging Worker (`soleur-factory-orchestrator-staging`, resource
`cloudflare_workers_script.factory_orchestrator` in `apps/factory-orchestrator/infra/worker.tf`) from dispatching to the
disposable staging sink (`dispatch-staging.soleur.ai`, `cloudflare_workers_script.factory_dispatch_sink` in
`apps/factory-orchestrator/infra/dispatch-sink.tf`) to a dedicated Hetzner runner (PLANNED, #14326) to be reached
through its own Cloudflare Tunnel at `factory-runner-staging.soleur.ai`. The Worker side of this already exists as the `hetzner_tunnel` mode of
`resolveRunnerBridgeConfig` in `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts`.

**What this does not do.** It does not authorize production customer runs, it does not touch the production
`soleur-web-platform` tunnel (`apps/web-platform/infra/tunnel.tf`), and it never targets the production runner host
`factory-runner.soleur.ai`: the Worker refuses that host in both modes (`RUNNER_PRODUCTION_HOSTS`,
`production_tunnel_forbidden`, CTO T4 + R1) until a separate production-authorization PR removes it. ADR-344 stays
`adopting`; the Gate 3 verdict is `NOT PASSED (PARTIAL)` (see
`knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`). Legal lockstep work (#14053)
is out of scope; PA-42 remains not live for customer personal data.

**How it runs.** Every step is an agent-run command against the single Terraform root
`apps/factory-orchestrator/infra/` (R2 backend `soleur-terraform-state`, key `factory-orchestrator/terraform.tfstate`,
`.pr-plan-skip` attended-apply model, Soleur account `66d4f93f7397f196544e9fe84c3557c2`). There is no SSH step, no
console step and no dashboard read anywhere in this document. Each mutating command sits in its own fenced block; its
authorization hold sits in a separate paragraph after the block, and the agent runs that block only once the owner has
named that exact command in the session. A menu answer is not authorization (`hr-menu-option-ack-not-prod-write-auth`).

**Variable-gated staging, never `-target`.** #14326 and #14327 add two validated variables to the root
(they do not exist today):

| Variable | Validated values | Default | Drives |
|---|---|---|---|
| `var.runner_stage` | `none`, `access`, `host`, `tunnel_up` | `none` | `count` on the A1 / A2 / A3 resources (#14326) |
| `var.factory_dispatch_mode` | `staging_sink`, `hetzner_tunnel` | `staging_sink` | Apply B and its rollback: the `FACTORY_DISPATCH_MODE` binding and the runner bindings on `factory_orchestrator` (#14327) |

Each stage is one full-plan apply of the whole root. Every plan passes **both** variables explicitly: omitting
`runner_stage` falls back to `none` and plans the destruction of every runner resource, which the destroy-count check
below catches.

## 1. Topology (PLANNED, built by #14326)

```text
FactoryRunWorkflow (Worker, soleur-factory-orchestrator-staging)
   |  POST /v1/dispatch, POST /v1/reconcile
   |  Access service token headers + 9-field canonical HMAC (direction worker-to-runner,
   |  domain soleur-factory/v1, key FACTORY_RUNNER_DISPATCH_HMAC_SECRET)
   v
Cloudflare edge: Access app scoped to factory-runner-staging.soleur.ai (service-token policy only)
   v
Dedicated cloudflare_zero_trust_tunnel_cloudflared (runner's own tunnel, not soleur-web-platform)
   v  outbound-only cloudflared on the runner host -> localhost runner service
Hetzner runner host (dedicated Hetzner project, EU location hel1 | fsn1 | nbg1,
hcloud_firewall with zero inbound rules, no hcloud_network membership with the web hosts)
   |
   |  POST /v1/callbacks/stage to WORKER_ORIGIN (direction runner-to-worker, CALLBACK_HMAC_SECRET)
   v
Factory Orchestrator Worker
```

- **Placement.** Tunnel and Access app live in the zone-owning Soleur account (ADR-331); the Access creates halt a
  routine apply under ADR-331, which is why A1 is its own attended apply.
- **Files #14326 adds** to `apps/factory-orchestrator/infra/`: `runner-host.tf`, `runner-tunnel.tf`, `runner-access.tf`,
  plus the `hcloud ~> 1.63` provider in `main.tf` (matching the web-platform lock). The Worker bindings in `worker.tf`
  then reference the runner service token and `random_password.runner_dispatch_hmac_secret` directly (no cross-root
  remote state).
- **Credentials (CTO T3, R2-2).** The Worker reads `FACTORY_RUNNER_ACCESS_CLIENT_ID`,
  `FACTORY_RUNNER_ACCESS_CLIENT_SECRET` and `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` only in `hetzner_tunnel` mode. They are
  never a fallback to `FACTORY_STAGING_*`; an unset, empty, whitespace-padded or sub-32-byte value refuses
  `runner_credentials_not_configured` (503), and a value equal to any other runner member, a staging credential or a
  Worker-internal secret refuses `runner_credentials_reused` (503). `/v1/reconcile` shares the dispatch credentials;
  the callback keeps `CALLBACK_HMAC_SECRET`.
- **Wire contract.** Worker-side contract v0 (proposed), to be ratified by the #14326 runner ADR (ADR-352, proposed); the authoritative text is
  ADR-344 `#### 2.3.1 Gate 3 runner topology and runner wire contract`. Runner responses are unsigned in v0 (CTO S4).

## 2. Preconditions

The runbook is not executable while any item in this section is false. Each check is agent-run and read-only unless
stated otherwise.

### 2.1 Named hold: dedicated Hetzner project

Hetzner Cloud has no project-create API, so the dedicated runner project and its project-scoped API token cannot be
minted by Terraform. This is a named automation gap, carried on #14326 as an `Operator-authorizes:` hold: the owner
creates the project on the existing Hetzner account and stages its project-scoped token in Doppler
`soleur-infra-privileged/prd` through the `read -rs` pipe (never argv, never a `!` prefix). The Doppler name is chosen
by #14326; this runbook writes it as `HCLOUD_TOKEN_FACTORY`, mapped to `TF_VAR_hcloud_token_factory` (no default, per
`hr-tf-variable-no-operator-mint-default`).

`Gate:` the Doppler name resolves without printing its value:

```bash
doppler secrets get HCLOUD_TOKEN_FACTORY -p soleur-infra-privileged -c prd --plain >/dev/null && echo present
```

### 2.2 Build, location, zone and token preconditions

1. **#14326 build PR merged**, with ADR-352 moved from `proposed` to accepted (execution engine, response signing per CTO S4, restart replay property per
   CTO S7). `Gate:` `gh issue view 14326 --json state --jq .state` prints `CLOSED` and the closing PR is merged.
2. **EU location pin (GDPR Chapter V).** `hcloud_server.location` comes from `var.runner_location`, validated to
   `contains(["hel1","fsn1","nbg1"], var.runner_location)`, default `hel1` (Article 30 PA-42 names `hel1`). On the apply
   day the agent re-probes capacity inside that set only, reading `server_types.available` (never `.supported`). If no
   location in the set has capacity for the chosen `cpx` type, the sequence halts. There is never a non-EEA fallback.

   ```bash
   printf 'Authorization: Bearer %s\n' "$(doppler secrets get HCLOUD_TOKEN_FACTORY -p soleur-infra-privileged -c prd --plain)" \
     | curl -fsS -H @- https://api.hetzner.cloud/v1/datacenters \
     | jq -r '.datacenters[] | select(.location.name | IN("hel1","fsn1","nbg1")) | "\(.location.name) \(.server_types.available | length)"'
   ```

3. **Runner conformance against the golden vectors.** The #14326 runner verifies and produces signatures for every
   vector in `apps/factory-orchestrator/worker/test/fixtures/canonical-hmac-golden-vectors.json` (all four directions),
   in its own CI. `Gate:` the runner suite's golden-vector job is green on the merged #14326 head.
4. **Bot Fight Mode off on the zone.** Bot Fight Mode can challenge tunnel-routed API traffic before Access evaluates
   the service-token headers, which looks like an Access 403. `apps/web-platform/infra/bot-management.tf` declares
   `fight_mode = false` on `cloudflare_bot_management.soleur_ai`. `Gate:` the live value is `false`:

   ```bash
   doppler run -p soleur -c prd_terraform -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_API_TOKEN_BOT_MANAGEMENT"' \
     | curl -fsS -H @- https://api.cloudflare.com/client/v4/zones/951ce525552201ec6c696b24251abed7/bot_management \
     | jq -e '.result.fight_mode == false'
   ```

5. **Access service-token expiry coverage.** The runner token is created with `duration = 8760h`; expiry looks like any
   403. `Gate:` the Soleur account has an `expiring_service_token_alert` notification policy (the one declared in
   `apps/web-platform/infra/tunnel.tf` as `cloudflare_notification_policy.service_token_expiry` covers only its own
   account's tokens; if the read below finds none on the Soleur account, #14326 adds one in this root), and after A1 the
   runner token's `expires_at` is more than 30 days out:

   ```bash
   doppler run -p soleur-infra-privileged -c prd -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_FACTORY_API_TOKEN"' \
     | curl -fsS -H @- https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/alerting/v3/policies \
     | jq -e '[.result[] | select(.alert_type == "expiring_service_token_alert" and .enabled)] | length >= 1'
   ```

   The rotation procedure is `knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md`.
6. **Doppler config is never `prd`.** The runner's own Doppler config written by Terraform is the root staging config
   of the runner's own Doppler project, not a branch of `soleur/dev` (ADR-352 D2); production runner credentials are
   decided only in the production-authorization PR. Branch configs inherit their parent's secrets, so isolation never
   relies on branch scoping. `Gate:` no `doppler_environment` resource in the plan JSON has `slug` equal to `prd`, no
   `doppler_config` resource has `name` equal to `prd`, and the runner's Doppler project declares exactly one
   environment, `stg` (a root config comes from a `doppler_environment`, so a `doppler_config` check alone passes a
   `prd` root).
7. **Hardened Worker bundle (Apply B precondition).** The bundle built from the apply checkout matches the committed
   one, and the planned `content_sha256` of `cloudflare_workers_script.factory_orchestrator` equals the local
   `sha256sum` of `apps/factory-orchestrator/worker/dist/index.js` (the check is in [§5](#5-apply-b-flip-the-worker-to-hetzner_tunnel)).
   Never a `-target` on the bindings alone.

   ```bash
   bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check
   ```

8. **#14327 Apply B bundle contents (CTO F4a-2, F10b-2).** The deployed bundle contains (a) the bridge-config-refusal
   commit: a refusal becomes an outcome returned inside the dispatch step and committed `failed` /
   `runner_bridge_config_refused` through the existing commit step, with a resumed-run test; and (b) the mode-flip
   replay guard inside the reconcile and redispatch step callbacks (Workflows re-runs `run()` from the top on every
   resume, so neither may sit between steps). `Gate:` both tests exist on `main` and pass in CI's `test` check.

### 2.3 Tooling preconditions (`Gate:` predicates)

Today's `live-staging-smoke.ts` and `live-staging-dr-drill.ts` are pinned to the sink, so a green run of them is not
evidence for the runner. Each item below is false as of 2026-12-17; the runbook is not executable while any is false.

| # | Tooling | `Gate:` predicate | Tracking |
|---|---|---|---|
| (i) | Admission control with two modes, each refusing with a named reason: a global stop (refuses every new run) and a synthetic-only mode (admits only `tenant-staging-*` tenants), plus a signed, Access-gated active-run count read (count only, no tenant identifiers) | The global stop refuses a synthetic run with its named reason; the synthetic-only mode admits a `tenant-staging-*` run and refuses a non-synthetic tenantId with its named reason; the count read returns an integer | #14327 |
| (ii) | Runner-side synthetic tombstone seeding through the signed purge call | A synthetic tenant can be tombstoned on the runner without an R2 tombstone | #14326 |
| (iii) | Runner workspace status, served as a `/v1/reconcile` result or as a contract row added to ADR-344 §2.3.1 | A signed status read reports present / absent for a synthetic `opKey` | #14326 |
| (iv) | `hetzner_tunnel` variants of `live-staging-smoke.ts` and `live-staging-dr-drill.ts` | Both variants exist and refuse to run against `dispatch-staging.soleur.ai` | #14326 |
| (v) | Closed `source` enum on `workflow_tenant_erased_cancelled`: `worker_precheck`, `runner_dispatch_410`, `runner_reconcile_410`, `commit_tombstone` (CTO F5-2) | The enum is in `telemetry.ts` with a test; without it a `workflow_tenant_erased_cancelled` event cannot be attributed to the runner | #14327 |
| (vi) | Reconcile-410 `tenant_erased` mapping in the Worker, and the runner's tombstone-before-purge obligation (CTO F5-2) | A reconcile 410 with `code: "tenant_erased"` commits `cancelled` / `tenant_erased` in tests only when the Worker's own tombstone (`isTenantErased`) confirms, and `probe_error` otherwise (ADR-352 D10); a dispatch `410` the tombstone does not confirm commits `failed` (the dispatch rule in ADR-344 §2.3.1) | #14326 |
| (vii) | Runner-host cloudflared and runner-service journald ship to Better Stack, each `SyslogIdentifier` in the Vector allowlist with its drift fixture, credential-shape scrubbed (design: ADR-352 D12 Logs) | A test marker emitted on the runner host is returned by `scripts/betterstack-query.sh` | #14326 |
| (viii) | `runner_bridge_config_refused`, `dispatch_failed` (reason `unexpected_status` or `redispatch_unexpected_status`), `dispatch_runner_erased_unconfirmed` and `workflow_tenant_erased_cancelled` reach an alert routed to a person (a Worker `tail_consumer` -> Sentry, or a Workers Observability alert); the read token used in [Diagnosis (no SSH)](#diagnosis-no-ssh) has Workers Observability read scope | A synthetic refusal produces a delivered alert | #14327 |
| (ix) | In `hetzner_tunnel` mode the Worker refuses dispatch for any tenantId outside `tenant-staging-*` with a named reason that alerts | A non-synthetic tenantId is refused | #14327 |

**Tenant admission precondition.** Apply B, every §6 run, and all runner traffic until production authorization admit
synthetic `tenant-staging-*` tenants only. A customer tenant's repository must not be cloned onto this host while PA-42
is not live. Admission for customer tenants stays refused until PA-42 is LIVE and the production-authorization PR
merges.

Also required before §7 R-compromise can complete step 8: an accepted-callback signal. Today the Worker emits only
`callback_refusal` for `/v1/callbacks/stage` (no accepted-callback event), so #14327 adds an accepted-callback event
carrying `runId` and the suspect-marking mechanism. `Gate:` the event name appears in `telemetry.ts` with a test.

## 3. Apply A: runner host, tunnel and Access (split A1 / A2 / A3)

### 3.0 Shared command wrapper

The agent's Bash tool keeps no shell state, so every invocation that calls `factory_tf` includes this definition at
its top. It mirrors the Tier-B credential provenance in `apps/factory-orchestrator/README.md`
(`soleur-infra-privileged/prd` outer, read-only `soleur/dev` inner with `--preserve-env`, never `soleur/prd`):

```bash
RUNNER_DOPPLER_PROJECT=soleur-factory-runner   # provisional; #14326 fixes the name (ADR-352 D2) and updates this line

factory_tf() {
  doppler run -p soleur-infra-privileged -c prd -- bash -c '
    export AWS_ACCESS_KEY_ID="$TF_STATE_AWS_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$TF_STATE_AWS_SECRET_ACCESS_KEY"
    export TF_VAR_cf_factory_api_token="$CF_FACTORY_API_TOKEN" TF_VAR_doppler_token_tf="$DOPPLER_TOKEN_TF"
    export TF_VAR_hcloud_token_factory="$HCLOUD_TOKEN_FACTORY"
    exec env -u DOPPLER_TOKEN doppler run -p soleur -c dev \
      --preserve-env=AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY,TF_VAR_cf_factory_api_token,TF_VAR_doppler_token_tf,TF_VAR_hcloud_token_factory \
      -- bash -c '"'"'export TF_VAR_factory_supabase_url="$NEXT_PUBLIC_SUPABASE_URL" TF_VAR_factory_supabase_service_role_key="$SUPABASE_SERVICE_ROLE_KEY"; exec terraform -chdir=apps/factory-orchestrator/infra "$@"'"'"' _ "$@"
  ' _ "$@"
}

# Plan-review checks used after every plan below (read-only).
plan_changes() { factory_tf show -json "$1" | jq -r '.resource_changes[] | select(.change.actions != ["no-op"]) | "\(.change.actions | join(",")) \(.address)"'; }
plan_deletes() { factory_tf show -json "$1" | jq '[.resource_changes[] | select(.change.actions | index("delete"))] | length'; }
plan_creates() { factory_tf show -json "$1" | jq -r '.resource_changes[] | select(.change.actions | index("create")) | .address'; }

# Service tokens on the runner's Doppler config (prints JSON; no token value is printed by `configs tokens`).
runner_tokens() {
  doppler run -p soleur-infra-privileged -c prd -- bash -c 'set -euo pipefail; export DOPPLER_TOKEN="$DOPPLER_TOKEN_TF"
    doppler configs tokens -p "$1" -c stg --json' _ "${RUNNER_DOPPLER_PROJECT:?}"
}
# Revoke every service token on the runner config, then prove none is left. Fails on any error.
runner_tokens_revoke_all() {
  doppler run -p soleur-infra-privileged -c prd -- bash -c 'set -euo pipefail; export DOPPLER_TOKEN="$DOPPLER_TOKEN_TF"
    slugs=$(doppler configs tokens -p "$1" -c stg --json | jq -r ".[].slug")
    for s in $slugs; do doppler configs tokens revoke "$s" -p "$1" -c stg >/dev/null; done' _ "${RUNNER_DOPPLER_PROJECT:?}" \
    && [ "$(runner_tokens | jq 'length')" = 0 ]
}
```

Rule for every stage: the printed change list must equal the stage's expected set, and `plan_deletes` must print `0`
unless the step is a rollback whose expected set names the deletions. Any other result stops the sequence.

### 3.1 A1: Access app, policy and service token

```bash
factory_tf plan -var runner_stage=access -var factory_dispatch_mode=staging_sink -out=a1.tfplan
plan_changes a1.tfplan; plan_deletes a1.tfplan
```

Expected set: the runner `cloudflare_zero_trust_access_application`, its `cloudflare_zero_trust_access_policy` and
`cloudflare_zero_trust_access_service_token` (resource names chosen by #14326, in `runner-access.tf`), the minted
`random_password.runner_dispatch_hmac_secret` and its Worker-side Doppler copy in `soleur/dev_factory_staging`. On the
first apply only, the unstaged resources of ADR-352 D14 are created too: the LUKS `hcloud_volume`, the runner Doppler
project and its `stg` config, and the host-lifetime secrets in it (names chosen by #14326). Nothing on `factory_orchestrator`, the sink or
the existing `factory_staging_dispatch` Access trio changes. The runner Access application must set
`service_auth_401_redirect = true`, as the Gate 2 precedent `cloudflare_zero_trust_access_application.factory_staging_dispatch`
in `apps/factory-orchestrator/infra/access.tf` does (pinned there by the `service_auth_401_redirect must be true` check in
`apps/factory-orchestrator/infra/main.test.sh`); #14326 extends that check to the runner app.

```bash
factory_tf apply a1.tfplan
```

Authorization hold: the A1 apply above creates Access-family resources, which halt a routine apply under ADR-331. The
agent runs it only after the owner names this exact command in the session.

Verify A1 (read-only). The hostname has no DNS record until A2, so A1 is verified through the API; the paired edge
probes run after A2 (§3.2), before any connector exists:

```bash
doppler run -p soleur-infra-privileged -c prd -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_FACTORY_API_TOKEN"' \
  | curl -fsS -H @- "https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/access/apps" \
  | jq -e '[.result[] | select(.domain == "factory-runner-staging.soleur.ai" and .service_auth_401_redirect == true)] | length == 1'
```

Then re-run the §2.2 item 5 expiry predicate against the new runner token's `expires_at`.

### 3.2 A2: host, zero-inbound firewall, tunnel, tunnel config, DNS

```bash
factory_tf plan -var runner_stage=host -var factory_dispatch_mode=staging_sink -out=a2.tfplan
plan_changes a2.tfplan; plan_deletes a2.tfplan
```

Expected set: `hcloud_server` (location from `var.runner_location`), `hcloud_firewall` with zero inbound rules and its
attachment, the attachment of the unstaged LUKS volume (the A2 rollback deletes the attachment, never the volume), the runner `cloudflare_zero_trust_tunnel_cloudflared` and its tunnel config (ingress for
`factory-runner-staging.soleur.ai` to the localhost runner service, catch-all `http_status:404`), and the proxied CNAME.
No `hcloud_network` membership. `user_data` installs a pinned, hash-checked `cloudflared` and never carries the tunnel
token; the token reaches the host in A3 through the runner's Doppler config, read with its config-scoped read token,
which is not a Terraform resource (ADR-352 D2). The runner Doppler project and its `stg` config are unstaged (ADR-352 D14): created by the first apply and never
deleted by a stage change.

```bash
factory_tf apply a2.tfplan
```

Authorization hold: the A2 apply above creates a billable host and a tunnel. The agent runs it only after the owner names
this exact command in the session.

Verify A2 with the paired Access probes (read-only). No connector runs yet, so a request that got past Access would
surface as a Cloudflare tunnel error (502 / 530 / 1033), never as an Access 401 or 403. Both probes must return 401 or
403 from Access; a 404, 5xx, 3xx or 2xx fails the step. A 302 means the runner Access application lacks
`service_auth_401_redirect = true` (§3.1), so Access redirects a request without service-token headers to its login page
instead of answering 401; fix that in `runner-access.tf` through a full-plan apply, never by accepting a 302 here:

```bash
a2_body="$(mktemp)"
curl -s -o /dev/null -w '%{http_code}\n' https://factory-runner-staging.soleur.ai/
curl -s -o "$a2_body" -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' --data '{}' \
  https://factory-runner-staging.soleur.ai/v1/dispatch
grep -cE 'stale_execution_epoch|tenant_erased|invalid_signature' "$a2_body" || true
rm -f "$a2_body"
```

The `grep` count must be `0`: a runner reason code in the POST body means the request reached an origin.

A2 rollback, on any failed check: lower the stage in a full-plan apply, which destroys exactly the A2 resources (never
`-target`):

```bash
factory_tf plan -var runner_stage=access -var factory_dispatch_mode=staging_sink -out=a2-rollback.tfplan
plan_changes a2-rollback.tfplan; plan_deletes a2-rollback.tfplan
factory_tf apply a2-rollback.tfplan
```

Authorization hold: the rollback apply above deletes the A2 resources; its change list must name only them. The agent
runs it only after the owner names this exact command in the session.

### 3.3 A3: cloudflared start through the Doppler-scoped token

```bash
factory_tf plan -var runner_stage=tunnel_up -var factory_dispatch_mode=staging_sink -out=a3.tfplan
plan_changes a3.tfplan; plan_deletes a3.tfplan
factory_tf apply a3.tfplan
```

Expected set (chosen by #14326): the per-connection secrets in the runner's Doppler config, meaning the tunnel token
and the runner-side HMAC secret copies. The read token the host uses is not in this plan (ADR-352 D2).

Blocking step before the host can start `cloudflared`: mint the config's read token and deliver it to the host,
by the path #14326 records (ADR-352 D2 leaves that choice to the build PR; no hand-mint step). `Gate:` exactly one
service token exists on the runner config (§3.0 helper):

```bash
runner_tokens | jq 'length'
```

Expected output: `1`. The host starts `cloudflared` once the token is readable.

Authorization hold: the A3 apply above makes the runner reachable through the tunnel. The agent runs it only after the
owner names this exact command in the session.

Verify A3 (read-only) through the Cloudflare API tunnel-connections endpoint. `runner_tunnel_id` is an output #14326 adds:

```bash
TUNNEL_ID=$(factory_tf output -raw runner_tunnel_id)
doppler run -p soleur-infra-privileged -c prd -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_FACTORY_API_TOKEN"' \
  | curl -fsS -H @- "https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/cfd_tunnel/${TUNNEL_ID}/connections" \
  | jq -e '[.result[].conns[]?] | length >= 1'
```

Then re-run both paired probes from §3.2: they must still return Access 401 or 403 with a running connector. Finally,
the runner host's cloudflared and runner-service identifiers must be visible in Better Stack (precondition (vii), query
in [Diagnosis (no SSH)](#diagnosis-no-ssh) step 4). A failed check stops the sequence; the rollback is the §3.2 shape with `runner_stage=host`.

## 4. Drain gate

Required before Apply B and before an R-functional rollback. Not used by R-compromise, which skips the drain.

1. Stop new run admission with the global stop of tooling (i) and confirm the refusal carries its named reason.
2. Poll the signed active-run count (tooling (i)) until it is `0`, or until every active run is past its TTL. Polling
   uses a bounded loop in one foreground command (no background polling), for example at most 60 reads 30 s apart.
3. Record the count reading and timestamp on #14327 before Apply B.

A mode flip while runs are active can double-dispatch a run across two targets; the #14327 mode-flip replay guard
(§2.2 item 8) is the second barrier, never the first.

**Admission windows.** The global stop refuses every new run, synthetic ones included, from step 1 until the
synthetic-only mode replaces it after Apply B (§5). Expected refusal window: the drain poll budget (at most 30 minutes,
60 reads 30 s apart) plus the Apply B pre-checks and apply (minutes); if the drain has to wait for an active run's TTL,
the window extends to that TTL. From §5 onward the synthetic-only mode admits `tenant-staging-*` runs, which §6 needs,
and keeps refusing every other tenant (see the Tenant admission precondition in §2.3). Per-run target pinning (record
each run's dispatch target at admission, so in-flight runs finish on the sink while new runs go to the runner; the
Pin-Route-Drain pattern of ADR-344 §2.2) was considered as the zero-downtime alternative. It is not used here: it needs
a persisted per-run target and replay routing that honors it across resumes, which is new Worker state for a staging
cutover whose only admitted traffic is synthetic, so a bounded refusal window costs no user. The production-authorization
PR revisits pinning for customer traffic.

## 5. Apply B: flip the Worker to `hetzner_tunnel`

Apply B changes five bindings on `cloudflare_workers_script.factory_orchestrator`: `FACTORY_DISPATCH_MODE`
(`hetzner_tunnel`), `FACTORY_RUNNER_TUNNEL_URL` (`https://factory-runner-staging.soleur.ai/v1/dispatch`),
`FACTORY_RUNNER_ACCESS_CLIENT_ID`, `FACTORY_RUNNER_ACCESS_CLIENT_SECRET` and `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`.
`FACTORY_RUNNER_RECONCILE_URL` stays unbound: `resolveRunnerBridgeConfig` derives `<dispatch origin>/v1/reconcile` and
refuses a reconcile origin that differs from the dispatch origin.

Pre-checks (read-only), all on the apply checkout:

```bash
bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check
factory_tf plan -var runner_stage=tunnel_up -var factory_dispatch_mode=hetzner_tunnel -out=b.tfplan
plan_changes b.tfplan; plan_deletes b.tfplan
LOCAL=$(sha256sum apps/factory-orchestrator/worker/dist/index.js | cut -d' ' -f1)
PLANNED=$(factory_tf show -json b.tfplan | jq -r '.resource_changes[] | select(.address == "cloudflare_workers_script.factory_orchestrator") | .change.after.content_sha256')
test "$LOCAL" = "$PLANNED" && echo bundle-match
```

Expected set: an in-place update of `cloudflare_workers_script.factory_orchestrator` only, and `bundle-match` printed.
The drain gate (§4) holds at the time of the apply, and §2.2 item 8 is true for the bundle in `dist/index.js`.

```bash
factory_tf apply b.tfplan
```

Authorization hold: the Apply B command above moves staging dispatch onto the runner. The agent runs it only after the
owner names this exact command in the session, and only with the drain-gate reading from §4 recorded on #14327.

Tenant admission: synthetic `tenant-staging-*` tenants only (Tenant admission precondition, §2.3).

After the apply and before §6, replace the global stop with the synthetic-only mode of tooling (i): §6 items 3-5 start
synthetic runs, which the global stop would refuse. Customer tenants stay refused. Nothing in this runbook admits a
customer tenant; the synthetic-only mode stays in force after §6 passes.

## 6. Verification in `hetzner_tunnel` mode

All checks are agent-run, under the synthetic-only admission mode set in §5. Every Workers Logs check uses the telemetry
query in [Diagnosis (no SSH)](#diagnosis-no-ssh) step 2 and asserts on the returned `reason`, never on a dashboard.

1. **Mode.** `/health` reports `dispatchMode: "hetzner_tunnel"` (field added by #14327 per CTO F4b; #14326's body also
   lists it, whichever lands first; confirmed reporting `staging_sink` before the flip). Command: Diagnosis (no SSH)
   step 1.
2. **Paired Access probes.** The §3.2 pair still returns Access 401 or 403 with no runner reason code.
3. **Mode-variant smoke.** The `hetzner_tunnel` variant of `live-staging-smoke.ts` (tooling (iv)) exits 0.
4. **Mode-variant DR drill.** The `hetzner_tunnel` variant of `live-staging-dr-drill.ts` (tooling (iv)) exits 0 with
   every check PASS and cleanup `postgresOk: true`, `r2Ok: true`, on synthetic tenants only.
5. **Live 410 probe that proves the runner answered.** Seed a synthetic tenant tombstone on the runner only (tooling
   (ii)), with no R2 tombstone, then start a run for it. The runner answers `410` `{code: "tenant_erased"}`, and the
   Worker's own tombstone does not confirm it, so pass requires the run to commit `failed` /
   `dispatch_runner_erased_unconfirmed`, Workers Logs to show the `dispatch-stage` step fetched (no `isTenantErased`
   short-circuit), and one `dispatch_runner_erased_unconfirmed` event for that run (a second one with the same runId
   means the platform lost the step result, not a defect). That outcome still proves the runner
   answered: only a runner `410` with `code: "tenant_erased"` produces it. A `cancelled` / `tenant_erased` commit here
   fails the check, because the Worker must never cancel on the runner's word alone.
6. **Synthetic mid-stage erasure.** Erase a synthetic tenant while its stage runs; the runner's signed purge `200`
   reports `workspacesDeleted` of at least 1, and a reconcile for that `opKey` then answers signed `410`
   `tenant_erased` (ADR-352 D10: the `erased_tenants` row wins over the deleted `ops` row).
7. **PQC probe** on the runner hostname:

   ```bash
   bash scripts/probe-pqc-compliance.sh --host factory-runner-staging.soleur.ai
   ```

   Exit 0 required. #14326 adds the `factory-runner-staging.soleur.ai` row to `scripts/encryption-posture-ledger.json`
   (Worker -> runner, and cloudflared -> localhost) before its apply.
8. **No refusals.** The Diagnosis (no SSH) step 2 query for `runner_bridge_config_refused` returns no events since the
   apply.

A failed check triggers R-functional (§7.1) after the drain gate.

## 7. Rollback

Rollback to the sink is available only while the sink exists: never after #14327 retires it, and never after
2027-03-06, whichever comes first. From then on the halt state is a refusing mode (#14327 scope). Rollback is always an
explicit mode flip, never an automatic fallback: a silent fallback to the sink would mask a dead runner path.

### 7.1 R-functional (the runner misbehaves; no credential is suspected)

Drain (§4), then flip the mode back. The runner resources stay up for diagnosis:

```bash
factory_tf plan -var runner_stage=tunnel_up -var factory_dispatch_mode=staging_sink -out=rf.tfplan
plan_changes rf.tfplan; plan_deletes rf.tfplan
factory_tf apply rf.tfplan
```

Authorization hold: the R-functional apply above returns staging dispatch to the sink. The agent runs it only after the
owner names this exact command in the session. Verify with Diagnosis (no SSH) step 1 (`staging_sink`) and the sink-pinned
`live-staging-smoke.ts`.

### 7.2 R-compromise (a runner credential or the runner host is suspected)

Tenant admission: synthetic `tenant-staging-*` tenants only (Tenant admission precondition, §2.3), so that no customer
repository is cloned onto the host while PA-42 is not live.

No drain. Run in this order (CTO S2: revoke what the runner holds before rotating anything, or an attacker on the host
reads the rotated values). Each mutating step carries its own authorization hold, and the agent runs each only after
the owner names that exact command in the session.

1. **Revoke every credential the runner host holds,** in the first-revoke order of ADR-352 § Credential inventory
   and first-revoke order: the cloudflared tunnel token first (rotate the tunnel secret through the Cloudflare API
   `PATCH /accounts/{account_id}/cfd_tunnel/{tunnel_id}`, which invalidates the old token and drops the connector),
   then its Doppler read token (`runner_tokens_revoke_all` from §3.0, which revokes every
   service token on the runner config and exits non-zero unless none is left), then the rest of that inventory. The
   v1 synthetic engine holds no repository credential.
2. **Rotate `CALLBACK_HMAC_SECRET`** through a Worker binding apply, because `/v1/callbacks/stage` is on the public Worker
   origin. `random_password.callback_hmac_secret` (in `variables.tf`) feeds both the Worker binding and
   `doppler_secret.callback_hmac_secret`. The plan runs at `runner_stage=host`, never `tunnel_up`: at
   `tunnel_up` the runner-side copy of the rotated secret would be written into the runner config, while at `host`
   that copy is deleted with the other A3 secrets. Step 1's revocation is what keeps the host from reading anything in
   the meantime, so this step is gated on it: before the plan, the runner config must list zero service tokens:

   ```bash
   runner_tokens | jq 'length'
   ```

   Expected output: `0`. Any other value stops the step. At `host` the A3 resources are planned for
   deletion instead, and the Worker refuses every dispatch with `runner_credentials_not_configured` from this apply on:

   ```bash
   factory_tf plan -replace=random_password.callback_hmac_secret -var runner_stage=host -var factory_dispatch_mode=hetzner_tunnel -out=rc2.tfplan
   plan_changes rc2.tfplan; plan_deletes rc2.tfplan; plan_creates rc2.tfplan
   factory_tf apply rc2.tfplan
   ```

   Expected set: replace of `random_password.callback_hmac_secret`; in-place update of
   `cloudflare_workers_script.factory_orchestrator` and `doppler_secret.callback_hmac_secret`; delete of the A3
   resources (the runner config's per-connection secrets: the tunnel token and the runner-side HMAC copies, names chosen by #14326). `plan_creates` must print exactly `random_password.callback_hmac_secret`: any create of a runner
   config secret stops the step. `plan_deletes` must print 1 plus the A3 resource count
   #14326 records. No update on the runner `cloudflare_zero_trust_tunnel_cloudflared` may appear (it would restore the
   pre-rotation tunnel secret). #14326 must let this apply succeed when step 1 already revoked every service token out of band
   (it is not a Terraform resource, ADR-352 D2).

3. **Revoke the runner Access service token** through the Cloudflare API
   (`DELETE /accounts/{account_id}/access/service_tokens/{token_id}`); the step 5 apply then reconciles state.
4. **Destroy the runner's `cloudflare_zero_trust_tunnel_cloudflared`** through the Cloudflare API
   (`DELETE /accounts/{account_id}/cfd_tunnel/{tunnel_id}`); the step 5 apply reconciles state.
5. **Forensic snapshot, then destroy the host by lowering the stage.** Take an `hcloud` snapshot of the runner host
   first (`POST /v1/servers/{id}/actions/create_image`, `type: snapshot`, labelled with the incident issue). It may hold
   tenant repository clones (synthetic `tenant-staging-*` only while PA-42 is not live), so it carries a retention limit
   of 30 days and a deletion step
   (`DELETE /v1/images/{id}`) recorded on the incident issue. Then lower the stage in a full-plan apply, never a raw
   API delete of the host:

   ```bash
   factory_tf plan -var runner_stage=none -var factory_dispatch_mode=hetzner_tunnel -out=rc5.tfplan
   plan_changes rc5.tfplan; plan_deletes rc5.tfplan; plan_creates rc5.tfplan
   factory_tf apply rc5.tfplan
   ```

   Expected set: deletes of the remaining A1 and A2 resources only (the A3 resources went in step 2; the service token
   and tunnel that steps 3 and 4 deleted through the API drop out on refresh); no unstaged resource of ADR-352 D14;
   `plan_creates` prints nothing. Any other change stops the step. The unstaged volume is left without a host, so the
   ADR-352 D11 30-day decommission deadline starts here; record it on the incident issue.

   #14326 must let `var.runner_stage` drop below `tunnel_up` while `var.factory_dispatch_mode` is still
   `hetzner_tunnel` (step 2 already relies on this at `host`). In that window the runner bindings resolve empty and the
   Worker refuses every dispatch with `runner_credentials_not_configured`, which is the intended fail-closed state
   between steps 2 and 7. The refusal happens when a Workflow instance resolves its bridge config at entry, so a run
   parked in `waitForEvent` that resumes in this window errors before it can commit and its run row stays `running`;
   after step 7, list runs still `running` from before step 2 and add them to step 8's suspect set. The Worker has no
   stale-run sweep today, so ending those rows belongs to the #14327 marking mechanism.
6. **Rotate `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`.** ADR-352 D14 puts `random_password.runner_dispatch_hmac_secret` in
   A1, so step 5 already destroyed it and the next stage-up mints a fresh value; confirm its state address is absent
   with `factory_tf state list`.
7. **Flip the mode:**

   ```bash
   factory_tf plan -var runner_stage=none -var factory_dispatch_mode=staging_sink -out=rc7.tfplan
   plan_changes rc7.tfplan; plan_deletes rc7.tfplan; plan_creates rc7.tfplan
   factory_tf apply rc7.tfplan
   ```

   Expected set: an in-place update of `cloudflare_workers_script.factory_orchestrator` only; `plan_deletes` prints `0`
   and `plan_creates` prints nothing.

8. **Mark suspect runs.** List runs whose callbacks were accepted between the first compromise indicator and step 2,
   through the Diagnosis (no SSH) step 2 telemetry query on the accepted-callback event (§2.3, #14327), and mark them
   suspect with the #14327 marking mechanism.

Authorization hold for §7.2: steps 1-7 are production-class writes on staging infrastructure. The agent runs each
command only after the owner names that exact command in the session; step 8 is read-only apart from the marking write,
which carries the same hold.

### 7.3 Normal teardown (no credential is suspected)

Use this order whenever the runner is removed outside §7.2. Two rules: revoke runner-held credentials first, and never
leave a public route to the hostname without its Access application.

1. **Return dispatch to the sink** with §7.1 if the Worker is in `hetzner_tunnel` mode (after §8 retirement, flip to the
   refusing mode instead). Set the mode the remaining steps pass, so none of them points staging back at a retired
   sink:

   ```bash
   TEARDOWN_MODE=staging_sink   # after §8 retirement: the refusing mode #14327 defines, never staging_sink
   ```

2. **Revoke runner-held credentials** by lowering to `runner_stage=host`, which deletes the A3 resources (the runner
   config's per-connection secrets). Its read token is not a Terraform resource (ADR-352 D2): first run
   `runner_tokens_revoke_all` (§3.0), which ends with the zero-token check and gates this step. Revoke the other runner-held credentials in
   ADR-352's credential inventory in the same step, by the inventory's revoke path (the Better Stack source token
   rotated in Better Stack, the GHCR pull token revoked in GitHub), through IaC where #14326 manages them.

   ```bash
   factory_tf plan -var runner_stage=host -var factory_dispatch_mode="${TEARDOWN_MODE:?set in step 1}" -out=td2.tfplan
   plan_changes td2.tfplan; plan_deletes td2.tfplan; plan_creates td2.tfplan
   factory_tf apply td2.tfplan
   ```

   Expected set: deletes of the A3 resources only; `plan_creates` prints nothing.
3. **Remove the DNS route, tunnel ingress, tunnel and host while Access still stands**, by lowering to
   `runner_stage=access` (the §3.2 A2 rollback shape: deletes of exactly the A2 resources, `plan_creates` prints
   nothing):

   ```bash
   factory_tf plan -var runner_stage=access -var factory_dispatch_mode="${TEARDOWN_MODE:?set in step 1}" -out=td3.tfplan
   plan_changes td3.tfplan; plan_deletes td3.tfplan; plan_creates td3.tfplan
   factory_tf apply td3.tfplan
   ```

   Then confirm the hostname no longer resolves (read-only):

   ```bash
   curl -fsS -H 'accept: application/dns-json' 'https://cloudflare-dns.com/dns-query?name=factory-runner-staging.soleur.ai&type=A' \
     | jq -e '(.Answer // []) | length == 0'
   ```

4. **Remove the Access application last**, by lowering to `runner_stage=none` (deletes of the A1 resources, including the
   dispatch HMAC `random_password` and its Worker-side copy; `plan_creates` prints nothing). This step runs only after step 3's resolution check passes.

   ```bash
   factory_tf plan -var runner_stage=none -var factory_dispatch_mode="${TEARDOWN_MODE:?set in step 1}" -out=td4.tfplan
   plan_changes td4.tfplan; plan_deletes td4.tfplan; plan_creates td4.tfplan
   factory_tf apply td4.tfplan
   ```

5. **Confirm only host-lifetime secrets remain** (names only, read-only):

   ```bash
   doppler run -p soleur-infra-privileged -c prd -- bash -c 'set -euo pipefail; export DOPPLER_TOKEN="$DOPPLER_TOKEN_TF"
     doppler secrets -p "$1" -c stg --only-names --json' _ "${RUNNER_DOPPLER_PROJECT:?}" | jq -r 'keys[]'
   ```

   Expected: `DOPPLER_*` names plus the host-lifetime names #14326 records (ADR-352 D14), nothing else. Step 2 rotated
   the Better Stack and GHCR tokens at their sources, so the stored copies are dead; the LUKS key stays while the
   unstaged volume does. Removing the volume, the key and the project is the separate decommission step #14326 writes; it is due
   within 30 days of step 3's host removal, because the sweeper cannot age out `ops` rows on a detached volume
   (ADR-352 D11). Record the due date on the teardown issue.

Authorization hold for §7.3: each apply above deletes runner resources. The agent runs each only after the owner names
that exact command in the session.

## 8. Sink retirement and the 2027-03-06 deadline

The sink (`cloudflare_workers_script.factory_dispatch_sink`, `cloudflare_workers_script_subdomain.factory_dispatch_sink`,
`cloudflare_workers_custom_domain.factory_dispatch_sink`, and the `factory_staging_dispatch` Access trio in
`access.tf`) stays until a live smoke, the DR drill and the 410 erasure path all pass in `hetzner_tunnel` mode (CTO T6).
Retirement is a later, separate PR under #14327 that removes the sink resources, the `FACTORY_STAGING_*` bindings and
both sink rows of `scripts/encryption-posture-ledger.json` (the connection row and the `soleur_endpoints` probe target).

The sink's PQC exception in the ledger expires on **2027-03-06**. #14327's milestone ("Post-MVP / Later", due
2026-05-29, already past) gives that date no protection, so #14327 tracks retirement-or-renewal against the date
itself. After retirement, or after 2027-03-06 if retirement has not landed, there is no rollback target: §7 rollback
becomes a flip to a refusing mode (#14327 scope).

## Diagnosis (no SSH)

Cited above as "Diagnosis (no SSH)" with a step number. Run in this order. Every step is an agent-run read; none opens a shell on any host.

1. **`/health` `dispatchMode`** (field added by #14327, CTO F4b). `WORKER_ORIGIN` lives in Doppler
   `soleur/dev_factory_staging`:

   ```bash
   doppler run -p soleur -c dev_factory_staging -- bash -c 'curl -fsS "$WORKER_ORIGIN/health"' | jq -r '.dispatchMode'
   ```

2. **Workers Observability telemetry query API** for `runner_bridge_config_refused`, `dispatch_failed`,
   `dispatch_410_unparseable_body`, `dispatch_runner_erased_unconfirmed` and `workflow_tenant_erased_cancelled`. Worker
   events reach Cloudflare Workers Logs only (no `tail_consumer`, logpush or DSN in `worker.tf`), so this API is the read
   path; assert on the returned `reason`, never read a dashboard:

   ```bash
   obs_query="$(mktemp)"
   to=$(( $(date +%s) * 1000 )); from=$(( to - 3600000 ))
   for ev in runner_bridge_config_refused dispatch_failed dispatch_410_unparseable_body dispatch_runner_erased_unconfirmed workflow_tenant_erased_cancelled; do
     jq -n --arg ev "$ev" --argjson from "$from" --argjson to "$to" '{
       queryId: "factory-runner-cutover", view: "events", limit: 100,
       timeframe: {from: $from, to: $to},
       parameters: {filterCombination: "and", filters: [
         {key: "$metadata.service", operation: "eq", type: "string", value: "soleur-factory-orchestrator-staging"},
         {key: "event", operation: "eq", type: "string", value: $ev}]}}' > "$obs_query"
     doppler run -p soleur-infra-privileged -c prd -- bash -c 'printf "Authorization: Bearer %s\nContent-Type: application/json\n" "$CF_FACTORY_API_TOKEN"' \
       | curl -fsS -H @- -X POST --data-binary @"$obs_query" \
           https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/workers/observability/telemetry/query \
       | jq -r --arg ev "$ev" '[.. | objects | select(.event? == $ev) | .reason // "none"] | "\($ev): \(length) event(s), reasons \(unique)"'
   done
   rm -f "$obs_query"
   ```

   Refusal reasons map to causes: `runner_credentials_not_configured` (a runner credential unset, empty, padded or
   under 32 bytes), `runner_credentials_reused` (`extra.collidingVarA` / `extra.collidingVarB` name the variables,
   never values), `production_tunnel_forbidden` (a URL names `factory-runner.soleur.ai`), `host_not_in_staging_allowlist`
   (a URL is not `factory-runner-staging.soleur.ai`, or the reconcile origin differs), `invalid_dispatch_mode`. A
   `dispatch_failed` with reason `unexpected_status` (first dispatch) or `redispatch_unexpected_status` (dispatch
   after reconcile) and `extra.status` 410 is a stray 410 without `code: "tenant_erased"`; a preceding
   `dispatch_410_unparseable_body` (reason `response_too_large` or `body_read_error`) means its body could not be
   read. A `dispatch_runner_erased_unconfirmed` event is a runner `410` with `code: "tenant_erased"` that the Worker's
   own tombstone (`isTenantErased`) did not confirm; the run committed `failed` with that reason, never `cancelled`.
   Its reason names the tombstone state: `tombstone_not_erased` (read, and re-read at commit, both said not erased),
   `tombstone_error` (the read threw: the tenant may in fact be erased, so check the R2 tombstone before treating the
   runner's claim as false) or `tombstone_unavailable` (no tombstone dependency wired). The request body shape and filter keys follow the Cloudflare Workers Observability API
   reference and were not exercised against the live API on 2026-12-17; precondition (viii) pins this call in a
   committed script.

3. **Cloudflare API tunnel-connections endpoint** for the runner tunnel: the §3.3 command. An empty `conns` list with
   the host running means cloudflared cannot read its token (check step 4) or the tunnel secret was rotated.

4. **Better Stack** for the runner host's cloudflared and runner-service identifiers (precondition (vii)). The two
   `SyslogIdentifier` values are the ones #14326 adds to the Vector allowlist; this runbook writes them as
   `RUNNER_CLOUDFLARED_ID` and `RUNNER_SERVICE_ID`:

   ```bash
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 1h --grep "$RUNNER_CLOUDFLARED_ID" --grep "$RUNNER_SERVICE_ID" --limit 200 \
     | jq -r '.raw | fromjson | "\(.SYSLOG_IDENTIFIER) \(.message)"'
   ```

   Rows are double-encoded JSON; decode before matching and field-isolate on `SYSLOG_IDENTIFIER` (see the header of
   `scripts/betterstack-query.sh`). A Bot Fight Mode challenge shows as an Access-looking 403 with no runner log line;
   re-run the §2.2 item 4 check. An expired Access token shows the same way; re-run the §2.2 item 5 check.

## References

- ADR-344: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`
  (`#### 2.3.1 Gate 3 runner topology and runner wire contract`)
- ADR-331: `knowledge-base/engineering/architecture/decisions/ADR-331-tunnel-and-access-gate-live-in-the-zone-owning-account.md`
- Gate 3 report: `knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`
- Plan: `knowledge-base/project/plans/archive/20261217-184107-2026-12-17-feat-adr-344-gate3-qualification-report-and-hetzner-tunnel-cutover-plan.md`
  ("Runbook structure", "Infrastructure (IaC)")
- Rulings: `knowledge-base/project/specs/archive/20261217-184107-feat-one-shot-14038-gate3-qual-hetzner-tunnel/decision-challenges.md`
  (CTO T2, T3, T4, R1, R2-2, T6, F4a-2, F4b, F5-2, F10b-2, S2, S4, S5, S7)
- Live Gate 3 receipt: <https://github.com/jikig-ai/soleur/issues/14038#issuecomment-7807595409>
- Issues: #14038 (parent), #14326 (runner build), #14327 (cutover execution and sink retirement)
