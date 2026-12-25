---
lane: single-domain
issue: 14559
plan: knowledge-base/project/plans/2026-12-25-fix-keyward-enroll-readback-timing-flake-plan.md
---

# Tasks: keyward-enroll-readback timing flake

## 1. Core change (`tests/scripts/test-keyward-enroll-readback.sh` only)

- [x] 1.1 Replace the K2.6 comment, the fixture line and the R3g call with the fake-clock block in the plan
- [x] 1.2 Delete the `delay` line in the `mkshim` reader
- [x] 1.3 Delete the inline `assert_fixture_dir` copy and its comment

## 2. Verification

- [x] 2.1 Suite ends `117 passed, 0 failed`
- [x] 2.2 In a scratch directory outside the worktree, copy the library with its sibling `git-data-boot-signal-poll.sh`,
      confirm 117 of 117 unmutated, then confirm Guard Contract rows 1 to 4 fail as listed
- [ ] 2.3 `fixture-dir-operand-assert.test.sh` passes (last measured at 74 s)
- [ ] 2.4 Run the affected gate; CI's required `test` check is green on the pushed head, including `fixture-env-adoption`
- [ ] 2.5 PR body says `Closes #14559`; diff outside `knowledge-base/project/` is the one test file
