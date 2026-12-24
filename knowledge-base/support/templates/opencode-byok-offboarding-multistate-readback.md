---
title: "Customer Template — OpenRouter BYOK Four-Layer Offboarding Read-Back & Legal-Hold Pause"
date: 2026-12-24
issue: 14404
owner: operations
status: dark-at-merge
---

# Template: Four-Layer Offboarding Read-Back & Legal-Hold Pause

> **OPERATOR-ONLY PREAMBLE (DO NOT COPY INTO CUSTOMER MESSAGE):**
> **STOP: GDPR Art. 33 72-hour breach check & Art. 12(4) legal-hold check.**
>
> 1. Never report offboarding as `confirmed` unless ALL FOUR independent layers are `confirmed` AND `legalHoldActive === false`.
> 2. If `legalHoldActive === true`, use the **Legal-Hold Pause Variant** below and NEVER disclose `legal_hold_reason_code`, `legal_hold_reference_id`, raw user IDs, or HMAC pseudonyms. Include `legal@jikigai.com` and `"Jikigai operates Soleur"` verbatim.

## Say / Never say

| Say | Never say |
|---|---|
| `Local: deleted; Provider: unknown until you revoke at OpenRouter` | `Your OpenRouter key has been completely deleted everywhere` |
| `7-day database backups, 0 sandbox disk backups, 7-year pseudonymized audit records` | `All traces are wiped immediately from all backups and logs` |
| `Contact legal@jikigai.com (Jikigai operates Soleur)` | Internal legal-hold case IDs or reason codes |
| `we / the Soleur team` | `I` |

## Customer Message — Four-Layer Offboarding Status Read-Back

```text
Subject: [WORKSPACE_NAME] — Soleur BYOK Execution (OpenRouter) offboarding status ([TIMESTAMP_UTC])

Hi [PARTNER_CONTACT],

We recorded an offboarding status read-back for Soleur BYOK Execution (OpenRouter) in [WORKSPACE_NAME] at [TIMESTAMP_UTC] (UTC). Each layer is tracked independently:

- Layer 1 (Local Soleur keys and grants): [LAYER1_STATE]
- Layer 2 (OpenRouter provider revocation — your action): [LAYER2_STATE]
- Layer 3 (Spend settlement and open holds): [LAYER3_STATE]
- Layer 4 (Continuing backup and audit retention): [LAYER4_STATE]

Important reminders:
- Deleting or disabling a key in Soleur removes local access immediately, but does not revoke the key at OpenRouter. Please revoke the key directly in your OpenRouter dashboard (allow up to 300 seconds for propagation) and confirm in Settings -> Connected Services.
- Continuing retention: database backups roll off automatically after 7 days, sandbox compute has 0 backup snapshots, the local telemetry queue is capped at 512 MiB before flushing, and pseudonymized compliance audit records are kept for 7 years without raw API keys or personal identifiers.

Reply during operational support hours (Monday to Friday, 09:00–18:00 CET/CEST) if you need help verifying any layer.

Best regards,
The Soleur team (hello@soleur.ai)
```

## Customer Message — Legal-Hold Pause Variant (GDPR Art. 12(4))

```text
Subject: [WORKSPACE_NAME] — Erasure temporarily paused under legal preservation hold ([TIMESTAMP_UTC])

Hi [PARTNER_CONTACT],

We received your offboarding or account-erasure request for [WORKSPACE_NAME] at [TIMESTAMP_UTC] (UTC).

Current independent layer status:
- Layer 1 (Local Soleur keys and grants): [LAYER1_STATE]
- Layer 2 (OpenRouter provider revocation — your action): [LAYER2_STATE]
- Layer 3 (Spend settlement and open holds): [LAYER3_STATE]
- Layer 4 (Continuing backup and audit retention): [LAYER4_STATE]

Erasure of affected workspace records is temporarily paused because a legal preservation obligation applies under applicable data-protection law. Local key access in Soleur can still be disabled, and you may revoke your API key directly in your OpenRouter dashboard at any time.

To request details about this preservation hold or to exercise your rights (including your right to lodge a complaint with a supervisory authority such as CNIL or to seek a judicial remedy), please contact legal@jikigai.com (Jikigai operates Soleur). Our operational support hours are Monday to Friday, 09:00–18:00 CET/CEST, and statutory data-protection response deadlines apply independently.

Best regards,
The Soleur team (hello@soleur.ai)
```
