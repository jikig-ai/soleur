---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
package: W10
protocol: knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md
capacity_verdict: HOST_LOCAL_MEASURED_S2_OUTBOX_CAP_FAIL_SUPABASE_EBS_UNVERIFIED
created: 2026-12-22
updated: 2026-12-23
---

# W10 Capacity Measurement Results (Genuine Readings)

> **Honest Verdict:** Local host block-device outbox `fsync`, exact `64 MiB` overflow refusal, protocol-rate S1/S2 outage-buffer retention hours, and per-attempt broker UDS worker turnaround/FD accounting were measured genuinely on real block storage (`ext4` / `stat -f -c %T` = `ext2/ext3` under `/var/tmp`, rejecting `tmpfs`/`ramfs` fail-closed with exit `2`) via `apps/web-platform/scripts/opencode-capacity-measure.ts --mode=host-local --outbox-dir=<abs-block-device-path> --iterations=100` and `apps/web-platform/test/opencode-cap-ledger-capacity.test.ts`.
>
> - **Outbox `fsync` & `64 MiB` overflow refusal:** **PASS** (`p99 = 10.355 ms <= 60 ms`; exact `64 MiB` fail-closed refusal with zero silent drops).
> - **Outage-buffer retention at `64 MiB` cap (`w10-measurement-protocol.md` §2 & §3.3 rates):** **S1 WARN (`triggersOd12CapRevisionWarn = true`, `< 72 h` OD-12 cap-revision trigger)** and **S2 FAIL (`exceeds49hFloorAtS1AndS2 = false`, `17.9 h < 49 h` measured; `8.4 h < 49 h` at conservative `1.2 KiB/event`)**. **Mandatory Stage-3 PR D gate:** Stage-3 PR D MUST raise the host-local outbox cap (e.g., `256–512 MiB` under `OD-12`) and/or implement drained-segment rotation before production customer enablement.
> - **Supabase EBS DB leg:** **`UNVERIFIED`** (`--mode=supabase-ebs` exits `3` unconditionally in Stage-2 PR C even when `OPENCODE_W10_SUPABASE_EBS_URL` is populated) and remains a mandatory PR D entry gate.

## 1. Host Block-Device & Broker Sidecar Measurements (`--mode=host-local`, real `ext4` block storage)

- **Command:** `cd apps/web-platform && npx tsx scripts/opencode-capacity-measure.ts --mode=host-local --outbox-dir=/var/tmp/opencode-w10-reverify-$$ --iterations=100` (scratch directory removed immediately after run)
- **Target filesystem:** `/var/tmp` on real block storage (`stat -f -c %T` = `ext2/ext3`); `--outbox-dir=/tmp` (`tmpfs`) refused fail-closed with exit `2`.
- **Outbox synchronous `writeSync` + `fsyncSync(fd)` + dir `fsync` (`n = 100`):**
  - Payload size: **`579 bytes/event`** (`57,907 bytes` total across 100 events)
  - Latency: **`p50 = 2.297 ms`**, **`p95 = 5.033 ms`**, **`p99 = 10.355 ms`** (`meetsProtocolBudget = true`, well below the **`60 ms`** p99 protocol budget in `w10-measurement-protocol.md` §3.3)
  - Exact `64 MiB` (`67,108,864 bytes`) overflow refusal: **`outboxOverflow64MiBRefusedCleanly = true`** (pre-filled `67,108,736 bytes`, append threw `OpencodeOutboxFullError`, file length unchanged at `67,108,736 bytes`, zero silent drops, mirrored via `reportSilentFallback`)
- **Outage-buffer retention vs 49-hour incident floor and 72-hour `OD-12` cap-revision trigger (`w10-measurement-protocol.md` §2 & §3.3 rates):**
  - Protocol arrival rates:
    - S1 steady (`12 req/min × 1440 min/day × 3 events/req`): **`51,840 events/day`**
    - S2 3× burst (`36 req/min × 1440 min/day × 3 events/req`): **`155,520 events/day`**
  - Measured payload (`579 bytes/event` -> `115,904` events in `64 MiB`):
    - S1 retention: **`53.7 hours`** — **WARN** (`< 72 h` `OD-12` cap-revision trigger, `triggersOd12CapRevisionWarn = true`; exceeds `49 h` floor by `+4.7 h`)
    - S2 retention: **`17.9 hours`** — **FAIL** (`< 49 h` incident floor, `exceeds49hFloorAtS1AndS2 = false`)
  - Conservative protocol projection (`1.2 KiB/event` = `1,228.8 bytes/event` -> `54,613` events in `64 MiB`):
    - S1 retention: **`25.3 hours`** — **WARN + FAIL** (`< 72 h` and `< 49 h`, `triggersOd12CapRevisionWarn = true`)
    - S2 retention: **`8.4 hours`** — **FAIL** (`< 49 h`, `exceeds49hFloorAtS1AndS2 = false`)
  - **Stage-3 PR D remediation required before enablement:** Raise the `OD-12` host-local outbox cap (e.g., `256–512 MiB` on `/mnt/data`, `1.25%–2.5%` of the 20 GB volume) and/or add drained-segment rotation (verified under S4a/S4b soak) so both S1 and S2 exceed the `49 h` incident outage floor with headroom before enabling hosted OpenCode traffic.
- **Broker per-attempt UDS worker bind + close (`n = 20`):**
  - Turnaround latency: **`p50 = 1.155 ms`**, **`p95 = 2.202 ms`**, **`p99 = 14.079 ms`**
  - Open file descriptors (`/proc/self/fd`): `before = 40`, `peak = 41`, `after = 40`, **`fdLeakDelta = 0`**
  - Slot allocation uniqueness (`n = 500`, `test/opencode-cap-ledger-capacity.test.ts`): `500/500` unique socket paths & 256-bit `capabilityToken`s, `500/500` CFO equation invariants verified
- **Supabase EBS DB leg (`--mode=supabase-ebs`):**
  - Exit code: `3` (`REFUSED: --mode=supabase-ebs benchmark driver is not wired in Stage-2 PR C; Supabase EBS DB capacity remains UNVERIFIED.`)
  - Status: **`UNVERIFIED`** (mandatory PR D gate)
