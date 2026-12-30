# Tasks: #14478 full shard re-price

lane: cross-domain

Plan: [2026-12-25-ci-full-shard-reprice-plan.md](../../../plans/archive/20261228-201633-2026-12-25-ci-full-shard-reprice-plan.md)

## Phase 1: make the suites faster

- [x] 1.1 Merge `origin/main`
- [x] 1.2 Apply `prototypes/speedups.patch`, check no file-mode change, `git rm` the `prototypes/` directory
- [x] 1.3 Add the two shell-trace lint fixtures (Guard 4 rows 1 and 2)
- [x] 1.4 Commit the three-row acknowledgement list to the runbook entry
- [x] 1.5 Run each changed suite once, two at a time; compare row labels with `origin/main`
- [x] 1.6 Run the four ratchets (grep-q pipe guard, fixture-relative-assert, guard-vacuity-floor, ancestor-signal scan)
- [x] 1.7 Collect the one-off proofs of Guards 1 to 4

## Phase 2: trial dispatch

- [x] 2.1 Push and dispatch `ci.yml` once; dry-run the generator on it
- [x] 2.2 Confirm the C YAML loader on the runners and the expected prices; fix any unlisted refusal
- [x] 2.3 Make the eight suites of ruling R8 faster, to 0.75 of their refusal lines

## Phase 3: freeze S and price

- [x] 3.1 Merge main, finish suite edits, push: this commit is S. Draft stays on, nothing else is pushed until nine runs qualify
- [x] 3.2 Dispatch nine runs (fixed beforehand, R8), recording each run id; read no price until the window is closed
- [x] 3.3 Check each run against the qualifying list
- [x] 3.4 Merge main and commit the merge
- [x] 3.5 Run the Phase 3 step 5 script: heavy, then light, then `--allow-growth` only if the saved refusal names listed rows alone

## Phase 4: reconcile

- [x] 4.1 Delete the registry battery's exemption row with its new price
- [x] 4.2 Fast tier green, or demote `worktree-manager-bare`
- [x] 4.3 Census green, or move one row to `exclude` (never `pr-fanout-ledger`)
- [x] 4.4 Runbook entry (including the heavy-leg list) and ADR-240 amendment
- [ ] 4.5 Run every table consumer named in the plan
- [x] 4.6 PR body: S, run ids, counts, proofs, `Closes #14478`, `Ref #11556`, `Ref #14345`, `Ref #11679`

## Post-merge

- [ ] 5.1 Before and after numbers on #11556
- [ ] 5.2 `--drift-report` on the first five merge-queue runs
- [ ] 5.3 File the 13 light / 2 heavy legs follow-up
