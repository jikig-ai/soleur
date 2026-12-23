# Runbook: Hosted OpenCode Database & Host Capacity Measurement (`W10`)

- **Owner:** Data Engineering (`W10`; CTO & CFO signed-off protocol in `knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md`)
- **Status:** Stage-2 PR C — local host-outbox & broker-sidecar legs runnable offline; authoritative DB `fsync`/WAL/checkpoint verdict remains `UNVERIFIED` until run on Supabase EBS-backed compute (per `w10-measurement-protocol.md` §1).
- **Observability Layer Citation:** Layer 1 (host-local outbox `fsync` p95/p99 and broker sidecar spawn/FD telemetry), Layer 2 (Postgres `pg_stat_wal`, `pg_stat_io`, `pg_stat_bgwriter`, `pg_stat_activity`).

## Execution Procedure

1. **Offline host-device leg (PR C):** Run `cd apps/web-platform && npx vitest run test/opencode-cap-ledger-capacity.test.ts` and `cd apps/web-platform && npx tsx scripts/opencode-capacity-measure.ts --mode=host-local --outbox-dir=<abs-block-device-path>` to measure real block-device `fsync` latency, broker sidecar spawn/FD headroom, S1/S2 outage-buffer retention hours, and `64 MiB` fail-closed outbox enforcement.
2. **Authoritative Supabase EBS leg (PR D gate):** Execute `cd apps/web-platform && npx tsx scripts/opencode-capacity-measure.ts --mode=supabase-ebs` against a Supabase EBS-backed compute instance matching production (`S1` baseline / `S2` burst / `S3` failure-injection) and record raw `pg_stat_wal`, `pg_stat_io`, `pg_stat_activity`, and checkpoint telemetry in `evidence/w10-capacity-results.md`.
3. **Fail-Closed Thresholds:** Do not advance to PR D customer-BYOK enablement unless every `PASS` gate in `evidence/w10-measurement-protocol.md` §3–§4 is satisfied.
