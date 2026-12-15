---
title: "ci: run test-all suites in parallel inside each test-scripts CI shard (epic #11556 Lever A)"
type: chore
date: 2026-12-15
slug: ci-parallel-test-scripts-shards
branch: feat-one-shot-14131-parallel-test-scripts-shards
issue: 14131
closes: 14131
priority: p3-low
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# ci: run test-all suites in parallel inside each test-scripts CI shard (epic #11556 Lever A)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-15
**Sections enhanced:** 8 (`Research Insights`, `Technical Approach`, `Implementation Phases`, `Observability`, `Guard Contract`, `Acceptance Criteria`, `Test Scenarios`, `Dependencies & Risks`)
**Research & review agents used:** Repo Research Analyst, Learnings & ADR Researcher, CTO Technical Ruling Agent (`soleur:engineering:cto` Rule interface, T1–T5), SpecFlow Analyzer (`soleur:product:spec-flow-analyzer`), Architecture Strategist Reviewer (`soleur:engineering:review:architecture-strategist`), Simplicity & DevEx Plan Reviewer (`soleur:engineering:review:code-simplicity-reviewer` + `soleur:engineering:cto` DevEx advisory), Performance & Measurement Oracle (`soleur:engineering:review:performance-oracle`), Implementation-Realism & Precedent Auditor (`deepen-plan` §§4.4, 4.45, 4 semantic audit).

### Key Improvements

1. **Eliminated untagged live-repo `.git/index.lock` flake class (`GIT_OPTIONAL_LOCKS=0`)**: Audited all 841 `scripts` suites and found live-repo `git status`/`git diff` callers with empty token sets (`provision-hetzner-characterization.test.sh` Leg 1, `lint-legal-scope-block-placement.sh` Leg 12, `lint-ratchet.py`); exporting `GIT_OPTIONAL_LOCKS=0` when parallel mode engages in `scripts/test-all.sh` prevents `.git/index.lock` races without touching fixture writes.
2. **Hardened Phase 2 A/B protocol & added pre-flight `W=4` smoke**: Added a 1-run `W=4` pre-flight flake smoke (~25 min) ahead of the 15-run (~7.75h sequential) A/B matrix; switched dispatch wait to full workflow completion (`status == completed`, 36 active / 34–35 peak concurrent jobs) to avoid `CI-<sha>` overlap; pinned Gate 1 primary metric to pure execution `duration_s = completed_at - started_at` with `watch-wallclock-p90-11774.sh:502-504`'s nearest-rank formula (`N=5 => p50=v[2], p90=v[4]=max`); scoped `--drift-report` to `--group light` with explicit `obs_max / bound_light <= 1.30` calculation; added failure-classification, retry cap, raw-TSV completeness check, append-only `<scratch>/runs.tsv` ledger, and abort branch-cleanup verification.
3. **Closed Preflight Check 10 & workflow-path defects**: Replaced the `|`-bearing `discoverability_test.command` (which Step 10.5 rejects) with `grep -nF 'export -n TEST_TIMING_LOG' scripts/test-all.sh`, corrected the shard-balance-watch workflow path citation to `.github/workflows/shard-balance-watch.yml` and `.github/workflows/wallclock-p90-watch.yml`, and added mandatory `bash scripts/workflow-consumer-suites.sh --census-check` (20.2s headroom: `121808 / 142000 ms`) after any `test-suite-lanes.sh` edit.
4. **Verified zero semantic conflicts across all 21 test files & exact `_pj_fill` simulation**: Full discrete-event simulation confirmed `W=2` (`1249.7s` max `-21.0%`, `904.8s` avg `-40.2%`) vs `W=4` (`1204.0s` max `-23.9%`, `765.1s` avg `-49.4%`) on full 856-suite runs, and confirmed `export -n TEST_TIMING_LOG` placement at `:1485` preserves `test-all-weight-drift.test.sh` M6 (`:5042`).

### New Considerations Discovered

- `plugins/soleur/test/apply-delivery-gap-follower.test.sh` (Leg 12, `39.4s`) spawns `xargs -P 8` while carrying only `cpu:pool` (not `*`), risking CPU starvation against Leg 12's `operator-script.test.sh` (`timeout 1s`) under `W=4`; watch it during pre-flight smoke and promote to `*` (C6 precedent) if it flakes.
- `scripts/test-all.sh:2252` (`want == 1`) sits below `:2249` (`bash < 5.1`); moving `want == 1` above `bash < 5.1` keeps explicit `SOLEUR_TEST_JOBS=1` silent across all bash versions.
- `scripts/test-all.sh:4719` exits early for `--print-selection` before `_pj_resolve_run_mode` (`:5665`), a pre-existing gap (documented as out-of-scope for `#14131`).

## Overview

Enable and empirically A/B-measure intra-shard parallel suite execution (`scripts/test-all.sh`'s `#8231` token-aware parallel scheduler) inside the 12 `test-scripts` CI matrix shards (epic `#11556` Lever A), preserving per-suite timing artifacts, exit-code contracts, and shared-resource isolation while tagging any suite that fails only under concurrent execution into `scripts/lib/test-suite-lanes.sh`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform — note: this plan edits bash/CI/docs surfaces only, no files under `apps/web-platform`)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues & PRs verified live via `gh`**:
  - `#14131` (`OPEN`): target issue; collision pre-check found only our own draft PR `#14206` (`SOLEUR_COLLISION exit=10 prs=14206 foreign=none`).
  - `#11556` (`OPEN`): parent epic ("cut PR required-check time from ~1h to 20 min or less").
  - `#14042` (`CLOSED`, merged via PR `#14157` on `2026-12-14T15:25:15Z`): K=12 shard rebalance and drift-watch hardening already landed on `origin/main`.
  - `#14184` (`MERGED` on `2026-12-14T23:31:25Z`): `test-no-tofu-ssh` ripgrep prefilter and targeted mutation restore already landed on `origin/main`.
  - `#14041` (`OPEN`): DAG-position / queue-vs-execution breakdown (coordinate with its attribution findings already recorded in `ci-test-scripts-sharding.md`).
  - `#8231` (`CLOSED`): built `scripts/test-all.sh`'s `--jobs` / `SOLEUR_TEST_JOBS` parallel scheduler and `scripts/lib/test-suite-lanes.sh`.
- **Premise nuance discovered**: `#14131` notes `test-all.sh` resolves unset width to serial (`scripts/test-all.sh:2237`). In addition, **two** guards inside `scripts/test-all.sh` currently force serial fallback whenever `CI` is set even when `--jobs` / `SOLEUR_TEST_JOBS` is explicitly passed:
  1. Explicit `CI` serial fallback at `scripts/test-all.sh:2248` (`if [[ -n "${CI:-}" ]]; then _pj_say_serial "ci (shards already isolate the battery)"; return 0; fi`).
  2. Indirect `_pj_lock_held != 1` serial fallback at `scripts/test-all.sh:2256-2258` because `tc_acquire` (`scripts/lib/test-contention.sh:1319-1322`) skips acquiring `_SESSION_LOCK_ACQUIRED[test-all]` under `CI` (`LOCK_SKIPPED_CI`, ADR-133 Decision 3).
- **ADR corpus check**: Zero ADRs reject intra-shard `--jobs` in CI (`ADR-238:90-91` explicitly deferred it). **Adjacent rejection applied:** `ADR-133:651-664` rejected dynamic memory-derived `JOBS` caps and `ADR-242:1318` rejected core-derived width in `#14136`, favoring deterministic fixed width so flakes stay reproducible and evidence is not self-masking.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**
1. `P1`: `scripts/test-all.sh` engages its `#8231` token-aware parallel scheduler under `CI` when an explicit width (`--jobs` or `SOLEUR_TEST_JOBS`) is set and `SOLEUR_DISABLE_SESSION_STATE != 1`, while keeping unset width silent serial and non-CI `lock-not-held` as serial fallback.
2. `P2`: A controlled multi-run A/B experiment on real GitHub `ubuntu-24.04` runners over the identical 12-shard `test-scripts` matrix measures per-shard p50, p90, and baseline noise floor across serial vs candidate parallel widths.
3. `P3`: `.github/workflows/ci.yml` sets the explicit parallel width on `test-scripts` only if the measured A/B win exceeds the noise floor and safety gates, preserving `run: bash scripts/test-all.sh scripts` verbatim via `env: SOLEUR_TEST_JOBS` so `terraform-target-parity.test.ts` G2f stays green.
4. `P4`: Every `test-scripts` shard records every executed suite accurately in `suite-timings-scripts-0..11` (`TEST_TIMING_LOG`), with zero concurrent-write corruption and zero nested-runner contamination (`export -n TEST_TIMING_LOG`).
5. `P5`: Zero new flaky suites: any suite that fails only under parallel execution in CI is tagged in `scripts/lib/test-suite-lanes.sh` (`*` or shared token) so it runs serialized, and read-only live-repo `git status`/`git diff` calls do not contend on `.git/index.lock` (`GIT_OPTIONAL_LOCKS=0`).

**Cut List:**
- Custom `flock`/atomic-append wrapper for `TEST_TIMING_LOG` -> `P4` -> Already covered by `scripts/test-all.sh:2521-2540, 2637` (`_pj_drain` renders verdicts and appends `TEST_TIMING_LOG` serially in registration order from the parent shell; only 1-line `export -n TEST_TIMING_LOG` is needed to block child inheritance).
- Per-worker `TMPDIR` subdir isolation wrapper in `_pj_launch` -> `P5` -> Already covered by `scripts/lib/scratch-root.sh` + per-suite `mktemp -d` (static audit of all 841 non-declined `scripts` suites found 0 cross-suite shared `/tmp` or `/var/tmp` paths; `tmp_delta` already degrades honestly to `unattributed` on overlap).
- New `workflow_dispatch.inputs` schema on `ci.yml` for A/B width selection -> `P2` -> Cut: `ci.yml:37` already declares `workflow_dispatch:` on `origin/main` without `inputs:`, and `ci.yml:88-90` keys concurrency on `github.sha`; per-arm disposable experiment branches avoid default-branch input schema constraints and same-SHA concurrency-group drops (CTO ruling T4).
- Committed one-off A/B helper script under `scripts/` -> `P2` -> Cut: an inline reproducible command recipe in Phase 2 avoids leaving dead maintenance surface in `scripts/` post-merge.
- Parser changes to `scripts/regenerate-shard-manifest.py` or `scripts/watch-shard-balance-11564.sh` -> `P4` -> Already covered: both `merge_tsv()` (`:370-391`) and `watch-shard-balance-11564.sh:103` parse `label<TAB>ms<TAB>tmp_delta=unattributed` cleanly.
- Intra-shard parallelism on `test-scripts-heavy` -> `P2`/`P3` -> Cut: `test-scripts-heavy` runs 1 suite per leg (`1/3`, `2/3`, `3/3`), so intra-shard suite parallelism has zero effect.
- Comment-stripping `_lane_derive`'s `test-all\.sh` grep (`scripts/lib/test-suite-lanes.sh:250`) -> deferred to a follow-up issue under epic `#11556` to preserve a single-variable A/B and avoid widening blast radius into local `--affected` runs (CTO ruling T2).

### Value-Proposition Measurement (Phase 0.6c)

**Live post-#14157 + post-#14184 serial baseline on `origin/main`** (5 newest green `merge_group` `ci.yml` runs: `49451728989`, `49439447978`, `49433443947`, `49427174878`, `49420187524`, measured via `gh api /repos/jikig-ai/soleur/actions/runs/<id>/jobs?per_page=100 --paginate`):
- **Slowest `test-scripts` shard `duration_s` (`completed_at - started_at`) per run:** `2166s` (36.1m), `2192s` (36.5m), `2324s` (38.7m), `2344s` (39.1m), `2355s` (39.2m) — `p50=2324s`, `p90=2355s`, spread `189s` (~8.1% of p50). (Including queue wait, `latency_s` = `2197s..2538s`, spread `341s`.)
- **Fastest `test-scripts` shard per run:** `1081s–1310s` (18.0–21.8m); per-shard 5-run spreads `308s–794s` due to bimodal GHA runner variance (`p=0.33` slow-VM rate, `~1.41x–1.86x` multiplier).
- **Per-shard `duration_s` p50 / p90 across the 5 runs (nearest-rank `v[max(0, ceil(q*n)-1)]`):**
  - `1/12`: p50 `2082s`, p90 `2344s` | `2/12`: p50 `1544s`, p90 `2192s` | `3/12`: p50 `1158s`, p90 `1654s`
  - `4/12`: p50 `1754s`, p90 `1803s` | `5/12`: p50 `1321s`, p90 `1823s` | `6/12`: p50 `1541s`, p90 `1998s`
  - `7/12`: p50 `1182s`, p90 `1619s` | `8/12`: p50 `1660s`, p90 `2231s` | `9/12`: p50 `1638s`, p90 `1996s`
  - `10/12`: p50 `1303s`, p90 `1641s` | `11/12`: p50 `1502s`, p90 `2162s` | `12/12`: p50 `2166s`, p90 `2355s`
- **`test-scripts-heavy` max:** `766s–1167s` (12.8–19.4m, p50 `777s`), queue wait p50 `46s–61s`. `test-scripts` binds the `test` required check on **5/5** runs.
- **Exact discrete-event `_pj_fill` simulation (registration order + conservative backfill + parked `*` at drain)** over all 856 `merge_group`/`workflow_dispatch` suites (`total=18143.6s`) and 841 `pull_request` suites (15 `--pr-gated` declined), after the `python3 -I` fix:
  - **Full (`merge_group` / `workflow_dispatch`, 856 suites):**
    - `W=1`: max `1581.9s` (Leg 9), avg `1512.0s`
    - `W=2`: sim max **`1249.7s`** (Leg 8, **`-21.0%`**; `+54.4s` registration-order drag vs `1195.3s` LB), avg **`904.8s`** (`-40.2%`)
    - `W=3`: sim max **`1220.4s`** (Leg 8, **`-22.9%`**), avg **`802.9s`** (`-46.9%`)
    - `W=4`: sim max **`1204.0s`** (Leg 8, **`-23.9%`**; `+8.7s` drag vs `1195.3s` LB), avg **`765.1s`** (`-49.4%`)
  - **`pull_request` (841 suites, 15 `--pr-gated` declined):**
    - `W=1`: max `1511.2s` (Leg 12), avg `1139.2s`
    - `W=2`: sim max **`1065.0s`** (Leg 6, **`-29.5%`**), avg **`628.3s`** (`-44.8%`)
    - `W=4`: sim max **`1035.6s`** (Leg 6, **`-31.5%`**), avg **`474.5s`** (`-58.3%`)
  - **Key trade-off:** On the slowest leg, `W=4` beats `W=2` by only `45.7s` (`3.7%`) full / `29.4s` (`2.8%`) PR before CPU contention — well inside the `~189s` serial noise floor. Under CTO T1's tie-breaker, `W=2` is strongly favored if `W=4` incurs higher CPU contention or asymmetric `LEG_OBSERVED` inflation.

### Key Codebase, Precedent-Diff & Institutional Learnings

- **Critical test pin (`plugins/soleur/test/terraform-target-parity.test.ts:12243-12245, 12323-12328`)**: G2f asserts `ci.yml`'s `test-scripts` step has verbatim `run: bash scripts/test-all.sh scripts`. Width MUST be passed via `env: SOLEUR_TEST_JOBS`, never `--jobs=` on `run:`.
- **`TEST_TIMING_LOG` inheritance bug & load-bearing placement (`scripts/test-all.sh:1453-1485`, `scripts/test-all-weight-drift.test.sh:438-439, 757-762`)**: `ci.yml:2181` exports `TEST_TIMING_LOG`, and 19 `scripts` suites invoke nested `test-all.sh` without overriding it. Adding `export -n TEST_TIMING_LOG` at `:1485` (strictly BEFORE `:5042`) blocks CI inheritance while keeping `test-all-weight-drift.test.sh` M6 (`export_leak` at `:5042`) red on mutation. Verified across bash 5.x and macOS bash 3.2: `export -n` on an unset or empty variable exits `0` under `set -euo pipefail`.
- **Untagged live-repo `git status`/`git diff` `.git/index.lock` hazard**: `provision-hetzner-characterization.test.sh` (Leg 1), `lint-legal-scope-block-placement.sh` (Leg 12), and `lint-ratchet.py` run live-repo `git status`/`git diff` with empty lane tokens (`""`). Exporting `GIT_OPTIONAL_LOCKS=0` inside `_pj_resolve_run_mode()` when parallel mode engages (precedent: `scripts/ci-oracle-lane.sh:86`, `scripts/ci-oracle-review.sh:66`; zero suites require it unset) prevents `.git/index.lock` contention without affecting fixture writes.
- **`workflow-consumer-suites.sh --census-check` headroom (`121808 / 142000 ms`)**: Only `20.2s` of `census-wall` headroom remains; any `lane_declare` edit to a census-listed suite during Phase 2 flake triage MUST immediately re-run `bash scripts/workflow-consumer-suites.sh --census-check`.
- **CPU oversubscription & `SIGINT=SIG_IGN` watchlist on `ubuntu-24.04` (4 vCPU, 16 GB RAM)**: RAM (~1.5–3 GB peak << 16 GB) and disk-backed `/var/tmp` are safe; watch `plugins/soleur/test/apply-delivery-gap-follower.test.sh` (Leg 12, `xargs -P 8` with only `cpu:pool`, potentially starving `operator-script.test.sh`'s `timeout 1s`), `destructive-command-guard-hook.test.sh` (Leg 1, 2s parser limit), and `tests/scripts/test-scratch-residue.sh` (Leg 6, `ts`/Bun SIGINT arm at `:563-574`).
- **Full semantic-change test audit (21 matching test files across `scripts/`, `plugins/`, `tests/`, `apps/`)**: **19 compatible**, **2 needs-update (planned: `test-all-parallel-scheduler.test.sh`, `test-suite-lanes.test.sh`)**, **0 conflicts**. Zero existing tests assert `reason=ci`.
- **Static anchors to preserve**: `scripts/test-all-parallel-contention.test.sh:163-196` (C1a line order, `_SESSION_LOCK_ACQUIRED[test-all]`, non-CI `lock-not-held` fallback, C5 signal allowlist); `scripts/test-all-parallel-scheduler.test.sh:721-730, 831, 1108` (per-variable `^export -n <VAR>$` counts == 1 — no aggregate `export -n` count exists; `envprobe.sh` outputs 3 positional lines `1p/2p/3p`, so append `TEST_TIMING_LOG` as line 4); `scripts/ci-oracle-surface.txt:1,4` (`ci.yml` + `test-all.sh` trigger `oracle-review-required`).

## Problem Statement

Each of the 12 `test-scripts` CI matrix shards in `.github/workflows/ci.yml` runs `bash scripts/test-all.sh scripts` with no `--jobs` and no `SOLEUR_TEST_JOBS` on a 4-vCPU / 16 GB RAM `ubuntu-24.04` GitHub Actions runner. Even after PR `#14157` (`#14042` shard rebalance) and PR `#14184` (`test-no-tofu-ssh` optimization), live `merge_group` runs still take **36.1–39.2 min** on the slowest `test-scripts` shard (binding the required `test` check on 5/5 runs while `test-scripts-heavy` finishes in 12.8–19.4 min and queue wait is <1 min). Meanwhile, `scripts/test-all.sh` already has the `#8231`/`#12013`/`#12231` token-aware parallel scheduler, but `_pj_resolve_run_mode()` unconditionally falls back to serial under `CI` (both via the explicit `CI` guard at `:2248` and indirectly via `_pj_lock_held != 1` at `:2256-2258` because `tc_acquire` skips locking in CI).

## Proposed Solution

1. **Unblock explicit opt-in parallel execution under `CI` in `scripts/test-all.sh` + harden `TEST_TIMING_LOG` & `.git/index.lock` hygiene**:
   - Remove the unconditional `if [[ -n "${CI:-}" ]]` fallback at `scripts/test-all.sh:2248`; move explicit `want == 1` (`:2252`) above `bash < 5.1` (`:2249`) so `jobs=1` is silent on every bash version.
   - Allow `_pj_lock_held != 1` to proceed ONLY when `[[ -n "${CI:-}" && "${SOLEUR_DISABLE_SESSION_STATE:-}" != "1" ]]` (preserving non-CI cross-worktree lock enforcement and the `SOLEUR_DISABLE_SESSION_STATE=1` emergency kill-switch identically to `tc_acquire`). Unset `SOLEUR_TEST_JOBS`/`--jobs` stays silent serial everywhere.
   - Export `GIT_OPTIONAL_LOCKS=0` inside `_pj_resolve_run_mode()` when parallel mode engages (`_pj_mode=1`) so untagged live-repo `git status`/`git diff` workers cannot race on `.git/index.lock`.
   - Add `export -n TEST_TIMING_LOG` at `scripts/test-all.sh:1485` (strictly before `:5042`) so CI-exported `TEST_TIMING_LOG` cannot be inherited by nested `test-all.sh` invocations running inside parallel workers.
   - Fix `_lane_suite_file` in `scripts/lib/test-suite-lanes.sh:164-183` to skip safe leading Python interpreter flags (`-I`, `-B`, `-u`, `-s`, `-S`, `-E`, `-O`, `-OO`) and fail closed on unknown flags (`-c`, `-W`, etc.) and bare `-m pytest`.
   - Extend `scripts/test-all-parallel-scheduler.test.sh` and `scripts/lib/test-suite-lanes.test.sh` with unit/integration assertions and mutation-verifiable guards.
2. **Execute a pre-flight `W=4` smoke + controlled 3-arm × 5-run A/B experiment on real GitHub `ubuntu-24.04` runners** (CTO rulings T1 & T4):
   - Pre-flight: run 1 `ab-14131-w4` dispatch (~25–30 min) first to catch deterministic parallel-only failures before spending ~7.75h / ~5,525 runner-min on the full 15-run matrix.
   - Full A/B: `SOLEUR_TEST_JOBS=1` (serial control) vs `SOLEUR_TEST_JOBS=2` vs `SOLEUR_TEST_JOBS=4` over the identical 12-shard `test-scripts` matrix and base commit, via disposable per-arm temporary branches dispatched with `gh workflow run ci.yml --ref <arm-branch>` in 5 interleaved rounds (`1 -> 2 -> 4` × 5), strictly 1 workflow run in flight at a time (`status == completed` before next dispatch), checkpointing run IDs in `<scratch>/runs.tsv`.
   - Measure per-shard `duration_s = completed_at - started_at` (primary metric), `latency_s = completed_at - run.created_at`, `queue_wait_s`, nearest-rank p50 and p90 (`watch-wallclock-p90-11774.sh:502-504`), slowest-leg p50/p90, baseline noise floor (`max - min` and `IQR`), flake/failure counts across all 60 shard legs per arm, raw `suite-timings-scripts-0..11` completeness, and light-scoped `regenerate-shard-manifest.py --drift-report` (`PRICE_DRIFT_ROW` == 0 and `obs_max / bound_light <= 1.30`).
   - Tag any suite that fails ONLY under parallel execution into `scripts/lib/test-suite-lanes.sh` (`*` or shared token with root-cause + run-ID citation), verify `bash scripts/workflow-consumer-suites.sh --census-check`, and re-verify cleanly.
3. **Conditionally enable winning fixed width `SOLEUR_TEST_JOBS: "<W*>"` in `.github/workflows/ci.yml` + document** (CTO rulings T1, T3, T5):
   - Set `SOLEUR_TEST_JOBS: "<W*>"` in `ci.yml`'s `test-scripts` step `env:` (leaving `run: bash scripts/test-all.sh scripts` verbatim for G2f parity and leaving `main-health-monitor.yml` serial as an independent nightly control) ONLY if all 4 CTO rollout gates pass.
   - Do NOT re-price `scripts/suite-durations.tsv` or `scripts/suite-shard-legs.tsv` in this PR.
   - Record full 15-run raw ledger and 12-shard × 3-arm tables once in `knowledge-base/project/specs/feat-one-shot-14131-parallel-test-scripts-shards/ab-measurements.md`, add a compact summary + pointer link in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`, amend `ADR-238`, and file the follow-up issue under epic `#11556` for comment-only `lock:test-all` cleanup in `_lane_derive`.

## Technical Approach

### Architecture

#### 1. `scripts/test-all.sh` — CI-aware parallel mode resolution, `TEST_TIMING_LOG` demotion & `GIT_OPTIONAL_LOCKS=0`

- **Demote `TEST_TIMING_LOG` before suite execution** (immediately after `export -n SOLEUR_PJ_FIFO` at `scripts/test-all.sh:1485`, strictly BEFORE the local weight-drift assignment at `:5042` so `test-all-weight-drift.test.sh` M6 stays intact):
  ```bash
  # #14131: ci.yml exports TEST_TIMING_LOG into the step env. Keep the shell variable
  # readable by this outer runner while preventing spawned suites (which may invoke a
  # nested test-all.sh) from inheriting the path and appending concurrently into the
  # outer shard's suite-timings.tsv. Placed before the local weight-drift default so
  # test-all-weight-drift.test.sh M6 continues to guard that site independently.
  export -n TEST_TIMING_LOG
  ```
- **Unblock explicit parallel requests under `CI` in `_pj_resolve_run_mode()`** (`scripts/test-all.sh:2245-2302`):
  - Delete line `2248`: `if [[ -n "${CI:-}" ]]; then _pj_say_serial "ci (shards already isolate the battery)"; return 0; fi`.
  - Move `if [[ "$want" != "auto" ]] && (( 10#$want == 1 )); then return 0; fi` above the `bash < 5.1` check (`:2249`) so explicit `jobs=1` is silent on every bash version.
  - Replace lines `2256-2258`:
    ```bash
    # Under CI, each matrix shard runs on an isolated ephemeral runner VM where
    # tc_acquire intentionally skips the cross-worktree advisory lock (LOCK_SKIPPED_CI,
    # ADR-133 Decision 3). Honor SOLEUR_DISABLE_SESSION_STATE=1 uniformly in both local
    # and CI runs (matching tc_acquire's precedence in scripts/lib/test-contention.sh).
    if (( _pj_lock_held != 1 )) && [[ -z "${CI:-}" || "${SOLEUR_DISABLE_SESSION_STATE:-}" == "1" ]]; then
      _pj_say_serial "lock-not-held (the advisory lock was skipped, unavailable or contended)"; return 0
    fi
    ```
  - Immediately when parallel mode engages (`_pj_mode=1`, line `2292`):
    ```bash
    # #14131: read-only live-repo git status/diff callers in untagged suites refresh
    # .git/index opportunistically and fail under concurrent .git/index.lock contention;
    # disabling optional locks avoids false flakes without affecting fixture git writes.
    export GIT_OPTIONAL_LOCKS=0
    ```
  - Preserve verbatim:
    - Line `2237` (`[[ -z "$want" ]] && return 0`) — unset width remains silent serial in BOTH local and CI.
    - Line `1473` (`export -n SOLEUR_TEST_JOBS` — exact count == 1 pinned by `scripts/test-all-parallel-scheduler.test.sh:721-730`).
    - Column-0 anchors `tc_acquire "test-all"`, `_SESSION_LOCK_ACQUIRED[test-all]`, `_pj_resolve_run_mode`, `_pj_drain`, `tc_epilogue` (pinned by `scripts/test-all-parallel-contention.test.sh:163-178`).
    - Zero new `kill` variables (preserving C5 static signal-boundary guard at `scripts/test-all-parallel-contention.test.sh:510-531`).
  - Update `--help` text at `scripts/test-all.sh:428-438` and header comment at `:256` so they no longer claim `CI` unconditionally falls back to serial and document that `CI` defaults to serial when unset and honors explicit `--jobs` / `SOLEUR_TEST_JOBS` (unless `SOLEUR_DISABLE_SESSION_STATE=1`).

#### 2. `scripts/lib/test-suite-lanes.sh` — `python3` option-skip fix & empirical serial-lane overrides

- Update `_lane_suite_file` (`scripts/lib/test-suite-lanes.sh:164-183`) so safe standalone Python flags (`-I`, `-B`, `-u`, `-s`, `-S`, `-E`, `-O`, `-OO`) are skipped before matching `-m` or the script path, while `-c`, any unrecognized `-*` option, or bare `python3 -m pytest` (without a path) return empty (preserving fail-closed `*` behavior):
  ```bash
  python3|python|pytest)
    shift
    while [[ $# -gt 0 ]]; do
      case "$1" in
        -m)
          case "${2:-}" in
            unittest)
              local mod="${3:-}"
              [[ -n "$mod" ]] && printf '%s\n' "${mod//.//}.py"
              return 0
              ;;
            pytest)
              local last="${!#}"
              [[ "$last" != "pytest" && "$last" != "-m" && "$last" != -* && -n "$last" ]] && printf '%s\n' "$last"
              return 0
              ;;
          esac
          return 0
          ;;
        -I|-B|-u|-s|-S|-E|-O|-OO) shift ;;
        # `-c` (inline code) and unknown options (e.g. `-W <arg>`) fail closed to empty -> `*`.
        -*) return 0 ;;
        *) printf '%s\n' "$1"; return 0 ;;
      esac
    done
    return 0
    ;;
  ```
- During the Phase 2 pre-flight smoke and A/B runs, if ANY suite fails in a parallel arm (`W=2` or `W=4`) and passes in the serial arm (`W=1`), diagnose the failure mechanism (e.g., `SIGINT=SIG_IGN` inheritance in backgrounded worker, wall-clock assertion, `xargs -P 8` oversubscription in `apply-delivery-gap-follower.test.sh`, shared mutable state, or contention timeout):
  - Tag genuinely parallel-unsafe suites via `lane_declare "<label>" "*" "<root-cause citation + A/B run ID>"` (or a narrower shared token if the conflict is pairwise) in `scripts/lib/test-suite-lanes.sh`.
  - Immediately run `bash scripts/workflow-consumer-suites.sh --census-check` (`121808 / 142000 ms` headroom — `20.2s` slack) and `bash scripts/lib/test-suite-lanes.test.sh` after every lane-table edit, then re-run the affected parallel arm cleanly.

#### 3. `.github/workflows/ci.yml` — Conditional rollout of winning fixed width `SOLEUR_TEST_JOBS`

- Only if the Phase 2 A/B experiment satisfies ALL FOUR CTO T1 rollout gates (evaluated on pure execution **`duration_s = completed_at - started_at`** using `scripts/watch-wallclock-p90-11774.sh:502-504`'s nearest-rank formula `v[max(0, math.ceil(q * len(v)) - 1)]`, where `N=5 => p50=v[2], p90=v[4]=max`):
  1. **Wall-clock win above noise floor**: winning fixed width `W*` reduces slowest-leg `duration_s` p50 AND p90 by strictly more than the serial arm's observed slowest-leg `duration_s` spread (`max - min` across its 5 runs) AND by `>= 15%` on slowest-leg `duration_s` p50. Tie-breaker: if `W=2` and `W=4` are within the serial noise floor on slowest-leg `duration_s` p90, choose `W=2` (lower CPU contention and timing inflation).
  2. **Zero new flaky suites**: 0 unmitigated parallel-only suite failures across all 5 × 12 = 60 shard legs of the winning arm (after tagging any parallel-unsafe suites in `scripts/lib/test-suite-lanes.sh`).
  3. **Timing artifact integrity & drift-watch safety**: every winning-arm run uploads all 12 `suite-timings-scripts-0..11` artifacts, raw `suite-timings.tsv` (excluding `__run_boundary*`) records 100% of each shard's assigned suites (exact label parity with `GITHUB_EVENT_NAME=workflow_dispatch SCRIPTS_SHARD=k/12 bash scripts/test-all.sh --enumerate scripts`) with 0 `FAIL`/`KILLED`/`TRIPWIRE`/`skip=` rows, AND running light-scoped `regenerate-shard-manifest.py --drift-report` over the 5 winning-arm artifact directories emits **0 `PRICE_DRIFT_ROW light`** lines (`>= 4.0x` & `>= 120s`) and satisfies `max(LEG_OBSERVED light) / BOUND_PERFECT light <= 1.30` (matching `scripts/watch-shard-balance-11564.sh:195-201`).
  4. **Deterministic fixed integer**: set `SOLEUR_TEST_JOBS: "<W*>"` in `.github/workflows/ci.yml`'s `test-scripts` step `env:` (right beside `TEST_TIMING_LOG`, keeping `run: bash scripts/test-all.sh scripts` byte-identical for `terraform-target-parity.test.ts` G2f).
- If NO parallel arm passes all 4 gates: leave `ci.yml` unchanged (serial), commit the runner hardening (`export -n TEST_TIMING_LOG`, `GIT_OPTIONAL_LOCKS=0`, CI opt-in support, `python3 -I` fix) plus the recorded A/B evidence table in `ab-measurements.md` and `ci-test-scripts-sharding.md`, and report the measured negative result transparently on `#14131` and `#11556`.

### Implementation Phases

#### Phase 1: Runner Unblocking, `TEST_TIMING_LOG` / `GIT_OPTIONAL_LOCKS` Hygiene & Unit Guards (TDD RED -> GREEN)

- **RED**: Add failing assertions first in:
  - `scripts/test-all-parallel-scheduler.test.sh` (reuse `build_sandbox` with an optional `lock_held` parameter defaulting to `1` and `run_arm` with optional `ARM_CI` / `ARM_DISABLE_SS` rather than duplicating a 3rd Python splicer; append `TEST_TIMING_LOG` and `GIT_OPTIONAL_LOCKS` as lines 4 and 5 of `envprobe.sh` so existing `sed -n 1p/2p/3p` assertions in A8/A9/A10 remain untouched; raise `MIN_PASSES_FLOOR` in the same edit):
    - `A12a`: `CI=true`, `_pj_lock_held=0`, unset `SOLEUR_TEST_JOBS` -> silent serial (no `[parallel] mode engaged`, no `serial fallback`).
    - `A12b`: `CI=true`, `_pj_lock_held=0`, `SOLEUR_TEST_JOBS=2` -> engages parallel mode (`[parallel] mode engaged — width=2`) and overlaps independent timeline fixtures (`indA`, `indB`, `indC`).
    - `A12c`: `CI=true`, `_pj_lock_held=0`, `SOLEUR_DISABLE_SESSION_STATE=1`, `SOLEUR_TEST_JOBS=2` -> falls back to serial (`reason=lock-not-held`) and does not go wide.
    - `A12d`: `CI=true`, `_pj_lock_held=0`, `SOLEUR_TEST_JOBS=1` -> silent serial.
    - `A12e`: `grep -c '^export -n TEST_TIMING_LOG$' "$TARGET"` == `1`; in a 2-suite arm (`envprobe` + `okfixture`) under `CI=true`, `_pj_lock_held=0`, `SOLEUR_TEST_JOBS=2` with a real temp `TEST_TIMING_LOG="$TMP/a12e-timing.tsv"`, `envprobe` observes `TEST_TIMING_LOG=absent` (line 4) and `GIT_OPTIONAL_LOCKS=0` (line 5), while `$TMP/a12e-timing.tsv` records valid numeric-ms rows for BOTH `envprobe` and `okfixture`.
  - `scripts/lib/test-suite-lanes.test.sh` (update stale header comment items 6–7 at `:15-18` and raise the `PASSES` dispatch floor `8 -> 9` in the same edit):
    - Section 7: `_lane_suite_file` resolves `python3 -I scripts/lint-cve-safe-status.py` and `python3 -I -B scripts/lint-cve-safe-status.py` to `scripts/lint-cve-safe-status.py` (and `lane_tokens_for "scripts/lint-cve-safe-status-live" python3 -I scripts/lint-cve-safe-status.py` does NOT contain `*`), while `python3 -c "pass"`, `python3 -W ignore scripts/foo.py`, and bare `python3 -m pytest` return empty (fail-closed to `*`).
- **GREEN**: Apply the minimal edits to `scripts/test-all.sh` and `scripts/lib/test-suite-lanes.sh`.
- **Verify locally**:
  - `bash scripts/test-all-parallel-scheduler.test.sh`
  - `bash scripts/test-all-parallel-contention.test.sh`
  - `bash scripts/test-all-parallel-benchmark.test.sh`
  - `bash scripts/test-all-weight-drift.test.sh` (verifies `C1`, `C4`, and `M6 export_leak` remain intact after `:1485` demotion)
  - `bash scripts/lib/test-suite-lanes.test.sh`
  - `bash scripts/workflow-consumer-suites.sh --census-check`
  - `bash plugins/soleur/test/scripts-shard-manifest.test.sh`
  - `bash plugins/soleur/test/scripts-shard-totality.test.sh`
  - `bash plugins/soleur/test/scripts-shard-runtime-coverage.test.sh`
  - `bun test plugins/soleur/test/terraform-target-parity.test.ts` (G2f check)

#### Phase 2: Pre-Flight Smoke & Controlled Real-CI A/B Experiment on GitHub `ubuntu-24.04` Runners

- **Branch setup & inline recipe**: Push the Phase 1 commit to PR `#14206`, then create 3 disposable temporary branches from that exact commit SHA (differing ONLY in 1 line `SOLEUR_TEST_JOBS` in `.github/workflows/ci.yml`'s `test-scripts` step `env:`):
  - `ab-14131-w1`: `SOLEUR_TEST_JOBS: "1"` (serial control)
  - `ab-14131-w2`: `SOLEUR_TEST_JOBS: "2"`
  - `ab-14131-w4`: `SOLEUR_TEST_JOBS: "4"`
  - Note: on `workflow_dispatch`, `ci.yml` executes 36 active jobs (34–35 peak concurrent) and `scripts/test-all.sh:3344` runs all 15 PR-gated mutation batteries (full 856-suite `merge_group`-equivalent battery).
  - Persist an append-only scratch ledger `<scratch>/runs.tsv` (`round<TAB>arm<TAB>run_id<TAB>status`) immediately after each `gh workflow run ci.yml --ref ab-14131-w<W>` dispatch so compaction/resume never loses run IDs or re-dispatches completed rounds.
- **Step 2.1 — Pre-flight 1-run `W=4` flake smoke (~25–30 min)**:
  - Dispatch 1 run of `ab-14131-w4` and wait for `status == completed` (using `gh run watch <id>` or `Monitor` per `hr-monitor-not-run-in-background-for-polling`).
  - Inspect all 12 `test-scripts` legs (especially Leg 12 `apply-delivery-gap-follower.test.sh` / `operator-script.test.sh`, Leg 1 `destructive-command-guard-hook.test.sh`, Leg 6 `test-scratch-residue.sh`) and verify all 12 `suite-timings-scripts-0..11` artifacts upload with `[parallel] mode engaged — width=4`.
  - If any deterministic parallel-only failure surfaces, fix/tag it in `scripts/lib/test-suite-lanes.sh`, verify `bash scripts/workflow-consumer-suites.sh --census-check`, re-base `ab-14131-w{1,2,4}` on the updated base SHA, and re-confirm smoke green before starting Step 2.2.
- **Step 2.2 — 5 interleaved rounds (`w1 -> w2 -> w4` × 5 = 15 runs; ~7.75h strictly sequential)**:
  - Dispatch strictly **1 workflow run in flight at a time** — wait for the **ENTIRE workflow run `k`** (`gh run view <id> --json status` == `completed`) before triggering `k+1` (prevents 35-job runner-pool overlap across arms and avoids `ci.yml:88-90` same-SHA concurrency-group queueing across rounds).
  - **Failure-classification & retry rules** (log every run ID, including discarded retries, in `ab-measurements.md` to prevent silent cherry-picking):
    1. *Unrelated job failure (`e2e`, `test-webplat`, `critical-css-gate`, `lint-bot-statuses`) with 12/12 green `test-scripts` legs and 12/12 timing artifacts* -> **valid replicate** (note the unrelated job failure in `ab-measurements.md`).
    2. *`test-scripts` leg failed before `Run scripts-side tests` (setup/network/runner infra flake) OR uploaded `< 12` `suite-timings-scripts-[0-9]*` artifacts* -> **infra flake** -> discard and re-dispatch (capped at 2 retries per arm).
    3. *Suite failure inside `Run scripts-side tests` in `w2` or `w4` while passing in `w1`* -> **parallel-only flake** -> download job log, root-cause, tag in `scripts/lib/test-suite-lanes.sh`, run `bash scripts/workflow-consumer-suites.sh --census-check` + `bash scripts/lib/test-suite-lanes.test.sh`, update the parallel arm branch(es), and re-run the affected arm's 5 replicates cleanly.
    4. *Suite failure in `w1` serial control* -> check against `origin/main` as pre-existing flake and record transparently (never misclassify as parallel-only).
- **Step 2.3 — Artifact download, completeness check & gate evaluation**:
  - For each kept run `<id>`:
    - Pull job timings via `gh api /repos/jikig-ai/soleur/actions/runs/<id>/jobs?per_page=100 --paginate`, computing `duration_s = completed_at - started_at`, `latency_s = completed_at - run.created_at`, and `queue_wait_s = started_at - run.created_at`.
    - Download artifacts via `gh run download <id> -p 'suite-timings-scripts-*' -D <scratch>/r<id>` and assert `ls -d <scratch>/r<id>/suite-timings-scripts-[0-9]* | wc -l` == `12`.
    - Parse raw `suite-timings.tsv` (excluding `__run_boundary*`) per shard and assert exact label parity with `GITHUB_EVENT_NAME=workflow_dispatch SCRIPTS_SHARD=k/12 bash scripts/test-all.sh --enumerate scripts` AND 0 `FAIL`/`KILLED`/`TRIPWIRE`/`skip=` rows on winning-arm replicates.
  - Compute per-shard and slowest-leg `duration_s` p50 and p90 (`v[max(0, math.ceil(q * len(v)) - 1)]`), `latency_s` p50/p90, `queue_wait_s` p50, serial noise floor (`max - min` AND `IQR`), and per-suite concurrent-wall inflation stats.
  - Run light-scoped `--drift-report` directly on each winning parallel arm's 5 artifact directories and evaluate the exact `scripts/watch-shard-balance-11564.sh:195-201` threshold:
    ```bash
    python3 scripts/regenerate-shard-manifest.py --drift-report \
      --group light --manifest scripts/suite-shard-legs.tsv --durations scripts/suite-durations.tsv \
      --timings-dir <scratch>/r<id1> --timings-dir <scratch>/r<id2> \
      --timings-dir <scratch>/r<id3> --timings-dir <scratch>/r<id4> \
      --timings-dir <scratch>/r<id5> | tee <scratch>/drift-w<W>.txt
    # Assert: grep -c '^PRICE_DRIFT_ROW light ' == 0 AND max(LEG_OBSERVED light) / BOUND_PERFECT light <= 1.30
    ```
  - **Cleanup (mandatory on BOTH success and abort)**: delete all 3 disposable remote branches (`git push origin --delete ab-14131-w1 ab-14131-w2 ab-14131-w4`) and local refs, and assert `git ls-remote --heads origin 'ab-14131-*'` prints nothing.
  - Persist the complete raw run ledger, 12-shard × 3-arm p50/p90 tables, noise floor, `--drift-report` output, and flake triage records in `knowledge-base/project/specs/feat-one-shot-14131-parallel-test-scripts-shards/ab-measurements.md`.

#### Phase 3: Rollout, Documentation, ADR Amendment & Follow-Up Filing

- **Conditional `ci.yml` edit**: If winning fixed width `W*` passes all 4 CTO T1 rollout gates, add `SOLEUR_TEST_JOBS: "<W*>"` (with inline comment citing `#14131`, A/B run IDs, and why `env:` rather than `--jobs=` on `run:` preserves `terraform-target-parity.test.ts` G2f) to `.github/workflows/ci.yml`'s `test-scripts` step `env:`.
- **Runbook update**: Append a compact dated `2026-12-15` summary entry to `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` (`## Measured history`) with slowest-leg p50/p90, noise floor, `--drift-report` result, chosen fixed width `W*`, non-repricing policy (CTO T5), and a pointer link to `ab-measurements.md` (no duplicated 12-shard × 3-arm tables).
- **ADR amendment**: Append `## Amendment — 2026-12-15 (#14131): Intra-shard parallel execution in test-scripts` at EOF of `knowledge-base/engineering/architecture/decisions/ADR-238-test-group-taxonomy-carries-the-ci-matrix-topology.md` resolving its deferred `intra-leg parallelism (#8231)` item (`:90-91`), recording the A/B result, fixed-width pinning (`ADR-133:651-664` / `ADR-242:1318`), `export -n TEST_TIMING_LOG` + `GIT_OPTIONAL_LOCKS=0` isolation, and `main-health-monitor.yml` remaining serial control.
- **Follow-up issue (CTO ruling T2)**: Create a GitHub issue under epic `#11556` (labels `domain/engineering`, `meta/machinery`, `priority/p3-low`, `type/chore`, milestone `"Phase 4: Validate + Scale"`) to strip comment-only `lock:test-all` false positives in `scripts/lib/test-suite-lanes.sh:250` and re-evaluate `suite-shard-legs.tsv` balance after 5 post-merge parallel `merge_group` runs.
- **Final verification**: Run the affected local gates (`bash scripts/pre-push-ratchet-lane.sh`, `bash scripts/workflow-consumer-suites.sh --census-check`, `bash scripts/test-all-weight-drift.test.sh`, `bun test plugins/soleur/test/terraform-target-parity.test.ts`, and all touched suites from Phase 1), verify `git ls-remote --heads origin 'ab-14131-*'` is empty, then rely on CI's required `test` check on the pushed PR `#14206` head (noting `oracle-review-required` applies because `ci.yml` and `scripts/test-all.sh` are in `scripts/ci-oracle-surface.txt`).

## Files to Edit

- `scripts/test-all.sh` — remove unconditional `CI` serial fallback (`:2248`), move explicit `want == 1` above `bash < 5.1`, allow `_pj_lock_held != 1` under `CI` when `SOLEUR_DISABLE_SESSION_STATE != 1` (`:2256-2258`), export `GIT_OPTIONAL_LOCKS=0` when parallel mode engages (`:2292`), add `export -n TEST_TIMING_LOG` (`:1485`), update `--help` (`:428-438`) and `:256` comment.
- `scripts/lib/test-suite-lanes.sh` — fix `_lane_suite_file` `python3` option-skipping & bare `-m pytest` fail-closed guard (`:164-183`) + add any `lane_declare` overrides discovered during Phase 2 smoke/A/B runs.
- `scripts/test-all-parallel-scheduler.test.sh` — parameterize `build_sandbox`/`run_arm`, extend `envprobe.sh` (lines 4–5 for `TEST_TIMING_LOG` and `GIT_OPTIONAL_LOCKS`), add `A12a–A12e` CI parallel/serial-default/`SOLEUR_DISABLE_SESSION_STATE`/`TEST_TIMING_LOG`-demotion/`GIT_OPTIONAL_LOCKS` assertions, and bump `MIN_PASSES_FLOOR`.
- `scripts/lib/test-suite-lanes.test.sh` — update stale header comments (`:15-18`), add Section 7 `python3` flag-skipping & fail-closed `-c`/unknown-flag/bare-`-m pytest` assertions, and bump the `PASSES` dispatch floor (`8 -> 9`).
- `.github/workflows/ci.yml` — (conditional on A/B passing all 4 CTO T1 gates) add `SOLEUR_TEST_JOBS: "<W*>"` to `test-scripts` step `env:`.
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` — add compact `2026-12-15` summary + link to `ab-measurements.md`.
- `knowledge-base/engineering/architecture/decisions/ADR-238-test-group-taxonomy-carries-the-ci-matrix-topology.md` — append `## Amendment — 2026-12-15 (#14131)` resolving deferred intra-leg parallelism (`:90-91`).

## Files to Create

- `knowledge-base/project/specs/feat-one-shot-14131-parallel-test-scripts-shards/ab-measurements.md` — full raw 15-run (+ smoke/retry) ledger, 12-shard × 3-arm `duration_s` and `latency_s` p50/p90 tables, noise floor (`max - min` & `IQR`), `--drift-report` output, and flake triage records.

## Open Code-Review Overlap

Scanned open `code-review` issues (`gh issue list --label code-review --state open --limit 200`) against all planned files (`scripts/test-all.sh`, `scripts/lib/test-suite-lanes.sh`, `.github/workflows/ci.yml`, `scripts/test-all-parallel-scheduler.test.sh`):
- **#14072** (`chore: workflow-consumer selector and lane ready flow, P3 residuals from the PR #13966 escalated review`) — **Acknowledge**: tracks `workflow-consumer-suites.sh` / ready-flow residuals from `#13966`, orthogonal to CI shard parallelism in `test-all.sh`/`ci.yml`.
- **#8881** (`review: #8854 test-scripts K=6→K=7 rebalance — 9-seat panel, 0 P1, findings fixed inline`) — **Acknowledge**: historical K=6→K=7 review record, already resolved inline in `#8854`.
- **#7942** (`Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate`) — **Acknowledge**: separate suite registration/naming gap, unrelated to intra-shard parallel scheduling.
- **#2965** (`review: evaluate build-time critical-CSS extractor for Eleventy docs`) — **Acknowledge**: Eleventy docs CSS build step, orthogonal to `test-scripts`.

## Alternative Approaches Considered

- **`SOLEUR_TEST_JOBS=auto` instead of fixed integer `<W*>`**: Rejected by CTO ruling T1 (`ADR-133:651-664` and `ADR-242:1318` reject dynamic host-derived widths because runner upgrades silently change concurrency and make flakes irreproducible; `test-all.sh:2260-2276` already clamps any fixed integer downward to measured capacity).
- **2 arms (`serial` vs `auto`) at N=3**: Rejected by CTO ruling T1 (bimodal GHA runner variance `1.45x–1.86x` breaks N=3 percentiles, and 6 of 12 legs are `lock:test-all`-bound identically at `W=2` and `W=4`, making `W=2` an essential candidate arm).
- **Pass `--jobs=N` on `ci.yml`'s `run:` command**: Rejected (`plugins/soleur/test/terraform-target-parity.test.ts:12243-12245, 12323-12328` strictly pins `run: bash scripts/test-all.sh scripts` verbatim).
- **Strip comments in `_lane_derive`'s `test-all\.sh` grep inside `#14131`**: Deferred by CTO ruling T2 to a follow-up issue under epic `#11556` to keep `#14131` a clean single-variable A/B and avoid widening blast radius into local `--affected` runs.
- **Enable parallel mode in `main-health-monitor.yml` in lockstep**: Rejected by CTO ruling T3 (`#14131` targets `ci.yml`, no guard requires parity, and keeping `main-health-monitor.yml` serial provides an independent nightly control on `main`).
- **Re-price `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` from A/B `workflow_dispatch` runs**: Rejected by CTO ruling T5 (violates `ADR-240` `merge_group` provenance and risks tripping G1/G2/fast-tier/census budgets from non-`merge_group` concurrent walls).

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct product UI or customer-data impact; contributors and maintainers would experience flaky or slower CI checks on PRs and the merge queue, delaying releases to Soleur users.
- **If this leaks, the user's data / workflow / money is exposed via:** No user data, credentials, or production infrastructure is touched — changes are strictly confined to CI test-runner scheduling in public GitHub Actions workflows and bash test scripts.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Internal CI test-execution optimization touching zero production runtime code, credentials, user data, or customer-facing surfaces, so `none` applies rather than `aggregate pattern` or `single-user incident`.

## Observability

```yaml
liveness_signal:
  what: "GitHub Actions test-scripts matrix job logs emit '[parallel] mode engaged — width=<W*>' per shard and upload suite-timings-scripts-0..11 artifacts on every run; weekly wallclock-p90-watch and shard-balance-watch track latency and timing drift"
  cadence: "per PR/merge_group CI run; weekly Tue 09:41 UTC (shard-balance-watch) and Fri 09:07 UTC (wallclock-p90-watch)"
  alert_target: "PR/merge_group required 'test' check status; standing tracker issues 'ci-shard-balance-watch' and 'ci-wallclock-p90' (digest §6)"
  configured_in: ".github/workflows/ci.yml (test-scripts job), .github/workflows/shard-balance-watch.yml, and .github/workflows/wallclock-p90-watch.yml"
error_reporting:
  destination: "GitHub Actions job logs + required 'test' aggregator check + nightly serial main-health-monitor.yml"
  fail_loud: "Non-zero exit (1=FAIL, 2=usage/config, 3=KILLED/UNRESOLVED), '[FAIL]'/'[KILLED]'/'[UNACCOUNTED]' verdict lines rendered in registration order, and '[parallel] serial fallback — reason=...' on unexpected degradation"
failure_modes:
  - mode: "Parallel-only suite flake (shared state, SIGINT=SIG_IGN, or CPU contention timeout)"
    detection: "Shard fails with '[FAIL]'/'[KILLED]' in ci.yml test-scripts while nightly serial main-health-monitor.yml stays green on the same SHA"
    alert_route: "PR/merge_group required 'test' check fails loud; failing suite logged with exact label and rc"
  - mode: "Per-suite concurrent wall inflation breaches shard-balance-watch thresholds"
    detection: "scripts/watch-shard-balance-11564.sh emits PRICE_DRIFT_ROW (>=4x & >=120s) or leg-observed (>1.30x)"
    alert_route: "Updates standing issue 'ci-shard-balance-watch: manifest drift findings'"
  - mode: "Unexpected silent fallback to serial in CI"
    detection: "Job stderr emits '[parallel] serial fallback — reason=...' instead of '[parallel] mode engaged — width=<W*>'"
    alert_route: "Visible in shard step log and caught by scripts/test-all-parallel-scheduler.test.sh A12b"
  - mode: "Nested test-all.sh corrupts outer suite-timings.tsv"
    detection: "scripts/regenerate-shard-manifest.py warns on cross-leg/unknown labels or fails on bad ms; prevented structurally by 'export -n TEST_TIMING_LOG' pinned by A12e"
    alert_route: "scripts/test-all-parallel-scheduler.test.sh fails CI before merge"
logs:
  where: "GitHub Actions workflow run logs (test-scripts 1/12..12/12) and suite-timings-scripts-0..11 artifacts"
  retention: "GitHub Actions logs 90 days; suite-timings-scripts-* artifacts 14 days (.github/workflows/ci.yml:2204)"
discoverability_test:
  command: "grep -nF 'export -n TEST_TIMING_LOG' scripts/test-all.sh"
  expected_output: "export -n TEST_TIMING_LOG"
```

## Architecture Decision (ADR/C4)

### ADR

- **Amend `ADR-238`** (`knowledge-base/engineering/architecture/decisions/ADR-238-test-group-taxonomy-carries-the-ci-matrix-topology.md`): append `## Amendment — 2026-12-15 (#14131)` at EOF resolving its deferred `intra-leg parallelism (#8231)` item (`:90-91`), recording the `#14131` 3-arm × 5-run A/B measurement, fixed-width pinning (`SOLEUR_TEST_JOBS: "<W*>"`, aligned with `ADR-133:651-664` and `ADR-242:1318`), `export -n TEST_TIMING_LOG` + `GIT_OPTIONAL_LOCKS=0` isolation, and `main-health-monitor.yml` remaining serial control. No new ADR ordinal is needed because this extends ADR-238's existing CI test-scripts execution topology rather than introducing a new substrate.

### C4 views

- **No C4 impact.** Read all three model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and verified `bash plugins/soleur/test/c4-count-parity.test.sh` passes (`13/13 PASS`):
  - **External human actors checked:** `founder`, `contributor`, `publicReader`, `supportUser`, `betaContact`, `emailSender` — unchanged (CI runner internal parallelism adds no actor or access change).
  - **External systems checked:** `github`, `sentry`, `resend`, `betterstack`, `anthropic`, `cloudflare`, `doppler` — unchanged (no new workflow file, no new cron monitor, no new Resend emitter; `c4-count-parity.test.sh` counts `C1=21` workflows, `C2=15` scheduled, `C3=6` dispatch-only, `C4=30` monitors all remain exact).
  - **Containers/stores checked:** `platform.plugin`, `platform.webapp`, `platform.engine`, `platform.infra` — unchanged (no new container, data store, or write surface).
  - **Actor↔surface access relationships checked:** unchanged.

### Sequencing

- Amendment to `ADR-238` lands in the same PR `#14206` once the Phase 2 A/B results settle `<W*>`.

## Guard Contract

### Guard 1 — CI parallel mode resolution, `TEST_TIMING_LOG` demotion & `GIT_OPTIONAL_LOCKS` isolation (`scripts/test-all-parallel-scheduler.test.sh` A12)

**Property.** Under `CI`, `scripts/test-all.sh` engages parallel mode iff an explicit parallel width (`>1` or `auto`) is requested and `SOLEUR_DISABLE_SESSION_STATE != 1`, stays silent serial when unset or `1`, preserves non-CI `lock-not-held` fallback, exports `GIT_OPTIONAL_LOCKS=0` when parallel engages, and never exports `TEST_TIMING_LOG` to spawned suites.

**Assembly.** Every suite-execution mode decision flows through `_pj_resolve_run_mode()` in `scripts/test-all.sh` (invoked once after `tc_acquire "test-all"` and `_pj_lock_held` derivation), and every env-carrier demotion before suite dispatch flows through the top-level `export -n` block in `scripts/test-all.sh` (`:1466-1486`) that executes before any `run_suite` call.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Re-introduce `if [[ -n "${CI:-}" ]]; then _pj_say_serial ...; return 0; fi` in `_pj_resolve_run_mode` | RED (A12b fails: CI + `SOLEUR_TEST_JOBS=2` fails to emit `[parallel] mode engaged`) |
| 2 | Drop the `\|\| "${SOLEUR_DISABLE_SESSION_STATE:-}" == "1"` clause from the `_pj_lock_held != 1` guard | RED (A12c fails: CI + `SOLEUR_DISABLE_SESSION_STATE=1` engages parallel instead of `reason=lock-not-held`) |
| 3 | Delete `export -n TEST_TIMING_LOG` from `scripts/test-all.sh` | RED (A12e fails: static count == 0 and `envprobe.sh` line 4 observes `TEST_TIMING_LOG` in child env) |
| 4 | Delete the A12 assertion block from `scripts/test-all-parallel-scheduler.test.sh` (guard-dispatch vacuity check) | RED (`PASSES < MIN_PASSES_FLOOR` fatal abort) |
| 5 | Register a second suite after a compliant first suite under `CI=true` + `SOLEUR_TEST_JOBS=2` and drop `TEST_TIMING_LOG` recording for the second suite in `_pj_render` / `_run_suite_verdict` (`scripts/test-all.sh:2085`) | RED (A12e timing-log parity check fails: both `envprobe` and `okfixture` rows must appear in `$TMP/a12e-timing.tsv`) |

### Guard 2 — Python interpreter flag parsing in `_lane_suite_file` (`scripts/lib/test-suite-lanes.test.sh` Section 7)

**Property.** `_lane_suite_file` resolves `python3`/`python`/`pytest` registrations with safe leading interpreter flags (`-I`, `-B`, `-u`, `-s`, `-S`, `-E`, `-O`, `-OO`) to the underlying script path while failing closed (empty path -> `*` barrier) on `-c`, unrecognized `-*` flags, or bare `-m pytest`.

**Assembly.** Every suite argv-to-path resolution in both `scripts/test-all.sh` and `scripts/workflow-consumer-suites.sh` flows through the single `_lane_suite_file()` function in `scripts/lib/test-suite-lanes.sh`, called exclusively by `_lane_derive()` and tested by `scripts/lib/test-suite-lanes.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Revert the `python3\|python\|pytest` arm to return raw `$2` without skipping `-I` | RED (Section 7 fails: `_lane_suite_file python3 -I scripts/lint-cve-safe-status.py` returns `-I` and `lane_tokens_for` emits `*`) |
| 2 | Skip ALL `-*` tokens blindly (including `-c` and `-W`) instead of failing closed on unknown options | RED (Section 7 fails: `_lane_suite_file python3 -c "pass"` or `python3 -W ignore scripts/foo.py` returns non-empty instead of failing closed to `*`) |
| 3 | Delete Section 7 from `scripts/lib/test-suite-lanes.test.sh` (guard-dispatch vacuity check) | RED (`PASSES < 9` fatal abort) |
| 4 | Pass two leading safe flags (`python3 -I -B scripts/lint-cve-safe-status.py`) to a parser that only shifts a single flag once | RED (Section 7 multi-flag row fails: returns `-B` instead of `scripts/lint-cve-safe-status.py`) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Measure --jobs=auto (or a fixed N) inside each test-scripts shard against the serial baseline. Use the same shard set and several runs per arm, and state the noise floor." | Phase 1 (unblock CI opt-in in `scripts/test-all.sh`) + Phase 2 (pre-flight smoke + 3-arm × 5-run A/B on real GitHub `ubuntu-24.04` runners) + `ab-measurements.md` | mapped |
| 2 | "Then set the width in ci.yml only if the measured win holds." | Phase 3 conditional `.github/workflows/ci.yml` edit (`SOLEUR_TEST_JOBS: "<W*>"` gated on CTO T1 rollout bar) | mapped |
| 3 | "#8231's guards for shared state still apply: the /tmp tmpfs limits, memory, and suites that must stay serialized." | Phase 1 (preserve capacity cap `min(nproc, avail_mem/512, 8)` + `test-suite-lanes.sh` conflict scheduler + `export -n TEST_TIMING_LOG` + `GIT_OPTIONAL_LOCKS=0`) + Phase 2 flake triage | mapped |
| 4 | "A measured A/B of serial vs parallel width on the test-scripts shards, with per-shard p50 and p90." | Phase 2 + `ab-measurements.md` + `ci-test-scripts-sharding.md` | mapped |
| 5 | "If it wins: CI sets the width explicitly, and the per-suite timing artifacts still record each suite." | Phase 1 (`export -n TEST_TIMING_LOG` + A12e timing-log parity) + Phase 2 raw-TSV completeness check + Phase 3 `ci.yml` edit | mapped |
| 6 | "No new flaky suites: any suite that fails only under parallel runs is tagged to the serial lane." | Phase 2 smoke + flake triage loop -> `lane_declare` in `scripts/lib/test-suite-lanes.sh` + `--census-check` + 60-leg zero-flake re-verification | mapped |
| 7 | "Coordinate with #14042 (shard rebalance) and #14041 (latency breakdown). Parallel runs change how much each shard leg weighs." | Phase 0.6c live post-#14157 baseline + Phase 2 light-scoped `--drift-report` check + Phase 3 runbook entry & CTO T5 non-repricing policy | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `scripts/test-all.sh` (remove CI fallback + CI lock exemption + `--help`) | "Measure --jobs=auto (or a fixed N) inside each test-scripts shard against the serial baseline." (ask 1) | asked |
| `scripts/test-all.sh` (`export -n TEST_TIMING_LOG`) | "the per-suite timing artifacts still record each suite" (ask 5) | asked |
| `scripts/test-all.sh` (`export GIT_OPTIONAL_LOCKS=0` in parallel mode) | "#8231's guards for shared state still apply" / "No new flaky suites" (asks 3, 6) | asked |
| `scripts/lib/test-suite-lanes.sh` (parallel-only flake overrides) | "any suite that fails only under parallel runs is tagged to the serial lane" (ask 6) | asked |
| `scripts/lib/test-suite-lanes.sh` (`_lane_suite_file` `python3 -I` option-skip fix) | — | inferred — justification: `_lane_suite_file` currently returns `-I` for `scripts/lint-cve-safe-status-live` (`scripts/test-all.sh:7555`), falsely failing closed to `*` on Leg 12 (CTO ruling T2) |
| `scripts/test-all-parallel-scheduler.test.sh` (A12a–A12e guards) | — | inferred — justification: TDD + Guard Contract (`plan` §2.12 / `cq-write-failing-tests-before`) required to pin the new CI-parallel, `TEST_TIMING_LOG`-demotion, and `GIT_OPTIONAL_LOCKS=0` behavior against regression |
| `scripts/lib/test-suite-lanes.test.sh` (Section 7 guard) | — | inferred — justification: TDD + Guard Contract required to pin the `_lane_suite_file` flag-skipping fix and fail-closed `-c`/unknown-flag/bare-`-m pytest` behavior |
| `.github/workflows/ci.yml` (conditional `SOLEUR_TEST_JOBS: "<W*>"`) | "Then set the width in ci.yml only if the measured win holds." (asks 2, 5) | asked |
| `knowledge-base/project/specs/feat-one-shot-14131-parallel-test-scripts-shards/ab-measurements.md` | "A measured A/B of serial vs parallel width on the test-scripts shards, with per-shard p50 and p90." (asks 1, 4) | asked |
| `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` | "Coordinate with #14042 (shard rebalance) and #14041 (latency breakdown)." (asks 4, 7) | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-238-test-group-taxonomy-carries-the-ci-matrix-topology.md` | — | inferred — justification: `plan` Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) requires amending ADR-238 in the same PR when resolving its deferred intra-leg parallelism (`:90-91`) |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `.github`, `knowledge-base`
- Planned files: 8 (7 edited, 1 created) | Estimated changed lines: ~290
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC1 — CI parallel opt-in & serial default preserved (`scripts/test-all.sh`):** In deterministic sandbox fixtures (`scripts/test-all-parallel-scheduler.test.sh` A12a–A12d), `CI=true` with `_pj_lock_held=0` and unset `SOLEUR_TEST_JOBS` runs silent serial; `CI=true` with `SOLEUR_TEST_JOBS=1` runs silent serial; `CI=true` with `_pj_lock_held=0` and `SOLEUR_TEST_JOBS=2` emits `[parallel] mode engaged — width=2` and overlaps independent fixtures; `CI=true` with `SOLEUR_DISABLE_SESSION_STATE=1` and `SOLEUR_TEST_JOBS=2` falls back to serial with `reason=lock-not-held`; non-CI with `_pj_lock_held=0` still falls back to `reason=lock-not-held` (existing A6 + C1b unchanged).
- [ ] **AC2 — `TEST_TIMING_LOG` isolation, parity & `GIT_OPTIONAL_LOCKS=0` (`scripts/test-all.sh`):** `scripts/test-all.sh` carries exactly one `^export -n TEST_TIMING_LOG$` line (strictly before `:5042`, keeping `bash scripts/test-all-weight-drift.test.sh` green including M6); in `scripts/test-all-parallel-scheduler.test.sh` A12e, spawned workers observe `TEST_TIMING_LOG=absent` (line 4) and `GIT_OPTIONAL_LOCKS=0` (line 5) while the outer runner under `CI=true` parallel mode writes valid numeric-ms rows for both `envprobe` and `okfixture` to `$TMP/a12e-timing.tsv`.
- [ ] **AC3 — `_lane_suite_file` Python flag handling (`scripts/lib/test-suite-lanes.sh`):** `scripts/lib/test-suite-lanes.test.sh` Section 7 (`PASSES` floor `9`) proves `_lane_suite_file` resolves single and multiple safe leading Python flags (`-I`, `-B`) to the script path (removing the false `*` on `scripts/lint-cve-safe-status-live`) while failing closed to empty (`*`) on `-c`, unrecognized `-*` flags, and bare `-m pytest`.
- [ ] **AC4 — Pre-flight smoke & controlled 3-arm × 5-run A/B on real GitHub `ubuntu-24.04` runners:** `knowledge-base/project/specs/feat-one-shot-14131-parallel-test-scripts-shards/ab-measurements.md` records the pre-flight `W=4` smoke run, all 15 `workflow_dispatch` A/B run IDs (plus any discarded infra-flake retries) across `W=1`, `W=2`, `W=4` × 5 interleaved rounds with strictly 1 full workflow run in flight at a time over the identical base SHA and 12-shard manifest, per-shard and slowest-leg `duration_s = completed_at - started_at` p50 and p90 (`v[max(0, ceil(q*n)-1)]`), `latency_s = completed_at - run.created_at`, `queue_wait_s`, serial baseline noise floor (`max - min` and `IQR`), raw-TSV 12/12 artifact completeness (exact parity with `GITHUB_EVENT_NAME=workflow_dispatch SCRIPTS_SHARD=k/12 --enumerate scripts`), and light-scoped `regenerate-shard-manifest.py --drift-report` outputs + computed `obs_max / bound_light` ratios. All disposable `ab-14131-*` remote branches are deleted (`git ls-remote --heads origin 'ab-14131-*'` returns empty).
- [ ] **AC5 — Zero new flaky suites & census budget preserved:** Any suite that fails ONLY in a parallel smoke or A/B arm (`W=2` or `W=4`) is root-caused and tagged in `scripts/lib/test-suite-lanes.sh` (`*` or shared token with run-ID citation), `bash scripts/workflow-consumer-suites.sh --census-check` remains green (`<= 142000 ms`), and the winning parallel arm completes all 5 × 12 = 60 shard legs with 0 parallel-only failures.
- [ ] **AC6 — Conditional `ci.yml` rollout & G2f parity:** If the winning fixed width `W*` passes all 4 CTO T1 rollout gates (slowest-leg `duration_s` p50 and p90 reduction strictly > serial `duration_s` spread AND >=15% p50 reduction; 0 parallel-only flakes across 60 legs; 12/12 artifact completeness with 0 `FAIL`/`KILLED`/`TRIPWIRE`/`skip=` rows AND light-scoped `--drift-report` emits 0 `PRICE_DRIFT_ROW light` and `obs_max / bound_light <= 1.30`), `.github/workflows/ci.yml`'s `test-scripts` step `env:` sets `SOLEUR_TEST_JOBS: "<W*>"` while keeping `run: bash scripts/test-all.sh scripts` verbatim (`bun test plugins/soleur/test/terraform-target-parity.test.ts` G2f green) and keeping `.github/workflows/main-health-monitor.yml` serial. If no parallel arm passes all 4 gates, `ci.yml` remains serial and the negative A/B result is recorded.
- [ ] **AC7 — Documentation, ADR amendment & follow-up tracking:** `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` records a compact `2026-12-15` summary linking `ab-measurements.md` and noting CTO T5's non-repricing policy; `ADR-238` carries its `## Amendment — 2026-12-15 (#14131)` section; a follow-up issue under epic `#11556` (labels `domain/engineering`, `meta/machinery`, `priority/p3-low`, `type/chore`, milestone `"Phase 4: Validate + Scale"`) is filed for comment-only `lock:test-all` cleanup in `_lane_derive`; and CI's required `test` check is green on PR `#14206`'s pushed head.

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO (`soleur:engineering:cto`) ruled on all five technical forks (T1–T5, persisted in `knowledge-base/project/specs/feat-one-shot-14131-parallel-test-scripts-shards/decision-challenges.md`):
- **T1:** 3-arm (`1, 2, 4`) × N=5 runs per arm; pin fixed integer `SOLEUR_TEST_JOBS: "<W*>"` in `ci.yml` (preferring `W=2` on p90 tie within noise) only if all 4 rollout gates pass.
- **T2:** Keep `scripts/lib/test-suite-lanes.sh` edits minimal (`python3 -I` fix + empirical flake tags); defer comment-only `lock:test-all` stripping to a follow-up issue under `#11556`.
- **T3:** Roll out to `ci.yml` only; keep `main-health-monitor.yml` serial as an independent nightly control.
- **T4:** Execute A/B via disposable per-arm temporary branches, interleaved rounds, strictly 1 full workflow run in flight at a time, then delete temporary branches.
- **T5:** Do not re-price `suite-durations.tsv` or `suite-shard-legs.tsv` inside `#14131`; gate on light-scoped `regenerate-shard-manifest.py --drift-report` directly over the 5 winning-arm artifact dirs.

No Marketing, Product, UX/UI (zero matches in `ui-surface-terms.md`), Legal, Sales, Finance, Operations, or Support domain implications.

## Test Scenarios

### Acceptance Tests (RED phase targets)

- **[unit]** Given a sandboxed `scripts/test-all.sh` with `CI=true`, `_pj_lock_held=0`, and `SOLEUR_TEST_JOBS` unset, when invoked, then it exits 0 and emits neither `[parallel] mode engaged` nor `serial fallback`.
- **[unit]** Given a sandboxed `scripts/test-all.sh` with `CI=true`, `_pj_lock_held=0`, and `SOLEUR_TEST_JOBS=2`, when invoked with independent timeline fixtures (`indA`, `indB`, `indC`), then it emits `[parallel] mode engaged — width=2`, at least two fixtures overlap in time, and all 3 verdicts render in registration order.
- **[unit]** Given a sandboxed `scripts/test-all.sh` with `CI=true`, `_pj_lock_held=0`, `SOLEUR_DISABLE_SESSION_STATE=1`, and `SOLEUR_TEST_JOBS=2`, when invoked, then it emits `serial fallback — reason=lock-not-held` and does not emit `[parallel] mode engaged`.
- **[unit]** Given a sandboxed `scripts/test-all.sh` with `CI=true`, `_pj_lock_held=0`, `SOLEUR_TEST_JOBS=2`, and exported `TEST_TIMING_LOG="$TMP/a12e-timing.tsv"`, when invoked with `envprobe` + `okfixture`, then `envprobe` records `TEST_TIMING_LOG=absent` (line 4) and `GIT_OPTIONAL_LOCKS=0` (line 5) in child env AND `$TMP/a12e-timing.tsv` contains valid numeric-ms rows for both `envprobe` and `okfixture`.
- **[unit]** Given `scripts/lib/test-suite-lanes.sh`, when `_lane_suite_file` is called with `python3 -I scripts/lint-cve-safe-status.py` or `python3 -I -B scripts/lint-cve-safe-status.py`, then it returns `scripts/lint-cve-safe-status.py`; when called with `python3 -c "pass"`, `python3 -W ignore scripts/foo.py`, or bare `python3 -m pytest`, it returns empty (failing closed to `*`).

### Regression Tests

- **[unit]** Given a sandboxed `scripts/test-all.sh` with `env -u CI`, `_pj_lock_held=0`, and `SOLEUR_TEST_JOBS=8`, when invoked, then existing A6 (`scripts/test-all-parallel-scheduler.test.sh:1189-1201`) and C1b (`scripts/test-all-parallel-contention.test.sh:181-196`) continue to emit `serial fallback — reason=lock-not-held` and never go wide.
- **[unit]** Given `export -n TEST_TIMING_LOG` placed at `scripts/test-all.sh:1485`, when `bash scripts/test-all-weight-drift.test.sh` runs, then all assertions including `C1`, `C4`, and `M6 export_leak` pass.
- **[unit]** Given `.github/workflows/ci.yml` after setting `SOLEUR_TEST_JOBS: "<W*>"` in `test-scripts` step `env:`, when `bun test plugins/soleur/test/terraform-target-parity.test.ts` runs, then G2f passes with `run: bash scripts/test-all.sh scripts` unchanged.
- **[integration]** Given `.github/workflows/ci.yml`, `scripts/test-all.sh`, and `scripts/lib/test-suite-lanes.sh`, when `bash plugins/soleur/test/scripts-shard-totality.test.sh`, `bash plugins/soleur/test/scripts-shard-manifest.test.sh`, `bash plugins/soleur/test/scripts-shard-runtime-coverage.test.sh`, `bash plugins/soleur/test/main-health-monitor-workflow.test.sh`, `bash scripts/test-all-parallel-contention.test.sh`, and `bash scripts/workflow-consumer-suites.sh --census-check` run, then all pass with zero regressions.

### Edge Cases

- **[unit]** Given `CI=true` and `SOLEUR_TEST_JOBS=99` on a 4-vCPU runner, when `_pj_resolve_run_mode` runs, then width clamps to `4` with `[parallel] NOTE: requested jobs=99 exceeds measured capacity 4 ... — clamped.`
- **[unit]** Given `CI=true` and `SOLEUR_TEST_JOBS=banana`, when `scripts/test-all.sh` runs, then it refuses with exit 2 before running any suite.
- **[unit]** Given `CI=true` and `SOLEUR_TEST_JOBS=1`, when `_pj_resolve_run_mode` runs (even on bash < 5.1), then it returns silent serial without emitting a `bash<5.1` fallback banner.
- **[integration]** Given Leg 12 (`plugins/soleur/test/apply-delivery-gap-follower.test.sh` with `xargs -P 8` beside `operator-script.test.sh`'s `timeout 1s`) or a `SIGINT`-testing suite (`tests/scripts/test-scratch-residue.sh` Leg 6) failing during the Phase 2 `W=4` smoke or A/B run, when tagged `*` in `scripts/lib/test-suite-lanes.sh` and checked with `--census-check`, then all 5 × 12 = 60 shard legs pass with zero flakes.

## Dependencies & Risks

- **Phase 2 wall-clock budget (~7.75h strictly sequential, ~5,525 runner-min)**: 15 strictly sequential `ci.yml` dispatches (36 active jobs each, 1 full run in flight per CTO T4) take ~6.5–9.5 hours. Mitigated by running the 1-run `W=4` pre-flight smoke (~25 min) first to avoid invalidating 5-run batches on a deterministic flake, and checkpointing every dispatch to `<scratch>/runs.tsv` so session compaction/resume never loses run IDs.
- **Bimodal GitHub Actions runner variance (`~1.41x–1.86x`, `p=0.33` slow-VM rate)**: Mitigated by N=5 replicates per arm in interleaved rounds (`1 -> 2 -> 4` × 5), evaluating Gate 1 on pure execution `duration_s = completed_at - started_at`, and recording `IQR` alongside `max - min` (if a single extreme VM outlier inflates serial `max - min > 500s`, note it transparently and evaluate extending N=5 -> N=7 rather than cherry-picking).
- **Hidden parallel-unsafe suites in the 856-suite `scripts` corpus (`xargs -P 8`, 1s sub-timeouts, `SIGINT=SIG_IGN`)**: Mitigated by exporting `GIT_OPTIONAL_LOCKS=0` in parallel mode, pre-flight `W=4` smoke, testing all 12 shards × 5 runs = 60 full legs per parallel arm before flipping `ci.yml`, and tagging any parallel-only flake into `scripts/lib/test-suite-lanes.sh` while guarding `workflow-consumer-suites.sh --census-check` (`20.2s` headroom).
- **Per-suite concurrent wall inflation in `suite-timings.tsv` tripping `watch-shard-balance-11564.sh` post-merge (asymmetric `LEG_OBSERVED` inflation at `W=4`)**: Mitigated by running light-scoped `regenerate-shard-manifest.py --drift-report` directly over the 5 winning-arm A/B artifact directories (`0 PRICE_DRIFT_ROW light` and `obs_max / bound_light <= 1.30`) and choosing `W=2` over `W=4` on p90 ties.
- **`oracle-review-required` gate (`scripts/ci-oracle-surface.txt:1,4`)**: Both `.github/workflows/ci.yml` and `scripts/test-all.sh` are on the oracle surface; PR `#14206` requires maintainer authorship/approval per existing repo policy.

## References & Research

- Issue `#14131`, Epic `#11556`, `#14041`, `#14042` (PR `#14157`), PR `#14184`, `#8231` (PR `#11282`), `#12013`, `#12231`, `#12728` (PR `#14034`), `#14136`
- ADRs: `ADR-133` (`:54-59, :109-125, :651-664`), `ADR-177`, `ADR-187`, `ADR-238` (`:90-91`), `ADR-240`, `ADR-242` (`:825-1318`), `ADR-262`, `ADR-276` (`:78-105`), `ADR-312`, `ADR-313`
- Runbook: `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`
- Key source files: `scripts/test-all.sh:256, 428-438, 1453-1485, 2004-2123, 2175-2672, 3344, 5042, 5652-5665`; `scripts/lib/test-suite-lanes.sh`; `scripts/lib/test-contention.sh:1310-1323`; `.github/workflows/ci.yml:37, 88-90, 1963-2205`; `.github/workflows/shard-balance-watch.yml`; `.github/workflows/wallclock-p90-watch.yml`; `scripts/regenerate-shard-manifest.py:370-391, 765-776, 1151-1171`; `scripts/watch-shard-balance-11564.sh:56, 103, 195-201`; `scripts/watch-wallclock-p90-11774.sh:502-504`; `scripts/workflow-consumer-suites.sh:83, 123, 426`; `plugins/soleur/test/terraform-target-parity.test.ts:12243-12245, 12323-12328`
