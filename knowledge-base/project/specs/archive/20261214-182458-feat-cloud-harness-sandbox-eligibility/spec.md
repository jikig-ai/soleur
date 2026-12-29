---
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Feature: Cloud Harness Sandbox Eligibility

## Problem Statement

Soleur is pivoting to an AI engineering department (Epic #13980, Segment B) served through its SaaS multitenant webapp, running a cloud AI coding harness inside a per-tenant sandbox for customers. It is not yet verified which candidate harnesses (Claude, Codex, Grok, Devin, Antigravity, OpenCode, DeepSeek Harness) may lawfully and technically be operated that way, under Soleur-paid API billing or customer BYOK billing. Choosing wrong risks vendor account bans, terms violations at fleet scale, and customer code subject to training/retention Soleur's DPA forbids promising against.

## Goals

- A live-verified eligibility matrix (harness × billing model) with quoted governing clauses or an explicit UNVERIFIED mark.
- Approaches A–D (Claude-primary, vendor-neutral harness, approvals-first, multi-harness routing engine) compared with pros/cons; selection parked pending operator exploration.
- Technical prerequisites sequenced: #9773 per-tenant executor, per-harness credential gauntlets, ADR-030 amendment, per-tenant egress profiles.

## Non-Goals

- Building any harness adapter or routing engine (plan-stage work, after approach selection) — **superseded for OpenCode only** (see Amendment below; every other harness adapter stays out of scope).
- Pooled consumer subscriptions in any shape (prohibited by all vendors checked).
- Public/marketing naming of harnesses (frozen by Epic competitive positioning; harness remains invisible infrastructure).
- Legal advice: vendor-clause readings are draft material requiring professional legal review.

## Functional Requirements

### FR1: Eligibility matrix

For each of the seven harnesses, a verdict under Model 1 (Soleur-paid API) and Model 2 (customer BYOK), each decisive cell backed by a quoted clause + source URL fetched 2026-12-14, or marked UNVERIFIED.

### FR2: Approach comparison

Four approaches with pros/cons and fit conditions, including the operator-proposed multi-harness routing engine; no selection recorded until the operator commits.

### FR3: Ambiguity register

Written-confirmation targets listed for every UNVERIFIED cell (xAI Model 1, OpenAI BYOK key transfer, Anthropic competing-product reading, DeepSeek EU DPA/ZDR).

## Technical Requirements

### TR1: Credential isolation before scale

No harness beyond Claude carries tenant credentials until (a) #9773 per-tenant executor/HOME lands and (b) an ADR-272-style decoy-credential measurement proves the key cannot reach sandboxed Bash/tool subprocesses. Proxy/broker injection preferred over raw env where a vendor sanctions it.

### TR2: ADR-030 compliance shape

Model 1 requires an ADR-030 amendment accepting a Soleur-side aggregation point, bounded by per-tenant Soleur-owned keys, founder hard caps checked before every call, and a credential-injecting proxy so keys never enter tenant-readable environment.

### TR3: Egress split

CLI-process egress to vendor endpoints allowed; tenant Bash egress denied — the ADR-272 split generalized per harness. OpenCode forced `--standalone` per tenant.

### TR4: Legal currency

Terms drift (three material changes in Oct–Nov 2026 alone); the matrix is re-verified live before any launch that relies on an UNVERIFIED-to-permitted flip, and written confirmations supersede clause readings where obtained.

## Amendment 2026-12-14 — OpenCode adapter in scope (operator-directed supersession)

Operator direction (PR #14165 brief): "allow OpenCode to run as one of the harnesses in our Cloud Sandboxes… this new scope deliberately supersedes that [Non-Goal] for OpenCode only, as the operator-selected first adapter." The Non-Goal above is therefore amended for OpenCode only; no other harness adapter is scoped by this amendment. Plan: `knowledge-base/project/plans/2026-12-14-feat-opencode-cloud-sandbox-plan.md`. CTO rulings DC-2…DC-8 are recorded in `decision-challenges.md`.

Adapter requirements (FR1–FR7 of the plan):

- **FR1 (adapter):** an OpenCode `EngineAdapter` driving the pinned binary as a subprocess (`run --standalone --format json`), translating its JSON events; approvals return typed `unsupported` — never auto-granted (`--auto` never passed).
- **FR2 (no subscription):** no route may resolve to a subscription-billed/hosted-Zen provider id (probe-derived denial set: `opencode`, `opencode-go`); a CI enumeration test pins this.
- **FR3 (any model):** model selection is a pass-through `provider/model#variant` string from route config; no vendor or model id is hard-coded.
- **FR4 (BYOK):** tenant BYOK keys lease per run, mode-locked, never written to tenant-readable files, never falling back to a Soleur key.
- **FR5 (Model 1):** Soleur-owned keys are minted per tenant, leased per run with a founder-cap pre-check, only where the ADR-030 addendum is in force and the register cell is CONFIRMED.
- **FR6 (egress split):** CLI-process egress to the route provider allowed; tenant Bash egress denied; EU-ineligible providers never receive EU payloads — enforced at dispatch in code.
- **FR7 (audit):** every dispatch emits `{routeId, engineId, providerId, modelId, billingModel, registerCellState, credentialSource, dataClass}` before spawn.

Harness eligibility still inherits per-provider register cells: OpenCode's MIT status confers no provider eligibility, no route enables on an UNVERIFIED cell, and qualification starts `synthetic`-only until the Phase 5 gates (plan) pass per route. The adapter ships behind the default-OFF `opencode-engine` flag.
