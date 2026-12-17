---
title: "ADR-344 Gate 3 Qualification Report — Live Staging Convergence, Live DR Drill, Scenario Applicability and Runner Tunnel Closeout Prerequisites"
date: 2026-12-17
issue: 14038
related: [13980, 14038, 14053, 14260, 14273, 14309, 14323, 14326, 14327]
adr: ADR-344
verdict: "NOT PASSED (PARTIAL)"
brand_survival_threshold: single-user incident
---

# ADR-344 Gate 3 Qualification Report

> **Ref #14038, Ref #14053 — not Closes.** This report records Gate 3 evidence gathered so far. It closes neither issue. Both `#14038` and `#14053` stay OPEN.

## Executive Verdict

Gate 3: NOT PASSED (PARTIAL)
This report does not authorize production customer runs.

- **ADR-344 status:** stays `adopting`. Promotion to `accepted` waits for every item under "Gate 3 closeout prerequisites" below.
- **Live on staging (synthetic-only):** the Supabase EU Postgres `RunStateRepository` and `ADR-309` approval/intent persistence, the staging IaC (32 resources, 0 drift at the apply on `847db5f7d979e083c70d20391205b9970ab3c947`), and the live DR + Art. 17 erasure drill (Art. 15 export not exercised; `7/7` PASS), per the receipt at <https://github.com/jikig-ai/soleur/issues/14038#issuecomment-7807595409>.
- **Offline only:** the C4 model and this PR's Worker-side runner hardening (dedicated runner credentials, staging-only runner host, a dispatch `410` that cancels only when the body carries `code: "tenant_erased"` and the Worker's own tombstone confirms, golden HMAC vectors).
- **Open:** the Hetzner runner and its tunnel are NOT built (`#14326`); the cutover and sink retirement are not executed (`#14327`); L1a external-counsel review is NOT cleared (`#14053`); DPIA-1 Trigger #1 is outstanding.
- **Personal data:** `PA-42` remains NOT LIVE for customer personal data. Every live check in this report ran on synthetic tenants only.
- **Scenario applicability:** of the 51 ADR-344 §4 scenarios, 2 are proven by the live drill, 19 rest on offline conformance only, 29 need the live runner, and 1 needs L1a (see "Scenario Applicability Matrix").
- **Roadmap position:** The factory orchestrator is not on the path to Segment B Partner #1-5 acceptance.

This report is an engineering record. It is not a legal determination.

## Gate 3 Evidence Matrix

Tags: `live` = exercised on live staging infrastructure (synthetic data only); `offline` = verified by tests, bundle parity or model checks without a live run; `open` = not done.

| Gate 3 leg | Tag | Evidence | Scope and limits |
|---|---|---|---|
| `RunStateRepository` (Supabase EU Postgres) + `ADR-309` approval/intent wiring | live | Code: PR #14260 "ADR-344 Gate 3 offline runtime prep (Postgres RunState, privacy wiring, tunnel bridge, C4)", merge commit `566dedbe0d404e666f9b4ff40d27dd9c0192e691` (2026-12-16T16:08:51Z). Live exercise: DR-1, DR-2 and DR-6 in the receipt <https://github.com/jikig-ai/soleur/issues/14038#issuecomment-7807595409> | `soleur-dev` Supabase EU Postgres; synthetic tenants `tenant-staging-dr-*`; no customer rows |
| Staging IaC convergence | live | PR #14273 (dev Supabase staging TF bindings and anti-prod-ref guards), merge commit `20fac986544efeb1a3f60efe5b876049eb432193` (2026-12-17T00:29:23Z); PR #14309 (`fetch_redirect_error` pin and staging apply provenance), merge commit `847db5f7d979e083c70d20391205b9970ab3c947` (2026-12-17T13:03:55Z). Receipt: 32 staging resources converged in R2 state `soleur-terraform-state/factory-orchestrator/terraform.tfstate` from a detached checkout of `847db5f7d979e083c70d20391205b9970ab3c947`; post-apply `terraform plan -detailed-exitcode` exited `0` ("No changes") | The 0-drift statement is pinned to that apply; see "Drift honesty note" |
| Live DR + Art. 17 erasure drill (Art. 15 export not exercised) | live | `live-staging-dr-drill.ts --live`, exit `0`, `7/7` PASS (receipt <https://github.com/jikig-ai/soleur/issues/14038#issuecomment-7807595409>, 2026-12-17T13:32:52Z). Per check, verbatim from the receipt: DR-1 `approval_and_intent_rpo_zero` (349 ms) PASS; DR-2 `run_state_rpo_zero` (849 ms) PASS; DR-3 `health_and_telemetry_within_rpo` (120 ms) PASS; DR-4 `workflow_recovery_and_epoch_fence_ok` (83 ms) PASS; DR-5 `substrate_rto_and_erase_verified` (1259 ms) PASS; DR-6 `intent_replay_idempotent` (203 ms) PASS; DR-7 `unauthorized_and_erased_blocked` (286 ms) PASS. Cleanup: `postgresOk: true`, `r2Ok: true`, `errors: []` | Synthetic-only (`tenant-staging-dr-*`) on `soleur-dev` EU Postgres and R2 EU; no personal data processed. Dispatch went to the staging sink, not a runner |
| Privacy endpoints on the staging Worker | live | DR-5: live `POST /v1/privacy/tenants/:tenantId/erase` (`PRIVACY_HMAC_SECRET`, `CallbackInboxDO`, `factory_can_erase_tenant` pre-flight, 30-day R2 tombstone, Postgres erase, R2 purge) returned `200` with `status: "erased"` and `verifiedEmpty: true`; that is the Worker's self-report, and the check does not re-read R2 or Postgres itself. DR-7: an invalid-HMAC callback returned status `401` and a signed post-erasure callback returned status `410`; the check reads status codes only, not the response body, so it does not observe a `tenant_erased` code | The receipt itemizes the erase path only; it does not itemize a live `export-manifest` (Art. 15) call. The web-platform caller (PR #14260) fails closed and is disabled when unconfigured; this report makes no claim about its production configuration. The `dsar-export.ts` hook stays with `#14053` |
| C4 architecture model | offline | `factoryOrchestrator`, `factoryArtifactStore`, `factoryStateStore` added by PR #14260 (`566dedbe0d404e666f9b4ff40d27dd9c0192e691`); this PR adds a `factoryRunner` container and two edges marked "PLANNED - not built (Gate 3 target)" | Model of the target state; the runner does not exist |
| Worker-side runner hardening (this PR, #14323) | offline | Dedicated `FACTORY_RUNNER_ACCESS_CLIENT_ID`, `FACTORY_RUNNER_ACCESS_CLIENT_SECRET`, `FACTORY_RUNNER_DISPATCH_HMAC_SECRET` read only in `hetzner_tunnel` mode, failing closed on a missing, empty, whitespace-padded or sub-32-byte value and on reuse of any other runner, staging or Worker-internal secret; runner host narrowed to `factory-runner-staging.soleur.ai` with a bridge-local `RUNNER_PRODUCTION_HOSTS` refusing `factory-runner.soleur.ai`; a dispatch `410` with body `code: "tenant_erased"` commits `cancelled` / `tenant_erased` only when the Worker's own tombstone (`isTenantErased`) confirms, and otherwise `failed` / `dispatch_runner_erased_unconfirmed` with a distinct `dispatch_runner_erased_unconfirmed` event; any other `410` commits `failed`, unless the Worker's own tombstone confirms the erasure at commit, in which case `commitTerminalOutcome` commits `cancelled` / `tenant_erased`; committed golden HMAC vectors with an independent in-test reference; rebuilt `dist/index.js` | Unit tests and bundle parity only: worker suite 317 pass / 0 fail, 30 Guard 1-4 mutation rows each observed failing then reverted (`knowledge-base/project/specs/archive/20261217-184107-feat-one-shot-14038-gate3-qual-hetzner-tunnel/ac9-mutation-table.md`). `FACTORY_DISPATCH_MODE` stays unbound, so the live staging Worker keeps the `staging_sink` path. Not deployed until a separately authorized staging apply |
| Hetzner runner and its Cloudflare Tunnel | open | NOT built. No runner serves `/v1/dispatch` or `/v1/reconcile` or calls `/v1/callbacks/stage`. Build: `#14326`; cutover execution: `#14327` | The `hetzner_tunnel` mode exists in `runner-tunnel-bridge.ts` but has never carried traffic |
| L1a external-counsel review | open | NOT cleared. `#14053` (EC-1..EC-5) and DPIA-1 Trigger #1 outstanding | No legal clearance is claimed or implied |

## Scenario Applicability Matrix

One row per ADR-344 §4 scenario, using the ADR's category names and per-category counts. Every scenario passed the Gate 2 offline conformance suite (`apps/factory-orchestrator/worker/test/adr-344-conformance.test.ts`, 51/51, per the [Gate 2 report](./2026-12-15-adr-344-gate2-qualification-report.md)); the status column records the strongest evidence that exists today. Status values: `live-verified` (proven by the live drill receipt), `offline-only` (offline conformance only; a live proof would not need the runner but has not run), `requires-live-runner` (a live proof needs the Hetzner runner path, `#14326` / `#14327`), `requires-L1a` (a live proof touches customer personal data and needs `#14053`).

| scenario | summary | status | evidence |
|---|---|---|---|
| Durability & Recovery #1 | Crash after stage dispatch, before acknowledgement; reconcile before retry | requires-live-runner | Needs a runner serving `/v1/reconcile`; the staging sink serves `/v1/dispatch` only |
| Durability & Recovery #2 | Stage executor crashes after pushing a commit; `Soleur-Op-Key` trailer reconciles `headSha` | requires-live-runner | Needs real stage execution that pushes commits |
| Durability & Recovery #3 | Crash after inbox insertion, before the state transition commits | requires-live-runner | Legitimate stage callbacks come from the runner; DR-2 shows OCC transitions on live Postgres but not this crash window |
| Durability & Recovery #4 | Crash after approval consumption, before external dispatch; same `operationId` resumes idempotently | live-verified | DR-1 (atomic `AuthorizedActionIntent` consumption, RPO 0) and DR-6 (idempotent `transitionActionIntent` replay) on live Postgres; intent layer only |
| Durability & Recovery #5 | Crash after `spend_cap` consumption, before ledger mutation; increase applied once | offline-only | Gate 2 conformance suite; no live `BudgetLedger` check in the receipt |
| Durability & Recovery #6 | Duplicate completion or webhook event; inbox deduplication no-ops | requires-live-runner | Completion events originate from the runner |
| Durability & Recovery #7 | Approval arrives while the orchestrator is unavailable; durable delivery resumes | offline-only | Gate 2 conformance suite; DR-1 shows approval persistence (RPO 0) but not delivery across an outage |
| Durability & Recovery #8 | Workflow resumes cleanly after provider restart | requires-live-runner | A clean resume needs an in-flight run with dispatched stages; DR-4 in the receipt covers epoch fencing only |
| Durability & Recovery #9 | Original provider resumes after replacement; stale `executionEpoch` rejected fail-closed | live-verified | DR-4 `workflow_recovery_and_epoch_fence_ok` (83 ms): stale `executionEpoch` fencing rejected |
| Durability & Recovery #10 | Old and new immutable workflow definitions coexist across concurrent runs | offline-only | Gate 2 conformance suite |
| State-Machine & Transition Integrity #1 | Transition-table rows serialize to `WorkflowTransitionRule` edges without losing status | offline-only | `workflow-validator.ts` + Gate 2 conformance suite |
| State-Machine & Transition Integrity #2 | Reference workflow validator: reachability, deterministic predicates, exhaustive events | offline-only | `workflow-validator.ts` + Gate 2 conformance suite |
| State-Machine & Transition Integrity #3 | Terminal-state closure | offline-only | Gate 2 conformance suite |
| State-Machine & Transition Integrity #4 | Wrong-status callback rejected idempotently | offline-only | Gate 2 conformance suite |
| Security, Isolation Admission & Authorization #1 | Isolation capability matrix gives explicit allow/deny for every pair | offline-only | Gate 2 conformance suite (pure admission function) |
| Security, Isolation Admission & Authorization #2 | Managed-sandbox attestation rejected unless capabilities satisfy the profile | requires-live-runner | Needs a real runtime provider to attest |
| Security, Isolation Admission & Authorization #3 | Configuration or image change after isolation verification fails closed | requires-live-runner | Needs a real runtime image and `CapabilityAttestation` |
| Security, Isolation Admission & Authorization #4 | Read-only capability admission fails closed without RO enforcement | requires-live-runner | Needs the runner's sandbox capabilities |
| Security, Isolation Admission & Authorization #5 | Non-ephemeral runtime rejected for stages requiring ephemeral runtime | requires-live-runner | Needs the runner's runtime capabilities |
| Security, Isolation Admission & Authorization #6 | Policy-required `implementation` approval suspends in review until `headSha` + digest match | requires-live-runner | Needs real stage output (`headSha`, diff digest) |
| Security, Isolation Admission & Authorization #7 | New push or rebase after `implementation` approval clears it | requires-live-runner | Needs real pushes from the runner |
| Security, Isolation Admission & Authorization #8 | Single-use approval anti-replay (`ADR-309` atomic consume) | offline-only | Gate 2 conformance suite; DR-1 and DR-6 exercise the consume RPC live, but the receipt does not itemize a reuse-refusal case |
| Security, Isolation Admission & Authorization #9 | Approver demoted or requester removed before consume; execution rejected | offline-only | Gate 2 conformance suite |
| Security, Isolation Admission & Authorization #10 | Cross-tenant artifact, KB or approval access rejected at the Trusted Execution Boundary | offline-only | Gate 2 conformance suite |
| Security, Isolation Admission & Authorization #11 | Read-only review agent write, exec or unallowlisted egress blocked outside the LLM | requires-live-runner | Enforcement lives in the runner sandbox |
| Security, Isolation Admission & Authorization #12 | Approval revoked before deployment; trusted merge/deploy gate fails closed | requires-live-runner | Needs the live merge/deploy path |
| Security, Isolation Admission & Authorization #13 | `headSha` changes after approval; SHA-bound approvals clear | requires-live-runner | Needs real branch commits |
| Security, Isolation Admission & Authorization #14 | Knowledge proposal touching a protected constraint is blocked without authorization | offline-only | Gate 2 conformance suite |
| Security, Isolation Admission & Authorization #15 | Concurrent tasks exceeding the hard credit cap blocked by `BudgetLedger` hold | offline-only | Gate 2 conformance suite |
| Security, Isolation Admission & Authorization #16 | Emergency kill switch terminates or isolates active execution across sandboxes | requires-live-runner | Needs running sandboxes; DR-5 checks only the Worker's self-reported erase result |
| Async Compounding, Forensics & Privacy #1 | Compounding failure cannot delay `Ship`; `Review PASS` `headSha` never mutated by KB writes | requires-live-runner | Needs real Review and Ship stages |
| Async Compounding, Forensics & Privacy #2 | Pre-redaction, tenant erasure of `ArtifactStore`, compounding ceiling degrades gracefully | requires-L1a | DR-5 shows the Worker's self-reported synthetic erase result (`verifiedEmpty: true` in its own response); real personal data needs `#14053` and DPIA-1 Trigger #1 |
| Concurrency, Merge & Production Safety #1 | Two agents merge simultaneously; monotonic `fencingToken` enforced | requires-live-runner | Needs the live merge service and agent runs |
| Concurrency, Merge & Production Safety #2 | `main` red while a PR is queued; merges pause via `paused_andon` | requires-live-runner | Needs live merges against a real repository |
| Concurrency, Merge & Production Safety #3 | Main Guard trips after Merge Queue enqueue, before merge; PR dequeued | requires-live-runner | Needs a live GitHub Merge Queue run |
| Concurrency, Merge & Production Safety #4 | `main` advances while production serves the prior `deployedSha` | requires-live-runner | Needs live deploys |
| Concurrency, Merge & Production Safety #5 | Run A verified healthy while Run B advances `main` (R35) | requires-live-runner | Needs pipelined live deploys |
| Concurrency, Merge & Production Safety #6 | Cancellation after a queued PR already merged; GitHub reconciliation prevents a wrong `cancelled` (R35) | requires-live-runner | Needs live merges and webhooks |
| Concurrency, Merge & Production Safety #7 | Cancel, timeout or fault after merge, before deploy completes; `ShipSubstate` remediation | requires-live-runner | Needs live merge and deploy |
| Concurrency, Merge & Production Safety #8 | Deployment authorization revoked after dispatch or merge boundary | requires-live-runner | Needs live dispatch to a runner |
| Concurrency, Merge & Production Safety #9 | Repair workflow fails within one bounded attempt; escalates P1, merges stay paused | requires-live-runner | Needs a live repair run |
| Concurrency, Merge & Production Safety #10 | Zombie stage executor with an expired lock rejected by stale `fencingToken` | requires-live-runner | Needs a live runner holding a lock |
| Concurrency, Merge & Production Safety #11 | Merge Queue `merge_group` SHA differs from the reviewed head; CI re-verifies | requires-live-runner | Needs a live GitHub Merge Queue run |
| Concurrency, Merge & Production Safety #12 | Irreversible side effect classed `forward_fix_only` blocks auto-revert | offline-only | Gate 2 conformance suite (policy classification) |
| Context & Financial Consistency #1 | Constraints digest changes mid-run; deterministic revalidation or replanning | offline-only | Gate 2 conformance suite |
| Context & Financial Consistency #2 | Overlapping budget reservations hold the settled-plus-outstanding invariant atomically | offline-only | Gate 2 conformance suite |
| Portability & Continuity #1 | New runs route to a replacement `OrchestratorProvider` | offline-only | Gate 2 conformance suite |
| Portability & Continuity #2 | Existing runs drain on their pinned originating provider | offline-only | Gate 2 conformance suite |
| Portability & Continuity #3 | Stalled run recovers at a stage boundary from `RunStateRepository` | requires-live-runner | DR-2 shows live `RunStateRepository` RPO 0; recovery at a stage boundary needs dispatched stages |
| Portability & Continuity #4 | External event after provider replacement processed while stale epoch stays rejected (R37) | requires-live-runner | DR-4 covers the epoch-rejection half; the event half needs live callbacks or webhooks |
| Portability & Continuity #5 | Persistent AI CTO keeps identity, KB memory and objectives across a swap | offline-only | Gate 2 conformance suite |

Per-category counts (ADR-344 §4 header count in parentheses):

- Durability & Recovery (10): 2 `live-verified`, 3 `offline-only`, 5 `requires-live-runner`, 0 `requires-L1a`.
- State-Machine & Transition Integrity (4): 0 `live-verified`, 4 `offline-only`, 0 `requires-live-runner`, 0 `requires-L1a`.
- Security, Isolation Admission & Authorization (16): 0 `live-verified`, 6 `offline-only`, 10 `requires-live-runner`, 0 `requires-L1a`.
- Async Compounding, Forensics & Privacy (2): 0 `live-verified`, 0 `offline-only`, 1 `requires-live-runner`, 1 `requires-L1a`.
- Concurrency, Merge & Production Safety (12): 0 `live-verified`, 1 `offline-only`, 11 `requires-live-runner`, 0 `requires-L1a`.
- Context & Financial Consistency (2): 0 `live-verified`, 2 `offline-only`, 0 `requires-live-runner`, 0 `requires-L1a`.
- Portability & Continuity (5): 0 `live-verified`, 3 `offline-only`, 2 `requires-live-runner`, 0 `requires-L1a`.
- Total (51): 2 `live-verified`, 19 `offline-only`, 29 `requires-live-runner`, 1 `requires-L1a`.

## Gate 3 closeout prerequisites

Each item must be met before ADR-344 moves from `adopting` to `accepted` and before any production customer run is authorized.

1. **Build the dedicated Hetzner runner** — host, its own Cloudflare Tunnel and Access app scoped to `factory-runner-staging.soleur.ai`, `/v1/dispatch`, `/v1/reconcile` and the `/v1/callbacks/stage` caller, conformance against the golden HMAC vectors, and runner workspaces as an `at_rest` posture row. Tracking: `#14326`.
2. **Runner response signing** — Worker-side contract v0 leaves runner responses unsigned (dispatch `410` body; reconcile `found_completed` with `headSha`). The `#14326` runner ADR is to ratify the contract and decide response signing before production authorization (CTO S4). Tracking: `#14326`.
3. **Runner-side tooling** — owned and checked in the cutover runbook, "2.3 Tooling preconditions (`Gate:` predicates)", rows (ii), (iii), (iv), (vi) and (vii). Tracking: `#14326`.
4. **Worker-side tooling and Apply B bundle contents** — owned and checked in the cutover runbook, "2.3 Tooling preconditions (`Gate:` predicates)", rows (i), (v), (viii) and (ix) plus its accepted-callback event; "2.2 Build, location, zone and token preconditions" item 8, and the `/health` `dispatchMode` field ("6. Verification in `hetzner_tunnel` mode" item 1). Tracking: `#14327`.
5. **Cutover, sink retirement and PQC exception expiry** — the agent-run Apply B flip to `hetzner_tunnel` after the drain gate, live verification in that mode, then retirement of the staging dispatch sink and its encryption-posture ledger rows before the sink's PQC exception expires on 2027-03-06. Tracking: `#14327`.
6. **Live re-run of the scenario matrix** — every `requires-live-runner` row above proven live in `hetzner_tunnel` mode on synthetic tenants. Tracking: `#14326` (tooling) and `#14327` (execution).
7. **L1a counsel review** — external counsel on EC-1..EC-5, the `docs/legal/*` lockstep publication and the `dsar-export.ts` call-site hook. Tracking: `#14053`.
8. **DPIA-1 Trigger #1** — the DPIA-1 screening memo's first trigger (before any first arms-length customer workspace executes on `PA-42`, with counsel's EC-3 decision on full-DPIA timing) is outstanding. Tracking: `#14053`.
9. **Production authorization** — a separate production-authorization change removes `RUNNER_PRODUCTION_HOSTS`, places production runner credentials in a production-rooted config, and is the only act that can authorize customer runs. Tracking: `#14038`.

## Cutover summary

The executable sequence lives in the [ADR-344 factory runner tunnel cutover runbook](../operations/runbooks/adr-344-factory-runner-tunnel-cutover.md). It is not executable before `#14326` merges and its `Gate:` preconditions hold. In outline:

- **Topology (PLANNED, `#14326`):** a dedicated Hetzner runner host to be built in the EU set (`hel1` / `fsn1` / `nbg1`) behind its own Cloudflare Tunnel and Access app in the zone-owning account (ADR-331), never an extra ingress rule on the production `soleur-web-platform` tunnel.
- **Apply A** (agent-run, attended, per-command authorization): A1 Access app, policy and service token, checked with paired probes; A2 host, zero-inbound firewall, tunnel, tunnel config and DNS; A3 `cloudflared` start, checked through the Cloudflare API tunnel-connections endpoint.
- **Drain gate, then Apply B:** stop new run admission, wait for zero active runs, then flip the Worker bindings to `hetzner_tunnel` with the dedicated `FACTORY_RUNNER_*` credentials, and admit synthetic `tenant-staging-*` tenants only (the runbook's Tenant admission precondition).
- **Verification in `hetzner_tunnel` mode:** paired Access probes, mode-variant smoke and DR drill, a live `410` probe that proves the runner answered (expected outcome `failed` / `dispatch_runner_erased_unconfirmed`, because only the runner holds that tombstone), a synthetic mid-stage erasure, the PQC probe and the `/health` `dispatchMode` check.
- **Rollback:** R-functional is a drained mode flip back to `staging_sink`, valid only while the sink exists; R-compromise revokes runner-held credentials first and then rotates, as ordered in the runbook; normal teardown revokes runner credentials first and removes the DNS route and tunnel before the Access app.
- **Sink retirement:** a later change under `#14327`, before 2027-03-06.

## Drift honesty note

The "0 drift" claim is pinned to the apply at `847db5f7d979e083c70d20391205b9970ab3c947` on 2026-12-17 (post-apply `terraform plan -detailed-exitcode` exit `0`, per the receipt). It is not a standing property of `main`. After this PR merges, the rebuilt `dist/index.js` differs from what is live, so `terraform plan` on `apps/factory-orchestrator/infra` shows an in-place script update on the `factory_orchestrator` Worker until a separately authorized staging apply. `dist/dispatch-sink.js` is unchanged by this PR, so the staging dispatch sink shows no script diff. Because `FACTORY_DISPATCH_MODE` stays unbound, the bundle that a later apply deploys keeps the `staging_sink` dispatch path and its staging credentials.

## Wording constraints

Recorded from the CLO ruling in `knowledge-base/project/specs/archive/20261217-184107-feat-one-shot-14038-gate3-qual-hetzner-tunnel/decision-challenges.md` ("Report wording constraints (no legal claims)") and the CTO R3 headline ruling:

- The report makes no legal claim. It never states "GDPR compliant", "Art. 17 compliant", "Art. 15 compliant", "erasure verified", "production-ready", "DPIA complete", "PA-42 live" or "legally cleared".
- The drill is described as passing `7/7` on synthetic tenants only (`tenant-staging-dr-*`) on `soleur-dev` EU Postgres and R2 EU, with no personal data processed. It shows that the Art. 17 erasure code paths it exercised behave as designed (the ruling's "Art. 17/15" wording is kept as a quote; the drill made no Art. 15 export call), and it is not a legal determination.
- `#14053` (EC-1..EC-5) and DPIA-1 Trigger #1 are named as outstanding.
- Every repetition of the Gate 3 verdict uses the exact string `NOT PASSED (PARTIAL)`, never the last word alone.
- Statements about the runner, its host or its tunnel stay future or conditional until `#14326` merges.
