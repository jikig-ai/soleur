---
title: Unsaved copies at a redeploy - ask the CLO by 2027-06-30 if the change has no start date (#14806)
last_reviewed: 2026-12-31
review_cadence: quarterly
---

# Runbook: unsaved working copies at a redeploy (#14806)

A redeploy of a web host gives the app a new, empty storage generation and deletes the older ones. With the setting
`WORKTREE_CARRY_UNSAVED=true`, it first moves every working copy that is not proven saved into the new generation. Design:
[ADR-358](../../architecture/decisions/ADR-358-unsaved-work-snapshots-in-git-data.md), section "Unsaved copies are carried over a
redeploy". Code: `carry_*` in `apps/web-platform/infra/ci-deploy.sh`, and `server/worktree-carry.ts` and
`server/carried-copy-review.ts` in `apps/web-platform`. Legal record: Art. 30 register, PA-2.

**The setting is absent (2026-12-30).** Until it is `true`, a redeploy deletes unsaved copies as before. The rules for a deploy in
[git-data-luks-cutover-5274.md](git-data-luks-cutover-5274.md) ("After RF6, before a rollback or any deploy while the flag is true")
hold in every state of the setting.

**No start date yet.** The header of this file makes `review-reminder.yml` file an issue on 2027-04-01. If Section 4.2 of the Data Protection
Disclosure then still has no start date, ask `soleur:legal:clo` at once; the latest day is 2027-06-30. Keep the issue open until the answer is in
the CLO audit. Change `last_reviewed` only then, and for no other reason. Remove the header when the start date is published or the plan is dropped.

Reading needs no SSH. Three repairs have no tool yet: a marker folder that is a link or a file, the removal of `carry-older`, and a volume that is full,
read-only or damaged. For those, the action is a P1 issue.

## The setting

Each web host reads it from Doppler `prd` at each of its deploys.

| Value | What a redeploy does |
|---|---|
| absent, `false` | Checks and moves nothing. Deletes copies as before; those with a `backup-pending` marker stay |
| `report` | Checks, and counts what would move. Writes nothing to the copies or their markers, and deletes as before |
| `true` | Moves what is not proven saved. Deletes what is saved, what belongs to an erased workspace, and what is left over from a repository disconnect |
| anything else, also `True` or an added space | Checks and moves nothing. Every copy that is not of an erased workspace stays in its generation, with an alert |

Once a host has run with `true`, only an exact `false` lets it delete copies as before. Absent and `report` are then handled like the last
row.

**Each change needs the owner's typed go, which names the value; so does removing the setting, or setting `true` again:**

- `report`, after the procedure of CLO condition B9 exists (see `true`). Before the first deploy with it, read the stored value back and compare it exactly: a typo keeps every copy;
- `true`, after one observed `report` deploy on each serving host with `outage_s` of 15 or less, after #14949 and #14950 are closed, after a procedure exists to
  return a copy that was not moved to its owner, or to delete it, within 30 days of the first alert (CLO condition B9; it also covers the repair of a
  marker folder, the removal of `carry-older`, and a newer copy in `first-boot`), after the start date and the full text are live on all three pages, as in
  Addendum 11 of the audit and its supplements, of which the latest wins (task 1b.16 published only an advance notice without a date), after #15067 is closed or the two sentences that it names
  are corrected (that comes before the start date is published), after the CLO has read the final code and text (B1), and after
  the change that brings an existing copy up to the saved work (#15006) is live on both hosts, with a section here on a stale-work card that stays ("A session start that could not load the saved work"), after #14011 is fixed or has gone back to the CPO, and after
  "D3" of #15102 is solved (an undo whose log entries git has deleted returns without a notice; copies that live longer make this likely). Without the change of #15006, a carried copy that is older
  than the saved work goes on showing old files. `outage_s` of a `report` deploy does not contain the marks, the names, the second list of all copies and the moves. They share 20 s. If all but the moves
  need more, nothing is deleted, and every later deploy stops in the same way (`rc=6`, or `rc=124` with very many copies). If only the moves do, the rest is marked, named and counted as `failed`, and
  the clean-up runs. If one host reports more than 50 unsaved copies (`unproven`, `edits`,
  `no_entry` and `unread` together), measure the step with that number of copies first. Before `true`, run the helper once in the released image, with the options of
  `ci-deploy.sh`, on made-up files, and compare the time of `last-session`: `report` cannot show missing rights, because it mounts read-only. The go for `true`
  also covers the hold of deploys in "The first deploy after a host was replaced", and starting the two workflows once after it.
  The owner gives this go before the start-date PR merges. The value is set only after the published text has been read back on all three pages and the release of that PR has finished on both hosts.
  From then on, no production deploy runs before 00:00 UTC on the start date. If the value is not set in time, the date on the pages is corrected before it arrives (audit, Addendum 11, answer 6, step 4);
- `false` after `true`, once Phase 4 has saved the carried copies and the published text is changed (CLO condition B5), and the last `true` deploy on each host
  has logged `check=finished`, `failed=0`, `conflict=0`, `kept=0` and `backup_pending=0`, without `carry_reap_skipped`, and with `delete_failed_count=0` in its
  `WORKTREES_REAP` line. Copies that were not moved are returned first (B9). The `false` deploy follows promptly. It deletes every unsaved copy without
  `backup-pending`, and one with that marker whose owner was erased would stay for good. If `backup_pending` stays above 0, the CLO decides before the go. A return
  to a `ci-deploy.sh` without the carry step has the same effect and needs the same go.

**The emergency stop** is to remove the setting. Both hosts read the same value, so read the newest carry line or alert of both first:

1. The stored value is `report`, and the newest line of both hosts says `mode=report`: nothing is kept because of the setting. Remove it at any time on the owner's go.
2. Both hosts say `recorded=1`, and each has a line with `mode=true` within 90 days, with no later `carry_setting_dropped` with `setting=false` and no new volume: the copies are
   protected when the value is removed or corrected. Nothing then moves and nothing unsaved is deleted, so users are without their unsaved files until the setting is back, see "A copy
   that was not moved".
3. Anything else, a missing line included: the copies are not protected. Do not change the value until the copies are returned, for at most 30 days from the first alert. If they cannot
   all be returned by then, ask the CLO before that day. Write to owners as in "A copy that was not moved". Correct the value to `true` only if every condition for `true` above is met and
   the owner has given the go.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 90d --grep 'WORKTREES_CARRY: mode=true' --grep 'reason=carry_setting_dropped'
```

Check before `report` that this search returns the lines of all 90 days: a missing `setting=false` alert would make case 2 look true. Every deploy that keeps all copies leaves another set of them on the disk, so watch its free space.

**A rollback to an image without the check, with the setting `true`:** `carry_check_unfinished` comes with `executor_failed_2` (an image that has only
the count) or `executor_absent`. Every copy then counts as unproven and moves, saved ones too. Nothing is lost.

## What a deploy logs

One line per deploy and host, unless the setting is off or the deploy ended before the old app stopped. No line can also mean that the script was stopped during
the outage: see the deploy state. Copies may have moved then; the next deploy carries them on.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep 'WORKTREES_CARRY: '
```

`mode` is the setting, or `keep` for the last row of the table above. `check` is `finished`, `unfinished` or `none` (no check ran).
`mounted` is the generation that the old app used; `unknown` after a failed start, when Docker did not answer, and with `keep`. `recorded=1`: the host has run with `true`, or that could not be read, see "The emergency stop".
`counts=unknown`: the step that moves copies did not finish. `precheck_s` passed while the old app still served. `outage_s` is
the part of the outage that this step adds. With `report`, the clean-up deletes everything but `backup_pending` as before, and the counts say what
`true` would do. The counts:

| Count | Copies |
|---|---|
| `saved`, `gone`, `disconnected` | Deleted by the clean-up that follows. A saved copy with a `backup-pending` marker is not: it counts as `backup_pending`. Nor is any of them if `retained=` in the line `WORKTREES_REAP` names their generation with `probe_failed`: its markers could not be read. With `ws_probe_failed` only the copies whose markers could not be read stay; with `delete_failed` a deletion stopped part of the way |
| `moved` | Now in the new generation; in `report`, would be |
| `failed` | The move failed. They stay in their generation |
| `conflict` | Another copy of the same workspace takes precedence, saved or not: the one in the app's generation, or the one that decides (the generation the old app used, then the newest). If it is not known which one the old app used, none of several copies takes precedence, and all of them count. This one stays where it is, in later deploys too, except the newest one of several where it was not known which generation the old app used: that one can move at the next deploy. Nor does it stay if the old app used its generation again |
| `kept` | Left in their generation, because the setting is invalid or missing, or because a marker folder or a newer generation cannot be read |
| `backup_pending` | Left in their generation, as before, and not moved while the marker is there. One that is not saved is named too (`carry_stranded`). Not if the owner is gone: with `true`, the marker then goes with the copy |
| `unproven`, `edits`, `no_entry`, `unread` | Why a copy is not proven saved: no result; unsaved work; the store has nothing of it; the copy or its result was not readable, it changed during the check, or the second look did not finish |

## Alerts

All come through the Sentry alert `workspaces-luks-drift`; `reason` tells them apart. None of these is a fault of the encryption.

**From the host**, without a workspace:

| `reason` | Meaning | Action |
|---|---|---|
| `carry_setting_invalid` | `cause=value`: the setting has none of the four values. `cause=record`: the note that this host runs with `true` could not be written. Copies were kept | Read "The emergency stop" above before you change the value: if the copies are not protected as described there, only the invalid value itself, or `true` with all its conditions met, keeps the copies. For `record`, the volume is full or read-only: a P1 issue, and keep `true`. No unsaved copy moved, so go on with "A copy that was not moved" as well |
| `carry_setting_dropped` | The host has run with `true`, or that could not be read, and the setting is now absent, `report` or `false`. `copies=kept`: nothing unsaved was deleted. `copies=deleted_as_before`: it was an exact `false` | If this host never had `true`: a P1 issue for the volume, and leave the setting as it is. The next deploy can delete the kept copies, as it did before this step existed. Write no letter. `kept`: set `true` again, or `false` on the owner's go, within 30 days of the first alert; otherwise ask the CLO. No unsaved copy moved, so go on with "A copy that was not moved" as well. `deleted_as_before`: none right after an approved `false`, otherwise a P1 issue |
| `carry_check_unfinished` | Copies of the named generations have no result and were treated as unsaved. `cause=no_folder`: the step could not start, so nothing moved. The clean-up did not run, except with `report`, where it deleted as before | `no_folder`, except with `report`: no unsaved copy moved, see "The step did not finish". `root_unreadable` together with `carry_reap_skipped`: also there. Otherwise none the first time: the next deploy checks again. Twice in a row: an issue with the words in `generations=`. `look=second`: the check after the old app had stopped did not finish, so the saved copies of that generation moved too. The words: see "How a check ended" |
| `carry_move_failed` | `failed`, `conflict` or `kept` copies did not move, or the step did not finish (`cause=unfinished`, with the `rc` explained below). `generation=` is the new generation; the copies are in an earlier one | "A copy that was not moved"; for `cause=unfinished`, "The step did not finish" |
| `carry_reap_skipped` | Not every copy could be marked and named, or the step did not end by itself, so this deploy deleted nothing | With `carry_move_failed` or `cause=no_folder`: see there. If that `carry_move_failed` has counts instead of `cause=unfinished`, a copy may have no name: also "The step did not finish". Alone: copies that could not be read, or all of them, stayed behind without a name, see "The step did not finish". It can also mean that the second list of all copies failed or did not match, or that tombstones could not be read. Then everything else may be marked, named and moved. The log does not say which. Twice in a row: a P1 issue, because the volume is full, read-only or damaged |
| `carry_generation_kept` | The new app did not start after the move had begun, so the new generation was kept | Repair the deploy. The next one carries the copies on |
| `carry_folder_left` | The folder with the results, which names workspaces, could not be deleted | None the first time: the next deploy tries again. Twice in a row: an issue |

`generation_retained_backup_pending` can come with these: the clean-up sends it whenever a generation stays, also for a copy that this step marked
(`retained=<generation>:marked`).

If its `delete_failed_count` is above 0, a copy of an erased workspace may have stayed: file a P1 issue. Such a copy has to be gone within one month of the deletion request.

**How a check ended** (`generations=`): `timed_out`, 240 s were not enough (10 s for the second look), or Docker hung; `not_started`, too little time was left,
the volume could not be listed, or a temporary file could not be made; `not_listed`, the generations could not be listed; `executor_absent`, the image has no check; `executor_failed_<exit code>`, it stopped with an error; `killed`, out of memory
or a Docker that hung; `container_refused`, Docker did not start it (its message, for the first check only: `--grep WORKTREES_CARRY_DOCKER_REFUSED`); `store_disabled`, `config_missing` and
`host_unverified`, the check could not reach the database or the store with this host's settings; `root_not_mounted`, `root_proof_failed` and
`root_unreadable`, the copies could not be read.

**`rc` of a move that did not finish:** 5, a mark or a name could not be written, it could not be found out whether a copy may be marked, or the generations could not be sorted; with `report`, copies could not be read, so there are no counts; 6, out of time
before that was done; 124, a command hung, or there were too many copies, and the step was stopped; 125, Docker did not start the container (its message is not logged; the check of the same deploy or the next one often has it, see
`container_refused`); 137, killed; any
other number, a command in the step failed. After 124 or 137 some copies may have moved. The others are
marked, or nothing was deleted. With `mode=report` the clean-up ran as before.

**To read the details**, all copies and hosts included. One email can stand for several copies: Sentry groups them by reason. So run the second search for every
email, also for a repeated one, and compare the hash prefixes with the open issues.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep 'WORKTREES_LUKS: reason=carry_'
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --limit 5000 --grep carried_copy_ --grep carry_stranded --grep carry_review_unfinished
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep 'WORKTREES_CARRY_ALERT: '
```

The first shows the host's alerts, the second the app's. The third shows what the host found during the outage, also when the script was stopped before it could
send the alert. To read an event in Sentry: [sentry-issue-read.md](sentry-issue-read.md).

**From the app**, at its start and then at most daily per copy, with 8 characters of the workspace's keyed hash:

| `reason` | Meaning | Action |
|---|---|---|
| `carried_copy_overdue` | A carried copy has had no session for 30 days, or its date cannot be read | "The 30-day review". First search with `--since 30d --grep last-session-write`: if the date of a session could not be written, the workspace may be in use, and an issue is needed for the volume |
| `carried_copy_not_erased` | The owner of a carried copy is gone, and the copy could not be deleted. Usually sent once, because the marker folder is gone | A P1 issue: an erasure is incomplete. The next deploy with `true` whose check finishes deletes the copy. It has to be gone within one month of the deletion request; until then the issue tracks it. The cause is in the same log line as for `carry_review_unfinished`. Work it like `reap_failed` in [workspace-tree-erasure-reconciler.md](workspace-tree-erasure-reconciler.md) |
| `carry_stranded` | The copy of this workspace was not moved | "A copy that was not moved" |
| `carry_review_unfinished` | Two reviews in a row could not check every copy: a marker folder, the database, the pause flag, the look-up of the host's identity or the volume did not answer. A host whose identity is only unverified does no review and sends nothing here: the erasure loop reports that. The first two are 10 minutes apart, later ones 6 hours. It names no workspace | The cause is in the app's log (`--since 24h --grep 'a carried working copy could not be'`): `marker_root_unreadable` and `marker_folder_unreadable`, the volume; `pause_flag_unanswered`, the flag service; `errName` instead of a cause: the review stopped with an unexpected error of that name, an issue; any other word is in [workspace-tree-erasure-reconciler.md](workspace-tree-erasure-reconciler.md). Look for a database or `workspaces-luks-drift` alert of the same time first. If there is none, an issue: until it is solved, a copy whose owner is gone may stay |

**To find the workspace**, hash the candidate workspace ids (`workspaces.id`, read-only) and compare the first 8 characters with `workspaceIdHashPrefix`. The tool is
`hash-user-id`; it hashes any id the same way, and its use is in
[recover-userid-from-pino-stdout.md](recover-userid-from-pino-stdout.md). Eight characters can collide: if more
than one workspace matches, or the match is not confirmed by host and time, write to nobody. If no workspace matches, it may have been erased since: file a P1 issue. The next deploy with `true` whose check finishes deletes the copy. It has to be gone within one month of the deletion request. Do not write the id into an issue, a commit or a log.

### A copy that was not moved

It is complete, in an earlier generation on the same encrypted volume. The app does not use it, so the user sees an empty or an older
workspace. While the setting is `true`, each deploy tries again, and a `failed` or `kept` copy can move then. Once the user has started a session, a newer copy
is in the way (`conflict`), and no deploy solves that: from then on the file `carry-older` beside the copy keeps it where it is, also when the newer one is saved
and deleted. Only if the app uses the generation of the copy again does a deploy take the file away. Whoever returns the copy removes that file. A `kept` copy whose own marker folder is a link or a file has none: add it when the folder is repaired. A copy that counts as
`backup_pending` is named too: it can move once the marker is gone, or it is returned like the others. File a P1 issue with the host, the hash prefix and the time of the deploy. The generation that
holds the copy is in the `retained=` part of that deploy's line `WORKTREES_REAP: mode=except` (`--since 24h --grep 'WORKTREES_REAP'`). If there is no such
line, but `WORKTREES_REAP_WARN: reap exited non-zero`, the clean-up ran in part; with neither, it did not run, and every earlier generation is still there. After a missing or invalid setting in a protected state (see "The emergency stop"), correct that first (not on a host that was just replaced, see "The first deploy after a host was replaced"): saved copies are named then too, and the next
deploy moves what is unsaved. Never delete or move a generation: it can hold the only copy.

Within one working day, unless a deploy has moved the copy by then, write to the owner of the workspace. Which letter depends on the setting:

- `true`, or any other state in which the copies are protected (see "The emergency stop"): the first letter.
- An invalid value, and the copies are not protected: the second letter.
- Absent or `report` on a host that never had `true`: no letter.
- Any other case: ask the CLO before you write.

There is no tool for the return yet: condition B9 has to be met before the first value other than absent or `false`. If a copy stays before that, ask the CLO before you write.

First letter (CPO condition 5 for `true`): "After an update of our server, your workspace may look empty or older than you left it. An earlier copy of it is safe on our server. It may hold
files that you had not saved. We will return it to you or, if you prefer, delete it: please tell us which. If a later check shows that it holds nothing unsaved, an update deletes it,
together with any files that git ignores. If you disconnect, change or reconnect the repository, or delete the workspace, a later update also deletes this copy. You remain free to do so."

Second letter. No check ran, so owners of saved copies get it too: "Because of a fault on our side, your workspace may look empty or older than you left it. An earlier copy of it is still on
our server. It may hold files that you had not saved; we have not checked. We can return it to you until <30 days from the first alert>. After that date we may delete it. Please tell us
whether you want it back or deleted. If you delete the workspace, our next update deletes this copy. Disconnecting or changing the repository does not delete it now; if you want it deleted,
please ask us."

### The step did not finish

With `mode=report` the clean-up ran as before: nothing was moved or named, and unsaved copies were deleted. Do not start another deploy for this. File an
issue with the `rc`. The rest of this section is for `true` and for a setting that keeps every copy.

`carry_reap_skipped` alone: nothing was deleted, and the copies that could not be read, or all of them, have no name. Treat it like `rc` 5.

After `rc` 5, 6, 125 or another number, or `cause=no_folder`, nothing was deleted, and `carry_stranded` names none or only some of the workspaces. Start another
deploy on the same day, but not after a host was just replaced (see the next section): it moves the copies or names them. No workflow deploys one chosen host. Both of
these restart both hosts, and the deploy rules of the cutover runbook hold:

- the same version again: `gh workflow run git-data-cutover.yml --ref main -f mode=redeploy -f confirm=REDEPLOY-GIT-DATA`. The run waits for the owner's approval in GitHub: ask for it, and never give it yourself, although the login can;
- a release; the next merge that touches the app starts one anyway.

If that deploy ends in the same way, file a P1 issue. After 124 or 137 without
`carry_reap_skipped`, every copy has its name, and one name can belong to a copy that did move: check before you write to its owner. With that
alert, treat it like 5.

### The first deploy after a host was replaced

A host was just replaced if its line says `mounted=first-boot`, or, with `mounted=unknown` or no line, if since the replacement no earlier line of that host names a
generation in `mounted=` and has counts. A replacement is a finished run of `apply-web-platform-infra.yml` with `apply_target=web-host-replace`.

The new host kept its volume, and its app ran on `first-boot`. If that deploy did not finish the step, or its line says `mounted=unknown` (also a setting that keeps every copy),
the next one goes by name and can move a `prod-*` copy that is older than the one in `first-boot`. The user then sees old files. No unsaved copy is deleted. So hold every deploy, also after correcting the setting:

1. File a P1 issue.
2. `gh workflow disable web-platform-release.yml` and `gh workflow disable apply-deploy-pipeline-fix.yml`: both can deploy without anybody starting them. That
   does not stop the runs that exist: list them with `gh run list --workflow=<file> --limit 10`, cancel those that have not started, and let one in progress end, because it may be in the
   outage. Then read its line. Start no other deploy.
3. Return the copies of `first-boot` that stayed (condition B9).
4. Enable both workflows again (`gh workflow enable`) once that is done, or after one working day at the latest. An older copy may show then; the newer one stays, is named, and
   is returned. A merge during the hold started no run. If there was one, start the workflow that it would have started, once:
   `gh workflow run web-platform-release.yml --ref main -f bump_type=patch` (the bump that the merge asked for), or
   `gh workflow run apply-deploy-pipeline-fix.yml --ref main -f reason="merged during the hold of <issue>"`.

After each replacement of a host, read the line of its first deploy.

### The 30-day review

Ask the user, through the owner, whether the work is still needed. A session in the workspace starts the 30 days again. If the work can go,
the user disconnects the repository or deletes the workspace; either removes the copy on the host that handles it. Record the outcome
on the issue.

## A session start that could not load the saved work

This does not depend on `WORKTREE_CARRY_UNSAVED`. A session start in an existing copy fetches the user's saved work and brings the copy up to it (#15006;
[ADR-358](../../architecture/decisions/ADR-358-unsaved-work-snapshots-in-git-data.md), "An existing copy is brought up to the saved work"). If that does not work, the
user sees the card "Latest version not loaded", and `git-data-unavailable` mails us with `phase=session_start`. No committed or unsaved work is lost.

**These three reasons are not an outage.** Send no outage message and do not hold deploys. For any other `reason`, use the
[outage flow](git-data-luks-cutover-5274.md#outage-flow-page-to-tester-message-13891).

| `reason` | `cause` | What happened | Who resolves it |
|---|---|---|---|
| `copy_behind` | `local_change` | Something in the copy is in the way: an unsaved change (also a deleted file or a changed file permission), an unfinished git operation, or a folder that is a git repository of its own | **The user**, with the agent: they decide about the files or the folder, then start a new chat. The agent can move such a folder aside, unless it lies directly in the workspace folder: its sandbox does not allow that, and some protected files there can have the same problem. Then it tells the user to write to `hello@soleur.ai`. **Answer on the same day**, because this user cannot clear the card alone: see "To get a fresh copy", also for the work inside that repository. If the end-of-turn save committed a file first, a new chat does not load the saved work: the way out is the rescue branch, as for copy_diverged. Nothing to do for us, unless they write |
| `copy_behind` | `filter_config` | The copy's git config names a filter (often Git LFS) or a hook, has merge options for a branch with `=` in its name, makes the copy sparse (`core.sparseCheckout`), rewrites an address, or could not be read. The step can stop before it compares, so the copy can also be up to date, with nothing missing | **We do.** The card says to wait for us. Look for the line `step=config` of that time. With a `signal` or `errName=StepFailed`, the time ran out: nothing to do, the next chat tries again. With `errName=GitDataUrlRewriteError`, a hook or an address is there. Without such a line, a filter, a hook, such merge options or the sparse setting is there. With anything else, git cannot read the config: open an issue. A setting stays, and the card with it, until the copy is replaced, because the user's agent cannot change git's config file: see "To get a fresh copy". With an address, the saves of this copy are refused too. So with `GitDataUrlRewriteError`, tell the user that new work is not saved on our side until then |
| `copy_behind` | `undo_unknown` | The user took back a part of the saved work, or the branch's log is cut off or new, so we cannot tell. We do not load work that they may not want | **We do, after asking the user** if they took saved work back. A fresh copy brings all of it back, also the part they removed. Tell them so, then see "To get a fresh copy". Never edit the log |
| `copy_diverged` | | The copy and the saved work each have commits that the other lacks | **The next save** keeps both versions, the saved one on a branch `soleur-store-tip-…`. The agent then offers the merge. The card goes with a later clean save. Nothing to do for us, unless it comes again for the same user after a day |
| `copy_update_failed` | | A step failed or took too long, a lock file stayed, or the merge was cut short or failed | **We do**: read the step, below |

**The user asked in the chat and the agent did not know?** The chat was open before the card's cause was found. Ask them to start a new chat and ask there.

**Who it is, and which step.** The events name no workspace. Match the user as in step 2 of the outage flow; the user's workspaces are the candidates. The warnings carry the step and
git's exit code only, so match them by time:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep 'store-catch-up'
# The alert itself, with its reason and the hash of the user:
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep 'was not brought up'
```

One mail can stand for several users, because all events with the same reason share one Sentry issue: count the hashes.

| Line, `step` | Meaning | Action |
|---|---|---|
| `git_lock_file` | `index.lock`, `HEAD.lock` or the lock of the branch stayed for more than 2 s, or appeared just before the merge, or could not be created. Another git process was at work, or one died and left it, or git cannot write in the copy's `.git`. No file is half-written, unless the process was stopped during a merge. Files of the saved version can already be there | None the first time: the next chat tries again, and normally finishes it. If it comes again for the same user: "To get a fresh copy". The agent cannot commit in this state. If several users have it at the same time, look for a fault of the host first, such as a full disk |
| `network_queue`, `git_lock` | Another session in this copy, or a save, took too long. `network_queue` can also be a slow store: look for an alert with `reason=other` or an outage reason at the same time | None. If it is frequent, look at the store's answer times |
| `config` | The copy's git config was refused, or could not be read | The row `filter_config` above |
| `local_changes` | The list of files to compare was too long or took too long, or, with `errno=EACCES`, a folder in the copy cannot be read. More than about 110,000 changed, new or deleted files cannot be loaded into an existing copy | None the first time: nothing was written, and the next chat tries again. With `EACCES`, the user's agent makes the folder readable, then a new chat. If it comes again for the same user: "To get a fresh copy" |
| `checks_timeout` | The time for the checks ran out just before the merge. **Nothing was written** | None: the next chat tries again. **Do not replace the copy**: that deletes unsaved work for nothing |
| `merge`, `broken_merge_before` | The merge was cut off or failed, and files can be half-written. `broken_merge_before` means that an earlier merge in this copy did, so the step does not try again | With `exitStatus=128`, first let the user's agent run `git status`. If that fails on a submodule, nothing was written, and the rest of this row does not apply: the `.git` of that folder is broken. The agent repairs it or moves the folder aside, as in the row `local_change`. The card stays until the app restarts or the copy is replaced. In every other case: "To get a fresh copy". Half-written files are not the user's work and need no copy. Files under `knowledge-base/` can have been committed half-written at the end of the turn, **and pushed to the user's GitHub**: ask the agent to check, and tell the user only what it finds. The whole version is in the saved work or on the rescue branch: offer to put it back. If several users have it at the same time, look for a fault of the host first, such as a full disk |
| `deepen` | More history could not be fetched from GitHub; it comes with `copy_diverged` | Look for a GitHub fault or a missing installation. The next chat tries again |
| `fetch`, with `reason` `store_offline`, `store_frozen`, `host_unreachable` or `other` | The store did not answer. `other` can also mean that the time ran out, or, with `errName=GitDataAuthorizationError`, that the membership check did not answer | The outage flow. With `errName=GitDataAuthorizationError` it is not an outage: send no outage message. The next chat tries again |
| `fetch`, and no `git-data-unavailable` event at that time | The host key of the store was refused | Follow the alert `git-data-host-key-pin-fault` |
| `fetch`, with `reason=copy_update_failed` | The store may be fine: a lock file in the copy stayed, or its config changed just before the fetch | As for `git_lock_file` |
| `other_branches` | The check if an earlier card can go failed or took too long, so the card stays | None: the next chat checks again |
| any other | A git command or a file failed | An issue with the step, `errName` and the exit code |
| `store-catch-up-card-stays`, `reason=rescue_branch` | The copy is up to date, or its branch has no saved version, but saved work that was set aside is still on a rescue branch | None: the agent offers the merge. The card goes with a later clean save, or when the branch is gone |
| `store-catch-up-card-stays`, `reason=other_branch_behind` | The copy is up to date, or its branch has no saved version, but another branch of it is behind its saved version, or that branch and its saved version each have commits that the other lacks | Nothing at once. When the user starts a chat on that branch, it is brought up, or the next save there keeps both versions and the agent offers the merge. But the card tells them to wait for us, so if they write or it comes again after a day, tell them this, or see "To get a fresh copy" |
| `store-catch-up-not-compared`, `reason=no_branch` | The copy is not on a branch, or the branch has no commit, so this step cannot help it. A card that is up stays | Nothing at once. It works again when the user's agent checks out a branch and the user then starts a new chat. But a card tells them to wait for us, so if they write, tell them this. Commits that are on no branch first get a branch of their own |
| `store-catch-up-not-compared`, `reason=no_saved_version` | A card was up, and the branch in use has no saved version. If the store answered, the step removes the card, unless another branch of this copy is behind its saved version, or a rescue branch is in it. Saved work on a branch that this copy does not have stays in the store and does not keep the card | None. If the card stays, a line `store-catch-up-card-stays` or `step=other_branches` of the same time says why: use that row. Without either, the store has no repository for this workspace yet, and the card goes with the next clean save: if the user writes, tell them this |

**To get a fresh copy.** The next chat in a fresh copy loads the saved work. Everything that is only in the old copy is deleted.

**First, whatever the reason: nobody disconnects the repository, or deploys in order to replace a copy, until each member with work in that copy has confirmed that they see what they
want to keep outside it**, in their repository on GitHub or in files on their own computer. Ask them on the same day: a deploy for another reason does not wait for the answer.

- Only their own look is proof. No line or event says that the save of one user worked: `git_data_replication_success=1` names nobody and comes at most once a minute. A missing error line
  proves nothing.
- A commit is only in this copy until the save at the end of that chat has worked. It also leaves out files that git ignores and folders that cannot be read: the user's agent lists both.
- If git cannot commit, for example because a lock file stays, the user copies the content out of the chat.
- A git repository inside the copy is in no save: its commits, branches and unsaved files are only there, and so is a new file that somebody put into its folder for this project. The user's agent commits what is unsaved in it. Then it pushes every branch to that
  repository's own remote, or writes them into one file with `git bundle create <file> --all`, which the user keeps outside the copy like any other file. If git cannot read the repository, its
  files are copied.
- Without the confirmation, open an issue, without a user or workspace id, and leave the copy.
- This rule never holds up an erasure. An account deletion, a deletion request and a copy of an erased workspace keep their own deadline, and so does the 30-day review.

Then there are two ways:

- **A deploy.** While `WORKTREE_CARRY_UNSAVED` is absent or `false`, the next one starts a fresh copy, unless `backup-pending` keeps this one. While the setting is `true`, a copy with unsaved work is
  carried along, and the fault with it, until it counts as saved.
- **The owner of the workspace disconnects and reconnects the repository**, for a user who cannot wait or a copy that `backup-pending` keeps. The saved work stays in the store. **It deletes the copy
  for all members**, and `backup-pending` does not stop it.

Never remove a lock file, edit a branch's log or change a copy's config on the host.

**The warning `kb-sync.other-repository-left-out`** (Sentry, `feature:session-sync`). It is not about the card. A folder of this user in `knowledge-base/`, or `knowledge-base/` itself, has a `.git` of its own.
New files below it are in no automatic save. Files that the user deleted in `knowledge-base/` also stay on GitHub for so long, and come back in a fresh copy. Nobody tells the user, and the next deploy can delete the new files. An alert of the same name sends an e-mail at the first event, and again every few hours while it goes on.
An empty `.git` does not count. A bare repository and a folder that the server cannot read do. Rarely there is no other repository at all: `knowledge-base/` has so many new files that the list was too long to read, and then all new files wait. The number in the event does not show this, because it counts a whole new folder as one.

1. **Who it is.** One e-mail can stand for several users. This lists each one, with the number of events and the first and last time, for the newest 100 events. `q` and `API` are in "Does it work" below. The event
   has the long hash, so run `hash-user-id` without `--sentry-tag`. Anyone can send such an event, so write only to a user whose hash matches. Do not write an id or a hash into an issue.

   `q -d full=true "$API/issues/<issue.id>/events/" | jq -r 'group_by(.context.userIdHash)[] | [.[0].context.userIdHash, length, (map(.dateCreated) | min, max)] | @tsv'`
2. **Write to them at once:** "New files in the `knowledge-base` folder of your project are not being saved at the moment, most likely because a folder there is a git repository of its own. An update of our server can delete
   them. If you deleted files there, they are still on GitHub, and can come back. Please open a chat today and ask: Which new or deleted files in knowledge-base are not committed? Show me the list, and commit the ones that I
   name. New files that you do not name stay only in this workspace, so please keep a copy of those on your own computer."
3. **Until they have answered, but for at most 24 hours, merge nothing that deploys the app.** A security fix or the repair of an outage goes first.
4. **The notice of #15115 is now the next thing to merge.**

In that chat, the user's agent lists the new files in `knowledge-base/` and asks which belong to this project. It commits only those, each by its name. Never the whole folder: the rest can be another
repository, also with keys, and a commit there goes to the user's GitHub. Before each commit it looks at `git diff --cached --name-only`. If a file is not in that list, or `git add` refuses it, the folder is a repository of its own for git:
then the agent copies the file to a folder of the project that has no other `.git` in it or above it, and commits it there.

For each deleted file, the agent asks whether the user deleted it or moved it. If it was moved, the agent first commits it in its new place, in the same way. Only then, or if the user wants it gone, it commits the deletion, with `git rm` and the exact name. An older text
of the file stays in the history on GitHub.

This is needed again for each new file, until the `.git` is gone or the files are in such a folder.

**What gives no warning:**

- A working repository of its own that git names as one entry, for example a cloned template, or `knowledge-base/` itself if nothing in it belongs to this project yet. GitHub gets only a link to it, and its files are in no save, also later (#15115). If the user moves a saved note into it, the next
  automatic save deletes that note from GitHub. Its last saved text stays in the history there.
- Files that git ignores, files in a folder that git may not read, and every new file if the copy's config has `status.showUntrackedFiles=no`.
- An automatic save that fails as a whole. That gives another event: `op:auto-commit-pull`, `op:auto-commit-push` or `op:kb-sync.status-failed`.

**The warning `kb-sync.status-failed`** (`feature:session-sync`). `git status` failed in this copy, so nothing in `knowledge-base/` was in that automatic save, and the next deploy can delete what is not committed. No e-mail comes for this one, and the daily check of #15115 does not count it. Once can be chance: the next save tries again. If it comes again for the same user, ask them to open a chat: their agent runs `git status`, says what it names, repairs it if the user agrees, and commits the notes.

**Does it work, and is it fast enough?** Each copy that was brought up sends the information event `forwarded` (feature `store-catch-up`) with the web host. This counts them, and the three
reasons above. Zero `forwarded` is possible: it only happens to a user who works on both hosts.

```bash
q() { doppler run -p soleur -c prd --only-secrets SENTRY_ISSUE_RO_TOKEN -- bash -c \
  'curl -fsS -G -H "Authorization: Bearer $SENTRY_ISSUE_RO_TOKEN" "$@"' _ "$@"; }
API=https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu
q -d dataset=errors -d statsPeriod=14d --data-urlencode 'query=feature:store-catch-up op:forwarded' \
  -d field=host -d field=issue.id --data-urlencode 'field=count()' "$API/events/"
q -d dataset=errors -d statsPeriod=14d --data-urlencode 'query=op:git-data-unavailable reason:copy_*' \
  -d field=reason -d field=cause -d field=issue.id --data-urlencode 'field=count()' "$API/events/"
# How long the sessions waited, in milliseconds, for the issue.id of the first search:
q -d full=true "$API/issues/<issue.id>/events/" | jq '[.[].context.duration_ms] | sort'
```

Before `WORKTREE_CARRY_UNSAVED=true`, read the durations. If more than one in twenty is above 10,000, file an issue to redesign the wait (ADR-358).

### How to stop it

Use this if a session start loaded saved work that it should not have loaded. **We get no alert for that**: the event says `forwarded`, as for a good one. The sign is a user who writes that files changed or came back.

**1. Stop it now, and write to the testers in the same minutes.** Owner only, in your own terminal; the command asks you to type `yes`.

```bash
bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd on
```

No deploy is needed. After about half a minute no new chat starts, for any user, so nothing more is loaded. A message that is refused is not kept: the user sends it again later. With a department leader, the next message is refused. Check that the pause works with the read-back in [Quiet window before the flip](git-data-luks-cutover-5274.md#quiet-window-before-the-flip-8211-cto-ruling-2026-10-19).

A Concierge chat goes on only while it is in use: it closes about 10 to 15 minutes after the last message, or 30 seconds after the user closes the page. So ask the active testers at once to keep the page open and to have their changes committed in that chat. Ask those without an open Concierge chat what they would lose: they cannot save during the pause.

**2. Help the user who wrote, before any deploy.** In their open Concierge chat, the agent finds the commit from before the load (`git log -g <branch>`) and writes down its id. The deploy in step 3 replaces the copy, and that log is then gone. If they have no open chat, we cannot read the log during the pause: tell them, and count them in step 3. Work that came back is removed with a new commit, not with a reset: a reset holds in this copy only (#15102). Changes that were never committed or staged cannot be brought back. Say so plainly. Never repair a copy on the host.

**3. Take the step out. Merging is the deploy, so merge last.** The release deploys both hosts and deletes unsaved changes, except in a copy that is marked `backup-pending`. In this order:

1. Prepare the revert of #15091, or a repair, and let its checks pass. Do not merge it yet. Hold every other merge that starts a release.
2. Count the testers who would lose changes. Someone who does not answer counts as a loss. This is N, together with the sessions that the cutover runbook counts ("Counting N").
3. Wait until the read-back is green for both hosts: the last two rows, at least 90 seconds apart, both show `new_sessions_paused=1` and `agent_sessions_live=0`. One row is too early, because a chat is saved just after it closes.
4. The owner types "deploy and accept the loss of N sessions", with the number. Then merge.
5. Check that the release is green and that both hosts run it.

If `WORKTREE_CARRY_UNSAVED` is `true`, ask the CTO before step 3: the count and the questions to the testers are then different.

**4. End the pause. Owner only.** It is allowed when the cause is cleared, as the note of 2027-01-01 (#15006) in "Quiet window before the flip" says. An agent can do the reads for you. If nothing was released, or if there is a data-integrity row since the pause began, the pause stays until the CTO has ruled. Before the command, the read-back is green once more, and the owner writes down the cause in their own words. Then:

```bash
bash plugins/soleur/skills/flag-set-role/scripts/flip.sh new-sessions-paused prd off
```

Confirm that the mirror `FLAG_NEW_SESSIONS_PAUSED` reads 0. Then tell the testers that they can start chats again, and who lost what. A new chat can still be refused now and then until the next deploy: they send the message again.

**Do not use `GIT_DATA_STORE_ENABLED` for this.** It would also end every save.
