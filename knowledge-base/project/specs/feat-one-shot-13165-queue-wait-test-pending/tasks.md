# Tasks: feat-one-shot-13165-queue-wait-test-pending

Plan: `knowledge-base/project/plans/2026-11-29-fix-queue-wait-test-pending-plan.md`. Issue #13165. lane: cross-domain.

## 1. Failing rows first

- [ ] 1.1 Add `pr checks` modes `draft_red` and `draft_red_scan_err`, and `vseq` support in `VSTUB`
- [ ] 1.2 Add rows V12, V12b, V12c, V13 through `run_scenario_both` (between V8 and V9)
- [ ] 1.3 Run the suite; record the red output

## 2. Fences (identical in ship/SKILL.md and merge-pr/SKILL.md)

- [ ] 2.1 Move `vstate=""` above the failure scan
- [ ] 2.2 Add `nrun=0`, the `no-run` allowance line and the row rewrite line

## 3. Budget and prose

- [ ] 3.1 Three comment trims in the ship fence; `wc -c` at most 273905
- [ ] 3.2 `queue-mode.md`: one sentence, and the Known gap paragraph

## 4. Verify

- [ ] 4.1 Fixture suite green; raise `MIN_VERDICTS` to the printed total
- [ ] 4.2 `lint-skill-body-budget.py --base`, `grep-q-pipe-guard.test.sh`, `ci-head-verdict.test.sh`, the `ready-run-wait.md` guards

## 5. Ship

- [ ] 5.1 PR body: `Closes #13165`, red-before-green output
- [ ] 5.2 Right before arming auto-merge: re-read the four deploy-pin facts (plan Phase 5) and write them with a UTC time
- [ ] 5.3 After merge: verify the deploy (`soleur:postmerge`)
