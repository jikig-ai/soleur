---
title: "Customer Template — OpenRouter BYOK Cohort Activation, Day-14 & Day-30 Checkpoints"
date: 2026-12-24
issue: 14404
owner: operations
status: dark-at-merge
---

# Template: Cohort Activation & Day-14 / Day-30 Checkpoints

> **OPERATOR-ONLY PREAMBLE (DO NOT COPY INTO CUSTOMER MESSAGE):**
> **STOP: GDPR Art. 33 72-hour breach check.** If this outreach is prompted by any suspected credential exposure, unauthorized access, or unapproved data transfer, STOP and escalate immediately to CTO + CLO (24/7) before emailing the partner.
> Verify placeholders before sending. Never include internal issue numbers, ticket codes, or unpublished pricing.

## Say / Never say

| Say | Never say |
|---|---|
| `Soleur BYOK Execution (OpenRouter)` | `Soleur-Managed Execution` (for BYOK workspaces) |
| `stop new requests` | `hard cap` or `guaranteed zero overage` |
| `best-effort support (Monday–Friday, 09:00–18:00 CET/CEST)` | `24/7 SLA` or `guaranteed response SLA` |
| `we / the Soleur team` | `I` (solo-founder voice) |

## Customer Message — Day-0 Activation

```text
Subject: [WORKSPACE_NAME] — Soleur BYOK Execution (OpenRouter) 30-day cohort active

Hi [PARTNER_CONTACT],

We have enabled Soleur BYOK Execution (OpenRouter) for [WORKSPACE_NAME] starting [COHORT_START_UTC].

Key details for your 30-day cohort window:
- Midpoint check-in: [DAY14_UTC]
- Cohort close / renewal checkpoint: [DAY30_UTC]
- Monthly USD cap: [MONTHLY_CAP_USD] (UTC calendar month). Monthly caps stop new requests once your workspace reaches its limit or an open spend-reconciliation hold is active; requests already in flight at OpenRouter can still finish.
- Billing & credentials: You contract directly with OpenRouter using your own API key. Soleur-Managed Execution is a separate offering and is not active for this workspace.
- Operational support hours: Monday to Friday, 09:00–18:00 CET/CEST on a best-effort basis without a contractual response SLA (statutory data-protection timelines apply independently).

You can inspect live local key status, monthly cap headroom, and offboarding controls at any time under Settings -> Connected Services.

Best regards,
The Soleur team (hello@soleur.ai)
```

## Customer Message — Day-14 Midpoint & Day-30 Exit

```text
Subject: [WORKSPACE_NAME] — Soleur BYOK Execution (OpenRouter) cohort checkpoint ([TIMESTAMP_UTC])

Hi [PARTNER_CONTACT],

We are checking in on [WORKSPACE_NAME]'s 30-day Soleur BYOK Execution (OpenRouter) cohort (started [COHORT_START_UTC]; scheduled close [DAY30_UTC]).

Current checkpoint summary as of [TIMESTAMP_UTC]:
- Billing period: [BILLING_PERIOD_UTC] (UTC)
- Monthly cap: [MONTHLY_CAP_USD]
- Recorded spend: [CURRENT_SPEND_OR_UNAVAILABLE]

Please reply during operational support hours (Monday to Friday, 09:00–18:00 CET/CEST) to confirm whether you would like to continue or begin offboarding. If you choose to offboard, we will walk through local key removal in Soleur and your OpenRouter dashboard key revocation step by step.

Best regards,
The Soleur team (hello@soleur.ai)
```
