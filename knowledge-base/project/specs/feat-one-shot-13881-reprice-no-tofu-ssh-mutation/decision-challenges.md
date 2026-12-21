# Decision Challenges — feat-one-shot-13881-reprice-no-tofu-ssh-mutation

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| Q1 Re-price method: one-row runbook recipe vs the probe's `--runs 5 --write` | technical | Ruled by CTO agent, 2026-12-21: use the one-row runbook recipe ("Re-price one row from merge_group medians", steps 1-5), not `--runs 5 --write` - #14478 is open and the drift gate refuses a full regen on 6 unrelated grown rows; the recipe is the sanctioned one-row path (#14474 precedent). |
| Q2 Which median | technical | Ruled by CTO agent, 2026-12-21: re-measure at work time with runbook step 1 (generator median over the newest 5 green artifact-bearing merge_group runs), not the probe's 39252 - the window slides (the brief quoted 44272); only the step-1 generator median can pass step 2's `diff`; record run ids and per-run values in the commit message. |
| Q3 Retire the probe in this PR vs after the 14-day closed-issue label sweep | technical | Ruled by CTO agent, 2026-12-21: retire all 5 footprint sites in this PR and remove `follow-through` before `gh pr ready` - the sweeper refuses on a labeled issue whose script is missing (`scripts/sweep-followthroughs.sh` "missing in repo HEAD" arm), and its closed-issue query keys on the label, so removing the label makes the 14-day wait unnecessary (#14474 order). |
| Q4 Leg repack | technical | Ruled by CTO agent, 2026-12-21: do not repack; step 4 must print `0 moved` - a repack is the full rebalance #14478 blocks; leg 7 at ~1196081 ms stays inside the existing 850509-1730162 range; note it on #14478. |
| Q5 preflight-discoverability-test.test.ts ledger comment naming the probe | technical | Ruled by CTO agent, 2026-12-21: leave it - it is a dated 117 -> 118 ledger entry for an archived plan; the file already names 4 deleted probes, and editing it would rewrite history. |

> **Addendum 2026-12-21 (review PAT-1):** the Q4 range upper bound 1730162 was leg 6 before the probe row was removed; at the PR head it is 1728416. The ruling is unchanged.
