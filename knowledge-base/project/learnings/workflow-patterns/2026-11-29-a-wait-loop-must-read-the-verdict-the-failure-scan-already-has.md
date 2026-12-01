---
title: A wait loop must read the verdict the failure scan already has
date: 2026-11-29
category: workflow-patterns
module: ship
tags: [merge-queue, phase-7-poll, ci-head-verdict, draft-light, fix-rounds, grep]
related:
  - workflow-patterns/2026-11-29-an-outage-is-not-a-hold-re-read-the-deploy-pin-before-arming-a-merge.md
  - workflow-patterns/2026-11-05-merge-queue-wait-lets-new-gaps-land-mid-drain.md
---

# Learning: a wait loop must read the verdict the failure scan already has

## Problem

The ship Phase 7 poll reads one red `test` row in two places. The failure scan asks `ci-head-verdict.sh` whether the row
is the draft run's, and keeps polling on `pending-full` or `no-run`. The queue wait, lower in the same tick, read the raw
row as "not pending", counted six idle ticks and synced the branch, which cancelled the ready battery it was waiting for
(#13165). Both fences (ship, merge-pr) had it.

## Solution

Reuse the tick's answer in the queue wait: rewrite the `test` row to pending while the verdict is `pending-full`, or
`no-run` for at most `QUEUE_GRACE_TICKS` wait ticks per poll. Clear the answer at the top of every tick, so a tick that
read nothing holds nothing. An absent or failed resolver keeps the old reading.

## Key Insight

When one row feeds two consumers, a fix that teaches the first what the row means leaves the second with the old meaning.
Grep the row's other readers in the same loop before closing the first fix.

Recurred 2026-11-30 in a session that ran the copy from before the fix: [the fix was on main](../workflow-issues/2026-11-30-the-fix-was-on-main-and-my-session-ran-the-copy-from-before-it.md).

## Session Errors

1. **`grep -r --include='*.test.sh'` listed files that did not match, and a loop ran them through `bash`.** Recovery: each
   markdown file stopped at a syntax error before any command, and the script only reads. Cause, measured: the
   `grep-rewrite.sh` hook puts `--exclude=.env` first, so GNU grep includes every unmatched file (#13172).
   **Prevention:** build a list to execute from `git ls-files '*.test.sh'`, print it, then run it.
2. **Three rounds of wording on the same prose.** Each corrected sentence made a new, slightly wider claim (11th tick, "did
   not exist", "retry the read"). Recovery: cut the passage to what the fence prints and link the rest.
   **Prevention:** when a round's findings land on prose again, shorten it instead of qualifying it.
3. **A gate was started before the verification pass returned and killed 80 suites in.** Recovery: fresh gate on the final
   head. **Prevention:** start the gate after the verification pass returns.
4. **The review completion floor failed with every trailer present, and the re-emitted fix-round trailer overclaimed.**
   `completion-floor.sh` reads HEAD's message only. Re-emitting the two empty unpushed commits in the other order fixed that,
   but the fix-round trailer claimed five seats through commits only the verifier had read, and a fix had followed the
   verification pass. Recovery: the full nine-seat panel over every commit since the first fix round.
   **Prevention:** `risk-tier-and-fix-rounds.md` items 4 to 6 already say both; read them before emitting a trailer.
5. **An extracted fence failed `bash -n`.** The `sed` range also matched prose that names the marker. Recovery: the fixture
   suite executes the real fence. **Prevention:** stop at the first end marker.
6. **A commit was blocked because a shell read its script from stdin in the same call.** Recovery: one call for the commit.
   **Prevention:** hook-enforced already.
7. **A review seat hung on a live `gh` call.** Recovery: stopped and resumed. **Prevention:** brief seats with no live calls
   (#12518 already says so).
8. **`ci-head-verdict.test.sh` hit 300 s and 580 s limits with no verdict, and the affected gate ended rc 6** (77 passed, 4
   killed on budget, host load above 100). Recovery: CI's ready battery is the authoritative gate. **Prevention:** none;
   rc 6 is not a pass and was not reported as one.

## Tags
category: workflow-patterns
module: ship
