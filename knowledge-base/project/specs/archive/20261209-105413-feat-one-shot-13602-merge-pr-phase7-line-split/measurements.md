# Measurements — feat-one-shot-13602-merge-pr-phase7-line-split

All runs are local, foreground or detached with an rc file, on 2026-12-08. Counts are each suite's own summary line.

## #13602 consumer suites (CTO ruling 2026-12-05: pass before and after)

**Before.** The local baseline runs of 2026-12-08 09:00 were cut short (several logs are empty, and none wrote an rc file), so
they are not used as evidence. The before-state is `main` at the branch's merge base `672a4fcef4`: CI run 48082519602 (push) and
48079450388 (merge_group) both concluded `success`, and every suite below runs in that CI.

**After** (HEAD of this branch, rc read from the file each run wrote):

| Suite | rc | Count |
|---|---|---|
| ship-phase-7-poll-fixtures | 0 | 3257 pass, 0 fail (re-run after the `event=` field change) |
| arm-check-sites | 0 | all rows passed |
| admin-merge-ready-wiring | 0 | all 44 cases passed |
| concurrent-ship | 0 | PASS: 30 |
| ci-head-verdict | see below | first run hit the 1800 s cap under load at 163 PASS, 0 FAIL; re-run with a 3600 s cap recorded below |
| lint-skill-body-budget.py --base origin/main | 0 | — |
| pr-merge-poll.test.ts | 0 | 0 fail |

Word-diff of the split (`git diff --word-diff=porcelain` on 0f2555d2c9): no word added or removed; line breaks only.

## Review fix rounds (#13709)

| Suite | rc | Count |
|---|---|---|
| .claude/hooks/pre-merge-rebase.test.sh | 0 | PASS=403 FAIL=0 CASES=112 |
| plugins/soleur/test/session-state.test.sh | 0 | 58/58 |
| plugins/soleur/test/unkept-promise-hook.test.sh | 0 | 202/202 |
| plugins/soleur/test/sync-pr-behind.test.sh | 0 | 297 passed, 0 failed |
| scripts/rename-guard.test.sh | 0 | 44 passed, 0 failed |
| plugins/soleur/test/deploy-arm.test.sh | 0 | 100 passed, 0 failed, 100 cases |
| plugins/soleur/test/required-absent-startup-failure.test.sh | 0 | 300 pass, 0 fail |

Mutations verified red: hold-gate M1 (queued arm), M2 (unresolved head fires), M3 (sync skip), M4 (Monitor exit);
unkept-promise owner-noun; deploy-arm G4-5 / G4-6 KILLED (battery: 28 as expected, 0 unexpected, rc 0); rename-guard MB-9b now on TS-23.

## Combined-tree checks (task 5.2)

| Check | rc | Result |
|---|---|---|
| scripts/guard-vacuity-floor.test.sh | 0 | 32 passed, 0 failed |
| scripts/lint-guard-contract.py (this plan) | 0 | 6 guard entries |
| plugins/soleur/test/c4-count-parity.test.sh | 0 | ALL TESTS PASSED |
| scripts/lint-skill-body-budget.py --base origin/main | 0 | 10 lifecycle skills within ceilings |
| scripts/lint-rule-bodies.py --check --base origin/main | 0 | acked; annotates hr-menu-option-ack-not-prod-write-auth for mandatory human review (CODEOWNERS) |
| shellcheck -S warning, changed .sh files vs origin/main | — | no new warning (the one introduced, SC1011 in session-state.test.sh T24, was rewritten away) |
