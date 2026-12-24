# Runbook: Hosted OpenCode Host-Local Telemetry Outbox (`W17`)

- **Owner:** Observability Engineering (`W17` implementation & technical limit record `w17-outbox-v2`; `W10` independent host capacity; `W18` external sinks only)
- **Status:** Stage-2.5a — dark behind `FLAG_OPENCODE_OPENROUTER_BYOK=0` and `FLAG_OPENCODE_ENGINE=0` (`0` live customer rows written)
- **Observability Layer Citation:** Layer 1 (host-local JSONL `/var/lib/soleur/opencode-telemetry-outbox/opencode-telemetry-outbox.jsonl` plus rotated `.seg-<seq>.jsonl` segments, mode `0600`), Layer 3 (`server/opencode-telemetry-outbox.ts`).

## Ordering & Durability Contract

1. **`pre_reservation`:** Appended and synchronously `fsync`'d (file + parent directory) before cap reservation or broker decryption.
2. **`pre_dispatch`:** `DISPATCH_INTENT` appended and `fsync`'d before committing upstream dispatch. Unknown commit outcome triggers authoritative read-back, never send/resend.
3. **`post_dispatch`:** Settlement and lifecycle outcomes appended and `fsync`'d before success acknowledgement or destructive cleanup.

## Technical Limit & Failure Behavior

- Default hard cap (`OPENCODE_OUTBOX_DEFAULT_MAX_BYTES`, `w17-outbox-v2`): `512 MiB` (`536,870,912` bytes; `OD-12` bounded retention `min(7d, 512 MiB)`, `2.50%` of the `20 GiB` volume). At measured `579 B/event`, this provides `429.3h` at S1 and `143.1h` at S2; at conservative `1.2 KiB/event`, `202.3h` at S1 and `67.4h` at S2 — both clearing the `49h` incident outage floor and `72h` S1 cap-revision trigger.
- **Drained-segment rotation:** Active files roll over at `OPENCODE_OUTBOX_DEFAULT_SEGMENT_MAX_BYTES` (`32 MiB`) via `renameSync` + `fsyncDirectory` into `<stem>.seg-<seq>.jsonl`. `currentBytes()` sums the active file plus every unpruned rotated segment; undrained bytes are never silently overwritten or evicted. Drained segments are unlinked only via explicit `pruneDrainedSegments(upToSequence)` acknowledgment.
- When an append would push total undrained bytes above `maxBytes`, `createOpencodeTelemetryOutbox().append()` throws `OpencodeOutboxFullError` (`opencode_outbox_full`), failing closed and blocking new OpenCode inference requests for the affected host until drained.
- All string fields across active and rotated segments are sanitized through `redactEmailAddresses` (scrubbing `sk-or-` keys and email addresses), stripped of control chars plus `\u2028`/`\u2029` line separators, and pseudonymized on `USER_ID_KEYS_LOWER` before JSONL serialization.
- **At-rest path qualification (CLO C6 / `#13173`):** `/var/lib/soleur/opencode-telemetry-outbox` currently sits on the root filesystem rather than the LUKS-encrypted `/mnt/data` volume. Zero live rows are written while flags are `0`; do not claim LUKS at-rest encryption for this outbox until runtime bind-mounting onto `/mnt/data` is wired and verified in Stage-3 PR D. See capacity results in `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md`.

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
