---
title: A fix for a time limit repeated a curl trap that was already written down
date: 2026-12-29
category: integration-issues
module: bastion connector, review fix rounds
tags: [curl, retry, sentry, fix-round, runbook, learnings]
issue: '#12868'
pr: '#14943'
---

# Learning: A fix for a time limit repeated a curl trap that was already written down

## Problem

The bastion's id sender (`send()` in `apps/web-platform/infra/bastion-connector.sh`) could outlast its unit's 60 s start limit. A review fix added
`--retry-max-time 10` to its `curl -sf --retry 1`. With that flag, a 429 whose `Retry-After` is longer than the time left makes curl skip the retry and exit 0,
even with `-f` (measured on curl 8.23 and 8.18). A throttled id then read as sent, and the replace guard that relies on the id would have waited for one that never
arrived.

`2026-09-21-curl-retry-flags-turn-a-throttled-emit-into-success-and-my-stubs-were-looser-than-the-code.md` describes the same flag, the same exit code and the
same kind of signal. The fix was written without a search of the learnings.

## Solution

`send()` no longer reads curl's exit code. It counts an event as sent only when `-w '%{http_code}'` prints 200, which is also what Sentry's SDK documentation tells
senders to check. The test's stand-in curl prints a code, and a row sends a 429 with exit 0.

## Key Insight

- A learning that only sits in the learnings folder does not reach the person who writes a small fix. A review fix gets no plan and no research step, so it is the
  change most likely to repeat a recorded trap. Search the learnings for the tool and the flag before adding one.
- When the absence of a signal is the alarm, read the server's answer, not the client's exit code.
- A remedy sentence written in a fix round is a claim about another document. Three of mine contradicted the runbook, workflow or script they pointed to; replacing
  the steps with a pointer to the file that owns them closed the finding for good.

## Session Errors

1. **`--retry-max-time` turned a throttled send into success.** Recovery: judge by HTTP 200 (`a0db3a63ed`). **Prevention:** the bullet added to
   `risk-tier-and-fix-rounds.md`. No repo check covers the class (null guardrail): a lint could refuse `--retry-max-time` on a sender whose exit code is its verdict.
2. **Two remedies contradicted their own source**: an unconditional `reinstall_generation` bump, and a "settled" state that a warned boot can never reach.
   Recovery: point to the owning runbook (`ce92bd9d54`). **Prevention:** the existing fix-round rule "search the project's runbooks … link to it"; apply it to
   every sentence that tells the reader to act, not only to new steps.
3. **"Or change that line in the same PR" forgot which checkout runs the script**: the drain keeper runs from `main`. Recovery: filed as #14960, because the review
   cap was reached. **Prevention:** before writing "change X in the same PR", read which ref the workflow that runs X checks out.
4. **A count ratchet read 443 instead of 437 during a merge.** Git lists an unmerged file once per stage, so a tracked-file scan counts it three times. Recovery:
   stage the resolved files and run it again. **Prevention:** `git add` the resolutions before running any repo-wide count.
5. **The ratchet lane got no verdict**: its `workflow-consumers` member was killed at 900 s with load 67 on 16 cores. Recovery: run it again on the final head.
   **Prevention:** ship's lane steps wait for the load first; do not start the lane beside eleven review seats.
6. **`terraform-target-parity.test.ts` failed on a 5 s per-test limit under load.** Recovery: `bun test --timeout 60000`, 624 of 624. **Prevention:** read a
   timeout as unmeasured, and re-run with a longer limit before calling it a failure.
7. **The issue filing was refused once** for a user-impact line that named no user surface. Recovery: `meta/machinery`. **Prevention:** one-off.
