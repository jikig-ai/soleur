# Runbook: workspace-tree erasure reconciler (#13364)

Account deletion erases the deleted user's workspace tree, its move-aside siblings and the agent
session transcripts on the host that handles the request. Every other web host learns of the
deletion from the ledger of migrations 195 and 196, and its reconciler reaps the same artefacts
there. Design and rulings: ADR-338. Legal record: Art. 30 register PA-39.

None of these steps needs SSH. The reads (status probe, retained counts, Sentry) run from an agent
shell. Three kinds of write do not:

- creating and flipping the pause flag needs a person to type `yes` in their own terminal
  ([Emergency stop](#emergency-stop));
- a redeploy (the stop during a Flagsmith outage, and the D28 cure during a revert) runs only on the
  operator's go;
- a down migration is a production schema write that runs only on the operator's explicit go
  ([Rollback](#rollback)).

## Quick reference

| Concern | Procedure |
|---|---|
| Is every host's reconciler ticking? | [Status probe](#status-probe) |
| Stop all reaping now | [Emergency stop](#emergency-stop) |
| An `art17-workspace-tree-erasure-incomplete` email | [Sentry kinds](#sentry-kinds) |
| How many deletions kept a shared workspace? | [Retained counts](#retained-counts) |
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
| `RECONCILER_DEGRADED hosts= reasons=` | 5 | a tick hit a failure, a roster fault, an unverified identity, or an open request past 20 days or stale-owner | look each reason word up in [Reasons and Sentry kinds](#reasons-and-sentry-kinds) |

Exit 2 is a usage error. Exit 6 means the query failed, which is not a verdict.

### Reasons and Sentry kinds

Each `reasons=` word on a tick line, and the Sentry `kind` that carries its detail:

| `reasons=` word | Sentry kind | Meaning |
|---|---|---|
| `rpc_error`, `service_unavailable`, `reap_failed`, `mark_done_failed`, `proof_error` | `tick-failed` (the `reason` tag repeats the word) | a whole-tick or per-row failure. `extra.cause` depends on the reason: see [`tick-failed` causes](#tick-failed-causes). `proof_error` is a failed `owner_gone` read for one request. `service_unavailable` means no database client: the tick sends no heartbeat, proves no root and prints `root=skipped` |
| `heartbeat_failed` | none | the heartbeat (`touch_workspace_tree_erasure_host`) failed; the tick goes on. This host's `workspace_tree_erasure_hosts.last_seen_at` is not refreshed (it moves at most hourly anyway), so 24 h after the last success the finalize guard of a host whose roster lacks this one stops seeing it |
| `table_absent` | `table-absent` | migrations 195 and 196 are not applied on this database |
| `roster_invalid` | `roster-empty` | `SOLEUR_HOST_ROSTER` is empty or holds a key that is not `web-N`; finalize is not called, so nothing is finalized (done rows are still written) |
| `roster_mismatch` | `roster-mismatch` | a host outside the roster ran a tick (its heartbeat, refreshed at most hourly) or wrote a done row in the last 24 h (`workspace_tree_erasure_hosts.last_seen_at`); finalize finalizes nothing until that host is back on the roster or 24 h pass after its last heartbeat |
| `identity_unverified` | `identity-unverified` | the host could not prove which roster key it is, or its verified key is not `web-N` (a key such as `hetzner-3`). It works on nothing and sends no heartbeat. Its line carries the key it claims in `SOLEUR_HOST_KEY` when that is `web-N`, otherwise `host=unverified` (read as STALE) |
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
during a pause (their `last_reason` tag is `paused`, or `flag_unavailable,paused`).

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
| `tick-failed` | a whole-tick or per-row failure; the `reason` tag is one of `rpc_error`, `service_unavailable`, `reap_failed`, `mark_done_failed`, `proof_error`. `extra.cause` per reason: [`tick-failed` causes](#tick-failed-causes) |
| `root-unverified` | see [Root-proof reasons](#root-proof-reasons) (hourly per reason) |
| `roster-empty`, `roster-mismatch` | see `roster_invalid` and `roster_mismatch` in [Reasons and Sentry kinds](#reasons-and-sentry-kinds). The `roster-mismatch` message is "a host outside the roster is running ticks or wrote a done row"; its `mismatch_hosts` tag names them |
| `identity-unverified` | the host could not prove which roster key it is, or its verified key is not `web-N` (once per process). Only a production web run (`NODE_ENV=production` and `SOLEUR_PROXY_BIND=0.0.0.0`) sends it; the deploy canary and dev print one stdout line instead |
| `ledger-write-failed`, `membership-read-failed` | account deletion refused. `membership-read-failed` carries `extra.phase` and `extra.cause`; see below |
| `request-stale-owner` | a request older than 24 h is still not owner-gone. Two causes; tell them apart with the [stale-owner query](#stale-owner-query) |
| `table-absent` | the migrations are not applied on this database |
| `pepper-unset` | the HMAC pepper is missing, so id prefixes cannot be correlated |

`membership-read-failed`, by `extra.phase`:

- `pre-delete`: the first membership read failed. Nothing was deleted.
- `pre-reap`: the step right before the local reap failed. Sessions and export jobs were aborted,
  nothing was deleted or reaped, and the account still exists. The open request row is followed by
  `request-stale-owner` after 24 h unless the user retries. `extra.cause` says which step:
  - `invitation_revoke_rpc_error` (with `extra.pgCode`), `invitation_revoke_threw` or
    `invitation_revoke_absent`: revoking the workspace's pending invitations failed;
  - any other word: the membership re-read failed. The pending invitations of that workspace were
    already revoked by then.

`request-stale-owner` causes:

- **The owner's user rows still exist.** The deletion did not finish (an aborted cascade, or a
  `membership-read-failed` with `phase=pre-reap`). The account is still live. The warning stops once
  a deletion of that account completes.
- **The owner's user rows are gone but a `workspace_members` row exists.** A member joined after
  account-delete's last membership read (through an invitation created after it). Finalize marks such
  a request retained (`workspace_has_members`) on the next tick of any host that is not paused and has
  a valid roster, and the warning stops. If it persists, the probe shows why finalize does not run
  (every host `PAUSED`, or `roster_invalid`, or `rpc_error`).

### Stale-owner query

Counts only, no workspace id. It uses the `ro_query` wrapper defined in
[Retained counts](#retained-counts), and the same `reader_bypasses_rls` rule applies:

```bash
ro_query "select (select rolbypassrls from pg_roles where rolname = current_user) as reader_bypasses_rls,
       (exists (select 1 from auth.users u where u.id = r.workspace_id)
        or exists (select 1 from public.users pu where pu.id = r.workspace_id)) as owner_rows_present,
       exists (select 1 from public.workspace_members m where m.workspace_id = r.workspace_id) as member_row_present,
       count(*) as requests, max(now() - r.requested_at) as oldest
  from public.workspace_tree_erasure_requests r
 where r.retained_reason is null and r.requested_at < now() - interval '24 hours'
 group by 2, 3"
```

`owner_rows_present = true` is the first cause, `owner_rows_present = false` with
`member_row_present = true` the second.

## Retained counts

A deletion whose workspace still has another member is an expected outcome (CLO ruling,
2026-12-02): the tree, store copy, transcripts and logo are kept, and the request is recorded with
`retained_reason = 'workspace_has_members'`. Account-delete checks membership at the start. When the
workspace is solo, it revokes the workspace's pending invitations and reads membership again right
before its own reap. An invitation accepted before the revoke shows in that read (`phase=pre-reap`);
one accepted after is refused. Since migration 196 the reconciler and the orphan sweep also treat any
workspace with a `workspace_members` row as not owner-gone, and finalize marks retained a request
whose owner rows are gone while a member row exists. No Sentry event is sent for any of these.

Per event, from Better Stack (one plain stdout line,
`workspace_tree_erasure_retained kind=retained-members-remain workspace_hash_prefix=<8 hex> phase=<pre-delete|pre-reap>`).
A request that finalize marks retained writes no such line; only the database total below counts it.

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d --grep 'retained-members-remain'
```

The total, from the database. The ledger tables have no service-role or data-API grant, so the
count goes through the Supabase Management API's read-only endpoint (role
`supabase_read_only_user`). It accepts 200 or 201. If the endpoint answers 404 or 405 (it is in
Beta), use the general `/database/query` endpoint in
[supabase-migrations.md](supabase-migrations.md#2-management-api-detailed) with the same query.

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

## Rollback

Leaving the schema in place is the default, because it is inert under the old code. Migrations 195
and 196 ship in the same PR as the code, so a revert removes the reconciler, the status probe and both
down files from `main`.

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
   with the tables gone, every account deletion fails closed. In practice the down files can rarely
   complete, and each refusal is correct:
   - `196.down.sql` refuses while any retained row exists. Retained rows are kept until the
     co-member erasure follow-up (#13418) erases those workspaces, so one co-member deletion since the
     merge blocks it. It also refuses while any open request has a co-member row.
   - `195.down.sql` refuses while any request row exists. After the revert nothing finalizes, so a
     request still open at the revert blocks it for good.

   If either holds, the schema stays: re-land the code instead.
4. **Down migrations: operator-authorized production write.** No SSH is needed. It runs with `psql`
   against the Doppler `prd` database, and only after the operator says go in this session. Use the
   session-mode pooler (`:5432`): the Doppler URL is the transaction-mode pooler (`:6543`), which
   does not promise one backend per client session, and the counter override below is a session
   setting. The down files are no longer on `main`, so take them from the PR's merge commit. Run 196
   first: `195.down.sql` refuses while 196 is applied. Record each exit code: step 5 depends on it.

   ```bash
   git show <merge-sha>:apps/web-platform/supabase/migrations/196_workspace_tree_erasure_retained_and_paging.down.sql > 196.down.sql
   git show <merge-sha>:apps/web-platform/supabase/migrations/195_workspace_tree_erasure_ledger.down.sql > 195.down.sql
   doppler run -p soleur -c prd -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -f 196.down.sql'; echo "196 down exit=$?"
   doppler run -p soleur -c prd -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -f 195.down.sql'; echo "195 down exit=$?"
   ```

   - `196.down.sql` refuses while any retained row exists. Dropping `retained_reason` would turn
     every kept workspace into an ordinary open request. It also refuses while a non-retained request
     has a co-member row, because under 195 a request row alone proves owner-gone. It takes a SHARE
     lock on `workspace_members` so no member can be added during the check. It drops
     `workspace_tree_erasure_hosts` and both 196-only functions (the heartbeat and the invitation
     revoke).
   - `195.down.sql` refuses while any request row exists. It also refuses while the monthly counter
     holds rows, unless the export of step 1 is done and the same session sets the override. Set it
     inside the session, never through `PGOPTIONS`, which a pooler may not forward:

     ```bash
     doppler run -p soleur -c prd -- bash -c 'psql "${DATABASE_URL_POOLER/:6543/:5432}" -v ON_ERROR_STOP=1 -c "SET app.workspace_tree_erasure_counts_drop_ok = on" -f 195.down.sql'; echo "195 down exit=$?"
     ```

     `psql` runs `-c` and `-f` in order on one connection, so the file sees the setting.
   - A refusal exits non-zero and changes nothing.

5. **Delete the tracking row of each down file that exited 0, and only those**, or
   `run-migrations.sh --verify` reports drift against files that are no longer on disk. A row whose
   down refused stays: its tables and functions still exist, and deleting the row would make a
   re-land apply it again over live objects. A remaining row is reported as drift by `--verify`, and
   that report is true until the schema goes or the code re-lands.

   ```bash
   # 196 down exited 0:
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public._schema_migrations WHERE filename = '196_workspace_tree_erasure_retained_and_paging.sql'"
   # 195 down exited 0:
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "$0"' "DELETE FROM public._schema_migrations WHERE filename = '195_workspace_tree_erasure_ledger.sql'"
   ```
