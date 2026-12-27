---
title: "Unsaved workspace work is counted, then saved to git-data as dated snapshots"
status: adopting
date: 2026-12-27
related:
  - ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md
  - ADR-119-luks-at-rest-for-the-live-workspaces-volume.md
  - ADR-237-ssh-host-keys-are-pinned.md
  - ADR-327-dedicated-bastion-web-hosts-are-identical-cattle.md
  - ADR-338-per-host-workspace-tree-erasure-ledger.md
---

# ADR-357: Unsaved workspace work is counted, then saved to git-data as dated snapshots

> **What is live (2026-12-27).** Only the count (#12870, PR 1): decisions 1 and 2. Nothing writes a snapshot or a receipt yet, so
> today the count can only find copies that are clean or unsaved. Decisions 3 to 5 are settled and not built. The status becomes
> `accepted` when a snapshot taken on one web host has been restored on another in a rehearsal.

## Context

A user's working copy lives on one web host (ADR-068 §1). A session's end pushes branches and tags to git-data; uncommitted files,
stashes and commits on no branch stay on the host. A deploy starts an empty worktree generation and deletes older ones, unless a
marker says that a save failed. #9421 will retire web-1, and nothing could say how much unsaved work is on it.

git-data's `pre-receive` fence accepts a push only under `refs/soleur/worktrees/<worktree-id>/`, so the original idea of flushing to
`refs/checkpoints/` cannot work.

## Decision

1. **One definition of unsaved.** A working copy is *flushed* when a fresh listing of the store holds an open snapshot of this copy
   with the content it has now; *settled* when a receipt says its work was restored or discarded; *clean* when it has nothing that
   the store or its base lacks; and *unflushed* in every other case, including every read that failed. A push that returned 0 proves
   nothing. The total is an integer or `unknown`, and `unknown` never stands beside a number.
2. **The count is read-only and runs on the host.** `flush-count <host key>` in `ci-deploy.sh` mounts each root read-only into one
   container of the running image: every worktree generation, stopped ones included, and the pre-flip trees. A root without one valid
   result makes the whole answer `unknown`. The command names its host, is refused on another and is never fanned out. It is
   dispatched by hand (`web-worktree-flush.yml`), and `scripts/worktree-flush-status.sh` reads the last result from the logs. The
   public log holds totals; per-copy rows go to Better Stack without ids, paths, names or shas.
3. **A snapshot is a ref beside the user's branches, never one of them.** `refs/soleur/worktrees/<id>/flush/<time>/<host>.<generation>/<sha>`,
   with receipts under `ended/`. The commit is reproducible: fixed identity and dates, HEAD and the index as parents, then every
   unsaved tip. `git-data-flush-refs.ts` is the only builder and parser of this grammar. No snapshot is ever pushed to GitHub.
4. **A snapshot is restored as uncommitted files**, and only automatically when it is the user's own, the target is clean on the same
   base, nothing would be overwritten and the last session was on that host. Otherwise the user is asked.
5. **Snapshots expire after 30 days**, with a warning at least 7 days before.

## Consequences

- The deploy lock is held while a count runs (at most 40 minutes), so a release waits. The workflow refuses to start while a release
  is running or waiting.
- The quiesce gate's `unflushed_work` and `dirty_worktrees` have a producer; both carry the total, so "dirty" there means "not proven
  saved".
- Reflog-only commits and git-ignored files are reported beside the total and are not part of it.
- Backups of git-data (ADR-356, PR #14803) must not copy `flush/` or `ended/`, or a snapshot would outlive its expiry.

## Alternatives Considered

| Alternative | Why not |
|---|---|
| `refs/checkpoints/` | The fence refuses it |
| Refs under `heads/` | They could reach GitHub, and a stash commit can hold a `.env` |
| Counting inside the running app | It sees only its own generation |
| An internal HTTP route | It is answered by whichever host the request reaches |
| A database ledger of snapshots | The time is in the ref name; a second record could disagree with the store |
| Snapshotting at session end or shutdown | The deploy sweep covers it; a host crash between deploys can still lose work, as ADR-068 accepts |
