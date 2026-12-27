# Runbook: Hosted OpenCode Production Observability & Failure Modes (`W17`/`W18`/`W41`)

- **Owner:** Observability Engineering
- **Status:** Stage-2 PR C — dark behind `FLAG_OPENCODE_OPENROUTER_BYOK=0`
- **Observability Layer Citation:** Layer 1 (host-local outbox `opencode-telemetry-outbox.jsonl`), Layer 2 (Postgres `opencode_cap_events`, `opencode_usage_events`, `api_key_lifecycle_events`), Layer 3 (Sentry `sentry-scrub.ts` + `OPENCODE_OBSERVABILITY_OP_REGISTRY`), Layer 4 (independent W41/W18 monitors).

## Failure Mode Matrix

| Failure Mode | Detection Layer | Expected Behavior | Remediation |
|---|---|---|---|
| `OPENCODE_BROKER_ENCRYPTION_KEY` injected into web container | Layer 3 (`server/index.ts` boot guard) | Process exits fail-closed before serving traffic | Remove key from web container Doppler config; keep exclusively in `soleur-opencode-broker` |
| Host-local outbox hits `64 MiB` cap | Layer 1 (`OpencodeOutboxFullError`) | Refuses new OpenCode inference requests fail-closed; existing exposure preserved | Drain outbox via Vector pipeline; inspect external sink status via W18 |
| Fresh workspace membership lookup fails | Layer 3 (`customer-authorization.ts` `MEMBERSHIP_UNKNOWN`) | Denies processing boundary before effect; mirrors tag-filtered `reportSilentFallback(null, ...)` | Verify Supabase connectivity and `workspace_members` row integrity |
| Post-dispatch actual cost unknown | Layer 2 (`opencode_cap_reservations.status = 'UNKNOWN_EXPOSURE'`) | Retains full reserved exposure and blocks new requests for affected workspace | Run `opencode-cap-reconciliation.md` procedure once actual usage is confirmed |
| Better Stack or Sentry sink dark | Layer 4 (`opencode-telemetry-deadman-reader.sh`) | Emits `PARTIAL_OUTAGE` or `TOTAL_OUTAGE` (`rc=1`) independent of app container | Follow `opencode-telemetry-deadman.md` escalation once armed under `OD-09` |
