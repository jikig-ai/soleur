---
lane: cross-domain
---

# Tasks: factory-runner A1 stage PR (Ref #14503, PR #15061)

Plan: `knowledge-base/project/plans/2026-12-31-chore-factory-runner-a1-access-stage-plan.md`

## 1. Change

- [x] 1.1 Confirm that `origin/main` has not changed the four files since 242eedf6a5.
- [x] 1.2 RED: tfvars only, `terraform test` on 1.10.5 (expect 11 passed, 2 failed, 25 skipped).
- [x] 1.3 GREEN: apply the corrected patch `a1-v2.patch`, or make the edits in the plan's table (expect 38 passed, 0 failed). Do not use `a1.patch`: its comment fails `pr-plan-inert-tfvars.test.sh` row 6d.

## 2. Verify

- [x] 2.1 AC1 to AC3 (diff scope), AC4 (1.10.5), AC5 (render twin on 1.11 or later), AC6 (`pr-plan-inert-tfvars.test.sh`, about 20 s).
- [x] 2.4 `apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh` in full (535 passed, 0 failed, on 3e323a7fd5).
- [ ] 2.2 The affected gate (`affected-tests.sh`), then CI's required `test` check on the pushed head.
- [ ] 2.3 AC7: read every job of the `infra-validation.yml` run by name; they are not required checks.

## 3. PR

- [x] 3.1 AC8: PR body with `Ref #14503`, the merge hold, and the #15026 rule.
- [ ] 3.2 AC9: the PR stays a draft with no auto-merge.
- [x] 3.3 Notes: on #15026 (it waits until the A1 apply ends `exit=0`); on #14503 (only Apply 0 is a hold of this PR, which corrects the comment of 2026-12-21).

## 4. After Apply 0 (verified 2026-12-31 22:53 UTC)

- [x] 4.1 Record the Apply 0 result, `exit=0` and app tree id on #14503, then remove the hold line from the plan.
- [ ] 4.2 After PR 15099 has merged: sync this branch with `main`, and run the guards and the ratchet lane on that head.
- [ ] 4.3 Check merge conditions 2 (capacity, at most 24 hours old), 3 (the `steady` plan), 4 (static window on current `main`) and 5 (live heartbeat).
- [ ] 4.4 Mark ready and merge. The A1 apply continues on #14503.
