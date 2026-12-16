# A/B Measurements: Intra-Shard Parallel Execution in `test-scripts` (#14131)

- **Issue:** `#14131` (parent epic `#11556`, Lever A)
- **Branch / PR:** `feat-one-shot-14131-parallel-test-scripts-shards` / PR `#14206`
- **Experiment window:** `2026-12-15T10:09:11Z` – `2026-12-16T01:02Z` (GitHub-hosted `ubuntu-24.04` 4-vCPU runners)
- **Methodology:** Controlled 3-arm × 5-run interleaved `workflow_dispatch` experiment (`W=1` serial control vs `W=2` vs `W=4`) on disposable per-arm branches (`ab-14131-w1`, `ab-14131-w2`, `ab-14131-w4`; all 3 remote & local branches deleted post-experiment, `git ls-remote --heads origin 'ab-14131-*'` verified empty). Strictly 1 full workflow run (`status == completed`) in flight at a time (CTO T4). Nearest-rank percentiles (`v[max(0, ceil(q*n) - 1)]`).
- **Final Rollout Verdict (CTO Ruling T1):** **NO-ROLLOUT on `.github/workflows/ci.yml` today (leave `ci.yml` serial).** Neither `W=2` nor `W=4` cleared all 4 mechanical CTO rollout gates. Follow-up filed as **`#14252`** (blocked on `#14159` splitting Leg 8/12's monolithic `scripts/test-all-affected-c`).

## 1. Executive Summary & CTO T1 4-Gate Scorecard

| Metric (N=5 runs, 12 shards/run = 60 legs/arm, 856 suites/run) | `W=1` (Serial Control) | `W=2` (`SOLEUR_TEST_JOBS=2`) | `W=4` (`SOLEUR_TEST_JOBS=4`) |
|---|---:|---:|---:|
| Slowest-leg `duration_s` sorted (s) | `[1832, 2062, 2158, 2262, 2664]` | `[1425, 1550, 1928, 2026, 2334]` | `[1496, 1578, 1642, 1837, 1948]` |
| **Slowest-leg `duration_s` p50** | **2,158 s (35.97 m)** | **1,928 s (32.13 m) (`-230 s` / `-10.7%`)** | **1,642 s (27.37 m) (`-516 s` / `-23.9%`)** |
| **Slowest-leg `duration_s` p90** | **2,664 s (44.40 m)** | **2,334 s (38.90 m) (`-330 s` / `-12.4%`)** | **1,948 s (32.47 m) (`-716 s` / `-26.9%`)** |
| Noise floor: `spread = max - min` / `IQR` | `832 s` / `200 s` | `909 s` / `476 s` | `452 s` / `259 s` |
| Slowest-leg `latency_s` p50 / p90 (incl. queue) | `2,164 s` / `2,921 s` | `2,137 s` / `2,976 s` | `1,647 s` / `2,086 s` |
| Median max `queue_wait_s` | `101 s` | `433 s` | `123 s` |
| Failed legs (`parallel` flakes) | `0 / 60` | **`0 / 60`** | **`2 / 60`** (`r2` Leg 9/12, `r5` Leg 12/12) |
| Raw `suite-timings.tsv` parity (856 labels × 5 runs) | `0` issues (856/856) | **`0` issues (856/856)** | `2` FAIL rows (`r2` Leg 9, `r5` Leg 12) |
| Light `--drift-report`: `PRICE_DRIFT_ROW` (parallel-induced) | `0` (1 baseline `#14184` speedup) | `0` (1 baseline `#14184` speedup) | `0` (1 baseline `#14184` speedup) |
| Light `--drift-report`: `max(LEG_OBSERVED) / BOUND_PERFECT` | `1,782,433 / 1,437,553 = 1.2399` | **`2,212,212 / 1,699,516 = 1.3017`** | **`3,070,314 / 1,956,304 = 1.5694`** |

### Mechanical CTO T1 Gate Evaluation

| CTO T1 Gate | Criterion | `W=2` Result | `W=4` Result |
|---|---|---|---|
| **Gate 1 (Meaningful speedup)** | Slowest-leg `duration_s` p50 reduction `>= 15%` AND `> serial spread (832 s)` | **FAIL** (`-10.7%` / `-230 s`; Leg 8/12 masked the other 11 shards) | **FAIL** (`-23.9%` passes `%`, but `-516 s < 832 s` serial spread) |
| **Gate 2 (Zero parallel flakes)** | `0` parallel-only failures across all 5 × 12 = 60 shard legs | **PASS** (`0/60` failed legs; 1 pre-existing `#13330` `scratch-residue` retry excluded & logged) | **FAIL** (`2/60` 4-wide CPU-starvation failures: `filing-shape.test.sh` & `cf-token-scope.test.sh`) |
| **Gate 3 (No manifest drift / `PRICE_DRIFT_ROW`)** | `0` parallel-induced `PRICE_DRIFT_ROW light` AND `max(LEG_OBSERVED) / BOUND_PERFECT <= 1.30` | **FAIL** (missed by `0.0017`: `1.3017 > 1.30`, driven by Leg 8/12) | **FAIL** (`1.5694 > 1.30`, Leg 9/12 inflated to `3,070 s`) |
| **Gate 4 (Complete artifact integrity)** | 12/12 `suite-timings-scripts-*` artifacts per run, exact 856-label parity, `0` FAIL/KILLED/TRIPWIRE/skip rows | **PASS** (60/60 artifacts, 856/856 exact labels, 0 bad rows) | **FAIL** (2 FAIL rows from Gate 2 failures) |

**Root Cause of `W=2` Miss (Single-Shard Bottleneck + `N=5` Bimodal VM-Class Flip):**
- Across **11 of 12 shards**, `W=2` achieved **0/60 flakes** and cut per-shard `duration_s` p50 by **`-11.5%` to `-43.0%`** (`-23.0%` to `-43.0%` on 9/12 shards, and `-11.5%` / `-18.1%` on `lock:test-all`-heavy Legs 2/12 and 6/12; median p50 across the other 11 shards dropped to ~`1,009 s` = 16.8 m; slowest among those 11 was Leg 2/12 at `1,379 s` = 23.0 m).
- **ONLY Leg 8/12 saw a p50 increase under `W=2` (`1,655 s -> 1,928 s`, `+16.5%`), while its own p90 improved `-12.4%` (`2,664 s -> 2,334 s`)**, binding 3 of 5 `W=2` runs (`2,334 s`, `1,928 s`, `2,026 s`).
- Leg 8/12 hosts monolithic `scripts/test-all-affected-c` (tracked in `#14159`), whose per-mode runtimes were virtually identical between `W=1` and `W=2`:
  - `W=1`: 3 fast VMs `[1,125 s, 1,137 s, 1,152 s]` (mean `1,138 s`) + 2 slow VMs `[1,617 s, 1,937 s]` (mean `1,777 s`) → `N=5` median lands on the **fast** mode (`1,152 s`).
  - `W=2`: 2 fast VMs `[1,147 s, 1,149 s]` (mean `1,148 s`, `+0.9%`) + 3 slow VMs `[1,618 s, 1,698 s, 1,963 s]` (mean `1,760 s`, `-1.0%`) → `N=5` median lands on the **slow** mode (`1,618 s`, `+466 s` purely from the 3:2 vs 2:3 bimodal VM-class split).
  Because a single monolithic suite cannot parallelize intra-shard, Leg 8/12 remains bound by `test-all-affected-c` and makes `N=5` medians hypersensitive to slow-VM draws — simultaneously keeping Gate 1 below 15% and pushing Gate 3 from `<= 1.30` to `1.3017`.
- **Actionable sequence for Epic `#11556`:** Ship `#14159` first (splitting `scripts/test-all-affected-c` below 600 s), then execute follow-up `#14252` (a fixed-integer `SOLEUR_TEST_JOBS: "2"` flip in `.github/workflows/ci.yml`'s `test-scripts` step `env:` + 5-run confirmation + post-rollout ADR-240 provenance decision) to unlock the `-11.5%` to `-43.0%` speedup (`-23.0%` to `-43.0%` on 9/12 shards) already demonstrated on 11/12 shards with `0/60` flakes.

## 2. Per-Shard `duration_s` Breakdown (12 Shards × 3 Arms, N=5)

| Shard | `W=1` p50 (s) | `W=1` p90 (s) | `W=2` p50 (s) | `W=2` p90 (s) | `W=2` vs `W=1` p50 | `W=4` p50 (s) | `W=4` p90 (s) | `W=4` vs `W=1` p50 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `1/12` | 1,699 | 2,158 | 1,009 | 1,698 | `-40.6%` | 1,022 | 1,642 | `-39.8%` |
| `2/12` | 1,558 | 1,698 | 1,379 | 1,425 | `-11.5%` | 1,113 | 1,348 | `-28.6%` |
| `3/12` | 1,091 | 1,586 | 840 | 1,241 | `-23.0%` | 998 | 1,026 | `-8.5%` |
| `4/12` | 1,737 | 1,803 | 1,098 | 1,175 | `-36.8%` | 549 | 651 | `-68.4%` |
| `5/12` | 1,349 | 1,768 | 769 | 1,093 | `-43.0%` | 744 | 941 | `-44.8%` |
| `6/12` | 1,401 | 2,062 | 1,147 | 1,550 | `-18.1%` | 1,304 | 1,578 | `-6.9%` |
| `7/12` | 1,193 | 1,617 | 794 | 980 | `-33.4%` | 553 | 798 | `-53.6%` |
| **`8/12`** | **1,655** | **2,664** | **1,928** | **2,334** | **`+16.5%` (`#14159`)** | **1,390** | **1,948** | **`-16.0%`** |
| `9/12` | 1,456 | 2,217 | 1,041 | 1,641 | `-28.5%` | 1,152 | 1,837 | `-20.9%` |
| `10/12` | 1,309 | 1,667 | 966 | 1,004 | `-26.2%` | 623 | 982 | `-52.4%` |
| `11/12` | 1,502 | 1,689 | 925 | 1,198 | `-38.4%` | 989 | 1,496 | `-34.2%` |
| `12/12` | 1,835 | 2,108 | 1,087 | 1,330 | `-40.8%` | 744 | 908 | `-59.5%` |
| **Slowest leg** | **2,158** | **2,664** | **1,928** | **2,334** | **`-10.7%`** | **1,642** | **1,948** | **`-23.9%`** |

## 3. Complete Chronological Run Ledger (All 24 Dispatched Runs)

Every `workflow_dispatch` run is recorded below in chronological order, including smoke tests, pre-fix discovery runs, and the single excluded `#13330` pre-existing flake retry.

> **Transparency note on `W=1` SHAs, interleaving, and `N=5` `p90`:** `r1` (`49544933342`, SHA `7372b7e6c0`) and `r2` (`49558765557`, SHA `21019898e4`) ran after commit `e3ae880e1d` (`route-budget-fit.test.sh` fix) and 3–4 hours before `W=2`/`W=4` `r1`–`r2` (strict 3-arm interleaving held across `r3`–`r5`; no directional drift: `W=1` `r1`–`r2` mean `2,210 s` vs `r3`–`r5` `2,186 s`). The only subsequent commits (`4efd5f2394` and `f4bc08f31d`, reflected in `r3`–`r5` SHA `4416233b2b`) edited `scripts/lib/test-suite-lanes.sh`, which is never consulted when `SOLEUR_TEST_JOBS=1` (`_pj_resolve_run_mode` returns immediately at `want == 1`), so all 5 `W=1` runs execute identical serial semantics. At `N=5`, nearest-rank `p90` (`v[4]`) equals `max`.

| # | Created (UTC) | Phase / Round | Arm | Run ID | Head SHA | Conclusion | Slowest `duration_s` (Leg) | Slowest `latency_s` | Max `queue_wait_s` | Disposition / Notes |
|---:|---|---|---|---|---|---|---:|---:|---:|---|
| 1 | `2026-12-15T10:09:11Z` | `smoke1` | `w4` | `49515382807` | `6ff38f895f` | failure | — | — | — | Pre-flight discovery: found `GIT_OPTIONAL_LOCKS` refusal (`operator-agent-runnable`), KB-consumer hop (`test-suite-lanes.test.sh`), `review-seat-guard-hook` M40 (`50ec2b92c9`) |
| 2 | `2026-12-15T10:42:31Z` | `smoke2` | `w4` | `49521414077` | `b9e65f0664` | success | 1,983 s | — | — | Pre-flight PASS: 12/12 legs green, `[parallel] mode engaged — width=4`, 12/12 timing artifacts |
| 3 | `2026-12-15T11:17:04Z` | `r1_pre_fix` | `w1` | `49527582217` | `b5c2263981` | success | 1,954 s | — | — | Pre-`e3ae880e1d` round (superseded when `route-budget-fit.test.sh` fixed) |
| 4 | `2026-12-15T11:59:33Z` | `r1_pre_fix` | `w2` | `49534880078` | `d4d0d980d8` | success | 1,662 s | — | — | Pre-`e3ae880e1d` round (superseded) |
| 5 | `2026-12-15T12:28:13Z` | `r1_pre_fix` | `w4` | `49539970217` | `b9e65f0664` | failure | 1,385 s | — | — | Discovery: Leg 2/12 `route-budget-fit.test.sh` `SIGPIPE`/`awk {exit}` race -> fixed in `e3ae880e1d` |
| 6 | `2026-12-15T12:55:33Z` | **`r1` (kept)** | **`w1`** | **`49544933342`** | `7372b7e6c0` | **success** | **2,158 s (1/12)** | 2,164 s | 33 s | **Kept `W=1` #1** |
| 7 | `2026-12-15T13:32:03Z` | `r1_pre_lane_fix` | `w2` | `49551880375` | `0c092b4d43` | failure | 1,544 s | — | — | Discovery: Leg 12/12 `test-all-parallel-scheduler` `bf5` 16ms miss beside `apply-delivery-gap-follower` (`xargs -P 8`) -> fixed in `4efd5f2394` |
| 8 | `2026-12-15T14:06:48Z` | **`r2` (kept)** | **`w1`** | **`49558765557`** | `21019898e4` | **success** | **2,262 s (8/12)** | 2,921 s | 653 s | **Kept `W=1` #2** |
| 9 | `2026-12-15T14:57:56Z` | `r1_pre_keyward_fix` | `w2` | `49569535460` | `474133a523` | success | 2,032 s | — | — | Pre-`f4bc08f31d` round (superseded when `keyward-enroll-readback` serialized) |
| 10 | `2026-12-15T15:58:54Z` | `r1_pre_keyward_fix` | `w4` | `49583068436` | `b140f24ba5` | failure | 1,920 s | — | — | Discovery: Leg 6/12 `keyward-enroll-readback` R3g/R3h 4s wall-clock window -> serialized in `f4bc08f31d` |
| 11 | `2026-12-15T16:51:11Z` | **`r1` (kept)** | **`w2`** | **`49594650291`** | `bd0db79736` | **success** | **1,425 s (2/12)** | 2,137 s | 706 s | **Kept `W=2` #1** |
| 12 | `2026-12-15T17:27:31Z` | **`r1` (kept)** | **`w4`** | **`49602564855`** | `897601d719` | **success** | **1,948 s (8/12)** | 2,086 s | 123 s | **Kept `W=4` #1** |
| 13 | `2026-12-15T18:03:08Z` | `r2` (discarded) | `w2` | `49610045238` | `bd0db79736` | failure | 1,562 s | — | — | Excluded pre-existing serial flake `#13330` (`tests/scripts/scratch-residue`: `wait_for: No record of process`, Leg 6/12); 1/2 retry budget used |
| 14 | `2026-12-15T18:34:07Z` | **`r2` (kept)** | **`w2`** | **`49616454033`** | `bd0db79736` | **success** | **1,550 s (6/12)** | 1,555 s | 6 s | **Kept `W=2` #2** (clean retry of #13) |
| 15 | `2026-12-15T19:00:29Z` | **`r2` (recorded)** | **`w4`** | **`49621844172`** | `897601d719` | **failure** | **1,837 s (9/12)** | 1,972 s | 147 s | **Recorded `W=4` #2** — Gate 2 FAIL: Leg 9/12 `.claude/hooks/lib/filing-shape.test.sh` `bound=alarm` under 4-wide starvation |
| 16 | `2026-12-15T19:33:46Z` | **`r3` (kept)** | **`w1`** | **`49628716616`** | `4416233b2b` | **success** | **2,062 s (6/12)** | 2,067 s | 5 s | **Kept `W=1` #3** |
| 17 | `2026-12-15T20:08:36Z` | **`r3` (kept)** | **`w2`** | **`49635823743`** | `bd0db79736` | **success** | **2,334 s (8/12)** | 2,455 s | 168 s | **Kept `W=2` #3** |
| 18 | `2026-12-15T20:50:19Z` | **`r3` (kept)** | **`w4`** | **`49644227265`** | `897601d719` | **success** | **1,578 s (6/12)** | 1,584 s | 6 s | **Kept `W=4` #3** |
| 19 | `2026-12-15T21:17:26Z` | **`r4` (kept)** | **`w1`** | **`49649618408`** | `4416233b2b` | **success** | **2,664 s (8/12)** | 2,753 s | 101 s | **Kept `W=1` #4** |
| 20 | `2026-12-15T22:04:31Z` | **`r4` (kept)** | **`w2`** | **`49658876194`** | `bd0db79736` | **success** | **1,928 s (8/12)** | 1,966 s | 433 s | **Kept `W=2` #4** |
| 21 | `2026-12-15T22:37:46Z` | **`r4` (kept)** | **`w4`** | **`49665163103`** | `897601d719` | **success** | **1,642 s (1/12)** | 1,647 s | 5 s | **Kept `W=4` #4** |
| 22 | `2026-12-15T23:05:39Z` | **`r5` (kept)** | **`w1`** | **`49670146679`** | `4416233b2b` | **success** | **1,832 s (12/12)** | 2,126 s | 160 s | **Kept `W=1` #5** |
| 23 | `2026-12-15T23:42:48Z` | **`r5` (kept)** | **`w2`** | **`49676436587`** | `bd0db79736` | **success** | **2,026 s (8/12)** | 2,976 s | 1,066 s | **Kept `W=2` #5** |
| 24 | `2026-12-16T00:32:57Z` | **`r5` (recorded)** | **`w4`** | **`49684419838`** | `897601d719` | **failure** | **1,496 s (11/12)** | 1,609 s | 134 s | **Recorded `W=4` #5** — Gate 2 FAIL: Leg 12/12 `plugins/soleur/test/cf-token-scope.test.sh` D10 divergence under 4-wide load |

## 4. Light-Scoped `--drift-report` & Raw `suite-timings.tsv` Integrity

Command run on each arm's 5 artifact directories:
```bash
python3 scripts/regenerate-shard-manifest.py --drift-report --group light \
  --manifest scripts/suite-shard-legs.tsv --durations scripts/suite-durations.tsv \
  --timings-dir <r1> ... <r5>
```

| Metric | `W=1` | `W=2` | `W=4` |
|---|---:|---:|---:|
| `GROUP_SHAPE light` | `856 12` | `856 12` | `856 12` |
| `FLOOR_UNMEASURED light` | `0` | `0` | `0` |
| `PRICE_DRIFT_ROW light` | 1 (`tests/scripts/no-tofu-ssh-mutation`: `337702 -> 38590 ms`, pre-existing `#14184` speedup) | 1 (`tests/scripts/no-tofu-ssh-mutation`: `337702 -> 58041 ms`, same `#14184` speedup) | 1 (`tests/scripts/no-tofu-ssh-mutation`: `337702 -> 66595 ms`, same `#14184` speedup) |
| `BOUND_PERFECT light` (ms) | `1,437,553` | `1,699,516` | `1,956,304` |
| `max(LEG_OBSERVED light)` (ms, leg) | `1,782,433` (Leg 12/12) | `2,212,212` (Leg 8/12) | `3,070,314` (Leg 9/12) |
| **`max(LEG_OBSERVED) / BOUND_PERFECT`** | **`1.2399`** (`<= 1.30` PASS) | **`1.3017`** (`> 1.30` FAIL by `0.0017`) | **`1.5694`** (`> 1.30` HARD FAIL) |
| Raw `suite-timings.tsv` label parity | `856/856` × 5 runs (`0` missing/extra/bad) | `856/856` × 5 runs (`0` missing/extra/bad) | `856/856` labels (`2` FAIL rows on `r2` Leg 9 & `r5` Leg 12) |

Per CTO Ruling T5, committed `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` remain untouched (serial baselines preserved while `ci.yml` stays serial). Note for `#14252`: because `--drift-report` sums per-suite concurrent elapsed times, `BOUND_PERFECT light` inflates **`+18.2%`** at `W=2` (`1,437.6 s -> 1,699.5 s`) and **`+36.1%`** at `W=4` (`1,956.3 s`), so `#14252` must settle the post-rollout ADR-240 provenance split (`main-health-monitor.yml` uploads no timing artifacts).

## 5. Flake & Failure Triage Table (All 9 Observed Failures across 7 Failed Runs)

| # | Run ID (Arm / Leg) | Failing Suite | Root Cause | Resolution & Commit |
|---:|---|---|---|---|
| 1 | `49515382807` (`smoke1` `w4`, 8/12) | `plugins/soleur/test/operator-agent-runnable.test.sh` | Global `export GIT_OPTIONAL_LOCKS=0` triggered `SOLEUR_P5_ENV_REFUSED name=GIT_OPTIONAL_LOCKS` (exit 64) in archived `bootstrap.sh` (`GIT_*` allowlist). | Removed global `export GIT_OPTIONAL_LOCKS=0` from `scripts/test-all.sh`; pinned `GIT_OPTIONAL_LOCKS=absent` in A12e (`50ec2b92c9`). Zero `.git/index.lock` errors across all 180 kept A/B legs (276 subsequent legs total). |
| 2 | `49515382807` (`smoke1` `w4`, 12/12) | `scripts/test-affected-kb-consumers` | Literal path `scripts/lint-cve-safe-status.py` in `scripts/lib/test-suite-lanes.test.sh` caused KB-consumer oracle 1-hop violation (`argv-code`). | Replaced with synthetic path `scripts/synthetic-py-target.py` and checked real census map `tok_of[scripts/lint-cve-safe-status-live]` (`50ec2b92c9`). |
| 3 | `49515382807` (`smoke1` `w4`, 2/12) | `plugins/soleur/test/review-seat-guard-hook.test.sh` | M40 timing bound tripped under concurrent CPU load (`RS-PARSE:bound`). | Tagged `*` in `scripts/lib/test-suite-lanes.sh` (not in census; `50ec2b92c9`). |
| 4 | `49539970217` (`r1_pre_fix` `w4`, 2/12) | `plugins/soleur/skills/compound/test/route-budget-fit.test.sh` | `region()` piped `perl -0pe` into `awk '... {exit}'` under `set -euo pipefail` + GitHub Actions `SIGPIPE=SIG_IGN` -> `perl` `Broken pipe` (`rc=1`). | Changed `awk` to drain stdin to EOF; verified 15/15 PASS + 20/20 under `trap '' PIPE` (`e3ae880e1d`). |
| 5 | `49551880375` (`r1_pre_lane_fix` `w2`, 12/12) | `scripts/test-all-parallel-scheduler` | `bf5` 50 ms `S:indB<E:holdT` overlap window missed by 16 ms beside `plugins/soleur/test/apply-delivery-gap-follower.test.sh` (`xargs -P 8`). | Tagged `apply-delivery-gap-follower.test.sh`, `scripts/test-all-parallel-scheduler`, and `scripts/test-all-parallel-benchmark` as `*` in `scripts/lib/test-suite-lanes.sh` (`4efd5f2394`). |
| 6 | `49583068436` (`r1_pre_keyward_fix` `w4`, 6/12) | `tests/scripts/keyward-enroll-readback` | `R3g/R3h` asserts exactly 2 reads inside a 4 s integer-second wall-clock window (`2 s` delay + `1 s` interval); scheduling jitter dropped reads to 1. | Tagged `tests/scripts/keyward-enroll-readback` as `*` in `scripts/lib/test-suite-lanes.sh` (`f4bc08f31d`). |
| 7 | `49610045238` (`r2` `w2`, 6/12) | `tests/scripts/scratch-residue` | Confirmed pre-existing open serial flake `#13330` (`wait_for: No record of process`). | Logged transparently & retried once (`49616454033` passed 12/12). |
| 8 | `49621844172` (`r2` `w4`, 9/12) | `.claude/hooks/lib/filing-shape.test.sh` | 4-wide CPU starvation (`bound=alarm` before `bound=budget`) on 4-vCPU runners (`W=4` only; `W=2` passed 5/5 on Leg 9/12). | Recorded as `W=4` Gate 2 disqualifier; `W=4` rejected. |
| 9 | `49684419838` (`r5` `w4`, 12/12) | `plugins/soleur/test/cf-token-scope.test.sh` | 4-wide CPU starvation (`D10 explicit rulesets dry-run diverged from no-flag`) on 4-vCPU runners (`W=4` only; `W=2` passed 5/5 on Leg 12/12). | Recorded as `W=4` Gate 2 disqualifier; `W=4` rejected. |
