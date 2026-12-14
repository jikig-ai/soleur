# Tasks — feat-one-shot-14136-workflow-consumers-bound

Plan: `knowledge-base/project/plans/2026-12-14-chore-workflow-consumers-member-fits-default-bound-plan.md`
Rulings: `decision-challenges.md` (D1-D8, R1-R11, R1a, R1b). Issue #14136. Never touch PR #13857 or its worktree.

## 1. Setup

- [ ] 1.1 Merge `origin/main`; run `bash scripts/workflow-consumer-suites.sh --census-check` (about 45 s) and record the `census-budget` line under "baseline" in `acceptance.md`. Repeat after every later merge.
- [ ] 1.2 Capture S32, S32r and S43 goldens from `git show origin/main:scripts/workflow-consumer-suites.sh` run on their fixtures; freeze them as heredocs.

## 2. Tests first (RED)

- [ ] 2.1 `scripts/workflow-consumer-suites.test.sh`: `mk_repo` copies `scripts/lib/test-suite-lanes.sh`; stub helpers for token stubs, rendezvous, pid recording and slow-TERM; private TMPDIR per pool row.
- [ ] 2.2 Rows S32, S32r, S32p, S33, S34, S35, S36, S38, S40, S40b, S41, S42, S43, S44 (plan Phase 1 table). Observe each RED on today's selector; quote the outputs for the PR body.
- [ ] 2.3 Mutation rows M1-M17 (single table); M14 and M18 are covered by existing S15m and arm 28 K-mut.
- [ ] 2.4 `scripts/pre-push-ratchet-lane.test.sh`: `a28_infra` copies the lanes lib; K-a and K-b assert `pool jobs=`; new retain-on-PASS row (PASS `workflow-consumers` retained, other PASS member not).

## 3. Implementation

- [ ] 3.1 `scripts/workflow-consumer-suites.sh`: `--jobs N` (default 4, no clamp); source the lanes lib or `blocked lanes-lib-missing`; move `skip_reason()` up; `row_cost_ms`, `row_class`, `assign_pool` (least-loaded in selection order, R1 admission only when J>1).
- [ ] 3.2 Selection print: `dropped ... reason=cost` lines, counted in `truncated`, excluded from `selected=` (J>1 only).
- [ ] 3.3 `--census-check`: `census-wall ms= jobs=4 limit_ms=270000` and `census-wall-over-budget` exit 2; `census-budget` line byte-identical.
- [ ] 3.4 `--run`: J==1 today's loop plus `done:`; J>1 pool with `pool`/`assign`/`running:`/`done:`/`drain` lines, `& sp=$!; wait $sp` with forwarding TERM traps, `trap - INT QUIT`, rc temp+mv, verdict walk over ORDERED (`^0$` only), parent TERM trap printing `killed ...` and waiting on all workers; keep `(( run )) || exit 0` verbatim.
- [ ] 3.5 `scripts/pre-push-ratchet-lane.sh`: R8 retain-on-PASS line in `tally_member`.
- [ ] 3.6 `plugins/soleur/skills/ship/references/ready-run-wait.md`: `census-wall-over-budget` remedy, `reason=cost`, log retained on PASS.
- [ ] 3.7 Run the affected gates: `bash scripts/workflow-consumer-suites.test.sh`, `bash scripts/pre-push-ratchet-lane.test.sh` (long; run detached with an RC file), `bash plugins/soleur/test/c4-count-parity.test.sh`; then CI's required `test` check on the pushed head.

## 4. Acceptance (Phase 4)

- [ ] 4.1 Write `drive.sh` and `acceptance-run.sh` to the scratchpad (plan Phase 4); launch once with `nohup`, wait with one Monitor until-loop on `drive.done`. A1, A2 `reusable-release.yml`; A3 `ci.yml`; sequential. Each about 15-25 min.
- [ ] 4.2 Per run, compute member-window load (between the `pool` and `drain` epochs), chain slowdown (worker-0 `done:` lines vs CI ms) and overall slowdown; fill `acceptance.md`. Void runs above 1.25 x cores are re-run.
- [ ] 4.3 If chain slowdown is above 3 on any valid run: lower `CENSUS_WALL_MS` to floor((900-90)/s) x 1000, re-run `--census-check`, apply the F4f'/R11 remedy if needed (never raise a bound), re-run A1-A3.
- [ ] 4.4 Confirm no `wcm-accept` worktree or branch remains.

## 5. Docs and receipts

- [ ] 5.1 ADR-242 `amended_by` row and `## Amendment — 2026-12-14 (#14136)` section (link decision-challenges.md; record the final `CENSUS_WALL_MS`, derivation, run ids).
- [ ] 5.2 File the token-audit follow-up issue (reasoned `lane_declare` audit of false `lock:test-all`, `ci-push-dedupe.test.sh` first) before ship; write its number into `## Deferrals`.
- [ ] 5.3 Comment on #14072 naming SIMP-E2/ARCH-E5/CQ-E1 as folded; PR body: `Closes #14136`, `Ref #14072`, `Ref #<follow-up>`.
