---
title: A reused deny message carried a false clause into its new trigger
date: 2026-12-07
category: logic-errors
module: destructive-command-guard
tags: [destructive-command-guard, bound-deadline, review, fix-round, hooks]
pr: 13614
---

# Learning: a reused deny message carried a false clause into its new trigger

## Problem

PR #13614 made the destructive-command guard deny with rule id `bound-deadline` (retryable) when only a
clock stopped the check and nothing it read matched. The fix round then found a real, older allow bug (F4):
when the `phys_walk` check process failed, a path was resolved under `/`, so `rm -rf ~` was allowed. The F4
fix reused `deny_deadline` for the walk failure. That helper's fixed sentence says the guard "ran out of
time" and "nothing in the part it read was recognised", and both are false for a walk failure. A verify
pass caught it, not a test, because the row asserted only the new terms it added.

## Solution

- `deny_deadline` takes an optional third argument that replaces the whole clock sentence. The WALK_FAIL
  call passes a true one: a path could not be resolved because a check process failed.
- The R8-walk-other row now asserts that the clock wording is ABSENT, as well as the new terms present.
- `eff_home` sets WALK_FAIL when HOME is unset and the passwd lookup returns nothing (the same class: a
  failed check process must make a target more protected, never less).
- The census list in the test (closed list of reviewed deny lines) was updated in the same edit, so the
  wording change cannot drift from the census.

## Key Insight

When a message helper is reused for a new trigger, every fixed clause in it becomes a claim about the new
trigger. Assert the clauses that must be absent, not only the ones you added: a positive `contains()` passes
for the true message and for the false one alike.

## Session Errors

1. **The worktree was rebased before planning, so the first push needed `--force-with-lease`.** Recovery: force-with-lease. **Prevention:** none needed; expected after a rebase.
2. **markdown-lint.sh skips knowledge-base/project/.** Recovery: ran markdownlint-cli2 directly. **Prevention:** run markdownlint-cli2 on knowledge-base/project/ paths.
3. **The first Scope Check failed deepen-plan gate 4.12.** Recovery: reformatted into the three required tables. **Prevention:** start from the gate's table template.
4. **The list of tests that must fail first was wrong.** Recovery: probed the current hook and corrected the list. **Prevention:** probe before writing the list.
5. **The first planning attempt stopped on an API account error.** Recovery: re-ran. **Prevention:** none (transient).
6. **`seat-liveness.sh --tier panel` was rejected with rc=2.** Recovery: `--tier inherit`. **Prevention:** read the script's usage line before the first call.
7. **A commit chained after `git add` was blocked by the gitleaks simulation timeout.** Recovery: ran `git add` and `git commit` as separate calls. **Prevention:** already hook-enforced; the hook names the fix.
8. **`gh issue create` was blocked twice.** First for `$SP` in `--body-file`, then for a missing user-visible consequence. Recovery: a literal path and `--label meta/machinery`. **Prevention:** already hook-enforced; use literal body-file paths.
9. **A process listing by full command line was blocked as self-matching.** It was blocked twice: once as a command, and once as text inside a heredoc that was writing this learning. Recovery: `proc.sh list_runs`, and the Write tool for the file. **Prevention:** already hook-enforced. Write prose that names blocked commands with the Write tool, not a Bash heredoc.
10. **Fix agent 2 stalled at the 600 s watchdog without a report.** Recovery: verified each item by grep, syntax check and a count-only run. **Prevention:** the watchdog already bounds it; verify a stalled agent's tree, never trust its absence of output.
11. **A mutation run at load 80+ timed out with no verdict.** Recovery: waited for load ~20 and re-ran; both mutants KILLED. **Prevention:** gate heavy local suites on load average (tracked in #13636).
12. **Local shellcheck competed with other work for the machine, and the operator killed it.** Recovery: the operator chose to rely on CI. No SAST receipt exists for the fix diff, and none is claimed. **Prevention:** #13636 (run shellcheck at low priority with a bound, or in CI).
13. **A pre-existing allow bug (F4) surfaced only in the fix round.** Recovery: fixed with RED/GREEN rows R8-walk-*. **Prevention:** when a guard grows a new deny path, enumerate every helper that can fail open (walks, subshells) in the plan.
14. **The F4 fix reused a deny message whose fixed sentence was false for the new trigger.** Recovery: optional replacement-sentence argument and an absence assertion. **Prevention:** review's existing rule (check every causal sentence the diff adds) covers it; assert absence of the old clauses.
15. **Five context compactions.** Recovery: session-state ledgers. **Prevention:** split long one-shot runs at the review-to-ship boundary.

## Tags
category: logic-errors
module: destructive-command-guard
