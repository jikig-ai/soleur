---
feature: feat-openrouter-hosted-opencode
issue: 14404
pr: 14403
packages: [W10, W17, W18]
status: stage2-prc-separated-baselines-recorded
created: 2026-12-22
updated: 2026-12-22
---

# OpenCode Telemetry Quota & Headroom Evidence

> **Separation Mandate (CTO/CFO `DS-12`):** This evidence record separates database ledger capacity (`W10`), host-local durable outbox limits (`W17`/`W10`), and external-sink quota monitoring (`W18`) into three distinct sections. All PR C monitors are **BORN-PAUSED / UNARMED** (`$0.00` external spend).

## §database-ledger

- **Owner:** `W10` (Data Engineering)
- **Protocol:** `knowledge-base/project/specs/feat-openrouter-hosted-opencode/evidence/w10-measurement-protocol.md` (CTO + CFO signed off `2026-12-22`)
- **Live Supabase EBS Status:** `UNVERIFIED` — PR C does not mutate or benchmark live production/dev Supabase compute; authoritative `pg_stat_wal`, `pg_stat_io`, `pg_stat_activity`, and checkpoint benchmarks remain a mandatory PR D entry gate.

## §host-local-outbox

- **Owner:** `W17` (implementation & technical limit record `w17-outbox-v1`) + `W10` (independent host-device measurement)
- **Technical Limit Record:** `OPENCODE_OUTBOX_LIMIT_VERSION = "w17-outbox-v1"`, default hard ceiling `OPENCODE_OUTBOX_DEFAULT_MAX_BYTES = 67,108,864` (`64 MiB`; `OD-12` target retention `7d` / `64 MiB`, fail-closed `OpencodeOutboxFullError` on overflow).
- **Verified Behavior:** Synchronous `writeSync` + `fsyncSync(fd)` + directory fsync, `sk-or-` and email scrubbing, control/U+2028/U+2029 stripping, and hard cap refusal verified in `apps/web-platform/test/opencode-production-observability.test.ts` (4/4 PASS). Host-device `fsync` & broker-sidecar spawn benchmarks recorded in `evidence/w10-capacity-results.md`.

## §external-sink

- **Owner:** `W18` (Observability Engineering — Better Stack Logs & Sentry external sinks ONLY)
- **Armed Cost Envelope:** `$0.00/mo` born-paused in PR C; `$1.56–$3.00/mo` armed ceiling gated on CFO + `OD-09` approval (WBS v2.4).
- **Threshold Verification:** `bash scripts/opencode-telemetry-quota-monitor.test.sh` (7/7 real assertions PASS: `OK` `<75%`, `WARN` `>=75%`, `CRITICAL` `>=90%` or `drops > 0`, `CANNOT_ESTABLISH` on missing/non-numeric metrics, xtrace `-x` refused).
- **Live Headroom Reading:** `UNARMED_PR_C` (zero live external sink API calls made in Stage-2 PR C).
