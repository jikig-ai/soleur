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

CREATE FUNCTION pg_temp.fixture_renew(
  previous public.codex_history_transfer_notice_issuances, generation bigint, nonce text
) RETURNS boolean LANGUAGE sql AS $$
  SELECT codex_retention_fixture.renew_notice(
    previous.conversation_id, generation, previous.member_user_id, nonce,
    previous.nonce_hash, previous.issued_at, previous.workspace_member_created_at
  )
$$;

DO $$
DECLARE
  expired public.codex_history_transfer_notice_issuances%ROWTYPE;
  observed public.codex_history_transfer_notice_issuances%ROWTYPE;
  renewed public.codex_history_transfer_notice_issuances%ROWTYPE;
  fresh_hash constant text := repeat('d', 64);
BEGIN
  IF has_function_privilege('anon', 'codex_retention_fixture.renew_notice(uuid,bigint,uuid,text,text,timestamptz,timestamptz)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'codex_retention_fixture.renew_notice(uuid,bigint,uuid,text,text,timestamptz,timestamptz)', 'EXECUTE')
     OR has_function_privilege('service_role', 'codex_retention_fixture.write_notice(uuid,bigint,uuid,text,boolean,text,timestamptz,timestamptz)', 'EXECUTE') THEN
    RAISE EXCEPTION 'renewal authority exceeds the service entry point';
  END IF;
  UPDATE cron.job_run_details AS d SET status = 'succeeded', end_time = clock_timestamp();
  UPDATE public.codex_history_transfer_notice_issuances AS i
     SET issued_at = clock_timestamp() - interval '30 minutes',
         delivered_at = clock_timestamp() - interval '29 minutes'
  RETURNING * INTO STRICT expired;
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(fresh_hash) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'ordinary issuance replaced an expired notice';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances;
  IF observed IS DISTINCT FROM expired THEN
    RAISE EXCEPTION 'refused ordinary issuance mutated the expired receipt';
  END IF;

  UPDATE cron.job_run_details AS d SET status = 'failed';
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_renew(expired, 3, fresh_hash)
     IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'unhealthy cleanup allowed explicit renewal';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances;
  IF observed IS DISTINCT FROM expired THEN
    RAISE EXCEPTION 'failed cleanup mutated the expired receipt during renewal';
  END IF;
  UPDATE cron.job_run_details AS d SET status = 'succeeded', end_time = clock_timestamp();

  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_renew(expired, 2, fresh_hash)
     IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'explicit renewal accepted a stale generation';
  END IF;
  IF pg_temp.fixture_renew(expired, 3, expired.nonce_hash)
     IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'explicit renewal accepted the old nonce';
  END IF;
  IF pg_temp.fixture_renew(expired, 3, fresh_hash)
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'explicit renewal did not replace the current expired receipt';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT renewed FROM public.codex_history_transfer_notice_issuances;
  IF renewed.nonce_hash <> fresh_hash OR renewed.issued_at <= expired.issued_at OR renewed.delivered_at IS NOT NULL THEN
    RAISE EXCEPTION 'renewal failed to establish a fresh undelivered receipt';
  END IF;

  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_renew(expired, 3, repeat('e', 64))
     IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'repeated explicit renewal replaced a fresh receipt';
  END IF;
  IF public.mark_codex_history_transfer_notice_delivered(expired.conversation_id, 3, expired.member_user_id, expired.nonce_hash)
     IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'delivery accepted the old nonce after renewal';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances;
  IF observed IS DISTINCT FROM renewed THEN
    RAISE EXCEPTION 'late request mutated the renewed receipt';
  END IF;
END;
$$;
DO $$
DECLARE
  expired public.codex_history_transfer_notice_issuances%ROWTYPE;
  fresh public.codex_history_transfer_notice_issuances%ROWTYPE;
  altered public.codex_history_transfer_notice_issuances%ROWTYPE;
  fresh_hash constant text := repeat('f', 64);
BEGIN
  UPDATE public.codex_history_transfer_notice_issuances AS i
     SET issued_at = clock_timestamp() - interval '31 minutes'
  RETURNING * INTO STRICT expired;

  SET LOCAL ROLE codex_fixture_sweeper;
  IF codex_retention_fixture.sweep() <> 1 THEN
    RAISE EXCEPTION 'renewal control did not sweep the expired receipt';
  END IF;
  RESET ROLE;
  IF EXISTS (SELECT FROM public.codex_history_transfer_notice_issuances) THEN
    RAISE EXCEPTION 'renewal control still has a retained receipt';
  END IF;

  altered := expired;
  altered.workspace_member_created_at := expired.workspace_member_created_at - interval '1 second';
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_renew(altered, 3, fresh_hash) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'swept renewal accepted a previous membership epoch';
  END IF;
  altered := expired;
  altered.issued_at := clock_timestamp() - interval '40 minutes';
  IF pg_temp.fixture_renew(altered, 3, fresh_hash) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'swept renewal accepted expired proof';
  END IF;
  IF pg_temp.fixture_renew(expired, 3, expired.nonce_hash) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'swept renewal reused the expired nonce';
  END IF;
  IF pg_temp.fixture_renew(expired, 3, fresh_hash)
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'explicit renewal did not recover a swept receipt';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT fresh FROM public.codex_history_transfer_notice_issuances;
  IF fresh.nonce_hash <> fresh_hash OR fresh.issued_at <= expired.issued_at OR fresh.delivered_at IS NOT NULL THEN
    RAISE EXCEPTION 'renewal after sweep failed to establish a fresh undelivered receipt';
  END IF;

  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_renew(expired, 3, repeat('e', 64)) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'swept proof replaced a fresh receipt';
  END IF;
  IF public.mark_codex_history_transfer_notice_delivered(fresh.conversation_id, 3, fresh.member_user_id, fresh_hash)
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'delivery of notice renewed after sweep failed';
  END IF;
  RESET ROLE;

  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', fresh.member_user_id::text, true);
  IF public.record_codex_history_transfer_acknowledgment(fresh.conversation_id, 3, fresh_hash)
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'acknowledgment of notice renewed after sweep failed';
  END IF;
  RESET ROLE;

  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_renew(expired, 3, repeat('e', 64)) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'swept proof renewed an acknowledged notice';
  END IF;
  RESET ROLE;
  IF EXISTS (SELECT FROM public.codex_history_transfer_notice_issuances) THEN
    RAISE EXCEPTION 'refused replay created a receipt after acknowledgment';
  END IF;
END;
$$;
SELECT 'NOTICE_HEALTH_ADMISSION_FIXTURE_VERIFIED';
