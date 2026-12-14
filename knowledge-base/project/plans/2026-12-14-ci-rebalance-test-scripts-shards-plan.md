---
title: "ci: rebalance test-scripts shards by measured suite time (epic #11556 Lever A)"
type: refactor
date: 2026-12-14
slug: ci-rebalance-test-scripts-shards
branch: feat-one-shot-14042-rebalance-test-scripts-shards
issue: 14042
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# ci: rebalance test-scripts shards by measured suite time (epic #11556 Lever A)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** Overview, Research Insights, Files to Edit, Technical Approach (Phases 1–3), Guard Contract, Test Scenarios, Dependencies & Risks
**Agents used:** Repo Shard Consumer Analyst (`research`), Shard Learnings Researcher (`research`), CTO Technical Ruling Agent (`soleur:engineering:cto`), SpecFlow Analyzer (`soleur:product:spec-flow-analyzer`), Plan Review Panel (`soleur:engineering:review:code-simplicity-reviewer` + `soleur:engineering:review:architecture-strategist`)

### Key Improvements

1. **Prevented exact-equality CI breakage (`fixture-relative-assert.baseline.txt`):** Folded `GROUP_SHAPE` into the single existing `>> "$WORK/legs.txt"` redirect arm in `scripts/watch-shard-balance-11564.sh` (keeping exact site count `5`) and required `assert_fixture_dir` before every new fixture redirect/`cp` in `scripts/watch-shard-balance-11564.test.sh` (`35`) and `plugins/soleur/test/regenerate-shard-manifest.test.sh` (`56`) with zero baseline churn.
2. **Closed vacuous Guard 1 & Guard 2 mutation rows:** Required mock `gh run list` in both test suites to honor `-L <lim>` via `head -n "$lim"` (making Guard 1 Mutation #1 non-vacuous), added interleaved empty-after-bearing runs (Guard 1 Mutation #4), and wired `WATCH_GEN="$MOCKD/fake-gen.py"` in S28 to exercise multi-group `GROUP_SHAPE` independence (Guard 2 Mutation #3) and hostile injection defense (Guard 2 Mutation #4).
3. **Eliminated `awk` string-compare, `n_wf`, AP-021, and `--runs < 1` edge cases:** Coerced `GROUP_SHAPE` counts with `+0` in `awk`, pinned `GROUP_SHAPE` to `len(legs_sorted)` (never `n_wf`, which passes light's `12` into heavy in the default loop), tracked live `scanned` iterations for AP-021 diagnostic honesty, added `--runs >= 1` validation, and kept `--run <id>` strictly `allow_empty=False`.
4. **Prevented live downstream budget failures:** Measured `scripts/workflow-consumer-suites.sh --census-check` (`448,456 -> 477,520ms > 450,000ms` on fresh medians) and planned moving non-pinned `plugins/soleur/test/ship-battery-owed.test.sh` (`43,137ms`) to `exclude` (`cost:`) while keeping pinned `pr-fanout-ledger.test.sh` untouched; added oracle-lane leg `2/5` (`<= 1,500,000ms`) scratch check and post-review `--incremental --allow-growth --write` merge-sync recipe.

### New Considerations Discovered

- `plugins/soleur/test/fixture-relative-assert.test.sh` enforces exact row equality (`diff`, not `<=`) on `watch-shard-balance-11564.sh` (`5`), `watch-shard-balance-11564.test.sh` (`35`), and `regenerate-shard-manifest.test.sh` (`56`).
- `.claude/hooks/grep-q-pipe-guard.test.sh:2270` pins `watch-shard-balance-11564.test.sh` to exactly `1` `--body-file -` drain site (keeping the single `gh` stub in `mkscene` and using `WATCH_GEN` for fake generator output preserves it).
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md:105-106,293-305` and docstrings in `scripts/regenerate-shard-manifest.py` explicitly state the old `--runs counts SCANNED runs` contract and must update in lockstep with Phase 1.

## Overview

Rebalance the `K=12` `test-scripts` and `K=3` `test-scripts-heavy` CI shard manifests and committed duration tables from five fresh artifact-bearing green `merge_group` `ci.yml` runs, verify queue-vs-execution latency attribution on recent `pull_request` and `merge_group` runs (Ref #14041), reconcile all downstream committed-weight guards (`suite-weight-exemptions.tsv`, `pr-battery-gate-saving-9323.test.sh`, `workflow-consumer-census.tsv`, `ci-test-scripts-sharding.md`), and close two live drift-detection defects in `scripts/regenerate-shard-manifest.py` and `scripts/watch-shard-balance-11564.sh` (docs-only `merge_group` sample starvation after PR #13970, and permanent unactionable `leg-predicted heavy` alerts on 3-on-3 atomic heavy legs keeping Ref #11995 open).

## Stack Skills

- soleur:typescript-node (repo contains `apps/web-platform/tsconfig.json`; no TypeScript files are edited by this plan)
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform; no Next.js files are edited by this plan)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified live (2026-12-14):** `#14042` (`OPEN`, draft PR `#14157` on this branch — collision precheck `SOLEUR_COLLISION exit=10 prs=14157 foreign=none`, self-PR only), `#11556` (`OPEN`), `#11995` (`OPEN`, latest Dec 8 comment reports `leg-predicted heavy max=739242ms mean=501357ms` and `leg-observed light max=1696468ms bound=1300214ms` on only 2 artifact-bearing runs), `#14041` (`OPEN`), `#12755` (`OPEN`, Dec 12 `test` PR p90 `4396s` / MQ p90 `3239s`), `#14131` (`OPEN`, intra-shard `--jobs` parallelism), `#13881` (`OPEN`), `#13882` (`OPEN`, PR `#14120` merged on 2026-12-13 cutting `debug-probe-residue.test.sh` to `345ms` median), `#11562` (`CLOSED`), `#11564` (`CLOSED` by PR `#11728`).
- **Stale premise in `#14042` corrected:** `#14042` described shard assignment as *"essentially static/categorical, derived from file membership"* over 8 shards totaling ~233 min. On `origin/main`, duration-aware offline sticky-LPT assignment (`ADR-240`) has been live since 2026-09-23 in `scripts/regenerate-shard-manifest.py`, widened to `K=12` in `#12964` (2026-11-19), and last fully repriced on 2026-12-10 in `#13849` (PR `#13877`).
- **Active drift verified live (worse than `#11995`):** Live `bash scripts/watch-shard-balance-11564.sh --print-report` and a 5-run artifact-bearing `merge_group` sample (`49216741884`, `49206999248`, `49201971520`, `49195417995`, `49188793201`) show `LEG_OBSERVED` ranging `1,010.7s` (leg 11) to `2,163.5s` (leg 10) and `2,116.1s` (leg 8) — a **`1,152.8s` (19.2 min) spread** and **`1.440x` `BOUND_PERFECT` (`1,502.1s`)**.
- **Root causes of the 4-day drift since PR `#13877`:**
  1. `scripts/jump-flip-preflight` landed via `--incremental` at `1,658ms` (`src=floor`) on leg 10 and actually measures **`509,421ms`** (`[382.2..603.5]s`).
  2. `.claude/hooks/hook-suite-dep-unresolved.test.sh` on leg 8 grew **23.6x** (`10,837ms -> 255,494ms`, `[252.6..321.6]s`, `PRICE_DRIFT_ROW`) after commit `cd193831d9` (`#13974`) added arm-level `if command -v timeout` checks inside `pre-merge-rebase.test.sh` (`204s`) and `ship-unpushed-commits-gate.test.sh` (`51s`), causing `hook-suite-dep-unresolved` to execute both full suites end-to-end.
  3. `scripts/test-all-affected-c` on leg 8 doubled (`503,936ms -> 1,049,311ms`, `[1042.9..1790.4]s`) after `#13877` and `#13920` added 4 full untrimmed real-corpus `--print-selection` calls to block 34 (`f2d`, `f2w`, `f2y`, `f2z`), bringing `-c` to 10 full walks.
  4. `scripts/test-all-affected-d` on leg 3 (`551,692ms -> 866,420ms`, `[553.7..907.0]s`) and `scripts/test-all-group-affected` on leg 1 (`559,517ms -> 633,622ms`, `[623.8..913.5]s`) scaled past `600s` with runner/index growth (`8,506` lines in `scripts/test-all.sh`, `6,004` lines in `scripts/lib/test-affected-paths.sh`).
  5. `scripts/workflow-consumer-suites` landed at `1,658ms` floor on leg 9 and measures `63,290ms`; `scripts/pre-push-ratchet-lane` grew `22,168 -> 107,995ms`.

### Queue vs. Execution Attribution (Phase 0.6c Value-Proposition Measurement & Ref #14041 Dependency)

Measured via `gh api repos/jikig-ai/soleur/actions/runs/<id>/jobs?per_page=100` on the last 10 full green `merge_group` runs (`49216741884`..`49165238455`) and 10 full green `pull_request` runs (`49211761809`..`49161241441`) on 2026-12-14:

| Surface (10 full runs each) | Queue wait `started_at - created_at` | `test-scripts` exec `completed_at - started_at` | Exec spread (`max - min`) | Slowest leg identity | `test` aggregate critical path |
|---|---|---|---|---|---|
| `merge_group` | median max `~81s` (`34..975s`; 6/10 runs `<= 82s`) | median max `~2,264s` (`2,148..3,343s`) | `902..2,300s` (median `1,119s`) | leg `8/12` (6/10), leg `10/12` (2/10) | `test-scripts` max wall + `5-7s` on **10/10** runs (`heavy` max `803..1,524s`) |
| `pull_request` | median max `~128s` (`41..2,809s`; 7/10 runs `<= 254s`; 3 burst spikes `667..2,809s`) | median max `~2,087s` (`1,708..3,531s`) | `984..2,475s` (median `1,359s`) | leg `10/12` (3/10), leg `8/12` (3/10), leg `12/12` (3/10) | Execution dominates on **9/10** runs (only run `49189626061` had queue `2,809s > exec 1,939s`) |

**Measured rebalance saving (5-run actual replay, K=12 sticky-LPT, 39/848 suites moved):**

- Predicted K=12 spread: **`1,152.8s` (`LEG_OBSERVED`) -> `70.1s`** (`1,470.8..1,540.8s`, `1.026x` `BOUND_PERFECT = 1,502.1s`).
- Replayed 5-run actual median slowest-leg suite time: **`2,474.6s -> 1,892.9s`** (**`-581.7s` / `-9.7 min` / `-23.5%`**).
- Replayed 5-run actual worst slowest-leg suite time: **`3,285.6s -> 2,458.3s`** (**`-827.3s` / `-13.8 min` / `-25.2%`**).
- Replayed 5-run actual median leg spread: **`1,473.9s -> 862.9s`** (**`-611.0s` / `-10.2 min` / `-41.5%`**).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. Rebalance `test-scripts` (`K=12`) and `test-scripts-heavy` (`K=3`) shard assignments and committed duration tables from 5 fresh artifact-bearing green `merge_group` runs so observed leg spread tightens materially (`1,152.8s -> ~70s` predicted; `-582s` median max actuals).
2. Establish and document queue-vs-execution attribution on recent `pull_request` and `merge_group` runs before deciding shard count (`#14041` Dependency).
3. Maintain runner-count invariance (`K=12` light, `K=3` heavy) per CTO Ruling T2.
4. Keep every shard determinism, totality-mutations, manifest, fast-tier, corpus-weight, workflow-consumer-census, oracle-lane, and battery-saving guard green.
5. Make drift detection (`watch-shard-balance-11564.sh`) and multi-run regeneration (`regenerate-shard-manifest.py --runs N`) immune to docs-only `merge_group` run starvation (`#13970`) and unactionable atomic heavy-leg predicted alerts (`#11995`).

**Cut List (mechanisms proposed in `#14042` already covered on `origin/main`):**

- *Build duration-based greedy bin-packing in `regenerate-shard-manifest.py`* -> Property 1 -> already covered by `assign()` sticky-LPT (`EPSILON_FRACTION=0.05`) + `separate_arm_groups()` in `scripts/regenerate-shard-manifest.py` (`ADR-240`), packing 848 suites to `70.1s` spread (`1.026x`).
- *Create committed duration/assignment TSV SSOTs* -> Property 1 -> already covered by `scripts/suite-durations{,-heavy}.tsv` and `scripts/suite-shard-legs{,-heavy}.tsv` enforced by `plugins/soleur/test/scripts-shard-manifest.test.sh`.
- *Create a new scheduled drift watch* -> Property 5 -> already covered by `.github/workflows/shard-balance-watch.yml` (weekly `Tue 09:41 UTC`) + `scripts/watch-shard-balance-11564.sh`.
- *Per-suite runtime optimization / `--rows` re-splitting of slow outliers* -> explicitly out of scope per `#14042` ("not per-suite work") and CTO Ruling T1; tracked via dedicated follow-up issue(s) cited in `scripts/suite-weight-exemptions.tsv`.

### Key Codebase & Institutional Learnings Applied

- **Bimodal 5-run windows (`2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md`):** Re-evaluate every threshold (`10,000ms` fast-tier, `600,000ms` corpus cap, `1.30x` exemption slack, `450,000ms` workflow-consumer census budget, `1,500,000ms` oracle-lane leg cap, `pr-battery-gate-saving-9323` realized-saving literals) on the exact `--write` 5-run window at work time, and dry-run in scratch before overwriting committed tables.
- **Post-review merge sync (`2026-12-10`, `2026-12-04`, `generated-tsv-conflicts-resolve-semantically-20261116.md`):** If `origin/main` lands new suites while this PR is open, keep THIS branch's reviewed 5-run TSVs (never take `MERGE_HEAD`'s) and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (or `--incremental --allow-growth --write` if `origin/main` modified/deleted a `src=measured` suite and shifted the `merge-base` `violations_digest`) so `# growth-acked=` and all reviewed medians survive intact.
- **Downstream breakage & exact-equality baseline traps discovered during research & SpecFlow:**
  - `plugins/soleur/test/fixture-relative-assert.baseline.txt`: exact row-equality pins `watch-shard-balance-11564.sh=5` (`:639`), `watch-shard-balance-11564.test.sh=35` (`:640`), `regenerate-shard-manifest.test.sh=56` (`:494`). Fold `GROUP_SHAPE` into the existing single `>> "$WORK/legs.txt"` redirect arm (`:153`) and call `assert_fixture_dir` before every new fixture redirect/`cp` in both test suites so all three baseline counts stay exact with zero baseline edits.
  - `.claude/hooks/grep-q-pipe-guard.test.sh:2270`: pins `watch-shard-balance-11564.test.sh` to `1` `--body-file -` drain site; keep the single `gh` mock in `mkscene` and use `WATCH_GEN` for fake generator output.
  - `scripts/workflow-consumer-suites.sh --census-check`: currently at **`448,456ms / 450,000ms`** (`1,544ms` headroom). Fresh 5-run medians raise it to **`477,520ms` (+29,064ms)**, which fails `workflow-consumer-suites.test.sh` row `L2` unless reconciled by moving the heaviest non-pinned census row (`plugins/soleur/test/ship-battery-owed.test.sh`, `43,137ms`, still covered by `scripts/token-sweep-registry.tsv:3`) to `exclude` (`cost:`) — dropping total to `434,383ms` (`15,617ms` headroom). Never exclude `plugins/soleur/test/pr-fanout-ledger.test.sh` (pinned by rows `L1`/`L4`). Also refresh stale prose on `scripts/workflow-consumer-census.tsv:61` (`scripts/jump-flip-preflight.test.sh`).
  - `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`: hardcodes `realized_saving_min=71.4` (`:360`) and `realized_saving_min=27.2` (`:373`) derived live from `scripts/suite-durations{,-heavy}.tsv`. On fresh medians these shift to **`85.5`** and **`41.5`** (recompute on exact work-time `--write` TSVs and update `:79,142,155,361,366` comments including un-deduped numbers).
  - `scripts/test-all-fast-tier-budget.test.sh`: currently **0** suites > `10,000ms`, sum `166,696ms <= 300,000ms` on fresh 5-run medians (thanks to `#14120`). Still re-verify immediately after work-time `--write`.
  - `scripts/ci-oracle-lane.test.sh`: leg `2/5` carries `test-all-affected-c` alone (`1,049.3s` median, `1,790.4s` slow-VM max vs `1,500s` cap at `:1443`) — verify all 5 oracle legs `<= 1,500,000ms` during Phase 2 Step 1 scratch dry-run.
  - `plugins/soleur/test/regenerate-shard-manifest.test.sh` Fixture `Z3`: asserts `FLOOR_UNMEASURED heavy 0` (`:1354`) — satisfied (`3/3 measured`). Fixture `EV` (`:1757,1764`) runs `heavy`/`infra` against a light-only stub yielding 0 artifact-bearing runs — the over-fetch loop must fall back safely to `cand_ids[:target_n]` so `prov = str(run_ids[0])` never raises `IndexError`.
  - **Negative-claim verification (`deepen-plan` §4.45):** Verified via `git grep` on worktree HEAD that (a) zero tests assert `sampled runs:` or `Sample: last` on `watch-shard-balance-11564.sh`; (b) zero tests in `workflow-consumer-suites.test.sh` pin `ship-battery-owed.test.sh`; (c) `.github/workflows/` is untouched (`ci.yml` already co-gates `test-scripts` and `test-scripts-heavy` under `oracle-selection` at `:377-395,1965,2204`); and (d) `GROUP_SHAPE` never enters `${findings[@]}` or `/^LEG_OBSERVED/`.

### Research Reconciliation — Spec vs. Codebase

| Issue #14042 Claim | Codebase Reality (`origin/main`, 2026-12-14) | Plan Response |
|---|---|---|
| "Shard assignment remains essentially static/categorical, derived from file membership... ~233 min across 8 shards" | Offline sticky-LPT duration packing (`ADR-240`) has been live at `K=12` since `#12964` and was repriced 2026-12-10 (`#13877`), but drifted back to `1,152.8s` spread in 4 days due to `jump-flip-preflight` (floor->509s), `hook-suite-dep-unresolved` (11s->255s), and `test-all-affected-{c,d}` growth. | Cut duplicate bin-packing design (Phase 0.6b); run fresh 5-run dual-group reprice + harden the two real generator/watch defects. |
| "Dependency: `#14041` latency decomposition should land first or in parallel" | `#14041` is still `OPEN`. Live jobs-API decomposition across 10 `merge_group` + 10 `pull_request` runs confirms execution accounts for ~87-98% of `test` wall-clock on `merge_group` and dominates 9/10 `pull_request` runs. | Record full queue-vs-execution table in `ci-test-scripts-sharding.md` and proceed with `K=12` rebalance. |
| "`watch-shard-balance-11564.sh` thresholds may need recalibration" | Thresholds (`300s`, `1.30x`, `4x`/`120s`) already caught all live offenders; the actual defects are (a) `-L 5` sampling docs-only runs (`#13970`) and starving the median down to 1-4 runs, and (b) `leg-predicted heavy` firing permanently on unmovable 3-on-3 atomic floors (`#11995`). | Keep thresholds unchanged; fix artifact-bearing over-fetch in both generator & watch and gate `leg-predicted` on `n_suites > n_legs` via `GROUP_SHAPE` (CTO Ruling T3). |

## Problem Statement

Despite `K=12` duration-aware sharding (`ADR-240`, last repriced in PR `#13877` on 2026-12-10), `test-scripts` shard balance has drifted to a `1,152.8s` (19.2 min) observed median spread (`1,010.7s` leg 11 vs `2,163.5s` leg 10 and `2,116.1s` leg 8; `1.440x` `BOUND_PERFECT = 1,502.1s`), pushing real `merge_group` worst-leg execution to `2,148..3,343s` (36-56 min) and `test` PR p90 to `4,396s` (`#12755`). Compounding this, two systemic machinery defects degrade drift detection and regeneration:

1. **Docs-only `merge_group` sample starvation:** After PR `#13970`, docs-only `merge_group` runs skip `test-scripts` and emit zero `suite-timings-scripts-*` artifacts. Both `scripts/watch-shard-balance-11564.sh` (`-L "$SAMPLE"`) and `scripts/regenerate-shard-manifest.py` (`green_main_runs(..., n=5)`) scan only 5 runs and skip empty ones, silently shrinking the 5-run median to 1-4 runs (observed live: 4/5 on 2026-12-14; 1/5 and 2/5 in `#11995`) and starving `PRICE_DRIFT_MIN_TIMED=3`.
2. **Unactionable `leg-predicted heavy` alert noise:** `scripts/watch-shard-balance-11564.sh` evaluates `LEG_DRIFT_RATIO=1.30` on `LEG_PREDICTED heavy` even though `heavy` holds 3 atomic suites across 3 legs where no packing can alter `max/mean`, keeping tracker `#11995` permanently open since 2026-11-04 and burying actionable light-leg drift.

## Proposed Solution

Following CTO Rulings T1–T4 (recorded in `knowledge-base/project/specs/feat-one-shot-14042-rebalance-test-scripts-shards/decision-challenges.md`):

1. **Harden artifact-bearing over-fetch (`scripts/regenerate-shard-manifest.py` + `scripts/watch-shard-balance-11564.sh`, CTO Ruling T3a):**
   - In `scripts/regenerate-shard-manifest.py`, validate `--runs >= 1` (`die("--runs must be >= 1")`), keep explicit `--run <id>` strictly `allow_empty=False`, and in `--runs N` query up to `max(N * 4, 20)` candidate runs from `green_main_runs()` newest-first, collecting `fetch_timings_from_run(..., allow_empty=True)` until `N` artifact-bearing runs (`bool(t)`) are collected (or candidates exhaust). Warn on empty-after-merge runs and on `0 < len(bearing_ids) < target_n` shortfalls. Stamp `prov` / `runs_csv` from `bearing_ids` (falling back safely to `cand_ids[:target_n]` if zero runs carried artifacts so redirected/stub invocations never raise `IndexError`, while preserving the existing zero-measured refusal on committed `--write`).
   - In `scripts/watch-shard-balance-11564.sh`, set `SCAN_LIMIT=$((SAMPLE * 4))`, query `-L "$SCAN_LIMIT"`, track `scanned=$((scanned + 1))` per iteration, and `break` as soon as `${#run_dirs[@]} -ge SAMPLE`. Preserve `exit 3` on zero artifact-bearing runs, rename `:79` to `candidate runs:`, and emit the AP-021-honest line `Sample: last %s scanned green \`merge_group\` \`ci.yml\` runs (%s artifact-bearing; target %s).`.
2. **Gate `leg-predicted` on packability (`n_suites > n_legs`, CTO Ruling T3b):**
   - In `scripts/regenerate-shard-manifest.py` `drift_report_group()`, emit an additive `GROUP_SHAPE <group> <n_suites> <n_legs>` stdout row using `len(incumbent)` and `len(legs_sorted)` (NEVER `n_wf`) while keeping `LEG_PREDICTED <group> <leg> <sum>` emission byte-identical for all existing consumers (`Z2`/`Z3`).
   - In `scripts/watch-shard-balance-11564.sh:153`, fold `GROUP_SHAPE` into the existing single `>> "$WORK/legs.txt"` redirect arm (preserving exact `fixture-relative-assert.baseline.txt` count `5`), strictly validating `read -r _ g ns nl rest <<<"$line"` with `[[ -z "$rest" && "$g" =~ ^[A-Za-z0-9_-]+$ && "$ns" =~ ^[0-9]+$ && "$nl" =~ ^[0-9]+$ ]]`. In the `awk` block (`:164-171`), coerce counts numerically (`$3+0`, `$4+0`) and skip `g` when `has_sh[g] && sh_s[g] <= sh_l[g]` (backwards-compatible default: packable if `GROUP_SHAPE` is absent).
3. **Reprice and rebalance `K=12` light + `K=3` heavy tables from 5 fresh artifact-bearing `merge_group` runs (CTO Rulings T2 & T4):**
   - Pull the 5 newest artifact-bearing green `merge_group` `ci.yml` runs at work time into `/tmp/<scratch>/<run_id>` (numeric `<run_id>` dir names so `# generated-from-runs=local:<r1>,...` preserves run IDs and pins light+heavy to the exact same 5 runs; clean up `/tmp` on exit).
   - Dry-run in scratch first to verify `0 at floor`, spread `< 100s`, oracle leg `2/5 <= 1,500,000ms`, and `ALWAYS_ON` caps; then run `--timings-dir ... --allow-growth --write` for both `light` (`K=12`) and `--group heavy` (`K=3`), keeping `K=12` / `K=3` constant.
4. **Reconcile downstream guards and file tracking issues for over-600s suites (CTO Ruling T1):**
   - File dedicated per-suite reduction/split tracking issue(s) (with `--milestone "Post-MVP / Later"` and verified labels `type/chore`, `priority/p2-medium`, `domain/engineering`, `meta/machinery`) for the suites crossing `CORPUS_SUITE_CAP_MS=600000` on the final work-time `--write` medians (expected: `scripts/test-all-affected-c`, `scripts/test-all-affected-d`, `scripts/test-all-group-affected`, `scripts/battery-tag-authorship-mutations`, plus noting `scripts/jump-flip-preflight` and `.claude/hooks/hook-suite-dep-unresolved.test.sh`).
   - Update `scripts/suite-weight-exemptions.tsv`: add bounded temporary exemption rows (`cap_ms` at `~1.12x–1.15x` committed weight, citing the new `#NNN` tracking issue) for every suite `> 600,000ms` on the final `--write` medians, and tighten `tests/scripts/registry-gate-mutation-battery`'s `961014` cap if its work-time median drops below `739,242ms` (`1.30x` slack guard).
   - Reconcile `scripts/workflow-consumer-census.tsv`: verify `bash scripts/workflow-consumer-suites.sh --census-check`; move the heaviest non-pinned `census` row (`plugins/soleur/test/ship-battery-owed.test.sh`, `43,137ms`) to `exclude` (`cost: <ms> ms, CI runs it (...)`) so census total stays `<= 450,000ms` (never touch `pr-fanout-ledger.test.sh`), and update row 61 (`scripts/jump-flip-preflight.test.sh`) prose from `unmeasured` to its measured `ms`.
   - Reconcile `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`: update the two hardcoded `realized_saving_min=` expectations (`:360`, `:373`) and adjacent comments (`:79,142,155,361,366` including un-deduped comment numbers) to match the final committed `scripts/suite-durations{,-heavy}.tsv`.
   - Re-verify `scripts/test-all-fast-tier-budget.test.sh` (expected 0 violations on fresh medians).
   - Update `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` (`:105-106`, `:293-305`, and a new 2026-12-14 Measured history entry).

## Files to Edit

| File | Change Summary | Est. Lines |
|---|---|---|
| `scripts/regenerate-shard-manifest.py` | Validate `--runs >= 1`; over-fetch up to `max(N*4, 20)` candidate runs in `--runs N` (keeping `--run` `allow_empty=False`, warning on empty-after-merge & shortfalls, safe empty fallback); emit `GROUP_SHAPE <group> <n_suites> <n_legs>` using `len(legs_sorted)` in `drift_report_group()`; update docstrings/help (`:659-684,935-939,970-978`). | ~45 |
| `scripts/watch-shard-balance-11564.sh` | Scan up to `SCAN_LIMIT=$((SAMPLE * 4))` (`20`) green `merge_group` runs, track `scanned`, break at `SAMPLE` (`5`) bearing runs; fold numeric-validated `GROUP_SHAPE` into the single `>> "$WORK/legs.txt"` arm (`:153`, keeping exact `fixture-relative-assert` count `5`); `+0`-coerced `awk` packability gate (`sh_s[g] <= sh_l[g]`); AP-021 `Sample:` line & header (`:3-5,79,205`). | ~30 |
| `plugins/soleur/test/regenerate-shard-manifest.test.sh` | Add unit tests (with `assert_fixture_dir`, `-L <lim>`-aware mock `gh`, interleaved empty-after-bearing runs, all-empty fallback, `--runs 0` refusal, `GROUP_SHAPE` emission, `check pass`/`check fail`); bump `MIN_CASES` adjacent to its `if` (`:1974`). | ~100 |
| `scripts/watch-shard-balance-11564.test.sh` | Make `mkscene` mock `"run list"` honor `-L <lim>` via `head -n "$lim"`; add S25–S28 (interleaved over-fetch + `-L 20` check + early stop; atomic 2-on-2 suppression with balanced observed timings; packable 3-on-2 firing; `WATCH_GEN` multi-group independence + hostile injection + non-canonical must-PASS; `assert_fixture_dir` on every fixture; `unset SCENE_DUR SCENE_MAN WATCH_GEN`; keep `finish \|\| exit 1` last); bump `MIN_ASSERTIONS` (`:526`). | ~110 |
| `scripts/suite-durations.tsv` | Re-priced 848 measured rows from 5 fresh artifact-bearing green `merge_group` runs (`--allow-growth`, `# growth-acked=`). | ~850 (generated data) |
| `scripts/suite-shard-legs.tsv` | Rebalanced `K=12` sticky-LPT shard assignments (~39 suites moved). | ~45 (generated data) |
| `scripts/suite-durations-heavy.tsv` | Re-priced 3 measured heavy rows from the same 5 runs (`--allow-growth`, `# growth-acked=`). | ~8 (generated data) |
| `scripts/suite-shard-legs-heavy.tsv` | Provenance header refresh (`0 moved`). | ~6 (generated data) |
| `scripts/suite-weight-exemptions.tsv` | Add bounded temporary exemptions (`~1.12x–1.15x` cap, citing new `#NNN` tracking issue) for suites exceeding `600,000ms` on the final work-time `--write` medians; reconcile `registry-gate-mutation-battery` cap if needed. | ~6 |
| `scripts/workflow-consumer-census.tsv` | Move `plugins/soleur/test/ship-battery-owed.test.sh` from `census` to `exclude` (`cost:`) so `--census-check` stays `<= 450,000ms` (re-check on final work-time medians); update row 61 (`scripts/jump-flip-preflight.test.sh`) stale `unmeasured` prose. | ~4 |
| `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` | Update hardcoded `realized_saving_min=` literals (`:360`, `:373`) and comments (`:79,142,155,361,366`) to match the final committed `scripts/suite-durations{,-heavy}.tsv`. | ~10 |
| `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` | Update `:105-106` and `:293-305` for over-fetch + `GROUP_SHAPE`, and append 2026-12-14 Measured history entry with queue-vs-execution attribution table (Ref #14041), 5-run rebalance metrics, and G1 violations. | ~55 |

## Files to Create

None.

## Technical Approach

### Implementation Phases

#### Phase 1: Generator & Watch Hardening + Unit Tests (TDD)

1. **Write failing unit tests first** (`cq-write-failing-tests-before`):
   - In `plugins/soleur/test/regenerate-shard-manifest.test.sh` (call `assert_fixture_dir` right after `mkdir -p` for every new fixture dir to keep `fixture-relative-assert.baseline.txt:494` exact at `56`; route every assertion through `check pass`/`check fail`):
     - Add over-fetch fixture with a `-L <lim>`-aware stub `gh` (`head -n "$lim"`) serving 5 candidate runs in interleaved order `[4241=empty, 4242=bearing, 4243=empty, 4244=bearing, 4245=bearing]`: assert `--runs 2 --manifest <tmp> --write` skips `4241` and `4243` with WARNs, aggregates `4242` and `4244` by median, stamps `# generated-from-runs=4242,4244`, and never fetches `4245`.
     - Add all-empty `--runs 2` fixture on redirected `--manifest`: assert clean all-floor degrade with zero `IndexError`; assert `--runs 0` exits 2 (`--runs must be >= 1`).
     - Add `GROUP_SHAPE` assertions verifying `GROUP_SHAPE light <n_suites> <n_legs>` and `GROUP_SHAPE heavy <n_suites> <n_legs>` appear in `--drift-report` with accurate `len(incumbent)` and `len(legs_sorted)` counts.
     - Bump `MIN_CASES` directly above its `if` (`:1974`).
   - In `scripts/watch-shard-balance-11564.test.sh` (call `assert_fixture_dir` before every new redirect/`cp` to keep `fixture-relative-assert.baseline.txt:640` exact at `35`; keep the single `gh` mock in `mkscene` so `grep-q-pipe-guard.test.sh:2270` stays exact at `1`; keep `finish || exit 1` as final line):
     - Update `mkscene` mock `"run list"` (`:69-71`) to parse `-L <lim>` and emit `head -n "$lim" "$MOCKD/run_ids"` when numeric (fallback `cat`).
     - Add `S25` (interleaved over-fetch): seed 8 candidate runs where run 1 fails `gh run download` (unseeded), run 2 is bearing, run 3 has a non-matching artifact dir (`suite-timings-scripts-x`, `bearing=0`), runs 4..7 are bearing, and run 8 is bearing; assert `-L 20` in `$MOCKD/calls`, `artifact-bearing runs: 5`, `Sample: last 7 scanned`, and run 8 is NOT downloaded.
     - Add `S26` (atomic suppression): seed a 2-suite / 2-leg manifest (`GROUP_SHAPE ... 2 2`) with `1000000ms` vs `100000ms` committed durations (`max/mean = 1.82 > 1.30`) and **balanced** observed timings (`5000ms` vs `5000ms`, so `leg-observed` stays silent); assert 0 findings (all-clear).
     - Add `S27` (packable firing): seed a 3-suite / 2-leg manifest (`GROUP_SHAPE ... 3 2`) with 2 suites on leg 1 totaling `1000000ms` and 1 suite on leg 2 totaling `100000ms` plus balanced observed timings; assert `leg-predicted` fires.
     - Add `S28` (multi-group independence + hostile input + non-canonical must-PASS via `WATCH_GEN="$MOCKD/fake-gen.py"`): (a) emit `GROUP_SHAPE heavy 3 3` skewed + `GROUP_SHAPE light 4 2` skewed -> assert `leg-predicted heavy` is suppressed AND `leg-predicted light` fires; (b) emit `GROUP_SHAPE light a[$(touch${IFS}$MOCKD/pwned)] 2` + skewed `LEG_PREDICTED light` -> assert `! -e "$MOCKD/pwned"` AND `leg-predicted light` fires (dropped row defaults packable); (c) emit packable `GROUP_SHAPE light 4 2` with `ratio = 1.25 <= 1.30` -> assert 0 findings. `unset SCENE_DUR SCENE_MAN WATCH_GEN` after.
     - Bump `MIN_ASSERTIONS` (`:526`).
2. **Implement generator changes** (`scripts/regenerate-shard-manifest.py`):
   - Beside `:1012-1013`, add `if args.runs is not None and args.runs < 1: die("--runs must be >= 1")`.
   - In `fetch_timings_from_run()` (`:252-295`), when `names` is non-empty and `not merged` after `merge_tsv`, emit a `WARN` to stderr so all-excluded runs are never silently skipped.
   - In `main()` (`:1306-1316`), keep `if args.run:` separate (`allow_empty=False`); in `else:`, set `target_n = args.runs if args.runs is not None else 5`, `scan_n = max(target_n * 4, 20)`, fetch `cand_ids = green_main_runs(os.path.basename(workflow), scan_n, event)`, iterate newest-first with `allow_empty=True`, keep bearing runs (`if t:`) until `len(bearing_ids) >= target_n`, emit shortfall `WARN` if `0 < len(bearing_ids) < target_n`, and set `run_ids = bearing_ids if bearing_ids else cand_ids[:target_n]`.
   - In `drift_report_group()` (`:723-728`), emit `print(f"GROUP_SHAPE {group} {len(incumbent)} {len(legs_sorted)}")` immediately before `LEG_PREDICTED`. Update docstrings/help (`:659-684,935-939,970-978`).
3. **Implement watch changes** (`scripts/watch-shard-balance-11564.sh`):
   - Set `SCAN_LIMIT=$((SAMPLE * 4))`, pass `-L "$SCAN_LIMIT"` to `gh run list` (`:76`), rename `:79` to `candidate runs:`, track `scanned=$((scanned + 1))` inside `for rid in $runs` (`:83-106`), and `(( ${#run_dirs[@]} >= SAMPLE )) && break`.
   - At `:153`, fold `GROUP_SHAPE` into the single `>> "$WORK/legs.txt"` redirect arm:

     ```bash
     GROUP_SHAPE\ *|LEG_PREDICTED\ *|LEG_OBSERVED\ *)
       if [[ "$line" == GROUP_SHAPE\ * ]]; then
         g="" ns="" nl="" rest=""
         read -r _ g ns nl rest <<<"$line"
         [[ -z "$rest" && "$g" =~ ^[A-Za-z0-9_-]+$ && "$ns" =~ ^[0-9]+$ && "$nl" =~ ^[0-9]+$ ]] || continue
         line="GROUP_SHAPE $g $ns $nl"
       fi
       printf '%s\n' "$line" >> "$WORK/legs.txt" ;;
     ```

   - At `:164-171`, update `awk` to parse `$1 == "GROUP_SHAPE" && NF == 4 { sh_s[$2]=$3+0; sh_l[$2]=$4+0; has_sh[$2]=1; next }`, `$1 == "LEG_PREDICTED" { s[$2"\t"$3]=$4+0 }`, and skip `g` in `END` when `has_sh[g] && sh_s[g] <= sh_l[g]`.
   - At `:205`, emit `Sample: last %s scanned green \`merge_group\` \`ci.yml\` runs (%s artifact-bearing; target %s).` with `"$scanned" "${#run_dirs[@]}" "$SAMPLE"`, and update the script header (`:3-5`).
4. **Run unit tests GREEN:**
   - `bash plugins/soleur/test/regenerate-shard-manifest.test.sh`
   - `bash scripts/watch-shard-balance-11564.test.sh`
   - `bash plugins/soleur/test/fixture-relative-assert.test.sh`
   - `bash .claude/hooks/grep-q-pipe-guard.test.sh`

#### Phase 2: Fresh 5-Run Rebalance & Downstream Guard Reconciliation

1. **Pull 5 fresh artifact-bearing green `merge_group` runs into `/tmp` scratch** (clean up on exit):
   - Download `suite-timings-scripts-*` for the newest 5 green `merge_group` `ci.yml` runs carrying all 12 light + 3 heavy `suite-timings.tsv` artifacts into `/tmp/<scratch>/<run_id>` (numeric `<run_id>` subdirs so `# generated-from-runs=local:<r1>,...` preserves exact run IDs and pins light+heavy to the identical 5-run window).
   - Dry-run both `light` (`K=12`) and `heavy` (`K=3`) in scratch first; verify `0 at floor`, light spread `< 100s`, every oracle-lane leg (`scripts/ci-oracle-lane-legs.tsv`) `<= 1,500,000ms` (watching leg `2/5` `test-all-affected-c`), inspect every suite `> 600,000ms`, and verify `ALWAYS_ON_SUITES` (`<= 10,000ms` per suite, `<= 300,000ms` total).
2. **Commit-ready `--write` regeneration (CTO Rulings T2 & T4):**
   - Run `python3 scripts/regenerate-shard-manifest.py --timings-dir ... --allow-growth --write` (light) and `--group heavy --timings-dir ... --allow-growth --write` (heavy). Capture full `--allow-growth` stdout for PR evidence and the runbook entry.
3. **File tracking issue(s) for over-600s suites & update `scripts/suite-weight-exemptions.tsv` (CTO Ruling T1):**
   - File tracking issue(s) with `--milestone "Post-MVP / Later"` and verified labels (`type/chore`, `priority/p2-medium`, `domain/engineering`, `meta/machinery`) for the suites crossing `600,000ms` on the final work-time medians (`test-all-affected-{c,d}`, `test-all-group-affected`, `battery-tag-authorship-mutations`), citing exact root causes from Research Insights (block 34's 10 untrimmed real-corpus walks, `test-all.sh` scaling, plus `jump-flip-preflight` and `hook-suite-dep-unresolved` from `#13974`).
   - Add bounded temporary rows in `scripts/suite-weight-exemptions.tsv` with `cap_ms` at `~1.12x–1.15x` of the final committed weight (strictly satisfying `weight > 600000`, `cap_ms >= weight`, `cap_ms * 10 <= weight * 13`, and `#NNN` ref). Reconcile `tests/scripts/registry-gate-mutation-battery`'s `961014` cap if its work-time median is `< 739,242ms` or `> 961,014ms`.
4. **Reconcile downstream guards:**
   - Run `bash scripts/workflow-consumer-suites.sh --census-check`. If `total_ms > 450000`, move `plugins/soleur/test/ship-battery-owed.test.sh` (and any other heaviest non-pinned census row if needed — never `pr-fanout-ledger.test.sh`) from `census` to `exclude` (`cost: <ms> ms, CI runs it (...)`) in `scripts/workflow-consumer-census.tsv`; also refresh row 61 (`scripts/jump-flip-preflight.test.sh`) stale `unmeasured` prose.
   - Run `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`; update hardcoded `realized_saving_min=` literals (`:360`, `:373`) and comments (`:79,142,155,361,366` including un-deduped comment numbers) to match the newly committed `scripts/suite-durations{,-heavy}.tsv`.
   - Run `bash scripts/test-all-fast-tier-budget.test.sh` (expected PASS with 0 edits; if a fresh bimodal window flips an always-on suite > `10,000ms`, re-inspect per-run values before taking any demotion action).
5. **Update sharding runbook:**
   - Update `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md:105-106` (`--runs` over-fetch semantics) and `:293-305` (`watch-shard-balance-11564.sh` over-fetch + `GROUP_SHAPE` packability gate), and append the 2026-12-14 Measured history entry with exact work-time run IDs, queue-vs-execution table (Ref #14041), predicted/replayed spread reductions, G1 `--allow-growth` violation list, and downstream reconciliations.

#### Phase 3: Full Verification Battery

Run every consumer suite locally (plus the affected gate and CI's required `test` check on the pushed head):

- `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
- `bash plugins/soleur/test/scripts-shard-totality.test.sh`
- `bash plugins/soleur/test/regenerate-shard-manifest.test.sh`
- `bash plugins/soleur/test/scripts-shard-runtime-coverage.test.sh`
- `bash scripts/watch-shard-balance-11564.test.sh`
- `bash scripts/test-all-corpus-weight-budget.test.sh`
- `bash scripts/test-all-fast-tier-budget.test.sh`
- `bash scripts/test-all-weight-drift.test.sh`
- `bash scripts/workflow-consumer-suites.sh --census-check`
- `bash scripts/workflow-consumer-suites.test.sh`
- `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`
- `bash scripts/ci-oracle-lane.test.sh`
- `bash plugins/soleur/test/fixture-relative-assert.test.sh`
- `bash .claude/hooks/grep-q-pipe-guard.test.sh`
- `python3 scripts/regenerate-shard-manifest.py --durations scripts/suite-durations.tsv` (verify `0 moved`)
- `bash scripts/watch-shard-balance-11564.sh --dry-run` (verify `flagged findings: 0` against rebalanced tables)
- Format/lint check (`npx markdownlint-cli2` on edited `.md`, `ruff check scripts/regenerate-shard-manifest.py`).

### Research Insights (Precedent & Edge Cases)

- **Precedent diff (`deepen-plan` §4.4):** No novel locking, SQL, or atomic-write pattern is introduced; both `regenerate-shard-manifest.py` and `watch-shard-balance-11564.sh` reuse their existing write/temp-dir/trap conventions and `WATCH_GEN` fixture seam.
- **Post-review merge sync recipe:** If `origin/main` lands suite changes during review, keep THIS branch's reviewed 5-run TSVs and run `python3 scripts/regenerate-shard-manifest.py --incremental --write` (passing `--allow-growth` if `origin/main` modified/deleted a `src=measured` suite and shifted `violations_digest`). Never take `MERGE_HEAD`'s TSVs or blindly re-sample a slow-VM window.

## Technical Considerations

- **Architecture / ADR-240 alignment:** Preserves ADR-240's offline derived-data model (`suite-shard-legs{,-heavy}.tsv` + `suite-durations{,-heavy}.tsv`), sticky-LPT (`EPSILON_FRACTION=0.05`), arm separation (`separate_arm_groups`), `--incremental` row pinning, and zero-measured committed-write refusal. No new ADR or C4 change is required.
- **Performance implications:** Replay of 5 live `merge_group` runs projects `-581.7s` (`-9.7 min`) median slowest-leg reduction and `-827.3s` (`-13.8 min`) worst-leg reduction at `K=12` with zero added runners.
- **Security considerations:** `GROUP_SHAPE` lines parsed in `scripts/watch-shard-balance-11564.sh` are strictly validated (`rest` empty, `$g` alphanumeric/underscore/hyphen, `$ns`/`$nl` digits-only) before entering `awk`, matching the existing `DRIFT_ROW`/`PRICE_DRIFT_ROW` injection defense (`watch-shard-balance-11564.sh:143,151`). No secrets, credentials, or external endpoints change.
- **NFR impacts (`knowledge-base/engineering/architecture/nfr-register.md`):** Improves NFR-011 (Automated Functional Testability — tighter CI feedback loop) and NFR-016 (Continuous Automated Delivery — reduces `test` critical path on PR and merge-queue runs); zero regression to security, encryption, or data-quality NFRs.

## Alternative Approaches Considered

| Alternative | Why Rejected | Tracking |
|---|---|---|
| Widen `test-scripts` matrix from `K=12` to `K=14` or `K=16` now | Violates `#14042` Scope #3 runner-count invariance, adds +2/+4 runners per PR+MQ run, risks worsening PR queue bursts (`667..2,809s`), and preempts open `#14131` intra-shard parallelism (CTO Ruling T2). | Re-evaluate on tracker `#12755` after `K=12` rebalance + `#14131` soak. |
| Re-split `scripts/test-all-affected.test.sh` `--rows` arms inline | Violates `#14042` ("not per-suite work"), touches 8+ coupled files across oracle-lane and relevance tests, forces `src=estimate` rows that block an all-measured manifest in this PR, and still leaves `test-all-group-affected` / `battery-tag-authorship-mutations` over 600s (CTO Ruling T1). | Dedicated follow-up issue(s) filed in Phase 2 and cited in `scripts/suite-weight-exemptions.tsv`. |
| Replace sticky-LPT (`EPSILON_FRACTION=0.05`) with plain LPT or alter watch thresholds | Sticky-LPT already packs to `70.1s` spread (`1.026x` `BOUND_PERFECT`) while moving only 39/848 suites; plain LPT churns hundreds of rows for a saving dwarfed by `400-800s` GitHub VM variance. Existing watch thresholds already caught all live drift once sample starvation and atomic-heavy noise are fixed (CTO Ruling T3c). | None needed (ADR-240). |
| Blanket `group != "heavy"` skip in `watch-shard-balance-11564.sh` | Would silently blind `leg-predicted heavy` if a 4th suite is later added to 3-leg `heavy`. Gating on `GROUP_SHAPE` (`n_suites > n_legs`) suppresses unmovable 3-on-3 floors while auto-rearming on a 4th suite (CTO Ruling T3b). | None needed. |
| Leave `heavy` tables untouched | Leaves `scripts/battery-tag-authorship-mutations` (`701.9s`) understated by `~189s` (`+36.9%`) below the 600s cap and diverges light/heavy provenance dates (CTO Ruling T4). | None needed. |

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user product artifact is affected; a broken shard manifest causes internal Soleur CI `test-scripts` jobs to fail fast (exit 2 at parse) or degrade to positional round-robin sharding, delaying internal PR merges only.
- **If this leaks, the user's workflow is exposed via:** No user data, credentials, or production workflow is touched; the only data processed is public CI test-suite duration numbers (`suite-timings.tsv`) from `jikig-ai/soleur`.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** This change is strictly internal CI test-shard balancing and drift-watch tooling with zero production runtime, user-facing, auth, or credential surface (`meta/machinery`), so no single-user or aggregate brand-survival incident is reachable.

## Observability

```yaml
liveness_signal:
  what: "Weekly shard-balance-watch workflow (scripts/watch-shard-balance-11564.sh) plus weekly wallclock-p90-watch tracker (#12755)"
  cadence: "Weekly (Tue 09:41 UTC shard-balance-watch; Fri 09:07 UTC wallclock-p90-watch) + on-demand workflow_dispatch"
  alert_target: "Watch-owned GitHub tracker #11995 (ci-shard-balance-watch) and standing tracker #12755 (ci-wallclock-p90)"
  configured_in: ".github/workflows/shard-balance-watch.yml and .github/workflows/wallclock-p90-watch.yml"

error_reporting:
  destination: "GitHub Actions step annotations (::error:: / ::warning::) and exit codes (exit 1 tracker write failure, exit 3 cannot-establish, exit 2 generator refusal)"
  fail_loud: "Zero artifact-bearing runs across the scanned merge_group window exits 3 with '::error::zero suite-timings artifacts'; generator drift/malformed/zero-measured writes exit 2 to stderr before writing"

failure_modes:
  - mode: "Docs-only merge_group runs fill the head of the run list and starve the 5-run sample"
    detection: "watch-shard-balance-11564.sh scans up to SAMPLE*4 (20) candidate runs, reports exact scanned vs artifact-bearing count, and emits ::error:: + exit 3 if zero are artifact-bearing"
    alert_route: "GitHub Actions workflow failure on shard-balance-watch.yml"
  - mode: "New floor-priced suite or drifted measured suite skews a K=12 leg > 1.30x BOUND_PERFECT"
    detection: "watch-shard-balance-11564.sh flags floor-row (>=300s), price-drift (>=4x and >=120s over >=3 timed runs), leg-predicted (when n_suites > n_legs), and leg-observed (>1.30x bound)"
    alert_route: "Sentinel-deduped comment / issue creation on tracker #11995"
  - mode: "Stale or n-mismatched committed shard manifest or durations table"
    detection: "Required CI suites scripts-shard-manifest.test.sh, scripts-shard-totality.test.sh, and test-all-corpus-weight-budget.test.sh fail PR merge gate"
    alert_route: "GitHub PR required check (test) blocks merge"

logs:
  where: "GitHub Actions run logs for shard-balance-watch.yml, wallclock-p90-watch.yml, and ci.yml; committed provenance headers in scripts/suite-{durations,shard-legs}{,-heavy}.tsv"
  retention: "GitHub Actions logs 90 days; suite-timings-* artifacts 14 days; committed TSV provenance headers permanent in git"

discoverability_test:
  command: "grep -m1 '^# n=' scripts/suite-shard-legs.tsv"
  expected_output: "n=12"
```

## Guard Contract

### Guard 1 — Artifact-bearing run over-fetch without silent sample starvation (`scripts/regenerate-shard-manifest.py` + `scripts/watch-shard-balance-11564.sh`)

**Property.** Both `--runs N` in `scripts/regenerate-shard-manifest.py` and the weekly drift probe in `scripts/watch-shard-balance-11564.sh` collect up to `N` artifact-bearing runs by scanning past leading or interleaved artifact-less (docs-only) `merge_group` runs within a bounded `max(4*N, 20)` candidate pool, stop immediately once `N` bearing runs are gathered, and still fail closed (exit 2 committed zero-measured refusal / exit 3 cannot-establish) when zero candidate runs carry artifacts.

**Assembly.** Every multi-run CI timing fetch flows through exactly two chokepoints: `main()`'s `--runs` acquisition loop in `scripts/regenerate-shard-manifest.py` (fed by `green_main_runs()`) and Step `(1)-(2)`'s candidate-download loop in `scripts/watch-shard-balance-11564.sh`. Neither chokepoint hardcodes run IDs; both iterate the candidate stream newest-first and gate acceptance on actual parsed `suite-timings.tsv` payload matching `artifact_re` / `ARTIFACT_NAME_RE`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert `scan_n` / `SCAN_LIMIT` back to `target_n` / `SAMPLE` (`-L 5`) against `-L <lim>`-enforcing mocks so leading/interleaved docs-only runs reduce collected bearing runs below `N` when valid older runs exist in `1..4*N` | RED (`regenerate-shard-manifest.test.sh` over-fetch fixture + `watch-shard-balance-11564.test.sh` S25) |
| 2 | Remove the `len(bearing_ids) >= target_n` / `${#run_dirs[@]} -ge SAMPLE` early-break so extra candidate runs beyond `N` are downloaded and merged | RED (over-fetch fixture and S25 assert trailing candidate run is never fetched once `N` bearing runs are collected) |
| 3 | Return zero artifact-bearing runs across the whole candidate pool on a committed `--write` or watch run (guard dispatch / zero-sample arm) | RED (generator exits 2 zero-measured refusal; watch exits 3 cannot-establish, never all-clear) |
| 4 | Add a SECOND artifact-less run right after a compliant first bearing run (interleaved empty-after-bearing gap) | RED if skip logic stops after index 0; PASS when loop filters across the whole candidate sequence |
| 5 | **Harness row:** stub `fail()` to a no-op or weaken `MIN_CASES`/`MIN_ASSERTIONS` floor below executed count | RED (instrument self-test + conservation check abort exit 2) |
| 6 | **Must-PASS (non-canonical):** candidate stream has 1 empty leading run + 1 interleaved empty run + `N` bearing runs with distinct valid timing values | PASS (all `N` bearing runs collected, `runs_csv` excludes empty runs, median matches bearing runs only) |

### Guard 2 — Packability-gated `leg-predicted` drift check (`scripts/regenerate-shard-manifest.py --drift-report` + `scripts/watch-shard-balance-11564.sh`)

**Property.** `scripts/watch-shard-balance-11564.sh` suppresses `leg-predicted` ratio breaches strictly when `--drift-report`'s `GROUP_SHAPE <group> <n_suites> <n_legs>` proves the group has no packing lever (`n_suites <= n_legs`, derived from `len(incumbent)` and `len(legs_sorted)`), evaluates `leg-predicted` whenever `n_suites > n_legs` (or when `GROUP_SHAPE` is absent), and rejects malformed or non-numeric `GROUP_SHAPE` fields before arithmetic.

**Assembly.** Every `--drift-report` group evaluation flows through `drift_report_group()` in `scripts/regenerate-shard-manifest.py` (which emits `GROUP_SHAPE` and `LEG_PREDICTED` from the same `incumbent` dict and `legs_sorted` list) and into the single `while read` redirect arm (`:153`) + `+0`-coerced `awk` `LEG_PREDICTED` threshold block (`:164-171`) in `scripts/watch-shard-balance-11564.sh` Step `(4)`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `GROUP_SHAPE` gating in `watch-shard-balance-11564.sh`'s `awk` block so atomic `n_suites <= n_legs` groups (`2` suites on `2` legs with `max/mean > 1.30`) still emit `leg-predicted` | RED (`watch-shard-balance-11564.test.sh` S26 atomic-floor suppression scenario) |
| 2 | Replace `sh_s[g] <= sh_l[g]` with blanket `g == "heavy"` skip or `1` (always suppress `leg-predicted` — guard dispatch vacuity) | RED (`watch-shard-balance-11564.test.sh` S27 packable `n_suites > n_legs` scenario must fire `leg-predicted`) |
| 3 | Add a SECOND group after a compliant suppressed first group via `WATCH_GEN` (`GROUP_SHAPE heavy 3 3` skewed suppressed + `GROUP_SHAPE light 4 2` skewed must fire) | RED if gating exits early on first suppressed group; PASS when per-group `has_sh[g]` map evaluates every group independently (S28a) |
| 4 | Inject non-numeric `GROUP_SHAPE light a[$(touch${IFS}$MOCKD/pwned)] 2` into report stream via `WATCH_GEN` | RED if unvalidated text executes or enters arithmetic; PASS (dropped by `rest`/`$g`/`^[0-9]+$` gate, marker absent, falls back to packable — S28b) |
| 5 | **Harness row:** stub `finish()` or `fail()` in `watch-shard-balance-11564.test.sh` | RED (header self-test aborts exit 2) |
| 6 | **Must-PASS (non-canonical):** packable group (`n_suites=4, n_legs=2`) with uneven but compliant predicted loads (`ratio = 1.25 <= 1.30`) | PASS (0 findings, `leg-predicted` stays silent — S28c) |

### Guard 3 — Committed corpus-weight & exemption-ledger parity (`scripts/suite-weight-exemptions.tsv` + `scripts/test-all-corpus-weight-budget.test.sh`)

**Property.** Every suite whose refreshed committed weight in `scripts/suite-durations{,-heavy}.tsv` exceeds `CORPUS_SUITE_CAP_MS=600000` has an exemption row in `scripts/suite-weight-exemptions.tsv` with `weight <= cap_ms <= 1.30 * weight` and a live `#NNN` tracking issue ref, and zero exempted rows fit under `600,000ms` or name absent labels.

**Assembly.** Enforced structurally by `check_corpus()` in `scripts/test-all-corpus-weight-budget.test.sh` over the full union of `scripts/suite-durations.tsv`, `scripts/suite-durations-heavy.tsv`, `apps/web-platform/infra/suite-durations.tsv`, and `scripts/suite-weight-exemptions.tsv`, anchored against live `test-all.sh --enumerate` streams and the pinned `CORPUS_SUITE_CAP_MS=600000` literal.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Omit an exemption row for a suite repriced `> 600,000ms` (e.g., `scripts/test-all-affected-c`) | RED (`test-all-corpus-weight-budget.test.sh` canonical check + M1) |
| 2 | Set exemption `cap_ms` above `1.30 * weight` (or below `weight`) on a refreshed row | RED (`test-all-corpus-weight-budget.test.sh` M3 / M7c slack check) |
| 3 | Add a SECOND over-cap suite without an exemption (or omit `#NNN` ref on a second row) | RED (`test-all-corpus-weight-budget.test.sh` M6 totality / M7d ref check) |
| 4 | **Harness row:** alter `CORPUS_SUITE_CAP_MS` away from `600000` or stub `pass()`/`fail()` | RED (drift pin `:313` + instrument self-test `:152-159`) |
| 5 | **Must-PASS (non-canonical):** exemption row set at `1.15 * weight` with valid `#NNN` tracking ref on a `> 600,000ms` suite | PASS (`M2` + canonical run) |

## Open Code-Review Overlap

None (queried `gh issue list --label code-review --state open --limit 200` on 2026-12-14 against all 12 planned files; 0 matches).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14042] 1. Pull measured per-suite durations from recent CI artifacts; build the duration table per shard." | Phase 2 Steps 1-2 (`scripts/suite-durations{,-heavy}.tsv`, `scripts/suite-shard-legs{,-heavy}.tsv`) | mapped |
| 2 | "[issue #14042] 2. Design assignment-by-duration (greedy bin-packing or similar) into `scripts/regenerate-shard-manifest.py` or its input TSVs, respecting existing constraints (atomic suites that cannot split below their internal parallelism, heavy-vs-normal leg separation, totality-mutations)." | Cut List (sticky-LPT + `separate_arm_groups` already live per ADR-240) + Phase 1 (`regenerate-shard-manifest.py` `--runs` over-fetch + `GROUP_SHAPE`) + Phase 2 (dual-group rebalance) | mapped |
| 3 | "[issue #14042] 3. Keep the shard-count constant initially (runner-count invariance) — measure whether rebalancing alone moves p90 before adding shards, since more shards = more fixed per-shard setup cost." | CTO Ruling T2 (keep `K=12` light / `K=3` heavy) + Phase 2 | mapped |
| 4 | "[issue #14042] 4. Drift-resistance: the assignment must regenerate deterministically from committed timing data, and `watch-shard-balance-11564.sh` thresholds may need recalibration." | Phase 1 (`watch-shard-balance-11564.sh` over-fetch + `GROUP_SHAPE` packability gate; thresholds audited and retained per CTO Ruling T3) + Phase 3 | mapped |
| 5 | "[brief] measure `job.started_at - run.created_at` vs `job.completed_at - job.started_at` on recent `test-scripts` CI shards so the rebalance design verifies execution vs queue attribution (per #14042's Dependency note)." | Research Insights (Queue vs. Execution Attribution table) + Phase 2 Step 5 (`ci-test-scripts-sharding.md`) | mapped |
| 6 | "[issue #14042] `test` pull_request p90 measurably reduced on the tracker (target: below the 2220s bound × 1.3 margin at minimum; stretch toward the 1200s goal)" | Phase 2 (5-run replay cuts median max `2,474.6s -> 1,892.9s`, worst `3,285.6s -> 2,458.3s` < `2,886s`) + Acceptance Criteria (post-merge tracker `#12755` verification) | mapped |
| 7 | "[issue #14042] Shard p90 spread (max/min) materially tightened vs the pre-change baseline" | Phase 2 (`LEG_OBSERVED` spread `1,152.8s -> 70.1s` predicted; replayed median spread `1,473.9s -> 862.9s`) | mapped |
| 8 | "[issue #14042] No regression in shard determinism guards, census, or the totality invariants" | Phase 2 Step 4 + Phase 3 full verification battery | mapped |
| 9 | "[issue #14042] Refresh cadence or drift alarm defined so the balance doesn't silently rot as suites are added" | Phase 1 (`watch-shard-balance-11564.sh` over-fetch + `GROUP_SHAPE` so weekly `shard-balance-watch.yml` closes `#11995` on all-clear and never starves on docs-only runs) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/suite-durations.tsv` + `scripts/suite-shard-legs.tsv` | asks 1, 2, 3, 7 ("Pull measured per-suite durations from recent CI artifacts; build the duration table per shard", "Keep the shard-count constant initially") | asked |
| `scripts/suite-durations-heavy.tsv` + `scripts/suite-shard-legs-heavy.tsv` | asks 1, 2 ("heavy-vs-normal leg separation"); CTO Ruling T4 | asked |
| `scripts/regenerate-shard-manifest.py` + `plugins/soleur/test/regenerate-shard-manifest.test.sh` | asks 2, 4, 9 ("into `scripts/regenerate-shard-manifest.py`", "Drift-resistance", "Refresh cadence or drift alarm") | asked |
| `scripts/watch-shard-balance-11564.sh` + `scripts/watch-shard-balance-11564.test.sh` | asks 4, 9 ("`watch-shard-balance-11564.sh` thresholds may need recalibration", "Refresh cadence or drift alarm defined") | asked |
| `scripts/suite-weight-exemptions.tsv` + new over-600s tracking issue(s) | — | inferred — justification: required by `scripts/test-all-corpus-weight-budget.test.sh` (`CORPUS_SUITE_CAP_MS=600000`) when fresh 5-run medians move `test-all-affected-{c,d}`, `test-all-group-affected`, and `battery-tag-authorship-mutations` above 600s (CTO Ruling T1). |
| `scripts/workflow-consumer-census.tsv` | asks 8 ("No regression in shard determinism guards, census, or the totality invariants") | asked |
| `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh` | — | inferred — justification: test hardcodes exact 1-decimal `realized_saving_min=` sums derived from `scripts/suite-durations{,-heavy}.tsv` (`:360,:373`) and fails CI unless reconciled after any full duration reprice (same coupling as PR `#13877`). |
| `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` | asks 5, 9 ("verifies execution vs queue attribution", "Refresh cadence or drift alarm defined") | asked |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `plugins/soleur`, `knowledge-base`
- Planned files: 12 | Estimated changed lines: ~360 handwritten + ~910 generated TSV rows
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines (handwritten code/test/doc diff is ~360 lines; the ~850-line diff in `scripts/suite-durations.tsv` is machine-generated ADR-235 derived data from a single `--write` invocation that cannot be split across PRs because manifest/durations key-parity and downstream guard reconciliations must land atomically).
- Recommendation: single PR — splitting the generated TSV refresh from its guard reconciliations (`suite-weight-exemptions.tsv`, `pr-battery-gate-saving-9323.test.sh`, `workflow-consumer-census.tsv`) breaks CI on the intermediate PR, and the generator/watch hardening (~75 code lines + ~210 test lines) is tightly scoped to the same drift mechanism.

## Acceptance Criteria

### Functional Requirements

- [ ] **AC-1 (Queue vs. execution attribution documented):** `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` records the measured `job.started_at - run.created_at` (queue) vs `job.completed_at - job.started_at` (execution) decomposition across recent `merge_group` and `pull_request` `test-scripts` runs (Ref #14041), and updates `:105-106` and `:293-305` for over-fetch and `GROUP_SHAPE`.
- [ ] **AC-2 (K=12 & K=3 rebalanced from fresh 5-run `merge_group` sample):** `scripts/suite-durations.tsv` (`0 at floor`, `K=12`), `scripts/suite-shard-legs.tsv` (`# n=12`), `scripts/suite-durations-heavy.tsv` (`3/3 measured`), and `scripts/suite-shard-legs-heavy.tsv` (`# n=3`) are regenerated via `scripts/regenerate-shard-manifest.py` from 5 fresh artifact-bearing green `merge_group` `ci.yml` runs with `--allow-growth`, keeping `K=12`/`K=3` unchanged, tightening predicted light spread to `< 120s` (`<= 1.10x` `BOUND_PERFECT`), and tightening replayed 5-run actual median max and spread vs the incumbent baseline.
- [ ] **AC-3 (Artifact-bearing over-fetch in generator & watch):** `scripts/regenerate-shard-manifest.py --runs N` (rejecting `--runs < 1`, keeping `--run` `allow_empty=False`) and `scripts/watch-shard-balance-11564.sh` scan up to `max(4*N, 20)` / `SAMPLE * 4` green `merge_group` runs, skip leading/interleaved artifact-less runs, stop as soon as `N` artifact-bearing runs are collected, stamp only bearing run IDs in `runs_csv`, report exact `scanned` vs bearing counts (AP-021), and still fail closed (exit 2 committed zero-measured refusal / exit 3 cannot-establish) when zero runs carry artifacts.
- [ ] **AC-4 (Packability-gated `leg-predicted` via `GROUP_SHAPE`):** `scripts/regenerate-shard-manifest.py --drift-report` emits `GROUP_SHAPE <group> <n_suites> <n_legs>` using `len(incumbent)` and `len(legs_sorted)` while preserving `LEG_PREDICTED` emission; `scripts/watch-shard-balance-11564.sh` validates and folds `GROUP_SHAPE` into the single `>> "$WORK/legs.txt"` redirect arm (`fixture-relative-assert` count stays `5`), coerces counts with `+0` in `awk`, suppresses `leg-predicted` when `n_suites <= n_legs` (3-on-3 atomic heavy), and fires `leg-predicted` when `n_suites > n_legs` with `max/mean > 1.30`.
- [ ] **AC-5 (Corpus-weight exemptions & tracking issues reconciled):** Every suite exceeding `600,000ms` in the newly committed `scripts/suite-durations{,-heavy}.tsv` has a bounded exemption row (`weight <= cap_ms <= 1.30 * weight`) in `scripts/suite-weight-exemptions.tsv` citing a newly filed tracking issue `#NNN`, and `bash scripts/test-all-corpus-weight-budget.test.sh` passes.
- [ ] **AC-6 (Downstream duration consumers reconciled):** `bash scripts/workflow-consumer-suites.sh --census-check`, `bash scripts/workflow-consumer-suites.test.sh`, `bash scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`, `bash scripts/test-all-fast-tier-budget.test.sh`, and `bash scripts/ci-oracle-lane.test.sh` all pass on the committed tables.
- [ ] **AC-7 (No regression in shard determinism, totality, exact-equality baselines, or watch invariants):** `scripts-shard-manifest.test.sh`, `scripts-shard-totality.test.sh`, `regenerate-shard-manifest.test.sh`, `scripts-shard-runtime-coverage.test.sh`, `watch-shard-balance-11564.test.sh`, `test-all-weight-drift.test.sh`, `fixture-relative-assert.test.sh`, and `grep-q-pipe-guard.test.sh` all pass, and `bash scripts/watch-shard-balance-11564.sh --dry-run` reports `flagged findings: 0` against the rebalanced tables.

### Non-Functional Requirements

- [ ] **NFR-1 (Determinism):** Re-running `python3 scripts/regenerate-shard-manifest.py --durations scripts/suite-durations.tsv` (dry-run) reports `0 moved` (sticky-LPT fixpoint) and produces byte-identical row ordering.
- [ ] **NFR-2 (Post-merge wall-clock verification note):** Expected post-merge outcome on standing tracker `#12755` (`wallclock-p90-watch`, weekly Fri 09:07 UTC) is `test` `pull_request` p90 moving below `2,886s` (`2,220s × 1.3`) and `#11995` auto-closing on the next Tue 09:41 UTC `shard-balance-watch` run (no new soak follow-through script needed because standing watches `#12755` and `#11995` already monitor both signals weekly).

### Quality Gates

- [ ] New unit tests added before implementation in `plugins/soleur/test/regenerate-shard-manifest.test.sh` and `scripts/watch-shard-balance-11564.test.sh` covering all Guard 1 and Guard 2 mutation rows; `MIN_CASES` / `MIN_ASSERTIONS` floors bumped.
- [ ] Lint/format clean (`ruff check scripts/regenerate-shard-manifest.py`, `npx markdownlint-cli2` on edited markdown files).
- [ ] CI required `test` check green on the pushed PR head.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** `soleur:engineering:cto` ruled on all four technical forks (T1–T4) on 2026-12-14 after verifying source lines and live GitHub issue states: (T1) bounded temporary exemptions in `scripts/suite-weight-exemptions.tsv` with fresh `#NNN` tracking issue(s) instead of inline `--rows` re-splitting; (T2) keep `K=12` constant per `#14042` Scope #3 and open `#14131`; (T3) implement artifact-bearing over-fetch (`max(4*N, 20)`) in both generator and watch, add `GROUP_SHAPE <group> <n_suites> <n_legs>` for packability-gated `leg-predicted`, and leave sticky-LPT + thresholds unchanged; (T4) reprice `heavy` tables from the same 5 runs to keep provenance aligned and surface `battery-tag-authorship-mutations` (`701.9s`) honestly.

*(Product/UX Gate: NONE — zero UI-surface files in `Files to Edit` or `Files to Create`; Marketing, Operations, Legal, Sales, Finance, Support: not relevant — internal CI test-sharding machinery with constant runner count.)*

## Test Scenarios

- **Scenario 1 (`unit` — `regenerate-shard-manifest.test.sh`):** Given a `-L <lim>`-enforcing stub `gh` returning 5 candidate `merge_group` runs `[4241=empty, 4242=bearing, 4243=empty, 4244=bearing, 4245=bearing]`, when `regenerate-shard-manifest.py --runs 2 --manifest <tmp> --write` runs, then `4241` and `4243` are skipped with WARNs, `4242` and `4244` are aggregated by median, `4245` is NOT fetched, and `# generated-from-runs=` records `4242,4244`.
- **Scenario 2 (`unit` — `regenerate-shard-manifest.test.sh`):** Given a stub `gh` returning 2 candidate runs that both carry zero matching artifacts, when `--runs 2 --manifest <tmp> --write` runs, then it degrades cleanly to an all-floor manifest with zero `IndexError`; when `--runs 2 --write` targets a committed manifest without `--allow-all-floor`, it exits 2 (zero-measured refusal); when `--runs 0` is passed, it exits 2 (`--runs must be >= 1`).
- **Scenario 3 (`unit` — `regenerate-shard-manifest.test.sh`):** Given `--drift-report` over a 2-suite/2-leg fixture and a 3-suite/2-leg fixture, when the report is emitted, then `GROUP_SHAPE <group> 2 2` and `GROUP_SHAPE <group> 3 2` appear alongside unchanged `LEG_PREDICTED` rows.
- **Scenario 4 (`unit` — `watch-shard-balance-11564.test.sh` S25):** Given `-L <lim>`-enforcing mock `gh` with 8 candidate runs (run 1 unseeded download fail, run 2 bearing, run 3 non-matching artifact dir `suite-timings-scripts-x`, runs 4..8 bearing), when `watch-shard-balance-11564.sh` runs, then `-L 20` is passed, `artifact-bearing runs: 5` and `Sample: last 7 scanned` are reported, runs 1 and 3 warn and skip, and run 8 is never downloaded.
- **Scenario 5 (`unit` — `watch-shard-balance-11564.test.sh` S26/S27/S28):** Given an atomic 2-on-2 manifest (`GROUP_SHAPE ... 2 2`) with `max/mean = 1.82 > 1.30` and balanced observed timings (`5000ms` vs `5000ms`), `leg-predicted` does NOT flag (all-clear); given a packable 3-on-2 manifest (`GROUP_SHAPE ... 3 2`) with `max/mean = 1.82 > 1.30`, `leg-predicted` DOES flag; via `WATCH_GEN`, given a two-group stream (`GROUP_SHAPE heavy 3 3` skewed + `GROUP_SHAPE light 4 2` skewed), `heavy` suppresses while `light` fires; given hostile `GROUP_SHAPE light a[$(touch${IFS}$MOCKD/pwned)] 2`, the marker is not created and `leg-predicted light` still fires; given a packable 4-on-2 manifest with `max/mean = 1.25 <= 1.30` (non-canonical must-PASS), `leg-predicted` stays silent.
- **Scenario 6 (`integration` — committed table parity & consumer suite):** Given freshly regenerated `scripts/suite-{durations,shard-legs}{,-heavy}.tsv` and reconciled `scripts/suite-weight-exemptions.tsv`, `scripts/workflow-consumer-census.tsv`, and `scripts/followthroughs/pr-battery-gate-saving-9323.test.sh`, when all Phase 3 verification suites run locally, then every suite exits 0, `regenerate-shard-manifest.py --durations scripts/suite-durations.tsv` prints `0 moved`, and `bash scripts/watch-shard-balance-11564.sh --dry-run` reports `flagged findings: 0`.

## Dependencies & Risks

- **Bimodal slow-VM variance between plan and work:** A 1-2 run shift in the 5-run `merge_group` window at work time can move `registry-gate-mutation-battery` across `739,242ms` (`1.30x` slack boundary of `961014`), push `test-all-affected-c` near `ci-oracle-lane.test.sh`'s `1,500,000ms` leg cap, shift `workflow-consumer-census` totals, or push a borderline suite across `10s`/`600s`. **Mitigation:** Always dry-run in scratch first, re-verify all threshold guards on the exact `--write` medians, and never copy plan-time figures blindly into tests or the runbook.
- **Concurrent `origin/main` landings during PR lifecycle:** Sibling PRs adding/removing suites conflict on `scripts/suite-{durations,shard-legs}.tsv`. **Mitigation:** Per `2026-12-10-shard-rebalance-bimodal-window-and-incremental-merge-sync.md` and `2026-12-04`, keep this branch's reviewed 5-run tables on merge sync and run `--incremental --write` (adding `--allow-growth` if `origin/main` modified/deleted a `src=measured` suite and shifted `violations_digest`) so `# growth-acked=` and all reviewed medians survive intact.
- **Remaining atomic floor:** Even with perfect `K=12` balance (`1,502s` ideal mean), `scripts/test-all-affected-c` (`1,049s` median, `1,790s` slow-VM max) and `K=12` serial total (`18,025s`) cannot reach `#11556`'s `1,200s` stretch goal alone — that requires `#14131` (intra-shard `--jobs`) and the per-suite reduction issues filed in Phase 2.

## References & Research

- Issue: Ref #14042 (draft PR #14157), epic Ref #11556 (Lever A), Ref #11995, Ref #12755, Ref #14041, Ref #14131, Ref #13881, Ref #13882.
- Prior art: PR #13877 (`#13849`), PR #12964, PR #11728 (`#11564`), PR #13970, `ADR-240` (`knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md`).
- Runbook: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`.
- CTO rulings: `knowledge-base/project/specs/feat-one-shot-14042-rebalance-test-scripts-shards/decision-challenges.md`.
