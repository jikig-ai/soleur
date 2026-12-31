---
title: "I pinned the workflow's text for three rounds when the suite could count its own rows"
date: 2026-12-31
category: test-failures
module: apps/web-platform/test/infra/egress-chain, .github/workflows/egress-chain-measure.yml
issue: 14436
pr: 15033
tags: [ci, measurement, guards, run-time-binding, review-rounds, memory, draft-ci]
---

# Learning: let the suite count its own rows, and let the job compare the count

## Problem

The jobs of `egress-chain-measure.yml` run a suite of rows and must be red when one row fails. Review found that they could
turn green with a failed row. I fixed that with tests that read the workflow file, and the next round found another way past
those tests:

| Round | What was open | My fix |
|---|---|---|
| 1 | neither the exit codes nor a missing `if` was held | tests on two of the three steps |
| verification | the third step was missing; a reset of the code in the middle of a line went unseen | a test over all jobs and steps |
| escalated 1 | the tests held the workflow's text, not the link between a row and its job | the run-time count below |
| escalated 2 | a second row under an old id would leave the count as it is | row ids must be unique |

Each finding was real. None of them could occur in the server's code, and together they cost two full panels.

## Solution

Each suite prints one line, `EGRESS_ROWS suite=<premise|session> passed=n/total`. A separate step of the job reads the line and
fails unless it is there and `n` equals `total`. The suite's own exit code no longer has to survive every pipe, `if` and
reset between the row and the job.

Two details made the line reliable:

- `process.exit` drops output that a pipe has not taken yet (64 KiB). The suites exit in the callback of a last
  `process.stdout.write("")`.
- The line counts the ids that were planned, so a row that never ran lowers `n`.

## Key Insight

1. **"Can the real run enforce this?" was the first question, and I answered it wrongly twice.** The class ledger in
   `risk-tier-and-fix-rounds.md` asks for `run-time-binding=`. I wrote `no` in rounds 1 and 2, with the reason that the test
   covers every job and step. That is a statement about the test, not an answer. The answer was yes: the suite knows which
   rows passed, and the job can read it. Before writing `no`, name what the running program would have to print.
2. **A memory number needs the moment it was taken.** The first record said "73 MB live heap while 11 bodies were held". No
   collection had finished after the last body arrived, so the number was older than the full load. The row now prints
   `collectionsSinceAllArrived`, and 0 means that the live heap at full load was not measured. Peak memory is not affected.
3. **A runbook must not read a missing log line as proof.** One text said that a missing kernel line rules out a kill for lack
   of memory. Nobody had shown that such lines reach the log store. The text now names an event that does arrive.

## Session Errors

1. **A new test read a file outside the app and was not in `test/repo-wide-suites.ts`.** Fourteen seats, a verification seat,
   two more panels and a green draft CI did not show it: the check is in `test`, which a draft skips. Recovery: `4fe78b8ec5`.
   **Prevention:** the rule exists (`risk-tier-and-fix-rounds.md`, "brief it on the repo-global ratchets by name"), and I did not
   run it. Null guardrail, unwired: `test/repo-wide-containment.test.ts` takes seconds and `scripts/pre-push-ratchet-lane.sh` does
   not run it. Proposal: a member of that lane that fires when the diff adds or changes a file in `apps/web-platform/test/`, and
   that skips with a printed reason when `node_modules` is missing.
2. **I pushed `da884b0fa9` before reading the verdict of the ratchet lane, and it was red.** Recovery: `f6a63fb3b2`.
   **Prevention:** put the push behind the verdict in the same command (`grep -q "RATCHET_LANE verdict=PASS" log && push`). The
   later pushes did this, and one of them held back a red run.
3. **A rename left an old name in `memory-peak-container.mjs`, which no unit test runs.** CI showed it. Recovery: fix round 1.
   **Prevention:** after a rename, search for the old name in the whole harness, and run the scripts that only CI runs.
4. **The wide local run was stopped because the computer ran low on memory.** It gives no result for the suites after
   `apps/web-platform`. **Prevention:** record it as "no result", never as a pass; CI runs them when the pull request leaves draft.
5. **I reported that the GitHub API limit had been reset when it had not.** `gh api rate_limit` showed a full allowance while
   calls still failed. **Prevention:** make one real call before saying that a limit is over.
6. **A ruling quoted a range that no recorded run showed ("189 to 292").** Recovery: the runs were looked up and the text reads
   184 to 292. **Prevention:** a number in a ruling needs the name of its run beside it.
7. **The owner's hold was recorded for the branch of the first pull request, but it is about the second.** The merge hook now
   refuses the first one. Recovery: only on the owner's word. **Prevention:** when one brief leads to two pull requests, record the
   hold when the branch it is about exists.
8. **One test of `main` timed out at 16 s in a loaded run and passed alone.** One database clean-up timed out in CI in the same way.
   **Prevention:** run the one test again before calling it either a fault or noise. One-off.

## Tags

category: test-failures
module: apps/web-platform/test/infra/egress-chain
