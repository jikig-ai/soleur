---
title: "OpenRouter BYOK Execution — Operational Support Runbook (W40)"
date: 2026-12-24
issue: 14404
owner: operations
status: dark-at-merge
---

# OpenRouter BYOK Execution — Operational Support Runbook (`W40`)

**Activation Posture:** Dark at merge (`FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`). Zero live partners are enrolled and `$0.00` external spend is authorized until pre-enablement gates complete (`#9773`, `#14514`, `#14416`).

---

## 1. Operating Hours, Non-SLA Targets & Statutory Supremacy

- **Operational Support Hours:** Monday to Friday, `09:00–18:00 CET/CEST` (France public holidays observe reduced coverage; no weekend operational rotation during evaluation cohorts).
- **Non-SLA Operational Targets (Best-Effort Only — extends `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md`):**
  - Initial acknowledgment: within `<= 1 business day` (target `4 business hours`, `09:00–18:00 CET/CEST`).
  - Incident status update cadence: every `4 hours` during active mitigation (during business hours, or continuously for Sev-1 security/privacy incidents).
  - Offboarding coordination target: `5 business days` (best-effort operational target; local Soleur key revocation is immediate, and OpenRouter dashboard revocation propagation target is `300 seconds`).
  - Cohort evaluation window: **`30-day`** fixed cohort clock with scheduled Day-14 midpoint check-in and Day-30 exit/renewal checkpoint.
- **Statutory Supremacy (Non-Negotiable):** Operational support hours and non-SLA targets are **strictly subordinate** to statutory GDPR timelines:
  - **GDPR Art. 33 (Personal Data Breach):** `72-hour` supervisory authority notification clock runs **24/7** regardless of CET/CEST business hours or holidays. Any suspected credential exposure, cross-tenant read, or unapproved data egress immediately triggers CTO + CLO escalation.
  - **GDPR Art. 12(3) / Art. 12(4) (Data Subject Rights & Legal-Hold Refusal/Pause):** `1-month` statutory response clock runs continuously; legal-hold pauses must issue an Art. 12(4) notice citing `legal@jikigai.com` (`Jikigai operates Soleur`), the right to lodge a complaint with a supervisory authority (CNIL), and the right to seek a judicial remedy.

---

## 2. Zero-SSH Primary Diagnostic Probes

All primary diagnostics execute via read-only API, observability, and flag tools — **without SSH** to production hosts:

1. **Workspace Status & Four-Layer Read-Back (`GET /api/services/opencode/status`):**
   - Verified via authenticated customer/operator session or read-only `STABLE` SQL RPCs (`read_opencode_workspace_presence`, `read_opencode_offboarding_state`, `read_opencode_cap_status`, `read_opencode_active_residency_policy`, `read_opencode_authorization_grants`).
   - Confirm independent states: `localState`, `providerState`, `cap` cross-period unsettled/unknown counts, and `offboarding` Layers 1–4.
2. **Feature Flag & Kill-Switch Audit:**
   - Query Flagsmith API / `soleur:flag-list` to verify `FLAG_OPENCODE_OPENROUTER_BYOK` and `FLAG_OPENCODE_ENGINE` org-segment states.
   - Note: flipping `FLAG_OPENCODE_OPENROUTER_BYOK=0` immediately removes Connect/Configure UI while keeping `safe_lifecycle_only` teardown & offboarding routes reachable for workspaces with existing rows (`hasAnyRows === true`).
3. **Error & Fallback Telemetry (Sentry `web-platform` & Better Stack Logs Europe):**
   - Filter Sentry `web-platform` (`eu.sentry.io`) by `feature:opencode-offboarding`, `feature:opencode-credential-lifecycle`, `feature:opencode-cap-ledger`, `feature:customer-authorization`, and `feature:account-delete`.
   - Query Better Stack Logs Europe (`eu-central-1a`, pino `level >= 40`) using pseudonymised `workspaceIdHashPrefix` (never raw secrets or unredacted PII).
4. **Cap & Unknown-Exposure Verification:**
   - Inspect `periodUnknownExposureCount`, `crossPeriodUnknownExposureCount`, and `overageAboveMonthlyCapMicroUsd` via `read_opencode_cap_status`.
   - Never manually override or zero out `UNKNOWN_EXPOSURE` without reconciling settled upstream spend.

---

## 3. Escalation Matrix (Operations -> CTO -> CLO)

| Trigger | Primary Responder | Escalation Target | Required Action |
|---|---|---|---|
| Key validation rejection (`invalid_key`, TTL expiry) | Support Ops | Self-service / Support Ops | Direct partner to `Check saved status` and fresh validation after fixing key; never ask partner to email raw API keys. |
| Cap block (`403`), OpenRouter credit (`402`), or `UNKNOWN_EXPOSURE` hold | Support Ops | CTO (if `UNKNOWN_EXPOSURE > 4h`) | Send `opencode-byok-cap-block-and-unknown-exposure.md`; confirm all 4 clearance steps before resuming. |
| Safety check pause or upstream OpenRouter outage | Support Ops | **CTO** (immediate) | Send `opencode-byok-incident-and-4h-update.md`; evaluate emergency org kill-switch (`FLAG_OPENCODE_OPENROUTER_BYOK=0`). |
| Suspected key leakage, cross-tenant anomaly, or unapproved egress | **CTO** + **CLO** (immediate, 24/7) | Founder / DPO | **Start GDPR Art. 33 72-hour breach assessment clock immediately**; flip kill-switch; freeze offboarding erasure under legal hold if preservation is required. |
| Offboarding blocked by `legal_hold_active = true` | Support Ops | **CLO** (`legal@jikigai.com`) | Send `opencode-byok-offboarding-multistate-readback.md` Legal-Hold variant with `"Jikigai operates Soleur"` attribution; never disclose `legal_hold_reason_code` or `legal_hold_reference_id`. |

---

## 4. 30-Day Cohort Lifecycle Checklist (Automated/CLI Verification)

- **Day 0 (Activation):** Confirm org flag enabled, workspace residency policy verified, monthly USD cap configured, and send `opencode-byok-cohort-activation-and-day14-30.md` (Activation block).
- **Day 14 (Midpoint Check-In):** Review cap hit rate, `UNKNOWN_EXPOSURE` count, and operational touch-time (`W39` `<1.0h/mo` target); send Day-14 block.
- **Day 30 (Cohort Close / Renewal):** Either record explicit renewal or trigger four-layer offboarding via `POST /api/services/opencode/offboard` (`action: "start"`) and track Layer-2 customer revocation at OpenRouter (300-second propagation window) using `opencode-byok-offboarding-multistate-readback.md`.
