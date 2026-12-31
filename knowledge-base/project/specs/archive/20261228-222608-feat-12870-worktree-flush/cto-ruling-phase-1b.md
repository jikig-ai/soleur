Ruled by the CTO agent on 2026-12-29, read at `origin/main` 31f3b30460. Filed as returned.

# CTO ruling: #14806, Phase 1b (binding)

> **Amended 2026-12-30** by `cto-ruling-pr-1b-2-review.md`; its last table names the changed items.

**Build it, as two code PRs.**
- **PR 1:** a disconnect record, plus stale-copy handling at session start.
- **PR 2 (#14944):** the carry step.

The design is: check while the old app still serves, do a short recheck after it stops, then rename. The worst-case added outage is 40 s. I read the CLO ruling in full. No A condition is relaxed, and two points go back to the CLO (end of this document).

## Rulings

**Item 1: timing**
Decision: pre-check before the stop, short recheck after it. Drop the plan's single 60 s check. Exact order:
1. **Pre-check, after the cron drain and before the `prod_pre_stop` mount check.**
   - One read-only container per non-canary generation, newest first, from `$VERIFIED_REF`.
   - Total cap is `min(240, 4800 − SECONDS − 240)` s. Below 20 s, skip it and treat the check as unfinished.
   - Cap per copy is 60 s, through the existing `timeoutMs`.
   - Each verdict is written as soon as it is known, so a timeout keeps the finished ones.
2. **Stop and remove the old app, then the ADR-027 assertion.** The carry step must come after this assertion, because its failure path deletes the new generation.
3. **Recheck, cap 10 s.**
   - It covers only copies judged `saved`, in the generation the old app mounted.
   - It is a file-metadata walk compared with the pre-check's `mark`: no git, database or network.
   - Changed, new or not reached means move.
4. **Mark, then move, cap 20 s.** Then `docker rm -f` the helper.
5. **`prod_pre_run` mount check, start the app, reap.**

Worst case is about 40 s added (10 + 20 + kill grace and container starts). I expect a few seconds; that is not measured.

- The caps run inside the containers, because killing the `docker run` client does not reliably stop the container.
- No function in this step may call `final_write_state` or `verify_worktrees_luks_mount`. The latter fails the deploy (`ci-deploy.sh:4549`). Use the reap's own `findmnt` test instead.

Rationale: only the old app can change a copy, so the slow work can run while it serves. `mark` uses inode, change time and size, which a user cannot set.
Rejected alternatives: the check during the outage; a check after the start (A5 forbids late moves); moving everything (keeps saved copies for no reason).
Dissent: up to 240 s more deploy time under the deploy lock.

**Item 2: per-copy result**
Decision: the host shell never sees a name.
- The executor (uid 1001, `--log-driver none`) writes one file per generation in a 0700 folder under `/mnt/data/worktree-flush`.
- The line grammar is `<lowercase uuid> saved <64 hex> | move live | move unproven | gone | disconnected`.
- A root helper container (`--log-driver none`, no network) mounts that folder read-only and refuses links.
- The helper lists the copies itself and accepts only full-line matches. A missing, duplicate or malformed line means `move unproven`.
- The helper prints one line of counts, which the host validates and logs.

Rationale: the webhook runs as `deploy` and generations are 0700 for uid 1001, so the host cannot list copies anyway. A wrong line can only keep more.
Rejected alternatives: names on stdout, in environment variables or in arguments.
Dissent: none.

**Item 3: which classes move**
Decision:

| Finding | Action |
|---|---|
| `clean`, `flushed`, `settled`, still unchanged at the recheck | Leave to the reap |
| `not_in_store`, `expired`, `store_repo_absent`, any store failure, `read_failed`, `changed_while_read`, every unreadable reason including `timed_out` | Move |
| `owner_unreadable`, no verdict, or a whole-root failure (for example `store_disabled`, `config_missing`, executor missing), with no tombstone | Move |
| Tombstone in any generation, owner proven live | Move |
| Tombstone, owner not proven live; or `unowned` | Leave to the reap |
| Copy older than the last disconnect | Leave to the reap |
| `backup-pending` marker | Leave in place, kept as today |
| This generation's markers or tombstones unreadable | Nothing moves from it; kept |
| Another generation's tombstones unreadable, owner not proven live | Leave in place and keep |
| Links, `.orphaned-*`, `.dsar-export-*`, `.soleur-push`, `<gen>/claude`, any non-UUID name, all `canary-*` | Never move; as today |

Rationale: only a positive proof lets a copy be deleted.
Rejected alternatives: moving everything the count calls `unflushed`. That includes erased accounts and set-aside folders.
Dissent: a workspace that was only opened, never saved, also counts as unsaved. Expect more moves than real edits.

**Item 4: A3 without a database**
Decision: the helper collects tombstones from every generation after the old app has stopped, using the reap's own SHA-256 rule. A live owner counts only if this deploy's check wrote `move live`; otherwise a tombstone wins.
Rationale: strict, local, and works when the check times out.
Rejected alternatives: trusting the previous deploy's answer.
Dissent: a live user with a leftover tombstone (#14712) still loses the copy if the check does not finish. A3 requires this.

**Item 5: repository disconnect**
Decision: PR 1 adds `workspaces.repo_disconnected_at`.
- A database trigger sets it with `now()` whenever a non-null `repo_url` changes.
- A copy is a leftover if its folder's creation time is earlier than that value. This also covers reconnecting the same repository.
- At session start, a leftover on this host is deleted the way disconnect does it (abort, drain, `deleteWorkspace`) before cloning.
- This needs its own call in both dispatchers, because `agent-runner.ts:1329` skips the clone helper when `.git` exists.
- An unreadable creation time deletes nothing: the copy moves, and session start only reports it.

Rationale: one trigger covers both write sites (`repo/disconnect`, `repo/setup`). In the pinned image, a rename kept the inode and creation time.
Rejected alternatives: comparing origins (user-writable, blind to the same repository); `repo_status` (also the default).
Dissent: earlier disconnects are unrecorded. So every serving host must complete one deploy with the setting off, after this migration, before switch-on.

**Item 6: failed moves and failed start**
Decision:
- **Marks first.** Every eligible copy gets a `carry-pending` marker (`carry-pending-live` if the owner is proven live) before any move. The reap honours these like `backup-pending`, but only when the mode is `true` or invalid. If marking fails, the reap is skipped and an alert fires.
- **Tombstones.** `carry-pending-live` also overrides a tombstone in the reap. This is one added condition in `tomb()`.
- **Move.** Use one bind mount of the worktrees root, a device check, `mv -nT --no-copy`, then compare the inode.
- **Name already present.** The newest generation wins; the other copy stays, marked, with an alert.
- **Failed start.** Once the carry step has begun, never `single`-reap the new production generation. The next deploy treats it as a source.
- **Crash halfway.** Each copy is in exactly one place, and is marked if it has not moved.

Rationale: tested in the pinned image. A rename inside one mount is atomic, across two mounts it silently copies, and `mv -n` returns 0 when the target exists. The in-container path does not change, so linked worktrees stay valid.
Rejected alternatives: trusting the exit code of `mv`.
Dissent: none.

**Item 7: dates**
Decision: empty files in `.soleur-markers/<workspace>/`.
- `carried-<UTC time>`: the helper writes the earliest value found in any generation, before the move.
- `last-session`: the app touches it at session start.
- `overlay-pending-*` is copied too, or the user's stale-work card would disappear.
- A 6-hourly loop in the app alerts, at most daily per copy, when the later of the two dates is over 30 days old. An unreadable date alerts as well.
- The alert reuses `feature=workspaces-luks`, `op=workspaces-luks-drift`, with reason `carried_copy_overdue` and the 8-character prefix.

Rationale: this folder is outside the user's tree and is already erased with the workspace.
Rejected alternatives: lease rows, because release ages their heartbeat on purpose.
Dissent: use is measured per copy, so it can alert earlier than "workspace not used".

**Item 8: store freshness**
Decision: true, and fixed in PR 1.
- An existing valid copy returns before the store overlay (`ensure-workspace-repo.ts:315`).
- Newer committed work is not lost. Before pushing, a diverged store tip is kept on a rescue branch, and a local branch that is behind is not pushed (`git-data-replication.ts:1281-1290`).
- The user can still see old files and create a second line of work.
- For copies with a `carried-*` marker, session start fetches the store and runs `git merge --ff-only`. If that is refused or fails, it sets `overlay-pending`, which shows the existing card.

Rationale: a fast-forward never overwrites local changes.
Rejected alternatives: `reset --hard`.
Dissent: with web-2 at weight 0 this cannot arise from another host today. It is still required before switch-on.

**Item 9: multi-host**
Decision: each host handles its own disk, takes no lease and writes nothing to the store. Fan-out is unchanged. A live session on another host neither blocks nor changes a move. Counts and alerts carry the host key.
Rationale: a copy is local, and only this host's app can write to it.
Rejected alternatives: a cross-host lock.
Dissent: a user whose session lands on the other host does not see the kept copy. Phases 2 to 4 solve that.

**Item 10: the setting**
Decision: `WORKTREE_CARRY_UNSAVED` in Doppler `prd`, read from the deploy's env file.

| Value | Behaviour |
|---|---|
| Absent or `false` | As today |
| `true` | Carry |
| `report` | Pre-check, recheck and a dry-run move; counts only; deletes as today |
| Anything else, including empty or set twice | No check and no move; mark all copies without a tombstone, reap the rest, alert |

- `report` must be seen on at least one real deploy before `true`. It measures the real outage.
- It is independent of `WORKTREE_FLUSH_ENABLED`. In Phase 4 both run until a deploy moves nothing; then carry is switched off.

Rationale: `wg-dark-launch-deploy-gates`; the logic must run for real before it decides what is deleted.
Rejected alternatives: one shared setting.
Dissent: `report` adds some outage without protecting anything.

**Item 11: scope**
Decision:
- Build Phase 1b. Order: PR 1, PR 2, the CLO's text PR, `report`, `true`.
- Task 1b.5 (with the P3 correction) goes first in PR 2, because deletion now depends on `mark`.
- Task 1b.4 and the rest of the P3 list go in a separate housekeeping PR, at any time.

Rationale: Phases 2 to 4 need restore screens, wireframes and more legal text first. R5 already needs the marks, the reap change and the time budget built here.
Rejected alternatives:
- Going straight to Phase 4, which prolongs the loss.
- Parking copies, because the app cannot open them and the published text would change anyway.

Dissent: the size of the loss is unknown, because the count has never run. If `report` shows no unsaved copies over several deploys, switching on is not urgent.

## Tasks, in order (each failing test comes first)

**PR 1**

| # | Failing test, then change | Files | Covers |
|---|---|---|---|
| 1 | Changing or clearing `repo_url` stamps the time; the same URL does not | New migration and its down file. #14924 already uses a number from 214 to 219, so pick yours at merge | A4 |
| 2 | Reconnect (same and other repository): a session on the second host does not open the old copy; an unreadable time deletes nothing | `ensure-workspace-repo.ts`, `agent-runner.ts`, `cc-dispatcher.ts` | A4 |
| 3 | A carried copy behind the store is fast-forwarded; a diverged or dirty one is untouched and shows the card | Same files, `git-data-markers.ts` | Item 8 |

**PR 2**

| # | Failing test, then change | Files | Covers |
|---|---|---|---|
| 4 | A branch named `HEAD` beside `objects/x`, also inside a submodule, changes `mark` | `worktree-snapshot.ts` | A11 |
| 5 | 1b.1: a dirty tree, a deploy, the tree is gone (keep it as the "off" case); identical docker calls when absent or `false` | `ci-deploy-carry.test.sh` (new) | A1 |
| 6 | Parser table: absent, `false`, `true`, `report`, empty, `TRUE`, quoted, duplicate | `ci-deploy.sh` | A1 |
| 7 | One verdict per finding in item 3; partial file after a timeout; no per-copy log row; recheck finds a change | `worktree-flush.ts`, new `worktree-carry.ts`, `worktree-flush-count.ts` | A3, A4, A9, A11 |
| 8 | Real shell in the pinned image: links, odd names, tombstones, `backup-pending`, unreadable markers, existing target, a kill at each step | `ci-deploy.sh`, `docker-run-tuple.py` | A2, A3, A6, A8 |
| 9 | The reap keeps marked copies only in `true` or invalid mode; marking failure skips the reap | `ci-deploy.sh`, `ci-deploy-marker-literal-parity.test.ts` | A1, A6 |
| 10 | Order: moves end before the start; failed start keeps the generation and the next deploy moves its copies; no failure here fails the deploy | `ci-deploy.sh`, `worktrees-luks-deploy.test.sh` | A5, A7 |
| 11 | Move a copy, delete the account on another host, run one reconciler pass: gone | Reconciler test | A5 |
| 12 | First date survives two moves; 30-day alert; unreadable last use falls back to the first date | New `carried-copy-review.ts`, `git-data-markers.ts`, `index.ts` | A10 |
| 13 | A canary id and path appear in no log, state file or alert; unfinished check alerts; the next finished check deletes saved copies | `ci-deploy-carry.test.sh` | A9, A11 |
| 14 | ADR-358 and ADR-068 amendments, runbook, three old paths in the archived plan | Docs | none |

## Guard contract: carry before reap

**Property.** With the mode `true`, a deploy deletes an eligible older copy only if it was proven saved and unchanged since, erased, or left over from a disconnect. No such erased or leftover copy moves while the evidence is readable.

**Assembly.** The setting parser, the verdict file, the recheck, the helper (tombstones, marks, moves), the reap's keep rule, and the `production_start_failed` branch.

| # | Mutation | Expected |
|---|---|---|
| 1 | Reap before the move | RED |
| 2 | Move before marking, then kill the helper | RED |
| 3 | Marking fails and the reap still runs | RED |
| 4 | Missing or malformed verdict read as `saved` | RED |
| 5 | Skip the recheck; a file changes after the pre-check | RED |
| 6 | Only the first older generation is handled | RED |
| 7 | Trust the exit code of `mv -n` | RED |
| 8 | Mount source and target separately | RED |
| 9 | Drop the tombstone test when the check times out | RED |
| 10 | Move a leftover after the same repository is reconnected | RED |
| 11 | Restore the `single` reap after a failed start | RED |
| 12 | Set either container's log driver to `journald` | RED |
| 13 | An invalid setting treated as `false` | RED |
| 14 | First-carried date rewritten at the second move | RED |
| 15 | All copies proven saved and unchanged: all deleted | PASS |
| 16 | A dirty copy with a linked worktree: moved and usable | PASS |

## Observability (no SSH)

The host logs one line per deploy to Better Stack: `WORKTREES_CARRY: mode= host= check= saved= moved= failed= conflict= gone= disconnected= backup_pending= unproven= precheck_s= outage_s=`. Alerts go through `worktrees_luks_emit`, which already pages.

| Failure | Signal |
|---|---|
| Invalid setting | `carry_setting_invalid` |
| Check unfinished or executor missing | `carry_check_unfinished` |
| Move failed or name exists | `carry_move_failed` |
| Marking failed, reap skipped | `carry_reap_skipped` |
| Copy still in an old generation | Existing `generation_retained_backup_pending`, on every deploy |
| Failed start after moves | Existing `production_start_failed`, plus `carry_generation_kept` |
| Idle over 30 days | `carried_copy_overdue` |
| Leftover not deleted at session start | `reportSilentFallback`, op `stale-copy-after-disconnect` |

## Risks and evidence

**Open risks**
- One copy that is never saved moves at every deploy, and disk use grows with such copies.
- If a tombstone write fails and the check also does not finish, an erased copy can move. The next finished check removes it.
- Reverting `ci-deploy.sh` to an older version deletes carried copies.

**Verified in code or by test**
- Swap order and all five `single` reap calls on the production generation.
- Host user, wrapper limit (4800 s) and drain limit (4200 s).
- `repo_url` write sites, the session-start skip and the pre-push rescue.
- `mv` 9.7 and Node 24 behaviour in the pinned image, on tmpfs.

**Assumed**
- The production volume is ext4 and reports creation times. The image self-test and the `report` run must confirm it.
- Clocks of hosts and database agree to within seconds.
- web-2 is at weight 0, from committed config only.
- The store is enabled in production, and how many copies are unsaved.

**Back to the CLO (`soleur:legal:clo`)**
1. May `report` run before the amended text is live? Until the CLO confirms, it must not be set in production.
2. Do `repo_disconnected_at` and the two date markers need a line in the register?

## For the owner

Give a typed go to set `WORKTREE_CARRY_UNSAVED` to `report` for one production deploy once the CLO agrees, and later a separate typed go to set it to `true`.
