-- Ref #11170. An authenticated web step-up proof authorizes one request.
-- The proof ID also identifies the durable receipt for retries by that
-- subject, workspace and session. Email intake has no admission RPC here.

ALTER TABLE public.dsar_export_jobs
  ADD COLUMN notice_snapshot_required boolean NOT NULL DEFAULT false,
  -- Download reissue can change owner_session_id. A digest retains the
  -- original request binding without persisting another raw session ID.
  ADD COLUMN request_session_hash bytea;

CREATE UNIQUE INDEX dsar_export_jobs_request_id_idx
  ON public.dsar_export_jobs (reauth_event_id)
  WHERE notice_snapshot_required;

CREATE INDEX dsar_export_jobs_admission_rate_idx
  ON public.dsar_export_jobs (user_id, requested_at DESC)
  WHERE notice_snapshot_required;

-- Old writers must fail closed once this migration enables multiple jobs.
-- Their historical rows retain the false marker and existing bundle shape.
REVOKE INSERT ON TABLE public.dsar_export_jobs FROM service_role;
DROP INDEX public.dsar_export_jobs_one_active_per_user_idx;

-- An overlapping old worker must never build a snapshot-required job.
CREATE OR REPLACE FUNCTION public.claim_next_dsar_export_job()
RETURNS TABLE(id uuid, user_id uuid, owner_session_id uuid, requested_at timestamptz)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  UPDATE public.dsar_export_jobs AS j
  SET status = 'running', started_at = clock_timestamp()
  WHERE j.id = (
    SELECT pending.id
    FROM public.dsar_export_jobs AS pending
    WHERE pending.status = 'pending' AND pending.user_id IS NOT NULL
      AND NOT pending.notice_snapshot_required
      AND NOT EXISTS (
        SELECT FROM public.dsar_export_jobs AS running
        WHERE running.status = 'running' AND running.user_id = pending.user_id
      )
    ORDER BY pending.requested_at, pending.id
    LIMIT 1
    FOR UPDATE SKIP LOCKED
  )
  RETURNING j.id, j.user_id, j.owner_session_id, j.requested_at;
$$;

REVOKE ALL ON FUNCTION public.claim_next_dsar_export_job()
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.claim_next_dsar_export_job() TO service_role;

-- soleur:no-data-api: public.dsar_export_proofs — web step-up proofs are RPC-only.
CREATE TABLE public.dsar_export_proofs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE CASCADE,
  session_id uuid NOT NULL,
  expires_at timestamptz NOT NULL
);
ALTER TABLE public.dsar_export_proofs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.dsar_export_proofs FROM PUBLIC, anon, authenticated, service_role;

CREATE INDEX dsar_export_proofs_expiry_idx ON public.dsar_export_proofs (expires_at, id);

SELECT cron.schedule(
  'dsar-export-proof-expiry',
  '* * * * *',
  $cron$
    DELETE FROM public.dsar_export_proofs AS proof
    USING (
      SELECT id FROM public.dsar_export_proofs
      WHERE expires_at <= statement_timestamp()
      ORDER BY expires_at, id
      LIMIT 1000
      FOR UPDATE SKIP LOCKED
    ) AS expired
    WHERE proof.id = expired.id;
  $cron$
);

-- soleur:no-data-api: public.dsar_notice_snapshots — request-time projection, RPC-only.
CREATE TABLE public.dsar_notice_snapshots (
  job_id uuid PRIMARY KEY REFERENCES public.dsar_export_jobs(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  workspace_id uuid NOT NULL,
  notice_rows jsonb NOT NULL CHECK (jsonb_typeof(notice_rows) = 'array')
);
ALTER TABLE public.dsar_notice_snapshots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.dsar_notice_snapshots FROM PUBLIC, anon, authenticated, service_role;

CREATE INDEX dsar_notice_snapshots_subject_idx ON public.dsar_notice_snapshots (user_id);

CREATE OR REPLACE FUNCTION public.issue_dsar_export_proof(
  p_user_id uuid,
  p_workspace_id uuid,
  p_session_id uuid,
  p_oauth_auth_time timestamptz
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  issued_at timestamptz := clock_timestamp();
  proof_id uuid;
BEGIN
  IF p_session_id IS NULL OR NOT public.is_workspace_member(p_workspace_id, p_user_id)
    OR (p_oauth_auth_time IS NOT NULL AND (
      p_oauth_auth_time <= issued_at - interval '5 minutes' OR p_oauth_auth_time > issued_at
    )) THEN
    RETURN NULL;
  END IF;

  INSERT INTO public.dsar_export_proofs (user_id, workspace_id, session_id, expires_at)
  VALUES (p_user_id, p_workspace_id, p_session_id,
    least(issued_at + interval '5 minutes', p_oauth_auth_time + interval '5 minutes'))
  RETURNING id INTO proof_id;
  RETURN proof_id;
END;
$$;

REVOKE ALL ON FUNCTION public.issue_dsar_export_proof(uuid, uuid, uuid, timestamptz)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.issue_dsar_export_proof(uuid, uuid, uuid, timestamptz)
  TO service_role;

CREATE OR REPLACE FUNCTION public.admit_dsar_export_request(
  p_request_id uuid,
  p_user_id uuid,
  p_workspace_id uuid,
  p_session_id uuid,
  p_requester_ip inet,
  p_user_agent text
) RETURNS TABLE (outcome text, job_id uuid, acknowledged_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  receipt record;
  proof public.dsar_export_proofs%ROWTYPE;
  admitted record;
  checked_at timestamptz;
BEGIN
  IF p_request_id IS NULL OR p_user_id IS NULL OR p_workspace_id IS NULL OR p_session_id IS NULL THEN
    RETURN QUERY SELECT 'not_found'::text, NULL::uuid, NULL::timestamptz;
    RETURN;
  END IF;

  -- Serialize retries across backends, including a retry while the original
  -- request's proof deletion and receipt insert are still uncommitted.
  PERFORM pg_advisory_xact_lock(hashtextextended('dsar-request:' || p_request_id::text, 0));

  SELECT j.id, j.user_id, j.workspace_id, j.request_session_hash, j.acknowledged_at INTO receipt
  FROM public.dsar_export_jobs AS j
  WHERE j.notice_snapshot_required AND j.reauth_event_id = p_request_id;
  IF FOUND THEN
    IF receipt.user_id = p_user_id AND receipt.workspace_id = p_workspace_id
      AND receipt.request_session_hash = sha256(uuid_send(p_session_id)) THEN
      RETURN QUERY SELECT 'replayed'::text, receipt.id, receipt.acknowledged_at;
    ELSE
      RETURN QUERY SELECT 'not_found'::text, NULL::uuid, NULL::timestamptz;
    END IF;
    RETURN;
  END IF;

  SELECT p.* INTO proof FROM public.dsar_export_proofs AS p WHERE p.id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN QUERY SELECT 'not_found'::text, NULL::uuid, NULL::timestamptz;
    RETURN;
  END IF;
  IF proof.user_id <> p_user_id OR proof.workspace_id <> p_workspace_id OR proof.session_id <> p_session_id THEN
    DELETE FROM public.dsar_export_proofs AS p WHERE p.id = p_request_id;
    RETURN QUERY SELECT 'session_mismatch'::text, NULL::uuid, NULL::timestamptz;
    RETURN;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('dsar-admission:' || p_user_id::text, 0));
  checked_at := clock_timestamp();
  IF proof.expires_at <= checked_at OR NOT public.is_workspace_member(p_workspace_id, p_user_id) THEN
    DELETE FROM public.dsar_export_proofs AS p WHERE p.id = p_request_id;
    RETURN QUERY SELECT 'expired'::text, NULL::uuid, NULL::timestamptz;
    RETURN;
  END IF;

  IF EXISTS (
    SELECT FROM public.dsar_export_jobs AS j
    WHERE j.notice_snapshot_required AND j.user_id = p_user_id
      AND j.requested_at > checked_at - interval '60 seconds'
  ) THEN
    RETURN QUERY SELECT 'rate_limited'::text, NULL::uuid, NULL::timestamptz;
    RETURN;
  END IF;

  -- One statement's MVCC snapshot defines which retained rows are present
  -- at admission. Receipt, projection, audit and proof redemption commit
  -- together. The projection never reads or copies nonce_hash.
  WITH admission_time AS MATERIALIZED (SELECT clock_timestamp() AS received_at),
  job AS (
    INSERT INTO public.dsar_export_jobs (
      user_id, workspace_id, owner_session_id, reauth_event_id,
      notice_snapshot_required, request_session_hash, requested_at, acknowledged_at
    )
    SELECT p_user_id, p_workspace_id, p_session_id, p_request_id, true,
      sha256(uuid_send(p_session_id)), received_at, received_at
    FROM admission_time
    RETURNING id, dsar_export_jobs.acknowledged_at
  ), captured AS (
    INSERT INTO public.dsar_notice_snapshots (job_id, user_id, workspace_id, notice_rows)
    SELECT job.id, p_user_id, p_workspace_id, (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'conversation_id', i.conversation_id,
        'workspace_id', i.workspace_id,
        'member_user_id', i.member_user_id,
        'auth_mode_generation', i.auth_mode_generation,
        'workspace_member_created_at', i.workspace_member_created_at,
        'issued_at', i.issued_at,
        'delivered_at', i.delivered_at,
        'expires_at', i.issued_at + interval '30 minutes'
      ) ORDER BY i.conversation_id, i.auth_mode_generation, i.workspace_member_created_at), '[]'::jsonb)
      FROM public.codex_history_transfer_notice_issuances AS i
      -- Account rights include the member's own retained rows from team
      -- workspaces. The personal workspace binds the job and the proof.
      WHERE i.member_user_id = p_user_id
    )
    FROM job
    RETURNING dsar_notice_snapshots.job_id
  )
  SELECT job.id, job.acknowledged_at INTO STRICT admitted
  FROM job JOIN captured ON captured.job_id = job.id;

  PERFORM public.write_dsar_export_audit_pii(admitted.id, p_user_id, 'enqueue', p_requester_ip, p_user_agent);
  DELETE FROM public.dsar_export_proofs AS p WHERE p.id = p_request_id;
  RETURN QUERY SELECT 'admitted'::text, admitted.id, admitted.acknowledged_at;
END;
$$;

REVOKE ALL ON FUNCTION public.admit_dsar_export_request(uuid, uuid, uuid, uuid, inet, text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admit_dsar_export_request(uuid, uuid, uuid, uuid, inet, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.read_dsar_notice_snapshot(
  p_job_id uuid, p_user_id uuid, p_workspace_id uuid, p_claim_id uuid
) RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT (
    -- JSONB retains the exact bigint. Use decimal strings where a JSON
    -- number would lose precision in the archive consumer.
    SELECT coalesce(jsonb_agg(
      CASE WHEN (n.notice->>'auth_mode_generation')::bigint > 9007199254740991
        THEN jsonb_set(n.notice, '{auth_mode_generation}', to_jsonb(n.notice->>'auth_mode_generation'))
        ELSE n.notice
      END ORDER BY n.ordinality
    ), '[]'::jsonb)
    FROM jsonb_array_elements(s.notice_rows) WITH ORDINALITY AS n(notice, ordinality)
  )
  FROM public.dsar_notice_snapshots AS s
  JOIN public.dsar_export_jobs AS j
    ON j.id = s.job_id AND j.user_id = s.user_id AND j.workspace_id = s.workspace_id
  WHERE j.id = p_job_id AND j.user_id = p_user_id AND j.workspace_id = p_workspace_id
    AND j.notice_snapshot_required AND j.status = 'running' AND j.claim_id = p_claim_id
    AND j.claim_expires_at > clock_timestamp();
$$;

REVOKE ALL ON FUNCTION public.read_dsar_notice_snapshot(uuid, uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.read_dsar_notice_snapshot(uuid, uuid, uuid, uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.clear_finished_dsar_notice_snapshot() RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  DELETE FROM public.dsar_notice_snapshots AS s WHERE s.job_id = NEW.id;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.clear_finished_dsar_notice_snapshot()
  FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER clear_finished_dsar_notice_snapshot
  AFTER UPDATE OF status, user_id, workspace_id ON public.dsar_export_jobs
  FOR EACH ROW
  WHEN (OLD.notice_snapshot_required AND (
    NEW.status NOT IN ('pending', 'running') OR NEW.user_id IS DISTINCT FROM OLD.user_id
    OR NEW.workspace_id IS DISTINCT FROM OLD.workspace_id
  ))
  EXECUTE FUNCTION public.clear_finished_dsar_notice_snapshot();
