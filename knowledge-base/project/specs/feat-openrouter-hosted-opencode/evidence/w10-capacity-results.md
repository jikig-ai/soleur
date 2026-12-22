---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
package: W10
protocol: knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md
capacity_verdict: HOST_LOCAL_MEASURED_SUPABASE_EBS_UNVERIFIED
created: 2026-12-22
updated: 2026-12-23
---

# W10 Capacity Measurement Results (Genuine Readings)

> **Honest Verdict:** Local host block-device outbox `fsync`, exact `64 MiB` overflow refusal, S1/S2 outage-buffer retention hours, and per-attempt broker UDS worker turnaround/FD accounting were measured genuinely on real block storage (`/dev/mapper/shared`, `ext4` / `stat -f -c %T` = `ext2/ext3`, rejecting `tmpfs`/`ramfs` fail-closed with exit `2`) via `apps/web-platform/scripts/opencode-capacity-measure.mts --mode=host-local --outbox-dir=<block-device-path> --iterations=100` and `apps/web-platform/test/opencode-cap-ledger-capacity.test.ts`. **Database `fsync` / WAL / FPI / `pg_stat_io` / `pg_stat_activity` capacity on Supabase EBS-backed compute remains `UNVERIFIED`** (`--mode=supabase-ebs` exits `3` unconditionally in Stage-2 PR C even when `OPENCODE_W10_SUPABASE_EBS_URL` is populated) and remains a mandatory PR D entry gate.

## 1. Host Block-Device & Broker Sidecar Measurements (`--mode=host-local`, real `ext4`/LUKS)

- **Command:** `cd apps/web-platform && ./node_modules/.bin/tsx scripts/opencode-capacity-measure.mts --mode=host-local --outbox-dir=/data/.../.w10-tmp --iterations=100`
- **Target filesystem:** `/dev/mapper/shared` (`ext4`, LUKS-backed; `stat -f -c %T` = `ext2/ext3`); `--outbox-dir=/tmp` (`tmpfs`) refused fail-closed with exit `2`.
- **Outbox synchronous `writeSync` + `fsyncSync(fd)` + dir `fsync` (`n = 100`):**
  - Payload size: **`579 bytes/event`** (`57,907 bytes` total across 100 events)
  - Latency: **`p50 = 1.023 ms`**, **`p95 = 1.915 ms`**, **`p99 = 11.912 ms`** (well below the **`60 ms`** p99 protocol budget in `w10-measurement-protocol.md`)
  - Exact `64 MiB` (`67,108,864 bytes`) overflow refusal: **`outboxOverflow64MiBRefusedCleanly = true`** (pre-filled `67,108,736 bytes`, append threw `OpencodeOutboxFullError`, file length unchanged at `67,108,736 bytes`, zero silent drops, mirrored via `reportSilentFallback`)
- **Outage-buffer retention vs 49-hour incident floor (`64 MiB` at `579 bytes/event` = `115,904` events):**
  - S1 (`100 req/day` × 3 events/req = `300 events/day`): **`9,272.3 hours`** (`> 49 h` floor)
  - S2 (`1,000 req/day` × 3 events/req = `3,000 events/day`): **`927.2 hours`** (`> 49 h` floor)
- **Broker per-attempt UDS worker bind + close (`n = 20`):**
  - Turnaround latency: **`p50 = 0.452 ms`**, **`p95 = 1.266 ms`**, **`p99 = 8.496 ms`**
  - Open file descriptors (`/proc/self/fd`): `before = 40`, `peak = 41`, `after = 40`, **`fdLeakDelta = 0`**
  - Slot allocation uniqueness (`n = 500`, `test/opencode-cap-ledger-capacity.test.ts`): `500/500` unique socket paths & 256-bit `capabilityToken`s, `500/500` CFO equation invariants verified
- **Supabase EBS DB leg (`--mode=supabase-ebs`):**
  - Exit code: `3` (`REFUSED: --mode=supabase-ebs benchmark driver is not wired in Stage-2 PR C; Supabase EBS DB capacity remains UNVERIFIED.`)
  - Status: **`UNVERIFIED`** (mandatory PR D gate)
