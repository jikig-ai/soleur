---
title: "An outer time limit decides which failure the inner fallback ever reaches"
date: 2026-12-28
category: logic-errors
module: apps/web-platform/server/resolve-untrusted-content-flags
issue: 10194
pr: 14860
adr: ADR-287
tags:
  - feature-flags
  - timeouts
  - runbook-wording
  - review-fix-rounds
---

# Learning: an outer time limit decides which failure the inner fallback ever reaches

## Problem

The flag read for the untrusted-content labels has two layers. Inside, `lib/feature-flags/server.ts` retries Flagsmith and then falls back to the environment mirror. Outside, `resolveUntrustedContentFlags` stops waiting after 2 seconds and answers "off". The runbook and the comments had to say what an operator sees when Flagsmith fails. That text was wrong three times:

1. The first version did not separate the failures at all.
2. The first fix, taken from a review seat's suggestion, said that a Flagsmith failure uses the mirror and never raises `flag-unresolved`. That is true only when Flagsmith answers with an error quickly. An unreachable Flagsmith is retried for 3 seconds or more, so the 2 second limit wins: the answer is "off" and `flag-unresolved` is raised.
3. The second fix said that an unreachable Flagsmith "counts as off". The verification seat showed that this holds only for a read that hits the limit. The failed fetch then stores the mirror for 5 seconds, and a read in that time uses the mirror and raises nothing.

No behaviour was wrong. Only the sentences were.

## Solution

Write the failure text from a table, not from one path through the code. The rows are the Flagsmith and role-query failures; a thrown or hung tenant client also gives "off" with `flag-unresolved`, and stores nothing. The columns are its elapsed time against the outer limit, what the caller gets, which event is raised, and what the next caller gets from the cache.

| Inner failure | Time | This read | Event | Reads in the next 5 s |
|---|---|---|---|---|
| Flagsmith answers with an error | under 2 s | mirror | op `flagsmith.getIdentityFlags` | mirror |
| Flagsmith unreachable or slow | over 2 s | off | `flag-unresolved`, then op `flagsmith.getIdentityFlags` (debounced) | mirror, no `flag-unresolved` |
| `users.role` query error | under 2 s | prd segment | op `role-read` | not stored by this fault |

The last column of row two is in this file and in the spec's review ledger. The runbook section that this PR adds, and the comment in `resolve-untrusted-content-flags.ts`, give only the first read.

## Key Insight

When a time limit sits around a call that has its own retries and fallback, the fallback is reachable only for failures that finish inside the limit. Add up the retries before saying "on failure it uses X". Then ask what the next caller gets, because the abandoned call keeps running and fills the cache.

A correction to failure text needs the same trace as the first version. A seat's suggested sentence describes the path that the seat traced.

## Session Errors

- **`untrusted-content-eval.test.ts` broke when a type union was wrapped over several lines, and no local list named it** — Recovery: fixed after the pattern seat found it. Prevention: already written in `risk-tier-and-fix-rounds.md` (compute the test set again after every fix, with `git grep -l` for tests that read the source as text).
- **The failure text was wrong in two fix commits** — Recovery: corrected, then the rest recorded. Prevention: the bullet routed to `risk-tier-and-fix-rounds.md` with this learning.
- **A plan step, a task line and one plan line kept the old order after the board flag read moved, and another plan line still called `labelAsData` optional** — Recovery: two fixed, two recorded in the ledger. Prevention: covered by the `soleur:work` rule that "propagated" is a measurement; grep the subject ("flag read"), not the old sentence.
- **The first planning session stopped with nothing on disk** — Recovery: the research was redone. Prevention: `soleur:plan` already writes its file before the research; one-off.
- **The first CTO ruling on board write results was wrong for those tools and was corrected (R9)** — Prevention: name the exact tool file in the ruling request.
- **A verification seat was started before its brief existed, because a heredoc in the call that wrote the brief was refused by the commit hook** — Recovery: wrote the brief with the Write tool and sent the seat a message. Prevention: write the brief in its own step and spawn the seat only after that step returns.
- **Pushes, comments and tally commands were refused while a commit was unpushed** — Recovery: scan, push, then the rest. Prevention: hook-enforced already.
- **A timing test failed at machine load above 40** — Recovery: none; its code is not changed and CI decides. Prevention: one-off.
- **The settings deny reading `.env` files, so the flag comment in `.env.example` was not checked** — Prevention: none needed; the PR body says so.

## Related

- [ADR-287](../../engineering/architecture/decisions/ADR-287-untrusted-content-annotate-not-block-heuristic-first.md), addendum 2026-12-28
- #10194, #10195, #14871, epic #9601
