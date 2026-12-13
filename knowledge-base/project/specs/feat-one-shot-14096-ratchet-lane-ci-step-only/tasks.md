# Tasks — feat-one-shot-14096-ratchet-lane-ci-step-only

Plan: `knowledge-base/project/plans/2026-12-13-fix-ratchet-lane-ci-step-only-skip-plan.md` · Issue: #14096 · PR: #14098 (body: `Closes #14096`)

## 1. Setup

- [ ] 1.1 Re-read the branch-touched tier of `scripts/pre-push-ratchet-lane.sh` and arm 13 of `scripts/pre-push-ratchet-lane.test.sh` on the current branch head (sibling PR #13966 may have merged; if so, rebase first and re-locate the anchors by content, not by line).
- [ ] 1.2 Record the current exact `ASSERTED` total (run the suite once) to recount `MIN_ASSERTED` later.

## 2. Tests first (RED)

- [ ] 2.1 Add fixture a13j (one lane run): stub runner (`scripts` registers test-registered ONLY; `scripts-heavy` registers `.github/scripts/test/run-all.sh`), committed `.github/workflows/ci-step.yml` exactly as in the plan (column-0 `#` on the commented line), and leaves for T1-T7b, T10, T11.
- [ ] 2.2 T8: in existing arm 13 (ii) (a13b), also commit a workflow naming `tests/scripts/test-redleaf.sh`, and tighten the assertion to `member=test-redleaf tier=branch verdict=RED`. In existing arm 13 (iv) (a13d), add `! has 'ci-step-scan=degraded'`.
- [ ] 2.3 Add fixture a13k, following the plan's exact setup order (main-only workflow committed and pushed on main after feat-x forked, with no rebase): T9 (PATH-shadowed awk keyed on `*/.github/workflows/*.yml` operands, plus the unshadowed twin), T10b, T12.
- [ ] 2.3b Add fixture a13l (separate run, under the cap): the `more.yml` rows T2b (a `run: |` block body), T13 (second occurrence), T14 (left boundary), T15 (nested run-all subdir is not exempt) and T16 (infra-registered → `needs-deps`). Add fixture a13m: a `.github/workflows/d.yml/` directory gives T9b (degraded + RED). Add `workflow=ci-step.yml` to a13k's T9 twin assertion. Every a13j/a13l run asserts `! has 'branch-tier truncated'`.
- [ ] 2.4 Every SKIP-row leaf prints `SHOULD-NOT-DISPATCH-*` and exits 1. Assert full receipt strings (`cq-assert-anchor-not-bare-token`). Write every fixture through `assert_fixture_dir`.
- [ ] 2.5 Run the suite and confirm the new rows fail before the implementation lands.

## 3. Implementation (GREEN), confined to the branch-tier section

- [ ] 3.1 `RUNALL_REGISTERED=0` next to `MEMBERSHIP_OK=1`. Add the arm `.github/scripts/test/run-all.sh) RUNALL_REGISTERED=1 ;;` to the enumerate loop's `case "$tok"`, in any group.
- [ ] 3.2 Add the `ci_step_workflow` function: `$SCRATCH/.github/workflows/*.yml`; collect files with `compgen -G` (empty → rc 1); run the `[[ -f && -r ]]` pre-loop (fail → rc 2); awk rc ≥ 2 → rc 2; whole-line `#` skip; whitespace-preceded trailing `#` strip; bare list-item exclusion; whole-token boundaries over every occurrence; `LC_ALL=C awk` with `ENVIRON`.
- [ ] 3.3 Add the SKIP arm after `reason=rows-split`, before cap and budget: `reason=ci-step-only workflow=<basename>`; on rc 2, `say "ci-step-scan=degraded member=<san bname> reason=scan-failed"` and dispatch.
- [ ] 3.4 Add one header-comment bullet of at most 4 lines ("Four gates"), citing #14096.

## 4. Verify

- [ ] 4.1 `bash scripts/pre-push-ratchet-lane.test.sh` ends with `0 failed`. Set `MIN_ASSERTED` to the recounted exact total and extend the floor comment's arithmetic.
- [ ] 4.2 `shellcheck scripts/pre-push-ratchet-lane.sh` shows no new findings.
- [ ] 4.3 `git diff origin/main --stat` shows only the files AC6 allows.
- [ ] 4.4 Run the mutation matrix spot checks M1, M3, M4 and M12 by hand (temporarily edit the SUT, confirm the named row reds, then revert).
