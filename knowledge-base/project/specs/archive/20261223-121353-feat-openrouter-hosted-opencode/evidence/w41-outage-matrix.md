---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
package: W41
status: stage2-prc-unarmed-matrix-verified
created: 2026-12-22
updated: 2026-12-22
---

# W41 Independent Telemetry Outage Matrix Evidence

> **Status & Spend:** Stage-2 PR C synthetic outage-matrix verification via `bash scripts/opencode-telemetry-deadman.test.sh` (7/7 real assertions PASS, 0 failed; `lint-shell-trace-credential-refusal.py` 0 violations; `lint-shell-capture-exit.py` 0 new findings; `check-workflow-duplicate-keys.py` OK). Workflow `.github/workflows/scheduled-opencode-telemetry-deadman.yml` remains **BORN-PAUSED / UNARMED** (`$0.00` spend) pending `OD-09` recipient/actor approval.

## Measured Outage Matrix

| Scenario | Better Stack | Sentry | Host Outbox | Measured Verdict | Exit Code | Alert Behavior (Unarmed) |
|---|---|---|---|---|---|---|
| Healthy baseline | `yes` | `yes` | `yes` | `VERDICT=PASS` | `0` | `ALERT_SKIPPED` |
| Partitioned outage (Better Stack dark) | `no` | `yes` | `yes` | `VERDICT=PARTIAL_OUTAGE` | `1` | `ALERT_UNARMED_DRYRUN (OD-09 pending)` |
| Total external-sink outage | `no` | `no` | `yes` | `VERDICT=TOTAL_OUTAGE` | `1` | `ALERT_UNARMED_DRYRUN (OD-09 pending)` |
| Unreadable / unknown probe | `unknown` | `yes` | `yes` | `VERDICT=CANNOT_ESTABLISH` | `3` | `ALERT_UNARMED_DRYRUN (OD-09 pending)` |
| Credential leak guard (`set -x`) | n/a | n/a | n/a | Refused before curl | `2` | Blocked |
| Non-HTTPS or wrong-path target | n/a | n/a | n/a | Refused before curl | `2` | Blocked |
