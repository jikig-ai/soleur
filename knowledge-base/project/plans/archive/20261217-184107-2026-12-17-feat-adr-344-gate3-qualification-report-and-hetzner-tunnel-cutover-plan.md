---
title: "feat(arch): ADR-344 Gate 3 qualification report, Hetzner runner tunnel cutover plan, and Gate 3 closeout prerequisites"
date: 2026-12-17
slug: feat-adr-344-gate3-qualification-report-and-hetzner-tunnel-cutover
branch: feat-one-shot-14038-gate3-qual-hetzner-tunnel
issue: 14038
closes: []
related: [13980, 14038, 14053, 14260, 14273, 14309, 14323, 14326, 14327]
type: feat
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# ADR-344 Gate 3 qualification report and Hetzner runner tunnel cutover plan

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). (No `spec.md` exists for this branch.)

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** 12 (Proposed Solution, Technical Approach, Runner wire contract, Runbook structure, Observability,
Encryption Posture, Guard Contract 1-4, Test Scenarios, Acceptance Criteria, User-Brand Impact, Dependencies & Risks,
Scope Check)
**Agents used:** a general-purpose verify-the-negative and citation pass, a general-purpose post-edit self-audit,
security-sentinel, observability-coverage-reviewer, test-design-reviewer, soleur:engineering:cto (rulings S1-S8, O1).
Context7 hit its quota; the Cloudflare Workflows replay claim was checked against the Cloudflare "Rules of Workflows"
page instead (code outside `step.do` can run again on restart, and completed steps are cached by name), which supports
the F4a-2 and F10b-2 deferrals.

### Key Improvements

1. The runner-credential reuse set now covers `FACTORY_SUPABASE_SERVICE_ROLE_KEY`. A drift test pins it to every
   `secret_text` binding in `worker.tf`, and runner values need at least 32 bytes (CTO S1, S5).
2. The dispatch 410 body check mirrors `case 409` (`isRecord` inside `try`), so a hostile body cannot throw. The guard
   now has hostile-body, oversize (declared and streamed) and redispatch stray-410 tests (CTO S3; Tests 11a-11d).
3. R-compromise revokes the credentials the runner holds before rotating anything, and destroys the host through
   `var.runner_stage`, not an API delete (CTO S2).
4. Observability is honest about the gap: Worker events reach Cloudflare Workers Logs only. The read path is the
   telemetry query API, and log shipping plus person-routed alerting are `Gate:` preconditions (vii) and (viii) before
   the mode flip. Refusal and stray-410 events now carry `collidingVarA`/`collidingVarB` and `extra.status`.
5. The Guard mutation rows that would have survived as equivalent mutants were rewritten, and new rows were added:
   - credential ordering with unset credentials;
   - an empty-string presence check;
   - a duplicate-detection membership check;
   - the oversize 410 read;
   - `rawUrl` returned instead of the rebuilt URL.
   Golden vectors now store the canonical pre-image and an externally generated hex.

### New Considerations Discovered

- Runner responses are unsigned in contract v0. The #14326 ADR decides on response signing before production
  authorization (CTO S4).
- The "Post-MVP / Later" milestone was due 2026-05-29 and is now overdue. It gives the 2027-03-06 sink PQC expiry no
  protection.
- A stray 410 on the redispatch ends `redispatch_unexpected_status`, not `dispatch_unexpected_status`.
- Host normalization is correct today, but the expected results were taken from bun's URL parser. Parity with workerd
  is unverified.

## Overview

Record the ADR-344 Gate 3 evidence gathered so far (live staging IaC convergence, live DR and privacy drill) in a
committed qualification report, and plan the cutover of the Factory Orchestrator's dispatch path from the
disposable staging sink to a live Hetzner runner reached through a Cloudflare Tunnel (`hetzner_tunnel` mode of
`runner-tunnel-bridge.ts`). Enumerate the remaining Gate 3 closeout prerequisites. Legal lockstep work stays out of
scope.

## Research Insights

### Premise Validation (Phase 0.6)

- **#14038** is OPEN (`tracking`, Phase 4 milestone). Its comment trail confirms Gate 1 (PR #14050), Gate 2 (PR #14213 live
  smoke, PR #14236 closeout + Gate 2 report), Gate 3 offline prep (PR #14260), staging Supabase TF wiring (PR #14273),
  the `fetch_redirect_error` pin (PR #14309, merged 2026-12-17 13:03Z) and the live Gate 3 receipt
  ([issuecomment-7807595409](https://github.com/jikig-ai/soleur/issues/14038#issuecomment-7807595409): 32 resources at
  0 drift; `live-staging-dr-drill.ts --live` exit 0, DR-1..DR-7 PASS, cleanup `postgresOk: true`, `r2Ok: true`). The
  brief's context claims hold.
- **#14053** (L1a legal) is OPEN and stays out of scope.
- **Draft PR #14323** is this branch's own PR (collision pre-check hit is self). No other open PR names #14038.
- **Cited symbol `hetzner_tunnel`** exists on `origin/main` in
  `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts` and is wired in `cf-runtime.ts` (`resolveRunnerBridgeConfig`,
  `createRunnerTunnelBridge`). **The premise "cut over to the live Hetzner runner" is a build-shaped premise, not a
  flip-shaped one:** no production runner implements `/v1/dispatch` or `/v1/reconcile` or calls the runner -> Worker
  `/v1/callbacks/stage`. The only existing callers are the synthetic DR drill (`live-staging-dr-drill.ts`, DR-7 signs a
  callback) and the staging sink (`dispatch-sink.ts`, serves `/v1/dispatch` only, no `/v1/reconcile`). Census:
  `git grep -ln '/v1/callbacks/stage\|/v1/reconcile\|/v1/dispatch' -- apps plugins scripts .github ':!*.md'`.
  The cutover therefore cannot be executed by this PR; it can be planned, and its offline prerequisites can be landed.
- **Mechanism check against the ADR corpus:** The ADR-344 `> **Status:` line names the Hetzner runner tunnel as an open Gate 3 item (and still points at
  `apps/web-platform/infra/tunnel.tf` for it, which CTO T2 rejects).
  ADR-331 governs tunnel/Access placement (zone-owning Soleur account; gated Access-family creates halt routine apply).
  ADR-344 §2.3 item 1 ("Async Tunnel dispatch (`ADR-331`)") cites ADR-331 for dispatch, which is a mis-citation (ADR-331 is
  about account placement); ADR-331 is also cited in the §2.4 Tunnel row and the §2.4 "Stop expanding" bullet. ADR-241 D3 is the Tier-B `soleur-infra-privileged` Doppler project and says nothing about Gate 3.

### Property List (Phase 0.6b)

- **P1.** A committed Gate 3 qualification report states, per Gate 3 deliverable, whether it was verified live, verified
  offline only, or is still open, and cites the evidence for each live claim.
- **P2.** A cutover plan exists that a future PR can execute without re-deriving the design: runner contract, topology,
  credentials, tunnel/Access IaC, sequencing, verification probes, rollback and sink retirement.
- **P3.** Every remaining ADR-344 Gate 3 closeout prerequisite (the conditions the ADR status paragraph names for the production cutover and for the ADR's own status promotion; this PR records them and changes neither) is listed with a
  tracking issue, so none depends on memory.
- **P4.** Nothing in this change touches the L1a legal surfaces, and no statement in it implies PA-42 is live.
- **P5.** The Worker side of the cutover fails closed on the misconfigurations the cutover would otherwise expose
  (wrong host, shared credentials, unclassified runner responses), before any runner exists to hit them.

### Cut List (Phase 0.6b)

- `hetzner_tunnel` mode itself -> P2 -> already on `main` (`runner-tunnel-bridge.ts`, wired in `cf-runtime.ts`). Not rebuilt.
- A new dispatch mode / feature flag for the cutover -> P2 -> `FACTORY_DISPATCH_MODE` already selects the mode
  (`runner-tunnel-bridge.ts` `resolveRunnerBridgeConfig`). No new flag.
- A new live DR harness for Gate 3 -> P1 -> `live-staging-dr-drill.ts --live` already exists and already passed 7/7.
  The report cites its receipt; it is not rebuilt.
- A new readiness probe for the report -> P1 -> `apps/factory-orchestrator/worker/scripts/probe-health.ts` and the `/health` endpoint already exist.

### Relevant Files (verified paths)

| Path | Role |
|---|---|
| `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts` | `staging_sink` / `hetzner_tunnel` mode resolution, host allowlist (`HETZNER_TUNNEL_HOST_RE`), signed `/v1/reconcile` port |
| `apps/factory-orchestrator/worker/src/cf-runtime.ts` | Wires the bridge; passes `FACTORY_STAGING_ACCESS_CLIENT_ID/SECRET` and `FACTORY_DISPATCH_HMAC_SECRET` regardless of mode |
| `apps/factory-orchestrator/worker/src/workflow.ts` | Canonical 9-field HMAC (`buildCanonicalHmacInput`, `createCanonicalHmacHeader`, `verifyCanonicalHmacHeader`), `dispatchStageOverTunnel` response taxonomy; the response switch has no `case 410` — `tenant_erased` is produced only by the `isTenantErased` pre-check (zero fetches) |
| `apps/factory-orchestrator/worker/src/contracts.ts` | `PRODUCTION_FORBIDDEN_HOSTS` (deploy, ssh, registry, app, deploy-bridge; not `factory-runner`; pinned to a web-platform copy by `apps/web-platform/test/server/factory-orchestrator-privacy.test.ts` and inlined in `dist/dispatch-sink.js`, so this PR leaves it unchanged), `MinimalOrchestratorEnvelope`, `assertMinimalOrchestratorPayload` |
| `apps/factory-orchestrator/worker/src/dispatch-sink.ts` | Reference implementation of the runner's `/v1/dispatch` admission checks |
| `apps/factory-orchestrator/worker/src/index.ts` | Runner -> Worker `/v1/callbacks/stage` (`CALLBACK_HMAC_SECRET`, direction `runner-to-worker`) |
| `apps/factory-orchestrator/infra/{worker.tf,access.tf,dispatch-sink.tf}` | Bindings; staging Access token hostname-scoped to `dispatch-staging`; shared `random_password.dispatch_hmac_secret` |
| `apps/web-platform/infra/tunnel.tf` | The only tunnel (`soleur-web-platform`, production); 3 ingress routes pinned by `verify-tunnel-ingress-origin.sh`, `tunnel-origin-request-types.test.sh`, `tunnel-origin-relative-ingress.test.sh` |
| `scripts/encryption-posture-ledger.json` | Sink connection row + `soleur_endpoints` probe target, both marked "retire at Gate 3" |
| `knowledge-base/engineering/architecture/diagrams/model.c4` | `factoryOrchestrator`, `factoryArtifactStore`, `factoryStateStore`; no runner element; `factoryOrchestrator -> cloudflare` edge describes the staging dispatch |
| `knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md` | Format precedent for the Gate 3 report |

### Applicable Institutional Learnings

- `knowledge-base/project/learnings/workflow-issues/2026-10-15-the-flip-pr-ran-the-verification-and-left-the-sentence-saying-it-was-never-run.md`
  — after a live run, sweep for sentences that still say "not yet run live" (README line on DR-5/DR-7, ADR-344 status line).
- `knowledge-base/project/learnings/workflow-issues/2026-12-09-redate-adr-entry-stated-sibling-pr-as-fact.md` — text
  describing an unmerged mechanism (the runner) must be conditional.
- `knowledge-base/project/learnings/2026-12-15-cloudflare-access-custom-domain-probe-aliasing-and-r2-lifecycle-order.md`
  — a single `401` cannot separate Access blocking from a bypass; pair `GET /` (401 vs 404) with a POST probe.
- `knowledge-base/project/learnings/2026-03-21-cloudflare-tunnel-server-provisioning.md` — Bot Fight Mode can challenge
  tunnel-routed API traffic before Access sees service-token headers (403). Cutover checklist item.
- `knowledge-base/project/learnings/2026-03-21-cloudflare-service-token-expiry-monitoring.md` — service tokens expire after
  1 year; expiry looks like any 403. The runner token needs the expiry notification and the rotation runbook.
- `knowledge-base/project/learnings/2026-07-15-silent-fallback-masked-a-dead-primary-for-14-days.md` — keeping the sink as
  a fallback can mask a dead runner path; rollback must be an explicit mode flip, never an automatic fallback.
- `knowledge-base/project/learnings/workflow-patterns/2026-07-07-agent-runs-terraform-apply-never-route-to-operator.md`
  and `knowledge-base/project/learnings/2026-05-18-plan-baked-in-operator-ssh-violated-iac-rule.md` — cutover steps are agent-run Terraform, never
  operator SSH or dashboard work.
- `knowledge-base/project/learnings/security-issues/2026-07-07-doppler-branch-config-does-not-isolate-secrets.md` —
  branch configs inherit root secrets; do not rely on branch scoping for runner credentials.
- `knowledge-base/project/learnings/2026-11-08-my-negative-claim-to-the-cto-came-from-a-windowed-regex-and-the-guard-rows-never-reached-the-new-arm.md`
  — `decision-challenges.md` is append-only.

### Research Decision

External research skipped: strong local context (three prior ADR-344 gate plans, a reference sink implementation, and
the tunnel IaC precedent in `apps/web-platform/infra/tunnel.tf`). Functional-overlap discovery found no community tool
that covers this (general Cloudflare reference skills only).

### Related Issues and PRs

#14038 (parent tracker), #14053 (L1a, out of scope), #13980 (epic), PRs #14050, #14213, #14236, #14260, #14273, #14309,
draft PR #14323 (this branch). Before this plan no open issue tracked the runner build or the cutover execution; this plan
filed **#14326** (runner-build epic) and **#14327** (cutover execution + sink retirement, blocked by #14326).

## Stack Skills

- soleur:typescript-node (`apps/factory-orchestrator/worker/tsconfig.json`; strict zero-dep `workerd` TypeScript — the
  project's own `tsc -p apps/factory-orchestrator/worker/tsconfig.json` and `bun test` win over skill defaults)
- soleur:nextjs-react (detector: `stack=nextjs`, `app_dirs=apps/web-platform`) — recorded for completeness; this plan
  edits no file under `apps/web-platform/`, so its guidance does not apply to any task here.

## Research Reconciliation — Spec vs. Codebase

| Brief / prior-artifact claim | Codebase reality | Plan response |
|---|---|---|
| "Hetzner live runner tunnel cutover (`hetzner_tunnel` mode in `runner-tunnel-bridge.ts`)" reads as a flip | The Worker-side mode exists; the runner (`/v1/dispatch`, `/v1/reconcile`, callback caller), its host, tunnel and Access app do not exist | This PR plans the cutover (runbook + ADR contract) and lands the Worker-side prerequisites; the build is #14326, the execution #14327 |
| `hetzner_tunnel` is staging-only | Host regex `^factory-runner(?:-staging)?\.soleur\.ai$` also accepts the production name, and `PRODUCTION_FORBIDDEN_HOSTS` does not list it; the existing test asserts both are accepted | Narrow to `factory-runner-staging.soleur.ai`; forbid `factory-runner.soleur.ai` until production authorization (CTO T4, supersedes the 2026-12-16 ruling) |
| `hetzner_tunnel` has its own credentials | `cf-runtime.ts` passes the sink's `FACTORY_STAGING_ACCESS_*` token and the sink-shared `FACTORY_DISPATCH_HMAC_SECRET` in every mode | Dedicated `FACTORY_RUNNER_*` credentials, required in `hetzner_tunnel` mode, never a fallback (CTO T1/T3) |
| `DispatchOutcome` has a `tenant_erased` (410) variant | The response switch has no `case 410`; `tenant_erased` comes only from the `isTenantErased` pre-check; a runner 410 becomes `unexpected_status` -> terminal `failed`; a reconcile 410 becomes `probe_error` | Map 410 + `code: "tenant_erased"` to the existing `cancelled` / `tenant_erased` terminal on dispatch (CTO T1, CLO); reconcile 410 is #14326 (CTO F5-2) |
| ADR-331 cited for dispatch | ADR-331 is "the tunnel and its Access gate live in the account that owns the zone"; cited at §2.3 item 1, the §2.4 Tunnel row and the §2.4 "Stop expanding" bullet | Fix §2.3 item 1; keep the two §2.4 citations only where they speak about tunnel/Access placement, each with a stated disposition (CTO T7) |
| README status banner, `PRIVACY_HMAC_SECRET` bullet and "Offline boundary" bullet say live apply / DR-5 / DR-7 remediation is pending `G3-op1` | The 2026-12-17 live apply + drill ran (receipt on #14038); DR-5 and DR-7 PASS live | Rewrite all three to cite the receipt (learning: the flip PR left the "never run" sentence) |
| README "Doppler branch-config isolation" bullet cites "dedicated Doppler project (`ADR-241` D3)" for Gate 3+ | ADR-241 D3 is the Tier-B `soleur-infra-privileged` project and never mentions Gate 3 | Rewrite: production runner credentials live in a production-rooted config decided in the production-authorization PR (CTO T3) |
| ADR-344 `> **Status:` line: EC-4 bundle "staged on disk pending `G3-op1`"; runner bridge = `apps/web-platform/infra/tunnel.tf` | `G3-op1` ran on 2026-12-17 (32 resources, 0 drift); CTO T2 puts the runner behind its own tunnel | Refresh the status line; status stays `adopting`; name the dedicated runner tunnel (#14326) (CTO T5, T2) |
| A web-platform test only reads `PRODUCTION_FORBIDDEN_HOSTS` | `apps/web-platform/test/server/factory-orchestrator-privacy.test.ts` pins the Worker set to a web-platform copy, and `dist/dispatch-sink.js` inlines it | Leave the set unchanged; add a bridge-local `RUNNER_PRODUCTION_HOSTS` (CTO R1) |

## Decisions & Rulings

All rows are persisted in `knowledge-base/project/specs/feat-one-shot-14038-gate3-qual-hetzner-tunnel/decision-challenges.md`
(`bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` passes).

| Item | Ruling (short) |
|---|---|
| T1 PR shape | Docs + offline Worker hardening; zero live mutations; no `.tf` edits (CTO) |
| T2 Topology | Dedicated Hetzner runner host + its own tunnel + config resource; shared HMAC module at build time, golden vectors now (CTO) |
| T3 Credentials | Dedicated runner Access token + dedicated dispatch HMAC secret; reconcile shares them; callback keeps `CALLBACK_HMAC_SECRET` (CTO) |
| T4 + R1 Host allowlist | Staging runner host only; production runner host refused via a bridge-local `RUNNER_PRODUCTION_HOSTS` (not `PRODUCTION_FORBIDDEN_HOSTS`, which a web-platform parity test pins) (CTO) |
| T5 + R3 Verdict | ADR-344 stays `adopting`; headline `Gate 3: NOT PASSED (PARTIAL)` + "does not authorize production customer runs" + 51-row applicability matrix (CTO, CPO) |
| T6 Sequencing | Sink stays until the runner path passes in `hetzner_tunnel` mode; retirement is a later PR; rollback = drained mode flip while the sink exists (CTO) |
| T7 Artifacts | Runbook + report summary; ADR-344 amendment (no new ADR now); C4 runner element marked PLANNED (CTO) |
| T8 Risks | Runner build is its own epic (#14326); sink PQC exception expires 2027-03-06 (#14327) (CTO) |
| R2 Reuse set | No trimming: padded runner values refused; one membership check against runner members, staging values and Worker-internal secrets; `staging_sink` byte-identical (CTO R2-2) |
| R4 Contract status | "Worker-side contract v0 (proposed), ratified by the #14326 runner ADR"; domain `soleur-factory/v1` stated explicitly (CTO) |
| F4a Stranded runs | Deferred to #14327 (CTO F4a-2): an entry-time commit would fail already-dispatched runs on resume; #14327 commits the refusal through the dispatch step before Apply B |
| F4b `/health` mode | Deferred to #14327 (CTO) |
| F5 Reconcile 410 | Deferred to #14326 (CTO F5-2) with a tombstone-before-purge runner obligation; the event `source` enum goes to #14327 |
| F10b Mode-flip replay | Deferred to #14327, shipped in the Apply B bundle (CTO F10b-2); guard inside the reconcile/redispatch step callbacks |
| Report wording | No legal claims; synthetic-only; "not a legal determination"; #14053 and DPIA-1 Trigger #1 outstanding (CLO) |
| 410 body gate | Only with body `code: "tenant_erased"`; no raw tenant ID in terminal record or telemetry (CLO) |
| Milestone / priority / roadmap | Set at plan time (Post-MVP / Later, p1-high, live-verified); roadmap placement is the `operator (scope)` row "Roadmap placement of the ADR-344 Factory Orchestrator" in `decision-challenges.md`, handed to `soleur:product-roadmap` at ship |

## Proposed Solution

One PR, zero live mutations (no `terraform apply`, no Doppler write, no `gh workflow run`), in three parts:

1. **Gate 3 qualification report** — `knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`.
   First verdict line `Gate 3: NOT PASSED (PARTIAL)`, then `This report does not authorize production customer runs.`
   Evidence matrix per Gate 3 leg, each row tagged live / offline / open with its evidence (PR, merge SHA, receipt
   comment URL). A 51-row ADR-344 §4 applicability matrix. A "Gate 3 closeout prerequisites" list, each item mapped to a
   tracking issue. A short cutover summary that links the runbook.
2. **Cutover runbook + ADR-344 amendment + C4** — `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`
   holds the executable sequence (agent-run, attended applies under per-command authorization, no SSH). ADR-344 gains a
   "Gate 3 runner topology and runner wire contract" subsection carrying the Worker-side contract v0 (proposed),
   ratified by the #14326 runner ADR; `dispatch-sink.ts` is reference behavior only. C4 gains a runner container and
   edges marked "PLANNED - not built (Gate 3 target)".
3. **Offline Worker hardening the cutover depends on** — dedicated runner credentials (fail closed on missing or
   padded values, one reuse check against runner, staging and Worker-internal values), staging-only runner host with a
   bridge-local production-host set, body-gated dispatch 410 `tenant_erased` classification, committed golden HMAC
   vectors with an independent in-test reference, rebuilt `dist/index.js`. The bridge-config-refusal commit, the
   mode-flip replay guard and reconcile-410 mapping are deferred to #14327 / #14326 (CTO F4a-2, F10b-2, F5-2).

The default `staging_sink` path is behaviorally unchanged: `FACTORY_DISPATCH_MODE` stays unbound in `worker.tf`, so the
live staging Worker keeps dispatching to the sink with the sink credentials. A regression test pins that path's
dispatch headers and HMAC key to the staging values.

**Honesty note on drift.** The rebuilt `dist/index.js` differs from what is live, so after merge `terraform plan` on
`apps/factory-orchestrator/infra/` shows an in-place script-content update on `factory_orchestrator` until a separately
authorized staging apply. `dist/dispatch-sink.js` stays unchanged: this PR does not edit `buildCanonicalHmacInput`, `verifyCanonicalHmacHeader`,
`BoundedNonceStore` (which `dispatch-sink.ts` imports from `workflow.ts` and the sink bundle inlines), any runtime value
in `contracts.ts` (new members are type-only), or `PRODUCTION_FORBIDDEN_HOSTS`. If `build-worker.ts --check` shows a
sink diff, remove its cause rather than reporting it — the live staging Worker dispatches to that sink. The report pins its "0 drift" claim to
the apply at `847db5f7d979e083c70d20391205b9970ab3c947` on 2026-12-17 and states this.

## Technical Approach

### Runner wire contract — Worker-side contract v0 (proposed), ratified by the #14326 runner ADR

| Surface | Direction | Path | Auth | Success | Failure statuses the runner may return |
|---|---|---|---|---|---|
| Dispatch | Worker -> runner | `POST /v1/dispatch` | Access service token headers + 9-field canonical HMAC (domain `soleur-factory/v1`, direction `worker-to-runner`, `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` at cutover) | `202` | `409` (`{"code":"stale_execution_epoch"}` or duplicate in flight), `410` `{"code":"tenant_erased"}`, `429`, `502`, `503`; `504`/`524`/timeout -> Worker reconciles by `opKey` |
| Reconcile | Worker -> runner | `POST /v1/reconcile` | same as dispatch | `200` `{kind: found_running \| not_found \| found_completed, opKey, outcome?, headSha?}` | `410` `{"code":"tenant_erased"}` (Worker mapping lands with #14326; until then `probe_error`); any other non-200 -> `probe_error` |
| Response authenticity | runner -> Worker (responses) | dispatch `410` body; reconcile `200` `found_completed` + `headSha` | unsigned in v0: the trust root is the runner tunnel credential plus the Access service token (CTO S4) | n/a | the #14326 runner ADR decides response signing before production authorization |
| Callback | runner -> Worker | `POST /v1/callbacks/stage` | 9-field canonical HMAC (direction `runner-to-worker`, `CALLBACK_HMAC_SECRET`) | `202` / `200` deduplicated | `401`, `400`, `404`, `409`, `410`, `413`, `503` |

Canonical HMAC string (`workflow.ts` `buildCanonicalHmacInput`): `domain`, `direction`, uppercased `METHOD`, `path`,
`timestampSec`, `nonce`, `opKey`, `executionEpoch`, `sha256hex(body)`, joined by `\n`; HMAC-SHA256 hex in
`x-soleur-signature`; skew window ±300 s; nonce replay window 600 s.

Runner obligations the contract states for #14326 (not implemented here):

- On a callback `410 tenant_erased`, or any callback rejection for a run the Worker holds terminal (`409`/`404`), abort
  the stage, delete the workspace for that `opKey`, and never retry the callback.
- The erase cascade writes the Worker R2 tombstone before invoking the runner purge, and `/v1/reconcile` returns 410
  `tenant_erased` only after that tombstone exists (CTO F5-2), so `commitTerminalOutcome`'s tombstone rewrite already
  labels the run `cancelled` / `tenant_erased`.
- The runner holds its own erasure source of truth (for example a runner-held tombstone set by a signed Worker -> runner
  purge call). #14326 chooses either a signed `POST /v1/tenants/<id>/purge` invoked as an erase-cascade phase, or a
  documented maximum on-disk lifetime that bounds Art. 17 latency; the live 410 probe needs the purge-call option. Runner workspaces (cloned repositories) are an
  at_rest row in #14326.
- Runner hosting stays inside the EU set `hel1` / `fsn1` / `nbg1` (Article 30 PA-42 names `hel1`).
- No request accepted before a runner restart is accepted after it within the 600 s nonce window; #14326 chooses the
  mechanism (CTO S7).

### Worker hardening design

**Resolution order and credential chokepoint.** `resolveRunnerBridgeConfig(env)` in `runner-tunnel-bridge.ts` is the
single place mode, URLs and credentials are chosen. In `hetzner_tunnel` mode it validates URLs first
(`assertRunnerEndpointAllowed` for dispatch, then reconcile) and resolves credentials second, so every URL refusal keeps
its own reason. `RunnerBridgeConfig` gains `credentials: { accessClientId, accessClientSecret, hmacSecret }`:

- `staging_sink` -> `FACTORY_STAGING_ACCESS_CLIENT_ID`, `FACTORY_STAGING_ACCESS_CLIENT_SECRET`,
  `FACTORY_DISPATCH_HMAC_SECRET` passed through byte-identical: no trim, no presence or reuse check, and
  `FACTORY_RUNNER_*` never read (today's `cf-runtime.ts` path, unchanged).
- `hetzner_tunnel` (CTO R2-2) -> `FACTORY_RUNNER_ACCESS_CLIENT_ID`, `FACTORY_RUNNER_ACCESS_CLIENT_SECRET`,
  `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`, used verbatim, never trimmed. A value that is unset, empty, or not equal to its
  own `.trim()`, or shorter than 32 UTF-8 bytes (CTO S5; every existing Worker secret is a 48-character
  `random_password`) -> `GuardRefusalError` `runner_credentials_not_configured` (503). One membership check: no runner value
  may equal any other value in {the other runner members, `FACTORY_STAGING_ACCESS_CLIENT_ID`,
  `FACTORY_STAGING_ACCESS_CLIENT_SECRET`, `FACTORY_DISPATCH_HMAC_SECRET`, `CALLBACK_HMAC_SECRET`,
  `MAIN_GUARD_INTERNAL_SECRET`, `REPAIR_ATTESTATION_SECRET`, `PRIVACY_HMAC_SECRET`,
  `FACTORY_SUPABASE_SERVICE_ROLE_KEY`} (CTO S1: the non-runner set equals every `type = "secret_text"` binding in
  `apps/factory-orchestrator/infra/worker.tf`, pinned by a drift test in `test/runner-tunnel-bridge.test.ts` that parses
  `worker.tf`, asserts the parsed-name count equals the `secret_text` occurrence count, and asserts set equality after
  removing `FACTORY_RUNNER_*`); an unbound or empty entry in that
  set is skipped, never a collision (this matters after #14327 removes the staging bindings). A collision ->
  `runner_credentials_reused` (503). The refusal message and telemetry name the colliding variables only, never a value
  or prefix. No `??` fallback to `FACTORY_STAGING_*` anywhere.

`RunnerBridgeEnvLike` widens to an explicit `Pick<CfRuntimeEnv, …>` of `FACTORY_DISPATCH_MODE`, the three URL bindings,
the three staging credential bindings, the three optional `FACTORY_RUNNER_*`, and the five Worker-internal secrets
above (including `FACTORY_SUPABASE_SERVICE_ROLE_KEY`); the bridge never takes the whole `CfRuntimeEnv`. `createRunnerTunnelBridge` reads `config.credentials` (its
separate credential deps are removed); `RunnerTunnelBridge` does not expose credentials. `cf-runtime.ts` passes
`bridgeConfig.credentials` (from `resolveRunnerBridgeConfig`) to the in-memory `FactoryRunWorkflow` deps instead of
`env.FACTORY_STAGING_*`. The `toEqual({ mode, dispatchUrl })` assertions in `test/runner-tunnel-bridge.test.ts` are
updated to include `credentials`. The existing entry-time refusal path (emit `runner_bridge_config_refused`, rethrow) is
unchanged; turning a refusal into a committed terminal outcome is #14327's (CTO F4a-2). Credentials
are built from `env` inside `runFactoryWorkflowEntrypoint` on each run; they never enter Workflow params or a step's
saved result (a test serializes every `step.do` result and asserts no credential value appears).

**Host allowlist (CTO T4 + R1).** `HETZNER_TUNNEL_HOST_RE` becomes `^factory-runner-staging\.soleur\.ai$`.
`PRODUCTION_FORBIDDEN_HOSTS` in `contracts.ts` stays unchanged. A new
`export const RUNNER_PRODUCTION_HOSTS: ReadonlySet<string> = new Set(["factory-runner.soleur.ai"])` in
`runner-tunnel-bridge.ts` (beside the existing `PRODUCTION_FORBIDDEN_HOSTS` re-export) is checked in
`assertRunnerEndpointAllowed` right after the `PRODUCTION_FORBIDDEN_HOSTS` check, on the same normalized host and
before the mode switch, refusing `production_tunnel_forbidden` (403) in both modes for dispatch and reconcile URLs. The
file header comment is corrected. A comment names the production-authorization PR as the only place that removes the
set.

**Dispatch 410 classification (CTO T1, CLO).** In `dispatchStageOverTunnel` add `case 410`: bounded read (64 KiB,
`readBoundedResponseText`, as the 409 case does), `JSON.parse` inside `try`, mirroring `case 409` exactly; return
`{ kind: "tenant_erased", status: 410 }` only when `isRecord(parsed) && parsed["code"] === "tenant_erased"`; a read
failure, parse failure or non-record body returns `{ kind: "unexpected_status", status: 410 }`, and telemetry never
carries body text (CTO S3). `DispatchOutcome` already declares
the variant, so no union widens. Both existing consumers (first-dispatch switch, redispatch after reconcile
`not_found`) already route `tenant_erased` to `commitTerminalOutcome(params, "cancelled", "tenant_erased")` and emit
`workflow_tenant_erased_cancelled`, whose key set stays `{event, level, reason, surface, runId}`. `reconcileByOpKey` is
unchanged: a reconcile 410 stays `probe_error` -> `failed` / `reconcile_probe_error`, which `commitTerminalOutcome`
already rewrites to `cancelled` / `tenant_erased` once the Worker tombstone exists. Reconcile-410 mapping and its
tombstone-before-purge obligation belong to #14326; the event `source` field belongs to #14327 (CTO F5-2).

**Deferred to #14327 (CTO F4a-2, F10b-2).** The bridge-config-refusal commit and the mode-flip replay guard act only
once `FACTORY_DISPATCH_MODE` is bound, which no `.tf` does; both must be inside step callbacks (Workflows re-runs
`run()` from the top on every resume). #14327 ships them in, or before, the Apply B bundle; the runbook makes that an
Apply B precondition. `GuardRefusalReason` gains the two runner reasons as type-only members; `ALLOWED_GUARD_REFUSAL_REASONS`
in `main-guard-do.ts` intentionally does not gain them (they never cross the Durable Object boundary).

**Golden vectors (CTO T2 + R4).** `apps/factory-orchestrator/worker/test/fixtures/canonical-hmac-golden-vectors.json` is a
language-neutral fixture of synthesized inputs (gitleaks-clean) and expected hex. Rules: every vector carries its
`domain` value; at least one vector per direction also omits `domain` from the call to exercise the
`soleur-factory/v1` default; in every vector the nine canonical field values are pairwise distinct; `timestampSec`
matches `^\d{9,12}$`; one vector has a lowercase method and one an empty body. Each vector also stores
`canonicalInput` (the literal nine-line `\n`-joined pre-image) and an `expectedHex` produced outside the repo code, with
the generator command recorded in the fixture's `_provenance` (for example
`printf '%s' "$canonicalInput" | openssl dgst -sha256 -hmac "$key"`). Secrets are low-entropy literals such as
`golden-vector-w2r-01`, under key names without `secret`/`token`/`key` substrings, so gitleaks stays clean without an
allowlist. `test/canonical-hmac-golden.test.ts` asserts per vector: (a) `createCanonicalHmacHeader` (Web Crypto) equals
`expectedHex`; (b1) the reference assembled in the test from the documented field order `===` `vector.canonicalInput`;
(b2) the `node:crypto` `createHmac` of `vector.canonicalInput` equals `expectedHex`; (c)
`verifyCanonicalHmacHeader` accepts it with `nowMs = timestampSec * 1000` and a fresh nonce store per vector; (d)
direction coverage: `src/workflow.ts` exports `HMAC_DIRECTIONS: Readonly<Record<HmacDirection, true>>` (so `tsc` on
`src` enforces exhaustiveness — the worker `tsconfig.json` includes `src` only and nothing type-checks `test/`), and the
test asserts at runtime that the fixture's direction set equals `Object.keys(HMAC_DIRECTIONS)` (all four directions).

### Implementation Phases

**Phase 0 — Setup.** Confirm a clean tree; run `bun test apps/factory-orchestrator/worker/` and
`bash apps/factory-orchestrator/infra/main.test.sh` to record the baseline.

**Phase 1 — RED tests** (`cq-write-failing-tests-before`). Write Test Scenarios rows 1-31, plus every test named in a
Guard 1-4 "Must go RED in" cell or harness row that no scenario row already covers (list each Guard row with its test
name in `tasks.md` before GREEN), into
`test/runner-tunnel-bridge.test.ts`, `test/workflow-tunnel.test.ts`, the new `test/cf-runtime-runner-credentials.test.ts`
(wiring tests), and `test/canonical-hmac-golden.test.ts` + fixture. Make every pre-existing refusal case in
`runner-tunnel-bridge.test.ts` assert its exact `reason` (not only "throws"), and add the three URL-ordering cases of
Guard 2 row 5 with all `FACTORY_RUNNER_*` unset (they must not get valid credentials). Signature checks in rows 12, 27
and 28 use `nowMs = Number(capturedTimestamp) * 1000` and a fresh nonce store, and the wrong-secret check asserts
`reason === "invalid_signature"`.

**Phase 2 — GREEN.** Implement the design in `runner-tunnel-bridge.ts`, `cf-runtime.ts`, `contracts.ts` (reason
literals only), `workflow.ts`. Rebuild with `bun apps/factory-orchestrator/worker/scripts/build-worker.ts` and confirm
`--check`. Run `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json`, the
worker suite and `main.test.sh` (bundle parity). Apply each Guard Contract mutation row, observe RED, revert.

**Phase 3 — Documents.**

- Gate 3 qualification report (structure in Files to Create).
- Cutover runbook (structure in Files to Create).
- ADR-344: refresh the `> **Status:` line (Gate 3 progress, `G3-op1` done, `NOT PASSED (PARTIAL)`, still `adopting`,
  runner behind its own tunnel per #14326); add `#### 2.3.1 Gate 3 runner topology and runner wire contract`
  immediately after §2.3's item list (before `#### 2.4`, so §2.4 keeps its parent); fix §2.3 item 1's ADR-331 citation;
  keep the §2.4 Tunnel-row citation (zero-public-IP links); add to the §2.4 "Stop expanding" bullet the carve-out
  sentence "The ADR-344 stage runner (§2.3 item 1, §2.3.1) is the Factory's own execution substrate, not an expansion of
  self-hosted tooling for Partners 1-5; it is a single isolated host behind its own Tunnel + Access app placed per
  `ADR-331`."; add a pointer from the §4 intro to the report's matrix (no checkbox flips).
- C4: `model.c4` gains `factoryRunner` (container "Factory Runner (PLANNED - not built, Gate 3 target)") and edges
  connecting `factoryOrchestrator` and `factoryRunner` directly, never via `platform.infra.tunnel` (whose "ONE tunnel"
  description is the production `soleur-web-platform` tunnel and stays unchanged; #14326 adds its own tunnel element):
  `factoryOrchestrator -> factoryRunner` technology `"HTTPS + dedicated CF Tunnel + CF Access service token + HMAC-SHA256 (PLANNED)"`
  and `factoryRunner -> factoryOrchestrator` technology `"HTTPS to WORKER_ORIGIN + HMAC-SHA256 runner-to-worker (PLANNED)"`; the `factoryOrchestrator -> cloudflare` edge
  description names the sink as the current target; `views.c4` includes `platform.infra.factoryRunner` beside the
  three factory elements; `model.likec4.json` is regenerated by `scripts/regenerate-c4-model.sh` (lefthook).
- README: Gate 3 section (report + runbook links, `FACTORY_RUNNER_*` names), rewrite the status banner, the
  `PRIVACY_HMAC_SECRET` bullet, the "Offline boundary" bullet and the ADR-241 D3 sentence.

**Phase 4 — Verification.** C4: `bash plugins/soleur/test/c4-model-freshness.test.sh`,
`bash plugins/soleur/test/c4-count-parity.test.sh`, and every suite listed by
`git grep -l 'model\.c4' -- '*.test.ts' '*.test.sh'` (includes `apps/web-platform/test/c4-code-syntax.test.ts` and
`apps/web-platform/test/c4-render.test.ts`). Web-platform parity: `cd apps/web-platform && ./node_modules/.bin/vitest run test/server/factory-orchestrator-privacy.test.ts`.
Lints: `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` and the explicit report path.
Rulings: `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch`. Then the Acceptance Criteria
commands and CI's required `test` check on the pushed head.

## Files to Create

| Path | Content |
|---|---|
| `knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md` | Frontmatter (`title`, `date`, `issue: 14038`, `related`, `adr: ADR-344`, `verdict: NOT PASSED (PARTIAL)`, `brand_survival_threshold`); "Ref #14038, Ref #14053 — not Closes" banner; Executive Verdict (first line `Gate 3: NOT PASSED (PARTIAL)`, then `This report does not authorize production customer runs.`, ADR-344 stays `adopting`); Gate 3 evidence matrix (RunStateRepository + ADR-309 wiring, staging IaC 32 resources 0 drift at `847db5f7`, live DR + Art. 17/15 drill 7/7 with per-check names and timings from the receipt, privacy endpoints live, C4, this PR's hardening, runner tunnel NOT built, L1a NOT cleared); `## Scenario Applicability Matrix` (51 rows, first cell `<Category> #k`, per-category counts equal ADR-344 §4's `(N)` headers); Gate 3 closeout prerequisites (each with an issue, including the deferred hardening: refusal commit and mode-flip replay guard — #14327, F4a-2/F10b-2; event `source` enum and `/health` `dispatchMode` — #14327, F5-2/F4b; reconcile-410 mapping and tombstone-before-purge — #14326, F5-2; runner response signing — #14326 ADR, CTO S4); cutover summary linking the runbook; drift honesty note; `## Wording constraints` section recording the CLO rules; contains `not a legal determination`, `synthetic-only`, `#14053`, `DPIA-1 Trigger #1`; states the factory orchestrator is not on the path to Segment B Partner #1-5 acceptance |
| `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md` | See "Runbook structure" below |
| `apps/factory-orchestrator/worker/test/cf-runtime-runner-credentials.test.ts` | Wiring tests: rows 12, 27, 28, 31 |
| `apps/factory-orchestrator/worker/test/canonical-hmac-golden.test.ts` | Golden-vector test with independent `node:crypto` reference |
| `apps/factory-orchestrator/worker/test/fixtures/canonical-hmac-golden-vectors.json` | Synthesized vectors per the fixture rules |
| `knowledge-base/project/specs/feat-one-shot-14038-gate3-qual-hetzner-tunnel/ac9-mutation-table.md` | AC9 record: per Guard row, the mutation, failing test and message |
| `knowledge-base/project/specs/feat-one-shot-14038-gate3-qual-hetzner-tunnel/decision-challenges.md` | Rulings table (written at plan time) |
| `knowledge-base/project/specs/feat-one-shot-14038-gate3-qual-hetzner-tunnel/tasks.md` | Task breakdown |



**Runbook structure.** Frontmatter (`title`, `category`, `tags`, `date`, `related: [14038, 14326, 14327]`). STOP banner:
the runner is not built; do not execute before #14326 merges and the verification tooling below exists. Sections:

1. Topology (dedicated runner host, its own tunnel, Access app scoped to `factory-runner-staging.soleur.ai`).
2. Preconditions: dedicated Hetzner project + project-scoped token (hold); EU location pin `hel1` / `fsn1` / `nbg1`
   enforced by a validated variable, apply halts if none has capacity, never a non-EEA fallback; runner conformance
   against the golden vectors; Bot Fight Mode check on the zone; Access service-token expiry coverage; `hetzner_tunnel`
   variants of `live-staging-smoke.ts` and `live-staging-dr-drill.ts` delivered by #14326 (today's scripts are pinned to
   the sink, so a green run of them is not evidence for the runner); the hardened bundle from this PR deployed (Apply B
   precondition: `build-worker.ts --check` passes on the apply checkout and the planned `content_sha256` matches it;
   never `-target` bindings alone; the #14327 Apply B bundle contains the bridge-config-refusal commit inside the dispatch
   step, with a resumed-run test, and the mode-flip replay guard inside the reconcile/redispatch step callbacks). Tooling preconditions, each written as a `Gate:` predicate with its tracking
   issue; the runbook is not executable while any is false: (i) a global admission stop that refuses new runs with a
   named reason, and a signed, Access-gated active-run count read (count only, no tenant identifiers) — #14327;
   (ii) runner-side synthetic tombstone seeding through the signed purge call — #14326; (iii) runner workspace status
   served as a `/v1/reconcile` result or a contract row added to ADR-344 §2.3.1 — #14326; (iv) `hetzner_tunnel`
   variants of `live-staging-smoke.ts` and `live-staging-dr-drill.ts` — #14326; (v) the `workflow_tenant_erased_cancelled`
   closed `source` enum (`worker_precheck`, `runner_dispatch_410`, `runner_reconcile_410`, `commit_tombstone`) before the
   live 410 probe counts as evidence — #14327 (CTO F5-2); (vi) the reconcile-410 `tenant_erased` mapping and the
   tombstone-before-purge runner obligation — #14326 (CTO F5-2); (vii) runner-host cloudflared and runner-service
   journald ship to Better Stack, with each `SyslogIdentifier` in the Vector allowlist and its drift fixture, and
   credential-shape scrubbed — #14326, `Gate:` false until a test marker from the host is returned by
   `betterstack-query.sh`; (viii) `runner_bridge_config_refused`, `dispatch_failed` (reason `unexpected_status`) and
   `workflow_tenant_erased_cancelled` reach an alert routed to a person (a Worker `tail_consumer` -> Sentry, or a Workers
   Observability alert) — #14327, `Gate:` false until a synthetic refusal produces a delivered alert.
3. Apply A, split and gated: A1 Access app, policy and service token -> verify with paired probes (`GET /` expects an
   Access 401/403, unauthenticated `POST /v1/dispatch` expects an Access 403 that never reaches origin); A2 host,
   zero-inbound firewall, tunnel, tunnel config, DNS; A3 cloudflared start via the Doppler-scoped token -> verify tunnel
   connections through the Cloudflare API. A failed step stops the sequence; A2 rollback is a targeted destroy of the A2
   resources.
4. Drain gate before Apply B and before an R-functional rollback (not before R-compromise): stop new run admission
   with tooling (i), then wait until the active-run count is 0 or every active run is past its TTL.
5. Apply B: flip the five Worker bindings.
6. Verification in `hetzner_tunnel` mode: paired Access probes, mode-variant smoke, mode-variant DR drill, a live 410
   probe that proves the runner answered (Workers Logs show the `dispatch-stage` step fetched — no `isTenantErased`
   short-circuit — with a synthetic tenant tombstoned on the runner but not in R2), a synthetic mid-stage erasure that
   confirms the runner workspace for that `opKey` is gone (through the runner's signed status endpoint), the PQC probe,
   and the `/health` `dispatchMode` check (added by #14327 per CTO F4b; #14326's body also lists it, whichever lands first;
   verified before the flip).
7. Rollback classes: R-functional (drain, then flip the mode back to `staging_sink`); R-compromise skips the drain
   and runs, in order (CTO S2): (1) revoke every credential the runner host holds — its Doppler service tokens, the
   cloudflared tunnel token, and the repository credentials in #14326's credential inventory; (2) rotate
   `CALLBACK_HMAC_SECRET` through a Worker binding apply (`/v1/callbacks/stage` is on the public Worker origin); (3)
   revoke the runner Access service token; (4) destroy the runner's `cloudflare_zero_trust_tunnel_cloudflared`; (5) take
   a forensic `hcloud` snapshot (with a stated retention limit and deletion step, since it holds customer repository
   clones), then destroy the host by lowering `var.runner_stage` in a full-plan apply, never a raw API delete; (6)
   rotate `FACTORY_RUNNER_DISPATCH_HMAC_SECRET`; (7) flip the mode; (8) list runs whose callbacks were accepted between
   the first compromise indicator and step 2 via the telemetry query API and mark them suspect (marking mechanism:
   #14327). Rollback to the sink is unavailable after #14327 retires it or after
   2027-03-06, whichever is first; from then the halt state is a refusing mode (#14327 scope).
8. Sink retirement (#14327, later PR) and the 2027-03-06 deadline.
9. `## Diagnosis (no SSH)`, in order: `/health` `dispatchMode`; the Workers Observability telemetry query API for
   `runner_bridge_config_refused` / `dispatch_failed` (asserting on the returned reason, never reading a dashboard);
   the Cloudflare API tunnel-connections endpoint for the runner tunnel; `betterstack-query.sh` for the runner host's
   cloudflared and runner-service identifiers (precondition (vii)). Every §6 Workers Logs check uses the same query
   call. The Bot Fight Mode and Access-token-expiry checks in §2 name their Cloudflare API calls.

Staging of the single root is variable-gated, never `-target`: `var.runner_stage` validated to
`["none","access","host","tunnel_up"]` count-gates the A1/A2/A3 resources, and `var.factory_dispatch_mode` validated to
`["staging_sink","hetzner_tunnel"]` (default `staging_sink`) drives Apply B and its rollback (#14326/#14327 add these).
Each step is one full-plan apply that the agent runs; the runbook records its exact command line in a fenced block,
and the per-command authorization hold sits in a separate paragraph away from that block. All commands are phrased as
agent-run; no `ssh` command appears.

## Files to Edit

| Path | Change |
|---|---|
| `apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts` | URL-then-credential resolution; credential chokepoint + R2-2 membership check; `RunnerBridgeEnvLike` widened to an explicit `Pick`; staging-only regex; exported `RUNNER_PRODUCTION_HOSTS`; header comment |
| `apps/factory-orchestrator/worker/src/cf-runtime.ts` | Env interface gains three optional `FACTORY_RUNNER_*`; workflow deps take `bridgeConfig.credentials`; the refusal catch forwards `err.safeExtra` as the event's `extra` (variable names only) |
| `apps/factory-orchestrator/worker/src/contracts.ts` | Type-only reason literals (`runner_credentials_not_configured`, `runner_credentials_reused`); `PRODUCTION_FORBIDDEN_HOSTS` unchanged; `ALLOWED_GUARD_REFUSAL_REASONS` (`main-guard-do.ts`) intentionally unchanged |
| `apps/factory-orchestrator/worker/src/workflow.ts` | Dispatch `case 410` with bounded body `code` check; the `dispatch_failed` emit for `unexpected_status` adds `extra: { status }`; exported `HMAC_DIRECTIONS` (no edit to `buildCanonicalHmacInput` / `verifyCanonicalHmacHeader` / `BoundedNonceStore`) |
| `apps/factory-orchestrator/worker/test/runner-tunnel-bridge.test.ts` | Flip the dual-host test; credential, reuse, host and ordering tests; exact reasons on existing refusals |
| `apps/factory-orchestrator/worker/test/workflow-tunnel.test.ts` | Dispatch and redispatch 410 tests; stray/oversize 410 |
| `apps/factory-orchestrator/worker/dist/index.js` | Regenerated by `build-worker.ts` |
| `apps/factory-orchestrator/README.md` | Gate 3 section, env names, stale banner/bullets, ADR-241 D3 sentence |
| `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md` | Status line, runner topology + contract subsection, ADR-331 citations, §4 pointer |
| `knowledge-base/engineering/architecture/diagrams/model.c4` | `factoryRunner` + two PLANNED edges; sink edge description |
| `knowledge-base/engineering/architecture/diagrams/views.c4` | Include `platform.infra.factoryRunner` |
| `knowledge-base/engineering/architecture/diagrams/model.likec4.json` | Regenerated (lefthook `scripts/regenerate-c4-model.sh`) |

Explicitly not edited: any `.tf` file, `scripts/encryption-posture-ledger.json` (#14326 adds rows, #14327 removes the sink
rows), `apps/web-platform/**`, `docs/legal/**`, Eleventy legal mirrors, `LEGAL_DOC_SHAS`, `TC_VERSION`,
`dsar-export.ts`, `knowledge-base/product/roadmap.md`, `PRODUCTION_FORBIDDEN_HOSTS`, `dist/dispatch-sink.js`.

## Open Code-Review Overlap

None. Checked the 106 open `code-review` issues for `factory-orchestrator`, `ADR-344`, `runner-tunnel-bridge`,
`cf-runtime`, `dispatch-sink`, `encryption-posture-ledger`, `tunnel.tf` and `model.c4`; no body names any of them.

## Alternative Approaches Considered

| Approach | Why not |
|---|---|
| Docs-only PR | Leaves the cutover resting on sink credentials, the production runner host reachable by a variable change, and the 410 privacy gap (CTO T1) |
| Build the runner and tunnel now | New host, tunnel and gated Access app need operator authorization and their own design (brainstorm + ADR) — #14326 |
| New ingress rule on the production `soleur-web-platform` tunnel | Edits the guards protecting deploy/SSH/registry ingress; one config resource holds all three routes (CTO T2) |
| Retire the sink in the cutover PR | Removes the only rollback path (CTO T6) — #14327 retires it later |
| New ADR-351 for the topology | ADR-344 already owns the Gate 3 topology; #14326 opens an ADR for the execution-engine choice (CTO T7) |
| Map any 410 to `tenant_erased` | A stray 410 from anything in the path would read as an erasure (CLO) |
| Add the production runner host to `PRODUCTION_FORBIDDEN_HOSTS` | A web-platform parity test pins that set; the sink bundle inlines it (CTO R1) |
| Record the dispatch mode on the run row | Needs a Supabase migration, outside this PR's zero-live-mutation scope (CTO F10b-2: the replay guard is deferred to #14327 and records `bridgeMode` in the dispatch step result instead) |
| Add a contract version field | The canonical domain `soleur-factory/v1` already versions the wire (CTO R4) |

## User-Brand Impact

- **If this lands broken, the user experiences:** a founder's repository and code run on an execution path nobody
  qualified, because a reader took the Gate 3 report as a pass and authorized customer production runs; or work
  continues for a tenant whose data was erased, because a runner's `410 tenant_erased` was treated as a generic failure
  that an operator or escalation path can re-run (an Art. 17 failure, not a labeling issue); or, after #14327 flips the
  mode, a run replayed across a mode flip executes twice on two targets (guarded by the #14327 Apply B bundle, not by
  this PR).
- **If this leaks, the user's code and workflow are exposed via:** a runner dispatch credential shared with the
  disposable sink or with a Worker-internal secret, or exposed in logs, traces, Workflow state or the sink's environment,
  that lets someone forge HMAC-signed dispatches to the runner that executes customer code; or a too-wide host allowlist
  that sends staging runs to the future production runner host before production is authorized.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one founder's repository on an unqualified execution path is enough for brand
  damage; this is the customer-execution substrate (CPO concurred 2026-12-17).

CPO sign-off obtained at plan time (conditions folded into the Acceptance Criteria).
`soleur:engineering:review:user-impact-reviewer` runs at review time.

> **Addendum — 2026-12-17 (review, CLO rulings DI-1/UI-2 and UI-1):** two failure modes added after plan time.
> (1) **False erasure record:** an unsigned runner `410` `{code:"tenant_erased"}` could have cancelled a run as erased when
> no erasure happened. Mitigation: the run cancels only when the Worker's own tombstone confirms; otherwise it commits
> `failed` / `dispatch_runner_erased_unconfirmed` with an error-level event that runbook gate row (viii) routes to a
> person. The plan text above that says a runner 410 ends `cancelled` / `tenant_erased` at warning level is superseded.
> (2) **Customer repository on the unqualified staging runner:** a customer tenant dispatched while PA-42 is NOT LIVE.
> Mitigation: runbook §2.3 tenant admission precondition and gate row (ix) (#14327) admit synthetic `tenant-staging-*`
> tenants only until PA-42 is LIVE and the production-authorization PR merges.

## Observability

```yaml
liveness_signal:
  what: "Factory Orchestrator Worker /health (status ok, mode staging-qualified) as boot liveness, and the runner_bridge_config_refused telemetry event emitted by cf-runtime.ts whenever bridge resolution refuses"
  cadence: "per workflow run (config resolution) and on-demand health probe"
  alert_target: "none today: events are console JSON in Cloudflare Workers Logs only; routing to a person is runbook tooling precondition (viii), owned by #14327, and must hold before the mode flip"
  configured_in: "apps/factory-orchestrator/worker/src/cf-runtime.ts, apps/factory-orchestrator/worker/src/telemetry.ts, apps/factory-orchestrator/worker/src/index.ts, apps/factory-orchestrator/infra/worker.tf (observability.enabled=true, invocation_logs=false)"

error_reporting:
  destination: "console JSON in Sentry event shape via apps/factory-orchestrator/worker/src/telemetry.ts createDefaultSentrySink, NOT sent to Sentry (worker.tf has no tail_consumer, logpush or DSN); readable only in Cloudflare Workers Logs. Layer citation: none of layers 1-7 reaches a Cloudflare Worker today, a declared gap; read path is the Workers Observability telemetry query API (POST https://api.cloudflare.com/client/v4/accounts/<account>/workers/observability/telemetry/query, filtered on $metadata.service = soleur-factory-orchestrator-staging and the event name)"
  fail_loud: "GuardRefusalError 503 runner_credentials_not_configured | runner_credentials_reused, 403 production_tunnel_forbidden | host_not_in_staging_allowlist, and a runner_bridge_config_refused event carrying the reason plus, for runner_credentials_reused, extra.collidingVarA / extra.collidingVarB (variable names only, from GuardRefusalError.safeExtra); the entrypoint rethrows (committing the run terminal on refusal is #14327's); dispatch_failed with reason unexpected_status and extra.status for a stray dispatch 410"

failure_modes:
  - mode: "hetzner_tunnel selected with a missing, empty or whitespace-padded FACTORY_RUNNER_* credential"
    detection: "runner_bridge_config_refused event, reason runner_credentials_not_configured, before any request leaves the Worker (the instance errors; the run row terminal commit lands with #14327)"
    alert_route: "Cloudflare Workers Logs via the telemetry query API (no person-routed alert until precondition (viii), #14327)"
  - mode: "Runner credential reused (staging value, another runner member, or a Worker-internal secret)"
    detection: "runner_bridge_config_refused event, reason runner_credentials_reused, extra.collidingVarA / extra.collidingVarB naming the variables only"
    alert_route: "Cloudflare Workers Logs via the telemetry query API (no person-routed alert until precondition (viii), #14327)"
  - mode: "Dispatch or reconcile URL set to the production runner host"
    detection: "runner_bridge_config_refused event, reason production_tunnel_forbidden"
    alert_route: "Cloudflare Workers Logs via the telemetry query API (no person-routed alert until precondition (viii), #14327)"
  - mode: "Dispatch or reconcile URL not factory-runner-staging.soleur.ai (sink host, dev host, unset runner URL)"
    detection: "runner_bridge_config_refused event, reason host_not_in_staging_allowlist, emitted before credentials resolve or any fetch"
    alert_route: "Cloudflare Workers Logs via the telemetry query API (no person-routed alert until precondition (viii), #14327)"
  - mode: "FACTORY_DISPATCH_MODE has an unknown value"
    detection: "runner_bridge_config_refused event, reason invalid_dispatch_mode"
    alert_route: "Cloudflare Workers Logs via the telemetry query API (no person-routed alert until precondition (viii), #14327)"
  - mode: "Runner reports an erased tenant (410 code tenant_erased) on dispatch"
    detection: "workflow_tenant_erased_cancelled warning event (runId only) and terminal cancelled / tenant_erased in RunStateRepository"
    alert_route: "Cloudflare Workers Logs (warning level; expected outcome, not paged)"
  - mode: "Stray dispatch 410 without the tenant_erased code"
    detection: "dispatch_failed error event, reason unexpected_status, extra.status = 410; terminal failed / dispatch_unexpected_status (a reconcile 410 stays probe_error / reconcile_probe_error until #14326)"
    alert_route: "Cloudflare Workers Logs via the telemetry query API (no person-routed alert until precondition (viii), #14327)"

logs:
  where: "Cloudflare Workers Logs for soleur-factory-orchestrator-staging (observability.enabled=true, invocation_logs=false — no raw bodies or headers), read through the Workers Observability telemetry query API"
  retention: "Cloudflare Workers Logs retention of the Workers Paid plan (events carry runId only, no tenant identifier)"

discoverability_test:
  command: node apps/factory-orchestrator/worker/scripts/probe-health.ts
  expected_output: staging-qualified
```

The probe proves only that the bundle boots and serves `/health`; the refusal and classification paths are proven by
Guards 1-4.

## Encryption Posture

No new persistent store and no new live connection is introduced by this change: the Worker -> runner connection is
designed here and created by #14326, and the existing Worker -> sink connection is unchanged. The planned connection's
target posture, recorded so #14326 inherits it:

```yaml
at_rest:
  - store: "none introduced by this change (runner workspaces — cloned repositories on the runner host — are created by #14326, which owns their at_rest row)"
    mechanism: "not-applicable:no-store"
    evidence: "Files to Create / Files to Edit list no .tf, migration, cloud-init or compose file"
    defends_against: "not-applicable: no data is persisted by this change"
    does_not_defend: "Anything #14326 persists on the runner host, including cloned customer repositories on its root disk; that epic adds its own at_rest row before apply"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:no store exists"

in_transit:
  - connection: "factory-orchestrator Worker -> factory runner (factory-runner-staging.soleur.ai, PLANNED in #14326)"
    enforced_at: "apps/factory-orchestrator/worker/src/runner-tunnel-bridge.ts; apps/factory-orchestrator/worker/src/workflow.ts; apps/factory-orchestrator/worker/src/cf-runtime.ts"
    tls: "HTTPS / TLS 1.2+ to the Cloudflare edge, Cloudflare Tunnel (outbound-only cloudflared) to the runner, dedicated Access service token + 9-field directional HMAC-SHA256 with a dedicated runner secret + redirect: error"
    cert_verification: on
    does_not_defend: "Cloudflare edge TLS termination, a leaked runner Access token plus runner HMAC secret pair, classical TLS 1.2 key exchange on soleur.ai, the cloudflared-to-localhost leg on the runner host, or forged dispatch 410 / reconcile found_completed+headSha responses from anything that can answer as the runner origin (v0 responses are unsigned; signing decided by the #14326 ADR)"
    disclosed_as: not-publicly-claimed
```

#14326 adds the ledger rows (Worker -> runner, cloudflared -> localhost) before its apply; #14327 removes the sink rows.

## Infrastructure (IaC)

This change edits no Terraform. The runbook prescribes the following for #14326 / #14327 (terraform-architect review,
2026-12-17).

### Terraform changes

- Extend `apps/factory-orchestrator/infra/` (existing R2 backend on the Soleur account, `.pr-plan-skip` attended-apply
  model, ADR-331 account pin) with `runner-host.tf`, `runner-tunnel.tf`, `runner-access.tf`. Worker bindings in
  `worker.tf` then reference the service token and `random_password` directly (no cross-root remote state).
- Providers: keep `cloudflare ~> 5.30`, `doppler ~> 1.21`, `random ~> 3.6`; add `hcloud ~> 1.63` (matches the
  web-platform lock).
- Sensitive inputs: `TF_VAR_cf_factory_api_token` (Doppler `soleur-infra-privileged/prd` `CF_FACTORY_API_TOKEN`; needs
  Tunnel, Access and DNS edit on the zone), `TF_VAR_doppler_token_tf` (`DOPPLER_TOKEN_TF`), new
  `TF_VAR_hcloud_token_factory` (project-scoped token of a dedicated Hetzner project on the same Hetzner account, EU).
  Minted by Terraform: tunnel secret (`random_id`), `random_password.runner_dispatch_hmac_secret`, the Access service
  token secret, a Doppler service token for the runner's own config.

### Apply path

(a) cloud-init only — the runner host is not yet provisioned. `user_data` installs a pinned, hash-checked `cloudflared`;
the tunnel token reaches the host through a scoped Doppler service token, never raw in `user_data`. Apply A runs as
A1 (Access app/policy/token, verified by paired probes), A2 (host, `hcloud_firewall` with zero inbound rules, tunnel +
config, DNS), A3 (cloudflared start, verified by tunnel connections via the Cloudflare API); nothing in production is
touched. Apply B flips the five Worker bindings after the drain gate; rollback is a drained one-binding revert to
`staging_sink`. Each apply is attended and individually authorized; the Access creates halt a routine apply (ADR-331).

### Host fan-out

Not applicable: no `terraform_data` SSH provisioner under `apps/web-platform/infra/` is touched; the runner host is a
single new host in `apps/factory-orchestrator/infra/` with no fleet siblings.

### Distinctness / drift safeguards

- Isolated network: no `hcloud_network` membership with the web hosts' private subnet.
- EU location pin (Chapter V): `hcloud_server.location` comes from a variable validated to
  `contains(["hel1","fsn1","nbg1"], var.runner_location)` (default `hel1`, matching Article 30 PA-42); the apply-day
  availability probe selects only among these; with no capacity the apply halts, never a non-EEA fallback.
- Precondition that the Doppler config written is never `prd`; production runner credentials are decided in the
  production-authorization PR, never under a dev-rooted branch config.
- `ignore_changes = [secret]` on the tunnel only if a post-create plan shows a diff (fresh create, not import).
- Access service token `duration = 8760h`: confirm the account-level `cloudflare_notification_policy.service_token_expiry`
  in `apps/web-platform/infra/tunnel.tf` covers it, else add one.
- State: secrets minted by Terraform land in `soleur-terraform-state/factory-orchestrator/terraform.tfstate`
  (R2, encrypted at rest).

### Vendor-tier reality check

Hetzner `cpx` line (amd64), re-probed for `locations[].available` within the EU set `hel1` / `fsn1` / `nbg1` on the
apply day (`.server_types.available`, never `.supported`). Cloudflare Zero Trust Free covers tunnels and Access service
tokens (confirm seat accounting on the pricing page before apply). Dedicated Hetzner project: no project-create API — a
named automation gap carried as an `Operator-authorizes` hold on #14326.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-344 (no new ADR): add `#### 2.3.1 Gate 3 runner topology and runner wire contract` after §2.3's item list
(before `#### 2.4`) — dedicated Hetzner
runner host behind its own tunnel + Access app in the zone-owning account (ADR-331), staging hostname only until
production authorization, dedicated runner credentials and the R2 reuse set, the Worker-side contract v0 (proposed,
ratified by the #14326 runner ADR) with the domain `soleur-factory/v1` stated, the runner obligations above,
`dispatch-sink.ts` as reference behavior only, the shared-HMAC-module + golden-vector rule, the #14327 Apply B-bundle
requirements (refusal commit through the dispatch step, mode-flip replay guard; both deferred, not implemented here),
and the drained-rollback-while-sink-exists rule. Fix §2.3 item 1's ADR-331 citation; keep the §2.4 Tunnel-row
citation; add the runner carve-out sentence to the §2.4 "Stop expanding" bullet (a dedicated Hetzner host otherwise
contradicts it). Refresh the `> **Status:` line (stays `adopting`; verdict string
`NOT PASSED (PARTIAL)`). #14326 opens its own ADR for the execution-engine choice.

### C4 views

All three model files (`model.c4`, `views.c4`, `spec.c4`) were read for this plan. Enumeration:

- External human actors: none new (the founder/operator actors already exist; the runner adds no human role).
- External systems: Cloudflare (existing `cloudflare` element), Hetzner (existing `platform.infra.hetzner` container),
  Supabase (existing `factoryStateStore`), Sentry (existing). No new vendor.
- Containers / stores: new `factoryRunner` container (PLANNED - not built, Gate 3 target). No new store in this change.
- Access relationships: new `factoryOrchestrator -> factoryRunner` (dispatch + reconcile, PLANNED) and
  `factoryRunner -> factoryOrchestrator` (signed stage callbacks, PLANNED); the existing
  `factoryOrchestrator -> cloudflare` edge description names the sink as the current dispatch target.
- `views.c4`: add `platform.infra.factoryRunner` to the include list that already holds the three factory elements.
- Gates after the edit: `c4-model-freshness.test.sh` (regenerated `model.likec4.json`), `c4-count-parity.test.sh`, and
  every suite reading `model.c4` (census command in Phase 4).

### Sequencing

The topology is only true after #14326; the ADR amendment and C4 element describe the target state and say
"PLANNED - not built" until then. #14326 flips the wording when the runner exists.

## Guard Contract

### Guard 1 — Runner credential isolation (`runner-tunnel-bridge.ts` + `cf-runtime.ts`)

**Property.** In `hetzner_tunnel` mode, every Worker -> runner request (dispatch and reconcile) is authenticated only
with verbatim `FACTORY_RUNNER_*` values, and resolution fails closed before any request when any of the three is
missing, empty, whitespace-padded, or equal to another runner member, a staging credential, or a Worker-internal secret;
`staging_sink` credentials pass through byte-identical.

**Assembly.** Chokepoint: `resolveRunnerBridgeConfig()` returns `config.credentials`. Injection sites that must read it:
(1) `createRunnerTunnelBridge` (reconcile headers + HMAC), (2) the `FactoryRunWorkflow` deps built in `cf-runtime.ts`
(dispatch headers + HMAC via `dispatchStageOverTunnel`). `live-staging-smoke.ts` reads `FACTORY_STAGING_*` directly and
is `staging_sink`-only by design; it is outside the assembly.

**Mutation matrix.**

| # | Mutation (edit to the system under test) | Must go RED in |
|---|---|---|
| 1 | `cf-runtime.ts` passes `env.FACTORY_STAGING_ACCESS_CLIENT_ID` to the workflow while the bridge uses runner creds | wiring test (captured dispatch header is the runner id) |
| 2 | Bridge reconcile uses `env.FACTORY_DISPATCH_HMAC_SECRET` | wiring test with dispatch 524 -> reconcile: the reconcile signature verifies with the runner secret and fails with the staging one |
| 3 | `?? env.FACTORY_STAGING_*` fallback when a runner value is unset | "staging present, runner missing -> refused" case |
| 4 | Presence check covers `ACCESS_CLIENT_ID` only (second and third members unchecked) | per-member missing cases for SECRET and HMAC |
| 5 | Padding check removed (padded value accepted) | "runner HMAC = distinct value + `\n`" -> `runner_credentials_not_configured` |
| 6 | Worker-internal secrets removed from the membership set | "runner HMAC = `CALLBACK_HMAC_SECRET`" and "runner Access secret = `MAIN_GUARD_INTERNAL_SECRET`" cases |
| 7 | Staging values removed from the membership set | "runner Access id = `FACTORY_STAGING_ACCESS_CLIENT_ID`" and "runner Access secret = `FACTORY_STAGING_ACCESS_CLIENT_SECRET`" cases (no Worker-internal collision) |
| 8 | Membership check implemented as duplicate detection over the whole set with the unbound/empty skip removed | rows 26 and 26b (unbound entries; two equal non-runner entries) resolve |
| 9 | `staging_sink` credentials trimmed or presence-checked | byte-identical case: a staging HMAC with a trailing space still signs with the raw value (`toBe` on headers) |
| 10 | Presence check written as `v === undefined` (empty string accepted) | rows 2-3 `""` arms |
| 11 | Guard dispatch: the missing-member or collision table is emptied | H1 static table-shape assertions (6 missing-member cases; 30 collision cases) |
| 12 | `FACTORY_SUPABASE_SERVICE_ROLE_KEY` removed from the membership set | `worker.tf` `secret_text` drift test and row 18b |
| 13 | 32-byte minimum removed | row 16b (a distinct 31-byte runner HMAC -> `runner_credentials_not_configured`) |

Harness rows: (H1) static table-shape assertions: the missing-member table has length 6 and its member names equal the
three binding names; the generated collision table (3 runner members x 8 other entries, plus the 3 pairs within the
runner members: each of the 3 runner members against the 2 other runner members and the 8 non-runner entries, 3 x 10) has exactly 30 rows; (H2) must-PASS non-canonical input: distinct runner values containing interior spaces and non-ASCII printable
characters, with staging values present — resolves, and the captured dispatch carries them verbatim; (H3) must-PASS: `staging_sink` with
`FACTORY_RUNNER_*` set still uses the staging values and its dispatch HMAC verifies with `FACTORY_DISPATCH_HMAC_SECRET`;
(H4) the recorded step-result list contains `dispatch-stage` and `commit-run-outcome`, its serialization contains the
run's `opKey` (positive control), and it contains none of the six synthetic credential values (each at least 24
distinctive characters). Every synthetic runner value in H2 and H4 is at least 32 bytes.

Anchor: no stored value is compared; not applicable.

### Guard 2 — Staging-only runner host (`runner-tunnel-bridge.ts`)

**Property.** No configuration lets the Worker send a dispatch or reconcile request to any runner host other than
`factory-runner-staging.soleur.ai`, and `factory-runner.soleur.ai` is refused with `production_tunnel_forbidden` in every
mode, before any credential is resolved.

**Assembly.** `assertRunnerEndpointAllowed()` is the only URL gate; `FACTORY_RUNNER_TUNNEL_URL`,
`FACTORY_RUNNER_RECONCILE_URL` (explicit or derived) and `FACTORY_STAGING_DISPATCH_URL` all pass through it.
`RUNNER_PRODUCTION_HOSTS` and `PRODUCTION_FORBIDDEN_HOSTS` are both consulted there.

**Mutation matrix.**

| # | Mutation | Must go RED in |
|---|---|---|
| 1 | Regex widened to `^factory-runner[a-z0-9-]*\.soleur\.ai$` | `https://factory-runner-dev.soleur.ai/v1/dispatch` refused with `host_not_in_staging_allowlist` |
| 1b | Regex restored to the dual-host form AND `RUNNER_PRODUCTION_HOSTS` emptied (joint) | prod-host dispatch test |
| 2 | `RUNNER_PRODUCTION_HOSTS` emptied alone | prod-host test asserts reason `production_tunnel_forbidden` (the regex alone would give `host_not_in_staging_allowlist`) |
| 3 | Reconcile URL skips the allowlist (second member after a compliant dispatch URL) | explicit `FACTORY_RUNNER_RECONCILE_URL=https://factory-runner.soleur.ai/v1/reconcile` test |
| 4 | Trailing-dot strip removed | `FACTORY-RUNNER.SOLEUR.AI.` test asserts `production_tunnel_forbidden` (lowercasing is an equivalent mutant: `new URL` lowercases) |
| 6 | `assertRunnerEndpointAllowed` returns `rawUrl` instead of the rebuilt URL | must-PASS `https://factory-runner-staging。soleur.ai/v1/dispatch` (ideographic full stop) asserts `dispatchUrl` `toBe` `https://factory-runner-staging.soleur.ai/v1/dispatch` |
| 5 | Credential resolution moved ahead of (or between) URL validations | `hetzner_tunnel` with all three `FACTORY_RUNNER_*` unset: (a) tunnel URL `https://factory-runner.soleur.ai/v1/dispatch` -> `production_tunnel_forbidden`; (b) `http://factory-runner-staging.soleur.ai/v1/dispatch` -> `https_required`; (c) valid dispatch URL + reconcile URL on `factory-runner.soleur.ai` -> `production_tunnel_forbidden` |

Harness rows: (H1) must-PASS `https://factory-runner-staging.soleur.ai/v1/dispatch` and the explicit `:443` variant;
(H2) refusal tests assert the reason string, never only "throws"; (H3) host-normalization rows, expected results
checked by running `new URL` in bun (CTO S8; workerd parity unverified): `factory%2Drunner.soleur.ai`, an embedded tab
in `factory-runner.soleur.ai` and `factory-runner.soleur。ai.` -> `production_tunnel_forbidden`; a Cyrillic lookalike
of the staging host and `[::1]` -> `host_not_in_staging_allowlist`; port `:8443` and `u:p@` userinfo -> the existing
embedded-credentials-or-port refusal reason.

Anchor: not applicable.

### Guard 3 — Runner 410 classification (`workflow.ts` + `runner-tunnel-bridge.ts`)

**Property.** A runner dispatch `410` whose bounded JSON body has `code: "tenant_erased"` ends the run `cancelled` /
`tenant_erased` with no further runner call, whether it arrives on the first dispatch or on the redispatch after
reconcile `not_found`; any other dispatch `410` ends `failed` / `dispatch_unexpected_status` on the first dispatch and `failed` /
`redispatch_unexpected_status` on the redispatch (`workflow.ts` redispatch branch). (Reconcile 410 is #14326.)

**Assembly.** One classifier (`dispatchStageOverTunnel` response switch) and two consumers in
`FactoryRunWorkflow.run()`: the first-dispatch outcome switch and the redispatch-after-`not_found` branch. Tests stub
`isTenantErased` to false so the pre-check cannot satisfy them.

**Mutation matrix.**

| # | Mutation | Must go RED in |
|---|---|---|
| 1 | Dispatch `case 410` deleted | first-dispatch 410 test |
| 2 | Dispatch 410 mapped without the body `code` check | stray-410 test expects `failed` |
| 3 | Redispatch branch treats `tenant_erased` as failed | redispatch-410 test |
| 4 | Unbounded body read | row 11b, both arms (declared `content-length`; streamed body without it) |
| 5 | `isRecord(parsed)` guard removed from the 410 body check | row 11d (`null` body ends `unexpected_status`, not a thrown step error) |

Harness rows: (H1) fetch counts are asserted (first dispatch 1; redispatch path 3); (H2) must-PASS
non-canonical input: `{"code":"tenant_erased","detail":"x"}` still maps to `tenant_erased`; (H3) the captured
`workflow_tenant_erased_cancelled` event's key set equals exactly `{event, level, reason, surface, runId}`.

Anchor: not applicable.

### Guard 4 — Canonical HMAC golden vectors (`workflow.ts` + fixture)

**Property.** The Worker's canonical HMAC output for every direction equals the committed vectors, and the committed
vectors equal an independent reference implementation of the documented field order.

**Assembly.** `buildCanonicalHmacInput`, `createCanonicalHmacHeader`, `verifyCanonicalHmacHeader` in `workflow.ts`; the
fixture JSON; the in-test `node:crypto` reference.

**Mutation matrix.**

| # | Mutation | Must go RED in |
|---|---|---|
| 1 | Two canonical fields swapped in `buildCanonicalHmacInput` | (a) Worker == fixture (fields are pairwise distinct) |
| 2 | Default domain changed | (a) on a vector that omits `domain` |
| 3 | Method uppercasing removed | lowercase-method vector |
| 4 | Fixture hex edited alone | (b) reference == fixture |

Harness rows: (H1) direction coverage is checked against the exported `HMAC_DIRECTIONS`, so an emptied or partial
fixture is RED; (H2) must-PASS: the empty-body vector.

Anchor: a single diff that edits both `buildCanonicalHmacInput` and the fixture passes (a) but fails (b), because the
reference is assembled independently in the test from the documented field order; changing the reference too touches a
third place that review sees. #14326 tests its runner against the same fixture.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "prepare the Gate 3 qualification report" [brief] | Files to Create: `knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`; Phase 3 | mapped |
| 2 | "Hetzner live runner tunnel cutover plan (hetzner_tunnel mode in runner-tunnel-bridge.ts)" [brief] | Files to Create: cutover runbook; ADR-344 amendment; C4 edits; Worker hardening in `runner-tunnel-bridge.ts` / `cf-runtime.ts` / `contracts.ts` / `workflow.ts`; issues #14326, #14327 | mapped |
| 3 | "the ADR-344 Gate 3 closeout prerequisites" [brief] | Report "Gate 3 closeout prerequisites" section; Worker hardening (prerequisites landed here); #14326, #14327 | mapped |
| 4 | "reuse this worktree + draft PR (do not create a new one)" [brief] | Branch `feat-one-shot-14038-gate3-qual-hetzner-tunnel`, draft PR #14323 | mapped |
| 5 | "do not touch docs/legal/*, Eleventy legal mirrors, LEGAL_DOC_SHAS, TC_VERSION, or dsar-export.ts" [brief] | Files to Edit exclusion list; AC10 | mapped |
| 6 | "All applicable safety-critical acceptance scenarios in `ADR-344 §4` passing before authorizing customer production execution." [issue #14038] | Report Scenario Applicability Matrix; verdict `NOT PASSED (PARTIAL)` | mapped |
| 7 | "Keep `~74` legacy internal Inngest crons untouched (zero big-bang rewrite)" [issue #14038] | AC10 (no `apps/web-platform/` path in the diff) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Gate 3 qualification report | asks 1, 6 | asked |
| Cutover runbook | ask 2 | asked |
| ADR-344 amendment (topology + contract + citation fix + status line) | ask 2 | asked |
| C4 `factoryRunner` element + edges + regenerated `model.likec4.json` | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; the plan decides the runner topology, so the C4 record ships with it, and lefthook regenerates the JSON model |
| `runner-tunnel-bridge.ts` / `cf-runtime.ts` / `contracts.ts` credential + host hardening | asks 2, 3 | asked |
| `workflow.ts` dispatch 410 classification | ask 3 | asked — a runner 410 is part of the cutover's runner contract (CTO T1) |
| Golden HMAC vectors + test | — | inferred — justification: the runner contract rots without a shared anchor; CTO T2 requires the vectors in this PR so #14326 tests against them |
| Rebuilt `dist/index.js` | — | inferred — justification: `main.test.sh` bundle parity fails on any `src/` edit without it |
| README edits | ask 3 | asked — the stale "pending live apply" sentences contradict the closeout state |
| Issues #14326 / #14327 | asks 2, 3 | asked |
| `decision-challenges.md` | — | inferred — justification: technical-ruling delegation persists every ruling there |
| `tasks.md` | — | inferred — justification: plan skill contract for `soleur:work` |

### Split Assessment

- Subsystems touched: 2 — `apps/factory-orchestrator`, `knowledge-base`
- Planned files: 19 (7 create, 12 edit) | Estimated changed lines: ~900 (prose ~500: report,
  runbook, ADR, README, C4; code ~100; tests ~300), excluding the regenerated `dist/index.js`
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — PR-A offline Worker hardening (code, tests, fixture, bundle) / PR-B documents (report,
  runbook, ADR, C4, README). Disposition: kept as one PR per CTO T1 — the report's closeout list records the hardening as
  landed, and a split would force the report to describe unmerged code conditionally (learning 2026-12-09). If review
  finds the diff unreviewable, PR-A first is the fallback seam. Commits are ordered (1) RED tests + fixture, (2) GREEN
  src, (3) `dist/index.js` regeneration alone, (4) documents; the PR body excludes commit 3 from the reviewed-line count,
  and AC9's table lists per Guard row the mutation, the test name and the failing assertion message.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1** The report's first line under `## Executive Verdict` is `Gate 3: NOT PASSED (PARTIAL)` and the next is
  `This report does not authorize production customer runs.`; frontmatter `verdict:` starts with `NOT PASSED (PARTIAL)`;
  `git grep -nE 'Gate 3[^|]{0,40}\bPARTIAL\b' -- <report> <ADR-344> apps/factory-orchestrator/README.md | grep -v 'NOT PASSED (PARTIAL)'`
  prints nothing.
- [ ] **AC2** Every row under `## Scenario Applicability Matrix` has a first cell `<Category> #k`, per-category row counts
  equal the `(N)` in the matching ADR-344 §4 header (10, 4, 16, 2, 12, 2, 5), total 51, and each row carries exactly one
  of `live-verified`, `offline-only`, `requires-live-runner`, `requires-L1a`. Rows are counted with
  `awk '/^## Scenario Applicability Matrix/{f=1;next} /^## /{f=0} f && /^\| [A-Z]/' <report>` (flag-based).
- [ ] **AC3** The report cites `issuecomment-7807595409`, `847db5f7d979e083c70d20391205b9970ab3c947`, #14053, #14326 and
  #14327, lists DR-1..DR-7 by name, and contains the sentence `The factory orchestrator is not on the path to Segment B Partner #1-5 acceptance.`
- [ ] **AC4** The report contains `not a legal determination`, `synthetic-only` and `#14053`.
  `grep -niE '(GDPR|Art\. ?1[57]) compliant|erasure verified|production-ready|DPIA complete|PA-42 (is )?live|legally cleared'` over the
  report (excluding its `## Wording constraints` section and lines containing `not` or `never`) and the runbook prints
  nothing; the same grep over `git diff origin/main...HEAD -- <ADR-344> | grep '^+' | grep -v '^+++'` prints nothing.
- [ ] **AC5** (a) `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` exits 0; (b)
  `python3 scripts/lint-infra-no-human-steps.py <report>` prints `in 1 scanned file(s)` and exits 0; (c) inside the
  runbook's fenced blocks, `grep -nE '^\s*(sudo\s+)?ssh\s'` prints nothing; (d) the runbook opens with a STOP banner
  naming #14326.
- [ ] **AC6** ADR-344 frontmatter is still `status: adopting`; `grep -cE '^#### 2\.3\.1 Gate 3 runner topology and runner wire contract$'`
  on ADR-344 prints `1`; the `> **Status:` line no longer contains `apps/web-platform/infra/tunnel.tf`; §2.3 item 1 no
  longer cites ADR-331; the "Stop expanding" bullet contains the runner carve-out sentence; every remaining ADR-331
  citation sits in a sentence about Tunnel/Access placement or zero-public-IP links.
- [ ] **AC7** `model.c4` declares `factoryRunner` whose name contains `PLANNED - not built`; `views.c4` includes
  `platform.infra.factoryRunner`; `c4-model-freshness.test.sh`, `c4-count-parity.test.sh` and every suite listed by
  `git grep -l 'model\.c4' -- '*.test.ts' '*.test.sh'` pass.
- [ ] **AC8** `bun test apps/factory-orchestrator/worker/` green;
  `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json` clean;
  `bun apps/factory-orchestrator/worker/scripts/build-worker.ts --check` clean; `bash apps/factory-orchestrator/infra/main.test.sh` passes;
  `cd apps/web-platform && ./node_modules/.bin/vitest run test/server/factory-orchestrator-privacy.test.ts` passes.
- [ ] **AC9** Each Guard 1-4 mutation row was applied locally and observed RED, then reverted; the PR body lists the
  rows and the failing test names.
- [ ] **AC10** `git diff --name-only origin/main...HEAD | grep -E '(^|/)legal/|^apps/web-platform/|\.tf$|encryption-posture-ledger\.json$|product/roadmap\.md$|dsar-export'`
  prints nothing, and `git diff origin/main...HEAD -- apps/factory-orchestrator/worker/src/contracts.ts | grep -E '^[-+].*soleur\.ai'`
  prints nothing (the forbidden-host set is untouched).
- [ ] **AC10b** `git diff --name-only origin/main...HEAD` is a subset of Files to Create ∪ Files to Edit ∪
  {the plan file, `specs/feat-one-shot-14038-gate3-qual-hetzner-tunnel/session-state.md`}; in particular
  `apps/factory-orchestrator/worker/dist/dispatch-sink.js` is not in the diff.
- [ ] **AC11** `git grep -nE 'pending[^.]{0,40}G3-op1|does \*\*not\*\* remediate live staging|ADR-241. D3' -- apps/factory-orchestrator/README.md`
  prints nothing; the README links the report and runbook and lists `FACTORY_RUNNER_ACCESS_CLIENT_ID`,
  `FACTORY_RUNNER_ACCESS_CLIENT_SECRET`, `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` (names only).
- [ ] **AC12** The PR body says `Ref #14038` (never `Closes #14038`), states zero live mutations, states the post-merge
  bundle drift and which bundles changed, uses `NOT PASSED (PARTIAL)`, and states the factory orchestrator is not on the
  path to Segment B Partner #1-5 acceptance.
- [ ] **AC13** `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` exits 0.

### Non-Functional Requirements

- [ ] No `terraform apply`, Doppler write, or `gh workflow run` is executed by this change.
- [ ] Test fixtures are synthesized and gitleaks-clean (`cq-test-fixtures-synthesized-only`): `gitleaks dir` over the golden-vector fixture and test file exits 0, output recorded in the PR body (CTO S6). Vector keys stay under 32 bytes (for example `golden-vector-w2r-01`), so the 32-byte minimum refuses them as runner values.
- [ ] No raw tenant identifier and no credential value is added to any telemetry event or saved step result (Guard 1 H4,
  Guard 3 H3).

### Quality Gates

- [ ] CI's required `test` check on the pushed head is green.
- [ ] `soleur:engineering:review:user-impact-reviewer` runs at review (single-user-incident threshold).

## Domain Review

**Domains relevant:** Engineering, Legal, Operations, Product

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Rulings T1-T8, F4b, R3-R4 and the plan-review re-rulings F4a-2/F5-2/F10b-2 (deferred) and R1-2/R2-2 (see Decisions & Rulings). Docs + offline Worker hardening in
one PR; dedicated runner host and tunnel; dedicated credentials with a single verbatim-value reuse check (CTO R2-2); staging-only host through a
bridge-local production-host set; ADR-344 stays `adopting`; sink retired later; runner build is its own epic.

### Legal (CLO + `soleur:gdpr-gate`)

**Status:** reviewed
**Assessment:** Not blocking beyond wording. The report makes no legal claim (AC4), states synthetic-only and "not a
legal determination", and names #14053 (EC-1..EC-5) and DPIA-1 Trigger #1 as outstanding. Article 30 PA-42 already names
Hetzner `hel1` as the stage-runner design target; the register amendment and Hetzner posture-row confirmation belong to
#14326 (worded conditional on its merge); DPIA re-screen stays with production authorization (#14053). The 410 mapping
is sound for Art. 17 when gated on the body code and free of raw tenant IDs. `soleur:gdpr-gate` (plan mode): no
Critical; one High (Chapter V — runner location not pinned) folded in as the EU location pin; Lows: log retention
period (events carry `runId` only) and runner-written artifacts on a 410, which #14326 owns.

### Operations (terraform-architect)

**Status:** reviewed
**Assessment:** Runner IaC extends `apps/factory-orchestrator/infra/` (not a new root) with a dedicated Hetzner project
token, isolated network, zero-inbound firewall, cloud-init cloudflared, Apply A split A1/A2/A3 and a drained Apply B.
Runbook commands go in fenced blocks, phrased agent-run, with the authorization hold away from apply lines.

### Product/UX Gate

**Tier:** none
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

No file in Files to Create / Files to Edit matches a UI surface; the mechanical override did not fire. CPO signed off
the single-user-incident threshold with four conditions, all folded in: the `NOT PASSED (PARTIAL)` headline and
no-authorization sentence (AC1, CTO R3); a failing test for each hardening claim (Guards 1-4, AC8/AC9); #14326 and
#14327 milestoned Post-MVP / Later; roadmap placement recorded as an operator row and stated in the PR body (AC12).

## Test Scenarios

| # | Layer | Scenario | Expected |
|---|---|---|---|
| 1 | unit | `hetzner_tunnel`, three distinct runner values (one containing interior spaces), staging values present | resolves; credentials are the runner values, verbatim |
| 2 | unit | runner Access id unset, and `""` (staging present) | `runner_credentials_not_configured` (two cases) |
| 3 | unit | runner Access secret, then runner HMAC, each unset and `""` | `runner_credentials_not_configured` (four cases) |
| 4 | unit | runner HMAC equals `FACTORY_DISPATCH_HMAC_SECRET` | `runner_credentials_reused` |
| 5 | unit | `staging_sink` with runner values set | staging values used |
| 6 | unit | dispatch URL `https://factory-runner.soleur.ai/v1/dispatch` (both modes) | `production_tunnel_forbidden` |
| 7 | unit | staging dispatch URL + reconcile URL on `factory-runner.soleur.ai` | `production_tunnel_forbidden` |
| 8 | unit | `FACTORY-RUNNER.SOLEUR.AI.` variant | `production_tunnel_forbidden` |
| 9 | unit | first dispatch returns `410 {"code":"tenant_erased"}`, `isTenantErased` stubbed false | `cancelled` / `tenant_erased`; fetch count 1 |
| 10 | unit | dispatch 524 -> reconcile `not_found` -> redispatch returns 410 + code | `cancelled` / `tenant_erased`; fetch count 3 |
| 11a | unit | 410 with body `{}` / non-JSON / `{"code":"other"}` | `failed` / `dispatch_unexpected_status`; `dispatch_failed` carries `extra.status = 410` |
| 11b | unit | 410 with body `{"code":"tenant_erased","pad":"<65 KiB of x>"}`, once with declared `content-length`, once as a `ReadableStream` without it | both `failed` / `dispatch_unexpected_status`; fetch count 1 |
| 11c | unit | dispatch 524 -> reconcile `not_found` -> redispatch returns 410 with body `{}` | `failed` / `redispatch_unexpected_status`; fetch count 3 |
| 11d | unit | dispatch 410 with body `null`, `[]`, `"tenant_erased"`, `{"code":["tenant_erased"]}`, invalid UTF-8, deep nesting under 64 KiB | each `failed` / `dispatch_unexpected_status`; no thrown step error |
| 12 | unit | `hetzner_tunnel` wiring, dispatch 524 so the workflow reconciles | both requests carry the runner Access id/secret; each signature verifies with the runner secret and fails with `FACTORY_DISPATCH_HMAC_SECRET` |
| 13 | unit | golden vectors | Worker == fixture == independent `node:crypto` reference; directions exhaustive |
| 14 | gate | C4 freshness / count parity / every `model.c4` suite | pass |
| 15 | gate | `lint-infra-no-human-steps.py --changed` and explicit report path | exit 0, report scanned |
| 16 | unit | runner HMAC = a distinct value + trailing `\n` | `runner_credentials_not_configured` |
| 16b | unit | runner HMAC = a distinct 31-byte value | `runner_credentials_not_configured` |
| 17 | unit | runner HMAC = `CALLBACK_HMAC_SECRET` | `runner_credentials_reused` |
| 18 | unit | runner Access secret = `MAIN_GUARD_INTERNAL_SECRET` / `REPAIR_ATTESTATION_SECRET` / `PRIVACY_HMAC_SECRET` | `runner_credentials_reused` (one case each) |
| 18b | unit | runner Access secret = `FACTORY_SUPABASE_SERVICE_ROLE_KEY` | `runner_credentials_reused` |
| 19 | unit | two runner members equal | `runner_credentials_reused` |
| 20 | unit | runner Access id = `FACTORY_STAGING_ACCESS_CLIENT_ID` / runner Access secret = `FACTORY_STAGING_ACCESS_CLIENT_SECRET` (no Worker-internal collision) | `runner_credentials_reused` (one case each) |
| 21 | unit | `hetzner_tunnel` + `FACTORY_RUNNER_TUNNEL_URL=https://dispatch-staging.soleur.ai/v1/dispatch` | `host_not_in_staging_allowlist` (runner creds never sent to the sink) |
| 22 | unit | `staging_sink` + `FACTORY_STAGING_DISPATCH_URL=https://factory-runner-staging.soleur.ai/v1/dispatch` | `host_not_in_staging_allowlist` |
| 23 | unit | `FACTORY_DISPATCH_MODE="HETZNER_TUNNEL"` | `invalid_dispatch_mode` |
| 24 | unit | `FACTORY_DISPATCH_MODE="  "` | resolves `staging_sink` |
| 25 | unit | `hetzner_tunnel`, `FACTORY_RUNNER_TUNNEL_URL` unset, creds valid | `host_not_in_staging_allowlist` (reason asserted) |
| 26 | unit | `hetzner_tunnel`, distinct runner values, `PRIVACY_HMAC_SECRET` and the staging credential bindings unset | resolves (unbound set entries are skipped) |
| 26b | unit | `hetzner_tunnel`, distinct runner values, `CALLBACK_HMAC_SECRET === FACTORY_DISPATCH_HMAC_SECRET` | resolves (only runner values are checked) |
| 27 | unit | `staging_sink` with a staging HMAC secret carrying a trailing space | dispatch headers `toBe` the raw staging values; the HMAC verifies with the raw secret; `FACTORY_RUNNER_*` never read |
| 28 | unit | `staging_sink` regression | dispatch headers carry the staging Access id and the HMAC verifies with `FACTORY_DISPATCH_HMAC_SECRET`; every saved step result contains no credential value |
| 29 | unit | `https://factory-runner-dev.soleur.ai/v1/dispatch`; `https://factory-runner-staging.soleur.ai:443/v1/dispatch` | `host_not_in_staging_allowlist`; resolves |
| 30 | unit | dispatch 410 body `{"code":"tenant_erased","detail":"x"}` | `cancelled` / `tenant_erased`; the `workflow_tenant_erased_cancelled` key set equals exactly `{event, level, reason, surface, runId}` |
| 31 | unit | `hetzner_tunnel`, runner HMAC equal to `CALLBACK_HMAC_SECRET` | the `runner_bridge_config_refused` event's `extra` equals `{ collidingVarA: "FACTORY_RUNNER_DISPATCH_HMAC_SECRET", collidingVarB: "CALLBACK_HMAC_SECRET" }` and contains no secret value |

No e2e layer: nothing user-facing changes, and the live runner path does not exist yet.

## Dependencies & Risks

- **Bundle drift after merge** — the live staging Worker runs the previous bundle until an authorized apply; the next
  unrelated apply deploys this code, which is why rows 27-28 pin the `staging_sink` path. The report and PR body say so.
- **Superseding prior rulings** — the 2026-12-16 T4 ruling accepted both runner hosts; T4 + R1 supersede it in the
  append-only log. The flipped test documents the change.
- **Two forbidden-host sources** — `PRODUCTION_FORBIDDEN_HOSTS` and `RUNNER_PRODUCTION_HOSTS`; acceptable while the
  bridge is the single runner-URL resolver (CTO R1). Merge them if a second resolver appears.
- **Runner contract drift** — mitigated by the golden vectors, the explicit domain, and "v0 (proposed)" status.
- **Verification tooling pinned to the sink** — the runbook's T6 gate depends on #14326 delivering mode variants;
  tooling items (i)-(vi) and the deferred hardening (F4a-2, F10b-2, F5-2, F4b) are recorded as comments on #14326 and
  #14327 at plan time (issuecomment-7808862528, -7808863150, -7809176585, -7809177384); items (vii)-(viii) and the CTO S2/S4/S7
  rulings are recorded at deepen time (issuecomment-7809496329, -7809496984).
- **Sink PQC deadline vs an overdue milestone** — #14327 sits in "Post-MVP / Later", whose due date (2026-05-29) is
  already past and precedes the 2027-03-06 deadline, so the milestone gives no deadline protection; recorded as an
  `operator (schedule)` row in `decision-challenges.md` (row wording corrected by a superseding row).
- **Sink PQC exception expiry 2027-03-06** — tracked on #14327.
- **Hetzner project creation has no API** — named hold on #14326.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- The report's "0 drift" is a statement about the 2026-12-17 apply at `847db5f7`, not about `main` after this PR; word
  it with the SHA, never as a standing property.
- Every sentence about the runner, its host or its tunnel is future/conditional ("PLANNED", "#14326 will") until #14326
  merges (learning 2026-12-09).
- AC2's row count is bounded to the matrix section with a flag-based `awk`; a range pattern self-matches its heading.
- `lint-infra-no-human-steps.py` silently drops a missing explicit path and CI only scans its `SCAN_DIRS`
  (`knowledge-base/engineering/audits/` is not one) — AC5(b) checks the scanned-file count.
- Cloudflare Workflows re-runs `run()` from the top on every resume; anything outside a `step.do` callback (including
  `runFactoryWorkflowEntrypoint`'s config resolution) runs again. That is why the refusal commit and the mode-flip guard
  are #14327's, inside step callbacks — never add a terminal commit or a mode check between steps in this PR.
- Never trim a credential: the Worker would sign with a key the runner does not hold. Padded runner values are refused.
- Any `.c4` edit triggers lefthook to regenerate `model.likec4.json`; commit it with the `.c4` change or
  `c4-model-freshness.test.sh` fails in CI.

## References

- ADR-344: `knowledge-base/engineering/architecture/decisions/ADR-344-factory-loop-orchestrator-and-internal-workflows.md`
- ADR-331: `knowledge-base/engineering/architecture/decisions/ADR-331-tunnel-and-access-gate-live-in-the-zone-owning-account.md`
- Gate 2 report: `knowledge-base/engineering/audits/2026-12-15-adr-344-gate2-qualification-report.md`
- Live receipt: https://github.com/jikig-ai/soleur/issues/14038#issuecomment-7807595409
- Prior plan: `knowledge-base/project/plans/archive/20261216-133338-2026-12-16-feat-adr-344-gate3-runtime-prep-plan.md`
- Issues: #14038, #14053, #14326, #14327
