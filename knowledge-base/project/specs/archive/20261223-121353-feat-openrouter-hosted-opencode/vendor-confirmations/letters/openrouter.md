---
feature: feat-openrouter-hosted-opencode
issue: 14404
status: withdrawn-not-required-for-phase1-byok
created: 2026-12-22
withdrawn: 2026-12-22
---

# Draft Vendor Confirmation Questionnaire — OpenRouter & Mistral (WITHDRAWN)

> **WITHDRAWN (2026-12-22, CTO T48 + CLO L1/L3 Re-Audit, Founder-Approved):** This draft letter was never sent and is **not required for Phase 1 customer-BYOK** (`PR B`, `PR C`, `PR D`).
>
> - **Why withdrawn (CLO):** Under Phase 1 customer-BYOK, the customer contracts directly with OpenRouter and brings their own API key (`docs/legal/sub-processors.md` §1; `docs/legal/data-protection-disclosure.md` §2.3(o)); OpenRouter is a customer-selected third-party provider, not Jikigai's Art. 28(2) sub-processor. OpenRouter's standalone DPA takes effect `2027-01-10` (verified internally on/after `2027-01-10` with zero customer BYOK enablement beforehand), in-flight CSAM screening is disclosed truthfully from public docs, `#14491` is an internal owner account classification (not a vendor question), and swapping off `-Preview` `mistralai/mistral-5-flash` to GA MIT `openrouter/deepseek/deepseek-v4.1-flash` pinned strictly to Google Cloud Vertex Verified ZDR (`google-vertex/global`) eliminates Mistral outreach completely.
> - **Why withdrawn (CTO T48):** Technical items A4 (revocation lag), A5 (canonical host `openrouter.ai`), and B3 (`allow_fallbacks: false` / `zdr: true` / `only`) are publicly documented in `openrouter.ai/docs`, already encoded in `opencode-route-config.ts` / `opencode-model-config.ts`, and empirically verifiable in PR C/D automated qualification tests.
> - **Retained scope boundary:** External vendor contracting / Connect onboarding applies **strictly to Phase 2 (Soleur-paid Model 1 / OpenRouter Connect, `register.md` Row 2, `CLO L4`)** if and when separately authorized.

*(Original unsent 2026-12-22 draft text preserved below for historical audit trail only — DO NOT SEND.)*

## Part A — OpenRouter Legal & Data-Processing Confirmation (SUPERSEDED / WITHDRAWN)

1. **Currently effective pre-2027-01-10 DPA & Chapter V safeguards:** OpenRouter's standalone Data Processing Agreement dated 2026-12-02 states an effective date of **January 10, 2027**. Which legally binding DPA and EU Standard Contractual Clauses (SCCs) govern hosted inference routed through a French processor (Jikigai SARL, GDPR Art. 3(1)) on behalf of customer-BYOK accounts between now and 2027-01-10, and can OpenRouter execute or confirm current account-specific DPA/SCC coverage in writing?
2. **In-flight CSAM screening on ZDR endpoints:** OpenRouter's ZDR documentation states that in-flight CSAM screening applies to all inference traffic including ZDR endpoints. Please confirm in writing: (a) what payload or metadata is inspected or retained when a request is screened (both non-flagged and flagged), (b) which sub-processors perform screening and in which jurisdictions, and (c) the retention ceiling and deletion/incident-notification timeline.
3. **Prior-session account classification (`#14491`):** Please confirm the account tier, governing agreement version, and whether any training, prompt logging, or retention applied to prior exploratory API usage under our account posture.
4. **BYOK key lifecycle & propagation:** When a customer revokes or deletes an OpenRouter API key directly in their OpenRouter dashboard, please confirm the propagation SLA/target for rejecting subsequent inference requests and whether in-flight streaming requests settle under the original usage record.
5. **Exact egress hosts:** Please confirm the canonical production API hostname(s) required for OpenRouter inference and key validation (so Soleur's container allowlist pins exact reviewed hosts with no wildcards).

## Part B — Mistral / OpenRouter Model-Route Confirmation for `mistralai/mistral-5-flash` (CLO L1)

*Decision gate: if written confirmation does not arrive by **2027-01-03**, Soleur will evaluate swapping the Phase-1 fixed candidate to an Apache-2.0 GA non-Preview OpenRouter ZDR model ahead of the **2027-01-10** OpenRouter DPA effective date.*

1. **`-Preview` commercial terms & ZDR interaction:** HuggingFace identifies the candidate as `NemoChonk-Flash-422B-A24B-Preview` under the `Mistral 5 Ecosystem Open-Weight License`, while OpenRouter lists endpoint `mistral/zdr` (`safety_retention: false`). Please confirm in writing whether Mistral Commercial Terms §4.3 (or any Preview/Labs training, human-review, or retention exception) applies to paid API calls routed via OpenRouter's `mistral/zdr` endpoint.
2. **License §3(b) & hosted-relay applicability:** Please confirm in writing how `Mistral 5 Ecosystem Open-Weight License` §§2(a)/(b) and 3(b) apply to a hosted coding harness that relays customer prompts via OpenRouter's `mistral/zdr` endpoint under customer-direct BYOK billing, and whether any Nemotron/Mistral attribution notice must flow down to end-user UI.
3. **Residency & silent-fallback guarantee:** Please confirm whether `mistral/zdr` supports strict endpoint pinning with `allow_fallbacks: false` and zero silent fallback to `mistral/contributor` or non-ZDR providers, and confirm the geographic processing region for `mistral/zdr` inference vs operational/billing logs.
