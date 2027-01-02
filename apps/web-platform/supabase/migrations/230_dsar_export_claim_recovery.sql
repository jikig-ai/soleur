-- Ref #11170. Add a fenced worker claim ahead of request admission and worker
-- startup. Keep the legacy job uniqueness rule until the admission cutover
-- guards writes from overlapping API processes.

ALTER TABLE public.dsar_export_jobs
  ADD COLUMN claim_id uuid,
  ADD COLUMN claim_expires_at timestamptz;

CREATE UNIQUE INDEX dsar_export_jobs_one_running_per_user_idx
  ON public.dsar_export_jobs (user_id)
  WHERE status = 'running';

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
    WHERE j.user_id IS NOT NULL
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
    WHERE j.id = candidate.id AND j.user_id = candidate.user_id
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
      WHERE j.id = candidate.id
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

CREATE OR REPLACE FUNCTION public.finish_dsar_export_claim(
  p_job_id uuid,
  p_claim_id uuid,
  p_failure_reason text,
  p_bundle_sha256 text,
  p_bundle_size_bytes bigint
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  lease_end timestamptz;
  finished_at timestamptz;
BEGIN
  IF p_failure_reason IS NULL THEN
    IF p_bundle_sha256 IS NULL OR p_bundle_sha256 !~ '^[0-9a-f]{64}$'
      OR p_bundle_size_bytes IS NULL OR p_bundle_size_bytes <= 0 THEN
      RAISE EXCEPTION 'invalid DSAR archive metadata' USING ERRCODE = '22023';
    END IF;
  ELSIF p_failure_reason NOT IN ('job_timeout', 'bundle_too_large', 'archive_error')
    OR p_bundle_sha256 IS NOT NULL OR p_bundle_size_bytes IS NOT NULL THEN
    RAISE EXCEPTION 'invalid DSAR claim failure' USING ERRCODE = '22023';
  END IF;

  SELECT j.claim_expires_at INTO lease_end
  FROM public.dsar_export_jobs AS j
  WHERE j.id = p_job_id AND j.claim_id = p_claim_id
    AND j.status = 'running' AND j.user_id IS NOT NULL
  FOR UPDATE;

  finished_at := clock_timestamp();
  IF lease_end IS NULL OR lease_end <= finished_at THEN
    RETURN false;
  END IF;

  UPDATE public.dsar_export_jobs AS j
  SET status = CASE WHEN p_failure_reason IS NULL THEN 'completed' ELSE 'failed' END,
      completed_at = finished_at,
      claim_expires_at = NULL,
      failure_reason = p_failure_reason,
      signed_url_expires_at = CASE WHEN p_failure_reason IS NULL THEN finished_at + interval '168 hours' END,
      bundle_sha256 = p_bundle_sha256,
      bundle_size_bytes = p_bundle_size_bytes
  WHERE j.id = p_job_id;
  RETURN FOUND;
END;
$$;

REVOKE ALL ON FUNCTION public.finish_dsar_export_claim(uuid, uuid, text, text, bigint)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.finish_dsar_export_claim(uuid, uuid, text, text, bigint)
  TO service_role;
