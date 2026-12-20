---
date: 2026-12-19
branch: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
status: operator-terms-approved-conditional-production-blocked
---

# Customer-BYOK Exception Charter — hosted OpenCode

## Status and Authority

The operator approved the conditional terms below on 2026-12-19. This is **not production authorization**. The named Segment B soft-freeze exception covers phased planning and implementation only; it does not waive Legal Gate A, CPO/CLO/CTO/CFO holds, credential gates, customer-data gates, or any production control.

Soleur-paid Model 1 remains the Segment B commercial default. Customer BYOK is a time-boxed exception, not a silent change to that model. Shared OpenCode production residuals are tracked as in-flight cleanup and are not reclassified as OpenRouter-only work.

The approved roadmap owner/priority is **CPO accountable owner, CTO technical co-owner, high-priority named exception**. Any actual `roadmap.md` entry is recorded outside this plan after the required CPO review; this plan does not edit `roadmap.md`.

## Decision Rights

| Decision | Owner | Current state |
|---|---|---|
| Exception cohort, duration, commercial terms, support, and renewal | Operator | Conditional terms approved 2026-12-19; production remains blocked |
| Technical controls and production envelope | CTO | T1–T8 ruled 2026-12-19; every production flag and credential path remains off |
| Product scope and brand disclosure | CPO | Conditional GO only for flag-off synthetic work; shared enablement HOLD; customer BYOK and Model 1 not approved |
| Custody, customer authorization, DPA/EU terms, and legal risk | CLO and operator | L1–L4 ruled BLOCKED; real/test credentials, customer data, EU-enabled routing, and Model 1 remain blocked |
| Cap promise, overage allocation, and commercial treatment | Operator and CFO | Operator terms approved; CFO review is still required before customer-facing publication |
| Roadmap owner and priority | Operator and CPO | CPO owner / CTO co-owner / high priority approved for recording outside this plan |
| External-counsel spending | Operator | **US$0 for now**; custom terms may remain blocked pending a separate budget decision |

## Operator-Approved Conditional Terms

1. **Cohort:** up to three explicitly named Segment B design partners, each with written customer authorization. No general availability, no unnamed tenant, and no EU-enabled routing. Synthetic identities only until every production gate passes.
2. **Duration:** 30 days from the first authorized customer-production enablement, with a day-14 evidence review and automatic exit on day 30 unless the operator and CPO approve a written renewal. Planning and flag-off synthetic work do not start this clock.
3. **Commercial treatment:** the customer pays OpenRouter directly under its own account and terms. Soleur does not recharge inference, transfer credits, resell API access, or represent this exception as managed Model 1. Any Soleur platform fee is separate and is not implied by this charter.
4. **Cap ownership:** CTO T3/T5 requires a credential/inference broker or proxy with a Soleur-owned, default-zero, explicit per-tenant budget and atomic estimated-cost reservation before every new model request. Customer OpenRouter limits are additional guardrails, not the authoritative Soleur cap. Env-shaped delivery remains synthetic-only.
5. **Cap wording:** “stop new requests,” never “maximum final spend.” Already-dispatched work may finish, usage may arrive late, and provider revocation can propagate for up to 300 seconds. Settled spend, in-flight estimated exposure, unavailable cost, reset time, and possible excluded fees must be distinguishable.
6. **Overage allocation:** the customer pays all OpenRouter usage, including dispatched/in-flight and late-reported usage and any resulting overage. No maximum-spend, included-usage, refund, or Soleur-absorbed-overage promise is made. CFO and customer-terms review remain required before publication.
7. **Support:** use the existing Segment B support and incident channels; no new SLA is created. The support owner, response target, and customer communication template remain subject to CPO approval.
8. **Offboarding:** target completed local/provider offboarding within five business days. Stop new requests, revoke active leases, disable dependent runs, disable the provider key where authorized, observe propagation, then delete local ciphertext/metadata under the approved retention policy. Local deletion is never reported as provider revocation; failed deletion preserves evidence and reports failure.
9. **Visibility:** use value-focused UI without a provider marketplace or promotional provider campaign. Required factual model, custody, region, cap, availability, and model-change notices remain visible. No silent provider/model substitution or dynamic routing is authorized.
10. **External counsel:** US$0 external-counsel spending for now. This is a budget decision, not a legal approval or a conclusion that review is unnecessary.

## Evidence Rules

- Real/test credentials and customer data remain disabled until every applicable technical, legal, product, finance, and deployment gate passes independently. CLO authorization precedes any real or test credential qualification.
- Synthetic fixtures use synthesized identities and decoy credentials only. Written vendor responses are committed only when genuine; no response, approval, compatibility, residency, ZDR, or cost evidence may be fabricated.
- Qualification binds the exact OpenCode binary and digest, explicit versioned model-config digest, model selector and canonical response model, upstream endpoint/region, provider package, route/register/policy/config schema versions, fixtures, and approvals.
- Evidence distinguishes synthetic qualification, real-sandbox decoy qualification, and customer-data qualification. Passing one does not imply the others.
- The production broker synchronously verifies actor/tenant lease, key state, binary/config digest, exact model/endpoint, register/policy versions, atomic cap reservation, and egress host before decrypting or releasing a credential. No environment, saved-account, plugin, or direct-SDK alternate path bypasses it.
- Route, lease, broker, launcher, egress, process-exit, cap, usage/cost, and in-surface events use safe key references and reviewed domain-separated pseudonymization. Raw credentials, prompt/content payloads, and raw tenant/workspace/conversation/routine/run identifiers are not telemetry fields.
- Missing or unavailable price, tokens, or cost is `UNKNOWN`, never zero, and blocks new paid requests. Route ALLOW is not run success. Missing telemetry or sink failure stops new requests and alerts.
- Cap evidence includes atomic cross-instance reservation, idempotent settlement/reconciliation, late usage, in-flight completion, multiple app instances, failed rotation/deletion, logout, and provider propagation up to 300 seconds.
- Production telemetry uses the existing Better Stack/Sentry surfaces with a WARN/ERROR marker that survives filtering, Sentry failure mirroring, and the named `ops@jikigai.com` alert recipient. A known-bad alert must be received and acknowledged before enablement.
- Any confirmed cross-tenant access, credential disclosure, unapproved egress, unapproved model/provider substitution, or misleading customer status claim stops rollout immediately.

## Exit Triggers

The exception exits automatically or enters an immediate hold on any of these:

- expiry or non-renewal of the approved duration;
- withdrawal of customer authorization or any required legal instrument;
- a candidate license, ZDR, custody, residency, or commercial-term change that invalidates the approved evidence;
- any credential, cross-tenant, residency, egress, model-substitution, or cap-control incident;
- missing or untrustworthy cap, usage, dispatch, or in-surface telemetry;
- a binary, package, model, endpoint, policy, config, or schema change without requalification;
- operator/CPO decision that the evidence objective is met or the exception is no longer justified;
- Model 1 becoming independently approved and ready to replace the exception cohort.

## Model 1 Start Trigger

BYOK evidence does **not** automatically start Model 1. The operator approved an **evidence + new approval** trigger. Phase 4 requires separate operator authorization after all of the following exist:

1. a reviewed BYOK evidence and incident report, including actual effort and unresolved residuals;
2. the CTO-selected Connect customer-organization architecture and IaC T24 protected provisioning control plane, or a new explicit CTO ruling if that architecture cannot satisfy legal/control-plane requirements, with independent attribution, revocation, rotation, credential delivery, cap enforcement, purpose-separated management/inference custody, and proven one-time-key replay/recovery;
3. a fresh engineering estimate that includes initial management-key automation, failure-injection recovery evidence, review, qualification, requalification, observability, immutable replacement, and rollout work;
4. written OpenRouter/Mistral commercial and reseller permission, Connect entitlement, executed customer/end-customer terms, current DPA/EU instruments, and Gate A approval;
5. CPO, CTO, CLO, and CFO approval for the exact managed service, customer recharge, support, liability, tax, and offboarding terms.

No management or inference key may enter ordinary Terraform state, tenant runtimes, logs, or argv. There is no automatic fallback to ordinary workspaces or another key store.

## Future Direction Challenges — Not Current Scope

On 2026-12-19 the operator floated OpenCode/OpenRouter as a default instead of Claude Code, Soleur-paid OpenRouter with a customer usage fee, invisible provider/model details, and dynamic providers/models by department or workflow. After explicit clarification, the operator chose to **keep the current phased plan** and use **value-focused UI with required notices**. Those earlier ideas remain recorded in `decision-challenges.md` T19–T21 as future challenges only.

They do not change the current fixed-model candidate, customer-direct BYOK terms, or no-silent-substitution controls. Any future managed-default or dynamic-routing proposal requires a new scope decision, CTO architecture ruling, CPO brand review, CLO commercial/disclosure review, CFO funding review, per-model qualification, and a fresh estimate.

## Approval Record

| Role | Decision | Date / evidence |
|---|---|---|
| Operator | Conditional cohort, duration, commercial treatment, cap/overage, support/offboarding, visibility, roadmap owner/priority, Model 1 trigger, and US$0 counsel budget approved | 2026-12-19; production not authorized |
| CPO | Exception-charter sign-off pending; existing conditional GO is limited to flag-off synthetic work | Shared enablement HOLD; BYOK/Model 1 not approved |
| CTO | T1–T8 ruled; broker/proxy, explicit config writer, measured sandbox evidence, mandatory telemetry, and Connect architecture selected conditionally | Production flags and credential paths off |
| CLO | L1–L4 ruled BLOCKED; current executed instruments and written permissions not found | Real/test credentials, customer data, EU routing, and Model 1 blocked |
| CFO | Review of cap promise, overage allocation, commercial treatment, hot-path ledger sizing, and complete effort model pending | No customer financial promise may be published yet |
