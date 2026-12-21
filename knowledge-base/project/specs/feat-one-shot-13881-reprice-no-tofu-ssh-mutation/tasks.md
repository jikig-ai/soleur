# Tasks — feat-one-shot-13881-reprice-no-tofu-ssh-mutation

Plan: `knowledge-base/project/plans/2026-12-21-chore-13881-reprice-no-tofu-ssh-mutation-retire-probe-plan.md`
Issue: #13881 (Closes #13881 in PR body). CTO rulings: `decision-challenges.md` Q1-Q5.

## 1. Retire the probe (commit A)

- [x] 1.1 `git rm scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh`
- [x] 1.2 Read `scripts/test-all.sh`; delete the `# #13881: post-merge 5-run …` comment and the `run_suite "scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881" …` line.
- [x] 1.3 `python3 scripts/regenerate-shard-manifest.py --incremental --write`. Expect `vs incumbent: 0 moved, 0 new, 1 no longer registered` and `durations delta: +0 floor row(s), -1 stale row(s)`. Paste the stdout into commit A.
- [x] 1.4 `git grep -n no-tofu-ssh-mutation-runtime -- ':!knowledge-base'` should print only the `preflight-discoverability-test.test.ts` ledger comment (CTO Q5). `grep -n '# #13881:' scripts/test-all.sh` should print nothing.

## 2. Re-price the row (commit B), runbook "Re-price one row from merge_group medians"

- [x] 2.1 Step 1 (scratch `$WORK`): newest 5 green artifact-bearing `merge_group` runs, generator median for `tests/scripts/no-tofu-ssh-mutation`, plus per-run values (need at least 3 non-zero). Do not reuse 39252 or 44272 (CTO Q2). Result: the work-time window returned the same five runs as at plan time, so the re-measured median is again 39252 (review PAT-2).
- [x] 2.2 Step 2: edit only the ms field of the row in `scripts/suite-durations.tsv`. The runbook `diff` must print nothing.
- [x] 2.3 Step 3: scratch drift gate vs merge-base. Expect exit 0 and `0 moved`. Any violation means stop; never use `--allow-growth`.
- [x] 2.4 Step 4: `python3 scripts/regenerate-shard-manifest.py --incremental --durations scripts/suite-durations.tsv --write`. Expect `already in parity — untouched` and `0 moved`, with an empty manifest diff.
- [x] 2.5 Step 5: run the 15 durations consumers, the legs-table readers listed in the plan, and `scripts/watch-shard-balance-11564.test.sh` + `scripts/lint-orphan-test-suites.sh`. A summed pin that goes red gets a derived oracle, never a literal. Result: 22/23 green; `pr-overlap-preflight` red on a pre-existing ShellCheck-0.12 SC2209 finding in an untouched file (#14506).
- [x] 2.6 Commit B message: run ids, per-run ms, median, step-3/4 stdout.

## 3. Verify and ship hygiene

- [ ] 3.1 Run the ACs AC1-AC8 (plan). AC7: the discoverability `grep -oP` prints the row.
- [ ] 3.2 Push in its own Bash call before any `gh` call.
- [ ] 3.3 `gh issue edit 13881 --remove-label follow-through --remove-label needs-attention` BEFORE `gh pr ready` (CTO Q3).
- [ ] 3.4 PR body: `Closes #13881`, the probe's verbatim ACTION REQUIRED line, and the commit-B evidence.
- [ ] 3.5 One-line note on #14478: leg 7 lost ~298 s committed weight, not repacked (CTO Q4).
- [ ] 3.6 CI's required `test` check green on the pushed head. If the affected gate refuses with rc 4 (a `scripts/test-all.sh` edit forces the full gate), record that in the PR body.
