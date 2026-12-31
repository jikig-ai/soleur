---
title: "feat: flush web-1's unsaved work to git-data and count what is left"
type: feat
date: 2026-12-27
slug: feat-web1-worktree-flush-and-unflushed-count
branch: feat-12870-worktree-flush
issue: 12870
epic: 9421
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat: flush web-1's unsaved work to git-data and count what is left

## Overview

Step 6 of epic #9421 (ADR-327). Before web-1 is retired, every workspace copy on it that holds work
the git-data store lacks is saved there, and a read-only count proves that nothing is left.

This is a plan only. The step stays behind step 5 (#12869). The code can merge earlier. The deploy sweep
(PR 4) saves real users' work once its preconditions hold. The web-1 run, which stops web-1's app, waits
until another host serves sessions.

Reading the code turned up a wider fault: an ordinary deploy already deletes uncommitted work. A
deploy mounts an empty worktree generation and removes the older ones, and nothing saves a dirty
tree first. The CLO record of 2026-12-08 (`R-L3-CHECKPOINT-ART412`) says the same. One executor fixes
both: it sweeps old copies during each deploy, and later flushes web-1. Not yet reproduced by a test.

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Reconciliation: issue text versus code

| Claim | Reality on `origin/main` 06f0974c78 | Response |
|---|---|---|
| Flush to `refs/checkpoints/` | The fence (`git-data-pre-receive.sh`) admits only `refs/soleur/worktrees/<W>/`; checkpoints are never pushed | A `flush/` kind inside a reserved flush namespace (R1) |
| "every dirty worktree on web-1's workspaces volume" | Live trees sit in per-deploy generations under `/mnt/data/worktrees`; older kept generations and pre-flip `/workspaces` trees also exist | The count and flush cover all three |
| Census: worktrees sit in the container's writable layer | Stale since #13365 (ADR-068 addendum 2026-12-07) | PR 1 corrects `web-host-bound-state-census.md` |
| "Pause new sessions on web-1" | `new-sessions-paused` pauses every host; there is no per-host pause | Stated in the runbook and in the typed-go list |
| Drain writes worktrees back | It does not (R5) | Deploy sweep, PR 4 |

## Rulings

Ruled by the CTO agent on 2026-12-27 in eight rounds: two after plan reviews, the last after the review of PR 1. The posture
conditions are the CLO agent's of the same day. This is the final state; earlier rounds are superseded.

### R1. Ref namespace

```text
F     = <uid>.flush            when solo is proven at capture
      | soleur-shared.flush    otherwise
TS    = YYYYMMDDTHHMMSSZ       capture time (UTC); sets expiry only
HOST  = [a-z][a-z0-9-]{0,30}   the verified host key, e.g. web-1
GEN   = (prod|canary)-[0-9]{8}T[0-9]{6}Z-[0-9]+ | first-boot | workspaces
SRC   = <HOST>.<GEN>           the captured copy; split at the only dot
DEST  = <HOST>.<GEN>           the copy restored into; never equal to SRC
SHA   = [0-9a-f]{40}           the snapshot commit

Snapshot  refs/soleur/worktrees/<F>/flush/<TS>/<SRC>/<SHA>         -> the snapshot commit
Receipt   refs/soleur/worktrees/<F>/ended/<TS>/<SRC>/<KIND>-<SHA>  -> a constant empty commit
KIND      = restored.<DEST> | discarded | expired
```

- One commit per working tree, with fixed identity and dates, so the sha is reproducible. Parent 1 is HEAD
  (a constant empty commit if unborn). Parent 2 is the index commit, always present, so staged content that
  differs from the file is kept. Then every unsaved tip, sorted by ref name and sha, without duplicates.
- Tips are branches, tag targets, every stash entry, a detached HEAD, checkpoint and autostash refs, and
  the heads of a merge, cherry-pick, revert or rebase in progress. A HEAD on a ref outside `refs/heads/` is a tip.
- An unsaved annotated tag is unsaved work: its commit is a tip, and the message holds `Tag: <sha> <name>` with the raw tag
  object in base64, for every object of a tag chain. Over 1 MiB in total is unreadable.
- The plain files of `rebase-apply` (a stopped `git am`) go into the index commit under
  `.soleur-operation/rebase-apply/`. A link, a special file or over 64 MiB is unreadable.
- It sits outside `heads/`, so it can never become a branch that is pushed to GitHub (CLO).
- **Solo** needs all of: the workspace exists with no tombstone; one current member; every lease row is
  `<uid>` or `<uid>.flush` for that member (`soleur-shared` and `soleur-shared.flush` ignored); no `workspace_member_removals` row. A failed read means shared.
- **Capture time.** The same copy with the same sha keeps its ref and time. Any other copy or sha is a new
  snapshot with a new time. One `expired` receipt for that copy and sha allows only the CLO's single
  re-capture; two allow none.

Rejected: `refs/checkpoints/` (the fence refuses it); refs under `heads/` (could reach GitHub; stash commits
can hold a `.env`); a second ref kind for commits; the last lease holder's namespace.

### R2. Lease takeover

Never forced. The flush uses its own lease row, `(workspace, <F>)`, so it never touches a user's row, their
routing or their fence generation.

- Acquire as this host's verified key. No grant means retry within the time cap, else keep the copy.
- Push with `worktree-id=<F>` and the returned generation. Create with `--force-with-lease=<ref>:`, delete
  with `--force-with-lease=<ref>:<sha>`, then verify with a fresh `ls-remote`.
- Always release, on every path.
- A user's own row is only read. A live session on this host skips the generation in use. A live session on
  another host does not block saving an old copy here.
- The run refuses to start if `describeHostIdentity()` is not the verified key.

### R3. Restore on another host

A move to another host always asks. Restores are always uncommitted files, never a branch or commit.

Automatic, with a one-line notice, only when all hold: the snapshot is under this user's id and R1's solo
test passes again now; exactly one open snapshot, with only the HEAD and index parents; the target is clean and its HEAD equals the base;
no file would be overwritten, git-ignored files included; and this host was the last session host, read
from the raw `host_id` of the user's row before the session acquires its lease. If that read cannot come
first, ask. Each reason for asking is logged.

1. Fetch into a server-owned git directory, never the user's clone.
2. A changed path is safe when HEAD and the disk both match the base: write or delete it in place.
3. Any other path is a conflict: leave the current file and write the saved version to
   `restored-<timestamp>/<path>`. List conflicting deletions without applying them.
4. Verify every written file by hash. Tips restore as files, except an unsaved named branch, which may
   return under its own name if that name is free.
5. Write the `restored` receipt only after a complete, verified restore. Delete the snapshot once the copy
   restored into is proven saved or has its own open snapshot, else at expiry. Restoring into the copy the
   snapshot came from writes no receipt. A copy that still matches its own snapshot is never offered, and
   work with two snapshots shows as one card. A shared snapshot is deleted
   early only when a later shared snapshot carries its work.

A snapshot under a user's id is offered only to that user. A shared one is offered to any current member.

### R4. What "unflushed" means

- **Flushed:** an open snapshot with this copy's source and sha is in a fresh `ls-remote`. A push that returned 0 is
  not proof.
- **Settled:** a `restored` or `discarded` receipt has this copy's source and sha, generation included.
- **Unflushed:** everything else, with a reason code, including any read that failed.

The count prints one total, `unflushed`: an integer, or the text `unknown`. The quiesce gate
(`tests/scripts/lib/web1-quiesce-gate.sh`) needs integers, so `unknown` can never pass it. The executor emits the gate's fields, which are typed in by
hand today: `unflushed_work` and `dirty_worktrees` both carry the total (the gate's comments then define
dirty as "not proven saved"); `git_index_locks` and temporary packs count only under a root that a running
container mounts; `backup_pending` and `overlay_pending` are cleared only on proof. The total covers
every generation, `/workspaces`, linked worktrees and nested repositories.

| State | Exit to zero |
|---|---|
| Uncommitted, staged or unsaved commits; stash; operation in progress | Its snapshot |
| Nested repository | Its own snapshot, with the path in the message |
| Stale `index.lock` in a stopped generation | Read through a private index |
| Oversized tree | Pushed in chunks; a file still too large is named to its user |
| No live workspace (`unowned`) | Erased, never copied: the orphan sweep in the app's own roots, the executor in older generations |
| Tombstoned | Erased by `run` after the owner-gone proof |
| Expired | Deleted under the CLO conditions and the owner's typed go; otherwise the one recorded re-capture |
| Tag on a non-commit | A sent notice |

Numbers outside the total: reflog-only commits; git-ignored files whose owner has not been told (a condition of
the step 7 gate and of `run`); pending markers; linked worktrees recorded elsewhere; and unknown entries of
`/mnt/data`. With a total of 0 the verdict is `FLUSHED` only when all of them are 0, else
`FLUSHED_WITH_REMAINDER`, which fails. The quiesce gate asks for a 0 in each of them too; PR 4 relaxes reflog-only commits and
git-ignored files there, once their owners were told. One copy gets at most 300 s of git time, then it is unflushed (`timed_out`).
The container's disk reads have no limit; the first run measures their effect. A result is stale 24 hours after its start. ADR-358 lists what the count does
not see.

### R5. Does the server drain write worktrees back?

No. `drainCcQueriesForShutdown` aborts without a checkpoint. `checkpointInflightWorkForConversation` runs
only on a disconnect and writes a host-local ref. `prepare_worktrees_gen_dir` creates an empty generation,
and `reap_worktrees_generations except` deletes older ones unless a `backup-pending` marker holds them. That
marker means a save failed or was still waiting, never that a tree is dirty.

The fix is a sweep inside the deploy, after the new container is confirmed running and the old one removed:

1. Fan out to peers.
2. Mark every older copy that has no tombstone. If marking fails, skip the reap.
3. Run one container per generation, because every generation has the same in-container path.
4. Clear a mark only on proof. Then reap. A copy still marked is kept and retried at the next deploy.

The host reads `WORKTREE_FLUSH_ENABLED` from the deploy's env file: `true` sweeps; absent or `false` behaves
as today; anything else keeps every older copy, captures nothing and alerts. A failed read already aborts
the deploy before the swap. The setting never stops expiry.

The cap is the smaller of 300 s and the time left minus 120 s. Marking first causes no false card or page:
the app reads only its own generation, and the reap reports only copies still marked afterwards.

Rejected: marking or snapshotting at session end and shutdown. A host crash can still lose work since its
last deploy; ADR-068 accepts that today.

### R6. Answers to the five open questions

CTO agent, 2026-12-27, round 7. None changes PR 1.

1. **The deploy loss does not wait for PR 4.** A small pull request between PR 1 and PR 2 (Phase 1b) moves
   every copy that PR 1's check calls unsaved or unreadable into the new generation instead of deleting it.
2. **Act 5 waits for a tested git-data restore** (#14799). The bar is step 14 of the backup ADR in
   PR #14803: the rehearsal on users' repositories. No other erasure route is built now. Reopen only if every other act 5
   condition holds and step 14 has not passed.
3. **DPD 8.2, engineering recommendation only:** publish the texts, send the notice the same day, then switch
   on, without 30 days' wait, and separately from the backup notice. Whether 8.2 is triggered is the
   CLO's decision. Giving the full notice anyway is the owner's.
4. **#14414 is split, then closed unmerged.** Here: the freeze, the drain, the zero-unsaved proof, and web-1
   at load-balancer weight 0 with no open connections. In #14799: the restore test. In #12871: power-off,
   unmount, volume detach, read-backs and the system disk. Rebuilding web-1 under the same key is dropped (ADR-327).
   The owner still has to confirm this, because it narrows the go of 2026-12-22.
5. **PR #14803 changes, not this plan.** Backups copy `heads/`, `tags/`, `shallow` and `fence/*.gen`, never
   `flush/` or `ended/`; a repository with neither heads nor tags counts as empty.

## Research Insights

**Property List**

1. Work that exists only on a web host is in the store before that host's copy is deleted.
2. The user can get that work back on another host without losing newer work.
3. A read-only number says how much is left, and it cannot read zero when it does not know.
4. No file reaches a person who may not see it, and none outlives its stated retention.
5. No deploy moves or deletes trees between the first flush pass and the final count.

**Cut List**

- A flush to `refs/checkpoints/` (property 1): the fence refuses it.
- A second pipeline for kept generations (property 1): the deploy sweep retries them, which is #13997.
- Marking or snapshotting at session end and shutdown (property 1): the sweep covers it.
- An in-process flush loop (property 1): sees only its own generation and dies with the app.
- An internal HTTP route (property 3): reaches whichever host answers.
- A database ledger of snapshots (property 4): the date is in the ref name.

**Learnings applied**

- `2026-10-30-a-read-only-verifier-refused-the-store-its-producer-writes…`: build store fixtures with the
  real producer (depth-1 clone, `receive.shallowUpdate=true`), then run the verifier on them.
- `2026-10-30-the-plan-said-the-audit-line-reaches-better-stack…`: only pino `warn` and above ships.
- `2026-10-13-a-classifier-that-reads-absent-as-skip…`: absent is not skipped; it is `unknown`.
- `test-failures/2026-11-11-the-fake-transport-raced-the-push…`: a no-op push can exit 141; do not push
  when every ref already exists.

**Premise Validation.** #12870, #12869 and #9421 are open. No open pull request or foreign run collides
(`collision-precheck.sh`, 2026-12-27). The CTO agent tested a ref deletion through the real fence in a
throwaway store: accepted with the current generation, refused with a stale one or another namespace.

**Existing code to extend:** `git-isolated-push-dir.ts` (HTTPS only today), the temp-index snapshot in
 `inflight-checkpoint.ts`, `git-data-markers.ts`, `worktree-write-lease.ts`, the per-host loop in
`workspace-tree-erasure-reconciler.ts`, the one-shot container pattern and `flock` in `ci-deploy.sh`.

## User-Brand Impact

- **If this lands broken, the user experiences:** a workspace that opens without the edits they made
  before the server changed, or a restore that puts an old file over a newer one.
- **If this leaks, the user's files are exposed via:** a snapshot of a shared workspace stored under one
  member's name and handed out in that member's data export, or a `.env` pushed to GitHub as a branch.
- **PR 1 alone** writes nothing to a workspace or the store, so the first three harms belong to PR 2 to PR 4. Its own:
  - *A false zero that later authorises wiping the disk.* Every failed read is unflushed, a missing root is
    `unknown`, and the six numbers beside the total keep the verdict from reading `FLUSHED` (Guard 1). What the count
    cannot see at all is listed in ADR-358, and act 5 asks for proof of the parts that can hold work.
  - *A slower app, or a restart refused while the count runs.* Memory, process and CPU limits; a 40-minute budget;
    refused callers are told `flush_count_running`; one hand dispatch at a time. During a count `op=rollback` is refused
    before it stops anything, so a harmful dedicated scheduler keeps running until the count ends. Disk reads have no
    limit, and cancelling the GitHub run does not stop the count on the host: it ends by itself, after 80 minutes at most.
  - *A workspace id, file name or secret in a log.* The public log holds totals; rows hold a hash prefix; Docker's
    error text is scrubbed of the values the container was given.
- **PR 1b-1** deletes copies at session start. Its own (table in `cpo-signoff-phase-1b.md`, section 1):
  - *A current copy is taken for a leftover, and work is lost.* Only a copy more than ten minutes older than the recorded disconnect
    is deleted, and it is checked again under the lock. Doubt, or a failed read, keeps it and warns.
  - *A session is stopped, or a message refused, without a reason.* A stopped answer is saved with the reason (except the
    conversation's own Concierge answer, when its next message replaces the copy), a refused message says what to do, and attachments are downloaded only after the leftover is gone.
- **PR 1b-2** is merged switched off. Live at merge: `last-session` and a review every 6 hours that finds nothing yet. Its own, from `true` on:
  - *A copy is deleted with unsaved work in it.* Only a proven verdict of this deploy, confirmed after the old app stopped, allows it. Everything
    else moves or stays, and without every mark nothing is deleted.
  - *An older copy comes back as the user's current files.* The copy that the app used last decides, then the newest; an older one moves only if the app used its
    generation again. Accepted: the first deploys after a host replacement (runbook).
  - *A copy cannot be moved, and the user opens a workspace without their edits.* It is kept, we are alerted, and we write to the owner.
  - *A carried copy is older than work saved from the other host.* #15006 has to be live before `true`.
  - *An erased user's copy is carried on.* A tombstone or the missing owner decides, and the app checks again every 6 hours.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one user losing the only copy of their work is enough, so the
  aggregate tier would be too low.

CPO sign-off is required before any code. `soleur:engineering:review:user-impact-reviewer` runs at review.

## Implementation Phases

Each phase is one pull request and needs the owner's go to start. All can merge before step 5.

### Phase 1 (PR 1): the read-only count

- [x] 1.1 Real-git tests first, over a store built by the real push path, including a shallow one.
- [x] 1.2 `worktree-snapshot.ts`: the reproducible snapshot of one tree, computed from a server-owned git
      directory on the encrypted volume, ignoring the tree's own git config. Needs a snapshot environment
      and linked-worktree support that `git-isolated-push-dir.ts` and `git-hardened-env.ts` lack today.
- [x] 1.3 `git-data-flush-refs.ts`: the only builder and parser of the R1 grammar.
- [x] 1.4 `worktree-flush-count.ts`: `CountResult` is `complete` with totals or `unknown` with reasons, so a
      zero without a full read cannot be expressed. An empty listing needs proof that the roots were read.
- [x] 1.5 Build the executor as `dist/server/worktree-flush.cjs` in `build:server`; smoke-test it in the
      image. It starts Sentry and flushes it before exit.
- [x] 1.6 `flush-count` in `ci-deploy.sh` and the workflow verb `count`. It names its host, refuses on any
      other and is never fanned out. The host adds up one result per root; a missing one is `unknown`.
      Add `scripts/worktree-flush-status.sh`, which reads the latest result; `--self-test` fails if it cannot.
- [x] 1.7 ADR, C4 and census corrections.
- [ ] 1.8 Run the count on web-1 (typed go). Record duration and memory. Before Phase 2 every unsaved tree
      reads as unflushed: this first number measures scale, not progress. Record the app's latency too, and set
      the 40-minute budget from the measured time.

### Phase 1b (two code PRs, then a text PR): keep unsaved copies across a deploy

The owner gave the go to start on 2026-12-29; switching on needs its own. Rewritten the same day after two rulings, which bind:
`knowledge-base/project/specs/archive/20261228-222608-feat-12870-worktree-flush/cto-ruling-phase-1b.md` and
`knowledge-base/legal/audits/2026-12-29-clo-ruling-14806-unsaved-copies-across-deploy.md`.

- [ ] PR 1b-1: record a repository disconnect; at session start, delete copies older than it.
- [ ] PR 1b-2 (#14944): check while the old app serves, recheck after it stops, move unsaved copies, start the new app. Merged off. It also
      brings every existing copy up to date at session start (CTO ruling Q11 and the 2026-12-29 addendum).
- [ ] Text PR with the CLO's wording, then `report` on one real deploy, then `true`, each on the owner's typed go.

Tasks: `knowledge-base/project/specs/archive/20261228-222608-feat-12870-worktree-flush/tasks.md`, Phase 1b.

### Phase 2 (PR 2): writer and data export

- [ ] 2.1 `git-data-flush.ts`: owner resolution, the R2 lease protocol, chunked push, proof. Reuses the
      namespace, transport, slot limiter, retry and erased-during-save check of `git-data-replication.ts`,
      which are private today. An isolated push over the git-data transport is new; the helper allows only
      HTTPS.
- [ ] 2.2 `worktree-write-lease.ts`: an acquire result of `held`, `held_elsewhere` or `error` (today both
      failures are `null`), and a reader of every row of a workspace that fails closed.
- [ ] 2.3 Data export: solo snapshots in a dated folder, also when the export reads the local copy; shared
      ones declared by count only.
- [ ] 2.4 Erasure: account deletion removes the user's own snapshots in workspaces kept for others, found
      through their `.flush` lease rows.
- [ ] 2.5 `git-data-refs-assert.sh` accepts both R1 shapes, live before the first snapshot is pushed.

### Phase 3 (PR 3): restore

- [ ] 3.1 Wireframe (`.pen`) and copy approved before code (`wg-ui-feature-requires-pen-wireframe`).
- [ ] 3.2 Restore per R3 from a new, resumed or sidebar chat. "Not now" keeps the snapshot and offers a way
      back; "Discard" is offered only on a solo snapshot, asks for confirmation and is final. The agent can restore on request.
- [ ] 3.3 States: restoring, restored, partly restored, failed, expired, already restored by a colleague,
      agent running, sessions paused, still being saved, and kept on the server but not saved yet. One card
      lists several snapshots by date.
- [ ] 3.4 Replace `checkout-index -a -f`, which can overwrite a git-ignored file. Correct
      `CHECKPOINT_REFUSED_MESSAGE`.
- [ ] 3.5 Ships before Phase 4, so no snapshot exists that a user cannot get back (CPO condition).

### Phase 4 (PR 4): stop the everyday loss, expire old snapshots

- [ ] 4.1 Failing test first: dirty tree, deploy, reap; the work must survive and be restorable.
- [ ] 4.2 The deploy sweep per R5. It closes #13997 and is checked against #14713.
- [ ] 4.3 Hourly expiry loop on each web host, live before the first capture. The warning is one inbox row
      per snapshot and recipient, sent under the flush lease, read back after writing. Expiry is the later
      of 30 days after capture and 7 days after the last recipient was reached, at most 60 days.
- [ ] 4.4 The notices for saved work, for expiry and for git-ignored files.
- [ ] 4.5 Merges switched off (`WORKTREE_FLUSH_ENABLED` absent). Switching it on is a production act and
      waits for every PR 4 precondition.

### Phase 5 (PR 5): hold, flush and rehearsal

- [ ] 5.1 `run` takes the hold itself: a root-owned file checked straight after the `flock`. A deploy to a
      held web-1 skips its own swap, still fans out to peers and reports `held_fanout_only`, which the
      release workflow accepts. `run` frees the deploy lock once the hold is written.
- [ ] 5.2 `run` with `scope=all` refuses to start unless every act 5 condition in Preconditions reads true.
- [ ] 5.3 `run`: stop web-1's app container, flush every generation, erase tombstoned trees,
      verify content (5.6), count. At zero it writes a seal, and web-1 can never restart after that.
- [ ] 5.4 `release` restarts the same container and removes the hold. It refuses once the seal exists.
- [ ] 5.5 A synthetic scope of `run` is the rehearsal: no hold, no app stop, one ref deletion.
- [ ] 5.6 Fetch each pushed ref into an empty repository and compare tree ids.
- [ ] 5.7 Runbook with the exact command for each production act.

### Run contract for every executor container

- The running container's image digest. An image without the executor reports `executor_absent` and keeps
  the marks, which covers a rollback.
- uid 1001, all capabilities dropped, no new privileges, no ports, at most 1536 MB.
- One root per container, mounted read-only: a generation at `/var/lib/soleur/worktrees`, or the pre-flip
  `/workspaces` tree. The host's expected list includes both. Scratch space is on the encrypted volume.
- Named environment variables only, with `SOLEUR_HOST_KEY` and `SOLEUR_HOST_PRIVATE_IP`.
- A fixed name, removed at the next start, with the deploy lock's descriptor closed.
- `--log-driver journald`, and its name added to Vector's `app_container_journald` source.
- The host edits markers, never the container. The deploy webhook runs as `deploy`, so marking and the hold
  file go through the existing root helper-container pattern.

## Production Acts

Each needs the owner's typed go naming the exact command. PR 1 and PR 5 fix the final text.

1. `gh workflow run web-worktree-flush.yml --ref main -f host=web-1 -f verb=count` (read-only; after PR 1)
2. The same workflow with `-f verb=run -f scope=synthetic` (the rehearsal)
3. Sending the retirement notice to users, at least 7 days before act 5
4. `bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd on` (every host)
5. The same workflow with `-f verb=run -f scope=all` (stops web-1's app)
6. Only if act 5 failed: the same workflow with `-f verb=release`
7. `bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd off`, only after the
   seal, or after act 6
8. Before act 4, only if needed: deleting expired trees
9. After PR 4 merges and its preconditions hold: setting `WORKTREE_FLUSH_ENABLED=true` in Doppler `prd`. It
   takes effect at each host's next deploy. Turning it off brings the present loss back.

Acts 2 to 8 wait for step 5; acts 1 and 9 do not. Act 4 needs a passed rehearsal. `run` refuses unless the
setting is on.

## Preconditions

- **PR 4 live, which stores the first real snapshot (CLO):** the PA-36 register row, Privacy Policy, DPD
  and GDPR Policy amendments are published; the legitimate-interest assessment under #13350 is filed and
  covers routine snapshots; a short DPIA screening is filed; export support is live; a supplement to
  determination `R-L3-CHECKPOINT-ART412` is filed, using counts only; the CLO has set how long receipts are
  kept.
- **PR 4 live (CPO):** users can get saved work back and are told about git-ignored files.
- **Act 5, checked by `run` itself:** #12869 done and another host serving; web-1 at load-balancer weight 0
  with no open connections; the rehearsal passed; the
  notices were sent at least 7 days earlier; web-1 has no open erasure request; no unowned or expired tree is left; no owner of
  git-ignored files is still untold; `/mnt/data/lost+found` is proven empty and each generation proven to hold only `worktrees` and
  `claude`, which the count cannot list;
  and **a git-data restore from backup has been tested on users' repositories (#14799)**.

That last condition exists because web-1's volume must be destroyed within 28 days after its app stops
(CLO, Art. 12(3)), and nothing else holds a second copy. #14799 is open, and it allows backups of users'
repositories only 30 days after notice, so it sets the earliest date for act 5.

This bar covers `run`. The everyday deploy sweep of PR 4 does not wait for step 5.

## Retention and access (CLO)

- Each snapshot runs to its own expiry, 30 days after capture; several can coexist. It ends earlier only
  when a receipt shows its work was restored and has since been saved, when a sole member discards it, or
  when the user it belongs to deletes their account.
- A newer snapshot never ends an older one by itself.
- If the 7-day warning could not be emailed and was not seen in the app, expiry is held once, up to 30 days.
- A solo snapshot stays its user's own when others join later. A user who leaves is offered nothing, is
  emailed the expiry date and can ask for it.
- Snapshots are excluded from #14799 backups: only `heads/` and `tags/`, never `--all`. The draft
  design in PR #14803 bundles all refs today and must change before PR 4 goes live (R6).
- An expired tree on web-1 is deleted, not captured again, when: its snapshot was proven saved and the tree
  is identical; the offer was available and the notice sent for the full period; nothing waits to be saved;
  and no request or legal hold is open. Otherwise one recorded re-capture with notice is allowed.
- web-1 stays on the erasure roster until a read-back shows its volume is gone. No done row is written for
  it by hand. The ledger supports this without a code change (CTO).
- Drafted wording: `knowledge-base/project/specs/archive/20261228-222608-feat-12870-worktree-flush/clo-wording.md`.

## Notices (CPO, CLO)

- **Saved work:** a card in the app with the date and expiry, and an inbox item raised by the executor.
- **Expiry:** email plus inbox item at least 7 days before, to every current member if shared. The email
  names no files. A failed email is retried and alerted.
- **Shared workspace:** the card says the work may be a colleague's. Dismissing hides it for that person.
- **Git-ignored files:** a notice ships with PR 4, because each deploy deletes them.
- **Retirement:** email plus inbox item at least 7 days before act 5. It says git-ignored files and
  reflog-only commits are not copied, how to keep them, and that a deploy in that period deletes the
  ignored files sooner. A failed send counts as untold. Rebuildable folders such as `node_modules` are
  left out.
- **Pause message:** "Your existing work is safe" and "try again in a few minutes" are not supported by the
  facts and are corrected before act 4.

## The pause window (CPO)

Monday to Friday, Central European daytime, at most 4 hours, with the active-account count re-read that day.

- **Before the seal:** any failure, or 4 hours passed, means act 6 then act 7. Service is as before.
- **After the seal:** web-1 never restarts; problems are fixed forward on the other host. Then act 7.
- `run` opens a Sentry cron check-in with a 4-hour limit, so a forgotten hold or pause alerts even with
  web-1 and its app stopped.

## Files to Create

- `apps/web-platform/server/worktree-snapshot.ts`
- `apps/web-platform/server/git-data-flush-refs.ts`
- `apps/web-platform/server/worktree-flush-count.ts`
- `apps/web-platform/server/worktree-flush.ts` (executor entry point: `count`, `sweep`, `run`)
- `apps/web-platform/server/git-data-flush.ts`
- `apps/web-platform/server/git-data-flush-owner.ts`
- `apps/web-platform/server/git-data-flush-expiry.ts`
- `apps/web-platform/server/worktree-restore.ts`
- `apps/web-platform/test/worktree-snapshot-real-git.test.ts`
- `apps/web-platform/test/worktree-flush-count.test.ts`
- `apps/web-platform/test/git-data-flush-refs.test.ts`
- `apps/web-platform/test/git-data-flush-owner.test.ts`
- `apps/web-platform/test/git-data-flush-real-git.test.ts`
- `apps/web-platform/test/git-data-flush-expiry.test.ts`
- `apps/web-platform/test/worktree-restore-real-git.test.ts`
- `apps/web-platform/infra/ci-deploy-flush.test.sh`
- `.github/workflows/web-worktree-flush.yml`
- `tests/scripts/test-web-worktree-flush-workflow.sh`
- `scripts/worktree-flush-status.sh`
- `knowledge-base/engineering/operations/runbooks/web-host-worktree-flush.md`
- `knowledge-base/engineering/architecture/decisions/ADR-358-unsaved-work-snapshots-in-git-data.md`

## Files to Edit

- `apps/web-platform/package.json`, `Dockerfile` (executor bundle and its smoke test)
- `apps/web-platform/server/git-isolated-push-dir.ts`, `git-hardened-env.ts`, `git-auth.ts`
- `apps/web-platform/server/git-data-replication.ts`, `git-data-markers.ts`, `worktree-write-lease.ts`
- `apps/web-platform/server/git-data-client.ts`, `dsar-workspace-source.ts`, `dsar-export.ts`
- `apps/web-platform/server/account-delete.ts`, `notifications.ts`, `quiet-window.ts`
- `apps/web-platform/server/inflight-checkpoint.ts`, `ws-handler.ts`, `workspace-storage-notice.ts`, `index.ts`
- `apps/web-platform/lib/types.ts`, `ws-zod-schemas.ts`, `ws-client.ts`, `chat-state-machine.ts`
- `apps/web-platform/lib/feature-flags/server.ts` and `apps/web-platform/.env.example` (expiry pause flag)
- `apps/web-platform/components/chat/chat-surface.tsx`, `chat-copy.ts`
- `apps/web-platform/infra/ci-deploy.sh`, `git-data-refs-assert.sh`, `git-data-refs-assert.test.sh`
- `apps/web-platform/infra/lib/docker-run-tuple.py`, `apps/web-platform/infra/vector.toml`
- `apps/web-platform/infra/sentry/issue-alerts.tf`, `cron-monitors.tf`, `cron-monitor-alerts.tf`
- `apps/web-platform/.service-role-allowlist`
- `.github/workflows/web-platform-release.yml` (`held_fanout_only`)
- `scripts/test-all.sh`
- `tests/scripts/lib/web1-quiesce-gate.sh` (field definitions)
- `knowledge-base/engineering/operations/web-host-bound-state-census.md`
- `knowledge-base/engineering/architecture/decisions/ADR-068-multi-host-workspaces-shared-git-data-lease-coordinator.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`

## Open Code-Review Overlap

- #14367 (curl CA directory in `ci-deploy.sh`): acknowledge. The new actions make no curl call.
- #2191 and #2961 (`ws-handler.ts`): acknowledge. Timers and an unrelated column.

## Architecture Decision (ADR/C4)

### ADR

New ADR-358 (PR #14803 holds ADR-356, `main` has ADR-357): unsaved work is saved to
git-data as dated `flush/` snapshots,
restored as uncommitted files (automatically only in the narrow case R3 names), and expired after 30 days. Amend ADR-068: its text that
checkpoints never reach the store and that uncommitted loss is accepted only for unplanned crashes.

### C4 views

Read `model.c4`, `views.c4` and `spec.c4`. External people and vendors: none added. Changes:

- `claude -> gitDataStore` and `api -> gitDataStore`: snapshots are written, expired and exported.
- `workspacesVolume`: its description says there is no durable second copy of uncommitted work; that
  stops being true for snapshots.
- A new component beside `erasureReconciler` for the expiry loop.

### Sequencing

ADR-358 lands in PR 1 as `adopting` and becomes `accepted` when the rehearsal passes.

## Observability

```yaml
liveness_signal:
  what: "pino warn line op=worktree-flush-expiry-tick per web host: scanned, deleted, oldest_days, errors"
  cadence: "hourly"
  alert_target: "Sentry cron monitor per web host, to the owner's email"
  configured_in: "apps/web-platform/infra/sentry/cron-monitors.tf"
error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN, through reportSilentFallback"
  fail_loud: "the workflow run fails with VERDICT=UNKNOWN, UNFLUSHED or FLUSHED_WITH_REMAINDER and never prints zero"
failure_modes:
  - mode: "the deploy sweep fails, is cut off or crashes"
    detection: "in-container line op=worktree-sweep with result and reason (lease, push, proof, size, timeout, executor_absent); the mark stays"
    alert_route: "Sentry issue alert; generation_retained_backup_pending in the same deploy"
  - mode: "the count cannot read a tree, the store or the database"
    detection: "in-container row with class=unflushed and a reason code; WORKTREE_FLUSH_ROOT_UNKNOWN for a whole root"
    alert_route: "failed workflow run"
  - mode: "a snapshot is more than one day past its expiry, holds included, or an expiry tick is missed"
    detection: "overdue above 0, or no tick for 3 hours"
    alert_route: "Sentry issue alert for overdue; Sentry cron monitor per web host for a missed tick (run pauses web-1's, release resumes it)"
  - mode: "the hold or the pause is forgotten"
    detection: "the Sentry cron check-in opened by run is not closed within 4 hours"
    alert_route: "Sentry cron monitor alert, independent of web-1"
  - mode: "a restore verifies wrong or meets conflicts"
    detection: "op=worktree-restore with applied, conflicts, hash_mismatch"
    alert_route: "Sentry issue alert on hash_mismatch above 0"
logs:
  where: "container stdout and journald tag ci-deploy, shipped by Vector to Better Stack (pino warn and above)"
  retention: "Better Stack source retention"
discoverability_test:
  command: "bash scripts/worktree-flush-status.sh --self-test"
  expected_output: "FLUSH_STATUS_OK"
  credentials_required: "Doppler soleur/prd_terraform BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}: the self-test reads the deploy script's log lines back from Better Stack Logs, which has no unauthenticated read surface, and no public endpoint shows them"
```

Per-tree rows go to Better Stack only (the executor's container name is added to Vector's source, or they
never arrive): host, 8-hex keyed workspace prefix, solo, shared or unknown,
outcome and reason codes, counts, a size band, time. Never ids, paths, names, shas or raw git errors.
The public workflow log holds totals only.

## Encryption Posture

```yaml
at_rest:
  - store: "git-data store (existing) and a scratch directory on web-1's workspaces volume (existing)"
    mechanism: luks
    symmetric_key_bits: 512
    pqc_status: symmetric-256-grover-safe
    evidence: "ADR-119 (workspaces volume), ADR-341 (git-data)"
    defends_against: "a seized or returned disk, or a raw volume snapshot"
    does_not_defend: "a compromised running host or a leaked git transport key"
    disclosed_as: not-publicly-claimed
    live_verification: available
in_transit:
  - connection: "web host -> git-data (existing git transport, unchanged)"
    enforced_at: "apps/web-platform/server/git-auth.ts, pinned host key (ADR-237)"
    tls: "OpenSSH"
    min_tls_version: ssh-2
    cert_verification: on
    pqc_kex: hybrid-sntrup
    pqc_evidence: "to be read from the live transport in PR 1; not verified in this plan"
    does_not_defend: "a compromised endpoint"
    disclosed_as: not-publicly-claimed
```

## Infrastructure (IaC)

### Terraform changes

Sentry alert and cron-monitor resources in the existing `infra/sentry` root. No new server, volume, secret or vendor.

### Apply path

`ci-deploy.sh` reaches web hosts through the existing infra-config delivery on merge. The Sentry root
applies on merge. No host is replaced and no downtime is expected.

### Distinctness / drift safeguards

The flush actions refuse unless the host's own key equals the named host.

## Task Design

```yaml
tasks:
  - task: worktree-flush-expiry
    trigger: "hourly in-process loop on each verified web host"
    services: "reads flush refs in git-data; reads and writes worktree_write_lease; deletes expired refs; sends the warning email and records it on the inbox row"
    next: "nothing"
    human_reentry: "a runtime flag pauses it; it resumes at the next tick"
    dedupe: "deletion is conditional on the ref still holding the listed sha, under the lease generation; one warning row per ref and recipient"
    source_dedupe: "not a ticket source"
  - task: web-worktree-flush
    trigger: "manual workflow dispatch by the owner's typed go"
    services: "deploy webhook on the named host, git-data, worktree_write_lease"
    next: "nothing; step 7 reads its result"
    human_reentry: "verb=release restarts the app and removes the hold until the seal is written"
    dedupe: "refs are create-only and named by content, so a second run finds them and pushes nothing"
    source_dedupe: "not a ticket source"
```

## Guard Contract

### Guard 1 — the unflushed count

**Property.** The count prints zero only when every tree on the host was read and each one's work was found in the store.

**Assembly.** Every directory under every worktree generation, every directory under `/workspaces`, their linked worktrees and nested repositories, and the lease, membership and tombstone reads. One container per generation returns a row per directory with its listed total; one host-side reducer compares the results with the host's own list of generations.

**Threat model.** Accidental drift: a new location, state or error path that nobody adds to the count. A user who tampers with their own tree's git config is in scope, because the snapshot must ignore that config.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Skip one older kept generation | RED |
| 2 | Treat a failed `ls-remote` as an empty listing | RED |
| 3 | The enumerator returns no rows and the count prints zero | RED |
| 4 | Add a second dirty tree after a clean first one | RED |
| 5 | Accept a push exit code of 0 in place of the listing proof | RED |
| 6 | Class an unrecognised directory as clean | RED |
| 7 | Two generations exist and only one is mounted and counted | RED |
| 8 | Staged content differs from the file and only the file is captured | RED |
| 9 | web-2's receipt settles web-1's tree | RED |
| 10 | Work restored into the current generation is settled by its source's receipt | RED |
| 11 | Remove the assertion on the total from the suite | RED |
| 12 | A clean tree with git-ignored files and a shallow store | PASS |

### Guard 2 — the deploy hold

**Property.** While the hold exists, nothing on that host except `run` creates, sweeps, swaps or deletes a working copy.

**Assembly.** Every `ci-deploy.sh` action that reaches `prepare_worktrees_gen_dir`, the deploy sweep or `reap_worktrees_generations`. The check sits straight after the `flock`, before any branch on the action. Inside the app, the erasure reconciler, the orphan sweep and `reapWorkspace` also delete; they stop with the app container, and `run` flushes only after that stop.

**Threat model.** Accidental drift: a release, a peer fan-out or a new action. Someone with root on the host is accepted as able to remove it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move the check below the first worktree call | RED |
| 2 | Add a second generation-writing action that skips the check | RED |
| 3 | An unreadable hold file is read as no hold | RED |
| 4 | The check runs but its result is ignored | RED |
| 5 | `run` flushes before the app container has stopped | RED |
| 6 | A held deploy that skips the peer fan-out | RED |
| 7 | `release` succeeds after the seal | RED |
| 8 | `restart vector` while the hold is on | PASS |

### Guard 3 — owner resolution

**Property.** No snapshot is stored under a user id unless that user is proven to be the only person who ever had access.

**Assembly.** The workspace-exists, tombstone, membership, lease and removal reads, joined in one function that returns the namespace. `git-data-flush-refs.ts` accepts only that function's branded type, so a raw user id does not compile.

**Threat model.** Accidental drift, including a read that fails or returns nothing.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | A failed removal read is treated as no removals | RED |
| 2 | A second member with no lease row is ignored | RED |
| 3 | The caller passes a user id directly to the ref builder | RED |
| 4 | A solo workspace with one lease row | PASS |
| 5 | A solo workspace that already has a `.flush` lease row | PASS |

### Guard 4 — sweep before reap

**Property.** The reap deletes an older working copy only after that copy was proven saved, settled by a receipt, or its workspace was tombstoned.

**Assembly.** The `except` call of `reap_worktrees_generations` in `ci-deploy.sh`, the marking of every older copy before the sweep, and the one place that clears a mark. The `single` calls delete only the generation the same deploy just created, which no user has written to.

**Threat model.** Accidental drift: a reordered deploy step, or a sweep that did not run.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Move the reap before the sweep | RED |
| 2 | Move the marking after the sweep, then kill the sweep | RED |
| 3 | Marking fails and the reap still runs | RED |
| 4 | The sweep handles the first older generation and skips the second | RED |
| 5 | A mark is cleared on a push exit code instead of the listing proof | RED |
| 6 | A deploy whose older copies are all proven saved | PASS |

### Guard 5 — snapshot deletion

**Property.** A snapshot ref is deleted only after its work was restored and saved again, its owner discarded it, its account was erased, or its own expiry passed.

**Assembly.** Every deletion of a `flush/` ref. All go through one function in `git-data-flush.ts` that takes the reason and checks it. Repository erasure is the only other route.

**Threat model.** Accidental drift, above all a clean-up of "older" snapshots.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | A newer unanswered snapshot deletes an older one | RED |
| 2 | A receipt from a partial restore allows deletion | RED |
| 3 | Restored work is deleted from the store before the new copy is saved | RED |
| 4 | A second caller deletes a ref without the function | RED |
| 5 | A snapshot 30 days old, with its warning delivered | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "tooling that flushes every dirty worktree on web-1 to git-data" [brief] | Phases 2, 4 and 5 | mapped |
| 2 | "a read-only count of unflushed worktrees" [brief] | Phase 1, R4 | mapped |
| 3 | "Plan only" [brief] | Overview; no code in this branch | mapped |
| 4 | "Start from the comment of 2026-11-30 on #12870" [brief] | Research Reconciliation, R1 | mapped |
| 5 | "The plan must rule on: the ref namespace, lease takeover, restore on another host, what \"unflushed\" means, and whether the server drain writes worktrees back before a redeploy" [brief] | R1 to R5 | mapped |
| 6 | "Technical forks go to the CTO agent" [brief] | Rulings | mapped |
| 7 | "Every production act needs my typed go naming the exact command" [brief] | Production Acts | mapped |
| 8 | "The flush runs without SSH and reports per-worktree results" [issue #12870] | Phases 1 and 5, Observability | mapped |
| 9 | "The read-only count reads zero after the flush, with new sessions paused on web-1" [issue #12870] | AC 9 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phases 1, 2 and 5 | asks 1, 2, 8 | asked |
| Phase 4, deploy sweep | "whether the server drain writes worktrees back before a redeploy" | inferred — justification: the answer is no, and the loss it causes needs the same code; the owner's go covered this plan, and starting PR 4 needs its own go |
| Phase 4, expiry loop | — | inferred — justification: the CLO agent requires a 30-day limit before any snapshot is stored |
| Phase 1b | "ask the CTO fro the questions" | inferred — justification: the CTO agent ruled that the present loss should not wait for PR 4; it needs its own go |
| Phase 3 | "restore on another host" | asked |
| Data export and refs-assert edits | — | inferred — justification: without them an access export omits stored files and the rollback check fails on the new refs |
| Deploy hold | — | inferred — justification: a release during the flush would delete trees being counted |
| ADR, C4, census, runbook | — | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable`; the census text is wrong today |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform`, `.github`, `scripts`, `tests`, `knowledge-base`
- Planned files: 60 | Estimated changed lines: 5500
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the pull requests above, in that order

## Alternatives Considered

- **Keep dirty trees at the reap** instead of saving them: a full copy per deploy on a small volume, and
  the app still cannot open them.
- **One pull request:** too large to review at this threshold.
- **Wait for step 5 to start:** prolongs the present loss.

## Non-Goals

- #14414's restore test, power-off, volume detach and system-disk requirements: they go to #14799 and
  #12871 (R6). The owner has not confirmed the split yet.
- Building store backups (#14799), although act 5 depends on them, and the part of #14713 the sweep does not cover.
- Keeping one working copy across deploys, which would also save git-ignored files. It changes published
  policy, so it needs its own issue, a CLO ruling and an ADR. The CTO agent asks that it be scheduled.
- Destroying web-1 (#12871).

## Risks

- Act 5 now depends on #14799, which is open and not scheduled before launch. That moves the retirement of
  web-1 later than the epic assumes.
- git-data has no backup today, and snapshots are left out of the planned backups. Losing the store loses
  every open snapshot. The CLO agent accepts this and the drafted text says so.
- The present loss continues until Phase 1b is live, or PR 4 if Phase 1b is not started.
- One copy that can never be saved raises the alert on every deploy.
- The pause affects every host.
- DPD 8.2 promises 30 days' notice for some expansions. The CLO agent's working position is that it is not
  triggered; a release note and in-app notice are published anyway. The owner may choose the full 30 days.
- Not verified: how long a sweep takes on web-1 and its memory use beside the app (1.8 measures the count),
  how many dirty or shared trees web-1 holds, the live store flag, whether the last session host can be read
  on a brand-new chat, and pushes and deletions on the live git-data host. The fence was tested in
  throwaway stores only.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO agent, five rounds on 2026-12-27; final state in Rulings.

### Legal

**Status:** reviewed
**Assessment:** CLO agent, 2026-12-27. The count may proceed. Any production snapshot is blocked until the
Preconditions hold. Drafted wording: `knowledge-base/project/specs/archive/20261228-222608-feat-12870-worktree-flush/clo-wording.md`.

### Product/UX Gate

**Tier:** blocking
**Decision:** reviewed (partial)
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** not checked

#### Findings

CPO agent: SIGNED OFF WITH CONDITIONS on 2026-12-27. PR 1 may start. The sign-off does not cover the
restore design or any production act. The conditions are folded into R3, Retention and access, Notices,
The pause window and Phase 3. The wireframe is task 3.1 and blocks PR 3.

## Follow-up issues (filed 2026-12-27)

- #14806: uncommitted work is deleted by ordinary deploys (Phase 1b stops the loss; Phase 4 closes it).
- #14807: git-ignored files are deleted by every deploy; keep one working copy across deploys.
- #14808: a departed member's saved refs stay in a shared workspace's store.
- #14809: loss-determination supplement, the missing marker on breach-register row 2026-12-02, and the audit
  record of the 2026-12-27 CLO rulings.

## Test Scenarios

- Given a dirty tree and a deploy, when the sweep runs, then the work is in the store before the old copy
  is deleted (integration, real git).
- Given two roots, when a snapshot is taken in one and restored in the other, then tree ids match for
  edits, deletes, renames, untracked files, exec bits, symlinks, binaries, an unsaved commit and a linked
  worktree (integration, real git).
- Given a newer edit on a snapshot's path, when it is restored, then the newer file is unchanged and the
  saved one is under `restored-<timestamp>/` (integration).
- Given a git-ignored file on a restored path, when it is restored, then the file on disk is unchanged
  (integration).
- Given a removed member, a co-member lease row or a failed read, when the owner is resolved, then the
  namespace is `soleur-shared` (unit).
- Given any combination of tree states, when the count runs, then the class totals equal the trees listed
  (unit, property-based).

## Plan Review

Four seats on 2026-12-27: simplicity, architecture, TypeScript, user flow. All said "not ready" on the
earlier draft. Accepted: one ref per capture, marking first, fewer verbs, one total, the count first, a
separate flush lease, receipts in the store, one container per generation, the executor bundle, and exits
to zero for every state. Not taken: postponing automatic restore (CTO and CPO keep it) and one zero date per
host in place of receipts (CTO). A second review of the rewritten text found 18 defects; 14
were fixed directly and four were ruled by the CTO agent. That reviewer did not finish its repository checks:
the planned files were then checked and exist, but its remaining lookups were not made.

## Acceptance Criteria

- [ ] AC1. A test that fails on today's code shows uncommitted work surviving a deploy.
- [ ] AC2. A two-root restore gives equal tree ids for edits, deletes, renames, untracked files, exec bits,
      symlinks, binaries, staged-only content, an unsaved commit and a linked worktree.
- [ ] AC3. Every RED row in Guards 1 to 5 turns its suite red; every PASS row passes.
- [ ] AC4. No snapshot or receipt exists outside the R1 grammar, and none is ever pushed to GitHub.
- [ ] AC5. A data export holds a solo snapshot in a dated folder, also for a user with a live session, and
      declares a shared one by count only.
- [ ] AC6. Two unanswered snapshots of one workspace both stay restorable until their own expiry, and the
      warning is sent at least 7 days before it.
- [ ] AC7. A deploy to a held web-1 touches no worktree generation and still reaches the other hosts.
- [ ] AC8. The rehearsal restores a synthetic workspace on another serving host with equal tree ids and
      deletes one ref.
- [ ] AC9. With new sessions paused, web-1's final count reads `unflushed=0`, with no SSH used and per-tree
      rows in Better Stack.
- [ ] AC10. Public logs hold totals only; no log row holds an id, path, name, sha or raw git error.
- [ ] AC11. In `ci-deploy-flush.test.sh`, a forced failure of `run` before the seal, followed by `release`, brings web-1's app back.
