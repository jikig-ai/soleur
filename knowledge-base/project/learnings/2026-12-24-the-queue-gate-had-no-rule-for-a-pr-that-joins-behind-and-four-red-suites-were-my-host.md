---
title: The queue gate had no rule for a PR that joins behind, and three of four red suites were my host
date: 2026-12-24
category: workflow-issues
module: apps/web-platform/infra
tags: [merge-queue, ack-destroy, terraform, test-environment, host-state, shellcheck, inngest]
issue: 12158
pr: 14562
---

# Learning: the queue gate had no rule for a PR that joins behind, and three of four red suites were my host

## Problem

PR #14562 deleted one repo secret through its own merge apply. It carried `[ack-destroy]`, and an ack covers every
destroy in the same push, so nothing else could share that push.

**The queue gate.** Gate G6 in that PR's plan (`knowledge-base/project/plans/archive/20261223-210324-2026-12-22-feat-flip-read-token-tier-b-cutover-pr2-plan.md`) said:
read every queue entry before the merge command and again right after enqueueing. If a check fails after enqueueing, dequeue and start again. PR #14613 changes `apps/web-platform/infra/sentry/`, an apply push
path. It joined the queue behind ours. We dequeued, enqueued again, and it joined behind us again. The gate had no other
answer than to dequeue each time, and on a busy queue that may never end.

**The red suites.** Four local suites failed on the PR's tree. None of the failures came from the diff: three came from this host, one from a
race in its own fixture.

## Solution

**Queue.** A ruling asked what the late entry could change, not whether it was there. It kept our place
on three facts:

- it was behind us, and the queue built one entry at a time (`maximumEntriesToBuild` 1, `maximumEntriesToMerge` 3, read
  on 2026-12-24);
- it had no build of its own;
- its infrastructure files belong to a separate Terraform root and state. This turned out to be no protection:
  `apply-sentry-infra.yml` reads `[ack-destroy]` from every commit of a push, so a shared push would have acked its
  destroys too.

We kept our place. The push to `main` carried our one commit, and the apply destroyed exactly one resource (run 51562837430).
The dissent is on record: a strict reading of G6 says dequeue. Looking back, only the first two facts decided it. With one build at a time, the later entry gets no checks until ours has landed, so the merge limit of 3 cannot
group them.

**Suites.** Each red got a named cause, not the word "flake". For the first two the suite was run again with the cause removed
and turned green. For the last two only the mechanism was shown:

| Suite | Cause | Evidence |
|---|---|---|
| `feature-orchestrator-graph.test.sh` | a live process owned id 4242, which the fixture hard-codes as its child | 616 passed, 0 failed in a fresh process namespace |
| `format-lint-gate.test.sh` | a `PATH` entry held `gitleaks`, and the test greps the environment for `leak` | red with the entry, green with it taken out of `PATH` |
| `pr-overlap-preflight.test.sh` | ShellCheck 0.12.0 is installed here and reports SC2209 on `TO_BIN=timeout` | the same content is green in CI with its own version; not run again here without 0.12.0 |
| `inngest-host.test.sh` | a race in the fixture, not host state: a one-day certificate was checked in the second it was made | `-checkend 86400` says "will not expire" in that second and "will expire" two seconds later; the suite was not run again with a shorter-lived certificate |

## Key Insight

A gate that reads a moving queue needs a rule for each moment of arrival. For an entry that joins after ours, the useful
question is "can it share our push?". Presence alone is the wrong test, because only the other
author controls it. Write that rule before the merge, with the queue settings beside it.

A red suite on an unrelated diff is a claim about the host until the cause is removed and the suite turns green. "It also
fails on `main`" shows only that the diff is innocent. It does not name the cause.

## Prevention

- For an entry that joins behind an `[ack-destroy]` PR, follow the paragraph "An entry that joins BEHIND an acked PR" in
  `apply-web-platform-infra-job-rationale.md`. Read the queue settings live; they can change.
- For a local red on files that the diff does not touch, name the cause, remove it, and run again. Until then, write "mechanism shown", not "proven".

## Related

- `2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`: read every entry. This file adds what to do about a late one.
- `workflow-patterns/2026-11-07-a-cleanup-pr-owes-its-counts-to-the-merged-tree-and-its-premises-to-a-fresh-read.md`: the general class of stale premises and local non-verdicts.
- Open test defects behind the four suites: #14614 (live pid 4242 and the one-day certificate), #14506 (ShellCheck 0.12), #14557 (`leak` in `PATH`).
