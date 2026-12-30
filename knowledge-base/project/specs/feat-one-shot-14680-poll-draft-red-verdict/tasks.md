---
feature: fix-merge-poll-draft-red-verdict
issue: 14680
lane: single-domain
plan: knowledge-base/project/plans/2026-12-30-fix-merge-poll-draft-red-verdict-plan.md
---

# Tasks: the merge poll and the draft run's red `test` row

The plan holds the row table, the rulings and the mutation matrix. This list is the order of work.

## 1. Preconditions

- [x] 1.1 Fetch `origin/main`; merge if #14957 landed; re-measure `ship/SKILL.md` against its ceiling.

## 2. Failing tests first

- [x] 2.1 `ship-phase-7-poll-fixtures.test.sh`: default stub answers `n/a reason=no-draft-light`; no expectation outside the V rows changes.
- [x] 2.2 `VSTUB`: `<state>:<reason>` tokens, `mute`, `inflight` (answers by the `--ready-run` argument).
- [x] 2.3 `QGH` check modes `manual_green` and `manual_green_only`.
- [x] 2.4 New V rows from the plan's table; rewrite V6 (hold five ticks, exit on the sixth with `verdict=unread`); update `WANTV`, the mirror token list and `MIN_VERDICTS`.
- [x] 2.5 `ci-head-verdict.test.sh`: the `--ready-run` row function and its mutants; raise `MIN_ASSERTIONS` and `MIN_MUTANTS`.
- [x] 2.6 See the new rows red on the unchanged sources.

## 3. Implementation

- [x] 3.1 `ci-head-verdict.sh`: parse `--ready-run` (verdict only), the green-row branch in `cmd_verdict`, `usage`, header.
- [x] 3.2 `ship/SKILL.md` fence: `hv`, `vunk`, the scan's skip, the neutral tick, the wait's own ask, `verdict=` on the exit line.
- [x] 3.3 Trim the two duplicate comment blocks; leave at least 50 bytes free.
- [x] 3.4 `merge-pr/SKILL.md` fence: the same edit.
- [x] 3.5 Prose: ship "Required-check failure exit", `queue-mode.md`, `ready-run-wait.md`, fixture header.

## 4. Verify

- [ ] 4.1 (poll suite green in shards, 4057 verdicts, 0 fail; resolver row and mutants green; one full run of each still owed) Poll fixture suite (174 s) and resolver suite (371 s), each under `systemd-run --user --scope -p CPUQuota=200% -p MemoryMax=4G`.
- [x] 4.2 `lint-skill-body-budget.py --base origin/main`, `shellcheck`, `lint-guard-contract.py`.
- [ ] 4.3 At ship time: the affected gate and the ratchet lane with load below 16; CI's required `test` check on the pushed head.
- [ ] 4.4 PR body: `Closes #14680`; the scope row on the required-set dwell surfaced, with its follow-up issue if it stays out.
