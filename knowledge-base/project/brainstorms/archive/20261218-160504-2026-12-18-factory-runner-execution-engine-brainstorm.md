---
date: 2026-12-18
issue: 14326
epic: 14038
branch: feat-factory-runner-adr-14326
pr: 14360
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Factory runner execution engine (ADR-344 Gate 3 follow-through)

## What We're Building

An ADR for the dedicated Hetzner **factory runner**, the service the ADR-344 Factory Orchestrator Worker sends agent stages to in `hetzner_tunnel` mode. The ADR settles the execution engine, the runner side of the wire contract (ADR-344 §2.3.1, still "Worker-side contract v0 (proposed)"), the runner's state, its erasure duties, its logging, and the minimal v1 build.

This PR is **design only**: ADR plus spec. The build is a later PR under #14326. This was the operator's decision on 2026-12-18 ("Design now, build later").

## Why This Approach

- **Engine: a thin, separate runner service.** It ships one `synthetic` engine behind a `StageEngine` interface. The dispatch envelope carries IDs only (`apps/factory-orchestrator/worker/src/contracts.ts:250-272`), ADR-349 opencode is still synthetic-only with its flag off, and `agent-runner.ts` imports the Supabase service client, BYOK decrypt, ws-handler and `@sentry/nextjs` (`apps/web-platform/server/agent-runner.ts:7,17,30,38`). Repackaging that file would put web-platform's service-role and key-management credentials on the runner.
- **Why not reuse now:** even the lightest reusable piece, `opencode-launcher.ts`, drags in `observability.ts` (Sentry, pino, the `@/` alias) and `buildAgentSandboxConfig`. The bwrap sandbox is also host-coupled: `/usr/bin/bwrap`, seccomp BPF, an AppArmor profile, and Docker seccomp applied only by web-platform Terraform.
- **The real engine comes later,** by extracting the launcher, route-config and sandbox-config modules into a package free of those dependencies. That is a web-platform refactor and a production-authorization gate.
- **Why design now, build later:** the CPO points out the sink carries zero customer data and is synthetic-only. Its PQC exception exists only because the zone still allows TLS 1.2, so renewing it is a ledger date change. The runner, by contrast, is a new host plus two operator-attended steps, for an orchestrator that is not on the Segment B Partner #1-5 path.

## Key Decisions

| # | Decision | Ruled by |
|---|----------|----------|
| D1 | Engine: thin service `apps/factory-runner/` behind a `StageEngine` interface. v1 has only a `synthetic` engine: a fixture git repo per `opKey`, a deterministic commit giving `headSha`, then a signed callback. No model and no network except the callback. Alternatives rejected: repackaging `agent-runner.ts`, a standalone runtime that re-implements the bwrap hardening, and opencode-launcher as a library today. | CTO agent, 2026-12-18 |
| D2 | Isolation: its own Hetzner project and host, tunnel, Access app, and a Doppler config `dev_factory_runner` read with a config-scoped token. No `hcloud_network`. No credential shared with web hosts. | CTO agent, 2026-12-18 |
| D3 | Runtime: TypeScript on Node 24, using web-platform's pinned base image, with `node:sqlite`, tests under `bun test`, and a digest-pinned image. Changing the image means replacing the host. | CTO agent, 2026-12-18 |
| D4 | One shared HMAC module: move the builder and verifier from `worker/src/workflow.ts:223-350` to `apps/factory-orchestrator/contract/canonical-hmac.ts` (Web Crypto only). The Worker and the runner both import it and both run the shared golden vectors. Credential-path tests get new synthesized vectors with material of at least 32 bytes, flagged `credentialGrade: true`, because the existing vectors' material is under 32 bytes. | CTO agent, 2026-12-18 |
| D5 | Response signing **now**. Add direction `runner-to-worker-response`, using the dispatch HMAC secret and echoing the request nonce, with 2 new golden vectors. The Worker requires a valid signature on reconcile 200 and dispatch 410; a missing or invalid one maps to `probe_error` or `failed`. | CTO agent, 2026-12-18 |
| D6 | Replay across restarts: nonces persist in SQLite (WAL, `synchronous=FULL`) and commit in the same transaction as the `opKey` row, before any 2xx. Rows are pruned after 600 s. A brand-new database refuses requests timestamped before `created_at + 300 s` (503 `nonce_store_fresh`). A2 destroys the old host before creating the new one. | CTO agent, 2026-12-18 |
| D7 | State: one SQLite file holds `ops` (keyed by `opKey`), `nonces` and `erased_tenants`. Dispatch inserts its row before answering 202. 409 `stale_execution_epoch` or `duplicate_in_flight`. On restart, running rows become completed with `runner_restart_aborted`, the workspace is deleted, and reconcile answers `found_completed`. Every reconcile reply echoes `opKey`, `runId`, `executionEpoch` and `stageAttempt`. | CTO agent, 2026-12-18 |
| D8 | Storage: the workspace root is a 2 GiB tmpfs (`noexec,nosuid,nodev`). SQLite lives on a 10 GB `hcloud_volume` with LUKS inside the guest, following the git-data host pattern. In staging the key comes from the runner's Doppler config. Keyward key release is a production gate. | CTO agent reconciling CLO, 2026-12-18 |
| D9 | Tenant IDs: `erased_tenants` and `ops` store only the unsalted SHA-256 `tenantIdHash`, as the Worker does. The raw ID lives only in process memory during a stage. The erased-tenant record expires after 30 days, and a retry refreshes it without resetting it. | CLO + CTO, 2026-12-18 |
| D10 | Purge: a signed `POST /v1/tenants/<id>/purge` aborts the tenant's stages and deletes their workspaces. Its 200 is signed. The erase cascade records "runner-acknowledged", never "verified". The cascade writes the Worker's R2 tombstone before calling purge. | CTO + CLO, 2026-12-18 |
| D11 | Lifetime cap: the runner refuses a stage `timeoutMs` above 23 h (400 `stage_timeout_exceeds_runner_cap`), and the Worker clamps to the same in `hetzner_tunnel` mode. A workspace lives at most 23 h 30 min. A sweeper runs at startup and every 15 minutes. | CLO + CTO, 2026-12-18 |
| D12 | Logs: fields are limited to event, reason, `opKey`, `runId`, `tenantIdHash` and the route template. Never request bodies, headers, IPs, raw tenant IDs, URL paths, repository or author data, prompts, model output, child-process output, or credentials. journald uses `Storage=volatile`, `RuntimeMaxUse=64M`, `MaxRetentionSec=7day`. Better Stack is the durable copy via the Vector allowlist plus its drift fixture, at a level the shipper keeps. | CLO + CTO, 2026-12-18 |
| D13 | Admission: synthetic `tenant-staging-*` tenants only, until PA-42 is LIVE and a production-authorization PR merges. | Prior CLO ruling (#14323) |
| D14 | Infra shape for the build PR: A1, A2 and A3 gated by `var.runner_stage` (never `-target`), EU location pin `hel1`/`fsn1`/`nbg1` (default `hel1`, no fallback), zero-inbound firewall, cloud-init only, the smallest shared-vCPU x86 type, and one host. | CTO agent + #14326 comments |
| D15 | Sequencing: ADR and spec now; build later. Renew the sink PQC exception once before 2027-03-06, with tracking moved to #14327. #14326 drops to p3. Set a renew-or-retire reminder for about 2027-02-20. | Operator, 2026-12-18 (on CPO advice) |
| D16 | In the ADR, everything the build delivers is marked PLANNED: the golden-vector pass, the Better Stack test marker, cloudflared origin-side Access JWT validation (option name to be checked against provider docs), HMAC extraction, response signing and reply binding. ADR-344 §2.3.1 stays "v0 (proposed)" until the build merges. | CTO agent, 2026-12-18 |

> **Superseded 2026-12-18 (PR #14360 review):** D10's purge route is `POST /v1/purge` carrying only `tenantIdHash`
> (ADR-352 § Wire contract: `/v1/purge`).
>
> **Superseded 2026-12-18 (#14326, plan-time measurement), as to two rows above, kept verbatim:** D2's
> `dev_factory_runner` would be a branch of `soleur/dev` and would inherit 62 web-platform secret names, so ADR-352 D2
> gives the runner the root config of its own Doppler project instead. D11's "the Worker clamps" is not how the Worker
> bounds a stage: it refuses above `MAX_STAGE_TIMEOUT_MS`, and ADR-352 D11 keeps a refusal at 23 h (PLANNED).

Visual design: not applicable. There is no UI surface.

## Non-Goals

- The opencode/bwrap engine, GitHub repository credentials and model credentials. These are production-authorization gates.
- Keyward-style secret and key release instead of Doppler tokens. Production gate.
- The production hostname `factory-runner.soleur.ai`, high availability, and multiple hosts.
- Any `docs/legal/*`, Article 30 register, posture row or ledger edit in this PR. Those land with the build PR, worded "fires on the merge of PR #N".
- Executing the cutover (#14327).

## Open Questions

- Which cloudflared or provider option name gives origin-side Access JWT validation. This is a lookup to do at plan time against the provider docs.
- Roadmap placement of the factory orchestrator is still open (#14343 item 3). It needs a `soleur:product-roadmap` run. (out of scope)

## User-Brand Impact

- **Artifact:** the factory runner design (ADR) for `factory-runner-staging.soleur.ai`, its `/v1/dispatch`, `/v1/reconcile` and `/v1/tenants/<id>/purge` endpoints, and its workspace and state storage.
- **Vector:** a runner that kept a tenant's workspace or identifier after erasure, logged raw identifiers or agent output, or accepted a replayed dispatch would be a silent Art. 17 or integrity failure that one affected user could surface.
- **Threshold:** single-user incident.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

**Summary:** The CTO ruled a thin separate runner with a synthetic engine, a shared Web-Crypto HMAC module, response signing now, SQLite on a LUKS volume for replay and dedupe, tmpfs workspaces, and a 23 h cap. ADR-first is sound as long as build items are written as PLANNED.

### Product

**Summary:** Not on the Segment B Partner #1-5 path. The recommendation is to write the ADR now, park the build, and renew the sink exception once. No user-facing consequence. This settles #14343 items 1, 2 and 4 (#14326 to p3, both issues kept in Post-MVP, and the deadline tied to the sink decision rather than the runner). Item 3 (roadmap) stays open.

### Legal

**Summary:** A separate Hetzner project under the same account does not change processor posture, provided the owner is the signing account, the location is EU-only, and there are no foreign members. The ADR must state workspace lifetime, encrypted storage, the hashed erased-tenant record, and log exclusions. The ADR and the staging build do not depend on L1a (#14053), but production authorization needs EC-1..EC-5 extended to the runner. Add the EC-4 runner limb to the counsel brief or #14053. Run `soleur:gdpr-gate` at plan Phase 2.7.

## Capability Gaps

None. Evidence: the HMAC module passes all 8 golden vectors unchanged under Node (CTO scratchpad run). `node:sqlite` already runs in production (`ci-deploy.sh:3785`). The LUKS volume pattern exists at `apps/web-platform/infra/cloud-init-git-data.yml:14,1074`. The Vector allowlist is at `apps/web-platform/infra/vector.toml:426-428`.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
