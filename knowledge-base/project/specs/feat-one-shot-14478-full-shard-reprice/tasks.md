# Tasks: #14478 full shard re-price

lane: cross-domain

Plan: [2026-12-25-ci-full-shard-reprice-plan.md](../../plans/2026-12-25-ci-full-shard-reprice-plan.md)

## Phase 1: make the suites faster

- [ ] 1.1 Merge `origin/main`
- [ ] 1.2 Apply `prototypes/speedups.patch`, check no file-mode change, `git rm` the `prototypes/` directory
- [ ] 1.3 Add the two shell-trace lint fixtures (Guard 4 rows 1 and 2)
- [ ] 1.4 Commit the three-row acknowledgement list to the runbook entry
- [ ] 1.5 Run each changed suite once, two at a time; compare row labels with `origin/main`
- [ ] 1.6 Run the four ratchets (grep-q pipe guard, fixture-relative-assert, guard-vacuity-floor, ancestor-signal scan)
- [ ] 1.7 Collect the one-off proofs of Guards 1 to 4

## Phase 2: trial dispatch

- [ ] 2.1 Push and dispatch `ci.yml` once; dry-run the generator on it
- [ ] 2.2 Confirm the C YAML loader on the runners and the expected prices; fix any unlisted refusal

## Phase 3: freeze S and price

- [ ] 3.1 Merge main, finish suite edits, push: this commit is S. Draft stays on, nothing else is pushed until five runs qualify
- [ ] 3.2 Dispatch five runs, recording each run id
- [ ] 3.3 Check each run against the qualifying list
- [ ] 3.4 Merge main and commit the merge
- [ ] 3.5 Run the Phase 3 step 5 script: heavy, then light, then `--allow-growth` only if the saved refusal names listed rows alone

## Phase 4: reconcile

- [ ] 4.1 Delete the registry battery's exemption row with its new price
- [ ] 4.2 Fast tier green, or demote `worktree-manager-bare`
- [ ] 4.3 Census green, or move one row to `exclude` (never `pr-fanout-ledger`)
- [ ] 4.4 Runbook entry (including the heavy-leg list) and ADR-240 amendment
- [ ] 4.5 Run every table consumer named in the plan
- [ ] 4.6 PR body: S, run ids, counts, proofs, `Closes #14478`, `Ref #11556`, `Ref #14345`, `Ref #11679`

## Post-merge

- [ ] 5.1 Before and after numbers on #11556
- [ ] 5.2 `--drift-report` on the first five merge-queue runs
- [ ] 5.3 File the 13 light / 2 heavy legs follow-up
