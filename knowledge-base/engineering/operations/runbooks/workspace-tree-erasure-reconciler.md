# Runbook: workspace-tree erasure reconciler (#13364)

Account deletion erases the deleted user's workspace tree, its move-aside siblings and the agent
session transcripts on the host that handles the request. Every other web host learns of the
deletion from the ledger of migrations 195, 196 and 197, and its reconciler reaps the same artefacts
there. Design and rulings: ADR-338. Legal record: Art. 30 register PA-39.

None of these steps needs SSH. The reads (status probe, retained counts, Sentry) run from an agent
shell. Three kinds of write do not:

- creating and flipping the pause flag needs a person to type `yes` in their own terminal
  ([Emergency stop](#emergency-stop));
- a redeploy (the stop during a Flagsmith outage, and the D28 cure during a revert) runs only on the
  operator's go;
- a down migration, and deleting a retired host's heartbeat row, are production database writes that
  run only on the operator's explicit go ([Rollback](#rollback), [Retiring a web host](#retiring-a-web-host)).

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
never hides a degraded one. Precedence: STALE, then ROOT_UNVERIFIED, then PAUSED, then DEGRADED.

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
| `retained_late_member` | `request-retained-late-member` (hourly; `extra.retained` is the count) | finalize marked at least one request retained (`workspace_has_members`): the owner's user rows are gone and a member joined after account-delete's last membership read. Expected, not a fault: the workspace is kept for that member, like a deletion that found members at the start, and the request now counts in [Retained counts](#retained-counts). The word is on the tick that marked it only. No action beyond the record |
| `identity_unverified` | `identity-unverified` | the host could not prove which roster key it is, or its verified key is not `web-N` (a key such as `hetzner-3`). It works on nothing. Its line carries the key it claims in `SOLEUR_HOST_KEY` when that is `web-N`, otherwise `host=unverified` (read as STALE). A production web run that claims a `web-N` key still sends the heartbeat under that key (a heartbeat can only make finalize refuse, never cause a reap), so its line can also carry `service_unavailable`, `heartbeat_absent` or `heartbeat_failed` |
| `escalation_20d`, `escalation_28d` | `escalation-20d`, `escalation-28d` | an owner-gone request is still open after 20 or 28 days (only the higher word is set). The word is on every tick while the condition holds, even when the Sentry event is throttled. The event's `missing_hosts` tag names the roster hosts with no done row |
| `stale_owner` | `request-stale-owner` | a request older than 24 h is not owner-gone; see `request-stale-owner` in [Sentry kinds](#sentry-kinds) for the causes. On every tick while it holds |
| `flag_unavailable` | none (the flag reader's own `feature-flags` warning) | see `RECONCILER_PAUSED` |
| `root_skipped` | none | written by the probe, not by a host: an unpaused line with `root=skipped` and no `reasons=`. This build never writes one (every skipped path adds a word), so the line came from another build: check that host's build with `--build` |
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
| `ledger-write-failed`, `membership-read-failed` | account deletion refused. `membership-read-failed` carries `extra.phase` and `extra.cause`; see below |
| `request-stale-owner` | a request older than 24 h is still not owner-gone. The message names both causes ("live user rows: an aborted delete cascade; or a member row awaiting finalize's retain mark"); tell them apart with the [stale-owner query](#stale-owner-query) |
| `request-retained-late-member` | finalize marked a request retained because a member joined after account-delete's last membership read (hourly; `extra.retained` is the count, no id). See `retained_late_member` in [Reasons and Sentry kinds](#reasons-and-sentry-kinds) |
| `table-absent` | migration 195 or 196 is not applied on this database (197 alone missing shows as `heartbeat_absent`; see `table_absent` above) |
| `pepper-unset` | the HMAC pepper is missing, so id prefixes cannot be correlated |

`membership-read-failed`, by `extra.phase`:

- `pre-delete`: the first membership read failed (`extra.cause` is `rpc_error` with `extra.pgCode`,
  `malformed` or `threw`). Nothing was deleted.
- `pre-reap`: the one call right before the reap point failed. It revokes the workspace's pending
  invitations and reads its members in one transaction (`revoke_invitations_and_read_members`,
  migration 197), on both the solo and the kept-workspace path. A database error rolls the revoke
  back, so the invitations stay pending; after `revoke_read_malformed` or `revoke_read_threw` the call
  may have committed, so they may already be revoked. The user's sessions and export jobs were
  aborted, nothing was deleted or reaped, and the account still exists. The open request row is followed by
  `request-stale-owner` after 24 h unless the user retries. `extra.cause`:
  - `revoke_read_absent`: the function is missing, so migration 197 is not applied;
  - `revoke_read_rpc_error` (with `extra.pgCode`): the call returned a database error;
  - `revoke_read_malformed`: the call answered without a revoked count and a member list;
  - `revoke_read_threw`: the call threw (for example a network failure).

`request-stale-owner` causes:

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

## Retained counts

A deletion whose workspace still has another member is an expected outcome (CLO ruling,
2026-12-02): the tree, store copy, transcripts and logo are kept, and the request is recorded with
`retained_reason = 'workspace_has_members'`. Account-delete checks membership at the start. Then,
on the solo and the kept-workspace path alike, right before the reap point, one call revokes the
workspace's pending invitations and reads membership again (migration 197). An invitation accepted
before the revoke shows in that read (`phase=pre-reap`); a later accept of a revoked invitation is
refused. Since migration 197 the reconciler and the orphan sweep also treat any workspace with a
`workspace_members` row as not owner-gone, and finalize marks retained a request whose owner rows are
gone while a member row exists. Account-delete sends no Sentry event for a retained deletion; a
finalize retain mark sends `request-retained-late-member` (hourly, a count only).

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
and Terraform steps of a retirement are their own. Finalize refuses while a host outside its roster
ran a tick in the last 24 h (`workspace_tree_erasure_hosts.last_seen_at`), and nothing deletes that
row on its own. Order matters:

1. **Destroy the host first**, through its Terraform root on the operator's go (no SSH). If the
   roster drops the host while it still runs, its heartbeat keeps finalize refusing on every other
   host (`roster_mismatch`). If the host is destroyed while the roster still names it, no request
   gets its done row, nothing finalizes, and the 20-day escalation follows.
2. **Remove its key from the Doppler `prd` `SOLEUR_HOST_ROSTER`** (an operator-gated production
   write) and redeploy the remaining hosts on the operator's go
   (`gh workflow run web-platform-release.yml -f bump_type=patch`).
3. **Expect `roster_mismatch` on the remaining hosts.** Finalize refuses until 24 h after the
   retired host's `last_seen_at`. The heartbeat refreshes that time at most hourly, so the stall ends
   within 24 h of the host's last tick, and earlier when its last refresh came before its last tick.
   Done rows the retired host wrote on open requests keep its key in `mismatch_hosts` after that,
   without stopping finalize, until each such request finalizes. Confirm with the
   [status probe](#status-probe) and the [retained counts](#retained-counts) `open` count.
4. **Optional: end the stall early** by deleting the retired host's row. This is a production write:
   run it only on the operator's explicit go in this session, and only after the destroy of step 1
   is confirmed in Terraform state. A host that still runs puts its row back on its next tick, so a
   premature delete leaves at most one 5-minute tick in which finalize does not see it. The
   connection string is the migration runner's own (`DATABASE_URL_POOLER`), whose role owns the
   table, so RLS does not hide the row. Replace `<N>` and expect `DELETE 1`:

   ```bash
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public.workspace_tree_erasure_hosts WHERE host_key = 'web-<N>' RETURNING host_key"
   ```

## Rollback

Leaving the schema in place is the default, because it is inert under the old code. Migrations 195,
196 and 197 ship in the same PR as the code, so a revert removes the reconciler, the status probe and
all three down files from `main`.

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
     `workspace_members` row of a user other than the deleted owner). After the revert nothing
     finalizes, so nothing marks such a request retained: it blocks until that member leaves.
   - `196.down.sql` refuses while 197 is applied, and while any retained row exists. Retained rows are
     kept until the co-member erasure follow-up (#13418) erases those workspaces, so one co-member
     deletion since the merge blocks it.
   - `195.down.sql` refuses while 196 is applied, and while any request row exists. After the revert
     nothing finalizes, so a request still open at the revert blocks it for good.

   If any of them holds, the schema from that migration down stays: re-land the code instead.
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
   `run-migrations.sh --verify` reports drift against files that are no longer on disk. There are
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
