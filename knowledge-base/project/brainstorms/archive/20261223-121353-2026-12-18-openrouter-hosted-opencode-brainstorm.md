---
date: 2026-12-18
topic: openrouter-hosted-opencode
lane: cross-domain
brand_survival_threshold: single-user incident
---

# OpenRouter Onboarding for Hosted OpenCode — historical brainstorm

> **Status — 2026-12-20:** this is the original brainstorm record, not implementation authority. Where earlier phase labels, broker/custody wording, estimate figures, design status, or review claims conflict with the final addendum near the end, the final addendum and the current plan/spec/decision register control. No implementation, real/test credential, customer data, production apply/inference, public financial publication, design approval, or tracker enrollment is authorized. Reserved decisions **OD-01–OD-13** remain open.

## What We're Building

Plan a phased OpenRouter provider onboarding for the hosted Soleur OpenCode sandbox under Epic #13980:

1. **PR B — flag-off synthetic increment (CTO recommendation pending OD-01).** Prove the reuse boundary with synthesized fixtures only; no operative customer-authorization writer, customer UI, real credential, or production validation.
2. **PR C — shared production enablement (HOLD).** Finish the shared OpenCode customer-production prerequisites independently of OpenRouter, including W42/migration 207 and W44-owned migrations.
3. **PR D — customer BYOK production delta (unapproved).** After every shared and provider gate passes, add one fixed-model OpenRouter route using a customer’s own OpenRouter API key and the customer UI consolidated here. Reuse the existing encrypted key storage, lease evidence, credential deny census, egress resolver, and route-decision audit framework through the sole broker.
4. **D9 → D10-RQ → D10-IMP — Soleur-paid Model 1 (CTO recommendation pending OD-03).** D9 is architecture/estimate only; D10-RQ is separately authorized recovery qualification; D10-IMP is later implementation/managed enablement. No D10-IMP file list or numeric estimate is authorized here, and actual recovery proof and managed processing require separate approval.

The operator selected **phase both** on 2026-12-18. This is a planning exception to the Segment B soft freeze; it does not authorize implementation, customer data, real/test credentials, or production enablement. The CTO-recommended PR B/C/D and D9/D10-RQ/D10-IMP boundaries remain subject to OD-01/OD-03 and every recorded gate.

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

1. **Phase both:** PR B–D are the synthetic increment, shared enablement, and customer BYOK delta; D9/D10-RQ/D10-IMP are separately estimated Soleur-paid Model 1 stages. Rationale: operator-selected scope on 2026-12-18, with CTO-recommended boundaries still pending OD-01/OD-03.
2. **Reuse before building:** use the existing `api_keys` custody and lease evidence, one Connected Services write path, the OpenCode launcher, route resolver, egress controls, translator/dispatch persistence, and audit events. No parallel custody, routing, gauntlet, or observability platform; CTO T26–T39’s sole broker, separate cap ledger, canonical binding, local outbox, and independent dead-man path are explicit exceptions.
3. **One fixed model, no marketplace:** the operator selected `mistralai/mistral-5-flash` only as a PR B candidate on 2026-12-18, subject to compatibility, legal, and cost verification; it is not an approved hosted route. CTO found zero occurrences in the complete v2.5.1 snapshot and requires an explicit, server-owned, versioned model-config writer with binding provenance; no binary bump is approved now. Actual inference and response identity must pass after CLO authorization. No silent model substitution.
4. **No real keys or customer data during qualification:** synthetic/decoy evidence only until every applicable register, credential, sandbox, residency, cap, and legal gate passes. CLO authorization precedes any real or test credential.
5. **Production credential shape is sole-broker-led:** CTO T26/T37/T41 requires the six-export `opencode.broker.v1` loopback Unix-socket contract/client/sidecar with broker-only validation/decryption and exact upstream identity/egress; T38 requires a separate atomic per-model-request cap ledger and T29 exposure-preserving settlement. Env shape is synthetic-only; per-run checks, customer limits, direct endpoint-unasserted traffic, automatic upstream retries, and credential delivery into OpenCode are insufficient or prohibited.
6. **Legal runs in parallel but remains a hard gate:** CLO ruled on 2026-12-19 that customer-direct billing does not remove Jikigai from hosted BYOK processing. Written role/lifecycle permission, explicit customer authorization, and current executed instruments are required before any real or test credential. Model 1 requires separate written OpenRouter and Mistral reseller/commercial permission and architecture-specific terms.
7. **Estimates separate engineering, internal compliance, and external waiting:** vendor silence is not engineering effort; internal legal/documentation work is real effort and is not hidden in the software estimate.
8. **Value-focused UI with required notices:** no public provider picker, hero/pricing claim, marketplace, or silent/dynamic routing. Required factual model, custody, region, cap, availability, and model-change notices remain visible; operator explicitly rejected invisible-everywhere for the current plan.

| Decision | Rationale |
|---|---|
| Visual design | Operator approved only the original 11-screen Solar Forge / dark-gold **direction** on 2026-12-18. The original source/screenshots and the delta committed at `5f3d3cf0b92c5095f52a24e98215f984be417f95` (SHA-256 `824033d4fa434c3b8946acec0209dfadfd000e0929a6a10747880786a5cd5b2a`, 11 frames/PNGs) are **historical/non-normative/do-not-implement**; bytes are preserved and old measurements do not certify WCAG. UX found the delta non-approvable. Revision awaits OD-02–OD-05 and CLO wording, regenerated artifacts/hashes, operator/CPO review, and independent browser verification. Verification: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.md` |

## Effort and Cost Model

Token usage pricing is excluded at the operator’s request. CTO T25 withdrew every numeric component range as a confirmed estimate. The table is **withdrawn history only**; PR B–D are each **UNESTIMATED** and no revised numeric range is approved.

| Scope | Withdrawn historical hypothesis | Current status |
|---|---:|---|
| Flag-off synthetic prototype | **2–3 engineering days** | **UNESTIMATED** |
| OpenRouter BYOK increment after shared enablement | **3–5 engineering days** | **UNESTIMATED** |
| Best-case BYOK code/config/CI only | **1–3 engineering days** | Withdrawn; CTO T3 requires production broker/proxy and env shape is synthetic-only |
| Shared OpenCode production residual | **5–10 engineering days** | **UNESTIMATED**; full #9773 remains weeks-scale if required |
| Unique-package BYOK engineering, PR B–D | **10–18 engineering days** | **Withdrawn by CTO T25**; earlier 8–15 is also history only |
| BYOK legal/compliance | **3–6 internal person-days** plus review | Withdrawn / UNESTIMATED; separate estimate required (WBS v2.2 D4 / Model 1 Legal) |
| Model 1 legal/compliance | **6–12 internal person-days** plus specialist review | Withdrawn / UNESTIMATED; separate estimate required (WBS v2.2 D4 / Model 1 Legal) |
| OpenCode binary bump, if required | **+1–3 engineering days** | Withdrawn; no bump is approved and any later work needs a fresh estimate |

CTO T25 requires an owner and unique work package for every capability and acceptance criterion, classified as existing unchanged, reuse with adaptation, net-new, or external dependency. Estimate adaptation, integration, threat modeling, migrations, positive/negative tests, telemetry, operational evidence, and documentation; count shared suites once and later phases only their deltas; sum unique packages for engineering person-days and derive elapsed schedule from the critical path. Recalibrate from PR B actuals and after any binary, model, package, host, or recovery-scope change. Never convert file count directly to days. Design, review, QA/accessibility/browser verification, internal compliance, external waiting, full #9773, triggered requalification, and production rollout evidence are separate estimates; external waiting is elapsed time, not engineering effort.

Draft WBS v2.1 evidence in `knowledge-base/project/specs/feat-openrouter-hosted-opencode/wbs-estimate.md` computes **99–190 engineering person-days**. Separate rows remain distinct: D1 design 3–5, D2 review 3–5, D3 QA/accessibility/browser 4–7, D4 internal legal/compliance 5–9, D5 rollout evidence 5–10 (D1–D5 subtotal 20–36), and D9 Phase 4 architecture 5–10 person-days. Their **25–46 arithmetic checksum** is not a unified schedule or approved estimate; D6 external waiting, D7 full #9773, D8 requalification, and D10 Model 1 implementation remain UNESTIMATED. CTO/CFO review is pending and no figure changes the UNESTIMATED status. **[SUPERSEDED by the final 2026-12-20 addendum: CFO rejected v2.1 as a complete estimate; CTO withdrew 99–190, its phase sums, and 25–46. WBS v2.2 has 45 packages/38 acceptance IDs and no replacement total.]**

Earlier rough external-counsel allowances (**US$500–2,500** BYOK and **US$3k–10k+** Model 1) are historical budgeting context, not quotes or approval. The operator subsequently set **US$0 external-counsel spending for now**. D9 requires a fresh architecture and D10-RQ/D10-IMP estimates after the Connect/control-plane, recovery, cap, and credential-delivery options are compared; the BYOK increment must not be reused as a Model 1 estimate. Actual one-time-key recovery proof belongs to separately authorized D10-RQ. D10-IMP requires D9 approval, D10-RQ PASS, BYOK evidence/incident review, written commercial terms, Gate A, a separate production envelope, and explicit operator/CPO/CTO/CLO/CFO approval.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

The merged framework is substantial but no provider is production-enabled. CTO T1–T8/T26–T39 and final T41/T42/W44/W45 addenda require hosted-OpenCode-only credential use with an independent legacy deny census, explicit config writer/RFC 8785 canonical binding provenance, the six-export `opencode.broker.v1` Unix-socket broker and separate atomic cap ledger, authoritative tenancy/budget/residency/usage writers, safe versioned lifecycle, W44-owned additive migrations, measured sandbox evidence, default-zero tenant budgets, three-ordering host-local outbox, W17/W10/W18 measurement ownership, and W41 reuse-with-adaptation with exactly one synthetic producer and thin clients, report-only strict proof that never drains rotation, conditional Connect architecture options, and a measured task basket with no automatic upstream retry. IaC T23/T24 additionally requires coherent-image plus gated web-2 replacement and D9 recovery/custody options within the exact DS-09 no-implementation-map boundary, with separately authorized D10-RQ proof. Production flags and credential paths remain off; all earlier totals are withdrawn, so every phase remains UNESTIMATED while WBS v2.2 awaits quantity-based CTO/CFO review.

### Product

Segment B’s current default is Soleur-paid managed execution with founder caps; BYOK is a conditional exception. The phased scope preserves that direction while creating an evidence-producing first increment. Operator chose value-focused UI with required factual notices, no provider marketplace, and no silent/dynamic model substitution. The detailed T40 BYOK versus Model 1 visibility/authorization matrix remains pending **OD-02**. The original and committed delta are historical/non-normative/do-not-implement; UX found the delta non-approvable and CPO/user-impact sign-off is withheld. Earlier default-OpenRouter, Soleur-paid usage-fee, invisible-everywhere, and dynamic-routing ideas remain future challenges only.

### Legal

CLO ruling, 2026-12-19 plus the 2026-12-20 L2 addendum; draft legal posture requiring professional review, not legal advice. Customer-direct BYOK does **not** avoid Jikigai processing. Production validation/decryption occurs only through the sole broker before/after the required grant, tenancy, binding, and cap checks; OpenCode receives only the placeholder and authenticated metadata/capabilities through the reviewed broker socket channel, never a decrypted key, and the old five-minute/env-proxy lease wording is comparison history only. `api_key_versions` is the sole new ciphertext/version authority and `api_keys` only a time-bounded projection. Avoidable defects block rollout; only narrow measured broker-confined, non-tenant-reachable, non-persisted residue with no feasible remediation may receive time-bounded written acceptance. Written role/lifecycle permission, explicit customer authorization, and current account-specific DPA/EU/transfer instruments are blocked gates before any real or test credential. Model 1 is also blocked pending written OpenRouter and Mistral reseller/commercial permission and executed architecture-specific customer/recharge terms. OpenRouter’s EU endpoint does not by itself regionalize account, billing, security, upstream, or all operational records. See `decision-challenges.md` §CLO Rulings and final addenda.

### Operations

Provider onboarding is small only after shared prerequisites are ready. COO/IaC review requires fresh-boot SHA/mode/owner proof, strict probes, parity/mutation/affected-path guards, coherent image release, and gated web-2 replacement with boot evidence and honest downtime/rollback. CTO T23/T35/T41 holds apply until the strict post-apply proof loop and host identity/readiness checks are wired and mutation-tested, then pass report-only on at least one real deploy before a separate later blocking promotion; report-only proof never itself drains rotation, and best-effort trails, skipped exit 0, same-deploy promotion, and AP-024 waivers are insufficient. Do not extend web-2 hot delivery or use manual SSH/dashboard provisioning. D9 compares initial Connect management-key automation and one-time-key recovery options only within the exact DS-09 no-implementation-map boundary; actual recovery proof belongs to separately authorized D10-RQ and failure blocks D10-IMP. External register/DPA confirmation and shared blockers are not OpenRouter-only engineering.

## Capability Gaps

- **No server-gated OpenRouter provider write path or production route:** `apps/web-platform/app/api/services/route.ts` §POST/DELETE; `apps/web-platform/server/opencode-route-config.ts` §`OPENCODE_PRODUCTION_ROUTE_ROWS`.
- **No production broker shape or customer-data qualification:** CTO T26/T37 requires one net-new sole inference broker and T38 a separate per-request cap ledger; env shape is synthetic-only and direct upstream egress must be denied. `apps/web-platform/server/opencode-route-config.ts` §`collectOpencodeRouteBlockers`; `apps/web-platform/test/opencode-credential-gauntlet.test.ts`.
- **Shared config/provenance, dispatch, and evidence remain incomplete:** `apps/web-platform/server/agent-engine-contract.ts`; `apps/web-platform/server/agent-engine-reviewed-definitions.ts`; `apps/web-platform/server/opencode-egress-evidence.ts`; ADR-349 §Decision 4.
- **Model 1 Connect/control-plane architecture and one-time-key recovery are unproven:** decision register §CTO T7 and §IaC T24; ADR-030 §2026-12-14 addendum; PR #14216 §Blocked residuals.
- **No OpenRouter legal/register cell or current executed instrument stack:** `knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`; `docs/legal/sub-processors.md`.

## Open Questions

### Operator / domain decisions

- How will operator/CPO/CFO/CLO disposition **OD-01–OD-13**, including the PR B allowlist, T40 offering/billing/custody/visibility, D9/D10-RQ/D10-IMP, support/cohort, demand evidence, roadmap/#14404 priority, public-claim remediation, independent actors/recipient, budget authority, branch history, retention/contraction, and D5 production envelope? Operator terms do not clear these holds.
- What standard-versus-custom OpenRouter terms are required under the operator’s US$0-for-now external-counsel budget, and when must that budget be revisited?
- D10-IMP starts only after D9 approval, separately authorized D10-RQ PASS, BYOK evidence/incident review, fresh estimates, written commercial terms, Gate A, a separate production envelope, and explicit operator/CPO/CTO/CLO/CFO approval; BYOK evidence does not automatically start it.

### Evidence and planning decisions

- Can the explicit config writer and pinned image prove actual response model/endpoint, exactly one attempt, tools/reasoning/streaming/usage, and CLO L1 license/ZDR/commercial requirements after authorization? Missing evidence requires candidate rejection and new operator approval.
- Can the complete measured sandbox matrix satisfy CTO T4, or is full #9773 mandatory? Any failure or stale evidence selects full #9773.
- Can web-2 replacement meet the required boot/probe/rollback evidence with acceptable measured downtime, including report-only strict-proof PASS before separate blocking promotion? Can the D9-compared Connect one-time-key recovery options produce a separately authorized D10-RQ design that survives all required failure injections? D9 itself executes no recovery or provisioning.
- What PR B/PR C actuals and review findings require quantity-based recalibration of WBS v2.2 before any later phase is authorized? No replacement numeric range is approved, so every phase remains UNESTIMATED pending CTO/CFO review.
- After OD-02–OD-05 and CLO wording are settled, can a revised delta and T40 matrix receive operator/CPO approval and independent browser accessibility/flow verification, and can the dedicated DPA/CWV probes and tracker enrollment be completed and dry-run? The original and current delta are historical/non-normative/do-not-implement and non-approvable; all 11 existing frames require separate revision, with frame 12, variant-PNG count, and density reserved under OD-04.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Session Errors

- The initial 8–15-day figure was incorrectly presented as OpenRouter-only work. After the explicit 2–3-day synthetic package was added, the provisional unique-package PR B–D range became **10–18 days**; CTO T25 later withdrew that envelope and every component range, so all are history only.
- The 1–3-day BYOK figure is a nested best-case code/config/CI subset, not the full production delta; the reconciled production increment was 3–5 days before CTO T3 required a production broker and T25 withdrew the range.
- “Legal = zero engineering” was too broad. External vendor waiting is zero engineering, but internal legal/compliance analysis and documentation are separate real effort.
- Domain review found that review/QA/design/requalification work was not estimated. The 10–18-day range named those exclusions before CTO T25 withdrew it; separate ownership and estimation remain required.
- CLO’s 2026-12-19 ruling withdrew the earlier assumption that customer-direct billing avoids Jikigai processing; all legal/disclosure artifacts must use the hosted-BYOK role wording in `decision-challenges.md`.

## Final Coordinated Review Addendum — 2026-12-20

This addendum controls over conflicting earlier brainstorm text; it does not authorize implementation or any production/credential/customer-data/publication/enrollment action.

- **Scope:** CTO T43–T47 and OD-01/OD-03 technical splits fix PR B = W01–W06 synthetic work (with T46 pure-leaf `rolloutHidden`/`CONNECTED_SERVICES_UI_PROVIDERS` guard keeping `/dashboard/settings/services` visibly unchanged), PR C = W42 + topological migrations 207–211 + shared production contracts, PR D = customer UI + provider production delta, and D9 → separately authorized D10-RQ recovery qualification (which gates D10-IMP implementation per T24/OD-03-tech) → D10-IMP. Operator/CPO ratification of the exception and scope authorization remain pending narrowed **OD-01/OD-03**. D9 uses exactly “D9 architecture/options comparison and D10-RQ/D10-IMP estimation inputs and assumptions only; no implementation map, implementation paths, provisioning, credentials, customer data, commercial qualification, or authorized file list.” D10-IMP also requires D9 approval, D10-RQ PASS, BYOK evidence/incident review, written commercial terms, Gate A, a separate production envelope, and explicit operator/CPO/CTO/CLO/CFO approval.
- **Technical contract:** production asserts `credential_validation` before any raw-body read, requires a distinct current customer inference instruction before atomic ACTIVE promotion and version-bound `inference` grant, and requires separate `credential_lifecycle` for credential-bearing administration or excludes it for direct customer administration; local `safe_lifecycle` remains independent. Identity uses distinct `credentialId`/`credentialVersion`/`encryptionEnvelopeVersion`/`contentScopeId`; per CTO T44, `api_key_versions` is the sole store for OpenRouter credentials with no `public.api_keys` projection (`api_keys_provider_check` stays at 16); per CTO T45, automated server-side rollback of stored prior keys is disabled while `credential_lifecycle` is excluded (superseded ciphertext NULLed on promotion; 15m/24h candidate TTLs + single-live-candidate supersession). Per CTO T43, the six-export `opencode.broker.v1` contract/client/sidecar runs inside sibling container `soleur-opencode-broker` (`UID/GID 1002:1002`, dedicated `OPENCODE_BROKER_ENCRYPTION_KEY` never in `soleur-web-platform`) with a rootless supervisor forking a fresh OS worker per operation/attempt over length-prefixed binary UDS framing, built via `build-opencode-broker-bundles.mjs`. Only the absolute-path pinned native `session.http.request` plugin bridges to the broker using custom provider `soleur-openrouter` and `soleur-broker-placeholder-v1` (with `OPENROUTER_API_KEY` omitted and `OPENCODE_DISABLE_MODELS_FETCH=1`); OpenCode receives authenticated metadata/capabilities only through that broker socket channel. Strict RFC 8785 binding, seven express-purpose content boundaries with fresh membership/role, canonical CFO cap arithmetic (`A` exposure, `A−R` within `A`, headroom `R−A`; `A+(A−R)` forbidden), no automatic upstream retries, three host-local outbox orderings, W17/W10/W18 measurement split, W09 sole financial usage with W19 non-financial projection (`append_agent_engine_event_v2`), W41 reuse-with-adaptation with exactly one synthetic producer and thin clients, W44-owned required topologically ordered migration mechanisms (`207` lifecycle → `208` residency → `209` authorization → `210` binding/events v2 → `211` cap ledger, T47a) with only filenames/ordinals provisional, and future-only `W45-NNNN` with no PR C/PR D share or hours are required. Report-only proof never itself drains rotation.
- **Legal/commercial:** CLO L1–L4 remain BLOCKED. The L2 addendum supersedes raw-key delivery and avoidable-residual acceptance. Avoidable defects block rollout; only measured broker-confined, non-tenant-reachable, non-persisted residue with no feasible remediation may receive narrow time-bounded written acceptance. BYOK customers pay OpenRouter directly for all usage, including dispatched/in-flight and late-reported usage and resulting overage; “stop new requests” is not “maximum final spend.” External-counsel spending is US$0 for now.
- **Estimate:** CFO rejected WBS v2.1 as a complete estimate while confirming its arithmetic. CTO withdrew **99–190**, its phase sums, and **25–46**. WBS v2.2 has **45 packages and 38 acceptance IDs**, quantity inputs, and PR-specific actual recalibration, with only **W02/W05/W22** retaining bounded low-confidence labels, **42 UNESTIMATED rows**, and **no replacement numeric total**. One append-only `evidence/actuals.md` starts in PR B; PR C/PR D have no W45 rows or hours, continuing W18 uses §Ongoing operations, and future authorized W45 uses `W45-NNNN/<authorized-phase>/<window>` only. Public financial-claim remediation is separate reserved **OD-08**.
- **Design/review:** the original baseline and current delta `.pen`/PNGs are historical/non-normative/do-not-implement; bytes/hashes are preserved and UX found the delta non-approvable. All 11 existing frames require separate revision after OD-02–OD-05 and CLO wording; frame 12, variant-PNG count, and density remain OD-04 decisions. CPO and user-impact sign-off are withheld. A fresh 12-seat independent full-panel re-review (including an independent `typescript-reviewer`, `code-simplicity-reviewer`, `architecture-strategist`, `security-sentinel`, `data-integrity-guardian`/`data-migration-expert`, `observability-coverage-reviewer`/`spec-flow-analyzer`, `user-impact-reviewer`, `cto`, `cfo`, `clo`, `cpo`, and `ux-design-lead`) completed against pushed HEAD `7a726e4a9cf980f1debefc61544ec5c3a2027174`; all mechanical findings and binding CTO rulings `T43`–`T47` + `OD-01/03/11` technical splits are propagated in this revision.
- **Current heads and validation:** historical pushed head `0e1cd7e403` had 11 completed runs (8 successes + 2 expected draft/CLA failures + CodeQL success). Prior pushed head `7a726e4a9cf980f1debefc61544ec5c3a2027174` had 11 completed runs (8 successes + 2 expected draft/CLA failures + 1 `secret-scan` `lint-fixture-content` failure on learning entry `[48]`, fixed here). The updated plan-map/provenance counts, local mechanical gates (including `lint-fixture-content.mjs`, direct `markdownlint`, `technical-ruling-gate.sh`, `lint-infra-no-human-steps.py`, and `gitleaks`), and fresh migration probe (180 origin refs/highest 206/no 207–211 claims) are recorded in `review-consolidation-2026-12-20.md` §8. `tasks.md` is absent; no history rewrite, CLA signature, design revision, tracker enrollment, publication, or `work` has occurred.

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
