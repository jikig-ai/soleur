# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-30-perf-infra-runner-orphan-scan-one-git-call-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-report-orphans-one-git-call-20261230T161552Z

### Errors
- No blocking errors. The full run-registered-suites.test.sh was not run while planning; the raised floor of 140 assumes today's count is 136, so CI must confirm it.
- Reduced for the size of the change: no research fan-out, no advisor consult, no full deepen fan-out.

### Decisions
- Reuse ALL_SUITES (already read from HEAD) instead of a second git call; a failed listing already stops the runner with exit 2.
- Add rows T5d to T5g to the existing T5 block and raise the parent floor from 136 to 140. No new suite, table edit or bound change.
- Apply the #13060 patch as it is.
- Correct the stale comments, including one in scripts/lint-orphan-test-suites.sh.

### Components Invoked
- soleur:plan, soleur:plan-review, soleur:deepen-plan

## Operator Constraints

- constraint: This machine is often overloaded: heavy suites run in CI, only light guards run here.
- constraint: NEVER fix a slow test by raising its timeout or bound.
- constraint: tenant-integration is required and flakes. Re-run at most once, in a quiet moment; never raise the timeout.
- constraint: Technical forks go to the CTO agent, not to me. Do not use an admin merge.
- constraint: After each merge, comment the before and after numbers on 11556.
- ci-is-the-gate: This machine is often overloaded: heavy suites run in CI, only light guards run here.

## Review Phase

- Panel head: bcd089d60fc4b7f1cd534c8fe9b035ebdd19cdf4. Tier: none (plan, reason declared). Class: code. 10 of 10 seats returned.
- Findings: 0 P1, 1 P2, 23 P3 raw; dedup: 24 raw -> 14 unique.
- structural-cause roll-up: the rows checked how many git processes run, not what the scan reports (TDR-1, TDR-2). test-design-reviewer found it.
- class=sibling shapes round=0 class-fix=landed run-time-binding=yes: T5d and T5e run the real runner and check exit code, count and names.

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| TDR-1 (P2), TDR-2 | row checks the call count, not the report | test-design-reviewer | review fix commit |
| F1, PR-4, CQA-2, TDR-3, SE-2 | `./` spelling reports every suite | architecture-strategist, pattern-recognition-specialist, code-quality-analyst, test-design-reviewer, structural-enumeration | review fix commit |
| GHA-1, SE-4 | report says "NOT git-tracked" for a staged file | git-history-analyzer, structural-enumeration | review fix commit |
| PR-1 | T5 wording describes the retired scan | pattern-recognition-specialist | review fix commit |
| PR-2 (pre-existing) | registration gate header says `git ls-files` | pattern-recognition-specialist | review fix commit |
| CQA-1 | false "double-count" reason in the lint comment | code-quality-analyst | review fix commit |
| CQA-3 | "2 s and more" overstates the measurement | code-quality-analyst | review fix commit |
| CQA-4 | mutant row 3 omits rows | code-quality-analyst | review fix commit |
| F2, SE-1 | HEAD moved back mid-run is silent; plan did not say so | architecture-strategist, structural-enumeration | plan sentence |
| PO-1 | one after-run could mislead | performance-oracle | AC7 comment quotes two or more runs |
| GHA-2, SE-3 | quoted names, injected list with an outside directory | git-history-analyzer, structural-enumeration | wontfix: no such file or caller; the quoted name is now loud, it was silent before |
| CS-1, CS-2 | `git` wrapper could be `GIT_TRACE` | code-simplicity-reviewer | wontfix: a wrapper counts starts without depending on the trace text |
| PR-3, TDR-5 | block indent; floor comment has no measured count | pattern-recognition-specialist, test-design-reviewer | wontfix: both indent styles exist in the file; CI ran the floor green on the panel head |
| TDR-4 (pre-existing) | no row covers the `find` arm or the end-of-run call | test-design-reviewer | wontfix: advisory report, and the plan keeps this change small |

### Fix round 1 (3ba17e662f, 7 of 7 seats)

0 P1, 1 P2, 12 P3 raw; dedup: 13 raw -> 8 unique.
class=several readers round=1 class-fix=landed run-time-binding=yes: T5e read the index while the runner reads HEAD; both now read HEAD.

| raw finding | canonical defect key | reporting seat(s) | planned fix commit |
|---|---|---|---|
| TDR2-1 (P2), A2, PR-6 | T5e lists tracked suites from the index | test-design-reviewer, architecture-strategist, pattern-recognition-specialist | second review fix commit |
| TDR2-2 | no row covers the `find` arm or a file that exists on disk | test-design-reviewer | T5d now goes through a `find` stand-in (also closes half of TDR-4) |
| TDR2-3 | no privileged suite in T5d | test-design-reviewer | second review fix commit |
| SS-1, PR-7 | T5d comment said "any spelling" | security-sentinel, pattern-recognition-specialist | second review fix commit |
| PO-2 | AC7 presupposes a CI gain | performance-oracle | AC7 and Phase 6 reworded |
| CQA-5 | mutant row 2; temp file named in the plan | code-quality-analyst | second review fix commit |
| A1, P3-1, P3-2 | plan and gate-header wording | architecture-strategist, git-history-analyzer | second review fix commit |
| PR-5 (pre-existing) | `infra-validation.yml` comment says `git ls-files` | pattern-recognition-specialist | wontfix here: a comment in a workflow this PR does not touch |

### Verification pass (eae7c8ab27, one seat)

0 P1, 0 P2, 2 P3. Both fix commits close their findings. 16 variants for the 11 mutant rows each turned the named row red.

- V-1 (P3), wontfix: the `find` stand-in ignores its arguments, so a wrong path or name pattern in the scan's `find` call passes the rows. This PR does not change that call.
- V-2 (P3), corrected above: the raw count of fix round 1.
