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
- Produce a separate, estimated Phase 4 design for Soleur-paid Model 1 with per-tenant Soleur-owned keys, founder caps, managed onboarding, and legal/vendor onboarding.
- Keep OpenRouter and the selected model invisible infrastructure; do not introduce a provider marketplace or silent model substitution.

## Non-Goals

- Pooled consumer or OpenCode subscription credentials.
- A public provider picker, full multi-provider routing engine, or automatic model failover.
- Real customer keys or customer data during synthetic qualification.
- A new key-custody, network-control, gauntlet, or observability subsystem.
- Both `/api/services` and `/api/keys` write paths for OpenRouter; select one reuse path.
- Uploading customer upstream-provider keys into a Soleur-controlled OpenRouter organization without a separate legal and architecture review.
- Production enablement while register, credential, sandbox, residency, cap, dispatch, observability, or legal gates remain unresolved.
- An OpenCode binary bump without repeating the affected qualification evidence.

## Functional Requirements

### FR1: Fixed-model selection

Operator approved `mistralai/mistral-5-flash` as the Phase 1 candidate on 2026-12-18, subject to compatibility, tool/reasoning, legal, and cost verification. CTO’s complete v2.5.1 snapshot check found zero candidate occurrences and ruled on 2026-12-19 that a constrained, server-owned, atomic, versioned model-config writer is required; no binary bump is approved now. Prove schema-constrained config, route/model/config/evidence/binary/package binding provenance, actual inference and response `model`, upstream endpoint, one-attempt/no-fallback behavior, tool calling, structured outputs, reasoning, streaming, and usage/cost fields before selection is final. The dated canonical slug returned 404; catalog metadata is not inference evidence. If the writer cannot express required controls or measured inference fails, trigger re-estimation for a binary bump and full requalification.

### FR2: One provider write path

Add OpenRouter to the existing provider union/configuration, database provider check, and token-validation path only through the generic Connected Services `/api/services` flow. Add and test a server-side write gate before provider registration; client-side hiding is not a boundary. Keep `/api/keys` unchanged.

### FR3: Customer-BYOK lease and route

Add an OpenRouter BYOK route with the selected model, `OPENROUTER_API_KEY` for synthetic fixtures, billing mode `byok`, measured exact egress hosts, and a register cell. Production uses CTO T3’s credential/inference broker or proxy, not direct env-shaped delivery. Prove correct tenant-row selection, missing/invalid-key behavior, rotation/revocation, logout, atomic per-request cap reservation/settlement, and no fallback to a Soleur key or alternate credential path.

### FR4: Shared OpenCode production enablement

Complete the shared real-sandbox boundary or CTO-recorded measured equivalent, explicit model-config writer and binding provenance, production broker and per-request cap ledger, authoritative cap/residency loaders, live conversation/routine lifecycle callers, registry/flag enablement, mandatory production observability, and usage/cost persistence before customer production use.

### FR5: Provider qualification

Run the existing synthetic decoy, lease, launcher, deny-census, egress, and route tests with OpenRouter values. Satisfy CLO L1–L3 before any real or test credential. Then record provider-specific real-sandbox evidence proving the key reaches OpenRouter only through the approved broker and not Bash tools, `/proc`, tenant-readable files, argv, logs, transcripts, session DB, or crash artifacts. Env shape remains synthetic-only; production approval applies only to the proven broker shape.

### FR6: Hosted-BYOK legal and disclosure path

CLO ruled on 2026-12-19 that customer-direct billing does not remove Jikigai from processing. Obtain written role allocation and exact lifecycle permission for customer, Jikigai, OpenRouter, Mistral, and any Customer Controllers, plus explicit customer authorization and current account-specific DPA/EU/transfer instruments. Cover validation before encryption, storage/decryption/five-minute leases/delivery, rotation/revocation/deletion/backups/offboarding, logout with issued leases and in-flight work, provider propagation, transient memory residue, content transmission, and international transfers. Verify upstream routing/fallback, retention/ZDR declarations, deletion, incident handling, and residency behavior. Reclassify and expand review if Soleur instead uploads credentials into its own OpenRouter organization.

### FR7: Settings, audit, and error behavior

Expose the generic eligibility row and blockers through the existing settings projection. Verify OpenRouter provider/model/billing/data-class/config/evidence fields in mandatory route-decision events and preserve reported/estimated/unavailable token, cost, error, retry, and in-flight fields through NDJSON translation, the OpenCode WS mapper, and client/status projections. Use the existing Better Stack/Sentry surfaces with WARN/ERROR admission, pseudonymization, and `ops@jikigai.com` alerts; sink failure stops new requests. Cover invalid-key, rotation, refusal, and cap-alert behavior without building a parallel observability pipeline.

### FR8: Phase 4 managed Model 1

Produce a separate Phase 4 architecture and estimate for CTO T7’s conditional Connect customer organizations with parent billing and per-customer management keys behind protected provisioning/inference brokers, independent revocation/rotation, founder-cap enforcement, credential delivery, managed onboarding, and usage attribution. Design a protected provisioning control plane for initial management-key automation without keys in Terraform state, and prove one-time-key replay/recovery plus purpose-separated management/inference metadata so the current provider upsert cannot overwrite or lease one key type as the other. Ordinary workspaces, direct Terraform initial-key handling, and alternate key stores are not fallbacks. Resolve reseller/terms, Connect entitlement, current DPA, subprocessor, upstream-provider, residency, cap-overage, and Gate A requirements before managed customer processing.

### FR9: UI flows and wireframes

Cover only the affected Connected Services connection/rotation/revocation/status/error states and Phase 4 managed-onboarding/spend-cap explanation. Reuse existing patterns; do not invent a provider marketplace. Preserve the original `.pen` baseline and commit the required revised delta `.pen` artifact and screenshots before planning handoff, with no real credentials or customer data.

### Wireframe traceability

Source: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen`. All screen references below are PNGs in `knowledge-base/product/design/hosted-opencode/screenshots/`; assumptions and verification are in `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md`.

| FR | Wireframe evidence |
|---|---|
| FR1 — fixed model | Screens 01 and 09 keep the model unnamed pending operator selection and compatibility evidence |
| FR2 — one write path | Screens 02–04 and 06–08 cover connection, rotation, validation failure, removal, and failed removal through the generic provider card |
| FR3 — BYOK lease and route | Screens 02, 03, 05, and 08 cover custody, rotation, rejected-key pause, and local deletion versus provider revocation |
| FR4 — shared enablement | Screens 01 and 09 distinguish the current flag-off state from post-gate targets |
| FR5 — provider qualification | Screens 01, 02, and 05 prohibit real-key invitation before gates and show rejected-key/no-fallback behavior |
| FR6 — BYOK legal and disclosures | Screens 02, 06, 08, and 09 cover customer authorization, region limitations, revocation, and managed-custody distinctions |
| FR7 — settings, audit, and errors | Screens 01 and 03–08 cover eligibility, status, rotation/deletion failures, and preservation of the current key; screen 11 covers cap refusal |
| FR8 — managed Model 1 | Screens 09–11 cover no-founder-key onboarding, synthetic spend approval, and hard-cap pause/extension approval |
| FR9 — UI flows | All 11 screens, the `.pen` source, and the verification record |

## Technical Requirements

### TR1: Reuse boundaries

Use `PROVIDER_CONFIG` and the existing Connected Services path with a server-side write gate, `createOpencodeByokProviderForUser(userId, providerId)`, the route-driven launcher, derived sandbox deny census, exact-host egress evidence, settings projection, and existing route-decision events. CTO T3’s broker/proxy and cap ledger are justified net-new mechanisms because per-dispatch checks and direct env delivery cannot provide atomic per-model-request reservation or endpoint enforcement; they extend the existing custody/lease/egress/audit interfaces rather than creating parallel subsystems. Any other new subsystem requires explicit plan-time justification.

### TR2: Fail-closed enablement

Keep the engine flag, register cell, customer-data class, env-shape approved set, and reviewed egress evidence default-deny until their individual gates pass. A route row or flag flip alone is not production authorization.

### TR3: Residency and upstream routing

Pin approved models/providers and disable unreviewed fallback/Auto Router where required. Keep `euEligible=false` until the complete data map, transfer assessment, upstream evidence, and guardrails are accepted; the EU endpoint alone does not regionalize every account, billing, security, or operational record.

### TR4: Spend and cap semantics

CTO T3/T5 requires a default-zero explicit per-tenant BYOK budget with atomic estimated-cost reservation before every new model request through the production broker, idempotent settlement/reconciliation, and an authoritative workspace/organization residency source. The customer promise is “stop new requests,” not “maximum final spend”: dispatched work may finish, usage may arrive late, and provider revocation can propagate for up to 300 seconds. Unavailable price, tokens, or cost is `UNKNOWN`, never zero, and blocks new paid requests. The operator approved customer-direct payment of all usage including in-flight/late overage; CFO review is pending. For Model 1, verify Connect/budget in-flight behavior before enablement.

### TR5: Legal and compliance artifacts

Maintain separate Model 1 and Model 2 register cells and evidence. Update the applicable DPA/disclosure/processing-record/subprocessor/finance artifacts in lockstep, with CLO classification of any legal-version bump. Draft legal analysis is not a substitute for professional review or written vendor confirmation.

### TR6: Observability

Use the existing route-decision and settings surfaces. Wire the production sink as shared OpenCode work, and add OpenRouter-specific fixtures and alert checks without creating a parallel telemetry stack. Browser-rendered UI changes must include the Core Web Vitals observability required by `plugins/soleur/skills/plan/references/webapp-cwv-observability.md`.

### TR7: Verification and rollout

Run affected route-config, credential-provider, credential-gauntlet, launcher/adapter, sandbox-census, egress, settings, dispatch, and observability suites. Record synthetic evidence separately from real-sandbox evidence. Rollout remains configuration-gated after CI, review, legal, and production verification pass.

## Planning Estimates

- **CTO T25 withdrew the 10–18-day envelope and every component range as confirmed estimates.** Phases 1, 2, and 3 are each **UNESTIMATED**. The earlier 8–15-day and 2–3/5–10/3–5 figures are withdrawn history only; no revised numeric range is approved.
- **Required estimation method:** assign every capability and acceptance criterion one owner and one unique work package; classify existing unchanged, reuse with adaptation, net-new, or external dependency; estimate adaptation, integration, threat modeling, migrations, positive/negative tests, telemetry, operational evidence, and documentation; count shared suites once and later phases only their deltas; sum unique packages for engineering person-days and derive elapsed schedule from the critical path. Recalibrate from Phase 1 actuals and after any binary, model, package, host, or recovery-scope change. Never convert file count directly to days.
- **Draft WBS evidence:** `wbs-estimate.md` computes **57–104 engineering person-days** plus **18–31 separate person-days**, with low confidence and CTO/CFO review pending. It does not change the UNESTIMATED status or approve a schedule.
- **Separate estimates:** design-delta completion, plan/domain/architecture review, QA/accessibility/browser verification, internal legal/compliance, external legal/vendor waiting, full #9773, triggered requalification, and production rollout evidence. External waiting is elapsed time, not engineering effort. Earlier 3–6/6–12 internal-compliance figures are unconfirmed hypotheses. External-counsel spending remains **US$0 for now** by operator decision.
- CTO selected no binary bump now. Any later bump, requalification, review, rollout, and existing-run migration requires a fresh estimate; the earlier 1–3-day mechanics figure is withdrawn history.
- Phase 4 Model 1 engineering, including initial Connect management-key automation and one-time-key recovery, requires a fresh architecture and estimate.

## Domain Review (2026-12-19)

- **CTO:** T1–T8 are ruled. Hosted-OpenCode-only credential use, explicit config writer/provenance, production broker with atomic per-request caps, measured sandbox evidence, default-zero tenant budgets, mandatory Better Stack/Sentry telemetry, conditional Connect architecture, and measured task-basket approval are required. Production flags and credential paths remain off.
- **CPO:** conditional GO only for flag-off synthetic work after plan gates; shared enablement is HOLD and customer BYOK/Model 1 are not approved. Model 1 remains the Segment B default; BYOK has operator-approved conditional charter terms but still needs CPO sign-off.
- **CLO:** L1–L4 are ruled **BLOCKED**. Hosted BYOK still involves Jikigai processing despite customer-direct billing. Written role/lifecycle permission, explicit customer authorization, current executed instruments, candidate license/ZDR/commercial evidence, and Model 1 reseller permission are required. See `decision-challenges.md` §CLO Rulings.
- **COO/IaC:** initial management-key automation is missing and web-2 lacks static-allowlist delivery. Use coherent image bake plus gated `web_host_replace`, not hot delivery, manual SSH, or dashboard steps. CTO T23 holds apply until strict post-apply identity/readiness/file/probe checks are wired and mutation-tested; best-effort boot trails and skipped exit 0 are insufficient. Phase 4 also requires one-time-key recovery and purpose-separated custody.
- **CFO:** CTO T25 withdrew the 10–18-day envelope and every component range; all phases are UNESTIMATED pending bottom-up WBS estimation. Review/QA/design/requalification and newly ruled broker/ledger/control-plane work remain separate estimates.
- **SpecFlow/UX:** revised frames 02–11, six refusal variants, accessibility/flow review, honest Jikigai-custody and stop-new-request copy, value-focused notices, and the operator-approved BYOK cap state are required.

## Visual Design

Operator approved the original 11-screen Solar Forge / dark-gold cost-time-risk-card direction on 2026-12-18 as `design-target-flag-off` only.

- Original `.pen` source, preserved unchanged: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen`
- Original screenshots: `knowledge-base/product/design/hosted-opencode/screenshots/` (11 PNGs)
- Assumptions and verification: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md`
- Original verification: 108,118-byte source, 11 top-level frames, SHA-256 `2b31fed957dae6922b240ccf7b9b4578a75c3d1416313c838dceed75459f6c43`; no measured clipping; all PNGs verified at 4320 px width.
- Required delta: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding-delta-2026-12-18.pen`, with revised frames 02–11, six refusal variants, accessibility/flow fixes, CLO custody wording, and a BYOK cap state after cap policy is decided. It is not yet committed; Pencil recovery is in progress.

## Open Questions

- Can the candidate satisfy CLO L1’s written license, commercial, attribution, endpoint/ZDR, and actual-response requirements? Missing evidence requires rejection and new explicit operator candidate approval.
- What current account-specific contracts and customer authorizations satisfy CLO L2/L3, and how is the 2027-01-03/2027-01-10 transition re-review automated?
- Will CPO approve the exception charter/shared enablement and will CFO approve customer financial terms and the re-estimated WBS? Operator conditional terms are recorded but do not clear these holds.
- What standard-versus-custom OpenRouter terms are required under the operator’s US$0-for-now external-counsel budget, and when must that budget be revisited?
- Can the required design delta be saved and verified after Pencil recovery, with the approved cap state and required notices?
- What owner-per-work-package bottom-up estimate results from the final CTO/CLO/COO file map and IaC review? CTO T25 approved no numeric range, so each phase remains UNESTIMATED until that work exists.

## Acceptance Criteria

- [ ] Fixed model and binary compatibility are recorded through the explicit versioned config writer and binding provenance; CLO L1 evidence is complete or the candidate is rejected and explicitly re-approved by the operator.
- [ ] One server-gated `/api/services` provider write path and the OpenRouter route/register/egress records are implemented and tested; `/api/keys` remains unchanged and legacy injection is independently excluded without a deny-census gap.
- [ ] Synthetic prototype evidence is committed without real keys or customer data.
- [ ] Shared OpenCode production prerequisites, binding migration, production broker/per-request cap ledger, live lifecycle dispatch, and mandatory observability wiring are complete and independently approved.
- [ ] CLO L2/L3 role, lifecycle, customer-authorization, and current-instrument requirements pass before any real or test credential; provider broker real-sandbox credential/egress evidence then passes.
- [ ] BYOK exception charter and disclosure requirements are approved; cap wording is “stop new requests,” with atomic reservation, in-flight exposure, late usage, and customer-paid overage behavior disclosed.
- [ ] Phase 4 has a separately estimated Connect/control-plane architecture with proven one-time-key recovery, purpose-separated management/inference custody, no keys in Terraform state, and all Model 1 legal gates resolved before managed processing.
- [x] Original 11-frame `.pen` baseline and screenshots are committed and preserved.
- [ ] Required revised delta `.pen`, screenshots, accessibility review, and flow review are committed.
- [ ] Affected test/observability evidence and the bottom-up WBS estimate are committed.
