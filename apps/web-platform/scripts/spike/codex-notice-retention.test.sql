-- Synthetic data in a network-isolated PostgreSQL container only.
CREATE TEMP TABLE notice_retention_findings (name text PRIMARY KEY, passed boolean NOT NULL);
SELECT set_config('codex_fixture.mode', :'mode', false) AS mode \gset

INSERT INTO public.users VALUES ('00000000-0000-4000-8000-000000000001');
INSERT INTO public.workspace_members VALUES
  ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000001', clock_timestamp());
INSERT INTO public.conversations
SELECT test_id, '00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000002'
FROM unnest(ARRAY[
  '00000000-0000-4000-8000-000000000003'::uuid, '00000000-0000-4000-8000-000000000004'::uuid,
  '00000000-0000-4000-8000-000000000005'::uuid, '00000000-0000-4000-8000-000000000006'::uuid
]) AS rows(test_id);
INSERT INTO public.agent_engine_runs
SELECT gen_random_uuid(), c.workspace_id, 'conversation', c.id, 'codex', 3 FROM public.conversations AS c;

CREATE FUNCTION pg_temp.fixture_issue(conversation uuid, nonce text) RETURNS boolean LANGUAGE sql AS $$
  SELECT public.issue_codex_history_transfer_notice(conversation, 3, '00000000-0000-4000-8000-000000000001', nonce)
$$;
CREATE FUNCTION pg_temp.fixture_mark(conversation uuid, nonce text) RETURNS boolean LANGUAGE sql AS $$
  SELECT public.mark_codex_history_transfer_notice_delivered(
    conversation, 3, '00000000-0000-4000-8000-000000000001', nonce
  )
$$;

DO $$
DECLARE
  notice constant uuid := '00000000-0000-4000-8000-000000000003';
  first_hash constant text := repeat('a', 64);
  second_hash constant text := repeat('b', 64);
  original public.codex_history_transfer_notice_issuances%ROWTYPE;
  observed public.codex_history_transfer_notice_issuances%ROWTYPE;
BEGIN
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(notice, first_hash) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'live issue control failed';
  END IF;
  IF pg_temp.fixture_mark(notice, first_hash) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'live delivery control failed';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT original FROM public.codex_history_transfer_notice_issuances AS i WHERE i.conversation_id = notice;
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(notice, first_hash) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'live same-nonce retry control failed';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances AS i WHERE i.conversation_id = notice;
  INSERT INTO pg_temp.notice_retention_findings VALUES (
    'same_nonce_preserves_issuance_and_delivery',
    observed.issued_at = original.issued_at AND observed.delivered_at IS NOT DISTINCT FROM original.delivered_at
  );

  UPDATE public.codex_history_transfer_notice_issuances AS i
  SET issued_at = clock_timestamp() - interval '10 minutes'
  WHERE i.conversation_id = notice RETURNING * INTO original;
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(notice, second_hash) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'live replacement control failed';
  END IF;
  RESET ROLE;
  SELECT * INTO STRICT observed FROM public.codex_history_transfer_notice_issuances AS i WHERE i.conversation_id = notice;
  INSERT INTO pg_temp.notice_retention_findings VALUES (
    'replacement_refreshes_issuance_and_clears_delivery',
    observed.issued_at > original.issued_at AND observed.nonce_hash = second_hash AND observed.delivered_at IS NULL
  );
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_mark(notice, second_hash) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'live replacement delivery control failed';
  END IF;
  RESET ROLE;
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);
  IF public.record_codex_history_transfer_acknowledgment(notice, 3, second_hash) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'live consumption control failed';
  END IF;
  RESET ROLE;
  IF EXISTS (SELECT FROM public.codex_history_transfer_notice_issuances AS i WHERE i.conversation_id = notice) THEN
    RAISE EXCEPTION 'live consumption failed to remove the issuance';
  END IF;
END;
$$;

DO $$
DECLARE
  notice constant uuid := '00000000-0000-4000-8000-000000000004';
  nonce constant text := repeat('c', 64);
  accepted boolean;
BEGIN
  SET LOCAL ROLE service_role;
  IF pg_temp.fixture_issue(notice, nonce) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'expiry setup did not create a live notice';
  END IF;
  RESET ROLE;
  UPDATE public.codex_history_transfer_notice_issuances AS i
  SET issued_at = clock_timestamp() - interval '30 minutes'
  WHERE i.conversation_id = notice;
  SET LOCAL ROLE service_role;
  accepted := pg_temp.fixture_mark(notice, nonce);
  RESET ROLE;
  INSERT INTO pg_temp.notice_retention_findings VALUES (
    'expired_delivery_refused',
    accepted IS FALSE AND EXISTS (
      SELECT FROM public.codex_history_transfer_notice_issuances AS i
      WHERE i.conversation_id = notice AND i.delivered_at IS NULL
    )
  );
END;
$$;

CREATE FUNCTION pg_temp.fixture_cross_expiry(notice uuid, operation text) RETURNS boolean
LANGUAGE plpgsql AS $$
DECLARE
  nonce constant text := repeat('d', 64);
  expires_at timestamptz;
  probe_start timestamptz;
  wait_until timestamptz;
  accepted boolean;
  fixture_call text;
BEGIN
  IF operation = 'consume' THEN
    fixture_call := format(
      'SELECT public.record_codex_history_transfer_acknowledgment(%L, 3, %L)', notice, nonce);
    PERFORM dblink_exec('waiting', 'SET ROLE authenticated');
    PERFORM dblink_exec('waiting', 'SET request.jwt.claim.sub = ''00000000-0000-4000-8000-000000000001''');
  ELSIF operation = 'repair' THEN
    fixture_call := format(
      'SELECT public.mark_codex_history_transfer_notice_delivered(%L, 3, %L, %L)',
      notice, '00000000-0000-4000-8000-000000000001', nonce);
    PERFORM dblink_exec('waiting', 'SET ROLE service_role');
  ELSE
    RAISE EXCEPTION 'unknown retention fixture arm';
  END IF;

  expires_at := clock_timestamp() + interval '2 seconds';
  PERFORM dblink_exec('holder', format(
    'INSERT INTO public.codex_history_transfer_notice_issuances
     (conversation_id, workspace_id, member_user_id, auth_mode_generation, workspace_member_created_at,
      nonce_hash, delivered_at, issued_at)
     SELECT %L, m.workspace_id, m.user_id, 3, m.created_at, %L, %L, %L
     FROM public.workspace_members AS m',
    notice, nonce, CASE WHEN operation = 'consume' THEN expires_at - interval '29 minutes' END,
    expires_at - interval '30 minutes'));
  PERFORM dblink_exec('holder', 'BEGIN');
  PERFORM dblink_exec('holder', format(
    'UPDATE public.codex_history_transfer_notice_issuances SET issued_at = issued_at WHERE conversation_id = %L', notice));
  IF dblink_send_query('waiting', fixture_call) <> 1 THEN
    RAISE EXCEPTION 'could not start waiting operation';
  END IF;
  wait_until := expires_at;
  LOOP
    PERFORM pg_stat_clear_snapshot();
    SELECT a.query_start INTO probe_start
    FROM pg_stat_activity AS a WHERE a.application_name = 'codex-notice-expiry-wait'
      AND a.wait_event_type = 'Lock' AND a.query = fixture_call;
    EXIT WHEN FOUND;
    IF clock_timestamp() >= wait_until THEN
      RAISE EXCEPTION 'operation did not wait on the issuance lock before expiry';
    END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;
  IF probe_start >= expires_at THEN
    RAISE EXCEPTION 'waiting operation started after expiry';
  END IF;
  PERFORM pg_sleep_until(expires_at + interval '20 milliseconds');
  PERFORM dblink_exec('holder', 'COMMIT');
  SELECT r.value INTO STRICT accepted FROM dblink_get_result('waiting') AS r(value boolean);
  PERFORM r.value FROM dblink_get_result('waiting') AS r(value boolean);
  PERFORM dblink_exec('waiting', 'RESET ROLE');
  RETURN accepted IS FALSE AND EXISTS (
    SELECT FROM public.codex_history_transfer_notice_issuances AS i
    WHERE i.conversation_id = notice
      AND i.delivered_at IS NOT DISTINCT FROM
        CASE WHEN operation = 'consume' THEN expires_at - interval '29 minutes' END
  ) AND NOT EXISTS (
    SELECT FROM public.codex_history_transfer_acknowledgments AS a WHERE a.conversation_id = notice
  );
END;
$$;

SELECT dblink_connect('holder', 'host=/tmp dbname=postgres') AS holder \gset
SELECT dblink_connect('waiting', 'host=/tmp dbname=postgres application_name=codex-notice-expiry-wait') AS waiting \gset
SELECT dblink_exec('waiting', 'SET statement_timeout = ''6s''') AS timeout \gset
INSERT INTO pg_temp.notice_retention_findings VALUES (
  'repair_refuses_when_issuance_lock_wait_crosses_expiry',
  pg_temp.fixture_cross_expiry('00000000-0000-4000-8000-000000000005', 'repair')
);
INSERT INTO pg_temp.notice_retention_findings VALUES (
  'consume_refuses_when_issuance_lock_wait_crosses_expiry',
  pg_temp.fixture_cross_expiry('00000000-0000-4000-8000-000000000006', 'consume')
);
SELECT dblink_disconnect('holder') AS holder \gset
SELECT dblink_disconnect('waiting') AS waiting \gset

-- Emit the observed behavior before asserting the expected RED/GREEN set.
SELECT f.name, f.passed FROM pg_temp.notice_retention_findings AS f ORDER BY f.name;
DO $$
DECLARE
  failures integer;
  total integer;
BEGIN
  SELECT count(*), count(*) FILTER (WHERE NOT f.passed) INTO total, failures
  FROM pg_temp.notice_retention_findings AS f;
  IF total <> 5 OR (current_setting('codex_fixture.mode') = 'baseline' AND failures <> total)
     OR (current_setting('codex_fixture.mode') = 'clock-candidate' AND failures <> 0) THEN
    RAISE EXCEPTION 'unexpected retention findings: % failures out of %', failures, total;
  END IF;
END;
$$;
