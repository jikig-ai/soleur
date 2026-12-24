# Runbook: Hosted OpenCode Database & Host Capacity Measurement (`W10`)

- **Owner:** Data Engineering (`W10`; CTO & CFO signed-off protocol in `knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md`)
- **Status:** Stage-2.5a — both `--mode=host-local` (`w17-outbox-v2` `512 MiB`) and `--mode=supabase-ebs` (`soleur-dev` Supabase Micro EBS-backed compute) are wired and measured; results recorded in `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md`.
- **Observability Layer Citation:** Layer 1 (host-local outbox `fsync` p95/p99 and broker sidecar spawn/FD telemetry), Layer 2 (Postgres 17 `pg_stat_wal`, `pg_stat_io`, `pg_stat_checkpointer`, `pg_stat_database`, `pg_stat_user_tables`, `pg_stat_activity`).

## Execution Procedure

1. **Host-device leg:** Run `cd apps/web-platform && npx vitest run test/opencode-cap-ledger-capacity.test.ts` and `cd apps/web-platform && npx tsx scripts/opencode-capacity-measure.ts --mode=host-local --outbox-dir=<abs-block-device-path>` to measure real block-device `fsync` latency, broker sidecar spawn/FD headroom, S1/S2 outage-buffer retention hours, and `512 MiB` fail-closed outbox enforcement.
2. **Supabase EBS leg (`soleur-dev`):** Execute `doppler run -p soleur -c dev --only-secrets DATABASE_URL_POOLER -- bash -c 'cd apps/web-platform && npx tsx scripts/opencode-capacity-measure.ts --mode=supabase-ebs --iterations=40'` against `soleur-dev` (refuses loopback and production Supabase refs fail-closed) and record raw PG 17 stat deltas and RPC commit latencies in `knowledge-base/engineering/operations/references/opencode-w10-capacity-results.md`.
3. **Fail-Closed Thresholds:** Do not advance to PR D customer-BYOK enablement unless every `PASS` gate in `w10-measurement-protocol.md` §3–§4 is satisfied.
