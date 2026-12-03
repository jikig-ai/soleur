---
title: An absent required check reads as an idle merge-queue wait
date: 2026-12-03
category: workflow-issues
module: plugins/soleur/skills/ship (Phase 7)
tags: [merge-queue, cla, startup-failure, phase7, diagnosis]
issues: ["#13415", "#13445"]
---

# Learning: an absent required check reads as an idle merge-queue wait

## Problem

PR #13415 was armed for auto-merge at 08:58Z on 2026-12-03 and merged at 12:14Z. The required
`cla-check` and `cla-evidence` contexts never reported on its head, because every
`pull_request_target` workflow in the repository had failed at startup since about 07:54Z (#13445).

The Phase 7 poll saw an armed PR with nothing pending and no queue entry. Its queue wait expired and
pushed a sync in the middle of the outage. A sync cannot re-run a startup failure, so it only cost a
CI cycle. The agent then read the logs of checks that are not required. The missing CLA contexts were
found at 10:27Z, and the close/reopen at 10:31Z re-ran all CI on the head.

## Key insight

In queue mode, "nothing pending, not queued" can mean a required check that will never arrive.
Before syncing or reading any log, compare the base branch's required set with what actually
reported on the head. A failing check that is not required never explains a PR staying out of the
queue.

## Prevention

- **Shipped in the same PR (Ref #13445):** a read-only probe,
  `plugins/soleur/scripts/required-absent-startup-failure.sh`, prints one
  `SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE state=<hit|none|error> ...` line. Both Phase 7 fences
  (`ship/SKILL.md` and `merge-pr/SKILL.md` §5.2) run it at queue-wait expiry, before the fallback
  sync. On `state=hit` they print `[ship.phase7.required_absent_startup_failure]`, exit the poll
  without syncing, and point at the startup_failure bullet of
  `plugins/soleur/skills/ship/references/ready-run-wait.md`. Contract: the plan's Phase 1 and
  Guard 1 (`knowledge-base/project/plans/2026-12-03-chore-retro-13415-ci-gate-token-phase7-absent-checks-plan.md`).
- **The probe's fail direction is today's behaviour.** `none` and `error` both fall back to the
  sync, so a missed stop costs one CI cycle, not a stranded PR.
- **What the probe does not cover:** a required run that was cancelled, not `startup_failure`, also
  leaves its context absent (the plan's Sharp Edges, known gap). For that shape, and for any
  `queue_wait_expired` line, run step 1 of "Armed and green but never enqueued" in
  `plugins/soleur/skills/ship/references/merge-queue-dequeue.md` first: list the required contexts
  and mark each one present-passing, failing, pending or absent on the head.
