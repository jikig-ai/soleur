# Tasks: CI reliability, then two suites at a time

Plan: `knowledge-base/project/plans/2027-01-01-fix-ci-reliability-and-two-suites-plan.md`. Numbers match its phases. Rulings: `decision-challenges.md`.

## Phase 1: measure

- [x] 1.1 Time the cold and warm call of both erasure functions on dev, rolled back, one user, no run in progress
- [x] 1.2 Save the `pg_stat_statements` baseline of both functions

## Phase 2: database

- [x] 2.1 Guard 1 with its mutation rows; comparison of the 217 and 138 bodies
- [x] 2.2 Comment on PR 9051 (before the first push with 217)
- [x] 2.3 Migration 217: limits, function body, two indexes
- [x] 2.4 Down file and verify file; run verify on dev after the apply
- [x] 2.5 SQL review, check that 217 is free, then the first push

## Phase 3: test suites

- [x] 3.1 `cross-tenant-read-denied`: filter both reads, service-client check, two reads by id
- [x] 3.2 `approval-request`: `forge()` without a table lock, and Guard 5
- [x] 3.3 `legal-acceptance`: strongest lock first in the one constraint case, with a test that needs no database
- [x] 3.4 Three byok suites: record users at creation, `afterEach` and `afterAll` teardown
- [x] 3.5 `workspace-members`: tear down the removed member
- [x] 3.6 Timing line in the teardown helper

## Phase 4: shard guards

- [ ] 4.1 `ci-shard-wiring.test.ts` with Guard 2
- [ ] 4.2 `legs_ok` child counts and the push-dedupe fixtures (Guard 3)
- [ ] 4.3 Zero-start refusal in `test-all.sh` (Guard 4)
- [ ] 4.4 Shard tables through the generator, only if a label changed

## Phase 5: prove Part A

- [ ] 5.1 Three clean executed tenant jobs in a row; numbers in the PR
- [ ] 5.2 If the bar is missed: one fix round, then the CTO agent
- [ ] 5.3 Count all branches from the moment 217 is on dev until merge
- [ ] 5.4 Check #15101 and comment; build nothing

## Phase 6: prepare and freeze

- [ ] 6.1 Refresh the open-PR list and trial-merge
- [ ] 6.2 The one env line in the light run step
- [ ] 6.3 Evaluator with a selftest per rule
- [ ] 6.4 Frozen flake table
- [ ] 6.5 ADR-238, runbook, follow-through script, full review
- [ ] 6.6 Merge main, push, smoke run, freeze, create `ab-11556-w1`

## Phase 7 and 8: trial and verdict

- [ ] 7.1 Refresh the quiet-hour numbers; 8 pairs, one run at a time, at most two eligible nights
- [ ] 8.1 Record the verdict; on FAIL or NO VERDICT remove the line and the follow-through script
- [ ] 8.2 Delete `ab-11556-w1`

## Phase 9: ship

- [ ] 9.1 Put rows D1 and D2 to the operator in the PR body
- [ ] 9.2 Mark ready, full run green, merge queue, release, `verify/217` read-only on production, postmerge
- [ ] 9.3 After a PASS: directive and label `follow-through` on #14252
- [ ] 9.4 After five merge-queue runs: one comment on #11556
- [ ] 9.5 File the purge issue (count, filter, dry run)
