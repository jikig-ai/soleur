---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
package: W10
ac: N02
status: cto-cfo-signed-off-2026-12-22
capacity_verdict: UNVERIFIED
created: 2026-12-22
updated: 2026-12-22
---

# W10 Quantified Measurement Protocol — Database, Sibling-Broker & Host-Outbox Capacity

> **Capacity Verdict (`PERF-05` invariant):** **UNVERIFIED.** Signing off this protocol unlocks `W10` from `UNESTIMATED` to a quantity-based PR C work package (`2.5–4.5d`) so engineering can build and execute the harness in PR C. Capacity flips from `UNVERIFIED` to `VERIFIED` **only** after genuine measurements execute against the target topology in PR C and pass every threshold below without exception. Vendor tier upgrades remain separate CFO + Operator spend decisions.

## 1. Fixed Test Topology & Baseline Hardware (Live `expenses.md` Reference)

| Surface | Target Instance / Hardware | Authoritative Baseline Specs (`knowledge-base/operations/expenses.md`) |
|---|---|---|
| Production App Postgres | Supabase Pro — `soleur-web-platform` (`ci_small`, Small compute) | 2 GB RAM, 2 ARM/shared vCPU, **174 MB/s baseline disk I/O** (2× Micro's 87 MB/s; ADR-260 mitigated EBS I/O exhaustion). **Measurement discipline:** `soleur-dev` runs on **Micro (`87 MB/s`, 1 GB RAM)** — strictly weaker than prod `ci_small`, so a PASS on `soleur-dev` is conservative for throughput/I/O while local NVMe PG 17 (`public.ecr.aws/supabase/postgres:17.6.1.167`) is permitted ONLY for WAL/FPI/query-plan instrumentation and is **strictly forbidden as sole certification for DB `fsync` p99, disk I/O MB/s, or checkpoint sync time** (those MUST be measured on Supabase EBS-backed compute). |
| Web + Sibling Broker Host | Hetzner `cx33` (`web-1`: 4 vCPU, 8 GB RAM, 80 GB SSD) / `cpx22` (`web-2`: 2 vCPU, 4 GB RAM, 80 GB SSD, `approved-not-billing`) | Bound to the **stricter `cpx22` floor** (2 vCPU, 4 GB RAM, no swap) so results hold across both `web-1` and `web-2` (`ADR-143`). |
| Persistent Outbox Volume | Hetzner LUKS-encrypted block volume (`/mnt/data`, 20 GB `workspaces-luks`) | Mode `0700` dir / `0600` JSONL files (`W17`); rolling cap `min(7d, 64 MiB)` (`OD-12`), with explicit drained-rotation vs undrained fail-closed assertions below. |
| Sibling Broker Container | `soleur-opencode-broker` (same digest-pinned `soleur-web-platform` image, `UID/GID 1002:1002`) | Rootless supervisor `opencode-broker-supervisor.mjs` forking fresh per-operation/per-attempt OS workers (`opencode-broker-sidecar.mjs`) over length-prefixed binary UDS framing `0x01`–`0x08` (`T43`). |

## 2. Workload & Concurrency Matrix (Fixed Scenarios)

All scenarios use synthetic payloads (`$0.00` external OpenRouter spend, local deterministic upstream stub mimicking streaming SSE chunks and realistic 400–2500ms latency):

| Scenario | Tenants / Partners | Concurrent Active Sessions | Peak Request Arrival Rate | Retry / Reconciliation Multiplier | Run Duration |
|---|---|---|---|---|---|
| **S1 — Design-Partner Steady** | 3 tenants (`OD-06` cohort cap) | 6 concurrent sessions (2/tenant) | 12 model requests/min (0.2 req/s) | `1×` (clean reserve → dispatch → settle) | 15 min sustained |
| **S2 — 3× Peak Burst** | 3 tenants | 18 concurrent sessions (6/tenant) | 36 model requests/min (0.6 req/s) | `1×` + mixed streaming/cancel/rotate | 10 min sustained |
| **S3 — Failure & Reconciliation Storm** | 3 tenants | 18 concurrent sessions | 36 model requests/min | **`3×` and `5×`** state-transition amplification (timeout → `RECONCILIATION_REQUIRED`, idempotent duplicate delivery replays, concurrent cap reads, withdrawal mid-flight) | 10 min sustained |
| **S4a — Outbox Drained Rotation Soak** | 3 tenants | 18 concurrent sessions | 60 outbox events/sec (3× pre-reservation/pre-dispatch/post-dispatch + telemetry heartbeats; ~4.22 MiB/min at 1.2 KiB/event) | `5×` flush/rotation stress reaching natural `64 MiB` rollover (~15.2 min) | **18 min sustained** (guarantees `≥ 75 MiB` written → natural rollover past `64 MiB` with zero forced hack) |
| **S4b — Outbox Undrained Fail-Closed Test** | 3 tenants | 18 concurrent sessions | Sink paused (Vector/Better Stack unreachable) until undrained bytes reach `64 MiB` cap | `1×` | Bounded (~16 min or scaled test cap with parity proof against `64 MiB` limit) |

*Note on automatic upstream retries:* Automatic upstream model retries remain **forbidden** (`attempts > 1` is a hard mismatch per `T41`); the `3×`/`5×` multipliers in S3/S4 measure **DB/outbox reconciliation, idempotency replay, and lifecycle retry traffic**, never duplicate upstream inference calls.

## 3. Required Measurements & Quantitative Pass/Fail Thresholds

### 3.1 PostgreSQL Storage, WAL, FPI, Disk I/O, Pool Ceiling & Latency (Migrations `207`–`211`)

Measured via valid PG 17 views (`pg_stat_wal`, `pg_stat_io`, `pg_stat_checkpointer`, `pg_stat_user_tables`, `pg_stat_activity`), `EXPLAIN (ANALYZE, BUFFERS)`, and application-side transaction timing across all tables introduced by migrations `207`–`211` (`api_key_versions`, `api_key_leases`, `api_key_lifecycle_events`, `opencode_residency_policies`, `opencode_residency_events`, `customer_authorization_grants`, `customer_authorization_events`, `customer_authorization_receipts`, `agent_engine_runs.binding`, `agent_engine_events`, `opencode_budget_policies`, `opencode_cap_reservations`, `opencode_cap_events`, `opencode_usage_events`):

| Metric | Valid PG 17 Measurement Method | PASS Threshold | WARN (Review Trigger) | FAIL (Blocks PR C Capacity Sign-Off) |
|---|---|---|---|---|
| WAL generation rate (S2 burst) | `pg_stat_wal.wal_bytes` delta / elapsed sec | `≤ 2.0 MiB/s` (`≤ 1.2%` of 174 MB/s Small disk baseline) | `> 2.0` to `≤ 5.0 MiB/s` | `> 5.0 MiB/s` or `> 15%` incremental WAL share vs existing prod baseline |
| Total DB disk I/O throughput (ADR-260 check) | `pg_stat_io` (`(reads + writes + extends) * op_bytes / elapsed_s` + `fsync_time`) measured on **Supabase EBS-backed compute** (never local NVMe alone) | Peak `≤ 25 MB/s` (`≤ 14%` of `174 MB/s` `ci_small` baseline; `≤ 29%` of `87 MB/s` dev Micro) | `25–50 MB/s` | `> 50 MB/s` or EBS I/O credit depletion / `fsync` stall |
| Full-page images (FPI) per tx | `pg_stat_wal.wal_fpi` / total OpenCode logical tx | `≤ 3.0` FPI/tx steady, `≤ 6.0` FPI/tx burst | `> 6.0` to `≤ 10.0` | `> 10.0` FPI/tx or checkpoint-induced spike causing `fsync` p99 breach |
| Non-HOT tuple & physical write amplification | (a) `pg_stat_user_tables`: `(n_tup_ins + n_tup_upd - n_tup_hot_upd) / logical_writes`; (b) physical bytes/tx: `(pg_stat_wal.wal_bytes + pg_stat_checkpointer.buffers_written * 8192) / logical_tx`; (c) `EXPLAIN (ANALYZE, BUFFERS)` `shared dirtied + written` pages per hot RPC | Non-HOT ratio `≤ 5×`; physical write `≤ 64 KiB/tx`; `0` seq scans on hot lookup RPCs | Non-HOT `5–8×` or `64–128 KiB/tx` | Non-HOT `> 8×`, `> 128 KiB/tx`, or any seq scan on hot lookup RPCs |
| Checkpoint sync time (EBS-backed) | `pg_stat_checkpointer.write_time` + `sync_time` + `num_requested` (measured on Supabase EBS-backed compute, never local NVMe alone) | `sync_time < 500 ms` per checkpoint; `0` forced checkpoints | `500–1500 ms` | `> 1500 ms` or forced `num_requested` checkpoints during S2/S3 |
| Reservation + settlement commit `fsync` latency (S2/S3, EBS-backed) | Client-observed RPC latency (p50 / p95 / p99) on Supabase EBS-backed compute (never local NVMe alone) | p50 `≤ 25 ms`, p95 `≤ 80 ms`, p99 `≤ 200 ms` | p99 `200–350 ms` | p99 `> 350 ms` or any lock-timeout/deadlock under S3 `5×` contention |
| DB connection & Supavisor pool ceiling (fork-per-attempt broker) | `pg_stat_activity` peak active+idle sessions across app + forked `soleur-opencode-broker` workers vs `ci_small` / Supavisor transaction-pool ceiling; pool checkout p99 | Peak `≤ 60%` of pool ceiling; checkout p99 `≤ 25 ms`; `0` leaked connections 5s post-drain | `60–75%` of pool ceiling | `> 75%` of pool ceiling, connection exhaustion, or `≥ 1` leaked connection post-drain |
| Lock wait & serialization aborts (S3) | `pg_stat_database.deadlocks` + `lock_timeout` errors | `0` deadlocks; `0` unhandled lock failures | `1–2` retried `unique_violation` / advisory waits | Any deadlock or leaked `RESERVED` row |

### 3.2 Sibling-Broker (`soleur-opencode-broker`, UID `1002:1002`) Spawn, FD & Reaping

Measured inside the exact `soleur-web-platform` container image under `cpx22`-equivalent cgroup bounds (`--cpus=2 --memory=1024m` for broker slice, leaving `≥ 3 GB` for app + OS):

| Metric | Measurement Method | PASS Threshold | WARN | FAIL |
|---|---|---|---|---|
| Per-attempt OS worker fork+exec + UDS ready latency | Monotonic `hrtime` from control UDS request to `0x02 READY` frame | p50 `≤ 60 ms`, p95 `≤ 150 ms`, p99 `≤ 300 ms` | p99 `300–500 ms` | p99 `> 500 ms` |
| Open file descriptors (supervisor + all active workers) | `/proc/<pid>/fd` peak count during S2/S3 vs `RLIMIT_NOFILE` | Peak `≤ 256` FDs (`≤ 25%` of `1024` soft floor) | `25–50%` of soft limit | `> 50%` of soft limit or monotonic FD growth after drain (`FD leak > 0`) |
| Worker reaping & socket cleanup | `ps` zombie count + `/var/lib/soleur/opencode-broker-sock/a-*.sock` residual count 5s post-scenario | `0` zombies, `0` orphaned sockets | Any socket taking `> 2s` to unlink | `≥ 1` zombie or `≥ 1` orphaned per-attempt socket |
| Broker container peak RSS (`memory.peak`) | cgroup v2 `memory.peak` across S2/S3 (18 concurrent streams) | `≤ 512 MiB` | `512–768 MiB` | `> 768 MiB` or OOM kill |

### 3.3 Host-Device Outbox (`W17`, `/mnt/data` LUKS Volume)

Measured on real ext4/LUKS-backed block storage (never tmpfs-only):

| Metric | Measurement Method | PASS Threshold | WARN | FAIL |
|---|---|---|---|---|
| Per-event JSONL record size | Measured serialized byte length for pre-reservation, pre-dispatch, and post-dispatch records | Mean `≤ 1.2 KiB`, max `≤ 4.0 KiB` | Max `4.0–8.0 KiB` | Max `> 8.0 KiB` or any raw prompt/secret payload present |
| Synchronous file + directory `fsync` latency (S4a) | `hrtime` around `write + fsync(fd) + fsync(dirfd)` at 60 events/s | p50 `≤ 8 ms`, p95 `≤ 25 ms`, p99 `≤ 60 ms` | p99 `60–120 ms` | p99 `> 120 ms` or fail-closed outage false positive during S2 |
| **Drained segment rotation** at `64 MiB` cap (S4a, 18 min `≥ 75 MiB`) | Natural rollover past `64 MiB` with sink healthy/draining; verify rotated segment deletion only after confirmed drain | `0` dropped or corrupted events; total on-disk bytes `≤ 64 MiB + 1 segment` (`~0.31%` of 20 GB volume); rotation pause `≤ 50 ms` | Rotation pause `50–100 ms` | Any dropped/corrupted event, exceeds `64 MiB + 1 segment`, or breaches `/mnt/data` `80%` disk alarm |
| **Undrained outage fail-closed enforcement** (S4b, `T34`/`T41`) | Pause sink until undrained local outbox reaches `64 MiB`; attempt new paid reservation | New paid requests **refused fail-closed** before `64 MiB` is exceeded; **zero silent overwrite/rotation of undrained events**; safe lifecycle (`DELETE`/cancel/erase) remains available | — | Any silent overwrite of undrained events, or any paid request admitted past undrained `64 MiB` cap |
| **Measured outage-buffer retention hours at `64 MiB` cap** (S1/S2 arithmetic check) | Compute `64 MiB / measured_bytes_per_hour` at S1 steady (`12 req/min × 3 × 1.2 KiB = 60.75 MiB/day` → **`~25.3 hours` / `1.05d`** at `64 MiB`, `425.25 MiB` over 7d = `2.1%` of 20 GB) and S2 burst (`~8.4 hours`) | Explicitly recorded in `w10-capacity-results.md` alongside historical 49h Better Stack 402 outage (`expenses.md`, 2026-08-14 = `~124 MiB` at S1) | **`WARN` / `OD-12` cap-revision trigger:** if measured S1 retention at `64 MiB` is `< 72 hours` (expected at `1.2 KiB/event` → `~25.3h`), evaluate raising `OD-12` local cap to `256–512 MiB` (`1.25–2.5%` of 20 GB volume) before PR D | Unmeasured retention hours or unacknowledged `< 49h` outage buffer |

## 4. Reproducible Harness & Sign-Off Rules

1. **Harness deliverable (owned by PR C `W10`):** Committed benchmark script `apps/web-platform/scripts/opencode-capacity-measure.mts` + raw JSON/Markdown evidence committed to `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w10-capacity-results.md`.
2. **Runner duration budget:** Full S1–S4b battery runs in `≤ 70 min` wall clock (single non-CI staging/rehearsal run; deterministic smoke subset runs in `≤ 60 s`).
3. **Escalation on FAIL:** Any FAIL threshold blocks PR C capacity sign-off until either (a) query/index/outbox/broker code is optimized and re-measured to PASS, or (b) a separate CFO + Operator spend approval authorizes a vendor tier upgrade (e.g., Supabase `ci_small` → `ci_medium`, `+$45/mo` *unverified catalog estimate — verify via Supabase billing API before CFO/Operator spend approval*, or Hetzner `web-2` sizing bump).
4. **No double counting:** `W10` owns measurement only; `W17` owns outbox implementation; `W09`/`W44` own SQL/index schema; `W18` owns external Better Stack/Sentry sink monitoring.
