-- verify/207_opencode_credential_lifecycle.sql
-- Runtime catalog sentinel for migration 207 (CTO T44/T45/T47a). Each row returns bad=0 on match, bad=1 on drift.

SELECT 'mig207_tables_exist' AS check_name,
       CASE WHEN to_regclass('public.api_key_versions') IS NOT NULL
             AND to_regclass('public.api_key_leases') IS NOT NULL
             AND to_regclass('public.api_key_lifecycle_events') IS NOT NULL
            THEN 0 ELSE 1 END::int AS bad
UNION ALL
SELECT 'mig207_rls_enabled_never_forced',
       CASE WHEN (SELECT count(*)
                    FROM pg_class c
                    JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE n.nspname = 'public'
                     AND c.relname IN ('api_key_versions', 'api_key_leases', 'api_key_lifecycle_events')
                     AND c.relrowsecurity = true
                     AND c.relforcerowsecurity = false) = 3
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig207_no_anon_or_authenticated_grants',
       CASE WHEN EXISTS (
              SELECT 1
                FROM unnest(ARRAY[
                  'public.api_key_versions',
                  'public.api_key_leases',
                  'public.api_key_lifecycle_events'
                ]) AS t(rel)
                CROSS JOIN unnest(ARRAY['anon', 'authenticated']) AS r(role)
                CROSS JOIN unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) AS p(priv)
               WHERE has_table_privilege(r.role, t.rel, p.priv)
            )
            THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'mig207_ciphertext_not_selectable_by_service_role',
       CASE WHEN has_column_privilege('service_role', 'public.api_key_versions', 'encrypted_key', 'SELECT')
              OR has_column_privilege('service_role', 'public.api_key_versions', 'iv', 'SELECT')
              OR has_column_privilege('service_role', 'public.api_key_versions', 'auth_tag', 'SELECT')
            THEN 1 ELSE 0 END::int
UNION ALL
SELECT 'mig207_unique_indexes_exist',
       CASE WHEN to_regclass('public.api_key_versions_single_live_candidate_uniq') IS NOT NULL
             AND to_regclass('public.api_key_versions_single_active_uniq') IS NOT NULL
            THEN 0 ELSE 1 END::int
UNION ALL
SELECT 'mig207_rpcs_present_and_service_role_only',
       CASE WHEN (SELECT count(*)
                    FROM pg_proc p
                    JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'public'
                     AND p.proname IN (
                       'mint_opencode_credential_candidate',
                       'store_opencode_credential_candidate',
                       'promote_opencode_credential_version',
                       'revoke_opencode_credential_version',
                       'expire_opencode_credential_candidates',
                       'anonymise_opencode_credential_lifecycle'
                     )
                     AND p.prosecdef = true
                     AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
                     AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
                     AND has_function_privilege('service_role', p.oid, 'EXECUTE')) = 6
            THEN 0 ELSE 1 END::int;
