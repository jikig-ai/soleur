---
title: "Fix Stage 3 KB semantic 72h OOM soak anchor reset defect"
branch: feat-one-shot-13455-soak-anchor-fix
issue: 13455
closes: []
status: in-progress
date: 2026-12-06
---

# Plan: Fix Stage 3 KB Semantic 72h OOM Soak Anchor Reset Defect (`Ref #13455`)

## Problem

`scripts/followthroughs/kb-semantic-oom-soak-13311.sh` queries `ANCHOR_SQL` with `ORDER BY dt DESC LIMIT 1`. Because `apps/web-platform/infra/ci-deploy.sh` runs `run_kb_semantic_canary_probe` on every production deploy (72 `verdict=ok` rows across 36 deploys × 2 web hosts between `2026-12-03 19:47:48 UTC` and `2026-12-06 14:55:51 UTC`), `ORDER BY dt DESC LIMIT 1` selects the newest routine deploy (`age_s = 6507s`) and resets the 72h soak clock on every deploy to `main`. The follow-through tracker `#13455` can never exit `0` unless deploys freeze for 72 straight hours.

## CTO Ruling (2026-12-06)

- **T1 (soak anchor fix):** Change `ANCHOR_SQL` from `ORDER BY dt DESC LIMIT 1` to `ORDER BY dt ASC LIMIT 1` (earliest `verdict=ok` row in the 30-day hot+archive window), add an immediate post-anchor regression check failing closed (`exit 1`) on any `SYSLOG_IDENTIFIER:"ci-deploy"` row at `dt >= parseDateTime64BestEffort('${ANCHOR_TS}', 6, 'UTC')` containing `KB_SEMANTIC_CANARY_PROBE verdict=` without `KB_SEMANTIC_CANARY_PROBE verdict=ok` (before the 72h age gate so mid-soak regressions fail fast), and keep `OOM_SQL` anchored at `parseDateTime64BestEffort('${ANCHOR_TS}', 6, 'UTC')`.
- **T2 (`run_kb_semantic_canary_probe` promotion):** Promote to deploy-blocking in a separate follow-up PR **after** `#13455` passes (`>= 2026-12-06T20:37:00Z`), keeping `probe_absent` and `#4941` infra exit codes (`124/125/126/127/137/143`) non-blocking.

## Scope

- `scripts/followthroughs/kb-semantic-oom-soak-13311.sh`
- `scripts/followthroughs/kb-semantic-oom-soak-13311.test.sh`
- No production code or workflow files modified (read-only follow-through verification probe only).
- Does NOT close `#13455` (`closes: []`); `#13455` closes only at/after `2026-12-06T20:37:00Z` once the merged script exits `0`.

## Observability

- **signal:** `scripts/followthroughs/kb-semantic-oom-soak-13311.sh` stdout/exit code (`0=PASS`, `1=FAIL`, `2=NOT YET`, `3=CANNOT ESTABLISH`) emitted by `.github/workflows/scheduled-followthrough-sweeper.yml` and read-only operator runs.
- **layer:** Better Stack ClickHouse (`remote($BS_TABLE) UNION ALL s3Cluster(primary, $BS_TABLE_S3)`) + Sentry Events API (`container-restart-monitor`, `kb-semantic-search`), both verified fail-closed without SSH.
- **failure_modes:**
  - Anchor query resets on new deploy -> prevented by `ORDER BY dt ASC LIMIT 1` pinned in `kb-semantic-oom-soak-13311.test.sh`.
  - Subsequent deploy breaks canary probe after earliest `verdict=ok` -> caught fail-closed (`exit 1`) by post-anchor `bad_count` query before the 72h age gate.
  - Better Stack / Sentry transport or parse error -> fails closed to `exit 3` (`CANNOT ESTABLISH`), never false `PASS`.
- **discoverability_test.command:** `bash scripts/followthroughs/kb-semantic-oom-soak-13311.test.sh`
- **owner:** Engineering (`#13455`, `Ref #12525`, `Ref #1715`)

## Acceptance Criteria

1. `ANCHOR_SQL` uses `ORDER BY dt ASC LIMIT 1` (never `ORDER BY dt DESC`) and anchors on the earliest `KB_SEMANTIC_CANARY_PROBE verdict=ok` row in the 30-day hot+archive window.
2. Any post-anchor `ci-deploy` row with `KB_SEMANTIC_CANARY_PROBE verdict=` and without `verdict=ok` fails fast with `exit 1` even when `age_s < 259200`.
3. `OOM_SQL` queries `dt >= parseDateTime64BestEffort('${ANCHOR_TS}', 6, 'UTC')`.
4. `bash scripts/followthroughs/kb-semantic-oom-soak-13311.test.sh` fails RED before implementation and passes GREEN (all `>= 23` cases) after implementation.
5. `bash scripts/test-all.sh --affected` and `tests/scripts/test-argv-bearer-sweep.sh` pass with zero regressions.
6. Live read-only run against `prd_terraform` after merge anchors on `2026-12-03 19:47:48.697652` with `post_anchor_bad_canary=0`.
