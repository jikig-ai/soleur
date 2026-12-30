# Runbook: workspace-tree erasure reconciler (#13364)

Account deletion erases the deleted user's workspace tree, its move-aside siblings and the agent
session transcripts on the host that handles the request. Every other web host learns of the
deletion from the ledger of migrations 195, 196 and 197, and its reconciler reaps the same artefacts
there. Design and rulings: ADR-338. Legal record: Art. 30 register PA-39.

None of these steps needs SSH. The reads (status probe, retained counts, Sentry) run from an agent
shell. Four kinds of write do not:

- creating and flipping the pause flag needs a person to type `yes` in their own terminal
  ([Emergency stop](#emergency-stop));
- a redeploy (the stop during a Flagsmith outage, and the D28 cure during a revert) runs only on the
  operator's go;
- a down migration, removing an abandoned deletion's request row, and deleting a retired host's
  heartbeat row are production database writes that run only on the operator's explicit go
  ([Rollback](#rollback), [Retiring a web host](#retiring-a-web-host)); the shared dev
  counterparts are dev writes on the same go;
- a host retirement's `SOLEUR_HOST_ROSTER` edit in Doppler `prd`, its last step, runs only on the
  operator's go ([Retiring a web host](#retiring-a-web-host)). The retirement itself waits for #13458.

## Quick reference

| Concern | Procedure |
|---|---|
| Is every host's reconciler ticking? | [Status probe](#status-probe) |
| Stop all reaping now | [Emergency stop](#emergency-stop) |
| An `art17-workspace-tree-erasure-incomplete` email | [Sentry kinds](#sentry-kinds) |
| How many deletions kept a shared workspace? | [Retained counts](#retained-counts) |
| Taking a web host out of service | [Retiring a web host](#retiring-a-web-host) |
| Rolling the code or the migrations back | [Rollback](#rollback) |
| Orphan sweep backfill & opt-in reap mode (#13388) | [Orphan sweep (#13388)](#orphan-sweep-13388) |

## Status probe

```bash
doppler run -p soleur -c prd_terraform -- bash apps/web-platform/scripts/workspace-tree-erasure-status.sh --since 15m
# Then prove both hosts run the merged build. --build takes the FULL 40-char sha: the match is exact, so a
# short sha matches no line and reads as RECONCILER_STALE.
doppler run -p soleur -c prd_terraform -- bash apps/web-platform/scripts/workspace-tree-erasure-status.sh --since 15m --build "$(git rev-parse <merge-commit>)"
```

The verdict comes from each expected host's latest tick line. By default the expected hosts are
`web-1 web-2`; `WORKSPACE_TREE_ERASURE_HOSTS` overrides that list.

The first output line is the top verdict and sets the exit code. When more than one problem is
present, each other one follows as an `also: <VERDICT> hosts=… reasons=…` line, so a paused host
never hides a degraded one. Precedence: `RECONCILER_STALE`, then `RECONCILER_ROOT_UNVERIFIED`, then
`RECONCILER_PAUSED`, then `RECONCILER_DEGRADED`. `RECONCILER_OK` prints only when none of them holds.

A verdict's `reasons=` is the union of the reason words on the latest line of each host it names.
One line can carry several kinds of word (a root-proof word next to `heartbeat_failed` or
`escalation_20d`, say), so look every word up: root-proof words in
[Root-proof reasons](#root-proof-reasons), every other word in
[Reasons and Sentry kinds](#reasons-and-sentry-kinds).

| Verdict | Exit | Meaning | Next action |
|---|---|---|---|
| `RECONCILER_OK open= failed= oldest_open_age_s=` | 0 | every host is `root=ok paused=0` with no `reasons=`. The escalation and stale-owner words stay on every tick while they hold, so OK also means no owner-gone request is past 20 days and no request is stale-owner | none |
| `RECONCILER_STALE missing=` | 1 | a host wrote no tick line in the window (or none on `--build`) | check that host's deploy in `web-platform-release.yml`. Other causes look the same: the stderr line `rows matched=N kept=0` with N above 0 means tick rows exist but none passed the web-container filter (CONTAINER_NAME `soleur-web-platform`, unit `docker.service`, stdout priority 6), so a journald field changed rather than a host died; the host cannot reach Better Stack; `--build` was given a short sha; the code was reverted (expected during a [rollback](#rollback)); or the host cannot prove its identity and claims no `web-N` key in `SOLEUR_HOST_KEY`, so its line says `host=unverified` (the `identity-unverified` Sentry event names it) |
| `RECONCILER_PAUSED hosts= [reasons=]` | 3 | the tick reaped nothing (`root=skipped`): the pause flag is on, or Flagsmith has not answered since boot (`reasons=flag_unavailable`). The read-only age read still runs, so `escalation_20d`, `escalation_28d` and `stale_owner` can ride this verdict | [Emergency stop](#emergency-stop). For `flag_unavailable`, check Flagsmith reachability; the host resumes on the first answer. Look up every other word in both reason tables. While paused, DPD 10.3(k) is not true, so record the time spent paused |
| `RECONCILER_ROOT_UNVERIFIED hosts= reasons=` | 4 | the host cannot prove its workspace root is the real volume | read the root-proof word against [Root-proof reasons](#root-proof-reasons) and any other word against [Reasons and Sentry kinds](#reasons-and-sentry-kinds). The host works on nothing and writes no done row, so nothing finalizes fleet-wide until it clears |
| `RECONCILER_DEGRADED hosts= reasons=` | 5 | a tick hit a failure, a roster fault, an unverified identity, or an open request past 20 days or stale-owner, or finalize marked a late-joiner request retained (`retained_late_member`, on that tick only) | look each reason word up in [Reasons and Sentry kinds](#reasons-and-sentry-kinds) |

Exit 2 is a usage error. Exit 6 means the query failed, which is not a verdict.

### Reasons and Sentry kinds

Each `reasons=` word on a tick line, and the Sentry `kind` that carries its detail:

| `reasons=` word | Sentry kind | Meaning |
|---|---|---|
| `rpc_error`, `service_unavailable`, `reap_failed`, `mark_done_failed`, `proof_error` | `tick-failed` (the `reason` tag repeats the word) | a whole-tick or per-row failure. `extra.cause` depends on the reason: see [`tick-failed` causes](#tick-failed-causes). `proof_error` is a failed `owner_gone` read for one request. `service_unavailable` means no database client: the tick sends no heartbeat, proves no root and prints `root=skipped` |
| `heartbeat_absent`, `heartbeat_failed` | `tick-failed` (hourly per reason; the `reason` tag repeats the word) | the heartbeat (`touch_workspace_tree_erasure_host`) failed; the tick goes on. `heartbeat_absent`: the function is missing, so migration 197 is not applied on this database. Apply it: until then the late-member protections of 197 are missing too, and every account deletion is refused at `phase=pre-reap` with `revoke_read_absent`. `heartbeat_failed`: any other error, `extra.cause` per [`tick-failed` causes](#tick-failed-causes). This host's `workspace_tree_erasure_hosts.last_seen_at` is not refreshed (it moves at most hourly anyway), so 24 h after the last success the finalize guard of a host whose roster lacks this one stops seeing it |
| `table_absent` | `table-absent` | a ledger function the tick calls is missing: migration 195 or 196 is not applied on this database. A database with 195 and 196 but not 197 reads `heartbeat_absent` instead |
| `roster_invalid` | `roster-empty` | `SOLEUR_HOST_ROSTER` is empty or holds a key that is not `web-N`; finalize is not called, so nothing is finalized (done rows are still written). A paused tick carries the word too, without the `roster-empty` event (a paused tick does not finalize) |
| `roster_mismatch` | `roster-mismatch` | a host outside the roster ran a tick (its heartbeat, refreshed at most hourly) in the last 24 h (`workspace_tree_erasure_hosts.last_seen_at`): finalize finalizes nothing until that host is back on the roster or 24 h pass after its last heartbeat. A done row of an outside host on a request that is not retained is reported too, but does not stop finalize; the word stays until each such request finalizes. After a host retirement, see [Retiring a web host](#retiring-a-web-host) |
| `retained_late_member` | `request-retained-late-member` (hourly; `extra.retained` is the count) | finalize marked at least one request retained (`workspace_has_members`): the owner's user rows are gone and a member joined after account-delete's last membership read. The workspace is kept for that member, like a deletion that found members at the start, and the request now counts in [Retained counts](#retained-counts). The word is on the tick that marked it only. Action: see [Late-member retain](#late-member-retain) |
| `identity_unverified` | `identity-unverified` | the host could not prove which roster key it is, or its verified key is not `web-N` (a key such as `hetzner-3`). It works on nothing. Its line carries the key it claims in `SOLEUR_HOST_KEY` when that is `web-N`, otherwise `host=unverified` (read as STALE). A production web run that claims a `web-N` key still sends the heartbeat under that key (a heartbeat can only make finalize refuse, never cause a reap), so its line can also carry `service_unavailable`, `heartbeat_absent` or `heartbeat_failed` |
| `escalation_20d`, `escalation_28d` | `escalation-20d`, `escalation-28d` | an owner-gone request is still open after 20 or 28 days (only the higher word is set). The word is on every tick while the condition holds, even when the Sentry event is throttled. The event's `missing_hosts` tag names the roster hosts with no done row |
| `stale_owner` | `request-stale-owner` | a request older than 24 h is not owner-gone; see `request-stale-owner` in [Sentry kinds](#sentry-kinds) for the causes. On every tick while it holds |
| `flag_unavailable` | none (the flag reader's own `feature-flags` warning) | see `RECONCILER_PAUSED` |
| `root_skipped` | none | written by the probe, not by a host: an unpaused line with `root=skipped` and no `reasons=`. This build never writes one (every skipped path adds a word), so the line came from another build: check that host's build with `--build` |
| `unknown` | none | written by the probe, not by a host: an unpaused line whose root is neither `ok` nor `skipped` (such as `root=unverified`) with no `reasons=`, read as `RECONCILER_ROOT_UNVERIFIED`. This build always adds the root-proof word, so the line came from another build: check that host's build with `--build` |
| any root-proof word below | `root-unverified` (hourly per reason) | see [Root-proof reasons](#root-proof-reasons) |

#### `tick-failed` causes

`extra.cause` is a closed, id-free word, set from the first failure of each reason in the tick:

| `reason` | `extra.cause` |
|---|---|
| `rpc_error` | `<rpc>:<SQLSTATE>` for the list, finalize or age read (`none` when the error had no code), or the error's name for a throw that is not an RPC error |
| `service_unavailable` | the name of the error thrown while creating the database client |
| `reap_failed` | up to 8 reap failure kinds, comma-joined, each `<root>[:<label>]:<kind>[(<code>)]` |
| `mark_done_failed` | `mark_workspace_tree_erasure_done:<SQLSTATE>`, `ledger_absent`, or an error name |
| `proof_error` | `workspace_tree_erasure_owner_gone:<SQLSTATE>`, `ledger_absent`, or an error name |
| `heartbeat_absent` | `ledger_absent` |
| `heartbeat_failed` | `touch_workspace_tree_erasure_host:<SQLSTATE>` (`none` when the error had no code), or an error name |

### Root-proof reasons

| Word | Meaning |
|---|---|
| `workspaces_root_not_dir` | `WORKSPACES_ROOT` (default `/workspaces`) is missing or not a real directory |
| `workspaces_root_not_writable` | the write probe in `WORKSPACES_ROOT` failed |
| `workspaces_root_empty_unmapped` | the root holds no workspace dir and its mountinfo source is neither `/dev/mapper/workspaces` nor a `/dev/dm-N` whose dm name is `workspaces` (the volume is not mounted) |
| `workspaces_root_mountinfo_unreadable` | the root holds no workspace dir and `/proc/self/mountinfo` could not be read |
| `workspaces_root_unreadable` | the root is not mapped and its listing failed |
| `worktree_root_not_dir`, `worktree_root_not_writable` | `WORKTREE_ROOT` (default `/var/lib/soleur/worktrees`) is not a real, writable directory |
| `transcripts_not_dir`, `transcripts_unreadable` | `$HOME/.claude/projects` is not a directory, or could not be read |
| `home_not_dir` | the transcripts dir is absent and `$HOME` is not a real directory |
| `proof_threw` | the proof itself threw |

## Emergency stop

The pause flag is `workspace-tree-erasure-reconciler-paused`. The reconciler reads it as the
anonymous identity `role:prd`, on dev and prd hosts alike, so the **`prd` role segment override**
decides. A `dev` flip pauses no host. Each write run of the flip script changes both Flagsmith
environments (dev and prd) at once, whichever role it names.

A paused tick reaps nothing, writes no done row and finalizes nothing. It still sends the heartbeat
and runs the read-only age read, so the 20-day and 28-day escalations and `request-stale-owner` fire
during a pause. Their `last_reason` tag is the sorted, comma-joined union of the reason words the tick
held before the age read plus `paused`: `paused` alone, or with any of them, for example
`flag_unavailable,paused`, `heartbeat_failed,paused` or `paused,roster_invalid`.

Creating the flag is a **pre-merge** step. Until the feature exists in Flagsmith there is nothing to
flip, so the emergency stop would not exist on the day the reconciler starts reaping.

Both scripts refuse to write without a person: the write waits for a typed `yes` (ADR-249), and with
no TTY on stdin it exits `64` with `SOLEUR_BOOTSTRAP_INPUT_REQUIRED` before fetching any credential.
Exit `64` is a refusal, never a success. So:

1. **Agent:** run the preview, which needs no TTY and writes nothing. Before merge, preview only the
   create. The flip preview looks the feature up first and exits `3` ("feature not found in
   Flagsmith") until the create write of step 3 has run; that exit is expected then, not a broken stop.

   ```bash
   # before merge:
   bash plugins/soleur/skills/flag-create/scripts/create.sh workspace-tree-erasure-reconciler-paused --flagsmith-only --dry-run
   # once the flag exists:
   bash plugins/soleur/skills/flag-set-role/scripts/flip.sh workspace-tree-erasure-reconciler-paused prd on --dry-run
   ```

2. **Agent:** give the operator the exact write command, with `<REPO>` replaced by the absolute path
   of the checkout (`git rev-parse --show-toplevel`). Do not run it, and do not run it through the
   `!` prefix.
3. **Operator, in their own terminal:** run it and type `yes`.

   ```bash
   # once, before merge:
   bash <REPO>/plugins/soleur/skills/flag-create/scripts/create.sh workspace-tree-erasure-reconciler-paused --flagsmith-only
   # stop / resume:
   bash <REPO>/plugins/soleur/skills/flag-set-role/scripts/flip.sh workspace-tree-erasure-reconciler-paused prd on
   bash <REPO>/plugins/soleur/skills/flag-set-role/scripts/flip.sh workspace-tree-erasure-reconciler-paused prd off
   ```

4. **Agent:** confirm with the [status probe](#status-probe). After a stop, both hosts read
   `RECONCILER_PAUSED` within one 5-minute tick plus up to 30 s of flag cache; after a resume, the
   verdict leaves `PAUSED` in the same time. `soleur:flag-list` shows the Flagsmith and Doppler
   state.

If Flagsmith stops answering, each host keeps the last value it was given. A host that has had no
answer since boot stays paused, with `reasons=flag_unavailable`.

**Stop during a Flagsmith outage.** A flip does not reach a running host while Flagsmith does not
answer: each host keeps the value it last got, which can be "not paused". The stop then is a
redeploy, on the operator's go. A fresh process holds no value, and with no answer from Flagsmith its
first tick is paused (`reasons=flag_unavailable`). This needs a configured Flagsmith client: a host
with no `FLAGSMITH_ENVIRONMENT_KEY` takes the deploy-time env value as an answer.

```bash
gh workflow run web-platform-release.yml -f bump_type=patch
```

Confirm with the status probe (`RECONCILER_PAUSED ... reasons=flag_unavailable` on every host). Once
the hosts get answers again they follow the flag, so if the stop must hold, flip the flag on as soon
as Flagsmith accepts writes.

## Sentry kinds

Every event uses `op=workspace-tree-erasure` and carries a `kind` tag. Filter on both. Events carry
at most an 8-hex peppered prefix of the workspace id, never the id itself.

| kind | Meaning |
|---|---|
| `escalation-20d`, `escalation-28d` | an owner-gone request is still open after 20 or 28 days (the Art. 12(3) clock). Fires on paused ticks too. Tags: `missing_hosts` (roster hosts with no done row) and `last_reason` (what the tick knew before the read: its reason words, `paused`, `none`, or `root_<word>`) |
| `tick-failed` | a whole-tick, per-row or heartbeat failure; the `reason` tag is one of `rpc_error`, `service_unavailable`, `reap_failed`, `mark_done_failed`, `proof_error`, `heartbeat_absent`, `heartbeat_failed` (hourly per reason). `extra.cause` per reason: [`tick-failed` causes](#tick-failed-causes) |
| `root-unverified` | see [Root-proof reasons](#root-proof-reasons) (hourly per reason) |
| `roster-empty`, `roster-mismatch` | see `roster_invalid` and `roster_mismatch` in [Reasons and Sentry kinds](#reasons-and-sentry-kinds). The `roster-mismatch` message is "a host outside the roster is running ticks or wrote a done row"; its `mismatch_hosts` tag names them |
| `identity-unverified` | the host could not prove which roster key it is, or its verified key is not `web-N` (once per process). Only a production web run (`NODE_ENV=production` and `SOLEUR_PROXY_BIND=0.0.0.0`) sends it; the deploy canary and dev print one stdout line instead |
| `ledger-write-failed`, `membership-read-failed` | account deletion refused. `ledger-write-failed` carries `extra.attempts` and `extra.cause`: `timeout` (an attempt hit the write timeout), `ledger_absent` (the request function is missing: migration 195 or 196 is not applied) or `rpc_error`. `membership-read-failed` carries `extra.phase` and `extra.cause`; see below |
| `request-stale-owner` | a request older than 24 h is still not owner-gone. The message names both causes ("live user rows: an aborted delete cascade; or a member row awaiting finalize's retain mark"); tell them apart with the [stale-owner query](#stale-owner-query) |
| `request-retained-late-member` | finalize marked a request retained because a member joined after account-delete's last membership read (hourly; `extra.retained` is the count, no id). Action: [Late-member retain](#late-member-retain) |
| `table-absent` | migration 195 or 196 is not applied on this database (197 alone missing shows as `heartbeat_absent`; see `table_absent` above) |
| `leftover-not-deleted` | not an account deletion. A session start found a working copy older than the workspace's last repository disconnect or change and could not delete it (`feature=stale-copy-after-disconnect`, `server/stale-workspace-copy.ts`). While the old copy is still at its path, the workspace's users are refused on that host; every start tries again. If it is gone from the path (it was only moved aside, or only the setup clone's folder failed), they work on in a new folder. `extra.surface` names the dispatcher, `extra.sessionsStopped` how many sessions were ended for it. Action: [Leftover not deleted](#leftover-not-deleted) |
| `pepper-unset` | the HMAC pepper is missing, so id prefixes cannot be correlated |

### Leftover not deleted

The search key is the event's `extra.workspaceIdHash` (`scripts/sentry-issue.sh --latest-event <issue-id>`):

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 24h --grep '<workspaceIdHash>'
```

A later `leftover-deleted` line for the same hash and host means that it is solved. If there is none, read `kind` and `root` in
`extra.failures` (the `Workspace root reap failed` lines carry the same; `code` is there only when a call threw):

| `kind` | Action |
|---|---|
| `moved-aside` | Nobody is refused once the removal has ended. The renamed folder is deleted by the next deploy (`root: worktree`) or by the host's `orphan-reaper.timer`, every 6 hours, once it is 24 hours old (`root: workspaces`). This event does not repeat. `worktree`: search the lines of the next deploy for `WORKTREES_REAP`. File an issue if `delete_failed_count` is above 0, if `retained` lists a generation with `probe_failed`, or if there is only a `WORKTREES_REAP_WARN` line. `workspaces`: a failed cleanup sends no alert. Search Better Stack on that host for `Failed to start orphan-reaper.service`, 24 to 30 hours after the event, and file an issue if it is there. That line names no folder |
| `timeout`, `recreated` | A process still wrote there, or the removal took too long. The next start usually succeeds. If it repeats, treat it as `survived` |
| `survived`, `error` | The folder cannot be removed. File a P1 issue with host, hash, `root` and `code`. To end the refusals before that is solved, see below |
| none (`failures` is empty) | The removal reported success and a folder with the old age is still there, or an unexpected error (`errName`): file an issue |

**Ending the refusals with a deploy.** This works only for `root: worktree` while `GIT_DATA_STORE_ENABLED` is true: each deploy starts
that host with an empty folder. With `root: workspaces` (every copy while the store is off) a deploy ends nothing.

- With `WORKTREE_CARRY_UNSAVED=true` (absent on 2026-12-30), the deploy moves other users' unsaved copies and deletes the leftover. If its
  check did not finish (`carry_check_unfinished`), the leftover can move too, and the refusals go on. See
  [unsaved-copies-at-a-redeploy.md](unsaved-copies-at-a-redeploy.md).
- Without that setting, it also deletes other users' unsaved copies that have no `backup-pending` marker, and a release restarts both hosts,
  so the loss is on both. Follow "After RF6, before a rollback or any deploy while the flag is true" in
  [git-data-luks-cutover-5274.md](git-data-luks-cutover-5274.md): a fresh reading, and the owner's typed "deploy and accept the loss of
  N sessions". An unknown N goes to the CTO.
- Only a completed deploy of that host counts. One that stops before the swap changes nothing.
- The refusals can end while the old folder stays on the disk, in the old generation (`delete_failed`, or a `backup-pending` marker). The
  P1 issue stays open until it is gone. Only the owner may delete a kept generation.

`membership-read-failed`, by `extra.phase`:

- `pre-delete`: the first membership read failed (`extra.cause` is `rpc_error` with `extra.pgCode`,
  `malformed` or `threw`). Nothing was deleted.
- `pre-reap`: the one call right before the reap point failed. It revokes the workspace's pending
  invitations and reads its members in one transaction (`revoke_invitations_and_read_members`,
  migration 197). Account-delete makes it on the solo path only (no other member at the first read).
  The kept-workspace path makes no such call: a workspace can have several owners, the call revokes
  every pending invitation of the workspace, co-owners' included, and that request is already
  retained, with nothing to reap. So this phase never comes from a kept-workspace deletion. A
  database error rolls the revoke back, so the invitations stay pending; after
  `revoke_read_malformed` or `revoke_read_threw` the call may have committed, so they may already be
  revoked. The user's sessions and export jobs were aborted, nothing was deleted or reaped, and the
  account still exists. The open request row is followed by `request-stale-owner` after 24 h unless
  the user retries. `extra.cause`:
  - `revoke_read_absent`: the function is missing, so migration 197 is not applied;
  - `revoke_read_rpc_error` (with `extra.pgCode`): the call returned a database error;
  - `revoke_read_malformed`: the call answered without a revoked count and a member list;
  - `revoke_read_threw`: the call threw (for example a network failure).

`request-stale-owner` causes. The warning covers solo-path deletions only: it reads requests that
are not retained, and a kept-workspace deletion records its request retained at the start (before
anything is deleted). A kept-workspace deletion that fails later leaves that retained row for a
live account, with no warning. The row is harmless while the owner's user rows exist: it is never
listed, reaped or aged, and the co-member erasure follow-up (#13418) must require the owner's user
rows to be gone (`workspace_tree_erasure_user_rows_gone`) before it erases a retained workspace.

- **The owner's user rows still exist.** The deletion did not finish (an aborted cascade, or a
  `membership-read-failed` with `phase=pre-reap`). The account is still live. The warning stops once
  a deletion of that account completes.
- **The owner's user rows are gone but a `workspace_members` row exists.** A member joined after
  account-delete's last membership read (a member an owner added directly, or one who accepted an
  invitation created after the revoke). Finalize marks such a request retained
  (`workspace_has_members`, with `request-retained-late-member` and `retained_late_member`) on the
  next tick of any host that is not paused and has a valid roster, and the warning stops. It marks
  even while `roster_mismatch` holds. If the warning persists, the probe shows why finalize does not
  run (every host `PAUSED`, or `roster_invalid`, or `rpc_error`).

### Stale-owner query

Counts only, no workspace id. It uses the `ro_query` wrapper defined in
[Retained counts](#retained-counts), and the same `reader_bypasses_rls` rule applies. The flag sits
in a row that is always present: with no stale request the query returns one row with
`requests = 0` and empty cause columns, so an empty answer is never read as "none" with the flag
lost.

```bash
ro_query "select f.reader_bypasses_rls, s.owner_rows_present, s.member_row_present,
       coalesce(s.requests, 0) as requests, s.oldest
  from (select rolbypassrls as reader_bypasses_rls from pg_roles where rolname = current_user) f
  left join (
    select (exists (select 1 from auth.users u where u.id = r.workspace_id)
            or exists (select 1 from public.users pu where pu.id = r.workspace_id)) as owner_rows_present,
           exists (select 1 from public.workspace_members m where m.workspace_id = r.workspace_id) as member_row_present,
           count(*) as requests, max(now() - r.requested_at) as oldest
      from public.workspace_tree_erasure_requests r
     where r.retained_reason is null and r.requested_at < now() - interval '24 hours'
     group by 1, 2) s on true"
```

`owner_rows_present = true` is the first cause, `owner_rows_present = false` with
`member_row_present = true` the second. When `reader_bypasses_rls` is `false`, `requests = 0` is
unknown, not none.

### Late-member retain

`retained_late_member` on a tick line, or a `request-retained-late-member` event: finalize found a
request whose owner's user rows are gone while a `workspace_members` row exists, and marked it
retained. The member joined after account-delete's last membership read, through an owner's direct
add (`invite_workspace_member` is granted to `authenticated`, so it can be called over PostgREST) or
through an invitation created after the revoke.

1. **Count the last 30 days.** Each tick line that carries the word marked at least one request,
   and one tick can mark several: the `request-retained-late-member` event's `extra.retained` is
   that tick's count (the event JSON from `scripts/sentry-issue.sh --latest-event <issue-id>` shows
   it under `context`).

   ```bash
   doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d --grep 'retained_late_member'
   gh issue view 13453 --json state --jq .state
   ```

   If more than one request was marked in 30 days (more than one tick line, or any event with
   `extra.retained` above 1), or #13453 is still `OPEN`, investigate how the members joined and
   record the finding on #13453 or a new issue. One mark with #13453 closed needs no more than the
   record. #13453 is migration 090's NULL-email gap: `accept_workspace_invitation` skips the
   intended-invitee check when anonymisation has nulled the invitee email. The function is granted
   to `service_role` only, and its one caller, the accept-invite route, refuses an anonymised
   invitation (invitee email and invitee user both NULL), so no one can accept one through the app. The gap stays in
   the database function until #13453 closes.
2. **Check the per-host divergence.** Hosts that reaped the workspace before the member joined no
   longer hold its tree; their done rows stay with the retained row. No restore source exists for
   those copies. The member's next session on such a host clones the workspace again from its
   remote, and any work in the workspace that had not been pushed from that host before the reap is
   lost. Counts only, per host:

   ```bash
   ro_query "select f.reader_bypasses_rls, s.host_key, coalesce(s.requests, 0) as requests
     from (select rolbypassrls as reader_bypasses_rls from pg_roles where rolname = current_user) f
     left join (
       select d.host_key, count(*) as requests
         from public.workspace_tree_erasure_done d
         join public.workspace_tree_erasure_requests r on r.workspace_id = d.workspace_id
        where r.retained_reason is not null
        group by d.host_key) s on true
    order by s.host_key"
   ```

   A done row on a retained request comes only from a host that reaped before finalize's retain
   mark. When `reader_bypasses_rls` is `false`, `requests = 0` is unknown, not none.

## Retained counts

A deletion whose workspace still has another member is an expected outcome (CLO ruling,
2026-12-02): the tree, store copy, transcripts and logo are kept, and the request is recorded with
`retained_reason = 'workspace_has_members'`. Account-delete checks membership at the start. Then,
on the solo path only, right before the reap point, one call revokes the workspace's pending
invitations and reads membership again (migration 197). An invitation accepted before the revoke
shows in that read (`phase=pre-reap`); a later accept of a revoked invitation is refused. A
kept-workspace deletion makes no such call, so co-owners' invitations stay pending; the
invitations the deleted user sent to it stay pending too, anonymised (invitee email and invitee
user nulled). The accept-invite route refuses an anonymised invitation, and it is the only caller
of the accept function, so no one can join through one; the database function's own NULL-email
gap is #13453. Since migration 197 the reconciler and the orphan sweep also treat any workspace
with a `workspace_members` row as not owner-gone, and finalize marks retained a request whose
owner rows are gone while a member row exists. Account-delete sends no Sentry event for a retained
deletion; a finalize retain mark sends `request-retained-late-member` (hourly, a count only).

Per event at account deletion, from Better Stack (one plain stdout line,
`workspace_tree_erasure_retained kind=retained-members-remain workspace_hash_prefix=<8 hex> phase=<pre-delete|pre-reap>`).
A request that finalize marks retained writes no such line; the database total below counts it, and
the tick line of the host that marked it carries `retained_late_member`.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d --grep 'retained-members-remain'
```

The total, from the database. The ledger tables have no service-role or data-API grant, so the
count goes through the Supabase Management API's read-only endpoint (role
`supabase_read_only_user`). It accepts 200 or 201. If the endpoint answers 404 or 405 (it is in
Beta), drop `/read-only` from the URL in `ro_query` below and run the same query through the general
`/database/query` endpoint. Keep the wrapper's token handling: the token still goes on curl's stdin
config channel, never on the command line. The general endpoint runs as a role that can write, so
send it only the read queries of this runbook.

The ledger tables have RLS on and no policy, so the counts are real only when the reading role
bypasses RLS. The query returns `reader_bypasses_rls`: when it is `false` (or the row is missing),
treat every count as unknown, not as zero.

The token never goes on curl's command line, where other processes can read it. After a shape check
it goes on curl's stdin config channel, as the flag flip script sends its own key. `ro_query` takes
the SQL as its one argument:

```bash
ro_query() {
  doppler run -p soleur -c prd -- bash -c '
set -euo pipefail
case "${SUPABASE_ACCESS_TOKEN:-}" in ""|*[!A-Za-z0-9._~+/=-]*) echo "SUPABASE_ACCESS_TOKEN is unset or has an unexpected shape" >&2; exit 2 ;; esac
ref=$(printf %s "$SUPABASE_URL" | sed -E "s|https://([^.]+)\.supabase\.co.*|\1|")
curl --disable -sS -w "\nhttp_status=%{http_code}\n" "https://api.supabase.com/v1/projects/$ref/database/query/read-only" \
  -H "Content-Type: application/json" -d "$(jq -cn --arg q "$1" "{query: \$q}")" \
  --config - < <(printf "header = \"Authorization: Bearer %s\"\n" "$SUPABASE_ACCESS_TOKEN")' _ "$1"
}
ro_query "select (select rolbypassrls from pg_roles where rolname = current_user) as reader_bypasses_rls, count(*) filter (where retained_reason is not null) as retained, count(*) filter (where retained_reason is null) as open, max(now() - requested_at) filter (where retained_reason is null) as oldest_open from public.workspace_tree_erasure_requests"
```

## Retiring a web host

This covers only the erasure ledger's part of taking a web host out of service. Finalize closes a
request once every host on the roster has a done row, so after the roster drops a host, nothing
reaps what is left on that host's disk. Destroying the server does not erase that copy: a web-N
host (N >= 2) keeps `/workspaces` on its own block volume, `hcloud_volume.workspaces["web-N"]`
(`apps/web-platform/infra/server.tf`, with `prevent_destroy`), and a volume that is detached, or
removed from Terraform state, still holds every tree the host had not reaped.

**The invariant (ADR-338 item 4).** A host leaves `SOLEUR_HOST_ROSTER` only after its server and its
`/workspaces` volume are destroyed and the destruction record is filed: a new file under
`knowledge-base/legal/audits/` in the shape of `workspaces-plaintext-destruction-record.md`.

**Retiring a web host is not supported until #13458 ships.** That issue is a reviewed dispatch
target that plans on the retirement PR's head before the merge, derives the destroy and replace set
from that plan (and refuses anything outside it), checks the tunnel-connector precondition, prints
the two confirm reads (no Terraform state entry, no Hetzner volume) and files the destruction
record. What a retirement destroys and replaces, the names that pin web-2 and the connector facts
gathered so far are on the issue
([review round 8 comment](https://github.com/jikig-ai/soleur/issues/13458#issuecomment-7384080863)),
not in this runbook. Until it ships, the host keeps its roster key: its open requests stay open and
escalate (the 20-day escalation names it in `missing_hosts`) rather than finalize closing them with
a copy left behind. The pooling gate stays shut meanwhile: while a `SOLEUR_HOST_ROSTER` key is not a
committed `var.web_hosts` key, Condition A of `apps/web-platform/infra/lb-weight-gate.sh` refuses
every pooling flip with `A_roster_key_not_web_host`.

The record holds what the volume still owed when it was destroyed. This read (agent; read-only) is
evidence for the record, not a gate: a zero does not let the roster drop the host while its volume
exists, because the volume also holds every other user's copy:

```bash
ro_query "select (select rolbypassrls from pg_roles where rolname = current_user) as reader_bypasses_rls,
       count(*) filter (where q.gone) as owner_gone_missing, count(*) filter (where not q.gone) as owner_present_missing
  from (select (not exists (select 1 from auth.users u where u.id = r.workspace_id)
                and not exists (select 1 from public.users pu where pu.id = r.workspace_id)
                and not exists (select 1 from public.workspace_members m where m.workspace_id = r.workspace_id)) as gone
          from public.workspace_tree_erasure_requests r
         where r.retained_reason is null
           and not exists (select 1 from public.workspace_tree_erasure_done d
                            where d.workspace_id = r.workspace_id and d.host_key = 'web-<N>')) q"
```

`owner_gone_missing` counts open deletions whose tree the host has not reaped yet; the volume's
destruction completes them on that host. `owner_present_missing` counts requests whose owner rows
still exist. When `reader_bypasses_rls` is `false`, a zero is unknown, not none.

### The last step: the roster edit

Only after the destruction record is filed, **remove the host's key from the Doppler `prd`
`SOLEUR_HOST_ROSTER`** (an operator-gated production write), then redeploy the remaining hosts on
the operator's go (`gh workflow run web-platform-release.yml -f bump_type=patch`). Condition A (it
runs only when web-2 is being pooled) requires every `SOLEUR_HOST_ROSTER` key to be a committed
`var.web_hosts` key, so it reopens once the roster matches.

First read both sides (agent; read-only). The roster is a JSON object of host key to private IP and
still holds `web-<N>`; the second command prints the committed `var.web_hosts` keys on `main` (the
same block `lb-weight-gate-with-marker.sh` reads), which lack it:

```bash
doppler secrets get SOLEUR_HOST_ROSTER -p soleur -c prd --plain | jq -c .
git fetch -q origin main && git show origin/main:apps/web-platform/infra/variables.tf \
  | awk '/^variable "web_hosts" \{/ { v = 1 } v && /^  default = \{/ { d = 1; next } d && /^  \}/ { exit } d' \
  | sed -nE 's/^[[:space:]]*"([a-z][a-z0-9-]*)"[[:space:]]*=.*/\1/p' | jq -Rsc 'split("\n") | map(select(length > 0)) | sort'
```

On the operator's go, drop the one key and write the result back. The CLI prints every secret of
the config on a set, so its stdout is discarded; an empty or non-object result writes nothing:

```bash
new=$(doppler secrets get SOLEUR_HOST_ROSTER -p soleur -c prd --plain | jq -ce 'del(.["web-<N>"]) | select(type == "object" and length > 0)') \
  && printf '%s' "$new" | doppler secrets set SOLEUR_HOST_ROSTER -p soleur -c prd --silent > /dev/null; echo "roster set exit=$?"
```

Read it back separately. Expect `roster set exit=0` above, and here the same key array the
`var.web_hosts` read printed; the other entries keep their addresses:

```bash
doppler secrets get SOLEUR_HOST_ROSTER -p soleur -c prd --plain | jq -c 'keys'
```

Only then dispatch the redeploy.

**Then expect `roster_mismatch` on the remaining hosts.** Finalize refuses until 24 h after the
retired host's `last_seen_at`. The heartbeat refreshes that time at most hourly, so the stall ends
within 24 h of the host's last tick, and earlier when its last refresh came before its last tick.
Done rows the retired host wrote on open requests keep its key in `mismatch_hosts` after that,
without stopping finalize, until each such request finalizes. Confirm with the
[status probe](#status-probe) and the [retained counts](#retained-counts) `open` count.

**Optional: end the stall early** by deleting the retired host's row. This is a production write:
run it only on the operator's explicit go in this session, and only after the destruction record is
filed. The connection string is the migration runner's own (`DATABASE_URL_POOLER`), whose role owns
the table, so RLS does not hide the row. Replace `<N>` and expect `DELETE 1`:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public.workspace_tree_erasure_hosts WHERE host_key = 'web-<N>' RETURNING host_key"
```

## Rollback

Leaving the schema in place is the default, because it is inert under the old code. Migrations 195,
196 and 197 ship in the same PR as the code, so a revert of the app slice removes the reconciler,
the status probe, the three migration files with their down files, and their verify files
(`apps/web-platform/supabase/verify/195_*.sql`, `196_*.sql` and `197_*.sql`) from `main`.

1. **Export the open counts and open the revert-period record** (agent; read-only).
   - Run the [retained counts](#retained-counts) query, then
     `ro_query "select month, bucket, count from public.workspace_tree_erasure_counts order by month, bucket"`.
     Keep both outputs in the incident record. The counter is the only Art. 12(3) timeliness
     evidence.
   - File a tracking issue for the revert period with the `open` count and `oldest_open` age from that
     output. While the code is reverted, no host reaps another host's deletions and nothing escalates,
     so DPD 10.3(k) is not true. The D28 interim cure applies again until the code re-lands: after each
     account deletion, redeploy the web hosts other than the one that ran it, on the operator's go
     (`gh workflow run web-platform-release.yml -f bump_type=patch`; no SSH). Record each deletion and
     redeploy on the issue. Source: ruling D28 in
     [2026-12-counsel-review-13173.md](../../../legal/audits/2026-12-counsel-review-13173.md).
2. **Revert the code** and wait for the release. `curl -s https://app.soleur.ai/health | jq -r .build_sha`
   should print the revert commit. Then run the status probe from the merge commit (it is no longer
   on `main`); it should print `RECONCILER_STALE` for every host, because no reconciler runs any more:

   ```bash
   git show <merge-sha>:apps/web-platform/scripts/workspace-tree-erasure-status.sh > workspace-tree-erasure-status.sh
   doppler run -p soleur -c prd_terraform -- env BETTERSTACK_QUERY_SH="$(git rev-parse --show-toplevel)/scripts/betterstack-query.sh" \
     bash workspace-tree-erasure-status.sh --since 15m
   ```

3. **Stop here unless the schema must go.** Do not run a down migration while the new code serves:
   with the tables gone, every account deletion fails closed. The down files run in the order
   197, 196, 195, and each refuses while the migration after it is still applied. In practice they
   can rarely all complete, and each refusal is correct:
   - `197.down.sql` refuses while a request that is not retained has a co-member row (a
     `workspace_members` row of a user other than the deleted owner). Its message: "Wait until the
     member leaves, or re-land the code (its finalize marks the request retained), then run this
     file again." After the revert no reconciler runs, so only those two clear a request whose
     owner rows are gone. Never call finalize by hand: it is a production write with no runbook
     step, it also finalizes every request whose done rows are complete, and the retained row it
     writes blocks `196.down.sql` until the co-member erasure follow-up (#13418) erases that
     workspace. A blocking request of an abandoned deletion (the deletion did not complete: the
     owner's rows still exist) is never marked retained, because the mark needs the owner's rows gone.
     Count both kinds with [Blocking requests](#blocking-requests).
   - `196.down.sql` refuses while 197 is applied, and while any retained row exists. Retained rows are
     kept until the co-member erasure follow-up (#13418) erases those workspaces, so one co-member
     deletion since the merge blocks it.
   - `195.down.sql` refuses while 196 is applied, and while any request row exists. Its message:
     "Refusing to drop workspace_tree_erasure_requests: it holds open erasure requests. Re-land the
     code, or clear abandoned deletions (runbook: Blocking requests). Nothing finalizes while it is
     reverted." A request whose owner rows are gone blocks it until the code re-lands. An abandoned
     deletion (the deletion did not complete: the owner's rows still exist) blocks it too, and no
     finalize ever closes one: [Blocking requests](#blocking-requests) lists and clears those, at any
     point before `195.down.sql`.

   If any of them holds, the schema from that migration down stays: re-land the code instead.
   Run a down file only after the revert has removed the three migration files and verify/195-197
   from `main` (the release shows the revert commit, step 2). While a verify file is still on
   `main`, the next release's `verify-migrations` job fails against the dropped functions, and every
   later deploy waits on it.
4. **Down migrations: operator-authorized production write.** No SSH is needed. They run with `psql`
   against the Doppler `prd` database, and only after the operator says go in this session. Use the
   session-mode pooler (`:5432`): the Doppler URL is the transaction-mode pooler (`:6543`), which
   does not promise one backend per client session, and the counter override below is a session
   setting. The down files are no longer on `main`, so take all three from the PR's merge commit,
   never from an earlier commit of the branch: only the merge commit's `196.down.sql` refuses while
   197 is applied. Run them in order and run each only when the one before it exited 0. Record each
   exit code: step 5 depends on it.

   ```bash
   git show <merge-sha>:apps/web-platform/supabase/migrations/197_workspace_tree_erasure_hosts_and_late_members.down.sql > 197.down.sql
   git show <merge-sha>:apps/web-platform/supabase/migrations/196_workspace_tree_erasure_retained_and_paging.down.sql > 196.down.sql
   git show <merge-sha>:apps/web-platform/supabase/migrations/195_workspace_tree_erasure_ledger.down.sql > 195.down.sql
   doppler run -p soleur -c prd -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -f 197.down.sql'; echo "197 down exit=$?"
   # only when 197 down exited 0:
   doppler run -p soleur -c prd -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -f 196.down.sql'; echo "196 down exit=$?"
   # only when 196 down exited 0, after the export of step 1:
   doppler run -p soleur -c prd -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -c "SET app.workspace_tree_erasure_counts_drop_ok = on" -f 195.down.sql'; echo "195 down exit=$?"
   ```

   - `197.down.sql` takes an ACCESS EXCLUSIVE lock on the requests table and a SHARE lock on
     `workspace_members` before its check, so no member can be added during it. It restores the 196
     bodies of finalize, list_open, owner_gone and open_ages and 196's full keyset index, and drops
     `workspace_tree_erasure_hosts`, the heartbeat, `revoke_invitations_and_read_members`, the
     `workspace_tree_erasure_user_rows_gone` helper and the pending-invitation index.
   - `196.down.sql` refuses while 197 is applied, and while any retained row exists: dropping
     `retained_reason` would turn every kept workspace into an ordinary open request. It restores the
     195 function bodies and index and drops the column.
   - `195.down.sql` refuses while 196 is applied, and while any request row exists. It also refuses
     while the monthly counter holds rows unless the same session sets the override, which is why it
     runs only in the form above. Set the override inside the session, never through `PGOPTIONS`,
     which a pooler may not forward. `psql` runs `-c` and `-f` in order on one connection, so the
     file sees the setting. Run it only after the export of step 1 is done.
   - A refusal exits non-zero and changes nothing.

5. **Delete the tracking row of each down file that exited 0, and only those**, or
   `run-migrations.sh --verify` reports drift against files that are no longer on disk. Delete one
   only when the revert removed that migration file from `main`: with the file still there, the next
   release's migrate job applies it again and undoes the down. There are
   three rows, one per migration. A row whose down refused (or did not run) stays: its tables and
   functions still exist, and deleting the row would make a re-land apply it again over live objects.
   A remaining row is reported as drift by `--verify`, and that report is true until the schema goes
   or the code re-lands.

   ```bash
   # 197 down exited 0:
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public._schema_migrations WHERE filename = '197_workspace_tree_erasure_hosts_and_late_members.sql'"
   # 196 down exited 0:
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public._schema_migrations WHERE filename = '196_workspace_tree_erasure_retained_and_paging.sql'"
   # 195 down exited 0:
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public._schema_migrations WHERE filename = '195_workspace_tree_erasure_ledger.sql'"
   ```

6. **Shared dev** (on the operator's go; a dev write, never prd's credentials). The shared dev
   project applied 195, 196 and 197 too. Once the revert is on `main`, the dev drift probe reports
   their three tracking rows as missing on `main`. Hold the dev-suite mutex for the window (the
   procedure in
   `knowledge-base/project/learnings/2026-05-21-dev-supabase-drift-from-unmerged-feature-branch-migrations.md`),
   run the same three down files from the merge commit against dev in the same order, then delete
   dev's tracking row of each down that exited 0, as in step 5.

   Dev's ledger holds only test deletions, so a dev down that refuses on dev's own rows (a
   co-member, retained or open request, or a counter row) is cleared there rather than waited out.
   On the operator's go, and only with `-c dev`, never prd's credentials, delete dev's ledger and
   counter rows, then run the refused down again and the ones after it. Run it before `196.down.sql`
   and `195.down.sql`; it expects one `DELETE <n>` line per table:

   ```bash
   doppler run -p soleur -c dev -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "BEGIN" -c "DELETE FROM public.workspace_tree_erasure_done" -c "DELETE FROM public.workspace_tree_erasure_requests" -c "DELETE FROM public.workspace_tree_erasure_counts" -c "COMMIT"'
   ```

   The downs against dev:

   ```bash
   doppler run -p soleur -c dev -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -f 197.down.sql'; echo "dev 197 down exit=$?"
   # only when dev 197 down exited 0:
   doppler run -p soleur -c dev -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -f 196.down.sql'; echo "dev 196 down exit=$?"
   # only when dev 196 down exited 0:
   doppler run -p soleur -c dev -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -c "SET app.workspace_tree_erasure_counts_drop_ok = on" -f 195.down.sql'; echo "dev 195 down exit=$?"
   # one per down that exited 0; expect DELETE 1 each:
   doppler run -p soleur -c dev -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public._schema_migrations WHERE filename = '197_workspace_tree_erasure_hosts_and_late_members.sql'"
   doppler run -p soleur -c dev -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public._schema_migrations WHERE filename = '196_workspace_tree_erasure_retained_and_paging.sql'"
   doppler run -p soleur -c dev -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public._schema_migrations WHERE filename = '195_workspace_tree_erasure_ledger.sql'"
   ```

   Then run the drift probe and wait for it, no sooner than a minute after the last dev write above
   printed. Expect its log to print `No dev-vs-main migration drift detected.`; a row still listed
   under "Missing-on-main" is a down that refused (or did not run) on dev:

   ```bash
   t0=$(date -u -d '-60 seconds' +%Y-%m-%dT%H:%M:%SZ)
   gh workflow run scheduled-dev-migration-drift.yml --ref main
   seen=" "
   while :; do
     run=""
     for _ in $(seq 1 24); do
       run=$(gh run list --workflow scheduled-dev-migration-drift.yml --limit 20 --json databaseId,createdAt \
         | jq -r --arg t0 "$t0" --arg seen "$seen" '[.[] | select(.createdAt >= $t0) | select((" \(.databaseId) ") as $id | $seen | contains($id) | not)] | sort_by(.createdAt) | .[0].databaseId // empty')
       [ -n "$run" ] && break
       sleep 5
     done
     [ -n "$run" ] || { echo "no drift probe run created since $t0"; break; }
     gh run watch "$run" >/dev/null
     concl=$(gh run view "$run" --json conclusion -q .conclusion)
     if [ "$concl" = cancelled ]; then seen="$seen$run "; continue; fi
     echo "run $run conclusion=$concl"
     gh run view "$run" --log | grep -F -e 'No dev-vs-main migration drift detected.' -e 'Missing-on-main'
     break
   done
   ```

   `t0` is taken 60 seconds before the dispatch, to absorb clock skew between this machine and
   GitHub, and the earliest run created at or after it is watched. That run may be the Inngest
   cron's own dispatch (`cron-dev-migration-drift`) rather than this one: either reads dev after the
   downs, because the probe starts at least a minute after the last dev write. The workflow queues
   one run at a time (its concurrency group does not cancel a run in progress, but a newer queued run
   cancels an older queued one), so a `cancelled` run is skipped and the poll runs again for the next.

### Blocking requests

Two kinds of request hold the down files back: one with a co-member blocks `197.down.sql`, and an
abandoned deletion blocks `195.down.sql` (and `197.down.sql` too when its workspace has a co-member).
When the schema must go, count both before the first down runs.

**Co-member requests (197).** Counts of the non-retained requests that hold `197.down.sql` back,
split by whether the owner's user rows are gone (no workspace id). The check uses `workspace_tree_erasure_user_rows_gone`,
which only `service_role` and the table owner can run, so it goes through `psql` in a read-only
transaction rather than `ro_query`. Run it while 197 is still applied:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "BEGIN TRANSACTION READ ONLY" -c "$0" -c "COMMIT"' "SELECT public.workspace_tree_erasure_user_rows_gone(r.workspace_id) AS owner_rows_gone, count(*) AS blocking FROM public.workspace_tree_erasure_requests r WHERE r.retained_reason IS NULL AND EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id AND m.user_id <> r.workspace_id) GROUP BY 1 ORDER BY 1"
```

- `owner_rows_gone = t`: a member joined after the owner's deletion. Wait until the member leaves,
  or re-land the code (its finalize marks the request retained).
- `owner_rows_gone = f`: an abandoned deletion. Clear it with the cleanup below, before
  `197.down.sql` runs.

**Abandoned deletions (195).** The deletion did not complete: the owner's rows still exist (a row in
`auth.users` or `public.users`). No host reaps such a
workspace (owner-gone is false), no finalize marks or closes the request, and no reconciler version
picks one up, whether or not the workspace has a co-member, so only removing the row clears it. It
makes `195.down.sql` refuse with "Refusing to drop workspace_tree_erasure_requests: it holds open
erasure requests. Re-land the code, or clear abandoned deletions (runbook: Blocking requests).
Nothing finalizes while it is reverted." The checks are written inline with `EXISTS`, because
`197.down.sql` drops `workspace_tree_erasure_user_rows_gone`. Run the cleanup at any point before
`195.down.sql`; after `196.down.sql`, drop the `r.retained_reason IS NULL AND` conjunct from both
commands below (the column is gone, and every row is non-retained).

Before the delete, list the affected requests (agent; read-only) and record each one's
`requested_at` and hashed id on the revert-period issue, so that each deletion is retried once the
code re-lands (match a hash against `md5` of the `auth.users` ids then). The hash keeps the raw id
off the issue:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "BEGIN TRANSACTION READ ONLY" -c "$0" -c "COMMIT"' "SELECT md5(r.workspace_id::text) AS workspace_id_md5, r.requested_at FROM public.workspace_tree_erasure_requests r WHERE r.retained_reason IS NULL AND (EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id) OR EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id)) ORDER BY r.requested_at"
```

Removing them is a production write: run it only on the operator's explicit go in this session,
after the list is on the issue. The guard repeats every condition, so it cannot touch a request
whose owner rows are gone or one that is retained. Expect `DELETE <n>`, with `<n>` the row count the
list printed:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public.workspace_tree_erasure_requests r WHERE r.retained_reason IS NULL AND (EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id) OR EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id))"
```

A request whose owner rows are gone blocks `195.down.sql` until the code re-lands and its hosts reap
and finalize it; never delete one by hand, because it is the only record of an erasure still owed on
a peer host.

## Orphan sweep (#13388)

`apps/web-platform/server/workspace-tree-orphan-sweep.ts` runs on every web host whose verified
identity matches `^web-[0-9]+$` (first pass 10 min after boot, then every 6 h) to catch pre-ledger
workspace trees left since `2026-11-08`. It scans UUID-named, non-symlink directories older than 1 h
(`ORPHAN_MIN_AGE_MS`) directly under `WORKSPACES_ROOT` (`workspaces`) and `WORKTREE_ROOT` (`worktree`).

- **Default (`mode=report_only`):** Unless `WORKSPACE_TREE_ORPHAN_SWEEP_REAP` is set to exact `"true"`,
  the sweep removes nothing and never calls the pause flag, `proveReapRoots`, or `reapIfOwnerGone`.
  Each root emits one plain stdout line:
  `workspace_tree_orphan_sweep host=<web-N> root=<workspaces|worktree> build=<sha> scanned=<n> owner_gone=<n> errors=<n> [reason=service_unavailable] mode=report_only hash_prefixes=<8-hex csv>`.
- **Opt-in reap (`mode=reap`):** When `WORKSPACE_TREE_ORPHAN_SWEEP_REAP=true` is authorized on production
  (`#13388`), the sweep reuses the reconciler's emergency stop (`workspace-tree-erasure-reconciler-paused`,
  R2-4 held-pause fail-closed), `proveReapRoots` (`root_proof=ok|unverified|skipped`), per-pass cross-root
  deduplication, and the single Guard-5 chokepoint `reapIfOwnerGone` (which checks
  `workspace_tree_erasure_owner_gone` — excluding any workspace with a `workspace_members` row per
  `#13418` item 2 — before and after session abort/drain, then checks `holdsWorktreeLeaseFor`, then
  calls `reapWorkspaceTenantArtifacts`). Each root emits one plain stdout line:
  `workspace_tree_orphan_sweep host=<web-N> root=<workspaces|worktree> build=<sha> scanned=<n> owner_gone=<n> reaped=<n> skipped_live=<n> not_gone=<n> reap_failed=<n> errors=<n> root_proof=<ok|unverified|skipped> paused=<0|1> [reason=<word>] mode=reap hash_prefixes=<8-hex csv>`.
- **Emergency stop:** Flipping `workspace-tree-erasure-reconciler-paused` on pauses both the reconciler
  and the orphan sweep (`paused=1`, `root_proof=skipped`, `reason=paused`, or `flag_unavailable` when
  Flagsmith has not answered since boot).
- **Sentry & closed causes:** In `mode=reap`, root-proof failures emit hourly-throttled `root-unverified`
  (`proof_threw` or any [Root-proof reason](#root-proof-reasons)), and setup/scan/reap failures emit
  hourly-throttled `tick-failed` (`service_unavailable`, `proof_error`, `reap_failed`) under
  `op=workspace-tree-erasure` with closed id-free `extra.cause` (`readdir_failed`, `lstat_failed`, or
  `causeOf(err)`).
- **Read-only verification (no SSH):**

  ```bash
  bash scripts/lib/doppler-read.sh run soleur prd_terraform bash scripts/betterstack-query.sh \
    --since 12h --grep 'workspace_tree_orphan_sweep host=' --limit 20
  ```

  Confirm both `web-1` and `web-2` report `mode=reap`, `root_proof=ok`, `paused=0`, `owner_gone=0`,
  `reap_failed=0`, and `errors=0` across both `root=workspaces` and `root=worktree` (verified live
  `2026-12-09`, `#13388`; temporary `#13844` follow-through probe retired).
