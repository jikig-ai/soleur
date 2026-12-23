---
title: "W10 Capacity Measurement Results — Stage-2.5a (Host-Local 512 MiB Outbox + Live soleur-dev Supabase EBS)"
date: 2026-12-23
issue: 14404
related_issues: [13980]
status: active
protocol: knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md
---

# W10 Capacity Measurement Results — Stage-2.5a (`#14404`)

**Harness:** `apps/web-platform/scripts/opencode-capacity-measure.ts`
**Outbox Limit Version:** `w17-outbox-v2` (`512 MiB` / `536,870,912` bytes default hard cap; `32 MiB` segment rollover + explicit `pruneDrainedSegments()`, zero silent overwrite of undrained events)
**External Spend:** `$0.00` (zero live OpenRouter calls; strictly dark flags `FLAG_OPENCODE_OPENROUTER_BYOK=0`, `FLAG_OPENCODE_ENGINE=0`)

---

## 1. Host-Local Outbox & Broker Sidecar Measurement (`--mode=host-local`)

Executed on `2026-12-23T19:55:59Z` against real block storage (`ext2/ext3` / ext4, `--iterations=100`, refused `tmpfs`/`ramfs` fail-closed).

| Metric | Measured Value | Protocol Threshold (`w10-measurement-protocol.md` §3.3) | Verdict |
|---|---:|---:|---|
| Outbox filesystem | `ext2/ext3` (real block storage) | Non-`tmpfs`/non-`ramfs` | **PASS** |
| Outbox cap (`OPENCODE_OUTBOX_DEFAULT_MAX_BYTES`) | `512 MiB` (`536,870,912 B`, `2.50%` of `20 GiB`) | `256–512 MiB` (`<= 2.5%` of `20 GiB`) | **PASS** |
| `fsync` p50 / p95 / p99 | `1.600 ms` / `3.826 ms` / `7.985 ms` | `p99 <= 60 ms` | **PASS** |
| Exact `512 MiB` fail-closed overflow refusal (`truncateSync`) | `true` (`OpencodeOutboxFullError`, zero silent drops) | Fail-closed, zero silent drops | **PASS** |
| Explicit drained-segment rotation & `pruneDrainedSegments()` | `true` (`linkSync` + `unlinkSync` + `fsyncDirectory`; overwrite-proof POSIX rotation) | Zero overwrite of undrained bytes | **PASS** |
| Measured event size (`100` events) | `579 B/event` (`57,907 B` total) | Reference | Recorded |
| Outage buffer S1 (`51,840 ev/d`, measured `579 B/ev`) | **`429.3 h`** | `>= 49h` floor & `>= 72h` S1 revision trigger | **PASS** |
| Outage buffer S2 (`155,520 ev/d`, measured `579 B/ev`) | **`143.1 h`** | `>= 49h` incident outage floor | **PASS** |
| Outage buffer S1 (conservative `1.2 KiB/ev`) | **`202.3 h`** | `>= 49h` floor & `>= 72h` S1 revision trigger | **PASS** |
| Outage buffer S2 (conservative `1.2 KiB/ev`) | **`67.4 h`** | `>= 49h` incident outage floor | **PASS** |
| Broker UDS worker spawn+close p50 / p95 / p99 (`20` samples) | `1.839 ms` / `3.193 ms` / `16.124 ms` | Bounded turnaround | **PASS** |
| Open FD delta (`before=40`, `peak=41`, `after=40`) | `0` | `0` leaked FDs | **PASS** |

**Host-local verdict:** **PASS** — clears the `49h` incident outage floor and `72h` `OD-12` S1 cap-revision trigger under both measured (`579 B/ev`) and conservative (`1.2 KiB/ev`) event-size projections (remediating the Stage-2 PR C `64 MiB` S2 failure of `17.9h` / `8.4h`).

---

## 2. Live Supabase EBS Database Measurement (`--mode=supabase-ebs` on `soleur-dev`)

Executed on `2026-12-23T19:58:53Z` against `soleur-dev` (`aws-0-eu-west-1.pooler.supabase.com`, Supabase Micro `87 MB/s` disk I/O / `1 GB` RAM — strictly weaker/conservative vs production `soleur-web-platform` `ci_small` `174 MB/s` / `2 GB` RAM; PostgreSQL `17.6`). Workload: `30` full committed cap-ledger lifecycles (`90` logical committed RPC transactions: `reserve_opencode_cap` -> `mark_opencode_cap_dispatched` -> `settle_opencode_cap`; first `15` sequential S1 steady shape, second `15` concurrency=3 burst shape on a single workspace), with pool warm-up (`SELECT 1` x 3) and baseline RTT sampling before timing.

| Metric | Measured Value | Protocol Threshold (`w10-measurement-protocol.md` §3.1) | Verdict |
|---|---:|---:|---|
| Target compute & PG version | `soleur-dev` Micro (`PG 17.6`, `eu-west-1`) | Non-loopback, non-prod Supabase EBS | **PASS** |
| Baseline `SELECT 1` WAN RTT (9 samples) | `p50=42.994 ms`, `p95=45.487 ms`, `p99=45.487 ms` | Reference (dev workstation -> `eu-west-1`) | Recorded |
| WAL write rate (`pg_stat_wal`, `262,552 B / 5.717 s`) | **`0.0438 MiB/s`** | `<= 2.0 MiB/s` PASS (`> 5.0` FAIL) | **PASS** |
| DB disk I/O (`pg_stat_io`, `196,608 B / 5.717 s`) | **`0.0344 MB/s`** (SI; `0.0328 MiB/s`) | `<= 25 MB/s` PASS (`> 50` FAIL) | **PASS** |
| Full-page images per tx (`26 / 90`) | **`0.289 FPI/tx`** | `<= 3.0` steady / `<= 6.0` burst PASS | **PASS** |
| Physical write amplification (`pg_stat_wal` + `pg_stat_checkpointer`) | **`2.85 KiB/tx`** *(WAL only; 0 checkpoints in 5.7s window)* | `<= 64 KiB/tx` PASS | **PASS (WAL-only)** |
| Checkpoint sync time / forced checkpoints (`pg_stat_checkpointer`) | **`UNMEASURED`** (`0` timed / `0` forced checkpoints in 5.717 s window) | `< 500 ms` & `0` forced PASS | **UNMEASURED** |
| Deadlocks (`pg_stat_database`) | **`0`** | `0` PASS | **PASS** |
| Hot exposure query `EXPLAIN (ANALYZE, BUFFERS)` Seq Scans | **`0`** | `0` PASS | **PASS** |
| Leaked `RESERVED` rows post-run | **`0`** | `0` PASS | **PASS** |
| Peak active connections (`pg_stat_activity`) | `17` | `<= 60%` of Micro pool ceiling | **PASS** |
| RPC commit latency (client-observed over 43ms WAN RTT, 90 samples) | `p50=88.110 ms`, `p95=97.300 ms`, **`p99=344.913 ms`** | `p50 <= 25 ms`, `p95 <= 80 ms`, `p99 <= 200 ms` PASS (`200–350 ms` WARN, `> 350 ms` FAIL) | **WARN** |

**Supabase EBS DB verdict:** **`WARN`** (`rpcCommitP99Ms=344.913 > 200.0 WARN`, `< 350.0` FAIL; all 8 measured server-side PG 17 I/O, WAL, FPI, WAL-only write-amp, deadlock, index-scan, connection, and leak metrics **PASS** with 10x–760x headroom; checkpoint sync time is **`UNMEASURED`** with `0` timed / `0` forced checkpoints in the 5.717 s window).

**Root-cause note on `rpcCommitP99Ms` `WARN`:** The `p50` (`88.11 ms`) and `p95` (`97.30 ms`) include `~43 ms` of developer-workstation public-internet WAN RTT to `eu-west-1` (yielding `~45 ms` p50 / `~52 ms` p95 estimated server-side commit time). The single `p99` tail sample (`344.913 ms`) occurred during the concurrency=3 burst where all 3 concurrent transactions targeted the **same** workspace and serialized sequentially on `pg_advisory_xact_lock('opencode_cap:' || workspace_id || ':' || period)` over WAN RTT. Per CFO W10 verdict discipline, `supabaseEbsDbVerdict` is recorded honestly as **`WARN`** (not promoted to `PASS` on WAN latency); Stage-3 PR D pre-enablement re-runs `--mode=supabase-ebs` across multi-workspace fleet concurrency from Hetzner `hel1` (or verifies `p99 <= 200 ms` under sustained S2 soak) with zero Supabase tier upgrade needed (`$0.00` incremental spend; WAL/disk I/O sit at `< 2.5%` of Micro limits).

---

## 3. Outbox At-Rest & Sink Notes (CLO C6 / CFO Alignment)

- **Disk footprint:** `512 MiB` is `2.50%` of the existing `20 GiB` `workspaces-luks` volume (`$1.24/mo`, `$0.00/mo` incremental cost).
- **Better Stack Logs PAYG envelope (`W18`):** A full `512 MiB` (`0.5 GiB`) post-outage drain fits inside `W18`'s 1–2 whole-GB Better Stack Logs Europe PAYG allowance (`$0.60–$1.20/mo`, `$1.56–$3.00/mo` armed ceiling).
- **At-rest mount qualification (CLO C6 / `#13173`):** Runtime mount of `/var/lib/soleur/opencode-telemetry-outbox` onto `/mnt/data` (`workspaces-luks`) is a Stage-3 PR D deployment prerequisite; zero live rows are written while `FLAG_OPENCODE_OPENROUTER_BYOK=0` and `FLAG_OPENCODE_ENGINE=0`.
