-- verify/208_opencode_residency_policy.sql
-- Runtime catalog sentinel for migration 208 (W11/W44). Each row returns bad=0 on match, bad=1 on drift.

SELECT 'mig208_tables_exist' AS check_name,
       CASE WHEN to_regclass('public.opencode_residency_policies') IS NOT NULL
             AND to_regclass('public.opencode_residency_events') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'mig208_rls_enabled_never_forced',
       CASE WHEN (SELECT count(*)
                    FROM pg_class c
                    JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public'
                     AND c.relname IN ('opencode_residency_policies', 'opencode_residency_events')
                     AND c.relrowsecurity = true
                     AND c.relforcerowsecurity = false) = 2
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig208_one_active_unique_index',
       CASE WHEN to_regclass('public.opencode_residency_policies_one_active_uniq') IS NOT NULL
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig208_rpcs_present_and_service_role_only',
       CASE WHEN (SELECT count(*)
                    FROM pg_proc p
                    JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public'
                     AND p.proname IN (
                       'upsert_opencode_residency_policy',
                       'anonymise_opencode_residency_policy'
                     )
                     AND p.prosecdef = true
                     AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                     AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                     AND has_function_privilege('service_role', p.oid, 'EXECUTE')) = 2
            THEN 0 ELSE 1 END::int;
