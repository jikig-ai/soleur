-- Synthetic fixture for atomic web proof redemption and job-bound reads.
-- Run in a clean database with the admission migration's prerequisite schema.
INSERT INTO auth.users (id) VALUES
  ('00000000-0000-4000-8000-000000000001'),
  ('00000000-0000-4000-8000-000000000002');
INSERT INTO public.workspaces (id) VALUES
  ('00000000-0000-4000-8000-000000000003'),
  ('00000000-0000-4000-8000-000000000004');
INSERT INTO public.workspace_members (workspace_id, user_id) VALUES
  ('00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000001'),
  ('00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000002'),
  ('00000000-0000-4000-8000-000000000004', '00000000-0000-4000-8000-000000000001');
INSERT INTO public.codex_history_transfer_notice_issuances (
  conversation_id, workspace_id, member_user_id, auth_mode_generation,
  workspace_member_created_at, nonce_hash, delivered_at, issued_at
) VALUES
  ('00000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000001', 2, '2026-01-01T00:00Z', repeat('a', 64), '2026-01-02T00:05Z', '2026-01-02T00:00Z'),
  ('00000000-0000-4000-8000-000000000032', '00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000002', 2, now(), repeat('b', 64), NULL, now()),
  ('00000000-0000-4000-8000-000000000033', '00000000-0000-4000-8000-000000000004', '00000000-0000-4000-8000-000000000001', 3, '2026-01-01T00:00Z', repeat('c', 64), NULL, '2026-01-03T00:00Z');

DO $$
DECLARE
  subject constant uuid := '00000000-0000-4000-8000-000000000001';
  other_subject constant uuid := '00000000-0000-4000-8000-000000000002';
  workspace constant uuid := '00000000-0000-4000-8000-000000000003';
  other_workspace constant uuid := '00000000-0000-4000-8000-000000000004';
  active_session constant uuid := '00000000-0000-4000-8000-000000000007';
  wrong_session constant uuid := '00000000-0000-4000-8000-000000000008';
  claim constant uuid := '00000000-0000-4000-8000-000000000009';
  request_id uuid;
  other_request_id uuid;
  first_job uuid;
  second_job uuid;
  decision record;
  snapshot jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  IF public.issue_dsar_export_proof(subject, workspace, active_session, clock_timestamp() - interval '6 minutes') IS NOT NULL THEN
    RAISE EXCEPTION 'stale OAuth authentication issued a proof';
  END IF;
  request_id := public.issue_dsar_export_proof(subject, workspace, active_session, NULL);
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(request_id, subject, workspace, wrong_session, NULL, NULL);
  IF decision.outcome <> 'session_mismatch' OR decision.job_id IS NOT NULL THEN
    RAISE EXCEPTION 'wrong session received a job';
  END IF;
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(request_id, subject, workspace, active_session, NULL, NULL);
  IF decision.outcome <> 'not_found' THEN
    RAISE EXCEPTION 'mismatched proof was not burned';
  END IF;

  request_id := public.issue_dsar_export_proof(subject, workspace, active_session, NULL);
  BEGIN
    PERFORM FROM public.admit_dsar_export_request(request_id, subject, workspace, active_session, NULL, NULL);
    RAISE SQLSTATE 'P0002' USING MESSAGE = 'synthetic rollback';
  EXCEPTION WHEN no_data_found THEN
    IF SQLERRM <> 'synthetic rollback' THEN RAISE; END IF;
  END;
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(request_id, subject, workspace, active_session, NULL, NULL);
  IF decision.outcome <> 'admitted' OR decision.job_id IS NULL THEN
    RAISE EXCEPTION 'rolled-back proof was lost or returned a phantom receipt';
  END IF;
  first_job := decision.job_id;
  IF EXISTS (SELECT FROM public.claim_next_dsar_export_job()) THEN
    RAISE EXCEPTION 'legacy worker claimed a snapshot-required request';
  END IF;

  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(request_id, subject, workspace, active_session, NULL, NULL);
  IF decision.outcome <> 'replayed' OR decision.job_id IS DISTINCT FROM first_job THEN
    RAISE EXCEPTION 'original receipt was not replayed';
  END IF;

  RESET ROLE;
  DELETE FROM public.codex_history_transfer_notice_issuances
  WHERE conversation_id IN ('00000000-0000-4000-8000-000000000031', '00000000-0000-4000-8000-000000000033');
  SET LOCAL ROLE service_role;
  PERFORM FROM public.claim_next_dsar_export_job(claim) WHERE id = first_job;
  IF NOT FOUND THEN RAISE EXCEPTION 'first job was not claimed'; END IF;
  snapshot := public.read_dsar_notice_snapshot(first_job, subject, workspace, claim);
  IF snapshot IS DISTINCT FROM '[{
    "conversation_id":"00000000-0000-4000-8000-000000000031",
    "workspace_id":"00000000-0000-4000-8000-000000000003",
    "member_user_id":"00000000-0000-4000-8000-000000000001",
    "auth_mode_generation":2,
    "workspace_member_created_at":"2026-01-01T00:00:00+00:00",
    "issued_at":"2026-01-02T00:00:00+00:00",
    "delivered_at":"2026-01-02T00:05:00+00:00",
    "expires_at":"2026-01-02T00:30:00+00:00"
  }, {
    "conversation_id":"00000000-0000-4000-8000-000000000033",
    "workspace_id":"00000000-0000-4000-8000-000000000004",
    "member_user_id":"00000000-0000-4000-8000-000000000001",
    "auth_mode_generation":3,
    "workspace_member_created_at":"2026-01-01T00:00:00+00:00",
    "issued_at":"2026-01-03T00:00:00+00:00",
    "delivered_at":null,
    "expires_at":"2026-01-03T00:30:00+00:00"
  }]'::jsonb THEN
    RAISE EXCEPTION 'retained projection is missing, overbroad or changed after deletion';
  END IF;
  IF public.read_dsar_notice_snapshot(first_job, other_subject, workspace, claim) IS NOT NULL
    OR public.read_dsar_notice_snapshot(first_job, subject, other_workspace, claim) IS NOT NULL
    OR public.read_dsar_notice_snapshot(first_job, subject, workspace, wrong_session) IS NOT NULL THEN
    RAISE EXCEPTION 'snapshot escaped the job, subject, workspace or claim boundary';
  END IF;

  other_request_id := public.issue_dsar_export_proof(subject, workspace, active_session, NULL);
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(other_request_id, subject, workspace, active_session, NULL, NULL);
  IF decision.outcome <> 'rate_limited' OR decision.job_id IS NOT NULL THEN
    RAISE EXCEPTION 'fresh requests bypassed the abuse bound';
  END IF;

  RESET ROLE;
  UPDATE public.dsar_export_jobs
  SET requested_at = clock_timestamp() - interval '6 minutes', owner_session_id = wrong_session
  WHERE id = first_job;
  SET LOCAL ROLE service_role;
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(request_id, subject, workspace, active_session, NULL, NULL);
  IF decision.outcome <> 'replayed' OR decision.job_id IS DISTINCT FROM first_job THEN
    RAISE EXCEPTION 'changing download session replaced the original request binding';
  END IF;
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(request_id, subject, workspace, wrong_session, NULL, NULL);
  IF decision.outcome <> 'not_found' OR decision.job_id IS NOT NULL THEN
    RAISE EXCEPTION 'download session received another session request receipt';
  END IF;
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(other_request_id, subject, workspace, active_session, NULL, NULL);
  IF decision.outcome <> 'admitted' OR decision.job_id IS NULL OR decision.job_id = first_job THEN
    RAISE EXCEPTION 'a fresh request reused a job or lost its proof to rate limiting';
  END IF;
  second_job := decision.job_id;
  IF NOT public.finish_dsar_export_claim(first_job, claim, NULL, repeat('f', 64), 42) THEN
    RAISE EXCEPTION 'first job could not finish';
  END IF;
  PERFORM FROM public.claim_next_dsar_export_job(wrong_session) WHERE id = second_job;
  IF NOT FOUND THEN RAISE EXCEPTION 'fresh job was not claimed'; END IF;
  IF public.read_dsar_notice_snapshot(second_job, subject, workspace, wrong_session) IS DISTINCT FROM '[]'::jsonb THEN
    RAISE EXCEPTION 'fresh request did not carry an explicit empty snapshot';
  END IF;

  RESET ROLE;
  IF EXISTS (SELECT FROM public.dsar_notice_snapshots AS s WHERE s.job_id = first_job) THEN
    RAISE EXCEPTION 'finished job retained its snapshot';
  END IF;
END;
$$;

-- A duplicate must arrive while the first transaction still owns the proof.
CREATE EXTENSION IF NOT EXISTS dblink;
CREATE TEMP TABLE dsar_duplicate_probe (request_id uuid, job_id uuid, acknowledged_at timestamptz);
INSERT INTO dsar_duplicate_probe (request_id)
SELECT public.issue_dsar_export_proof(
  '00000000-0000-4000-8000-000000000002',
  '00000000-0000-4000-8000-000000000003',
  '00000000-0000-4000-8000-000000000007', NULL
);
SELECT dblink_connect('duplicate', format(
  'host=%s port=%s dbname=%s application_name=dsar-duplicate',
  current_setting('unix_socket_directories'), current_setting('port'), current_database()
));
SELECT dblink_exec('duplicate', 'SET ROLE service_role');

BEGIN;
DO $$
DECLARE
  decision record;
  proof_id uuid;
  lock_deadline timestamptz;
BEGIN
  SELECT request_id INTO STRICT proof_id FROM dsar_duplicate_probe;
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(
    proof_id, '00000000-0000-4000-8000-000000000002',
    '00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000007', NULL, NULL
  );
  IF decision.outcome <> 'admitted' THEN RAISE EXCEPTION 'first request did not admit'; END IF;
  UPDATE dsar_duplicate_probe SET job_id = decision.job_id, acknowledged_at = decision.acknowledged_at;

  IF dblink_send_query('duplicate', format($remote$
    SELECT * FROM public.admit_dsar_export_request(
      %L, '00000000-0000-4000-8000-000000000002',
      '00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000007', NULL, NULL
    )
  $remote$, proof_id)) <> 1 THEN
    RAISE EXCEPTION 'duplicate was not sent';
  END IF;

  lock_deadline := clock_timestamp() + interval '3 seconds';
  LOOP
    PERFORM pg_stat_clear_snapshot();
    EXIT WHEN EXISTS (
      SELECT FROM pg_stat_activity
      WHERE application_name = 'dsar-duplicate' AND wait_event_type = 'Lock'
    );
    IF clock_timestamp() >= lock_deadline THEN
      RAISE EXCEPTION 'duplicate did not wait for the admitting transaction';
    END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;
END;
$$;
COMMIT;

DO $$
DECLARE
  decision record;
BEGIN
  SELECT * INTO STRICT decision FROM dblink_get_result('duplicate')
    AS receipt(outcome text, job_id uuid, acknowledged_at timestamptz);
  IF decision.outcome <> 'replayed' OR NOT EXISTS (
    SELECT FROM dsar_duplicate_probe AS first
    WHERE first.job_id = decision.job_id AND first.acknowledged_at = decision.acknowledged_at
  ) THEN
    RAISE EXCEPTION 'concurrent duplicate received a different receipt';
  END IF;
  IF (SELECT count(*) FROM public.dsar_export_audit_pii AS a WHERE a.job_id = decision.job_id) <> 1 THEN
    RAISE EXCEPTION 'duplicate wrote extra audit rows';
  END IF;
  IF has_any_column_privilege('service_role', 'public.dsar_export_jobs', 'INSERT') THEN
    RAISE EXCEPTION 'legacy writer still has a direct insert path';
  END IF;
END;
$$;
SELECT dblink_disconnect('duplicate');

-- A deletion in progress has no effect until it commits. The projection
-- captured by admission must remain available after that commit.
UPDATE public.dsar_export_jobs SET status = 'failed'
WHERE id = (SELECT job_id FROM dsar_duplicate_probe);
INSERT INTO auth.users (id) VALUES ('00000000-0000-4000-8000-000000000005');
INSERT INTO public.workspace_members (workspace_id, user_id)
VALUES ('00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000005');
INSERT INTO public.codex_history_transfer_notice_issuances (
  conversation_id, workspace_id, member_user_id, auth_mode_generation,
  workspace_member_created_at, nonce_hash, issued_at
) VALUES (
  '00000000-0000-4000-8000-000000000035', '00000000-0000-4000-8000-000000000003',
  '00000000-0000-4000-8000-000000000005', 2, now(), repeat('d', 64), now()
);
SELECT dblink_connect('deletion', format(
  'host=%s port=%s dbname=%s',
  current_setting('unix_socket_directories'), current_setting('port'), current_database()
));
SELECT dblink_exec('deletion', 'BEGIN');
DO $$
DECLARE
  subject constant uuid := '00000000-0000-4000-8000-000000000005';
  workspace constant uuid := '00000000-0000-4000-8000-000000000003';
  active_session constant uuid := '00000000-0000-4000-8000-000000000007';
  claim constant uuid := '00000000-0000-4000-8000-000000000025';
  proof_id uuid;
  decision record;
  snapshot jsonb;
BEGIN
  IF dblink_exec('deletion', $remote$
    DELETE FROM public.codex_history_transfer_notice_issuances
    WHERE conversation_id = '00000000-0000-4000-8000-000000000035'
  $remote$) <> 'DELETE 1' THEN
    RAISE EXCEPTION 'overlap fixture did not delete its source row';
  END IF;

  SET LOCAL ROLE service_role;
  proof_id := public.issue_dsar_export_proof(subject, workspace, active_session, NULL);
  SELECT * INTO STRICT decision FROM public.admit_dsar_export_request(proof_id, subject, workspace, active_session, NULL, NULL);
  IF decision.outcome <> 'admitted' THEN RAISE EXCEPTION 'request with overlapping deletion was not admitted'; END IF;
  RESET ROLE;
  PERFORM dblink_exec('deletion', 'COMMIT');
  IF EXISTS (SELECT FROM public.codex_history_transfer_notice_issuances WHERE member_user_id = subject) THEN
    RAISE EXCEPTION 'overlap fixture source deletion did not commit';
  END IF;

  SET LOCAL ROLE service_role;
  PERFORM FROM public.claim_next_dsar_export_job(claim) WHERE id = decision.job_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'overlap fixture job was not claimed'; END IF;
  snapshot := public.read_dsar_notice_snapshot(decision.job_id, subject, workspace, claim);
  IF jsonb_array_length(snapshot) IS DISTINCT FROM 1
    OR snapshot->0->>'conversation_id' IS DISTINCT FROM '00000000-0000-4000-8000-000000000035' THEN
    RAISE EXCEPTION 'admission lost metadata from a source deletion that committed afterward';
  END IF;
END;
$$;
SELECT dblink_disconnect('deletion');
