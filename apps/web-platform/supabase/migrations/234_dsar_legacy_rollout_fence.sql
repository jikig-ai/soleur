-- Ref #11170. Separate the legacy job and storage lifecycle from snapshot
-- jobs before any worker for the new archive backend is enabled.

-- The trigger runs as the caller. A service-role table write is legacy;
-- scoped lifecycle RPCs and database-owned foreign-key actions retain
-- their existing effective roles.
CREATE FUNCTION public.fence_dsar_legacy_job_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user = 'service_role'
    AND (OLD.notice_snapshot_required OR (TG_OP = 'UPDATE' AND NEW.notice_snapshot_required)) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'snapshot job requires the lifecycle boundary';
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.fence_dsar_legacy_job_write()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER fence_dsar_legacy_job_write
  BEFORE UPDATE OR DELETE ON public.dsar_export_jobs
  FOR EACH ROW EXECUTE FUNCTION public.fence_dsar_legacy_job_write();

-- TRUNCATE bypasses row triggers.
REVOKE TRUNCATE ON TABLE public.dsar_export_jobs FROM service_role;

-- Claim only snapshot jobs. Migration 191 restricts the old no-argument
-- claim to legacy jobs; both paths still serialize on the same subject.
CREATE OR REPLACE FUNCTION public.claim_next_dsar_export_job(p_claim_id uuid)
RETURNS TABLE(id uuid, user_id uuid, owner_session_id uuid, requested_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  candidate record;
  scan_at timestamptz := clock_timestamp();
  claimed_at timestamptz;
BEGIN
  IF p_claim_id IS NULL THEN
    RAISE EXCEPTION 'claim ID is required' USING ERRCODE = '22023';
  END IF;

  FOR candidate IN
    SELECT j.id, j.user_id
    FROM public.dsar_export_jobs AS j
    WHERE j.notice_snapshot_required AND j.user_id IS NOT NULL
      AND (
        (j.status = 'running' AND j.claim_expires_at <= scan_at)
        OR (j.status = 'pending' AND NOT EXISTS (
          SELECT FROM public.dsar_export_jobs AS running
          WHERE running.user_id = j.user_id AND running.status = 'running'
        ))
      )
    ORDER BY j.requested_at, j.id
  LOOP
    -- Lock candidates individually. A locking cursor can prefetch and lock
    -- several rows before the loop body runs, starving unrelated subjects.
    PERFORM FROM public.dsar_export_jobs AS j
    WHERE j.id = candidate.id AND j.user_id = candidate.user_id AND j.notice_snapshot_required
    FOR UPDATE SKIP LOCKED;
    IF NOT FOUND THEN
      CONTINUE;
    END IF;
    IF NOT pg_try_advisory_xact_lock(hashtextextended('dsar-export:' || candidate.user_id::text, 0)) THEN
      CONTINUE;
    END IF;
    claimed_at := clock_timestamp();
    RETURN QUERY
      UPDATE public.dsar_export_jobs AS j
      SET status = 'running',
          started_at = claimed_at,
          claim_id = p_claim_id,
          -- The worker's 30-minute hard timeout leaves one minute for the
          -- final state transition. The database owns the recovery deadline.
          claim_expires_at = claimed_at + interval '31 minutes'
      WHERE j.id = candidate.id AND j.notice_snapshot_required
        AND (
          (j.status = 'running' AND j.claim_expires_at <= claimed_at
            AND j.claim_id IS DISTINCT FROM p_claim_id)
          OR (j.status = 'pending' AND NOT EXISTS (
            SELECT FROM public.dsar_export_jobs AS running
            WHERE running.user_id = j.user_id AND running.status = 'running'
          ))
        )
      RETURNING j.id, j.user_id, j.owner_session_id, j.requested_at;
    IF FOUND THEN
      RETURN;
    END IF;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.claim_next_dsar_export_job(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.claim_next_dsar_export_job(uuid) TO service_role;

-- The database-owned legacy cron does not run as service_role. Limit it
-- explicitly so it cannot retire a snapshot archive without cleanup authority.
SELECT cron.schedule(
  'dsar-export-bundle-ttl-sweep',
  '0 * * * *',
  $cron$
    UPDATE public.dsar_export_jobs
    SET status = 'expired'
    WHERE NOT notice_snapshot_required
      AND status = 'completed'
      AND signed_url_expires_at < now();
  $cron$
);
