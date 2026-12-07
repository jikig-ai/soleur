---
category: compliance
tags: [dsar, gdpr, art-15, art-20, failed-job, triage]
date: 2026-05-12
---

# DSAR Export — Failed Job Triage

**Issue:** #3637
**Plan:** `knowledge-base/project/plans/archive/20261013-014038-2026-05-12-feat-dsar-art15-export-endpoint-plan.md`
**Related:** `dsar-export-oversize.md`

## Symptom

A DSAR export job is in `status = 'failed'` with a `failure_reason` set,
and the user has received the standard failure email but is asking why
their export did not complete.

## Triage steps

1. **Pull the audit trail** (service-role console — Supabase Studio or
   `psql` via Doppler):

   ```sql
   select
     j.id, j.status, j.failure_reason,
     j.requested_at, j.started_at, j.completed_at,
     j.bundle_size_bytes
   from public.dsar_export_jobs j
   where j.user_id = '<user-id>'
   order by j.requested_at desc
   limit 10;
   ```

   ```sql
   select event_type, event_at, requester_ip, user_agent
   from public.dsar_export_audit_pii
   where user_id = '<user-id>'
   order by event_at desc
   limit 20;
   ```

2. **Cross-reference Sentry.** A failed job has no Sentry op of its own:
   the worker logs `DSAR job failed` with `jobId`, `reason` and `err`, and
   the logger mirrors that line to Sentry as an exception tagged
   `feature=pino-mirror`, whose breadcrumb carries `jobId` and `reason`.
   Search for it in the time window of `started_at`. The ops the export
   path does send are listed under "Sentry ops" below. A cross-tenant
   event (`mirrorCrossTenantViolation`) carries hashed user ids
   (HMAC-SHA256 with `SOLEUR_SENTRY_PII_SALT`) — confirm one by hashing
   the user's id with the same salt:

   ```bash
   printf '%s' "<user-id>" | \
     HMAC_KEY="$SOLEUR_SENTRY_PII_SALT" python3 -I -c 'import hashlib,hmac,os,sys;k=os.environb.get(b"HMAC_KEY");k or sys.exit(1);sys.stdout.write(hmac.new(k,sys.stdin.buffer.read(),hashlib.sha256).hexdigest())'; echo
   ```

   For the database side of the same window — a Postgres error or a PostgREST
   rejection that never reached Sentry — run `doppler run -p soleur -c prd --
   scripts/supabase-logs-query.sh --ref ifsccnjhymdmidffkzhl --source postgres_logs --since <window>`;
   it answers with a coverage verdict rather than a bare zero. **The ref is required and it
   is the APPLICATION project (`soleur-web-platform`)** — a DSAR is about the subject's data,
   which does not live in the Inngest backing project. Runbook:
   `knowledge-base/engineering/operations/runbooks/supabase-log-query.md`.

3. **Classify by `failure_reason`:**

   | Reason | Class | Next step |
   |--------|-------|-----------|
   | `job_timeout` | Size / performance | `dsar-export-oversize.md` |
   | `bundle_too_large` | Size cap exceeded (`DSAR_EXPORT_SIZE_CAP_MB`) | `dsar-export-oversize.md`. A re-enqueue fails the same way; the failure email already asked the user to write to `legal@jikigai.com` for the manual bundle |
   | `workspace_source_unavailable` | Workspace files unreadable | The workspace files (git-data store or local working copy) could not be read, so no archive was built. Sentry op `dsar-workspace-source-unavailable` (alert rule of the same name) carries the `host` and `failure_class` tags. The app attempted the failure email, which asks the user to request again later; send failures are mirrored to Sentry (`dsar-export-failed-email-missing-address`, `dsar-export-failed-email-send-error`, `dsar-export-email-throw`, and `dsar-export-email-timeout` — none carries an email address), though delivery remains asynchronous with no delivery-receipt column, so do not assume the user was told. Re-enqueue (step 5) only once the store answers again: for `failure_class=transient` that is the store being reachable again; `non_transient` (unauthorized, host key mismatch, missing key or pin, no repository for a workspace that had one) needs its fix first, or the re-enqueue fails the same way. An event with `extra.reason=root-vanished` is a source directory that disappeared before the walk reached it; a re-enqueue reads the source again. Resolve the Sentry issue after the fix, never archive it (an archived issue pages no later requester): find its id with a read-only `GET https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/?query=op%3Adsar-workspace-source-unavailable` using `SENTRY_ISSUE_RO_TOKEN` (read it with `scripts/sentry-issue.sh <id>`), then `PUT https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/issues/<id>/` with `{"status":"resolved"}` using `SENTRY_ISSUE_RW_TOKEN` (`knowledge-base/engineering/operations/runbooks/sentry-issue-read.md`); that is a production write, so get the go first. After a re-enqueue, confirm the outcome in `dsar_export_jobs` rather than by waiting for a page: the live rule (applied by `apply-sentry-infra.yml` via PR #13561) throttles to one page per issue per 48 minutes. |
   | `archive_error` | Generic packaging error | Continue below; the failure email asked the user to request again |
   | `account_deleted_during_export` | Expected | Written by the account deletion, never by the worker, and no failure email goes out for it. Confirm via `auth.users` — user is gone; no action needed. Never re-queue it: the re-queues below refuse it, and refuse any row whose `user_id` the deletion already cleared |
   | (other / null) | Unknown | Continue below |

4. **For unknown reasons,** read the Sentry stack trace. Common
   non-size failure modes seen during dev:

   - **Storage download stall** — `bucket.download(<path>)` returned
     null body or a slow 5xx. Cause: Supabase Storage outage. Action:
     re-enqueue manually after Supabase recovers.
   - **`CrossTenantViolation`** — a per-row WHERE somehow returned a
     row owned by another user. This is a P0 — `mirrorCrossTenantViolation`
     should already have fired with `level: 'fatal'`. Pause the feature
     by flipping `DSAR_EXPORT_ENABLED=false` (returns 503), open a
     `compliance/critical` issue, and run the Phase 10 cross-tenant
     integration test against prd to confirm the breach scope.
   - **A file in the local working copy unreadable** — a single file
     under the workspace directory vanished or could not be read during
     the walk. That is not a failure: the export completes and the
     manifest lists the file in `excluded_files[]`. A whole source
     directory that is gone when the walk reaches it fails the job with
     `workspace_source_unavailable` (step 3), not an unknown reason.

5. **Re-enqueue if appropriate.** One guarded statement through Doppler, not a dashboard UPDATE. It
   touches only a `failed` row the account deletion did not fail, of an account that still exists
   (`user_id IS NOT NULL`: the deletion clears it), and prints the id it re-queued:

   ```bash
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "$0"' \
     "UPDATE public.dsar_export_jobs SET status = 'pending', started_at = NULL, failure_reason = NULL, completed_at = NULL WHERE id = '<job-id>' AND status = 'failed' AND user_id IS NOT NULL AND failure_reason IS DISTINCT FROM 'account_deleted_during_export' RETURNING id"
   ```

   One row (the job id) is expected. No row means the job is not a re-queueable `failed` row: read it
   again (step 1) before doing anything else. An error naming `dsar_export_jobs_one_active_per_user_idx`
   means the user already has an active export: nothing was re-queued, and none is needed. This is a production write: an agent runs it only after
   the operator authorizes this exact statement for this job (`hr-menu-option-ack-not-prod-write-auth`).
   The next reaper tick (≤5s) re-claims the job, and the worker emails its outcome.

6. **Notify the user** if the re-enqueue is expected to succeed. If
   it does not, fall through to `dsar-export-oversize.md` or the
   manual export channel.

## A job stuck in `running`, and the Sentry ops with no alert rule

The worker writes `failed` (and sends the failure email) only under its own claim: the row must still
be `running` with the `started_at` this worker stamped. Nine Sentry ops (`feature=dsar-export`) have
no alert rule, so search Sentry for them by `op`. (The tenth op on this path,
`dsar-workspace-source-unavailable`, has its own alert rule: step 3.)

| `op` | Level | Meaning | Next step |
|---|---|---|---|
| `dsar-export-claim-stamp` | error | the worker's claim stamp failed, so it held no claim. It wrote nothing to the row and sent no email (an unfenced write could fail another worker's live export). The row stays `running` | the next web process start resets every `running` row to `pending` and the poller claims it again; a release redeploy is that start (below). Or re-queue this one row with the guarded statement below, which matches only a `running` row whose `started_at` is older than the 30-minute job timeout, so no live export holds it |
| `dsar-export-failed-update-unknown` | error | the update that marks the job `failed` returned an error, and the re-read under this worker's claim found the row still `running` (`extra.rowStatus=running`), not under this claim (`null`), or could not be read (`unknown`). What the user should be told is unknown, so neither email went out. `extra.jobId` and `extra.reason` (the `failure_reason` it tried to write) are set | the aborted update may still commit after the re-read, so read the row now (below) and act on what it says. A `started_at` later than the Sentry event is another claim (the row was re-queued and claimed again after this error): that claim emails its own outcome, so nothing is owed. Otherwise, `running`: as for `dsar-export-claim-stamp` (redeploy, or the guarded re-queue). `failed` with `extra.reason`: the failure email is owed; re-queue it (step 5, the worker then emails the outcome) or send the failure copy for that reason by hand. `failed` with `account_deleted_during_export`, or any row with `account_deleted` true: nothing is owed (the account deletion failed it). `completed`: check the bundle first (below), because the worker removed it when its re-read saw `running` and the late complete update can still land after that. Bundle present: the ready email is owed; tell the user by hand that the export is ready in `/settings/privacy` until `signed_url_expires_at`. Bundle missing: the row promises a download that does not exist, so mark it `failed` with the guarded statement below, then re-queue it (step 5; the worker emails the outcome). Nothing is owed only for `pending`, `delivered`, or a row under another claim |
| `dsar-export-ready-email-missing-address` | error | `sendDsarExportReadyEmail` could not resolve the user's email address (lookup error or empty email), so no ready email was sent (`extra.jobId`, pseudonymised `userIdHash` (HMAC with `SENTRY_USERID_PEPPER`, ADR-029); no email address) | the bundle is still ready and the user sees it in `/settings/privacy` until `signed_url_expires_at`. Check whether the account was deleted or has an incomplete auth record before following up |
| `dsar-export-ready-email-send-error` | error | Resend returned an error when sending the DSAR ready email (`extra.jobId`, pseudonymised `userIdHash` (HMAC with `SENTRY_USERID_PEPPER`, ADR-029); no email address) | check Resend status/logs for the window; the bundle is still ready in `/settings/privacy` until `signed_url_expires_at`, and you may notify the user manually if the outage prevented delivery |
| `dsar-export-failed-email-missing-address` | error | `sendDsarExportFailedEmail` could not resolve the user's email address (lookup error or empty email), so no failure email was sent (`extra.jobId`, `extra.reason`, pseudonymised `userIdHash` (HMAC with `SENTRY_USERID_PEPPER`, ADR-029); no email address) | the user still sees the failed job in `/settings/privacy`. Check whether the account was deleted or has an incomplete auth record before following up |
| `dsar-export-failed-email-send-error` | error | Resend returned an error when sending the DSAR failure email (`extra.jobId`, `extra.reason`, pseudonymised `userIdHash` (HMAC with `SENTRY_USERID_PEPPER`, ADR-029); no email address) | check Resend status/logs for the window; the user still sees the failed job in `/settings/privacy`, and you may re-enqueue (step 5) or notify them manually if the outage prevented delivery |
| `dsar-export-email-throw` | error | the ready or failed email helper threw unexpectedly inside `sendJobEmailBounded` (`extra.jobId`, `extra.kind`, `extra.afterTimeout`) | the job result stands and the user sees it in `/settings/privacy`; inspect the exception in Sentry to see whether `RESEND_API_KEY`, GoTrue, or Resend threw (`afterTimeout: true` means the exception arrived after the 15 s bound) |
| `dsar-export-email-timeout` | warning | the ready or failed email did not finish within 15 s. The job result stands; the send is not cancelled, so the email may still arrive | the user sees the result in `/settings/privacy`. `extra.kind` says which email |
| `dsar-export-temp-reaper` | warning | a web host's 15-minute sweep found an export temp directory (`.dsar-export-<id>-<uuid>` under the workspace root) older than 105 minutes: an export crashed before its own cleanup ran. `extra.removed` counts the directories removed, `extra.errors` those it could not remove (or a root it could not list); the `host` tag names the host. The same counts are in Better Stack as the plain line `dsar_export_temp_reaper host=<host> build=<sha> removed=<n> errors=<n>` | `errors` 0: nothing to do; the crashed export's job row was `running` and the next process start re-queues it (above). `errors` above 0 on consecutive sweeps of the same host: the directory stays on disk past the 2-hour deletion bound, so open an issue naming the host and the Better Stack lines; the fix ships through a release (no SSH) |

Read the row (read-only; `extra.jobId` from the Sentry event):

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "$0"' \
  "SELECT status, failure_reason, started_at, now() - started_at AS held_for, signed_url_expires_at, user_id IS NULL AS account_deleted FROM public.dsar_export_jobs WHERE id = '<job-id>'"
```

`account_deleted` true means the account was deleted (the deletion clears `user_id`): nothing is owed
and nothing is re-queued; every write below refuses such a row.

For a `completed` row, check the bundle the worker uploaded (read-only). The bundle is the object
`<user_id>/<job_id>.zip` in the private `dsar-exports` Storage bucket, and Storage keeps one
`storage.objects` row per object, so the same Doppler read answers it:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "$0"' \
  "SELECT j.status, (SELECT count(*) FROM storage.objects o WHERE o.bucket_id = 'dsar-exports' AND o.name = j.user_id::text || '/' || j.id::text || '.zip') AS bundle_objects FROM public.dsar_export_jobs j WHERE j.id = '<job-id>'"
```

`completed|1`: the bundle is there (the ready email is owed). `completed|0`: the bundle is gone. Mark
the row `failed` (a production write: an agent runs it only after the operator authorizes this exact
statement for this job, `hr-menu-option-ack-not-prod-write-auth`). It re-checks that the bundle is
missing, so it cannot fail a row whose bundle is there:

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "$0"' \
  "UPDATE public.dsar_export_jobs j SET status = 'failed', failure_reason = 'archive_error' WHERE j.id = '<job-id>' AND j.status = 'completed' AND j.user_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id = 'dsar-exports' AND o.name = j.user_id::text || '/' || j.id::text || '.zip') RETURNING j.id"
```

One row (the job id) is expected; then re-queue it with step 5. No row means the row is no longer
`completed`, the account was deleted, or the bundle is there after all: read it again before anything
else.

Re-queue one stuck `running` row: one guarded statement through Doppler, not a dashboard UPDATE.
This is a production write: an agent runs it only after the operator authorizes this exact statement
for this job (`hr-menu-option-ack-not-prod-write-auth`).

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "$0"' \
  "UPDATE public.dsar_export_jobs SET status = 'pending', started_at = NULL WHERE id = '<job-id>' AND status = 'running' AND user_id IS NOT NULL AND started_at < now() - interval '30 minutes' RETURNING id"
```

One row (the job id) is expected; the next reaper tick (≤5s) claims it. No row means the row left
`running`, a live export still holds it, or the account was deleted: read it again before anything else.

The redeploy instead re-queues every `running` row at once, through the release path (no SSH):
`gh workflow run web-platform-release.yml --ref main -f bump_type=patch`. It publishes a patch
release from whatever is on `main`, starts a fresh container on both web hosts and ends live tenant
sessions after a bounded drain, so it is also a production write that needs the operator's go-ahead.

If the update that marks a job `completed` returns an error, the worker reads the row again under
its own claim. When the row is `completed`, it sends the ready email and stops; otherwise the job
fails as usual.

If the update that marks a job `failed` returns an error or matches no row, the worker reads the row
again under its own claim and emails by what it reads: `completed` (the earlier complete update
landed late) sends the ready email; `failed` after an errored update sends the failure email, unless
its `failure_reason` is `account_deleted_during_export` (the account deletion failed it, and no email
goes to an account being deleted); a `running` row or an unreadable one after an errored update sends nothing and raises
`dsar-export-failed-update-unknown` (above). A row that is no longer under this claim gets no email
from this worker.

When a job that started its upload does not complete under this worker's claim, the uploaded
bundle is removed. If this worker itself just failed its own row, the path is its own and is removed
at once. Otherwise the row is read first, because another claim may own the same path
`<user>/<job>.zip`:

- kept when the row is `completed`, or `running` under another worker's claim, or when the row
  could not be read;
- removed when the row is `delivered`, `expired`, `failed`, `pending`, missing, or `running` under
  this worker's own claim.

## When this becomes a `compliance/critical`

A single `CrossTenantViolation` event is single-user incident threshold
and triggers Art. 33 (CNIL, 72h) + Art. 34 (data subject). Do NOT wait
for batch confirmation — open the issue immediately.
