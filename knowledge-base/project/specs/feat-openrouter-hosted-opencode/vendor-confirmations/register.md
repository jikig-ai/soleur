---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
ledger_mode: append-only
created: 2026-12-22
predecessor_archive: knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md
---

# Live Vendor Confirmation Register — OpenRouter Hosted OpenCode

> **Append-only anchor (`#14404` / CLO L1–L4):** This register extends the read-only archived predecessor (`knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md`) for OpenRouter hosted OpenCode without modifying archived history. No cell may flip to `CONFIRMED` without written vendor evidence, CLO sign-off, and a dedicated PR D review. All rows start `UNVERIFIED` with zero fabricated vendor responses.

| # | Cell | Question | Letter | Sent | Gate | Outcome | Effect |
|---|---|---|---|---|---|---|---|
| 1 | OpenRouter BYOK — fixed candidate `mistralai/mistral-5-flash` (`openrouter-openrouter-byok`, CLO L1 & L3) | Written OpenRouter confirmation of currently effective pre-2027-01-10 DPA/SCCs, CSAM-screening retention scope on ZDR traffic, `#14491`/D10 account posture, and written Mistral/OpenRouter confirmation resolving `-Preview`/Commercial Terms §4.3 vs `mistral/zdr`, §3(b) applicability via OpenRouter, and Nemotron/Mistral attribution flow-downs. | `vendor-confirmations/letters/openrouter.md` (draft only; unsent) | NOT SENT | 2027-01-03 (L1 keep-vs-swap) / 2027-01-10 (OpenRouter DPA effective) | `UNVERIFIED` | `CONFIRMED` + CLO L1–L3 + PR C/D gates required before any real/test credential or customer BYOK enablement; stays config-off meanwhile. |
| 2 | OpenRouter Model 1 — Soleur-paid Connect / managed execution (CLO L4 / OD-03) | Written OpenRouter + upstream model-provider reseller/Connect terms, per-tenant key provisioning/recovery guarantees, and back-to-back Customer MSA/Order Form/DPA. | Not drafted (held pending D9 / OD-03) | NOT SENT | Separately gated (`D9` → `D10-RQ` → `D10-IMP`) | `UNVERIFIED` | Model 1 remains unavailable and unapproved (`Frame 12` non-binding hypothesis only). |
