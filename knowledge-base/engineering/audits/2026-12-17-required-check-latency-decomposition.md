# Required-Check Latency Decomposition — 2026-12-17 (#14041)

Aggregate-only decomposition of GitHub Actions required-check latency (`check.completed_at - ci_run.created_at`) across all 14 required contexts in `scripts/required-checks.txt` (`pull_request` and `merge_group`) for epic #11556 (Lever E measurement refinement; Ref #14041, #12755).

## Method & Window

Measured on demand with `scripts/decompose-check-latency-14041.sh --sample 30` (single live fetch saved to scratch and rendered offline in both Markdown and canonical 29-column TSV; strictly ADR-057 aggregate-only — zero run IDs, commit SHAs, PR numbers, runner names, or actor logins).

```text
SAMPLE_REQUESTED=30
UTC_SPAN_PR=2026-12-16T13:35:02Z..2026-12-17T10:53:57Z
UTC_SPAN_MG=2026-12-16T00:38:49Z..2026-12-17T10:42:46Z
RUNS_SAMPLED_PR=30
RUNS_SAMPLED_MG=30
EXCLUDED_RERUN_RUNS=2
EXCLUDED_RERUN=1
EXCLUDED_UNTIMED=0
CLOCK_SKEW_CLAMPED=0
FETCH_FAIL=0
```

Each real sample telescopes with zero residual into five integer-second components:

- `anchor_skew_s = own_run.created_at - ci_run.created_at` (signed cross-workflow webhook offset; negative offsets contribute `0%` to positive tail shares).
- `concurrency_wait_s = first_job.created_at - own_run.created_at` (workflow-level `concurrency:` hold-off before the run's first job is created).
- `dag_position_s = job.created_at - first_job.created_at` (upstream `needs:` chain wait, split via interval-union sweep-line into `dag_upstream_queue_s + dag_upstream_exec_s + dag_upstream_gap_s`).
- `runner_queue_s = job.started_at - job.created_at` (GitHub-hosted runner acquisition wait on the 60-concurrent-job org ceiling, ADR-276).
- `execution_s = job.completed_at - job.started_at` (job execution).

Attribution uses additive latency-weighted shares across each check's `latency_s >= p75` tail cohort (`>= 50%` single-cause majority; `< 50%` `mixed (<c1>+<c2>)`; `>= 50%` synthetic check runs → `synthetic`).

## Full 30-Run Decomposition Table

| Check | Surface | n (syn/excl) | p50 lat | p90 lat | Bound | Status | Goal | p90 anchor | p90 conc | p90 DAG | p90 queue | p90 exec | Tail mean (lat/conc/DAG/q/exec) | Tail shares (anc/conc/DAG/q/exec) | DAG up (q/exec) | Attribution |
|---|---|---:|---:|---:|---:|---|---|---:|---:|---:|---:|---:|---|---|---|---|
| `test` | pull_request | 28 (0/0) | 3016 | 4062 | 2220 | BREACH | OVER_GOAL | 0 | 344 | 3954 | 116 | 5 | 3964/115/3789/57/4 | 0.0%/2.9%/95.6%/1.4%/0.1% | 5.7%/94.2% | DAG-position (upstream-exec) |
| `test` | merge_group | 30 (0/0) | 2354 | 3172 | 2100 | BREACH | OVER_GOAL | 0 | 1 | 3166 | 10 | 5 | 3272/1/3249/18/3 | 0.0%/0.0%/99.3%/0.6%/0.1% | 2.4%/97.6% | DAG-position (upstream-exec) |
| `dependency-review` | pull_request | 24 (0/0) | 63 | 839 | 360 | BREACH | OK | 0 | 608 | 0 | 292 | 26 | 663/462/0/232/9 | 0.0%/65.7%/0.0%/33.0%/1.3% | NA/NA | concurrency-serialization |
| `dependency-review` | merge_group | 30 (0/0) | 26 | 77 | 180 | OK | OK | 0 | 1 | 0 | 50 | 27 | 89/1/0/62/26 | 0.1%/0.8%/0.1%/69.7%/29.2% | 0.0%/0.0% | runner-queue |
| `e2e` | pull_request | 28 (0/0) | 375 | 890 | 720 | OK | OK | 0 | 344 | 0 | 633 | 330 | 910/138/0/487/285 | 0.0%/15.2%/0.0%/53.5%/31.3% | NA/NA | runner-queue |
| `e2e` | merge_group | 30 (0/0) | 276 | 480 | 480 | OK | OK | 0 | 1 | 0 | 256 | 326 | 458/1/0/196/261 | 0.0%/0.2%/0.0%/42.8%/57.0% | NA/NA | execution |
| `skill-security-scan PR gate` | pull_request | 24 (0/0) | 85 | 723 | 300 | BREACH | OK | 0 | 608 | 0 | 232 | 43 | 667/481/0/198/31 | 0.0%/67.7%/0.0%/27.9%/4.4% | NA/NA | concurrency-serialization |
| `skill-security-scan PR gate` | merge_group | 30 (0/0) | 36 | 83 | 120 | OK | OK | 0 | 1 | 0 | 51 | 42 | 132/1/0/94/37 | 0.1%/0.6%/0.0%/71.2%/28.1% | NA/NA | runner-queue |
| `secret-guards` | pull_request | 23 (0/0) | 85 | 246 | 360 | OK | OK | 0 | 3 | 0 | 316 | 56 | 298/1/0/257/51 | 0.0%/0.4%/0.1%/83.0%/16.5% | 0.0%/0.0% | runner-queue |
| `secret-guards` | merge_group | 30 (0/0) | 60 | 74 | 240 | OK | OK | 0 | 1 | 0 | 28 | 59 | 129/1/0/74/54 | 0.0%/0.8%/0.0%/57.2%/42.0% | NA/NA | runner-queue |
| `quality-guards` | pull_request | 24 (0/0) | 634 | 1066 | 900 | OK | OK | 0 | 551 | 0 | 235 | 643 | 1075/363/0/223/524 | 0.0%/32.7%/0.0%/20.1%/47.2% | NA/NA | mixed (execution+concurrency-serialization) |
| `quality-guards` | merge_group | 30 (0/0) | 528 | 653 | 660 | OK | OK | 0 | 1 | 0 | 53 | 631 | 673/0/0/40/633 | 0.0%/0.1%/0.0%/5.9%/94.0% | NA/NA | execution |
| `guards-ruleset` | pull_request | 28 (0/0) | 173 | 793 | 660 | OK | OK | 0 | 344 | 0 | 592 | 80 | 708/159/0/475/74 | 0.0%/22.5%/0.0%/67.1%/10.4% | NA/NA | runner-queue |
| `guards-ruleset` | merge_group | 30 (0/0) | 78 | 178 | 900 | OK | OK | 0 | 1 | 0 | 108 | 80 | 205/1/0/132/72 | 0.0%/0.5%/0.0%/64.3%/35.2% | NA/NA | runner-queue |
| `tenant-integration-required` | pull_request | 23 (0/1) | 199 | 839 | 960 | OK | OK | 0 | 1 | 905 | 359 | 25 | 834/1/712/141/22 | 0.0%/0.1%/81.3%/16.1%/2.5% | 19.1%/80.8% | DAG-position (upstream-exec) |
| `tenant-integration-required` | merge_group | 30 (0/0) | 62 | 172 | 180 | OK | OK | 0 | 1 | 63 | 52 | 27 | 167/1/70/74/22 | 0.0%/0.5%/41.8%/44.2%/13.5% | 49.6%/49.9% | mixed (runner-queue+DAG-position) |
| `sentry-destroy-required` | pull_request | 24 (0/0) | 133 | 589 | 180 | BREACH | OK | 0 | 2 | 511 | 255 | 24 | 607/21/443/171/22 | 0.0%/3.2%/67.4%/26.1%/3.3% | 93.2%/6.8% | DAG-position (upstream-queue) |
| `sentry-destroy-required` | merge_group | 30 (0/0) | 58 | 171 | 120 | BREACH | OK | 0 | 1 | 65 | 89 | 27 | 180/1/86/70/22 | 0.0%/0.6%/48.1%/39.1%/12.3% | 62.2%/37.0% | mixed (DAG-position+runner-queue) |
| `rundevoo-destroy-required` | pull_request | 24 (0/0) | 124 | 558 | 180 | BREACH | OK | 0 | 124 | 330 | 339 | 28 | 560/47/343/197/23 | 0.0%/7.8%/56.2%/32.3%/3.7% | 87.3%/12.6% | DAG-position (upstream-queue) |
| `rundevoo-destroy-required` | merge_group | 30 (0/0) | 57 | 149 | 120 | OK | OK | 0 | 1 | 70 | 26 | 23 | 150/1/79/52/19 | 0.1%/0.5%/52.6%/34.3%/12.5% | 55.5%/44.2% | DAG-position (upstream-queue) |
| `vendor-pin-required` | pull_request | 23 (0/0) | 142 | 481 | 180 | BREACH | OK | 0 | 1 | 233 | 352 | 24 | 476/1/243/271/20 | 0.0%/0.1%/45.4%/50.6%/3.8% | 86.9%/12.8% | runner-queue |
| `vendor-pin-required` | merge_group | 30 (0/0) | 32 | 251 | 120 | BREACH | OK | 0 | 1 | 58 | 68 | 28 | 206/1/80/99/26 | 0.0%/0.5%/38.7%/48.2%/12.6% | 95.6%/4.2% | mixed (runner-queue+DAG-position) |
| `oracle-review-required` | pull_request | 28 (0/0) | 96 | 703 | 180 | BREACH | OK | 0 | 344 | 0 | 565 | 27 | 616/159/0/435/22 | 0.0%/25.9%/0.0%/70.5%/3.6% | NA/NA | runner-queue |
| `oracle-review-required` | merge_group | 30 (0/0) | 31 | 200 | 120 | BREACH | OK | 0 | 1 | 0 | 174 | 30 | 207/1/0/180/26 | 0.0%/0.5%/0.0%/86.8%/12.7% | NA/NA | runner-queue |
| `cla-check` | pull_request | 22 (0/0) | 22 | 317 | 240 | BREACH | OK | 0 | 1 | 0 | 351 | 13 | 258/0/0/299/8 | 0.0%/0.2%/0.0%/97.3%/2.5% | NA/NA | runner-queue |
| `cla-check` | merge_group | 0 (30/0) | 11 | 36 | 120 | OK | OK | NA | NA | NA | NA | 0 | NA/NA/NA/NA/NA | NA/NA/NA/NA/NA | NA/NA | synthetic |
| `cla-evidence` | pull_request | 24 (0/0) | 103 | 417 | 180 | BREACH | OK | 0 | 1 | 0 | 541 | 81 | 366/1/0/350/67 | 0.0%/0.2%/0.0%/83.8%/16.1% | NA/NA | runner-queue |
| `cla-evidence` | merge_group | 0 (30/0) | 12 | 36 | 120 | OK | OK | NA | NA | NA | NA | 0 | NA/NA/NA/NA/NA | NA/NA/NA/NA/NA | NA/NA | synthetic |

> **Methodology caveats:** (1) `dag_upstream_exec_s` and `dag_upstream_queue_s` use an interval-union sweep-line over `[first_job.created_at, job.created_at]`; because the GitHub `/jobs` API does not expose `needs:` edges, unrelated parallel branches running in the same window contribute an upper bound. (2) Job-level `concurrency:` waits fold into `dag_upstream_queue_s` (or `runner_queue_s` for the target job itself), whereas workflow-level `concurrency:` waits appear in `concurrency_wait_s`. (3) Strictly ADR-057 aggregate-only: zero run IDs, commit SHAs, PR numbers, runner names, or actor logins.

## Key Diagnostic Findings

1. **Same-sample non-serializing root-check baseline (account-wide 60-job pool saturation):** Root checks with zero DAG wait and `<= 1s` concurrency wait (`cla-check`, per-SHA-isolated `cla-evidence`, `secret-guards`, and `merge_group` `oracle-review-required`) spend **`257–350s` tail-mean `runner_queue_s`** on `pull_request` (`83.0%–97.3%`) and **`74–180s`** on `merge_group` (`57.2%–86.8%`). This is account-wide GitHub Team 60-concurrent-job pool saturation (ADR-276) and cannot be reduced by per-workflow execution tuning on those root checks.
2. **Zombie concurrency lock on cancelled PR runs in `pr-quality-guards.yml` (and constrained `ci.yml` analogue):** `.github/workflows/pr-quality-guards.yml` declares workflow-level `concurrency: cancel-in-progress: ${{ github.event_name == 'pull_request' }}`, yet advisory job `jobs.quality-advisory` declares `if: always() && github.event_name == 'pull_request'` **without `!cancelled()`** (`7/24` PR runs hit `conc > 60s`, up to `1136s`). On superseded PR pushes, the cancelled run spawns `quality-advisory` (~7.5+ min execution on a dead commit), wasting hosted-runner capacity and holding the workflow-level concurrency lock while every job of the new head's run (`dependency-review`, `skill-security-scan PR gate`, `quality-guards`) sits frozen with zero jobs created (`tail_mean_conc = 363–481s`). Filed as **#14319** (`pr-quality-guards.yml` `jobs.quality-advisory` only — advisory job, zero `ADR-032` fail-open risk). By contrast, `.github/workflows/ci.yml` shows a smaller PR concurrency wait (`p90_conc = 344s`, `tail_mean_conc = 115–159s`, **below** CTO Item 4's `180s` materiality floor) from `jobs.test`'s `always()` without `!cancelled()`; adding `!cancelled()` to required check `jobs.test` is **prohibited** under `ADR-032` / `ADR-276` Decision 4 (a `skipped` required check can pass fail-open on manual/merge-queue cancellation), `#7931 part 2`, and three pinning test suites (`ci-test-aggregator-diagnosis.test.sh`, `ci-push-dedupe.test.sh`, `ci-draft-light.test.sh`).
3. **2-hop fast-path queue amplification + unguarded `preflight` (`sentry-destroy-required`, `rundevoo-destroy-required`, `vendor-pin-required`):** Across the 30-run PR sample, **`23/24` (`95.8%`)** of sentry and rundevoo runs and **`23/23` (`100%`)** of vendor-pin runs took the fast path (middle heavy job skipped). Yet each workflow still schedules two sequential hosted jobs (`detect-changes` → `*-required`), paying the 60-job pool runner queue twice (`tail_mean_dag = 243–443s` with `86.9%–93.2%` `dag_upstream_queue_s`, plus `171–271s` on the aggregator itself). Worse, in `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml`, `jobs.preflight` has **no `if:` event guard** and acquires a hosted runner on every `pull_request` and `merge_group` run even though its sole consumer (`jobs.apply`) only runs on `push`/`workflow_dispatch` on `main` — totaling **5 wasted hosted-runner acquisitions per PR and per `merge_group` run** across the three workflows (and contributing to the sweep-line `dag_upstream_queue_s` upper bound). In addition, `apply-sentry-infra.yml` and `apply-rundevoo-infra.yml` declare `concurrency: cancel-in-progress: false` at workflow level instead of job level on `apply`. Filed as **#14320**.

## Disposition Table (Every Breached, Over-Goal, or `#12755` Baseline-Breached Check)

Materiality & ADR bar (CTO Ruling Item 4): file a grouped `meta/machinery` follow-up issue only when reducible tail wait `>= 180s` and the structural fix respects `ADR-006`, `ADR-032`, `ADR-216`, and `ADR-276`. Every non-`test` PR check breached on the `#12755` `2026-12-12T02:25:20Z` baseline (all 13) plus `test` is accounted for below.

| Check (Surface) | 30-Run p90 / Status (`#12755` 2026-12-12) | Attribution & Dominant Tail-Mean Wait | Root-Check & Workflow YAML Evaluation | Disposition |
|---|---|---|---|---|
| `dependency-review` (PR) | 839s `BREACH` (972s `BREACH`) | `concurrency-serialization` (`conc=462s` `65.7%`, `q=232s` `33.0%`, `exec=9s`) | `pr-quality-guards.yml` `quality-advisory` missing `!cancelled()` freezes new PR run behind cancelled run (`462s >= 180s`). Secondary `q=232s` matches root baseline. | **Filed #14319** |
| `skill-security-scan PR gate` (PR / MG) | 723s `BREACH` / 83s `OK` (975s PR / 201s MG `BREACH`) | `concurrency-serialization` PR (`conc=481s` `67.7%`, `q=198s` `27.9%`, `exec=31s`); `runner-queue` MG (`q=94s`) | Same `pr-quality-guards.yml` `quality-advisory` missing `!cancelled()` zombie concurrency lock (`481s >= 180s`). MG `q=94s` matches root baseline. | **Filed #14319** |
| `quality-guards` (PR) | 1066s `OK` (1503s `BREACH`) | `mixed (execution+concurrency-serialization)` (`exec=524s` `47.2%`, `conc=363s` `32.7%`, `q=223s`) | `conc=363s >= 180s` shares the `pr-quality-guards.yml` `quality-advisory` `!cancelled()` fix; `exec=524s` (`633s` MG) is serialized umbrella execution (`#12089` trade-off, not DAG/concurrency wait). | **Filed #14319** (concurrency slice); execution irreducible to DAG/concurrency |
| `sentry-destroy-required` (PR / MG) | 589s `BREACH` / 171s `BREACH` (2488s PR / 340s MG `BREACH`) | `DAG-position (upstream-queue)` PR (`dag=443s` `67.4%`, `93.2%` up-q, `q=171s`); `mixed` MG (`dag=86s`) | `23/24` PR runs fast-path (`plan_pr` skipped); 2-hop `detect-changes` → `sentry-destroy-required` doubles queue wait (`443s >= 180s`), plus unguarded `jobs.preflight` runs on PR/MG. Workflow-level `concurrency:` (`conc=21s` tail) should scope to `jobs.apply` under `ADR-006`/`ADR-216`. | **Filed #14320** |
| `rundevoo-destroy-required` (PR / MG) | 558s `BREACH` / 149s `OK` (2528s PR / 295s MG `BREACH`) | `DAG-position (upstream-queue)` PR (`dag=343s` `56.2%`, `87.3%` up-q, `q=197s`, `conc=47s`) | `23/24` PR runs fast-path (`plan_pr` skipped); identical 2-hop queue amplification (`343s >= 180s`), unguarded `jobs.preflight`, and workflow-level `concurrency:` (`p90_conc=124s`). | **Filed #14320** |
| `vendor-pin-required` (PR / MG) | 481s `BREACH` / 251s `BREACH` (2485s PR / 239s MG `BREACH`) | `runner-queue` PR (`q=271s` `50.6%`, `dag=243s` `45.4%`, `86.9%` up-q); `mixed` MG (`q=99s`, `dag=80s`) | `23/23` PR runs fast-path (`verify-upstream-blobs` skipped); `tail_mean_dag=243s >= 180s` is pure 2-hop `detect-changes` → `vendor-pin-required` queue amplification (`concurrency:` already job-scoped). | **Filed #14320** |
| `oracle-review-required` (PR / MG) | 703s `BREACH` / 200s `BREACH` (706s PR / 269s MG `BREACH`) | `runner-queue` PR (`q=435s` `70.5%`, `conc=159s` `25.9%`, `dag=0s`); `runner-queue` MG (`q=180s` `86.8%`) | Root check in `ci.yml` (`dag=0s`); `q=435s` PR / `180s` MG is account-wide 60-job pool saturation (irreducible per-workflow). Secondary `conc=159s` PR (`< 180s` floor) is constrained by `ADR-032`/`ADR-276` Decision 4 on `jobs.test`. | **Irreducible wait** (fleet runner supply in `#13852` / epic `#11556`) |
| `e2e` (PR) | 890s `OK` (1210s `BREACH`/`OVER_GOAL`) | `runner-queue` (`q=487s` `53.5%`, `exec=285s` `31.3%`, `conc=138s` `15.2%`, `dag=0s`) | Root job in `ci.yml` (`dag=0s`); `q=487s` is account-wide 60-job pool saturation, `exec=285s` is real Playwright run, `conc=138s < 180s` floor (constrained by `ADR-032`/`ADR-276` on `jobs.test`). | **Irreducible wait** (fleet runner supply in `#13852` / epic `#11556`) |
| `guards-ruleset` (PR) | 793s `OK` (962s `BREACH`) | `runner-queue` (`q=475s` `67.1%`, `conc=159s` `22.5%`, `exec=74s` `10.4%`, `dag=0s`) | Root job in `ci.yml` (`dag=0s`); `q=475s` is account-wide 60-job pool saturation, `conc=159s < 180s` floor (constrained by `ADR-032`/`ADR-276` on `jobs.test`). | **Irreducible wait** (fleet runner supply in `#13852` / epic `#11556`) |
| `secret-guards` (PR) | 246s `OK` (717s `BREACH`) | `runner-queue` (`q=257s` `83.0%`, `exec=51s` `16.5%`, `conc=1s`, `dag=0s`) | Root job in `secret-scan.yml` (`dag=0s`, `conc=1s`, no unguarded `if: always()` job); `q=257s` is pure 60-job pool saturation. | **Irreducible wait** (fleet runner supply in `#13852` / epic `#11556`) |
| `cla-check` (PR) | 317s `BREACH` (762s `BREACH`) | `runner-queue` (`q=299s` `97.3%`, `conc=0s`, `dag=0s`, `exec=8s`) | Concurrency-free root job (`cla.yml`); `q=299s` is pure 60-job pool saturation. (`merge_group` is `36s` `synthetic`.) | **Irreducible wait** (fleet runner supply in `#13852` / epic `#11556`) |
| `cla-evidence` (PR) | 417s `BREACH` (832s `BREACH`) | `runner-queue` (`q=350s` `83.8%`, `conc=1s`, `dag=0s`, `exec=67s`) | Per-head-SHA concurrency-isolated root job (`cla-evidence.yml`; no cross-push serialization); `q=350s` is pure 60-job pool saturation. (`merge_group` is `36s` `synthetic`.) | **Irreducible wait** (fleet runner supply in `#13852` / epic `#11556`) |
| `tenant-integration-required` (PR) | 839s `OK` (2285s `BREACH`) | `DAG-position (upstream-exec)` (`dag=712s` `81.3%`, `80.8%` up-exec, `q=141s`, `conc=1s`) | Bimodal: `5/23` slow-path runs executed `tenant-integration` against dev Supabase (`80.8%` upstream-exec; `concurrency:` already job-scoped). Aggregator cannot bypass `tenant-integration` under `ADR-032`; narrowing the test set is already tracked in `#12905`. (`merge_group` `dag=70s < 180s` floor.) | **Irreducible DAG wait** (test-set scope already tracked in **#12905**) |
| `test` (PR / MG) | 4062s `BREACH`/`OVER_GOAL` / 3172s `BREACH`/`OVER_GOAL` (4396s / 3239s) | `DAG-position (upstream-exec)` (`dag=3789s` `95.6%` PR, `3249s` `99.3%` MG; `94.2%–97.6%` up-exec) | Dominated by `test-scripts` shard execution (`conc=115s < 180s` PR constrained by `ADR-032`/`ADR-276` on `jobs.test`). Already owned by `#14159`, `#14252`, and `#13881`. | **Already tracked** (**#14159**, **#14252**, **#13881**) |

## Filed Follow-Up Issues

- **#14319** — `ci: stop cancelled PR runs from holding concurrency locks via unguarded if: always() in pr-quality-guards.yml (epic #11556)` (`meta/machinery`, `priority/p2-medium`, `Phase 4: Validate + Scale`).
- **#14320** — `ci: collapse 2-hop detect-changes -> *-required fast-path queue amplification and gate preflight in sentry, rundevoo, and vendor-pin workflows (epic #11556)` (`meta/machinery`, `priority/p2-medium`, `Phase 4: Validate + Scale`).
