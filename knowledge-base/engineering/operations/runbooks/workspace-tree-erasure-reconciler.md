# Runbook: workspace-tree erasure reconciler (#13364)

Account deletion erases the deleted user's workspace tree, its move-aside siblings and the agent
session transcripts on the host that handles the request. Every other web host learns of the
deletion from the ledger of migrations 195 and 196, and its reconciler reaps the same artefacts
there. Design and rulings: ADR-338. Legal record: Art. 30 register PA-39.

None of these steps needs SSH. The reads (status probe, retained counts, Sentry) run from an agent
shell. Two kinds of write do not:

- creating and flipping the pause flag needs a person to type `yes` in their own terminal
  ([Emergency stop](#emergency-stop));
- a down migration is a production schema write that runs only on the operator's explicit go
  ([Rollback](#rollback)).

## Quick reference

| Concern | Procedure |
|---|---|
| Is every host's reconciler ticking? | [Status probe](#status-probe) |
| Stop all reaping now | [Emergency stop](#emergency-stop) |
| An `art17-workspace-tree-erasure-incomplete` email | [Sentry kinds](#sentry-kinds) |
| How many deletions kept a shared workspace? | [Retained counts](#retained-counts) |
| Rolling the migrations back | [Rollback](#rollback) |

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

| Verdict | Exit | Meaning | Next action |
|---|---|---|---|
| `RECONCILER_OK open= failed= oldest_open_age_s=` | 0 | every host is `root=ok paused=0` with no `reasons=` | none |
| `RECONCILER_STALE missing=` | 1 | a host wrote no tick line in the window (or none on `--build`) | check that host's deploy in `web-platform-release.yml`. Three other causes look the same: the host cannot reach Better Stack; `--build` was given a short sha; or the host cannot prove its identity and has no valid `SOLEUR_HOST_KEY`, so its line says `host=unverified` (the `identity-unverified` Sentry event names it) |
| `RECONCILER_PAUSED hosts= [reasons=]` | 3 | the tick did nothing (`root=skipped`): the pause flag is on, or Flagsmith has not answered since boot (`reasons=flag_unavailable`) | [Emergency stop](#emergency-stop). For `flag_unavailable`, check Flagsmith reachability; the host resumes on the first answer. While paused, DPD 10.3(k) is not true, so record the time spent paused |
| `RECONCILER_ROOT_UNVERIFIED hosts= reasons=` | 4 | the host cannot prove its workspace root is the real volume | read `reasons=` against [Root-proof reasons](#root-proof-reasons). The host works on nothing and writes no done row, so nothing finalizes fleet-wide until it clears |
| `RECONCILER_DEGRADED hosts= reasons=` | 5 | a tick hit a failure, a roster fault or an unverified identity | look each reason word up in [Reasons and Sentry kinds](#reasons-and-sentry-kinds) |

Exit 2 is a usage error. Exit 6 means the query failed, which is not a verdict.

### Reasons and Sentry kinds

Each `reasons=` word on a tick line, and the Sentry `kind` that carries its detail:

| `reasons=` word | Sentry kind | Meaning |
|---|---|---|
| `rpc_error`, `service_unavailable`, `reap_failed`, `mark_done_failed`, `proof_error` | `tick-failed` (the `reason` tag repeats the word) | a whole-tick or per-row failure; `extra.cause` holds the RPC name and SQLSTATE. `proof_error` is a failed `owner_gone` read for one request |
| `table_absent` | `table-absent` | migrations 195 and 196 are not applied on this database |
| `roster_invalid` | `roster-empty` | `SOLEUR_HOST_ROSTER` is empty or holds a key that is not `web-N`; finalize finalizes nothing (done rows are still written) |
| `roster_mismatch` | `roster-mismatch` | a host outside the roster wrote a done row in the last 24 h (`workspace_tree_erasure_hosts.last_seen_at`); finalize finalizes nothing until that host is back on the roster or 24 h pass |
| `identity_unverified` | `identity-unverified` | the host could not prove which roster key it is; the line carries the key it claims (`SOLEUR_HOST_KEY`) and it works on nothing |
| `flag_unavailable` | none (the flag reader's own `feature-flags` warning) | see `RECONCILER_PAUSED` |
| any root-proof word below | `root-unverified` (hourly per reason) | see [Root-proof reasons](#root-proof-reasons) |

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

Creating the flag is a **pre-merge** step. Until the feature exists in Flagsmith there is nothing to
flip, so the emergency stop would not exist on the day the reconciler starts reaping.

Both scripts refuse to write without a person: the write waits for a typed `yes` (ADR-249), and with
no TTY on stdin it exits `64` with `SOLEUR_BOOTSTRAP_INPUT_REQUIRED` before fetching any credential.
Exit `64` is a refusal, never a success. So:

1. **Agent:** run the preview, which needs no TTY and writes nothing.

   ```bash
   bash plugins/soleur/skills/flag-create/scripts/create.sh workspace-tree-erasure-reconciler-paused --flagsmith-only --dry-run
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

## Sentry kinds

Every event uses `op=workspace-tree-erasure` and carries a `kind` tag. Filter on both. Events carry
at most an 8-hex peppered prefix of the workspace id, never the id itself.

| kind | Meaning |
|---|---|
| `escalation-20d`, `escalation-28d` | an owner-gone request is still open after 20 or 28 days (the Art. 12(3) clock) |
| `tick-failed` | a whole-tick or per-row failure; the `reason` tag is one of `rpc_error`, `service_unavailable`, `reap_failed`, `mark_done_failed`, `proof_error`, and `extra.cause` holds the RPC name and SQLSTATE |
| `root-unverified` | see [Root-proof reasons](#root-proof-reasons) (hourly per reason) |
| `roster-empty`, `roster-mismatch` | see `roster_invalid` and `roster_mismatch` in [Reasons and Sentry kinds](#reasons-and-sentry-kinds) |
| `identity-unverified` | the host could not prove which roster key it is (once per process; the deploy canary is exempt and only prints a stdout line) |
| `ledger-write-failed`, `membership-read-failed` | account deletion refused. `membership-read-failed` carries `extra.phase`: `pre-delete` (nothing deleted) or `pre-reap` (the re-read right before the local reap failed: sessions and export jobs were aborted, nothing was deleted, and the account still exists, so the open request row is followed by `request-stale-owner` after 24 h unless the user retries) |
| `request-stale-owner` | a request row's owner still exists after 24 h (an aborted deletion) |
| `table-absent` | the migrations are not applied on this database |
| `pepper-unset` | the HMAC pepper is missing, so id prefixes cannot be correlated |

## Retained counts

A deletion whose workspace still has another member is an expected outcome (CLO ruling,
2026-12-02): the tree, store copy, transcripts and logo are kept, and the request is recorded with
`retained_reason = 'workspace_has_members'`. Account-delete checks membership twice, at the start
and again right before its own reap, so a member who joined during the deletion is honoured too
(`phase=pre-reap`). Since migration 196 the reconciler and the orphan sweep also treat any workspace
with a `workspace_members` row as not owner-gone. No Sentry event is sent for it.

Per event, from Better Stack (one plain stdout line,
`workspace_tree_erasure_retained kind=retained-members-remain workspace_hash_prefix=<8 hex> phase=<pre-delete|pre-reap>`):

```bash
doppler run -p soleur -c prd_terraform -- scripts/betterstack-query.sh --since 30d --grep 'retained-members-remain'
```

The total, from the database. The ledger tables have no service-role or data-API grant, so the
count goes through the Supabase Management API's read-only endpoint (role
`supabase_read_only_user`). It accepts 200 or 201. If the endpoint answers 404 or 405 (it is in
Beta), use the general `/database/query` endpoint in
[supabase-migrations.md](supabase-migrations.md#2-management-api-detailed) with the same query.

```bash
doppler run -p soleur -c prd -- bash -c '
ref=$(printf %s "$SUPABASE_URL" | sed -E "s|https://([^.]+)\.supabase\.co.*|\1|")
curl -sS "https://api.supabase.com/v1/projects/$ref/database/query/read-only" \
  -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json" \
  -d "{\"query\": \"select count(*) filter (where retained_reason is not null) as retained, count(*) filter (where retained_reason is null) as open from public.workspace_tree_erasure_requests\"}"'
```

## Rollback

Leaving the schema in place is the default, because it is inert under the old code. Migrations 195
and 196 ship in the same PR as the code, so a revert removes the reconciler and both down files
from `main`.

1. **Export the open counts first** (agent; read-only). Run the [retained counts](#retained-counts)
   query, then the same call with
   `select month, bucket, count from public.workspace_tree_erasure_counts order by month, bucket`.
   Keep both outputs in the incident record. The counter is the only Art. 12(3) timeliness
   evidence.
2. **Revert the code** and wait for the release. `curl -s https://app.soleur.ai/health | jq -r .build_sha`
   should print the revert commit, and the status probe should print `RECONCILER_STALE` for every
   host, because no reconciler runs any more.
3. **Stop here unless the schema must go.** Do not run a down migration while the new code serves:
   with the tables gone, every account deletion fails closed.
4. **Down migrations: operator-authorized production write.** No SSH is needed. It runs with `psql`
   against the Doppler `prd` database URL, and only after the operator says go in this session.
   The down files are no longer on `main`, so take them from the PR's merge commit. Run 196 first:
   `195_*.down.sql` refuses while 196 is applied.

   ```bash
   git show <merge-sha>:apps/web-platform/supabase/migrations/196_workspace_tree_erasure_retained_and_paging.down.sql > 196.down.sql
   git show <merge-sha>:apps/web-platform/supabase/migrations/195_workspace_tree_erasure_ledger.down.sql > 195.down.sql
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -f 196.down.sql'
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -f 195.down.sql'
   ```

   - `196.down.sql` refuses while any retained row exists. Dropping `retained_reason` would turn
     every kept workspace into an ordinary open request. It also drops `workspace_tree_erasure_hosts`.
   - `195.down.sql` refuses while any request is open. It also refuses while the monthly counter
     holds rows, unless the export of step 1 is done and the session sets
     `PGOPTIONS='-c app.workspace_tree_erasure_counts_drop_ok=on'`.
   - A refusal exits non-zero and changes nothing.

5. **Delete the tracking rows**, or `run-migrations.sh --verify` reports drift against the files
   that are no longer on disk:

   ```bash
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -v ON_ERROR_STOP=1 -c "DELETE FROM public._schema_migrations WHERE filename IN ('"'"'195_workspace_tree_erasure_ledger.sql'"'"', '"'"'196_workspace_tree_erasure_retained_and_paging.sql'"'"')"'
   ```
