# Runbook: Hosted OpenCode External-Sink Telemetry Quota Monitor (`W18`)

- **Owner:** Observability Engineering (`W18` — external Better Stack & Sentry sinks only)
- **Status:** Stage-2 PR C — **BORN-PAUSED / UNARMED** (`$0.00/mo` while paused; armed ceiling `$1.56–$3.00/mo` gated on CFO + `OD-09`)
- **Observability Layer Citation:** Layer 4 (`scripts/opencode-telemetry-quota-monitor.sh`, `.github/workflows/scheduled-opencode-telemetry-quota.yml`, `evidence/telemetry-quota.md` `§external-sink`).

## Ownership Boundary

- `W18` measures **external sinks only** (Better Stack Logs & Sentry ingest utilization, cardinality, HTTP `429`/drop counts, and retention headroom).
- Host-local outbox limits belong to `W17` (`opencode-telemetry-outbox.md`); database and host-device capacity belong to `W10` (`opencode-capacity.md`).

## Thresholds & Verdicts

- `QUOTA_VERDICT=OK` (`rc=0`): Better Stack `<75%`, Sentry `<75%`, drops/429s `= 0`.
- `QUOTA_VERDICT=WARN` (`rc=0`): Either sink `>=75%` and `<90%`, drops/429s `= 0`.
- `QUOTA_VERDICT=CRITICAL` (`rc=1`): Either sink `>=90%` OR drops/429s `> 0`.
- `QUOTA_VERDICT=CANNOT_ESTABLISH` (`rc=3`): Missing or non-numeric external metrics.

## No-SSH Diagnosis

All investigation runs read-only through GitHub Actions and Sentry without host logins:

```bash
# Inspect recent W18 external-sink quota monitor workflow runs
gh run list --workflow scheduled-opencode-telemetry-quota.yml --limit 10

# Inspect Sentry quota/drop alerts (read-only)
doppler run -p soleur -c prd -- scripts/sentry-issue.sh --latest-event <issue-id>
```
