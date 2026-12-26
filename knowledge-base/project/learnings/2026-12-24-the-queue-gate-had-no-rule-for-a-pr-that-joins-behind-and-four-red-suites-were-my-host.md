---
title: The queue gate had no rule for a PR that joins behind, and three of four red suites were my host
date: 2026-12-24
category: workflow-issues
module: apps/web-platform/infra
tags: [merge-queue, ack-destroy, terraform, test-environment, host-state, shellcheck, inngest, runbook]
issue: 12158
pr: 14562
---

# Learning: the queue gate had no rule for a PR that joins behind, and three of four red suites were my host

## Problem

PR #14562 deleted one repo secret through its own merge apply. It carried `[ack-destroy]`, and an ack covers every
destroy in the same push, so nothing else could share that push.

**The queue gate.** Gate G6 in that PR's plan (`knowledge-base/project/plans/archive/20261223-210324-2026-12-22-feat-flip-read-token-tier-b-cutover-pr2-plan.md`) said:
read every queue entry before the merge command and again right after enqueueing. If a check fails after enqueueing, dequeue and start again. PR #14613 changes `apps/web-platform/infra/sentry/`, an apply push
path. It joined the queue behind ours. We dequeued, enqueued again, and it joined behind us again. On a busy queue that may
never end.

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

The push to `main` carried our one commit, and the apply destroyed exactly one resource (run 51562837430).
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

**The cleanup PR (#14647).** Its review asked what to do when an `[ack-destroy]` apply is refused, skipped or
displaced. The rulings answered with new steps: run the repair again, then dispatch the workflow (rows R3, A3, A5, V-2 and V-3
of that PR's `decision-challenges.md`). Three rounds of rulings and fixes built on those steps. The first escalated panel then found that
`apply-web-platform-infra-red-run.md` already owns that state. Its "Re-running" section is the only way to a new apply,
and #13223 made it a reviewed route when it took the unreviewed dispatch out of the alert text. Rows W-1 to W-3 withdrew the
steps and put a pointer in their place.

## Key Insight

A gate that reads a moving queue needs a rule for each moment of arrival. For an entry that joins after ours, the useful
question is "can it share our push?". Presence alone is the wrong test, because only the other
author controls it.

A red suite on an unrelated diff is a claim about the host until the cause is removed and the suite turns green. "It also
fails on `main`" shows only that the diff is innocent. It does not name the cause.

A new procedure for a failure state is a claim that no file owns that state yet. A ruling does not test that claim: the
question put to the CTO agent did not name the red-run runbook, so the answer could not weigh it.

## Prevention

- For an entry that joins behind an `[ack-destroy]` PR, follow the paragraph "An entry that joins BEHIND an acked PR" in
  `apply-web-platform-infra-job-rationale.md`. Read the queue settings live; they can change.
- For a local red on files that the diff does not touch, name the cause, remove it, and run again. Until then, write "mechanism shown", not "proven".

- Before you write a step for a failed, skipped or displaced run, or ask for a ruling on one, search the runbooks for the
  workflow's file name and for the command the step would use. If a file owns the state, link to it. Name that file in the ruling request.

## Session Errors

1. **New runbook steps contradicted the red-run runbook.** Recovery: rows W-1 to W-3 withdrew them. **Prevention:** the
   search in the last bullet above. The matching rule for the review skill's fix rounds is on #12158 for the next PR,
   because this PR may hold only its own cleanup, runbook text and learnings (ruling D6).
2. **The affected gate was started before the text was final.** Each later fix made its result stale, so every run was stopped and none counts.
   Recovery: run it once on the final tree. **Prevention:** start the affected gate after the last content commit, not
   beside a review round.
3. **A guard read a brief as a commit.** A shell call that held "git" and "commit" inside a heredoc was refused. Recovery:
   write the text with the Write tool and run the command in its own call. **Prevention:** keep prose out of shell calls.
4. **The first draft said "proven" for causes that were only shown.** Recovery: the review split the table into removed and
   shown causes. **Prevention:** the "mechanism shown" wording in the second bullet above.
5. **The planning step ran two review seats and no suite.** Recovery: the full panel read the diff. **Prevention:** none
   needed; it was a choice for four deleted lines.
6. **GitHub was unreachable for a moment.** Recovery: one retry. **Prevention:** none; it was transient.

## Related

- `2026-12-02-my-queue-read-checked-one-entry-and-called-it-the-queue.md`: read every entry. This file adds what to do about a late one.
- `workflow-patterns/2026-11-07-a-cleanup-pr-owes-its-counts-to-the-merged-tree-and-its-premises-to-a-fresh-read.md`: the general class of stale premises and local non-verdicts.
- Open test defects behind the four suites: #14614 (live pid 4242 and the one-day certificate), #14506 (ShellCheck 0.12), #14557 (`leak` in `PATH`).
