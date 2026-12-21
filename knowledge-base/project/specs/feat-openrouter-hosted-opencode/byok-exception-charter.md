---
date: 2026-12-19
branch: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
status: operator-terms-approved-conditional-production-blocked
---

# Customer-BYOK Exception Charter — hosted OpenCode

## Status and Authority

The operator approved the conditional terms below on 2026-12-19. This is **not production or implementation authorization**. The named Segment B soft-freeze exception covers phased planning only; any implementation requires separate scope and production authorization. It does not waive Legal Gate A, CPO/CLO/CTO/CFO holds, credential gates, customer-data gates, or any production control.

Soleur-paid Model 1 remains the Segment B commercial default. Customer BYOK is a time-boxed exception, not a silent change to that model. Shared OpenCode production residuals are tracked as in-flight cleanup and are not reclassified as OpenRouter-only work.

The operator’s conditional charter names **CPO accountable owner, CTO technical co-owner, high-priority named exception**. Actual `roadmap.md` recording and #14404 priority/domain alignment (issue #14404 currently carries `priority/p2-medium` and `domain/engineering`) remain reserved decision **OD-07** and require the specified operator/CPO disposition; this charter does not edit `roadmap.md` or change issue labels.

## Decision Rights

| Decision | Owner | Current state |
|---|---|---|
| Exception cohort, duration, commercial terms, support, and renewal | Operator | Conditional terms approved 2026-12-19; production remains blocked |
| Technical controls and production envelope | CTO | T1–T8/T25/T26–T39, final T41/T42/W44/W45 addenda, binding T43–T47 & OD-01/03/11 technical splits, and owner/joint ARCH/DS rulings recorded; every production flag and credential path remains off; production envelope OD-13 remains open |
| Product scope and brand disclosure | CPO | Earlier conditional GO is not effective at this head; shared enablement HOLD; customer BYOK and Model 1 not approved; OD-01–OD-13 and T40/design decisions remain open |
| Custody, customer authorization, DPA/EU terms, and legal risk | CLO and operator | L1–L4 ruled BLOCKED; real/test credentials, customer data, EU-enabled routing, and Model 1 remain blocked |
| Cap promise, overage allocation, and commercial treatment | Operator and CFO | Operator terms approved; CFO review is still required before customer-facing publication |
| Roadmap owner and priority | Operator and CPO | Conditional owner/co-owner/high-priority terms recorded; actual roadmap entry and #14404 priority (`priority/p2-medium`) and domain (`domain/engineering`) label alignment remain OD-07 |
| External-counsel spending | Operator | **US$0 for now**; custom terms may remain blocked pending a separate budget decision |

## Operator-Approved Conditional Terms

1. **Cohort:** up to three explicitly named Segment B design partners, each with written customer authorization. No general availability, no unnamed tenant, and no EU-enabled routing. Synthetic identities only until every production gate passes.
2. **Duration:** 30 days from the first authorized customer-production enablement, with a day-14 evidence review and automatic exit on day 30 unless the operator and CPO approve a written renewal. Planning and flag-off synthetic work do not start this clock.
3. **Commercial treatment:** the customer pays OpenRouter directly under its own account and terms. Soleur does not recharge inference, transfer credits, resell API access, or represent this exception as managed Model 1. Any Soleur platform fee is separate and is not implied by this charter.
4. **Cap ownership:** CTO T3/T5/T41 requires the sole `opencode.broker.v1` broker with a Soleur-owned, default-zero, explicit per-tenant budget and atomic estimated-cost reservation before every new model request. Customer OpenRouter limits are additional guardrails, not the authoritative Soleur cap. Env-shaped delivery remains synthetic-only; direct `validateToken` and every validation fallback are prohibited.
5. **Cap wording:** “stop new requests,” never “maximum final spend.” Already-dispatched work may finish, usage may arrive late, and provider revocation propagation up to 300 seconds is a target rather than a guarantee. Settled spend, in-flight estimated exposure, unavailable cost, actual reset timestamp or `UNKNOWN`, and possible excluded fees must be distinguishable. For reserved R and known actual A, A<R settles A and releases only verified R−A; A=R settles A and releases zero; and A>R retains actual exposure A, releases zero, records A−R only as the above-reservation component **within A, not additional exposure**, and records headroom R−A = −(A−R), while blocking future requests for the affected tenant. `A+(A−R)` is forbidden; for R=5,A=8, exposure=8, component=3, headroom=-3, not 11. Unknown pre-dispatch estimates deny without a hold; unknown post-dispatch actuals retain exposure for reconciliation. Automatic upstream retries are denied and `attempts>1` is a mismatch.
6. **Overage allocation:** the customer pays all OpenRouter usage, including dispatched/in-flight and late-reported usage and any resulting overage. No maximum-spend, included-usage, refund, or Soleur-absorbed-overage promise is made. CFO and customer-terms review remain required before publication.
7. **Support:** use the existing Segment B support and incident channels; no new SLA is created. The support owner, response target/template, start clock/timezone, escalation/update cadence, and customer communication remain subject to **OD-05** and CPO approval.
8. **Offboarding:** target completed local/provider offboarding within five business days; this is a target, not an SLA. Stop new requests, withdraw the current grant and invalidate local metadata leases/capabilities, disable dependent runs, and administer the provider key only with separate `credential_lifecycle` authorization; absent that scope, the provider operation is excluded with `credential_lifecycle_required` and the customer administers it directly. Local non-credential `safe_lifecycle` remains independent. Per CTO T44, `api_key_versions` is the sole store for OpenRouter credentials with no `public.api_keys` projection; per CTO T45, automated server-side rollback of stored previous keys is disabled while `credential_lifecycle` is excluded (superseded ciphertext is NULLed on promotion; reversion uses fresh rotation; unpromoted `CANDIDATE_UNVALIDATED`/`STORED_INACTIVE` rows expire at 15 min / 24 h with ciphertext NULLed). Observe authorized propagation, then delete authoritative `api_key_versions` ciphertext/metadata only under the approved retention policy. Original dispatched attempts settle/reconcile under their original tuple and immutable tombstone/original-row proof. Local deletion is never reported as provider revocation; version-row/local/provider/lease/in-flight/backup/residue states are independently `confirmed`, `partial`, or `unknown` by authoritative read-back, and failed or unknown operations never report success. Retention/contraction remains **OD-12**.
9. **Visibility:** use value-focused UI without a provider marketplace or promotional provider campaign. Required factual model, custody, region, cap, availability, and model-change notices remain visible. No silent provider/model substitution or dynamic routing is authorized.
10. **External counsel:** US$0 external-counsel spending for now. This is a budget decision, not a legal approval or a conclusion that review is unnecessary.

## Evidence Rules

- Real/test credentials and customer data remain disabled until every applicable technical, legal, product, finance, and deployment gate passes independently. CLO authorization precedes any real or test credential qualification.
- Synthetic fixtures use synthesized identities and decoy credentials only. Written vendor responses are committed only when genuine; no response, approval, compatibility, residency, ZDR, or cost evidence may be fabricated.
- Qualification binds the exact OpenCode binary and digest, explicit versioned model-config digest, model selector and canonical response model, upstream endpoint/region, provider package, route/register/policy/config schema versions, fixtures, and approvals.
- Evidence distinguishes synthetic qualification, real-sandbox decoy qualification, and customer-data qualification. Passing one does not imply the others.
- The production `opencode.broker.v1` broker synchronously verifies the current grant, complete actor/credential/content tuple, fresh workspace membership/role, key state, binary/config digest, exact model/endpoint, register/policy versions, atomic cap reservation, and egress host before inference decryption or upstream transmission. Candidate validation uses `validateOpencodeCredential` through the same sole broker with only the supplied raw key and exact validation endpoint, with **no inference cap reservation, stored-credential decryption, ACTIVE requirement, promoted config, or workspace content**. Non-active storage follows validation; locked ACTIVE promotion occurs only after a distinct current customer inference instruction and atomically issues the version-bound `inference` grant/receipt. Direct `validateToken` and every fallback are prohibited. Exact exports are `validateOpencodeCredential`, `reserveOpencodeRequest`, `executeOpencodeRequest`, `settleOpencodeRequest`, `readOpencodeAttempt`, and `executeOpencodeProviderOperation` over a loopback-only Unix socket with OS peer credentials, operation/attempt paths, and a per-attempt capability. Contract owns codec, client owns transport, sidecar owns orchestration/decryption/upstream I/O/cap calls, and root is wiring only; a separate OS sidecar process per validation/provider operation and per inference attempt runs under dedicated `soleur-broker` UID/GID. OpenCode receives only `soleur-broker-placeholder-v1` and authenticated metadata/capabilities through the reviewed broker socket channel, never a decrypted key. No environment, saved-account, integration, other-plugin, direct-SDK, network-proxy, WebSocket, or alternate-credential path bypasses it.
- Route, lease, broker, launcher, egress, process-exit, cap, usage/cost, and in-surface events use safe key references and reviewed domain-separated pseudonymization. Raw credentials, prompt/content payloads, and raw tenant/workspace/conversation/routine/run identifiers are not telemetry fields.
- Missing or unavailable price, tokens, or cost is `UNKNOWN`, never zero. Pre-dispatch unknown estimate denies before hold/decryption/dispatch; post-dispatch unknown actual retains `DISPATCHED` exposure in `RECONCILIATION_REQUIRED` and blocks only future requests for the affected tenant. Route ALLOW is not run success. Mandatory telemetry uses a host-local durable outbox with synchronous file+directory fsync and distinct pre-reservation, dispatch-intent, and post-dispatch ordering; append/sink failure preserves exposure and stops subsequent new requests for the affected tenant while safe reconciliation/cancel/erase continues.
- Cap evidence includes atomic cross-instance reservation, below/equal/above-reservation arithmetic, explicit reported zero, unknown estimate/actual, identical duplicates and conflicting payloads, idempotent settlement/reconciliation, late usage, in-flight completion, multiple app instances, failed rotation/deletion, logout, and provider propagation up to 300 seconds as a target. No automatic upstream retry is permitted; local read-back/settlement retry uses the original idempotency key.
- Production telemetry adapts the existing Better Stack/Sentry surfaces with a WARN/ERROR marker that survives filtering and Sentry failure mirroring. W17 owns local outbox enforcement/limit versioning, W10 independently measures database and host-device capacity, and W18 measures only external sinks. W41 is reuse-with-adaptation for scheduler/helper patterns plus net-new producer/verdict components, with exactly one synthetic producer `emitOpencodeTelemetrySyntheticHeartbeat` through `POST /api/internal/opencode-telemetry-synthetic` and thin shell/GHA clients; same-chain events cannot prove themselves. Independent reader/verdict, proposed Resend recipient, GitHub acknowledgement, people, credentials, and blast radius remain **OD-09** and are not authorized by this charter; nothing is armed, and any known-bad alert must be received and acknowledged through the separately authorized path before enablement.
- **Demand evidence (`OD-06`):** Technical BYOK qualification does not prove commercial demand, willingness-to-pay, or Segment B unit economics. Before PR C/PR D customer-facing implementation and as part of the day-14 / exit evidence objective, operator + CPO (with CFO input) must disposition **OD-06**: feature hypothesis, named Segment B cohort, measurable evidence metrics, stop/scale criteria, and explicit mapping to `roadmap.md` rows `4.4`/`4.5` and `business-validation.md` Gate 4.
- Any confirmed cross-tenant access, credential disclosure, unapproved egress, unapproved model/provider substitution, or misleading customer status claim stops rollout immediately.

## Exit Triggers

The exception exits automatically or enters an immediate hold on any of these:

- expiry or non-renewal of the approved duration;
- withdrawal of customer authorization or any required legal instrument;
- a candidate license, ZDR, custody, residency, or commercial-term change that invalidates the approved evidence;
- any credential, cross-tenant, residency, egress, model-substitution, or cap-control incident;
- missing or untrustworthy cap, usage, dispatch, or in-surface telemetry;
- a binary, package, model, endpoint, policy, config, or schema change without requalification;
- operator/CPO decision that the `OD-06` demand-evidence objective is met, failed its stop criteria, or the exception is no longer justified;
- Model 1 becoming independently approved and ready to replace the exception cohort.

## Model 1 Start Trigger

BYOK evidence does **not** automatically start Model 1. The operator approved an **evidence + new approval** trigger. The CTO-recommended **D9 design → separately authorized D10-RQ recovery qualification → D10-IMP implementation/managed enablement** boundary remains subject to **OD-03**. D9 uses exactly “D9 architecture/options comparison and D10-RQ/D10-IMP estimation inputs and assumptions only; no implementation map, implementation paths, provisioning, credentials, customer data, commercial qualification, or authorized file list.” Exact files or implementation steps leave DS-09 open and require OD-03 scope disposition, a fresh estimate, and re-review. D10-IMP requires separate operator authorization after all of the following exist:

1. a reviewed BYOK technical, commercial (`OD-06` demand-evidence / unit-economics), and incident report, including actual effort and unresolved residuals;
2. D9 approval limited to the exact architecture/options and estimation-input boundary above, comparing Connect customer-organization and protected provisioning control-plane options with independent attribution, revocation, rotation, broker-delivered credential metadata/capabilities, cap enforcement, and purpose-separated management/inference custody, or a new explicit CTO/CLO ruling if those options cannot satisfy legal/control-plane requirements;
3. separately authorized D10-RQ PASS using only the exact authorized test organization/credential and synthetic content, proving vendor-supported one-time-key replay/replacement recovery and failure injection without duplicate/stranded organizations;
4. a fresh D10-RQ/D10-IMP engineering estimate that includes initial management-key automation, failure-injection recovery evidence, review, qualification, requalification, observability, immutable replacement, and rollout work;
5. written OpenRouter/Mistral commercial and reseller permission, Connect entitlement, executed customer/end-customer terms, current DPA/EU instruments, and Gate A approval;
6. a separate production envelope and explicit operator, CPO, CTO, CLO, and CFO approval for the exact managed service, customer recharge, support, liability, tax, and offboarding terms.

No management or inference key may enter ordinary Terraform state, tenant runtimes, logs, or argv. There is no automatic fallback to ordinary workspaces or another key store.

## Future Direction Challenges — Not Current Scope

On 2026-12-19 the operator floated OpenCode/OpenRouter as a default instead of Claude Code, Soleur-paid OpenRouter with a customer usage fee, invisible provider/model details, and dynamic providers/models by department or workflow. After explicit clarification, the operator chose to **keep the current phased plan** and use **value-focused UI with required notices**. Those earlier ideas remain recorded in `decision-challenges.md` T19–T21 as future challenges only.

They do not change the current fixed-model candidate, customer-direct BYOK terms, or no-silent-substitution controls. Any future managed-default or dynamic-routing proposal requires a new scope decision, CTO architecture ruling, CPO brand review, CLO commercial/disclosure review, CFO funding review, per-model qualification, and a fresh estimate.

## Approval Record

| Role | Decision | Date / evidence |
|---|---|---|
| Operator | Conditional cohort, duration, commercial treatment, cap/overage, support/offboarding, visibility, roadmap owner/priority, Model 1 trigger, and US$0 counsel budget approved | 2026-12-19; production not authorized |
| CPO | Exception-charter sign-off pending; earlier conditional GO is not effective at this head | Shared enablement HOLD; BYOK/Model 1 not approved; OD-01–OD-13 and design/T40 decisions open |
| CTO | T1–T8/T25/T26–T39, final T41/T42/W44/W45 addenda, and owner/joint ARCH/DS rulings recorded; sole `opencode.broker.v1` contract/client/sidecar, native pinned plugin, explicit config writer, measured sandbox evidence, host-local outbox/independent telemetry, and conditional Connect architecture options selected | Production flags and credential paths off; technical HOLDs and OD-13 production envelope open |
| CLO | L1–L4 ruled BLOCKED; L2 addendum supersedes raw-key delivery and avoidable-residual acceptance; current executed instruments and written permissions not found | Real/test credentials, customer data, EU routing, public legal/financial wording, and Model 1 blocked |
| CFO | WBS v2.1 arithmetic confirmed but rejected as a complete estimate; CTO withdrew all totals; WBS v2.2 has 45 packages/38 acceptance IDs, only W02/W05/W22 retained low-confidence labels, 42 UNESTIMATED rows, and no replacement total | Review of canonical cap arithmetic, overage allocation, commercial treatment, hot-path ledger sizing, quantity-based effort model, and OD-08/OD-10 remains pending; no customer financial promise may be published yet |
| UX / user impact | Current delta found non-approvable; original and current artifacts are historical/non-normative/do-not-implement | Separate revision of all 11 existing frames and independent browser/accessibility/user-impact review withheld pending OD-02–OD-05 and CLO wording; frame 12, variant-PNG count, and density remain OD-04 decisions |
