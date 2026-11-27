-- Run against an otherwise empty disposable database after the DSAR migrations.
-- All job and user IDs are synthesized. Leave transactions open only inside
-- the disposable database so a second backend can test overlapping claims.
CREATE EXTENSION IF NOT EXISTS dblink;
INSERT INTO auth.users (id) VALUES
  ('00000000-0000-4000-8000-000000000001'),
  ('00000000-0000-4000-8000-000000000002');
-- Emulate the queue shape after admission retires the legacy uniqueness rule.
DROP INDEX public.dsar_export_jobs_one_active_per_user_idx;
INSERT INTO public.dsar_export_jobs (id, user_id, requested_at)
VALUES
  ('00000000-0000-4000-8000-000000000011', '00000000-0000-4000-8000-000000000001', now() - interval '1 hour'),
  ('00000000-0000-4000-8000-000000000013', '00000000-0000-4000-8000-000000000001', now() - interval '30 minutes'),
  ('00000000-0000-4000-8000-000000000012', '00000000-0000-4000-8000-000000000002', now());

SELECT dblink_connect('other_worker', format('host=%s port=%s dbname=%s', current_setting('unix_socket_directories'), current_setting('port'), current_database()));
BEGIN;
SET LOCAL ROLE service_role;
DO $$
DECLARE
  claimed uuid;
BEGIN
  SELECT id INTO STRICT claimed FROM public.claim_next_dsar_export_job('00000000-0000-4000-8000-000000000021');
  IF claimed <> '00000000-0000-4000-8000-000000000011' THEN
    RAISE EXCEPTION 'first claim did not select oldest job';
  END IF;
END;
$$;
RESET ROLE;
SELECT dblink_exec('other_worker', 'SET ROLE service_role');
DO $$
DECLARE
  claimed uuid;
BEGIN
  SELECT id INTO STRICT claimed
  FROM dblink('other_worker', $remote$SELECT id FROM public.claim_next_dsar_export_job('00000000-0000-4000-8000-000000000022')$remote$)
    AS remote_claim(id uuid);
  IF claimed <> '00000000-0000-4000-8000-000000000012' THEN
    RAISE EXCEPTION 'overlapping claim did not select a different subject';
  END IF;
END;
$$;
COMMIT;
SELECT dblink_disconnect('other_worker');

SET ROLE service_role;
DO $$
BEGIN
  IF EXISTS (SELECT FROM public.claim_next_dsar_export_job('00000000-0000-4000-8000-000000000023')) THEN
    RAISE EXCEPTION 'a live claim was recovered or its subject claimed twice';
  END IF;
END;
$$;
RESET ROLE;

-- Advance the persisted lease directly instead of sleeping for 31 minutes.
UPDATE public.dsar_export_jobs
SET claim_expires_at = clock_timestamp() - interval '1 second'
WHERE id = '00000000-0000-4000-8000-000000000011';

SET ROLE service_role;
DO $$
DECLARE
  job constant uuid := '00000000-0000-4000-8000-000000000011';
  first_claim constant uuid := '00000000-0000-4000-8000-000000000021';
  retry_claim constant uuid := '00000000-0000-4000-8000-000000000023';
  claimed uuid;
BEGIN
  IF public.finish_dsar_export_claim(job, first_claim, 'archive_error', NULL, NULL) THEN
    RAISE EXCEPTION 'expired claim finalized before recovery';
  END IF;
  SELECT id INTO STRICT claimed FROM public.claim_next_dsar_export_job(retry_claim);
  IF claimed <> job THEN
    RAISE EXCEPTION 'recovery did not reclaim the expired job';
  END IF;
  IF public.finish_dsar_export_claim(job, first_claim, 'archive_error', NULL, NULL) THEN
    RAISE EXCEPTION 'stale claim finalized after recovery';
  END IF;
  IF NOT public.finish_dsar_export_claim(job, retry_claim, NULL, repeat('a', 64), 42) THEN
    RAISE EXCEPTION 'current claim could not finalize';
  END IF;
  IF public.finish_dsar_export_claim(job, retry_claim, NULL, repeat('b', 64), 43) THEN
    RAISE EXCEPTION 'repeated finalization succeeded';
  END IF;
  SELECT id INTO STRICT claimed
  FROM public.claim_next_dsar_export_job('00000000-0000-4000-8000-000000000024');
  IF claimed <> '00000000-0000-4000-8000-000000000013' THEN
    RAISE EXCEPTION 'next request did not become claimable when its subject became free';
  END IF;
END;
$$;
RESET ROLE;
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT FROM public.dsar_export_jobs
    WHERE id = '00000000-0000-4000-8000-000000000011'
      AND status = 'completed' AND bundle_sha256 = repeat('a', 64) AND bundle_size_bytes = 42
  ) THEN
    RAISE EXCEPTION 'winning publication metadata was not preserved';
  END IF;
  IF EXISTS (
    SELECT FROM (VALUES ('authenticated'), ('anon')) AS roles(role_name)
    WHERE has_function_privilege(roles.role_name, 'public.claim_next_dsar_export_job(uuid)', 'EXECUTE')
       OR has_function_privilege(roles.role_name, 'public.finish_dsar_export_claim(uuid,uuid,text,text,bigint)', 'EXECUTE')
  ) THEN
    RAISE EXCEPTION 'untrusted role can operate a DSAR claim';
  END IF;
END;
$$;
