---
title: My merge-queue read checked one entry and called it the queue
date: 2026-12-02
category: workflow-issues
tags: [merge-queue, ack-destroy, skip-web-platform-apply, terraform, betterstack, canary-retirement]
module: apps/web-platform/infra
---

# Learning: my merge-queue read checked one entry and called it the queue

## Problem

Retiring the always-firing `inngest_cutover_flip_silent_canary` (#12878, #12953) needed one
`[ack-destroy]` merge (#13218) whose push apply destroys two Better Stack resources. A
`[skip-web-platform-apply]` line in ANY commit of the same coalesced push suppresses that apply,
and a sibling with its own deletes would ride the ack. So the enqueue read had to clear every
queue entry the PR could share a group with.

The read I recorded said "none touching push paths". It had inspected one of the three entries.
#13208 carried push paths AND the skip token. A later re-read caught it before the group built;
#13218 was dequeued via `dequeuePullRequest`, a correction was posted on #12878, and the PR re-armed
after #13208 landed and a fresh drift run read clean.

Separately, `guards-ruleset` (kb-archive member) went red because the plan and spec sat at live
paths. Archiving them added a commit after the ack commit. I believed the `[ack-destroy]` line had
to sit in the LAST commit, so the ack commit was dropped, the plan re-run (same 11 rows), and the
ack re-made on top. That redo was not needed: the merge queue squashes and the repo sets
`squash_merge_commit_message: COMMIT_MESSAGES`, so every branch commit's message lands in the one
squash commit body the apply workflow reads (main `3facacb34d` carries `[ack-destroy]` alone on
body line 191, below the archive commit's `* chore(kb): archive …` line). An ack in the body of a
commit below the archive commit would have counted the same way.

## Solution

- Enqueue read now lists every `mergeQueue.entries` row and reads each one's commit messages
  (own-line token) and file list (push paths). Recorded in
  `knowledge-base/engineering/operations/runbooks/apply-web-platform-infra-job-rationale.md`
  beside the kill-switch / ack paragraphs.
- Archive KB artifacts before authoring the ack commit, so the kb-archive guard is green before the
  ack exists (ordering for the guard, not for the ack: the ack may sit in any branch commit, as a
  body line of its own, never as a subject — a subject becomes `* [ack-destroy]` in the squash
  body and fails the own-line anchor).
- Verified end state: apply run 46827849223 `0 added, 0 changed, 2 destroyed`; vendor reads
  892368=200, 905828=404, alert 2988798454 absent from the fully paginated `/api/v2/alerts`;
  incident 1054716397 auto-resolved.

## Key Insight

"I checked the queue" is a claim about a set. Enumerate the set and say its size (`3 entries,
3 read`) — a count of entries read that is smaller than the entries listed is the defect, and it
is invisible in a prose verdict.

## Session Errors

1. **Enqueue read covered 1 of 3 queue entries; missed #13208 (push paths + skip token).** —
   Recovery: dequeued #13218 via GraphQL `dequeuePullRequest` before its group built; correction
   comment on #12878; re-armed after #13208 merged and the 06:00Z drift run read 8/1/6. —
   **Prevention:** runbook paragraph "Enqueue read for an `[ack-destroy]` PR" — list all entries,
   report `N listed / N read`, with `N listed == totalCount` and `hasNextPage` false (a short
   `first:` page under-counts "listed" the same way).
2. **kb-archive required check red: plan/spec at live paths after the ack commit existed.** —
   Recovery: archived (`7a95cf7b87`), repointed the inngest-server.md path, dropped the old ack
   with force-with-lease, re-planned (Infra Validation run 46711943376: plan job green, run
   cancelled), re-made the ack (`dd7d68d715`). —
   **Prevention:** run `archive-kb.sh` before authoring the ack or review-trailer commit, so the
   required guard is green first.
3. **Plan runs failed on HTTP 618 provider downloads (transient).** — Recovery: rerun the job. —
   **Prevention:** none needed (one-off registry flake).
4. **A monitor read `autoMergeRequest: null` as "not armed" once the PR was already enqueued.** —
   Recovery: re-armed the watch on the queue entry. — **Prevention:** in queue mode, read
   `mergeQueueEntry` state, not `autoMergeRequest` (null after enqueue).
5. **A `rm` with a glob was blocked by the safety hook.** — Recovery: used a fresh directory. —
   **Prevention:** none needed (hook did its job).
6. **A CronCreate durable-reminder hook fired on a session-scoped resume.** — Recovery: gate
   override comment. — **Prevention:** none needed (correct use of the override path).
7. **Wrong premise: "`[ack-destroy]` must be in the LAST commit."** — The queue squashes with
   `COMMIT_MESSAGES`, so every branch commit's body reaches the message the workflow reads, and the
   ack redo in item 2 was unnecessary work. — **Prevention:** before re-authoring a token commit,
   read the repo's squash setting (`gh api repos/jikig-ai/soleur --jq .squash_merge_commit_message`)
   and the scan in `apply-web-platform-infra.yml` (`ALL_MSGS`) rather than recalling either.

## Tags

category: workflow-issues
module: apps/web-platform/infra
