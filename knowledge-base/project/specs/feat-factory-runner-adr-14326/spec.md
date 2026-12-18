---
title: Factory runner ADR (execution engine and runner contract)
issue: 14326
epic: 14038
branch: feat-factory-runner-adr-14326
pr: 14360
lane: cross-domain
brand_survival_threshold: single-user incident
brainstorm: knowledge-base/project/brainstorms/2026-12-18-factory-runner-execution-engine-brainstorm.md
---

# Spec: factory runner ADR

## Problem Statement

ADR-344 Gate 3 is NOT PASSED (PARTIAL) because the dedicated Hetzner factory runner does not exist. ADR-344 §2.3.1 holds only a Worker-side runner contract, v0 (proposed). Its open items need a runner ADR to settle: the execution engine, response signing, replay across restarts, purge design, reply binding, `opKey` dedupe, and log shipping. #14327 (cutover) is blocked until the runner exists.

## Goals

- G1. A new ADR that records D1-D16 from the brainstorm as the runner's design, with every rejected alternative and its reason.
- G2. Amend ADR-344 §2.3.1 to point at the new ADR for each open runner item. Keep the contract labelled "v0 (proposed)" until the build merges.
- G3. Record the sequencing decision: design now, build later, and renew the sink PQC exception once before 2027-03-06.

## Non-Goals

- Any runner code, Terraform, Worker code change, Doppler write or apply. All of these belong to the build PR under #14326.
- Edits to `docs/legal/*`, the Article 30 register, compliance-posture rows or the encryption-posture ledger. These belong to the build PR and are worded conditionally.
- The opencode/bwrap engine, model and repository credentials, keyward key release, production hostname, and high availability.

## Functional Requirements

- FR1. The ADR states the execution engine (thin `apps/factory-runner/` service, `StageEngine` interface, v1 `synthetic` engine only), the rejected options with file evidence, and the extraction path for the later real engine.
- FR2. The ADR states the full runner wire contract:
  - `/v1/dispatch`: 202, 409 `stale_execution_epoch` or `duplicate_in_flight`, 410 `tenant_erased`, 429 `runner_busy`, 503 `nonce_store_fresh` or `state_store_unavailable`, 400 `stage_timeout_exceeds_runner_cap`.
  - `/v1/reconcile`: `found_running`, `not_found` or `found_completed`, echoing `opKey`, `runId`, `executionEpoch` and `stageAttempt`, plus `workspace: present|absent`. 410 `tenant_erased` only when an `erased_tenants` row exists, mapped to cancel by the Worker only when its own tombstone confirms.
  - The signed `POST /v1/purge`, carrying only `tenantIdHash`.
  - Signed `runner-to-worker` callbacks.
  - Signed `runner-to-worker-response` bodies.
- FR3. The ADR states the runner's duties on callback 409, 404 and 410: abort the stage, delete that `opKey`'s workspace, and never retry.
- FR4. The ADR states replay protection across restarts and host rebuilds (D6) and the state model (D7).
- FR5. The ADR states storage (D8), tenant-ID hashing (D9), purge semantics including "runner-acknowledged, never verified" (D10), and the 23 h cap with the 23 h 30 min workspace bound (D11).
  Corrections to D2, D11 and TR4: see the plan's Research Reconciliation and ADR-352.
- FR6. The ADR states the log field allowlist and exclusions, the journald settings, and the Vector allowlist and drift-fixture duty (D12).
- FR7. The ADR lists the runner's credential inventory and the first-revoke order for the compromise runbook:
  - the cloudflared tunnel token;
  - the config-scoped Doppler token;
  - the dispatch HMAC secret;
  - the callback HMAC secret;
  - the LUKS volume key;
  - the Better Stack source token;
  - a GHCR pull token, if the image is private.
- FR8. The ADR has a "PLANNED, not built" section listing every item the build PR delivers (D16) and the production-authorization gates: real engine, response-signing enforcement in production, keyward release, and L1a EC-1..EC-5 extended to the runner.
- FR9. The ADR records the legal posture: same Hetzner account, EU-only location set, no foreign project members, and no new sub-processor.
- FR10. Add the EC-4 runner limb (runner workspace cap and erased-tenant record) to the L1a counsel brief if it has not yet been sent to counsel. Otherwise post it as a supplementary item on #14053.

## Technical Requirements

- TR1. Resolve the cloudflared or Terraform provider option for origin-side Access JWT validation against current provider docs, and cite the source in the ADR. If no such option exists, the ADR says so and names the alternative.
- TR2. Every file path and line cited in the ADR resolves on the PR's base commit.
- TR3. Run `soleur:gdpr-gate` on the ADR at plan Phase 2.7 (regulated-data surface: erasure endpoint, cloned content, log export).
- TR4. ADR status `proposed`, numbered after the highest existing ADR. The ADR file is the registration (no committed index, ADR-235); cross-reference it from ADR-344 `related_adrs`. C4 changes are limited to the two edge descriptions D1/D2 falsify.
