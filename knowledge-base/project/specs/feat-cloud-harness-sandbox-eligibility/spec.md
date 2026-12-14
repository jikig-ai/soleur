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

- Building any harness adapter or routing engine (plan-stage work, after approach selection).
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
