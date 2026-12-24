---
title: "ci: run test-scripts legs two suites at a time (SOLEUR_TEST_JOBS=2) after a gated A/B (PR-B of #14252)"
date: 2026-12-23
slug: ci-flip-test-jobs-2-after-ab
branch: feat-one-shot-14252-pr-b-test-jobs-2
issue: 14252
refs: [14252, 11556, 14663, 14581, 14478, 14545]
type: chore
lane: cross-domain
brand_survival_threshold: none
requires_cpo_signoff: false
---

# ci: run test-scripts legs two suites at a time after a gated A/B (PR-B of #14252)

## Enhancement Summary

**Deepened on:** 2026-12-23
**Agents used:** CTO (two rounds of rulings), spec-flow-analyzer, architecture-strategist, code-simplicity-reviewer. A full agent sweep was not run: the change is one env line plus a reversible probe.

### Key improvements

1. Gate 3 uses a statistic that false-fails 2.3% of the time instead of 23%, changed before any W=2 data exists.
2. Every way the series can stop now has one defined outcome, with at most one restart.
3. The probe treats a leg hung to the 60 min limit as red, reads label tables of runs that never reached main, and traces a red leg that later went green.
4. A/B runs are identified by dispatch time and novelty, because the newest-run lookup can return the arm's previous run.

## Attempt 2 (2026-12-24)

Series 2 failed gate 2 on `scratch-residue`. That flake is fixed on main (#14627), so the owner asked for a new attempt from the start: PR #14663, series 3, no old number reused. **Where this section and the text below differ, this section applies** (rulings P14 to P19 in `decision-challenges.md`).

- **PR.** Every mention of #14581 as the PR to merge, close or watch means #14663. The probe and its test name #14663.
- **Before the smoke.** Main is merged. The cause of #13380 is fixed: PR #14664, with the same commit on this branch, so both arms contain it and the series does not wait for that PR.
- **Flake table.** `scratch-residue` and `cf-token-scope` are out, because their causes are fixed: a red in either is an untabled red. `plugins/soleur/scripts/delegation-verify.test.sh` (#14665) is in: red in serial run 51465446860. The other six rows stay.
- **Smoke.** A red in `scratch-residue` or `cf-token-scope` stops the attempt for diagnosis. It may not be lane-tagged and smoked again.
- **P11 is narrower.** A change on main may supersede a PASS or an unfinished series, never a FAIL or a gate that is already unreachable.
- **A gate FAIL is final.** The flip is dropped, and fixing another flake does not earn a third attempt. Only a material change to the width-2 design (scheduler, lanes, leg topology or runner size), under a new plan that starts at 8 pairs, can reopen it.
- **NO VERDICT** allows P10's one restart (series 4). A second one ends the flip on the same terms.
- **Already done.** The old probe's deletion shipped in #14615, so no verdict ships it again.
- **Report** every series on #14252, including the series 2 FAIL.

### Series 4 (the one restart, rulings P20 to P23)

Series 3 ended as NO VERDICT: `tests/scripts/scratch-session` T4g (#13568) went red in its first W=1 run and was not in the flake table.

- **Fresh start.** Retry budgets and caps start at zero and no run carries over. Gates, pair order and `ab_gates.py` are unchanged. A second NO VERDICT ends the flip.
- **Before the smoke.** Main is merged once more, and the T4g fix (PR #14670, reviewed before the smoke) is on this branch, so both arms contain it.
- **Flake table.** `scratch-session`, `scratch-residue` and `cf-token-scope` stay out. A red in `scratch-residue` is declared `other`, whatever its signature.
- **Smoke.** The rule that a red stops the attempt for diagnosis now also covers `scratch-session`. This is the only rule that changes, and it is stricter.
- **W=1 arm.** `ab-14252-w1` is deleted and rebuilt from the new frozen SHA after a green smoke.

## Overview

PR-B sets `SOLEUR_TEST_JOBS: "2"` on ci.yml's `test-scripts` runner step, so each of the 12 legs runs two suites at a time. It merges only if a W=1 vs W=2 series, run on the frozen PR head under rules fixed in this plan, passes all four gates. If any gate fails, PR-B is not merged and the gate table goes on #14252.

The PR also ships the probe that checks the first five parallel merge_group runs after the merge (AC4), deletes the finished precondition probe, and records the verdict in ADR-238 and the runbooks.

The precondition is met: #14545 closed on 2026-12-23 with exit 0. The PR body uses `Ref #14252` and `Ref #11556`, because AC4 can only pass after five post-merge runs.

## Research Insights

### Premise validation (2026-12-23)

- #14252 is open, #14545 is closed, #14577 is closed unmerged, #11556 is open. The collision check found no PR for #14252 other than this branch's #14581.
- `test-scripts` in ci.yml has 12 legs and a 60 min timeout. The runner step is `Run scripts-side tests (bash + python3 + bun)`, with `GITHUB_TOKEN` and `TEST_TIMING_LOG` in `env:`. Artifacts are `suite-timings-scripts-<0..11>`, kept 14 days, uploaded with `always()`.
- The `workflow_dispatch` trigger of ci.yml takes no inputs, so the arm must be chosen by branch, not by a parameter.
- `scripts/test-all.sh` writes failed suites to the timing file as `<label> <ms> FAIL` (also `KILLED`, `TRIPWIRE`, `skip=<reason>`). Both red merge_group legs found in the sample carry such a row, so a red leg's suite can be read from its artifact.

### Measured noise that set the gates

Population: 26 green serial merge_group runs since 2026-12-21T15:30Z, plus the live artifacts of the December A/B (#14131). "Same config" means two disjoint random 5-run serial windows, so any difference is noise. The splits share runs and are not independent.

| Quantity | Value |
|---|---|
| Slowest-leg `duration_s` | 1929 to 2867, median 2292 |
| Q2 ratio, newest 5 runs | 1.511 (1.468 on 2026-12-21) |
| Q2 ratio delta, same config | sd 0.134, above 0.10 in 23% of draws |
| Per-run mean ratio delta, same config | sd 0.073, above 0.15 in 2.3% of draws |
| December arms, per-run mean ratio, W=1 / W=2 / W=4 | 1.385 / 1.397 / 1.850 |
| New `PRICE_DRIFT_ROW`, same config | 0 in 4000 draws |
| Red `test-scripts` leg, serial | 2 of 28 full runs |
| Gate 1 at n=5, true cut 20% | PASS .65, INCONCLUSIVE .26, FAIL .10 |
| Red `test-scripts` leg, last 300 merge_group runs | 15 runs, about 5% |
| Gate 1 at n=5, true cut 25% | PASS .80, INCONCLUSIVE .18, FAIL .01 |

This is why P1 replaced the Q2 statistic before any W=2 run exists.

The label check that Gate 4 and the probe use held on all 26 green runs: the labels with a row in the 12 artifacts equal the labels tabled in that run's own head `scripts/suite-shard-legs.tsv`, and every file ends with `__run_boundary_end__`.

### Property list

1. A `test-scripts` leg runs two suites at a time, and the slowest leg gets at least 15% faster.
2. Parallelism adds no red leg and does not worsen shard balance beyond noise.
3. The decision to merge follows rules fixed before the data.
4. After the merge, a machine compares the first five parallel merge_group runs with the serial baseline, and missing evidence never reads as a pass.
5. Shard prices keep coming only from serial runs (already delivered by PR-A).

### Cut list

- A `workflow_dispatch` width input on ci.yml: property 3 is met by a throwaway branch, and an input would add a second way to set the width.
- A registered suite asserting the flip line: it would turn the W=1 arm red.
- A detector for deleted Actions runs: P3 (iii) accepts the gap and prints `run_number`.
- A second copy of the ratio formula in the A/B evaluator: the probe's `--measure` mode serves both.
- Probe code that opens a PR or an issue: the sweeper token has `contents: read` (P6).

### Learnings applied

- `2026-12-16-ci-parallel-shards-env-allowlist-sigpipe-and-bimodal-leg8.md`: check flake issues before blaming a leg, cap retries, log every discarded run, and look at per-leg values when slow VMs land unevenly.
- `2026-10-01-a-followthrough-probe-s-earliest-gate-was-also-its-deadline.md`: the probe owns its clock, and the stub `gh` accepts exact argv only.
- `2026-10-24-retiring-probes-...` and `2026-10-12-retiring-a-probe-by-file-list-...`: a retirement also covers live GitHub directives, derived rows and prose claims. No closed `follow-through` issue from the last 14 days names the deleted script. #14543 (open, no directive) lists hardening items for it that the deletion makes moot.
- `2026-12-01-a-reversible-follow-through-probe-got-a-full-guard-review.md`: the probe's worst outcome is a wrong issue close, undone by a reopen. Keep its contract small and size the review to match.

No external research: the work uses only repo mechanisms with direct precedents. The registry overlap search was skipped because this is repo-internal CI configuration.

## Research Reconciliation — Spec vs. Codebase

| Claim | Reality | Plan response |
|---|---|---|
| Q2: compare window ratios with a 0.10 bound | 23% false FAIL on serial data | P1: per-run mean ratio, bound 0.15 |
| S5: baseline is the newest 5 runs, 1.468 and 2,258 s | Newest 5 now read 1.511 and 2332 s | P2: all qualifying serial runs since 2026-12-21T15:30Z, computed at ready time |
| Q7: FAIL prepares a revert PR and files an issue | The sweeper token cannot push | P6: the FAIL comment prints a flip-only remedy |
| Issue AC1: `obs_max / BOUND_PERFECT <= 1.30` | The serial tree itself reads about 1.4 to 1.5 | Gate 3 is a difference between arms; the absolute target stays with #14478 and the weekly watch |
| Regen's `list_run_jobs` can list a run's legs | It reads the latest attempt only | The probe reads jobs with `filter=all` |
| Artifact names are unique per run | A re-run can list a name twice | Count distinct names, keep the highest id per name |
| Runbook #12780 recipe prices one row from merge_group runs | Those become W=2 after the flip and regen refuses them | Point the recipe at `main-health-monitor.yml` |

## A/B Protocol (work phase; nothing here runs during planning)

### Fixed before the first dispatch

- **Arms.** W=2 is the frozen PR head on `feat-one-shot-14252-pr-b-test-jobs-2`. W=1 is `ab-14252-w1`: the frozen head plus one commit that deletes only the `SOLEUR_TEST_JOBS` env line.
- **Frozen rules.** The flake table in the probe, the evaluator `ab_gates.py` and this section are committed before the smoke, so the frozen SHA pins them. Record that SHA in `ab-measurements.md` after the green smoke.
- **Flake table** (suite to issue), frozen with the head. Confirmed red in a serial `test-scripts` leg:
  - `scripts/content-publisher` #14572
  - `tests/scripts/keyward-enroll-readback` #14559
  - `tests/scripts/scratch-residue` #13330
  - `plugins/soleur/test/review-seat-guard-hook.test.sh` #13964
  - `scripts/test-contention` #12254
- **Table work before the freeze.** Check from their issues whether cf-token-scope #13380 and hold-gate-eval #13508 qualify. `scripts/test-all-killed-classification` (run 49030354272) and `plugins/soleur/skills/mastra/test/privacy-check.test.sh` (run 48522972247) each went red once in a serial run. Search for an open issue, and file one for each that has none, so it can be tabled. Re-check that every tabled issue is still open.
- **Order.** Smoke, then pairs `W1 W2 | W1 W2 | W1 W2 | W1 W2 | W1 W2`. One full ci.yml run in flight from this series at a time.
- **No dispatch from 22:45 to 00:05 UTC**, because two open flakes go red across midnight.
- **No push to the PR branch** from the freeze until the last run finishes. Commit records locally.

### Commands

```bash
REPO=jikig-ai/soleur
BR=feat-one-shot-14252-pr-b-test-jobs-2
ROOT=/data/git-repositories/jikig-ai/soleur
FROZEN=$(git rev-parse "origin/$BR")   # once, after the green smoke; from then on read it from the ledger

# W=1 arm, once, after the smoke is green and the head is frozen
git -C "$ROOT" worktree add "$ROOT/.worktrees/ab-14252-w1" -b ab-14252-w1 "$FROZEN"
sed -i '/^          SOLEUR_TEST_JOBS: "2"$/d' "$ROOT/.worktrees/ab-14252-w1/.github/workflows/ci.yml"
git -C "$ROOT/.worktrees/ab-14252-w1" diff --numstat     # must print: 0  1  .github/workflows/ci.yml
# commit, run the prepush secret scan (continue on 0 or 43), then push the branch

# one run (REF is $BR or ab-14252-w1)
T0=$(date -u +%Y-%m-%dT%H:%M:%SZ)
gh workflow run ci.yml -R "$REPO" --ref "$REF"
gh run list -R "$REPO" --workflow ci.yml --branch "$REF" --event workflow_dispatch -L 5 \
  --json databaseId,headSha,createdAt,status
# Poll until a run appears with createdAt >= T0, an id not in the ledger, and headSha = the arm's SHA.
# Write its ledger row now, before waiting. Watch the id with the Monitor tool; re-arm at each 30 min expiry.
gh run view <id> -R "$REPO" --json status,conclusion

# after the last run, or once the series is stopped
git -C "$ROOT" worktree remove "$ROOT/.worktrees/ab-14252-w1"
git -C "$ROOT" branch -D ab-14252-w1
git -C "$ROOT" push origin --delete ab-14252-w1
```

The ledger row in `ab-measurements.md` is written at dispatch (arm, pair, id, SHA) and completed when the run ends (slowest leg, ratio, red legs, merge_group runs active at the time). Download the run's 12 light artifacts and its jobs JSON to the scratchpad, then commit locally.

**Resuming after a lost session.** List the `workflow_dispatch` runs of both branches, match them to the ledger by id and `headSha`, add any run the ledger lacks, and finish the one in flight before dispatching the next. A run is never dropped because its result is already visible.

### Smoke (Q8, not counted)

One W=2 dispatch on the PR head. If a suite goes red under W=2 only, tag it in `scripts/lib/test-suite-lanes.sh`, push, and smoke again. Freeze the head once a smoke has 12 green legs. If three smokes in a row are red, stop and send the evidence to the CTO.

### Failures and retries (Q3, P8)

| Event | Action |
|---|---|
| Leg red before its test step starts, either arm | Re-dispatch that run. Cap 2 per series, logged separately |
| Runner lost while the test step runs, W=2 | Gate 2 FAIL |
| Runner lost while the test step runs, W=1 | Re-dispatch, counted in the cap of 2 above |
| Any W=2 leg `cancelled`, unless the series cancelled the run and logged that first | Counts as red |
| Leg red in a suite from the frozen table, either arm | Fresh dispatch next, replacing only that run. Cap 1 per run, 2 in total, also at n=8 |
| Same suite red twice in the W=2 arm | Gate 2 FAIL, even if tabled |
| W=2 leg red in any other suite | Gate 2 FAIL |
| W=1 leg red in any other suite | Stop: NO VERDICT |
| Next red would need a retry beyond a cap, W=1 | Stop: NO VERDICT |
| Next red would need a retry beyond a cap, W=2 | Stop: gate FAIL if a W=2 red already used a retry, otherwise NO VERDICT |
| Third pre-step or W=1 runner-loss failure | Stop: NO VERDICT |
| Any stop where the finished pairs already make a gate unreachable | Gate FAIL, not NO VERDICT |

A leg is red when it concludes `failure` or `timed_out`, or `cancelled` after running at least the job's `timeout-minutes` minus 60 s. A retry is never `gh run rerun`. A discarded run's timings are not used, but the run is logged.

**One restart (P10).** After a NO VERDICT, one new full series is allowed, with a fresh smoke and no run carried over, and only once the cause is fixed or has its own open issue and table row. A second NO VERDICT ends PR-B under this plan. A gate FAIL never allows a restart.

### Gates

| Gate | PASS |
|---|---|
| 1 Speed (R2) | `r_i = (S1_i - S2_i) / S1_i`, S = largest `test-scripts` leg `duration_s`, m = nearest-rank median of r, k = count of `r_i > 0`. n=5: `m >= 0.15` and `k = 5`. If not PASS but `m >= 0.10` and `k >= 4`, add exactly 3 more pairs, once. n=8: `m >= 0.15` and `k >= 7`. Anything else fails |
| 2 Reliability (Q3, P8) | No red W=2 `test-scripts` leg beyond the retry rules above |
| 3 Balance (P1, R3) | mean per-run ratio of W=2 minus that of W=1 `<= 0.15`, and no `PRICE_DRIFT_ROW` label in the W=2 window that is absent from the W=1 window, both against the frozen head's tables |
| 4 Completeness | Every kept run: 12 distinct artifacts, labels equal to the head's table, start and end rows present, no `FAIL`, `KILLED`, `TRIPWIRE` or `skip=` row, every start row stamped with its arm's width |

At n=8, Gates 2 to 4 cover all 8 pairs. The old Q2 ratio is printed as information and never gates.

### Re-measurement rule (R4, fixed now)

Judged against the frozen head. The merge queue's final rebase voids nothing.

Merge main only for a real conflict. A change that arrives from main falls under the rebase row, whichever files it touches, with two exceptions (P11): the first two rows below and any `SCRIPTS_SHARD` handling apply as written, and both arms re-run if a label present in both the frozen and the merged `suite-shard-legs.tsv` changed leg. After any re-run on a new head, rebuild `ab-14252-w1` from it before the next W=1 run.

| Change after the freeze | Re-run |
|---|---|
| `scripts/lib/test-suite-lanes.sh` or scheduler or run-mode code in `scripts/test-all.sh` | The 5-run W=2 arm |
| ci.yml `test-scripts` job (other than the flip line) or `test-scripts-heavy` | Both arms |
| Shard manifest or leg assignment changed by PR-B itself, or `SCRIPTS_SHARD` handling | Both arms |
| One suite file | One W=2 smoke with that suite's leg green, plus 3 repeats of that leg if its lane tokens change |
| A rebase that changes the registered set | One W=2 smoke, and Gate 4's label count restarts. A red in it is handled like any W=2 red, except in a suite main added or changed after the freeze: fix or lane-tag it once, then one green smoke plus 3 repeats of that leg |
| `scripts/regenerate-shard-manifest.py` or drift-report code | Recompute Gate 3 from stored artifacts (both arms if expired) |
| Probe, ADR, runbook or knowledge-base text | Nothing |

### Expected wall time

Measured walls: serial merge_group 34 to 58 min, median 40 (n=26). December dispatches: W=1 34 to 50 min, median 39 (n=6); W=2 26 to 60 min, median 32 (n=9).

| Part | Median | Slow case |
|---|---|---|
| Smoke | 32 min | 60 min |
| 5 pairs, one run at a time | 5 x (40 + 32) = 6 h | 5 x (58 + 60) = 9 h 50 |
| **Base series** | **about 6.5 h** | **about 11 h** |
| 3 extra pairs if Gate 1 is inconclusive | 3 h 36 | 5 h 54 |
| Each retry or repeated smoke | 32 to 40 min | 60 min |

Add up to 80 min if the series meets the 22:45 to 00:05 UTC gap. A restart after a NO VERDICT costs the base series again. The December medians come from a smaller suite set, so the W=2 figure may be low.

### Verdict

- **All four gates PASS:** keep the flip, compute the baseline, enroll the probe, mark the PR ready.
- **Any gate FAIL, or NO VERDICT with no restart left:** PR-B is not merged. Post the gate table and run ledger on #14252, which stays open. Close #14581, delete `ab-14252-w1`, and ship the precondition-probe deletion as its own small PR.

## Implementation Phases

### Phase 1 — Probe, tests first

1. Write `scripts/followthroughs/w2-rollout-drift-14252.test.sh` from the Guard Contract rows and see it fail.
2. Write `scripts/followthroughs/w2-rollout-drift-14252.sh`, reusing the sibling probe's skeleton (xtrace refusal, exact-argv `gh` calls, exception hook to exit 3, 240 s deadline, four parallel downloads).

**Verdict mode** (no arguments, run by the sweeper):

1. A missing `GH_TOKEN` exits 3, so a directive without `secrets=GH_TOKEN` is not mistaken for NOT YET. Read `merged_at` of PR #14581. Not merged exits 2. Empty baseline constants exit 3.
2. List `merge_group` runs of ci.yml created after `merged_at`, all pages, oldest first.
3. Walk them until the 5th run whose 12 legs are green in the latest attempt. Pass over runs with no `test-scripts` legs, and cancelled runs. A run that has not completed stops the walk, and the window counts as unfilled.
4. Count red legs over all attempts of every run walked, cancelled ones included. Red is defined as in the A/B protocol, with `timeout-minutes` read from ci.yml. A leg cancelled at the limit is always untraced. A leg whose test step never started is printed, not counted.
5. Per run, take the highest unexpired artifact id for each distinct name for timings, stamps and completeness, then check the files with the Gate 4 rule. Read the run's label table through the contents API at its head SHA, because a run dropped from the queue by another job never reaches main. Only the pinned baseline tables come from `git show`. To trace a red leg, read the artifact created during the red attempt. If it is gone or has no `FAIL` row, the leg is untraced.
6. Judge the clauses:
   - (a) no `PRICE_DRIFT_ROW` label absent from the baseline's list, taken from regen's own `--drift-report`
   - (b) mean per-run ratio `<=` baseline mean + 0.15
   - (c) slowest-leg p50 `<= 0.85 x` baseline p50
   - (d) at most one red leg, and it traces to the frozen table with its issue open when the leg failed

An unmerged PR exits 2 before anything else is read. After that:

| Exit | When (checked in this order) |
|---|---|
| 3 | API, download or `git show` failure, unreadable label table, deadline, uncaught exception, empty baseline. From day 10 after the merge these exit 5, so they cannot repeat silently |
| 1 | A clause fails, one untraced red leg, or two red legs (at once, without waiting for 5 runs) |
| 5 | Lost evidence, a run not stamped `jobs=2`, or the window unfilled 10 days after the merge |
| 2 | Fewer than 5 green runs so far |
| 0 | All clauses pass on 5 complete runs |

Output order: clause table, information lines (newest-5 baseline figures, whether `suite-shard-legs.tsv` changed since the pin), then the verdict line, each run id with its `run_number`, and for exit 1 or 5 the remedy. The verdict block comes last, because the sweeper keeps only the last 4000 bytes. No line starts with `+`, because the sweeper drops such lines.

The printed remedy has two endings. If parallelism is the cause: a PR that deletes the `SOLEUR_TEST_JOBS` line only, never a revert of the whole PR-B commit, then the outcome on #14252. If it is not: the evidence and the results of clauses (a) to (c) on #14252. Both end by removing the `follow-through` label, and the second then closes the issue; closing it with the label on would reopen it. A single untraced red leg prints "triage first" ahead of both.

**Measure mode** (`--measure --width <n> <run-id>...`): prints per-run ratio, mean, slowest-leg p50, stamps and `PRICE_DRIFT_ROW` labels. It uses the same evidence loader, exits 5 on incomplete evidence or a wrong stamp, and never prints a verdict. The A/B evaluator and the baseline step both use it, so `ab_gates.py` holds only gate arithmetic. Leg count and artifact listing are imported from regen.

The probe exports `GH_REPO` itself, because the sweeper forwards only the names in `secrets=`. Both new files are mode 100755.

### Phase 2 — Registration and retirement (before the smoke, P7)

1. Delete the precondition probe: script, test, `run_suite` line, affected-paths array, census row.
2. Register the new suite: `run_suite "scripts/w2-rollout-drift-14252"`, an affected-paths array (probe, test, `scripts/regenerate-shard-manifest.py`, `.github/workflows/ci.yml`, `scripts/lib/test-affected-paths.sh`), and a census row only if the check asks for one. It must be an `exclude` row with a `named-file:` reason, because a `census` row does not fit the remaining budget.
3. Run `python3 scripts/regenerate-shard-manifest.py --incremental --write`. The diff of both TSVs must be one row removed and one added. Hand-revert any other row.
4. Run `scripts/test-affected-kb-consumers.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh` and the census check. Add a baseline row only if one of them asks.
5. Reword the three comments that name the "precondition probe" in `scripts/regenerate-shard-manifest.py` (two) and `plugins/soleur/test/regenerate-shard-manifest.test.sh` (one).

### Phase 3 — Flip, evaluator, documents

1. ci.yml: add `SOLEUR_TEST_JOBS: "2"` to the runner step's `env:`, with nothing after it on the line. A fixed integer, never `auto`, never on `run:`. In the same commit, correct the job comment that says legs are packed from the last green runs' artifacts: after the freeze, any edit to this job re-runs both arms. Leave `test-scripts-heavy` and `main-health-monitor.yml` unchanged.
2. Write `ab_gates.py` in the spec directory. Check its ratio on the December artifacts, which expire from 2026-12-29 and carry no width stamp, so in ratio-only mode: it must print 1.385, 1.397 and 1.850 for the W=1, W=2 and W=4 arms. Paste the output in `ab-measurements.md`.
3. Create `ab-measurements.md` with the frozen rules, the flake table and an empty ledger.
4. Run the affected gate. An out-of-memory kill is no verdict. Push after the secret scan.

### Phase 4 — Smoke, freeze, series

Follow the A/B protocol. Fill the ledger after each run.

### Phase 5 — Verdict and ready

1. Run `ab_gates.py`, write the gate table to `ab-measurements.md`, delete the W=1 branch and worktree.
2. On FAIL, or NO VERDICT with no restart left, follow the verdict rule and stop.
3. On PASS, list the serial merge_group runs since 2026-12-21T15:30Z, run `--measure`, and write run ids, mean ratio, p50, pinned SHA (head of the newest baseline run that is an ancestor of main) and `PRICE_DRIFT_ROW` labels into the probe and `ab-measurements.md`.
4. Amend ADR-238 with the verdict, and fix the other ADR and runbook sentences listed below.
5. Add the `follow-through` label and this directive to #14252, at column 0 and outside any code fence, with `earliest` 7 days ahead:

   ```text
   <!-- soleur:followthrough script=scripts/followthroughs/w2-rollout-drift-14252.sh earliest=<ISO time> secrets=GH_TOKEN -->
   ```

6. Read #14252 back and confirm the label and the directive. The ship hook checks enrollment only when its wording pattern matches, so it would not catch a missing one. Run the probe once with `GH_TOKEN` set: it must exit 2 (not merged).
7. Mark the PR ready.

### Phase 6 — After the merge

1. Edit the directive on #14252 so `earliest` equals the PR's `merged_at`.
2. Post the gate table and a note on what the probe will do on #14252. Comment on #14478 that a full regen now needs `--workflow main-health-monitor.yml`. Comment on #14543 that its precondition-probe items are moot.
3. If the PR is still unmerged on day 6, move `earliest` or remove the directive and label.

## Files to Create

- `scripts/followthroughs/w2-rollout-drift-14252.sh`
- `scripts/followthroughs/w2-rollout-drift-14252.test.sh`
- `knowledge-base/project/specs/feat-one-shot-14252-pr-b-test-jobs-2/ab-measurements.md`
- `knowledge-base/project/specs/feat-one-shot-14252-pr-b-test-jobs-2/ab_gates.py`

## Files to Edit

- `.github/workflows/ci.yml` — the flip in the `test-scripts` runner step `env:`, and that job's packing comment
- `scripts/test-all.sh` — swap one `run_suite` line
- `scripts/lib/test-affected-paths.sh` — swap one array
- `scripts/workflow-consumer-census.tsv` — drop one row, add one `exclude` row if the check asks
- `scripts/test-affected-kb-consumers.baseline.txt`, `plugins/soleur/test/fixture-relative-assert.baseline.txt` — only if their checks ask
- `scripts/regenerate-shard-manifest.py`, `plugins/soleur/test/regenerate-shard-manifest.test.sh` — comments only
- `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv` — generated, one row out and one in
- `knowledge-base/engineering/architecture/decisions/ADR-238-test-group-taxonomy-carries-the-ci-matrix-topology.md` — amendment superseding items 3 and 4 of the 2026-12-15 one
- `knowledge-base/engineering/architecture/decisions/ADR-242-the-local-gate-defaults-to-affected-suites-and-always-on-ratchets.md` — the 2026-11-26 amendment sanctions re-seating a row to its merge_group median; light rows now need a serial source
- `knowledge-base/engineering/architecture/decisions/ADR-240-shard-assignment-is-checked-in-derived-data.md` — "The `ci.yml` flip itself is a later PR"
- `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md` — "until then the newest merge_group runs stay serial", the full-regen command comments that default to merge_group, "Why `merge_group` and `--timings-dir`", the #12780 one-row recipe (keep its heading, it is linked by anchor), and a dated entry after the December one. The switch to `main-health-monitor.yml` applies to the light group only, because heavy stays serial
- `knowledge-base/engineering/operations/runbooks/local-gate-parallel-mode.md` — the CI row

## Files to Delete

- `scripts/followthroughs/serial-source-ready-14252.sh`
- `scripts/followthroughs/serial-source-ready-14252.test.sh`

## Open Code-Review Overlap

- #7942 names `scripts/test-all.sh`: **acknowledge**, a different concern, and this PR swaps one registration line.
- #14550 and #14542 name `scripts/lib/test-affected-paths.sh`: **acknowledge**, a different concern, and this PR swaps one array.
- #14543 lists hardening for the deleted probe: **acknowledge**. Its probe items become moot. The new probe never executes code from a run's head and caps the size of the zip member it reads. The regen items stay open there.

## Architecture Decision (ADR/C4)

Amend **ADR-238**: items 3 and 4 of its 2026-12-15 amendment say ci.yml stays serial and that the monitor uploads no script timings. Both are now false. The amendment records the fixed width 2, the four gate results with run ids, the P1 statistic change, `test-scripts-heavy` and the monitor staying serial, and the rollback (delete the env line). Correct the one ADR-240 sentence and add a short dated note to ADR-242. No new ADR.

**C4: no change.** `model.c4`, `views.c4` and `spec.c4` were checked for the test-scripts matrix, shards and the monitor workflow. None is modelled, and the flip adds no actor, external system, data store or access path.

## User-Brand Impact

- **If this breaks, the user sees:** nothing directly. A parallel-only flake can drop a PR from the merge queue and delay a fix.
- **If this leaks, user data is exposed via:** no path. The change sets a scheduling width and adds a read-only probe.
- **Brand-survival threshold:** none

`threshold: none, reason: the workflow edit sets one integer env var on a test step, with no secrets, deploy or user-data path.`

## Observability

```yaml
liveness_signal:
  what: "every ci.yml test-scripts leg uploads suite-timings-scripts-<k> whose __run_boundary_start__ row stamps jobs=2; the AC4 probe comments on #14252 at each sweep once its window opens"
  cadence: "every full ci.yml run, and the daily 18:00 UTC follow-through sweep"
  alert_target: "sweeper comments on #14252 (exit 1 FAIL, exit 5 ACTION REQUIRED)"
  configured_in: ".github/workflows/ci.yml (test-scripts runner step env), scripts/followthroughs/w2-rollout-drift-14252.sh, the directive on #14252"

error_reporting:
  destination: "the required test check of ci.yml; sweeper comments on #14252"
  fail_loud: "the probe exits 3 on any API failure, deadline or uncaught exception, and never 0 on a short or incomplete window"

failure_modes:
  - mode: "a suite fails only when run beside another suite"
    detection: "red test-scripts leg with a FAIL row naming the suite; probe clause (d)"
    alert_route: "the PR's required check, then a FAIL comment on #14252"
  - mode: "a leg silently falls back to serial"
    detection: "its start row stamps jobs=1; probe exit 5"
    alert_route: "ACTION REQUIRED comment on #14252"
  - mode: "the speed-up or the shard balance does not hold on merge_group"
    detection: "probe clauses (a), (b), (c)"
    alert_route: "FAIL comment on #14252 with the flip-only rollback"
  - mode: "window evidence expires or is lost"
    detection: "probe exit 5"
    alert_route: "ACTION REQUIRED comment on #14252"

logs:
  where: "GitHub Actions run logs and suite-timings-scripts-* artifacts; sweeper comments on #14252; ab-measurements.md"
  retention: "14 days for artifacts, run logs per repo default, comments and the ledger indefinitely"

discoverability_test:
  command: "grep -cE '^ +SOLEUR_TEST_JOBS: \"2\"$' .github/workflows/ci.yml"
  expected_output: "1"
```

## Guard Contract

### Guard 1 — the AC4 probe never passes on missing or non-parallel evidence

**Property.** The probe exits 0 if and only if the first five green merge_group runs after PR #14581 merged are complete, stamped `jobs=2`, and satisfy clauses (a) to (d) against the recorded baseline.

**Assembly.** One walk builds the window from the paginated run list, oldest first, and one function loads a run's evidence (artifact choice, completeness, stamps). Every clause reads that function's output, and verdict mode has one exit-0 site, at the end. Leg names and the artifact pattern come from ci.yml, so the test reads them there too.

**Mutation matrix.** Each bad-evidence fixture is the passing fixture plus one defect in one leg of one run, with five other clean green runs available, so an unguarded probe would exit 0.

| # | Mutation | Expected |
|---|---|---|
| 1 | Skip a run with a missing artifact and take the next green run | RED: the lost-member fixture must exit 5 |
| 2 | Compare labels only after intersecting them with the head's table | RED: one label missing from one run must exit 5 |
| 3 | Drop the end-boundary check | RED: the truncated-file fixture must exit 5 |
| 4 | Read only the latest attempt's jobs | RED: a red-then-green leg whose suite is untabled must exit 1 |
| 5 | Take the first artifact listed for a duplicated name | RED: with the older duplicate listed first and stamped `jobs=1`, the probe must pass on the newer one |
| 6 | Ignore the stamps, or check only the first file | RED: one leg stamped `jobs=1` must exit 5 |
| 7 | Ignore a run that has not completed | RED: a pending run inside the span, with five green runs after it, must exit 2 |
| 8 | Accept a red leg whose suite is not in the table, or whose issue was closed before the leg failed | RED: both fixtures must exit 1 |
| 9 | Read only the first page of the run list | RED: a defect on the older page must be seen |
| 10 | Drop clause (a), (b) or (c), or flip its comparison | RED: one just-outside fixture per clause must exit 1, and one just-inside must exit 0 |
| 11 | Drop the cap on traced red legs | RED: two tabled red legs must exit 1 |
| 12 | Ignore red legs of cancelled runs, legs cancelled at the 60 min limit, or a leg with only a start row | RED: each of the three fixtures must exit 1, and a leg cancelled after a few minutes must not count |
| 13 | Drop the empty-baseline check | RED: empty constants must exit 3 |
| 14 | Read a window run's label table from the local checkout | RED: a run with 12 green legs and a head that is not in the checkout must still be judged |

**Harness rows:** (H1) the stub `gh` accepts only the argv the probe must send and exits 64 otherwise, so a changed PR number or a missing `filter=all` goes red. (H2) Must-PASS: a window with a docs-only run, a cancelled run and one tabled red-then-green leg exits 0, and the last 4000 bytes of its output hold the verdict and all five run ids. (H3) `--measure` on an incomplete run exits 5. The suite ends with an exact case count.

**Anchor.** Fixtures are synthetic and carry their own baseline, written into a scratch copy of the probe, so the committed constants can change without touching the test. The stamps are written by the runner at run time.

## Risks & Mitigations

| Risk | Mitigation |
|---|---|
| Gate 1 is inconclusive or fails on noise even with a real 20% cut (.26 and .10) | One pre-registered 3-pair extension. No further tries |
| main moves and conflicts with the PR during the series | R4 table. Do not rebase unless there is a conflict |
| A serial flake outside the table ends the series | About a 23% chance of any red in five runs at the 5% rate. The table is filled before the freeze, and one restart covers a W=1 red. An untabled W=2 red fails Gate 2 |
| Concurrent merge_group load skews one arm | Interleaving, plus the active merge_group runs logged per run |
| The probe fails on a red leg caused by someone's PR | "Triage first" text; P5 records the dissent |
| `earliest` is not corrected after the merge | The probe still runs 7 days out, while artifacts live |

**Precedent.** The probe follows `serial-source-ready-14252.sh` for the skeleton and `ci-leg-balance-9232.sh` for clock handling. It differs in three ways: a fixed instead of a sliding window, all-attempt job reads, and exit 5 for lost evidence. No new scheduled job is added.

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| `SOLEUR_TEST_JOBS: "auto"` | The width would follow the runner's memory reading and could change between runs (ADR-238) |
| Merge first and judge on merge_group runs only | A parallel flake would hit the merge queue for everyone |
| Keep Gate 3 at 0.10 on window medians | 23% false FAIL |
| Delete the precondition probe in a later PR | It would change the registered set after the freeze, or need another PR for nothing |

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled P1 to P13 on 2026-12-23 (`decision-challenges.md`). No other domain is touched: no user-facing surface, legal text, spend or vendor change.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "the flip in ci.yml's test-scripts step env" [brief] | Phase 3 step 1 | mapped |
| 2 | "the AC4 probe w2-rollout-drift-14252.sh with test, run_suite and affected edges" [brief] | Phases 1 and 2 | mapped |
| 3 | "ab-measurements.md" [brief] | Phases 3 to 5 | mapped |
| 4 | "the ADR-238 amendment" [brief] | Phase 5 step 4 | mapped |
| 5 | "the follow-through directive on #14252" [brief] | Phase 5 step 5, Phase 6 step 1 | mapped |
| 6 | "the A/B protocol and its four gates" [brief] | A/B Protocol, Phase 4 | mapped |
| 7 | "any gate FAIL means PR-B is not merged and the gate table goes on #14252" [brief] | Verdict, Phase 5 step 2 | mapped |
| 8 | "the plan must state their exact order, commands, and the re-measurement rule fixed in advance, plus the expected wall time from measured run durations" [brief] | A/B Protocol | mapped |
| 9 | "Decide whether that deletion belongs in this PR or would disturb the A/B (it changes suite registration), and say why." [brief] | Phase 2 step 1, P7 | mapped |
| 10 | "run a controlled `W=1` vs `W=2` confirmation (N=5 interleaved runs) verifying all 4 CTO T1 rollout gates pass" [issue #14252 AC1] | A/B Protocol, with the gates as ruled in R2, R3, P1 and P8 | mapped |
| 11 | "after 5 post-merge parallel `merge_group` runs, run `scripts/regenerate-shard-manifest.py --drift-report --group light` and only re-seat `scripts/suite-shard-legs.tsv` if `max(LEG_OBSERVED) / BOUND_PERFECT > 1.30`" [issue #14252 AC4] | The probe | mapped |
| 12 | the 1.30 re-seat inside ask 11 | — | descoped — justification: CTO Q2 gives the absolute target to #14478 and the weekly shard-balance watch; the serial tree already exceeds it |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Flip, probe, test, registration, `ab-measurements.md`, ADR-238 amendment, directive | asks 1–5 | asked |
| A/B series, retry table, re-measurement table | asks 6–8, 10 | asked |
| Precondition probe deletion | ask 9 | asked |
| Census row and generated TSV rows | — | inferred — justification: the census and manifest checks go red if a suite is added or removed without them |
| `ab_gates.py` | — | inferred — justification: the gate arithmetic must be fixed before the data exists, and hand arithmetic over 120 legs is not reproducible |
| ADR-240, ADR-242, runbook and comment edits | — | inferred — justification: the flip makes those sentences false, and the one-row recipe would price from runs that regen refuses |
| Comments on #14478 and #14543 | — | inferred — justification: #14478's regen command stops working after the flip, and #14543 lists work on a deleted file |

### Split Assessment

- Subsystems touched: 4 — `scripts/`, `.github/workflows/`, `knowledge-base/`, `plugins/soleur/` (one comment)
- Planned files: 18 to 21 | Estimated changed lines: about 900 added (300 probe, 400 test, 200 documents), about 890 deleted
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the fourth subsystem is one reworded comment, the line threshold is crossed only by the probe with its test, and the CTO sequenced the probe to ship with the flip it watches; the deletions are one retired file pair

## Acceptance Criteria

### Before ready

- [ ] `grep -cE '^ +SOLEUR_TEST_JOBS: "2"$' .github/workflows/ci.yml` prints `1`, the line is in the `test-scripts` runner step, and `main-health-monitor.yml` is unchanged against main.
- [ ] `scripts/followthroughs/w2-rollout-drift-14252.test.sh` passes and has one named case per matrix row.
- [ ] `git grep -n 'serial-source-ready-14252\|SERIAL_SOURCE_READY' -- scripts plugins .github knowledge-base/engineering` prints nothing.
- [ ] Each of the two TSVs differs from the merge base by one row out and one in (plus header lines).
- [ ] `ab-measurements.md` holds the December check output (1.385, 1.397, 1.850), and `git diff --quiet <frozen SHA> HEAD -- <spec dir>/ab_gates.py` succeeds.
- [ ] `ab-measurements.md` lists every dispatch, discarded runs included, and every kept W=2 row's headSha equals the frozen SHA. It holds the gate table with all four gates PASS.
- [ ] Any change after the freeze is matched to a row of the re-measurement table, with the re-run listed.
- [ ] `ab-14252-w1` no longer exists on origin, and its worktree is gone.
- [ ] The probe's baseline constants equal the figures in `ab-measurements.md`, from at least 5 runs.
- [ ] ADR-238 carries the dated amendment. `flip itself is a later PR` is gone from ADR-240, `merge_group runs stay serial` is gone from the sharding runbook, and the CI row of `local-gate-parallel-mode.md` names width 2.
- [ ] #14252 has the label and one directive with a future `earliest`. The PR body says `Ref #14252` and `Ref #11556`, not `Closes`.

### After the merge

- [ ] `earliest` on #14252 equals the PR's `merged_at`.
- [ ] #14252 is closed by the probe's exit 0, or carries a comment linking the flip-removal PR or the triage result.

### If any gate fails

- [ ] #14581 is closed unmerged, the gate table and ledger are on #14252, #14252 is open without a directive, and the probe deletion has its own PR.
