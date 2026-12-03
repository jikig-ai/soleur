# Runbook: workspace-tree erasure reconciler (#13364)

Account deletion erases the deleted user's workspace tree, its move-aside siblings and the agent
session transcripts on the host that handles the request. Every other web host learns of the
deletion from the ledger of migrations 195, 196 and 197, and its reconciler reaps the same artefacts
there. Design and rulings: ADR-338. Legal record: Art. 30 register PA-39.

None of these steps needs SSH. The reads (status probe, retained counts, Sentry) run from an agent
shell. Five kinds of write do not:

- creating and flipping the pause flag needs a person to type `yes` in their own terminal
  ([Emergency stop](#emergency-stop));
- a redeploy (the stop during a Flagsmith outage, and the D28 cure during a revert) runs only on the
  operator's go;
- a down migration, removing an abandoned deletion's request row, and deleting a retired host's
  heartbeat row are production database writes that run only on the operator's explicit go
  ([Rollback](#rollback), [Retiring a web host](#retiring-a-web-host)); the shared dev
  counterparts are dev writes on the same go;
- a host retirement's Inngest host replace (a cron outage) and its `SOLEUR_HOST_ROSTER` edit in
  Doppler `prd` run only on the operator's go ([Retiring a web host](#retiring-a-web-host));
<!-- lint-infra-ignore start -->
- a host retirement's Terraform apply runs in the operator's own terminal
  ([Retiring a web host](#retiring-a-web-host)): no dispatch target destroys a web host's volume.
<!-- lint-infra-ignore end -->

## Quick reference

| Concern | Procedure |
|---|---|
| Is every host's reconciler ticking? | [Status probe](#status-probe) |
| Stop all reaping now | [Emergency stop](#emergency-stop) |
| An `art17-workspace-tree-erasure-incomplete` email | [Sentry kinds](#sentry-kinds) |
| How many deletions kept a shared workspace? | [Retained counts](#retained-counts) |
| Taking a web host out of service | [Retiring a web host](#retiring-a-web-host) |
| Rolling the code or the migrations back | [Rollback](#rollback) |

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
| `RECONCILER_STALE missing=` | 1 | a host wrote no tick line in the window (or none on `--build`) | check that host's deploy in `web-platform-release.yml`. Other causes look the same: the host cannot reach Better Stack; `--build` was given a short sha; the code was reverted (expected during a [rollback](#rollback)); or the host cannot prove its identity and claims no `web-N` key in `SOLEUR_HOST_KEY`, so its line says `host=unverified` (the `identity-unverified` Sentry event names it) |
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
| `pepper-unset` | the HMAC pepper is missing, so id prefixes cannot be correlated |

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

This covers only the erasure ledger's part of taking a web host out of service; the traffic, relay
and other Terraform steps of a retirement are their own. Finalize refuses while a host outside its
roster ran a tick in the last 24 h (`workspace_tree_erasure_hosts.last_seen_at`), and nothing deletes
that row on its own. Finalize closes a request once every host on the roster has a done row, so after
the roster drops a host, nothing reaps what is left on that host's disk.

**Destroying the server does not erase its copy.** A web-N host (N >= 2) keeps `/workspaces` on its
own block volume, `hcloud_volume.workspaces["web-N"]` (`apps/web-platform/infra/server.tf`,
`for_each` over the `var.web_hosts` keys other than web-1, volume name
`soleur-web-platform-data-web-N`). That resource carries `lifecycle { prevent_destroy = true }`, so
a plan that drops the key from `var.web_hosts` fails until the retirement PR lifts it. web-1's
`/workspaces` is `hcloud_volume.workspaces_luks` (`workspaces-luks.tf`), with `prevent_destroy` and
Hetzner `delete_protection`. A volume that is detached, or removed from Terraform state with
`terraform state rm`, is not destroyed: it still holds every tree the host had not reaped.

Order matters. ADR-338 item 4 lets a host leave the roster only after a destruction record for its
disk is filed, so the one gate for the roster drop is step 4 below: the server and its volume
destroyed together, the volume confirmed gone, and the record filed.

1. **Before the destroy, read what the volume still owes** (agent; read-only). Run this right
   before the apply of step 2 and copy the output into the destruction record (step 4):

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
   destruction completes them on that host. `owner_present_missing` counts requests whose owner
   rows still exist. The volume also holds every other user's copy. When `reader_bypasses_rls` is
   `false`, a zero is unknown, not none. This read is evidence for the record, not a gate: a zero
   does not let the roster drop the host while its volume exists.
2. **Destroy the server and its volume together**, on the operator's go (no SSH). The retirement
   PR drops the key from `var.web_hosts` and removes `prevent_destroy` from
   `hcloud_volume.workspaces` (the lifecycle block covers every instance, so restore it in a
   follow-up PR once the apply has run). `apply-web-platform-infra.yml` has no retire target: its
   `web-host-create` and `web-host-replace` targets birth or replace a host, and its per-merge
   apply's `-target` scope reaches `hcloud_server.web["web-N"]` but not
   `hcloud_volume.workspaces["web-N"]`. So do not ack that apply's destroy guard (an ack destroys
   the server and strands the volume; `apply-web-platform-infra-job-rationale.md`, section
   `ack-destroy-steer`), and add `[skip-web-platform-apply]` to the merge commit message.

   The destroy is the operator-local full-scope plan and apply in `apps/web-platform/infra`, under
   the Doppler `prd_terraform` config with the loaders, `-var` flags and state credentials of
   `infra-credential-tiers-8209.md`, section "Local Terraform invocation" (an apply writes state,
   so it needs the read/write state pair that section names).

   **Plan on the retirement PR's head, before the merge**, so that any stop happens before `main`
   changes:

   ```bash
   terraform plan -input=false -no-color | grep -E '^  # .+ (will be destroyed|must be replaced)'
   ```

   Expect exactly these lines:

   - destroyed, the ten instances keyed `["web-<N>"]`:
     - `hcloud_server.web`, `hcloud_server_network.web`;
     - `hcloud_volume.workspaces`, `hcloud_volume_attachment.workspaces`;
     - `betteruptime_heartbeat.web_zot_consumer`, `betteruptime_heartbeat.web_nic_guard`,
       `betteruptime_heartbeat.web_bash_synthetic`;
     - `doppler_secret.web_zot_consumer_url`, `doppler_secret.web_nic_guard_url`,
       `doppler_secret.web_bash_synthetic_url`;
   - replaced on every retirement, because both derive from every `var.web_hosts` entry:
     - `tls_self_signed_cert.proxy_server[0]`: its SANs are every host's private IP and key
       (`proxy-tls.tf`). `doppler_secret.proxy_tls_cert[0]` changes in place with it (a new
       `PROXY_TLS_CERT`); the private key is not replaced. The apply below handles both. A host
       loads the new cert at its next container start, and step 5's redeploy restarts every
       remaining host (ADR-118, amendment "Roster changes are an ordinary ackable delete+create").
     - `hcloud_server.inngest`: its `user_data` carries `web_host_private_ips` and it has no
       `ignore_changes` by design (`inngest-host.tf`), so a roster change replaces it. It is the
       only scheduler, so the replace is a cron outage: it runs in a maintenance window, as
       `inngest-host.tf` requires, through the `inngest-host-replace` dispatch and its preflights
       rather than this local apply. The dispatch below handles it, before the apply;
   - web-2 only (N = 2): web-2 is also pinned by name. Before the plan can run, the PR removes or
     re-points every line that
     `grep -n 'hcloud_server.web\["web-2"\]\|var.web_hosts\["web-2"\]' *.tf` prints in
     `apps/web-platform/infra`, or the plan fails on an invalid index:
     - `outputs.tf`: the outputs `web_2_server_ip` and `web_2_private_ip` (no plan line; no
       workflow or script reads either, and `web-host-replace.md` names `web_2_server_ip`);
     - `server.tf`: `terraform_data.web_bash_synthetic_install_web2`,
       `terraform_data.host_kernel_marker_install_web2`, `terraform_data.journald_persistent_web2`,
       `terraform_data.deploy_pipeline_fix_web2`, `terraform_data.nonlocal_bind_sysctl_web2` and
       `terraform_data.egress_gateway_web2`. Removing them adds their six destroy lines.

     web-2 also holds `tunnel_connector = true`, which `variables.tf` requires on exactly one host
     and which reaches a host only at its birth (`hcloud_server.web` ignores `user_data` changes),
     so the connector moves to another host before web-2 retires.

   Other resources (the load balancer pool's origins and the Better Stack queries that count
   `var.web_hosts`, for two) change in place. Any other destroy or replace: stop, and do not merge.

   **After the merge, in a maintenance window, replace the Inngest host** on the operator's go,
   through the dispatch `inngest-server.md` describes (its strict-SSL and inherited-`done`
   preflights, then `cutover-inngest.yml -f op=resume`, then its post-replace checks):

   ```bash
   gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=inngest-host-replace -f confirm=REPLACE-INNGEST-HOST -f reason='retire web-<N>: web_host_private_ips'
   ```

   Then run the same plan on `main`. Expect the same lines without `hcloud_server.inngest`.

   <!-- lint-infra-ignore start -->
   No workflow target can run this apply (see above), so the operator runs `terraform apply` in
   their own terminal, checks the same lines in the plan it prints, and types `yes`.
   <!-- lint-infra-ignore end -->

   Between this destroy and the roster drop of step 5, web-N writes no done row, so nothing
   finalizes on any host. Keep that window short.
3. **Confirm the volume is gone** (agent; read-only, no SSH). Terraform state holds none of the
   host's server, volume or attachment; expect `none-in-state`:

   ```bash
   doppler run -p soleur -c prd_terraform -- bash -c 'set -euo pipefail; cd apps/web-platform/infra; terraform init -input=false -lockfile=readonly >/dev/null; a=$(terraform state list); [ -n "$a" ] || { echo state-empty-or-unread; exit 2; }; grep -E "^hcloud_(server\.web|volume\.workspaces|volume_attachment\.workspaces)\[\"web-<N>\"\]$" <<<"$a" || echo none-in-state'
   ```

   The Hetzner project holds no volume of that name; expect `volumes=0` (any other output, or
   none, is not a confirmation):

   ```bash
   doppler run -p soleur -c prd_terraform --only-secrets HCLOUD_TOKEN_READONLY --no-exit-on-missing-only-secrets -- sh -c '[ -n "$HCLOUD_TOKEN_READONLY" ] || { echo missing-token; exit 3; }; printf "header = \"Authorization: Bearer %s\"\n" "$HCLOUD_TOKEN_READONLY" | curl --disable --noproxy "*" -sS -f --config - --max-time 30 "https://api.hetzner.cloud/v1/volumes?name=soleur-web-platform-data-web-<N>" | jq -r "if (.volumes | type) == \"array\" then \"volumes=\(.volumes | length)\" else \"read-failed\" end"'
   ```

   A detached volume, or one removed from state with `terraform state rm`, fails the second read.
4. **File the destruction record** (ADR-338 item 4): a new file under `knowledge-base/legal/audits/`
   in the shape of `workspaces-plaintext-destruction-record.md`, holding the step 1 read, the
   plan's destroy lines, the apply's time and the two step 3 reads.

   **Until steps 2 to 4 hold, keep the key on the roster.** Open requests then stay open (the
   20-day escalation names the host in `missing_hosts`) rather than finalize closing them with a
   copy left behind. The pooling gate stays shut meanwhile: once `var.web_hosts` lacks the key,
   Condition A of `apps/web-platform/infra/lb-weight-gate.sh` refuses every pooling flip with
   `A_roster_key_not_web_host`. The exit is to finish steps 2 to 4 (a follow-up PR that lifts
   `prevent_destroy` if the first one did not, the full-scope apply, the two reads and the record),
   then step 5.
5. **Remove its key from the Doppler `prd` `SOLEUR_HOST_ROSTER`** (an operator-gated production
   write), then redeploy the remaining hosts on the operator's go
   (`gh workflow run web-platform-release.yml -f bump_type=patch`). Condition A (it runs only when
   web-2 is being pooled) requires every `SOLEUR_HOST_ROSTER` key to be a committed `var.web_hosts`
   key, so it reopens once the roster matches.

   First read both sides (agent; read-only). The roster is a JSON object of host key to private IP
   and still holds `web-<N>`; the second command prints the committed `var.web_hosts` keys on
   `main` (the same block `lb-weight-gate-with-marker.sh` reads), which lack it:

   ```bash
   doppler secrets get SOLEUR_HOST_ROSTER -p soleur -c prd --plain | jq -c .
   git fetch -q origin main && git show origin/main:apps/web-platform/infra/variables.tf \
     | awk '/^variable "web_hosts" \{/ { v = 1 } v && /^  default = \{/ { d = 1; next } d && /^  \}/ { exit } d' \
     | sed -nE 's/^[[:space:]]*"([a-z][a-z0-9-]*)"[[:space:]]*=.*/\1/p' | jq -Rsc 'split("\n") | map(select(length > 0)) | sort'
   ```

   On the operator's go, drop the one key and write the result back. The CLI prints every secret
   of the config on a set, so its stdout is discarded; an empty or non-object result writes
   nothing:

   ```bash
   new=$(doppler secrets get SOLEUR_HOST_ROSTER -p soleur -c prd --plain | jq -ce 'del(.["web-<N>"]) | select(type == "object" and length > 0)') \
     && printf '%s' "$new" | doppler secrets set SOLEUR_HOST_ROSTER -p soleur -c prd --silent > /dev/null; echo "roster set exit=$?"
   ```

   Read it back separately. Expect `roster set exit=0` above, and here the same key array the
   `var.web_hosts` read printed; the other entries keep their addresses:

   ```bash
   doppler secrets get SOLEUR_HOST_ROSTER -p soleur -c prd --plain | jq -c 'keys'
   ```

   Only then dispatch the redeploy. It also loads the new `PROXY_TLS_CERT` on every remaining host.
6. **Expect `roster_mismatch` on the remaining hosts.** Finalize refuses until 24 h after the
   retired host's `last_seen_at`. The heartbeat refreshes that time at most hourly, so the stall ends
   within 24 h of the host's last tick, and earlier when its last refresh came before its last tick.
   Done rows the retired host wrote on open requests keep its key in `mismatch_hosts` after that,
   without stopping finalize, until each such request finalizes. Confirm with the
   [status probe](#status-probe) and the [retained counts](#retained-counts) `open` count.
7. **Optional: end the stall early** by deleting the retired host's row. This is a production write:
   run it only on the operator's explicit go in this session, and only after step 3 confirmed the
   destroy. The connection string is the migration runner's own (`DATABASE_URL_POOLER`), whose
   role owns the table, so RLS does not hide the row. Replace `<N>` and expect `DELETE 1`:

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
     workspace. A blocking request whose owner rows still exist (an abandoned deletion: the account
     was never deleted) is never marked retained, because the mark needs the owner's rows gone.
     Count both kinds with [Blocking requests](#blocking-requests).
   - `196.down.sql` refuses while 197 is applied, and while any retained row exists. Retained rows are
     kept until the co-member erasure follow-up (#13418) erases those workspaces, so one co-member
     deletion since the merge blocks it.
   - `195.down.sql` refuses while 196 is applied, and while any request row exists. Its message:
     "Refusing to drop workspace_tree_erasure_requests: it holds open erasure requests. Re-land the
     code, or clear abandoned deletions (runbook: Blocking requests). Nothing finalizes while it is
     reverted." A request whose owner rows are gone blocks it until the code re-lands. An abandoned
     deletion with no co-member (the owner's rows still exist) blocks it too, and no finalize ever
     closes one: [Blocking requests](#blocking-requests) counts and clears those. Clear them before
     `196.down.sql`, while the `retained_reason` column still exists.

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

   Then run the drift probe and wait for it. Expect its log to print
   `No dev-vs-main migration drift detected.`; a row still listed under "Missing-on-main" is a
   down that refused (or did not run) on dev:

   ```bash
   t0=$(date -u +%Y-%m-%dT%H:%M:%SZ)
   gh workflow run scheduled-dev-migration-drift.yml --ref main
   run=""
   for _ in $(seq 1 24); do
     run=$(gh run list --workflow scheduled-dev-migration-drift.yml --event workflow_dispatch --limit 10 --json databaseId,createdAt \
       | jq -r --arg t0 "$t0" '[.[] | select(.createdAt >= $t0)] | sort_by(.createdAt) | .[0].databaseId // empty')
     [ -n "$run" ] && break
     sleep 5
   done
   if [ -n "$run" ]; then
     gh run watch "$run" --exit-status; gh run view "$run" --log | grep -F -e 'No dev-vs-main migration drift detected.' -e 'Missing-on-main'
   else
     echo "no workflow_dispatch run created since $t0"
   fi
   ```

   The time is taken before the dispatch, and only a `workflow_dispatch` run created at or after it
   is watched, so a scheduled run or the previous dispatch is never read as this one.

### Blocking requests

Two kinds of request hold the down files back: one with a co-member blocks `197.down.sql`, and an
abandoned deletion with no co-member blocks `195.down.sql`. When the schema must go, count both
before the first down runs.

**Co-member requests (197).** Counts of the non-retained requests that hold `197.down.sql` back,
split by whether the owner's user rows are gone (no workspace id). The check uses `workspace_tree_erasure_user_rows_gone`,
which only `service_role` and the table owner can run, so it goes through `psql` in a read-only
transaction rather than `ro_query`. Run it while 197 is still applied:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "BEGIN TRANSACTION READ ONLY" -c "$0" -c "COMMIT"' "SELECT public.workspace_tree_erasure_user_rows_gone(r.workspace_id) AS owner_rows_gone, count(*) AS blocking FROM public.workspace_tree_erasure_requests r WHERE r.retained_reason IS NULL AND EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id AND m.user_id <> r.workspace_id) GROUP BY 1 ORDER BY 1"
```

- `owner_rows_gone = t`: a member joined after the owner's deletion. Wait until the member leaves,
  or re-land the code (its finalize marks the request retained).
- `owner_rows_gone = f`: an abandoned deletion. The account still exists, no host reaps its
  workspace (owner-gone is false), and no finalize will ever mark it, so only removing the row
  clears it. That is a production write: run it only on the operator's explicit go in this session,
  and record the count on the revert-period issue. The guard repeats every condition, so it cannot
  touch a request whose owner is gone or one that is retained. Expect `DELETE <n>`, with `<n>` the
  `blocking` count of the `f` row:

  ```bash
  doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public.workspace_tree_erasure_requests r WHERE NOT public.workspace_tree_erasure_user_rows_gone(r.workspace_id) AND r.retained_reason IS NULL AND EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id AND m.user_id <> r.workspace_id)"
  ```

**Abandoned deletions with no co-member (195).** A non-retained request whose owner still has a row
in `auth.users` or `public.users`, in a workspace with no co-member row: the account was never
deleted, so no host reaps the workspace and no finalize closes the request, and it makes
`195.down.sql` refuse with "Refusing to drop workspace_tree_erasure_requests: it holds open erasure
requests. Re-land the code, or clear abandoned deletions (runbook: Blocking requests). Nothing
finalizes while it is reverted." The checks are written inline with `EXISTS`, because
`197.down.sql` drops `workspace_tree_erasure_user_rows_gone`; they run before or after
`197.down.sql`, but before `196.down.sql`, which drops `retained_reason` (once 196 is reverted
every row is non-retained, so drop the `r.retained_reason IS NULL AND` conjunct from both
commands). Count first:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "BEGIN TRANSACTION READ ONLY" -c "$0" -c "COMMIT"' "SELECT count(*) AS abandoned FROM public.workspace_tree_erasure_requests r WHERE r.retained_reason IS NULL AND NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id AND m.user_id <> r.workspace_id) AND (EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id) OR EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id))"
```

Removing them is a production write: run it only on the operator's explicit go in this session,
and record the count on the revert-period issue. The guard repeats every condition, so it cannot
touch a request whose owner rows are gone, one with a co-member, or one that is retained. Expect
`DELETE <n>`, with `<n>` the `abandoned` count:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public.workspace_tree_erasure_requests r WHERE r.retained_reason IS NULL AND NOT EXISTS (SELECT 1 FROM public.workspace_members m WHERE m.workspace_id = r.workspace_id AND m.user_id <> r.workspace_id) AND (EXISTS (SELECT 1 FROM auth.users u WHERE u.id = r.workspace_id) OR EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = r.workspace_id))"
```

A request whose owner rows are gone and that has no co-member blocks `195.down.sql` until the code
re-lands and its hosts reap and finalize it; never delete one by hand, because it is the only record
of an erasure still owed on a peer host.
