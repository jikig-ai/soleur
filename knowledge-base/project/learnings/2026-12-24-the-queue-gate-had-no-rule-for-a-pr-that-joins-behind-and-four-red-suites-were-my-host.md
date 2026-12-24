---
title: The queue gate had no rule for a PR that joins behind, and four red suites were my host
date: 2026-12-24
category: workflow-issues
module: apps/web-platform/infra
tags: [merge-queue, ack-destroy, terraform, test-environment, host-state, shellcheck, inngest]
issue: 12158
pr: 14562
---

# Learning: the queue gate had no rule for a PR that joins behind, and four red suites were my host

## Problem

PR #14562 deleted one repo secret through its own merge apply. It carried `[ack-destroy]`, and an ack covers every
destroy in the same push, so nothing else could share that push.

**The queue gate.** Gate G6 said: read every queue entry before the merge command and again right after enqueueing. If a
check fails after enqueueing, dequeue and start again. PR #14613 changes `apps/web-platform/infra/sentry/`, an apply push
path. It joined the queue behind ours. We dequeued, enqueued again, and it joined behind us again. The gate had no other
answer than to dequeue each time, and on a busy queue that may never end.

**The red suites.** Four local suites failed on the PR's tree. None of the failures came from the diff.

## Solution

**Queue.** A ruling asked what the late entry could change, not whether it was there. Three facts settled it:

- it was behind us, and the queue built one entry at a time (`maximumEntriesToBuild` 1, `maximumEntriesToMerge` 3, read
  on 2026-12-24);
- it had no build of its own;
- its infrastructure files belong to a separate Terraform root and state, which our ack cannot reach.

We kept our place. The push to `main` carried our one commit, and the apply destroyed exactly one resource (run 51562837430).
The dissent is on record: a strict reading of G6 says dequeue. All three facts were needed. The merge limit is 3, so being
first in the queue does not by itself mean landing alone.

**Suites.** Each cause was proven by removing it, not by calling the failure a flake:

| Suite | Host state | Proof |
|---|---|---|
| `feature-orchestrator-graph.test.sh` | a live process owned id 4242, which the fixture hard-codes as its child | 616 passed, 0 failed in a fresh process namespace |
| `format-lint-gate.test.sh` | a `PATH` entry held `gitleaks`, and the test greps the environment for `leak` | red with the entry, green with it taken out of `PATH` |
| `pr-overlap-preflight.test.sh` | ShellCheck 0.12.0 is installed here | the same content is green in CI with its own version |
| `inngest-host.test.sh` | a one-day certificate was checked in the second it was made | `-checkend 86400` says "will not expire" in that second and "will expire" two seconds later |

## Key Insight

A gate that reads a moving queue needs a rule for each moment of arrival. For an entry that joins after ours, the useful
question is "can it share our push, or be reached by our ack?". Presence alone is the wrong test, because only the other
author controls it. Write that rule before the merge, with the queue settings beside it.

A red suite on an unrelated diff is a claim about the host until the cause is removed and the suite turns green. "It also
fails on `main`" shows only that the diff is innocent. It does not name the cause.

## Prevention

- In a plan with an `[ack-destroy]` merge, give the queue gate three outcomes. Ahead of us, or able to share the push: wait
  or dequeue. Behind us, not built, and in a separate Terraform root and state: keep the place and record why. Anything else: ask for a ruling.
- Read `maximumEntriesToBuild` and `maximumEntriesToMerge` live. They are settings and can change.
- For a local red on files that the diff does not touch, name the host state, remove it, and run again.

## Related

- `2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`: read every entry. This file adds what to do about a late one.
- `workflow-patterns/2026-11-07-a-cleanup-pr-owes-its-counts-to-the-merged-tree-and-its-premises-to-a-fresh-read.md`: the general class of stale premises and local non-verdicts.
- Open test defects: #14614, #14506, #14557, #14559, #13330.
