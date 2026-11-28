-- Prototype only. The fixture batch limit is not a production capacity decision.
CREATE SCHEMA codex_retention_fixture;
REVOKE ALL ON SCHEMA codex_retention_fixture FROM PUBLIC;
GRANT USAGE ON SCHEMA codex_retention_fixture TO codex_fixture_sweeper, codex_fixture_observer;
CREATE INDEX fixture_notice_issued_at ON public.codex_history_transfer_notice_issuances (issued_at);

CREATE FUNCTION codex_retention_fixture.sweep() RETURNS integer LANGUAGE sql SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH cutoff AS MATERIALIZED (
    SELECT clock_timestamp() - interval '30 minutes' AS issued_before
  ),
  expired AS MATERIALIZED (
    SELECT i.ctid FROM public.codex_history_transfer_notice_issuances AS i
    WHERE i.issued_at <= (SELECT c.issued_before FROM cutoff AS c)
    ORDER BY i.issued_at
    LIMIT 1000
    FOR UPDATE OF i SKIP LOCKED
  ),
  removed AS (
    DELETE FROM public.codex_history_transfer_notice_issuances AS i
    USING expired AS e
    WHERE i.ctid = e.ctid
    RETURNING 1
  )
  SELECT count(*)::integer FROM removed
$$;
REVOKE ALL ON FUNCTION codex_retention_fixture.sweep() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION codex_retention_fixture.sweep() TO codex_fixture_sweeper;

-- Aggregate health only. Use the actual scheduler's catalog, with no
-- per-tick writes and no success on a missing or unverified run.
CREATE FUNCTION codex_retention_fixture.status()
RETURNS TABLE (
  healthy boolean, oldest_expired_seconds double precision, expired_backlog_at_least integer, latest_run_status text
)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  WITH sampled AS MATERIALIZED (
    SELECT clock_timestamp() AS at
  ),
  schedule AS (
    SELECT j.jobid, j.username, j.database, j.command FROM cron.job AS j
    WHERE j.jobname = 'codex-notice-fixture-sweep' AND j.active
      AND j.schedule = '* * * * *' AND j.username = 'codex_fixture_sweeper'
      AND j.database = current_database()
      AND j.command = 'SELECT codex_retention_fixture.sweep();'
  ),
  latest AS (
    SELECT d.status, d.end_time,
      d.username = j.username AND d.database = j.database AND d.command = j.command AS matches_schedule
    FROM cron.job_run_details AS d JOIN schedule AS j ON j.jobid = d.jobid
    ORDER BY d.runid DESC LIMIT 1
  ),
  oldest AS (
    SELECT extract(epoch FROM (s.at - i.issued_at - interval '30 minutes'))::double precision AS age
    FROM public.codex_history_transfer_notice_issuances AS i CROSS JOIN sampled AS s
    WHERE i.issued_at <= (SELECT a.at - interval '30 minutes' FROM sampled AS a)
    ORDER BY i.issued_at LIMIT 1
  ),
  backlog AS (
    SELECT count(*)::integer AS size FROM (
      SELECT 1 FROM public.codex_history_transfer_notice_issuances AS i
      WHERE i.issued_at <= (SELECT a.at - interval '30 minutes' FROM sampled AS a)
      LIMIT 1001
    ) AS bounded
  )
  SELECT coalesce(l.matches_schedule AND l.status = 'succeeded'
      AND l.end_time BETWEEN s.at - interval '3 minutes' AND s.at
      AND coalesce(o.age, 0) < 240 AND b.size <= 1000, false), o.age, b.size, l.status
  FROM sampled AS s CROSS JOIN backlog AS b LEFT JOIN latest AS l ON true LEFT JOIN oldest AS o ON true
$$;
REVOKE ALL ON FUNCTION codex_retention_fixture.status() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION codex_retention_fixture.status() TO codex_fixture_observer;
