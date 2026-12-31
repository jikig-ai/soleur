# Tasks: untracked-suite scan reuses the runner's one git listing; D10e3 fix

Plan: `knowledge-base/project/plans/2026-12-30-perf-infra-runner-orphan-scan-one-git-call-plan.md`

## Phase 1: Failing rows

- [x] 1.1 Add T5d to T5g to `run-registered-suites.test.sh`, parent run only, in the shapes the Guard Contract names
- [x] 1.2 Raise the parent anti-vacuity floor from 136 to 140; leave the child floor at 80
- [x] 1.3 Run the extracted rows on the unchanged runner: T5d and T5e fail, T5f and T5g pass

## Phase 2: Core change

- [x] 2.1 `report_orphans()` looks candidates up in `ALL_SUITES`, with the `$ROOT/` strip
- [x] 2.2 Run the extracted rows on the new runner and on each mutant; keep the output for the PR body
- [x] 2.3 Apply the #13060 patch to `ci-deploy-test-01-bootstrap-and-mocks.sh`
- [x] 2.4 Correct the stale comments listed under Files to Edit, including `scripts/lint-orphan-test-suites.sh`

## Phase 3: Checks

- [x] 3.1 Light local checks, one at a time: `bash -n`, `shellcheck`, `--list` against the merge base,
  `suite-bounds-ratchet.test.sh`, the `fixture-scan.py` relative rule, AC1 and AC4
- [ ] 3.2 CI's required `test` check and Infra Validation on the pushed head. `run-registered-suites.test.sh` last took
  122 to 143 s in CI; it does not run locally

## Phase 4: After the merge

- [ ] 4.1 Comment before and after times on #11556 and say that no CI time gain is shown (CTO ruling, 2026-12-30)
- [ ] 4.2 Confirm #13060 is closed
