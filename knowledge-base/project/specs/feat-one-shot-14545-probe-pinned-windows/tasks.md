---
lane: single-domain
plan: knowledge-base/project/plans/2026-12-23-fix-probe-pinned-windows-range-overlap-plan.md
issue: 14545
---

# Tasks: pin the PR-B precondition probe's windows

Write each phase's failing rows before its code. Never `git stash`, never pkill with the full-command-line flag,
no workflow dispatch, no live probe run, no edit to the archived 20261222-145839 spec directory.

## 1. `scripts/regenerate-shard-manifest.py`

- [ ] 1.1 Unit rows in `plugins/soleur/test/regenerate-shard-manifest.test.sh` (plan Phase 3), run red
- [ ] 1.2 `PINNED_LIST_LIMIT`, `PinnedWindowError`, `pinned_candidates()` (tab-separated rows, each id once)
- [ ] 1.3 `run_disqualifier(..., pinned=False)` raises on green legs with missing live artifacts, and on
      a run whose leg count differs from today's
- [ ] 1.4 `qualifying_runs(..., after=None)`: oldest N past the id, returned newest first; docstring
- [ ] 1.5 Raise that suite's `MIN_CASES` to its exact count

## 2. `scripts/followthroughs/serial-source-ready-14252.sh` and its `.test.sh`

- [ ] 2.1 Move fixture ids to cutoff + 1 upward; run-list fixtures are tab-separated `id status conclusion`;
      update the stub argv, both H1 calls, the PASS row's argv assertion and the file's header text
- [ ] 2.2 Add the rows of the plan's Phase 3 table, run red
- [ ] 2.3 Cutoffs in `WINDOWS`; select both windows before judging; `pinned window lost` class (exit 3)
- [ ] 2.4 Mid-sweep loss becomes exit 3
- [ ] 2.5 Per-run values, separation rule, noise lines in `summary`
- [ ] 2.6 Header: windows, drift rule, exit codes, pointer to P1
- [ ] 2.7 Raise `MIN_CASES` to the exact count

## 3. Verify

- [ ] 3.1 Both suites, `scripts/guard-vacuity-floor.test.sh`, and
      `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main`
- [ ] 3.2 Apply each matrix mutation to a scratch copy; record the red row in the PR body
- [ ] 3.3 Affected gate, then CI's required `test` check on the pushed head
- [ ] 3.4 PR body: `Ref #14545`, `Ref #14252`, no closing keyword, merge hold stated

## 4. Merge hold

- [ ] 4.1 Do not merge, queue or arm auto-merge until the unchanged probe's first 5v5 look is recorded on #14545
- [ ] 4.2 Exit 1: merge, then amend #14545's body (plan "On Merge Only"), follow-through line byte-identical
- [ ] 4.3 Exit 0: close the PR unmerged
