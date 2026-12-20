---
title: OpenRouter onboarding for hosted OpenCode
status: specified
issue: 14404
brainstorm: knowledge-base/project/brainstorms/2026-12-18-openrouter-hosted-opencode-brainstorm.md
branch: feat-openrouter-hosted-opencode
pr: 14403
date: 2026-12-18
lane: cross-domain
brand_survival_threshold: single-user incident
requires_clo_signoff: true
requires_cpo_signoff: true
---

# Feature: OpenRouter onboarding for hosted OpenCode

## Problem Statement

OpenCode natively supports OpenRouter, and the hosted OpenCode adapter was designed to be provider-neutral. The hosted Soleur implementation nevertheless has no OpenRouter provider write path, production route, register cell, or qualification evidence. The merged OpenCode framework is also still flag-off and synthetic-only, so adding a provider requires both a small provider-specific increment and completion of shared customer-production prerequisites.

Epic #13980’s intended Segment B commercial model is Soleur-paid managed execution, with customer BYOK as an exception. The operator selected a phased scope on 2026-12-18: shared OpenCode production enablement and customer BYOK first, then Soleur-paid Model 1.

See brainstorm: `knowledge-base/project/brainstorms/2026-12-18-openrouter-hosted-opencode-brainstorm.md`.

**Archival deferral:** archival of this spec directory and its brainstorm is deferred until after `soleur:ship` Phase 6. Pre-plan compound and consolidation must not move these live artifacts; `plan` and subsequent phases read them at these paths.

## User-Brand Impact

- **Artifact:** hosted OpenCode sandbox execution and the Connected Services / managed-onboarding surfaces in `app.soleur.ai`.
- **Vector:** credential exposure, silent routing to an unapproved model or region, unexpected spend, or a silent failure that misrepresents the run a customer received.
- **Threshold:** `single-user incident`.

## Goals

- Deliver a flag-off synthetic OpenRouter prototype without real customer keys or data.
- Reuse the existing encrypted key custody, tenant-scoped lease, OpenCode launcher, credential deny census, egress resolver, settings enumeration, and route-decision audit framework.
- Complete the shared OpenCode customer-production prerequisites before any real credential or customer-data enablement.
- Add one explicitly selected fixed-model customer-BYOK OpenRouter route after written custody and customer-authorization requirements are satisfied.
- Produce a separate D9 Phase 4 architecture and fresh D10 estimate for Soleur-paid Model 1 with per-tenant Soleur-owned keys, founder caps, managed onboarding, recovery/custody qualification design, and legal/vendor onboarding. Current authorization is architecture-only; no Model 1 implementation file list or numeric D10 estimate is approved.
- Use value-focused UI without a provider marketplace or silent/dynamic model substitution. Required factual model, custody, region, cap, availability, and model-change notices remain visible; the detailed BYOK versus Model 1 visibility and authorization matrix is pending operator/CPO ratification (T40).

## Non-Goals

- Pooled consumer or OpenCode subscription credentials.
- A public provider picker, full multi-provider routing engine, or automatic model failover.
- Real customer keys or customer data during synthetic qualification.
- Parallel key-custody, routing, gauntlet, or telemetry subsystems. CTO T26/T37’s sole inference broker, T38’s separate cap ledger, T39’s canonical binding envelope, and T34’s local outbox/independent dead-man path are explicit ruled mechanisms, not permission for additional parallel stacks.
- Both `/api/services` and `/api/keys` write paths for OpenRouter; select one reuse path.
- Uploading customer upstream-provider keys into a Soleur-controlled OpenRouter organization without a separate legal and architecture review.
- Production enablement while register, credential, sandbox, residency, cap, dispatch, observability, or legal gates remain unresolved.
- An OpenCode binary bump without repeating the affected qualification evidence.

## Functional Requirements

### FR1: Fixed-model selection

Operator approved `mistralai/mistral-5-flash` as the Phase 1 candidate on 2026-12-18, subject to compatibility, tool/reasoning, legal, and cost verification. CTO’s complete v2.5.1 snapshot check found zero candidate occurrences and requires a constrained, server-owned, atomic, versioned model-config writer; no binary bump is approved now. Prove schema-constrained config and the canonical `agent_engine_runs.binding jsonb` envelope with `bindingSchemaVersion`, `approvalBundleVersion`, `bundleDigest`, route/provider/model/config/evidence/binary/package identity, `dataClass`, region, and stable tenancy fields; per-attempt grant metadata separately carries `keyVersion`, `leaseId`, and `grantVersion`. `adapter_version` remains implementation compatibility only. Prove strict non-coercing parsing, actual inference and response `model`, upstream endpoint, one-attempt/no-fallback behavior, tool calling, structured outputs, reasoning, streaming, and versioned usage/cost fields before selection is final. The dated canonical slug returned 404; catalog metadata is not inference evidence. If the writer cannot express required controls or measured inference fails, trigger re-estimation for a binary bump and full requalification.

### FR2: One provider write path

Add OpenRouter to the existing provider union/configuration, database provider check, and token-validation path only through the generic Connected Services `/api/services` flow. Migration 207 also adds `customer_authorization_grants` and append-only `customer_authorization_events`, with `server/customer-authorization.ts` issuing, asserting, and withdrawing server-derived grants. Require credential-validation scope before `validateToken` and recheck before `encryptKey` and the storage RPC; direct API callers cannot substitute a checkbox or client-selected terms version. Add and test a server-side write gate before provider registration; client-side hiding is not a boundary. Keep `/api/keys` unchanged. Owner-authorized delete, revoke, cancel, reconcile, and erase remain available with flags off and no inference grant or decryption.

### FR3: Customer-BYOK lease and route

Add an OpenRouter BYOK route with the selected model, `OPENROUTER_API_KEY` for synthetic fixtures, billing mode `byok`, measured exact upstream hosts, and a register cell. Production uses CTO T26/T37’s sole server-side inference proxy with `createOpencodeInferenceBroker(deps)`, `reserveOpencodeRequest`, `executeOpencodeRequest`, and `settleOpencodeRequest`, not direct env-shaped delivery. `proxyBaseUrl` names only the local broker facility and `egressHosts` is split into local facilities versus persisted exact upstream hosts. Prove the complete T28 tenancy tuple, correct tenant-row selection, missing/invalid-key behavior, transactional versioned rotation/revocation, logout, atomic per-request cap reservation/settlement, and no fallback to a Soleur key or alternate credential path.

### FR4: Shared OpenCode production enablement

Complete the shared real-sandbox boundary or CTO-recorded measured equivalent, explicit model-config writer and canonical binding provenance, sole production broker and separate per-request cap ledger, authoritative cap/residency/data-class writers and loaders, transactional versioned credential lifecycle, live conversation/routine lifecycle callers, registry/flag enablement, mandatory production observability with local outbox and independent dead-man detection, additive migrations, and versioned usage/cost persistence before customer production use.

### FR5: Provider qualification

Run the existing synthetic decoy, lease, launcher, deny-census, egress, and route tests with OpenRouter values. Satisfy CLO L1–L3 before any real or test credential. Then record provider-specific real-sandbox evidence proving the key reaches OpenRouter only through the approved broker and not Bash tools, `/proc`, tenant-readable files, argv, logs, transcripts, session DB, or crash artifacts. Env shape remains synthetic-only; production approval applies only to the proven broker shape.

### FR6: Hosted-BYOK legal and disclosure path

CLO ruled on 2026-12-19 that customer-direct billing does not remove Jikigai from processing. Obtain written role allocation and exact lifecycle permission for customer, Jikigai, OpenRouter, Mistral, and any Customer Controllers, plus explicit customer authorization and current account-specific DPA/EU/transfer instruments. Cover validation before encryption, encrypted storage, broker-only decryption, short-lived lease/approved delivery behavior (including the existing five-minute lease evidence), rotation/revocation/deletion/backups/offboarding, logout with issued leases and in-flight work, provider propagation, transient memory residue, content transmission, and international transfers. Verify upstream routing/fallback, retention/ZDR declarations, deletion, incident handling, and residency behavior. Reclassify and expand review if Soleur instead uploads credentials into its own OpenRouter organization.

### FR7: Settings, audit, and error behavior

Expose the generic eligibility row and blockers through the existing settings projection. Verify OpenRouter provider/model/billing/data-class/config/evidence fields in mandatory route-decision events and preserve versioned reported/estimated/unavailable token, cost, error, retry, and in-flight fields through the existing NDJSON translator, dispatch/event-sink, persistence, WS zod/client path, and status projections; no parallel mapper is introduced. Persist mandatory events synchronously to a local append-only outbox and use the existing Better Stack/Sentry surfaces with WARN/ERROR admission, pseudonymization, and `ops@jikigai.com` alerts. Outbox/sink failure stops new requests before reservation/decryption, and W41 independently detects total/partitioned non-receipt; same-chain alerts are insufficient. Cover invalid-key, rotation, refusal, and cap-alert behavior without building a parallel observability pipeline.

### FR8: Phase 4 managed Model 1

Produce only the D9 Phase 4 architecture and fresh D10 estimate for CTO T7’s conditional Connect customer organizations with parent billing and per-customer management keys behind protected provisioning/inference brokers, independent revocation/rotation, founder-cap enforcement, credential delivery, managed onboarding, and usage attribution. D9 specifies a protected provisioning control plane for initial management-key automation without keys in Terraform state, one-time-key replay/recovery and failure-injection qualification design, and purpose-separated management/inference metadata so the current provider upsert cannot overwrite or lease one key type as the other. Actual vendor-supported recovery proof is a separately authorized D10 gate. Ordinary workspaces, direct Terraform initial-key handling, and alternate key stores are not fallbacks. Resolve reseller/terms, Connect entitlement, current DPA, subprocessor, upstream-provider, residency, cap-overage, and Gate A requirements before D10 implementation or managed customer processing; no D10 file list or numeric estimate is authorized here.

### FR9: UI flows and wireframes

Cover only the affected Connected Services connection/rotation/revocation/status/error states and Phase 4 managed-onboarding/spend-cap explanation. Reuse existing patterns; do not invent a provider marketplace. Preserve the original `.pen` baseline and use the committed revised delta and screenshots; operator/CPO review and independent browser verification are required before implementation, with no real credentials or customer data.

### Wireframe traceability

Original baseline, preserved byte-identical: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen` and `knowledge-base/product/design/hosted-opencode/screenshots/`.

Committed delta: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen` at `5f3d3cf0b92c5095f52a24e98215f984be417f95` and `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/`. Assumptions, R1–R6 registry, interaction specifications, authoring recovery, and verification are in `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md`.

| FR | Wireframe evidence |
|---|---|
| FR1 — fixed model | Screens 01, 02, 05, and 09 show Preview-candidate holding, route/binding mismatch, and no substitute model/endpoint |
| FR2 — one write path | Screens 02–04 and 06–08 cover authorization, connection, rotation, validation failure, removal, and failed lifecycle operations through the generic provider card |
| FR3 — BYOK lease and route | Screens 02–04 and 06–08 cover custody, fixed-route holding, rejected keys, and independent local/provider lifecycle states |
| FR4 — shared enablement | Screens 01 and 09 distinguish flag-off/legal holds from managed unavailability; no production enablement is implied |
| FR5 — provider qualification | Screens 01, 02, 04, and 05 prohibit real-key invitation before gates and show rejected-key/mismatch/no-fallback behavior |
| FR6 — BYOK legal and disclosures | Screens 02 and 06–09 cover customer authorization, region limitations, revocation, and managed-custody distinctions |
| FR7 — settings, audit, and errors | Screens 01 and 03–08 cover eligibility, status, rotation/deletion failures, and preservation of verified state; screens 10–11 cover atomic budget and cap refusal |
| FR8 — managed Model 1 | Screens 09–11 are Phase 4 managed-unavailable, atomic budget reservation, and cap-reached flows; extension remains subject to the authorized writer, not a cosmetic button |
| FR9 — UI flows | All 11 delta screens, the delta `.pen`, 11 PNGs, the R1–R6 registry, and per-screen interaction specifications; static images do not certify browser accessibility |

## Technical Requirements

### TR1: Reuse boundaries

Use `PROVIDER_CONFIG` and the existing Connected Services path with a server-side write gate and T36 customer authorization grant, `createOpencodeByokProviderForUser(userId, providerId)` for custody evidence only, the route-driven launcher, derived sandbox deny census, exact-host egress evidence, settings projection, and existing route-decision events. CTO T26/T37 selects a net-new sole inference proxy because credential release cannot enforce per-attempt reservation, exact identity, or direct-egress denial; CTO T38 selects a separate cap ledger because existing primitives lack atomic estimated reservation. CTO T39 selects one canonical JSONB binding envelope rather than parallel provenance columns. These extend existing custody/lease/egress/audit interfaces rather than creating parallel subsystems. Any other new subsystem requires explicit plan-time justification and reuse comparison.

### TR2: Fail-closed enablement

Keep the engine flag, register cell, customer-data class, env-shape approved set, and reviewed egress evidence default-deny until their individual gates pass. `dataClass` is required on every production path; missing, null, malformed, old-shape, or caller-substituted values refuse inference and never default to synthetic. A route row or flag flip alone is not production authorization. Owner-authorized delete, revoke, cancel, reconcile, and erase remain available with flags off and no inference grant or decryption.

### TR3: Residency and upstream routing

Pin approved models/providers and disable unreviewed fallback/Auto Router where required. Keep `euEligible=false` until the complete data map, transfer assessment, upstream evidence, and guardrails are accepted; the EU endpoint alone does not regionalize every account, billing, security, or operational record.

### TR4: Spend and cap semantics

CTO T29/T31/T38 requires a default-zero explicit per-tenant BYOK budget with atomic estimated-cost reservation before every new model request through the sole inference proxy and separate cap ledger, T29’s exposure-preserving `RESERVED`/`DISPATCHED`/`SETTLED`/`RECONCILIATION_REQUIRED`/`CANCELLED`/`EXPIRED_UNSENT` state machine, and authoritative versioned budget/region/data-class writers. The customer promise is “stop new requests,” not “maximum final spend”: dispatched work may finish, usage may arrive late, and provider revocation can propagate for up to 300 seconds. Pre-request unknown estimate denies before decryption; post-dispatch unknown actual retains exposure, blocks new requests, alerts independently, and awaits reconciliation rather than zero-settling. Identical duplicate IDs return the original outcome; identical ID with different payload conflicts. The operator approved customer-direct payment of all usage including in-flight/late overage; CFO review is pending. For Model 1, verify Connect/budget in-flight behavior before enablement.

### TR5: Legal and compliance artifacts

Maintain separate Model 1 and Model 2 register cells and evidence. Update the applicable DPA/disclosure/processing-record/subprocessor/finance artifacts in lockstep, with CLO classification of any legal-version bump. Draft legal analysis is not a substitute for professional review or written vendor confirmation.

### TR6: Observability

Use the existing route-decision and settings surfaces. Persist every mandatory event synchronously to a local append-only outbox before reservation/decryption and check telemetry health before each new request. Wire the production sink and independent dead-man path as shared OpenCode work (W17/W41), and add OpenRouter-specific fixtures and alert checks without creating a parallel telemetry stack. The five-minute heartbeat is `design-target` until independent total/partitioned outage tests pass. Browser-rendered UI changes must include field Core Web Vitals observability using the generalized existing `cwv-field-rum-9178.sh` probe and existing sampler/scrub tests, as required by `plugins/soleur/skills/plan/references/webapp-cwv-observability.md`.

### TR7: Verification and rollout

Run affected route-config, credential-provider, credential-gauntlet, launcher/adapter, sandbox-census, egress, settings, dispatch, and observability suites using the existing gauntlet and translator paths. Record synthetic evidence separately from real-sandbox evidence. Migrations 207–209 follow CTO T33 additive expand/contract ordering with old-shape inference refusal, application rollback before destructive contraction, and no destructive down migration during active exposure or while credential rows/provider CHECK narrowing would trap lifecycle deletion. Strict proof starts report-only and must pass on at least one real deploy before a separate later blocking promotion under CTO T35. Quality gates include cross-consumer union censuses, runtime schema narrowing, `next typegen`, `tsc --noEmit`, `next build` route-export validation, and project lint/format checks. Rollout remains configuration-gated after CI, review, legal, and production verification pass.

## Planning Estimates

- **CTO T25 withdrew the 10–18-day envelope and every component range as confirmed estimates.** Phases 1, 2, and 3 are each **UNESTIMATED**. The earlier 8–15-day and 2–3/5–10/3–5 figures are withdrawn history only; no revised numeric range is approved.
- **Required estimation method:** assign every capability and acceptance criterion one owner and one unique work package; classify existing unchanged, reuse with adaptation, net-new, or external dependency; estimate adaptation, integration, threat modeling, migrations, positive/negative tests, telemetry, operational evidence, and documentation; count shared suites once and later phases only their deltas; sum unique packages for engineering person-days and derive elapsed schedule from the critical path. Recalibrate from Phase 1 actuals and after any binary, model, package, host, or recovery-scope change. Never convert file count directly to days.
- **Draft WBS v2.1 evidence:** `wbs-estimate.md` computes **99–190 engineering person-days**. Separate rows remain distinct: D1 design 3–5, D2 review 3–5, D3 QA/accessibility/browser 4–7, D4 internal legal/compliance 5–9, D5 rollout evidence 5–10 (D1–D5 subtotal 20–36), and D9 Phase 4 architecture 5–10 person-days. Their **25–46 arithmetic checksum** is not a unified schedule or approved estimate; D6 external waiting, D7 full #9773, D8 requalification, and D10 Model 1 implementation remain UNESTIMATED. CTO/CFO review is pending and no figure changes the UNESTIMATED status.
- **Separate estimates:** design-delta completion, plan/domain/architecture review, QA/accessibility/browser verification, internal legal/compliance, external legal/vendor waiting, full #9773, triggered requalification, and production rollout evidence. External waiting is elapsed time, not engineering effort. Earlier 3–6/6–12 internal-compliance figures are unconfirmed hypotheses. External-counsel spending remains **US$0 for now** by operator decision.
- CTO selected no binary bump now. Any later bump, requalification, review, rollout, and existing-run migration requires a fresh estimate; the earlier 1–3-day mechanics figure is withdrawn history.
- Phase 4 Model 1 engineering, including initial Connect management-key automation and one-time-key recovery, requires a fresh architecture and estimate.

## Domain Review (2026-12-19; updated 2026-12-20)

- **CTO:** T1–T8/T25/T26–T39 are ruled. Requirements include hosted-OpenCode-only credential use, explicit config writer/canonical binding provenance, sole production broker and separate atomic cap ledger, authoritative tenancy/budget/residency/usage writers, safe versioned lifecycle, additive migrations, measured sandbox evidence, local-outbox and independent outage telemetry, dark-launched strict proof, conditional Connect architecture, and measured task-basket approval. Production flags and credential paths remain off; revised plan/WBS review is pending.
- **CPO:** conditional GO only for flag-off synthetic work after plan gates; shared enablement is HOLD and customer BYOK/Model 1 are not approved. Model 1 remains the Segment B default; BYOK has operator-approved conditional charter terms but still needs CPO sign-off. T40 visibility/authorization-matrix ratification and delta approval are pending.
- **CLO:** L1–L4 are ruled **BLOCKED**. Hosted BYOK still involves Jikigai processing despite customer-direct billing. Written role/lifecycle permission, explicit customer authorization, current executed instruments, candidate license/ZDR/commercial evidence, and Model 1 reseller permission are required. See `decision-challenges.md` §CLO Rulings.
- **COO/IaC:** use coherent image bake plus gated `web_host_replace`, not hot delivery, manual SSH, or dashboard steps. CTO T23/T35 holds apply until strict post-apply identity/readiness/file/probe checks are wired and mutation-tested, then pass report-only on at least one real deploy before a separate later blocking promotion; best-effort boot trails and skipped exit 0 are insufficient. D9 specifies Phase 4 one-time-key recovery and purpose-separated custody; actual recovery proof remains a separately authorized D10 gate.
- **CFO:** CTO T25 withdrew the 10–18-day envelope and every component range; all phases remain UNESTIMATED. Draft WBS v2.1 computes 99–190 engineering person-days with separately itemized D1–D10 treatments and a 25–46 arithmetic checksum, but CTO/CFO review is pending and no figure is approved. Review/QA/design/compliance/rollout/external waiting/requalification remain separate.
- **SpecFlow/UX:** the revised delta is committed at `5f3d3cf0b92c5095f52a24e98215f984be417f95` with revised frames 02–11, the R1–R6 registry, interaction specifications, honest Jikigai-custody and stop-new-request copy, and value-focused notices. Operator/CPO delta review, T40 ratification, and independent implementation/browser accessibility/flow verification remain required; static PNGs do not certify WCAG.

## Visual Design

Operator approved the original 11-screen Solar Forge / dark-gold cost-time-risk-card direction on 2026-12-18 as `design-target-flag-off` only.

- Original `.pen` source, preserved unchanged: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen`
- Original screenshots: `knowledge-base/product/design/hosted-opencode/screenshots/` (11 PNGs)
- Assumptions and verification: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md`
- Original verification: 108,118-byte source, 11 top-level frames, SHA-256 `2b31fed957dae6922b240ccf7b9b4578a75c3d1416313c838dceed75459f6c43`; no measured clipping; all PNGs verified at 4320 px width.
- Committed delta: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen` at commit `5f3d3cf0b92c5095f52a24e98215f984be417f95`, SHA-256 `824033d4fa434c3b8946acec0209dfadfd000e0929a6a10747880786a5cd5b2a`, 123,640 bytes, 11 top-level frames. Screenshots: `knowledge-base/product/design/hosted-opencode/delta-2026-12-18-screenshots/` (11 PNGs, all 4320px wide, 5,545,320 bytes total). Verification: no measured clipping or parent-bound violations; 138/138 text nodes audited at minimum 6.24:1 contrast. The R1–R6 registry and per-screen interaction specifications are in `openrouter-connection-and-managed-onboarding.md`. Static PNGs do not certify WCAG or browser keyboard/screen-reader behavior; operator/CPO delta review and independent implementation/browser verification remain pending.

## Open Questions

- Can the candidate satisfy CLO L1’s written license, commercial, attribution, endpoint/ZDR, and actual-response requirements? Missing evidence requires rejection and new explicit operator candidate approval.
- What current account-specific contracts and customer authorizations satisfy CLO L2/L3, and how is the 2027-01-03/2027-01-10 transition re-review automated?
- Will CPO approve the exception charter/shared enablement, T40 visibility/authorization matrix, and committed delta, and will CTO/CFO review draft WBS v2.1 and customer financial terms? Operator conditional terms do not clear these holds.
- What standard-versus-custom OpenRouter terms are required under the operator’s US$0-for-now external-counsel budget, and when must that budget be revisited?
- Will independent implementation/browser verification confirm the committed delta’s R1–R6 flows, keyboard/focus/error behavior, and WCAG 2.2 AA accessibility? Static measurements do not certify browser behavior.
- What Phase 1 actuals and production-gate evidence require recalibration of draft WBS v2.1 before any later phase is authorized?

## Acceptance Criteria

### Functional Requirements

- [ ] **F01:** Fixed model and binary compatibility are recorded through the explicit versioned config writer and route/model/config/evidence/binary/package binding provenance; CLO L1 evidence is complete or the candidate is rejected and explicitly re-approved by the operator.
- [ ] **F02:** One server-gated `/api/services` provider connect/rotation path is tested against direct forged writes; `/api/keys` is unchanged, CTO T1’s legacy exclusion preserves an independent explicit deny census, and owner-authorized delete/revoke/cancel/reconcile/erase remains available with flags off while non-owner deletion denies.
- [ ] **F03:** Synthetic prototype evidence is committed without real keys or customer data, and default-deny posture is unchanged.
- [ ] **F04:** Binding-provenance migration 209 and existing-run mismatch/refusal tests pass while authorized cancellation/erasure remains available.
- [ ] **F05:** Production broker and cap-ledger migration 208 prove default-zero explicit tenant budgets, atomic cross-instance per-model-request reservation, T29 idempotent settlement/reconciliation, in-flight exposure, pre-request unknown-estimate denial, and post-dispatch unknown-actual exposure retention without zero-settlement.
- [ ] **F06:** The second-order sandbox boundary passes CTO T4’s complete measured matrix or full #9773; stale or failed evidence disables the route.
- [ ] **F07:** Reviewed live conversation/routine lifecycle channels and mandatory Better Stack WARN/ERROR + Sentry telemetry are proven, including pseudonymization, in-surface discrimination, `ops@jikigai.com` known-bad acknowledgement, synchronous local-outbox failure denial, and W41 independent total/partitioned outage detection; the five-minute heartbeat remains `design-target` until then.
- [ ] **F08:** The existing OpenCode translator, dispatch/event-sink, persistence, and WS client/status projections preserve versioned reported/estimated/unavailable usage, cost, retries, and in-flight state; unavailable values never become zero and no parallel mapper is introduced.
- [ ] **F09:** Shared web-2 evidence uses coherent image bake plus gated replacement, a strict post-apply proof loop, replacement-bound host identity/readiness, installed-file SHA/mode/owner proof, `fresh_boot_ready`, strict firewall probes, and Actions/Sentry reads; best-effort trails and skipped exit 0 are rejected, hot-delivery files are not extended, the Phase 2 host count remains 123, and strict proof passes report-only on at least one real deploy before a separate later blocking promotion.
- [ ] **F10:** CLO L1–L3 authorization precedes any real or test credential; provider broker real-sandbox, exact-host, model-basket, and customer-data evidence then passes, with only measured 123+N hosts added in Phase 3.
- [ ] **F11:** BYOK exception charter and disclosure requirements are approved; cap wording is “stop new requests,” with atomic reservation, in-flight exposure, late usage, and customer-paid overage behavior disclosed.
- [ ] **F12:** D9 produces a separately reviewed Connect/control-plane architecture and fresh D10 estimate; actual one-time-key recovery proof, purpose-separated encrypted management/inference custody, no keys in Terraform state, and all Model 1 legal/technical/commercial gates are complete before D10 implementation or managed processing.
- [x] **F13:** Original 11-frame `.pen` baseline and screenshots are committed and preserved.
- [ ] **F14:** Revised delta `.pen` and 11 screenshots are committed at `5f3d3cf0b92c5095f52a24e98215f984be417f95` with the R1–R6 registry; operator/CPO delta review, T40 matrix ratification, and independent browser accessibility/flow verification are complete before implementation.
- [ ] **F15:** ADR, C4, NFR, legal, finance, and pricing artifacts are updated in lockstep and C4 syntax/render/count-parity checks are green.
- [ ] **F16:** Every accepted residual has an owner and closure evidence: lifecycle cancellation/erasure, explicit data class, tenant-root erase authorization, production ForTest wiring, root-config census envelope, symmetric routine evidence, and frozen verdict route.
- [ ] **F17:** Draft WBS v2.1’s unique packages and owner-per-work-package bottom-up estimate are committed and CTO/CFO review is complete; every phase remains UNESTIMATED unless that review explicitly accepts a figure, and Phase 1 actuals trigger recalibration.
- [ ] **F18:** Server-issued customer authorization grants are verified before validation, encryption, storage, leasing, reservation, inference, retries, and content transmission, including direct RPCs; withdrawal immediately blocks new processing and invalidates local leases while dispatched exposure reconciles and audit receipts remain intact.

### Non-Functional Requirements

- [ ] **N01:** Performance: CTO T8’s representative synthetic basket records quality, TTFT, p50/p75/p95 latency, streaming stalls/throughput, retries/`attempts>1`, and cost per successful approved outcome before a versioned regression budget is approved.
- [ ] **N02:** Capacity: measure actual peak concurrent reservations, database WAL, and disk I/O before enablement; the illustrative 40,000 writes/day example is not treated as observed traffic.
- [ ] **N03:** Security: prove two-tenant isolation, exact-host egress, fail-closed behavior on missing/stale evidence, and absence of credentials from Bash/tools, `/proc`, tenant files, argv, logs, transcripts, session DB, and crash artifacts.
- [ ] **N04:** Accessibility: changed UI meets WCAG 2.2 AA for labels, keyboard operation, visible focus, confirmation dialogs, errors, and reduced motion; all six refusal variants preserve a usable exit.
- [ ] **N05:** Resilience: replacement/rollback evidence states actual downtime and blast radius, preserves required volumes, reconciles load-balancer origin/host key, leaves a failed replacement drained, and includes a scratch-worktree revert rehearsal with required pin/parity/boot gates. Strict proof first passes report-only on at least one real deploy before a separate later blocking promotion; same-deploy validation and unexecuted rollback recipes are not claimed as proven.
- [ ] **N06:** NFR register assessment is completed for every affected container/link and every evidence gap has an owner and verification task.

### Quality Gates

- [ ] **Q01:** Affected suites selected from the diff pass using the verified package runner (`cd apps/web-platform && npm run test:ci -- <affected-paths>`), `next typegen`, `cd apps/web-platform && ./node_modules/.bin/tsc --noEmit`, `next build` route-file export validation, and project lint/format checks pass, followed by CI’s required `test` check on the pushed head. Shared-type widening includes cross-consumer censuses for `never` rails, `.kind ===`, and `?.kind ===`, plus runtime schema narrowing at HTTP/DB/WS boundaries; unknown JSON/DB/WS values are never repaired by casts or string coercion. Any concurrent-suite avoidance is an execution choice, not an acceptance condition.
- [ ] **Q02:** Documentation links, prescribed paths, and every CLI invocation are verified against local help, source, or official references before user-facing publication.
- [ ] **Q03:** Required CPO, CTO production-envelope, CLO, CFO, and review-time `soleur:engineering:review:user-impact-reviewer` evaluations are complete; operator conditional terms alone do not clear them.
- [ ] **Q04:** Rollback, known-good canary, known-bad alert injection, and post-deploy field Core Web Vitals evidence are proven before enablement expands.
- [ ] **Q05A:** Dedicated DPA-transition tracker #14416, probe, mutation suite, directive, and dry-run sweeper evidence are enrolled; legal closure remains a human judgement.
- [ ] **Q05B:** Dedicated CWV tracker #14417, probe, mutation suite, directive, and dry-run sweeper evidence are enrolled with positive post-deploy liveness.
- [ ] **Q06:** Actual effort is measured against the unique WBS and all corrected figures are swept through plan, spec, tasks, session state, issue, and PR text.
- [ ] **Q07:** Connect, rotation, and removal persist the expected credential version and authoritative UI read-back; failed, partial, or unknown operations never report success, and bounded rollback remains available until its recorded deadline.
- [ ] **Q08:** Every R1–R6 refusal causes no credential release, inference, or alternate route; the exact structured reason is announced and a keyboard-operable exit reaches a named destination with recovery/support.
- [ ] **Q09:** Cancellation and erasure actually complete without an inference grant, including caller/workspace authorization, lease/in-flight settlement, retention/legal-hold behavior, and failure/retry evidence.
- [ ] **Q10:** Budget approval or written extension atomically changes the ledger and updates settled spend, in-flight estimated exposure, unknown cost, reset time, and possible excluded fees; late settlement remains idempotent and customer-paid overage is not hidden.
- [ ] **Q11:** A real authorized canary demonstrates the complete customer journey and independent verdict evidence, not only synthetic fixtures or route liveness.
