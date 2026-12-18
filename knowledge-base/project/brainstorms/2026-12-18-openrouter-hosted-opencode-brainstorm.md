---
date: 2026-12-18
topic: openrouter-hosted-opencode
lane: cross-domain
brand_survival_threshold: single-user incident
---

# OpenRouter Onboarding for Hosted OpenCode

## What We're Building

Plan a phased OpenRouter provider onboarding for the hosted Soleur OpenCode sandbox under Epic #13980:

1. **Phase 1 — shared production enablement + customer BYOK.** Finish the shared OpenCode customer-production prerequisites, then add one fixed-model OpenRouter route using a customer’s own OpenRouter API key. Reuse the existing encrypted key storage, tenant-scoped lease, credential deny census, egress resolver, and route-decision audit framework.
2. **Phase 2 — Soleur-paid Model 1.** Add managed OpenRouter execution using per-tenant Soleur-owned keys, founder caps, the selected credential-delivery architecture, managed onboarding, and the required vendor/DPA/subprocessor updates.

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
- `apps/web-platform/server/opencode-credential-provider.ts` already parameterizes the BYOK loader by `providerId`, decrypts the tenant row, zeroizes plaintext, and issues a mode-locked lease.
- The launcher, route resolver, deny-census derivation, exact-host egress controls, settings eligibility enumeration, and route-decision event shapes already exist. OpenRouter needs provider registration and evidence, not replacement subsystems.
- Segment B’s intended default is **Model 1 managed execution**; BYOK is an exception path (`knowledge-base/finance/cost-model.md` §2, `knowledge-base/product/pricing-strategy.md` §Three-Part Commercial Model, and the cloud-harness brainstorm §Product).

## Why This Approach

### Approach A — Customer BYOK only

Smallest technical increment and useful provider evidence, but BYOK is not the Segment B default and does not satisfy managed onboarding.

### Approach B — Soleur-paid Model 1 only

Best alignment with the current commercial model, but it carries the largest shared engineering and legal scope: per-tenant keys, caps, credential delivery, reseller terms, DPA/subprocessor review, and residency evidence.

### Approach C — Phase both (chosen)

Finish the shared OpenCode production path and learn from one fixed-model customer-BYOK route first, then use that evidence for managed Model 1. This preserves reuse, makes external legal work parallelizable, and avoids pretending the small BYOK increment is the whole managed-product effort.

## Key Decisions

1. **Phase both:** Phase 1 is shared enablement + customer BYOK; Phase 2 is Soleur-paid Model 1. Rationale: operator-selected scope on 2026-12-18.
2. **Reuse before building:** use the existing `api_keys` custody and lease path, one Connected Services write path, the OpenCode launcher, route resolver, egress controls, and audit events. No new custody, network-control, or observability platform.
3. **One fixed model, no marketplace:** the operator approved `mistralai/mistral-5-flash` as the Phase 1 candidate on 2026-12-18, subject to compatibility, legal, and cost verification. It is absent from OpenCode v2.5.1’s bundled snapshot, so refresh or explicit configuration and actual inference must pass, or a binary bump and requalification are required. No silent model substitution.
4. **No real keys or customer data during qualification:** synthetic/decoy evidence only until every applicable register, credential, sandbox, residency, cap, and legal gate passes.
5. **Credential shape is evidence-led:** env-shape delivery is used only if the OpenRouter gauntlet passes and the provider enters the approved set. A required proxy or OpenCode binary bump triggers re-estimation and requalification.
6. **Legal runs in parallel but remains a hard gate:** BYOK must preserve the customer-direct relationship and obtain custody permission. Model 1 requires separate reseller/terms, DPA, subprocessor, upstream-provider, residency, and cap review.
7. **Estimates separate engineering, internal compliance, and external waiting:** vendor silence is not engineering effort; internal legal/documentation work is real effort and is not hidden in the software estimate.
8. **Provider and model remain invisible infrastructure:** no public provider picker, hero/pricing claim, or full multi-provider routing engine in this scope.

| Decision | Rationale |
|---|---|
| Visual design | Operator approved the 11-screen Solar Forge / dark-gold cost-time-risk-card direction on 2026-12-18. Source: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen`; screenshots and verification: `knowledge-base/product/design/hosted-opencode/` |

## Effort and Cost Model

Token usage pricing is excluded at the operator’s request. These are planning ranges, not commitments.

| Scope | Engineering / internal effort | Elapsed planning allowance |
|---|---:|---|
| Flag-off synthetic prototype | **2–3 engineering days** | ~3–5 calendar days including normal review/CI |
| OpenRouter BYOK increment after shared enablement | **3–5 engineering days** | ~4–7 business days after prerequisites |
| Best-case BYOK code/config/CI only | **1–3 engineering days** | Only if the existing write path, pinned binary, and env-shape gauntlet all pass without surprises |
| Shared OpenCode production residual | **5–10 engineering days** | Independent of OpenRouter; full #9773 instead of a measured equivalent is weeks-scale and outside this range |
| All-in BYOK engineering from current `main` | **8–15 engineering days** | Commonly several weeks, dominated by external gates |
| BYOK legal/compliance | **3–6 internal person-days** plus review | ~2–4 weeks with prompt answers; ~4–8 weeks for custom terms |
| Model 1 legal/compliance | **6–12 internal person-days** plus specialist review | ~4–8 weeks; ~8–12+ weeks for custom reseller/DPA terms |
| OpenCode binary bump, if required | **+1–3 engineering days** | Existing qualification is invalidated and must be repeated |

Rough external-counsel allowances recorded for budgeting, not quotes: **US$500–2,500** for BYOK and **US$3k–10k+** for Model 1. Phase 2 engineering requires a fresh plan-time estimate after the managed-key, cap, and credential-delivery architecture is selected; the BYOK increment must not be reused as a Model 1 estimate.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

The merged framework is substantial but no provider is production-enabled. Reuse encrypted custody, leases, model pass-through, deny-census derivation, gauntlet structure, egress resolution, and event shapes. OpenRouter still needs its write path, route/model evidence, provider gauntlet, egress evidence, register cell, and observability fixtures. Shared residuals include the real-sandbox boundary, customer-qualification policy, live dispatch routing, and the production route-decision sink.

### Product

Segment B’s current default is Soleur-paid managed execution with founder caps; BYOK is an exception. The phased scope preserves that direction while creating a small evidence-producing first increment. OpenRouter remains invisible infrastructure, with no founder-facing provider marketplace or silent model substitution.

### Legal

Draft assessment only, not legal advice. Customer-direct BYOK may avoid a new Jikigai subprocessor relationship if custody permission and the direct customer relationship are preserved. Model 1 creates a new subprocessor chain and needs reseller/terms resolution, current executed DPA terms, upstream-provider and residency review, cap semantics, and Gate A/customer-instrument updates. OpenRouter’s EU endpoint does not by itself regionalize account, billing, security, or all operational records.

### Operations

Provider onboarding is small when the shared environment is ready: provider configuration and validation, one route/register record, existing gauntlet evidence, CI, and rollout verification. External register/DPA confirmation and shared OpenCode blockers are separate gates and must not be charged again as OpenRouter engineering.

## Capability Gaps

- **No OpenRouter provider write path or production route:** `apps/web-platform/app/api/keys/route.ts` §provider allowlist; `apps/web-platform/server/opencode-route-config.ts` §`OPENCODE_PRODUCTION_ROUTE_ROWS`.
- **No approved env-shape provider or customer-data qualification:** `apps/web-platform/server/opencode-route-config.ts` §`OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS` and §`collectOpencodeRouteBlockers`; `apps/web-platform/test/opencode-credential-gauntlet.test.ts`.
- **Shared production dispatch and evidence remain incomplete:** `apps/web-platform/server/agent-engine-reviewed-definitions.ts`; `apps/web-platform/server/opencode-egress-evidence.ts`; ADR-349 §Decision 4.
- **Model 1 managed-key/cap/proxy architecture is not ready to reuse as a finished product path:** ADR-349 §Decision 3–4; ADR-030 §2026-12-14 addendum; PR #14216 §Blocked residuals.
- **No OpenRouter legal/register cell:** `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`; `docs/legal/sub-processors.md`.

## Open Questions

### Operator decisions

- Is customer BYOK approved as a time-boxed design-partner exception while Model 1 remains the default commercial direction?
- What external-counsel budget is approved, and are custom OpenRouter terms required or is written standard confirmation sufficient?
- When should Phase 2 start relative to Phase 1 evidence and design-partner Gate A?

### Technical decisions for planning / CTO

- Does pinned OpenCode v2.5.1 resolve `mistralai/mistral-5-flash` after refresh or explicit configuration, including tool/reasoning behavior and actual response `model`, or is a binary bump and requalification required? The candidate is absent from the bundled snapshot and its dated slug returned 404.
- Does env-shape delivery pass the OpenRouter real-sandbox gauntlet, or is a proxy required?
- Is full #9773 required, or can a CTO-recorded measured equivalent satisfy the boundary?
- What is the correct BYOK cap policy while the current all-model production cap loader returns `false`?
- What production route-decision sink and live conversation/routine dispatch caller are required before enablement?

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Session Errors

- The initial 8–15-day figure was incorrectly presented as OpenRouter-only work. It is retained only as a possible **all-in production program** range: 3–5 OpenRouter days plus 5–10 shared OpenCode days.
- The 1–3-day BYOK figure is a best-case code/config/CI subset, not the full production delta; the reconciled production increment is 3–5 days.
- “Legal = zero engineering” was too broad. External vendor waiting is zero engineering, but internal legal/compliance analysis and documentation are separate real effort.

## Sources

- Epic: https://github.com/jikig-ai/soleur/issues/13980
- OpenCode hosted-sandbox PRs: https://github.com/jikig-ai/soleur/pull/14165 and https://github.com/jikig-ai/soleur/pull/14216
- OpenCode providers: https://opencode.ai/docs/providers/#gateways
- OpenRouter terms: https://openrouter.ai/terms
- OpenRouter DPA: https://openrouter.ai/data-processing-agreement
- OpenRouter EU routing: https://openrouter.ai/business/eu and https://openrouter.ai/docs/guides/features/in-region-routing
- OpenRouter BYOK: https://openrouter.ai/docs/guides/overview/auth/byok
- ADR-349: `knowledge-base/engineering/architecture/decisions/ADR-349-opencode-vendor-neutral-sandbox-engine.md`
- ADR-030: `knowledge-base/engineering/architecture/decisions/ADR-030-multi-tenant-deploy-substrate.md`
