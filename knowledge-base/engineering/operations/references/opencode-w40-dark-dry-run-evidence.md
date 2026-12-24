---
title: "W40 Dark Support Dry-Run Evidence (Tabletop + Synthetic Multi-State Fixtures)"
date: 2026-12-24
issue: 14404
owner: operations
status: dark-at-merge
---

# W40 Dark Support Dry-Run Evidence (`#14404`, `§Stage-2.5b`)

**Execution Date:** `2026-12-24`
**External Spend:** `$0.00` (zero live OpenRouter calls; flags strictly off: `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`)
**Automated Verification Suite:** `apps/web-platform/test/opencode-w40-support-dry-run.test.ts` (registered in `REPO_WIDE_SUITES` so every PR guards runbook + template parity)

---

## 1. Synthetic Multi-State Tabletop Scenarios Executed

All four templates were populated strictly with synthetic fixture data (zero real customer names, emails, or credentials):

| Scenario | Synthetic State Tested | Template Verified | Result |
|---|---|---|---|
| **S1 — Cohort Activation & Day-14/30** | `Acme Synthetic Workspace`, `30-day` window, `$100.00` UTC cap | `opencode-byok-cohort-activation-and-day14-30.md` | **PASS** — zero leftover placeholders, UTC + CET/CEST explicit, team voice, `OD-02` isolation intact |
| **S2 — Unknown-Spend Hold (`UNKNOWN_EXPOSURE`)** | `CURRENT_SPEND_OR_UNAVAILABLE = "Spend unavailable"`, open reconciliation hold | `opencode-byok-cap-block-and-unknown-exposure.md` | **PASS** — never displays `$0.00`, preserves `"stop new requests"` and 4-part clearance rule |
| **S3 — Upstream Safety Pause & 4h Cadence** | Upstream timeout preventing settlement; 4-hour update window | `opencode-byok-incident-and-4h-update.md` | **PASS** — Art. 33 72h STOP preamble isolated outside customer block, no unverified alert-delivery claim |
| **S4 — Four-Layer Offboarding + CLO Legal Hold** | `Layer 1 = confirmed`, `Layer 2 = pending`, `Layer 3 = confirmed`, `Layer 4 = pending (legal_hold_active: true)` | `opencode-byok-offboarding-multistate-readback.md` | **PASS** — independent 4-layer read-back, `300s` OpenRouter note, `legal@jikigai.com` + `"Jikigai operates Soleur"`, zero `legal_hold_reason_code` / `legal_hold_reference_id` leakage |

---

## 2. Pre-Enablement Carry-Forward Items (Not Performed While Dark)

- Real partner emails, live Flagsmith org flips, and live OpenRouter validation probes remain blocked until `#9773` (`D7`), `#14514` (`OD-08`), and post-`2027-01-10` `#14416` (`D4`) complete.
- Live Sentry RUM follow-through `#14417` (`W37`) remains unenrolled while flags are off (`earliest=<deploy>+1d`).
