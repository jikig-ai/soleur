---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
ledger_mode: append-only
created: 2026-12-22
predecessor_archive: knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md
---

# Live Vendor Confirmation Register — OpenRouter Hosted OpenCode

> **Append-only anchor (`#14404` / CTO T48 + CLO L1–L4 re-audit 2026-12-22):** This register extends the read-only archived predecessor (`knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`) for OpenRouter hosted OpenCode without modifying archived history. Per the 2026-12-22 founder-approved CTO + CLO joint re-audit, **Phase 1 customer-BYOK (Row 1) requires ZERO external vendor outreach** (OpenRouter is a customer-selected BYOK provider matching `docs/legal/sub-processors.md` §1 and `data-protection-disclosure.md` §2.3(o); swapping to GA MIT `openrouter/deepseek/deepseek-v4.1-flash` pinned strictly to `google-vertex/global` Verified ZDR discharges L1; OpenRouter's standalone DPA takes effect `2027-01-10`). Row 1 flips to `CONFIRMED` in PR D via internal CLO post-`2027-01-10` public DPA verification + automated broker/egress/ZDR qualification + PR D legal/disclosure gates. External vendor contracting applies strictly to **Phase 2 Model 1 (Row 2)**.

| # | Cell | Question / Verification Gate | Letter | Sent | Gate | Outcome | Effect |
|---|---|---|---|---|---|---|---|
| 1 | OpenRouter BYOK — fixed candidate `openrouter/deepseek/deepseek-v4.1-flash` pinned strictly to `google-vertex/global` Verified ZDR (`opencode-openrouter-byok`; supersedes `-Preview` `mistralai/mistral-5-flash` per 2026-12-22 CTO T48 & CLO L1/L3 re-audit) | **Zero vendor outreach required.** Internal verification only: (1) CLO live read-back of OpenRouter's public standalone DPA on/after `2027-01-10` confirming effective status for customer-BYOK accounts; (2) automated PR C/D proof of `provider: { only: ["google-vertex/global"], allow_fallbacks: false, zdr: true, data_collection: "deny" }`, exact host `openrouter.ai`, response `model`/`provider` matching Google Vertex (zero DeepSeek PRC API), and `attempts === 1`; (3) PR D lockstep `docs/legal/*` disclosures (customer-selected BYOK provider, US Google-hosted open weights, public OpenRouter CSAM/ZDR disclosure, non-EU routing), internal `#14491` classification, `#14514` (`OD-08`), and bilateral Gate A partner addendum. | `vendor-confirmations/letters/openrouter.md` (**WITHDRAWN 2026-12-22 — not needed for Phase 1 BYOK**) | N/A (NOT REQUIRED) | `2027-01-10` (internal CLO public DPA check; no real/customer keys before `2027-01-10`) | `UNVERIFIED` | Flips to `CONFIRMED` in PR D after post-`2027-01-10` CLO public-doc verification + PR C/D automated qualification; stays config-off meanwhile. |
| 2 | OpenRouter Model 1 — Soleur-paid Connect / managed execution (CLO L4 / OD-03) | Written OpenRouter + upstream model-provider reseller/Connect terms, per-tenant key provisioning/recovery guarantees, and executed Jikigai↔OpenRouter Art. 28(2) DPA + Customer MSA/Order Form/DPA. | Not drafted (held pending D9 / OD-03; Phase 2 ONLY) | NOT SENT | Separately gated (`D9` → `D10-RQ` → `D10-IMP`) | `UNVERIFIED` | Model 1 remains unavailable and unapproved (`Frame 12` non-binding hypothesis only). |
