---
title: "Customer Template — OpenRouter BYOK Cap Block & Unknown-Spend Hold"
date: 2026-12-24
issue: 14404
owner: operations
status: dark-at-merge
---

# Template: Cap Block (`403`/`402`/`429`) & Unknown-Spend Hold

> **OPERATOR-ONLY PREAMBLE (DO NOT COPY INTO CUSTOMER MESSAGE):**
> **STOP: GDPR Art. 33 72-hour breach check.** If unusual spend suggests a compromised API key or unauthorized actor, STOP and trigger CTO + CLO incident escalation immediately (24/7).
> Always distinguish Soleur cap block (`HTTP 403`), OpenRouter insufficient credit (`HTTP 402`), OpenRouter rate limit (`HTTP 429`), and Soleur spend-reconciliation hold (`Spend unavailable`). Never display `$0.00` when actual spend is unavailable.

## Say / Never say

| Say | Never say |
|---|---|
| `Spend unavailable` (when settlement is unknown) | `$0.00` or `~$0.0000` |
| `stop new requests` | `hard cap` or `exact spend ceiling` |
| `Usage above reservation` / `Remaining headroom` | `double-counted overage` |
| `we / the Soleur team` | `I` |

## Customer Message — Cap Block or Spend-Reconciliation Hold

```text
Subject: [WORKSPACE_NAME] — New OpenRouter requests paused ([BILLING_PERIOD_UTC] UTC)

Hi [PARTNER_CONTACT],

We paused new requests for Soleur BYOK Execution (OpenRouter) in [WORKSPACE_NAME] at [TIMESTAMP_UTC] due to [BLOCK_REASON].

Current status read-back ([BILLING_PERIOD_UTC] UTC):
- Configured monthly cap: [MONTHLY_CAP_USD]
- Recorded spend: [CURRENT_SPEND_OR_UNAVAILABLE]

How monthly caps work:
- Monthly caps stop new requests before dispatch, but cannot retroactively stop requests already running at OpenRouter.
- If a request settled above its reservation or spend reconciliation is pending, new requests remain paused until all four clearance steps pass: the request settles, any unknown-spend hold clears, monthly exposure is within your cap (or a workspace owner raises the cap), and saved status is re-checked.
- If OpenRouter reported insufficient credit or a rate limit on your account, top up credit or wait for your OpenRouter limit window in your OpenRouter dashboard.

You can check the latest read-back in Settings -> Connected Services -> Check saved status, or reply to us during operational support hours (Monday to Friday, 09:00–18:00 CET/CEST).

Best regards,
The Soleur team (hello@soleur.ai)
```
