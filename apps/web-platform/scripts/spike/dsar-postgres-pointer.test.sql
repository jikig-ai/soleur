-- Run only with dsar-postgres-pointer.sh on the disposable fixture database.
INSERT INTO auth.users (id) VALUES ('00000000-0000-4000-8000-000000000001');
INSERT INTO public.workspaces (id) VALUES ('00000000-0000-4000-8000-000000000002');
INSERT INTO public.workspace_members (workspace_id, user_id) VALUES
  ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000001');
INSERT INTO public.codex_history_transfer_notice_issuances (
  conversation_id, workspace_id, member_user_id, auth_mode_generation,
  workspace_member_created_at, nonce_hash, delivered_at, issued_at
) VALUES (
  '00000000-0000-4000-8000-000000000003',
  '00000000-0000-4000-8000-000000000002',
  '00000000-0000-4000-8000-000000000001',
  2, clock_timestamp(), repeat('a', 64), NULL, clock_timestamp()
);

DO $$
DECLARE
  subject_id constant uuid := '00000000-0000-4000-8000-000000000001';
  workspace_id constant uuid := '00000000-0000-4000-8000-000000000002';
  session_id constant uuid := '00000000-0000-4000-8000-000000000004';
  stale_claim constant uuid := '00000000-0000-4000-8000-000000000005';
  current_claim constant uuid := '00000000-0000-4000-8000-000000000006';
  stale_attempt constant uuid := '00000000-0000-4000-8000-000000000007';
  winning_attempt constant uuid := '00000000-0000-4000-8000-000000000008';
  proof_id uuid;
  fixture_job uuid;
  snapshot jsonb;
BEGIN
  proof_id := public.issue_dsar_export_proof(subject_id, workspace_id, session_id, NULL);
  SELECT r.job_id INTO STRICT fixture_job
    FROM public.admit_dsar_export_request(proof_id, subject_id, workspace_id, session_id, NULL, NULL) AS r
    WHERE r.outcome = 'admitted';
  IF EXISTS (SELECT FROM public.claim_next_dsar_export_job()) THEN
    RAISE EXCEPTION 'legacy claim acquired the admitted job';
  END IF;
  PERFORM FROM public.claim_next_dsar_export_job(stale_claim) AS c WHERE c.id = fixture_job;
  IF NOT FOUND THEN RAISE EXCEPTION 'initial claim not acquired'; END IF;
  IF dsar_pointer_fixture.reserve(fixture_job, stale_claim, stale_attempt) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'initial attempt not recorded';
  END IF;
  UPDATE public.dsar_export_jobs AS j
    SET claim_expires_at = clock_timestamp() - interval '1 second' WHERE j.id = fixture_job;
  PERFORM FROM public.claim_next_dsar_export_job(current_claim) AS c WHERE c.id = fixture_job;
  IF NOT FOUND THEN RAISE EXCEPTION 'second claim did not recover lease'; END IF;
  snapshot := public.read_dsar_notice_snapshot(fixture_job, subject_id, workspace_id, current_claim);
  IF snapshot->0->>'member_user_id' IS DISTINCT FROM subject_id::text
    OR jsonb_array_length(snapshot) IS DISTINCT FROM 1 OR snapshot->0 ? 'nonce_hash' THEN
    RAISE EXCEPTION 'received unexpected admission snapshot';
  END IF;
  IF dsar_pointer_fixture.reserve(fixture_job, current_claim, winning_attempt) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'winning attempt not recorded';
  END IF;
  IF dsar_pointer_fixture.reserve(fixture_job, current_claim, stale_attempt) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'same claim replaced the attempt identifier';
  END IF;
  IF dsar_pointer_fixture.publish(fixture_job, current_claim, winning_attempt,
    repeat('0', 64), 1) IS NOT NULL THEN
    RAISE EXCEPTION 'an attempt without bytes published';
  END IF;
  CREATE TEMP TABLE admitted_job (id uuid PRIMARY KEY, snapshot jsonb NOT NULL);
  INSERT INTO pg_temp.admitted_job VALUES (fixture_job, snapshot);
END
$$;

-- The bytes reach disk after reservation committed. The loser also has
-- physically present bytes, so it cannot be rejected merely for absence.
\copy (SELECT snapshot FROM pg_temp.admitted_job) TO PROGRAM 'set -C; timeout -s KILL 5 head -c 65537 > spool/00000000-0000-4000-8000-000000000008'
\copy (SELECT 'synthetic stale archive') TO 'spool/00000000-0000-4000-8000-000000000007'

DO $$
DECLARE
  fixture_job uuid := (SELECT id FROM pg_temp.admitted_job);
  stale_claim constant uuid := '00000000-0000-4000-8000-000000000005';
  current_claim constant uuid := '00000000-0000-4000-8000-000000000006';
  stale_attempt constant uuid := '00000000-0000-4000-8000-000000000007';
  winner constant uuid := '00000000-0000-4000-8000-000000000008';
  good_bytes bytea := pg_read_binary_file('spool/' || winner);
  good_sha text := encode(sha256(good_bytes), 'hex');
  stale_bytes bytea := pg_read_binary_file('spool/' || stale_attempt);
BEGIN
  IF dsar_pointer_fixture.publish(fixture_job, stale_claim, stale_attempt,
    encode(sha256(stale_bytes), 'hex'), octet_length(stale_bytes)) IS NOT NULL THEN
    RAISE EXCEPTION 'stale claim published existing bytes';
  END IF;
  IF dsar_pointer_fixture.publish(fixture_job, current_claim, winner,
    good_sha, octet_length(good_bytes) + 1) IS NOT NULL THEN
    RAISE EXCEPTION 'incorrect byte count published';
  END IF;
  IF dsar_pointer_fixture.publish(fixture_job, current_claim, winner,
    repeat('0', 64), octet_length(good_bytes)) IS NOT NULL THEN
    RAISE EXCEPTION 'incorrect digest published';
  END IF;
  BEGIN
    IF dsar_pointer_fixture.publish(fixture_job, current_claim, winner,
      good_sha, octet_length(good_bytes)) IS DISTINCT FROM winner THEN
      RAISE EXCEPTION 'current claim could not publish';
    END IF;
    RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'fixture rollback';
  EXCEPTION WHEN no_data_found THEN
    IF SQLERRM <> 'fixture rollback' THEN RAISE; END IF;
  END;
  IF EXISTS (SELECT FROM dsar_pointer_fixture.pointers AS p WHERE p.job = fixture_job)
    OR (SELECT j.status FROM public.dsar_export_jobs AS j WHERE j.id = fixture_job) IS DISTINCT FROM 'running'
    OR NOT EXISTS (SELECT FROM public.dsar_notice_snapshots AS s WHERE s.job_id = fixture_job) THEN
    RAISE EXCEPTION 'rollback split pointer, job or snapshot state';
  END IF;
  IF dsar_pointer_fixture.publish(fixture_job, current_claim, winner,
    good_sha, octet_length(good_bytes)) IS DISTINCT FROM winner THEN
    RAISE EXCEPTION 'current attempt could not publish after rollback';
  END IF;
END
$$;

DO $$
DECLARE
  fixture_job uuid := (SELECT id FROM pg_temp.admitted_job);
  claim_id constant uuid := '00000000-0000-4000-8000-000000000006';
  winner constant uuid := '00000000-0000-4000-8000-000000000008';
  contents bytea := pg_read_binary_file('spool/' || winner);
  digest text := encode(sha256(contents), 'hex');
BEGIN
  IF dsar_pointer_fixture.publish(fixture_job, claim_id, winner, digest,
    octet_length(contents)) IS DISTINCT FROM winner THEN
    RAISE EXCEPTION 'retry after lost response did not resolve the committed winner';
  END IF;
  IF NOT EXISTS (
    SELECT FROM public.dsar_export_jobs AS j
      JOIN dsar_pointer_fixture.pointers AS p ON p.job = j.id AND p.attempt = winner
      WHERE j.id = fixture_job AND j.status = 'completed' AND
        j.bundle_sha256 = digest AND j.bundle_size_bytes = octet_length(contents)
  ) OR EXISTS (SELECT FROM public.dsar_notice_snapshots AS s WHERE s.job_id = fixture_job) THEN
    RAISE EXCEPTION 'committed state failed to bind archive and clear the snapshot';
  END IF;
END
$$;
\echo POSTGRES_POINTER_PROOF=passed
