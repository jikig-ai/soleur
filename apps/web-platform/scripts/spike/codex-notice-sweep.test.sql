INSERT INTO public.users VALUES ('00000000-0000-4000-8000-000000000001');
INSERT INTO public.workspace_members VALUES
  ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000001', clock_timestamp());

CREATE TEMP TABLE candidates (conversation_id uuid PRIMARY KEY, position integer NOT NULL);
INSERT INTO pg_temp.candidates SELECT gen_random_uuid(), n FROM generate_series(1, 4100) AS series(n);
INSERT INTO public.conversations
SELECT c.conversation_id, m.user_id, m.workspace_id
FROM pg_temp.candidates AS c CROSS JOIN public.workspace_members AS m;
INSERT INTO public.codex_history_transfer_notice_issuances
  (conversation_id, workspace_id, member_user_id, auth_mode_generation, workspace_member_created_at, nonce_hash, issued_at)
SELECT c.conversation_id, m.workspace_id, m.user_id, 3, m.created_at, repeat('a', 64),
  CASE WHEN c.position <= 4096 THEN statement_timestamp() - interval '31 minutes'
    + c.position * interval '1 millisecond' ELSE statement_timestamp() END
FROM pg_temp.candidates AS c CROSS JOIN public.workspace_members AS m;

SELECT dblink_connect('holder', 'host=/tmp dbname=postgres') AS holder \gset
SELECT dblink_exec('holder', 'BEGIN') AS begin \gset
SELECT dblink_exec('holder', format(
  'UPDATE public.codex_history_transfer_notice_issuances SET issued_at = issued_at WHERE conversation_id = %L',
  (SELECT c.conversation_id FROM pg_temp.candidates AS c WHERE c.position = 1)
)) AS held \gset

SET statement_timeout = '2s';
DO $$
DECLARE
  started_at timestamptz;
  remaining integer;
BEGIN
  IF (SELECT s.healthy FROM codex_retention_fixture.status() AS s) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'missing schedule must be unhealthy';
  END IF;
  IF (SELECT s.expired_backlog_at_least FROM codex_retention_fixture.status() AS s) <> 1001 THEN
    RAISE EXCEPTION 'large backlog did not reach the bounded observation limit';
  END IF;
  IF has_function_privilege('service_role', 'codex_retention_fixture.sweep()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'codex_retention_fixture.status()', 'EXECUTE') THEN
    RAISE EXCEPTION 'fixture exposed a private maintenance function to an API role';
  END IF;
  IF NOT has_function_privilege('codex_fixture_sweeper', 'codex_retention_fixture.sweep()', 'EXECUTE')
     OR NOT has_function_privilege('codex_fixture_observer', 'codex_retention_fixture.status()', 'EXECUTE')
     OR has_function_privilege('codex_fixture_sweeper', 'codex_retention_fixture.status()', 'EXECUTE')
     OR has_function_privilege('codex_fixture_observer', 'codex_retention_fixture.sweep()', 'EXECUTE') THEN
    RAISE EXCEPTION 'scheduler and observer must have distinct narrow function grants';
  END IF;
  IF EXISTS (
    SELECT FROM (VALUES ('codex_fixture_sweeper'), ('codex_fixture_observer')) AS roles(name)
    WHERE has_any_column_privilege(roles.name, 'public.codex_history_transfer_notice_issuances', 'SELECT')
       OR has_any_column_privilege(roles.name, 'public.codex_history_transfer_notice_issuances', 'UPDATE')
       OR has_any_column_privilege(roles.name, 'public.codex_history_transfer_notice_issuances', 'INSERT')
       OR has_table_privilege(roles.name, 'public.codex_history_transfer_notice_issuances', 'DELETE, TRUNCATE')
  ) THEN
    RAISE EXCEPTION 'maintenance identities have direct notice privileges';
  END IF;
  started_at := clock_timestamp();
  IF codex_retention_fixture.sweep() <> 1000 THEN
    RAISE EXCEPTION 'sweep did not delete exactly one bounded batch';
  END IF;
  RAISE NOTICE 'fixture first batch milliseconds: %',
    round(extract(epoch FROM clock_timestamp() - started_at) * 1000, 2);
  IF EXISTS (
    SELECT FROM public.codex_history_transfer_notice_issuances AS i JOIN pg_temp.candidates AS c USING (conversation_id)
    WHERE c.position BETWEEN 2 AND 1001
  ) OR NOT EXISTS (
    SELECT FROM public.codex_history_transfer_notice_issuances AS i JOIN pg_temp.candidates AS c USING (conversation_id)
    WHERE c.position = 1
  ) THEN
    RAISE EXCEPTION 'sweep did not skip the lock and remove the next oldest rows';
  END IF;
  FOR batch IN 1..3 LOOP
    IF codex_retention_fixture.sweep() <> 1000 THEN
      RAISE EXCEPTION 'later sweep exceeded the fixture budget or missed eligible rows';
    END IF;
  END LOOP;
  SELECT count(*) INTO remaining FROM public.codex_history_transfer_notice_issuances AS i;
  IF remaining <> 100 THEN
    RAISE EXCEPTION 'unexpected remaining rows after four bounded batches: %', remaining;
  END IF;
END;
$$;
RESET statement_timeout;
SELECT dblink_exec('holder', 'COMMIT') AS commit \gset
SELECT dblink_disconnect('holder') AS holder \gset

-- Commit the schedule and issuance shutdown together. The first scheduled
-- run must drain the remaining backlog with issuance already unavailable.
BEGIN;
DO $$ BEGIN
  IF NOT has_function_privilege('service_role',
    'public.issue_codex_history_transfer_notice(uuid, bigint, uuid, text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'rollback control did not start with issuance enabled';
  END IF;
END $$;
SELECT cron.schedule_in_database('codex-notice-fixture-sweep', '* * * * *',
  'SELECT codex_retention_fixture.sweep();', current_database(), 'codex_fixture_sweeper') AS job_id \gset
REVOKE EXECUTE ON FUNCTION public.issue_codex_history_transfer_notice(uuid, bigint, uuid, text)
FROM service_role;
DO $$ BEGIN
  IF has_function_privilege('service_role',
    'public.issue_codex_history_transfer_notice(uuid, bigint, uuid, text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'issuance is still available during the rollback control';
  END IF;
END $$;
COMMIT;
DO $$
DECLARE
  deadline timestamptz := clock_timestamp() + interval '70 seconds';
BEGIN
  LOOP
    EXIT WHEN (SELECT s.healthy FROM codex_retention_fixture.status() AS s);
    IF clock_timestamp() >= deadline THEN
      RAISE EXCEPTION 'one-minute pg_cron sweep did not record a healthy run';
    END IF;
    PERFORM pg_sleep(0.2);
  END LOOP;
  IF (SELECT count(*) FROM public.codex_history_transfer_notice_issuances) <> 4 THEN
    RAISE EXCEPTION 'scheduled sweep did not drain expired rows and preserve four live rows';
  END IF;
  IF EXISTS (
    SELECT FROM public.codex_history_transfer_notice_issuances AS i JOIN pg_temp.candidates AS c USING (conversation_id)
    WHERE c.position <= 4096
  ) THEN
    RAISE EXCEPTION 'one or more expired rows remained after the scheduled sweep';
  END IF;
END;
$$;

SELECT dblink_connect('observer', 'host=/tmp dbname=postgres user=codex_fixture_observer') AS observer \gset
DO $$ BEGIN
  IF (
    SELECT observed.healthy FROM dblink('observer', 'SELECT healthy FROM codex_retention_fixture.status()')
      AS observed(healthy boolean)
  ) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'independent observer cannot verify the restricted scheduler run';
  END IF;
END $$;
SELECT dblink_disconnect('observer') AS observer \gset
SET ROLE codex_fixture_observer;
DO $$ BEGIN
  IF EXISTS (SELECT FROM cron.job_run_details) THEN
    RAISE EXCEPTION 'observer can read raw scheduler history';
  END IF;
EXCEPTION WHEN insufficient_privilege THEN
  NULL;
END $$;
RESET ROLE;

BEGIN;
UPDATE cron.job AS j SET username = current_user WHERE j.jobid = :job_id;
DO $$ BEGIN
  IF (SELECT s.healthy FROM codex_retention_fixture.status() AS s) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'unapproved scheduler role was treated as healthy';
  END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO public.codex_history_transfer_notice_issuances
  (conversation_id, workspace_id, member_user_id, auth_mode_generation, workspace_member_created_at, nonce_hash, issued_at)
SELECT c.conversation_id, m.workspace_id, m.user_id, 3, m.created_at, repeat('a', 64),
  clock_timestamp() - interval '31 minutes'
FROM pg_temp.candidates AS c CROSS JOIN public.workspace_members AS m
WHERE c.position <= 1001;
DO $$ BEGIN
  IF (SELECT s.healthy FROM codex_retention_fixture.status() AS s) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'successful cron run masked an oversized but young backlog';
  END IF;
END $$;
ROLLBACK;

BEGIN;
UPDATE public.codex_history_transfer_notice_issuances AS i
SET issued_at = clock_timestamp() - interval '34 minutes';
DO $$ BEGIN
  IF (SELECT s.healthy FROM codex_retention_fixture.status() AS s) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'successful cron run masked an old expired backlog';
  END IF;
END $$;
ROLLBACK;

BEGIN;
UPDATE cron.job_run_details AS d SET status = 'failed' WHERE d.jobid = :job_id;
DO $$ BEGIN
  IF (SELECT s.healthy FROM codex_retention_fixture.status() AS s) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'failure history was treated as healthy';
  END IF;
END $$;
ROLLBACK;

BEGIN;
UPDATE cron.job_run_details AS d SET end_time = clock_timestamp() - interval '3 minutes' WHERE d.jobid = :job_id;
DO $$ BEGIN
  IF (SELECT s.healthy FROM codex_retention_fixture.status() AS s) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'stale run was treated as healthy';
  END IF;
END $$;
ROLLBACK;

SELECT 'NOTICE_SWEEP_FIXTURE_VERIFIED' WHERE cron.unschedule(:job_id);
