# Migration Rollback Procedure

This document covers rollback procedures for the Supabase/PostgreSQL migration
pipeline in `apps/web-platform/`.

## Forward-Only Principle

This project uses a **forward-only** migration strategy. The migration runner
(`scripts/run-migrations.sh`) never applies a `*.down.sql` file, and the
migration-immutability gate (`scripts/lint-migration-immutability.sh`) exempts
them from its edit rules for that reason. On production a down file is run by
hand, one file at a time, with `ON_ERROR_STOP=1`; each file sets its own
transaction boundaries. On the DEV database one path runs downs automatically:
when a pull request closes unmerged, `.github/workflows/dev-ledger-reconcile.yml`
runs the `.down.sql` paired with each migration that PR applied to dev, in one
transaction (a down with more than one wrapping `BEGIN;`/`COMMIT;` pair is
refused and left for manual handling).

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
`189_approval_request_credential_vend.sql`, `198_approval_request_vend_surfaces.sql`,
`199_approval_request_anonymise_count.sql`,
`214_approval_request_vend_used_before.sql` and
`217_approval_request_merge.sql`. Each has a hand-run `.down.sql`.
The heading keeps its four numbers: applied up files cite it word for word.
This section is the one place that gives their order; the down headers and
ADR-309 point here.

**Step 0: the production rollback is a flag, not a down.** Turn
`merge-tool` OFF to stop merge requests and `credential-broker` OFF to stop
vend requests, then `approval-queue` if the queue itself must stop,
with the `soleur:flag-set-role` skill (it flips the flag in Flagsmith and
mirrors a prd-role flip to Doppler `dev` and `prd`; no dashboard). The schema stays. The downs
below exist only to revert the feature fully.

**Order.** Merge the PR that reverts the app code and deletes the matching
verify files; once its release has passed verify-migrations, hand-run the downs
in reverse order from the newest applied, stopping at the target (217, 214,
199, 198, 189, 180), keep every ledger row, and reload the PostgREST schema cache. The
revert PR also deletes or edits every test that reads a verify file it
deletes (`git grep -l 'verify/<n>'` under `apps/web-platform/test/`).

**How to run a down.** From a checkout of `main` at or after the revert PR, in
`apps/web-platform/supabase/migrations/`:

```bash
doppler run -p soleur -c prd -- bash -c 'psql -X "${DATABASE_URL_POOLER:-${DATABASE_URL:?neither DATABASE_URL_POOLER nor DATABASE_URL is set}}" -v ON_ERROR_STOP=1 -f <file>.down.sql'
doppler run -p soleur -c prd -- bash ../../scripts/postgrest-reload-schema.sh
doppler run -p soleur -c prd -- bash ../../scripts/run-verify.sh
```

The last line runs every verify file left in the checkout and exits non-zero
unless every row reads bad=0; run it after each down. No SSH, no dashboard.

Rehearse on dev first. The psql and `run-verify.sh` lines take `-c dev`
unchanged. The reload needs `SUPABASE_ACCESS_TOKEN`, which no dev config
carries (#8028), so read it from `prd_terraform` (the script's `--help` form):

```bash
doppler run -p soleur -c prd_terraform --only-secrets SUPABASE_ACCESS_TOKEN -- doppler run -p soleur -c dev --preserve-env=SUPABASE_ACCESS_TOKEN -- bash ../../scripts/postgrest-reload-schema.sh
```

Every down sets a 5 s `lock_timeout`. A lock timeout rolls back the
transaction it hits and `ON_ERROR_STOP` stops the file, so re-running the file
is safe. The 217, 214, 199 and 198 downs are one transaction each, the 189 down is one
`DO` block, and the 180 down is two transactions (see its row).

| Down | What it refuses or drops | Verify files the revert PR deletes | Safe stop after it | Notes |
|---|---|---|---|---|
| 217 | Refuses while any merge request row exists, or while `decide_approval` with three arguments does not exist (198's down has already run). Restores 189's list of nine tool names and 198's shown-hash rule, guard and `decide_approval`. No data effect. | `verify/217_approval_request_merge.sql`; also delete or edit `test/supabase-migrations/217-approval-request-merge.test.ts`, which asserts verify/217. With a forward migration also delete the cases marked `(mig 217)` in `test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts` and lower that file's floor in `.github/workflows/rls-authz-fuzz.yml` by their number; after a hand-run down they stay, because the test database still applies 217 | Yes | Revert the app first: an app that still creates merge requests fails against the nine-name CHECK. Merge request rows are audit records that no down deletes, so while one remains the whole chain stops here. The 198 down refuses on them too, by its own count. |
| 214 | Refuses while `create_vend_approval_request` does not exist (198's down has already run). Restores 198's function: its answer no longer carries `used_before`. No data effect. | `verify/214_approval_request_vend_used_before.sql`; also delete or edit `test/supabase-migrations/214-approval-request-vend-used-before.test.ts`, which asserts verify/214. With the forward migration (see Notes) also delete the `used_before` cases of `test/rls-fuzz/approval-request-vend-surfaces.integration.test.ts` and lower that file's floor in `.github/workflows/rls-authz-fuzz.yml` by their number; after a hand-run down they stay, because the test database still applies 214 | Yes | Preferred rollback: a forward migration that restores 198's body, as for 199. The signature is unchanged and the app falls back to `previous_status` when the key is absent, so the app needs no change in either order. |
| 199 | Restores 180's `anonymise_approval_request` (it counts a deleted personal-workspace row twice again). No data effect. | `verify/199_approval_request_anonymise_count.sql`; also delete or edit `test/supabase-migrations/199-approval-request-anonymise-count.test.ts`, which asserts verify/199 | Yes | Preferred rollback: a forward migration at the next free ordinal that restores 180's body, so every environment built from the repo matches production; hand-running this down is the fallback. The signature is unchanged, so the app needs no change, and if verify-migrations fails after 199's migrate step committed, production safely runs the new function under the old app while that fix ships. |
| 198 | Refuses while any `approval_request` row carries the credential vend or the merge tool name, or a `shown_action_sha256`. Drops that column and `notify_sent_at` from EVERY other row. | `verify/198_approval_request_vend_surfaces.sql` (keep `verify/180`) | Yes | Revert the app first: an app that sends `p_shown_action_sha256` fails against the two-argument `decide_approval`. The 198 header describes the case before 214. Once 214 is applied, this down never runs alone: the revert PR also deletes `verify/199` and `verify/214`, and the 214 and 199 downs run first; otherwise these two files stop every later release. Vend and merge rows are audit records that no down deletes, so while a vend row remains the chain stops at 199, and while a merge row remains at 217 (only the erasure of a memberless personal workspace, or the cascade of a workspace delete, removes them). |
| 189 | Refuses while any vend row exists. | `verify/189_approval_request_credential_vend.sql` | Yes | If it refuses after the 198 down has succeeded, stop at 198: that state is consistent. |
| 180 | NOT a hot rollback. Refuses while 198's `create_vend_approval_request` exists. Drops the table, its RPCs and the guard, deletes the `approval_required` inbox rows and restores the narrower `inbox_item.source` CHECK. | `verify/180_approval_request.sql`; the approval rows of `verify/068_jti_deny_rls_predicate_and_revoke_rpc.sql` (`approval_request_jti_not_denied_policy_present`, and the policy count of `jti_deny_policies_count_29`); and the `anonymise_approval_request` row of `verify/184_legal_acceptance.sql`, deleted, not converted (its bare `::regprocedure` cast ERRORs once the function is gone, and a `to_regprocedure` conversion reads bad=1 then, so either blocks every release). The 068 policy count must hold both before and after the 180 down, because the revert PR's release runs verify before any down: make it `count(*) = 28 + (to_regclass('public.approval_request') IS NOT NULL)::int` | Target | Breaks account deletion if the app still calls the RPCs. Two transactions. The first refuses while any `create_vend_approval_request` or a `decide_approval` without two arguments exists (run the 198 and 189 downs first) or while an `inbox_item` row has a source other than `task_completed`, `system` or `approval_required`; then drops the RPCs, deletes the inbox rows, re-adds the CHECK `NOT VALID`, and LAST drops the table (its FK triggers also lock `public.users` and `public.workspaces`) and the guard, committing at once, so those locks are held only until that commit. The second runs `VALIDATE` under SHARE UPDATE EXCLUSIVE, which blocks neither reads nor writes but is I/O-heavy: run it off-peak. If the second fails (a straggler row), re-run the whole file. Hand-run only, on dev too: dev-ledger-reconcile refuses a down with two transaction pairs, and 180 is on main, so no unmerged PR re-applies it. |

**Data snapshot for a full revert** (CLO ruling H12, 2026-12-09). A snapshot is
a copy of personal data that later erasures never reach, so:

1. Take one only when a restore is really planned, and take it before the
   first down (217): by the 180 down, the 198 down has already
   dropped two columns. It covers `approval_request` and the
   `approval_required` inbox rows. Encrypt at write time, so plaintext never
   touches disk (`<owner-recipient>` is the owner's `age` public key):

   ```bash
   doppler run -p soleur -c prd -- bash -c 'psql -X "${DATABASE_URL_POOLER:-${DATABASE_URL:?neither DATABASE_URL_POOLER nor DATABASE_URL is set}}" -v ON_ERROR_STOP=1' <<'SQL'
   \copy (SELECT * FROM public.approval_request) TO PROGRAM 'age -r <owner-recipient> -o <snapshot-dir>/approval_request.csv.age' WITH (FORMAT csv, HEADER)
   \copy (SELECT * FROM public.inbox_item WHERE source = 'approval_required') TO PROGRAM 'age -r <owner-recipient> -o <snapshot-dir>/inbox.csv.age' WITH (FORMAT csv, HEADER)
   SQL
   ```

   `-X` skips the operator's `~/.psqlrc` against prd. `<snapshot-dir>` is an
   absolute path outside the repo checkout, created with `umask 077` (the run
   recipe's working directory is inside it). Both tables go through `\copy`
   rather than `pg_dump`: `pg_dump` cannot filter the inbox rows, and the
   restore below must filter rows of both.
2. Keep it encrypted at rest, never in the repo, a ticket or chat, with one
   named owner: the engineer running the downs.
3. Delete it within 30 days, or on restore, whichever comes first.
4. To restore, first re-create the schema the snapshot was taken from,
   outside any transaction of yours: re-apply 180, 189, 198, 199, 214 and 217 (the
   snapshot holds 198's columns, 199 restores the distinct-count anonymise,
   214 restores `used_before`, and 217 restores the merge tool constraint and shown-hash rule). Their ledger rows stayed, so the runner skips them: hand-run
   each up file, in that order, from the checkout of the PR that re-lands the
   feature, before it merges, with the run recipe's psql line plus
   `--single-transaction` (the ups carry no `BEGIN` of their own). Prefix the
   180 line with `PGOPTIONS='-c lock_timeout=5s'` and run it off-peak: its
   foreign keys lock `public.users` and `public.workspaces` until it commits,
   and that is after it validates the `inbox_item` CHECK. Then reload the
   schema cache and run `run-verify.sh`. Load the data before that PR merges,
   while no app code writes approval rows, so a new live row cannot collide
   with `approval_request_live_uniq` and abort the load. The PR restores the
   verify files, so its release reads them against the re-applied schema.

   Then load the data in ONE psql session inside one `BEGIN` … `COMMIT`:
   `DATABASE_URL_POOLER` is the transaction-mode pooler, which does not keep a
   session's connection between transactions, so a `TEMP` table made in one
   autocommit statement may be missing in the next. Load each file into a
   `TEMP` table
   (`CREATE TEMP TABLE r_ar (LIKE public.approval_request) ON COMMIT DROP`, then
   `\copy r_ar FROM PROGRAM 'age -d -i <owner-key> <snapshot-dir>/approval_request.csv.age' WITH (FORMAT csv, HEADER MATCH)`;
   the same for the inbox). `HEADER MATCH` refuses a file whose column names
   or order differ from the table, so the three adjacent user-id columns can
   never load swapped. Then, in the same transaction, with
   `SET LOCAL session_replication_role = replica` (the guard trigger's INSERT
   branch refuses any row that is not pending, so triggers must be off, and so
   are the FK checks):
   1. insert only rows whose `workspace_id` still exists in
      `public.workspaces` (both tables): a workspace deleted after the
      snapshot must not come back as orphaned rows whose action text no
      erasure will ever reach. Insert the approval rows with every original
      column value, including `id` and the ORIGINAL user ids: each inbox row's
      `dedup_key` is its request's `id`, so a request restored under a new `id`
      is never settled, and its inbox entry stays an un-acted action-required
      entry that the 90-day clean-up never deletes;
   2. insert the inbox rows, only where `user_id` is NULL or still exists;
   3. only then, call `public.anonymise_approval_request(u)` for every
      distinct `u` among their `requested_by_user_id`, `decided_by` and
      `revoked_by` that no longer exists in `public.users`. The function finds
      rows only by those three columns and nulls them itself (and the action
      text of the requester's rows, and expires their live ones), so never
      null the ids first: a row whose ids are already NULL is out of every
      later erasure's reach, and an erased user's action text would come back
      attributed to no one. The inbox rows go in first because the function
      settles and deletes them too: called earlier, it would leave the inbox
      rows of the requests it expires and of a memberless personal workspace
      in place.

   Right after the restore:
   - re-run the 30-day action-text scrub;
   - re-apply every account deletion processed since the snapshot, calling
     `anonymise_approval_request` for each erased user id taken from a durable
     deletion log. If no such log exists, delete the snapshot and do not
     restore.
5. The revert PR keeps account-delete step 5.16 and treats only the
   undefined-function error (`42883` / `PGRST202`) as success, mirrored to
   Sentry through `reportSilentFallback`, so erasures between the revert
   release and the 180 down are not skipped and real failures still abort.

## Credential-broker list check (216)

`216_credential_broker_b1_admission_list_first.sql` makes
`check_credential_broker_b1_admission` answer for a workspace that is not on
the internal-test list before any member, personnel or notice row is read. It
replaces that one function; no table, row or answer changes, and the app needs
no change in either order.

**Read production** after the release that carries it, and again right before
the broker flip script (the release skips `verify-migrations`, #9471). From the
repository root of a checkout of `main`; it only reads:

```bash
doppler run -p soleur -c prd -- bash -s <<'SH'
set -euo pipefail
psql -X "${DATABASE_URL_POOLER:?DATABASE_URL_POOLER is not set}" -v ON_ERROR_STOP=1 -tA --single-transaction \
  -c 'SET TRANSACTION READ ONLY' \
  -f apps/web-platform/supabase/verify/216_credential_broker_b1_admission_list_first.sql \
  -f apps/web-platform/supabase/verify/203_credential_broker_b1_admission_stable_cte.sql \
  -c "SELECT filename, content_sha, applied_at FROM public._schema_migrations WHERE filename LIKE '216_credential_broker%'" \
  -c "SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.check_credential_broker_b1_admission(uuid,uuid,text[],text)')"
SH
```

- Every verify row must end in `|0`. psql exits 0 on a row that ends in `|1`,
  so read the rows, not the exit code.
- `content_sha` must be `git hash-object` of 216's `.sql` file, and the last line
  the md5 that verify/216 names.
- `applied_at` must fall inside the `migrate` job of that release. The test
  database gives the same rows with another `applied_at`, so this is what shows
  that production was read.

**When not to reverse it.** The header of the `.down.sql` gives the rule on the
mirror `FLAG_CREDENTIAL_BROKER`. It holds for both ways below. The mirror alone
does not show that the broker is off, so all three hold before you reverse 216,
and stay so until the early check is live again:

- the Flagsmith flag `credential-broker` is off by default and has no override
  that turns it on;
- the mirror reads 0 in Doppler `prd`;
- both web hosts run a release made after the mirror went to 0: in that release
  the jobs `deploy` and `verify-peer-deploy` are green. `/health` alone shows only
  the host that answers.

**Preferred: a forward migration** at the next free ordinal that restores 203's
body, so every environment built from the repo matches production. Its pull
request also:

- deletes `verify/216_credential_broker_b1_admission_list_first.sql` and its
  entry in `paths:` of `.github/workflows/rls-authz-fuzz.yml`;
- deletes `216-credential-broker-b1-admission-list-first.test.ts` and
  `216-body-edits.ts` in `test/supabase-migrations/`;
- in `test/rls-fuzz/credential-broker-b1-b11.integration.test.ts`, deletes the
  case for an unlisted workspace and the case that runs 216's down with what
  only they use (`DOWN_216`, `memberCount`, `listAnother`, the import of
  `topLevelTxControl`), reduces the case that runs both
  verify files to verify/203, and lowers that file's floor in
  `rls-authz-fuzz.yml` by 2, with the comments that name 216;
- adds a dated marker to ADR-325 (amendment of 2026-12-29, #13946) and to
  section 11 of the legitimate interest assessment of the broker stores: both
  rely on the early check;
- asks the CLO agent about the Privacy Policy, the GDPR Policy and the Data
  Protection Disclosure. Once they say that the check reads no member of a
  workspace that is not on the list (PR #15038), a reversal makes them untrue.

After its release, run the read above without the line of verify/216, which is
gone by then. The md5 must be `97488fffc8fc24125607ded7bc5856f4`, that of 203's
body.

**Fallback: run the down by hand.** Use the `psql` line under "How to run a
down" in the section above with 216's down file, then, in place of its
`run-verify.sh` line, from the same directory:

```bash
doppler run -p soleur -c prd -- bash -c 'psql -X "${DATABASE_URL_POOLER:-${DATABASE_URL:?neither DATABASE_URL_POOLER nor DATABASE_URL is set}}" -v ON_ERROR_STOP=1 -tA -f ../verify/203_credential_broker_b1_admission_stable_cte.sql'
```

Every row must read 0. verify/203 also passes on 216's body, so it does not show
that the down worked: the `md5` query of the read above must now give
`97488fffc8fc24125607ded7bc5856f4`, the md5 of 203's body. The ledger row of 216
stays, and PostgREST needs no reload, because the signature is unchanged.
verify/216 reads `bad=1` in two rows from then on, by
design, so a release whose verify-migrations job runs stops there. Follow with
the forward migration above. Until it lands all tests stay as they are, because
the test database still applies 216.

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
