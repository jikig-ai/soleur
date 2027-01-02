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

# ADR-358: Unsaved workspace work is counted, then saved to git-data as dated snapshots

> **What is live (2026-12-27).** Only the count (#12870, PR 1): decisions 1 and 2. Nothing writes a snapshot or a receipt yet, so
> today the count can only find copies that are clean or unsaved. Decisions 3 to 5 are settled and not built. The status becomes
> `accepted` when a snapshot taken on one web host has been restored on another in a rehearsal.
>
> **2026-12-30 (#14806).** Carrying unsaved copies over a redeploy is built and switched off (`WORKTREE_CARRY_UNSAVED` is absent). Live
> from the same change: a session start in an existing copy records its date, and the app looks every 6 hours for carried copies, of which there are none yet.
>
> **2027-01-01 (#15006).** A session start brings an existing copy up to the user's saved work. It is live, whatever `WORKTREE_CARRY_UNSAVED` is.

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
   nothing. The total is an integer or `unknown`, and `unknown` never stands beside a number. An unsaved annotated tag and the
   patches of a stopped `git am` are unsaved work. Work outside the total that the count can see is printed beside it, and only when
   all of these are 0 does the answer read `FLUSHED`; otherwise it reads `FLUSHED_WITH_REMAINDER` and fails:

   | Number | What it counts |
   |---|---|
   | `reflog_only_commits` | commits that only a reflog still names |
   | `ignored_trees` | copies with git-ignored files (`.env`, build output); no snapshot holds them, so their owner has to be told. A tracked file that matches an ignore rule is counted here too, although it is saved; PR 4 corrects that |
   | `backup_pending`, `overlay_pending` | markers of a save or a restore that failed or still waits |
   | `outside_worktrees` | linked worktrees recorded at a path that does not belong to their own copy, so reading the copy did not cover their files |
   | `unknown_data_entries` | entries of `/mnt/data` that are not on the closed list in `ci-deploy.sh` |

   `reflog_only_commits`, `ignored_trees` and `outside_worktrees` cover only copies that could be read; a copy that could not is
   unflushed. `git_index_locks`, `tmp_packs` and `system` are printed too, and do not change the answer. The quiesce gate asks (at its
   check Q2) for a 0 in each of the
   six, so step 7 of #9421 holds until PR 4 of #12870 relaxes `reflog_only_commits` and `ignored_trees`, after their owners were told.
2. **The count is read-only and runs on the host.** `flush-count <host key>` in `ci-deploy.sh` mounts each root read-only into one
   container of the running image: every worktree generation, stopped ones included, and the pre-flip trees. A root without one valid
   result makes the whole answer `unknown`. `verified_at` is the time the count started, because work done after that is not in it;
   `finished_at` is beside it. The status script calls a result `STALE` 24 hours after its start, the age limit of the quiesce gate, and
   a run that only logged its start is `unknown`. The command names its host, is refused on another and is never fanned out. It is
   dispatched by hand (`web-worktree-flush.yml`), and `scripts/worktree-flush-status.sh` reads the last result from the logs. The
   public log holds totals; per-copy rows go to Better Stack with 8 characters of a keyed hash and no id, path, name or sha. The count
   reads the owner and the member count of each workspace from Supabase with the service role.
3. **A snapshot is a ref beside the user's branches, never one of them.** `refs/soleur/worktrees/<id>/flush/<time>/<host>.<generation>/<sha>`,
   with receipts under `ended/`. The commit is reproducible: fixed identity and dates, HEAD and the index as parents, then every
   unsaved tip. The message carries the raw text of each unsaved tag, and the index commit the patches of a stopped `git am`. `git-data-flush-refs.ts` is the only builder and parser of this grammar. No snapshot is ever pushed to GitHub.
4. **A snapshot is restored as uncommitted files**, and only automatically when it is the user's own, the target is clean on the same
   base, nothing would be overwritten and the last session was on that host. Otherwise the user is asked.
5. **Snapshots expire after 30 days**, with a warning at least 7 days before. (Working copies carried over a redeploy do not expire, see below.)

### A copy that outlived its repository (2026-12-29, #14806)

A disconnect deletes the copy on the host that handles it, and another host may still have one. Migration 215 records when a
workspace's repository was disconnected or replaced, in `workspaces.repo_disconnected_at`. A session start in either dispatcher, every
warm Concierge turn, and a message with attachments before they are downloaded compare the folder's creation time with it
(`server/stale-workspace-copy.ts`). Support sessions run no repository step and do not. A warm turn checks the workspace
its session was started for, not the one the user has open now.

- Older by more than ten minutes: the sessions that work in the copy are stopped, then it is deleted.
- Closer than that, or unreadable, or the recorded time cannot be read: nothing is deleted, a warning goes to Sentry, and the session
  continues. A copy that was opened while the time could not be read then counts as created at that moment, so the next good read does
  not delete the work done in between.
- A session that does not stop within 5 s, or a deletion that fails: the old copy is not opened, and the new session stops with a
  message. If the copy was already moved aside and only the later removal failed, the session continues in a new folder, unless that removal is still running.
- There is a leftover, and a repository setup runs on this host or, on a warm turn, new sessions are paused: nothing is deleted, and
  the turn is refused.

The trigger compares the repository, not the text, so a different spelling of the same address deletes nothing.

A host whose clock is more than ten minutes behind can make a new folder look older than the disconnect. It normally cannot clone, because GitHub refuses its token request, but it can still create an empty folder for a workspace without a repository. Once a session start has found the copy current, or has replaced it, the running process does not judge it against that disconnect again. Accepted: after a restart, such a host can still delete a folder made since the disconnect.

The rule holds only while a new copy always gets a new folder. A tool that copies the volume must not reuse a workspace's folder across
a repository change. Three kinds of leftover stay without a report, all on the side of keeping: every folder on a volume that was itself copied (they all get
a new creation time), one made on a host whose clock runs ahead, and one from a disconnect before migration 215, for which no time is
recorded.

Outside this rule, and tracked: the separate clone that repository setup makes in `/workspaces/<id>` (#14949), and readers that open a
copy without starting a session (#14950). The rulings are `cto-ruling-pr-1b-1.md` and `cto-ruling-pr-1b-1-review.md` in
`knowledge-base/project/specs/archive/20261228-222608-feat-12870-worktree-flush/`.

### Unsaved copies are carried over a redeploy (2026-12-30, #14806)

This ends the loss at a planned redeploy without waiting for snapshots. The setting `WORKTREE_CARRY_UNSAVED` switches it on. Its values,
the log line and the alerts are in the runbook
[unsaved-copies-at-a-redeploy.md](../../operations/runbooks/unsaved-copies-at-a-redeploy.md).

- **Move what is not proven saved.** While the old app still serves, a container of the new image gives each older copy a verdict, with the
  count's definition of unsaved and without writing to it (`server/worktree-carry.ts`). After the old app has stopped, a second look at file
  metadata has to confirm the copies that count as saved in the generation it used, or in all of them if that is not known. A copy without a verdict, or changed in between, is treated as unsaved.
- **The newest copy decides.** If a workspace has copies in several generations, the first one decides, in this order: the generation that the
  old app used, then the newest `prod-*`, then `first-boot`. An older one never moves, even if the newer one is saved and is deleted: it would
  come back as the user's current files. It stays, marked and with an alert. The file `carry-older` beside it keeps that true at later
  deploys: such a copy does not decide either. If the app used its generation again, the file goes and the copy decides. If the app's generation is not known, no copy
  of such a workspace moves, unless only one is without `carry-older`.
- **Move, never copy.** It is a rename inside one mount of the encrypted volume, into the generation that the new app mounts. The folder keeps its
  creation time, so the rule for a copy that outlived its repository still holds. An existing folder is never replaced.
- **Mark and name first, then move.** Before the first move, every copy that must not be deleted gets a marker with this deploy's random id (unless `backup-pending` or a marker folder that is a link or a file already keeps it), and
  its workspace a file `carry-stranded` in the new generation, which the app reports. The clean-up keeps a marked copy, and a move that succeeds takes the
  name away again. If not every mark and name could be written, or a generation, an entry, a copy's marker folder or a folder of tombstones could not be read, nothing is deleted. So a stop at any point leaves each copy moved
  or marked. A later deploy ignores the marks.
- **Deleting needs proof that every copy was decided.** The clean-up takes a copy without a mark for one that may go, so a command that fails in silence could delete one. Before
  it is allowed, a second list of all copies, read in another way, is compared with the copies that were decided. One that is missing, or a list that cannot be read, deletes nothing.
  In the clean-up itself, while this step marks copies, a marker folder that cannot be read keeps its copy, also against a tombstone.
  With `report`, copies that could not be read end the step without counts.
- **Erased stays erased.** For a copy without a verdict, a tombstone in any generation decides that it goes. This deploy's own answer
  that the owner exists outweighs one, and so does an answer that could not be looked up or read. If the owner is gone, or the copy is left over from a disconnect, `backup-pending` no longer protects it.
- **A leftover verdict is for one folder.** It names the folder's creation time and inode. If the old app has replaced the leftover with a live copy
  since the check, the verdict does not fit, and the copy moves.
- **Few rights.** The container that moves runs as root with three capabilities, `CHOWN`, `DAC_OVERRIDE` and `FOWNER`; the one that removes the verdict
  folder has `DAC_OVERRIDE` only.
- **Nothing here fails a deploy.** The check is told to stop after 240 s, takes at most about 50 s more if its containers hang, and costs no outage. Every Docker call that runs a container or removes one in this step has a limit on the
  host. Those during the outage take at most about 55 s together, reached only if Docker hangs; normally about 35 s at most, plus container starts. `outage_s` in the log line
  measures it.
- **A lost setting is a fault, not a decision to delete.** Once a host has run with `true`, only an exact `false` deletes as before. A record file on the
  volume says so. The log line and the alerts of an invalid value say if it is there or could not be looked up (`recorded=1`). It is written before anything else, so only a volume that is not there or cannot be written leaves a host without it; such a host then deletes as
  before when the setting is removed. An invalid value writes no record: after a typo, `report` would otherwise be impossible without a deleting `false`.
- **An alert of the outage is logged at once** and sent to Sentry when the app runs again, or when the script ends.
- **No time limit, but a review.** A carried copy keeps the date of its first carry over later moves, and a session start in an existing copy records
  its date (not one of support). After 30 days without one, the app alerts (`server/carried-copy-review.ts`). The same 6-hourly pass erases a carried copy whose
  owner is gone.
- **What leaves the host** is counts, closed words, the host key, the names of generations, Docker's redacted message if it refuses a check, and 8 characters of a keyed hash in the app's alerts.
  The verdict files name workspaces; they exist until the deploy script ends, a later deploy removes what a crash leaves, and their containers have no log driver.

**Before `true`:** a carried copy stays in use for longer, and two hosts serve users, so it can be older than work saved from the other host.
Only a fresh clone fetches the saved work today. #15006 brings existing copies up to it, and has to be live first. The runbook has every condition.

> **Superseded 2027-01-01 (#15006):** a session start in an existing copy fetches it too, see "An existing copy is brought up to the saved work" below.

Accepted: work that a user adds to a leftover copy between the check and the stop of the old app is deleted with it. That needs a session that
kept the leftover open after two failed reads, and carrying the copy would not give the work back: the next session start deletes it.

Accepted: a workspace that is erased between its verdict and the stop of the old app still counts as one with an owner. Its copy in an older generation then moves, and the
app's review erases it at its start; or it stays, until the next deploy whose check finishes. That is a window of a few minutes. Comparing the time of the tombstone
with that of the verdict file would not close it: the verdicts are appended one by one, so the file is usually the newer one.

Accepted: after a host replacement whose first deploy did not finish this step, or did not know which generation the app used, the next one goes by name, and an older copy can
show as the current one. Nothing is deleted. The runbook holds deploys for that case.

A copy with a `backup-pending` marker is not moved, as before. A copy that could not be moved is not shown to its user, and it is
never merged with a copy that a later session makes; it stays, and the alert repeats. All of `<generation>/claude` is still lost at a redeploy.

The rulings are `cto-ruling-phase-1b.md` and the later `cto-ruling-pr-1b-*` files, the latest first, in the folder named above, and
`knowledge-base/legal/audits/2026-12-29-clo-ruling-14806-unsaved-copies-across-deploy.md`.

### An existing copy is brought up to the saved work (2027-01-01, #15006)

Two web hosts serve users, so a copy on one can be older than work that was saved from the other. While `GIT_DATA_STORE_ENABLED` is on, a session
start in a valid existing copy fetches the user's saved work and fast-forwards the copy to it (`server/store-catch-up.ts`). There is no other
switch. Support sessions do not do this. If it is not safe, no file and no branch changes, the user sees the stale-work card, and an alert fires. A merge
that starts and then fails can leave files of the saved version.

**Two phases.** The network comes first, without a workspace lock, so that a store that hangs blocks nobody's turn. Starts in one copy take turns
there, because each member's fetch replaces the refs of the one before; the wanted commit is therefore noted by id. The phase ends 45 s after the
start arrived. Only a copy that is behind then takes the permission lock and the git lock, in this order, waits at most 15 s for the second, looks at
everything again and merges, without the network. The checks have 20 s, the merge 120 s.

**What it asks.** First: the copy is on a branch with a commit, its config may be used, and the store has a saved version of that branch. Without a
branch or a saved version, or for a user who is not a member, nothing happens (`not_compared`), but a card goes if a fetch succeeded and
found no saved version of the branch, unless one of the reasons below keeps it. If the store has no repository for the workspace yet, the card stays until
the next clean save. Then it can end as follows. If two rows fit, `undo_unknown` counts before a merge that failed before, and that before `local_change`;
an unfinished git operation before a lock file, a lock file before a sparse copy, a sparse copy before every other local change, and that before a filter.
Only what git's own merge finds (an edited file, or an unsaved file where the saved work has one) comes after the filter.

| Finding | Outcome | Card and alert |
|---|---|---|
| The copy has everything that is saved | `current` | Removes a card, see below |
| The branch's log shows that the user took the saved version back | `undone` | Removes a card, see below |
| The histories do not compare, also with 200 more commits of the branches from GitHub | `copy_diverged` | Both; no alert if a rescue branch already holds the saved version |
| Only a part was taken back, or the branch's log is cut off, or the branch was made again, so that an undo cannot be ruled out | `copy_behind`, `undo_unknown` | Both |
| An unfinished merge, cherry-pick, revert, rebase or parked change; a deleted file that would come back under its name; a file that git refuses to overwrite or remove; staged work above or below a path that the saved work changes or deletes, unless the saved work has the same; a file or a link where a recorded repository was; anything unsaved, or a git repository, in a folder whose place the saved work gives to a file, a link or a new submodule, except a working repository exactly where the new submodule comes | `copy_behind`, `local_change` | Both |
| The copy's config names a filter or a hook, has merge options for a branch with `=` in its name, makes the copy sparse, rewrites an address, or cannot be read in time. A hook or an address is found before the fetch, so the copy can also be up to date | `copy_behind`, `filter_config` | Both |
| A lock file stays, a step fails or runs out of time, or a merge in this copy was killed or failed before | `copy_update_failed` | Both |
| The store cannot be reached, or nobody can say if the user is a member | `store_unavailable` | Both, with the store's own reason, or `other` |
| None of these | `forwarded` | Removes a card; an information event with the host and the duration |

A card is not removed while a rescue branch exists in this copy, or while another branch of the copy is behind its saved version or has diverged from it. A
warning in the log says which. A rescue branch that exists only in the store does not keep the card (#14011), and a ref that one member planted can keep or remove
a card, in a shared copy also another member's. No work changes. A fault of the store's host key keeps the alert it already had.

**When a result is used again.** Starts that overlap share one result. After that, only a result that shows the card is used again, for a minute: behind a silent
one the other host can have saved. A `local_change` is not used again, because the user may have dealt with it. So in a chat with a department leader a turn
normally makes one membership check and one fetch.

**Why these checks.** git can exit 0 and still harm the user. It brings a deleted file back, overwrites an ignored one, writes conflict markers from a
leftover `MERGE_AUTOSTASH`, and moves no branch with `mergeoptions=--squash`. So deletions are looked up on the disk, each setting that could change
the merge is pinned, and `forwarded` needs the branch to stand at the saved commit. git changes only the paths that
differ between the two commits, and what lies above or below them, and around them it does not always look: it drops staged work, and deletes a folder with
the git repository in it. So the step looks around each of these paths, in the index and on the disk. This is about files and staged work. Which unsaved
files git lists can change anywhere in the copy, see below. A new submodule would hide the files in its folder from git, and with a broken `.git` in it
`git status` fails in the whole copy, so both stop the step too. A working repository there does not: git still shows it, and the agent's sandbox cannot move
a repository that lies directly in the workspace folder. The look has no limit on the number of files. It pauses for the other work of the process, and ends
with the 20 s of the checks. In a sparse copy git overwrites an untracked file, so such a copy is refused; the agent's sandbox cannot make one.

**What a changed config can still reach.** Whoever can write into a copy can change its git config. The SSH command names the store's host and path itself,
so a rewritten address does nothing. The request to GitHub uses the address on the workspace's row, and a token that can only read this one
repository. GitHub enforces that through the token's permission (`contents: read`). The function that hands it out (`scope` in `git-auth.ts`) does not:
with another permission it would also push. If the config changes between the check and git, that token is what can leak: it reads what the copy already is a clone of, for an hour at most.

**After `copy_behind`, `copy_diverged` and `copy_update_failed`, the pull from GitHub is left out** (`syncPull`, leader sessions): it would commit the `knowledge-base/` files that are in the way. The
end-of-turn commit stays, because without it a deploy could delete that work. If the turn adds a commit, the copy has diverged. The save keeps both versions, the
store's on a rescue branch, and the agent offers the merge.

Accepted:

- A fast-forward can run while another conversation works in the same copy. What that conversation changes from the check on is not
  protected.
- An ignore rule that comes with the saved work (`.gitignore`, or `ignore` in `.gitmodules`) also applies to unsaved files that are already in the copy. They
  stay on the disk, but git no longer lists them, and the saves leave them out from then on, as after any `git pull`. A later deploy can delete them without a
  notice.
- A filter that is added to the config between the check and the merge runs, in the app's container (the same gap as D26(3) of the carry step).
- A merge that is killed, after 120 s or by a shutdown of the process, or that fails while it writes, can leave half-written files. The step then reports
  `copy_update_failed` for this copy until the copy contains that saved version, has diverged or is replaced, or its log shows that saved work may have been taken back. A restart of the process forgets that, and the next
  start can take the files for a change of the user's. The end-of-turn commit may also save half-written `knowledge-base/` files and push them to GitHub. The whole
  version stays in the store or on the rescue branch. The same can happen after a merge that could not lock the branch, if the saved work then changes the same file
  again, or has a file in the place of a folder. A refusal whose text was cut off at the 120 s counts as a failed merge too. While the store does not answer, or on a
  branch without a saved version, the step cannot report this, and the pull from GitHub runs.
- git deletes old entries of a branch's log. Then a copy can stay `undo_unknown`, or, if only the entries of the undo went (after 30 days), the work that was taken
  back returns without a notice (#15102).
- While the store does not answer, each user waits again about once a minute: 8 s if it drops packets, up to 25 s if it is slow. In a shared
  copy the members wait one after another, each at most 45 s. If users report waiting in a real
  outage, this is looked at again.
- While this step waits up to 15 s for the git lock, other turns in the copy wait too.
- In a Concierge chat that was already open, the agent may not know why the card shows. A new chat does (#14011).
- After a store outage or an unanswered membership check the agent no longer knows of a local change that an earlier start found. The first start that reaches the
  store finds it again. After a switch to a branch that is then saved, it does not know either, while the card stays.
- After a teammate's fetch the agent can name the wrong files, because the stored refs are then the teammate's. Nothing is discarded without the user's word and the
  offer of a copy.
- A branch that exists only in the saved work, also after a rename or a delete here, is fetched but not announced, and does not keep a card. The save at the end of a session has the same rule.
- The folder of a submodule is not moved with its commit.
- The merge overwrites `ORIG_HEAD` and removes a prepared commit message.
- If the saved work has files below a folder that is a git repository of the user's here, recorded or not, they are written inside it. Nothing in it changes, but from then on git lists its files as ordinary unsaved files of this copy, also those that only its own `.git/info/exclude` names, and a commit by the user or the agent can take them.
- The automatic commit does not take new files of another git repository in `knowledge-base/`. It gives git exact file names only, never a folder, and of the new files only those with no other repository above them. Another repository is a folder with a `.git` that is not empty, also a broken one, a bare repository, or a folder that cannot be looked at. So one leftover `.git` in `knowledge-base/` keeps every new file there out of the automatic commit, until it is gone or the user or the agent stages the file (`git add -N` counts as staging here). What this repository already has in such a folder is still committed. A repository that git names as one entry is recorded by its commit id only, as before, without a warning; one without a commit is left out. A saved note that is moved into a repository of that kind is deleted from GitHub by the next automatic commit, also as before, and only the history keeps its text.
- While the automatic commit leaves something out, it also leaves out every deletion that nobody staged, because the file can have moved to there. So a file that the user deleted stays on GitHub until then, and comes back in a fresh copy. One warning (`kb-sync.other-repository-left-out`) gives the number of both, and an alert of the same name e-mails us.
- If somebody sets `core.ignorecase` in the copy, an untracked file whose name differs only in case from a new file of the saved work stays on the disk, but `git status` no longer lists it, and no save takes it.
- A file that the user deleted here without saving that comes back under its new name if the saved work renamed it.
- If the saved work has a `.gitmodules` that git cannot read, and the copy has a recorded repository, `git status` fails in the whole copy, as in a fresh clone. Correcting the file repairs it.
- In a folder without write permission a deletion of the saved work is not done. The file stays as an unsaved one, and the outcome is still `forwarded`.
- If a linked worktree was forced onto the same branch, it shows the new saved work as staged for removal, and a commit there takes that work back.
- If the saved work brings a `.gitattributes` that changes line endings, such as `* text=auto`, `git status` still lists a file in which only the line endings were edited, but `git add` stages nothing, so the saves leave that edit out.
- A session start can wait for 45 s of network, the locks, the checks and the merge. The wait for the permission lock has no limit, as before.
  A Concierge start first reads the lease holder, at most 5 s, which `duration_ms` does not count. If `duration_ms` of
  `forwarded` passes 10 s at the 95th percentile, the wait is redesigned.
- If one member takes work back in a shared copy, another member whose saved version holds it gets no notice.
- In a shared copy, one member's fetch replaces the stored refs of another. They can read that work, as in a fresh clone.
- "Sync now" can report a failure while a save or this step holds the git lock, now also across the two server bundles. Pressing it again works.
- Work that a user took back stays in the store, and comes back in a fresh copy or on the other host (#15102). This step only avoids that within one copy.

The rulings are in `knowledge-base/project/specs/feat-one-shot-15006-store-catch-up/` (`cto-ruling.md`, `cto-ruling-review.md`, `cto-ruling-fix-round-1.md`, `-2.md` and `-3.md`, and `cpo-ruling.md` and
`cpo-ruling-review.md`; where two of one author differ, the later one wins), and in
`knowledge-base/project/specs/archive/20261228-222608-feat-12870-worktree-flush/cto-ruling-pr-1b-2-review.md` (C1 to C7).

## What the count does not see

A copy is read piece by piece. The count therefore looks at every entry before and after the read (name, inode, change time, size; not the
objects), and a copy in which anything changed is unflushed with `changed_while_read`, even if it reads clean. That is harmless: count
again, and if it stays, when that workspace is idle. It says nothing about work done after the read, so only a count taken with new
sessions paused, and with none still running, can carry a decision to delete something.

Accepted, and outside every number. `FLUSHED` means that nothing the count can see is unsaved; it does not vouch for these:

- **All of `<generation>/claude`**, which is the app's `/home/soleur/.claude`: session transcripts, and whatever else is kept there. Messages and tool calls are in the database and a session resumes from them, but the
  full transcripts are lost at every deploy today, and with web-1.
- **Any other entry directly in a generation folder.** The deploy user cannot list these folders, and only root helpers can write there;
  the prep helper and cloud-init create `worktrees` and `claude`, nothing else.
- **`/mnt/data/lost+found`**, what a disk check recovered. Only root can read it. Before web-1's disk is destroyed (act 5 of the plan), it
  has to be proven empty, and each generation proven to hold only `worktrees` and `claude`.
- **The service entries inside a root**, printed as `system`: the markers, unfinished data exports, the private copies of approved pushes
  (`.soleur-push`, commits that the workspace had when the push was approved) and the cron jobs' own clones.
- **The system disk, the app's `/tmp` and the containers' own layers.** #12871 decides about web-1's disk.
- **Commits that only `refs/remotes/*` names.** That is git's note about a remote, not proof that the store has them.
- **What the user threw away or git never tracked:** a dropped stash, staged content that was replaced, a commit that no branch, tag, stash or
  reflog names, a commit message being written.
- **Anything else inside `.git`:** settings and branch descriptions, hooks, the data of other tools (`rr-cache`, `annex`), the todo list of a
  stopped rebase, the state of a bisect, and any file or repository put there.
- **Large files (LFS): only the version that is on disk now is captured.** Older versions, and those of other branches, tags, stash entries
  and removed worktrees, are not. Git holds only their pointers.
- **A linked worktree whose folder is gone** counts by its HEAD and index alone; its uncommitted files went with the folder.

## Consequences

- A count holds the deploy lock for up to about 40 minutes, and 80 at the hard limit, also when its GitHub run is cancelled or gives up.
  `scripts/worktree-flush-status.sh` shows its result, or the time by which the host will have stopped it: a count that ended early looks
  like a running one until then. The lock refuses and does not queue:
  a deploy or restart that reaches the host meanwhile fails at once with `flush_count_running`, the emergency `enable` of web-1's
  Inngest unit included (that unit is quiesced by record, ADR-307). Jobs in the group `web-1-swap` wait in GitHub instead, and the
  workflow refuses to start while another workflow of that group has an unfinished run. That check and the queue are not one step, and
  while a count runs, a second waiting job still cancels the first.
- `op=rollback` of the Inngest cutover needs that lock after it stopped the dedicated scheduler. It therefore reads web-1's deploy status first
  and refuses, with nothing stopped, while that reports a run or cannot be read. So a harmful dedicated scheduler cannot be stopped
  this way during a count. The one status slot can hide a holder: a request refused before the lock (a malformed command, a wrong host)
  overwrites it, and the rollback then goes on and can be refused at the re-enable. A count that starts while the rollback waits for its
  confirmation still refuses the re-enable; the run then says that no scheduler runs and asks for a second dispatch.
- The probe behind the heartbeat `web_bash_synthetic` sits out while the lock is held, so a long count can page.
- One copy gets 300 seconds from the start of its read. No git call and neither look over its files runs past that, and the copy is then
  unflushed with `timed_out`. Reading refs and checking the object store have limits of size and number instead. Eight stalled copies use
  up a whole count. A copy that is only large reads the same: see `timed_out` below.
- After three failed listings of the store in a row the rest of that root is unflushed without being asked for, with the last failure as its
  reason. The total is then too high, never too low.
- A killed container leaves its index copies, which hold file names, on the encrypted volume until the next root or the next count.
- Only web-1 can be counted today: the deploy endpoint reaches no other host.
- The container shares the host with the live app: 1536 MB of memory, 256 processes and threads, and a low CPU weight. Its disk
  reads have no limit. Its effect on the app's latency has not been measured; the first run will record it.
- A fresh zero is not permission to wipe a disk while sessions can still write.
- The quiesce gate's `unflushed_work` and `dirty_worktrees` have a producer; both carry the total, so "dirty" there means "not proven
  saved".
- The planned backups of git-data (ADR-356, not merged yet: PR #14803) must not copy `flush/` or `ended/`, or a snapshot would outlive its expiry.

## When there is no total

No total means that nothing is known to be saved. Never delete or move a generation, a copy or an entry of `/mnt/data` to make the count
work.

**A deploy or a release has a price here.** It starts a new generation and deletes every older one without a marker, with the unsaved work in
it (#14806), and the next count then reads less without anything having been saved. The rows below that ask for one mean the next
routine deploy, never an extra one, until `WORKTREE_CARRY_UNSAVED` is `true` on that host.

| Cause | What it asks for |
|---|---|
| `executor_absent` | The image that runs has no counter; the next release brings it |
| `timed_out`, `timeout` | The budget, or the wrapper's 4800 s, ended the run. Look for a copy that stalls first: rows of `worktree-flush-count-tree` with the reason `timed_out`. Leave it where it is: its owner's work may be in it. A stalled copy needs a fix in the reader, a large one a higher `WORKSPACE_TIMEOUT_MS`. If there is none, raise the three limits together: `FLUSH_COUNT_BUDGET_SECS`, above it the runner's `REDEPLOY_TIMEOUT_S`, above that `timeout-minutes`; all below the 4800 s at which the wrapper kills |
| `killed` | Usually the memory cap: count again, then raise the cap or find the copy that needs it |
| `container_refused` | The line `WORKTREE_FLUSH_DOCKER_REFUSED` holds Docker's message |
| `root_not_mounted`, `root_proof_failed`, `worktrees_luks_not_mounted`, `worktrees_mount_unsafe` | The encrypted volume is not where it belongs; stop, this is not the count's fault |
| `root_unreadable`, `markers_unreadable`, `root_missing` | Nothing was counted in that root. The host logs which one: `--grep WORKTREE_FLUSH_ROOT_UNKNOWN`. Count again; if it stays, the owner or mode of that folder is wrong, which is a fault of the prep helper to fix in code |
| `generation_unrecognised` | An entry beside the generations; find out what it is before anything deletes it |
| `listing_unstable` | Folders kept appearing; pause new sessions and count again |
| `host_unverified`, `config_missing`, `store_disabled`, `flush_count_wrong_host` | The host key, the store's settings or its flag; the last: the request named another host |
| `executor_failed` | Usually a defect: the Sentry event `worktree-flush` has the cause, if the program started. Without an event, the scratch folder could not be emptied |
| `result_invalid`, `flush_count_malformed`, `reduce_failed` | Two of the image, `ci-deploy.sh` and the reader disagree about the format: update the checkout that reads, then let both others reach the same release. If it stays, a defect; `reduce_failed` always is one, in `ci-deploy.sh` |
| `flush_count_unknown`, `flush_count_failed` | One or more of the causes above, printed as `causes=`. Without `causes=`, the host's own word is in `reason=`: look that up here |
| `flush_count_running`, `flush_count_busy` | Another run holds the lock; count again when it is done |
| `flush_count_timeout` | The runner stopped waiting; `scripts/worktree-flush-status.sh` has the result if the host finished |
| `command_malformed` | The request did not have the shape the host expects: a defect in `web-worktree-flush.yml` or `track.sh` |
| `flush_count_no_image` | No app container runs on the host, which is an outage of its own; repair that, then count |
| `flush_count_scratch_failed` | The scratch folder `/mnt/data/worktree-flush` could not be made: the data volume is full or read-only, or that path is a link. Make the volume larger; delete nothing on it |
| `flush_count_unlistable` | `/mnt/data` or `/mnt/data/worktrees` could not be listed. Count again; if it stays, the owner or mode of that folder is wrong |
| `doppler_unavailable`, `doppler_token_missing`, `doppler_fetch_failed` | The host could not get its settings; the next deploy fails the same way. Repair that first |
| `action_unknown` | The host's `ci-deploy.sh` is older than the count: let `apply-deploy-pipeline-fix.yml` deliver the current one. That workflow can redeploy the app: see above |
| `unhandled` | The script ended early: its own lines in Better Stack, `--grep 'FATAL: ' --grep 'FAILED: flush-count' --grep DEPLOY_ABORT` |

## Alternatives Considered

| Alternative | Why not |
|---|---|
| `refs/checkpoints/` | The fence refuses it |
| Refs under `heads/` | They could reach GitHub, and a stash commit can hold a `.env` |
| Counting inside the running app | It sees only its own generation |
| An internal HTTP route | It is answered by whichever host the request reaches |
| A database ledger of snapshots | The time is in the ref name; a second record could disagree with the store |
| Copying a folder into the new generation instead of renaming it | Needs free space and time without an app, and gives the folder a new creation time |
| Keeping older generations and moving nothing | The work would be kept, but its user could not reach it |
| Failing the deploy when a copy cannot be moved | A security fix must not wait for one workspace |
| Snapshotting at session end or shutdown | The deploy sweep covers it; a host crash between deploys can still lose work, as ADR-068 accepts |
