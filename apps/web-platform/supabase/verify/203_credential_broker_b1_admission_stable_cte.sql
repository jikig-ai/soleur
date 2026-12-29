-- Live-DB verify sentinel for 203_credential_broker_b1_admission_stable_cte.sql (#11637, PR #13948).
-- Returns a single integer column `bad` (0 = every post-condition holds; >0 = drift).

WITH checks(bad) AS (
  -- 1. credential_broker_repos_valid is IMMUTABLE, pins search_path, and rejects 2D arrays via array_ndims.
  SELECT CASE WHEN EXISTS (
    SELECT 1
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname = 'credential_broker_repos_valid'
       AND p.provolatile = 'i'
       AND 'search_path=public, pg_temp' = ANY(coalesce(p.proconfig, ARRAY[]::text[]))
       AND p.prosrc LIKE '%array_ndims(p_repos)%'
  ) THEN 0 ELSE 1 END

  UNION ALL

  -- 2. check_credential_broker_b1_admission is STABLE, SECURITY DEFINER, pins search_path,
  --    uses single-CTE MVCC snapshot, checks auth.uid(), and grants EXECUTE strictly to service_role.
  SELECT CASE WHEN EXISTS (
    SELECT 1
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname = 'check_credential_broker_b1_admission'
       AND p.provolatile = 's'
       AND p.prosecdef = true
       AND 'search_path=public, pg_temp' = ANY(coalesce(p.proconfig, ARRAY[]::text[]))
       AND p.prosrc LIKE '%auth.uid() IS NOT NULL%'
       AND p.prosrc LIKE '%WITH ws AS%'
       AND has_function_privilege('service_role', p.oid, 'EXECUTE')
       AND NOT has_function_privilege('PUBLIC', p.oid, 'EXECUTE')
       AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
       AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
  ) THEN 0 ELSE 1 END
)
SELECT coalesce(sum(bad), 0)::integer AS bad FROM checks;
