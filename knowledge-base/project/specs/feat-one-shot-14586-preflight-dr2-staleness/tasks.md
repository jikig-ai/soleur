# Tasks: preflight dr2 scope and git-data replace check (Ref #14586, Ref #12867)

Plan: `knowledge-base/project/plans/2026-12-26-fix-jump-flip-preflight-dr2-staleness-scope-plan.md`. It holds the code and the row tables.

## 1. Tests first (`scripts/jump-flip-preflight.test.sh`)

- [x] 1.1 Add the new dispatch-runs fixture to `dr2_fixtures`.
- [x] 1.2 Add Guard 1 rows 1 to 3, in one block at the end of "review rows: CTO rulings D1, D2, D5".
- [x] 1.3 Add Guard 2 rows 1 to 13 and the 90-day `created=` assertion in the same block.
- [x] 1.4 Add the pin test on the real `apply-web-platform-infra.yml`.
- [x] 1.5 See the rows red where the old code gives another result.

## 2. Script (`scripts/jump-flip-preflight.sh`)

- [x] 2.1 `it_dr2`: `scope` feeds `last` and `win` (`first` removed at review, see the plan's Review amendments); new outside-window message.
- [x] 2.2 Add `GD_Q` and `_gd_apply_since` above `it_staleness_tuple`; call it after the `git_data_fp` comparison.
- [x] 2.3 Update the JB-EVIDENCE header text for both items.

## 3. Verify

- [ ] 3.1 Run the edited test file in the background (it runs for several minutes). Then rely on CI's required `test` check on the pushed head.
- [x] 3.2 Make the mutant edits named in the plan's acceptance criteria on a scratch copy.
- [x] 3.3 Run `_gd_apply_since` read-only on live data for the two recorded times.
- [x] 3.4 Check the trial merge with #14706 and the changed-file list. Raise `MIN_CASES` by the rows added.

## 4. After merge

- [ ] 4.1 Comment on #14586: the two items are done, plus the `_arm_load` log-expiry follow-up (due 2027-03-01). Leave the issue open.
