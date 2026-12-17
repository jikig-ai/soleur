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
`apps/factory-orchestrator/infra/dispatch-sink.tf`) to a dedicated Hetzner runner reached through its own Cloudflare
Tunnel at `factory-runner-staging.soleur.ai`. The Worker side of this already exists as the `hetzner_tunnel` mode of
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
- **Wire contract.** Worker-side contract v0 (proposed), ratified by the #14326 runner ADR; the authoritative text is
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

1. **#14326 merged**, with its runner ADR (execution engine, response signing per CTO S4, restart replay property per
   CTO S7) accepted. `Gate:` `gh issue view 14326 --json state --jq .state` prints `CLOSED` and the closing PR is merged.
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
6. **Doppler config is never `prd`.** The runner's own Doppler config written by Terraform is a dev-rooted staging
   config; production runner credentials are decided only in the production-authorization PR. Branch configs inherit
   their parent's secrets, so isolation never relies on branch scoping. `Gate:` `doppler_config` resources in the plan
   JSON have no `name` equal to `prd`.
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
| (i) | Global admission stop that refuses new runs with a named reason, plus a signed, Access-gated active-run count read (count only, no tenant identifiers) | The stop refuses a synthetic run with its named reason, and the count read returns an integer | #14327 |
| (ii) | Runner-side synthetic tombstone seeding through the signed purge call | A synthetic tenant can be tombstoned on the runner without an R2 tombstone | #14326 |
| (iii) | Runner workspace status, served as a `/v1/reconcile` result or as a contract row added to ADR-344 §2.3.1 | A signed status read reports present / absent for a synthetic `opKey` | #14326 |
| (iv) | `hetzner_tunnel` variants of `live-staging-smoke.ts` and `live-staging-dr-drill.ts` | Both variants exist and refuse to run against `dispatch-staging.soleur.ai` | #14326 |
| (v) | Closed `source` enum on `workflow_tenant_erased_cancelled`: `worker_precheck`, `runner_dispatch_410`, `runner_reconcile_410`, `commit_tombstone` (CTO F5-2) | The enum is in `telemetry.ts` with a test; without it the live 410 probe does not count as evidence | #14327 |
| (vi) | Reconcile-410 `tenant_erased` mapping in the Worker, and the runner's tombstone-before-purge obligation (CTO F5-2) | A reconcile 410 with `code: "tenant_erased"` commits `cancelled` / `tenant_erased` in tests | #14326 |
| (vii) | Runner-host cloudflared and runner-service journald ship to Better Stack, each `SyslogIdentifier` in the Vector allowlist with its drift fixture, credential-shape scrubbed | A test marker emitted on the runner host is returned by `scripts/betterstack-query.sh` | #14326 |
| (viii) | `runner_bridge_config_refused`, `dispatch_failed` (reason `unexpected_status`) and `workflow_tenant_erased_cancelled` reach an alert routed to a person (a Worker `tail_consumer` -> Sentry, or a Workers Observability alert); the read token used in [§9](#diagnosis-no-ssh) has Workers Observability read scope | A synthetic refusal produces a delivered alert | #14327 |

Also required before §7 R-compromise can complete step 8: an accepted-callback signal. Today the Worker emits only
`callback_refusal` for `/v1/callbacks/stage` (no accepted-callback event), so #14327 adds an accepted-callback event
carrying `runId` and the suspect-marking mechanism. `Gate:` the event name appears in `telemetry.ts` with a test.

## 3. Apply A: runner host, tunnel and Access (split A1 / A2 / A3)

### 3.0 Shared command wrapper

The agent's Bash tool keeps no shell state, so every invocation that calls `factory_tf` includes this definition at
its top. It mirrors the Tier-B credential provenance in `apps/factory-orchestrator/README.md`
(`soleur-infra-privileged/prd` outer, read-only `soleur/dev` inner with `--preserve-env`, never `soleur/prd`):

```bash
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
`random_password.runner_dispatch_hmac_secret`, and their Doppler mirrors. Nothing on `factory_orchestrator`, the sink or
the existing `factory_staging_dispatch` Access trio changes.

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
  | jq -e '[.result[] | select(.domain == "factory-runner-staging.soleur.ai")] | length == 1'
```

Then re-run the §2.2 item 5 expiry predicate against the new runner token's `expires_at`.

### 3.2 A2: host, zero-inbound firewall, tunnel, tunnel config, DNS

```bash
factory_tf plan -var runner_stage=host -var factory_dispatch_mode=staging_sink -out=a2.tfplan
plan_changes a2.tfplan; plan_deletes a2.tfplan
```

Expected set: `hcloud_server` (location from `var.runner_location`), `hcloud_firewall` with zero inbound rules and its
attachment, the runner `cloudflare_zero_trust_tunnel_cloudflared` and its tunnel config (ingress for
`factory-runner-staging.soleur.ai` to the localhost runner service, catch-all `http_status:404`), and the proxied CNAME.
No `hcloud_network` membership. `user_data` installs a pinned, hash-checked `cloudflared` and never carries the tunnel
token; the token reaches the host in A3 through a scoped Doppler service token.

```bash
factory_tf apply a2.tfplan
```

Authorization hold: the A2 apply above creates a billable host and a tunnel. The agent runs it only after the owner names
this exact command in the session.

Verify A2 with the paired Access probes (read-only). No connector runs yet, so a request that got past Access would
surface as a Cloudflare tunnel error (502 / 530 / 1033), never as an Access 401 or 403. Both probes must return 401 or
403 from Access; a 404, 5xx or 2xx fails the step:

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

Expected set (chosen by #14326): the runner's Doppler config secret carrying the tunnel token and the scoped Doppler
service token the host reads it with. The host starts `cloudflared` once the token is readable.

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
in §9). A failed check stops the sequence; the rollback is the §3.2 shape with `runner_stage=host`.

## 4. Drain gate

Required before Apply B and before an R-functional rollback. Not used by R-compromise, which skips the drain.

1. Stop new run admission with tooling (i) and confirm the refusal carries its named reason.
2. Poll the signed active-run count (tooling (i)) until it is `0`, or until every active run is past its TTL. Polling
   uses a bounded loop in one foreground command (no background polling), for example at most 60 reads 30 s apart.
3. Record the count reading and timestamp on #14327 before Apply B.

A mode flip while runs are active can double-dispatch a run across two targets; the #14327 mode-flip replay guard
(§2.2 item 8) is the second barrier, never the first.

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

After the apply, lift the admission stop (tooling (i)) only once §6 passes.

## 6. Verification in `hetzner_tunnel` mode

All checks are agent-run. Every Workers Logs check uses the §9 telemetry query call and asserts on the returned
`reason`, never on a dashboard.

1. **Mode.** `/health` reports `dispatchMode: "hetzner_tunnel"` (field added by #14327 per CTO F4b; #14326's body also
   lists it, whichever lands first; confirmed reporting `staging_sink` before the flip). Command in §9.
2. **Paired Access probes.** The §3.2 pair still returns Access 401 or 403 with no runner reason code.
3. **Mode-variant smoke.** The `hetzner_tunnel` variant of `live-staging-smoke.ts` (tooling (iv)) exits 0.
4. **Mode-variant DR drill.** The `hetzner_tunnel` variant of `live-staging-dr-drill.ts` (tooling (iv)) exits 0 with
   every check PASS and cleanup `postgresOk: true`, `r2Ok: true`, on synthetic tenants only.
5. **Live 410 probe that proves the runner answered.** Seed a synthetic tenant tombstone on the runner only (tooling
   (ii)), with no R2 tombstone, then start a run for it. Pass requires the run to commit `cancelled` /
   `tenant_erased`, Workers Logs to show the `dispatch-stage` step fetched (no `isTenantErased` short-circuit), and the
   `workflow_tenant_erased_cancelled` event to carry `source: "runner_dispatch_410"` (tooling (v)).
6. **Synthetic mid-stage erasure.** Erase a synthetic tenant while its stage runs; the runner's signed status read
   (tooling (iii)) then reports the workspace for that `opKey` absent.
7. **PQC probe** on the runner hostname:

   ```bash
   bash scripts/probe-pqc-compliance.sh --host factory-runner-staging.soleur.ai
   ```

   Exit 0 required. #14326 adds the `factory-runner-staging.soleur.ai` row to `scripts/encryption-posture-ledger.json`
   (Worker -> runner, and cloudflared -> localhost) before its apply.
8. **No refusals.** The §9 telemetry query for `runner_bridge_config_refused` returns no events since the apply.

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
owner names this exact command in the session. Verify with §9 item 1 (`staging_sink`) and the sink-pinned
`live-staging-smoke.ts`.

### 7.2 R-compromise (a runner credential or the runner host is suspected)

No drain. Run in this order (CTO S2: revoke what the runner holds before rotating anything, or an attacker on the host
reads the rotated values). Each mutating step carries its own authorization hold, and the agent runs each only after
the owner names that exact command in the session.

1. **Revoke every credential the runner host holds:** its Doppler service tokens (Doppler API token revoke on the
   runner config), the cloudflared tunnel token (rotate the tunnel secret through the Cloudflare API
   `PATCH /accounts/{account_id}/cfd_tunnel/{tunnel_id}`, which invalidates the old token and drops the connector), and
   the repository credentials listed in #14326's credential inventory.
2. **Rotate `CALLBACK_HMAC_SECRET`** through a Worker binding apply, because `/v1/callbacks/stage` is on the public Worker
   origin. `random_password.callback_hmac_secret` (in `variables.tf`) feeds both the Worker binding and
   `doppler_secret.callback_hmac_secret`:

   ```bash
   factory_tf plan -replace=random_password.callback_hmac_secret -var runner_stage=tunnel_up -var factory_dispatch_mode=hetzner_tunnel -out=rc2.tfplan
   plan_changes rc2.tfplan
   factory_tf apply rc2.tfplan
   ```

3. **Revoke the runner Access service token** through the Cloudflare API
   (`DELETE /accounts/{account_id}/access/service_tokens/{token_id}`); the step 5 apply then reconciles state.
4. **Destroy the runner's `cloudflare_zero_trust_tunnel_cloudflared`** through the Cloudflare API
   (`DELETE /accounts/{account_id}/cfd_tunnel/{tunnel_id}`); the step 5 apply reconciles state.
5. **Forensic snapshot, then destroy the host by lowering the stage.** Take an `hcloud` snapshot of the runner host
   first (`POST /v1/servers/{id}/actions/create_image`, `type: snapshot`, labelled with the incident issue). It holds
   customer repository clones, so it carries a retention limit of 30 days and a deletion step
   (`DELETE /v1/images/{id}`) recorded on the incident issue. Then lower the stage in a full-plan apply, never a raw
   API delete of the host:

   ```bash
   factory_tf plan -var runner_stage=none -var factory_dispatch_mode=hetzner_tunnel -out=rc5.tfplan
   plan_changes rc5.tfplan; plan_deletes rc5.tfplan
   factory_tf apply rc5.tfplan
   ```

   #14326 must let `var.runner_stage` drop below `tunnel_up` while `var.factory_dispatch_mode` is still
   `hetzner_tunnel`. In that window the runner bindings resolve empty and the Worker refuses every dispatch with
   `runner_credentials_not_configured`, which is the intended fail-closed state between steps 5 and 7.
6. **Rotate `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`.** If #14326 count-gates `random_password.runner_dispatch_hmac_secret`
   on `var.runner_stage`, step 5 already destroyed it and the next stage-up mints a fresh value; confirm its state
   address is absent with `factory_tf state list`. Otherwise replace it in a full-plan apply with
   `-replace=random_password.runner_dispatch_hmac_secret`.
7. **Flip the mode:**

   ```bash
   factory_tf plan -var runner_stage=none -var factory_dispatch_mode=staging_sink -out=rc7.tfplan
   plan_changes rc7.tfplan
   factory_tf apply rc7.tfplan
   ```

8. **Mark suspect runs.** List runs whose callbacks were accepted between the first compromise indicator and step 2,
   through the §9 telemetry query on the accepted-callback event (§2.3, #14327), and mark them suspect with the #14327
   marking mechanism.

Authorization hold for §7.2: steps 1-7 are production-class writes on staging infrastructure. The agent runs each
command only after the owner names that exact command in the session; step 8 is read-only apart from the marking write,
which carries the same hold.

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

Section 9 of this runbook (cited as §9 above). Run in this order. Every step is an agent-run read; none opens a shell on any host.

1. **`/health` `dispatchMode`** (field added by #14327, CTO F4b). `WORKER_ORIGIN` lives in Doppler
   `soleur/dev_factory_staging`:

   ```bash
   doppler run -p soleur -c dev_factory_staging -- bash -c 'curl -fsS "$WORKER_ORIGIN/health"' | jq -r '.dispatchMode'
   ```

2. **Workers Observability telemetry query API** for `runner_bridge_config_refused` and `dispatch_failed`. Worker
   events reach Cloudflare Workers Logs only (no `tail_consumer`, logpush or DSN in `worker.tf`), so this API is the read
   path; assert on the returned `reason`, never read a dashboard:

   ```bash
   obs_query="$(mktemp)"
   to=$(( $(date +%s) * 1000 )); from=$(( to - 3600000 ))
   for ev in runner_bridge_config_refused dispatch_failed workflow_tenant_erased_cancelled; do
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
   `dispatch_failed` with reason `unexpected_status` and `extra.status` 410 is a stray 410 without
   `code: "tenant_erased"`. The request body shape and filter keys follow the Cloudflare Workers Observability API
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
- Plan: `knowledge-base/project/plans/2026-12-17-feat-adr-344-gate3-qualification-report-and-hetzner-tunnel-cutover-plan.md`
  ("Runbook structure", "Infrastructure (IaC)")
- Rulings: `knowledge-base/project/specs/feat-one-shot-14038-gate3-qual-hetzner-tunnel/decision-challenges.md`
  (CTO T2, T3, T4, R1, R2-2, T6, F4a-2, F4b, F5-2, F10b-2, S2, S4, S5, S7)
- Live Gate 3 receipt: <https://github.com/jikig-ai/soleur/issues/14038#issuecomment-7807595409>
- Issues: #14038 (parent), #14326 (runner build), #14327 (cutover execution and sink retirement)
