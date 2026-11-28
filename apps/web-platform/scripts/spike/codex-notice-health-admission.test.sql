-- The runner disables cron launching here for deterministic synthetic health
-- transitions. The sweep rehearsal tests real scheduler execution and grants.
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_settings WHERE name = 'cron.launch_active_jobs' AND setting = 'off') THEN
    RAISE EXCEPTION 'synthetic health control requires a disabled cron launcher';
  END IF;
END $$;
BEGIN;
INSERT INTO public.users VALUES ('00000000-0000-4000-8000-000000000001');
INSERT INTO public.workspace_members VALUES
  ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000001', clock_timestamp());
INSERT INTO public.conversations
SELECT '00000000-0000-4000-8000-000000000003', m.user_id, m.workspace_id FROM public.workspace_members AS m;
INSERT INTO public.agent_engine_runs
SELECT gen_random_uuid(), c.workspace_id, 'conversation', c.id, 'codex', 3 FROM public.conversations AS c;

CREATE FUNCTION pg_temp.fixture_issue(nonce text) RETURNS boolean LANGUAGE sql AS $$
  SELECT public.issue_codex_history_transfer_notice(
    '00000000-0000-4000-8000-000000000003', 3, '00000000-0000-4000-8000-000000000001', nonce
  )
$$;

SET LOCAL ROLE service_role;
DO $$ BEGIN
  IF pg_temp.fixture_issue(repeat('a', 64)) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'admission accepted without a scheduled cleanup';
  END IF;
END $$;
RESET ROLE;

DO $$
DECLARE
  scheduled_job bigint;
  old_receipt public.codex_history_transfer_notice_issuances%ROWTYPE;
  observed public.codex_history_transfer_notice_issuances%ROWTYPE;
BEGIN
  IF EXISTS (SELECT FROM public.codex_history_transfer_notice_issuances) THEN
    RAISE EXCEPTION 'refused admission wrote a notice';
  END IF;
  scheduled_job := cron.schedule_in_database('codex-notice-fixture-sweep', '* * * * *',
    'SELECT codex_retention_fixture.sweep();', current_database(), 'codex_fixture_sweeper');

  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(repeat('a', 64)) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'admission accepted before the first cleanup result';
  END IF;
  RESET ROLE;

  INSERT INTO cron.job_run_details (jobid, database, username, command, status, start_time, end_time)
  VALUES (scheduled_job, current_database(), 'codex_fixture_sweeper', 'SELECT codex_retention_fixture.sweep();',
    'succeeded', clock_timestamp() - interval '1 second', clock_timestamp());

  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(repeat('a', 64)) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'healthy cleanup did not allow issuance';
  END IF;
  RESET ROLE;

  UPDATE public.codex_history_transfer_notice_issuances
  SET issued_at = clock_timestamp() - interval '10 minutes', delivered_at = clock_timestamp()
  RETURNING * INTO STRICT old_receipt;
  UPDATE cron.job_run_details AS d SET status = 'failed' WHERE d.jobid = scheduled_job;
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(repeat('b', 64)) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'failed cleanup allowed replacement';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances;
  IF observed IS DISTINCT FROM old_receipt THEN
    RAISE EXCEPTION 'failed cleanup changed the existing receipt';
  END IF;

  UPDATE cron.job_run_details AS d SET status = 'succeeded', end_time = clock_timestamp() - interval '4 minutes'
  WHERE d.jobid = scheduled_job;
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(repeat('b', 64)) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'stale cleanup allowed replacement';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances;
  IF observed IS DISTINCT FROM old_receipt THEN
    RAISE EXCEPTION 'stale cleanup changed the existing receipt';
  END IF;

  UPDATE cron.job_run_details AS d SET end_time = clock_timestamp(), command = 'SELECT 1;'
  WHERE d.jobid = scheduled_job;
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(repeat('b', 64)) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'fresh success for a different command allowed replacement';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances;
  IF observed IS DISTINCT FROM old_receipt THEN
    RAISE EXCEPTION 'mismatched cleanup result changed the existing receipt';
  END IF;

  UPDATE cron.job_run_details AS d SET command = 'SELECT codex_retention_fixture.sweep();'
  WHERE d.jobid = scheduled_job;
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(repeat('b', 64)) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'recovered cleanup did not allow replacement';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances;
  IF observed.nonce_hash <> repeat('b', 64)
     OR observed.issued_at <= old_receipt.issued_at OR observed.delivered_at IS NOT NULL THEN
    RAISE EXCEPTION 'replacement after recovery did not establish a fresh receipt';
  END IF;
END;
$$;
COMMIT;

SELECT dblink_connect('holder', 'host=/tmp dbname=postgres') AS holder \gset
SELECT dblink_connect('waiting', 'host=/tmp dbname=postgres application_name=codex-health-admission') AS waiting \gset
SELECT dblink_exec('waiting', 'SET statement_timeout = ''6s''') AS timeout \gset
SELECT dblink_exec('waiting', 'SET ROLE service_role') AS waiting_role \gset
DO $$
DECLARE
  deadline timestamptz;
  accepted boolean;
  receipt public.codex_history_transfer_notice_issuances%ROWTYPE;
  observed public.codex_history_transfer_notice_issuances%ROWTYPE;
  fixture_call constant text := format(
    'SELECT public.issue_codex_history_transfer_notice(%L, 3, %L, %L)',
    '00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-000000000001', repeat('c', 64)
  );
BEGIN
  SELECT * INTO STRICT receipt FROM public.codex_history_transfer_notice_issuances;
  IF (SELECT s.healthy FROM codex_retention_fixture.status() AS s) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'lock-wait control did not begin healthy';
  END IF;
  PERFORM dblink_exec('holder', 'BEGIN');
  PERFORM dblink_exec('holder', 'UPDATE public.codex_history_transfer_notice_issuances SET issued_at = issued_at');
  IF dblink_send_query('waiting', fixture_call) <> 1 THEN
    RAISE EXCEPTION 'could not start waiting issuance';
  END IF;
  deadline := clock_timestamp() + interval '3 seconds';
  LOOP
    PERFORM pg_stat_clear_snapshot();
    EXIT WHEN EXISTS (
      SELECT FROM pg_stat_activity AS a WHERE a.application_name = 'codex-health-admission'
        AND a.wait_event_type = 'Lock' AND a.query = fixture_call
    );
    IF clock_timestamp() >= deadline THEN
      RAISE EXCEPTION 'issuance did not wait on the locked receipt while health was good';
    END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;

  PERFORM dblink_exec('holder', 'UPDATE cron.job_run_details SET status = ''failed''');
  PERFORM dblink_exec('holder', 'COMMIT');
  SELECT r.result INTO STRICT accepted FROM dblink_get_result('waiting') AS r(result boolean);
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances;
  IF accepted IS DISTINCT FROM false OR observed IS DISTINCT FROM receipt THEN
    RAISE EXCEPTION 'issuance accepted or changed the receipt after health failed during the lock wait';
  END IF;
END;
$$;
SELECT dblink_disconnect('holder') AS holder \gset
SELECT dblink_disconnect('waiting') AS waiting \gset
SELECT 'NOTICE_HEALTH_ADMISSION_FIXTURE_VERIFIED';
