---
title: "Customer Template — OpenRouter BYOK Incident Notice & 4-Hour Update"
date: 2026-12-24
issue: 14404
owner: operations
status: dark-at-merge
---

# Template: Incident Notice & 4-Hour Update

> **OPERATOR-ONLY PREAMBLE (DO NOT COPY INTO CUSTOMER MESSAGE):**
> **STOP: GDPR Art. 33 72-hour breach check.** Before sending any operational incident update, verify with CTO + CLO whether personal data or customer credentials are implicated. If YES, GDPR Art. 33 (72-hour supervisory authority notification) and Art. 34 (data-subject communication) supersede this operational template and run 24/7 regardless of CET/CEST hours.
> Never claim automated alert delivery succeeded unless independently verified. Never promise a contractual SLA or a specific restoration time unless confirmed by CTO.

## Say / Never say

| Say | Never say |
|---|---|
| `new requests are paused while we investigate` | `your data is certified safe` or `SOC 2 certified` |
| `check saved status for the latest confirmed read-back` | `alerts were delivered to everyone` |
| `next update by [NEXT_UPDATE_UTC]` | `fixed within 15 minutes` (unverified ETA) |
| `we / the Soleur team` | `I` |

## Customer Message — Initial Notice & 4-Hour Cadence Update

```text
Subject: [WORKSPACE_NAME] — Soleur BYOK Execution (OpenRouter) service update ([TIMESTAMP_UTC])

Hi [PARTNER_CONTACT],

We are writing to share a status update on Soleur BYOK Execution (OpenRouter) for [WORKSPACE_NAME] as of [TIMESTAMP_UTC] (UTC).

What happened:
- [INCIDENT_SUMMARY]
- While we verify safety checks and upstream status, new OpenRouter execution requests may remain paused to prevent unintended dispatch or unrecorded spend.

What you can do now:
- Open Settings -> Connected Services and select Check saved status to view the latest confirmed read-back for your workspace.
- If you prefer to stop all OpenRouter access immediately, you can disable or delete your local key in Soleur and revoke the key directly in your OpenRouter dashboard (allow up to 300 seconds for OpenRouter propagation).

Next update:
- We will send our next status update by [NEXT_UPDATE_UTC] (operational support hours are Monday to Friday, 09:00–18:00 CET/CEST; statutory security and data-protection timelines apply 24/7).

Best regards,
The Soleur team (hello@soleur.ai)
```
