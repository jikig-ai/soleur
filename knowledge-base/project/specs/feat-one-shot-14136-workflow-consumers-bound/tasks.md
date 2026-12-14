# Tasks — feat-one-shot-14136-workflow-consumers-bound

Plan: `knowledge-base/project/plans/2026-12-14-chore-workflow-consumers-member-fits-default-bound-plan.md`
Rulings: `decision-challenges.md` (D1-D8, R1-R11, R1a, R1b, DP1-DP4). Issue #14136. Never touch PR #13857 or its worktree.

## 1. Setup

- [x] 1.1 Merge `origin/main`; run `bash scripts/workflow-consumer-suites.sh --census-check` (about 45 s) and record the `census-budget` line under "baseline" in `acceptance.md`. Repeat after every later merge.
- [x] 1.2 Capture S32, S32r and S43 goldens by running `git show origin/main:scripts/workflow-consumer-suites.sh` on their fixtures with `--run` and no `--jobs`; freeze them as heredocs; re-run once to confirm byte-identical output (instrument check).

## 2. Tests first (RED)

- [x] 2.1 `scripts/workflow-consumer-suites.test.sh` harness: `mk_repo` copies `scripts/lib/test-suite-lanes.sh`; stub helpers for token stubs, event-log holds (`met` = partner started and not ended), pid recording with a cmdline token, TERM-trap `release` holds; private TMPDIR per pool row; port `a28_survivors`/`a28_reap`; `smrow` takes N old/new pairs; raise `FLOOR=94` to the new count.
- [x] 2.2 Rows (plan Phase 1 table): amended S12 (`--jobs 1` + pool `assign` ordering), S32, S32r, S32p, S33, S34 (control + injection arm), S35p, S35s, S36 (star first), S38, S40p, S40s (event-fired `kill -ALRM` under `timeout -k 10 120`, 3 free + 1 token stub), S40b (no timeout wrapper, release holds), S41, S42, S42b, S43, S44.
- [x] 2.3 Rewrite L4 (DP2): run 1 at default width with the selected-or-`reason=cost` assertion for main-health-monitor-workflow; run 2 (TD-7, cap 200) pinned to `--jobs 1` with its reason.
- [x] 2.4 Mutation rows PM1-PM17 and PM19 (PM14, PM18 covered by existing S15m and arm 28 K-mut); PM15-PM17 under `scripts/soleur-sandbox.sh run-isolated` where available; never mutate the `kill` operand line.
- [ ] 2.5 Record in the PR body which clause each row fails today (usage-only: S32, S32r, S43, S35s, S40s; wording-only: S41, S33; regression guards: S40p, S40b).
- [x] 2.6 `scripts/pre-push-ratchet-lane.test.sh`: `a28_infra` copies the lanes lib; K-a asserts `pool jobs=` (K-b unchanged); new retain-on-PASS row.

## 3. Implementation

- [x] 3.1 `scripts/workflow-consumer-suites.sh`: `--jobs N` (default 4, no clamp); source the lanes lib or `blocked lanes-lib-missing`; move `skip_reason()` up; `row_cost_ms`, `row_class`, `assign_pool` (least-loaded; admission only when J>1, walking census in ORDERED then named rows in `TAKE_SEQ` take order, DP3).
- [x] 3.2 Selection print (before `(( run )) || exit 0`, so selection-only runs show admission, DP4): `dropped ... reason=cost` lines, counted in `truncated`, excluded from `selected=`; printed `suite=` order unchanged.
- [x] 3.3 `--census-check`: `census-wall ms= jobs=4 limit_ms=270000` and `census-wall-over-budget` exit 2; `census-budget` line byte-identical.
- [x] 3.4 `--run`: J==1 today's loop plus `done:`; J>1 pool with `pool`/`assign`/`running:`/`done:`/`drain` lines, `& sp=$!; wait $sp` with forwarding TERM traps, `trap - INT QUIT`, rc temp+mv, verdict walk over ORDERED (`^0$` only), parent TERM trap printing `killed ...`, signalling only pids matching `^[1-9][0-9]+$`, and waiting on all workers; keep `(( run )) || exit 0` verbatim.
- [x] 3.5 `scripts/pre-push-ratchet-lane.sh`: R8 retain-on-PASS line in `tally_member`.
- [x] 3.6 `plugins/soleur/skills/ship/references/ready-run-wait.md`: `census-wall-over-budget` remedy, `reason=cost`, log retained on PASS.
- [x] 3.7 DP1: measure `bash scripts/workflow-consumer-suites.test.sh` wall at the final head (detached, about 5-8 min); set `scripts/suite-durations.tsv` row `scripts/workflow-consumer-suites<TAB><ms><TAB>estimate`; correct the census exclude reason text; run `plugins/soleur/test/regenerate-shard-manifest.test.sh`, `plugins/soleur/test/scripts-shard-manifest.test.sh`, `scripts/test-all-corpus-weight-budget.test.sh` (stop and re-rule if any rejects the estimate row).
- [x] 3.8 Run the affected gates: `bash scripts/workflow-consumer-suites.test.sh` (about 5-8 min after the new rows), `bash scripts/pre-push-ratchet-lane.test.sh` (long; detached with an RC file), `bash plugins/soleur/test/c4-count-parity.test.sh`, `--census-check`; then CI's required `test` check on the pushed head.

## 4. Acceptance (Phase 4)

- [x] 4.1 Write `drive.sh` and `acceptance-run.sh` to the scratchpad (plan Phase 4); launch once with `nohup`, wait with one Monitor until-loop on `drive.done`. A1, A2 `reusable-release.yml`; A3 `ci.yml`; sequential. Each about 15-25 min.
- [x] 4.2 Per run, compute member-window load (between the `pool` and `drain` epochs), chain slowdown (worker-0 `done:` lines vs CI ms) and overall slowdown; fill `acceptance.md`. Void runs above 1.25 x cores are re-run.
- [x] 4.3 If chain slowdown is above 3 on any valid run: lower `CENSUS_WALL_MS` to floor((900-90)/s) x 1000, re-run `--census-check`, apply the F4f'/R11 remedy if needed (never raise a bound), re-run A1-A3.
- [x] 4.4 After the final `CENSUS_WALL_MS`: record the L4 replay (selection only, cap 12, default width, about 140 s, detached) in `acceptance.md` and the PR body.
- [x] 4.5 Confirm no `wcm-accept` worktree or branch remains.

## 5. Docs and receipts

- [x] 5.1 ADR-242 `amended_by` row and `## Amendment — 2026-12-14 (#14136)` section (link decision-challenges.md; record the final `CENSUS_WALL_MS`, derivation, run ids, and the estimate duration row with its reason).
- [x] 5.2 File the token-audit follow-up issue before ship, naming `scripts/ci-push-dedupe.test.sh`, `plugins/soleur/test/main-health-monitor-workflow.test.sh` (lines 47, 1074) and `scripts/workflow-consumer-suites.test.sh`; post the L4 replay on it if it cost-drops main-health-monitor-workflow; write its number into `## Deferrals`.
- [x] 5.3 Comment on #14072 naming SIMP-E2/ARCH-E5/CQ-E1 as folded; PR body: `Closes #14136`, `Ref #14072`, `Ref #<follow-up>`.
