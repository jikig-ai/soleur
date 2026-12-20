---
date: 2026-12-18
topic: openrouter-hosted-opencode
lane: cross-domain
brand_survival_threshold: single-user incident
---

# OpenRouter Onboarding for Hosted OpenCode

## What We're Building

Plan a phased OpenRouter provider onboarding for the hosted Soleur OpenCode sandbox under Epic #13980:

1. **Phase 1 / PR B — flag-off synthetic increment.** Register one provider write path and prove the reuse boundary with synthesized fixtures only.
2. **Phase 2 / PR C — shared production enablement.** Finish the shared OpenCode customer-production prerequisites independently of OpenRouter.
3. **Phase 3 / PR D — customer BYOK production delta.** After every shared and provider gate passes, add one fixed-model OpenRouter route using a customer’s own OpenRouter API key. Reuse the existing encrypted key storage, tenant-scoped lease, credential deny census, egress resolver, and route-decision audit framework.
4. **Phase 4 / PR E — Soleur-paid Model 1.** Current work is D9 architecture only: separately select the managed OpenRouter Connect/control-plane, per-tenant Soleur-owned key, founder-cap, credential-delivery, recovery/custody, managed-onboarding, and legal/vendor architecture and produce a fresh D10 estimate. No D10 implementation file list or numeric estimate is authorized here; actual recovery proof and managed processing require separate approval.

The operator selected **phase both** on 2026-12-18. This is a planning exception to the Segment B soft freeze; it does not authorize customer data, real credentials, or production enablement before the recorded gates pass.

## User-Brand Impact

- **Artifact:** the hosted OpenCode sandbox execution path and its Connected Services / managed-onboarding surfaces in `app.soleur.ai`.
- **Vector:** worst-case credential exposure, silent routing to an unapproved model or region, unexpected spend, or a silent failure that makes a customer trust a run Soleur did not actually perform as promised.
- **Threshold:** `single-user incident`.

## Current State and Evidence

- [Epic #13980](https://github.com/jikig-ai/soleur/issues/13980) is open. OpenCode hosted-sandbox PRs [#14165](https://github.com/jikig-ai/soleur/pull/14165) and [#14216](https://github.com/jikig-ai/soleur/pull/14216) are merged, but the engine remains flag-off and default-deny.
- OpenCode natively supports OpenRouter with `OPENROUTER_API_KEY` and `openrouter/...` model IDs ([OpenCode provider docs](https://opencode.ai/docs/providers/#gateways)).
- On `origin/main` at `5a8e1d872440`, `apps/web-platform/server/opencode-route-config.ts` has no OpenRouter route. `OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS` is empty, customer data is refused, and reviewed egress-evidence records are empty.
- `apps/web-platform/app/api/keys/route.ts` accepts only `anthropic` and `openai`. The generic Connected Services `/api/services` path and `PROVIDER_CONFIG` are the preferred reuse point; do not build two write paths.
- `apps/web-platform/server/opencode-credential-provider.ts` already parameterizes the BYOK loader by `providerId`, decrypts the tenant row, zeroizes plaintext, and issues a mode-locked lease. This is custody/synthetic evidence only; CTO T26/T30 requires sole-broker decryption and transactional versioned lifecycle for production.
- The launcher, route resolver, deny-census derivation, exact-host egress controls, settings eligibility enumeration, translator/dispatch persistence, and route-decision event shapes already exist. OpenRouter reuses them; only the explicitly ruled sole broker, cap ledger, canonical binding, local outbox, and independent dead-man mechanisms are net-new, not parallel replacement subsystems.
- Segment B’s intended default is **Model 1 managed execution**; BYOK is an exception path (`knowledge-base/finance/cost-model.md` §2, `knowledge-base/product/pricing-strategy.md` §Three-Part Commercial Model, and the cloud-harness brainstorm §Product).

## Why This Approach

### Approach A — Customer BYOK only

Smallest technical increment and useful provider evidence, but BYOK is not the Segment B default and does not satisfy managed onboarding.

### Approach B — Soleur-paid Model 1 only

Best alignment with the current commercial model, but it carries the largest shared engineering and legal scope: per-tenant keys, caps, credential delivery, reseller terms, DPA/subprocessor review, and residency evidence.

### Approach C — Phase both (chosen)

Finish the shared OpenCode production path and learn from one fixed-model customer-BYOK route first, then use that evidence for managed Model 1. This preserves reuse, makes external legal work parallelizable, and avoids pretending the small BYOK increment is the whole managed-product effort.

## Key Decisions

1. **Phase both:** Phases 1–3 are the synthetic increment, shared enablement, and customer BYOK delta; Phase 4 is separately estimated Soleur-paid Model 1. Rationale: operator-selected scope on 2026-12-18, normalized to the implementation WBS on 2026-12-19.
2. **Reuse before building:** use the existing `api_keys` custody and lease evidence, one Connected Services write path, the OpenCode launcher, route resolver, egress controls, translator/dispatch persistence, and audit events. No parallel custody, routing, gauntlet, or observability platform; CTO T26–T39’s sole broker, separate cap ledger, canonical binding, local outbox, and independent dead-man path are explicit exceptions.
3. **One fixed model, no marketplace:** the operator approved `mistralai/mistral-5-flash` as the Phase 1 candidate on 2026-12-18, subject to compatibility, legal, and cost verification. CTO found zero occurrences in the complete v2.5.1 snapshot and requires an explicit, server-owned, versioned model-config writer with binding provenance; no binary bump is approved now. Actual inference and response identity must pass after CLO authorization. No silent model substitution.
4. **No real keys or customer data during qualification:** synthetic/decoy evidence only until every applicable register, credential, sandbox, residency, cap, and legal gate passes. CLO authorization precedes any real or test credential.
5. **Production credential shape is sole-broker-led:** CTO T26/T37 requires one server-side inference proxy with broker-only decryption and exact upstream identity/egress; T38 requires a separate atomic per-model-request cap ledger and T29 exposure-preserving settlement. Env shape is synthetic-only; per-run checks, customer limits, direct endpoint-unasserted traffic, and credential delivery into OpenCode are insufficient.
6. **Legal runs in parallel but remains a hard gate:** CLO ruled on 2026-12-19 that customer-direct billing does not remove Jikigai from hosted BYOK processing. Written role/lifecycle permission, explicit customer authorization, and current executed instruments are required before any real or test credential. Model 1 requires separate written OpenRouter and Mistral reseller/commercial permission and architecture-specific terms.
7. **Estimates separate engineering, internal compliance, and external waiting:** vendor silence is not engineering effort; internal legal/documentation work is real effort and is not hidden in the software estimate.
8. **Value-focused UI with required notices:** no public provider picker, hero/pricing claim, marketplace, or silent/dynamic routing. Required factual model, custody, region, cap, availability, and model-change notices remain visible; operator explicitly rejected invisible-everywhere for the current plan.

| Decision | Rationale |
|---|---|
| Visual design | Operator approved the 11-screen Solar Forge / dark-gold cost-time-risk-card direction on 2026-12-18. Original source and screenshots are preserved byte-identical. Revised delta committed at `5f3d3cf0b92c5095f52a24e98215f984be417f95` with final SHA-256 `824033d4fa434c3b8946acec0209dfadfd000e0929a6a10747880786a5cd5b2a`, 11 frames, 11 PNGs, R1–R6 registry, and interaction specifications. Operator/CPO delta and T40 matrix review plus independent browser verification remain pending. Verification: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md` |

## Effort and Cost Model

Token usage pricing is excluded at the operator’s request. CTO T25 withdrew every numeric component range as a confirmed estimate. The table is **withdrawn history only**; Phases 1–3 are each **UNESTIMATED** and no revised numeric range is approved.

| Scope | Withdrawn historical hypothesis | Current status |
|---|---:|---|
| Flag-off synthetic prototype | **2–3 engineering days** | **UNESTIMATED** |
| OpenRouter BYOK increment after shared enablement | **3–5 engineering days** | **UNESTIMATED** |
| Best-case BYOK code/config/CI only | **1–3 engineering days** | Withdrawn; CTO T3 requires production broker/proxy and env shape is synthetic-only |
| Shared OpenCode production residual | **5–10 engineering days** | **UNESTIMATED**; full #9773 remains weeks-scale if required |
| Unique-package BYOK engineering, Phases 1–3 | **10–18 engineering days** | **Withdrawn by CTO T25**; earlier 8–15 is also history only |
| BYOK legal/compliance | **3–6 internal person-days** plus review | Unconfirmed hypothesis; separate estimate required |
| Model 1 legal/compliance | **6–12 internal person-days** plus specialist review | Unconfirmed hypothesis; separate estimate required |
| OpenCode binary bump, if required | **+1–3 engineering days** | Withdrawn; no bump is approved and any later work needs a fresh estimate |

CTO T25 requires an owner and unique work package for every capability and acceptance criterion, classified as existing unchanged, reuse with adaptation, net-new, or external dependency. Estimate adaptation, integration, threat modeling, migrations, positive/negative tests, telemetry, operational evidence, and documentation; count shared suites once and later phases only their deltas; sum unique packages for engineering person-days and derive elapsed schedule from the critical path. Recalibrate from Phase 1 actuals and after any binary, model, package, host, or recovery-scope change. Never convert file count directly to days. Design, review, QA/accessibility/browser verification, internal compliance, external waiting, full #9773, triggered requalification, and production rollout evidence are separate estimates; external waiting is elapsed time, not engineering effort.

Draft WBS v2.1 evidence in `knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md` computes **99–190 engineering person-days**. Separate rows remain distinct: D1 design 3–5, D2 review 3–5, D3 QA/accessibility/browser 4–7, D4 internal legal/compliance 5–9, D5 rollout evidence 5–10 (D1–D5 subtotal 20–36), and D9 Phase 4 architecture 5–10 person-days. Their **25–46 arithmetic checksum** is not a unified schedule or approved estimate; D6 external waiting, D7 full #9773, D8 requalification, and D10 Model 1 implementation remain UNESTIMATED. CTO/CFO review is pending and no figure changes the UNESTIMATED status.

Earlier rough external-counsel allowances (**US$500–2,500** BYOK and **US$3k–10k+** Model 1) are historical budgeting context, not quotes or approval. The operator subsequently set **US$0 external-counsel spending for now**. Phase 4 D9 requires a fresh architecture and D10 estimate after the Connect/control-plane, recovery, cap, and credential-delivery options are compared; the BYOK increment must not be reused as a Model 1 estimate. Actual one-time-key recovery proof and D10 implementation require separate authorization after D9 approval, BYOK evidence/incident review, written commercial terms, Gate A, and explicit operator/CPO/CTO/CLO/CFO approval.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

The merged framework is substantial but no provider is production-enabled. CTO T1–T8/T26–T39 requires hosted-OpenCode-only credential use with an independent legacy deny census, explicit config writer/canonical binding provenance, sole production broker and separate atomic cap ledger, authoritative tenancy/budget/residency/usage writers, safe versioned lifecycle, additive migrations, measured sandbox evidence, default-zero tenant budgets, local-outbox and independent outage telemetry, dark-launched strict proof, conditional Connect architecture, and a measured task basket. IaC T23/T24 additionally requires coherent-image plus gated web-2 replacement and D9 recovery design with actual D10 proof. Production flags and credential paths remain off; CTO T25 withdrew every numeric component range, so all phases remain UNESTIMATED while draft WBS v2.1 awaits CTO/CFO review.

### Product

Segment B’s current default is Soleur-paid managed execution with founder caps; BYOK is a conditional exception. The phased scope preserves that direction while creating an evidence-producing first increment. Operator chose value-focused UI with required factual notices, no provider marketplace, and no silent/dynamic model substitution. The detailed T40 BYOK versus Model 1 visibility/authorization matrix and committed delta still require operator/CPO ratification. Earlier default-OpenRouter, Soleur-paid usage-fee, invisible-everywhere, and dynamic-routing ideas remain future challenges only.

### Legal

CLO ruling, 2026-12-19; draft legal posture requiring professional review, not legal advice. Customer-direct BYOK does **not** avoid Jikigai processing: Jikigai validates, stores, decrypts, leases, and uses the key and transmits workspace content. Written role/lifecycle permission, explicit customer authorization, and current account-specific DPA/EU/transfer instruments are blocked gates before any real or test credential. Model 1 is also blocked pending written OpenRouter and Mistral reseller/commercial permission and executed architecture-specific customer/recharge terms. OpenRouter’s EU endpoint does not by itself regionalize account, billing, security, upstream, or all operational records. See `knowledge-base/project/specs/feat-openrouter-hosted-opencode/decision-challenges.md` §CLO Rulings.

### Operations

Provider onboarding is small only after shared prerequisites are ready. COO/IaC review requires fresh-boot SHA/mode/owner proof, strict probes, parity/mutation/affected-path guards, coherent image release, and gated web-2 replacement with boot evidence and honest downtime/rollback. CTO T23/T35 holds apply until the strict post-apply proof loop and host identity/readiness checks are wired and mutation-tested, then pass report-only on at least one real deploy before a separate later blocking promotion; best-effort trails, skipped exit 0, same-deploy promotion, and AP-024 waivers are insufficient. Do not extend web-2 hot delivery or use manual SSH/dashboard provisioning. D9 specifies initial Connect management-key automation and one-time-key recovery; actual recovery proof is a separately authorized D10 gate. External register/DPA confirmation and shared blockers are not OpenRouter-only engineering.

## Capability Gaps

- **No server-gated OpenRouter provider write path or production route:** `apps/web-platform/app/api/services/route.ts` §POST/DELETE; `apps/web-platform/server/opencode-route-config.ts` §`OPENCODE_PRODUCTION_ROUTE_ROWS`.
- **No production broker shape or customer-data qualification:** CTO T26/T37 requires one net-new sole inference broker and T38 a separate per-request cap ledger; env shape is synthetic-only and direct upstream egress must be denied. `apps/web-platform/server/opencode-route-config.ts` §`collectOpencodeRouteBlockers`; `apps/web-platform/test/opencode-credential-gauntlet.test.ts`.
- **Shared config/provenance, dispatch, and evidence remain incomplete:** `apps/web-platform/server/agent-engine-contract.ts`; `apps/web-platform/server/agent-engine-reviewed-definitions.ts`; `apps/web-platform/server/opencode-egress-evidence.ts`; ADR-349 §Decision 4.
- **Model 1 Connect/control-plane architecture and one-time-key recovery are unproven:** decision register §CTO T7 and §IaC T24; ADR-030 §2026-12-14 addendum; PR #14216 §Blocked residuals.
- **No OpenRouter legal/register cell or current executed instrument stack:** `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`; `docs/legal/sub-processors.md`.

## Open Questions

### Operator / domain decisions

- Will CPO approve the conditional exception charter, shared enablement, T40 visibility/authorization matrix, and committed delta, and will CTO/CFO review draft WBS v2.1 and customer financial terms? Operator terms are recorded but do not clear these holds.
- What standard-versus-custom OpenRouter terms are required under the operator’s US$0-for-now external-counsel budget, and when must that budget be revisited?
- Phase 4 starts only after BYOK evidence/incident review, a fresh Connect/control-plane architecture and estimate, written commercial terms, Gate A, and explicit operator/CPO/CTO/CLO/CFO approval; BYOK evidence does not automatically start it.

### Evidence and planning decisions

- Can the explicit config writer and pinned image prove actual response model/endpoint, one-attempt behavior, tools/reasoning/streaming/usage, and CLO L1 license/ZDR/commercial requirements after authorization? Missing evidence requires candidate rejection and new operator approval.
- Can the complete measured sandbox matrix satisfy CTO T4, or is full #9773 mandatory? Any failure or stale evidence selects full #9773.
- Can web-2 replacement meet the required boot/probe/rollback evidence with acceptable measured downtime, including report-only strict-proof PASS before blocking promotion? Can the D9-specified Connect one-time-key recovery design survive all required failure injections when separately authorized in D10?
- What Phase 1 actuals and review findings require recalibration of draft WBS v2.1 before any later phase is authorized? CTO T25 approved no numeric range, so every phase remains UNESTIMATED pending CTO/CFO review.
- Will operator/CPO approve the committed design delta and T40 matrix, will independent browser verification confirm accessibility/flows, and can the dedicated DPA/CWV probes and tracker enrollment be completed and dry-run?

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Session Errors

- The initial 8–15-day figure was incorrectly presented as OpenRouter-only work. After the explicit 2–3-day synthetic package was added, the provisional unique-package Phases 1–3 range became **10–18 days**; CTO T25 later withdrew that envelope and every component range, so all are history only.
- The 1–3-day BYOK figure is a nested best-case code/config/CI subset, not the full production delta; the reconciled production increment was 3–5 days before CTO T3 required a production broker and T25 withdrew the range.
- “Legal = zero engineering” was too broad. External vendor waiting is zero engineering, but internal legal/compliance analysis and documentation are separate real effort.
- Domain review found that review/QA/design/requalification work was not estimated. The 10–18-day range named those exclusions before CTO T25 withdrew it; separate ownership and estimation remain required.
- CLO’s 2026-12-19 ruling withdrew the earlier assumption that customer-direct billing avoids Jikigai processing; all legal/disclosure artifacts must use the hosted-BYOK role wording in `decision-challenges.md`.

## Sources

- Epic: [#13980](https://github.com/jikig-ai/soleur/issues/13980)
- OpenCode hosted-sandbox PRs: [#14165](https://github.com/jikig-ai/soleur/pull/14165) and [#14216](https://github.com/jikig-ai/soleur/pull/14216)
- [OpenCode providers](https://opencode.ai/docs/providers/#gateways)
- [OpenRouter terms](https://openrouter.ai/terms)
- [OpenRouter DPA](https://openrouter.ai/data-processing-agreement)
- OpenRouter EU routing: [business/EU](https://openrouter.ai/business/eu) and [in-region routing](https://openrouter.ai/docs/guides/features/in-region-routing)
- [OpenRouter BYOK](https://openrouter.ai/docs/guides/overview/auth/byok)
- ADR-349: `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- ADR-030: `knowledge-base/engineering/architecture/decisions/ADR-030-multi-tenant-deploy-substrate.md`
