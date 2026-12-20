# Required-check latency, BEFORE (#14320)

Captured 2026-12-18 at plan time on branch `feat-one-shot-14320-collapse-fast-path-required`, before any workflow edit, with:

```bash
( set +x; bash scripts/decompose-check-latency-14041.sh --sample 30 --save-fetch <scratch-dir> --format markdown )
```

The output below is verbatim (aggregate-only per ADR-057). The sample window straddles the #14319 fix (PR #14357, merged 2026-12-18T06:38Z). That PR changed `pr-quality-guards.yml` only, so it does not change the three #14320 target rows.

## Required-Check Latency Decomposition (Aggregate Only)

```text
SAMPLE_REQUESTED=30
UTC_SPAN_PR=2026-12-17T09:37:03Z..2026-12-18T11:20:29Z
UTC_SPAN_MG=2026-12-17T02:26:02Z..2026-12-18T11:59:26Z
RUNS_SAMPLED_PR=30
RUNS_SAMPLED_MG=30
EXCLUDED_RERUN_RUNS=4
EXCLUDED_RERUN=2
EXCLUDED_UNTIMED=0
CLOCK_SKEW_CLAMPED=0
FETCH_FAIL=0
```

| Check | Surface | n (syn/excl) | p50 lat | p90 lat | Bound | Status | Goal | p90 anchor | p90 conc | p90 DAG | p90 queue | p90 exec | Tail mean (lat/conc/DAG/q/exec) | Tail shares (anc/conc/DAG/q/exec) | DAG up (q/exec) | Attribution |
|---|---|---:|---:|---:|---:|---|---|---:|---:|---:|---:|---:|---|---|---|---|
| `test` | pull_request | 26 (0/0) | 2299 | 3337 | 2220 | BREACH | OVER_GOAL | 0 | 58 | 3323 | 63 | 5 | 3211/21/3160/25/4 | 0.0%/0.7%/98.4%/0.8%/0.1% | 3.5%/96.5% | DAG-position (upstream-exec) |
| `test` | merge_group | 30 (0/0) | 2309 | 3172 | 2100 | BREACH | OVER_GOAL | 0 | 1 | 3166 | 19 | 5 | 3070/1/3054/12/4 | 0.0%/0.0%/99.5%/0.4%/0.1% | 3.4%/96.5% | DAG-position (upstream-exec) |
| `dependency-review` | pull_request | 24 (0/0) | 36 | 839 | 360 | BREACH | OK | 22 | 131 | 0 | 174 | 26 | 1604/206/0/140/11 | 77.8%/12.8%/0.0%/8.7%/0.7% | 0.0%/0.0% | anchor-skew |
| `dependency-review` | merge_group | 30 (0/0) | 37 | 83 | 180 | OK | OK | 0 | 1 | 0 | 61 | 26 | 78/1/0/56/21 | 0.0%/0.9%/0.1%/71.9%/27.1% | 0.0%/0.0% | runner-queue |
| `e2e` | pull_request | 26 (0/0) | 318 | 745 | 720 | OK | OK | 0 | 58 | 1 | 463 | 338 | 660/34/0/354/272 | 0.0%/5.2%/0.0%/53.6%/41.2% | NA/NA | runner-queue |
| `e2e` | merge_group | 30 (0/0) | 291 | 450 | 480 | OK | OK | 0 | 1 | 0 | 210 | 330 | 477/1/0/209/267 | 0.0%/0.2%/0.1%/43.9%/55.9% | 0.0%/0.0% | execution |
| `skill-security-scan PR gate` | pull_request | 25 (0/0) | 64 | 723 | 300 | BREACH | OK | 22 | 131 | 0 | 140 | 43 | 1579/206/0/95/31 | 79.1%/13.0%/0.0%/6.0%/1.9% | NA/NA | anchor-skew |
| `skill-security-scan PR gate` | merge_group | 30 (0/0) | 45 | 139 | 120 | OK | OK | 0 | 1 | 0 | 102 | 46 | 154/1/0/118/35 | 0.0%/0.5%/0.1%/76.8%/22.7% | 0.0%/0.0% | runner-queue |
| `secret-guards` | pull_request | 22 (0/0) | 74 | 213 | 360 | OK | OK | 0 | 2 | 0 | 171 | 60 | 219/1/0/174/50 | 0.0%/0.5%/0.1%/77.3%/22.1% | 0.0%/0.0% | runner-queue |
| `secret-guards` | merge_group | 30 (0/0) | 60 | 81 | 240 | OK | OK | 0 | 1 | 0 | 28 | 63 | 99/1/0/43/56 | 0.0%/0.7%/0.0%/42.8%/56.5% | NA/NA | execution |
| `quality-guards` | pull_request | 25 (0/0) | 599 | 806 | 900 | OK | OK | 62 | 61 | 0 | 98 | 648 | 1979/106/0/44/576 | 63.3%/5.4%/0.0%/2.2%/29.1% | 0.0%/0.0% | anchor-skew |
| `quality-guards` | merge_group | 30 (0/0) | 519 | 670 | 660 | OK | OK | 0 | 1 | 0 | 91 | 645 | 685/0/0/96/588 | 0.0%/0.1%/0.0%/14.1%/85.9% | 0.0%/0.0% | execution |
| `guards-ruleset` | pull_request | 26 (0/0) | 122 | 451 | 660 | OK | OK | 0 | 58 | 0 | 392 | 90 | 428/34/0/327/67 | 0.0%/8.0%/0.0%/76.3%/15.7% | NA/NA | runner-queue |
| `guards-ruleset` | merge_group | 30 (0/0) | 89 | 284 | 900 | OK | OK | 0 | 1 | 0 | 210 | 88 | 258/1/0/179/78 | 0.0%/0.3%/0.0%/69.3%/30.3% | 0.0%/0.0% | runner-queue |
| `tenant-integration-required` | pull_request | 20 (0/2) | 112 | 576 | 960 | OK | OK | 0 | 1 | 272 | 87 | 25 | 505/1/383/106/21 | 0.0%/0.2%/75.0%/20.8%/4.0% | 28.4%/71.4% | DAG-position (upstream-exec) |
| `tenant-integration-required` | merge_group | 30 (0/0) | 73 | 208 | 180 | OK | OK | 0 | 1 | 84 | 53 | 28 | 189/0/90/78/20 | 0.0%/0.2%/47.6%/41.4%/10.8% | 62.8%/36.8% | mixed (DAG-position+runner-queue) |
| `sentry-destroy-required` | pull_request | 22 (0/0) | 108 | 284 | 180 | BREACH | OK | 0 | 28 | 150 | 83 | 25 | 359/42/217/87/21 | 0.0%/11.4%/59.1%/23.8%/5.6% | 84.4%/15.5% | DAG-position (upstream-queue) |
| `sentry-destroy-required` | merge_group | 30 (0/0) | 62 | 167 | 120 | BREACH | OK | 0 | 1 | 90 | 56 | 25 | 194/1/120/54/20 | 0.0%/0.3%/61.9%/27.6%/10.2% | 76.1%/23.4% | DAG-position (upstream-queue) |
| `rundevoo-destroy-required` | pull_request | 22 (0/0) | 93 | 354 | 180 | BREACH | OK | 0 | 39 | 267 | 80 | 25 | 362/25/212/111/20 | 0.0%/6.7%/57.6%/30.2%/5.5% | 79.5%/20.4% | DAG-position (upstream-queue) |
| `rundevoo-destroy-required` | merge_group | 30 (0/0) | 66 | 210 | 120 | BREACH | OK | 0 | 1 | 130 | 71 | 25 | 235/0/113/102/20 | 0.0%/0.2%/48.1%/43.2%/8.5% | 70.7%/29.2% | mixed (DAG-position+runner-queue) |
| `vendor-pin-required` | pull_request | 22 (0/0) | 79 | 209 | 180 | OK | OK | 0 | 1 | 131 | 75 | 25 | 241/1/117/110/21 | 0.1%/0.3%/47.0%/44.1%/8.6% | 72.6%/27.3% | mixed (DAG-position+runner-queue) |
| `vendor-pin-required` | merge_group | 30 (0/0) | 41 | 123 | 120 | OK | OK | 0 | 1 | 60 | 65 | 24 | 161/0/58/81/21 | 0.0%/0.3%/35.9%/50.7%/13.2% | 93.5%/5.4% | runner-queue |
| `oracle-review-required` | pull_request | 26 (0/0) | 65 | 338 | 180 | BREACH | OK | 0 | 58 | 0 | 264 | 27 | 354/26/0/307/21 | 0.0%/7.2%/0.0%/86.8%/6.0% | NA/NA | runner-queue |
| `oracle-review-required` | merge_group | 30 (0/0) | 29 | 153 | 120 | OK | OK | 0 | 1 | 0 | 130 | 27 | 202/1/0/177/24 | 0.0%/0.4%/0.1%/87.6%/12.0% | 0.0%/0.0% | runner-queue |
| `cla-check` | pull_request | 21 (0/0) | 31 | 109 | 240 | OK | OK | 0 | 1 | 0 | 103 | 8 | 124/1/0/126/7 | 0.0%/0.5%/0.0%/94.1%/5.4% | NA/NA | runner-queue |
| `cla-check` | merge_group | 0 (30/0) | 12 | 45 | 120 | OK | OK | NA | NA | NA | NA | 0 | NA/NA/NA/NA/NA | NA/NA/NA/NA/NA | NA/NA | synthetic |
| `cla-evidence` | pull_request | 21 (0/0) | 87 | 197 | 180 | OK | OK | 0 | 1 | 0 | 134 | 71 | 199/1/0/147/60 | 0.0%/0.4%/0.0%/70.8%/28.8% | NA/NA | runner-queue |
| `cla-evidence` | merge_group | 0 (30/0) | 12 | 46 | 120 | OK | OK | NA | NA | NA | NA | 0 | NA/NA/NA/NA/NA | NA/NA/NA/NA/NA | NA/NA | synthetic |

> **Methodology caveats:** (1) `dag_upstream_exec_s` and `dag_upstream_queue_s` use an interval-union sweep-line over `[first_job.created_at, job.created_at]`; because the GitHub `/jobs` API does not expose `needs:` edges, unrelated parallel branches running in the same window contribute an upper bound. (2) Job-level `concurrency:` waits fold into `dag_upstream_queue_s` (or `runner_queue_s` for the target job itself), whereas workflow-level `concurrency:` waits appear in `concurrency_wait_s`. (3) Strictly ADR-057 aggregate-only: zero run IDs, commit SHAs, PR numbers, runner names, or actor logins.
