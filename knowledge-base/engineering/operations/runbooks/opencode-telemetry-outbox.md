# Runbook: Hosted OpenCode Host-Local Telemetry Outbox (`W17`)

- **Owner:** Observability Engineering (`W17` implementation & technical limit record `w17-outbox-v1`; `W10` independent host capacity; `W18` external sinks only)
- **Status:** Stage-2 PR C — dark behind `FLAG_OPENCODE_OPENROUTER_BYOK=0`
- **Observability Layer Citation:** Layer 1 (host-local JSONL `/var/lib/soleur/opencode-telemetry-outbox/opencode-telemetry-outbox.jsonl`, mode `0600`), Layer 3 (`server/opencode-telemetry-outbox.ts`).

## Ordering & Durability Contract

1. **`pre_reservation`:** Appended and synchronously `fsync`'d (file + parent directory) before cap reservation or broker decryption.
2. **`pre_dispatch`:** `DISPATCH_INTENT` appended and `fsync`'d before committing upstream dispatch. Unknown commit outcome triggers authoritative read-back, never send/resend.
3. **`post_dispatch`:** Settlement and lifecycle outcomes appended and `fsync`'d before success acknowledgement or destructive cleanup.

## Technical Limit & Failure Behavior

- Default hard cap (`OPENCODE_OUTBOX_DEFAULT_MAX_BYTES`): `64 MiB` (`67,108,864` bytes; `OD-12` target retention `7d` / `64 MiB`).
- When an append would exceed `maxBytes`, `createOpencodeTelemetryOutbox().append()` throws `OpencodeOutboxFullError` (`opencode_outbox_full`), failing closed and blocking new OpenCode inference requests for the affected host until drained.
- All string fields are sanitized through `redactEmailAddresses` (scrubbing `sk-or-` keys and email addresses) and stripped of control chars plus `\u2028`/`\u2029` line separators before JSONL serialization.

## No-SSH Diagnosis

All investigation runs read-only through Sentry, GitHub Actions, and the Supabase pooler without host logins:

```bash
# Inspect opencode_outbox_full Sentry alerts and host tags (read-only)
doppler run -p soleur -c prd -- scripts/sentry-issue.sh --latest-event <issue-id>

# Check dead-man and external-sink quota workflow runs to distinguish sink outage from host fill
gh run list --workflow scheduled-opencode-telemetry-deadman.yml --limit 5
gh run list --workflow scheduled-opencode-telemetry-quota.yml --limit 5

# Check whether any reservations entered UNKNOWN_EXPOSURE during an outbox outage (read-only)
doppler run -p soleur -c prd -- sh -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "
  SET default_transaction_read_only = on;
  SELECT count(*) AS unknown_exposure_count
  FROM public.opencode_cap_reservations
  WHERE status = '\''UNKNOWN_EXPOSURE'\'';
"'
```
