# Tasks - scratch-residue flake (#13330)

Plan: `knowledge-base/project/plans/2026-12-24-fix-scratch-residue-watchdog-trap-flake-plan.md`
lane: cross-domain

## 1. Failing rows first

- [x] 1.1 Add rows H5a-H5d after H4 in `tests/scripts/test-scratch-residue.sh`.
- [x] 1.2 Run the suite once: H5a, H5b and H5d red, H5c green.

## 2. The fix

- [x] 2.1 Make the `[[ "$BASHPID" == "$$" ]]` guard the first command of `cleanup`.
- [x] 2.2 Replace the `bounded_wait` watchdog with the poll loop (`>`, not `>=`) and rewrite its comment.
- [x] 2.3 Set `FULL_CASES=236` and correct the header comment about the floor.
- [x] 2.4 Use `kill -KILL` for the watchdog in `_wait_bound` (`scripts/test-all-affected.test.sh`) and in T14
      (`.claude/hooks/memory-backstop.test.sh`).

## 3. Local checks

- [x] 3.1 Full suite on the dev host (about 2 minutes): `OK: 236/236`.
- [x] 3.2 H5 rows and the old-against-new stress in Docker `ubuntu:24.04`.
- [x] 3.3 Mutation rows 1-8, restoring the file after each.
- [x] 3.4 `scripts/test-all-affected.test.sh --rows 28-28`, and `memory-backstop.test.sh` with T14 live.
- [x] 3.5 `shellcheck`, `scripts/lint-trap-tempfile-ownership.py`, then the affected gate (outcome: rc 6, budget-deferred, not a pass; CI decides).

## 4. Runner evidence

- [x] 4.1 Prepush secret scan, then push the PR branch.
- [x] 4.2 Build the probe workflow on `probe-13330-scratch-residue`, with the leaf-log tail edit, run `actionlint` and the secret scan, and push (twice in the end: the first stress run made too few calls to decide).
- [x] 4.3 Watch the run with Monitor. Record the stress counts (expected old-code losses at least 5) and all 50
      results.
- [x] 4.4 Handle any red run by the plan's Phase 4 table. Delete the probe branch.

## 5. Close-out

- [x] 5.1 Write the learning file in the compound step.
- [x] 5.2 PR body: measurements, probe link, both out-of-scope notes, `Closes #13330`.
- [ ] 5.3 CI's required `test` check is green on the pushed head.
- [ ] 5.4 After merge, comment on #13330 naming the two other mechanisms.
