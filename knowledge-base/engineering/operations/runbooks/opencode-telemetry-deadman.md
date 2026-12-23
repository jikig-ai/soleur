# Runbook: Hosted OpenCode Independent Telemetry Dead-Man (`W41`)

- **Owner:** Observability Engineering (`DS-10` / `W41`; recipient and actors remain proposed pending `OD-09`)
- **Status:** Stage-2 PR C — **BORN-PAUSED / UNARMED** (`$0.00` spend)
- **Observability Layer Citation:** Layer 3 (sole synthetic producer `server/opencode-telemetry-synthetic-writer.ts` via `POST /api/internal/opencode-telemetry-synthetic`), Layer 4 (independent reader `scripts/opencode-telemetry-deadman-reader.sh`, Resend alert `scripts/opencode-telemetry-deadman-alert.sh`, born-paused workflow `.github/workflows/scheduled-opencode-telemetry-deadman.yml`).

## Single-Producer & Independence Invariants

- Exactly one synthetic producer exists: `emitOpencodeTelemetrySyntheticHeartbeat` in `server/opencode-telemetry-synthetic-writer.ts`, emitting strictly through the real `opencode-telemetry-outbox.ts` chain.
- `app/api/internal/opencode-telemetry-synthetic/route.ts` is a thin constant-time bearer adapter gated by `OPENCODE_TELEMETRY_SYNTHETIC_TOKEN` and listed as a narrow exact path in `lib/routes.ts`.
- `scripts/opencode-telemetry-deadman-writer.sh` is a thin transport-confined `curl --disable --noproxy '*'` client; it refuses `set -x` and never emits independently.
- `scripts/opencode-telemetry-deadman-reader.sh` evaluates Better Stack, Sentry, and outbox health independently and never calls the producer.

## Arming & Retirement Conditions

- Remains unarmed (`OPENCODE_TELEMETRY_DEADMAN_ARMED` unset, `OPENCODE_DEADMAN_ALERT_ARMED=0`) until `OD-09` designates recipient/actors and PR D production enablement is approved.
- Exit matrix: `0` (`PASS`), `1` (`PARTIAL_OUTAGE` or `TOTAL_OUTAGE`), `3` (`CANNOT_ESTABLISH`).

## No-SSH Diagnosis

All investigation runs read-only through GitHub Actions and Sentry without host logins:

```bash
# Inspect recent W41 dead-man workflow runs and exit codes
gh run list --workflow scheduled-opencode-telemetry-deadman.yml --limit 10

# Inspect Sentry events for synthetic-heartbeat or sink-alert issues (read-only)
doppler run -p soleur -c prd -- scripts/sentry-issue.sh --latest-event <issue-id>
```
