---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
package: W10
protocol: knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md
capacity_verdict: HOST_LOCAL_MEASURED_SUPABASE_EBS_UNVERIFIED
created: 2026-12-22
updated: 2026-12-22
---

# W10 Capacity Measurement Results (Genuine Readings)

> **Honest Verdict:** Local host-device outbox `fsync` and per-attempt broker UDS worker turnaround were measured genuinely on `2026-12-22` via `apps/web-platform/scripts/opencode-capacity-measure.mts --mode=host-local` and `apps/web-platform/test/opencode-cap-ledger-capacity.test.ts`. **Database `fsync` / WAL / FPI / `pg_stat_io` / `pg_stat_activity` capacity on Supabase EBS-backed compute remains `UNVERIFIED`** (`--mode=supabase-ebs` exited `3` fail-closed with `OPENCODE_W10_SUPABASE_EBS_URL` unset) and remains a mandatory PR D entry gate.

## 1. Host-Device & Broker Sidecar Measurements (`--mode=host-local`)

- **Command:** `cd apps/web-platform && ./node_modules/.bin/tsx scripts/opencode-capacity-measure.mts --mode=host-local`
- **Outbox synchronous `writeSync` + `fsyncSync(fd)` + dir fsync (`n = 50`):**
  - Payload size: `579 bytes/event` (`28,938 bytes` total)
  - Latency: **`p50 = 0.291 ms`**, **`p95 = 1.160 ms`**, **`p99 = 5.958 ms`** (well below `50 ms` p99 protocol threshold)
  - Overflow enforcement: `OpencodeOutboxFullError` fail-closed verified in `test/opencode-cap-ledger-capacity.test.ts` (2/2 PASS)
- **Broker per-attempt UDS worker bind + close (`n = 20`):**
  - Turnaround latency: **`p50 = 0.542 ms`**, **`p95 = 1.053 ms`**, **`p99 = 6.464 ms`**
  - Slot allocation uniqueness (`n = 500`): `500/500` unique socket paths & 256-bit `capabilityToken`s, `500/500` CFO equation invariants verified
- **Supabase EBS DB leg (`--mode=supabase-ebs`):**
  - Exit code: `3` (`REFUSED: OPENCODE_W10_SUPABASE_EBS_URL is unset; DB capacity remains UNVERIFIED.`)
  - Status: **`UNVERIFIED`** (mandatory PR D gate)
