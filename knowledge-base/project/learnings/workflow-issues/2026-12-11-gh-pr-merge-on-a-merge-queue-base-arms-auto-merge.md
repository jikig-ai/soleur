---
title: "On a merge-queue base, `gh pr merge` arms auto-merge when the PR is not ready to enqueue"
date: 2026-12-11
category: workflow-issues
tags: [merge-queue, auto-merge, gh-cli, operator-holds, session-hold]
issues: [13909, 13623, 13968]
---

# Learning: on a merge-queue base, `gh pr merge` arms auto-merge when the PR is not yet ready to enqueue

## Problem

During the #13909 session (merged 2026-12-10 as 196bd86d00), the session ran under the owner's
hold "never arm auto-merge". The plan was to land the PR with `gh pr merge`, which looks like a
direct enqueue. On a base branch that requires a merge queue, it is not always one.

## Root cause

`gh pr merge` changes what it does on a merge-queue base. `gh pr merge --help` (gh 2.106.0) says:

> When targeting a branch that requires a merge queue, no merge strategy is required.
> If required checks have not yet passed, auto-merge will be enabled.
> If required checks have passed, the pull request will be added to the merge queue.

So when required checks are still pending, the same command calls `enablePullRequestAutoMerge`
instead of enqueueing. The session observed the same for a **draft** PR. No `--auto` flag is
needed for this. A command that reads as "merge now" can therefore break a never-arm-auto-merge
hold, and nothing in the command text shows it. No hook catches this either: the
`gh pr merge` anchor hooks (`.claude/hooks/lib/gh-merge-anchor.sh` and its consumers) gate the
merge on the command text, and the text is identical in both cases.

## Solution

Under a never-arm-auto-merge hold, on a merge-queue base:

1. Before any `gh pr merge`, confirm the PR is not a draft (`isDraft == false`) and that every
   required context on the head SHA has passed. Compare the ruleset's required contexts against
   the latest rollup row per name (see the 2026-10-28 learning in this folder,
   `a-green-verdict-and-an-armed-auto-merge-do-not-prove-a-required-context-exists`).
2. Passing checks are not enough for `gh pr merge <N>` to enqueue. On 2026-12-11 it armed
   auto-merge on #13968 with every required check passed and `isDraft == false`, while
   `mergeStateStatus` was `BEHIND` and non-required checks were still pending (the rollup read
   `PENDING`). On a merge-queue base a PR is routinely `BEHIND` (the queue builds its own
   candidate, so nothing updates the branch), so under the hold prefer step 4 to `gh pr merge`.
3. Afterwards, read `autoMergeRequest` back with
   `gh pr view <N> --json autoMergeRequest,mergeQueueEntry`. If `autoMergeRequest` is non-null,
   the hold was broken: disarm with `gh pr merge <N> --disable-auto` and report it.
4. Enqueue explicitly with the GraphQL `enqueuePullRequest` mutation, pinned with
   `expectedHeadOid`, as `scripts/merge-queue-jump.sh` does (without `jump`). It fails instead of
   falling back to auto-merge.

**Session-hold go must match the command byte-exactly.** When the owner's typed go names a
command, the go covers that exact command string and nothing else. If the command has to change
(another flag, a `--auto`, `--admin`, another PR number, a wrapper), ask for a new go. Do not
treat the earlier go as covering "the merge". The same rule covers the state the go was given
for: a go given for `gh pr merge` on a green, ready PR does not cover running it on a draft or
pending-checks PR, because there the same bytes arm auto-merge.

## Key Insight

On a merge-queue base, `gh pr merge` does one of two things, and the PR's state picks which:
enqueue, or arm auto-merge (checks pending, a draft, or a `BEHIND` branch with non-required
checks still pending). A hold about auto-merge therefore has to check the PR state before the
command and read `autoMergeRequest` back after it; the explicit `enqueuePullRequest` mutation is
the only form that cannot arm it.
