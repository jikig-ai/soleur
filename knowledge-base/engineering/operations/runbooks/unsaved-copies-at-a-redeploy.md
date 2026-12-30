# Runbook: unsaved working copies at a redeploy (#14806)

A redeploy of a web host gives the app a new, empty storage generation and deletes the older ones. With the setting
`WORKTREE_CARRY_UNSAVED=true`, it first moves every working copy that is not proven saved into the new generation. Design:
[ADR-358](../../architecture/decisions/ADR-358-unsaved-work-snapshots-in-git-data.md), section "Unsaved copies are carried over a
redeploy". Code: `carry_*` in `apps/web-platform/infra/ci-deploy.sh`, and `server/worktree-carry.ts`,
`server/carried-copy-review.ts` and `server/store-catch-up.ts` in `apps/web-platform`. Legal record: Art. 30 register, PA-2.

**The setting is absent (2026-12-30).** Until it is `true`, a redeploy deletes unsaved copies as before. The rules for a deploy in
[git-data-luks-cutover-5274.md](git-data-luks-cutover-5274.md) ("After RF6, before a rollback or any deploy while the flag is true")
hold in every state of the setting.

None of these steps needs SSH.

## The setting

Each web host reads it from Doppler `prd` at each of its deploys.

| Value | What a redeploy does |
|---|---|
| absent, `false` | Checks and moves nothing. Deletes copies as before; those with a `backup-pending` marker stay |
| `report` | Checks, and counts what would move. Writes nothing, and deletes as before |
| `true` | Moves what is not proven saved. Deletes what is saved, what belongs to an erased workspace, and what is left over from a repository disconnect |
| anything else, also `True` or an added space | Checks and moves nothing. Every copy that is not of an erased workspace stays in its generation, with an alert |

Once a host has run with `true`, only an exact `false` lets it delete copies as before. Absent and `report` are then handled like the last
row.

**Each change needs the owner's typed go, which names the value:**

- `report`;
- `true`, after one observed `report` deploy on each serving host with `outage_s` of 15 or less, and after #14949 and #14950 are closed;
- `false` after `true`. A return to a `ci-deploy.sh` without the carry step has the same effect and needs the same go.

The emergency stop is to remove the setting: nothing moves and nothing unsaved is deleted. Every deploy in that state leaves another set of
copies on the disk, so watch its free space.

## What a deploy logs

One line per deploy and host, unless the setting is off:

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep 'WORKTREES_CARRY: '
```

`check` is `finished`, `unfinished` or `none` (no check ran). `precheck_s` passed while the old app still served, `outage_s` while no app did.
The counts:

| Count | Copies |
|---|---|
| `saved`, `gone`, `disconnected` | Deleted by the clean-up that follows |
| `moved` | Now in the new generation; in `report`, would be |
| `failed`, `conflict` | Not moved: the move failed, or a newer copy of the same workspace is already there. They stay in their generation |
| `kept` | Left in their generation, because the setting is invalid or a marker cannot be read |
| `backup_pending` | Left in their generation, as before |
| `unproven`, `edits`, `no_entry`, `unread` | Why a copy is not proven saved: no result; unsaved work; the store has nothing of it; not readable, or changed during the check |

## Alerts

All come through the Sentry alert `workspaces-luks-drift`; `reason` tells them apart. None of these is a fault of the encryption.

**From the host**, with its key, generations and counts only:

| `reason` | Meaning | Action |
|---|---|---|
| `carry_setting_invalid` | `cause=value`: the setting has none of the four values. `cause=record`: the note that this host runs with `true` could not be written. Copies were kept | Correct the value. For `record`, the volume is full or read-only: repair that. The next deploy goes on |
| `carry_setting_dropped` | The host has run with `true`, and the setting is now absent, `report` or `false`. `copies=kept`: nothing unsaved was deleted. `copies=deleted_as_before`: it was an exact `false` | `kept`: set `true` again, or `false` on the owner's go, within 30 days of the first alert; otherwise ask the CLO. `deleted_as_before`: none right after an approved `false`, otherwise a P1 issue |
| `carry_check_unfinished` | Copies of the named generations have no result and were treated as unsaved. `cause=no_folder`: the step could not start, so nothing moved and the clean-up did not run | None the first time: the next deploy checks again. Twice in a row: an issue with the words in `generations=`. `look=second`: the check after the old app had stopped did not finish, so the saved copies of that generation moved too. `timed_out`: 240 s were not enough (10 s for the second look). `executor_absent`: the image has no check. `container_refused`: Docker's message is in the line `WORKTREES_CARRY_DOCKER_REFUSED` |
| `carry_move_failed` | `failed` or `conflict` copies did not move, or the step did not finish (`cause=unfinished`) | "A copy that was not moved" |
| `carry_reap_skipped` | Not every copy could be marked, so this deploy deleted nothing | None the first time. Twice in a row: a P1 issue, because the volume is full, read-only or damaged |
| `carry_generation_kept` | The new app did not start after the move had begun, so the new generation was kept | Repair the deploy. The next one carries the copies on |
| `carry_folder_left` | The folder with the results, which names workspaces, could not be deleted | None the first time: the next deploy tries again. Twice in a row: an issue |

**From the app**, at its start and then at most daily per copy, with 8 characters of the workspace's keyed hash:

| `reason` | Meaning | Action |
|---|---|---|
| `carried_copy_overdue` | A carried copy has had no session for 30 days, or its date cannot be read | "The 30-day review" |
| `carried_copy_not_erased` | The owner of a carried copy is gone, and the copy could not be deleted | A P1 issue: an erasure is incomplete. Work it like `reap_failed` in [workspace-tree-erasure-reconciler.md](workspace-tree-erasure-reconciler.md) |
| `carry_stranded` | The copy of this workspace was not moved | "A copy that was not moved" |
| `carry_review_unfinished` | Two reviews in a row, 6 hours apart, could not check every carried copy: the marker folder, the database, the pause flag or the volume did not answer. It names no workspace | Look for a database or `workspaces-luks-drift` alert of the same time first. If there is none, an issue: until it is solved, a copy whose owner is gone may stay |

**To find the workspace**, hash the candidate workspace ids and compare the first 8 characters with `workspaceIdHashPrefix`. The tool is
`hash-user-id`; it hashes any id the same way, and its use is in
[recover-userid-from-pino-stdout.md](recover-userid-from-pino-stdout.md). Do not write the id into an issue, a commit or a log.

### A copy that was not moved

It is complete, in an earlier generation on the same encrypted volume. The app does not use it, so the user sees an empty or an older
workspace. While the setting is `true`, each deploy tries again, and a `failed` copy can move then. Once the user has started a session, a newer copy
is in the way (`conflict`), and no deploy solves that. File a P1 issue with the host, the generation and the hash prefix. Never delete
or move a generation: it can hold the only copy.

### The 30-day review

Ask the user, through the owner, whether the work is still needed. A session in the workspace starts the 30 days again. If the work can go,
the user disconnects the repository or deletes the workspace; either removes the copy on the host that handles it. Record the outcome
on the issue.

## A session start that could not load the saved work

This does not depend on the setting. A session start fast-forwards an existing copy to the user's saved work, and never changes an edited,
staged, untracked or git-ignored file. If it cannot, the user sees the stale-work card, and the alert `git-data-unavailable` comes with
`phase=session_start` and one of these reasons:

- `copy_behind`: a local file in the copy is in the way of the saved work. Once the user has committed, moved or removed it, a later session
  start can go on.
- `copy_diverged`: the copy and the saved work each have commits that the other lacks, or their histories could not be compared. Nothing was
  changed. The save at the end of the session keeps the store's version on a `soleur-store-tip-*` branch before it replaces it.
- Any other reason: the store did not answer. See "Outage flow" in [git-data-luks-cutover-5274.md](git-data-luks-cutover-5274.md).
