# Migration Rollback Procedure

This document covers rollback procedures for the Supabase/PostgreSQL migration
pipeline in `apps/web-platform/`.

## Forward-Only Principle

This project uses a **forward-only** migration strategy. The migration runner
(`scripts/run-migrations.sh`) never applies a `*.down.sql` file, and the
migration-immutability gate (`scripts/lint-migration-immutability.sh`) exempts
them from its edit rules for that reason. A down file is run by hand: one file,
one transaction, with `ON_ERROR_STOP=1`.

**Why forward-only works:**

- PostgreSQL supports transactional DDL. The migration runner uses
  `--single-transaction`, so a failed migration rolls back automatically and
  leaves no partial state.

## Manual Rollback Procedure

When a successfully applied migration must be reversed:

### 1. Identify the migration to reverse

```bash
# List applied migrations
doppler run -c prd -- bash -c 'psql "$DATABASE_URL" -c \
  "SELECT filename, applied_at FROM public._schema_migrations ORDER BY applied_at DESC;"'
```

### 2. Write and test the reversal SQL

Write a reversal script that undoes the migration's changes (adapt for
columns, constraints, etc.):

```sql
DROP TABLE IF EXISTS public.my_table;
```

Test the reversal SQL against a development database first.

### 3. Apply the reversal

```bash
doppler run -c prd -- bash -c 'psql "$DATABASE_URL" --single-transaction \
  --set ON_ERROR_STOP=1 -f reversal.sql'
```

### 4. Keep the migration file and its record

For any migration already on `main`, KEEP both the file and its
`_schema_migrations` row after the reversal. The runner applies every file it
has not recorded, so a deleted row re-applies the migration on the next
release; and the migration-immutability gate forbids removing the file. To go
forward again, write a new migration at the next free ordinal.

Deleting a `_schema_migrations` row is a DEV-reset step only (re-applying an
unmerged edit on the dev database), never a production one.

### 5. Commit a corrective migration

Create a new forward migration that applies the correct schema change.
This keeps the migration history linear and auditable.

## Approval-request migrations (180, 189, 198, 199)

The approval queue (ADR-309) is `180_approval_request.sql`, extended by
`189_approval_request_credential_vend.sql`, `198_approval_request_vend_surfaces.sql`
and `199_approval_request_anonymise_count.sql`. Each has a hand-run `.down.sql`.
This section is the one place that gives their order; the down headers and
ADR-309 point here.

**Step 0: the production rollback is a flag, not a down.** Turn
`credential-broker` OFF, then `approval-queue` if the queue itself must stop.
The schema stays. The downs below exist only to revert the feature fully.

**Order.** Merge the PR that reverts the app code and deletes the matching
verify files; once its release has passed verify-migrations, hand-run the downs
in reverse order from the newest applied, stopping at the target (199, 198,
189, 180), keep every ledger row, and reload the PostgREST schema cache.

**How to run a down.** From the repo checkout, in
`apps/web-platform/supabase/migrations/`:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "${DATABASE_URL_POOLER:-$DATABASE_URL}" -v ON_ERROR_STOP=1 -f <file>.down.sql'
doppler run -p soleur -c prd -- bash ../../scripts/postgrest-reload-schema.sh
```

No SSH. Rehearse the same commands against `-c dev` first. Each down is one
transaction with a 5 s `lock_timeout`; a lock timeout rolls the whole file
back, so re-running it is safe.

| Down | What it refuses or drops | Verify files the revert PR deletes | Safe stop after it | Notes |
|---|---|---|---|---|
| 199 | Restores 180's `anonymise_approval_request` (it counts a deleted personal-workspace row twice again). No data effect. | `verify/199_approval_request_anonymise_count.sql` | Yes | The app needs no change: the signature is the same. |
| 198 | Refuses while any `approval_request` row carries the credential vend tool name. Drops `shown_action_sha256` and `notify_sent_at` from EVERY row, vend or not. | `verify/198_approval_request_vend_surfaces.sql` (keep `verify/180`) | Yes | Revert the app first: an app that sends `p_shown_action_sha256` fails against the two-argument `decide_approval`. The 198 header describes the 198-alone case. |
| 189 | Refuses while any vend row exists. | `verify/189_approval_request_credential_vend.sql` | Yes | If it refuses after the 198 down has succeeded, stop at 198: that state is consistent. |
| 180 | NOT a hot rollback. Drops the table, its RPCs and the guard, deletes the `approval_required` inbox rows and restores the narrower `inbox_item.source` CHECK. | `verify/180_approval_request.sql`; the approval rows of `verify/068_jti_deny_rls_predicate_and_revoke_rpc.sql` (`approval_request_jti_not_denied_policy_present`, and the policy count of `jti_deny_policies_count_29`); and the `anonymise_approval_request` row of `verify/184_legal_acceptance.sql`, removed or converted to `to_regprocedure` (its bare `::regprocedure` cast ERRORs once the function is gone and blocks every release) | Target | Breaks account deletion if the app still calls the RPCs. The CHECK `VALIDATE` scans `inbox_item` under the ACCESS EXCLUSIVE lock taken at `ADD CONSTRAINT`; `lock_timeout` bounds only the wait for that lock, so inbox reads block for a full scan. Run it off-peak. |

Rehearsed 2026-12-09 on a throwaway local Supabase with every migration
through 199 applied (no vend rows): after each down only the files in its row
read bad=1 or ERROR, and every other verify file stayed at bad=0.

**Data snapshot for a full revert** (CLO ruling H12, 2026-12-09). A snapshot is
a copy of personal data that later erasures never reach, so:

1. Take one only when a restore is really planned, and take it before the
   FIRST down of the chain (199): by the 180 down, the 198 down has already
   dropped two columns. It covers `approval_request` and the
   `approval_required` inbox rows; `pg_dump` cannot filter rows, so use
   `\copy (SELECT * FROM public.inbox_item WHERE source = 'approval_required') TO ...`
   for the inbox.
2. Keep it encrypted at rest, never in the repo, a ticket or chat, with one
   named owner: the engineer running the downs.
3. Delete it within 30 days, or on restore, whichever comes first.
4. To restore, disable triggers (`SET session_replication_role = replica`, or
   `pg_restore --data-only --disable-triggers`): the guard trigger's INSERT
   branch refuses any row that is not pending. Right after the restore:
   - re-run the 30-day action-text scrub;
   - re-apply every account deletion processed since the snapshot, calling
     `anonymise_approval_request` for each erased user id taken from a durable
     deletion log. If no such log exists, delete the snapshot and do not
     restore;
   - re-insert inbox rows only for users who still exist.
5. The revert PR keeps account-delete step 5.16 and treats only the
   undefined-function error (`42883` / `PGRST202`) as success, mirrored to
   Sentry through `reportSilentFallback`, so erasures between the revert
   release and the 180 down are not skipped and real failures still abort.

**If verify-migrations fails after 199's migrate step committed.** Deploy is
blocked and production runs the new function under the old app, which is
compatible because the signature is unchanged. Recover with a forward fix at
the next free ordinal, or with the 199 down plus a revert PR that deletes
`verify/199`.

## Emergency Deploy Blocking

If a bad migration reaches production and you need to stop further deploys
while fixing it:

1. **Cancel the running workflow** in GitHub Actions to prevent the deploy job
   from executing.
2. **Push a fix** that adds a corrective migration. The next CI run picks
   up the fix. Removing or editing the broken file in place is what the
   migration-immutability gate (`detect-changes`) exists to stop; a
   `*.down.sql` file is the only kind it lets you edit (see "Forward-Only
   Principle" above).
3. **Alternatively**, use `workflow_dispatch` with `skip_deploy: true` to
   release without deploying while you prepare the fix.

The deploy job depends on the migrate job succeeding
(`needs.migrate.result == 'success'`), so a failing migration automatically
blocks deployment.

## Schema-Cache Reload (PGRST205 after apply)

If supabase-js calls return `PGRST205: Could not find the table '…' in the
schema cache` shortly after a migration apply, PostgREST's schema cache hasn't
re-read yet. Causes: a direct-pg apply path (bypassing `run-migrations.sh`),
or a transient failure in the post-apply Management-API NOTIFY.

```bash
doppler run -p soleur -c prd -- bash apps/web-platform/scripts/postgrest-reload-schema.sh
bash apps/web-platform/scripts/postgrest-reload-schema.sh --help   # no secrets needed
```

The script POSTs `NOTIFY pgrst, 'reload schema'` to the Supabase Management
API; PostgREST picks up the change in ~1 s. Requires `SUPABASE_ACCESS_TOKEN`
(Doppler `prd` root, inherited by every `prd_*` branch; for a dev target read
it from `prd_terraform` — run the script with `--help` for the exact
one-liner; no `dev` config carries it by design). Without a token, PostgREST's
natural ~10-minute schema poll handles the reload on its own. A token the API
*rejects* is different: since #8028 the script exits 2 even under
`--best-effort`, and `run-migrations.sh` runs the refresh on every run and
propagates that exit — so re-running a red migration job after rotating the
token reloads the cache without re-applying anything. Context: learning
`2026-05-21-postgrest-schema-cache-and-stale-plan-quoted-apply-state.md` §1.

## Prevention Patterns

- Use `IF EXISTS` / `IF NOT EXISTS` guards on all DDL statements.
- Prefer additive changes (add column, add table) over destructive ones.
