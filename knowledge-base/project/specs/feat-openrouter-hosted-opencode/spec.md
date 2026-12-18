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
- Produce a separate, estimated Phase 2 design for Soleur-paid Model 1 with per-tenant Soleur-owned keys, founder caps, managed onboarding, and legal/vendor onboarding.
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

Operator approved `mistralai/mistral-5-flash` as the Phase 1 candidate on 2026-12-18, subject to compatibility, tool/reasoning, legal, and cost verification. Current OpenRouter catalogs list the model, but it is absent from OpenCode v2.5.1’s bundled models.dev snapshot. Prove catalog refresh or explicit model configuration, actual inference and response `model`, tool calling, structured outputs, reasoning, streaming, and usage/cost fields before selection is final. The dated canonical slug returned 404 during research; do not assume it is routable. If refresh or explicit configuration cannot provide deterministic day-one behavior, budget a binary bump and full requalification.

### FR2: One provider write path

Add OpenRouter to the existing provider union/configuration, database provider check, and token-validation path. Prefer the generic Connected Services `/api/services` flow where it satisfies the UX; do not also extend `/api/keys` unless that separate rotation path is explicitly required.

### FR3: Customer-BYOK lease and route

Add an OpenRouter BYOK route with the selected model, `OPENROUTER_API_KEY`, billing mode `byok`, exact egress hosts, and a register cell. Prove correct tenant-row selection, missing/invalid-key behavior, rotation/revocation, logout, and no fallback to a Soleur key.

### FR4: Shared OpenCode production enablement

Complete the shared real-sandbox boundary or CTO-recorded measured equivalent, customer-qualification and cap policy, live conversation/routine dispatch caller, registry/flag enablement, and production route-decision observability sink before customer production use.

### FR5: Provider qualification

Run the existing synthetic decoy, lease, launcher, deny-census, egress, and route tests with OpenRouter values. Before real credentials, record provider-specific real-sandbox evidence proving the key reaches OpenRouter but not Bash tools, `/proc`, tenant-readable files, argv, or logs. Add the provider to the env-shape approved set only after that evidence passes.

### FR6: Customer-direct BYOK legal and disclosure path

Obtain written OpenRouter confirmation for Soleur’s key custody/leasing model and explicit customer authorization. Verify upstream routing/fallback, retention/ZDR declarations, deletion, incident handling, and residency behavior. Preserve the customer-direct relationship; reclassify and expand review if Soleur instead uploads credentials into its own OpenRouter organization.

### FR7: Settings, audit, and error behavior

Expose the generic eligibility row and blockers through the existing settings projection. Verify OpenRouter provider/model/billing/data-class fields in route-decision events and preserve token/cost/error fields through NDJSON translation. Cover invalid-key, rotation, refusal, and cap-alert behavior without building a new observability pipeline.

### FR8: Phase 2 managed Model 1

Produce a separate Phase 2 architecture and estimate for per-tenant Soleur-owned OpenRouter keys or workspaces, independent revocation/rotation, founder-cap enforcement, credential delivery, managed onboarding, and usage attribution. Resolve reseller/terms, current DPA, subprocessor, upstream-provider, residency, cap-overage, and Gate A requirements before managed customer processing.

### FR9: UI flows and wireframes

Cover only the affected Connected Services connection/rotation/revocation/status/error states and Phase 2 managed-onboarding/spend-cap explanation. Reuse existing patterns; do not invent a provider marketplace. Commit the required `.pen` wireframe artifact and screenshots before planning handoff, with no real credentials or customer data.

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

Use `PROVIDER_CONFIG` and the existing Connected Services path where possible, `createOpencodeByokProviderForUser(userId, providerId)`, the route-driven launcher environment, derived sandbox deny census, exact-host egress evidence, and existing route-decision events. Any new subsystem requires an explicit plan-time justification.

### TR2: Fail-closed enablement

Keep the engine flag, register cell, customer-data class, env-shape approved set, and reviewed egress evidence default-deny until their individual gates pass. A route row or flag flip alone is not production authorization.

### TR3: Residency and upstream routing

Pin approved models/providers and disable unreviewed fallback/Auto Router where required. Keep `euEligible=false` until the complete data map, transfer assessment, upstream evidence, and guardrails are accepted; the EU endpoint alone does not regionalize every account, billing, security, or operational record.

### TR4: Spend and cap semantics

Define the BYOK cap policy while the current all-model cap loader returns `false`. For Model 1, verify whether OpenRouter workspace budgets can finish in-flight requests after the cap and reconcile that with the “no surprise overages” commitment before enablement.

### TR5: Legal and compliance artifacts

Maintain separate Model 1 and Model 2 register cells and evidence. Update the applicable DPA/disclosure/processing-record/subprocessor/finance artifacts in lockstep, with CLO classification of any legal-version bump. Draft legal analysis is not a substitute for professional review or written vendor confirmation.

### TR6: Observability

Use the existing route-decision and settings surfaces. Wire the production sink as shared OpenCode work, and add OpenRouter-specific fixtures and alert checks without creating a parallel telemetry stack. Browser-rendered UI changes must include the Core Web Vitals observability required by `plugins/soleur/skills/plan/references/webapp-cwv-observability.md`.

### TR7: Verification and rollout

Run affected route-config, credential-provider, credential-gauntlet, launcher/adapter, sandbox-census, egress, settings, dispatch, and observability suites. Record synthetic evidence separately from real-sandbox evidence. Rollout remains configuration-gated after CI, review, legal, and production verification pass.

## Planning Estimates

- Synthetic prototype: **2–3 engineering days**.
- OpenRouter BYOK increment after shared enablement: **3–5 engineering days**; **1–3 days** is only the best-case code/config/CI subset.
- Shared OpenCode production residual: **5–10 engineering days**; full #9773 instead of a measured equivalent is weeks-scale and outside that range.
- All-in BYOK engineering from current `main`: **8–15 days**.
- BYOK legal/compliance: **3–6 internal person-days** plus review; Model 1: **6–12 person-days** plus specialist review.
- External legal/vendor waiting is separate from engineering and internal compliance. A binary bump adds **1–3 days** and invalidates affected qualification.
- Phase 2 Model 1 engineering requires a fresh estimate after its managed-key, cap, and credential-delivery architecture is selected.

## Domain Review (carry-forward)

- **CTO:** reuse the merged framework; complete shared production residuals separately from the OpenRouter increment. Rule on the sandbox equivalent, BYOK cap policy, credential shape, binary compatibility, and dispatch/observability wiring.
- **CPO:** Model 1 remains the Segment B default; BYOK is a time-boxed exception. Keep provider/model invisible and require explicit fixed-model and phase-timing decisions.
- **CLO:** draft assessment only. BYOK needs written custody permission and customer-direct evidence; Model 1 needs reseller/terms, current DPA, subprocessor, upstream, residency, cap, and Gate A resolution. CLO sign-off is required before real credentials or customer data.
- **COO:** provider onboarding is configuration, existing gauntlet evidence, CI, and rollout verification when the shared environment is ready. External waiting and shared blockers are not OpenRouter engineering.

## Visual Design

Operator approved the 11-screen Solar Forge / dark-gold cost-time-risk-card direction on 2026-12-18.

- `.pen` source: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen`
- Screenshots: `knowledge-base/product/design/hosted-opencode/screenshots/` (11 PNGs)
- Assumptions and verification: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md`
- Verification: 108,118-byte source, 11 top-level frames, SHA-256 `2b31fed957dae6922b240ccf7b9b4578a75c3d1416313c838dceed75459f6c43`; no measured clipping; all PNGs verified at 4320 px width.
- Automatic `xdg-open` timed out; the operator reviewed the supplied screens and explicitly approved continuation.

## Open Questions

- Does pinned OpenCode v2.5.1 resolve `mistralai/mistral-5-flash` after refresh or explicit configuration, or is a binary bump and requalification required? The candidate is absent from the bundled snapshot and its dated slug returned 404.
- Is customer BYOK approved as a time-boxed design-partner exception, and when does Phase 2 start?
- Does env-shape delivery pass, or is a proxy required?
- Is full #9773 required or is a CTO-recorded measured equivalent sufficient?
- What BYOK cap policy and production route-decision sink/dispatch caller are required?
- What external-counsel budget and standard-versus-custom OpenRouter terms are approved?

## Acceptance Criteria

- [ ] Fixed model and binary compatibility are recorded.
- [ ] One provider write path and the OpenRouter route/register/egress records are implemented and tested.
- [ ] Synthetic prototype evidence is committed without real keys or customer data.
- [ ] Shared OpenCode production prerequisites and live dispatch/observability wiring are complete.
- [ ] Provider-specific real-sandbox credential and egress evidence passes before real credentials.
- [ ] BYOK written custody/customer authorization and disclosure requirements are satisfied.
- [ ] Phase 2 has a separately estimated managed-key/cap/proxy architecture and all Model 1 legal gates are resolved before managed processing.
- [x] Required `.pen` wireframes and screenshots are committed.
- [ ] Affected test/observability evidence is committed.
