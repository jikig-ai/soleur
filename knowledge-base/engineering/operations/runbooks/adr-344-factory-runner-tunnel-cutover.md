---
title: "ADR-344 Gate 3: Factory runner tunnel cutover (staging_sink -> hetzner_tunnel)"
category: infrastructure
tags: [adr-344, factory-orchestrator, cloudflare-tunnel, cloudflare-access, hetzner, terraform, cutover, rollback]
date: 2026-12-17
related: [14038, 14326, 14327]
---

# ADR-344 Gate 3: Factory runner tunnel cutover

> **Status, updated 2026-12-20 (#14326, PR #14442).** The runner is built but not provisioned. §2.1 to §3
> (preconditions, Apply 0, A1, A2, A3) and the §7.3 teardown and decommission can run once PR #14442 has merged. Each
> attended apply runs under the two standing operator holds: the dedicated Hetzner project and its token, and the
> attended apply, named per command in-session. §4 to §7.2 and §8 (drain, Apply B, verification, the mode-flip
> rollbacks, sink retirement) stay **not executable** until #14327 adds `var.factory_dispatch_mode`, the runner Worker
> bindings and the §2.3 tooling it owns.
>
> [**Superseded 2026-12-20 (#14326, PR #14442):** the original banner below, kept as the record.]
>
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
`apps/factory-orchestrator/infra/dispatch-sink.tf`) to a dedicated Hetzner runner (built by #14326, provisioned by §3) reached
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

**Variable-gated staging, never `-target`.** #14326 adds `var.runner_stage` and `var.runner_enabled`, committed in
`apps/factory-orchestrator/infra/runner.auto.tfvars` (CTO F11) and never passed with `-var`; #14327 adds
`var.factory_dispatch_mode`, which does not exist yet:

| Variable | Validated values | Default | Drives |
|---|---|---|---|
| `var.runner_stage` | `none`, `access`, `host`, `tunnel_up` | `none` | `count` on the A1 / A2 / A3 resources (#14326) |
| `var.runner_enabled` | `true`, `false` | `false` | `count` on the unstaged resources of ADR-352 D14: the volume, the LUKS key and the runner Doppler project (#14326) |
| `var.factory_dispatch_mode` | `staging_sink`, `hetzner_tunnel` | `staging_sink` | Apply B and its rollback: the `FACTORY_DISPATCH_MODE` binding and the runner bindings on `factory_orchestrator` (#14327) |

Each stage is one full-plan apply of the whole root through `runner-apply.sh` (§3.0). **[Superseded 2026-12-20
(#14326):** the earlier rule that every plan passes both variables with `-var`. The stage now comes only from the
committed tfvars. `runner-apply.sh` refuses a checkout whose copy differs from `origin/main`, and Guard 1 refuses any
change list that is not the committed set, so a plan cannot fall back to `none` silently. The §7.1 to §7.2
commands that still pass `-var runner_stage=` predate this; see the note at the top of §7.**]**

## 1. Topology (built by #14326, provisioned by §3)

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
  plus the `hcloud ~> 1.63` provider in `main.tf` (matching the web-platform lock). **[Updated 2026-12-20 (#14326):**
  as built, also `runner-variables.tf`, `runner-guards.tf`, `runner-volume.tf`, `runner-doppler.tf`,
  `runner-tunnel-up.tf`, `runner-cloud-init.yml`, `runner.auto.tfvars`, `runner-expected-sets.json` and `scripts/`.
  The provider is pinned `~> 1.63.0`, and a `cloudflare.dns` alias manages only the DNS record. PR #14442 adds no
  runner binding to `worker.tf`; #14327 adds them.**]** The Worker bindings in `worker.tf`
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
  **[Superseded 2026-12-20 (#14326, PR #14442):** ADR-352 is `accepted` on that merge and is the ratified contract;
  ADR-344 §2.3.1 points to it. Every terminal runner response is now signed (`runner-to-worker-response`, headers
  `x-soleur-signature` and `x-soleur-timestamp`) and verified by the Worker. The shared code is
  `apps/factory-orchestrator/contract/`.**]**

## 2. Preconditions

The runbook is not executable while any item in this section is false. Each check is agent-run and read-only unless
stated otherwise.

### 2.1 Named hold: dedicated Hetzner project

Hetzner Cloud has no project-create API, so the dedicated runner project and its project-scoped API token cannot be
minted by Terraform. This is a named automation gap, carried on #14326 as an `Operator-authorizes:` hold: the owner
creates the project on the existing Hetzner account and stages its project-scoped token in Doppler
`soleur-infra-privileged/prd` through the `read -rs` pipe (never argv, never a `!` prefix). The Doppler name is chosen
by #14326; this runbook writes it as `HCLOUD_TOKEN_FACTORY`, mapped to `TF_VAR_hcloud_token_factory` (no default, per
`hr-tf-variable-no-operator-mint-default`). **[Updated 2026-12-20 (#14326):** the name is fixed as
`HCLOUD_TOKEN_FACTORY`. Until the token is staged, the provider plans with a placeholder, so Gate 2 applies keep
working; a guard refuses `runner_enabled = true` without a 64-character token, and `runner-apply.sh --preflight`
reads it against the project.**]**

`Gate:` the Doppler name resolves without printing its value:

```bash
doppler secrets get HCLOUD_TOKEN_FACTORY -p soleur-infra-privileged -c prd --plain >/dev/null && echo present
```

### 2.2 Build, location, zone and token preconditions

1. **#14326 build PR merged**, with ADR-352 moved from `proposed` to accepted (execution engine, response signing per CTO S4, restart replay property per
   CTO S7). `Gate:` `gh issue view 14326 --json state --jq .state` prints `CLOSED` and the closing PR is merged.
   **[Updated 2026-12-20 (#14326):** the build PR is #14442. `Gate:` `gh pr view 14442 --json state --jq .state`
   prints `MERGED`, and ADR-352's frontmatter on `main` reads `status: accepted`.**]**
2. **EU location pin (GDPR Chapter V).** `hcloud_server.location` comes from `var.runner_location`, validated to
   `contains(["hel1","fsn1","nbg1"], var.runner_location)`, default `hel1` (Article 30 PA-42 names `hel1`). On the apply
   day the agent re-probes capacity inside that set only, reading `server_types.available` (never `.supported`). If no
   location in the set has capacity for the chosen type, the sequence halts. There is never a non-EEA fallback.
   **[Updated 2026-12-20 (#14326):** the earlier `/v1/datacenters` read is superseded; Hetzner removed that
   endpoint. The probe is part of the preflight, which reads `GET /v1/server_types?name=<committed type>` and takes
   `locations[] | select(.name == <committed location>) | .available`. The committed type is `runner_server_type` in
   `apps/factory-orchestrator/infra/runner.auto.tfvars` (`cpx12` and `cx23` are the allowed values). The preflight prints
   `preflight ok: <type> available at <location>`, or `preflight FAIL: <type> at <location> available=<value>` and
   stops before any write (§3.0).**]**

   ```bash
   doppler run --no-fallback -p soleur -c prd_terraform --only-secrets CF_API_TOKEN_DNS_EDIT,BETTERSTACK_API_TOKEN,BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- \
     doppler run --no-fallback -p soleur-infra-privileged -c prd -- apps/factory-orchestrator/infra/scripts/runner-apply.sh --preflight none
   ```

   On a FAIL before A1, change `runner_server_type` or `runner_location` (EU set only) in a separate tfvars PR that merges
   before the A1 apply, then repeat the preflight. Try the other allowed type at `hel1` first; a location change needs
   `soleur:legal:clo` first. That PR keeps the stage that `main` has: `none` before the A1 tfvars PR merges, `access`
   after it. If no allowed pair has capacity, wait and probe again. After A1 the volume fixes the location
   (`prevent_destroy`), so relocating becomes a §7.3 decommission.
3. **Runner conformance against the golden vectors.** The #14326 runner verifies and produces signatures for every
   vector in `apps/factory-orchestrator/worker/test/fixtures/canonical-hmac-golden-vectors.json` (all four directions),
   in its own CI. `Gate:` the runner suite's golden-vector job is green on the merged #14326 head.
   **[Updated 2026-12-20 (#14326):** the fixture moved to
   `apps/factory-orchestrator/contract/fixtures/canonical-hmac-golden-vectors.json` and covers five directions,
   adding `runner-to-worker-response`. `Gate:` `apps/factory-runner/test/golden-vectors.test.ts` and
   `apps/factory-orchestrator/worker/test/canonical-hmac-golden.test.ts` pass in CI on the merged head.**]**
4. **Bot Fight Mode off on the zone.** Bot Fight Mode can challenge tunnel-routed API traffic before Access evaluates
   the service-token headers, which looks like an Access 403. `apps/web-platform/infra/bot-management.tf` declares
   `fight_mode = false` on `cloudflare_bot_management.soleur_ai`. `Gate:` the live value is `false`:

   ```bash
   doppler run --no-fallback -p soleur -c prd_terraform -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_API_TOKEN_BOT_MANAGEMENT"' \
     | curl -fsS -H @- https://api.cloudflare.com/client/v4/zones/951ce525552201ec6c696b24251abed7/bot_management \
     | jq -e '.result.fight_mode == false'
   ```

5. **Access service-token expiry coverage.** The runner token is created with `duration = 8760h`; expiry looks like any
   403. `Gate:` the Soleur account has an `expiring_service_token_alert` notification policy (the one declared in
   `apps/web-platform/infra/tunnel.tf` as `cloudflare_notification_policy.service_token_expiry` covers only its own
   account's tokens; if the read below finds none on the Soleur account, #14326 adds one in this root), and after A1 the
   runner token's `expires_at` is more than 30 days out. **[Updated 2026-12-20 (#14326):** no policy was added in this
   root. The web root's `service_token_expiry` policy now lives on the Soleur account and is account-wide there, so it
   covers the runner token. If the read finds none, stop: the fix is in `apps/web-platform/infra`, and nothing is
   added here.**]**

   ```bash
   doppler run --no-fallback -p soleur-infra-privileged -c prd -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_FACTORY_API_TOKEN"' \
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
| (viii) | `runner_bridge_config_refused`, `dispatch_failed` (reason `unexpected_status` or `redispatch_unexpected_status`), `dispatch_runner_erased_unconfirmed`, `workflow_tenant_erased_cancelled` and (added 2026-12-25, #14460) `runner_purge_unacknowledged` reach an alert routed to a person (a Worker `tail_consumer` -> Sentry, or a Workers Observability alert). For `runner_purge_unacknowledged`, only `storedResult=runner-acknowledged` is the lower-urgency case (`instanceResult` says what the instance saw, not what the receipt reads); the read token used in [Diagnosis (no SSH)](#diagnosis-no-ssh) has Workers Observability read scope | A synthetic refusal produces a delivered alert | #14327 |
| (ix) | In `hetzner_tunnel` mode the Worker refuses dispatch for any tenantId outside `tenant-staging-*` with a named reason that alerts | A non-synthetic tenantId is refused | #14327 |

**[Updated 2026-12-20 (#14326, PR #14442):** the five #14326 rows are built in code, and each `Gate:` predicate is
proven live only after A3, on synthetic tenants. (ii) and (iii): `apps/factory-orchestrator/worker/scripts/live-runner-dr-drill.ts --live`
seeds a synthetic tombstone through the signed `/v1/purge` and reads `workspace` through a signed `/v1/reconcile`.
(iv): `live-staging-smoke.ts --target runner` and the separate `live-runner-dr-drill.ts`, each of which refuses
every host but `factory-runner-staging.soleur.ai`. The DR drill is a new script, not a mode of
`live-staging-dr-drill.ts`. (vi): a signed reconcile `410` cancels only when the Worker's own tombstone confirms it
(`workflow.ts`). (vii): the six-identifier Vector allowlist in `apps/factory-runner/host/vector.toml`, its drift check
in `host.test.sh`, and the scrub patterns. The marker read is `runner-observability-probe.sh` (Diagnosis step 4).
The #14327 rows are unchanged.**]**

**Tenant admission precondition.** Apply B, every §6 run, and all runner traffic until production authorization admit
synthetic `tenant-staging-*` tenants only. A customer tenant's repository must not be cloned onto this host while PA-42
is not live. Admission for customer tenants stays refused until PA-42 is LIVE and the production-authorization PR
merges. All tenants share the runner's 8 callback send slots (ADR-352, addendum of 2026-12-25), so that PR also decides
a per-tenant share of them before it admits customer tenants.

Also required before §7 R-compromise can complete step 8: an accepted-callback signal. Today the Worker emits only
`callback_refusal` for `/v1/callbacks/stage` (no accepted-callback event), so #14327 adds an accepted-callback event
carrying `runId` and the suspect-marking mechanism. `Gate:` the event name appears in `telemetry.ts` with a test.

**[Added 2026-12-26 (#14460):** the conditional R2 write of the purge receipt has only run against test buckets, and
Apply 0 does not exercise it. It is no precondition: no purge runs before the flip of §5. §6 item 6 checks it
after the flip, before any customer tenant is admitted.**]**

## 3. Apply A: runner bring-up (Apply 0, A1, A2, A3)

**[Updated 2026-12-20 (#14326, PR #14442):** this section is rewritten for the built runner. The earlier
`factory_tf plan -var runner_stage=... -var factory_dispatch_mode=...` and bare `factory_tf apply` commands are
retired. Stage values come only from the committed `apps/factory-orchestrator/infra/runner.auto.tfvars` (CTO F11).
Every apply of this root from Apply 0 on goes through `apps/factory-orchestrator/infra/scripts/runner-apply.sh`
(F24).**]**

**PR cost and resume points (CTO E9).** Bring-up takes three tfvars-only PRs (A1, A2, A3) and one code PR for the
token rehearsal between A1 and A2 (#14450). Apply 0 needs no PR of its
own, because the PR #14442 merge carries it. Each rollback step is one tfvars PR plus its attended apply. The
decommission (§7.3) is two code PRs plus a tfvars change. Two agent-prepared follow-up PRs bracket A1: the heartbeat PR
before it (F23) and the alerts PR after it (F15, F16). Each stage that completes and verifies leaves the root at a safe
resume point. Nothing depends on the host before #14327, so the sequence can stop there and resume at the next row
later. Whether to split the attended session across merges or hold one session open is the operator's call.

| Stage | Lands on `main` first | Attended command | Safe resume point after it |
|---|---|---|---|
| Apply 0 | PR #14442 (`runner_stage = "none"`) | `runner_apply none` (§3.1) | yes: both Worker bundles refreshed, `cloudflare_workflow.runner_purge` created, no runner resource |
| Heartbeat | heartbeat PR in `apps/web-platform/infra` (paused `betteruptime_heartbeat.factory_runner_stg` and its `plugins/soleur/lib/heartbeat-manifest.ts` row) | that root's own apply path | yes: a paused heartbeat pages nobody |
| A1 | tfvars PR: `runner_stage = "access"`, `runner_enabled = true` | `runner_apply access`, then `create-betterstack-source.sh` (§3.2) | yes, once the alerts PR has merged |
| Alerts | alerts PR: the two log alerts in `apps/web-platform/infra/betterstack-logs-alerts.tf` and `RUNNER_BS_TABLE` in `runner-observability-probe.sh` | that root's own apply path | yes |
| Rehearsal | rehearsal PR (#14450): `client_secret_version = 2` and a past `previous_client_secret_expires_at` in `runner-access.tf` | `runner_apply token-rotation` (§3.2) | yes, once it printed `secret=changed`; after `unchanged` or `absent` A2 may go on, but A3 may not |
| A2 | tfvars PR: `runner_stage = "host"`, `runner_commit_sha` (pin rule: §3.3), `runner_betterstack_ingest_host` | `runner_apply host` (§3.3) | yes: host up and logging, no tunnel token yet |
| A3 | tfvars PR: `runner_stage = "tunnel_up"` | `runner_apply tunnel_up`, probes, heartbeat arming (§3.4) | yes: runner reachable through Access, Worker still on the sink |

### 3.0 Shared wrappers and the apply rule

The agent's Bash tool keeps no shell state, so every invocation that calls one of these functions includes the
definitions at its top. `factory_tf` is for **read-only** commands, and it refuses every command it does not list. It
drops every environment variable that is not on its keep list, so Terraform gets the AWS state keys and no other
credential, and a caller's `TF_*` settings have no effect. Terraform also ignores `~/.terraformrc`. The one write to the
state is the `errored.tfstate` recovery below. Every `doppler run` in this runbook passes `--no-fallback`, because the CLI
otherwise writes an encrypted copy of the config to disk:

```bash
RUNNER_DOPPLER_PROJECT=soleur-factory-runner   # fixed by #14326 (ADR-352 D2); its only environment and config is stg

factory_tf() {
  case "$*" in
    "init -input=false -lockfile=readonly" | output | "output "* | "state list" | "state list "* | "show "*) : ;;
    "init -reconfigure -input=false -lockfile=readonly") : ;; # the backend repair below; it moves no state
    "state push errored.tfstate") : ;; # recovery only, under its own authorization hold
    *) printf 'factory_tf: refused: %s\n' "$*" >&2; return 64 ;;
  esac
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- bash -c '
    keep=" HOME PATH LC_ALL AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY TF_WORKSPACE TF_CLI_CONFIG_FILE "
    export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"
    export TF_WORKSPACE=default TF_CLI_CONFIG_FILE=/dev/null
    for n in $(compgen -e); do case "$keep" in *" $n "*) : ;; *) unset "$n" ;; esac; done
    exec terraform -chdir=apps/factory-orchestrator/infra "$@"
  ' _ "$@"
}

# The only apply path (F24). The outer run supplies the Tier-B credentials; the script makes the inner soleur/dev run.
runner_apply() {
  doppler run --no-fallback -p soleur -c prd_terraform --only-secrets CF_API_TOKEN_DNS_EDIT,BETTERSTACK_API_TOKEN,BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- \
    doppler run --no-fallback -p soleur-infra-privileged -c prd -- apps/factory-orchestrator/infra/scripts/runner-apply.sh "$@"
}

# Service tokens on the runner config: a count, and a revoke of every token that proves none is left.
runner_tokens_count() {
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh --count
}
runner_tokens_revoke_all() {
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh --revoke-all
}
```

The `runner_tokens` and `jq 'length'` helpers that §7.2 cites are replaced by `runner_tokens_count`: a reading of
`0` there means the same as `runner_tokens | jq 'length'` printing `0`.

**Once per fresh checkout**, initialize the root before the first run. A bare `terraform init` has no backend
credentials, and it can rewrite the lock file, which `runner-apply.sh` then refuses:

```bash
factory_tf init -input=false -lockfile=readonly
```

**The state backend.** `infra/.terraform/` holds the backend that the last `init` saved, and Terraform uses that one.
If it is not the backend that `main.tf` names, `runner-apply.sh` refuses. This repairs it. It saves the committed backend
again and moves no state:

```bash
factory_tf init -reconfigure -input=false -lockfile=readonly
```

`factory_tf` does not compare the backend itself. After such a refusal, run the repair before any `state` command.

`runner-apply.sh` has three forms (its header is the contract):

- `runner_apply --preflight <stage>` probes every credential against the API it must write, the Hetzner capacity of
  the committed type at the committed location, the DNS record state, the Terraform-owned heartbeat and the
  contract skew. The DNS and heartbeat checks follow the stage's real preconditions: the runner DNS record must be
  absent before `none`, `access` and `host` (A2 creates it) and must be the proxied tunnel CNAME for every set that
  runs with the host already deployed. The heartbeat is required from A1 on, never for Apply 0, where the line reads
  `preflight skip: heartbeat ... required from A1 on (F23)`. When the tunnel record must exist, it runs one
  `terraform output` with the AWS state keys; it runs no other Terraform. The checks of rule 1 come first. After them,
  its only writes are a disposable `factory-runner-preflight-<utc>` tunnel and Doppler project, each created and then
  deleted. It ends `preflight passed`, or it exits non-zero and the sequence stops.
- `runner_apply <set>` plans only. It passes the gates below, prints the change list and the delete count, and runs
  Guard 1 (`runner-plan-shape.sh` against the committed `runner-expected-sets.json`). Then it prints
  `reviewed plan saved: <path>` with the full command that applies it. A run that fails deletes its plan.
- `runner_apply <set> --apply <path>` applies only a plan that this script saved on the app tree that `origin/main`
  holds now; otherwise it says "re-plan" and names the old plan directory to remove. A saved plan holds credentials, so
  also remove one that you will not apply; the plan run prints the `rm` command. The gates and Guard 1 run again. It also
  refuses a plan that does not hold the current credential values, and names the variable. The two Supabase values are
  only checked for presence, so re-plan after a rotation of the `soleur/dev` key. For a plan that deletes or replaces the server, it then pauses the
  heartbeat (`create-betterstack-source.sh --pause`; it refuses to apply if the pause fails) and stops the server
  (Hetzner shutdown and a bounded poll for `off`).
  After a replace it prints the re-arm step; after a removal it prints that the heartbeat stays paused.
  For a set that creates the server (`host`, `host-replace`, `generation-rotation`, `callback-rotation`), it mints the
  runner config's read token into memory and checks that the token reads the A1 secrets. Then it re-plans with the
  token and applies only when the change list equals the reviewed one. After the apply it polls the boot markers and
  counts the tokens.

The gates of a plan or `--apply` run, in order. Each one refuses with a named cause:

- **Tree.** `apps/factory-orchestrator` is byte for byte what `origin/main` holds, with no untracked or ignored file
  except `infra/.terraform/`. Move a file it names out of the checkout; do not delete it. The check runs again around
  each plan and right before the host change and the apply.
- **State backend.** The backend saved in `infra/.terraform/` is the one that `main.tf` names. This is part of the tree
  check. The repair is above.
- **Stage.** The set matches the committed `runner_stage`. `generation-rotation` and `callback-rotation` need `tunnel_up`,
  because they update secrets that exist only at that stage. `host-replace` runs at `host` or `tunnel_up`.
  `token-rotation` runs at `access`, `host` or `tunnel_up`
  ([the procedure](cloudflare-service-token-rotation.md#rotate-the-factory-runner-token)).
- **Credentials.** Everything this set needs is present; a missing one is named and the script exits 10. `set_creds` in
  `runner-apply.sh` decides which set gets which credential.
- **Static window.** `terraform fmt -check -recursive` and `main.test.sh --guard-only` pass. This takes 10 to 30 s.

**Result file (#14501, SHIP-2).** An `--apply` run also writes its own lines to
`$XDG_RUNTIME_DIR/factory-runner-apply/result.<UTC>.<set>.<random>` (mode 0600), one new file per run. A run that is
refused before it takes the reviewed plan writes none, so compare the time in the name. The file holds the
set, the app tree, the start of the apply, the outcome, a pending revoke with the token's slug, and a last line
`exit=<code>`. It never holds a secret value or a log. Read it when the terminal closed or the output was lost. A file
without an `exit=` line means that the run was killed or still runs. A closed output pipe ends the run with exit 141
before the apply; during and after the apply the run goes on and only the file gets the lines. The file is lost at a
reboot and when the last login session of the user ends.

**Dispatch mode (#14501, SHIP-1).** For a set that mints a token, the second plan must hold the same
`factory_dispatch_mode` as the reviewed one. Pass the same `--dispatch-mode` to both runs; otherwise the script refuses
before the apply and revokes the new token.

The static window also compares the runner's base-image digest with `apps/web-platform/Dockerfile`. A digest bump there
without the matching `runner_base_image_digest` default in `runner-variables.tf` therefore blocks every set. The remedy
is a reviewed PR that brings the default into line. There is no bypass flag. Token revocation does not use this wrapper,
so `runner_tokens_revoke_all` still works.

**After a failed apply, stop.** Some of the change list may already be applied. Do not retry, and do not run a rollback
set: Guard 1 admits only the exact committed set, so it refuses both. Keep what the script prints: the errors with the
start of their detail (at most 60 lines), and the last lines about the server. It then deletes its logs and plans. Push
`errored.tfstate` first if it exists (below). Then read what exists with `factory_tf state list`, and get an engineering
ruling on the stage's tracking issue before the next command. For `token-rotation`, use part 5 of
[the rotation procedure](cloudflare-service-token-rotation.md#rotate-the-factory-runner-token) instead.

- **The host.** For a set that deletes or replaces the server, the script shuts the server down before the apply. After a
  failure the server may be off or removed, and it does not start by itself. If the script says that nothing was applied,
  fix the cause, then re-plan and apply the same set again. Or the owner authorizes powering the server on (Hetzner API
  `POST /v1/servers/<id>/actions/poweron`; the `quiesce:` line names the id).
- **The heartbeat.** If the script said that the heartbeat is paused, or was asked to pause, treat it as paused: nothing
  re-arms it. Re-arm it only once a host's heartbeat is `ok`, with the command that the script printed.
- **The minted read token.** The script revokes it by itself only while the apply has not started. After that it keeps
  the token and prints its slug, because a server that this run created reads its secrets with it. Never run
  `--revoke-others` after a failed apply: a host that still runs may use one of the other tokens. Revoke the printed slug
  only if no server from this run exists. Check that in the state and in the printed lines about the server, after the
  `errored.tfstate` push. For a set that replaces the server, compare the server id in the state with the id in the
  `quiesce:` line; the same id is the old server:

  ```bash
  factory_tf show -json | jq -r '.values.root_module.resources[] | select(.address == "hcloud_server.factory_runner[0]") | .values.id'
  ```

  ```bash
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- \
    apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh --revoke-slug '<slug printed by the script>'
  ```

  Authorization hold: the `--revoke-slug` command above revokes a credential. The agent runs it only after the owner names
  this exact command in the session.
- **A host without its volume attachment.** `host-replace` also replaces `hcloud_volume_attachment.factory_runner_state[0]`,
  so Guard 1 refuses it when that attachment does not exist. A host whose attachment failed needs a ruling.

**Signals.** The script waits for the running command before it cleans up, and a closed terminal does not stop an apply.
Ctrl-C also reaches Terraform, which then stops early. The script says which of the two happened: `COMPLETED`, or
`did not complete`, which you treat as a failed apply.

**Run time.** An `--apply` that creates the server can take about 30 minutes, because it waits up to 20 minutes for the
first boot. Run every `--apply` in the background, so that no time limit of a tool stops it, and wait for its exit code.

**A killed run.** A run that ends without its cleanup leaves its plan directories. The next `--apply` of that plan refuses
and names the minted slug if it can read one. Terraform can outlive the script, and the state has no lock: first make sure
that no `runner-apply.sh` and no `terraform` process of that run is left. Read `apply.log` in every
`$XDG_RUNTIME_DIR/factory-runner-apply/plan.*` directory. For a set that creates the server, it is not in the directory of
the reviewed plan but in a second one, which no message names. Do not copy its resource ids: one of them is the tunnel
secret. Then follow "After a failed apply" above, and remove the directories last, because they hold credentials.

**`errored.tfstate`.** If a failed apply could not upload its state, Terraform leaves it in
`apps/factory-orchestrator/infra/errored.tfstate`. That file can be the only record of what the apply created, and it
holds secret values. Do not delete it. Every run refuses while it exists. Push it, never with `-force`, then read the
state back:

```bash
factory_tf state push errored.tfstate
factory_tf state list
```

Authorization hold: the `state push` above overwrites the remote state of the root. The agent runs it only after the
owner names this exact command in the session.

Remove the file only after the push succeeded and the list shows the resources of the failed apply. Then follow "After
a failed apply" above:

```bash
shred -u apps/factory-orchestrator/infra/errored.tfstate
```

Rules for every run:

1. **The committed stage is the stage.** The script fetches `origin/main` and refuses unless the checkout's
   `apps/factory-orchestrator` equals it, and unless the set matches the committed `runner_stage`. It never takes
   `-var runner_*` and never takes `-target`. A stage change or rollback step is therefore a reviewed tfvars PR
   that merges before its attended apply. Before you merge any change to `runner_commit_sha`, check it with the pin
   rule in §3.3.
2. **No `--dispatch-mode` before #14327.** The script passes that flag to Terraform as `-var factory_dispatch_mode=`,
   and the variable does not exist until #14327 adds it, so the plan would fail. §5 is its first use.
3. **`steady` for everything else (F24).** From A1 on, every apply of this root that is not a runner stage step goes
   through `runner_apply steady`, Gate 2 Worker deploys included. Its committed set allows zero changes to any
   runner-owned address and prints the others. A merged edit to `runner-cloud-init.yml`, the commit SHA, the digest
   or `WORKER_ORIGIN` therefore cannot replace the host outside an attended, quiesced host-stage run. No other
   apply path exists, except the pre-A1 rollback in §3.1.
4. **Environment.** `XDG_RUNTIME_DIR` is on a tmpfs (the plan is written there; the script checks the file system type),
   and no `TF_LOG*` variable is set (provider logs carry the token-bearing `user_data` in cleartext; the script refuses).
   The script drops `SSH_AUTH_SOCK`, so `git fetch origin main` must work without an SSH agent. Check it once per machine:

   ```bash
   env -u SSH_AUTH_SOCK git fetch origin main
   ```

5. **The heartbeat is paused before the host goes away.** `runner-apply.sh` pauses it itself before any set that
   deletes or replaces the server (`rollback-host-to-access`, `host-replace`, `generation-rotation`,
   `callback-rotation`), because the replace window of about 5 to 10 minutes exceeds the 180 s grace. After a replace,
   re-arm it once the new host's heartbeat is `ok`, with the §3.4 arm form that the script prints. Only §7.3 step 1,
   which takes the host's secrets away before any `runner_apply` run, pauses it by hand:

   ```bash
   doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_API_TOKEN -- \
     doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/create-betterstack-source.sh --pause
   ```

6. **Drain precondition (#14327 inherits).** Before #14327 the runner holds no work, and the quiesce inside
   `runner-apply.sh` is enough. Once the Worker dispatches to the runner (after Apply B), any set that deletes or
   replaces the server must first drain: no `running` rows (read through reconcile), and dispatch paused by the
   #14327 mode switch.
7. **Record every go before the command runs.** Record each owner go for a stage apply or live vendor command on the
   tracking issue before the command runs.

Each stage's change list must equal its committed expected set, and the delete count must be `0` unless the set is a
rollback whose expected set names the deletions. Guard 1 enforces this; any refusal stops the sequence.

**A Worker change between a stage PR and its apply.** The plan then holds the stage's rows and an update of a Worker
bundle. The stage set refuses the Worker row, and `steady` refuses the runner rows, so no set admits the plan. To avoid
this, run `runner_apply steady` before you merge a stage PR, and apply what it lists. If it has happened and
the stage's apply has not started, merge a PR that restores the previous values in `runner.auto.tfvars`, apply the Worker
change with `runner_apply steady`, then land the stage PR again. If that apply started and did not end `exit=0`, do not
restore the values: follow "After a failed apply". After a go (rule 7), the apply counts as started unless the run
printed a refusal before the line `set <set> on app tree`, or its result file exists and holds no
`apply of set <set> started` line; the file goes away with the login session, so a missing file proves nothing.

### 3.1 Preflight and Apply 0

Preconditions: PR #14442 has merged (§2.2 item 1) and hold 1 is done (§2.1; the preflight fails without
`HCLOUD_TOKEN_FACTORY`). The heartbeat PR is not a precondition of Apply 0: it must merge, and its root must create the
paused heartbeat, before A1 (F23), and the preflight requires the heartbeat from A1 on.

```bash
bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check
runner_apply --preflight none
runner_apply none
```

Run `build-worker.ts --check` here even though the wrapper runs the static window: the window skips bundle parity when
`bun` is not on its PATH.

Expected: `build-worker.ts --check` exits 0, every preflight line reads `preflight ok:` except the heartbeat line,
which reads `preflight skip:`, and the last reads `preflight passed`. The change list is the committed `none` set: in-place updates of
`cloudflare_workers_script.factory_dispatch_sink` and `cloudflare_workers_script.factory_orchestrator` (both bundles
refresh), and creates of `cloudflare_workflow.runner_purge` and `terraform_data.runner_guard[0]`. The delete count is
`0`.

```bash
runner_apply none --apply <path printed by the plan>
```

Authorization hold: the Apply 0 command above refreshes the live staging Worker and sink bundles. The agent runs it
only after the owner names this exact command in the session.

Verify Apply 0 (read-only): Diagnosis (no SSH) step 1 prints `staging_sink`, and the sink-pinned smoke exits 0 with the
signed sink 202:

```bash
doppler run --no-fallback -p soleur -c dev_factory_staging -- bun apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts --live
```

**Rollback of PR #14442.** Both arms were rehearsed offline on 2026-12-20 in scratch copies of the tree. `<squash>` is
the merge's squash commit.

- **Before A1** (only Apply 0 has run, so state holds only `terraform_data.runner_guard[0]` and
  `cloudflare_workflow.runner_purge` from this PR): merge `git revert <squash>` as a PR. Later PRs that touch the same
  files are reverted first, newest first. The #14501 guards PR is one of them. This lists them:

  ```bash
  git log --oneline <squash>..origin/main -- apps/factory-orchestrator apps/factory-runner
  ```

  The revert also removes `runner-apply.sh` and the Guard 1 table, so this one apply runs without the wrapper. It uses
  the function below. Terraform gets the credentials that the reverted root needs and no others, and it always uses the
  `default` workspace. Use it in this arm only:

  ```bash
  factory_tf_pre_a1() {
    doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY,CF_FACTORY_API_TOKEN,DOPPLER_TOKEN_TF -- bash -c '
      keep="HOME PATH LC_ALL AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY TF_WORKSPACE TF_CLI_CONFIG_FILE TF_VAR_cf_factory_api_token TF_VAR_doppler_token_tf"
      export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"
      export TF_VAR_cf_factory_api_token="${CF_FACTORY_API_TOKEN:?}" TF_VAR_doppler_token_tf="${DOPPLER_TOKEN_TF:?}"
      export TF_WORKSPACE=default TF_CLI_CONFIG_FILE=/dev/null
      for n in $(compgen -e); do case " $keep " in *" $n "*) : ;; *) unset "$n" ;; esac; done
      exec doppler run --no-fallback -p soleur -c dev --only-secrets NEXT_PUBLIC_SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY \
        --preserve-env="${keep// /,}" \
        -- bash -c '"'"'export TF_VAR_factory_supabase_url="${NEXT_PUBLIC_SUPABASE_URL:?}" TF_VAR_factory_supabase_service_role_key="${SUPABASE_SERVICE_ROLE_KEY:?}"
          unset NEXT_PUBLIC_SUPABASE_URL SUPABASE_SERVICE_ROLE_KEY ${!DOPPLER_@}
          exec terraform -chdir=apps/factory-orchestrator/infra "$@"'"'"' _ "$@"
    ' _ "$@"
  }
  ```

  In a checkout of the merged revert, run `factory_tf init -input=false -lockfile=readonly` (§3.0), then
  `factory_tf_pre_a1 plan -input=false -out=<tmpfs dir>/revert.tfplan`. Read the change list with
  `factory_tf show -json <plan> | jq -r '.resource_changes[] | select(.change.actions != ["no-op"]) | "\(.change.actions | join(",")) \(.address)"'`.
  Apply with `factory_tf_pre_a1 apply <plan>` only when that list is exactly the expected plan: deletes of
  `terraform_data.runner_guard[0]` and `cloudflare_workflow.runner_purge`, and in-place updates of both
  `cloudflare_workers_script` bundles. No `prevent_destroy` resource is in state yet, so the plan cannot stop on one.
  The same Apply 0 authorization hold applies.
- **After A1:** do not revert. A full revert would drop the `prevent_destroy` resources (the Doppler project, the `stg`
  environment, the LUKS key and the volume) from the configuration, and the apply would stop on them. In one PR
  instead:
  1. Restore `apps/factory-orchestrator/worker/` from `<squash>^` on top of `HEAD`, keeping
     `apps/factory-orchestrator/contract/`.
  2. In `infra/worker.tf`, also remove the `RUNNER_PURGE_WORKFLOW` binding and `cloudflare_workflow.runner_purge`,
     because the restored Worker does not export `RunnerPurgeWorkflowEntrypoint`.
  3. Update the pins that `main.test.sh` then fails on: the `RUNNER_PURGE_WORKFLOW` binding closed set, the workflow
     closed set and its `seen_workflows` floor, and mutation rows M90 to M92. Also drop
     `cloudflare_workflow.runner_purge` from the `none` set in `runner-expected-sets.json` and from
     `RCS_GUARD3_EXPECTED_NODES` in `tests/runner-closed-sets.sh`.
  4. Rebuild both bundles. Run the worker suite and `build-worker.ts --check`. Adjust
     `apps/factory-runner/test/worker-runner.integration.test.ts`, which imports the Worker.
  5. In `scripts/runner-plan-shape.sh`, drop `cloudflare_workflow.runner_purge` from `OBLIGATIONS` and drop both
     `DEEP_ALLOW` triples, which name the workflow and the Worker binding that step 2 removes. Keep
     `cloudflare_workflow` in `NONRUNNER_TYPES`: `cloudflare_workflow.factory_run` still uses that type. Update the
     rows that pin these values in `scripts/runner-scripts.test.sh` and `tests/runner-closed-sets.sh`.
  6. Run `main.test.sh` and `runner-scripts.test.sh` and fix any pin they still report.
  7. After the PR merges, apply it with the committed set `revert-worker`. Do not use `steady`: it refuses to delete
     `cloudflare_workflow.runner_purge`. The set touches no runner-owned address, so it runs at any committed stage:

     ```bash
     runner_apply --preflight revert-worker
     runner_apply revert-worker
     ```

     Expected set (committed `revert-worker`): the delete of `cloudflare_workflow.runner_purge`, and in-place updates
     of `cloudflare_workers_script.factory_dispatch_sink` and `cloudflare_workers_script.factory_orchestrator`.

     ```bash
     runner_apply revert-worker --apply '<path printed by the plan>'
     ```

     The Apply 0 authorization hold applies to this command. The runner resources stay unchanged, and with the old
     Worker nothing dispatches to the host. To retire the host after that, follow §7.3. Later Worker deploys go through
     `runner_apply steady` again.

### 3.2 A1: Access app, policy and service token, plus the unstaged volume and Doppler project

Preconditions:

- the A1 tfvars PR (`runner_stage = "access"`, `runner_enabled = true`) has merged;
- the location is final. A1 creates the `prevent_destroy` volume, so `runner_location` is fixed from here on, and
  relocating afterwards means a decommission. §2.2 item 2 must pass for the committed type and location. If it
  fails, follow that item before the A1 apply.

```bash
runner_apply --preflight access
runner_apply access
```

Expected set (committed `access`): creates of `cloudflare_zero_trust_access_application.factory_runner[0]`,
`cloudflare_zero_trust_access_policy.factory_runner[0]`, `cloudflare_zero_trust_access_service_token.factory_runner[0]`,
`random_password.runner_dispatch_hmac_secret[0]` and its three Worker-side copies in `soleur/dev_factory_staging`
(`doppler_secret.runner_worker_access_client_id[0]`, `doppler_secret.runner_worker_access_client_secret[0]`,
`doppler_secret.runner_worker_dispatch_hmac_secret[0]`). On this first `runner_enabled` apply it also creates the
unstaged resources of ADR-352 D14: `doppler_project.factory_runner[0]`, `doppler_environment.factory_runner_stg[0]`,
`random_password.runner_luks_key[0]`, `doppler_secret.runner_luks_key[0]` and `hcloud_volume.factory_runner_state[0]`.
The delete count is `0`. Nothing on `factory_orchestrator`, the sink or the `factory_staging_dispatch` Access trio
changes. The runner Access application sets `service_auth_401_redirect = true`, which `main.test.sh` pins.

```bash
runner_apply access --apply <path printed by the plan>
```

Authorization hold: the A1 apply above creates Access-family resources, which halt a routine apply under ADR-331, and
a billable volume. The agent runs it only after the owner names this exact command in the session (record the go first,
§3.0 rule 7).

Then wire the Better Stack source. The script finds or creates the log source `soleur-factory-runner-stg` and finds the
Terraform-owned heartbeat; it refuses to create the heartbeat. It writes `BETTERSTACK_INGEST_TOKEN` and
`BETTERSTACK_HEARTBEAT_URL` into `soleur-factory-runner/stg`. It prints only the source id, the ingest host, the table
identifier and the heartbeat id, never a token. It creates the source in `eu-central-1a` with 90 days of retention, and
it refuses a found or created source with another region or retention before it writes to Doppler:

```bash
doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_API_TOKEN -- \
  doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/create-betterstack-source.sh
```

Authorization hold: the command above creates a Better Stack log source and writes two secrets. The agent runs it
only after the owner names this exact command in the session (record the go first, §3.0 rule 7).

A source's region cannot be changed. If the script refuses a source for its region, delete that source by the id in the
message, then run the script again. Do not use `runner-decommission-offtf.sh` for this: it also pauses the heartbeat and
revokes the read tokens. A token that an earlier run wrote stays in Doppler until the new run overwrites it. The command
deletes only a source named `soleur-factory-runner-stg`, because the same API token also reaches the production sources:

```bash
doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_API_TOKEN -- bash -c '
  [[ "$1" =~ ^[0-9]+$ ]] || { echo "refused: not a source id" >&2; exit 64; }
  url="https://telemetry.betterstack.com/api/v2/sources/$1"
  api() { printf "Authorization: Bearer %s\n" "$BETTERSTACK_API_TOKEN" | curl --disable --noproxy "*" --proto "=https" --max-time 30 -fsS -H @- "$@"; }
  name="$(api "$url" | jq -r .data.attributes.name)"
  [ "$name" = soleur-factory-runner-stg ] || { echo "refused: source $1 is not soleur-factory-runner-stg" >&2; exit 1; }
  api -X DELETE "$url" && echo "deleted source $1"
' _ '<source id>'
```

Authorization hold: the command above deletes a log source and its logs. The agent runs it only after the owner names
this source and its id in the session (record the go first, §3.0 rule 7).

Verify A1 (read-only). The hostname has no DNS record until A2, so A1 is verified through the API. The paired edge
probes run after A2 (§3.3), before any connector exists:

```bash
doppler run --no-fallback -p soleur-infra-privileged -c prd -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_FACTORY_API_TOKEN"' \
  | curl -fsS -H @- "https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/access/apps" \
  | jq -e '[.result[] | select(.domain == "factory-runner-staging.soleur.ai" and .service_auth_401_redirect == true)] | length == 1'
```

Then re-run the §2.2 item 5 expiry predicate against the new runner token's `expires_at`.

**Rehearsal of the token rotation (#14450).** The in-place rotation of this token is unproven live, and nothing uses the
token before A3, so rehearse it now. Merge the rehearsal PR: `client_secret_version = 2` and a
`previous_client_secret_expires_at` in the past. Apply it before the A2 PR merges, because no set admits both changes at
once:

```bash
runner_apply token-rotation
runner_apply token-rotation --apply '<path printed by the plan>'
```

Authorization hold: the `--apply` command above replaces the runner's Access client secret. The agent runs it only after
the owner names this exact command in the session.

`Gate:` the run prints `secret=changed`, and the last line of its `result.*` file (§3.0) is `exit=0`, or `exit=130` or
`exit=143` after a signal. Record both on #14503. For any other result use part 5 of
[the rotation procedure](cloudflare-service-token-rotation.md#rotate-the-factory-runner-token):

- `secret=unchanged` or `secret=absent` on this first apply blocks A3, not A2: the JWT probe of A3 reads this pair.
- If the API refuses the past expiry, nothing was rotated: commit a near expiry with the same version, and record that
  `/rotate` is then the only way to end an old secret at once.

**Open the alerts PR (F15, F16).** The agent prepares it from the values printed above. It is a code PR in two roots:

- `apps/web-platform/infra/betterstack-logs-alerts.tf`: a committed local `factory_runner_stg_source_id` holding
  the printed source id, plus two `logtail_exploration` and `logtail_exploration_alert` pairs keyed by it. They have
  the `soleur-egress-gw-probe-silent-prd` shape: `threshold`, `higher_than 0`, `check_period = 300`,
  `on_missing_data = "treat_as_zero"`, and email to the owner.
- `apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh`: `RUNNER_BS_TABLE` set to the printed table
  identifier. Until then the probe and the boot poll inside `runner-apply.sh` exit 3.

The two alert queries (Vector ships the journald identifier as the lowercase field `syslog_identifier`):

```sql
-- soleur-factory-runner-callback-abandoned-stg: any abandoned callback (query_period 300)
SELECT toDateTime({{end_time}}) AS time, count(*) AS value
FROM {{source}}
WHERE dt BETWEEN {{start_time}} AND {{end_time}}
  AND JSONExtractString(raw, 'syslog_identifier') = 'factory-runner'
  AND position(JSONExtractString(raw, 'message'), '"event":"callback_abandoned"') > 0

-- soleur-factory-runner-heartbeat-rows-silent-stg: fewer than 1 runner_heartbeat row in 15 min (query_period 900)
SELECT toDateTime({{end_time}}) AS time, if(count(*) < 1, 1, 0) AS value
FROM {{source}}
WHERE dt BETWEEN {{start_time}} AND {{end_time}}
  AND JSONExtractString(raw, 'syslog_identifier') = 'factory-runner-heartbeat'
  AND position(JSONExtractString(raw, 'message'), 'event=runner_heartbeat') > 0
```

The second alert catches a dead Vector, or a wrong ingest token or host, while the uptime heartbeat stays green. It
reads 1 until the host exists. The heartbeat timer emits one `runner_heartbeat` line every 60 s from the A2 boot on, so
the alerts PR creates this alert with `paused = true`, and a one-line follow-up unpauses it after the first rows arrive
(§3.3). The alerts PR merges before the A2 apply, because the A2 boot poll reads the runner table through the probe.

### 3.3 A2: host, zero-inbound firewall, volume attachment, tunnel, tunnel config, DNS

**Pin rule.** `runner_commit_sha` must contain PR #15077, at A2 and at every later pin change including a rollback: an
older commit puts the unit with the 3g memory cap on a 2 GB host. Check the pin before you merge the PR that sets it:

```bash
git grep -h -e '--memory ' <pin> -- :/apps/factory-runner/host/factory-runner.service
```

It prints the unit's `--memory` line. `1g` is good; `3g` or no output is too old. A `fatal:` line means that the commit is not in
your clone: run `git fetch origin main` and repeat. A PR that later changes this limit also updates the value here.

Merge the A2 tfvars PR: `runner_stage = "host"`, `runner_commit_sha` = a 40-hex commit that is an ancestor of
`origin/main`, and `runner_betterstack_ingest_host` = the ingest host that §3.2 printed. The `host` preflight then
requires zero `factory-runner-staging.soleur.ai` records, because this apply creates the record; an existing record is
a collision and stops the run.

```bash
runner_apply --preflight host
runner_apply host
```

Expected set (committed `host`): creates of `hcloud_server.factory_runner[0]` (location from `var.runner_location`),
`hcloud_firewall.factory_runner[0]` with zero inbound rules, `hcloud_volume_attachment.factory_runner_state[0]` (the
volume itself is unstaged and is never deleted by a stage change), `random_id.runner_tunnel_secret[0]`,
`cloudflare_zero_trust_tunnel_cloudflared.factory_runner[0]`,
`cloudflare_zero_trust_tunnel_cloudflared_config.factory_runner[0]` (ingress for the hostname to the localhost runner
service, catch-all `http_status:404`), the proxied `cloudflare_dns_record.factory_runner[0]` (through the
`cloudflare.dns` alias and `CF_API_TOKEN_DNS_EDIT`) and `terraform_data.runner_host_inputs[0]`. There is no
`hcloud_network` membership. The delete count is `0`. `user_data` never carries the tunnel token or any secret value;
the read token reaches the host in it as a minted, config-scoped Doppler token (ADR-352 D2).

```bash
runner_apply host --apply <path printed by the plan>
```

Authorization hold: the A2 apply above creates a billable host and a tunnel. The agent runs it only after the owner
names this exact command in the session.

What the apply step does after the owner's go: it mints the read token (the previous token is kept), checks it
against the Doppler download API for `RUNNER_LUKS_KEY`, `BETTERSTACK_INGEST_TOKEN` and `BETTERSTACK_HEARTBEAT_URL`,
re-plans with it and applies. Then it polls the runner table for the `factory-runner-boot` marker and the phase-1
`secrets_latched` marker, and on expiry it prints the last marker seen and the remaining causes. Last, it counts the
tokens and revokes the others once a `runner_heartbeat` row has arrived. If none has arrived yet, it prints the
`--revoke-others <slug>` command to run once one does.

Verify A2 with the paired Access probes (read-only). No connector runs yet, so a request that got past Access would
surface as a Cloudflare tunnel error (502 / 530 / 1033), never as an Access 401 or 403. Both probes must return 401 or
403 from Access; a 404, 5xx, 3xx or 2xx fails the step. A 302 means the runner Access application lacks
`service_auth_401_redirect = true`, which `main.test.sh` pins, so treat it as a defect in a code PR, never as a pass:

```bash
a2_body="$(mktemp)"
curl -s -o /dev/null -w '%{http_code}\n' https://factory-runner-staging.soleur.ai/
curl -s -o "$a2_body" -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' --data '{}' \
  https://factory-runner-staging.soleur.ai/v1/dispatch
grep -cE 'stale_execution_epoch|tenant_erased|invalid_signature' "$a2_body" || true
rm -f "$a2_body"
```

The `grep` count must be `0`: a runner reason code in the POST body means the request reached an origin. Then
`runner_apply --preflight steady` must pass with `host` committed; it now reads the record back as exactly one
proxied CNAME to `<runner_tunnel_id>.cfargotunnel.com`. The `user_data` of `hcloud_server.factory_runner` in state is a digest, not the
rendered template. Once `runner_heartbeat` rows arrive, open the one-line follow-up that unpauses the heartbeat-rows
alert of the alerts PR.

A2 rollback, on any failed check after an A2 apply that succeeded in full (after a failed or partial apply, stop as §3.0
says): merge a tfvars PR lowering `runner_stage` to `"access"`, then run
`runner_apply rollback-host-to-access` and its `--apply` under the same hold. The `--apply` pauses the heartbeat
before it removes the host (§3.0 rule 5). Its committed set
deletes exactly the A2 resources and never the volume.

### 3.4 A3: the three runner-config secrets, then cloudflared

Precondition: the rehearsal of §3.2 passed its `Gate:`. When part 5 of the rotation procedure asks for a set that replaces
the token, A3 waits for it.

Merge the A3 tfvars PR (`runner_stage = "tunnel_up"`), then:

```bash
runner_apply --preflight tunnel_up
runner_apply tunnel_up
```

Expected set (committed `tunnel_up`): creates of `doppler_secret.runner_tunnel_token[0]` (`TUNNEL_TOKEN`),
`doppler_secret.runner_dispatch_hmac_secret[0]` (`FACTORY_RUNNER_DISPATCH_HMAC_SECRET`) and
`doppler_secret.runner_callback_hmac_secret[0]` (`CALLBACK_HMAC_SECRET`) in `soleur-factory-runner/stg`. The delete
count is `0`. `WORKER_ORIGIN` is not a secret: it is templated into `runner-cloud-init.yml`.

```bash
runner_apply tunnel_up --apply <path printed by the plan>
```

Authorization hold: the A3 apply above makes the runner reachable through the tunnel. The agent runs it only after the
owner names this exact command in the session.

The secret wait: the host's `factory-runner-secrets` unit polls every 60 s and logs a `secrets_waiting` marker until
the three names appear, then starts the runner and `cloudflared`. After the apply, the script counts the read tokens. It
revokes none at this stage, because `tunnel_up` mints none. If more than one is live, it prints a `pending revoke` line
with the `--revoke-others <slug>` command. The slug to keep is the one printed by the
run that created the server now in the state, also if that run ended as a failed apply that a ruling completed. Run that
command once the heartbeat is `ok`; it revokes credentials, so the agent runs it only after the owner names it in the
session. `Gate:` exactly one service token then remains on the runner config:

```bash
runner_tokens_count
```

Expected output: `1`.

Verify A3 (read-only):

1. Tunnel connections, through the Cloudflare API (`runner_tunnel_id` is a root output):

   ```bash
   TUNNEL_ID=$(factory_tf output -raw runner_tunnel_id)
   doppler run --no-fallback -p soleur-infra-privileged -c prd -- bash -c 'printf "Authorization: Bearer %s\n" "$CF_FACTORY_API_TOKEN"' \
     | curl -fsS -H @- "https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/cfd_tunnel/${TUNNEL_ID}/connections" \
     | jq -e '[.result[].conns[]?] | length >= 1'
   ```

2. Origin Access enforcement (ADR-352 D14 item (a)). Expected `probe=1 http=401 verdict=ok` (the runner's
   `invalid_signature`) and `probe=2 http=401|403 verdict=ok` (the Access edge), exit 0:

   ```bash
   doppler run --no-fallback -p soleur -c dev_factory_staging -- apps/factory-orchestrator/infra/scripts/runner-access-jwt-probe.sh
   ```

3. Both §3.3 paired probes still return Access 401 or 403 with a running connector.
4. Runner logs in Better Stack: the probe prints `<emitter> <needle> rows=<n>` for each selector and exits 0 only
   when all three match: `runner_heartbeat` from `factory-runner-heartbeat`, `sweeper_run` from `factory-runner`,
   and cloudflared's configuration line carrying `"required":true`. A row counts only when its decoded
   `syslog_identifier` is that emitter:

   ```bash
   doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh
   ```

5. The runner smoke and DR drill, on synthetic tenants only. Each exits 0. `FACTORY_RUNNER_TUNNEL_URL` is not a
   Doppler secret before #14327, so it is passed inline:

   ```bash
   doppler run --no-fallback -p soleur -c dev_factory_staging -- env FACTORY_RUNNER_TUNNEL_URL=https://factory-runner-staging.soleur.ai/v1/dispatch \
     bun apps/factory-orchestrator/worker/scripts/live-staging-smoke.ts --target runner --live
   doppler run --no-fallback -p soleur -c dev_factory_staging -- env FACTORY_RUNNER_TUNNEL_URL=https://factory-runner-staging.soleur.ai/v1/dispatch \
     bun apps/factory-orchestrator/worker/scripts/live-runner-dr-drill.ts --live
   ```

Authorization hold: item 5 sends live signed requests to the runner. The agent runs each command only after the owner
names it in the session.

**Arm the heartbeat** once items 1 to 5 pass. The status read is read-only. The arm form unpauses the monitor so it can
page, and it needs the owner's typed go. Give it a 300 s timeout:

```bash
doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN_READONLY -p soleur -c prd_terraform -- \
  env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
  'BS_TOKEN="$BETTERSTACK_API_TOKEN_READONLY" exec bash apps/web-platform/infra/arm-heartbeats.sh --status soleur-factory-runner-stg'
doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN -p soleur -c prd_terraform -- \
  env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c \
  'ARMED_UNCONFIRMED="$HOME/.arm-one-books" BS_TOKEN="$BETTERSTACK_API_TOKEN" exec bash apps/web-platform/infra/arm-heartbeats.sh --arm-one soleur-factory-runner-stg --id <id from status>'
```

Then open the A3 flip PR for #14504. It changes the `factory_runner_stg` row of `plugins/soleur/lib/heartbeat-manifest.ts`
from `feeder: none` to a fed row and cites three pieces of evidence: the `arm-one-result ... outcome=armed` line, a
`--status` read showing `paused=false`, and a `runner-observability-probe.sh` read with at least two `runner_heartbeat`
rows since the arm.

Then flip the three runner rows of `knowledge-base/operations/expenses.md` from `approved-not-billing` to `active`.

A failed check stops the sequence. After an A3 apply that succeeded in full, the rollback is a tfvars PR lowering `runner_stage` to `"host"`, then
`runner_apply rollback-tunnel_up-to-host` and its `--apply`, which deletes exactly the three A3 secrets. After a failed
or partial A3 apply, stop as §3.0 says.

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

Apply B goes through `runner_apply steady` with `--dispatch-mode` (§3.0). It requires that the token rehearsal has passed
(§3.2). It cannot run before #14327 merges three things:

- the `factory_dispatch_mode` variable, which `--dispatch-mode` sets;
- the allowlist entries for each `worker.tf` reference to a runner-defined value, in both `runner-plan-shape.sh` and
  `tests/runner-closed-sets.sh` (ADR-352, "Apply B (#14327) (ARC-2)"). Without them, `steady` and the static window
  refuse the new bindings;
- the row `cloudflare_workers_script.factory_orchestrator` (`update`) in the set `token-rotation`: the new binding of the
  client secret changes with every rotation, so Guard 1 would refuse the next one without it.

`runner_stage = "tunnel_up"` is committed (§3.4). Pre-checks (read-only) and the plan, all on the apply checkout:

```bash
bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check
runner_apply steady --dispatch-mode hetzner_tunnel
```

Expected set: an in-place update of `cloudflare_workers_script.factory_orchestrator` only, and a delete count of `0`.
`steady` admits other non-runner changes and prints them, so read the list: any other row stops the step. Then check
that the plan carries the local bundle:

```bash
PLAN='<path printed by the plan>'
LOCAL=$(sha256sum apps/factory-orchestrator/worker/dist/index.js | cut -d' ' -f1)
PLANNED=$(factory_tf show -json "$PLAN" | jq -r '.resource_changes[] | select(.address == "cloudflare_workers_script.factory_orchestrator") | .change.after.content_sha256')
test "$LOCAL" = "$PLANNED" && echo bundle-match
```

`bundle-match` must be printed. The drain gate (§4) holds at the time of the apply, and §2.2 item 8 is true for the
bundle in `dist/index.js`.

```bash
runner_apply steady --dispatch-mode hetzner_tunnel --apply '<path printed by the plan>'
```

Authorization hold: the Apply B command above moves staging dispatch onto the runner. The agent runs it only after the
owner names this exact command in the session, and only with the drain-gate reading from §4 recorded on #14327.

From Apply B on, every plan of this root that is not a §7 mode flip passes `--dispatch-mode hetzner_tunnel`, until
#14327 commits the mode. Without the flag Terraform uses the default, `staging_sink`, and the plan moves dispatch back to
the sink.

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
   **[Added 2026-12-26 (#14460):** then check the conditional R2 write of the purge receipt. Use a
   `tenant-staging-dr-*` tenant that no earlier erase used: the erase check refuses other new names, and an old receipt
   would make the first write a replacement. Erase it, wait until the Diagnosis step 2 query returns
   `runner_purge_acknowledged` for it, then read the receipt `v1/erased-tenants/<tenantIdHash>.runner-receipt.json` and
   note its `lastAt`. Only then repeat the signed erase request, and wait for the second event. The `hetzner_tunnel`
   variant of the DR drill (tooling (iv), #14327) provides the commands that read the R2 object and send one signed erase.
   `Gate:` the first erase creates the receipt, the second replaces it (its `lastAt` is later than the noted one), and
   each erase has its own `runner_purge_acknowledged`. This proves that R2 accepts both conditions (absent, same etag),
   not that it refuses one that does not hold.**]**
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

**[Updated 2026-12-20 (#14326, PR #14442):** the `factory_tf plan -var runner_stage=...` commands in §7.1 and §7.2
predate the committed tfvars and `runner-apply.sh`, and they can no longer run as written. Each stage change is a
reviewed tfvars PR plus the matching `runner-apply.sh` set (§3.0), and `-var factory_dispatch_mode` needs #14327. The
committed sets that replace them are `rollback-tunnel_up-to-host`, `rollback-host-to-access`, `rollback-access-to-none`
and, for §7.2 step 2, `callback-rotation`, which moves the callback secret, its Doppler copy and the host in one plan.
#14327 rewrites §7.1 and §7.2 with the mode variable. §7.3 is already rewritten.**]**

**[Updated 2026-12-23 (#14501):** `callback-rotation` needs `runner_stage = "tunnel_up"` committed (§3.0), not the `host`
stage that §7.2 step 2 names, and Guard 1 admits only its exact changes. After step 1 rotated the tunnel secret, the plan
also updates `doppler_secret.runner_tunnel_token[0]`, so Guard 1 refuses the set. Step 2 then needs a committed set that
holds that update too, in a reviewed PR (#14327 rewrites §7.2). Any set that replaces the host destroys its disk, so take
the step 5 snapshot first.**]**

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
   **[Added 2026-12-26 (#14450):** only step 5 repairs this. While `runner_stage` stays above `none`, every plan holds a
   create of the deleted token, and no committed set admits it. For a leak of this one token use part 4 of
   [the rotation procedure](cloudflare-service-token-rotation.md#rotate-the-factory-runner-token).**]**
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

### 7.3 Normal teardown and decommission (no credential is suspected)

**[Updated 2026-12-20 (#14326, PR #14442):** rewritten for the built runner. Every step lowers the committed stage
by a reviewed tfvars PR and then runs the matching `runner-apply.sh` rollback set (§3.0). The earlier
`factory_tf plan -var runner_stage=...` forms and `TEARDOWN_MODE` are retired. The decommission step that this section
used to defer to #14326 is step 5.**]**

Use this order whenever the runner is removed outside §7.2. Two rules: revoke runner-held credentials first, and never
leave a public route to the hostname without its Access application. Each step is one tfvars PR (steps 2 to 4) or
code PR (step 5) plus its attended run, and each completed step is a safe resume point.

1. **Return dispatch to the sink first** if the Worker is in `hetzner_tunnel` mode (after #14327 Apply B; #14327 owns
   that flip and its drain). Before #14327 the Worker never left `staging_sink`, so skip this step. Pause the
   heartbeat now (§3.0 rule 5), because steps 2 and 3 take the host's secrets and then the host away.
2. **Revoke runner-held credentials.** The read token is not a Terraform resource (ADR-352 D2), so revoke it first,
   then lower the stage to `host` in a tfvars PR. The command ends with a zero-token check that gates the rest of this
   step:

   ```bash
   runner_tokens_revoke_all
   runner_apply rollback-tunnel_up-to-host
   ```

   Expected set (committed `rollback-tunnel_up-to-host`): deletes of the three A3 secrets only. Apply with
   `runner_apply rollback-tunnel_up-to-host --apply <path printed by the plan>`.
3. **Remove the DNS route, tunnel ingress, tunnel and host while Access still stands.** Lower the stage to `access` in
   a tfvars PR, then:

   ```bash
   runner_apply rollback-host-to-access
   ```

   Expected set (committed `rollback-host-to-access`): deletes of exactly the A2 resources. The volume stays, and its
   attachment goes. The apply quiesces the server first. Apply with `--apply <path>`, then confirm that the hostname
   no longer resolves (read-only):

   ```bash
   curl -fsS -H 'accept: application/dns-json' 'https://cloudflare-dns.com/dns-query?name=factory-runner-staging.soleur.ai&type=A' \
     | jq -e '(.Answer // []) | length == 0'
   ```

   The 30-day decommission deadline of ADR-352 D11 starts at this apply, because the sweeper cannot age out `ops` rows
   on a detached volume. Record the due date on the teardown issue.
4. **Remove the Access application last.** This step runs only after step 3's resolution check passes. Lower the stage
   to `none` in a tfvars PR, keeping `runner_enabled = true` so that the unstaged resources survive until step 5:

   ```bash
   runner_apply rollback-access-to-none
   ```

   Expected set (committed `rollback-access-to-none`): deletes of the Access application, policy and service token,
   the dispatch HMAC `random_password` and its three Worker-side copies in `soleur/dev_factory_staging`. Apply with
   `--apply <path>`. Then confirm that only the host-lifetime secrets remain, names only (read-only):

   ```bash
   doppler run --no-fallback -p soleur-infra-privileged -c prd -- bash -c 'set -euo pipefail; export DOPPLER_TOKEN="$DOPPLER_TOKEN_TF"
     doppler secrets -p "$1" -c stg --only-names --json' _ "${RUNNER_DOPPLER_PROJECT:?}" | jq -r 'keys[]'
   ```

   Expected: `DOPPLER_*` names plus `RUNNER_LUKS_KEY`, `BETTERSTACK_INGEST_TOKEN` and `BETTERSTACK_HEARTBEAT_URL`,
   nothing else.

   Bring-up from this point needs a new committed set in a reviewed PR. The `access` set also creates the five unstaged
   resources (§3.2), which still exist here, so Guard 1 refuses it.
5. **Decommission** (due within 30 days of step 3). It removes the volume, the LUKS key, the runner Doppler project,
   the Better Stack source and the heartbeat:
   1. The off-Terraform half pauses the heartbeat first, then deletes the log source `soleur-factory-runner-stg`,
      then revokes every read token on `soleur-factory-runner/stg` and proves that none is left. It never deletes the
      heartbeat, which is Terraform-owned (F23):

      ```bash
      doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_API_TOKEN -- \
        doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/runner-decommission-offtf.sh --confirm soleur-factory-runner-stg
      ```

   2. Code PR 1 sets `delete_protection = false` on `hcloud_volume.factory_runner_state` in `runner-volume.tf`. It
      applies through `runner-apply.sh`.
   3. Code PR 2 removes `prevent_destroy` from the unstaged resources and sets `runner_enabled = false` in
      `runner.auto.tfvars`. Its apply deletes the volume, the LUKS key and its Doppler secret, the `stg` environment
      and the runner Doppler project.
   4. A web-root code PR removes the heartbeat, last, after the applies of code PRs 1 and 2. It deletes the
      `betteruptime_heartbeat.factory_runner_stg` block (`apps/web-platform/infra/factory-runner-heartbeat.tf`), its
      `heartbeat-manifest.ts` row, the two log alerts once #14504 part 2 has added them, and the
      `F23 heartbeat (#14504)` section of `runner-scripts.test.sh`, lowering `RS_MIN_CASES` by the rows it deletes.
      It KEEPS the `-target` line of every resource it deletes in `apply-web-platform-infra.yml`: a bare `-target` on
      an address with no configuration plans its destroy, while without it Terraform plans "No changes" and leaves the
      resource in state. The destroy guard counts those deletes, so the merge commit carries a line containing exactly
      `[ack-destroy]`, which acks every delete the apply's plan counts. The control before the merge is therefore that
      the PR deletes nothing else: its review checks that the diff removes only the resources named above. The merge
      starts the apply, so nothing after it can stop a wrong delete. After the apply, read its log and confirm that it
      destroyed exactly `betteruptime_heartbeat.factory_runner_stg` (plus the two log alerts, once part 2 has added
      them). Any other destroyed address is an incident: restore it by a PR. A follow-up PR drops those `-target` lines only after
      that apply logs `Destruction complete` for each. The three expense rows become `retired`.

   No committed Guard 1 set covers the applies of code PRs 1 and 2 today: `steady` allows no runner-owned change,
   and no `decommission-*` set exists in `runner-expected-sets.json` or in `runner-apply.sh`'s set list. Each of the
   two code PRs therefore also adds its own expected set, set name and credential row (`set_creds` and its suite table),
   and the apply uses that set.

Authorization hold for §7.3: each apply and each script run above deletes runner resources. The agent runs each only
after the owner names that exact command in the session.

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
   doppler run --no-fallback -p soleur -c dev_factory_staging -- bash -c 'curl -fsS "$WORKER_ORIGIN/health"' | jq -r '.dispatchMode'
   ```

2. **Workers Observability telemetry query API** for `runner_bridge_config_refused`, `dispatch_failed`,
   `dispatch_410_unparseable_body`, `dispatch_runner_erased_unconfirmed` and `workflow_tenant_erased_cancelled`, and
   (added 2026-12-20, #14326) `dispatch_response_signature_invalid`, `reconcile_response_signature_invalid`,
   `dispatch_runner_busy_exhausted`, `dispatch_attempt_in_flight`, `timeout_ms_exceeds_hetzner_tunnel_cap`,
   `runner_purge_acknowledged`, `runner_purge_unacknowledged` and (added 2026-12-25, #14460)
   `runner_purge_receipt_conflict`. Worker
   events reach Cloudflare Workers Logs only (no `tail_consumer`, logpush or DSN in `worker.tf`), so this API is the read
   path; assert on the returned `reason`, never read a dashboard:

   ```bash
   obs_query="$(mktemp)"
   to=$(( $(date +%s) * 1000 )); from=$(( to - 3600000 ))
   for ev in runner_bridge_config_refused dispatch_failed dispatch_410_unparseable_body dispatch_runner_erased_unconfirmed workflow_tenant_erased_cancelled \
     dispatch_response_signature_invalid reconcile_response_signature_invalid dispatch_runner_busy_exhausted dispatch_attempt_in_flight \
     timeout_ms_exceeds_hetzner_tunnel_cap runner_purge_acknowledged runner_purge_unacknowledged runner_purge_receipt_conflict; do
     jq -n --arg ev "$ev" --argjson from "$from" --argjson to "$to" '{
       queryId: "factory-runner-cutover", view: "events", limit: 100,
       timeframe: {from: $from, to: $to},
       parameters: {needle: {value: $ev}, filterCombination: "and", filters: [
         {key: "$metadata.service", operation: "eq", type: "string", value: "soleur-factory-orchestrator-staging"}]}}' > "$obs_query"
     doppler run --no-fallback -p soleur-infra-privileged -c prd -- bash -c 'printf "Authorization: Bearer %s\nContent-Type: application/json\n" "$CF_FACTORY_API_TOKEN"' \
       | curl -fsS -H @- -X POST --data-binary @"$obs_query" \
           https://api.cloudflare.com/client/v4/accounts/66d4f93f7397f196544e9fe84c3557c2/workers/observability/telemetry/query \
       | jq -r --arg ev "$ev" '
           if .success != true then error("query failed: \(.errors | tojson)") else .result.events.events end
           | length as $n
           | [.[]?.source | if type == "string" then (fromjson? // empty) else . end
           | objects | select((.tags? | objects | .event?) == $ev)
           | "\(.tags.reason // "none") \(.extra // {} | tojson)"]
           | "\($ev): \(length) event(s) in \($n) returned row(s), \(group_by(.) | map("\(length)x \(.[0])"))"'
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
   runner's claim as false) or `tombstone_unavailable` (no tombstone dependency wired). A
   `dispatch_response_signature_invalid` or `reconcile_response_signature_invalid` event is a runner response whose
   `runner-to-worker-response` signature failed (forged, replayed, or a secret mismatch after a rotation). A
   `runner_purge_unacknowledged` event with reason `deadline_exceeded` means `RunnerPurgeWorkflow` gave up after
   23 h 30 min without an acknowledgement that covers the current erase; it can follow an acknowledgement of an earlier
   one. Other reasons have other causes. When the event carries
   `storedResult`, the R2 receipt `v1/erased-tenants/<tenantIdHash>.runner-receipt.json` reads that value, which can be
   `runner-acknowledged` from an earlier instance of the same erase. Reason `acknowledged_before_erase` means that the
   last attempt before the deadline was acknowledged but had started before the current erase (an instance retries such an
   attempt by itself, #14460). For both reasons, unless `storedResult` is `runner-acknowledged`, that erase has no
   acknowledgement: repeat the signed erase request, which schedules the next `purge-<tenantIdHash>-rN` instance because
   this one has finished, until `reschedule_cap_exhausted`. A `runner_purge_acknowledged` event with
   `receipt: "earlier"` means that the stored receipt of this erase came from another instance; its `attempts` are the stored
   ones, and the event has no counts. The counts of any other such event are those of the last attempt, so they are 0
   when an earlier one already deleted everything. With neither event, read the R2 receipt: a `runner-unacknowledged`
   one can be interim until 23 h 30 min after the instance started, so widen `from` to cover that. No receipt, or one
   with a `lastAt` before `erasedAtIso`, can mean that no attempt was acknowledged yet. Without `storedResult`
   (`purge_workflow_threw`, `reschedule_cap_exhausted`, a parameter refusal) the event says nothing about
   the receipt: read the R2 object. An acknowledged receipt counts for the current erase only if its `lastAt` is not
   before `erasedAtIso` in `v1/erased-tenants/<tenantIdHash>.tombstone`; without a readable tombstone it proves nothing.
   One `runner_purge_receipt_conflict` is a harmless race that the step retries. Repeated ones for one `tenantIdHash`
   mean that R2 does not accept the condition that `mode` names: `create` (no object yet) or `replace` (same etag). The other new events are named for their cause: a busy runner past the retry
   budget, an attempt already in flight, and a stage timeout above the tunnel cap. The request body shape and filter keys follow the Cloudflare Workers Observability API
   reference and were not exercised against the live API on 2026-12-17; precondition (viii) pins this call in a
   committed script. **[Updated 2026-12-26 (#14460):** Workers Logs nest the event name and `reason` under `tags`, so
   the request searches for the name with `needle` (full text over all fields) and `jq` keeps the exact matches. `needle`
   was not tried live either: until precondition (viii) is met, "0 event(s)" is no proof that the event did not
   fire. Many returned rows with 0 events mean that `jq` did not find the event name where it looks. The output holds
   `runId` and `tenantIdHash`: do not post it publicly.**]**

3. **Cloudflare API tunnel-connections endpoint** for the runner tunnel: the §3.3 command. An empty `conns` list with
   the host running means cloudflared cannot read its token (check step 4) or the tunnel secret was rotated.

4. **Better Stack** for the runner host's cloudflared and runner-service identifiers (precondition (vii)).
   **[Updated 2026-12-20 (#14326):** the `RUNNER_CLOUDFLARED_ID` and `RUNNER_SERVICE_ID` placeholders are replaced by
   the real identifiers. The runner host ships six `SyslogIdentifier` values through Vector to its own source
   `soleur-factory-runner-stg`, in its own table: `factory-runner` (the container), `cloudflared`,
   `factory-runner-luks`, `factory-runner-secrets`, `factory-runner-boot` and `factory-runner-heartbeat`. Vector
   rebuilds each event from an allowlist, so the identifier arrives as the lowercase field `syslog_identifier`. The
   table identifier is the committed `RUNNER_BS_TABLE` in `runner-observability-probe.sh`, landed by the post-A1
   alerts PR (§3.2), and the probe exits 3 until then.**]**

   **[Updated 2026-12-20 (#14326, review fix PR-07):** besides the six identifiers, Vector ships PID-1 failure rows
   about the runner's own units (its `include_matches.UNIT` arm): "Dependency failed", "Failed to start", "Failed with
   result". These arrive with `syslog_identifier = 'systemd'` and the unit in the field `unit`, so a filter on the six
   names never shows them. Routine PID-1 rows (PRIORITY 6: Starting, Started, Deactivated, Consumed) are dropped on the
   host. Query shape: `syslog_identifier = 'systemd' AND unit LIKE 'factory-runner%'`; with the third form below, add
   `--grep systemd` and print `\(.unit)` beside the identifier.**]**

   **[Updated 2026-12-20 (#14326, review fix PR-11):** do not use `--grep systemd`. It matches every runner row,
   because the allowlist puts a `systemd_unit` key in every event and `betterstack-query.sh` greps the whole `raw`
   JSON. With `--limit 200`, routine heartbeat and sweeper rows can then push the PID-1 rows out of the result. Grep
   the message text that only failure rows carry (`LIKE` is case-sensitive, so `Failed` and `failed` are both
   needed), then keep only the `systemd` identifier in jq:

   ```bash
   doppler run --no-fallback -p soleur -c prd_terraform -- scripts/betterstack-query.sh --table <RUNNER_BS_TABLE> --since 1h \
     --grep 'Failed' --grep 'failed' --grep 'Main process exited' --limit 200 \
     | jq -r '.raw | fromjson | select(.syslog_identifier == "systemd") | "\(.unit) \(.message)"'
   ```

   The kept PID-1 window is PRIORITY 0-5, so the NOTICE (5) row "Main process exited ... FAILURE" ships too.**]**

   ```bash
   doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh
   doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh \
     --event factory-runner-boot=event=boot --event factory-runner-secrets=event=secrets_latched --since 1h
   doppler run --no-fallback -p soleur -c prd_terraform -- scripts/betterstack-query.sh --table <RUNNER_BS_TABLE> --since 1h \
     --grep factory-runner-luks --grep factory-runner-secrets --grep factory-runner-boot --limit 200 \
     | jq -r '.raw | fromjson | "\(.syslog_identifier) \(.message)"'
   ```

   The first form reads the three default selectors: `runner_heartbeat`, `sweeper_run` and cloudflared's
   `"required":true` configuration line, the only observable sign that origin Access is enforced. Each `--event
   <emitter>=<needle>` selector counts a row only when its decoded `syslog_identifier` equals the emitter (#8875), and
   the probe exits 0 only when every selector matched. In the third form, `<RUNNER_BS_TABLE>` is the committed constant. Rows are
   double-encoded JSON, so decode them before matching, and field-isolate on `syslog_identifier` (see the header of
   `scripts/betterstack-query.sh`). Boot-time causes in order: a `factory-runner-luks` error (unlock or mount failed),
   `factory-runner-secrets` `secrets_waiting` with its `reason` (`token_rejected`, `secrets_missing`, Doppler
   unreachable; before A3 the runner phase waits by design), then no `factory-runner-boot` marker at all (Vector never
   started or the host has no egress). The heartbeat's failed-beat line carries `/health`'s `store`, `secrets`,
   `fresh_store` and `clock_synced` values. A Bot Fight Mode challenge shows as an Access-looking 403 with no runner log
   line; re-run the §2.2 item 4 check. An expired Access token shows the same way; re-run the §2.2 item 5 check.

   Abandoned and retried callbacks (added 2026-12-26, #14460):

   ```bash
   doppler run --no-fallback -p soleur -c prd_terraform -- scripts/betterstack-query.sh --table <RUNNER_BS_TABLE> --since 1h \
     --grep callback_abandoned --grep callback_retry --limit 200 \
     | jq -r '.raw | fromjson | select(.syslog_identifier == "factory-runner") | .message'
   ```

   `callback_retry` is sampled: one delivery logs its 1st and every 20th retry per reason. `callback_abandoned` is not.
   Its reason `deadline_passed_unsent` means that this delivery sent nothing; one before a restart or a re-send may have.
   `deadline_passed` means that this delivery sent at least once, or that a restart found the deadline already passed.
   `http_409`, `http_404`, `http_410`, `http_400` and `http_413` are the Worker's answer.

   **[Updated 2026-12-21 (#14326, review fix AN-1):** the failed-beat line does not tell the whole story for two
   state-store signals. Read both from Better Stack:

   | Signal | What it means | Where it shows |
   | --- | --- | --- |
   | `/health` `store: "check_failed"` with `store_reason: "state_mount_check_failed_<code>"` (`<code>` lowercased: `eacces`, `eloop`, ...) | The `lstat` of the mount sentinel under the state directory failed for a reason other than "absent". While it lasts, each dispatch is refused with `state_store_unavailable`. The open store handle and its stages are kept. `/health` is non-200, so the heartbeat withholds its beat. | The failed-beat line shows `store=check_failed` but not `store_reason`, because `heartbeat.sh` does not copy that key. The reason reaches Better Stack only on the `factory-runner` service's sampled `invariant_violation` line: the first line of a run, then every Nth. |
   | `invariant_violation` `reason: "state_mount_lost"` | The sentinel vanished under an open store: the volume was unmounted or the LUKS mapping dropped. The runner aborted its in-process stages and deliveries and closed the store. It answers `store: "unmounted"` until a remount reopens the store and reruns startup recovery. | The `factory-runner` log line only. The next failed beat shows `store=unmounted`. Check `factory-runner-luks` rows in the same window. |

   ```bash
   doppler run --no-fallback -p soleur -c prd_terraform -- scripts/betterstack-query.sh --table <RUNNER_BS_TABLE> --since 1h \
     --grep state_mount_ --limit 200 \
     | jq -r '.raw | fromjson | select(.syslog_identifier == "factory-runner") | .message'
   ```

   **]**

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
- ADR-352: `knowledge-base/engineering/architecture/decisions/ADR-352-factory-runner-execution-engine-and-runner-contract.md`
  (`accepted` on the merge of PR #14442; `## Addendum — 2026-12-20 (#14326): as built`)
- Build plan and rulings: `knowledge-base/project/plans/archive/20261221-170000-2026-12-20-feat-factory-runner-build-adr-352-plan.md`,
  `knowledge-base/project/specs/archive/20261221-170000-feat-one-shot-14326-factory-runner-build/decision-challenges.md` (CTO F11, F15, F16,
  F23, F24, E9)
- Issues: #14038 (parent), #14326 (runner build), #14327 (cutover execution and sink retirement)
