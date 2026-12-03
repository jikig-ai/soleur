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

2. **Cross-reference Sentry.** Search for the `mirrorWithDebounce` key
   `dsar-export-failed` filtered to the time window of `started_at`.
   The Sentry payload contains a hashed userId (HMAC-SHA256 with
   `SOLEUR_SENTRY_PII_SALT`) — confirm by hashing the user's id
   with the same salt:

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
   | `workspace_source_unavailable` | Workspace files unreadable | The workspace files (git-data store or local working copy) could not be read, so no archive was built. Sentry op `dsar-workspace-source-unavailable` (alert rule of the same name) carries the `host` and `failure_class` tags. The failure email already went out and asked the user to request again later. Re-enqueue (step 5) only once the store answers again: for `failure_class=transient` that is the store being reachable again; `non_transient` (unauthorized, host key mismatch, missing key or pin, no repository for a workspace that had one) needs its fix first, or the re-enqueue fails the same way. An event with `extra.reason=root-vanished` is a source directory that disappeared before the walk reached it; a re-enqueue reads the source again |
   | `archive_error` | Generic packaging error | Continue below; the failure email asked the user to request again |
   | `account_deleted_during_export` | Expected | Confirm via `auth.users` — user is gone; no action needed |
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
   touches only a `failed` row the account deletion did not fail, and prints the id it re-queued:

   ```bash
   doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "$0"' \
     "UPDATE public.dsar_export_jobs SET status = 'pending', started_at = NULL, failure_reason = NULL, completed_at = NULL WHERE id = '<job-id>' AND status = 'failed' AND failure_reason IS DISTINCT FROM 'account_deleted_during_export' RETURNING id"
   ```

   One row (the job id) is expected. No row means the job is not a re-queueable `failed` row: read it
   again (step 1) before doing anything else. An error naming `dsar_export_jobs_one_active_per_user_idx`
   means the user already has an active export: nothing was re-queued, and none is needed. This is a production write: an agent runs it only after
   the operator authorizes this exact statement for this job (`hr-menu-option-ack-not-prod-write-auth`).
   The next reaper tick (≤5s) re-claims the job, and the worker emails its outcome.

6. **Notify the user** if the re-enqueue is expected to succeed. If
   it does not, fall through to `dsar-export-oversize.md` or the
   manual export channel.

## A job stuck in `running`, and three ops with no alert rule

The worker writes `failed` (and sends the failure email) only under its own claim: the row must still
be `running` with the `started_at` this worker stamped. Three Sentry ops (`feature=dsar-export`) have
no alert rule, so search Sentry for them by `op`:

| `op` | Level | Meaning | Next step |
|---|---|---|---|
| `dsar-export-claim-stamp` | error | the worker's claim stamp failed, so it held no claim. It wrote nothing to the row and sent no email (an unfenced write could fail another worker's live export). The row stays `running` | the next web process start resets every `running` row to `pending` and the poller claims it again; a release redeploy is that start (below). Or re-queue this one row with the guarded statement below, which matches only a `running` row whose `started_at` is older than the 30-minute job timeout, so no live export holds it |
| `dsar-export-failed-update-unknown` | error | the update that marks the job `failed` returned an error, and the re-read under this worker's claim found the row still `running` (`extra.rowStatus=running`), not under this claim (`null`), or could not be read (`unknown`). What the user should be told is unknown, so neither email went out. `extra.jobId` and `extra.reason` (the `failure_reason` it tried to write) are set | the aborted update may still commit after the re-read, so read the row now (below) and act on what it says. A `started_at` later than the Sentry event is another claim (the row was re-queued and claimed again after this error): that claim emails its own outcome, so nothing is owed. Otherwise, `running`: as for `dsar-export-claim-stamp` (redeploy, or the guarded re-queue). `failed` with `extra.reason`: the failure email is owed; re-queue it (step 5, the worker then emails the outcome) or send the failure copy for that reason by hand. `failed` with `account_deleted_during_export`: nothing is owed (the account deletion failed it). `completed`: the ready email is owed; tell the user by hand that the export is ready in `/settings/privacy` until `signed_url_expires_at`. Nothing is owed only for `pending`, `delivered`, or a row under another claim |
| `dsar-export-email-timeout` | warning | the ready or failed email did not finish within 15 s. The job result stands; the send is not cancelled, so the email may still arrive | the user sees the result in `/settings/privacy`. `extra.kind` says which email |

Read the row (read-only; `extra.jobId` from the Sentry event):

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "$0"' \
  "SELECT status, failure_reason, started_at, now() - started_at AS held_for, signed_url_expires_at FROM public.dsar_export_jobs WHERE id = '<job-id>'"
```

Re-queue one stuck `running` row: one guarded statement through Doppler, not a dashboard UPDATE.
This is a production write: an agent runs it only after the operator authorizes this exact statement
for this job (`hr-menu-option-ack-not-prod-write-auth`).

```bash
doppler run -p soleur -c prd -- bash -c 'psql "$DATABASE_URL_POOLER" -At -v ON_ERROR_STOP=1 -c "$0"' \
  "UPDATE public.dsar_export_jobs SET status = 'pending', started_at = NULL WHERE id = '<job-id>' AND status = 'running' AND started_at < now() - interval '30 minutes' RETURNING id"
```

One row (the job id) is expected; the next reaper tick (≤5s) claims it. No row means the row left
`running`, or a live export still holds it: read it again before anything else.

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
